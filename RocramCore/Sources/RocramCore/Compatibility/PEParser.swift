import Foundation

public enum PEMachine: UInt16, Sendable {
    case i386 = 0x014C
    case arm = 0x01C0
    case arm64 = 0xAA64
    case x86_64 = 0x8664

    public var displayName: String {
        switch self {
        case .i386: return "x86 (32-bit)"
        case .arm: return "ARM (32-bit)"
        case .arm64: return "ARM64"
        case .x86_64: return "x86-64"
        }
    }
}

public enum PESubsystem: UInt16, Sendable {
    case native = 1
    case windowsGUI = 2
    case windowsCUI = 3
    case unknown = 0

    public var displayName: String {
        switch self {
        case .native: return "Native"
        case .windowsGUI: return "Windows GUI"
        case .windowsCUI: return "Windows console"
        case .unknown: return "Unknown"
        }
    }

    init(raw: UInt16) {
        self = PESubsystem(rawValue: raw) ?? .unknown
    }
}

public struct PEInfo: Equatable, Sendable {
    public let machine: PEMachine
    public let subsystem: PESubsystem
    public let importedLibraries: [String]
    public let is64Bit: Bool
    public let imageSize: Int

    public init(
        machine: PEMachine,
        subsystem: PESubsystem,
        importedLibraries: [String],
        is64Bit: Bool,
        imageSize: Int
    ) {
        self.machine = machine
        self.subsystem = subsystem
        self.importedLibraries = importedLibraries
        self.is64Bit = is64Bit
        self.imageSize = imageSize
    }

    public var isARM64: Bool { machine == .arm64 }
    public var isX86_64: Bool { machine == .x86_64 }
    public var is32Bit: Bool { !is64Bit }
}

public enum PEParseError: Error, LocalizedError, Equatable {
    case notPE(reason: String)
    case truncated
    case invalidImportTable

    public var errorDescription: String? {
        switch self {
        case .notPE(let reason): return "Not a Windows PE file: \(reason)"
        case .truncated: return "The PE file is truncated."
        case .invalidImportTable: return "The PE import table is invalid."
        }
    }
}

public enum DetectedBinaryFormat: String, Sendable {
    case windowsPE
    case machO
    case zipArchive
    case unknown

    public var displayName: String {
        switch self {
        case .windowsPE: return "Windows PE"
        case .machO: return "Mach-O (macOS/iOS)"
        case .zipArchive: return "ZIP archive"
        case .unknown: return "Unknown"
        }
    }
}

public enum BinaryFormatDetector {
    public static func detect(_ data: Data) -> DetectedBinaryFormat {
        guard data.count >= 4 else { return .unknown }
        let bytes = [UInt8](data.prefix(4))
        if bytes[0] == 0x4D, bytes[1] == 0x5A { return .windowsPE }
        if bytes[0] == 0x50, bytes[1] == 0x4B, bytes[2] == 0x03, bytes[3] == 0x04 { return .zipArchive }
        let magic = UInt32(bytes[0]) << 24 | UInt32(bytes[1]) << 16 | UInt32(bytes[2]) << 8 | UInt32(bytes[3])
        switch magic {
        case 0xFEEDFACF, 0xFEEDFACE, 0xCFFAEDFE, 0xCEFAEDFE, 0xCAFEBABE, 0xBEBAFECA:
            return .machO
        default:
            return .unknown
        }
    }
}

/// Reads the PE header and import directory. Only headers and import names are
/// read; at most 16 MB of the file is inspected.
public enum PEParser {
    private static let maxInspectBytes = 16 * 1024 * 1024

