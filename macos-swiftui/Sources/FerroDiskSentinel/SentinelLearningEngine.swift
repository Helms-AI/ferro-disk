import FerroDiskAcp
import FerroDiskScanner
import Foundation

// MARK: - Self-Learning Proposals Contract (Hard Mandatory Approval Gate)

public enum SentinelProposalState: String, Codable, Sendable, Equatable, Hashable {
    case pendingApproval = "pending_approval"
    case approved
    case dismissed
}

public enum SentinelProposalEvidenceKind: String, Codable, Sendable, Equatable, Hashable {
    case recurringGrowthHotspot = "recurring_growth_hotspot"
    case inodeStorm = "inode_storm"
    case repeatedManualCleanup = "repeated_manual_cleanup"
    case uncoveredLowDiskContributor = "uncovered_low_disk_contributor"

    public var displayLabel: String {
        switch self {
        case .recurringGrowthHotspot: return "Recurring Growth Hotspot"
        case .inodeStorm: return "Inode Storm"
        case .repeatedManualCleanup: return "Repeated Manual Cleanup"
        case .uncoveredLowDiskContributor: return "Uncovered Disk Contributor"
        }
    }
}

public struct SentinelProposalEvidence: Codable, Sendable, Equatable {
    public let kind: SentinelProposalEvidenceKind
    public let summary: String
    public let observedCount: Int
    public let totalBytes: Int64
    public let totalInodes: Int64
    public let timestamps: [Date]
    public let sourcePaths: [String]

    public init(
        kind: SentinelProposalEvidenceKind,
        summary: String,
        observedCount: Int,
        totalBytes: Int64,
        totalInodes: Int64 = 0,
        timestamps: [Date],
        sourcePaths: [String]
    ) {
        self.kind = kind
        self.summary = summary
        self.observedCount = max(1, observedCount)
        self.totalBytes = max(0, totalBytes)
        self.totalInodes = max(0, totalInodes)
        self.timestamps = timestamps
        self.sourcePaths = sourcePaths
    }
}

