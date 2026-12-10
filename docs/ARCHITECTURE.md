# localTunes Architecture

## System Overview

```mermaid
flowchart LR
    Share["iOS Share Sheet<br/>(YouTube / Safari / Photos / Files)"] -->|"SharedQueue (Keychain + localtunes://)"| App["localTunes iOS App<br/>(SwiftUI + LAME 3.100.3)"]
    Picker["Files / PhotosPicker<br/>(MP3, WAV, AIFF, M4A, MP4, MOV)"] --> App
    App -->|"On-device InnerTube (Residential IP)"| YT["YouTube Audio Streams"]
    App -->|"Fallback if ciphered"| Cloud["Cloud Run API<br/>https://localtunes.soliman.cfd"]
    App -->|"AVAssetReader PCM -> LAME -> ID3v2.3"| Staging["Documents/iTunes_Staging/*.mp3"]
    Staging -->|"Mode A: Wi-Fi HTTP POST /ingest"| Bridge["localtunes_bridge.py<br/>(Mac/PC Automatically Add to Music)"]
    Bridge -->|"iCloud Sync Library Upload"| AppleMusic["Apple Music App (All Devices)"]
    Staging -->|"Mode B: Loopback 10.7.0.1:62078"| Lockdown["lockdownd Pairing Probe"]
    Staging -->|"Mode C: UIFileSharingEnabled"| Files["iOS Files / Finder USB"]
```

---

## Core Subsystems

### 1. Native MP3 Encoder & ID3v2.3 Tagger (`ios/LocalTunes/Services/`)
- **`MP3Converter.swift`**: Inspects audio/video assets via `AVURLAsset`, automatically captures a 600 px JPEG frame at `0.5s` when converting `.mp4` or `.mov` videos without embedded artwork, decodes any audio track into stereo 44.1 kHz 16-bit interleaved PCM via `AVAssetReaderTrackOutput`, and encodes with static `LAME 3.100.3` (`V0 VBR`, `320 kbps CBR`, or `192 kbps CBR`). Existing `.mp3` files use a fast tag-rewrite path unless re-encoding is explicitly requested.
- **`ID3TagWriter.swift`**: Strips any pre-existing ID3v2 header, constructs an `ID3` v2.3.0 header with a 28-bit synchsafe outer length, encodes `TIT2`, `TPE1`, `TALB`, `TYER`, and `TRCK` frames as UTF-16LE with BOM (`0x01 FF FE`), and embeds `APIC` front-cover JPEG artwork (`0x03`).

### 2. Share Extension IPC Without Paid Entitlements (`ios/Shared/SharedQueue.swift`, `ios/LocalTunesShare/`)
- Free Apple ID provisioning profiles reject `com.apple.security.application-groups` during `installd` verification (`0xe8008016`).
- `LocalTunesShare.appex` and `LocalTunes.app` share the same `<TEAM_ID>.*` Keychain access group automatically:
  - YouTube URLs, search keywords, and media blobs up to 12 MB pass through `SharedQueue` (`kSecClassGenericPassword`, service `cfd.soliman.localtunes.sharedqueue`) and launch `localtunes://ingest?...` via `UIResponder` chain traversal.
  - Larger `.mov`/`.mp4`/`.wav` files also work via `UIPasteboard.general` fallback and `CFBundleDocumentTypes` (`Open in localTunes`).

### 3. Hybrid `yt-dlp Mobile` Pipeline (`YTDLPMobileEngine.swift` + `server/main.py`)
1. **On-device residential extraction**: Queries YouTube InnerTube `search` and `player` (`ANDROID_VR` / `IOS` client contexts) straight from the iPhone's residential IP, downloads the audio stream, and encodes to tagged MP3 locally with LAME.
2. **Cloud Run `yt-dlp` + FFmpeg fallback**: When a video requires JS signature deciphering, `localTunes` posts to `POST /api/yt/mp3` on `https://localtunes.soliman.cfd`, which runs `yt-dlp` + `ffmpeg -codec:a libmp3lame` + `mutagen.id3` (v2.3) and returns the tagged MP3.

### 4. Apple Music / iTunes Sync Modes (`iTunesSyncService.swift` + `bridge/localtunes_bridge.py`)

| Mode | When to Use | How It Works | Notes |
| --- | --- | --- | --- |
| **Wi-Fi Auto-Import Bridge** | **Recommended** (works with *iCloud Sync Library* ON) | `localtunes_bridge.py` receives `POST /ingest` MP3s and drops them into Apple Music / iTunes's `Automatically Add to Music` folder. | Zero risk of overwriting existing tracks; syncs across iPhone, iPad, Mac, and Windows via iCloud Music Library. |
| **On-Device Loopback (`lockdownd`)** | *Sync Library* OFF (local USB/Wi-Fi library mode) | Imports `.mobiledevicepairing` / `.plist`, probes `10.7.0.1:62078` & `127.0.0.1:62078` with a `QueryType` plist handshake. | Apple blocks `atc` local database injection when *Settings → Music → Sync Library* is enabled. |
| **Files & Finder USB Export** | Offline or direct Mac/PC drag-and-drop | Exposes `Documents/iTunes_Staging` via `UIFileSharingEnabled` and system `ShareLink`. | Drag `.mp3` files directly into iTunes / Apple Music on desktop. |
