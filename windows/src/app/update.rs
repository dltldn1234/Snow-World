//! Keeps the app up to date: once soon after it starts and then daily, it looks for a newer release,
//! puts the new SnowWorld.exe in place of this one and starts it.

use super::{folder, log};
use snow_core::update::{is_newer, Release, FEED};
use std::{
    fs,
    path::{Path, PathBuf},
    process::Command,
    time::Duration,
};
use windows::{
    core::HSTRING,
    Win32::{
        Foundation::{HWND, LPARAM, WPARAM},
        System::Com::{CoInitializeEx, Urlmon::URLDownloadToFileW, COINIT_MULTITHREADED},
        UI::WindowsAndMessaging::{PostMessageW, WM_CLOSE},
    },
};

const VERSION: &str = env!("CARGO_PKG_VERSION");
/// The name the copy being replaced gets until it has quit and can be deleted.
const OLD: &str = "SnowWorld-old.exe";

/// Starts looking in the background. `owner` is the window that quits the app.
pub fn start(owner: isize) {
    std::thread::spawn(move || {
        unsafe {
            let _ = CoInitializeEx(None, COINIT_MULTITHREADED);
        }
        // What an update left behind, once the copy it replaced has quit.
        if let Ok(exe) = std::env::current_exe() {
            let _ = fs::remove_file(exe.with_file_name(OLD));
        }
        let delay = std::env::var("SNOW_WORLD_UPDATE_DELAY").ok().and_then(|d| d.parse().ok()).unwrap_or(20);
        std::thread::sleep(Duration::from_secs(delay));
        loop {
            match check() {
                Ok(Some(tag)) => {
                    log(&format!("updated to {tag}, starting it"));
                    unsafe {
                        let _ = PostMessageW(Some(HWND(owner as _)), WM_CLOSE, WPARAM(0), LPARAM(0));
                    }
                    return;
                }
                Ok(None) => {}
                Err(error) => log(&format!("update check failed: {error}")),
            }
            std::thread::sleep(Duration::from_secs(24 * 60 * 60));
        }
    });
}

fn place() -> PathBuf {
    folder().join("update")
}

fn download(url: &str, to: &Path) -> Result<Vec<u8>, String> {
    let _ = fs::remove_file(to);
    unsafe { URLDownloadToFileW(None, &HSTRING::from(url), &HSTRING::from(to.as_os_str()), 0, None) }
        .map_err(|e| format!("{url}: {e}"))?;
    fs::read(to).map_err(|e| e.to_string())
}

/// Returns the tag it updated to, after starting the new copy.
fn check() -> Result<Option<String>, String> {
    fs::create_dir_all(place()).map_err(|e| e.to_string())?;
    let feed = std::env::var("SNOW_WORLD_UPDATE_FEED").unwrap_or_else(|_| {
        // Past any copy Windows keeps of an earlier answer.
        let now = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map_or(0, |d| d.as_secs());
        format!("{FEED}?at={now}")
    });
    let text = download(&feed, &place().join("latest.json"))?;
    let release = Release::parse(&String::from_utf8_lossy(&text)).ok_or("the release could not be read")?;
    if !is_newer(&release.tag_name, VERSION) {
        log(&format!("up to date: {VERSION}, latest {}", release.tag_name));
        return Ok(None);
    }
    // Tried once already: if it failed, trying again every day would not help.
    let attempted = place().join("attempted.txt");
    if fs::read_to_string(&attempted).is_ok_and(|t| t.trim() == release.tag_name) {
        log(&format!("{} was tried before; staying at {VERSION}", release.tag_name));
        return Ok(None);
    }
    let _ = fs::write(&attempted, &release.tag_name);
    let asset = release.asset("SnowWorld.exe").ok_or("the release has no SnowWorld.exe")?;
    let bytes = download(&asset.browser_download_url, &place().join("SnowWorld.exe"))?;
    if !asset.is_intact(&bytes) || !bytes.starts_with(b"MZ") {
        return Err("the download is damaged".into());
    }
    let exe = std::env::current_exe().map_err(|e| e.to_string())?;
    let old = exe.with_file_name(OLD);
    let _ = fs::remove_file(&old);
    // A running program cannot be overwritten, but it can be renamed.
    fs::rename(&exe, &old).map_err(|e| format!("cannot replace {}: {e}", exe.display()))?;
    let started = fs::write(&exe, &bytes)
        .map_err(|e| e.to_string())
        .and_then(|_| Command::new(&exe).arg("--updated").spawn().map_err(|e| e.to_string()));
    if let Err(error) = started {
        let _ = fs::remove_file(&exe);
        let _ = fs::rename(&old, &exe);
        return Err(error);
    }
    Ok(Some(release.tag_name))
}
