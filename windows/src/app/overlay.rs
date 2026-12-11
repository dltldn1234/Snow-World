//! Runs the snow on every monitor, on a thread of its own so that dialogs never freeze it.

use super::{
    desktop::{self, Monitor},
    gpu::{Canvas, Gpu},
    panel::Panel,
    scene::Scene,
    send,
};
use snow_core::{
    geometry::pt,
    model::{Model, Settings},
    santa::Santa,
    sim::{Pointer, Simulation, Snowman, Surface},
};
use std::{
    cell::RefCell,
    sync::{Arc, Mutex},
    time::{Duration, Instant},
};
use windows::{
    core::{w, Result, PCWSTR},
    Win32::{
        Foundation::{HWND, LPARAM, LRESULT, POINT, RECT, WPARAM},
        Graphics::{
            Dwm::{DwmFlush, DwmGetCompositionTimingInfo, DWM_TIMING_INFO},
            Gdi::ClientToScreen,
        },
        System::{
            LibraryLoader::GetModuleHandleW,
            Power::{GetSystemPowerStatus, SYSTEM_POWER_STATUS},
        },
        UI::{
            Input::KeyboardAndMouse::{GetAsyncKeyState, VK_LBUTTON, VK_RBUTTON},
            WindowsAndMessaging::*,
        },
    },
};

thread_local! {
    /// Presses received since the last frame, so that even the quickest click counts.
    static PRESSES: RefCell<Vec<(HWND, POINT)>> = const { RefCell::new(vec![]) };
}

unsafe extern "system" fn procedure(window: HWND, message: u32, w: WPARAM, l: LPARAM) -> LRESULT {
    match message {
        WM_MOUSEACTIVATE => LRESULT(MA_NOACTIVATE as isize),
        WM_LBUTTONDOWN | WM_LBUTTONDBLCLK => {
            let mut point = POINT { x: l.0 as i16 as i32, y: (l.0 >> 16) as i16 as i32 };
            let _ = ClientToScreen(window, &mut point);
            PRESSES.with_borrow_mut(|list| list.push((window, point)));
            LRESULT(0)
        }
        WM_CLOSE => LRESULT(0),
        _ => DefWindowProcW(window, message, w, l),
    }
}

const CLASS: PCWSTR = w!("SnowWorldOverlay");

fn register() {
    unsafe {
        let class = WNDCLASSW {
            lpfnWndProc: Some(procedure),
            hInstance: GetModuleHandleW(None).unwrap_or_default().into(),
            hCursor: LoadCursorW(None, IDC_HAND).unwrap_or_default(),
            lpszClassName: CLASS,
            ..Default::default()
        };
        RegisterClassW(&class);
    }
}

fn create_window(extra: WINDOW_EX_STYLE, r: RECT) -> Result<HWND> {
    let style = extra | WS_EX_TOPMOST | WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW | WS_EX_NOREDIRECTIONBITMAP;
    let (width, height) = (r.right - r.left, r.bottom - r.top);
    unsafe {
        let module = GetModuleHandleW(None)?.into();
        let name = w!("Snow World");
        CreateWindowExW(style, CLASS, name, WS_POPUP, r.left, r.top, width, height, None, None, Some(module), None)
    }
}

/// The snow on one monitor.
struct Screen {
    monitor: Monitor,
    window: HWND,
    graphics: Option<(Canvas, Scene)>,
    simulation: Simulation,
    surfaces: Vec<Surface>,
    santa: Santa,
    characters_revision: u64,
    is_shown: bool,
    takes_clicks: bool,
}

impl Screen {
    fn new(monitor: Monitor, seed: u64) -> Result<Self> {
        let window = create_window(WS_EX_LAYERED | WS_EX_TRANSPARENT, monitor.rect)?;
        unsafe { SetLayeredWindowAttributes(window, Default::default(), 255, LWA_ALPHA)? };
        let (width, height) = (monitor.width() as f64 / monitor.scale, monitor.height() as f64 / monitor.scale);
        Ok(Screen {
            monitor,
            window,
            graphics: None,
            simulation: Simulation::new(width, height, seed),
            surfaces: vec![],
            santa: Santa::new(seed ^ 0x5A17A),
            characters_revision: 0,
            is_shown: false,
            takes_clicks: false,
        })
    }

