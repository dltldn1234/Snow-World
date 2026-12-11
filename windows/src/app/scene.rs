//! Draws a simulation the way the macOS app does.

use super::gpu::{rgb, Canvas, Color, Gpu, Painter, Text};
use snow_core::{
    geometry::{pt, Mat, Point, Rect},
    model::Model,
    santa::{self, Flight, Santa},
    sim::{Gift, Pile, Simulation, Snowman},
    textures,
};
use std::{collections::HashMap, f64::consts::PI};
use windows::{
    core::Result,
    Win32::Graphics::Direct2D::{ID2D1Bitmap1, ID2D1PathGeometry},
};

const SNOW: Color = rgb(0.965, 0.985, 1.0);
const SNOW_EDGE: Color = [0.55, 0.68, 0.82, 0.45];
const SNOW_SHADE: Color = [0.68, 0.80, 0.92, 0.5];
const DARK: Color = rgb(0.13, 0.15, 0.2);
const WOOD: Color = rgb(0.36, 0.24, 0.16);
const HEART: Color = rgb(1.0, 0.42, 0.54);
const CARROT: Color = rgb(0.97, 0.5, 0.14);
const SCARVES: [Color; 5] = [
    rgb(0.84, 0.2, 0.22),
    rgb(0.18, 0.48, 0.82),
    rgb(0.16, 0.6, 0.4),
    rgb(0.95, 0.66, 0.18),
    rgb(0.56, 0.34, 0.78),
];
/// Paper, its shade and ribbon.
const WRAPPINGS: [[Color; 3]; 4] = [
    [rgb(0.84, 0.16, 0.2), rgb(0.7, 0.1, 0.15), rgb(1.0, 0.86, 0.45)],
    [rgb(0.13, 0.52, 0.36), rgb(0.08, 0.41, 0.28), rgb(0.95, 0.27, 0.3)],
    [rgb(0.2, 0.43, 0.78), rgb(0.14, 0.33, 0.64), rgb(0.96, 0.98, 1.0)],
    [rgb(0.56, 0.34, 0.76), rgb(0.45, 0.25, 0.64), rgb(1.0, 0.78, 0.86)],
];

struct PileShape {
    revision: u64,
    visible: Vec<(f64, f64)>,
    width: f64,
    body: ID2D1PathGeometry,
    shade: ID2D1PathGeometry,
}

/// What carries over from one frame to the next for a snowman or character.
#[derive(Default)]
struct Look {
    facing: f64,
    turn: f64,
    stride: f64,
    age: f64,
}

pub struct Scene {
    flake: ID2D1Bitmap1,
    ball: ID2D1Bitmap1,
    shading: ID2D1Bitmap1,
    sleigh: ID2D1Bitmap1,
    heart: ID2D1PathGeometry,
    parachute: [ID2D1PathGeometry; 4],
    bow: ID2D1PathGeometry,
    arms: [ID2D1PathGeometry; 2],
    knitted: ID2D1PathGeometry,
    band: ID2D1PathGeometry,
    characters: HashMap<String, (ID2D1Bitmap1, bool)>,
    /// The sharper picture of the one character drawn big, if it has one.
    large: Option<(String, Option<ID2D1Bitmap1>)>,
    piles: HashMap<u64, PileShape>,
    looks: HashMap<u32, Look>,
    texts: HashMap<u32, (String, Text)>,
}

