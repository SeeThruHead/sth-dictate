use std::path::{Path, PathBuf};

pub fn file(home: &Path) -> PathBuf {
    home.join(".local/state/sth-dictate/answered-by")
}

pub fn load(file: &Path) -> Option<String> {
    std::fs::read_to_string(file).ok().map(|text| text.trim().to_string()).filter(|endpoint| !endpoint.is_empty())
}

pub fn save(file: &Path, endpoint: &str) {
    let _ = file.parent().map(std::fs::create_dir_all);
    let _ = std::fs::write(file, endpoint);
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_endpoint_that_answered_is_kept_in_a_file() {
        let dir = std::env::temp_dir().join(format!("sth-dictate-answered-{}", std::process::id()));
        save(&file(&dir), "http://192.168.0.149:8000/v1");
        assert_eq!(load(&file(&dir)), Some("http://192.168.0.149:8000/v1".into()));
        let _ = std::fs::remove_dir_all(&dir);
        assert_eq!(load(&file(&dir)), None);
    }
}
