import XCTest
@testable import RocramCore

final class PETests: XCTestCase {
    func testParsesX64PEWithImports() throws {
        let data = makePE(machine: 0x8664, is64Bit: true, imports: ["KERNEL32.dll", "D3D11.dll", "dxgi.dll"])
        let info = try PEParser.parse(data)
        XCTAssertEqual(info.machine, .x86_64)
        XCTAssertTrue(info.is64Bit)
        XCTAssertEqual(info.subsystem, .windowsGUI)
        XCTAssertEqual(info.importedLibraries, ["d3d11.dll", "dxgi.dll", "kernel32.dll"])
        XCTAssertTrue(info.isX86_64)
        XCTAssertFalse(info.isARM64)
        XCTAssertFalse(info.is32Bit)
    }

    func testParsesARM64PE() throws {
        let data = makePE(machine: 0xAA64, is64Bit: true, imports: ["KERNEL32.dll"])
        let info = try PEParser.parse(data)
        XCTAssertEqual(info.machine, .arm64)
        XCTAssertTrue(info.isARM64)
        XCTAssertEqual(info.importedLibraries, ["kernel32.dll"])
    }

    func testParses32BitPE() throws {
        let data = makePE(machine: 0x014C, is64Bit: false, imports: ["USER32.dll"], subsystem: 3)
        let info = try PEParser.parse(data)
        XCTAssertEqual(info.machine, .i386)
        XCTAssertFalse(info.is64Bit)
        XCTAssertTrue(info.is32Bit)
        XCTAssertEqual(info.subsystem, .windowsCUI)
        XCTAssertEqual(info.importedLibraries, ["user32.dll"])
    }

    func testPEWithoutImports() throws {
        let data = makePE(machine: 0x8664, is64Bit: true, imports: [])
        let info = try PEParser.parse(data)
        XCTAssertEqual(info.importedLibraries, [])
    }

    func testRejectsNonPE() {
        XCTAssertThrowsError(try PEParser.parse(Data("not a pe file".utf8)))
        XCTAssertThrowsError(try PEParser.parse(Data("MZ".utf8)))
        XCTAssertThrowsError(try PEParser.parse(Data()))
    }

    func testFormatDetection() {
        XCTAssertEqual(BinaryFormatDetector.detect(makePE(machine: 0x8664, is64Bit: true, imports: [])), .windowsPE)
        XCTAssertEqual(BinaryFormatDetector.detect(Data([0xFE, 0xED, 0xFA, 0xCF, 0, 0, 0, 0])), .machO)
        XCTAssertEqual(BinaryFormatDetector.detect(Data([0xCF, 0xFA, 0xED, 0xFE, 0, 0, 0, 0])), .machO)
        XCTAssertEqual(BinaryFormatDetector.detect(Data([0x50, 0x4B, 0x03, 0x04, 0, 0])), .zipArchive)
        XCTAssertEqual(BinaryFormatDetector.detect(Data([1, 2, 3, 4])), .unknown)
        XCTAssertEqual(BinaryFormatDetector.detect(Data([1, 2])), .unknown)
    }

    // MARK: PE fixture builder

    private func append16(_ array: inout [UInt8], _ value: UInt16, at offset: Int) {
        array[offset] = UInt8(value & 0xFF)
        array[offset + 1] = UInt8((value >> 8) & 0xFF)
    }

    private func append32(_ array: inout [UInt8], _ value: UInt32, at offset: Int) {
        array[offset] = UInt8(value & 0xFF)
        array[offset + 1] = UInt8((value >> 8) & 0xFF)
        array[offset + 2] = UInt8((value >> 16) & 0xFF)
        array[offset + 3] = UInt8((value >> 24) & 0xFF)
    }

