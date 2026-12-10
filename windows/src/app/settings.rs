//! The 눈 설정 window, and starting with Windows.

use super::{
    form::{self, Form},
    wallpaper,
};
use snow_core::model::{Model, Settings};
use std::{
    cell::RefCell,
    sync::{Arc, Mutex},
};
use windows::{
    core::{w, HSTRING, PCWSTR},
    Win32::{
        Foundation::{HWND, LPARAM, LRESULT, WPARAM},
        Graphics::Gdi::{GetSysColorBrush, COLOR_WINDOW},
        System::Registry::{
            RegDeleteKeyValueW, RegGetValueW, RegSetKeyValueW, HKEY_CURRENT_USER, REG_SZ, RRF_RT_REG_SZ,
        },
        UI::WindowsAndMessaging::*,
    },
};

const CLASS: PCWSTR = w!("SnowWorldSettings");
const SIZE: (i32, i32) = (340, 396);
const AMOUNT: u16 = 10;
const AUTOSTART: u16 = 11;
const WINTER: u16 = 12;
const RESTORE: u16 = 13;
const NOTE: u16 = 14;

type Field = fn(&mut Settings) -> &mut bool;
const CHECKS: [(&str, Field, i32); 6] = [
    ("눈 내리기", |s| &mut s.is_snowing, 20),
    ("눈 쌓기", |s| &mut s.accumulates_snow, 48),
    ("마우스로 눈 굴리기", |s| &mut s.desktop_interaction_mode_enabled, 128),
    ("산타와 선물", |s| &mut s.santa_event_enabled, 156),
    ("바탕화면 위에 눈 표시", |s| &mut s.desktop_overlay_enabled, 200),
    ("사이드 패널 표시", |s| &mut s.side_panel_enabled, 228),
];

struct State {
    form: Form,
    model: Arc<Mutex<Model>>,
}

thread_local! {
    static STATE: RefCell<Option<State>> = const { RefCell::new(None) };
}

pub fn window() -> Option<HWND> {
    STATE.with_borrow(|s| s.as_ref().map(|s| s.form.window))
}

pub fn show(model: Arc<Mutex<Model>>) {
    if window().is_none() {
        form::register(CLASS, Some(procedure));
        let Ok(window) = form::open(CLASS, "눈 설정", SIZE) else { return };
        let mut form = Form::new(window);
        for (index, (text, _, y)) in CHECKS.iter().enumerate() {
            form.check(index as u16 + 100, text, (22, *y, 296, 24));
        }
        form.label(0, "눈의 양", (22, 84, 60, 22));
        form.slider(AMOUNT, (10, 100), (84, 80, 236, 30));
        form.check(AUTOSTART, "Windows를 켤 때 자동으로 실행", (22, 256, 296, 24));
        form.button(WINTER, "겨울 배경화면 적용", (22, 294, 170, 30));
        form.button(RESTORE, "원래대로", (200, 294, 118, 30));
        form.label(NOTE, "사이드 패널을 끄면 작업 표시줄 오른쪽의 눈송이 아이콘에서 다시 켤 수 있어요.", (22, 340, 296, 40));
        form.layout();
        STATE.set(Some(State { form, model }));
        refresh();
    }
    if let Some(window) = window() {
        form::show(window);
    }
}

/// Shows the stored settings, which the tray menu can change as well.
pub fn refresh() {
    STATE.with_borrow(|state| {
        let Some(state) = state else { return };
        let Ok(mut settings) = state.model.lock().map(|m| m.settings.clone()) else { return };
        let window = state.form.window;
        for (index, (_, field, _)) in CHECKS.iter().enumerate() {
            form::set_checked(window, index as u16 + 100, *field(&mut settings));
        }
        form::set_slider(window, AMOUNT, (settings.intensity * 100.0).round() as i32);
        form::set_enabled(window, AMOUNT, settings.is_snowing);
        form::set_checked(window, AUTOSTART, starts_with_windows());
        form::set_enabled(window, RESTORE, wallpaper::can_restore());
    });
}

