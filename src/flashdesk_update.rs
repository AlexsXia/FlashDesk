//! In-app updates for the FlashDesk custom client.
//!
//! The app checks a per-target manifest (`update-<target>.json`), verifies the
//! archive it names against the Ed25519 key compiled into the app, and — on
//! macOS — installs it in place of the running bundle after the app exits.

use hbb_common::{
    anyhow::Context,
    bail,
    base64::{engine::general_purpose::STANDARD, Engine as _},
    config::{Config, LocalConfig},
    get_version_number, log,
    sodiumoxide::{
        self,
        crypto::sign::{verify_detached, PublicKey, Signature},
    },
    ResultType,
};
use serde_derive::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::{
    fs,
    io::{Read, Write},
    path::{Path, PathBuf},
    sync::{
        atomic::{AtomicBool, AtomicU64, Ordering},
        Mutex, OnceLock,
    },
    time::{Duration, Instant, SystemTime, UNIX_EPOCH},
};

use base::config::keys;

/// Release version of this build, compared with the manifest's version.
/// Keep in sync with `VERSION` in `.github/workflows/flashdesk-build.yml`.
pub const RELEASE_VERSION: &str = "1.0.4";

const UPDATE_PUBLIC_KEY: [u8; 32] = [
    243, 10, 36, 83, 64, 217, 147, 143, 19, 223, 140, 94, 38, 88, 233, 218, 251, 102, 216, 0, 116,
    89, 254, 195, 127, 10, 119, 95, 198, 228, 128, 36,
];

const DEFAULT_MANIFEST_URL: &str =
    "https://github.com/AlexsXia/FlashDesk/releases/latest/download/update-{target}.json";

const MANIFEST_SIZE_LIMIT: u64 = 1024 * 1024;
const ARCHIVE_SIZE_LIMIT: u64 = 1024 * 1024 * 1024;
const MANIFEST_TIMEOUT: Duration = Duration::from_secs(30);
const DOWNLOAD_TIMEOUT: Duration = Duration::from_secs(30 * 60);
const PROGRESS_INTERVAL: Duration = Duration::from_millis(200);

const EVENT_NAME: &str = "flashdesk-update-state";

/// The manifest `publish_update.py` writes next to the update archive.
#[derive(Clone, Debug, Deserialize, Serialize)]
pub struct UpdateManifest {
    pub version: String,
    #[serde(default)]
    pub notes: String,
    #[serde(default)]
    pub date: String,
    pub url: String,
    pub size: u64,
    /// Base64 Ed25519 signature of the archive's SHA-256 digest.
    pub signature: String,
}

#[derive(Clone, Serialize)]
struct UpdateState {
    name: &'static str,
    phase: &'static str,
    current_version: &'static str,
    #[serde(skip_serializing_if = "Option::is_none")]
    version: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    notes: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    error: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    error_kind: Option<&'static str>,
    #[serde(skip_serializing_if = "Option::is_none")]
    download_url: Option<String>,
    downloaded: u64,
    total: u64,
    can_install: bool,
    #[serde(skip)]
    manifest: Option<UpdateManifest>,
    #[serde(skip)]
    archive: Option<PathBuf>,
    #[serde(skip)]
    busy: bool,
}

impl UpdateState {
    fn idle() -> Self {
        Self {
            name: EVENT_NAME,
            phase: "idle",
            current_version: RELEASE_VERSION,
            version: None,
            notes: None,
            error: None,
            error_kind: None,
            download_url: None,
            downloaded: 0,
            total: 0,
            can_install: install_capable(),
            manifest: None,
            archive: None,
            busy: false,
        }
    }
}

lazy_static::lazy_static! {
    static ref STATE: Mutex<UpdateState> = Mutex::new(UpdateState::idle());
}

static GENERATION: AtomicU64 = AtomicU64::new(0);
static CANCEL: AtomicBool = AtomicBool::new(false);

/// The current update state as JSON, for the UI to render on open.
pub fn state_json() -> String {
    let state = STATE.lock().unwrap();
    serde_json::to_string(&*state).unwrap_or_default()
}

