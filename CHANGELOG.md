# Changelog

What each release changed for you, newest first. Each line is a commit's summary, linked to its full description and diff. Releases before 4.3.2 are described by their release commits.

## 6.5.2 - 2026-12-31

### Fixes

- Fail at once, with the cause, when the API can't be reached ([`b3a2120`](https://github.com/vpndetection-io/sdk-swift/commit/b3a21202235e6f4d550974e53791974bce7a16d0))
- Open at most 64 HTTP/1.1 connections a host ([`335a860`](https://github.com/vpndetection-io/sdk-swift/commit/335a860d7401f417bffd131a461c2dd06a6d9009))
- A free plan's batch gets each answer when the lookups it waited on are canceled ([`1c7f3d3`](https://github.com/vpndetection-io/sdk-swift/commit/1c7f3d3513b742dcb0cefefb682dbb4da1b5ec8a))

## 6.5.1 - 2026-12-29

### Fixes

- Refuse a base URL with a bare @ past its host, which could send the key elsewhere ([`7d60131`](https://github.com/vpndetection-io/sdk-swift/commit/7d60131926bd014289ee2dfb3c54c897086e18ff))
- Printing a client shows no password that lands past the base URL's host ([`78fce6f`](https://github.com/vpndetection-io/sdk-swift/commit/78fce6fc6183ab95a17608765114497795c64379))
- Send more than eight requests at a time over HTTP/1.1 ([`3bdda26`](https://github.com/vpndetection-io/sdk-swift/commit/3bdda26d65f8bb07d0156226c480116260c5bf0a))
- A batch waiting on a cancelled one asks again in one batch ([`39bfc6a`](https://github.com/vpndetection-io/sdk-swift/commit/39bfc6adddbf0061224306d1a2369d48cf449bce))
- A host of brackets alone is an error, not a crash ([`06dc4b7`](https://github.com/vpndetection-io/sdk-swift/commit/06dc4b745174c3fb321de9036188eb0f6ab8984c))
- A batch error for a missing address carries the answer's own status ([`b9a2166`](https://github.com/vpndetection-io/sdk-swift/commit/b9a2166965fdfc906c788ec50ee546ce227398be))

## 6.5.0 - 2026-12-28

### Features

- Spec 2026.12.28: residential and mobile proxy details say how the address matched ([`c51a010`](https://github.com/vpndetection-io/sdk-swift/commit/c51a010fc9732b782310491f18353cc8a72d53ca))

### Fixes

- Keep over-long batch lines from failing the addresses sent with them ([`2a38efe`](https://github.com/vpndetection-io/sdk-swift/commit/2a38efef0f1692f5a20f94177aa70c9db88f70bf))
- A batch answer with a null results or errors fails its chunk, and is retried ([`9498bb2`](https://github.com/vpndetection-io/sdk-swift/commit/9498bb257edfb7040a43d57003e14e049eff513c))
- Download: a redirect to anything but a whole http or https link is a server error ([`e73a0aa`](https://github.com/vpndetection-io/sdk-swift/commit/e73a0aa8f5540942be61583018b3739604d22a7d))
- Read a good answer served under any 2xx status ([`a5d0050`](https://github.com/vpndetection-io/sdk-swift/commit/a5d0050637acaa33e88d8dbe5647b837ed4a6ffb))
- Take a base URL with an empty port after an IPv6 host again ([`86d0964`](https://github.com/vpndetection-io/sdk-swift/commit/86d0964f4c75f8db89d1497bc54bad07e45e4bf2))

## 6.4.2 - 2026-12-27

### Fixes

- Printing or dumping a client, a token or a sign-in shows no secret ([`f1e49ac`](https://github.com/vpndetection-io/sdk-swift/commit/f1e49ac229b83770e1ea7c10d6c69ce0524966fa))
- Download: no error holds any part of the signed link ([`2889b43`](https://github.com/vpndetection-io/sdk-swift/commit/2889b43a4bda4cea4c98f012234f53fba3f8f866))
- A port past 65535 in the base URL is a bad request, not a crash ([`70a72bb`](https://github.com/vpndetection-io/sdk-swift/commit/70a72bb79b7c3099aad3ff0a4ef2da17093fca01))

## 6.4.1 - 2026-12-26

### Fixes

- Refuse an IPv4 address written with leading zeros, such as 010.8.8.8 ([`c24cd62`](https://github.com/vpndetection-io/sdk-swift/commit/c24cd62f33cb40d5d40398b8313d500bee07a476))
- Refuse an answer that serves a member of a detail object as null ([`4cf073e`](https://github.com/vpndetection-io/sdk-swift/commit/4cf073e5d1a5a3a67eb4a456826388325b2f813b))

## 6.4.0 - 2026-12-25

### Fixes

- lookup refuses text that is no IP address, with nothing sent ([`fd5d29a`](https://github.com/vpndetection-io/sdk-swift/commit/fd5d29a4cfe43dfbf3adf669972e7d3e326a2ce9))
- Download: a link to a port past 65535 is a server error, not a crash ([`00c8913`](https://github.com/vpndetection-io/sdk-swift/commit/00c891321d18da262777e2e7d5d678977d07822c))
- Refuse an answer that serves a detail object or list as null ([`27268dc`](https://github.com/vpndetection-io/sdk-swift/commit/27268dcbb00b1e1dbefe6c328e1201f872ea084c))

## 6.3.0 - 2026-12-24

### Features

- Downloads and metadata carry every member the API serves ([`e46751a`](https://github.com/vpndetection-io/sdk-swift/commit/e46751a830bc427c62b2d5ede9bf78a2de141443))

### Fixes

- Refuse the text "myip" in lookup, which answered about your own address ([`08883ba`](https://github.com/vpndetection-io/sdk-swift/commit/08883bac1398357df9bbe36a13f7d839aa6612cd))
- Spec 2026.12.23: the API's descriptions rewritten, and the doc comments to match ([`4abe171`](https://github.com/vpndetection-io/sdk-swift/commit/4abe17176e45e81528bd78b6bcd34a711f716896))
- Download to a file: replace the old file in one step, never remove it first ([`f10fb73`](https://github.com/vpndetection-io/sdk-swift/commit/f10fb736a19814c5d3980973e9c49926bea1c2c0))
- Read a large AS number on a 32-bit platform without crashing ([`dbd8b5e`](https://github.com/vpndetection-io/sdk-swift/commit/dbd8b5ec933d81340cf148ec4dd699138ae77777))
- Cache: never mix an address's answer with another's user agent ([`ef46a0e`](https://github.com/vpndetection-io/sdk-swift/commit/ef46a0ec55c818e91cc62ff1076dbc66aa5254b7))
- Refuse an address whose :: stands for no group ([`e1e6b12`](https://github.com/vpndetection-io/sdk-swift/commit/e1e6b12eb4ae7b26249901c39fd17bbd331f1dc2))

## 6.2.4 - 2026-12-23

### Fixes

- Accept swift-crypto 5 ([`245ca5d`](https://github.com/vpndetection-io/sdk-swift/commit/245ca5daeb82934ae58c03d87c3a5a0d7bcbf771))

## 6.2.3 - 2026-12-23

### Fixes

- Raise the swift-nio-http2 and swift-nio-extras floors to 1.45.0 and 1.35.5 ([`57d04c2`](https://github.com/vpndetection-io/sdk-swift/commit/57d04c2117c495e5943431985e6e280708c2c875))
- Spec 2026.12.22.2: a spent quota, in place of an allowance ([`82debe0`](https://github.com/vpndetection-io/sdk-swift/commit/82debe045309b1de918ab136861539126d3741db))

## 6.2.2 - 2026-12-22

### Fixes

- Bogons: judge an IPv6 address without its zone ([`8ad440a`](https://github.com/vpndetection-io/sdk-swift/commit/8ad440add104af54d304603bb5f4f738d86ca947))
- Spec 2026.12.22: the ISP proxy confidence levels reworded ([`2a3e7f0`](https://github.com/vpndetection-io/sdk-swift/commit/2a3e7f08ba9805851f83c989179e6565d5df8c99))

## 6.2.1 - 2026-12-20

### Fixes

- Raise the swift-nio-ssl floor to 2.37.2 ([`848d50b`](https://github.com/vpndetection-io/sdk-swift/commit/848d50bbbb723ed8df3255595bc28fea8964ee2a))
- Raise the swift-crypto and swift-nio floors to 4.5.1 and 2.106.0 ([`4453cab`](https://github.com/vpndetection-io/sdk-swift/commit/4453cabaf0b0e88672e2a13205c15fcd5b95b6ec))
- Cache: one entry for every spelling of an IPv6 address ([`0c66757`](https://github.com/vpndetection-io/sdk-swift/commit/0c667572e7ce2a377deafd27d4406f7c3fad9dc4))
- Capped answer: say the organization's quota is used up ([`a3df30a`](https://github.com/vpndetection-io/sdk-swift/commit/a3df30ad312c740359bc5c2c194ddcfd0eeab9d5))
- Spec 2026.12.14.3: a paid plan answers its own fields ([`a721a8f`](https://github.com/vpndetection-io/sdk-swift/commit/a721a8f487ebdda37ce52df75eb0215e65128044))
- Spec 2026.12.14: an ISP proxy's medium confidence names no confirmed seller ([`66dc632`](https://github.com/vpndetection-io/sdk-swift/commit/66dc6320d6463c2da32d29043e929328273f1e8d))
- Spec 2026.12.06: a public proxy flag turns false 90 days after the last sighting ([`d0f2c24`](https://github.com/vpndetection-io/sdk-swift/commit/d0f2c2417491d10775ec75180ad4f2af579e9abf))
- Spec 2026.12.05.2: a proxy flag turns false 90 days after the last sighting ([`8985b08`](https://github.com/vpndetection-io/sdk-swift/commit/8985b0818b81f39b17f41b3010e7b59e82584ef5))

## 6.2.0 - 2026-12-05

### Features

- ISP Proxy IP: is_ispproxy and ispproxy on every answer ([`e0cb4a4`](https://github.com/vpndetection-io/sdk-swift/commit/e0cb4a44d988ba1c26578b7c57016b1df701e845))

## 6.1.0 - 2026-12-03

### Features

- Name the SDK and its version in every request's User-Agent ([`0f84974`](https://github.com/vpndetection-io/sdk-swift/commit/0f849743e4cc030384914006851ca1a44d281d4b))

### Fixes

- Carry the status of a 2xx other than a call's own 200 ([`f908560`](https://github.com/vpndetection-io/sdk-swift/commit/f90856075fb410fde4547ad2f5693e370d550783))
- Re-pin the spec to 2026.11.30: the identity's credential and the member list, and the cap's wording ([`c377833`](https://github.com/vpndetection-io/sdk-swift/commit/c37783347e39472518b52f270d331b87dc2bcf1a))

## 6.0.0 - 2026-11-29

### Breaking changes

- A capped answer throws quota_exceeded; trialExpired and vpn.method go; isVpn and Asn.type are Optional ([`53ac437`](https://github.com/vpndetection-io/sdk-swift/commit/53ac437f028a47b56857a5a728464237d590be86))

## 5.5.0 - 2026-11-29

### Features

- Read a free key's answer without is_vpn ([`8110aba`](https://github.com/vpndetection-io/sdk-swift/commit/8110aba5aadc421ce3036774139120522d8386d1))

## 5.4.0 - 2026-11-27

### Features

- Read a keyless answer without the AS's type ([`7080bfd`](https://github.com/vpndetection-io/sdk-swift/commit/7080bfd37084e8278a3840e8f4f9a7626a5f3b62))

## 5.3.1 - 2026-11-25

### Fixes

- README: one paid plan, Data; the entitlement example names it ([`becb133`](https://github.com/vpndetection-io/sdk-swift/commit/becb133e1c5fc7986e8f5559a6a3b3fb4c24d6e6))
- Spec 2026.11.25: doc comments name a paid plan, the entitlement example the Data plan ([`1d76b96`](https://github.com/vpndetection-io/sdk-swift/commit/1d76b963944f8a2e28f3794c02f7f87589760b08))
- Doc comments: a field is on a paid plan, and the plan key example is data_4 ([`e74534d`](https://github.com/vpndetection-io/sdk-swift/commit/e74534ddf393d497f00a69ae77d7721deae251e6))

## 5.3.0 - 2026-11-24

### Features

- Send a visitor's user agent with a lookup or a batch ([`9bf659a`](https://github.com/vpndetection-io/sdk-swift/commit/9bf659a04ff420a842266c73aa34d74936be94b1))

### Fixes

- Refuse a seen day that is no date in six details, and re-pin the spec to 2026.11.23 ([`70b9a63`](https://github.com/vpndetection-io/sdk-swift/commit/70b9a636ceb20f5d0012f64ab15233ab98e5a302))

## 5.2.0 - 2026-11-22

### Features

- Read is_bot and the bot detail of an answer ([`352ad73`](https://github.com/vpndetection-io/sdk-swift/commit/352ad7327859e7c0887ab210bfd88df155d53bf5))

### Fixes

- Require the AS's country and RPKI status, as the API always sends them ([`af1ed76`](https://github.com/vpndetection-io/sdk-swift/commit/af1ed7648c403927321d9a7243aba09eeb7d43a4))

## 5.1.0 - 2026-11-21

### Features

- Read the network, service, company and abuse members of an answer ([`c0db036`](https://github.com/vpndetection-io/sdk-swift/commit/c0db0363e4b3023f35624de480b616bbc275c599))

## 5.0.1 - 2026-11-19

### Fixes

- Cache a spent trial's or a reached cap's answer for a minute at most ([`cbde23f`](https://github.com/vpndetection-io/sdk-swift/commit/cbde23f250c62c4c851a89eda9bb80435741ed50))

## 5.0.0 - 2026-11-19

### Breaking changes

- Hand back a tier, standing, license type, format or outcome the API adds ([`6215ced`](https://github.com/vpndetection-io/sdk-swift/commit/6215cedfbf2b5e31a15ffb248024e1f6ea11783d))

## 4.15.0 - 2026-11-19

### Features

- Read cap_reached and the plan's name, and re-pin the spec to 2026.11.18 ([`b65b1cd`](https://github.com/vpndetection-io/sdk-swift/commit/b65b1cde410128ea79b2132edb983b2187671f35))

## 4.14.0 - 2026-11-14

### Features

- Re-pin the spec to 2026.11.14: is_bogon on every answer, and provider_name beside each provider ([`18f09eb`](https://github.com/vpndetection-io/sdk-swift/commit/18f09ebf092ceefe17766ed0fc638ba146e28dd9))

### Fixes

- Re-pin the spec to 2026.11.12: plainer words on the 401 and the batch rate limit ([`c0fc0ac`](https://github.com/vpndetection-io/sdk-swift/commit/c0fc0ac7d8debc5423b3d30427a9b09405477db1))
- Say that a batch request of one address is answered as its lookup ([`59a53bc`](https://github.com/vpndetection-io/sdk-swift/commit/59a53bc6e937db3858b00429fd4a7f35cb3ff2ca))

## 4.13.1 - 2026-11-11

### Fixes

- Say the free plan's daily trial and Unlimited, the free plan, and re-pin the spec ([`66ef212`](https://github.com/vpndetection-io/sdk-swift/commit/66ef21208f0086af1190a0fb2dfd563ba37e5da9))

## 4.13.0 - 2026-11-11

### Features

- Add trialExpired for a trial key's answers, and re-pin the spec ([`812853e`](https://github.com/vpndetection-io/sdk-swift/commit/812853eb1e96f838d05405bbf14e91988d8dc569))

## 4.12.2 - 2026-11-11

### Fixes

- Name the Unlimited tier and its terms, and re-pin the spec ([`ae30120`](https://github.com/vpndetection-io/sdk-swift/commit/ae30120afe6d779c2a0ea9d702cb857f14171fe4))

## 4.12.1 - 2026-11-11

### Fixes

- Re-pin the spec's 2026.11.11 rebuild: plainer words on lookups without a key ([`c1df33b`](https://github.com/vpndetection-io/sdk-swift/commit/c1df33b7258847a940e8588228681f13abd0b7c3))

## 4.12.0 - 2026-11-11

### Features

- Re-pin the spec to 2026.11.11: a lookup without a key answers more ([`7e2fb70`](https://github.com/vpndetection-io/sdk-swift/commit/7e2fb7096184b2ea8c1352676649a4cbb97e756b))

## 4.11.1 - 2026-11-08

### Fixes

- Restore 4.10's download signatures beside the build overloads ([`746df74`](https://github.com/vpndetection-io/sdk-swift/commit/746df746849ebe4b2e7eef81b885744edbbc0ba9))
- Hand back the download link exactly as served, its escapes intact ([`f5f8b4b`](https://github.com/vpndetection-io/sdk-swift/commit/f5f8b4bde2d522843026d0c99bf304b704f524b7))

## 4.11.0 - 2026-11-07

### Features

- Download the build a database.updated webhook names ([`9d5a968`](https://github.com/vpndetection-io/sdk-swift/commit/9d5a968a0d4d41386e5fd2736195cf5421a54e14))

### Fixes

- Re-pin the spec to 2026.11.05: the download's build parameter ([`e7a48b0`](https://github.com/vpndetection-io/sdk-swift/commit/e7a48b01211a938afa193efab0666b73722fc39a))
- Re-pin the spec to 2026.11.03: a proxy flag keeps its last values ([`13983ff`](https://github.com/vpndetection-io/sdk-swift/commit/13983ff9141357fa7c0cdfd49f9c56766d996531))
- Re-pin the spec to 2026.11.02: ID and IDs in its descriptions ([`6c27f70`](https://github.com/vpndetection-io/sdk-swift/commit/6c27f7011ec63948da813859db7f78cd0bdec01b))
- Re-pin the spec to 2026.11.02: two spent-allowance messages ([`a39095f`](https://github.com/vpndetection-io/sdk-swift/commit/a39095f9f62c17c2502d2aaef901e8428b358bd9))

## 4.10.3 - 2026-10-31

### Fixes

- Read each batch entry on its own, so one it cannot read fails only its address ([`b76d72a`](https://github.com/vpndetection-io/sdk-swift/commit/b76d72a710a751966f34eed788c28bc08a72e634))
- Refuse a per-call retries below zero before anything answers ([`7b163e0`](https://github.com/vpndetection-io/sdk-swift/commit/7b163e012658631b16d572bbc9d1d7f7b3c73439))

## 4.10.2 - 2026-10-27

### Fixes

- Read dates as RFC 3339 alone, and an empty license type as unreadable ([`2b95065`](https://github.com/vpndetection-io/sdk-swift/commit/2b9506582c576266f0872700e6c0a70b8442c6ba))

## 4.10.1 - 2026-10-26

### Fixes

- Re-pin the spec to 2026.10.25: Retry-After on myip's 429 ([`30bcac4`](https://github.com/vpndetection-io/sdk-swift/commit/30bcac4d4f86c583617a5471529cc7e17023e689))

## 4.10.0 - 2026-10-25

### Features

- Add oauth.register, for RFC 7591 dynamic client registration ([`5239c61`](https://github.com/vpndetection-io/sdk-swift/commit/5239c6164cd1082c4fd6a6cbc100e0837eecb35c))

## 4.9.0 - 2026-10-20

### Features

- Re-pin the spec to 2026.10.20: open on databases and downloads ([`fc6f259`](https://github.com/vpndetection-io/sdk-swift/commit/fc6f25908408438ac4c53d70f7b3c638e9705c50))
- Add location and asn to lookup results, a bogon's included ([`07eb748`](https://github.com/vpndetection-io/sdk-swift/commit/07eb7484f16f100364c8de12fdda9478ba562c11))

## 4.8.1 - 2026-10-19

### Fixes

- Trim the API key, and refuse one holding a control character ([`2755365`](https://github.com/vpndetection-io/sdk-swift/commit/275536558714f6d9c5f96bec9093fcfd548e5895))
- Read Retry-After strictly, and an unreadable 2xx as a retried server error ([`86eec82`](https://github.com/vpndetection-io/sdk-swift/commit/86eec82f9d632938960a344130cae1a43e3b1410))

## 4.8.0 - 2026-10-19

### Features

- Re-pin the spec to 2026.10.19: num_ports and num_proxies in the pubproxy detail ([`0a428df`](https://github.com/vpndetection-io/sdk-swift/commit/0a428df6d93892d912b80bda320fb2b2e01bc3a7))

## 4.7.0 - 2026-10-18

### Features

- Re-pin the spec to 2026.10.18: isPubproxy and the pubproxy detail ([`8f99fb7`](https://github.com/vpndetection-io/sdk-swift/commit/8f99fb7cc5750efe6e0a3ea2081e17df7fa88ea3))

## 4.6.0 - 2026-10-17

### Features

- Re-pin the spec to 2026.10.16: dynamic client registration ([`ab57bfc`](https://github.com/vpndetection-io/sdk-swift/commit/ab57bfc94106f1e57abba5f7423ebb575c05c0cc))

## 4.5.2 - 2026-10-16

### Fixes

- Re-pin the spec to 2026.10.15: descriptions in US spelling ([`596be5c`](https://github.com/vpndetection-io/sdk-swift/commit/596be5cabdf1462ed424c72f08cbfe77a6ab4ba9))

## 4.5.1 - 2026-10-10

### Fixes

- Re-pin the spec to 2026.10.09: rotating a key needs apikeys.reveal ([`34f173b`](https://github.com/vpndetection-io/sdk-swift/commit/34f173b035fd11f041425021bf64c18d18dbaad8))

## 4.5.0 - 2026-10-05

### Features

- Add the authorization code sign-in, with PKCE ([`7e2a4ca`](https://github.com/vpndetection-io/sdk-swift/commit/7e2a4ca43ef050de660868aaaccdf77f91012573))

### Fixes

- End the device poll's wait at the code's expiry, and never crash on its interval ([`9991cbb`](https://github.com/vpndetection-io/sdk-swift/commit/9991cbb45472196e4d95fbbdae3a8aeebbedcc67))
- Refuse an impossible poll timeout before the first wait ([`a67db7e`](https://github.com/vpndetection-io/sdk-swift/commit/a67db7e5054b3955a2ecd320818df20558452098))
- Wait out a Retry-After past 2^31 - 1 ms on the backoff ([`74d63e9`](https://github.com/vpndetection-io/sdk-swift/commit/74d63e907e83fee488f8523e553a39ca0ae93915))

## 4.4.3 - 2026-10-04

### Fixes

- Re-pin the spec to 2026.10.03: metadata needs no license ([`d0a2d7d`](https://github.com/vpndetection-io/sdk-swift/commit/d0a2d7d7e8079f83bdd6da3129bce68c594934fd))

## 4.4.2 - 2026-10-02

### Fixes

- Share one request per address across lookups and batches ([`9687c4d`](https://github.com/vpndetection-io/sdk-swift/commit/9687c4d14eba71c4367bba114cfbf01b51172352))
- Refuse an impossible per-call timeout before a bogon or cached answer ([`d88be7f`](https://github.com/vpndetection-io/sdk-swift/commit/d88be7fecfe9369b9f6559e72a06fa069fd53efc))

## 4.4.1 - 2026-09-30

### Fixes

- Judge an IPv4-mapped address as the IPv4 address it carries ([`faa9353`](https://github.com/vpndetection-io/sdk-swift/commit/faa9353f5c82a9a6d50414c18ad5686a65ffc0ad))
- Recognize 26 more reserved ranges as bogons, as the API does ([`5bdaede`](https://github.com/vpndetection-io/sdk-swift/commit/5bdaede26814a052ca63962b372e6776e8ce691b))
- Refuse an IPv6 address with a second :: run rather than reading it as one ([`45f12dd`](https://github.com/vpndetection-io/sdk-swift/commit/45f12ddc1d88754b09e5f9c41e46c6b3dc5ff7be))

## 4.4.0 - 2026-09-27

### Features

- Re-pin the spec to 2026.09.26, adding clientIdMetadataDocumentSupported ([`9a007e0`](https://github.com/vpndetection-io/sdk-swift/commit/9a007e0d2600c87d0d6ae5e02b40032c1ecc8dbf))

## 4.3.2 - 2026-09-22

### Fixes

- Re-pin the spec to 2026.09.21 ([`b6ae15f`](https://github.com/vpndetection-io/sdk-swift/commit/b6ae15fbab538f9b4bdd18f957efde5995698348))
