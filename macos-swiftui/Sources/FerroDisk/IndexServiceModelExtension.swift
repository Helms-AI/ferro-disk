import AppKit
import FerroDiskIndexing
import FerroDiskScanner
import FerroDiskSentinel
import Foundation
import SwiftUI

/// Settings controls for the background index service.
extension FerroAppModel {
    private static let indexServiceBackend = LiveSMAppServiceBackend(plistName: DiskIndexAccess.servicePlistName)

    func refreshIndexService() async {
        await DiskIndexAccess.shared.refresh()
        indexServiceRegistration = Self.indexServiceBackend.currentStatus()
        indexServiceStatus = await DiskIndexAccess.shared.serviceStatus
    }

    func toggleIndexService() {
        let turnOff = indexServiceRegistration.isOn
        Task {
            do {
                if turnOff { try await Self.indexServiceBackend.unregister() } else { try Self.indexServiceBackend.register() }
            } catch {
                showToast("Could not change background indexing: \(error.localizedDescription)")
            }
            await refreshIndexService()
        }
    }

    func toggleIndexServicePause() {
        let resume = indexServiceStatus?.state == .paused
        Task {
            do {
                if resume { try await DiskIndexAccess.shared.resumeService() } else { try await DiskIndexAccess.shared.pauseService() }
            } catch {
                showToast("The index service did not respond: \(error.localizedDescription)")
            }
            await refreshIndexService()
        }
    }
}

private extension SentinelServiceRegistrationStatus {
    var isOn: Bool { self == .enabled || self == .requiresApproval }
}

/// The background indexing switch in Settings, with the one step it needs next.
struct BackgroundIndexingRow: View {
    @Environment(\.uiTheme) private var theme
    let registration: SentinelServiceRegistrationStatus
    let state: IndexServiceState?
    let toggle: () -> Void
    let togglePause: () -> Void
    let openLoginItems: () -> Void
    let openDiskAccess: () -> Void

    private var detail: String {
        switch registration {
        case .notRegistered: return "Off. The index updates only while FerroDisk is open."
        case .notFound: return "Not available in this copy of FerroDisk."
        case .requiresApproval: return "Allow FerroDisk in Login Items to start it."
        case .enabled: break
        }
        switch state {
        case nil: return "On, but not responding. FerroDisk indexes while it is open."
        case .needsFullDiskAccess: return "Turn on Full Disk Access for ferrodisk-indexer."
        case .indexing: return "On. The index stays current when FerroDisk is closed."
        case .paused: return "Paused. The index is not being updated."
        case .waitingForApp: return "Taking over from FerroDisk."
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Background Indexing")
                    .font(theme.bodyFont(12, weight: .medium))
                    .foregroundStyle(theme.textPrimary)
                Text(detail)
                    .font(theme.bodyFont(11))
                    .foregroundStyle(theme.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if registration == .requiresApproval {
                SecondaryActionButton(title: "Login Items", icon: "arrow.up.right", action: openLoginItems)
            } else if registration == .enabled, state == .needsFullDiskAccess {
                SecondaryActionButton(title: "System Settings", icon: "arrow.up.right", action: openDiskAccess)
            } else if registration == .enabled, state == .indexing || state == .paused {
                SecondaryActionButton(title: state == .paused ? "Resume" : "Pause", action: togglePause)
            }
            ThemedSwitch(
                isOn: registration.isOn,
                disabled: registration == .notFound,
                accessibilityLabel: "Keep indexing when FerroDisk is closed",
                action: toggle
            )
        }
    }
}
