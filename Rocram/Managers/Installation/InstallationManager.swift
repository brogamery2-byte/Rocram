import RocramCore
import Foundation
import CryptoKit
import Combine

// MARK: - Models

enum DownloadPhase: String, Equatable {
    case preparing
    case downloading
    case verifying
    case extracting
    case inspecting
    case finished
    case failed
    case cancelled

    var isRunning: Bool {
        switch self {
        case .preparing, .downloading, .verifying, .extracting, .inspecting: return true
        case .finished, .failed, .cancelled: return false
        }
    }

    var displayName: String {
        switch self {
        case .preparing: return "Preparing"
        case .downloading: return "Downloading"
        case .verifying: return "Verifying"
        case .extracting: return "Extracting"
        case .inspecting: return "Inspecting"
        case .finished: return "Installed"
        case .failed: return "Failed"
        case .cancelled: return "Cancelled"
        }
    }
}

struct DownloadOperation: Identifiable, Equatable {
    let id: UUID
    let installationID: UUID
    let binaryType: RobloxBinaryType
    let deployment: String
    let version: String?
    let title: String
    var phase: DownloadPhase
    var progress: Double
    var detail: String
    var bytesReceived: Int64
    var totalBytes: Int64?
    let startedAt: Date
}

struct StorageSummary: Equatable {
    let installsBytes: Int64
    let freeBytes: Int64?
    let installsRoot: URL
}

enum InstallError: Error, LocalizedError, Equatable {
    case unsupportedPackaging
    case manifestRequired
    case noPackageURL(String)
    case sizeMismatch(package: String, expected: Int64, actual: Int64)
    case checksumMismatch(package: String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .unsupportedPackaging:
            return "Roblox does not publish a verified download path for this build."
        case .manifestRequired:
            return "A package manifest is required for this build. Load the version again."
        case .noPackageURL(let name):
            return "Could not build a download URL for \(name)."
        case .sizeMismatch(let package, let expected, let actual):
            return "\(package) has \(actual) bytes, expected \(expected)."
        case .checksumMismatch(let package):
            return "\(package) failed the MD5 check. The download may be incomplete or damaged."
        case .cancelled:
            return "The download was cancelled."
        }
    }
}

enum DownloadError: Error, LocalizedError, Equatable {
    case httpStatus(Int)

    var errorDescription: String? {
        switch self {
        case .httpStatus(let code):
            return "The download server returned HTTP \(code). The file may no longer exist on the CDN."
        }
    }
}

// MARK: - Downloader

/// URLSession download with progress. One instance per file.
final class FileDownloader: NSObject, URLSessionDownloadDelegate {
    private let destination: URL
    private let onProgress: (Int64, Int64?) -> Void
    private var continuation: CheckedContinuation<URL, Error>?
    private var session: URLSession?

    init(destination: URL, onProgress: @escaping (Int64, Int64?) -> Void) {
        self.destination = destination
        self.onProgress = onProgress
        super.init()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 3600
        configuration.httpAdditionalHeaders = ["User-Agent": "Rocram/0.1 (iOS compatibility environment)"]
        self.session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }

    func download(from url: URL) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            var request = URLRequest(url: url)
            request.timeoutInterval = 60
            session?.downloadTask(with: request).resume()
        }
    }

    func cancel() {
        session?.invalidateAndCancel()
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        let total: Int64? = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : nil
        onProgress(totalBytesWritten, total)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let continuation else { return }
        self.continuation = nil
        if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            continuation.resume(throwing: DownloadError.httpStatus(http.statusCode))
            return
        }
        do {
            let fileManager = FileManager.default
            try fileManager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fileManager.fileExists(atPath: destination.path) {
                try fileManager.removeItem(at: destination)
            }
            try fileManager.moveItem(at: location, to: destination)
            continuation.resume(returning: destination)
        } catch {
            continuation.resume(throwing: error)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let continuation else { return }
        self.continuation = nil
        if let error {
            continuation.resume(throwing: error)
        } else {
            continuation.resume(throwing: InstallError.cancelled)
        }
    }
}

