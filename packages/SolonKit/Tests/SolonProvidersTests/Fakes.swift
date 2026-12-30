import Foundation
import Security
import Synchronization

@testable import SolonProviders

final class MemoryStore: SecretStore {
    private let saved = Mutex<[String: Data]>([:])
    var items: [String: Data] {
        get { saved.withLock { $0 } }
        set { saved.withLock { $0 = newValue } }
    }
    let isLocked = Mutex(false)
    func read(_ name: String) -> Data? { saved.withLock { $0[name] } }
    func write(_ data: Data, for name: String) throws {
        if isLocked.withLock({ $0 }) { throw KeychainStore.Failure(status: -25308) }
        saved.withLock { $0[name] = data }
    }
    func delete(_ name: String) { saved.withLock { $0[name] = nil } }
}

/// Answers requests from a closure and remembers them. Never uses the network.
final class FakeHTTP: HTTPClient {
    typealias Reply = (status: Int, body: String)
    private let handler: @Sendable (URLRequest) async throws -> Reply
    private let log = Mutex<[URLRequest]>([])

    init(_ handler: @escaping @Sendable (URLRequest) async throws -> Reply) {
        self.handler = handler
    }

    var requests: [URLRequest] { log.withLock { $0 } }

    private func reply(to request: URLRequest) async throws -> (String, HTTPURLResponse) {
        log.withLock { $0.append(request) }
        let reply = try await handler(request)
        guard let url = request.url,
            let response = HTTPURLResponse(
                url: url, statusCode: reply.status, httpVersion: nil, headerFields: nil)
        else { throw URLError(.badURL) }
        return (reply.body, response)
    }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (body, response) = try await reply(to: request)
        return (Data(body.utf8), response)
    }

    func lines(
        for request: URLRequest
    ) async throws -> (AsyncThrowingStream<String, any Error>, HTTPURLResponse) {
        let (body, response) = try await reply(to: request)
        let lines = AsyncThrowingStream<String, any Error> { continuation in
            for line in body.split(separator: "\n") { continuation.yield(String(line)) }
            continuation.finish()
        }
        return (lines, response)
    }
}

extension URLRequest {
    var form: [String: String] {
        var components = URLComponents()
        components.percentEncodedQuery = httpBody.map { String(decoding: $0, as: UTF8.self) }
        return Dictionary(
            uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
    }
}

/// Signs ID tokens with a key made for the test.
struct TestIssuer: @unchecked Sendable {
    let key: SecKey

    init() {
        let attributes: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 2048,
        ]
        guard let key = SecKeyCreateRandomKey(attributes as CFDictionary, nil) else {
            fatalError("Could not make a test key")
        }
        self.key = key
    }

    /// The public key as the issuer would publish it.
    var jwks: String {
        let der = SecKeyCopyExternalRepresentation(SecKeyCopyPublicKey(key)!, nil)! as Data
        // SEQUENCE { INTEGER n (257 bytes with its leading zero), INTEGER 65537 }
        let modulus = der.dropFirst(9).prefix(256)
        return """
            {"keys":[{"kty":"RSA","kid":"k1","n":"\(Data(modulus).base64URL)","e":"AQAB"}]}
            """
    }

    func token(_ claims: [String: Any], alg: String = "RS256", kid: String = "k1") -> String {
        let header = Data(#"{"alg":"\#(alg)","kid":"\#(kid)"}"#.utf8).base64URL
        let payload =
            (try? JSONSerialization.data(withJSONObject: claims, options: .sortedKeys))?.base64URL
            ?? ""
        let signature =
            SecKeyCreateSignature(
                key, .rsaSignatureMessagePKCS1v15SHA256,
                Data("\(header).\(payload)".utf8) as CFData, nil)! as Data
        return "\(header).\(payload).\(signature.base64URL)"
    }
}
