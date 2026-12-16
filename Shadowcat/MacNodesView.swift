#if os(macOS)
import AppKit
import SwiftUI

struct MacNodesView: View {
    enum SortColumn: String, CaseIterable {
        case name
        case endpoint
        case latency
    }

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(AppRouter.self) private var router
    @EnvironmentObject private var store: ProxyStore
    @EnvironmentObject private var tunnel: TunnelController
    @EnvironmentObject private var diagnostics: TunnelDiagnostics

    @State private var missingPasswordIDs: Set<UUID> = []
    @State private var nodeToDelete: ProxyNode?
    @State private var subscriptionToRemove: Subscription?
    @State private var sortColumn: SortColumn = .name
    @State private var sortAscending = true

    private var nodeList: NodeListState { router.nodeList }

    private var query: String {
        nodeList.search.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var effectiveScope: NodeFilterScope {
        switch nodeList.filterScope {
        case .all:
            return .all
        case .favorites:
            return store.state.nodes.contains(where: \.favorite) ? .favorites : .all
        case .local:
            return !store.state.subscriptions.isEmpty ? .local : .all
        case .subscription(let id):
            return store.state.subscriptions.contains(where: { $0.id == id }) ? .subscription(id) : .all
        }
    }

    private var filteredNodes: [ProxyNode] {
        let scope = effectiveScope
        let searchQuery = query
        let filtered = store.state.nodes.filter { node in
            if !searchQuery.isEmpty {
                let matches = node.name.localizedCaseInsensitiveContains(searchQuery)
                    || node.host.localizedCaseInsensitiveContains(searchQuery)
                guard matches else { return false }
            }
            switch scope {
            case .all: return true
            case .favorites: return node.favorite
            case .local: return node.subscriptionID == nil
            case .subscription(let id): return node.subscriptionID == id
            }
        }

        return filtered.sorted { lhs, rhs in
            if sortColumn == .name && lhs.favorite != rhs.favorite {
                return lhs.favorite
            }
            let comparison: ComparisonResult
            switch sortColumn {
            case .name:
                comparison = lhs.name.localizedStandardCompare(rhs.name)
            case .endpoint:
                comparison = lhs.endpoint.localizedStandardCompare(rhs.endpoint)
            case .latency:
                let lKey = latencySortKey(lhs)
                let rKey = latencySortKey(rhs)
                if lKey < rKey {
                    comparison = .orderedAscending
                } else if lKey > rKey {
                    comparison = .orderedDescending
                } else {
                    comparison = .orderedSame
                }
            }
            if comparison != .orderedSame {
                return sortAscending ? (comparison == .orderedAscending) : (comparison == .orderedDescending)
            }
            let nameTie = lhs.name.localizedStandardCompare(rhs.name)
            if nameTie != .orderedSame {
                return nameTie == .orderedAscending
            }
            return lhs.id.uuidString < rhs.id.uuidString
        }
    }

    private var configuredNodeID: ProxyNode.ID? {
        guard let profile = store.profile, profile.rawFile == nil, profile.selection == .manual else { return nil }
        return (store.state.nodes.first { $0.id == profile.selectedNode } ?? store.state.nodes.first)?.id
    }

    private var testableTags: [String] {
        store.state.nodes
            .filter { !missingPasswordIDs.contains($0.id) && router.canProbeNodeTag($0.tag, isConnected: tunnel.isConnected) }
            .map(\.tag)
    }

    private var isRefreshingSubscriptions: Bool {
        nodeList.isRefreshingAllSubscriptions || nodeList.refreshingSubscriptionID != nil
    }

    var body: some View {
        @Bindable var nodeList = nodeList
        let nodes = filteredNodes
        let inspectedNode = nodes.first { $0.id == nodeList.inspectedNodeID }
            ?? nodes.first { $0.id == configuredNodeID }
            ?? nodes.first

        VStack(spacing: 0) {
            if !store.state.nodes.isEmpty || !store.state.subscriptions.isEmpty {
                filterAndControlBar
                Divider()
            }

            if store.state.nodes.isEmpty {
                emptyOnboardingCanvas
            } else if nodes.isEmpty {
                emptySearchCanvas
            } else {
                GeometryReader { proxy in
                    let showSideInspector = nodeList.showsInspector && inspectedNode != nil && proxy.size.width >= 640
                    let listWidth = showSideInspector ? proxy.size.width - 285 : proxy.size.width
                    HStack(spacing: 0) {
                        nodeListColumn(
                            nodes: nodes,
                            showsEndpointColumn: listWidth >= 520
                        )
                        if showSideInspector, let inspectedNode {
                            Divider()
                            nodeInspector(inspectedNode)
                                .frame(width: 284)
                                .background(MacTheme.canvas)
                        }
                    }
                }
            }
        }
        .background(MacTheme.canvas)
        .navigationTitle("节点")
        .searchable(
            text: $nodeList.search,
            placement: .toolbar,
            prompt: "搜索节点名称或服务器地址"
        )
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button {
                        router.importFromClipboard(store: store, returnFocusTo: .nodesAddButton)
                    } label: {
                        Label("从剪贴板粘贴 ss:// 链接", systemImage: "doc.on.clipboard")
                    }
                    Button {
                        router.present(.linkImporter(), returnFocusTo: .nodesAddButton)
                    } label: {
                        Label("导入节点链接…", systemImage: "link.badge.plus")
                    }
                    Divider()
                    Button {
                        router.present(.subscriptionEditor, returnFocusTo: .nodesAddButton)
                    } label: {
                        Label("添加 HTTPS 订阅…", systemImage: "dot.radiowaves.up.forward")
                    }
                    Button {
                        router.present(.createNode, returnFocusTo: .nodesAddButton)
                    } label: {
                        Label("手动添加节点…", systemImage: "square.and.pencil")
                    }
                } label: {
                    Label("添加节点或订阅", systemImage: "plus")
                }
                .help("添加节点或订阅")
                .accessibilityIdentifier("nodes.add")
                .restoresAccessibilityFocus(.nodesAddButton)
            }

