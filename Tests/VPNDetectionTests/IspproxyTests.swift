import Foundation
import Testing

@testable import VPNDetection

// `is_ispproxy` and `ispproxy` joined every paid answer on 2026-12-04. The
// generator reads `confidence` as a closed enum, which fails the whole call on a
// value the API adds, so the config reads the object through `WireIspproxyDetail`.
@Suite("ISP Proxy IP in an answer")
struct IspproxyTests {
    static let address = "45.83.91.1"

    nonisolated(unsafe) static let populated: [String: Any] = [
        "provider": "brightdata", "provider_name": "Bright Data", "first_seen": "2026-08-11",
        "last_seen": "2026-09-02", "confidence": "medium",
    ]

    @Test("a populated ispproxy reads every member as served")
    func aPopulatedIspproxyReadsEveryMember() async throws {
        let result = try await lookup(["ip": Self.address, "is_vpn": false, "is_ispproxy": true, "ispproxy": Self.populated])
        #expect(result.isIspproxy == true)
        #expect(result.ispproxy?.provider == "brightdata")
        #expect(result.ispproxy?.providerName == "Bright Data")
        #expect(result.ispproxy?.firstSeen == "2026-08-11")
        #expect(result.ispproxy?.lastSeen == "2026-09-02")
        #expect(result.ispproxy?.confidence == "medium")
        #expect(result.ispproxy?.isEmpty == false)
    }

    @Test("an unattributed address carries an empty provider and its name")
    func anUnattributedAddressCarriesAnEmptyProvider() async throws {
        var detail = Self.populated
        detail["provider"] = ""
        detail["provider_name"] = ""
        detail["confidence"] = "low"
        let result = try await lookup(["ip": Self.address, "is_vpn": false, "is_ispproxy": true, "ispproxy": detail])
        #expect(result.ispproxy?.provider == "")
        #expect(result.ispproxy?.providerName == "")
        #expect(result.ispproxy?.confidence == "low")
    }

    @Test("a false flag is false with an empty object, an answer without either is nil")
    func absentIsNotFalse() async throws {
        let checked = try await lookup(["ip": Self.address, "is_vpn": false, "is_ispproxy": false, "ispproxy": [String: Any]()])
        #expect(checked.isIspproxy == false)
        #expect(checked.ispproxy?.isEmpty == true)

        let free = try await lookup(["ip": Self.address, "is_vpn": false])
        #expect(free.isIspproxy == nil)
        #expect(free.ispproxy == nil)
    }

    @Test("a bogon is answered locally with the flag false and the object empty")
    func aBogonCarriesBoth() async throws {
        let stub = StubTransport()
        let result = try await VPNDetectionClient(options: .init(apiKey: "key", transport: stub)).lookup("10.0.0.1")
        #expect(result.isIspproxy == false)
        #expect(result.ispproxy?.isEmpty == true)
        await #expect(stub.callCount == 0)
    }

    @Test("a confidence outside high, medium and low is handed back as served")
    func aConfidenceTheSDKWasNotBuiltWithIsHandedBack() async throws {
        for served in ["verified", "HIGH", "unknown", ""] {
            var detail = Self.populated
            detail["confidence"] = served
            let body: [String: Any] = ["ip": Self.address, "is_vpn": false, "is_ispproxy": true, "ispproxy": detail]
            let result = try await lookup(body)
            #expect(result.ispproxy?.confidence == served, "\(served.debugDescription)")
            #expect(result.ispproxy?.provider == "brightdata", "\(served.debugDescription)")

            let stub = StubTransport(["batch": .json(["results": [Self.address: body], "errors": [:]])])
            let results = try await client(stub).lookupBatch([Self.address])
            guard case .success(let entry) = results[Self.address] else {
                Issue.record("a batch entry with a confidence of \(served.debugDescription) failed")
                continue
            }
            #expect(entry.ispproxy?.confidence == served, "batch \(served.debugDescription)")
        }
    }

    @Test("a member of the wrong type is a retried server error, a batch entry's its address alone")
    func aWrongTypeIsRefused() async throws {
        let wrong: [(String, Any)] = [
            ("confidence", 1), ("confidence", true), ("confidence", [Any]()), ("provider", 7),
            ("provider_name", false), ("first_seen", 20_260_811), ("last_seen", ["x"]),
        ]
        for (member, served) in wrong {
            var detail = Self.populated
            detail[member] = served
            try await expectRefused(detail, "\(member) of \(served)")
        }
    }

    @Test("a first or last day that is no date is a retried server error")
    func aBadDayIsRefused() async throws {
        for member in ["first_seen", "last_seen"] {
            for value in AnswerDateTests.badDates {
                var detail = Self.populated
                detail[member] = value
                try await expectRefused(detail, "\(member) of \(value.debugDescription)")
            }
        }
    }

    // A single lookup retried, and the same entry in a batch that fails that
    // address alone beside one that reads.
    private func expectRefused(_ detail: [String: Any], _ name: String) async throws {
        let body: [String: Any] = ["ip": Self.address, "is_vpn": false, "is_ispproxy": true, "ispproxy": detail]
        let stub = StubTransport([Self.address: .json(body)])
        let failure = await #expect(throws: VPNDetectionError.self, "\(name)") {
            _ = try await client(stub, retries: 1).lookup(Self.address)
        }
        #expect(failure?.kind == .serverError, "\(name)")
        #expect(failure?.status == 200, "\(name)")
        await #expect(stub.callCount == 2, "\(name)")

        let good: [String: Any] = ["ip": "45.83.91.2", "is_vpn": false, "is_ispproxy": true, "ispproxy": Self.populated]
        let batch = StubTransport(["batch": .json(["results": [Self.address: body, "45.83.91.2": good], "errors": [:]])])
        let results = try await client(batch).lookupBatch([Self.address, "45.83.91.2"])
        guard case .failure(let error) = results[Self.address] else {
            Issue.record("a batch entry with \(name) came back as an answer")
            return
        }
        #expect(error.kind == .serverError, "batch \(name)")
        guard case .success(let served) = results["45.83.91.2"] else {
            Issue.record("the good entry beside \(name) failed")
            return
        }
        #expect(served.ispproxy?.provider == "brightdata", "batch \(name)")
        await #expect(batch.callCount == 1, "batch \(name)")
    }

    private func lookup(_ body: [String: Any]) async throws -> LookupResult {
        let stub = StubTransport([Self.address: .json(body)])
        return try await client(stub).lookup(Self.address)
    }

    private func client(_ stub: StubTransport, retries: Int = 2) -> VPNDetectionClient {
        VPNDetectionClient(options: .init(apiKey: "key", cache: nil, retries: retries, transport: stub))
    }
}