/// Asks `publish_update.py`'s manifest URL for a version newer than this one.
pub fn check() {
    let Some(generation) = begin("checking") else {
        return;
    };
    std::thread::spawn(move || match check_impl() {
        Ok(Some(manifest)) => {
            if !current(generation) {
                return;
            }
            let mut state = STATE.lock().unwrap();
            state.phase = "available";
            state.version = Some(manifest.version.clone());
            state.notes = Some(manifest.notes.clone());
            state.download_url = Some(manifest.url.clone());
            state.manifest = Some(manifest);
            state.downloaded = 0;
            state.total = 0;
            state.archive = None;
            state.busy = false;
            publish(&state);
        }
        Ok(None) => {
            if !current(generation) {
                return;
            }
            let mut state = STATE.lock().unwrap();
            state.phase = "up_to_date";
            state.version = None;
            state.notes = None;
            state.download_url = None;
            state.manifest = None;
            state.busy = false;
            publish(&state);
        }
        Err(err) => fail(generation, "check", err),
    });
}

/// Downloads and verifies the archive of the update `check` found.
pub fn download() {
    let manifest = {
        let state = STATE.lock().unwrap();
        state.manifest.clone()
    };
    let Some(manifest) = manifest else {
        set_error("download", "No update is available to download.");
        return;
    };
    let Some(generation) = begin("downloading") else {
        return;
    };
    std::thread::spawn(move || match download_impl(&manifest, generation) {
        Ok(path) => {
            if !current(generation) {
                return;
            }
            let mut state = STATE.lock().unwrap();
            state.phase = "ready";
            state.archive = Some(path);
            state.downloaded = manifest.size;
            state.total = manifest.size;
            state.busy = false;
            publish(&state);
        }
        Err(err) => {
            if !current(generation) {
                return;
            }
            if CANCEL.load(Ordering::SeqCst) {
                let mut state = STATE.lock().unwrap();
                state.phase = "available";
                state.downloaded = 0;
                state.total = 0;
                state.busy = false;
                publish(&state);
            } else {
                fail(generation, "download", err);
            }
        }
    });
}

/// Installs the verified archive and arranges for the app to restart once it
/// exits. The UI quits the app after the `installed` event.
pub fn install() {
    let archive = {
        let state = STATE.lock().unwrap();
        state.archive.clone()
    };
    let Some(archive) = archive else {
        set_error("install", "No downloaded update is ready to install.");
        return;
    };
    if !install_capable() {
        set_error(
            "unsupported",
            "Automatic install is not supported on this platform yet.",
        );
        return;
    }
    if cfg!(debug_assertions) {
        set_error("dev_build", "Development builds cannot update themselves.");
        return;
    }
    let bundle = match current_app_bundle() {
        Ok(bundle) => bundle,
        Err(err) => {
            set_error("not_app_bundle", &format!("{err:#}"));
            return;
        }
    };
    if let Err(err) = bundle
        .parent()
        .ok_or_else(|| hbb_common::anyhow::anyhow!("invalid app path"))
        .and_then(ensure_writable)
    {
        set_error("not_writable", &format!("{err:#}"));
        return;
    }
    let Some(generation) = begin("installing") else {
        return;
    };
    std::thread::spawn(move || match install_impl(&archive) {
        Ok(()) => {
            if !current(generation) {
                return;
            }
            let _ = fs::remove_file(&archive);
            let mut state = STATE.lock().unwrap();
            state.phase = "installed";
            state.busy = false;
            publish(&state);
        }
        Err(err) => {
            if current(generation) {
                fail(generation, "install", err);
            }
        }
    });
}

/// Cancels a running download or check.
pub fn cancel() {
    CANCEL.store(true, Ordering::SeqCst);
    GENERATION.fetch_add(1, Ordering::SeqCst);
    let mut state = STATE.lock().unwrap();
    if !state.busy {
        return;
    }
    state.phase = if state.archive.is_some() {
        "ready"
    } else if state.manifest.is_some() {
        "available"
    } else {
        "idle"
    };
    state.downloaded = 0;
    state.total = 0;
    state.busy = false;
    publish(&state);
}

