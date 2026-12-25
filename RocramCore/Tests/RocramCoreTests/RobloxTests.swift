import XCTest
@testable import RocramCore

final class RobloxTests: XCTestCase {
    // MARK: Manifest

    func testManifestParsesRealSample() throws {
        let text = "v0\r\nRobloxApp.zip\r\n473a202ba47342b333c43716382ad3d1\r\n144372333\r\n182187563\r\ncontent-configs.zip\r\na3677d0158f604d42b190038dadd000f\r\n307060\r\n1807100\r\n"
        let manifest = try PackageManifestParser.parse(text)
        XCTAssertEqual(manifest.formatLine, "v0")
        XCTAssertEqual(manifest.packages.count, 2)
        let app = try XCTUnwrap(manifest.package(named: "RobloxApp.zip"))
        XCTAssertEqual(app.md5, "473a202ba47342b333c43716382ad3d1")
        XCTAssertEqual(app.archiveSize, 144_372_333)
        XCTAssertEqual(app.expandedSize, 182_187_563)
        XCTAssertEqual(manifest.totalArchiveSize, 144_372_333 + 307_060)
        XCTAssertEqual(manifest.totalExpandedSize, 182_187_563 + 1_807_100)
    }

    func testManifestRejectsBadLines() {
        XCTAssertThrowsError(try PackageManifestParser.parse("v0\nonly-name.zip\n"))
        XCTAssertThrowsError(try PackageManifestParser.parse("v0\nbad.zip\nnothex\n10\n20\n")) { error in
            XCTAssertEqual(error as? RobloxParseError, .malformedManifest(lineNumber: 2, line: "bad.zip"))
        }
        XCTAssertThrowsError(try PackageManifestParser.parse(""))
        XCTAssertThrowsError(try PackageManifestParser.parse("garbage\n"))
    }

    // MARK: Deployment history

    private let historySample = """
    New RccService version-336605f55f6847b4 at 11/10/2009 3:35:29 PM... Done!
    New Client version-133721681a5245bb at 11/10/2009 11:39:38 PM... Done!
    New Studio64 version-f4c79f07a7ec40d0 at 12/17/2026 5:12:33 PM, file version: 0, 751, 0, 7511598, git hash: 0.751.0.7511598 ...
    New Client version-abc12345 at 1/2/2010 3:00:00 PM... Done!
    New WindowsPlayer version-hidden at 12/18/2026 4:16:48 PM, file version: 0, 751, 0, 7511602, git hash: 0.751.0.7511602 ...
    not a history line
    """

    func testDeploymentHistoryParsing() {
        let entries = DeploymentHistoryParser.parse(historySample, platform: .windows)
        XCTAssertEqual(entries.count, 6)

        XCTAssertEqual(entries[0].binaryLabel, "RccService")
        XCTAssertNil(entries[0].product)
        XCTAssertEqual(entries[0].deployment, "version-336605f55f6847b4")

        XCTAssertEqual(entries[1].binaryLabel, "Client")
        XCTAssertEqual(entries[1].product, .player)
        XCTAssertEqual(entries[1].deployment, "version-133721681a5245bb")
        XCTAssertEqual(entries[1].dateText, "11/10/2009 11:39:38 PM")

        XCTAssertEqual(entries[2].product, .studio)
        XCTAssertEqual(entries[2].fileVersion, "0.751.0.7511598")
        XCTAssertEqual(entries[2].dateText, "12/17/2026 5:12:33 PM")

        XCTAssertTrue(entries[4].isHidden)
        XCTAssertNil(entries[4].deployment)
        XCTAssertEqual(entries[4].product, .player)
        XCTAssertEqual(entries[4].fileVersion, "0.751.0.7511602")

        XCTAssertEqual(entries[5].rawLine, "not a history line")
        XCTAssertNil(entries[5].deployment)
        XCTAssertNil(entries[5].product)
    }

    func testBrowseableDeploymentsAreNewestFirstAndFiltered() {
        let entries = DeploymentHistoryParser.parse(historySample, platform: .windows)
        let browseable = DeploymentHistoryParser.browseableWindowsDeployments(from: entries)
        XCTAssertEqual(browseable.map { $0.deployment }, [
            "version-abc12345",
            "version-f4c79f07a7ec40d0",
            "version-133721681a5245bb"
        ])
    }

