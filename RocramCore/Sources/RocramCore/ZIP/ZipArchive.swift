import Foundation

public enum ZipError: Error, LocalizedError, Equatable {
    case notAZipArchive
    case truncated
    case unsupportedCompression(method: UInt16, entry: String)
    case zip64NotSupported(entry: String)
    case encryptedEntry(String)
    case pathTraversal(String)
    case checksumMismatch(entry: String, expected: UInt32, actual: UInt32)
    case writeFailed(entry: String, reason: String)

    public var errorDescription: String? {
        switch self {
        case .notAZipArchive: return "The file is not a ZIP archive."
        case .truncated: return "The ZIP archive is truncated."
        case .unsupportedCompression(let method, let entry):
            return "Unsupported compression method \(method) for \(entry)."
        case .zip64NotSupported(let entry): return "ZIP64 entries are not supported (\(entry))."
        case .encryptedEntry(let entry): return "The entry is encrypted: \(entry)."
        case .pathTraversal(let entry): return "The entry has an unsafe path: \(entry)."
        case .checksumMismatch(let entry, let expected, let actual):
            return "CRC mismatch for \(entry): expected \(String(expected, radix: 16)), got \(String(actual, radix: 16))."
        case .writeFailed(let entry, let reason): return "Could not write \(entry): \(reason)"
        }
    }
}

public struct ZipEntry: Equatable, Sendable {
    public let name: String
    public let compressionMethod: UInt16
    public let compressedSize: Int
    public let uncompressedSize: Int
    public let crc32: UInt32
    public let localHeaderOffset: Int
    public let isDirectory: Bool
}

/// Minimal ZIP reader: central directory, stored and deflated entries, CRC check.
/// ZIP64 and encrypted entries are rejected with a clear error.
public struct ZipArchive {
    private let data: Data
    public let entries: [ZipEntry]

    public init(data: Data) throws {
        self.data = data
        self.entries = try Self.readCentralDirectory(data)
    }

    public init(fileAt url: URL) throws {
        let data: Data
        do {
            data = try Data(contentsOf: url, options: [.mappedIfSafe])
        } catch {
            throw ZipError.truncated
        }
        try self.init(data: data)
    }

    // MARK: Reading

    private func u16(_ offset: Int) throws -> UInt16 {
        guard offset >= 0, offset + 2 <= data.count else { throw ZipError.truncated }
        let base = data.startIndex + offset
        return UInt16(data[base]) | (UInt16(data[base + 1]) << 8)
    }

    private func u32(_ offset: Int) throws -> UInt32 {
        guard offset >= 0, offset + 4 <= data.count else { throw ZipError.truncated }
        let base = data.startIndex + offset
        return UInt32(data[base])
            | (UInt32(data[base + 1]) << 8)
            | (UInt32(data[base + 2]) << 16)
            | (UInt32(data[base + 3]) << 24)
    }

    private func bytes(_ offset: Int, count: Int) throws -> [UInt8] {
        guard offset >= 0, count >= 0, offset + count <= data.count else { throw ZipError.truncated }
        let base = data.startIndex + offset
        return Array(data[base..<(base + count)])
    }

