import Foundation

enum AuthError: Error, Equatable {
    case missingClientID, cancelled, denied(String), stateMismatch, missingCode, invalidIDToken, invalidGrant
}

struct OAuthConfig: Sendable {
    static let infoPlistKey = "GoogleClientID"
    static let scopes: [String] = [
        "openid", "email", "profile",
        "https://www.googleapis.com/auth/cloud-platform",
        "https://www.googleapis.com/auth/analytics.readonly",
    ]

    let clientID: String

    init(clientID: String) { self.clientID = clientID }

    /// Reversed client ID, e.g. `com.googleusercontent.apps.123-abc`.
    var redirectScheme: String {
        let suffix = ".apps.googleusercontent.com"
        let prefix = clientID.hasSuffix(suffix) ? String(clientID.dropLast(suffix.count)) : clientID
        return "com.googleusercontent.apps.\(prefix)"
    }

    var redirectURI: String { "\(redirectScheme):/oauth2redirect" }

    static func fromBundle(_ bundle: Bundle = .main) throws -> OAuthConfig {
        try from(infoDictionary: bundle.infoDictionary ?? [:])
    }

    static func from(infoDictionary: [String: Any]) throws -> OAuthConfig {
        let id = (infoDictionary[infoPlistKey] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !id.isEmpty else { throw AuthError.missingClientID }
        return OAuthConfig(clientID: id)
    }
}