impl Scene {
    pub fn new(gpu: &Gpu, canvas: &Canvas) -> Result<Self> {
        let texture = |t: textures::Texture| canvas.bitmap(t.side, t.side, &t.pixels);
        let sleigh = image::load_from_memory(include_bytes!(
            "../../../Resources/SnowWorld.xcassets/SantaSleigh.imageset/santa-sleigh.png"
        ))
        .map_err(|_| windows::core::Error::empty())?;
        // Nested domes of shrinking width leave curved stripes.
        let dome = |width: f64| {
            gpu.path(|p| {
                p.start(-width, 40.0);
                p.cubic((-width, 79.0), (width, 79.0), width, 40.0);
                p.quad((0.0, 45.0), -width, 40.0);
                p.close();
            })
        };
        let arm = |side: f64| {
            gpu.path(|p| {
                p.start(0.0, 0.0);
                p.line(side * 27.0, 13.0);
                p.start(side * 18.0, 8.7);
                p.line(side * 22.0, 18.0);
                p.start(side * 20.0, 9.6);
                p.line(side * 28.0, 6.0);
            })
        };
        Ok(Scene {
            flake: texture(textures::flake())?,
            ball: texture(textures::ball())?,
            shading: texture(textures::ball_shading())?,
            sleigh: canvas.picture(&sleigh.into_rgba8())?,
            heart: gpu.path(|p| {
                p.start(0.0, -6.0);
                p.cubic((-13.0, 3.0), (-4.0, 10.0), 0.0, 3.0);
                p.cubic((4.0, 10.0), (13.0, 3.0), 0.0, -6.0);
                p.close();
            })?,
            parachute: [
                gpu.path(|p| {
                    for x in [-34.0, -11.0, 11.0, 34.0] {
                        p.start(0.0, 0.0);
                        p.line(x, 40.0);
                    }
                })?,
                dome(34.0)?,
                dome(22.5)?,
                dome(11.0)?,
            ],
            bow: gpu.path(|p| {
                for side in [-1.0, 1.0] {
                    p.start(0.0, 9.0);
                    p.cubic((side * 24.0, 8.0), (side * 13.0, 27.0), 0.0, 9.0);
                    p.close();
                }
            })?,
            arms: [arm(-1.0)?, arm(1.0)?],
            // Both relative to the top of the head.
            knitted: gpu.path(|p| {
                p.start(-13.0, -5.0);
                p.cubic((-11.0, 15.0), (11.0, 15.0), 13.0, -5.0);
                p.close();
            })?,
            band: gpu.path(|p| {
                // Half a circle of radius 18, as two curves.
                let k = 18.0 * 0.5523;
                p.start(18.0, -16.0);
                p.cubic((18.0, -16.0 + k), (k, 2.0), 0.0, 2.0);
                p.cubic((-k, 2.0), (-18.0, -16.0 + k), -18.0, -16.0);
            })?,
            characters: HashMap::new(),
            large: None,
            piles: HashMap::new(),
            looks: HashMap::new(),
            texts: HashMap::new(),
        })
    }

    pub fn load_characters(&mut self, canvas: &Canvas, model: &Model) -> Result<()> {
        self.characters.retain(|id, _| model.images.contains_key(id));
        for character in &model.characters {
            if let Some((_, is_flipped)) = self.characters.get_mut(&character.id) {
                *is_flipped = character.is_flipped;
            } else if let Some(picture) = model.images.get(&character.id) {
                self.characters.insert(character.id.clone(), (canvas.picture(picture)?, character.is_flipped));
            }
        }
        Ok(())
    }

    /// Which character the sharper picture was last asked for.
    pub fn large_id(&self) -> Option<&str> {
        self.large.as_ref().map(|(id, _)| id.as_str())
    }

    pub fn set_large(&mut self, canvas: &Canvas, id: Option<String>, picture: Option<&image::RgbaImage>) -> Result<()> {
        self.large = match id {
            Some(id) => Some((id, picture.map(|p| canvas.picture(p)).transpose()?)),
            None => None,
        };
        Ok(())
    }

