import Foundation

// MARK: - Enums

public enum PerformanceProfile: String, Codable, CaseIterable, Sendable {
    case performance
    case balanced
    case quality

    public var displayName: String {
        switch self {
        case .performance: return "Performance"
        case .balanced: return "Balanced"
        case .quality: return "Quality"
        }
    }

    public var summary: String {
        switch self {
        case .performance: return "Prioritise frame rate and reduce graphical overhead."
        case .balanced: return "Balance performance and visual quality."
        case .quality: return "Prioritise visual quality when hardware permits."
        }
    }
}

public enum GraphicsQuality: String, Codable, CaseIterable, Sendable {
    case low
    case medium
    case high

    public var displayName: String { rawValue.capitalized }
}

public enum JITMethod: String, Codable, CaseIterable, Sendable {
    case stikDebug
    case builtInStikJIT
    case waitForDebugger

    public var displayName: String {
        switch self {
        case .stikDebug: return "StikDebug"
        case .builtInStikJIT: return "Built-in StikJIT"
        case .waitForDebugger: return "Wait for Debugger"
        }
    }
}

// MARK: - Sections

public struct GraphicsSettings: Codable, Equatable, Sendable {
    /// Internal render scale, 0.5 ... 1.0. The engine renders at this scale and upscales.
    public var resolutionScale: Double
    /// Frame cap passed to the engine and used for pacing checks.
    public var fpsLimit: Int
    public var quality: GraphicsQuality
    public var msaaSamples: Int
    public var shadowsEnabled: Bool

    public init(
        resolutionScale: Double = 0.8,
        fpsLimit: Int = 40,
        quality: GraphicsQuality = .medium,
        msaaSamples: Int = 1,
        shadowsEnabled: Bool = true
    ) {
        self.resolutionScale = resolutionScale
        self.fpsLimit = fpsLimit
        self.quality = quality
        self.msaaSamples = msaaSamples
        self.shadowsEnabled = shadowsEnabled
    }

    public static let allowedFPSLimits = [30, 40, 60, 120]
    public static let allowedMSAASamples = [1, 2, 4]
}

public struct MemorySettings: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var textureBudgetMB: Int
    public var trimOnPressure: Bool
    public var adaptiveAllocation: Bool

    public init(
        enabled: Bool = false,
        textureBudgetMB: Int = 512,
        trimOnPressure: Bool = true,
        adaptiveAllocation: Bool = true
    ) {
        self.enabled = enabled
        self.textureBudgetMB = textureBudgetMB
        self.trimOnPressure = trimOnPressure
        self.adaptiveAllocation = adaptiveAllocation
    }
}

public struct JITSettings: Codable, Equatable, Sendable {
    public var method: JITMethod
    /// Bypass TXM detection and run the configured script anyway (StikJIT's `forceScript`).
    public var forceScript: Bool
    public var autoEnableBeforeLaunch: Bool

    public init(
        method: JITMethod = .builtInStikJIT,
        forceScript: Bool = false,
        autoEnableBeforeLaunch: Bool = true
    ) {
        self.method = method
        self.forceScript = forceScript
        self.autoEnableBeforeLaunch = autoEnableBeforeLaunch
    }
}

public struct InputSettings: Codable, Equatable, Sendable {
    /// Touch drags move the pointer, taps click. Needed for Roblox and Studio.
    public var touchMouseEnabled: Bool
    public var virtualMouseEnabled: Bool
    public var virtualKeyboardEnabled: Bool
    public var virtualTrackpadEnabled: Bool
    public var mouseSensitivity: Double
    public var scrollSpeed: Double
    /// Studio mode: slow pointer movement, right-click drag, and modifier row.
    public var studioPrecisionMode: Bool
    public var showTouchGamepad: Bool
    public var controllerEnabled: Bool
    /// Logical action name to key name, for example "Move Forward" -> "W".
    public var keyBindings: [String: String]

    public init(
        touchMouseEnabled: Bool = true,
        virtualMouseEnabled: Bool = true,
        virtualKeyboardEnabled: Bool = true,
        virtualTrackpadEnabled: Bool = false,
        mouseSensitivity: Double = 1.0,
        scrollSpeed: Double = 1.0,
        studioPrecisionMode: Bool = false,
        showTouchGamepad: Bool = false,
        controllerEnabled: Bool = true,
        keyBindings: [String: String] = InputSettings.defaultKeyBindings
    ) {
        self.touchMouseEnabled = touchMouseEnabled
        self.virtualMouseEnabled = virtualMouseEnabled
        self.virtualKeyboardEnabled = virtualKeyboardEnabled
        self.virtualTrackpadEnabled = virtualTrackpadEnabled
        self.mouseSensitivity = mouseSensitivity
        self.scrollSpeed = scrollSpeed
        self.studioPrecisionMode = studioPrecisionMode
        self.showTouchGamepad = showTouchGamepad
        self.controllerEnabled = controllerEnabled
        self.keyBindings = keyBindings
    }