    /// Returns whether it was just hidden.
    fn set_shown(&mut self, is_shown: bool) -> bool {
        let was_shown = self.is_shown;
        if self.is_shown != is_shown {
            self.is_shown = is_shown;
            unsafe {
                let _ = ShowWindow(self.window, if is_shown { SW_SHOWNOACTIVATE } else { SW_HIDE });
            }
            if !is_shown {
                self.take_clicks(false);
                self.simulation.pointer = None;
                // A full-screen picture is a lot of memory to keep for a screen nobody sees; it is quick to make again.
                self.graphics = None;
            }
        }
        was_shown && !is_shown
    }

    /// The window takes clicks only while the pointer is on something to grab; all others pass through.
    fn take_clicks(&mut self, takes: bool) {
        if self.takes_clicks != takes {
            self.takes_clicks = takes;
            unsafe {
                let old = GetWindowLongPtrW(self.window, GWL_EXSTYLE);
                let through = WS_EX_TRANSPARENT.0 as isize;
                SetWindowLongPtrW(self.window, GWL_EXSTYLE, if takes { old & !through } else { old | through });
            }
        }
    }

    fn update_pointer(&mut self, settings: &Settings, at: POINT, is_pressed: bool, windows: &[desktop::AppWindow]) {
        if !settings.desktop_interaction_mode_enabled {
            self.simulation.pointer = None;
            self.take_clicks(false);
            return;
        }
        let position = self.monitor.point(at);
        let was_clicked = PRESSES.with_borrow(|list| list.iter().any(|(window, _)| *window == self.window));
        let is_holding = self.simulation.pointer.is_some_and(|p| p.is_pressed);
        if !is_pressed && !was_clicked && !is_holding {
            let can_grab = self.simulation.can_grab(position) && is_free(at, self.window, windows);
            self.take_clicks(can_grab);
        }
        // A press that began elsewhere belongs to another app, even if it is dragged across snow.
        let is_ours = was_clicked || (is_holding && is_pressed);
        self.simulation.pointer = Some(Pointer { position, is_pressed: is_ours });
    }

    fn draw(&mut self, gpu: &Gpu, model: &Mutex<Model>) -> Result<()> {
        if self.graphics.is_none() {
            let canvas =
                Canvas::new(gpu, self.window, self.monitor.width(), self.monitor.height(), self.monitor.scale)?;
            let scene = Scene::new(gpu, &canvas)?;
            self.graphics = Some((canvas, scene));
            self.characters_revision = 0;
        }
        let Some((canvas, scene)) = &mut self.graphics else { return Ok(()) };
        if let Ok(model) = model.lock() {
            if model.revision != self.characters_revision {
                self.characters_revision = model.revision;
                scene.load_characters(canvas, &model)?;
                if self.monitor.is_primary {
                    self.simulation.characters = model.visible();
                }
            }
        }
        // A giant character is drawn from a sharper picture, kept only while it is big.
        let wanted = self.simulation.snowmen.iter().filter(|s| s.scale() > 1.5).find_map(|s| s.character.as_ref());
        let wanted = wanted.map(|c| c.id.clone());
        if scene.large_id() != wanted.as_deref() {
            let file = wanted.as_ref().and_then(|id| model.lock().ok().map(|m| m.large_file(id)));
            let picture = file.and_then(|f| image::open(f).ok()).map(|p| p.into_rgba8());
            scene.set_large(canvas, wanted, picture.as_ref())?;
        }
        canvas.draw(gpu, true, |p| scene.draw(p, &self.simulation, &self.santa))
    }

    /// Fills the screen at once, for screenshots and checks.
    fn show_off(&mut self) {
        for _ in 0..(150 * 30) {
            self.simulation.step(1.0 / 30.0, &self.surfaces);
        }
        let (width, height) = (self.simulation.width, self.simulation.height);
        for (index, x) in [0.2, 0.32, 0.82].into_iter().enumerate() {
            let mut snowman = Snowman::new(1_000_000 + index as u32, pt(width * x, height * 0.2), 24.0);
            snowman.say(["눈 온다! ❄️", "같이 놀자 ⛄", "안녕! 👋"][index]);
            self.simulation.snowmen.push(snowman);
        }
        for x in [0.1, 0.42, 0.6, 0.92] {
            self.simulation.drop_gift(pt(width * x, height * 0.6));
        }
        self.santa.start();
    }
}

impl Drop for Screen {
    fn drop(&mut self) {
        self.graphics = None;
        unsafe {
            let _ = DestroyWindow(self.window);
        }
    }
}

