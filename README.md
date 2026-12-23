# [<img src="https://s3.vpndetection.io/vpndetection-public/brand/mark.svg" alt="VPNDetection" height="28"/>](https://vpndetection.io/?utm_source=readme&utm_medium=referral&utm_campaign=sdk-swift) VPNDetection Swift Client Library

[![Swift](https://img.shields.io/badge/swift-6.1%2B-F05138.svg)](https://swift.org)
[![license](https://img.shields.io/github/license/vpndetection-io/sdk-swift)](LICENSE)

The official Swift client library for the [VPNDetection](https://vpndetection.io/?utm_source=readme&utm_medium=referral&utm_campaign=sdk-swift) API.

It tells you whether an IP address is a VPN, residential proxy, Tor node, relay or hosting server.

## Getting Started

Add the package to your `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/vpndetection-io/sdk-swift.git", from: "6.2.4"),
]
```

and the library to your target. The repository ends in `sdk-swift`, which is the package name SwiftPM derives, but the library it exposes is `VPNDetection`:

```swift
.target(
    name: "YourTarget",
    dependencies: [.product(name: "VPNDetection", package: "sdk-swift")],
)
```

Requires Swift 6.1 or newer, and macOS 13, iOS 16, tvOS 16, watchOS 9 or visionOS 1 on Apple platforms. Linux is supported on any distribution the Swift toolchain runs on.

## Usage

**Start with a free API key**, no card needed: create one in the [console](https://app.vpndetection.io/?utm_source=readme&utm_medium=referral&utm_campaign=sdk-swift) and pass it in. A free key returns the core fields on its organization's quota: `ip`, `is_vpn`, Tor and relay detection, `is_anycast`, `hostname` (the reverse DNS name), `location` to the country and `asn` with the AS's country and RPKI status. Past the quota, each lookup throws `quotaExceeded` until the quota resets ([Errors](#errors)). A paid plan answers more fields, at the volume you need ([pricing](https://vpndetection.io/pricing?utm_source=readme&utm_medium=referral&utm_campaign=sdk-swift)).

```swift
import Foundation
import VPNDetection

let key = ProcessInfo.processInfo.environment["VPNDETECTION_API_KEY"]!
let client = VPNDetectionClient(apiKey: key)

do {
    let result = try await client.lookup("45.83.91.1")
    print(result.isVpn == true)         // true
    print(result.location?.country)     // the ISO 3166 country code
    print(result.asn?.name)             // who runs the announcing network
} catch let error as VPNDetectionError where error.kind == .quotaExceeded {
    // The quota is spent: every lookup throws this until the quota resets.
    print(error.message)
}
```

### On a paid plan

A paid plan answers more fields, each plan its own set ([pricing](https://vpndetection.io/pricing?utm_source=readme&utm_medium=referral&utm_campaign=sdk-swift)): `is_hosting`, `is_cdn` and the five proxy flags as well (`is_resproxy`, `is_dcproxy`, `is_mobproxy`, `is_ispproxy`, for ISP proxies, and `is_pubproxy`), and the provider (its ID and its name), confidence and last-seen detail behind each flag (`dcproxy`, `ispproxy` and the others); `is_carrier`, `is_satellite`, `is_ssh`, `is_smtp`, `is_web`, `is_dns_resolver` and `is_bittorrent`, with the detail behind each (`web` is a list, a row per port that answered); `is_bot`, whether an automated client, such as a crawler, uses the address, and `bot`, the detail behind it: whose bot it is, the bots it serves and what they do, and whether its operator vouches for the address; the `type` of the AS (`asn.type`); `user_agent`, when you send the user agent of the request you are deciding on ([below](#a-visitors-user-agent)); the `company` using the address and its `abuse` contact; and `location` down to the city, postal code and coordinates. A field your plan does not answer is absent from the answer. A lookup throws `quotaExceeded` once a key's organization has spent its quota, or a paid key has reached its overage cap ([Errors](#errors)):

```swift
let result = try await client.lookup("45.83.91.1")
print(result.isVpn == true)         // true
print(result.isHosting)             // Optional(true), on a plan that answers it
print(result.vpn?.provider)         // Optional("nordvpn"), on a plan that answers it
```

Every setting has a default, and `VPNDetectionClient.Options` is where you change one:

```swift
let client = VPNDetectionClient(options: .init(apiKey: key, concurrency: 32, retries: 4))
```

### Your own address

```swift
let result = try await client.myIP()
print(result.ip)   // the address we saw this call come from
```

Same answer `lookup` would give for that address, and the same cost against your organization's quota. It is deliberately not cached: which address you are is the whole question, and a machine that moves between networks would otherwise be told where it used to be.

### A visitor's user agent

Pass the `User-Agent` header of the request you are deciding on, and on a plan that answers it, the answer carries `userAgent`: the agent it names, what kind of client that is, and whether this address bears it out. A request claiming to be Googlebot from an address Google does not vouch for comes back `spoofed`:

```swift
let result = try await client.lookup(visitorIP, userAgent: userAgentHeader)
if let ua = result.userAgent {
    print(ua.agent)                  // Googlebot
    print(ua.kind)                   // bot
    print(ua.verdict == .verified)   // true: Google vouches for this address
}
```

`verdict` is `.verified`, `.spoofed`, `.unverifiable` (a bot nothing published can confirm) or `.notBot` (a browser, an app or a script), and reads a value the API adds later as itself ([below](#a-value-the-api-adds)). `myIP(userAgent:)` takes one too, and a batch takes each address's, keyed by the address as you list it:

```swift
let results = try await client.lookupBatch(ips, userAgents: ["66.249.66.1": googlebotHeader])
```

An answer is cached per address and user agent, so the same address with another agent, or with none, is a request of its own. An empty user agent is none, and one longer than 1024 characters is sent and cut there by the API. A private or reserved address is answered locally and carries no `userAgent`. The agent is never kept, and nothing sent with a lookup feeds our data.

### Your plan and usage

```swift
let acct = try await client.myEntitlement()
print(acct.plan.name)         // the plan's name, what to show
print(acct.plan.key)          // the plan's key, what to compare against
print(acct.usage.requests)    // 580
print(acct.usage.windowEnd)   // when the quota resets
```

Usage counts against your organization's quota, from `windowStart` to `windowEnd`: the same number a lookup is gated on. `hardLimit` is where answers stop (on the free plan, the quota); `nil` means never, the normal state of a paid plan with no overage cap, which is not the same as zero.

Show `plan.name` and compare against `plan.key`: a plan's name can change, and its key never does.

### Batch lookup

Look up many addresses at once. Bogons and cached answers are handled locally, and everything else goes to the batch endpoint in chunks of up to 1000 addresses, in parallel. The batch endpoint needs a paid plan:

```swift
let results = try await client.lookupBatch(["45.83.91.1", "8.8.8.8", "1.1.1.1"])

for (ip, outcome) in results {
    switch outcome {
    case .success(let result):
        print("\(ip): \(result.isVpn == true)")
    case .failure(let error):
        print("\(ip): \(error)")
    }
}
```

Results are keyed by address, in the order you first listed each one, so duplicates in your list collapse into a single entry and one address failing never loses the rest: it carries its error as its value, with the status the API would have given that address on its own. An address the API answers with a `429` carries its own `quotaExceeded`, and the rest of the batch is answered. An answer whose `capReached` is true (if one ever arrives) is that address's `quotaExceeded` with the answer as its `result`, as a lookup of it is. `results["8.8.8.8"]` gets one back on its own, and `results.keys` is the order you passed in.

How many chunks are in flight at once, how many times a failed chunk is retried, and how long each attempt at a chunk may take, are configurable per call:

```swift
let results = try await client.lookupBatch(manyIps, options: .init(concurrency: 4, retries: 4, timeout: .seconds(10)))
```

### Caching

Answers are cached by default, so repeat lookups of the same address are free:

```swift
let client = VPNDetectionClient(apiKey: key)

let result = try await client.lookup("45.83.91.1")
print(result.isVpn == true)    // true, API request

let result2 = try await client.lookup("45.83.91.1")
print(result2.isVpn == true)   // true, no API request, result was cached
```

You can change the default cache variables (max size, TTL, etc) on initialization, or even disable it:

```swift
let client = VPNDetectionClient(options: .init(apiKey: key, cache: .init(maxEntries: 50_000, ttl: .seconds(6 * 3600))))
let clientNoCache = VPNDetectionClient(options: .init(apiKey: key, cache: nil))
```

An answer with `capReached` true (if one ever arrives) is cached for a minute at most, so a change to your quota, plan or cap reaches you within a minute, and each lookup it serves raises `quotaExceeded` again.

### Private and reserved addresses

Private, loopback, link-local, documentation and multicast addresses (and their IPv6 equivalents, including the 6to4 and Teredo ranges) can never be VPN or proxy infrastructure. The library answers them locally, so they cost no request and no quota. An IPv6 address is judged without its zone, so a link-local peer such as `fe80::1%eth0` is one of them:

```swift
let result = try await client.lookup("192.168.1.1")
result.isBogon   // true, this answer was computed rather than served
result.isVpn     // Optional(false)
```

The check is available on the client, which is handy when your inputs are addresses anyway:

```swift
client.isBogon("10.0.0.1")   // true
client.isBogon("8.8.8.8")    // false
```

It is also a free function, if you want it without a client:

```swift
import VPNDetection

isBogon("10.0.0.1")   // true
```

### Errors

Failures throw a `VPNDetectionError` carrying a `kind` and an `isRetryable` flag:

```swift
do {
    _ = try await client.lookup("1.1.1.1")
} catch let error as VPNDetectionError {
    print(error.kind, error.isRetryable)
}
```

`kind` is one of `badRequest`, `unauthorized`, `forbidden`, `rateLimited`, `quotaExceeded`, `serverError` or `network`.

Note that `rateLimited` and `quotaExceeded` both arrive as HTTP 429 and are not the same thing. A rate limit is when the API faces extreme traffic bursts and so retrying later works; but a spent quota lasts until the quota resets. The library retries rate limits for you, but not if your quota is exceeded. A `429` without `Retry-After` is a spent quota, or a paid key's overage cap reached: it arrives as `quotaExceeded`, is sent once, and carries the API's own message.

Each attempt is abandoned after 30 seconds by default (`timeout` on the options), which fails as a retryable `network` error. One call can set its own, longer or shorter - `lookup`, `myIP`, `myEntitlement`, a batch, every `oauth` method, and from 4.3.0 every `client.database` call but the transfers:

```swift
let result = try await client.lookup("45.83.91.1", timeout: .seconds(5))
let databases = try await client.database.list(timeout: .seconds(5))
```

`lookup`, `myIP`, `myEntitlement` and a batch take `retries` for that call alone the same way, and one below zero is refused as `badRequest` before any request (from 4.10.3).

### Database downloads

If your key carries the `db.download` scope, the licensed databases are available through `client.database`. `download` fetches one to a file, streaming it straight to disk so that nothing bigger than a chunk is ever held in memory:

```swift
let databases = try await client.database.list()

let written = try await client.database.download(
    "vpn_ip_extended_v1", format: .mmdb,
    to: URL(fileURLWithPath: "vpn_ip_extended_v1.mmdb"),
)
print("\(written) bytes")
```

Or take the time-limited link and run the transfer yourself, or take a small database as bytes:

```swift
let url = try await client.database.downloadURL(id: "vpn_ip_extended_v1", format: .mmdb)
let bytes = try await client.database.downloadBytes("cdn_ip_v1", format: .csvgz)
```

`downloadBytes` holds the whole file in memory, and the catalog runs from `cdn_ip_v1` at 10 KB to `resproxy_ip_90d_v1` at 1.79 GB, so use `download` for anything you have not measured.

From 4.11.0, each of the three takes `build`, the build a `database.updated` webhook names, so the file is the one whose `sha256` the webhook carries rather than whatever is live by the time you ask. Without it you get the live build. A build is kept 7 days, and one pruned since is a `badRequest` with status 410:

```swift
// dataset and build from a database.updated webhook's data
let file = URL(fileURLWithPath: "\(dataset).mmdb")
try await client.database.download(dataset, format: .mmdb, to: file, build: build)
```

From 4.3.0, `list`, `metadata`, `checksums`, `downloads` and `downloadURL` each take a `timeout` bounding each attempt at that one call in place of the client's:

```swift
let checksums = try await client.database.checksums(id: "vpn_ip_extended_v1", format: .mmdb, timeout: .seconds(5))
```

The transfers deliberately take none, so there is nothing to pass and a call that tries does not compile rather than accepting the option and quietly doing nothing with it: a dataset runs to gigabytes and minutes, so any bound that suits a JSON call would abandon a healthy download. `downloadURL` does take one, because minting the link is an ordinary API request - it bounds that request, not whatever you do with the link afterwards.

### Sign in with OAuth (device flow)

A program running on the person's own machine can let them sign in with a browser and pick one of their API keys, instead of asking them to paste it:

```swift
let client = VPNDetectionClient(apiKey: key)

let device = try await client.oauth.deviceAuthorization(
    clientID: "your-client-id", scope: "account.read apikeys.read apikeys.reveal",
)
print("Open \(device.verificationURI) and enter \(device.userCode)")

let token = try await client.oauth.pollDeviceToken(device, clientID: "your-client-id")
guard let apikey = token.apikey else {
    fatalError("no API key came back: none was picked, or it can't be shown again")
}
let picked = VPNDetectionClient(apiKey: apikey)
```

A denied sign-in throws `OauthError.accessDenied` and a code that ran out `OauthError.expiredToken`. `client.oauth.revoke(refreshToken, clientID: "your-client-id")` signs the machine out again. Only a client we registered, such as our CLI, can use the device flow: an app of your own signs people in with the authorization code flow below.

### Sign in with OAuth (authorization code)

An app that can take a browser redirect signs the person in there instead, with a PKCE pair made for that one sign-in:

```swift
let client = VPNDetectionClient(apiKey: key)
let redirectURI = "http://127.0.0.1:8765/callback"
let pkce = client.oauth.createPkce()

let url = try client.oauth.authorizationURL(
    clientID: "your-client-id", redirectURI: redirectURI, codeChallenge: pkce.challenge,
    scope: "apikeys.use", state: "your-state",
)
// Open url in the browser. Its redirect to redirectURI carries code and state.
let token = try await client.oauth.exchangeAuthorizationCode(
    code, clientID: "your-client-id", codeVerifier: pkce.verifier, redirectURI: redirectURI,
)
```

Check that `state` came back as you sent it before you exchange `code`, which works once. The client ID can also be the https URL of a client metadata document your app serves, and such an app is never handed a key, so `token.apikey` stays `nil`.

### Register a client

An app with no client ID, and no client metadata document to use as one, registers itself, then signs in with the `clientID` it gets back as the client ID for `authorizationURL` and `exchangeAuthorizationCode`:

```swift
let client = VPNDetectionClient(apiKey: key)
let registration = try await client.oauth.register(
    redirectURIs: ["http://127.0.0.1:8765/callback"], clientName: "Your App")
```

Each redirect URI must be https on a public host name, or http on a loopback address, which then matches any port. Nothing is kept until a person approves the client, so an app with no client ID saved can simply register again.

### Absent is not false

A free key leaves out `isHosting`, `isCdn`, the five proxy flags, `isBot` and the carrier, satellite, SSH, SMTP, web, DNS resolver and BitTorrent flags, of the detail behind each flag it answers only Tor's and relay's, and it leaves out `company`, `abuse` and the finer `location` members, from `region` down. Every member but `ip` is `Optional`, where `nil` means "not in your plan, or not in this answer" rather than "checked, and no". That includes `isVpn`, which reads `nil` in an answer that leaves it out, and the AS's `type`, a paid plan's member of an `Asn`: both read `nil` there, never `false` or an empty string.

```swift
result.isHosting ?? false    // when you only want the flag
result.isHosting == nil      // on the free plan: not in your plan
result.location?.city == nil // on the free plan: not in your plan either
result.isVpn == nil          // an answer that leaves it out: not in this answer
```

### A capped answer

A key whose organization has spent its quota is refused with a `429`, which throws `quotaExceeded` until the quota resets ([Errors](#errors)). If an answer ever carries `capReached` true, the library does not let it run on unseen either: a lookup, `myIP` and each batch entry throw `quotaExceeded` for it, never retried, with status 200 and the answer as the error's `result`, so a call can no longer carry on without the fields it was built on:

```swift
do {
    let result = try await client.lookup("146.70.116.130")
    // The answer.
} catch let error as VPNDetectionError where error.kind == .quotaExceeded && error.status == 200 {
    // The answer carried capReached: it is the error's result.
    let capped = error.result
}
```

No option turns it off, and catching the error is the one way to carry on. A bogon never raises it, and a `quotaExceeded` with status 429 carries no `result`. Such an answer is cached for a minute and each lookup it serves raises again.

### A value the API adds

A plan's tier, a database's standing and license type, a format, a download's outcome and a user agent's verdict are each a struct with a constant per value this release knows. From 5.0.0, a value the API adds later reads as itself rather than failing the call, so compare with `==` and keep a `default:` in a `switch`:

```swift
if database.standing == .licensed { /* download it */ }
database.standing.rawValue  // "licensed", as the API spells it
database.standing.isKnown   // false for a value added after this release
Database.Standing.known     // every value this release knows
```

A format you pass in must be one of `DatabaseFormat.known`; any other is a `badRequest` before a request is made.

### Supplying your own transport

By default the library talks to the API over [AsyncHTTPClient](https://github.com/swift-server/async-http-client), configured to refuse redirects. Anything conforming to `ClientTransport` can take its place. To use `URLSession` on an Apple platform, add [swift-openapi-urlsession](https://github.com/apple/swift-openapi-urlsession) to your own package and hand its transport in:

```swift
import OpenAPIURLSession

let client = VPNDetectionClient(options: .init(transport: URLSessionTransport()))
```

One thing to know if you do: the download endpoint answers `302`, and the library follows that redirect itself as a second request rather than letting the transport do it, so a transport that follows redirects would read a whole database into memory before the library ever saw the link. Configure yours not to. The library refuses such a response rather than reading it, but the transfer has already started by then.

Every request, object storage's included, names the library in its `User-Agent` (`vpndetection-swift/6.2.4`), set before it reaches your transport, so a transport that wraps another can put its own name first.

## Other Libraries

There are official VPNDetection client libraries available for many languages including PHP, Python, Go, Java, Ruby, and many popular frameworks such as Django, Rails, and Laravel. See our GitHub at https://github.com/vpndetection-io for more.

## About VPNDetection

VPN Detection API: Accurate anonymity detection identifying VPNs, residential proxies, hosting servers, Tor nodes, CDNs, relays and more.

[<picture><source media="(prefers-color-scheme: dark)" srcset="https://s3.vpndetection.io/vpndetection-public/brand/logo-dark.svg"><img src="https://s3.vpndetection.io/vpndetection-public/brand/logo.svg" alt="VPNDetection" height="40"/></picture>](https://vpndetection.io/?utm_source=readme&utm_medium=referral&utm_campaign=sdk-swift)

## License

This project is licensed under the [MIT License](LICENSE).
