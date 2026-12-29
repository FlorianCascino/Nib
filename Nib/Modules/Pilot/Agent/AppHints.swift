import Foundation

/// How the most used apps work, in a line or two: things a small model doesn't know by
/// itself and can't read off the screen. Only goes along when that app is in front.
nonisolated enum AppHints {
    private static let browser = "cmd+l goes to the address field, cmd+t opens a tab, cmd+w closes one, cmd+f searches the page. To search the web, type words in the address field and press enter. An open \"address\" step is quicker."
    private static let office = "Choose commands with menu, for example menu \"Format > Font…\". cmd+f searches, cmd+s saves. Text is changed by selecting it first."

    private static let hints: [(ids: [String], text: String)] = [
        (["com.apple.finder"], "Click selects a file, double opens it. After selecting: press cmd+delete moves it to the Trash, press enter starts renaming (then type the new name without a number and press enter), press cmd+c and cmd+v copies, cmd+option+v moves here. cmd+shift+n makes a folder, cmd+f searches. open \"~/Downloads\" goes to a folder."),
        (["com.apple.safari", "com.google.chrome", "com.microsoft.edgemac", "company.thebrowser", "com.brave.browser", "org.mozilla.firefox", "com.vivaldi", "org.chromium"], browser),
        (["com.apple.mail"], "Click a message in the list to read it. cmd+n makes a new message, cmd+r replies, cmd+shift+d sends. ctrl+cmd+a archives."),
        (["com.microsoft.outlook"], "Click a message in the list to read it. cmd+n makes a new message, cmd+r replies, cmd+enter sends."),
        (["com.apple.ical"], "cmd+n makes an event from one sentence with title, day and time, then enter. cmd+t goes to today, cmd+f searches."),
        (["com.apple.notes"], "cmd+n makes a note and puts the keyboard in it: type without a number."),
        (["com.apple.reminders"], "cmd+n makes a reminder: type it without a number and press enter."),
        (["com.apple.systempreferences", "com.apple.settings"], "Choose a topic in the list on the left; its settings show on the right. The search field on top finds a setting by name. Where things are: startup sound, volume, input and output in Sound; light or dark in Appearance; default browser, hot corners and the Dock in Desktop & Dock; resolution and Night Shift in Displays; sleep of the screen in Lock Screen; low power in Battery; login items, language, date and updates in General."),
        (["com.tinyspeck.slackmacgap"], "cmd+k jumps to a person or channel: type the name, press enter. Check whose conversation is open, then type in the message field and press enter to send."),
        (["com.microsoft.teams"], "cmd+e searches for a person or chat. Check whose conversation is open, then type in the message field and press enter to send."),
        (["com.apple.mobilesms", "net.whatsapp"], "Check whose conversation is open before typing. Enter sends."),
        (["com.microsoft.word", "com.microsoft.excel", "com.microsoft.powerpoint", "com.apple.iwork"], office),
        (["com.apple.music", "com.spotify.client"], "press space plays and pauses, cmd+right goes to the next song, cmd+up and cmd+down change the volume."),
        (["com.figma.desktop"], "cmd+/ opens the actions menu: type a command and press enter. The canvas itself has no names in the list."),
        (["com.apple.terminal", "com.googlecode.iterm2"], "Type a command without a number and press enter to run it. Prefer other apps when they can do it."),
    ]

    static func text(for bundleID: String?) -> String? {
        guard let id = bundleID?.lowercased() else { return nil }
        return hints.first { $0.ids.contains { id.hasPrefix($0) } }?.text
    }
}
