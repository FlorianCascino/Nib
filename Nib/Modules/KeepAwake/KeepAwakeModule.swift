import Foundation
import IOKit.pwr_mgt
import SwiftUI

/// Keeps the Mac and its display awake while on, so it doesn't sleep or lock while
/// something runs. Off again at every launch.
@MainActor
@Observable
final class KeepAwakeModule: AssistantModule {
    let id = "keepAwake"
    let title = "Awake"
    let systemImage = "cup.and.saucer"

    /// Durations offered in the panel; nil means until you turn it off.
    static let durations: [Duration?] = [nil, .seconds(3600), .seconds(2 * 3600), .seconds(4 * 3600)]

    private(set) var isOn = false
    /// When it switches itself off, if a duration was picked.
    private(set) var endsAt: Date?
    private(set) var lastError: String?

    @ObservationIgnored private var assertionID: IOPMAssertionID = 0
    @ObservationIgnored private var hasAssertion = false
    @ObservationIgnored private var offTask: Task<Void, Never>?

    @ObservationIgnored private var subscription: EventSubscription?

    func start(context: ModuleContext) {
        subscription = context.events.subscribe { [weak self] event in
            if case .asked(let request, let reply) = event { self?.answer(request, reply) }
        }
    }

    /// Asked by voice.
    private func answer(_ request: NibRequest, _ reply: NibReply) {
        switch request {
        case .stayAwake(let minutes):
            turnOn(for: minutes.map { .seconds($0 * 60) })
            if let lastError { return reply.answer(lastError, isGood: false) }
            reply.answer("Your Mac stays awake" + (endsAt.map { " until \($0.formatted(date: .omitted, time: .shortened))" } ?? " until you say otherwise"))
        case .letSleep:
            turnOff()
            reply.answer("Your Mac may sleep again")
        default: break
        }
    }

    func stop() {
        subscription?.cancel()
        subscription = nil
        turnOff()
    }

    var isBusy: Bool { isOn }

    func turnOn(for duration: Duration? = nil) {
        offTask?.cancel()
        offTask = nil
        if !hasAssertion {
            // Preventing display sleep also prevents idle system sleep and the screen lock
            // that follows the screensaver.
            let result = IOPMAssertionCreateWithName(
                kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                "Nib: keep awake" as CFString,
                &assertionID
            )
            guard result == kIOReturnSuccess else {
                lastError = "macOS refused to keep the Mac awake (error \(result))."
                return
            }
            hasAssertion = true
        }
        lastError = nil
        isOn = true
        if let duration {
            endsAt = Date.now.addingTimeInterval(Double(duration.components.seconds))
            offTask = Task { [weak self] in
                try? await Task.sleep(for: duration)
                guard !Task.isCancelled else { return }
                self?.turnOff()
            }
        } else {
            endsAt = nil
        }
    }

    func turnOff() {
        offTask?.cancel()
        offTask = nil
        if hasAssertion {
            IOPMAssertionRelease(assertionID)
            hasAssertion = false
        }
        isOn = false
        endsAt = nil
    }

    func toggle() {
        isOn ? turnOff() : turnOn()
    }

    var panelView: AnyView { AnyView(KeepAwakeView(module: self)) }

    var settingsView: AnyView {
        AnyView(Form {
            Section {
                Text("Keep awake stops the Mac and its display from sleeping or locking while it's on. Closing the lid still puts the Mac to sleep. It's always off when Nib starts.")
                    .foregroundStyle(.secondary)
            }
        }.formStyle(.grouped))
    }

    var notchStatus: [NotchStatus] {
        guard isOn else { return [] }
        var label = "Keeping the Mac awake"
        if let endsAt { label += " until \(endsAt.formatted(date: .omitted, time: .shortened))" }
        return [NotchStatus(id: "keepAwake.on", tone: .good, label: label, moduleID: id)]
    }
}

struct KeepAwakeView: View {
    let module: KeepAwakeModule
    @State private var choice = 0

    var body: some View {
        VStack(spacing: Spacing.m) {
            SectionTopBar {
                SectionState(text: module.isOn ? "Keeping the Mac awake" : "Off",
                             tone: module.isOn ? .good : nil,
                             detail: module.endsAt.map { "until \($0.formatted(date: .omitted, time: .shortened))" })
            } actions: {
                SectionButton(title: module.isOn ? "Stop" : "Keep awake",
                              systemImage: module.isOn ? "stop.fill" : "cup.and.saucer.fill",
                              prominent: !module.isOn) { toggle() }
            }
            Spacer(minLength: 0)
            Button {
                toggle()
            } label: {
                VStack(spacing: Spacing.s) {
                    Image(systemName: module.isOn ? "cup.and.saucer.fill" : "cup.and.saucer")
                        .font(.system(size: 34, weight: .regular))
                        .foregroundStyle(module.isOn ? StatusTone.good.color : Color.white.opacity(0.55))
                        .contentTransition(.symbolEffect(.replace))
                    Text(module.isOn ? "Keeping the Mac awake" : "Keep the Mac awake")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.55))
                }
                .frame(width: 260, height: 140)
                .background(RoundedRectangle(cornerRadius: Radius.card)
                    .fill(module.isOn ? StatusTone.good.color.opacity(0.14) : Color.white.opacity(0.06)))
                .contentShape(RoundedRectangle(cornerRadius: Radius.card))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(module.isOn ? "Stop keeping the Mac awake" : "Keep the Mac awake")

            Picker("For", selection: $choice) {
                Text("Until I turn it off").tag(0)
                Text("1 hour").tag(1)
                Text("2 hours").tag(2)
                Text("4 hours").tag(3)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 380)
            .disabled(module.isOn)

            if let error = module.lastError {
                SectionNote(text: error)
            }
            Spacer(minLength: 0)
        }
        .sectionPadding()
    }

    private func toggle() {
        if module.isOn {
            module.turnOff()
        } else {
            module.turnOn(for: KeepAwakeModule.durations[choice])
        }
    }

    private var subtitle: String {
        guard module.isOn else { return "No sleep, no screen lock. The lid still sleeps it." }
        if let endsAt = module.endsAt {
            return "Until \(endsAt.formatted(date: .omitted, time: .shortened)). Click to stop."
        }
        return "Until you turn it off. Click to stop."
    }
}
