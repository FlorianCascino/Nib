import Foundation

/// Decides which notifications a new overview brings, so each one is posted once and
/// nothing that already existed at the first poll is announced.
nonisolated struct ProjectOfficeTracker: Sendable {
    enum Notice: Equatable, Sendable {
        case waiting(title: String, detail: String?)
        case finished(title: String, detail: String?)
    }

    private var seenWaiting: Set<String> = []
    /// Run id and status of each project's last run, as last seen.
    private var lastRuns: [String: ProjectOfficeLastRun] = [:]
    private var hasSeeded = false

    mutating func update(with overview: ProjectOfficeOverview) -> [Notice] {
        var notices: [Notice] = []
        for item in overview.waiting where !seenWaiting.contains(item.id) {
            seenWaiting.insert(item.id)
            if hasSeeded {
                notices.append(.waiting(title: "\(item.projectName): \(item.title)", detail: item.note))
            }
        }
        for project in overview.projects {
            let now = project.lastRun ?? project.run.map { ProjectOfficeLastRun(id: $0.id, status: "active", task: $0.task) }
            defer { lastRuns[project.id] = now }
            guard hasSeeded, let now, now.status == "finished",
                  let before = lastRuns[project.id], before.id == now.id, before.status != "finished" else { continue }
            notices.append(.finished(title: "\(project.name) is done", detail: now.task))
        }
        hasSeeded = true
        return notices
    }
}

/// What the notch shows for Project Office: nothing while it merely runs.
enum ProjectOfficeNotch {
    static let workingWindow: TimeInterval = 30 * 60

    static func status(for overview: ProjectOfficeOverview?, now: Date = .now) -> NotchStatus? {
        guard let overview else { return nil }
        let active = overview.projects.compactMap { project in project.run.map { (project, $0) } }
        if let (project, _) = active.first(where: { !$0.1.failed.isEmpty }) {
            return NotchStatus(id: "projectOffice.status", tone: .critical,
                               label: "Project Office: a step failed in \(project.name)", moduleID: "projectOffice")
        }
        if let waiting = overview.waiting.first {
            let more = overview.waiting.count > 1 ? " (+\(overview.waiting.count - 1))" : ""
            return NotchStatus(id: "projectOffice.status", tone: .attention,
                               label: "Project Office waits for you: \(waiting.title)\(more)", moduleID: "projectOffice")
        }
        if let (project, run) = working(in: overview, now: now) {
            return NotchStatus(id: "projectOffice.status", tone: .busy,
                               label: "Project Office working: \(project.name), \(run.done) of \(run.total)",
                               pulses: true, moduleID: "projectOffice", activity: .working)
        }
        return nil
    }

    /// An active run with a step in progress that moved in the last 30 minutes.
    static func working(in overview: ProjectOfficeOverview, now: Date = .now) -> (ProjectOfficeProject, ProjectOfficeRun)? {
        for project in overview.projects {
            guard let run = project.run, !run.current.isEmpty else { continue }
            if let updated = run.updatedAt, now.timeIntervalSince(updated) < workingWindow { return (project, run) }
        }
        return nil
    }
}
