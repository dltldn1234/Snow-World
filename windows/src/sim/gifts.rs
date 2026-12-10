use super::{lines, Simulation, Snowman, SurfaceId};
use crate::geometry::{pt, Point, Rect};

pub const MAX_GIFTS: usize = 6;

/// A present from Santa. It floats down on a parachute and waits to be opened.
#[derive(Clone, Debug)]
pub struct Gift {
    pub id: u32,
    /// Bottom center.
    pub position: Point,
    pub velocity: Point,
    pub support: Option<SurfaceId>,
    pub passing: Option<SurfaceId>,
    pub age: f64,
    /// Folded up on the first landing.
    pub has_parachute: bool,
    pub landed_time: f64,
    /// Time since it was clicked.
    pub opening: Option<f64>,
}

impl Gift {
    pub const SIZE: f64 = 46.0;
    /// How long it rattles before the lid comes off, and how long the empty box stays after that.
    pub const RATTLE: f64 = 0.6;
    pub const FAREWELL: f64 = 1.3;

    fn contains(&self, p: Point) -> bool {
        (p.x - self.position.x).abs() <= Self::SIZE / 2.0 + 3.0
            && p.y >= self.position.y - 2.0
            && p.y <= self.position.y + Self::SIZE + 3.0
    }
}

impl Simulation {
    /// Drops a present unless it would fall unseen, land nowhere or add to too many unopened ones.
    pub fn drop_gift(&mut self, point: Point) -> bool {
        let half = Gift::SIZE / 2.0;
        let space = Rect::new(point.x - half, point.y, half * 2.0, Gift::SIZE);
        let has_floor = self.piles.values().any(|pile| {
            let s = &pile.surface;
            s.left <= point.x - half && s.right >= point.x + half && s.is_visible(point.x) && s.y < point.y
        });
        if !self.accumulates
            || self.gifts.len() >= MAX_GIFTS
            || point.x <= Gift::SIZE
            || point.x >= self.width - Gift::SIZE
            || self.windows.iter().any(|w| w.intersects(&space))
            || !has_floor
        {
            return false;
        }
        let id = self.new_id();
        self.gifts.push(Gift {
            id,
            position: point,
            velocity: Point::default(),
            support: None,
            passing: None,
            age: 0.0,
            has_parachute: true,
            landed_time: 0.0,
            opening: None,
        });
        true
    }

    /// The closed present under a point. One still in the air cannot be opened.
    pub fn gift_at(&self, point: Point) -> Option<usize> {
        self.gifts.iter().rposition(|g| {
            g.support.is_some() && g.opening.is_none() && g.contains(point) && !self.is_hidden(g.support, point)
        })
    }

    /// Windows in front of a present. In the air it stays behind all of them, like Santa.
    pub fn gift_cover(&self, gift: &Gift) -> &[Rect] {
        if gift.support.is_none() { &self.windows } else { self.cover(gift.support) }
    }

    pub(super) fn update_gifts(&mut self, dt: f64) {
        let mut opened = vec![];
        for index in 0..self.gifts.len() {
            let mut gift = self.gifts[index].clone();
            if self.is_away(gift.support) {
                continue;
            }
            gift.age += dt;
            if let Some(time) = gift.opening {
                gift.opening = Some(time + dt);
                if time < Gift::RATTLE && time + dt >= Gift::RATTLE {
                    opened.push(gift.position);
                }
            }
            let pile = gift.support.and_then(|id| self.piles.get(&id));
            match pile.filter(|p| gift.position.x >= p.surface.left - 1.0 && gift.position.x <= p.surface.right + 1.0) {
                Some(pile) => {
                    gift.landed_time += dt;
                    gift.position.x += pile.drift();
                    gift.position.y = pile.floor(gift.position.x);
                }
                None => self.fall_gift(&mut gift, dt),
            }
            self.gifts[index] = gift;
        }
        self.gifts
            .retain(|g| g.position.y >= -200.0 && g.opening.is_none_or(|time| time <= Gift::RATTLE + Gift::FAREWELL));
        for position in opened {
            // A snowman jumps out of the box.
            let radius = self.value(20.0, 27.0);
            let mut snowman = Snowman::new(self.new_id(), pt(position.x, position.y + 6.0), radius);
            snowman.velocity.y = 360.0;
            snowman.say(self.random.pick(lines::UNWRAPPED));
            self.welcome(snowman);
        }
    }

    fn fall_gift(&mut self, gift: &mut Gift, dt: f64) {
        let before = gift.position.y;
        gift.support = None;
        if gift.has_parachute {
            gift.velocity = pt(16.0 * (gift.age * 1.8).sin(), (gift.velocity.y - 400.0 * dt).max(-135.0));
        } else {
            gift.velocity.y = (gift.velocity.y - 1440.0 * dt).max(-1200.0);
        }
        let half = Gift::SIZE / 2.0;
        gift.position.x = (gift.position.x + gift.velocity.x * dt).min(self.width - half).max(half);
        gift.position.y += gift.velocity.y * dt;
        if gift.velocity.y > 0.0 {
            return;
        }
        let passing: Vec<SurfaceId> = gift.passing.into_iter().collect();
        let Some(id) = self.support(gift.position.x, gift.position.y, before, &passing) else { return };
        for _ in 0..6 {
            let spot = pt(gift.position.x + self.value(-half, half), gift.position.y + 6.0);
            let velocity = pt(self.value(-110.0, 110.0), self.value(50.0, 150.0));
            let radius = self.value(1.5, 3.0);
            self.drop_clump(spot, velocity, Some(radius), None);
        }
        gift.support = Some(id);
        gift.passing = None;
        gift.velocity = Point::default();
        gift.has_parachute = false;
        gift.landed_time = 0.0;
    }
}
