//! Snow that falls, lands, piles up, slides and drops. A port of `Sources/Simulation` of the macOS app.

mod bodies;
mod characters;
pub mod chat;
mod gifts;
pub mod giant;
pub mod lines;
mod slabs;
#[cfg(test)]
mod tests;
pub mod voice;

use crate::geometry::{pt, Point, Rect, Span};
use chat::Chat;
use std::collections::{BTreeMap, BTreeSet};

pub use bodies::{Ball, Snowman};
pub use characters::Character;
pub use gifts::Gift;
pub use slabs::Slab;

pub type SurfaceId = u64;
pub const TASKBAR: SurfaceId = 1;
pub const GROUND: SurfaceId = 2;

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Kind {
    Window,
    Taskbar,
    Icon,
    Ground,
    Piece,
}

/// An edge snow can land on.
#[derive(Clone, Debug, PartialEq)]
pub struct Surface {
    pub id: SurfaceId,
    pub kind: Kind,
    pub left: f64,
    pub right: f64,
    pub y: f64,
    /// Parts of the edge, in absolute x, that nothing in front covers.
    pub visible: Vec<Span>,
    pub max_depth: f64,
    /// Windows in front of this surface, front to back. They hide whatever stands on it.
    pub cover: Vec<Rect>,
    /// On another virtual desktop: everything on it waits, out of sight, until it returns.
    pub is_away: bool,
}

impl Surface {
    pub fn width(&self) -> f64 {
        self.right - self.left
    }

    pub fn spans(&self, x: f64) -> bool {
        x >= self.left && x <= self.right
    }

    pub fn is_visible(&self, x: f64) -> bool {
        self.visible.iter().any(|span| x >= span.0 && x <= span.1)
    }
}

const CELL: f64 = 4.0;

/// Snow resting on one surface, stored relative to it so that it travels with the surface.
#[derive(Clone, Debug)]
pub struct Pile {
    pub surface: Surface,
    pub depths: Vec<f64>,
    /// Changes whenever `depths` does, so that drawing can skip unchanged piles.
    pub revision: u64,
    previous: (f64, f64, f64),
    capacity: Vec<f64>,
    overflow: f64,
    velocity: f64,
    last_swing: Option<(f64, f64)>,
    /// Where the surface last held still, to notice when it drops away.
    resting_y: f64,
}

impl Pile {
    pub fn new(surface: Surface) -> Self {
        let count = ((surface.width() / CELL) as usize).max(1);
        Pile {
            depths: vec![0.0; count],
            capacity: capacity(&surface, count),
            previous: (surface.left, surface.right, surface.y),
            resting_y: surface.y,
            surface,
            revision: 0,
            overflow: 0.0,
            velocity: 0.0,
            last_swing: None,
        }
    }

    pub fn cell_width(&self) -> f64 {
        self.surface.width() / self.depths.len() as f64
    }

    pub fn volume(&self) -> f64 {
        self.depths.iter().sum::<f64>() * self.cell_width()
    }

    pub fn x_of(&self, cell: usize) -> f64 {
        self.surface.left + (cell as f64 + 0.5) * self.cell_width()
    }

    pub fn cell_at(&self, x: f64) -> usize {
        (((x - self.surface.left) / self.cell_width()).max(0.0) as usize).min(self.depths.len() - 1)
    }

    /// Heavy things press partway into the snow.
    pub fn floor(&self, x: f64) -> f64 {
        self.surface.y + self.depths[self.cell_at(x)] * 0.3
    }

    /// Resizing moves an edge, not what stands on the surface.
    fn is_resizing(&self) -> bool {
        (self.surface.width() - (self.previous.1 - self.previous.0)).abs() >= 0.5
    }

    /// How far the surface carried what stands on it.
    fn drift(&self) -> f64 {
        if self.is_resizing() { 0.0 } else { self.surface.left - self.previous.0 }
    }

    fn follow(&mut self, next: Surface) {
        self.previous = (self.surface.left, self.surface.right, self.surface.y);
        self.surface = next;
        let count = ((self.surface.width() / CELL) as usize).max(1);
        let old = self.depths.len();
        if count == old {
            return;
        }
        // Keep snow in place on screen when the left edge is the one being dragged.
        let from_left = (self.surface.right - self.previous.1).abs() < 0.5;
        if from_left {
            self.depths.reverse();
        }
        self.depths.resize(count, 0.0);
        if from_left {
            self.depths.reverse();
        }
        self.capacity = capacity(&self.surface, count);
        self.revision += 1;
    }
}

