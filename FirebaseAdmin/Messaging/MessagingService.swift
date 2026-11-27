import Foundation

struct MessagingService: Sendable {
    let client: GoogleAPIClient

    private struct SendResponse: Decodable { var name: String }

    /// Sends (or, with `validateOnly`, only validates) a message. Returns the response `name`.
    func send(_ d: MessageDraft, projectID: String, validateOnly: Bool) async throws -> String {
        let body: Data
        do {
            body = try d.requestBody(validateOnly: validateOnly)
        } catch {
            throw GoogleAPIError.invalidArgument("Couldn't build the message: \(error.localizedDescription)")
        }
        let request = APIRequest(
            api: .fcm, method: "POST",
            url: URL(string: "https://fcm.googleapis.com/v1/projects/\(projectID)/messages:send")!,
            body: body, targetProjectID: projectID)
        return try await client.decode(request, as: SendResponse.self).name
    }
}
