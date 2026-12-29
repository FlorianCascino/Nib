import Foundation

/// How apps differ in what a new line and "send" are.
nonisolated enum WritingKeys {
    private static let documents: Set<String> = [
        "com.apple.TextEdit", "com.apple.Notes", "com.apple.mail", "com.microsoft.Outlook", "md.obsidian", "com.apple.dt.Xcode", "com.microsoft.VSCode", "com.microsoft.onenote.mac",
    ]
    /// One Return makes a paragraph here.
    private static let paragraphs: Set<String> = ["com.microsoft.Word", "com.apple.iWork.Pages", "com.microsoft.Powerpoint", "com.apple.iWork.Keynote", "notion.id", "com.figma.Desktop"]
    static let terminals: Set<String> = ["com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "com.mitchellh.ghostty", "net.kovidgoyal.kitty", "com.github.wez.wezterm"]
    private static let chats: Set<String> = [
        "com.anthropic.claudefordesktop", "com.openai.chat", "com.openai.codex", "com.tinyspeck.slackmacgap", "com.microsoft.teams2", "com.microsoft.teams", "com.apple.MobileSMS", "net.whatsapp.WhatsApp", "org.whispersystems.signal-desktop", "ru.keepcoder.Telegram", "com.hnc.Discord",
    ]

    /// What makes a new line without sending anything. In a chat, Return alone would send.
    /// In a terminal a backslash comes first, or the line would run.
    static func newLine(in bundleID: String?, isParagraph: Bool) -> (text: String?, key: KeyPress, times: Int) {
        let id = bundleID ?? ""
        if terminals.contains(id) { return ("\\", KeyPress(key: "return"), 1) }
        if id == "com.microsoft.Excel" { return (nil, KeyPress(key: "return", modifiers: [.option]), isParagraph ? 2 : 1) }
        if paragraphs.contains(id) { return (nil, KeyPress(key: "return"), 1) }
        if documents.contains(id) { return (nil, KeyPress(key: "return"), isParagraph ? 2 : 1) }
        return (nil, KeyPress(key: "return", modifiers: [.shift]), isParagraph ? 2 : 1)
    }

    enum Send: Equatable, Sendable {
        /// The app's own key, at once.
        case key(KeyPress)
        /// The same, for something that can't be called back: a moment to stop it.
        case mail(KeyPress)
        /// Look for the button first.
        case button
    }

    static func send(in bundleID: String?) -> Send {
        switch bundleID ?? "" {
        case "com.apple.mail": .mail(KeyPress(key: "d", modifiers: [.command, .shift]))
        case "com.microsoft.Outlook": .mail(KeyPress(key: "return", modifiers: [.command]))
        case let id where chats.contains(id) || terminals.contains(id): .key(KeyPress(key: "return"))
        default: .button
        }
    }

    /// Names of the button that sends what you are writing.
    static func isSendButton(_ label: String) -> Bool {
        let name = SpokenText.normalize(label)
        return ["send", "verstuur", "versturen", "verzenden", "verzend", "send message", "send prompt", "send now", "submit", "submit prompt", "bericht verzenden", "bericht versturen", "bericht sturen", "prompt verzenden", "prompt versturen", "verstuur bericht", "verstuur prompt", "send a message"].contains(name)
    }

    /// A page of an AI you write prompts to.
    static func isAssistant(_ address: String?) -> Bool {
        guard let host = address.flatMap({ URL(string: $0)?.host()?.lowercased() }) else { return false }
        return ["claude.ai", "chatgpt.com", "chat.openai.com", "gemini.google.com", "copilot.microsoft.com", "m365.cloud.microsoft", "www.perplexity.ai", "perplexity.ai", "chat.mistral.ai", "grok.com", "aistudio.google.com"].contains(host)
    }

    static func isDocument(_ bundleID: String?) -> Bool { documents.subtracting(["com.apple.mail", "com.microsoft.Outlook"]).union(paragraphs).contains(bundleID ?? "") }

    static func isBrowser(_ bundleID: String?) -> Bool {
        guard let id = bundleID else { return false }
        return ["com.apple.Safari", "com.google.Chrome", "com.microsoft.edgemac", "com.brave.Browser", "company.thebrowser", "org.chromium", "com.vivaldi", "org.mozilla.firefox", "com.operasoftware", "ai.perplexity.comet", "com.openai.atlas"].contains { id.hasPrefix($0) }
    }

    /// Going somewhere in the text.
    static func go(_ part: TextPart, toEnd: Bool) -> KeyPress {
        switch part {
        case .line, .word, .sentence: KeyPress(key: toEnd ? "right" : "left", modifiers: [.command])
        case .paragraph: KeyPress(key: toEnd ? "down" : "up", modifiers: [.option])
        case .all: KeyPress(key: toEnd ? "down" : "up", modifiers: [.command])
        }
    }
}
