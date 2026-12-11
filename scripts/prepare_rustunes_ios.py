#!/usr/bin/env python3
"""
Clones fbiba/rustunes and prepares an aarch64-apple-ios staticlib workspace:
1) Adds crates/rustunes-ios-ffi (from ios/RustunesBridge) as a workspace member.
2) Enables pure-Rust JPEG & PNG support in `image` so artwork raster verification
   works in-process on iOS without spawning `ffmpeg`.
3) Adds `DeviceConfig::over_wifi_with_pairing_dir(...)` to point Wi-Fi/loopback
   pairing lookups at the iOS app's Documents/PairingRecords directory.
"""

from __future__ import annotations

import shutil
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BUILD_DIR = ROOT / "build" / "rustunes-src"
BRIDGE_SRC = ROOT / "ios" / "RustunesBridge"


def clone_rustunes() -> None:
    if BUILD_DIR.exists():
        shutil.rmtree(BUILD_DIR)
    BUILD_DIR.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(
        [
            "git",
            "clone",
            "--depth",
            "1",
            "--branch",
            "master",
            "https://github.com/fbiba/rustunes.git",
            str(BUILD_DIR),
        ],
        check=True,
    )


def patch_workspace_cargo() -> None:
    cargo_path = BUILD_DIR / "Cargo.toml"
    txt = cargo_path.read_text(encoding="utf-8")

    old_members = 'members = ["crates/music-protocol", "crates/rustunes"]'
    new_members = 'members = ["crates/music-protocol", "crates/rustunes", "crates/rustunes-ios-ffi"]'
    assert old_members in txt, "Unexpected members line in rustunes Cargo.toml"
    txt = txt.replace(old_members, new_members, 1)

    old_image = 'image = { version = "=0.25.10", default-features = false, features = ["gif", "bmp", "tiff"] }'
    new_image = 'image = { version = "=0.25.10", default-features = false, features = ["jpeg", "png", "gif", "bmp", "tiff"] }'
    assert old_image in txt, "Unexpected image line in rustunes Cargo.toml"
    txt = txt.replace(old_image, new_image, 1)

    cargo_path.write_text(txt, encoding="utf-8")

    rustunes_cargo = BUILD_DIR / "crates" / "rustunes" / "Cargo.toml"
    rc_txt = rustunes_cargo.read_text(encoding="utf-8")
    if "image.workspace = true" not in rc_txt:
        rc_txt = rc_txt.replace("idevice.workspace = true\n", "idevice.workspace = true\nimage.workspace = true\n", 1)
        rustunes_cargo.write_text(rc_txt, encoding="utf-8")

    # Copy our FFI crate inside crates/rustunes-ios-ffi
    dest = BUILD_DIR / "crates" / "rustunes-ios-ffi"
    if dest.exists():
        shutil.rmtree(dest)
    shutil.copytree(BRIDGE_SRC, dest)


def patch_device_rs() -> None:
    dev_path = BUILD_DIR / "crates" / "rustunes" / "src" / "engine" / "execution" / "device.rs"
    txt = dev_path.read_text(encoding="utf-8")
    target = "    pub fn over_wifi(mut self, address: Option<IpAddr>, remembered: Option<PathBuf>) -> Self {"
    addition = """    pub fn over_wifi_with_pairing_dir(
        mut self,
        address: Option<IpAddr>,
        pairing_records: PathBuf,
    ) -> Self {
        self.wifi = Some(WifiConfig {
            address,
            pairing_records,
            remembered: None,
            fallback: None,
        });
        self
    }

"""
    assert target in txt, "Could not locate over_wifi in device.rs"
    txt = txt.replace(target, addition + target, 1)
    dev_path.write_text(txt, encoding="utf-8")