/// Whether the snow is not hidden under a menu or another thing the simulation does not know about.
fn is_free(at: POINT, own: HWND, windows: &[desktop::AppWindow]) -> bool {
    let root = unsafe { GetAncestor(WindowFromPoint(at), GA_ROOT) };
    root == own
        || windows.iter().any(|w| w.handle == root.0 as isize)
        || ["Progman", "WorkerW", "Shell_TrayWnd", "Shell_SecondaryTrayWnd"].contains(&desktop::class_name(root).as_str())
}

pub fn run(model: Arc<Mutex<Model>>, owner: isize, is_demo: bool) {
    register();
    let icons = desktop::watch_icons();
    let mut stage = Stage { gpu: None, screens: vec![], panel: None };
    let mut clock = Clock::new();
    let mut next_check = Instant::now();
    let mut needs_demo = is_demo;
    loop {
        pump();
        let Ok(settings) = model.lock().map(|m| m.settings.clone()) else { return };
        if Instant::now() >= next_check {
            next_check = Instant::now() + Duration::from_secs(2);
            stage.follow_monitors();
            clock.check_power();
        }
        let dt = clock.tick();
        let result = stage.frame(dt, &settings, &model, &icons, owner, &mut needs_demo);
        PRESSES.with_borrow_mut(Vec::clear);
        match result {
            Ok(pace) => clock.wait(pace),
            Err(error) => {
                // The graphics card was reset, for example by sleep or a driver update.
                super::log(&format!("drawing failed, starting over: {error}"));
                stage.forget_graphics();
                std::thread::sleep(Duration::from_millis(500));
            }
        }
    }
}

fn pump() {
    let mut message = MSG::default();
    unsafe {
        while PeekMessageW(&mut message, None, 0, 0, PM_REMOVE).as_bool() {
            DispatchMessageW(&message);
        }
    }
}

struct Stage {
    gpu: Option<Gpu>,
    screens: Vec<Screen>,
    panel: Option<Panel>,
}

#[derive(Clone, Copy, PartialEq)]
enum Pace {
    Fast,
    Calm,
    /// Nothing to see but the panel.
    Idle,
}

impl Stage {
    fn forget_panel(&mut self) {
        if let Some(panel) = self.panel.take() {
            let window = panel.window;
            drop(panel);
            unsafe {
                let _ = DestroyWindow(window);
            }
        }
    }

    fn forget_graphics(&mut self) {
        self.screens.iter_mut().for_each(|s| s.graphics = None);
        self.forget_panel();
        self.gpu = None;
    }

    fn follow_monitors(&mut self) {
        let monitors = desktop::monitors();
        if !monitors.is_empty() && !monitors.iter().eq(self.screens.iter().map(|s| &s.monitor)) {
            self.forget_panel();
            self.screens.retain(|s| monitors.contains(&s.monitor));
            for monitor in &monitors {
                if !self.screens.iter().any(|s| s.monitor == *monitor) {
                    match Screen::new(*monitor, seed()) {
                        Ok(screen) => self.screens.push(screen),
                        Err(error) => super::log(&format!("no window for a monitor: {error}")),
                    }
                }
            }
            self.screens.sort_by_key(|s| monitors.iter().position(|m| *m == s.monitor));
        }
        // Other windows that stay on top may have covered the snow.
        let flags = SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_NOOWNERZORDER;
        for screen in &self.screens {
            unsafe {
                let _ = SetWindowPos(screen.window, Some(HWND_TOPMOST), 0, 0, 0, 0, flags);
            }
        }
        if let Some(panel) = &self.panel {
            panel.raise();
        }
    }

