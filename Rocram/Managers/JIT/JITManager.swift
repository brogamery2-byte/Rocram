import RocramCore
import Foundation
import UIKit
import Darwin
import Combine

// MARK: - Model

enum TXMStatus: String {
    case unknown = "Unknown"
    case present = "Present"
    case notPresent = "Not Present"
}

enum JITActivationState: Equatable {
    case active
    case unavailable(reason: String)
    case failed(reason: String)

    var isActive: Bool {
        if case .active = self { return true }
        return false
    }

    var title: String {
        switch self {
        case .active: return "Active"
        case .unavailable: return "Unavailable"
        case .failed: return "Activation failed"
        }
    }

    var detail: String {
        switch self {
        case .active: return "Executable memory works. Generated ARM64 code ran and returned the expected value."
        case .unavailable(let reason): return reason
        case .failed(let reason): return reason
        }
    }
}

struct JITDiagnostics: Equatable {
    var hasGetTaskAllow: Bool?
    var isDebugged: Bool = false
    var mappingSucceeded: Bool = false
    var mappingDetail: String = "Not tested"
    var executionTestResult: String = "Not run"
    var txmStatus: TXMStatus = .unknown
    var stikDebugInstalled: Bool = false
    var builtInHelperBundled: Bool = false
    var pairingImported: Bool = false
    var isSimulator: Bool = false
    var runningInLiveContainer: Bool = false
    var osVersion: String = ""
}

/// Result of writing and executing real ARM64 instructions in a MAP_JIT page.
enum JITSelfTestResult: Equatable {
    case passed
    case mappingDenied(String)
    case executionSkipped(String)
    case failed(String)
}

// MARK: - Manager

/// Handles JIT status and activation. Every "active" state comes from running
/// the self-test; a debugger flag alone is never reported as success.
///
/// Built-in StikJIT is the primary method. Rocram starts its bundled helper
/// extension (`RocramJITHelper.appex`), which attaches a debugger to Rocram
/// through StikJIT.framework. A process cannot attach a debugger to itself
/// without deadlocking, so the helper is a separate process.
@MainActor
final class JITManager: ObservableObject {
    @Published private(set) var state: JITActivationState = .unavailable(reason: "JIT status has not been checked yet.")
    @Published private(set) var diagnostics = JITDiagnostics()
    @Published private(set) var isEnabling = false
    @Published private(set) var isPreparing = false
    @Published private(set) var helperMessage: String?
    @Published private(set) var helperMessageIsError = false

    private let log: CategoryLogger
    private var cancelRequested = false
    private var lastLoggedState: JITActivationState?
    private var wasActive = false

    /// True only after generated ARM64 code really ran in this process through
    /// the plain self-test or the TXM/SPTM protocol test.
    private var verifiedActive = false

    private enum HelperOutcome {
        case response(RocramJITRequest.Response)
        case failure(String)
    }

    private var builtInOutcome: HelperOutcome?

    /// The JIT script is fixed in code (one script per app), as StikJIT requires.
    /// It is not a user setting.
    private static let jitScriptName = "universal.js"
    private static let waitTimeoutSeconds: TimeInterval = 90
    /// How long the debugger must stay attached before Rocram calls the TXM
    /// breakpoint protocol. Without TXM, StikJIT attaches and detaches at once,
    /// so the flag clears and the protocol is never called.
    private static let scriptAttachSettleSeconds: TimeInterval = 1.0

    init(log: CategoryLogger) {
        self.log = log
        self.diagnostics = collectDiagnostics()
        if diagnostics.executionTestResult.hasPrefix("Passed") {
            verifiedActive = true
            state = .active
            lastLoggedState = state
            wasActive = true
        }
    }

    // MARK: Detection

