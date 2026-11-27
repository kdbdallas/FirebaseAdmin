import Foundation
import SwiftData
import Testing
@testable import FirebaseAdmin

@MainActor @Suite struct MessagingModelTests {
    private func make(_ replies: [StubTransport.Reply] = [], delay: Duration? = nil,
                      target: MessageTarget = .topic("news")) throws -> (MessagingModel, StubTransport, ModelContext) {
        let transport = StubTransport(replies, delay: delay)
        let client = GoogleAPIClient(transport: transport, tokens: FakeTokenProvider())
        let ctx = try inMemoryContext()
        let m = MessagingModel(service: MessagingService(client: client), projectID: "p1", context: ctx)
        m.draft = MessageDraft(target: target)
        m.draft.title = "T"
        return (m, transport, ctx)
    }

    private func ok(_ name: String = "projects/p1/messages/1") -> StubTransport.Reply {
        .response(status: 200, body: Data(#"{"name":"\#(name)"}"#.utf8))
    }

    @Test func broadcastNeedsAcknowledgement() throws {
        let (m, _, _) = try make()
        #expect(!m.canSend); m.broadcastAcknowledged = true; #expect(m.canSend)
        m.draft.target = .token("tok")
        #expect(m.canSend)
    }

    @Test func acknowledgementResetsOnTargetChange() throws {
        let (m, _, _) = try make()
        m.broadcastAcknowledged = true
        m.draft.target = .topic("other")
        #expect(!m.broadcastAcknowledged)
    }

    @Test func acknowledgementResetsAfterSend() async throws {
        let (m, _, _) = try make([ok()])
        m.broadcastAcknowledged = true
        await m.send()
        #expect(!m.broadcastAcknowledged)
        #expect(!m.canSend)
    }

    @Test func acknowledgementDoesNotSurviveCancelOrReopen() throws {
        let (m, _, _) = try make()
        m.beginConfirmation()
        m.broadcastAcknowledged = true
        m.cancelConfirmation()
        #expect(!m.broadcastAcknowledged)
        m.draft.title = "edited"
        #expect(!m.canSend)
        m.broadcastAcknowledged = true
        m.beginConfirmation()
        #expect(!m.broadcastAcknowledged)
        #expect(!m.canSend)
    }

    @Test func testAndSendBackToBackSendOnce() async throws {
        let (m, transport, _) = try make([ok()], delay: .milliseconds(100), target: .token("tok"))
        async let a: Void = m.test(); async let b: Void = m.send(); _ = await (a, b)
        #expect(transport.requests.count == 1)
    }

    @Test func doubleSendSendsOnce() async throws {
        let (m, transport, _) = try make([ok()], delay: .milliseconds(100), target: .token("tok"))
        async let a: Void = m.send(); async let b: Void = m.send(); _ = await (a, b)
        #expect(transport.requests.count == 1)
    }

    @Test func everyAttemptIsLogged() async throws {
        let forbidden = Data(#"{"error":{"code":403,"message":"nope","status":"PERMISSION_DENIED"}}"#.utf8)
        let (m, transport, ctx) = try make([ok(), .response(status: 403, body: forbidden)], target: .token("tok"))
        await m.test()
        await m.send()
        let log = try ctx.fetch(FetchDescriptor<SentMessage>())
        #expect(log.count == 2)
        #expect(log.contains { $0.validateOnly && $0.messageName != nil })
        #expect(log.contains { !$0.validateOnly && $0.errorText != nil })
        #expect(transport.requests.count == 2)
        #expect(m.lastResult == .failure(.permissionDenied("nope")))
        #expect(log.contains { $0.errorText?.contains("doesn't have access to Cloud Messaging") == true })
    }

    /// The error's retry button runs a validate-only test, so after a failed real send it must
    /// not read as if it sends again.
    @Test func retryAfterAFailedSendIsLabelledAsATest() async throws {
        let forbidden = Data(#"{"error":{"code":403,"message":"nope","status":"PERMISSION_DENIED"}}"#.utf8)
        let (m, _, _) = try make([.response(status: 403, body: forbidden), .response(status: 403, body: forbidden)],
                                 target: .token("tok"))
        await m.test()
        #expect(m.retryTitle == "Try again")
        await m.send()
        #expect(m.retryTitle == "Test again")
    }

    @Test func successResultAndValidateFlag() async throws {
        let (m, transport, _) = try make([ok("projects/p1/messages/9")], target: .token("tok"))
        await m.test()
        #expect(m.lastResult == .success("projects/p1/messages/9"))
        let body = try JSONSerialization.jsonObject(with: transport.requests[0].httpBody!) as! [String: Any]
        #expect(body["validate_only"] as? Bool == true)
        #expect(transport.requests[0].url?.absoluteString == "https://fcm.googleapis.com/v1/projects/p1/messages:send")
    }

    @Test func invalidDraftNeverSends() async throws {
        let (m, transport, ctx) = try make(target: .token("tok"))
        m.draft.title = ""
        await m.send(); await m.test()
        #expect(transport.requests.isEmpty)
        #expect(try ctx.fetch(FetchDescriptor<SentMessage>()).isEmpty)
    }
}

@MainActor @Suite struct MessagingModelCacheTests {
    private let context: ModelContext

    init() throws { context = try inMemoryContext() }

    private func make(projectID: String) -> MessagingModel {
        let client = GoogleAPIClient(transport: StubTransport([]), tokens: FakeTokenProvider())
        return MessagingModel(service: MessagingService(client: client), projectID: projectID, context: context)
    }

    @Test func keepsTheDraftAcrossSectionSwitches() {
        let cache = MessagingModelCache()
        let first = cache.model(accountID: "a", projectID: "p") { make(projectID: "p") }
        first.draft.title = "Half written"
        // Switching sections destroys the section view; coming back asks the cache again.
        let again = cache.model(accountID: "a", projectID: "p") { make(projectID: "p") }
        #expect(again === first)
        #expect(again.draft.title == "Half written")
    }

    @Test func anotherProjectOrAccountStartsFresh() {
        let cache = MessagingModelCache()
        let first = cache.model(accountID: "a", projectID: "p") { make(projectID: "p") }
        let otherProject = cache.model(accountID: "a", projectID: "q") { make(projectID: "q") }
        #expect(otherProject !== first)
        let otherAccount = cache.model(accountID: "b", projectID: "q") { make(projectID: "q") }
        #expect(otherAccount !== otherProject)
    }
}
