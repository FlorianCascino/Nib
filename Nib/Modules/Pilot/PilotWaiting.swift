import AppKit

/// Commands for later, commands that repeat, what waits for something to happen, and
/// standing orders. All are kept across a restart of Nib, and none does anything while the
/// Mac is locked.
@MainActor
@Observable
final class PilotWaiting {
    private(set) var scheduled: [ScheduledCommand] = []
    private(set) var orders: [ActiveOrder] = []
    private(set) var repeating: [RepeatingCommand] = []
    private(set) var whenOrders: [WhenOrder] = []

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
    static let repeatingKey = "pilot.repeating"
    static let whenKey = "pilot.when"
    /// Later than this and it isn't what you meant any more.
    static let grace: TimeInterval = 120
    static let checkInterval: Duration = .milliseconds(2500)

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        PilotSettings.moveOldSettings(in: defaults)
        scheduled = Self.load([ScheduledCommand].self, Self.scheduledKey, defaults) ?? []
        orders = (Self.load([ActiveOrder].self, Self.ordersKey, defaults) ?? []).filter { $0.isActive(at: .now) }
        repeating = Self.load([RepeatingCommand].self, Self.repeatingKey, defaults) ?? []
        whenOrders = Self.load([WhenOrder].self, Self.whenKey, defaults) ?? []
    }

    var isEmpty: Bool { scheduled.isEmpty && orders.isEmpty && repeating.isEmpty && whenOrders.isEmpty }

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

    func add(_ command: RepeatingCommand) {
        repeating.append(command)
        save()
        runSchedule()
    }

    func add(_ order: WhenOrder) {
        whenOrders.removeAll { $0.happening == order.happening && $0.commands == order.commands }
        whenOrders.append(order)
        save()
    }

    /// The switch in the list. A repeat that comes back on starts at its next time.
    func turn(_ id: UUID, on isOn: Bool) {
        if let index = repeating.firstIndex(where: { $0.id == id }) {
            repeating[index].isOn = isOn
            if isOn { repeating[index].moveOn(after: .now) }
        }
        if let index = whenOrders.firstIndex(where: { $0.id == id }) { whenOrders[index].isOn = isOn }
        save()
        runSchedule()
    }

    /// What has to start now that this happened. An order for once is gone after it.
    func take(for happening: Happening) -> [WhenOrder] {
        let ready = whenOrders.filter { $0.waits(for: happening) }
        guard !ready.isEmpty else { return [] }
        whenOrders.removeAll { order in !order.everyTime && ready.contains { $0.id == order.id } }
        save()
        return ready
    }

    func remove(_ id: UUID) {
        scheduled.removeAll { $0.id == id }
        orders.removeAll { $0.id == id }
        repeating.removeAll { $0.id == id }
        whenOrders.removeAll { $0.id == id }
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
        guard !scheduled.isEmpty || repeating.contains(where: \.isOn), onDue != nil else { return }
        scheduleLoop = Task { [weak self] in
            while !Task.isCancelled {
                guard let moment = self?.nextMoment else { return }
                let wait = moment.timeIntervalSinceNow
                if wait > 0 {
                    // In short steps: a sleeping Mac doesn't count the time.
                    try? await Task.sleep(for: .seconds(min(wait, 20)))
                    continue
                }
                guard let self else { return }
                if let next = self.scheduled.first, next.date <= .now {
                    await self.runOnce(next)
                } else if let next = self.repeating.filter(\.isOn).min(by: { $0.next < $1.next }), next.next <= .now {
                    // Behind the lock: wait for you, as long as it still makes sense.
                    if Self.isScreenLocked, next.next.timeIntervalSinceNow > -RepeatingCommand.grace {
                        try? await Task.sleep(for: .seconds(10))
                        continue
                    }
                    await self.runAgain(next)
                }
            }
        }
    }

    private var nextMoment: Date? { ([scheduled.first?.date] + repeating.filter(\.isOn).map(\.next)).compactMap(\.self).min() }

    private func runOnce(_ command: ScheduledCommand) async {
        scheduled.removeAll { $0.id == command.id }
        save()
        if command.date.timeIntervalSinceNow < -Self.grace {
            onMissed?(command, "The Mac was asleep at that time")
        } else if Self.isScreenLocked {
            onMissed?(command, "The Mac was locked at that time")
        } else {
            // On its own, so that adding a command meanwhile doesn't cut it short.
            await Task { await self.onDue?(command) }.value
        }
    }

    private func runAgain(_ command: RepeatingCommand) async {
        guard let index = repeating.firstIndex(where: { $0.id == command.id }) else { return }
        let isLate = command.next.timeIntervalSinceNow < -RepeatingCommand.grace
        repeating[index].moveOn(after: .now)
        save()
        let now = ScheduledCommand(date: command.next, spoken: command.spoken, commands: command.commands, bundleID: nil, appName: "")
        if isLate { onMissed?(now, "The Mac was asleep or locked at \(command.time)") } else { await Task { await self.onDue?(now) }.value }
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
        defaults.set(try? encoder.encode(repeating), forKey: Self.repeatingKey)
        defaults.set(try? encoder.encode(whenOrders), forKey: Self.whenKey)
    }

    private static func load<T: Decodable>(_ type: T.Type, _ key: String, _ defaults: UserDefaults) -> T? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }
}
