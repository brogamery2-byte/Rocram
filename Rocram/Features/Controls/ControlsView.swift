import RocramCore
import SwiftUI

struct ControlsView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                togglesCard
                pointerCard
                keyBindingsCard
                devicesCard
                forwardingCard
            }
            .padding(.horizontal, RocramTheme.pagePadding)
            .padding(.bottom, 28)
        }
        .rocramBackground()
        .navigationTitle("Controls")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: Toggles

    private var togglesCard: some View {
        RocramCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Input translation")
                    .font(.headline)
                toggle("Touch to mouse", detail: "Touches move a virtual pointer; buttons click.", isOn: touchBinding)
                Divider().overlay(RocramTheme.stroke)
                toggle("Virtual mouse buttons", detail: "Shows left, right, scroll, and keyboard buttons over the engine surface.", isOn: virtualMouseBinding)
                Divider().overlay(RocramTheme.stroke)
                toggle("Virtual keyboard input", detail: "Text typed in the overlay is sent as key events.", isOn: virtualKeyboardBinding)
                Divider().overlay(RocramTheme.stroke)
                toggle("Virtual trackpad", detail: "Relative pointer movement instead of absolute.", isOn: trackpadBinding)
                Divider().overlay(RocramTheme.stroke)
                toggle("Studio precision mode", detail: "Slower pointer movement and precise clicks for the Studio editor.", isOn: precisionBinding)
                Divider().overlay(RocramTheme.stroke)
                toggle("Show touch gamepad", detail: "On-screen gamepad layout for gameplay.", isOn: gamepadBinding)
                Divider().overlay(RocramTheme.stroke)
                toggle("Controllers", detail: "Use MFi, Xbox, PlayStation, or other GameController-compatible pads.", isOn: controllerBinding)
            }
        }
    }

    private func toggle(_ title: String, detail: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(RocramTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .tint(RocramTheme.accent)
    }

    private var touchBinding: Binding<Bool> {
        Binding(get: { model.settings.input.touchMouseEnabled }, set: { value in model.updateSettings { $0.input.touchMouseEnabled = value } })
    }
    private var virtualMouseBinding: Binding<Bool> {
        Binding(get: { model.settings.input.virtualMouseEnabled }, set: { value in model.updateSettings { $0.input.virtualMouseEnabled = value } })
    }
    private var virtualKeyboardBinding: Binding<Bool> {
        Binding(get: { model.settings.input.virtualKeyboardEnabled }, set: { value in model.updateSettings { $0.input.virtualKeyboardEnabled = value } })
    }
    private var trackpadBinding: Binding<Bool> {
        Binding(get: { model.settings.input.virtualTrackpadEnabled }, set: { value in model.updateSettings { $0.input.virtualTrackpadEnabled = value } })
    }
    private var precisionBinding: Binding<Bool> {
        Binding(get: { model.settings.input.studioPrecisionMode }, set: { value in model.updateSettings { $0.input.studioPrecisionMode = value } })
    }
    private var gamepadBinding: Binding<Bool> {
        Binding(get: { model.settings.input.showTouchGamepad }, set: { value in model.updateSettings { $0.input.showTouchGamepad = value } })
    }
    private var controllerBinding: Binding<Bool> {
        Binding(get: { model.settings.input.controllerEnabled }, set: { value in model.updateSettings { $0.input.controllerEnabled = value } })
    }

    // MARK: Pointer

    private var pointerCard: some View {
        RocramCard {
            VStack(alignment: .leading, spacing: 14) {
                Text("Pointer")
                    .font(.headline)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Mouse sensitivity")
                            .font(.subheadline)
                        Spacer()
                        Text(String(format: "%.2f×", scaledSensitivity))
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(RocramTheme.textSecondary)
                    }
                    Slider(value: sensitivityBinding, in: 0.2...3.0, step: 0.05)
                        .tint(RocramTheme.accent)
                }
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Scroll speed")
                            .font(.subheadline)
                        Spacer()
                        Text(String(format: "%.2f×", model.settings.input.scrollSpeed))
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(RocramTheme.textSecondary)
                    }
                    Slider(value: scrollBinding, in: 0.2...3.0, step: 0.05)
                        .tint(RocramTheme.accent)
                }
                Text(model.settings.input.studioPrecisionMode
                     ? "Studio precision mode is on: pointer movement is multiplied by 0.35."
                     : "Studio precision mode is off.")
                    .font(.caption)
                    .foregroundStyle(RocramTheme.textTertiary)
            }
        }
    }

    private var scaledSensitivity: Double {
        model.settings.input.mouseSensitivity * (model.settings.input.studioPrecisionMode ? 0.35 : 1.0)
    }

    private var sensitivityBinding: Binding<Double> {
        Binding(get: { model.settings.input.mouseSensitivity }, set: { value in model.updateSettings { $0.input.mouseSensitivity = value } })
    }
    private var scrollBinding: Binding<Double> {
        Binding(get: { model.settings.input.scrollSpeed }, set: { value in model.updateSettings { $0.input.scrollSpeed = value } })
    }

    // MARK: Key bindings

    private var keyBindingsCard: some View {
        let actions = model.settings.input.keyBindings.keys.sorted()
        return VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Keyboard mapping")
            RocramCard {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(actions, id: \.self) { action in
                        HStack(spacing: 10) {
                            Text(action)
                                .font(.footnote)
                                .foregroundStyle(RocramTheme.textSecondary)
                            Spacer(minLength: 8)
                            TextField("Key", text: binding(for: action))
                                .font(.system(.footnote, design: .monospaced))
                                .multilineTextAlignment(.trailing)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .frame(width: 130)
                                .padding(.vertical, 5)
                                .padding(.horizontal, 8)
                                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.05)))
                        }
                    }
                    Button("Reset key bindings") {
                        model.updateSettings { $0.input.keyBindings = InputSettings.defaultKeyBindings }
                    }
                    .buttonStyle(RocramSecondaryButtonStyle())
                }
            }
        }
    }

    private func binding(for action: String) -> Binding<String> {
        Binding(
            get: { model.settings.input.keyBindings[action] ?? "" },
            set: { value in
                model.updateSettings { settings in
                    if value.isEmpty {
                        settings.input.keyBindings[action] = ""
                    } else {
                        settings.input.keyBindings[action] = value
                    }
                }
            }
        )
    }

    // MARK: Devices

    private var devicesCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Connected devices")
            RocramCard {
                VStack(alignment: .leading, spacing: 10) {
                    InfoRow(
                        label: "External keyboard",
                        value: model.inputManager.externalKeyboardConnected ? "Connected" : "Not detected",
                        valueColor: model.inputManager.externalKeyboardConnected ? RocramTheme.ok : RocramTheme.textSecondary
                    )
                    InfoRow(
                        label: "External mouse / trackpad",
                        value: model.inputManager.externalMouseConnected ? "Connected" : "Not detected",
                        valueColor: model.inputManager.externalMouseConnected ? RocramTheme.ok : RocramTheme.textSecondary
                    )
                    InfoRow(
                        label: "Controllers",
                        value: model.inputManager.controllerNames.isEmpty ? "None" : model.inputManager.controllerNames.joined(separator: ", ")
                    )
                    Button {
                        model.inputManager.refreshDevices()
                    } label: {
                        Label("Refresh devices", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(RocramSecondaryButtonStyle())
                    Text("Detection uses GameController (GCKeyboard, GCMouse, GCController). Pair keyboards, mice, and controllers in iOS Settings → Bluetooth.")
                        .font(.caption)
                        .foregroundStyle(RocramTheme.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var forwardingCard: some View {
        RocramCard {
            VStack(alignment: .leading, spacing: 6) {
                Label(
                    model.inputManager.sinkAttached ? "Input bridge attached" : "Input bridge not attached",
                    systemImage: model.inputManager.sinkAttached ? "checkmark.circle.fill" : "info.circle.fill"
                )
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(model.inputManager.sinkAttached ? RocramTheme.ok : RocramTheme.info)
                Text(model.inputManager.sinkAttached
                     ? "Translated pointer and key events are sent to the engine."
                     : "Touch, key, mouse, and controller events are translated in Rocram, but there is no engine to receive them in this build. They are not sent to any other app.")
                    .font(.footnote)
                    .foregroundStyle(RocramTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
