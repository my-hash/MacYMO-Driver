import Foundation

/// The one setting, shared by the server and its menu bar app.
struct Settings: Codable {
    var port: UInt16 = 41951

    static var folder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/MacYMO-WebService")
    private static var file: URL { folder.appendingPathComponent("config.json") }

    static func load() -> Settings {
        (try? JSONDecoder().decode(Settings.self, from: Data(contentsOf: file))) ?? Settings()
    }
    func save() throws { try JSONEncoder().encode(self).write(to: Settings.file) }
}