def patch_artwork_rs() -> None:
    art_path = BUILD_DIR / "crates" / "rustunes" / "src" / "engine" / "verification" / "artwork.rs"
    txt = art_path.read_text(encoding="utf-8")

    # Replace decode_batch body with pure-Rust JPEG decoding
    start_batch = txt.find("fn decode_batch(")
    end_batch = txt.find("fn frame_hashes(", start_batch)
    assert start_batch != -1 and end_batch != -1, "Could not locate decode_batch in artwork.rs"

    new_batch = """fn decode_batch(
    renditions: &[HeldRendition],
    control: &Control,
) -> Result<Vec<DecodedRenditionRaster>> {
    control.check()?;
    let mut decoded = Vec::with_capacity(renditions.len());
    for r in renditions {
        let mut held = r.held.try_clone()?;
        let (before, width, height) = held_geometry(&mut held, r.edge, r.bytes, r.sha256)?;
        let expected_rgb_bytes = renditions::rgb24_bytes(width, height)?;
        let digest = decode_jpeg_to_bound(held, expected_rgb_bytes, control.deadline.into_std(), Arc::clone(&control.cancelled))?;
        ensure!(
            unchanged(&before, &r.held.metadata()?),
            "held JPEG changed across hashing/decoding"
        );
        decoded.push(DecodedRenditionRaster {
            width,
            height,
            rgb24_sha256: digest,
        });
    }
    control.check()?;
    Ok(decoded)
}

"""
    txt = txt[:start_batch] + new_batch + txt[end_batch:]

    # Replace decode_jpeg_to_bound with pure-Rust image crate JPEG decoder
    start_single = txt.find("fn decode_jpeg_to_bound(")
    end_single = txt.find("struct Log {", start_single)
    assert start_single != -1 and end_single != -1, "Could not locate decode_jpeg_to_bound in artwork.rs"

    new_single = """fn decode_jpeg_to_bound(
    mut held: File,
    expected_rgb_bytes: u64,
    _deadline: std::time::Instant,
    cancelled: Arc<AtomicBool>,
) -> Result<[u8; 32]> {
    ensure!(!cancelled.load(Ordering::Relaxed), "JPEG decode cancelled");
    let metadata_before = held.metadata()?;
    held.rewind()?;
    let mut bytes = Vec::new();
    held.by_ref().take(MAX_IMAGE_BYTES + 1).read_to_end(&mut bytes)?;
    ensure!(bytes.len() as u64 <= MAX_IMAGE_BYTES, "held JPEG exceeds bound");
    let img = image::load_from_memory_with_format(&bytes, image::ImageFormat::Jpeg)
        .context("decoding JPEG via pure-Rust decoder")?;
    let rgb = img.to_rgb8();
    let raw = rgb.as_raw();
    ensure!(raw.len() as u64 == expected_rgb_bytes, "decoded JPEG pixel size differs");
    let digest: [u8; 32] = Sha256::digest(raw).into();
    let after = held.metadata()?;
    ensure!(
        metadata_before.dev() == after.dev()
            && metadata_before.ino() == after.ino()
            && metadata_before.len() == after.len()
            && metadata_before.mtime() == after.mtime()
            && metadata_before.mtime_nsec() == after.mtime_nsec()
            && metadata_before.ctime() == after.ctime()
            && metadata_before.ctime_nsec() == after.ctime_nsec(),
        "held JPEG changed during decode"
    );
    Ok(digest)
}

"""
    txt = txt[:start_single] + new_single + txt[end_single:]
    art_path.write_text(txt, encoding="utf-8")


def patch_custody_rs() -> None:
    custody_path = (
        BUILD_DIR
        / "crates"
        / "music-protocol"
        / "src"
        / "catalogue"
        / "sqlite"
        / "tables"
        / "custody.rs"
    )
    txt = custody_path.read_text(encoding="utf-8")
    old = "*libc::__errno_location() = 0;"
    new = """#[cfg(target_vendor = "apple")]
                {
                    *libc::__error() = 0;
                }
                #[cfg(not(target_vendor = "apple"))]
                {
                    *libc::__errno_location() = 0;
                }"""
    if old in txt:
        txt = txt.replace(old, new, 1)
        custody_path.write_text(txt, encoding="utf-8")


