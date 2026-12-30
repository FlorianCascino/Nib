import AppKit

/// Everything about the text you are writing: typing, pasting, small changes around the
/// cursor, sending, and texts a model writes. None of it needs a model, except the last.
extension PilotRunner {
    static let nothingSelected = "Select the text first, then say it again"
    static let notWriting = "The keyboard isn't in a text field"

    private var board: NSPasteboard { .general }

    func say(_ dutch: String, _ english: String) -> String { isDutch ? dutch : english }

    private static func short(_ text: String) -> String {
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
        return line.count > 46 ? "\(line.prefix(45))…" : line
    }

    // MARK: Typing

    /// `isSpaced`: puts a space in front when the text before the cursor asks for one.
    func type(_ text: String, isSpaced: Bool = false) async -> Outcome {
        guard !input.isSecureInputOn else { return .failed("This is a password field, so Nib doesn't type here") }
        // Without a text field, letters would be shortcuts.
        guard ScreenReader.takesText() else {
            board.clearContents()
            board.setString(text, forType: .string)
            return .failed("No text field is active, so the text is on the clipboard")
        }
        let final = isSpaced ? await spaced(text) : text
        await input.type(final)
        remember(final)
        return .done("Typed “\(Self.short(text))”")
    }

    private func spaced(_ text: String) async -> String {
        let field = await settledField()
        let text = TextParts.goingOn(text, after: field?.before)
        return (needsSpace(after: field, for: text) ? " " : "") + text + (TextParts.needsSpace(behind: text, for: field?.after) ? " " : "")
    }

    /// Not right after a new line, also when the app doesn't show that line yet.
    private func needsSpace(after field: WritingField?, for text: String) -> Bool {
        if input.isOnNewLine, let pressed = input.pressed, Date.now.timeIntervalSince(pressed) < 3 { return false }
        return TextParts.needsSpace(after: field?.before, for: text)
    }

    /// The field that has the keyboard, once it shows what Nib did to it just now. Claude,
    /// Teams, Chrome and other apps made of a web page tell that a moment later, and a
    /// sentence counted in the old text is the wrong sentence.
    private func settledField() async -> WritingField? {
        let start = Date.now
        var wanted: String?
        if let written = input.written, start.timeIntervalSince(written.at) < 2 { wanted = String(WritingField.plain(written.text).suffix(24)) }
        let pressed = input.pressed.flatMap { start.timeIntervalSince($0) < 0.5 ? $0 : nil }
        var field = WritingField.focused()
        guard wanted != nil || pressed != nil else { return field }
        var last: (text: String, selection: Range<Int>?)?
        while Date.now.timeIntervalSince(start) < 1 {
            guard let now = field, now.isText, let text = now.text else { return field }
            let selection = now.selection
            let isThere = wanted.map { $0.isEmpty || WritingField.plain(text).contains($0) } ?? (pressed.map { Date.now.timeIntervalSince($0) > 0.15 } ?? true)
            if isThere, let last, last.text == text, last.selection == selection { return now }
            last = (text, selection)
            try? await Task.sleep(for: .milliseconds(45))
            field = WritingField.focused()
        }
        return field
    }

    private func remember(_ text: String) { lastTyped = (text, frontApp()?.processIdentifier, .now) }

    /// Dictated text with the orders that were in it, in the order they were said. An order
    /// that can't be done never costs you the words around it.
    func dictate(_ pieces: [DictationScript.Piece]) async -> Outcome {
        prepare()
        var problem: String?
        var typed: [String] = []
        for piece in pieces {
            guard !isStopped else { return .failed("Stopped") }
            switch piece {
            case .text(let text):
                if settings.tidy { onProgress?("Tidying up…", .busy) }
                guard let final = await tidied(text) else { return .failed("Stopped") }
                let outcome = await type(final, isSpaced: true)
                guard case .done = outcome else {
                    // Nothing to type in: all of it goes on the clipboard, not only this piece.
                    let all = pieces.compactMap { if case .text(let text) = $0 { text } else { nil } }.joined(separator: " ")
                    if pieces.count > 1, !input.isSecureInputOn {
                        board.clearContents()
                        board.setString(all, forType: .string)
                    }
                    return outcome
                }
                typed.append(final)
            case .commands(let commands):
                for command in commands {
                    guard !isStopped else { return .failed("Stopped") }
                    try? await Task.sleep(for: .milliseconds(120))
                    switch await perform(command, app: nil, known: nil) {
                    case .failed(let reason): problem = reason
                    case .question(let question): return .question(question)
                    case .done, .answer: break
                    }
                    try? await Task.sleep(for: .milliseconds(220)) // the app takes it in
                }
            }
        }
        if let problem { return .failed(problem) }
        return .done("Typed “\(Self.short(typed.joined(separator: " ")))”")
    }

