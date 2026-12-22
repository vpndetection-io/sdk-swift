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
}
