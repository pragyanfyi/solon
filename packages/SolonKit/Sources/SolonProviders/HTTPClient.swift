import Foundation

/// The network calls providers make. A protocol, so that tests never use the network.
protocol HTTPClient: Sendable {
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse)
    /// The response's lines as they arrive.
    func lines(
        for request: URLRequest
    ) async throws -> (AsyncThrowingStream<String, any Error>, HTTPURLResponse)
}

extension URL {
    /// An address written in the code, or built only from percent-encoded parts.
    init(known text: String) {
        guard let url = URL(string: text) else { preconditionFailure("Not a URL") }
        self = url
    }
}

/// Keeps no cookies or cache, and refuses redirects, which could carry a token elsewhere.
final class URLSessionHTTPClient: NSObject, HTTPClient, URLSessionTaskDelegate {
    private let session: URLSession

    override init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 60
        session = URLSession(configuration: configuration)
    }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await session.data(for: request, delegate: self)
            return (data, try Self.http(response))
        } catch {
            throw Self.userFacing(error)
        }
    }

    func lines(
        for request: URLRequest
    ) async throws -> (AsyncThrowingStream<String, any Error>, HTTPURLResponse) {
        do {
            let (bytes, response) = try await session.bytes(for: request, delegate: self)
            let lines = AsyncThrowingStream<String, any Error> { continuation in
                let task = Task {
                    do {
                        var splitter = LineSplitter()
                        for try await byte in bytes {
                            if let line = splitter.add(byte) { continuation.yield(line) }
                        }
                        if let line = splitter.finish() { continuation.yield(line) }
                        continuation.finish()
                    } catch {
                        continuation.finish(throwing: Self.userFacing(error))
                    }
                }
                continuation.onTermination = { _ in task.cancel() }
            }
            return (lines, try Self.http(response))
        } catch {
            throw Self.userFacing(error)
        }
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest
    ) async -> URLRequest? { nil }

    private static func http(_ response: URLResponse) throws -> HTTPURLResponse {
        guard let response = response as? HTTPURLResponse else { throw ModelError.offline }
        return response
    }

    /// `URLError` can hold the whole request URL, so it is not passed on.
    private static func userFacing(_ error: any Error) -> any Error {
        guard let error = error as? URLError else { return error }
        switch error.code {
        case .cancelled: return CancellationError()
        case .networkConnectionLost, .timedOut: return ModelError.interrupted
        default: return ModelError.offline
        }
    }
}