    fn frame(
        &mut self,
        dt: f64,
        settings: &Settings,
        model: &Mutex<Model>,
        icons: &Mutex<Vec<RECT>>,
        owner: isize,
        needs_demo: &mut bool,
    ) -> Result<Pace> {
        if self.gpu.is_none() {
            self.gpu = Some(Gpu::new()?);
        }
        let Some(gpu) = &self.gpu else { return Ok(Pace::Idle) };
        let windows = desktop::windows();
        let icons = icons.lock().map(|list| list.clone()).unwrap_or_default();
        let mut pointer = POINT::default();
        // Async key states ignore swapped buttons.
        let is_swapped = unsafe { GetSystemMetrics(SM_SWAPBUTTON) != 0 };
        let button = if is_swapped { VK_RBUTTON } else { VK_LBUTTON };
        let is_pressed = unsafe {
            let _ = GetCursorPos(&mut pointer);
            GetAsyncKeyState(button.0 as i32) < 0
        };

        let mut pace = Pace::Idle;
        let mut was_hidden = false;
        for screen in &mut self.screens {
            let is_shown = settings.desktop_overlay_enabled && !desktop::is_full_screen(&screen.monitor, &windows);
            was_hidden |= screen.set_shown(is_shown);
            if !is_shown {
                continue;
            }
            screen.surfaces = desktop::describe(&screen.monitor, &windows, &icons).surfaces();
            let simulation = &mut screen.simulation;
            simulation.is_snowing = settings.is_snowing;
            simulation.intensity = settings.intensity;
            simulation.set_accumulates(settings.accumulates_snow);
            simulation.is_mouse_down = is_pressed;
            screen.update_pointer(settings, pointer, is_pressed, &windows);
            screen.simulation.step(dt, &screen.surfaces);
            if *needs_demo && screen.monitor.is_primary {
                *needs_demo = false;
                screen.show_off();
            }
            if settings.santa_event_enabled {
                let (width, height) = (screen.simulation.width, screen.simulation.height);
                let can_open = settings.desktop_interaction_mode_enabled;
                let simulation = &mut screen.simulation;
                screen.santa.update(dt, width, height, |at| can_open && simulation.drop_gift(at));
            } else {
                screen.santa.stop();
            }
            let is_fast = is_pressed || screen.simulation.has_fast_motion();
            if is_fast {
                pace = Pace::Fast;
            } else if pace == Pace::Idle {
                pace = Pace::Calm;
            }
            screen.draw(gpu, model)?;
        }

        if was_hidden {
            gpu.trim();
        }
        let Some(main) = self.screens.iter().find(|s| s.monitor.is_primary) else { return Ok(pace) };
        if self.panel.is_none() {
            let window = create_window(WINDOW_EX_STYLE(0), RECT { right: 10, bottom: 10, ..Default::default() })?;
            self.panel = Some(Panel::new(gpu, window, &main.monitor)?);
        }
        if let Some(panel) = &mut self.panel {
            let is_wanted = settings.side_panel_enabled && !desktop::is_full_screen(&main.monitor, &windows);
            let click = PRESSES.with_borrow(|list| list.iter().find(|p| p.0 == panel.window).map(|p| p.1));
            if let Some(command) = panel.update(gpu, dt, is_wanted, pointer, is_pressed, click)? {
                send(owner, command);
            }
        }
        Ok(pace)
    }
}

fn seed() -> u64 {
    std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map_or(7, |d| d.as_nanos() as u64)
}

/// Keeps frames in step with the display and saves energy when little is going on.
struct Clock {
    last: Instant,
    refresh: f64,
    is_on_battery: bool,
}

impl Clock {
    fn new() -> Self {
        Clock { last: Instant::now(), refresh: 1.0 / 60.0, is_on_battery: false }
    }

    fn check_power(&mut self) {
        let mut status = SYSTEM_POWER_STATUS::default();
        let mut timing = DWM_TIMING_INFO { cbSize: size_of::<DWM_TIMING_INFO>() as u32, ..Default::default() };
        unsafe {
            self.is_on_battery = GetSystemPowerStatus(&mut status).is_ok() && status.ACLineStatus == 0;
            if DwmGetCompositionTimingInfo(HWND::default(), &mut timing).is_ok() {
                let rate = timing.rateRefresh;
                let hertz = rate.uiNumerator as f64 / rate.uiDenominator.max(1) as f64;
                if (20.0..=500.0).contains(&hertz) {
                    self.refresh = 1.0 / hertz;
                }
            }
        }
    }

    /// Time since the last frame in whole refreshes. The time of the call varies, which would make fast things judder.
    fn tick(&mut self) -> f64 {
        let now = Instant::now();
        let elapsed = (now - self.last).as_secs_f64();
        self.last = now;
        (elapsed / self.refresh).round().max(1.0) * self.refresh
    }

    fn wait(&self, pace: Pace) {
        let frame = match pace {
            Pace::Idle => return std::thread::sleep(Duration::from_millis(30)),
            Pace::Fast => self.refresh,
            Pace::Calm if self.is_on_battery => 1.0 / 30.0,
            Pace::Calm => 1.0 / 60.0,
        };
        for _ in 0..(frame / self.refresh).round().max(1.0) as u32 {
            let before = Instant::now();
            let is_synced = unsafe { DwmFlush().is_ok() };
            if !is_synced {
                std::thread::sleep(Duration::from_secs_f64(self.refresh).saturating_sub(before.elapsed()));
            }
        }
        // Without a real display the flush may not wait at all.
        let spent = self.last.elapsed().as_secs_f64();
        if spent < frame * 0.4 {
            std::thread::sleep(Duration::from_secs_f64(frame - spent));
        }
    }
}
