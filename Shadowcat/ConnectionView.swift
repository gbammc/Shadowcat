import SwiftUI

#if os(iOS)
struct ConnectionView: View {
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
            VStack(alignment: .leading, spacing: 16) {
                IOSSignalConduitCard(
                    conduitState: conduitState,
                    missingPasswordIDs: missingPasswordIDs
                )

                if let error = tunnel.error {
                    SurfaceCard(padding: 14, cornerRadius: 16, accentBorder: ShadowcatTheme.reject) {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.title3)
                                .foregroundStyle(ShadowcatTheme.reject)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("VPN 错误")
                                    .font(.headline)
                                Text(error)
                                    .font(.subheadline)
                                    .foregroundStyle(contrast == .increased ? .primary : .secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                Button {
                                    AppClipboard.copy(error)
                                    router.showBanner(String(localized: "已复制错误信息"))
                                } label: {
                                    Label("复制错误信息", systemImage: "doc.on.doc")
                                        .font(.caption.weight(.medium))
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .padding(.top, 4)
                            }
                            Spacer(minLength: 0)
                        }
                    }
                }

                IOSThroughputCard()

                if tunnel.isConnected {
                    IOSRecentActivityCard()
                } else {
                    IOSReadinessCard(missingPasswordIDs: missingPasswordIDs)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(ShadowcatTheme.canvas)
        .scrollEdgeEffectStyle(.soft, for: .top)
        .navigationTitle(Text(verbatim: "Shadowcat"))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                ProfileMenuButton(style: .toolbarPill)
            }
        }
        .task(id: store.state.nodes) {
            missingPasswordIDs = store.missingPasswordNodeIDs()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                tunnel.refreshStatus()
            }
        }
    }
}

