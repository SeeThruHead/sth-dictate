use crate::hotkey::KeyState;

pub fn command(line: &str) -> Option<KeyState> {
    match line.trim() {
        "press" => Some(KeyState::Down),
        "release" => Some(KeyState::Up),
        _ => None,
    }
}

pub fn line(word: &str) -> Result<String, String> {
    command(word).map(|_| format!("{word}\n")).ok_or_else(|| format!("expected press or release, not \"{word}\""))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn press_and_release_are_the_hotkey_going_down_and_up() {
        assert_eq!(command("press\n"), Some(KeyState::Down));
        assert_eq!(command("release"), Some(KeyState::Up));
        assert_eq!(command("pin on"), None);
    }

    #[test]
    fn each_travels_as_one_line() {
        assert_eq!(line("press"), Ok("press\n".into()));
        assert_eq!(line("release").ok().as_deref().and_then(command), Some(KeyState::Up));
        assert!(line("hold").is_err());
    }
}
