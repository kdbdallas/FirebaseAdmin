import Foundation

enum GoogleAPI: String, Sendable, CaseIterable {
    case firebaseManagement, analyticsData, crashlytics, fcm, bigQuery, cloudBilling
}

/// Which project Google bills quota to for a given API.
enum QuotaMode: Sendable {
    /// Default: quota is charged to the OAuth client's project.
    case oauthClientProject
    /// Sends `x-goog-user-project` so quota is charged to the project being administered.
    case targetProject
}

struct APIRequest: Sendable {
    var api: GoogleAPI
    var method: String = "GET"
    var url: URL
    var body: Data? = nil
    var targetProjectID: String? = nil
}

extension JSONDecoder {
    static var google: JSONDecoder { JSONDecoder() }
}

extension JSONEncoder {
    static var google: JSONEncoder { JSONEncoder() }
}
