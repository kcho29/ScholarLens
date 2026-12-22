import Foundation
import Network
import Synchronization

/// A one-response HTTP/1.1 server on 127.0.0.1 that sends exactly the pieces it is given.
final class LoopbackServer: Sendable {
    struct Request: Sendable {
        var method = "", target = ""
        var headers: [String: String] = [:]
        var body = Data()
        var json: NSDictionary? { try? JSONSerialization.jsonObject(with: body) as? NSDictionary }
    }

    struct Response: Sendable {
        var status = 200
        var headers = ["Content-Type": "text/event-stream"]
        var pieces: [Data] = []
        /// Keep the connection open after the last piece.
        var staysOpen = false
        /// Promise more bytes than are sent, so closing looks like a crash.
        var breaksOff = false

        static func stream(_ text: String, pieceSize: Int = .max, staysOpen: Bool = false, breaksOff: Bool = false) -> Response {
            let bytes = Data(text.utf8)
            let size = min(pieceSize, max(bytes.count, 1))
            let pieces = stride(from: 0, to: bytes.count, by: size).map { bytes[$0..<min($0 + size, bytes.count)] }
            return Response(pieces: pieces, staysOpen: staysOpen, breaksOff: breaksOff)
        }

        static func json(_ text: String, status: Int = 200) -> Response {
            Response(status: status, headers: ["Content-Type": "application/json"], pieces: [Data(text.utf8)])
        }
    }

    private struct State {
        var requests: [Request] = []
        var closedByClient = false
    }

    private let listener: NWListener
    private let queue = DispatchQueue(label: "LoopbackServer")
    private let state = Mutex(State())
    private let response: Response

    var requests: [Request] { state.withLock(\.requests) }
    var closedByClient: Bool { state.withLock(\.closedByClient) }
    var origin: URL { URL(string: "http://127.0.0.1:\(listener.port?.rawValue ?? 0)")! }
    var baseURL: URL { origin.appending(path: "v1") }

    init(_ response: Response) async throws {
        self.response = response
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return connection.cancel() }
            connection.start(queue: self.queue)
            self.receive(on: connection, buffer: Data())
        }
        let ready = AsyncStream<Bool> { continuation in
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready: continuation.yield(true); continuation.finish()
                case .failed, .cancelled: continuation.finish()
                default: break
                }
            }
        }
        listener.start(queue: queue)
        for await _ in ready { return }
        throw URLError(.cannotConnectToHost)
    }

    deinit { listener.cancel() }

    private func receive(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [self] data, _, isComplete, error in
            let buffer = buffer + (data ?? Data())
            if let request = Self.parse(buffer) {
                state.withLock { $0.requests.append(request) }
                watchForClose(connection)
                send(on: connection)
            } else if !isComplete, error == nil {
                receive(on: connection, buffer: buffer)
            }
        }
    }

    private func watchForClose(_ connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1024) { [self] _, _, isComplete, error in
            if isComplete || error != nil { state.withLock { $0.closedByClient = true } }
        }
    }

    private func send(on connection: NWConnection) {
        var head = "HTTP/1.1 \(response.status) X\r\nConnection: close\r\n"
        if response.breaksOff { head += "Content-Length: 1000000\r\n" }
        for (name, value) in response.headers { head += "\(name): \(value)\r\n" }
        sendNext([Data((head + "\r\n").utf8)] + response.pieces, on: connection)
    }

    private func sendNext(_ pieces: [Data], on connection: NWConnection) {
        guard let piece = pieces.first else {
            if !response.staysOpen {
                connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in connection.cancel() })
            }
            return
        }
        connection.send(content: piece, completion: .contentProcessed { [self] error in
            guard error == nil else { return }
            // A short gap, so that the pieces really arrive apart.
            queue.asyncAfter(deadline: .now() + .microseconds(200)) { self.sendNext(Array(pieces.dropFirst()), on: connection) }
        })
    }

    private static func parse(_ data: Data) -> Request? {
        guard let split = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let lines = String(decoding: data[..<split.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let start = lines[0].split(separator: " ")
        var request = Request(method: String(start[0]), target: String(start[1]))
        for line in lines.dropFirst() {
            let parts = line.split(separator: ":", maxSplits: 1)
            request.headers[parts[0].lowercased()] = parts.last?.trimmingCharacters(in: .whitespaces)
        }
        request.body = data[split.upperBound...]
        return request.body.count >= Int(request.headers["content-length"] ?? "0") ?? 0 ? request : nil
    }
}