    pub fn draw(&mut self, p: &mut Painter, sim: &Simulation, santa: &Santa) -> Result<()> {
        // The screen shakes for a moment as a giant stands up.
        let shake = sim.quake_offset();
        if shake != 0.0 {
            p.shift(shake);
        }
        if let Some(flight) = &santa.flight {
            self.draw_santa(p, flight, sim)?;
        }
        self.draw_piles(p, sim)?;
        for slab in &sim.slabs {
            let surface = &slab.pile.surface;
            let space =
                Rect::new(surface.left - 1.0, surface.y - 3.0, surface.width() + 2.0, surface.max_depth + 8.0);
            let all = [0..slab.pile.depths.len()];
            let body = pile_path(p.gpu, &slab.pile, &all, 1.0)?;
            let shade = pile_path(p.gpu, &slab.pile, &all, 0.42)?;
            // Like loose clumps, it never crosses the window in use.
            p.behind(space, front(&sim.windows), |p| {
                p.enter(Mat::place(pt(surface.left, surface.y), 0.0, 1.0, 1.0));
                draw_snow(p, &body, &shade);
                Ok(())
            })?;
        }
        for ball in sim.balls.iter().filter(|b| sim.held_ball != Some(b.id)) {
            let base = sim.base(ball);
            if !sim.is_away(base) {
                let reach = ball.radius + 2.0;
                let space = Rect::new(ball.position.x - reach, ball.position.y - reach, reach * 2.0, reach * 2.0);
                p.behind(space, sim.cover(base), |p| {
                    self.draw_ball(p, ball.position, ball.radius, ball.rotation);
                    Ok(())
                })?;
            }
        }

        self.looks.retain(|id, _| sim.snowmen.iter().any(|s| s.id == *id));
        self.texts.retain(|id, _| sim.snowmen.iter().any(|s| s.id == *id && s.speech.is_some()));
        for snowman in &sim.snowmen {
            let is_held = sim.held_snowman == Some(snowman.id);
            if !is_held && sim.is_away(snowman.support) {
                continue;
            }
            let covers = if is_held { &[] } else { sim.cover(snowman.support) };
            let mut look = self.looks.remove(&snowman.id).unwrap_or(Look { turn: 1.0, ..Default::default() });
            let dt = (snowman.age - look.age).clamp(0.0, 0.1);
            look.age = snowman.age;
            if snowman.character.is_some() {
                self.draw_character(p, snowman, &mut look, dt, covers)?;
            } else {
                self.draw_snowman(p, snowman, &mut look, dt, covers)?;
            }
            self.looks.insert(snowman.id, look);
        }
        // In front of the snowman that climbs out of it.
        for gift in sim.gifts.iter().filter(|g| !sim.is_away(g.support)) {
            self.draw_gift(p, gift, sim.gift_cover(gift))?;
        }
        if let Some(ball) = sim.balls.iter().find(|b| sim.held_ball == Some(b.id)) {
            self.draw_ball(p, ball.position, ball.radius, ball.rotation);
        }
        for particle in &sim.particles {
            // Snow falls behind windows. Thrown clumps may cross the ones in the background, never the one in use.
            let covers = if particle.is_clump { front(&sim.windows) } else { &sim.windows };
            if covers.iter().any(|c| c.contains(particle.position)) {
                continue;
            }
            p.opacity = if particle.is_clump { 1.0 } else { (0.4 + particle.radius * 0.17).min(0.95) };
            p.image(&self.flake, particle.position, particle.radius * 2.6, particle.radius * 2.6, false);
        }
        p.opacity = 1.0;
        for snowman in &sim.snowmen {
            let is_held = sim.held_snowman == Some(snowman.id);
            if is_held || !sim.is_away(snowman.support) {
                let covers = if is_held { &[] } else { sim.cover(snowman.support) };
                self.draw_speech(p, snowman, covers, sim)?;
            }
        }
        Ok(())
    }

    fn draw_santa(&self, p: &mut Painter, flight: &Flight, sim: &Simulation) -> Result<()> {
        let (width, height) = (sim.width, sim.height);
        let sparkles = flight.sparkles(width, height);
        // Only around the sleigh and its trail: a layer the size of the screen costs as much memory as the screen.
        let reach = Flight::sleigh_width(width) * 0.6;
        let mut space = Rect { left: f64::MAX, bottom: f64::MAX, right: f64::MIN, top: f64::MIN };
        let mut include = |at: Point, margin: f64| {
            space.left = space.left.min(at.x - margin);
            space.right = space.right.max(at.x + margin);
            space.bottom = space.bottom.min(at.y - margin);
            space.top = space.top.max(at.y + margin);
        };
        if flight.time <= santa::DURATION {
            include(flight.position(flight.time, width, height), reach);
        }
        for sparkle in &sparkles {
            include(sparkle.position, sparkle.radius * 2.0 + 2.0);
        }
        space.left = space.left.max(0.0);
        space.bottom = space.bottom.max(0.0);
        space.right = space.right.min(width);
        space.top = space.top.min(height);
        if space.left >= space.right || space.bottom >= space.top {
            return Ok(());
        }
        p.behind(space, &sim.windows, |p| {
            for sparkle in sparkles {
                let [r, g, b, _] = if sparkle.is_gold { rgb(1.0, 0.88, 0.62) } else { rgb(0.9, 0.96, 1.0) };
                let radius = sparkle.radius;
                p.ellipse(sparkle.position, radius * 2.0, radius * 2.0, [r, g, b, sparkle.glow as f32]);
                p.ellipse(sparkle.position, radius, radius, [r, g, b, sparkle.opacity as f32]);
            }
            if flight.time <= santa::DURATION {
                let size = Flight::sleigh_width(width);
                let heading = if flight.goes_right { 1.0 } else { -1.0 };
                let tilt = flight.tilt(width, height) * heading;
                p.enter(Mat::place(flight.position(flight.time, width, height), tilt, heading, 1.0));
                p.image(&self.sleigh, Point::default(), size, size * 305.0 / 580.0, true);
            }
            Ok(())
        })
    }

