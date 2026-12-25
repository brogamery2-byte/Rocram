import Foundation

#if !targetEnvironment(simulator) && canImport(StikJIT)
import StikJIT
private typealias HelperDDIPaths = DDIPaths
#else
/// Simulator and builds without the framework compile against stubs. Nothing in
/// the stubs can succeed, so the helper never reports JIT on those builds.
private struct HelperDDIPaths {
    static func `default`(in directory: URL) -> HelperDDIPaths { HelperDDIPaths() }
}

private enum StikJIT {
    enum Script { case universal }
    enum PreparationStage { case unavailable }

    static var isTXMPresent: Bool? { nil }

    static func prepareDevice(
        pairingFile: URL,
        paths: HelperDDIPaths,
        progress: (PreparationStage) -> Void = { _ in }
    ) -> JITReadiness {
        .unreachable(reason: "Built-in StikJIT is available only on a physical device.")
    }

    static func enableJIT(
        targetPID: Int32,
        pairingFile: URL,
        ddiPaths: HelperDDIPaths,
        script: Script,
        forceScript: Bool,
        preparationProgress: (PreparationStage) -> Void = { _ in },
        progress: (String) -> Void = { _ in }
    ) throws {
        throw NSError(domain: "RocramJITHelper", code: 100,
                      userInfo: [NSLocalizedDescriptionKey: "Built-in StikJIT is available only on a physical device."])
    }

    static func resetCachedDDI(at paths: HelperDDIPaths) throws {}

    struct DeviceSecurityState {
        let isTXMPresent: Bool?
    }

    enum JITReadiness {
        case unreachable(reason: String)
        case preparationFailed(reason: String)
        case ready(DeviceSecurityState)

        var isReady: Bool {
            if case .ready = self { return true }
            return false
        }
    }
}
#endif

/// All StikJIT work happens here, one request at a time on one serial queue.
/// StikJIT's preparation and enablement calls block, and `enableJIT` blocks
/// for as long as the script stays attached to Rocram, so this queue must
/// never run two requests at once.
private enum RocramJITHelperWork {
    static let queue = DispatchQueue(label: "app.rocram.Rocram.jit-helper")

    private static var libraryRoot: URL {
        let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        return library.appendingPathComponent("StikJIT", isDirectory: true)
    }

    private static func log(_ message: String) {
        NSLog("[RocramJITHelper] %@", message)
    }

    private static func failure(_ code: Int, _ message: String) -> NSError {
        NSError(domain: "RocramJITHelper", code: code,
                userInfo: [NSLocalizedDescriptionKey: message])
    }

    /// Writes the pairing data to a temporary file inside the helper's own
    /// container for one operation. The caller deletes it. The data is never
    /// logged.
    private static func writeTemporaryPairingFile(_ data: Data, root: URL) throws -> URL {
        guard !data.isEmpty else {
            throw failure(1, "The pairing file was not provided.")
        }
        let url = root.appendingPathComponent("pairing-\(UUID().uuidString).plist")
        try data.write(to: url, options: .atomic)
        return url
    }

    static func handle(_ request: RocramJITRequest) -> RocramJITRequest.Response {
        let manager = FileManager.default
        let root = libraryRoot
        let paths = HelperDDIPaths.default(in: root)

        do {
            try manager.createDirectory(at: root, withIntermediateDirectories: true)

            switch request.operation {
            case .probe:
                return .init(success: true,
                             message: "TXM status read from the helper.",
                             txmPresent: StikJIT.isTXMPresent)

            case .resetDDI:
                try StikJIT.resetCachedDDI(at: paths)
                return .init(success: true,
                             message: "Developer Disk Image cache reset. The next attempt downloads it again if needed.",
                             txmPresent: StikJIT.isTXMPresent)

            case .prepare:
                guard let pairingData = request.pairingData else {
                    throw failure(1, "The pairing file was not provided.")
                }
                let pairingURL = try writeTemporaryPairingFile(pairingData, root: root)
                defer { try? manager.removeItem(at: pairingURL) }

                let readiness = StikJIT.prepareDevice(pairingFile: pairingURL, paths: paths) { stage in
                    log("prepare: \(String(describing: stage))")
                }
                switch readiness {
                case .ready(let security):
                    return .init(success: true,
                                 message: "LocalDevVPN is reachable and the Developer Disk Image is ready.",
                                 txmPresent: security.isTXMPresent)
                case .unreachable(let reason):
                    return .init(success: false, message: reason, txmPresent: StikJIT.isTXMPresent)
                case .preparationFailed(let reason):
                    return .init(success: false, message: reason, txmPresent: StikJIT.isTXMPresent)
                @unknown default:
                    return .init(success: false,
                                 message: "StikJIT returned an unknown preparation state.",
                                 txmPresent: StikJIT.isTXMPresent)
                }

            case .enable:
                guard let targetPID = request.targetPID else {
                    throw failure(2, "The target process was not provided.")
                }
                guard let pairingData = request.pairingData else {
                    throw failure(1, "The pairing file was not provided.")
                }
                let pairingURL = try writeTemporaryPairingFile(pairingData, root: root)
                defer { try? manager.removeItem(at: pairingURL) }

                log("enable: attaching to pid \(targetPID), forceScript=\((request.forceScript ?? false) ? "yes" : "no")")
                try StikJIT.enableJIT(
                    targetPID: targetPID,
                    pairingFile: pairingURL,
                    ddiPaths: paths,
                    script: .universal,
                    forceScript: request.forceScript ?? false,
                    preparationProgress: { stage in
                        log("enable prepare: \(String(describing: stage))")
                    },
                    progress: { message in
                        log("enable: \(message)")
                    }
                )
                log("enable: StikJIT finished and detached")
                return .init(success: true,
                             message: "The JIT helper detached from Rocram.",
                             txmPresent: StikJIT.isTXMPresent)
            }
        } catch {
            log("request \(request.operation.rawValue) failed: \(error.localizedDescription)")
            return .init(success: false,
                         message: error.localizedDescription,
                         txmPresent: StikJIT.isTXMPresent)
        }
    }
}

/// NSExtensionPrincipalClass. The request arrives as JSON in the first input
/// item. The response goes back as JSON in the item the request completes with.
/// An enable request completes only after StikJIT detaches, so it lasts as
/// long as the debugger session does.
@objc(RocramJITHelperHandler)
final class RocramJITHelperHandler: NSObject, NSExtensionRequestHandling {
    func beginRequest(with context: NSExtensionContext) {
        let info = (context.inputItems.first as? NSExtensionItem)?.userInfo
        let data = info?[RocramJITRequest.itemKey] as? Data
        let request = data.flatMap { try? JSONDecoder().decode(RocramJITRequest.self, from: $0) }

        // The probe only reads TXM status. It must not wait behind a running
        // enable request, because that one lasts as long as the debugger does.
        let queue = request?.operation == .probe
            ? DispatchQueue.global(qos: .utility)
            : RocramJITHelperWork.queue
        queue.async {
            let response: RocramJITRequest.Response
            if let request {
                response = RocramJITHelperWork.handle(request)
            } else {
                response = .init(success: false,
                                 message: "The JIT helper received no valid request.",
                                 txmPresent: nil)
            }
            let item = NSExtensionItem()
            item.userInfo = [RocramJITRequest.Response.itemKey: (try? JSONEncoder().encode(response)) ?? Data()]
            context.completeRequest(returningItems: [item], completionHandler: nil)
        }
    }
}
