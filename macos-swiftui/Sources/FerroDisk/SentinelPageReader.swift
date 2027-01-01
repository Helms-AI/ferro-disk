import FerroDiskScanner
import FerroDiskIndexing
import FerroDiskSentinel
import Foundation

struct SentinelServiceSnapshot: Sendable {
    let config: SentinelConfig
    let status: SentinelServiceRegistrationStatus
}

enum SentinelSection: CaseIterable, Sendable {
    case service, daemon, headroom, profiles, events, proposals, anomalies
}

struct SentinelPageState {
    var updated: [SentinelSection: Date] = [:]
    var failed: Set<SentinelSection> = []
    var pending: Set<SentinelSection> = []
    var completedAt: Date?
    var revision: UInt64?

    func hasValue(_ section: SentinelSection) -> Bool { updated[section] != nil }

    func ready(_ section: SentinelSection) -> Bool {
        hasValue(section) && !pending.contains(section) && !failed.contains(section)
    }

    func note(_ section: SentinelSection) -> String? {
        guard !ready(section) else { return nil }
        let message = failed.contains(section) ? "Unavailable" : hasValue(section) ? "Refreshing…" : "Checking…"
        guard let date = updated[section] else { return message }
        return "\(message) · Last updated \(date.formatted(date: .omitted, time: .standard))"
    }

    mutating func received(_ section: SentinelSection, success: Bool) {
        pending.remove(section)
        if success {
            updated[section] = Date()
            failed.remove(section)
        } else {
            failed.insert(section)
        }
    }
}

/// Individual reads complete independently. Nil means unavailable, including a failed decode.
struct SentinelPageReader: Sendable {
    let service: @Sendable () async -> SentinelServiceSnapshot?
    let headroom: @Sendable () async -> SentinelHeadroomStatus?
    let daemon: @Sendable () async -> SentinelDaemonStatus?
    let profiles: @Sendable () async -> SentinelProfileLoadResult?
    let events: @Sendable () async -> [SentinelEventRecord]?
    let proposals: @Sendable () async -> [SentinelLearnedProposal]?
    let anomalies: @Sendable () async -> [SentinelVelocityAnomaly]?

    static func live(
        store: SentinelProfileStore, observer: Task<SentinelObserver, Never>, ipc: SentinelIpcClient, learning: SentinelLearningEngine
    ) -> Self {
        Self(
            service: {
                guard let config = try? store.readConfig() else { return nil }
                return SentinelServiceSnapshot(config: config, status: SentinelServiceController(profileStore: store).status())
            },
            headroom: { await observer.value.readHeadroom() },
            daemon: { try? await ipc.call(method: "sentinel.status") },
            profiles: { store.loadAll() },
            events: { try? SentinelEventLogStore.loadRecentEvents() },
            proposals: { await learning.listProposals() },
            anomalies: { await observer.value.appAnomalies(using: DiskIndexAccess.shared) }
        )
    }
}

extension FerroAppModel {
    var sentinelCanEdit: Bool {
        !isSentinelRefreshing && sentinelPage.completedAt != nil && sentinelPage.ready(.service)
    }

    var sentinelProtectionLabel: String {
        guard sentinelPage.ready(.service) else {
            return sentinelPage.failed.contains(.service) ? "Unavailable" : "Checking…"
        }
        if !sentinelConfig.isEnabled { return "Off" }
        if sentinelServiceStatus == .requiresApproval { return "Approval Needed" }
        if sentinelPage.pending.contains(.daemon) { return "Checking…" }
        guard sentinelPage.ready(.daemon), let daemon = sentinelDaemonStatus else { return "Unconfirmed" }
        return !daemon.isEnabled || daemon.pausedReason != nil ? "Paused" : "Protected"
    }

    func refreshSentinelIfNeeded() {
        guard !isSentinelRefreshing else { return }
        if let date = sentinelPage.completedAt, Date().timeIntervalSince(date) < 10,
           sentinelPage.revision == bootIndexStats?.revision { return }
        refreshSentinelState()
    }

