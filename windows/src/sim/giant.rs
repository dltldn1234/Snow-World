//! A hidden treat: clicking a snowman or character seven times in quick succession makes it a giant for a while.
//! Mirrors `Sources/Simulation/SnowSimulation+Giant.swift`.

use super::{voice::Moment, Simulation, Snowman};
use crate::geometry::pt;

pub const GIANT_TAPS: u32 = 7;
pub const GIANT_DURATION: f64 = 30.0;
pub const QUAKE: f64 = 0.6;
const TAP_GAP: f64 = 0.5;

impl Simulation {
    /// Counts a click on a snowman. Returns whether that made it a giant.
    pub(super) fn tap(&mut self, index: usize) -> bool {
        let snowman = &mut self.snowmen[index];
        snowman.taps = if snowman.age - snowman.last_tap < TAP_GAP { snowman.taps + 1 } else { 1 };
        snowman.last_tap = snowman.age;
        // One giant at a time is plenty on a desktop.
        if snowman.taps < GIANT_TAPS || self.snowmen.iter().any(Snowman::is_giant) {
            return false;
        }
        let snowman = &mut self.snowmen[index];
        snowman.taps = 0;
        snowman.base = Some(snowman.radius);
        snowman.giant_time = GIANT_DURATION;
        snowman.say(&snowman.line(Moment::Grown, &mut self.random));
        self.quake = QUAKE;
        let (at, radius) = (snowman.position, snowman.radius);
        for step in 0..34 {
            let side = if step % 2 == 0 { -1.0 } else { 1.0 };
            let position = pt(at.x + side * radius * self.value(0.2, 1.2), at.y + 6.0);
            let velocity = pt(side * self.value(60.0, 320.0), self.value(160.0, 420.0));
            let size = self.value(1.5, 3.6);
            self.drop_clump(position, velocity, Some(size), None);
        }
        let mut amazed = 0;
        for other in 0..self.snowmen.len() {
            if other == index || amazed >= 2 || self.snowmen[other].support.is_none() {
                continue;
            }
            let snowman = &mut self.snowmen[other];
            snowman.say(&snowman.line(Moment::Amazed, &mut self.random));
            snowman.facing = if snowman.position.x < at.x { 1.0 } else { -1.0 };
            amazed += 1;
        }
        true
    }

    /// Grows a new giant, and shrinks it back once its time is up.
    pub(super) fn update_giants(&mut self, dt: f64) {
        self.quake = (self.quake - dt).max(0.0);
        for index in 0..self.snowmen.len() {
            let Some(base) = self.snowmen[index].base else { continue };
            let scale = self.giant_scale(&self.snowmen[index], base);
            let snowman = &mut self.snowmen[index];
            let was_giant = snowman.giant_time > 0.0;
            snowman.giant_time = (snowman.giant_time - dt).max(0.0);
            if was_giant && snowman.giant_time == 0.0 {
                snowman.say(&snowman.line(Moment::Shrunk, &mut self.random));
            }
            let is_giant = snowman.giant_time > 0.0;
            let goal = if is_giant { base * scale } else { base };
            snowman.radius += (goal - snowman.radius) * (1.0 - (-(if is_giant { 2.5 } else { 1.0 }) * dt).exp());
            if !is_giant && (snowman.radius - base).abs() < 0.2 {
                snowman.radius = base;
                snowman.base = None;
            }
        }
    }

    /// A third of the screen high: big enough to surprise, small enough to leave room for work.
    pub fn giant_scale(&self, snowman: &Snowman, base: f64) -> f64 {
        let height = snowman.character.as_ref().map_or(base * 4.1, |c| c.height);
        (self.height / 3.0 / height).clamp(2.0, 12.0)
    }

    /// Still growing or shrinking, which looks best at full frame rate.
    pub(super) fn is_resizing_giant(&self) -> bool {
        self.quake > 0.0
            || self.snowmen.iter().any(|s| s.is_giant() && (s.giant_time == 0.0 || s.giant_time > GIANT_DURATION - 2.0))
    }

    /// How far the screen is shaken sideways right now, as a giant stands up.
    pub fn quake_offset(&self) -> f64 {
        let left = self.quake / QUAKE;
        if left > 0.0 { (self.quake * 70.0).sin() * 7.0 * left } else { 0.0 }
    }
}
