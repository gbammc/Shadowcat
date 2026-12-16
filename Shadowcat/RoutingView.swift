import Observation
import SwiftUI
import UniformTypeIdentifiers

#if os(iOS)
struct RoutingView: View {
    @Environment(AppRouter.self) private var router
    @EnvironmentObject private var store: ProxyStore
    @EnvironmentObject private var tunnel: TunnelController
    @EnvironmentObject private var diagnostics: TunnelDiagnostics
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var simulatorInput = ""
    @State private var rulesToDelete: Set<UUID> = []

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
        routingContent
        .navigationTitle("分流")
        .navigationSubtitle(store.activeProfileSubtitle)
        .toolbar {
            if let profile = managedProfile, !profile.rules.isEmpty {
                ToolbarItem(placement: .primaryAction) {
                    EditButton()
                }
            }
        }
        .alert(
            "删除分流规则？",
            isPresented: Binding(get: { !rulesToDelete.isEmpty }, set: { if !$0 { rulesToDelete = [] } }),
            presenting: rulesToDelete
        ) { ids in
            Button("删除", role: .destructive) {
                guard let profile = managedProfile else { return }
                update(profile) { $0.rules.removeAll { ids.contains($0.id) } }
            }
            Button("取消", role: .cancel) {}
        } message: { _ in
            Text("已选规则将从当前连接配置中移除。")
        }
    }

    @ViewBuilder
    private var routingContent: some View {
        List {
            if router.needsReconnect && tunnel.canDisconnect {
                Section {
                    reconnectButton
                }
            }

            switch projection {
            case .managed(let profile):
                let simulation = RouteMatchEvaluator.evaluate(
                    rawQuery: simulatorInput,
                    profile: profile,
                    ruleSets: store.state.ruleSets,
                    activeNodeName: activeNodeName
                )
                trafficPolicySection(profile)
                routeSimulatorSection(simulation: simulation)
                customRulesSection(profile, simulation: simulation)
                defaultFallbackSection(profile, simulation: simulation)
            case .rawJSON(let profile, _):
                rawProfileSection(profile)
            case .none:
                EmptyView()
            }

            ruleSetsEntrySection
        }
        .groupedAppList()
        .scrollContentBackground(.hidden)
        .background(ShadowcatTheme.canvas)
        .scrollEdgeEffectStyle(.soft, for: .top)
    }

    private var reconnectButton: some View {
        Button {
            router.reconnectActiveProfile(store: store, tunnel: tunnel)
        } label: {
            Label("重新连接以应用分流与 DNS 更改", systemImage: "arrow.triangle.2.circlepath")
                .font(.subheadline.weight(.semibold))
        }
        .tint(ShadowcatTheme.drift)
        .disabled(tunnel.isBusy)
    }

    private func trafficPolicySection(_ profile: ConnectionProfile) -> some View {
        let dnsValue = profile.dns == .custom && !profile.dnsURL.isEmpty ? profile.dnsURL : profile.dns.title
        return Section {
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

            Button {
                router.present(.dnsEditor(profile), returnFocusTo: .dnsRow)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "network")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ShadowcatTheme.proxy)
                        .frame(width: 28, height: 28)
                        .background(ShadowcatTheme.tintFill(ShadowcatTheme.proxy, contrast: contrast), in: .rect(cornerRadius: 7))
                        .accessibilityHidden(true)
                    Text("DNS 解析")
                        .foregroundStyle(.primary)
                    Spacer(minLength: 8)
                    Text(verbatim: dnsValue)
                        .font(.subheadline)
                        .foregroundStyle(contrast == .increased ? .primary : .secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .flipsForRightToLeftLayoutDirection(true)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .restoresAccessibilityFocus(.dnsRow)
            .accessibilityElement(children: .combine)
            .accessibilityInputLabels(["DNS 解析", "DNS"])

            Picker(selection: Binding(
                get: { profile.ipv6Policy },
                set: { policy in
                    guard policy != profile.ipv6Policy else { return }
                    Task { @MainActor in
                        guard let current = store.profile, current.id == profile.id, current.ipv6Policy != policy else { return }
                        update(current) { $0.ipv6Policy = policy }
                    }
                }
            )) {
                ForEach(IPv6Policy.allCases, id: \.self) { policy in
                    Text(policy.title).tag(policy)
                }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "globe")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(profile.ipv6Policy == .disabled ? .secondary : ShadowcatTheme.direct)
                        .frame(width: 28, height: 28)
                        .background(
                            ShadowcatTheme.tintFill(
                                profile.ipv6Policy == .disabled ? .secondary : ShadowcatTheme.direct,
                                contrast: contrast
                            ),
                            in: .rect(cornerRadius: 7)
                        )
                        .accessibilityHidden(true)
                    Text("IPv6")
                }
                .frame(minHeight: 44)
            }
            .pickerStyle(.menu)
        } header: {
            Text("流量策略")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text(profile.routing.details)
                Text(profile.dns.details)
                Text(profile.ipv6Policy.details)
            }
        }
    }

    private func routeSimulatorSection(simulation: RouteSimulationResult?) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ShadowcatTheme.proxy)
                        .accessibilityHidden(true)

                    TextField("输入域名或 IP 测试匹配路径", text: $simulatorInput)
                        .font(.subheadline.monospaced())
                        .literalTextInput()
                        .submitLabel(.done)
                        .accessibilityIdentifier("routing.simulator-input")

                    if !simulatorInput.isEmpty {
                        Button {
                            simulatorInput = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                                .frame(minWidth: 28, minHeight: 28)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("清除预演输入")
                    }
                }

                if simulatorInput.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            sampleQueryChip("api.github.com")
                            sampleQueryChip("192.168.1.1")
                            sampleQueryChip("example.cn")
                        }
                    }
                }

                if let simulation {
                    Divider()
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            ActionTag(action: simulation.action)
                            if simulation.isDynamicHint {
                                StatusPill(text: "含运行时判定", symbol: "info.circle", tint: .secondary)
                            }
                            Spacer(minLength: 0)
                        }
                        Text(simulation.headline)
                            .font(.subheadline.weight(.semibold))
                        Text(simulation.explanation)
                            .font(.caption)
                            .foregroundStyle(contrast == .increased ? .primary : .secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        ShadowcatTheme.tintFill(simulation.action.tint, contrast: contrast),
                        in: .rect(cornerRadius: 10)
                    )
                }
            }
            .padding(.vertical, 4)
        } header: {
            Text("路由预演")
        }
    }

    private func sampleQueryChip(_ host: String) -> some View {
        Button {
            simulatorInput = host
        } label: {
            Text(verbatim: host)
                .font(.caption.monospaced())
                .foregroundStyle(.primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(ShadowcatTheme.recessedSurface, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func customRulesSection(_ profile: ConnectionProfile, simulation: RouteSimulationResult?) -> some View {
        Section {
            if profile.ipv6Policy == .disabled {
                let isMatched = simulation?.stage == .ipv6Blocked
                HStack(spacing: 12) {
                    pipelineBadge(text: "禁", tint: ShadowcatTheme.reject, isMatched: isMatched)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("IPv6 流量拦截")
                                .font(.subheadline.weight(.semibold))
                            if isMatched {
                                StatusPill(text: "预演命中", symbol: "checkmark.circle.fill", tint: ShadowcatTheme.reject)
                            }
                        }
                        Text("IPv6 已禁用，应用发起的 IPv6 连接会优先被拒绝。")
                            .font(.caption)
                            .foregroundStyle(contrast == .increased ? .primary : .secondary)
                    }
                    Spacer(minLength: 4)
                    ActionTag(action: .reject)
                }
                .padding(.vertical, 2)
            }

            ForEach(profile.rules) { rule in
                let index = profile.rules.firstIndex(where: { $0.id == rule.id }) ?? 0
                customRuleRow(
                    rule: rule,
                    index: index,
                    profile: profile,
                    isMatched: simulation?.stage == .customRule(rule.id)
                )
            }
            .onMove { offsets, target in
                update(profile) { $0.rules.move(fromOffsets: offsets, toOffset: target) }
            }
            .onDelete { offsets in
                rulesToDelete = Set(offsets.map { profile.rules[$0].id })
            }

            Button {
                router.present(
                    .ruleEditor(RuleDraftContext(profile: profile, rule: RoutingRule(), isNew: true)),
                    returnFocusTo: .addRuleButton
                )
            } label: {
                Label("添加规则", systemImage: "plus")
                    .font(.body.weight(.medium))
            }
            .restoresAccessibilityFocus(.addRuleButton)
        } header: {
            Text("自定义规则")
        } footer: {
            Text("按自上而下的流水线顺序匹配。第一条命中的规则生效，自定义规则优先于默认兜底规则。")
        }
    }

    private func customRuleRow(rule: RoutingRule, index: Int, profile: ConnectionProfile, isMatched: Bool) -> some View {
        let summary = rule.summaryLabel(ruleSets: store.state.ruleSets)
        let badgeTint = rule.enabled ? rule.action.tint : Color.secondary

        return HStack(spacing: 10) {
            Button {
                router.present(.ruleEditor(RuleDraftContext(profile: profile, rule: rule, isNew: false)))
            } label: {
                HStack(spacing: 11) {
                    pipelineBadge(text: "\(index + 1)", tint: badgeTint, isMatched: isMatched)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(rule.name.isEmpty ? rule.action.title : rule.name)
                                .font(.headline)
                                .strikethrough(!rule.enabled)
                                .foregroundStyle(rule.enabled ? Color.primary : Color.secondary)
                                .lineLimit(1)
                            if isMatched {
                                StatusPill(text: "预演命中", symbol: "checkmark.circle.fill", tint: badgeTint)
                            }
                        }
                        Text(verbatim: summary)
                            .font(.caption.monospaced())
                            .foregroundStyle(contrast == .increased ? .primary : .secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        HStack(spacing: 6) {
                            ActionTag(action: rule.action)
                                .opacity(rule.enabled ? 1 : 0.45)
                            if rule.conditions.count > 1 {
                                Text(rule.match == .all ? "满足全部" : "满足任一")
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(ShadowcatTheme.recessedSurface, in: Capsule())
                            }
                        }
                    }
                    Spacer(minLength: 4)
                }
                .frame(minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityAction(named: Text(rule.enabled ? LocalizedStringKey("停用规则") : "启用规则")) {
                toggleRule(rule, in: profile)
            }
            .accessibilityAction(named: Text("上移")) {
                moveRule(rule, by: -1, in: profile)
            }
            .accessibilityAction(named: Text("下移")) {
                moveRule(rule, by: 1, in: profile)
            }
            .accessibilityAction(named: Text("删除")) {
                rulesToDelete = [rule.id]
            }

            Toggle(
                "启用「\(rule.name)」",
                isOn: Binding(
                    get: { rule.enabled },
                    set: { enabled in
                        guard enabled != rule.enabled else { return }
                        Task { @MainActor in
                            guard let current = store.profile, current.id == profile.id else { return }
                            setRule(rule, enabled: enabled, in: current)
                        }
                    }
                )
            )
            .labelsHidden()
            .tint(ShadowcatTheme.proxy)
        }
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button {
                toggleRule(rule, in: profile)
            } label: {
                Label(
                    rule.enabled ? LocalizedStringKey("停用") : "启用",
                    systemImage: rule.enabled ? "pause.fill" : "play.fill"
                )
            }
            .tint(ShadowcatTheme.proxy)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                rulesToDelete = [rule.id]
            } label: {
                Label("删除", systemImage: "trash")
            }
        }
    }

    private func moveRule(_ rule: RoutingRule, by offset: Int, in profile: ConnectionProfile) {
        guard let index = profile.rules.firstIndex(where: { $0.id == rule.id }),
              profile.rules.indices.contains(index + offset) else { return }
        update(profile) { $0.rules.swapAt(index, index + offset) }
    }

    private func defaultFallbackSection(_ profile: ConnectionProfile, simulation: RouteSimulationResult?) -> some View {
        Section("默认兜底规则") {
            fallbackRow(
                badge: "内",
                title: "局域网及私有地址",
                detail: "本机、局域网与 .local 始终直连。",
                action: .direct,
                isMatched: simulation?.stage == .privateLAN
            )

            if profile.routing == .smart {
                fallbackRow(
                    badge: "中",
                    title: profile.ipv6Policy == .disabled ? "中国 IPv4" : "中国 IPv4 / IPv6",
                    detail: "命中本地 geoip-cn 离线数据库直连。",
                    action: .direct,
                    isMatched: simulation?.stage == .chinaGeoIP
                )
            }

            fallbackRow(
                badge: "终",
                title: "其余公网流量",
                detail: activeNodeName.map { String(localized: "转发至当前出口「\($0)」") }
                    ?? String(localized: "转发至当前代理出口"),
                action: .proxy,
                isMatched: simulation?.stage == .finalProxy
            )
        }
    }

    private func fallbackRow(
        badge: String,
        title: LocalizedStringKey,
        detail: String,
        action: RuleAction,
        isMatched: Bool
    ) -> some View {
        HStack(spacing: 11) {
            pipelineBadge(text: badge, tint: action.tint, isMatched: isMatched)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                    if isMatched {
                        StatusPill(text: "预演命中", symbol: "checkmark.circle.fill", tint: action.tint)
                    }
                }
                Text(verbatim: detail)
                    .font(.caption)
                    .foregroundStyle(contrast == .increased ? .primary : .secondary)
            }
            Spacer(minLength: 4)
            ActionTag(action: action)
        }
        .padding(.vertical, 2)
    }

    private func pipelineBadge(text: String, tint: Color, isMatched: Bool) -> some View {
        Text(verbatim: text)
            .font(.caption.weight(.bold).monospacedDigit())
            .foregroundStyle(isMatched ? Color.white : tint)
            .frame(width: 26, height: 26)
            .background(
                isMatched ? tint : ShadowcatTheme.tintFill(tint, contrast: contrast),
                in: .rect(cornerRadius: 7)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 7)
                    .strokeBorder(
                        isMatched ? tint : ShadowcatTheme.tintBorder(tint, contrast: contrast),
                        lineWidth: 0.75
                    )
            }
            .accessibilityHidden(true)
    }

    private func rawProfileSection(_ profile: ConnectionProfile) -> some View {
        Section("高级配置") {
            InlineMessage(
                title: "高级 sing-box JSON",
                detail: Text("此配置直接按导入的 JSON 运行自有路由与 DNS。"),
                symbol: "doc.text"
            )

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
        }
    }

    private var ruleSetsEntrySection: some View {
        Section("规则集与 GeoIP") {
            NavigationLink(value: RoutingRoute.ruleSets) {
                HStack(spacing: 12) {
                    Image(systemName: "square.stack.3d.up")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ShadowcatTheme.direct)
                        .frame(width: 30, height: 30)
                        .background(ShadowcatTheme.tintFill(ShadowcatTheme.direct, contrast: contrast), in: .rect(cornerRadius: 8))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("规则集与 GeoIP 数据")
                            .font(.headline)
                        Text("内置中国 IP + \(store.state.ruleSets.count) 个导入规则集")
                            .font(.caption)
                            .foregroundStyle(contrast == .increased ? .primary : .secondary)
                    }
                    Spacer(minLength: 4)
                    StatusPill(text: "离线可用", symbol: "checkmark.circle.fill", tint: ShadowcatTheme.direct)
                }
                .padding(.vertical, 2)
            }
        }
    }

    private func toggleRule(_ rule: RoutingRule, in profile: ConnectionProfile) {
        update(profile) { updated in
            if let idx = updated.rules.firstIndex(where: { $0.id == rule.id }) {
                updated.rules[idx].enabled.toggle()
            }
        }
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

struct DNSEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: ProxyStore
    @State var profile: ConnectionProfile
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("解析方式", selection: $profile.dns) {
                        ForEach(DNSMode.allCases, id: \.self) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    if profile.dns == .custom {
                        TextField("HTTPS DNS 地址", text: $profile.dnsURL)
                            .literalTextInput()
                            #if os(iOS)
                            .keyboardType(.URL)
                            #endif
                            .writingToolsBehavior(.disabled)
                    }
                } header: {
                    Text(profile.name)
                } footer: {
                    Text(profile.dns.details)
                }

                if let error {
                    InlineMessage(title: "操作失败", detail: Text(error), symbol: "exclamationmark.circle", tint: .orange)
                }
            }
            .navigationTitle("DNS 解析")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("存储") {
                        do {
                            try store.updateProfile(profile)
                            dismiss()
                        } catch {
                            self.error = error.localizedDescription
                        }
                    }
                }
            }
        }
        .presentationSizing(.form)
    }
}

