import SwiftUI

// MARK: - History

struct PilotHistoryPage: View {
    let module: PilotModule
    @State private var opened: UUID?
    @State private var isSure = false

    var body: some View {
        let days = Self.days(module.store.entries)
        if days.isEmpty {
            PilotHint("What you ask and what Nib does with it shows here for 30 days. What you dictate or have typed isn't kept.")
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(days, id: \.day) { day in
                        HStack(alignment: .firstTextBaseline) {
                            PilotHeading(Self.title(day.day))
                            Spacer()
                            if day.day == days.first?.day {
                                Button(isSure ? "Really clear everything?" : "Clear") {
                                    if isSure { module.store.clearEntries() }
                                    isSure.toggle()
                                }
                                .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(isSure ? StatusTone.attention.color : .white.opacity(0.5))
                            }
                        }
                        .padding(.top, day.day == days.first?.day ? 0 : Spacing.s)
                        ForEach(day.entries) { entry in
                            HStack(alignment: .firstTextBaseline, spacing: 0) {
                                Text(entry.date.formatted(date: .omitted, time: .shortened)).font(.system(size: 12)).monospacedDigit().foregroundStyle(.white.opacity(0.5))
                                    .frame(width: 52, alignment: .leading)
                                if opened == entry.id {
                                    PilotEntryView(module: module, entry: entry, isLast: false)
                                } else {
                                    line(entry)
                                }
                            }
                            .contentShape(Rectangle())
                            .onTapGesture { opened = opened == entry.id ? nil : entry.id }
                        }
                    }
                }
            }
            .scrollIndicators(.never)
        }
    }

    private func line(_ entry: PilotEntry) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            if !entry.spoken.isEmpty { Text(entry.spoken).foregroundStyle(.white.opacity(0.9)) }
            Text(entry.result).foregroundStyle(entry.tone >= .attention ? StatusTone.attention.color : .white.opacity(0.55))
        }
        .font(.system(size: 12))
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    static func days(_ entries: [PilotEntry]) -> [(day: Date, entries: [PilotEntry])] {
        let calendar = Calendar.current
        return Dictionary(grouping: entries) { calendar.startOfDay(for: $0.date) }.sorted { $0.key > $1.key }.map { ($0.key, $0.value.sorted { $0.date > $1.date }) }
    }

    private static func title(_ day: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return "Today" }
        if calendar.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }
}

/// One thing you asked, what came of it, the route Nib took, and what you can do with it.
struct PilotEntryView: View {
    let module: PilotModule
    let entry: PilotEntry
    /// On the Now page, with the time at the right.
    let isLast: Bool
    @State private var showsSteps = false
    @State private var isKeeping = false
    @State private var name = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
                Text(entry.spoken.isEmpty ? entry.result : entry.spoken).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white.opacity(0.95)).lineLimit(isLast ? 2 : 4)
                Spacer(minLength: 0)
                if isLast { Text(entry.date.formatted(date: .omitted, time: .shortened)).font(.system(size: 12)).monospacedDigit().foregroundStyle(.white.opacity(0.5)) }
            }
            if !entry.spoken.isEmpty {
                Text(entry.result).font(.system(size: 12)).foregroundStyle(entry.tone >= .attention ? StatusTone.attention.color : .white.opacity(0.65))
                    .lineLimit(12).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            HStack(spacing: 14) {
                route
                Spacer(minLength: 0)
                if canRepeat { action("Again", "arrow.clockwise") { module.runAgain(entry) } }
                more
            }
            .frame(height: 20)
            .padding(.top, 3)
            if isKeeping { nameField }
            if showsSteps { details }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var canRepeat: Bool { !entry.spoken.isEmpty && !entry.spoken.hasSuffix("…") }

    @ViewBuilder private var route: some View {
        if let steps = entry.steps, !steps.isEmpty {
            Button { showsSteps.toggle() } label: {
                HStack(spacing: 9) {
                    PilotRouteLine(steps: steps)
                    Text(summary(steps.count)).font(.system(size: 12)).foregroundStyle(.white.opacity(0.5))
                    Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold)).foregroundStyle(.white.opacity(0.5)).rotationEffect(.degrees(showsSteps ? 90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(showsSteps ? "Hide the steps" : "Show the steps")
        }
    }

    private func summary(_ count: Int) -> String {
        let steps = count == 1 ? "1 step" : "\(count) steps"
        guard let duration = entry.duration, duration >= 1 else { return steps }
        return "\(steps) in \(Int(duration.rounded())) s"
    }

    private func action(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 10, weight: .semibold))
                Text(title).font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(.white.opacity(0.7))
            .contentShape(Rectangle().inset(by: -5))
        }
        .buttonStyle(.plain)
    }

    private var more: some View {
        Menu {
            Button("Copy the answer") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(entry.result, forType: .string)
            }
            if entry.recorded != nil { Button("Keep as routine…") { isKeeping = true } }
            Divider()
            Button("Remove from history") { module.store.remove(entry: entry.id) }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.7)).frame(height: 14).contentShape(Rectangle().inset(by: -6))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("More")
    }

    private var nameField: some View {
        PilotLineField("Name. What differs each time goes in braces: report for {Philips}", text: $name) {
            module.keep(entry, as: name.trimmingCharacters(in: .whitespaces))
            isKeeping = false
            name = ""
        }
        .padding(.top, 6)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 0) {
            let steps = Array((entry.steps ?? []).suffix(12))
            ForEach(steps) { PilotStop(step: $0, isLast: $0.id == steps.last?.id, showsTime: true) }
            if let pace = entry.pace, entry.duration ?? 0 >= 1 {
                PilotHint([entry.engine.map { "With \($0)" }, pace.summary, pace.speed.map { "the model \($0)" }].compactMap(\.self).joined(separator: "; ")).padding(.top, 6)
            }
        }
        .padding(.top, 9)
    }
}

