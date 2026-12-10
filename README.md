# localTunes

**Sideloadable iOS `.ipa` + Share Extension + Web Studio for converting audio, video (`MP4`/`MOV`), and YouTube links into ID3v2.3-tagged MP3s ready for Apple Music & iTunes.**

Live Studio & AltStore/SideStore Source: **https://localtunes.soliman.cfd**

---

## 60-Second Quickstart

### 1. Sideload onto iPhone / iPad
- **SideStore / AltStore:** Add repository source `https://localtunes.soliman.cfd/altstore-source.json` or tap **Add to SideStore** / **Add to AltStore** on [localtunes.soliman.cfd](https://localtunes.soliman.cfd).
- **Direct IPA / AeroLoad / Sideloadly:** Download `LocalTunes.ipa` from [localtunes.soliman.cfd/download/LocalTunes.ipa](https://localtunes.soliman.cfd/download/LocalTunes.ipa) or GitHub Releases and install with your Apple ID.

### 2. Enable Apple Music Wi-Fi Auto-Import (Optional, Sync-Library Safe)
Run the zero-dependency companion bridge on the Mac or Windows PC signed into your Apple Music / iTunes library:

```bash
curl -fsSL https://localtunes.soliman.cfd/bridge.py | python3 -
```

Enter the printed `http://<LAN-IP>:8765` URL inside **localTunes → Sync → Bridge URL** to push converted MP3s straight into Apple Music's **Automatically Add to Music** folder.

---

## Architecture Map

```text
localTunes/
├── ios/
│   ├── project.yml                  # XcodeGen spec (LocalTunes + LocalTunesShare + LAME 3.100.3)
│   ├── Shared/                      # Shared TrackModels & Keychain IPC queue (free-cert safe)
│   ├── LocalTunes/
│   │   ├── Services/                # ID3TagWriter, MP3Converter (LAME), YTDLPMobileEngine, AudioPlayerManager, iTunesSyncService
│   │   └── Views/                   # Library, Import (Files + Photos), YouTube (yt-dlp Mobile), Sync, TrackEditorSheet
│   └── LocalTunesShare/             # iOS Share Sheet extension (YouTube URLs, keywords, audio, MP4/MOV)
├── server/
│   ├── main.py                      # FastAPI + FFmpeg + yt-dlp + mutagen + IPA/AltStore host
│   └── static/                      # Apple HIG two-column studio (light/dark, WCAG >= 4.5:1)
├── bridge/
│   └── localtunes_bridge.py         # Mac/Windows Apple Music hot-folder HTTP receiver
├── scripts/
│   ├── generate_assets.py           # Layered Apple HIG AppIcon & favicon generator
│   └── verify_design.py             # Automated WCAG contrast & Anti-AI-Slop check
└── docs/
    ├── ARCHITECTURE.md              # Protocol details, Share IPC, and sync mode matrix
    └── DESIGN_AUDIT.md              # Apple HIG 5-lens review & computed contrast table
```

---

## What It Does

- **Audio & Video → MP3 on iOS:** Imports `MP3`, `WAV`, `AIFF`, `M4A`, `FLAC`, `MP4`, and `MOV` (from Files or Photos) and encodes stereo 44.1 kHz MP3 (`V0 VBR`, `320 kbps`, `192 kbps`) with static `LAME 3.100.3` and embedded `ID3v2.3` cover art.
- **yt-dlp Mobile:** Paste any YouTube / Shorts link or enter search keywords. Resolves audio on-device first using residential InnerTube streams and falls back automatically to `https://localtunes.soliman.cfd/api/yt/mp3` when deciphering is required.
- **iOS Share Sheet:** Share a YouTube link, search text, audio track, or `.mov`/`.mp4` video from Safari, YouTube, Photos, or Files straight into **localTunes**.
- **ID3v2.3 Tag & Artwork Editor:** Edit Title, Artist, Album, Year, Track Number, and front-cover JPEG artwork before pushing to Apple Music.

---

## Verified API & CLI Examples

### Check Server Health
```bash
curl -s https://localtunes.soliman.cfd/api/health
```

### Convert a Local WAV/MP4/MOV File to Tagged MP3
```bash
curl -X POST https://localtunes.soliman.cfd/api/convert \
  -F "file=@sample.mov" \
  -F "title=Midnight Session" \
  -F "artist=Soliman" \
  -F "quality=v0" \
  -o output.mp3
```

### Search YouTube via API
```bash
curl -s "https://localtunes.soliman.cfd/api/yt/search?q=lofi+beats"
```

### Sign & Install Locally with AeroLoad (`zsign` + `pymobiledevice3`)
```powershell
.\zsign.exe -k "$env:APPDATA\Sideloadly\key.pem" -c "$env:APPDATA\Sideloadly\cert-soliyusef@proton.me.pem" -m profiles\<profile>.mobileprovision -o dist\LocalTunes-signed.ipa dist\LocalTunes.ipa
py -m pymobiledevice3 apps install dist\LocalTunes-signed.ipa
```

---

## Further Reading

- [Architecture & Protocol Deep Dive](docs/ARCHITECTURE.md)
- [Apple HIG Design Review & Contrast Audit](docs/DESIGN_AUDIT.md)
