import SwiftData
import SwiftUI

/// The Focus tab: ring countdown, controls, presets, label, session dots, stats.
struct TimerTabView: View {
    @Bindable var controller: FocusTimerController
    @Query(sort: \FocusSession.start, order: .reverse) private var sessions: [FocusSession]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var customMinutes = 50

    private var stats: FocusStats {
        let cutoff = Date.now.addingTimeInterval(-8 * 86_400)
        return FocusStats.make(
            from: sessions.prefix { $0.start >= cutoff }
                .map { (kind: $0.kind, start: $0.start, end: $0.end, completed: $0.completed) },
            now: .now
        )
    }

    var body: some View {
        VStack(spacing: Spacing.s) {
            topBar
                .padding(.horizontal, Spacing.l)
                .padding(.top, Spacing.xs)
            ScrollView {
                VStack(spacing: Spacing.m) {
                    ring
                    presets
                TextField("What are you working on?", text: $controller.label)
                    .textFieldStyle(.roundedBorder)
                    .disabled(controller.isRunning)
                    statsCard
                }
                .padding(.horizontal, Spacing.l)
                .padding(.bottom, Spacing.m)
            }
        }
    }

    /// Same place as every section: state left, Skip and Stop, then the main action.
    private var topBar: some View {
        SectionTopBar {
            SectionState(text: phaseTitle,
                         tone: controller.isRunning ? .busy : (controller.isPaused ? .attention : nil),
                         detail: controller.isIdle ? nil : "\(FocusTimerController.format(controller.remaining)) left")
        } actions: {
            SectionIconButton(systemImage: "forward.end.fill", help: "End this session and go to the next") { controller.skip() }
            SectionIconButton(systemImage: "stop.fill", help: "Stop") { controller.stop() }
                .disabled(controller.isIdle)
            if controller.isRunning {
                SectionButton(title: "Pause", systemImage: "pause.fill", prominent: true) { controller.pause() }
            } else if controller.isPaused {
                SectionButton(title: "Resume", systemImage: "play.fill", prominent: true) { controller.resume() }
            } else {
                SectionButton(title: "Start", systemImage: "play.fill", prominent: true) { controller.start() }
            }
        }
    }

    // MARK: Ring

    private var ring: some View {
        let tint = controller.phase == .focus ? Color.accentColor : Color.green
        return ZStack {
            Circle().stroke(Color.primary.opacity(0.1), lineWidth: 10)
            Circle()
                .trim(from: 0, to: controller.progress)
                .stroke(tint, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(reduceMotion ? nil : .linear(duration: 1), value: controller.progress)
            VStack(spacing: Spacing.xs) {
                Text(FocusTimerController.format(controller.remaining))
                    .font(NibFont.timerDigits)
                    .monospacedDigit()
                    .contentTransition(.numericText(countsDown: true))
                Text(phaseTitle).font(.callout).foregroundStyle(.secondary)
                sessionDots
            }
        }
        .frame(width: 180, height: 180)
        .padding(Spacing.m)
        .nibGlass(in: Circle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(phaseTitle), \(FocusTimerController.format(controller.remaining)) left")
    }

    private var phaseTitle: String {
        let name = switch controller.phase {
        case .focus: "Focus"
        case .shortBreak: "Short break"
        case .longBreak: "Long break"
        }
        if controller.isPaused { return "\(name) · paused" }
        if controller.isIdle { return "Next: \(name)" }
        return name
    }

    private var sessionDots: some View {
        let total = max(controller.settings.longBreakEvery, 1)
        return HStack(spacing: 4) {
            ForEach(0..<total, id: \.self) { index in
                Circle()
                    .fill(index < controller.completedInCycle ? Color.accentColor : Color.primary.opacity(0.15))
                    .frame(width: 6, height: 6)
            }
        }
        .accessibilityLabel("\(controller.completedInCycle) of \(total) sessions before a long break")
    }

    // MARK: Controls

    private var presets: some View {
        let settings = controller.settings
        return HStack(spacing: Spacing.xs) {
            presetChip("Focus \(settings.focusMinutes)", kind: .focus)
            presetChip("Short \(settings.shortBreakMinutes)", kind: .shortBreak)
            presetChip("Long \(settings.longBreakMinutes)", kind: .longBreak)
            Menu("\(customMinutes) min") {
                ForEach([10, 15, 20, 30, 45, 50, 60, 90], id: \.self) { minutes in
                    Button("\(minutes) minutes") {
                        customMinutes = minutes
                        controller.start(.focus, minutes: minutes)
                    }
                }
            }
            .menuStyle(.button)
            .buttonStyle(.glass)
            .controlSize(.small)
            .fixedSize()
            .help("One-off focus session")
        }
    }

    private func presetChip(_ title: String, kind: TimerKind) -> some View {
        Button(title) { controller.start(kind) }
            .buttonStyle(.glass)
            .controlSize(.small)
    }

    // MARK: Stats

    private var statsCard: some View {
        let stats = self.stats
        let maxMinutes = max(stats.lastSevenDays.map(\.minutes).max() ?? 0, 1)
        return GlassCard {
            VStack(alignment: .leading, spacing: Spacing.s) {
                HStack {
                    Text("Today").font(.headline)
                    Spacer()
                    Text("\(stats.todaySessions) sessions · \(stats.todayMinutes) min")
                        .foregroundStyle(.secondary)
                }
                ForEach(stats.lastSevenDays) { day in
                    HStack(spacing: Spacing.s) {
                        Text(day.date, format: .dateTime.weekday(.abbreviated))
                            .font(.caption)
                            .frame(width: 32, alignment: .leading)
                        GeometryReader { proxy in
                            RoundedRectangle(cornerRadius: 3)
                                .fill(Color.accentColor.opacity(0.7))
                                .frame(width: max(2, proxy.size.width * CGFloat(day.minutes) / CGFloat(maxMinutes)))
                        }
                        .frame(height: 8)
                        Text("\(day.minutes)m")
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 40, alignment: .trailing)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text("\(day.date.formatted(.dateTime.weekday(.wide))): \(day.minutes) minutes, \(day.sessions) sessions"))
                }
            }
        }
    }
}
