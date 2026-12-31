import Foundation

struct Printer { let name, model: String; let connected: Bool; var twin: Bool { model.contains("Twin Turbo") } }

/// The LabelWriters set up on this Mac, and sending labels to them.
enum Printers {
    /// Where lp and lpstat are; the tests use stand-ins.
    static var tools = "/usr/bin"
    static let ours = "MacYMO_LW450"

    static func list() -> [Printer] {
        let lines = (try? run("lpstat", ["-l", "-p"]))?.components(separatedBy: "\n") ?? []
        var found: [Printer] = []
        for (i, line) in lines.enumerated() where line.hasPrefix("printer ") {
            let name = String(line.split(separator: " ")[1])
            let details = lines[(i + 1)...].prefix { !$0.hasPrefix("printer ") }
            let description = details.first { $0.contains("Description:") }?.components(separatedBy: "Description:").last ?? ""
            guard name == ours || description.contains("LabelWriter") else { continue }
            found.append(Printer(name: name, model: name == ours ? "DYMO LabelWriter 450 Twin Turbo" : description.trimmingCharacters(in: .whitespaces),
                                 connected: !line.contains(" disabled ")))
        }
        // Ours first: websites usually take the first one.
        return found.filter { $0.name == ours } + found.filter { $0.name != ours }
    }

    static func print(_ labels: [Label], on wanted: String, copies: Int, roll: String) throws {
        let printers = list()
        guard let printer = wanted.isEmpty ? printers.first : printers.first(where: { $0.name == wanted }) else {
            throw LabelError(message: wanted.isEmpty ? "No LabelWriter is set up on this Mac." : "There is no LabelWriter named \(wanted) on this Mac.")
        }
        guard (1...999).contains(copies) else { throw LabelError(message: "\(copies) copies can't be printed.") }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("macymo-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: file) }
        try Renderer.pdf(labels).write(to: file)
        var options = ["-d", printer.name, "-n", "\(copies)"]
        // The driver picks the roll that holds this size.
        if let size = pageSize(labels[0].size, printer: printer.name) { options += ["-o", "PageSize=\(size)"] }
        if roll == "Left" || roll == "Right" { options += ["-o", "InputSlot=\(roll)"] }
        _ = try run("lp", options + [file.path])
    }

    /// The printer's own name for a label of about this size, within 1.5 mm.
    private static func pageSize(_ size: CGSize, printer: String) -> String? {
        guard let options = try? run("lpoptions", ["-p", printer, "-l"]),
              let line = options.components(separatedBy: "\n").first(where: { $0.hasPrefix("PageSize/") }) else { return nil }
        let short = min(size.width, size.height), long = max(size.width, size.height)
        let near = line.split(separator: " ").compactMap { word -> (String, Double)? in
            let name = word.replacingOccurrences(of: "*", with: "")
            let parts = name.split(whereSeparator: { $0 == "w" || $0 == "h" }).compactMap { Double($0) }
            guard name.hasPrefix("w"), parts.count == 2 else { return nil }
            return (name, max(abs(parts.min()! - short), abs(parts.max()! - long)))
        }.min { $0.1 < $1.1 }
        return near.flatMap { $0.1 <= 4.5 ? $0.0 : nil }
    }

    private static func run(_ tool: String, _ arguments: [String]) throws -> String {
        let p = Process(), out = Pipe(), problem = Pipe()
        p.executableURL = URL(fileURLWithPath: tools).appendingPathComponent(tool)
        p.arguments = arguments
        p.environment = ProcessInfo.processInfo.environment.merging(["LC_ALL": "C"]) { $1 }
        p.standardOutput = out
        p.standardError = problem
        try p.run()
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        let error = String(decoding: problem.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw LabelError(message: "macOS did not accept the label: \(error.trimmingCharacters(in: .whitespacesAndNewlines))") }
        return text
    }
}