    /// Builds a minimal but structurally valid PE image with one section and an
    /// import directory, enough for PEParser to read.
    private func makePE(machine: UInt16, is64Bit: Bool, imports: [String], subsystem: UInt16 = 2) -> Data {
        let peOffset = 0x80
        let optionalSize = is64Bit ? 240 : 224
        let sectionTableOffset = peOffset + 24 + optionalSize
        let headerSize = sectionTableOffset + 40 + 0x40
        let rawPointer = (headerSize + 0x1FF) / 0x200 * 0x200
        let sectionRVA = 0x1000

        // Section payload: import descriptors (20 bytes each), a null descriptor, then names.
        var payload: [UInt8] = []
        let descriptorCount = imports.count + 1
        let stringsStart = descriptorCount * 20
        var nameOffsets: [Int] = []
        var strings: [UInt8] = []
        for name in imports {
            nameOffsets.append(stringsStart + strings.count)
            strings += Array(name.utf8) + [0]
        }
        for (index, _) in imports.enumerated() {
            let nameRVA = UInt32(sectionRVA + nameOffsets[index])
            var descriptor = [UInt8](repeating: 0, count: 20)
            append32(&descriptor, 0, at: 0)                       // OriginalFirstThunk
            append32(&descriptor, UInt32(sectionRVA + 0x800), at: 12) // Name RVA
            append32(&descriptor, UInt32(sectionRVA + 0x900), at: 16) // FirstThunk
            append32(&descriptor, nameRVA, at: 12)
            payload += descriptor
        }
        payload += [UInt8](repeating: 0, count: 20)
        payload += strings
        let rawSize = max(0x200, (payload.count + 0x1FF) / 0x200 * 0x200)
        let importDirectorySize = UInt32(descriptorCount * 20)

        var bytes = [UInt8](repeating: 0, count: rawPointer + rawSize)
        bytes[0] = 0x4D
        bytes[1] = 0x5A
        append32(&bytes, UInt32(peOffset), at: 0x3C)

        bytes[peOffset] = 0x50
        bytes[peOffset + 1] = 0x45
        append16(&bytes, machine, at: peOffset + 4)
        append16(&bytes, 1, at: peOffset + 6)                      // NumberOfSections
        append16(&bytes, UInt16(optionalSize), at: peOffset + 20)
        append16(&bytes, 0x0022, at: peOffset + 22)                // Characteristics (executable, large address aware)

        let optionalOffset = peOffset + 24
        append16(&bytes, is64Bit ? 0x20B : 0x10B, at: optionalOffset)
        append32(&bytes, 0x1000, at: optionalOffset + 32)          // SectionAlignment
        append32(&bytes, 0x200, at: optionalOffset + 36)           // FileAlignment
        append32(&bytes, 0x4000, at: optionalOffset + 56)          // SizeOfImage
        append32(&bytes, UInt32(rawPointer), at: optionalOffset + 60) // SizeOfHeaders
        append16(&bytes, subsystem, at: optionalOffset + 68)

        let directoryOffset = optionalOffset + (is64Bit ? 112 : 96)
        append32(&bytes, 16, at: optionalOffset + (is64Bit ? 108 : 92)) // NumberOfRvaAndSizes
        append32(&bytes, UInt32(sectionRVA), at: directoryOffset + 8)   // Import table RVA
        append32(&bytes, importDirectorySize, at: directoryOffset + 12) // Import table size

        let section = sectionTableOffset
        let sectionName = Array(".idata".utf8)
        for (index, byte) in sectionName.enumerated() { bytes[section + index] = byte }
        append32(&bytes, UInt32(rawSize), at: section + 8)          // VirtualSize
        append32(&bytes, UInt32(sectionRVA), at: section + 12)      // VirtualAddress
        append32(&bytes, UInt32(rawSize), at: section + 16)         // SizeOfRawData
        append32(&bytes, UInt32(rawPointer), at: section + 20)      // PointerToRawData

        for (index, byte) in payload.enumerated() {
            bytes[rawPointer + index] = byte
        }
        return Data(bytes)
    }
}
