import SwiftUI

/// The System section, compact enough to read at a glance. Sampling runs only while it's
/// on screen.
struct SystemTabView: View {
    let sampler: SystemStatsSampler

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack(alignment: .top, spacing: Spacing.s) {
                pressureTile
                memoryTile
            }
            HStack(spacing: Spacing.s) {
                let snapshot = sampler.snapshot
                meter("CPU", snapshot?.cpu)
                meter("GPU", snapshot?.gpu.utilization)
                figure("Swap", snapshot.map { $0.swap.used.byteString } ?? "–",
                       warn: (snapshot?.swap.used ?? 0) > 1_073_741_824)
                figure("Thermal", snapshot?.thermal.title ?? "–",
                       warn: !(snapshot.map { $0.thermal == .nominal || $0.thermal == .fair } ?? true))
            }
            processes
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Spacing.m)
        .padding(.top, Spacing.xs)
        .onAppear {
            sampler.isLive = true
            sampler.sampleNow()
        }
        .onDisappear { sampler.isLive = false }
    }

    // MARK: Tiles

    private var pressureTile: some View {
        let percent = sampler.snapshot?.pressurePercent
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Circle().fill(sampler.pressure.color).frame(width: 8, height: 8)
                Text("Memory pressure").font(.caption).foregroundStyle(.white.opacity(0.55))
                Spacer(minLength: 0)
                Text(sampler.pressure.title).font(.caption).foregroundStyle(sampler.pressure.color)
            }
            Text(percent.map { "\($0)%" } ?? "–")
                .font(.system(size: 26, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white)
                .contentTransition(.numericText())
            PressureHistoryView(samples: sampler.history.elements)
                .frame(height: 22)
        }
        .tile()
        .accessibilityElement(children: .combine)
    }

    private var memoryTile: some View {
        let memory = sampler.snapshot?.memory
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Memory used").font(.caption).foregroundStyle(.white.opacity(0.55))
                Spacer(minLength: 0)
                if let memory {
                    Text("\(Int((memory.usedFraction * 100).rounded()))%")
                        .font(.caption).monospacedDigit().foregroundStyle(.white.opacity(0.55))
                }
            }
            Text(memory.map { "\($0.used.byteString) of \($0.total.byteString)" } ?? "–")
                .font(.system(size: 17, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white)
            if let memory {
                MemoryBar(memory: memory).frame(height: 6)
                HStack(spacing: Spacing.s) {
                    legend("App", memory.app, NibColor.lilac)
                    legend("Wired", memory.wired, .purple)
                    legend("Compressed", memory.compressed, .orange)
                }
            }
        }
        .tile()
    }

    private func legend(_ title: String, _ bytes: UInt64, _ color: Color) -> some View {
        HStack(spacing: 3) {
            Circle().fill(color).frame(width: 5, height: 5)
            Text("\(title) \(bytes.byteString)").font(.system(size: 10)).foregroundStyle(.white.opacity(0.55))
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }

    private func meter(_ title: String, _ value: Double?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.caption).foregroundStyle(.white.opacity(0.55))
                Spacer(minLength: 0)
                Text(value.map { "\(Int(($0 * 100).rounded()))%" } ?? "–")
                    .font(.system(size: 12, weight: .semibold)).monospacedDigit().foregroundStyle(.white)
            }
            ProgressView(value: min(max(value ?? 0, 0), 1)).tint(NibColor.lilac).controlSize(.mini)
        }
        .tile()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title) load")
        .accessibilityValue(value.map { "\(Int(($0 * 100).rounded())) percent" } ?? "unknown")
    }

    private func figure(_ title: String, _ value: String, warn: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.white.opacity(0.55))
            Text(value).font(.system(size: 12, weight: .semibold)).monospacedDigit()
                .foregroundStyle(warn ? Color.orange : Color.white)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .tile()
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var processes: some View {
        if sampler.processes.isEmpty {
            Text("No llama.cpp process running.")
                .font(.caption).foregroundStyle(.white.opacity(0.45))
                .padding(.horizontal, 2)
        } else {
            VStack(spacing: 2) {
                ForEach(sampler.processes) { process in
                    HStack(spacing: Spacing.s) {
                        Circle().fill(StatusTone.good.color).frame(width: 6, height: 6)
                        Text(process.name).lineLimit(1).foregroundStyle(.white.opacity(0.85))
                        Text("pid \(process.pid)").foregroundStyle(.white.opacity(0.35))
                        Spacer(minLength: 0)
                        Text(process.cpu.map { "CPU \(Int(($0 * 100).rounded()))%" } ?? "")
                            .foregroundStyle(.white.opacity(0.55))
                        Text(process.footprint.byteString).foregroundStyle(.white)
                    }
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .padding(.horizontal, Spacing.s)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: Radius.row).fill(Color.white.opacity(0.05)))
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

private extension View {
    func tile() -> some View {
        padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Radius.card).fill(Color.white.opacity(0.06)))
    }
}

/// Stacked bar: app, wired, compressed out of total.
private struct MemoryBar: View {
    let memory: MemoryUsage

    var body: some View {
        GeometryReader { proxy in
            let total = Double(max(memory.total, 1))
            HStack(spacing: 0) {
                segment(memory.app, total, proxy.size.width, NibColor.lilac)
                segment(memory.wired, total, proxy.size.width, .purple)
                segment(memory.compressed, total, proxy.size.width, .orange)
                Spacer(minLength: 0)
            }
            .background(Color.white.opacity(0.1))
            .clipShape(Capsule())
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Memory used")
        .accessibilityValue("\(Int((memory.usedFraction * 100).rounded())) percent")
    }

    private func segment(_ bytes: UInt64, _ total: Double, _ width: CGFloat, _ color: Color) -> some View {
        color.frame(width: width * CGFloat(Double(bytes) / total))
    }
}

/// One bar per 30 s sample: height = memory used, colour = pressure level.
private struct PressureHistoryView: View {
    let samples: [PressureSample]

    var body: some View {
        Canvas { context, size in
            let slots = 60
            let barWidth = size.width / CGFloat(slots)
            let offset = slots - samples.count
            for (index, sample) in samples.enumerated() {
                let height = max(2, size.height * CGFloat(sample.usedFraction))
                let rect = CGRect(x: CGFloat(offset + index) * barWidth, y: size.height - height,
                                  width: max(1, barWidth - 1), height: height)
                context.fill(Path(rect), with: .color(sample.level.color.opacity(0.8)))
            }
        }
        .background(Color.white.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .accessibilityElement()
        .accessibilityLabel("Memory pressure history")
        .accessibilityValue(summary)
    }

    private var summary: String {
        guard let worst = samples.map(\.level).max() else { return "No data yet" }
        return "Highest level in the last 30 minutes: \(worst.title)"
    }
}