enum FileHasher {
    static func md5(at url: URL) throws -> String {
        var hasher = Insecure.MD5()
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        while true {
            let chunk = try handle.read(upToCount: 1 << 20) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Installation manager

/// Downloads, extracts, inspects, and manages Roblox installations from
/// official Roblox servers. It never launches anything by itself.
@MainActor
final class InstallationManager: ObservableObject {
    @Published private(set) var records: [InstallationRecord] = []
    @Published private(set) var operations: [DownloadOperation] = []
    @Published private(set) var latestVersions: [RobloxBinaryType: ClientVersion] = [:]
    @Published private(set) var versionErrors: [RobloxBinaryType: String] = [:]
    @Published private(set) var history: [DeploymentHistoryEntry] = []
    @Published private(set) var isLoadingHistory = false
    @Published private(set) var lastError: String?
    @Published private(set) var storage: StorageSummary?

    let api: RobloxDeploymentAPI
    let layout: InstallationStoreLayout
    let manifestCache: ManifestMemoryCache
    private let log: CategoryLogger
    private let temporaryRoot: URL
    private var downloaders: [UUID: FileDownloader] = [:]
    private var runningTasks: [UUID: Task<Void, Never>] = [:]
    private var hasLoadedHistory = false

    init(
        api: RobloxDeploymentAPI,
        layout: InstallationStoreLayout,
        manifestCache: ManifestMemoryCache,
        log: CategoryLogger
    ) {
        self.api = api
        self.layout = layout
        self.manifestCache = manifestCache
        self.log = log
        self.temporaryRoot = FileManager.default.temporaryDirectory.appendingPathComponent("RocramDownloads", isDirectory: true)

        do {
            records = try InstallRecordStore.load(from: layout.recordsURL)
            if !records.isEmpty {
                log.info("Loaded installation records", ["count": String(records.count)])
            }
        } catch {
            log.error("Could not read installation records", ["reason": error.localizedDescription])
            lastError = "Could not read installation records: \(error.localizedDescription)"
        }
        refreshStorage()
    }

    // MARK: Versions and history

    func refreshLatestVersions() async {
        for type in RobloxBinaryType.allCases {
            switch type.packaging {
            case .unavailable:
                versionErrors[type] = "Roblox does not publish a verified download path for this build."
                continue
            case .windowsManifest:
                do {
                    let version = try await api.currentVersion(for: type)
                    latestVersions[type] = version
                    versionErrors[type] = nil
                    log.info("Latest version loaded", [
                        "binary": type.rawValue,
                        "version": version.version,
                        "deployment": version.clientVersionUpload
                    ])
                } catch {
                    versionErrors[type] = error.localizedDescription
                    log.warning("Could not read the latest version", ["binary": type.rawValue, "reason": error.localizedDescription])
                }
            case .macARM64Channel:
                do {
                    let deployment = try await api.macARM64ChannelVersion()
                    let version = ClientVersion(version: deployment, clientVersionUpload: deployment)
                    latestVersions[type] = version
                    versionErrors[type] = nil
                    log.info("Latest Apple silicon channel version loaded", [
                        "binary": type.rawValue,
                        "deployment": deployment
                    ])
                } catch {
                    versionErrors[type] = error.localizedDescription
                    log.warning("Could not read the Apple silicon channel version", ["reason": error.localizedDescription])
                }
            }
        }
    }

    func refreshHistory(force: Bool = false) async {
        guard !isLoadingHistory else { return }
        if hasLoadedHistory && !force { return }
        isLoadingHistory = true
        defer { isLoadingHistory = false }
        do {
            let entries = try await api.windowsDeploymentHistory()
            let browseable = DeploymentHistoryParser.browseableWindowsDeployments(from: entries)
            history = browseable
            hasLoadedHistory = true
            log.info("Deployment history loaded", ["entries": String(entries.count), "browseable": String(browseable.count)])
        } catch {
            lastError = "Could not load the deployment history: \(error.localizedDescription)"
            log.error("Deployment history failed", ["reason": error.localizedDescription])
        }
    }

    func manifest(for type: RobloxBinaryType, deployment: String) async throws -> PackageManifest {
        let key = "\(type.rawValue)-\(deployment)"
        if let cached = manifestCache.manifest(for: key) {
            return cached
        }
        let manifest = try await api.manifest(for: type, deployment: deployment)
        manifestCache.store(manifest, for: key)
        log.info("Manifest loaded", [
            "binary": type.rawValue,
            "deployment": deployment,
            "packages": String(manifest.packages.count),
            "archiveBytes": String(manifest.totalArchiveSize),
            "expandedBytes": String(manifest.totalExpandedSize)
        ])
        return manifest
    }

    // MARK: Install

    func install(
        binaryType: RobloxBinaryType,
        deployment: String,
        version: String?,
        manifest: PackageManifest? = nil
    ) {
        guard binaryType.packaging != .unavailable else {
            lastError = InstallError.unsupportedPackaging.localizedDescription
            log.error("Install refused: unsupported packaging", ["binary": binaryType.rawValue])
            return
        }
        if operations.contains(where: { $0.binaryType == binaryType && $0.deployment == deployment && $0.phase.isRunning }) {
            lastError = "This version is already downloading."
            return
        }
        if binaryType.packaging == .windowsManifest && manifest == nil {
            lastError = InstallError.manifestRequired.localizedDescription
            return
        }

        let operationID = UUID()
        let installationID = UUID()
        let folderName = InstallationStoreLayout.makeFolderName(binaryType: binaryType, deployment: deployment, id: installationID)
        let operation = DownloadOperation(
            id: operationID,
            installationID: installationID,
            binaryType: binaryType,
            deployment: deployment,
            version: version,
            title: binaryType.displayName,
            phase: .preparing,
            progress: 0,
            detail: "Preparing",
            bytesReceived: 0,
            totalBytes: manifest?.totalArchiveSize,
            startedAt: Date()
        )
        operations.insert(operation, at: 0)
        log.info("Install started", [
            "binary": binaryType.rawValue,
            "deployment": deployment,
            "version": version ?? "unknown"
        ])

        let task = Task<Void, Never> { [weak self] in
            _ = await self?.runInstall(
                operationID: operationID,
                installationID: installationID,
                folderName: folderName,
                binaryType: binaryType,
                deployment: deployment,
                version: version,
                manifest: manifest
            )
        }
        runningTasks[operationID] = task
    }

    private func runInstall(
        operationID: UUID,
        installationID: UUID,
        folderName: String,
        binaryType: RobloxBinaryType,
        deployment: String,
        version: String?,
        manifest: PackageManifest?
    ) async {
        let tempDirectory = temporaryRoot.appendingPathComponent(operationID.uuidString, isDirectory: true)
        let installDirectory = layout.installDirectory(folderName: folderName)
        let fileManager = FileManager.default
        defer {
            runningTasks[operationID] = nil
            downloaders[operationID] = nil
            try? fileManager.removeItem(at: tempDirectory)
        }

        do {
            let plan = try makeDownloadPlan(binaryType: binaryType, deployment: deployment, manifest: manifest)
            updateOperation(operationID) { $0.detail = "Preparing folders" }
            try fileManager.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
            try fileManager.createDirectory(at: installDirectory, withIntermediateDirectories: true)

            var extractedFiles: [String] = []
            let packageCount = max(1, plan.count)
            var downloadedSoFar: Int64 = 0
            let expectedTotal = plan.reduce(Int64(0)) { $0 + ($1.expectedSize ?? 0) }

            for (index, item) in plan.enumerated() {
                try Task.checkCancellation()
                let baseProgress = Double(index) / Double(packageCount)
                let itemShare = 1.0 / Double(packageCount)
                let localFile = tempDirectory.appendingPathComponent("\(index)-\(item.name)")

                let downloader = FileDownloader(destination: localFile) { [weak self] written, total in
                    Task { @MainActor in
                        guard let self else { return }
                        let expected = item.expectedSize ?? total
                        var fraction = 0.0
                        if let expected, expected > 0 {
                            fraction = min(1.0, Double(written) / Double(expected))
                        }
                        self.updateOperation(operationID) { operation in
                            operation.phase = .downloading
                            operation.detail = "Downloading \(item.name)"
                            operation.bytesReceived = downloadedSoFar + written
                            operation.totalBytes = expectedTotal > 0 ? expectedTotal : total
                            operation.progress = baseProgress + fraction * itemShare * 0.9
                        }
                    }
                }
                downloaders[operationID] = downloader
                let fileURL = try await downloader.download(from: item.url)
                downloaders[operationID] = nil

                let size = (try? fileManager.attributesOfItem(atPath: fileURL.path)[.size] as? NSNumber)?.int64Value ?? 0
                if let expected = item.expectedSize, expected != size {
                    throw InstallError.sizeMismatch(package: item.name, expected: expected, actual: size)
                }
                downloadedSoFar += size

                if let expectedMD5 = item.expectedMD5 {
                    updateOperation(operationID) { operation in
                        operation.phase = .verifying
                        operation.detail = "Checking \(item.name)"
                        operation.progress = baseProgress + itemShare * 0.92
                    }
                    let actual = try FileHasher.md5(at: fileURL)
                    guard actual == expectedMD5.lowercased() else {
                        throw InstallError.checksumMismatch(package: item.name)
                    }
                }

                updateOperation(operationID) { operation in
                    operation.phase = .extracting
                    operation.detail = "Extracting \(item.name)"
                    operation.progress = baseProgress + itemShare * 0.95
                }
                let files = try await Self.extractArchive(at: fileURL, to: installDirectory)
                extractedFiles.append(contentsOf: files)
                try? fileManager.removeItem(at: fileURL)

                updateOperation(operationID) { operation in
                    operation.progress = baseProgress + itemShare
                }
            }

            updateOperation(operationID) { operation in
                operation.phase = .inspecting
                operation.detail = "Inspecting files"
                operation.progress = 0.99
            }
            let inspection = await Self.inspect(
                binaryType: binaryType,
                installDirectory: installDirectory,
                files: extractedFiles
            )

            let bytesOnDisk = StorageAccounting.directorySize(installDirectory)
            let record = InstallationRecord(
                id: installationID,
                binaryType: binaryType,
                deployment: deployment,
                version: version,
                packages: plan.map { $0.name },
                folderName: folderName,
                state: .installed,
                bytesOnDisk: bytesOnDisk,
                inspection: inspection
            )
            records.removeAll { $0.binaryType == binaryType && $0.deployment == deployment }
            records.insert(record, at: 0)
            try saveRecords()

            updateOperation(operationID) { operation in
                operation.phase = .finished
                operation.detail = "Installed. \(extractedFiles.count) files."
                operation.progress = 1.0
            }
            log.info("Install finished", [
                "binary": binaryType.rawValue,
                "deployment": deployment,
                "files": String(extractedFiles.count),
                "bytesOnDisk": String(bytesOnDisk),
                "format": inspection.detectedFormat
            ])
            refreshStorage()
        } catch is CancellationError {
            try? fileManager.removeItem(at: installDirectory)
            markOperation(operationID, phase: .cancelled, detail: "Cancelled")
            log.warning("Install cancelled", ["binary": binaryType.rawValue, "deployment": deployment])
        } catch let urlError as URLError where urlError.code == .cancelled {
            try? fileManager.removeItem(at: installDirectory)
            markOperation(operationID, phase: .cancelled, detail: "Cancelled")
            log.warning("Install cancelled", ["binary": binaryType.rawValue, "deployment": deployment])
        } catch {
            try? fileManager.removeItem(at: installDirectory)
            let reason = error.localizedDescription
            markOperation(operationID, phase: .failed, detail: reason)
            lastError = reason
            log.error("Install failed", [
                "binary": binaryType.rawValue,
                "deployment": deployment,
                "reason": reason
            ])
            refreshStorage()
        }
    }

    private struct DownloadPlanItem {
        let name: String
        let url: URL
        let expectedSize: Int64?
        let expectedMD5: String?
    }

    private func makeDownloadPlan(
        binaryType: RobloxBinaryType,
        deployment: String,
        manifest: PackageManifest?
    ) throws -> [DownloadPlanItem] {
        switch binaryType.packaging {
        case .windowsManifest:
            guard let manifest else { throw InstallError.manifestRequired }
            return try manifest.packages.map { package in
                guard let url = api.packageURL(for: binaryType, deployment: deployment, packageName: package.name) else {
                    throw InstallError.noPackageURL(package.name)
                }
                return DownloadPlanItem(
                    name: package.name,
                    url: url,
                    expectedSize: package.archiveSize,
                    expectedMD5: package.md5
                )
            }
        case .macARM64Channel:
            guard let url = api.packageURL(for: binaryType, deployment: deployment, packageName: "RobloxPlayer.zip") else {
                throw InstallError.noPackageURL("RobloxPlayer.zip")
            }
            return [DownloadPlanItem(name: "RobloxPlayer.zip", url: url, expectedSize: nil, expectedMD5: nil)]
        case .unavailable:
            throw InstallError.unsupportedPackaging
        }
    }

    nonisolated private static func extractArchive(at archiveURL: URL, to destination: URL) async throws -> [String] {
        try await Task.detached(priority: .userInitiated) {
            let archive = try ZipArchive(fileAt: archiveURL)
            return try archive.extract(to: destination)
        }.value
    }

    /// Reads headers of the most likely main executable to record architecture
    /// and imports. Only headers are read.
    nonisolated private static func inspect(
        binaryType: RobloxBinaryType,
        installDirectory: URL,
        files: [String]
    ) async -> PackageInspectionSummary {
        if binaryType.platform == .macOS {
            return PackageInspectionSummary(detectedFormat: DetectedBinaryFormat.machO.rawValue)
        }
        return await Task.detached(priority: .userInitiated) { () -> PackageInspectionSummary in
            let preferredNames = ["RobloxStudioBeta.exe", "RobloxPlayerBeta.exe", "RobloxStudioLauncherBeta.exe"]
            var candidates: [String] = []
            for preferred in preferredNames {
                if let match = files.first(where: { $0.lowercased().hasSuffix(preferred.lowercased()) }) {
                    candidates.append(match)
                }
            }
            let otherExecutables = files.filter { $0.lowercased().hasSuffix(".exe") && !candidates.contains($0) }
            candidates.append(contentsOf: otherExecutables)

            for relativePath in candidates {
                let url = installDirectory.appendingPathComponent(relativePath)
                guard let data = try? Data(contentsOf: url, options: [.mappedIfSafe]), !data.isEmpty else { continue }
                let format = BinaryFormatDetector.detect(data)
                if format == .windowsPE, let pe = try? PEParser.parse(data) {
                    return PackageInspectionSummary(
                        detectedFormat: format.rawValue,
                        machineRaw: pe.machine.rawValue,
                        subsystemRaw: pe.subsystem.rawValue,
                        is64Bit: pe.is64Bit,
                        importedLibraries: pe.importedLibraries,
                        evidenceFile: relativePath
                    )
                }
                if format == .machO {
                    return PackageInspectionSummary(detectedFormat: format.rawValue, evidenceFile: relativePath)
                }
            }
            return PackageInspectionSummary(detectedFormat: DetectedBinaryFormat.unknown.rawValue)
        }.value
    }

    // MARK: Operations

    func cancelOperation(_ id: UUID) {
        runningTasks[id]?.cancel()
        downloaders[id]?.cancel()
    }

    func clearFinishedOperations() {
        operations.removeAll { !$0.phase.isRunning }
    }

    /// Shows a message in the Library banner and writes it to the install log.
    func noteError(_ message: String, context: [String: String] = [:]) {
        lastError = message
        log.error(message, context)
    }

    func clearError() {
        lastError = nil
    }

    private func updateOperation(_ id: UUID, _ mutate: (inout DownloadOperation) -> Void) {
        guard let index = operations.firstIndex(where: { $0.id == id }) else { return }
        mutate(&operations[index])
    }

    private func markOperation(_ id: UUID, phase: DownloadPhase, detail: String) {
        updateOperation(id) { operation in
            operation.phase = phase
            operation.detail = detail
        }
    }

    // MARK: Records

    func removeInstallation(_ record: InstallationRecord) {
        if operations.contains(where: { $0.installationID == record.id && $0.phase.isRunning }) {
            lastError = "Cancel the running install before removing it."
            return
        }
        if InstallationStoreLayout.isSafeFolderName(record.folderName) {
            let directory = layout.installDirectory(for: record)
            try? FileManager.default.removeItem(at: directory)
        }
        records.removeAll { $0.id == record.id }
        do {
            try saveRecords()
        } catch {
            lastError = "Could not save installation records: \(error.localizedDescription)"
        }
        log.info("Installation removed", ["binary": record.binaryType.rawValue, "deployment": record.deployment])
        refreshStorage()
    }

    /// Returns the newer deployment ID when an update exists for the record.
    func updateAvailable(for record: InstallationRecord) -> String? {
        guard let latest = latestVersions[record.binaryType], latest.clientVersionUpload != record.deployment else {
            return nil
        }
        return latest.clientVersionUpload
    }

    func latestVersion(for binaryType: RobloxBinaryType) -> ClientVersion? {
        latestVersions[binaryType]
    }

    func installedRecord(for binaryType: RobloxBinaryType, deployment: String) -> InstallationRecord? {
        records.first { $0.binaryType == binaryType && $0.deployment == deployment && $0.state == .installed }
    }

    private func saveRecords() throws {
        try InstallRecordStore.save(records, to: layout.recordsURL)
    }

    func refreshStorage() {
        let installsBytes = StorageAccounting.directorySize(layout.root)
        let free = StorageAccounting.availableCapacity(at: layout.root)
        storage = StorageSummary(installsBytes: installsBytes, freeBytes: free, installsRoot: layout.root)
    }
}
