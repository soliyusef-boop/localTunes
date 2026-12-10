from __future__ import annotations

import datetime
import io
import json
import os
import re
import shutil
import subprocess
import tempfile
from pathlib import Path
from typing import Any, Dict, List, Optional
from urllib.parse import quote

import httpx
import yt_dlp
from fastapi import BackgroundTasks, FastAPI, File, Form, HTTPException, Query, UploadFile
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import FileResponse, JSONResponse, Response
from fastapi.staticfiles import StaticFiles
from mutagen.id3 import APIC, ID3, TALB, TIT2, TPE1, TYER, ID3NoHeaderError
from PIL import Image
from pydantic import BaseModel

BASE_DIR = Path(__file__).resolve().parent
ROOT_DIR = BASE_DIR.parent
STATIC_DIR = BASE_DIR / "static"
DIST_DIR = ROOT_DIR / "dist"
BRIDGE_PATH = ROOT_DIR / "bridge" / "localtunes_bridge.py"
IPA_PATH = DIST_DIR / "LocalTunes.ipa"

ALLOWED_QUALITY = {
    "v0": ["-q:a", "0"],
    "320k": ["-b:a", "320k"],
    "192k": ["-b:a", "192k"],
}

app = FastAPI(title="localTunes Studio & yt-dlp API", version="1.1.0")
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_methods=["*"],
    allow_headers=["*"],
)

if STATIC_DIR.exists():
    app.mount("/static", StaticFiles(directory=str(STATIC_DIR)), name="static")


def _cleanup_dir(path: str) -> None:
    shutil.rmtree(path, ignore_errors=True)


def _safe_filename(name: str, ext: str = ".mp3") -> str:
    cleaned = re.sub(r'[\\/:*?"<>|]+', "_", name).strip()
    if not cleaned:
        cleaned = "track"
    if not cleaned.lower().endswith(ext):
        cleaned += ext
    return cleaned


def _format_duration(seconds: Any) -> str:
    try:
        sec = int(float(seconds))
    except (TypeError, ValueError):
        return ""
    m, s = divmod(max(0, sec), 60)
    h, m = divmod(m, 60)
    return f"{h}:{m:02d}:{s:02d}" if h else f"{m}:{s:02d}"


def _write_id3v23(
    mp3_path: Path,
    title: str,
    artist: str,
    album: str,
    year: str,
    cover_jpeg: Optional[bytes] = None,
) -> None:
    try:
        tags = ID3(str(mp3_path))
    except ID3NoHeaderError:
        tags = ID3()

    tags.delete(str(mp3_path))
    tags = ID3()
    if title:
        tags.add(TIT2(encoding=1, text=title))
    if artist:
        tags.add(TPE1(encoding=1, text=artist))
    if album:
        tags.add(TALB(encoding=1, text=album))
    if year:
        tags.add(TYER(encoding=1, text=year))
    if cover_jpeg:
        tags.add(
            APIC(
                encoding=0,
                mime="image/jpeg",
                type=3,
                desc="",
                data=cover_jpeg,
            )
        )
    tags.save(str(mp3_path), v2_version=3)


def _normalize_jpeg(raw: bytes) -> Optional[bytes]:
    try:
        with Image.open(io.BytesIO(raw)) as img:
            rgb = img.convert("RGB")
            rgb.thumbnail((800, 800), Image.Resampling.LANCZOS)
            buf = io.BytesIO()
            rgb.save(buf, format="JPEG", quality=88)
            return buf.getvalue()
    except Exception:
        return None


def _extract_video_cover(src_path: Path, tmp_dir: Path) -> Optional[bytes]:
    thumb = tmp_dir / "thumb.jpg"
    proc = subprocess.run(
        [
            "ffmpeg",
            "-y",
            "-ss",
            "0.5",
            "-i",
            str(src_path),
            "-frames:v",
            "1",
            "-vf",
            "scale=600:-1",
            str(thumb),
        ],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        timeout=20,
    )
    if proc.returncode == 0 and thumb.exists():
        return _normalize_jpeg(thumb.read_bytes())
    return None


