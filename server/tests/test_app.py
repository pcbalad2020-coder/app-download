from __future__ import annotations

from pathlib import Path
import time

import pytest
from fastapi import HTTPException
from fastapi.testclient import TestClient

from server import app as download_app
from server.app import Settings, _format_info, _selector_for, validate_source_url


@pytest.fixture
def client(tmp_path: Path):
    app = download_app.create_app(
        Settings(data_dir=tmp_path, api_token="test-token", max_workers=1)
    )
    with TestClient(app) as test_client:
        yield test_client


def test_health_does_not_require_auth(client: TestClient) -> None:
    response = client.get("/health")
    assert response.status_code == 200
    assert response.json() == {"status": "ok"}


def test_api_requires_bearer_token(client: TestClient) -> None:
    response = client.post(
        "/api/inspect",
        json={"url": "https://youtube.com/watch?v=abc"},
    )
    assert response.status_code == 401


def test_inspect_returns_metadata_and_format_choices(
    client: TestClient, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setattr(download_app, "_resolve_public_host", lambda host: None)
    monkeypatch.setattr(
        download_app,
        "_extract_info",
        lambda url: {
            "title": "Sample video",
            "duration": 7382,
            "formats": [
                {
                    "format_id": "22",
                    "ext": "mp4",
                    "height": 720,
                    "vcodec": "avc1",
                    "acodec": "mp4a",
                }
            ],
        },
    )
    response = client.post(
        "/api/inspect",
        headers={"Authorization": "Bearer test-token"},
        json={"url": "https://youtube.com/watch?v=abc"},
    )

    assert response.status_code == 200
    assert response.json()["title"] == "Sample video"
    assert response.json()["duration"] == 7382
    assert response.json()["formats"][0]["format_id"] == "22"


@pytest.mark.parametrize(
    "url",
    [
        "http://youtube.com/watch?v=abc",
        "https://youtube.com.evil.test/watch?v=abc",
        "https://user:pass@youtube.com/watch?v=abc",
        "https://127.0.0.1/watch?v=abc",
    ],
)
def test_rejects_non_https_or_untrusted_urls(url: str) -> None:
    with pytest.raises(HTTPException):
        validate_source_url(url)


def test_format_info_excludes_unplayable_and_invalid_format_ids() -> None:
    result = _format_info(
        {
            "title": "Sample",
            "formats": [
                {
                    "format_id": "137",
                    "ext": "mp4",
                    "height": 1080,
                    "vcodec": "avc1.640028",
                    "acodec": "none",
                },
                {
                    "format_id": "bad/id",
                    "vcodec": "avc1",
                    "acodec": "none",
                },
                {
                    "format_id": "storyboard",
                    "vcodec": "none",
                    "acodec": "none",
                },
            ],
        }
    )

    assert result["title"] == "Sample"
    assert [item["format_id"] for item in result["formats"]] == ["137"]
    assert result["formats"][0]["has_video"] is True
    assert result["formats"][0]["has_audio"] is False


def test_video_only_format_uses_audio_mux_when_requested() -> None:
    info = {
        "formats": [
            {"format_id": "137", "vcodec": "avc1", "acodec": "none"},
            {"format_id": "140", "vcodec": "none", "acodec": "mp4a"},
        ]
    }
    from server.app import JobRequest

    request = JobRequest(
        url="https://youtube.com/watch?v=abc",
        format_id="137",
        merge_audio=True,
    )
    assert _selector_for(info, request) == "137+bestaudio"


def test_job_download_listing_and_file_deletion(
    client: TestClient, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setattr(download_app, "_resolve_public_host", lambda host: None)
    metadata = {
        "title": "Sample",
        "formats": [
            {"format_id": "22", "vcodec": "avc1", "acodec": "mp4a"}
        ],
    }
    monkeypatch.setattr(download_app, "_extract_info", lambda url: metadata)

    class FakeYoutubeDL:
        def __init__(self, options):
            self.options = options

        def __enter__(self):
            return self

        def __exit__(self, *_args):
            return None

        def extract_info(self, url, download=False):
            if download:
                output = self.options["outtmpl"].replace("%(ext)s", "mp4")
                Path(output).write_bytes(b"fake-media")
                for hook in self.options["progress_hooks"]:
                    hook({"status": "finished"})
            return metadata

    monkeypatch.setattr(download_app, "YoutubeDL", FakeYoutubeDL)
    headers = {"Authorization": "Bearer test-token"}
    response = client.post(
        "/api/jobs",
        headers=headers,
        json={
            "url": "https://youtube.com/watch?v=abc",
            "format_id": "22",
            "filename": "sample",
        },
    )
    assert response.status_code == 202
    job_id = response.json()["id"]

    status = {}
    for _ in range(50):
        status_response = client.get(f"/api/jobs/{job_id}", headers=headers)
        status = status_response.json()
        if status["state"] in {"completed", "failed"}:
            break
        time.sleep(0.02)

    assert status["state"] == "completed", status
    file_response = client.get(f"/api/jobs/{job_id}/file", headers=headers)
    assert file_response.content == b"fake-media"
    assert client.get("/api/files", headers=headers).json()[0]["id"] == job_id
    assert client.delete(f"/api/files/{job_id}", headers=headers).status_code == 204
    assert client.get("/api/files", headers=headers).json() == []
