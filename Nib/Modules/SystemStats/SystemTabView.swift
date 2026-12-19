import SwiftUI

/// The System tab. Sampling runs only while it's on screen.
struct SystemTabView: View {
    let sampler: SystemStatsSampler

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.m) {
                pressureHeader
                if let snapshot = sampler.snapshot {
                    memoryCard(snapshot)
                    loadCard(snapshot)
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
                processesCard
            }
            .padding(.horizontal, Spacing.m)
            .padding(.bottom, Spacing.m)
        }
        .onAppear {
            sampler.isLive = true
            sampler.sampleNow()
        }
        .onDisappear { sampler.isLive = false }
    }

    // MARK: Pressure

    private var pressureHeader: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Spacing.s) {
                HStack(spacing: Spacing.s) {
                    Circle().fill(sampler.pressure.color).frame(width: 10, height: 10)
                    Text("Memory pressure: \(sampler.pressure.title)").font(.headline)
                }
                .accessibilityElement(children: .combine)
                PressureHistoryView(samples: sampler.history.elements)
                    .frame(height: 36)
                Text("Last 30 minutes, used memory coloured by pressure")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    // MARK: Memory

    private func memoryCard(_ snapshot: SystemSnapshot) -> some View {
        let memory = snapshot.memory
        return GlassCard {
            VStack(alignment: .leading, spacing: Spacing.s) {
                HStack {
                    Text("Memory").font(.headline)
                    Spacer()
                    Text("\(memory.used.byteString) of \(memory.total.byteString)")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                MemoryBar(memory: memory)
                    .frame(height: 10)
                HStack(spacing: Spacing.m) {
                    legend("App", memory.app, .accentColor)
                    legend("Wired", memory.wired, .purple)
                    legend("Compressed", memory.compressed, .orange)
                }
                HStack {
                    Text("Cached files")
                    Spacer()
                    Text(memory.cached.byteString).monospacedDigit()
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                HStack {
                    Text("Swap used")
                    Spacer()
                    Text(snapshot.swap.used.byteString).monospacedDigit()
                        .foregroundStyle(snapshot.swap.used > 1_073_741_824 ? Color.orange : Color.secondary)
                }
                .font(.caption)
                if let gpuMemory = snapshot.gpu.memoryInUse {
                    HStack {
                        Text("GPU memory in use")
                        Spacer()
                        Text(gpuMemory.byteString).monospacedDigit()
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func legend(_ title: String, _ bytes: UInt64, _ color: Color) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text("\(title) \(bytes.byteString)").font(.caption2).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Load

    private func loadCard(_ snapshot: SystemSnapshot) -> some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Spacing.s) {
                loadRow("CPU", snapshot.cpu)
                loadRow("GPU", snapshot.gpu.utilization)
                HStack {
                    Text("Thermal state").font(.callout)
                    Spacer()
                    Text(snapshot.thermal.title)
                        .foregroundStyle(snapshot.thermal == .nominal || snapshot.thermal == .fair ? Color.secondary : Color.orange)
                }
            }
        }
    }

    private func loadRow(_ title: String, _ value: Double?) -> some View {
        HStack(spacing: Spacing.s) {
            Text(title).font(.callout).frame(width: 36, alignment: .leading)
            ProgressView(value: value ?? 0)
                .progressViewStyle(.linear)
            Text(value.map { "\(Int(($0 * 100).rounded()))%" } ?? "–")
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 40, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title) load")
        .accessibilityValue(value.map { "\(Int(($0 * 100).rounded())) percent" } ?? "unknown")
    }

    // MARK: Processes

    private var processesCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Spacing.s) {
                Text("llama.cpp").font(.headline)
                if sampler.processes.isEmpty {
                    Text("No llama.cpp process running.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(sampler.processes) { process in
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(process.name).font(.callout)
                                Text("pid \(process.pid)").font(.caption2).foregroundStyle(.tertiary)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 1) {
                                Text(process.footprint.byteString).monospacedDigit()
                                Text(process.cpu.map { "CPU \(Int(($0 * 100).rounded()))%" } ?? " ")
                                    .font(.caption2)
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }
}

/// Stacked bar: app, wired, compressed out of total.
private struct MemoryBar: View {
    let memory: MemoryUsage

    var body: some View {
        GeometryReader { proxy in
            let total = Double(max(memory.total, 1))
            HStack(spacing: 0) {
                segment(memory.app, total, proxy.size.width, .accentColor)
                segment(memory.wired, total, proxy.size.width, .purple)
                segment(memory.compressed, total, proxy.size.width, .orange)
                Spacer(minLength: 0)
            }
            .background(Color.primary.opacity(0.1))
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
        .background(Color.primary.opacity(0.05))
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
