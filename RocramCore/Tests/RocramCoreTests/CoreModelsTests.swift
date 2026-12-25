import XCTest
@testable import RocramCore

final class SettingsTests: XCTestCase {
    func testDefaultProfileIsBalanced() {
        let settings = RocramSettings()
        XCTAssertEqual(settings.profile, .balanced)
        XCTAssertEqual(settings.graphics.fpsLimit, 40)
        XCTAssertEqual(settings.graphics.resolutionScale, 0.8, accuracy: 0.0001)
        XCTAssertFalse(settings.memory.enabled)
        XCTAssertEqual(settings.jit.method, .builtInStikJIT)
    }

    func testApplyProfileWithoutMSAASupport() {
        var settings = RocramSettings()
        settings.applyProfile(.performance)
        XCTAssertEqual(settings.graphics.fpsLimit, 30)
        XCTAssertEqual(settings.graphics.resolutionScale, 0.6, accuracy: 0.0001)
        XCTAssertFalse(settings.graphics.shadowsEnabled)
        XCTAssertEqual(settings.memory.textureBudgetMB, 256)
        settings.applyProfile(.quality, engineSupportsMSAA: false)
        XCTAssertEqual(settings.graphics.msaaSamples, 1)
        settings.applyProfile(.quality, engineSupportsMSAA: true)
        XCTAssertEqual(settings.graphics.msaaSamples, 4)
        XCTAssertEqual(settings.graphics.fpsLimit, 60)
        XCTAssertEqual(settings.memory.textureBudgetMB, 768)
    }

    func testSanitizeRepairsBadValues() {
        var settings = RocramSettings()
        settings.graphics.resolutionScale = 9
        settings.graphics.fpsLimit = 777
        settings.graphics.msaaSamples = 3
        settings.logging.maxEntries = 10
        settings.sanitize()
        XCTAssertEqual(settings.graphics.resolutionScale, 1.0)
        XCTAssertEqual(settings.graphics.fpsLimit, 40)
        XCTAssertEqual(settings.graphics.msaaSamples, 1)
        XCTAssertEqual(settings.logging.maxEntries, 200)
    }

    func testStoreRoundTripAndFallback() throws {
        let persistence = MemorySettingsPersistence()
        let store = SettingsStore(persistence: persistence)
        var changeCount = 0
        store.onChange = { _ in changeCount += 1 }
        let result = store.update { settings in
            settings.memory.enabled = true
            settings.profile = .performance
            settings.playerSettings()
        }
        guard case .success(let saved) = result else { return XCTFail("save failed") }
        XCTAssertTrue(saved.memory.enabled)
        XCTAssertEqual(saved.graphics.fpsLimit, 30)
        XCTAssertEqual(changeCount, 1)

        let reloaded = SettingsStore(persistence: persistence)
        XCTAssertEqual(reloaded.settings, saved)
        XCTAssertFalse(reloaded.usedDefaultFallback)

        let corrupt = MemorySettingsPersistence(data: Data("not json".utf8))
        let fallback = SettingsStore(persistence: corrupt)
        XCTAssertTrue(fallback.usedDefaultFallback)
        XCTAssertEqual(fallback.settings, RocramSettings())
    }

    func testFilePersistenceCreatesDirectory() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("rocram-settings-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("nested/settings.json")
        let store = SettingsStore(persistence: FileSettingsPersistence(url: url))
        store.update { $0.input.mouseSensitivity = 2.5 }
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        let reloaded = SettingsStore(persistence: FileSettingsPersistence(url: url))
        XCTAssertEqual(reloaded.settings.input.mouseSensitivity, 2.5, accuracy: 0.0001)
    }
}

private extension RocramSettings {
    mutating func playerSettings() {
        applyProfile(.performance)
    }
}

