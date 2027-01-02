import Foundation

enum CleanupState: Equatable, Sendable {
    case idle
    case scanning(Double)
    case ready(skipped: Int)
    case applying
    case failed
}

struct CleanupConfirmation: Equatable, Sendable {
    let generation: Int
    let volume: String
    let dryRun: Bool
    let paths: [String]
    let identities: [String: FileIdentity]
    let bytes: [String: Int64]
    var totalBytes: Int64 { bytes.values.reduce(0, +) }
}

struct CleanupSurvey: Sendable {
    let strata: [StrataScanResult]
    let targets: [String: [CleanupTargetItem]]
    let identities: [String: FileIdentity]
    let skippedCount: Int

    private struct Category {
        let id: String
        let icon: String
        let title: String
        let subtitle: String
    }

    private static let categories = [
        Category(id: "dev_caches", icon: "wrench.and.screwdriver", title: "Developer & Build Caches",
                 subtitle: "Xcode, CoreSimulator, Cargo, Homebrew and package caches"),
        Category(id: "sys_caches", icon: "square.stack.3d.up", title: "System & App Caches",
                 subtitle: "User application and browser caches"),
        Category(id: "logs", icon: "doc.text.magnifyingglass", title: "Diagnostic & Crash Logs",
                 subtitle: "Application logs and crash reports"),
        Category(id: "trash", icon: "tray.full", title: "Downloaded Installers",
                 subtitle: "Installers and archives in Downloads"),
    ]

    private struct Measurement: Sendable {
        let item: CleanupTargetItem
        let identity: FileIdentity
    }

    /// Category totals and the preview share a single bounded traversal of disjoint roots.
    static func scan(
        home: String = NSHomeDirectory(),
        rules: [CleanupRuleDescriptor],
        maxConcurrency: Int,
        onProgress: @Sendable (Double) async -> Void = { _ in }
    ) async throws -> CleanupSurvey {
        let limit = max(1, min(maxConcurrency, 6))
        var strata: [StrataScanResult] = []
        var targets: [String: [CleanupTargetItem]] = [:]
        var identities: [String: FileIdentity] = [:]
        var skipped = 0
        for category in categories {
            try Task.checkCancellation()
            let candidates = try targetCandidates(for: category.id, home: home)
            let policy = stratumTargetPolicy(for: category.id)
            var items: [Measurement] = []
            await withTaskGroup(of: Measurement?.self) { group in
                var pending = candidates.makeIterator()
                for _ in 0..<limit {
                    guard let candidate = pending.next() else { break }
                    group.addTask(priority: .utility) { await measure(candidate, rules: rules) }
                }
                for await measured in group {
                    if Task.isCancelled { group.cancelAll(); break }
                    if let measured {
                        if measured.item.bytes > 0 { items.append(measured) }
                    } else {
                        skipped += 1
                    }
                    if let candidate = pending.next() {
                        group.addTask(priority: .utility) { await measure(candidate, rules: rules) }
                    }
                }
            }
            try Task.checkCancellation()
            items.sort { lhs, rhs in
                if lhs.item.bytes != rhs.item.bytes { return lhs.item.bytes > rhs.item.bytes }
                return lhs.item.path < rhs.item.path
            }
            let eligible = items.filter { $0.item.bytes >= policy.minBytes }
            let shown = (eligible.isEmpty ? items : eligible).prefix(policy.maxItems)
            let rows = shown.map(\.item)
            targets[category.id] = rows
            for row in shown { identities[row.item.path] = row.identity }
            strata.append(StrataScanResult(
                id: category.id, icon: category.icon, title: category.title, subtitle: category.subtitle,
                paths: rows.map(\.path), bytes: rows.reduce(0) { $0 + $1.bytes },
                fileCount: rows.reduce(0) { $0 + $1.fileCount }
            ))
            await onProgress(Double(strata.count) / Double(categories.count))
        }
        try Task.checkCancellation()
        return CleanupSurvey(strata: strata, targets: targets, identities: identities, skippedCount: skipped)
    }

    private static func measure(_ candidate: CleanupTargetCandidate, rules: [CleanupRuleDescriptor]) async -> Measurement? {
        guard !Task.isCancelled, let identity = FileIdentity.read(path: candidate.path),
              let totals = await LiveSystemEngine.shared.measureCleanupTarget(atPath: candidate.path),
              FileIdentity.read(path: candidate.path) == identity else { return nil }
        let matched = matchCatalogRule(forPath: candidate.path, catalog: rules)
        let isArchive = candidate.path.hasSuffix(xcodeArchives)
        let risk = isArchive ? .caution : matched?.risk
        let item = CleanupTargetItem(
            id: candidate.path, label: candidate.label, path: candidate.path,
            bytes: totals.bytes, fileCount: Int(totals.fileCount), enabled: risk != .caution,
            ruleId: matched?.id, riskLabel: risk?.displayLabel,
            ruleDescription: isArchive ? "Builds of the apps you shipped. No tool can make them again." : matched?.description
        )
        return Measurement(item: item, identity: identity)
    }

    private static let xcodeArchives = "/Library/Developer/Xcode/Archives"

