use super::{
    voice::{Moment, Tone},
    Simulation, Snowman, Surface,
};
use crate::geometry::{pt, Point};

/// A picture the user added, as the simulation sees it.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Character {
    pub id: String,
    pub width: f64,
    pub height: f64,
    pub name: String,
    pub tone: Tone,
    /// Written by the user. If there are any, it says nothing else.
    pub lines: Vec<String>,
}

const WALKING_SPEED: f64 = 34.0;
/// How long a character stays with a window on another virtual desktop before it comes back by itself.
const PATIENCE: f64 = 1.5;

/// Characters share everything with snowmen except that they walk about and never break.
impl Simulation {
    /// Adds newly chosen characters, which drop in from the sky, and drops those no longer wanted.
    pub(super) fn update_characters(&mut self, dt: f64) {
        let wanted = self.characters.clone();
        self.snowmen.retain(|s| s.character.as_ref().is_none_or(|c| wanted.iter().any(|w| w.id == c.id)));
        for (order, character) in wanted.into_iter().enumerate() {
            let found = self.snowmen.iter().position(|s| s.character.as_ref().is_some_and(|c| c.id == character.id));
            let Some(index) = found else {
                let mut new = Snowman::new(self.new_id(), self.entrance(order), character.width / 2.0);
                new.character = Some(character);
                new.say(&new.line(Moment::Arrival, &mut self.random));
                self.snowmen.push(new);
                continue;
            };
            let held = self.held_snowman;
            let snowman = &mut self.snowmen[index];
            if let Some(base) = snowman.base {
                snowman.radius *= character.width / 2.0 / base;
                snowman.base = Some(character.width / 2.0);
            } else {
                snowman.radius = character.width / 2.0;
            }
            snowman.character = Some(character);
            snowman.stun = (snowman.stun - dt).max(0.0);
            if held == Some(snowman.id) || !snowman.support.is_some_and(|id| self.away.contains(&id)) {
                snowman.away_time = 0.0;
                continue;
            }
            snowman.away_time += dt;
            if snowman.away_time > PATIENCE {
                let entrance = self.entrance(order);
                let snowman = &mut self.snowmen[index];
                snowman.support = None;
                snowman.velocity = Point::default();
                snowman.position = entrance;
            }
        }
    }

    fn entrance(&mut self, order: usize) -> Point {
        pt(self.width * self.value(0.12, 0.88), self.height + 20.0 + order as f64 * 160.0)
    }

    /// Strolls along a surface, resting now and then and turning back where it ends or a window covers it.
    pub(super) fn walk(&mut self, snowman: &mut Snowman, surface: &Surface, dt: f64) {
        if snowman.speech.is_some() || snowman.is_listening || snowman.cheer > 0.0 || snowman.stun > 0.0 {
            snowman.pace = 0.0;
            snowman.mood_time = snowman.mood_time.min(1.0);
            return;
        }
        snowman.mood_time -= dt;
        if snowman.mood_time <= 0.0 {
            let rests = snowman.pace != 0.0;
            let side = if self.value(0.0, 1.0) < 0.5 { -1.0 } else { 1.0 };
            snowman.pace = if rests { 0.0 } else { side * self.value(0.7, 1.2) };
            snowman.mood_time = if rests { self.value(2.0, 6.0) } else { self.value(3.0, 9.0) };
        }
        if snowman.pace == 0.0 {
            return;
        }
        let margin = (snowman.radius * 0.7).min(surface.width() / 2.0);
        let can_stand = |x: f64| x >= surface.left + margin && x <= surface.right - margin && surface.is_visible(x);
        let x = snowman.position.x;
        let next = x + snowman.pace * WALKING_SPEED * dt;
        let ahead = next + snowman.pace.signum() * snowman.radius * 0.5;
        if can_stand(next) && (surface.is_visible(ahead) || !surface.is_visible(x)) {
            snowman.position.x = next;
            snowman.facing = snowman.pace.signum();
        } else if can_stand(x - snowman.pace * 4.0) {
            snowman.pace = -snowman.pace;
        } else {
            // Too narrow to walk on, or dropped right at the edge: edge back toward the middle.
            let distance = (surface.left + surface.right) / 2.0 - x;
            if distance.abs() > 2.0 {
                snowman.position.x += distance.signum() * WALKING_SPEED * 0.5 * dt;
            } else {
                snowman.pace = 0.0;
            }
        }
    }
}
