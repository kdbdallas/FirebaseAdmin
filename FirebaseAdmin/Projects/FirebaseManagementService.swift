import Foundation

struct FirebaseManagementService: Sendable {
    let client: GoogleAPIClient
    private static let base = "https://firebase.googleapis.com/v1beta1"

    func listProjects() async throws -> [FirebaseProject] {
        struct Page: Decodable {
            struct Item: Decodable { var projectId: String; var projectNumber: String?; var displayName: String? }
            var results: [Item]?
            var nextPageToken: String?
        }
        var projects: [FirebaseProject] = []
        var pageToken: String?
        repeat {
            var components = URLComponents(string: "\(Self.base)/projects")!
            components.queryItems = [URLQueryItem(name: "pageSize", value: "100")]
                + (pageToken.map { [URLQueryItem(name: "pageToken", value: $0)] } ?? [])
            let page = try await client.decode(
                APIRequest(api: .firebaseManagement, url: components.url!), as: Page.self)
            projects += (page.results ?? []).map { item in
                let name = (item.displayName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                return FirebaseProject(id: item.projectId, number: item.projectNumber ?? "",
                                       displayName: name.isEmpty ? item.projectId : name)
            }
            pageToken = page.nextPageToken.flatMap { $0.isEmpty ? nil : $0 }
        } while pageToken != nil
        return projects
    }

    func listApps(projectID: String) async throws -> [ProjectApp] {
        let ios = try await apps(projectID: projectID, platform: .ios)
        let android = try await apps(projectID: projectID, platform: .android)
        return (ios + android).sorted {
            if $0.platform != $1.platform { return $0.platform == .ios }
            return $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending
        }
    }

    func analyticsLink(projectID: String) async throws -> AnalyticsLink? {
        struct Details: Decodable {
            struct Property: Decodable { var id: String }
            struct Mapping: Decodable { var app: String?; var streamId: String }
            var analyticsProperty: Property?
            var streamMappings: [Mapping]?
        }
        let request = APIRequest(
            api: .firebaseManagement,
            url: URL(string: "\(Self.base)/projects/\(projectID)/analyticsDetails")!,
            targetProjectID: projectID)
        do {
            let details = try await client.decode(request, as: Details.self)
            guard let property = details.analyticsProperty else { return nil }
            let propertyID = property.id.replacingOccurrences(of: "properties/", with: "")
            let streams = (details.streamMappings ?? []).map {
                AnalyticsStream(streamID: $0.streamId,
                                appID: $0.app?.split(separator: "/").last.map(String.init))
            }
            return AnalyticsLink(propertyID: propertyID, streams: streams)
        } catch GoogleAPIError.notFound {
            return nil
        }
    }

    private func apps(projectID: String, platform: AppPlatform) async throws -> [ProjectApp] {
        struct Response: Decodable {
            struct App: Decodable {
                var appId: String
                var displayName: String?
                var bundleId: String?
                var packageName: String?
            }
            var apps: [App]?
        }
        let path = platform == .ios ? "iosApps" : "androidApps"
        let request = APIRequest(
            api: .firebaseManagement,
            url: URL(string: "\(Self.base)/projects/\(projectID)/\(path)")!,
            targetProjectID: projectID)
        let response = try await client.decode(request, as: Response.self)
        return (response.apps ?? []).map {
            let name = ($0.displayName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let identifier = (platform == .ios ? $0.bundleId : $0.packageName) ?? ""
            return ProjectApp(id: $0.appId, displayName: name.isEmpty ? identifier : name,
                              identifier: identifier, platform: platform)
        }
    }
}
