import Foundation

public let sthdevWhisper = "http://192.168.0.149:8000/v1"

public struct Transcript: Equatable, Sendable {
    public let text: String
    public let endpoint: String

    public init(text: String, endpoint: String) {
        self.text = text
        self.endpoint = endpoint
    }
}

public enum Attempt: Equatable, Sendable {
    case answered(String)
    case unreachable(String)
    case serverError(String)
    case rejected(String)
}

public func endpointsKeeping(listed: [String], single: String?) -> [String] {
    let missing = single.flatMap { listed.contains($0) ? nil : $0 }
    let merged = listed + (missing.map { [$0] } ?? [])
    return merged.isEmpty ? [sthdevWhisper] : merged
}

public func endpointOrder(_ endpoints: [String], answeredLast: String?) -> [String] {
    guard let remembered = answeredLast, endpoints.contains(remembered) else { return endpoints }
    return [remembered] + endpoints.filter { $0 != remembered }
}

public func reordered<Item>(_ items: [Item], moving index: Int, by offset: Int) -> [Item] {
    guard items.indices.contains(index) else { return items }
    let target = min(max(index + offset, 0), items.count - 1)
    let without = Array(items.prefix(index) + items.dropFirst(index + 1))
    return Array(without.prefix(target)) + [items[index]] + Array(without.dropFirst(target))
}

public func serverLabel(_ endpoint: String) -> String {
    let trimmed = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
    let afterScheme = trimmed.range(of: "://").map { String(trimmed[$0.upperBound...]) } ?? trimmed
    return afterScheme.split(separator: "/", omittingEmptySubsequences: false).first.map(String.init) ?? ""
}

public func attemptFromAnswer(status: Int, body: Data) -> Attempt {
    switch transcriptText(status: status, body: body) {
    case let .success(text): return .answered(text)
    case let .failure(.invalid(why)): return status >= 500 ? .serverError(why) : .rejected(why)
    }
}

public func firstAnswer(_ order: [String], attempt: (String) async -> Attempt) async -> Result<Transcript, EndpointError> {
    await tryInTurn(order[...], attempt: attempt, failures: [])
}

private func tryInTurn(_ order: ArraySlice<String>, attempt: (String) async -> Attempt, failures: [String]) async -> Result<Transcript, EndpointError> {
    guard let endpoint = order.first else { return .failure(.invalid(gaveUp(failures))) }
    switch await attempt(endpoint) {
    case let .answered(text):
        return .success(Transcript(text: text, endpoint: endpoint))
    case let .rejected(why):
        return .failure(.invalid("\(serverLabel(endpoint)): \(why)"))
    case let .unreachable(why), let .serverError(why):
        return await tryInTurn(order.dropFirst(), attempt: attempt, failures: failures + ["\(serverLabel(endpoint)): \(why)"])
    }
}

private func gaveUp(_ failures: [String]) -> String {
    failures.isEmpty ? "No Whisper endpoint is set" : failures.joined(separator: "; ")
}