/// A nearly level blanket that tapers to nothing at the ends, where snow would roll off.
fn capacity(surface: &Surface, count: usize) -> Vec<f64> {
    let seed = (surface.id % 997) as f64;
    let cell = surface.width() / count as f64;
    (0..count)
        .map(|index| {
            let x = (index as f64 + 0.5) * cell;
            let wave = 0.6 * (x / 97.0 + seed).sin() + 0.4 * (x / 53.0 + seed * 2.0).sin();
            let mound = surface.max_depth * (0.94 + 0.06 * wave);
            if surface.kind == Kind::Ground {
                return mound;
            }
            let edge = (x.min(surface.width() - x) / (surface.max_depth * 0.7)).min(1.0);
            mound * (1.0 - (1.0 - edge) * (1.0 - edge)).max(0.0).sqrt()
        })
        .collect()
}

#[derive(Clone, Copy, Debug)]
pub struct Pointer {
    pub position: Point,
    pub is_pressed: bool,
}

#[derive(Clone, Copy, Debug)]
pub struct Particle {
    pub position: Point,
    pub velocity: Point,
    pub radius: f64,
    /// Clumps broke off a pile: they accelerate under gravity instead of drifting.
    pub is_clump: bool,
    phase: f64,
    /// The pile it was shaken from, which it falls past instead of landing on again.
    origin: Option<SurfaceId>,
}

const GRAVITY: f64 = 900.0;
const MAX_PARTICLES: usize = 1000;
const MAX_CLUMPS: usize = 320;
const MAX_SLOPE: f64 = 2.6;
const SWING_SPEED: f64 = 350.0;

pub struct Simulation {
    pub width: f64,
    pub height: f64,
    pub intensity: f64,
    pub is_snowing: bool,
    accumulates: bool,
    pub particles: Vec<Particle>,
    pub piles: BTreeMap<SurfaceId, Pile>,
    pub pointer: Option<Pointer>,
    /// Windows are only shaken by hand.
    pub is_mouse_down: bool,
    pub balls: Vec<Ball>,
    pub snowmen: Vec<Snowman>,
    pub gifts: Vec<Gift>,
    pub characters: Vec<Character>,
    pub slabs: Vec<Slab>,
    /// Every window on screen, front to back.
    pub windows: Vec<Rect>,
    pub away: BTreeSet<SurfaceId>,
    pub held_ball: Option<u32>,
    pub held_snowman: Option<u32>,
    /// Time left shaking the screen, after a snowman became a giant.
    pub quake: f64,
    grab_offset: Point,
    was_pressed: bool,
    next_id: u32,
    chat: Chat,
    mouse_up_time: f64,
    /// Piles of windows on another virtual desktop, restored when they return.
    dormant: BTreeMap<SurfaceId, Pile>,
    time: f64,
    pending_flakes: f64,
    clump_count: usize,
    smoothing_delay: f64,
    random: Random,
}

impl Simulation {
    pub fn new(width: f64, height: f64, seed: u64) -> Self {
        Simulation {
            width,
            height,
            intensity: 0.72,
            is_snowing: true,
            accumulates: true,
            particles: vec![],
            piles: BTreeMap::new(),
            pointer: None,
            is_mouse_down: false,
            balls: vec![],
            snowmen: vec![],
            gifts: vec![],
            characters: vec![],
            slabs: vec![],
            windows: vec![],
            away: BTreeSet::new(),
            held_ball: None,
            held_snowman: None,
            quake: 0.0,
            grab_offset: Point::default(),
            was_pressed: false,
            next_id: 0,
            chat: Chat::default(),
            mouse_up_time: 0.0,
            dormant: BTreeMap::new(),
            time: 0.0,
            pending_flakes: 0.0,
            clump_count: 0,
            smoothing_delay: 0.0,
            random: Random(seed),
        }
    }

    pub fn set_accumulates(&mut self, accumulates: bool) {
        self.accumulates = accumulates;
        if !accumulates {
            self.piles.clear();
            self.dormant.clear();
            self.slabs.clear();
            self.balls.clear();
            self.snowmen.clear();
            self.gifts.clear();
        }
    }

    /// Whether anything falls or rolls fast enough to look choppy at a low frame rate.
    pub fn has_fast_motion(&self) -> bool {
        !self.slabs.is_empty()
            || self.clump_count > 8
            || self.balls.iter().any(|b| b.velocity.x != 0.0 || (b.support.is_none() && b.rests_on.is_none()))
            || self.snowmen.iter().any(|s| s.support.is_none())
            || self.gifts.iter().any(|g| g.support.is_none() || g.opening.is_some())
            || self.is_resizing_giant()
    }

