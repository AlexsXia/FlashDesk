//! Puts files uploaded by the peer into the file manager folder shown under
//! the drop point, the way a local drag-and-drop would.

use std::{
    ffi::OsStr,
    fs,
    path::{Path, PathBuf},
    time::Duration,
};

use hbb_common::throttled_log;
use windows::{
    core::Interface,
    Win32::{
        Foundation::{RPC_E_CHANGED_MODE, HWND, POINT},
        System::{
            Com::{self, CoCreateInstance, CoTaskMemFree, CLSCTX_ALL, COINIT_APARTMENTTHREADED, COINIT_DISABLE_OLE1DDE},
            Variant::VARIANT,
        },
        UI::{
            Shell::{
                Folder2, IShellFolderViewDual, IShellWindows, IWebBrowser2, SHGetKnownFolderPath,
                ShellWindows, FOLDERID_Desktop, KF_FLAG_DEFAULT,
            },
            WindowsAndMessaging::{GetAncestor, WindowFromPoint, GA_ROOT},
        },
    },
};

/// The client uploads drops here; paths outside it are not accepted.
const DROP_DIR: &str = ".flashdesk_drop";

/// Moves [paths], already uploaded to this machine, into the folder of the
/// file manager window under screen point ([x], [y]). Without such a window
/// the desktop folder is used.
pub fn drop_files_at_point(x: i32, y: i32, paths: Vec<String>) {
    if paths.is_empty() {
        return;
    }
    std::thread::spawn(move || {
        let _com = match initialize_com() {
            Ok(guard) => guard,
            Err(e) => {
                throttled_log!(
                    Duration::from_secs(60),
                    warn,
                    "Drop files: failed to initialize COM: {e}"
                );
                return;
            }
        };
        let paths = uploaded_paths(paths);
        if paths.is_empty() {
            return;
        }
        let Some(target) = explorer_folder(x, y).or_else(desktop_folder) else {
            throttled_log!(
                Duration::from_secs(60),
                warn,
                "Drop files: no target folder for point ({x}, {y})"
            );
            return;
        };
        for path in &paths {
            if let Err(e) = move_into(path, &target) {
                throttled_log!(
                    Duration::from_secs(60),
                    warn,
                    "Drop files: failed to move {path:?} into {target:?}: {e}"
                );
            }
        }
        remove_temp_dirs(&paths);
    });
}

struct ComGuard;

impl Drop for ComGuard {
    fn drop(&mut self) {
        unsafe { Com::CoUninitialize() };
    }
}

fn initialize_com() -> windows::core::Result<Option<ComGuard>> {
    let result = unsafe {
        Com::CoInitializeEx(
            None,
            COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE,
        )
    };
    if result == RPC_E_CHANGED_MODE {
        // This thread already belongs to a COM apartment, which is enough.
        return Ok(None);
    }
    result.ok()?;
    Ok(Some(ComGuard))
}

fn uploaded_paths(paths: Vec<String>) -> Vec<PathBuf> {
    let mut uploaded = Vec::with_capacity(paths.len());
    for path in paths {
        let path = PathBuf::from(&path);
        if !path.exists() {
            throttled_log!(
                Duration::from_secs(60),
                warn,
                "Drop files: {path:?} does not exist"
            );
            continue;
        }
        if !path
            .ancestors()
            .any(|a| a.file_name() == Some(OsStr::new(DROP_DIR)))
        {
            throttled_log!(
                Duration::from_secs(60),
                warn,
                "Drop files: refusing {path:?}, not an uploaded drop"
            );
            continue;
        }
        uploaded.push(path);
    }
    uploaded
}

fn explorer_folder(x: i32, y: i32) -> Option<PathBuf> {
    unsafe {
        let hwnd = WindowFromPoint(POINT { x, y });
        if hwnd.is_invalid() {
            return None;
        }
        let root = GetAncestor(hwnd, GA_ROOT);
        if root.is_invalid() {
            return None;
        }
        shell_window_folder(root)
    }
}

