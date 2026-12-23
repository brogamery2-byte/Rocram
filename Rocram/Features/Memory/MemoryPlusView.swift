import RocramCore
import SwiftUI

struct MemoryPlusView: View {
    @EnvironmentObject private var model: AppModel

    private var enabledBinding: Binding<Bool> {
        Binding(
            get: { model.settings.memory.enabled },
            set: { value in model.updateSettings { $0.memory.enabled = value } }
        )
    }

    var body: some View {
        ScreenScaffold(title: "Memory+", subtitle: "Lower memory use and react to memory pressure before iOS ends the app") {
            toggleCard
            readingsSection
            cachesSection
            activitySection
            limitsCard
        }
    }

    // MARK: Toggle

    private var toggleCard: some View {
        RocramCard {
            VStack(alignment: .leading, spacing: 12) {
                Toggle(isOn: enabledBinding) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Memory+")
                            .font(.headline)
                        Text(model.settings.memory.enabled ? "On: caches shrink as memory gets tight" : "Off: caches keep their size")
                            .font(.footnote)
                            .foregroundStyle(RocramTheme.textSecondary)
                    }
                }
                .tint(RocramTheme.accent)
                Divider().overlay(RocramTheme.stroke)
                HStack(spacing: 10) {
                    InfoRow(label: "Level", value: model.memoryMonitor.snapshot?.level.displayName ?? "—")
                    Spacer(minLength: 0)
                }
                HStack(spacing: 10) {
                    compactFact("Trim to 70% at ≤ 25% available")
                    compactFact("40% at ≤ 10%")
                    compactFact("10% at ≤ 5%")
                }
            }
        }
    }

    private func compactFact(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .medium, design: .rounded))
            .foregroundStyle(RocramTheme.textSecondary)
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.04)))
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Readings

    private var readingsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Live memory")
            if let snapshot = model.memoryMonitor.snapshot {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    StatTile(title: "Footprint", value: ByteFormat.string(snapshot.footprintBytes), subtitle: "charged by jetsam", icon: "square.stack.3d.down.right.fill")
                    StatTile(title: "Available", value: ByteFormat.string(snapshot.availableBytes), subtitle: model.memoryMonitor.availableMemoryIsAuthoritative ? "os_proc_available_memory" : "estimate (API missing)", icon: "arrow.down.circle.fill", tint: RocramTheme.ok)
                    StatTile(title: "Compressed", value: ByteFormat.string(snapshot.compressedBytes), subtitle: "system memory compressor", icon: "arrow.triangle.2.circlepath", tint: RocramTheme.info)
                    StatTile(title: "Physical RAM", value: ByteFormat.string(snapshot.physicalBytes), subtitle: "device total, not app budget", icon: "iphone", tint: RocramTheme.textSecondary)
                }
                Text(String(format: "Available memory is %.1f%% of physical RAM. This value can change at any time.", snapshot.availableFraction * 100))
                    .font(.caption)
                    .foregroundStyle(RocramTheme.textTertiary)
            } else {
                RocramCard {
                    Text("Waiting for the first memory reading…")
                        .font(.footnote)
                        .foregroundStyle(RocramTheme.textSecondary)
                }
            }
        }
    }

    // MARK: Caches

    private var cachesSection: some View {
        let caches = model.memoryPlusManager.cacheSnapshot()
        return VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Registered caches")
            RocramCard {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(caches, id: \.name) { cache in
                        HStack {
                            Text(cache.name)
                                .font(.subheadline)
                            Spacer()
                            Text("\(ByteFormat.string(Int64(cache.bytes))) (estimated)")
                                .font(.footnote)
                                .foregroundStyle(RocramTheme.textSecondary)
                        }
                    }
                    Button {
                        model.memoryPlusManager.trimNow()
                    } label: {
                        Label("Trim caches now", systemImage: "scissors")
                    }
                    .buttonStyle(RocramSecondaryButtonStyle())
                    Text("The log buffer estimate counts 256 bytes per entry. Manifest sizes are estimates. Engine texture memory joins this list when the engine is linked.")
                        .font(.caption)
                        .foregroundStyle(RocramTheme.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: Activity

    private var activitySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Memory+ activity")
            RocramCard {
                VStack(alignment: .leading, spacing: 10) {
                    if let action = model.memoryPlusManager.lastAction {
                        InfoRow(label: "Last action", value: action)
                    } else {
                        Text("No trim has run yet.")
                            .font(.footnote)
                            .foregroundStyle(RocramTheme.textSecondary)
                    }
                    InfoRow(label: "Trims", value: "\(model.memoryPlusManager.trimCount)")
                    InfoRow(label: "Bytes freed (total)", value: ByteFormat.string(Int64(model.memoryPlusManager.totalFreedBytes)))
                    if !model.memoryPlusManager.lastTrims.isEmpty {
                        Divider().overlay(RocramTheme.stroke)
                        ForEach(model.memoryPlusManager.lastTrims) { result in
                            HStack {
                                Text(result.cacheName)
                                    .font(.footnote)
                                    .foregroundStyle(RocramTheme.textSecondary)
                                Spacer()
                                Text("\(ByteFormat.string(Int64(result.bytesBefore))) → \(ByteFormat.string(Int64(result.bytesAfter)))")
                                    .font(.footnote.monospacedDigit())
                            }
                        }
                    }
                }
            }
        }
    }

    private var limitsCard: some View {
        RocramCard {
            VStack(alignment: .leading, spacing: 8) {
                Label("What Memory+ cannot do", systemImage: "nosign")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(RocramTheme.warning)
                Text("Memory+ cannot add physical RAM, raise the iOS memory limit, create swap, or stop jetsam. iOS decides the app's memory limit and can end the app under pressure. Memory+ only frees cached data earlier and keeps the footprint smaller.")
                    .font(.footnote)
                    .foregroundStyle(RocramTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
