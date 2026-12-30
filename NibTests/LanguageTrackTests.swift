import Foundation
import Testing
@testable import Nib

/// English that a Dutch recogniser turns into Dutch, and the other way round.
struct LanguageTrackTests {
    /// Words of 0.3 s after one another; "|" is a pause of a second.
    private func words(_ text: String, sure: Double?) -> [HeardWord] {
        var time = 0.0
        return text.split(separator: " ").compactMap { word in
            if word == "|" { time += 1; return nil }
            defer { time += 0.3 }
            return HeardWord(text: String(word), start: time, end: time + 0.28, confidence: sure)
        }
    }

    private func text(_ dutch: String, _ english: String, sure: (Double, Double)? = nil) -> String {
        LanguageTrack.text(words(dutch, sure: sure?.0), words(english, sure: sure?.1), firstIsDutch: true)
    }

    @Test(arguments: [
        ("Aai woud laak", "I would like"), ("Ken joe plies", "Can you please"), ("Dis paragraaf ekspleens", "This paragraph explains"),
        ("Bild e dashboard dat", "Build a dashboard that"), ("In dis project wie", "In this project we"), ("Raid mij een", "Write me a"),
        ("De neks deel is", "The next part is"), ("Aai doont noo", "I don't know"),
    ])
    func englishIsKnownWithinThreeWords(dutch: String, english: String) {
        #expect(text(dutch, english) == english)
    }

    @Test(arguments: [
        ("Ik wil graag", "Ick will hark"), ("Kun je een", "Can you ain't"), ("Deze alinea legt", "Days a linear left"),
        ("Bouw een dashboard", "Bow in dashboard"), ("In dit project", "In that project"), ("Schrijf mij een", "Scrape my ain"),
        ("Merge de pull request", "Merge the pull request"), ("Dashboard", "Dashboard"), ("Oké", "Okay"),
    ])
    func dutchStaysDutch(dutch: String, english: String) {
        #expect(text(dutch, english) == dutch)
    }