    fn draw_piles(&mut self, p: &mut Painter, sim: &Simulation) -> Result<()> {
        self.piles.retain(|id, _| sim.piles.contains_key(id));
        for (id, pile) in &sim.piles {
            let surface = &pile.surface;
            // A pure translation keeps its shape; resizing or a change in what covers the surface does not.
            let visible: Vec<(f64, f64)> =
                surface.visible.iter().map(|v| (v.0 - surface.left, v.1 - surface.left)).collect();
            let is_same = |old: &PileShape| {
                old.revision == pile.revision
                    && (old.width - surface.width()).abs() < 0.01
                    && old.visible.len() == visible.len()
                    && old.visible.iter().zip(&visible).all(|(a, b)| (a.0 - b.0).abs() + (a.1 - b.1).abs() < 0.02)
            };
            if !self.piles.get(id).is_some_and(is_same) {
                let runs = visible_runs(pile);
                let shape = PileShape {
                    revision: pile.revision,
                    visible,
                    width: surface.width(),
                    body: pile_path(p.gpu, pile, &runs, 1.0)?,
                    shade: pile_path(p.gpu, pile, &runs, 0.42)?,
                };
                self.piles.insert(*id, shape);
            }
            p.enter(Mat::place(pt(surface.left, surface.y), 0.0, 1.0, 1.0));
            draw_snow(p, &self.piles[id].body, &self.piles[id].shade);
        }
        p.reset();
        Ok(())
    }

    /// Only the surface turns; the light stays where it is.
    fn draw_ball(&self, p: &mut Painter, center: Point, radius: f64, rotation: f64) {
        p.enter(Mat::place(center, rotation, 1.0, 1.0));
        p.image(&self.ball, Point::default(), radius * 2.0, radius * 2.0, false);
        p.reset();
        p.image(&self.shading, center, radius * 2.0, radius * 2.0, false);
    }

    fn still_ball(&self, p: &Painter, center: Point, radius: f64) {
        p.image(&self.ball, center, radius * 2.0, radius * 2.0, false);
        p.image(&self.shading, center, radius * 2.0, radius * 2.0, false);
    }

