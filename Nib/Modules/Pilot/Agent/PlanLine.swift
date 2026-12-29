import Foundation

/// What a step is about: a number from the list the model was given, a name for something
/// the list doesn't have, or a place in the picture (0…1000 from the top left).
nonisolated enum AgentTarget: Equatable, Codable, Sendable {
    case element(Int)
    case named(String)
    case spot(x: Int, y: Int)
}

/// One step of a plan. A model answers with nothing else.
nonisolated enum AgentStep: Equatable, Codable, Sendable {
    case click(AgentTarget, ClickKind)
    /// A checkbox or switch the way it should be. Already so: nothing to do.
    case set(Int, Bool)
    case type(String, into: Int?)
    case press(KeyPress, times: Int)
    case scroll(SpokenDirection, over: Int?)
    case drag(from: Int, to: Int)
    case open(String)
    case menu([String])
    case wait(Int)
    /// Wants to see a picture of the window with the next look.
    case look
    /// Wants the whole text of something the list only shows the beginning of.
    case read(Int)
    /// An appointment in the calendar of this Mac, without opening an app. The moment is
    /// written as "2026-12-30 10:00".
    case event(String, start: String, minutes: Int)
    case remind(String, due: String?)
    /// Wants to know what is planned.
    case agenda(from: String, days: Int)
    case say(String)
    /// Something to remember until the task is over.
    case note(String)
    /// A question for the person; the task waits for the reply.
    case ask(String)
    /// Points something out without touching it.
    case show(Int, String)
    case answer(String)
    case done(String)
    case fail(String)

    /// Changes something on the Mac.
    var acts: Bool {
        switch self {
        case .click, .set, .type, .press, .scroll, .drag, .open, .menu: true
        default: false
        }
    }

    /// Changes something, but nothing on the screen.
    var plans: Bool {
        switch self {
        case .event, .remind: true
        default: false
        }
    }

    /// The numbers in the model's list may no longer fit after this.
    var needsNewLook: Bool {
        switch self {
        case .open, .menu, .scroll, .wait, .look, .read, .ask, .drag, .agenda: true
        case .press(let key, _): key.key == "return" || !key.modifiers.isEmpty || key.key == "escape"
        default: false
        }
    }

    var ends: Bool {
        switch self {
        case .answer, .done, .fail: true
        default: false
        }
    }
}

