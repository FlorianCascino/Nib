import Foundation

/// What a control on screen is, as far as a spoken command cares.
nonisolated enum ElementKind: String, Codable, Sendable {
    case button, checkbox, radio, link, tab, field, menuItem, image, row
    /// Text you can't press; used to find what is beside it.
    case text
    /// A box around other things: a dialog, a toolbar, a web page.
    case group

    var isActionable: Bool {
        switch self {
        case .text, .group: false
        default: true
        }
    }
}

/// The thing a command is about: "het tweede vinkje bij Rapport in Chrome".
nonisolated struct SpokenTarget: Equatable, Codable, Sendable {
    /// The name on the control, normalised. Empty for "het vinkje".
    var phrase = ""
    var kind: ElementKind?
    /// A text beside it: "bij Rapport".
    var near: String?
    /// 1 for the first, -1 for the last.
    var ordinal: Int?
    /// The app to look in, when one was named.
    var app: String?
    /// For checkboxes and switches: only press when it isn't already like this.
    var desired: Bool?

    var spokenDescription: String {
        var parts: [String] = []
        if !phrase.isEmpty { parts.append("“\(phrase)”") } else { parts.append(kind.map(Self.name) ?? "that") }
        if let near { parts.append("beside “\(near)”") }
        if let app { parts.append("in \(app)") }
        return parts.joined(separator: " ")
    }

    private static func name(_ kind: ElementKind) -> String {
        switch kind {
        case .checkbox: "checkbox"
        case .menuItem: "menu item"
        default: kind.rawValue
        }
    }
}

nonisolated enum ClickKind: String, Codable, Sendable { case single, double, right }

nonisolated enum SpokenDirection: String, Codable, Sendable { case up, down, left, right }

nonisolated enum PointerMove: Equatable, Codable, Sendable {
    /// Points on screen.
    case by(SpokenDirection, Int)
    case to(SpokenTarget)
    case center
}

nonisolated enum ScrollAmount: String, Codable, Sendable { case little, page, end }

/// "Allow it when it asks to merge": pressing approve for you, later, for one subject only.
nonisolated struct StandingOrder: Equatable, Codable, Sendable {
    /// What the question must be about, e.g. "merge". Empty is refused.
    var topic: String
    var app: String?
    /// False: once. True: every time until it expires.
    var everyTime = false
}

nonisolated enum LinkUse: String, Codable, Sendable { case copy, paste }

/// One thing Nib can do for a spoken sentence.
nonisolated indirect enum PilotCommand: Equatable, Codable, Sendable {
    case click(SpokenTarget, ClickKind)
    case clickHere(ClickKind)
    case approve(topic: String?, app: String?)
    case deny(app: String?)
    case press(KeyPress, times: Int)
    case type(String)
    /// Hands-free: from here on what you say is text, until "klaar met dicteren". With a
    /// text, that is typed first.
    case dictate(String)
    case pointer(PointerMove)
    case scroll(SpokenDirection, ScrollAmount)
    case open(String)
    case menu(String)
    /// Change the selected text, or write something at the cursor, with the local model.
    case write(String)
    /// For another section of Nib: the focus timer, the clipboard, Murmur.
    case nib(NibRequest)
    /// The volume, a window, the dark mode.
    case mac(MacAction)
    /// An appointment or a reminder.
    case agenda(AgendaRequest)
    /// A file on this Mac.
    case file(FileRequest)
    /// What is on the clipboard, changed as asked and then pasted.
    case pasteChanged(String)
    /// What was copied, at the cursor.
    case paste(PasteOrder)
    /// A small change to the text you are writing.
    case edit(TextEdit)
    /// Sends the message or the prompt you are writing.
    case send
    /// Something in the document of Word, PowerPoint, Excel or Figma.
    case work(WorkApp, [WorkOrder])
    /// The address of the page in the browser.
    case pageLink(LinkUse, app: String?)
    /// The copied link or file.
    case openCopied
    /// A command of the Shortcuts app.
    case shortcut(String)
    case showNumbers
    /// Numbers that stay, and are worked out again when the screen changes.
    case keepNumbers
    case showGrid
    case pick(Int)
    case hide
    case schedule(SpokenMoment, [PilotCommand])
    case standingOrder(StandingOrder)
    /// Again and again, on certain days.
    case repeating(SpokenRepeat, hour: Int, minute: Int, [PilotCommand])
    case whenever(Happening, everyTime: Bool, [PilotCommand])
    /// Something the rules don't cover, in the person's words: a model works it out.
    case task(String)
    case yes
    case no
    case stopListening

    /// Needs a text field with the keyboard in it.
    var writes: Bool {
        switch self {
        case .type, .write, .paste, .pasteChanged, .edit, .send: true
        case .nib(let request):
            switch request {
            case .paste, .pasteAbout, .pasteSeveral: true
            default: false
            }
        default: false
        }
    }
}

/// `SpokenTime` in a form that can be saved.
nonisolated struct SpokenMoment: Equatable, Codable, Sendable {
    var seconds: Int?
    var hour = 0
    var minute = 0
    var isExact = true
    var dayOffset = 0

    init(_ time: SpokenTime) {
        switch time {
        case .after(let seconds): self.seconds = seconds
        case .clock(let hour, let minute, let isExact, let dayOffset):
            self.hour = hour
            self.minute = minute
            self.isExact = isExact
            self.dayOffset = dayOffset
        }
    }

    var time: SpokenTime {
        if let seconds { return .after(seconds: seconds) }
        return .clock(hour: hour, minute: minute, isExact: isExact, dayOffset: dayOffset)
    }
}
