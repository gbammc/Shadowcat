import Observation
import SwiftUI

#if os(iOS)
import AVFoundation
import UIKit
import VisionKit
#endif

enum NodeFilterScope: Hashable {
    case all
    case favorites
    case local
    case subscription(UUID)
}

@MainActor
@Observable
final class NodeListState {
    var search = ""
    var filterScope: NodeFilterScope = .all
    var refreshingSubscriptionID: UUID?
    var isRefreshingAllSubscriptions = false
    #if os(macOS)
    var inspectedNodeID: ProxyNode.ID?
    var showsInspector = true
    #endif
}

#if os(iOS)
struct NodesView: View {
    enum SortMode: String, CaseIterable, Identifiable {
        case name
        case latency
        case endpoint

        var id: Self { self }

        var title: LocalizedStringKey {
            switch self {
            case .name: "按名称"
            case .latency: "按延迟"
            case .endpoint: "按地址"
            }
        }
    }

    @Environment(AppRouter.self) private var router
    @EnvironmentObject private var store: ProxyStore
    @EnvironmentObject private var tunnel: TunnelController
    @EnvironmentObject private var diagnostics: TunnelDiagnostics
    @State private var missingPasswordIDs: Set<UUID> = []
    @State private var nodeToDelete: ProxyNode?
    @State private var subscriptionToRemove: Subscription?
    @State private var sortMode: SortMode = .name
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
        let query = query
        let nodes = store.state.nodes.filter { node in
            if !query.isEmpty {
                return node.name.localizedCaseInsensitiveContains(query)
                    || node.host.localizedCaseInsensitiveContains(query)
            }
            switch scope {
            case .all:
                return true
            case .favorites:
                return node.favorite
            case .local:
                return node.subscriptionID == nil
            case .subscription(let id):
                return node.subscriptionID == id
            }
        }
        return nodes.sorted { left, right in
            switch sortMode {
            case .name:
                if left.favorite != right.favorite { return left.favorite }
                return left.name.localizedStandardCompare(right.name) == .orderedAscending
            case .endpoint:
                let comparison = left.endpoint.localizedStandardCompare(right.endpoint)
                if comparison != .orderedSame { return comparison == .orderedAscending }
                return left.name.localizedStandardCompare(right.name) == .orderedAscending
            case .latency:
                let lKey = latencySortKey(left)
                let rKey = latencySortKey(right)
                if lKey != rKey { return lKey < rKey }
                if left.favorite != right.favorite { return left.favorite }
                return left.name.localizedStandardCompare(right.name) == .orderedAscending
            }
        }
    }

    private var testableTags: [String] {
        store.state.nodes
            .filter { !missingPasswordIDs.contains($0.id) && router.canProbeNodeTag($0.tag, isConnected: tunnel.isConnected) }
            .map(\.tag)
    }

    private var showsFilterBar: Bool {
        query.isEmpty && (!store.state.subscriptions.isEmpty || store.state.nodes.contains(where: \.favorite))
    }

    var body: some View {
        @Bindable var nodeList = nodeList

        mobileContent
        .navigationTitle("节点")
        .searchable(
            text: $nodeList.search,
            placement: .appSearchField,
            prompt: "搜索名称或服务器地址"
        )
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                addNodeMenu
            }
        }
        .task(id: store.state.nodes) {
            missingPasswordIDs = store.missingPasswordNodeIDs()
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

    private var mobileContent: some View {
        List {
            if store.state.nodes.isEmpty && store.state.subscriptions.isEmpty {
                emptyOnboardingSection
            } else {
                if let profile = store.profile, profile.rawFile == nil, !store.state.nodes.isEmpty, query.isEmpty {
                    selectionStrategySection(profile)
                }

                if showsFilterBar {
                    Section {
                        NodeFilterBar(
                            selectedScope: Binding(
                                get: { effectiveScope },
                                set: { nodeList.filterScope = $0 }
                            )
                        )
                        .listRowInsets(EdgeInsets(top: 2, leading: 0, bottom: 2, trailing: 0))
                        .listRowBackground(Color.clear)
                    }
                }

                nodesSection

                if query.isEmpty && !store.state.subscriptions.isEmpty {
                    SubscriptionsSection(
                        refreshingSubscriptionID: nodeList.refreshingSubscriptionID,
                        isRefreshingAll: nodeList.isRefreshingAllSubscriptions,
                        onRefreshSingle: { subscription in
                            Task { await refreshSingleSubscription(subscription) }
                        },
                        onRefreshAll: {
                            Task { await refreshAllSubscriptions() }
                        },
                        onRequestRemove: { subscription in
                            subscriptionToRemove = subscription
                        }
                    )
                }
            }
        }
        .groupedAppList()
        .scrollContentBackground(.hidden)
        .background(ShadowcatTheme.canvas)
        .scrollEdgeEffectStyle(.soft, for: .top)
        .refreshable {
            await refreshAllSubscriptions()
        }
    }

    private var addNodeMenu: some View {
        Menu {
            Button {
                router.importFromClipboard(store: store, returnFocusTo: .nodesAddButton)
            } label: {
                Label("从剪贴板粘贴", systemImage: "doc.on.clipboard")
            }

            Button {
                router.present(.qrScanner, returnFocusTo: .nodesAddButton)
            } label: {
                Label("扫描二维码", systemImage: "qrcode.viewfinder")
            }

            Button {
                router.present(.linkImporter(), returnFocusTo: .nodesAddButton)
            } label: {
                Label("导入节点链接", systemImage: "link.badge.plus")
            }

            Divider()

            Button {
                router.present(.subscriptionEditor, returnFocusTo: .nodesAddButton)
            } label: {
                Label("添加订阅", systemImage: "dot.radiowaves.up.forward")
            }

            Button {
                router.present(.createNode, returnFocusTo: .nodesAddButton)
            } label: {
                Label("手动添加节点", systemImage: "square.and.pencil")
            }
        } label: {
            Label("添加节点或订阅", systemImage: "plus")
        }
        .accessibilityIdentifier("nodes.add")
        .restoresAccessibilityFocus(.nodesAddButton)
    }

    @ViewBuilder
    private var emptyOnboardingSection: some View {
        Section {
            SurfaceCard(padding: 20, cornerRadius: 18) {
                VStack(spacing: 14) {
                    ShadowcatPrismMark(tone: .idle, size: 42)
                    VStack(spacing: 4) {
                        Text("尚未添加 Shadowsocks 节点")
                            .font(.headline)
                        Text("粘贴 ss:// 链接、扫描二维码或添加 HTTPS 订阅即可开始使用。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }

                    Button {
                        router.importFromClipboard(store: store, returnFocusTo: .nodesAddButton)
                    } label: {
                        Label("从剪贴板粘贴", systemImage: "doc.on.clipboard")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 22)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(ShadowcatTheme.proxyFill)
                    .controlSize(.large)
                }
                .frame(maxWidth: .infinity)
            }
            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 8, trailing: 0))
            .listRowBackground(Color.clear)
        }

        Section("更多导入方式") {
            Button {
                router.present(.qrScanner, returnFocusTo: .nodesAddButton)
            } label: {
                Label("扫描二维码", systemImage: "qrcode.viewfinder")
            }

            Button {
                router.present(.linkImporter(), returnFocusTo: .nodesAddButton)
            } label: {
                Label("导入节点链接", systemImage: "link.badge.plus")
            }

            Button {
                router.present(.subscriptionEditor, returnFocusTo: .nodesAddButton)
            } label: {
                Label("添加订阅", systemImage: "dot.radiowaves.up.forward")
            }

            Button {
                router.present(.createNode, returnFocusTo: .nodesAddButton)
            } label: {
                Label("手动添加节点", systemImage: "square.and.pencil")
            }
        }
    }

    private func selectionPicker(_ profile: ConnectionProfile) -> some View {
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
    }

    private func selectionStrategySection(_ profile: ConnectionProfile) -> some View {
        Section {
            selectionPicker(profile)
        } header: {
            Text("节点选择")
        } footer: {
            if profile.selection == .latency,
               tunnel.isConnected,
               let tag = diagnostics.selectedTag,
               let elected = store.state.nodes.first(where: { $0.tag == tag }) {
                Text("当前自动优选：\(elected.name)")
            }
        }
    }

    private var nodesSection: some View {
        Section {
            if store.state.nodes.isEmpty {
                InlineMessage(
                    title: "暂无可用节点",
                    detail: Text("刷新下方订阅，或点右上角加号添加新节点。"),
                    symbol: "server.rack"
                )
            } else if filteredNodes.isEmpty {
                InlineMessage(
                    title: "没有匹配的节点",
                    detail: Text("试试其他名称或服务器地址。"),
                    symbol: "magnifyingglass"
                )
            } else {
                ForEach(filteredNodes) { node in
                    NodeRow(
                        node: node,
                        subscriptionName: node.subscriptionID.flatMap { subID in
                            store.state.subscriptions.first(where: { $0.id == subID })?.name
                        },
                        isMissingPassword: missingPasswordIDs.contains(node.id),
                        onSelect: { selectNode(node) },
                        onEdit: { openEditor(for: node) },
                        onExport: { exportLink(for: node) },
                        onToggleFavorite: { perform { try store.favorite(node) } },
                        onRequestDelete: { nodeToDelete = node }
                    )
                }
            }
        } header: {
            HStack(spacing: 10) {
                Text("Shadowsocks 节点")
                Spacer()
                if !store.state.nodes.isEmpty {
                    Menu {
                        ForEach(SortMode.allCases) { mode in
                            Button {
                                sortMode = mode
                            } label: {
                                if sortMode == mode {
                                    Label(mode.title, systemImage: "checkmark")
                                } else {
                                    Text(mode.title)
                                }
                            }
                        }
                    } label: {
                        Label(sortMode.title, systemImage: "arrow.up.arrow.down")
                            .font(.footnote.weight(.medium))
                            .textCase(nil)
                    }
                    .foregroundStyle(.secondary)
                }
                if tunnel.isConnected && !testableTags.isEmpty {
                    if diagnostics.isTestingAny(testableTags) {
                        ProgressView().controlSize(.small)
                    } else {
                        Button("全部测速") {
                            diagnostics.testAll(testableTags)
                        }
                        .font(.footnote.weight(.semibold))
                        .textCase(nil)
                        .foregroundStyle(ShadowcatTheme.proxy)
                    }
                }
            }
        }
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
        let nodeList = nodeList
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
        let nodeList = nodeList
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

    private func latencySortKey(_ node: ProxyNode) -> Int {
        if missingPasswordIDs.contains(node.id) { return Int.max }
        let status = diagnostics.probeStatus(node.tag)
        guard status.hasSuffix(" ms"),
              let ms = Int(status.dropLast(3).trimmingCharacters(in: .whitespaces)) else {
            return Int.max - 1
        }
        return ms
    }

    private func perform(_ work: () throws -> Void) {
        do {
            try work()
        } catch {
            store.error = error.localizedDescription
        }
    }
}

struct NodeFilterBar: View {
    @EnvironmentObject private var store: ProxyStore
    @Environment(\.colorSchemeContrast) private var contrast
    @Binding var selectedScope: NodeFilterScope

    private var favoriteCount: Int {
        store.state.nodes.filter(\.favorite).count
    }

    private var localCount: Int {
        store.state.nodes.filter { $0.subscriptionID == nil }.count
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                filterChip(
                    title: String(localized: "全部"),
                    count: store.state.nodes.count,
                    symbol: nil,
                    scope: .all
                )

                if favoriteCount > 0 {
                    filterChip(
                        title: String(localized: "收藏"),
                        count: favoriteCount,
                        symbol: "star.fill",
                        scope: .favorites
                    )
                }

                if !store.state.subscriptions.isEmpty && localCount > 0 {
                    filterChip(
                        title: String(localized: "本地"),
                        count: localCount,
                        symbol: "laptopcomputer",
                        scope: .local
                    )
                }

                ForEach(store.state.subscriptions) { subscription in
                    let count = store.state.nodes.filter { $0.subscriptionID == subscription.id }.count
                    filterChip(
                        title: subscription.name,
                        count: count,
                        symbol: "dot.radiowaves.up.forward",
                        scope: .subscription(subscription.id)
                    )
                }
            }
            .padding(.horizontal, 4)
        }
    }

    private func filterChip(title: String, count: Int, symbol: String?, scope: NodeFilterScope) -> some View {
        let isSelected = selectedScope == scope
        return Button {
            selectedScope = scope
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
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(
                        isSelected ? Color.white.opacity(0.22) : ShadowcatTheme.hairline.opacity(0.22),
                        in: Capsule()
                    )
            }
            .font(.subheadline.weight(isSelected ? .semibold : .medium))
            .foregroundStyle(isSelected ? Color.white : Color.primary)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                isSelected ? ShadowcatTheme.proxyFill : ShadowcatTheme.cardSurface,
                in: Capsule()
            )
            .overlay {
                if !isSelected {
                    Capsule()
                        .strokeBorder(ShadowcatTheme.hairline, lineWidth: 1)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Capsule())
        }
        .buttonStyle(.borderless)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct NodeRow: View {
    @Environment(AppRouter.self) private var router
    @EnvironmentObject private var store: ProxyStore
    @EnvironmentObject private var tunnel: TunnelController
    @EnvironmentObject private var diagnostics: TunnelDiagnostics
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorSchemeContrast) private var contrast

    let node: ProxyNode
    let subscriptionName: String?
    let isMissingPassword: Bool
    let onSelect: () -> Void
    let onEdit: () -> Void
    let onExport: () -> Void
    let onToggleFavorite: () -> Void
    let onRequestDelete: () -> Void

    private var canProbeThisNode: Bool {
        !isMissingPassword && router.canProbeNodeTag(node.tag, isConnected: tunnel.isConnected)
    }

    private var isManualSelected: Bool {
        guard let profile = store.profile, profile.rawFile == nil, profile.selection == .manual else { return false }
        let selected = store.state.nodes.first(where: { $0.id == profile.selectedNode }) ?? store.state.nodes.first
        return selected?.id == node.id
    }

    private var isAutoElected: Bool {
        guard let profile = store.profile, profile.rawFile == nil, profile.selection == .latency else { return false }
        return diagnostics.selectedTag == node.tag
    }

    private var statusDotColor: Color {
        if isMissingPassword { return ShadowcatTheme.drift }
        if isManualSelected { return ShadowcatTheme.proxy }
        if isAutoElected { return ShadowcatTheme.direct }
        return ShadowcatTheme.hairline
    }

    var body: some View {
        HStack(spacing: 6) {
            Button(action: onSelect) {
                HStack(spacing: 11) {
                    Circle()
                        .fill(statusDotColor)
                        .frame(width: 9, height: 9)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(node.name)
                                .font(.headline)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            if !isMissingPassword && isManualSelected {
                                StatusPill(text: "当前使用", symbol: "checkmark.circle.fill", tint: ShadowcatTheme.proxy)
                            } else if !isMissingPassword && isAutoElected {
                                StatusPill(text: "自动优选", symbol: "bolt.circle.fill", tint: ShadowcatTheme.direct)
                            }
                            if node.favorite {
                                Image(systemName: "star.fill")
                                    .font(.caption)
                                    .foregroundStyle(ShadowcatTheme.drift)
                                    .accessibilityLabel("已收藏")
                            }
                        }

                        Text(verbatim: node.endpoint)
                            .font(.caption.monospaced())
                            .foregroundStyle(contrast == .increased ? .primary : .secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .environment(\.layoutDirection, .leftToRight)

                        if let subscriptionName {
                            Text(verbatim: subscriptionName)
                                .font(.caption2)
                                .foregroundStyle(contrast == .increased ? .primary : .secondary)
                        }

                        if typeSize.isAccessibilitySize && !isMissingPassword {
                            LatencyBadge(
                                statusText: diagnostics.probeStatus(node.tag),
                                hasProbe: diagnostics.hasProbe(node.tag),
                                isConnected: false
                            )
                        }
                    }
                    Spacer(minLength: 4)
                }
                .frame(minHeight: 46)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(isManualSelected ? .isSelected : [])
            .accessibilityHint(
                isMissingPassword
                    ? Text("点按补填节点密码")
                    : (store.profile?.rawFile != nil ? Text("点按编辑节点") : Text("设为当前配置的代理节点"))
            )
            .accessibilityAction(named: Text("编辑"), onEdit)
            .accessibilityAction(named: Text(node.favorite ? LocalizedStringKey("取消收藏") : "收藏"), onToggleFavorite)
            .accessibilityAction(named: Text("删除"), onRequestDelete)

            if isMissingPassword {
                Button(action: onEdit) {
                    StatusPill(text: "缺少密码", symbol: "exclamationmark.triangle.fill", tint: ShadowcatTheme.drift)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("补填「\(node.name)」的密码")
            } else if !typeSize.isAccessibilitySize {
                LatencyBadge(
                    statusText: diagnostics.probeStatus(node.tag),
                    hasProbe: diagnostics.hasProbe(node.tag),
                    isConnected: canProbeThisNode
                ) {
                    diagnostics.test(node.tag)
                }
            }

            RowMenu(title: "节点操作") {
                menuActions
            }
            .accessibilityValue(Text(verbatim: node.name))
        }
        .contextMenu {
            menuActions
        }
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button(action: onToggleFavorite) {
                Label(node.favorite ? LocalizedStringKey("取消收藏") : "收藏",
                      systemImage: node.favorite ? "star.slash" : "star")
            }
            .tint(ShadowcatTheme.drift)

            if canProbeThisNode {
                Button {
                    diagnostics.test(node.tag)
                } label: {
                    Label("测速", systemImage: "speedometer")
                }
                .tint(ShadowcatTheme.proxy)
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive, action: onRequestDelete) {
                Label("删除", systemImage: "trash")
            }

            Button(action: onEdit) {
                Label("编辑", systemImage: "pencil")
            }
            .tint(ShadowcatTheme.proxy)
        }
    }

    @ViewBuilder
    private var menuActions: some View {
        Button(action: onEdit) {
            Label("编辑", systemImage: "pencil")
        }

        if !isMissingPassword {
            Button(action: onExport) {
                Label("导出节点链接", systemImage: "square.and.arrow.up")
            }
        }

        Button(action: onToggleFavorite) {
            Label(node.favorite ? LocalizedStringKey("取消收藏") : "收藏",
                  systemImage: node.favorite ? "star.slash" : "star")
        }

        if canProbeThisNode {
            Button {
                diagnostics.test(node.tag)
            } label: {
                Label("测试延迟", systemImage: "speedometer")
            }
        }

        Divider()

        Button(role: .destructive, action: onRequestDelete) {
            Label("删除", systemImage: "trash")
        }
    }
}

