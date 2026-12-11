use std::{
    collections::HashMap,
    ffi::{c_char, c_void, CStr},
    io,
    sync::{mpsc, Arc, Mutex, Once, OnceLock},
    time::Duration,
};

use block::ConcreteBlock;
use cocoa::base::{id, BOOL, NO, YES};
use core_foundation::base::CFRetain;
use core_graphics::{
    base::{kCGImageAlphaPremultipliedFirst, kCGBitmapByteOrder32Little},
    color_space::CGColorSpace,
    context::CGContext,
    geometry::{CGPoint, CGRect, CGSize},
    image::CGImage,
    sys,
};
use foreign_types::ForeignType;
use hbb_common::{anyhow::anyhow, bail, libc, ResultType};
use objc::runtime::Class;
use objc::{msg_send, sel, sel_impl};
use scrap::{Frame, PixelBuffer, TraitCapturer};

#[link(name = "ScreenCaptureKit", kind = "framework")]
extern "C" {}

static SCK_INIT: Once = Once::new();
static GEOMETRIES: OnceLock<Mutex<HashMap<u32, Arc<Mutex<WindowGeometry>>>>> = OnceLock::new();

#[derive(Debug, Clone, Copy, Default)]
pub struct WindowGeometry {
    pub x: i32,
    pub y: i32,
    pub width: i32,
    pub height: i32,
}

impl WindowGeometry {
    fn from_rect(rect: CGRect) -> Self {
        Self {
            x: rect.origin.x.round() as i32,
            y: rect.origin.y.round() as i32,
            width: rect.size.width.round() as i32,
            height: rect.size.height.round() as i32,
        }
    }
}

#[derive(Debug, Clone)]
pub struct WindowEntry {
    pub id: u32,
    pub pid: i32,
    pub title: String,
    pub app_name: String,
    pub geometry: WindowGeometry,
}

struct ObjcRef(id);

impl ObjcRef {
    unsafe fn retained(obj: id) -> Self {
        let _: id = msg_send![obj, retain];
        ObjcRef(obj)
    }

    unsafe fn owned(obj: id) -> Self {
        ObjcRef(obj)
    }
}

impl Drop for ObjcRef {
    fn drop(&mut self) {
        if !self.0.is_null() {
            unsafe {
                let _: () = msg_send![self.0, release];
            }
        }
    }
}

fn ensure_sck_loaded() {
    SCK_INIT.call_once(|| unsafe {
        let path = b"/System/Library/Frameworks/ScreenCaptureKit.framework/ScreenCaptureKit\0";
        libc::dlopen(
            path.as_ptr() as *const c_char,
            libc::RTLD_LAZY | libc::RTLD_GLOBAL,
        );
    });
}

fn sck_class(name: &str) -> ResultType<&'static Class> {
    ensure_sck_loaded();
    Class::get(name).ok_or_else(|| anyhow!("ScreenCaptureKit class {name} is unavailable"))
}

unsafe fn nsstring_to_string(s: id) -> String {
    if s.is_null() {
        return String::new();
    }
    let utf8: *const c_char = msg_send![s, UTF8String];
    if utf8.is_null() {
        String::new()
    } else {
        CStr::from_ptr(utf8).to_string_lossy().into_owned()
    }
}

fn get_content() -> ResultType<ObjcRef> {
    let cls = sck_class("SCShareableContent")?;
    let (tx, rx) = mpsc::channel::<Result<id, String>>();
    let handler = ConcreteBlock::new(move |content: id, error: id| {
        if content.is_null() {
            let msg = if error.is_null() {
                "failed to get shareable content".to_owned()
            } else {
                unsafe { nsstring_to_string(msg_send![error, localizedDescription]) }
            };
            let _ = tx.send(Err(msg));
        } else {
            unsafe {
                let _: id = msg_send![content, retain];
            }
            let _ = tx.send(Ok(content));
        }
    })
    .copy();
    let handler_ptr = &*handler as *const block::Block<_, _> as id;
    unsafe {
        let _: () = msg_send![
            cls,
            getShareableContentExcludingDesktopWindows: NO
            onScreenWindowsOnly: YES
            completionHandler: handler_ptr
        ];
    }
    match rx.recv_timeout(Duration::from_secs(5)) {
        Ok(Ok(content)) => Ok(unsafe { ObjcRef::owned(content) }),
        Ok(Err(e)) => bail!("{e}"),
        Err(_) => bail!("timed out waiting for shareable content"),
    }
}

unsafe fn window_geometry(window: id) -> WindowGeometry {
    let rect: CGRect = msg_send![window, frame];
    WindowGeometry::from_rect(rect)
}