def _probe_duration(path: Path) -> float:
    try:
        out = subprocess.check_output(
            [
                "ffprobe",
                "-v",
                "error",
                "-show_entries",
                "format=duration",
                "-of",
                "default=noprint_wrappers=1:nokey=1",
                str(path),
            ],
            text=True,
            timeout=15,
        ).strip()
        return float(out)
    except Exception:
        return 0.0


@app.api_route("/", methods=["GET", "HEAD"])
def serve_index() -> FileResponse:
    return FileResponse(str(STATIC_DIR / "index.html"))


@app.get("/api/health")
def health() -> Dict[str, Any]:
    ffmpeg_ok = shutil.which("ffmpeg") is not None
    ipa_exists = IPA_PATH.exists()
    ipa_size = IPA_PATH.stat().st_size if ipa_exists else 0
    return {
        "status": "ok",
        "version": "1.1.0",
        "ffmpeg": ffmpeg_ok,
        "ytdlp": getattr(yt_dlp.version, "__version__", "unknown"),
        "ipaAvailable": ipa_exists,
        "ipaSizeBytes": ipa_size,
    }


@app.api_route("/download/LocalTunes.ipa", methods=["GET", "HEAD"])
def download_ipa() -> FileResponse:
    if not IPA_PATH.exists():
        raise HTTPException(status_code=404, detail="LocalTunes.ipa has not been packaged yet.")
    return FileResponse(
        path=str(IPA_PATH),
        media_type="application/octet-stream",
        filename="LocalTunes.ipa",
    )


@app.get("/bridge.py")
def download_bridge() -> Response:
    if not BRIDGE_PATH.exists():
        raise HTTPException(status_code=404, detail="Bridge script missing.")
    return Response(
        content=BRIDGE_PATH.read_text(encoding="utf-8"),
        media_type="text/x-python",
        headers={"Content-Disposition": 'inline; filename="localtunes_bridge.py"'},
    )


@app.get("/altstore-source.json")
def altstore_source() -> JSONResponse:
    ipa_size = IPA_PATH.stat().st_size if IPA_PATH.exists() else 0
    payload = {
        "name": "localTunes Repository",
        "subtitle": "On-device MP3 converter & yt-dlp Mobile for iOS",
        "description": "Convert MP3, WAV, MP4, and MOV files or pull YouTube audio via yt-dlp Mobile and push to Apple Music.",
        "iconURL": "https://localtunes.soliman.cfd/static/icon-512.png",
        "website": "https://localtunes.soliman.cfd",
        "tintColor": "#C9183B",
        "apps": [
            {
                "name": "localTunes",
                "bundleIdentifier": "cfd.soliman.localtunes",
                "developerName": "Soliman",
                "subtitle": "MP3 Converter, yt-dlp Mobile & Share Sheet",
                "localizedDescription": "Convert local audio and video (MP3, WAV, MP4, MOV) into tagged ID3v2.3 MP3s, search or download YouTube audio via yt-dlp Mobile, invoke from any Share Sheet, and push directly into Apple Music.",
                "iconURL": "https://localtunes.soliman.cfd/static/icon-512.png",
                "tintColor": "#C9183B",
                "category": "utilities",
                "versions": [
                    {
                        "version": "1.1.0",
                        "date": "2026-12-10",
                        "localizedDescription": "Standalone LocalDevVPN + pairing plist Apple Music sync (rustunes ATC engine), Liquid Glass UI, LAME 3.100.3, Share Sheet extension, and yt-dlp Mobile.",
                        "downloadURL": "https://localtunes.soliman.cfd/download/LocalTunes.ipa",
                        "size": ipa_size,
                        "minOSVersion": "16.0",
                    }
                ],
                "appPermissions": {
                    "entitlements": [],
                    "privacy": {
                        "NSLocalNetworkUsageDescription": "Discovers and pushes converted MP3s to your Mac/PC Apple Music bridge.",
                        "NSPhotoLibraryUsageDescription": "Extracts audio from Photos videos and selects album artwork.",
                    },
                },
            }
        ],
    }
    return JSONResponse(content=payload)


