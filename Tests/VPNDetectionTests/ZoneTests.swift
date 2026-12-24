import Testing

@testable import VPNDetection

/// An IPv6 zone (`fe80::1%eth0`) names a local interface and is no part of the
/// address, so it is left out when an address is judged and nowhere else.
@Suite("Zoned addresses")
struct ZoneTests {
    @Test("a zoned bogon sends no request and keeps its text, a zoned public address goes as passed")
    func zonedBogonsAreAnsweredUnderTheTextAsked() async throws {
        let bogons = ["fe80::1%eth0", "::1%lo", "::ffff:10.0.0.1%eth0", "fe80::1%eth0.100"]
        let publicZoned = "2606:4700:4700::1111%eth0"
        let stub = StubTransport.answering(publicZoned)
        let client = VPNDetectionClient(options: .init(transport: stub))

        for ip in bogons {
            let result = try await client.lookup(ip)
            #expect(result.isBogon, "\(ip)")
            #expect(result.ip == ip)
        }
        await #expect(stub.calls == [], "a bogon must not reach the network")

        let results = try await client.lookupBatch(bogons + [publicZoned])
        #expect(results.keys == bogons + [publicZoned])
        for ip in bogons {
            let result = try results[ip]?.get()
            #expect(result?.isBogon == true, "\(ip)")
            #expect(result?.ip == ip)
        }
        await #expect(stub.batchIps == [publicZoned])
    }

    // The code point rather than the character names a case: a NUL cuts the report.
    @Test("a zone holding any text shares no cache entry with another address's agent", arguments: [0x20, 0])
    func aZoneSharesNoEntryWithAnAgent(separator: Int) async throws {
        let zoned = "2606:4700:4700::1111%a"
        let lookalike = zoned + String(UnicodeScalar(UInt8(separator))) + "agent"
        // Serialized rather than templated, so a control character is escaped.
        let stub = StubTransport([
            zoned: .json(["ip": zoned, "is_vpn": false]),
            lookalike: .json(["ip": lookalike, "is_vpn": false]),
        ])
        let client = VPNDetectionClient(options: .init(retries: 0, transport: stub))

        _ = try await client.lookup(lookalike)
        let result = try await client.lookup(zoned, userAgent: "agent")

        #expect(result.ip == zoned)
        await #expect(stub.callCount == 2)
    }

    // Sharing one key, the batch waited on a request it had never sent.
    @Test("a batch holding both sends both", .timeLimit(.minutes(1)))
    func aBatchHoldingBothSendsBoth() async throws {
        let zoned = "2606:4700:4700::1111%a"
        let lookalike = zoned + "\u{0}agent"
        let stub = StubTransport([
            zoned: .json(["ip": zoned, "is_vpn": false]),
            lookalike: .json(["ip": lookalike, "is_vpn": false]),
        ])
        let client = VPNDetectionClient(options: .init(retries: 0, transport: stub))

        let results = try await client.lookupBatch([lookalike, zoned], userAgents: [zoned: "agent"])

        #expect(try results[zoned]?.get().ip == zoned)
        #expect(try results[lookalike]?.get().ip == lookalike)
        await #expect(stub.batchIps.count == 2)
    }
}
