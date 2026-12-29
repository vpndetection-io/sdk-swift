import AsyncHTTPClient
import Foundation
import HTTPTypes
import OpenAPIAsyncHTTPClient
import OpenAPIRuntime
import Testing

@testable import VPNDetection

/// The Swift API surface, as distinct from the shared conformance corpus.
@Suite("Client")
struct ClientTests {
    // Enough addresses for seven chunks of the batch endpoint's 1000, so a
    // concurrency bound has something to bound: one request per chunk, and only
    // the chunks overlap.
    static let manyAddresses = (0..<6001).map { "9.\(1 + $0 / 65536).\($0 / 256 % 256).\($0 % 256)" }

    // Peak in-flight is the only measurement that tells a real limit from an
    // option that was accepted and ignored.
    @Test("a per-call concurrency is honored, measured at the transport")
    func perCallConcurrencyIsHonored() async throws {
        let stub = StubTransport(
            StubTransport.answers(for: Self.manyAddresses), delay: .milliseconds(20),
        )
        let client = client(stub, cache: nil)

        _ = try await client.lookupBatch(Self.manyAddresses, options: .init(concurrency: 3))

        await #expect(stub.callCount == 7, "one request per chunk of 1000")
        await #expect(stub.peakInFlight <= 3)
        await #expect(stub.peakInFlight > 1, "requests never overlapped")
    }

    @Test("a per-call concurrency overrides the client default")
    func perCallConcurrencyOverridesTheClientDefault() async throws {
        let stub = StubTransport(
            StubTransport.answers(for: Self.manyAddresses), delay: .milliseconds(20),
        )
        let client = client(stub, cache: nil, concurrency: 2)

        _ = try await client.lookupBatch(Self.manyAddresses, options: .init(concurrency: 6))

        await #expect(stub.peakInFlight > 2, "the override was ignored")
        await #expect(stub.peakInFlight <= 6)
    }

    @Test("without an override the client concurrency still applies")
    func clientConcurrencyAppliesWithoutAnOverride() async throws {
        let stub = StubTransport(
            StubTransport.answers(for: Self.manyAddresses), delay: .milliseconds(20),
        )
        let client = client(stub, cache: nil, concurrency: 2)

        _ = try await client.lookupBatch(Self.manyAddresses)

        await #expect(stub.peakInFlight <= 2)
    }

    // No cap on what one call accepts: chunking to the endpoint's 1000 is the
    // library's job, so 2,500 addresses is three requests rather than an error.
    @Test("a batch is never capped, and goes out as one POST per chunk of 1000")
    func aBatchIsNeverCapped() async throws {
        let addresses = (0..<2500).map { "9.9.\($0 / 256).\($0 % 256)" }
        let stub = StubTransport(StubTransport.answers(for: addresses))
        let client = client(stub, cache: nil)

        let results = try await client.lookupBatch(addresses)

        // The stub answers a batch only as a POST, so an answered address is one
        // that went out that way.
        await #expect(stub.calls == ["batch", "batch", "batch"])
        #expect(results.keys == addresses)
        for ip in addresses {
            guard case .success(let result) = results[ip] else {
                Issue.record("\(ip) was not answered")
                continue
            }
            #expect(result.ip == ip)
        }
    }

    // A group primed with no children waits for none, forever.
    @Test("a per-call concurrency below 1 is refused before any request", arguments: [0, -1])
    func concurrencyBelowOneIsRefused(_ concurrency: Int) async throws {
        let stub = StubTransport.answering("9.9.9.9")
        let client = client(stub)

        let failure = await #expect(throws: VPNDetectionError.self) {
            try await client.lookupBatch(["9.9.9.9"], options: .init(concurrency: concurrency))
        }

