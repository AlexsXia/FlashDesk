use std::{
    collections::HashMap,
    io,
    mem::{size_of, zeroed},
    sync::{Arc, Mutex, OnceLock},
    time::{Duration, Instant},
};

use hbb_common::{anyhow::anyhow, bail, log, ResultType};
#[cfg(feature = "vram")]
use scrap::AdapterDevice;
use scrap::{Frame, PixelBuffer, TraitCapturer};
use winapi::{
    shared::{
        minwindef::{BOOL, DWORD, FALSE, LPARAM, TRUE},
        windef::{HWND, RECT},
    },
    um::{
        dwmapi::{DwmGetWindowAttribute, DWMWA_CLOAKED, DWMWA_EXTENDED_FRAME_BOUNDS},
        winnt::PVOID,
        winuser::{
            BringWindowToTop, CloseDesktop, EnumDesktopWindows, EnumWindows, GetClassNameW,
            GetWindowLongW, GetWindowRect, GetWindowTextLengthW, GetWindowTextW,
            GetWindowThreadProcessId, IsIconic, IsWindow, IsWindowVisible, OpenInputDesktop,
            SetForegroundWindow, ShowWindow, DESKTOP_ENUMERATE, DESKTOP_READOBJECTS, GWL_EXSTYLE,
            SW_RESTORE, WS_EX_TOOLWINDOW,
        },
    },
};
use windows::{
    core::Interface,
    Graphics::{
        Capture::{Direct3D11CaptureFramePool, GraphicsCaptureItem, GraphicsCaptureSession},
        DirectX::{Direct3D11::IDirect3DDevice, DirectXPixelFormat},
        SizeInt32,
    },
    Win32::{
        Foundation::{HMODULE, HWND as WinHwnd},
        Graphics::{
            Direct3D::{
                D3D_DRIVER_TYPE_HARDWARE, D3D_DRIVER_TYPE_WARP, D3D_FEATURE_LEVEL_10_0,
                D3D_FEATURE_LEVEL_10_1, D3D_FEATURE_LEVEL_11_0,
            },
            Direct3D11::{
                D3D11CreateDevice, ID3D11Device, ID3D11DeviceContext, ID3D11Texture2D,
                D3D11_CPU_ACCESS_READ, D3D11_CREATE_DEVICE_BGRA_SUPPORT, D3D11_MAPPED_SUBRESOURCE,
                D3D11_MAP_READ, D3D11_SDK_VERSION, D3D11_TEXTURE2D_DESC, D3D11_USAGE_STAGING,
            },
            Dxgi::{
                Common::{DXGI_FORMAT_B8G8R8A8_UNORM, DXGI_SAMPLE_DESC},
                IDXGIAdapter, IDXGIDevice,
            },
        },
        System::WinRT::{
            Direct3D11::CreateDirect3D11DeviceFromDXGIDevice,
            Graphics::Capture::IGraphicsCaptureItemInterop, RoInitialize, RO_INIT_MULTITHREADED,
        },
    },
};

static GEOMETRIES: OnceLock<Mutex<HashMap<u32, Arc<Mutex<WindowGeometry>>>>> = OnceLock::new();

const EXCLUDED_CLASSES: &[&str] = &[
    "Progman",
    "WorkerW",
    "Shell_TrayWnd",
    "Shell_SecondaryTrayWnd",
    "Windows.UI.Core.CoreWindow",
    "ApplicationManager_DesktopShellWindow",
];

#[derive(Debug, Clone, Copy, Default)]
pub struct WindowGeometry {
    pub x: i32,
    pub y: i32,
    pub width: i32,
    pub height: i32,
}

#[derive(Debug, Clone)]
pub struct WindowEntry {
    pub id: u32,
    pub pid: i32,
    pub title: String,
    pub app_name: String,
    pub geometry: WindowGeometry,
}

fn hwnd_from_id(window_id: u32) -> HWND {
    window_id as i32 as isize as HWND
}

fn id_from_hwnd(hwnd: HWND) -> u32 {
    hwnd as usize as u32
}

/// Windows Graphics Capture needs Windows 10 1903+, and only windows on the
/// interactive desktop of this process can be captured.
fn capture_allowed() -> bool {
    unsafe {
        let _ = RoInitialize(RO_INIT_MULTITHREADED);
    }
    !super::is_prelogin() && GraphicsCaptureSession::IsSupported().unwrap_or(false)
}

unsafe fn class_name(hwnd: HWND) -> String {
    let mut buffer = [0u16; 128];
    let len = GetClassNameW(hwnd, buffer.as_mut_ptr(), buffer.len() as i32);
    String::from_utf16_lossy(&buffer[..len.max(0) as usize])
}

