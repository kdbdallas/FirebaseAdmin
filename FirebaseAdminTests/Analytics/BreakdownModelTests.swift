import Foundation
import Testing
@testable import FirebaseAdmin

@MainActor @Suite struct BreakdownModelTests {
    private let context = DrillContext(propertyID: "123", projectID: "p1", projectName: "Shop", range: .last28,
                                       streamID: nil, streamLabel: "All streams")

    private func make(_ replies: [StubTransport.Reply] = [], delay: Duration? = nil, kind: DrillKind = .event,
                      board: QuotaBoard? = nil) -> (BreakdownModel, StubTransport) {
        let transport = StubTransport(replies, delay: delay)
        let service = AnalyticsService(client: GoogleAPIClient(transport: transport, tokens: FakeTokenProvider()))
        let model = BreakdownModel(service: service, context: context,
                                   subject: DrillSubject(kind: kind, name: "screen_view", total: 9), quotaBoard: board)
        return (model, transport)
    }

    private func reply(_ status: Int = 200, _ body: String = "{}") -> StubTransport.Reply {
        .response(status: status, body: Data(body.utf8))
    }

    private let item = CustomDimension(apiName: "customEvent:item_name", label: "Item name")
    private let metadata = #"{"dimensions":[{"apiName":"customEvent:item_name","uiName":"Item name"}]}"#

    @Test func initialSelection() {
        let (event, transport) = make()
        #expect(event.selected == .screens)
        #expect(event.state(for: .screens).value == nil)
        #expect(make(kind: .platform).0.selected == .events)
        #expect(transport.requests.isEmpty)
    }

    @Test func loadsOnlyTheSelectedBreakdown() async {
        let (model, transport) = make()
        await model.load(.screens)
        #expect(transport.requests.count == 1)
        #expect(model.state(for: .screens).value?.rows == [])
        #expect(model.state(for: .versions).value == nil)
    }

    @Test func loadedBreakdownIsNotRefetched() async {
        let (model, transport) = make()
        await model.load(.screens)
        await model.load(.screens)
        #expect(transport.requests.count == 1)
        await model.refresh()
        #expect(transport.requests.count == 2)
    }

    @Test func cancelledBreakdownLoadsAgain() async throws {
        let (model, _) = make(delay: .milliseconds(100))
        let first = Task { await model.load(.screens) }
        try await Task.sleep(for: .milliseconds(20))
        first.cancel()
        await first.value
        #expect(model.state(for: .screens).value == nil)
        await model.load(.screens)
        #expect(model.state(for: .screens).value != nil)
    }

    @Test func failureStaysOnItsOwnBreakdown() async {
        let quota = #"{"error":{"code":429,"message":"slow down","status":"RESOURCE_EXHAUSTED"}}"#
        let (model, _) = make([reply(), reply(429, quota), reply()])
        await model.load(.screens)
        await model.load(.versions)
        #expect(model.state(for: .versions).error == .quotaExceeded("slow down"))
        #expect(model.state(for: .screens).value != nil)
        await model.load(.versions)
        #expect(model.state(for: .versions).value != nil)
    }

    @Test func customDimensionsAppendForEvents() async {
        let (model, transport) = make([reply(200, metadata)])
        await model.loadCustomDimensions()
        await model.loadCustomDimensions()
        #expect(model.options.last == .custom(item))
        #expect(model.options.count == 5)
        #expect(transport.requests.count == 1)

        let (platform, other) = make(kind: .platform)
        await platform.loadCustomDimensions()
        #expect(other.requests.isEmpty)
    }

    @Test func metadataFailureKeepsStandardOptions() async {
        let denied = #"{"error":{"code":403,"message":"no","status":"PERMISSION_DENIED"}}"#
        let (model, _) = make([reply(403, denied), reply(200, metadata)])
        await model.loadCustomDimensions()
        #expect(model.options == [.screens, .versions, .platforms, .countries])
        await model.loadCustomDimensions()
        #expect(model.options.last == .custom(item))
    }

    @Test func quotaReachesTheBoard() async {
        let board = QuotaBoard()
        let body = #"{"propertyQuota":{"tokensPerDay":{"consumed":95,"remaining":5}}}"#
        let (model, _) = make([reply(200, body)], board: board)
        await model.load(.screens)
        #expect(model.quotaWarning != nil)
        #expect(board.byProperty["123"]?.projectName == "Shop")
    }
}
