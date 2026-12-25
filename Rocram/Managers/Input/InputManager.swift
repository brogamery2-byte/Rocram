import RocramCore
import Foundation
import UIKit
import GameController
import Combine

// MARK: - Events

enum PointerButton {
    case left
    case right
}

enum PointerEventKind: Equatable {
    case move
    case buttonDown(PointerButton)
    case buttonUp(PointerButton)
    case scroll
}

struct PointerEvent: Equatable {
    let kind: PointerEventKind
    /// Pointer position in the engine surface, 0 ... 1.
    let normalizedX: Double
    let normalizedY: Double
    /// Movement delta in surface pixels (already scaled by sensitivity).
    let deltaX: Double
    let deltaY: Double
    let timestamp: TimeInterval
}

struct KeyEvent: Equatable {
    let key: String
    let isDown: Bool
    let modifiers: Set<String>
    let timestamp: TimeInterval
}

/// Receives translated input. Implemented by the engine bridge when linked.
@MainActor
protocol EngineInputSink: AnyObject {
    func sendPointer(_ event: PointerEvent)
    func sendKey(_ event: KeyEvent)
}

// MARK: - Manager

/// Translates touch into a pointer, tracks external keyboards, mice, and
/// controllers, and forwards events to the engine sink when one is attached.
/// Without an engine, events are counted and logged but not sent anywhere.
@MainActor
final class InputManager: ObservableObject {
    @Published private(set) var externalKeyboardConnected = false
    @Published private(set) var externalMouseConnected = false
    @Published private(set) var controllerNames: [String] = []
    @Published private(set) var forwardedEventCount = 0
    @Published private(set) var sinkAttached = false

    weak var sink: EngineInputSink? {
        didSet { sinkAttached = sink != nil }
    }

    private var settings = InputSettings()
    private let log: CategoryLogger
    private var observers: [NSObjectProtocol] = []
    private var lastTouchNormalized: CGPoint?
    private var surfaceSize = CGSize(width: 1920, height: 1080)

    init(log: CategoryLogger) {
        self.log = log
        startObserving()
    }

    deinit {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    func configure(settings: InputSettings) {
        self.settings = settings
    }

    /// Logical pointer area in pixels; used to turn normalized movement into
    /// pixel deltas. The engine updates this when a session surface is created.
    func setSurfaceSize(_ size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        surfaceSize = size
    }

    // MARK: Device detection

    private func startObserving() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: .GCKeyboardDidConnect,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refreshDevices() }
        })
        observers.append(center.addObserver(
            forName: .GCKeyboardDidDisconnect,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refreshDevices() }
        })
        observers.append(center.addObserver(
            forName: .GCMouseDidConnect,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refreshDevices() }
        })
        observers.append(center.addObserver(
            forName: .GCMouseDidDisconnect,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refreshDevices() }
        })
        observers.append(center.addObserver(
            forName: .GCControllerDidConnect,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refreshDevices() }
        })
        observers.append(center.addObserver(
            forName: .GCControllerDidDisconnect,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refreshDevices() }
        })
        refreshDevices()
    }

    func refreshDevices() {
        let keyboard = GCKeyboard.coalesced != nil
        let mouse = GCMouse.current != nil || !GCMouse.mice().isEmpty
        let controllers = GCController.controllers().compactMap { $0.vendorName ?? $0.productCategory }
        if keyboard != externalKeyboardConnected {
            log.info("External keyboard \(keyboard ? "connected" : "disconnected")")
        }
        if mouse != externalMouseConnected {
            log.info("External mouse \(mouse ? "connected" : "disconnected")")
        }
        if controllers != controllerNames {
            log.info("Controllers changed", ["count": String(controllers.count)])
        }
        externalKeyboardConnected = keyboard
        externalMouseConnected = mouse
        controllerNames = controllers
    }

    // MARK: Touch to pointer

    private var movementScale: Double {
        let precision = settings.studioPrecisionMode ? 0.35 : 1.0
        return movementScaleBase * precision
    }

    private var movementScaleBase: Double {
        max(0.05, settings.mouseSensitivity)
    }

    /// A touch begins. The first touch does not move the pointer.
    func touchBegan(atNormalized point: CGPoint) {
        guard settings.touchMouseEnabled || settings.studioPrecisionMode else { return }
        lastTouchNormalized = point
        emit(PointerEvent(
            kind: .move,
            normalizedX: Double(point.x),
            normalizedY: Double(point.y),
            deltaX: 0,
            deltaY: 0,
            timestamp: CACurrentMediaTime()
        ))
    }

    func touchMoved(toNormalized point: CGPoint) {
        guard settings.touchMouseEnabled || settings.studioPrecisionMode else { return }
        defer { lastTouchNormalized = point }
        guard let last = lastTouchNormalized else { return }
        let dx = Double(point.x - last.x) * Double(surfaceSize.width) * movementScale
        let dy = Double(point.y - last.y) * Double(surfaceSize.height) * movementScale
        emit(PointerEvent(
            kind: .move,
            normalizedX: Double(point.x),
            normalizedY: Double(point.y),
            deltaX: dx,
            deltaY: dy,
            timestamp: CACurrentMediaTime()
        ))
    }

    func touchEnded() {
        lastTouchNormalized = nil
    }

    func click(atNormalized point: CGPoint, button: PointerButton) {
        let time = CACurrentMediaTime()
        let base = PointerEvent(
            kind: .move,
            normalizedX: Double(point.x),
            normalizedY: Double(point.y),
            deltaX: 0,
            deltaY: 0,
            timestamp: time
        )
        let down = PointerEvent(
            kind: .buttonDown(button),
            normalizedX: Double(point.x),
            normalizedY: Double(point.y),
            deltaX: 0,
            deltaY: 0,
            timestamp: time
        )
        let up = PointerEvent(
            kind: .buttonUp(button),
            normalizedX: Double(point.x),
            normalizedY: Double(point.y),
            deltaX: 0,
            deltaY: 0,
            timestamp: time + 0.05
        )
        emit(base)
        emit(down)
        emit(up)
    }

    func scroll(deltaY: Double) {
        let scaled = deltaY * settings.scrollSpeed * 120.0
        emit(PointerEvent(
            kind: .scroll,
            normalizedX: 0.5,
            normalizedY: 0.5,
            deltaX: 0,
            deltaY: scaled,
            timestamp: CACurrentMediaTime()
        ))
    }

    // MARK: Keyboard

    func keyEvent(key: String, isDown: Bool, modifiers: Set<String> = []) {
        let event = KeyEvent(key: key, isDown: isDown, modifiers: modifiers, timestamp: CACurrentMediaTime())
        if let sink {
            sink.sendKey(event)
            forwardedEventCount += 1
        }
    }

    /// Translates a physical keyboard press with the current key bindings into
    /// an engine key event. Returns the action name when one matched.
    @discardableResult
    func handleBoundKey(_ key: String, isDown: Bool) -> String? {
        let normalized = key.uppercased()
        let match = settings.keyBindings.first { action, bound in
            let boundKey = bound.split(separator: "+").last.map(String.init)?.uppercased() ?? bound.uppercased()
            return boundKey == normalized
        }
        guard let action = match?.key else {
            keyEvent(key: key, isDown: isDown)
            return nil
        }
        keyEvent(key: key, isDown: isDown)
        return action
    }

    private func emit(_ event: PointerEvent) {
        if let sink {
            sink.sendPointer(event)
            forwardedEventCount += 1
        }
    }
}
