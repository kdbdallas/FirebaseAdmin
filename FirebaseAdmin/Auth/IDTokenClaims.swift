import Foundation

struct IDTokenClaims: Decodable, Sendable {
    let sub: String
    let email: String
    let name: String?
    let picture: URL?

    /// Decodes the payload segment of a JWT. The signature is not verified;
    /// the token is received directly from Google's token endpoint over TLS.
    init(jwt: String) throws {
        let parts = jwt.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { throw AuthError.invalidIDToken }
        var b64 = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        b64 += String(repeating: "=", count: (4 - b64.count % 4) % 4)
        guard let data = Data(base64Encoded: b64),
              let decoded = try? JSONDecoder().decode(IDTokenClaims.self, from: data)
        else { throw AuthError.invalidIDToken }
        self = decoded
    }
}