    /// Dictated text with punctuation fixed by the local model; the text itself when that
    /// fails, nil after Esc.
    private func tidied(_ text: String) async -> String? {
        guard settings.tidy, text.count > 12 else { return text }
        let request = "Fix punctuation, capitals and obvious recognition mistakes. Remove hesitations such as uh. Change no other words."
        let answer = try? await reasoner.write(request, text: text, with: settings.thinker, guidance: style())
        if isStopped { return nil }
        guard let better = answer,
              // A model that starts answering or shortening isn't tidying.
              Double(better.count) > 0.6 * Double(text.count), Double(better.count) < 1.5 * Double(text.count) else { return text }
        return better
    }

    /// How this person writes in the app in front, from the notes they made.
    private func style() -> String? {
        guard let app = frontApp()?.localizedName else { return nil }
        let lines = notes(app)
        return lines.isEmpty ? nil : "What the person said about texts in \(app): " + lines.joined(separator: " ")
    }

    /// Puts a word right in what was just typed: the last time it stands before the cursor.
    func correct(_ heard: String, to word: String) async {
        guard let last = lastTyped, last.text.localizedCaseInsensitiveContains(heard), last.pid == frontApp()?.processIdentifier, let field = await settledField(), field.isText,
              let text = field.text, let cursor = field.selection?.lowerBound, cursor <= text.utf16.count else { return }
        let before = TextParts.text(0..<cursor, of: text)
        guard let found = before.range(of: heard, options: [.caseInsensitive, .backwards]) else { return }
        let range = found.lowerBound.utf16Offset(in: before)..<found.upperBound.utf16Offset(in: before)
        guard await field.select(range, expecting: String(before[found])) else { return }
        await input.type(word)
        try? await Task.sleep(for: .milliseconds(80))
        field.place(cursor + word.utf16.count - range.count)
    }

    // MARK: Pasting

    /// What was copied, at the cursor. A link is found as well when it is somewhere in the
    /// copied text, or when something else was copied since.
    func paste(_ order: PasteOrder, app: NSRunningApplication?) async -> Outcome {
        if let app { await context.paste.activate(app) }
        let text = board.string(forType: .string)
        let types = Set(board.types ?? [])
        switch order.kind {
        case nil:
            guard !types.isEmpty else { return .failed(say("Er staat niets op je klembord", "There is nothing on the clipboard")) }
            if order.isPlain, let text { return await put(.text(text), named: text, app: app) }
            return await pasteAsIs(text ?? say("wat je gekopieerd hebt", "what you copied"))
        case .link, .mail:
            let kind = order.kind ?? .link
            if let found = text.flatMap({ CopiedText.part(kind, of: $0) }) ?? (kind == .link ? hiddenLink() : nil) {
                // Just the link: paste it the way it was copied.
                if found == text?.trimmingCharacters(in: .whitespacesAndNewlines), !order.isPlain { return await pasteAsIs(found) }
                return await put(.text(found), named: found, app: app)
            }
        case .image:
            if !types.isDisjoint(with: [.png, .tiff]) || (types.contains(.fileURL) && text.map { $0.contains(/(?i)\.(?:png|jpe?g|gif|heic|webp|tiff?|svg)$/) } == true) { return await pasteAsIs(say("de afbeelding", "the picture")) }
        case .file:
            if types.contains(.fileURL) { return await pasteAsIs(text ?? say("het bestand", "the file")) }
        }
        return await pasteFromHistory(.pasteAbout([], order.kind), app: app)
    }

    /// An earlier item, by its place in the history or by what it is about.
    func pasteFromHistory(_ request: NibRequest, app: NSRunningApplication?) async -> Outcome {
        let reply = NibReply(isDutch: isDutch)
        context.events.post(.asked(request, reply))
        if let content = reply.content { return await put(content, named: content.plainText ?? say("de afbeelding", "the picture"), app: app) }
        if let text = reply.text { return .failed(text) }
        return .failed(say("Dat staat niet op je klembord. Zet Clipboard aan in Settings → Modules, dan vindt Nib ook wat je eerder kopieerde", "That isn't on the clipboard. Turn on Clipboard in Settings → Modules and Nib finds what you copied earlier too"))
    }

    /// ⌘V, with whatever is on the clipboard.
    private func pasteAsIs(_ name: String) async -> Outcome {
        await spaceBefore(name)
        let isInFront = needsSpaceBehind(name)
        guard await input.press(KeyPress(key: "v", modifiers: [.command])) else { return .failed("⌘V") }
        if isInFront { await input.type(" ") }
        return pasted(name, isInFront: isInFront)
    }

