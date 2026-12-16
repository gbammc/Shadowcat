# 构建与测试

[项目首页](../README.md) · [使用指南](guide.md)

## 开发环境

- Apple Silicon Mac，完整 Xcode，包含 macOS 26 和 iOS 26.6 或更高版本的 SDK。当前代码使用 Xcode 27.2 验证。
- Go 1.27.4、Git、Python 3。首次构建需要下载上游源码、Go 模块与 Swift Package 依赖。

在仓库根目录运行以下命令。

```sh
bash scripts/build-libbox.sh
open Shadowcat.xcodeproj
```

脚本校验 sing-box v1.14.5 的提交，在临时副本中应用补丁并编译 Libbox。产物为 `build/libbox/Libbox.xcframework`，包含 iOS 设备、模拟器和 arm64 macOS。若已缓存该版本的干净 Git 仓库，可用 `SHADOWCAT_SING_BOX_SOURCE` 指向它。不要用缺少本地代理接口的通用预编译框架替换。

## 在 Xcode 中运行

选择 `Shadowcat` scheme。日常开发由 App 自动嵌入 `ShadowcatTunnel`。iOS 模拟器可检查界面和离线配置，无法验证真实 VPN 流量。

若要在自己的设备上建立隧道，请在本地分支完成以下设置。

1. 选择自己的开发团队，为 App 和 Packet Tunnel 扩展注册不同的 Bundle ID。为两者启用 Network Extensions 中的 Packet Tunnel 和相同的 App Group。
2. 同步修改项目构建设置、各目标的 entitlements 和 `TunnelConfiguration.swift` 中的标识符。用 `git grep -n -e me.alvinzhu.Shadowcat -e 4Y65NZLKET` 核对引用。分发用的系统扩展还涉及 Info.plist、Mach 服务名和 `CommandConnection.swift` 的签名条件。替换团队标识后保留签名校验。
3. 选择匹配的开发描述文件或启用自动签名。首次运行时按系统提示授权 VPN。开发设备请使用测试节点，并注意与已有安装共享数据的风险。

只检查编译时，可在终端使用以下命令。

```sh
xcodebuild -project Shadowcat.xcodeproj -scheme Shadowcat -configuration Debug \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
xcodebuild -project Shadowcat.xcodeproj -scheme Shadowcat -configuration Release \
  -destination 'platform=macOS,arch=arm64' CODE_SIGNING_ALLOWED=NO build
```

## 测试

```sh
bash scripts/test-ipv6.sh
bash scripts/build-libbox.sh --test-local-proxy
```

第一项测试使用生成的 Libbox，检查旧配置迁移、序列化和 48 组分流、DNS、节点与 IPv6 组合。第二项启动临时本机服务，检查 HTTP 与 SOCKS5、端口冲突和已有连接的连续性。两项测试均不依赖正在运行的 VPN。

## 维护者发布流程

iOS 和 iPadOS 仅通过 TestFlight 分发。不要将 IPA、证书、描述文件、密钥或公证凭据提交到仓库或 Releases。

Mac 公开安装包使用 Developer ID 签名与独立的系统扩展。项目源码中的版本号用于准备下一版，已发布的安装包以 [GitHub Releases](https://github.com/gbammc/Shadowcat/releases) 为准。

1. 以 Release 方式分别构建 `Shadowcat` 与 `ShadowcatSystemTunnel`。确认两个目标的版本与构建号一致，准备 App 和系统扩展各自的 Developer ID 描述文件。使用 Sparkle 依赖内的 `bin` 工具以及与应用对应的 Sparkle 签名密钥。
2. 设置 `SHADOWCAT_DEVELOPER_ID` 为签名身份。设置下列变量以指向构建产物、描述文件、Sparkle 工具、空输出目录及已有的公证钥匙串配置。公证状态必须为 `Accepted` 才可继续装订票据。

```sh
bash scripts/package-github-macos.sh "$APP" "$SYSTEM_EXTENSION" \
  "$APP_PROFILE" "$EXTENSION_PROFILE" "$SPARKLE_TOOLS" "$OUTPUT"
ditto -c -k --keepParent "$OUTPUT/Shadowcat.app" "$OUTPUT/notarize.zip"
xcrun notarytool submit "$OUTPUT/notarize.zip" --keychain-profile "$NOTARY_PROFILE" --wait
```

3. 装订票据并验证。将版本变量设为应用的实际短版本号，例如 `1.0.4`。

```sh
xcrun stapler staple "$OUTPUT/Shadowcat.app"
xcrun stapler validate "$OUTPUT/Shadowcat.app"
spctl --assess --type execute -vv "$OUTPUT/Shadowcat.app"
ARCHIVE="$OUTPUT/Shadowcat-$VERSION-macOS-arm64.tar.xz"
python3 scripts/archive-github-macos.py "$OUTPUT/Shadowcat.app" "$ARCHIVE"
(cd "$OUTPUT" && shasum -a 256 "$(basename "$ARCHIVE")" > "Shadowcat-$VERSION-macOS-arm64.sha256")
```

4. 验证解压后的签名、扩展授权、连接和断开。将安装包、校验文件与对应源码发布在 `v$VERSION` 标签下，保持安装包文件名不变。再用 Markdown 版本说明生成更新源，核对公开下载地址、签名与版本号，把已签名的 XML 原样提交到 `master`。

```sh
python3 scripts/generate-github-appcast.py "$ARCHIVE" "$SPARKLE_TOOLS/sign_update" \
  releases/appcast.xml --notes "$NOTES"
```

公开版 Sparkle 更新从公开地址获取签名文件，无需 GitHub 令牌。旧私有版用户请在升级前从「配置更新凭据…」移除旧凭据，并在 GitHub 撤销不再使用的令牌。首次迁移请手动安装已签名的公开版。