    public static let defaultKeyBindings: [String: String] = [
        "Move Forward": "W",
        "Move Backward": "S",
        "Move Left": "A",
        "Move Right": "D",
        "Jump": "Space",
        "Sprint": "Shift",
        "Interact": "E",
        "Reset Character": "R",
        "Chat": "/",
        "Backpack": "`",
        "Studio: Play Test": "F5",
        "Studio: Save": "Cmd+S",
        "Studio: Undo": "Cmd+Z",
        "Studio: Redo": "Cmd+Shift+Z"
    ]
}

public struct LoggingSettings: Codable, Equatable, Sendable {
    public var consoleMinimumLevel: LogSeverity
    public var maxEntries: Int
    public var mirrorToSystemLog: Bool

    public init(
        consoleMinimumLevel: LogSeverity = .debug,
        maxEntries: Int = 5000,
        mirrorToSystemLog: Bool = false
    ) {
        self.consoleMinimumLevel = consoleMinimumLevel
        self.maxEntries = maxEntries
        self.mirrorToSystemLog = mirrorToSystemLog
    }
}

public struct EngineSettings: Codable, Equatable, Sendable {
    public var engineID: String
    public var extraEnvironment: [String: String]

    public init(engineID: String = "fex-wine-dxmt", extraEnvironment: [String: String] = [:]) {
        self.engineID = engineID
        self.extraEnvironment = extraEnvironment
    }
}

// MARK: - Root

public struct RocramSettings: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var profile: PerformanceProfile
    public var graphics: GraphicsSettings
    public var memory: MemorySettings
    public var jit: JITSettings
    public var input: InputSettings
    public var logging: LoggingSettings
    public var engine: EngineSettings

    public init(
        schemaVersion: Int = RocramSettings.currentSchemaVersion,
        profile: PerformanceProfile = .balanced,
        graphics: GraphicsSettings = GraphicsSettings(),
        memory: MemorySettings = MemorySettings(),
        jit: JITSettings = JITSettings(),
        input: InputSettings = InputSettings(),
        logging: LoggingSettings = LoggingSettings(),
        engine: EngineSettings = EngineSettings()
    ) {
        self.schemaVersion = schemaVersion
        self.profile = profile
        self.graphics = graphics
        self.memory = memory
        self.jit = jit
        self.input = input
        self.logging = logging
        self.engine = engine
    }

    /// Applies the values documented in docs/performance-feasibility.md.
    /// MSAA above 1x is only selected when the engine reports support.
    public mutating func applyProfile(_ newProfile: PerformanceProfile, engineSupportsMSAA: Bool = false) {
        profile = newProfile
        switch newProfile {
        case .performance:
            graphics.resolutionScale = 0.6
            graphics.fpsLimit = 30
            graphics.quality = .low
            graphics.msaaSamples = 1
            graphics.shadowsEnabled = false
            memory.textureBudgetMB = 256
        case .balanced:
            graphics.resolutionScale = 0.8
            graphics.fpsLimit = 40
            graphics.quality = .medium
            graphics.msaaSamples = engineSupportsMSAA ? 2 : 1
            graphics.shadowsEnabled = true
            memory.textureBudgetMB = 512
        case .quality:
            graphics.resolutionScale = 1.0
            graphics.fpsLimit = 60
            graphics.quality = .high
            graphics.msaaSamples = engineSupportsMSAA ? 4 : 1
            graphics.shadowsEnabled = true
            memory.textureBudgetMB = 768
        }
        graphics.resolutionScale = min(max(graphics.resolutionScale, 0.5), 1.0)
    }

    /// Repairs values that cannot be used (from old or hand-edited files).
    public mutating func sanitize() {
        schemaVersion = RocramSettings.currentSchemaVersion
        graphics.resolutionScale = min(max(graphics.resolutionScale, 0.5), 1.0)
        if !GraphicsSettings.allowedFPSLimits.contains(graphics.fpsLimit) {
            graphics.fpsLimit = 40
        }
        if !GraphicsSettings.allowedMSAASamples.contains(graphics.msaaSamples) {
            graphics.msaaSamples = 1
        }
        memory.textureBudgetMB = min(max(memory.textureBudgetMB, 64), 4096)
        input.mouseSensitivity = min(max(input.mouseSensitivity, 0.1), 5.0)
        input.scrollSpeed = min(max(input.scrollSpeed, 0.1), 10.0)
        logging.maxEntries = min(max(logging.maxEntries, 200), 50_000)
    }
}
