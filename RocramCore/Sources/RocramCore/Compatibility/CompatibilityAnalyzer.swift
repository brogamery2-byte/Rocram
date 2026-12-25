import Foundation

public enum CompatibilityVerdict: String, Codable, Sendable {
    case supported
    case experimental
    case requiresInvestigation
    case unsupported
    case blocked

    public var displayName: String {
        switch self {
        case .supported: return "Supported"
        case .experimental: return "Experimental"
        case .requiresInvestigation: return "Needs investigation"
        case .unsupported: return "Not supported"
        case .blocked: return "Blocked"
        }
    }

    public var explanation: String {
        switch self {
        case .supported: return "A proven path exists on this device."
        case .experimental: return "The parts are proven, but this combination is not."
        case .requiresInvestigation: return "Not enough evidence yet. Do not expect it to run."
        case .unsupported: return "A hard technical blocker exists."
        case .blocked: return "Policy or anti-cheat blocks this use."
        }
    }
}

public enum FindingSeverity: String, Codable, Sendable {
    case info
    case warning
    case blocker
}

public struct CompatibilityFinding: Codable, Equatable, Identifiable, Sendable {
    public var id: String { title }
    public let severity: FindingSeverity
    public let title: String
    public let detail: String
    public let source: String?

    public init(severity: FindingSeverity, title: String, detail: String, source: String? = nil) {
        self.severity = severity
        self.title = title
        self.detail = detail
        self.source = source
    }
}

public struct CompatibilityReport: Codable, Equatable, Sendable {
    public let binaryType: RobloxBinaryType
    public let verdict: CompatibilityVerdict
    public let summary: String
    public let findings: [CompatibilityFinding]

    public init(
        binaryType: RobloxBinaryType,
        verdict: CompatibilityVerdict,
        summary: String,
        findings: [CompatibilityFinding]
    ) {
        self.binaryType = binaryType
        self.verdict = verdict
        self.summary = summary
        self.findings = findings
    }

    public var blockers: [CompatibilityFinding] {
        findings.filter { $0.severity == .blocker }
    }
}

/// Input to the analyzer. Everything here is observed from the downloaded
/// package or the running app; nothing is assumed.
public struct PackageInspection: Equatable, Sendable {
    public let binaryType: RobloxBinaryType
    public let packageNames: [String]
    /// Names of files inside the packages, when known.
    public let fileNames: [String]
    public let peInfo: PEInfo?
    public let detectedFormat: DetectedBinaryFormat
    public let engineLinked: Bool
    public let jitActive: Bool
    public let physicalMemoryBytes: UInt64?

    public init(
        binaryType: RobloxBinaryType,
        packageNames: [String],
        fileNames: [String] = [],
        peInfo: PEInfo? = nil,
        detectedFormat: DetectedBinaryFormat,
        engineLinked: Bool,
        jitActive: Bool,
        physicalMemoryBytes: UInt64? = nil
    ) {
        self.binaryType = binaryType
        self.packageNames = packageNames
        self.fileNames = fileNames
        self.peInfo = peInfo
        self.detectedFormat = detectedFormat
        self.engineLinked = engineLinked
        self.jitActive = jitActive
        self.physicalMemoryBytes = physicalMemoryBytes
    }
}

public enum CompatibilityAnalyzer {
    private static let wineHQPlayerURL = "https://appdb.winehq.org/objectManager.php?iId=15961&sClass=version"
    private static let emulatorPolicyURL = "https://devforum.roblox.com/t/an-update-on-using-third-party-emulators/3867040"
    private static let studioRequirementsURL = "https://create.roblox.com/docs/en-us/studio/setup"
    private static let termsURL = "https://en.help.roblox.com/hc/en-us/articles/115004647846-Roblox-Terms-of-Use"

