import Foundation

struct TokenResponse: Decodable, Sendable {
    let accessToken: String
    let expiresIn: Int
    let refreshToken: String?
    let idToken: String?

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case expiresIn = "expires_in"
        case refreshToken = "refresh_token"
        case idToken = "id_token"
    }
}

protocol TokenEndpointing: Sendable {
    func exchange(code: String, verifier: String, config: OAuthConfig) async throws -> TokenResponse
    func refresh(refreshToken: String, config: OAuthConfig) async throws -> TokenResponse
    func revoke(token: String) async
}

struct TokenEndpoint: TokenEndpointing {
    private static let tokenURL = URL(string: "https://oauth2.googleapis.com/token")!
    private static let revokeURL = "https://oauth2.googleapis.com/revoke"

    var session: URLSession = .shared

    func exchange(code: String, verifier: String, config: OAuthConfig) async throws -> TokenResponse {
        try await post([
            "client_id": config.clientID,
            "code": code,
            "code_verifier": verifier,
            "grant_type": "authorization_code",
            "redirect_uri": config.redirectURI,
        ])
    }

    func refresh(refreshToken: String, config: OAuthConfig) async throws -> TokenResponse {
        try await post([
            "client_id": config.clientID,
            "refresh_token": refreshToken,
            "grant_type": "refresh_token",
        ])
    }

    func revoke(token: String) async {
        var c = URLComponents(string: Self.revokeURL)!
        c.queryItems = [URLQueryItem(name: "token", value: token)]
        var req = URLRequest(url: c.url!)
        req.httpMethod = "POST"
        _ = try? await session.data(for: req) // best effort
    }

    private func post(_ form: [String: String]) async throws -> TokenResponse {
        var req = URLRequest(url: Self.tokenURL)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        req.httpBody = form.map { k, v in
            "\(k)=\(v.addingPercentEncoding(withAllowedCharacters: allowed) ?? v)"
        }.sorted().joined(separator: "&").data(using: .utf8)

        let data: Data, response: URLResponse
        do { (data, response) = try await session.data(for: req) }
        catch { throw GoogleAPIError.network(error.localizedDescription) }

        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            struct Body: Decodable { let error: String?; let error_description: String? }
            let body = try? JSONDecoder().decode(Body.self, from: data)
            if body?.error == "invalid_grant" { throw AuthError.invalidGrant }
            throw GoogleAPIError.server(status: status, message: body?.error_description ?? body?.error ?? "Token request failed")
        }
        do { return try JSONDecoder().decode(TokenResponse.self, from: data) }
        catch { throw GoogleAPIError.decoding(error.localizedDescription) }
    }
}
