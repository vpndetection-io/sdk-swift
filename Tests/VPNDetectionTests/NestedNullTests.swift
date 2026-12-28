import Foundation
import Testing

@testable import VPNDetection

/// The API leaves a member out rather than serving it as null, at any depth, so an
/// answer holding one is unreadable: read as absent, it would say the plan lacks it.
@Suite("A null inside a detail")
struct NestedNullTests {
    static let nulled: [String] = [
        #""vpn":{"provider":null}"#,
        #""vpn":{"provider":"mullvad","last_seen":null}"#,
        #""dcproxy":{"hits":null}"#,
        #""resproxy":{"match":null}"#,
        #""mobproxy":{"match":null}"#,
        #""pubproxy":{"protocols":null}"#,
        #""ispproxy":{"confidence":null}"#,
        located("city"),
        located("region"),
        #""asn":{"asn":15169,"name":"x","domain":"x","type":null,"prefix":"x","country":"US","rpki_status":"valid"}"#,
        #""company":{"name":"x","domain":"x","type":null}"#,
        #""abuse":{"email":"x","phone":null}"#,
        #""bot":{"verified":null}"#,
        #""carrier":{"name":null}"#,
        #""web":[{"category":null}]"#,
        #""user_agent":{"agent":"x","kind":"bot","verdict":null}"#,
        #""hostname":null"#,
    ]

    // A location holding every member the spec requires, and `member` as a null: short of one
    // it would be refused for that instead.
    static func located(_ member: String) -> String {
        #""location":{"continent":"NA","continent_name":"x","country":"US","country_name":"x","timezone":"x","#
            + #""currency_code":"USD","currency_name":"x","currency_symbol":"$","flag_emoji":"x","flag_unicode":"x","#
            + #""\#(member)":null}"#
    }

    @Test("a single lookup refuses it as a server error, retried", arguments: nulled)
    func aLookupRefusesIt(member: String) async throws {
        let stub = Self.serving("8.8.8.8", #"{"ip":"8.8.8.8",\#(member)}"#)
        let client = VPNDetectionClient(options: .init(retries: 1, transport: stub))

        let failure = await #expect(throws: VPNDetectionError.self, "\(member)") {
            try await client.lookup("8.8.8.8")
        }

        #expect(failure?.kind == .serverError, "\(member)")
        #expect(failure?.status == 200, "\(member)")
        await #expect(stub.callCount == 2, "\(member)")
    }

    @Test("a batch entry holding one fails that address alone")
    func aBatchEntryHoldingOneFailsAlone() async throws {
        for member in Self.nulled {
            let body = #"{"results":{"9.9.9.9":{"ip":"9.9.9.9",\#(member)},"8.8.8.8":{"ip":"8.8.8.8"}},"errors":null}"#
            let stub = Self.serving("batch", body)
            let client = VPNDetectionClient(options: .init(transport: stub))

            let results = try await client.lookupBatch(["9.9.9.9", "8.8.8.8"])

            let failure = #expect(throws: VPNDetectionError.self, "\(member)") { try results["9.9.9.9"]?.get() }
            #expect(failure?.kind == .serverError, "\(member)")
            #expect(failure?.status == 200, "\(member)")
            #expect((try? results["8.8.8.8"]?.get())?.ip == "8.8.8.8", "\(member)")
        }
    }

    @Test("a null under a name the spec lacks is ignored, and the word null in a string is text")
    func otherNullsAreTaken() async throws {
        let answer = #"{"ip":"8.8.8.8","later":null,"vpn":{"provider":"a \"null\" \\","later":[null]}}"#
        let single = VPNDetectionClient(options: .init(transport: Self.serving("8.8.8.8", answer)))
        let batch = VPNDetectionClient(
            options: .init(transport: Self.serving("batch", #"{"results":{"8.8.8.8":\#(answer)}}"#)),
        )

        let one = try await single.lookup("8.8.8.8")
        let many = try await batch.lookupBatch(["8.8.8.8"])

        #expect(one.vpn?.provider == #"a "null" \"#)
        #expect(try many["8.8.8.8"]?.get().vpn?.provider == #"a "null" \"#)
    }

    private static func serving(_ route: String, _ body: String) -> StubTransport {
        StubTransport([route: .init(body: Data(body.utf8))])
    }
}
