import Foundation

/// Codable messages shared by Rocram and its JIT helper extension.
/// Each message travels as JSON in an extension request item's `userInfo`
/// under `RocramJITRequest.itemKey`, and comes back the same way under
/// `RocramJITRequest.Response.itemKey`.
struct RocramJITRequest: Codable, Sendable {
    static let itemKey = "rocram-jit-request"

    enum Operation: String, Codable, Sendable {
        /// Check loopback reachability, the Developer Disk Image, and TXM status.
        case prepare
        /// Attach to Rocram's process and keep the JIT script attached until detach.
        case enable
        /// Delete the cached Developer Disk Image files.
        case resetDDI
        /// Report whether TXM/SPTM is present. Fast and needs no pairing file.
        case probe
    }

    let operation: Operation
    let targetPID: Int32?
    let pairingData: Data?
    let forceScript: Bool?

    static func prepare(pairingData: Data) -> RocramJITRequest {
        RocramJITRequest(operation: .prepare, targetPID: nil, pairingData: pairingData, forceScript: nil)
    }

    static func enable(targetPID: Int32, pairingData: Data, forceScript: Bool) -> RocramJITRequest {
        RocramJITRequest(operation: .enable, targetPID: targetPID, pairingData: pairingData, forceScript: forceScript)
    }

    static var resetDDI: RocramJITRequest {
        RocramJITRequest(operation: .resetDDI, targetPID: nil, pairingData: nil, forceScript: nil)
    }

    static var probe: RocramJITRequest {
        RocramJITRequest(operation: .probe, targetPID: nil, pairingData: nil, forceScript: nil)
    }

    struct Response: Codable, Sendable {
        static let itemKey = "rocram-jit-response"

        let success: Bool
        let message: String
        /// `true` = TXM/SPTM present, `false` = not present, `nil` = unknown.
        let txmPresent: Bool?
    }
}