        #expect(try #require(failure).kind == .badRequest)
        await #expect(stub.callCount == 0)
    }

    @Test("retries are configurable per call")
    func retriesAreConfigurablePerCall() async throws {
        let stub = StubTransport([
            "9.9.9.9": .json(["error": "lookup failed"], status: 500),
        ])
        let client = client(stub, cache: nil, retries: 0)

        await #expect(throws: VPNDetectionError.self) {
            try await client.lookup("9.9.9.9", retries: 2)
        }
        // One initial attempt plus two retries, rather than the client's zero.
        await #expect(stub.callCount == 3)
    }

    @Test("a spent quota is never retried")
    func spentQuotaIsNeverRetried() async throws {
        let stub = StubTransport([
            "9.9.9.9": .json(["error": "this organization's quota is used until it resets"], status: 429),
        ])
        let client = client(stub, cache: nil, retries: 5)

        let failure = await #expect(throws: VPNDetectionError.self) {
            try await client.lookup("9.9.9.9")
        }
        #expect(try #require(failure).kind == .quotaExceeded)
        await #expect(stub.callCount == 1)
    }

    @Test("a rate limit is retried after the server-supplied wait")
    func rateLimitWaitsForRetryAfter() async throws {
        var route = StubTransport.Route.json(["error": "rate limit exceeded"], status: 429)
        route.headers = ["Retry-After": "1"]
        let stub = StubTransport(["9.9.9.9": route])
        let client = client(stub, cache: nil, retries: 1)

        let started = ContinuousClock.now
        await #expect(throws: VPNDetectionError.self) {
            try await client.lookup("9.9.9.9")
        }
        await #expect(stub.callCount == 2)
        // The header, not the backoff schedule, decides the wait.
        #expect(ContinuousClock.now - started >= .seconds(1))
    }

    // `Retry-After` is the server's number, and `Task.sleep` traps on one near the
    // top of `Int64` seconds: through 4.3.0 `9223372036854775807` crashed the
    // caller's process, and `4611686018427387904` would have slept for ~146
    // billion years. Through 4.4.3 `2147484` held the call 24.8 days and a
    // year-9999 date for good. Past 2^31 - 1 ms it is waited out on the client's
    // own backoff, and the 429 is still a throttle.
    @Test(
        "a Retry-After past 2^31 - 1 ms is waited out on the backoff", .timeLimit(.minutes(1)),
        arguments: [
            "9223372036854775807", "4611686018427387904", "4611686018427387903", "2147484",
            "Fri, 31 Dec 9999 23:59:59 GMT",
        ],
    )
    func aRetryAfterTooLongToCountIsWaitedOutOnTheBackoff(_ header: String) async throws {
        var route = StubTransport.Route.json(["error": "rate limit exceeded"], status: 429)
        route.headers = ["Retry-After": header]
        let stub = StubTransport(["1.1.1.1": route])
        let client = client(stub, cache: nil, retries: 1)

        let started = ContinuousClock.now
        let failure = await #expect(throws: VPNDetectionError.self) {
            try await client.lookup("1.1.1.1")
        }
        #expect(try #require(failure).kind == .rateLimited)
        await #expect(stub.callCount == 2)
        #expect(ContinuousClock.now - started < .seconds(5))
    }

    @Test("cancelling a lookup propagates rather than becoming a network failure")
    func cancellingALookupPropagates() async throws {
        let stub = StubTransport(StubTransport.answers(for: ["9.9.9.1"]), delay: .seconds(5))
        // Retries OFF on purpose: with them on the backoff sleep is itself
        // cancelled and the error escapes that way, so only a zero-retry client
        // reaches the code that decides what a cancellation looks like.
        let client = client(stub, cache: nil, retries: 0)

        let call = Task { try await client.lookup("9.9.9.1") }
        try await Task.sleep(for: .milliseconds(100))
        call.cancel()

        await #expect(throws: CancellationError.self) { try await call.value }
    }

    @Test("cancelling a batch propagates rather than becoming per-address failures")
    func cancellingABatchPropagates() async throws {
        let stub = StubTransport(
            StubTransport.answers(for: Self.manyAddresses), delay: .seconds(5),
        )
        let client = client(stub, cache: nil, retries: 0)

        let batch = Task { try await client.lookupBatch(Self.manyAddresses) }
        try await Task.sleep(for: .milliseconds(100))
        batch.cancel()

        // A map of network errors would otherwise look like a completed batch.
        await #expect(throws: CancellationError.self) { try await batch.value }
    }

    @Test("isBogon is on the client and agrees with the standalone function")
    func isBogonIsOnTheClientAndAgrees() {
        let client = client(StubTransport())
        for testCase in Corpus.shared.isBogon {
            #expect(client.isBogon(testCase.ip) == testCase.expect, "\(testCase.ip)")
            #expect(client.isBogon(testCase.ip) == VPNDetection.isBogon(testCase.ip))
        }
    }

    @Test("the api key is presented as a bearer token")
    func apiKeyIsPresented() async throws {
        let stub = StubTransport.answering("1.1.1.1")
        _ = try await client(stub, apiKey: "sk-test").lookup("1.1.1.1")

        // Bearer of the three schemes the API accepts: the other two put the key
        // in a query string, where it lands in access logs.
        await #expect(stub.authorizations == ["Bearer sk-test"])
    }

    @Test("no key means no Authorization header at all")
    func keylessRequestsCarryNoAuthorization() async throws {
        let stub = StubTransport.answering("1.1.1.1")
        _ = try await client(stub).lookup("1.1.1.1")

        await #expect(stub.authorizations == [nil])
    }

    // A key of blanks alone is no key, and the blanks around a key, a file's
    // newline among them, are no part of it. Through 4.8.0 "   " went out as
    // `Authorization: Bearer` and the blanks.
    @Test("a blank key sends no authorization, and a key is sent trimmed")
    func blankKeySendsNoAuthorization() async throws {
        for apiKey in ["   ", "\t", " \r\n "] {
            let stub = StubTransport.answering("1.1.1.1")
            _ = try await client(stub, apiKey: apiKey).lookup("1.1.1.1")
            await #expect(stub.authorizations == [nil], "apiKey \(apiKey.debugDescription)")
        }
        let stub = StubTransport.answering("1.1.1.1")
        _ = try await client(stub, apiKey: " sk-test\r\n").lookup("1.1.1.1")
        await #expect(stub.authorizations == ["Bearer sk-test"])
    }

    // HTTPTypes turned a control character into a space, so `k\u{01}ey` went out
    // as `Bearer k ey`, another key altogether.
    @Test("a key holding a control character is refused before anything is sent")
    func controlCharacterKeyIsRefused() async throws {
        for apiKey in ["sk\u{01}test", "sk-test\u{7F}", "sk\ttest", "sk-test\r\nX-Injected: 1"] {
            let stub = StubTransport.answering("1.1.1.1")
            let failure = await #expect(throws: VPNDetectionError.self) {
                try await client(stub, apiKey: apiKey, cache: nil).lookup("1.1.1.1")
            }
            #expect(try #require(failure).kind == .badRequest, "apiKey \(apiKey.debugDescription)")
            await #expect(stub.callCount == 0, "apiKey \(apiKey.debugDescription)")
        }
    }

    // A proxy's page, a cut-off or empty body, or an answer without the member
    // it requires is the server's fault: through 4.8.0 it came back `network`
    // with no status.
    @Test("a 2xx a call cannot read is a retried server error carrying its status")
    func unreadableAnswerIsRetriedServerError() async throws {
        let calls: [(String, String, @Sendable (VPNDetectionClient) async throws -> Void)] = [
            ("1.1.1.1", "{\"ip\":", { _ = try await $0.lookup("1.1.1.1") }),
            ("/api/v1/database/list", "{\"databases\":", { _ = try await $0.database.list() }),
        ]
        for (route, cutOff, call) in calls {
            for body in ["<html>gateway</html>", cutOff, "", "null", "[]", "{}"] {
                let stub = StubTransport([route: .init(body: Data(body.utf8))])
                let failure = await #expect(throws: VPNDetectionError.self) {
                    try await call(client(stub, apiKey: "key", cache: nil, retries: 2))
                }
                #expect(try #require(failure).kind == .serverError, "\(route) \(body.debugDescription)")
                #expect(try #require(failure).status == 200, "\(route) \(body.debugDescription)")
                await #expect(stub.callCount == 3, "\(route) \(body.debugDescription)")
            }
        }
    }

    // Through 6.4.2 the generated calls read only a 200, and refused a good answer
    // served under another 2xx.
    @Test("a good answer is the answer under any 2xx")
    func anyTwoHundredIsTheAnswer() async throws {
        let corpus = Corpus.shared
        let lookup = Data(#"{"ip":"1.1.1.1","is_vpn":false}"#.utf8)
        let metadata = Data(#"{"id":"vpn_ip_v1","updated":"2026-09-02","entries":1,"schema":{}}"#.utf8)
        let checksum = Data(
            #"{"id":"vpn_ip_v1","format":"csvgz","checksums":{"md5":"a","sha1":"b","sha256":"c","sha512":"d"}}"#.utf8,
        )
        let calls: [(String, Data, @Sendable (VPNDetectionClient) async throws -> Void)] = [
            ("1.1.1.1", lookup, { _ = try await $0.lookup("1.1.1.1") }),
            ("myip", lookup, { _ = try await $0.myIP() }),
            ("/api/v1/entitlement", corpus.vocabularyCase("entitlement-tier-unknown").answer.encoded,
                { _ = try await $0.myEntitlement() }),
            ("/api/v1/database/list", corpus.vocabularyCase("database-standing-unknown").answer.encoded,
                { _ = try await $0.database.list() }),
            ("/api/v1/database/metadata", metadata, { _ = try await $0.database.metadata(id: "vpn_ip_v1") }),
            ("/api/v1/database/checksum", checksum,
                { _ = try await $0.database.checksums(id: "vpn_ip_v1", format: .csvgz) }),
            ("/api/v1/database/downloads", corpus.vocabularyCase("download-outcome-unknown").answer.encoded,
                { _ = try await $0.database.downloads() }),
        ]
        for (route, body, call) in calls {
            for status in [201, 203, 206] {
                let stub = StubTransport([route: .init(status: status, body: body)])
                do {
                    try await call(client(stub, apiKey: "key", cache: nil, retries: 1))
                } catch {
                    Issue.record("\(route) \(status): \(error)")
                }
                await #expect(stub.callCount == 1, "\(route) \(status)")
            }
        }
    }

    @Test("a value it refuses in an answer carries that answer's 2xx status")
    func aRefusedValueCarriesItsStatus() async throws {
        let corpus = Corpus.shared
        let calls: [(String, Data, @Sendable (VPNDetectionClient) async throws -> Void)] = [
            ("1.1.1.1", Data(#"{"ip":"1.1.1.1","vpn":{"last_seen":"tomorrow"}}"#.utf8),
                { _ = try await $0.lookup("1.1.1.1") }),
            ("myip", Data(#"{"ip":"1.1.1.1","vpn":{"last_seen":"tomorrow"}}"#.utf8), { _ = try await $0.myIP() }),
            ("/api/v1/entitlement",
                corpus.vocabularyCase("entitlement-tier-unknown").answer.setting("plan.tier", to: .string("")).encoded,
                { _ = try await $0.myEntitlement() }),
            ("/api/v1/database/metadata", Data(#"{"id":"vpn_ip_v1","updated":"tomorrow","entries":1,"schema":{}}"#.utf8),
                { _ = try await $0.database.metadata(id: "vpn_ip_v1") }),
        ]
        for (route, body, call) in calls {
            for status in [200, 203] {
                let stub = StubTransport([route: .init(status: status, body: body)])
                let failure = await #expect(throws: VPNDetectionError.self, "\(route) \(status)") {
                    try await call(client(stub, apiKey: "key", cache: nil, retries: 1))
                }
                #expect(failure?.kind == .serverError, "\(route) \(status)")
                #expect(failure?.status == status, "\(route) \(status)")
                await #expect(stub.callCount == 2, "\(route) \(status)")
            }
        }
    }

    @Test("an address a batch answer leaves out carries that answer's 2xx status", arguments: [200, 203])
    func aLeftOutAddressCarriesItsStatus(_ status: Int) async throws {
        let empty: [String: Any] = ["results": [String: Any](), "errors": [String: Any]()]
        let stub = StubTransport(["batch": .json(empty, status: status)])

        let answers = try await client(stub, apiKey: "key", cache: nil, retries: 0).lookupBatch(["45.83.91.1"])

        guard case .failure(let failure)? = answers["45.83.91.1"] else {
            Issue.record("no failure")
            return
        }
        #expect(failure.kind == .serverError)
        #expect(failure.status == status)
    }

    @Test("an answer it cannot read is a retried server error carrying its 2xx status")
    func anotherTwoHundredCarriesItsStatus() async throws {
        let calls: [(String, @Sendable (VPNDetectionClient) async throws -> Void)] = [
            ("1.1.1.1", { _ = try await $0.lookup("1.1.1.1") }),
            ("myip", { _ = try await $0.myIP() }),
            ("/api/v1/entitlement", { _ = try await $0.myEntitlement() }),
            ("/api/v1/database/list", { _ = try await $0.database.list() }),
            ("/api/v1/database/metadata", { _ = try await $0.database.metadata(id: "vpn_ip_v1") }),
            ("/api/v1/database/checksum", { _ = try await $0.database.checksums(id: "vpn_ip_v1", format: .csvgz) }),
            ("/api/v1/database/downloads", { _ = try await $0.database.downloads() }),
        ]
        for (route, call) in calls {
            // No body, a proxy's page, and an answer holding a null.
            for (status, body) in [(204, nil), (203, "<html>gateway</html>"), (201, #"{"ip":null}"#)] {
                let stub = StubTransport([route: .init(status: status, body: body.map { Data($0.utf8) })])
                let failure = await #expect(throws: VPNDetectionError.self, "\(route) \(status)") {
                    try await call(client(stub, apiKey: "key", cache: nil, retries: 1))
                }
                #expect(failure?.kind == .serverError, "\(route) \(status)")
                #expect(failure?.status == status, "\(route) \(status)")
                await #expect(stub.callCount == 2, "\(route) \(status)")
            }
        }
    }

    // Through 5.1.0 the AS's country and RPKI status were read as optional, so
    // an answer without them came back as one.
    @Test("an AS without its country or RPKI status is a retried server error")
    func asnWithoutCountryOrRpkiStatusIsRetried() async throws {
        let asn: [String: Any] = [
            "asn": 9009, "name": "M247 Europe SRL", "domain": "m247global.com", "type": "hosting",
            "prefix": "146.70.116.0/24", "country": "RO", "rpki_status": "valid",
        ]
        func answer(_ asn: [String: Any], _ ip: String = "45.83.91.1") -> [String: Any] {
            ["ip": ip, "is_vpn": true, "asn": asn]
        }
        let served = try await client(StubTransport(["45.83.91.1": .json(answer(asn))])).lookup("45.83.91.1")
        #expect(served.asn?.country == "RO")
        #expect(served.asn?.rpkiStatus == "valid")

        for member in ["country", "rpki_status"] {
            var missing = asn
            missing.removeValue(forKey: member)
            var null = asn
            null[member] = NSNull()
            var number = asn
            number[member] = 1
            for (label, cut) in [("without \(member)", missing), ("\(member) of null", null), ("\(member) of 1", number)] {
                let stub = StubTransport(["45.83.91.1": .json(answer(cut))])
                let failure = await #expect(throws: VPNDetectionError.self, "\(label)") {
                    try await client(stub, cache: nil, retries: 2).lookup("45.83.91.1")
                }
                #expect(failure?.kind == .serverError, "\(label)")
                #expect(failure?.status == 200, "\(label)")
                await #expect(stub.callCount == 3, "\(label)")

                let entries = ["45.83.91.1": answer(cut), "45.83.91.2": answer(asn, "45.83.91.2")]
                let batch = StubTransport(["batch": .json(["results": entries, "errors": [:]])])
                let results = try await client(batch, cache: nil, retries: 2)
                    .lookupBatch(["45.83.91.1", "45.83.91.2"])
                guard case .failure(let error) = results["45.83.91.1"], case .success = results["45.83.91.2"] else {
                    Issue.record("\(label): the batch entry came back as an answer, or the good one beside it failed")
                    continue
                }
                #expect(error.kind == .serverError, "\(label): batch")
                await #expect(batch.callCount == 1, "\(label): batch")
            }
        }
    }

    // Through 4.8.0 an empty `error` hid the `rc` beside it, and an empty `rc`
    // alone was the message.
    @Test("an empty message in the envelope gives way to the other member, then the status")
    func emptyEnvelopeMessageGivesWay() async throws {
        let cases: [([String: Any], String)] = [
            (["error": "", "rc": "QUOTA_EXCEEDED"], "QUOTA_EXCEEDED"),
            (["rc": ""], "request failed with status 403"),
            (["error": ""], "request failed with status 403"),
        ]
        for (envelope, message) in cases {
            let stub = StubTransport(["/api/v1/database/list": .json(envelope, status: 403)])
            let failure = await #expect(throws: VPNDetectionError.self) {
                try await client(stub, apiKey: "key").database.list()
            }
            #expect(try #require(failure).message == message, "\(envelope)")
        }
    }

    // Digits, or one of RFC 9110's three date forms in GMT. Through 4.8.0 `Int`
    // took a sign, and `DateFormatter` read one form only, in any zone it could
    // name.
    @Test("a Retry-After is digits or an HTTP date in GMT, and nothing else")
    func retryAfterIsDigitsOrAnHttpDate() throws {
        let at = Date().addingTimeInterval(60)
        func format(_ pattern: String) -> String {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(identifier: "GMT")
            formatter.dateFormat = pattern
            return formatter.string(from: at)
        }
        let imf = format("EEE, dd MMM yyyy HH:mm:ss")
        for value in ["0", "120", " 7 ", "\(imf) GMT", format("EEEE, dd-MMM-yy HH:mm:ss 'GMT'"),
                      format("EEE MMM d HH:mm:ss yyyy").replacingOccurrences(of: #"^(\w{3} \w{3}) (\d) "#,
                                                                              with: "$1  $2 ", options: .regularExpression)] {
            #expect(parseRetryAfter(value) != nil, "\(value.debugDescription) is a wait")
        }
        let next = Calendar(identifier: .gregorian).component(.year, from: at) + 1
        for value in ["\(imf) +0000", "\(imf) +0500", "\(imf) PST", "\(imf) gmt", "Xyz, 01 Jan \(next) 08:49:37 GMT",
                      "Tue, 31 Nov \(next) 08:49:37 GMT", "Fri, 01 Jan \(next) 25:00:00 GMT", "2026-10-11T06:00:00Z",
                      "1.5", "+1", "-1", "0x10", "1_0", "1e3", "tomorrow", ""] {
            #expect(parseRetryAfter(value) == nil, "\(value.debugDescription) is no wait")
        }
        let wait = try #require(parseRetryAfter("\(imf) GMT"))
        #expect(wait >= .seconds(55) && wait <= .seconds(61))
        #expect(parseRetryAfter("Sun, 06 Nov 1994 08:49:37 GMT") == .zero)
    }

    @Test("caching can be turned off")
    func cachingCanBeTurnedOff() async throws {
        let stub = StubTransport.answering("1.1.1.1")
        let client = client(stub, cache: nil)

        for _ in 0..<2 {
            _ = try await client.lookup("1.1.1.1")
        }
        await #expect(stub.callCount == 2)
    }

    @Test("a cached answer lapses when its ttl does")
    func cacheEntriesExpire() async throws {
        let stub = StubTransport.answering("1.1.1.1")
        let client = client(stub, cache: CacheOptions(maxEntries: 10, ttl: .milliseconds(50)))

        _ = try await client.lookup("1.1.1.1")
        try await Task.sleep(for: .milliseconds(120))
        _ = try await client.lookup("1.1.1.1")

        await #expect(stub.callCount == 2)
    }

    @Test("the cache evicts the least recently used entry")
    func cacheEvictsLeastRecentlyUsed() async throws {
        let addresses = ["1.1.1.1", "8.8.8.8", "9.9.9.9"]
        let stub = StubTransport(StubTransport.answers(for: addresses))
        let client = client(stub, cache: CacheOptions(maxEntries: 2, ttl: .seconds(60)))

        _ = try await client.lookup("1.1.1.1")
        _ = try await client.lookup("8.8.8.8")
        _ = try await client.lookup("1.1.1.1")
        _ = try await client.lookup("9.9.9.9")
        // 8.8.8.8 is the oldest touch, so it is the one that went.
        _ = try await client.lookup("1.1.1.1")
        _ = try await client.lookup("8.8.8.8")

        await #expect(stub.callCount == 4)
    }

    // Swift has `??`, so the absent-versus-false distinction needs no helper
    // reader the way Go and Java do. This pins the ergonomics the README teaches.
    @Test("an absent flag coalesces to false without losing the distinction")
    func absentFlagCoalescesWithNilCheck() async throws {
        let stub = StubTransport(["1.1.1.1": .json(["ip": "1.1.1.1", "is_vpn": false])])
        let free = try await client(stub).lookup("1.1.1.1")

        #expect(free.isHosting == nil, "an answer without is_hosting leaves it nil")
        #expect((free.isHosting ?? false) == false)

        let served = StubTransport([
            "8.8.4.4": .json(["ip": "8.8.4.4", "is_vpn": false, "is_hosting": false]),
        ])
        let max = try await client(served).lookup("8.8.4.4")
        #expect(max.isHosting == false, "a served false is not the same as absent")
        #expect(max.isHosting != nil)
    }

    @Test("the checksum endpoint answers the whole digest set")
    func checksumsReturnsEveryDigest() async throws {
        let stub = StubTransport([
            "/api/v1/database/checksum": .json([
                "id": "vpn_ip_extended_v1",
                "format": "mmdb",
                "checksums": [
                    "md5": "d41d8", "sha1": "da39a", "sha256": "e3b0c", "sha512": "cf83e",
                ],
            ])
        ])
        let client = client(stub, apiKey: "key")

        let checksums = try await client.database.checksums(
            id: "vpn_ip_extended_v1", format: .mmdb,
        )

        // Nested under `checksums`, not at the top level, and all four come back.
        #expect(checksums.sha256 == "e3b0c")
        #expect(checksums.md5 == "d41d8")
        #expect(checksums.sha1 == "da39a")
        #expect(checksums.sha512 == "cf83e")
    }

    @Test("database metadata unwraps schema, sample and size")
    func metadataUnwrapsItsNestedMaps() async throws {
        let stub = StubTransport([
            "/api/v1/database/metadata": .json([
                "id": "vpn_ip_extended_v1",
                "update_freq": "daily",
                "updated": "2026-09-02",
                "entries": 1234,
                "schema": ["csvgz": [["name": "ip", "type": "varchar", "description": "the range"]]],
                "sample": ["csvgz": [["ip": "45.83.91.0/24", "hits": 42, "ok": true]]],
                // Beyond Int32. `Int` is 32-bit on watchOS's arm64_32, which
                // Package.swift claims to support, so a published file larger
                // than ~2.1 GB would have truncated silently there.
                "size": ["csvgz": 5_733_061_000],
            ])
        ])

        let metadata = try await client(stub, apiKey: "key").database.metadata(
            id: "vpn_ip_extended_v1",
        )

        #expect(metadata.entries == 1234)
        #expect(metadata.updated == "2026-09-02")
        #expect(metadata.schema["csvgz"]?.first?.name == "ip")
        #expect(metadata.schema["csvgz"]?.first?.type == "varchar")
        #expect(metadata.sample["csvgz"]?.first?["ip"] == .string("45.83.91.0/24"))
        #expect(metadata.sample["csvgz"]?.first?["hits"]?.intValue == 42)
        #expect(metadata.sample["csvgz"]?.first?["ok"] == .bool(true))
        #expect(metadata.size["csvgz"] == 5_733_061_000)
    }

    // The license is held against the FAMILY, and the IDs a download takes hang
    // off `versions`. A listing that stopped at the family would leave a caller
    // with nothing to pass to `download`.
    @Test("the licensed database list carries each family's versions and license term")
    func listCarriesVersionsAndTerm() async throws {
        let stub = StubTransport([
            "/api/v1/database/list": .json([
                "databases": [[
                    "base": "vpn_ip",
                    "name": "VPN IP",
                    "summary": "vpn_ip rows",
                    "license_type": "standard",
                    "starts": "2026-01-01T00:00:00.000Z",
                    "expires": nil,
                    "renews_at": nil,
                    "notice_due_at": nil,
                    "in_term": true,
                    "standing": "licensed",
                    "open": false,
                    "versions": [[
                        "id": "vpn_ip_extended_v1",
                        "version": 1,
                        "formats": [
                            ["format": "mmdb", "bytes": 42], ["format": "csvgz", "bytes": nil],
                        ],
                        "sample_formats": ["csvgz"],
                    ]],
                ]]
            ])
        ])

        let databases = try await client(stub, apiKey: "key").database.list()

        #expect(databases.count == 1)
        #expect(databases[0].base == "vpn_ip")
        #expect(databases[0].licenseType == .standard)
        #expect(databases[0].standing == .licensed)
        #expect(databases[0].inTerm)
        #expect(databases[0].open == false)
        let version = try #require(databases[0].versions.first)
        #expect(version.id == "vpn_ip_extended_v1")
        #expect(version.version == 1)
        #expect(version.formats.map(\.format) == [.mmdb, .csvgz])
        #expect(version.formats[1].bytes == nil, "an unpublished format has no size")
        #expect(version.sampleFormats == [.csvgz])
    }

    // The runtime's stock transcoders each reject what the other accepts, and
    // the API serves the fractional form, so a strict client decodes the whole
    // listing as a corrupt-date failure.
    @Test("a license date decodes with or without fractional seconds")
    func licenseDatesDecodeEitherWay() async throws {
        let stub = StubTransport([
            "/api/v1/database/list": .json([
                "databases": [
                    family("vpn_ip", starts: "2026-09-04T07:49:45.118Z"),
                    family("cdn_ip", starts: "2026-09-04T07:49:45Z"),
                ]
            ])
        ])

        let databases = try await client(stub, apiKey: "key").database.list()

        #expect(databases.count == 2)
        for database in databases {
            #expect(database.starts != nil, "\(database.base) lost its start date")
        }
        #expect(databases[0].starts == databases[1].starts?.addingTimeInterval(0.118))
    }

    @Test("a 404 from a bad dataset ID is not retried")
    func unknownDatasetIsNotRetried() async throws {
        let stub = StubTransport([
            "/api/v1/database/metadata": .json(["rc": "NOT_FOUND"], status: 404)
        ])
        let client = client(stub, apiKey: "key", retries: 3)

        let failure = await #expect(throws: VPNDetectionError.self) {
            try await client.database.metadata(id: "nope")
        }
        #expect(try #require(failure).kind == .badRequest)
        #expect(try #require(failure).isRetryable == false)
        await #expect(stub.callCount == 1)
    }

    @Test("an unusable option is rejected rather than silently clamped")
    func optionsAreValidated() {
        // A zero concurrency would deadlock a batch and a negative retry count
        // is meaningless, so both trap rather than being quietly repaired.
        #expect(VPNDetectionClient.Options().concurrency == 8)
        #expect(VPNDetectionClient.Options().retries == 2)
        #expect(VPNDetectionClient.Options().timeout == .seconds(30))
        #expect(VPNDetectionClient.Options().cache?.maxEntries == 10_000)
        #expect(VPNDetectionClient.Options().cache?.ttl == .seconds(3600))
        #expect(VPNDetectionClient.Options().baseURL == VPNDetectionClient.defaultBaseURL)
    }

    // The transport appends the request path to whatever path the base URL
    // carries, so a trailing slash asks for `//api/v1/...`. The server answers
    // that with a `301` the default transport refuses to follow, so every call
    // fails. Only a real origin shows it: a stub is handed the base URL and the
    // path separately and never joins them.
    @Test("a trailing slash on the base URL is dropped", arguments: ["/", "//", "///"])
    func aTrailingSlashIsDropped(_ suffix: String) async throws {
        let api = try await TestOrigin.start { _ in .listing }
        defer { Task { try? await api.stop() } }

        let client = VPNDetectionClient(
            options: .init(
                apiKey: "key", baseURL: URL(string: "http://127.0.0.1:\(api.port)\(suffix)")!,
            ),
        )
        let databases = try await client.database.list()

        #expect(databases.isEmpty)
        #expect(api.receivedPaths == ["/api/v1/database/list"])
    }
}

/// The download endpoint answers `302` to object storage, and following it would
/// read a dataset that runs to gigabytes into memory. Both halves are asserted
/// against real local origins, because a stub cannot follow anything.
@Suite("Download redirect")
struct DownloadRedirectTests {
    @Test("the redirect is returned, and storage is never contacted")
    func redirectIsNotFollowed() async throws {
        let storage = try await TestOrigin.start { _ in .neverEndingGigabyte }
        let location = "http://127.0.0.1:\(storage.port)/vpn_ip_extended_v1.mmdb?signature=abc"
        let api = try await TestOrigin.start { _ in .redirect(to: location) }
        defer {
            Task { try? await storage.stop() }
            Task { try? await api.stop() }
        }

        let client = VPNDetectionClient(
            options: .init(apiKey: "key", baseURL: URL(string: "http://127.0.0.1:\(api.port)")!),
        )
        let url = try await client.database.downloadURL(id: "vpn_ip_extended_v1", format: .mmdb)

        #expect(url.absoluteString == location)
        #expect(api.receivedPaths.count == 1)
        #expect(
            storage.receivedPaths.isEmpty,
            "the transport followed the redirect and is holding the dataset",
        )
    }

    // The generated client percent-decodes `Location`, so a signed value holding
    // `%26` came back as a second parameter, `%2B` as a `+` that object storage
    // reads as a space, and `%2F` in the key as a path separator.
    @Test("the link keeps every escape the server sent, through to the transfer")
    func linkKeepsItsEscapes() async throws {
        let storage = try await TestOrigin.start { _ in
            .init(status: .ok, headers: [("Content-Length", "5")], body: Array("hello".utf8))
        }
        let path = "/dl/a%2Fb.csv.gz?sig=a%2Bb%26c%3Dd&cd=attachment%3B%20filename%3D%22x%22&p=100%25"
        let location = "http://127.0.0.1:\(storage.port)\(path)"
        let api = try await TestOrigin.start { _ in .redirect(to: location) }
        defer {
            Task { try? await storage.stop() }
            Task { try? await api.stop() }
        }

        let client = VPNDetectionClient(
            options: .init(apiKey: "key", baseURL: URL(string: "http://127.0.0.1:\(api.port)")!),
        )
        let url = try await client.database.downloadURL(id: "cdn_ip_v1", format: .csvgz, build: "20261105.0t53s5")
        let bytes = try await client.database.downloadBytes("cdn_ip_v1", format: .csvgz)

        #expect(url.absoluteString == location)
        #expect(bytes == Data("hello".utf8))
        #expect(storage.receivedPaths == [path])
    }

    @Test("a transport that does follow redirects is refused before the body is read")
    func aFollowingTransportIsRefused() async throws {
        let storage = try await TestOrigin.start { _ in .neverEndingGigabyte }
        let location = "http://127.0.0.1:\(storage.port)/vpn_ip_extended_v1.mmdb"
        let api = try await TestOrigin.start { _ in .redirect(to: location) }
        let follower = HTTPClient(
            eventLoopGroupProvider: .singleton,
            configuration: .init(redirectConfiguration: .follow(max: 5, allowCycles: false)),
        )
        defer {
            Task { try? await follower.shutdown() }
            Task { try? await storage.stop() }
            Task { try? await api.stop() }
        }

        let client = VPNDetectionClient(
            options: .init(
                apiKey: "key",
                baseURL: URL(string: "http://127.0.0.1:\(api.port)")!,
                retries: 0,
                transport: AsyncHTTPClientTransport(configuration: .init(client: follower)),
            ),
        )

        let started = ContinuousClock.now
        let failure = await #expect(throws: VPNDetectionError.self) {
            try await client.database.downloadURL(id: "vpn_ip_extended_v1", format: .mmdb)
        }
        let elapsed = ContinuousClock.now - started

        #expect(try #require(failure).status == 200)
        // Storage was reached, so the guard is what stopped the transfer rather
        // than the redirect never happening.
        #expect(storage.receivedPaths.count == 1)
        #expect(elapsed < .seconds(5), "the promised gigabyte was being read")
    }
}

