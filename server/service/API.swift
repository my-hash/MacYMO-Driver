import Foundation

/// The parts of DYMO's label web service that websites use to print.
enum API {
    static func handle(_ request: Request) -> Response {
        // Browsers ask for permission first; that must not print anything.
        if request.method == "OPTIONS" { return Response(status: 204) }
        for prefix in ["/DYMO/DLS/Printing/", "/dcd/api/", "/api/addin/", "/api/"] where request.path.hasPrefix(prefix) {
            let route = String(request.path.dropFirst(prefix.count))
            do {
                return try prefix.hasPrefix("/DYMO") ? xml(route, request) : json(route, request, nested: prefix == "/dcd/api/")
            } catch {
                let message = (error as? LabelError)?.message ?? error.localizedDescription
                fputs("MacYMO server: \(message)\n", stderr)
                return prefix.hasPrefix("/DYMO") ? .text(message, status: 500) : .json(["status": false, "responseValue": NSNull(), "error": message] as [String: Any])
            }
        }
        return .text("Not found", status: 404)
    }

    // MARK: DYMO's JavaScript library

    private static func xml(_ route: String, _ request: Request) throws -> Response {
        switch (request.method, route) {
        case ("GET", "StatusConnected"): return .text("true")
        case ("GET", "GetPrinters"):
            func flag(_ b: Bool) -> String { b ? "True" : "False" }
            return .xml("<Printers>" + Printers.list().map {
                "<LabelWriterPrinter><Name>\(escape($0.name))</Name><ModelName>\(escape($0.model))</ModelName>"
                    + "<IsConnected>\(flag($0.connected))</IsConnected><IsLocal>True</IsLocal><IsTwinTurbo>\(flag($0.twin))</IsTwinTurbo></LabelWriterPrinter>"
            }.joined() + "</Printers>")
        case ("GET", "Is550Printer"): return .text("false")
        case ("POST", "PrintLabel"), ("POST", "PrintLabel2"):
            let f = form(request.body)
            let settings = try? XMLDocument(xmlString: f["printParamsXml"] ?? "", options: .nodeLoadExternalEntitiesNever).rootElement()
            let label = try Label(xml: f["labelXml"] ?? "")
            let records = try Label.records(xml: f["labelSetXml"] ?? "")
            let labels = try records.isEmpty ? [label] : records.map(label.filled)
            try Printers.print(labels, on: f["printerName"] ?? "", copies: Int(settings?.value("Copies") ?? "") ?? 1,
                               roll: settings?.value("TwinTurboRoll") ?? "")
            return .text("true")
        case ("POST", "RenderLabel"):
            return .json(try Renderer.png(Label(xml: form(request.body)["labelXml"] ?? "")).base64EncodedString())
        default: return .text("Not found", status: 404)
        }
    }

    // MARK: the newer JSON form

    private static func json(_ route: String, _ request: Request, nested: Bool) throws -> Response {
        func ok(_ value: Any) -> Response { .json(["status": true, "responseValue": value, "error": ""]) }
        func label(_ info: [String: Any]?) throws -> Label { try Label(xml: (info?["label"] as? [String: Any])?["xml"] as? String ?? "") }
        func body() -> [String: Any]? { try? JSONSerialization.jsonObject(with: request.body) as? [String: Any] }
        func send(_ info: [String: Any]?, _ label: Label) throws {
            try Printers.print([label], on: info?["printerName"] as? String ?? "", copies: info?["copies"] as? Int ?? 1, roll: "")
        }
        switch (request.method, route) {
        case ("GET", "check-api-status"), ("GET", "checkApiStatus"): return .text("true")
        case ("GET", "get-printers"):
            return ok(Printers.list().map { p -> [String: Any] in
                let printer: [String: Any] = ["name": p.name, "driverName": p.model, "isTwinTurbo": p.twin, "isLocal": true, "isConnected": p.connected,
                                              "isAutoCutSupported": false, "printerType": "LabelWriterPrinter"]
                return nested ? ["printerResponse": printer, "rollStatusResponse": ["labelsRemaining": 0, "rollValidity": 0]] : printer
            })
        case ("POST", "print-label"), ("POST", "printLabel"):
            let info = body()
            try send(info, label(info))
            return ok(NSNull())
        case ("POST", "print-multiple-label"):
            // Read them all first, so a bad one stops the lot before any prints.
            let all = try (body()?["labelsList"] as? [[String: Any]] ?? []).map { ($0, try label($0)) }
            guard !all.isEmpty else { throw LabelError(message: "There is nothing to print.") }
            for (info, label) in all { try send(info, label) }
            return ok(NSNull())
        case ("POST", "preview-label"): return ok(try Renderer.png(label(body())).base64EncodedString())
        default: return .text("Not found", status: 404)
        }
    }

    private static func form(_ body: Data) -> [String: String] {
        var fields: [String: String] = [:]
        for pair in String(decoding: body, as: UTF8.self).split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map {
                $0.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? ""
            }
            if parts.count == 2 { fields[parts[0]] = parts[1] }
        }
        return fields
    }

    private static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }
}
