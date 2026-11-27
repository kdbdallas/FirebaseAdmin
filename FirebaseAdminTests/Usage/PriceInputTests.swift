import Foundation
import Testing
@testable import FirebaseAdmin

@Suite struct PriceInputTests {
    @Test(arguments: [("6.25", "6.25"), ("6,25", "6.25"), ("0", "0"), ("10", "10")])
    func acceptsPlainNumbers(text: String, expected: String) {
        #expect(PriceInput.parse(text) == Decimal(string: expected))
    }

    @Test(arguments: ["1,234.5", "6.25abc", "-1", "", "abc", "6.", ".5", "1.2.3", "1e3"])
    func rejectsEverythingElse(text: String) {
        #expect(PriceInput.parse(text) == nil)
    }
}
