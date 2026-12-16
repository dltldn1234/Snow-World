use super::*;
use std::collections::BTreeSet;

const WINDOW: SurfaceId = 100;

fn surface(id: SurfaceId, kind: Kind, left: f64, right: f64, y: f64) -> Surface {
    Surface { id, kind, left, right, y, visible: vec![(left, right)], max_depth: 16.0, cover: vec![], is_away: false }
}

fn window() -> Surface {
    surface(WINDOW, Kind::Window, 200.0, 600.0, 200.0)
}

fn floor() -> Vec<Surface> {
    vec![surface(TASKBAR, Kind::Taskbar, 100.0, 700.0, 60.0), surface(GROUND, Kind::Ground, 0.0, 800.0, 0.0)]
}

fn with_window(window: Surface) -> Vec<Surface> {
    let mut all = vec![window];
    all.extend(floor());
    all
}

fn run(sim: &mut Simulation, seconds: f64, surfaces: &[Surface]) {
    for _ in 0..(seconds * 60.0) as usize {
        sim.step(1.0 / 60.0, surfaces);
    }
}

fn snowing() -> Simulation {
    let mut sim = Simulation::new(800.0, 400.0, 7);
    sim.intensity = 1.0;
    sim
}

fn calm() -> Simulation {
    let mut sim = snowing();
    sim.is_snowing = false;
    sim.step(1.0 / 60.0, &floor());
    sim
}

fn press(sim: &mut Simulation, from: Point, to: Point, frames: usize, surfaces: &[Surface]) {
    for frame in 0..=frames {
        let t = frame as f64 / frames as f64;
        let position = pt(from.x + (to.x - from.x) * t, from.y + (to.y - from.y) * t);
        sim.pointer = Some(Pointer { position, is_pressed: true });
        sim.step(1.0 / 60.0, surfaces);
    }
}

fn let_go(sim: &mut Simulation, surfaces: &[Surface]) {
    sim.pointer = None;
    sim.step(1.0 / 60.0, surfaces);
}

#[test]
fn snow_lands_everywhere_evenly_and_stays_within_limits() {
    let mut sim = snowing();
    let surfaces = with_window(window());
    run(&mut sim, 240.0, &surfaces);
    for id in [WINDOW, TASKBAR, GROUND] {
        let pile = &sim.piles[&id];
        assert!(pile.volume() > 400.0, "{id} {}", pile.volume());
        assert!(pile.depths.iter().all(|d| *d >= 0.0 && *d <= 17.5));
    }
}

#[test]
fn covered_part_collects_nothing() {
    let mut sim = snowing();
    let mut covered = window();
    covered.visible = vec![(200.0, 400.0)];
    run(&mut sim, 90.0, &[covered]);
    let pile = &sim.piles[&WINDOW];
    assert!(pile.depths[..40].iter().sum::<f64>() > 10.0);
    assert!(pile.depths[60..].iter().all(|d| *d < 0.5));
}

#[test]
fn snow_follows_its_window_and_drops_when_it_closes() {
    let mut sim = snowing();
    run(&mut sim, 60.0, &with_window(window()));
    let depths = sim.piles[&WINDOW].depths.clone();
    sim.is_snowing = false;
    let mut moved = window();
    (moved.left, moved.right, moved.visible) = (230.0, 630.0, vec![(230.0, 630.0)]);
    sim.step(1.0 / 60.0, &with_window(moved));
    assert_eq!(sim.piles[&WINDOW].surface.left, 230.0);
    assert!((sim.piles[&WINDOW].depths.iter().sum::<f64>() - depths.iter().sum::<f64>()).abs() < 3.0);

    let before = sim.piles[&TASKBAR].volume();
    sim.step(1.0 / 60.0, &floor());
    assert!(!sim.slabs.is_empty());
    run(&mut sim, 3.0, &floor());
    assert!(sim.slabs.is_empty());
    assert!(sim.piles[&TASKBAR].volume() > before);
}