            ToolbarSpacer(.fixed, placement: .primaryAction)

            ToolbarItem(placement: .primaryAction) {
                Button {
                    nodeList.showsInspector.toggle()
                } label: {
                    Label(
                        nodeList.showsInspector ? "隐藏详情栏" : "显示详情栏",
                        systemImage: "sidebar.trailing"
                    )
                }
                .help(nodeList.showsInspector ? "隐藏右侧节点详情栏" : "显示右侧节点详情栏")
                .disabled(store.state.nodes.isEmpty)
            }
        }
        .task(id: store.state.nodes) {
            missingPasswordIDs = store.missingPasswordNodeIDs()
        }
        .onChange(of: effectiveScope, initial: true) { _, scope in
            nodeList.filterScope = scope
        }
        .onChange(of: nodes.map(\.id), initial: true) { _, visibleIDs in
            if let current = nodeList.inspectedNodeID, !visibleIDs.contains(current) {
                nodeList.inspectedNodeID = visibleIDs.first
            }
        }
        .alert(
            "删除节点？",
            isPresented: Binding(get: { nodeToDelete != nil }, set: { if !$0 { nodeToDelete = nil } }),
            presenting: nodeToDelete
        ) { node in
            Button("删除", role: .destructive) {
                perform { try store.deleteNode(node) }
            }
            Button("取消", role: .cancel) {}
        } message: { node in
            Text("将从此设备移除「\(node.name)」。")
        }
        .alert(
            "移除订阅？",
            isPresented: Binding(get: { subscriptionToRemove != nil }, set: { if !$0 { subscriptionToRemove = nil } }),
            presenting: subscriptionToRemove
        ) { subscription in
            Button("移除订阅", role: .destructive) {
                perform { try store.removeSubscription(subscription) }
            }
            Button("取消", role: .cancel) {}
        } message: { _ in
            Text("已下载的节点会保留在此设备上。")
        }
    }

    private var filterAndControlBar: some View {
        let filters = ScrollView(.horizontal, showsIndicators: false) { scopePills }
        let controls = HStack(spacing: 8) {
            strategyPicker
            nodeActions
        }
        .fixedSize(horizontal: true, vertical: false)

        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                scopePills
                Spacer(minLength: 8)
                controls
            }
            VStack(alignment: .leading, spacing: 8) {
                filters
                controls
            }
            VStack(alignment: .trailing, spacing: 8) {
                HStack(spacing: 8) {
                    filters
                    strategyPicker.fixedSize()
                }
                nodeActions
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(MacTheme.recessedSurface.opacity(0.65))
    }

    private var scopePills: some View {
        HStack(spacing: 6) {
            scopePill(title: String(localized: "全部"), count: store.state.nodes.count, scope: .all)

            let favoriteCount = store.state.nodes.filter(\.favorite).count
            if favoriteCount > 0 {
                scopePill(title: String(localized: "收藏"), count: favoriteCount, symbol: "star.fill", scope: .favorites)
            }

            if !store.state.subscriptions.isEmpty {
                let localCount = store.state.nodes.filter { $0.subscriptionID == nil }.count
                scopePill(title: String(localized: "本地"), count: localCount, scope: .local)
            }

            ForEach(store.state.subscriptions) { sub in
                let count = store.state.nodes.filter { $0.subscriptionID == sub.id }.count
                scopePill(title: sub.name, count: count, symbol: "dot.radiowaves.up.forward", scope: .subscription(sub.id))
            }
        }
    }

    private func scopePill(
        title: String,
        count: Int,
        symbol: String? = nil,
        scope: NodeFilterScope
    ) -> some View {
        let selected = effectiveScope == scope
        return Button {
            nodeList.filterScope = scope
        } label: {
            HStack(spacing: 5) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.caption2)
                        .accessibilityHidden(true)
                }
                Text(verbatim: title)
                Text(verbatim: "\(count)")
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(
                        selected ? Color.white.opacity(0.22) : MacTheme.hairline.opacity(0.22),
                        in: Capsule()
                    )
            }
            .font(.callout.weight(selected ? .semibold : .medium))
            .foregroundStyle(selected ? Color.white : Color.primary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                selected ? MacTheme.proxy : MacTheme.cardSurface,
                in: Capsule()
            )
            .overlay {
                if !selected {
                    Capsule().strokeBorder(MacTheme.hairline, lineWidth: 1)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private var strategyPicker: some View {
        if let profile = store.profile, profile.rawFile == nil, !store.state.nodes.isEmpty {
            Picker("选择方式", selection: Binding(
                get: { profile.selection },
                set: { value in
                    guard value != profile.selection else { return }
                    Task { @MainActor in
                        guard var updated = store.profile, updated.id == profile.id, updated.selection != value else { return }
                        updated.selection = value
                        perform { try store.updateProfile(updated) }
                    }
                }
            )) {
                Text("手动选择").tag(NodeSelection.manual)
                Text("自动测速").tag(NodeSelection.latency)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .help("手动指定固定出口节点，或由 sing-box 按延迟自动择优。")
        }
    }

    private var nodeActions: some View {
        HStack(spacing: 8) {
            if !store.state.subscriptions.isEmpty {
                subscriptionsMenu
            }

            if !testableTags.isEmpty {
                Button {
                    diagnostics.testAll(testableTags)
                } label: {
                    if diagnostics.isTestingAny(testableTags) {
                        HStack(spacing: 5) {
                            ProgressView().controlSize(.mini)
                            Text("测速中…")
                        }
                    } else {
                        Label("全部测速", systemImage: "speedometer")
                    }
                }
                .buttonStyle(.bordered)
                .disabled(diagnostics.isTestingAny(testableTags))
            }
        }
    }

    private var subscriptionsMenu: some View {
        Menu {
            Button {
                Task { await refreshAllSubscriptions() }
            } label: {
                Label("刷新全部订阅", systemImage: "arrow.clockwise")
            }
            .disabled(isRefreshingSubscriptions)

            Divider()

            ForEach(store.state.subscriptions) { subscription in
                Menu(subscription.name) {
                    let count = store.state.nodes.filter { $0.subscriptionID == subscription.id }.count
                    Text("\(count) 个节点 · 更新于 \(subscription.updatedAt.formatted(.relative(presentation: .named)))")
                    Divider()
                    Button("立即刷新", systemImage: "arrow.clockwise") {
                        Task { await refreshSingleSubscription(subscription) }
                    }
                    .disabled(isRefreshingSubscriptions)
                    Button("移除订阅", systemImage: "trash", role: .destructive) {
                        subscriptionToRemove = subscription
                    }
                    .disabled(isRefreshingSubscriptions)
                }
            }
        } label: {
            HStack(spacing: 5) {
                if isRefreshingSubscriptions {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "dot.radiowaves.up.forward")
                }
                Text("订阅")
            }
        }
        .accessibilityIdentifier("nodes.subscriptions")
    }

    private func nodeListColumn(nodes: [ProxyNode], showsEndpointColumn: Bool) -> some View {
        @Bindable var nodeList = nodeList
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                sortHeader("节点", column: .name)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if showsEndpointColumn {
                    sortHeader("服务器地址", column: .endpoint)
                        .frame(width: 185, alignment: .leading)
                }
                sortHeader("延迟", column: .latency)
                    .frame(width: 92, alignment: .trailing)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .background(MacTheme.recessedSurface.opacity(0.45))

            Divider()

            List(nodes, selection: $nodeList.inspectedNodeID) { node in
                nodeRow(node, isInspected: node.id == nodeList.inspectedNodeID, showsEndpointColumn: showsEndpointColumn)
                    .tag(node.id)
                    .background(NodeListSelectionStyle().allowsHitTesting(false))
                    .listRowInsets(EdgeInsets(top: 4, leading: 10, bottom: 4, trailing: 10))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .accessibilityIdentifier("nodes.table")
            .contextMenu(forSelectionType: ProxyNode.ID.self) { ids in
                if let node = nodes.first(where: { ids.contains($0.id) }) {
                    nodeContextActions(node)
                }
            } primaryAction: { ids in
                if let node = nodes.first(where: { ids.contains($0.id) }) {
                    activateOrEdit(node)
                }
            }
            .onDeleteCommand {
                if let current = nodes.first(where: { $0.id == nodeList.inspectedNodeID }) {
                    nodeToDelete = current
                }
            }
            .onKeyPress(.return) {
                guard let current = nodes.first(where: { $0.id == nodeList.inspectedNodeID }) else { return .ignored }
                activateOrEdit(current)
                return .handled
            }
        }
    }

    private func sortHeader(_ title: LocalizedStringKey, column: SortColumn) -> some View {
        Button {
            if sortColumn == column {
                sortAscending.toggle()
            } else {
                sortColumn = column
                sortAscending = true
            }
        } label: {
            HStack(spacing: 4) {
                Text(title)
                if sortColumn == column {
                    Image(systemName: sortAscending ? "chevron.up" : "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                }
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(sortColumn == column ? .primary : .secondary)
        }
        .buttonStyle(.plain)
    }

    private func nodeRow(_ node: ProxyNode, isInspected: Bool, showsEndpointColumn: Bool) -> some View {
        let isActiveManual = node.id == configuredNodeID
        let isAutoElected = store.profile?.rawFile == nil
            && store.profile?.selection == .latency
            && tunnel.isConnected
            && diagnostics.selectedTag == node.tag
        let isMissingPassword = missingPasswordIDs.contains(node.id)
        let isOutlet = !isMissingPassword && (isActiveManual || isAutoElected)
        let outletTint = isAutoElected ? MacTheme.direct : MacTheme.proxy
        let dotTint = isMissingPassword ? MacTheme.drift : (isOutlet ? outletTint : MacTheme.hairline)
        let subName = store.state.subscriptions.first(where: { $0.id == node.subscriptionID })?.name

        return HStack(spacing: 12) {
            HStack(spacing: 12) {
                HStack(spacing: 10) {
                    Circle()
                        .fill(dotTint)
                        .frame(width: 8, height: 8)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(node.name)
                                .font(.callout.weight(isOutlet ? .semibold : .medium))
                                .lineLimit(1)
                            if isOutlet {
                                MacStatusPill(
                                    text: isAutoElected ? String(localized: "自动优选") : String(localized: "当前使用"),
                                    symbol: isAutoElected ? "bolt.circle.fill" : "checkmark.circle.fill",
                                    tint: outletTint
                                )
                                .fixedSize(horizontal: true, vertical: false)
                                .clipShape(Capsule())
                            }
                            if node.favorite {
                                Image(systemName: "star.fill")
                                    .font(.caption2)
                                    .foregroundStyle(MacTheme.drift)
                                    .accessibilityLabel("已收藏")
                            }
                        }

                        Text(showsEndpointColumn ? (subName ?? String(localized: "本地节点")) : node.endpoint)
                            .font(showsEndpointColumn ? .caption : .caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if showsEndpointColumn {
                    Text(verbatim: node.endpoint)
                        .font(.callout.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(width: 185, alignment: .leading)
                        .environment(\.layoutDirection, .leftToRight)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityActions {
                if canUseNode(node) {
                    Button("使用此节点") { selectNode(node) }
                }
                if canProbeNode(node) && !diagnostics.isTesting(node.tag) {
                    Button("测试延迟") { diagnostics.test(node.tag) }
                }
                Button("编辑节点") { openEditor(for: node) }
            }

            Group {
                if isMissingPassword {
                    MacStatusPill(text: "缺密码", symbol: "exclamationmark.triangle.fill", tint: MacTheme.drift)
                        .clipShape(Capsule())
                } else {
                    nodeLatencyPill(node)
                }
            }
            .frame(width: 92, alignment: .trailing)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            isInspected
                ? MacTheme.tintFill(MacTheme.proxy, contrast: contrast)
                : MacTheme.cardSurface,
            in: .rect(cornerRadius: 10)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(
                    isInspected
                        ? MacTheme.tintBorder(MacTheme.proxy, contrast: contrast)
                        : MacTheme.hairline,
                    lineWidth: isInspected ? 1.2 : 0.75
                )
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func nodeContextActions(_ node: ProxyNode) -> some View {
        let isMissingPassword = missingPasswordIDs.contains(node.id)
        if canUseNode(node) {
            Button("使用此节点", systemImage: "checkmark.circle") { selectNode(node) }
        }
        if canProbeNode(node) {
            Button("测试延迟", systemImage: "speedometer") { diagnostics.test(node.tag) }
                .disabled(diagnostics.isTesting(node.tag))
        }
        Button("编辑节点…", systemImage: "pencil") { openEditor(for: node) }
        if !isMissingPassword {
            Button("导出节点链接…", systemImage: "square.and.arrow.up") { exportLink(for: node) }
        }
        Button(node.favorite ? "取消收藏" : "收藏", systemImage: node.favorite ? "star.slash" : "star") {
            perform { try store.favorite(node) }
        }
        Divider()
        Button("删除节点", systemImage: "trash", role: .destructive) { nodeToDelete = node }
    }

    private func activateOrEdit(_ node: ProxyNode) {
        if canUseNode(node) {
            selectNode(node)
        } else if missingPasswordIDs.contains(node.id) {
            openEditor(for: node)
        }
    }

    @ViewBuilder
    private func nodeLatencyPill(_ node: ProxyNode) -> some View {
        if diagnostics.isTesting(node.tag) {
            HStack(spacing: 4) {
                ProgressView().controlSize(.mini)
                Text("测速")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } else if diagnostics.hasProbe(node.tag) {
            let status = diagnostics.probeStatus(node.tag)
            let ms = parseLatency(status)
            let tint: Color = if let ms {
                ms < 150 ? MacTheme.direct : (ms <= 400 ? MacTheme.drift : .secondary)
            } else {
                MacTheme.drift
            }
            MacStatusPill(
                text: ms.map { "\($0) ms" } ?? String(localized: "超时"),
                symbol: ms != nil ? "bolt.fill" : "exclamationmark.circle",
                tint: tint
            )
            .clipShape(Capsule())
        } else if canProbeNode(node) {
            Button("测速") {
                diagnostics.test(node.tag)
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .accessibilityLabel("测试「\(node.name)」延迟")
        } else {
            Text("未测试")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func nodeInspector(_ node: ProxyNode) -> some View {
        let isActiveManual = node.id == configuredNodeID
        let isAutoElected = store.profile?.rawFile == nil
            && store.profile?.selection == .latency
            && tunnel.isConnected
            && diagnostics.selectedTag == node.tag
        let isMissingPassword = missingPasswordIDs.contains(node.id)
        let subName = store.state.subscriptions.first(where: { $0.id == node.subscriptionID })?.name

        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    if isMissingPassword {
                        MacStatusPill(text: "此设备缺少密码", symbol: "exclamationmark.triangle.fill", tint: MacTheme.drift)
                    } else if isActiveManual {
                        MacStatusPill(text: "当前代理出口", symbol: "checkmark.circle.fill", tint: MacTheme.proxy)
                    } else if isAutoElected {
                        MacStatusPill(text: "当前自动优选", symbol: "bolt.circle.fill", tint: MacTheme.direct)
                    } else {
                        MacStatusPill(text: "备用节点", symbol: "server.rack", tint: .secondary)
                    }

                    Text(node.name)
                        .font(.title3.weight(.semibold))
                        .textSelection(.enabled)

                    Text(verbatim: node.endpoint)
                        .font(.callout.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .environment(\.layoutDirection, .leftToRight)
                }

                VStack(spacing: 8) {
                    if canUseNode(node) {
                        Button {
                            selectNode(node)
                        } label: {
                            Label("使用此节点", systemImage: "checkmark.circle.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(MacTheme.proxy)
                        .controlSize(.large)
                        .accessibilityIdentifier("nodes.use-selected")
                    } else if isMissingPassword {
                        Button {
                            openEditor(for: node)
                        } label: {
                            Label("补填节点密码", systemImage: "key.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(MacTheme.drift)
                        .controlSize(.large)
                    }

                    if canProbeNode(node) {
                        Button {
                            diagnostics.test(node.tag)
                        } label: {
                            Label(
                                diagnostics.isTesting(node.tag) ? "正在测速…" : "测试此节点延迟",
                                systemImage: "speedometer"
                            )
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .disabled(diagnostics.isTesting(node.tag))
                    }
                }

                MacSurfaceCard(padding: 12) {
                    VStack(alignment: .leading, spacing: 10) {
                        inspectorRow("服务器", value: node.host, monospaced: true)
                        Divider()
                        inspectorRow("端口", value: String(node.port), monospaced: true)
                        Divider()
                        inspectorRow("加密方式", value: node.method, monospaced: true)
                        Divider()
                        inspectorRow("来源", value: subName ?? String(localized: "本地手动添加"), monospaced: false)
                        Divider()
                        inspectorRow("实时延迟", value: diagnostics.probeStatus(node.tag), monospaced: true)
                    }
                }

                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        Button {
                            openEditor(for: node)
                        } label: {
                            Label("编辑", systemImage: "pencil")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)

                        Button {
                            perform { try store.favorite(node) }
                        } label: {
                            Label(node.favorite ? "取消收藏" : "收藏", systemImage: node.favorite ? "star.slash" : "star")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }

                    if !isMissingPassword {
                        Button {
                            exportLink(for: node)
                        } label: {
                            Label("导出 ss:// 节点链接…", systemImage: "square.and.arrow.up")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }

                    Button(role: .destructive) {
                        nodeToDelete = node
                    } label: {
                        Label("删除此节点", systemImage: "trash")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }

                if store.profile?.rawFile == nil {
                    Text("提示：双击左侧节点行或按回车可直接切换为当前代理出口。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(16)
        }
        .accessibilityIdentifier("nodes.details")
    }

    private func inspectorRow(_ label: LocalizedStringKey, value: String, monospaced: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(verbatim: value)
                .font(monospaced ? .callout.monospaced() : .callout)
                .textSelection(.enabled)
                .lineLimit(2)
        }
    }

    private var emptyOnboardingCanvas: some View {
        VStack(spacing: 20) {
            Spacer(minLength: 20)
            MacSurfaceCard(padding: 28) {
                VStack(spacing: 16) {
                    ShadowcatPrismMark(tone: .idle, size: 42)

                    VStack(spacing: 6) {
                        Text("尚未添加 Shadowsocks 节点")
                            .font(.title3.weight(.semibold))
                        Text("从剪贴板一键导入 ss:// 链接，或添加自动更新的 HTTPS 订阅来源。")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }

                    HStack(spacing: 10) {
                        Button {
                            router.importFromClipboard(store: store, returnFocusTo: .nodesAddButton)
                        } label: {
                            Label("从剪贴板粘贴", systemImage: "doc.on.clipboard")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(MacTheme.proxy)
                        .controlSize(.large)

                        Button {
                            router.present(.linkImporter(), returnFocusTo: .nodesAddButton)
                        } label: {
                            Label("批量导入链接", systemImage: "link.badge.plus")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                    }

                    HStack(spacing: 12) {
                        Button {
                            router.present(.subscriptionEditor, returnFocusTo: .nodesAddButton)
                        } label: {
                            Label("添加 HTTPS 订阅", systemImage: "dot.radiowaves.up.forward")
                        }
                        .buttonStyle(.link)

                        Text("·").foregroundStyle(.tertiary)

                        Button {
                            router.present(.createNode, returnFocusTo: .nodesAddButton)
                        } label: {
                            Label("手动填写服务器", systemImage: "square.and.pencil")
                        }
                        .buttonStyle(.link)
                    }
                    .font(.callout)
                }
                .frame(maxWidth: .infinity)
            }
            .frame(maxWidth: 520)
            Spacer(minLength: 20)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptySearchCanvas: some View {
        ContentUnavailableView {
            Label("没有匹配的节点", systemImage: "magnifyingglass")
        } description: {
            Text("尝试更换搜索关键词，或切换到「全部」查看所有节点。")
        } actions: {
            Button("清除筛选") {
                nodeList.search = ""
                nodeList.filterScope = .all
            }
            .buttonStyle(.bordered)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func canUseNode(_ node: ProxyNode) -> Bool {
        guard let profile = store.profile, profile.rawFile == nil else { return false }
        return !missingPasswordIDs.contains(node.id) && configuredNodeID != node.id
    }

    private func canProbeNode(_ node: ProxyNode) -> Bool {
        !missingPasswordIDs.contains(node.id) && router.canProbeNodeTag(node.tag, isConnected: tunnel.isConnected)
    }

    private func selectNode(_ node: ProxyNode) {
        if missingPasswordIDs.contains(node.id) || store.profile?.rawFile != nil {
            openEditor(for: node)
            return
        }
        guard var profile = store.profile else { return }
        profile.selection = .manual
        profile.selectedNode = node.id
        do {
            try store.updateProfile(profile)
            if tunnel.isConnected,
               tunnel.connectedProfile == profile.name,
               router.appliedSnapshot?.usesManualSelector == true,
               router.appliedSnapshot?.compiledNodeTags.contains(node.tag) == true {
                diagnostics.select(node.tag)
            }
            router.showBanner(String(localized: "已切换到「\(node.name)」"))
        } catch {
            store.error = error.localizedDescription
        }
    }

    private func openEditor(for node: ProxyNode) {
        perform {
            let password = try store.password(for: node) ?? ""
            router.present(.editNode(NodeImport(node: node, password: password)))
        }
    }

    private func exportLink(for node: ProxyNode) {
        perform {
            let link = try store.exportNodeLink(node)
            router.present(.nodeLinkExport(NodeLinkExportItem(id: node.id, name: node.name, link: link)))
        }
    }

    private func refreshSingleSubscription(_ subscription: Subscription) async {
        guard nodeList.refreshingSubscriptionID == nil, !nodeList.isRefreshingAllSubscriptions else { return }
        nodeList.refreshingSubscriptionID = subscription.id
        defer { nodeList.refreshingSubscriptionID = nil }
        do {
            try await store.refreshSubscription(subscription)
            router.showBanner(String(localized: "已刷新订阅「\(subscription.name)」"))
        } catch {
            store.error = error.localizedDescription
        }
    }

    private func refreshAllSubscriptions() async {
        let subscriptions = store.state.subscriptions
        guard !subscriptions.isEmpty, !nodeList.isRefreshingAllSubscriptions, nodeList.refreshingSubscriptionID == nil else { return }
        nodeList.isRefreshingAllSubscriptions = true
        defer { nodeList.isRefreshingAllSubscriptions = false }
        var failedError: Error?
        var refreshedCount = 0
        for subscription in subscriptions {
            nodeList.refreshingSubscriptionID = subscription.id
            do {
                try await store.refreshSubscription(subscription)
                refreshedCount += 1
            } catch {
                failedError = error
            }
        }
        nodeList.refreshingSubscriptionID = nil
        if let failedError {
            store.error = failedError.localizedDescription
        } else if refreshedCount > 0 {
            router.showBanner(String(localized: "已刷新 \(refreshedCount) 个订阅"))
        }
    }

    private func parseLatency(_ status: String) -> Int? {
        guard status.hasSuffix(" ms") else { return nil }
        return Int(status.dropLast(3).trimmingCharacters(in: .whitespaces))
    }

    private func latencySortKey(_ node: ProxyNode) -> Int {
        if missingPasswordIDs.contains(node.id) { return Int.max }
        return parseLatency(diagnostics.probeStatus(node.tag)) ?? (Int.max - 1)
    }

    private func perform(_ work: () throws -> Void) {
        do {
            try work()
        } catch {
            store.error = error.localizedDescription
        }
    }
}

private struct NodeListSelectionStyle: NSViewRepresentable {
    final class Anchor: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let table = enclosingScrollView?.documentView as? NSTableView,
                  table.selectionHighlightStyle != .none else { return }
            table.selectionHighlightStyle = .none
        }
    }

    func makeNSView(context: Context) -> Anchor { Anchor() }
    func updateNSView(_ nsView: Anchor, context: Context) {}
}
#endif
