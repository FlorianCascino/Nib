import Foundation
import Testing
@testable import Nib

struct PilotFollowUpTests {
    @Test func someSentencesGoOnFromTheLastOne() {
        for sentence in ["En stuur die ook naar Jeroen", "Stuur die naar Tom", "Doe hetzelfde voor Philips", "And send it to Tom", "zet hem in mijn agenda", "En wat is de looptijd?", "maak daarvan een samenvatting"] {
            #expect(FollowUp.refersBack(sentence), "\(sentence)")
        }
        for sentence in ["Schrijf in Notities dat ik morgen bel", "Archiveer de mail die Anna stuurde", "Zoek hoeveel inwoners Rotterdam heeft", "Open Slack", "Zeg tegen Tom dat de cijfers morgen komen"] {
            #expect(!FollowUp.refersBack(sentence), "\(sentence)")
        }
    }

    @Test func aModelHearsWhatWasDone() {
        let exchange = Exchange(asked: "Mail Anna de cijfers", result: "Verstuurd", steps: ["Open Mail", "Click “Send”"])
        #expect(exchange.isRecent())
        #expect(!exchange.isRecent(at: .now.addingTimeInterval(400)))
        #expect(exchange.told.contains("Mail Anna de cijfers") && exchange.told.contains("Click “Send”"))
    }
}

struct PilotBlankTests {
    private let routine = Routine(name: "Weekrapport voor {Philips}", request: TaskRequest(text: "Maak het weekrapport voor Philips"), steps: [])

    @Test func theBlankComesOutOfTheSentence() {
        #expect(PilotPhrase("weekrapport voor Shell", routines: [routine]) == .runRoutine(routine.id, .with("Shell")))
        #expect(PilotPhrase("Doe weekrapport Shell Nederland.", routines: [routine]) == .runRoutine(routine.id, .with("Shell Nederland")))
        #expect(PilotPhrase("doe het weekrapport", routines: [routine]) == nil || PilotPhrase("doe het weekrapport", routines: [routine]) == .runRoutine(routine.id, .missing))
        #expect(PilotPhrase("weekrapport", routines: [routine]) == .runRoutine(routine.id, .missing))
        #expect(PilotPhrase("maak een weekrapport", routines: [routine]) == nil)
        #expect(routine.title == "Weekrapport voor …")
    }

    @Test func everywhereTheOldWordStoodTheNewOneComes() throws {
        var snapshot = ScreenSnapshot()
        snapshot.elements = [ScreenElement(id: 0, parent: nil, kind: .row, label: "Philips, week 52", frame: CGRect(x: 0, y: 0, width: 9, height: 9)),
                             ScreenElement(id: 1, parent: nil, kind: .field, label: "Titel", frame: CGRect(x: 0, y: 20, width: 9, height: 9))]
        let view = AgentView(snapshot: snapshot, table: ScreenTable(snapshot))
        var recorded = routine
        recorded.steps = [try #require(RecordedStep(.click(.element(1), .single), in: view)), try #require(RecordedStep(.type("Rapport philips, Philipsweg", into: 2), in: view))]
        let filled = recorded.filled(with: "Shell")
        #expect(filled.request.text == "Maak het weekrapport voor Shell")
        #expect(filled.steps[0].label == "Shell, week 52")
        #expect(filled.steps[1].action == .type("Rapport Shell, Philipsweg"))
    }

    @Test func aRoutineIsKeptWithABlank() {
        #expect(PilotPhrase("Bewaar dit als weekrapport waarbij Philips wisselt") == .keepRoutine("weekrapport {Philips}"))
        #expect(PilotPhrase("Bewaar dit als update naar Jeroen waarbij Jeroen wisselt") == .keepRoutine("update naar {Jeroen}"))
        #expect(PilotPhrase("Bewaar dit als weekrapport") == .keepRoutine("weekrapport"))
    }
}

struct PilotWordListTests {
    @Test func yourWordsComeBack() {
        let words = [SpokenWord(word: "Deloitte", heard: ["de lojte", "dolwat"]), SpokenWord(word: "Solaria")]
        #expect(WordList.corrected("Stuur De Lojte een mail over solaria.", with: words) == "Stuur Deloitte een mail over Solaria.")
        #expect(WordList.corrected("de lojtevergadering", with: words) == "de lojtevergadering")
        #expect(WordList.corrected("Niets te doen", with: words) == "Niets te doen")
    }

    @Test func severalWordsAtOnce() {
        #expect(WordList.split(" Deloitte, Solaria;  Nib\n\nGroundUp, deloitte ,") == ["Deloitte", "Solaria", "Nib", "GroundUp"])
        #expect(WordList.split("de lojte") == ["de lojte"])
        #expect(WordList.split(" , ").isEmpty)
    }

    @MainActor @Test func aWordIsChangedInOneGo() throws {
        let store = PilotStore(file: nil)
        for word in ["Deloite", "Solaria", "dolwat"] { store.learn(word) }
        let id = try #require(store.words.first { $0.word == "Deloite" }?.id)
        store.change(word: id, to: " Deloitte ", heard: ["de lojte", "De Lojte", "deloitte", "dolwat"])
        // What is heard instead of it is no longer a word of its own.
        #expect(store.words.map(\.word) == ["Solaria", "Deloitte"])
        #expect(store.words.last?.heard == ["de lojte", "dolwat"])
        store.change(word: id, to: "", heard: [])
        #expect(store.words.last == SpokenWord(id: id, word: "Deloitte"))
        store.remove(word: id)
        // The row closes after it is gone.
        store.change(word: id, to: "Deloitte", heard: ["x"])
        #expect(store.words.map(\.word) == ["Solaria"])
    }