/// The streaming transfer, against real local origins for the same reason: the
/// second request goes to object storage rather than to the API, and what it
/// must NOT carry is a header.
@Suite("Download transfer")
struct DownloadTransferTests {
    struct SinkStopped: Error {}

    static let payload: [UInt8] = Array("a small dataset, gzipped in real life".utf8)

    @Test("a download lands intact, and the key never reaches object storage")
    func downloadWritesTheFileAndWithholdsTheKey() async throws {
        let origins = try await Origins.start(.file(Self.payload))
        defer { origins.stop() }
        let directory = try scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let destination = directory.appendingPathComponent("cdn_ip_v1.csv.gz")

        let written = try await origins.client.database.download(
            "cdn_ip_v1", format: .csvgz, to: destination,
        )

        #expect(written == Self.payload.count)
        let landed = try Data(contentsOf: destination)
        #expect([UInt8](landed) == Self.payload)
        #expect(landed.count == written, "the file is not the length the method reported")
        #expect(
            FileManager.default.fileExists(atPath: destination.path + ".part") == false,
            "the .part file outlived a successful transfer",
        )
        #expect(origins.api.receivedAuthorizations == ["Bearer key"])
        #expect(
            origins.storage.receivedAuthorizations == [nil],
            "the API key was presented to object storage",
        )
    }

    @Test("each call asks for the build it is given, and none without one")
    func eachCallAsksForItsBuild() async throws {
        let origins = try await Origins.start(.file(Self.payload))
        defer { origins.stop() }
        let directory = try scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let build = "20261105.0t53s5"

        _ = try await origins.client.database.downloadURL(id: "cdn_ip_v1", format: .csvgz)
        _ = try await origins.client.database.downloadURL(id: "cdn_ip_v1", format: .csvgz, build: build)
        _ = try await origins.client.database.download(
            "cdn_ip_v1", format: .csvgz, to: directory.appendingPathComponent("build.csv.gz"), build: build,
        )
        _ = try await origins.client.database.downloadBytes("cdn_ip_v1", format: .csvgz, build: build)

        let live = "/api/v1/database/download?id=cdn_ip_v1&format=csvgz"
        #expect(origins.api.receivedPaths == [live] + Array(repeating: "\(live)&build=\(build)", count: 3))
    }

    // Foundation parses any run of digits as a port, and one past 65535 ended the
    // process when the file was asked for.
    @Test(
        "a link to a port that does not exist is a retried server error",
        arguments: ["65536", "99999", "99999999999999999999"],
    )
    func aLinkToNoPortIsRefused(port: String) async throws {
        let api = try await TestOrigin.start { _ in
            .redirect(to: "http://127.0.0.1:\(port)/cdn_ip_v1.csv.gz?signature=abc")
        }
        defer { Task { try? await api.stop() } }
        let client = VPNDetectionClient(
            options: .init(apiKey: "key", baseURL: URL(string: "http://127.0.0.1:\(api.port)")!, retries: 1),
        )
        let calls: [() async throws -> Void] = [
            { _ = try await client.database.downloadBytes("cdn_ip_v1", format: .csvgz) },
            { _ = try await client.database.downloadURL(id: "cdn_ip_v1", format: .csvgz) },
        ]

        for (index, call) in calls.enumerated() {
            let failure = await #expect(throws: VPNDetectionError.self) { try await call() }

            #expect(failure?.kind == .serverError)
            #expect(failure?.status == 302)
            #expect(failure?.isRetryable == true)
            #expect(api.receivedPaths.count == 2 * (index + 1), "each call mints a link twice")
        }
    }

    @Test("a link to the last port there is is handed back")
    func theLastPortIsTaken() async throws {
        let location = "http://127.0.0.1:65535/cdn_ip_v1.csv.gz?signature=abc"
        let api = try await TestOrigin.start { _ in .redirect(to: location) }
        defer { Task { try? await api.stop() } }
        let client = VPNDetectionClient(
            options: .init(apiKey: "key", baseURL: URL(string: "http://127.0.0.1:\(api.port)")!),
        )

        let url = try await client.database.downloadURL(id: "cdn_ip_v1", format: .csvgz)

        #expect(url.absoluteString == location)
    }

    // A pruned build is gone for good, so asking again cannot help.
    @Test("a build no longer kept is a badRequest with its 410, sent once")
    func aBuildNoLongerKeptIsSentOnce() async throws {
        let api = try await TestOrigin.start { _ in
            TestOrigin.Answer(
                status: .gone,
                headers: [("Content-Type", "application/json")],
                body: Array(#"{"rc":"BUILD_GONE"}"#.utf8),
            )
        }
        defer { Task { try? await api.stop() } }
        let client = VPNDetectionClient(
            options: .init(apiKey: "key", baseURL: URL(string: "http://127.0.0.1:\(api.port)")!, retries: 3),
        )

        let failure = await #expect(throws: VPNDetectionError.self) {
            try await client.database.downloadBytes("cdn_ip_v1", format: .csvgz, build: "20261029.abc123")
        }

        #expect(try #require(failure).kind == .badRequest)
        #expect(try #require(failure).status == 410)
        #expect(api.receivedPaths.count == 1)
    }

    @Test("a move into place that fails leaves the file that was there")
    func aFailedMoveKeepsTheOldFile() async throws {
        let directory = try scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let destination = directory.appendingPathComponent("cdn_ip_v1.csv.gz")
        try Data("old".utf8).write(to: destination)
        let part = destination.appendingPathExtension("part")
        // With the `.part` gone before the transfer ends, there is nothing to move.
        let storage = FileStorage { try FileManager.default.removeItem(at: part) }
        let client = VPNDetectionClient(options: .init(apiKey: "key", retries: 0, transport: storage))

        await #expect(throws: (any Error).self) {
            try await client.database.download("cdn_ip_v1", format: .csvgz, to: destination)
        }

        #expect(try Data(contentsOf: destination) == Data("old".utf8))
    }

    @Test("a directory where the file should go is refused, and keeps what it holds")
    func aDirectoryAtTheDestinationIsKept() async throws {
        let directory = try scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let destination = directory.appendingPathComponent("databases")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let kept = destination.appendingPathComponent("kept")
        try Data("old".utf8).write(to: kept)
        let client = VPNDetectionClient(options: .init(apiKey: "key", transport: FileStorage()))

        await #expect(throws: (any Error).self) {
            try await client.database.download("cdn_ip_v1", format: .csvgz, to: destination)
        }

        #expect(try Data(contentsOf: kept) == Data("old".utf8))
        #expect(FileManager.default.fileExists(atPath: destination.path + ".part") == false)
    }

    // Removing the old file and then moving the new one in leaves a moment with
    // neither, which a reader on another thread lands in.
    @Test("there is never a moment without a file while it is replaced")
    func theFileIsNeverMissingWhileReplaced() async throws {
        let directory = try scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let destination = directory.appendingPathComponent("cdn_ip_v1.csv.gz")
        try Data("old".utf8).write(to: destination)
        let client = VPNDetectionClient(options: .init(apiKey: "key", transport: FileStorage()))
        let watch = PathWatch(destination.path)
        while watch.seen.looks == 0 {
            await Task.yield()
        }

        for _ in 0..<200 {
            _ = try await client.database.download("cdn_ip_v1", format: .csvgz, to: destination)
        }
        let seen = watch.stop()

        #expect(seen.misses == 0, "\(seen.misses) of \(seen.looks) looks found no file")
        #expect(try Data(contentsOf: destination) == Data("new".utf8))
    }

    @Test("downloadBytes hands back the same bytes")
    func downloadBytesMatchesTheFile() async throws {
        let origins = try await Origins.start(.file(Self.payload))
        defer { origins.stop() }

        let bytes = try await origins.client.database.downloadBytes("cdn_ip_v1", format: .csvgz)

        #expect([UInt8](bytes) == Self.payload)
    }

    // The attempt's deadline has to end at the response head, or it would abandon
    // any dataset that takes longer to move than a lookup may take.
    @Test("a slow transfer is not cut off by the client's timeout", .timeLimit(.minutes(1)))
    func aSlowTransferOutlivesTheTimeout() async throws {
        let origins = try await Origins.start(.trickled(Self.payload), timeout: .milliseconds(300))
        defer { origins.stop() }

        let started = ContinuousClock.now
        let bytes = try await origins.client.database.downloadBytes("cdn_ip_v1", format: .csvgz)

        #expect([UInt8](bytes) == Self.payload)
        #expect(ContinuousClock.now - started > .milliseconds(300), "the transfer was not slow")
    }

    // Writing straight to the destination passes every other case here, because
    // a refusal fails before any file exists. Only a death mid-body produces the
    // truncated file that would otherwise read as a whole dataset.
    @Test("a transfer that dies leaves neither a partial nor a whole file")
    func aDeadTransferLeavesNothingBehind() async throws {
        let origins = try await Origins.start(.truncated(promising: 4096, writing: 16))
        defer { origins.stop() }
        let directory = try scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let destination = directory.appendingPathComponent("cdn_ip_v1.csv.gz")

        await #expect(throws: (any Error).self) {
            try await origins.client.database.download("cdn_ip_v1", format: .csvgz, to: destination)
        }

        let manager = FileManager.default
        #expect(manager.fileExists(atPath: destination.path) == false)
        #expect(manager.fileExists(atPath: destination.path + ".part") == false)
    }

    // The sink sees bytes while the body is still arriving, so nothing collected
    // the dataset first. A buffering implementation waits for a gigabyte that
    // never comes.
    // The time limit is what makes a buffering implementation FAIL rather than
    // hang: collecting first waits on a gigabyte the origin never sends.
    @Test("the sink is fed while the body is still arriving", .timeLimit(.minutes(1)))
    func theSinkSeesBytesBeforeTheBodyEnds() async throws {
        let origins = try await Origins.start(.neverEndingGigabyte)
        defer { origins.stop() }

        let started = ContinuousClock.now
        await #expect(throws: SinkStopped.self) {
            try await origins.client.database.download("cdn_ip_v1", format: .csvgz) { chunk in
                #expect(chunk.isEmpty == false)
                throw SinkStopped()
            }
        }
        let elapsed = ContinuousClock.now - started

        #expect(elapsed < .seconds(5), "the promised gigabyte was being collected first")
    }

    private func scratchDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("vpndetection-download-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    /// An API that redirects and a storage host that answers, plus a client
    /// pointed at the first.
    struct Origins {
        let api: TestOrigin
        let storage: TestOrigin
        let client: VPNDetectionClient

        static func start(
            _ answer: TestOrigin.Answer, timeout: Duration = .seconds(30),
        ) async throws -> Origins {
            let storage = try await TestOrigin.start { _ in answer }
            let location = "http://127.0.0.1:\(storage.port)/cdn_ip_v1.csv.gz?signature=abc"
            let api = try await TestOrigin.start { _ in .redirect(to: location) }
            return Origins(
                api: api,
                storage: storage,
                client: VPNDetectionClient(
                    options: .init(
                        apiKey: "key",
                        baseURL: URL(string: "http://127.0.0.1:\(api.port)")!,
                        retries: 0,
                        timeout: timeout,
                    ),
                ),
            )
        }

        func stop() {
            Task { try? await storage.stop() }
            Task { try? await api.stop() }
        }
    }
}

