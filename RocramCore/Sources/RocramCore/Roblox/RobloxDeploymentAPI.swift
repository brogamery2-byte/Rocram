import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum RobloxAPIError: Error, LocalizedError, Equatable {
    case invalidURL(String)
    case httpStatus(Int, url: String)
    case invalidResponse(String)
    case decoding(String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL(let value): return "Invalid URL: \(value)"
        case .httpStatus(let code, let url): return "Server returned HTTP \(code) for \(url)"
        case .invalidResponse(let reason): return "Invalid response: \(reason)"
        case .decoding(let reason): return "Could not read the response: \(reason)"
        }
    }
}

public protocol HTTPTransport: Sendable {
    /// Returns the body and status code. Throws for transport failures.
    func get(_ url: URL) async throws -> (data: Data, statusCode: Int)
}

/// Real network transport. Uses URLSession on Apple platforms and on Linux.
public struct URLSessionTransport: HTTPTransport {
    public let session: URLSession
    public let timeout: TimeInterval

    public init(session: URLSession = .shared, timeout: TimeInterval = 30) {
        self.session = session
        self.timeout = timeout
    }

    public func get(_ url: URL) async throws -> (data: Data, statusCode: Int) {
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        request.setValue("Rocram/0.1 (iOS compatibility environment)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw RobloxAPIError.invalidResponse("not an HTTP response")
        }
        return (data, http.statusCode)
    }
}

public struct MockTransport: HTTPTransport {
    public typealias Handler = @Sendable (URL) throws -> (Data, Int)
    private let handler: Handler

    public init(handler: @escaping Handler) {
        self.handler = handler
    }

    public func get(_ url: URL) async throws -> (data: Data, statusCode: Int) {
        try handler(url)
    }
}

/// Client for the official Roblox distribution endpoints.
/// Only public, documented endpoints are used. No client is modified.
public struct RobloxDeploymentAPI: Sendable {
    public let transport: HTTPTransport
    public let clientsettingsBase: URL
    public let cdnBase: URL

    public init(
        transport: HTTPTransport = URLSessionTransport(),
        clientsettingsBase: URL = URL(string: "https://clientsettings.roblox.com")!,
        cdnBase: URL = URL(string: "https://setup.rbxcdn.com")!
    ) {
        self.transport = transport
        self.clientsettingsBase = clientsettingsBase
        self.cdnBase = cdnBase
    }

    // MARK: URLs

    public func currentVersionURL(for type: RobloxBinaryType) -> URL {
        clientsettingsBase.appendingPathComponent("v2/client-version/\(type.rawValue)")
    }

    public func windowsDeploymentHistoryURL() -> URL {
        cdnBase.appendingPathComponent("DeployHistory.txt")
    }

    public func macARM64ChannelVersionURL() -> URL {
        cdnBase.appendingPathComponent("channel/zmacarm64/mac/arm64/version")
    }

    /// Manifest URL if Roblox publishes one for this binary type.
    public func manifestURL(for type: RobloxBinaryType, deployment: String) -> URL? {
        guard type.packaging == .windowsManifest, isValidDeployment(deployment) else { return nil }
        return cdnBase.appendingPathComponent("\(deployment)-rbxPkgManifest.txt")
    }

    /// Package URL for a file listed in the manifest (Windows) or the
    /// well-known package name (Apple silicon Player).
    public func packageURL(for type: RobloxBinaryType, deployment: String, packageName: String) -> URL? {
        guard isValidDeployment(deployment) else { return nil }
        guard !packageName.isEmpty, !packageName.contains("/"), !packageName.contains("..") else { return nil }
        switch type.packaging {
        case .windowsManifest:
            return cdnBase.appendingPathComponent("\(deployment)-\(packageName)")
        case .macARM64Channel:
            return cdnBase.appendingPathComponent("channel/zmacarm64/mac/arm64/\(deployment)-\(packageName)")
        case .unavailable:
            return nil
        }
    }

    public func isValidDeployment(_ deployment: String) -> Bool {
        let pattern = "^version-[0-9a-f]{8,32}$"
        return deployment.range(of: pattern, options: .regularExpression) != nil
    }

    // MARK: Calls

    public func currentVersion(for type: RobloxBinaryType) async throws -> ClientVersion {
        let (data, status) = try await transport.get(currentVersionURL(for: type))
        guard (200..<300).contains(status) else {
            throw RobloxAPIError.httpStatus(status, url: currentVersionURL(for: type).absoluteString)
        }
        do {
            return try JSONDecoder().decode(ClientVersion.self, from: data)
        } catch {
            throw RobloxAPIError.decoding(error.localizedDescription)
        }
    }

    /// The Apple silicon channel returns a plain text deployment identifier.
    public func macARM64ChannelVersion() async throws -> String {
        let url = macARM64ChannelVersionURL()
        let (data, status) = try await transport.get(url)
        guard (200..<300).contains(status) else {
            throw RobloxAPIError.httpStatus(status, url: url.absoluteString)
        }
        guard let text = String(data: data, encoding: .utf8) else {
            throw RobloxAPIError.decoding("channel version is not UTF-8")
        }
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isValidDeployment(value) else {
            throw RobloxParseError.invalidDeployment(value)
        }
        return value
    }

    public func windowsDeploymentHistory() async throws -> [DeploymentHistoryEntry] {
        let url = windowsDeploymentHistoryURL()
        let (data, status) = try await transport.get(url)
        guard (200..<300).contains(status) else {
            throw RobloxAPIError.httpStatus(status, url: url.absoluteString)
        }
        guard let text = String(data: data, encoding: .utf8) else {
            throw RobloxAPIError.decoding("deployment history is not UTF-8")
        }
        return DeploymentHistoryParser.parse(text, platform: .windows)
    }

    public func manifest(for type: RobloxBinaryType, deployment: String) async throws -> PackageManifest {
        guard let url = manifestURL(for: type, deployment: deployment) else {
            throw RobloxAPIError.invalidURL("no manifest is published for \(type.rawValue)")
        }
        let (data, status) = try await transport.get(url)
        guard (200..<300).contains(status) else {
            throw RobloxAPIError.httpStatus(status, url: url.absoluteString)
        }
        guard let text = String(data: data, encoding: .utf8) else {
            throw RobloxAPIError.decoding("manifest is not UTF-8")
        }
        return try PackageManifestParser.parse(text)
    }
}
