//! Settings and characters, kept as files in one folder. Nothing leaves this computer.

use crate::sim::{voice::Tone, Character};
use image::RgbaImage;
use serde::{de::DeserializeOwned, Deserialize, Deserializer, Serialize};
use std::{
    collections::HashMap,
    fs, io,
    path::{Path, PathBuf},
    sync::Arc,
};

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct Settings {
    pub is_snowing: bool,
    pub accumulates_snow: bool,
    pub intensity: f64,
    pub santa_event_enabled: bool,
    pub desktop_overlay_enabled: bool,
    pub desktop_interaction_mode_enabled: bool,
    pub side_panel_enabled: bool,
}

impl Default for Settings {
    fn default() -> Self {
        Settings {
            is_snowing: true,
            accumulates_snow: true,
            intensity: 0.72,
            santa_event_enabled: true,
            desktop_overlay_enabled: true,
            desktop_interaction_mode_enabled: true,
            side_panel_enabled: true,
        }
    }
}

/// The same fields as `CustomCharacter` of the macOS app.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct CustomCharacter {
    pub id: String,
    pub height: f64,
    pub is_flipped: bool,
    pub is_shown: bool,
    #[serde(deserialize_with = "lenient")]
    pub name: String,
    #[serde(deserialize_with = "lenient")]
    pub tone: Tone,
    /// What it says instead of the built-in lines.
    #[serde(deserialize_with = "lenient")]
    pub lines: Vec<String>,
}

/// A tone this version does not know, say, must not lose the whole list.
fn lenient<'de, D: Deserializer<'de>, T: DeserializeOwned + Default>(source: D) -> Result<T, D::Error> {
    Ok(serde_json::from_value(serde_json::Value::deserialize(source)?).unwrap_or_default())
}

impl CustomCharacter {
    pub const HEIGHTS: (f64, f64) = (50.0, 200.0);
    pub const NAME_LIMIT: usize = 20;
    /// More than this would not fit in a speech bubble.
    pub const LINE_LIMIT: usize = 60;

    pub fn clean_name(name: &str) -> String {
        name.trim().chars().take(Self::NAME_LIMIT).collect()
    }

    /// One line of text becomes one thing to say.
    pub fn lines_from(text: &str) -> Vec<String> {
        let tidy = |line: &str| line.trim().chars().take(Self::LINE_LIMIT).collect();
        text.lines().map(tidy).filter(|line: &String| !line.is_empty()).collect()
    }
}

impl Default for CustomCharacter {
    fn default() -> Self {
        CustomCharacter {
            id: String::new(),
            height: 96.0,
            is_flipped: false,
            is_shown: true,
            name: String::new(),
            tone: Tone::Basic,
            lines: vec![],
        }
    }
}

pub struct Model {
    folder: PathBuf,
    pub settings: Settings,
    pub characters: Vec<CustomCharacter>,
    pub images: HashMap<String, Arc<RgbaImage>>,
    /// Changes whenever the characters do.
    pub revision: u64,
}

impl Model {
    pub fn load(folder: PathBuf) -> Self {
        let settings = read(&folder.join("settings.json"));
        let saved: Vec<CustomCharacter> = read(&folder.join("Characters/characters.json"));
        let mut model = Model { folder, settings, characters: vec![], images: HashMap::new(), revision: 1 };
        for character in saved {
            if let Ok(picture) = image::open(model.file(&character.id)) {
                model.images.insert(character.id.clone(), Arc::new(picture.into_rgba8()));
                model.characters.push(character);
            }
        }
        model
    }

    pub fn change_settings(&mut self, change: impl FnOnce(&mut Settings)) -> io::Result<()> {
        change(&mut self.settings);
        write(&self.folder.join("settings.json"), &self.settings)
    }