    func put(_ content: PasteContent, named name: String, app: NSRunningApplication?) async -> Outcome {
        await spaceBefore(name)
        let isInFront = needsSpaceBehind(name)
        guard await context.paste.paste(content, into: app ?? frontApp()) else { return .failed(say("Gekopieerd. Geef Nib toegang bij Toegankelijkheid, dan kan het ook plakken", "Copied. Allow Accessibility so Nib can paste")) }
        if isInFront { await input.type(" ") }
        return pasted(name, isInFront: isInFront)
    }

    /// Several things you copied. They aren't one copy themselves, so the clipboard goes back
    /// to what it was.
    func putTogether(_ text: String, app: NSRunningApplication?) async -> Outcome {
        let kept = context.paste.keep()
        let count = text.split(separator: "\n").count
        return await place(text, in: app ?? frontApp(), kept: kept, done: count > 1 ? say("\(count) regels geplakt", "Pasted \(count) lines") : say("Geplakt: \(Self.short(text))", "Pasted: \(Self.short(text))"))
    }

    /// "Kijk naar" + a link: with a space in between.
    private func spaceBefore(_ name: String) async {
        guard CopiedText.isLink(name) else { return }
        let field = await settledField()
        if needsSpace(after: field, for: name) { await input.type(" ") }
    }

    /// And one behind it when a word follows.
    private func needsSpaceBehind(_ name: String) -> Bool { TextParts.needsSpace(behind: name, for: WritingField.focused()?.after) }

    private func pasted(_ name: String, isInFront: Bool) -> Outcome {
        remember(isInFront ? name + " " : name)
        if board.string(forType: .string)?.contains(name) == true { input.wrote(name) }
        guard ScreenReader.takesText() else { return .done(say("Geplakt. Zie je niets? Klik eerst in het tekstvak", "Pasted. Nothing there? Click in the text field first")) }
        return .done(say("Geplakt: \(Self.short(name))", "Pasted: \(Self.short(name))"))
    }

    /// A link that was copied under another name, or without any text.
    private func hiddenLink() -> String? {
        if let html = board.string(forType: .html), let link = CopiedText.link(inHTML: html) { return link }
        guard let url = NSURL(from: board) as URL?, !url.isFileURL else { return nil }
        return url.absoluteString
    }

