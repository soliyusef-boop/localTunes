#!/usr/bin/env python3
"""
Lightweight homelab yt-dlp + ffmpeg MP3 extractor for localTunes iOS.
Run on a LAN PC (residential IP) and point localTunes Sync -> Backend URL
to http://<LAN_IP>:8787 to bypass datacenter YouTube bot checks without rebuilding the IPA.
"""
from __future__ import annotations

import os
import re
import shutil
import subprocess
import tempfile
from pathlib import Path
from typing import Any, Dict, List
from urllib.parse import quote

import yt_dlp
from fastapi import BackgroundTasks, FastAPI, HTTPException, Query
from fastapi.responses import FileResponse
from pydantic import BaseModel

try:
    import imageio_ffmpeg
    FFMPEG_BIN = imageio_ffmpeg.get_ffmpeg_exe()
except Exception:
    FFMPEG_BIN = shutil.which("ffmpeg") or "ffmpeg"

app = FastAPI(title="localTunes Homelab Extractor", version="1.1.0")

ALLOWED_QUALITY: Dict[str, List[str]] = {
    "320": ["-b:a", "320k"],
    "256": ["-b:a", "256k"],
    "192": ["-b:a", "192k"],
    "v0": ["-q:a", "0"],
    "v2": ["-q:a", "2"],
}


def _cleanup_dir(path: str) -> None:
    shutil.rmtree(path, ignore_errors=True)


def _safe_filename(name: str, ext: str = ".mp3") -> str:
    cleaned = re.sub(r'[\\/:*?"<>|]+', "_", name).strip(" .")
    return f"{cleaned or 'track'}{ext}"


def _format_duration(seconds: Any) -> str:
    try:
        total = int(float(seconds))
    except Exception:
        return ""
    m, s = divmod(max(0, total), 60)
    h, m = divmod(m, 60)
    return f"{h}:{m:02d}:{s:02d}" if h else f"{m}:{s:02d}"


@app.get("/api/health")
def health() -> Dict[str, Any]:
    return {
        "ok": True,
        "mode": "homelab",
        "ffmpeg": FFMPEG_BIN,
        "ytdlp": yt_dlp.version.__version__,
    }


@app.get("/api/yt/search")
def youtube_search(q: str = Query(..., min_length=1)) -> Dict[str, Any]:
    clean = q.strip()
    items: List[Dict[str, str]] = []
    ydl_opts = {
        "quiet": True,
        "no_warnings": True,
        "extract_flat": "in_playlist",
        "skip_download": True,
    }
    try:
        with yt_dlp.YoutubeDL(ydl_opts) as ydl:
            info = ydl.extract_info(f"ytsearch8:{clean}", download=False)
            for entry in (info or {}).get("entries") or []:
                vid = entry.get("id")
                if not vid:
                    continue
                items.append(
                    {
                        "id": vid,
                        "url": entry.get("url") or f"https://www.youtube.com/watch?v={vid}",
                        "title": entry.get("title") or "YouTube Audio",
                        "channel": entry.get("uploader") or entry.get("channel") or "YouTube",
                        "duration": _format_duration(entry.get("duration")),
                        "thumbnail": f"https://i.ytimg.com/vi/{vid}/hqdefault.jpg",
                    }
                )
    except Exception as exc:
        raise HTTPException(status_code=502, detail=f"YouTube search unavailable: {exc}")
    return {"query": clean, "items": items}


class YTDownloadRequest(BaseModel):
    queryOrUrl: str
    title: str = ""
    artist: str = ""
    album: str = "YouTube · localTunes"
    quality: str = "v0"


@app.post("/api/yt/mp3")
def youtube_to_mp3(req: YTDownloadRequest, background_tasks: BackgroundTasks) -> FileResponse:
    query = req.queryOrUrl.strip()
    if not query:
        raise HTTPException(status_code=400, detail="queryOrUrl is required.")

    target = query if (query.startswith("http://") or query.startswith("https://")) else f"ytsearch1:{query}"
    tmp_dir = tempfile.mkdtemp(prefix="lt_yt_")
    background_tasks.add_task(_cleanup_dir, tmp_dir)

    q_flags = ALLOWED_QUALITY.get(req.quality, ALLOWED_QUALITY["v0"])
    out_template = str(Path(tmp_dir) / "%(id)s.%(ext)s")

    info = None
    downloaded_path = None
    last_exc: Exception | None = None
    client_attempts: List[List[str] | None] = [None, ["web_safari"], ["ios"], ["android_vr"]]
    for clients in client_attempts:
        ydl_opts: Dict[str, Any] = {
            "format": "bestaudio/best",
            "outtmpl": out_template,
            "quiet": True,
            "no_warnings": True,
            "noplaylist": True,
        }
        if clients is not None:
            ydl_opts["extractor_args"] = {"youtube": {"player_client": clients}}
        try:
            with yt_dlp.YoutubeDL(ydl_opts) as ydl:
                info = ydl.extract_info(target, download=True)
                if "entries" in info and info["entries"]:
                    info = info["entries"][0]
                downloaded_path = Path(ydl.prepare_filename(info))
            break
        except Exception as exc:
            last_exc = exc
            for f in Path(tmp_dir).glob("*"):
                f.unlink(missing_ok=True)
            continue

    if info is None or downloaded_path is None:
        raise HTTPException(status_code=502, detail=f"Homelab yt-dlp failed: {str(last_exc)[:220]}")

    if not downloaded_path.exists():
        files = list(Path(tmp_dir).glob("*"))
        if not files:
            raise HTTPException(status_code=502, detail="Audio download produced no file.")
        downloaded_path = files[0]

    resolved_title = req.title.strip() or info.get("title") or "YouTube Audio"
    resolved_artist = req.artist.strip() or info.get("artist") or info.get("uploader") or "YouTube"
    duration = float(info.get("duration") or 0)

    mp3_name = _safe_filename(f"{resolved_artist} - {resolved_title}", ".mp3")
    mp3_path = Path(tmp_dir) / mp3_name

    proc = subprocess.run(
        [
            FFMPEG_BIN,
            "-y",
            "-i",
            str(downloaded_path),
            "-vn",
            "-ar",
            "44100",
            "-ac",
            "2",
            "-codec:a",
            "libmp3lame",
            *q_flags,
            str(mp3_path),
        ],
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
        timeout=180,
    )
    if proc.returncode != 0 or not mp3_path.exists():
        raise HTTPException(status_code=500, detail=f"MP3 encoding failed: {proc.stderr[-200:]}")

    headers = {
        "X-Track-Title": quote(resolved_title, safe=" "),
        "X-Track-Artist": quote(resolved_artist, safe=" "),
        "X-Track-Duration": f"{duration:.2f}",
    }
    return FileResponse(path=str(mp3_path), media_type="audio/mpeg", filename=mp3_name, headers=headers)


if __name__ == "__main__":
    import uvicorn
    port = int(os.environ.get("PORT", "8787"))
    uvicorn.run(app, host="0.0.0.0", port=port)
