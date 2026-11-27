import Testing
@testable import FirebaseAdmin

@MainActor @Suite struct QuotaBoardTests {
    @Test func keepsTheLatestQuotaPerProperty() {
        let board = QuotaBoard()
        let low = PropertyQuota(tokensPerDay: .init(consumed: 190, remaining: 10), tokensPerHour: nil)
        let ok = PropertyQuota(tokensPerDay: .init(consumed: 10, remaining: 190), tokensPerHour: nil)
        board.update(propertyID: "1", projectName: "One", quota: low)
        board.update(propertyID: "2", projectName: "Two", quota: ok)
        board.update(propertyID: "1", projectName: "One", quota: ok)
        #expect(board.byProperty.count == 2)
        #expect(board.byProperty["1"]?.quota == ok)
        #expect(board.byProperty["2"]?.projectName == "Two")
    }
}