unsafe fn window_geometry(hwnd: HWND) -> Option<WindowGeometry> {
    if IsWindow(hwnd) == FALSE || IsIconic(hwnd) != FALSE {
        return None;
    }
    let mut rect: RECT = zeroed();
    let mut ok = DwmGetWindowAttribute(
        hwnd,
        DWMWA_EXTENDED_FRAME_BOUNDS,
        &mut rect as *mut RECT as PVOID,
        size_of::<RECT>() as DWORD,
    ) == 0;
    if !ok || rect.right <= rect.left || rect.bottom <= rect.top {
        ok = GetWindowRect(hwnd, &mut rect) != 0;
    }
    if !ok || rect.right <= rect.left || rect.bottom <= rect.top {
        return None;
    }
    Some(WindowGeometry {
        x: rect.left,
        y: rect.top,
        width: rect.right - rect.left,
        height: rect.bottom - rect.top,
    })
}

fn app_name_for_pid(pid: u32, cache: &mut HashMap<u32, String>) -> String {
    cache
        .entry(pid)
        .or_insert_with(|| {
            super::get_process_executable_path(pid)
                .ok()
                .and_then(|path| {
                    path.file_stem()
                        .map(|stem| stem.to_string_lossy().into_owned())
                })
                .unwrap_or_default()
        })
        .clone()
}

unsafe fn window_entry(
    hwnd: HWND,
    own_pid: u32,
    app_names: &mut HashMap<u32, String>,
) -> Option<WindowEntry> {
    if IsWindowVisible(hwnd) == FALSE || IsIconic(hwnd) != FALSE {
        return None;
    }
    if GetWindowLongW(hwnd, GWL_EXSTYLE) as u32 & WS_EX_TOOLWINDOW != 0 {
        return None;
    }
    let class = class_name(hwnd);
    if EXCLUDED_CLASSES
        .iter()
        .any(|name| class.eq_ignore_ascii_case(name))
    {
        return None;
    }
    let mut pid = 0u32;
    GetWindowThreadProcessId(hwnd, &mut pid);
    if pid == 0 || pid == own_pid {
        return None;
    }
    let mut cloaked = 0u32;
    if DwmGetWindowAttribute(
        hwnd,
        DWMWA_CLOAKED,
        &mut cloaked as *mut u32 as PVOID,
        size_of::<u32>() as DWORD,
    ) == 0
        && cloaked != 0
    {
        return None;
    }
    let len = GetWindowTextLengthW(hwnd);
    if len <= 0 {
        return None;
    }
    let mut title = vec![0u16; len as usize + 1];
    let len = GetWindowTextW(hwnd, title.as_mut_ptr(), title.len() as i32);
    if len <= 0 {
        return None;
    }
    let title = String::from_utf16_lossy(&title[..len as usize]);
    if title.trim().is_empty() {
        return None;
    }
    let geometry = window_geometry(hwnd)?;
    if geometry.width < 80 || geometry.height < 60 {
        return None;
    }
    Some(WindowEntry {
        id: id_from_hwnd(hwnd),
        pid: pid as i32,
        title,
        app_name: app_name_for_pid(pid, app_names),
        geometry,
    })
}

struct EnumContext {
    own_pid: u32,
    app_names: HashMap<u32, String>,
    entries: Vec<WindowEntry>,
}

unsafe extern "system" fn enum_window(hwnd: HWND, lparam: LPARAM) -> BOOL {
    let context = &mut *(lparam as *mut EnumContext);
    if let Some(entry) = window_entry(hwnd, context.own_pid, &mut context.app_names) {
        context.entries.push(entry);
    }
    TRUE
}

pub fn list_windows() -> ResultType<Vec<WindowEntry>> {
    // The installed service starts --server on its own desktop; enumeration and
    // capture must run on the user's input desktop.
    super::try_change_desktop();
    let mut context = EnumContext {
        own_pid: std::process::id(),
        app_names: HashMap::new(),
        entries: Vec::new(),
    };
    unsafe {
        // EnumWindows only enumerates the calling thread's desktop; use the
        // input desktop explicitly in case try_change_desktop() could not
        // switch this thread.
        let desktop = OpenInputDesktop(0, FALSE, DESKTOP_ENUMERATE | DESKTOP_READOBJECTS);
        let input_desktop = !desktop.is_null();
        if desktop.is_null() {
            EnumWindows(
                Some(enum_window),
                &mut context as *mut EnumContext as LPARAM,
            );
        } else {
            EnumDesktopWindows(
                desktop,
                Some(enum_window),
                &mut context as *mut EnumContext as LPARAM,
            );
            CloseDesktop(desktop);
        }
        log::debug!(
            "list_windows: {} entries, input desktop: {}",
            context.entries.len(),
            input_desktop
        );
    }
    let mut entries = context.entries;
    entries.sort_by(|a, b| {
        a.app_name
            .to_lowercase()
            .cmp(&b.app_name.to_lowercase())
            .then_with(|| a.title.to_lowercase().cmp(&b.title.to_lowercase()))
    });
    Ok(entries)
}

