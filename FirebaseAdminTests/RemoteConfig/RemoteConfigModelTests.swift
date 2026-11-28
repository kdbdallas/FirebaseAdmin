import Foundation
import Testing
@testable import FirebaseAdmin

@MainActor @Suite struct RemoteConfigModelTests {
    private let paywall = RemoteConfigSlot(parameterKey: "show_new_paywall", condition: nil)
    private let maxItems = RemoteConfigSlot(parameterKey: "max_items", condition: nil)
    private let rollout = RemoteConfigSlot(parameterKey: "onboarding_variant", condition: "ten_percent")

    /// Builds a model and loads the first reply as its template.
    private func make(_ replies: [StubTransport.Reply], delay: Duration? = nil) async -> (RemoteConfigModel, StubTransport) {
        let transport = StubTransport(replies, delay: delay)
        let client = GoogleAPIClient(transport: transport, tokens: FakeTokenProvider())
        let model = RemoteConfigModel(service: RemoteConfigService(client: client), projectID: "p1")
        await model.refresh()
        return (model, transport)
    }

    /// The fixture, optionally with `max_items`'s default replaced and a different version number.
    private func template(maxItems: String? = nil, version: String? = nil) -> Data {
        var json = try! JSONValue.parse(Fixture.data("remote_config_template"))
        if let maxItems {
            json = json.setting(["parameters", "max_items", "defaultValue"], to: .object(["value": .string(maxItems)]))
        }
        if let version {
            json = json.setting(["version", "versionNumber"], to: .string(version))
        }
        return try! json.encoded()
    }

    private func ok(etag: String?, body: Data? = nil) -> StubTransport.Reply {
        .response(status: 200, body: body ?? template(), headers: etag.map { ["ETag": $0] } ?? [:])
    }

    private let validated = StubTransport.Reply.response(status: 200, body: Data("{}".utf8))

