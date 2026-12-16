//! The 내 캐릭터 window, where the user adds pictures and decides how their characters look.

use super::form::{self, Form};
use image::{imageops::FilterType, Rgba, RgbaImage};
use snow_core::{
    cutout,
    share::{self, Shared},
    model::{CustomCharacter, Model},
    sim::voice::Tone,
};
use std::{
    cell::{Cell, RefCell},
    os::windows::ffi::{OsStrExt, OsStringExt},
    path::{Path, PathBuf},
    sync::{Arc, Mutex},
};
use windows::{
    core::{w, Result, PCWSTR},
    Win32::{
        Foundation::{COLORREF, HWND, LPARAM, LRESULT, WPARAM},
        Graphics::Gdi::*,
        System::Com::{CoCreateInstance, CoTaskMemFree, CLSCTX_ALL},
        UI::{
            Controls::{DRAWITEMSTRUCT, ODS_SELECTED},
            Shell::{
                Common::COMDLG_FILTERSPEC, DragAcceptFiles, DragFinish, DragQueryFileW, FileOpenDialog,
                IFileOpenDialog, IFileSaveDialog, FileSaveDialog, FOS_OVERWRITEPROMPT, SHFileOperationW, FOF_ALLOWUNDO, FOF_NOCONFIRMATION, FOF_NOERRORUI, FOF_SILENT,
                FOS_ALLOWMULTISELECT, FOS_FILEMUSTEXIST, FOS_FORCEFILESYSTEM, FO_DELETE, HDROP, SHFILEOPSTRUCTW,
                SIGDN_FILESYSPATH,
            },
            WindowsAndMessaging::*,
        },
    },
};

const CLASS: PCWSTR = w!("SnowWorldCharacters");
const SIZE: (i32, i32) = (540, 432);
const ROW: i32 = 92;

const LIST: u16 = 10;
const SHOWN: u16 = 11;
const FLIPPED: u16 = 12;
const HEIGHT: u16 = 13;
const REMOVE: u16 = 14;
const ADD: u16 = 15;
const STATUS: u16 = 16;
const HINT: u16 = 17;
const NAME: u16 = 18;
const TONE: u16 = 19;
const LINES: u16 = 20;
const NAME_LABEL: u16 = 21;
const TONE_LABEL: u16 = 22;
const HEIGHT_LABEL: u16 = 23;
const LINES_LABEL: u16 = 24;
const LINES_HINT: u16 = 25;
const EXPORT: u16 = 26;
/// Everything about the selected character.
const DETAILS: [u16; 13] = [
    NAME, TONE, SHOWN, FLIPPED, HEIGHT, LINES, REMOVE, EXPORT, NAME_LABEL, TONE_LABEL, HEIGHT_LABEL, LINES_LABEL, LINES_HINT,
];

const IMPORTED: u32 = WM_APP + 2;
const PRIVATE: &str = "이미지는 이 컴퓨터에만 저장돼요.";

struct State {
    form: Form,
    model: Arc<Mutex<Model>>,
    /// In the order of the rows.
    ids: Vec<String>,
    is_importing: bool,
}

thread_local! {
    static STATE: RefCell<Option<State>> = const { RefCell::new(None) };
    /// Text fields report changes made by the program as well.
    static IS_FILLING: Cell<bool> = const { Cell::new(false) };
}

pub fn window() -> Option<HWND> {
    STATE.with_borrow(|s| s.as_ref().map(|s| s.form.window))
}