fn begin(phase: &'static str) -> Option<u64> {
    let mut state = STATE.lock().unwrap();
    if state.busy {
        return None;
    }
    state.busy = true;
    state.phase = phase;
    state.error = None;
    state.error_kind = None;
    CANCEL.store(false, Ordering::SeqCst);
    let generation = GENERATION.fetch_add(1, Ordering::SeqCst) + 1;
    publish(&state);
    Some(generation)
}

fn current(generation: u64) -> bool {
    GENERATION.load(Ordering::SeqCst) == generation && !CANCEL.load(Ordering::SeqCst)
}

fn fail(generation: u64, kind: &'static str, err: hbb_common::anyhow::Error) {
    if !current(generation) {
        return;
    }
    log::warn!("[flashdesk-update] {kind} failed: {err}");
    let mut state = STATE.lock().unwrap();
    state.phase = "error";
    state.error = Some(format!("{err:#}"));
    state.error_kind = Some(kind);
    state.busy = false;
    publish(&state);
}

fn set_error(kind: &'static str, message: &str) {
    let mut state = STATE.lock().unwrap();
    state.phase = "error";
    state.error = Some(message.to_owned());
    state.error_kind = Some(kind);
    state.busy = false;
    publish(&state);
}

fn publish(state: &UpdateState) {
    if let Ok(json) = serde_json::to_string(state) {
        let _ = crate::flutter::push_global_event(crate::flutter::APP_TYPE_MAIN, json);
    }
}

fn set_progress(generation: u64, downloaded: u64, total: u64) {
    if !current(generation) {
        return;
    }
    let mut state = STATE.lock().unwrap();
    state.downloaded = downloaded;
    state.total = total;
    publish(&state);
}

fn check_impl() -> ResultType<Option<UpdateManifest>> {
    let url = manifest_url()?;
    ensure_allowed_url(&url)?;
    let body = http_get_bytes(&url, MANIFEST_SIZE_LIMIT, MANIFEST_TIMEOUT)?;
    let manifest: UpdateManifest =
        serde_json::from_slice(&body).context("invalid update manifest JSON")?;
    if manifest.version.trim().is_empty() {
        bail!("the update manifest has no version");
    }
    ensure_allowed_url(&manifest.url)?;
    if manifest.size == 0 || manifest.size > ARCHIVE_SIZE_LIMIT {
        bail!("invalid update archive size {}", manifest.size);
    }
    if manifest.signature.trim().is_empty() {
        bail!("the update manifest has no signature");
    }
    if is_newer(&manifest.version, RELEASE_VERSION) {
        Ok(Some(manifest))
    } else {
        Ok(None)
    }
}

fn download_impl(manifest: &UpdateManifest, generation: u64) -> ResultType<PathBuf> {
    let path = archive_path(manifest);
    let client = http_client(&manifest.url)?;
    let mut response = client.get(&manifest.url).timeout(DOWNLOAD_TIMEOUT).send()?;
    if !response.status().is_success() {
        bail!("downloading the update failed: {}", response.status());
    }
    let mut file = fs::File::create(&path)?;
    let mut hasher = Sha256::new();
    let mut buffer = [0u8; 64 * 1024];
    let mut downloaded = 0u64;
    let mut last_publish = Instant::now();
    loop {
        if !current(generation) {
            drop(file);
            let _ = fs::remove_file(&path);
            bail!("the update download was cancelled");
        }
        let n = response.read(&mut buffer)?;
        if n == 0 {
            break;
        }
        downloaded += n as u64;
        if downloaded > manifest.size {
            drop(file);
            let _ = fs::remove_file(&path);
            bail!("the update archive is larger than its manifest says");
        }
        hasher.update(&buffer[..n]);
        file.write_all(&buffer[..n])?;
        if last_publish.elapsed() >= PROGRESS_INTERVAL {
            last_publish = Instant::now();
            set_progress(generation, downloaded, manifest.size);
        }
    }
    file.sync_all()?;
    drop(file);
    if downloaded != manifest.size {
        let _ = fs::remove_file(&path);
        bail!(
            "downloaded {downloaded} bytes, the manifest says {}",
            manifest.size
        );
    }
    let digest = hasher.finalize();
    if let Err(err) = verify_signature(&digest, &manifest.signature) {
        let _ = fs::remove_file(&path);
        return Err(err);
    }
    set_progress(generation, downloaded, manifest.size);
    Ok(path)
}

