import AppKit
import ApplicationServices
import AVFoundation
import Observation
import UserNotifications

/// Checks and requests the permissions Nib uses: Accessibility, notifications, and for the
/// Voice section the microphone and (optional) screen recording.
@MainActor
@Observable
final class PermissionService {
    private(set) var isAccessibilityTrusted: Bool
    private(set) var notificationStatus: UNAuthorizationStatus = .notDetermined
    private(set) var microphoneStatus: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .audio)
    private(set) var isScreenRecordingAllowed = CGPreflightScreenCaptureAccess()

    @ObservationIgnored private var pollTask: Task<Void, Never>?

    init() {
        isAccessibilityTrusted = AXIsProcessTrusted()
        refreshNotificationStatus()
    }

    var notificationsAllowed: Bool {
        notificationStatus == .authorized || notificationStatus == .provisional
    }

    /// Re-reads both permissions. Cheap; call when a window appears.
    func refresh() {
        isAccessibilityTrusted = AXIsProcessTrusted()
        microphoneStatus = AVCaptureDevice.authorizationStatus(for: .audio)
        isScreenRecordingAllowed = CGPreflightScreenCaptureAccess()
        refreshNotificationStatus()
    }

    /// Asks for the microphone the first time; afterwards only System Settings can change it.
    func requestMicrophone() async -> Bool {
        microphoneStatus = AVCaptureDevice.authorizationStatus(for: .audio)
        if microphoneStatus == .notDetermined {
            _ = await AVCaptureDevice.requestAccess(for: .audio)
            microphoneStatus = AVCaptureDevice.authorizationStatus(for: .audio)
        }
        return microphoneStatus == .authorized
    }

    func requestScreenRecording() {
        if !CGRequestScreenCaptureAccess() { openPrivacySettings("Privacy_ScreenCapture") }
        isScreenRecordingAllowed = CGPreflightScreenCaptureAccess()
    }

    func openMicrophoneSettings() { openPrivacySettings("Privacy_Microphone") }

    private func openPrivacySettings(_ page: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(page)") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Returns the current Accessibility state, refreshing the cached value.
    @discardableResult
    func checkAccessibility() -> Bool {
        isAccessibilityTrusted = AXIsProcessTrusted()
        return isAccessibilityTrusted
    }

    /// Shows the system prompt that offers to open System Settings.
    func promptForAccessibility() {
        // "AXTrustedCheckOptionPrompt" is the value of kAXTrustedCheckOptionPrompt.
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        isAccessibilityTrusted = AXIsProcessTrustedWithOptions(options)
        startPollingAccessibility()
    }

    func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
        startPollingAccessibility()
    }

    /// Polls once a second (for up to 10 minutes) until Accessibility is granted.
    func startPollingAccessibility() {
        guard pollTask == nil, !isAccessibilityTrusted else { return }
        pollTask = Task { [weak self] in
            for _ in 0..<600 {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { return }
                if self.checkAccessibility() { break }
            }
            self?.pollTask = nil
        }
    }

    @discardableResult
    func requestNotifications() async -> Bool {
        guard Self.canUseNotifications else { return false }
        let granted = (try? await UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .sound])) ?? false
        refreshNotificationStatus()
        return granted
    }

    /// UNUserNotificationCenter throws outside an .app bundle (e.g. under `swift test`).
    static var canUseNotifications: Bool {
        Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
    }

    private func refreshNotificationStatus() {
        guard Self.canUseNotifications else { return }
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            let status = settings.authorizationStatus
            Task { @MainActor [weak self] in
                self?.notificationStatus = status
            }
        }
    }
}
