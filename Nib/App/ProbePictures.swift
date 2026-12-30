import AppKit
import SwiftUI

// TEMPORARY: never on main.
struct ProbeCorners: ViewModifier {
    static var variant = "old"
    func body(content: Content) -> some View {
        if Self.variant == "clip" { content.clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous)).nibGlass(cornerRadius: 16) }
        else if Self.variant == "margin" { content.clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous)).nibGlass(cornerRadius: 16).padding(30) }
        else { content.nibGlass(cornerRadius: 16) }
    }
}

private struct Backdrop: View {
    let dark: Bool
    var body: some View {
        ZStack {
            dark ? Color(white: 0.12) : Color.white
            VStack(alignment: .leading, spacing: 6) { ForEach(0..<60, id: \.self) { i in Text("Regel \(i) van een document met gewone tekst erin, om te zien wat er achter het venster ligt en waar de hoekjes zitten.").foregroundStyle(dark ? .white : .black) } }
        }
    }
}

@MainActor
enum ProbePictures {
    static func say(_ t: String) { FileHandle.standardOutput.write(Data((t + "\n").utf8)) }
    static func wait(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }
    static func shot(_ name: String, _ r: NSRect) {
        let path = "/tmp/\(name).png", p = Process(), h = NSScreen.screens[0].frame.height
        p.executableURL = URL(filePath: "/usr/sbin/screencapture")
        p.arguments = ["-x", "-R", "\(Int(r.minX)),\(Int(h - r.maxY)),\(Int(r.width)),\(Int(r.height))", path]
        try? p.run(); p.waitUntilExit()
        guard let data = try? Data(contentsOf: URL(filePath: path)) else { say("NOSHOT \(name)"); return }
        say("PICTURE \(name)"); say(data.base64EncodedString(options: [.lineLength76Characters, .endLineWithLineFeed])); say("END \(name)")
    }
    static func run(_ model: AppModel) async {
        await wait(1500)
        guard let clip = model.registry.module(withID: "clipboard") as? ClipboardModule else { return }
        // Off in the menu, and still taking what is copied.
        model.registry.setEnabled(false, for: "clipboard")
        for t in ["Offerte voor Philips", "https://www.figma.com/make", "Dat stuur ik morgen", "Een langere regel tekst die ik gekopieerd heb uit een document"] {
            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(t, forType: .string); await wait(1100)
        }
        say("HIDDEN enabled \(model.registry.isEnabled("clipboard")) items \(clip.store?.allItems().count ?? -1) shortcut \(String(describing: KeyboardShortcuts.getShortcut(for: .clipboardPicker)))")
        let screen = NSScreen.screens[0].frame
        say("SCREEN \(screen) \(NSScreen.screens[0].backingScaleFactor)")
        let back = NSWindow(contentRect: screen, styleMask: [.borderless], backing: .buffered, defer: false)
        back.isReleasedWhenClosed = false
        for dark in [false, true] {
            NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            back.contentView = NSHostingView(rootView: Backdrop(dark: dark)); back.orderFrontRegardless()
            for v in ["old", "noshadow", "clip", "mask", "margin"] {
                ProbeCorners.variant = v
                clip.stop(); clip.start(context: model.context)
                CGWarpMouseCursorPosition(CGPoint(x: 200, y: 120))
                await wait(300)
                if v == "old", !dark {
                    // The real keys: command shift V.
                    for down in [true, false] { let e = CGEvent(keyboardEventSource: nil, virtualKey: 9, keyDown: down); e?.flags = [.maskCommand, .maskShift]; e?.post(tap: .cghidEventTap) }
                    await wait(1200)
                    say("KEYS opened \(clip.picker?.isVisible ?? false)")
                }
                if clip.picker?.isVisible != true { clip.picker?.show(.all) }
                await wait(1200)
                if let w = NSApp.windows.first(where: { $0 is KeyPanel && $0.isVisible }) { shot("\(dark ? "dark" : "light")-\(v)", w.frame.insetBy(dx: v == "margin" ? 0 : -30, dy: v == "margin" ? 0 : -30)) } else { say("NOPANEL \(v)") }
                clip.picker?.hide()
                await wait(300)
            }
        }
        back.orderOut(nil)
        guard let pilot = model.registry.module(withID: "pilot") as? PilotModule else { return }
        pilot.settings.language = "nl-NL"
        pilot.store.learn("Deloitte", heard: "de lojte"); pilot.store.learn("Solaria"); pilot.store.learn("GroundUp")
        for dark in [false, true] {
            NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let w = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 620, height: 420), styleMask: [.titled], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: Form { PilotWordsSection(module: pilot, startsOpen: dark ? pilot.store.words.last?.id : nil) }.formStyle(.grouped).nibAccent())
            NSApp.activate(); w.makeKeyAndOrderFront(nil); await wait(1000)
            shot("words-\(dark ? "dark" : "light")", w.frame); w.orderOut(nil)
        }
        say("ALLDONE"); exit(0)
    }
}
