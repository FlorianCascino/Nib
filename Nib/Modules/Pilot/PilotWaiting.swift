import AppKit

/// Commands for later and standing orders. Both are kept across a restart of Nib, both
/// end by themselves, and neither does anything while the Mac is locked.
@MainActor
@Observable
final class PilotWaiting {
    private(set) var scheduled: [ScheduledCommand] = []
    private(set) var orders: [ActiveOrder] = []

    /// Runs a command whose moment has come.
    @ObservationIgnored var onDue: ((ScheduledCommand) async -> Void)?
    /// Looks whether an order's question is open now, and deals with it.
    @ObservationIgnored var onCheck: ((ActiveOrder) async -> Void)?
    /// A command that couldn't run, with the reason.
    @ObservationIgnored var onMissed: ((ScheduledCommand, String) -> Void)?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var scheduleLoop: Task<Void, Never>?
    @ObservationIgnored private var orderLoop: Task<Void, Never>?

    static let scheduledKey = "pilot.scheduled"
    static let ordersKey = "pilot.orders"
    /// Later than this and it isn't what you meant any more.
    static let grace: TimeInterval = 120
    static let checkInterval: Duration = .milliseconds(2500)

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        PilotSettings.moveOldSettings(in: defaults)
        scheduled = Self.load([ScheduledCommand].self, Self.scheduledKey, defaults) ?? []
        orders = (Self.load([ActiveOrder].self, Self.ordersKey, defaults) ?? []).filter { $0.isActive(at: .now) }
    }

    var isEmpty: Bool { scheduled.isEmpty && orders.isEmpty }

    func start() {
        runSchedule()
        runOrders()
    }

    func stop() {
        scheduleLoop?.cancel()
        orderLoop?.cancel()
        scheduleLoop = nil
        orderLoop = nil
    }

    func add(_ command: ScheduledCommand) {
        scheduled.append(command)
        scheduled.sort { $0.date < $1.date }
        save()
        runSchedule()
    }

    func add(_ order: ActiveOrder) {
        // The same order again replaces the old one.
        orders.removeAll { $0.order.topic == order.order.topic && $0.bundleID == order.bundleID }
        orders.append(order)
        save()
        runOrders()
    }

    func remove(_ id: UUID) {
        scheduled.removeAll { $0.id == id }
        orders.removeAll { $0.id == id }
        save()
    }

    /// Counts one use; the order disappears after its last.
    func use(_ id: UUID) {
        guard let index = orders.firstIndex(where: { $0.id == id }) else { return }
        orders[index].usesLeft -= 1
        if orders[index].usesLeft <= 0 { orders.remove(at: index) }
        save()
    }

    /// Asked right after something reports it needs you, so an order doesn't wait its turn.
    func checkNow() {
        guard !orders.isEmpty else { return }
        runOrders()
    }

    // MARK: Loops

    private func runSchedule() {
        scheduleLoop?.cancel()
        guard !scheduled.isEmpty, onDue != nil else { return }
        scheduleLoop = Task { [weak self] in
            while !Task.isCancelled, let next = self?.scheduled.first {
                let wait = next.date.timeIntervalSinceNow
                if wait > 0 {
                    // In short steps: a sleeping Mac doesn't count the time.
                    try? await Task.sleep(for: .seconds(min(wait, 20)))
                    continue
                }
                guard let self else { return }
                self.scheduled.removeAll { $0.id == next.id }
                self.save()
                if wait < -Self.grace {
                    self.onMissed?(next, "The Mac was asleep at that time")
                } else if Self.isScreenLocked {
                    self.onMissed?(next, "The Mac was locked at that time")
                } else {
                    // On its own, so that adding a command meanwhile doesn't cut it short.
                    await Task { await self.onDue?(next) }.value
                }
            }
        }
    }

    private func runOrders() {
        orderLoop?.cancel()
        guard !orders.isEmpty, onCheck != nil else { return }
        orderLoop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, !self.orders.isEmpty else { return }
                let now = Date.now
                if self.orders.contains(where: { !$0.isActive(at: now) }) {
                    self.orders.removeAll { !$0.isActive(at: now) }
                    self.save()
                }
                if !Self.isScreenLocked {
                    for order in self.orders where !Task.isCancelled { await Task { await self.onCheck?(order) }.value }
                }
                try? await Task.sleep(for: Self.checkInterval, tolerance: .milliseconds(500))
            }
        }
    }

    static var isScreenLocked: Bool {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        return (session?["CGSSessionScreenIsLocked"] as? NSNumber)?.boolValue ?? false
    }

    // MARK: Keeping

    private func save() {
        let encoder = JSONEncoder()
        defaults.set(try? encoder.encode(scheduled), forKey: Self.scheduledKey)
        defaults.set(try? encoder.encode(orders), forKey: Self.ordersKey)
    }

    private static func load<T: Decodable>(_ type: T.Type, _ key: String, _ defaults: UserDefaults) -> T? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }
}