/// The manifest URL of this target: the `update-manifest-url` local option
/// when set, else the latest GitHub release of the project.
pub fn manifest_url() -> ResultType<String> {
    let target =
        current_target().ok_or_else(|| hbb_common::anyhow::anyhow!("unsupported update target"))?;
    let configured = LocalConfig::get_option(keys::OPTION_UPDATE_MANIFEST_URL);
    let url = match configured.trim() {
        "" => DEFAULT_MANIFEST_URL.replace("{target}", target),
        url => url.replace("{target}", target),
    };
    Ok(url)
}

/// The manifest name suffix of this build, such as `darwin-arm64`.
pub fn current_target() -> Option<&'static str> {
    match (std::env::consts::OS, std::env::consts::ARCH) {
        ("macos", "aarch64") => Some("darwin-arm64"),
        ("macos", "x86_64") => Some("darwin-amd64"),
        ("windows", "x86_64") => Some("windows-amd64"),
        ("windows", "aarch64") => Some("windows-arm64"),
        ("linux", "x86_64") => Some("linux-amd64"),
        ("linux", "aarch64") => Some("linux-arm64"),
        _ => None,
    }
}

fn is_newer(candidate: &str, current: &str) -> bool {
    let candidate = candidate.trim().trim_start_matches('v');
    let current = current.trim().trim_start_matches('v');
    get_version_number(candidate) > get_version_number(current)
}

fn ensure_allowed_url(raw: &str) -> ResultType<()> {
    let url = url::Url::parse(raw).with_context(|| format!("invalid update URL: {raw}"))?;
    if !url.username().is_empty() || url.password().is_some() {
        bail!("update URLs must not contain credentials");
    }
    match url.scheme() {
        "https" => Ok(()),
        // Plain HTTP only for a local test server.
        "http" if is_loopback(url.host_str().unwrap_or_default()) => Ok(()),
        _ => bail!("update URLs must use HTTPS"),
    }
}

fn is_loopback(host: &str) -> bool {
    host == "localhost"
        || host
            .parse::<std::net::IpAddr>()
            .map(|ip| ip.is_loopback())
            .unwrap_or(false)
}

fn http_client(url: &str) -> ResultType<reqwest::blocking::Client> {
    if url.starts_with("https://") {
        if Config::get_socks().is_some() {
            return crate::hbbs_http::create_http_client_with_url_strict(url);
        }
        // Built without `no_proxy()` so the client follows the system proxy
        // (`system-proxy` feature), the way browsers on the same machine do.
        Ok(reqwest::blocking::Client::builder()
            .connect_timeout(MANIFEST_TIMEOUT)
            .build()?)
    } else {
        Ok(reqwest::blocking::Client::builder()
            .no_proxy()
            .connect_timeout(MANIFEST_TIMEOUT)
            .build()?)
    }
}

fn http_get_bytes(url: &str, limit: u64, timeout: Duration) -> ResultType<Vec<u8>> {
    let client = http_client(url)?;
    let mut response = client.get(url).timeout(timeout).send()?;
    if !response.status().is_success() {
        bail!("requesting {url} failed: {}", response.status());
    }
    if let Some(len) = response.content_length() {
        if len > limit {
            bail!("the update manifest is larger than {limit} bytes");
        }
    }
    let mut bytes = Vec::new();
    response.by_ref().take(limit + 1).read_to_end(&mut bytes)?;
    if bytes.len() as u64 > limit {
        bail!("the update manifest is larger than {limit} bytes");
    }
    Ok(bytes)
}

fn archive_path(manifest: &UpdateManifest) -> PathBuf {
    let version: String = manifest
        .version
        .chars()
        .map(|c| {
            if c.is_ascii_alphanumeric() || matches!(c, '.' | '-' | '_') {
                c
            } else {
                '_'
            }
        })
        .collect();
    let target = current_target().unwrap_or("unknown");
    std::env::temp_dir().join(format!("FlashDesk-update-{version}-{target}.zip"))
}

fn verify_signature(digest: &[u8], signature: &str) -> ResultType<()> {
    verify_signature_with_key(&UPDATE_PUBLIC_KEY, digest, signature)
}