final class LogStoreTests: XCTestCase {
    func testFilterBySeverityCategoryAndSearch() {
        let store = LogStore(maxEntries: 100)
        store.add(severity: .info, category: .jit, message: "JIT self-test started")
        store.add(severity: .error, category: .jit, message: "JIT self-test failed", metadata: ["reason": "MAP_JIT denied"])
        store.add(severity: .warning, category: .memory, message: "Memory level warning")
        store.add(severity: .critical, category: .memory, message: "Jetsam risk")

        XCTAssertEqual(store.snapshot().count, 4)
        XCTAssertEqual(store.snapshot(filter: LogFilter(severities: [.error, .critical])).count, 2)
        XCTAssertEqual(store.snapshot(filter: LogFilter(categories: [.memory])).count, 2)
        XCTAssertEqual(store.snapshot(filter: LogFilter(searchText: "self-test")).count, 2)
        XCTAssertEqual(store.snapshot(filter: LogFilter(searchText: "map_jit")).count, 1)
        XCTAssertEqual(store.snapshot(filter: LogFilter(searchText: "MISSING", severities: [.error])).count, 0)
    }

    func testRingBufferDropsOldest() {
        let store = LogStore(maxEntries: 200)
        for index in 0..<260 {
            store.add(severity: .debug, category: .app, message: "entry \(index)")
        }
        XCTAssertEqual(store.count, 200)
        let entries = store.snapshot()
        XCTAssertEqual(entries.first?.message, "entry 60")
        XCTAssertEqual(entries.last?.message, "entry 259")
    }

    func testTrimAndClear() {
        let store = LogStore(maxEntries: 1000)
        for index in 0..<50 {
            store.add(severity: .info, category: .app, message: "line \(index)")
        }
        XCTAssertEqual(store.trim(keepingNewest: 500), 0)
        XCTAssertEqual(store.trim(keepingNewest: 10), 40)
        XCTAssertEqual(store.snapshot().first?.message, "line 40")
        XCTAssertEqual(store.clear(), 10)
        XCTAssertEqual(store.count, 0)
    }

    func testExportReportContainsContextAndMetadata() {
        let store = LogStore()
        store.add(severity: .error, category: .jit, message: "JIT failed", metadata: ["state": "untraced"])
        let report = store.exportReport(context: ["iOS": "26.0", "Device": "iPhone 15,5"])
        XCTAssertTrue(report.contains("Rocram diagnostic report"))
        XCTAssertTrue(report.contains("iOS: 26.0"))
        XCTAssertTrue(report.contains("[ERROR] [jit] JIT failed"))
        XCTAssertTrue(report.contains("state=untraced"))
    }

    func testChangeCallbackFires() {
        let store = LogStore()
        var count = 0
        store.onChange = { count += 1 }
        store.add(severity: .info, category: .app, message: "x")
        store.clear()
        XCTAssertEqual(count, 2)
    }
}

final class PerformanceMathTests: XCTestCase {
    func testFrameTimeTracker() throws {
        var tracker = FrameTimeTracker(capacity: 100, targetFPS: 30)
        XCTAssertNil(tracker.snapshot())
        for _ in 0..<100 {
            tracker.record(frameDurationSeconds: 1.0 / 30.0)
        }
        let stats = try XCTUnwrap(tracker.snapshot())
        XCTAssertEqual(stats.fps, 30, accuracy: 0.01)
        XCTAssertEqual(stats.averageFrameTimeMs, 33.333, accuracy: 0.01)
        XCTAssertEqual(stats.p95FrameTimeMs, 33.333, accuracy: 0.01)
        XCTAssertEqual(stats.worstFrameTimeMs, 33.333, accuracy: 0.01)
        XCTAssertEqual(stats.lateFrameCount, 0)
    }

    func testFrameTimeTrackerCountsLateFramesAndIgnoresBadSamples() throws {
        var tracker = FrameTimeTracker(capacity: 3, targetFPS: 30)
        tracker.record(frameDurationSeconds: 1.0 / 60.0)
        tracker.record(frameDurationSeconds: 0.1)
        tracker.record(frameDurationSeconds: 0)
        tracker.record(frameDurationSeconds: .nan)
        tracker.record(frameDurationSeconds: 1.0 / 30.0)
        let stats = try XCTUnwrap(tracker.snapshot())
        XCTAssertEqual(stats.sampleCount, 3, "zero and NaN samples are ignored")
        XCTAssertEqual(stats.lateFrameCount, 1)
        XCTAssertEqual(stats.worstFrameTimeMs, 100, accuracy: 0.001)
        XCTAssertEqual(stats.p95FrameTimeMs, 33.333, accuracy: 0.01, "p95 of three samples is the middle one")
    }

