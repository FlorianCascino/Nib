import Foundation
import Testing
@testable import Nib

@MainActor
@Suite("Pilot in Office")
struct OfficeHandsTests {
    @Test func saysWhatWentWrong() {
        #expect(OfficeScript.explained("/x/powerpoint.scpt: execution error: There is no slide 9; there are 4 (-2700)\n", .powerpoint) == "There is no slide 9; there are 4")
        #expect(OfficeScript.explained("x.scpt: execution error: Microsoft Word got an error: Can’t get document 1. (-1728)", .word) == "Can’t get document 1.")
        #expect(OfficeScript.explained("x.scpt: execution error: Not authorized to send Apple events to Microsoft Excel. (-1743)", .excel).contains("Automation"))
        #expect(OfficeScript.explained("", .excel).contains("didn’t answer"))
    }

    @Test func givesExcelWhatItReads() {
        #expect(OfficeHands.arguments(WorkOrder(.cell, "B4", ["1.250,50"]), in: .excel) == ["cell", "B4", "1250.50"])
        #expect(OfficeHands.arguments(WorkOrder(.fill, "D2:D9", ["=ALS(B2>0;C2/B2;0)"]), in: .excel) == ["fill", "D2:D9", "=IF(B2>0,C2/B2,0)"])
        #expect(OfficeHands.arguments(WorkOrder(.rows, "A1", ["Maand | Omzet", "Jan | 1.200,50"]), in: .excel) == ["rows", "A1", "Maand | Omzet", "Jan | 1200.50"])
        #expect(OfficeHands.arguments(WorkOrder(.calc, "", ["SOM(B2:B9)"]), in: .excel) == ["calc", "", "=SUM(B2:B9)"])
        #expect(OfficeHands.arguments(WorkOrder(.text, "2", ["1.250,50"]), in: .word) == ["text", "2", "1.250,50"])
    }

    @Test func countsWhatUndoNeeds() {
        #expect(OfficeHands.steps(WorkOrder(.style, "3-7 bullets")) == 5)
        #expect(OfficeHands.steps(WorkOrder(.style, "3 heading2")) == 1)
        #expect(OfficeHands.steps(WorkOrder(.style, "selection heading2")) == 1)
        #expect(OfficeHands.steps(WorkOrder(.slide, "end", ["Titel", "Punt"])) == 1)
    }

    /// What the test in Settings tries is what a model may write.
    @Test(arguments: [WorkApp.word, .powerpoint]) func testsRealOrders(_ app: WorkApp) {
        let known = Set(WorkLanguage.words(app).map(\.verb))
        #expect(OfficeCheck.orders(app).count > 20)
        #expect(known.isSubset(of: OfficeCheck.orders(app).map(\.verb)))
    }

    /// Reads the scripts in with the words of the app that is on this Mac; opens nothing.
    @Test(arguments: [WorkApp.word, .powerpoint, .excel])
    func scriptsAreInOrder(_ app: WorkApp) async throws {
        guard WorkPlaces.isInstalled(app) else { return }
        let script = try await OfficeScript.prepare(app)
        #expect(FileManager.default.fileExists(atPath: script.path))
    }
}
