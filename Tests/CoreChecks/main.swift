import DictateCore
import Foundation

struct Check {
    let name: String
    let passed: Bool
}

func check(_ name: String, _ condition: @autoclosure () -> Bool) -> Check {
    Check(name: name, passed: condition())
}

let rightCmd = Hotkey.rightCommand
let optionSpace = Hotkey(keyCode: 49, modifiers: ModifierFlag.option)
let down: KeyEvent = .flagsChanged(keyCode: 54, flags: ModifierFlag.command | 0x10)
let up: KeyEvent = .flagsChanged(keyCode: 54, flags: 0)

func signals(_ events: [KeyEvent], hotkey: Hotkey) -> [HotkeySignal] {
    events.reduce((HotkeyTracker(), [HotkeySignal]())) { acc, event in
        let (tracker, signal) = acc.0.step(event, hotkey: hotkey)
        return (tracker, acc.1 + (signal.map { [$0] } ?? []))
    }.1
}

func triggered(_ triggers: [Trigger]) -> [HotkeySignal] {
    triggers.reduce((HotkeyTracker(), [HotkeySignal]())) { acc, trigger in
        let (tracker, signal) = acc.0.trigger(trigger)
        return (tracker, acc.1 + (signal.map { [$0] } ?? []))
    }.1
}

func play(_ actions: [Action], from start: Session = Session()) -> (Session, [Effect]) {
    actions.reduce((start, [Effect]())) { acc, action in
        let (next, effects) = reduce(acc.0, action)
        return (next, acc.1 + effects)
    }
}

func tap(at t: Double) -> [Action] {
    [.hotkey(.pressed, at: t), .hotkey(.released, at: t + 0.1)]
}

let toggle = play(tap(at: 0) + tap(at: 5))
let hold = play([.hotkey(.pressed, at: 0), .hotkey(.released, at: 2)])
let shortcutMidDictation = play(tap(at: 0) + [.hotkey(.pressed, at: 3), .hotkey(.interrupted, at: 3.1)])
let shortcutAtStart = play([.hotkey(.pressed, at: 0), .hotkey(.interrupted, at: 0.1)])
let restartWhileTranscribing = play(tap(at: 0) + tap(at: 5) + tap(at: 5.3))
let outOfOrder = play(tap(at: 0) + tap(at: 2) + tap(at: 3) + tap(at: 4) + [
    .transcribed(id: 1, text: " second "), .transcribed(id: 0, text: "first"),
])
let failureKeepsOrder = play(tap(at: 0) + tap(at: 2) + tap(at: 3) + tap(at: 4) + [
    .transcribed(id: 1, text: "second"), .transcriptionFailed(id: 0, message: "down"),
])

func taps(_ times: [Double], width: Double = 0.01) -> [Action] {
    times.flatMap { [Action.hotkey(.pressed, at: $0), .hotkey(.released, at: $0 + width)] }
}

func kinds(_ effects: [Effect]) -> [String] {
    effects.map {
        switch $0 {
        case let .startCapture(id): "start\(id)"
        case let .stopCaptureAndTranscribe(id): "stop\(id)"
        case let .discardCapture(id): "discard\(id)"
        case .startStreaming: "stream-on"
        case .stopStreaming: "stream-off"
        case let .transcribePiece(id, _): "piece\(id)"
        case let .paste(text, streamed): streamed ? "send:\(text)" : "paste:\(text)"
        case let .report(message): "report:\(message)"
        }
    }
}

