import RocramCore
import SwiftUI
import UIKit

/// Overlay for a running engine session: the whole area translates touches
/// into a virtual pointer, with buttons for clicks, scrolling, and keyboard
/// capture. It forwards events to `InputManager`, which sends them to the
/// engine sink when one is attached. Host it over the engine surface.
struct VirtualInputOverlay: View {
    @EnvironmentObject private var model: AppModel
    @State private var lastPoint: CGPoint?
    @State private var keyboardVisible = false
    @State private var captureID = UUID()

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .bottomTrailing) {
                Color.white.opacity(0.001)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                let point = normalized(value.location, in: geometry.size)
                                if lastPoint == nil {
                                    model.inputManager.touchBegan(atNormalized: point)
                                } else {
                                    model.inputManager.touchMoved(toNormalized: point)
                                }
                                lastPoint = point
                            }
                            .onEnded { _ in
                                lastPoint = nil
                                model.inputManager.touchEnded()
                            }
                    )

                if model.settings.input.virtualMouseEnabled {
                    controls
                        .padding(16)
                }
            }
        }
    }

    private var controls: some View {
        VStack(alignment: .trailing, spacing: 10) {
            if keyboardVisible && model.settings.input.virtualKeyboardEnabled {
                KeyCaptureField { key in
                    model.inputManager.keyEvent(key: key, isDown: true)
                    model.inputManager.keyEvent(key: key, isDown: false)
                }
                .frame(width: 1, height: 1)
                .id(captureID)
            }
            HStack(spacing: 10) {
                overlayButton("L") {
                    model.inputManager.click(atNormalized: CGPoint(x: 0.5, y: 0.5), button: .left)
                }
                overlayButton("R") {
                    model.inputManager.click(atNormalized: CGPoint(x: 0.5, y: 0.5), button: .right)
                }
                if model.settings.input.virtualKeyboardEnabled {
                    overlayButton("KB") {
                        keyboardVisible.toggle()
                        captureID = UUID()
                    }
                }
            }
            HStack(spacing: 10) {
                overlayButton("▲") {
                    model.inputManager.scroll(deltaY: 1)
                }
                overlayButton("▼") {
                    model.inputManager.scroll(deltaY: -1)
                }
            }
        }
    }

    private func overlayButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundStyle(RocramTheme.textPrimary)
                .frame(width: 46, height: 46)
                .background(Circle().fill(RocramTheme.surfaceElevated.opacity(0.85)))
                .overlay(Circle().stroke(RocramTheme.stroke, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func normalized(_ point: CGPoint, in size: CGSize) -> CGPoint {
        guard size.width > 0, size.height > 0 else { return .zero }
        return CGPoint(
            x: min(max(point.x / size.width, 0), 1),
            y: min(max(point.y / size.height, 0), 1)
        )
    }
}

/// UIKit text field that reports typed text and backspace as key events and
/// never accumulates text of its own.
final class KeyCaptureTextField: UITextField {
    var onKey: ((String) -> Void)?

    override func insertText(_ text: String) {
        onKey?(text)
    }

    override func deleteBackward() {
        onKey?("\u{8}")
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        false
    }
}

struct KeyCaptureField: UIViewRepresentable {
    let onKey: (String) -> Void

    func makeUIView(context: Context) -> KeyCaptureTextField {
        let field = KeyCaptureTextField()
        field.onKey = onKey
        field.autocorrectionType = .no
        field.autocapitalizationType = .none
        field.spellCheckingType = .no
        field.backgroundColor = .clear
        field.textColor = .clear
        field.tintColor = .clear
        return field
    }

    func updateUIView(_ uiView: KeyCaptureTextField, context: Context) {
        uiView.onKey = onKey
        if !uiView.isFirstResponder {
            uiView.becomeFirstResponder()
        }
    }
}