/// An API that redirects and a storage host that answers `new`, in one transport,
/// with a step run while the file is being fetched.
struct FileStorage: ClientTransport {
    var whileFetching: @Sendable () throws -> Void = {}

    func send(
        _ request: HTTPRequest, body: HTTPBody?, baseURL: URL, operationID: String,
    ) async throws -> (HTTPResponse, HTTPBody?) {
        if operationID == "downloadDatabase" {
            var response = HTTPResponse(status: .found)
            response.headerFields[.location] = "https://storage.example.test/cdn_ip_v1.csv.gz"
            return (response, nil)
        }
        try whileFetching()
        return (HTTPResponse(status: .ok), HTTPBody("new"))
    }
}

/// Looks for a file from a thread of its own until stopped, and counts the looks
/// that found none.
final class PathWatch: @unchecked Sendable {
    private let lock = NSLock()
    private let done = DispatchSemaphore(value: 0)
    private var running = true
    private var counts = (looks: 0, misses: 0)

    init(_ path: String) {
        Thread.detachNewThread { [self] in
            while lock.withLock({ running }) {
                let found = FileManager.default.fileExists(atPath: path)
                lock.withLock {
                    counts.looks += 1
                    counts.misses += found ? 0 : 1
                }
            }
            done.signal()
        }
    }

