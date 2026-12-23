import RocramCore
import SwiftUI
import UniformTypeIdentifiers

/// JIT management. Every status shown here comes from JITManager's real checks.
struct JITView: View {
    @EnvironmentObject private var model: AppModel
    @State private var importingPairingFile = false

    private var methodBinding: Binding<JITMethod> {
        Binding(
            get: { model.settings.jit.method },
            set: { value in model.updateSettings { $0.jit.method = value } }
        )
    }

    private var forceScriptBinding: Binding<Bool> {
        Binding(
            get: { model.settings.jit.forceScript },
            set: { value in model.updateSettings { $0.jit.forceScript = value } }
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                statusCard
                actionCard
                methodCard
                if model.settings.jit.method == .builtInStikJIT {
                    pairingCard
                }
                diagnosticsCard
                instructionsCard
                limitsCard
            }
            .padding(.horizontal, RocramTheme.pagePadding)
            .padding(.bottom, 28)
        }
        .rocramBackground()
        .navigationTitle("JIT")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(
            isPresented: $importingPairingFile,
            allowedContentTypes: [.propertyList, .data]
        ) { result in
            switch result {
            case .success(let url):
                model.importPairingFile(url)
            case .failure(let error):
                model.jitManager.reportImportFailure(error.localizedDescription)
            }
        }
    }

    // MARK: Status

    private var statusCard: some View {
        RocramCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("JIT status")
                            .font(.headline)
                        Text("Executable memory for the CPU translator")
                            .font(.caption)
                            .foregroundStyle(RocramTheme.textTertiary)
                    }
                    Spacer()
                    StatusPill(text: model.jitManager.state.title, tone: tone)
                }
                Text(model.jitManager.state.detail)
                    .font(.footnote)
                    .foregroundStyle(RocramTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var tone: StatusPill.Tone {
        switch model.jitManager.state {
        case .active: return .ok
        case .unavailable: return .warning
        case .failed: return .danger
        }
    }

    private var actionCard: some View {
        RocramCard {
            VStack(alignment: .leading, spacing: 10) {
                if model.jitManager.isEnabling {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Waiting for JIT…")
                            .font(.subheadline.weight(.semibold))
                    }
                    Text(waitingText)
                        .font(.footnote)
                        .foregroundStyle(RocramTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Cancel wait") {
                        model.jitManager.cancelWaiting()
                    }
                    .buttonStyle(RocramSecondaryButtonStyle())
                } else {
                    Button {
                        Task { await model.enableJIT() }
                    } label: {
                        Text(model.jitManager.state.isActive ? "JIT is active" : "Enable JIT")
                    }
                    .buttonStyle(RocramPrimaryButtonStyle())
                    .disabled(model.jitManager.state.isActive)
                }
                if let message = model.jitManager.helperMessage {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(model.jitManager.helperMessageIsError ? RocramTheme.danger : RocramTheme.ok)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button {
                    Task { await model.jitManager.refreshTXMStatus() }
                } label: {
                    Label("Refresh TXM status", systemImage: "arrow.clockwise")
                }
                .buttonStyle(RocramSecondaryButtonStyle())
                Button {
                    model.jitManager.refresh()
                } label: {
                    Label("Run diagnostics again", systemImage: "arrow.clockwise")
                }
                .buttonStyle(RocramSecondaryButtonStyle())
            }
        }
    }

    private var waitingText: String {
        switch model.settings.jit.method {
        case .builtInStikJIT:
            return "Keep Rocram in the foreground. The built-in helper attaches within 90 seconds. Without TXM, Rocram then runs the self-test. With TXM/SPTM, Rocram prepares a region through the universal JIT script, runs the test, and detaches."
        case .stikDebug:
            return "Keep Rocram in the foreground. StikDebug must attach within 90 seconds. Rocram checks the self-test every quarter second and reports the result here."
        case .waitForDebugger:
            return "Keep Rocram in the foreground. An external debugger must attach within 90 seconds. Rocram checks the self-test every quarter second and reports the result here."
        }
    }

    // MARK: Built-in StikJIT

    private var pairingCard: some View {
        let d = model.jitManager.diagnostics
        return VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Built-in StikJIT setup")
            RocramCard {
                VStack(alignment: .leading, spacing: 10) {
                    InfoRow(
                        label: "Pairing file",
                        value: d.pairingImported ? "Imported" : "Not imported",
                        valueColor: d.pairingImported ? RocramTheme.ok : RocramTheme.warning
                    )
                    InfoRow(
                        label: "JIT helper",
                        value: d.builtInHelperBundled ? "Bundled" : "Not bundled",
                        valueColor: d.builtInHelperBundled ? RocramTheme.ok : RocramTheme.warning
                    )
                    Button {
                        importingPairingFile = true
                    } label: {
                        Label("Import pairing file", systemImage: "doc.badge.plus")
                    }
                    .buttonStyle(RocramSecondaryButtonStyle())

                    Button {
                        Task { await model.prepareBuiltInJIT() }
                    } label: {
                        if model.jitManager.isPreparing {
                            Text("Checking setup…")
                        } else {
                            Label("Check setup", systemImage: "checkmark.shield")
                        }
                    }
                    .buttonStyle(RocramSecondaryButtonStyle())
                    .disabled(model.jitManager.isPreparing || !d.pairingImported)

                    if d.pairingImported {
                        Button(role: .destructive) {
                            model.jitManager.removePairingFile()
                        } label: {
                            Label("Remove pairing file", systemImage: "trash")
                        }
                        .buttonStyle(RocramSecondaryButtonStyle())
                    }

                    Button(role: .destructive) {
                        Task { await model.resetDDICache() }
                    } label: {
                        Label("Reset Developer Disk Image", systemImage: "arrow.counterclockwise")
                    }
                    .buttonStyle(RocramSecondaryButtonStyle())
                }
            }
        }
    }

    // MARK: Method

    private var methodCard: some View {
        RocramCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Activation method")
                    .font(.headline)
                Picker("Method", selection: methodBinding) {
                    ForEach(JITMethod.allCases, id: \.self) { method in
                        Text(methodLabel(method)).tag(method)
                    }
                }
                .pickerStyle(.menu)
                .tint(RocramTheme.accent)
                .frame(maxWidth: .infinity, alignment: .leading)

                Toggle(isOn: forceScriptBinding) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Force JIT script")
                            .font(.subheadline)
                        Text("Send the universal.js script even when TXM is not reported. Off by default.")
                            .font(.caption)
                            .foregroundStyle(RocramTheme.textSecondary)
                    }
                }
                .tint(RocramTheme.accent)
            }
        }
    }

    private func methodLabel(_ method: JITMethod) -> String {
        switch method {
        case .stikDebug:
            return "StikDebug (separate app)"
        case .builtInStikJIT:
            return model.jitManager.diagnostics.builtInHelperBundled
                ? "Built-in StikJIT (recommended)"
                : "Built-in StikJIT (not bundled)"
        case .waitForDebugger:
            return "Wait for Debugger"
        }
    }

    // MARK: Diagnostics

    private var diagnosticsCard: some View {
        let d = model.jitManager.diagnostics
        return VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Diagnostics")
            RocramCard {
                VStack(alignment: .leading, spacing: 10) {
                    InfoRow(
                        label: "get-task-allow",
                        value: d.hasGetTaskAllow.map { $0 ? "Present" : "Missing" } ?? "Unknown",
                        valueColor: d.hasGetTaskAllow == true ? RocramTheme.ok : RocramTheme.warning
                    )
                    InfoRow(label: "Debugger attached", value: d.isDebugged ? "Yes" : "No",
                            valueColor: d.isDebugged ? RocramTheme.ok : RocramTheme.textSecondary)
                    InfoRow(label: "MAP_JIT mapping", value: d.mappingSucceeded ? "Permitted" : "Denied",
                            valueColor: d.mappingSucceeded ? RocramTheme.ok : RocramTheme.warning)
                    InfoRow(label: "Self-test", value: d.executionTestResult)
                    InfoRow(label: "TXM / SPTM", value: d.txmStatus.rawValue)
                    InfoRow(label: "StikDebug", value: d.stikDebugInstalled ? "Installed" : "Not installed",
                            valueColor: d.stikDebugInstalled ? RocramTheme.ok : RocramTheme.textSecondary)
                    InfoRow(label: "StikJIT helper", value: d.builtInHelperBundled ? "Bundled" : "Not bundled")
                    InfoRow(label: "Pairing file", value: d.pairingImported ? "Imported" : "Not imported")
                    InfoRow(label: "LiveContainer", value: d.runningInLiveContainer ? "Yes" : "No")
                    InfoRow(label: "iOS", value: d.osVersion)
                    InfoRow(label: "Device", value: DeviceIdentity.deviceDescription)
                    Text(d.mappingDetail)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(RocramTheme.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: Instructions

    private var instructionsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("How to enable JIT")
            RocramCard {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(instructions.enumerated()), id: \.offset) { index, line in
                        HStack(alignment: .top, spacing: 10) {
                            Text("\(index + 1)")
                                .font(.caption.weight(.bold).monospacedDigit())
                                .foregroundStyle(RocramTheme.accent)
                                .frame(width: 16, alignment: .leading)
                            Text(line)
                                .font(.footnote)
                                .foregroundStyle(RocramTheme.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
    }

    private var instructions: [String] {
        switch model.settings.jit.method {
        case .stikDebug:
            return [
                "Install StikDebug on this iPhone and import this device's pairing file. On iOS 17.4 to 26 the pairing file comes from a computer; iOS 27 and later can pair on the device.",
                "Install and connect LocalDevVPN. StikDebug reaches the device's lockdownd through its loopback (10.7.0.1). Turn off cellular data while LocalDevVPN connects.",
                "Enable Developer Mode in Settings → Privacy & Security.",
                "Tap Enable JIT above. Rocram opens StikDebug's stikdebug://enable-jit URL with its bundle ID and process ID. StikDebug needs its own pairing file import.",
                "StikDebug attaches a debugger. Rocram then runs the self-test (and the TXM region test where needed) and reports Active only if generated ARM64 code really ran."
            ]
        case .builtInStikJIT:
            return [
                "Use an installation that keeps get-task-allow (Xcode development signing, SideStore, AltStore, Sideloadly), with Developer Mode on.",
                "Get this iPhone's pairing file from a computer (for example iloader or idevice_pair) and import it above. Rocram keeps it at Documents/StikJIT/pairingFile.plist and never logs it. On iOS 17.4 to 26 you cannot make the pairing file on the phone.",
                "Install and connect LocalDevVPN. It reaches the device's lockdownd through its loopback (10.7.0.1). Turn off cellular data while LocalDevVPN connects.",
                "Tap Check setup. The built-in helper checks LocalDevVPN, downloads and mounts the Developer Disk Image when needed, and reads TXM/SPTM status.",
                "Tap Enable JIT. The helper attaches a debugger through StikJIT.framework. Rocram then runs the self-test and reports Active only if generated ARM64 code really ran.",
                "If setup keeps failing, reboot the iPhone, or tap Reset Developer Disk Image. Inside LiveContainer, select StikDebug instead."
            ]
        case .waitForDebugger:
            return [
                "Tap Enable JIT. Rocram waits up to 90 seconds for a debugger to attach to its process.",
                "Attach an external debugger from a computer (Xcode or another tool). On iOS 26 with TXM, debugger attachment alone is not enough: executable regions must be prepared with the universal.js script.",
                "Rocram marks JIT Active only after the self-test executes generated code."
            ]
        }
    }

    private var limitsCard: some View {
        RocramCard {
            VStack(alignment: .leading, spacing: 8) {
                Label("Why this is not on the App Store", systemImage: "info.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(RocramTheme.info)
                Text("iOS allows executable memory only for a debugger-attached app signed with get-task-allow. Apple does not give this entitlement to ordinary App Store apps. A free Apple ID signature expires after 7 days; refresh it with your sideloading tool.")
                    .font(.footnote)
                    .foregroundStyle(RocramTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