/// SCWindow is a snapshot taken when the shareable content is fetched, so its
/// frame never changes. Read the live frame from the window server instead.
unsafe fn live_window_geometry(window_id: u32) -> Option<WindowGeometry> {
    use core_foundation::{
        base::TCFType,
        dictionary::CFDictionary,
        number::CFNumber,
        string::CFString,
    };
    use core_graphics::window::{
        copy_window_info, kCGWindowBounds, kCGWindowListOptionIncludingWindow, kCGWindowNumber,
    };

    let array = copy_window_info(kCGWindowListOptionIncludingWindow, window_id)?;
    let number_key = CFString::wrap_under_get_rule(kCGWindowNumber);
    let bounds_key = CFString::wrap_under_get_rule(kCGWindowBounds);
    for value in array.get_all_values() {
        let dict: CFDictionary = CFDictionary::wrap_under_get_rule(value as _);
        let Some(number) = dict.find(number_key.as_CFTypeRef()) else {
            continue;
        };
        if CFNumber::wrap_under_get_rule(*number as _).to_i64() != Some(window_id as i64) {
            continue;
        }
        let Some(bounds) = dict.find(bounds_key.as_CFTypeRef()) else {
            return None;
        };
        let bounds: CFDictionary = CFDictionary::wrap_under_get_rule(*bounds as _);
        let read = |name: &str| -> Option<f64> {
            let key = CFString::new(name);
            let value = bounds.find(key.as_CFTypeRef())?;
            CFNumber::wrap_under_get_rule(*value as _).to_f64()
        };
        return Some(WindowGeometry {
            x: read("X")?.round() as i32,
            y: read("Y")?.round() as i32,
            width: read("Width")?.round() as i32,
            height: read("Height")?.round() as i32,
        });
    }
    None
}

unsafe fn window_pid(window: id) -> i32 {
    let app: id = msg_send![window, owningApplication];
    if app.is_null() {
        -1
    } else {
        msg_send![app, processID]
    }
}

unsafe fn eligible(window: id) -> bool {
    let layer: isize = msg_send![window, windowLayer];
    if layer != 0 {
        return false;
    }
    let on_screen: BOOL = msg_send![window, isOnScreen];
    if on_screen == NO {
        return false;
    }
    let app: id = msg_send![window, owningApplication];
    if app.is_null() {
        return false;
    }
    let pid: i32 = msg_send![app, processID];
    if pid == std::process::id() as i32 {
        return false;
    }
    let rect: CGRect = msg_send![window, frame];
    rect.size.width >= 80.0 && rect.size.height >= 60.0
}

unsafe fn collect_windows(content: id) -> Vec<WindowEntry> {
    let windows: id = msg_send![content, windows];
    let count: usize = msg_send![windows, count];
    let mut entries = Vec::new();
    for i in 0..count {
        let window: id = msg_send![windows, objectAtIndex: i];
        if !eligible(window) {
            continue;
        }
        let app: id = msg_send![window, owningApplication];
        let app_name = nsstring_to_string(msg_send![app, applicationName]);
        if app_name.is_empty() || app_name == "Window Server" || app_name == "Dock" {
            continue;
        }
        entries.push(WindowEntry {
            id: msg_send![window, windowID],
            pid: msg_send![app, processID],
            title: nsstring_to_string(msg_send![window, title]),
            app_name,
            geometry: window_geometry(window),
        });
    }
    entries
}

unsafe fn find_window_object(content: id, window_id: u32) -> Option<id> {
    let windows: id = msg_send![content, windows];
    let count: usize = msg_send![windows, count];
    for i in 0..count {
        let window: id = msg_send![windows, objectAtIndex: i];
        let id: u32 = msg_send![window, windowID];
        if id == window_id && eligible(window) {
            return Some(window);
        }
    }
    None
}

pub fn list_windows() -> ResultType<Vec<WindowEntry>> {
    let content = get_content()?;
    let mut entries = unsafe { collect_windows(content.0) };
    entries.sort_by(|a, b| {
        a.app_name
            .to_lowercase()
            .cmp(&b.app_name.to_lowercase())
            .then_with(|| a.title.to_lowercase().cmp(&b.title.to_lowercase()))
    });
    Ok(entries)
}

pub fn find_window(window_id: u32) -> ResultType<Option<WindowEntry>> {
    let content = get_content()?;
    Ok(unsafe { collect_windows(content.0) }
        .into_iter()
        .find(|w| w.id == window_id))
}