    /// Drawn for a body radius of 30, then scaled.
    fn draw_snowman(
        &self,
        p: &mut Painter,
        snowman: &Snowman,
        look: &mut Look,
        dt: f64,
        covers: &[Rect],
    ) -> Result<()> {
        const UNIT: f64 = 30.0;
        const NECK: f64 = UNIT * 3.06;
        const MIDDLE: f64 = UNIT * 2.46;
        const HEAD: f64 = UNIT * 0.54;
        let time = snowman.age;
        let is_talking = snowman.speech.is_some();
        let is_airborne = snowman.support.is_none();
        look.facing += (snowman.facing - look.facing) * (1.0 - (-7.7 * dt).exp());
        let facing = look.facing;

        // Pops into being, then breathes slightly.
        let pop = (time / 0.5).min(1.0) - 1.0;
        let grow = (1.0 + 2.7 * pop * pop * pop + 1.7 * pop * pop).max(0.01);
        let breath = 1.0 + 0.012 * (time * 2.2).sin();
        let scale = snowman.radius / UNIT * grow;
        let sway = if is_airborne { 0.12 * (time * 11.0).sin() } else { 0.0 };
        let is_cheering = snowman.cheer > 0.0 && !is_airborne;
        let cheered = 1.0 - snowman.cheer / Snowman::CHEER;
        let hop = if is_cheering {
            (cheered * PI * 4.0).sin().abs() * (1.0 - cheered * 0.5) * snowman.radius * 0.35
        } else {
            0.0
        };
        let wave = if is_airborne {
            0.6 + 0.3 * (time * 16.0).sin()
        } else if is_cheering {
            0.5 + 0.35 * (time * 14.0).sin()
        } else if is_talking {
            0.2 + 0.28 * (time * 6.0).sin()
        } else {
            0.03 * (time * 1.7).sin()
        };
        let nod = if is_talking { 0.06 * (time * 7.0).sin() } else { 0.015 * (time * 1.3).sin() };
        let opening = if is_talking { 1.5 + 1.5 * (time * 10.0).sin().abs() } else { 0.0 };
        let mouth = p.gpu.path(|m| {
            m.start(-4.5, -6.0);
            m.quad((0.0, -10.0 - opening), 4.5, -6.0);
            if opening > 0.0 {
                m.quad((0.0, -8.0), -4.5, -6.0);
            }
        })?;
        let nose = p.gpu.path(|n| {
            n.start(0.0, 2.4);
            n.line(facing * 13.0, -1.4);
            n.line(0.0, -2.6);
            n.close();
        })?;
        let scarf = SCARVES[snowman.id as usize % SCARVES.len()];

        let reach = snowman.radius * 2.6;
        let at = snowman.position;
        let space = Rect::new(at.x - reach, at.y - 8.0, reach * 2.0, snowman.height() * 1.7);
        p.behind(space, covers, |p| {
            let figure = Mat::place(pt(at.x, at.y + hop), sway, scale / breath, scale * breath);
            for (arm, side) in self.arms.iter().zip([-1.0, 1.0]) {
                p.enter(Mat::place(pt(side * UNIT * 0.6, MIDDLE + 3.0), side * wave, 1.0, 1.0).then(figure));
                p.stroke(arm, WOOD, 2.4);
            }
            p.enter(figure);
            self.still_ball(p, pt(0.0, UNIT), UNIT);
            self.still_ball(p, pt(0.0, MIDDLE), UNIT * 0.74);
            for y in [MIDDLE + 5.0, MIDDLE - 5.0, UNIT * 1.45] {
                p.ellipse(pt(0.0, y), 2.0, 2.0, DARK);
            }

            // The head turns about the neck.
            let head = Mat::place(pt(0.0, NECK), -facing * 0.05 + nod, 1.0, 1.0).then(figure);
            p.enter(head);
            self.still_ball(p, pt(0.0, UNIT * 0.5), HEAD);
            let listening = if snowman.is_listening { 1.8 * (time * 5.0).sin() } else { 0.0 };
            p.enter(Mat::place(pt(facing * 4.0, UNIT * 0.5 + listening), 0.0, 1.0, 1.0).then(head));
            let blink = if (time + snowman.radius) % 3.7 < 0.13 { 0.12 } else { 1.0 };
            for x in [-5.5, 5.5] {
                p.ellipse(pt(x, 4.0), 1.9, 2.2 * blink, DARK);
            }
            if opening > 0.0 {
                p.fill(&mouth, DARK);
            }
            p.stroke(&mouth, DARK, 1.5);
            p.fill(&nose, CARROT);
            p.ellipse(pt(0.0, -0.1), 2.6, 2.6, CARROT);
            p.enter(Mat::place(pt(0.0, UNIT * 0.5 + HEAD), 0.0, 1.0, 1.0).then(head));
            self.draw_hat(p, snowman.id % 3, scarf);

            p.enter(figure);
            p.rect(Rect::new(4.0, NECK - 19.0, 7.5, 20.0), 2.5, scarf);
            p.rect(Rect::new(-16.0, NECK - 4.0, 32.0, 8.5), 4.2, scarf);
            if is_cheering {
                self.draw_hearts(p, cheered, |x, rise| Mat::place(pt(x * 17.0, 136.0 + rise * 34.0), 0.0, 1.0, 1.0).then(figure));
            }
            Ok(())
        })
    }

    fn draw_hat(&self, p: &Painter, style: u32, color: Color) {
        match style {
            0 => {
                // Top hat
                p.rect(Rect::new(-15.0, -5.0, 30.0, 4.0), 2.0, DARK);
                p.rect(Rect::new(-9.5, -3.0, 19.0, 17.0), 2.0, DARK);
                p.rect(Rect::new(-9.5, -1.0, 19.0, 4.0), 0.0, color);
            }
            1 => {
                // Knitted hat with a bobble
                let trim = rgb(1.0, 0.97, 0.92);
                p.fill(&self.knitted, color);
                p.rect(Rect::new(-14.5, -8.0, 29.0, 6.0), 3.0, trim);
                p.ellipse(pt(0.0, 11.5), 4.5, 4.5, trim);
            }
            _ => {
                // Earmuffs
                p.stroke(&self.band, DARK, 2.4);
                for x in [-17.5, 17.5] {
                    p.ellipse(pt(x, -15.5), 4.5, 6.5, color);
                }
            }
        }
    }

    /// Three hearts rise one after another. `place` gets the sideways position and how far a heart has risen.
    fn draw_hearts(&self, p: &mut Painter, cheered: f64, place: impl Fn(f64, f64) -> Mat) {
        for index in 0..3 {
            let progress = (cheered * 1.4 - index as f64 * 0.2).clamp(0.0, 1.0);
            let drift = Mat::place(pt(4.0 * (progress * 6.0).sin(), 0.0), 0.0, 1.0, 1.0);
            p.enter(drift.then(place(index as f64 - 1.0, progress)));
            p.opacity = (progress * PI).sin();
            p.fill(&self.heart, HEART);
        }
        p.opacity = 1.0;
    }

