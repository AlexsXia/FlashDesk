//! Overlay DLL for Windows privacy mode.
//!
//! `src/privacy_mode/win_topmost_window.rs` starts a copy of
//! `RuntimeBroker_flashdesk.exe`, injects this DLL into it while the process is
//! suspended, and resumes it. The DLL creates one topmost black window per
//! monitor, keeps them out of screen captures and Aero Peek, and shows or
//! hides them on the messages that module posts.

#![cfg(windows)]

use std::{
    mem::{size_of, transmute, zeroed},
    ptr::{null, null_mut},
    sync::atomic::{AtomicU32, Ordering},
};

use winapi::{
    shared::{
        minwindef::{
            ATOM, BOOL, DWORD, FALSE, FARPROC, HINSTANCE, LPARAM, LPCVOID, LPVOID, LRESULT, TRUE,
            UINT, WPARAM,
        },
        ntdef::{HRESULT, LPCWSTR},
        windef::{HBRUSH, HDC, HMENU, HMONITOR, HWND, RECT},
    },
    um::{
        dwmapi::{DwmSetWindowAttribute, DWMWA_EXCLUDED_FROM_PEEK},
        handleapi::CloseHandle,
        libloaderapi::{DisableThreadLibraryCalls, GetModuleHandleW, GetProcAddress},
        processthreadsapi::{
            CreateThread, GetCurrentProcess, GetCurrentThreadId, TerminateProcess,
        },
        wingdi::{GetStockObject, BLACK_BRUSH},
        winnt::{DLL_PROCESS_ATTACH, DLL_PROCESS_DETACH},
        winuser::*,
    },
};

pub const PRIVACY_WINDOW_CLASS: &str = "FlashDeskPrivacyWindowClass";
pub const PRIVACY_WINDOW_NAME: &str = "FlashDeskPrivacyWindow";

const WM_RUSTDESK_REFRESH_WINDOWS: UINT = WM_APP + 1;
const WM_RUSTDESK_SHUTDOWN_WINDOWS: UINT = WM_APP + 2;
const WM_RUSTDESK_SHOW_WINDOWS: UINT = WM_APP + 3;
const WM_RUSTDESK_HIDE_WINDOWS: UINT = WM_APP + 4;

const ZBID_ABOVELOCK_UX: DWORD = 18;
const WDA_EXCLUDEFROMCAPTURE: DWORD = 0x11;
const MAX_WINDOWS: usize = 16;

type CreateWindowInBandFn = unsafe extern "system" fn(
    DWORD,
    ATOM,
    LPCWSTR,
    DWORD,
    i32,
    i32,
    i32,
    i32,
    HWND,
    HMENU,
    HINSTANCE,
    LPVOID,
    DWORD,
) -> HWND;

// The window thread owns everything below. DllMain only reads THREAD_ID.
static THREAD_ID: AtomicU32 = AtomicU32::new(0);
static mut MODULE: HINSTANCE = null_mut();
static mut WINDOW_ATOM: ATOM = 0;
static mut HWNDS: [HWND; MAX_WINDOWS] = [null_mut(); MAX_WINDOWS];
static mut HWND_COUNT: usize = 0;
static mut REFRESH_PENDING: bool = false;
static mut REFRESHING: bool = false;
static mut SHUTTING_DOWN: bool = false;
static mut SHOW_AFTER_REFRESH: bool = false;
static mut VISIBLE: bool = false;

fn wide(s: &str) -> Vec<u16> {
    s.encode_utf16().chain(std::iter::once(0)).collect()
}

fn failed(hr: HRESULT) -> bool {
    hr < 0
}

unsafe extern "system" fn enum_monitor_proc(
    monitor: HMONITOR,
    _hdc: HDC,
    _rect: *mut RECT,
    lparam: LPARAM,
) -> BOOL {
    let rects = &mut *(lparam as *mut Vec<RECT>);
    let mut info: MONITORINFO = zeroed();
    info.cbSize = size_of::<MONITORINFO>() as DWORD;
    if GetMonitorInfoW(monitor, &mut info) == FALSE {
        return FALSE;
    }
    rects.push(info.rcMonitor);
    TRUE
}