    /// What is on the clipboard, changed by a model and then pasted. The clipboard keeps
    /// what you copied.
    func pasteChanged(_ request: String) async -> Outcome {
        guard !input.isSecureInputOn else { return .failed("This is a password field, so Nib doesn't write here") }
        guard let text = board.string(forType: .string), !text.isEmpty else { return .failed(say("Er staat geen tekst op het klembord", "There is no text on the clipboard")) }
        let app = frontApp()
        let kept = context.paste.keep()
        onProgress?("Writing on this Mac…", .busy)
        do {
            let result = try await reasoner.write(request + say(" (verander de tekst zo; geef alleen de nieuwe tekst)", " (change the text like that; give only the new text)"), text: text, with: settings.thinker)
            guard !isStopped else { return .failed("Stopped") }
            return await place(result, in: app, kept: kept, done: say("Geplakt, aangepast zoals je vroeg", "Pasted, changed as you asked"))
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    // MARK: Writing with a model

    /// Changes the selected text, or writes something new at the cursor. What you copied can
    /// be part of it, and is still on the clipboard afterwards.
    func write(_ request: String) async -> Outcome {
        guard !input.isSecureInputOn else { return .failed("This is a password field, so Nib doesn't write here") }
        let app = frontApp()
        let kept = context.paste.keep()
        let count = board.changeCount
        func giveBack() { if board.changeCount != count { context.paste.putBack(kept, ifStill: board.changeCount) } }

        if WorkRoute.isPromptFrom(request, front: WorkApp(bundleID: app?.bundleIdentifier)) { return await promptFromDocument(request) }
        let (link, copied) = copiedPart(for: ClipboardMention(request))
        let target = WritingTarget(request)
        var selected = target.comesAfter ? nil : ScreenReader.selectedText()
        // White space around a sentence stays where it is.
        var tail = ""
        var before: String?
        switch target {
        case .new: break
        case .adding, .goingOn:
            // Over a selection it would take its place.
            if WritingField.focused()?.selectedText != nil { _ = await input.press(KeyPress(key: "right")) }
            before = await settledField()?.before(2000)
            if target == .goingOn, before?.contains(where: \.isLetter) != true {
                return .failed(say("Nib ziet geen tekst voor de cursor om mee verder te gaan", "Nib sees no text in front of the cursor to go on with"))
            }
        case .part(let part, let count):
            if selected == nil {
                guard let field = await settledField(), field.isText, !field.isPlaceholder else { return .failed(Self.nothingSelected) }
                guard let text = field.text, let cursor = field.selection?.upperBound, let range = TextParts.range(part, count: count, at: cursor, in: text) else { return .failed(Self.nothingSelected) }
                let piece = TextParts.text(range, of: text)
                guard await field.select(range, expecting: piece) else { return .failed(Self.nothingSelected) }
                selected = piece
                tail = String(piece.reversed().prefix(while: \.isWhitespace).reversed())
            }
        case .selection:
            guard link == nil, copied == nil else { break }
            if selected == nil { selected = await copiedSelection() }
            // Nothing selected in the message or prompt you are writing: all of it.
            if selected == nil { selected = await wholeField(of: app) }
            // In a document: what Nib wrote there last.
            if selected == nil { selected = await lastWritten() }
            if selected == nil {
                giveBack()
                return .failed(Self.nothingSelected)
            }
        }

        var order = PromptRequest.order(request, link: link)
        if selected != nil, let copied { order += "\nThe copied text that the request is about:\n<text>\n\(copied)\n</text>" }
        if target.comesAfter { order = WritingTarget.addingOrder(order, after: before) }
        let guidance = [target.comesAfter ? nil : PromptRequest.guidance(for: request, isForMake: app?.bundleIdentifier == WorkApp.figma.bundleID), style(), target.guidance(for: request)].compactMap(\.self)
        onProgress?("Writing on this Mac…", .busy)
        do {
            var result = PromptRequest.withoutPreamble(try await reasoner.write(order, text: selected ?? copied, with: settings.thinker, guidance: guidance.joined(separator: "\n")))
            guard !isStopped else {
                giveBack()
                return .failed("Stopped")
            }
            if let link { result = ClipboardMention.text(result, with: link) }
            if target.comesAfter {
                result = WritingTarget.onlyNew(result, after: before)
                if let field = WritingField.focused(), let text = field.text, let cursor = field.selection?.lowerBound, let range = TextParts.range(.sentence, at: cursor, in: text) {
                    let last = TextParts.text(range, of: text)
                    if WritingTarget.isNewVersion(result, of: last), await field.select(range, expecting: last) { selected = last }
                }
            }
            let done = selected == nil ? say("Geschreven", "Written") : say("Aangepast. ⌘Z haalt de oude tekst terug", "Changed. ⌘Z brings the old text back")
            return await place(target.comesAfter && selected == nil ? await spaced(result) : result + tail, in: app, kept: kept, done: done)
        } catch {
            giveBack()
            return .failed(error.localizedDescription)
        }
    }

    /// "Maak van deze stickies een prompt voor Figma Make": reads the board or the document,
    /// and leaves the prompt on the clipboard, because it belongs somewhere else.
    private func promptFromDocument(_ request: String) async -> Outcome {
        guard let app = WorkApp(bundleID: frontApp()?.bundleIdentifier) else { return .failed(say("Nib ziet geen document", "Nib sees no document")) }
        onProgress?(say("Lezen wat er staat…", "Reading what is there…"), .busy)
        do {
            let hands = try await places.hands(app, isNew: false, paste: context.paste) { _ in false }
            let page = try await hands.read()
            guard !page.isEmpty else { return .failed(say("Er staat nog niets om een prompt van te maken", "There is nothing yet to make a prompt of")) }
            guard !isStopped else { return .failed("Stopped") }
            onProgress?("Writing on this Mac…", .busy)
            let guidance = [PromptRequest.guidance(for: request, isForMake: app == .figma), style()].compactMap(\.self).joined(separator: "\n")
            let result = PromptRequest.withoutPreamble(try await reasoner.write(request, text: page.text(limit: 12_000), with: settings.thinker, guidance: guidance))
            guard !isStopped else { return .failed("Stopped") }
            context.paste.write(.text(result), plainText: true)
            return .done(say("De prompt staat op je klembord. Klik in het tekstvak waar hij heen moet en zeg “plak”", "The prompt is on the clipboard. Click in the field where it belongs and say “paste”"))
        } catch { return .failed(error.localizedDescription) }
    }

    /// Pastes a text of Nib's own making and puts the clipboard back as it was.
    private func place(_ text: String, in app: NSRunningApplication?, kept: PasteService.Kept?, done: String) async -> Outcome {
        guard ScreenReader.takesText() else {
            context.paste.write(.text(text), plainText: true)
            return .done(say("Klaar. Er staat geen tekstvak aan, dus de tekst staat op je klembord", "Done. No text field is active, so the text is on the clipboard"))
        }
        guard await context.paste.paste(.text(text), plainText: true, into: app) else { return .failed("Copied. Allow Accessibility so Nib can paste it.") }
        remember(text)
        input.wrote(text)
        try? await Task.sleep(for: .milliseconds(700)) // the app reads the clipboard when it gets to it
        context.paste.putBack(kept)
        return .done(done)
    }

    /// What was copied, as far as the request asks for it: a link by itself, or a text.
    private func copiedPart(for mention: ClipboardMention) -> (link: String?, text: String?) {
        guard mention != .none else { return (nil, nil) }
        let text = board.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let text, CopiedText.isLink(text) { return (text, nil) }
        if let link = hiddenLink() { return (link, mention == .clear ? text.map { String($0.prefix(8000)) } : nil) }
        if mention == .clear { return (nil, text.flatMap { $0.isEmpty ? nil : String($0.prefix(8000)) }) }
        return (nil, nil)
    }

    /// For apps that don't tell what is selected: copy it.
    private func copiedSelection() async -> String? {
        let before = board.changeCount
        _ = await input.press(KeyPress(key: "c", modifiers: [.command]))
        for _ in 0..<10 {
            try? await Task.sleep(for: .milliseconds(40))
            if board.changeCount != before { return board.string(forType: .string) }
        }
        return nil
    }

    /// Selects and gives what is in the field, when that is a message and not a document.
    private func wholeField(of app: NSRunningApplication?) async -> String? {
        guard !WritingKeys.isDocument(app?.bundleIdentifier), let field = await settledField(), field.isText, !field.isPlaceholder,
              let text = field.text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, text.count <= 8000 else { return nil }
        _ = await input.press(KeyPress(key: "a", modifiers: [.command]))
        try? await Task.sleep(for: .milliseconds(80))
        return text
    }

    /// Selects and gives what Nib wrote or typed last, when it still stands before the cursor.
    private func lastWritten() async -> String? {
        guard let last = lastTyped, last.text.count > 15, !CopiedText.isLink(last.text), last.pid == frontApp()?.processIdentifier, Date.now.timeIntervalSince(last.at) < 900,
              let field = await settledField(), field.isText, let text = field.text, let cursor = field.selection?.lowerBound else { return nil }
        let length = last.text.utf16.count
        guard cursor >= length, cursor <= text.utf16.count, TextParts.text((cursor - length)..<cursor, of: text) == last.text, await field.select((cursor - length)..<cursor, expecting: last.text) else { return nil }
        return last.text
    }

    /// Takes the last link before the cursor out of the text.
    private func removeLink(_ field: WritingField?) async -> Outcome {
        guard let field, field.isText, let text = field.text, let cursor = field.selection?.lowerBound, let range = TextParts.link(near: cursor, in: text) else { return .failed(Self.notWriting) }
        let link = TextParts.text(range, of: text)
        // The space in front goes along.
        let start = range.lowerBound > 0 && TextParts.text((range.lowerBound - 1)..<range.lowerBound, of: text) == " " ? range.lowerBound - 1 : range.lowerBound
        guard await delete(start..<range.upperBound, TextParts.text(start..<range.upperBound, of: text), field) else { return .failed(Self.nothingSelected) }
        if cursor >= range.upperBound { field.place(cursor - (range.upperBound - start)) }
        return .done(say("Weggehaald: \(Self.short(link))", "Taken away: \(Self.short(link))"))
    }

    // MARK: Small changes

    func edit(_ edit: TextEdit, app: NSRunningApplication?) async -> Outcome {
        guard !input.isSecureInputOn else { return .failed("This is a password field, so Nib doesn't write here") }
        if let app { await context.paste.activate(app) }
        let bundleID = (app ?? frontApp())?.bundleIdentifier
        let field = await settledField()
        switch edit {
        case .newLine, .newParagraph:
            let how = WritingKeys.newLine(in: bundleID, isParagraph: edit == .newParagraph)
            if let text = how.text { await input.type(text) }
            _ = await input.press(how.key, times: how.times)
            return .done(edit == .newLine ? say("Nieuwe regel", "New line") : say("Nieuwe alinea", "New paragraph"))
        case .go(let part, let toEnd):
            if part == .all, field?.isText == false {
                await scroll(toEnd ? .down : .up, .end, app: app)
            } else {
                _ = await input.press(WritingKeys.go(part, toEnd: toEnd))
            }
            return .done(toEnd ? say("Naar het einde", "To the end") : say("Naar het begin", "To the start"))
        case .goBeside(let words, let isAfter):
            guard let field, let text = field.text, field.isText else { return .failed(Self.notWriting) }
            guard let range = TextParts.find(words, near: field.selection?.lowerBound ?? text.utf16.count, in: text) else { return .failed(say("“\(words)” staat niet in je tekst", "“\(words)” isn't in your text")) }
            return await go(beside: range, isAfter: isAfter, field, text)
        case .goBesidePart(let part, let number, let isAfter):
            guard let field, let text = field.text, field.isText else { return .failed(Self.notWriting) }
            guard let range = TextParts.nth(number, part, in: text) else { return .failed(say("Zoveel tekst staat er niet", "There isn't that much text")) }
            return await go(beside: range, isAfter: isAfter, field, text)
        case .move(let part, let count):
            let key = part == .word ? KeyPress(key: count < 0 ? "left" : "right", modifiers: [.option]) : KeyPress(key: count < 0 ? "up" : "down")
            _ = await input.press(key, times: abs(count))
            return .done(say("Verplaatst", "Moved"))
        case .wrap(let open, let close):
            guard let selected = field?.selectedText ?? ScreenReader.selectedText() else { return .failed(Self.nothingSelected) }
            let kept = context.paste.keep()
            return await place(open + selected + close, in: app ?? frontApp(), kept: kept, done: say("Gedaan", "Done"))
        case .deleteLast:
            return await deleteLast(field)
        case .removeLink:
            return await removeLink(field)
        case .part(let way, let part, let count):
            return await change(way, part, count, field)
        case .replace(let old, let new, let isAll):
            return await replace(old, with: new, isAll: isAll, field)
        case .replacePart(let part, let new):
            return await rewrite(part, field) { piece in
                // "Vervang de laatste zin door tot morgen": it still is a sentence.
                guard part == .sentence, let first = new.first else { return new }
                let sign = piece.trimmingCharacters(in: .whitespacesAndNewlines).last.flatMap { ".!?…".contains($0) ? String($0) : nil } ?? ""
                return first.uppercased() + new.dropFirst() + (new.last?.isPunctuation == true ? "" : sign)
            }
        case .letters(let how, let part):
            return await rewrite(part, field) { TextParts.lettered($0, how) }
        }
    }

    /// The cursor in front of or after a piece of the text: selected first, because only then
    /// it is sure that it is the right piece.
    private func go(beside range: Range<Int>, isAfter: Bool, _ field: WritingField, _ text: String) async -> Outcome {
        guard await field.select(range, expecting: TextParts.text(range, of: text)) else { return .failed(say("Dit vak laat Nib de cursor niet verplaatsen", "This field doesn't let Nib move the cursor")) }
        _ = await input.press(KeyPress(key: isAfter ? "right" : "left"))
        try? await Task.sleep(for: .milliseconds(60))
        return .done(say("Verplaatst", "Moved"))
    }

    /// Other words for some words in the text, with the cursor back where it was.
    private func replace(_ old: String, with new: String, isAll: Bool, _ field: WritingField?) async -> Outcome {
        guard let field, field.isText else { return .failed(Self.notWriting) }
        guard let text = field.text, let cursor = field.selection?.lowerBound else { return .failed(say("Dit vak laat Nib niet zien wat erin staat", "This field doesn't show Nib what is in it")) }
        let places = isAll ? TextParts.findAll(old, in: text) : TextParts.find(old, near: cursor, in: text).map { [$0] } ?? []
        guard !places.isEmpty else { return .failed(say("“\(old)” staat niet in je tekst", "“\(old)” isn't in your text")) }
        var end = cursor
        // From the back, so what is in front stays where it was.
        for range in places.suffix(50).reversed() {
            guard !isStopped else { return .failed("Stopped") }
            let found = TextParts.text(range, of: text)
            let words = TextParts.replacement(of: found, said: old, with: new)
            guard await field.select(range, expecting: found) else { return .failed(say("Dit vak laat zijn tekst niet aanpassen. Selecteer “\(found)” en zeg “vervang dit door \(new)”", "This field doesn't let Nib change its text. Select “\(found)” and say “replace this with \(new)”")) }
            await input.type(words)
            try? await Task.sleep(for: .milliseconds(80))
            if range.upperBound <= cursor { end += words.utf16.count - range.count }
        }
        field.place(end)
        return .done(places.count == 1 ? say("Vervangen", "Replaced") : say("\(places.count) keer vervangen", "Replaced \(places.count) times"))
    }

    /// A piece of the text, or what is selected, made into something else by a rule.
    private func rewrite(_ part: TextPart?, _ field: WritingField?, _ change: (String) -> String) async -> Outcome {
        guard field?.isText != false else { return .failed(Self.notWriting) }
        var piece = part == nil || part == .all ? field?.selectedText ?? ScreenReader.selectedText() : nil
        if piece == nil {
            guard let field, let text = field.text, let cursor = field.selection?.upperBound else { return .failed(Self.nothingSelected) }
            guard let range = TextParts.range(part ?? .word, at: cursor, in: text) else { return .failed(say("Daar staat niets", "There is nothing there")) }
            let found = TextParts.text(range, of: text)
            guard await field.select(range, expecting: found) else { return .failed(Self.nothingSelected) }
            piece = found
        }
        guard let piece else { return .failed(Self.nothingSelected) }
        let tail = String(piece.reversed().prefix(while: \.isWhitespace).reversed())
        await input.type(change(String(piece.dropLast(tail.count))) + tail)
        return .done(say("Aangepast. ⌘Z haalt de oude tekst terug", "Changed. ⌘Z brings the old text back"))
    }

    /// Takes the selected text away, or what Nib typed or pasted last.
    private func deleteLast(_ field: WritingField?) async -> Outcome {
        let gone = Outcome.done(say("Weggehaald", "Taken away"))
        if field?.isText != false, field?.selectedText != nil || ScreenReader.selectedText() != nil {
            _ = await input.press(KeyPress(key: "delete"))
            return gone
        }
        guard let last = lastTyped, last.pid == frontApp()?.processIdentifier, Date.now.timeIntervalSince(last.at) < 900 else {
            return .failed(say("Zeg wat weg moet: “wis de laatste zin”, of selecteer het eerst", "Say what should go: “delete the last sentence”, or select it first"))
        }
        lastTyped = nil
        guard let text = field?.text, let cursor = field?.selection?.lowerBound else {
            // The app doesn't show its text: take back the last change.
            _ = await input.press(KeyPress(key: "z", modifiers: [.command]))
            return gone
        }
        let length = last.text.utf16.count
        guard cursor >= length, cursor <= text.utf16.count, TextParts.text((cursor - length)..<cursor, of: text) == last.text else {
            return .failed(say("Dat staat niet meer voor de cursor. Selecteer het en zeg “wis dat”", "That isn't in front of the cursor any more. Select it and say “delete that”"))
        }
        return await delete((cursor - length)..<cursor, last.text, field) ? gone : .failed(Self.nothingSelected)
    }

    private func change(_ way: TextEdit.Way, _ part: TextPart, _ count: Int, _ field: WritingField?) async -> Outcome {
        guard field?.isText != false else { return .failed(Self.notWriting) }
        let copy = KeyPress(key: "c", modifiers: [.command]), cut = KeyPress(key: "x", modifiers: [.command]), delete = KeyPress(key: "delete")
        let done: Outcome = switch way {
        case .delete: .done(say("Gewist. ⌘Z haalt het terug", "Deleted. ⌘Z brings it back"))
        case .select: .done(say("Geselecteerd", "Selected"))
        case .copy: .done(say("Gekopieerd", "Copied"))
        case .cut: .done(say("Geknipt", "Cut"))
        }
        /// With the piece selected.
        func act() async {
            switch way {
            case .delete: _ = await input.press(delete)
            case .cut: _ = await input.press(cut)
            case .copy:
                _ = await input.press(copy)
                try? await Task.sleep(for: .milliseconds(80))
                _ = await input.press(KeyPress(key: "right"))
            case .select: break
            }
        }

        if part == .all {
            // In a list, all of it and delete would be every mail.
            guard way != .delete && way != .cut || field?.isText == true else { return .failed(Self.notWriting) }
            _ = await input.press(KeyPress(key: "a", modifiers: [.command]))
            try? await Task.sleep(for: .milliseconds(80))
            await act()
            return done
        }
        if part == .word {
            if way == .delete { _ = await input.press(KeyPress(key: "delete", modifiers: [.option]), times: count) } else {
                _ = await input.press(KeyPress(key: "left", modifiers: [.option, .shift]), times: count)
                await act()
            }
            return done
        }
        guard let field, let text = field.text, let cursor = field.selection?.upperBound else {
            guard part == .line, count == 1 else { return .failed(say("Dit vak laat Nib niet zien wat erin staat. Selecteer het en zeg “wis dat”", "This field doesn't show Nib what is in it. Select it and say “delete that”")) }
            _ = await input.press(KeyPress(key: "right", modifiers: [.command]))
            _ = await input.press(KeyPress(key: "left", modifiers: [.command, .shift]))
            await act()
            return done
        }
        guard let range = TextParts.range(part, count: count, at: cursor, in: text) else { return .failed(say("Daar staat niets", "There is nothing there")) }
        let piece = TextParts.text(range, of: text)
        if way == .delete {
            guard await self.delete(range, piece, field) else { return .failed(Self.nothingSelected) }
            // A line that is gone leaves no empty line behind.
            if part != .sentence, range.lowerBound > 0 { _ = await input.press(delete) }
            return done
        }
        guard await field.select(range, expecting: piece) else {
            guard way == .copy else { return .failed(Self.nothingSelected) }
            context.paste.write(.text(piece), plainText: true)
            return done
        }
        await act()
        return done
    }

    /// Deletes exactly this piece. When the app won't select it, letter by letter from the
    /// cursor, and only if the piece ends there.
    private func delete(_ range: Range<Int>, _ piece: String, _ field: WritingField?) async -> Bool {
        guard let field else { return false }
        if await field.select(range, expecting: piece) { return await input.press(KeyPress(key: "delete")) }
        guard field.selection?.lowerBound == range.upperBound, piece.count <= 1500 else { return false }
        return await input.press(KeyPress(key: "delete"), times: piece.count, pause: .milliseconds(5))
    }

    // MARK: Sending

    /// Sends what you are writing. You said so yourself; a mail still waits a moment.
    func send(app: NSRunningApplication?) async -> Outcome {
        guard let target = app ?? frontApp() else { return .failed("No app") }
        if let app { await context.paste.activate(app) }
        let sent = Outcome.done(say("Verstuurd", "Sent"))
        switch WritingKeys.send(in: target.bundleIdentifier) {
        case .key(let key):
            _ = await input.press(key)
            return sent
        case .mail(let key):
            if settings.askFirst { guard await countDown(say("Versturen", "Sending")) else { return .failed("Stopped") } }
            _ = await input.press(key)
            return sent
        case .button:
            // Read now: many of these buttons only wake up when there is something to send.
            let reading = await ScreenReader.read(ScreenReader.Target(target))
            let elements = reading.snapshot.elements
            let field = elements.first { $0.isFocused }?.frame
            func distance(_ element: ScreenElement) -> Double { field.map { hypot(element.frame.midX - $0.midX, element.frame.midY - $0.midY) } ?? 0 }
            let buttons = elements.filter { $0.kind == .button && $0.isEnabled && WritingKeys.isSendButton($0.label) }
            guard let button = buttons.min(by: { distance($0) < distance($1) }), let ref = reading.ref(button.id) else {
                return .failed(say("Nib ziet hier geen knop om te versturen. Zeg “druk op enter” als dat hier verstuurt", "Nib sees no send button here. Say “press enter” if that sends it"))
            }
            // To an AI there is nothing to regret; to a person there may be.
            if settings.askFirst, !WritingKeys.isAssistant(reading.snapshot.address) {
                overlay.show(ring: button.frame)
                guard await countDown(say("Versturen", "Sending")) else { return .failed("Stopped") }
            }
            overlay.show(ring: button.frame, briefly: true)
            guard await ScreenReader.press(ref) else { return .failed("“\(button.label)” didn't take the press") }
            return sent
        }
    }

    // MARK: Links

    /// The address of the page you have open: copied, or pasted where you are writing.
    func pageLink(_ use: LinkUse, browser: String?, app: NSRunningApplication?) async -> Outcome {
        let front = app ?? frontApp()
        let running = NSWorkspace.shared.runningApplications
        var candidates: [NSRunningApplication] = []
        if let browser { candidates = running.filter { $0.localizedName == browser } } else {
            if let front, WritingKeys.isBrowser(front.bundleIdentifier) { candidates.append(front) }
            candidates += ScreenReader.visibleApps().compactMap { seen in running.first { $0.processIdentifier == seen.pid && WritingKeys.isBrowser($0.bundleIdentifier) } }
        }
        guard let address = candidates.lazy.compactMap(WritingField.page).first else {
            return .failed(say("Er staat geen pagina open waar Nib het adres van kan lezen", "There is no page open whose address Nib can read"))
        }
        guard use == .paste else {
            // Not as Nib's own write: it is something you copied, so it belongs in the history.
            board.clearContents()
            board.setString(address, forType: .string)
            return .done(say("Gekopieerd: \(Self.short(address))", "Copied: \(Self.short(address))"))
        }
        return await put(.text(address), named: address, app: front)
    }

    /// Opens the link or the file that was copied.
    func openCopied() async -> Outcome {
        if let files = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], let file = files.first {
            return NSWorkspace.shared.open(file) ? .done(say("Geopend: \(file.lastPathComponent)", "Opened \(file.lastPathComponent)")) : .failed(file.lastPathComponent)
        }
        guard let link = board.string(forType: .string).flatMap({ CopiedText.link(in: $0) }) ?? hiddenLink(), let url = URL(string: link.contains("://") || link.hasPrefix("mailto:") ? link : "https://" + link) else {
            return .failed(say("Er staat geen link op je klembord", "There is no link on the clipboard"))
        }
        // A web page is only looked at. Another kind of link can make an app do something.
        guard ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") else {
            return askFirst(say("“\(Self.short(link))” openen?", "Open “\(Self.short(link))”?")) { NSWorkspace.shared.open(url) ? .done("OK") : .failed(link) }
        }
        return NSWorkspace.shared.open(url) ? .done(say("Geopend: \(Self.short(link))", "Opened \(Self.short(link))")) : .failed(link)
    }
}
