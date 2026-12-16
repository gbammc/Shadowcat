<p align="center"><img src="docs/images/icon.png" width="112" alt="Shadowcat"></p>
<h1 align="center">Shadowcat</h1>
<p align="center">An open-source proxy client for Mac, iPhone and iPad</p>
<p align="center">
  <a href="https://alvinzhu.me/shadowcat/">Website</a> ·
  <a href="https://github.com/gbammc/Shadowcat/issues">Issues</a> ·
  <a href="README.md">简体中文</a>
</p>

![Mac and iPhone connection views with sample data](docs/images/overview.png)

Shadowcat uses SwiftUI, Apple Network Extension and sing-box. Preview how a domain or IP matches your routing rules, then inspect live connections to see which outbound handled the request.

## Availability

| Platform | Requirements | Distribution |
| --- | --- | --- |
| Mac | Apple Silicon, macOS 26+ | Build from source. A signed installer is pending and will be published on [GitHub Releases](https://github.com/gbammc/Shadowcat/releases). |
| iPhone and iPad | iOS or iPadOS 26.6+ | **TestFlight only. Testing is not open yet.** Check the [website](https://alvinzhu.me/shadowcat/#install) for availability. |

Bring your own Shadowsocks node, HTTPS subscription or compatible sing-box JSON configuration. Shadowcat does not supply servers or subscriptions.

## Features

- Import one or more `ss://` links, refresh subscriptions, or scan a QR code on supported iPhones. Select a node manually or use latency-based selection.
- Choose smart or global routing. Match domains, IP ranges, protocols or rule sets and preview the result before connecting.
- Configure automatic DNS, FakeIP, real IP or DNS over HTTPS and set IPv6 preferences per profile.
- Search live activity and turn a domain from a connection record into a routing rule.
- Switch nodes from the Mac menu bar and share a loopback HTTP and SOCKS5 proxy across local tools.

## Getting started

Add a node in **Nodes**, review the policy in **Routing**, then connect from the overview and approve the system VPN prompt. Use **Activity** to inspect actual connections. See the [detailed guide in Chinese](docs/guide.md).

## Build and test

Use an Apple Silicon Mac with full Xcode, the appropriate platform SDKs and Go 1.27.4.

```sh
git clone https://github.com/gbammc/Shadowcat.git
cd Shadowcat
bash scripts/build-libbox.sh
open Shadowcat.xcodeproj
```

Select the `Shadowcat` scheme. The simulator supports UI development. For a working VPN you need your own signing team, bundle identifiers, shared App Group and Packet Tunnel entitlement. Keep the identifiers in the project, entitlements, Swift sources and extension plists in sync. See [build notes in Chinese](docs/build.md).

```sh
bash scripts/test-ipv6.sh
bash scripts/build-libbox.sh --test-local-proxy
```

## Contributing

[Issues](https://github.com/gbammc/Shadowcat/issues) and pull requests are welcome. Include the platform, version and steps to reproduce. Remove node URLs, credentials, subscriptions and personal data from logs and screenshots.

## License

[GNU GPL v3.0 or later](LICENSE) (`GPL-3.0-or-later`). See [third-party notices](NOTICE.md) for upstream sources and licenses.
