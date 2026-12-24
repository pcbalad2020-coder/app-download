from __future__ import annotations

import ipaddress
import logging
import os
import re
import secrets
import shutil
import socket
import sqlite3
import threading
import uuid
from concurrent.futures import ThreadPoolExecutor
from contextlib import asynccontextmanager, contextmanager
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Iterator
from urllib.parse import urlsplit

from fastapi import Depends, FastAPI, Header, HTTPException, Response
from fastapi.responses import FileResponse
from pydantic import BaseModel, Field
from yt_dlp import YoutubeDL
from yt_dlp.utils import DownloadCancelled

LOGGER = logging.getLogger("laqta.download")
FORMAT_ID_RE = re.compile(r"^[A-Za-z0-9._-]{1,100}$")
SAFE_FILENAME_RE = re.compile(r'[<>:"/\\|?*\x00-\x1f]')
SUPPORTED_HOSTS = (
    "youtube.com",
    "youtu.be",
    "instagram.com",
    "tiktok.com",
    "x.com",
    "twitter.com",
    "facebook.com",
    "fb.watch",
    "soundcloud.com",
    "dailymotion.com",
    "vimeo.com",
    "reddit.com",
    "redd.it",
    "twitch.tv",
    "pinterest.com",
    "bilibili.com",
    "biliapi.net",
    "vk.com",
    "ok.ru",
    "rutube.ru",
    "kick.com",
)
TERMINAL_STATES = ("completed", "failed", "cancelled", "deleted")
MEDIA_SUFFIXES = {".mp4", ".m4a", ".webm", ".mkv", ".mp3", ".opus"}


@dataclass(frozen=True)
class Settings:
    data_dir: Path
    api_token: str
    max_workers: int = 2
    max_active_jobs: int = 8
    max_file_size_mb: int = 4096

    @classmethod
    def from_env(cls) -> Settings:
        return cls(
            data_dir=Path(os.environ.get("LAQTA_DATA_DIR", "data")).expanduser(),
            api_token=os.environ.get("LAQTA_API_TOKEN", ""),
            max_workers=_bounded_int("LAQTA_MAX_WORKERS", 2, 1, 4),
            max_active_jobs=_bounded_int("LAQTA_MAX_ACTIVE_JOBS", 8, 1, 32),
            max_file_size_mb=_bounded_int("LAQTA_MAX_FILE_SIZE_MB", 4096, 32, 20480),
        )


class InspectRequest(BaseModel):
    url: str = Field(min_length=8, max_length=4096)


class JobRequest(BaseModel):
    url: str = Field(min_length=8, max_length=4096)
    format_id: str = Field(min_length=1, max_length=100)
    audio_only: bool = False
    merge_audio: bool = False
    filename: str = Field(default="video", min_length=1, max_length=160)


def _bounded_int(name: str, default: int, lower: int, upper: int) -> int:
    try:
        value = int(os.environ.get(name, default))
    except ValueError:
        return default
    return min(upper, max(lower, value))


@contextmanager
def _connect(db_path: Path) -> Iterator[sqlite3.Connection]:
    connection = sqlite3.connect(db_path, timeout=30)
    connection.row_factory = sqlite3.Row
    connection.execute("PRAGMA busy_timeout=30000")
    try:
        yield connection
        connection.commit()
    except Exception:
        connection.rollback()
        raise
    finally:
        connection.close()


def _init_db(db_path: Path) -> None:
    db_path.parent.mkdir(parents=True, exist_ok=True)
    with _connect(db_path) as connection:
        connection.execute("PRAGMA journal_mode=WAL")
        connection.execute(
            """
            CREATE TABLE IF NOT EXISTS jobs (
                id TEXT PRIMARY KEY,
                url TEXT NOT NULL,
                format_id TEXT NOT NULL,
                audio_only INTEGER NOT NULL,
                merge_audio INTEGER NOT NULL,
                filename TEXT NOT NULL,
                state TEXT NOT NULL,
                progress REAL NOT NULL DEFAULT 0,
                downloaded_bytes INTEGER NOT NULL DEFAULT 0,
                total_bytes INTEGER,
                speed REAL,
                eta INTEGER,
                error TEXT,
                file_path TEXT,
                created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
                updated_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
            )
            """
        )


