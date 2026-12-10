use super::{lines, Random, Snowman};
use std::collections::BTreeSet;

/// Short written exchanges between snowmen. Everything is local; nothing is generated or sent anywhere.
pub struct Chat {
    pub is_talking: bool,
    speakers: [u32; 2],
    lines: &'static [&'static str],
    next_line: usize,
    wait: f64,
    newcomer: Option<u32>,
    /// Shuffled indices still to be used, so that nothing repeats too soon.
    dialogues: Vec<usize>,
    character_dialogues: Vec<usize>,
    thoughts: Vec<usize>,
}

impl Default for Chat {
    fn default() -> Self {
        Chat {
            is_talking: false,
            speakers: [0; 2],
            lines: &[],
            next_line: 0,
            wait: 2.5,
            newcomer: None,
            dialogues: vec![],
            character_dialogues: vec![],
            thoughts: vec![],
        }
    }
}

fn draw(deck: &mut Vec<usize>, count: usize, random: &mut Random) -> usize {
    if deck.is_empty() {
        deck.extend(0..count);
        for i in (1..count).rev() {
            deck.swap(i, random.index(i + 1));
        }
    }
    deck.pop().unwrap_or(0)
}

impl Chat {
    pub fn update(&mut self, dt: f64, snowmen: &mut [Snowman], busy: &BTreeSet<u32>, random: &mut Random) {
        for snowman in snowmen.iter_mut() {
            if let Some(speech) = &mut snowman.speech {
                speech.remaining -= dt;
                if speech.remaining <= 0.0 {
                    snowman.speech = None;
                }
            }
        }
        if self.is_talking && self.speakers.iter().any(|id| busy.contains(id) || !snowmen.iter().any(|s| s.id == *id)) {
            self.stop(snowmen, 3.0);
        }
        self.wait -= dt;
        if self.wait > 0.0 {
            return;
        }
        if self.is_talking { self.speak_next(snowmen, random) } else { self.begin(snowmen, busy, random) }
    }

    /// Makes newly met snowmen greet each other soon.
    pub fn snowman_arrived(&mut self, id: u32) {
        self.newcomer = Some(id);
        if !self.is_talking {
            self.wait = self.wait.min(2.2);
        }
    }

    fn stop(&mut self, snowmen: &mut [Snowman], wait: f64) {
        snowmen.iter_mut().for_each(|s| s.is_listening = false);
        self.is_talking = false;
        self.wait = wait;
    }

    fn begin(&mut self, snowmen: &mut [Snowman], busy: &BTreeSet<u32>, random: &mut Random) {
        let available: Vec<u32> =
            snowmen.iter().filter(|s| !busy.contains(&s.id) && s.speech.is_none() && s.age > 1.0).map(|s| s.id).collect();
        let arrival = self.newcomer.and_then(|id| snowmen.iter().find(|s| s.id == id));
        if let Some(arrival) = arrival.filter(|s| snowmen.len() > 1 && !busy.contains(&s.id)) {
            // Let it finish introducing itself, then whoever is nearest says hello.
            if !available.contains(&arrival.id) {
                self.wait = 0.4;
                return;
            }
            self.newcomer = None;
            let distance = |s: &Snowman| (s.position.x - arrival.position.x).abs();
            let host = snowmen
                .iter()
                .filter(|s| s.id != arrival.id && available.contains(&s.id))
                .min_by(|a, b| distance(a).total_cmp(&distance(b)));
            if let Some(host) = host {
                let speakers = [host.id, arrival.id];
                let greeting = lines::GREETINGS[random.index(lines::GREETINGS.len())];
                self.start(greeting, speakers, snowmen, random);
                return;
            }
        }
        if available.is_empty() {
            self.wait = 1.0;
            return;
        }
        let first = available[random.index(available.len())];
        let others: Vec<u32> = available.into_iter().filter(|id| *id != first).collect();
        if others.is_empty() {
            if let Some(snowman) = snowmen.iter_mut().find(|s| s.id == first) {
                snowman.facing = 0.0;
                let thought = if snowman.character.is_some() {
                    random.pick(lines::CHARACTER_THOUGHTS)
                } else {
                    lines::THOUGHTS[draw(&mut self.thoughts, lines::THOUGHTS.len(), random)]
                };
                snowman.say(thought);
            }
            self.wait = random.value(8.0, 16.0);
            return;
        }
        let speakers = [first, others[random.index(others.len())]];
        // Most snowman talk is about being made of snow.
        let dialogue = if snowmen.iter().any(|s| speakers.contains(&s.id) && s.character.is_some()) {
            lines::CHARACTER_DIALOGUES[draw(&mut self.character_dialogues, lines::CHARACTER_DIALOGUES.len(), random)]
        } else {
            lines::DIALOGUES[draw(&mut self.dialogues, lines::DIALOGUES.len(), random)]
        };
        self.start(dialogue, speakers, snowmen, random);
    }

    fn start(&mut self, dialogue: &'static [&'static str], speakers: [u32; 2], snowmen: &mut [Snowman], random: &mut Random) {
        self.speakers = speakers;
        self.lines = dialogue;
        self.next_line = 0;
        self.is_talking = true;
        self.speak_next(snowmen, random);
    }

    fn speak_next(&mut self, snowmen: &mut [Snowman], random: &mut Random) {
        let find = |id: u32| snowmen.iter().position(|s| s.id == id);
        let speaker = find(self.speakers[self.next_line % 2]);
        let listener = find(self.speakers[(self.next_line + 1) % 2]);
        let (Some(line), Some(speaker), Some(listener)) = (self.lines.get(self.next_line), speaker, listener) else {
            for snowman in snowmen.iter_mut().filter(|s| self.speakers.contains(&s.id)) {
                snowman.cheer = Snowman::CHEER;
            }
            self.stop(snowmen, random.value(3.5, 7.0));
            return;
        };
        let direction = if snowmen[listener].position.x >= snowmen[speaker].position.x { 1.0 } else { -1.0 };
        snowmen[listener].facing = -direction;
        snowmen[listener].is_listening = true;
        let speaker = &mut snowmen[speaker];
        speaker.facing = direction;
        speaker.is_listening = false;
        speaker.say(line);
        self.wait = speaker.speech.as_ref().map_or(2.0, |s| s.remaining) + 0.35;
        self.next_line += 1;
    }
}