// MARK: - Routines and notes

struct PilotRoutinesPage: View {
    let module: PilotModule
    @State private var name = ""
    @State private var note = ""

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.xl) {
            column("Routines") {
                if module.canKeepLast {
                    PilotLineField("Keep the last task as…", text: $name) {
                        module.keepLast(as: name)
                        name = ""
                    }
                }
                if module.store.routines.isEmpty {
                    PilotHint(module.settings.speaksDutch ? "Klaar met een taak die je vaker doet? Zeg “bewaar dit als weekrapport”. Daarna is “doe weekrapport” genoeg."
                        : "Done with a task you do more often? Say “keep this as weekly report”. After that, “do weekly report” is enough.")
                }
                ForEach(module.store.routines) { routine in
                    PilotRow(title: routine.title, detail: "\(routine.steps.count) steps" + (routine.lastRun.map { ", last on \($0.formatted(date: .abbreviated, time: .omitted))" } ?? ""), isStacked: true) {
                        PilotIcon(systemImage: "play.fill", help: "Run it") { module.ask(for: routine) }.disabled(module.live.isRunning)
                        PilotIcon(systemImage: "xmark", help: "Remove this routine") { module.store.remove(routine: routine.id) }
                    }
                }
            }
            column("To remember") {
                PilotLineField("Something Nib should know", text: $note) {
                    if case .remember(let text, let app)? = PilotPhrase("remember " + note) { module.store.remember(text, app: app) } else { module.store.remember(note, app: nil) }
                    note = ""
                }
                if module.store.notes.isEmpty {
                    PilotHint(module.settings.speaksDutch ? "Zeg “onthoud dat mijn weekrapport in Numbers staat”, of voor één app: “onthoud voor Slack: schrijf kort”."
                        : "Say “remember that my weekly report is in Numbers”, or for one app: “remember for Slack: keep it short”.")
                }
                ForEach(module.store.notes) { note in
                    PilotRow(title: note.text, detail: note.app.map { "In \($0)" }, isStacked: true) {
                        PilotIcon(systemImage: "xmark", help: "Forget this") { module.store.remove(note: note.id) }
                    }
                }
            }
        }
    }

    private func column(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            PilotHeading(title)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) { content() }.frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.never)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

// MARK: - What you can say

struct PilotPhrasesPage: View {
    let module: PilotModule

    var body: some View {
        ScrollView {
            Grid(alignment: .topLeading, horizontalSpacing: Spacing.m, verticalSpacing: 11) {
                ForEach(PilotGuide.groups(dutch: module.settings.speaksDutch), id: \.title) { group in
                    GridRow {
                        Text(group.title).foregroundStyle(.white.opacity(0.55)).frame(width: 150, alignment: .leading)
                        Text(group.phrases.map { "“\($0)”" }.joined(separator: "   ")).foregroundStyle(.white.opacity(0.9)).lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .font(.system(size: 12))
        }
        .scrollIndicators(.never)
    }
}

// MARK: - Parts

struct PilotHeading: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.9)) }
}

struct PilotHint: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.system(size: 12)).foregroundStyle(.white.opacity(0.5)).fixedSize(horizontal: false, vertical: true) }
}

/// One line about something that waits or is kept, with what you can do at the right.
struct PilotRow<Buttons: View>: View {
    var symbol: String?
    let title: String
    let detail: String?
    /// The detail below the title, for narrow columns.
    var isStacked = false
    @ViewBuilder let buttons: () -> Buttons

