//! A character as one `.snowcharacter` file, to give to a friend. JSON with the picture as Base64 PNG,
//! the same file the macOS app writes (`SharedCharacter` in `Sources/Characters/CharacterStore.swift`).

use crate::{
    model::CustomCharacter,
    sim::voice::Tone,
};
use base64::{engine::general_purpose::STANDARD, Engine};
use serde::{Deserialize, Serialize};
use std::{fs, path::Path};

pub const EXTENSION: &str = "snowcharacter";
const KIND: &str = "snow-world-character";
/// Far more than a character needs; a bigger file is not one of ours.
const MAX_BYTES: u64 = 20_000_000;

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Shared {
    pub kind: String,
    pub version: u32,
    pub name: String,
    pub tone: Tone,
    pub lines: Vec<String>,
    pub height: f64,
    pub is_flipped: bool,
    /// Base64 of a PNG.
    pub image: String,
}

impl Shared {
    pub fn new(character: &CustomCharacter, png: &[u8]) -> Self {
        Shared {
            kind: KIND.into(),
            version: 1,
            name: character.name.clone(),
            tone: character.tone,
            lines: character.lines.clone(),
            height: character.height,
            is_flipped: character.is_flipped,
            image: STANDARD.encode(png),
        }
    }

    /// Only the kind and the picture are needed; anything else missing or unknown falls back to its default.
    pub fn parse(bytes: &[u8]) -> Option<(Shared, Vec<u8>)> {
        let value: serde_json::Value = serde_json::from_slice(bytes).ok()?;
        let field = |name: &str| value.get(name);
        if field("kind")?.as_str()? != KIND {
            return None;
        }
        let png = STANDARD.decode(field("image")?.as_str()?.trim()).ok()?;
        let default = CustomCharacter::default();
        let shared = Shared {
            kind: KIND.into(),
            version: field("version").and_then(|v| v.as_u64()).unwrap_or(1) as u32,
            name: field("name").and_then(|v| v.as_str()).unwrap_or_default().into(),
            tone: field("tone").and_then(|v| serde_json::from_value(v.clone()).ok()).unwrap_or_default(),
            lines: field("lines").and_then(|v| serde_json::from_value(v.clone()).ok()).unwrap_or_default(),
            height: field("height").and_then(|v| v.as_f64()).unwrap_or(default.height),
            is_flipped: field("isFlipped").and_then(|v| v.as_bool()).unwrap_or(false),
            image: String::new(),
        };
        Some((shared, png))
    }

    pub fn read(path: &Path) -> Option<(Shared, Vec<u8>)> {
        if fs::metadata(path).ok()?.len() > MAX_BYTES {
            return None;
        }
        Self::parse(&fs::read(path).ok()?)
    }

    pub fn write(&self, path: &Path) -> std::io::Result<()> {
        fs::write(path, serde_json::to_vec(self)?)
    }

    /// What it becomes on this computer, tidied as if typed here.
    pub fn apply(&self, character: &mut CustomCharacter) {
        character.name = CustomCharacter::clean_name(&self.name);
        character.tone = self.tone;
        character.lines = CustomCharacter::lines_from(&self.lines.join("\n"));
        if self.height.is_finite() {
            character.height = self.height.clamp(CustomCharacter::HEIGHTS.0, CustomCharacter::HEIGHTS.1);
        }
        character.is_flipped = self.is_flipped;
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_character_goes_into_a_file_and_comes_back() {
        let mut character = CustomCharacter { name: "모모".into(), tone: Tone::Shy, lines: vec!["안녕".into()], ..Default::default() };
        character.is_flipped = true;
        let text = serde_json::to_vec(&Shared::new(&character, b"png")).unwrap();
        let (shared, png) = Shared::parse(&text).unwrap();
        assert_eq!(png, b"png");
        let mut back = CustomCharacter::default();
        shared.apply(&mut back);
        assert_eq!((back.name.as_str(), back.tone, back.lines, back.is_flipped), ("모모", Tone::Shy, vec!["안녕".to_string()], true));
    }

    #[test]
    fn missing_fields_fall_back_and_other_files_are_refused() {
        let ok = format!(r#"{{"kind":"{KIND}","image":"{}","height":9999,"tone":"nope"}}"#, STANDARD.encode(b"x"));
        let (shared, _) = Shared::parse(ok.as_bytes()).unwrap();
        let mut c = CustomCharacter::default();
        shared.apply(&mut c);
        assert_eq!((c.height, c.tone), (200.0, Tone::Basic));
        assert!(Shared::parse(br#"{"kind":"other","image":""}"#).is_none());
        assert!(Shared::parse(br#"{"kind":"snow-world-character"}"#).is_none());
        assert!(Shared::parse(b"not json").is_none());
    }
}
