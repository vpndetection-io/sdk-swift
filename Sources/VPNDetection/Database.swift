import Foundation
import HTTPTypes
import OpenAPIRuntime

/// Where a streaming ``DatabaseAPI/download(_:format:to:)`` puts each chunk as
/// it arrives.
public typealias DownloadSink = (ArraySlice<UInt8>) async throws -> Void

/// The database downloads. Every organization can download Tor IP, Relay IP and
/// Relay Provider from the start, and the others need a license.
///
/// Reached as ``VPNDetectionClient/database``; there is no reason to build one
/// directly.
///
/// Every call here that asks the API a question takes a `timeout`, bounding each
/// ATTEMPT of that one call in place of the client's. The transfers take none
/// and there is no argument to pass: a dataset runs to gigabytes and minutes, so
/// any bound that suits a JSON call would abandon a healthy download, and a call
/// that tries to set one does not compile rather than being quietly ignored.
public struct DatabaseAPI: Sendable {
    private let api: Client
    private let transport: any ClientTransport
    private let retries: Int
    private let timeout: Duration

    init(api: Client, transport: any ClientTransport, retries: Int, timeout: Duration) {
        self.api = api
        self.transport = transport
        self.retries = retries
        self.timeout = timeout
    }

    /// Every database your organization can see, whether it has a license for it
    /// or not. Each one's ``Database/standing`` says which are licensed.
    ///
    /// - Parameter timeout: Overrides the client's ``VPNDetectionClient/Options/timeout``
    ///   for each attempt of this call.
    public func list(timeout: Duration? = nil) async throws -> [Database] {
        try await withRetry(retries) {
            try await withDeadline(timeout ?? self.timeout) {
                let output = try await api.listDatabases()
                switch output {
                case .ok(let ok):
                    return try ok.body.json.databases.map(Database.init)
                case .undocumented(let status, _):
                    throw VPNDetectionError.undocumented(status: status)
                default:
                    throw unexpected(output)
                }
            }
        }
    }

    /// What is inside one dataset: schema, sample rows, row count, sizes.
    ///
    /// - Parameter timeout: Overrides the client's ``VPNDetectionClient/Options/timeout``
    ///   for each attempt of this call.
    public func metadata(id: String, timeout: Duration? = nil) async throws -> DatabaseMetadata {
        try await withRetry(retries) {
            try await withDeadline(timeout ?? self.timeout) {
                let output = try await api.databaseMetadata(query: .init(id: id))
                switch output {
                case .ok(let ok):
                    return try DatabaseMetadata(ok.body.json)
                case .undocumented(let status, _):
                    throw VPNDetectionError.undocumented(status: status)
                default:
                    throw unexpected(output)
                }
            }
        }
    }

    /// The digests for one dataset file.
    ///
    /// Returns the whole set rather than one algorithm: which digests a dataset
    /// publishes is the API's choice, not ours, and they arrive nested under
    /// `checksums` rather than at the top level.
    ///
    /// - Parameter timeout: Overrides the client's ``VPNDetectionClient/Options/timeout``
    ///   for each attempt of this call.
    public func checksums(
        id: String, format: DatabaseFormat, timeout: Duration? = nil,
    ) async throws -> DbChecksums {
        try checkFormat(format)
        return try await withRetry(retries) {
            try await withDeadline(timeout ?? self.timeout) {
                let output = try await api.databaseChecksum(
                    query: .init(id: id, format: format.rawValue),
                )
                switch output {
                case .ok(let ok):
                    return DbChecksums(try ok.body.json.checksums)
                case .undocumented(let status, _):
                    throw VPNDetectionError.undocumented(status: status)
                default:
                    throw unexpected(output)
                }
            }
        }
    }