    func refreshSentinelState() {
        guard !isSentinelRefreshing else { return }
        isSentinelRefreshing = true
        sentinelPage.pending = Set(SentinelSection.allCases)
        sentinelPage.failed.removeAll()
        sentinelPage.revision = bootIndexStats?.revision
        _ = refreshFullDiskAccessStatus()
        let reader = sentinelReader ?? .live(
            store: sentinelProfileStore, observer: sentinelObserver, ipc: sentinelIpcClient, learning: sentinelLearningEngine)
        sentinelRefreshTask = Task { [weak self] in
            guard let self else { return }
            await withTaskGroup(of: SentinelUpdate.self) { group in
                group.addTask { .service(await reader.service()) }
                group.addTask { .headroom(await reader.headroom()) }
                group.addTask { .profiles(await reader.profiles()) }
                group.addTask { .events(await reader.events()) }
                group.addTask { .proposals(await reader.proposals()) }
                group.addTask { .daemon(await reader.daemon()) }
                group.addTask { .anomalies(await reader.anomalies()) }
                for await update in group {
                    guard !Task.isCancelled else { return }
                    self.receive(update)
                }
            }
            if Task.isCancelled {
                self.sentinelPage.failed.formUnion(self.sentinelPage.pending)
                self.sentinelPage.pending.removeAll()
                self.sentinelPage.completedAt = nil
            } else {
                self.sentinelPage.completedAt = Date()
            }
            self.isSentinelRefreshing = false
            self.sentinelRefreshTask = nil
        }
    }

    private enum SentinelUpdate: Sendable {
        case service(SentinelServiceSnapshot?)
        case headroom(SentinelHeadroomStatus?)
        case profiles(SentinelProfileLoadResult?)
        case events([SentinelEventRecord]?)
        case proposals([SentinelLearnedProposal]?)
        case daemon(SentinelDaemonStatus?)
        case anomalies([SentinelVelocityAnomaly]?)
    }

    private func receive(_ update: SentinelUpdate) {
        switch update {
        case .service(let service):
            sentinelPage.received(.service, success: service != nil)
            if let service {
                sentinelConfig = service.config
                sentinelServiceStatus = service.status
            }
        case .headroom(let value):
            sentinelPage.received(.headroom, success: (value?.totalBytes ?? 0) > 0)
            if let value, value.totalBytes > 0 { sentinelHeadroom = value }
        case .profiles(let profiles):
            sentinelPage.received(.profiles, success: profiles != nil)
            if let profiles {
                sentinelProfiles = profiles.profiles
                sentinelRejectedFiles = profiles.rejectedFiles
            }
        case .events(let events):
            sentinelPage.received(.events, success: events != nil)
            if let events { sentinelEvents = events }
        case .proposals(let proposals):
            sentinelPage.received(.proposals, success: proposals != nil)
            if let proposals { sentinelProposals = proposals }
        case .daemon(let status):
            sentinelPage.received(.daemon, success: status != nil)
            sentinelDaemonStatus = status
            if let status, status.indexRevision > 0,
               !status.recentAnomalies.isEmpty || sentinelPage.failed.contains(.anomalies) {
                sentinelPage.received(.anomalies, success: true)
                sentinelAnomalies = status.recentAnomalies
            }
        case .anomalies(let anomalies):
            if sentinelPage.ready(.daemon), let status = sentinelDaemonStatus, status.indexRevision > 0,
               !status.recentAnomalies.isEmpty || anomalies == nil {
                sentinelPage.received(.anomalies, success: true)
                sentinelAnomalies = status.recentAnomalies
            } else {
                sentinelPage.received(.anomalies, success: anomalies != nil)
                if let anomalies { sentinelAnomalies = anomalies }
            }
        }
    }
}
