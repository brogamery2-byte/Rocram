import RocramCore
import SwiftUI
import UIKit

struct DeveloperConsoleView: View {
    @EnvironmentObject private var model: AppModel
    @State private var showClearConfirm = false
    @State private var copiedAt: Date?

    private var categoryBinding: Binding<LogCategory?> {
        Binding(
            get: { model.console.selectedCategory },
            set: { model.console.selectedCategory = $0 }
        )
    }

    private var searchBinding: Binding<String> {
        Binding(
            get: { model.console.searchText },
            set: { model.console.searchText = $0 }
        )
    }

    var body: some View {
        ScreenScaffold(title: "Developer", subtitle: "Live logs, diagnostics, and exportable reports") {
            controlsCard
            metaRow
            entriesSection
            exportCard
        }
        .confirmationDialog("Clear the log buffer?", isPresented: $showClearConfirm, titleVisibility: .visible) {
            Button("Clear \(model.console.totalCount) entries", role: .destructive) {
                model.console.clear()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Clearing the console cannot be undone. Exported reports keep the entries you already copied or shared.")
        }
    }

    // MARK: Controls

    private var controlsCard: some View {
        RocramCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.footnote)
                        .foregroundStyle(RocramTheme.textTertiary)
                    TextField("Search logs", text: searchBinding)
                        .font(.footnote)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if !model.console.searchText.isEmpty {
                        Button {
                            model.console.searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(RocramTheme.textTertiary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.05)))

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        severityChip(title: "ALL", active: model.console.selectedSeverities.isEmpty, color: RocramTheme.accent) {
                            model.console.selectedSeverities = []
                        }
                        ForEach(LogSeverity.allCases, id: \.self) { severity in
                            severityChip(
                                title: severity.rawValue,
                                active: model.console.selectedSeverities.contains(severity),
                                color: color(for: severity)
                            ) {
                                toggle(severity)
                            }
                        }
                    }
                    .padding(.vertical, 1)
                }

                HStack {
                    Text("Category")
                        .font(.footnote)
                        .foregroundStyle(RocramTheme.textSecondary)
                    Spacer()
                    Picker("Category", selection: categoryBinding) {
                        Text("All categories").tag(LogCategory?.none)
                        ForEach(LogCategory.allCases, id: \.self) { category in
                            Text(category.displayName).tag(Optional(category))
                        }
                    }
                    .pickerStyle(.menu)
                    .tint(RocramTheme.accent)
                }
            }
        }
    }

    private func severityChip(title: String, active: Bool, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(active ? Color.black.opacity(0.85) : color)
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(Capsule().fill(active ? color : color.opacity(0.12)))
                .overlay(Capsule().stroke(color.opacity(active ? 0 : 0.3), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func toggle(_ severity: LogSeverity) {
        var set = model.console.selectedSeverities
        if set.contains(severity) {
            set.remove(severity)
        } else {
            set.insert(severity)
        }
        model.console.selectedSeverities = set
    }

    private var metaRow: some View {
        HStack(spacing: 12) {
            Text("\(model.console.entries.count) shown · \(model.console.matchingCount) matching · \(model.console.totalCount) stored")
                .font(.caption)
                .foregroundStyle(RocramTheme.textSecondary)
                .lineLimit(2)
            Spacer(minLength: 4)
            Button {
                UIPasteboard.general.string = model.console.copyText()
                copiedAt = Date()
            } label: {
                Label(copiedAt == nil ? "Copy" : "Copied", systemImage: "doc.on.doc")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(RocramTheme.accent)
            }
            .buttonStyle(.plain)
            Button(role: .destructive) {
                showClearConfirm = true
            } label: {
                Label("Clear", systemImage: "trash")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(RocramTheme.danger)
            }
            .buttonStyle(.plain)
            .disabled(model.console.totalCount == 0)
        }
    }

    @ViewBuilder
    private var entriesSection: some View {
        let entries = Array(model.console.entries.reversed())
        if entries.isEmpty {
            RocramCard {
                VStack(alignment: .leading, spacing: 6) {
                    Text(model.console.totalCount == 0 ? "No log entries yet" : "No entries match the filter")
                        .font(.subheadline.weight(.semibold))
                    Text(model.console.totalCount == 0
                         ? "Activity from JIT, memory, performance, input, and installations appears here as it happens."
                         : "Change the severity chips, category, search text, or the minimum level in Settings → Logging.")
                        .font(.footnote)
                        .foregroundStyle(RocramTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } else {
            VStack(spacing: 6) {
                ForEach(entries) { entry in
                    LogRow(entry: entry)
                }
            }
        }
    }

    private var exportCard: some View {
        RocramCard(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Diagnostic report")
                    .font(.subheadline.weight(.semibold))
                Text("The export includes the entries that match the current filter plus device, JIT, memory, engine, and settings state. No pairing file or credential is included.")
                    .font(.caption)
                    .foregroundStyle(RocramTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                ShareLink(item: model.makeDiagnosticReport()) {
                    Label("Export diagnostic report", systemImage: "square.and.arrow.up")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(RocramTheme.surfaceElevated))
                        .foregroundStyle(RocramTheme.textPrimary)
                }
            }
        }
    }

    private func color(for severity: LogSeverity) -> Color {
        switch severity {
        case .debug: return RocramTheme.textSecondary
        case .info: return RocramTheme.info
        case .warning: return RocramTheme.warning
        case .error, .critical: return RocramTheme.danger
        }
    }
}

struct LogRow: View {
    let entry: LogEntry

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text(entry.severity.rawValue)
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundStyle(color)
                .frame(width: 58, alignment: .leading)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.message)
                    .font(.footnote)
                    .foregroundStyle(RocramTheme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("\(entry.category.rawValue) · \(entry.timestamp.formatted(date: .omitted, time: .standard))")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(RocramTheme.textTertiary)
                if !entry.metadata.isEmpty {
                    Text(entry.metadata.keys.sorted().map { "\($0)=\(entry.metadata[$0] ?? "")" }.joined(separator: "  "))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(RocramTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(RocramTheme.surface.opacity(0.75)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(RocramTheme.stroke, lineWidth: 1))
    }

    private var color: Color {
        switch entry.severity {
        case .debug: return RocramTheme.textSecondary
        case .info: return RocramTheme.info
        case .warning: return RocramTheme.warning
        case .error, .critical: return RocramTheme.danger
        }
    }
}
