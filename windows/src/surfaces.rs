//! Turns window positions into the edges snow lands on.

use crate::geometry::{subtract, Rect, Span};
use crate::sim::{Kind, Surface, SurfaceId, GROUND, TASKBAR};

#[derive(Clone, Debug, PartialEq)]
pub struct WindowFrame {
    pub id: SurfaceId,
    pub rect: Rect,
    /// On another virtual desktop.
    pub is_away: bool,
}

/// What is on one screen, relative to its bottom left corner.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Desktop {
    pub width: f64,
    pub height: f64,
    /// Front to back.
    pub windows: Vec<WindowFrame>,
    pub taskbar: Option<Rect>,
    pub icons: Vec<Rect>,
}

impl Desktop {
    pub fn surfaces(&self) -> Vec<Surface> {
        let solid: Vec<Rect> = self.windows.iter().filter(|w| !w.is_away).map(|w| w.rect).collect();
        let mut result = vec![];
        let mut add = |id, kind, left: f64, right: f64, y: f64, max_depth, covers: &[Rect], is_away: bool| {
            let is_on_screen = right > 0.0 && left < self.width && y >= 0.0 && y < self.height - 2.0;
            if right - left <= 12.0 || !(is_on_screen || is_away) {
                return;
            }
            let mut visible: Vec<Span> = vec![(left, right)];
            for cover in covers.iter().filter(|c| c.bottom <= y + 4.0 && c.top >= y - 1.0) {
                visible = subtract((cover.left, cover.right), visible);
            }
            if let Some(bar) = self.taskbar.filter(|bar| kind != Kind::Taskbar && bar.bottom <= y && bar.top > y) {
                visible = subtract((bar.left, bar.right), visible);
            }
            // Snow in a sliver between two windows looks like a stray speck.
            visible.retain(|span| span.1 - span.0 >= 24.0);
            result.push(Surface { id, kind, left, right, y, visible, max_depth, cover: covers.to_vec(), is_away });
        };

        let mut in_front = 0;
        for window in &self.windows {
            let covers = if window.is_away { &[][..] } else { &solid[..in_front] };
            // Inset past the rounded corners, where snow would hang in the air.
            let (left, right) = (window.rect.left + 8.0, window.rect.right - 8.0);
            add(window.id, Kind::Window, left, right, window.rect.top, 32.0, covers, window.is_away);
            if !window.is_away {
                in_front += 1;
            }
        }
        for icon in &self.icons {
            let id = 1 << 62 | ((icon.left as u64) & 0xFFFF) << 16 | (icon.top as u64) & 0xFFFF;
            add(id, Kind::Icon, icon.left + 4.0, icon.right - 4.0, icon.top, 14.0, &solid, false);
        }
        if let Some(bar) = self.taskbar {
            // The taskbar is always in front, so windows only hide what stands on it.
            add(TASKBAR, Kind::Taskbar, bar.left, bar.right, bar.top, 24.0, &[], false);
        }
        add(GROUND, Kind::Ground, 0.0, self.width, 0.0, 36.0, &solid, false);
        if let Some(bar) = result.iter_mut().find(|s| s.kind == Kind::Taskbar) {
            bar.cover = solid;
        }
        result
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn window(id: SurfaceId, rect: Rect) -> WindowFrame {
        WindowFrame { id, rect, is_away: false }
    }

    #[test]
    fn windows_hide_what_is_behind_them() {
        let desktop = Desktop {
            width: 1000.0,
            height: 600.0,
            windows: vec![window(10, Rect::new(300.0, 200.0, 200.0, 300.0)), window(11, Rect::new(100.0, 100.0, 600.0, 300.0))],
            taskbar: Some(Rect::new(0.0, 0.0, 1000.0, 48.0)),
            icons: vec![Rect::new(10.0, 520.0, 60.0, 60.0)],
        };
        let surfaces = desktop.surfaces();
        let find = |id| surfaces.iter().find(|s| s.id == id).unwrap();
        assert_eq!(find(10).visible, [(308.0, 492.0)]);
        assert_eq!(find(11).visible, [(108.0, 300.0), (500.0, 692.0)]);
        assert_eq!(find(11).cover.len(), 1);
        assert_eq!(find(TASKBAR).visible, [(0.0, 1000.0)]);
        assert!(find(GROUND).visible.is_empty());
        assert_eq!(find(GROUND).cover.len(), 2);
        assert_eq!(surfaces.iter().filter(|s| s.kind == Kind::Icon).count(), 1);
    }

    #[test]
    fn maximized_windows_collect_no_snow_and_away_ones_wait() {
        let mut away = window(11, Rect::new(100.0, 100.0, 300.0, 300.0));
        away.is_away = true;
        let desktop = Desktop {
            width: 1000.0,
            height: 600.0,
            windows: vec![window(10, Rect::new(0.0, 48.0, 1000.0, 552.0)), away],
            ..Default::default()
        };
        let surfaces = desktop.surfaces();
        assert!(!surfaces.iter().any(|s| s.id == 10));
        assert!(surfaces.iter().any(|s| s.id == 11 && s.is_away));
    }
}
