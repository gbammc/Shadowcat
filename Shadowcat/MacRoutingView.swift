#if os(macOS)
import SwiftUI

struct MacRoutingView: View {
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(AppRouter.self) private var router
    @EnvironmentObject private var store: ProxyStore
    @EnvironmentObject private var tunnel: TunnelController
    @EnvironmentObject private var diagnostics: TunnelDiagnostics

    @State private var simulatorInput = ""
    @State private var ruleToDelete: RoutingRule?

    private var projection: ProfileProjection {
        ProfileProjection(store.profile)
    }

    private var managedProfile: ConnectionProfile? {
        if case .managed(let profile) = projection {
            return profile
        }
        return nil
    }

    private var activeNodeName: String? {
        TunnelConduitState.activeNodeDisplayName(store: store, diagnostics: diagnostics)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                switch projection {
                case .managed(let profile):
                    managedContent(profile)
                case .rawJSON(let profile, _):
                    rawJSONContent(profile)
                case .none:
                    emptyProfileContent
                }
            }
            .frame(maxWidth: 1120)
            .padding(22)
            .frame(maxWidth: .infinity)
        }
        .background(MacTheme.canvas)
        .scrollEdgeEffectStyle(.soft, for: .top)
        .navigationTitle("分流")
        .navigationSubtitle(store.activeProfileSubtitle)
        .alert(
            "删除分流规则？",
            isPresented: Binding(get: { ruleToDelete != nil }, set: { if !$0 { ruleToDelete = nil } }),
            presenting: ruleToDelete
        ) { rule in
            Button("删除", role: .destructive) {
                guard let profile = managedProfile else { return }
                update(profile) { $0.rules.removeAll { $0.id == rule.id } }
            }
            Button("取消", role: .cancel) {}
        } message: { rule in
            Text("将从当前方案移除规则「\(rule.name)」。")
        }
    }

    @ViewBuilder
    private func managedContent(_ profile: ConnectionProfile) -> some View {
        let simulation = RouteMatchEvaluator.evaluate(
            rawQuery: simulatorInput,
            profile: profile,
            ruleSets: store.state.ruleSets,
            activeNodeName: activeNodeName
        )

        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 16) {
                routingModeCard(profile)
                    .frame(maxHeight: .infinity, alignment: .topLeading)
                dnsPolicyCard(profile)
                    .frame(maxHeight: .infinity, alignment: .topLeading)
            }
            .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 16) {
                routingModeCard(profile)
                dnsPolicyCard(profile)
            }
        }

        routeSimulatorCard(profile: profile, simulation: simulation)

        waterfallSection(profile: profile, simulation: simulation)
    }

    private func routingModeCard(_ profile: ConnectionProfile) -> some View {
        MacSurfaceCard(padding: 16, fillsHeight: true) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("分流模式")
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Picker("分流模式", selection: Binding(
                        get: { profile.routing },
                        set: { mode in
                            guard mode != profile.routing else { return }
                            Task { @MainActor in
                                guard let current = store.profile, current.id == profile.id, current.routing != mode else { return }
                                update(current) { $0.routing = mode }
                            }
                        }
                    )) {
                        ForEach(RoutingMode.allCases, id: \.self) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 176)
                }

                Text(profile.routing.details)
                    .font(.callout)
                    .foregroundStyle(contrast == .increased ? .primary : .secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Divider()
                HStack {
                    Text("IPv6")
                        .font(.headline)
                    Spacer()
                    Picker("IPv6", selection: Binding(
                        get: { profile.ipv6Policy },
                        set: { policy in update(profile) { $0.ipv6Policy = policy } }
                    )) {
                        ForEach(IPv6Policy.allCases, id: \.self) { policy in
                            Text(policy.title).tag(policy)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .frame(width: 176)
                }
                Text(profile.ipv6Policy.details)
                    .font(.callout)
                    .foregroundStyle(contrast == .increased ? .primary : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func dnsPolicyCard(_ profile: ConnectionProfile) -> some View {
        MacSurfaceCard(padding: 16, fillsHeight: true) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text("DNS 解析")
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Menu {
                        ForEach(DNSMode.allCases, id: \.self) { mode in
                            let title = mode == .custom ? String(localized: "自定义 DoH…") : mode.title
                            Button {
                                if mode == .custom {
                                    router.present(.dnsEditor(profile), returnFocusTo: .dnsRow)
                                } else {
                                    update(profile) { $0.dns = mode }
                                }
                            } label: {
                                if profile.dns == mode {
                                    Label(title, systemImage: "checkmark")
                                } else {
                                    Text(title)
                                }
                            }
                        }
                    } label: {
                        Label(
                            profile.dns == .custom && !profile.dnsURL.isEmpty ? profile.dnsURL : profile.dns.title,
                            systemImage: "network"
                        )
                        .lineLimit(1)
                        .truncationMode(.middle)
                    }
                    .menuStyle(.button)
                    .frame(maxWidth: 220, alignment: .trailing)
                    .restoresAccessibilityFocus(.dnsRow)
                }

                Text(profile.dns.details)
                    .font(.callout)
                    .foregroundStyle(contrast == .increased ? .primary : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func routeSimulatorCard(profile: ConnectionProfile, simulation: RouteSimulationResult?) -> some View {
        MacSurfaceCard(padding: 14, accentBorder: simulation != nil ? MacTheme.proxy : nil) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Label("路由预演", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(MacTheme.proxy)
                        .fixedSize()

                    Divider()
                        .frame(height: 16)

                    TextField("输入域名或 IP 测试匹配路径，例如 api.github.com 或 192.168.1.1", text: $simulatorInput)
                        .textFieldStyle(.plain)
                        .font(.callout.monospaced())
                        .literalTextInput()
                        .accessibilityIdentifier("routing.simulator-input")

                    if !simulatorInput.isEmpty {
                        Button {
                            simulatorInput = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("清除预演输入")
                    } else {
                        HStack(spacing: 6) {
                            sampleQueryButton("api.github.com")
                            sampleQueryButton("192.168.1.1")
                            sampleQueryButton("example.cn")
                        }
                    }
                }

                if let simulation {
                    Divider()
                    HStack(spacing: 10) {
                        MacActionTag(action: simulation.action)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(simulation.headline)
                                .font(.callout.weight(.semibold))
                            Text(simulation.explanation)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        if simulation.isDynamicHint {
                            MacStatusPill(text: "含运行时判定", symbol: "info.circle", tint: .secondary)
                        }
                    }
                }
            }
        }
    }

    private func sampleQueryButton(_ host: String) -> some View {
        Button(host) {
            simulatorInput = host
        }
        .font(.caption.monospaced())
        .buttonStyle(.bordered)
        .controlSize(.small)
    }

    private func waterfallSection(profile: ConnectionProfile, simulation: RouteSimulationResult?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("流量匹配流水线")
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                    Text("请求按顺序自上而下匹配，首条命中的规则立即决定出口方向。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    editRule(RoutingRule(), in: profile, isNew: true)
                } label: {
                    Label("添加自定义规则", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
                .tint(MacTheme.proxy)
                .restoresAccessibilityFocus(.addRuleButton)
            }

            VStack(spacing: 0) {
                if profile.ipv6Policy == .disabled {
                    waterfallRow(
                        badgeText: "禁",
                        badgeTint: MacTheme.reject,
                        isMatched: simulation?.stage == .ipv6Blocked,
                        isLast: false,
                        isMuted: false
                    ) {
                        fallbackCardBody(
                            title: "IPv6 已禁用",
                            detail: String(localized: "IPv6 连接会在匹配自定义规则前被拒绝。"),
                            action: .reject,
                            isMatched: simulation?.stage == .ipv6Blocked,
                            skipped: false
                        )
                    }
                }

                if profile.rules.isEmpty {
                    waterfallRow(
                        badgeText: "自",
                        badgeTint: .secondary,
                        isMatched: false,
                        isLast: false,
                        isMuted: true
                    ) {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("尚无自定义规则")
                                    .font(.callout.weight(.medium))
                                Text("流量将直接进入下方内置兜底规则；点按右侧可按域名、IP 或规则集精确分流。")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 12)
                            Button("添加首条规则") {
                                editRule(RoutingRule(), in: profile, isNew: true)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                } else {
                    ForEach(Array(profile.rules.enumerated()), id: \.element.id) { index, rule in
                        let isMatched = simulation?.stage == .customRule(rule.id)
                        waterfallRow(
                            badgeText: "\(index + 1)",
                            badgeTint: rule.enabled ? actionTint(rule.action) : .secondary,
                            isMatched: isMatched,
                            isLast: false,
                            isMuted: !rule.enabled
                        ) {
                            customRuleCardBody(rule: rule, index: index, profile: profile, isMatched: isMatched)
                        }
                    }
                }

                waterfallRow(
                    badgeText: "内",
                    badgeTint: MacTheme.direct,
                    isMatched: simulation?.stage == .privateLAN,
                    isLast: false,
                    isMuted: false
                ) {
                    fallbackCardBody(
                        title: "内置兜底 · 局域网及私有地址",
                        detail: "10.0.0.0/8 · 172.16.0.0/12 · 192.168.0.0/16 · localhost 与 .local 始终直连。",
                        action: .direct,
                        isMatched: simulation?.stage == .privateLAN,
                        skipped: false
                    )
                }

                waterfallRow(
                    badgeText: "中",
                    badgeTint: profile.routing == .smart ? MacTheme.direct : .secondary,
                    isMatched: simulation?.stage == .chinaGeoIP,
                    isLast: false,
                    isMuted: profile.routing != .smart
                ) {
                    fallbackCardBody(
                        title: profile.ipv6Policy == .disabled
                            ? "内置兜底 · 中国 IPv4（GeoIP）"
                            : "内置兜底 · 中国 IPv4 / IPv6（GeoIP）",
                        detail: profile.routing == .smart
                            ? "命中本地离线规则集 geoip-cn.srs 的国内地址直接连接。"
                            : "当前为全局代理模式，此阶段已跳过，国内公网流量也将进入代理。",
                        action: .direct,
                        isMatched: simulation?.stage == .chinaGeoIP,
                        skipped: profile.routing != .smart
                    )
                }

                waterfallRow(
                    badgeText: "终",
                    badgeTint: MacTheme.proxy,
                    isMatched: simulation?.stage == .finalProxy,
                    isLast: true,
                    isMuted: false
                ) {
                    let exitDetail = activeNodeName.map { String(localized: "其余全部公网流量转发至当前代理出口「\($0)」。") }
                        ?? String(localized: "其余全部公网流量转发至当前代理出口。")
                    fallbackCardBody(
                        title: "最终兜底 · 其余全部公网流量",
                        detail: exitDetail,
                        action: .proxy,
                        isMatched: simulation?.stage == .finalProxy,
                        skipped: false
                    )
                }
            }
        }
    }

    private func waterfallRow<Content: View>(
        badgeText: String,
        badgeTint: Color,
        isMatched: Bool,
        isLast: Bool,
        isMuted: Bool,
        @ViewBuilder content: () -> Content
    ) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 0) {
                Text(verbatim: badgeText)
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(isMatched ? Color.white : badgeTint)
                    .frame(width: 24, height: 24)
                    .background(
                        isMatched ? badgeTint : MacTheme.tintFill(badgeTint, contrast: contrast),
                        in: .rect(cornerRadius: 7)
                    )
                    .padding(.top, 12)

                if !isLast {
                    Rectangle()
                        .fill(MacTheme.hairline.opacity(0.65))
                        .frame(width: 2)
                        .frame(maxHeight: .infinity)
                        .padding(.vertical, 4)
                }
            }
            .frame(width: 24)
            .accessibilityHidden(true)

            content()
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    isMatched
                        ? MacTheme.tintFill(badgeTint, contrast: contrast)
                        : (isMuted ? MacTheme.recessedSurface.opacity(0.75) : MacTheme.cardSurface),
                    in: .rect(cornerRadius: 11)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 11)
                        .strokeBorder(
                            isMatched
                                ? badgeTint
                                : MacTheme.hairline,
                            lineWidth: isMatched ? 1.5 : 1
                        )
                }
                .padding(.bottom, isLast ? 0 : 10)
        }
    }

    private func customRuleCardBody(
        rule: RoutingRule,
        index: Int,
        profile: ConnectionProfile,
        isMatched: Bool
    ) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(rule.name.isEmpty ? rule.action.title : rule.name)
                        .font(.callout.weight(.semibold))
                        .strikethrough(!rule.enabled)
                        .foregroundStyle(rule.enabled ? .primary : .secondary)
                    if isMatched {
                        MacStatusPill(text: "预演命中", symbol: "checkmark.circle.fill", tint: actionTint(rule.action))
                    }
                    if rule.conditions.count > 1 {
                        Text(rule.match == .all ? "满足全部" : "满足任一")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(MacTheme.recessedSurface, in: Capsule())
                    }
                }
                Text(rule.summaryLabel(ruleSets: store.state.ruleSets))
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 10)

            MacActionTag(action: rule.action)
                .opacity(rule.enabled ? 1 : 0.5)

            Toggle("启用规则「\(rule.name)」", isOn: Binding(
                get: { rule.enabled },
                set: { enabled in
                    guard enabled != rule.enabled else { return }
                    Task { @MainActor in
                        guard let current = store.profile, current.id == profile.id else { return }
                        setRule(rule, enabled: enabled, in: current)
                    }
                }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)

            HStack(spacing: 4) {
                Button {
                    moveRule(rule, by: -1, in: profile)
                } label: {
                    Image(systemName: "arrow.up")
                }
                .disabled(index == 0)
                .help("提高优先级")
                .accessibilityLabel("上移规则")

                Button {
                    moveRule(rule, by: 1, in: profile)
                } label: {
                    Image(systemName: "arrow.down")
                }
                .disabled(index == profile.rules.count - 1)
                .help("降低优先级")
                .accessibilityLabel("下移规则")

                Button {
                    editRule(rule, in: profile)
                } label: {
                    Image(systemName: "pencil")
                }
                .help("编辑规则")
                .accessibilityLabel("编辑规则")

                Button(role: .destructive) {
                    ruleToDelete = rule
                } label: {
                    Image(systemName: "trash")
                }
                .help("删除规则")
                .accessibilityLabel("删除规则")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            editRule(rule, in: profile)
        }
    }

    private func fallbackCardBody(
        title: LocalizedStringKey,
        detail: String,
        action: RuleAction,
        isMatched: Bool,
        skipped: Bool
    ) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(title)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(skipped ? .secondary : .primary)
                    if isMatched {
                        MacStatusPill(text: "预演命中", symbol: "checkmark.circle.fill", tint: actionTint(action))
                    } else if skipped {
                        MacStatusPill(text: "已跳过", symbol: "forward.fill", tint: .secondary)
                    }
                }
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 10)
            if !skipped {
                MacActionTag(action: action)
            }
        }
    }

    private func rawJSONContent(_ profile: ConnectionProfile) -> some View {
        MacSurfaceCard(padding: 22) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Image(systemName: "doc.text.fill")
                        .font(.title2)
                        .foregroundStyle(MacTheme.proxy)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("高级 sing-box JSON 配置")
                            .font(.headline)
                        Text("方案「\(profile.name)」直接按导入的 JSON 路由与 DNS 运行，无法通过可视化流水线编辑。")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }

                HStack(spacing: 10) {
                    Button {
                        do {
                            try store.copyShadowsocksNodes(from: profile)
                            router.showBanner(String(localized: "已提取节点并切换到智能分流"))
                        } catch {
                            store.error = error.localizedDescription
                        }
                    } label: {
                        Label("提取 Shadowsocks 节点到智能分流", systemImage: "square.and.arrow.down.on.square")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(MacTheme.proxy)

                    Button {
                        do {
                            if let managed = store.state.profiles.first(where: { $0.rawFile == nil }) {
                                try store.selectProfile(managed.id)
                            } else {
                                try store.updateProfile(ConnectionProfile(name: ConnectionProfile.defaultName))
                            }
                        } catch {
                            store.error = error.localizedDescription
                        }
                    } label: {
                        Label("切换到可编辑的分流配置", systemImage: "slider.horizontal.3")
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
    }

    private var emptyProfileContent: some View {
        ContentUnavailableView {
            Label("尚无配置方案", systemImage: "slider.horizontal.3")
        } description: {
            Text("新建一份分流配置即可自定义流量与 DNS 策略。")
        } actions: {
            Button("新建配置") { router.present(.profileEditor(.create)) }
                .buttonStyle(.borderedProminent)
                .tint(MacTheme.proxy)
        }
    }

    private func actionTint(_ action: RuleAction) -> Color {
        switch action {
        case .proxy: MacTheme.proxy
        case .direct: MacTheme.direct
        case .reject: MacTheme.reject
        }
    }

    private func editRule(_ rule: RoutingRule, in profile: ConnectionProfile, isNew: Bool = false) {
        router.present(
            .ruleEditor(RuleDraftContext(profile: profile, rule: rule, isNew: isNew)),
            returnFocusTo: isNew ? .addRuleButton : nil
        )
    }

    private func moveRule(_ rule: RoutingRule, by offset: Int, in profile: ConnectionProfile) {
        guard let index = profile.rules.firstIndex(where: { $0.id == rule.id }),
              profile.rules.indices.contains(index + offset) else { return }
        update(profile) { $0.rules.swapAt(index, index + offset) }
    }

    private func setRule(_ rule: RoutingRule, enabled: Bool, in profile: ConnectionProfile) {
        update(profile) { updated in
            if let index = updated.rules.firstIndex(where: { $0.id == rule.id }) {
                updated.rules[index].enabled = enabled
            }
        }
    }

    private func update(_ profile: ConnectionProfile, change: (inout ConnectionProfile) -> Void) {
        var updated = profile
        change(&updated)
        do {
            try store.updateProfile(updated)
        } catch {
            store.error = error.localizedDescription
        }
    }
}
#endif
