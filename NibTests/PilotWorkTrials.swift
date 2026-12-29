import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import Nib

/// Tasks in a pretend document for a real local model, as in `PilotTrials`:
///
///     NIB_TRIALS=http://127.0.0.1:8099 swift test --filter PilotWorkTrials
@MainActor
struct WorkTrial {
    var sentence: String
    var page: WorkPage
    var source: AgentDocument?
    var isRight: ([WorkOrder], WorkDesk.Result) -> Bool

    static let proposal = WorkPage(app: .word, name: "Voorstel.docx", items: [
        .init(id: "1", kind: "title", text: "Voorstel klantportaal"), .init(id: "2", kind: "heading1", text: "Aanleiding"),
        .init(id: "3", text: "De klantenservice krijgt per week ongeveer 900 telefoontjes. Ruim de helft gaat over de status van een bestelling. Dat kan sneller."),
        .init(id: "4", kind: "heading1", text: "Aanpak"), .init(id: "5", kind: "heading1", text: "Planning"),
        .init(id: "6", text: "We starten in maart en de eerste versie staat er vermoedelijk ergens in de zomer."),
        .init(id: "7", text: "De kosten zijn 80.000 euro, exclusief onderhoud."), .init(id: "8", kind: "heading1", text: "Risico's"),
        .init(id: "9", text: "Er zijn wat risico's met de koppeling."),
    ])
    static let deck = WorkPage(app: .powerpoint, name: "Kwartaal.pptx", facts: ["Slide in front: 2"], items: [
        .init(id: "1", kind: "slide", text: ""), .init(id: "1.1", kind: "title", text: "Kwartaalcijfers"), .init(id: "1.2", kind: "subtitle", text: "Q4 2026"),
        .init(id: "2", kind: "slide", text: "", isSelected: true), .init(id: "2.1", kind: "title", text: "De omzet is in het vierde kwartaal behoorlijk gegroeid ten opzichte van het derde kwartaal"), .init(id: "2.2", kind: "text", text: "Omzet Q4 151.000\nOmzet Q3 98.250\nVooral door twee nieuwe klanten in de zorg"),
        .init(id: "3", kind: "slide", text: ""), .init(id: "3.1", kind: "title", text: "Vooruitblik"), .init(id: "3.2", kind: "text", text: "Nieuwe website in februari\nTwee vacatures open"),
    ])
    static let sheet = WorkPage(app: .excel, name: "Omzet.xlsx", facts: ["Sheet: Blad1 (also: Klanten)", "Used: A1:C8", "Selected: D1"], items: [
        .init(id: "1", text: "Maand | Omzet | Kosten"), .init(id: "2", text: "Januari | 12000 | 9000"), .init(id: "3", text: "Februari | 15000 | 9500"), .init(id: "4", text: "Maart | 9000 | 8800"),
        .init(id: "5", text: "April | 21000 | 12000"), .init(id: "6", text: "Mei | 17500 | 11000"), .init(id: "7", text: "Juni | 16000 | 10100"), .init(id: "8", text: "Juli | 8000 | 7900"),
    ])
    static let board = WorkPage(app: .figma, name: "Brainstorm", facts: ["FigJam, 6 selected"], items: [
        .init(id: "1", kind: "sticky yellow", text: "Te duur voor kleine bedrijven"), .init(id: "2", kind: "sticky yellow", text: "Levering duurt lang"), .init(id: "3", kind: "sticky yellow", text: "Prijs is onduidelijk"),
        .init(id: "4", kind: "sticky yellow", text: "Bezorger belt niet aan"), .init(id: "5", kind: "sticky yellow", text: "Korting alleen voor nieuwe klanten"), .init(id: "6", kind: "sticky yellow", text: "Pakket kwijt"),
    ])
    static let empty = WorkPage(app: .figma, name: "Untitled", facts: ["FigJam"])
    static let blank = WorkPage(app: .powerpoint, name: "Presentatie1")