#[test]
fn hard_shaking_throws_snow_off_and_gentle_movement_does_not() {
    for (amplitude, frequency, loses) in [(120.0, 3.0, true), (30.0, 0.4, false)] {
        let mut sim = snowing();
        run(&mut sim, 60.0, &[window()]);
        sim.is_snowing = false;
        sim.is_mouse_down = true;
        let before = sim.piles[&WINDOW].volume();
        for frame in 0..120 {
            let shift = amplitude * (frame as f64 / 60.0 * frequency * std::f64::consts::TAU).sin();
            let mut moved = window();
            (moved.left, moved.right, moved.visible) = (200.0 + shift, 600.0 + shift, vec![(200.0 + shift, 600.0 + shift)]);
            sim.step(1.0 / 60.0, &[moved]);
        }
        let after = sim.piles[&WINDOW].volume();
        assert_eq!(after < before * 0.6, loses, "{before} {after}");
        if !loses {
            assert!(after > before * 0.9);
        }
    }
}

#[test]
fn minimizing_leaves_the_snow_in_the_air() {
    let mut sim = snowing();
    run(&mut sim, 60.0, &with_window(window()));
    let mut sinking = window();
    for _ in 0..3 {
        sinking.y -= 20.0;
        sim.step(1.0 / 60.0, &with_window(sinking.clone()));
    }
    assert!(!sim.slabs.is_empty());
    assert!(sim.piles[&WINDOW].volume() < 20.0);
}

#[test]
fn sweeping_snow_rolls_a_growing_ball() {
    let mut sim = snowing();
    run(&mut sim, 90.0, &floor());
    sim.is_snowing = false;
    press(&mut sim, pt(200.0, 66.0), pt(500.0, 66.0), 60, &floor());
    assert_eq!(sim.balls.len(), 1);
    assert!(sim.balls[0].radius > 10.0);
    assert!((sim.balls[0].position.x - 500.0).abs() < 30.0);
    let_go(&mut sim, &floor());
    assert_eq!(sim.held_ball, None);
    press(&mut sim, pt(400.0, 300.0), pt(450.0, 300.0), 10, &floor());
    assert_eq!(sim.balls.len(), 1);
}

#[test]
fn three_stacked_balls_become_a_snowman() {
    let mut sim = calm();
    for (index, (y, radius)) in [(82.0, 22.0), (130.0, 17.0), (170.0, 13.0)].into_iter().enumerate() {
        sim.balls.push(Ball::new(900 + index as u32, pt(400.0, y), radius));
    }
    run(&mut sim, 2.0, &floor());
    assert!(sim.balls.is_empty());
    assert_eq!(sim.snowmen.len(), 1);
    assert_eq!(sim.snowmen[0].support, Some(TASKBAR));
}

#[test]
fn a_snowman_is_as_big_as_the_balls_it_was_made_of() {
    for radii in [[10.0, 8.0, 6.0], [30.0, 22.0, 16.0], [60.0, 50.0, 40.0]] {
        let mut sim = calm();
        let mut y = 60.0;
        for (index, radius) in radii.into_iter().enumerate() {
            sim.balls.push(Ball::new(900 + index as u32, pt(400.0, y + radius), radius));
            y += radius * 2.0 + 2.0;
        }
        run(&mut sim, 3.0, &floor());
        assert_eq!(sim.snowmen.len(), 1, "{radii:?}");
        assert!((sim.snowmen[0].radius - radii[0]).abs() < 0.5, "{radii:?}");
    }
}

#[test]
fn a_ball_may_grow_up_to_what_the_screen_allows() {
    let mut ball = Ball::new(1, pt(0.0, 0.0), 46.0);
    ball.gain(1_000_000.0, 200.0);
    assert_eq!(ball.radius, 200.0);
    let mut big = Ball::new(2, pt(0.0, 0.0), 300.0);
    big.gain(1000.0, 200.0);
    assert_eq!(big.radius, 300.0);
    assert_eq!(calm().biggest_ball(), 200.0);
}