unsafe fn monitor_rects() -> Option<Vec<RECT>> {
    let mut rects: Vec<RECT> = Vec::new();
    if EnumDisplayMonitors(
        null_mut(),
        null(),
        Some(enum_monitor_proc),
        &mut rects as *mut Vec<RECT> as LPARAM,
    ) == FALSE
    {
        return None;
    }
    Some(rects)
}

unsafe fn create_window_in_band() -> Option<CreateWindowInBandFn> {
    let user32 = GetModuleHandleW(wide("user32.dll").as_ptr());
    if user32.is_null() {
        return None;
    }
    let proc = GetProcAddress(user32, b"CreateWindowInBand\0".as_ptr() as *const i8);
    if proc.is_null() {
        return None;
    }
    Some(transmute::<FARPROC, CreateWindowInBandFn>(proc))
}

unsafe fn window_class_atom() -> ATOM {
    if WINDOW_ATOM != 0 {
        return WINDOW_ATOM;
    }
    let class_name = wide(PRIVACY_WINDOW_CLASS);
    let mut wc: WNDCLASSEXW = zeroed();
    wc.cbSize = size_of::<WNDCLASSEXW>() as UINT;
    wc.style = CS_HREDRAW | CS_VREDRAW;
    wc.lpfnWndProc = Some(wnd_proc);
    wc.hInstance = MODULE;
    wc.hCursor = LoadCursorW(null_mut(), IDC_ARROW);
    wc.hbrBackground = GetStockObject(BLACK_BRUSH as i32) as HBRUSH;
    wc.lpszClassName = class_name.as_ptr();
    let atom = RegisterClassExW(&wc);
    if atom != 0 {
        WINDOW_ATOM = atom;
    }
    atom
}

unsafe fn fail_created(hwnd: HWND) -> HWND {
    let was_refreshing = REFRESHING;
    REFRESHING = true;
    DestroyWindow(hwnd);
    REFRESHING = was_refreshing;
    null_mut()
}

unsafe fn create_window(rect: &RECT) -> HWND {
    let atom = window_class_atom();
    if atom == 0 {
        return null_mut();
    }
    let create_in_band = create_window_in_band();
    let hwnd = match create_in_band {
        Some(create) => create(
            WS_EX_TOPMOST | WS_EX_NOACTIVATE,
            atom,
            null(),
            WS_POPUP,
            0,
            0,
            0,
            0,
            null_mut(),
            null_mut(),
            MODULE,
            atom as usize as LPVOID,
            ZBID_ABOVELOCK_UX,
        ),
        None => CreateWindowExW(
            WS_EX_TOPMOST | WS_EX_NOACTIVATE,
            atom as usize as LPCWSTR,
            null(),
            WS_POPUP,
            0,
            0,
            0,
            0,
            null_mut(),
            null_mut(),
            MODULE,
            atom as usize as LPVOID,
        ),
    };
    if hwnd.is_null() {
        return null_mut();
    }

    let title = wide(PRIVACY_WINDOW_NAME);
    if SetWindowTextW(hwnd, title.as_ptr()) == FALSE {
        return fail_created(hwnd);
    }
    if SetWindowPos(
        hwnd,
        null_mut(),
        rect.left,
        rect.top,
        rect.right - rect.left,
        rect.bottom - rect.top,
        SWP_NOZORDER | SWP_NOACTIVATE,
    ) == 0
    {
        return fail_created(hwnd);
    }

    let ex_style = GetWindowLongW(hwnd, GWL_EXSTYLE) as DWORD;
    SetWindowLongW(
        hwnd,
        GWL_EXSTYLE,
        (ex_style
            | WS_EX_TRANSPARENT
            | WS_EX_LAYERED
            | WS_EX_TOOLWINDOW
            | WS_EX_TOPMOST
            | WS_EX_NOACTIVATE) as i32,
    );
    if SetLayeredWindowAttributes(hwnd, 0, 255, LWA_ALPHA) == FALSE {
        return fail_created(hwnd);
    }

    // Keep the overlay visible when the taskbar Peek previews another window.
    let excluded: BOOL = TRUE;
    if failed(DwmSetWindowAttribute(
        hwnd,
        DWMWA_EXCLUDED_FROM_PEEK as DWORD,
        &excluded as *const BOOL as LPCVOID,
        size_of::<BOOL>() as DWORD,
    )) {
        return fail_created(hwnd);
    }
    SetWindowDisplayAffinity(hwnd, WDA_EXCLUDEFROMCAPTURE);

    if UpdateWindow(hwnd) == FALSE {
        return fail_created(hwnd);
    }
    hwnd
}

