import Foundation

// MARK: - Binary types

public enum RobloxPlatform: String, Codable, Sendable {
    case windows
    case macOS

    public var displayName: String {
        switch self {
        case .windows: return "Windows"
        case .macOS: return "macOS"
        }
    }
}

public enum RobloxProduct: String, Codable, Sendable {
    case player
    case studio

    public var displayName: String {
        switch self {
        case .player: return "Roblox Player"
        case .studio: return "Roblox Studio"
        }
    }
}

/// How packages for a binary type can be obtained from official Roblox servers.
public enum RobloxPackaging: String, Codable, Sendable {
    /// Deployment manifest at `<cdn>/<deployment>-rbxPkgManifest.txt`, packages at `<cdn>/<deployment>-<name>`.
    case windowsManifest
    /// Apple silicon channel: version at `<cdn>/channel/zmacarm64/mac/arm64/version`,
    /// package at `<cdn>/channel/zmacarm64/mac/arm64/<version>-RobloxPlayer.zip`. No manifest is public.
    case macARM64Channel
    /// No verified official download path.
    case unavailable
}

public enum RobloxBinaryType: String, Codable, CaseIterable, Sendable {
    case windowsPlayer = "WindowsPlayer"
    case macPlayer = "MacPlayer"
    case windowsStudio64 = "WindowsStudio64"
    case macStudio = "MacStudio"

    public var product: RobloxProduct {
        switch self {
        case .windowsPlayer, .macPlayer: return .player
        case .windowsStudio64, .macStudio: return .studio
        }
    }

    public var platform: RobloxPlatform {
        switch self {
        case .windowsPlayer, .windowsStudio64: return .windows
        case .macPlayer, .macStudio: return .macOS
        }
    }

    public var architecture: String {
        switch self {
        case .windowsPlayer, .windowsStudio64: return "x86-64"
        case .macPlayer, .macStudio: return "ARM64"
        }
    }

    public var packaging: RobloxPackaging {
        switch self {
        case .windowsPlayer, .windowsStudio64: return .windowsManifest
        case .macPlayer: return .macARM64Channel
        case .macStudio: return .unavailable
        }
    }

    public var displayName: String {
        switch self {
        case .windowsPlayer: return "Roblox Player"
        case .windowsStudio64: return "Roblox Studio"
        case .macPlayer: return "Roblox Player (Apple silicon)"
        case .macStudio: return "Roblox Studio (macOS)"
        }
    }

    public var platformLabel: String {
        switch self {
        case .windowsPlayer, .windowsStudio64: return "Windows · x86-64"
        case .macPlayer: return "macOS · ARM64"
        case .macStudio: return "macOS · ARM64"
        }
    }

    /// Short statement about whether this build can run on iPhone.
    public var runNote: String {
        switch self {
        case .windowsPlayer:
            return "Not supported on Rocram. Roblox anti-cheat and Roblox's rules on third-party emulators block the Windows Player."
        case .windowsStudio64:
            return "Not verified. x86-64 Windows build with Direct3D 11; needs the engine and at least 3 GB of RAM."
        case .macPlayer:
            return "Cannot run on iOS. This is a native macOS app and needs macOS frameworks."
        case .macStudio:
            return "Cannot run on iOS. Roblox Studio for macOS is a native macOS app, and no public ARM64 package endpoint was verified."
        }
    }
}

// MARK: - API payloads

public struct ClientVersion: Codable, Equatable, Sendable {
    public let version: String
    public let clientVersionUpload: String
    public let bootstrapperVersion: String

    public init(version: String, clientVersionUpload: String, bootstrapperVersion: String = "") {
        self.version = version
        self.clientVersionUpload = clientVersionUpload
        self.bootstrapperVersion = bootstrapperVersion
    }
}

public struct ManifestPackage: Codable, Equatable, Sendable {
    public let name: String
    public let md5: String
    /// Size on the CDN (the file's Content-Length).
    public let archiveSize: Int64
    /// Size after extraction.
    public let expandedSize: Int64

    public init(name: String, md5: String, archiveSize: Int64, expandedSize: Int64) {
        self.name = name
        self.md5 = md5
        self.archiveSize = archiveSize
        self.expandedSize = expandedSize
    }
}

public struct PackageManifest: Codable, Equatable, Sendable {
    public let formatLine: String
    public let packages: [ManifestPackage]

