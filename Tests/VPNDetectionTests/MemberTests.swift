import Foundation
import Testing

@testable import VPNDetection

/// The hand-written types copy each answer member by member, so a member nobody
/// copies is dropped with every other test green. These compare each type with
/// what the pinned spec says the API serves.
@Suite("Spec members")
struct MemberTests {
    @Test("each public type holds every member the pinned spec serves")
    func everyServedMemberIsPublic() async throws {
        let spec = try specMembers()
        for (schema, value) in try await answers() {
            let served = try #require(spec[schema], "the pinned spec has no \(schema)")
            let held = Set(Mirror(reflecting: value).children.compactMap { $0.label.map(comparable) })
            // Deprecated, and never returned.
            let missing = served.filter { !held.contains(comparable($0)) && "\(schema).\($0)" != "VpnDetail.method" }
            #expect(missing.isEmpty, "\(schema) lacks what the spec serves: \(missing.joined(separator: ", "))")
        }
    }

    // `dataset_id` is `datasetId`, `allowed_cidrs` is `allowedCIDRs`.
    private func comparable(_ name: String) -> String {
        name.replacingOccurrences(of: "mslm:", with: "").replacingOccurrences(of: "_", with: "").lowercased()
    }

    // The property names of each schema, read by line, since nothing this
    // package depends on reads YAML.
    private func specMembers() throws -> [String: [String]] {
        let spec = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/VPNDetection/openapi.yaml")
        var members: [String: [String]] = [:]
        var (inSchemas, inProperties, schema) = (false, false, "")
        for line in try String(contentsOf: spec, encoding: .utf8).split(separator: "\n") {
            let indent = line.prefix { $0 == " " }.count
            let text = line.dropFirst(indent)
            if text.isEmpty || text.hasPrefix("#") {
                continue
            }
            if indent <= 2 {
                inSchemas = indent == 2 && text == "schemas:"
            } else if !inSchemas {
                continue
            } else if indent == 4 {
                (schema, inProperties) = (String(text.dropLast()), false)
            } else if indent == 6 {
                inProperties = text == "properties:"
            } else if indent == 8, inProperties, let colon = text.lastIndex(of: ":") {
                members[schema, default: []].append(text[..<colon].trimmingCharacters(in: CharacterSet(charactersIn: "'\"")))
            }
        }
        return members
    }

