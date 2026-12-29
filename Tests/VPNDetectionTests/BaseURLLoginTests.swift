import Foundation
import Testing

@testable import VPNDetection

/// A password holding a raw `/`, `?` or `#` ends the host early: `https://alice:123/456@host` names the host
/// `alice` and port 123, where the API key would go.
@Suite("A password past the host")
struct BaseURLLoginTests {
    // Past the corpus: a path's own `@`, a password ending in `/`, one holding a line separator or a mark
    // that joins the `/` before it, and a URL with no `//`, so no host.
    @Test(
        "every call refuses it as a bad request and sends nothing",
        arguments: Corpus.shared.baseUrlLogin.refused + [
            "https://proxy.example.test/v1/@edge", "https://alice:123/x/@gateway",
            "https://alice:123/\u{2028}456@api.vpndetection.io", "https://alice:123/\u{301}@api.vpndetection.io",
            "alice:123@api.vpndetection.io",
        ],
    )
    func everyCallRefusesIt(_ text: String) async throws {
        let stub = StubTransport.answering("9.9.9.9")
        let client = VPNDetectionClient(options: .init(
            apiKey: "key", baseURL: try #require(URL(string: text)), transport: stub,
        ))
        let calls: [(String, () async throws -> Void)] = [
            ("lookup", { _ = try await client.lookup("9.9.9.9") }),
            ("myIP", { _ = try await client.myIP() }),
            ("myEntitlement", { _ = try await client.myEntitlement() }),
            ("batch", {
                for case (_, .failure(let error)) in try await client.lookupBatch(["9.9.9.9", "1.1.1.1"]) {
                    throw error
                }
            }),
            ("list", { _ = try await client.database.list() }),
            ("download", { _ = try await client.database.downloadBytes("vpn_ip_v1", format: .mmdb) }),
            ("metadata", { _ = try await client.oauth.metadata() }),
            ("revoke", { try await client.oauth.revoke("t", clientID: "c") }),
            // No request, but the link it makes is one a browser would open.
            ("authorizationURL", {
                _ = try client.oauth.authorizationURL(
                    clientID: "c", redirectURI: "http://127.0.0.1/cb", codeChallenge: "x",
                )
            }),
        ]

        for (name, call) in calls {
            let failure = await #expect(throws: VPNDetectionError.self, "\(name)") { try await call() }

            #expect(failure?.kind == .badRequest, "\(name)")
            #expect(failure?.status == nil, "\(name)")
            let message = failure?.message ?? ""
            #expect(message.contains("%40"), "\(name): \(message)")
            for part in ["alice", "123", "456", "vpndetection", "proxy", "edge", "gateway", "https:"] {
                #expect(!message.contains(part), "\(name): \(message)")
            }
        }
        await #expect(stub.callCount == 0)
    }

    // Where it went: the first host named, with the API key.
    @Test("the host such a password names is never dialed")
    func theFirstHostIsNotDialed() async throws {
        let origin = try await TestOrigin.start { _ in .json(#"{"ip":"9.9.9.9"}"#) }
        defer { Task { try? await origin.stop() } }
        let base = try #require(URL(string: "http://127.0.0.1:\(origin.port)/456@api.example.com"))
        let client = VPNDetectionClient(options: .init(apiKey: "key", baseURL: base, retries: 0))

        let failure = await #expect(throws: VPNDetectionError.self) { try await client.lookup("9.9.9.9") }

        #expect(failure?.kind == .badRequest)
        #expect(origin.receivedPaths.isEmpty)
    }

    @Test(
        "a login before the host, and an @ written as %40, are taken",
        arguments: Corpus.shared.baseUrlLogin.accepted + [
            "https://alice:pw@proxy.example.test/v1", "https://alice:p%2Fw%40@proxy.example.test",
            "https://[::1]:8443/v1",
        ],
    )
    func anyOtherAtIsTaken(_ text: String) async throws {
        let stub = StubTransport.answering("9.9.9.9")
        let client = VPNDetectionClient(options: .init(
            baseURL: try #require(URL(string: text)), transport: stub,
        ))

        #expect(try await client.lookup("9.9.9.9").ip == "9.9.9.9")
        await #expect(stub.callCount == 1)
    }
}