    func testMacHistoryLineIsTolerated() {
        let line = "New Client f3fe049c277a40d79aa90fb2286f0145at 3/10/2011 1:53:57 PM, file verion: 0, 35, 0, 133...Done!"
        let entries = DeploymentHistoryParser.parse(line, platform: .macOS)
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].platform, .macOS)
        XCTAssertEqual(entries[0].product, .player)
        XCTAssertNil(entries[0].deployment)
    }

    // MARK: API client

    private func makeAPI() -> RobloxDeploymentAPI {
        let transport = MockTransport { url in
            switch url.path {
            case "/v2/client-version/WindowsPlayer":
                let json = #"{"version":"0.751.0.7511602","clientVersionUpload":"version-c1f9d027352b4852","bootstrapperVersion":""}"#
                return (Data(json.utf8), 200)
            case "/v2/client-version/WindowsStudio64":
                let json = #"{"version":"0.750.0.7502041","clientVersionUpload":"version-1c723b482cbb4ba4","bootstrapperVersion":""}"#
                return (Data(json.utf8), 200)
            case "/v2/client-version/MacStudio":
                return (Data("nope".utf8), 200)
            case "/v2/client-version/MacPlayer":
                return (Data("denied".utf8), 403)
            case "/DeployHistory.txt":
                return (Data("New Client version-133721681a5245bb at 11/10/2009 11:39:38 PM... Done!\n".utf8), 200)
            case "/version-c1f9d027352b4852-rbxPkgManifest.txt":
                let text = "v0\nRobloxApp.zip\n473a202ba47342b333c43716382ad3d1\n144372333\n182187563\n"
                return (Data(text.utf8), 200)
            case "/channel/zmacarm64/mac/arm64/version":
                return (Data("version-efb298eacfc24291\r\n".utf8), 200)
            default:
                return (Data(), 404)
            }
        }
        return RobloxDeploymentAPI(transport: transport)
    }

    func testCurrentVersion() async throws {
        let api = makeAPI()
        let version = try await api.currentVersion(for: .windowsPlayer)
        XCTAssertEqual(version.version, "0.751.0.7511602")
        XCTAssertEqual(version.clientVersionUpload, "version-c1f9d027352b4852")
    }

    func testHTTPErrorIsReported() async {
        let api = makeAPI()
        do {
            _ = try await api.currentVersion(for: .macPlayer)
            XCTFail("Expected an error")
        } catch let error as RobloxAPIError {
            XCTAssertEqual(error, .httpStatus(403, url: "https://clientsettings.roblox.com/v2/client-version/MacPlayer"))
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testDecodingErrorIsReported() async {
        let api = makeAPI()
        do {
            _ = try await api.currentVersion(for: .macStudio)
            XCTFail("Expected an error")
        } catch let error as RobloxAPIError {
            guard case .decoding = error else { return XCTFail("Wrong error: \(error)") }
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testHistoryAndManifestThroughAPI() async throws {
        let api = makeAPI()
        let history = try await api.windowsDeploymentHistory()
        XCTAssertEqual(history.first?.deployment, "version-133721681a5245bb")

        let manifest = try await api.manifest(for: .windowsPlayer, deployment: "version-c1f9d027352b4852")
        XCTAssertEqual(manifest.packages.first?.name, "RobloxApp.zip")
    }

    func testMacARM64ChannelVersion() async throws {
        let api = makeAPI()
        let value = try await api.macARM64ChannelVersion()
        XCTAssertEqual(value, "version-efb298eacfc24291")
    }

    func testURLConstruction() {
        let api = makeAPI()
        XCTAssertEqual(
            api.currentVersionURL(for: .windowsStudio64).absoluteString,
            "https://clientsettings.roblox.com/v2/client-version/WindowsStudio64"
        )
        XCTAssertEqual(
            api.windowsDeploymentHistoryURL().absoluteString,
            "https://setup.rbxcdn.com/DeployHistory.txt"
        )
        XCTAssertEqual(
            api.manifestURL(for: .windowsPlayer, deployment: "version-c1f9d027352b4852")?.absoluteString,
            "https://setup.rbxcdn.com/version-c1f9d027352b4852-rbxPkgManifest.txt"
        )
        XCTAssertNil(api.manifestURL(for: .macPlayer, deployment: "version-c1f9d027352b4852"))
        XCTAssertNil(api.manifestURL(for: .windowsPlayer, deployment: "latest"))
        XCTAssertEqual(
            api.packageURL(for: .windowsStudio64, deployment: "version-f4c79f07a7ec40d0", packageName: "RobloxStudio.zip")?.absoluteString,
            "https://setup.rbxcdn.com/version-f4c79f07a7ec40d0-RobloxStudio.zip"
        )
        XCTAssertEqual(
            api.packageURL(for: .macPlayer, deployment: "version-efb298eacfc24291", packageName: "RobloxPlayer.zip")?.absoluteString,
            "https://setup.rbxcdn.com/channel/zmacarm64/mac/arm64/version-efb298eacfc24291-RobloxPlayer.zip"
        )
        XCTAssertNil(api.packageURL(for: .macStudio, deployment: "version-efb298eacfc24291", packageName: "RobloxStudio.zip"))
        XCTAssertNil(api.packageURL(for: .windowsPlayer, deployment: "version-c1f9d027352b4852", packageName: "../evil"))
        XCTAssertNil(api.packageURL(for: .windowsPlayer, deployment: "version-c1f9d027352b4852", packageName: "a/b"))
    }

    func testDeploymentValidation() {
        let api = makeAPI()
        XCTAssertTrue(api.isValidDeployment("version-c1f9d027352b4852"))
        XCTAssertTrue(api.isValidDeployment("version-abcdef12"))
        XCTAssertFalse(api.isValidDeployment("version-"))
        XCTAssertFalse(api.isValidDeployment("version-XYZ"))
        XCTAssertFalse(api.isValidDeployment("version-hidden"))
        XCTAssertFalse(api.isValidDeployment("../version-c1f9d027352b4852"))
    }

    func testBinaryTypeFacts() {
        XCTAssertEqual(RobloxBinaryType.windowsPlayer.packaging, .windowsManifest)
        XCTAssertEqual(RobloxBinaryType.windowsStudio64.product, .studio)
        XCTAssertEqual(RobloxBinaryType.macPlayer.architecture, "ARM64")
        XCTAssertEqual(RobloxBinaryType.macStudio.packaging, .unavailable)
        XCTAssertEqual(RobloxBinaryType.macPlayer.platform, .macOS)
    }
}
