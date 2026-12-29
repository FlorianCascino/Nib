import Foundation

/// The words in the parts of a PowerPoint or Excel file, which are XML in a zip.
nonisolated enum OfficeText {
    static func slides(_ xml: String) -> String {
        let lines = xml.replacingOccurrences(of: "</a:p>", with: "\n").replacingOccurrences(of: "</p:sld>", with: "\n\n")
        return plain(lines)
    }

    /// Rows of a sheet, cells between tabs.
    static func sheet(_ xml: String, shared: String, maximumRows: Int = 400) -> String {
        let strings = shared.matches(of: /<si\b[^>]*>(.*?)<\/si>/.dotMatchesNewlines()).map { plain(String($0.1)) }
        var rows: [String] = []
        for row in xml.matches(of: /<row\b[^>]*>(.*?)<\/row>/.dotMatchesNewlines()).prefix(maximumRows) {
            var cells: [String] = []
            for cell in String(row.1).matches(of: /<c\b([^>]*?)(?:\/>|>(.*?)<\/c>)/.dotMatchesNewlines()) {
                // An empty cell keeps its place.
                if let name = String(cell.1).firstMatch(of: /r="([A-Z]+)\d+"/) { while cells.count < column(String(name.1)), cells.count < 60 { cells.append("") } }
                let inner = cell.2.map(String.init) ?? ""
                let value = inner.firstMatch(of: /<v>(.*?)<\/v>/).map { String($0.1) }
                if String(cell.1).contains("t=\"s\""), let index = value.flatMap(Int.init), strings.indices.contains(index) { cells.append(strings[index]) }
                else { cells.append(plain(value ?? inner)) }
            }
            while cells.last?.isEmpty == true { cells.removeLast() }
            if !cells.isEmpty { rows.append(cells.joined(separator: "\t")) }
        }
        return rows.joined(separator: "\n")
    }

    /// "A" → 0, "AB" → 27.
    private static func column(_ name: String) -> Int { name.unicodeScalars.reduce(0) { $0 * 26 + Int($1.value) - 64 } - 1 }

    /// Without tags, and with the signs that XML writes differently.
    static func plain(_ xml: String) -> String {
        var text = xml.replacing(/<[^>]+>/, with: "")
        for (code, sign) in [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&apos;", "'"), ("&#39;", "'"), ("&nbsp;", " "), ("&amp;", "&")] { text = text.replacingOccurrences(of: code, with: sign) }
        return text.split(separator: "\n", omittingEmptySubsequences: true).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: "\n")
    }
}
