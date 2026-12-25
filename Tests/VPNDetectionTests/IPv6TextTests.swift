import Testing

@testable import VPNDetection

/// The canonical text of an IPv6 address, written by `V6Address` itself.
@Suite("IPv6 canonical text")
struct IPv6TextTests {
    @Test("RFC 5952: the first longest run of zero groups, never a single one")
    func theTextIsRFC5952() {
        let cases: [(String, String)] = [
            ("2001:DB8:0:0:1:0:0:1", "2001:db8::1:0:0:1"),
            ("2001:db8:0:1:0:0:0:1", "2001:db8:0:1::1"),
            ("2001:db8:0:0:1:0:0:0", "2001:db8:0:0:1::"),
            ("1:0:2:3:4:5:6:7", "1:0:2:3:4:5:6:7"),
            ("1:2:3:4:5:6:7:0", "1:2:3:4:5:6:7:0"),
            ("0:0:0:0:0:0:0:0", "::"),
            ("0:0:0:0:0:0:0:1", "::1"),
            ("1:0:0:0:0:0:0:0", "1::"),
            ("::1.2.3.4", "::102:304"),
            ("::A:B", "::a:b"),
            ("64:ff9b::1.2.3.4", "64:ff9b::102:304"),
            ("2A00:1450:0000:0000:0000:0000:0000:0001", "2a00:1450::1"),
        ]
        for (passed, canonical) in cases {
            #expect(V6Address(passed)?.canonicalText == canonical, "\(passed)")
            #expect(carriedAddress(passed) == (isBogon(passed) ? passed : canonical), "\(passed)")
        }
    }

    @Test("what is no plain IPv6 address, and an IPv4 address, is returned as given")
    func nonAddressesAreLeftAlone() {
        for text in ["8.8.8.8", "1.2.3", "2A00:1450::1%eth0", "2A00:1450::1/64", "1:2:3:4:5:6:7:8:9", "not an address", ""] {
            #expect(carriedAddress(text) == text, "\(text)")
        }
        #expect(carriedAddress("::FFFF:8.8.8.8") == "8.8.8.8")
        #expect(carriedAddress("::ffff:10.0.0.1") == "10.0.0.1")
    }

    @Test("a `::` that stands for no group makes no address, so it is sent as written")
    func aRunOfNoGroupsIsNoAddress() async throws {
        for text in ["2606:4700:1:2::3:4:5:6", "fe80::1:2:3:4:5:6:7", "2606:1.2.3.4::1"] {
            #expect(V6Address(text) == nil, "\(text)")
            #expect(carriedAddress(text) == text, "\(text)")
            #expect(isBogon(text) == false, "\(text)")
        }
        #expect(carriedAddress("2606:2:3:4:5:6:7::") == "2606:2:3:4:5:6:7:0")
        let text = "2606:4700:1:2::3:4:5:6"
        let stub = StubTransport.answering(text)
        let failure = await #expect(throws: VPNDetectionError.self) {
            try await VPNDetectionClient(options: .init(transport: stub)).lookup(text)
        }
        #expect(failure?.kind == .badRequest)
        await #expect(stub.callCount == 0)
    }

    @Test("the text myip is refused, since sent it asks for the caller's own address", arguments: ["myip", "MyIP"])
    func myipIsNoAddress(text: String) async throws {
        let stub = StubTransport.answering(text)
        let client = VPNDetectionClient(options: .init(transport: stub))

        let failure = await #expect(throws: VPNDetectionError.self) {
            try await client.lookup(text)
        }

        #expect(failure?.kind == .badRequest)
        await #expect(stub.callCount == 0)
    }
}
