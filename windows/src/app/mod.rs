mod characters;
mod desktop;
mod form;
mod gpu;
mod overlay;
mod panel;
mod scene;
mod settings;
mod tray;
mod update;
mod wallpaper;

use snow_core::model::Model;
use std::{
    io::Write,
    path::PathBuf,
    sync::{Arc, Mutex},
};
use windows::{
    core::{w, HSTRING},
    Win32::{
        Foundation::{GetLastError, ERROR_ALREADY_EXISTS, HWND, LPARAM, WPARAM},
        System::{
            Ole::OleInitialize,
            Threading::CreateMutexW,
        },
        UI::WindowsAndMessaging::{FindWindowW, PostMessageW, WM_APP},
    },
};

/// What the side panel or a second start of the app asks the main thread to do.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Command {
    Characters = 1,
    Settings = 2,
}

pub const WM_COMMAND_SENT: u32 = WM_APP + 1;

pub fn send(window: isize, command: Command) {
    unsafe {
        let _ = PostMessageW(Some(HWND(window as _)), WM_COMMAND_SENT, WPARAM(command as usize), LPARAM(0));
    }
}

pub fn folder() -> PathBuf {
    std::env::var_os("APPDATA").map(PathBuf::from).unwrap_or_else(std::env::temp_dir).join("Snow World")
}

/// A short local log, started afresh each time, for finding out what went wrong.
pub fn log(line: &str) {
    let path = folder().join("log.txt");
    if std::fs::metadata(&path).is_ok_and(|m| m.len() > 200_000) {
        return;
    }
    if let Ok(mut file) = std::fs::OpenOptions::new().create(true).append(true).open(path) {
        let _ = writeln!(file, "{line}");
    }
}

pub fn run() {
    let _ = std::fs::create_dir_all(folder());
    let _ = std::fs::write(folder().join("log.txt"), concat!("Snow World ", env!("CARGO_PKG_VERSION"), "\n"));
    std::panic::set_hook(Box::new(|info| log(&info.to_string())));
    let has = |flag: &str| std::env::args().any(|a| a == flag);
    let is_updated = has("--updated");
    unsafe {
        let mut only = CreateMutexW(None, false, w!("SnowWorld.OnlyOne"));
        // Started by an update: the copy it replaces is still quitting.
        let mut tries = 0;
        while is_updated && only.is_ok() && GetLastError() == ERROR_ALREADY_EXISTS && tries < 100 {
            if let Ok(handle) = only {
                let _ = windows::Win32::Foundation::CloseHandle(handle);
            }
            std::thread::sleep(std::time::Duration::from_millis(100));
            only = CreateMutexW(None, false, w!("SnowWorld.OnlyOne"));
            tries += 1;
        }
        if only.is_ok() && GetLastError() == ERROR_ALREADY_EXISTS {
            // Already running: show that instead of snowing twice.
            if let Ok(window) = FindWindowW(&HSTRING::from(tray::CLASS), None) {
                send(window.0 as isize, Command::Settings);
            }
            return;
        }
        let _ = OleInitialize(None);
    }
    let model = Arc::new(Mutex::new(Model::load(folder())));
    let is_demo = has("--demo");
    let owner = match tray::create(model.clone()) {
        Ok(window) => window,
        Err(error) => return log(&format!("could not start: {error}")),
    };
    let shared = model.clone();
    let handle = owner.0 as isize;
    std::thread::spawn(move || {
        overlay::run(shared, handle, is_demo);
    });
    if is_updated {
        log("started by an update");
        tray::notify(owner, "Snow World", &format!("{} 버전으로 업데이트했어요 ❄️", env!("CARGO_PKG_VERSION")));
    }
    update::start(handle);
    if has("--show-windows") {
        send(handle, Command::Characters);
        send(handle, Command::Settings);
    }
    tray::run();
}
