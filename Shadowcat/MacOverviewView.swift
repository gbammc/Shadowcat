#if os(macOS)
import SwiftUI

struct MacOverviewView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(AppRouter.self) private var router
    @EnvironmentObject private var store: ProxyStore
    @EnvironmentObject private var tunnel: TunnelController
    @EnvironmentObject private var diagnostics: TunnelDiagnostics
    @State private var missingPasswordIDs: Set<UUID> = []

    private var conduitState: TunnelConduitState {
        TunnelConduitState.resolve(
            store: store,
            tunnel: tunnel,
            diagnostics: diagnostics,
            needsReconnect: router.needsReconnect
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                MacSignalConduitCard(
                    conduitState: conduitState,
                    missingPasswordIDs: missingPasswordIDs
                )

                if let error = tunnel.error {
                    MacSurfaceCard(padding: 14, accentBorder: MacTheme.reject) {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.title3)
                                .foregroundStyle(MacTheme.reject)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("VPN 运行异常")
                                    .font(.headline)
                                Text(error)
                                    .font(.callout)
                                    .foregroundStyle(contrast == .increased ? .primary : .secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 8)
                            Button {
                                AppClipboard.copy(error)
                                router.showBanner(String(localized: "已复制错误信息"))
                            } label: {
                                Label("复制错误信息", systemImage: "doc.on.doc")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }

                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 16) {
                        leftColumn
                            .frame(minWidth: 300, maxWidth: .infinity)
                        rightColumn
                            .frame(minWidth: 300, maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    }
                    .fixedSize(horizontal: false, vertical: true)

                    VStack(alignment: .leading, spacing: 16) {
                        leftColumn
                        rightColumn
                    }
                }
            }
            .frame(maxWidth: 1120)
            .padding(22)
            .frame(maxWidth: .infinity)
        }
        .background(MacTheme.canvas)
        .scrollEdgeEffectStyle(.soft, for: .top)
        .navigationTitle("总览")
        .navigationSubtitle(store.activeProfileSubtitle)
        .task(id: store.state.nodes) {
            missingPasswordIDs = store.missingPasswordNodeIDs()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                tunnel.refreshStatus()
                if tunnel.isConnected && tunnel.localProxy == .unavailable {
                    tunnel.syncLocalProxy()
                }
            }
        }
    }

    private var leftColumn: some View {
        VStack(alignment: .leading, spacing: 16) {
            MacThroughputCard()
            if tunnel.isConnected {
                MacLocalProxyCard()
            }
        }
    }

    @ViewBuilder
    private var rightColumn: some View {
        if tunnel.isConnected {
            MacRecentActivityCard()
        } else {
            MacReadinessCard(missingPasswordIDs: missingPasswordIDs)
        }
    }
}

private struct MacSignalConduitCard: View {
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(AppRouter.self) private var router
    @EnvironmentObject private var store: ProxyStore
    @EnvironmentObject private var tunnel: TunnelController
    @EnvironmentObject private var diagnostics: TunnelDiagnostics

    let conduitState: TunnelConduitState
    let missingPasswordIDs: Set<UUID>

    private var markTone: ShadowcatPrismMark.Tone {
        switch conduitState {
        case .needsSetup, .ready: .idle
        case .transitioning: .transitioning
        case .connected(_, _, true): .drift
        case .connected: .active
        }
    }

    private var connectorState: ConduitConnector.State {
        switch conduitState {
        case .needsSetup, .ready, .transitioning: .idle
        case .connected(_, _, true): .drift
        case .connected: .active
        }
    }

    private var cardAccent: Color? {
        switch conduitState {
        case .connected(_, _, true): MacTheme.drift
        case .connected: MacTheme.proxy
        default: nil
        }
    }

