import Foundation
import Testing

@testable import VPNDetection

// Through 4.10.2 a per-call count below zero was read as none, so a failing call
// was sent once, and a bogon, a cached address or a bogon-only batch answered it.
@Suite("A per-call retry count")
struct RetryCountTests {
    @Test("below zero is refused before anything answers")
    func belowZeroIsRefused() async throws {
        let stub = StubTransport.answering("8.8.8.8")
        let client = VPNDetectionClient(options: .init(apiKey: "key", transport: stub))
        _ = try await client.lookup("8.8.8.8")
        for value in [-1, -5, Int.min] {
            let calls: [(String, @Sendable () async throws -> Void)] = [
                ("a bogon", { _ = try await client.lookup("10.0.0.1", retries: value) }),
                ("a cached address", { _ = try await client.lookup("8.8.8.8", retries: value) }),
                ("an address to look up", { _ = try await client.lookup("9.9.9.9", retries: value) }),
                ("myIP", { _ = try await client.myIP(retries: value) }),
                ("myEntitlement", { _ = try await client.myEntitlement(retries: value) }),
                ("a batch", {
                    _ = try await client.lookupBatch(["10.0.0.1", "9.9.9.9"], options: .init(retries: value))
                }),
                ("a batch answered locally", {
                    _ = try await client.lookupBatch(["10.0.0.1", "8.8.8.8"], options: .init(retries: value))
                }),
            ]
            for (name, call) in calls {
                let error = await #expect(throws: VPNDetectionError.self, "\(name), retries \(value)") {
                    try await call()
                }
                #expect(error?.kind == .badRequest, "\(name), retries \(value)")
            }
        }
        await #expect(stub.callCount == 1, "no refused count reached the network")
        _ = try await client.lookup("8.8.8.8", retries: 0)
    }

    @Test("a batch's own count replaces the client's")
    func aBatchCountReplacesTheClients() async throws {
        let stub = StubTransport(["batch": .json(["error": "boom"], status: 503)])
        let client = VPNDetectionClient(options: .init(apiKey: "key", transport: stub))

        _ = try await client.lookupBatch(["9.9.9.9"], options: .init(retries: 0))

        await #expect(stub.callCount == 1)
    }

    @Test("a download from object storage is retried after a 5xx")
    func storageIsRetried() async throws {
        let attempts = Attempts()
        let storage = try await TestOrigin.start { _ in
            attempts.next() == 1
                ? .init(status: .serviceUnavailable, headers: [("Content-Length", "0")])
                : .init(headers: [("Content-Length", "3")], body: Array("new".utf8))
        }
        let location = "http://127.0.0.1:\(storage.port)/cdn_ip_v1.csv.gz"
        let api = try await TestOrigin.start { _ in .redirect(to: location) }
        defer {
            Task { try? await storage.stop() }
            Task { try? await api.stop() }
        }
        let client = VPNDetectionClient(
            options: .init(apiKey: "key", baseURL: URL(string: "http://127.0.0.1:\(api.port)")!),
        )

        let data = try await client.database.downloadBytes("cdn_ip_v1", format: .csvgz)

        #expect(data == Data("new".utf8))
        #expect(storage.receivedPaths.count == 2)
    }
}

private final class Attempts: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    func next() -> Int {
        lock.withLock {
            count += 1
            return count
        }
    }
}