pub fn find_window(window_id: u32) -> ResultType<Option<WindowEntry>> {
    super::try_change_desktop();
    let hwnd = hwnd_from_id(window_id);
    if unsafe { IsWindow(hwnd) } == FALSE {
        return Ok(None);
    }
    let mut app_names = HashMap::new();
    Ok(unsafe { window_entry(hwnd, std::process::id(), &mut app_names) })
}

pub fn register_window(window_id: u32, geometry: WindowGeometry) -> Arc<Mutex<WindowGeometry>> {
    let mut geometries = GEOMETRIES
        .get_or_init(|| Mutex::new(HashMap::new()))
        .lock()
        .unwrap();
    geometries
        .entry(window_id)
        .or_insert_with(|| Arc::new(Mutex::new(geometry)))
        .clone()
}

pub fn unregister_window(window_id: u32) {
    if let Some(geometries) = GEOMETRIES.get() {
        geometries.lock().unwrap().remove(&window_id);
    }
}

pub fn create_capturer(
    window_id: u32,
) -> ResultType<(Box<dyn TraitCapturer>, Arc<Mutex<WindowGeometry>>, i32)> {
    super::try_change_desktop();
    let hwnd = hwnd_from_id(window_id);
    let mut app_names = HashMap::new();
    let entry = unsafe { window_entry(hwnd, std::process::id(), &mut app_names) }
        .ok_or_else(|| anyhow!("window {window_id} is not available for capture"))?;
    if entry.geometry.width < 1 || entry.geometry.height < 1 {
        bail!(
            "invalid window size {}x{}",
            entry.geometry.width,
            entry.geometry.height
        );
    }
    let geometry = register_window(window_id, entry.geometry);
    let capturer = WindowCapturer::new(hwnd, entry.geometry, geometry.clone())?;
    Ok((Box::new(capturer), geometry, entry.pid))
}

pub fn activate_window(window_id: u32, _pid: i32) {
    let hwnd = hwnd_from_id(window_id);
    unsafe {
        if IsWindow(hwnd) == FALSE {
            return;
        }
        if IsIconic(hwnd) != FALSE {
            ShowWindow(hwnd, SW_RESTORE);
        }
        SetForegroundWindow(hwnd);
        BringWindowToTop(hwnd);
    }
}

unsafe fn create_d3d11_device() -> ResultType<(ID3D11Device, ID3D11DeviceContext)> {
    let levels = [
        D3D_FEATURE_LEVEL_11_0,
        D3D_FEATURE_LEVEL_10_1,
        D3D_FEATURE_LEVEL_10_0,
    ];
    for driver in [D3D_DRIVER_TYPE_HARDWARE, D3D_DRIVER_TYPE_WARP] {
        let mut device: Option<ID3D11Device> = None;
        let mut context: Option<ID3D11DeviceContext> = None;
        let mut level = D3D_FEATURE_LEVEL_11_0;
        let created = D3D11CreateDevice(
            None::<&IDXGIAdapter>,
            driver,
            HMODULE::default(),
            D3D11_CREATE_DEVICE_BGRA_SUPPORT,
            Some(&levels[..]),
            D3D11_SDK_VERSION,
            Some(&mut device),
            Some(&mut level),
            Some(&mut context),
        );
        if created.is_ok() {
            if let (Some(device), Some(context)) = (device, context) {
                return Ok((device, context));
            }
        }
    }
    bail!("failed to create a Direct3D 11 device for window capture")
}

unsafe fn create_staging_texture(
    device: &ID3D11Device,
    width: usize,
    height: usize,
) -> ResultType<ID3D11Texture2D> {
    let desc = D3D11_TEXTURE2D_DESC {
        Width: width as u32,
        Height: height as u32,
        MipLevels: 1,
        ArraySize: 1,
        Format: DXGI_FORMAT_B8G8R8A8_UNORM,
        SampleDesc: DXGI_SAMPLE_DESC {
            Count: 1,
            Quality: 0,
        },
        Usage: D3D11_USAGE_STAGING,
        BindFlags: 0,
        CPUAccessFlags: D3D11_CPU_ACCESS_READ.0 as u32,
        MiscFlags: 0,
    };
    let mut texture: Option<ID3D11Texture2D> = None;
    device.CreateTexture2D(&desc, None, Some(&mut texture))?;
    texture.ok_or_else(|| anyhow!("failed to create a staging texture for window capture"))
}