pub fn show(model: Arc<Mutex<Model>>) {
    if window().is_none() {
        form::register(CLASS, Some(procedure));
        let Ok(window) = form::open(CLASS, "내 캐릭터", SIZE) else { return };
        let mut form = Form::new(window);
        form.list(LIST, (16, 16, 190, 352));
        form.label(
            HINT,
            "좋아하는 캐릭터를 데려오세요.\n\n이미지나 .snowcharacter 파일을 이 창으로 끌어다 놓거나 아래에서 추가하세요. 사진의 배경은 자동으로 지워요.",
            (224, 130, 300, 100),
        );
        form.label(NAME_LABEL, "이름", (224, 20, 40, 22));
        form.field(NAME, CustomCharacter::NAME_LIMIT, (268, 16, 256, 26));
        form.label(TONE_LABEL, "말투", (224, 55, 40, 22));
        form.choice(TONE, &Tone::ALL.map(Tone::title), (268, 51, 140, 200));
        form.check(SHOWN, "바탕화면에 표시", (224, 86, 300, 24));
        form.check(FLIPPED, "좌우 반전 (걷는 방향과 반대를 볼 때)", (224, 112, 300, 24));
        form.label(HEIGHT_LABEL, "크기", (224, 148, 40, 22));
        let (low, high) = CustomCharacter::HEIGHTS;
        form.slider(HEIGHT, (low as i32, high as i32), (262, 144, 262, 30));
        form.label(LINES_LABEL, "직접 쓴 대사", (224, 182, 300, 20));
        form.editor(LINES, (224, 204, 300, 92));
        let limit = CustomCharacter::LINE_LIMIT;
        let hint = format!("한 줄에 하나씩, {limit}자까지 적어요. 적으면 이 대사만 말해요.");
        form.label(LINES_HINT, &hint, (224, 300, 300, 34));
        form.button(REMOVE, "이 캐릭터 삭제", (224, 338, 120, 30));
        form.button(EXPORT, "파일로 내보내기…", (352, 338, 140, 30));
        form.label(STATUS, PRIVATE, (16, 392, 376, 34));
        form.button(ADD, "이미지 추가…", (404, 386, 120, 32));
        form.layout();
        unsafe { DragAcceptFiles(window, true) };
        STATE.set(Some(State { form, model, ids: vec![], is_importing: false }));
        fill(0);
    }
    if let Some(window) = window() {
        form::show(window);
    }
}

fn list(window: HWND) -> HWND {
    unsafe { GetDlgItem(Some(window), LIST as i32).unwrap_or_default() }
}

fn selected(window: HWND) -> Option<usize> {
    let row = unsafe { SendMessageW(list(window), LB_GETCURSEL, None, None).0 };
    usize::try_from(row).ok()
}

fn fill(select: usize) {
    let updated = STATE.with_borrow_mut(|state| {
        let state = state.as_mut()?;
        state.ids = state.model.lock().ok()?.characters.iter().map(|c| c.id.clone()).collect();
        Some((state.form.window, state.ids.len(), (ROW as f64 * state.form.scale()) as isize))
    });
    // The list asks for its rows while it changes, so nothing may be borrowed or locked here.
    let Some((window, count, height)) = updated else { return };
    let list = list(window);
    unsafe {
        SendMessageW(list, LB_RESETCONTENT, None, None);
        SendMessageW(list, LB_SETITEMHEIGHT, Some(WPARAM(0)), Some(LPARAM(height)));
        for index in 0..count {
            SendMessageW(list, LB_ADDSTRING, None, Some(LPARAM(index as isize)));
        }
        SendMessageW(list, LB_SETCURSEL, Some(WPARAM(select.min(count.saturating_sub(1)))), None);
    }
    show_selected();
}

fn show_selected() {
    let found = STATE.with_borrow(|state| {
        let state = state.as_ref()?;
        let window = state.form.window;
        let model = state.model.lock().ok()?;
        let id = selected(window).and_then(|row| state.ids.get(row));
        Some((window, id.and_then(|id| model.characters.iter().find(|c| c.id == *id)).cloned()))
    });
    let Some((window, character)) = found else { return };
    for control in DETAILS {
        form::set_visible(window, control, character.is_some());
    }
    form::set_visible(window, HINT, character.is_none());
    let Some(character) = character else { return };
    IS_FILLING.set(true);
    form::set_text(window, NAME, &character.name);
    form::choose(window, TONE, character.tone as usize);
    form::set_enabled(window, TONE, character.lines.is_empty());
    form::set_checked(window, SHOWN, character.is_shown);
    form::set_checked(window, FLIPPED, character.is_flipped);
    form::set_slider(window, HEIGHT, character.height as i32);
    form::set_text(window, LINES, &character.lines.join("\r\n"));
    IS_FILLING.set(false);
}