unsafe fn set_visible(visible: bool) {
    VISIBLE = visible;
    if !visible {
        SHOW_AFTER_REFRESH = false;
    }
    for i in 0..HWND_COUNT {
        ShowWindow(HWNDS[i], if visible { SW_SHOW } else { SW_HIDE });
    }
}

unsafe fn any_visible() -> bool {
    let mut i = 0;
    while i < HWND_COUNT {
        if IsWindowVisible(HWNDS[i]) != FALSE {
            return true;
        }
        i += 1;
    }
    false
}

unsafe fn remove_window(hwnd: HWND) -> bool {
    for i in 0..HWND_COUNT {
        if HWNDS[i] == hwnd {
            for j in (i + 1)..HWND_COUNT {
                HWNDS[j - 1] = HWNDS[j];
            }
            HWND_COUNT -= 1;
            return true;
        }
    }
    false
}

unsafe fn destroy_from(begin: usize) -> bool {
    let was_refreshing = REFRESHING;
    REFRESHING = true;
    let mut ok = true;
    let mut remaining: [HWND; MAX_WINDOWS] = [null_mut(); MAX_WINDOWS];
    let mut remaining_count = begin;
    for i in 0..begin {
        remaining[i] = HWNDS[i];
    }
    for i in begin..HWND_COUNT {
        let hwnd = HWNDS[i];
        if DestroyWindow(hwnd) == FALSE {
            ok = false;
            if IsWindow(hwnd) != FALSE {
                remaining[remaining_count] = hwnd;
                remaining_count += 1;
            }
        }
    }
    for i in 0..remaining_count {
        HWNDS[i] = remaining[i];
    }
    HWND_COUNT = remaining_count;
    REFRESHING = was_refreshing;
    ok
}

unsafe fn create_windows(show: bool) -> bool {
    let rects = match monitor_rects() {
        Some(rects) => rects,
        None => return false,
    };
    if rects.is_empty() {
        return false;
    }
    let begin = HWND_COUNT;
    for rect in &rects {
        if HWND_COUNT == MAX_WINDOWS {
            destroy_from(begin);
            return false;
        }
        let hwnd = create_window(rect);
        if hwnd.is_null() {
            destroy_from(begin);
            return false;
        }
        if show {
            ShowWindow(hwnd, SW_SHOW);
        }
        HWNDS[HWND_COUNT] = hwnd;
        HWND_COUNT += 1;
    }
    true
}

unsafe fn resize_window(hwnd: HWND, rect: &RECT) -> bool {
    if SetWindowPos(
        hwnd,
        null_mut(),
        rect.left,
        rect.top,
        rect.right - rect.left,
        rect.bottom - rect.top,
        SWP_NOZORDER | SWP_NOACTIVATE,
    ) == 0
    {
        return false;
    }
    InvalidateRect(hwnd, null(), TRUE);
    true
}

unsafe fn refresh_windows() -> bool {
    if SHUTTING_DOWN {
        return true;
    }
    let rects = match monitor_rects() {
        Some(rects) => rects,
        None => return false,
    };
    if rects.is_empty() {
        return false;
    }

    let show = SHOW_AFTER_REFRESH || VISIBLE || any_visible();
    let begin = HWND_COUNT;
    for (i, rect) in rects.iter().enumerate() {
        if i < HWND_COUNT {
            if !resize_window(HWNDS[i], rect) {
                return false;
            }
            continue;
        }
        if HWND_COUNT == MAX_WINDOWS {
            destroy_from(begin);
            return false;
        }
        let hwnd = create_window(rect);
        if hwnd.is_null() {
            destroy_from(begin);
            return false;
        }
        if show {
            ShowWindow(hwnd, SW_SHOW);
        }
        HWNDS[HWND_COUNT] = hwnd;
        HWND_COUNT += 1;
    }

    let ok = if HWND_COUNT > rects.len() {
        destroy_from(rects.len())
    } else {
        true
    };
    if ok {
        SHOW_AFTER_REFRESH = false;
    }
    ok
}

