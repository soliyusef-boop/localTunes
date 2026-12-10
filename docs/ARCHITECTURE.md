# localTunes Architecture

## Standalone On-Device Sync Flow (PC-Free via LocalDevVPN)

```mermaid
flowchart LR
    Share["iOS Share Sheet / Files / Photos<br/>(MP3, WAV, MP4, MOV, YouTube)"] -->|"SharedQueue (Keychain + localtunes://)"| App["localTunes iOS App<br/>(SwiftUI + LAME 3.100.3)"]
    App -->|"On-device InnerTube (Residential IP)"| YT["YouTube Audio Streams"]
    App -->|"Fallback if ciphered"| Cloud["Cloud Run API<br/>https://localtunes.soliman.cfd"]
    App -->|"AVAssetReader PCM -> LAME -> ID3v2.3"| Staging["Documents/iTunes_Staging/*.mp3"]
    Plist["Imported Pairing .plist<br/>(Documents/PairingRecords)"] -->|"TLS Credentials"| Bridge["librustunes_bridge.a<br/>(aarch64-apple-ios)"]
    Staging --> Bridge
    Bridge -->|"LocalDevVPN 10.7.0.1:62078<br/>lockdownd + heartbeat + AFC + com.apple.atc"| Music["Stock iPhone Apple Music App"]
```

---

## Core Subsystems

### 1. Embedded `rustunes` Static Library (`ios/RustunesBridge/`, `scripts/prepare_rustunes_ios.py`)
- **`librustunes_bridge.a`** compiles `fbiba/rustunes` (`music-protocol` + `rustunes` + `jkcoxson/idevice`) directly for `aarch64-apple-ios`.
- **`lt_rustunes_check`**: Connects over `LocalDevVPN` (`10.7.0.1:62078`) using the user's imported `.plist`/`.mobiledevicepairing` file (`0600` permissions inside `Documents/PairingRecords`), runs Lockdown + Heartbeat + read-only `MediaLibrary.sqlitedb` inspection, and returns device & track readiness JSON.
- **`lt_rustunes_sync_push`**:
  1. If the phone has never been synced (`never_synced` / `init_unfinished`), initializes `iTunesPrefs` and the empty library anchor (`Engine::init`) automatically.
  2. If the phone was synced earlier by Finder/iTunes, runs `Engine::pull` to adopt existing tracks non-destructively.
  3. Runs `Engine::sync` with `add_only: true`, pure-Rust `image` JPEG cover verification (no `ffmpeg` binary spawned on iOS), `AFC` file transfer into `iTunes_Control/Music/`, and `com.apple.atc` metadata registration.

### 2. Native MP3 Encoder & ID3v2.3 Tagger (`ios/LocalTunes/Services/`)
- **`MP3Converter.swift`**: Decodes `MP3`, `WAV`, `AIFF`, `M4A`, `FLAC`, `MP4`, and `MOV` via `AVAssetReaderTrackOutput` into 44.1 kHz stereo 16-bit PCM, auto-captures a 600 px JPEG frame at `0.5s` for videos lacking embedded artwork, and encodes via static `LAME 3.100.3` (`V0 VBR`, `320 kbps`, `192 kbps`).
- **`ID3TagWriter.swift`**: Writes ID3v2.3 (`TIT2`, `TPE1`, `TALB`, `TYER`, `TRCK`, UTF-16LE BOM `0x01 FF FE`, `APIC` JPEG cover art) with exact 28-bit synchsafe outer header size and 32-bit big-endian frame sizes.

### 3. Share Extension IPC Without Paid Entitlements (`ios/Shared/SharedQueue.swift`)
- Free Apple ID provisioning profiles reject `com.apple.security.application-groups` (`0xe8008016`).
- `LocalTunesShare.appex` and `LocalTunes.app` share the team Keychain (`cfd.soliman.localtunes.sharedqueue`) for YouTube URLs, search keywords, and media blobs up to 12 MB, plus `UIPasteboard.general` and `CFBundleDocumentTypes` (`Open in localTunes`) for larger files.

### 4. Hybrid `yt-dlp Mobile` Pipeline (`YTDLPMobileEngine.swift` + `server/main.py`)
- Queries YouTube InnerTube (`search` and `player` `ANDROID_VR`/`IOS` contexts) straight from the iPhone's residential IP first, encoding locally with LAME.
- Falls back to `https://localtunes.soliman.cfd/api/yt/mp3` when a video stream requires JS signature deciphering.
