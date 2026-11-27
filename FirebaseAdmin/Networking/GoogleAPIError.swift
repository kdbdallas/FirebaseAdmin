import Foundation

enum GoogleAPIError: Error, Equatable, Sendable {
    case serviceDisabled(service: String, activationURL: URL?)
    case permissionDenied(String)
    case unauthenticated
    case notFound(String)
    case quotaExceeded(String)
    case invalidArgument(String)
    case server(status: Int, message: String)
    case network(String)
    case decoding(String)
}

extension GoogleAPIError {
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
        if code == "PERMISSION_DENIED" { return .permissionDenied(message) }
        if status == 404 { return .notFound(message) }
        if status == 429 || code == "RESOURCE_EXHAUSTED" { return .quotaExceeded(message) }
        if status == 400 || code == "INVALID_ARGUMENT" { return .invalidArgument(message) }
        return .server(status: status, message: message)
    }
}