unsafe fn schedule_refresh() {
    if REFRESH_PENDING {
        return;
    }
    REFRESH_PENDING = true;
    let thread_id = THREAD_ID.load(Ordering::SeqCst);
    if thread_id == 0 || PostThreadMessageW(thread_id, WM_RUSTDESK_REFRESH_WINDOWS, 0, 0) == FALSE {
        REFRESH_PENDING = false;
    }
}

unsafe fn handle_thread_message(message: UINT) -> bool {
    match message {
        WM_RUSTDESK_REFRESH_WINDOWS => {
            REFRESH_PENDING = false;
            refresh_windows();
            true
        }
        WM_RUSTDESK_SHOW_WINDOWS => {
            set_visible(true);
            true
        }
        WM_RUSTDESK_HIDE_WINDOWS => {
            set_visible(false);
            true
        }
        WM_RUSTDESK_SHUTDOWN_WINDOWS => {
            SHUTTING_DOWN = true;
            destroy_from(0);
            PostQuitMessage(0);
            true
        }
        _ => false,
    }
}

unsafe extern "system" fn wnd_proc(
    hwnd: HWND,
    message: UINT,
    wparam: WPARAM,
    lparam: LPARAM,
) -> LRESULT {
    match message {
        WM_DESTROY => {
            if !REFRESHING && !SHUTTING_DOWN {
                if IsWindowVisible(hwnd) != FALSE {
                    SHOW_AFTER_REFRESH = true;
                }
                if remove_window(hwnd) {
                    schedule_refresh();
                }
            }
        }
        WM_CLOSE => {
            TerminateProcess(GetCurrentProcess(), 0);
            return 0;
        }
        WM_PAINT => {
            let mut ps: PAINTSTRUCT = zeroed();
            let hdc = BeginPaint(hwnd, &mut ps);
            if !hdc.is_null() {
                let mut rect: RECT = zeroed();
                if GetClientRect(hwnd, &mut rect) != FALSE {
                    FillRect(hdc, &rect, GetStockObject(BLACK_BRUSH as i32) as HBRUSH);
                }
                EndPaint(hwnd, &mut ps);
            }
            return 0;
        }
        WM_DISPLAYCHANGE | WM_SETTINGCHANGE => {
            schedule_refresh();
        }
        _ => {}
    }
    DefWindowProcW(hwnd, message, wparam, lparam)
}

unsafe extern "system" fn window_thread(param: LPVOID) -> DWORD {
    MODULE = param as HINSTANCE;

    // Create the thread message queue before the main app can post to it.
    let mut msg: MSG = zeroed();
    PeekMessageW(&mut msg, null_mut(), WM_USER, WM_USER, PM_NOREMOVE);
    THREAD_ID.store(GetCurrentThreadId(), Ordering::SeqCst);

    if !create_windows(false) {
        THREAD_ID.store(0, Ordering::SeqCst);
        return 0;
    }

    loop {
        let ret = GetMessageW(&mut msg, null_mut(), 0, 0);
        if ret == 0 || ret == -1 {
            break;
        }
        if handle_thread_message(msg.message) {
            continue;
        }
        TranslateMessage(&msg);
        DispatchMessageW(&msg);
    }

    THREAD_ID.store(0, Ordering::SeqCst);
    0
}

#[no_mangle]
pub unsafe extern "system" fn DllMain(
    hinstance: HINSTANCE,
    reason: DWORD,
    reserved: LPVOID,
) -> BOOL {
    match reason {
        DLL_PROCESS_ATTACH => {
            DisableThreadLibraryCalls(hinstance);
            let thread = CreateThread(
                null_mut(),
                0,
                Some(window_thread),
                hinstance as LPVOID,
                0,
                null_mut(),
            );
            if !thread.is_null() {
                CloseHandle(thread);
            }
        }
        DLL_PROCESS_DETACH => {
            if reserved.is_null() {
                let thread_id = THREAD_ID.load(Ordering::SeqCst);
                if thread_id != 0 {
                    PostThreadMessageW(thread_id, WM_RUSTDESK_SHUTDOWN_WINDOWS, 0, 0);
                }
            }
        }
        _ => {}
    }
    TRUE
}
