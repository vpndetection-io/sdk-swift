import Foundation
import HTTPTypes
import OpenAPIRuntime
import Testing

@testable import VPNDetection

/// A download link that can't be fetched ends as the library's own error, which
/// holds no part of the signed link.
@Suite("A download link that can't be fetched")
struct DownloadLinkTests {
    private static let signature = "X-Amz-Signature=5ec7e75ec7e7"

    private static func client(_ api: TestOrigin) -> VPNDetectionClient {
        VPNDetectionClient(options: .init(
            // A closed port is tried again until the deadline, so a short one.
            apiKey: "key", baseURL: URL(string: "http://127.0.0.1:\(api.port)")!, retries: 0, timeout: .seconds(5),
        ))
    }

    // Everything an error prints, checked for the link's parts.
    private static func expectNoLink(_ error: any Error, _ label: String) {
        var text = "\(error)\n\(String(reflecting: error))\n\(error.localizedDescription)\n"
        dump(error, to: &text)
        #expect(error is VPNDetectionError, "\(label): \(text)")
        #expect(!text.contains("5ec7e7") && !text.contains("X-Amz"), "\(label): \(text)")
    }

    // Both transfers, each to end as this library's own error.
    private static func expectOwnError(_ client: VPNDetectionClient, _ link: String) async {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let calls: [() async throws -> Void] = [
            { _ = try await client.database.downloadBytes("vpn_ip_v1", format: .mmdb) },
            { _ = try await client.database.download("vpn_ip_v1", format: .mmdb, to: file) },
        ]
        for call in calls {
            do {
                try await call()
                Issue.record("\(link): the transfer went through")
            } catch {
                expectNoLink(error, link)
            }
        }
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test(
        "a link the transport can't use",
        arguments: [
            "/databases/vpn_ip_v1.mmdb", "databases/vpn_ip_v1.mmdb", "//127.0.0.1:1/vpn_ip_v1.mmdb",
            "http://127.0.0.1:1/vpn_ip_v1.mmdb", "http://user:pw@127.0.0.1:1/vpn_ip_v1.mmdb",
            "http://no-such-host.invalid/vpn_ip_v1.mmdb", "http:///vpn_ip_v1.mmdb",
            "http://[not-an-address]/vpn_ip_v1.mmdb", "http://exa mple.com/vpn_ip_v1.mmdb",
            "ftp://127.0.0.1/vpn_ip_v1.mmdb", "file:///etc/vpn_ip_v1.mmdb", "http://127.0.0.1:x/vpn_ip_v1.mmdb",
            "http://%5B/vpn_ip_v1.mmdb", "https://%5D/vpn_ip_v1.mmdb", "http://%5B%5D/vpn_ip_v1.mmdb",
        ],
    )
    func anUnusableLinkIsOurError(_ target: String) async throws {
        let link = "\(target)?\(Self.signature)"
        let api = try await TestOrigin.start { _ in .redirect(to: link) }
        defer { Task { try? await api.stop() } }

        await Self.expectOwnError(Self.client(api), link)
    }

    // A `Location` relative to the API's own address names no server to fetch the file from.
    @Test(
        "downloadURL hands back no link that is not a whole http or https URL",
        arguments: [
            "/dl/x", "//storage.example.com/x", "x", "http:x", "https:/x", "http:///x", "https://",
            "ftp://storage.example.com/x", "file:///etc/x",
        ],
    )
    func aLinkThatIsNotWholeIsRefused(_ target: String) async throws {
        let link = "\(target)?\(Self.signature)"
        let api = try await TestOrigin.start { _ in .redirect(to: link) }
        defer { Task { try? await api.stop() } }
        let client = VPNDetectionClient(options: .init(
            apiKey: "key", baseURL: URL(string: "http://127.0.0.1:\(api.port)")!, retries: 1,
        ))

        let failure = await #expect(throws: VPNDetectionError.self) {
            try await client.database.downloadURL(id: "vpn_ip_v1", format: .mmdb)
        }

        #expect(failure?.kind == .serverError && failure?.status == 302)
        #expect(failure?.message == "the download redirect carried no usable Location header")
        var text = "\(String(describing: failure))\n"
        dump(failure, to: &text)
        #expect(!text.contains("5ec7e7"), "\(text)")
        #expect(api.receivedPaths.count == 2, "retried as an empty Location is")
    }

    @Test(
        "a whole link of either scheme is handed back as served",
        arguments: ["https://storage.example.com/x", "HTTP://127.0.0.1:65535/x", "http://[::1]:9000/x"],
    )
    func aWholeLinkIsHandedBack(_ link: String) async throws {
        let api = try await TestOrigin.start { _ in .redirect(to: link) }
        defer { Task { try? await api.stop() } }

        let url = try await Self.client(api).database.downloadURL(id: "vpn_ip_v1", format: .mmdb)

        #expect(url.absoluteString == link)
    }

    @Test("a transfer dropped part way through")
    func aDroppedTransferIsOurError() async throws {
        let storage = try await TestOrigin.start { _ in .truncated(promising: 4096, writing: 16) }
        let link = "http://127.0.0.1:\(storage.port)/vpn_ip_v1.mmdb?\(Self.signature)"
        let api = try await TestOrigin.start { _ in .redirect(to: link) }
        defer {
            Task {
                try? await storage.stop()
                try? await api.stop()
            }
        }

        await Self.expectOwnError(Self.client(api), link)
    }