struct RuleEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: ProxyStore
    let profile: ConnectionProfile
    private let initialRule: RoutingRule
    @State private var rule: RoutingRule
    let isNew: Bool
    @State private var error: String?
    @State private var showsDiscardConfirmation = false

    init(context: RuleDraftContext) {
        self.profile = context.profile
        var normalized = context.rule
        for index in normalized.conditions.indices {
            let kind = normalized.conditions[index].kind
            if kind == .network || kind == .protocol {
                let lowered = normalized.conditions[index].value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                normalized.conditions[index].value = lowered.isEmpty ? kind.defaultSelectionValue : lowered
            }
        }
        self.initialRule = normalized
        _rule = State(initialValue: normalized)
        self.isNew = context.isNew
    }

    private var canSave: Bool {
        !rule.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !rule.conditions.isEmpty
            && rule.conditions.allSatisfy { !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    private var hasUnsavedChanges: Bool {
        rule != initialRule
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("执行动作") {
                    TextField("规则名称", text: $rule.name)
                    Toggle("启用", isOn: $rule.enabled)
                    Picker("动作", selection: $rule.action) {
                        ForEach(RuleAction.allCases, id: \.self) { action in
                            Text(action.title).tag(action)
                        }
                    }
                }

                Section("匹配条件") {
                    if rule.conditions.count > 1 {
                        Picker("条件组合", selection: $rule.match) {
                            Text("满足全部").tag(RuleOperator.all)
                            Text("满足任一").tag(RuleOperator.any)
                        }
                    }

                    ForEach($rule.conditions) { $condition in
                        conditionEditor(condition: $condition)
                    }

                    Button {
                        rule.conditions.append(RuleCondition())
                    } label: {
                        Label("添加条件", systemImage: "plus")
                    }
                }

                if let error {
                    InlineMessage(title: "操作失败", detail: Text(error), symbol: "exclamationmark.circle", tint: .orange)
                }
            }
            .navigationTitle(isNew ? LocalizedStringKey("添加规则") : "分流规则")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        if hasUnsavedChanges {
                            showsDiscardConfirmation = true
                        } else {
                            dismiss()
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("存储", action: save)
                        .disabled(!canSave)
                }
            }
            .confirmationDialog(
                "放弃未存储的更改？",
                isPresented: $showsDiscardConfirmation,
                titleVisibility: .visible
            ) {
                Button("放弃更改", role: .destructive) { dismiss() }
                Button("继续编辑", role: .cancel) {}
            }
        }
        .presentationSizing(.form)
        .interactiveDismissDisabled(hasUnsavedChanges)
    }

    private func conditionEditor(condition: Binding<RuleCondition>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("类型", selection: condition.kind) {
                ForEach(RuleCondition.Kind.allCases, id: \.self) { kind in
                    Text(kind.title).tag(kind)
                }
            }
            .onChange(of: condition.wrappedValue.kind) { _, newKind in
                condition.wrappedValue.value = newKind.defaultSelectionValue
            }

            switch condition.wrappedValue.kind {
            case .rule_set:
                Picker("规则集", selection: condition.value) {
                    Text("选择规则集").tag("")
                    Text("中国 IP").tag(ProductConfig.chinaTag)
                    ForEach(store.state.ruleSets) { set in
                        Text(set.name).tag(set.tag)
                    }
                }
            case .network:
                Picker("传输层", selection: condition.value) {
                    ForEach(RuleCondition.Kind.networkOptions, id: \.self) { option in
                        Text(verbatim: option.uppercased()).tag(option)
                    }
                }
                .pickerStyle(.segmented)
            case .protocol:
                Picker("应用协议", selection: condition.value) {
                    ForEach(RuleCondition.Kind.protocolOptions, id: \.self) { proto in
                        Text(verbatim: proto.uppercased()).tag(proto)
                    }
                }
            default:
                TextField(condition.wrappedValue.kind.placeholder, text: condition.value)
                    .literalTextInput()
                    .writingToolsBehavior(.disabled)
                    .accessibilityLabel(condition.wrappedValue.kind.title)
            }

            if rule.conditions.count > 1 {
                Button("移除此条件", role: .destructive) {
                    let id = condition.wrappedValue.id
                    rule.conditions.removeAll { $0.id == id }
                }
                .buttonStyle(.borderless)
            }
        }
        .padding(.vertical, 4)
    }

    private func save() {
        var updated = profile
        if let index = updated.rules.firstIndex(where: { $0.id == rule.id }) {
            updated.rules[index] = rule
        } else {
            updated.rules.append(rule)
        }
        do {
            try store.updateProfile(updated)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

@MainActor
@Observable
final class RuleSetUpdateState {
    enum Operation: Equatable {
        case geoIP
        case refresh(UUID)
        case refreshAll
    }

    var operation: Operation?
    var error: String?
    var lastUpdate: Date?
}

#if os(iOS)
struct RuleSetsView: View {
    @Environment(AppRouter.self) private var router
    @EnvironmentObject private var store: ProxyStore
    @EnvironmentObject private var tunnel: TunnelController
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var setToRemove: ImportedRuleSet?
    @State private var isShowingFileImporter = false

    private var updates: RuleSetUpdateState { router.ruleSetUpdates }

    private var allowedRuleSetTypes: [UTType] {
        [.json, UTType(filenameExtension: "srs") ?? .data]
    }

    var body: some View {
        ruleSetsContent
            .navigationTitle("规则集")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button {
                            isShowingFileImporter = true
                        } label: {
                            Label("从文件导入", systemImage: "doc.badge.plus")
                        }
                        Button {
                            router.present(.remoteRuleSetEditor, returnFocusTo: .addRemoteRuleSetButton)
                        } label: {
                            Label("添加远程规则集", systemImage: "link")
                        }
                    } label: {
                        Label("添加规则集", systemImage: "plus")
                    }
                    .disabled(updates.operation != nil)
                    .restoresAccessibilityFocus(.addRemoteRuleSetButton)
                }
            }
            .refreshable {
                await refreshAllRemoteRuleSets()
            }
            .fileImporter(isPresented: $isShowingFileImporter, allowedContentTypes: allowedRuleSetTypes) { result in
                do {
                    let url = try result.get()
                    try store.importRuleSet(url)
                    router.showBanner(String(localized: "已导入规则集"))
                } catch {
                    updates.error = error.localizedDescription
                }
            }
            .alert(
                "移除规则集？",
                isPresented: Binding(get: { setToRemove != nil }, set: { if !$0 { setToRemove = nil } }),
                presenting: setToRemove
            ) { ruleSet in
                Button("移除", role: .destructive) {
                    do {
                        try store.deleteRuleSet(ruleSet)
                        updates.error = nil
                    } catch {
                        updates.error = error.localizedDescription
                    }
                }
                Button("取消", role: .cancel) {}
            } message: { _ in
                Text("如果仍有分流规则使用此规则集，请先移除这些引用。")
            }
    }

    @ViewBuilder
    private var ruleSetsContent: some View {
        List {
            Section {
                HStack(spacing: 12) {
                    Image(systemName: "globe.asia.australia.fill")
                        .font(.title3)
                        .foregroundStyle(ShadowcatTheme.direct)
                        .frame(width: 34, height: 34)
                        .background(ShadowcatTheme.tintFill(ShadowcatTheme.direct, contrast: contrast), in: .rect(cornerRadius: 9))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text("中国 IP")
                                .font(.headline)
                            StatusPill(text: "离线可用", symbol: "checkmark.circle.fill", tint: ShadowcatTheme.direct)
                        }
                        Text(
                            store.state.geoIPUpdatedAt.map {
                                String(localized: "最近更新：\($0.formatted(date: .abbreviated, time: .shortened))")
                            } ?? String(localized: "随安装包内置离线数据")
                        )
                        .font(.caption)
                        .foregroundStyle(contrast == .increased ? .primary : .secondary)
                    }
                }
                .padding(.vertical, 2)
                geoIPUpdateControl
            } header: {
                Text("内置规则集")
            }

            Section("导入的规则集") {
                if store.state.ruleSets.isEmpty {
                    Text("尚未导入规则集，点右上角加号从文件或 HTTPS 添加。")
                        .foregroundStyle(contrast == .increased ? .primary : .secondary)
                }

                ForEach(store.state.ruleSets) { ruleSet in
                    ruleSetRow(ruleSet)
                }
            }

            if let error = updates.error {
                Section {
                    InlineMessage(title: "操作失败", detail: Text(error), symbol: "exclamationmark.circle", tint: ShadowcatTheme.reject)
                }
            } else if let lastUpdate = updates.lastUpdate {
                Section {
                    LabeledContentRow("最近刷新", value: lastUpdate.formatted(date: .omitted, time: .shortened))
                }
            }
        }
        .groupedAppList()
        .scrollContentBackground(.hidden)
        .background(ShadowcatTheme.canvas)
    }

    @ViewBuilder
    private var geoIPUpdateControl: some View {
        if updates.operation == .geoIP {
            ProgressView("正在更新中国 IP 数据…")
        } else {
            Button("更新中国 IP 数据", systemImage: "arrow.clockwise") {
                run(.geoIP) {
                    try await store.updateGeoIP()
                    router.showBanner(String(localized: "已更新中国 IP 数据"))
                }
            }
            .disabled(updates.operation != nil)
        }
    }

    private func ruleSetRow(_ ruleSet: ImportedRuleSet) -> some View {
        let formatLabel = ruleSet.binary ? "SRS" : "JSON"
        let sourceLabel = ruleSet.sourceURL == nil ? String(localized: "本地文件") : String(localized: "远程 HTTPS")
        let isRefreshingThis = updates.operation == .refresh(ruleSet.id)

        return HStack(spacing: 8) {
            HStack(spacing: 12) {
                Image(systemName: ruleSet.sourceURL == nil ? "doc.text" : "link")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(ShadowcatTheme.proxy)
                    .frame(width: 30, height: 30)
                    .background(ShadowcatTheme.tintFill(ShadowcatTheme.proxy, contrast: contrast), in: .rect(cornerRadius: 8))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(ruleSet.name)
                            .font(.headline)
                            .lineLimit(1)
                        StatusPill(text: formatLabel, symbol: "cube", tint: .secondary)
                    }
                    Text(verbatim: ruleSet.sourceURL?.host() ?? sourceLabel)
                        .font(.caption.monospaced())
                        .foregroundStyle(contrast == .increased ? .primary : .secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
            }
            .frame(minHeight: 44)
            .accessibilityElement(children: .combine)
            .accessibilityAction(named: Text("移除")) {
                setToRemove = ruleSet
            }

            if isRefreshingThis {
                ProgressView()
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityLabel("正在刷新规则集…")
            } else if ruleSet.sourceURL != nil {
                Button {
                    refreshRuleSet(ruleSet)
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(ShadowcatTheme.proxy)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .disabled(updates.operation != nil)
                .accessibilityLabel("刷新「\(ruleSet.name)」")
            }
        }
        .contextMenu {
            if ruleSet.sourceURL != nil {
                Button {
                    refreshRuleSet(ruleSet)
                } label: {
                    Label("刷新", systemImage: "arrow.clockwise")
                }
                .disabled(updates.operation != nil)

                Divider()
            }

            Button(role: .destructive) {
                setToRemove = ruleSet
            } label: {
                Label("移除", systemImage: "trash")
            }
        }
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            if ruleSet.sourceURL != nil {
                Button {
                    refreshRuleSet(ruleSet)
                } label: {
                    Label("刷新", systemImage: "arrow.clockwise")
                }
                .tint(ShadowcatTheme.proxy)
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                setToRemove = ruleSet
            } label: {
                Label("移除", systemImage: "trash")
            }
        }
    }

    private func run(_ pending: RuleSetUpdateState.Operation, work: @escaping () async throws -> Void) {
        let updates = updates
        guard updates.operation == nil else { return }
        updates.error = nil
        updates.operation = pending
        Task {
            defer { updates.operation = nil }
            do {
                try await work()
                updates.lastUpdate = Date()
            } catch {
                updates.error = error.localizedDescription
            }
        }
    }

    private func refreshRuleSet(_ ruleSet: ImportedRuleSet) {
        run(.refresh(ruleSet.id)) {
            try await store.refreshRuleSet(ruleSet)
            router.markDatasetRefreshed(isConnected: tunnel.isConnected, store: store, tunnel: tunnel)
            router.showBanner(String(localized: "已刷新规则集「\(ruleSet.name)」"))
        }
    }

    private func refreshAllRemoteRuleSets() async {
        let updates = updates
        let remotes = store.state.ruleSets.filter { $0.sourceURL != nil }
        guard !remotes.isEmpty, updates.operation == nil else { return }
        updates.operation = .refreshAll
        updates.error = nil
        defer { updates.operation = nil }
        var refreshed = 0
        for item in remotes {
            do {
                try await store.refreshRuleSet(item)
                refreshed += 1
            } catch {
                updates.error = error.localizedDescription
            }
        }
        if refreshed > 0 {
            updates.lastUpdate = Date()
            router.markDatasetRefreshed(isConnected: tunnel.isConnected, store: store, tunnel: tunnel)
            router.showBanner(String(localized: "已刷新 \(refreshed) 个远程规则集"))
        }
    }
}
#endif

struct RemoteRuleSetEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppRouter.self) private var router
    @EnvironmentObject private var store: ProxyStore
    @State private var address = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("HTTPS SRS 或 JSON 地址", text: $address)
                        .literalTextInput()
                        #if os(iOS)
                        .keyboardType(.URL)
                        #endif
                        .writingToolsBehavior(.disabled)
                        .disabled(busy)
                    if busy {
                        ProgressView("正在下载规则集…")
                    }
                } footer: {
                    Text("下载后的规则集可离线使用，并可添加到自定义规则的匹配条件中。")
                }

                if let error {
                    InlineMessage(title: "操作失败", detail: Text(error), symbol: "exclamationmark.circle", tint: .orange)
                }
            }
            .navigationTitle("添加规则集")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .disabled(busy)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("下载", action: download)
                        .disabled(busy || address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .presentationSizing(.form)
        .interactiveDismissDisabled(busy)
    }

    private func download() {
        guard !busy else { return }
        busy = true
        error = nil
        Task {
            defer { busy = false }
            do {
                try await store.importRemoteRuleSet(address)
                router.showBanner(String(localized: "已添加远程规则集"))
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