private struct IOSSignalConduitCard: View {
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var typeSize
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
        case .connected(_, _, true): ShadowcatTheme.drift
        case .connected: ShadowcatTheme.proxy
        default: nil
        }
    }

    private var subtitleText: String {
        switch conduitState {
        case .needsSetup:
            return String(localized: "添加节点或导入配置后开始接管流量")
        case .ready(let profileName):
            return String(localized: "方案「\(profileName)」已就绪")
        case .transitioning:
            return String(localized: "正在同步系统隧道状态…")
        case .connected(let profileName, _, true):
            return String(localized: "方案「\(profileName)」有未应用更改")
        case .connected(let profileName, _, false):
            return String(localized: "方案「\(profileName)」实时分拣中")
        }
    }

    var body: some View {
        SurfaceCard(padding: 18, cornerRadius: 20, accentBorder: cardAccent) {
            VStack(alignment: .leading, spacing: 14) {
                headerIdentity

                VStack(spacing: 0) {
                    ingressStation
                    ConduitConnector(state: connectorState, axis: .vertical)
                        .frame(maxWidth: .infinity)
                    routingStation
                    ConduitConnector(state: connectorState, axis: .vertical)
                        .frame(maxWidth: .infinity)
                    egressStation
                }
                .padding(10)
                .background(ShadowcatTheme.recessedSurface, in: .rect(cornerRadius: 14))
                .overlay {
                    RoundedRectangle(cornerRadius: 14)
                        .strokeBorder(ShadowcatTheme.hairline, lineWidth: 1)
                }

                if conduitState.needsReconnect && tunnel.canDisconnect {
                    driftBanner
                }

                primaryActionControl
            }
        }
    }

    private var headerIdentity: some View {
        HStack(alignment: .center, spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 12)
                    .fill(
                        conduitState.isConnected
                            ? ShadowcatTheme.tintFill(conduitState.accentColor, contrast: contrast)
                            : ShadowcatTheme.recessedSurface
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 12)
                            .strokeBorder(
                                conduitState.isConnected
                                    ? ShadowcatTheme.tintBorder(conduitState.accentColor, contrast: contrast)
                                    : ShadowcatTheme.hairline,
                                lineWidth: 1
                            )
                    }
                ShadowcatPrismMark(tone: markTone, size: 30)
            }
            .frame(width: 46, height: 46)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(conduitState.headline)
                        .font(.title3.weight(.semibold))
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                        .minimumScaleFactor(0.9)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("vpn.status")

                    if case .transitioning = conduitState {
                        ProgressView()
                            .controlSize(.small)
                            .accessibilityHidden(true)
                    }
                }

                Text(subtitleText)
                    .font(.subheadline)
                    .foregroundStyle(contrast == .increased ? .primary : .secondary)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                    .truncationMode(.tail)
            }
        }
    }

    private var ingressStation: some View {
        conduitStation(
            kicker: "本机入口",
            kickerSymbol: "iphone",
            highlightBorder: nil
        ) {
            if tunnel.isConnected {
                StatusPill(text: "TUN 已接管", symbol: "checkmark.circle.fill", tint: ShadowcatTheme.direct)
            } else {
                Text("待命")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }
        } content: {
            VStack(alignment: .leading, spacing: 3) {
                Text(tunnel.isConnected ? "本机全部流量" : "本机 iPhone 网络")
                    .font(.headline)
                    .lineLimit(1)
                Text(
                    tunnel.isConnected
                        ? (tunnel.onDemand ? "Packet Tunnel 接管 · 按需连接已开启" : "Packet Tunnel 接管本机网络")
                        : "开启后由 Packet Tunnel 接管"
                )
                .font(.caption)
                .foregroundStyle(contrast == .increased ? .primary : .secondary)
                .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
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
            highlightBorder: conduitState.needsReconnect ? ShadowcatTheme.drift : nil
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
                } label: {
                    HStack(spacing: 4) {
                        Text(profile.routing.title)
                            .font(.caption.weight(.semibold))
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 9, weight: .bold))
                    }
                    .foregroundStyle(ShadowcatTheme.proxy)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(ShadowcatTheme.tintFill(ShadowcatTheme.proxy, contrast: contrast), in: Capsule())
                    .overlay {
                        Capsule()
                            .strokeBorder(ShadowcatTheme.tintBorder(ShadowcatTheme.proxy, contrast: contrast), lineWidth: 0.75)
                    }
                }
                .accessibilityLabel("切换分流模式")
            } else if profile != nil {
                StatusPill(text: "高级 JSON", symbol: "doc.text", tint: .secondary)
            }
        } content: {
            Button {
                router.openRoutingForActiveProfile()
            } label: {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(isManaged ? "\(dnsLabel) DNS · \(enabledRules) 条规则" : (profile?.name ?? "未选择配置"))
                            .font(.headline)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text(
                            isManaged
                                ? "分流与 DNS · IPv6 \(profile?.ipv6Policy.title ?? "")"
                                : "按导入的 sing-box JSON 路由运行"
                        )
                        .font(.caption)
                        .foregroundStyle(contrast == .increased ? .primary : .secondary)
                        .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("分流与 DNS")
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
            highlightBorder: isMissingPassword ? ShadowcatTheme.drift : (conduitState.isConnected ? ShadowcatTheme.proxy : nil)
        ) {
            if isMissingPassword {
                StatusPill(text: "缺少密码", symbol: "exclamationmark.triangle.fill", tint: ShadowcatTheme.drift)
            } else if let effective, canProbe {
                Button {
                    diagnostics.test(effective.tag)
                } label: {
                    if diagnostics.isTesting(effective.tag) {
                        ProgressView().controlSize(.mini)
                    } else {
                        StatusPill(
                            text: compactLatencyLabel(for: effective.tag),
                            symbol: "speedometer",
                            tint: latencyTint(for: effective.tag)
                        )
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("测试当前代理节点延迟")
            } else if !store.state.nodes.isEmpty, let profile, !isRaw {
                Text(profile.selection.title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }
        } content: {
            if isRaw, let profile {
                VStack(alignment: .leading, spacing: 6) {
                    Text(profile.name)
                        .font(.headline)
                        .lineLimit(1)
                    Button("提取 Shadowsocks 节点到智能分流") {
                        do {
                            try store.copyShadowsocksNodes(from: profile)
                            router.showBanner(String(localized: "已提取节点并切换到智能分流"))
                        } catch {
                            store.error = error.localizedDescription
                        }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(ShadowcatTheme.proxy)
                }
            } else if store.state.nodes.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text("尚未添加节点")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Text("支持 ss:// 链接、二维码或 HTTPS 订阅")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
            } else {
                Button {
                    router.present(.nodeQuickPicker, returnFocusTo: .activeNodeRow)
                } label: {
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(egressHeadline(profile: profile, effective: effective))
                                .font(.headline)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text(egressSubtitle(profile: profile, effective: effective, isMissingPassword: isMissingPassword))
                                .font(.caption)
                                .foregroundStyle(isMissingPassword ? ShadowcatTheme.drift : .secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                    .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .restoresAccessibilityFocus(.activeNodeRow)
                .accessibilityLabel("代理节点")
            }
        }
    }

    private var driftBanner: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                    .font(.title3)
                    .foregroundStyle(ShadowcatTheme.drift)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("配置已更新，当前隧道仍沿用旧规则")
                        .font(.subheadline.weight(.semibold))
                    Text("重新连接后将立即应用新的分流、DNS 或节点策略。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Button {
                router.reconnectActiveProfile(store: store, tunnel: tunnel)
            } label: {
                Label("立即重连生效", systemImage: "arrow.triangle.2.circlepath")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(ShadowcatTheme.drift)
            .controlSize(.regular)
            .disabled(tunnel.isBusy)
        }
        .padding(12)
        .background(ShadowcatTheme.tintFill(ShadowcatTheme.drift, contrast: contrast), in: .rect(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(ShadowcatTheme.tintBorder(ShadowcatTheme.drift, contrast: contrast), lineWidth: 1)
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
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 24)
                }
                .buttonStyle(.bordered)
                .controlSize(typeSize.isAccessibilitySize ? .regular : .large)
                .disabled(tunnel.isBusy)
                .accessibilityIdentifier("vpn.disconnect")
                .restoresAccessibilityFocus(.tunnelPrimaryAction)
            } else {
                Button {} label: {
                    Label("正在断开…", systemImage: "stop.fill")
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 24)
                }
                .buttonStyle(.bordered)
                .controlSize(typeSize.isAccessibilitySize ? .regular : .large)
                .disabled(true)
            }
        } else if store.hasConfiguration {
            Button {
                router.connectActiveProfile(store: store, tunnel: tunnel)
            } label: {
                Label("连接 VPN", systemImage: "power")
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 24)
            }
            .buttonStyle(.borderedProminent)
            .tint(ShadowcatTheme.proxyFill)
            .controlSize(typeSize.isAccessibilitySize ? .regular : .large)
            .disabled(tunnel.isBusy)
            .accessibilityIdentifier("vpn.connect")
            .restoresAccessibilityFocus(.tunnelPrimaryAction)
        } else {
            VStack(spacing: 10) {
                Button {
                    router.selectedTab = .nodes
                } label: {
                    Label("添加节点", systemImage: "plus")
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 24)
                }
                .buttonStyle(.borderedProminent)
                .tint(ShadowcatTheme.proxyFill)
                .controlSize(typeSize.isAccessibilitySize ? .regular : .large)
                .accessibilityIdentifier("vpn.add-node")
                .restoresAccessibilityFocus(.tunnelPrimaryAction)

                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        onboardingSecondaryButtons
                    }
                    VStack(spacing: 8) {
                        onboardingSecondaryButtons
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var onboardingSecondaryButtons: some View {
        Button {
            router.importFromClipboard(store: store, returnFocusTo: .tunnelPrimaryAction)
        } label: {
            Label("从剪贴板粘贴", systemImage: "doc.on.clipboard")
                .font(.subheadline.weight(.medium))
                .frame(maxWidth: .infinity, minHeight: 20)
        }
        .buttonStyle(.bordered)
        .controlSize(.regular)

        Button {
            router.requestProfileFileImport(.rawSingBoxJSON)
        } label: {
            Label("导入 JSON", systemImage: "doc.badge.plus")
                .font(.subheadline.weight(.medium))
                .frame(maxWidth: .infinity, minHeight: 20)
        }
        .buttonStyle(.bordered)
        .controlSize(.regular)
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
            .frame(minHeight: 26)
            VStack(alignment: .leading, spacing: 3) {
                content()
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(ShadowcatTheme.cardSurface, in: .rect(cornerRadius: 11))
        .overlay {
            RoundedRectangle(cornerRadius: 11)
                .strokeBorder(
                    highlightBorder.map { ShadowcatTheme.tintBorder($0, contrast: contrast) }
                        ?? ShadowcatTheme.hairline,
                    lineWidth: highlightBorder == nil ? 0.75 : 1.2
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

    private func compactLatencyLabel(for tag: String) -> String {
        guard diagnostics.hasProbe(tag) else { return String(localized: "测速") }
        let raw = diagnostics.probeStatus(tag)
        if raw.hasSuffix(" ms") { return raw }
        if raw == String(localized: "测试中…") { return raw }
        return String(localized: "超时")
    }

    private func latencyTint(for tag: String) -> Color {
        let status = diagnostics.probeStatus(tag)
        if status.hasSuffix(" ms"), let ms = Int(status.dropLast(3).trimmingCharacters(in: .whitespaces)) {
            if ms < 150 { return ShadowcatTheme.direct }
            if ms <= 400 { return ShadowcatTheme.drift }
            return .secondary
        }
        return diagnostics.hasProbe(tag) ? ShadowcatTheme.drift : ShadowcatTheme.proxy
    }
}

private struct IOSThroughputCard: View {
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var typeSize
    @EnvironmentObject private var tunnel: TunnelController
    @EnvironmentObject private var diagnostics: TunnelDiagnostics

    var body: some View {
        SurfaceCard(padding: 16, cornerRadius: 18) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("吞吐与连接策略")
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    if tunnel.onDemand {
                        StatusPill(text: "按需连接已开启", symbol: "bolt.horizontal.circle.fill", tint: ShadowcatTheme.proxy)
                    }
                }
                .frame(minHeight: 26)

                if typeSize.isAccessibilitySize {
                    VStack(spacing: 10) {
                        throughputTiles
                    }
                } else {
                    HStack(spacing: 10) {
                        throughputTiles
                    }
                }

                Divider()

                Toggle(isOn: Binding(
                    get: { tunnel.onDemand },
                    set: { enabled in
                        guard enabled != tunnel.onDemand else { return }
                        Task { await tunnel.setOnDemand(enabled) }
                    }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("按需连接")
                            .font(.body.weight(.medium))
                        Text("网络切换时自动保持 VPN，手动断开会同步关闭。")
                            .font(.caption)
                            .foregroundStyle(contrast == .increased ? .primary : .secondary)
                    }
                }
                .tint(ShadowcatTheme.proxy)
                .disabled(tunnel.isBusy || (!tunnel.isConnected && !tunnel.onDemand))
            }
        }
    }

    @ViewBuilder
    private var throughputTiles: some View {
        throughputTile(
            title: "累计下载",
            symbol: "arrow.down.circle.fill",
            tint: ShadowcatTheme.direct,
            value: tunnel.isConnected ? diagnostics.download : "—"
        )
        throughputTile(
            title: "累计上传",
            symbol: "arrow.up.circle.fill",
            tint: ShadowcatTheme.proxy,
            value: tunnel.isConnected ? diagnostics.upload : "—"
        )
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
                .font(.title3.weight(.semibold).monospacedDigit())
                .foregroundStyle(tunnel.isConnected ? .primary : .secondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ShadowcatTheme.recessedSurface, in: .rect(cornerRadius: 11))
        .accessibilityElement(children: .combine)
    }
}

private struct IOSRecentActivityCard: View {
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(AppRouter.self) private var router
    @EnvironmentObject private var store: ProxyStore
    @EnvironmentObject private var diagnostics: TunnelDiagnostics

    private var managedProfile: ConnectionProfile? {
        guard let profile = store.profile, profile.rawFile == nil else { return nil }
        return profile
    }

    var body: some View {
        SurfaceCard(padding: 16, cornerRadius: 18) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("近期流量判定")
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button {
                        router.selectedTab = .activity
                    } label: {
                        HStack(spacing: 4) {
                            Text("全部实时活动")
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                        }
                        .font(.subheadline.weight(.medium))
                    }
                    .foregroundStyle(ShadowcatTheme.proxy)
                }

                let recent = Array(diagnostics.routes.prefix(4))
                if recent.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("等待网络请求进入隧道…")
                            .font(.subheadline.weight(.medium))
                        Text("打开任意应用或网页后，这里会实时显示命中规则与出口方向。")
                            .font(.caption)
                            .foregroundStyle(contrast == .increased ? .primary : .secondary)
                    }
                    .padding(.vertical, 8)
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
                    .font(.subheadline.weight(.medium).monospaced())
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
            } else {
                StatusPill(
                    text: route.isDirect ? String(localized: "直连") : String(localized: "代理"),
                    symbol: route.isDirect ? "arrow.right" : "arrow.turn.up.right",
                    tint: route.isDirect ? ShadowcatTheme.direct : ShadowcatTheme.proxy
                )
            }
        }
        .padding(.vertical, 8)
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