fn change() {
    if IS_FILLING.get() {
        return;
    }
    // The fields keep what was typed; only the saved copy is tidied.
    let saved = STATE.with_borrow(|state| {
        let state = state.as_ref()?;
        let window = state.form.window;
        let id = selected(window).and_then(|row| state.ids.get(row))?;
        let lines = CustomCharacter::lines_from(&form::text(window, LINES));
        let has_lines = !lines.is_empty();
        let result = state.model.lock().ok()?.change_character(id, |c| {
            c.name = CustomCharacter::clean_name(&form::text(window, NAME));
            c.tone = Tone::ALL[form::chosen(window, TONE).min(3)];
            c.lines = lines;
            c.is_shown = form::is_checked(window, SHOWN);
            c.is_flipped = form::is_checked(window, FLIPPED);
            c.height = form::slider_value(window, HEIGHT) as f64;
        });
        Some((window, has_lines, result))
    });
    let Some((window, has_lines, result)) = saved else { return };
    form::set_enabled(window, TONE, !has_lines);
    if let Err(error) = result {
        form::set_text(window, STATUS, &format!("캐릭터를 저장하지 못했어요: {error}"));
    }
    unsafe {
        let _ = InvalidateRect(Some(list(window)), None, true);
    }
}

/// Puts the app's copy in the Recycle Bin. The picture it was made from is not touched.
fn remove() {
    let removed = STATE.with_borrow(|state| {
        let state = state.as_ref()?;
        let row = selected(state.form.window)?;
        let file = state.model.lock().ok()?.remove(state.ids.get(row)?);
        Some((row, file))
    });
    let Some((row, file)) = removed else { return };
    match file {
        Ok(file) => {
            recycle(&file);
            let large = file.with_file_name(format!("{}-large.png", file.file_stem().unwrap_or_default().to_string_lossy()));
            if large.exists() {
                recycle(&large);
            }
        }
        Err(error) => super::log(&format!("character not removed: {error}")),
    }
    fill(row);
}

fn recycle(file: &Path) {
    // The list of files ends with an empty name.
    let names: Vec<u16> = file.as_os_str().encode_wide().chain([0, 0]).collect();
    let mut operation = SHFILEOPSTRUCTW {
        wFunc: FO_DELETE,
        pFrom: PCWSTR(names.as_ptr()),
        fFlags: (FOF_ALLOWUNDO | FOF_NOCONFIRMATION | FOF_NOERRORUI | FOF_SILENT).0 as u16,
        ..Default::default()
    };
    unsafe { SHFileOperationW(&mut operation) };
}

fn choose(window: HWND) -> Result<Vec<PathBuf>> {
    unsafe {
        let dialog: IFileOpenDialog = CoCreateInstance(&FileOpenDialog, None, CLSCTX_ALL)?;
        dialog.SetOptions(FOS_ALLOWMULTISELECT | FOS_FILEMUSTEXIST | FOS_FORCEFILESYSTEM)?;
        let kinds = [COMDLG_FILTERSPEC {
            pszName: w!("이미지, 캐릭터 파일"),
            pszSpec: w!("*.png;*.jpg;*.jpeg;*.webp;*.gif;*.bmp;*.snowcharacter"),
        }];
        dialog.SetFileTypes(&kinds)?;
        dialog.Show(Some(window))?;
        let items = dialog.GetResults()?;
        let mut files = vec![];
        for index in 0..items.GetCount()? {
            let name = items.GetItemAt(index)?.GetDisplayName(SIGDN_FILESYSPATH)?;
            files.push(PathBuf::from(std::ffi::OsString::from_wide(name.as_wide())));
            CoTaskMemFree(Some(name.0.cast()));
        }
        Ok(files)
    }
}

/// Saves the selected character as one file to give away.
fn export(window: HWND) {
    let found = STATE.with_borrow(|state| {
        let state = state.as_ref()?;
        let id = state.ids.get(selected(window)?)?;
        let model = state.model.lock().ok()?;
        let character = model.characters.iter().find(|c| c.id == *id)?.clone();
        let shared = Shared::new(&character, &model.picture_bytes(id)?);
        Some((character.name, shared))
    });
    let Some((name, shared)) = found else { return };
    let status = match save_where(window, &name) {
        Ok(Some(path)) => match shared.write(&path) {
            Ok(()) => PRIVATE.to_string(),
            Err(error) => format!("캐릭터를 내보내지 못했어요: {error}"),
        },
        Ok(None) => PRIVATE.to_string(),
        Err(error) => format!("캐릭터를 내보내지 못했어요: {error}"),
    };
    form::set_text(window, STATUS, &status);
}

