import os

@MainActor
final class PagePerformance {
    enum Page: String {
        case largeFiles = "Large Files", duplicates = "Duplicates", playbooks = "Playbooks"
        case cleanup = "Deep Cleanup", sunburst = "Disk Sunburst"
        case processes = "Processes", apps = "Apps", startup = "Startup", health = "Health"
        case sentinel = "Sentinel"
        case overview = "Sentinel Overview", profiles = "Sentinel Profiles", proposals = "Sentinel Proposals"
        case events = "Sentinel Activity", history = "History", ai = "AI", settings = "Settings", other = "Other"

        // Only fixed display names reach the logging boundary.
        init(screen: String) {
            self = switch screen {
            case "storage_cleanup": .cleanup
            case "storage_sunburst": .sunburst
            case "files_large": .largeFiles
            case "files_duplicates": .duplicates
            case "system_processes": .processes
            case "system_apps": .apps
            case "system_startup": .startup
            case "system_health": .health
            case "sentinel_overview": .overview
            case "sentinel_profiles": .profiles
            case "sentinel_proposals": .proposals
            case "sentinel_playbooks": .playbooks
            case "sentinel_activity": .events
            case "activity_history": .history
            case "ai_core": .ai
            case "settings": .settings
            default: .other
            }
        }
    }

    enum Phase: String {
        case lookup = "Index lookup"
        case walk = "Directory walk"
        case compare = "Compare indexed candidates"
    }

    enum Outcome: String {
        case selected = "Completed on selected page"
        case inactive = "Completed on inactive page"
        case cancelled = "Cancellation requested"
        case replaced = "Superseded"
        case failed = "Failed"
    }

    enum Event: Equatable {
        case requested(Page), appeared(Page), selectionChanged(Page)
        case started(Page), phase(Page, Phase), ended(Page, Outcome)
    }

    private let signposter = OSSignposter(subsystem: "ai.helms.ferrodisk", category: "Page performance")
    private var running: [Page: OSSignpostIntervalState] = [:]
    private let record: ((Event) -> Void)?

    init(record: ((Event) -> Void)? = nil) { self.record = record }

    func request(_ screen: String) {
        let page = Page(screen: screen)
        signposter.emitEvent("Navigation requested", "\(page.rawValue, privacy: .public)")
        record?(.requested(page))
    }

    // A SwiftUI lifecycle callback can precede frame presentation.
    func appear(_ screen: String) {
        let page = Page(screen: screen)
        signposter.emitEvent("SwiftUI content appeared", "\(page.rawValue, privacy: .public)")
        record?(.appeared(page))
    }

    func selectionChanged(_ screen: String) {
        let page = Page(screen: screen)
        signposter.emitEvent("SwiftUI selection changed", "\(page.rawValue, privacy: .public)")
        record?(.selectionChanged(page))
    }

    func start(_ page: Page) {
        end(page, .replaced)
        running[page] = signposter.beginInterval("Page scan", id: signposter.makeSignpostID(),
                                                "\(page.rawValue, privacy: .public)")
        record?(.started(page))
    }

    func phase(_ page: Page, _ stage: Phase) {
        guard !Task.isCancelled, running[page] != nil else { return }
        signposter.emitEvent("Scan phase", "\(page.rawValue, privacy: .public) · \(stage.rawValue, privacy: .public)")
        record?(.phase(page, stage))
    }

    func complete(_ page: Page, selected: String) {
        let current = Page(screen: selected)
        switch current {
        case .overview, .profiles, .proposals, .playbooks, .events:
            end(page, page == .sentinel || page == current ? .selected : .inactive)
        default:
            end(page, page == current ? .selected : .inactive)
        }
    }

    func end(_ page: Page, _ outcome: Outcome) {
        guard let state = running.removeValue(forKey: page) else { return }
        signposter.endInterval("Page scan", state,
                               "\(page.rawValue, privacy: .public) · \(outcome.rawValue, privacy: .public)")
        record?(.ended(page, outcome))
    }

    func cancelAll() {
        for page in Array(running.keys) { end(page, .cancelled) }
    }
}
