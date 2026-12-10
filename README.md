# localTunes

**100% standalone sideloadable iOS `.ipa` + Share Extension + Liquid Glass Web Studio for converting audio, video (`MP4`/`MOV`), and YouTube links into tagged MP3s inside Apple Music — completely PC-free via `LocalDevVPN` and your pairing `.plist`.**

Live Web Studio & SideStore/AltStore Source: **https://localtunes.soliman.cfd**

---

## 60-Second Quickstart (Zero Computer Needed After Sideload)

1. **One-time sideload:** Install `LocalTunes.ipa` via [SideStore](https://sidestore.io/), AltStore, or AeroLoad (`https://localtunes.soliman.cfd/altstore-source.json`).
2. **Import your pairing `.plist` once:** Open **localTunes → Sync → Import Pairing File (`.plist`)** and select your iPhone's `.mobiledevicepairing` / `.plist` file (the same file used by SideStore).
3. **Disable Cloud Sync conflict:** Under **iOS Settings → Apps → Music**, turn off **Sync Library** so iOS permits direct local `com.apple.atc` injection.
4. **Toggle LocalDevVPN & Sync:** Turn on **LocalDevVPN** (or StosVPN on `10.7.0.1`), convert any audio/video or YouTube link, and tap **Sync to Apple Music**.

---

## Architecture Map

```text
localTunes/
├── ios/
│   ├── project.yml                  # XcodeGen spec (LocalTunes + LocalTunesShare + LAME 3.100.3 + librustunes_bridge.a)
│   ├── RustunesBridge/              # Rust aarch64-apple-ios staticlib FFI wrapping lockdownd + AFC + com.apple.atc
│   ├── Shared/                      # Shared TrackModels & Keychain IPC queue (free-cert safe)
│   ├── LocalTunes/
│   │   ├── Services/                # ID3TagWriter, MP3Converter (LAME), YTDLPMobileEngine, iTunesSyncService
│   │   └── Views/                   # Liquid Glass dock, mini-player, Library, Convert, YouTube, Sync
│   └── LocalTunesShare/             # iOS Share Sheet extension (YouTube URLs, keywords, audio, MP4/MOV)
├── server/
│   ├── main.py                      # FastAPI + FFmpeg + yt-dlp + mutagen + IPA/AltStore host
│   └── static/                      # Apple Liquid Glass web studio (WCAG >= 4.5:1 light & dark)
├── scripts/
│   ├── prepare_rustunes_ios.py      # Clones & patches fbiba/rustunes for in-process iOS staticlib build
│   ├── generate_assets.py           # Layered Apple HIG AppIcon & favicon generator
│   └── verify_design.py             # Automated WCAG contrast & Anti-AI-Slop verification
└── docs/
    ├── ARCHITECTURE.md              # LocalDevVPN loopback, com.apple.atc, LAME, and Share IPC internals
    └── DESIGN_AUDIT.md              # Apple Liquid Glass & HIG audit with computed contrast ratios
```

---

## What It Does

- **100% Standalone On-Device Apple Music Sync:** Embeds `fbiba/rustunes` (`music-protocol` + `idevice`) compiled natively for `aarch64-apple-ios`. Over `LocalDevVPN` (`10.7.0.1:62078`), `localTunes` authenticates via your pairing `.plist`, initializes the phone's `iTunesPrefs` if never synced, transfers MP3s and JPEG covers over `com.apple.afc`, and registers tracks into `MediaLibrary.sqlitedb` over `com.apple.atc`.
- **Audio & Video → MP3 on iOS:** Imports `MP3`, `WAV`, `AIFF`, `M4A`, `FLAC`, `MP4`, and `MOV` (from Files or Photos) and encodes stereo 44.1 kHz MP3 (`V0 VBR`, `320 kbps`, `192 kbps`) with static `LAME 3.100.3` and `ID3v2.3` cover art.
- **yt-dlp Mobile:** Paste any YouTube / Shorts link or enter search keywords. Resolves audio directly on your iPhone's residential IP first and falls back to `https://localtunes.soliman.cfd/api/yt/mp3` when deciphering is needed.
- **iOS Share Sheet:** Share YouTube URLs, keywords, audio tracks, or `.mov`/`.mp4` videos from Safari, YouTube, Photos, or Files straight into **localTunes**.

---

## Verified API & CLI Examples

### Check Server Health & Live IPA Size
```bash
curl -s https://localtunes.soliman.cfd/api/health
```

### Convert a Local WAV, MP4, or MOV File to Tagged MP3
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
- [Apple Liquid Glass Design Audit](docs/DESIGN_AUDIT.md)
