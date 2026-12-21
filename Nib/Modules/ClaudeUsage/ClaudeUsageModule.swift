import SwiftUI

/// How much Claude Code you used today and in the current 5-hour window, read from its
/// local transcripts. Also tells the mascot when Claude Code is busy writing.
@MainActor
@Observable
final class ClaudeUsageModule: AssistantModule {
    let id = "claudeUsage"
    let title = "Claude"
    let systemImage = "chart.bar.xaxis"

    /// A transcript written to within this time counts as Claude Code working.
    static let activeWindow: TimeInterval = 25

    private(set) var summary = UsageSummary()
    private(set) var isActive = false
    private(set) var lastScan: Date?

    @ObservationIgnored private let scanner = UsageScanner()
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var events: EventBus?

    func start(context: ModuleContext) {
        events = context.events
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                // Faster while Claude Code is busy, so the dot goes out soon after it stops.
                let busy = self?.isActive ?? false
                try? await Task.sleep(for: .seconds(busy ? 8 : 20), tolerance: .seconds(2))
            }
        }
    }

    func stop() {
        loop?.cancel()
        loop = nil
        if isActive { events?.post(.activityChanged(source: "claude", active: false)) }
        isActive = false
    }

    func refresh() async {
        let fresh = await scanner.scan()
        if fresh != summary { summary = fresh }
        lastScan = .now
        let active = fresh.lastActivity.map { Date.now.timeIntervalSince($0) < Self.activeWindow } ?? false
        if active != isActive {
            isActive = active
            events?.post(.activityChanged(source: "claude", active: active))
        }
    }

    var panelView: AnyView { AnyView(ClaudeUsageView(module: self)) }

    var settingsView: AnyView {
        AnyView(Form {
            Section("Where the numbers come from") {
                Text("Nib reads Claude Code's own transcripts in ~/.claude/projects on this Mac. Nothing is sent anywhere.")
                Text("Tokens are input, output and cache writes. Cache reads are counted separately because they are cheap re-reads of earlier context. Your plan's exact limits aren't published, so Nib shows usage, not a percentage of your limit.")
                    .foregroundStyle(.secondary)
            }
        }.formStyle(.grouped))
    }

    var notchStatus: [NotchStatus] {
        guard isActive else { return [] }
        return [NotchStatus(id: "claudeUsage.active", tone: .busy, label: "Claude Code is working",
                            pulses: true, moduleID: id)]
    }
}

struct ClaudeUsageView: View {
    let module: ClaudeUsageModule

    var body: some View {
        let summary = module.summary
        if !summary.foundTranscripts {
            EmptyState(title: "No Claude Code sessions yet",
                       systemImage: "chart.bar.xaxis",
                       message: "Use Claude Code on this Mac and your usage shows up here.")
        } else {
            VStack(alignment: .leading, spacing: Spacing.s) {
            SectionTopBar {
                SectionState(text: summary.currentBlock == nil ? "No 5-hour window open" : "Claude Code window open",
                             tone: summary.currentBlock == nil ? nil : .good,
                             detail: "\(summary.todayMessages) replies today")
            }
            HStack(alignment: .top, spacing: Spacing.l) {
                VStack(alignment: .leading, spacing: Spacing.m) {
                    blockCard(summary.currentBlock)
                    todayCard(summary)
                }
                .frame(width: 280)
                VStack(alignment: .leading, spacing: Spacing.m) {
                    weekChart(summary.lastSevenDays)
                    breakdown(summary)
                }
            }
            }
            .sectionPadding()
        }
    }

