import Foundation
import Testing

@testable import VPNDetection

// An answer past its organization's allowance is the basics: no `is_vpn`, no
// `asn.type`, and `cap_reached` true, which a call raises with the answer as the
// error's result. `isVpn` is `nil` there, never `false`; one that carries it is
// read as served, and a null or another JSON type is refused.
@Suite("An answer without is_vpn")
struct FreeKeyBasicsTests {
    nonisolated(unsafe) static let served: [String: Any] = [
        "ip": "45.83.91.1", "is_relay": false, "is_tor": false, "is_anycast": false, "hostname": "",
        "relay": [String: Any](), "tor": [String: Any](),
        "asn": [
            "asn": 9009, "name": "M247 Europe SRL", "domain": "m247global.com", "prefix": "146.70.116.0/24",
            "country": "RO", "rpki_status": "valid",
        ],
        "cap_reached": true,
    ]

    @Test("an answer without it reads nil, and the rest as served, on every lookup")
    func absentReadsNil() async throws {
        let stub = StubTransport([
            "45.83.91.1": .json(Self.answer("45.83.91.1")), "myip": .json(Self.answer("45.83.91.9")),
            "45.83.91.2": .json(Self.answer("45.83.91.2")), "45.83.91.3": .json(["ip": "45.83.91.3"]),
        ])
        let client = Self.client(stub)

        let lookup = await #expect(throws: VPNDetectionError.self) { try await client.lookup("45.83.91.1") }
        let myIP = await #expect(throws: VPNDetectionError.self) { try await client.myIP() }
        let batch = try await client.lookupBatch(["45.83.91.2", "45.83.91.3"])
        let capped = [
            lookup?.result, myIP?.result,
            try #require(batch["45.83.91.2"]).failure?.result,
        ]
        for case let result? in capped {
            #expect(result.isVpn == nil, "is_vpn of \(result.ip) reads nil, not false")
            #expect(result.isBogon == false, "\(result.ip) is a served answer")
            #expect(result.capReached == true, "cap_reached of \(result.ip)")
            #expect(result.isRelay == false && result.isTor == false, "the flags served as false of \(result.ip)")
            #expect(result.isHosting == nil, "a paid flag stays absent on \(result.ip)")
            #expect(result.asn?.asn == 9009 && result.asn?.type == nil, "the AS of \(result.ip)")
        }
        #expect(capped.compactMap { $0 }.count == 3, "each call carried the answer in its error")

        // Nothing but `ip` is the whole answer a call is owed, and it raises nothing.
        let bare = try #require(batch["45.83.91.3"]).get()
        #expect(bare.isVpn == nil && bare.capReached == nil)

        let before = await stub.callCount
        let again = await #expect(throws: VPNDetectionError.self) { try await client.lookup("45.83.91.1") }
        #expect(again?.result == lookup?.result, "the cached answer reads the same")
        await #expect(stub.callCount == before, "the second lookup came from the cache")
    }

    @Test("a served one reads as served, whatever else the answer carries")
    func presentReadsAsServed() async throws {
        for (served, capped) in [(true, false), (false, false), (true, true), (false, true)] {
            var answer = Self.answer("45.83.91.1", isVpn: served)
            answer["cap_reached"] = capped
            var other = Self.answer("45.83.91.2", isVpn: served)
            other["cap_reached"] = capped
            let stub = StubTransport(["45.83.91.1": .json(answer), "45.83.91.2": .json(other)])
            let client = Self.client(stub)

            let looked = try await Self.answered { try await client.lookup("45.83.91.1") }
            let entry = try await Self.answered {
                try #require(try await client.lookupBatch(["45.83.91.2", "45.83.91.3"])["45.83.91.2"]).get()
            }

            #expect(looked.isVpn == served, "is_vpn served as \(served) beside cap_reached \(capped)")
            #expect(entry.isVpn == served, "a batch entry's is_vpn served as \(served)")
        }
    }

    // The answer a call returns, or the one its capped error carries.
    static func answered(_ call: () async throws -> LookupResult) async throws -> LookupResult {
        do {
            return try await call()
        } catch let error as VPNDetectionError {
            return try #require(error.result, "\(error)")
        }
    }

    @Test("one served as null or another type is a retried server error, a batch entry's alone")
    func aPresentIsVpnOfAnotherTypeIsRefused() async throws {
        let wrong: [(String, Any)] = [
            ("null", NSNull()), ("\"yes\"", "yes"), ("\"\"", ""), ("1", 1), ("0", 0), ("[]", [Any]()), ("{}", [String: Any]()),
        ]
        for (shown, value) in wrong {
            let label = "is_vpn of \(shown)"
            var answer = Self.answer("45.83.91.1")
            answer["is_vpn"] = value
            let single = StubTransport(["45.83.91.1": .json(answer), "myip": .json(answer)])
            for call in ["lookup", "myIP"] {
                let before = await single.callCount
                let failure = await #expect(throws: VPNDetectionError.self, "\(call), \(label)") {
                    let client = Self.client(single, retries: 2)
                    if call == "lookup" {
                        _ = try await client.lookup("45.83.91.1")
                    } else {
                        _ = try await client.myIP()
                    }
                }
                #expect(failure?.kind == .serverError, "\(call), \(label)")
                #expect(failure?.status == 200, "\(call), \(label)")
                #expect(failure?.isRetryable == true, "\(call), \(label)")
                await #expect(single.callCount - before == 3, "\(call), \(label): retried")
            }

            let batch = StubTransport(["batch": .json([
                "results": ["45.83.91.1": answer, "45.83.91.2": Self.answer("45.83.91.2", isVpn: true, capped: false)],
                "errors": [String: Any](),
            ])])
            let results = try await Self.client(batch, retries: 2).lookupBatch(["45.83.91.1", "45.83.91.2"])
            guard case .failure(let error) = results["45.83.91.1"], case .success = results["45.83.91.2"] else {
                Issue.record("\(label): the batch entry came back as an answer, or the one beside it failed")
                continue
            }
            #expect(error.kind == .serverError && error.status == 200, "\(label): batch")
            await #expect(batch.callCount == 1, "\(label): a batch entry is not sent again")
        }
    }

    @Test("leaving it out relaxes no other member")
    func theOthersStayRequired() async throws {
        let stub = StubTransport(["45.83.91.1": .json(["is_relay": false, "cap_reached": true])])

        let failure = await #expect(throws: VPNDetectionError.self, "an answer without ip") {
            try await Self.client(stub, retries: 0).lookup("45.83.91.1")
        }

        #expect(failure?.kind == .serverError)
    }

    static func client(_ stub: StubTransport, retries: Int = 2) -> VPNDetectionClient {
        VPNDetectionClient(options: .init(cache: CacheOptions(), retries: retries, transport: stub))
    }
}

extension FreeKeyBasicsTests {
    /// The basics for `ip`, with `is_vpn` beside them where one is given, and
    /// `cap_reached` true unless `capped` is false.
    static func answer(_ ip: String, isVpn: Bool? = nil, capped: Bool = true) -> [String: Any] {
        var answer = served
        answer["ip"] = ip
        answer["cap_reached"] = capped
        if let isVpn {
            answer["is_vpn"] = isVpn
        }
        return answer
    }
}