fn verify_signature_with_key(key: &[u8; 32], digest: &[u8], signature: &str) -> ResultType<()> {
    let decoded = STANDARD
        .decode(signature.trim())
        .context("invalid update signature base64")?;
    let signature = Signature::from_bytes(&decoded)
        .map_err(|_| hbb_common::anyhow::anyhow!("invalid update signature"))?;
    init_sodiumoxide()?;
    if !verify_detached(&signature, digest, &PublicKey(*key)) {
        bail!("the update is not signed with the app's key");
    }
    Ok(())
}

fn init_sodiumoxide() -> ResultType<()> {
    static INIT: OnceLock<Result<(), String>> = OnceLock::new();
    match INIT.get_or_init(|| {
        sodiumoxide::init().map_err(|_| "failed to initialize sodiumoxide".to_string())
    }) {
        Ok(()) => Ok(()),
        Err(err) => Err(hbb_common::anyhow::anyhow!(err.clone())),
    }
}

fn install_capable() -> bool {
    cfg!(target_os = "macos")
}

#[cfg(target_os = "macos")]
fn install_impl(archive: &Path) -> ResultType<()> {
    let bundle = current_app_bundle()?;
    let work = bundle
        .parent()
        .ok_or_else(|| hbb_common::anyhow::anyhow!("invalid app path"))?
        .join(format!(".FlashDesk.update-{}", unique_suffix()));
    fs::create_dir(&work)?;
    let unpacked = work.join("app");
    let result = extract_and_stage(archive, &bundle, &unpacked, &work);
    if result.is_err() {
        let _ = fs::remove_dir_all(&work);
    }
    result
}

#[cfg(target_os = "macos")]
fn extract_and_stage(
    archive: &Path,
    bundle: &Path,
    unpacked: &Path,
    work: &Path,
) -> ResultType<()> {
    let output = std::process::Command::new("/usr/bin/ditto")
        .arg("-x")
        .arg("-k")
        .arg(archive)
        .arg(unpacked)
        .output()?;
    if !output.status.success() {
        bail!(
            "extracting the update failed: {}",
            String::from_utf8_lossy(&output.stderr).trim()
        );
    }
    let new_app = single_app_bundle(unpacked)?;
    let output = std::process::Command::new("/usr/bin/codesign")
        .args(["--verify", "--deep", "--strict"])
        .arg(&new_app)
        .output()?;
    if !output.status.success() {
        bail!(
            "the update is not signed correctly: {}",
            String::from_utf8_lossy(&output.stderr).trim()
        );
    }
    if read_bundle_id(&new_app)? != read_bundle_id(bundle)? {
        bail!("the update does not replace this app");
    }
    spawn_installer(bundle, &new_app, work)?;
    Ok(())
}

#[cfg(target_os = "macos")]
fn single_app_bundle(dir: &Path) -> ResultType<PathBuf> {
    let mut found = None;
    for entry in fs::read_dir(dir)? {
        let entry = entry?;
        let name = entry.file_name();
        let name = name.to_string_lossy();
        if name.ends_with(".app") && entry.file_type()?.is_dir() {
            if found.is_some() {
                bail!("the update holds more than one app bundle");
            }
            found = Some(entry.path());
        }
    }
    found.ok_or_else(|| hbb_common::anyhow::anyhow!("the update holds no app bundle"))
}

#[cfg(target_os = "macos")]
fn read_bundle_id(app: &Path) -> ResultType<String> {
    let plist = app.join("Contents/Info.plist");
    let output = std::process::Command::new("/usr/libexec/PlistBuddy")
        .arg("-c")
        .arg("Print :CFBundleIdentifier")
        .arg(&plist)
        .output()?;
    if !output.status.success() {
        bail!("failed to read the bundle identifier of {}", app.display());
    }
    Ok(String::from_utf8_lossy(&output.stdout).trim().to_owned())
}