#[test]
fn balls_break_after_a_long_fall_only() {
    for (y, remaining) in [(390.0, 0), (120.0, 1)] {
        let mut sim = calm();
        sim.balls.push(Ball::new(900, pt(400.0, y), 12.0));
        run(&mut sim, 2.0, &floor());
        assert_eq!(sim.balls.len(), remaining);
    }
}

fn standing(id: u32, x: f64) -> Snowman {
    let mut snowman = Snowman::new(id, pt(x, 60.0), 22.0);
    snowman.support = Some(TASKBAR);
    snowman
}

#[test]
fn snowmen_talk_unless_hidden() {
    let mut sim = calm();
    sim.snowmen = vec![standing(900, 250.0), standing(901, 550.0)];
    let mut speakers = BTreeSet::new();
    for _ in 0..60 * 60 {
        sim.step(1.0 / 60.0, &floor());
        speakers.extend(sim.snowmen.iter().filter(|s| s.speech.is_some()).map(|s| s.id));
    }
    assert_eq!(speakers.len(), 2);

    sim.snowmen = vec![standing(910, 250.0)];
    let mut covered = floor();
    covered[0].cover = vec![Rect::new(100.0, 0.0, 300.0, 300.0)];
    for _ in 0..60 * 30 {
        sim.step(1.0 / 60.0, &covered);
        assert!(sim.snowmen[0].speech.is_none());
    }
}

#[test]
fn bodies_wait_for_a_window_that_is_away_and_go_with_it() {
    let mut sim = calm();
    run(&mut sim, 0.1, &with_window(window()));
    let mut snowman = standing(900, 400.0);
    (snowman.support, snowman.position.y) = (Some(WINDOW), 200.0);
    let mut ball = Ball::new(901, pt(300.0, 215.0), 15.0);
    ball.support = Some(WINDOW);
    sim.snowmen.push(snowman);
    sim.balls.push(ball);
    let mut away = window();
    away.is_away = true;
    run(&mut sim, 3.0, &with_window(away));
    assert_eq!((sim.snowmen[0].position.y, sim.snowmen[0].support), (200.0, Some(WINDOW)));
    run(&mut sim, 0.1, &floor());
    assert!(sim.snowmen.is_empty() && sim.balls.is_empty());
}

fn with_character(surfaces: &[Surface]) -> Simulation {
    let mut sim = calm();
    sim.characters = vec![Character { id: "friend".into(), width: 60.0, height: 80.0, ..Default::default() }];
    run(&mut sim, 4.0, surfaces);
    assert!(sim.snowmen[0].support.is_some());
    sim
}

#[test]
fn characters_land_unharmed_walk_and_turn_back() {
    // Both edges of the floor are walls or drops they must not walk off.
    let mut sim = with_character(&floor());
    let home = sim.snowmen[0].support;
    let x = sim.snowmen[0].position.x;
    let free = ((x - 80.0).max(50.0), (x + 80.0).min(750.0));
    let mut narrow = floor();
    for surface in &mut narrow {
        surface.visible = vec![free];
    }
    let mut places = vec![];
    for _ in 0..60 * 60 {
        sim.step(1.0 / 60.0, &narrow);
        let friend = &sim.snowmen[0];
        assert_eq!(friend.support, home);
        assert!(friend.position.x >= free.0 && friend.position.x <= free.1);
        places.push(friend.position.x);
    }
    let range = places.iter().cloned().fold(f64::MIN, f64::max) - places.iter().cloned().fold(f64::MAX, f64::min);
    assert!(range > 40.0, "{range}");
    sim.characters.clear();
    run(&mut sim, 0.1, &narrow);
    assert!(sim.snowmen.is_empty());
}

