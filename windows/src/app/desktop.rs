//! Finds monitors, windows, the taskbar and desktop icons. Only positions are read, never contents.

use snow_core::{
    geometry::{pt, Point, Rect},
    surfaces::{Desktop, WindowFrame},
};
use std::{
    ffi::c_void,
    sync::{Arc, Mutex},
    time::Duration,
};
use windows::{
    core::{w, Interface, Result, BOOL, PCWSTR},
    Win32::{
        Foundation::{HWND, LPARAM, POINT, RECT},
        Graphics::{
            Dwm::{DwmGetWindowAttribute, DWMWA_CLOAKED, DWMWA_EXTENDED_FRAME_BOUNDS},
            Gdi::{ClientToScreen, EnumDisplayMonitors, GetMonitorInfoW, HDC, HMONITOR, MONITORINFO},
        },
        System::{
            Com::{CoCreateInstance, CoInitializeEx, CoTaskMemFree, IServiceProvider, CLSCTX_ALL, COINIT_APARTMENTTHREADED},
            Variant::VARIANT,
        },
        UI::{
            HiDpi::{GetDpiForMonitor, GetDpiForWindow, MDT_EFFECTIVE_DPI},
            Shell::{
                IFolderView2, IShellBrowser, IShellWindows, SID_STopLevelBrowser, ShellWindows, SWC_DESKTOP,
                SWFO_NEEDDISPATCH,
            },
            WindowsAndMessaging::*,
        },
    },
};

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Monitor {
    pub rect: RECT,
    /// Pixels per point.
    pub scale: f64,
    pub is_primary: bool,
}

impl Monitor {
    pub fn width(&self) -> i32 {
        self.rect.right - self.rect.left
    }

    pub fn height(&self) -> i32 {
        self.rect.bottom - self.rect.top
    }

    /// Points from the bottom left of this monitor.
    pub fn point(&self, p: POINT) -> Point {
        pt((p.x - self.rect.left) as f64 / self.scale, (self.rect.bottom - p.y) as f64 / self.scale)
    }

    fn local(&self, r: &RECT) -> Rect {
        let low = self.point(POINT { x: r.left, y: r.bottom });
        let high = self.point(POINT { x: r.right, y: r.top });
        Rect { left: low.x, bottom: low.y, right: high.x, top: high.y }
    }

    fn touches(&self, r: &RECT) -> bool {
        r.left < self.rect.right && r.right > self.rect.left && r.top < self.rect.bottom && r.bottom > self.rect.top
    }

    fn is_covered_by(&self, r: &RECT) -> bool {
        r.left <= self.rect.left && r.top <= self.rect.top && r.right >= self.rect.right && r.bottom >= self.rect.bottom
    }
}

pub fn monitors() -> Vec<Monitor> {
    unsafe extern "system" fn add(monitor: HMONITOR, _: HDC, _: *mut RECT, list: LPARAM) -> BOOL {
        let list = &mut *(list.0 as *mut Vec<Monitor>);
        let mut info = MONITORINFO { cbSize: size_of::<MONITORINFO>() as u32, ..Default::default() };
        let (mut dpi, mut dpi_y) = (96, 96);
        if GetMonitorInfoW(monitor, &mut info).as_bool() {
            let _ = GetDpiForMonitor(monitor, MDT_EFFECTIVE_DPI, &mut dpi, &mut dpi_y);
            let is_primary = info.dwFlags & MONITORINFOF_PRIMARY != 0;
            list.push(Monitor { rect: info.rcMonitor, scale: dpi as f64 / 96.0, is_primary });
        }
        true.into()
    }
    let mut list: Vec<Monitor> = vec![];
    unsafe {
        let _ = EnumDisplayMonitors(None, None, Some(add), LPARAM(&mut list as *mut _ as isize));
    }
    list
}

pub struct AppWindow {
    pub handle: isize,
    rect: RECT,
    is_away: bool,
    is_full_screen: bool,
}

pub fn class_name(window: HWND) -> String {
    let mut name = [0; 64];
    let length = unsafe { GetClassNameW(window, &mut name) };
    String::from_utf16_lossy(&name[..length.max(0) as usize])
}

fn attribute<T: Default>(window: HWND, which: windows::Win32::Graphics::Dwm::DWMWINDOWATTRIBUTE) -> Option<T> {
    let mut value = T::default();
    unsafe {
        DwmGetWindowAttribute(window, which, &mut value as *mut T as *mut c_void, size_of::<T>() as u32).ok()?;
    }
    Some(value)
}

/// Windows of apps, front to back.
pub fn windows() -> Vec<AppWindow> {
    unsafe extern "system" fn add(window: HWND, list: LPARAM) -> BOOL {
        let list = &mut *(list.0 as *mut Vec<AppWindow>);
        if let Some(found) = inspect(window) {
            list.push(found);
        }
        true.into()
    }
    let mut list: Vec<AppWindow> = vec![];
    unsafe {
        let _ = EnumWindows(Some(add), LPARAM(&mut list as *mut _ as isize));
    }
    list
}

