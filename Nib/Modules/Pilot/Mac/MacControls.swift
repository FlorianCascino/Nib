import AppKit
import CoreAudio
import CoreWLAN

/// The Mac's own knobs: volume, music, dark mode, Wi-Fi, windows. Each tells what it did.
@MainActor
enum MacControls {
    enum Result: Equatable {
        case done(String)
        case failed(String)
    }

    static func perform(_ action: MacAction, app: NSRunningApplication?, input: InputDriver) async -> Result {
        switch action {
        case .volume(let percent):
            guard Volume.set(Float(percent) / 100) else { return .failed(Volume.problem) }
            Volume.mute(percent == 0)
            return .done("Volume \(percent)%")
        case .louder(let isLouder):
            guard let now = Volume.level else { return .failed(Volume.problem) }
            let next = min(max(now + (isLouder ? 0.1 : -0.1), 0), 1)
            guard Volume.set(next) else { return .failed(Volume.problem) }
            if isLouder { Volume.mute(false) }
            return .done("Volume \(Int((next * 100).rounded()))%")
        case .mute(let isOn):
            return Volume.mute(isOn) || (isOn && Volume.set(0)) ? .done(isOn ? "Sound off" : "Sound on") : .failed(Volume.problem)
        case .media(let what):
            MediaKey.press(what)
            let name = switch what {
            case .playPause: "Play or pause"
            case .next: "Next"
            case .previous: "Previous"
            }
            return .done(name)
        case .darkMode(let isOn):
            return darkMode(isOn)
        case .wifi(let isOn):
            guard let interface = CWWiFiClient.shared().interface() else { return .failed("This Mac has no Wi-Fi") }
            do {
                try interface.setPower(isOn)
                return .done(isOn ? "Wi-Fi on" : "Wi-Fi off")
            } catch { return .failed("macOS didn't let Nib change Wi-Fi") }
        case .window(let place):
            guard let app else { return .failed("There is no app in front") }
            return await WindowMover.move(app, to: place)
        case .screenshot(let isPart):
            // macOS's own, so it ends up where you are used to finding them.
            _ = await input.press(KeyPress(key: isPart ? "4" : "3", modifiers: [.command, .shift]))
            return .done(isPart ? "Drag over the part you want" : "Screenshot taken")
        case .lock:
            _ = await input.press(KeyPress(key: "q", modifiers: [.command, .control]))
            return .done("Locked")
        }
    }

    /// Through System Events, the only way macOS offers for this. It asks once whether Nib may.
    private static func darkMode(_ isOn: Bool) -> Result {
        var error: NSDictionary?
        NSAppleScript(source: "tell application \"System Events\" to tell appearance preferences to set dark mode to \(isOn)")?.executeAndReturnError(&error)
        guard let error else { return .done(isOn ? "Dark mode on" : "Dark mode off") }
        let isRefused = (error[NSAppleScript.errorNumber] as? Int) == -1743
        return .failed(isRefused ? "Nib may not control System Events. Allow it in System Settings → Privacy & Security → Automation." : "macOS didn't change the appearance")
    }
}

/// The volume of whatever the sound comes out of.
private enum Volume {
    static let problem = "The volume of this speaker can't be changed from the Mac"

    private static var device: AudioDeviceID? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr, device != 0 else { return nil }
        return device
    }

    private static func address(_ selector: AudioObjectPropertySelector, _ element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioDevicePropertyScopeOutput, mElement: element)
    }

    /// Some outputs have one slider, others one for each side.
    private static func channels(_ device: AudioDeviceID) -> [AudioObjectPropertyElement] {
        [kAudioObjectPropertyElementMain, 1, 2].filter { element in
            var address = address(kAudioDevicePropertyVolumeScalar, element)
            var isSettable = DarwinBoolean(false)
            return AudioObjectHasProperty(device, &address) && AudioObjectIsPropertySettable(device, &address, &isSettable) == noErr && isSettable.boolValue
        }
    }

    static var level: Float? {
        guard let device, let element = channels(device).first else { return nil }
        var address = address(kAudioDevicePropertyVolumeScalar, element)
        var value: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    static func set(_ level: Float) -> Bool {
        guard let device else { return false }
        let all = channels(device)
        let used = all.first == kAudioObjectPropertyElementMain ? [kAudioObjectPropertyElementMain] : all
        var isSet = false
        for element in used {
            var address = address(kAudioDevicePropertyVolumeScalar, element)
            var value = Float32(level)
            if AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<Float32>.size), &value) == noErr { isSet = true }
        }
        return isSet
    }

    @discardableResult
    static func mute(_ isOn: Bool) -> Bool {
        guard let device else { return false }
        var address = address(kAudioDevicePropertyMute)
        guard AudioObjectHasProperty(device, &address) else { return false }
        var value: UInt32 = isOn ? 1 : 0
        return AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value) == noErr
    }
}

