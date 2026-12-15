import Cocoa
import DictateCore
import SwiftUI

struct SettingsView: View {
    let settings: DictateSettings
    let onSave: (DictateSettings) -> Void
    let onCapturing: (Bool) -> Void
    let onTest: (DictateSettings) async -> String

    @State private var endpoints: [EndpointRow] = []
    @State private var model = ""
    @State private var hotkey = Hotkey.rightCommand
    @State private var hotkeyLabel = ""
    @State private var capturing = false
    @State private var monitor: Any?
    @State private var testResult = ""
    @State private var testing = false
    @State private var granted: [Permission: Bool] = [:]

    var body: some View {
        Form {
            Section {
                ForEach($endpoints) { $row in
                    HStack {
                        TextField("", text: $row.url, prompt: Text("http://host:8000/v1")).labelsHidden()
                        Button { endpoints = moved(row.id, by: -1) } label: { Image(systemName: "chevron.up") }
                            .disabled(endpoints.first?.id == row.id)
                            .help("Try this one earlier")
                        Button { endpoints = moved(row.id, by: 1) } label: { Image(systemName: "chevron.down") }
                            .disabled(endpoints.last?.id == row.id)
                            .help("Try this one later")
                        Button { endpoints = endpoints.filter { $0.id != row.id } } label: { Image(systemName: "minus.circle") }
                            .disabled(endpoints.count == 1)
                            .help("Remove this server")
                    }
                    .buttonStyle(.borderless)
                }
                Button("Add server") { endpoints = endpoints + [EndpointRow(url: "")] }
            } header: {
                Text("Whisper servers")
            } footer: {
                Text("Tried top to bottom. A server that can't be reached in 2 s, or answers with a server error, passes to the next. The one that answered last is tried first.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            TextField("Model", text: $model, prompt: Text("optional"))
            LabeledContent("Hotkey") {
                Button(capturing ? "Press a key…" : hotkeyLabel) { capturing ? stopCapture() : startCapture() }
            }
            Section("Permissions") {
                ForEach(Permission.allCases) { permission in
                    LabeledContent {
                        if granted[permission] == true {
                            Label("Granted", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        } else {
                            Button("Grant…") { permission.grant() }
                        }
                    } label: {
                        Text(permission.title)
                        Text(permission.purpose).foregroundStyle(.secondary)
                    }
                }
                Text("Grant opens System Settings with a small panel you drag SthDictate from.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            LabeledContent("Test") {
                HStack {
                    Button(testing ? "Testing…" : "Test servers") { test() }.disabled(testing)
                    Text(testResult).foregroundStyle(.secondary).lineLimit(nil)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .onAppear(perform: load)
        .onAppear(perform: refreshPermissions)
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in refreshPermissions() }
        .onDisappear(perform: stopCapture)
        .onChange(of: endpoints) { save() }
        .onChange(of: model) { save() }
    }

    private var filledEndpoints: [String] {
        endpoints.map { $0.url.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    private var endpointsToSave: [String] { filledEndpoints.isEmpty ? settings.endpoints : filledEndpoints }

    private var current: DictateSettings { settings.with(endpoints: endpointsToSave, model: model, hotkey: hotkey, hotkeyLabel: hotkeyLabel) }

    private func moved(_ id: UUID, by offset: Int) -> [EndpointRow] {
        endpoints.firstIndex(where: { $0.id == id }).map { reordered(endpoints, moving: $0, by: offset) } ?? endpoints
    }

    private func load() {
        endpoints = settings.endpoints.map { EndpointRow(url: $0) }
        model = settings.model
        hotkey = settings.hotkey
        hotkeyLabel = settings.hotkeyLabel
    }

    private func refreshPermissions() {
        granted = Dictionary(uniqueKeysWithValues: Permission.allCases.map { ($0, $0.isGranted) })
    }

    private func save() {
        onSave(current)
    }

    private func test() {
        testing = true
        testResult = ""
        let snapshot = current
        Task {
            let result = await onTest(snapshot)
            testResult = result
            testing = false
        }
    }

    private func startCapture() {
        capturing = true
        onCapturing(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { event in
            captured(event).map(choose)
            return nil
        }
    }

    private func stopCapture() {
        monitor.map(NSEvent.removeMonitor)
        monitor = nil
        capturing = false
        onCapturing(false)
    }

    private func choose(_ choice: (Hotkey, String)) {
        hotkey = choice.0
        hotkeyLabel = choice.1
        stopCapture()
        save()
    }

    private func captured(_ event: NSEvent) -> (Hotkey, String)? {
        let flags = UInt64(event.modifierFlags.rawValue) & ModifierFlag.relevant
        switch event.type {
        case .flagsChanged:
            let modifier = Hotkey(keyCode: event.keyCode, modifiers: 0)
            let isPress = ModifierKey.byKeyCode[event.keyCode].map { UInt64(event.modifierFlags.rawValue) & $0.deviceMask != 0 } ?? false
            return isPress ? (modifier, hotkeyName(modifier, keyName: { _ in "" })) : nil
        case .keyDown:
            let combo = Hotkey(keyCode: event.keyCode, modifiers: flags)
            let key = event.charactersIgnoringModifiers.map { $0 == " " ? "Space" : $0.uppercased() } ?? "Key \(event.keyCode)"
            return (combo, hotkeyName(combo, keyName: { _ in key }))
        default:
            return nil
        }
    }
}

struct EndpointRow: Identifiable, Equatable {
    let id = UUID()
    var url: String
}