    /// Your organization's recent download attempts, newest first.
    ///
    /// - Parameter timeout: Overrides the client's ``VPNDetectionClient/Options/timeout``
    ///   for each attempt of this call.
    public func downloads(limit: Int? = nil, timeout: Duration? = nil) async throws -> [Download] {
        try await withRetry(retries) {
            try await withDeadline(timeout ?? self.timeout) {
                let output = try await api.listDownloads(query: .init(limit: limit))
                switch output {
                case .ok(let ok):
                    return try ok.body.json.downloads.map(Download.init)
                case .undocumented(let status, _):
                    throw VPNDetectionError.undocumented(status: status)
                default:
                    throw unexpected(output)
                }
            }
        }
    }

    /// The time-limited URL for one dataset file.
    ///
    /// The API answers `302` to object storage. The URL is returned rather than
    /// the bytes so you decide how to transfer a file that routinely runs to
    /// gigabytes; the link authorizes the START of a transfer, so one already
    /// running is not interrupted when it lapses.
    ///
    /// The default transport refuses redirects outright. If you supplied your
    /// own and it follows them, this throws rather than handing back a URL,
    /// because by then the transport is holding the dataset.
    ///
    /// - Parameter timeout: Overrides the client's ``VPNDetectionClient/Options/timeout``
    ///   for each attempt at MINTING the link, which is an ordinary API request.
    ///   It says nothing about the transfer you then run with it.
    public func downloadURL(
        id: String, format: DatabaseFormat, timeout: Duration? = nil,
    ) async throws -> URL {
        try await downloadURL(id: id, format: format, build: nil, timeout: timeout)
    }

    /// ``downloadURL(id:format:timeout:)`` for one build of the dataset, by the
    /// name a `database.updated` webhook gives it, so the file is the one whose
    /// `sha256` the webhook carries; `nil`, the build that is live. A build is
    /// kept 7 days, and one pruned since is a `badRequest` with status 410.
    public func downloadURL(
        id: String, format: DatabaseFormat, build: String?, timeout: Duration? = nil,
    ) async throws -> URL {
        try checkFormat(format)
        return try await withRetry(retries) {
            try await withDeadline(timeout ?? self.timeout) {
                let served = Capture<String>()
                let output: Operations.DownloadDatabase.Output
                do {
                    output = try await ServedLocation.$current.withValue(served) {
                        try await api.downloadDatabase(
                            query: .init(id: id, format: format.rawValue, build: build),
                        )
                    }
                } catch let error as ClientError where error.response == nil {
                    // A transport that follows the redirect fails on the link itself.
                    throw transferFailure("the download link could not be requested", error.underlyingError)
                }
                guard case .found = output else {
                    // Never the answer itself: a redirect other than a 302 holds the link.
                    guard case .undocumented(let status, _) = output else {
                        throw unexpected(output)
                    }
                    throw VPNDetectionError(
                        kind: .serverError,
                        message: "the download endpoint answered \(status) rather than a 302",
                        status: status,
                    )
                }
                // The header as served: the generated `found.headers.location` is
                // percent-decoded, which changes what the link's signature covers.
                guard let location = served.value, let url = URL(string: location), isWholeURL(url),
                    hasDialablePort(url), hasDialableHost(url)
                else {
                    throw VPNDetectionError(
                        kind: .serverError,
                        message: "the download redirect carried no usable Location header",
                        status: 302,
                    )
                }
                return url
            }
        }
    }

    /// Download one dataset file, streaming it to `fileURL`. Returns the number
    /// of bytes written.
    ///
    /// The bytes go to a neighboring `.part` file that is renamed over `fileURL`
    /// on completion, in one step: a file already there stays until the new one
    /// takes its place, and a transfer that dies half way leaves nothing that
    /// reads as a whole dataset. A `fileURL` that names a directory fails the
    /// call. Nothing is held in memory beyond a single chunk, whatever the
    /// dataset weighs.
    ///
    /// A transfer cut off part way throws a ``VPNDetectionError`` of kind
    /// ``VPNDetectionErrorKind/network``, which the library does not retry. A
    /// failure to write the file surfaces as it is, a full disk included.
    @discardableResult
    public func download(_ id: String, format: DatabaseFormat, to fileURL: URL) async throws -> Int64 {
        try await download(id, format: format, to: fileURL, build: nil)
    }

