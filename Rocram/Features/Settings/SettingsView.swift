import RocramCore
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var showRemoveAllConfirm = false

    var body: some View {
        ScreenScaffold(title: "Settings", subtitle: "Engine, JIT, logging, storage, and input configuration") {
            if let error = model.settingsError {
                RocramCard(padding: 12) {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(RocramTheme.danger)
                }
            }
            emulationSection
            loggingSection
            storageSection
            aboutSection
        }
        .confirmationDialog("Remove all installations?", isPresented: $showRemoveAllConfirm, titleVisibility: .visible) {
            Button("Remove all \(model.installationManager.records.count) installations", role: .destructive) {
                for record in model.installationManager.records {
                    model.removeInstallation(record)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("All downloaded Roblox packages are deleted from this iPhone. Settings and logs stay.")
        }
    }

    // MARK: Emulation

    private var emulationSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Emulation")
            RocramCard(padding: 0) {
                VStack(spacing: 0) {
                    NavigationLink {
                        JITView()
                    } label: {
                        SettingsRow(icon: "bolt.fill", title: "JIT", value: model.jitManager.state.title, tint: RocramTheme.accent)
                    }
                    .buttonStyle(.plain)
                    SettingsDivider()
                    NavigationLink {
                        ControlsView()
                    } label: {
                        SettingsRow(icon: "hand.tap.fill", title: "Controls & input", value: model.settings.input.studioPrecisionMode ? "Studio mode" : "Touch / keyboard", tint: RocramTheme.violet)
                    }
                    .buttonStyle(.plain)
                    SettingsDivider()
                    NavigationLink {
                        EngineStatusView()
                    } label: {
                        SettingsRow(icon: "cpu", title: "Engine components", value: model.engineCoordinator.isEngineLinked ? "Linked" : "Not linked", tint: RocramTheme.ok)
                    }
                    .buttonStyle(.plain)
                    SettingsDivider()
                    Button {
                        model.selectedTab = .performance
                    } label: {
                        SettingsRow(icon: "speedometer", title: "Performance & graphics", value: "\(model.settings.profile.displayName) · \(model.settings.graphics.fpsLimit) FPS", tint: RocramTheme.warning)
                    }
                    .buttonStyle(.plain)
                    SettingsDivider()
                    Button {
                        model.selectedTab = .memory
                    } label: {
                        SettingsRow(icon: "memorychip.fill", title: "Memory+", value: model.settings.memory.enabled ? "On" : "Off", tint: RocramTheme.info)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: Logging

    private var loggingSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Logging")
            RocramCard {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("Console minimum level")
                            .font(.subheadline)
                        Spacer()
                        Picker("Console minimum level", selection: minimumLevelBinding) {
                            ForEach(LogSeverity.allCases, id: \.self) { severity in
                                Text(severity.rawValue).tag(severity)
                            }
                        }
                        .pickerStyle(.menu)
                        .tint(RocramTheme.accent)
                    }
                    HStack {
                        Text("Log buffer size")
                            .font(.subheadline)
                        Spacer()
                        Picker("Log buffer size", selection: maxEntriesBinding) {
                            ForEach([1000, 5000, 20000], id: \.self) { value in
                                Text("\(value) entries").tag(value)
                            }
                        }
                        .pickerStyle(.menu)
                        .tint(RocramTheme.accent)
                    }
                    Text("Entries below the minimum level are hidden in the console. When the buffer is full, the oldest entries are dropped. Memory+ can trim the buffer on memory pressure.")
                        .font(.caption)
                        .foregroundStyle(RocramTheme.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var minimumLevelBinding: Binding<LogSeverity> {
        Binding(get: { model.settings.logging.consoleMinimumLevel }, set: { value in model.updateSettings { $0.logging.consoleMinimumLevel = value } })
    }

    private var maxEntriesBinding: Binding<Int> {
        Binding(get: { model.settings.logging.maxEntries }, set: { value in model.updateSettings { $0.logging.maxEntries = value } })
    }

    // MARK: Storage

    private var storageSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Storage")
            RocramCard {
                VStack(alignment: .leading, spacing: 10) {
                    InfoRow(label: "Installs & data", value: ByteFormat.string(model.installationManager.storage?.installsBytes ?? 0))
                    InfoRow(label: "Free space", value: model.installationManager.storage?.freeBytes.map { ByteFormat.string($0) } ?? "Not reported")
                    InfoRow(label: "Container path", value: model.installRoot.path, mono: true)
                    Button {
                        model.installationManager.refreshStorage()
                    } label: {
                        Label("Recalculate sizes", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(RocramSecondaryButtonStyle())
                    Button(role: .destructive) {
                        showRemoveAllConfirm = true
                    } label: {
                        Label("Remove all installations", systemImage: "trash")
                    }
                    .buttonStyle(RocramSecondaryButtonStyle())
                    .disabled(model.installationManager.records.isEmpty)
                }
            }
        }
    }

    // MARK: About

    private var aboutSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("About")
            RocramCard {
                VStack(alignment: .leading, spacing: 9) {
                    InfoRow(label: "Version", value: "0.1.0")
                    InfoRow(label: "Device", value: DeviceIdentity.deviceDescription)
                    InfoRow(label: "iOS", value: DeviceIdentity.osDescription)
                    InfoRow(label: "Engine", value: model.engineCoordinator.engineDisplayName)
                    Link(destination: URL(string: "https://github.com/brogamery2-byte/Rocram")!) {
                        Label("Source and documentation", systemImage: "link")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(RocramTheme.accent)
                    }
                    Text("Rocram is a sideload-only research project. JIT is required for the emulation engine. Roblox Player is not supported by Rocram; use the official Roblox iOS app. Roblox Studio support is unverified. Roblox is a trademark of Roblox Corporation.")
                        .font(.caption)
                        .foregroundStyle(RocramTheme.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

struct SettingsRow: View {
    let icon: String
    let title: String
    let value: String
    var tint: Color = RocramTheme.accent

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 24)
            Text(title)
                .font(.subheadline)
                .foregroundStyle(RocramTheme.textPrimary)
            Spacer(minLength: 8)
            Text(value)
                .font(.caption)
                .foregroundStyle(RocramTheme.textSecondary)
                .lineLimit(1)
            Image(systemName: "chevron.right")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(RocramTheme.textTertiary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .contentShape(Rectangle())
    }
}

struct SettingsDivider: View {
    var body: some View {
        Rectangle()
            .fill(RocramTheme.stroke)
            .frame(height: 1)
            .padding(.leading, 52)
    }
}

// MARK: - Engine status

struct EngineStatusView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                RocramCard {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Emulation engine")
                                .font(.headline)
                            Spacer()
                            StatusPill(
                                text: model.engineCoordinator.isEngineLinked ? "Linked" : "Not linked",
                                tone: model.engineCoordinator.isEngineLinked ? .ok : .warning
                            )
                        }
                        Text("The engine is a separate build: FEX-Emu translates x86-64 code, Wine ARM64EC provides Windows APIs in the same process (its server runs as a thread), DXMT translates Direct3D 9/10/11 to Metal, and a Metal-based runtime handles Direct3D 12. This build does not link it, so launches report the exact reason instead of starting.")
                            .font(.footnote)
                            .foregroundStyle(RocramTheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    SectionTitle("Component inventory")
                    RocramCard {
                        VStack(alignment: .leading, spacing: 12) {
                            ForEach(model.engineCoordinator.inventory) { component in
                                HStack(alignment: .top, spacing: 10) {
                                    Image(systemName: component.status == .present ? "checkmark.circle.fill" : "minus.circle")
                                        .foregroundStyle(component.status == .present ? RocramTheme.ok : RocramTheme.textTertiary)
                                        .padding(.top, 2)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(component.name)
                                            .font(.footnote.weight(.semibold))
                                        Text(component.role)
                                            .font(.caption)
                                            .foregroundStyle(RocramTheme.textSecondary)
                                        Text(component.fileName)
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundStyle(RocramTheme.textTertiary)
                                    }
                                    Spacer()
                                    StatusPill(text: component.status == .present ? "Present" : "Missing", tone: component.status == .present ? .ok : .neutral)
                                }
                            }
                            Text("Planned file names are confirmed when the engine is built (Milestone 4). See docs/building.md.")
                                .font(.caption)
                                .foregroundStyle(RocramTheme.textTertiary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    SectionTitle("JIT and launch preconditions")
                    RocramCard {
                        VStack(alignment: .leading, spacing: 10) {
                            InfoRow(label: "JIT", value: model.jitManager.state.title, valueColor: model.jitManager.state.isActive ? RocramTheme.ok : RocramTheme.warning)
                            InfoRow(label: "Engine linked", value: model.engineCoordinator.isEngineLinked ? "Yes" : "No", valueColor: model.engineCoordinator.isEngineLinked ? RocramTheme.ok : RocramTheme.warning)
                            Text("A launch runs these checks in order: engine linked, JIT active, installation on disk, compatibility verdict not blocked. The first failure is shown and logged.")
                                .font(.caption)
                                .foregroundStyle(RocramTheme.textTertiary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .padding(.horizontal, RocramTheme.pagePadding)
            .padding(.bottom, 28)
        }
        .rocramBackground()
        .navigationTitle("Engine")
        .navigationBarTitleDisplayMode(.inline)
    }
}
