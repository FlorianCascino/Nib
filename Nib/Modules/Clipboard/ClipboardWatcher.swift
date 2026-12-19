import AppKit

/// Polls the general pasteboard (macOS has no change notification) and records new copies.
@MainActor
final class ClipboardWatcher {
    static let pollInterval: Duration = .milliseconds(500)

    private let pasteboard: NSPasteboard
    private let store: ClipboardStore
    private let settings: ClipboardSettings
    private let paste: PasteService
    private let events: EventBus
    private let frontmost: FrontmostAppMonitor

    private var lastChangeCount: Int
    private var task: Task<Void, Never>?

    init(pasteboard: NSPasteboard = .general, store: ClipboardStore, settings: ClipboardSettings,
         paste: PasteService, events: EventBus, frontmost: FrontmostAppMonitor) {
        self.pasteboard = pasteboard
        self.store = store
        self.settings = settings
        self.paste = paste
        self.events = events
        self.frontmost = frontmost
        self.lastChangeCount = pasteboard.changeCount
    }

    func start() {
        guard task == nil else { return }
        lastChangeCount = pasteboard.changeCount
        task = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.pollInterval, tolerance: .milliseconds(200))
                self?.poll()
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }

    func poll() {
        let count = pasteboard.changeCount
        guard count != lastChangeCount else { return }
        lastChangeCount = count
        // Nib's own writes (pasting from history) are not new copies.
        guard count != paste.lastWriteChangeCount else { return }

        let source = frontmost.frontmostBundleID
        guard !settings.isExcluded(source) else { return }
        guard let snapshot = PasteboardReader(settings: settings).read(pasteboard, sourceBundleID: source) else { return }

        store.add(snapshot)
        store.prune(limit: settings.historyLimit)
        events.post(.copied(sourceApp: source))
    }
}
