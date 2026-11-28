import Foundation

enum GoogleAPIError: Error, Equatable, Sendable {
    case serviceDisabled(service: String, activationURL: URL?)
    case permissionDenied(String)
    /// The Analytics Data API refused a property: the account isn't a user on that Google Analytics
    /// property, even when Firebase shows its Analytics through the account's Firebase role.
    case analyticsPropertyAccess(propertyID: String, message: String)
    /// The saved sign-in lacks a scope the request needs (an unticked box on Google's consent screen).
    case missingScope(String)
    case unauthenticated
    case notFound(String)
    /// The resource changed since it was read (HTTP 409, e.g. a stale ETag).
    case conflict(String)
    case quotaExceeded(String)
    case invalidArgument(String)
    case server(status: Int, message: String)
    case network(String)
    case decoding(String)
}

extension GoogleAPIError {
    /// Errors that signing in again can fix.
    var needsSignIn: Bool {
        switch self {
        case .unauthenticated, .missingScope: true
        default: false
        }
    }

    private struct Envelope: Decodable {
        struct Body: Decodable {
            struct Detail: Decodable {
                struct Metadata: Decodable {
                    var service: String?
                    var activationUrl: String?
                }
                var reason: String?
                var metadata: Metadata?
            }
            var message: String?
            var status: String?
            var details: [Detail]?
        }
        var error: Body
    }

    /// Maps a non-2xx, non-401 response to a typed error using Google's standard error envelope.
    static func from(status: Int, body: Data) -> GoogleAPIError {
        let parsed = (try? JSONDecoder.google.decode(Envelope.self, from: body))?.error
        let message = parsed?.message
            ?? String(data: body, encoding: .utf8).flatMap { $0.isEmpty ? nil : $0 }
            ?? "HTTP \(status)"
        let code = parsed?.status

        if let detail = parsed?.details?.first(where: { $0.reason == "SERVICE_DISABLED" }) {
            return .serviceDisabled(
                service: detail.metadata?.service ?? "",
                activationURL: detail.metadata?.activationUrl.flatMap(URL.init(string:)))
        }
        if parsed?.details?.contains(where: { $0.reason == "ACCESS_TOKEN_SCOPE_INSUFFICIENT" }) == true {
            return .missingScope(message)
        }
        if code == "PERMISSION_DENIED" { return .permissionDenied(message) }
        if status == 404 { return .notFound(message) }
        if status == 409 { return .conflict(message) }
        if status == 429 || code == "RESOURCE_EXHAUSTED" { return .quotaExceeded(message) }
        if status == 400 || code == "INVALID_ARGUMENT" { return .invalidArgument(message) }
        return .server(status: status, message: message)
    }
}