    private static func readCentralDirectory(_ data: Data) throws -> [ZipEntry] {
        guard data.count >= 22 else { throw ZipError.notAZipArchive }
        let maxComment = 65_535
        let lowest = max(0, data.count - 22 - maxComment)
        var eocdOffset: Int?

        var cursor = data.count - 22
        while cursor >= lowest {
            let base = data.startIndex + cursor
            if data[base] == 0x50, data[base + 1] == 0x4B, data[base + 2] == 0x05, data[base + 3] == 0x06 {
                eocdOffset = cursor
                break
            }
            cursor -= 1
        }
        guard let eocd = eocdOffset else { throw ZipError.notAZipArchive }

        func u16(_ offset: Int) -> UInt16? {
            guard offset >= 0, offset + 2 <= data.count else { return nil }
            let base = data.startIndex + offset
            return UInt16(data[base]) | (UInt16(data[base + 1]) << 8)
        }
        func u32(_ offset: Int) -> UInt32? {
            guard offset >= 0, offset + 4 <= data.count else { return nil }
            let base = data.startIndex + offset
            return UInt32(data[base])
                | (UInt32(data[base + 1]) << 8)
                | (UInt32(data[base + 2]) << 16)
                | (UInt32(data[base + 3]) << 24)
        }

        guard
            let totalEntries = u16(eocd + 10),
            let directorySize = u32(eocd + 12),
            let directoryOffset = u32(eocd + 16)
        else { throw ZipError.truncated }

        var entries: [ZipEntry] = []
        var offset = Int(directoryOffset)
        let directoryEnd = Int(directoryOffset) + Int(directorySize)
        guard directoryEnd <= data.count else { throw ZipError.truncated }

        for _ in 0..<Int(totalEntries) {
            guard offset + 46 <= directoryEnd, u32(offset) == 0x02014b50 else { throw ZipError.truncated }
            let flags = u16(offset + 8) ?? 0
            let method = u16(offset + 10) ?? 0
            let crc = u32(offset + 16) ?? 0
            let compressedSize = u32(offset + 20) ?? 0
            let uncompressedSize = u32(offset + 24) ?? 0
            let nameLength = Int(u16(offset + 28) ?? 0)
            let extraLength = Int(u16(offset + 30) ?? 0)
            let commentLength = Int(u16(offset + 32) ?? 0)
            let localOffset = u32(offset + 42) ?? 0

            guard offset + 46 + nameLength <= directoryEnd else { throw ZipError.truncated }
            let base = data.startIndex + offset + 46
            let nameBytes = Array(data[base..<(base + nameLength)])
            let name = String(bytes: nameBytes, encoding: .utf8)
                ?? String(bytes: nameBytes, encoding: .isoLatin1)
                ?? ""

            if compressedSize == 0xFFFF_FFFF || uncompressedSize == 0xFFFF_FFFF || localOffset == 0xFFFF_FFFF {
                throw ZipError.zip64NotSupported(entry: name)
            }
            if flags & 0x0001 != 0 {
                throw ZipError.encryptedEntry(name)
            }

            let entry = ZipEntry(
                name: name,
                compressionMethod: method,
                compressedSize: Int(compressedSize),
                uncompressedSize: Int(uncompressedSize),
                crc32: crc,
                localHeaderOffset: Int(localOffset),
                isDirectory: name.hasSuffix("/") || name.hasSuffix("\\")
            )
            entries.append(entry)
            offset += 46 + nameLength + extraLength + commentLength
        }
        return entries
    }

    // MARK: Extraction

    private func payload(for entry: ZipEntry) throws -> Data {
        let header = entry.localHeaderOffset
        guard header >= 0, header + 30 <= data.count, try u32(header) == 0x04034b50 else {
            throw ZipError.truncated
        }
        let nameLength = Int(try u16(header + 26))
        let extraLength = Int(try u16(header + 28))
        let start = header + 30 + nameLength + extraLength
        guard start >= 0, entry.compressedSize >= 0, start + entry.compressedSize <= data.count else {
            throw ZipError.truncated
        }
        let base = data.startIndex + start
        return data.subdata(in: base..<(base + entry.compressedSize))
    }

    /// Returns the decompressed bytes of one entry and checks its CRC.
    public func contents(of entry: ZipEntry) throws -> Data {
        let raw = try payload(for: entry)
        let output: Data
        switch entry.compressionMethod {
        case 0:
            output = raw
        case 8:
            output = try Inflate.decompress(raw, limit: max(entry.uncompressedSize, 1) + 1_048_576)
        default:
            throw ZipError.unsupportedCompression(method: entry.compressionMethod, entry: entry.name)
        }
        let actual = CRC32.checksum(output)
        guard actual == entry.crc32 else {
            throw ZipError.checksumMismatch(entry: entry.name, expected: entry.crc32, actual: actual)
        }
        return output
    }

    /// Extracts every file entry below `destination`. Directory entries are created.
    /// Unsafe paths (absolute, "..", backslashes) are rejected before anything is written.
    @discardableResult
    public func extract(
        to destination: URL,
        progress: ((Double) -> Void)? = nil
    ) throws -> [String] {
        for entry in entries {
            try Self.validate(path: entry.name)
        }

        let fileManager = FileManager.default
        try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
        var written: [String] = []
        let fileEntries = entries.filter { !$0.isDirectory && !$0.name.hasPrefix("__MACOSX/") }

        for (index, entry) in fileEntries.enumerated() {
            let target = destination.appendingPathComponent(entry.name)
            let directory = target.deletingLastPathComponent()
            do {
                try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
                let contents = try contents(of: entry)
                try contents.write(to: target, options: .atomic)
                written.append(entry.name)
            } catch let zipError as ZipError {
                throw zipError
            } catch {
                throw ZipError.writeFailed(entry: entry.name, reason: error.localizedDescription)
            }
            progress?(Double(index + 1) / Double(max(fileEntries.count, 1)))
        }
        return written
    }

    static func validate(path: String) throws {
        guard !path.isEmpty, !path.hasPrefix("/"), !path.hasPrefix("\\"), !path.contains("\\") else {
            throw ZipError.pathTraversal(path)
        }
        var components = path.split(separator: "/", omittingEmptySubsequences: false)
        if path.hasSuffix("/") {
            // A trailing slash marks a directory entry.
            components.removeLast()
        }
        guard !components.isEmpty else { throw ZipError.pathTraversal(path) }
        for component in components {
            if component.isEmpty || component == ".." || component == "." {
                throw ZipError.pathTraversal(path)
            }
        }
    }
}
