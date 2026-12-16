# Third-party notices

Shadowcat is an independent project. The upstream projects listed below do not sponsor or endorse it.

| Component | Use and modifications | License notice |
| --- | --- | --- |
| [sing-box v1.14.5](https://github.com/SagerNet/sing-box/tree/a6844a780ba173e189a018d0ac62df67cd50b8e9) | Libbox is built from the pinned source. The build adds [local proxy support](scripts/local_proxy.go) and [backports a heap profiling fix](scripts/libbox-oomprofile-go127.patch) from [v1.14.8](https://github.com/SagerNet/sing-box/tree/v1.14.8/experimental/libbox/internal/oomprofile). | [sing-box](docs/licenses/sing-box.txt) |
| [sing-box-for-apple](https://github.com/SagerNet/sing-box-for-apple/tree/4e3e8e12b43e52a268e64dd308d47ef63b9389f3) | Network Extension integration adapted for Shadowcat in [SingBoxPlatform.swift](ShadowcatTunnel/SingBoxPlatform.swift). | [sing-box-for-apple](docs/licenses/sing-box-for-apple.txt) |
| [sing-geoip](https://github.com/SagerNet/sing-geoip) | [China IP rule set](https://github.com/SagerNet/sing-geoip/blob/rule-set/geoip-cn.srs) and its generated IPv4/IPv6 complement. | [sing-geoip](docs/licenses/sing-geoip.txt) |
| [Sparkle 2.10.1](https://github.com/sparkle-project/Sparkle/tree/ab7d71291238df6e0492143b120c9b696a35f603) | Signed updates for the Developer ID distribution on macOS. | [Sparkle and bundled components](docs/licenses/Sparkle.txt) |

The Git blob ID of the included `Resources/geoip-cn.srs` is `d1afa5a327a469bbcca65151989a44974aa1330e`. Regenerate its complement from the repository root with the following command.

```sh
python3 scripts/geoip-complement.py Resources/geoip-cn.srs Resources/geoip-other.srs
```

The full [GNU General Public License, version 3](LICENSE) accompanies this source distribution.
