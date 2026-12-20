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

@Suite struct UpdaterLogTests {
    @Test func readsTheLastInstallResult() {
        #expect(Updater.installFailure(inLog: "Sat Dec 20 installing /tmp/x\ninstalled\n") == nil)
        #expect(Updater.installFailure(inLog: "x\nmv: rename /Applications/Nib.app: Operation not permitted\ncould not move the old app aside\n")?
            .contains("App Management") == true)
        #expect(Updater.installFailure(inLog: "x\ncopy failed, restoring the old app\n") != nil)
    }
}
