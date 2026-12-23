import XCTest
@testable import RocramCore

final class ZipTests: XCTestCase {
    private func fixtureURL() throws -> URL {
        let bundle = Bundle.module
        let direct = try XCTUnwrap(bundle.url(forResource: "mixed", withExtension: "zip", subdirectory: "Fixtures"))
        return direct
    }

    // MARK: CRC

    func testCRC32KnownVector() {
        XCTAssertEqual(CRC32.checksum([UInt8]("123456789".utf8)), 0xCBF43926)
        XCTAssertEqual(CRC32.checksum([UInt8]()), 0x00000000)
    }

    // MARK: Fixture extraction

    func testMixedArchiveExtracts() throws {
        let archive = try ZipArchive(fileAt: try fixtureURL())
        XCTAssertEqual(archive.entries.count, 8)

        let hello = try XCTUnwrap(archive.entries.first { $0.name == "dir/hello.txt" })
        XCTAssertEqual(hello.compressionMethod, 0, "hello.txt was added with zip -0 (stored)")
        let pattern = try XCTUnwrap(archive.entries.first { $0.name == "dir/sub/pattern.txt" })
        XCTAssertEqual(pattern.compressionMethod, 8, "pattern.txt uses deflate")

        let destination = FileManager.default.temporaryDirectory.appendingPathComponent("rocram-zip-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: destination) }

        var progressValues: [Double] = []
        let written = try archive.extract(to: destination) { progressValues.append($0) }
        XCTAssertEqual(written.count, 4, "4 files; directory entries are created but not returned")
        XCTAssertEqual(progressValues.last ?? 0, 1.0, accuracy: 0.0001)

        let helloText = try String(contentsOf: destination.appendingPathComponent("dir/hello.txt"), encoding: .utf8)
        XCTAssertEqual(helloText, String(repeating: "Hello from Rocram!\n", count: 200))

        let patternText = try String(contentsOf: destination.appendingPathComponent("dir/sub/pattern.txt"), encoding: .utf8)
        XCTAssertTrue(patternText.contains("line 5999 the quick brown fox"))

        let dataFile = try Data(contentsOf: destination.appendingPathComponent("dir/data.bin"))
        XCTAssertEqual(dataFile.count, 65_536)
        let empty = try Data(contentsOf: destination.appendingPathComponent("dir/deep/a/b/empty.txt"))
        XCTAssertTrue(empty.isEmpty)
    }

    func testDecompressedEntriesMatchExpectedSizes() throws {
        let archive = try ZipArchive(fileAt: try fixtureURL())
        for entry in archive.entries where !entry.isDirectory {
            let contents = try archive.contents(of: entry)
            XCTAssertEqual(contents.count, entry.uncompressedSize, "size mismatch for \(entry.name)")
        }
    }

    // MARK: Broken archives

    func testNotAZip() {
        XCTAssertThrowsError(try ZipArchive(data: Data("this is not a zip file at all".utf8))) { error in
            XCTAssertEqual(error as? ZipError, .notAZipArchive)
        }
    }

    func testPathTraversalIsRejected() throws {
        for name in ["../evil.txt", "dir/../../evil.txt", "/etc/passwd", "dir\\evil.txt", "a//b.txt"] {
            let data = makeStoredZip([(name: name, content: Array("bad".utf8))])
            let archive = try ZipArchive(data: data)
            let destination = FileManager.default.temporaryDirectory.appendingPathComponent("rocram-evil-\(UUID().uuidString)")
            XCTAssertThrowsError(try archive.extract(to: destination), "name \(name) must be rejected")
            XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path), "nothing may be written")
        }
    }

    func testChecksumMismatchIsDetected() throws {
        let content = Array("hello world".utf8)
        let data = makeStoredZip([(name: "file.txt", content: content)], crcOverride: 0xDEADBEEF)
        let archive = try ZipArchive(data: data)
        let entry = try XCTUnwrap(archive.entries.first)
        XCTAssertThrowsError(try archive.contents(of: entry)) { error in
            guard case .checksumMismatch(let name, let expected, let actual) = (error as? ZipError) else {
                return XCTFail("wrong error: \(error)")
            }
            XCTAssertEqual(name, "file.txt")
            XCTAssertEqual(expected, 0xDEADBEEF)
            XCTAssertEqual(actual, CRC32.checksum(content))
        }
    }

    func testUnsupportedCompressionIsReported() throws {
        let data = makeStoredZip([(name: "file.txt", content: Array("abc".utf8))], methodOverride: 12)
        let archive = try ZipArchive(data: data)
        let entry = try XCTUnwrap(archive.entries.first)
        XCTAssertThrowsError(try archive.contents(of: entry)) { error in
            XCTAssertEqual(error as? ZipError, .unsupportedCompression(method: 12, entry: "file.txt"))
        }
    }

    func testEncryptedEntryIsRejectedAtOpen() {
        let data = makeStoredZip([(name: "secret.txt", content: Array("abc".utf8))], flags: 0x0001)
        XCTAssertThrowsError(try ZipArchive(data: data)) { error in
            XCTAssertEqual(error as? ZipError, .encryptedEntry("secret.txt"))
        }
    }

    // MARK: Helpers

    private func le16(_ value: UInt16) -> [UInt8] {
        [UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF)]
    }

    private func le32(_ value: UInt32) -> [UInt8] {
        [UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF), UInt8((value >> 16) & 0xFF), UInt8((value >> 24) & 0xFF)]
    }

    /// Builds a ZIP with stored entries so tests can craft unsafe or corrupt archives.
    private func makeStoredZip(
        _ entries: [(name: String, content: [UInt8])],
        methodOverride: UInt16? = nil,
        crcOverride: UInt32? = nil,
        flags: UInt16 = 0
    ) -> Data {
        var output: [UInt8] = []
        var central: [UInt8] = []
        for entry in entries {
            let nameBytes = Array(entry.name.utf8)
            let localOffset = UInt32(output.count)
            let crc = crcOverride ?? CRC32.checksum(entry.content)
            let method = methodOverride ?? 0
            let size = UInt32(entry.content.count)

            output += le32(0x04034B50)
            output += le16(20) + le16(flags) + le16(method)
            output += le16(0) + le16(0)
            output += le32(crc) + le32(size) + le32(size)
            output += le16(UInt16(nameBytes.count)) + le16(0)
            output += nameBytes
            output += entry.content

            central += le32(0x02014B50)
            central += le16(20) + le16(20) + le16(flags) + le16(method)
            central += le16(0) + le16(0)
            central += le32(crc) + le32(size) + le32(size)
            central += le16(UInt16(nameBytes.count)) + le16(0) + le16(0)
            central += le16(0) + le16(0) + le32(0)
            central += le32(localOffset)
            central += nameBytes
        }
        let directoryOffset = UInt32(output.count)
        output += central
        output += le32(0x06054B50)
        output += le16(0) + le16(0)
        output += le16(UInt16(entries.count)) + le16(UInt16(entries.count))
        output += le32(UInt32(central.count)) + le32(directoryOffset)
        output += le16(0)
        return Data(output)
    }
}
