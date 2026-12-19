import Testing
@testable import Nib

@Suite struct UpdaterTests {
    @Test func parsesBuildNumbers() {
        #expect(Updater.buildNumber(ofZipNamed: "Nib-build-12.zip") == 12)
        #expect(Updater.buildNumber(ofZipNamed: "Nib-build-7 (1).zip") == 7)
        #expect(Updater.buildNumber(ofZipNamed: "Nib-build-.zip") == nil)
        #expect(Updater.buildNumber(ofZipNamed: "Murmur-build-3.zip") == nil)
        #expect(Updater.buildNumber(ofZipNamed: "Nib-build-3.txt") == nil)
    }
}