    /// Saves a cutout as a new character and returns its id.
    /// A sharper copy, if there is one, is kept beside it for drawing the character big.
    pub fn add(&mut self, cutout: RgbaImage, large: Option<&RgbaImage>) -> io::Result<String> {
        let now = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).unwrap_or_default();
        let id = format!("{:x}", now.as_nanos() + self.characters.len() as u128);
        fs::create_dir_all(self.folder.join("Characters"))?;
        cutout.save(self.file(&id)).map_err(io::Error::other)?;
        if let Some(large) = large.filter(|l| l.width() > cutout.width()) {
            large.save(self.large_file(&id)).map_err(io::Error::other)?;
        }
        self.images.insert(id.clone(), Arc::new(cutout));
        self.characters.push(CustomCharacter { id: id.clone(), ..Default::default() });
        self.save_characters()?;
        Ok(id)
    }

    pub fn change_character(&mut self, id: &str, change: impl FnOnce(&mut CustomCharacter)) -> io::Result<()> {
        match self.characters.iter_mut().find(|c| c.id == id) {
            Some(character) => change(character),
            None => return Ok(()),
        }
        self.save_characters()
    }

    /// Forgets a character and returns the app's copy of its picture, for the caller to recycle.
    pub fn remove(&mut self, id: &str) -> io::Result<PathBuf> {
        self.characters.retain(|c| c.id != id);
        self.images.remove(id);
        self.save_characters()?;
        Ok(self.file(id))
    }

    /// The ones to show, sized for the desktop.
    pub fn visible(&self) -> Vec<Character> {
        self.characters
            .iter()
            .filter(|c| c.is_shown)
            .filter_map(|c| {
                let picture = self.images.get(&c.id)?;
                let ratio = (picture.width() as f64 / picture.height().max(1) as f64).clamp(0.25, 3.0);
                Some(Character {
                    id: c.id.clone(),
                    width: c.height * ratio,
                    height: c.height,
                    name: c.name.clone(),
                    tone: c.tone,
                    lines: c.lines.clone(),
                })
            })
            .collect()
    }

    /// The sharpest picture there is of a character, as a PNG file's bytes.
    pub fn picture_bytes(&self, id: &str) -> Option<Vec<u8>> {
        fs::read(self.large_file(id)).or_else(|_| fs::read(self.file(id))).ok()
    }

    fn file(&self, id: &str) -> PathBuf {
        self.folder.join("Characters").join(format!("{id}.png"))
    }

    /// Characters added before sharper copies were kept have none; they are drawn from the everyday one.
    pub fn large_file(&self, id: &str) -> PathBuf {
        self.folder.join("Characters").join(format!("{id}-large.png"))
    }

    fn save_characters(&mut self) -> io::Result<()> {
        self.revision += 1;
        write(&self.folder.join("Characters/characters.json"), &self.characters)
    }
}

/// A damaged file is set aside rather than overwritten.
fn read<T: DeserializeOwned + Default>(path: &Path) -> T {
    let Ok(data) = fs::read(path) else { return T::default() };
    serde_json::from_slice(&data).unwrap_or_else(|_| {
        let _ = fs::rename(path, path.with_extension("damaged.json"));
        T::default()
    })
}

fn write<T: Serialize>(path: &Path, value: &T) -> io::Result<()> {
    if let Some(folder) = path.parent() {
        fs::create_dir_all(folder)?;
    }
    let draft = path.with_extension("tmp");
    fs::write(&draft, serde_json::to_vec_pretty(value)?)?;
    fs::rename(draft, path)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn older_and_newer_files_still_load() {
        let json = r#"[{"id":"A","height":120},{"id":"B","name":"모모","tone":"pirate","lines":null},
            {"id":"C","tone":"cool","lines":["우라!"]}]"#;
        let all: Vec<CustomCharacter> = serde_json::from_str(json).unwrap();
        assert_eq!((all[0].height, all[0].tone, all[0].is_shown), (120.0, Tone::Basic, true));
        assert_eq!((all[1].name.as_str(), all[1].tone, all[1].lines.len()), ("모모", Tone::Basic, 0));
        assert_eq!((all[2].tone, all[2].lines.join("")), (Tone::Cool, "우라!".into()));
        assert_eq!(CustomCharacter::lines_from("  우라! \r\n\r\n\t\n야하 "), ["우라!", "야하"]);
    }

    #[test]
    fn everything_survives_a_restart_and_damaged_files_are_kept() {
        let folder = std::env::temp_dir().join(format!("snow-world-test-{}", std::process::id()));
        let mut model = Model::load(folder.clone());
        model.change_settings(|s| s.intensity = 0.3).unwrap();
        let first = model.add(RgbaImage::from_pixel(40, 80, image::Rgba([9, 8, 7, 255])), None).unwrap();
        let second = model.add(RgbaImage::new(30, 30), Some(&RgbaImage::new(60, 60))).unwrap();
        model.change_character(&first, |c| c.height = 120.0).unwrap();
        let file = model.remove(&second).unwrap();
        assert!(file.ends_with(format!("{second}.png")) && file.exists());
        assert!(model.large_file(&second).exists() && !model.large_file(&first).exists());

        let again = Model::load(folder.clone());
        assert_eq!(again.settings.intensity, 0.3);
        assert_eq!(again.visible(), [Character { id: first, width: 60.0, height: 120.0, ..Default::default() }]);

        fs::write(folder.join("settings.json"), "{ broken").unwrap();
        assert_eq!(Model::load(folder.clone()).settings, Settings::default());
        assert!(folder.join("settings.damaged.json").exists());
        fs::remove_dir_all(folder).unwrap();
    }
}
