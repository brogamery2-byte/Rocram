import RocramCore
import Foundation
import Combine

// MARK: - Engine boundary

/// One running emulation session. The engine reports frame presentation times
/// here; Rocram uses them for real FPS and frame-pacing statistics.
protocol EngineSession: AnyObject {
    var id: UUID { get }
    var onFramePresented: ((TimeInterval) -> Void)? { get set }
    func stop()
}

struct EngineLaunchRequest {
    let installation: InstallationRecord
    let installDirectory: URL
    let settings: RocramSettings
    let jitMethod: JITMethod
}

/// The contract between Rocram and the emulation engine (FEX-Emu + Wine ARM64EC
/// + DXMT). The engine is a separate build output; see docs/architecture.md.
/// Nothing in this build links an engine, so no type here implements it.
protocol EmulationEngine: AnyObject {
    var identifier: String { get }
    var displayName: String { get }
    func makeSession(request: EngineLaunchRequest, onFrame: @escaping (TimeInterval) -> Void) throws -> EngineSession
}

enum EngineError: Error, LocalizedError, Equatable {
    case engineNotLinked
    case jitNotActive(String)
    case installationNotReady(InstallationState)
    case installationMissingOnDisk(String)
    case compatibilityBlocked(CompatibilityVerdict)
    case launchFailed(String)

    var errorDescription: String? {
        switch self {
        case .engineNotLinked:
            return "The emulation engine is not linked in this build. Building and linking FEX-Emu, Wine and DXMT is Milestone 4 (docs/building.md)."
        case .jitNotActive(let detail):
            return "JIT is not active, so the engine cannot translate code at a usable speed. \(detail)"
        case .installationNotReady(let state):
            return "The installation is \(state.rawValue), not installed."
        case .installationMissingOnDisk(let path):
            return "The installation folder is missing: \(path)"
        case .compatibilityBlocked(let verdict):
            return "Rocram blocks this launch: compatibility verdict is \(verdict.displayName). Read the compatibility report."
        case .launchFailed(let reason):
            return "The engine could not start: \(reason)"
        }
    }
}

// MARK: - Component inventory

struct EngineComponentStatus: Identifiable, Equatable {
    enum Status: Equatable {
        case present
        case missing
    }

    let id: String
    let name: String
    let fileName: String
    let role: String
    let status: Status
}

/// Planned engine components. When the engine is built (Milestone 4), the
/// names and file paths are confirmed against the real build output.
enum EngineComponents {
    static let expected: [(name: String, fileName: String, role: String)] = [
        ("FEX-Emu", "FEXCore.framework", "Translates x86-64 code to ARM64 (JIT)"),
        ("Wine ARM64EC", "libwine.dylib", "Windows API layer; its server runs as a thread"),
        ("DXMT", "DXMT.framework", "Translates Direct3D 9/10/11 to Metal"),
        ("Direct3D 12 runtime", "RocramD3D12.framework", "Translates Direct3D 12 to Metal")
    ]
}

// MARK: - Coordinator

/// Owns the engine boundary and launch preconditions. Checks run in a fixed
/// order and the first failure is reported with its reason.
@MainActor
final class EngineCoordinator: ObservableObject {
    @Published private(set) var activeSessionID: UUID?
    @Published private(set) var inventory: [EngineComponentStatus]

    private let engine: EmulationEngine?
    private let log: CategoryLogger
    private var activeSession: EngineSession?
    private let layout: InstallationStoreLayout
    private let jitManager: JITManager

    /// - Parameter engine: The linked engine, or nil when the engine is not part
    ///   of this build. AppModel passes nil until Milestone 4 is complete.
    init(
        engine: EmulationEngine?,
        layout: InstallationStoreLayout,
        jitManager: JITManager,
        log: CategoryLogger
    ) {
        self.engine = engine
        self.layout = layout
        self.jitManager = jitManager
        self.log = log
        self.inventory = EngineCoordinator.buildInventory(linked: engine != nil, bundle: .main)
    }

