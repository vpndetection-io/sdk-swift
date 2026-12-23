// swift-tools-version: 6.1

import PackageDescription

let package = Package(
    name: "VPNDetection",
    // Swift concurrency ships in the OS from these releases rather than through
    // the back-deployment shim, and `Duration` (the cache TTL and the honored
    // `Retry-After`) arrives in the same set.
    platforms: [
        .macOS(.v13), .iOS(.v16), .tvOS(.v16), .watchOS(.v9), .visionOS(.v1),
    ],
    products: [
        .library(name: "VPNDetection", targets: ["VPNDetection"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-openapi-generator", from: "1.13.1"),
        .package(url: "https://github.com/apple/swift-openapi-runtime", from: "1.12.1"),
        .package(url: "https://github.com/apple/swift-http-types", from: "1.4.0"),
        .package(url: "https://github.com/swift-server/swift-openapi-async-http-client", from: "1.5.0"),
        .package(url: "https://github.com/swift-server/async-http-client", from: "1.36.1"),
        // TLS for every request, already in the graph via async-http-client,
        // whose own floor is 2.30.0. The floor is 2.37.2, which fixes
        // GHSA-xfxg-9975-pc2j.
        .package(url: "https://github.com/apple/swift-nio-ssl", from: "2.37.2"),
        // HTTP/2 for every request, already in the graph via async-http-client,
        // whose own floor is 1.36.0. The floor is 1.45.0, which fixes
        // GHSA-xvr7-p2c6-j83w, GHSA-4px2-pw77-vc85 and GHSA-q3g2-m552-3r9c.
        .package(url: "https://github.com/apple/swift-nio-http2", from: "1.45.0"),
        // Compression and SOCKS for the transport, already in the graph via
        // async-http-client, whose own floor is 1.26.0. The floor is 1.35.5,
        // which fixes GHSA-6ph5-fww6-vfwv, GHSA-mq2p-gh4h-r8p6,
        // GHSA-hxjr-58fq-5qcv and GHSA-phfq-74wg-p8mw.
        .package(url: "https://github.com/apple/swift-nio-extras", from: "1.35.5"),
        // SHA-256 for the PKCE challenge, which Foundation lacks on Linux.
        // Already in the graph via async-http-client. The floor is 4.5.1,
        // which fixes GHSA-8q93-f6xh-4f6f. 5.1.2 fixes GHSA-rch3-xxjq-365j,
        // GHSA-jwv7-rv4f-rff2 and GHSA-c24m-vphm-p22w, none of them in SHA-256,
        // and needs Swift 6.2, so the floor stays where 6.1 can resolve it.
        .package(url: "https://github.com/apple/swift-crypto", "4.5.1"..<"6.0.0"),
        // Test only: a pair of local HTTP origins that prove the download
        // endpoint's redirect is never followed. Already in the graph via
        // async-http-client, so declaring it costs a consumer nothing. The
        // floor is 2.106.0, which fixes GHSA-jxv2-8c92-h44j and
        // GHSA-f9ww-2gg7-g965.
        .package(url: "https://github.com/apple/swift-nio", from: "2.106.0"),
    ],
    targets: [
        .target(
            name: "VPNDetection",
            dependencies: [
                .product(name: "OpenAPIRuntime", package: "swift-openapi-runtime"),
                .product(name: "HTTPTypes", package: "swift-http-types"),
                .product(name: "OpenAPIAsyncHTTPClient", package: "swift-openapi-async-http-client"),
                .product(name: "AsyncHTTPClient", package: "async-http-client"),
                .product(name: "Crypto", package: "swift-crypto"),
                .product(name: "NIOSSL", package: "swift-nio-ssl"),
                .product(name: "NIOHTTP2", package: "swift-nio-http2"),
                .product(name: "NIOHTTPCompression", package: "swift-nio-extras"),
            ],
            plugins: [
                .plugin(name: "OpenAPIGenerator", package: "swift-openapi-generator"),
            ],
        ),
        .testTarget(
            name: "VPNDetectionTests",
            dependencies: [
                "VPNDetection",
                .product(name: "AsyncHTTPClient", package: "async-http-client"),
                .product(name: "OpenAPIAsyncHTTPClient", package: "swift-openapi-async-http-client"),
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "NIOHTTP1", package: "swift-nio"),
                .product(name: "NIOPosix", package: "swift-nio"),
            ],
        ),
    ],
)