private struct IOSReadinessCard: View {
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(AppRouter.self) private var router
    @EnvironmentObject private var store: ProxyStore
    let missingPasswordIDs: Set<UUID>

    var body: some View {
        SurfaceCard(padding: 16, cornerRadius: 18) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("连接前检查清单")
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Text("点按直达设置")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                VStack(spacing: 8) {
                    NavigationLink(value: ConnectionRoute.profiles) {
                        readinessRowLabel(
                            title: "连接配置",
                            value: store.profile?.name ?? String(localized: "未选择"),
                            ready: store.profile != nil,
                            symbol: "slider.horizontal.3"
                        )
                    }
                    .buttonStyle(.plain)

                    let validCount = store.state.nodes.count - missingPasswordIDs.count
                    Button {
                        router.selectedTab = .nodes
                    } label: {
                        readinessRowLabel(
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
                        )
                    }
                    .buttonStyle(.plain)

                    let ruleCount = store.profile?.rules.filter(\.enabled).count ?? 0
                    Button {
                        router.openRoutingForActiveProfile()
                    } label: {
                        readinessRowLabel(
                            title: "分流与 DNS",
                            value: store.profile.map { profile in
                                profile.rawFile == nil
                                    ? "\(profile.routing.title) · \(profile.dns.title) · \(ruleCount) 条规则"
                                    : String(localized: "高级 sing-box JSON")
                            } ?? "—",
                            ready: true,
                            symbol: "arrow.triangle.branch"
                        )
                    }
                    .buttonStyle(.plain)

                    Button {
                        router.selectedTab = .routing
                        router.routingPath = [.ruleSets]
                    } label: {
                        readinessRowLabel(
                            title: "中国 IP 离线库",
                            value: store.state.geoIPUpdatedAt.map {
                                String(localized: "已就绪 · 更新于 \($0.formatted(date: .abbreviated, time: .omitted))")
                            } ?? String(localized: "内置离线可用"),
                            ready: true,
                            symbol: "square.stack.3d.up"
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func readinessRowLabel(
        title: LocalizedStringKey,
        value: String,
        ready: Bool,
        symbol: String
    ) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ready ? ShadowcatTheme.proxy : ShadowcatTheme.drift)
                .frame(width: 30, height: 30)
                .background(
                    ShadowcatTheme.tintFill(ready ? ShadowcatTheme.proxy : ShadowcatTheme.drift, contrast: contrast),
                    in: .rect(cornerRadius: 8)
                )
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(verbatim: value)
                    .font(.caption)
                    .foregroundStyle(ready ? .secondary : ShadowcatTheme.drift)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Image(systemName: ready ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .foregroundStyle(ready ? ShadowcatTheme.direct : ShadowcatTheme.drift)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .frame(minHeight: 48)
        .background(ShadowcatTheme.recessedSurface, in: .rect(cornerRadius: 11))
        .contentShape(Rectangle())
    }
}
#endif

struct NodeQuickPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppRouter.self) private var router
    @EnvironmentObject private var store: ProxyStore
    @EnvironmentObject private var tunnel: TunnelController
    @EnvironmentObject private var diagnostics: TunnelDiagnostics
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var missingPasswordIDs: Set<UUID> = []
    @State private var localError: String?

    private var sortedNodes: [ProxyNode] {
        store.state.nodes.sorted { left, right in
            if left.favorite != right.favorite { return left.favorite }
            return left.name.localizedStandardCompare(right.name) == .orderedAscending
        }
    }

    private var testableTags: [String] {
        sortedNodes
            .filter { !missingPasswordIDs.contains($0.id) && router.canProbeNodeTag($0.tag, isConnected: tunnel.isConnected) }
            .map(\.tag)
    }

    var body: some View {
        NavigationStack {
            List {
                if let profile = store.profile, profile.rawFile == nil {
                    Section {
                        Picker("选择方式", selection: Binding(
                            get: { profile.selection },
                            set: { mode in
                                guard mode != profile.selection else { return }
                                Task { @MainActor in
                                    guard var updated = store.profile, updated.id == profile.id, updated.selection != mode else { return }
                                    updated.selection = mode
                                    do {
                                        try store.updateProfile(updated)
                                        localError = nil
                                    } catch {
                                        localError = error.localizedDescription
                                    }
                                }
                            }
                        )) {
                            Text("手动选择").tag(NodeSelection.manual)
                            Text("自动测速").tag(NodeSelection.latency)
                        }
                        .pickerStyle(.segmented)
                    } footer: {
                        if profile.selection == .latency,
                           tunnel.isConnected,
                           let tag = diagnostics.selectedTag,
                           let elected = store.state.nodes.first(where: { $0.tag == tag }) {
                            Text("当前自动优选：\(elected.name)")
                        }
                    }

                    if let localError {
                        Section {
                            InlineMessage(title: "操作失败", detail: Text(localError), symbol: "exclamationmark.circle", tint: .orange)
                        }
                    }

                    Section("Shadowsocks 节点") {
                        ForEach(sortedNodes) { node in
                            pickerRow(node, profile: profile)
                        }
                    }
                }
            }
            .groupedAppList()
            .navigationTitle("选择代理节点")
            .inlineNavigationTitle()
            .toolbar {
                if tunnel.isConnected && !testableTags.isEmpty {
                    ToolbarItem(placement: .appLeading) {
                        if diagnostics.isTestingAny(testableTags) {
                            ProgressView().controlSize(.small)
                        } else {
                            Button {
                                diagnostics.testAll(testableTags)
                            } label: {
                                Label("全部测速", systemImage: "speedometer")
                            }
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .task(id: store.state.nodes) {
                missingPasswordIDs = store.missingPasswordNodeIDs()
            }
        }
        .presentationDetents([.medium, .large])
        #if os(iOS)
        .presentationDragIndicator(.visible)
        #endif
    }

    private func pickerRow(_ node: ProxyNode, profile: ConnectionProfile) -> some View {
        let selectedManual = (store.state.nodes.first(where: { $0.id == profile.selectedNode }) ?? store.state.nodes.first)?.id == node.id
        let isManualSelected = profile.selection == .manual && selectedManual
        let isAutoElected = profile.selection == .latency && diagnostics.selectedTag == node.tag
        let isMissingPassword = missingPasswordIDs.contains(node.id)

        let symbolName: String
        let symbolTint: Color
        if isMissingPassword {
            symbolName = "exclamationmark.triangle.fill"
            symbolTint = .orange
        } else if isManualSelected {
            symbolName = "checkmark.circle.fill"
            symbolTint = .accentColor
        } else if isAutoElected {
            symbolName = "bolt.circle.fill"
            symbolTint = .green
        } else {
            symbolName = "server.rack"
            symbolTint = .secondary
        }

        return HStack(spacing: 8) {
            Button {
                handleTap(node: node, profile: profile, isMissingPassword: isMissingPassword)
            } label: {
                HStack(spacing: 12) {
                    RowSymbol(name: symbolName, tint: symbolTint)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(node.name)
                                .font(.headline)
                                .foregroundStyle(.primary)
                            if node.favorite {
                                Image(systemName: "star.fill")
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                                    .accessibilityLabel("已收藏")
                            }
                        }
                        Text(verbatim: node.endpoint)
                            .font(.subheadline)
                            .foregroundStyle(contrast == .increased ? .primary : .secondary)
                            .environment(\.layoutDirection, .leftToRight)
                        if isMissingPassword {
                            Text("缺少密码")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.orange)
                        } else if typeSize.isAccessibilitySize {
                            LatencyBadge(
                                statusText: diagnostics.probeStatus(node.tag),
                                hasProbe: diagnostics.hasProbe(node.tag),
                                isConnected: false
                            )
                        }
                    }
                    Spacer(minLength: 4)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(isManualSelected ? .isSelected : [])

            if !isMissingPassword && !typeSize.isAccessibilitySize {
                LatencyBadge(
                    statusText: diagnostics.probeStatus(node.tag),
                    hasProbe: diagnostics.hasProbe(node.tag),
                    isConnected: router.canProbeNodeTag(node.tag, isConnected: tunnel.isConnected)
                ) {
                    diagnostics.test(node.tag)
                }
            }
        }
    }

    private func handleTap(node: ProxyNode, profile: ConnectionProfile, isMissingPassword: Bool) {
        if isMissingPassword {
            router.present(.editNode(NodeImport(node: node, password: "")), returnFocusTo: .activeNodeRow)
            return
        }
        var updated = profile
        updated.selection = .manual
        updated.selectedNode = node.id
        do {
            try store.updateProfile(updated)
            if tunnel.isConnected,
               tunnel.connectedProfile == updated.name,
               router.appliedSnapshot?.usesManualSelector == true,
               router.appliedSnapshot?.compiledNodeTags.contains(node.tag) == true {
                diagnostics.select(node.tag)
            }
            dismiss()
        } catch {
            localError = error.localizedDescription
        }
    }
}

#if os(iOS)
struct ProfilesView: View {
    @Environment(AppRouter.self) private var router
    @EnvironmentObject private var store: ProxyStore
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var profileToDelete: ConnectionProfile?

    var body: some View {
        List {
            Section {
                ForEach(store.state.profiles) { profile in
                    profileRow(profile)
                }
            } header: {
                Text("连接配置")
            } footer: {
                Text("备份包括分流、DNS 及引用的规则集。节点和订阅凭据留在设备上。")
            }
        }
        .groupedAppList()
        .scrollContentBackground(.hidden)
        .background(ShadowcatTheme.canvas)
        .navigationTitle("连接配置")
        .inlineNavigationTitle()
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button {
                        router.present(.profileEditor(.create))
                    } label: {
                        Label("新建配置", systemImage: "plus")
                    }

                    Divider()

                    Button {
                        router.requestProfileFileImport(.rawSingBoxJSON)
                    } label: {
                        Label("导入 sing-box JSON", systemImage: "doc.badge.plus")
                    }
                    .accessibilityInputLabels(["导入 JSON", "导入配置", "导入 sing-box JSON"])

                    Button {
                        router.requestProfileFileImport(.profileBackup)
                    } label: {
                        Label("恢复分流备份", systemImage: "tray.and.arrow.down")
                    }
                } label: {
                    Label("添加或导入配置", systemImage: "plus")
                }
            }
        }
        .alert(
            "删除此配置？",
            isPresented: Binding(get: { profileToDelete != nil }, set: { if !$0 { profileToDelete = nil } }),
            presenting: profileToDelete
        ) { profile in
            Button("删除", role: .destructive) {
                perform { try store.deleteProfile(profile.id) }
            }
            Button("取消", role: .cancel) {}
        } message: { profile in
            Text("将删除配置「\(profile.name)」，已添加的节点不会被删除。")
        }
    }

    private func profileRow(_ profile: ConnectionProfile) -> some View {
        let isSelected = profile.id == store.profile?.id
        return HStack(spacing: 10) {
            Button {
                perform { try store.selectProfile(profile.id) }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: profile.rawFile == nil ? "slider.horizontal.3" : "doc.text")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isSelected ? ShadowcatTheme.proxy : .secondary)
                        .frame(width: 32, height: 32)
                        .background(
                            ShadowcatTheme.tintFill(isSelected ? ShadowcatTheme.proxy : .secondary, contrast: contrast),
                            in: .rect(cornerRadius: 8)
                        )
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text(profile.name)
                                .font(.headline)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            if isSelected {
                                StatusPill(text: "当前方案", symbol: "checkmark.circle.fill", tint: ShadowcatTheme.proxy)
                            }
                        }
                        Text(
                            profile.rawFile == nil
                                ? "\(profile.routing.title) · \(profile.dns.title) DNS · \(profile.rules.filter(\.enabled).count) 条启用规则"
                                : String(localized: "高级 sing-box JSON 配置")
                        )
                        .font(.caption)
                        .foregroundStyle(contrast == .increased ? .primary : .secondary)
                        .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                }
                .frame(minHeight: 46)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityAction(named: Text("重命名配置")) {
                router.present(.profileEditor(.rename(profile)))
            }