fn change(id: u16) {
    STATE.with_borrow(|state| {
        let Some(state) = state else { return };
        let window = state.form.window;
        if id == AUTOSTART {
            set_starts_with_windows(form::is_checked(window, AUTOSTART));
            return;
        }
        let Ok(mut model) = state.model.lock() else { return };
        let result = model.change_settings(|settings| {
            for (index, (_, field, _)) in CHECKS.iter().enumerate() {
                *field(settings) = form::is_checked(window, index as u16 + 100);
            }
            settings.intensity = form::slider_value(window, AMOUNT) as f64 / 100.0;
        });
        if let Err(error) = result {
            super::log(&format!("settings not saved: {error}"));
        }
        form::set_enabled(window, AMOUNT, model.settings.is_snowing);
    });
}

fn change_wallpaper(window: HWND, id: u16) {
    // Changing it lets other messages in, so nothing is borrowed here.
    let (result, done) = if id == WINTER {
        (wallpaper::apply(), "겨울 배경화면으로 바꿨어요.")
    } else {
        (wallpaper::restore(), "원래 배경화면으로 돌렸어요. 슬라이드 쇼나 추천 배경은 Windows 설정에서 다시 켜 주세요.")
    };
    if let Err(error) = &result {
        super::log(&format!("wallpaper not changed: {error}"));
    }
    form::set_text(window, NOTE, if result.is_ok() { done } else { "배경화면을 바꾸지 못했어요." });
    // Windows may go on naming the old picture for a moment, so asking it right after a change is no use.
    form::set_enabled(window, RESTORE, if result.is_ok() { id == WINTER } else { wallpaper::can_restore() });
}

unsafe extern "system" fn procedure(window: HWND, message: u32, w: WPARAM, l: LPARAM) -> LRESULT {
    match message {
        // Escape arrives as the standard cancel button.
        WM_COMMAND if w.0 & 0xFFFF == IDCANCEL.0 as usize => {
            let _ = DestroyWindow(window);
        }
        WM_COMMAND if (w.0 & 0xFFFF) as u16 == AUTOSTART || w.0 & 0xFFFF >= 100 => change((w.0 & 0xFFFF) as u16),
        WM_COMMAND if matches!((w.0 & 0xFFFF) as u16, WINTER | RESTORE) => change_wallpaper(window, (w.0 & 0xFFFF) as u16),
        WM_HSCROLL => change(AMOUNT),
        WM_CTLCOLORSTATIC => return LRESULT(GetSysColorBrush(COLOR_WINDOW).0 as isize),
        WM_DPICHANGED => STATE.with_borrow_mut(|s| {
            if let Some(state) = s {
                state.form.rescale(l);
            }
        }),
        WM_DESTROY => {
            drop(STATE.take());
        }
        _ => return DefWindowProcW(window, message, w, l),
    }
    LRESULT(0)
}

const RUN: PCWSTR = w!("Software\\Microsoft\\Windows\\CurrentVersion\\Run");
const NAME: PCWSTR = w!("Snow World");

fn starts_with_windows() -> bool {
    unsafe { RegGetValueW(HKEY_CURRENT_USER, RUN, NAME, RRF_RT_REG_SZ, None, None, None).is_ok() }
}

fn set_starts_with_windows(starts: bool) {
    let result = unsafe {
        if starts {
            let path = std::env::current_exe().unwrap_or_default();
            let command = HSTRING::from(format!("\"{}\"", path.display()));
            let bytes = (command.len() as u32 + 1) * 2;
            RegSetKeyValueW(HKEY_CURRENT_USER, RUN, NAME, REG_SZ.0, Some(command.as_ptr().cast()), bytes)
        } else {
            RegDeleteKeyValueW(HKEY_CURRENT_USER, RUN, NAME)
        }
    };
    if result.is_err() {
        super::log(&format!("autostart not changed: {result:?}"));
    }
}