    var seen: (looks: Int, misses: Int) { lock.withLock { counts } }

    func stop() -> (looks: Int, misses: Int) {
        lock.withLock { running = false }
        done.wait()
        return seen
    }
}

extension ClientTests {
    func family(_ base: String, starts: String) -> [String: Any] {
        [
            "base": base,
            "name": base,
            "summary": "\(base) rows",
            "license_type": "standard",
            "in_term": true,
            "standing": "licensed",
            "open": false,
            "starts": starts,
            "versions": [["id": "\(base)_v1", "version": 1, "formats": []]],
        ]
    }

    func client(
        _ transport: StubTransport,
        apiKey: String? = nil,
        cache: CacheOptions? = CacheOptions(),
        concurrency: Int = 8,
        retries: Int = 2,
    ) -> VPNDetectionClient {
        VPNDetectionClient(
            options: .init(
                apiKey: apiKey, cache: cache, concurrency: concurrency,
                retries: retries, transport: transport,
            ),
        )
    }
    nonisolated(unsafe) static let entitlementBody: [String: Any] = [
        "org_id": "85bb51e4-2eb6-4a31-8e4d-02ba8b98fe61",
        "apikey": [
            "id": "0ab424cc-7619-4dad-b027-afacdc2cedb0",
            "expires": NSNull(),
            "allowed_cidrs": [String](),
        ],
        "plan": ["key": "max", "name": "Max", "tier": "max"],
        "usage": [
            "requests": 580,
            "quota": 5_000_000,
            "hard_limit": NSNull(),
            "window_start": "2026-09-04T07:00:00Z",
            "window_end": "2026-10-04T07:00:00Z",
        ],
    ]

