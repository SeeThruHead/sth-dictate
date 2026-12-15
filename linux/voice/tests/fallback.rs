use std::io::{BufRead, BufReader, Read, Write};
use std::net::{TcpListener, TcpStream};
use std::time::{Duration, Instant};
use sth_voice::transcription::{Transcriber, Transcript, Whisper};
use sth_voice::wav;

fn whisper_server(answer: &'static str) -> String {
    let listener = TcpListener::bind("127.0.0.1:0").expect("a free port");
    let address = listener.local_addr().expect("its address");
    std::thread::spawn(move || listener.incoming().filter_map(Result::ok).for_each(|stream| reply(stream, answer)));
    format!("http://{address}/v1")
}

fn reply(stream: TcpStream, answer: &str) {
    let mut reader = BufReader::new(stream.try_clone().expect("a second handle"));
    let headers: Vec<String> =
        reader.by_ref().lines().map_while(Result::ok).take_while(|line| !line.is_empty()).collect();
    let length = headers.iter().find_map(|line| content_length(line)).unwrap_or_default();
    let mut body = vec![0; length];
    let _ = reader.read_exact(&mut body);
    let response = format!(
        "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\n\r\n{answer}",
        answer.len()
    );
    let _ = (&stream).write_all(response.as_bytes());
}

fn content_length(header: &str) -> Option<usize> {
    let (name, value) = header.split_once(':')?;
    name.eq_ignore_ascii_case("content-length").then(|| value.trim().parse().ok()).flatten()
}

fn dead_server() -> String {
    let listener = TcpListener::bind("127.0.0.1:0").expect("a free port");
    let address = listener.local_addr().expect("its address");
    drop(listener);
    format!("http://{address}/v1")
}

struct Stuck {
    endpoint: String,
    _listener: TcpListener,
    _queued: Vec<TcpStream>,
}

fn stuck_server() -> Stuck {
    let listener = TcpListener::bind("127.0.0.1:0").expect("a free port");
    let address = listener.local_addr().expect("its address");
    let queued = std::iter::repeat_with(|| TcpStream::connect_timeout(&address, Duration::from_millis(200)))
        .take(1024)
        .map_while(Result::ok)
        .collect();
    Stuck { endpoint: format!("http://{address}/v1"), _listener: listener, _queued: queued }
}

fn speech() -> Vec<u8> {
    wav::wav(&wav::silence(1.0))
}

#[test]
fn a_dead_first_server_falls_through_to_the_second_which_transcribes() {
    let dead = dead_server();
    let alive = whisper_server(r#"{"text":" hello from the second server "}"#);
    let whisper = Whisper { endpoints: vec![dead, alive.clone()], model: None };
    let transcript = whisper.transcribe(&speech(), None);
    assert_eq!(transcript, Ok(Transcript { text: "hello from the second server".into(), endpoint: alive }));
}

#[test]
fn the_server_that_answered_last_is_asked_first() {
    let first = whisper_server(r#"{"text":"first"}"#);
    let second = whisper_server(r#"{"text":"second"}"#);
    let whisper = Whisper { endpoints: vec![first, second.clone()], model: None };
    let transcript = whisper.transcribe(&speech(), Some(&second)).map(|transcript| transcript.text);
    assert_eq!(transcript, Ok("second".into()));
}

#[test]
fn a_server_that_never_answers_the_connection_costs_little() {
    let silent = stuck_server();
    let alive = whisper_server(r#"{"text":"made it"}"#);
    let started = Instant::now();
    let transcript =
        Whisper { endpoints: vec![silent.endpoint.clone(), alive], model: None }.transcribe(&speech(), None);
    let waited = started.elapsed();
    assert_eq!(transcript.map(|transcript| transcript.text), Ok("made it".into()));
    assert!(waited >= Duration::from_millis(1500), "the stuck server answered after {waited:?}");
    assert!(waited < Duration::from_secs(4), "took {waited:?}");
}

#[test]
fn when_no_server_answers_each_one_is_named() {
    let (first, second) = (dead_server(), dead_server());
    let failure = Whisper { endpoints: vec![first, second], model: None }.transcribe(&speech(), None).unwrap_err();
    assert_eq!(failure.matches("could not reach it").count(), 2, "{failure}");
}