#[test]
fn clicking_a_gift_releases_one_snowman() {
    let mut sim = calm();
    assert!(sim.drop_gift(pt(400.0, 350.0)));
    assert_eq!(sim.gift_at(pt(400.0, 365.0)), None);
    run(&mut sim, 5.0, &floor());
    assert_eq!(sim.gifts[0].support, Some(TASKBAR));
    assert!(sim.snowmen.is_empty());
    let spot = pt(sim.gifts[0].position.x, sim.gifts[0].position.y + 15.0);
    assert!(sim.can_grab(spot));
    for _ in 0..2 {
        press(&mut sim, spot, spot, 5, &floor());
        let_go(&mut sim, &floor());
    }
    run(&mut sim, 1.2, &floor());
    assert_eq!(sim.snowmen.len(), 1);
    assert!(lines::UNWRAPPED.contains(&sim.snowmen[0].speech.as_ref().unwrap().text.as_str()));
    run(&mut sim, 1.5, &floor());
    assert!(sim.gifts.is_empty());
    assert_eq!(sim.snowmen.len(), 1);
}

#[test]
fn gifts_are_limited_and_never_dropped_behind_windows() {
    let mut sim = calm();
    assert_eq!((0..10).filter(|_| sim.drop_gift(pt(400.0, 350.0))).count(), gifts::MAX_GIFTS);
    sim.gifts.clear();
    let mut covered = floor();
    covered[1].cover = vec![Rect::new(300.0, 100.0, 200.0, 300.0)];
    run(&mut sim, 0.1, &covered);
    assert!(!sim.drop_gift(pt(400.0, 250.0)));
}

#[test]
fn lines_do_not_end_stiffly() {
    let dialogues = [lines::DIALOGUES, lines::GREETINGS, lines::CHARACTER_DIALOGUES].concat().concat();
    let all = [dialogues, lines::THOUGHTS.to_vec(), lines::BIRTHS.to_vec(), lines::UNWRAPPED.to_vec()].concat();
    assert!(all.len() > 150 && all.iter().all(|line| !line.ends_with('.')));
}

use voice::{Moment, Tone};

fn character(id: &str, name: &str, tone: Tone, lines: &[&str]) -> Character {
    let lines = lines.iter().map(|l| l.to_string()).collect();
    Character { id: id.into(), width: 60.0, height: 80.0, name: name.into(), tone, lines }
}

/// Everything a character says in a while.
fn listen(sim: &mut Simulation, id: &str, seconds: usize) -> Vec<String> {
    let mut heard: Vec<String> = vec![];
    let mut last = None;
    for _ in 0..60 * seconds {
        sim.step(1.0 / 60.0, &floor());
        let found = sim.snowmen.iter().find(|s| s.character.as_ref().is_some_and(|c| c.id == id));
        let text = found.and_then(|s| s.speech.as_ref()).map(|s| s.text.clone());
        if text != last {
            heard.extend(text.clone());
        }
        last = text;
    }
    heard
}

#[test]
fn own_line_is_all_it_ever_says_and_others_answer() {
    let cast = [character("usagi", "우사기", Tone::Polite, &["우라!"]), character("friend", "", Tone::Shy, &[])];
    let mut sim = calm();
    sim.characters = cast.to_vec();
    let mut heard = listen(&mut sim, "usagi", 120);
    sim.toss_bodies(TASKBAR, 1.0);
    heard.extend(listen(&mut sim, "usagi", 5));
    assert!(heard.len() > 5 && heard.iter().all(|line| line == "우라!"), "{heard:?}");

    let answers = listen(&mut sim, "friend", 240);
    assert!(answers.iter().any(|line| voice::REPLIES.iter().any(|r| r[Tone::Shy as usize] == line)));
    assert!(answers.iter().any(|line| line.starts_with("우사기야, ")));
}

