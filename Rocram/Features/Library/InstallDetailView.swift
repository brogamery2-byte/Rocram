import RocramCore
import SwiftUI

/// Shows one installation: real compatibility findings, launch preconditions,
/// update and removal. Reading state comes from the live managers.
struct InstallDetailView: View {
    @EnvironmentObject private var model: AppModel
    let recordID: UUID
    @State private var showRemoveConfirm = false
    @State private var isPreparingUpdate = false

    private var record: InstallationRecord? {
        model.installationManager.records.first { $0.id == recordID }
    }

    var body: some View {
        Group {
            if let record {
                content(for: record)
            } else {
                Text("This installation was removed.")
                    .font(.footnote)
                    .foregroundStyle(RocramTheme.textSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .rocramBackground()
            }
        }
        .navigationTitle("Installation")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func content(for record: InstallationRecord) -> some View {
        let report = model.engineCoordinator.compatibilityReport(for: record)
        let blocker = model.engineCoordinator.launchBlocker(for: record, report: report)
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                headerCard(record: record, report: report)
                actionCard(record: record, report: report, blocker: blocker)
                reportSection(report: report)
                detailCard(record: record)
            }
            .padding(.horizontal, RocramTheme.pagePadding)
            .padding(.bottom, 28)
        }
        .rocramBackground()
        .confirmationDialog("Remove \(record.displayName)?", isPresented: $showRemoveConfirm, titleVisibility: .visible) {
            Button("Remove installation", role: .destructive) {
                model.removeInstallation(record)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The downloaded files for \(record.versionDisplay) are deleted from this iPhone. You can download them again from Browse.")
        }
    }

    // MARK: Cards

    private func headerCard(record: InstallationRecord, report: CompatibilityReport) -> some View {
        RocramCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(record.displayName)
                            .font(.title3.weight(.semibold))
                        Text(record.binaryType.platformLabel)
                            .font(.caption)
                            .foregroundStyle(RocramTheme.textTertiary)
                    }
                    Spacer()
                    StatusPill(text: report.verdict.displayName, tone: verdictTone(report.verdict))
                }
                Divider().overlay(RocramTheme.stroke)
                InfoRow(label: "Version", value: record.versionDisplay, mono: true)
                InfoRow(label: "Deployment", value: record.deployment, mono: true)
                InfoRow(label: "On disk", value: ByteFormat.string(record.bytesOnDisk))
                InfoRow(label: "Installed", value: record.installedAt.formatted(date: .abbreviated, time: .shortened))
            }
        }
    }

    private func actionCard(record: InstallationRecord, report: CompatibilityReport, blocker: EngineError?) -> some View {
        RocramCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Launch")
                    .font(.headline)
                Button {
                    model.launch(record)
                } label: {
                    Label("Launch with Rocram engine", systemImage: "play.fill")
                }
                .buttonStyle(RocramPrimaryButtonStyle(tint: blocker == nil ? RocramTheme.ok : RocramTheme.textTertiary))
                .disabled(blocker != nil)

                if let blocker {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "lock.fill")
                            .font(.caption)
                            .foregroundStyle(RocramTheme.textTertiary)
                            .padding(.top, 2)
                        Text(blocker.localizedDescription)
                            .font(.footnote)
                            .foregroundStyle(RocramTheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    Text("All preconditions pass. The engine session starts now; frame statistics appear on the Performance screen.")
                        .font(.footnote)
                        .foregroundStyle(RocramTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let newerDeployment = model.installationManager.updateAvailable(for: record) {
                    Divider().overlay(RocramTheme.stroke)
                    Text("Update available")
                        .font(.subheadline.weight(.semibold))
                    Text("A newer deployment is published: \(newerDeployment). Updating downloads a new copy and replaces this installation when it finishes.")
                        .font(.footnote)
                        .foregroundStyle(RocramTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button {
                        startUpdate(record: record, deployment: newerDeployment)
                    } label: {
                        if isPreparingUpdate {
                            HStack(spacing: 8) {
                                ProgressView()
                                Text("Preparing update…")
                            }
                        } else {
                            Text("Download update")
                        }
                    }
                    .buttonStyle(RocramSecondaryButtonStyle())
                    .disabled(isPreparingUpdate)
                }

                Divider().overlay(RocramTheme.stroke)
                Button(role: .destructive) {
                    showRemoveConfirm = true
                } label: {
                    Label("Remove installation", systemImage: "trash")
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(RocramTheme.danger)
            }
        }
    }

    private func reportSection(report: CompatibilityReport) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Compatibility report")
            RocramCard {
                VStack(alignment: .leading, spacing: 12) {
                    Text(report.summary)
                        .font(.subheadline.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(report.verdict.explanation)
                        .font(.caption)
                        .foregroundStyle(RocramTheme.textTertiary)
                    ForEach(report.findings) { finding in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: icon(for: finding.severity))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(color(for: finding.severity))
                                    .padding(.top, 2)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(finding.title)
                                        .font(.footnote.weight(.semibold))
                                    Text(finding.detail)
                                        .font(.caption)
                                        .foregroundStyle(RocramTheme.textSecondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                    if let source = finding.source, let url = URL(string: source) {
                                        Link("Source", destination: url)
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(RocramTheme.accent)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func detailCard(record: InstallationRecord) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Files")
            RocramCard {
                VStack(alignment: .leading, spacing: 8) {
                    InfoRow(label: "Folder", value: record.folderName, mono: true)
                    InfoRow(label: "Packages", value: record.packages.joined(separator: ", "), mono: true)
                    if let inspection = record.inspection {
                        InfoRow(label: "Format", value: inspection.detectedFormat)
                        if let machine = inspection.machineRaw.flatMap(PEMachine.init(rawValue:)) {
                            InfoRow(label: "Architecture", value: machine.displayName)
                        }
                        if let evidence = inspection.evidenceFile {
                            InfoRow(label: "Inspected file", value: evidence, mono: true)
                        }
                        if !inspection.importedLibraries.isEmpty {
                            Text("Imported libraries: \(inspection.importedLibraries.joined(separator: ", "))")
                                .font(.caption2.monospaced())
                                .foregroundStyle(RocramTheme.textTertiary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
    }

    private func startUpdate(record: InstallationRecord, deployment: String) {
        guard !isPreparingUpdate else { return }
        isPreparingUpdate = true
        let type = record.binaryType
        Task {
            defer { isPreparingUpdate = false }
            if type.packaging == .windowsManifest {
                do {
                    let manifest = try await model.installationManager.manifest(for: type, deployment: deployment)
                    model.installationManager.install(
                        binaryType: type,
                        deployment: deployment,
                        version: nil,
                        manifest: manifest
                    )
                    model.selectedTab = .library
                } catch {
                    model.installationManager.noteError(
                        "Could not load the update manifest: \(error.localizedDescription)",
                        context: ["binary": type.rawValue, "deployment": deployment]
                    )
                }
            } else {
                model.installationManager.install(binaryType: type, deployment: deployment, version: nil)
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

    private func icon(for severity: FindingSeverity) -> String {
        switch severity {
        case .info: return "info.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .blocker: return "xmark.octagon.fill"
        }
    }

    private func color(for severity: FindingSeverity) -> Color {
        switch severity {
        case .info: return RocramTheme.info
        case .warning: return RocramTheme.warning
        case .blocker: return RocramTheme.danger
        }
    }
}