public struct SentinelLearnedProposal: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public let patternSignature: String
    public var state: SentinelProposalState
    public let evidence: SentinelProposalEvidence
    public var draftProfile: SentinelJobProfile
    public let previewMatchCount: Int
    public let previewBytes: Int64
    public let previewBlockedCount: Int
    public let createdAt: Date
    public var updatedAt: Date

    public init(
        id: String,
        patternSignature: String,
        state: SentinelProposalState = .pendingApproval,
        evidence: SentinelProposalEvidence,
        draftProfile: SentinelJobProfile,
        previewMatchCount: Int = 0,
        previewBytes: Int64 = 0,
        previewBlockedCount: Int = 0,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.patternSignature = patternSignature
        self.state = state
        self.evidence = evidence
        self.draftProfile = draftProfile
        self.previewMatchCount = max(0, previewMatchCount)
        self.previewBytes = max(0, previewBytes)
        self.previewBlockedCount = max(0, previewBlockedCount)
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct SentinelUncoveredContributor: Codable, Sendable, Equatable {
    public let path: String
    public let label: String
    public let bytes: Int64
    public let observedCount: Int

    public init(path: String, label: String, bytes: Int64, observedCount: Int = 2) {
        self.path = path
        self.label = label
        self.bytes = max(0, bytes)
        self.observedCount = max(1, observedCount)
    }
}

public enum SentinelProposalError: Error, Equatable, Sendable, LocalizedError {
    case proposalNotFound(String)
    case proposalAlreadyResolved(String)

    public var errorDescription: String? {
        switch self {
        case .proposalNotFound(let id):
            return "Proposal '\(id)' was not found."
        case .proposalAlreadyResolved(let id):
            return "Proposal '\(id)' has already been approved or dismissed."
        }
    }
}

// MARK: - Approval-Gated Self-Learning Engine

/// Detects recurring disk pressure patterns across 4 on-device signals and drafts candidate profiles
/// strictly into `sentinel-proposals.json` (`state = "pending_approval"`).
/// NEVER creates or enables any `.toml` profile file until the user explicitly approves it.
public actor SentinelLearningEngine {
    public static let inodeStormThreshold: Int64 = 25_000
    public static let minGrowthHotspotDeltaBytes: Int64 = 500_000_000 // 500 MB

    private let proposalsURL: URL
    private let suppressedURL: URL
    private let profileStore: SentinelProfileStore
    private let memoryStore: MachineMemoryStore
    private let homeDirectory: String

    private var proposals: [SentinelLearnedProposal] = []
    private var suppressedSignatures: Set<String> = []
    private var loaded = false

    public init(
        proposalsURL: URL? = nil,
        suppressedURL: URL? = nil,
        profileStore: SentinelProfileStore = SentinelProfileStore(),
        memoryStore: MachineMemoryStore = MachineMemoryStore(),
        homeDirectory: String = NSHomeDirectory()
    ) {
        self.homeDirectory = homeDirectory
        let appSupport = SentinelProfileStore.defaultAppSupportDirectory(homeDirectory: homeDirectory)
        self.proposalsURL = proposalsURL ?? appSupport.appendingPathComponent("sentinel-proposals.json")
        self.suppressedURL = suppressedURL ?? appSupport.appendingPathComponent("sentinel-suppressed-patterns.json")
        self.profileStore = profileStore
        self.memoryStore = memoryStore
    }

    public func listProposals(stateFilter: SentinelProposalState? = nil) -> [SentinelLearnedProposal] {
        ensureLoaded()
        let filtered = stateFilter.map { st in proposals.filter { $0.state == st } } ?? proposals
        return filtered.sorted { $0.updatedAt > $1.updatedAt }
    }

    public func pendingCount() -> Int {
        ensureLoaded()
        return proposals.filter { $0.state == .pendingApproval }.count
    }

    /// Scans all 4 on-device signals and writes ONLY pending proposals to `sentinel-proposals.json`.
    /// Never writes into `~/.config/ferrodisk/sentinel/profiles/`.
    @discardableResult
    public func detectAndDraftProposals(
        anomalies: [SentinelVelocityAnomaly] = [],
        uncoveredContributors: [SentinelUncoveredContributor] = [],
        now: Date = Date()
    ) async -> [SentinelLearnedProposal] {
        ensureLoaded()

        let existingProfiles = profileStore.loadAll().profiles
        let memSnapshot = await memoryStore.snapshot()
        let hotspots = await memoryStore.computeGrowthHotspots(minDeltaBytes: Self.minGrowthHotspotDeltaBytes)
        let simulator = SentinelDryRunSimulator(
            homeDirectory: homeDirectory,
            memoryStore: memoryStore
        )

        var newlyDrafted: [SentinelLearnedProposal] = []

        // Signal 1: Recurring growth hotspots (MachineMemoryStore >= 2 samples)
        for hotspot in hotspots {
            let sig = Self.signature(kind: .recurringGrowthHotspot, path: hotspot.path)
            if await shouldSkipCandidate(path: hotspot.path, signature: sig, existingProfiles: existingProfiles) {
                continue
            }
            let draft = buildDraftProfile(
                path: hotspot.path,
                label: hotspot.label,
                kind: .recurringGrowthHotspot,
                bytes: hotspot.latestBytes,
                inodes: 0
            )
            let preview = await previewDraft(draft, simulator: simulator, now: now)
            let proposal = SentinelLearnedProposal(
                id: "prop_\(sig.prefix(12))",
                patternSignature: sig,
                state: .pendingApproval,
                evidence: SentinelProposalEvidence(
                    kind: .recurringGrowthHotspot,
                    summary: "\(hotspot.label) grew by \(FerroSystemDossier.formatBytes(hotspot.deltaBytes)) across repeated scans.",
                    observedCount: 2,
                    totalBytes: hotspot.latestBytes,
                    timestamps: [now],
                    sourcePaths: [hotspot.path]
                ),
                draftProfile: draft,
                previewMatchCount: preview.matches,
                previewBytes: preview.bytes,
                previewBlockedCount: preview.blocked,
                createdAt: now,
                updatedAt: now
            )
            proposals.append(proposal)
            newlyDrafted.append(proposal)
        }

        // Signal 2: Inode storms (+25k inodes in a subtree within 24h)
        for anomaly in anomalies where anomaly.deltaInodes >= Self.inodeStormThreshold {
            let sig = Self.signature(kind: .inodeStorm, path: anomaly.path)
            if await shouldSkipCandidate(path: anomaly.path, signature: sig, existingProfiles: existingProfiles) {
                continue
            }
            let draft = buildDraftProfile(
                path: anomaly.path,
                label: anomaly.label,
                kind: .inodeStorm,
                bytes: anomaly.deltaBytes,
                inodes: anomaly.deltaInodes
            )
            let preview = await previewDraft(draft, simulator: simulator, now: now)
            let proposal = SentinelLearnedProposal(
                id: "prop_\(sig.prefix(12))",
                patternSignature: sig,
                state: .pendingApproval,
                evidence: SentinelProposalEvidence(
                    kind: .inodeStorm,
                    summary: "\(anomaly.label) created +\(anomaly.deltaInodes) inodes in \(String(format: "%.1fh", anomaly.windowHours)).",
                    observedCount: 1,
                    totalBytes: anomaly.deltaBytes,
                    totalInodes: anomaly.deltaInodes,
                    timestamps: [anomaly.detectedAt],
                    sourcePaths: [anomaly.path]
                ),
                draftProfile: draft,
                previewMatchCount: preview.matches,
                previewBytes: preview.bytes,
                previewBlockedCount: preview.blocked,
                createdAt: now,
                updatedAt: now
            )
            proposals.append(proposal)
            newlyDrafted.append(proposal)
        }

        // Signal 3: Repeated manual cleanups (.preferClean confirmCount >= 2)
        for pref in memSnapshot.preferences where pref.sentiment == .preferClean && pref.confirmCount >= 2 {
            let sig = Self.signature(kind: .repeatedManualCleanup, path: pref.path)
            if await shouldSkipCandidate(path: pref.path, signature: sig, existingProfiles: existingProfiles) {
                continue
            }
            let draft = buildDraftProfile(
                path: pref.path,
                label: pref.label,
                kind: .repeatedManualCleanup,
                bytes: 0,
                inodes: 0
            )
            let preview = await previewDraft(draft, simulator: simulator, now: now)
            let proposal = SentinelLearnedProposal(
                id: "prop_\(sig.prefix(12))",
                patternSignature: sig,
                state: .pendingApproval,
                evidence: SentinelProposalEvidence(
                    kind: .repeatedManualCleanup,
                    summary: "You manually cleaned \(pref.label) \(pref.confirmCount) times.",
                    observedCount: pref.confirmCount,
                    totalBytes: preview.bytes,
                    timestamps: [pref.updatedAt],
                    sourcePaths: [pref.path]
                ),
                draftProfile: draft,
                previewMatchCount: preview.matches,
                previewBytes: preview.bytes,
                previewBlockedCount: preview.blocked,
                createdAt: now,
                updatedAt: now
            )
            proposals.append(proposal)
            newlyDrafted.append(proposal)
        }

        // Signal 4: Uncovered low-disk contributors (repeated high-byte folders not covered by any profile)
        for contributor in uncoveredContributors where contributor.observedCount >= 2 && contributor.bytes >= Self.minGrowthHotspotDeltaBytes {
            let sig = Self.signature(kind: .uncoveredLowDiskContributor, path: contributor.path)
            if await shouldSkipCandidate(path: contributor.path, signature: sig, existingProfiles: existingProfiles) {
                continue
            }
            let draft = buildDraftProfile(
                path: contributor.path,
                label: contributor.label,
                kind: .uncoveredLowDiskContributor,
                bytes: contributor.bytes,
                inodes: 0
            )
            let preview = await previewDraft(draft, simulator: simulator, now: now)
            let proposal = SentinelLearnedProposal(
                id: "prop_\(sig.prefix(12))",
                patternSignature: sig,
                state: .pendingApproval,
                evidence: SentinelProposalEvidence(
                    kind: .uncoveredLowDiskContributor,
                    summary: "\(contributor.label) repeatedly appeared as a top disk contributor (\(FerroSystemDossier.formatBytes(contributor.bytes))).",
                    observedCount: contributor.observedCount,
                    totalBytes: contributor.bytes,
                    timestamps: [now],
                    sourcePaths: [contributor.path]
                ),
                draftProfile: draft,
                previewMatchCount: preview.matches,
                previewBytes: preview.bytes,
                previewBlockedCount: preview.blocked,
                createdAt: now,
                updatedAt: now
            )
            proposals.append(proposal)
            newlyDrafted.append(proposal)
        }

        if !newlyDrafted.isEmpty {
            persistProposals()
        }
        return newlyDrafted
    }

    // MARK: - Explicit User Approval / Dismiss Actions

    /// Explicit user approval: writes `<id>.toml` (`origin = "learned_approved"`) to user profiles,
    /// keeping `mode = .observeOnly` unless the user explicitly opted into a different mode in `overrideProfile`.
    public func approveProposal(
        id: String,
        overrideProfile: SentinelJobProfile? = nil,
        enableImmediately: Bool = true,
        now: Date = Date()
    ) async throws -> SentinelJobProfile {
        ensureLoaded()
        guard let idx = proposals.firstIndex(where: { $0.id == id }) else {
            throw SentinelProposalError.proposalNotFound(id)
        }
        guard proposals[idx].state == .pendingApproval else {
            throw SentinelProposalError.proposalAlreadyResolved(id)
        }

        var approved = overrideProfile ?? proposals[idx].draftProfile
        approved.origin = .learnedApproved
        approved.enabled = enableImmediately
        if overrideProfile == nil {
            approved.mode = .observeOnly
        }

        _ = try profileStore.saveUserProfile(approved)
        proposals[idx].state = .approved
        proposals[idx].draftProfile = approved
        proposals[idx].updatedAt = now
        persistProposals()
        return approved
    }

    /// Explicit user dismissal: suppresses future proposals for the pattern signature, and optionally
    /// records `.keep` into `MachineMemoryStore` so Sentinel never suggests or touches it again.
    public func dismissProposal(
        id: String,
        markKeepInMemory: Bool = false,
        now: Date = Date()
    ) async throws {
        ensureLoaded()
        guard let idx = proposals.firstIndex(where: { $0.id == id }) else {
            throw SentinelProposalError.proposalNotFound(id)
        }
        proposals[idx].state = .dismissed
        proposals[idx].updatedAt = now
        suppressedSignatures.insert(proposals[idx].patternSignature)

        if markKeepInMemory {
            for path in proposals[idx].evidence.sourcePaths {
                let label = URL(fileURLWithPath: path).lastPathComponent
                _ = await memoryStore.recordDecision(
                    path: path,
                    label: label,
                    scope: "sentinel",
                    approved: false,
                    now: now
                )
            }
        }
        persistProposals()
        persistSuppressed()
    }

    // MARK: - Private Helpers

    private func shouldSkipCandidate(
        path: String,
        signature: String,
        existingProfiles: [SentinelJobProfile]
    ) async -> Bool {
        if suppressedSignatures.contains(signature) { return true }
        if proposals.contains(where: { $0.patternSignature == signature }) { return true }
        if await memoryStore.isSuppressedPath(path) { return true }

        // Never propose protected macOS paths or root/home directories.
        let std = URL(fileURLWithPath: path).standardizedFileURL.path
        let stdHome = URL(fileURLWithPath: homeDirectory).standardizedFileURL.path
        if std == "/" || std == stdHome || std == "/Applications" || std.hasPrefix("/System") || std.hasPrefix("/usr") {
            return true
        }

        // Skip if already covered by an existing profile's trigger glob.
        for profile in existingProfiles {
            for trigger in profile.triggers {
                if let glob = trigger.pathGlob,
                   SentinelGlobMatcher.matches(path: std, glob: glob, homeDirectory: homeDirectory)
                    // `folder/**` covers everything in the folder, so it covers the folder.
                    || SentinelGlobMatcher.matches(path: std + "/_", glob: glob, homeDirectory: homeDirectory) {
                    return true
                }
            }
        }
        return false
    }

    private func buildDraftProfile(
        path: String,
        label: String,
        kind: SentinelProposalEvidenceKind,
        bytes: Int64,
        inodes: Int64
    ) -> SentinelJobProfile {
        let std = URL(fileURLWithPath: path).standardizedFileURL.path
        let displayGlob: String
        let stdHome = URL(fileURLWithPath: homeDirectory).standardizedFileURL.path
        if std.hasPrefix(stdHome + "/") {
            displayGlob = "~" + String(std.dropFirst(stdHome.count)) + "/**"
        } else {
            displayGlob = std + "/**"
        }

        let slugBase = label.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .prefix(3)
            .joined(separator: "-")
        let id = "learned-\(slugBase.isEmpty ? "pattern" : slugBase)"
        let category: SentinelCategory = (kind == .inodeStorm) ? .tempInodes : .caches
        let trigger: SentinelTrigger
        if kind == .inodeStorm {
            trigger = SentinelTrigger(
                kind: .indexDelta,
                pathGlob: displayGlob,
                minInodeDelta: max(25_000, inodes / 2),
                windowHours: 24
            )
        } else {
            let growthMB = max(512, bytes / 2 / 1_048_576)
            trigger = SentinelTrigger(
                kind: .indexDelta,
                pathGlob: displayGlob,
                minGrowthMB: growthMB,
                windowHours: 24
            )
        }

        var draft = SentinelJobProfile(
            schemaVersion: 1,
            id: id,
            name: "Watch \(label)",
            description: "Learned from \(kind.displayLabel.lowercased()) on \(label).",
            category: category,
            enabled: false,         // HARD INVARIANT: always disabled until explicitly approved!
            priority: 60,
            mode: .observeOnly,     // HARD INVARIANT: always observe_only until explicitly changed!
            origin: .learnedApproved,
            triggers: [trigger],
            guards: SentinelGuards(
                minAgeHours: 72,
                requireGitCleanMerged: false,
                requireNoOpenHandles: true,
                requireOnAcPower: false,
                excludeGlobs: []
            ),
            action: SentinelAction(kind: .notifyOnly),
            budget: .default,
            configUi: []
        )
        draft.configUi = SentinelGenUiProfileBuilder.defaultConfigUi(for: draft)
        return draft
    }

    private func previewDraft(
        _ draft: SentinelJobProfile,
        simulator: SentinelDryRunSimulator,
        now: Date
    ) async -> (matches: Int, bytes: Int64, blocked: Int) {
        let sim = await simulator.simulate(
            profiles: [draft],
            globalMode: .observeOnly,
            includeDisabled: true,
            maxCandidatesPerProfile: 50,
            maxScanSeconds: 1.5,
            now: now
        )
        return (
            sim.outcome.matched.count,
            sim.outcome.totalMatchedBytes,
            sim.outcome.deadLetters.count
        )
    }

    private static func signature(kind: SentinelProposalEvidenceKind, path: String) -> String {
        let std = URL(fileURLWithPath: path).standardizedFileURL.path
        let input = "\(kind.rawValue)::\(std)"
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in input.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        return String(format: "%016llx", hash)
    }

    private func ensureLoaded() {
        guard !loaded else { return }
        loaded = true
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: proposalsURL),
           let decoded = try? decoder.decode([SentinelLearnedProposal].self, from: data) {
            proposals = decoded
        }
        if let data = try? Data(contentsOf: suppressedURL),
           let decoded = try? decoder.decode([String].self, from: data) {
            suppressedSignatures = Set(decoded)
        }
    }

    private func persistProposals() {
        try? FileManager.default.createDirectory(
            at: proposalsURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(proposals) {
            try? data.write(to: proposalsURL, options: .atomic)
        }
    }

    private func persistSuppressed() {
        try? FileManager.default.createDirectory(
            at: suppressedURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(Array(suppressedSignatures).sorted()) {
            try? data.write(to: suppressedURL, options: .atomic)
        }
    }
}