    public init(formatLine: String, packages: [ManifestPackage]) {
        self.formatLine = formatLine
        self.packages = packages
    }

    public var totalArchiveSize: Int64 {
        packages.reduce(0) { $0 + $1.archiveSize }
    }

    public var totalExpandedSize: Int64 {
        packages.reduce(0) { $0 + $1.expandedSize }
    }

    public func package(named name: String) -> ManifestPackage? {
        packages.first { $0.name == name }
    }
}

public struct DeploymentHistoryEntry: Codable, Equatable, Sendable {
    /// For example "version-c1f9d027352b4852". Nil for hidden or unparsed entries.
    public let deployment: String?
    public let binaryLabel: String
    public let product: RobloxProduct?
    public let platform: RobloxPlatform
    /// Dotted build number when the line includes "file version".
    public let fileVersion: String?
    public let dateText: String?
    public let isHidden: Bool
    public let rawLine: String

    public init(
        deployment: String?,
        binaryLabel: String,
        product: RobloxProduct?,
        platform: RobloxPlatform,
        fileVersion: String?,
        dateText: String?,
        isHidden: Bool,
        rawLine: String
    ) {
        self.deployment = deployment
        self.binaryLabel = binaryLabel
        self.product = product
        self.platform = platform
        self.fileVersion = fileVersion
        self.dateText = dateText
        self.isHidden = isHidden
        self.rawLine = rawLine
    }
}

public enum RobloxParseError: Error, LocalizedError, Equatable {
    case malformedManifest(lineNumber: Int, line: String)
    case emptyManifest
    case invalidDeployment(String)

    public var errorDescription: String? {
        switch self {
        case .malformedManifest(let number, let line):
            return "Manifest line \(number) is not valid: \(line.prefix(60))"
        case .emptyManifest:
            return "The manifest is empty."
        case .invalidDeployment(let value):
            return "Invalid deployment identifier: \(value)"
        }
    }
}

// MARK: - Parsers

public enum PackageManifestParser {
    /// Parses `rbxPkgManifest.txt`: a format line ("v0") followed by groups of
    /// four lines: name, MD5, archive size, expanded size.
    public static func parse(_ text: String) throws -> PackageManifest {
        let lines = text
            .split(whereSeparator: { $0 == "\n" || $0 == "\r\n" || $0 == "\r" })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard let formatLine = lines.first else { throw RobloxParseError.emptyManifest }
        guard formatLine.lowercased().hasPrefix("v") else {
            throw RobloxParseError.malformedManifest(lineNumber: 1, line: formatLine)
        }
        var packages: [ManifestPackage] = []
        var index = 1
        while index < lines.count {
            guard index + 3 < lines.count else {
                throw RobloxParseError.malformedManifest(lineNumber: index + 1, line: lines[index])
            }
            let name = lines[index]
            let md5 = lines[index + 1].lowercased()
            let archiveSize = Int64(lines[index + 2])
            let expandedSize = Int64(lines[index + 3])
            guard
                !name.isEmpty,
                md5.count == 32,
                md5.allSatisfy({ $0.isHexDigit }),
                let archiveSize, let expandedSize,
                archiveSize >= 0, expandedSize >= 0
            else {
                throw RobloxParseError.malformedManifest(lineNumber: index + 1, line: name)
            }
            packages.append(
                ManifestPackage(name: name, md5: md5, archiveSize: archiveSize, expandedSize: expandedSize)
            )
            index += 4
        }
        return PackageManifest(formatLine: formatLine, packages: packages)
    }
}

public enum DeploymentHistoryParser {
    /// Parses the plain-text deployment log. The parser is tolerant: lines
    /// that do not match produce an entry with nil fields and keep `rawLine`.
    public static func parse(_ text: String, platform: RobloxPlatform) -> [DeploymentHistoryEntry] {
        var entries: [DeploymentHistoryEntry] = []
        let rawLines = text.split(whereSeparator: { $0 == "\n" || $0 == "\r\n" || $0 == "\r" })
        for rawSub in rawLines {
            let raw = rawSub.trimmingCharacters(in: .whitespaces)
            guard !raw.isEmpty else { continue }
            entries.append(parseLine(raw, platform: platform))
        }
        return entries
    }

