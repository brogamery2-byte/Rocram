import RocramCore
import Foundation

enum JITPairingError: LocalizedError, Equatable {
    case missing
    case invalidFile

    var errorDescription: String? {
        switch self {
        case .missing:
            return "No pairing file is stored. Import this iPhone's pairing file first."
        case .invalidFile:
            return "That is not a Remote Pairing file. Create one with iloader, idevice_pair, or a computer pairing tool, then import it."
        }
    }
}

/// Stores this iPhone's Remote Pairing file for Built-in StikJIT at
/// `Documents/StikJIT/pairingFile.plist`, the location StikJIT documents.
/// `UIFileSharingEnabled` is on, so a computer can also copy the file there
/// through Finder or the Files app.
///
/// The pairing file is a credential for this device. Rocram never logs it, and
/// sends its bytes only to the bundled helper for one request.
enum JITPairingStore {
    static let folderName = "StikJIT"
    static let fileName = "pairingFile.plist"

    static var directoryURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(folderName, isDirectory: true)
    }

    static var fileURL: URL {
        directoryURL.appendingPathComponent(fileName)
    }

    static var isImported: Bool {
        (try? data()) != nil
    }

    static func data() throws -> Data {
        guard let data = try? Data(contentsOf: fileURL), !data.isEmpty else {
            throw JITPairingError.missing
        }
        return data
    }

    /// Copies a user-selected pairing file into the store.
    static func importFile(from source: URL) throws {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: source)
        try store(data)
    }

    /// Validates a Remote Pairing plist and writes it atomically.
    static func store(_ data: Data) throws {
        guard !data.isEmpty,
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let dictionary = plist as? [String: Any],
              let publicKey = dictionary["public_key"] as? Data, publicKey.count == 32,
              let privateKey = dictionary["private_key"] as? Data, privateKey.count == 32,
              let identifier = dictionary["identifier"] as? String, !identifier.isEmpty else {
            throw JITPairingError.invalidFile
        }
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        try data.write(to: fileURL, options: .atomic)
    }

    static func remove() {
        try? FileManager.default.removeItem(at: fileURL)
    }
}
