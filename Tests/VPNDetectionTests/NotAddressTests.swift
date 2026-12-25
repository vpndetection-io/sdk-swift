import Testing

@testable import VPNDetection

/// The address is the request's path, so text that is none would be another call:
/// `lookup` refuses it with nothing sent.
@Suite("Text that is no address")
struct NotAddressTests {
    let corpus = Corpus.shared

    @Test("lookup refuses each of the corpus's notAddresses, with nothing sent")
    func lookupRefusesThem() async throws {
        let expect = corpus.notAddresses.expect
        for text in corpus.notAddresses.texts {
            let stub = StubTransport.answering(text)
            let client = VPNDetectionClient(options: .init(transport: stub))

            for agent in [nil, "Mozilla/5.0"] {
                let failure = await #expect(throws: VPNDetectionError.self, "\(text.debugDescription)") {
                    try await client.lookup(text, userAgent: agent)
                }

                #expect(failure?.kind.rawValue == expect.kind, "\(text.debugDescription)")
                #expect(failure?.isRetryable == expect.retryable, "\(text.debugDescription)")
                #expect(failure?.status == nil, "\(text.debugDescription)")
                // The whole message, so none of the text is in it.
                #expect(failure?.message == expect.message, "\(text.debugDescription)")
            }
            await #expect(stub.callCount == expect.requests, "\(text.debugDescription)")
        }
    }

    @Test("an address in every spelling the API takes is still sent or answered")
    func addressesAreStillTaken() async throws {
        let texts = corpus.ipv6Spellings.flatMap(\.ips) + corpus.ipv4Mapped.map(\.ip) + [
            "1.0.0.0", "8.8.8.0", "100.128.0.0", "223.255.255.255", "2606:4700:4700::1.2.3.4",
            "2606:4700:4700::1111%eth0", "::ffff:8.8.8.8%eth0", "2606:2:3:4:5:6:7::",
        ]
        for text in texts {
            let sent = carriedAddress(text)
            let stub = StubTransport.answering(sent)
            let client = VPNDetectionClient(options: .init(transport: stub))

            _ = try await client.lookup(text)

            await #expect(stub.calls == (isBogon(text) ? [] : [sent]), "\(text)")
        }
    }

    @Test("a batch still sends such an entry, and its error comes back under it")
    func aBatchStillSendsThem() async throws {
        let stub = StubTransport.answering("8.8.8.8")
        let client = VPNDetectionClient(options: .init(transport: stub))

        let results = try await client.lookupBatch(["8.8.8.8", "example.com"])

        await #expect(stub.batchIps == ["8.8.8.8", "example.com"])
        let failure = #expect(throws: VPNDetectionError.self) { try results["example.com"]?.get() }
        #expect(failure?.kind == .badRequest)
        #expect(failure?.status == 400)
    }
}
