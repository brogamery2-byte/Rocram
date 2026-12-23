import RocramCore
import Foundation
import UIKit
import Combine

enum AppTab: String, CaseIterable, Identifiable {
    case home
    case library
    case performance
    case memory
    case developer
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: return "Home"
        case .library: return "Library"
        case .performance: return "Performance"
        case .memory: return "Memory+"
        case .developer: return "Developer"
        case .settings: return "Settings"
        }
    }

    var icon: String {
        switch self {
        case .home: return "house.fill"
        case .library: return "square.stack.3d.up.fill"
        case .performance: return "speedometer"
        case .memory: return "memorychip.fill"
        case .developer: return "terminal.fill"
        case .settings: return "gearshape.fill"
        }
    }
}

/// Composition root. Owns every manager and connects them. Views call intents
/// on this object; emulator logic lives in the managers, not in views.
@MainActor
final class AppModel: ObservableObject {
    @Published var selectedTab: AppTab = .home
    @Published private(set) var settings: RocramSettings
    @Published var settingsError: String?
    @Published var lastLaunchError: String?
    @Published private(set) var isStarting = false

    let logStore: LogStore
    let settingsStore: SettingsStore
    let jitManager: JITManager
    let performanceMonitor: PerformanceMonitor
    let memoryMonitor: MemoryMonitor
    let memoryPlusManager: MemoryPlusManager
    let cacheCoordinator: CacheCoordinator
    let inputManager: InputManager
    let engineCoordinator: EngineCoordinator
    let installationManager: InstallationManager
    let console: DeveloperConsoleModel
    let installRoot: URL

    private let appLog: CategoryLogger
    private var hasStarted = false

    init() {
        let fileManager = FileManager.default
        let support = (try? fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )) ?? fileManager.temporaryDirectory
        let rocramDirectory = support.appendingPathComponent("Rocram", isDirectory: true)
        try? fileManager.createDirectory(at: rocramDirectory, withIntermediateDirectories: true)

        let installRoot = rocramDirectory.appendingPathComponent("Installs", isDirectory: true)
        self.installRoot = installRoot

        let persistence = FileSettingsPersistence(url: rocramDirectory.appendingPathComponent("settings.json"))
        let settingsStore = SettingsStore(persistence: persistence)
        self.settingsStore = settingsStore
        let initialSettings = settingsStore.settings
        self.settings = initialSettings

        let logStore = LogStore(maxEntries: initialSettings.logging.maxEntries)
        self.logStore = logStore
        let appLog = CategoryLogger(store: logStore, category: .app)
        self.appLog = appLog

        if settingsStore.usedDefaultFallback {
            appLog.warning("Stored settings could not be read. Defaults are in use.")
        }

        let jitManager = JITManager(log: CategoryLogger(store: logStore, category: .jit))
        self.jitManager = jitManager

        let performanceMonitor = PerformanceMonitor(log: CategoryLogger(store: logStore, category: .performance))
        self.performanceMonitor = performanceMonitor

        let memoryMonitor = MemoryMonitor()
        self.memoryMonitor = memoryMonitor

        let cacheCoordinator = CacheCoordinator()
        self.cacheCoordinator = cacheCoordinator
        let memoryPlusManager = MemoryPlusManager(
            coordinator: cacheCoordinator,
            log: CategoryLogger(store: logStore, category: .memory)
        )
        self.memoryPlusManager = memoryPlusManager

        let inputManager = InputManager(log: CategoryLogger(store: logStore, category: .input))
        self.inputManager = inputManager

        let layout = InstallationStoreLayout(root: installRoot)
        let manifestCache = ManifestMemoryCache()
        let installationManager = InstallationManager(
            api: RobloxDeploymentAPI(),
            layout: layout,
            manifestCache: manifestCache,
            log: CategoryLogger(store: logStore, category: .installation)
        )
        self.installationManager = installationManager

        // The engine is a separate build (Milestone 4). Passing nil keeps every
        // launch path honest: it reports "engine not linked" and starts nothing.
        let engineCoordinator = EngineCoordinator(
            engine: nil,
            layout: layout,
            jitManager: jitManager,
            log: CategoryLogger(store: logStore, category: .engine)
        )
        self.engineCoordinator = engineCoordinator

        self.console = DeveloperConsoleModel(
            store: logStore,
            minimumLevel: initialSettings.logging.consoleMinimumLevel
        )

        // Register the caches Memory+ is allowed to trim.
        cacheCoordinator.register(LogBufferCache(store: logStore))
        cacheCoordinator.register(manifestCache)

        // Connect managers.
        settingsStore.onChange = { [weak self] newSettings in
            self?.apply(newSettings)
        }
        memoryMonitor.onLevelChange = { [weak self] level, snapshot in
            self?.memoryPlusManager.handle(level: level, snapshot: snapshot)
        }
        performanceMonitor.onThermalPressure = { [weak self] state in
            self?.handleThermalPressure(state)
        }