@app.post("/api/convert")
async def convert_media(
    background_tasks: BackgroundTasks,
    file: UploadFile = File(...),
    title: str = Form(""),
    artist: str = Form(""),
    album: str = Form("localTunes Imports"),
    year: str = Form(""),
    quality: str = Form("v0"),
    cover: Optional[UploadFile] = File(None),
) -> FileResponse:
    if not shutil.which("ffmpeg"):
        raise HTTPException(status_code=500, detail="ffmpeg is unavailable on server.")

    tmp_dir = tempfile.mkdtemp(prefix="lt_conv_")
    background_tasks.add_task(_cleanup_dir, tmp_dir)

    orig_name = file.filename or "upload.bin"
    ext = Path(orig_name).suffix.lower() or ".bin"
    src_path = Path(tmp_dir) / f"input{ext}"
    with open(src_path, "wb") as out:
        while chunk := await file.read(1024 * 1024):
            out.write(chunk)

    q_flags = ALLOWED_QUALITY.get(quality, ALLOWED_QUALITY["v0"])
    clean_title = title.strip() or Path(orig_name).stem or "Untitled Track"
    clean_artist = artist.strip() or "Unknown Artist"
    clean_album = album.strip() or "localTunes Imports"
    clean_year = year.strip() or str(datetime.datetime.now(datetime.timezone.utc).year)

    out_name = _safe_filename(f"{clean_artist} - {clean_title}", ".mp3")
    out_path = Path(tmp_dir) / out_name

    cmd = [
        "ffmpeg",
        "-y",
        "-i",
        str(src_path),
        "-vn",
        "-ar",
        "44100",
        "-ac",
        "2",
        "-codec:a",
        "libmp3lame",
        *q_flags,
        "-id3v2_version",
        "3",
        str(out_path),
    ]
    proc = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, timeout=180)
    if proc.returncode != 0 or not out_path.exists():
        raise HTTPException(status_code=400, detail=f"Conversion failed: {proc.stderr[-300:]}")

    cover_jpeg: Optional[bytes] = None
    if cover is not None:
        raw_cover = await cover.read()
        if raw_cover:
            cover_jpeg = _normalize_jpeg(raw_cover)
    elif ext in {".mp4", ".mov", ".m4v", ".webm", ".mkv"}:
        cover_jpeg = _extract_video_cover(src_path, Path(tmp_dir))

    _write_id3v23(
        out_path,
        title=clean_title,
        artist=clean_artist,
        album=clean_album,
        year=clean_year,
        cover_jpeg=cover_jpeg,
    )
    dur = _probe_duration(out_path)
    return FileResponse(
        path=str(out_path),
        media_type="audio/mpeg",
        filename=out_name,
        headers={
            "X-Track-Title": quote(clean_title, safe=" "),
            "X-Track-Artist": quote(clean_artist, safe=" "),
            "X-Track-Duration": f"{dur:.2f}",
        },
    )


async def _innertube_search(query: str) -> List[Dict[str, str]]:
    url = "https://www.youtube.com/youtubei/v1/search?prettyPrint=false"
    payload = {
        "context": {
            "client": {
                "clientName": "WEB",
                "clientVersion": "2.20241120.01.00",
                "hl": "en",
                "gl": "US",
            }
        },
        "query": query,
    }
    async with httpx.AsyncClient(timeout=12.0) as client:
        resp = await client.post(url, json=payload)
        resp.raise_for_status()
        data = resp.json()

    results: List[Dict[str, str]] = []
    seen = set()

    def walk(node: Any) -> None:
        if len(results) >= 12:
            return
        if isinstance(node, dict):
            vr = node.get("videoRenderer")
            if isinstance(vr, dict) and vr.get("videoId"):
                vid = vr["videoId"]
                if vid not in seen:
                    seen.add(vid)
                    title_runs = vr.get("title", {}).get("runs") or []
                    title_txt = "".join(r.get("text", "") for r in title_runs) or vr.get("title", {}).get("simpleText", "YouTube Track")
                    owner_runs = (
                        vr.get("ownerText", {}).get("runs")
                        or vr.get("longBylineText", {}).get("runs")
                        or []
                    )
                    channel_txt = "".join(r.get("text", "") for r in owner_runs) or "YouTube"
                    dur_txt = vr.get("lengthText", {}).get("simpleText", "")
                    results.append(
                        {
                            "id": vid,
                            "url": f"https://www.youtube.com/watch?v={vid}",
                            "title": title_txt,
                            "channel": channel_txt,
                            "duration": dur_txt,
                            "thumbnail": f"https://i.ytimg.com/vi/{vid}/hqdefault.jpg",
                        }
                    )
            for v in node.values():
                walk(v)
        elif isinstance(node, list):
            for item in node:
                walk(item)

    walk(data)
    return results


