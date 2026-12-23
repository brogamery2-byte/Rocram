import XCTest
@testable import RocramCore

final class CompatibilityTests: XCTestCase {
    private func x64Info(imports: [String]) -> PEInfo {
        PEInfo(machine: .x86_64, subsystem: .windowsGUI, importedLibraries: imports, is64Bit: true, imageSize: 0x4000)
    }

    func testWindowsPlayerIsBlocked() {
        let inspection = PackageInspection(
            binaryType: .windowsPlayer,
            packageNames: ["RobloxApp.zip"],
            fileNames: ["RobloxPlayerBeta.exe"],
            peInfo: x64Info(imports: ["d3d11.dll", "kernel32.dll"]),
            detectedFormat: .windowsPE,
            engineLinked: true,
            jitActive: true
        )
        let report = CompatibilityAnalyzer.analyze(inspection)
        XCTAssertEqual(report.verdict, .blocked)
        XCTAssertTrue(report.findings.contains { $0.title == "Windows Player is not supported" && $0.severity == .blocker })
        XCTAssertTrue(report.findings.contains { $0.title == "Roblox policy" })
        XCTAssertTrue(report.findings.contains { $0.title == "Direct3D renderer" })
        XCTAssertTrue(report.findings.contains { $0.title == "x86-64 code needs translation" })
        XCTAssertGreaterThanOrEqual(report.blockers.count, 2)
        // Engine and JIT are fine, so no engine/JIT warnings are added.
        XCTAssertFalse(report.findings.contains { $0.title == "Engine not linked in this build" })
        XCTAssertFalse(report.findings.contains { $0.title == "JIT is not active" })
    }

    func testWindowsStudioNeedsInvestigation() {
        let inspection = PackageInspection(
            binaryType: .windowsStudio64,
            packageNames: ["RobloxStudio.zip"],
            fileNames: ["RobloxStudioBeta.exe"],
            peInfo: x64Info(imports: ["d3d11.dll", "dxgi.dll"]),
            detectedFormat: .windowsPE,
            engineLinked: false,
            jitActive: false,
            physicalMemoryBytes: 6 * 1024 * 1024 * 1024
        )
        let report = CompatibilityAnalyzer.analyze(inspection)
        XCTAssertEqual(report.verdict, .requiresInvestigation)
        XCTAssertEqual(report.blockers.count, 0)
        XCTAssertTrue(report.findings.contains { $0.title == "Memory requirement" })
        XCTAssertTrue(report.findings.contains { $0.title == "Studio has not been verified on this engine" })
        XCTAssertTrue(report.findings.contains { $0.title == "Engine not linked in this build" })
        XCTAssertTrue(report.findings.contains { $0.title == "JIT is not active" })
        XCTAssertTrue(report.findings.contains { $0.title == "Precision input needed" })
    }

    func testMacPackagesAreUnsupported() {
        for type in [RobloxBinaryType.macPlayer, .macStudio] {
            let report = CompatibilityAnalyzer.analyze(PackageInspection(
                binaryType: type,
                packageNames: [],
                detectedFormat: .machO,
                engineLinked: true,
                jitActive: true
            ))
            XCTAssertEqual(report.verdict, .unsupported)
            XCTAssertTrue(report.findings.contains { $0.title == "macOS build cannot run on iOS" })
        }
        let studio = CompatibilityAnalyzer.analyze(PackageInspection(
            binaryType: .macStudio,
            packageNames: [],
            detectedFormat: .unknown,
            engineLinked: true,
            jitActive: true
        ))
        XCTAssertTrue(studio.findings.contains { $0.title == "No verified package source" })
    }

    func test32BitIsUnsupported() {
        let pe = PEInfo(machine: .i386, subsystem: .windowsGUI, importedLibraries: [], is64Bit: false, imageSize: 0)
        let report = CompatibilityAnalyzer.analyze(PackageInspection(
            binaryType: .windowsStudio64,
            packageNames: ["RobloxStudio.zip"],
            peInfo: pe,
            detectedFormat: .windowsPE,
            engineLinked: true,
            jitActive: true
        ))
        XCTAssertEqual(report.verdict, .unsupported)
        XCTAssertTrue(report.findings.contains { $0.title == "32-bit x86 is not planned" })
    }

    func testUninspectedPackageGetsWarning() {
        let report = CompatibilityAnalyzer.analyze(PackageInspection(
            binaryType: .windowsStudio64,
            packageNames: ["RobloxStudio.zip"],
            peInfo: nil,
            detectedFormat: .zipArchive,
            engineLinked: true,
            jitActive: true
        ))
        XCTAssertTrue(report.findings.contains { $0.title == "Binary not inspected" })
        XCTAssertEqual(report.verdict, .requiresInvestigation)
    }
}