fn save_where(window: HWND, name: &str) -> Result<Option<PathBuf>> {
    unsafe {
        let dialog: IFileSaveDialog = CoCreateInstance(&FileSaveDialog, None, CLSCTX_ALL)?;
        dialog.SetOptions(FOS_OVERWRITEPROMPT | FOS_FORCEFILESYSTEM)?;
        let kinds = [COMDLG_FILTERSPEC { pszName: w!("Snow World 캐릭터"), pszSpec: w!("*.snowcharacter") }];
        dialog.SetFileTypes(&kinds)?;
        dialog.SetDefaultExtension(w!("snowcharacter"))?;
        let name = if name.is_empty() { "캐릭터" } else { name };
        let name: Vec<u16> = name.encode_utf16().chain([0]).collect();
        dialog.SetFileName(PCWSTR(name.as_ptr()))?;
        // Cancelling is not a failure.
        if dialog.Show(Some(window)).is_err() {
            return Ok(None);
        }
        let item = dialog.GetResult()?.GetDisplayName(SIGDN_FILESYSPATH)?;
        let path = PathBuf::from(std::ffi::OsString::from_wide(item.as_wide()));
        CoTaskMemFree(Some(item.0.cast()));
        Ok(Some(path))
    }
}

fn dropped(drop: HDROP) -> Vec<PathBuf> {
    unsafe {
        let files = (0..DragQueryFileW(drop, u32::MAX, None))
            .map(|index| {
                let mut name = vec![0; DragQueryFileW(drop, index, None) as usize + 1];
                let length = DragQueryFileW(drop, index, Some(&mut name)) as usize;
                PathBuf::from(std::ffi::OsString::from_wide(&name[..length]))
            })
            .collect();
        DragFinish(drop);
        files
    }
}

/// Cuts pictures out in the background and reports the ones that could not be read.
fn import(files: Vec<PathBuf>) {
    STATE.with_borrow_mut(|state| {
        let Some(state) = state.as_mut().filter(|s| !s.is_importing && !files.is_empty()) else { return };
        state.is_importing = true;
        let window = state.form.window;
        form::set_enabled(window, ADD, false);
        form::set_text(window, STATUS, "이미지를 다듬는 중이에요…");
        let (model, handle) = (state.model.clone(), window.0 as isize);
        std::thread::spawn(move || {
            let mut failed = vec![];
            for file in files {
                let is_shared = file.extension().is_some_and(|e| e.eq_ignore_ascii_case(share::EXTENSION));
                // A shared character brings its name, tone and lines along with its picture.
                let (shared, picture) = if is_shared {
                    match Shared::read(&file) {
                        Some((shared, png)) => (Some(shared), cutout::load_bytes(&png, cutout::LARGE_PIXELS)),
                        None => (None, None),
                    }
                } else {
                    (None, cutout::load(&file, cutout::LARGE_PIXELS))
                };
                let sharp = std::panic::catch_unwind(|| picture.and_then(cutout::cutout)).ok().flatten();
                let is_added = sharp.is_some_and(|sharp| {
                    let picture = cutout::shrunk(&sharp, cutout::MAX_PIXELS);
                    let Ok(mut model) = model.lock() else { return false };
                    let Ok(id) = model.add(picture, Some(&sharp)) else { return false };
                    if let Some(shared) = shared {
                        let _ = model.change_character(&id, |c| shared.apply(c));
                    }
                    true
                });
                if !is_added {
                    failed.push(file.file_name().unwrap_or_default().to_string_lossy().into_owned());
                }
            }
            let text = if failed.is_empty() { None } else { Some(format!("불러오지 못한 파일: {}", failed.join(", "))) };
            let report = Box::into_raw(Box::new(text));
            unsafe {
                if PostMessageW(Some(HWND(handle as _)), IMPORTED, WPARAM(0), LPARAM(report as isize)).is_err() {
                    drop(Box::from_raw(report));
                }
            }
        });
    });
}

/// A character on the night sky it will walk under.
fn thumbnail(picture: &RgbaImage, is_flipped: bool, is_shown: bool, width: u32, height: u32, selected: bool) -> Vec<u8> {
    let back = if selected { Rgba([24, 95, 165, 255]) } else { Rgba([33, 61, 102, 255]) };
    let mut result = RgbaImage::from_pixel(width, height, back);
    let room = (width.min(height) as f64 * 0.84).max(1.0);
    let scale = room / picture.width().max(picture.height()) as f64;
    let size = |v: u32| ((v as f64 * scale) as u32).max(1);
    let mut small = image::imageops::resize(picture, size(picture.width()), size(picture.height()), FilterType::CatmullRom);
    if is_flipped {
        image::imageops::flip_horizontal_in_place(&mut small);
    }
    if !is_shown {
        small.pixels_mut().for_each(|p| p[3] = (p[3] as f32 * 0.4) as u8);
    }
    let (x, y) = ((width.saturating_sub(small.width())) / 2, (height.saturating_sub(small.height())) / 2);
    image::imageops::overlay(&mut result, &small, x as i64, y as i64);
    result.pixels().flat_map(|p| [p[2], p[1], p[0], 255]).collect()
}

