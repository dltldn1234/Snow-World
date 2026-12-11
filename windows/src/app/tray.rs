//! The snowflake next to the clock, its menu, and the main message loop.

use super::{characters, form, settings, Command, WM_COMMAND_SENT};
use snow_core::model::Model;
use std::{
    cell::RefCell,
    sync::{Arc, Mutex},
};
use windows::{
    core::{w, Result, PCWSTR},
    Win32::{
        Foundation::{HWND, LPARAM, LRESULT, POINT, WPARAM},
        System::LibraryLoader::GetModuleHandleW,
        UI::{
            Shell::{
                Shell_NotifyIconW, NIF_ICON, NIF_INFO, NIF_MESSAGE, NIF_TIP, NIIF_INFO, NIM_ADD, NIM_DELETE, NIM_MODIFY,
                NOTIFYICONDATAW,
            },
            WindowsAndMessaging::*,
        },
    },
};

pub const CLASS: &str = "SnowWorldTray";
const CLICKED: u32 = WM_APP + 3;

const OPEN_CHARACTERS: usize = 1;
const OPEN_SETTINGS: usize = 2;
const TOGGLE_SNOW: usize = 3;
const TOGGLE_PANEL: usize = 4;
const QUIT: usize = 5;

thread_local! {
    static MODEL: RefCell<Option<Arc<Mutex<Model>>>> = const { RefCell::new(None) };
    static TASKBAR_CREATED: RefCell<u32> = const { RefCell::new(0) };
}

pub fn create(model: Arc<Mutex<Model>>) -> Result<HWND> {
    MODEL.set(Some(model));
    unsafe {
        // Explorer announces this when it restarts and has forgotten every icon.
        TASKBAR_CREATED.set(RegisterWindowMessageW(w!("TaskbarCreated")));
        let module = GetModuleHandleW(None)?;
        let class = windows::core::HSTRING::from(CLASS);
        RegisterClassW(&WNDCLASSW {
            lpfnWndProc: Some(procedure),
            hInstance: module.into(),
            lpszClassName: PCWSTR(class.as_ptr()),
            ..Default::default()
        });
        let style = WS_EX_TOOLWINDOW;
        let window =
            CreateWindowExW(style, &class, w!("Snow World"), WS_POPUP, 0, 0, 0, 0, None, None, Some(module.into()), None)?;
        add_icon(window);
        Ok(window)
    }
}

fn icon(window: HWND) -> NOTIFYICONDATAW {
    let mut data = NOTIFYICONDATAW {
        cbSize: size_of::<NOTIFYICONDATAW>() as u32,
        hWnd: window,
        uID: 1,
        uFlags: NIF_ICON | NIF_MESSAGE | NIF_TIP,
        uCallbackMessage: CLICKED,
        hIcon: form::app_icon(),
        ..Default::default()
    };
    for (to, from) in data.szTip.iter_mut().zip("Snow World".encode_utf16()) {
        *to = from;
    }
    data
}

fn add_icon(window: HWND) {
    unsafe {
        let _ = Shell_NotifyIconW(NIM_ADD, &icon(window));
    }
}

/// A short message from the icon, which Windows also keeps in its notifications.
pub fn notify(window: HWND, title: &str, text: &str) {
    let mut data = icon(window);
    data.uFlags |= NIF_INFO;
    data.dwInfoFlags = NIIF_INFO;
    for (to, from) in data.szInfoTitle.iter_mut().take(63).zip(title.encode_utf16()) {
        *to = from;
    }
    for (to, from) in data.szInfo.iter_mut().take(255).zip(text.encode_utf16()) {
        *to = from;
    }
    unsafe {
        let _ = Shell_NotifyIconW(NIM_MODIFY, &data);
    }
}

pub fn run() {
    let mut message = MSG::default();
    unsafe {
        while GetMessageW(&mut message, None, 0, 0).as_bool() {
            // Tab, Space and Escape work in the app's windows.
            let is_handled = [characters::window(), settings::window()]
                .into_iter()
                .flatten()
                .any(|window| IsDialogMessageW(window, &message).as_bool());
            if !is_handled {
                let _ = TranslateMessage(&message);
                DispatchMessageW(&message);
            }
        }
    }
}

fn model() -> Option<Arc<Mutex<Model>>> {
    MODEL.with_borrow(|m| m.clone())
}

fn open_menu(window: HWND) {
    let Some(current) = model().and_then(|m| m.lock().ok().map(|m| m.settings.clone())) else { return };
    let check = |is_on: bool| if is_on { MF_STRING | MF_CHECKED } else { MF_STRING };
    let choice = unsafe {
        let Ok(menu) = CreatePopupMenu() else { return };
        let _ = AppendMenuW(menu, MF_STRING, OPEN_CHARACTERS, w!("내 캐릭터…"));
        let _ = AppendMenuW(menu, MF_STRING, OPEN_SETTINGS, w!("눈 설정…"));
        let _ = AppendMenuW(menu, MF_SEPARATOR, 0, PCWSTR::null());
        let _ = AppendMenuW(menu, check(current.desktop_overlay_enabled), TOGGLE_SNOW, w!("바탕화면 위에 눈 표시"));
        let _ = AppendMenuW(menu, check(current.side_panel_enabled), TOGGLE_PANEL, w!("사이드 패널 표시"));
        let _ = AppendMenuW(menu, MF_SEPARATOR, 0, PCWSTR::null());
        let _ = AppendMenuW(menu, MF_STRING, QUIT, w!("Snow World 종료"));
        let mut at = POINT::default();
        let _ = GetCursorPos(&mut at);
        // Otherwise the menu stays open when the user clicks elsewhere.
        let _ = SetForegroundWindow(window);
        let choice = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON, at.x, at.y, None, window, None);
        let _ = DestroyMenu(menu);
        choice.0 as usize
    };
    match choice {
        OPEN_CHARACTERS => open(Command::Characters),
        OPEN_SETTINGS => open(Command::Settings),
        TOGGLE_SNOW | TOGGLE_PANEL => {
            if let Some(Ok(mut model)) = model().as_ref().map(|m| m.lock()) {
                let _ = model.change_settings(|s| match choice {
                    TOGGLE_SNOW => s.desktop_overlay_enabled = !s.desktop_overlay_enabled,
                    _ => s.side_panel_enabled = !s.side_panel_enabled,
                });
            }
            settings::refresh();
        }
        QUIT => unsafe {
            let _ = DestroyWindow(window);
        },
        _ => {}
    }
}

fn open(command: Command) {
    let Some(model) = model() else { return };
    match command {
        Command::Characters => characters::show(model),
        Command::Settings => settings::show(model),
    }
}

unsafe extern "system" fn procedure(window: HWND, message: u32, w: WPARAM, l: LPARAM) -> LRESULT {
    match message {
        CLICKED if matches!(l.0 as u32, WM_LBUTTONUP | WM_RBUTTONUP) => open_menu(window),
        WM_COMMAND_SENT if w.0 == Command::Characters as usize => open(Command::Characters),
        WM_COMMAND_SENT => open(Command::Settings),
        WM_DESTROY => {
            let _ = Shell_NotifyIconW(NIM_DELETE, &icon(window));
            PostQuitMessage(0);
        }
        _ if message != 0 && message == TASKBAR_CREATED.with_borrow(|m| *m) => add_icon(window),
        _ => return DefWindowProcW(window, message, w, l),
    }
    LRESULT(0)
}