    /// Checks this process's entitlements through the Security framework's task API.
    /// Uses dlsym so the app does not link private symbols at load time.
    static func hasGetTaskAllowEntitlement() -> Bool? {
        typealias SecTaskCreateFromSelfFn = @convention(c) (CFAllocator?) -> Unmanaged<CFTypeRef>?
        typealias SecTaskCopyValueForEntitlementFn = @convention(c) (CFTypeRef?, CFString, UnsafeMutablePointer<Unmanaged<CFError>?>?) -> Unmanaged<CFTypeRef>?

        guard let createSym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "SecTaskCreateFromSelf"),
              let copySym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "SecTaskCopyValueForEntitlement") else {
            return nil
        }
        let createTask = unsafeBitCast(createSym, to: SecTaskCreateFromSelfFn.self)
        let copyValue = unsafeBitCast(copySym, to: SecTaskCopyValueForEntitlementFn.self)

        guard let taskRef = createTask(nil) else { return nil }
        let task = taskRef.takeRetainedValue()
        defer { _ = task }

        guard let valueRef = copyValue(task, "get-task-allow" as CFString, nil) else {
            return false
        }
        let value = valueRef.takeRetainedValue()
        if let boolValue = value as? Bool {
            return boolValue
        }
        if let number = value as? NSNumber {
            return number.boolValue
        }
        return false
    }

    static func isDebugged() -> Bool {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        let result = mib.withUnsafeMutableBufferPointer { buffer in
            sysctl(buffer.baseAddress, UInt32(buffer.count), &info, &size, nil, 0)
        }
        return result == 0 && (info.kp_proc.p_flag & P_TRACED) != 0
    }

    private static let stikDebugURLScheme = URL(string: "stikdebug://")!

    private func isStikDebugInstalled() -> Bool {
        UIApplication.shared.canOpenURL(Self.stikDebugURLScheme)
    }

    private func isHelperBundled() -> Bool {
        guard let pluginsURL = Bundle.main.builtInPlugInsURL,
              let contents = try? FileManager.default.contentsOfDirectory(atPath: pluginsURL.path) else {
            return false
        }
        return contents.contains { $0.hasPrefix("RocramJITHelper") } && JITBuiltInHost.helperIdentifier != nil
    }

    // MARK: Self-tests

    private typealias WriteProtectFn = @convention(c) (Int32) -> Void

    /// `pthread_jit_write_protect_np` exists on Apple silicon. Resolve it
    /// dynamically so the app still loads where it is absent.
    private static let writeProtect: WriteProtectFn? = {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "pthread_jit_write_protect_np") else {
            return nil
        }
        return unsafeBitCast(symbol, to: WriteProtectFn.self)
    }()

    /// Runs the plain self-test: maps one page with MAP_JIT, writes
    /// `mov w0, #42; ret`, and calls it.
    ///
    /// On iOS 26 and later, executing an executable region that was not prepared
    /// through the TXM breakpoint protocol can terminate the process. This test
    /// therefore runs generated code only when TXM is known not present (or on
    /// iOS versions before 26, where debugger-attached JIT is enough). Where TXM
    /// is present, `runProtocolSelfTest` runs instead.
    private func runSelfTest(txmStatus: TXMStatus) -> JITSelfTestResult {
        #if targetEnvironment(simulator)
        return .mappingDenied("The iOS Simulator does not provide device JIT behavior.")
        #elseif arch(arm64)
        let pageSize = Int(getpagesize())
        let protection = PROT_READ | PROT_WRITE | PROT_EXEC
        let flags = MAP_PRIVATE | MAP_ANONYMOUS | MAP_JIT
        guard let memory = mmap(nil, pageSize, protection, flags, -1, 0), memory != MAP_FAILED else {
            let code = errno
            return .mappingDenied("mmap(MAP_JIT) failed: \(String(cString: strerror(code))) (errno \(code))")
        }
        defer { _ = munmap(memory, pageSize) }

        // ARM64: mov w0, #42 ; ret
        let code: [UInt32] = [0xD2800540, 0xD65F03C0]
        Self.writeProtect?(0)
        code.withUnsafeBytes { raw in
            _ = memcpy(memory, raw.baseAddress, 8)
        }
        Self.writeProtect?(1)

        // TXM gate, see the comment above.
        let osMajor = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        if osMajor >= 26 {
            switch txmStatus {
            case .notPresent:
                break
            case .present:
                return .executionSkipped("Executable memory was mapped, but TXM is present. Each executable region must be prepared through the universal JIT script. Use Built-in StikJIT to run the region test. Not executed.")
            case .unknown:
                return .executionSkipped("Executable memory was mapped, but TXM status is unknown on iOS 26+. Built-in StikJIT reads TXM status through StikJIT.framework. Not executed.")
            }
        }

        typealias TestFn = @convention(c) () -> Int32
        let function = unsafeBitCast(memory, to: TestFn.self)
        let value = function()
        return value == 42 ? .passed : .failed("Generated code returned \(value) instead of 42.")
        #else
        return .failed("Unsupported CPU architecture for the JIT self-test.")
        #endif
    }

    /// Runs the region test for the iOS 26 TXM/SPTM universal protocol.
    ///
    /// Call this only while a debugger is attached and the helper's
    /// `universal.js` script is running, because the test calls `brk #0xf00d`.
    /// The test maps a page with MAP_JIT, writes `mov w0, #42; ret` at offset
    /// 0x100, asks the script to prepare the page, calls the code, and then
    /// calls the detach breakpoint. The script finishes and the helper's enable
    /// request completes after detach.
    private func runProtocolSelfTest() -> JITSelfTestResult {
        #if targetEnvironment(simulator) || !arch(arm64)
        return .failed("The TXM/SPTM region test supports only ARM64 devices.")
        #else
        let pageSize = Int(getpagesize())
        let protection = PROT_READ | PROT_WRITE | PROT_EXEC
        let flags = MAP_PRIVATE | MAP_ANONYMOUS | MAP_JIT
        guard let memory = mmap(nil, pageSize, protection, flags, -1, 0), memory != MAP_FAILED else {
            let code = errno
            return .mappingDenied("mmap(MAP_JIT) failed: \(String(cString: strerror(code))) (errno \(code))")
        }
        defer { _ = munmap(memory, pageSize) }

        // The script blesses each 16 KB page at the page start. The test
        // function sits at offset 0x100, clear of that byte.
        let entry = memory.advanced(by: 0x100)

        // ARM64: mov w0, #42 ; ret
        let code: [UInt32] = [0xD2800540, 0xD65F03C0]
        Self.writeProtect?(0)
        code.withUnsafeBytes { raw in
            _ = memcpy(entry, raw.baseAddress, 8)
        }
        Self.writeProtect?(1)
        sys_icache_invalidate(entry, 8)

        // Prepare the region through the attached script. The script sets x0 to
        // the prepared address and returns past the breakpoint.
        let prepared = rocram_jit26_prepare_region(memory, pageSize)
        guard prepared == memory else {
            rocram_jit26_detach()
            return .failed("The JIT script did not prepare the test region.")
        }

        typealias TestFn = @convention(c) () -> Int32
        let function = unsafeBitCast(entry, to: TestFn.self)
        let value = function()

        // Detach last: the helper's enable request returns after this.
        rocram_jit26_detach()

        return value == 42 ? .passed : .failed("Generated code returned \(value) instead of 42.")
        #endif
    }

    private static func describe(_ result: JITSelfTestResult) -> String {
        switch result {
        case .passed: return "passed"
        case .mappingDenied(let reason): return "mapping denied: \(reason)"
        case .executionSkipped(let reason): return "skipped: \(reason)"
        case .failed(let reason): return "failed: \(reason)"
        }
    }

    private func collectDiagnostics() -> JITDiagnostics {
        var d = JITDiagnostics()
        d.osVersion = DeviceIdentity.osDescription
        d.isSimulator = DeviceIdentity.isSimulator
        d.hasGetTaskAllow = Self.hasGetTaskAllowEntitlement()
        d.isDebugged = Self.isDebugged()
        d.stikDebugInstalled = isStikDebugInstalled()
        d.builtInHelperBundled = isHelperBundled()
        d.pairingImported = JITPairingStore.isImported
        d.runningInLiveContainer = getenv("LC_HOME_PATH") != nil
        // Keep the TXM status learned from the helper. It cannot be read from
        // the host process without linking StikJIT.framework.
        d.txmStatus = diagnostics.txmStatus

        switch runSelfTest(txmStatus: d.txmStatus) {
        case .passed:
            d.mappingSucceeded = true
            d.mappingDetail = "mmap(MAP_JIT) succeeded"
            d.executionTestResult = "Passed (returned 42)"
            verifiedActive = true
        case .mappingDenied(let reason):
            d.mappingSucceeded = false
            d.mappingDetail = reason
            d.executionTestResult = "Not run (mapping denied)"
        case .executionSkipped(let reason):
            d.mappingSucceeded = true
            d.mappingDetail = "mmap(MAP_JIT) succeeded"
            d.executionTestResult = "Skipped: \(reason)"
        case .failed(let reason):
            d.mappingSucceeded = true
            d.mappingDetail = "mmap(MAP_JIT) succeeded"
            d.executionTestResult = "Failed: \(reason)"
        }
        return d
    }

    private func state(from d: JITDiagnostics) -> JITActivationState {
        if verifiedActive || d.executionTestResult.hasPrefix("Passed") {
            return .active
        }
        if d.isSimulator {
            return .unavailable(reason: "The Simulator cannot run device JIT. Install Rocram on an iPhone.")
        }
        if d.hasGetTaskAllow == false {
            return .unavailable(reason: "This installation does not have the get-task-allow entitlement. Reinstall Rocram with a signing method that keeps it (Xcode development signing, SideStore, AltStore, Sideloadly).")
        }
        if d.executionTestResult.hasPrefix("Skipped") {
            let reason = String(d.executionTestResult.dropFirst("Skipped: ".count))
            return .unavailable(reason: "JIT not verified. \(reason)")
        }
        if !d.mappingSucceeded {
            if d.isDebugged {
                return .unavailable(reason: "A debugger is attached, but executable memory is still denied. \(d.mappingDetail)")
            }
            if d.builtInHelperBundled {
                return .unavailable(reason: "JIT is off: \(d.mappingDetail). Connect LocalDevVPN, then tap Enable JIT (Built-in StikJIT).")
            }
            return .unavailable(reason: "JIT is off: \(d.mappingDetail). Connect StikDebug and tap Enable JIT.")
        }
        if d.executionTestResult.hasPrefix("Failed") {
            return .failed(reason: d.executionTestResult)
        }
        return .unavailable(reason: "JIT status unknown.")
    }

    /// Re-reads every diagnostic and updates `state`. Safe to call at any time.
    func refresh() {
        let previous = state
        diagnostics = collectDiagnostics()
        let computed = state(from: diagnostics)
        let newState = verifiedActive ? .active : computed
        state = newState
        if newState != lastLoggedState {
            switch newState {
            case .active:
                log.info("JIT active: self-test executed generated ARM64 code", [
                    "debugged": diagnostics.isDebugged ? "yes" : "no",
                    "getTaskAllow": diagnostics.hasGetTaskAllow.map { $0 ? "yes" : "no" } ?? "unknown",
                    "txm": diagnostics.txmStatus.rawValue
                ])
            case .unavailable(let reason):
                if previous.isActive || wasActive {
                    log.warning("JIT is no longer available", ["reason": reason])
                } else {
                    log.info("JIT unavailable", ["reason": reason])
                }
            case .failed(let reason):
                log.error("JIT self-test failed", ["reason": reason])
            }
            lastLoggedState = newState
        }
        wasActive = newState.isActive
    }

    /// Called when the app returns to the foreground: JIT can be lost.
    func handleForeground() {
        refresh()
    }

    // MARK: Helper status

    private func setTXMStatus(_ present: Bool?) {
        if present == true {
            diagnostics.txmStatus = .present
        } else if present == false {
            diagnostics.txmStatus = .notPresent
        } else {
            diagnostics.txmStatus = .unknown
        }
    }

    private func setHelperMessage(_ message: String?, error: Bool) {
        helperMessage = message
        helperMessageIsError = error
    }

    private func sendToHelper(_ request: RocramJITRequest) async -> Result<RocramJITRequest.Response, Error> {
        await withCheckedContinuation { continuation in
            JITBuiltInHost.send(request) { result in
                continuation.resume(returning: result)
            }
        }
    }

    /// Reads TXM/SPTM status through the bundled helper. Does nothing when the
    /// helper is not bundled or cannot run here.
    func refreshTXMStatus() async {
        guard JITBuiltInHost.unavailableReason(helperBundled: diagnostics.builtInHelperBundled) == nil else { return }
        let result = await sendToHelper(.probe)
        if case .success(let response) = result {
            setTXMStatus(response.txmPresent)
            if !verifiedActive {
                state = state(from: diagnostics)
            }
            log.info("TXM status read from helper", ["txm": diagnostics.txmStatus.rawValue])
        }
    }

    /// Checks that LocalDevVPN is reachable and that the Developer Disk Image
    /// is ready, through the helper. Requires an imported pairing file.
    @discardableResult
    func prepareBuiltIn() async -> Bool {
        if let reason = JITBuiltInHost.unavailableReason(helperBundled: diagnostics.builtInHelperBundled) {
            setHelperMessage(reason, error: true)
            log.error("Built-in JIT prepare unavailable", ["reason": reason])
            return false
        }
        if diagnostics.hasGetTaskAllow == false {
            let reason = "This installation does not have get-task-allow. Reinstall Rocram with a signing method that keeps the entitlement."
            setHelperMessage(reason, error: true)
            log.error("Built-in JIT prepare stopped: get-task-allow is missing")
            return false
        }
        let pairing: Data
        do {
            pairing = try JITPairingStore.data()
        } catch {
            setHelperMessage(error.localizedDescription, error: true)
            refresh()
            return false
        }
        guard !isPreparing else { return false }
        isPreparing = true
        defer { isPreparing = false }

        log.info("Built-in JIT prepare requested")
        let result = await sendToHelper(.prepare(pairingData: pairing))
        switch result {
        case .success(let response):
            setTXMStatus(response.txmPresent)
            setHelperMessage(response.message, error: !response.success)
            if !verifiedActive {
                state = state(from: diagnostics)
            }
            log.info("Built-in JIT prepare finished", [
                "success": response.success ? "yes" : "no",
                "txm": diagnostics.txmStatus.rawValue
            ])
            return response.success
        case .failure(let error):
            setHelperMessage(error.localizedDescription, error: true)
            log.error("Built-in JIT prepare failed", ["reason": error.localizedDescription])
            return false
        }
    }

    /// Deletes the helper's cached Developer Disk Image files. The next
    /// preparation downloads them again if needed.
    func resetDDICache() async {
        guard JITBuiltInHost.unavailableReason(helperBundled: diagnostics.builtInHelperBundled) == nil else { return }
        log.info("Developer Disk Image cache reset requested")
        let result = await sendToHelper(.resetDDI)
        switch result {
        case .success(let response):
            setTXMStatus(response.txmPresent)
            setHelperMessage(response.message, error: !response.success)
            log.info("Developer Disk Image cache reset finished", ["success": response.success ? "yes" : "no"])
        case .failure(let error):
            setHelperMessage(error.localizedDescription, error: true)
            log.error("Developer Disk Image cache reset failed", ["reason": error.localizedDescription])
        }
    }

    // MARK: Pairing file

    @discardableResult
    func importPairingFile(from url: URL) -> Bool {
        do {
            try JITPairingStore.importFile(from: url)
            setHelperMessage("Pairing file imported. Tap Check setup, then Enable JIT.", error: false)
            log.info("Pairing file imported")
            refresh()
            return true
        } catch {
            setHelperMessage(error.localizedDescription, error: true)
            log.error("Pairing file import failed", ["reason": error.localizedDescription])
            refresh()
            return false
        }
    }

    func removePairingFile() {
        JITPairingStore.remove()
        setHelperMessage("Pairing file removed.", error: false)
        log.info("Pairing file removed")
        refresh()
    }

    /// Reports a pairing file import failure from the file picker.
    func reportImportFailure(_ message: String) {
        setHelperMessage(message, error: true)
        log.error("Pairing file import failed", ["reason": message])
    }

    // MARK: Activation

    /// Builds the StikDebug request URL. Opening the URL is not treated as success.
    func stikDebugRequestURL(bundleID: String, forceScript: Bool) -> URL? {
        var components = URLComponents()
        components.scheme = "stikdebug"
        components.host = "enable-jit"
        var items = [
            URLQueryItem(name: "bundle-id", value: bundleID),
            URLQueryItem(name: "pid", value: String(getpid()))
        ]
        // StikJIT: include the script only where TXM/SPTM is present. The
        // "Force JIT script" toggle lets the user run it anyway.
        if diagnostics.txmStatus == .present || forceScript {
            items.append(URLQueryItem(name: "script-name", value: Self.jitScriptName))
        }
        components.queryItems = items
        return components.url
    }

    @discardableResult
    func enableJIT(method: JITMethod, forceScript: Bool) async -> Bool {
        cancelRequested = false
        refresh()
        if state.isActive {
            return true
        }
        guard !isEnabling else { return false }
        isEnabling = true
        defer { isEnabling = false }

        log.info("JIT activation requested", ["method": method.rawValue])

        if diagnostics.hasGetTaskAllow == false {
            let reason = "This installation does not have get-task-allow. Reinstall Rocram with a signing method that keeps the entitlement."
            state = .failed(reason: reason)
            log.error("JIT activation stopped: get-task-allow is missing")
            return false
        }

        switch method {
        case .stikDebug:
            guard diagnostics.stikDebugInstalled else {
                let reason = "StikDebug is not installed. Install it and import this iPhone's pairing file, or select Built-in StikJIT."
                state = .failed(reason: reason)
                log.error("JIT activation failed: StikDebug is not installed")
                return false
            }
            // Resolve TXM/SPTM before building the request, so the script
            // parameter is right. Unknown is never treated as absent.
            if diagnostics.txmStatus == .unknown {
                await refreshTXMStatus()
            }
            if diagnostics.txmStatus == .unknown && !forceScript {
                let reason = "StikJIT could not determine whether TXM/SPTM is present. Turn on Force JIT script to send the universal.js script anyway."
                state = .failed(reason: reason)
                log.error("JIT activation failed: TXM status unknown")
                return false
            }
            guard let bundleID = Bundle.main.bundleIdentifier,
                  let url = stikDebugRequestURL(bundleID: bundleID, forceScript: forceScript) else {
                let reason = "Could not build the StikDebug request URL."
                state = .failed(reason: reason)
                log.error("JIT activation failed: invalid request URL")
                return false
            }
            log.info("Opening StikDebug", ["url": url.absoluteString, "script": (diagnostics.txmStatus == .present || forceScript) ? Self.jitScriptName : "none"])
            let opened = await UIApplication.shared.open(url)
            guard opened else {
                let reason = "iOS did not open the StikDebug URL."
                state = .failed(reason: reason)
                log.error("JIT activation failed: StikDebug URL was not opened")
                return false
            }
            log.info("StikDebug opened. Waiting for the debugger and the JIT self-test.")
            return await waitForSelfTest(
                timeout: Self.waitTimeoutSeconds,
                method: method,
                allowProtocol: diagnostics.txmStatus == .present || forceScript
            )

        case .waitForDebugger:
            log.info("Waiting for an external debugger to attach (for example with Xcode or StikDebug).")
            return await waitForSelfTest(timeout: Self.waitTimeoutSeconds, method: method, allowProtocol: false)

        case .builtInStikJIT:
            if diagnostics.runningInLiveContainer {
                let reason = "Built-in StikJIT does not work inside LiveContainer, because LiveContainer cannot host the helper extension. Select StikDebug instead."
                state = .failed(reason: reason)
                log.error("JIT activation stopped: LiveContainer")
                return false
            }
            return await enableBuiltIn(forceScript: forceScript)
        }
    }

    /// Built-in StikJIT: start the helper, which attaches through
    /// StikJIT.framework. Without TXM the helper attaches and detaches at once,
    /// and the plain self-test verifies JIT. With TXM the universal script stays
    /// attached, Rocram runs the region test and detaches, and the helper then
    /// finishes.
    private func enableBuiltIn(forceScript: Bool) async -> Bool {
        if let reason = JITBuiltInHost.unavailableReason(helperBundled: diagnostics.builtInHelperBundled) {
            state = .failed(reason: reason)
            log.error("JIT activation failed: built-in StikJIT unavailable", [
                "reason": reason,
                "helperBundled": diagnostics.builtInHelperBundled ? "yes" : "no"
            ])
            return false
        }
        let pairing: Data
        do {
            pairing = try JITPairingStore.data()
        } catch {
            let reason = "Built-in StikJIT needs this iPhone's pairing file. Import it first."
            state = .failed(reason: reason)
            setHelperMessage(reason, error: true)
            log.error("JIT activation failed: pairing file missing")
            return false
        }

        // Read TXM/SPTM status first. The helper needs it to decide between
        // plain attach and the universal script.
        if diagnostics.txmStatus == .unknown {
            await refreshTXMStatus()
        }
        if diagnostics.txmStatus == .unknown && !forceScript {
            let reason = "StikJIT could not determine whether TXM/SPTM is present. Turn on Force JIT script to run the universal script anyway."
            state = .failed(reason: reason)
            log.error("JIT activation failed: TXM status unknown")
            return false
        }

        builtInOutcome = nil
        log.info("Starting built-in StikJIT helper", [
            "pid": String(getpid()),
            "forceScript": forceScript ? "yes" : "no",
            "txm": diagnostics.txmStatus.rawValue
        ])
        let request = RocramJITRequest.enable(targetPID: getpid(), pairingData: pairing, forceScript: forceScript)
        JITBuiltInHost.send(request, started: { [weak self] in
            self?.log.info("JIT helper started the attach request")
        }, completion: { [weak self] result in
            Task { @MainActor in
                guard let self, !self.verifiedActive else { return }
                switch result {
                case .success(let response):
                    self.builtInOutcome = .response(response)
                case .failure(let error):
                    self.builtInOutcome = .failure(error.localizedDescription)
                }
            }
        })
        return await waitForBuiltInReadiness(timeout: Self.waitTimeoutSeconds)
    }

    private func markProtocolVerified() -> Bool {
        verifiedActive = true
        diagnostics.txmStatus = .present
        diagnostics.mappingSucceeded = true
        diagnostics.mappingDetail = "mmap(MAP_JIT) succeeded"
        diagnostics.executionTestResult = "Passed (protocol region test returned 42)"
        state = .active
        lastLoggedState = .active
        wasActive = true
        log.info("JIT active: TXM/SPTM region test executed generated ARM64 code")
        return true
    }

    @discardableResult
    private func failBuiltIn(_ reason: String) -> Bool {
        state = .failed(reason: reason)
        lastLoggedState = state
        log.error("JIT activation failed", [
            "method": JITMethod.builtInStikJIT.rawValue,
            "reason": reason,
            "txm": diagnostics.txmStatus.rawValue
        ])
        return false
    }

    private func waitForBuiltInReadiness(timeout: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        var lastReason = "Timed out after \(Int(timeout)) seconds."
        var tracedSince: Date?
        var protocolTest: JITSelfTestResult?

        while Date() < deadline {
            if Task.isCancelled || cancelRequested {
                cancelRequested = false
                state = .unavailable(reason: "JIT activation was cancelled.")
                log.warning("JIT wait cancelled")
                return false
            }

            if let outcome = builtInOutcome {
                builtInOutcome = nil
                switch outcome {
                case .failure(let message):
                    return failBuiltIn("The JIT helper could not run: \(message)")
                case .response(let response):
                    setTXMStatus(response.txmPresent)
                    if !response.success {
                        return failBuiltIn("The JIT helper failed: \(response.message)")
                    }
                    // The enable request returned, so the helper has detached.
                    if diagnostics.txmStatus == .present {
                        if case .passed? = protocolTest {
                            return markProtocolVerified()
                        }
                        let detail: String
                        if case .failed(let reason)? = protocolTest {
                            detail = reason
                        } else if case .mappingDenied(let reason)? = protocolTest {
                            detail = reason
                        } else {
                            detail = "The TXM/SPTM region test did not run."
                        }
                        return failBuiltIn("The JIT script finished, but the region test failed: \(detail)")
                    }
                    // No TXM: attach and detach is enough. Run the plain self-test.
                    diagnostics = collectDiagnostics()
                    if state(from: diagnostics).isActive || verifiedActive {
                        verifiedActive = true
                        state = .active
                        lastLoggedState = .active
                        wasActive = true
                        log.info("JIT active: self-test passed after built-in helper attach", [
                            "txm": diagnostics.txmStatus.rawValue,
                            "debugged": Self.isDebugged() ? "yes" : "no"
                        ])
                        return true
                    }
                    lastReason = state(from: diagnostics).detail
                }
            }

            if Self.isDebugged() {
                if tracedSince == nil {
                    tracedSince = Date()
                }
                if let since = tracedSince,
                   Date().timeIntervalSince(since) >= Self.scriptAttachSettleSeconds,
                   protocolTest == nil {
                    // The debugger stayed attached. The helper is running the
                    // universal script, which waits for breakpoint calls.
                    diagnostics.txmStatus = .present
                    let result = runProtocolSelfTest()
                    protocolTest = result
                    log.info("TXM/SPTM region test finished", ["result": Self.describe(result)])
                    switch result {
                    case .passed:
                        return markProtocolVerified()
                    case .failed(let reason):
                        return failBuiltIn("The JIT region test failed: \(reason)")
                    case .mappingDenied(let reason):
                        return failBuiltIn("The JIT region test could not map memory: \(reason)")
                    case .executionSkipped(let reason):
                        lastReason = reason
                    }
                }
            } else {
                tracedSince = nil
            }

            try? await Task.sleep(nanoseconds: 250_000_000)
        }

        refresh()
        let reason = "JIT was not ready within \(Int(timeout)) seconds. \(lastReason)"
        state = .failed(reason: reason)
        lastLoggedState = state
        log.error("JIT activation timed out", [
            "method": JITMethod.builtInStikJIT.rawValue,
            "reason": reason,
            "txm": diagnostics.txmStatus.rawValue
        ])
        return false
    }

    /// Polls the self-test until it passes or the timeout elapses.
    /// Only a passing self-test marks JIT active.
    private func waitForSelfTest(timeout: TimeInterval, method: JITMethod, allowProtocol: Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        var lastReason = "Timed out after \(Int(timeout)) seconds."
        var tracedSince: Date?
        var protocolTest: JITSelfTestResult?

        while Date() < deadline {
            if Task.isCancelled || cancelRequested {
                cancelRequested = false
                state = .unavailable(reason: "JIT activation was cancelled.")
                log.warning("JIT wait cancelled")
                return false
            }

            if Self.isDebugged() {
                if tracedSince == nil {
                    tracedSince = Date()
                }
            } else {
                tracedSince = nil
            }

            let d = collectDiagnostics()
            diagnostics = d
            switch runStateForDiagnostics(d) {
            case .active:
                state = .active
                lastLoggedState = .active
                wasActive = true
                log.info("JIT active: self-test passed after activation", ["method": method.rawValue, "debugged": d.isDebugged ? "yes" : "no"])
                return true
            case .failed, .unavailable:
                lastReason = state(from: d).detail
            }

            // With TXM present, or with the script forced, StikDebug keeps its
            // script attached and waits for breakpoint calls. Run the region test.
            if allowProtocol,
               let since = tracedSince,
               Date().timeIntervalSince(since) >= Self.scriptAttachSettleSeconds,
               protocolTest == nil {
                let result = runProtocolSelfTest()
                protocolTest = result
                log.info("TXM/SPTM region test finished", ["result": Self.describe(result)])
                switch result {
                case .passed:
                    return markProtocolVerified()
                case .failed(let reason):
                    state = .failed(reason: "The JIT region test failed: \(reason)")
                    lastLoggedState = state
                    log.error("JIT region test failed", ["reason": reason])
                    return false
                case .mappingDenied(let reason):
                    state = .failed(reason: "The JIT region test could not map memory: \(reason)")
                    lastLoggedState = state
                    log.error("JIT region test mapping denied", ["reason": reason])
                    return false
                case .executionSkipped(let reason):
                    lastReason = reason
                }
            }

            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        refresh()
        let reason: String
        if diagnostics.isDebugged {
            reason = "A debugger attached, but the JIT self-test did not pass within \(Int(timeout)) seconds. \(lastReason)"
        } else {
            reason = "No debugger attached within \(Int(timeout)) seconds. \(lastReason)"
        }
        state = .failed(reason: reason)
        lastLoggedState = state
        log.error("JIT activation failed", ["method": method.rawValue, "reason": reason, "txm": diagnostics.txmStatus.rawValue])
        return false
    }

    private func runStateForDiagnostics(_ d: JITDiagnostics) -> JITActivationState {
        if verifiedActive || d.executionTestResult.hasPrefix("Passed") { return .active }
        if d.executionTestResult.hasPrefix("Failed") { return .failed(reason: d.executionTestResult) }
        return .unavailable(reason: state(from: d).detail)
    }

    /// Stops a wait that is in progress.
    func cancelWaiting() {
        cancelRequested = true
    }
}