def patch_current_and_flac_rs() -> None:
    current_path = BUILD_DIR / "crates" / "rustunes" / "src" / "engine" / "state" / "current.rs"
    ctxt = current_path.read_text(encoding="utf-8")
    old_rename = """        let result = unsafe {
            libc::renameat2(
                self.directory.as_raw_fd(),
                from.as_ptr(),
                self.parent.as_raw_fd(),
                to.as_ptr(),
                libc::RENAME_NOREPLACE,
            )
        };"""
    new_rename = """        #[cfg(target_vendor = "apple")]
        let result = unsafe {
            if libc::faccessat(
                self.parent.as_raw_fd(),
                to.as_ptr(),
                libc::F_OK,
                libc::AT_SYMLINK_NOFOLLOW,
            ) == 0
            {
                *libc::__error() = libc::EEXIST;
                -1
            } else {
                libc::renameat(
                    self.directory.as_raw_fd(),
                    from.as_ptr(),
                    self.parent.as_raw_fd(),
                    to.as_ptr(),
                )
            }
        };
        #[cfg(not(target_vendor = "apple"))]
        let result = unsafe {
            libc::renameat2(
                self.directory.as_raw_fd(),
                from.as_ptr(),
                self.parent.as_raw_fd(),
                to.as_ptr(),
                libc::RENAME_NOREPLACE,
            )
        };"""
    assert old_rename in ctxt, "Could not locate renameat2 in current.rs"
    ctxt = ctxt.replace(old_rename, new_rename, 1)

    old_fd = '    PathBuf::from(format!("/proc/self/fd/{}", file.as_raw_fd()))'
    new_fd = """    #[cfg(target_vendor = "apple")]
    {
        PathBuf::from(format!("/dev/fd/{}", file.as_raw_fd()))
    }
    #[cfg(not(target_vendor = "apple"))]
    {
        PathBuf::from(format!("/proc/self/fd/{}", file.as_raw_fd()))
    }"""
    if old_fd in ctxt:
        ctxt = ctxt.replace(old_fd, new_fd, 1)
    current_path.write_text(ctxt, encoding="utf-8")

    flac_path = BUILD_DIR / "crates" / "rustunes" / "src" / "engine" / "execution" / "flac_to_alac.rs"
    ftxt = flac_path.read_text(encoding="utf-8")
    old_prctl = """            if libc::prctl(libc::PR_SET_PDEATHSIG, libc::SIGKILL) != 0 {
                return Err(io::Error::last_os_error());
            }"""
    new_prctl = """            #[cfg(target_os = "linux")]
            if libc::prctl(libc::PR_SET_PDEATHSIG, libc::SIGKILL) != 0 {
                return Err(io::Error::last_os_error());
            }"""
    if old_prctl in ftxt:
        ftxt = ftxt.replace(old_prctl, new_prctl, 1)
        flac_path.write_text(ftxt, encoding="utf-8")


def patch_hard_links() -> None:
    audio_cap = BUILD_DIR / "crates" / "rustunes" / "src" / "engine" / "verification" / "audio_capture.rs"
    atxt = audio_cap.read_text(encoding="utf-8")
    old_ac = """    fs::hard_link(&pending, trace.join("complete-index.json"))?;
    fs::remove_file(pending)?;"""
    new_ac = """    let complete_index = trace.join("complete-index.json");
    if fs::hard_link(&pending, &complete_index).is_ok() {
        fs::remove_file(pending)?;
    } else {
        fs::rename(&pending, &complete_index)?;
    }"""
    assert old_ac in atxt, "Could not locate hard_link in audio_capture.rs"
    audio_cap.write_text(atxt.replace(old_ac, new_ac, 1), encoding="utf-8")

    pull_path = BUILD_DIR / "crates" / "rustunes" / "src" / "engine" / "execution" / "pull.rs"
    ptxt = pull_path.read_text(encoding="utf-8")
    old_pull = """        fs::hard_link(&staged, &destination)
            .with_context(|| format!("placing {}", destination.display()))?;
        fs::remove_file(&staged)?;"""
    new_pull = """        if fs::hard_link(&staged, &destination).is_ok() {
            fs::remove_file(&staged)?;
        } else {
            fs::rename(&staged, &destination)
                .with_context(|| format!("placing {}", destination.display()))?;
        }"""
    assert old_pull in ptxt, "Could not locate hard_link in pull.rs"
    pull_path.write_text(ptxt.replace(old_pull, new_pull, 1), encoding="utf-8")


def main() -> None:
    clone_rustunes()
    patch_workspace_cargo()
    patch_device_rs()
    patch_artwork_rs()
    patch_custody_rs()
    patch_current_and_flac_rs()
    patch_hard_links()
    print("Prepared rustunes-ios-ffi workspace at", BUILD_DIR)


if __name__ == "__main__":
    main()
