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
