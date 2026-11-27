import Testing
import Foundation
@testable import FirebaseAdmin

@Suite struct SmokeTests {
    @Test func appModuleLoads() { #expect(Bundle.main.bundleIdentifier?.hasSuffix(".FirebaseAdmin") == true) }
}