    /// ``download(_:format:to:)`` to a file, for the build
    /// ``downloadURL(id:format:build:timeout:)`` names.
    @discardableResult
    public func download(
        _ id: String, format: DatabaseFormat, to fileURL: URL, build: String?,
    ) async throws -> Int64 {
        let manager = FileManager.default
        let partial = fileURL.appendingPathExtension("part")
        guard manager.createFile(atPath: partial.path, contents: nil) else {
            throw VPNDetectionError(
                kind: .network, message: "could not create \(partial.path) to download into",
            )
        }
        let handle = try FileHandle(forWritingTo: partial)
        do {
            let written = try await download(id, format: format, to: { chunk in
                try handle.write(contentsOf: chunk)
            }, build: build)
            try handle.close()
            try replace(fileURL, with: partial)
            return written
        } catch {
            try? handle.close()
            try? manager.removeItem(at: partial)
            throw error
        }
    }

    /// Download one dataset file, handing each chunk to `sink` as it arrives.
    /// Returns the number of bytes handed over.
    ///
    /// The counterpart to the file overload when the bytes are going somewhere
    /// else: a parser, an archive, another socket. The sink is awaited, so
    /// back pressure is real and a slow sink slows the transfer rather than
    /// queueing behind it. What the sink throws reaches you as it is, and a
    /// transfer cut off part way throws a ``VPNDetectionError``, as the file
    /// overload's does.
    @discardableResult
    public func download(
        _ id: String, format: DatabaseFormat, to sink: DownloadSink,
    ) async throws -> Int64 {
        try await download(id, format: format, to: sink, build: nil)
    }

    /// ``download(_:format:to:)`` to a sink, for the build
    /// ``downloadURL(id:format:build:timeout:)`` names.
    @discardableResult
    public func download(
        _ id: String, format: DatabaseFormat, to sink: DownloadSink, build: String?,
    ) async throws -> Int64 {
        var chunks = try await databaseFile(id, format, build).makeAsyncIterator()
        var written: Int64 = 0
        while true {
            let next: HTTPBody.ByteChunk?
            do {
                next = try await chunks.next()
            } catch {
                try Task.checkCancellation()
                throw transferFailure("the database transfer was cut off", error)
            }
            guard let chunk = next else {
                return written
            }
            try await sink(chunk)
            written += Int64(chunk.count)
        }
    }

    /// Download one dataset file and hand back its bytes.
    ///
    /// **This holds the entire file in memory**, and a dataset can run to
    /// gigabytes: `resproxy_ip_90d_v1` is 1.79 GB of csv.gz, which will cost you
    /// that much resident memory and can fail outright. Reach for this on the
    /// small ones, where the bytes are going straight into a parser; use
    /// ``download(_:format:to:)`` for anything you have not measured.
    public func downloadBytes(_ id: String, format: DatabaseFormat) async throws -> Data {
        try await downloadBytes(id, format: format, build: nil)
    }

    /// ``downloadBytes(_:format:)`` for the build
    /// ``downloadURL(id:format:build:timeout:)`` names.
    public func downloadBytes(
        _ id: String, format: DatabaseFormat, build: String?,
    ) async throws -> Data {
        var data = Data()
        _ = try await download(id, format: format, to: { chunk in
            data.append(contentsOf: chunk)
        }, build: build)
        return data
    }

