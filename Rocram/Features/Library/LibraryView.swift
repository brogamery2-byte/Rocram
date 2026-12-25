import RocramCore
import SwiftUI

struct LibraryView: View {
    enum Mode: String, CaseIterable, Identifiable {
        case installed = "Installed"
        case browse = "Browse"
        case downloads = "Downloads"

        var id: String { rawValue }
    }

    @EnvironmentObject private var model: AppModel
    @State private var mode: Mode = .installed

    private var activeDownloads: Int {
        model.installationManager.operations.filter { $0.phase.isRunning }.count
    }

    var body: some View {
        ScreenScaffold(title: "Library", subtitle: "Roblox versions, downloads, and installations from official Roblox servers") {
            Picker("Section", selection: $mode) {
                ForEach(Mode.allCases) { item in
                    Text(label(for: item)).tag(item)
                }
            }
            .pickerStyle(.segmented)

            if let error = model.installationManager.lastError {
                errorBanner(error)
            }

            switch mode {
            case .installed:
                installedSection
            case .browse:
                browseSection
            case .downloads:
                downloadsSection
            }
            storageFooter
        }
        .task {
            await model.installationManager.refreshLatestVersions()
            await model.installationManager.refreshHistory()
        }
    }

    private func label(for item: Mode) -> String {
        switch item {
        case .installed:
            let count = model.installationManager.records.count
            return count > 0 ? "Installed (\(count))" : "Installed"
        case .browse:
            return "Browse"
        case .downloads:
            return activeDownloads > 0 ? "Downloads (\(activeDownloads))" : "Downloads"
        }
    }

