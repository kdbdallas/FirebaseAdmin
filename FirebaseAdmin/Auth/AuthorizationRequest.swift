import Foundation

struct AuthorizationRequest: Sendable {
    let url: URL
    let state: String
    let pkce: PKCE

    static func make(config: OAuthConfig, pkce: PKCE = .random(), state: String = UUID().uuidString) -> AuthorizationRequest {
        var c = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        c.queryItems = [
            URLQueryItem(name: "client_id", value: config.clientID),
            URLQueryItem(name: "redirect_uri", value: config.redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: OAuthConfig.scopes.joined(separator: " ")),
            URLQueryItem(name: "code_challenge", value: pkce.challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "prompt", value: "select_account consent"),
        ]
        return AuthorizationRequest(url: c.url!, state: state, pkce: pkce)
    }

    func authorizationCode(from callback: URL) throws -> String {
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        guard value("state") == state else { throw AuthError.stateMismatch }
        if let error = value("error") { throw AuthError.denied(error) }
        guard let code = value("code"), !code.isEmpty else { throw AuthError.missingCode }
        return code
    }
}