private struct SubscriptionsSection: View {
    @Environment(AppRouter.self) private var router
    @EnvironmentObject private var store: ProxyStore
    @Environment(\.colorSchemeContrast) private var contrast

    let refreshingSubscriptionID: UUID?
    let isRefreshingAll: Bool
    let onRefreshSingle: (Subscription) -> Void
    let onRefreshAll: () -> Void
    let onRequestRemove: (Subscription) -> Void

    var body: some View {
        Section {
            ForEach(store.state.subscriptions) { subscription in
                subscriptionRow(subscription)
            }
        } header: {
            HStack {
                Text("订阅来源")
                Spacer()
                if store.state.subscriptions.count > 1 {
                    if isRefreshingAll {
                        ProgressView().controlSize(.small)
                    } else {
                        Button("刷新全部", action: onRefreshAll)
                            .font(.footnote.weight(.medium))
                            .disabled(refreshingSubscriptionID != nil)
                    }
                }
            }
        }
    }

    private func subscriptionRow(_ subscription: Subscription) -> some View {
        let count = store.state.nodes.filter { $0.subscriptionID == subscription.id }.count
        let isRefreshingThis = refreshingSubscriptionID == subscription.id

        return HStack(spacing: 8) {
            HStack(spacing: 12) {
                RowSymbol(name: "dot.radiowaves.up.forward")
                VStack(alignment: .leading, spacing: 4) {
                    Text(subscription.name)
                        .font(.headline)
                    HStack(spacing: 4) {
                        Text("\(count) 个节点")
                        Text(verbatim: "·")
                        Text(subscription.updatedAt, format: .relative(presentation: .named))
                    }
                    .font(.subheadline)
                    .foregroundStyle(contrast == .increased ? .primary : .secondary)
                }
                Spacer(minLength: 4)
            }
            .frame(minHeight: 44)
            .accessibilityElement(children: .combine)
            .accessibilityAction(named: Text("刷新")) {
                onRefreshSingle(subscription)
            }
            .accessibilityAction(named: Text("移除订阅")) {
                onRequestRemove(subscription)
            }

            if isRefreshingThis {
                ProgressView()
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityLabel("正在刷新订阅…")
            } else {
                Button {
                    onRefreshSingle(subscription)
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(ShadowcatTheme.proxy)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .disabled(refreshingSubscriptionID != nil || isRefreshingAll)
                .accessibilityLabel("刷新「\(subscription.name)」")
            }
        }
        .contextMenu {
            Button {
                onRefreshSingle(subscription)
            } label: {
                Label("刷新", systemImage: "arrow.clockwise")
            }
            .disabled(refreshingSubscriptionID != nil || isRefreshingAll)

            Divider()

            Button(role: .destructive) {
                onRequestRemove(subscription)
            } label: {
                Label("移除订阅", systemImage: "trash")
            }
        }
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button {
                onRefreshSingle(subscription)
            } label: {
                Label("刷新", systemImage: "arrow.clockwise")
            }
            .tint(ShadowcatTheme.proxy)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                onRequestRemove(subscription)
            } label: {
                Label("移除订阅", systemImage: "trash")
            }
        }
    }
}
#endif

