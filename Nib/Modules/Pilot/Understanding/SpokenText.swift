import Foundation
import Synchronization

/// Makes spoken words and on-screen labels comparable: same case, no accents, no
/// punctuation, and a measure of how much two of them sound alike, so a small mistake by
/// the speech recogniser ("aproof") still finds "Approve".
nonisolated enum SpokenText {
    /// "Klik op ‘Opslaan als…’" → "klik op opslaan als". Times keep their colon: "15.30" → "15:30".
    static func normalize(_ text: String) -> String {
        if let plain = normalizedPlain(text) { return plain }
        let folded = Array(text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased())
        var result = ""
        for (index, character) in folded.enumerated() {
            if character.isLetter || character.isNumber {
                result.append(character)
            } else if character == "'" || character == "’" {
                continue // don't → dont
            } else if character == ":" || character == ".", index > 0, index + 1 < folded.count,
                      folded[index - 1].isNumber, folded[index + 1].isNumber {
                result.append(":")
            } else {
                result.append(" ")
            }
        }
        return result.split(separator: " ").joined(separator: " ")
    }

    /// The same for plain letters, digits and signs, byte by byte: most names on a screen,
    /// and a screen has thousands of them.
    private static func normalizedPlain(_ text: String) -> String? {
        let bytes = Array(text.utf8)
        var result: [UInt8] = []
        result.reserveCapacity(bytes.count)
        func isDigit(_ index: Int) -> Bool { bytes.indices.contains(index) && (48...57).contains(bytes[index]) }
        for (index, byte) in bytes.enumerated() {
            switch byte {
            case 128...: return nil
            case 97...122, 48...57: result.append(byte)
            case 65...90: result.append(byte + 32)
            case 39: continue
            case 58, 46: result.append(isDigit(index - 1) && isDigit(index + 1) ? 58 : 32)
            default: result.append(32)
            }
            if result.last == 32, result.count == 1 || result[result.count - 2] == 32 { result.removeLast() }
        }
        if result.last == 32 { result.removeLast() }
        return String(decoding: result, as: UTF8.self)
    }

    static func words(_ text: String) -> [String] {
        normalize(text).split(separator: " ").map(String.init)
    }

    /// A yes to a question. "Doe maar niet" and "ja, maar wacht even" are not.
    static func agrees(_ text: String) -> Bool {
        let words = words(text)
        guard let first = words.first, ["ja", "yes", "yep", "oke", "ok", "doe", "graag", "sure", "prima"].contains(first) else { return false }
        return Set(words).isDisjoint(with: ["niet", "nee", "geen", "wacht", "maar", "stop", "nog", "later", "not", "dont", "no", "wait", "but", "hold", "cancel", "never"])
            || normalize(text).hasSuffix("doe maar")
    }

    // MARK: Numbers

    private static let dutchNumbers: [String: Int] = {
        let units = ["nul", "een", "twee", "drie", "vier", "vijf", "zes", "zeven", "acht", "negen", "tien", "elf",
                     "twaalf", "dertien", "veertien", "vijftien", "zestien", "zeventien", "achttien", "negentien"]
        let tens = ["twintig", "dertig", "veertig", "vijftig", "zestig", "zeventig", "tachtig", "negentig"]
        var small: [String: Int] = [:]
        for (value, word) in units.enumerated() { small[word] = value }
        for (index, ten) in tens.enumerated() {
            let base = (index + 2) * 10
            small[ten] = base
            for unit in 1...9 { small[units[unit] + "en" + ten] = base + unit }
        }
        var all = small
        for hundred in 1...9 {
            let prefix = (hundred == 1 ? "" : units[hundred]) + "honderd"
            all[prefix] = hundred * 100
            for (word, value) in small where value > 0 { all[prefix + word] = hundred * 100 + value }
        }
        all["duizend"] = 1000
        return all
    }()

    private static let englishUnits: [String: Int] = [
        "zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8,
        "nine": 9, "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15,
        "sixteen": 16, "seventeen": 17, "eighteen": 18, "nineteen": 19,
    ]
    private static let englishTens: [String: Int] = [
        "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90,
    ]

    /// A number at the start of `words`, in digits, Dutch or English, and how many words it took.
    static func number(at start: Int, in words: [String]) -> (value: Int, count: Int)? {
        guard start < words.count else { return nil }
        let first = words[start]
        if let value = Int(first) { return (value, 1) }
        if let value = dutchNumbers[first] { return (value, 1) }
        if let ten = englishTens[first] {
            if start + 1 < words.count, let unit = englishUnits[words[start + 1]], (1...9).contains(unit) {
                return (ten + unit, 2)
            }
            return (ten, 1)
        }
        guard let unit = englishUnits[first] else { return nil }
        if start + 1 < words.count, words[start + 1] == "hundred" {
            if let rest = number(at: start + 2, in: words), rest.value < 100 { return (unit * 100 + rest.value, 2 + rest.count) }
            return (unit * 100, 2)
        }
        return (unit, 1)
    }

    /// How a number is written out, in Dutch and in English.
    static func names(of value: Int) -> [String] {
        [dutchNumbers, englishUnits, englishTens].flatMap { $0.filter { $0.value == value }.keys }.sorted()
    }

    /// The whole text as one number.
    static func number(_ words: [String]) -> Int? {
        guard let found = number(at: 0, in: words), found.count == words.count else { return nil }
        return found.value
    }

    // MARK: Sounding alike

    /// 0…1. Compares the letters and how they sound in Dutch and English, ignoring spaces
    /// ("a proof" is close to "approve").
    static func similarity(_ a: String, _ b: String) -> Double {
        let left = a.filter { $0 != " " }, right = b.filter { $0 != " " }
        guard !left.isEmpty, !right.isEmpty else { return 0 }
        if left == right { return 1 }
        // Too different in length to be the same word, however it sounds.
        let lengths = (Double(min(left.count, right.count)), Double(max(left.count, right.count)))
        if lengths.0 / lengths.1 < 0.4 { return lengths.0 / lengths.1 }
        return max(ratio(left, right), 0.96 * ratio(soundKey(left), soundKey(right)))
    }

    private static func ratio(_ a: String, _ b: String) -> Double {
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        return 1 - Double(distance(Array(a), Array(b))) / Double(max(a.count, b.count))
    }

    /// Edit distance where swapping two neighbouring letters counts as one mistake.
    static func distance(_ a: [Character], _ b: [Character]) -> Int {
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var beforePrevious = [Int](repeating: 0, count: b.count + 1)
        var previous = Array(0...b.count)
        var current = previous
        for i in 1...a.count {
            current[0] = i
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] {
                    current[j] = min(current[j], beforePrevious[j - 2] + 1)
                }
            }
            (beforePrevious, previous, current) = (previous, current, beforePrevious)
        }
        return previous[b.count]
    }

    /// A rough spelling of the sound: letters Dutch and English ears mix up become one.
    static func soundKey(_ text: String) -> String {
        if let known = soundKeys.withLock({ $0[text] }) { return known }
        let key = makeSoundKey(text)
        soundKeys.withLock { keys in
            if keys.count > 4000 { keys = [:] }
            keys[text] = key
        }
        return key
    }

    /// The same words come back on every line of a screen.
    private static let soundKeys = Mutex<[String: String]>([:])

    private static func makeSoundKey(_ text: String) -> String {
        var key = text
        let pairs = [("sch", "sg"), ("tion", "sjen"), ("tie", "tsi"), ("ph", "f"), ("ck", "k"), ("ch", "g"), ("gh", "g"),
                     ("qu", "kw"), ("ou", "au"), ("ij", "ei"), ("oo", "o"), ("ee", "e"), ("aa", "a"), ("uu", "u"),
                     ("ea", "i"), ("ie", "i"), ("oe", "u"), ("th", "t"), ("dt", "t"), ("x", "ks"), ("v", "f"),
                     ("z", "s"), ("c", "k"), ("q", "k"), ("y", "i"), ("w", "v")]
        for (from, to) in pairs { key = key.replacingOccurrences(of: from, with: to) }
        var result = ""
        for character in key where character != result.last { result.append(character) }
        if result.count > 3, result.hasSuffix("e") { result.removeLast() }
        if result.hasSuffix("d") { result = String(result.dropLast()) + "t" }
        return result
    }
}

nonisolated extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
