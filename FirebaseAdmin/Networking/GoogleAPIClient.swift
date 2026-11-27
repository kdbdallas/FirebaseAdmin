import Foundation

struct GoogleAPIClient: Sendable {
    private let transport: any HTTPTransport
    private let tokens: any AccessTokenProviding
    private let quotaModes: [GoogleAPI: QuotaMode]

    init(transport: any HTTPTransport, tokens: any AccessTokenProviding, quotaModes: [GoogleAPI: QuotaMode] = [:]) {
        self.transport = transport
        self.tokens = tokens
        self.quotaModes = quotaModes
    }

    func data(_ r: APIRequest) async throws -> Data {
        var (data, status) = try await perform(r, forceRefresh: false)
        if status == 401 {
            (data, status) = try await perform(r, forceRefresh: true)
            if status == 401 {
                await tokens.reportUnauthenticated()
                throw GoogleAPIError.unauthenticated
            }
        }
        guard (200..<300).contains(status) else {
            throw GoogleAPIError.from(status: status, body: data)
        }
        return data
    }

    func decode<T: Decodable>(_ r: APIRequest, as: T.Type) async throws -> T {
        let data = try await data(r)
        do {
            return try JSONDecoder.google.decode(T.self, from: data)
        } catch {
            throw GoogleAPIError.decoding(String(describing: error))
        }
    }

    private func perform(_ r: APIRequest, forceRefresh: Bool) async throws -> (Data, Int) {
        let token = try await tokens.accessToken(forceRefresh: forceRefresh)
        var request = URLRequest(url: r.url)
        request.httpMethod = r.method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body = r.body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if quotaModes[r.api] == .targetProject, let project = r.targetProjectID {
            request.setValue(project, forHTTPHeaderField: "x-goog-user-project")
        }
        do {
            let (data, response) = try await transport.send(request)
            return (data, response.statusCode)
        } catch let error as URLError {
            if error.code == .cancelled || Task.isCancelled { throw CancellationError() }
            throw GoogleAPIError.network(error.localizedDescription)
        }
    }
}