fn draw_row(item: &DRAWITEMSTRUCT) {
    STATE.with(|state| unsafe {
        FillRect(item.hDC, &item.rcItem, GetSysColorBrush(COLOR_WINDOW));
        // Can be asked for in the middle of a change of scale; the rows are drawn again after that.
        let Ok(state) = state.try_borrow() else { return };
        let Some(state) = state.as_ref() else { return };
        let Some(id) = state.ids.get(item.itemID as usize) else { return };
        let Ok(model) = state.model.lock() else { return };
        let Some(character) = model.characters.iter().find(|c| c.id == *id) else { return };
        let Some(picture) = model.images.get(id) else { return };
        let gap = (4.0 * state.form.scale()) as i32;
        let r = item.rcItem;
        let (width, height) = (r.right - r.left - gap * 2, r.bottom - r.top - gap * 2);
        if width <= 0 || height <= 0 {
            return;
        }
        let is_selected = item.itemState.0 & ODS_SELECTED.0 != 0;
        let (is_flipped, is_shown) = (character.is_flipped, character.is_shown);
        let pixels = thumbnail(picture, is_flipped, is_shown, width as u32, height as u32, is_selected);
        let info = BITMAPINFO {
            bmiHeader: BITMAPINFOHEADER {
                biSize: size_of::<BITMAPINFOHEADER>() as u32,
                biWidth: width,
                // Top row first.
                biHeight: -height,
                biPlanes: 1,
                biBitCount: 32,
                ..Default::default()
            },
            ..Default::default()
        };
        let (x, y) = (r.left + gap, r.top + gap);
        SetDIBitsToDevice(
            item.hDC,
            x,
            y,
            width as u32,
            height as u32,
            0,
            0,
            0,
            height as u32,
            pixels.as_ptr().cast(),
            &info,
            DIB_RGB_COLORS,
        );
    });
}

unsafe extern "system" fn procedure(window: HWND, message: u32, w: WPARAM, l: LPARAM) -> LRESULT {
    let (id, event) = ((w.0 & 0xFFFF) as u16, (w.0 >> 16) as u32);
    match message {
        // Escape arrives as the standard cancel button.
        WM_COMMAND if id == IDCANCEL.0 as u16 => {
            let _ = DestroyWindow(window);
        }
        WM_COMMAND => match id {
            LIST if event == LBN_SELCHANGE => show_selected(),
            SHOWN | FLIPPED => change(),
            NAME | LINES if event == EN_CHANGE => change(),
            TONE if event == CBN_SELCHANGE => change(),
            REMOVE => remove(),
            EXPORT => export(window),
            ADD => import(choose(window).unwrap_or_default()),
            _ => {}
        },
        WM_HSCROLL => change(),
        WM_DROPFILES => import(dropped(HDROP(w.0 as _))),
        IMPORTED => {
            let problem = *Box::from_raw(l.0 as *mut Option<String>);
            STATE.with_borrow_mut(|s| {
                if let Some(state) = s {
                    state.is_importing = false;
                }
            });
            form::set_enabled(window, ADD, true);
            form::set_text(window, STATUS, problem.as_deref().unwrap_or(PRIVATE));
            fill(usize::MAX);
        }
        WM_DRAWITEM => {
            draw_row(&*(l.0 as *const DRAWITEMSTRUCT));
            return LRESULT(1);
        }
        WM_CTLCOLORSTATIC => {
            SetBkColor(HDC(w.0 as _), COLORREF(GetSysColor(COLOR_WINDOW)));
            return LRESULT(GetSysColorBrush(COLOR_WINDOW).0 as isize);
        }
        WM_DPICHANGED => {
            STATE.with_borrow_mut(|s| {
                if let Some(state) = s {
                    state.form.rescale(l);
                }
            });
            fill(selected(window).unwrap_or(0));
        }
        WM_DESTROY => {
            drop(STATE.take());
        }
        _ => return DefWindowProcW(window, message, w, l),
    }
    LRESULT(0)
}
