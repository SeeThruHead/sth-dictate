use crate::desktop::{self, DEFAULT_APP, DEFAULT_PASTE, Delivery};
use crate::hotkey::KEY_F18;
use serde::Deserialize;
use std::collections::BTreeMap;
use std::path::{Path, PathBuf};

const STHDEV_WHISPER: &str = "http://192.168.0.149:8000/v1";

#[derive(Clone, Debug, Deserialize, PartialEq)]
#[serde(from = "SettingsFile")]
pub struct Settings {
    pub endpoints: Vec<String>,
    pub model: Option<String>,
    pub hotkey: u16,
    pub hotkey_label: String,
    pub microphone: Option<String>,
    pub sounds: Option<PathBuf>,
    pub delivery: Delivery,
    pub paste_keys: BTreeMap<String, String>,
    pub pause_seconds: f64,
    pub voice_level: f64,
}

#[derive(Deserialize)]
#[serde(default, deny_unknown_fields)]
struct SettingsFile {
    endpoints: Vec<String>,
    endpoint: Option<String>,
    model: Option<String>,
    hotkey: u16,
    hotkey_label: String,
    microphone: Option<String>,
    sounds: Option<PathBuf>,
    delivery: Delivery,
    paste_keys: BTreeMap<String, String>,
    pause_seconds: f64,
    voice_level: f64,
}

impl Default for Settings {
    fn default() -> Settings {
        Settings {
            endpoints: vec![STHDEV_WHISPER.into()],
            model: None,
            hotkey: KEY_F18,
            hotkey_label: "Right ⌘".into(),
            microphone: None,
            sounds: None,
            delivery: Delivery::Paste,
            paste_keys: BTreeMap::from([(DEFAULT_APP.to_string(), DEFAULT_PASTE.to_string())]),
            pause_seconds: 1.0,
            voice_level: 150.0,
        }
    }
}

impl Default for SettingsFile {
    fn default() -> SettingsFile {
        let settings = Settings::default();
        SettingsFile {
            endpoints: vec![],
            endpoint: None,
            model: settings.model,
            hotkey: settings.hotkey,
            hotkey_label: settings.hotkey_label,
            microphone: settings.microphone,
            sounds: settings.sounds,
            delivery: settings.delivery,
            paste_keys: settings.paste_keys,
            pause_seconds: settings.pause_seconds,
            voice_level: settings.voice_level,
        }
    }
}

impl From<SettingsFile> for Settings {
    fn from(file: SettingsFile) -> Settings {
        Settings {
            endpoints: endpoints_with_the_single_one(file.endpoints, file.endpoint),
            model: file.model,
            hotkey: file.hotkey,
            hotkey_label: file.hotkey_label,
            microphone: file.microphone,
            sounds: file.sounds,
            delivery: file.delivery,
            paste_keys: file.paste_keys,
            pause_seconds: file.pause_seconds,
            voice_level: file.voice_level,
        }
    }
}

fn endpoints_with_the_single_one(listed: Vec<String>, single: Option<String>) -> Vec<String> {
    let missing = single.filter(|endpoint| !listed.contains(endpoint));
    let merged: Vec<String> = listed.into_iter().chain(missing).collect();
    if merged.is_empty() {
        return Settings::default().endpoints;
    }
    merged
}

impl Settings {
    pub fn file(home: &Path) -> PathBuf {
        home.join(".config/sth-dictate/settings.json")
    }

    pub fn parse(text: &str, file: &Path) -> Result<Settings, String> {
        let settings: Settings =
            serde_json::from_str(text).map_err(|error| format!("{} is not valid: {error}", file.display()))?;
        let broken =
            settings.paste_keys.iter().find_map(|(app, combo)| desktop::key_codes(combo).err().map(|why| (app, why)));
        match broken {
            Some((app, why)) => Err(format!("{}: paste_keys for {app}: {why}", file.display())),
            None => Ok(settings),
        }
    }

    pub fn load(home: &Path) -> Result<Settings, String> {
        let file = Settings::file(home);
        std::fs::read_to_string(&file).map_or_else(|_| Ok(Settings::default()), |text| Settings::parse(&text, &file))
    }

    pub fn sounds_dir(&self, home: &Path) -> PathBuf {
        self.sounds.clone().unwrap_or_else(|| home.join(".local/share/sounds/sth-dictate"))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn parsed(text: &str) -> Settings {
        Settings::parse(text, Path::new("s.json")).unwrap()
    }

    #[test]
    fn missing_fields_take_the_defaults() {
        assert_eq!(parsed(r#"{"model":"turbo"}"#), Settings { model: Some("turbo".into()), ..Settings::default() });
    }

    #[test]
    fn endpoints_are_tried_in_the_order_written() {
        assert_eq!(parsed(r#"{"endpoints":["http://a/v1","http://b/v1"]}"#).endpoints, ["http://a/v1", "http://b/v1"]);
    }

    #[test]
    fn a_single_endpoint_from_an_older_file_is_kept() {
        assert_eq!(parsed(r#"{"endpoint":"http://old/v1"}"#).endpoints, ["http://old/v1"]);
        assert_eq!(
            parsed(r#"{"endpoint":"http://old/v1","endpoints":["http://a/v1"]}"#).endpoints,
            ["http://a/v1", "http://old/v1"]
        );
        assert_eq!(parsed(r#"{"endpoint":"http://a/v1","endpoints":["http://a/v1"]}"#).endpoints, ["http://a/v1"]);
    }

    #[test]
    fn an_empty_list_means_the_default_server() {
        assert_eq!(parsed(r#"{"endpoints":[]}"#).endpoints, [STHDEV_WHISPER]);
    }

    #[test]
    fn delivery_can_be_set_to_typing() {
        assert_eq!(parsed(r#"{"delivery":"type"}"#).delivery, Delivery::Type);
        assert_eq!(Settings::default().delivery, Delivery::Paste);
    }

    #[test]
    fn paste_keys_are_checked_when_the_file_is_read() {
        let error = Settings::parse(r#"{"paste_keys":{"wow.exe":"ctlr+v"}}"#, Path::new("s.json")).unwrap_err();
        assert!(error.starts_with("s.json: paste_keys for wow.exe: \"ctlr+v\" has an unknown modifier"));
    }

    #[test]
    fn a_misspelt_field_is_an_error_naming_the_file() {
        let error = Settings::parse(r#"{"endpont":"x"}"#, Path::new("/home/s/settings.json")).unwrap_err();
        assert!(error.starts_with("/home/s/settings.json is not valid"));
    }

    #[test]
    fn sounds_default_to_the_shared_folder() {
        assert_eq!(
            Settings::default().sounds_dir(Path::new("/h")),
            PathBuf::from("/h/.local/share/sounds/sth-dictate")
        );
    }
}