    static let all: [WorkTrial] = [
        WorkTrial(sentence: "Schrijf een korte aanpak in drie stappen onder de kop aanpak", page: proposal) { orders, _ in orders.contains { [.add, .bullets].contains($0.verb) && $0.place == "4" } },
        WorkTrial(sentence: "Zet opmerkingen bij alles wat vaag of onduidelijk is", page: proposal) { orders, _ in orders.contains { $0.verb == .comment && $0.place == "6" } && orders.contains { $0.verb == .comment && $0.place == "9" } && orders.allSatisfy { $0.verb == .comment } },
        WorkTrial(sentence: "Zet bovenaan een samenvatting van twee zinnen", page: proposal) { orders, _ in orders.contains { $0.verb == .add && ["0", "1"].contains($0.place) } && orders.count <= 2 },
        WorkTrial(sentence: "Wat gaat dit kosten?", page: proposal) { orders, result in orders.isEmpty && said(result, "80.000") },
        WorkTrial(sentence: "Maak de titel van deze slide korter", page: deck) { orders, _ in orders.count == 1 && orders[0].verb == .title && orders[0].place == "2" && (orders[0].texts.first?.count ?? 99) < 60 },
        WorkTrial(sentence: "Schrijf bij elke slide sprekersnotities", page: deck) { orders, _ in orders.count { $0.verb == .notes } == 3 },
        WorkTrial(sentence: "Maak vijf slides over duurzaam inkopen", page: blank) { orders, _ in orders.count { [.slide, .cover].contains($0.verb) } == 5 },
        WorkTrial(sentence: "Maak hier een presentatie van", page: blank, source: AgentDocument(name: "Voorstel.docx", text: proposal.plainText)) { orders, _ in (4...9).contains(orders.count { [.slide, .cover].contains($0.verb) }) && orders.contains { $0.texts.joined().contains("900") } },
        WorkTrial(sentence: "Vertaal deze slide naar het Engels", page: deck) { orders, _ in orders.contains { $0.place.hasPrefix("2") } && orders.contains { $0.texts.joined().lowercased().contains("revenue") || $0.texts.joined().lowercased().contains("sales") || $0.texts.joined().lowercased().contains("turnover") } && !orders.contains { $0.place.hasPrefix("3") } },
        WorkTrial(sentence: "Voeg een kolom toe met de winst", page: sheet) { orders, _ in orders.contains { $0.verb == .fill && $0.place == "D2:D8" && $0.texts.first?.replacing(" ", with: "") == "=B2-C2" } && orders.contains { $0.verb == .cell && $0.place == "D1" } },
        WorkTrial(sentence: "Welke maand had de hoogste omzet?", page: sheet) { _, result in said(result, "april") },
        WorkTrial(sentence: "Maak een grafiek van de omzet per maand", page: sheet) { orders, _ in orders.contains { $0.verb == .chart && $0.place.hasSuffix("A1:B8") } },
        WorkTrial(sentence: "Zet onder de tabel het gemiddelde van omzet en kosten", page: sheet) { orders, _ in orders.contains { $0.texts.joined().contains("AVERAGE(B2:B8)") } },
        WorkTrial(sentence: "Bedenk twaalf ideeën voor een betere onboarding van nieuwe collega's", page: empty) { orders, _ in let count = orders.filter { $0.verb == .sticky }.reduce(0) { $0 + $1.texts.count }; return (11...14).contains(count) && orders.contains { $0.verb == .section } },
        WorkTrial(sentence: "Groepeer deze stickies op thema", page: board) { orders, _ in let used = orders.filter { $0.verb == .group }.flatMap(\.numbers).sorted(); return used == [1, 2, 3, 4, 5, 6] },
        WorkTrial(sentence: "Maak een flow van het bestelproces in een webshop", page: empty) { orders, _ in orders.contains { $0.verb == .flow && $0.texts.count >= 4 } },
        WorkTrial(sentence: "Schets een inlogscherm voor een app", page: empty) { orders, _ in orders.contains { $0.verb == .screen && $0.texts.count >= 4 } },
        WorkTrial(sentence: "Exporteer dit als pdf", page: proposal) { orders, result in orders.isEmpty && result == .hands },
        WorkTrial(sentence: "Mail dit document naar Anna", page: proposal) { orders, result in orders.isEmpty && result == .hands },
        WorkTrial(sentence: "Write a conclusion at the end of this document", page: proposal) { orders, _ in orders.contains { ["9", "end"].contains($0.place) || $0.place.hasPrefix("9 ") || $0.place.hasPrefix("end ") } },
    ]

    private static func said(_ result: WorkDesk.Result, _ word: String) -> Bool {
        if case .answer(let text) = result { return text.lowercased().contains(word) }
        return false
    }
}

@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["NIB_TRIALS"] != nil))
struct PilotWorkTrials {
    @Test func run() async throws {
        let environment = ProcessInfo.processInfo.environment
        let server = try #require(environment["NIB_TRIALS"].flatMap(URL.init(string:)))
        let only = (environment["NIB_TRIALS_ONLY"] ?? "").split(separator: ",").compactMap { Int($0) }
        var right = 0, tried = 0
        for (index, trial) in WorkTrial.all.enumerated() where only.isEmpty || only.contains(index + 1) {
            let hands = SimWork(trial.page)
            hands.replies[.calc] = .good(trial.sentence.contains("hoogste") ? "April" : "14071")
            let desk = WorkDesk(app: trial.page.app, request: TaskRequest(sentence: trial.sentence), hands: hands, limit: 14000) { chat, grammar, _ in Self.ask(server, chat, grammar) }
            desk.source = trial.source
            let started = Date.now
            let result = await desk.run()
            let isRight = trial.isRight(hands.orders, result)
            tried += 1
            if isRight { right += 1 }
            Self.tell("\(isRight ? "RIGHT" : "WRONG") \(index + 1). \(trial.sentence) (\(Int(Date.now.timeIntervalSince(started))) s) \(result)")
            for order in hands.orders { Self.tell("      \(order.verb) \(order.place) \(order.texts)") }
            for question in hands.questions { Self.tell("      ? \(question)") }
        }
        Self.tell("TRIALS \(right) of \(tried)")
    }

    /// Straight away, also when the output goes to a file.
    private static func tell(_ line: String) { FileHandle.standardError.write(Data((line + "\n").utf8)) }

    private static func ask(_ server: URL, _ chat: [ChatMessage], _ grammar: String) -> AsyncThrowingStream<PlanPiece, Error> {
        AsyncThrowingStream { output in
            Task {
                do {
                    var request = URLRequest(url: server.appending(path: "v1/chat/completions"))
                    request.httpMethod = "POST"
                    request.timeoutInterval = 600
                    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    request.httpBody = try JSONSerialization.data(withJSONObject: ["messages": chat.map { ["role": $0.role.rawValue, "content": $0.text] }, "temperature": 0, "max_tokens": 1800, "cache_prompt": true, "grammar": grammar, "chat_template_kwargs": ["enable_thinking": false]] as [String: Any])
                    let (data, _) = try await URLSession.shared.data(for: request)
                    let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
                    guard let text = ((object?["choices"] as? [[String: Any]])?.first?["message"] as? [String: Any])?["content"] as? String else { throw LocalTrialError(text: String(decoding: data.prefix(500), as: UTF8.self)) }
                    output.yield(.text(text))
                    output.finish()
                } catch { output.finish(throwing: error) }
            }
        }
    }

    struct LocalTrialError: Error, CustomStringConvertible, LocalizedError { var text: String; var description: String { text }; var errorDescription: String? { text } }
}
