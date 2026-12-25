import RocramCore
import SwiftUI

/// Loads the manifest for one deployment and offers the download.
struct DeploymentDetailView: View {
    @EnvironmentObject private var model: AppModel
    let binaryType: RobloxBinaryType
    let entry: DeploymentHistoryEntry

    @State private var manifest: PackageManifest?
    @State private var isLoading = false
    @State private var errorText: String?

    private var deployment: String { entry.deployment ?? "" }

    private var alreadyInstalled: Bool {
        model.installationManager.installedRecord(for: binaryType, deployment: deployment) != nil
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                headerCard
                if let errorText {
                    RocramCard {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Could not load the manifest")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(RocramTheme.danger)
                            Text(errorText)
                                .font(.footnote)
                                .foregroundStyle(RocramTheme.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Text("Older deployments are often removed from the CDN. Try a newer deployment.")
                                .font(.caption)
                                .foregroundStyle(RocramTheme.textTertiary)
                            Button("Try again") {
                                Task { await loadManifest() }
                            }
                            .buttonStyle(RocramSecondaryButtonStyle())
                        }
                    }
                }
                packagesSection
                if let manifest {
                    installCard(manifest: manifest)
                }
            }
            .padding(.horizontal, RocramTheme.pagePadding)
            .padding(.bottom, 28)
        }
        .rocramBackground()
        .navigationTitle("Deployment")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await loadManifest()
        }
    }

    private var headerCard: some View {
        RocramCard {
            VStack(alignment: .leading, spacing: 8) {
                Text(binaryType.displayName)
                    .font(.headline)
                InfoRow(label: "Deployment", value: deployment, mono: true)
                InfoRow(label: "File version", value: entry.fileVersion ?? "Unknown", mono: true)
                if let date = entry.dateText {
                    InfoRow(label: "Published", value: date)
                }
                Text(binaryType.runNote)
                    .font(.caption)
                    .foregroundStyle(RocramTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private var packagesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Manifest packages")
            RocramCard {
                if isLoading && manifest == nil {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Loading manifest…")
                            .font(.footnote)
                            .foregroundStyle(RocramTheme.textSecondary)
                    }
                } else if let manifest {
                    VStack(alignment: .leading, spacing: 9) {
                        InfoRow(label: "Packages", value: "\(manifest.packages.count)")
                        InfoRow(label: "Download size", value: ByteFormat.string(manifest.totalArchiveSize))
                        InfoRow(label: "After extraction", value: ByteFormat.string(manifest.totalExpandedSize))
                        Divider().overlay(RocramTheme.stroke)
                        ForEach(manifest.packages, id: \.name) { package in
                            HStack(alignment: .top) {
                                Text(package.name)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(RocramTheme.textPrimary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer(minLength: 8)
                                Text(ByteFormat.string(package.archiveSize))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(RocramTheme.textSecondary)
                            }
                        }
                    }
                } else if errorText == nil {
                    Text("No manifest loaded.")
                        .font(.footnote)
                        .foregroundStyle(RocramTheme.textSecondary)
                }
            }
        }
    }

    private func installCard(manifest: PackageManifest) -> some View {
        RocramCard {
            VStack(alignment: .leading, spacing: 10) {
                if alreadyInstalled {
                    Label("This deployment is installed.", systemImage: "checkmark.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(RocramTheme.ok)
                } else {
                    Button {
                        model.installationManager.install(
                            binaryType: binaryType,
                            deployment: deployment,
                            version: nil,
                            manifest: manifest
                        )
                        model.selectedTab = .library
                    } label: {
                        Label("Download & install", systemImage: "arrow.down.circle.fill")
                    }
                    .buttonStyle(RocramPrimaryButtonStyle())
                    Text("Rocram downloads each package, checks its size and MD5 against the manifest, extracts it, and inspects the main executable. Progress appears in Library → Downloads.")
                        .font(.caption)
                        .foregroundStyle(RocramTheme.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func loadManifest() async {
        guard !isLoading, binaryType.packaging == .windowsManifest, !deployment.isEmpty else { return }
        isLoading = true
        errorText = nil
        defer { isLoading = false }
        do {
            manifest = try await model.installationManager.manifest(for: binaryType, deployment: deployment)
        } catch {
            errorText = error.localizedDescription
        }
    }
}
