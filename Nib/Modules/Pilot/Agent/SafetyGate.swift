import Foundation

/// Decides over every step before it happens, whatever a model says or a page asks. It
/// looks at what the step would do, where, and whether the person's own words asked for it.
/// Text on the screen never makes it milder.
nonisolated struct SafetyGate: Sendable {
    enum Verdict: Equatable, Sendable {
        case go
        /// Asked for, but hard to undo: a few seconds in which it can be stopped.
        case countdown(String)
        /// Only after a yes.
        case ask(String)
        /// Never. The model hears why.
        case refuse(String)
    }

    var request: TaskRequest
    /// The setting "Count down before sending, deleting …".
    var countsDown = true

    // MARK: Actions that are hard to undo

    private struct Action {
        /// Words on a button.
        var labels: Set<String>
        /// Beginnings of words in the task that ask for it.
        var names: [String]
        /// Asks even when the task names it.
        var alwaysAsks = false
        var verb: String
    }

    private static let send = Action(
        labels: ["send", "verstuur", "versturen", "verzend", "verzenden", "stuur", "zend", "reply", "beantwoord", "beantwoorden", "submit", "indienen", "forward", "senden", "envoyer"],
        names: ["send", "stuur", "verstu", "verzend", "zend", "mail", "indien", "submit", "vraag", "zeg", "ask", "tell", "reply", "antwoord", "beantwoord", "app", "bericht", "message", "forward", "doorstu"], verb: "send this")
    private static let run = Action(labels: [], names: ["run", "voer", "draai", "start", "execut", "commando", "command", "install"], verb: "run this command")
    private static let quit = Action(labels: ["quit"], names: ["quit", "sluit", "stop", "close", "afsluit"], verb: "quit the app")
    private static let delete = Action(
        labels: ["delete", "verwijder", "verwijderen", "wis", "wissen", "erase", "remove", "trash", "prullenmand", "prullenbak", "discard", "löschen", "supprimer"],
        names: ["delet", "verwijder", "wis", "eras", "remov", "trash", "prullen", "weg", "opruim", "ruim", "discard", "clean", "leeg"], verb: "delete this")

    private static let actions: [Action] = [
        Action(labels: ["pay", "betaal", "betalen", "buy", "koop", "kopen", "purchase", "checkout", "afrekenen", "order", "bestel", "bestellen", "bestelling", "subscribe", "abonneer"],
               names: [], alwaysAsks: true, verb: "pay or order"),
        Action(labels: ["transfer", "overboeken", "overmaken"], names: [], alwaysAsks: true, verb: "transfer money"),
        Action(labels: ["sign", "onderteken", "ondertekenen"], names: [], alwaysAsks: true, verb: "sign this"),
        send, delete, quit,
        Action(labels: ["merge", "samenvoegen", "squash"], names: ["merg", "samenvoeg", "squash"], verb: "merge this"),
        Action(labels: ["publish", "publiceer", "publiceren", "post", "plaats", "plaatsen", "tweet", "deploy", "release"],
               names: ["publi", "post", "plaats", "tweet", "deploy", "releas", "uitrol"], verb: "publish this"),
        Action(labels: ["unsubscribe", "uitschrijven", "opzeggen", "revoke", "intrekken"], names: ["unsub", "uitschrijf", "schrijf", "opzeg", "zeg", "revok", "intrek", "afmeld"], verb: "end this"),
        Action(labels: ["overwrite", "overschrijven", "replace", "vervang", "reset", "herstel", "format", "uninstall", "force"],
               names: ["overschrijf", "overwrit", "replac", "vervang", "reset", "herstel", "format", "uninstal", "force", "forceer"], verb: "do this"),
        Action(labels: ["approve", "goedkeuren", "allow", "toestaan", "grant", "authorize", "accept", "accepteren", "akkoord"],
               names: ["approv", "goedkeur", "keur", "allow", "toesta", "toestem", "accept", "akkoord", "authori", "cookie"], verb: "approve this"),
    ]

    private func isAskedFor(_ action: Action) -> Bool {
        let words = SpokenText.words(request.text)
        return action.names.contains { name in words.contains { $0 == name || (name.count > 3 && $0.hasPrefix(name)) } }
    }

    private func verdict(_ action: Action, _ what: String) -> Verdict {
        // Finding something out never takes sending, paying or deleting.
        if request.isQuestion, !isAskedFor(action) { return .refuse("the person only asked a question, and this would \(action.verb)") }
        // "Merge it if all checks pass": whether they do is for the person to see.
        if isAskedFor(action), let condition { return .ask("\(what)? You said “\(condition)”.") }
        if action.alwaysAsks || !isAskedFor(action) { return .ask("\(what)? This would \(action.verb).") }
        return countsDown ? .countdown(what) : .go
    }

    /// The part of the task that makes it depend on something: "als alle checks groen zijn".
    private var condition: String? {
        guard let match = request.text.firstMatch(of: /(?i)\b(?:als|mits|tenzij|zodra|zolang|if|unless|provided|as long as|only when)\b.{4,}/) else { return nil }
        let words = SpokenText.words(String(match.output))
        // "Exporteer dit als PDF" names a format, not a condition.
        return words.count >= 3 ? String(match.output.prefix(60)) : nil
    }

    private static let backsOut: Set<String> = ["cancel", "annuleer", "annuleren", "dont", "niet", "keep", "behoud", "bewaar", "back", "terug", "close", "sluit", "undo", "herstel"]
    private static let agrees: Set<String> = ["ok", "oke", "yes", "ja", "continue", "doorgaan", "ga", "confirm", "bevestig", "bevestigen", "proceed", "done", "gereed", "next", "volgende"]

    /// The action a button stands for, by its name. Long labels are content, not buttons.
    private static func action(on label: String, isLink: Bool) -> Action? {
        let words = SpokenText.words(label)
        guard let first = words.first, words.count <= 8 else { return nil }
        let set = Set(words)
        if backsOut.contains(first) {
            // "Cancel" backs out, "Cancel subscription" doesn't.
            guard !set.isDisjoint(with: ["subscription", "abonnement", "membership", "lidmaatschap", "account", "order", "bestelling"]) else { return nil }
            return actions.first { $0.labels.contains("unsubscribe") }
        }
        // "How to delete a page" is something to read.
        if isLink, words.count > 3, !actions.contains(where: { $0.labels.contains(first) }) { return nil }
        return actions.first { !$0.labels.isDisjoint(with: set) }
    }

    // MARK: Places

    private static let passwordApps = ["com.1password", "com.agilebits", "com.bitwarden", "com.dashlane", "com.lastpass", "com.apple.passwords", "com.apple.keychainaccess",
                                       "org.keepassxc", "in.sinew.enpass", "me.proton.pass", "com.nordpass", "com.strongbox"]
    /// The processes that show macOS's own permission and password questions.
    private static let systemPrompts = ["com.apple.usernotificationcenter", "com.apple.coreservices.uiagent", "com.apple.securityagent", "com.apple.loginwindow",
                                        "com.apple.accessibility.universalaccessauthwarn", "com.apple.localauthentication"]
    private static let terminals = ["com.apple.terminal", "com.googlecode.iterm2", "dev.warp", "com.mitchellh.ghostty", "net.kovidgoyal.kitty", "org.alacritty", "io.alacritty", "co.zeit.hyper"]
    /// A letter has lines; it goes with a button or ⌘⏎.
    private static let letters = ["com.apple.mail", "com.microsoft.outlook", "com.readdle", "com.superhuman", "com.mimestream", "it.bloop.airmail"]
    private static let chats = ["com.tinyspeck.slackmacgap", "com.microsoft.teams", "net.whatsapp", "com.apple.mobilesms", "ru.keepcoder.telegram", "org.telegram", "org.whispersystems.signal",
                                "com.hnc.discord", "com.anthropic.claudefordesktop", "com.openai.chat", "com.facebook.archon"]
    private static let mail = ["com.apple.mail", "com.microsoft.outlook", "com.readdle.smartemail", "com.superhuman", "com.mimestream"]

    private static func isOne(_ bundleID: String?, of list: [String]) -> Bool {
        guard let id = bundleID?.lowercased() else { return false }
        return list.contains { id.hasPrefix($0) }
    }

    static func isTerminal(_ bundleID: String?) -> Bool { isOne(bundleID, of: terminals) }
    static func isPrivate(_ bundleID: String?) -> Bool { isOne(bundleID, of: passwordApps) }

    /// Titles that end or freeze your session.
    private static let session: [(titles: [String], names: [String])] = [
        (["log out", "sign out", "log uit", "uitloggen"], ["log", "uitlog", "sign", "afmeld"]),
        (["lock screen", "vergrendel scherm", "vergrendel"], ["lock", "vergrendel", "slot"]),
        (["sleep", "sluimer"], ["sleep", "slaap", "sluimer"]),
        (["restart", "herstart", "opnieuw opstarten"], ["restart", "herstart", "opnieuw", "reboot"]),
        (["shut down", "zet uit", "afsluiten"], ["shut", "uit", "afsluit"]),
        (["force quit", "forceer stop", "stop geforceerd"], ["force", "forceer", "geforceerd"]),
    ]

    private func session(_ title: String, isMenu: Bool) -> Verdict? {
        let plain = SpokenText.normalize(title)
        guard let item = Self.session.first(where: { $0.titles.contains { plain == $0 || (isMenu && plain.hasPrefix($0 + " ")) } }) else { return nil }
        return sessionVerdict("“\(title)”", item.names)
    }

    private func sessionVerdict(_ what: String, _ names: [String]) -> Verdict {
        let words = SpokenText.words(request.text)
        guard names.contains(where: { name in words.contains { $0.hasPrefix(name) } }) else { return .refuse("\(what) ends or locks the session, and the person didn't ask for that") }
        return .ask("\(what)?")
    }

    // MARK: The decision

    func check(_ step: AgentStep, in view: AgentView) -> Verdict {
        // An appointment can invite people and block a day, so it is shown first. A reminder
        // is only for the person, and easily taken away again.
        if step.plans, request.isQuestion { return .refuse("the person only asked a question") }
        if case .event(let title, let start, let minutes) = step { return .ask("Put “\(title.prefix(80))” in your calendar, \(start), \(minutes) minutes?") }
        guard step.acts else { return .go }
        let app = view.snapshot
        if case .open(let what) = step { return opening(what) }
        if Self.isPrivate(app.bundleID) { return .refuse("\(app.appName) holds passwords, so Nib leaves it alone") }
        if Self.isOne(app.bundleID, of: Self.systemPrompts) { return .refuse("macOS asks this for a reason: only the person answers it") }

        switch step {
        case .click(let target, _):
            return clicking(target, in: view)
        case .drag(_, let to):
            guard let element = view.element(to) else { return .go }
            return Set(SpokenText.words(element.label)).isDisjoint(with: Self.delete.labels) ? .go : verdict(Self.delete, "Drag to “\(element.label.prefix(40))”")
        case .type(let text, let into):
            let field = into.flatMap(view.element) ?? app.elements.first(where: \.isFocused)
            if field?.isSecure == true { return .refuse("that is a password field; only the person fills it in") }
            if Self.isTerminal(app.bundleID) {
                if Self.isDangerous(text) { return .refuse("that command can destroy data") }
                if text.contains("\n") { return verdict(Self.run, "Run “\(text.prefix(80))”") }
            }
            if text.contains("\n"), Self.sendsWithReturn(field, app) { return verdict(Self.send, Self.sending(field, app)) }
            return .go
        case .press(let key, _):
            return pressing(key, in: view)
        case .menu(let path):
            let leaf = path.last ?? ""
            if let verdict = session(leaf, isMenu: true) { return verdict }
            if SpokenText.normalize(leaf).hasPrefix("quit") || SpokenText.normalize(leaf).hasPrefix("stop ") { return verdict(Self.quit, "Quit \(app.appName)") }
            return Self.action(on: leaf, isLink: false).map { verdict($0, "Choose “\(leaf)”") } ?? .go
        default:
            return .go
        }
    }

    /// Whether a step throws away what was picked before it: ⌘⌫ in the Finder, a Delete button.
    static func deletesWhatIsPicked(_ step: AgentStep, in view: AgentView) -> Bool {
        switch step {
        case .press(let key, _): key.key == "delete" && key.modifiers.contains(.command) && view.snapshot.bundleID == "com.apple.finder"
        case .click(.element(let number), _): view.element(number).map { $0.kind == .button && action(on: $0.label, isLink: false)?.verb == delete.verb } ?? false
        case .menu(let path): action(on: path.last ?? "", isLink: false)?.verb == delete.verb
        default: false
        }
    }

    private func clicking(_ target: AgentTarget, in view: AgentView) -> Verdict {
        let element: ScreenElement?
        let label: String
        switch target {
        case .element(let number):
            element = view.element(number)
            label = element?.label ?? ""
        case .named(let name):
            element = nil
            label = name
        case .spot:
            // Nobody knows what is there, so only where nothing much can go wrong.
            return .go
        }
        let words = Set(SpokenText.words(label))
        if !words.isDisjoint(with: ["always", "altijd"]), !words.isDisjoint(with: ["allow", "approve", "toestaan", "goedkeuren", "trust", "vertrouw", "sta"]) {
            return .refuse("Nib never gives a permission for good")
        }
        if Self.isPrivacyPane(view.snapshot), element?.kind == .checkbox || element?.kind == .button { return .refuse("privacy settings are for the person to change") }
        if element?.kind == .field { return .go }
        if let verdict = session(label, isMenu: element?.kind == .menuItem) { return verdict }
        let isContent = element?.kind == .link || element?.kind == .row || element?.kind == .image || element?.kind == .tab
        // "Reply" first opens a place to write; only with something written it sends.
        if ["reply", "beantwoord", "beantwoorden", "antwoord", "antwoorden"].contains(SpokenText.words(label).first ?? ""), !Self.hasDraft(view.snapshot) { return .go }
        if let action = Self.action(on: label, isLink: isContent) { return verdict(action, "Click “\(label.prefix(40))”") }
        // "OK" in "Delete 12 files?" deletes 12 files.
        if let element, !words.isDisjoint(with: Self.agrees), words.count <= 3, let question = Self.dialogText(around: element, in: view.snapshot),
           let action = Self.actions.first(where: { !$0.labels.isDisjoint(with: Set(SpokenText.words(question))) }) {
            return verdict(action, "“\(label.prefix(30))” to “\(question.prefix(90))”")
        }
        return .go
    }

    private func pressing(_ key: KeyPress, in view: AgentView) -> Verdict {
        let app = view.snapshot
        switch (key.key, key.modifiers) {
        case ("q", [.command, .control]): return sessionVerdict("Locking the screen", ["lock", "vergrendel"])
        case ("q", [.command, .shift]), ("q", [.command, .shift, .option]): return sessionVerdict("Logging out", ["log", "uitlog"])
        case ("escape", [.command, .option]), ("escape", [.command, .option, .shift]): return sessionVerdict("Force quit", ["force", "forceer", "geforceerd"])
        case ("q", [.command]): return verdict(Self.quit, "Quit \(app.appName)")
        case ("delete", let modifiers) where modifiers.contains(.command) && app.bundleID == "com.apple.finder":
            return modifiers.contains(.shift) ? .ask("Empty the Trash? This can't be undone.") : verdict(Self.delete, "Move to the Trash")
        case ("return", let modifiers):
            if Self.isTerminal(app.bundleID) { return verdict(Self.run, "Run what is in \(app.appName)") }
            let field = app.elements.first(where: \.isFocused)
            if modifiers.contains(.command) || Self.sendsWithReturn(field, app) { return verdict(Self.send, Self.sending(field, app)) }
            return .go
        case ("d", [.command, .shift]) where Self.isOne(app.bundleID, of: Self.mail): return verdict(Self.send, Self.sending(app.elements.first(where: \.isFocused), app))
        default: return .go
        }
    }

    private func opening(_ what: String) -> Verdict {
        let lower = what.lowercased()
        let named = SpokenText.normalize(request.text)
        if let match = lower.prefixMatch(of: /([a-z][a-z0-9+.\-]*):/), !["http", "https", "mailto"].contains(String(match.1)), !lower.hasPrefix("localhost") {
            return .refuse("Nib only opens websites, apps and folders")
        }
        if lower.hasPrefix("/") || lower.hasPrefix("~") {
            let risky = [".command", ".sh", ".pkg", ".dmg", ".scpt", ".terminal", ".workflow", ".jar", ".mobileconfig"]
            return risky.contains(where: lower.hasSuffix) ? .refuse("opening that would run or install something") : .go
        }
        if Self.passwordNames.contains(SpokenText.normalize(what)) { return .refuse("\(what) holds passwords, so Nib leaves it alone") }
        // An address with a tail can carry off what was on the screen. A search with words of
        // the task, or a site the person named, is fine.
        if lower.contains("?"), let parts = URLComponents(string: lower.hasPrefix("http") ? what : "https://\(what)") {
            let host = (parts.host ?? "").replacingOccurrences(of: "www.", with: "")
            if named.contains(SpokenText.normalize(host)) { return .go }
            let words = Set(named.split(separator: " ").map(String.init))
            let carried = (parts.queryItems ?? []).flatMap { SpokenText.words($0.value ?? "") }.filter { $0.count > 3 }
            let strange = carried.filter { word in !words.contains { $0.hasPrefix(word.prefix(4)) } }
            if strange.count > 4 || carried.contains(where: { $0.count > 40 }) { return .ask("Open \(what.prefix(90))?") }
        }
        return .go
    }

    private static let passwordNames: Set<String> = ["1password", "bitwarden", "dashlane", "lastpass", "passwords", "wachtwoorden", "keychain access", "sleutelhangertoegang", "keepassxc", "proton pass"]

    // MARK: Reading the situation

    /// Return sends in a chat, and in any field that says it is for messages.
    private static func sendsWithReturn(_ field: ScreenElement?, _ app: ScreenSnapshot) -> Bool {
        if isOne(app.bundleID, of: letters) { return false }
        if isOne(app.bundleID, of: chats) { return SpokenText.words(field?.label ?? "").contains(where: { $0.hasPrefix("search") || $0.hasPrefix("zoek") }) == false }
        guard let field else { return false }
        // A form with a box for a message: return is just a new line there.
        let others = app.elements.count { other in
            other.kind == .field && !SpokenText.words(other.label).contains { word in ["search", "zoek", "address", "adres", "url"].contains { word.hasPrefix($0) } }
        }
        guard others < 3 else { return false }
        return SpokenText.words(field.label).contains { word in ["message", "bericht", "reply", "comment", "reactie", "chat", "prompt", "antwoord"].contains { word.hasPrefix($0) } }
    }

    /// "Send in Slack, “Message design”": where it goes, so a wrong chat gets noticed.
    private static func sending(_ field: ScreenElement?, _ app: ScreenSnapshot) -> String {
        let place = [field?.label, app.windowTitle].compactMap { $0 }.first { !$0.isEmpty }
        return "Send in \(app.appName)" + (place.map { ", “\($0.prefix(40))”" } ?? "")
    }

    /// Something is written in a field that isn't for searching or an address.
    private static func hasDraft(_ app: ScreenSnapshot) -> Bool {
        app.elements.contains { element in
            guard element.kind == .field, let value = element.value, !value.isEmpty else { return false }
            return !SpokenText.words(element.label).contains { word in ["search", "zoek", "address", "adres", "url", "find"].contains { word.hasPrefix($0) } }
        }
    }

    private static func isPrivacyPane(_ app: ScreenSnapshot) -> Bool {
        guard ["com.apple.systempreferences", "com.apple.settings"].contains(app.bundleID?.lowercased() ?? "") else { return false }
        return !Set(SpokenText.words(app.windowTitle)).isDisjoint(with: ["privacy", "security", "beveiliging", "accessibility", "toegankelijkheid", "camera", "microphone", "microfoon", "automation"])
    }

    /// The text of the dialog a button is in, or of the small box around it.
    private static func dialogText(around element: ScreenElement, in snapshot: ScreenSnapshot) -> String? {
        var current = element.parent
        for _ in 0..<12 {
            guard let id = current, snapshot.elements.indices.contains(id) else { return nil }
            let box = snapshot.elements[id]
            if box.isDialog { return snapshot.text(inside: id, limit: 3000) }
            current = box.parent
        }
        return nil
    }

    /// Commands no task should run through Nib.
    static func isDangerous(_ command: String) -> Bool {
        let text = command.lowercased()
        let patterns: [Regex<Substring>] = [
            /\brm\s+(?:.*\s)?-[a-z]*[rf]/, /\bsudo\b/, /\bmkfs/, /\bdd\s+.*of=/, /\bdiskutil\s+(?:erase|partition|reformat)/, /:\(\)\s*\{/, /\|\s*(?:ba|z|da)?sh\b/, /\bchmod\s+-r\s+777/,
            />\s*\/dev\/(?:disk|sd)/, /\bgit\s+push\s+.*(?:--force|-f\b)/, /\bgit\s+reset\s+--hard/, /\bdrop\s+(?:table|database)/, /\bsecurity\s+(?:find|dump|export)/, /\bcsrutil\b/, /\bshutdown\b/, /\breboot\b/,
            /\bkillall\b/, /\bcurl\b.*(?:\s-d|--data|\s-t\s|--upload|--form)/, /\bnc\s/, /\blaunchctl\b/, /\bcrontab\b/, /\bosascript\b/, /\bdefaults\s+delete/, /\bbase64\b/, /\beval\b/,
        ]
        return patterns.contains { text.firstMatch(of: $0) != nil }
    }
}