    public static func analyze(_ inspection: PackageInspection) -> CompatibilityReport {
        var findings: [CompatibilityFinding] = []
        let type = inspection.binaryType
        var verdict: CompatibilityVerdict = .requiresInvestigation

        // Architecture and format facts.
        if inspection.detectedFormat == .machO || type.platform == .macOS {
            findings.append(CompatibilityFinding(
                severity: .blocker,
                title: "macOS build cannot run on iOS",
                detail: "This package contains a macOS application (Mach-O). It needs macOS frameworks such as AppKit that iOS does not provide. No compatibility layer in Rocram can supply them.",
                source: "https://developer.apple.com/documentation/appkit"
            ))
            if type == .macStudio {
                findings.append(CompatibilityFinding(
                    severity: .blocker,
                    title: "No verified package source",
                    detail: "Roblox does not publish a manifest or a documented ARM64 Studio package URL. Rocram does not guess URLs.",
                    source: studioRequirementsURL
                ))
            }
            verdict = .unsupported
            return CompatibilityReport(
                binaryType: type,
                verdict: verdict,
                summary: "\(type.displayName) is a macOS application and cannot run on iPhone.",
                findings: findings
            )
        }

        if let pe = inspection.peInfo {
            findings.append(CompatibilityFinding(
                severity: .info,
                title: "Windows \(pe.machine.displayName) binary",
                detail: "Machine: \(pe.machine.displayName). Subsystem: \(pe.subsystem.displayName). Imported libraries: \(pe.importedLibraries.count).",
                source: nil
            ))
            if pe.isX86_64 {
                findings.append(CompatibilityFinding(
                    severity: .warning,
                    title: "x86-64 code needs translation",
                    detail: "The engine translates x86-64 instructions to ARM64 at run time (FEX-Emu). This costs CPU time and requires JIT. It is the main reason frame rates cannot be predicted without measurement.",
                    source: "https://github.com/FEX-Emu/FEX"
                ))
            } else if pe.is32Bit {
                findings.append(CompatibilityFinding(
                    severity: .blocker,
                    title: "32-bit x86 is not planned",
                    detail: "A 32-bit x86 program needs a 32-bit Windows environment (WoW64). Rocram's engine plan targets 64-bit only.",
                    source: nil
                ))
                verdict = .unsupported
            }
            let graphicsImports = pe.importedLibraries.filter {
                ["d3d11.dll", "dxgi.dll", "d3d9.dll", "d3d12.dll", "d3dcompiler_47.dll"].contains($0)
            }
            if !graphicsImports.isEmpty {
                findings.append(CompatibilityFinding(
                    severity: .info,
                    title: "Direct3D renderer",
                    detail: "Imports \(graphicsImports.joined(separator: ", ")). The engine translates Direct3D 9/10/11 to Metal (DXMT).",
                    source: "https://github.com/3Shain/dxmt"
                ))
            }
        } else {
            findings.append(CompatibilityFinding(
                severity: .warning,
                title: "Binary not inspected",
                detail: "Rocram did not find a PE executable to inspect in the downloaded packages. Compatibility cannot be judged from names alone.",
                source: nil
            ))
        }

        switch type {
        case .windowsPlayer:
            verdict = .blocked
            findings.append(CompatibilityFinding(
                severity: .blocker,
                title: "Windows Player is not supported",
                detail: "Roblox Player's anti-cheat and Roblox's restrictions on third-party emulators block this use. WineHQ rates the Player \"Garbage\". Rocram installs and inspects the official package but will not launch the Player.",
                source: wineHQPlayerURL
            ))
            findings.append(CompatibilityFinding(
                severity: .blocker,
                title: "Roblox policy",
                detail: "Roblox restricts access from third-party emulators and its Terms of Use forbid unauthorised access and circumvention. Use the official Roblox iOS app to play.",
                source: emulatorPolicyURL
            ))

        case .windowsStudio64:
            if verdict != .unsupported {
                verdict = .requiresInvestigation
            }
            findings.append(CompatibilityFinding(
                severity: .warning,
                title: "Studio has not been verified on this engine",
                detail: "Studio is a desktop application with a Qt-based editor and a Direct3D renderer. Running it on iOS has not been demonstrated. Treat any launch as an experiment and read the console.",
                source: nil
            ))
            findings.append(CompatibilityFinding(
                severity: .warning,
                title: "Memory requirement",
                detail: "Roblox lists 3 GB RAM minimum and 8 GB recommended for Studio. An iPhone 13 Pro Max has 6 GB, and iOS gives an app less than the physical total. Expect jetsam if Studio's working set exceeds the limit.",
                source: studioRequirementsURL
            ))
            findings.append(CompatibilityFinding(
                severity: .info,
                title: "Precision input needed",
                detail: "Studio needs pointer precision, scroll, right-click, and keyboard shortcuts. Use Studio precision mode and an external keyboard and mouse where possible.",
                source: nil
            ))

        case .macPlayer, .macStudio:
            verdict = .unsupported
        }

        if type.platform == .windows && !inspection.engineLinked {
            findings.append(CompatibilityFinding(
                severity: .warning,
                title: "Engine not linked in this build",
                detail: "Downloading and inspecting packages works. Launching is disabled until the emulation engine is built and linked.",
                source: nil
            ))
        }
        if type.platform == .windows && !inspection.jitActive {
            findings.append(CompatibilityFinding(
                severity: .warning,
                title: "JIT is not active",
                detail: "Without debugger-attached JIT the engine cannot translate code at a usable speed. Enable JIT before launch.",
                source: nil
            ))
        }
        if type.product == .studio {
            findings.append(CompatibilityFinding(
                severity: .info,
                title: "Roblox Terms of Use apply",
                detail: "Running Studio is for creating and testing experiences. The Terms of Use still apply to the software and the service.",
                source: termsURL
            ))
        }

        let summary: String
        switch verdict {
        case .blocked:
            summary = "\(type.displayName) is blocked. Rocram can download and inspect it, but not run it."
        case .unsupported:
            summary = "\(type.displayName) cannot run on iOS."
        case .requiresInvestigation:
            summary = "\(type.displayName) is unverified. Launch is an experiment, not a supported feature."
        case .experimental:
            summary = "\(type.displayName) may run. Compatibility and performance are not guaranteed."
        case .supported:
            summary = "\(type.displayName) has a proven path on this device."
        }

        return CompatibilityReport(
            binaryType: type,
            verdict: verdict,
            summary: summary,
            findings: findings
        )
    }
}