            RowMenu(title: "管理配置") {
                Button {
                    router.present(.profileEditor(.rename(profile)))
                } label: {
                    Label("重命名配置…", systemImage: "pencil")
                }

                if profile.rawFile == nil {
                    Button {
                        router.exportProfileBackup(profile, store: store)
                    } label: {
                        Label("备份配置…", systemImage: "tray.and.arrow.up")
                    }
                } else {
                    Button {
                        perform {
                            try store.copyShadowsocksNodes(from: profile)
                            router.showBanner(String(localized: "已提取节点并切换到智能分流"))
                        }
                    } label: {
                        Label("提取 Shadowsocks 节点到智能分流", systemImage: "square.and.arrow.down.on.square")
                    }
                }

                if store.state.profiles.count > 1 {
                    Divider()
                    Button(role: .destructive) {
                        profileToDelete = profile
                    } label: {
                        Label("删除此配置", systemImage: "trash")
                    }
                }
            }
            .accessibilityValue(Text(verbatim: profile.name))
        }
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            Button {
                router.present(.profileEditor(.rename(profile)))
            } label: {
                Label("重命名", systemImage: "pencil")
            }
            .tint(ShadowcatTheme.proxy)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if store.state.profiles.count > 1 {
                Button(role: .destructive) {
                    profileToDelete = profile
                } label: {
                    Label("删除", systemImage: "trash")
                }
            }
        }
    }

    private func perform(_ action: () throws -> Void) {
        do {
            try action()
        } catch {
            store.error = error.localizedDescription
        }
    }
}
#endif