@app.get("/api/yt/search")
async def youtube_search(q: str = Query(..., min_length=1)) -> Dict[str, Any]:
    clean = q.strip()
    items: List[Dict[str, str]] = []
    try:
        items = await _innertube_search(clean)
    except Exception:
        items = []

    if not items:
        try:
            ydl_opts = {
                "quiet": True,
                "no_warnings": True,
                "extract_flat": "in_playlist",
                "skip_download": True,
            }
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
async def youtube_to_mp3(req: YTDownloadRequest, background_tasks: BackgroundTasks) -> FileResponse:
    query = req.queryOrUrl.strip()
    if not query:
        raise HTTPException(status_code=400, detail="queryOrUrl is required.")

    target = query
    if not (query.startswith("http://") or query.startswith("https://")):
        hits = await _innertube_search(query)
        if hits:
            target = hits[0]["url"]
        else:
            target = f"ytsearch1:{query}"

    tmp_dir = tempfile.mkdtemp(prefix="lt_yt_")
    background_tasks.add_task(_cleanup_dir, tmp_dir)

    q_flags = ALLOWED_QUALITY.get(req.quality, ALLOWED_QUALITY["v0"])
    out_template = str(Path(tmp_dir) / "%(id)s.%(ext)s")
    ydl_opts = {
        "format": "bestaudio/best",
        "outtmpl": out_template,
        "quiet": True,
        "no_warnings": True,
        "noplaylist": True,
        "extractor_args": {"youtube": {"player_client": ["ios", "android_vr", "mweb", "web"]}},
    }

    try:
        with yt_dlp.YoutubeDL(ydl_opts) as ydl:
            info = ydl.extract_info(target, download=True)
            if "entries" in info and info["entries"]:
                info = info["entries"][0]
            downloaded_path = Path(ydl.prepare_filename(info))
    except Exception as exc:
        raise HTTPException(
            status_code=502,
            detail=(
                f"Cloud extractor hit a YouTube upstream restriction ({str(exc)[:180]}). "
                "Use the localTunes iOS app to extract directly on your residential IP."
            ),
        )

    if not downloaded_path.exists():
        files = list(Path(tmp_dir).glob("*"))
        if not files:
            raise HTTPException(status_code=502, detail="Audio download produced no file.")
        downloaded_path = files[0]

    resolved_title = req.title.strip() or info.get("title") or "YouTube Audio"
    resolved_artist = req.artist.strip() or info.get("artist") or info.get("uploader") or "YouTube"
    resolved_album = req.album.strip() or "YouTube · localTunes"
    duration = float(info.get("duration") or 0)
    video_id = info.get("id") or ""

    mp3_name = _safe_filename(f"{resolved_artist} - {resolved_title}", ".mp3")
    mp3_path = Path(tmp_dir) / mp3_name

    proc = subprocess.run(
        [
            "ffmpeg",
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
        raise HTTPException(status_code=500, detail="MP3 encoding failed.")

    cover_jpeg: Optional[bytes] = None
    thumb_url = info.get("thumbnail") or (f"https://i.ytimg.com/vi/{video_id}/hqdefault.jpg" if video_id else None)
    if thumb_url:
        try:
            async with httpx.AsyncClient(timeout=8.0) as client:
                t_resp = await client.get(thumb_url)
                if t_resp.status_code == 200:
                    cover_jpeg = _normalize_jpeg(t_resp.content)
        except Exception:
            pass

    _write_id3v23(
        mp3_path,
        title=resolved_title,
        artist=resolved_artist,
        album=resolved_album,
        year=str(datetime.datetime.now(datetime.timezone.utc).year),
        cover_jpeg=cover_jpeg,
    )

    if duration <= 0:
        duration = _probe_duration(mp3_path)

    return FileResponse(
        path=str(mp3_path),
        media_type="audio/mpeg",
        filename=mp3_name,
        headers={
            "X-Track-Title": quote(resolved_title, safe=" "),
            "X-Track-Artist": quote(resolved_artist, safe=" "),
            "X-Track-Duration": f"{duration:.2f}",
        },
    )
