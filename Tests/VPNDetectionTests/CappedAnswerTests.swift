import Foundation
import Testing

@testable import VPNDetection

// An answer with `cap_reached` true is the basics, so a call raises
// `quotaExceeded` carrying it: status 200, never retried, on the lookup, `myIP`
// and each batch entry, fresh, cached or shared with a call already in flight.
@Suite("A capped answer raises")
struct CappedAnswerTests {
    static let message = "the organization's lookups with every field are used; this answer has the basics"

    static func basics(_ ip: String, capped: Bool = true) -> [String: Any] {
        [
            "ip": ip, "is_bogon": false, "is_relay": false, "is_tor": false, "is_anycast": false,
            "hostname": "", "relay": [String: Any](), "tor": [String: Any](),
            "asn": [
                "asn": 9009, "name": "M247 Europe SRL", "domain": "m247global.com",
                "prefix": "146.70.116.0/24", "country": "RO", "rpki_status": "valid",
            ],
            "cap_reached": capped,
        ]
    }

    static func client(_ stub: StubTransport, retries: Int = 2, cache: CacheOptions? = CacheOptions()) -> VPNDetectionClient {
        VPNDetectionClient(options: .init(apiKey: "key", cache: cache, retries: retries, transport: stub))
    }

    static func expectCapped(_ error: VPNDetectionError?, _ ip: String, _ label: String) {
        #expect(error?.kind == .quotaExceeded, "\(label): kind")
        #expect(error?.isRetryable == false, "\(label): retryable")
        #expect(error?.status == 200, "\(label): status")
        #expect(error?.message == message, "\(label): message")
        #expect(error?.result?.ip == ip, "\(label): the answer is its result")
        #expect(error?.result?.capReached == true, "\(label): cap_reached")
        #expect(error?.result?.isVpn == nil, "\(label): is_vpn reads nil")
        #expect(error?.result?.isRelay == false, "\(label): the basics are there")
    }

    @Test("a lookup, myIP and a batch entry each raise it once, with no retry")
    func raisesOnEveryCall() async throws {
        let stub = StubTransport([
            "146.70.116.130": .json(Self.basics("146.70.116.130")), "myip": .json(Self.basics("146.70.116.131")),
        ])
        let client = Self.client(stub, retries: 2)

        let lookup = await #expect(throws: VPNDetectionError.self) { try await client.lookup("146.70.116.130") }
        Self.expectCapped(lookup, "146.70.116.130", "lookup")
        await #expect(stub.callCount == 1, "lookup: sent once")

        let myIP = await #expect(throws: VPNDetectionError.self) { try await client.myIP() }
        Self.expectCapped(myIP, "146.70.116.131", "myIP")
        await #expect(stub.callCount == 2, "myIP: sent once")

        let uncached = Self.client(stub, retries: 2, cache: nil)
        let direct = await #expect(throws: VPNDetectionError.self) { try await uncached.lookup("146.70.116.130") }
        Self.expectCapped(direct, "146.70.116.130", "lookup without a cache")

        let results = try await client.lookupBatch(["146.70.116.130"])
        guard case .failure(let entry) = results["146.70.116.130"] else {
            Issue.record("the capped entry came back as an answer")
            return
        }
        Self.expectCapped(entry, "146.70.116.130", "batch entry")
    }

    @Test("a lookup is not cached past a minute and raises again on each hit")
    func raisesAgainFromTheCache() async throws {
        let stub = StubTransport(["146.70.116.130": .json(Self.basics("146.70.116.130"))])
        let client = Self.client(stub)

        for call in 0..<3 {
            let failure = await #expect(throws: VPNDetectionError.self) { try await client.lookup("146.70.116.130") }
            Self.expectCapped(failure, "146.70.116.130", "lookup \(call)")
        }

        await #expect(stub.callCount == 1, "one request, however many calls")
    }

    @Test("callers sharing one request each raise")
    func sharedLookupsEachRaise() async throws {
        let stub = StubTransport(["146.70.116.130": .json(Self.basics("146.70.116.130"))], delay: .milliseconds(300))
        let client = Self.client(stub)

        let errors = await withTaskGroup(of: VPNDetectionError?.self) { group in
            for _ in 0..<5 {
                group.addTask {
                    do {
                        _ = try await client.lookup("146.70.116.130")
                        return nil
                    } catch {
                        return error as? VPNDetectionError
                    }
                }
            }
            return await group.reduce(into: [VPNDetectionError?]()) { $0.append($1) }
        }

        #expect(errors.count == 5)
        for error in errors {
            Self.expectCapped(error, "146.70.116.130", "a shared lookup")
        }
        await #expect(stub.callCount == 1, "one request")
    }

    @Test("a full answer, a bogon and an answer without the flag never raise")
    func nothingElseRaises() async throws {
        let stub = StubTransport([
            "8.8.8.8": .json(Self.basics("8.8.8.8", capped: false)),
            "8.8.4.4": .json(["ip": "8.8.4.4", "is_vpn": false]),
        ])
        let client = Self.client(stub)

        #expect(try await client.lookup("8.8.8.8").capReached == false)
        #expect(try await client.lookup("8.8.4.4").capReached == nil)
        let bogon = try await client.lookup("10.0.0.1")
        #expect(bogon.isBogon && bogon.capReached == nil)

        let results = try await client.lookupBatch(["8.8.8.8", "8.8.4.4", "10.0.0.1"])
        #expect(results.failures.isEmpty)
        #expect(results.values.count == 3)
    }

    @Test("one capped entry fails alone, and the batch returns with the others answered")
    func aCappedEntryFailsAlone() async throws {
        let stub = StubTransport([
            "146.70.116.130": .json(Self.basics("146.70.116.130")),
            "8.8.8.8": .json(Self.basics("8.8.8.8", capped: false)),
        ])
        let client = Self.client(stub, retries: 2)

        let results = try await client.lookupBatch(["146.70.116.130", "8.8.8.8", "10.0.0.1"])

        #expect(results.keys == ["146.70.116.130", "8.8.8.8", "10.0.0.1"])
        guard case .failure(let error) = results["146.70.116.130"] else {
            Issue.record("the capped entry came back as an answer")
            return
        }
        Self.expectCapped(error, "146.70.116.130", "batch entry")
        #expect(try results["8.8.8.8"]?.get().capReached == false)
        #expect(try results["10.0.0.1"]?.get().isBogon == true)
        await #expect(stub.callCount == 1, "the batch is sent once")
    }

    @Test("a lookup waiting on a batch's request raises for a capped entry")
    func aLookupBehindABatchRaises() async throws {
        let stub = StubTransport(
            ["146.70.116.130": .json(Self.basics("146.70.116.130"))], delay: .milliseconds(300),
        )
        let client = Self.client(stub)

        async let batch = client.lookupBatch(["146.70.116.130"])
        try await Task.sleep(for: .milliseconds(100))
        let lookup = await #expect(throws: VPNDetectionError.self) { try await client.lookup("146.70.116.130") }

        Self.expectCapped(lookup, "146.70.116.130", "the lookup behind the batch")
        guard case .failure(let entry) = try await batch["146.70.116.130"] else {
            Issue.record("the batch's capped entry came back as an answer")
            return
        }
        Self.expectCapped(entry, "146.70.116.130", "the batch's entry")
        await #expect(stub.callCount == 1, "one request")
    }
}

extension Swift.Result {
    var failure: Failure? {
        guard case .failure(let error) = self else {
            return nil
        }
        return error
    }
}