    @Test func correctionsAreUnderstood() {
        #expect(WordCorrection("Nee, het is Deloitte, niet de lojte").map { [$0.word, $0.heard ?? ""] } == ["Deloitte", "de lojte"])
        #expect(WordCorrection("I said Solaria, not so larry a").map { [$0.word, $0.heard ?? ""] } == ["Solaria", "so larry a"])
        #expect(WordCorrection("Schrijf Jeroen voortaan als Jeroun").map { [$0.word, $0.heard ?? ""] } == ["Jeroun", "Jeroen"])
        #expect(WordCorrection("Onthoud het woord GroundUp").map { $0.word == "GroundUp" && $0.heard == nil } == true)
        for sentence in ["Schrijf een mail aan Tom als antwoord op zijn vraag van gisteren", "Het is mooi weer vandaag", "Onthoud dat ik met de trein reis"] { #expect(WordCorrection(sentence) == nil, "\(sentence)") }
    }

    @Test func theLanguageThatMakesSenseWins() {
        func best(_ dutch: String, _ english: String) -> String { LanguageChoice.best(dutch, english, firstIsDutch: true) }
        #expect(best("Ken joe mertje de poel rikwest", "Can you merge the pull request") == "Can you merge the pull request")
        #expect(best("Zet de timer op tien minuten", "Set the timer up teen minutes") == "Zet de timer op tien minuten")
        #expect(best("Ik ga morgen naar de meeting", "It got more he now the meeting") == "Ik ga morgen naar de meeting")
        #expect(best("", "Open the door") == "Open the door")
        #expect(LanguageChoice.best("klik op ok", "click up okay", firstIsDutch: true) { $0 == "klik op ok" } == "klik op ok")
    }

    @Test func errorsAreCountedPerWord() {
        #expect(SpeechScore.errors("Zet de afspraak in mijn agenda", against: "Zet de afspraak in mijn agenda.") == (0, 6))
        #expect(SpeechScore.errors("Zet een afspraak in de agenda", against: "Zet de afspraak in mijn agenda").wrong == 2)
        #expect(SpeechScore.errors("", against: "Zet de afspraak").wrong == 3)
        #expect(SpeechScore.dutch.count == 10 && SpeechScore.english.count == 10)
    }
}

struct PilotTrustTests {
    @Test func aTaskCanRunInTheBackground() {
        func task(_ sentence: String) -> (String, Bool) { let request = TaskRequest(sentence: sentence); return (request.text, request.isInBackground) }
        #expect(task("Zet de cijfers in Notities op de achtergrond") == ("Zet de cijfers in Notities", true))
        #expect(task("Archiveer de nieuwsbrieven terwijl ik verder werk.") == ("Archiveer de nieuwsbrieven", true))
        #expect(task("Op de achtergrond: maak een notitie met melk") == ("maak een notitie met melk", true))
        #expect(task("Clean up my downloads in the background") == ("Clean up my downloads", true))
        #expect(task("Nib, zoek de factuur van KPN op en doe dat op de achtergrond") == ("zoek de factuur van KPN op", true))
        // The background of a picture or a slide is something else.
        for sentence in ["Zet deze foto op de achtergrond", "Maak de achtergrond blauw", "Put this picture in the background", "Wat staat er op de achtergrond van deze foto?"] { #expect(!task(sentence).1, "\(sentence)") }
        if case .task(let request) = PilotRoute("Open Safari op de achtergrond", parser: CommandParser()) { #expect(request.isInBackground && request.text == "Open Safari") } else { Issue.record("not a task") }
    }

    @Test func routinesFromBeforeStillOpen() throws {
        let old = Data(#"{"id":"6F1B1C1E-3C1B-4B1E-9E57-2B1B0C6B7A11","text":"Doe iets","mode":"act","isQuestion":false}"#.utf8)
        #expect(try JSONDecoder().decode(TaskRequest.self, from: old).isInBackground == false)
    }

    @Test func aBetterModelIsOnlyOneThatIsThere() {
        let models = [LlamaModel(id: "unsloth/Qwen3.5-4B-GGUF:Q4_K_M"), LlamaModel(id: "unsloth/Qwen3.5-9B-GGUF:Q4_K_M"), LlamaModel(id: "Hcompany/Holo4-35B-A3B-GGUF:Q4_K_M")]
        #expect(ModelAdvice.better(than: "Qwen3.5-4B", of: models, memory: 24)?.id == models[1].id)
        #expect(ModelAdvice.better(than: "Qwen3.5-4B", of: models, memory: 64)?.id == models[2].id)
        #expect(ModelAdvice.better(than: "Holo4-35B-A3B", of: models, memory: 64) == nil)
        #expect(ModelAdvice.better(than: "Apple's model", of: Array(models.prefix(1)), memory: 16)?.id == models[0].id)
    }
}
