//! In-app updates for the FlashDesk custom client.
//!
//! The app checks a per-target manifest (`update-<target>.json`), verifies the
//! archive it names against the Ed25519 key compiled into the app, and on
//! macOS and Windows installs it in place of the running app after it exits.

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
pub const RELEASE_VERSION: &str = "1.0.19";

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

/// Targets pick up account update commands at this interval; desktop clients
/// already heartbeat their account at 15s.
#[cfg(not(any(target_os = "android", target_os = "ios")))]
const REMOTE_POLL_INTERVAL: Duration = Duration::from_secs(10);
#[cfg(not(any(target_os = "android", target_os = "ios")))]
const REMOTE_HTTP_TIMEOUT: Duration = Duration::from_secs(15);
#[cfg(not(any(target_os = "android", target_os = "ios")))]
const REMOTE_LOG_INTERVAL: Duration = Duration::from_secs(600);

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
    /// Windows MSI for per-machine installs. Optional so manifests published
    /// before MSI support keep working for portable installs.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub msi_url: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub msi_size: Option<u64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub msi_signature: Option<String>,
}

struct UpdateArchive<'a> {
    url: &'a str,
    size: u64,
    signature: &'a str,
    msi: bool,
}

fn validate_archive(url: &str, size: u64, signature: &str) -> ResultType<()> {
    ensure_allowed_url(url)?;
    if size == 0 || size > ARCHIVE_SIZE_LIMIT {
        bail!("invalid update archive size {size}");
    }
    if signature.trim().is_empty() {
        bail!("the update archive has no signature");
    }
    Ok(())
}

/// The artifact this installation can use: the MSI on a Windows MSI install,
/// otherwise the manifest's primary archive.
fn selected_archive(manifest: &UpdateManifest) -> ResultType<UpdateArchive<'_>> {
    #[cfg(target_os = "windows")]
    {
        if windows_update_is_msi() {
            let (Some(url), Some(size), Some(signature)) = (
                manifest.msi_url.as_deref(),
                manifest.msi_size,
                manifest.msi_signature.as_deref(),
            ) else {
                bail!("this update does not include a Windows MSI installer");
            };
            validate_archive(url, size, signature)?;
            return Ok(UpdateArchive {
                url,
                size,
                signature,
                msi: true,
            });
        }
    }
    validate_archive(&manifest.url, manifest.size, &manifest.signature)?;
    Ok(UpdateArchive {
        url: &manifest.url,
        size: manifest.size,
        signature: &manifest.signature,
        msi: false,
    })
}

