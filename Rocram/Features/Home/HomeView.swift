import RocramCore
import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var model: AppModel

    private var launchErrorBinding: Binding<Bool> {
        Binding(
            get: { model.lastLaunchError != nil },
            set: { if !$0 { model.lastLaunchError = nil } }
        )
    }

    var body: some View {
        ScreenScaffold(title: "Rocram", subtitle: "Roblox compatibility environment for iPhone") {
            statusCard
            quickActions
            jitCard
            memoryCard
            installedCard
            recentActivityCard
        }
        .alert("Cannot launch", isPresented: launchErrorBinding) {
            Button("OK", role: .cancel) { model.lastLaunchError = nil }
        } message: {
            Text(model.lastLaunchError ?? "")
        }
    }

    // MARK: Status

    private var badge: (text: String, tone: StatusPill.Tone, summary: String) {
        let jitActive = model.jitManager.state.isActive
        let engineLinked = model.engineCoordinator.isEngineLinked
        if engineLinked && jitActive {
            return ("Ready", .ok, "Engine linked and JIT active.")
        }
        if engineLinked && !jitActive {
            return ("JIT needed", .warning, "Engine linked. Enable JIT before launch.")
        }
        if jitActive {
            return ("Shell ready", .info, "JIT is active. The emulation engine is not linked in this build.")
        }
        return ("Setup needed", .warning, "Shell is ready. The engine is not linked and JIT is not active.")
    }

    private var statusCard: some View {
        RocramCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Rocram status")
                            .font(.headline)
                        Text(badge.summary)
                            .font(.footnote)
                            .foregroundStyle(RocramTheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    StatusPill(text: badge.text, tone: badge.tone)
                }
                Divider().overlay(RocramTheme.stroke)
                HStack(alignment: .top, spacing: 10) {
                    readinessColumn(
                        title: "Engine",
                        value: model.engineCoordinator.isEngineLinked ? "Linked" : "Not linked",
                        ok: model.engineCoordinator.isEngineLinked
                    )
                    readinessColumn(
                        title: "JIT",
                        value: model.jitManager.state.title,
                        ok: model.jitManager.state.isActive
                    )
                    readinessColumn(
                        title: "Installs",
                        value: "\(model.installationManager.records.count)",
                        ok: !model.installationManager.records.isEmpty
                    )
                }
            }
        }
    }

    private func readinessColumn(title: String, value: String, ok: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .tracking(0.8)
                .foregroundStyle(RocramTheme.textTertiary)
            HStack(spacing: 5) {
                Circle()
                    .fill(ok ? RocramTheme.ok : RocramTheme.warning)
                    .frame(width: 7, height: 7)
                Text(value)
                    .font(.footnote.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var quickActions: some View {
        HStack(spacing: 10) {
            Button {
                Task { await model.enableJIT() }
            } label: {
                Label(model.jitManager.state.isActive ? "JIT Active" : "Enable JIT", systemImage: "bolt.fill")
            }
            .buttonStyle(RocramPrimaryButtonStyle())
            .disabled(model.jitManager.isEnabling)

            Button {
                model.selectedTab = .library
            } label: {
                Label("Library", systemImage: "square.stack.3d.up.fill")
            }
            .buttonStyle(RocramSecondaryButtonStyle())
        }
    }

    // MARK: JIT

    private var jitCard: some View {
        NavigationLink {
            JITView()
        } label: {
            RocramCard {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label("JIT", systemImage: "bolt.fill")
                            .font(.headline)
                        Spacer()
                        StatusPill(text: model.jitManager.state.title, tone: jitTone)
                    }
                    Text(model.jitManager.state.detail)
                        .font(.footnote)
                        .foregroundStyle(RocramTheme.textSecondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Text("Method: \(model.settings.jit.method.displayName)")
                            .font(.caption)
                            .foregroundStyle(RocramTheme.textTertiary)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(RocramTheme.textTertiary)
                    }
                }
            }
        }
        .buttonStyle(.plain)
    }

    private var jitTone: StatusPill.Tone {
        switch model.jitManager.state {
        case .active: return .ok
        case .unavailable: return .warning
        case .failed: return .danger
        }
    }

    // MARK: Memory

    private var memoryCard: some View {
        Button {
            model.selectedTab = .memory
        } label: {
            RocramCard {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("Memory", systemImage: "memorychip.fill")
                            .font(.headline)
                        Spacer()
                        StatusPill(
                            text: model.memoryMonitor.snapshot?.level.displayName ?? "Reading…",
                            tone: memoryTone(model.memoryMonitor.snapshot?.level)
                        )
                    }
                    if let snapshot = model.memoryMonitor.snapshot {
                        HStack(spacing: 10) {
                            StatTile(
                                title: "Footprint",
                                value: ByteFormat.string(snapshot.footprintBytes),
                                subtitle: "of \(ByteFormat.string(snapshot.physicalBytes)) RAM",
                                icon: "square.stack.3d.down.right.fill"
                            )
                            StatTile(
                                title: "Available",
                                value: ByteFormat.string(snapshot.availableBytes),
                                subtitle: model.memoryMonitor.availableMemoryIsAuthoritative ? "before the app limit" : "estimate",
                                icon: "arrow.down.circle.fill",
                                tint: RocramTheme.ok
                            )
                        }
                    }
                    HStack {
                        Text("Memory+ \(model.settings.memory.enabled ? "on" : "off")")
                            .font(.caption)
                            .foregroundStyle(RocramTheme.textTertiary)
                        Spacer()
                        Text("Open Memory+")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(RocramTheme.accent)
                    }
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func memoryTone(_ level: MemoryLevel?) -> StatusPill.Tone {
        switch level {
        case .normal: return .ok
        case .warning: return .warning
        case .critical, .emergency: return .danger
        case .none: return .neutral
        }
    }

    // MARK: Installed

    private var installedCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Installed applications")
            if model.installationManager.records.isEmpty {
                RocramCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("No Roblox installations yet")
                            .font(.subheadline.weight(.semibold))
                        Text("The Library downloads official Roblox packages and inspects them. Roblox Player is blocked by Roblox anti-cheat and policy; Roblox Studio is unverified. For playing on iPhone, use the official Roblox app.")
                            .font(.footnote)
                            .foregroundStyle(RocramTheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 10) {
                            Button("Browse versions") {
                                model.selectedTab = .library
                            }
                            .buttonStyle(RocramPrimaryButtonStyle())
                            Link(destination: URL(string: "https://apps.apple.com/us/app/roblox/id431946152")!) {
                                Text("Official Roblox app")
                            }
                            .buttonStyle(RocramSecondaryButtonStyle())
                        }
                    }
                }
            } else {
                ForEach(model.installationManager.records.prefix(3)) { record in
                    installedRow(record)
                }
            }
        }
    }

    private func installedRow(_ record: InstallationRecord) -> some View {
        let report = model.engineCoordinator.compatibilityReport(for: record)
        return RocramCard(padding: 14) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(record.displayName)
                        .font(.subheadline.weight(.semibold))
                    Text("\(record.versionDisplay) · \(ByteFormat.string(record.bytesOnDisk))")
                        .font(.caption)
                        .foregroundStyle(RocramTheme.textSecondary)
                    StatusPill(text: report.verdict.displayName, tone: verdictTone(report.verdict))
                }
                Spacer(minLength: 8)
                Button {
                    model.launch(record)
                } label: {
                    Text("Launch")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(RocramTheme.accent.opacity(0.2)))
                        .foregroundStyle(RocramTheme.accent)
                }
                .buttonStyle(.plain)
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

    // MARK: Recent activity

    private var recentActivityCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Recent activity")
            RocramCard(padding: 14) {
                let recent = Array(model.console.entries.suffix(4).reversed())
                if recent.isEmpty {
                    Text("No activity yet.")
                        .font(.footnote)
                        .foregroundStyle(RocramTheme.textSecondary)
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(recent) { entry in
                            HStack(alignment: .top, spacing: 8) {
                                Text(entry.severity.rawValue)
                                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                                    .foregroundStyle(severityColor(entry.severity))
                                    .frame(width: 54, alignment: .leading)
                                Text(entry.message)
                                    .font(.footnote)
                                    .foregroundStyle(RocramTheme.textPrimary)
                                    .lineLimit(2)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 0)
                            }
                        }
                        Button("Open Developer Console") {
                            model.selectedTab = .developer
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(RocramTheme.accent)
                    }
                }
            }
        }
    }

    private func severityColor(_ severity: LogSeverity) -> Color {
        switch severity {
        case .debug: return RocramTheme.textTertiary
        case .info: return RocramTheme.info
        case .warning: return RocramTheme.warning
        case .error, .critical: return RocramTheme.danger
        }
    }
}