pub fn register_window(
    window_id: u32,
    geometry: WindowGeometry,
) -> Arc<Mutex<WindowGeometry>> {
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
    let content = get_content()?;
    let window = unsafe { find_window_object(content.0, window_id) }
        .ok_or_else(|| anyhow!("window {window_id} is not available for capture"))?;
    let geometry = unsafe { window_geometry(window) };
    if geometry.width < 1 || geometry.height < 1 {
        bail!("invalid window size {}x{}", geometry.width, geometry.height);
    }
    let pid = unsafe { window_pid(window) };
    let (width, height) = (geometry.width as usize, geometry.height as usize);
    unsafe {
        let filter: id = msg_send![sck_class("SCContentFilter")?, alloc];
        let filter: id = msg_send![filter, initWithDesktopIndependentWindow: window];
        if filter.is_null() {
            bail!("failed to create a content filter for window {window_id}");
        }
        let config: id = msg_send![sck_class("SCStreamConfiguration")?, new];
        let _: () = msg_send![config, setWidth: width as isize];
        let _: () = msg_send![config, setHeight: height as isize];
        let _: () = msg_send![config, setShowsCursor: NO];
        let geometry = register_window(window_id, geometry);
        let capturer = WindowCapturer {
            window: ObjcRef::retained(window),
            window_id,
            filter: ObjcRef::owned(filter),
            config: ObjcRef::owned(config),
            width,
            height,
            geometry: geometry.clone(),
            saved: Vec::new(),
        };
        Ok((Box::new(capturer), geometry, pid))
    }
}

pub fn activate_window(_window_id: u32, pid: i32) {
    if pid <= 0 {
        return;
    }
    dispatch::Queue::main().exec_async(move || unsafe {
        let Some(cls) = Class::get("NSRunningApplication") else {
            return;
        };
        let app: id = msg_send![cls, runningApplicationWithProcessIdentifier: pid];
        if app.is_null() {
            return;
        }
        let _: BOOL = msg_send![app, activateWithOptions: 1usize];
    });
}

struct WindowCapturer {
    window: ObjcRef,
    window_id: u32,
    filter: ObjcRef,
    config: ObjcRef,
    width: usize,
    height: usize,
    geometry: Arc<Mutex<WindowGeometry>>,
    saved: Vec<u8>,
}

impl WindowCapturer {
    fn capture(&self, timeout: Duration) -> io::Result<Vec<u8>> {
        let (tx, rx) = mpsc::channel::<Result<Vec<u8>, String>>();
        let (width, height) = (self.width, self.height);
        let handler = ConcreteBlock::new(move |image: *mut sys::CGImage, error: id| {
            if image.is_null() {
                let msg = if error.is_null() {
                    "window capture failed".to_owned()
                } else {
                    unsafe { nsstring_to_string(msg_send![error, localizedDescription]) }
                };
                let _ = tx.send(Err(msg));
                return;
            }
            unsafe {
                CFRetain(image as *const c_void);
                let image = CGImage::from_ptr(image);
                let _ = tx.send(Ok(draw_to_bgra(&image, width, height)));
            }
        })
        .copy();
        let handler_ptr = &*handler as *const block::Block<_, _> as id;
        let cls = sck_class("SCScreenshotManager")
            .map_err(|e| io::Error::new(io::ErrorKind::Other, e.to_string()))?;
        unsafe {
            let _: () = msg_send![
                cls,
                captureImageWithFilter: self.filter.0
                configuration: self.config.0
                completionHandler: handler_ptr
            ];
        }
        match rx.recv_timeout(timeout) {
            Ok(Ok(data)) => Ok(data),
            Ok(Err(e)) => Err(io::Error::new(io::ErrorKind::Other, e)),
            Err(_) => Err(io::ErrorKind::WouldBlock.into()),
        }
    }
}

impl TraitCapturer for WindowCapturer {
    fn frame<'a>(&'a mut self, timeout: Duration) -> io::Result<Frame<'a>> {
        let geometry = unsafe { live_window_geometry(self.window_id) }
            .unwrap_or_else(|| unsafe { window_geometry(self.window.0) });
        if let Ok(mut current) = self.geometry.lock() {
            *current = geometry;
        }
        let data = self.capture(timeout.max(Duration::from_secs(2)))?;
        scrap::would_block_if_equal(&mut self.saved, &data)?;
        Ok(Frame::PixelBuffer(PixelBuffer::from_bgra(
            data,
            self.width,
            self.height,
            self.width * 4,
        )))
    }
}

unsafe fn draw_to_bgra(image: &CGImage, width: usize, height: usize) -> Vec<u8> {
    let mut data = vec![0u8; width * height * 4];
    let space = CGColorSpace::create_device_rgb();
    let context = CGContext::create_bitmap_context(
        Some(data.as_mut_ptr() as *mut c_void),
        width,
        height,
        8,
        width * 4,
        &space,
        kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little,
    );
    context.draw_image(
        CGRect::new(
            &CGPoint::new(0.0, 0.0),
            &CGSize::new(width as f64, height as f64),
        ),
        image,
    );
    data
}