fn inspect(window: HWND) -> Option<AppWindow> {
    unsafe {
        if !IsWindowVisible(window).as_bool() || IsIconic(window).as_bool() {
            return None;
        }
        let extended = WINDOW_EX_STYLE(GetWindowLongPtrW(window, GWL_EXSTYLE) as u32);
        // Menus, tooltips and other overlays.
        if extended.contains(WS_EX_TOOLWINDOW) || extended.contains(WS_EX_TRANSPARENT) {
            return None;
        }
        let rect: RECT = attribute(window, DWMWA_EXTENDED_FRAME_BOUNDS)?;
        if rect.right - rect.left < 100 || rect.bottom - rect.top < 60 {
            return None;
        }
        // Hidden by the shell because it is on another virtual desktop; any other cloak means it is not shown at all.
        let cloak: u32 = attribute(window, DWMWA_CLOAKED).unwrap_or(0);
        if cloak != 0 && cloak != 2 {
            return None;
        }
        let shell = ["Progman", "WorkerW", "Shell_TrayWnd", "Shell_SecondaryTrayWnd", "Windows.UI.Core.CoreWindow"];
        if shell.contains(&class_name(window).as_str()) {
            return None;
        }
        let style = WINDOW_STYLE(GetWindowLongPtrW(window, GWL_STYLE) as u32);
        let is_maximized = IsZoomed(window).as_bool() && style.contains(WS_CAPTION);
        Some(AppWindow { handle: window.0 as isize, rect, is_away: cloak != 0, is_full_screen: !is_maximized })
    }
}

/// Whether the frontmost window on a monitor fills all of it, taskbar included.
pub fn is_full_screen(monitor: &Monitor, windows: &[AppWindow]) -> bool {
    windows
        .iter()
        .find(|w| !w.is_away && monitor.touches(&w.rect))
        .is_some_and(|w| w.is_full_screen && monitor.is_covered_by(&w.rect))
}

/// A taskbar along the bottom, unless it is tucked away.
fn taskbar(monitor: &Monitor) -> Option<RECT> {
    let mut found = None;
    for class in [w!("Shell_TrayWnd"), w!("Shell_SecondaryTrayWnd")] {
        let mut last = None;
        while let Ok(bar) = unsafe { FindWindowExW(None, last, class, PCWSTR::null()) } {
            last = Some(bar);
            let mut rect = RECT::default();
            let is_shown = unsafe { IsWindowVisible(bar).as_bool() && GetWindowRect(bar, &mut rect).is_ok() };
            let is_level = rect.right - rect.left > (rect.bottom - rect.top) * 4;
            if is_shown
                && is_level
                && monitor.touches(&rect)
                && rect.top > monitor.rect.top + monitor.height() / 2
                && monitor.rect.bottom - rect.top > 10
            {
                found = Some(rect);
            }
        }
    }
    found
}

pub fn describe(monitor: &Monitor, windows: &[AppWindow], icons: &[RECT]) -> Desktop {
    Desktop {
        width: monitor.width() as f64 / monitor.scale,
        height: monitor.height() as f64 / monitor.scale,
        windows: windows
            .iter()
            .filter(|w| monitor.touches(&w.rect))
            // Clear of the fixed numbers for the taskbar and the ground.
            .map(|w| WindowFrame { id: 1 << 40 | w.handle as u32 as u64, rect: monitor.local(&w.rect), is_away: w.is_away })
            .collect(),
        taskbar: taskbar(monitor).map(|r| monitor.local(&r)),
        icons: icons.iter().filter(|r| monitor.touches(r)).map(|r| monitor.local(r)).collect(),
    }
}

/// Keeps a list of desktop icons up to date. Asking Explorer takes too long to do it every frame.
pub fn watch_icons() -> Arc<Mutex<Vec<RECT>>> {
    let shared = Arc::new(Mutex::new(vec![]));
    let list = shared.clone();
    std::thread::spawn(move || unsafe {
        let _ = CoInitializeEx(None, COINIT_APARTMENTTHREADED);
        loop {
            // Explorer may be restarting; its icons are gone until it is back.
            let found = icons().unwrap_or_default();
            if let Ok(mut list) = list.lock() {
                *list = found;
            }
            std::thread::sleep(Duration::from_secs(2));
        }
    });
    shared
}

fn icons() -> Result<Vec<RECT>> {
    unsafe {
        let shell: IShellWindows = CoCreateInstance(&ShellWindows, None, CLSCTX_ALL)?;
        let (nothing, mut handle) = (VARIANT::default(), 0);
        let desktop = shell.FindWindowSW(&nothing, &nothing, SWC_DESKTOP, &mut handle, SWFO_NEEDDISPATCH)?;
        let browser: IShellBrowser = desktop.cast::<IServiceProvider>()?.QueryService(&SID_STopLevelBrowser)?;
        let shell_view = browser.QueryActiveShellView()?;
        let view: IFolderView2 = shell_view.cast()?;
        let frame = shell_view.GetWindow()?;
        let list = FindWindowExW(Some(frame), None, w!("SysListView32"), PCWSTR::null()).unwrap_or(frame);
        if !IsWindowVisible(list).as_bool() {
            return Ok(vec![]);
        }
        let mut origin = POINT::default();
        let _ = ClientToScreen(list, &mut origin);
        let (mut mode, mut size) = (Default::default(), 48);
        view.GetViewModeAndIconSize(&mut mode, &mut size)?;
        let size = size * GetDpiForWindow(list).max(96) as i32 / 96;
        let mut result = vec![];
        for index in 0..view.ItemCount(windows::Win32::UI::Shell::SVGIO_ALLVIEW)?.min(400) {
            let item = view.Item(index)?;
            let position = view.GetItemPosition(item);
            CoTaskMemFree(Some(item as *const c_void));
            let p = position?;
            let (left, top) = (origin.x + p.x, origin.y + p.y);
            result.push(RECT { left, top, right: left + size, bottom: top + size });
        }
        Ok(result)
    }
}
