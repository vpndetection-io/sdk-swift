import Foundation
import Testing

@testable import VPNDetection

@Suite("Download and metadata members")
struct MemberValueTests {
    @Test("a download attempt carries who asked, from where and how it was answered")
    func aDownloadCarriesEveryMember() async throws {
        let base: [String: Any] = [
            "dataset_id": "vpn_ip_v1", "format": "csvgz", "outcome": "ok", "open": false, "bytes": 1,
            "created": "2026-09-02T07:49:45Z",
        ]
        let byKey = base.merging([
            "sample": true, "http_status": 302, "apikey_id": "key-id", "client_ip": "192.0.2.1",
            "user_agent": "curl/8",
        ]) { $1 }
        let fromConsole = base.merging([
            "sample": false, "http_status": NSNull(), "apikey_id": NSNull(), "client_ip": NSNull(),
            "user_agent": NSNull(),
        ]) { $1 }
        let stub = StubTransport(["/api/v1/database/downloads": .json(["downloads": [byKey, fromConsole]])])
        let client = VPNDetectionClient(options: .init(apiKey: "key", transport: stub))

        let downloads = try await client.database.downloads()

        let first = try #require(downloads.first)
        #expect(first.sample)
        #expect(first.httpStatus == 302)
        #expect(first.apikeyId == "key-id")
        #expect(first.clientIp == "192.0.2.1")
        #expect(first.userAgent == "curl/8")
        let second = try #require(downloads.last)
        #expect(second.sample == false)
        #expect(second.httpStatus == nil)
        #expect(second.apikeyId == nil)
        #expect(second.clientIp == nil)
        #expect(second.userAgent == nil)
    }

    @Test("metadata carries the evaluation sample's size and row count, where one is published")
    func metadataCarriesTheSample() async throws {
        let base: [String: Any] = ["id": "vpn_ip_v1", "updated": "2026-09-02", "entries": 1, "schema": [String: Any]()]
        let sampled = base.merging(["sample_size": ["csvgz": 5_000_000_000], "sample_entries": 100]) { $1 }
        for (answer, size, entries) in [(sampled, ["csvgz": Int64(5_000_000_000)], Int64?(100)), (base, [:], nil)] {
            let stub = StubTransport(["/api/v1/database/metadata": .json(answer)])
            let client = VPNDetectionClient(options: .init(apiKey: "key", transport: stub))

            let metadata = try await client.database.metadata(id: "vpn_ip_v1")

            #expect(metadata.sampleSize == size)
            #expect(metadata.sampleEntries == entries)
        }
    }
}