    /// One still picture is brought to life by tilting, bouncing and squashing it.
    fn draw_character(
        &self,
        p: &mut Painter,
        snowman: &Snowman,
        look: &mut Look,
        dt: f64,
        covers: &[Rect],
    ) -> Result<()> {
        let Some(body) = &snowman.character else { return Ok(()) };
        let Some((small, is_flipped)) = self.characters.get(&body.id) else { return Ok(()) };
        let picture = match &self.large {
            Some((id, Some(large))) if *id == body.id && snowman.scale() > 1.5 => large,
            _ => small,
        };
        let scale = snowman.scale();
        let body = &snow_core::sim::Character { width: body.width * scale, height: body.height * scale, ..body.clone() };
        let time = snowman.age;
        let is_airborne = snowman.support.is_none();
        let is_walking = !is_airborne && snowman.pace != 0.0;
        if is_walking {
            look.stride += snowman.pace.abs() * 9.0 * dt;
        }
        // Turns around like a sheet of paper.
        if snowman.facing != 0.0 {
            look.turn += (snowman.facing.signum() - look.turn) * (1.0 - (-10.0 * dt).exp());
        }
        let turn = if look.turn.abs() < 0.08 { 0.08_f64.copysign(look.turn) } else { look.turn };
        let mirrored = if *is_flipped { -turn } else { turn };

        let (mut tilt, mut lift, mut squash) = (0.0, 0.0, 0.012 * (time * 2.4).sin());
        let is_cheering = snowman.cheer > 0.0 && !is_airborne;
        let cheered = 1.0 - snowman.cheer / Snowman::CHEER;
        if is_airborne {
            tilt = 0.16 * (time * 9.0).sin();
            squash = -0.05;
        } else if snowman.stun > 0.0 {
            // Flattened on impact, then shakes the snow off.
            let passed = 1.0 - snowman.stun / Snowman::STUN;
            squash = 0.34 * (-5.0 * passed).exp() * (passed * 13.0).cos();
            lift = -body.height * 0.02 * (1.0 - passed);
            if passed > 0.5 {
                tilt = 0.09 * (time * 30.0).sin() * (1.0 - passed) * 2.0;
            }
        } else if is_walking {
            tilt = 0.09 * look.stride.sin();
            lift = look.stride.sin().abs() * body.height * 0.045;
        } else if is_cheering {
            lift = (cheered * PI * 4.0).sin().abs() * (1.0 - cheered * 0.5) * body.height * 0.16;
        } else if snowman.speech.is_some() {
            squash = 0.03 * (time * 11.0).sin();
            tilt = 0.035 * (time * 5.0).sin();
        } else if snowman.is_listening {
            tilt = 0.05 * (time * 3.0).sin();
        }

        let at = snowman.position;
        let reach = body.width.max(body.height) * 0.9 + 20.0;
        let space = Rect::new(at.x - reach, at.y - 12.0, reach * 2.0, body.height * 1.6 + 60.0);
        p.behind(space, covers, |p| {
            p.enter(Mat::place(pt(at.x, at.y + lift), tilt, mirrored * (1.0 + squash), 1.0 - squash));
            p.image(picture, pt(0.0, body.height / 2.0), body.width, body.height, true);
            if is_cheering {
                self.draw_hearts(p, cheered, |x, rise| {
                    Mat::place(pt(at.x + x * 16.0, at.y + body.height * 1.08 + rise * 30.0), 0.0, 1.0, 1.0)
                });
            }
            Ok(())
        })
    }

