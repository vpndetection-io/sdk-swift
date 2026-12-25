import Foundation
import NIOHTTP1
import Testing

@testable import VPNDetection

/// The corpus's `retryAfter` and `unreadable` tables, each answer served by a
/// real local origin.
@Suite("Refused and unreadable answers")
struct AnswerTableTests {
    @Test("each Retry-After value is waited, backed off from, or read as a spent quota", .timeLimit(.minutes(2)))
    func retryAfter() async throws {
        let table = Corpus.shared.retryAfter
        for testCase in table.cases {
            let origin = try await Self.origin(table.status, table.body.encoded, retryAfter: testCase.value)
            defer { Task { try? await origin.stop() } }
            let quota = testCase.expect == "quota"
            let label = "retryAfter/\(testCase.value): want \(testCase.expect)"

            let started = ContinuousClock.now
            let failure = await #expect(throws: VPNDetectionError.self, "\(label)") {
                try await Self.client(origin).lookup("8.8.8.8")
            }

            #expect(ContinuousClock.now - started < .seconds(10), "\(label)")
            #expect(failure?.kind == (quota ? .quotaExceeded : .rateLimited), "\(label)")
            #expect(origin.receivedPaths.count == (quota ? 1 : 2), "\(label)")
        }
    }

    @Test("a 200 that is not the answer is a server error, retried", .timeLimit(.minutes(2)))
    func unreadable() async throws {
        let table = Corpus.shared.unreadable
        for control in table.controls {
            let origin = try await Self.origin(table.status, Data(control.text.utf8))
            defer { Task { try? await origin.stop() } }

            let result = try await Self.client(origin).lookup("8.8.8.8")

            #expect(result.ip == "8.8.8.8", "unreadable/\(control.name): want an answer")
        }
        for testCase in table.cases {
            let origin = try await Self.origin(table.status, Data(testCase.text.utf8))
            defer { Task { try? await origin.stop() } }
            let label = "unreadable/\(testCase.name): want server_error"

            let failure = await #expect(throws: VPNDetectionError.self, "\(label)") {
                try await Self.client(origin).lookup("8.8.8.8")
            }

            #expect(failure?.kind == .serverError, "\(label)")
            #expect(failure?.status == table.status, "\(label)")
            #expect(origin.receivedPaths.count == 2, "\(label)")
        }
    }

    private static func client(_ origin: TestOrigin) -> VPNDetectionClient {
        let baseURL = URL(string: "http://127.0.0.1:\(origin.port)")!
        return VPNDetectionClient(options: .init(baseURL: baseURL, retries: 1))
    }

    private static func origin(
        _ status: Int, _ body: Data, retryAfter: String? = nil,
    ) async throws -> TestOrigin {
        var headers = [("Content-Type", "application/json"), ("Content-Length", "\(body.count)")]
        if let retryAfter {
            headers.append(("Retry-After", retryAfter))
        }
        let answer = TestOrigin.Answer(
            status: HTTPResponseStatus(statusCode: status), headers: headers, body: [UInt8](body),
        )
        return try await TestOrigin.start { _ in answer }
    }
}