struct ProfileEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: ProxyStore
    let mode: ProfileEditorMode
    @State private var name: String
    @State private var error: String?

    init(mode: ProfileEditorMode) {
        self.mode = mode
        switch mode {
        case .create:
            _name = State(initialValue: "")
        case .rename(let profile):
            _name = State(initialValue: profile.name)
        }
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isCreating: Bool {
        if case .create = mode { return true }
        return false
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("配置名称", text: $name)
                        .submitLabel(.done)
                        .onSubmit { save() }
                } footer: {
                    Text("每份配置有自己的节点选择、分流与 DNS 设置。")
                }
                if let error {
                    InlineMessage(title: "操作失败", detail: Text(error), symbol: "exclamationmark.circle", tint: .orange)
                }
            }
            .navigationTitle(isCreating ? LocalizedStringKey("新建配置") : "重命名配置")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("存储", action: save)
                        .disabled(trimmedName.isEmpty)
                }
            }
        }
        .presentationSizing(.form)
    }

    private func save() {
        guard !trimmedName.isEmpty else { return }
        do {
            switch mode {
            case .create:
                try store.updateProfile(ConnectionProfile(name: trimmedName))
            case .rename(var profile):
                profile.name = trimmedName
                try store.updateProfile(profile)
            }
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

#if os(iOS)
enum DiagnosticsScope: Hashable {
    case all
    case direct
    case proxied
}

struct DiagnosticsView: View {
    @Environment(AppRouter.self) private var router
    @EnvironmentObject private var store: ProxyStore
    @EnvironmentObject private var tunnel: TunnelController
    @EnvironmentObject private var diagnostics: TunnelDiagnostics
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var search = ""
    @State private var scope: DiagnosticsScope = .all
    @State private var showsAllRoutes = false

    private static let connectionPreviewLimit = 15

    private var projection: ProfileProjection {
        ProfileProjection(store.profile)
    }

    private var managedProfile: ConnectionProfile? {
        if case .managed(let profile) = projection {
            return profile
        }
        return nil
    }

    private var isRawProfile: Bool {
        if case .rawJSON = projection {
            return true
        }
        return false
    }

    private var query: String {
        search.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var parsedQueryDomain: ProxyDomain? {
        guard !query.isEmpty else { return nil }
        return ProxyDomain.parse(query)
    }

    private var effectiveTerms: [String] {
        guard !query.isEmpty else { return [] }
        if let host = parsedQueryDomain?.host, host.caseInsensitiveCompare(query) != .orderedSame {
            return [query, host]
        }
        return [query]
    }

    var body: some View {
        let terms = effectiveTerms
        let nodes = store.state.nodes
        let baseRoutes: [TunnelDiagnostics.Route] = switch scope {
        case .direct: diagnostics.routes.filter(\.isDirect)
        case .proxied: diagnostics.routes.filter { !$0.isDirect }
        case .all: diagnostics.routes
        }
        let filteredRoutes = terms.isEmpty ? baseRoutes : baseRoutes.filter { route in
            matches(route: route, terms: terms, nodes: nodes)
        }
        let visibleRoutes: [TunnelDiagnostics.Route] = {
            if scope == .all && query.isEmpty && !showsAllRoutes {
                return Array(filteredRoutes.prefix(Self.connectionPreviewLimit))
            }
            return filteredRoutes
        }()

        let coverageByHost = buildCoverageMap(
            profile: managedProfile,
            routes: visibleRoutes,
            queryDomain: parsedQueryDomain
        )
        let canEditRules = managedProfile != nil
        let directCount = diagnostics.routes.filter(\.isDirect).count
        let proxyCount = diagnostics.routes.count - directCount
        let canExportLogs = diagnostics.hasLogs || tunnel.startupFailure != nil || tunnel.error != nil

        List {
            if router.needsReconnect && tunnel.canDisconnect {
                Section {
                    Button {
                        router.reconnectActiveProfile(store: store, tunnel: tunnel)
                    } label: {
                        Label("重新连接以应用分流与 DNS 更改", systemImage: "arrow.triangle.2.circlepath")
                            .font(.subheadline.weight(.semibold))
                    }
                    .tint(ShadowcatTheme.drift)
                    .disabled(tunnel.isBusy)
                }
            }

            Section {
                activityOverviewStrip(
                    totalRoutes: diagnostics.routes.count,
                    directCount: directCount,
                    proxyCount: proxyCount
                )
                scopePicker
            }

            if !tunnel.isConnected && diagnostics.routes.isEmpty && query.isEmpty {
                Section {
                    SurfaceCard(padding: 16, cornerRadius: 14) {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 10) {
                                Image(systemName: "waveform.path.ecg")
                                    .font(.title3)
                                    .foregroundStyle(ShadowcatTheme.proxy)
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("等待实时流量")
                                        .font(.headline)
                                    Text("连接 VPN 后，这里会实时记录每条请求的命中规则与出口方向。")
                                        .font(.caption)
                                        .foregroundStyle(contrast == .increased ? .primary : .secondary)
                                }
                            }
                            Button {
                                router.selectedTab = .connection
                            } label: {
                                Label("前往连接", systemImage: "power")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(ShadowcatTheme.proxyFill)
                        }
                    }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                }
            }

            if isRawProfile {
                Section {
                    Text("当前使用高级 JSON 配置，切换到可编辑的分流配置后可将域名加入代理。")
                        .font(.subheadline)
                        .foregroundStyle(contrast == .increased ? .primary : .secondary)
                    Button {
                        switchToEditableProfile()
                    } label: {
                        Label("切换到可编辑的分流配置", systemImage: "slider.horizontal.3")
                    }
                }
            }

            if !query.isEmpty,
               let domain = parsedQueryDomain,
               let profile = managedProfile,
               !visibleRoutes.contains(where: { route in
                   guard let routeDomain = route.domain,
                         routeDomain.registrableSuffix == domain.registrableSuffix else {
                       return false
                   }
                   return (coverageByHost[routeDomain.host] ?? .notProxied) != .proxiedExact
               }) {
                quickRoutingSection(
                    domain: domain,
                    coverage: coverageByHost[domain.host] ?? profile.proxyCoverage(for: domain)
                )
            }

            if let error = tunnel.error {
                Section {
                    InlineMessage(title: "VPN 错误", detail: Text(error), symbol: "exclamationmark.triangle", tint: ShadowcatTheme.reject)
                    Button {
                        AppClipboard.copy(error)
                        router.showBanner(String(localized: "已复制错误信息"))
                    } label: {
                        Label("复制错误信息", systemImage: "doc.on.doc")
                            .font(.subheadline.weight(.medium))
                    }
                }
            }

            if !query.isEmpty && filteredRoutes.isEmpty {
                Section {
                    InlineMessage(
                        title: "没有匹配的连接记录",
                        detail: Text("试试其他域名、IP 或关键词。"),
                        symbol: "magnifyingglass",
                        tint: .secondary
                    )
                }
            } else {
                connectionsSection(
                    filteredRoutes: filteredRoutes,
                    visibleRoutes: visibleRoutes,
                    nodes: nodes,
                    canEditRules: canEditRules,
                    coverageByHost: coverageByHost
                )
            }
        }
        .groupedAppList()
        .scrollContentBackground(.hidden)
        .background(ShadowcatTheme.canvas)
        .scrollEdgeEffectStyle(.soft, for: .top)
        .navigationTitle("实时活动")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                ShareLink(
                    item: diagnostics.makeLogExport(
                        startupFailure: tunnel.startupFailure,
                        tunnelError: tunnel.error
                    ),
                    preview: SharePreview(String(localized: "Shadowcat 核心日志"), image: Image(systemName: "doc.text"))
                ) {
                    Label("导出日志", systemImage: "square.and.arrow.up")
                }
                .disabled(!canExportLogs)
            }
        }
        .searchable(
            text: $search,
            placement: .appSearchField,
            prompt: "搜索域名、目标地址或规则"
        )
        .literalTextInput()
    }

    private func activityOverviewStrip(
        totalRoutes: Int,
        directCount: Int,
        proxyCount: Int
    ) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                StatusPill(text: String(localized: "路由 \(totalRoutes)"), symbol: "arrow.triangle.swap", tint: .secondary)
                StatusPill(text: String(localized: "直连 \(directCount)"), symbol: "arrow.right", tint: ShadowcatTheme.direct)
                StatusPill(text: String(localized: "代理 \(proxyCount)"), symbol: "arrow.turn.up.right", tint: ShadowcatTheme.proxy)
                if tunnel.isConnected {
                    StatusPill(text: diagnostics.download, symbol: "arrow.down", tint: ShadowcatTheme.direct)
                    StatusPill(text: diagnostics.upload, symbol: "arrow.up", tint: ShadowcatTheme.proxy)
                }
            }
            .padding(.vertical, 2)
        }
    }

    private var scopePicker: some View {
        Picker("筛选范围", selection: $scope) {
            Text("全部").tag(DiagnosticsScope.all)
            Text("仅直连").tag(DiagnosticsScope.direct)
            Text("仅代理").tag(DiagnosticsScope.proxied)
        }
        .pickerStyle(.segmented)
    }

    private func quickRoutingSection(domain: ProxyDomain, coverage: DomainProxyCoverage) -> some View {
        let suffixCovered = coverage == .proxiedSuffix || (!domain.hasDistinctRegistrableSuffix && coverage != .notProxied)
        return Section("快速分流") {
            if suffixCovered {
                HStack(spacing: 12) {
                    RowSymbol(name: "checkmark.circle.fill", tint: ShadowcatTheme.direct)
                    Text("「\(domain.registrableSuffix)」已在代理规则中")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(contrast == .increased ? .primary : .secondary)
                }
                .accessibilityElement(children: .combine)
            } else {
                Button {
                    addDomainToProxy(domain, scope: .suffix)
                } label: {
                    HStack(spacing: 12) {
                        RowSymbol(name: "arrow.turn.up.right", tint: ShadowcatTheme.proxy)
                        Text("将「\(domain.registrableSuffix)」加入代理")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(ShadowcatTheme.proxy)
                        Spacer(minLength: 4)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("将「\(domain.registrableSuffix)」加入代理")
                .accessibilityInputLabels([
                    "将「\(domain.registrableSuffix)」加入代理",
                    "加入代理 \(domain.registrableSuffix)",
                    "加入代理"
                ])
                .accessibilityActions {
                    if domain.hasDistinctRegistrableSuffix && coverage == .notProxied {
                        Button("仅将「\(domain.host)」加入代理") {
                            addDomainToProxy(domain, scope: .exact)
                        }
                    }
                    Button("复制域名") {
                        copyDomain(domain.host)
                    }
                }
                .contextMenu {
                    Button {
                        addDomainToProxy(domain, scope: .suffix)
                    } label: {
                        Label("将「\(domain.registrableSuffix)」加入代理", systemImage: "arrow.turn.up.right")
                    }
                    if domain.hasDistinctRegistrableSuffix && coverage == .notProxied {
                        Button {
                            addDomainToProxy(domain, scope: .exact)
                        } label: {
                            Label("仅将「\(domain.host)」加入代理", systemImage: "scope")
                        }
                    }
                    Divider()
                    Button {
                        copyDomain(domain.host)
                    } label: {
                        Label("复制域名", systemImage: "doc.on.doc")
                    }
                }
            }
        }
    }

    private func connectionsSection(
        filteredRoutes: [TunnelDiagnostics.Route],
        visibleRoutes: [TunnelDiagnostics.Route],
        nodes: [ProxyNode],
        canEditRules: Bool,
        coverageByHost: [String: DomainProxyCoverage]
    ) -> some View {
        Section("最近出站") {
            if filteredRoutes.isEmpty {
                let emptyMessage: LocalizedStringKey = switch scope {
                case .direct: "暂无直连记录"
                case .proxied: "暂无代理记录"
                case .all: "暂无连接记录"
                }
                Text(emptyMessage)
                    .foregroundStyle(contrast == .increased ? .primary : .secondary)
            } else {
                ForEach(visibleRoutes) { route in
                    DiagnosticsRouteRow(
                        route: route,
                        nodes: nodes,
                        canEditRules: canEditRules,
                        coverage: route.domain.flatMap { coverageByHost[$0.host] } ?? .notProxied,
                        onAddProxy: addDomainToProxy,
                        onCopyDomain: copyDomain,
                        onCopyDestination: copyDestination
                    )
                }
                if scope == .all && query.isEmpty && filteredRoutes.count > visibleRoutes.count {
                    Button("查看全部 \(filteredRoutes.count) 条连接") {
                        showsAllRoutes = true
                    }
                }
            }
        }
    }

    private func matches(route: TunnelDiagnostics.Route, terms: [String], nodes: [ProxyNode]) -> Bool {
        let resolved = route.resolvedOutboundLabel(nodes: nodes)
        return terms.contains { term in
            route.target.localizedCaseInsensitiveContains(term)
                || route.domain?.host.localizedCaseInsensitiveContains(term) == true
                || route.domain?.registrableSuffix.localizedCaseInsensitiveContains(term) == true
                || route.rule.localizedCaseInsensitiveContains(term)
                || route.outbound.localizedCaseInsensitiveContains(term)
                || resolved.localizedCaseInsensitiveContains(term)
                || route.network.localizedCaseInsensitiveContains(term)
                || route.protocolName.localizedCaseInsensitiveContains(term)
        }
    }

    private func buildCoverageMap(
        profile: ConnectionProfile?,
        routes: [TunnelDiagnostics.Route],
        queryDomain: ProxyDomain?
    ) -> [String: DomainProxyCoverage] {
        guard let profile else { return [:] }
        var map: [String: DomainProxyCoverage] = [:]
        for route in routes {
            if let domain = route.domain, map[domain.host] == nil {
                map[domain.host] = profile.proxyCoverage(for: domain)
            }
        }
        if let queryDomain, map[queryDomain.host] == nil {
            map[queryDomain.host] = profile.proxyCoverage(for: queryDomain)
        }
        return map
    }

    private func addDomainToProxy(_ domain: ProxyDomain, scope: ProxyRuleScope) {
        guard let profile = managedProfile else { return }
        switch profile.addingProxyDomain(domain, scope: scope) {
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

    private func switchToEditableProfile() {
        do {
            if let managed = store.state.profiles.first(where: { $0.rawFile == nil }) {
                try store.selectProfile(managed.id)
            } else {
                try store.updateProfile(ConnectionProfile(name: ConnectionProfile.defaultName))
            }
        } catch {
            store.error = error.localizedDescription
        }
    }

    private func copyDomain(_ host: String) {
        AppClipboard.copy(host)
        router.showBanner(String(localized: "已复制域名"))
    }

    private func copyDestination(_ target: String) {
        AppClipboard.copy(target)
        router.showBanner(String(localized: "已复制目标地址"))
    }
}

private struct DiagnosticsRouteRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorSchemeContrast) private var contrast
    let route: TunnelDiagnostics.Route
    let nodes: [ProxyNode]
    let canEditRules: Bool
    let coverage: DomainProxyCoverage
    let onAddProxy: (ProxyDomain, ProxyRuleScope) -> Void
    let onCopyDomain: (String) -> Void
    let onCopyDestination: (String) -> Void

    private var headlineText: String {
        route.target.isEmpty ? route.resolvedOutboundLabel(nodes: nodes) : route.target
    }

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    leadingSummary
                    trailingAction
                }
            } else {
                HStack(spacing: 10) {
                    leadingSummary
                    Spacer(minLength: 4)
                    trailingAction
                }
            }
        }
        .contextMenu {
            if canEditRules, let domain = route.domain {
                if coverage != .proxiedSuffix {
                    Button {
                        onAddProxy(domain, .suffix)
                    } label: {
                        Label("将「\(domain.registrableSuffix)」加入代理", systemImage: "arrow.turn.up.right")
                    }
                }
                if domain.hasDistinctRegistrableSuffix && coverage == .notProxied {
                    Button {
                        onAddProxy(domain, .exact)
                    } label: {
                        Label("仅将「\(domain.host)」加入代理", systemImage: "scope")
                    }
                }
                Divider()
            }
            if let domain = route.domain {
                Button {
                    onCopyDomain(domain.host)
                } label: {
                    Label("复制域名", systemImage: "doc.on.doc")
                }
            }
            if !route.target.isEmpty {
                Button {
                    onCopyDestination(route.target)
                } label: {
                    Label("复制目标地址", systemImage: "link")
                }
            }
        }
    }

    private var leadingSummary: some View {
        let tint = route.isDirect ? ShadowcatTheme.direct : ShadowcatTheme.proxy
        return HStack(spacing: 11) {
            Image(systemName: route.isDirect ? "arrow.right" : "arrow.turn.up.right")
                .font(.caption.weight(.bold))
                .foregroundStyle(tint)
                .frame(width: 28, height: 28)
                .background(ShadowcatTheme.tintFill(tint, contrast: contrast), in: .rect(cornerRadius: 8))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: headlineText)
                    .font(.subheadline.weight(.semibold).monospaced())
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .environment(\.layoutDirection, .leftToRight)
                Text(verbatim: route.metadataSummary(nodes: nodes))
                    .font(.caption)
                    .foregroundStyle(contrast == .increased ? .primary : .secondary)
                    .lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(canEditRules && route.domain != nil && coverage != .notProxied ? Text("已在代理规则中") : Text(verbatim: ""))
        .accessibilityActions {
            if canEditRules, let domain = route.domain {
                if coverage != .proxiedSuffix {
                    Button("将「\(domain.registrableSuffix)」加入代理") {
                        onAddProxy(domain, .suffix)
                    }
                }
                if domain.hasDistinctRegistrableSuffix && coverage == .notProxied {
                    Button("仅将「\(domain.host)」加入代理") {
                        onAddProxy(domain, .exact)
                    }
                }
            }
            if let domain = route.domain {
                Button("复制域名") {
                    onCopyDomain(domain.host)
                }
            }
            if !route.target.isEmpty {
                Button("复制目标地址") {
                    onCopyDestination(route.target)
                }
            }
        }
    }

    @ViewBuilder
    private var trailingAction: some View {
        if canEditRules, let domain = route.domain {
            if coverage != .notProxied {
                ProxiedStatusBadge()
            } else {
                ProxyActionButton(target: domain.registrableSuffix, showsTargetInTitle: false) {
                    onAddProxy(domain, .suffix)
                }
            }
        }
    }
}

