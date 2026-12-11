//! Which release is newer, read from GitHub's description of the latest release, and whether a download is intact.
//! Mirrors `Sources/App/ReleaseVersion.swift`.

use serde::Deserialize;
use sha2::{Digest, Sha256};

pub const FEED: &str = "https://api.github.com/repos/dltldn1234/Snow-World/releases/latest";

#[derive(Debug, Deserialize)]
pub struct Release {
    pub tag_name: String,
    #[serde(default)]
    pub assets: Vec<Asset>,
}

#[derive(Debug, Deserialize)]
pub struct Asset {
    pub name: String,
    pub browser_download_url: String,
    pub size: u64,
    /// For example "sha256:…"; files uploaded long ago have none.
    #[serde(default)]
    pub digest: Option<String>,
}

impl Release {
    pub fn parse(text: &str) -> Option<Release> {
        serde_json::from_str(text).ok()
    }

    pub fn asset(&self, name: &str) -> Option<&Asset> {
        self.assets.iter().find(|a| a.name == name)
    }
}

impl Asset {
    /// The right size, and the right contents when GitHub says what they are.
    pub fn is_intact(&self, bytes: &[u8]) -> bool {
        if bytes.len() as u64 != self.size {
            return false;
        }
        match self.digest.as_deref().and_then(|d| d.strip_prefix("sha256:")) {
            Some(expected) => {
                let found: String = Sha256::digest(bytes).iter().map(|b| format!("{b:02x}")).collect();
                found.eq_ignore_ascii_case(expected)
            }
            None => true,
        }
    }
}

/// "v0.3.0" or "0.3" as numbers, with missing parts as zero.
fn numbers(version: &str) -> Option<[u64; 3]> {
    let mut parts = [0; 3];
    let text = version.trim().trim_start_matches('v');
    for (index, part) in text.split('.').enumerate() {
        *parts.get_mut(index)? = part.parse().ok()?;
    }
    Some(parts)
}

pub fn is_newer(tag: &str, current: &str) -> bool {
    matches!((numbers(tag), numbers(current)), (Some(new), Some(old)) if new > old)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn versions_compare_as_numbers() {
        assert!(is_newer("v0.10.0", "0.9.9"));
        assert!(is_newer("v1.0", "0.3.0"));
        assert!(!is_newer("v0.3.0", "0.3.0"));
        assert!(!is_newer("v0.2.9", "0.3.0"));
        assert!(!is_newer("nightly", "0.3.0"));
        assert!(!is_newer("v1.2.3.4", "0.3.0"));
    }

    #[test]
    fn a_release_is_read_and_its_download_checked() {
        let text = r#"{"tag_name":"v0.4.0","assets":[
            {"name":"SnowWorld.exe","browser_download_url":"https://example.com/a.exe","size":3,
             "digest":"sha256:ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"},
            {"name":"SnowWorld.zip","browser_download_url":"https://example.com/a.zip","size":1}]}"#;
        let release = Release::parse(text).unwrap();
        assert_eq!(release.tag_name, "v0.4.0");
        let exe = release.asset("SnowWorld.exe").unwrap();
        assert!(exe.is_intact(b"abc"));
        assert!(!exe.is_intact(b"abd"));
        assert!(!exe.is_intact(b"abcd"));
        assert!(release.asset("SnowWorld.zip").unwrap().is_intact(b"x"));
        assert!(release.asset("other").is_none());
    }
}
