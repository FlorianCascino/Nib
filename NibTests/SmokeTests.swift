import Testing
@testable import Nib

@Suite struct SmokeTests {
    @Test func appModuleLoads() {
        #expect(Bool(true))
    }
}