/// The keys for music on a keyboard, for whichever app is playing.
private enum MediaKey {
    static func press(_ what: MacAction.Media) {
        // NX_KEYTYPE_PLAY, NX_KEYTYPE_NEXT, NX_KEYTYPE_PREVIOUS
        let key = switch what {
        case .playPause: 16
        case .next: 17
        case .previous: 18
        }
        for isDown in [true, false] {
            let event = NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: NSEvent.ModifierFlags(rawValue: isDown ? 0xA00 : 0xB00), timestamp: 0, windowNumber: 0, context: nil,
                                           subtype: 8, data1: (key << 16) | ((isDown ? 0xA : 0xB) << 8), data2: -1)
            event?.cgEvent?.post(tap: .cghidEventTap)
        }
    }
}

/// Puts the window you are in somewhere else.
private enum WindowMover {
    static func move(_ app: NSRunningApplication, to place: MacAction.Place) async -> MacControls.Result {
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 1)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXFocusedWindowAttribute as CFString, &value) == .success, let window = AX.element(value), let frame = frame(of: window) else {
            return .failed("\(app.localizedName ?? "This app") has no window to move")
        }
        let screens = NSScreen.screens
        let height = screens.first?.frame.height ?? 0
        /// The part of a screen a window can have, with the origin at the top left.
        func room(_ screen: NSScreen) -> CGRect {
            CGRect(x: screen.visibleFrame.minX, y: height - screen.visibleFrame.maxY, width: screen.visibleFrame.width, height: screen.visibleFrame.height)
        }
        let middle = CGPoint(x: frame.midX, y: frame.midY)
        guard let index = screens.firstIndex(where: { PilotOverlay.topLeftFrame(of: $0).contains(middle) }) ?? screens.indices.first else { return .failed("No screen") }
        var target = room(screens[index])
        switch place {
        case .left: target.size.width /= 2
        case .right: target.size.width /= 2; target.origin.x += target.width
        case .top: target.size.height /= 2
        case .bottom: target.size.height /= 2; target.origin.y += target.height
        case .full: break
        case .center:
            let size = CGSize(width: min(frame.width, target.width), height: min(frame.height, target.height))
            target = CGRect(x: target.midX - size.width / 2, y: target.midY - size.height / 2, width: size.width, height: size.height)
        case .otherScreen:
            guard screens.count > 1 else { return .failed("There is only one screen") }
            let here = target, there = room(screens[(index + 1) % screens.count])
            let size = CGSize(width: min(frame.width, there.width), height: min(frame.height, there.height))
            // The same spot on the other one, as far as it fits.
            let x = there.minX + (frame.minX - here.minX) / here.width * there.width, y = there.minY + (frame.minY - here.minY) / here.height * there.height
            target = CGRect(x: min(max(x, there.minX), there.maxX - size.width), y: min(max(y, there.minY), there.maxY - size.height), width: size.width, height: size.height)
        }
        // Size, place, and size again: an app may refuse a size that didn't fit where it was.
        set(window, kAXSizeAttribute, target.size)
        set(window, kAXPositionAttribute, target.origin)
        set(window, kAXSizeAttribute, target.size)
        try? await Task.sleep(for: .milliseconds(60))
        guard let now = Self.frame(of: window), now != frame || frame == target else { return .failed("\(app.localizedName ?? "This app") doesn't let its window be moved") }
        return .done("Window moved")
    }

    private static func frame(of window: AXUIElement) -> CGRect? {
        var position: CFTypeRef?, size: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &position) == .success, AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &size) == .success,
              let place = AX.axValue(position), let extent = AX.axValue(size) else { return nil }
        var frame = CGRect.zero
        AXValueGetValue(place, .cgPoint, &frame.origin)
        AXValueGetValue(extent, .cgSize, &frame.size)
        return frame
    }

    private static func set(_ window: AXUIElement, _ name: String, _ size: CGSize) {
        var size = size
        if let value = AXValueCreate(.cgSize, &size) { AXUIElementSetAttributeValue(window, name as CFString, value) }
    }

    private static func set(_ window: AXUIElement, _ name: String, _ point: CGPoint) {
        var point = point
        if let value = AXValueCreate(.cgPoint, &point) { AXUIElementSetAttributeValue(window, name as CFString, value) }
    }
}