def validate_source_url(url: str) -> str:
    try:
        parsed = urlsplit(url.strip())
        port = parsed.port
    except ValueError as error:
        raise HTTPException(status_code=422, detail="الرابط غير صالح.") from error
    if parsed.scheme != "https" or not parsed.hostname:
        raise HTTPException(status_code=422, detail="استخدم رابط HTTPS صالحاً.")
    if parsed.username or parsed.password or port not in (None, 443):
        raise HTTPException(status_code=422, detail="الرابط يحتوي على بيانات اتصال غير مسموحة.")

    host = parsed.hostname.lower().rstrip(".")
    if not any(host == domain or host.endswith(f".{domain}") for domain in SUPPORTED_HOSTS):
        raise HTTPException(
            status_code=422,
            detail="هذا المصدر غير مدعوم. استخدم رابطاً عاماً من منصة اجتماعية مدعومة.",
        )
    _resolve_public_host(host)
    return url.strip()


def _resolve_public_host(host: str) -> None:
    try:
        addresses = socket.getaddrinfo(host, 443, type=socket.SOCK_STREAM)
    except OSError as error:
        raise HTTPException(status_code=422, detail="تعذر العثور على مضيف الرابط.") from error

    if not addresses:
        raise HTTPException(status_code=422, detail="مضيف الرابط لا يملك عنواناً عاماً.")
    for address in addresses:
        ip = ipaddress.ip_address(address[4][0])
        if not ip.is_global:
            raise HTTPException(
                status_code=422,
                detail="لا يمكن الوصول إلى عناوين الشبكات الخاصة أو المحلية.",
            )


def _sanitize_filename(value: str) -> str:
    name = SAFE_FILENAME_RE.sub("-", Path(value).name).strip(" .-_")
    name = name[:100].strip(" .-_")
    if not name or name in {".", ".."}:
        return "video"
    return name


def _format_info(info: dict[str, Any]) -> dict[str, Any]:
    formats: list[dict[str, Any]] = []
    seen: set[str] = set()
    for item in info.get("formats") or []:
        format_id = str(item.get("format_id") or "")
        if not FORMAT_ID_RE.fullmatch(format_id) or format_id in seen:
            continue
        has_video = item.get("vcodec") not in (None, "none")
        has_audio = item.get("acodec") not in (None, "none")
        if not has_video and not has_audio:
            continue
        seen.add(format_id)
        formats.append(
            {
                "format_id": format_id,
                "ext": str(item.get("ext") or ""),
                "format_note": str(item.get("format_note") or ""),
                "width": item.get("width"),
                "height": item.get("height"),
                "fps": item.get("fps"),
                "filesize": item.get("filesize") or item.get("filesize_approx"),
                "vcodec": str(item.get("vcodec") or "none"),
                "acodec": str(item.get("acodec") or "none"),
                "has_video": has_video,
                "has_audio": has_audio,
            }
        )
        if len(formats) == 100:
            break
    return {
        "title": str(info.get("title") or "وسائط")[:300],
        "thumbnail": str(info.get("thumbnail") or ""),
        "duration": info.get("duration"),
        "formats": formats,
    }


def _extract_info(url: str) -> dict[str, Any]:
    options = {
        "quiet": True,
        "no_warnings": True,
        "noplaylist": True,
        "skip_download": True,
        "socket_timeout": 20,
        "retries": 2,
    }
    with YoutubeDL(options) as ydl:
        info = ydl.extract_info(url, download=False)
    if not isinstance(info, dict):
        raise ValueError("لم تُرجع المنصة معلومات فيديو صالحة.")
    return info


def _selector_for(info: dict[str, Any], request: JobRequest) -> str:
    formats = {
        str(item.get("format_id")): item
        for item in info.get("formats") or []
        if item.get("format_id") is not None
    }
    if request.audio_only:
        selected = formats.get(request.format_id)
        if selected is None or selected.get("acodec") in (None, "none"):
            raise ValueError("صيغة الصوت المحددة غير متاحة.")
        return request.format_id

    selected = formats.get(request.format_id)
    if selected is None or selected.get("vcodec") in (None, "none"):
        raise ValueError("صيغة الفيديو المحددة غير متاحة.")
    if request.merge_audio and selected.get("acodec") in (None, "none"):
        return f"{request.format_id}+bestaudio"
    return request.format_id


