//! Santa crosses the sky now and then, and is absent the rest of the time.

use crate::geometry::{pt, Point};
use crate::sim::Random;

pub const DURATION: f64 = 12.0;
const SPARKLE_LIFE: f64 = 2.2;
const SPARKLE_RATE: f64 = 46.0;

#[derive(Clone, Debug)]
pub struct Flight {
    pub time: f64,
    pub goes_right: bool,
    altitude: f64,
    climb: f64,
    drops: Vec<f64>,
}

pub struct Sparkle {
    pub position: Point,
    pub radius: f64,
    pub is_gold: bool,
    pub opacity: f64,
    pub glow: f64,
}

pub struct Santa {
    pub flight: Option<Flight>,
    wait: f64,
    random: Random,
}

impl Santa {
    pub fn new(seed: u64) -> Self {
        Santa { flight: None, wait: 8.0, random: Random(seed) }
    }

    pub fn start(&mut self) {
        let random = &mut self.random;
        let mut drops = vec![random.value(2.5, 5.5)];
        if random.value(0.0, 1.0) < 0.5 {
            drops.push(random.value(6.5, 9.0));
        }
        self.flight = Some(Flight {
            time: 0.0,
            goes_right: random.value(0.0, 1.0) < 0.5,
            altitude: random.value(0.13, 0.17),
            climb: random.value(0.07, 0.13),
            drops,
        });
    }

    pub fn stop(&mut self) {
        self.flight = None;
        self.wait = 8.0;
    }

    /// `drop_gift` gets a point from the bottom left and returns false if there is no good spot yet.
    pub fn update(&mut self, dt: f64, width: f64, height: f64, mut drop_gift: impl FnMut(Point) -> bool) {
        let Some(flight) = &mut self.flight else {
            self.wait -= dt;
            if self.wait <= 0.0 {
                self.start();
            }
            return;
        };
        flight.time += dt;
        // A present waits for the next clear spot if a window is in the way.
        if flight.drops.first().is_some_and(|time| flight.time >= *time)
            && flight.time < 10.2
            && drop_gift(flight.position(flight.time, width, height))
        {
            flight.drops.remove(0);
        }
        if flight.time > DURATION + SPARKLE_LIFE {
            self.flight = None;
            self.wait = self.random.value(70.0, 130.0);
        }
    }
}

impl Flight {
    /// A shallow arc that starts and ends off screen.
    pub fn position(&self, time: f64, width: f64, height: f64) -> Point {
        let progress = time / DURATION;
        let across = -0.16 + progress * 1.32;
        let arc = self.altitude
            + self.climb * (0.5 - (progress * std::f64::consts::PI).sin())
            + 0.006 * (time * 2.1).sin();
        pt(if self.goes_right { across } else { 1.0 - across } * width, (1.0 - arc) * height)
    }

    /// Nose up while climbing, down while descending. Positive is up, for a sleigh heading right.
    pub fn tilt(&self, width: f64, height: f64) -> f64 {
        let (a, b) = (self.position(self.time - 0.05, width, height), self.position(self.time + 0.05, width, height));
        (b.y - a.y).atan2((b.x - a.x).abs())
    }

    pub fn sleigh_width(width: f64) -> f64 {
        (width * 0.15).clamp(170.0, 290.0)
    }

    /// Dust shed from the runners: each grain stays where it was dropped, sinks and fades.
    pub fn sparkles(&self, width: f64, height: f64) -> Vec<Sparkle> {
        let first = ((self.time - SPARKLE_LIFE) * SPARKLE_RATE).max(0.0) as u32;
        let last = (self.time.min(DURATION) * SPARKLE_RATE) as u32;
        let heading = if self.goes_right { 1.0 } else { -1.0 };
        let sleigh = Self::sleigh_width(width);
        (first..=last)
            .filter_map(|index| {
                let born = index as f64 / SPARKLE_RATE;
                let age = self.time - born;
                let life = age / SPARKLE_LIFE;
                if !(0.0..1.0).contains(&life) {
                    return None;
                }
                let origin = self.position(born, width, height);
                let (a, b, c) = (noise(index, 1.0), noise(index, 2.0), noise(index, 3.0));
                let x = origin.x - heading * sleigh * (0.2 + 0.28 * a) + (b - 0.5) * 18.0 * age;
                let y = origin.y - sleigh * (0.2 + 0.05 * (b - 0.5)) - 9.0 * age * age - (c - 0.5) * 16.0 * age;
                let twinkle = 0.65 + 0.35 * (self.time * 11.0 + index as f64).sin();
                Some(Sparkle {
                    position: pt(x, y),
                    radius: (0.7 + 1.7 * c) * (1.0 - 0.5 * life),
                    is_gold: a > 0.6,
                    opacity: (1.0 - life) * twinkle,
                    glow: 0.18 * (1.0 - life),
                })
            })
            .collect()
    }
}

fn noise(index: u32, salt: f64) -> f64 {
    let value = (index as f64 * 12.9898 + salt * 78.233).sin() * 43758.5453;
    value - value.floor()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn flies_across_drops_presents_and_leaves() {
        let mut santa = Santa::new(3);
        santa.start();
        let mut drops = vec![];
        for _ in 0..(13 * 60) {
            santa.update(1.0 / 60.0, 1600.0, 900.0, |p| {
                drops.push(p);
                true
            });
            assert!(santa.flight.as_ref().is_none_or(|f| f.sparkles(1600.0, 900.0).len() < 110));
        }
        assert!((1..=2).contains(&drops.len()));
        assert!(drops.iter().all(|p| p.x > 0.0 && p.x < 1600.0 && p.y > 600.0 && p.y < 900.0));
        for _ in 0..(3 * 60) {
            santa.update(1.0 / 60.0, 1600.0, 900.0, |_| true);
        }
        assert!(santa.flight.is_none());
    }
}