#[test]
fn tone_decides_what_is_said() {
    let mut sim = calm();
    sim.characters = vec![character("a", "", Tone::Polite, &[]), character("b", "", Tone::Cool, &[])];
    let heard = listen(&mut sim, "b", 180);
    let cool = Tone::Cool as usize;
    let is_scripted = |line: &String| voice::TONE_DIALOGUES.concat().iter().any(|l| l[cool] == line);
    let moments = [
        Moment::Arrival,
        Moment::Lifted,
        Moment::Landed,
        Moment::Tossed,
        Moment::Thought,
        Moment::Grown,
        Moment::Heavy,
        Moment::Amazed,
        Moment::Shrunk,
    ];
    let is_own = |line: &String| moments.iter().any(|m| Tone::Cool.lines(*m).contains(&line.as_str()));
    assert!(heard.iter().any(is_scripted));
    assert!(heard.iter().all(|line| is_scripted(line) || is_own(line)), "{heard:?}");
}

#[test]
fn names_are_called_with_the_right_particle() {
    assert_eq!(Tone::Basic.address("우사기"), "우사기야, ");
    assert_eq!(Tone::Basic.address("길동"), "길동아, ");
    assert_eq!(Tone::Shy.address("Momo"), "Momo, ");
    assert_eq!(Tone::Polite.address("우사기"), "우사기 님, ");
}

fn click(sim: &mut Simulation, at: Point, times: u32, gap: f64) {
    for _ in 0..times {
        sim.pointer = Some(Pointer { position: at, is_pressed: true });
        run(sim, gap / 2.0, &floor());
        sim.pointer = Some(Pointer { position: at, is_pressed: false });
        run(sim, gap / 2.0, &floor());
    }
    sim.pointer = None;
}

fn body_of(sim: &Simulation, id: u32) -> Point {
    let snowman = sim.snowmen.iter().find(|s| s.id == id).expect("snowman");
    pt(snowman.position.x, snowman.position.y + 30.0)
}

#[test]
fn seven_quick_clicks_make_a_giant_for_a_while() {
    let mut sim = calm();
    sim.snowmen = vec![standing(1, 250.0), standing(2, 550.0)];
    run(&mut sim, 0.5, &floor());
    let at = body_of(&sim, 1);
    click(&mut sim, at, giant::GIANT_TAPS, 0.2);
    let giants = |sim: &Simulation| sim.snowmen.iter().filter(|s| s.is_giant()).map(|s| s.id).collect::<Vec<_>>();
    assert_eq!(giants(&sim), [1]);
    assert!(sim.quake > 0.0);
    run(&mut sim, 3.0, &floor());
    let giant = sim.snowmen.iter().find(|s| s.id == 1).unwrap();
    assert!(giant.height() > sim.height / 3.0 * 0.9, "{}", giant.height());
    assert_eq!(giant.support, Some(TASKBAR));

    // Too heavy to lift, and the only giant.
    let at = body_of(&sim, 1);
    click(&mut sim, at, 1, 0.2);
    assert_eq!(sim.snowmen.iter().find(|s| s.id == 1).unwrap().support, Some(TASKBAR));
    let at = body_of(&sim, 2);
    click(&mut sim, at, giant::GIANT_TAPS, 0.2);
    assert_eq!(giants(&sim), [1]);

    run(&mut sim, 32.0, &floor());
    let back = sim.snowmen.iter().find(|s| s.id == 1).unwrap();
    assert!(!back.is_giant());
    assert_eq!(back.radius, 22.0);
    assert_eq!(back.support, Some(TASKBAR));
}

#[test]
fn slow_clicks_make_no_giant() {
    let mut sim = calm();
    sim.snowmen = vec![standing(1, 250.0)];
    run(&mut sim, 0.5, &floor());
    let at = body_of(&sim, 1);
    click(&mut sim, at, giant::GIANT_TAPS, 0.8);
    assert!(!sim.snowmen.iter().any(Snowman::is_giant));
}