let burst = play(taps([0, 0.5, 1.0, 1.5, 2.0, 2.5]))
let stopThenInstantStart = play(taps([0, 3, 3.02]))
let instantTap = play(taps([0, 2], width: 0.001))
let releaseAndPressSameInstant = play([.hotkey(.pressed, at: 0), .hotkey(.released, at: 0.05), .hotkey(.pressed, at: 2), .hotkey(.released, at: 2.0), .hotkey(.pressed, at: 2.0), .hotkey(.released, at: 2.0)])
let lateResultsAfterBurst = play(taps([0, 0.5, 1.0, 1.5, 2.0, 2.5]) + [
    .transcribed(id: 2, text: "three"), .transcribed(id: 1, text: "two"), .transcribed(id: 0, text: "one"),
])
let doubleTap = play(taps([0, 0.2], width: 0.05))
let doubleTapOff = play(taps([5, 5.2], width: 0.05), from: doubleTap.0)
let singleTapWhileStreaming = play(taps([5, 6], width: 0.05), from: doubleTap.0)
let streamedPieces = play([.heard([1]), .heard([2]), .transcribed(id: 2, text: "second"), .transcribed(id: 1, text: "first")], from: doubleTap.0)
let heardWhenNotStreaming = play([.heard([1])])

func tone(_ level: Float) -> [Float] { (0..<listeningFrame).map { $0 % 2 == 0 ? level : -level } }
func listen(_ frames: [[Float]], tuning: Tuning = Tuning(pauseSeconds: 0.3, voiceLevel: 150.0 / 32767.0)) -> [Heard] {
    frames.reduce((Listener(), [Heard]())) { acc, frame in
        let (next, heard) = acc.0.hear(frame, tuning: tuning)
        return (next, acc.1 + (heard.map { [$0] } ?? []))
    }.1
}
let quietFrame = tone(10.0 / 32767.0)
let loudFrame = tone(2000.0 / 32767.0)
let sentence = listen(Array(repeating: quietFrame, count: 20) + Array(repeating: loudFrame, count: 20) + Array(repeating: quietFrame, count: 10))
let click = listen(Array(repeating: quietFrame, count: 10) + Array(repeating: loudFrame, count: 4) + Array(repeating: quietFrame, count: 15))
let roomNoise = listen(Array(repeating: tone(120.0 / 32767.0), count: 200))
let framed = frames(pending: [1, 2], chunk: Array(repeating: 0, count: 1000))
let psOutput = "    1     0 /sbin/launchd\n  500     1 /Applications/kitty.app/Contents/MacOS/kitty\n  600   500 /bin/zsh\n  700   600 /Users/s/.local/bin/herdr\n  800     1 /Applications/Google Chrome.app/Contents/MacOS/Google Chrome\n"
let running = processes(fromPS: psOutput)

let doubleDown = signals([down, down, up, up], hotkey: rightCmd)
let strayUp = signals([up, down, up], hotkey: rightCmd)
let fastFlutter = signals(Array(repeating: [down, up], count: 20).flatMap { $0 }, hotkey: rightCmd)

let multipartText = String(decoding: multipart(boundary: "B", audio: Data("WAV".utf8), model: "turbo").body, as: UTF8.self)
let noModelText = String(decoding: multipart(boundary: "B", audio: Data("WAV".utf8), model: "").body, as: UTF8.self)
let header = wav([0, 1, -1])

func close(_ a: [Float], _ b: [Float]) -> Bool { a.count == b.count && zip(a, b).allSatisfy { abs($0 - $1) < 0.0001 } }