    pub fn step(&mut self, elapsed: f64, surfaces: &[Surface]) {
        let dt = elapsed.clamp(0.0, 1.0 / 20.0);
        if dt <= 0.0 {
            return;
        }
        self.time += dt;
        self.windows = surfaces.iter().find(|s| s.kind == Kind::Ground).map(|s| s.cover.clone()).unwrap_or_default();
        self.clump_count = self.particles.iter().filter(|p| p.is_clump).count();
        self.mouse_up_time = if self.is_mouse_down { 0.0 } else { self.mouse_up_time + dt };
        if self.accumulates {
            self.follow(surfaces);
            self.update_slabs(dt);
            self.smoothing_delay -= dt;
            let smooths = self.smoothing_delay <= 0.0;
            if smooths {
                self.smoothing_delay = 0.1;
            }
            for id in self.piles.keys().copied().collect::<Vec<_>>() {
                self.settle(id, dt, smooths);
            }
            self.update_bodies(dt);
        }
        self.emit(dt);
        self.move_particles(dt);
    }

    fn follow(&mut self, surfaces: &[Surface]) {
        let usable: Vec<&Surface> = surfaces.iter().filter(|s| s.width() >= CELL && !s.is_away).collect();
        let ids: BTreeSet<SurfaceId> = usable.iter().map(|s| s.id).collect();
        let now_away: BTreeSet<SurfaceId> = surfaces.iter().filter(|s| s.is_away).map(|s| s.id).collect();
        // Closed while out of sight: what stood there is gone with it.
        for id in std::mem::replace(&mut self.away, now_away.clone()) {
            if !now_away.contains(&id) && !ids.contains(&id) {
                self.remove_bodies(id);
            }
        }
        let lost: Vec<SurfaceId> = self.piles.keys().filter(|id| !ids.contains(id)).copied().collect();
        for id in &lost {
            let Some(pile) = self.piles.remove(id) else { continue };
            if self.away.contains(id) || (pile.surface.kind != Kind::Window && lost.len() > 1) {
                self.dormant.insert(*id, pile);
            } else {
                self.drop_pile(&pile);
            }
        }
        if self.dormant.len() > 64 {
            self.dormant.clear();
        }
        for surface in usable {
            let id = surface.id;
            if let Some(pile) = self.piles.get_mut(&id) {
                pile.follow(surface.clone());
                self.drop_if_floor_fell(id);
            } else {
                let mut pile = self.dormant.remove(&id).unwrap_or_else(|| Pile::new(surface.clone()));
                self.move_bodies(id, surface.left - pile.surface.left);
                pile.follow(surface.clone());
                pile.previous = (surface.left, surface.right, surface.y);
                pile.resting_y = surface.y;
                self.piles.insert(id, pile);
            }
        }
    }

    /// A window that sinks quickly without being dragged is being minimized. Its snow stays behind in the air.
    fn drop_if_floor_fell(&mut self, id: SurfaceId) {
        let mouse_up_time = self.mouse_up_time;
        let Some(pile) = self.piles.get_mut(&id).filter(|p| p.surface.kind == Kind::Window) else { return };
        let y = pile.surface.y;
        // A dragged window may still catch up with the pointer just after it is let go.
        if mouse_up_time < 0.05 || (y - pile.previous.2).abs() < 1.0 || y > pile.resting_y {
            pile.resting_y = y;
        }
        if pile.resting_y - y > 12.0 {
            let mut left = pile.clone();
            left.surface.y = pile.resting_y;
            pile.depths.fill(0.0);
            pile.revision += 1;
            pile.resting_y = y;
            self.drop_pile(&left);
            self.release_bodies(id);
        }
    }

    fn settle(&mut self, id: SurfaceId, dt: f64, smooths: bool) {
        let Some(mut pile) = self.piles.remove(&id) else { return };
        let mut changed = false;
        // Snow must not seep into the part hidden behind another window.
        let shown: Vec<bool> = (0..pile.depths.len()).map(|i| pile.surface.is_visible(pile.x_of(i))).collect();
        let count = pile.depths.len();

        // Fresh snow evens itself out, a little at a time.
        if smooths && count > 2 {
            let old = pile.depths.clone();
            for i in (0..count).filter(|&i| shown[i]) {
                let left = if i > 0 && shown[i - 1] { old[i - 1] } else { old[i] };
                let right = if i + 1 < count && shown[i + 1] { old[i + 1] } else { old[i] };
                let shift = ((left + right) / 2.0 - old[i]) * 0.3;
                if shift.abs() > 0.004 {
                    pile.depths[i] += shift;
                    changed = true;
                }
            }
        }
        // Steep steps slump toward the lower side.
        for i in (0..count - 1).filter(|&i| shown[i] && shown[i + 1]) {
            let difference = pile.depths[i] - pile.depths[i + 1];
            let excess = difference.abs() - MAX_SLOPE;
            if excess > 0.01 {
                let moved = excess.copysign(difference) * 0.25;
                pile.depths[i] -= moved;
                pile.depths[i + 1] += moved;
                changed = true;
            }
        }
        for i in 0..count {
            let excess = pile.depths[i] - pile.capacity[i];
            if excess > 0.05 {
                pile.depths[i] -= excess * (dt * 3.0).min(1.0);
                changed = true;
            }
        }
        changed |= self.shake(&mut pile, id, dt);
        if changed {
            pile.revision += 1;
        }
        self.piles.insert(id, pile);
    }

