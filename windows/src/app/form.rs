//! Small native windows made of standard controls, laid out in points and kept sharp on every display.

use windows::{
    core::{w, Result, HSTRING, PCWSTR},
    Win32::{
        Foundation::{HWND, LPARAM, RECT, WPARAM},
        Graphics::Gdi::{CreateFontW, DeleteObject, GetSysColorBrush, COLOR_WINDOW, HFONT},
        System::LibraryLoader::GetModuleHandleW,
        UI::{
            Controls::{
                EM_SETLIMITTEXT, InitCommonControlsEx, ICC_BAR_CLASSES, ICC_STANDARD_CLASSES, INITCOMMONCONTROLSEX, TBM_SETPOS,
                TBM_SETRANGE,
            },
            HiDpi::{AdjustWindowRectExForDpi, GetDpiForSystem, GetDpiForWindow},
            WindowsAndMessaging::*,
        },
    },
};

/// Missing from the bindings.
const TBM_GETPOS: u32 = WM_USER;

/// Left, top, width and height in points.
pub type Place = (i32, i32, i32, i32);

pub struct Form {
    pub window: HWND,
    controls: Vec<(HWND, Place)>,
    font: HFONT,
}

const STYLE: WINDOW_STYLE = WINDOW_STYLE(WS_OVERLAPPED.0 | WS_CAPTION.0 | WS_SYSMENU.0 | WS_MINIMIZEBOX.0);

pub fn register(class: PCWSTR, procedure: WNDPROC) {
    unsafe {
        let parts = INITCOMMONCONTROLSEX {
            dwSize: size_of::<INITCOMMONCONTROLSEX>() as u32,
            dwICC: ICC_BAR_CLASSES | ICC_STANDARD_CLASSES,
        };
        let _ = InitCommonControlsEx(&parts);
        let module = GetModuleHandleW(None).unwrap_or_default();
        RegisterClassW(&WNDCLASSW {
            lpfnWndProc: procedure,
            hInstance: module.into(),
            hCursor: LoadCursorW(None, IDC_ARROW).unwrap_or_default(),
            hIcon: app_icon(),
            hbrBackground: GetSysColorBrush(COLOR_WINDOW),
            lpszClassName: class,
            ..Default::default()
        });
    }
}

pub fn app_icon() -> HICON {
    unsafe {
        let module = GetModuleHandleW(None).unwrap_or_default();
        LoadIconW(Some(module.into()), PCWSTR(1 as _)).or_else(|_| LoadIconW(None, IDI_APPLICATION)).unwrap_or_default()
    }
}

/// Opens a window in the middle of the main screen. Its size is that of the contents, in points.
pub fn open(class: PCWSTR, title: &str, size: (i32, i32)) -> Result<HWND> {
    unsafe {
        let dpi = GetDpiForSystem();
        let (width, height) = outer(size, dpi);
        let x = (GetSystemMetrics(SM_CXSCREEN) - width) / 2;
        let y = (GetSystemMetrics(SM_CYSCREEN) - height) / 2;
        let module = GetModuleHandleW(None)?.into();
        CreateWindowExW(
            WINDOW_EX_STYLE(0),
            class,
            &HSTRING::from(title),
            STYLE,
            x,
            y,
            width,
            height,
            None,
            None,
            Some(module),
            None,
        )
    }
}

fn outer(size: (i32, i32), dpi: u32) -> (i32, i32) {
    let scaled = |v: i32| v * dpi as i32 / 96;
    let mut frame = RECT { right: scaled(size.0), bottom: scaled(size.1), ..Default::default() };
    unsafe {
        let _ = AdjustWindowRectExForDpi(&mut frame, STYLE, false, WINDOW_EX_STYLE(0), dpi);
    }
    (frame.right - frame.left, frame.bottom - frame.top)
}

pub fn show(window: HWND) {
    unsafe {
        let _ = ShowWindow(window, if IsIconic(window).as_bool() { SW_RESTORE } else { SW_SHOW });
        let _ = SetForegroundWindow(window);
    }
}

impl Form {
    pub fn new(window: HWND) -> Self {
        Form { window, controls: vec![], font: HFONT::default() }
    }

    fn add(&mut self, class: PCWSTR, text: &str, style: u32, id: u16, place: Place) -> HWND {
        unsafe {
            let module = GetModuleHandleW(None).unwrap_or_default();
            let control = CreateWindowExW(
                WINDOW_EX_STYLE(0),
                class,
                &HSTRING::from(text),
                WS_CHILD | WS_VISIBLE | WINDOW_STYLE(style),
                0,
                0,
                0,
                0,
                Some(self.window),
                Some(HMENU(id as usize as _)),
                Some(module.into()),
                None,
            )
            .unwrap_or_default();
            self.controls.push((control, place));
            control
        }
    }

    pub fn label(&mut self, id: u16, text: &str, place: Place) -> HWND {
        self.add(w!("STATIC"), text, 0, id, place)
    }

    pub fn check(&mut self, id: u16, text: &str, place: Place) -> HWND {
        self.add(w!("BUTTON"), text, WS_TABSTOP.0 | BS_AUTOCHECKBOX as u32, id, place)
    }

    pub fn button(&mut self, id: u16, text: &str, place: Place) -> HWND {
        self.add(w!("BUTTON"), text, WS_TABSTOP.0, id, place)
    }

    pub fn slider(&mut self, id: u16, range: (i32, i32), place: Place) -> HWND {
        const NO_TICKS: u32 = 0x10;
        let slider = self.add(w!("msctls_trackbar32"), "", WS_TABSTOP.0 | NO_TICKS, id, place);
        let packed = LPARAM(((range.1 << 16) | range.0) as isize);
        unsafe { SendMessageW(slider, TBM_SETRANGE, Some(WPARAM(1)), Some(packed)) };
        slider
    }