    private func error(_ status: Int, _ code: String, _ message: String) -> StubTransport.Reply {
        .response(status: status, body: Data(#"{"error":{"code":\#(status),"message":"\#(message)","status":"\#(code)"}}"#.utf8))
    }

    /// Yields to the main actor until `condition` holds, failing after a second instead of hanging.
    private func waitFor(_ condition: () -> Bool) async {
        let deadline = ContinuousClock.now + .seconds(1)
        while !condition() {
            guard ContinuousClock.now < deadline else { Issue.record("Timed out waiting"); return }
            await Task.yield()
        }
    }

    private func puts(_ transport: StubTransport, validateOnly: Bool) -> [URLRequest] {
        transport.requests.filter {
            $0.httpMethod == "PUT" && ($0.url?.query == "validateOnly=true") == validateOnly
        }
    }

    private func sentDefault(_ request: URLRequest, _ key: String) throws -> JSONValue? {
        try JSONValue.parse(try #require(request.httpBody)).value(at: ["parameters", key, "defaultValue"])
    }

    // MARK: Staging

    @Test func stagingRecordsBaseAndCounts() async {
        let (m, _) = await make([ok(etag: "e1")])
        m.stage(paywall, .value("true"))
        #expect(m.pendingCount == 1)
        #expect(m.edit(for: paywall)?.base == .value("false"))
        #expect(m.edit(for: paywall)?.new == .value("true"))
        #expect(m.edit(for: paywall)?.conflict == nil)
    }

    @Test func stagingOriginalValueRemovesEdit() async {
        let (m, _) = await make([ok(etag: "e1")])
        m.stage(paywall, .value("true"))
        m.stage(paywall, .value("false"))
        #expect(m.pendingCount == 0)
        #expect(m.edit(for: paywall) == nil)
    }

    @Test func managedSlotIgnored() async {
        let (m, _) = await make([ok(etag: "e1")])
        m.stage(rollout, .value("C"))
        m.stage(paywall, .managed(.rollout))
        m.stage(RemoteConfigSlot(parameterKey: "missing", condition: nil), .value("x"))
        #expect(m.edits.isEmpty)
    }

    @Test func stagingBeforeLoadIsNoOp() {
        let client = GoogleAPIClient(transport: StubTransport(), tokens: FakeTokenProvider())
        let m = RemoteConfigModel(service: RemoteConfigService(client: client), projectID: "p1")
        m.stage(paywall, .value("true"))
        #expect(m.edits.isEmpty)
    }

    @Test func orderedEditsFollowTemplateOrder() async {
        let (m, _) = await make([ok(etag: "e1")])
        let iosBeta = RemoteConfigSlot(parameterKey: "show_new_paywall", condition: "ios_beta")
        let onboarding = RemoteConfigSlot(parameterKey: "onboarding_variant", condition: nil)
        m.stage(iosBeta, .value("false"))
        m.stage(paywall, .value("true"))
        m.stage(maxItems, .value("5"))
        m.stage(onboarding, .value("B"))
        // Grouped parameters come first, then top-level keys sorted; a default precedes its conditions.
        #expect(m.orderedEdits.map(\.slot) == [onboarding, maxItems, paywall, iosBeta])
    }

    @Test func revertAndDiscard() async {
        let (m, _) = await make([ok(etag: "e1")])
        m.stage(paywall, .value("true"))
        m.stage(RemoteConfigSlot(parameterKey: "show_new_paywall", condition: "ios_beta"), .value("false"))
        m.stage(maxItems, .value("5"))
        m.revert(parameterKey: "show_new_paywall")
        #expect(m.edits.keys.map { $0 } == [maxItems])
        m.discardAll()
        #expect(m.pendingCount == 0)
    }

    // MARK: Rebase

    @Test func refreshRebasesUnchangedEdits() async {
        let (m, _) = await make([ok(etag: "e1"), ok(etag: "e2")])
        m.stage(paywall, .value("true"))
        await m.refresh()
        #expect(m.templates.state.value?.etag == "e2")
        #expect(m.edit(for: paywall)?.new == .value("true"))
        #expect(m.edit(for: paywall)?.conflict == nil)
        #expect(!m.hasConflicts)
    }

    @Test func refreshFlagsConflict() async {
        let (m, _) = await make([ok(etag: "e1"), ok(etag: "e2", body: template(maxItems: "7"))])
        m.stage(maxItems, .value("5"))
        await m.refresh()
        #expect(m.edit(for: maxItems)?.conflict == .changed(.value("7")))
        #expect(m.edit(for: maxItems)?.base == .inAppDefault)
        #expect(m.hasConflicts)
        #expect(!m.canPublish)
    }

    @Test func alreadyLiveSignalFiresWhenConsoleHoldsStagedValue() async {
        let (m, _) = await make([ok(etag: "e1"), ok(etag: "e2", body: template(maxItems: "5"))])
        m.stage(maxItems, .value("5"))
        await m.refresh()
        #expect(m.pendingCount == 0)
        #expect(m.alreadyLiveCount == 1)
    }

    @Test func useTheirsOnLastConflictDoesNotSignalAlreadyLive() async {
        let (m, _) = await make([ok(etag: "e1"), ok(etag: "e2", body: template(maxItems: "7"))])
        m.stage(maxItems, .value("5"))
        await m.refresh()
        await m.openReview()
        await m.resolve(maxItems, keepMine: false)
        #expect(m.pendingCount == 0)
        #expect(m.alreadyLiveCount == 0)
    }

    @Test func refreshDropsEditMatchingRemote() async {
        let (m, _) = await make([ok(etag: "e1"), ok(etag: "e2", body: template(maxItems: "5"))])
        m.stage(maxItems, .value("5"))
        await m.refresh()
        #expect(m.edit(for: maxItems) == nil)
        #expect(m.pendingCount == 0)
    }

    @Test func vanishedSlotIsConflictAndLast() async {
        let json = try! JSONValue.parse(template())
        var parameters = json["parameters"]?.objectValue ?? [:]
        parameters["max_items"] = nil
        let gone = json.setting(["parameters"], to: .object(parameters))
        let (m, _) = await make([ok(etag: "e1"), ok(etag: "e2", body: try! gone.encoded())])
        m.stage(maxItems, .value("5"))
        m.stage(paywall, .value("true"))
        await m.refresh()
        #expect(m.edit(for: maxItems)?.conflict == .removed)
        #expect(m.orderedEdits.map(\.slot) == [paywall, maxItems])
        await m.resolve(maxItems, keepMine: true)
        #expect(m.edit(for: maxItems) == nil)
        #expect(!m.hasConflicts)
    }

    @Test func remoteNowManagedCannotBeKept() async {
        let managed = try! JSONValue.parse(template())
            .setting(["parameters", "max_items", "defaultValue"], to: .object(["rolloutValue": .object(["rolloutId": .string("r")])]))
        let (m, _) = await make([ok(etag: "e1"), ok(etag: "e2", body: try! managed.encoded())])
        m.stage(maxItems, .value("5"))
        await m.refresh()
        #expect(m.edit(for: maxItems)?.conflict == .changed(.managed(.rollout)))
        await m.resolve(maxItems, keepMine: true)
        #expect(m.edit(for: maxItems) == nil)
    }

    @Test func failedRefreshKeepsEditsWithoutRebase() async {
        let (m, _) = await make([ok(etag: "e1"), error(503, "UNAVAILABLE", "down")])
        m.stage(maxItems, .value("5"))
        await m.refresh()
        #expect(m.templates.refreshError != nil)
        #expect(m.edit(for: maxItems)?.conflict == nil)
        #expect(m.pendingCount == 1)
    }

    @Test func resolveKeepMineAndTakeTheirs() async {
        var body = try! JSONValue.parse(template(maxItems: "7"))
        body = body.setting(["parameters", "show_new_paywall", "defaultValue"], to: .object(["value": .string("maybe")]))
        let (m, _) = await make([ok(etag: "e1"), ok(etag: "e2", body: try! body.encoded())])
        m.stage(maxItems, .value("5"))
        m.stage(paywall, .value("true"))
        await m.refresh()
        #expect(m.hasConflicts)

        await m.resolve(maxItems, keepMine: true)
        let kept = m.edit(for: maxItems)
        #expect(kept?.base == .value("7"))
        #expect(kept?.new == .value("5"))
        #expect(kept?.conflict == nil)
        #expect(m.hasConflicts)

        await m.resolve(paywall, keepMine: false)
        #expect(m.edit(for: paywall) == nil)
        #expect(!m.hasConflicts)
        #expect(m.pendingCount == 1)
    }

    // MARK: Review

    @Test func openReviewValidatesAppliedBody() async throws {
        let (m, transport) = await make([ok(etag: "e1"), validated])
        m.stage(maxItems, .value("5"))
        await m.openReview()
        #expect(m.review == .ready)
        let put = try #require(puts(transport, validateOnly: true).first)
        #expect(put.value(forHTTPHeaderField: "If-Match") == "e1")
        #expect(try sentDefault(put, "max_items") == .object(["value": .string("5")]))
        #expect(try sentDefault(put, "show_new_paywall") == .object(["value": .string("false")]))
        #expect(m.canPublish)
    }

    @Test func validationPermissionDeniedKeepsEdits() async {
        let (m, _) = await make([ok(etag: "e1"), error(403, "PERMISSION_DENIED", "Nope")])
        m.stage(maxItems, .value("5"))
        await m.openReview()
        #expect(m.review == .invalid(.permissionDenied("Nope")))
        #expect(m.pendingCount == 1)
        #expect(!m.canPublish)
    }

    @Test func openReviewWithConflictsSkipsValidation() async {
        let (m, transport) = await make([ok(etag: "e1"), ok(etag: "e2", body: template(maxItems: "7"))])
        m.stage(maxItems, .value("5"))
        await m.refresh()
        await m.openReview()
        #expect(m.review == .ready)
        #expect(puts(transport, validateOnly: true).isEmpty)
        #expect(!m.canPublish)
    }

    @Test func validationErrorBlocksPublish() async {
        let (m, _) = await make([ok(etag: "e1"), error(400, "INVALID_ARGUMENT", "Bad value"), ok(etag: "e1")])
        m.stage(maxItems, .value("5"))
        await m.openReview()
        #expect(m.review == .invalid(.invalidArgument("Bad value")))
        #expect(!m.canPublish)
    }

    @Test func stagingAfterValidationRevalidates() async throws {
        let (m, transport) = await make([ok(etag: "e1"), validated, validated])
        m.stage(maxItems, .value("5"))
        await m.openReview()
        #expect(m.canPublish)
        m.stage(paywall, .value("true"))
        #expect(!m.canPublish) // the validated body no longer matches
        await m.revalidation?.value
        let validations = puts(transport, validateOnly: true)
        #expect(validations.count == 2)
        let second = try #require(validations.last)
        #expect(try sentDefault(second, "max_items") == .object(["value": .string("5")]))
        #expect(try sentDefault(second, "show_new_paywall") == .object(["value": .string("true")]))
        #expect(m.review == .ready)
        #expect(m.canPublish)
    }

    @Test func burstOfEditsRevalidatesOnce() async {
        let (m, transport) = await make([ok(etag: "e1"), validated, validated])
        m.stage(maxItems, .value("5"))
        await m.openReview()
        m.stage(paywall, .value("true"))
        m.stage(RemoteConfigSlot(parameterKey: "show_new_paywall", condition: "ios_beta"), .value("false"))
        m.revert(parameterKey: "max_items")
        await m.revalidation?.value
        #expect(puts(transport, validateOnly: true).count == 2)
        #expect(m.canPublish)
    }

    @Test func refreshWithNewETagRevalidatesOpenReview() async throws {
        let (m, transport) = await make([ok(etag: "e1"), validated, ok(etag: "e2"), validated])
        m.stage(maxItems, .value("5"))
        await m.openReview()
        await m.refresh()
        let validations = puts(transport, validateOnly: true)
        #expect(validations.count == 2)
        #expect(validations.last?.value(forHTTPHeaderField: "If-Match") == "e2")
        #expect(m.canPublish)
    }

    @Test func closedReviewDoesNotRevalidate() async {
        let (m, transport) = await make([ok(etag: "e1"), validated])
        m.stage(maxItems, .value("5"))
        await m.openReview()
        m.closeReview()
        m.stage(paywall, .value("true"))
        await m.revalidation?.value
        await m.refresh()
        #expect(puts(transport, validateOnly: true).count == 1)
        #expect(m.review == .closed)
    }

    @Test func cancelledValidationClearsNotice() async {
        let (m, _) = await make([
            ok(etag: "e1"), validated, error(409, "ABORTED", "Version mismatch"),
            ok(etag: "e2", body: template(maxItems: "7")),
        ], delay: .milliseconds(20))
        m.stage(maxItems, .value("5"))
        await m.openReview()
        await m.publish()
        #expect(m.conflictNotice)
        let resolving = Task { await m.resolve(maxItems, keepMine: true) }
        await waitFor { m.review == .validating }
        resolving.cancel()
        await resolving.value
        #expect(m.review == .closed)
        #expect(!m.conflictNotice)
        #expect(!m.canPublish)
    }

    @Test func closeReviewClearsNotice() async {
        let (m, _) = await make([ok(etag: "e1"), validated])
        m.stage(maxItems, .value("5"))
        await m.openReview()
        m.closeReview()
        #expect(m.review == .closed)
        #expect(!m.conflictNotice)
        #expect(!m.canPublish)
    }

    // MARK: Publish

    @Test func publishSuccessClearsEdits() async throws {
        let (m, transport) = await make([
            ok(etag: "e1"), validated, ok(etag: "e2", body: template(maxItems: "5", version: "43")),
        ])
        m.stage(maxItems, .value("5"))
        await m.openReview()
        await m.publish()
        #expect(m.edits.isEmpty)
        #expect(m.lastPublishedVersion == "43")
        #expect(m.templates.state.value?.etag == "e2")
        #expect(m.review == .closed)
        let put = try #require(puts(transport, validateOnly: false).first)
        #expect(put.value(forHTTPHeaderField: "If-Match") == "e1")
        #expect(try sentDefault(put, "max_items") == .object(["value": .string("5")]))
    }

    @Test func editStagedDuringPublishIsBasedOnPublishedValue() async {
        let (m, _) = await make([
            ok(etag: "e1"), validated, ok(etag: "e2", body: template(maxItems: "5", version: "43")),
        ], delay: .milliseconds(20))
        m.stage(maxItems, .value("5"))
        await m.openReview()
        let publishing = Task { await m.publish() }
        await waitFor { m.review == .publishing }
        m.stage(maxItems, .value("6"))   // same slot as the in-flight publish
        m.stage(paywall, .value("true")) // a slot the publish didn't touch
        await publishing.value
        #expect(m.review == .closed)
        #expect(m.edit(for: maxItems) == RemoteConfigEdit(slot: maxItems, base: .value("5"), new: .value("6"), conflict: nil))
        #expect(m.edit(for: paywall) == RemoteConfigEdit(slot: paywall, base: .value("false"), new: .value("true"), conflict: nil))
        #expect(!m.hasConflicts)
    }

    @Test func publishWithoutReviewDoesNothing() async {
        let (m, transport) = await make([ok(etag: "e1")])
        m.stage(maxItems, .value("5"))
        await m.publish()
        #expect(transport.requests.count == 1)
        #expect(m.pendingCount == 1)
    }

    @Test func publishConflictRefetchesAndReopens() async {
        let (m, transport) = await make([
            ok(etag: "e1"), validated, error(409, "ABORTED", "Version mismatch"),
            ok(etag: "e2", body: template(maxItems: "7")),
        ])
        m.stage(maxItems, .value("5"))
        await m.openReview()
        await m.publish()
        #expect(m.conflictNotice)
        #expect(m.hasConflicts)
        #expect(m.edit(for: maxItems)?.conflict == .changed(.value("7")))
        #expect(m.review == .ready)
        #expect(!m.canPublish)
        #expect(puts(transport, validateOnly: false).count == 1)
        #expect(m.templates.state.value?.etag == "e2")
    }

    @Test func resolvingLastConflictRevalidates() async throws {
        let (m, transport) = await make([
            ok(etag: "e1"), validated, error(409, "ABORTED", "Version mismatch"),
            ok(etag: "e2", body: template(maxItems: "7")), validated,
        ])
        m.stage(maxItems, .value("5"))
        await m.openReview()
        await m.publish()
        #expect(!m.canPublish)

        await m.resolve(maxItems, keepMine: true)
        let validations = puts(transport, validateOnly: true)
        #expect(validations.count == 2)
        let second = try #require(validations.last)
        #expect(second.value(forHTTPHeaderField: "If-Match") == "e2")
        #expect(try sentDefault(second, "max_items") == .object(["value": .string("5")]))
        #expect(m.review == .ready)
        #expect(m.canPublish)
        #expect(puts(transport, validateOnly: false).count == 1)
    }

    @Test func backToBackPublishSendsOnce() async {
        let (m, transport) = await make([
            ok(etag: "e1"), validated, ok(etag: "e2", body: template(maxItems: "5", version: "43")),
        ])
        m.stage(maxItems, .value("5"))
        await m.openReview()
        async let a: Void = m.publish(); async let b: Void = m.publish(); _ = await (a, b)
        #expect(puts(transport, validateOnly: false).count == 1)
        #expect(m.edits.isEmpty)
    }

    @Test func conflictWithFailedRefetchKeepsPublishOff() async {
        let (m, transport) = await make([
            ok(etag: "e1"), validated, error(409, "ABORTED", "Version mismatch"), error(503, "UNAVAILABLE", "down"),
        ])
        m.stage(maxItems, .value("5"))
        await m.openReview()
        await m.publish()
        #expect(m.conflictNotice)
        #expect(m.review == .failed(.server(status: 503, message: "down")))
        #expect(m.pendingCount == 1)
        #expect(!m.canPublish)
        #expect(puts(transport, validateOnly: false).count == 1)
    }

    @Test func publishPermissionDeniedKeepsEdits() async {
        let (m, _) = await make([ok(etag: "e1"), validated, error(403, "PERMISSION_DENIED", "Nope")])
        m.stage(maxItems, .value("5"))
        await m.openReview()
        await m.publish()
        #expect(m.review == .failed(.permissionDenied("Nope")))
        #expect(m.pendingCount == 1)
        // The user can tap Publish again; the reviewed body hasn't changed.
        #expect(m.canPublish)
    }

    @Test func lostConnectionWhilePublishingIsFlaggedAsUnknownOutcome() async {
        let (m, _) = await make([ok(etag: "e1"), validated, .failure(URLError(.networkConnectionLost))])
        m.stage(maxItems, .value("5"))
        await m.openReview()
        await m.publish()
        guard case .failed(.network) = m.review else { Issue.record("expected network failure"); return }
        #expect(m.publishOutcomeUnknown)
        #expect(m.pendingCount == 1)
        await m.openReview()
        #expect(!m.publishOutcomeUnknown)
    }

    @Test func publishSendsWholeTemplateWithOnlyOnePathChanged() async throws {
        let (m, transport) = await make([ok(etag: "e1"), validated, ok(etag: "e2")])
        m.stage(maxItems, .value("5"))
        await m.openReview()
        await m.publish()
        let put = try #require(puts(transport, validateOnly: false).first)
        let sent = try JSONValue.parse(try #require(put.httpBody))
        let expected = try JSONValue.parse(Fixture.data("remote_config_template"))
            .setting(["parameters", "max_items", "defaultValue"], to: .object(["value": .string("5")]))
        #expect(sent == expected)
    }

    @Test func missingETagDisablesPublish() async {
        let (m, transport) = await make([ok(etag: nil)])
        m.stage(maxItems, .value("5"))
        #expect(!m.canPublish)
        #expect(m.publishBlockedReason == "Google didn't send a version tag, so publishing is off. Pull to refresh.")
        await m.openReview()
        #expect(m.review == .ready)
        #expect(transport.requests.allSatisfy { $0.httpMethod != "PUT" })
        #expect(!m.canPublish)
    }

    @Test func publishBlockedReasonNilWithETag() async {
        let (m, _) = await make([ok(etag: "e1")])
        #expect(m.publishBlockedReason == nil)
    }

    // MARK: Cache

    @Test func cacheReturnsSameModelPerProject() {
        let client = GoogleAPIClient(transport: StubTransport(), tokens: FakeTokenProvider())
        let service = RemoteConfigService(client: client)
        let cache = RemoteConfigModelCache()
        let a = cache.model(accountID: "a", projectID: "p1") { RemoteConfigModel(service: service, projectID: "p1") }
        let b = cache.model(accountID: "a", projectID: "p1") { RemoteConfigModel(service: service, projectID: "p1") }
        let c = cache.model(accountID: "a", projectID: "p2") { RemoteConfigModel(service: service, projectID: "p2") }
        #expect(a === b)
        #expect(a !== c)
    }
}