    // Follows the 302 as a SECOND request straight to the transport, bypassing
    // the middleware chain that presents the API key: the presigned URL
    // authorizes itself, so forwarding the credential would hand it to a host
    // that has no business holding it.
    //
    // The body is returned unread, so the attempt's deadline ends at the response
    // head and a multi-gigabyte transfer is never racing it.
    private func databaseFile(
        _ id: String, _ format: DatabaseFormat, _ build: String?,
    ) async throws -> HTTPBody {
        let url = try await downloadURL(id: id, format: format, build: build)
        let (origin, path) = try split(url)
        return try await withRetry(retries) {
            try await withDeadline(timeout) {
                let response: HTTPResponse
                let body: HTTPBody?
                do {
                    (response, body) = try await transport.send(
                        HTTPRequest(method: .get, scheme: nil, authority: nil, path: path),
                        body: nil,
                        baseURL: origin,
                        operationID: "downloadDatasetFile",
                    )
                } catch {
                    throw transferFailure("the download link could not be fetched", error)
                }
                let status = Int(response.status.code)
                guard (200..<300).contains(status) else {
                    // Left unread: the status is what separates a lapsed link from a
                    // refused one, and nothing bounds the size of an error body.
                    throw VPNDetectionError.from(
                        status: status,
                        headers: response.headerFields,
                        body: [],
                        fallback: "object storage refused the download link with status \(status)",
                    )
                }
                guard let body else {
                    throw VPNDetectionError(
                        kind: .serverError, message: "object storage answered with no body",
                        status: status,
                    )
                }
                return body
            }
        }
    }
}

extension DatabaseAPI: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var description: String { "DatabaseAPI(retries: \(retries), timeout: \(timeout))" }
    public var debugDescription: String { description }
    public var customMirror: Mirror {
        Mirror(self, children: ["retries": retries, "timeout": timeout], displayStyle: .struct)
    }
}

// A transport of your own may quote the whole signed link in its error, as URLSession's
// does, so only that error's domain and code are kept. AsyncHTTPClient's and SwiftNIO's
// never hold the link, and say why it failed.
private func transferFailure(_ what: String, _ error: any Error) -> VPNDetectionError {
    if let ours = error as? VPNDetectionError {
        return ours
    }
    let thrown = String(reflecting: type(of: error))
    let named = error as NSError
    let cause = thrown.hasPrefix("NIO") || thrown.hasPrefix("AsyncHTTPClient.")
        ? "\(error)" : "\(named.domain) \(named.code)"
    return VPNDetectionError(kind: .network, message: "\(what) (\(cause))")
}

// `rename` puts the new file over the old one in one step, so the name always has
// a file and a move that fails leaves the old one as it was. `FileManager`'s
// `moveItem` won't overwrite, and removing the old file first leaves a moment
// with none.
private func replace(_ destination: URL, with source: URL) throws {
    guard rename(source.path, destination.path) == 0 else {
        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}

// Whether a link can be fetched as it is: `http` or `https` with a host. A `Location` such as
// `/dl/x`, `//host/x` or `x` cannot, since it names no server or no way to reach one.
private func isWholeURL(_ url: URL) -> Bool {
    guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
        let host = URLComponents(url: url, resolvingAgainstBaseURL: false)?.host
    else {
        return false
    }
    return !host.isEmpty
}

// Foundation reads any run of digits as a port, and the transport traps on one
// past 65535 rather than failing. A port past `Int.max` reads as no port at all.
func hasDialablePort(_ url: URL) -> Bool {
    // An empty port is the scheme's own, though Swift 6.1 gives one a range after an IPv6 host.
    guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
        let digits = components.rangeOfPort, !digits.isEmpty
    else {
        return true
    }
    return components.port.map { $0 <= 65535 } ?? false
}

// A host that decodes to brackets alone, such as `%5B`, is empty once the transport takes them
// off, and it traps on that too.
func hasDialableHost(_ url: URL) -> Bool {
    guard let host = URLComponents(url: url, resolvingAgainstBaseURL: false)?.host, !host.isEmpty else {
        return true
    }
    return !host.allSatisfy { "[]".contains($0) }
}

// A transport is handed a base URL and a path, so the presigned URL has to come
// apart into the two. The query carries the signature and cannot be dropped.
private func split(_ url: URL) throws -> (origin: URL, path: String) {
    guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
        throw VPNDetectionError(kind: .serverError, message: "unreadable download URL")
    }
    let path = components.percentEncodedPath
    let query = components.percentEncodedQuery
    components.percentEncodedPath = ""
    components.percentEncodedQuery = nil
    components.fragment = nil
    guard let origin = components.url else {
        throw VPNDetectionError(kind: .serverError, message: "unreadable download URL")
    }
    return (origin, query.map { "\(path)?\($0)" } ?? path)
}

