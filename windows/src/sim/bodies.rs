use super::{lines, voice::Moment, Character, Kind, Simulation, SurfaceId};
use crate::geometry::{pt, Point, Rect};
use std::collections::BTreeSet;

const MAX_BALLS: usize = 12;
pub(super) const MAX_SNOWMEN: usize = 8;
const BALL_GRAVITY: f64 = 1440.0;
/// Impact speeds that break a ball or a snowman: roughly a 200 point drop.
const BREAKING_SPEED: f64 = 760.0;
const MAX_THROW: f64 = 2000.0;

/// A ball rolled out of settled snow. It grows by picking up what it rolls over.
#[derive(Clone, Debug)]
pub struct Ball {
    pub id: u32,
    pub position: Point,
    pub radius: f64,
    pub velocity: Point,
    pub rotation: f64,
    /// The surface it rests on, or none while it falls, is carried or sits on another ball.
    pub support: Option<SurfaceId>,
    /// The ball it is stacked on.
    pub rests_on: Option<u32>,
    /// A surface it was thrown from, which it falls past.
    pub passing: Option<SurfaceId>,
    pub idle_time: f64,
}

impl Ball {
    pub fn new(id: u32, position: Point, radius: f64) -> Self {
        Ball {
            id,
            position,
            radius,
            velocity: Point::default(),
            rotation: 0.0,
            support: None,
            rests_on: None,
            passing: None,
            idle_time: 0.0,
        }
    }

