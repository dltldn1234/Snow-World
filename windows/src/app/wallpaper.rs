//! Puts the winter night on the desktop and brings back what was there before.

use serde::{Deserialize, Serialize};
use std::{
    error::Error,
    fs,
    path::{Path, PathBuf},
};
use windows::{
    core::{Result as WindowsResult, HSTRING, PCWSTR, PWSTR},
    Win32::{
        Foundation::RECT,
        System::Com::{CoCreateInstance, CoTaskMemFree, CLSCTX_ALL},
        UI::{
            Shell::{DesktopWallpaper, IDesktopWallpaper, DESKTOP_WALLPAPER_POSITION, DWPOS_FILL},
            WindowsAndMessaging::{
                SystemParametersInfoW, SPIF_SENDCHANGE, SPIF_UPDATEINIFILE, SPI_SETDESKWALLPAPER,
            },
        },
    },
};

const PICTURE: &[u8] =
    include_bytes!("../../../Resources/SnowWorld.xcassets/WinterNight.imageset/winter-night.jpg");

#[derive(Clone, Serialize, Deserialize)]
struct Screen {
    id: String,
    /// Empty for a plain color.
    picture: String,
    /// The app's own copy, in case the original is gone by then.
    copy: Option<PathBuf>,
}

#[derive(Default, Serialize, Deserialize)]
struct Previous {
    position: i32,
    screens: Vec<Screen>,
}

fn picture() -> PathBuf {
    super::folder().join("winter-night.jpg")
}

fn record() -> PathBuf {
    super::folder().join("wallpaper.json")
}

fn previous() -> Option<Previous> {
    serde_json::from_slice(&fs::read(record()).ok()?).ok()
}

fn is_ours(path: &str) -> bool {
    path.eq_ignore_ascii_case(&picture().to_string_lossy())
}

/// Windows keeps its own copy of the current picture there and replaces it with every change.
fn is_temporary(path: &str) -> bool {
    path.to_lowercase().contains("\\microsoft\\windows\\themes\\")
}

impl Screen {
    fn file(&self) -> Option<PathBuf> {
        let original = PathBuf::from(&self.picture);
        if original.exists() && !is_temporary(&self.picture) { Some(original) } else { self.copy.clone() }
    }
}

fn take(text: PWSTR) -> String {
    unsafe {
        let result = if text.is_null() { String::new() } else { text.to_string().unwrap_or_default() };
        CoTaskMemFree(Some(text.0.cast()));
        result
    }
}

fn desktop() -> WindowsResult<IDesktopWallpaper> {
    unsafe { CoCreateInstance(&DesktopWallpaper, None, CLSCTX_ALL) }
}

/// The displays in use and what each of them shows. Windows also remembers ones that are not connected.
fn screens(desktop: &IDesktopWallpaper) -> WindowsResult<Vec<(String, String)>> {
    unsafe {
        let mut result = vec![];
        for index in 0..desktop.GetMonitorDevicePathCount()? {
            let id = take(desktop.GetMonitorDevicePathAt(index)?);
            let name = HSTRING::from(&id);
            let area: RECT = desktop.GetMonitorRECT(&name).unwrap_or_default();
            if area.right > area.left {
                result.push((id, take(desktop.GetWallpaper(&name)?)));
            }
        }
        Ok(result)
    }
}

/// Whether the winter night is there and what it replaced is known.
pub fn can_restore() -> bool {
    let shows_ours = || desktop().and_then(|d| screens(&d)).is_ok_and(|all| all.iter().any(|(_, path)| is_ours(path)));
    previous().is_some() && shows_ours()
}

pub fn apply() -> Result<(), Box<dyn Error>> {
    let desktop = desktop()?;
    let known = previous().unwrap_or_default();
    let shown = screens(&desktop)?;
    // Applied twice, the winter night must not become the one to go back to.
    let position = if shown.iter().any(|(_, path)| is_ours(path)) && !known.screens.is_empty() {
        known.position
    } else {
        unsafe { desktop.GetPosition()?.0 }
    };
    let mut screens = vec![];
    for (index, (id, path)) in shown.into_iter().enumerate() {
        if is_ours(&path) {
            screens.extend(known.screens.iter().find(|s| s.id == id).cloned());
            continue;
        }
        let mut copy = None;
        if !path.is_empty() {
            let kind = Path::new(&path).extension().map_or("jpg".into(), |e| e.to_string_lossy().into_owned());
            let file = super::folder().join(format!("previous-wallpaper-{index}.{kind}"));
            copy = fs::copy(&path, &file).is_ok().then_some(file);
        }
        screens.push(Screen { id, picture: path, copy });
    }
    fs::write(record(), serde_json::to_vec_pretty(&Previous { position, screens })?)?;
    fs::write(picture(), PICTURE)?;
    unsafe {
        desktop.SetPosition(DWPOS_FILL)?;
        desktop.SetWallpaper(PCWSTR::null(), &HSTRING::from(picture().as_path()))?;
    }
    Ok(())
}

pub fn restore() -> Result<(), Box<dyn Error>> {
    let previous = previous().ok_or("nothing to go back to")?;
    let desktop = desktop()?;
    unsafe {
        if previous.screens.iter().all(|s| s.picture.is_empty()) {
            let none = HSTRING::new();
            let how = SPIF_UPDATEINIFILE | SPIF_SENDCHANGE;
            SystemParametersInfoW(SPI_SETDESKWALLPAPER, 0, Some(none.as_ptr() as _), how)?;
            return Ok(());
        }
        desktop.SetPosition(DESKTOP_WALLPAPER_POSITION(previous.position))?;
        let shown = screens(&desktop)?;
        let mut changes = vec![];
        // The user may have chosen something else for a display since.
        for (id, _) in shown.iter().filter(|(_, path)| is_ours(path)) {
            // A display that was not there before gets what the others had.
            let known = previous.screens.iter().find(|s| s.id == *id && !s.picture.is_empty());
            let Some(screen) = known.or_else(|| previous.screens.iter().find(|s| !s.picture.is_empty())) else { continue };
            changes.push((id, screen.file().ok_or("the old picture is gone")?));
        }
        if changes.is_empty() {
            return Err("the winter night is not on any display".into());
        }
        // One picture for all is also what new displays will get.
        if changes.len() == shown.len() && changes.iter().all(|(_, file)| *file == changes[0].1) {
            desktop.SetWallpaper(PCWSTR::null(), &HSTRING::from(changes[0].1.as_path()))?;
            return Ok(());
        }
        for (id, file) in changes {
            desktop.SetWallpaper(&HSTRING::from(id), &HSTRING::from(file.as_path()))?;
        }
    }
    Ok(())
}
