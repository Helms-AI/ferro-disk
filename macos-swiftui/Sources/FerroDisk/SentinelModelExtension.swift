import AppKit
import FerroDiskAcp
import FerroDiskScanner
import FerroDiskSentinel
import Foundation
import UniformTypeIdentifiers

// MARK: - FerroAppModel Sentinel Controller Extension

extension FerroAppModel {
    func refreshSentinelState() {
        sentinelRefreshTask?.cancel()
        isSentinelRefreshing = true
        refreshFullDiskAccessStatus()

        let store = sentinelProfileStore
        let observer = sentinelObserver
        let ipc = sentinelIpcClient
        let learning = sentinelLearningEngine

        sentinelRefreshTask = Task { [weak self] in
            guard let self else { return }
            let controller = SentinelServiceController(profileStore: store)
            let config = store.loadConfig()
            let serviceStatus = controller.status()
            let loadResult = store.loadAll()
            let events = SentinelEventLogStore.readRecentEvents(limit: 200)
            let proposals = await learning.listProposals()
            let obsReport = await observer.observeLiveIndex()
            let daemonStatus: SentinelDaemonStatus? = try? await ipc.call(method: "sentinel.status")

            guard !Task.isCancelled else { return }
            self.sentinelConfig = config
            self.sentinelServiceStatus = serviceStatus
            self.sentinelProfiles = loadResult.profiles
            self.sentinelRejectedFiles = loadResult.rejectedFiles
            self.sentinelProposals = proposals
            self.sentinelEvents = events
            self.sentinelHeadroom = daemonStatus?.headroom ?? obsReport.headroom
            self.sentinelAnomalies = (daemonStatus?.recentAnomalies.isEmpty == false)
                ? (daemonStatus?.recentAnomalies ?? obsReport.anomalies)
                : obsReport.anomalies
            self.sentinelDaemonStatus = daemonStatus
            self.isSentinelRefreshing = false
        }
    }

    func setSentinelEnabled(_ enabled: Bool) {
        let store = sentinelProfileStore
        let ipc = sentinelIpcClient
        Task { [weak self] in
            guard let self else { return }
            let controller = SentinelServiceController(profileStore: store)
            do {
                let nextStatus: SentinelServiceRegistrationStatus
                if enabled {
                    nextStatus = try controller.enable()
                } else {
                    nextStatus = try await controller.disable()
                }
                self.sentinelConfig = store.loadConfig()
                self.sentinelServiceStatus = nextStatus
                self.sendCommand(["op": "toggle", "id": "sentinel_enabled"])

                if enabled {
                    if nextStatus == .requiresApproval {
                        self.showToast("Sentinel enabled — approve FerroDisk in System Settings → Login Items.")
                    } else if nextStatus == .notFound {
                        self.showToast("Sentinel enabled in config (Observe & Alert); run ./install.sh to bundle Login Item.")
                    } else {
                        self.showToast("Sentinel enabled in \(self.sentinelConfig.globalMode.displayLabel) mode.")
                    }
                    let _: [String: String]? = try? await ipc.call(method: "sentinel.reload")
                } else {
                    self.sentinelDaemonStatus = nil
                    self.showToast("Sentinel turned off. All profiles, proposals, and logs were preserved.")
                }
                self.refreshSentinelState()
            } catch {
                // Keep config updated cleanly even when running unpackaged via `swift run` (SMAppService requires .app bundle).
                var fallback = store.loadConfig()
                fallback.isEnabled = enabled
                try? store.saveConfig(fallback)
                self.sentinelConfig = fallback
                self.sentinelServiceStatus = controller.status()
                self.showToast(
                    enabled
                        ? "Sentinel config enabled (\(fallback.globalMode.displayLabel)); Login Item registration requires signed FerroDisk.app."
                        : "Sentinel disabled."
                )
            }
        }
    }

    func setSentinelGlobalMode(_ mode: SentinelGlobalMode) {
        var updated = sentinelConfig
        updated.globalMode = mode
        do {
            try sentinelProfileStore.saveConfig(updated)
            sentinelConfig = updated
            sendCommand(["op": "select", "id": "pk_sentinel_mode", "value": mode.rawValue])
            let ipc = sentinelIpcClient
            Task {
                let _: [String: String]? = try? await ipc.call(method: "sentinel.reload")
            }
            showToast("Sentinel mode set to \(mode.displayLabel).")
        } catch {
            showToast("Could not save Sentinel mode: \(error.localizedDescription)")
        }
    }