    fn draw_gift(&self, p: &mut Painter, gift: &Gift, covers: &[Rect]) -> Result<()> {
        let [paper, shade, ribbon] = WRAPPINGS[gift.id as usize % WRAPPINGS.len()];
        let opened = gift.opening.map(|time| time - Gift::RATTLE);
        let (mut tilt, mut hop) = (0.0, 0.0);
        if gift.support.is_none() {
            tilt = if gift.has_parachute {
                0.13 * (gift.age * 1.8 + 1.0).sin()
            } else {
                0.1 * (gift.age * 12.0).sin()
            };
        } else if let Some(time) = gift.opening.filter(|time| *time < Gift::RATTLE) {
            let strength = time / Gift::RATTLE;
            tilt = 0.16 * strength * (time * 48.0).sin();
            hop = 3.0 * strength * (time * 24.0).sin().abs();
        } else if opened.is_none() {
            // Now and then it hops, as if something inside wants out.
            let beat = gift.landed_time % 4.5 - 3.6;
            if beat > 0.0 {
                tilt = 0.09 * (beat * 28.0).sin() * (1.0 - beat / 0.9);
                hop = 4.0 * (beat * 14.0).sin().abs() * (1.0 - beat / 0.9);
            }
        }
        let grow = (0.3 + gift.age * 3.0).min(1.0);
        let at = gift.position;
        p.behind(Rect::new(at.x - 130.0, at.y - 10.0, 260.0, 230.0), covers, |p| {
            let figure = Mat::place(pt(at.x, at.y + hop), tilt, grow, grow);
            let flight = opened.unwrap_or(0.0).max(0.0);
            let fade = ((Gift::FAREWELL - flight) / 0.4).clamp(0.0, 1.0);
            let folded = if gift.has_parachute { 0.0 } else { (gift.landed_time / 0.5).min(1.0) };
            // Once on the ground it folds down onto the box.
            if folded < 1.0 && (gift.has_parachute || gift.support.is_some()) {
                p.opacity = 1.0 - folded;
                let fold = Mat::place(pt(0.0, 38.0), -folded * 0.9, 1.0 + folded * 0.2, 1.0 - folded * 0.8);
                p.enter(fold.then(figure));
                p.stroke(&self.parachute[0], [0.85, 0.9, 0.96, 0.85], 0.8);
                for (dome, color) in self.parachute[1..].iter().zip([paper, rgb(0.97, 0.98, 1.0), paper]) {
                    p.fill(dome, color);
                }
            }
            p.opacity = fade;
            p.enter(figure);
            p.rect(Rect::new(-20.0, 0.0, 40.0, 29.0), 2.5, paper);
            p.rect(Rect::new(-20.0, 25.0, 40.0, 3.0), 0.0, shade);
            p.rect(Rect::new(-4.0, 0.0, 8.0, 28.0), 0.0, ribbon);
            let lid = pt(58.0 * flight, 27.0 + 300.0 * flight - 420.0 * flight * flight);
            p.enter(Mat::place(lid, -5.0 * flight, 1.0, 1.0).then(figure));
            p.rect(Rect::new(-23.0, 0.0, 46.0, 9.0), 2.5, paper);
            p.rect(Rect::new(-4.0, 0.0, 8.0, 9.0), 0.0, ribbon);
            p.fill(&self.bow, ribbon);
            p.ellipse(pt(0.0, 10.0), 3.5, 3.0, ribbon);

            if let Some(time) = opened.filter(|time| *time > 0.0) {
                p.opacity = ((Gift::FAREWELL - time) / 0.5).clamp(0.0, 1.0);
                for index in 0..26 {
                    let i = index as f64;
                    let spread = i / 25.0 * 2.0 - 1.0;
                    let kick = 200.0 + ((index * 37) % 120) as f64;
                    let wrapping = WRAPPINGS[index % WRAPPINGS.len()];
                    let spot = pt(
                        at.x + spread * 105.0 * (1.0 - (-2.6 * time).exp()) + 4.0 * (time * 9.0 + i).sin(),
                        at.y + 30.0 + kick * time - 230.0 * time * time,
                    );
                    let spin = time * (4.0 + (index % 5) as f64);
                    p.enter(Mat::place(spot, spin, 1.0, (time * 11.0 + i).cos()));
                    p.rect(Rect::new(-2.5, -4.0, 5.0, 8.0), 1.0, wrapping[if index % 2 == 0 { 2 } else { 0 }]);
                }
            }
            p.opacity = 1.0;
            Ok(())
        })
    }

    /// A bubble above the head if that covers no window, otherwise beside it, otherwise nowhere.
    fn draw_speech(&mut self, p: &mut Painter, snowman: &Snowman, covers: &[Rect], sim: &Simulation) -> Result<()> {
        let Some(speech) = &snowman.speech else { return Ok(()) };
        if self.texts.get(&snowman.id).is_none_or(|shown| shown.0 != speech.text) {
            let text = p.gpu.text(&speech.text, 13.0, 200.0, true)?;
            self.texts.insert(snowman.id, (speech.text.clone(), text));
        }
        let text = &self.texts[&snowman.id].1;
        let (width, height) = ((text.width + 24.0).max(44.0), text.height + 14.0);
        let Some((at, tail)) = place_bubble(snowman, width, height, covers, sim) else { return Ok(()) };

        let (left, right) = (at.x - width / 2.0, at.x + width / 2.0);
        let middle = at.y + height / 2.0;
        let point = p.gpu.path(|t| {
            match tail {
                Tail::Down(x) => {
                    t.start(x - 6.0, at.y + 1.0);
                    t.line(x, at.y - 8.0);
                    t.line(x + 6.0, at.y + 1.0);
                }
                Tail::Left => {
                    t.start(left + 1.0, middle + 5.0);
                    t.line(left - 8.0, middle);
                    t.line(left + 1.0, middle - 5.0);
                }
                Tail::Right => {
                    t.start(right - 1.0, middle + 5.0);
                    t.line(right + 8.0, middle);
                    t.line(right - 1.0, middle - 5.0);
                }
            }
            t.close();
        })?;
        p.opacity = (speech.remaining / 0.25).min(1.0);
        let space = Rect::new(left, at.y, width, height);
        let (edge, fill) = (rgb(0.67, 0.74, 0.82), rgb(1.0, 1.0, 1.0));
        p.outline(space, 13.0, edge, 2.0);
        p.stroke(&point, edge, 2.0);
        p.rect(space, 13.0, fill);
        p.fill(&point, fill);
        p.text(text, pt(at.x, middle), rgb(0.14, 0.2, 0.3));
        p.opacity = 1.0;
        Ok(())
    }
}