    @Test("myIP classifies the calling address")
    func myIPClassifiesTheCallingAddress() async throws {
        let stub = StubTransport(["myip": .json(["ip": "45.83.91.1", "is_vpn": true])])
        let client = client(stub)

        let result = try await client.myIP()

        #expect(result.ip == "45.83.91.1")
        #expect(result.isVpn == true)
    }

    // The cache is keyed by address, and which address this is IS the question:
    // a machine that moves between networks would otherwise be told where it
    // used to be.
    @Test("myIP is not cached")
    func myIPIsNotCached() async throws {
        let stub = StubTransport(["myip": .json(["ip": "45.83.91.1", "is_vpn": true])])
        let client = client(stub)

        _ = try await client.myIP()
        _ = try await client.myIP()

        await #expect(stub.callCount == 2)
    }

    @Test("myEntitlement reports the plan and the usage")
    func myEntitlementReportsThePlanAndTheUsage() async throws {
        let stub = StubTransport(["/api/v1/entitlement": .json(Self.entitlementBody)])
        let client = client(stub)

        let ent = try await client.myEntitlement()

        #expect(ent.plan.key == "max")
        #expect(ent.plan.name == "Max")
        #expect(ent.plan.tier == .max)
        #expect(ent.usage.requests == 580)
        #expect(ent.usage.quota == 5_000_000)
        // nil means NEVER stop, which is not the same as a limit of zero.
        #expect(ent.usage.hardLimit == nil)
        #expect(ent.apikey.allowedCIDRs.isEmpty)
        #expect(ent.apikey.expires == nil)
    }

    // The whole point is what has been spent.
    @Test("myEntitlement is not cached")
    func myEntitlementIsNotCached() async throws {
        let stub = StubTransport(["/api/v1/entitlement": .json(Self.entitlementBody)])
        let client = client(stub)

        _ = try await client.myEntitlement()
        _ = try await client.myEntitlement()

        await #expect(stub.callCount == 2)
    }

    // Unlike a lookup there is no useful unauthenticated answer.
    @Test("myEntitlement surfaces an unauthorized key")
    func myEntitlementSurfacesAnUnauthorizedKey() async throws {
        let stub = StubTransport(
            ["/api/v1/entitlement": .json(["error": "invalid API key"], status: 401)],
        )
        let client = client(stub, retries: 0)

        await #expect(throws: VPNDetectionError.self) {
            _ = try await client.myEntitlement()
        }
    }

}