#[cfg(target_os = "windows")]
fn windows_update_is_msi() -> bool {
    // An MSI install owns the service that accepts sessions even when the
    // running GUI is a portable copy, so update it through the MSI; updating
    // only the portable copy would leave the service and its `--server`/`--cm`
    // processes on the old version.
    match crate::platform::is_msi_installed() {
        Ok(is_msi) => is_msi,
        Err(err) => {
            log::debug!("[flashdesk-update] no MSI install state: {err}");
            false
        }
    }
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
    /// True while this update was started by an account device rather than
    /// by the user, so the UI can announce it.
    auto: bool,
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
            auto: false,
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
            let download_url = selected_archive(&manifest)
                .map(|archive| archive.url.to_owned())
                .unwrap_or_else(|_| manifest.url.clone());
            let mut state = STATE.lock().unwrap();
            state.phase = "available";
            state.version = Some(manifest.version.clone());
            state.notes = Some(manifest.notes.clone());
            state.download_url = Some(download_url);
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
        Ok((path, total)) => {
            if !current(generation) {
                return;
            }
            let mut state = STATE.lock().unwrap();
            state.phase = "ready";
            state.archive = Some(path);
            state.downloaded = total;
            state.total = total;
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
    #[cfg(target_os = "macos")]
    {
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
    state.auto = false;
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

/// Polls the account server for update commands sent from another device of
/// the same account. Only desktop platforms take part: phones cannot install
/// updates in place.
#[cfg(not(any(target_os = "android", target_os = "ios")))]
pub fn start_remote_commands() {
    static STARTED: OnceLock<()> = OnceLock::new();
    if STARTED.set(()).is_err() {
        return;
    }
    std::thread::spawn(|| loop {
        if let Err(err) = poll_remote_command() {
            hbb_common::throttled_log!(
                REMOTE_LOG_INTERVAL,
                warn,
                "[flashdesk-update] remote update poll failed: {err:#}"
            );
        }
        std::thread::sleep(REMOTE_POLL_INTERVAL);
    });
}

/// The account API of this device and its login token, when both are set.
#[cfg(not(any(target_os = "android", target_os = "ios")))]
fn remote_api() -> Option<(String, String)> {
    let api = crate::ui_interface::get_api_server();
    // The tray starts at login, before the account token may exist, and keeps
    // its own copy of the local options; read the file so a later sign-in is
    // picked up. The Windows service runs under another profile and has no
    // token either way, so polling happens in the user processes.
    #[cfg(windows)]
    let token = LocalConfig::get_option_from_file("access_token");
    #[cfg(not(windows))]
    let token = LocalConfig::get_option("access_token");
    if api.is_empty() || token.trim().is_empty() || crate::is_public(&api) {
        return None;
    }
    Some((api, token))
}

#[cfg(not(any(target_os = "android", target_os = "ios")))]
fn post_remote_json(
    url: &str,
    token: &str,
    body: &serde_json::Value,
) -> ResultType<serde_json::Value> {
    let client = http_client(url)?;
    let response = client
        .post(url)
        .bearer_auth(token)
        .json(body)
        .timeout(REMOTE_HTTP_TIMEOUT)
        .send()?;
    let status = response.status();
    let text = response.text()?;
    if !status.is_success() {
        bail!("{url} returned {status}: {text}");
    }
    if text.trim().is_empty() {
        return Ok(serde_json::Value::Null);
    }
    serde_json::from_str(&text).context("invalid response JSON")
}

#[cfg(not(any(target_os = "android", target_os = "ios")))]
fn poll_remote_command() -> ResultType<()> {
    let Some((api, token)) = remote_api() else {
        return Ok(());
    };
    let response = post_remote_json(
        &format!("{api}/api/devices/update/pending"),
        &token,
        &serde_json::json!({ "id": Config::get_id() }),
    )?;
    let Some(id) = response
        .get("command")
        .and_then(|command| command.get("id"))
        .and_then(serde_json::Value::as_i64)
    else {
        return Ok(());
    };
    log::info!("[flashdesk-update] got remote update command {id}");
    report_remote_command(id, "running", "");
    if !install_capable() {
        set_error("unsupported", "此平台暂不支持自动安装更新");
        report_remote_command(id, "failed", "此平台暂不支持自动安装更新");
        return Ok(());
    }
    if cfg!(debug_assertions) {
        set_error("dev_build", "开发版本无法在线更新");
        report_remote_command(id, "failed", "开发版本无法在线更新");
        return Ok(());
    }
    let busy = STATE.lock().unwrap().busy;
    if busy {
        report_remote_command(id, "failed", "设备正在执行其他更新，请稍后重试");
        return Ok(());
    }
    match remote_update_impl() {
        Ok((installed, message)) => {
            report_remote_command(id, "done", &message);
            if installed {
                {
                    let mut state = STATE.lock().unwrap();
                    state.phase = "installed";
                    state.busy = false;
                    publish(&state);
                }
                #[cfg(windows)]
                {
                    // The installer helper waits for this process to exit. A
                    // Windows tray has no Flutter loop to quit it after the
                    // installed event, so step aside here.
                    std::process::exit(0);
                }
            }
        }
        Err(err) => {
            log::warn!("[flashdesk-update] remote update failed: {err:#}");
            report_remote_command(id, "failed", &format!("{err:#}"));
        }
    }
    Ok(())
}

#[cfg(not(any(target_os = "android", target_os = "ios")))]
fn report_remote_command(id: i64, status: &str, message: &str) {
    let Some((api, token)) = remote_api() else {
        return;
    };
    let body = serde_json::json!({ "id": id, "status": status, "message": message });
    if let Err(err) = post_remote_json(&format!("{api}/api/devices/update/report"), &token, &body) {
        log::warn!("[flashdesk-update] failed to report command {id} as {status}: {err:#}");
    }
}

/// Runs the same check / download / install steps as the manual flow. Returns
/// whether an installer was staged and the text to report to the account.
#[cfg(not(any(target_os = "android", target_os = "ios")))]
fn remote_update_impl() -> ResultType<(bool, String)> {
    let manifest = match check_impl() {
        Ok(Some(manifest)) => manifest,
        Ok(None) => {
            let mut state = STATE.lock().unwrap();
            state.phase = "up_to_date";
            state.version = None;
            state.notes = None;
            state.download_url = None;
            state.error = None;
            state.error_kind = None;
            state.manifest = None;
            state.auto = true;
            publish(&state);
            return Ok((false, "已是最新版本".to_owned()));
        }
        Err(err) => {
            set_error("check", &format!("{err:#}"));
            return Err(err);
        }
    };
    let Some(generation) = begin("downloading") else {
        bail!("设备正在执行其他更新，请稍后重试");
    };
    let download_url = selected_archive(&manifest)
        .map(|archive| archive.url.to_owned())
        .unwrap_or_else(|_| manifest.url.clone());
    {
        let mut state = STATE.lock().unwrap();
        state.version = Some(manifest.version.clone());
        state.notes = Some(manifest.notes.clone());
        state.download_url = Some(download_url);
        state.manifest = Some(manifest.clone());
        state.downloaded = 0;
        state.total = 0;
        state.archive = None;
        state.auto = true;
        publish(&state);
    }
    let (path, total) = match download_impl(&manifest, generation) {
        Ok(result) => result,
        Err(err) => {
            let text = format!("{err:#}");
            fail(generation, "download", err);
            bail!("{text}");
        }
    };
    {
        let mut state = STATE.lock().unwrap();
        state.phase = "installing";
        state.archive = Some(path.clone());
        state.downloaded = total;
        state.total = total;
        publish(&state);
    }
    if let Err(err) = install_impl(&path) {
        let text = format!("{err:#}");
        fail(generation, "install", err);
        bail!("{text}");
    }
    let _ = fs::remove_file(&path);
    Ok((true, "安装包已就绪，正在重启".to_owned()))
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
    if is_newer(&manifest.version, RELEASE_VERSION) {
        selected_archive(&manifest)?;
        Ok(Some(manifest))
    } else {
        Ok(None)
    }
}

fn download_impl(manifest: &UpdateManifest, generation: u64) -> ResultType<(PathBuf, u64)> {
    let artifact = selected_archive(manifest)?;
    let path = archive_path(manifest, artifact.msi);
    let client = http_client(artifact.url)?;
    let mut response = client.get(artifact.url).timeout(DOWNLOAD_TIMEOUT).send()?;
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
        if downloaded > artifact.size {
            drop(file);
            let _ = fs::remove_file(&path);
            bail!("the update archive is larger than its manifest says");
        }
        hasher.update(&buffer[..n]);
        file.write_all(&buffer[..n])?;
        if last_publish.elapsed() >= PROGRESS_INTERVAL {
            last_publish = Instant::now();
            set_progress(generation, downloaded, artifact.size);
        }
    }
    file.sync_all()?;
    drop(file);
    if downloaded != artifact.size {
        let _ = fs::remove_file(&path);
        bail!(
            "downloaded {downloaded} bytes, the manifest says {}",
            artifact.size
        );
    }
    let digest = hasher.finalize();
    if let Err(err) = verify_signature(&digest, artifact.signature) {
        let _ = fs::remove_file(&path);
        return Err(err);
    }
    set_progress(generation, downloaded, artifact.size);
    Ok((path, artifact.size))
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

fn archive_path(manifest: &UpdateManifest, msi: bool) -> PathBuf {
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
    let extension = if msi {
        "msi"
    } else if cfg!(target_os = "windows") {
        "exe"
    } else {
        "zip"
    };
    std::env::temp_dir().join(format!("FlashDesk-update-{version}-{target}.{extension}"))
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
    cfg!(any(target_os = "macos", target_os = "windows"))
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
cd /
if [ -n "$HOME" ] && mkdir -p "$HOME/Library/Logs/FlashDesk" 2>/dev/null \
    && : >>"$HOME/Library/Logs/FlashDesk/update.log" 2>/dev/null; then
    exec >>"$HOME/Library/Logs/FlashDesk/update.log" 2>&1
fi
echo "$(date '+%Y-%m-%d %H:%M:%S') waiting for pid $pid"
# The app can be spawned by `FlashDesk --server`, which never reaps exited
# children, so the pid may linger as a zombie. `kill -0` still succeeds for a
# zombie and would make this loop wait forever; treat zombie as exited.
deadline=$(( $(date +%s) + 120 ))
while :; do
    state=$(ps -p "$pid" -o stat= 2>/dev/null)
    if [ -z "$state" ]; then
        break
    fi
    case "$state" in
        *Z*) break ;;
    esac
    if [ "$(date +%s)" -ge "$deadline" ]; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') the app is still running; keeping the current version"
        rm -rf "$work"
        exit 1
    fi
    sleep 0.1
done
echo "$(date '+%Y-%m-%d %H:%M:%S') swapping $target"
if mv "$target" "$work/old"; then
    if ! mv "$new" "$target"; then
        mv "$work/old" "$target"
        echo "$(date '+%Y-%m-%d %H:%M:%S') failed to move the new bundle into place"
    fi
else
    echo "$(date '+%Y-%m-%d %H:%M:%S') failed to move the old bundle aside"
fi
rm -rf "$work"
# LaunchServices may still see the old instance right after the swap, which
# makes a plain open a no-op; force a fresh instance once that process is gone.
sleep 1
i=0
while [ "$i" -lt 10 ]; do
    if open -n "$target"; then
        echo "$(date '+%Y-%m-%d %H:%M:%S') reopened $target"
        exit 0
    fi
    i=$((i + 1))
    sleep 1
done
echo "$(date '+%Y-%m-%d %H:%M:%S') failed to reopen $target"
exit 1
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

/// Waits for this process to exit, installs the update, and relaunches the app.
#[cfg(target_os = "windows")]
const WINDOWS_INSTALL_SCRIPT: &str = r#"param([string]$InstallDir = '')
$ErrorActionPreference = 'SilentlyContinue'
$root = Split-Path -Parent $MyInvocation.MyCommand.Path
$logDir = Join-Path $env:LOCALAPPDATA 'FlashDesk'
New-Item -ItemType Directory -Force -Path $logDir | Out-Null
$log = Join-Path $logDir 'update.log'
function Write-UpdateLog($message) {
    Add-Content -LiteralPath $log -Encoding UTF8 -Value ("[{0}] {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $message)
}
$pidValue = [int]$env:FLASHDESK_UPDATE_PID
$kind = $env:FLASHDESK_UPDATE_KIND
$serviceName = [System.IO.Path]::GetFileNameWithoutExtension($env:FLASHDESK_UPDATE_APP)
$target = $InstallDir
if (-not $target) {
    $target = Split-Path -Parent $env:FLASHDESK_UPDATE_APP
}
Write-UpdateLog "helper started; waiting for pid $pidValue ($kind), install dir $target"
$deadline = (Get-Date).AddMinutes(2)
while ((Get-Date) -lt $deadline) {
    if (-not (Get-Process -Id $pidValue -ErrorAction SilentlyContinue)) { break }
    Start-Sleep -Milliseconds 200
}
if (Get-Process -Id $pidValue -ErrorAction SilentlyContinue) {
    Write-UpdateLog 'the app did not exit; keeping the current version'
    Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
    exit 1
}
# The updater can run from an older copy (for example a portable install)
# while an MSI install owns the service; reopen the installed app when it
# exists. It may appear only once the installer has run.
function Get-LaunchApp {
    if ($target) {
        $candidate = Join-Path $target (Split-Path -Leaf $env:FLASHDESK_UPDATE_APP)
        if (Test-Path -LiteralPath $candidate) {
            return $candidate
        }
    }
    if ($env:FLASHDESK_UPDATE_INSTALLED -and (Test-Path -LiteralPath $env:FLASHDESK_UPDATE_INSTALLED)) {
        return $env:FLASHDESK_UPDATE_INSTALLED
    }
    return $env:FLASHDESK_UPDATE_APP
}
if ($kind -eq 'msi') {
    $msi = Join-Path $root 'update.msi'
    $msiArgs = @('/i', ('"' + $msi + '"'), '/qn', 'LAUNCH_TRAY_APP=N', 'REBOOT=ReallySuppress', '/norestart')
    if ($target) {
        $msiArgs += ('INSTALLFOLDER_INNER="' + $target + '"')
    }
    try {
        $p = Start-Process -FilePath 'msiexec.exe' -ArgumentList $msiArgs -Verb RunAs -Wait -PassThru -ErrorAction Stop
        Write-UpdateLog "msiexec exited with $($p.ExitCode)"
        $ok = @(0, 1641, 3010) -contains $p.ExitCode
    } catch {
        Write-UpdateLog "msiexec failed: $($_.Exception.Message)"
        $ok = $false
    }
    Start-Process -FilePath (Get-LaunchApp)
    Write-UpdateLog $(if ($ok) { 'update installed; reopened the app' } else { 'update failed; reopened the current version' })
} else {
    $setupArgs = @('/S')
    if ($target) {
        $setupArgs += ('/D=' + $target)
    }
    $p = Start-Process -FilePath (Join-Path $root 'update.exe') -ArgumentList $setupArgs -Verb RunAs -PassThru -Wait
    Write-UpdateLog "setup installer exited with $($p.ExitCode)"
    $launch = Get-LaunchApp
    $appName = [System.IO.Path]::GetFileNameWithoutExtension($launch)
    if ($p.ExitCode -ne 0 -or -not (Get-Process -Name $appName -ErrorAction SilentlyContinue)) {
        Start-Process -FilePath $launch
        Write-UpdateLog $(if ($p.ExitCode -eq 0) { 'update installed; reopened the app' } else { 'update failed; reopened the current version' })
    }
}
$service = Get-CimInstance Win32_Service -Filter ("Name='{0}'" -f $serviceName) -ErrorAction SilentlyContinue
if ($service) {
    Write-UpdateLog "service path: $($service.PathName)"
}
Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
"#;

#[cfg(target_os = "windows")]
fn install_impl(archive: &Path) -> ResultType<()> {
    use std::{os::windows::process::CommandExt, process::Stdio};
    use windows::Win32::System::Threading::CREATE_NO_WINDOW;

    let msi = archive.extension().and_then(|ext| ext.to_str()) == Some("msi");
    if msi != windows_update_is_msi() {
        bail!("the downloaded update does not match this installation");
    }
    let app = std::env::current_exe()?;
    // Install where the service runs, not where this GUI happens to be: the
    // service spawns `--server`/`--cm`, so updating another directory leaves
    // the accepted sessions on the old version.
    let target =
        crate::platform::service_install_dir().or_else(|| app.parent().map(Path::to_path_buf));
    // The setup exe may create the installed app only while it runs, so the
    // helper reopens this path after the install, when it exists.
    let installed = PathBuf::from(crate::platform::get_install_info().3);
    let work = std::env::temp_dir().join(format!("FlashDesk-update-{}", unique_suffix()));
    fs::create_dir(&work)?;
    let installer = work.join(if msi { "update.msi" } else { "update.exe" });
    let moved = fs::rename(archive, &installer).is_ok();
    if !moved {
        if let Err(err) = fs::copy(archive, &installer) {
            let _ = fs::remove_dir_all(&work);
            return Err(err.into());
        }
    }
    let script = work.join("update.ps1");
    let powershell = std::env::var_os("SystemRoot")
        .map(PathBuf::from)
        .map(|root| root.join("System32/WindowsPowerShell/v1.0/powershell.exe"))
        .unwrap_or_else(|| PathBuf::from("powershell.exe"));
    let result = fs::write(&script, WINDOWS_INSTALL_SCRIPT).and_then(|_| {
        std::process::Command::new(powershell)
            .args([
                "-NoProfile",
                "-WindowStyle",
                "Hidden",
                "-ExecutionPolicy",
                "Bypass",
                "-File",
            ])
            .arg(&script)
            .arg(target.as_deref().unwrap_or_else(|| Path::new("")))
            .env("FLASHDESK_UPDATE_PID", std::process::id().to_string())
            .env("FLASHDESK_UPDATE_APP", &app)
            .env("FLASHDESK_UPDATE_INSTALLED", &installed)
            .env("FLASHDESK_UPDATE_KIND", if msi { "msi" } else { "exe" })
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .creation_flags(CREATE_NO_WINDOW.0)
            .spawn()
            .map(|_| ())
    });
    if let Err(err) = result {
        if moved {
            let _ = fs::rename(&installer, archive);
        }
        let _ = fs::remove_dir_all(&work);
        return Err(err.into());
    }
    log::info!(
        "[flashdesk-update] started the Windows {} installer for {}",
        if msi { "MSI" } else { "setup" },
        app.display()
    );
    Ok(())
}

#[cfg(not(any(target_os = "macos", target_os = "windows")))]
fn install_impl(_archive: &Path) -> ResultType<()> {
    bail!("automatic install is not supported on this platform yet")
}

#[cfg(target_os = "macos")]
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

#[cfg(target_os = "macos")]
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
    fn manifest_accepts_the_optional_msi_artifact() {
        let json = br#"{"version":"1.0.1","url":"https://example.com/a.exe","size":3,"signature":"AA==","msi_url":"https://example.com/a.msi","msi_size":4,"msi_signature":"BB=="}"#;
        let manifest: UpdateManifest = serde_json::from_slice(json).unwrap();
        assert_eq!(
            manifest.msi_url.as_deref(),
            Some("https://example.com/a.msi")
        );
        assert_eq!(manifest.msi_size, Some(4));
        assert_eq!(manifest.msi_signature.as_deref(), Some("BB=="));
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