    // One value of each public type that mirrors a schema, read through the
    // library where the answer's own shape decides it.
    private func answers() async throws -> [(String, Any)] {
        let date = "2026-09-02T07:49:45Z"
        let web: [String: Any] = [
            "port": 443, "tls_ok": true, "session_ok": true, "status_code": 200, "server": "", "location": "",
            "title": "", "cert_subject_cn": "", "cert_subject_o": "", "cert_issuer_dn": "",
            "cert_browser_trusted": true, "tls_version": "", "first_seen": "2026-09-02", "last_seen": "2026-09-02",
        ]
        let stub = StubTransport([
            "45.83.91.1": .json([
                "ip": "45.83.91.1", "web": [web],
                "user_agent": ["agent": "a", "kind": "browser", "verdict": "not_bot"],
            ]),
            "/api/v1/database/list": .json(["databases": [[
                "base": "vpn_ip", "name": "VPN IP", "summary": "", "in_term": true, "standing": "licensed",
                "open": false,
                "versions": [["id": "vpn_ip_v1", "version": 1, "summary": "", "formats": [["format": "csvgz"]]]],
            ]]]),
            "/api/v1/database/downloads": .json(["downloads": [download]]),
            "/api/v1/database/checksum": .json([
                "id": "vpn_ip_v1", "format": "csvgz", "checksums": ["md5": "", "sha1": "", "sha256": "", "sha512": ""],
            ]),
            "/api/v1/database/metadata": .json([
                "id": "vpn_ip_v1", "updated": "2026-09-02", "entries": 1,
                "schema": ["csvgz": [["name": "ip", "type": "varchar"]]],
            ]),
            "/api/v1/entitlement": .json([
                "org_id": "o", "apikey": ["id": "k", "allowed_cidrs": [String]()],
                "plan": ["key": "free", "name": "Free", "tier": "free"],
                "usage": ["requests": 1, "quota": 2, "window_start": date, "window_end": date],
            ]),
            ".well-known/oauth-authorization-server": .json([
                "issuer": "i", "authorization_endpoint": "a", "token_endpoint": "t",
            ]),
            "oauth/device_authorization": .json([
                "device_code": "d", "user_code": "u", "verification_uri": "v", "expires_in": 600, "interval": 5,
            ]),
            "oauth/token": .json(["access_token": "a", "token_type": "Bearer", "expires_in": 3600]),
            "oauth/register": .json([
                "client_id": "c", "client_id_issued_at": 1, "client_name": "n", "redirect_uris": [String](),
                "token_endpoint_auth_method": "none",
            ], status: 201),
        ])
        let client = VPNDetectionClient(options: .init(apiKey: "key", retries: 0, transport: stub))
        let lookup = try await client.lookup("45.83.91.1")
        let empty = LookupResult.bogon("10.0.0.1")
        let database = try #require(try await client.database.list().first)
        let version = try #require(database.versions.first)
        let metadata = try await client.database.metadata(id: "vpn_ip_v1")
        let entitlement = try await client.myEntitlement()
        return [
            ("LookupResponse", empty),
            ("VpnDetail", try #require(empty.vpn)),
            ("ClassDetail", try #require(empty.hosting)),
            ("ProxyDetail", try #require(empty.resproxy)),
            ("IspproxyDetail", try #require(empty.ispproxy)),
            ("PubproxyDetail", try #require(empty.pubproxy)),
            ("CarrierDetail", try #require(empty.carrier)),
            ("SatelliteDetail", try #require(empty.satellite)),
            ("SshDetail", try #require(empty.ssh)),
            ("SmtpDetail", try #require(empty.smtp)),
            ("WebDetail", try #require(lookup.web?.first)),
            ("DnsResolverDetail", try #require(empty.dnsResolver)),
            ("BitTorrentDetail", try #require(empty.bittorrent)),
            ("BotDetail", try #require(empty.bot)),
            ("Location", try #require(empty.location)),
            ("Asn", try #require(empty.asn)),
            ("Company", try #require(empty.company)),
            ("AbuseContact", try #require(empty.abuse)),
            ("UserAgentVerdict", try #require(lookup.userAgent)),
            ("Database", database),
            ("DatabaseVersion", version),
            ("DatabaseFormatSize", try #require(version.formats.first)),
            ("Download", try #require(try await client.database.downloads().first)),
            ("DbChecksums", try await client.database.checksums(id: "vpn_ip_v1", format: .csvgz)),
            ("DatabaseMetadata", metadata),
            ("DatabaseMetadataColumn", try #require(metadata.schema["csvgz"]?.first)),
            ("Entitlement", entitlement),
            ("EntitlementApikey", entitlement.apikey),
            ("EntitlementPlan", entitlement.plan),
            ("EntitlementUsage", entitlement.usage),
            ("OauthMetadata", try await client.oauth.metadata()),
            ("DeviceAuthorization", try await client.oauth.deviceAuthorization(clientID: "c")),
            ("TokenResponse", try await client.oauth.exchangeAuthorizationCode(
                "code", clientID: "c", codeVerifier: "v", redirectURI: "http://127.0.0.1/",
            )),
            ("ClientRegistration", try await client.oauth.register(redirectURIs: ["http://127.0.0.1/"], clientName: "n")),
        ]
    }

    private var download: [String: Any] {
        [
            "dataset_id": "vpn_ip_v1", "format": "csvgz", "outcome": "ok", "sample": false, "open": false,
            "bytes": 1, "http_status": 302, "apikey_id": "k", "client_ip": "192.0.2.1", "user_agent": "u",
            "created": "2026-09-02T07:49:45Z",
        ]
    }
}