struct NodeEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: ProxyStore
    @State var item: NodeImport
    let isNew: Bool
    private let initialItem: NodeImport
    private let initialPort: String
    private let needsPassword: Bool
    @State private var error: String?
    @State private var port: String
    @State private var showsDiscardConfirmation = false

    init(item: NodeImport, isNew: Bool) {
        _item = State(initialValue: item)
        let portString = String(item.node.port)
        _port = State(initialValue: portString)
        self.initialItem = item
        self.initialPort = portString
        self.isNew = isNew
        self.needsPassword = !isNew && item.password.isEmpty
    }

    static var emptyNode: NodeImport {
        NodeImport(node: ProxyNode(name: "", host: "", port: 8388, method: ProxyNode.methods[0]), password: "")
    }

    private var canSave: Bool {
        !item.node.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !item.node.host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !item.password.isEmpty
    }

    private var hasUnsavedChanges: Bool {
        item.node.name != initialItem.node.name
            || item.node.host != initialItem.node.host
            || item.node.method != initialItem.node.method
            || item.password != initialItem.password
            || port != initialPort
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("服务器") {
                    TextField("名称", text: $item.node.name)
                    TextField("服务器", text: $item.node.host)
                        .literalTextInput()
                        #if os(iOS)
                        .keyboardType(.URL)
                        #endif
                    TextField("端口", text: $port)
                        #if os(iOS)
                        .keyboardType(.numberPad)
                        #endif
                }

                Section {
                    Picker("加密方式", selection: $item.node.method) {
                        ForEach(ProxyNode.methods, id: \.self) { method in
                            Text(verbatim: method).tag(method)
                        }
                    }
                    SecureField("密码或预共享密钥", text: $item.password)
                        #if os(iOS)
                        .textContentType(.password)
                        #endif
                } header: {
                    Text("安全性")
                } footer: {
                    if needsPassword {
                        Text("此设备上找不到该节点的密码，请重新填写。")
                    }
                }

                if let error {
                    InlineMessage(title: "操作失败", detail: Text(error), symbol: "exclamationmark.circle", tint: .orange)
                }
            }
            .navigationTitle(isNew ? LocalizedStringKey("添加节点") : "编辑节点")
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
        #if os(macOS)
        .frame(minHeight: 430)
        #endif
        .presentationSizing(.form)
        .interactiveDismissDisabled(hasUnsavedChanges)
    }

    private func save() {
        do {
            guard let number = UInt16(port.trimmingCharacters(in: .whitespacesAndNewlines)), number > 0 else {
                throw ProductError.invalidNode
            }
            item.node.port = number
            try store.saveNode(item)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct LinkImportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppRouter.self) private var router
    @EnvironmentObject private var store: ProxyStore
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var input: String
    @State private var preview: [NodeImport] = []
    @State private var error: String?
    #if os(iOS)
    @State private var isShowingScanner = false
    #endif
    @FocusState private var editingInput: Bool

    init(initialInput: String = "", initialError: String? = nil) {
        _input = State(initialValue: initialInput)
        _error = State(initialValue: initialError)
        if !initialInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, initialError == nil {
            if let parsed = try? NodeImport.parse(initialInput) {
                _preview = State(initialValue: parsed)
            }
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextEditor(text: Binding(
                        get: { input },
                        set: { value in
                            input = value
                            refreshLivePreview(for: value, surfaceError: false)
                        }
                    ))
                    .frame(minHeight: 96)
                    .literalTextInput()
                    .writingToolsBehavior(.disabled)
                    .focused($editingInput)
                    .accessibilityLabel("Shadowsocks 链接")
                    .accessibilityIdentifier("nodes.link-input")

                    Button {
                        if let text = AppClipboard.string, !text.isEmpty {
                            input = text
                            editingInput = false
                            refreshLivePreview(for: text, surfaceError: true)
                        } else {
                            error = String(localized: "剪贴板中没有可用的 ss:// 节点链接。")
                        }
                    } label: {
                        Label("从剪贴板粘贴", systemImage: "doc.on.clipboard")
                    }

                    #if os(iOS)
                    Button {
                        editingInput = false
                        isShowingScanner = true
                    } label: {
                        Label("扫描二维码", systemImage: "qrcode.viewfinder")
                    }
                    #endif
                } header: {
                    Text("Shadowsocks 链接")
                } footer: {
                    Text("粘贴一个或多个 ss:// 链接或 Base64 节点列表，自动预览后即可导入。")
                }

                if let error {
                    InlineMessage(title: "操作失败", detail: Text(error), symbol: "exclamationmark.circle", tint: .orange)
                }

                if !preview.isEmpty {
                    Section("预览（\(preview.count) 个节点）") {
                        ForEach(preview) { item in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.node.name)
                                    .font(.headline)
                                Text(verbatim: item.node.endpoint)
                                    .font(.subheadline)
                                    .foregroundStyle(contrast == .increased ? .primary : .secondary)
                                    .environment(\.layoutDirection, .leftToRight)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
            }
            .navigationTitle("导入节点")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("导入") {
                        importParsedNodes()
                    }
                    .disabled(preview.isEmpty && input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            #if os(iOS)
            .sheet(isPresented: $isShowingScanner) {
                QRScannerSheet { scanned in
                    let combined = input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? scanned
                        : "\(input)\n\(scanned)"
                    input = combined
                    refreshLivePreview(for: combined, surfaceError: true)
                    isShowingScanner = false
                }
            }
            #endif
        }
        #if os(macOS)
        .frame(minHeight: 430)
        #endif
        .presentationSizing(.form)
    }

    private func refreshLivePreview(for text: String, surfaceError: Bool) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            preview = []
            if !surfaceError { error = nil }
            return
        }
        do {
            preview = try NodeImport.parse(trimmed)
            error = nil
        } catch {
            preview = []
            if surfaceError {
                self.error = error.localizedDescription
            }
        }
    }

    private func importParsedNodes() {
        editingInput = false
        do {
            let items = preview.isEmpty ? try NodeImport.parse(input) : preview
            try store.importNodes(items)
            router.showBanner(String(localized: "已导入 \(items.count) 个节点"))
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct NodeLinkExportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false
    let export: NodeLinkExportItem

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ShareLink(item: export.link) {
                        Label("分享链接", systemImage: "square.and.arrow.up")
                    }
                    Button(action: copyLink) {
                        Label(
                            copied ? LocalizedStringKey("链接已复制（5 分钟内有效）") : "复制链接",
                            systemImage: copied ? "checkmark" : "doc.on.doc"
                        )
                    }
                } header: {
                    Text(verbatim: export.name)
                } footer: {
                    Text("节点链接包含密码。复制内容仅保存在本机剪贴板 5 分钟，请只分享给你信任的人。")
                }
            }
            .navigationTitle("导出节点链接")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationSizing(.form)
    }

    private func copyLink() {
        guard AppClipboard.copyNodeLink(export.link) else { return }
        copied = true
        AccessibilityNotification.Announcement(String(localized: "节点链接已复制")).post()
    }
}

