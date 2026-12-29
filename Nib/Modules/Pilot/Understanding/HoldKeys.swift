import Foundation

/// A modifier key that can be held on its own to talk. The right-hand ones, because
/// shortcuts are mostly typed with the left.
nonisolated enum HoldKey: String, CaseIterable, Codable, Sendable, Identifiable {
    case rightCommand, rightOption, rightControl, rightShift, function, none
    /// Never chosen by itself: it does what the right one does, or says where that one is.
    case leftOption

    var id: String { rawValue }

    var title: String {
        switch self {
        case .rightCommand: "Right ⌘"
        case .rightOption: "Right ⌥"
        case .rightControl: "Right ⌃"
        case .rightShift: "Right ⇧"
        case .function: "fn / 🌐"
        case .none: "Off"
        case .leftOption: "Left ⌥"
        }
    }

    /// Virtual key code in a flags-changed event.
    var keyCode: UInt16? {
        switch self {
        case .rightCommand: 54
        case .rightOption: 61
        case .rightControl: 62
        case .rightShift: 60
        case .function: 63
        case .none: nil
        case .leftOption: 58
        }
    }

    /// The bit that says this very key is down (left and right have their own).
    fileprivate var bit: UInt {
        switch self {
        case .rightCommand: 0x10
        case .rightOption: 0x40
        case .rightControl: 0x2000
        case .rightShift: 0x4
        case .function: 0x80_0000
        case .none: 0
        case .leftOption: 0x20
        }
    }

    /// Every modifier key, left and right, and fn. Caps lock doesn't count.
    fileprivate static let allBits: UInt = 0x1 | 0x2 | 0x4 | 0x8 | 0x10 | 0x20 | 0x40 | 0x2000 | 0x80_0000
}

/// Decides from raw key events whether a modifier is being held to talk, tapped, or just
/// used in a shortcut. Pure, so it can be tested without a keyboard.
nonisolated struct HoldKeyMachine: Sendable {
    enum Output: Equatable, Sendable {
        /// Call `heldLongEnough` after `holdDelay`.
        case wait(HoldKey)
        case began(HoldKey)
        case ended(HoldKey)
        /// While one key is held to talk, the other one went down as well, or came up again.
        case joined(HoldKey)
        case left(HoldKey)
        /// Another key joined while talking: it was a shortcut after all.
        case cancelled(HoldKey)
        case tapped(HoldKey)
        case doubleTapped(HoldKey)
    }

    private enum State: Equatable, Sendable {
        case idle
        case pending(HoldKey)
        /// The second key: the other one of Nib's, held along with the first.
        case talking(HoldKey, HoldKey?)
        /// Waiting until every modifier is up again.
        case blocked
    }

    static let holdDelay: TimeInterval = 0.25

    /// The left ⌥ is also for é and ©, so it takes a little longer.
    static func delay(for key: HoldKey) -> TimeInterval { key == .leftOption ? 0.6 : holdDelay }
    static let doubleTapWindow: TimeInterval = 0.45

    var keys: Set<HoldKey> = []
    private var state: State = .idle
    private var lastTap: (key: HoldKey, at: TimeInterval)?

    init(keys: Set<HoldKey> = []) { self.keys = keys }

    mutating func modifiersChanged(keyCode: UInt16, flags: UInt, at time: TimeInterval) -> Output? {
        let down = flags & HoldKey.allBits
        switch state {
        case .idle:
            guard down != 0 else { return nil }
            guard let key = keys.first(where: { $0.keyCode == keyCode }), down == key.bit else {
                state = .blocked
                return nil
            }
            state = .pending(key)
            return .wait(key)
        case .pending(let key):
            if down == 0 {
                state = .idle
                if let last = lastTap, last.key == key, time - last.at <= Self.doubleTapWindow {
                    lastTap = nil
                    return .doubleTapped(key)
                }
                lastTap = (key, time)
                return .tapped(key)
            }
            state = .blocked
            return nil
        case .talking(let key, let second):
            if down & key.bit == 0 {
                state = down == 0 ? .idle : .blocked
                return .ended(key)
            }
            if let second {
                guard down & second.bit == 0 else { return nil }
                state = .talking(key, nil)
                return .left(second)
            }
            guard let other = keys.first(where: { $0 != key && $0.keyCode == keyCode }), down & other.bit != 0 else { return nil }
            state = .talking(key, other)
            return .joined(other)
        case .blocked:
            if down == 0 { state = .idle }
            return nil
        }
    }

    mutating func heldLongEnough(_ key: HoldKey) -> Output? {
        guard state == .pending(key) else { return nil }
        state = .talking(key, nil)
        lastTap = nil
        return .began(key)
    }

    /// A normal key or a mouse button went down.
    mutating func interrupted() -> Output? {
        lastTap = nil
        switch state {
        case .pending:
            state = .blocked
            return nil
        case .talking(let key, _):
            state = .blocked
            return .cancelled(key)
        case .idle, .blocked:
            return nil
        }
    }
}

nonisolated extension HoldKeyMachine.Output {
    /// The left ⌥ as if it were the right one. Tapping it does nothing: other apps have a
    /// meaning for that.
    var asRightOption: HoldKeyMachine.Output {
        switch self {
        case .began(.leftOption): .began(.rightOption)
        case .ended(.leftOption): .ended(.rightOption)
        case .cancelled(.leftOption): .cancelled(.rightOption)
        case .joined(.leftOption): .joined(.rightOption)
        case .left(.leftOption): .left(.rightOption)
        default: self
        }
    }
}
