# 参与 Shadowcat

## 报告问题

先搜索已有的 [Issues](https://github.com/gbammc/Shadowcat/issues)。请说明设备与系统版本、Shadowcat 版本或提交、复现步骤、预期结果和实际结果。分流问题请注明模式、DNS 和 IPv6 设置。

请用 `example.org` 或文档示例地址替换真实目标。节点链接包含密码，订阅链接可能包含令牌。不要提交真实配置、未脱敏的日志或签名文件。涉及安全漏洞时，请通过 [GitHub 私密漏洞报告](https://github.com/gbammc/Shadowcat/security/advisories/new)联系维护者。

## 提交代码

1. Fork 仓库，从 `master` 创建分支。按[构建指南](docs/build.md)生成 Libbox。
2. 每个 Pull Request 聚焦一项变更。新增界面文案请同步简体中文与英文，检查两种语言下的布局。
3. 运行与改动相关的测试。涉及 VPN 时，请区分模拟器界面检查、配置测试和签名设备上的真实连接。
4. 提交前移除本地签名配置和构建产物。说明动机、用户可见的变化、测试环境、结果和未验证项。界面变更可附使用示例数据的截图。

提交的代码需与项目的 [GPL-3.0-or-later 许可](LICENSE)兼容。引入外部代码时请保留来源与许可声明。
