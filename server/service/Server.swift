import Foundation
import Network

struct Request { var method = "", path = "", headers: [String: String] = [:], body = Data() }

struct Response {
    var status = 200, type = "text/plain; charset=utf-8", body = Data()
    static func text(_ s: String, status: Int = 200) -> Response { Response(status: status, body: Data(s.utf8)) }
    static func xml(_ s: String) -> Response { Response(type: "text/xml; charset=utf-8", body: Data(s.utf8)) }
    static func json(_ value: Any) -> Response {
        Response(type: "application/json; charset=utf-8",
                 body: (try? JSONSerialization.data(withJSONObject: value, options: .fragmentsAllowed)) ?? Data())
    }
}

/// A small HTTPS server that only programs on this Mac can reach.
final class Server {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "macymo.server")
    private static let largest = 32 << 20

    init(port: UInt16, identity: SecIdentity) throws {
        let tls = NWProtocolTLS.Options()
        guard let identity = sec_identity_create(identity), let port = NWEndpoint.Port(rawValue: port) else {
            throw LabelError(message: "The certificate or port can't be used.")
        }
        sec_protocol_options_set_local_identity(tls.securityProtocolOptions, identity)
        sec_protocol_options_add_tls_application_protocol(tls.securityProtocolOptions, "http/1.1")
        let parameters = NWParameters(tls: tls)
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: port)
        listener = try NWListener(using: parameters)
    }

    func start() {
        listener.newConnectionHandler = { [queue] connection in
            connection.start(queue: queue)
            let giveUp = DispatchWorkItem { connection.cancel() }
            queue.asyncAfter(deadline: .now() + 60, execute: giveUp)
            Server.read(connection, Data()) { giveUp.cancel() }
        }
        listener.stateUpdateHandler = { state in
            if case .failed(let error) = state {
                fputs("MacYMO server: \(error)\n", stderr)
                exit(1)
            }
        }
        listener.start(queue: queue)
    }

    private static func read(_ connection: NWConnection, _ sofar: Data, done: @escaping () -> Void) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { data, _, ended, error in
            let all = sofar + (data ?? Data())
            func answer(_ response: Response) {
                connection.send(content: serialize(response), contentContext: .finalMessage, completion: .contentProcessed { _ in connection.cancel() })
            }
            switch parse(all) {
            case .complete(let request):
                done()
                // Printing waits for other programs, so it can't hold up the queue.
                DispatchQueue.global(qos: .userInitiated).async { answer(API.handle(request)) }
            case .bad:
                done()
                answer(.text("Bad request", status: 400))
            case .partial:
                // A request that breaks off is dropped, never half printed.
                if ended || error != nil { done(); connection.cancel() } else { read(connection, all, done: done) }
            }
        }
    }

    private enum Parsed { case partial, bad, complete(Request) }

    private static func parse(_ data: Data) -> Parsed {
        guard data.count <= largest else { return .bad }
        guard let end = data.range(of: Data("\r\n\r\n".utf8)) else { return data.count > 65536 ? .bad : .partial }
        var lines = String(decoding: data[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let first = lines.removeFirst().split(separator: " ")
        guard first.count == 3 else { return .bad }
        var request = Request(method: String(first[0]), path: String(first[1].prefix { $0 != "?" }))
        for line in lines {
            let parts = line.split(separator: ":", maxSplits: 1)
            if parts.count == 2 { request.headers[parts[0].lowercased()] = parts[1].trimmingCharacters(in: .whitespaces) }
        }
        guard request.headers["transfer-encoding"] == nil, let length = Int(request.headers["content-length"] ?? "0"),
              (0...largest).contains(length) else { return .bad }
        let body = data[end.upperBound...]
        guard body.count >= length else { return .partial }
        request.body = Data(body.prefix(length))
        return .complete(request)
    }

    private static func serialize(_ r: Response) -> Data {
        // Websites may only read an answer that says it is meant for them.
        // DYMO's own service is open to every website in the same way.
        let head = ["HTTP/1.1 \(r.status) \(r.status < 400 ? "OK" : "Error")", "Content-Type: \(r.type)", "Content-Length: \(r.body.count)",
                    "Access-Control-Allow-Origin: *", "Access-Control-Allow-Methods: GET, POST, OPTIONS",
                    "Access-Control-Allow-Headers: Content-Type", "Access-Control-Allow-Private-Network: true",
                    "Cache-Control: no-store", "X-Content-Type-Options: nosniff", "Connection: close"]
        return Data((head.joined(separator: "\r\n") + "\r\n\r\n").utf8) + r.body
    }
}