    func runSentinelSimulation(profileIds: [String]? = nil) {
        sentinelSimulationTask?.cancel()
        isSentinelSimulating = true

        let selectedProfiles: [SentinelJobProfile]
        let includeDisabled: Bool
        if let profileIds, !profileIds.isEmpty {
            let idSet = Set(profileIds)
            selectedProfiles = sentinelProfiles.filter { idSet.contains($0.id) }
            includeDisabled = true
        } else {
            selectedProfiles = sentinelProfiles
            includeDisabled = false
        }
        let globalMode = sentinelConfig.globalMode

        sentinelSimulationTask = Task { [weak self] in
            guard let self else { return }
            let simulator = SentinelDryRunSimulator()
            let summary = await simulator.simulate(
                profiles: selectedProfiles,
                globalMode: globalMode,
                includeDisabled: includeDisabled
            )
            guard !Task.isCancelled else { return }
            self.sentinelLastSimulation = summary
            self.sentinelEvents = SentinelEventLogStore.readRecentEvents(limit: 200)
            self.isSentinelSimulating = false
            let matchCount = summary.outcome.matched.count
            let bytesLabel = self.formatBytes(summary.outcome.totalMatchedBytes)
            let blockedCount = summary.outcome.deadLetters.count
            self.showToast("Dry-run complete: \(matchCount) match\(matchCount == 1 ? "" : "es") (\(bytesLabel)), \(blockedCount) blocked.")
        }
    }

    func toggleSentinelProfileEnabled(_ profile: SentinelJobProfile) {
        var updated = profile
        updated.enabled.toggle()
        if updated.origin == .bundled {
            updated.origin = .user
        }
        saveSentinelProfile(updated, toastMessage: "\(updated.name) \(updated.enabled ? "enabled" : "paused").")
    }

    func saveSentinelProfile(_ profile: SentinelJobProfile, toastMessage: String? = nil) {
        do {
            _ = try sentinelProfileStore.saveUserProfile(profile)
            let ipc = sentinelIpcClient
            Task {
                let _: [String: String]? = try? await ipc.call(method: "sentinel.reload")
            }
            refreshSentinelState()
            showToast(toastMessage ?? "Saved Sentinel profile '\(profile.name)'.")
        } catch {
            showToast("Profile rejected: \(error.localizedDescription)")
        }
    }

    func duplicateSentinelProfile(_ profile: SentinelJobProfile) {
        let existingIds = Set(sentinelProfiles.map(\.id))
        var suffix = 2
        var candidateId = "\(profile.id)-copy"
        while existingIds.contains(candidateId) {
            candidateId = "\(profile.id)-copy-\(suffix)"
            suffix += 1
        }
        var copy = profile
        copy.id = candidateId
        copy.name = "\(profile.name) Copy"
        copy.origin = .user
        copy.mode = .observeOnly
        copy.enabled = false
        saveSentinelProfile(copy, toastMessage: "Duplicated '\(profile.name)' as \(candidateId) (Observe & Alert).")
    }

    func deleteSentinelProfile(_ profile: SentinelJobProfile) {
        do {
            let deleted = try sentinelProfileStore.deleteUserProfile(id: profile.id)
            let ipc = sentinelIpcClient
            Task {
                let _: [String: String]? = try? await ipc.call(method: "sentinel.reload")
            }
            refreshSentinelState()
            if deleted {
                showToast("Removed user profile '\(profile.name)'.")
            } else {
                showToast("Starter templates are read-only; toggle '\(profile.name)' off instead.")
            }
        } catch {
            showToast("Could not remove profile: \(error.localizedDescription)")
        }
    }

    func cloneStarterProfileToUser(_ template: SentinelJobProfile) {
        var copy = template
        copy.origin = .user
        copy.mode = .observeOnly
        copy.enabled = true
        saveSentinelProfile(copy, toastMessage: "Added starter profile '\(template.name)' in Observe & Alert mode.")
    }

    func importSentinelProfileFromFile() {
        let panel = NSOpenPanel()
        panel.title = "Import Sentinel Profile (.toml)"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if let tomlType = UTType(filenameExtension: "toml") {
            panel.allowedContentTypes = [tomlType, .plainText]
        } else {
            panel.allowedContentTypes = [.plainText]
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let raw = try String(contentsOf: url, encoding: .utf8)
            var parsed = try SentinelTomlCodec.decode(raw, defaultOrigin: .user)
            parsed.origin = .user
            saveSentinelProfile(parsed, toastMessage: "Imported validated profile '\(parsed.name)'.")
        } catch {
            showToast("Import rejected (fail-closed): \(error.localizedDescription)")
        }
    }

    func scanForSentinelProposals() {
        sentinelProposalScanTask?.cancel()
        isSentinelScanningProposals = true

        let learning = sentinelLearningEngine
        let anomalies = sentinelAnomalies
        let uncovered: [SentinelUncoveredContributor] = largeFiles.prefix(20).map { item in
            let parent = URL(fileURLWithPath: item.path).deletingLastPathComponent().path
            return SentinelUncoveredContributor(
                path: parent,
                label: URL(fileURLWithPath: parent).lastPathComponent,
                bytes: item.bytes,
                observedCount: 2
            )
        }

        sentinelProposalScanTask = Task { [weak self] in
            guard let self else { return }
            let drafted = await learning.detectAndDraftProposals(
                anomalies: anomalies,
                uncoveredContributors: uncovered
            )
            let updated = await learning.listProposals()
            guard !Task.isCancelled else { return }
            self.sentinelProposals = updated
            self.isSentinelScanningProposals = false
            if drafted.isEmpty {
                self.showToast("Pattern scan finished — no new uncovered hotspots found.")
            } else {
                self.showToast("Drafted \(drafted.count) pending proposal\(drafted.count == 1 ? "" : "s") for your review.")
            }
        }
    }