    var body: some View {
        HStack(alignment: isStacked ? .top : .firstTextBaseline, spacing: Spacing.s) {
            if let symbol { Image(systemName: symbol).font(.system(size: 11, weight: .medium)).foregroundStyle(NibColor.lilac).frame(width: 14, alignment: .leading) }
            if isStacked {
                VStack(alignment: .leading, spacing: 1) {
                    label.lineLimit(3)
                    if let detail { Text(detail).foregroundStyle(.white.opacity(0.5)).lineLimit(1) }
                }
                Spacer(minLength: 0)
            } else {
                label.lineLimit(1)
                Spacer(minLength: Spacing.s)
                if let detail { Text(detail).foregroundStyle(.white.opacity(0.5)).lineLimit(1).fixedSize() }
            }
            HStack(spacing: 10) { buttons() }.fixedSize()
        }
        .font(.system(size: 12))
    }

    private var label: some View { Text(title).foregroundStyle(.white.opacity(0.9)) }
}

/// A small tool without a shape behind it, so a list of them stays quiet.
struct PilotIcon: View {
    let systemImage: String
    let help: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(isHovered ? 0.95 : 0.55))
                .frame(width: 14, height: 14)
                .contentShape(Rectangle().inset(by: -5))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

struct PilotSwitch: View {
    let isOn: Bool
    let help: String
    let turn: (Bool) -> Void

    var body: some View {
        Toggle("", isOn: Binding(get: { isOn }, set: { turn($0) })).labelsHidden().toggleStyle(.switch).controlSize(.mini).help(help)
    }
}

struct PilotLineField: View {
    let title: String
    @Binding var text: String
    let save: () -> Void

    init(_ title: String, text: Binding<String>, save: @escaping () -> Void) {
        self.title = title
        _text = text
        self.save = save
    }

    var body: some View {
        TextField("", text: $text)
            .textFieldStyle(.plain)
            .font(.system(size: 12))
            .foregroundStyle(.white.opacity(0.95))
            .tint(NibColor.lilac)
            .overlay(alignment: .leading) {
                if text.isEmpty { Text(title).font(.system(size: 12)).foregroundStyle(.white.opacity(0.5)).lineLimit(1).allowsHitTesting(false).accessibilityHidden(true) }
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: Radius.row).fill(Color.white.opacity(0.08)))
            .onSubmit { if !text.trimmingCharacters(in: .whitespaces).isEmpty { save() } }
            .accessibilityLabel(title)
    }
}

// MARK: - The route

/// The steps of a task as stops on a line, small enough to stand beside a sentence.
struct PilotRouteLine: View {
    let steps: [StepRecord]

    var body: some View {
        let shown = Array(steps.suffix(14)), gap: CGFloat = shown.count > 8 ? 6 : 13
        HStack(spacing: 0) {
            ForEach(shown) { step in
                if step.id != shown.first?.id { Rectangle().fill(NibColor.lilac.opacity(0.5)).frame(width: gap, height: 1) }
                Circle().fill(PilotStop.color(step.state)).frame(width: 6, height: 6)
            }
        }
        .accessibilityHidden(true)
    }
}

/// One stop: what Nib did there, on a line that runs on to the next.
struct PilotStop: View {
    static let indent: CGFloat = 22

    let step: StepRecord
    let isLast: Bool
    var showsTime = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
            Text(step.text).font(.system(size: 13, weight: step.state == .running ? .medium : .regular))
                .foregroundStyle(.white.opacity(step.state == .running ? 0.95 : 0.65)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if showsTime, step.duration >= 0.1 {
                Text("\(step.duration.formatted(.number.precision(.fractionLength(1)))) s").font(.system(size: 11)).monospacedDigit().foregroundStyle(.white.opacity(0.5))
            }
        }
        .padding(.leading, Self.indent)
        .padding(.bottom, isLast ? 0 : 10)
        .overlay(alignment: .topLeading) {
            VStack(spacing: 3) {
                PilotDot(color: Self.color(step.state), isOpen: step.state == .running)
                if !isLast { Rectangle().fill(NibColor.lilac.opacity(0.4)).frame(width: 1).frame(maxHeight: .infinity) }
            }
            .padding(.top, 3)
        }
    }

    static func color(_ state: StepRecord.State) -> Color {
        switch state {
        case .done, .running: NibColor.lilac
        case .skipped: .white.opacity(0.35)
        case .failed: StatusTone.attention.color
        }
    }
}

struct PilotDot: View {
    let color: Color
    /// A ring: Nib is here now.
    var isOpen = false

    var body: some View {
        Group {
            if isOpen { Circle().strokeBorder(color, lineWidth: 2) } else { Circle().fill(color).padding(1.5) }
        }
        .frame(width: 10, height: 10)
        .accessibilityHidden(true)
    }
}
