use serde::Deserialize;
use std::time::Duration;

const PATH: &str = "/audio/transcriptions";
const CONNECT_TIMEOUT: Duration = Duration::from_secs(2);
const REQUEST_TIMEOUT: Duration = Duration::from_secs(60);
const BOUNDARY: &str = "sthdictate-boundary-7f3a9c";

#[derive(Deserialize)]
struct Answer {
    text: String,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Transcript {
    pub text: String,
    pub endpoint: String,
}

#[derive(Clone, Debug, PartialEq)]
pub enum Attempt {
    Answered(String),
    Unreachable(String),
    ServerError(String),
    Rejected(String),
}

pub fn transcription_url(endpoint: &str) -> Result<String, String> {
    let base = endpoint.trim().trim_end_matches('/');
    let full = if base.ends_with(PATH) { base.to_string() } else { format!("{base}{PATH}") };
    let host = full.strip_prefix("http://").or_else(|| full.strip_prefix("https://")).unwrap_or("");
    if host.is_empty() || host.starts_with('/') {
        return Err("Endpoint must be an http(s) URL, like http://host:8000/v1".into());
    }
    Ok(full)
}

pub fn server_label(endpoint: &str) -> String {
    let trimmed = endpoint.trim();
    let after_scheme = trimmed.split_once("://").map_or(trimmed, |(_, rest)| rest);
    after_scheme.split('/').next().unwrap_or_default().to_string()
}

pub fn endpoint_order(endpoints: &[String], answered_last: Option<&str>) -> Vec<String> {
    let remembered = answered_last.filter(|last| endpoints.iter().any(|endpoint| endpoint == last));
    let rest = endpoints.iter().filter(|endpoint| Some(endpoint.as_str()) != remembered).cloned();
    remembered.map(str::to_string).into_iter().chain(rest).collect()
}

pub fn first_answer(order: &[String], attempt: &dyn Fn(&str) -> Attempt) -> Result<Transcript, String> {
    try_in_turn(order, attempt, Vec::new())
}

fn try_in_turn(
    order: &[String],
    attempt: &dyn Fn(&str) -> Attempt,
    failures: Vec<String>,
) -> Result<Transcript, String> {
    let Some((endpoint, rest)) = order.split_first() else {
        return Err(gave_up(&failures));
    };
    match attempt(endpoint) {
        Attempt::Answered(text) => Ok(Transcript { text, endpoint: endpoint.clone() }),
        Attempt::Rejected(why) => Err(format!("{}: {why}", server_label(endpoint))),
        Attempt::Unreachable(why) | Attempt::ServerError(why) => {
            try_in_turn(rest, attempt, [failures, vec![format!("{}: {why}", server_label(endpoint))]].concat())
        }
    }
}

fn gave_up(failures: &[String]) -> String {
    if failures.is_empty() {
        return "No Whisper endpoint is set".into();
    }
    failures.join("; ")
}

pub fn multipart(audio: &[u8], model: Option<&str>) -> (String, Vec<u8>) {
    let field = |name: &str, value: &str| {
        format!("--{BOUNDARY}\r\nContent-Disposition: form-data; name=\"{name}\"\r\n\r\n{value}\r\n").into_bytes()
    };
    let file_head = format!(
        "--{BOUNDARY}\r\nContent-Disposition: form-data; name=\"file\"; filename=\"audio.wav\"\r\nContent-Type: audio/wav\r\n\r\n"
    );
    let parts = [
        model.map(|name| field("model", name)).unwrap_or_default(),
        field("response_format", "json"),
        file_head.into_bytes(),
        audio.to_vec(),
        b"\r\n".to_vec(),
        format!("--{BOUNDARY}--\r\n").into_bytes(),
    ];
    (format!("multipart/form-data; boundary={BOUNDARY}"), parts.concat())
}

pub fn one_paragraph(text: &str) -> String {
    text.split_whitespace().collect::<Vec<_>>().join(" ")
}

pub fn transcript_text(status: u16, body: &str) -> Result<String, String> {
    if !(200..300).contains(&status) {
        return Err(format!("Server answered {status}: {}", body.chars().take(300).collect::<String>()));
    }
    serde_json::from_str::<Answer>(body)
        .map(|answer| one_paragraph(&answer.text))
        .map_err(|_| "Server answered without a JSON \"text\" field".to_string())
}

pub fn attempt_from_answer(status: u16, body: &str) -> Attempt {
    match transcript_text(status, body) {
        Ok(text) => Attempt::Answered(text),
        Err(why) if status >= 500 => Attempt::ServerError(why),
        Err(why) => Attempt::Rejected(why),
    }
}

pub trait Transcriber: Send + Sync {
    fn transcribe(&self, audio: &[u8], answered_last: Option<&str>) -> Result<Transcript, String>;
}

pub struct Whisper {
    pub endpoints: Vec<String>,
    pub model: Option<String>,
}

impl Whisper {
    pub fn attempt(&self, endpoint: &str, audio: &[u8]) -> Attempt {
        let Ok(url) = transcription_url(endpoint) else {
            return Attempt::Unreachable("not an http(s) URL".into());
        };
        let (content_type, body) = multipart(audio, self.model.as_deref());
        let agent: ureq::Agent = ureq::Agent::config_builder()
            .timeout_connect(Some(CONNECT_TIMEOUT))
            .timeout_global(Some(REQUEST_TIMEOUT))
            .http_status_as_error(false)
            .build()
            .into();
        let mut response = match agent.post(&url).header("Content-Type", &content_type).send(&body[..]) {
            Ok(response) => response,
            Err(error) => return Attempt::Unreachable(format!("could not reach it: {error}")),
        };
        let status = response.status().as_u16();
        match response.body_mut().read_to_string() {
            Ok(text) => attempt_from_answer(status, &text),
            Err(error) => Attempt::Unreachable(format!("dropped the answer: {error}")),
        }
    }
}

impl Transcriber for Whisper {
    fn transcribe(&self, audio: &[u8], answered_last: Option<&str>) -> Result<Transcript, String> {
        first_answer(&endpoint_order(&self.endpoints, answered_last), &|endpoint| self.attempt(endpoint, audio))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn endpoints(names: &[&str]) -> Vec<String> {
        names.iter().map(|name| name.to_string()).collect()
    }

    #[test]
    fn endpoint_gets_the_transcription_path_once() {
        assert_eq!(transcription_url("http://h:8000/v1/").unwrap(), "http://h:8000/v1/audio/transcriptions");
        assert_eq!(
            transcription_url(" http://h:8000/v1/audio/transcriptions ").unwrap(),
            "http://h:8000/v1/audio/transcriptions"
        );
    }

    #[test]
    fn garbage_endpoint_is_rejected() {
        assert!(transcription_url("not a url").is_err());
        assert!(transcription_url("http:///v1").is_err());
    }

    #[test]
    fn a_server_reads_as_its_host_and_port() {
        assert_eq!(server_label("http://192.168.0.149:8000/v1"), "192.168.0.149:8000");
        assert_eq!(server_label(" https://whisper.sthloc.vip/v1/ "), "whisper.sthloc.vip");
    }

    #[test]
    fn the_endpoint_that_answered_last_is_tried_first() {
        let listed = endpoints(&["a", "b", "c"]);
        assert_eq!(endpoint_order(&listed, Some("c")), endpoints(&["c", "a", "b"]));
        assert_eq!(endpoint_order(&listed, None), listed);
        assert_eq!(endpoint_order(&listed, Some("gone")), listed);
    }

    #[test]
    fn unreachable_and_failing_servers_fall_through_to_the_next() {
        let answer = first_answer(&endpoints(&["http://a", "http://b", "http://c"]), &|endpoint| match endpoint {
            "http://a" => Attempt::Unreachable("refused".into()),
            "http://b" => Attempt::ServerError("Server answered 503".into()),
            _ => Attempt::Answered("hi".into()),
        });
        assert_eq!(answer, Ok(Transcript { text: "hi".into(), endpoint: "http://c".into() }));
    }

    #[test]
    fn a_rejected_request_stops_at_that_server() {
        let answer = first_answer(&endpoints(&["http://a", "http://b"]), &|endpoint| match endpoint {
            "http://a" => Attempt::Rejected("Server answered 400: bad".into()),
            _ => Attempt::Answered("never".into()),
        });
        assert_eq!(answer, Err("a: Server answered 400: bad".into()));
    }

    #[test]
    fn when_every_server_fails_each_reason_is_given() {
        let answer = first_answer(&endpoints(&["http://a", "http://b"]), &|_| Attempt::Unreachable("refused".into()));
        assert_eq!(answer, Err("a: refused; b: refused".into()));
        assert_eq!(first_answer(&[], &|_| Attempt::Answered("x".into())), Err("No Whisper endpoint is set".into()));
    }

    #[test]
    fn only_a_server_error_falls_back_among_answers() {
        assert_eq!(attempt_from_answer(200, r#"{"text":" hi "}"#), Attempt::Answered("hi".into()));
        assert!(matches!(attempt_from_answer(502, "bad gateway"), Attempt::ServerError(_)));
        assert!(matches!(attempt_from_answer(422, "{}"), Attempt::Rejected(_)));
        assert!(matches!(attempt_from_answer(200, "{}"), Attempt::Rejected(_)));
    }

    #[test]
    fn multipart_carries_audio_and_optional_model() {
        let (content_type, body) = multipart(b"AUDIO", Some("turbo"));
        let text = String::from_utf8_lossy(&body);
        assert!(content_type.ends_with(BOUNDARY));
        assert!(text.contains("name=\"model\"\r\n\r\nturbo"));
        assert!(text.contains("filename=\"audio.wav\"\r\nContent-Type: audio/wav\r\n\r\nAUDIO\r\n"));
        assert!(text.ends_with(&format!("--{BOUNDARY}--\r\n")));
        assert!(!String::from_utf8_lossy(&multipart(b"A", None).1).contains("name=\"model\""));
    }

    #[test]
    fn transcript_needs_success_and_a_text_field() {
        assert_eq!(transcript_text(200, r#"{"text":"hi"}"#).unwrap(), "hi");
        assert!(transcript_text(500, r#"{"text":"hi"}"#).unwrap_err().starts_with("Server answered 500"));
        assert!(transcript_text(200, "{}").is_err());
    }

    #[test]
    fn whisper_segments_become_one_paragraph() {
        let body = r#"{"text":" Hello, my name is Shane.\n I do not want\n to shout.\n"}"#;
        assert_eq!(transcript_text(200, body).unwrap(), "Hello, my name is Shane. I do not want to shout.");
    }
}