/// The language a model plans in: one step per line, a word and what it is about.
///
///     click 12
///     type 7 "Notulen dinsdag"
///     press cmd+s
///     done "Saved the document"
nonisolated enum PlanLine {
    /// One line. Nil when it isn't a step. Forgiving about what small models add: bullets,
    /// numbering, backticks, "#12", "[12]", and quotes that were left out.
    static func parse(_ raw: String) -> AgentStep? {
        var line = raw.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "`")))
        for bullet in ["- ", "* ", "• ", "> "] where line.hasPrefix(bullet) { line.removeFirst(bullet.count) }
        if let match = line.prefixMatch(of: /\d+[.)]\s+/) { line = String(line[match.range.upperBound...]) }
        line = line.trimmingCharacters(in: .whitespaces)
        let verb = line.prefix { $0.isLetter || $0 == "_" }.lowercased()
        guard !verb.isEmpty else { return nil }
        let rest = line.dropFirst(verb.count).trimmingCharacters(in: CharacterSet(charactersIn: " \t:"))

        switch verb {
        case "click", "tap", "select", "check", "uncheck": return target(rest).map { .click($0, .single) }
        case "set", "turn", "switch":
            guard let number = leadingNumber(rest), let word = SpokenText.words(number.rest).first else { return nil }
            if ["on", "true", "checked", "aan"].contains(word) { return .set(number.value, true) }
            if ["off", "false", "unchecked", "uit"].contains(word) { return .set(number.value, false) }
            return nil
        case "double", "doubleclick": return target(withoutWord("click", rest)).map { .click($0, .double) }
        case "right", "rightclick": return target(withoutWord("click", rest)).map { .click($0, .right) }
        case "type", "write", "fill": return typing(rest)
        case "press", "key", "keys": return keys(rest)
        case "scroll": return scroll(rest)
        case "drag":
            let numbers = Self.numbers(rest)
            return numbers.count == 2 ? .drag(from: numbers[0], to: numbers[1]) : nil
        case "open", "launch", "goto": return text(rest).map { .open($0) }
        case "menu":
            let parts = (text(rest) ?? "").split(whereSeparator: { ">›→".contains($0) }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            return parts.isEmpty ? nil : .menu(parts)
        case "wait": return .wait(min(max(numbers(rest).first ?? 1, 1), 20))
        case "look", "screenshot": return .look
        case "read": return leadingNumber(rest).map { .read($0.value) }
        case "event", "appointment":
            let parts = quoted(rest)
            guard parts.count > 1 else { return nil }
            return .event(parts[0], start: parts[1], minutes: min(max(numbers(tail(rest)).first ?? 60, 5), 1440))
        case "remind", "reminder":
            let parts = quoted(rest)
            return parts.isEmpty ? text(rest).map { .remind($0, due: nil) } : .remind(parts[0], due: parts.count > 1 ? parts[1] : nil)
        case "agenda", "calendar":
            guard let match = rest.firstMatch(of: /\d{4}-\d{2}-\d{2}/) else { return nil }
            return .agenda(from: String(match.0), days: min(max(numbers(String(rest[match.range.upperBound...])).first ?? 1, 1), 31))
        case "say": return text(rest).map { .say($0) }
        case "note", "remember": return text(rest).map { .note($0) }
        case "ask": return text(rest).map { .ask($0) }
        case "show", "point", "highlight":
            guard let number = leadingNumber(rest) else { return nil }
            return .show(number.value, text(number.rest) ?? "")
        case "answer": return text(rest).map { .answer($0) }
        case "done", "finish", "finished": return .done(text(rest) ?? "")
        case "fail", "failed", "impossible": return .fail(text(rest) ?? "")
        default: return nil
        }
    }

    // MARK: Parts

    private static func withoutWord(_ word: String, _ text: String) -> String {
        text.lowercased().hasPrefix(word) ? text.dropFirst(word.count).trimmingCharacters(in: .whitespaces) : text
    }

    private static func target(_ rest: String) -> AgentTarget? {
        if rest.hasPrefix("@") {
            let numbers = numbers(rest)
            guard numbers.count == 2, numbers.allSatisfy({ (0...1000).contains($0) }) else { return nil }
            return .spot(x: numbers[0], y: numbers[1])
        }
        if let number = leadingNumber(rest) { return .element(number.value) }
        return text(rest).map { .named($0) }
    }

    private static func leadingNumber(_ text: String) -> (value: Int, rest: String)? {
        guard let match = text.prefixMatch(of: /[#\[(]*(\d{1,4})[\])]?(?=$|[\s,:.])[\s,:.]*/), let value = Int(match.1) else { return nil }
        return (value, String(text[match.range.upperBound...]))
    }

    private static func numbers(_ text: String) -> [Int] {
        text.matches(of: /\d+/).compactMap { Int($0.0) }
    }

    /// Text between quotes, with \n and \" as in JSON; or the bare rest of the line.
    static func text(_ rest: String) -> String? {
        let bare = rest.trimmingCharacters(in: .whitespaces)
        guard !bare.isEmpty else { return nil }
        guard let quote = bare.first, "\"“”'".contains(quote) else { return unescaped(bare) }
        var body = bare.dropFirst()
        if let last = body.last, "\"“”'".contains(last), !(body.dropLast().last == "\\") || quote != "\"" { body = body.dropLast() }
        let result = unescaped(String(body))
        return result.isEmpty ? nil : result
    }

    /// Every text between quotes, in order.
    private static func quoted(_ rest: String) -> [String] {
        rest.matches(of: /[“”"]((?:[^“”"\\]|\\.)+)[“”"]/).map { unescaped(String($0.1)) }
    }

    /// What comes after the last quote.
    private static func tail(_ rest: String) -> String {
        rest.lastIndex { "\"“”".contains($0) }.map { String(rest[rest.index(after: $0)...]) } ?? ""
    }

    private static func unescaped(_ text: String) -> String {
        guard text.contains("\\") else { return text }
        var result = ""
        var isEscaped = false
        for character in text {
            if isEscaped {
                switch character {
                case "n": result.append("\n")
                case "t": result.append("\t")
                case "r": break
                default: result.append(character)
                }
                isEscaped = false
            } else if character == "\\" {
                isEscaped = true
            } else {
                result.append(character)
            }
        }
        return result
    }

    private static func typing(_ rest: String) -> AgentStep? {
        if let number = leadingNumber(rest), !number.rest.isEmpty { return text(number.rest).map { .type($0, into: number.value) } }
        // "type 3" forgot the text; it doesn't want a 3 typed.
        guard Int(rest.trimmingCharacters(in: .whitespaces)) == nil else { return nil }
        return text(rest).map { .type($0, into: nil) }
    }

    private static func scroll(_ rest: String) -> AgentStep? {
        let words = rest.lowercased().split(separator: " ").map(String.init)
        let direction = words.lazy.compactMap { SpokenDirection(rawValue: $0) }.first ?? .down
        return .scroll(direction, over: numbers(rest).first)
    }

    private static let modifiers: [String: KeyModifier] = [
        "cmd": .command, "command": .command, "⌘": .command, "meta": .command, "alt": .option, "option": .option, "opt": .option, "⌥": .option,
        "ctrl": .control, "control": .control, "⌃": .control, "shift": .shift, "⇧": .shift,
    ]
    private static let keyNames: [String: String] = [
        "enter": "return", "return": "return", "esc": "escape", "escape": "escape", "tab": "tab", "space": "space", "backspace": "delete", "delete": "delete",
        "del": "forwardDelete", "forwarddelete": "forwardDelete", "up": "up", "down": "down", "left": "left", "right": "right", "arrowup": "up",
        "arrowdown": "down", "arrowleft": "left", "arrowright": "right", "home": "home", "end": "end", "pageup": "pageUp", "pagedown": "pageDown",
        "plus": "=", "minus": "-", "comma": ",", "period": ".", "slash": "/",
    ]

    private static func keys(_ rest: String) -> AgentStep? {
        var words = (text(rest) ?? rest).lowercased().split(separator: " ").map(String.init)
        var times = 1
        if words.count > 1, let last = words.last, let count = Int(last.filter(\.isNumber)), last.contains("x") || last.allSatisfy(\.isNumber) {
            times = min(max(count, 1), 50)
            words.removeLast()
        }
        var used: Set<KeyModifier> = []
        var key: String?
        for part in words.joined(separator: "+").split(whereSeparator: { "+-".contains($0) }).map(String.init) {
            if let modifier = modifiers[part] { used.insert(modifier); continue }
            guard key == nil else { return nil }
            if let name = keyNames[part] { key = name }
            else if part.count == 1 { key = part }
            else if let match = part.wholeMatch(of: /f(\d{1,2})/), let number = Int(match.1), (1...12).contains(number) { key = part }
            else { return nil }
        }
        if key == nil, rest.hasSuffix("-") { key = "-" }
        if key == nil, rest.hasSuffix("+") { key = "=" }
        return key.map { .press(KeyPress(key: $0, modifiers: used), times: times) }
    }

    // MARK: Grammar

    /// The same language for llama.cpp, so a model can't answer anything else.
    static func grammar(maxLines: Int, allowsSpots: Bool) -> String {
        let spot = allowsSpots ? " | \"@ \" num \" \" num" : ""
        return """
        root ::= line ("\\n" line){0,\(max(maxLines - 1, 0))}
        line ::= act | end
        act ::= ("click " | "double " | "right ") target | "type " (num " ")? text | "set " num " " ("on" | "off") | "press " keys (" " [1-9] "x")? | "scroll " ("up" | "down" | "left" | "right") (" " num)? | "drag " num " " num | "open " text | "menu " text | "wait " [1-9] | "look" | "read " num | "event " text " " moment (" " num)? | "remind " text (" " (moment | day))? | "agenda " day (" " num)? | "say " text | "note " text | "ask " text | "show " num " " text
        end ::= ("answer " | "done " | "fail ") text
        target ::= num | text\(spot)
        num ::= [1-9] [0-9]{0,3} | "0"
        day ::= "\\"" date "\\""
        moment ::= "\\"" date " " [0-2] [0-9] ":" [0-5] [0-9] "\\""
        date ::= [0-9]{4} "-" [0-1] [0-9] "-" [0-3] [0-9]
        keys ::= (("cmd" | "shift" | "alt" | "ctrl") "+"){0,3} ("enter" | "esc" | "tab" | "space" | "backspace" | "delete" | "plus" | "minus" | "up" | "down" | "left" | "right" | "home" | "end" | "pageup" | "pagedown" | "f" [1-9] | [a-z0-9] | "," | "." | "/")
        text ::= "\\"" ([^"\\\\\\n] | "\\\\" ["\\\\n])+ "\\""
        """
    }
}

/// Cuts streamed text into lines as they complete.
nonisolated struct LineSplitter: Sendable {
    private var buffer = ""
    private var isThinking = false

    mutating func add(_ piece: String) -> [String] {
        buffer += piece
        var lines: [String] = []
        while let end = buffer.firstIndex(of: "\n") {
            if let line = kept(String(buffer[..<end])) { lines.append(line) }
            buffer.removeSubrange(...end)
        }
        return lines
    }

    mutating func finish() -> String? {
        defer { buffer = "" }
        return kept(buffer)
    }

    /// Reasoning some models can't leave out, code fences and empty lines aren't steps.
    private mutating func kept(_ line: String) -> String? {
        var text = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if let start = text.range(of: "<think>") {
            isThinking = true
            text = String(text[start.upperBound...])
        }
        if let end = text.range(of: "</think>") {
            isThinking = false
            text = String(text[end.upperBound...]).trimmingCharacters(in: .whitespaces)
        }
        return isThinking || text.isEmpty || text.hasPrefix("```") ? nil : text
    }
}

nonisolated extension AgentStep {
    /// How the step reads in the timeline, the history and the model's own record. `name`
    /// gives the label for a number. What is typed is only told by its length.
    func summary(name: (Int) -> String?, hidesText: Bool = true) -> String {
        func label(_ number: Int) -> String { name(number).map { "“\($0.prefix(60))”" } ?? "number \(number)" }
        func about(_ target: AgentTarget) -> String {
            switch target {
            case .element(let number): label(number)
            case .named(let text): "“\(text)”"
            case .spot: "a spot in the picture"
            }
        }
        switch self {
        case .click(let target, .single): return "Click \(about(target))"
        case .click(let target, .double): return "Double-click \(about(target))"
        case .click(let target, .right): return "Right-click \(about(target))"
        case .set(let number, let isOn): return "Turn \(isOn ? "on" : "off") \(label(number))"
        case .type(let text, let into):
            let what = hidesText ? "\(text.count) characters" : "“\(text)”"
            return into.map { "Type \(what) in \(label($0))" } ?? "Type \(what)"
        case .press(let key, let times): return "Press \(key.symbol)" + (times > 1 ? " \(times)×" : "")
        case .scroll(let direction, _): return "Scroll \(direction.rawValue)"
        case .drag(let from, let to): return "Drag \(label(from)) to \(label(to))"
        case .open(let what): return "Open \(what)"
        case .menu(let path): return "Choose \(path.joined(separator: " › "))"
        case .wait(let seconds): return "Wait \(seconds) s"
        case .look: return "Look at a picture"
        case .read(let number): return "Read \(label(number))"
        case .event(let title, let start, let minutes): return "Put “\(title.prefix(80))” in the calendar, \(start), \(minutes) min"
        case .remind(let text, let due): return "Reminder “\(text.prefix(80))”" + (due.map { ", \($0)" } ?? "")
        case .agenda(let from, let days): return "Read the calendar of \(from)" + (days > 1 ? ", \(days) days" : "")
        case .say(let text): return text
        case .note(let text): return "Remember: \(text)"
        case .ask(let text): return "Ask: \(text)"
        case .show(let number, let text): return "Point at \(label(number))" + (text.isEmpty ? "" : ": \(text)")
        case .answer(let text), .done(let text), .fail(let text): return text
        }
    }
}
