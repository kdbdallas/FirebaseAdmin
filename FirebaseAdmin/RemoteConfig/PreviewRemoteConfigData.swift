#if DEBUG
import Foundation
import SwiftUI

/// Sample Remote Config data for previews, served through a stub transport so the real model
/// (staging, conflicts, validation) runs unchanged.
enum PreviewRemoteConfigData {
    static func json(welcomeCopy: String = "Hello") -> String {
        """
        {
          "conditions": [
            {"name": "ios_beta", "expression": "device.os == 'ios'", "tagColor": "BLUE"},
            {"name": "ten_percent", "expression": "percent <= 10", "tagColor": "ORANGE"}
          ],
          "parameters": {
            "show_new_paywall": {
              "defaultValue": {"value": "false"},
              "conditionalValues": {"ios_beta": {"value": "true"}},
              "valueType": "BOOLEAN", "description": "Shows the redesigned paywall."
            },
            "max_items": {"defaultValue": {"useInAppDefault": true}, "valueType": "NUMBER"},
            "theme": {"defaultValue": {"value": "{\\"accent\\":\\"blue\\"}"}, "valueType": "JSON", "description": "Theme config"},
            "welcome_copy": {
              "defaultValue": {"value": "\(welcomeCopy)"},
              "conditionalValues": {"ios_beta": {"value": "Hey"}},
              "valueType": "STRING"
            },
            "experiment_param": {
              "defaultValue": {"experimentValue": {"experimentId": "exp_1", "variantValue": [{"variantId": "A", "value": "x"}]}}
            }
          },
          "parameterGroups": {
            "Onboarding": {
              "parameters": {
                "onboarding_variant": {"defaultValue": {"value": "A"}, "valueType": "STRING"}
              }
            }
          },
          "version": {"versionNumber": "42", "updateTime": "2026-11-20T10:00:00.000Z", "updateUser": {"email": "dev@example.com"}}
        }
        """
    }

    /// A model that has loaded the sample template. `staged` adds edits; `conflict` then changes
    /// `welcome_copy` in the "console" and refreshes, so that edit shows as a conflict.
    @MainActor static func model(staged: Bool, conflict: Bool) async -> RemoteConfigModel {
        let transport = PreviewRemoteConfigTransport(body: json())
        let client = GoogleAPIClient(transport: transport, tokens: PreviewTokens())
        let model = RemoteConfigModel(service: RemoteConfigService(client: client), projectID: "preview")
        await model.refresh()
        if staged {
            let welcome = RemoteConfigSlot(parameterKey: "welcome_copy", condition: nil)
            model.stage(RemoteConfigSlot(parameterKey: "show_new_paywall", condition: nil), .value("true"))
            model.stage(RemoteConfigSlot(parameterKey: "max_items", condition: nil), .value("25"))
            model.stage(welcome, .value("Hello there"))
        }
        if conflict {
            transport.body = json(welcomeCopy: "Hi there")
            await model.refresh()
        }
        return model
    }
}

/// Loads a preview model, then shows `content` with it.
struct PreviewRemoteConfigHost<Content: View>: View {
    var staged = false
    var conflict = false
    @ViewBuilder let content: (RemoteConfigModel) -> Content

    @State private var model: RemoteConfigModel?

    var body: some View {
        Group {
            if let model { content(model) } else { ProgressView() }
        }
        .task { model = await PreviewRemoteConfigData.model(staged: staged, conflict: conflict) }
    }
}

private final class PreviewRemoteConfigTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var current: String

    init(body: String) { current = body }

    var body: String {
        get { lock.withLock { current } }
        set { lock.withLock { current = newValue } }
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let isValidation = request.httpMethod == "PUT"
        let data = Data((isValidation ? "{}" : body).utf8)
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil,
                                       headerFields: ["ETag": "etag-\(body.count)"])!
        return (data, response)
    }
}

private struct PreviewTokens: AccessTokenProviding {
    func accessToken(forceRefresh: Bool) async throws -> String { "preview" }
    func reportUnauthenticated() async {}
}
#endif