def _fetch_job(db_path: Path, job_id: str) -> sqlite3.Row | None:
    with _connect(db_path) as connection:
        return connection.execute("SELECT * FROM jobs WHERE id = ?", (job_id,)).fetchone()


def _update_job(db_path: Path, job_id: str, **fields: Any) -> None:
    allowed = {
        "state",
        "progress",
        "downloaded_bytes",
        "total_bytes",
        "speed",
        "eta",
        "error",
        "file_path",
    }
    updates = {key: value for key, value in fields.items() if key in allowed}
    if not updates:
        return
    assignments = ", ".join(f"{key} = ?" for key in updates)
    values = list(updates.values())
    values.extend((job_id,))
    with _connect(db_path) as connection:
        connection.execute(
            f"UPDATE jobs SET {assignments}, updated_at = CURRENT_TIMESTAMP WHERE id = ?",
            values,
        )


def _safe_job_path(data_dir: Path, job_id: str, file_path: str | None) -> Path:
    if not file_path:
        raise HTTPException(status_code=404, detail="الملف غير موجود.")
    root = (data_dir / "jobs" / job_id).resolve()
    target = Path(file_path).resolve()
    if target.parent != root or target.suffix.lower() not in MEDIA_SUFFIXES:
        raise HTTPException(status_code=404, detail="الملف غير موجود.")
    return target


def _job_response(row: sqlite3.Row) -> dict[str, Any]:
    return {
        "id": row["id"],
        "state": row["state"],
        "progress": row["progress"],
        "downloaded_bytes": row["downloaded_bytes"],
        "total_bytes": row["total_bytes"],
        "speed": row["speed"],
        "eta": row["eta"],
        "filename": Path(row["file_path"]).name if row["file_path"] else None,
        "error": row["error"],
    }