/// The folder of the shell window whose top-level window is [root]. Windows
/// with tabs share one window handle; the visible tab wins.
unsafe fn shell_window_folder(root: HWND) -> Option<PathBuf> {
    let windows: IShellWindows = CoCreateInstance(&ShellWindows, None, CLSCTX_ALL).ok()?;
    let count = windows.Count().ok()?;
    let mut hidden_tab = None;
    for i in 0..count {
        let Ok(dispatch) = windows.Item(&VARIANT::from(i)) else {
            continue;
        };
        let Ok(browser) = dispatch.cast::<IWebBrowser2>() else {
            continue;
        };
        let Ok(hwnd) = browser.HWND() else {
            continue;
        };
        if HWND(hwnd.0 as _) != root {
            continue;
        }
        let Some(folder) = browser_folder(&browser) else {
            continue;
        };
        if browser.Visible().map(|v| v.as_bool()).unwrap_or(false) {
            return Some(folder);
        }
        hidden_tab.get_or_insert(folder);
    }
    hidden_tab
}

unsafe fn browser_folder(browser: &IWebBrowser2) -> Option<PathBuf> {
    let document = browser.Document().ok()?;
    let view: IShellFolderViewDual = document.cast().ok()?;
    let folder: Folder2 = view.Folder().ok()?.cast().ok()?;
    let path = folder.Self_().ok()?.Path().ok()?.to_string();
    let path = PathBuf::from(path);
    path.is_dir().then_some(path)
}

fn desktop_folder() -> Option<PathBuf> {
    unsafe {
        let value = SHGetKnownFolderPath(&FOLDERID_Desktop, KF_FLAG_DEFAULT, None).ok()?;
        let path = value.to_string();
        CoTaskMemFree(Some(value.0.cast()));
        Some(PathBuf::from(path.ok()?))
    }
}

fn move_into(src: &Path, dir: &Path) -> std::io::Result<()> {
    let Some(name) = src.file_name() else {
        return Ok(());
    };
    let is_dir = src.is_dir();
    let dest = unique_destination(dir, name, is_dir);
    if fs::rename(src, &dest).is_ok() {
        return Ok(());
    }
    // A different volume cannot be renamed across; copy instead.
    copy_recursively(src, &dest)?;
    if is_dir {
        fs::remove_dir_all(src)
    } else {
        fs::remove_file(src)
    }
}

fn unique_destination(dir: &Path, name: &OsStr, is_dir: bool) -> PathBuf {
    let dest = dir.join(name);
    if !dest.exists() {
        return dest;
    }
    let name = name.to_string_lossy();
    let (stem, ext) = if is_dir {
        (name.as_ref(), "")
    } else {
        match name.rfind('.') {
            Some(dot) if dot > 0 => (&name[..dot], &name[dot..]),
            _ => (name.as_ref(), ""),
        }
    };
    for i in 1..1000 {
        let dest = dir.join(format!("{stem} ({i}){ext}"));
        if !dest.exists() {
            return dest;
        }
    }
    dir.join(name.as_ref())
}

fn copy_recursively(src: &Path, dest: &Path) -> std::io::Result<()> {
    if src.is_dir() {
        fs::create_dir_all(dest)?;
        for entry in fs::read_dir(src)? {
            let entry = entry?;
            copy_recursively(&entry.path(), &dest.join(entry.file_name()))?;
        }
        Ok(())
    } else {
        fs::copy(src, dest).map(|_| ())
    }
}

fn remove_temp_dirs(paths: &[PathBuf]) {
    let mut roots = Vec::new();
    for path in paths {
        if let Some(dir) = path.parent() {
            let _ = fs::remove_dir(dir);
            if let Some(root) = dir.parent() {
                if root.file_name() == Some(OsStr::new(DROP_DIR)) {
                    roots.push(root.to_path_buf());
                }
            }
        }
    }
    roots.sort();
    roots.dedup();
    for root in roots {
        let _ = fs::remove_dir(root);
    }
}