fn front(windows: &[Rect]) -> &[Rect] {
    &windows[..windows.len().min(1)]
}

fn draw_snow(p: &Painter, body: &ID2D1PathGeometry, shade: &ID2D1PathGeometry) {
    p.fill(body, SNOW);
    p.stroke(body, SNOW_EDGE, 0.5);
    p.fill(shade, SNOW_SHADE);
}

fn visible_runs(pile: &Pile) -> Vec<std::ops::Range<usize>> {
    let mut runs = vec![];
    let mut start = None;
    for index in 0..=pile.depths.len() {
        let is_shown =
            index < pile.depths.len() && pile.depths[index] > 0.25 && pile.surface.is_visible(pile.x_of(index));
        match (is_shown, start) {
            (true, None) => start = Some(index),
            (false, Some(first)) => {
                runs.push(first..index);
                start = None;
            }
            _ => {}
        }
    }
    runs
}

fn pile_path(gpu: &Gpu, pile: &Pile, runs: &[std::ops::Range<usize>], scale: f64) -> Result<ID2D1PathGeometry> {
    const BASE: f64 = -1.5;
    let cell = pile.cell_width();
    let top = |index: usize| ((index as f64 + 0.5) * cell, pile.depths[index] * scale);
    gpu.path(|p| {
        for run in runs {
            let (left, right, last) = (run.start as f64 * cell, run.end as f64 * cell, run.end - 1);
            p.start(left, BASE);
            p.line(left, pile.depths[run.start] * scale * 0.6);
            for index in run.start..last {
                let (current, next) = (top(index), top(index + 1));
                p.quad(current, (current.0 + next.0) / 2.0, (current.1 + next.1) / 2.0);
            }
            p.quad(top(last), right, pile.depths[last] * scale * 0.6);
            p.line(right, BASE);
            p.close();
        }
    })
}

enum Tail {
    Down(f64),
    Left,
    Right,
}

/// The bottom center of a bubble and where its tail points.
fn place_bubble(s: &Snowman, width: f64, height: f64, covers: &[Rect], sim: &Simulation) -> Option<(Point, Tail)> {
    let half = width / 2.0 + 6.0;
    let is_character = s.character.is_some();
    let above = s.position.x.min(sim.width - half).max(half);
    let tail = s.position.x.clamp(above - width / 2.0 + 14.0, above + width / 2.0 - 14.0);
    let gap = if is_character { 4.0 } else { s.radius * 0.55 };
    let mut places = vec![(pt(above, s.position.y + s.height() + gap + 9.0), Tail::Down(tail))];
    let aside = s.radius * if is_character { 1.05 } else { 1.75 } + 10.0 + width / 2.0;
    for level in [0.8, 0.5, 0.25] {
        let y = s.position.y + s.height() * level - height / 2.0;
        places.push((pt(s.position.x + aside, y), Tail::Left));
        places.push((pt(s.position.x - aside, y), Tail::Right));
    }
    let fits = |at: &Point, obstacles: &[&[Rect]]| {
        let space = Rect::new(at.x - width / 2.0, at.y, width, height);
        space.left >= 4.0
            && space.right <= sim.width - 4.0
            && space.bottom >= 0.0
            && space.top <= sim.height - 4.0
            && !obstacles.iter().any(|group| group.iter().any(|o| o.intersects(&space)))
    };
    // Background windows are worth avoiding too, but only those in front rule a place out.
    let best = places
        .iter()
        .position(|(at, _)| fits(at, &[&sim.windows]))
        .or_else(|| places.iter().position(|(at, _)| fits(at, &[covers, front(&sim.windows)])))?;
    Some(places.swap_remove(best))
}
