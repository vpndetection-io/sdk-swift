import Foundation
import Testing

@testable import VPNDetection

/// Concurrent misses for one address share one request, a batch's included. Each
/// origin answers after 300 ms, and a second caller arrives 100 ms in.
@Suite("Sharing")
struct SharingTests {
    static let address = "45.83.91.1"
    static let other = "45.83.91.2"

    @Test("concurrent lookups of one address send one request")
    func concurrentLookupsShareOneRequest() async throws {
        let stub = Self.delayed([Self.address])
        let client = Self.client(stub)

        let results = try await withThrowingTaskGroup(of: LookupResult.self) { group in
            for _ in 0..<20 {
                group.addTask { try await client.lookup(Self.address) }
            }
            return try await group.reduce(into: [LookupResult]()) { $0.append($1) }
        }

        #expect(results.count == 20)
        #expect(Set(results.map(\.ip)) == [Self.address])
        #expect(await stub.callCount == 1)
    }

    @Test("without a cache every lookup is served")
    func withoutACacheNothingIsShared() async throws {
        let stub = Self.delayed([Self.address])
        let client = Self.client(stub, cache: nil)

        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<5 {
                group.addTask { _ = try await client.lookup(Self.address) }
            }
            try await group.waitForAll()
        }

        #expect(await stub.callCount == 5)
    }

    @Test("a shared failure reaches every waiter and is cached for none")
    func aFailureReachesEveryWaiter() async throws {
        let stub = StubTransport(
            [Self.address: .json(["error": "boom"], status: 500)], delay: .milliseconds(300),
        )
        let client = Self.client(stub)

        let kinds = await withTaskGroup(of: VPNDetectionErrorKind?.self) { group in
            for _ in 0..<5 {
                group.addTask {
                    do {
                        _ = try await client.lookup(Self.address)
                        return nil
                    } catch {
                        return (error as? VPNDetectionError)?.kind
                    }
                }
            }
            return await group.reduce(into: [VPNDetectionErrorKind?]()) { $0.append($1) }
        }

        #expect(kinds == Array(repeating: .serverError, count: 5))
        #expect(await stub.callCount == 1)
        _ = try? await client.lookup(Self.address)
        #expect(await stub.callCount == 2, "the failure was cached")
    }

    @Test("a batch waits for a lookup already in flight")
    func aBatchWaitsForALookupInFlight() async throws {
        let stub = Self.delayed([Self.address, Self.other])
        let client = Self.client(stub)

        async let single = client.lookup(Self.address)
        try await Task.sleep(for: .milliseconds(100))
        let batch = try await client.lookupBatch([Self.address, Self.other])

        #expect(try await single.ip == Self.address)
        #expect(try batch[Self.address]?.get().ip == Self.address)
        #expect(await stub.batchIps == [Self.other])
        #expect(await stub.callCount == 2)
    }

    @Test("a lookup waits for a batch already in flight")
    func aLookupWaitsForABatchInFlight() async throws {
        let stub = Self.delayed([Self.address, Self.other])
        let client = Self.client(stub)

        async let batch = client.lookupBatch([Self.address, Self.other])
        try await Task.sleep(for: .milliseconds(100))
        let single = try await client.lookup(Self.address)

        #expect(single.ip == Self.address)
        #expect(try await batch.count == 2)
        #expect(await stub.callCount == 1)
    }

    @Test("a waiter whose leader was cancelled asks again")
    func aCancelledLeaderSendsItsWaiterToAskAgain() async throws {
        let stub = Self.delayed([Self.address])
        let client = Self.client(stub)

        let leader = Task { try await client.lookup(Self.address) }
        try await Task.sleep(for: .milliseconds(100))
        let waiter = Task { try await client.lookup(Self.address) }
        try await Task.sleep(for: .milliseconds(50))
        leader.cancel()

        #expect(try await waiter.value.ip == Self.address)
        #expect(await stub.callCount == 2)
        await #expect(throws: CancellationError.self) { try await leader.value }
    }

    // Each was asked again on its own, one after the other.
    @Test("a batch whose leading batch was cancelled asks again in one batch")
    func aCancelledBatchLeavesItsAddressesToOneBatch() async throws {
        let ips = (1...5).map { "9.9.9.\($0)" }
        let stub = StubTransport(StubTransport.answers(for: ips), delay: .milliseconds(300))
        let client = Self.client(stub)

        let leader = Task { try await client.lookupBatch(ips) }
        try await Task.sleep(for: .milliseconds(100))
        let waiter = Task { try await client.lookupBatch(ips) }
        try await Task.sleep(for: .milliseconds(50))
        leader.cancel()

        let answers = try await waiter.value
        #expect(answers.values.map(\.ip) == ips)
        #expect(await stub.calls == ["batch", "batch"])
    }

    // The second batch's addresses waited for the slower call to land before they were asked.
    @Test("a cancelled batch's addresses are asked again without waiting for another call")
    func aCancelledBatchIsAskedAgainAtOnce() async throws {
        // The slower call lands 2 s in, far past the point where the address must have been asked again.
        let stub = StubTransport(StubTransport.answers(for: [Self.address, Self.other]), delay: .seconds(2))
        let client = Self.client(stub)

        let slow = Task { try await client.lookup(Self.other) }
        try await Task.sleep(for: .milliseconds(50))
        let leader = Task { try await client.lookupBatch([Self.address]) }
        try await Task.sleep(for: .milliseconds(50))
        let waiter = Task { try await client.lookupBatch([Self.other, Self.address]) }
        try await Task.sleep(for: .milliseconds(50))
        leader.cancel()
        try await Task.sleep(for: .milliseconds(500))
        #expect(await stub.calls == [Self.other, "batch", "batch"])

        let answers = try await waiter.value
        #expect(answers.values.map(\.ip) == [Self.other, Self.address])
        _ = try await slow.value
    }

    // A free key's batch of two is refused, and each lookup it waited on is one it may ask.
    @Test("a batch whose leading lookups were cancelled asks each address on its own")
    func cancelledLookupsAreAskedAgainApart() async throws {
        let ips = [Self.address, Self.other]
        let stub = Self.delayed(ips)
        let client = Self.client(stub)

        let leaders = ips.map { ip in Task { try await client.lookup(ip) } }
        try await Task.sleep(for: .milliseconds(100))
        let waiter = Task { try await client.lookupBatch(ips) }
        try await Task.sleep(for: .milliseconds(50))
        leaders.forEach { $0.cancel() }

        let answers = try await waiter.value
        #expect(answers.values.map(\.ip) == ips)
        #expect(await stub.calls.dropFirst(2) == ["batch", "batch"])
        #expect(await stub.batchIps.sorted() == ips)
    }

    @Test("a cancelled waiter returns at once and leaves the request to its leader")
    func aCancelledWaiterLeavesItsLeader() async throws {
        // The leader lands seconds after the cancel, so a waiter that held on to it is
        // told apart from a slow runner: at 300 ms the gap was 150 ms against a 100 ms
        // bound, and a loaded CI runner took 135 ms.
        let stub = StubTransport(StubTransport.answers(for: [Self.address]), delay: .seconds(2))
        let client = Self.client(stub)

        let leader = Task { try await client.lookup(Self.address) }
        try await Task.sleep(for: .milliseconds(100))
        let waiter = Task { try await client.lookup(Self.address) }
        try await Task.sleep(for: .milliseconds(50))
        let cancelled = ContinuousClock.now
        waiter.cancel()

        await #expect(throws: CancellationError.self) { try await waiter.value }
        #expect(ContinuousClock.now - cancelled < .seconds(1), "the waiter held on to its leader")
        #expect(try await leader.value.ip == Self.address)
        #expect(await stub.callCount == 1)
    }

    static func delayed(_ ips: [String]) -> StubTransport {
        StubTransport(StubTransport.answers(for: ips), delay: .milliseconds(300))
    }

    static func client(_ stub: StubTransport, cache: CacheOptions? = CacheOptions()) -> VPNDetectionClient {
        VPNDetectionClient(options: .init(apiKey: "key", cache: cache, retries: 0, transport: stub))
    }
}