    /// No size of its own to stop at: only the screen it has to fit on.
    pub(super) fn gain(&mut self, area: f64, limit: f64) {
        let pi = std::f64::consts::PI;
        self.radius = ((self.radius * self.radius * pi + area) / pi).sqrt().min(self.radius.max(limit));
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct Speech {
    pub text: String,
    pub remaining: f64,
}

/// Three stacked balls come to life. Also stands in for characters the user added.
#[derive(Clone, Debug)]
pub struct Snowman {
    pub id: u32,
    /// Bottom center.
    pub position: Point,
    /// Radius of the lowest ball; everything else is proportional to it. Half the width of a character.
    pub radius: f64,
    pub velocity: Point,
    pub support: Option<SurfaceId>,
    pub passing: Option<SurfaceId>,
    pub age: f64,
    /// -1 looks left, 1 looks right.
    pub facing: f64,
    pub speech: Option<Speech>,
    pub(super) last_line: String,
    pub is_listening: bool,
    /// Time left hopping for joy after a chat.
    pub cheer: f64,
    pub character: Option<Character>,
    /// Walking speed and direction of a character; zero while it rests.
    pub pace: f64,
    pub(super) mood_time: f64,
    /// Time left sitting in the snow after a hard landing.
    pub stun: f64,
    pub(super) away_time: f64,
    /// Its own radius while it is a giant or shrinks back; `radius` is then the size it has grown to.
    pub base: Option<f64>,
    /// Time left as a giant.
    pub giant_time: f64,
    /// Quick clicks in a row, and its age at the last one.
    pub(super) taps: u32,
    pub(super) last_tap: f64,
}

impl Snowman {
    pub const CHEER: f64 = 1.8;
    pub const STUN: f64 = 1.1;

    pub fn new(id: u32, position: Point, radius: f64) -> Self {
        Snowman {
            id,
            position,
            radius,
            velocity: Point::default(),
            support: None,
            passing: None,
            age: 0.0,
            facing: 0.0,
            speech: None,
            last_line: String::new(),
            is_listening: false,
            cheer: 0.0,
            character: None,
            pace: 0.0,
            mood_time: 1.0,
            stun: 0.0,
            away_time: 0.0,
            base: None,
            giant_time: 0.0,
            taps: 0,
            last_tap: -1.0,
        }
    }

    pub fn is_giant(&self) -> bool {
        self.base.is_some()
    }

    /// How much bigger than its own size it is now.
    pub fn scale(&self) -> f64 {
        self.base.map_or(1.0, |base| self.radius / base)
    }

    pub fn height(&self) -> f64 {
        self.character.as_ref().map_or(self.radius * 4.1, |c| c.height * self.scale())
    }

    fn contains(&self, p: Point) -> bool {
        (p.x - self.position.x).abs() <= self.radius
            && p.y >= self.position.y - 2.0
            && p.y <= self.position.y + self.height()
    }

    pub fn say(&mut self, text: &str) {
        self.last_line = text.into();
        self.speech = Some(Speech { text: text.into(), remaining: 1.8 + text.chars().count() as f64 * 0.09 });
    }
}

/// Rolling, stacking, throwing and breaking snowballs, and the snowmen they become.
impl Simulation {
    /// Whether a press here would pick something up or start a ball from settled snow.
    pub fn can_grab(&self, point: Point) -> bool {
        self.gift_at(point).is_some()
            || self.snowman_at(point).is_some()
            || self.ball_at(point).is_some()
            || self.rollable_pile(point).is_some()
    }

    fn snowman_at(&self, point: Point) -> Option<usize> {
        self.snowmen.iter().rposition(|s| s.contains(point) && !self.is_hidden(s.support, point))
    }

    fn ball_at(&self, point: Point) -> Option<usize> {
        self.balls.iter().rposition(|b| {
            (b.position.x - point.x).hypot(b.position.y - point.y) <= b.radius + 3.0
                && !self.is_hidden(self.base(b), point)
        })
    }

    /// The surface under a ball, or under the stack it is part of.
    pub fn base(&self, ball: &Ball) -> Option<SurfaceId> {
        let mut current = ball;
        for _ in 0..3 {
            match self.balls.iter().find(|b| Some(b.id) == current.rests_on) {
                Some(lower) => current = lower,
                None => break,
            }
        }
        current.support
    }

    /// Windows in front of something standing on a surface. Things dropped or thrown fall in front of them all.
    pub fn cover(&self, support: Option<SurfaceId>) -> &[Rect] {
        support.and_then(|id| self.piles.get(&id)).map_or(&[], |pile| &pile.surface.cover)
    }

    pub fn is_away(&self, support: Option<SurfaceId>) -> bool {
        support.is_some_and(|id| self.away.contains(&id))
    }

    /// Whether a window is in front of this point of something standing on a surface.
    pub(super) fn is_hidden(&self, support: Option<SurfaceId>, point: Point) -> bool {
        self.is_away(support) || self.cover(support).iter().any(|w| w.contains(point))
    }

    fn balls_on(&self, id: SurfaceId) -> BTreeSet<u32> {
        self.balls.iter().filter(|b| self.base(b) == Some(id)).map(|b| b.id).collect()
    }

    pub(super) fn remove_bodies(&mut self, id: SurfaceId) {
        let removed = self.balls_on(id);
        let (held_ball, held_snowman) = (self.held_ball, self.held_snowman);
        self.balls.retain(|b| !removed.contains(&b.id) || held_ball == Some(b.id));
        self.snowmen.retain(|s| s.support != Some(id) || held_snowman == Some(s.id));
        self.gifts.retain(|g| g.support != Some(id));
    }

    /// Keeps things in place on a window that moved while it was out of sight.
    pub(super) fn move_bodies(&mut self, id: SurfaceId, distance: f64) {
        if distance == 0.0 {
            return;
        }
        let moved = self.balls_on(id);
        self.balls.iter_mut().filter(|b| moved.contains(&b.id)).for_each(|b| b.position.x += distance);
        self.snowmen.iter_mut().filter(|s| s.support == Some(id)).for_each(|s| s.position.x += distance);
        self.gifts.iter_mut().filter(|g| g.support == Some(id)).for_each(|g| g.position.x += distance);
    }

    fn rollable_pile(&self, point: Point) -> Option<SurfaceId> {
        self.piles
            .iter()
            .find(|(_, pile)| {
                let surface = &pile.surface;
                if !surface.spans(point.x) || !surface.is_visible(point.x) {
                    return false;
                }
                let depth = pile.depths[pile.cell_at(point.x)];
                let height = point.y - surface.y;
                // A window's edge is where it is resized and the taskbar takes clicks, so leave those alone.
                let lowest = if matches!(surface.kind, Kind::Window | Kind::Taskbar) { 4.0 } else { -4.0 };
                depth > 1.0 && height >= lowest && height <= depth.max(6.0) + 5.0
            })
            .map(|(id, _)| *id)
    }

    fn grab(&mut self, point: Point) {
        if let Some(index) = self.gift_at(point) {
            self.gifts[index].opening = Some(0.0);
            return;
        }
        if let Some(index) = self.snowman_at(point) {
            if self.tap(index) {
                return;
            }
            let snowman = &mut self.snowmen[index];
            if snowman.is_giant() {
                // Far too heavy to lift.
                snowman.say(&snowman.line(Moment::Heavy, &mut self.random));
                return;
            }
            self.held_snowman = Some(snowman.id);
            self.grab_offset = pt(snowman.position.x - point.x, snowman.position.y - point.y);
            snowman.support = None;
            if snowman.taps <= 1 {
                snowman.say(&snowman.line(Moment::Lifted, &mut self.random));
            }
            return;
        }
        if let Some(index) = self.ball_at(point) {
            let ball = &mut self.balls[index];
            self.held_ball = Some(ball.id);
            ball.rests_on = None;
            self.grab_offset = pt(ball.position.x - point.x, ball.position.y - point.y);
            return;
        }
        let Some(id) = self.rollable_pile(point) else { return };
        if self.balls.len() >= MAX_BALLS {
            self.balls.remove(0);
        }
        let mut ball = Ball::new(self.new_id(), pt(point.x, self.piles[&id].surface.y + 5.0), 5.0);
        ball.support = Some(id);
        self.held_ball = Some(ball.id);
        self.balls.push(ball);
        self.grab_offset = Point::default();
    }

    fn release(&mut self) {
        if let Some(index) = self.balls.iter().position(|b| Some(b.id) == self.held_ball) {
            let ball = &self.balls[index];
            if ball.support.is_none() && ball.velocity.x.hypot(ball.velocity.y) < 450.0 {
                if let Some(lower) = self.stack_target(ball, 1.1) {
                    // Let go above another ball: settle onto it rather than just missing.
                    let shift = (self.balls[lower].position.x - ball.position.x) * 0.8;
                    self.balls[index].position.x += shift;
                    self.balls[index].velocity = Point::default();
                }
            }
        }
        self.held_ball = None;
        self.held_snowman = None;
    }

    pub(super) fn update_bodies(&mut self, dt: f64) {
        let is_pressed = self.pointer.is_some_and(|p| p.is_pressed);
        if let Some(pointer) = self.pointer.filter(|_| is_pressed && !self.was_pressed) {
            self.grab(pointer.position);
        }
        if !is_pressed && self.was_pressed {
            self.release();
        }
        self.was_pressed = is_pressed;

        self.update_balls(dt);
        self.separate_balls();
        self.bring_stacks_to_life();
        self.update_gifts(dt);
        self.update_characters(dt);
        self.update_giants(dt);
        self.update_snowmen(dt);
        // Only those in plain sight and standing still chat, so nobody seems to talk to thin air.
        let busy: BTreeSet<u32> = self
            .snowmen
            .iter()
            .filter(|s| {
                let head = pt(s.position.x, s.position.y + s.height() * 0.85);
                Some(s.id) == self.held_snowman || s.support.is_none() || self.is_hidden(s.support, head)
            })
            .map(|s| s.id)
            .collect();
        self.chat.update(dt, &mut self.snowmen, &busy, &mut self.random);
    }

    fn update_balls(&mut self, dt: f64) {
        let mut broken = BTreeSet::new();
        for index in 0..self.balls.len() {
            let mut ball = self.balls[index].clone();
            let is_held = self.held_ball == Some(ball.id);
            if !is_held && self.is_away(self.base(&ball)) {
                continue;
            }
            let mut impact = 0.0;
            if let Some(pointer) = self.pointer.filter(|_| is_held) {
                self.drag(&mut ball, pointer.position, dt);
            } else if let Some(lower_id) = ball.rests_on {
                match self.balls.iter().find(|b| b.id == lower_id && self.held_ball != Some(lower_id)) {
                    Some(lower) => {
                        ball.position.x = lower.position.x + (ball.position.x - lower.position.x) * (-8.0 * dt).exp();
                        ball.position.y = lower.position.y + (lower.radius + ball.radius) * 0.9;
                    }
                    None => {
                        ball.rests_on = None;
                        ball.velocity = Point::default();
                    }
                }
            } else if let Some((id, drift)) = ball.support.and_then(|id| self.piles.get(&id).map(|p| (id, p.drift()))) {
                ball.position.x += drift;
                ball.velocity.x *= (-1.5 * dt).exp();
                if ball.velocity.x.abs() < 4.0 {
                    ball.velocity.x = 0.0;
                }
                let distance = ball.velocity.x * dt;
                self.roll(&mut ball, distance, id);
            } else {
                ball.support = None;
                impact = self.fall(&mut ball, dt);
            }

            // A window may carry its balls off the screen; only those moving by themselves meet the wall.
            let is_carried = !is_held && ball.velocity.x == 0.0 && self.base(&ball).is_some();
            let (lowest, highest) = (ball.radius, (self.width - ball.radius).max(ball.radius));
            if !is_carried && (ball.position.x < lowest || ball.position.x > highest) {
                impact = f64::max(impact, ball.velocity.x.abs());
                ball.position.x = ball.position.x.clamp(lowest, highest);
                ball.velocity.x *= -0.35;
            }
            // Forgotten balls melt away.
            ball.idle_time = if is_held || ball.velocity.x != 0.0 { 0.0 } else { ball.idle_time + dt };
            if ball.idle_time > 240.0 {
                ball.radius -= dt * 0.5;
            }
            if impact > BREAKING_SPEED {
                broken.insert(ball.id);
                self.shatter(ball.position, ball.radius, ball.velocity);
            }
            self.balls[index] = ball;
        }
        if self.held_ball.is_some_and(|id| broken.contains(&id)) {
            self.held_ball = None;
        }
        self.balls.retain(|b| !broken.contains(&b.id) && b.radius >= 3.0 && b.position.y >= -200.0);
    }

    /// Balls on the same surface push each other along instead of overlapping.
    fn separate_balls(&mut self) {
        for first in 0..self.balls.len() {
            for second in first + 1..self.balls.len() {
                let (a, b) = (&self.balls[first], &self.balls[second]);
                if a.support.is_none() || a.support != b.support {
                    continue;
                }
                // How far apart two circles of different size stand when they touch on a flat floor.
                let gap = b.position.x - a.position.x;
                let overlap = 2.0 * (a.radius * b.radius).sqrt() - gap.abs();
                if overlap <= 0.0 {
                    continue;
                }
                let direction = if gap >= 0.0 { 1.0 } else { -1.0 };
                let share = match self.held_ball {
                    Some(id) if id == a.id => 0.0,
                    Some(id) if id == b.id => 1.0,
                    _ => 0.5,
                };
                let shared = (a.velocity.x + b.velocity.x) / 2.0;
                for (index, push) in [(first, -direction * overlap * share), (second, direction * overlap * (1.0 - share))] {
                    let is_held = self.held_ball == Some(self.balls[index].id);
                    let ball = &mut self.balls[index];
                    ball.position.x += push;
                    ball.rotation -= push / ball.radius;
                    if !is_held {
                        ball.velocity.x = shared;
                    }
                }
            }
        }
    }

    fn drag(&mut self, ball: &mut Ball, pointer: Point, dt: f64) {
        let before = ball.position;
        let target = pt(pointer.x + self.grab_offset.x, pointer.y + self.grab_offset.y);
        // Pulling below the edge of a window or icon takes the ball down past it. The taskbar and ground are solid.
        let opened: Vec<SurfaceId> = self
            .piles
            .values()
            .map(|p| &p.surface)
            .filter(|s| !matches!(s.kind, Kind::Taskbar | Kind::Ground) && pointer.y < s.y - 14.0)
            .map(|s| s.id)
            .collect();
        let floor = ball.support.filter(|id| !opened.contains(id)).and_then(|id| Some((id, self.piles.get(&id)?.surface.y)));
        match floor.filter(|(_, y)| target.y < y + ball.radius + 22.0) {
            Some((id, _)) => {
                let step = (target.x - ball.position.x).clamp(-9000.0 * dt, 9000.0 * dt);
                self.roll(ball, step, id);
            }
            None => {
                ball.support = None;
                let pull = 1.0 - (-60.0 * dt).exp();
                ball.position.x += (target.x - ball.position.x) * pull;
                ball.position.y += (target.y - ball.position.y) * pull;
                let (bottom, previous) = (ball.position.y - ball.radius, before.y - ball.radius);
                if let Some(id) = self.support(ball.position.x, bottom, previous, &opened) {
                    self.rest(ball, id);
                }
            }
        }
        ball.velocity = smoothed(ball.velocity, before, ball.position, dt);
    }

    /// Turns the ball and packs the snow under it onto it, leaving a track behind.
    fn roll(&mut self, ball: &mut Ball, distance: f64, id: SurfaceId) {
        let Some(pile) = self.piles.get_mut(&id) else { return };
        let from = ball.position.x;
        ball.position.x += distance;
        ball.rotation -= distance / ball.radius;
        if !pile.surface.spans(ball.position.x) {
            ball.support = None;
            ball.velocity.y = 0.0;
            return;
        }
        if distance.abs() > 0.1 {
            let reach = (ball.radius * 0.4).max(4.0);
            let first = pile.cell_at(from.min(ball.position.x) - reach);
            let last = pile.cell_at(from.max(ball.position.x) + reach);
            let cell = pile.cell_width();
            let mut picked = 0.0;
            for depth in pile.depths[first..=last].iter_mut().filter(|d| **d > 0.3) {
                let taken = *depth * 0.6;
                *depth -= taken;
                picked += taken * cell;
            }
            if picked > 0.0 {
                pile.revision += 1;
                let y = pile.surface.y;
                let biggest = self.biggest_ball();
                if ball.radius < biggest {
                    ball.gain(picked * 0.7, biggest);
                } else if picked > 12.0 {
                    // As big as the screen allows: it ploughs the snow out of the way instead.
                    let ahead = distance.signum();
                    let velocity = pt(ahead * self.value(60.0, 220.0), self.value(90.0, 240.0));
                    self.drop_clump(pt(ball.position.x + ahead * ball.radius * 0.7, y + 8.0), velocity, None, None);
                }
            }
        }
        self.rest(ball, id);
    }

    /// A ball any bigger would no longer fit between the floor and the top of the screen.
    pub fn biggest_ball(&self) -> f64 {
        (self.width.min(self.height) / 2.0).max(10.0)
    }

    fn rest(&self, ball: &mut Ball, id: SurfaceId) {
        let Some(pile) = self.piles.get(&id) else { return };
        ball.support = Some(id);
        ball.passing = None;
        ball.position.y = pile.floor(ball.position.x) + ball.radius;
    }

    /// Returns the speed of an impact, or zero while still in the air.
    fn fall(&mut self, ball: &mut Ball, dt: f64) -> f64 {
        let previous_bottom = ball.position.y - ball.radius;
        ball.velocity.y = (ball.velocity.y - BALL_GRAVITY * dt).max(-2400.0);
        ball.position.x += ball.velocity.x * dt;
        ball.position.y += ball.velocity.y * dt;
        ball.rotation -= ball.velocity.x * dt / ball.radius;
        let impact = -ball.velocity.y;

        if impact > 0.0 {
            if let Some(index) = self.stack_target(ball, 0.75) {
                let lower = &mut self.balls[index];
                if ball.position.y - ball.radius <= lower.position.y + lower.radius * 0.8 {
                    ball.velocity = Point::default();
                    if impact <= BREAKING_SPEED {
                        ball.rests_on = Some(lower.id);
                        ball.passing = None;
                        lower.velocity.x = 0.0;
                    }
                    return impact;
                }
            }
        }
        let passing: Vec<SurfaceId> = ball.passing.into_iter().collect();
        let Some(id) = self.support(ball.position.x, ball.position.y - ball.radius, previous_bottom, &passing) else {
            return 0.0;
        };
        self.rest(ball, id);
        if impact <= 260.0 {
            ball.velocity.y = 0.0;
            return impact;
        }
        for _ in 0..((impact / 90.0) as usize).min(8) {
            let x = ball.position.x + self.value(-ball.radius, ball.radius);
            let velocity = pt(self.value(-130.0, 130.0), self.value(60.0, 190.0));
            self.drop_clump(pt(x, ball.position.y - ball.radius + 5.0), velocity, None, None);
        }
        ball.velocity.y = impact * 0.18;
        ball.support = None;
        ball.position.y += 0.5;
        impact
    }

    /// The top of a stack this ball is above and could rest on.
    fn stack_target(&self, ball: &Ball, tolerance: f64) -> Option<usize> {
        (0..self.balls.len())
            .filter(|&index| {
                let lower = &self.balls[index];
                lower.id != ball.id
                    && self.held_ball != Some(lower.id)
                    && (lower.support.is_some() || lower.rests_on.is_some())
                    && !self.is_hidden(self.base(lower), lower.position)
                    && ball.radius <= lower.radius * 1.5
                    && (lower.position.x - ball.position.x).abs() < lower.radius * tolerance
                    && ball.position.y > lower.position.y + lower.radius * 0.35
                    && !self.balls.iter().any(|b| b.rests_on == Some(lower.id))
            })
            .max_by(|&a, &b| self.balls[a].position.y.total_cmp(&self.balls[b].position.y))
    }

    pub(super) fn support(&self, x: f64, bottom: f64, previous_bottom: f64, passing: &[SurfaceId]) -> Option<SurfaceId> {
        self.piles
            .iter()
            .filter(|(id, pile)| !passing.contains(id) && pile.surface.spans(x) && pile.surface.is_visible(x))
            .map(|(id, pile)| (*id, pile.floor(x)))
            .filter(|(_, floor)| bottom <= *floor && previous_bottom >= floor - 1.0)
            .max_by(|a, b| a.1.total_cmp(&b.1))
            .map(|(id, _)| id)
    }

    /// Bursts into loose snow, which lands and settles like any other.
    fn shatter(&mut self, position: Point, radius: f64, velocity: Point) {
        for _ in 0..(12.0 + radius * 0.9) as usize {
            let angle = self.value(0.0, std::f64::consts::TAU);
            let distance = radius * self.value(0.0, 0.9);
            let burst = self.value(60.0, 330.0);
            let size = self.value(2.0, 3.0 + radius * 0.09);
            self.drop_clump(
                pt(position.x + angle.cos() * distance, position.y + angle.sin() * distance),
                pt(angle.cos() * burst + velocity.x * 0.3, angle.sin().abs() * burst + 40.0),
                Some(size),
                None,
            );
        }
    }

    fn bring_stacks_to_life(&mut self) {
        let find = |id: Option<u32>| self.balls.iter().find(|b| Some(b.id) == id);
        let stack = self.balls.iter().find_map(|top| {
            let middle = find(top.rests_on)?;
            let bottom = find(middle.rests_on)?;
            let id = bottom.support?;
            let floor = self.piles.get(&id)?.floor(bottom.position.x);
            let radius = bottom.radius.max(middle.radius).max(top.radius);
            Some(([top.id, middle.id, bottom.id], pt(bottom.position.x, floor), radius, id))
        });
        let Some((parts, position, radius, support)) = stack else { return };
        self.balls.retain(|b| !parts.contains(&b.id));
        let mut snowman = Snowman::new(self.new_id(), position, radius);
        snowman.support = Some(support);
        snowman.say(self.random.pick(lines::BIRTHS));
        self.welcome(snowman);
    }

    /// Adds a snowman in a burst of snow. The oldest makes room if there are too many.
    pub(super) fn welcome(&mut self, snowman: Snowman) {
        if self.snowmen.iter().filter(|s| s.character.is_none()).count() >= MAX_SNOWMEN {
            let held = self.held_snowman;
            if let Some(oldest) =
                self.snowmen.iter().position(|s| s.character.is_none() && held != Some(s.id) && !s.is_giant())
            {
                self.snowmen.remove(oldest);
            }
        }
        self.chat.snowman_arrived(snowman.id);
        let center = pt(snowman.position.x, snowman.position.y + snowman.height() * 0.5);
        self.snowmen.push(snowman);
        for step in 0..26 {
            let angle = step as f64 / 26.0 * std::f64::consts::TAU;
            let velocity = pt(angle.cos() * self.value(140.0, 260.0), angle.sin() * 200.0 + 160.0);
            let radius = self.value(1.5, 3.0);
            self.drop_clump(center, velocity, Some(radius), None);
        }
    }

    fn update_snowmen(&mut self, dt: f64) {
        let mut broken = BTreeSet::new();
        for index in 0..self.snowmen.len() {
            let mut snowman = self.snowmen[index].clone();
            let is_held = self.held_snowman == Some(snowman.id);
            if !is_held && self.is_away(snowman.support) {
                continue;
            }
            let is_character = snowman.character.is_some();
            let mut impact = 0.0;
            snowman.age += dt;
            snowman.cheer = (snowman.cheer - dt).max(0.0);
            let before = snowman.position;
            let ground = snowman.support.and_then(|id| self.piles.get(&id)).filter(|p| {
                snowman.position.x >= p.surface.left - 1.0 && snowman.position.x <= p.surface.right + 1.0
            });
            if let Some(pointer) = self.pointer.filter(|_| is_held) {
                let pull = 1.0 - (-50.0 * dt).exp();
                snowman.position.x += (pointer.position.x + self.grab_offset.x - before.x) * pull;
                snowman.position.y = (before.y + (pointer.position.y + self.grab_offset.y - before.y) * pull).max(0.0);
                snowman.velocity = smoothed(snowman.velocity, before, snowman.position, dt);
            } else if let Some(pile) = ground {
                snowman.position.x += pile.drift();
                if is_character {
                    let surface = pile.surface.clone();
                    self.walk(&mut snowman, &surface, dt);
                }
                let id = snowman.support.unwrap_or_default();
                snowman.position.y = self.piles[&id].floor(snowman.position.x);
                snowman.velocity = Point::default();
            } else {
                snowman.support = None;
                let fastest = if is_character { -1000.0 } else { -2400.0 };
                snowman.velocity.y = (snowman.velocity.y - BALL_GRAVITY * dt).max(fastest);
                snowman.position.x += snowman.velocity.x * dt;
                snowman.position.y += snowman.velocity.y * dt;
                let passing: Vec<SurfaceId> = snowman.passing.into_iter().collect();
                let landing = self.support(snowman.position.x, snowman.position.y, before.y, &passing);
                if let Some(id) = landing.filter(|_| snowman.velocity.y <= 0.0) {
                    impact = -snowman.velocity.y;
                    snowman.support = Some(id);
                    snowman.passing = None;
                    snowman.velocity = Point::default();
                    // One that just hopped out of a present is still introducing itself.
                    if impact > 150.0 && snowman.age > 1.0 {
                        snowman.say(&snowman.line(Moment::Landed, &mut self.random));
                    }
                    if is_character && impact > 400.0 {
                        self.plop(&mut snowman);
                    }
                }
            }
            let (lowest, highest) = (snowman.radius, (self.width - snowman.radius).max(snowman.radius));
            if snowman.support.is_none() && (snowman.position.x < lowest || snowman.position.x > highest) {
                impact = f64::max(impact, snowman.velocity.x.abs());
                snowman.position.x = snowman.position.x.clamp(lowest, highest);
                snowman.velocity.x *= -0.3;
            }
            if impact > BREAKING_SPEED && !is_character && !snowman.is_giant() {
                broken.insert(snowman.id);
                for (height, scale) in [(1.0, 1.0), (2.46, 0.74), (3.56, 0.54)] {
                    let center = pt(snowman.position.x, snowman.position.y + snowman.radius * height);
                    self.shatter(center, snowman.radius * scale, snowman.velocity);
                }
            }
            self.snowmen[index] = snowman;
        }
        if self.held_snowman.is_some_and(|id| broken.contains(&id)) {
            self.held_snowman = None;
        }
        self.snowmen.retain(|s| !broken.contains(&s.id) && s.position.y >= -400.0);
    }

    /// A character lands on its bottom and snow puffs up around it.
    fn plop(&mut self, snowman: &mut Snowman) {
        snowman.stun = Snowman::STUN;
        for _ in 0..14 {
            let side = if self.value(0.0, 1.0) < 0.5 { -1.0 } else { 1.0 };
            let spot = pt(snowman.position.x + side * snowman.radius * self.value(0.3, 1.0), snowman.position.y + 8.0);
            let velocity = pt(side * self.value(40.0, 190.0), self.value(90.0, 260.0));
            let radius = self.value(1.5, 3.4);
            self.drop_clump(spot, velocity, Some(radius), None);
        }
    }

    /// Lets whatever stands on a surface fall past it.
    pub(super) fn release_bodies(&mut self, id: SurfaceId) {
        let (held_ball, held_snowman) = (self.held_ball, self.held_snowman);
        for ball in self.balls.iter_mut().filter(|b| b.support == Some(id) && held_ball != Some(b.id)) {
            (ball.support, ball.passing, ball.velocity) = (None, Some(id), Point::default());
        }
        for snowman in self.snowmen.iter_mut().filter(|s| s.support == Some(id) && held_snowman != Some(s.id)) {
            (snowman.support, snowman.passing, snowman.velocity) = (None, Some(id), Point::default());
        }
        for gift in self.gifts.iter_mut().filter(|g| g.support == Some(id)) {
            (gift.support, gift.passing) = (None, Some(id));
        }
    }

    /// A hard shake throws off whatever stands on the window, too.
    pub(super) fn toss_bodies(&mut self, id: SurfaceId, direction: f64) {
        let random = &mut self.random;
        let held = self.held_ball;
        for ball in self.balls.iter_mut().filter(|b| b.support == Some(id) && held != Some(b.id)) {
            (ball.support, ball.passing) = (None, Some(id));
            ball.velocity = pt(direction * random.value(120.0, 380.0), random.value(160.0, 330.0));
        }
        for snowman in self.snowmen.iter_mut().filter(|s| s.support == Some(id) && !s.is_giant()) {
            (snowman.support, snowman.passing) = (None, Some(id));
            snowman.velocity = pt(direction * random.value(80.0, 260.0), random.value(200.0, 340.0));
            snowman.say(&snowman.line(Moment::Tossed, random));
        }
        for gift in self.gifts.iter_mut().filter(|g| g.support == Some(id)) {
            (gift.support, gift.passing) = (None, Some(id));
            gift.velocity = pt(direction * random.value(80.0, 260.0), random.value(200.0, 340.0));
        }
    }
}

fn smoothed(velocity: Point, from: Point, to: Point, dt: f64) -> Point {
    let blend = (dt * 14.0).min(1.0);
    let mix = |old: f64, distance: f64| (old + (distance / dt - old) * blend).clamp(-MAX_THROW, MAX_THROW);
    pt(mix(velocity.x, to.x - from.x), mix(velocity.y, to.y - from.y))
}