    private var subtitleText: String {
        switch conduitState {
        case .needsSetup:
            return String(localized: "添加 Shadowsocks 节点或导入 sing-box 配置即可开始接管流量。")
        case .ready(let profileName):
            return String(localized: "配置方案「\(profileName)」已就绪，点按右侧即可连接。")
        case .transitioning:
            return String(localized: "正在与系统网络扩展同步隧道状态…")
        case .connected(let profileName, _, true):
            return String(localized: "方案「\(profileName)」已有新更改，重新连接后即可应用。")
        case .connected(let profileName, _, false):
            return String(localized: "按「\(profileName)」实时分拣本机流量。")
        }
    }

    private var localProxyActivePort: Int? {
        guard case .running(let port) = tunnel.localProxy else { return nil }
        return port
    }

    var body: some View {
        MacSurfaceCard(padding: 20, accentBorder: cardAccent) {
            VStack(alignment: .leading, spacing: 16) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center, spacing: 16) {
                        headerIdentity
                        Spacer(minLength: 16)
                        primaryActionControl
                            .fixedSize(horizontal: true, vertical: false)
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        headerIdentity
                        primaryActionControl
                    }
                }

                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center, spacing: 0) {
                        ingressStation
                            .frame(maxHeight: .infinity)
                        ConduitConnector(state: connectorState)
                        routingStation
                            .frame(maxHeight: .infinity)
                        ConduitConnector(state: connectorState)
                        egressStation
                            .frame(maxHeight: .infinity)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(12)
                    .background(MacTheme.recessedSurface, in: .rect(cornerRadius: 12))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12)
                            .strokeBorder(MacTheme.hairline, lineWidth: 1)
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        ingressStation
                        routingStation
                        egressStation
                    }
                    .padding(12)
                    .background(MacTheme.recessedSurface, in: .rect(cornerRadius: 12))
                }

                if conduitState.needsReconnect && tunnel.canDisconnect {
                    driftBanner
                }
            }
        }
    }

    private var headerIdentity: some View {
        HStack(alignment: .center, spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 12)
                    .fill(
                        conduitState.isConnected
                            ? MacTheme.tintFill(conduitState.accentColor, contrast: contrast)
                            : MacTheme.recessedSurface
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 12)
                            .strokeBorder(
                                conduitState.isConnected
                                    ? MacTheme.tintBorder(conduitState.accentColor, contrast: contrast)
                                    : MacTheme.hairline,
                                lineWidth: 1
                            )
                    }
                ShadowcatPrismMark(tone: markTone, size: 30)
            }
            .frame(width: 46, height: 46)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(conduitState.headline)
                        .font(.title2.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("vpn.status")

                    if case .transitioning = conduitState {
                        ProgressView()
                            .controlSize(.small)
                            .accessibilityHidden(true)
                    }
                }

                Text(subtitleText)
                    .font(.callout)
                    .foregroundStyle(contrast == .increased ? .primary : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private var primaryActionControl: some View {
        if tunnel.isActive {
            if tunnel.canDisconnect {
                Button {
                    router.disconnectTunnel(tunnel: tunnel)
                } label: {
                    Label(
                        tunnel.isConnected ? "断开连接" : "取消连接",
                        systemImage: tunnel.isConnected ? "stop.fill" : "xmark"
                    )
                    .frame(minHeight: 20)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .disabled(tunnel.isBusy)
                .accessibilityIdentifier("vpn.disconnect")
                .restoresAccessibilityFocus(.tunnelPrimaryAction)
            }
        } else if store.hasConfiguration {
            Button {
                router.connectActiveProfile(store: store, tunnel: tunnel)
            } label: {
                Label("连接 VPN", systemImage: "power")
                    .frame(minHeight: 20)
            }
            .buttonStyle(.borderedProminent)
            .tint(MacTheme.proxy)
            .controlSize(.large)
            .disabled(tunnel.isBusy)
            .accessibilityIdentifier("vpn.connect")
            .restoresAccessibilityFocus(.tunnelPrimaryAction)
        } else {
            HStack(spacing: 8) {
                Button {
                    router.importFromClipboard(store: store, returnFocusTo: .tunnelPrimaryAction)
                } label: {
                    Label("从剪贴板粘贴", systemImage: "doc.on.clipboard")
                }
                .buttonStyle(.borderedProminent)
                .tint(MacTheme.proxy)
                .controlSize(.large)
                .accessibilityIdentifier("vpn.add-node")
                .restoresAccessibilityFocus(.tunnelPrimaryAction)

                Menu {
                    Button("导入节点链接…", systemImage: "link.badge.plus") {
                        router.present(.linkImporter(), returnFocusTo: .tunnelPrimaryAction)
                    }
                    Button("添加 HTTPS 订阅…", systemImage: "dot.radiowaves.up.forward") {
                        router.present(.subscriptionEditor, returnFocusTo: .tunnelPrimaryAction)
                    }
                    Button("手动添加节点…", systemImage: "square.and.pencil") {
                        router.present(.createNode, returnFocusTo: .tunnelPrimaryAction)
                    }
                    Divider()
                    Button("导入 sing-box JSON…", systemImage: "doc.badge.plus") {
                        router.requestProfileFileImport(.rawSingBoxJSON)
                    }
                } label: {
                    Label("更多导入", systemImage: "square.and.arrow.down")
                }
                .controlSize(.large)
            }
        }
    }

    private var ingressStation: some View {
        conduitStation(
            kicker: "本机入口",
            kickerSymbol: "laptopcomputer",
            highlightBorder: nil
        ) {
            if let port = localProxyActivePort {
                MacStatusPill(text: "代理 :\(port)", symbol: "network", tint: MacTheme.direct)
            } else if tunnel.isConnected {
                MacStatusPill(text: "TUN 已接管", symbol: "checkmark.circle.fill", tint: MacTheme.direct)
            } else {
                Text("待命")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }
        } content: {
            Text(tunnel.isConnected ? "本机全部流量" : "本机 Mac 网络")
                .font(.headline)
                .lineLimit(1)
            Text(
                localProxyActivePort != nil
                    ? "TUN 虚拟网卡 + HTTP/SOCKS5"
                    : (tunnel.isConnected
                        ? (tunnel.onDemand ? "Packet Tunnel 接管中 · 按需连接已开启" : "Packet Tunnel 正在接管本机网络")
                        : "开启后由 Packet Tunnel 接管本机流量")
            )
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
    }

    private var routingStation: some View {
        let profile = store.profile
        let isManaged = profile?.rawFile == nil
        let enabledRules = profile?.rules.filter(\.enabled).count ?? 0
        let dnsLabel: String = {
            guard let profile else { return "—" }
            if profile.rawFile != nil { return String(localized: "JSON 自定") }
            return profile.dns == .custom && !profile.dnsURL.isEmpty ? profile.dnsURL : profile.dns.title
        }()

        return conduitStation(
            kicker: "分流引擎",
            kickerSymbol: "arrow.triangle.branch",
            highlightBorder: conduitState.needsReconnect ? MacTheme.drift : nil
        ) {
            if let profile, isManaged {
                Menu {
                    ForEach(RoutingMode.allCases, id: \.self) { mode in
                        Button {
                            var updated = profile
                            updated.routing = mode
                            do {
                                try store.updateProfile(updated)
                            } catch {
                                store.error = error.localizedDescription
                            }
                        } label: {
                            if profile.routing == mode {
                                Label(mode.title, systemImage: "checkmark")
                            } else {
                                Text(mode.title)
                            }
                        }
                    }
                    Divider()
                    Button("配置分流与规则…", systemImage: "slider.horizontal.3") {
                        router.macDestination = .routing
                    }
                } label: {
                    Text(profile.routing.title)
                        .font(.caption.weight(.semibold))
                }
                .menuStyle(.button)
                .controlSize(.small)
                .tint(MacTheme.proxy)
                .fixedSize()
                .accessibilityLabel("切换分流模式")
            } else if profile != nil {
                MacStatusPill(text: "高级 JSON", symbol: "doc.text", tint: .secondary)
            }
        } content: {
            Button {
                router.macDestination = .routing
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(isManaged ? "\(dnsLabel) DNS · \(enabledRules) 条规则" : (profile?.name ?? "未选择配置"))
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(
                        isManaged
                            ? (profile?.routing == .smart ? "局域网与中国 IP 直连，其余代理" : "局域网直连，公网流量全部代理")
                            : "按导入的 sing-box JSON 路由运行"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private var egressStation: some View {
        let profile = store.profile
        let isRaw = profile?.rawFile != nil
        let effective = activeNode(for: profile)
        let isMissingPassword = effective.map { missingPasswordIDs.contains($0.id) } ?? false
        let canProbe = effective.map {
            !missingPasswordIDs.contains($0.id) && router.canProbeNodeTag($0.tag, isConnected: tunnel.isConnected)
        } ?? false

        return conduitStation(
            kicker: "代理出口",
            kickerSymbol: "server.rack",
            highlightBorder: isMissingPassword ? MacTheme.drift : (conduitState.isConnected ? MacTheme.proxy : nil)
        ) {
            if isMissingPassword {
                MacStatusPill(text: "缺少密码", symbol: "exclamationmark.triangle.fill", tint: MacTheme.drift)
            } else if let effective, canProbe {
                Button {
                    diagnostics.test(effective.tag)
                } label: {
                    if diagnostics.isTesting(effective.tag) {
                        ProgressView().controlSize(.mini)
                    } else {
                        let status = compactLatencyLabel(for: effective.tag)
                        MacStatusPill(
                            text: status,
                            symbol: "speedometer",
                            tint: latencyTint(for: effective.tag)
                        )
                    }
                }
                .buttonStyle(.plain)
                .help("测试当前代理节点延迟")
            } else if !store.state.nodes.isEmpty, let profile, !isRaw {
                Text(profile.selection.title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }
        } content: {
            if isRaw, let profile {
                VStack(alignment: .leading, spacing: 4) {
                    Text(profile.name)
                        .font(.headline)
                        .lineLimit(1)
                    Button("提取节点到智能分流") {
                        do {
                            try store.copyShadowsocksNodes(from: profile)
                            router.showBanner(String(localized: "已提取节点并切换到智能分流"))
                        } catch {
                            store.error = error.localizedDescription
                        }
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                }
            } else if store.state.nodes.isEmpty {
                Button {
                    router.macDestination = .nodes
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("添加首个代理节点 →")
                            .font(.headline)
                            .foregroundStyle(MacTheme.proxy)
                            .lineLimit(1)
                        Text("支持 ss:// 链接或 HTTPS 订阅")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                Button {
                    router.present(.nodeQuickPicker, returnFocusTo: .activeNodeRow)
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 4) {
                            Text(egressHeadline(profile: profile, effective: effective))
                                .font(.headline)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(.secondary)
                        }
                        Text(egressSubtitle(profile: profile, effective: effective, isMissingPassword: isMissingPassword))
                            .font(.caption)
                            .foregroundStyle(isMissingPassword ? MacTheme.drift : .secondary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .restoresAccessibilityFocus(.activeNodeRow)
                .help("点按快速切换代理节点")
            }
        }
    }

    private var driftBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                .font(.title3)
                .foregroundStyle(MacTheme.drift)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("配置已更新，当前隧道仍沿用旧规则")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.primary)
                Text("重新连接后将立即应用新的分流、DNS 或节点策略。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            Button("立即重连生效") {
                router.reconnectActiveProfile(store: store, tunnel: tunnel)
            }
            .buttonStyle(.borderedProminent)
            .tint(MacTheme.drift)
            .disabled(tunnel.isBusy)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(MacTheme.tintFill(MacTheme.drift, contrast: contrast), in: .rect(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(MacTheme.tintBorder(MacTheme.drift, contrast: contrast), lineWidth: 1)
        }
    }

    private func conduitStation<Badge: View, Content: View>(
        kicker: LocalizedStringKey,
        kickerSymbol: String,
        highlightBorder: Color?,
        @ViewBuilder badge: () -> Badge,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Label(kicker, systemImage: kickerSymbol)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                badge()
            }
            VStack(alignment: .leading, spacing: 3) {
                content()
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 88, maxHeight: .infinity, alignment: .topLeading)
        .background(MacTheme.cardSurface, in: .rect(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(
                    highlightBorder.map { MacTheme.tintBorder($0, contrast: contrast) }
                        ?? MacTheme.hairline,
                    lineWidth: highlightBorder == nil ? 1 : 1.2
                )
        }
    }

    private func activeNode(for profile: ConnectionProfile?) -> ProxyNode? {
        guard let profile, profile.rawFile == nil else { return nil }
        if profile.selection == .latency {
            guard tunnel.isConnected, let selectedTag = diagnostics.selectedTag else { return nil }
            return store.state.nodes.first(where: { $0.tag == selectedTag })
        }
        return store.state.nodes.first(where: { $0.id == profile.selectedNode }) ?? store.state.nodes.first
    }

    private func egressHeadline(profile: ConnectionProfile?, effective: ProxyNode?) -> String {
        if profile?.selection == .latency {
            if let effective {
                return String(localized: "自动测速 · \(effective.name)")
            }
            return String(localized: "自动测速")
        }
        return effective?.name ?? String(localized: "选择节点")
    }

    private func compactLatencyLabel(for tag: String) -> String {
        guard diagnostics.hasProbe(tag) else { return String(localized: "测速") }
        let raw = diagnostics.probeStatus(tag)
        if raw.hasSuffix(" ms") { return raw }
        if raw == String(localized: "测试中…") { return raw }
        return String(localized: "超时")
    }

    private func egressSubtitle(profile: ConnectionProfile?, effective: ProxyNode?, isMissingPassword: Bool) -> String {
        if isMissingPassword {
            return String(localized: "此设备缺少密码，点按补填或切换节点")
        }
        if profile?.selection == .latency {
            return tunnel.isConnected
                ? String(localized: "自动测速优选 · 共 \(store.state.nodes.count) 个节点")
                : String(localized: "连接后从 \(store.state.nodes.count) 个节点自动择优")
        }
        if let effective {
            return "\(effective.endpoint) · \(effective.method)"
        }
        return String(localized: "共 \(store.state.nodes.count) 个可用节点")
    }

    private func latencyTint(for tag: String) -> Color {
        let status = diagnostics.probeStatus(tag)
        if status.hasSuffix(" ms"), let ms = Int(status.dropLast(3).trimmingCharacters(in: .whitespaces)) {
            if ms < 150 { return MacTheme.direct }
            if ms <= 400 { return MacTheme.drift }
            return .secondary
        }
        return diagnostics.hasProbe(tag) ? MacTheme.drift : MacTheme.proxy
    }
}

private struct MacThroughputCard: View {
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(MacLaunchAtLogin.self) private var launchAtLogin
    @EnvironmentObject private var tunnel: TunnelController
    @EnvironmentObject private var diagnostics: TunnelDiagnostics

    var body: some View {
        MacSurfaceCard(padding: 16) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("吞吐与连接策略")
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    if tunnel.onDemand {
                        MacStatusPill(text: "按需连接已开启", symbol: "bolt.horizontal.circle.fill", tint: MacTheme.proxy)
                    }
                }
                .frame(minHeight: 24)

                HStack(spacing: 12) {
                    throughputTile(
                        title: "累计下载",
                        symbol: "arrow.down.circle.fill",
                        tint: MacTheme.direct,
                        value: tunnel.isConnected ? diagnostics.download : "—"
                    )
                    throughputTile(
                        title: "累计上传",
                        symbol: "arrow.up.circle.fill",
                        tint: MacTheme.proxy,
                        value: tunnel.isConnected ? diagnostics.upload : "—"
                    )
                }

                Divider()

                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("按需连接")
                            .font(.body.weight(.medium))
                        Text("连接成功后可开启，网络切换时自动保持 VPN；手动断开会同步关闭。")
                            .font(.caption)
                            .foregroundStyle(contrast == .increased ? .primary : .secondary)
                    }
                    Spacer(minLength: 8)
                    Toggle("按需连接", isOn: Binding(
                        get: { tunnel.onDemand },
                        set: { enabled in
                            guard enabled != tunnel.onDemand else { return }
                            Task { await tunnel.setOnDemand(enabled) }
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .disabled(tunnel.isBusy || (!tunnel.isConnected && !tunnel.onDemand))
                }

                Divider()

                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("开机自动启动")
                                .font(.body.weight(.medium))
                            Text("登录 macOS 后自动启动，并按上次连接状态恢复。")
                                .font(.caption)
                                .foregroundStyle(contrast == .increased ? .primary : .secondary)
                        }
                        Spacer(minLength: 8)
                        Toggle("开机自动启动", isOn: Binding(
                            get: { launchAtLogin.isEnabled },
                            set: { enabled in
                                guard enabled != launchAtLogin.isEnabled else { return }
                                launchAtLogin.setEnabled(enabled)
                            }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                    }

                    if launchAtLogin.requiresApproval {
                        HStack(spacing: 8) {
                            Text("需要在系统设置的「登录项」中允许 Shadowcat。")
                                .font(.caption)
                                .foregroundStyle(MacTheme.drift)
                            Spacer(minLength: 4)
                            Button("前往系统设置") {
                                launchAtLogin.openLoginItemsSettings()
                            }
                            .buttonStyle(.link)
                            .font(.caption.weight(.medium))
                        }
                    } else if let errorMessage = launchAtLogin.errorMessage {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(MacTheme.drift)
                    }
                }
            }
        }
    }

    private func throughputTile(title: LocalizedStringKey, symbol: String, tint: Color, value: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label {
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(contrast == .increased ? .primary : .secondary)
            } icon: {
                Image(systemName: symbol)
                    .foregroundStyle(tint)
            }
            Text(verbatim: value)
                .font(.title2.weight(.semibold).monospacedDigit())
                .foregroundStyle(tunnel.isConnected ? .primary : .secondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MacTheme.recessedSurface, in: .rect(cornerRadius: 10))
        .accessibilityElement(children: .combine)
    }
}

private struct MacLocalProxyCard: View {
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(AppRouter.self) private var router
    @EnvironmentObject private var store: ProxyStore
    @EnvironmentObject private var tunnel: TunnelController
    @State private var portText = String(MacDesktopPreferences.localProxyPort())

    private var port: Int? {
        guard let value = Int(portText), LocalProxyCommand.portRange.contains(value) else { return nil }
        return value
    }

    private var activePort: Int? {
        guard case .running(let port) = tunnel.localProxy else { return nil }
        return port
    }

    var body: some View {
        MacSurfaceCard(padding: 16, accentBorder: activePort != nil ? MacTheme.direct : nil) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("本地代理（HTTP & SOCKS5）")
                            .font(.headline)
                            .accessibilityAddTraits(.isHeader)
                        Text("仅监听 127.0.0.1，无需密码，沿用当前分流规则。")
                            .font(.caption)
                            .foregroundStyle(contrast == .increased ? .primary : .secondary)
                    }
                    Spacer()
                    if tunnel.localProxy == .unavailable {
                        if tunnel.isUpdatingLocalProxy {
                            ProgressView().controlSize(.small)
                        } else {
                            HStack(spacing: 8) {
                                Button("重试") { tunnel.syncLocalProxy() }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                if tunnel.canDisconnect {
                                    Button("重连 VPN") {
                                        router.reconnectActiveProfile(store: store, tunnel: tunnel)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    .disabled(tunnel.isBusy)
                                }
                            }
                        }
                    } else {
                        Toggle("开启本地代理", isOn: Binding(
                            get: { activePort != nil },
                            set: { enabled in
                                guard enabled != (activePort != nil) else { return }
                                let requestedPort = port
                                Task { @MainActor in
                                    guard enabled != (activePort != nil) else { return }
                                    if !enabled {
                                        tunnel.stopLocalProxy()
                                    } else if let requestedPort {
                                        tunnel.startLocalProxy(port: requestedPort)
                                    }
                                }
                            }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .disabled(tunnel.isUpdatingLocalProxy || (activePort == nil && port == nil))
                        .onChange(of: activePort, initial: true) { _, value in
                            if let value { portText = String(value) }
                        }
                    }
                }

                if let activePort {
                    HStack(spacing: 8) {
                        copyChip("http://127.0.0.1:\(activePort)", banner: "已复制 HTTP 代理地址")
                        copyChip("socks5://127.0.0.1:\(activePort)", banner: "已复制 SOCKS5 代理地址")
                    }
                } else if tunnel.localProxy == .unavailable && !tunnel.isUpdatingLocalProxy {
                    Text("暂时无法读取本地代理状态。若刚更新应用，请重新连接 VPN 以加载新版网络扩展。")
                        .font(.caption)
                        .foregroundStyle(MacTheme.drift)
                } else if tunnel.localProxy != .unavailable {
                    HStack(spacing: 10) {
                        Text("监听端口")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        TextField("7890", text: $portText)
                            .textFieldStyle(.roundedBorder)
                            .monospacedDigit()
                            .frame(width: 96)
                            .disabled(tunnel.isUpdatingLocalProxy)
                        Text("范围 1024–65535")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    if port == nil {
                        Text("请输入 1024 到 65535 之间的端口号。")
                            .font(.caption)
                            .foregroundStyle(MacTheme.drift)
                    } else if let port, tunnel.localProxy == .startFailed(port: port) {
                        Text("端口 \(String(port)) 无法启动，请更换端口重试。")
                            .font(.caption)
                            .foregroundStyle(MacTheme.drift)
                    }
                }
            }
        }
    }

    private func copyChip(_ address: String, banner: String.LocalizationValue) -> some View {
        Button {
            AppClipboard.copy(address)
            router.showBanner(String(localized: banner))
        } label: {
            HStack(spacing: 6) {
                Text(verbatim: address)
                    .font(.caption.monospaced())
                    .lineLimit(1)
                Image(systemName: "doc.on.doc")
                    .font(.caption2)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(MacTheme.recessedSurface, in: .rect(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .help("点按复制 \(address)")
    }
}

private struct MacRecentActivityCard: View {
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(AppRouter.self) private var router
    @EnvironmentObject private var store: ProxyStore
    @EnvironmentObject private var diagnostics: TunnelDiagnostics

    private var managedProfile: ConnectionProfile? {
        guard let profile = store.profile, profile.rawFile == nil else { return nil }
        return profile
    }

    var body: some View {
        MacSurfaceCard(padding: 16, fillsHeight: true) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("近期流量判定")
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button {
                        router.macDestination = .activity
                    } label: {
                        HStack(spacing: 4) {
                            Text("全部实时活动")
                            Image(systemName: "arrow.right")
                                .font(.caption.weight(.semibold))
                        }
                        .font(.callout.weight(.medium))
                    }
                    .buttonStyle(.link)
                }

                let recent = Array(diagnostics.routes.prefix(6))
                if recent.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("等待网络请求进入隧道…")
                            .font(.callout.weight(.medium))
                        Text("浏览器或终端发出请求后，这里会实时显示命中规则与出口方向。")
                            .font(.caption)
                            .foregroundStyle(contrast == .increased ? .primary : .secondary)
                    }
                    .padding(.vertical, 16)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(recent.enumerated()), id: \.element.id) { index, route in
                            recentRouteRow(route)
                            if index < recent.count - 1 {
                                Divider()
                            }
                        }
                    }
                }
            }
        }
    }

    private func recentRouteRow(_ route: TunnelDiagnostics.Route) -> some View {
        let domain = route.domain
        let coverage = domain.flatMap { managedProfile?.proxyCoverage(for: $0) } ?? .notProxied
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: route.target.isEmpty ? route.resolvedOutboundLabel(nodes: store.state.nodes) : route.target)
                    .font(.callout.weight(.medium).monospaced())
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(verbatim: route.metadataSummary(nodes: store.state.nodes))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if route.isDirect, let domain, managedProfile != nil, coverage == .notProxied {
                Button {
                    addDomainToProxy(domain)
                } label: {
                    Label("加入代理", systemImage: "plus")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("将 \(domain.registrableSuffix) 写入当前分流方案首位代理规则")
            } else {
                MacStatusPill(
                    text: route.isDirect ? String(localized: "直连") : String(localized: "代理"),
                    symbol: route.isDirect ? "arrow.right" : "arrow.turn.up.right",
                    tint: route.isDirect ? MacTheme.direct : MacTheme.proxy
                )
            }
        }
        .padding(.vertical, 10)
    }

    private func addDomainToProxy(_ domain: ProxyDomain) {
        guard let profile = managedProfile else { return }
        switch profile.addingProxyDomain(domain, scope: .suffix) {
        case .unchanged(let target):
            router.showBanner(String(localized: "「\(target)」已在代理规则中"), symbol: "info.circle.fill")
        case .updated(let updated, let target):
            do {
                try store.updateProfile(updated)
                router.showBanner(String(localized: "已将「\(target)」加入代理"))
            } catch {
                store.error = error.localizedDescription
            }
        }
    }
}

private struct MacReadinessCard: View {
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(AppRouter.self) private var router
    @EnvironmentObject private var store: ProxyStore
    let missingPasswordIDs: Set<UUID>

    var body: some View {
        MacSurfaceCard(padding: 16, fillsHeight: true) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("连接前检查清单")
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Text("点按任意项直达设置")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                VStack(spacing: 8) {
                    readinessRow(
                        title: "配置方案",
                        value: store.profile?.name ?? String(localized: "未选择"),
                        ready: store.profile != nil,
                        symbol: "slider.horizontal.3"
                    ) {
                        router.macDestination = .profiles
                    }

                    let validCount = store.state.nodes.count - missingPasswordIDs.count
                    readinessRow(
                        title: "代理节点",
                        value: store.profile?.rawFile != nil
                            ? String(localized: "使用高级 JSON 内置出站")
                            : (store.state.nodes.isEmpty
                                ? String(localized: "尚未添加节点")
                                : (missingPasswordIDs.isEmpty
                                    ? String(localized: "\(validCount) 个节点可用")
                                    : String(localized: "\(validCount) 个可用 · \(missingPasswordIDs.count) 个缺密码"))),
                        ready: store.profile?.rawFile != nil || validCount > 0,
                        symbol: "server.rack"
                    ) {
                        router.macDestination = .nodes
                    }

                    let ruleCount = store.profile?.rules.filter(\.enabled).count ?? 0
                    readinessRow(
                        title: "分流与 DNS",
                        value: store.profile.map { profile in
                            profile.rawFile == nil
                                ? "\(profile.routing.title) · \(profile.dns.title) · \(ruleCount) 条规则"
                                : String(localized: "高级 sing-box JSON")
                        } ?? "—",
                        ready: true,
                        symbol: "arrow.triangle.branch"
                    ) {
                        router.macDestination = .routing
                    }

                    readinessRow(
                        title: "中国 IP 离线库",
                        value: store.state.geoIPUpdatedAt.map {
                            String(localized: "已就绪 · 更新于 \($0.formatted(date: .abbreviated, time: .omitted))")
                        } ?? String(localized: "内置离线可用"),
                        ready: true,
                        symbol: "square.stack.3d.up"
                    ) {
                        router.macDestination = .ruleSets
                    }
                }
            }
        }
    }

    private func readinessRow(
        title: LocalizedStringKey,
        value: String,
        ready: Bool,
        symbol: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(ready ? MacTheme.proxy : MacTheme.drift)
                    .frame(width: 28, height: 28)
                    .background(
                        MacTheme.tintFill(ready ? MacTheme.proxy : MacTheme.drift, contrast: contrast),
                        in: .rect(cornerRadius: 8)
                    )
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(verbatim: value)
                        .font(.caption)
                        .foregroundStyle(ready ? .secondary : MacTheme.drift)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Image(systemName: ready ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .foregroundStyle(ready ? MacTheme.direct : MacTheme.drift)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(MacTheme.recessedSurface, in: .rect(cornerRadius: 9))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
#endif