    /// Older versions ticked every place. Keeps those choices, except where a mistake can't be rebuilt.
    static func withoutRiskyTicks(_ targets: [String: [CleanupTargetItem]]) -> [String: [CleanupTargetItem]] {
        targets.mapValues { items in
            items.map { item in
                var item = item
                if item.path.hasSuffix(xcodeArchives) || item.riskLabel == CleanupRuleRisk.caution.displayLabel { item.enabled = false }
                return item
            }
        }
    }

    private struct StratumTargetPolicy: Sendable {
        let minBytes: Int64
        let maxItems: Int
    }

    private static func stratumTargetPolicy(for stratumId: String) -> StratumTargetPolicy {
        switch stratumId {
        case "dev_caches":
            // Exact distinct developer cache roots (no artificial cap hiding known dev tools)
            return StratumTargetPolicy(minBytes: 1, maxItems: 12)
        case "sys_caches":
            // Top substantial ~/Library/Caches/* consumers (>= 10 MB)
            return StratumTargetPolicy(minBytes: 10_000_000, maxItems: 12)
        case "logs":
            // DiagnosticReports + top ~/Library/Logs/* consumers (>= 100 KB)
            return StratumTargetPolicy(minBytes: 100_000, maxItems: 8)
        case "trash":
            // Stale ~/Downloads installers (>= 5 MB)
            return StratumTargetPolicy(minBytes: 5_000_000, maxItems: 10)
        default:
            return StratumTargetPolicy(minBytes: 1, maxItems: 10)
        }
    }

    private struct CleanupTargetCandidate: Sendable {
        let label: String
        let path: String
    }

    private static func targetCandidates(for category: String, home: String) throws -> [CleanupTargetCandidate] {
        let fm = FileManager.default
        var out: [CleanupTargetCandidate] = []
        var seen = Set<String>()

        func children(of directory: String) throws -> [String] {
            guard fm.fileExists(atPath: directory) else { return [] }
            return try fm.contentsOfDirectory(atPath: directory)
        }

        func appendCandidate(label: String, path: String) {
            let std = URL(fileURLWithPath: path).standardizedFileURL.path
            guard seen.insert(std).inserted, fm.fileExists(atPath: std), !SafetyGuard.isProtectedPath(std) else { return }
            out.append(CleanupTargetCandidate(label: label, path: std))
        }

        switch category {
        case "dev_caches":
            let knownLabels: [(String, String)] = [
                ("\(home)/Library/Developer/Xcode/DerivedData", "Xcode DerivedData"),
                ("\(home)/Library/Developer/Xcode/Archives", "Xcode Archives"),
                ("\(home)/Library/Developer/CoreSimulator/Caches", "CoreSimulator Caches"),
                ("\(home)/.cargo/registry/cache", "Cargo Registry Cache"),
                ("\(home)/.npm/_cacache", "npm Cache"),
                ("\(home)/.cache", "Tool & ML Caches (~/.cache)"),
                ("\(home)/Library/Caches/Homebrew", "Homebrew Cache"),
                ("\(home)/Library/pnpm/store", "pnpm Store"),
            ]
            for (path, label) in knownLabels {
                appendCandidate(label: label, path: path)
            }

        case "sys_caches":
            let cachesDir = "\(home)/Library/Caches"
            for child in try children(of: cachesDir).sorted() where child != "Homebrew" && !child.hasPrefix(".") {
                let full = "\(cachesDir)/\(child)"
                appendCandidate(label: child, path: full)
            }

        case "logs":
            let diagDir = "\(home)/Library/Logs/DiagnosticReports"
            appendCandidate(label: "Diagnostic & Crash Reports", path: diagDir)
            let logsDir = "\(home)/Library/Logs"
            for child in try children(of: logsDir).sorted() where child != "DiagnosticReports" && !child.hasPrefix(".") {
                let full = "\(logsDir)/\(child)"
                appendCandidate(label: child, path: full)
            }

        case "trash":
            let downloadsDir = "\(home)/Downloads"
            let installerExts: Set<String> = ["dmg", "pkg", "zip", "xip", "iso", "tgz", "gz", "bz2", "xz"]
            for child in try children(of: downloadsDir).sorted() where !child.hasPrefix(".") {
                let ext = URL(fileURLWithPath: child).pathExtension.lowercased()
                guard installerExts.contains(ext) else { continue }
                let full = "\(downloadsDir)/\(child)"
                appendCandidate(label: "Downloads · \(child)", path: full)
            }

        default:
            break
        }

        return out
    }

    static func matchCatalogRule(
        forPath path: String,
        catalog: [CleanupRuleDescriptor]
    ) -> CleanupRuleDescriptor? {
        guard !catalog.isEmpty else { return nil }
        let stdTarget = URL(fileURLWithPath: path).standardizedFileURL.path
        for rule in catalog {
            for rulePath in rule.paths {
                let stdRule = URL(fileURLWithPath: rulePath).standardizedFileURL.path
                if stdTarget == stdRule
                    || stdTarget.hasPrefix(stdRule + "/")
                    || stdRule.hasPrefix(stdTarget + "/") {
                    return rule
                }
            }
        }
        return nil
    }
}
