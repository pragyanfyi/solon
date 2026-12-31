import Foundation
import Testing

@testable import SolonProviders

struct IDTokenTests {
    private static let issuer = TestIssuer()
    private let now = Date(timeIntervalSince1970: 1_000_000)

    private var claims: [String: Any] {
        [
            "iss": "https://issuer", "sub": "user", "aud": "client", "exp": 1_000_100,
            "nonce": "n", "email": "a@example.com",
        ]
    }

    private func verify(_ token: String) throws -> IDTokenVerifier.Claims {
        let keys = try JSONDecoder().decode(
            IDTokenVerifier.KeySet.self, from: Data(Self.issuer.jwks.utf8))
        return try IDTokenVerifier(issuer: "https://issuer", now: { now })
            .verify(token, keys: keys, audience: "client", nonce: "n")
    }

    @Test func acceptsAValidToken() throws {
        let claims = try verify(Self.issuer.token(claims))
        #expect(claims == .init(subject: "user", email: "a@example.com"))
    }

    @Test(arguments: [
        ("iss", "https://other"), ("aud", "other"), ("nonce", "other"), ("sub", ""),
    ])
    func refusesOtherClaims(_ name: String, _ value: String) {
        var claims = claims
        claims[name] = value
        #expect(throws: IDTokenVerifier.Invalid.self) { try verify(Self.issuer.token(claims)) }
    }

    @Test func refusesExpiredTokens() {
        var claims = claims
        claims["exp"] = 999_900
        #expect(throws: IDTokenVerifier.Invalid.self) { try verify(Self.issuer.token(claims)) }
    }

    @Test func severalAudiencesNeedAnAuthorizedParty() throws {
        var claims = claims
        claims["aud"] = ["client", "other"]
        #expect(throws: IDTokenVerifier.Invalid.self) { try verify(Self.issuer.token(claims)) }
        claims["azp"] = "client"
        #expect(try verify(Self.issuer.token(claims)).subject == "user")
    }

    @Test func refusesTokensItCannotTrust() {
        let good = Self.issuer.token(claims).split(separator: ".").map(String.init)
        let forged = Data(#"{"iss":"https://issuer","sub":"evil"}"#.utf8).base64URL
        let bad = [
            // Signed by someone else, changed after signing, unsigned, or not a token at all.
            TestIssuer().token(claims),
            "\(good[0]).\(forged).\(good[2])",
            Self.issuer.token(claims, alg: "none"),
            Self.issuer.token(claims, kid: "unknown"),
            "\(good[0]).\(good[1]).",
            "nonsense",
        ]
        for token in bad {
            #expect(throws: IDTokenVerifier.Invalid.self) { try verify(token) }
        }
    }
}