    @Test func changesWithTheSentence() {
        #expect(text("Ik heb de tekst nagekeken. | De neks part is in Inglisj. | En nu gaan we weer verder.",
                     "Ick hap the text nah. | The next part is in English. | And new hanver very fair.")
            == "Ik heb de tekst nagekeken. The next part is in English. En nu gaan we weer verder.")
    }

    /// As it came from a Mac: the full stop only after the silence, and a sentence that the
    /// other one took for the rest of the one before.
    @Test func aFullStopStaysWithItsSentence() {
        #expect(text("We gaan verder met het nieuwe project | . De neks part is in Inglisj.", "Way han fair the met new project | the next part is in English.")
            == "We gaan verder met het nieuwe project. The next part is in English.")
        #expect(text("Klaar | . . En door", "") == "Klaar. En door")
    }

    @Test func aWordInBetweenDoesNotChangeIt() {
        #expect(text("Ik wil dat we dit doen. | Yes. | Dan gaan we verder met de rest.", "Ick will that way did dune. | Yes. | Dan han fair met the rest.")
            == "Ik wil dat we dit doen. Yes. Dan gaan we verder met de rest.")
    }

    @Test func surenessHelpsWhenTheWordsSayNothing() {
        #expect(text("Reveniew growf", "Revenue growth", sure: (0.35, 0.95)) == "Revenue growth")
        #expect(text("Omzetgroei Philips", "Ohms at growing Phillips", sure: (0.95, 0.3)) == "Omzetgroei Philips")
    }

    @Test func oneLanguageIsJustThat() {
        #expect(LanguageTrack.text(words("Hallo daar .", sure: nil), [], firstIsDutch: true) == "Hallo daar.")
        #expect(LanguageTrack.text([], [], firstIsDutch: true) == "")
        #expect(LanguageTrack.text([], words("Hello there", sure: nil), firstIsDutch: true) == "Hello there")
    }

    // MARK: As macOS really heard it

    /// "word/start/end/sureness", from a Mac on GitHub (macOS 26). Those have no Dutch, so
    /// German stands in for the language that didn't fit.
    private func heard(_ log: String) -> [HeardWord] {
        log.split(separator: " ").map { item in
            let part = item.split(separator: "/")
            return HeardWord(text: String(part[0]) + " ", start: Double(part[1]) ?? 0, end: Double(part[2]) ?? 0, confidence: Double(part[3]))
        }
    }

    @Test func englishAsItWasHeard() {
        let wrong = heard("Can/0.00/0.21/0.32 you/0.21/0.30/0.61 please/0.30/0.63/0.78 Rider?/0.63/0.99/0.79 Short/0.99/1.50/0.41 like/1.50/2.07/0.19 about/2.07/2.49/0.44 the/2.49/2.58/0.52 Budget./2.58/3.09/0.49")
        let right = heard("Can/0.00/0.21/0.98 you/0.21/0.33/0.98 please/0.33/0.66/0.99 write/0.66/0.93/0.99 a/0.93/0.99/0.98 short/0.99/1.29/0.98 reply/1.29/1.71/0.99 to/1.71/1.92/0.99 Anna/1.92/2.22/0.99 about/2.22/2.49/1.00 the/2.49/2.61/1.00 budget?/2.61/3.09/1.00")
        #expect(LanguageTrack.text(wrong, right, firstIsDutch: true) == "Can you please write a short reply to Anna about the budget?")
        // The other language is the one that was chosen.
        #expect(LanguageTrack.text(right, wrong, firstIsDutch: false) == "Can you please write a short reply to Anna about the budget?")
    }

    /// English makes everyday words of Dutch: "It will happen for still marketing for the".
    @Test func dutchIsNotMistakenForEverydayEnglish() {
        let english = heard("It/0.00/0.15/0.21 will/0.15/0.30/0.33 happen/0.30/0.69/0.14 for/0.69/0.90/0.59 still/0.90/1.17/0.57 marketing/1.17/1.50/0.18 for/1.50/1.68/0.29 the/1.68/1.77/0.14 Nebo/1.77/2.10/0.06 home/2.10/2.37/0.32 page/2.37/2.79/0.07 had/2.91/3.12/0.29 moved/3.12/3.24/0.24 to/3.24/3.30/0.12 court/3.30/4.11/0.05 and/4.11/4.41/0.21")
        let dutch = words("Ik wil graag een voorstel maken voor de nieuwe homepage. Het moet kort en duidelijk zijn.", sure: 0.9)
        #expect(LanguageTrack.text(dutch, english, firstIsDutch: true) == "Ik wil graag een voorstel maken voor de nieuwe homepage. Het moet kort en duidelijk zijn.")
        #expect(LanguageTrack.text(words("Ik wil graag een", sure: nil), words("It will happen for", sure: nil), firstIsDutch: true) == "Ik wil graag een")
    }

    /// Dutch, English and Dutch again in one breath, with the pauses of the recording.
    @Test func threeSentencesInTwoLanguages() {
        let english = heard("He/0.00/0.09/0.14 kept/0.09/0.30/0.44 the/0.30/0.42/0.25 text/0.42/0.72/0.49 notification/0.72/1.62/0.38 and/1.62/1.83/0.40 hoop./1.92/2.19/0.18 The/2.73/2.91/0.55 next/2.91/3.30/0.66 part/3.30/3.51/0.60 is/3.51/3.63/0.62 in/3.63/3.78/0.59 English/3.78/4.32/0.59 so/4.41/4.71/0.74 please/4.71/5.07/0.89 keep/5.07/5.34/0.88 it/5.34/5.46/0.77 that/5.46/5.64/0.74 way/5.64/6.09/0.68 and/7.77/7.80/0.18 you/7.80/7.86/0.16 can/7.86/7.92/0.13 need/7.92/8.16/0.42 lunch./8.16/8.49/0.48")
        func dutch(_ text: String, from start: Double, to end: Double, sure: Double) -> [HeardWord] {
            let words = text.split(separator: " "), step = (end - start) / Double(words.count)
            return words.enumerated().map { HeardWord(text: String($1) + " ", start: start + step * Double($0), end: start + step * Double($0 + 1), confidence: sure) }
        }
        let first = dutch("Ik heb de tekst nagekeken en hij is goed.", from: 0, to: 2.3, sure: 0.93)
            + dutch("De neks paard is in Inglisj sou plies kiep het deed wee.", from: 2.75, to: 6.1, sure: 0.35)
            + dutch("En nu gaan we weer verder in het Nederlands.", from: 6.7, to: 8.6, sure: 0.94)
        #expect(LanguageTrack.pieces(first, english, firstIsDutch: true) == [
            .init(isFirst: true, text: "Ik heb de tekst nagekeken en hij is goed."),
            .init(isFirst: false, text: "The next part is in English so please keep it that way"),
            .init(isFirst: true, text: "En nu gaan we weer verder in het Nederlands."),
        ])
    }

    @Test func aRecogniserThatNeverSaysHowSureItIs() {
        #expect(text("Ik wil dat we dit doen", "Ick will that way did dune", sure: (0, 0.3)) == "Ik wil dat we dit doen")
        #expect(text("Kan joe raid de kood", "Can you write the code", sure: (0, 0.98)) == "Can you write the code")
    }
}
