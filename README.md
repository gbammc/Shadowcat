<p align="center">
  <img src="docs/images/icon.png" width="112" alt="Shadowcat">
</p>
<h1 align="center">Shadowcat</h1>
<p align="center">适用于 Mac、iPhone 和 iPad 的开源代理客户端</p>
<p align="center">
  <a href="https://alvinzhu.me/shadowcat/">官网</a> ·
  <a href="docs/guide.md">使用指南</a> ·
  <a href="docs/build.md">源码构建</a> ·
  <a href="https://github.com/gbammc/Shadowcat/issues">反馈问题</a> ·
  <a href="README.en.md">English</a>
</p>
<p align="center">
  <img alt="macOS 26+" src="https://img.shields.io/badge/macOS-26%2B-292533">
  <img alt="iOS 26.6+" src="https://img.shields.io/badge/iOS-26.6%2B-292533">
  <a href="https://github.com/SagerNet/sing-box/tree/v1.14.5"><img alt="sing-box 1.14.5" src="https://img.shields.io/badge/sing--box-1.14.5-6442df"></a>
  <a href="LICENSE"><img alt="GPL-3.0-or-later" src="https://img.shields.io/badge/license-GPL--3.0--or--later-08796c"></a>
</p>

![Shadowcat 在 Mac 和 iPhone 上的连接总览，使用示例数据](docs/images/overview.png)

Shadowcat 使用 SwiftUI 和 Apple Network Extension，基于 sing-box 处理网络流量。你可以先预演一个域名会走哪条规则，再从实时活动里看它实际用了哪个出口。

## 获取 Shadowcat

| 平台 | 系统要求 | 获取方式 |
| --- | --- | --- |
| Mac | Apple Silicon，macOS 26 或更高 | [从源码构建](docs/build.md)。签名安装包待发布，将提供于 [GitHub Releases](https://github.com/gbammc/Shadowcat/releases)。 |
| iPhone 和 iPad | iOS / iPadOS 26.6 或更高 | **仅通过 TestFlight 分发，测试尚未开放。** 邀请链接将公布在[官网](https://alvinzhu.me/shadowcat/#install)。 |

Shadowcat 不提供节点或订阅。请准备自己的 Shadowsocks 节点、HTTPS 订阅或兼容的 sing-box JSON 配置。

## 功能

- **节点管理** · 批量导入 `ss://` 链接或订阅，手动选择出口或交给自动测速。在支持的 iPhone 上可以扫码导入。
- **分流预演** · 按域名、IP、协议或规则集决定直连、代理或拒绝。在分流页输入域名或 IP，查看匹配顺序。
- **DNS 与 IPv6** · 每个配置可单独选择自动解析、FakeIP、真实 IP 或 HTTPS DoH，并设置 IPv6 策略。
- **实时活动** · 按域名、规则和出口筛选记录。从一条直连记录就能把域名加到代理规则。
- **Mac 集成** · 在菜单栏切换节点和分流模式。浏览器与命令行工具可共用只监听本机的 HTTP / SOCKS5 代理。

## 第一次连接

1. 在「节点」中点按「+」，导入节点或添加订阅。
2. 在「分流」中选择智能分流或全局代理。可先用 `192.168.1.1` 预演局域网流量的去向。
3. 回到「连接」（Mac 上为「总览」），发起连接并按系统提示授权。打开「活动」查看实际匹配结果。

[使用指南](docs/guide.md)涵盖配置迁移、DNS、规则集、本地代理和服务端部署。

## 开发

在安装完整 Xcode 和 Go 1.27.4 的 Apple Silicon Mac 上运行以下命令。

```sh
git clone https://github.com/gbammc/Shadowcat.git
cd Shadowcat
bash scripts/build-libbox.sh
open Shadowcat.xcodeproj
```

选择 `Shadowcat` scheme。模拟器可以查看界面，实际 VPN 连接需要签名与 Network Extension 权限。详见[构建、签名与测试](docs/build.md)。

## 参与贡献

欢迎通过 [Issues](https://github.com/gbammc/Shadowcat/issues) 提交复现步骤，或阅读[贡献指南](CONTRIBUTING.md)后发起 Pull Request。反馈前请移除节点链接、密码、订阅地址和可识别个人的日志。

## 许可证与致谢

Shadowcat 采用 [GNU GPL v3.0 或更新版本](LICENSE)（`GPL-3.0-or-later`）。感谢 [sing-box](https://github.com/SagerNet/sing-box)、[sing-box-for-apple](https://github.com/SagerNet/sing-box-for-apple)、[sing-geoip](https://github.com/SagerNet/sing-geoip) 和 [Sparkle](https://github.com/sparkle-project/Sparkle)。各组件的来源、修改和许可见[第三方声明](NOTICE.md)。