/// The formats a dataset is published in.
///
/// Not every dataset is built in every format: the `_provider` catalogs are
/// keyed by provider ID rather than by IP range, so no MMDB exists for them. A
/// format this release was not built with reads as served in an answer, and is
/// refused as a ``VPNDetectionErrorKind/badRequest`` before any request names it.
public struct DatabaseFormat: Vocabulary {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public static let csvgz = DatabaseFormat(rawValue: "csvgz")
    public static let mmdb = DatabaseFormat(rawValue: "mmdb")

    public static let known: [DatabaseFormat] = [.csvgz, .mmdb]
}

/// One dataset FAMILY, and your organization's license for it, if it has one.
///
/// A license is held against the family, while a download names a version, so
/// the IDs the download and checksum methods take come from ``versions`` rather
/// than from this type.
public struct Database: Sendable, Hashable {
    /// The dataset family, e.g. `vpn_ip`. What the license is held against.
    public let base: String
    public let name: String
    public let summary: String?
    /// What your license permits you to do with the data.
    public let licenseType: LicenseType?
    public let starts: Date?
    /// `nil` when the license does not expire.
    public let expires: Date?
    /// When a rolling license next renews. `nil` when the license has no defined
    /// term, when ``expires`` sets a hard stop instead, and when there is none.
    public let renewsAt: Date?
    /// The last day notice of non-renewal can be given for the term ending at
    /// ``renewsAt``. `nil` whenever that is, and when the agreement records no
    /// notice period.
    public let noticeDueAt: Date?
    /// Whether you can download it now. False before the license starts, once
    /// it has ended, and when you have none.
    public let inTerm: Bool
    public let standing: Standing
    /// An Open database: free under CC BY-SA 4.0, so credit VPNDetection and
    /// share what you build from it under the same license. Every organization
    /// holds a `standard` license to it from the start.
    public let open: Bool
    /// Every published version of this family.
    public let versions: [DatabaseVersion]

    /// What a license permits. A license type this release was not built with
    /// reads as served.
    public struct LicenseType: Vocabulary {
        public let rawValue: String

        public init(rawValue: String) {
            self.rawValue = rawValue
        }

        public static let evaluation = LicenseType(rawValue: "evaluation")
        public static let standard = LicenseType(rawValue: "standard")
        public static let redistribute = LicenseType(rawValue: "redistribute")

        public static let known: [LicenseType] = [.evaluation, .standard, .redistribute]
    }

    /// Where the organization stands on this family. A standing this release
    /// was not built with reads as served.
    public struct Standing: Vocabulary {
        public let rawValue: String

        public init(rawValue: String) {
            self.rawValue = rawValue
        }

        /// A license that has ended, or one that starts on a day still to come,
        /// which ``Database/starts`` says.
        public static let expired = Standing(rawValue: "expired")
        /// A live grant.
        public static let licensed = Standing(rawValue: "licensed")
        /// No license.
        public static let unlicensed = Standing(rawValue: "unlicensed")

        public static let known: [Standing] = [.expired, .licensed, .unlicensed]
    }
}

/// One published version of a licensed family.
public struct DatabaseVersion: Sendable, Hashable {
    /// The versioned dataset ID, e.g. `vpn_ip_v1`. This is what a download takes.
    public let id: String
    public let version: Int
    public let summary: String?
    public let formats: [DatabaseFormatSize]
    /// The formats an evaluation sample is published in, if any.
    public let sampleFormats: [DatabaseFormat]
}

/// The published size of one dataset in one format.
public struct DatabaseFormatSize: Sendable, Hashable {
    public let format: DatabaseFormat
    /// Size of the published file, or `nil` when it has not been published yet.
    public let bytes: Int64?
}