    func approveSentinelProposal(
        _ proposal: SentinelLearnedProposal,
        overrideProfile: SentinelJobProfile? = nil
    ) {
        let learning = sentinelLearningEngine
        let ipc = sentinelIpcClient
        Task { [weak self] in
            guard let self else { return }
            do {
                let approved = try await learning.approveProposal(
                    id: proposal.id,
                    overrideProfile: overrideProfile,
                    enableImmediately: true
                )
                let _: [String: String]? = try? await ipc.call(method: "sentinel.reload")
                self.refreshSentinelState()
                self.showToast("Approved '\(approved.name)' in \(approved.mode.displayLabel) mode.")
            } catch {
                self.showToast("Approval failed: \(error.localizedDescription)")
            }
        }
    }

    func dismissSentinelProposal(_ proposal: SentinelLearnedProposal, markKeep: Bool) {
        let learning = sentinelLearningEngine
        Task { [weak self] in
            guard let self else { return }
            do {
                try await learning.dismissProposal(id: proposal.id, markKeepInMemory: markKeep)
                self.refreshSentinelState()
                self.showToast(
                    markKeep
                        ? "Dismissed proposal and marked path as Keep in Machine Memory."
                        : "Dismissed proposal — pattern suppressed."
                )
            } catch {
                self.showToast("Dismiss failed: \(error.localizedDescription)")
            }
        }
    }

    func markSentinelPathKeep(_ path: String) {
        let label = URL(fileURLWithPath: path).lastPathComponent
        recordMemoryDecision(
            path: path,
            label: label.isEmpty ? path : label,
            scope: "sentinel",
            approved: false,
            isProtected: FerroSafetyPolicy.blockReason(for: path) != nil
        )
        showToast("Marked '\(label.isEmpty ? path : label)' as Keep — Sentinel will never touch it.")
    }

    func investigateAnomalyWithAi(_ anomaly: SentinelVelocityAnomaly) {
        navigate("ai_core")
        let prompt = "Investigate the Sentinel growth anomaly at \(anomaly.path): \(anomaly.summary). Explain what owns these files and recommend safe cleanup options without deleting anything automatically."
        submitAiPrompt(prompt)
    }

    func openSentinelLoginItemsSettings() {
        NSWorkspace.shared.open(SentinelServiceController.loginItemsSettingsURL)
    }

    func openFullDiskAccessSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }

    func revealSentinelPathInFinder(_ path: String) {
        let fm = FileManager.default
        if fm.fileExists(atPath: path) {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
            return
        }
        let trashURL = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".Trash", isDirectory: true)
        let leaf = URL(fileURLWithPath: path).lastPathComponent
        let trashedCandidate = trashURL.appendingPathComponent(leaf)
        if fm.fileExists(atPath: trashedCandidate.path) {
            NSWorkspace.shared.activateFileViewerSelecting([trashedCandidate])
        } else {
            NSWorkspace.shared.open(trashURL)
        }
    }

    func makeSentinelGenUiBuilder() -> SentinelGenUiProfileBuilder {
        let port: (any SentinelAiCompletionPort)?
        if aiUseLocalCli,
           let probed = availableAiProviders.first(where: { $0.id == selectedAiAgent && $0.isAvailable && $0.descriptor.transport != .localTelemetry })
            ?? availableAiProviders.first(where: { $0.isAvailable && $0.descriptor.transport != .localTelemetry }) {
            port = AcpSentinelCompletionAdapter(probedProvider: probed)
        } else {
            port = nil
        }
        return SentinelGenUiProfileBuilder(aiCompletionPort: port)
    }

    var sentinelDaemonStatusLine: String {
        let rev = sentinelDaemonStatus?.indexRevision ?? bootIndexStats?.revision ?? 0
        if let status = sentinelDaemonStatus {
            let rssMB = Double(status.rssBytes) / 1_048_576.0
            let cpuStr = String(format: "%.1f%%", status.cpuPercent)
            let rssStr = String(format: "%.1f MB", rssMB)
            let pauseNote = status.pausedReason.map { " · Paused (\($0))" } ?? ""
            return "PID \(status.pid) · \(cpuStr) CPU · \(rssStr) · root.ferroidx rev #\(rev)\(pauseNote)"
        }
        if sentinelConfig.isEnabled {
            switch sentinelServiceStatus {
            case .requiresApproval:
                return "Waiting for Login Items approval · root.ferroidx rev #\(rev)"
            case .notFound:
                return "In-app watch active (bundle app for background daemon) · root.ferroidx rev #\(rev)"
            case .enabled:
                return "Login Item active · root.ferroidx rev #\(rev)"
            case .notRegistered:
                return "Background agent not registered · root.ferroidx rev #\(rev)"
            }
        }
        return "Sentinel Off · \(sentinelProfiles.count) profile\(sentinelProfiles.count == 1 ? "" : "s") ready · root.ferroidx rev #\(rev)"
    }
}
