import Foundation
import Security

// The MacYMO server: lets websites made for DYMO's label software print
// through MacYMO. server.sh makes its certificate and starts it.
//   --data DIR    where server.p12 and config.json are
//   --tools DIR   where lp, lpstat and lpoptions are (for tests)

func option(_ name: String) -> String? {
    guard let i = CommandLine.arguments.firstIndex(of: name), i + 1 < CommandLine.arguments.count else { return nil }
    return CommandLine.arguments[i + 1]
}
if let data = option("--data") { Settings.folder = URL(fileURLWithPath: data) }
if let tools = option("--tools") { Printers.tools = tools }

/// The certificate and key made by server.sh. The password only satisfies the
/// file format; what protects the file is that no other user can read it.
func identity() -> SecIdentity? {
    guard let data = try? Data(contentsOf: Settings.folder.appendingPathComponent("server.p12")) else { return nil }
    var options: [String: Any] = [kSecImportExportPassphrase as String: "macymo"]
    if #available(macOS 15, *) { options[kSecImportToMemoryOnly as String] = true }
    var items: CFArray?
    guard SecPKCS12Import(data as CFData, options as CFDictionary, &items) == errSecSuccess,
          let found = (items as? [[String: Any]])?.first?[kSecImportItemIdentity as String] else { return nil }
    return (found as! SecIdentity)
}

guard let identity = identity() else {
    fputs("MacYMO server: no usable certificate in \(Settings.folder.path)\n", stderr)
    exit(1)
}
do {
    let server = try Server(port: Settings.load().port, identity: identity)
    server.start()
    dispatchMain()
} catch {
    fputs("MacYMO server: \(error)\n", stderr)
    exit(1)
}
