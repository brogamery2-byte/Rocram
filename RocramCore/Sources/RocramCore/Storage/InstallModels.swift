import Foundation

public enum InstallationState: String, Codable, Sendable {
    case downloading
    case installing
    case installed
    case failed
    case cancelled
}

/// What Rocram observed in the downloaded package. Stored with the install so
/// the compatibility report can be rebuilt without scanning files again.
public struct PackageInspectionSummary: Codable, Equatable, Sendable {
    public var detectedFormat: String
    public var machineRaw: UInt16?
    public var subsystemRaw: UInt16?
    public var is64Bit: Bool?
    public var importedLibraries: [String]
    public var evidenceFile: String?

    public init(
        detectedFormat: String,
        machineRaw: UInt16? = nil,
        subsystemRaw: UInt16? = nil,
        is64Bit: Bool? = nil,
        importedLibraries: [String] = [],
        evidenceFile: String? = nil
    ) {
        self.detectedFormat = detectedFormat
        self.machineRaw = machineRaw
        self.subsystemRaw = subsystemRaw
        self.is64Bit = is64Bit
        self.importedLibraries = importedLibraries
        self.evidenceFile = evidenceFile
    }

    public var peInfo: PEInfo? {
        guard
            let machineRaw, let machine = PEMachine(rawValue: machineRaw),
            let subsystemRaw, let is64Bit
        else { return nil }
        return PEInfo(
            machine: machine,
            subsystem: PESubsystem(raw: subsystemRaw),
            importedLibraries: importedLibraries,
            is64Bit: is64Bit,
            imageSize: 0
        )
    }

    public var detectedBinaryFormat: DetectedBinaryFormat {
        DetectedBinaryFormat(rawValue: detectedFormat) ?? .unknown
    }
}

public struct InstallationRecord: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let binaryType: RobloxBinaryType
    /// Deployment identifier, for example "version-c1f9d027352b4852".
    public let deployment: String
    /// Dotted version shown to the user, when known.
    public let version: String?
    /// Package names that were downloaded and extracted.
    public let packages: [String]
    /// Path of the installation folder relative to the installs root.
    public let folderName: String
    public var state: InstallationState
    public var bytesOnDisk: Int64
    public var installedAt: Date
    public var lastError: String?
    public var inspection: PackageInspectionSummary?

    public init(
        id: UUID = UUID(),
        binaryType: RobloxBinaryType,
        deployment: String,
        version: String?,
        packages: [String],
        folderName: String,
        state: InstallationState,
        bytesOnDisk: Int64,
        installedAt: Date = Date(),
        lastError: String? = nil,
        inspection: PackageInspectionSummary? = nil
    ) {
        self.id = id
        self.binaryType = binaryType
        self.deployment = deployment
        self.version = version
        self.packages = packages
        self.folderName = folderName
        self.state = state
        self.bytesOnDisk = bytesOnDisk
        self.installedAt = installedAt
        self.lastError = lastError
        self.inspection = inspection
    }

    public var displayName: String {
        binaryType.displayName
    }

    public var versionDisplay: String {
        if let version, !version.isEmpty { return version }
        return deployment
    }
}

/// Disk layout for installations:
///   <root>/installs.json
///   <root>/<folderName>/...extracted files
public struct InstallationStoreLayout: Sendable {
    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    public var recordsURL: URL {
        root.appendingPathComponent("installs.json")
    }

    public func installDirectory(for record: InstallationRecord) -> URL {
        root.appendingPathComponent(record.folderName, isDirectory: true)
    }

    public func installDirectory(folderName: String) -> URL {
        root.appendingPathComponent(folderName, isDirectory: true)
    }

    public static func makeFolderName(binaryType: RobloxBinaryType, deployment: String, id: UUID) -> String {
        let short = id.uuidString.prefix(8).lowercased()
        return "\(binaryType.rawValue)-\(deployment)-\(short)"
    }

    /// Rejects folder names that could escape the installs root.
    public static func isSafeFolderName(_ name: String) -> Bool {
        guard !name.isEmpty, !name.contains("/"), !name.contains("\\"), !name.contains("..") else { return false }
        return name.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == "." }
    }
}

public enum InstallRecordStore {
    public static func load(from url: URL) throws -> [InstallationRecord] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode([InstallationRecord].self, from: data)
    }

    public static func save(_ records: [InstallationRecord], to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(records)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }
}

public enum StorageAccounting {
    /// Sum of file sizes under a directory, in bytes. Symbolic links are not followed.
    public static func directorySize(_ url: URL) -> Int64 {
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey]
        guard let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else { return 0 }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: Set(keys)) else { continue }
            if values.isSymbolicLink == true { continue }
            if values.isRegularFile == true {
                total += Int64(values.fileSize ?? 0)
            }
        }
        return total
    }

    /// Free space available for important usage at a URL, if the system reports it.
    /// The key exists only on Apple platforms; on other systems this returns nil.
    public static func availableCapacity(at url: URL) -> Int64? {
        #if canImport(Darwin)
        do {
            let values = try url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            return values.volumeAvailableCapacityForImportantUsage
        } catch {
            return nil
        }
        #else
        return nil
        #endif
    }
}
