import Foundation

struct RemoteConfigService: Sendable {
    let client: GoogleAPIClient

    static func url(projectID: String, validateOnly: Bool = false) -> URL {
        let base = "https://firebaseremoteconfig.googleapis.com/v1/projects/\(projectID)/remoteConfig"
        return URL(string: validateOnly ? base + "?validateOnly=true" : base)!
    }

    /// The raw GET, shared with Diagnostics so the request is defined once.
    func templateResponse(projectID: String) async throws -> APIResponse {
        try await client.response(APIRequest(
            api: .remoteConfig, url: Self.url(projectID: projectID),
            targetProjectID: projectID, headers: ["Accept-Encoding": "gzip"]))
    }

    func template(projectID: String) async throws -> RemoteConfigTemplate {
        do {
            let response = try await templateResponse(projectID: projectID)
            return try RemoteConfigTemplate(raw: JSONValue.parse(response.data), etag: response.etag)
        } catch GoogleAPIError.notFound {
            return .empty
        }
    }

    func validate(_ body: JSONValue, etag: String, projectID: String) async throws {
        _ = try await put(body, etag: etag, projectID: projectID, validateOnly: true)
    }

    func publish(_ body: JSONValue, etag: String, projectID: String) async throws -> RemoteConfigTemplate {
        let response = try await put(body, etag: etag, projectID: projectID, validateOnly: false)
        return try RemoteConfigTemplate(raw: JSONValue.parse(response.data), etag: response.etag)
    }

    private func put(_ body: JSONValue, etag: String, projectID: String, validateOnly: Bool) async throws -> APIResponse {
        let request = APIRequest(
            api: .remoteConfig, method: "PUT",
            url: Self.url(projectID: projectID, validateOnly: validateOnly),
            body: try body.encoded(), targetProjectID: projectID,
            headers: ["If-Match": etag, "Accept-Encoding": "gzip"])
        do {
            return try await client.response(request)
        } catch GoogleAPIError.invalidArgument(let message) {
            // The API reports a stale ETag as 400; a changed live ETag means a conflict, not a bad body.
            let current: String?
            do { current = try await template(projectID: projectID).etag }
            catch is CancellationError { throw CancellationError() }
            catch { throw GoogleAPIError.invalidArgument(message) }
            if current != etag { throw GoogleAPIError.conflict(message) }
            throw GoogleAPIError.invalidArgument(message)
        }
    }
}