def create_app(settings: Settings | None = None) -> FastAPI:
    config = settings or Settings.from_env()
    db_path = config.data_dir / "downloads.sqlite3"
    cancel_events: dict[str, threading.Event] = {}
    cancel_lock = threading.Lock()

    def authorize(authorization: str | None = Header(default=None)) -> None:
        if not config.api_token:
            raise HTTPException(status_code=503, detail="الخادم غير مهيأ بمفتاح API.")
        expected = f"Bearer {config.api_token}"
        if authorization is None or not secrets.compare_digest(authorization, expected):
            raise HTTPException(status_code=401, detail="مفتاح API غير صالح.")

    def worker(job_id: str) -> None:
        row = _fetch_job(db_path, job_id)
        if row is None:
            return
        with cancel_lock:
            cancellation = cancel_events.setdefault(job_id, threading.Event())
        work_dir = config.data_dir / "jobs" / job_id
        work_dir.mkdir(parents=True, exist_ok=True)
        try:
            if cancellation.is_set():
                raise DownloadCancelled("تم إلغاء التنزيل.")
            request = JobRequest(
                url=row["url"],
                format_id=row["format_id"],
                audio_only=bool(row["audio_only"]),
                merge_audio=bool(row["merge_audio"]),
                filename=row["filename"],
            )
            url = validate_source_url(request.url)
            _update_job(db_path, job_id, state="downloading", error=None)
            info = _extract_info(url)
            selector = _selector_for(info, request)
            if cancellation.is_set():
                raise DownloadCancelled("تم إلغاء التنزيل.")

            def progress_hook(status: dict[str, Any]) -> None:
                if cancellation.is_set():
                    raise DownloadCancelled("تم إلغاء التنزيل.")
                downloaded = int(status.get("downloaded_bytes") or 0)
                total = status.get("total_bytes") or status.get("total_bytes_estimate")
                total = int(total) if total else None
                size_limit = config.max_file_size_mb * 1024 * 1024
                if downloaded > size_limit or (total is not None and total > size_limit):
                    raise RuntimeError("حجم الملف يتجاوز الحد المسموح به على الخادم.")
                if status.get("status") == "finished":
                    _update_job(db_path, job_id, state="processing", progress=0.99)
                    return
                progress = min(0.98, downloaded / total) if total else 0.0
                _update_job(
                    db_path,
                    job_id,
                    state="downloading",
                    progress=progress,
                    downloaded_bytes=downloaded,
                    total_bytes=total,
                    speed=status.get("speed"),
                    eta=status.get("eta"),
                )

            output = _sanitize_filename(request.filename)
            options: dict[str, Any] = {
                "format": selector,
                "outtmpl": str(work_dir / f"{output}--{job_id[:8]}.%(ext)s"),
                "merge_output_format": "mp4",
                "noplaylist": True,
                "continuedl": True,
                "retries": 3,
                "fragment_retries": 3,
                "socket_timeout": 20,
                "max_filesize": config.max_file_size_mb * 1024 * 1024,
                "retries": 10,
                "fragment_retries": 10,
                "retry_sleep": {"http": 2, "fragment": 2, "extractor": 2},
                "quiet": True,
                "no_warnings": True,
                "writethumbnail": False,
                "writeinfojson": False,
                "progress_hooks": [progress_hook],
            }
            if request.audio_only:
                options["postprocessors"] = [
                    {
                        "key": "FFmpegExtractAudio",
                        "preferredcodec": "m4a",
                        "preferredquality": "0",
                    }
                ]
            _update_job(db_path, job_id, state="downloading")
            with YoutubeDL(options) as ydl:
                ydl.extract_info(url, download=True)

            if cancellation.is_set():
                raise DownloadCancelled("تم إلغاء التنزيل.")
            candidates = [
                path
                for path in work_dir.iterdir()
                if path.is_file() and path.suffix.lower() in MEDIA_SUFFIXES
            ]
            if not candidates:
                raise RuntimeError("انتهى التنزيل دون إنشاء ملف وسائط.")
            result = max(candidates, key=lambda path: path.stat().st_mtime)
            _update_job(
                db_path,
                job_id,
                state="completed",
                progress=1.0,
                downloaded_bytes=result.stat().st_size,
                total_bytes=result.stat().st_size,
                file_path=str(result.resolve()),
            )
        except DownloadCancelled:
            _update_job(db_path, job_id, state="cancelled")
            shutil.rmtree(work_dir, ignore_errors=True)
        except Exception as error:
            LOGGER.exception("Download job %s failed", job_id)
            row = _fetch_job(db_path, job_id)
            if row is not None and row["state"] != "cancelled":
                _update_job(db_path, job_id, state="failed", error=str(error)[:500])
            shutil.rmtree(work_dir, ignore_errors=True)
        finally:
            with cancel_lock:
                cancel_events.pop(job_id, None)

    @asynccontextmanager
    async def lifespan(app: FastAPI):
        _init_db(db_path)
        app.state.executor = ThreadPoolExecutor(max_workers=config.max_workers)
        with _connect(db_path) as connection:
            pending = connection.execute(
                "SELECT id FROM jobs WHERE state IN ('queued', 'downloading', 'processing')"
            ).fetchall()
            connection.execute(
                """
                UPDATE jobs SET state = 'queued', updated_at = CURRENT_TIMESTAMP
                WHERE state IN ('downloading', 'processing')
                """
            )
        for row in pending:
            app.state.executor.submit(worker, row["id"])
        yield
        app.state.executor.shutdown(wait=False, cancel_futures=True)

    app = FastAPI(title="LAQTA Download API", version="1.0.0", lifespan=lifespan)

    @app.get("/health")
    def health() -> dict[str, str]:
        return {"status": "ok"}

    @app.post("/api/inspect", dependencies=[Depends(authorize)])
    def inspect(request: InspectRequest) -> dict[str, Any]:
        url = validate_source_url(request.url)
        try:
            return _format_info(_extract_info(url))
        except HTTPException:
            raise
        except Exception as error:
            LOGGER.info("Metadata extraction failed for %s: %s", url, error)
            raise HTTPException(
                status_code=422,
                detail="تعذر استخراج معلومات الوسائط من هذا الرابط العام.",
            ) from error

    @app.post("/api/jobs", status_code=202, dependencies=[Depends(authorize)])
    def create_job(request: JobRequest, response: Response) -> dict[str, Any]:
        url = validate_source_url(request.url)
        if not FORMAT_ID_RE.fullmatch(request.format_id):
            raise HTTPException(status_code=422, detail="معرّف الجودة غير صالح.")
        if request.audio_only and request.merge_audio:
            raise HTTPException(status_code=422, detail="خيارات الصوت غير متوافقة.")
        active = ",".join("?" for _ in TERMINAL_STATES)
        with _connect(db_path) as connection:
            count = connection.execute(
                f"SELECT COUNT(*) FROM jobs WHERE state NOT IN ({active})",
                TERMINAL_STATES,
            ).fetchone()[0]
            if count >= config.max_active_jobs:
                raise HTTPException(status_code=429, detail="الخادم مشغول؛ حاول لاحقاً.")
            job_id = uuid.uuid4().hex
            connection.execute(
                """
                INSERT INTO jobs (
                    id, url, format_id, audio_only, merge_audio, filename, state
                ) VALUES (?, ?, ?, ?, ?, ?, 'queued')
                """,
                (
                    job_id,
                    url,
                    request.format_id,
                    int(request.audio_only),
                    int(request.merge_audio),
                    _sanitize_filename(request.filename),
                ),
            )
        app.state.executor.submit(worker, job_id)
        response.headers["Location"] = f"/api/jobs/{job_id}"
        return {"id": job_id, "state": "queued"}

    @app.get("/api/jobs/{job_id}", dependencies=[Depends(authorize)])
    def get_job(job_id: str) -> dict[str, Any]:
        row = _fetch_job(db_path, job_id)
        if row is None:
            raise HTTPException(status_code=404, detail="مهمة التنزيل غير موجودة.")
        return _job_response(row)

    @app.get("/api/jobs/{job_id}/file", dependencies=[Depends(authorize)])
    def get_job_file(job_id: str) -> FileResponse:
        row = _fetch_job(db_path, job_id)
        if row is None or row["state"] != "completed":
            raise HTTPException(status_code=409, detail="الملف لم يكتمل بعد.")
        path = _safe_job_path(config.data_dir, job_id, row["file_path"])
        if not path.is_file():
            raise HTTPException(status_code=404, detail="الملف غير موجود.")
        return FileResponse(path, filename=path.name, media_type="application/octet-stream")

    @app.get("/api/files", dependencies=[Depends(authorize)])
    def list_files() -> list[dict[str, Any]]:
        with _connect(db_path) as connection:
            rows = connection.execute(
                "SELECT id, file_path, updated_at FROM jobs WHERE state = 'completed' ORDER BY updated_at DESC"
            ).fetchall()
        files = []
        for row in rows:
            try:
                path = _safe_job_path(config.data_dir, row["id"], row["file_path"])
                if path.is_file():
                    files.append(
                        {
                            "id": row["id"],
                            "filename": path.name,
                            "size": path.stat().st_size,
                            "updated_at": row["updated_at"],
                        }
                    )
            except HTTPException:
                LOGGER.warning("Ignoring unsafe file path for job %s", row["id"])
        return files

    @app.delete("/api/files/{job_id}", status_code=204, dependencies=[Depends(authorize)])
    def delete_file(job_id: str) -> Response:
        row = _fetch_job(db_path, job_id)
        if row is None:
            raise HTTPException(status_code=404, detail="الملف غير موجود.")
        if row["state"] != "completed":
            raise HTTPException(status_code=409, detail="لا يمكن حذف ملف قبل اكتمال التنزيل.")
        if row["file_path"]:
            path = _safe_job_path(config.data_dir, job_id, row["file_path"])
            path.unlink(missing_ok=True)
        shutil.rmtree(config.data_dir / "jobs" / job_id, ignore_errors=True)
        _update_job(db_path, job_id, state="deleted", file_path=None)
        return Response(status_code=204)

    @app.delete("/api/jobs/{job_id}", status_code=204, dependencies=[Depends(authorize)])
    def cancel_job(job_id: str) -> Response:
        row = _fetch_job(db_path, job_id)
        if row is None:
            raise HTTPException(status_code=404, detail="مهمة التنزيل غير موجودة.")
        if row["state"] not in TERMINAL_STATES:
            with cancel_lock:
                event = cancel_events.setdefault(job_id, threading.Event())
                event.set()
            _update_job(db_path, job_id, state="cancelled")
        elif row["state"] == "completed":
            return delete_file(job_id)
        return Response(status_code=204)

    return app


app = create_app()
