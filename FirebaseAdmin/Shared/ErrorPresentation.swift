import Foundation

/// User-facing wording for a `GoogleAPIError`, shown inside the section that failed.
struct ErrorPresentation: Equatable {
    let title: String
    let message: String
    let actionTitle: String?
    let actionURL: URL?
    /// Raw technical text (shown small and selectable) when `message` is a friendly summary.
    let detail: String?

    /// `feature` names what the section reads (e.g. "Analytics") in the no-access message.
    init(_ e: GoogleAPIError, accountEmail: String, feature: String? = nil) {
        var actionTitle: String?
        var actionURL: URL?
        var detail: String?
        switch e {
        case let .serviceDisabled(service, activationURL):
            let name = Self.serviceName(for: service)
            title = "\(name) isn't turned on"
            message = "Turn it on in the Cloud Console, then try again. It can take a few minutes to take effect."
            actionURL = activationURL ?? Self.libraryURL(for: service)
            if actionURL != nil { actionTitle = "Turn on in Cloud Console" }
        case .permissionDenied(let text):
            title = "No access"
            message = "Your account \(accountEmail) doesn't have access to \(feature ?? "this") on this project."
            detail = text
        case let .analyticsPropertyAccess(propertyID, text):
            title = "No access in Google Analytics"
            message = "Firebase shows Analytics through your Firebase role, but this app reads it from Google Analytics, "
                + "where \(accountEmail) doesn't have access to property \(propertyID). "
                + "Ask an admin of that property to add you as a Viewer under Admin > Property access management."
            actionTitle = "Open Google Analytics"
            actionURL = URL(string: "https://analytics.google.com/analytics/web/")
            detail = text
        case .missingScope(let text):
            title = "Permission not given at sign-in"
            message = "When \(accountEmail) signed in, this app wasn't allowed to read \(feature ?? "this data"). "
                + "Sign in again and tick every box Google shows."
            actionTitle = "Sign in again"
            detail = text
        case .unauthenticated:
            title = "Sign-in needed"
            message = "Google no longer accepts the saved sign-in for \(accountEmail)."
            actionTitle = "Sign in again"
        case .notFound(let text):
            title = "Not found"
            message = text
        case .conflict(let text):
            title = "Changed elsewhere"
            message = "Someone changed this since you loaded it. Reload and try again."
            detail = text
        case .quotaExceeded(let text):
            title = "Quota exceeded"
            message = text
        case .invalidArgument(let text):
            title = "Request rejected"
            message = text
        case let .server(status, text):
            title = "Google returned an error (\(status))"
            message = text
        case .network(let text):
            title = "Can't reach Google"
            message = "Check your connection and try again."
            detail = text
        case .decoding(let text):
            title = "Unexpected response"
            message = "Google sent a response the app couldn't read."
            detail = text
        }
        self.actionTitle = actionTitle
        self.actionURL = actionURL
        self.detail = detail
    }

    private static let serviceNames: [String: String] = [
        "analyticsdata": "Google Analytics Data API",
        "firebasecrashlytics": "Firebase Crashlytics API",
        "fcm": "Firebase Cloud Messaging API",
        "bigquery": "BigQuery API",
        "firebase": "Firebase Management API",
        "cloudbilling": "Cloud Billing API",
        "firebaseremoteconfig": "Firebase Remote Config API",
    ]

    /// Maps `bigquery.googleapis.com` → "BigQuery API". Unknown services keep their host name.
    static func serviceName(for service: String) -> String {
        let host = service.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty else { return "A required API" }
        let first = host.split(separator: ".").first.map { String($0).lowercased() } ?? host
        return serviceNames[first] ?? host
    }

    private static func libraryURL(for service: String) -> URL? {
        let host = service.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty,
              host.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" }) else { return nil }
        return URL(string: "https://console.cloud.google.com/apis/library/\(host)")
    }
}
