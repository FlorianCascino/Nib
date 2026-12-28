import AppKit

/// Watches the keyboard for a modifier held on its own, everywhere on the Mac. Only
/// listens: every key still reaches the app you are in. Needs Accessibility.
@MainActor
final class HoldKeyMonitor {
    var onOutput: ((HoldKeyMachine.Output) -> Void)?
    var onEscape: (() -> Void)?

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
        case .keyDown:
            if event.keyCode == 53 { onEscape?() }
            // Keys Nib presses itself don't end what you are saying.
            if event.cgEvent?.getIntegerValueField(.eventSourceUserData) == InputDriver.signature { return }
            deliver(machine.interrupted())
        default:
            if event.cgEvent?.getIntegerValueField(.eventSourceUserData) == InputDriver.signature { return }
            deliver(machine.interrupted())
        }
    }

    private func deliver(_ output: HoldKeyMachine.Output?) {
        guard let output else { return }
        if case .wait(let key) = output {
            waiting?.cancel()
            waiting = Task { [weak self] in
                try? await Task.sleep(for: .seconds(HoldKeyMachine.holdDelay))
                guard !Task.isCancelled, let self, let next = self.machine.heldLongEnough(key) else { return }
                self.onOutput?(next)
            }
            return
        }
        onOutput?(output)
    }
}