    private func errorBanner(_ message: String) -> some View {
        RocramCard(padding: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(RocramTheme.danger)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Last error")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(RocramTheme.danger)
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(RocramTheme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Button {
                    model.installationManager.clearError()
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(RocramTheme.textTertiary)
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: Installed

    @ViewBuilder
    private var installedSection: some View {
        if model.installationManager.records.isEmpty {
            RocramCard {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Nothing installed")
                        .font(.subheadline.weight(.semibold))
                    Text("Open Browse to see the current Roblox versions and older Windows deployments. Downloads go to this app's container and are inspected before they are listed here.")
                        .font(.footnote)
                        .foregroundStyle(RocramTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Browse versions") {
                        mode = .browse
                    }
                    .buttonStyle(RocramSecondaryButtonStyle())
                }
            }
        } else {
            VStack(spacing: 10) {
                ForEach(model.installationManager.records) { record in
                    NavigationLink {
                        InstallDetailView(recordID: record.id)
                    } label: {
                        InstalledRow(record: record)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: Browse

    private var browseSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle("Roblox builds")
            ForEach(RobloxBinaryType.allCases, id: \.self) { type in
                BrowseVersionCard(type: type, onInstallLatest: { install(type: type, deployment: nil) })
            }

            SectionTitle("Older Windows deployments")
            if model.installationManager.isLoadingHistory && model.installationManager.history.isEmpty {
                RocramCard {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Loading deployment history…")
                            .font(.footnote)
                            .foregroundStyle(RocramTheme.textSecondary)
                    }
                }
            } else if model.installationManager.history.isEmpty {
                RocramCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Deployment history not loaded")
                            .font(.subheadline.weight(.semibold))
                        Text("Roblox publishes a plain-text deployment log. Older deployments may no longer exist on the CDN.")
                            .font(.footnote)
                            .foregroundStyle(RocramTheme.textSecondary)
                        Button("Load history") {
                            Task { await model.installationManager.refreshHistory(force: true) }
                        }
                        .buttonStyle(RocramSecondaryButtonStyle())
                    }
                }
            } else {
                Text("Roblox does not publish a version-list API. This list is parsed from setup.rbxcdn.com/DeployHistory.txt. An older deployment may be missing files on the CDN.")
                    .font(.caption)
                    .foregroundStyle(RocramTheme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(Array(model.installationManager.history.prefix(40).enumerated()), id: \.offset) { _, entry in
                    if let type = binaryType(for: entry) {
                        NavigationLink {
                            DeploymentDetailView(binaryType: type, entry: entry)
                        } label: {
                            HistoryRow(entry: entry, product: type.product)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func binaryType(for entry: DeploymentHistoryEntry) -> RobloxBinaryType? {
        switch entry.product {
        case .player: return .windowsPlayer
        case .studio: return .windowsStudio64
        case .none: return nil
        }
    }

    private func install(type: RobloxBinaryType, deployment: String?) {
        let latest = model.installationManager.latestVersion(for: type)
        let targetDeployment = deployment ?? latest?.clientVersionUpload
        guard let targetDeployment else {
            model.installationManager.noteError("No version is loaded for \(type.displayName). Refresh the version list.")
            return
        }
        let version = deployment == nil ? latest?.version : nil
        if type.packaging == .windowsManifest {
            Task {
                do {
                    let manifest = try await model.installationManager.manifest(for: type, deployment: targetDeployment)
                    model.installationManager.install(binaryType: type, deployment: targetDeployment, version: version, manifest: manifest)
                    mode = .downloads
                } catch {
                    model.installationManager.noteError(
                        "Could not load the manifest for \(type.displayName): \(error.localizedDescription)",
                        context: ["binary": type.rawValue, "deployment": targetDeployment]
                    )
                }
            }
        } else {
            model.installationManager.install(binaryType: type, deployment: targetDeployment, version: version)
            mode = .downloads
        }
    }

    // MARK: Downloads

    @ViewBuilder
    private var downloadsSection: some View {
        let operations = model.installationManager.operations
        if operations.isEmpty {
            RocramCard {
                VStack(alignment: .leading, spacing: 8) {
                    Text("No downloads")
                        .font(.subheadline.weight(.semibold))
                    Text("Downloads started from Browse appear here with live progress. Packages are checked against the manifest (size and MD5) and then extracted.")
                        .font(.footnote)
                        .foregroundStyle(RocramTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } else {
            if operations.contains(where: { !$0.phase.isRunning }) {
                HStack {
                    Spacer()
                    Button("Clear finished") {
                        model.installationManager.clearFinishedOperations()
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(RocramTheme.accent)
                }
            }
            VStack(spacing: 10) {
                ForEach(operations) { operation in
                    OperationRow(operation: operation)
                }
            }
        }
    }

    // MARK: Storage

    private var storageFooter: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Storage")
            RocramCard(padding: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    InfoRow(label: "Rocram data", value: ByteFormat.string(model.installationManager.storage?.installsBytes ?? 0))
                    InfoRow(label: "Free space", value: model.installationManager.storage?.freeBytes.map { ByteFormat.string($0) } ?? "Not reported")
                    InfoRow(label: "Folder", value: "Installs/", mono: true)
                    Button {
                        model.installationManager.refreshStorage()
                    } label: {
                        Label("Recalculate", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(RocramSecondaryButtonStyle())
                }
            }
        }
    }
}

// MARK: - Rows

private struct InstalledRow: View {
    @EnvironmentObject private var model: AppModel
    let record: InstallationRecord

    var body: some View {
        let report = model.engineCoordinator.compatibilityReport(for: record)
        RocramCard(padding: 14) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(record.displayName)
                        .font(.subheadline.weight(.semibold))
                    Text("\(record.versionDisplay) · \(ByteFormat.string(record.bytesOnDisk))")
                        .font(.caption)
                        .foregroundStyle(RocramTheme.textSecondary)
                    HStack(spacing: 6) {
                        StatusPill(text: report.verdict.displayName, tone: verdictTone(report.verdict))
                        if model.installationManager.updateAvailable(for: record) != nil {
                            StatusPill(text: "Update", tone: .info)
                        }
                    }
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(RocramTheme.textTertiary)
            }
        }
    }

    private func verdictTone(_ verdict: CompatibilityVerdict) -> StatusPill.Tone {
        switch verdict {
        case .supported: return .ok
        case .experimental, .requiresInvestigation: return .warning
        case .unsupported, .blocked: return .danger
        }
    }
}

private struct BrowseVersionCard: View {
    @EnvironmentObject private var model: AppModel
    let type: RobloxBinaryType
    let onInstallLatest: () -> Void

    var body: some View {
        let latest = model.installationManager.latestVersion(for: type)
        let error = model.installationManager.versionErrors[type]
        let installed = latest.flatMap { model.installationManager.installedRecord(for: type, deployment: $0.clientVersionUpload) }
        RocramCard(padding: 14) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(type.displayName)
                            .font(.subheadline.weight(.semibold))
                        Text(type.platformLabel)
                            .font(.caption)
                            .foregroundStyle(RocramTheme.textTertiary)
                    }
                    Spacer()
                    if installed != nil {
                        StatusPill(text: "Installed", tone: .ok)
                    } else if type.platform == .windows {
                        StatusPill(text: "Unverified", tone: .warning)
                    } else {
                        StatusPill(text: "Not for iOS", tone: .danger)
                    }
                }

                if let error {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(RocramTheme.warning)
                        .fixedSize(horizontal: false, vertical: true)
                } else if let latest {
                    Text(type.packaging == .macARM64Channel ? "Channel deployment: \(latest.clientVersionUpload)" : "Version \(latest.version)")
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(RocramTheme.textSecondary)
                    if type.packaging == .macARM64Channel {
                        Text("Deployment: \(latest.clientVersionUpload)")
                            .font(.caption.monospaced())
                            .foregroundStyle(RocramTheme.textTertiary)
                    }
                } else {
                    Text("Version not loaded yet.")
                        .font(.footnote)
                        .foregroundStyle(RocramTheme.textSecondary)
                }

                Text(type.runNote)
                    .font(.caption)
                    .foregroundStyle(RocramTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                if type.platform == .windows, latest != nil, installed == nil {
                    HStack(spacing: 8) {
                        Button {
                            onInstallLatest()
                        } label: {
                            Text("Download & install latest")
                        }
                        .buttonStyle(RocramPrimaryButtonStyle())
                    }
                }
                if let installed {
                    Text("Installed: \(installed.versionDisplay)")
                        .font(.caption)
                        .foregroundStyle(RocramTheme.ok)
                }
            }
        }
    }
}

private struct HistoryRow: View {
    let entry: DeploymentHistoryEntry
    let product: RobloxProduct

    var body: some View {
        RocramCard(padding: 12) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(product.displayName) · \(entry.fileVersion ?? "build unknown")")
                        .font(.footnote.weight(.semibold))
                    Text(entry.deployment ?? "—")
                        .font(.caption2.monospaced())
                        .foregroundStyle(RocramTheme.textTertiary)
                        .lineLimit(1)
                    if let date = entry.dateText {
                        Text(date)
                            .font(.caption2)
                            .foregroundStyle(RocramTheme.textSecondary)
                    }
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(RocramTheme.textTertiary)
            }
        }
    }
}

private struct OperationRow: View {
    @EnvironmentObject private var model: AppModel
    let operation: DownloadOperation

    var body: some View {
        RocramCard(padding: 14) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(operation.title)
                            .font(.subheadline.weight(.semibold))
                        Text("\(operation.version ?? operation.deployment)")
                            .font(.caption.monospaced())
                            .foregroundStyle(RocramTheme.textTertiary)
                            .lineLimit(1)
                    }
                    Spacer()
                    StatusPill(text: operation.phase.displayName, tone: tone)
                }
                if operation.phase.isRunning || operation.phase == .finished {
                    ProgressBar(value: operation.progress, tint: operation.phase == .finished ? RocramTheme.ok : RocramTheme.accent)
                }
                HStack {
                    Text(operation.detail)
                        .font(.caption)
                        .foregroundStyle(RocramTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    if let total = operation.totalBytes, total > 0 {
                        Text("\(ByteFormat.string(operation.bytesReceived)) / \(ByteFormat.string(total))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(RocramTheme.textTertiary)
                    }
                }
                if operation.phase.isRunning {
                    Button("Cancel download") {
                        model.installationManager.cancelOperation(operation.id)
                    }
                    .buttonStyle(RocramSecondaryButtonStyle())
                }
            }
        }
    }

    private var tone: StatusPill.Tone {
        switch operation.phase {
        case .finished: return .ok
        case .failed: return .danger
        case .cancelled: return .neutral
        default: return .info
        }
    }
}
