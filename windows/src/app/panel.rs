//! A handle on the left edge of the main screen that slides out a panel of buttons.

use super::{
    desktop::Monitor,
    gpu::{rgb, Canvas, Color, Gpu, Painter, Text},
    Command,
};
use snow_core::geometry::{pt, Mat, Point, Rect};
use std::f64::consts::{PI, TAU};
use windows::{
    core::Result,
    Win32::{
        Foundation::{HWND, POINT},
        UI::WindowsAndMessaging::*,
    },
};

const HANDLE: (f64, f64) = (26.0, 64.0);
const OPEN: (f64, f64) = (220.0, 190.0);
const SLIDE: f64 = 0.32;
const NAVY: Color = rgb(0.047, 0.267, 0.486);
const RIM: Color = rgb(0.216, 0.541, 0.867);
const BUTTON: Color = rgb(0.094, 0.373, 0.647);
const WHITE: Color = rgb(1.0, 1.0, 1.0);
const CLOSE: Rect = Rect::new(166.0, 14.0, 30.0, 28.0);
const BUTTONS: [Rect; 2] = [Rect::new(26.0, 52.0, 168.0, 52.0), Rect::new(26.0, 112.0, 168.0, 52.0)];

pub struct Panel {
    pub window: HWND,
    canvas: Canvas,
    title: Text,
    labels: [Text; 2],
    scale: f64,
    /// Screen position of the open panel. The window is cut down to the handle while closed.
    origin: POINT,
    is_open: bool,
    progress: f64,
    is_shown: bool,
    needs_drawing: bool,
    hovered: Option<usize>,
}

impl Panel {
    pub fn new(gpu: &Gpu, window: HWND, monitor: &Monitor) -> Result<Self> {
        let scale = monitor.scale;
        let pixels = |v: f64| (v * scale).round() as i32;
        let origin = POINT {
            x: monitor.rect.left,
            y: monitor.rect.top + (monitor.height() - pixels(OPEN.1)) / 2,
        };
        let label = |text: &str| gpu.text(text, 13.0, 160.0, false);
        Ok(Panel {
            window,
            canvas: Canvas::new(gpu, window, pixels(OPEN.0), pixels(OPEN.1), scale)?,
            title: gpu.text("Snow World", 14.0, 160.0, false)?,
            labels: [label("내 캐릭터")?, label("눈 설정")?],
            scale,
            origin,
            is_open: false,
            progress: 0.0,
            is_shown: false,
            needs_drawing: true,
            hovered: None,
        })
    }

    fn area(&self) -> Rect {
        if self.is_open || self.progress > 0.0 {
            Rect::new(0.0, 0.0, OPEN.0, OPEN.1)
        } else {
            Rect::new(0.0, (OPEN.1 - HANDLE.1) / 2.0, HANDLE.0, HANDLE.1)
        }
    }

    /// The contents never move inside the window; only the part that takes clicks and shows changes.
    fn cut(&self) {
        use windows::Win32::Graphics::Gdi::{CreateRectRgn, SetWindowRgn};
        let a = self.area();
        let pixels = |v: f64| (v * self.scale).round() as i32;
        unsafe {
            let region = CreateRectRgn(pixels(a.left), pixels(a.bottom), pixels(a.right), pixels(a.top));
            SetWindowRgn(self.window, Some(region), true);
        }
    }

    pub fn raise(&self) {
        let (width, height) = ((OPEN.0 * self.scale).round() as i32, (OPEN.1 * self.scale).round() as i32);
        let flags = SWP_NOACTIVATE | SWP_NOOWNERZORDER;
        unsafe {
            let _ =
                SetWindowPos(self.window, Some(HWND_TOPMOST), self.origin.x, self.origin.y, width, height, flags);
        }
    }

    fn local(&self, p: POINT) -> Point {
        pt((p.x - self.origin.x) as f64 / self.scale, (p.y - self.origin.y) as f64 / self.scale)
    }

