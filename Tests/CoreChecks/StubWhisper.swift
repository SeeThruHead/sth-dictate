import Foundation
import Network

enum StubReply: Sendable {
    case text(String)
    case status(Int)
    case nothing
}

struct StubWhisper {
    let endpoint: String
    let listener: NWListener
}

func stubWhisper(_ reply: StubReply) async -> StubWhisper {
    guard let listener = try? NWListener(using: .tcp, on: .any) else { fatalError("could not open a stub Whisper server") }
    listener.newConnectionHandler = { connection in
        connection.start(queue: .global())
        serve(connection, reply: reply, received: Data())
    }
    let port = await withCheckedContinuation { (ready: CheckedContinuation<UInt16, Never>) in
        listener.stateUpdateHandler = { state in
            guard case .ready = state else { return }
            listener.stateUpdateHandler = nil
            ready.resume(returning: listener.port?.rawValue ?? 0)
        }
        listener.start(queue: .global())
    }
    return StubWhisper(endpoint: "http://127.0.0.1:\(port)/v1", listener: listener)
}

private func serve(_ connection: NWConnection, reply: StubReply, received: Data) {
    connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { data, _, finished, error in
        let request = received + (data ?? Data())
        guard isWhole(request) || finished || error != nil else { return serve(connection, reply: reply, received: request) }
        guard let answer = response(to: request, reply: reply) else { return }
        connection.send(content: answer, completion: .contentProcessed { _ in connection.cancel() })
    }
}

private func response(to request: Data, reply: StubReply) -> Data? {
    let probe = request.starts(with: Data("HEAD".utf8))
    switch (reply, probe) {
    case (.nothing, _): return nil
    case (_, true): return http(405, body: "")
    case let (.text(text), false): return http(200, body: #"{"text":"\#(text)"}"#)
    case let (.status(status), false): return http(status, body: "stub says \(status)")
    }
}

private func http(_ status: Int, body: String) -> Data {
    Data("HTTP/1.1 \(status) Stub\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)".utf8)
}

private func isWhole(_ request: Data) -> Bool {
    guard let headerEnd = request.range(of: Data("\r\n\r\n".utf8)) else { return false }
    let headers = String(decoding: request[..<headerEnd.lowerBound], as: UTF8.self)
    let length = headers.split(separator: "\r\n").compactMap(contentLength).first ?? 0
    return request.count - headerEnd.upperBound >= length
}

private func contentLength(_ header: Substring) -> Int? {
    let parts = header.split(separator: ":", maxSplits: 1)
    guard parts.count == 2, parts[0].lowercased() == "content-length" else { return nil }
    return Int(parts[1].trimmingCharacters(in: .whitespaces))
}
