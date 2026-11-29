import Foundation
import Testing

@testable import VPNDetection

/// A capped answer can change as soon as the organization's day, plan or cap
/// does, so it is cached for a minute at most rather than the client's TTL, and
/// each lookup it serves raises again. Only `cap_reached` shortens it.
@Suite("Cache life")
struct CacheLifeTests {
    static let answers: [String: StubTransport.Route] = [
        "8.8.8.8": .json(["ip": "8.8.8.8", "is_vpn": false]),
        "9.9.9.9": .json(["ip": "9.9.9.9", "is_vpn": false, "cap_reached": false]),
        // The member the API dropped is nothing to the cache: only cap_reached shortens it.
        "8.8.4.4": .json(["ip": "8.8.4.4", "is_vpn": false, "trial_expired": true]),
        "1.0.0.1": .json(["ip": "1.0.0.1", "cap_reached": true]),
    ]

    @Test(
        "each answer stays as long as its flags allow",
        arguments: [
            ("8.8.8.8", 3600, 3600),
            ("9.9.9.9", 3600, 3600),
            ("8.8.4.4", 3600, 3600),
            ("1.0.0.1", 3600, 60),
            ("8.8.4.4", 10, 10),
            ("1.0.0.1", 10, 10),
            ("8.8.8.8", 10, 10),
        ],
    )
    func answerLife(_ ip: String, _ ttl: Int, _ want: Int) async throws {
        let client = VPNDetectionClient(options: .init(transport: StubTransport(Self.answers)))
        let result = try await Self.answer(client, ip)
        let cache = ResultCache(CacheOptions(ttl: .seconds(ttl)))

        let before = ContinuousClock.now
        await cache.set(ip, result)
        let after = ContinuousClock.now
        let expiry = try #require(await cache.expiry(ip))

        #expect(expiry >= before.advanced(by: .seconds(want)), "\(ip) under a \(ttl) s TTL")
        #expect(expiry <= after.advanced(by: .seconds(want)), "\(ip) under a \(ttl) s TTL")
    }

    @Test("a client caches a capped answer, so a repeat sends nothing and raises again")
    func cappedAnswerIsCached() async throws {
        let stub = StubTransport(Self.answers)
        let client = VPNDetectionClient(options: .init(transport: stub))

        let first = await #expect(throws: VPNDetectionError.self) { try await client.lookup("1.0.0.1") }
        let again = await #expect(throws: VPNDetectionError.self) { try await client.lookup("1.0.0.1") }

        #expect(first?.kind == .quotaExceeded && again?.kind == .quotaExceeded)
        #expect(again?.result?.capReached == true)
        #expect(await stub.callCount == 1)
    }

    // The answer a call returns, or the one its capped error carries.
    static func answer(_ client: VPNDetectionClient, _ ip: String) async throws -> LookupResult {
        do {
            return try await client.lookup(ip)
        } catch let error as VPNDetectionError {
            return try #require(error.result)
        }
    }
}
