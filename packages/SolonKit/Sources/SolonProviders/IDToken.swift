import Foundation
import Security

/// Checks an OpenID Connect ID token: who signed it, for whom, and that it answers our request.
struct IDTokenVerifier {
    struct Claims: Equatable {
        var subject: String
        var email: String?
    }

    struct Invalid: Error {}

    /// The public keys the issuer publishes.
    struct KeySet: Decodable {
        struct Key: Decodable {
            var kty: String
            var kid: String?
            var n: String?
            var e: String?
        }
        var keys: [Key]
    }

    var issuer: String
    var now: () -> Date = { .now }

    func verify(_ token: String, keys: KeySet, audience: String, nonce: String) throws -> Claims {
        let parts = token.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, let header = Data(base64URL: parts[0]),
            let payload = Data(base64URL: parts[1]), let signature = Data(base64URL: parts[2])
        else { throw Invalid() }

        struct Header: Decodable {
            var alg: String
            var kid: String
        }
        // Only the published algorithm: a token must not choose how it is checked.
        guard let head = try? JSONDecoder().decode(Header.self, from: header), head.alg == "RS256",
            let key = keys.keys.first(where: { $0.kid == head.kid && $0.kty == "RSA" }),
            let publicKey = Self.publicKey(key),
            SecKeyVerifySignature(
                publicKey, .rsaSignatureMessagePKCS1v15SHA256,
                Data("\(parts[0]).\(parts[1])".utf8) as CFData, signature as CFData, nil)
        else { throw Invalid() }

        struct Payload: Decodable {
            var iss: String
            var sub: String
            var aud: Audience
            var exp: Double
            var azp: String?
            var nonce: String?
            var email: String?
        }
        guard let claims = try? JSONDecoder().decode(Payload.self, from: payload),
            claims.iss == issuer, !claims.sub.isEmpty,
            claims.aud.values.contains(audience),
            claims.aud.values.count == 1 || claims.azp == audience,
            claims.nonce == nonce,
            claims.exp > now().timeIntervalSince1970 - 5
        else { throw Invalid() }
        return Claims(subject: claims.sub, email: claims.email)
    }

    /// `aud` is a string or a list of strings.
    private struct Audience: Decodable {
        var values: [String]
        init(from decoder: any Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let one = try? container.decode(String.self) {
                values = [one]
            } else {
                values = try container.decode([String].self)
            }
        }
    }

    /// Security wants the key as PKCS #1 DER: a sequence of the modulus and the exponent.
    private static func publicKey(_ key: KeySet.Key) -> SecKey? {
        guard let n = key.n.flatMap({ Data(base64URL: $0) }),
            let e = key.e.flatMap({ Data(base64URL: $0) }), n.count >= 256
        else { return nil }
        let der = derItem(0x30, derInteger(n) + derInteger(e))
        let attributes: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic,
        ]
        return SecKeyCreateWithData(der as CFData, attributes as CFDictionary, nil)
    }

    private static func derInteger(_ value: Data) -> Data {
        // A leading 1 bit would make the number negative.
        derItem(0x02, (value.first ?? 0) >= 0x80 ? Data([0]) + value : value)
    }

    private static func derItem(_ tag: UInt8, _ content: Data) -> Data {
        var length = Data()
        if content.count < 0x80 {
            length.append(UInt8(content.count))
        } else {
            let bytes = withUnsafeBytes(of: content.count.bigEndian) { Data($0.drop { $0 == 0 }) }
            length.append(0x80 | UInt8(bytes.count))
            length += bytes
        }
        return Data([tag]) + length + content
    }
}

extension Data {
    init?(base64URL text: String) {
        var text = text.replacing("-", with: "+").replacing("_", with: "/")
        text += String(repeating: "=", count: (4 - text.count % 4) % 4)
        self.init(base64Encoded: text)
    }

    var base64URL: String {
        base64EncodedString().replacing("+", with: "-").replacing("/", with: "_")
            .replacing("=", with: "")
    }

    static func random(_ count: Int) -> Data {
        var generator = SystemRandomNumberGenerator()
        return Data((0..<count).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
    }
}
