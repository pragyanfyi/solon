import Foundation
import Network

/// Waits for the browser to come back from signing in, on a port only this Mac can reach.
final class LoopbackReceiver: Sendable {
    static let path = "/auth/callback"

    let redirectURI: String
    private let listener: NWListener
    private let callbacks: AsyncStream<Callback>

    /// One request to the callback address, waiting for its page.
    struct Callback: Sendable {
        var parameters: [String: String]
        fileprivate var connection: NWConnection

        func respond(title: String, message: String) {
            LoopbackReceiver.send(
                status: "200 OK", body: LoopbackReceiver.page(title, message), on: connection)
        }

        func reject() {
            LoopbackReceiver.send(status: "400 Bad Request", body: "", on: connection)
        }
    }

    init() async throws {
        let parameters = NWParameters.tcp
        // Not reachable from the network.
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        let (callbacks, continuation) = AsyncStream<Callback>.makeStream()
        let queue = DispatchQueue(label: "com.pragyanfyi.solon.loopback")
        listener.newConnectionHandler = { connection in
            connection.start(queue: queue)
            Self.read(connection, buffer: Data()) { continuation.yield($0) }
        }
        let (states, stateContinuation) = AsyncStream<NWListener.State>.makeStream()
        listener.stateUpdateHandler = { state in
            stateContinuation.yield(state)
            if case .cancelled = state {
                stateContinuation.finish()
                continuation.finish()
            }
        }
        listener.start(queue: queue)
        var port: UInt16?
        for await state in states {
            if case .ready = state { port = listener.port?.rawValue }
            if case .failed = state { listener.cancel() }
            if port != nil { break }
        }
        guard let port else { throw ModelError.failed(reason: "Solon could not start sign-in.") }
        self.listener = listener
        self.callbacks = callbacks
        redirectURI = "http://127.0.0.1:\(port)\(Self.path)"
    }

    deinit { listener.cancel() }

    func stop() { listener.cancel() }

    /// The first callback carrying `state`. Any page can send requests here, so others are
    /// refused without ending the sign-in.
    func callback(state: String) async throws -> Callback {
        for await callback in callbacks {
            if callback.parameters["state"] == state { return callback }
            callback.reject()
        }
        throw CancellationError()
    }

    private static func read(
        _ connection: NWConnection, buffer: Data,
        found: @escaping @Sendable (Callback) -> Void
    ) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) {
            data, _, isComplete, error in
            let buffer = buffer + (data ?? Data())
            if buffer.range(of: Data("\r\n\r\n".utf8)) != nil {
                if let parameters = parameters(fromRequest: buffer) {
                    found(Callback(parameters: parameters, connection: connection))
                } else {
                    send(status: "404 Not Found", body: "", on: connection)
                }
            } else if error != nil || isComplete || buffer.count > 65_536 {
                connection.cancel()
            } else {
                read(connection, buffer: buffer, found: found)
            }
        }
    }

    /// The query of a GET request to the callback path, or nil for anything else.
    static func parameters(fromRequest request: Data) -> [String: String]? {
        guard let line = String(decoding: request, as: UTF8.self).split(separator: "\r\n").first
        else { return nil }
        let words = line.split(separator: " ")
        guard words.count == 3, words[0] == "GET",
            let components = URLComponents(
                string: "http://127.0.0.1" + words[1].replacing("+", with: "%20")),
            components.path == path
        else { return nil }
        var parameters: [String: String] = [:]
        for item in components.queryItems ?? [] {
            // A repeated parameter is ambiguous, so the request is not trusted.
            guard parameters.updateValue(item.value ?? "", forKey: item.name) == nil else {
                return nil
            }
        }
        return parameters
    }

    private static func send(status: String, body: String, on connection: NWConnection) {
        let head = """
            HTTP/1.1 \(status)\r
            Content-Type: text/html; charset=utf-8\r
            Content-Length: \(body.utf8.count)\r
            Cache-Control: no-store\r
            Referrer-Policy: no-referrer\r
            Content-Security-Policy: default-src 'none'; style-src 'unsafe-inline'\r
            Connection: close\r
            \r

            """
        connection.send(
            content: Data((head + body).utf8), isComplete: true,
            completion: .contentProcessed { _ in connection.cancel() })
    }

    private static func page(_ title: String, _ message: String) -> String {
        """
        <!doctype html><html lang="en"><meta charset="utf-8"><title>Solon</title>
        <meta name="viewport" content="width=device-width">
        <style>
        :root { color-scheme: light dark }
        body { font: 15px/1.5 -apple-system, sans-serif; display: grid; place-content: center;
          min-height: 90vh; text-align: center; margin: 0 24px }
        h1 { font-size: 22px; font-weight: 600; margin: 0 0 6px }
        p { margin: 0; opacity: .65 }
        </style>
        <main><h1>\(title)</h1><p>\(message)</p></main></html>
        """
    }
}