/// Runs the bundle swap once the app has exited, then opens the new version.
#[cfg(target_os = "macos")]
fn spawn_installer(bundle: &Path, new_app: &Path, work: &Path) -> ResultType<()> {
    const SCRIPT: &str = r#"pid=$1 target=$2 new=$3 work=$4
trap '' HUP
while kill -0 "$pid" 2>/dev/null; do sleep 0.1; done
if mv "$target" "$work/old"; then
    mv "$new" "$target" || mv "$work/old" "$target"
fi
rm -rf "$work"
open "$target"
"#;
    std::process::Command::new("/bin/sh")
        .arg("-c")
        .arg(SCRIPT)
        .arg("flashdesk-update")
        .arg(std::process::id().to_string())
        .arg(bundle)
        .arg(new_app)
        .arg(work)
        .stdin(std::process::Stdio::null())
        .stdout(std::process::Stdio::null())
        .stderr(std::process::Stdio::null())
        .spawn()?;
    Ok(())
}

#[cfg(not(target_os = "macos"))]
fn install_impl(_archive: &Path) -> ResultType<()> {
    bail!("automatic install is not supported on this platform yet")
}

fn current_app_bundle() -> ResultType<PathBuf> {
    let exe = std::env::current_exe()?;
    let exe = fs::canonicalize(&exe).unwrap_or(exe);
    let mut bundle = exe.as_path();
    for _ in 0..3 {
        bundle = bundle
            .parent()
            .ok_or_else(|| hbb_common::anyhow::anyhow!("the app is not inside a bundle"))?;
    }
    if bundle.extension().and_then(|ext| ext.to_str()) != Some("app") {
        bail!("the app is not inside a bundle: {}", exe.display());
    }
    Ok(bundle.to_path_buf())
}

fn ensure_writable(dir: &Path) -> ResultType<()> {
    let probe = dir.join(format!(".FlashDesk-write-probe-{}", unique_suffix()));
    fs::create_dir(&probe)
        .map_err(|err| hbb_common::anyhow::anyhow!("cannot write to {}: {err}", dir.display()))?;
    let _ = fs::remove_dir(&probe);
    Ok(())
}

fn unique_suffix() -> String {
    let nanos = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_nanos())
        .unwrap_or_default();
    format!("{}-{nanos}", std::process::id())
}

#[cfg(test)]
mod tests {
    use super::*;
    use hbb_common::sodiumoxide::crypto::sign::{keypair_from_seed, sign_detached, Seed};

    #[test]
    fn version_comparison_orders_releases() {
        assert!(is_newer("1.0.1", "1.0.0"));
        assert!(is_newer("v1.2.0", "1.1.9"));
        assert!(!is_newer("1.0.0", "1.0.0"));
        assert!(!is_newer("0.9.9", "1.0.0"));
    }

    #[test]
    fn signature_verification_rejects_tampered_digests() {
        init_sodiumoxide().unwrap();
        let (public, secret) = keypair_from_seed(&Seed([7u8; 32]));
        let digest = Sha256::digest(b"flashdesk update archive");
        let signature = STANDARD.encode(sign_detached(&digest, &secret).to_bytes());
        assert!(verify_signature_with_key(&public.0, &digest, &signature).is_ok());
        let other = Sha256::digest(b"another archive");
        assert!(verify_signature_with_key(&public.0, &other, &signature).is_err());
        assert!(verify_signature_with_key(&public.0, &digest, "not base64").is_err());
    }

    #[test]
    fn manifest_requires_archive_and_signature() {
        let ok =
            br#"{"version":"1.0.1","url":"https://example.com/a.zip","size":3,"signature":"AA=="}"#;
        let manifest: UpdateManifest = serde_json::from_slice(ok).unwrap();
        assert_eq!(manifest.version, "1.0.1");
        assert!(serde_json::from_slice::<UpdateManifest>(
            br#"{"version":"1.0.1","size":3,"signature":"AA=="}"#
        )
        .is_err());
    }

    #[test]
    fn update_urls_require_https_or_loopback() {
        assert!(ensure_allowed_url("https://example.com/update.json").is_ok());
        assert!(ensure_allowed_url("http://127.0.0.1:8080/update.json").is_ok());
        assert!(ensure_allowed_url("http://flashdesk.xiashisong.cn/update.json").is_err());
        assert!(ensure_allowed_url("https://user:pw@example.com/update.json").is_err());
        assert!(ensure_allowed_url("file:///tmp/update.json").is_err());
    }
}
