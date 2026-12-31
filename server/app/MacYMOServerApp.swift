import AppKit
import SwiftUI

/// The menu bar app: shows whether the server works, and starts or stops it.
@MainActor final class Service: ObservableObject {
    enum State { case stopped, starting, running }
    @Published var state = State.stopped
    @Published var left: String?
    @Published var right: String?
    private let agent = "gui/\(getuid())/com.macyomo.webservice"
    private let plist = NSHomeDirectory() + "/Library/LaunchAgents/com.macyomo.webservice.plist"
    private static let labelsApp = URL(fileURLWithPath: "/Applications/MacYMO Labels.app")

    var icon: String { ["MenuBarIcon-Red", "MenuBarIcon-Orange", "MenuBarIcon-Green"][state == .running ? 2 : state == .starting ? 1 : 0] }
    var text: String {
        switch state {
        case .stopped: "Stopped"
        case .starting: "Not answering yet"
        case .running: "Running. Websites can print."
        }
    }

    init() {
        Task {
            while true {
                await refresh()
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    func refresh() async {
        // This checks the certificate too, so it is green only when a browser
        // would accept it.
        var request = URLRequest(url: URL(string: "https://127.0.0.1:\(Settings.load().port)/DYMO/DLS/Printing/StatusConnected")!)
        request.timeoutInterval = 3
        request.cachePolicy = .reloadIgnoringLocalCacheData
        if let (data, _) = try? await URLSession.shared.data(for: request), String(decoding: data, as: UTF8.self) == "true" {
            state = .running
        } else {
            state = await run("/bin/launchctl", "print", agent) != nil ? .starting : .stopped
        }
        left = await label("left")
        right = await label("right")
    }

    func start() async {
        if await run("/bin/launchctl", "print", agent) == nil { _ = await run("/bin/launchctl", "bootstrap", "gui/\(getuid())", plist) }
        _ = await run("/bin/launchctl", "kickstart", "-k", agent)
        await refresh()
    }

    func stop() async {
        _ = await run("/bin/launchctl", "bootout", agent)
        await refresh()
    }

    func changeLabels() { NSWorkspace.shared.open(Self.labelsApp) }

    private func label(_ side: String) async -> String? {
        guard let out = await run("/bin/bash", Self.labelsApp.path + "/Contents/Resources/labels.sh", "show", side) else { return nil }
        return out.isEmpty ? "Not set" : out
    }

    /// What the command printed, or nil when it failed.
    private nonisolated func run(_ tool: String, _ arguments: String...) async -> String? {
        await withCheckedContinuation { done in
            DispatchQueue.global().async {
                let p = Process(), out = Pipe()
                p.executableURL = URL(fileURLWithPath: tool)
                p.arguments = arguments
                p.standardOutput = out
                p.standardError = FileHandle.nullDevice
                guard (try? p.run()) != nil else { return done.resume(returning: nil) }
                let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                p.waitUntilExit()
                done.resume(returning: p.terminationStatus == 0 ? text.trimmingCharacters(in: .whitespacesAndNewlines) : nil)
            }
        }
    }
}

struct Panel: View {
    @ObservedObject var service: Service

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("MacYMO Server").font(.headline)
            Label(service.text, systemImage: "circle.fill")
                .foregroundStyle(service.state == .running ? .green : service.state == .starting ? .orange : .red)
            HStack {
                if service.state == .stopped {
                    Button("Start") { Task { await service.start() } }
                } else {
                    Button("Stop") { Task { await service.stop() } }
                    Button("Restart") { Task { await service.start() } }
                }
            }
            Divider()
            if let left = service.left, let right = service.right {
                Text("Left roll: \(left)")
                Text("Right roll: \(right)")
                Button("Change Labels…") { service.changeLabels() }
            } else {
                Text("The MacYMO driver isn't installed, so nothing can print. Open Install MacYMO.")
            }
            Divider()
            Button("Quit") { NSApp.terminate(nil) }
            Text("The server keeps running after you quit this menu.").font(.caption).foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding()
        .frame(width: 320, alignment: .leading)
    }
}

@main struct MacYMOServerApp: App {
    @StateObject private var service = Service()

    var body: some Scene {
        MenuBarExtra {
            Panel(service: service)
        } label: {
            Image(nsImage: {
                let image = NSImage(named: service.icon) ?? NSImage()
                image.size = NSSize(width: 18, height: 18)
                return image
            }())
            .accessibilityLabel("MacYMO Server: \(service.text)")
        }
        .menuBarExtraStyle(.window)
    }
}