    private func blockCard(_ block: UsageBlock?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("This 5-hour window").font(.caption).foregroundStyle(.white.opacity(0.55))
            if let block {
                Text(Self.tokens(block.tokens))
                    .font(.system(size: 28, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .contentTransition(.numericText())
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    let left = max(0, block.end.timeIntervalSince(context.date))
                    VStack(alignment: .leading, spacing: 6) {
                        ProgressView(value: 1 - left / (5 * 3600))
                            .tint(NibColor.lilac)
                        Text("Resets in \(Self.duration(left)), at \(block.end.formatted(date: .omitted, time: .shortened)) · \(block.messages) replies")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.55))
                    }
                }
            } else {
                Text("No window open").font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                Text("The next message starts a new 5-hour window.")
                    .font(.caption).foregroundStyle(.white.opacity(0.55))
            }
        }
        .padding(Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Radius.card).fill(Color.white.opacity(0.06)))
    }

    private func todayCard(_ summary: UsageSummary) -> some View {
        HStack(spacing: Spacing.l) {
            stat("Today", Self.tokens(summary.todayTokens))
            stat("Replies", "\(summary.todayMessages)")
            stat("Cache reads", Self.tokens(summary.todayCacheRead))
        }
        .padding(.horizontal, Spacing.xs)
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(size: 15, weight: .semibold, design: .rounded)).foregroundStyle(.white)
            Text(title).font(.caption).foregroundStyle(.white.opacity(0.55))
        }
    }

    private func weekChart(_ days: [DayUsage]) -> some View {
        let peak = max(days.map(\.tokens).max() ?? 0, 1)
        return VStack(alignment: .leading, spacing: 6) {
            Text("Last 7 days").font(.caption).foregroundStyle(.white.opacity(0.55))
            HStack(alignment: .bottom, spacing: 8) {
                ForEach(days) { day in
                    let isToday = Calendar.current.isDateInToday(day.day)
                    VStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(isToday ? NibColor.lilac : NibColor.lilac.opacity(0.45))
                            .frame(width: 22, height: max(2, 70 * CGFloat(day.tokens) / CGFloat(peak)))
                        Text(day.day.formatted(.dateTime.weekday(.narrow)))
                            .font(.system(size: 10))
                            .foregroundStyle(.white.opacity(isToday ? 0.9 : 0.5))
                    }
                    .help("\(day.day.formatted(date: .abbreviated, time: .omitted)): \(Self.tokens(day.tokens)) tokens")
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(day.day.formatted(date: .complete, time: .omitted)), \(Self.tokens(day.tokens)) tokens")
                }
            }
            .frame(height: 90, alignment: .bottom)
        }
    }

    private func breakdown(_ summary: UsageSummary) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if !summary.todayByModel.isEmpty {
                Text("Today by model").font(.caption).foregroundStyle(.white.opacity(0.55))
                ForEach(summary.todayByModel) { row in
                    line(row.name, row.tokens)
                }
            }
            if !summary.todayByProject.isEmpty {
                Text("Today by project").font(.caption).foregroundStyle(.white.opacity(0.55))
                    .padding(.top, 4)
                ForEach(summary.todayByProject) { row in
                    line(row.name, row.tokens)
                }
            }
        }
    }

    private func line(_ name: String, _ tokens: Int) -> some View {
        HStack {
            Text(name).lineLimit(1).foregroundStyle(.white.opacity(0.85))
            Spacer()
            Text(Self.tokens(tokens)).monospacedDigit().foregroundStyle(.white.opacity(0.6))
        }
        .font(.system(size: 12))
    }

    /// 1234 → "1.2K", 3_400_000 → "3.4M".
    nonisolated static func tokens(_ value: Int) -> String {
        switch value {
        case 1_000_000...: String(format: "%.1fM", Double(value) / 1_000_000)
        case 10_000...: String(format: "%.0fK", Double(value) / 1_000)
        case 1_000...: String(format: "%.1fK", Double(value) / 1_000)
        default: "\(value)"
        }
    }

    nonisolated static func duration(_ seconds: TimeInterval) -> String {
        let minutes = Int(seconds / 60)
        return minutes >= 60 ? "\(minutes / 60) h \(minutes % 60) min" : "\(minutes) min"
    }
}