    /// Snow keeps moving when the window under it reverses, so each hard swing throws some off.
    fn shake(&mut self, pile: &mut Pile, id: SurfaceId, dt: f64) -> bool {
        if !self.is_mouse_down || pile.surface.kind != Kind::Window || pile.is_resizing() {
            pile.velocity = 0.0;
            if !self.is_mouse_down {
                pile.last_swing = None;
            }
            return false;
        }
        pile.velocity += ((pile.surface.left - pile.previous.0) / dt - pile.velocity) * (dt * 24.0).min(1.0);
        let speed = pile.velocity;
        if speed.abs() <= SWING_SPEED {
            return false;
        }
        let direction = speed.signum();
        let last = pile.last_swing.replace((direction, self.time));
        let Some((swing, _)) = last.filter(|l| l.0 != direction && self.time - l.1 < 0.5) else { return false };

        self.toss_bodies(id, swing);
        let share = (0.2 + speed.abs() / 5000.0).min(0.5);
        let stride = (pile.depths.len() / 45).max(1);
        for i in 0..pile.depths.len() {
            if pile.depths[i] <= 0.3 {
                continue;
            }
            let lost = pile.depths[i] * (share * self.value(0.5, 1.5)).min(1.0);
            let x = pile.x_of(i);
            let top = pile.surface.y + pile.depths[i];
            pile.depths[i] -= lost;
            if i % stride == 0 && lost > 0.4 && pile.surface.is_visible(x) {
                // Thrown the way the window was going before it turned.
                let toss = pt(swing * self.value(80.0, 320.0), self.value(60.0, 260.0));
                self.drop_clump(pt(x, top + 3.0), toss, None, Some(id));
            }
        }
        true
    }

    fn emit(&mut self, dt: f64) {
        if !self.is_snowing {
            return;
        }
        // Snowfall swells and eases over minutes, as real weather does.
        let weather = 0.9 + 0.3 * (self.time * 0.045).sin() + 0.2 * (self.time * 0.017 + 2.0).sin();
        self.pending_flakes += (14.0 + self.intensity * 56.0) * weather * self.width / 2000.0 * dt;
        while self.pending_flakes >= 1.0 {
            self.pending_flakes -= 1.0;
            if self.particles.len() >= MAX_PARTICLES {
                continue;
            }
            let radius = 1.1 + self.value(0.0, 1.0).powf(1.6) * 2.3;
            let position = pt(self.value(-30.0, self.width + 30.0), self.height + radius * 2.0);
            let phase = self.value(0.0, std::f64::consts::TAU);
            let velocity = pt(0.0, -(34.0 + radius * 24.0));
            self.particles.push(Particle { position, velocity, radius, is_clump: false, phase, origin: None });
        }
    }

    fn move_particles(&mut self, dt: f64) {
        let wind = (self.time * 0.21).sin() * 12.0 + (self.time * 0.083 + 1.0).sin() * 9.0;
        let moving = std::mem::take(&mut self.particles);
        let mut survivors = Vec::with_capacity(moving.len());
        for mut particle in moving {
            let previous_y = particle.position.y;
            if particle.is_clump {
                particle.velocity.y = (particle.velocity.y - GRAVITY * dt).max(-1100.0);
            } else {
                particle.velocity.x = wind + (self.time * 1.3 + particle.phase).sin() * 13.0;
            }
            particle.position.x += particle.velocity.x * dt;
            particle.position.y += particle.velocity.y * dt;
            if let Some((id, sharing)) = self.landing(&particle, previous_y) {
                self.deposit(&particle, id, sharing);
            } else if particle.position.y > -10.0 {
                survivors.push(particle);
            }
        }
        // `deposit` may have added clumps that slid off an edge.
        survivors.append(&mut self.particles);
        self.particles = survivors;
    }