/// What is inside one dataset.
///
/// Poll this to decide whether today's build is worth fetching: it carries
/// `updated` and `entries` without downloading anything.
public struct DatabaseMetadata: Sendable, Hashable {
    public let id: String
    /// How often a new build is published.
    public let updateFreq: String?
    /// The build date, as `YYYY-MM-DD`.
    public let updated: String
    /// Row count in the current build.
    public let entries: Int64
    /// Columns, keyed by format.
    public let schema: [String: [DatasetColumn]]
    /// A few real rows, keyed by format.
    public let sample: [String: [[String: JSONValue]]]
    /// Bytes per format.
    public let size: [String: Int64]
    /// Bytes per format of the evaluation sample, where one is published.
    public let sampleSize: [String: Int64]
    /// Row count in the evaluation sample, or `nil` when none is published.
    public let sampleEntries: Int64?
}

/// One column of a dataset, as published.
public struct DatasetColumn: Sendable, Hashable {
    public let name: String
    public let type: String
    public let description: String?
}

/// One download attempt by your organization.
public struct Download: Sendable, Hashable {
    public let datasetId: String
    public let format: String
    public let outcome: Outcome
    /// Whether it was the evaluation sample and not the database itself.
    public let sample: Bool
    public let bytes: Int64?
    /// True when you downloaded an Open database, free under CC BY-SA 4.0. It is
    /// false for a sample of one, and for one delivered to your storage.
    public let open: Bool
    /// The HTTP status the request was answered with.
    public let httpStatus: Int?
    /// The ID of the key that asked, or `nil` for a download from the console and
    /// for a file delivered to your storage.
    public let apikeyId: String?
    /// The address the request came from.
    public let clientIp: String?
    /// The request's `User-Agent`.
    public let userAgent: String?
    public let created: Date

    /// How the attempt ended. An outcome this release was not built with reads
    /// as served; `unknown` is one the API serves, a dataset it does not know.
    public struct Outcome: Vocabulary {
        public let rawValue: String

        public init(rawValue: String) {
            self.rawValue = rawValue
        }

        public static let ok = Outcome(rawValue: "ok")
        public static let unauthorized = Outcome(rawValue: "unauthorized")
        public static let denied = Outcome(rawValue: "denied")
        public static let expired = Outcome(rawValue: "expired")
        public static let unknown = Outcome(rawValue: "unknown")
        public static let unavailable = Outcome(rawValue: "unavailable")

        public static let known: [Outcome] = [.ok, .unauthorized, .denied, .expired, .unknown, .unavailable]
    }
}

/// The digests published alongside one dataset file. Which ones are present
/// varies by dataset, so all four are optional.
public struct DbChecksums: Sendable, Hashable {
    public let md5: String?
    public let sha1: String?
    public let sha256: String?
    public let sha512: String?
}

private func unexpected(_ output: some Sendable) -> VPNDetectionError {
    VPNDetectionError(kind: .serverError, message: "unexpected response: \(output)")
}

/// Refuses a format this release was not built with before any request names
/// it: the API publishes the formats it builds, and a request for another is
/// one it never answers with a file.
private func checkFormat(_ format: DatabaseFormat) throws {
    guard format.isKnown else {
        let known = DatabaseFormat.known.map(\.rawValue).joined(separator: ", ")
        throw VPNDetectionError(
            kind: .badRequest, message: "format \(format.rawValue.debugDescription) is not one of \(known)",
        )
    }
}

extension Database {
    init(_ wire: WireDatabase) throws {
        self.base = wire.base
        self.name = wire.name
        self.summary = wire.summary
        self.licenseType = try wire.licenseType.map { try vocabulary($0, "license_type") }
        self.starts = wire.starts
        self.expires = wire.expires
        self.renewsAt = wire.renewsAt
        self.noticeDueAt = wire.noticeDueAt
        self.inTerm = wire.inTerm
        self.standing = try vocabulary(wire.standing, "standing")
        self.open = wire.open
        self.versions = try wire.versions.map(DatabaseVersion.init)
    }
}

