import RocramCore
import SwiftUI

struct PerformanceView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ScreenScaffold(title: "Performance", subtitle: "Profiles, live monitors, and graphics settings for the engine") {
            profileSection
            monitorsSection
            sessionSection
            graphicsSection
            measurementNote
        }
    }

    // MARK: Profiles

    private var profileSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Performance profile")
            HStack(spacing: 10) {
                ForEach(PerformanceProfile.allCases, id: \.self) { profile in
                    Button {
                        model.applyProfile(profile)
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(profile.displayName)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(model.settings.profile == profile ? RocramTheme.textPrimary : RocramTheme.textSecondary)
                            Text(profileHint(profile))
                                .font(.caption2)
                                .foregroundStyle(RocramTheme.textTertiary)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, minHeight: 72, alignment: .topLeading)
                        .padding(12)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(model.settings.profile == profile ? RocramTheme.accent.opacity(0.16) : RocramTheme.surface)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(model.settings.profile == profile ? RocramTheme.accent.opacity(0.7) : RocramTheme.stroke, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            Text(model.settings.profile.summary)
                .font(.footnote)
                .foregroundStyle(RocramTheme.textSecondary)
        }
    }

    private func profileHint(_ profile: PerformanceProfile) -> String {
        switch profile {
        case .performance: return "0.6× scale · 30 FPS · low effects"
        case .balanced: return "0.8× scale · 40 FPS · medium"
        case .quality: return "1.0× scale · 60 FPS · high"
        }
    }

    // MARK: Monitors

    private var monitorsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Live monitors")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                StatTile(
                    title: "Session FPS",
                    value: sessionFPS,
                    subtitle: model.performanceMonitor.isSessionActive ? "target \(model.settings.graphics.fpsLimit) FPS" : "no active session",
                    icon: "gauge.with.dots.needle.67percent",
                    tint: RocramTheme.accent
                )
                StatTile(
                    title: "App CPU",
                    value: cpuValue,
                    subtitle: cpuSubtitle,
                    icon: "cpu",
                    tint: RocramTheme.violet
                )
                StatTile(
                    title: "Footprint",
                    value: memoryValue,
                    subtitle: "phys_footprint",
                    icon: "memorychip.fill",
                    tint: RocramTheme.ok
                )
                StatTile(
                    title: "Available",
                    value: availableValue,
                    subtitle: "before the app limit",
                    icon: "arrow.down.circle.fill",
                    tint: RocramTheme.info
                )
                StatTile(
                    title: "Thermal",
                    value: PerformanceMonitor.name(for: model.performanceMonitor.thermalState),
                    subtitle: "ProcessInfo.thermalState",
                    icon: "thermometer.medium",
                    tint: thermalTint
                )
                StatTile(
                    title: "Display link",
                    value: displayValue,
                    subtitle: "app UI refresh, not game FPS",
                    icon: "display",
                    tint: RocramTheme.textSecondary
                )
            }
        }
    }

    private var sessionFPS: String {
        guard let stats = model.performanceMonitor.frameStatistics else { return "—" }
        return String(format: "%.1f", stats.fps)
    }

    private var cpuValue: String {
        guard let cpu = model.performanceMonitor.cpu else { return "—" }
        return String(format: "%.0f%%", cpu.percentOfOneCore)
    }

    private var cpuSubtitle: String {
        guard let cpu = model.performanceMonitor.cpu else { return "this app · measuring" }
        return String(format: "this app · %.1f%% of all cores · %d threads", cpu.percentOfAllCores, cpu.threadCount)
    }

    private var memoryValue: String {
        guard let snapshot = model.memoryMonitor.snapshot else { return "—" }
        return ByteFormat.string(snapshot.footprintBytes)
    }

    private var availableValue: String {
        guard let snapshot = model.memoryMonitor.snapshot else { return "—" }
        return ByteFormat.string(snapshot.availableBytes)
    }

    private var displayValue: String {
        guard let rate = model.performanceMonitor.displayRefreshRate else { return "—" }
        return String(format: "%.0f Hz", rate)
    }

    private var thermalTint: Color {
        switch model.performanceMonitor.thermalState {
        case .nominal: return RocramTheme.ok
        case .fair: return RocramTheme.info
        case .serious: return RocramTheme.warning
        case .critical: return RocramTheme.danger
        @unknown default: return RocramTheme.textSecondary
        }
    }

    // MARK: Session

    private var sessionSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Engine session")
            RocramCard {
                if model.performanceMonitor.isSessionActive, let stats = model.performanceMonitor.frameStatistics {
                    VStack(alignment: .leading, spacing: 10) {
                        InfoRow(label: "FPS", value: String(format: "%.1f", stats.fps), mono: true)
                        InfoRow(label: "Average frame time", value: String(format: "%.2f ms", stats.averageFrameTimeMs), mono: true)
                        InfoRow(label: "p95 frame time", value: String(format: "%.2f ms", stats.p95FrameTimeMs), mono: true)
                        InfoRow(label: "Worst frame time", value: String(format: "%.2f ms", stats.worstFrameTimeMs), mono: true)
                        InfoRow(label: "Late frames", value: "\(stats.lateFrameCount) of \(stats.sampleCount)", mono: true)
                        Button("Stop session") {
                            model.stopSession()
                        }
                        .buttonStyle(RocramSecondaryButtonStyle())
                    }
                } else if model.performanceMonitor.isSessionActive {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Session running. Waiting for frame reports from the engine…")
                            .font(.footnote)
                            .foregroundStyle(RocramTheme.textSecondary)
                        Button("Stop session") {
                            model.stopSession()
                        }
                        .buttonStyle(RocramSecondaryButtonStyle())
                    }
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("No active session")
                            .font(.subheadline.weight(.semibold))
                        Text("Frame statistics appear here only when the engine reports presented frames. Until the emulation engine is linked and running, session FPS stays empty instead of showing a made-up number.")
                            .font(.footnote)
                            .foregroundStyle(RocramTheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    // MARK: Graphics

    private var graphicsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Graphics and limits")
            RocramCard {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text("FPS limit")
                            .font(.subheadline)
                        Spacer()
                        Picker("FPS limit", selection: fpsBinding) {
                            ForEach(GraphicsSettings.allowedFPSLimits, id: \.self) { limit in
                                Text("\(limit) FPS").tag(limit)
                            }
                        }
                        .pickerStyle(.menu)
                        .tint(RocramTheme.accent)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Internal resolution")
                                .font(.subheadline)
                            Spacer()
                            Text("\(Int((model.settings.graphics.resolutionScale * 100).rounded()))%")
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(RocramTheme.textSecondary)
                        }
                        Slider(value: resolutionBinding, in: 0.5...1.0, step: 0.05)
                            .tint(RocramTheme.accent)
                    }
                    HStack {
                        Text("Graphics quality")
                            .font(.subheadline)
                        Spacer()
                        Picker("Graphics quality", selection: qualityBinding) {
                            ForEach(GraphicsQuality.allCases, id: \.self) { quality in
                                Text(quality.displayName).tag(quality)
                            }
                        }
                        .pickerStyle(.menu)
                        .tint(RocramTheme.accent)
                    }
                    HStack {
                        Text("MSAA")
                            .font(.subheadline)
                        Spacer()
                        Picker("MSAA", selection: msaaBinding) {
                            ForEach(GraphicsSettings.allowedMSAASamples, id: \.self) { samples in
                                Text("\(samples)×").tag(samples)
                            }
                        }
                        .pickerStyle(.menu)
                        .tint(RocramTheme.accent)
                    }
                    Toggle("Shadows", isOn: shadowsBinding)
                        .font(.subheadline)
                        .tint(RocramTheme.accent)
                    Text("These values are passed to the engine when a session starts. The app cannot confirm their effect until an engine session runs.")
                        .font(.caption)
                        .foregroundStyle(RocramTheme.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var fpsBinding: Binding<Int> {
        Binding(get: { model.settings.graphics.fpsLimit }, set: { value in model.updateSettings { $0.graphics.fpsLimit = value } })
    }

    private var resolutionBinding: Binding<Double> {
        Binding(get: { model.settings.graphics.resolutionScale }, set: { value in model.updateSettings { $0.graphics.resolutionScale = value } })
    }

    private var qualityBinding: Binding<GraphicsQuality> {
        Binding(get: { model.settings.graphics.quality }, set: { value in model.updateSettings { $0.graphics.quality = value } })
    }

    private var msaaBinding: Binding<Int> {
        Binding(get: { model.settings.graphics.msaaSamples }, set: { value in model.updateSettings { $0.graphics.msaaSamples = value } })
    }

    private var shadowsBinding: Binding<Bool> {
        Binding(get: { model.settings.graphics.shadowsEnabled }, set: { value in model.updateSettings { $0.graphics.shadowsEnabled = value } })
    }

    private var measurementNote: some View {
        RocramCard {
            VStack(alignment: .leading, spacing: 6) {
                Label("No measured FPS yet", systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(RocramTheme.warning)
                Text("The 30–40 FPS target has not been measured on an iPhone 13 Pro Max. Results depend on the engine build, the scene, and thermal limits. Rocram shows only values measured at run time.")
                    .font(.footnote)
                    .foregroundStyle(RocramTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
