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
        let denied = "x\nmv: rename /Applications/Nib.app to /tmp/Nib-old.app: Permission denied\ncould not move the old app aside\n"
        #expect(Updater.installFailure(inLog: denied)?.contains("App Management") == true)
    }
}

@Suite struct VersionTests {
    @Test func parsesVersionedZips() {
        #expect(Updater.version(ofZipNamed: "Nib-0.3.1.zip") == AppVersion("0.3.1"))
        #expect(Updater.version(ofZipNamed: "Nib-1.10.0 (1).zip") == AppVersion("1.10.0"))
        #expect(Updater.version(ofZipNamed: "Nib-build-12.zip") == nil)
        #expect(Updater.version(ofZipNamed: "Nib-x.zip") == nil)
    }

    @Test func comparesVersions() throws {
        let a = try #require(AppVersion("0.3.9"))
        let b = try #require(AppVersion("0.10.0"))
        #expect(a < b)
        #expect(try #require(AppVersion("1.0")) > b)
    }
}
