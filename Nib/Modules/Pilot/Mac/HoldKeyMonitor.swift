import AppKit

/// Watches the keyboard for a modifier held on its own, everywhere on the Mac. Only
/// listens: every key still reaches the app you are in. Needs Accessibility.
@MainActor
final class HoldKeyMonitor {
    var onOutput: ((HoldKeyMachine.Output) -> Void)?
    var onEscape: (() -> Void)?
    /// While words are coming in, a click puts the cursor somewhere; it doesn't end the talking.
    var keepsThroughClicks: (() -> Bool)?

    var keys: Set<HoldKey> {
        get { machine.keys }
        set { machine.keys = newValue.subtracting([.none]) }
    }

    private var machine = HoldKeyMachine()
    private var monitors: [Any] = []
    private var waiting: Task<Void, Never>?

    func start() {
        guard monitors.isEmpty else { return }
        let mask: NSEvent.EventTypeMask = [.flagsChanged, .keyDown, .leftMouseDown, .rightMouseDown]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
        }) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
            return event
        }) { monitors.append(local) }
    }

    func stop() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors.removeAll()
        waiting?.cancel()
        waiting = nil
        machine = HoldKeyMachine(keys: machine.keys)
    }

    private func handle(_ event: NSEvent) {
        switch event.type {
        case .flagsChanged:
            deliver(machine.modifiersChanged(keyCode: event.keyCode, flags: event.modifierFlags.rawValue, at: event.timestamp))
        default:
            // Keys and clicks from Nib itself aren't yours: they stop nothing.
            if event.cgEvent?.getIntegerValueField(.eventSourceUserData) == InputDriver.signature { return }
            if event.type == .keyDown, event.keyCode == 53 { onEscape?() }
            if event.type != .keyDown, keepsThroughClicks?() == true { return }
            deliver(machine.interrupted())
        }
    }

    private func deliver(_ output: HoldKeyMachine.Output?) {
        guard let output else { return }
        if case .wait(let key) = output {
            waiting?.cancel()
            waiting = Task { [weak self] in
                try? await Task.sleep(for: .seconds(HoldKeyMachine.delay(for: key)))
                guard !Task.isCancelled, let self, let next = self.machine.heldLongEnough(key) else { return }
                self.onOutput?(next)
            }
            return
        }
        onOutput?(output)
    }
}