    var isEngineLinked: Bool { engine != nil }
    var engineDisplayName: String { engine?.displayName ?? "Not linked" }

    private static func buildInventory(linked: Bool, bundle: Bundle) -> [EngineComponentStatus] {
        EngineComponents.expected.map { component in
            var present = false
            if linked {
                present = bundle.url(forResource: component.fileName, withExtension: nil) != nil
                    || FileManager.default.fileExists(atPath: bundle.bundlePath + "/Frameworks/" + component.fileName)
            }
            return EngineComponentStatus(
                id: component.fileName,
                name: component.name,
                fileName: component.fileName,
                role: component.role,
                status: present ? .present : .missing
            )
        }
    }

    /// Rebuilds compatibility information for an installed record from the
    /// inspection saved at install time. Uses live JIT state.
    func compatibilityReport(for record: InstallationRecord) -> CompatibilityReport {
        let summary = record.inspection
        var fileNames: [String] = []
        if let evidence = summary?.evidenceFile {
            fileNames = [evidence]
        }
        let inspection = PackageInspection(
            binaryType: record.binaryType,
            packageNames: record.packages,
            fileNames: fileNames,
            peInfo: summary?.peInfo,
            detectedFormat: summary?.detectedBinaryFormat ?? .unknown,
            engineLinked: isEngineLinked,
            jitActive: jitManager.state.isActive,
            physicalMemoryBytes: ProcessInfo.processInfo.physicalMemory
        )
        return CompatibilityAnalyzer.analyze(inspection)
    }

    /// Launch preconditions in order. Returns the blocking error, if any.
    func launchBlocker(for record: InstallationRecord, report: CompatibilityReport) -> EngineError? {
        if engine == nil {
            return .engineNotLinked
        }
        if !jitManager.state.isActive {
            return .jitNotActive(jitManager.state.detail)
        }
        guard record.state == .installed else {
            return .installationNotReady(record.state)
        }
        guard InstallationStoreLayout.isSafeFolderName(record.folderName) else {
            return .installationMissingOnDisk(record.folderName)
        }
        let directory = layout.installDirectory(for: record)
        guard FileManager.default.fileExists(atPath: directory.path) else {
            return .installationMissingOnDisk(directory.path)
        }
        if report.verdict == .blocked || report.verdict == .unsupported {
            return .compatibilityBlocked(report.verdict)
        }
        return nil
    }

    /// Starts a session when every precondition passes. Never starts otherwise.
    @discardableResult
    func launch(record: InstallationRecord, settings: RocramSettings, onFrame: @escaping (TimeInterval) -> Void) -> Result<EngineSession, EngineError> {
        let report = compatibilityReport(for: record)
        if let blocker = launchBlocker(for: record, report: report) {
            log.error("Launch blocked", [
                "installation": record.displayName,
                "deployment": record.deployment,
                "reason": blocker.localizedDescription
            ])
            return .failure(blocker)
        }
        guard let engine else {
            return .failure(.engineNotLinked)
        }
        let request = EngineLaunchRequest(
            installation: record,
            installDirectory: layout.installDirectory(for: record),
            settings: settings,
            jitMethod: settings.jit.method
        )
        do {
            let session = try engine.makeSession(request: request, onFrame: onFrame)
            activeSession?.stop()
            activeSession = session
            activeSessionID = session.id
            log.info("Engine session started", [
                "installation": record.displayName,
                "deployment": record.deployment,
                "engine": engine.identifier,
                "profile": settings.profile.rawValue,
                "fpsLimit": String(settings.graphics.fpsLimit),
                "resolutionScale": String(format: "%.2f", settings.graphics.resolutionScale)
            ])
            return .success(session)
        } catch {
            log.error("Engine launch failed", ["reason": error.localizedDescription])
            return .failure(.launchFailed(error.localizedDescription))
        }
    }

    func stopSession() {
        guard let session = activeSession else { return }
        session.stop()
        activeSession = nil
        activeSessionID = nil
        log.info("Engine session stopped")
    }
}