    func testDisplayRefreshTracker() throws {
        var tracker = DisplayRefreshTracker()
        var time = 0.0
        for _ in 0..<60 {
            tracker.record(timestamp: time)
            time += 1.0 / 60.0
        }
        XCTAssertEqual(try XCTUnwrap(tracker.refreshRate()), 60, accuracy: 0.01)
    }

    func testMemoryLevels() {
        let physical: UInt64 = 6 * 1024 * 1024 * 1024
        XCTAssertEqual(MemoryPolicy.level(availableBytes: physical / 2, physicalBytes: physical), .normal)
        XCTAssertEqual(MemoryPolicy.level(availableBytes: physical / 5, physicalBytes: physical), .warning)
        XCTAssertEqual(MemoryPolicy.level(availableBytes: physical / 12, physicalBytes: physical), .critical)
        XCTAssertEqual(MemoryPolicy.level(availableBytes: physical / 30, physicalBytes: physical), .emergency)
        XCTAssertEqual(MemoryPolicy.level(availableBytes: physical / 2, physicalBytes: physical, pressure: .warning), .warning)
        XCTAssertEqual(MemoryPolicy.level(availableBytes: physical / 2, physicalBytes: physical, pressure: .critical), .critical)
        XCTAssertEqual(MemoryPolicy.level(availableBytes: physical / 2, physicalBytes: physical, memoryWarning: true), .critical)
    }

    func testTrimPolicy() {
        XCTAssertEqual(MemoryPolicy.trimFraction(for: .normal), 1.0)
        XCTAssertEqual(MemoryPolicy.trimFraction(for: .warning), 0.7)
        XCTAssertEqual(MemoryPolicy.trimFraction(for: .critical), 0.4)
        XCTAssertEqual(MemoryPolicy.trimFraction(for: .emergency), 0.1)
        XCTAssertFalse(MemoryPolicy.dropsDecodedCaches(at: .warning))
        XCTAssertTrue(MemoryPolicy.dropsDecodedCaches(at: .critical))
        XCTAssertEqual(MemoryPolicy.logRetention(at: .emergency, normalCapacity: 5000), 500)
        XCTAssertEqual(MemoryPolicy.logRetention(at: .normal, normalCapacity: 5000), 5000)
    }

    func testByteFormat() {
        XCTAssertEqual(ByteFormat.string(Int64(0)), "0 B")
        XCTAssertEqual(ByteFormat.string(Int64(512)), "512 B")
        XCTAssertEqual(ByteFormat.string(Int64(1536)), "1.5 KB")
        XCTAssertEqual(ByteFormat.string(Int64(1_500_000_000)), "1.4 GB")
        XCTAssertEqual(ByteFormat.string(Int64(-1)), "—")
    }

    func testInstallFolderNamesAreSafe() {
        let id = UUID()
        let name = InstallationStoreLayout.makeFolderName(binaryType: .windowsStudio64, deployment: "version-c1f9d027352b4852", id: id)
        XCTAssertTrue(InstallationStoreLayout.isSafeFolderName(name))
        XCTAssertTrue(name.hasPrefix("WindowsStudio64-version-c1f9d027352b4852-"))
        XCTAssertFalse(InstallationStoreLayout.isSafeFolderName("../escape"))
        XCTAssertFalse(InstallationStoreLayout.isSafeFolderName("a/b"))
        XCTAssertFalse(InstallationStoreLayout.isSafeFolderName(""))
    }

    func testInstallRecordStoreRoundTrip() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("rocram-installs-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let layout = InstallationStoreLayout(root: directory)
        let record = InstallationRecord(
            binaryType: .windowsStudio64,
            deployment: "version-f4c79f07a7ec40d0",
            version: "0.750.0.7502041",
            packages: ["RobloxStudio.zip"],
            folderName: "WindowsStudio64-version-f4c79f07a7ec40d0-abc",
            state: .installed,
            bytesOnDisk: 123_456
        )
        try InstallRecordStore.save([record], to: layout.recordsURL)
        let loaded = try InstallRecordStore.load(from: layout.recordsURL)
        XCTAssertEqual(loaded, [record])
        XCTAssertEqual(loaded[0].versionDisplay, "0.750.0.7502041")
        XCTAssertEqual(try InstallRecordStore.load(from: directory.appendingPathComponent("missing.json")), [])
    }
}
