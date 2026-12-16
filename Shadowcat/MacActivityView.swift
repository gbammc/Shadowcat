#if os(macOS)
import SwiftUI
import UniformTypeIdentifiers

struct MacActivityView: View {
    enum Scope: String, CaseIterable, Identifiable {
        case all
        case direct
        case proxied

        var id: Self { self }

        var title: LocalizedStringKey {
            switch self {
            case .all: "全部"
            case .direct: "仅直连"
            case .proxied: "仅代理"
            }
        }
    }

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(AppRouter.self) private var router
    @EnvironmentObject private var store: ProxyStore
    @EnvironmentObject private var tunnel: TunnelController
    @EnvironmentObject private var diagnostics: TunnelDiagnostics

    @State private var search = ""
    @State private var scope: Scope = .all
    @State private var showsAllRoutes = false

    private var managedProfile: ConnectionProfile? {
        guard let profile = store.profile, profile.rawFile == nil else { return nil }
        return profile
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
        let directCount = diagnostics.routes.filter(\.isDirect).count
        let proxyCount = diagnostics.routes.count - directCount
        let canExportLogs = diagnostics.hasLogs || tunnel.startupFailure != nil || tunnel.error != nil

        VStack(spacing: 0) {
            activityHeader(
                routeCount: diagnostics.routes.count,
                directCount: directCount,
                proxyCount: proxyCount
            )
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let error = tunnel.error {
                        MacSurfaceCard(padding: 12, accentBorder: MacTheme.reject) {
                            HStack(alignment: .top, spacing: 12) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.title3)
                                    .foregroundStyle(MacTheme.reject)
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("VPN 运行异常")
                                        .font(.callout.weight(.semibold))
                                    Text(error)
                                        .font(.caption)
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

                    if let rawProfile = store.profile, rawProfile.rawFile != nil {
                        rawProfileBanner(profile: rawProfile)
                    }

                    if let domain = parsedQueryDomain, let profile = managedProfile {
                        quickProxyBanner(domain: domain, profile: profile)
                    }

                    routesCard(filteredRoutes: filteredRoutes, nodes: nodes)
                }
                .frame(maxWidth: 1120)
                .padding(22)
                .frame(maxWidth: .infinity)
            }
        }
        .background(MacTheme.canvas)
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
                .help("导出核心日志")
            }
        }
        .searchable(
            text: $search,
            placement: .toolbar,
            prompt: "搜索域名、目标地址或规则"
        )
    }

    private func activityHeader(routeCount: Int, directCount: Int, proxyCount: Int) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                scopePills(routeCount: routeCount, directCount: directCount, proxyCount: proxyCount)
                Spacer(minLength: 12)
                liveCounters
            }
            VStack(alignment: .leading, spacing: 8) {
                scopePills(routeCount: routeCount, directCount: directCount, proxyCount: proxyCount)
                liveCounters
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(MacTheme.recessedSurface.opacity(0.65))
    }

    private func scopePills(routeCount: Int, directCount: Int, proxyCount: Int) -> some View {
        HStack(spacing: 6) {
            activityPill(.all, count: routeCount)
            activityPill(.direct, count: directCount)
            activityPill(.proxied, count: proxyCount)
        }
    }

    private func activityPill(_ target: Scope, count: Int) -> some View {
        let selected = scope == target
        return Button {
            scope = target
        } label: {
            HStack(spacing: 5) {
                Text(target.title)
                Text(verbatim: "\(count)")
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(selected ? Color.white.opacity(0.22) : MacTheme.hairline.opacity(0.22), in: Capsule())
            }
            .font(.callout.weight(selected ? .semibold : .medium))
            .foregroundStyle(selected ? Color.white : Color.primary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(selected ? MacTheme.proxy : MacTheme.cardSurface, in: Capsule())
            .overlay {
                if !selected {
                    Capsule().strokeBorder(MacTheme.hairline, lineWidth: 1)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private var liveCounters: some View {
        HStack(spacing: 12) {
            Label(diagnostics.download, systemImage: "arrow.down")
                .font(.callout.monospacedDigit())
                .foregroundStyle(MacTheme.direct)
            Label(diagnostics.upload, systemImage: "arrow.up")
                .font(.callout.monospacedDigit())
                .foregroundStyle(MacTheme.proxy)
        }
    }

    private func rawProfileBanner(profile: ConnectionProfile) -> some View {
        MacSurfaceCard(padding: 12, accentBorder: MacTheme.drift) {
            HStack(spacing: 12) {
                Image(systemName: "doc.text.fill")
                    .font(.title3)
                    .foregroundStyle(MacTheme.drift)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("当前使用高级 JSON 配置")
                        .font(.callout.weight(.semibold))
                    Text("方案「\(profile.name)」不支持在此一键添加代理规则；可切换到可编辑的分流配置。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 10)
                Button("切换到可编辑配置") {
                    switchToManagedProfile()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }

    private func quickProxyBanner(domain: ProxyDomain, profile: ConnectionProfile) -> some View {
        let coverage = profile.proxyCoverage(for: domain)
        let suffixCovered = coverage == .proxiedSuffix || (!domain.hasDistinctRegistrableSuffix && coverage != .notProxied)
        return MacSurfaceCard(padding: 12, accentBorder: suffixCovered ? MacTheme.direct : MacTheme.proxy) {
            HStack(spacing: 12) {
                Image(systemName: suffixCovered ? "checkmark.circle.fill" : "arrow.turn.up.right.circle.fill")
                    .font(.title3)
                    .foregroundStyle(suffixCovered ? MacTheme.direct : MacTheme.proxy)
                VStack(alignment: .leading, spacing: 2) {
                    Text(suffixCovered ? "「\(domain.registrableSuffix)」已在代理规则中" : "快速分流「\(domain.registrableSuffix)」")
                        .font(.callout.weight(.semibold))
                    Text(suffixCovered ? "当前方案的首位代理规则已覆盖该域名。" : "一键写入当前方案的首位代理规则，重连后生效。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if !suffixCovered {
                    Button("将「\(domain.registrableSuffix)」加入代理") {
                        addDomainToProxy(domain, scope: .suffix)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(MacTheme.proxy)
                    if domain.hasDistinctRegistrableSuffix && coverage == .notProxied {
                        Button("仅加「\(domain.host)」") {
                            addDomainToProxy(domain, scope: .exact)
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
        }
    }

    private func routesCard(filteredRoutes: [TunnelDiagnostics.Route], nodes: [ProxyNode]) -> some View {
        MacSurfaceCard(padding: 16) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("最近出站连接")
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Text("\(filteredRoutes.count) 条")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                if filteredRoutes.isEmpty {
                    Text(tunnel.isConnected ? "暂无匹配的连接记录。" : "连接 VPN 后，这里会实时记录每条请求的命中规则与出口。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 12)
                } else {
                    let visible = scope == .all && query.isEmpty && !showsAllRoutes
                        ? Array(filteredRoutes.prefix(20))
                        : filteredRoutes
                    VStack(spacing: 0) {
                        ForEach(Array(visible.enumerated()), id: \.element.id) { index, route in
                            routeRow(route, nodes: nodes)
                            if index < visible.count - 1 {
                                Divider()
                            }
                        }
                    }
                    if visible.count < filteredRoutes.count {
                        Button("展开全部 \(filteredRoutes.count) 条连接") {
                            showsAllRoutes = true
                        }
                        .buttonStyle(.link)
                        .font(.callout)
                    }
                }
            }
        }
    }

    private func routeRow(_ route: TunnelDiagnostics.Route, nodes: [ProxyNode]) -> some View {
        let domain = route.domain
        let coverage = domain.flatMap { managedProfile?.proxyCoverage(for: $0) } ?? .notProxied
        return HStack(spacing: 12) {
            Image(systemName: route.isDirect ? "arrow.right" : "arrow.turn.up.right")
                .font(.callout.weight(.semibold))
                .foregroundStyle(route.isDirect ? MacTheme.direct : MacTheme.proxy)
                .frame(width: 24, height: 24)
                .background(
                    MacTheme.tintFill(route.isDirect ? MacTheme.direct : MacTheme.proxy, contrast: contrast),
                    in: .rect(cornerRadius: 6)
                )
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: route.target.isEmpty ? route.resolvedOutboundLabel(nodes: nodes) : route.target)
                    .font(.callout.weight(.medium).monospaced())
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .environment(\.layoutDirection, .leftToRight)
                Text(verbatim: route.metadataSummary(nodes: nodes))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 10)

            if let domain, managedProfile != nil {
                if coverage != .notProxied {
                    MacStatusPill(text: "已在代理规则中", symbol: "checkmark.circle.fill", tint: MacTheme.direct)
                } else {
                    Button {
                        addDomainToProxy(domain, scope: .suffix)
                    } label: {
                        Label("加入代理", systemImage: "plus.circle")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            } else {
                MacStatusPill(
                    text: route.isDirect ? String(localized: "直连") : String(localized: "代理"),
                    symbol: route.isDirect ? "arrow.right" : "arrow.turn.up.right",
                    tint: route.isDirect ? MacTheme.direct : MacTheme.proxy
                )
            }
        }
        .padding(.vertical, 7)
        .contextMenu {
            if let domain, managedProfile != nil {
                let canAddSuffix = coverage != .proxiedSuffix
                let canAddExact = domain.hasDistinctRegistrableSuffix && coverage == .notProxied
                if canAddSuffix {
                    Button("将「\(domain.registrableSuffix)」加入代理", systemImage: "arrow.turn.up.right") {
                        addDomainToProxy(domain, scope: .suffix)
                    }
                }
                if canAddExact {
                    Button("仅将「\(domain.host)」加入代理", systemImage: "scope") {
                        addDomainToProxy(domain, scope: .exact)
                    }
                }
                if canAddSuffix || canAddExact {
                    Divider()
                }
            }
            if let domain {
                Button("复制域名", systemImage: "doc.on.doc") {
                    AppClipboard.copy(domain.host)
                    router.showBanner(String(localized: "已复制域名"))
                }
            }
            if !route.target.isEmpty {
                Button("复制目标地址", systemImage: "link") {
                    AppClipboard.copy(route.target)
                    router.showBanner(String(localized: "已复制目标地址"))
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

    private func switchToManagedProfile() {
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
}

struct MacRuleSetsView: View {
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(AppRouter.self) private var router
    @EnvironmentObject private var store: ProxyStore
    @EnvironmentObject private var tunnel: TunnelController

    @State private var setToRemove: ImportedRuleSet?
    @State private var isShowingFileImporter = false

    private var updates: RuleSetUpdateState { router.ruleSetUpdates }

    private var allowedRuleSetTypes: [UTType] {
        [.json, UTType(filenameExtension: "srs") ?? .data]
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                geoIPCard

                if let error = updates.error {
                    MacSurfaceCard(padding: 14, accentBorder: MacTheme.reject) {
                        HStack(spacing: 10) {
                            Image(systemName: "exclamationmark.circle.fill")
                                .foregroundStyle(MacTheme.reject)
                            Text(error)
                                .font(.callout)
                            Spacer()
                        }
                    }
                }

                importedRuleSetsCard
            }
            .frame(maxWidth: 1120)
            .padding(22)
            .frame(maxWidth: .infinity)
        }
        .background(MacTheme.canvas)
        .navigationTitle("规则集与 GeoIP")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("从本地文件导入…", systemImage: "doc.badge.plus") {
                        isShowingFileImporter = true
                    }
                    Button("添加远程 HTTPS 规则集…", systemImage: "link") {
                        router.present(.remoteRuleSetEditor, returnFocusTo: .addRemoteRuleSetButton)
                    }
                } label: {
                    Label("添加规则集", systemImage: "plus")
                }
                .help("从文件或 HTTPS 导入规则集")
                .disabled(updates.operation != nil)
                .restoresAccessibilityFocus(.addRemoteRuleSetButton)
            }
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

    private var geoIPCard: some View {
        MacSurfaceCard(padding: 18) {
            HStack(spacing: 14) {
                Image(systemName: "globe.asia.australia.fill")
                    .font(.title2)
                    .foregroundStyle(MacTheme.direct)
                    .frame(width: 42, height: 42)
                    .background(MacTheme.tintFill(MacTheme.direct, contrast: contrast), in: .rect(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text("内置中国 IP 数据库（geoip-cn）")
                            .font(.headline)
                        MacStatusPill(text: "离线可用", symbol: "checkmark.circle.fill", tint: MacTheme.direct)
                    }
                    Text(
                        store.state.geoIPUpdatedAt.map {
                            String(localized: "最近更新：\($0.formatted(date: .abbreviated, time: .shortened)) · 供智能分流与自动 DNS 使用")
                        } ?? String(localized: "随安装包内置离线数据 · 更新失败时会自动保留现有版本")
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer()
                if updates.operation == .geoIP {
                    ProgressView("正在更新…").controlSize(.small)
                } else {
                    Button("更新中国 IP 数据", systemImage: "arrow.clockwise") {
                        run(.geoIP) {
                            try await store.updateGeoIP()
                            router.showBanner(String(localized: "已更新中国 IP 数据"))
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(updates.operation != nil)
                }
            }
        }
    }

    private var importedRuleSetsCard: some View {
        MacSurfaceCard(padding: 18) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("导入的规则集")
                            .font(.headline)
                            .accessibilityAddTraits(.isHeader)
                        Text("支持本地或远程 HTTPS 的 sing-box SRS / JSON 规则集，可在分流规则条件中引用。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if store.state.ruleSets.contains(where: { $0.sourceURL != nil }) {
                        Button("刷新全部远程", systemImage: "arrow.clockwise") {
                            Task { await refreshAllRemoteRuleSets() }
                        }
                        .buttonStyle(.bordered)
                        .disabled(updates.operation != nil)
                    }
                }

                if store.state.ruleSets.isEmpty {
                    HStack(spacing: 12) {
                        Button("从本地文件导入…", systemImage: "doc.badge.plus") {
                            isShowingFileImporter = true
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(MacTheme.proxy)

                        Button("添加远程 HTTPS 规则集…", systemImage: "link") {
                            router.present(.remoteRuleSetEditor, returnFocusTo: .addRemoteRuleSetButton)
                        }
                        .buttonStyle(.bordered)
                    }
                    .padding(.vertical, 8)
                } else {
                    VStack(spacing: 8) {
                        ForEach(store.state.ruleSets) { ruleSet in
                            HStack(spacing: 12) {
                                Image(systemName: ruleSet.sourceURL == nil ? "doc.text" : "link")
                                    .foregroundStyle(MacTheme.proxy)
                                    .frame(width: 28, height: 28)
                                    .background(MacTheme.tintFill(MacTheme.proxy, contrast: contrast), in: .rect(cornerRadius: 7))

                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 8) {
                                        Text(ruleSet.name)
                                            .font(.callout.weight(.semibold))
                                        MacStatusPill(
                                            text: ruleSet.binary ? "SRS" : "JSON",
                                            symbol: "cube",
                                            tint: .secondary
                                        )
                                    }
                                    Text(ruleSet.sourceURL?.host() ?? String(localized: "本地导入文件"))
                                        .font(.caption.monospaced())
                                        .foregroundStyle(.secondary)
                                }

                                Spacer()

                                if updates.operation == .refresh(ruleSet.id) {
                                    ProgressView().controlSize(.small)
                                } else {
                                    if ruleSet.sourceURL != nil {
                                        Button("刷新", systemImage: "arrow.clockwise") {
                                            refreshRuleSet(ruleSet)
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                        .disabled(updates.operation != nil)
                                    }
                                    Button("移除", systemImage: "trash", role: .destructive) {
                                        setToRemove = ruleSet
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    .disabled(updates.operation != nil)
                                }
                            }
                            .padding(12)
                            .background(MacTheme.recessedSurface, in: .rect(cornerRadius: 10))
                        }
                    }
                }
            }
        }
    }

    private func run(_ pending: RuleSetUpdateState.Operation, work: @escaping () async throws -> Void) {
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

struct MacProfilesView: View {
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(AppRouter.self) private var router
    @EnvironmentObject private var store: ProxyStore
    @State private var profileToDelete: ConnectionProfile?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                MacSurfaceCard(padding: 18) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("全部连接配置方案")
                                    .font(.headline)
                                    .accessibilityAddTraits(.isHeader)
                                Text("每份方案独立保存分流模式、DNS 策略、自定义规则与首选节点。")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("新建方案", systemImage: "plus") {
                                router.present(.profileEditor(.create))
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(MacTheme.proxy)
                        }

                        VStack(spacing: 8) {
                            ForEach(store.state.profiles) { profile in
                                profileCardRow(profile)
                            }
                        }
                    }
                }

                MacSurfaceCard(padding: 18) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("导入与备份")
                            .font(.headline)
                            .accessibilityAddTraits(.isHeader)
                        Text("分流备份包含规则、DNS 及引用的规则集文件；节点密码与订阅地址留在系统钥匙串中，不会随备份导出。")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        HStack(spacing: 10) {
                            Button("导入高级 sing-box JSON…", systemImage: "doc.badge.plus") {
                                router.requestProfileFileImport(.rawSingBoxJSON)
                            }
                            .buttonStyle(.bordered)

                            Button("恢复分流备份…", systemImage: "tray.and.arrow.down") {
                                router.requestProfileFileImport(.profileBackup)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
            }
            .frame(maxWidth: 1120)
            .padding(22)
            .frame(maxWidth: .infinity)
        }
        .background(MacTheme.canvas)
        .navigationTitle("配置方案")
        .alert(
            "删除此配置？",
            isPresented: Binding(get: { profileToDelete != nil }, set: { if !$0 { profileToDelete = nil } }),
            presenting: profileToDelete
        ) { profile in
            Button("删除", role: .destructive) {
                do {
                    try store.deleteProfile(profile.id)
                } catch {
                    store.error = error.localizedDescription
                }
            }
            Button("取消", role: .cancel) {}
        } message: { profile in
            Text("将删除配置「\(profile.name)」，已添加的节点不会被删除。")
        }
    }

    private func profileCardRow(_ profile: ConnectionProfile) -> some View {
        let isSelected = profile.id == store.profile?.id
        return HStack(spacing: 12) {
            Image(systemName: profile.rawFile == nil ? "slider.horizontal.3" : "doc.text")
                .foregroundStyle(isSelected ? MacTheme.proxy : .secondary)
                .frame(width: 32, height: 32)
                .background(
                    MacTheme.tintFill(isSelected ? MacTheme.proxy : .secondary, contrast: contrast),
                    in: .rect(cornerRadius: 8)
                )

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(profile.name)
                        .font(.callout.weight(.semibold))
                    if isSelected {
                        MacStatusPill(text: "当前方案", symbol: "checkmark.circle.fill", tint: MacTheme.proxy)
                    }
                }
                Text(
                    profile.rawFile == nil
                        ? "\(profile.routing.title) · \(profile.dns.title) DNS · \(profile.rules.filter(\.enabled).count) 条启用规则"
                        : String(localized: "高级 sing-box JSON 配置")
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Spacer(minLength: 10)

            HStack(spacing: 6) {
                if !isSelected {
                    Button("切换使用") {
                        do {
                            try store.selectProfile(profile.id)
                        } catch {
                            store.error = error.localizedDescription
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(MacTheme.proxy)
                    .controlSize(.small)
                }

                Button("重命名") {
                    router.present(.profileEditor(.rename(profile)))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                if profile.rawFile == nil {
                    Button("备份…") {
                        router.exportProfileBackup(profile, store: store)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                } else {
                    Button("提取节点") {
                        do {
                            try store.copyShadowsocksNodes(from: profile)
                            router.showBanner(String(localized: "已提取节点并切换到智能分流"))
                        } catch {
                            store.error = error.localizedDescription
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                if store.state.profiles.count > 1 {
                    Button(role: .destructive) {
                        profileToDelete = profile
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityLabel("删除配置「\(profile.name)」")
                }
            }
        }
        .padding(12)
        .background(
            isSelected ? MacTheme.tintFill(MacTheme.proxy, contrast: contrast) : MacTheme.recessedSurface,
            in: .rect(cornerRadius: 10)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(
                    isSelected ? MacTheme.tintBorder(MacTheme.proxy, contrast: contrast) : .clear,
                    lineWidth: 1
                )
        }
    }
}
#endif