        apply(initialSettings)
    }

    // MARK: Lifecycle

    /// Called once when the UI appears.
    func start() async {
        guard !hasStarted else { return }
        hasStarted = true
        isStarting = true
        defer { isStarting = false }

        appLog.info("Rocram started", DeviceIdentity.context)
        appLog.info("Engine status", ["linked": engineCoordinator.isEngineLinked ? "yes" : "no"])
        jitManager.refresh()
        await jitManager.refreshTXMStatus()
        await installationManager.refreshLatestVersions()
    }

    /// Called when the app returns to the foreground.
    func refreshOnForeground() {
        jitManager.handleForeground()
        memoryMonitor.sample()
        installationManager.refreshStorage()
    }

    // MARK: Settings

    private func apply(_ newSettings: RocramSettings) {
        settings = newSettings
        logStore.setMaxEntries(newSettings.logging.maxEntries)
        console.setMinimumLevel(newSettings.logging.consoleMinimumLevel)
        memoryPlusManager.configure(enabled: newSettings.memory.enabled)
        inputManager.configure(settings: newSettings.input)
    }

    func updateSettings(_ mutate: (inout RocramSettings) -> Void) {
        switch settingsStore.update(mutate) {
        case .success:
            settingsError = nil
        case .failure(let error):
            settingsError = error.localizedDescription
            appLog.error("Settings could not be saved", ["reason": error.localizedDescription])
        }
    }

    /// Applies a performance profile. MSAA stays at 1x until the engine reports
    /// support; there is no engine capability query without a linked engine.
    func applyProfile(_ profile: PerformanceProfile) {
        let msaaSupported = false
        updateSettings { $0.applyProfile(profile, engineSupportsMSAA: msaaSupported) }
        appLog.info("Performance profile applied", [
            "profile": profile.rawValue,
            "fpsLimit": String(settings.graphics.fpsLimit)
        ])
    }

    // MARK: JIT

    /// Runs the configured activation method and waits for the real self-test.
    @discardableResult
    func enableJIT() async -> Bool {
        let method = settings.jit.method
        let forceScript = settings.jit.forceScript
        let ok = await jitManager.enableJIT(method: method, forceScript: forceScript)
        if ok {
            appLog.info("JIT ready", ["method": method.rawValue])
        }
        return ok
    }

    /// Imports the iPhone's pairing file for Built-in StikJIT.
    func importPairingFile(_ url: URL) {
        jitManager.importPairingFile(from: url)
    }

    /// Runs the Built-in StikJIT setup check through the bundled helper.
    @discardableResult
    func prepareBuiltInJIT() async -> Bool {
        await jitManager.prepareBuiltIn()
    }

    /// Clears the helper's cached Developer Disk Image files.
    func resetDDICache() async {
        await jitManager.resetDDICache()
    }

    // MARK: Engine

    /// Starts an installed application when every precondition passes.
    func launch(_ record: InstallationRecord) {
        lastLaunchError = nil
        let result = engineCoordinator.launch(record: record, settings: settings) { [weak self] timestamp in
            Task { @MainActor in
                self?.performanceMonitor.recordEngineFrame(timestamp: timestamp)
            }
        }
        switch result {
        case .success:
            performanceMonitor.beginSession(targetFPS: settings.graphics.fpsLimit)
        case .failure(let error):
            lastLaunchError = error.localizedDescription
        }
    }

    func stopSession() {
        engineCoordinator.stopSession()
        performanceMonitor.endSession()
    }

    func removeInstallation(_ record: InstallationRecord) {
        installationManager.removeInstallation(record)
        memoryMonitor.sample()
    }

    private func handleThermalPressure(_ state: ProcessInfo.ThermalState) {
        guard let snapshot = memoryMonitor.snapshot else { return }
        let shouldReduce: Bool
        switch state {
        case .critical:
            shouldReduce = true
        case .serious:
            shouldReduce = settings.profile != .quality
        default:
            shouldReduce = false
        }
        guard shouldReduce else { return }
        appLog.warning("Thermal pressure: reducing memory use", [
            "thermal": PerformanceMonitor.name(for: state),
            "profile": settings.profile.rawValue
        ])
        let steppedDown = MemoryPolicy.steppedDownLevel(snapshot.level)
        memoryPlusManager.handle(level: steppedDown, snapshot: snapshot)
    }

    // MARK: Diagnostics

    func diagnosticContext() -> [String: String] {
        var context = DeviceIdentity.context
        context["JIT state"] = jitManager.state.title
        context["JIT detail"] = jitManager.state.detail
        context["JIT method"] = settings.jit.method.rawValue
        context["JIT get-task-allow"] = jitManager.diagnostics.hasGetTaskAllow.map { $0 ? "yes" : "no" } ?? "unknown"
        context["JIT debugged"] = jitManager.diagnostics.isDebugged ? "yes" : "no"
        context["JIT self-test"] = jitManager.diagnostics.executionTestResult
        context["JIT TXM"] = jitManager.diagnostics.txmStatus.rawValue
        context["Engine"] = engineCoordinator.isEngineLinked ? engineCoordinator.engineDisplayName : "not linked"
        context["Profile"] = settings.profile.rawValue
        context["FPS limit"] = String(settings.graphics.fpsLimit)
        context["Resolution scale"] = String(format: "%.2f", settings.graphics.resolutionScale)
        context["Memory+"] = settings.memory.enabled ? "enabled" : "disabled"
        if let snapshot = memoryMonitor.snapshot {
            context["Memory footprint"] = "\(snapshot.footprintBytes) bytes"
            context["Memory available"] = "\(snapshot.availableBytes) bytes"
            context["Memory level"] = snapshot.level.rawValue
        }
        context["Installed apps"] = String(installationManager.records.count)
        return context
    }

    func makeDiagnosticReport() -> String {
        logStore.exportReport(filter: console.activeFilter, context: diagnosticContext())
    }
}