    static func parseLine(_ raw: String, platform: RobloxPlatform) -> DeploymentHistoryEntry {
        var binaryLabel = ""
        var deployment: String?
        var isHidden = false
        var fileVersion: String?
        var dateText: String?

        var leftPart = raw
        var rightPart = ""
        if let atRange = raw.range(of: " at ") {
            leftPart = String(raw[..<atRange.lowerBound])
            rightPart = String(raw[atRange.upperBound...])
        } else if platform == .macOS, let glued = Self.splitGluedMacLine(raw) {
            // Mac lines glue a 32-character hash to the date:
            // "New Client f3fe049c277a40d79aa90fb2286f0145at 3/10/2011 ...".
            leftPart = glued.left
            rightPart = glued.right
        }

        var trimmedLeft = leftPart
        if trimmedLeft.hasPrefix("New ") {
            trimmedLeft.removeFirst(4)
        }

        // Window lines look like "New Client version-xxxx at ...".
        if let versionRange = trimmedLeft.range(of: "version-") {
            let token = trimmedLeft[versionRange.lowerBound...].prefix { $0 != " " && $0 != "," }
            if token == "version-hidden" {
                isHidden = true
            } else {
                deployment = String(token)
            }
            trimmedLeft = String(trimmedLeft[..<versionRange.lowerBound])
        } else if platform == .macOS {
            let tokens = trimmedLeft.split(separator: " ")
            if let last = tokens.last, last.count >= 32, last.allSatisfy({ $0.isHexDigit }) {
                trimmedLeft = tokens.dropLast().joined(separator: " ")
            }
        }

        binaryLabel = trimmedLeft.trimmingCharacters(in: .whitespaces)

        if let range = rightPart.range(of: "file version:") {
            let after = rightPart[range.upperBound...]
            let numberText: String
            if let end = after.range(of: "git hash:") {
                numberText = String(after[..<end.lowerBound])
            } else if let end = after.range(of: "...") {
                numberText = String(after[..<end.lowerBound])
            } else {
                numberText = String(after)
            }
            let parts = numberText
                .split(whereSeparator: { $0 == "," || $0 == " " })
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            if !parts.isEmpty {
                fileVersion = parts.joined(separator: ".")
            }
            dateText = String(rightPart[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
        } else if let done = rightPart.range(of: "...") {
            dateText = String(rightPart[..<done.lowerBound]).trimmingCharacters(in: .whitespaces)
        } else {
            dateText = rightPart.trimmingCharacters(in: .whitespaces)
        }
        if let date = dateText {
            dateText = date.trimmingCharacters(in: CharacterSet(charactersIn: ", "))
        }

        let product = product(forLabel: binaryLabel)
        return DeploymentHistoryEntry(
            deployment: deployment,
            binaryLabel: binaryLabel,
            product: product,
            platform: platform,
            fileVersion: fileVersion,
            dateText: dateText,
            isHidden: isHidden,
            rawLine: raw
        )
    }

    /// Splits a macOS history line where a 32-character hex hash is glued to "at".
    static func splitGluedMacLine(_ raw: String) -> (left: String, right: String)? {
        guard let regex = try? NSRegularExpression(pattern: "[0-9a-fA-F]{32}at ") else { return nil }
        let ns = raw as NSString
        guard let match = regex.firstMatch(in: raw, range: NSRange(location: 0, length: ns.length)) else {
            return nil
        }
        let left = ns.substring(to: match.range.location)
        let rightStart = match.range.location + match.range.length
        let right = ns.substring(from: rightStart)
        return (left, right)
    }

    public static func product(forLabel label: String) -> RobloxProduct? {
        switch label.lowercased() {
        case "client", "windowsplayer", "macplayer", "player":
            return .player
        case "studio", "studio64", "windowsstudio64", "macstudio":
            return .studio
        default:
            return nil
        }
    }

    /// Entries that can be browsed for Windows: explicit deployment ID, known
    /// product, not hidden. Newest first, one entry per deployment.
    public static func browseableWindowsDeployments(from entries: [DeploymentHistoryEntry]) -> [DeploymentHistoryEntry] {
        var seen = Set<String>()
        var result: [DeploymentHistoryEntry] = []
        for entry in entries.reversed() where entry.platform == .windows {
            guard
                let deployment = entry.deployment,
                entry.product != nil,
                !entry.isHidden
            else { continue }
            if seen.insert(deployment).inserted {
                result.append(entry)
            }
        }
        return result
    }
}
