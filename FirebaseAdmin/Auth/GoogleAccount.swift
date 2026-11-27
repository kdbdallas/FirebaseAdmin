import Foundation

struct GoogleAccount: Codable, Identifiable, Hashable, Sendable {
    let id: String // OpenID `sub`
    var email: String
    var name: String?
    var pictureURL: URL?
}

struct StoredAccount: Codable, Sendable, Equatable {
    var account: GoogleAccount
    var refreshToken: String
}