struct SubscriptionEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppRouter.self) private var router
    @EnvironmentObject private var store: ProxyStore
    @State private var name = ""
    @State private var source = ""
    @State private var preview: [NodeImport] = []
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("新建订阅") {
                    TextField("名称（可选）", text: $name)
                    TextField("HTTPS 订阅地址", text: $source)
                        #if os(iOS)
                        .keyboardType(.URL)
                        #endif
                        .literalTextInput()
                        .disabled(busy)
                        .onChange(of: source) { _, _ in
                            preview = []
                            error = nil
                        }

                    Button(action: loadPreview) {
                        Label("下载并预览", systemImage: "arrow.down.circle")
                    }
                    .disabled(busy || source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    if busy {
                        ProgressView("正在下载订阅…")
                    }
                }

                if let error {
                    InlineMessage(title: "操作失败", detail: Text(error), symbol: "exclamationmark.circle", tint: .orange)
                }

                if !preview.isEmpty {
                    Section("预览（\(preview.count) 个节点）") {
                        ForEach(preview) { item in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.node.name)
                                    .font(.headline)
                                Text(verbatim: item.node.endpoint)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .environment(\.layoutDirection, .leftToRight)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
            }
            .navigationTitle("添加订阅")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .disabled(busy)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("导入", action: save)
                        .disabled(preview.isEmpty || busy)
                }
            }
        }
        #if os(macOS)
        .frame(minHeight: 430)
        #endif
        .presentationSizing(.form)
        .interactiveDismissDisabled(busy)
    }

    private func loadPreview() {
        guard !busy else { return }
        busy = true
        preview = []
        error = nil
        let address = source
        Task {
            defer { busy = false }
            do {
                preview = try await store.subscriptionPreview(address)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func save() {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let subscription = Subscription(
            name: trimmedName.isEmpty ? String(localized: "Shadowsocks 订阅") : trimmedName,
            updatedAt: Date()
        )
        do {
            try store.importNodes(preview, subscription: subscription, source: source)
            router.showBanner(String(localized: "已添加订阅「\(subscription.name)」"))
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

#if os(iOS)
struct QRScannerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var availability = Availability.checking
    let found: (String) -> Void

    private enum Availability {
        case checking
        case ready
        case denied
        case unavailable
    }

    var body: some View {
        NavigationStack {
            Group {
                if availability == .ready {
                    ScannerController(found: found)
                        .ignoresSafeArea(edges: .bottom)
                        .safeAreaInset(edge: .bottom) {
                            scannerPrompt
                        }
                } else if availability == .checking {
                    ProgressView()
                } else {
                    VStack(spacing: 16) {
                        Image(systemName: "qrcode.viewfinder")
                            .font(.largeTitle)
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                        Text("无法扫描二维码")
                            .font(.title2.bold())
                            .accessibilityAddTraits(.isHeader)
                        Text(
                            availability == .denied
                                ? LocalizedStringKey("请在系统设置允许相机访问，或返回粘贴节点链接。")
                                : "此设备暂时无法扫码。你仍可以粘贴节点链接。"
                        )
                        .foregroundStyle(.secondary)
                        if availability == .denied, let settings = URL(string: UIApplication.openSettingsURLString) {
                            Button("打开系统设置") { openURL(settings) }
                                .buttonStyle(.borderedProminent)
                        }
                    }
                    .multilineTextAlignment(.center)
                    .padding(24)
                }
            }
            .navigationTitle("扫描二维码")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .task { await checkCamera(request: true) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await checkCamera(request: false) }
            }
        }
    }

    @ViewBuilder
    private var scannerPrompt: some View {
        let label = Text("将 Shadowsocks 二维码对准相机。")
            .font(.subheadline.weight(.medium))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)

        if reduceTransparency {
            label
                .background(Color.appPanelBackground, in: Capsule())
                .overlay {
                    Capsule().strokeBorder(Color.appSeparator, lineWidth: 1)
                }
                .padding()
        } else {
            label
                .glassEffect(.regular, in: .capsule)
                .padding()
        }
    }

    private func checkCamera(request: Bool) async {
        guard DataScannerViewController.isSupported else {
            availability = .unavailable
            return
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .notDetermined:
            guard request else { return }
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            availability = granted ? (DataScannerViewController.isAvailable ? .ready : .unavailable) : .denied
        case .authorized:
            availability = DataScannerViewController.isAvailable ? .ready : .unavailable
        case .denied:
            availability = .denied
        case .restricted:
            availability = .unavailable
        @unknown default:
            availability = .unavailable
        }
    }
}

struct ScannerController: UIViewControllerRepresentable {
    let found: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(found: found)
    }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let controller = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.qr])],
            qualityLevel: .balanced,
            recognizesMultipleItems: false
        )
        controller.delegate = context.coordinator
        try? controller.startScanning()
        return controller
    }

    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {}

    static func dismantleUIViewController(_ controller: DataScannerViewController, coordinator: Coordinator) {
        controller.stopScanning()
    }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let found: (String) -> Void

        init(found: @escaping (String) -> Void) {
            self.found = found
        }

        func dataScanner(
            _ dataScanner: DataScannerViewController,
            didAdd addedItems: [RecognizedItem],
            allItems: [RecognizedItem]
        ) {
            for item in addedItems {
                if case .barcode(let barcode) = item,
                   let value = barcode.payloadStringValue,
                   value.hasPrefix("ss://") {
                    dataScanner.stopScanning()
                    found(value)
                    break
                }
            }
        }
    }
}
#endif
