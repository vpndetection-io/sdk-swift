import Foundation
import HTTPTypes
import OpenAPIRuntime
import Testing

@testable import VPNDetection

/// Every request names the SDK in its `User-Agent` header, so its traffic and
/// the versions still in use can be counted: the API's, OAuth's and object
/// storage's transfer alike. Not the visitor's agent a lookup sends as
/// `user_agent`, which `UserAgentTests` covers.
@Suite("SDK User-Agent")
struct SDKUserAgentTests {
    static let expected = "vpndetection-swift/\(sdkVersion)"

    @Test("every request names the SDK and its version, at the wire")
    func everyRequestNamesTheSDK() async throws {
        let storage = try await TestOrigin.start { _ in .file(Array("bytes".utf8)) }
        let location = "http://127.0.0.1:\(storage.port)/vpn_ip_v1.csv.gz?signature=abc"
        let api = try await TestOrigin.start { path in
            switch path {
            case let path where path.hasPrefix("/api/v1/database/download"): .redirect(to: location)
            case "/api/v1/database/list": .listing
            case "/.well-known/oauth-authorization-server": .json(OauthTests.everyRequiredMember.body)
            case "/batch": .json(#"{"results":{"1.1.1.1":{"ip":"1.1.1.1","is_vpn":false}},"errors":{}}"#)
            default: .json(#"{"ip":"1.1.1.1","is_vpn":false}"#)
            }
        }
        defer {
            Task { try? await storage.stop() }
            Task { try? await api.stop() }
        }
        let client = VPNDetectionClient(
            options: .init(apiKey: "key", baseURL: URL(string: "http://127.0.0.1:\(api.port)")!, retries: 0),
        )

        _ = try await client.lookup("1.1.1.1")
        _ = try await client.lookupBatch(["1.1.1.1", "8.8.8.8"])
        _ = try await client.database.list()
        _ = try await client.oauth.metadata()
        _ = try await client.database.downloadBytes("vpn_ip_v1", format: .csvgz)

        #expect(api.receivedPaths.count == 5, "\(api.receivedPaths)")
        #expect(api.receivedUserAgents == Array(repeating: Self.expected, count: 5), "\(api.receivedUserAgents)")
        #expect(storage.receivedUserAgents == [Self.expected], "object storage's transfer")
    }

    @Test("a transport passed in sees the header already set, so a wrapper can put its name first")
    func aPassedTransportSeesTheHeader() async throws {
        let recorder = HeaderRecorder()
        let client = VPNDetectionClient(options: .init(apiKey: "key", retries: 0, transport: recorder))

        _ = try? await client.lookup("1.1.1.1")
        _ = try? await client.lookupBatch(["1.1.1.1", "8.8.8.8"])
        _ = try? await client.oauth.metadata()

        let seen = await recorder.userAgents
        #expect(seen.count == 3)
        #expect(seen.allSatisfy { $0 == Self.expected }, "\(seen)")
    }

    // The version is written into the source, since a Swift package carries no
    // version of its own: the README's pin is what the release gate holds to the
    // tag, so the two must agree.
    @Test("the version it sends is the one the README installs")
    func theVersionIsTheReadmePin() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let readme = try String(contentsOf: root.appendingPathComponent("README.md"), encoding: .utf8)
        #expect(readme.contains("from: \"\(sdkVersion)\""), "README.md pins another version than \(sdkVersion)")
    }
}

/// Records each request's `User-Agent`, and answers nothing a call could read.
final class HeaderRecorder: ClientTransport {
    private let log = Log()

    var userAgents: [String?] {
        get async { await log.userAgents }
    }

    func send(
        _ request: HTTPRequest, body: HTTPBody?, baseURL: URL, operationID: String,
    ) async throws -> (HTTPResponse, HTTPBody?) {
        await log.record(request.headerFields[.userAgent])
        return (HTTPResponse(status: .notFound), nil)
    }

    private actor Log {
        var userAgents: [String?] = []

        func record(_ userAgent: String?) {
            userAgents.append(userAgent)
        }
    }
}
