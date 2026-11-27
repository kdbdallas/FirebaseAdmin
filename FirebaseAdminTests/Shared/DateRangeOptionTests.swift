import Foundation
import Testing
@testable import FirebaseAdmin

@Suite struct DateRangeOptionTests {
    @Test func analyticsStrings() {
        #expect(DateRangeOption.last28.analyticsCurrent == ("28daysAgo", "yesterday"))
        #expect(DateRangeOption.last28.analyticsPrevious == ("56daysAgo", "29daysAgo"))
        #expect(DateRangeOption.last7.analyticsCurrent == ("7daysAgo", "yesterday"))
        #expect(DateRangeOption.last7.analyticsPrevious == ("14daysAgo", "8daysAgo"))
        #expect(DateRangeOption.last90.analyticsPrevious == ("180daysAgo", "91daysAgo"))
    }

    @Test func ninetyDayIntervalIsInsideLimit() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let i = DateRangeOption.last90.interval(now: now)
        #expect(now.timeIntervalSince(i.start) == 90 * 86400 - 300)
        #expect(i.end == now)
    }

    @Test func rawValuesAndLabels() {
        #expect(DateRangeOption.allCases.map(\.rawValue) == [7, 28, 90])
        #expect(DateRangeOption.allCases.map(\.label) == ["Last 7 days", "Last 28 days", "Last 90 days"])
    }
}