struct WindowCapturer {
    hwnd: HWND,
    _device: ID3D11Device,
    context: ID3D11DeviceContext,
    frame_pool: Direct3D11CaptureFramePool,
    _session: GraphicsCaptureSession,
    staging: ID3D11Texture2D,
    width: usize,
    height: usize,
    geometry: Arc<Mutex<WindowGeometry>>,
    pixels: Vec<u8>,
    saved: Vec<u8>,
}

impl WindowCapturer {
    fn new(
        hwnd: HWND,
        geometry: WindowGeometry,
        live_geometry: Arc<Mutex<WindowGeometry>>,
    ) -> ResultType<Self> {
        if !capture_allowed() {
            bail!("window capture is not available on this desktop");
        }
        let width = geometry.width as usize;
        let height = geometry.height as usize;
        unsafe {
            let (device, context) = create_d3d11_device()?;
            let dxgi_device: IDXGIDevice = device.cast()?;
            let inspectable = CreateDirect3D11DeviceFromDXGIDevice(&dxgi_device)?;
            let d3d_device: IDirect3DDevice = inspectable.cast()?;
            let interop =
                windows::core::factory::<GraphicsCaptureItem, IGraphicsCaptureItemInterop>()?;
            let item: GraphicsCaptureItem =
                interop.CreateForWindow(WinHwnd(hwnd as *mut core::ffi::c_void))?;
            let size = SizeInt32 {
                Width: width as i32,
                Height: height as i32,
            };
            let frame_pool = Direct3D11CaptureFramePool::CreateFreeThreaded(
                &d3d_device,
                DirectXPixelFormat::B8G8R8A8UIntNormalized,
                2,
                size,
            )?;
            let session = frame_pool.CreateCaptureSession(&item)?;
            let _ = session.SetIsCursorCaptureEnabled(false);
            let _ = session.SetIsBorderRequired(false);
            session.StartCapture()?;
            let staging = create_staging_texture(&device, width, height)?;
            Ok(Self {
                hwnd,
                _device: device,
                context,
                frame_pool,
                _session: session,
                staging,
                width,
                height,
                geometry: live_geometry,
                pixels: vec![0u8; width * height * 4],
                saved: Vec::new(),
            })
        }
    }

    fn update_geometry(&self) {
        let Some(geometry) = (unsafe { window_geometry(self.hwnd) }) else {
            return;
        };
        if let Ok(mut current) = self.geometry.lock() {
            *current = geometry;
        }
    }

    fn try_capture(&mut self) -> bool {
        let frame = match self.frame_pool.TryGetNextFrame() {
            Ok(frame) => frame,
            Err(_) => return false,
        };
        unsafe {
            let Ok(surface) = frame.Surface() else {
                return false;
            };
            let Ok(texture) = surface.cast::<ID3D11Texture2D>() else {
                return false;
            };
            self.context.CopyResource(&self.staging, &texture);
            let mut mapped: D3D11_MAPPED_SUBRESOURCE = zeroed();
            if self
                .context
                .Map(&self.staging, 0, D3D11_MAP_READ, 0, Some(&mut mapped))
                .is_err()
            {
                return false;
            }
            let row_bytes = self.width * 4;
            let pitch = mapped.RowPitch as usize;
            if pitch >= row_bytes {
                let data =
                    std::slice::from_raw_parts(mapped.pData as *const u8, pitch * self.height);
                for (dst, src) in self
                    .pixels
                    .chunks_exact_mut(row_bytes)
                    .zip(data.chunks_exact(pitch))
                {
                    dst.copy_from_slice(&src[..row_bytes]);
                }
            }
            self.context.Unmap(&self.staging, 0);
            let _ = frame.Close();
        }
        true
    }
}

impl TraitCapturer for WindowCapturer {
    fn frame<'a>(&'a mut self, timeout: Duration) -> io::Result<Frame<'a>> {
        self.update_geometry();
        let deadline = Instant::now() + timeout.max(Duration::from_millis(20));
        let mut captured = false;
        loop {
            if self.try_capture() {
                captured = true;
                break;
            }
            if Instant::now() >= deadline {
                break;
            }
            std::thread::sleep(Duration::from_millis(4));
        }
        if !captured {
            return Err(io::ErrorKind::WouldBlock.into());
        }
        scrap::would_block_if_equal(&mut self.saved, &self.pixels)?;
        Ok(Frame::PixelBuffer(PixelBuffer::with_BGRA(
            &self.pixels,
            self.width,
            self.height,
        )))
    }

    fn is_gdi(&self) -> bool {
        false
    }

    fn set_gdi(&mut self) -> bool {
        false
    }

    #[cfg(feature = "vram")]
    fn device(&self) -> AdapterDevice {
        AdapterDevice::default()
    }

    #[cfg(feature = "vram")]
    fn set_output_texture(&mut self, _texture: bool) {}
}