func settingsSavedBefore(endpoint: String) -> DictateSettings? {
    let current = (try? JSONEncoder().encode(DictateSettings.initial)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
    let older = current.filter { $0.key != "endpoints" }.merging(["endpoint": endpoint]) { $1 }
    return (try? JSONSerialization.data(withJSONObject: older)).flatMap { try? JSONDecoder().decode(DictateSettings.self, from: $0) }
}

let savedRoundTrip = (try? JSONEncoder().encode(DictateSettings.initial.with(endpoints: ["http://a/v1", "http://b/v1"]))).flatMap { try? JSONDecoder().decode(DictateSettings.self, from: $0) }

let fakeAnswers: [String: Attempt] = ["http://a": .unreachable("refused"), "http://b": .serverError("Server answered 503"), "http://c": .answered("hi"), "http://r": .rejected("Server answered 400")]
let throughFailures = await firstAnswer(["http://a", "http://b", "http://c"]) { fakeAnswers[$0] ?? .unreachable("?") }
let stoppedAtRejection = await firstAnswer(["http://r", "http://c"]) { fakeAnswers[$0] ?? .unreachable("?") }
let allDown = await firstAnswer(["http://a", "http://a"]) { fakeAnswers[$0] ?? .unreachable("?") }
let noneSet = await firstAnswer([]) { fakeAnswers[$0] ?? .unreachable("?") }

let speech = wav(silence(seconds: 1))
let deadServer = "http://127.0.0.1:9/v1"
let secondServer = await stubWhisper(.text(" hello from the second server "))
let firstServer = await stubWhisper(.text("first"))
let stuckServer = await stubWhisper(.nothing)
let failingServer = await stubWhisper(.status(503))
let rejectingServer = await stubWhisper(.status(400))

func transcribed(_ endpoints: [String], answeredLast: String? = nil) async -> Result<Transcript, EndpointError> {
    await Whisper.transcribe(speech, settings: DictateSettings.initial.with(endpoints: endpoints), answeredLast: answeredLast)
}

let pastDeadServer = await transcribed([deadServer, secondServer.endpoint])
let stuckStarted = Date()
let pastStuckServer = await transcribed([stuckServer.endpoint, secondServer.endpoint])
let stuckCost = Date().timeIntervalSince(stuckStarted)
let pastFailingServer = await transcribed([failingServer.endpoint, secondServer.endpoint])
let rememberedFirst = await transcribed([firstServer.endpoint, secondServer.endpoint], answeredLast: secondServer.endpoint)
let rejected = await transcribed([rejectingServer.endpoint, secondServer.endpoint])
let testReport = await Whisper.test(settings: DictateSettings.initial.with(endpoints: [deadServer, secondServer.endpoint]))

let checks: [Check] = [
    check("end to end: a dead first server falls through to the second, which transcribes", pastDeadServer == .success(Transcript(text: "hello from the second server", endpoint: secondServer.endpoint))),
    check("end to end: a server that never answers costs about 2 s", pastStuckServer == .success(Transcript(text: "hello from the second server", endpoint: secondServer.endpoint)) && stuckCost >= 1.5 && stuckCost < 4),
    check("end to end: a server error falls through to the next server", (try? pastFailingServer.get().endpoint) == secondServer.endpoint),
    check("end to end: the server that answered last is asked first", (try? rememberedFirst.get().text) == "hello from the second server"),
    check("end to end: a rejected request stops at that server", (try? rejected.get()) == nil),
    check("end to end: the test reports each server", testReport.split(separator: "\n").count == 2 && testReport.contains("OK, answered in")),
    check("unreachable and failing servers fall through to the next", throughFailures == .success(Transcript(text: "hi", endpoint: "http://c"))),
    check("a rejected request stops at that server", stoppedAtRejection == .failure(.invalid("r: Server answered 400"))),
    check("when every server fails each reason is given", allDown == .failure(.invalid("a: refused; a: refused")) && noneSet == .failure(.invalid("No Whisper endpoint is set"))),
    check("only a server error falls back among answers", attemptFromAnswer(status: 200, body: Data(#"{"text":" hi "}"#.utf8)) == .answered("hi") && attemptFromAnswer(status: 502, body: Data("x".utf8)) == .serverError("Server answered 502: x") && attemptFromAnswer(status: 422, body: Data("x".utf8)) == .rejected("Server answered 422: x")),
    check("the endpoint that answered last is tried first", endpointOrder(["a", "b", "c"], answeredLast: "c") == ["c", "a", "b"] && endpointOrder(["a", "b"], answeredLast: nil) == ["a", "b"] && endpointOrder(["a", "b"], answeredLast: "gone") == ["a", "b"]),
    check("a server reads as its host and port", serverLabel("http://192.168.0.149:8000/v1") == "192.168.0.149:8000" && serverLabel(" https://whisper.sthloc.vip/v1/ ") == "whisper.sthloc.vip"),
    check("a single endpoint saved by an older version is kept", settingsSavedBefore(endpoint: "http://old:8000/v1")?.endpoints == ["http://old:8000/v1"]),
    check("an endpoint list survives saving", savedRoundTrip?.endpoints == ["http://a/v1", "http://b/v1"]),
    check("a single endpoint joins the list once, at the end", endpointsKeeping(listed: ["a"], single: "b") == ["a", "b"] && endpointsKeeping(listed: ["a"], single: "a") == ["a"] && endpointsKeeping(listed: [], single: nil) == [sthdevWhisper]),
    check("servers move up and down the list", reordered(["a", "b", "c"], moving: 2, by: -1) == ["a", "c", "b"] && reordered(["a", "b", "c"], moving: 0, by: 1) == ["b", "a", "c"] && reordered(["a", "b"], moving: 0, by: -1) == ["a", "b"] && reordered(["a", "b"], moving: 5, by: 1) == ["a", "b"]),
    check("right ⌘ press and release", signals([down, up], hotkey: rightCmd) == [.pressed, .released]),
    check("left ⌘ is not right ⌘", signals([.flagsChanged(keyCode: 55, flags: ModifierFlag.command | 0x08), .flagsChanged(keyCode: 55, flags: 0)], hotkey: rightCmd).isEmpty),
    check("right ⌘ used in a shortcut is an interruption", signals([down, .keyDown(keyCode: 8, flags: ModifierFlag.command | 0x10, isRepeat: false), up], hotkey: rightCmd) == [.pressed, .interrupted]),
    check("combo needs exact modifiers, ignores repeats", signals([.keyDown(keyCode: 49, flags: 0, isRepeat: false), .keyDown(keyCode: 49, flags: ModifierFlag.option, isRepeat: false), .keyDown(keyCode: 49, flags: ModifierFlag.option, isRepeat: true), .keyUp(keyCode: 49, flags: ModifierFlag.option)], hotkey: optionSpace) == [.pressed, .released]),
    check("tap starts, second tap stops", toggle.1 == [.startCapture(id: 0), .stopCaptureAndTranscribe(id: 0)] && !toggle.0.isRecording),
    check("holding then releasing stops", hold.1 == [.startCapture(id: 0), .stopCaptureAndTranscribe(id: 0)]),
    check("using ⌘ as a shortcut mid-dictation keeps recording", shortcutMidDictation.1 == [.startCapture(id: 0)] && shortcutMidDictation.0.isRecording),
    check("using ⌘ as a shortcut on the first press discards", shortcutAtStart.1 == [.startCapture(id: 0), .discardCapture(id: 0)] && !shortcutAtStart.0.isRecording),
    check("a new tap right after stopping starts a new recording", restartWhileTranscribing.1 == [.startCapture(id: 0), .stopCaptureAndTranscribe(id: 0), .startCapture(id: 1)] && restartWhileTranscribing.0.isTranscribing),
    check("results paste in the order spoken, trimmed", outOfOrder.1.filter { if case .paste = $0 { true } else { false } } == [.paste("first", streamed: false), .paste("second", streamed: false)]),
    check("a failure is reported and later results still paste", failureKeepsOrder.1.suffix(2) == [.report("down"), .paste("second", streamed: false)]),
    check("empty transcripts paste nothing", reduce(Session(nextId: 1), .transcribed(id: 0, text: "  ")).1.isEmpty),
    check("wav header is 16 kHz mono PCM", header.count == 50 && String(data: header.prefix(4), encoding: .ascii) == "RIFF" && Array(header[24..<28]) == [0x80, 0x3e, 0, 0] && Array(header[44..<50]) == [0, 0, 1, 0, 0xff, 0xff]),
    check("pcm clamps and scales", pcm16([2, -2, 0]) == [Int16.max, -Int16.max, 0]),
    check("endpoint gets the transcription path once", (try? transcriptionURL("http://h:8000/v1/").get().absoluteString) == "http://h:8000/v1/audio/transcriptions" && (try? transcriptionURL("http://h:8000/v1/audio/transcriptions").get().absoluteString) == "http://h:8000/v1/audio/transcriptions"),
    check("garbage endpoint is rejected", (try? transcriptionURL("not a url").get()) == nil),
    check("multipart carries audio and optional model", multipartText.contains("name=\"model\"\r\n\r\nturbo") && multipartText.contains("filename=\"audio.wav\"\r\nContent-Type: audio/wav\r\n\r\nWAV\r\n") && multipartText.hasSuffix("--B--\r\n") && !noModelText.contains("name=\"model\"")),
    check("transcript needs success and a text field", (try? transcriptText(status: 200, body: Data(#"{"text":"hi"}"#.utf8)).get()) == "hi" && (try? transcriptText(status: 500, body: Data("boom".utf8)).get()) == nil && (try? transcriptText(status: 200, body: Data("{}".utf8)).get()) == nil),
    check("taps half a second apart give separate recordings", kinds(burst.1) == ["start0", "stop0", "start1", "stop1", "start2", "stop2"] && !burst.0.isRecording),
    check("a double tap turns streaming on and drops the tap recording", kinds(doubleTap.1) == ["start0", "discard0", "stream-on"] && doubleTap.0.isStreaming && !doubleTap.0.isRecording),
    check("a second double tap turns streaming off", kinds(doubleTapOff.1) == ["stream-off"] && !doubleTapOff.0.isStreaming),
    check("a single tap while streaming does nothing", singleTapWhileStreaming.1.isEmpty && singleTapWhileStreaming.0.isStreaming),
    check("speech heard while streaming is sent in order", kinds(streamedPieces.1) == ["piece1", "piece2", "send:first", "send:second"] && streamedPieces.0.streamed.isEmpty),
    check("speech heard when not streaming is dropped", heardWhenNotStreaming.1.isEmpty),
    check("a pause after speech sends it with a little before and after", sentence.count == 2 && sentence[0] == .speaking && { if case let .piece(samples) = sentence[1] { return samples.count == 32 * listeningFrame }; return false }()),
    check("a short click is noise", click == [.speaking, .noise]),
    check("room noise never starts speech", roomNoise.isEmpty),
    check("audio is cut into 30 ms frames with the rest kept", framed.frames.count == 2 && framed.rest.count == 42 && framed.frames[0].prefix(2) == [1, 2]),
    check("whisper filler heard in silence is recognised", isFiller(" Thank you. ") && isFiller("you") && isFiller("...") && !isFiller("thank you, now restart the stack")),
    check("a tap 20 ms after stopping starts a new recording", kinds(stopThenInstantStart.1) == ["start0", "stop0", "start1"] && stopThenInstantStart.0.isRecording),
    check("a 1 ms tap still counts", kinds(instantTap.1) == ["start0", "stop0"]),
    check("release and next press in the same instant both register", kinds(releaseAndPressSameInstant.1) == ["start0", "stop0", "start1"]),
    check("results from a fast burst paste in spoken order", kinds(lateResultsAfterBurst.1).filter { $0.hasPrefix("paste") } == ["paste:one", "paste:two", "paste:three"]),
    check("a repeated down without an up triggers once", doubleDown == [.pressed, .released]),
    check("a stray up before any down is ignored", strayUp == [.pressed, .released]),
    check("20 fast taps give 20 press and release pairs", fastFlutter.count == 40 && fastFlutter.enumerated().allSatisfy { $0.element == ($0.offset % 2 == 0 ? .pressed : .released) }),
    check("whisper segments become one paragraph", (try? transcriptText(status: 200, body: Data(#"{"text":" Hello, my name is Shane.\n I do not want\n to shout.\n"}"#.utf8)).get()) == "Hello, my name is Shane. I do not want to shout."),
    check("quiet audio is raised to near full scale", close(louder([0.1, -0.05]), [0.9, -0.45])),
    check("very quiet audio is raised at most 20 times", close(louder([0.01]), [0.2])),
    check("a recording under 0.3 s is too short to send", tooShort(Array(repeating: 0, count: 4_000)) && !tooShort(Array(repeating: 0, count: 5_000))),
    check("silence is left alone", louder([0.0005, 0]) == [0.0005, 0]),
    check("press and release from outside act as the hotkey, once each", triggered([.press, .press, .release, .release]) == [.pressed, .released]),
    check("each trigger has its own notification", Trigger.allCases.map(\.notification) == ["com.sth.dictate.press", "com.sth.dictate.release"] && Trigger(rawValue: "press") == .press),
    check("hotkey names read naturally", hotkeyName(rightCmd, keyName: { _ in "?" }) == "Right ⌘" && hotkeyName(optionSpace, keyName: { _ in "Space" }) == "⌥Space"),
    check("the focused pane comes from herdr pane current", herdrPaneID(Data(#"{"id":"cli:pane:current","result":{"pane":{"focused":true,"pane_id":"wB:p1"}}}"#.utf8)) == "wB:p1" && herdrPaneID(Data(#"{"error":"no server"}"#.utf8)) == nil),
    check("an agent in the focused pane is prompted by name", herdrAgent(inPane: "wB:p1", agents: Data(#"{"result":{"agents":[{"name":"homelab","pane_id":"w1:p1"},{"name":"chief","pane_id":"wB:p1"}]}}"#.utf8)) == "chief"),
    check("the Herdr app sends to its focused pane's terminal, or its agent", herdrAppTerminal(status: Data(#"{"focused_pane":"p9","agent":"t5"}"#.utf8), listing: Data(#"{"spaces":[{"tabs":[{"terminals":[{"pane":"p1","terminal":"t2"},{"pane":"p9","terminal":"t7"}]}]}]}"#.utf8)) == "t7" && herdrAppTerminal(status: Data(#"{"focused_pane":null,"agent":"t5"}"#.utf8), listing: Data("{}".utf8)) == "t5"),
    check("a terminal runs herdr when herdr descends from it", runs("herdr", under: 500, in: running) && !runs("herdr", under: 800, in: running) && running.last?.name == "Google Chrome"),
    check("the Herdr app, a Herdr terminal and other apps each get their route", route(executable: "/Users/s/Applications/Herdr.app/Contents/MacOS/Herdr", runsHerdr: false) == .herdrApp && route(executable: "/Applications/kitty.app/Contents/MacOS/kitty", runsHerdr: true) == .herdrServer && route(executable: "/Applications/Slack.app/Contents/MacOS/Slack", runsHerdr: false) == .keys),
    check("a pin is kept as JSON and read back", (try? JSONDecoder().decode(PinTarget.self, from: JSONEncoder().encode(PinTarget.app(bundleId: "com.tinyspeck.slackmacgap", name: "Slack")))) == .app(bundleId: "com.tinyspeck.slackmacgap", name: "Slack")),
    check("herdr is found in ~/.local/bin before Homebrew", herdrExecutable(home: "/Users/s", exists: { _ in true }) == "/Users/s/.local/bin/herdr" && herdrExecutable(home: "/Users/s", exists: { $0 == "/opt/homebrew/bin/herdr" }) == "/opt/homebrew/bin/herdr" && herdrExecutable(home: "/Users/s", exists: { _ in false }) == nil),
]

checks.forEach { print("\($0.passed ? "ok  " : "FAIL") \($0.name)") }
let failed = checks.filter { !$0.passed }.count
print(failed == 0 ? "\(checks.count) checks passed" : "\(failed) of \(checks.count) checks failed")
exit(failed == 0 ? 0 : 1)