    @Test("a transfer the default transport loses says why")
    func aDroppedTransferSaysWhy() async throws {
        let storage = try await TestOrigin.start { _ in .truncated(promising: 4096, writing: 16) }
        let link = "http://127.0.0.1:\(storage.port)/vpn_ip_v1.mmdb?\(Self.signature)"
        let api = try await TestOrigin.start { _ in .redirect(to: link) }
        defer {
            Task {
                try? await storage.stop()
                try? await api.stop()
            }
        }

        let failure = await #expect(throws: VPNDetectionError.self) {
            try await Self.client(api).database.downloadBytes("vpn_ip_v1", format: .mmdb)
        }

        #expect(failure?.message == "the database transfer was cut off (stream ended at an unexpected time)")
    }

    @Test("a redirect other than a 302 keeps its link out of the error", arguments: [301, 303, 307, 308])
    func anotherRedirectIsOurError(_ status: Int) async throws {
        let stub = StubTransport(["/api/v1/database/download": .init(
            status: status, headers: ["Location": "https://storage.example.com/x?\(Self.signature)"],
        )])
        let client = VPNDetectionClient(options: .init(apiKey: "key", retries: 0, transport: stub))

        await Self.expectOwnError(client, "a \(status)")
        let failure = await #expect(throws: VPNDetectionError.self) {
            try await client.database.downloadURL(id: "vpn_ip_v1", format: .mmdb)
        }
        #expect(failure?.status == status)
        if let failure {
            Self.expectNoLink(failure, "a \(status)")
        }
    }

    @Test("what a transport of your own throws as a VPNDetectionError stays as it is")
    func ourOwnErrorIsUnchanged() async throws {
        let api = try await TestOrigin.start { _ in .redirect(to: "https://storage.example.com/x") }
        defer { Task { try? await api.stop() } }
        let client = VPNDetectionClient(options: .init(
            apiKey: "key", baseURL: URL(string: "http://127.0.0.1:\(api.port)")!, retries: 1,
            transport: RefusingTransport(),
        ))

        let failure = await #expect(throws: VPNDetectionError.self) {
            try await client.database.downloadBytes("vpn_ip_v1", format: .mmdb)
        }

        #expect(failure?.kind == .forbidden)
        #expect(failure?.message == "egress blocked")
    }

    // What the caller's own sink throws is theirs, and reaches them as it was thrown.
    @Test("a sink's own failure is thrown as it is")
    func aSinkFailureIsUnchanged() async throws {
        struct Full: Error {}
        let storage = try await TestOrigin.start { _ in .file([1, 2, 3]) }
        let link = "http://127.0.0.1:\(storage.port)/vpn_ip_v1.mmdb?\(Self.signature)"
        let api = try await TestOrigin.start { _ in .redirect(to: link) }
        defer {
            Task {
                try? await storage.stop()
                try? await api.stop()
            }
        }

        await #expect(throws: Full.self) {
            try await Self.client(api).database.download("vpn_ip_v1", format: .mmdb) { _ in throw Full() }
        }
    }

    // A custom transport may quote the whole URL it was given, as URLSession does.
    @Test("a transport that quotes the link in its error")
    func aTransportThatQuotesTheLink() async throws {
        let api = try await TestOrigin.start { _ in
            .redirect(to: "https://storage.example.com/vpn_ip_v1.mmdb?\(Self.signature)")
        }
        defer { Task { try? await api.stop() } }
        let client = VPNDetectionClient(options: .init(
            apiKey: "key", baseURL: URL(string: "http://127.0.0.1:\(api.port)")!, retries: 1,
            transport: QuotingTransport(),
        ))

        await Self.expectOwnError(client, "a quoted link")
    }

    // One that follows the redirect itself, as URLSession's does, fails on the link
    // while the link is still being asked for.
    @Test("a following transport that quotes the link when storage fails")
    func aFollowingTransportThatQuotesTheLink() async throws {
        let client = VPNDetectionClient(options: .init(
            apiKey: "key", retries: 1, transport: FollowingTransport(link: "https://x.example/f?\(Self.signature)"),
        ))

        await Self.expectOwnError(client, "a followed link")
        let failure = await #expect(throws: VPNDetectionError.self) {
            try await client.database.downloadURL(id: "vpn_ip_v1", format: .mmdb)
        }
        #expect(failure?.kind == .network)
        if let failure {
            Self.expectNoLink(failure, "a followed link")
        }
    }
}

/// Refuses object storage's request as a transport of the caller's own might.
private struct RefusingTransport: ClientTransport {
    func send(
        _ request: HTTPRequest, body: HTTPBody?, baseURL: URL, operationID: String,
    ) async throws -> (HTTPResponse, HTTPBody?) {
        guard operationID != "downloadDatasetFile" else {
            throw VPNDetectionError(kind: .forbidden, message: "egress blocked")
        }
        return try await DefaultTransport.shared.send(
            request, body: body, baseURL: baseURL, operationID: operationID,
        )
    }
}

/// Fails object storage's request with an error holding the whole link; every other
/// request goes out as usual.
private struct QuotingTransport: ClientTransport {
    struct Quoting: Error {
        let link: String
    }

    func send(
        _ request: HTTPRequest, body: HTTPBody?, baseURL: URL, operationID: String,
    ) async throws -> (HTTPResponse, HTTPBody?) {
        guard operationID != "downloadDatasetFile" else {
            throw Quoting(link: baseURL.absoluteString + (request.path ?? ""))
        }
        return try await DefaultTransport.shared.send(
            request, body: body, baseURL: baseURL, operationID: operationID,
        )
    }
}

/// Stands for a transport that followed the download's redirect and could not reach
/// where it led.
private struct FollowingTransport: ClientTransport {
    struct Unreachable: Error {
        let failingURL: String
    }

    let link: String

    func send(
        _ request: HTTPRequest, body: HTTPBody?, baseURL: URL, operationID: String,
    ) async throws -> (HTTPResponse, HTTPBody?) {
        throw Unreachable(failingURL: link)
    }
}
