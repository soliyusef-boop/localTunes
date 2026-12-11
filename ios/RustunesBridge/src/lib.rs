use std::{
    ffi::{CStr, CString},
    net::IpAddr,
    os::raw::c_char,
    os::unix::fs::PermissionsExt,
    path::{Path, PathBuf},
    sync::{Arc, atomic::AtomicBool},
};

use anyhow::{Context, Result};
use rustunes::engine::{
    Config, DeviceConfig, Engine, InitRequest, PullRequest, SelectionOptions, SyncOutcome,
    SyncRequest,
};
use serde_json::{Value, json};

fn cstr_to_string(ptr: *const c_char) -> Result<String> {
    if ptr.is_null() {
        anyhow::bail!("null C string pointer");
    }
    let s = unsafe { CStr::from_ptr(ptr) }
        .to_str()
        .context("invalid UTF-8 string")?
        .trim()
        .to_owned();
    Ok(s)
}

fn cstr_to_opt(ptr: *const c_char) -> Option<String> {
    if ptr.is_null() {
        return None;
    }
    let s = unsafe { CStr::from_ptr(ptr) }.to_str().ok()?.trim();
    if s.is_empty() { None } else { Some(s.to_owned()) }
}

fn into_raw_json(val: Value) -> *mut c_char {
    let text = val.to_string();
    CString::new(text)
        .unwrap_or_else(|_| CString::new(r#"{"ok":false,"error":"serialization error"}"#).unwrap())
        .into_raw()
}

fn enforce_private_permissions(pairing_dir: &Path, state_dir: &Path) -> Result<()> {
    unsafe {
        libc::umask(0o077);
    }
    for dir in [pairing_dir, state_dir] {
        std::fs::create_dir_all(dir)?;
        let mut perms = std::fs::metadata(dir)?.permissions();
        perms.set_mode(0o700);
        std::fs::set_permissions(dir, perms)?;
    }
    if let Ok(entries) = std::fs::read_dir(pairing_dir) {
        for entry in entries.flatten() {
            let p = entry.path();
            if p.is_file() {
                if let Ok(meta) = std::fs::metadata(&p) {
                    let mut perms = meta.permissions();
                    perms.set_mode(0o600);
                    let _ = std::fs::set_permissions(&p, perms);
                }
            }
        }
    }
    Ok(())
}

fn build_engine(pairing_dir: &Path, udid: Option<String>, loopback_ip: &str) -> Result<Engine> {
    let ip: IpAddr = loopback_ip
        .parse()
        .with_context(|| format!("invalid loopback IP '{loopback_ip}'"))?;
    let device = DeviceConfig::new(udid, None)?.over_wifi_with_pairing_dir(Some(ip), pairing_dir.to_path_buf());
    Ok(Engine::quiet(Config {
        device,
        deadline: None,
        cancelled: Arc::new(AtomicBool::new(false)),
    }))
}

fn fresh_trace_dir(state_dir: &Path, tag: &str) -> Result<PathBuf> {
    let traces = state_dir.join("traces");
    std::fs::create_dir_all(&traces)?;
    let mut perms = std::fs::metadata(&traces)?.permissions();
    perms.set_mode(0o700);
    let _ = std::fs::set_permissions(&traces, perms);
    let nanos = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_nanos())
        .unwrap_or(0);
    let dir = traces.join(format!("{tag}-{nanos}"));
    Ok(dir)
}

async fn run_check(
    pairing_dir: &Path,
    state_dir: &Path,
    udid: Option<String>,
    loopback_ip: &str,
) -> Result<Value> {
    enforce_private_permissions(pairing_dir, state_dir)?;
    let engine = build_engine(pairing_dir, udid, loopback_ip)?;
    let trace = fresh_trace_dir(state_dir, "check")?;
    let report = engine.check_device(state_dir, &trace).await?;
    let _ = std::fs::remove_dir_all(&trace);
    Ok(json!({ "ok": true, "report": report }))
}

async fn run_sync_push(
    pairing_dir: &Path,
    source_dir: &Path,
    state_dir: &Path,
    udid: Option<String>,
    loopback_ip: &str,
) -> Result<Value> {
    enforce_private_permissions(pairing_dir, state_dir)?;
    let engine = build_engine(pairing_dir, udid, loopback_ip)?;

    let trace = fresh_trace_dir(state_dir, "precheck")?;
    let report = engine.check_device(state_dir, &trace).await?;
    let _ = std::fs::remove_dir_all(&trace);

    let readiness_state = report
        .get("readiness")
        .and_then(|r| r.get("state"))
        .and_then(|s| s.as_str())
        .unwrap_or("unknown");

    let mut initialized_now = false;
    if readiness_state != "synced" {
        engine
            .init(
                InitRequest {
                    state: state_dir,
                    host_name: "localTunes-iOS",
                    dry_run: false,
                    seconds: 90,
                },
                &mut |_| Ok(true),
            )
            .await
            .context("initializing iPhone Music library identity")?;
        initialized_now = true;
    } else {
        let initialized_by_us = report
            .get("readiness")
            .and_then(|r| r.get("initialised_by_rustunes"))
            .and_then(|b| b.as_bool())
            .unwrap_or(false);
        if !initialized_by_us && !state_dir.join("devices").exists() {
            let _ = engine
                .pull(PullRequest {
                    state: state_dir,
                    library: Some(source_dir),
                    recursive: false,
                    dry_run: false,
                    seconds: 90,
                    tracks_into: None,
                })
                .await;
        }
    }

    let selection = SelectionOptions::default();
    let sync_once = || {
        engine.sync(SyncRequest {
            source: source_dir,
            state: state_dir,
            snapshot: None,
            journal: None,
            selection: &selection,
            host_name: "localTunes-iOS",
            dry_run: false,
            seconds: 240,
            add_only: true,
            batch_size: 4,
            flac_to_alac: false,
            pinned: None,
            library: Some(source_dir),
            removals: &[],
            leftover_files: None,
        })
    };

    let result = match sync_once().await {
        Ok(res) => res,
        Err(err) if !initialized_now && {
            let msg = format!("{err:#}").to_lowercase();
            msg.contains("db_info") || msg.contains("rustunes init")
        } => {
            engine
                .init(
                    InitRequest {
                        state: state_dir,
                        host_name: "localTunes-iOS",
                        dry_run: false,
                        seconds: 90,
                    },
                    &mut |_| Ok(true),
                )
                .await
                .context("initializing iPhone Music library identity after db_info check")?;
            initialized_now = true;
            sync_once()
                .await
                .context("syncing tracks over com.apple.atc")?
        }
        Err(err) => return Err(err).context("syncing tracks over com.apple.atc"),
    };

    let skipped_reasons: Vec<Value> = result
        .skipped
        .iter()
        .map(|s| json!({ "path": s.path, "reason": s.reason }))
        .collect();

    Ok(json!({
        "ok": result.outcome == SyncOutcome::Completed,
        "outcome": format!("{:?}", result.outcome),
        "initialized": initialized_now,
        "sentAll": result.sent_all(),
        "skipped": skipped_reasons,
        "metadataUpdates": result.metadata_updates_verified,
        "coversVerified": result.managed_covers_verified,
        "readinessBefore": readiness_state,
    }))
}

#[unsafe(no_mangle)]
pub extern "C" fn lt_rustunes_check(
    pairing_dir: *const c_char,
    state_dir: *const c_char,
    udid: *const c_char,
    loopback_ip: *const c_char,
) -> *mut c_char {
    let res = (|| -> Result<Value> {
        let p = PathBuf::from(cstr_to_string(pairing_dir)?);
        let s = PathBuf::from(cstr_to_string(state_dir)?);
        let u = cstr_to_opt(udid);
        let ip = cstr_to_opt(loopback_ip).unwrap_or_else(|| "10.7.0.1".to_owned());
        let rt = tokio::runtime::Builder::new_multi_thread()
            .enable_all()
            .build()?;
        rt.block_on(run_check(&p, &s, u, &ip))
    })();
    match res {
        Ok(v) => into_raw_json(v),
        Err(err) => into_raw_json(json!({ "ok": false, "error": format!("{err:#}") })),
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn lt_rustunes_sync_push(
    pairing_dir: *const c_char,
    source_dir: *const c_char,
    state_dir: *const c_char,
    udid: *const c_char,
    loopback_ip: *const c_char,
) -> *mut c_char {
    let res = (|| -> Result<Value> {
        let p = PathBuf::from(cstr_to_string(pairing_dir)?);
        let src = PathBuf::from(cstr_to_string(source_dir)?);
        let s = PathBuf::from(cstr_to_string(state_dir)?);
        let u = cstr_to_opt(udid);
        let ip = cstr_to_opt(loopback_ip).unwrap_or_else(|| "10.7.0.1".to_owned());
        let rt = tokio::runtime::Builder::new_multi_thread()
            .enable_all()
            .build()?;
        rt.block_on(run_sync_push(&p, &src, &s, u, &ip))
    })();
    match res {
        Ok(v) => into_raw_json(v),
        Err(err) => into_raw_json(json!({ "ok": false, "error": format!("{err:#}") })),
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn lt_rustunes_free_string(s: *mut c_char) {
    if !s.is_null() {
        unsafe {
            let _ = CString::from_raw(s);
        }
    }
}