    pub fn field(&mut self, id: u16, limit: usize, place: Place) -> HWND {
        let field = self.add(w!("EDIT"), "", WS_TABSTOP.0 | WS_BORDER.0 | ES_AUTOHSCROLL as u32, id, place);
        unsafe { SendMessageW(field, EM_SETLIMITTEXT, Some(WPARAM(limit)), None) };
        field
    }

    /// Several lines of text, where Return starts a new one.
    pub fn editor(&mut self, id: u16, place: Place) -> HWND {
        let style = (ES_MULTILINE | ES_AUTOVSCROLL | ES_WANTRETURN) as u32;
        self.add(w!("EDIT"), "", WS_TABSTOP.0 | WS_BORDER.0 | WS_VSCROLL.0 | style, id, place)
    }

    /// The height includes the opened list.
    pub fn choice(&mut self, id: u16, options: &[&str], place: Place) -> HWND {
        let style = WS_TABSTOP.0 | WS_VSCROLL.0 | CBS_DROPDOWNLIST as u32;
        let control = self.add(w!("COMBOBOX"), "", style, id, place);
        for option in options {
            let text = HSTRING::from(*option);
            unsafe { SendMessageW(control, CB_ADDSTRING, None, Some(LPARAM(text.as_ptr() as isize))) };
        }
        control
    }

    /// A list whose rows the window draws itself.
    pub fn list(&mut self, id: u16, place: Place) -> HWND {
        let style = LBS_NOTIFY | LBS_OWNERDRAWFIXED | LBS_NOINTEGRALHEIGHT;
        self.add(w!("LISTBOX"), "", WS_TABSTOP.0 | WS_VSCROLL.0 | WS_BORDER.0 | style as u32, id, place)
    }

    pub fn scale(&self) -> f64 {
        unsafe { GetDpiForWindow(self.window) as f64 / 96.0 }
    }

    /// Places everything for the display the window is on.
    pub fn layout(&mut self) {
        let scale = self.scale();
        let pixels = |v: i32| (v as f64 * scale).round() as i32;
        unsafe {
            let old = self.font;
            self.font = CreateFontW(
                -pixels(13),
                0,
                0,
                0,
                400,
                0,
                0,
                0,
                Default::default(),
                Default::default(),
                Default::default(),
                Default::default(),
                0,
                w!("Malgun Gothic"),
            );
            for (control, (x, y, width, height)) in &self.controls {
                let _ = MoveWindow(*control, pixels(*x), pixels(*y), pixels(*width), pixels(*height), true);
                SendMessageW(*control, WM_SETFONT, Some(WPARAM(self.font.0 as usize)), Some(LPARAM(1)));
            }
            if !old.is_invalid() {
                let _ = DeleteObject(old.into());
            }
        }
    }

    /// Moved to a display with another scale.
    pub fn rescale(&mut self, suggested: LPARAM) {
        unsafe {
            let r = &*(suggested.0 as *const RECT);
            let (width, height) = (r.right - r.left, r.bottom - r.top);
            let _ = SetWindowPos(self.window, None, r.left, r.top, width, height, SWP_NOZORDER | SWP_NOACTIVATE);
        }
        self.layout();
    }
}

impl Drop for Form {
    fn drop(&mut self) {
        unsafe {
            let _ = DeleteObject(self.font.into());
        }
    }
}

fn item(window: HWND, id: u16) -> HWND {
    unsafe { GetDlgItem(Some(window), id as i32).unwrap_or_default() }
}

pub fn is_checked(window: HWND, id: u16) -> bool {
    unsafe { SendMessageW(item(window, id), BM_GETCHECK, None, None).0 == 1 }
}

pub fn set_checked(window: HWND, id: u16, is_checked: bool) {
    unsafe { SendMessageW(item(window, id), BM_SETCHECK, Some(WPARAM(is_checked as usize)), None) };
}

pub fn slider_value(window: HWND, id: u16) -> i32 {
    unsafe { SendMessageW(item(window, id), TBM_GETPOS, None, None).0 as i32 }
}

pub fn set_slider(window: HWND, id: u16, value: i32) {
    unsafe { SendMessageW(item(window, id), TBM_SETPOS, Some(WPARAM(1)), Some(LPARAM(value as isize))) };
}

pub fn set_text(window: HWND, id: u16, text: &str) {
    unsafe {
        let _ = SetWindowTextW(item(window, id), &HSTRING::from(text));
    }
}

pub fn set_enabled(window: HWND, id: u16, is_enabled: bool) {
    unsafe {
        let _ = windows::Win32::UI::Input::KeyboardAndMouse::EnableWindow(item(window, id), is_enabled);
    }
}

pub fn text(window: HWND, id: u16) -> String {
    unsafe {
        let control = item(window, id);
        let mut text = vec![0; GetWindowTextLengthW(control) as usize + 1];
        let length = GetWindowTextW(control, &mut text) as usize;
        String::from_utf16_lossy(&text[..length])
    }
}

pub fn chosen(window: HWND, id: u16) -> usize {
    unsafe { SendMessageW(item(window, id), CB_GETCURSEL, None, None).0.max(0) as usize }
}

pub fn choose(window: HWND, id: u16, option: usize) {
    unsafe { SendMessageW(item(window, id), CB_SETCURSEL, Some(WPARAM(option)), None) };
}

pub fn set_visible(window: HWND, id: u16, is_visible: bool) {
    unsafe {
        let _ = ShowWindow(item(window, id), if is_visible { SW_SHOW } else { SW_HIDE });
    }
}
