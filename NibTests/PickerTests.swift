import Foundation
import SwiftData
import Testing
@testable import Nib

@Suite struct FuzzyMatcherTests {
    @Test func emptyQueryMatchesEverything() {
        #expect(FuzzyMatcher.score("", in: "anything") == 0)
    }

    @Test func caseInsensitiveContiguousMatch() {
        #expect(FuzzyMatcher.score("HELLO", in: "say hello world") != nil)
    }

    @Test func subsequenceMatches() {
        #expect(FuzzyMatcher.score("hwd", in: "hello world") != nil)
        #expect(FuzzyMatcher.score("xyz", in: "hello world") == nil)
    }

    @Test func contiguousBeatsScatteredAndEarlierBeatsLater() throws {
        let contiguous = try #require(FuzzyMatcher.score("deck", in: "client deck v2"))
        let scattered = try #require(FuzzyMatcher.score("deck", in: "do every check"))
        #expect(contiguous > scattered)

        let early = try #require(FuzzyMatcher.score("deck", in: "deck for client"))
        let late = try #require(FuzzyMatcher.score("deck", in: "for the client deck"))
        #expect(early > late)
    }
}

@MainActor
@Suite struct PickerViewModelTests {
    let store: ClipboardStore
    let model: PickerViewModel

    init() throws {
        let container = try Persistence.makeContainer(models: AppModel.models, inMemory: true)
        store = ClipboardStore(context: ModelContext(container))
        let start = Date(timeIntervalSince1970: 1_000)
        for (index, text) in ["alpha", "beta", "gamma"].enumerated() {
            store.add(ClipSnapshot(kind: .text, text: text), now: start.addingTimeInterval(Double(index)))
        }
        model = PickerViewModel(store: store)
        model.mode = .history
        model.refresh()
    }

    @Test func newestFirst() {
        #expect(model.entries.compactMap(\.clip?.text) == ["gamma", "beta", "alpha"])
    }

    @Test func selectionIsClamped() {
        model.moveSelection(by: -5)
        #expect(model.selection == 0)
        model.moveSelection(by: 10)
        #expect(model.selection == 2)
    }

    @Test func commandNumberPastesThatItem() {
        var pasted: (String?, Bool)?
        model.onPaste = { entry, plain in pasted = (entry.clip?.text, plain) }
        model.paste(at: 2, plainText: true)
        #expect(pasted?.0 == "alpha")
        #expect(pasted?.1 == true)
    }

    @Test func searchFiltersAndResetsSelection() {
        model.selection = 2
        model.query = "bet"
        #expect(model.entries.compactMap(\.clip?.text) == ["beta"])
        #expect(model.selection == 0)
    }

    @Test func pinnedComeFirst() {
        if let alpha = store.allItems().first(where: { $0.text == "alpha" }) { store.togglePin(alpha) }
        model.refresh()
        #expect(model.entries.first?.clip?.text == "alpha")
    }
}