private struct ProxyActionButton: View {
    @ScaledMetric(relativeTo: .caption) private var horizontalPadding: CGFloat = 10
    @ScaledMetric(relativeTo: .caption) private var verticalPadding: CGFloat = 6
    @Environment(\.colorSchemeContrast) private var contrast
    let target: String
    var showsTargetInTitle = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: "plus.circle.fill")
                    .font(.caption)
                    .accessibilityHidden(true)
                if showsTargetInTitle {
                    Text("将「\(target)」加入代理")
                        .font(.caption.weight(.semibold))
                } else {
                    Text("加入代理")
                        .font(.caption.weight(.semibold))
                }
            }
            .foregroundStyle(ShadowcatTheme.proxy)
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
            .background(ShadowcatTheme.tintFill(ShadowcatTheme.proxy, contrast: contrast), in: Capsule())
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("将「\(target)」加入代理")
        .accessibilityInputLabels([
            "将「\(target)」加入代理",
            "加入代理 \(target)",
            "加入代理"
        ])
    }
}

private struct ProxiedStatusBadge: View {
    @ScaledMetric(relativeTo: .caption) private var horizontalPadding: CGFloat = 10
    @ScaledMetric(relativeTo: .caption) private var verticalPadding: CGFloat = 6
    @Environment(\.colorSchemeContrast) private var contrast
    var target: String?

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "checkmark.circle.fill")
                .font(.caption)
                .accessibilityHidden(true)
            Text("已代理")
                .font(.caption.weight(.medium))
            if let target {
                Text(verbatim: "· \(target)")
                    .font(.caption.weight(.medium))
                    .environment(\.layoutDirection, .leftToRight)
            }
        }
        .foregroundStyle(contrast == .increased ? Color.primary : Color.secondary)
        .padding(.horizontal, horizontalPadding)
        .padding(.vertical, verticalPadding)
        .background(Color.appTertiaryFill, in: Capsule())
        .accessibilityHidden(true)
    }
}
#endif
