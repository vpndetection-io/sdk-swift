import Foundation
import NIOHTTP1
import Testing

@testable import VPNDetection

// A `429` without `Retry-After` is a lookup with no key past its address's
// quota, and the batch's whole call. Sent again before the quota resets it is
// refused again, so it is sent once, however many retries the client has, and
// reaches the caller as `quotaExceeded` carrying the API's own message. Each
// case is a real socket counting what reaches it.
@Suite("A 429 without Retry-After")
struct KeylessDayTests {
    static let message = "this address's quota without an API key is used until it resets; a free key answers on: https://app.vpndetection.io/auth/signup?utm_source=api&utm_medium=referral&utm_campaign=keyless-limit"

    enum Call: String, CaseIterable, Sendable {
        case lookup, myIP, batch
    }

    @Test("is sent once and kept as a spent quota with the API's message", arguments: Call.allCases)
    func isSentOnceAndKept(_ call: Call) async throws {
        let origin = try await TestOrigin.start { _ in
            var answer = TestOrigin.Answer.json(#"{"error":"\#(Self.message)"}"#)
            answer.status = .tooManyRequests
            return answer
        }
        defer { Task { try? await origin.stop() } }
        let client = VPNDetectionClient(
            options: .init(
                baseURL: URL(string: "http://127.0.0.1:\(origin.port)")!, cache: nil, retries: 3,
                timeout: .seconds(10),
            ),
        )

        let errors: [VPNDetectionError]
        switch call {
        case .lookup:
            let failure = await #expect(throws: VPNDetectionError.self) { try await client.lookup("9.9.9.9") }
            errors = failure.map { [$0] } ?? []
        case .myIP:
            let failure = await #expect(throws: VPNDetectionError.self) { try await client.myIP() }
            errors = failure.map { [$0] } ?? []
        case .batch:
            let results = try await client.lookupBatch(["9.9.9.9", "8.8.8.8"])
            errors = ["9.9.9.9", "8.8.8.8"].compactMap { ip in
                guard case .failure(let error) = results[ip] else {
                    Issue.record("\(ip): the batch's spent call came back as an answer")
                    return nil
                }
                return error
            }
        }

        #expect(errors.count == (call == .batch ? 2 : 1), "\(call): an error per address asked")
        for error in errors {
            #expect(error.kind == .quotaExceeded, "\(call)")
            #expect(error.status == 429, "\(call)")
            #expect(!error.isRetryable, "\(call)")
            #expect(error.retryAfter == nil, "\(call)")
            #expect(error.message == Self.message, "\(call): the API's message")
        }
        #expect(origin.receivedPaths.count == 1, "\(call): sent \(origin.receivedPaths)")
    }
}
