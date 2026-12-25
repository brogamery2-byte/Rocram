import RocramCore
import Foundation

// MARK: - Private extension API

/// The private NSExtension API that starts an app extension of Rocram's own.
/// StikJIT cannot attach a debugger to its own process, so built-in JIT needs a
/// separate helper process. Rocram starts the helper by the bundle ID it has in
/// this installation: sideloaders rename helper bundle IDs along with the app ID.
@objc private protocol NSExtensionFactoryShim {
    @objc(extensionWithIdentifier:error:)
    func extensionInstance(withIdentifier identifier: String) throws -> AnyObject
}

@objc private protocol NSExtensionRequestShim {
    @objc(beginExtensionRequestWithInputItems:completion:)
    func beginExtensionRequest(withInputItems items: [Any], completion: @escaping (NSUUID?) -> Void)
    @objc(pidForRequestIdentifier:)
    func pid(forRequestIdentifier identifier: NSUUID) -> Int32
    @objc(setRequestCompletionBlock:)
    func setRequestCompletionBlock(_ block: @escaping (NSUUID?, [Any]?) -> Void)
    @objc(setRequestCancellationBlock:)
    func setRequestCancellationBlock(_ block: @escaping (NSUUID?, NSError?) -> Void)
    @objc(setRequestInterruptionBlock:)
    func setRequestInterruptionBlock(_ block: @escaping (NSUUID?) -> Void)
}

// MARK: - Host

/// Sends requests to the bundled `RocramJITHelper.appex` extension.
/// One extension request carries one JSON message and returns one JSON response.
@MainActor
enum JITBuiltInHost {
    static let helperFileName = "RocramJITHelper.appex"

    /// Requests that have started and not finished. A request lasts as long as
    /// the debugger session, so it must stay alive until it completes.
    private static var running: [HelperRequest] = []

    /// The helper's bundle ID in this installation, read from its own
    /// Info.plist. Returns nil when the helper is missing.
    static var helperIdentifier: String? {
        guard let plugins = Bundle.main.builtInPlugInsURL else { return nil }
        let helperURL = plugins.appendingPathComponent(helperFileName)
        return Bundle(url: helperURL)?.bundleIdentifier
    }

    /// Why built-in JIT cannot run here, or nil when it can be tried.
    static func unavailableReason(helperBundled: Bool) -> String? {
        #if targetEnvironment(simulator)
        return "Built-in StikJIT is available only on a physical device."
        #else
        if !helperBundled || helperIdentifier == nil {
            return "Built-in StikJIT is not bundled in this build. Build the RocramJITHelper extension (docs/building.md), or select StikDebug."
        }
        if getenv("LC_HOME_PATH") != nil {
            return "Built-in StikJIT does not work inside LiveContainer, because LiveContainer cannot host the helper extension. Select StikDebug instead."
        }
        if #unavailable(iOS 17.4) {
            return "Built-in StikJIT requires iOS 17.4 or later."
        }
        return nil
        #endif
    }

    static func send(
        _ request: RocramJITRequest,
        started: @escaping () -> Void = {},
        completion: @escaping (Result<RocramJITRequest.Response, Error>) -> Void
    ) {
        func fail(_ code: Int, _ message: String) {
            completion(.failure(NSError(domain: "JITBuiltInHost", code: code,
                                        userInfo: [NSLocalizedDescriptionKey: message])))
        }

        guard let identifier = helperIdentifier else {
            fail(2, "Rocram's JIT helper is missing from this installation. Select StikDebug, or reinstall Rocram and keep its app extensions.")
            return
        }

        if NSClassFromString("NSExtension") == nil {
            dlopen("/System/Library/Frameworks/ExtensionFoundation.framework/ExtensionFoundation", RTLD_NOW)
        }
        guard let extensionClass = NSClassFromString("NSExtension") else {
            fail(3, "iOS did not provide the extension API the JIT helper needs.")
            return
        }
        let factory = unsafeBitCast(extensionClass as AnyObject, to: NSExtensionFactoryShim.self)
        let found: AnyObject
        do {
            found = try factory.extensionInstance(withIdentifier: identifier)
        } catch {
            fail(2, "Rocram's JIT helper (\(identifier)) could not be found: \(error.localizedDescription)")
            return
        }

        guard let data = try? JSONEncoder().encode(request) else {
            fail(4, "The request for the JIT helper could not be encoded.")
            return
        }
        let helper = HelperRequest(extension: found, operation: request.operation.rawValue, completion: completion)
        running.append(helper)
        helper.begin(data: data, started: started)
    }

    fileprivate static func finished(_ helper: HelperRequest) {
        running.removeAll { $0 === helper }
    }
}

/// One request to the helper, from its start to its one result.
@MainActor
private final class HelperRequest {
    private let shim: NSExtensionRequestShim
    private let extensionObject: AnyObject
    private let operation: String
    private var completion: ((Result<RocramJITRequest.Response, Error>) -> Void)?

    init(
        extension found: AnyObject,
        operation: String,
        completion: @escaping (Result<RocramJITRequest.Response, Error>) -> Void
    ) {
        self.extensionObject = found
        self.shim = unsafeBitCast(found, to: NSExtensionRequestShim.self)
        self.operation = operation
        self.completion = completion
    }

    func begin(data: Data, started: @escaping () -> Void) {
        // The blocks can arrive on any queue; everything below runs on the main thread.
        shim.setRequestCompletionBlock { [weak self] _, items in
            let info = (items?.first as? NSExtensionItem)?.userInfo
            let payload = info?[RocramJITRequest.Response.itemKey] as? Data
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.returned(payload) }
            }
        }
        shim.setRequestCancellationBlock { [weak self] _, error in
            let message = error?.localizedDescription ?? "the request was cancelled"
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.end(.failure(Self.error(5, "Rocram's JIT helper stopped: \(message)")))
                }
            }
        }
        shim.setRequestInterruptionBlock { [weak self] _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.end(.failure(Self.error(6, "Rocram's JIT helper stopped unexpectedly. Try again.")))
                }
            }
        }

        let item = NSExtensionItem()
        item.userInfo = [RocramJITRequest.itemKey: data]
        shim.beginExtensionRequest(withInputItems: [item]) { [weak self] uuid in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    guard uuid != nil else {
                        self.end(.failure(Self.error(7, "Rocram's JIT helper did not start. Select StikDebug, or reinstall Rocram and keep its app extensions.")))
                        return
                    }
                    self.log("\(self.operation): helper request started")
                    started()
                }
            }
        }
    }

    private func returned(_ payload: Data?) {
        guard let payload,
              let response = try? JSONDecoder().decode(RocramJITRequest.Response.self, from: payload) else {
            end(.failure(Self.error(8, "Rocram's JIT helper finished without an answer.")))
            return
        }
        log("\(operation): finished success=\(response.success ? 1 : 0)")
        end(.success(response))
    }

    private func end(_ result: Result<RocramJITRequest.Response, Error>) {
        guard let completion else { return }   // only the first result counts
        self.completion = nil
        if case .failure(let error) = result {
            log("\(operation): \(error.localizedDescription)")
        }
        JITBuiltInHost.finished(self)
        completion(result)
    }

    private func log(_ message: String) {
        // Helper messages never contain pairing data.
        NSLog("[RocramJITBuiltIn] %@", message)
    }

    private static func error(_ code: Int, _ message: String) -> NSError {
        NSError(domain: "JITBuiltInHost", code: code,
                userInfo: [NSLocalizedDescriptionKey: message])
    }
}
