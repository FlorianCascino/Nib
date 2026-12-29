import Foundation

/// Something that can be put on the pasteboard.
nonisolated enum PasteContent: Equatable, Sendable {
    case text(String)
    case rich(plain: String, rtf: Data?, html: Data?)
    case image(Data)
    case files([URL])

    /// Plain-text version, if there is one.
    var plainText: String? {
        switch self {
        case .text(let text): text
        case .rich(let plain, _, _): plain
        case .files(let urls): urls.map(\.path).joined(separator: "\n")
        case .image: nil
        }
    }
}

/// What someone may call a thing they copied.
nonisolated enum CopiedKind: String, Codable, Sendable { case link, mail, image, file }

/// When something was copied, as people say it.
nonisolated enum CopiedMoment: String, Codable, Sendable {
    case morning, afternoon, evening, today, yesterday

    /// The time it stands for, seen from now.
    func holds(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> Bool {
        let hour = calendar.component(.hour, from: date)
        switch self {
        case .yesterday: return calendar.date(byAdding: .day, value: -1, to: now).map { calendar.isDate(date, inSameDayAs: $0) } ?? false
        case .today: return calendar.isDate(date, inSameDayAs: now)
        case .morning: return calendar.isDate(date, inSameDayAs: now) && hour < 12
        case .afternoon: return calendar.isDate(date, inSameDayAs: now) && (12..<18).contains(hour)
        case .evening: return calendar.isDate(date, inSameDayAs: now) && hour >= 18
        }
    }
}

/// Finds a link or a mail address in copied text.
nonisolated enum CopiedText {
    /// The text when it is one link and nothing else, otherwise the first link in it.
    static func link(in text: String) -> String? {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        if isLink(clean) { return clean }
        // A long page isn't a link because one is in it somewhere.
        guard clean.count <= 4000, let match = clean.firstMatch(of: /(?i)\b(?:https?:\/\/|www\.)[^\s<>"“”„]+/) else { return nil }
        var found = String(match.output)
        while let last = found.last, ".,;:!?'’*]}".contains(last) || (last == ")" && !found.contains("(")) { found.removeLast() }
        return found.count > 7 ? found : nil
    }

    /// One link and nothing else: a web address, or one that opens an app.
    static func isLink(_ text: String) -> Bool {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count <= 8000, !clean.contains(where: \.isWhitespace) else { return false }
        if clean.wholeMatch(of: /(?i)[a-z][a-z0-9+.\-]*:\/\/\S+/) != nil || clean.lowercased().hasPrefix("mailto:") { return true }
        // "example.com/page": a name with a dot, and an ending that isn't a file's.
        guard let match = clean.wholeMatch(of: /(?i)(?:[a-z0-9\-]+\.)+([a-z]{2,24})(?::\d+)?((?:[\/?#]\S*)?)/) else { return false }
        let ending = match.1.lowercased()
        return !match.2.isEmpty || clean.lowercased().hasPrefix("www.") || endings.contains(ending)
    }

    static func mail(in text: String) -> String? {
        text.firstMatch(of: /(?i)[a-z0-9._%+\-]+@(?:[a-z0-9\-]+\.)+[a-z]{2,24}/).map { String($0.output) }
    }

    /// A copied link that is shown under another name keeps its address in the HTML.
    static func link(inHTML html: String) -> String? {
        guard html.count <= 40_000, let match = html.firstMatch(of: /(?i)<a\s[^>]*href\s*=\s*["']((?:https?|mailto)[^"']+)["']/) else { return nil }
        // Several links: it was a piece of a page.
        guard html.matches(of: /(?i)<a\s/).count == 1 else { return nil }
        return String(match.1).replacingOccurrences(of: "&amp;", with: "&")
    }

    /// The part of a copied text that was asked for: all of it when it is just that.
    static func part(_ kind: CopiedKind, of text: String) -> String? {
        switch kind {
        case .link: link(in: text)
        case .mail: mail(in: text)
        case .image, .file: nil
        }
    }

    private static let endings: Set<String> = ["com", "nl", "be", "org", "net", "eu", "io", "dev", "app", "ai", "co", "me", "info", "de", "fr", "uk", "edu", "gov", "design", "cloud"]
}
