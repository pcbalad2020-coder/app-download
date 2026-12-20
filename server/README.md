# LAQTA Download API

This FastAPI service extracts public media metadata with yt-dlp, downloads the
requested format, and uses FFmpeg to merge separate audio/video streams or
extract audio. It does not accept cookies, bypass DRM, or access private or
authenticated content. Use it only for media you own or are authorized to save,
and comply with each platform's terms.

## Requirements and startup

- Python 3.10+
- FFmpeg and ffprobe installed and available on `PATH`
- An API token shared with the Flutter build
- A public HTTPS reverse proxy for access from real Android/iOS devices

```powershell
Set-Location server
python -m venv .venv
.\.venv\Scripts\Activate.ps1
python -m pip install -r requirements.txt
$env:LAQTA_API_TOKEN = 'replace-with-a-long-random-secret'
$env:LAQTA_DATA_DIR = 'D:\laqta-downloads'
python -m uvicorn app:app --host 127.0.0.1 --port 8000
```

For a container image, build from `server` and persist `/data`:

```powershell
docker build -t laqta-download-api .
docker run --rm -p 127.0.0.1:8000:8000 `
  -e LAQTA_API_TOKEN='replace-with-a-long-random-secret' `
  -v laqta-download-data:/data laqta-download-api
```

For production, run behind an HTTPS reverse proxy and bind Uvicorn only to a
private interface. The API requires `Authorization: Bearer <token>` on every
operation except `/health`. Do not expose a shared token in a public mobile
release as a substitute for user authentication; put the service behind an
authenticated API gateway for public distribution. Limit network egress at the
host/firewall too.

The SQLite database and media are stored under `LAQTA_DATA_DIR`. Jobs are
resumed after a service restart. By default, at most two downloads run
concurrently, eight jobs can be queued or active, and each file is limited to
4 GiB. Set `LAQTA_MAX_WORKERS`, `LAQTA_MAX_ACTIVE_JOBS`, and
`LAQTA_MAX_FILE_SIZE_MB` to tune these limits.

## Flutter configuration

Build the app with the server's HTTPS origin and the matching development
token:

```powershell
flutter run --dart-define=LAQTA_API_BASE_URL=https://api.example.com --dart-define=LAQTA_API_TOKEN=replace-with-a-long-random-secret
```

The current UI and local file library are retained. The browser's existing
download action asks the service for formats when configured, then downloads
the selected completed file into the app's local library. Without a configured
server URL, the existing on-device direct-media flow remains available.

## API

- `POST /api/inspect` with `{"url":"https://..."}`: title, thumbnail, duration,
  and selectable formats.
- `POST /api/jobs`: `url`, `format_id`, optional `audio_only`, `merge_audio`,
  and `filename`; returns a job ID.
- `GET /api/jobs/{id}`: queued/downloading/processing/completed status,
  byte counts, progress, speed, and ETA.
- `GET /api/jobs/{id}/file`: completed media.
- `GET /api/files` and `DELETE /api/files/{id}`: manage server-side files.
- `DELETE /api/jobs/{id}`: cancel an active job and discard its output.

Only HTTPS URLs from the supported public platforms are accepted. Private
addresses, credentials in URLs, arbitrary hosts, playlists, and invalid format
IDs are rejected.

## Tests

```powershell
python -m pip install -r requirements-dev.txt
python -m pytest
```