extension DatabaseVersion {
    init(_ wire: Components.Schemas.DatabaseVersion) throws {
        self.id = wire.id
        self.version = wire.version
        self.summary = wire.summary
        self.formats = try wire.formats.map(DatabaseFormatSize.init)
        self.sampleFormats = try (wire.sampleFormats ?? []).map { try vocabulary($0, "format") }
    }
}

extension DatabaseFormatSize {
    init(_ wire: Components.Schemas.DatabaseFormatSize) throws {
        self.format = try vocabulary(wire.format, "format")
        self.bytes = wire.bytes
    }
}

extension DatabaseMetadata {
    init(_ wire: Components.Schemas.DatabaseMetadata) throws {
        // `format: date` reaches the generated type as a plain string.
        guard RFC3339.isFullDate(wire.updated) else {
            throw VPNDetectionError.unreadable("updated \(wire.updated.debugDescription) is no YYYY-MM-DD date")
        }
        self.id = wire.id
        self.updateFreq = wire.updateFreq
        self.updated = wire.updated
        self.entries = Int64(wire.entries)
        self.schema = wire.schema.additionalProperties.mapValues { $0.map(DatasetColumn.init) }
        self.sample = (wire.sample?.additionalProperties ?? [:]).mapValues { rows in
            rows.map { $0.value.mapValues(JSONValue.init) }
        }
        self.size = wire.size?.additionalProperties ?? [:]
        self.sampleSize = wire.sampleSize?.additionalProperties ?? [:]
        self.sampleEntries = wire.sampleEntries.map(Int64.init)
    }
}

extension DatasetColumn {
    init(_ wire: Components.Schemas.DatabaseMetadataColumn) {
        self.name = wire.name
        self.type = wire._type
        self.description = wire.description
    }
}

extension Download {
    init(_ wire: WireDownload) throws {
        self.datasetId = wire.datasetId
        self.format = wire.format
        self.outcome = try vocabulary(wire.outcome, "outcome")
        self.sample = wire.sample
        self.bytes = wire.bytes
        self.open = wire.open
        self.httpStatus = wire.httpStatus
        self.apikeyId = wire.apikeyId
        self.clientIp = wire.clientIp
        self.userAgent = wire.userAgent
        self.created = wire.created
    }
}

extension DbChecksums {
    init(_ wire: Components.Schemas.DbChecksums) {
        self.md5 = wire.md5
        self.sha1 = wire.sha1
        self.sha256 = wire.sha256
        self.sha512 = wire.sha512
    }
}

/// `Database` as decoded, in place of the generated type (`typeOverrides` in
/// the generator config): the generated one reads `license_type` as an enum,
/// which refuses a license type the API added since. `standing` and each
/// version's formats arrive as strings by the same config.
struct WireDatabase: Codable, Hashable, Sendable {
    var base: String
    var name: String
    var summary: String
    var licenseType: String?
    var starts: Date?
    var expires: Date?
    var renewsAt: Date?
    var noticeDueAt: Date?
    var inTerm: Bool
    var standing: String
    var open: Bool
    var versions: [Components.Schemas.DatabaseVersion]

    enum CodingKeys: String, CodingKey {
        case base
        case name
        case summary
        case licenseType = "license_type"
        case starts
        case expires
        case renewsAt = "renews_at"
        case noticeDueAt = "notice_due_at"
        case inTerm = "in_term"
        case standing
        case open
        case versions
    }
}

/// `Download` as decoded, in place of the generated type, for its `outcome`.
struct WireDownload: Codable, Hashable, Sendable {
    var datasetId: String
    var format: String
    var outcome: String
    var sample: Bool
    var open: Bool
    var bytes: Int64?
    var httpStatus: Int?
    var apikeyId: String?
    var clientIp: String?
    var userAgent: String?
    var created: Date

    enum CodingKeys: String, CodingKey {
        case datasetId = "dataset_id"
        case format
        case outcome
        case sample
        case open
        case bytes
        case httpStatus = "http_status"
        case apikeyId = "apikey_id"
        case clientIp = "client_ip"
        case userAgent = "user_agent"
        case created
    }
}
