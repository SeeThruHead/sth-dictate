import Foundation

public enum Whisper {
    static let connectTimeout: TimeInterval = 2
    static let requestTimeout: TimeInterval = 60

    public static func transcribe(_ audio: Data, settings: DictateSettings, answeredLast: String?) async -> Result<Transcript, EndpointError> {
        let model = settings.model
        return await firstAnswer(endpointOrder(settings.endpoints, answeredLast: answeredLast)) { endpoint in
            await attempt(endpoint, audio: audio, model: model)
        }
    }

    public static func attempt(_ endpoint: String, audio: Data, model: String) async -> Attempt {
        guard case let .success(url) = transcriptionURL(endpoint) else { return .unreachable("not an http(s) URL") }
        guard await isReachable(url) else { return .unreachable("no answer within \(Int(connectTimeout)) s") }
        let form = multipart(boundary: "sthdictate-\(UUID().uuidString)", audio: audio, model: model)
        var request = URLRequest(url: url, timeoutInterval: requestTimeout)
        request.httpMethod = "POST"
        request.setValue(form.contentType, forHTTPHeaderField: "Content-Type")
        do {
            let (body, response) = try await URLSession.shared.upload(for: request, from: form.body)
            return attemptFromAnswer(status: (response as? HTTPURLResponse)?.statusCode ?? 0, body: body)
        } catch {
            return .unreachable(error.localizedDescription)
        }
    }

    public static func test(settings: DictateSettings) async -> String {
        let silent = wav(silence(seconds: 1))
        let lines = await settings.endpoints.asyncMap { endpoint in
            let started = Date()
            let answer = await attempt(endpoint, audio: silent, model: settings.model)
            return testLine(serverLabel(endpoint), answer: answer, ms: Int(Date().timeIntervalSince(started) * 1000))
        }
        return lines.joined(separator: "\n")
    }

    private static func testLine(_ server: String, answer: Attempt, ms: Int) -> String {
        switch answer {
        case .answered: return "\(server): OK, answered in \(ms) ms"
        case let .unreachable(why), let .serverError(why), let .rejected(why): return "\(server): \(why)"
        }
    }

    private static func isReachable(_ url: URL) async -> Bool {
        var probe = URLRequest(url: url, timeoutInterval: connectTimeout)
        probe.httpMethod = "HEAD"
        return (try? await URLSession.shared.data(for: probe)) != nil
    }
}

extension Array where Element: Sendable {
    func asyncMap<T>(_ transform: (Element) async -> T) async -> [T] {
        guard let head = first else { return [] }
        return [await transform(head)] + (await Array(dropFirst()).asyncMap(transform))
    }
}