    public static func parse(_ data: Data) throws -> PEInfo {
        let bytes = [UInt8](data.prefix(maxInspectBytes))
        guard bytes.count >= 64 else { throw PEParseError.notPE(reason: "file is too short") }
        guard bytes[0] == 0x4D, bytes[1] == 0x5A else {
            throw PEParseError.notPE(reason: "missing MZ header")
        }

        func u16(_ offset: Int) throws -> UInt16 {
            guard offset >= 0, offset + 2 <= bytes.count else { throw PEParseError.truncated }
            return UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
        }
        func u32(_ offset: Int) throws -> UInt32 {
            guard offset >= 0, offset + 4 <= bytes.count else { throw PEParseError.truncated }
            return UInt32(bytes[offset])
                | (UInt32(bytes[offset + 1]) << 8)
                | (UInt32(bytes[offset + 2]) << 16)
                | (UInt32(bytes[offset + 3]) << 24)
        }

        let peOffset = Int(try u32(0x3C))
        guard peOffset > 0, peOffset + 24 <= bytes.count else { throw PEParseError.truncated }
        guard
            bytes[peOffset] == 0x50, bytes[peOffset + 1] == 0x45,
            bytes[peOffset + 2] == 0x00, bytes[peOffset + 3] == 0x00
        else {
            throw PEParseError.notPE(reason: "missing PE signature")
        }

        let machineRaw = try u16(peOffset + 4)
        guard let machine = PEMachine(rawValue: machineRaw) else {
            throw PEParseError.notPE(reason: "unknown machine 0x\(String(machineRaw, radix: 16))")
        }
        let sectionCount = Int(try u16(peOffset + 6))
        let optionalHeaderSize = Int(try u16(peOffset + 20))
        let optionalOffset = peOffset + 24
        guard optionalOffset + optionalHeaderSize <= bytes.count, optionalHeaderSize >= 2 else {
            throw PEParseError.truncated
        }

        let optionalMagic = try u16(optionalOffset)
        let is64Bit: Bool
        let dataDirectoryOffset: Int
        switch optionalMagic {
        case 0x20B:
            is64Bit = true
            dataDirectoryOffset = optionalOffset + 112
        case 0x10B:
            is64Bit = false
            dataDirectoryOffset = optionalOffset + 96
        default:
            throw PEParseError.notPE(reason: "unknown optional header magic")
        }

        let imageSize = Int(try u32(optionalOffset + 56))
        let subsystem = PESubsystem(raw: try u16(optionalOffset + 68))

        // Section table follows the optional header.
        var sections: [(virtualAddress: Int, virtualSize: Int, rawPointer: Int, rawSize: Int)] = []
        let sectionTableOffset = optionalOffset + optionalHeaderSize
        guard sectionCount <= 96 else { throw PEParseError.notPE(reason: "too many sections") }
        for index in 0..<sectionCount {
            let offset = sectionTableOffset + index * 40
            guard offset + 40 <= bytes.count else { throw PEParseError.truncated }
            sections.append((
                virtualAddress: Int(try u32(offset + 12)),
                virtualSize: Int(try u32(offset + 8)),
                rawPointer: Int(try u32(offset + 20)),
                rawSize: Int(try u32(offset + 16))
            ))
        }

        func rvaToOffset(_ rva: Int) -> Int? {
            if rva == 0 { return 0 }
            for section in sections {
                let span = max(section.virtualSize, section.rawSize)
                if rva >= section.virtualAddress, rva < section.virtualAddress + span {
                    let delta = rva - section.virtualAddress
                    if delta < section.rawSize {
                        return section.rawPointer + delta
                    }
                    return nil
                }
            }
            return nil
        }

        // Import directory (index 1).
        var importedLibraries: [String] = []
        if optionalHeaderSize >= (dataDirectoryOffset - optionalOffset) + 16 {
            let importRVA = Int(try u32(dataDirectoryOffset + 8))
            let importSize = Int(try u32(dataDirectoryOffset + 12))
            if importRVA != 0, importSize != 0 {
                guard let importOffset = rvaToOffset(importRVA) else {
                    throw PEParseError.invalidImportTable
                }
                var cursor = importOffset
                var descriptorCount = 0
                while cursor + 20 <= bytes.count, descriptorCount < 512 {
                    let nameRVA = Int(try u32(cursor + 12))
                    let firstThunk = try u32(cursor + 16)
                    if nameRVA == 0 && firstThunk == 0 { break }
                    if nameRVA != 0, let nameOffset = rvaToOffset(nameRVA), nameOffset < bytes.count {
                        var end = nameOffset
                        while end < bytes.count, bytes[end] != 0, end - nameOffset < 256 {
                            end += 1
                        }
                        let nameBytes = Array(bytes[nameOffset..<end])
                        if let name = String(bytes: nameBytes, encoding: .utf8), !name.isEmpty {
                            importedLibraries.append(name.lowercased())
                        }
                    }
                    cursor += 20
                    descriptorCount += 1
                }
            }
        }

        return PEInfo(
            machine: machine,
            subsystem: subsystem,
            importedLibraries: Array(Set(importedLibraries)).sorted(),
            is64Bit: is64Bit,
            imageSize: imageSize
        )
    }
}