    /// Returns what the user asked for. `click` is a click that this window received.
    pub fn update(
        &mut self,
        gpu: &Gpu,
        dt: f64,
        is_wanted: bool,
        pointer: POINT,
        is_pressed: bool,
        click: Option<POINT>,
    ) -> Result<Option<Command>> {
        if is_wanted != self.is_shown {
            self.is_shown = is_wanted;
            self.is_open = false;
            self.progress = 0.0;
            self.needs_drawing = true;
            if is_wanted {
                self.cut();
                self.raise();
            }
            unsafe {
                let _ = ShowWindow(self.window, if is_wanted { SW_SHOWNOACTIVATE } else { SW_HIDE });
            }
        }
        if !is_wanted {
            return Ok(None);
        }
        let mut command = None;
        if let Some(spot) = click.map(|c| self.local(c)) {
            if !self.is_open {
                self.set_open(true);
            } else if BUTTONS[0].contains(spot) {
                command = Some(Command::Characters);
            } else if BUTTONS[1].contains(spot) {
                command = Some(Command::Settings);
            } else if CLOSE.contains(spot) {
                self.set_open(false);
            }
        }
        let spot = self.local(pointer);
        // A click anywhere else puts it away.
        if (self.is_open && is_pressed && !self.area().contains(spot)) || command.is_some() {
            self.set_open(false);
        }

        let goal = if self.is_open { 1.0 } else { 0.0 };
        if self.progress != goal {
            let step = dt / SLIDE;
            self.progress = if goal > self.progress { (self.progress + step).min(1.0) } else { (self.progress - step).max(0.0) };
            self.needs_drawing = true;
            if self.progress == 0.0 {
                self.cut();
            }
        }
        let hovered = BUTTONS.iter().position(|b| self.is_open && b.contains(spot));
        if hovered != self.hovered {
            self.hovered = hovered;
            self.needs_drawing = true;
        }
        if std::mem::take(&mut self.needs_drawing) {
            self.canvas.draw(gpu, false, |p| self.draw(p))?;
        }
        Ok(command)
    }

    fn set_open(&mut self, is_open: bool) {
        self.is_open = is_open;
        self.needs_drawing = true;
        self.cut();
    }

    fn draw(&self, p: &mut Painter) -> Result<()> {
        let eased = 1.0 - (1.0 - self.progress).powi(3);
        // The flat side of the handle lies beyond the edge of the screen.
        p.enter(Mat::place(pt(-30.0 * eased, (OPEN.1 - HANDLE.1) / 2.0), 0.0, 1.0, 1.0));
        let handle = Rect::new(-14.0, 0.5, HANDLE.0 + 13.5, HANDLE.1 - 1.0);
        p.rect(handle, 12.0, NAVY);
        p.outline(handle, 12.0, RIM, 1.0);
        snowflake(p, pt(HANDLE.0 / 2.0 - 1.0, HANDLE.1 / 2.0), 7.0)?;

        p.enter(Mat::place(pt(-OPEN.0 * (1.0 - eased), 0.0), 0.0, 1.0, 1.0));
        let card = Rect::new(12.5, 6.5, 195.0, 171.0);
        p.rect(card, 16.0, NAVY);
        p.outline(card, 16.0, RIM, 1.0);
        let left = |text: &Text, x: f64, y: f64| pt(x + text.width / 2.0, y);
        p.text(&self.title, left(&self.title, 26.0, 29.0), WHITE);
        let chevron = p.gpu.path(|c| {
            c.start(184.0, 23.0);
            c.line(178.0, 29.0);
            c.line(184.0, 35.0);
        })?;
        p.stroke(&chevron, WHITE, 1.8);
        for (index, button) in BUTTONS.iter().enumerate() {
            p.rect(*button, 12.0, if self.hovered == Some(index) { RIM } else { BUTTON });
            let middle = (button.bottom + button.top) / 2.0;
            p.text(&self.labels[index], left(&self.labels[index], button.left + 40.0, middle), WHITE);
            let icon = pt(button.left + 22.0, middle);
            if index == 1 {
                snowflake(p, icon, 8.0)?;
                continue;
            }
            p.outline(Rect::new(icon.x - 8.0, icon.y - 8.0, 16.0, 16.0), 8.0, WHITE, 1.5);
            p.ellipse(pt(icon.x - 3.0, icon.y - 2.0), 1.1, 1.4, WHITE);
            p.ellipse(pt(icon.x + 3.0, icon.y - 2.0), 1.1, 1.4, WHITE);
            let smile = p.gpu.path(|s| {
                s.start(icon.x - 3.6, icon.y + 2.0);
                s.quad((icon.x, icon.y + 6.0), icon.x + 3.6, icon.y + 2.0);
            })?;
            p.stroke(&smile, WHITE, 1.4);
        }
        Ok(())
    }
}

fn snowflake(p: &Painter, center: Point, radius: f64) -> Result<()> {
    let shape = p.gpu.path(|s| {
        for arm in 0..6 {
            let angle = arm as f64 * TAU / 6.0 + PI / 2.0;
            let at = |distance: f64, turn: f64, from: (f64, f64)| {
                (from.0 + distance * (angle + turn).cos(), from.1 + distance * (angle + turn).sin())
            };
            let middle = (center.x, center.y);
            let (tip, fork) = (at(radius, 0.0, middle), at(radius * 0.58, 0.0, middle));
            s.start(middle.0, middle.1);
            s.line(tip.0, tip.1);
            for turn in [-0.9, 0.9] {
                let end = at(radius * 0.36, turn, fork);
                s.start(fork.0, fork.1);
                s.line(end.0, end.1);
            }
        }
    })?;
    p.stroke(&shape, WHITE, 1.3);
    Ok(())
}