    /// The highest pile whose top the particle crossed, allowing for the surface itself moving.
    ///
    /// Windows overlap in depth, not height: a flake above the back one may be falling in front of it.
    /// So each flake picks evenly among the surfaces still below it, and none shelters the others.
    fn landing(&mut self, particle: &Particle, previous_y: f64) -> Option<(SurfaceId, usize)> {
        if particle.velocity.y >= 0.0 {
            return None;
        }
        let x = particle.position.x;
        let mut crossed: Option<(SurfaceId, f64)> = None;
        let mut tops: Vec<f64> = vec![];
        for (&id, pile) in &self.piles {
            if Some(id) == particle.origin || !pile.surface.spans(x) || !pile.surface.is_visible(x) {
                continue;
            }
            let depth = pile.depths[pile.cell_at(x)];
            let top = pile.surface.y + depth;
            tops.push(top);
            if particle.position.y <= top
                && previous_y >= pile.previous.2 + depth - 0.5
                && crossed.is_none_or(|best| top > best.1)
            {
                crossed = Some((id, top));
            }
        }
        let (id, height) = crossed?;
        if particle.is_clump {
            return Some((id, 1));
        }
        let remaining = tops.iter().filter(|&&top| top <= height).count();
        (self.value(0.0, 1.0) * remaining as f64 <= 1.0).then_some((id, tops.len()))
    }

    fn deposit(&mut self, particle: &Particle, id: SurfaceId, sharing: usize) {
        let Some(pile) = self.piles.get_mut(&id) else { return };
        let center = pile.cell_at(particle.position.x) as i64;
        // Flakes are split between stacked surfaces, so each one counts for more and all fill at the same pace.
        let area = particle.radius * particle.radius * 3.4 * sharing.min(6) as f64;
        const REACH: i64 = 9;
        let cell = pile.cell_width();
        for offset in -REACH..=REACH {
            let index = center + offset;
            let weight = (REACH + 1 - offset.abs()) as f64 / ((REACH + 1) * (REACH + 1)) as f64;
            let amount = area * weight / cell;
            if index < 0 || index >= pile.depths.len() as i64 {
                pile.overflow += amount * cell;
                continue;
            }
            let i = index as usize;
            let room = (1.0 - pile.depths[i] / pile.capacity[i].max(0.01)).max(0.0);
            pile.depths[i] += (amount * (room * 2.0).min(1.0)).min((pile.capacity[i] - pile.depths[i]).max(0.0));
            pile.overflow += amount * cell * (1.0 - (room * 2.0).min(1.0));
        }
        pile.revision += 1;

        // What no longer fits rolls off the nearer end and falls.
        if pile.overflow > 50.0 {
            pile.overflow = 0.0;
            let surface = &pile.surface;
            let goes_left = particle.position.x - surface.left < surface.width() * 0.5;
            let (edge, side) = if goes_left { (surface.left, -1.0) } else { (surface.right, 1.0) };
            if surface.kind != Kind::Ground && surface.is_visible(edge) {
                let y = surface.y;
                self.drop_clump(pt(edge + side * 4.0, y), pt(side * 22.0, 0.0), None, None);
            }
        }
    }

    fn drop_clump(&mut self, position: Point, velocity: Point, radius: Option<f64>, origin: Option<SurfaceId>) {
        if self.clump_count >= MAX_CLUMPS {
            return;
        }
        self.clump_count += 1;
        let radius = radius.unwrap_or_else(|| self.value(1.8, 3.8));
        self.particles.push(Particle { position, velocity, radius, is_clump: true, phase: 0.0, origin });
    }

    fn value(&mut self, lower: f64, upper: f64) -> f64 {
        self.random.value(lower, upper)
    }

    fn new_id(&mut self) -> u32 {
        self.next_id += 1;
        self.next_id
    }
}

/// SplitMix64, so that tests repeat exactly.
pub struct Random(pub u64);

impl Random {
    fn next(&mut self) -> u64 {
        self.0 = self.0.wrapping_add(0x9E37_79B9_7F4A_7C15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
        z ^ (z >> 31)
    }

    pub fn value(&mut self, lower: f64, upper: f64) -> f64 {
        lower + (upper - lower) * ((self.next() >> 11) as f64 / (1u64 << 53) as f64)
    }

    pub fn index(&mut self, count: usize) -> usize {
        (self.next() % count.max(1) as u64) as usize
    }

    pub fn pick<'a, T: ?Sized>(&mut self, items: &[&'a T]) -> &'a T {
        items[self.index(items.len())]
    }
}
