import AppKit

/// Tries what Pilot does in Word or PowerPoint, one order after the other, in a new document
/// that is closed without saving. For a report when something doesn't work there: nothing of
/// your own is in it.
@MainActor
enum OfficeCheck {
    /// Orders that have to work, in this sequence.
    static func orders(_ app: WorkApp) -> [WorkOrder] {
        switch app {
        case .word: [
            WorkOrder(.heading, "0 1", ["Voorstel klantportaal"]),
            WorkOrder(.add, "end", ["De klantenservice krijgt 900 telefoontjes per week.", "Ruim de helft gaat over bestellingen."]),
            WorkOrder(.heading, "end 1", ["Aanpak"]),
            WorkOrder(.heading, "end 1", ["Planning"]),
            WorkOrder(.add, "4", ["We werken in drie stappen: “kijken”, maken en meten."]),
            WorkOrder(.bullets, "5", ["Eerst kijken", "Dan maken"]),
            WorkOrder(.table, "7", ["Wie | Wat", "Anna | Budget", "Tom | Planning"]),
            WorkOrder(.text, "2", ["Per week bellen er 900 klanten."]),
            WorkOrder(.style, "3 heading2"),
            WorkOrder(.comment, "2", ["Waar komt dit getal vandaan?"]),
            WorkOrder(.replace, "", ["week", "maand"]),
            WorkOrder(.go, "heading", ["Aanpak"]),
            WorkOrder(.size, "18"),
            WorkOrder(.size, "up"),
            WorkOrder(.font, "", ["Georgia"]),
            WorkOrder(.colour, "selection red"),
            WorkOrder(.align, "center"),
            WorkOrder(.style, "selection quote"),
            WorkOrder(.go, "end"),
            WorkOrder(.break, "here"),
            WorkOrder(.go, "page 1"),
            WorkOrder(.go, "start"),
            WorkOrder(.add, "here", ["Op de plek van de cursor."]),
            WorkOrder(.contents, "0"),
            WorkOrder(.contents, "update"),
            WorkOrder(.count, "words"),
            WorkOrder(.track, "on"),
            WorkOrder(.track, "accept"),
            WorkOrder(.track, "off"),
            WorkOrder(.delete, "3"),
        ]
        case .powerpoint: [
            WorkOrder(.cover, "0", ["Kwartaalcijfers", "Q4 2026"]),
            WorkOrder(.slide, "end", ["De omzet groeide met 54%", "Twee nieuwe klanten in de zorg", "Kosten bleven gelijk"]),
            WorkOrder(.slide, "end", ["Vooruitblik", "Website in februari"]),
            WorkOrder(.slide, "1", ["Agenda", "Cijfers", "Vooruitblik"]),
            WorkOrder(.title, "2", ["Programma"]),
            WorkOrder(.body, "2", ["Een", "Twee"]),
            WorkOrder(.add, "2", ["Drie"]),
            WorkOrder(.notes, "2", ["Vertel eerst waarom."]),
            WorkOrder(.text, "2.1", ["Anders"]),
            WorkOrder(.replace, "", ["Website", "Site"]),
            WorkOrder(.table, "4", ["Wie | Wat", "Anna | Budget"]),
            WorkOrder(.move, "4 2"),
            WorkOrder(.move, "2 end"),
            WorkOrder(.copy, "2"),
            WorkOrder(.go, "1"),
            WorkOrder(.go, "next"),
            WorkOrder(.go, "last"),
            WorkOrder(.count, "slides"),
            WorkOrder(.hide, "this"),
            WorkOrder(.delete, "2.2"),
            WorkOrder(.delete, "2"),
        ]
        case .excel, .figma: []
        }
    }

    /// - Parameter progress: how many are done, of how many.
    /// - Returns: how it went in one line, and the report.
    static func run(_ app: WorkApp, progress: (Int, Int) -> Void) async -> (summary: String, report: String) {
        let version = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID).flatMap { Bundle(url: $0)?.infoDictionary?["CFBundleShortVersionString"] as? String } ?? "?"
        var lines = ["\(app.name) \(version), macOS \(ProcessInfo.processInfo.operatingSystemVersionString)"]
        let hands = OfficeHands(app) { _ in true }
        let page: WorkPage
        do {
            try await hands.begin(isNew: true)
            page = try await hands.read()
        } catch { return ("No new document: \(error.localizedDescription)", (lines + ["No new document: \(error.localizedDescription)"]).joined(separator: "\n")) }
        guard page.isEmpty else { return ("The document in front isn’t empty, so nothing was tried", lines.joined(separator: "\n")) }

        let all = orders(app)
        var good = 0
        for (index, order) in all.enumerated() {
            progress(index, all.count)
            // Never in a document of your own.
            guard let now = try? await hands.read(), now.name == page.name else {
                lines.append("Stopped: another document came in front")
                return ("Stopped after \(index): another document came in front", lines.joined(separator: "\n"))
            }
            let start = Date.now
            let reply = await hands.perform(order)
            let line = ([order.verb.rawValue, order.place] + order.texts).joined(separator: " ")
            lines.append("\(reply.isGood ? "ok " : "BAD") \(Date.now.timeIntervalSince(start).formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "en_US")))) \(line) → \(reply.text)")
            if reply.isGood { good += 1 }
        }
        guard let after = try? await hands.read(), after.name == page.name else {
            lines.append("Another document came in front")
            return ("\(good) of \(all.count) worked, but another document came in front", lines.joined(separator: "\n"))
        }
        lines.append(after.plainText)
        // All of it back, the way "undo" does it.
        var undone = "Taken back"
        if let trace = hands.trace {
            do { try await OfficeScript.undo(app, steps: trace.steps, to: trace.before) } catch { undone = "Not taken back: \(error.localizedDescription)" }
        }
        lines.append(undone)
        do { _ = try await OfficeScript.run(app, ["close", page.name]) } catch { lines.append("Not closed: \(error.localizedDescription)") }
        return ("\(good) of \(all.count) worked", lines.joined(separator: "\n"))
    }
}
