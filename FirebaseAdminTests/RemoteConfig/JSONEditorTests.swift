import SwiftUI
import UIKit
import Testing
@testable import FirebaseAdmin

/// Hosts the real parameter screen, because the keyboard's behaviour is set on the UIKit view.
@MainActor @Suite struct JSONEditorTests {
    private func hostedEditor() async throws -> (UIWindow, UITextView, RemoteConfigModel) {
        let reply = StubTransport.Reply.response(status: 200, body: Fixture.data("remote_config_template"),
                                                 headers: ["ETag": "e1"])
        let client = GoogleAPIClient(transport: StubTransport([reply]), tokens: FakeTokenProvider())
        let model = RemoteConfigModel(service: RemoteConfigService(client: client), projectID: "p1")
        await model.refresh()
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(
            rootView: NavigationStack { ParameterDetailView(model: model, parameterKey: "theme") })
        window.makeKeyAndVisible()
        func find(_ view: UIView) -> UITextView? {
            view as? UITextView ?? view.subviews.lazy.compactMap(find).first
        }
        var found: UITextView?
        for _ in 0..<50 where found == nil {
            try await Task.sleep(for: .milliseconds(20))
            found = find(window)
        }
        return (window, try #require(found), model)
    }

    @Test func keyboardDoesNotRewritePunctuation() async throws {
        let (window, editor, _) = try await hostedEditor()
        defer { window.isHidden = true }
        #expect(editor.smartQuotesType == .no)
        #expect(editor.smartDashesType == .no)
        #expect(editor.smartInsertDeleteType == .no)
        #expect(editor.autocorrectionType == .no)
        #expect(editor.autocapitalizationType == .none)
    }

    @Test func typingInTheEditorStagesTheValue() async throws {
        let (window, editor, model) = try await hostedEditor()
        defer { window.isHidden = true }
        let slot = RemoteConfigSlot(parameterKey: "theme", condition: nil)
        #expect(model.edit(for: slot) == nil)
        editor.becomeFirstResponder()
        editor.selectedRange = NSRange(location: 1, length: 0) // just after "{"
        editor.insertText("\"added\": true,")
        try await Task.sleep(for: .milliseconds(100))
        guard case .value(let staged)? = model.edit(for: slot)?.new else {
            Issue.record("nothing staged; editor text: \(editor.text ?? "")")
            return
        }
        #expect(staged.hasPrefix(#"{"added":true,"#))
    }
}
