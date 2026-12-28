# [<img src="https://s3.vpndetection.io/vpndetection-public/brand/mark.svg" alt="VPNDetection" height="28"/>](https://vpndetection.io/?utm_source=readme&utm_medium=referral&utm_campaign=sdk-swift) VPNDetection Swift Client Library

[![Swift](https://img.shields.io/badge/swift-6.1%2B-F05138.svg)](https://swift.org)
[![license](https://img.shields.io/github/license/vpndetection-io/sdk-swift)](LICENSE)

VPN, proxy and Tor checks in Swift, on a server or in your own tools, with async calls and answers that are optional where they have to be. It's the official client for the [VPNDetection](https://vpndetection.io/?utm_source=readme&utm_medium=referral&utm_campaign=sdk-swift) API, and it runs on Linux as well as on Apple's platforms.

## Getting Started

Add the package, whose name is its repository's, and the library inside it:

```swift
dependencies: [
    .package(url: "https://github.com/vpndetection-io/sdk-swift.git", from: "6.5.0"),
],
targets: [
    .executableTarget(name: "App", dependencies: [
        .product(name: "VPNDetection", package: "sdk-swift"),
    ]),
]
```

It needs Swift 6.1, and macOS 13, iOS 16, tvOS 16, watchOS 9 or visionOS 1 if it's for one of those. Then put an API key in `VPNDETECTION_API_KEY`. You can [make one for free](https://app.vpndetection.io/auth/signup?utm_source=readme&utm_medium=referral&utm_campaign=sdk-swift), with no card.

Say your language app gives a free month to anyone who brings a friend. With a VPN, one person can be twenty friends. So when the phone reports a new account, this Vapor route looks at where it came from before the month is given:

```swift
import Vapor
import VPNDetection

enum Decision: String { case allow, ask, refuse, record }

func decide(_ client: VPNDetectionClient, _ ip: String, _ log: Logger) async -> Decision {
    do {
        let friend = try await client.lookup(ip)
        if friend.isRelay == true { return .allow } // an office's gateway, say
        if friend.isTor == true { return .refuse }
        return friend.isVpn == true ? .ask : .allow
    } catch {
        log.warning("free month given unchecked", metadata: ["ip": "\(ip)", "error": "\(error)"])
        return .record
    }
}

let app = try await Application.make(.detect())
let client = VPNDetectionClient(options: .init(
    apiKey: Environment.get("VPNDETECTION_API_KEY"), retries: 0, timeout: .milliseconds(2500)
))

app.post("referrals") { req async -> String in
    await decide(client, req.remoteAddress?.ipAddress ?? "", req.logger).rawValue
}

try await app.execute()
try await app.asyncShutdown()
```

For `146.70.102.48`, a Surfshark server in Dubai, `decide` returns `.ask`, and the month waits until the friend has typed in a code sent to their phone. The relay comes first because people behind one hide nothing on purpose, and some relays carry other flags too. `.record` is for the day no answer comes: the friend gets the month, and the address is in your log to be looked up later.

Make one client and use it everywhere. It's a `Sendable` struct, and its copies share one cache.

Xcode asks whether you trust a plugin called `OpenAPIGenerator`, which writes part of this library while it compiles. On a build server nobody is there to click, so pass `-skipPackagePluginValidation` to `xcodebuild`.

## Keep the key out of your app

Whatever is in an app's bundle can be read by anyone who downloads the app, and whoever finds your key there can spend your quota. The phone doesn't need one anyway. Its request already brings its address to your server, and a decision made on the server can't be patched out of the app.

A tool for your own team is different. Give each person's copy a key of its own with nothing but the **IP lookup** permission, so that you can revoke one and leave the others alone.

## Ask Vapor for the right address

`req.remoteAddress` is whoever opened the connection. That's the visitor when nothing runs in front of Vapor, and nginx when nginx does. Then every lookup is about `127.0.0.1`, which the library answers by itself with every flag `false`, so nobody is ever on a VPN.

`req.peerAddress` looks like the way out, but it believes the first entry of `X-Forwarded-For`, which a visitor can write. Send `X-Forwarded-For: 1.1.1.1` and that's who you are. Read the last entry instead, which your own proxy wrote:

```swift
extension Request {
    /// The visitor's address, with one proxy in front of Vapor.
    var visitor: String {
        headers[.xForwardedFor].joined(separator: ",")
            .split(separator: ",").last
            .map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
    }
}
```

In nginx, that takes the line `proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;`, and Vapor's port closed to everyone else. Then the route passes `req.visitor` to `decide`. [The visitor's address](https://docs.vpndetection.io/get-started/visitor-address?utm_source=readme&utm_medium=referral&utm_campaign=sdk-swift) covers CDNs and longer chains.

## Read a `Bool?` with three answers in mind

Your plan decides which flags an answer has, so each one is a `Bool?`, and `if friend.isHosting` doesn't compile. Here is what the usual fixes do on a free key, whose answers have no `isHosting`:

| You write | And then |
| --- | --- |
| `friend.isHosting == true` | It's `false` for everybody. Your rule never fires, and nothing says so. |
| `friend.isHosting!` | The server crashes on the first visitor. |
| `friend.isVpn != nil` | It's `true` for everybody, since every answer has the field, whatever it says. |

The first is right for relays, Tor and VPNs, which every key is told about. Where a rule needs something else, have the program check once as it starts:

```swift
if let probe = try? await client.lookup("8.8.8.8"), probe.isHosting == nil {
    app.logger.error("this key's plan doesn't answer isHosting, so that rule can't work")
}
```

What stands behind a flag is optional all the way down, as in `friend.vpn?.providerName`. An empty string there means it's a VPN and we can't say whose.

A residential or mobile proxy can also be a neighbor's doing. When `friend.resproxy?.match` (or `mobproxy`'s) is `block`, it wasn't the friend's own IPv6 address in the proxy network but another one in the same home or phone, in the last 7 days. That's a reason to ask for more before you refuse. `address` means the very address you looked up.

## When no answer comes

A lookup that fails throws a `VPNDetectionError`, and its `kind` says what to do:

| `kind` | It means | Then |
| --- | --- | --- |
| `.quotaExceeded` | the organization has used its quota | wake somebody up: no visitor is checked until it resets, or until overage is on |
| `.rateLimited` | calls came too fast for a moment | nothing, or fewer tasks at a time; `retryAfter` is the wait we asked for |
| `.unauthorized` | we don't know the key, or it has been revoked or has expired | put a working key in |
| `.forbidden` | the key isn't allowed to do this, or not from this server | edit it in the console |
| `.badRequest` | the text was no address, or a free key sent a list | look at what you pass |
| `.serverError`, `.network` | something broke on the way, or took too long | carry on without the answer |

A used-up quota deserves a louder line than one slow lookup. Give it a `catch` of its own in `decide`, above the last one:

```swift
} catch let error as VPNDetectionError where error.kind == .quotaExceeded {
    log.critical("no referral is checked until the quota resets")
    return .record
}
```

`isRetryable` is true for the kinds the client tries again by itself. (A `.quotaExceeded` with status 200 would carry an answer in `result`; the API sends none like it today.) If you cancel the task, the lookup throws `CancellationError` instead. What to do with the visitor meanwhile depends on what they came for, and [the go-live checklist](https://docs.vpndetection.io/get-started/production?utm_source=readme&utm_medium=referral&utm_campaign=sdk-swift) has it by moment.

## Go back over a month of referrals

`lookupBatch` takes a list of any length, on a [paid plan](https://vpndetection.io/pricing?utm_source=readme&utm_medium=referral&utm_campaign=sdk-swift). You get one outcome for each address, in the order you gave them:

```swift
let results = try await client.lookupBatch(friends) // friends is a [String]
for (ip, outcome) in results {
    switch outcome {
    case .success(let friend) where friend.isRelay == true: continue
    case .success(let friend) where friend.isTor == true: print(ip, "came through Tor")
    case .success: continue
    case .failure(let error): print(ip, "wasn't checked:", error)
    }
}
```

An address that fails doesn't take the others with it, and `results.failures` lists only those. `results[ip]` is one outcome by itself. On a free key nothing is looked up, and the list ends up there with `.badRequest`. A repeated address is looked up once. For a gentler run, add `options: .init(concurrency: 2)`; `retries` and `timeout` go there too.

## Check a visitor who says Googlebot

Send the user agent with the address, on a [plan that answers `userAgent`](https://vpndetection.io/pricing?utm_source=readme&utm_medium=referral&utm_campaign=sdk-swift), and you're told whether the crawler's owner stands behind that address:

```swift
let agent = req.headers.first(name: .userAgent)
let caller = try await client.lookup(req.visitor, userAgent: agent)
if caller.userAgent?.verdict == .spoofed { throw Abort(.forbidden) }
```

A crawler that proves itself is `.verified`. For the two that are left, `.unverifiable` and `.notBot`, see [the guide to crawlers](https://docs.vpndetection.io/guides/verify-crawlers?utm_source=readme&utm_medium=referral&utm_campaign=sdk-swift). Each new agent from an address is a lookup of its own, so send one only when it claims to be a crawler. `lookupBatch` takes them as `userAgents:`, a dictionary by address.

`verdict` is a struct with constants rather than an enum, because we may add to the list. A `switch` over it needs a `default`. The same goes for a plan's `tier` and a database's `standing`.

## What the client does by itself

| It | Unless you change it | In `Options` |
| --- | --- | --- |
| remembers answers | an hour, for the last 10,000 addresses | `cache: .init(maxEntries: 50_000, ttl: .seconds(21_600))`, or `nil` for none |
| tries again after a rate limit, a server error or a network failure | twice | `retries` |
| gives up on one try | after 30 seconds | `timeout` |
| sends a list in chunks of 1,000 | eight at a time | `concurrency` |
| answers a private address itself, with `isBogon` true | always, and at no cost | |
| sends through AsyncHTTPClient | | `transport` |

`lookup` takes `retries` and `timeout` as well, for one call. When many requests ask about one address at the same moment, one lookup answers them all. `client.isBogon("10.0.0.7")` is the private-address check alone.

On Apple's platforms you may prefer `URLSession`. Add Apple's [swift-openapi-urlsession](https://github.com/apple/swift-openapi-urlsession) and pass `transport: URLSessionTransport()`. That's fine for lookups. A database download begins with a redirect that the library has to follow itself, so there keep the default, or a transport that leaves redirects alone.

## How much of the quota is left

```swift
let account = try await client.myEntitlement()
print(account.plan.name, account.usage.requests, "of", account.usage.quota, "until", account.usage.windowEnd)
```

Lookups are refused once `requests` reaches `usage.hardLimit`. If that is `nil`, they never are. In code, test `plan.key`: the `name` is for people, and we may change it.

On a server, `client.myIP()` tells you which address your lookups leave from, which you'll want when you restrict a key to certain addresses. That's a lookup too, and a fresh one each time.

## Keep the list of Tor nodes on disk

Any key with the **Download databases** permission can fetch the Tor IP database, and this does it only when there is a new one:

```swift
import Vapor // brings SHA256 along. Without Vapor, import Crypto or CryptoKit
import VPNDetection

func refresh(_ client: VPNDetectionClient, _ file: URL) async throws -> Bool {
    let newest = try await client.database.checksums(id: "tor_ip_v1", format: .csvgz).sha256
    if let held = try? Data(contentsOf: file),
        SHA256.hash(data: held).map({ String(format: "%02x", $0) }).joined() == newest {
        return false
    }
    try await client.database.download("tor_ip_v1", format: .csvgz, to: file)
    return true
}
```

Run it once a day, and load the file again when it returns `true`. A download that breaks off leaves yesterday's file in place, and one that arrives whole takes the old file's place in one step, so a program that opens it finds one or the other. `timeout` ends the wait for a download to start and never the download itself. To take the bytes in another way, there is `downloadBytes` for a small file, a closure in place of the file's URL, called with each chunk, or `downloadURL` for the link alone, which soon expires.

`database.list()` has every database, with `standing == .licensed` on the ones you may download. For the rest, [ask us for an evaluation](https://vpndetection.io/contact?purpose=evaluation&subject=Evaluation+license&utm_source=readme&utm_medium=referral&utm_campaign=sdk-swift). When one of our webhooks names a build, pass it as `build:` within seven days and you get exactly that file. [The database API](https://docs.vpndetection.io/integrations/database-api?utm_source=readme&utm_medium=referral&utm_campaign=sdk-swift) and [the file formats](https://docs.vpndetection.io/database/formats?utm_source=readme&utm_medium=referral&utm_campaign=sdk-swift) have pages of their own.

## For apps that sign people in

If your users have VPNDetection accounts, they can sign in to your product with them. `client.oauth` has the calls, which leave your own key out of it, and [Keys and sign-in](https://docs.vpndetection.io/api/auth?utm_source=readme&utm_medium=referral&utm_campaign=sdk-swift#oauth-tokens) says what a token is good for.

### Sign in with OAuth (device flow)

This one is for a command line tool that we've registered, like our own. It prints a code, and the person types it into a page in their browser:

```swift
let device = try await client.oauth.deviceAuthorization(
    clientID: "your-client-id", scope: "account.read apikeys.read apikeys.reveal")
print("Open \(device.verificationURI) and enter \(device.userCode)")
let token = try await client.oauth.pollDeviceToken(device, clientID: "your-client-id")
```

The poll waits until they decide, or until you cancel its task. It throws `OauthError.accessDenied` for a no and `.expiredToken` when time runs out. `token.apikey` is the key they picked, or `nil` if there is none to show. `client.oauth.revoke` with the refresh token signs the tool out.

### Sign in with OAuth (authorization code)

Any other app goes through the browser and back:

```swift
let pkce = client.oauth.createPkce()
let page = try client.oauth.authorizationURL(
    clientID: clientID, redirectURI: redirect, codeChallenge: pkce.challenge,
    scope: "apikeys.use", state: state)
// Open page. The browser comes back to redirect with a code and your state.
let token = try await client.oauth.exchangeAuthorizationCode(
    code, clientID: clientID, codeVerifier: pkce.verifier, redirectURI: redirect)
```

If the state isn't the one you sent, stop there, and don't try a code twice, since it works once. The token holds no key. Our [MCP server](https://docs.vpndetection.io/integrations/mcp?utm_source=readme&utm_medium=referral&utm_campaign=sdk-swift) accepts it, and looks addresses up with the key that person chose.

### Register a client

`clientID` can be the https address where your app describes itself. Without one, ask for an ID:

```swift
let registration = try await client.oauth.register(
    redirectURIs: ["http://127.0.0.1:8765/callback"], clientName: "Your app")
```

Then use `registration.clientID` above. Redirect to https, or to http on a loopback address if the app runs on the person's computer (the port may change). An app that lost its ID before anyone approved it can ask for another.

## `nil` means nobody asked

A field that is `nil` isn't in your plan. It says nothing about the visitor.

```swift
friend.isResproxy ?? false // a no and a "not asked", as one
friend.isResproxy == nil   // only "not asked"
```

[Which rule needs which plan](https://docs.vpndetection.io/get-started/plans-and-fields?utm_source=readme&utm_medium=referral&utm_campaign=sdk-swift#a-missing-field-is-not-false).

## Other Libraries

There are official VPNDetection client libraries available for many languages including PHP, Python, Go, Java, Ruby, and many popular frameworks such as Django, Rails, and Laravel. See our GitHub at https://github.com/vpndetection-io for more.

## About VPNDetection

VPN Detection API: Accurate anonymity detection identifying VPNs, residential proxies, hosting servers, Tor nodes, CDNs, relays and more.

[<picture><source media="(prefers-color-scheme: dark)" srcset="https://s3.vpndetection.io/vpndetection-public/brand/logo-dark.svg"><img src="https://s3.vpndetection.io/vpndetection-public/brand/logo.svg" alt="VPNDetection" height="40"/></picture>](https://vpndetection.io/?utm_source=readme&utm_medium=referral&utm_campaign=sdk-swift)

## License

This project is licensed under the [MIT License](LICENSE).
