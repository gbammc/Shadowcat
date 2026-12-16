import Observation
import SwiftUI
import UniformTypeIdentifiers

#if os(macOS)
import AppKit
import ServiceManagement
#else
import UIKit
#endif

#if os(macOS)
enum MacDesktopPreferences {
    static let hideDockIconKey = "hideDockIcon"
    static let lastConnectionActiveKey = "mac.lastConnectionActive"
    static let localProxyEnabledKey = "mac.localProxyEnabled"
    static let localProxyPortKey = "mac.localProxyPort"
    static let defaultLocalProxyPort = 7890

    static func lastConnectionActive(in defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: lastConnectionActiveKey)
    }

    static func setLastConnectionActive(_ active: Bool, in defaults: UserDefaults = .standard) {
        defaults.set(active, forKey: lastConnectionActiveKey)
    }

    static func localProxyEnabledByDefault(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: localProxyEnabledKey) as? Bool ?? true
    }

    static func setLocalProxyEnabled(_ enabled: Bool, in defaults: UserDefaults = .standard) {
        defaults.set(enabled, forKey: localProxyEnabledKey)
    }

    static func localProxyPort(in defaults: UserDefaults = .standard) -> Int {
        let saved = defaults.integer(forKey: localProxyPortKey)
        return LocalProxyCommand.portRange.contains(saved) ? saved : defaultLocalProxyPort
    }

    static func setLocalProxyPort(_ port: Int, in defaults: UserDefaults = .standard) {
        guard LocalProxyCommand.portRange.contains(port) else { return }
        defaults.set(port, forKey: localProxyPortKey)
    }
}

@MainActor
@Observable
final class MacLaunchAtLogin {
    private(set) var isEnabled = false
    private(set) var requiresApproval = false
    var errorMessage: String?

    @ObservationIgnored private var activeObserver: NSObjectProtocol?

    init() {
        refresh()
        activeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refresh()
            }
        }
    }

    deinit {
        if let activeObserver {
            NotificationCenter.default.removeObserver(activeObserver)
        }
    }

    func refresh() {
        let status = SMAppService.mainApp.status
        let nextEnabled = status == .enabled
        let nextApproval = status == .requiresApproval
        let changed = isEnabled != nextEnabled || requiresApproval != nextApproval
        if isEnabled != nextEnabled {
            isEnabled = nextEnabled
        }
        if requiresApproval != nextApproval {
            requiresApproval = nextApproval
        }
        if (changed || nextEnabled) && errorMessage != nil {
            errorMessage = nil
        }
    }

    func setEnabled(_ enabled: Bool) {
        errorMessage = nil
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            refresh()
            if enabled && requiresApproval {
                SMAppService.openSystemSettingsLoginItems()
            }
        } catch {
            refresh()
            errorMessage = error.localizedDescription
        }
    }

    func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
#endif

extension Color {
    static let appTint = ShadowcatTheme.proxy
    static let appPanelBackground = ShadowcatTheme.cardSurface
    #if os(macOS)
    static let appSecondaryLabel = Color(nsColor: .secondaryLabelColor)
    static let appSeparator = Color(nsColor: .separatorColor)
    static let appTertiaryFill = Color(nsColor: .quaternaryLabelColor)
    #else
    static let appSecondaryLabel = Color(uiColor: .secondaryLabel)
    static let appSeparator = Color(uiColor: .separator)
    static let appTertiaryFill = Color(uiColor: .tertiarySystemFill)
    #endif
}

extension View {
    func groupedAppList() -> some View {
        #if os(macOS)
        listStyle(.inset)
        #else
        listStyle(.insetGrouped)
        #endif
    }

    func inlineNavigationTitle() -> some View {
        #if os(macOS)
        self
        #else
        navigationBarTitleDisplayMode(.inline)
        #endif
    }

    func literalTextInput() -> some View {
        #if os(macOS)
        autocorrectionDisabled()
        #else
        textInputAutocapitalization(.never).autocorrectionDisabled()
        #endif
    }
}

extension SearchFieldPlacement {
    static var appSearchField: Self {
        #if os(macOS)
        .toolbar
        #else
        .navigationBarDrawer(displayMode: .always)
        #endif
    }
}

extension ToolbarItemPlacement {
    static var appLeading: Self {
        #if os(macOS)
        .navigation
        #else
        .topBarLeading
        #endif
    }
}

@MainActor
enum AppClipboard {
    private static let nodeLinkLifetime: TimeInterval = 5 * 60

    static var string: String? {
        #if os(macOS)
        NSPasteboard.general.string(forType: .string)
        #else
        UIPasteboard.general.string
        #endif
    }

    static func copy(_ text: String) {
        #if os(macOS)
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }

    static func copyNodeLink(_ link: String) -> Bool {
        #if os(macOS)
        let pasteboard = NSPasteboard.general
        let item = NSPasteboardItem()
        item.setString(link, forType: .string)
        item.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
        pasteboard.prepareForNewContents(with: .currentHostOnly)
        guard pasteboard.writeObjects([item]) else { return false }

        let changeCount = pasteboard.changeCount
        nodeLinkChangeCount = changeCount
        Task {
            try? await Task.sleep(for: .seconds(nodeLinkLifetime))
            guard nodeLinkChangeCount == changeCount else { return }
            clearNodeLink()
        }
        #else
        UIPasteboard.general.setItems(
            [[UTType.utf8PlainText.identifier: link]],
            options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(nodeLinkLifetime)]
        )
        #endif
        return true
    }

    #if os(macOS)
    private static var nodeLinkChangeCount: Int?

    static func clearNodeLink() {
        guard let changeCount = nodeLinkChangeCount else { return }
        nodeLinkChangeCount = nil
        let pasteboard = NSPasteboard.general
        if pasteboard.changeCount == changeCount {
            pasteboard.clearContents()
        }
    }
    #endif
}

enum AppTab: String, Hashable, CaseIterable, Identifiable, Sendable {
    case connection
    case nodes
    case routing
    case activity

    var id: Self { self }
}

enum ConnectionRoute: Hashable, Sendable {
    case profiles
    case diagnostics
}

enum RoutingRoute: Hashable, Sendable {
    case profiles
    case ruleSets
}

struct NodeLinkExportItem: Identifiable, Equatable, Sendable {
    let id: UUID
    let name: String
    let link: String
}

struct RuleDraftContext: Identifiable, Equatable {
    var id: UUID { rule.id }
    let profile: ConnectionProfile
    let rule: RoutingRule
    let isNew: Bool
}

enum ProfileEditorMode: Identifiable, Equatable {
    case create
    case rename(ConnectionProfile)

    var id: String {
        switch self {
        case .create: "create-profile"
        case .rename(let profile): "rename-\(profile.id.uuidString)"
        }
    }
}

enum AppSheet: Identifiable {
    case nodeQuickPicker
    case createNode
    case editNode(NodeImport)
    case linkImporter(prefilled: String = "", initialError: String? = nil)
    #if os(iOS)
    case qrScanner
    #endif
    case nodeLinkExport(NodeLinkExportItem)
    case subscriptionEditor
    case profileEditor(ProfileEditorMode)
    case dnsEditor(ConnectionProfile)
    case ruleEditor(RuleDraftContext)
    case remoteRuleSetEditor

    var id: String {
        switch self {
        case .nodeQuickPicker: "node-quick-picker"
        case .createNode: "create-node"
        case .editNode(let item): "edit-node-\(item.id.uuidString)"
        case .linkImporter: "link-importer"
        #if os(iOS)
        case .qrScanner: "qr-scanner"
        #endif
        case .nodeLinkExport(let item): "export-node-\(item.id.uuidString)"
        case .subscriptionEditor: "subscription-editor"
        case .profileEditor(let mode): mode.id
        case .dnsEditor(let profile): "dns-\(profile.id.uuidString)"
        case .ruleEditor(let context): "rule-\(context.id.uuidString)"
        case .remoteRuleSetEditor: "remote-rule-set"
        }
    }
}

enum ProfileFileImportTarget: Sendable {
    case rawSingBoxJSON
    case profileBackup

    var allowedContentTypes: [UTType] { [.json] }
}

enum AccessibilityFocusTarget: Hashable, Sendable {
    case tunnelPrimaryAction
    case activeNodeRow
    case profileRow
    case nodesAddButton
    case dnsRow
    case addRuleButton
    case addRemoteRuleSetButton
}

enum ProfileProjection: Equatable {
    case none
    case managed(ConnectionProfile)
    case rawJSON(ConnectionProfile, String)

    init(_ profile: ConnectionProfile?) {
        guard let profile else {
            self = .none
            return
        }
        if let rawFile = profile.rawFile {
            self = .rawJSON(profile, rawFile)
        } else {
            self = .managed(profile)
        }
    }
}

struct TunnelSnapshot: Equatable, Sendable {
    let normalizedData: Data
    let compiledNodeTags: Set<String>
    let usesManualSelector: Bool

    init(data: Data) {
        guard var root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              var outbounds = root["outbounds"] as? [[String: Any]] else {
            self.normalizedData = data
            self.compiledNodeTags = []
            self.usesManualSelector = false
            return
        }
        var manualSelector = false
        var selectorTags: Set<String> = []
        for index in outbounds.indices {
            guard outbounds[index]["tag"] as? String == "proxy",
                  let outboundType = outbounds[index]["type"] as? String,
                  outboundType == "selector" || outboundType == "urltest" else {
                continue
            }
            if let tags = outbounds[index]["outbounds"] as? [String] {
                selectorTags.formUnion(tags)
            }
            if outboundType == "selector" {
                manualSelector = true
                outbounds[index].removeValue(forKey: "default")
            }
        }
        root["outbounds"] = outbounds
        if let canonical = try? JSONSerialization.data(withJSONObject: root, options: [.sortedKeys]) {
            self.normalizedData = canonical
        } else {
            self.normalizedData = data
        }
        self.compiledNodeTags = selectorTags
        self.usesManualSelector = manualSelector
    }
}

struct StagedReconnect: Equatable, Sendable {
    let data: Data
    let profileName: String
    let restoreOnDemand: Bool
}

struct BannerNotice: Identifiable, Equatable, Sendable {
    let id = UUID()
    let message: String
    let symbol: String
}

@MainActor
@Observable
final class AppRouter {
    var selectedTab: AppTab = .connection
    #if os(macOS)
    var macDestination: MacDestination = .overview
    #endif
    var connectionPath: [ConnectionRoute] = []
    var routingPath: [RoutingRoute] = []
    let nodeList = NodeListState()
    let ruleSetUpdates = RuleSetUpdateState()

    var sheet: AppSheet?
    var queuedSheet: AppSheet?
    var returnFocusTarget: AccessibilityFocusTarget?
    var restoredFocusTarget: AccessibilityFocusTarget?

    var activeProfileImportTarget: ProfileFileImportTarget?
    var isShowingProfileImporter = false

    var backupDocument: ProfileBackupDocument?
    var backupFilename = "Shadowcat-Profile"
    var isExportingBackup = false

    var banner: BannerNotice?
    var appliedSnapshot: TunnelSnapshot?
    var stagedReconnect: StagedReconnect?
    var pendingOnDemandRestore = false
    var hasPendingDatasetRefresh = false
    var needsReconnect = false
    var activeSelectedTag: String?
    #if os(macOS)
    var launchRestoreDeadline: Date?
    #endif

    func present(_ destination: AppSheet, returnFocusTo target: AccessibilityFocusTarget? = nil) {
        if let target {
            returnFocusTarget = target
        }
        if sheet != nil {
            queuedSheet = destination
            sheet = nil
        } else {
            sheet = destination
        }
    }

    func requestProfileFileImport(_ target: ProfileFileImportTarget) {
        activeProfileImportTarget = target
        isShowingProfileImporter = true
    }

    func exportProfileBackup(_ profile: ConnectionProfile, store: ProxyStore) {
        do {
            backupDocument = ProfileBackupDocument(data: try store.exportProfile(profile))
            let sanitized = profile.name.replacingOccurrences(of: "/", with: "-")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            backupFilename = sanitized.isEmpty ? "Shadowcat-Profile" : "Shadowcat-\(sanitized)"
            isExportingBackup = true
        } catch {
            store.error = error.localizedDescription
        }
    }

    func showBanner(_ message: String, symbol: String = "checkmark.circle.fill") {
        banner = BannerNotice(message: message, symbol: symbol)
        AccessibilityNotification.Announcement(message).post()
    }

    func openRoutingForActiveProfile() {
        #if os(macOS)
        macDestination = .routing
        #endif
        selectedTab = .routing
        routingPath.removeAll()
    }

    func openProfiles() {
        #if os(macOS)
        macDestination = .profiles
        #else
        switch selectedTab {
        case .connection:
            if connectionPath.last != .profiles { connectionPath.append(.profiles) }
        case .routing:
            if routingPath.last != .profiles { routingPath.append(.profiles) }
        case .nodes, .activity:
            selectedTab = .connection
            connectionPath = [.profiles]
        }
        #endif
    }

    func seedAppliedSnapshotFromDiskIfNeeded() {
        guard appliedSnapshot == nil,
              let url = try? TunnelConfiguration.configurationURL(),
              let data = try? Data(contentsOf: url) else {
            return
        }
        appliedSnapshot = TunnelSnapshot(data: data)
    }

    func canProbeNodeTag(_ tag: String, isConnected: Bool) -> Bool {
        guard isConnected else { return false }
        guard let snapshot = appliedSnapshot else { return true }
        return snapshot.compiledNodeTags.contains(tag)
    }

    func markDatasetRefreshed(isConnected: Bool, store: ProxyStore, tunnel: TunnelController) {
        guard isConnected else { return }
        hasPendingDatasetRefresh = true
        refreshReconnectState(store: store, tunnel: tunnel)
    }

    func refreshReconnectState(store: ProxyStore, tunnel: TunnelController) {
        needsReconnect = computeNeedsReconnect(store: store, tunnel: tunnel)
    }

    private func computeNeedsReconnect(store: ProxyStore, tunnel: TunnelController) -> Bool {
        guard tunnel.isConnected, let profile = store.profile else { return false }
        if hasPendingDatasetRefresh {
            return true
        }
        if let connectedProfile = tunnel.connectedProfile, connectedProfile != profile.name {
            return true
        }
        guard let appliedSnapshot else { return false }
        guard let candidateData = try? store.prepare(profile) else {
            return store.hasConfiguration
        }
        let candidate = TunnelSnapshot(data: candidateData)
        if profile.rawFile == nil && profile.selection == .manual {
            let selectedNode = store.state.nodes.first(where: { $0.id == profile.selectedNode }) ?? store.state.nodes.first
            guard let selectedNode,
                  appliedSnapshot.usesManualSelector,
                  candidate.usesManualSelector,
                  appliedSnapshot.compiledNodeTags.contains(selectedNode.tag) else {
                return true
            }
            return candidate.normalizedData != appliedSnapshot.normalizedData
        }
        if appliedSnapshot.usesManualSelector != candidate.usesManualSelector {
            return true
        }
        return candidate.normalizedData != appliedSnapshot.normalizedData
    }

    func connectActiveProfile(store: ProxyStore, tunnel: TunnelController) {
        guard !tunnel.isBusy, !tunnel.isActive, let profile = store.profile else { return }
        #if os(macOS)
        launchRestoreDeadline = nil
        #endif
        do {
            let data = try store.prepare(profile)
            appliedSnapshot = TunnelSnapshot(data: data)
            hasPendingDatasetRefresh = false
            needsReconnect = false
            Task {
                await tunnel.connect(data: data, profile: profile.name)
                if !tunnel.isActive && !tunnel.isBusy {
                    appliedSnapshot = nil
                }
                refreshReconnectState(store: store, tunnel: tunnel)
            }
        } catch {
            store.error = error.localizedDescription
        }
    }

    func reconnectActiveProfile(store: ProxyStore, tunnel: TunnelController) {
        guard !tunnel.isBusy, let profile = store.profile else { return }
        #if os(macOS)
        launchRestoreDeadline = nil
        #endif
        do {
            let data = try store.prepare(profile)
            let restoreOnDemand = tunnel.onDemand
            if tunnel.isActive {
                stagedReconnect = StagedReconnect(data: data, profileName: profile.name, restoreOnDemand: restoreOnDemand)
                Task {
                    await tunnel.disconnect()
                    if tunnel.isActive && tunnel.error != nil {
                        stagedReconnect = nil
                    }
                }
            } else {
                appliedSnapshot = TunnelSnapshot(data: data)
                hasPendingDatasetRefresh = false
                pendingOnDemandRestore = restoreOnDemand
                Task {
                    await tunnel.connect(data: data, profile: profile.name)
                    if !tunnel.isActive && !tunnel.isBusy {
                        pendingOnDemandRestore = false
                        appliedSnapshot = nil
                    }
                    refreshReconnectState(store: store, tunnel: tunnel)
                }
            }
        } catch {
            store.error = error.localizedDescription
        }
    }

    func disconnectTunnel(tunnel: TunnelController) {
        guard !tunnel.isBusy else { return }
        #if os(macOS)
        launchRestoreDeadline = nil
        #endif
        stagedReconnect = nil
        pendingOnDemandRestore = false
        Task {
            await tunnel.disconnect()
            #if os(macOS)
            if !tunnel.canDisconnect {
                MacDesktopPreferences.setLastConnectionActive(false)
            }
            #endif
        }
    }

    func importFromClipboard(store: ProxyStore, returnFocusTo target: AccessibilityFocusTarget? = nil) {
        let raw = AppClipboard.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !raw.isEmpty else {
            present(.linkImporter(prefilled: "", initialError: String(localized: "剪贴板中没有可用的 ss:// 节点链接。")),
                    returnFocusTo: target)
            return
        }
        do {
            let items = try NodeImport.parse(raw)
            try store.importNodes(items)
            showBanner(String(localized: "已从剪贴板导入 \(items.count) 个节点"))
        } catch {
            present(.linkImporter(prefilled: raw, initialError: error.localizedDescription), returnFocusTo: target)
        }
    }

    #if os(iOS)
    func handleScannedNodePayload(_ payload: String, store: ProxyStore,
                                  returnFocusTo target: AccessibilityFocusTarget? = nil) {
        do {
            let items = try NodeImport.parse(payload)
            try store.importNodes(items)
            sheet = nil
            showBanner(String(localized: "已扫码导入 \(items.count) 个节点"))
        } catch {
            present(.linkImporter(prefilled: payload, initialError: error.localizedDescription), returnFocusTo: target)
        }
    }
    #endif

    func handleIncomingURL(_ url: URL) {
        let scheme = url.scheme?.lowercased()
        if scheme == "ss" {
            #if os(macOS)
            macDestination = .nodes
            #endif
            selectedTab = .nodes
            present(.linkImporter(prefilled: url.absoluteString))
            return
        }
        guard scheme == "shadowcat" else { return }
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        switch url.host?.lowercased() {
        case "nodes":
            #if os(macOS)
            macDestination = .nodes
            #endif
            selectedTab = .nodes
        case "routing", "rules":
            openRoutingForActiveProfile()
        case "profiles":
            openProfiles()
        case "diagnostics":
            #if os(macOS)
            macDestination = .activity
            #endif
            selectedTab = .activity
        case "import":
            let payload = components?.queryItems?.first(where: {
                ["text", "link", "url"].contains($0.name.lowercased())
            })?.value ?? ""
            #if os(macOS)
            macDestination = .nodes
            #endif
            selectedTab = .nodes
            present(.linkImporter(prefilled: payload))
        default:
            #if os(macOS)
            macDestination = .overview
            #endif
            selectedTab = .connection
        }
    }
}

private struct AccessibilityFocusRestoreModifier: ViewModifier {
    let target: AccessibilityFocusTarget
    @Environment(AppRouter.self) private var router
    @AccessibilityFocusState private var isFocused: Bool

    func body(content: Content) -> some View {
        content
            .accessibilityFocused($isFocused)
            .onChange(of: router.restoredFocusTarget) { _, candidate in
                guard candidate == target else { return }
                isFocused = true
                router.restoredFocusTarget = nil
            }
    }
}

extension View {
    func restoresAccessibilityFocus(_ target: AccessibilityFocusTarget) -> some View {
        modifier(AccessibilityFocusRestoreModifier(target: target))
    }
}

struct ProfileMenuContent: View {
    @Environment(AppRouter.self) private var router
    @EnvironmentObject private var store: ProxyStore
    var returnFocusTarget: AccessibilityFocusTarget?

    var body: some View {
        Section("切换连接配置") {
            ForEach(store.state.profiles) { profile in
                Button {
                    do {
                        try store.selectProfile(profile.id)
                    } catch {
                        store.error = error.localizedDescription
                    }
                } label: {
                    if profile.id == store.profile?.id {
                        Label(profile.name, systemImage: "checkmark")
                    } else {
                        Text(profile.name)
                    }
                }
            }
        }
        Divider()
        Button {
            router.openProfiles()
        } label: {
            Label("管理全部配置…", systemImage: "slider.horizontal.3")
        }
    }
}

struct ProfileMenuButton: View {
    enum Style {
        case compactIcon
        case toolbarPill
    }

    @EnvironmentObject private var store: ProxyStore
    var style: Style = .toolbarPill
    var returnFocusTarget: AccessibilityFocusTarget?

    var body: some View {
        Menu {
            ProfileMenuContent(returnFocusTarget: returnFocusTarget)
        } label: {
            switch style {
            case .compactIcon:
                Image(systemName: "chevron.up.chevron.down")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.appSecondaryLabel)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            case .toolbarPill:
                HStack(spacing: 6) {
                    Image(systemName: store.profile?.rawFile == nil ? "slider.horizontal.3" : "doc.text")
                        .font(.subheadline.weight(.semibold))
                    Text(verbatim: store.profile?.name ?? String(localized: "连接配置"))
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                        .frame(maxWidth: 160, alignment: .leading)
                    Image(systemName: "chevron.down")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 4)
            }
        }
        .accessibilityLabel("切换或管理连接配置")
        .accessibilityValue(Text(verbatim: store.profile?.name ?? ""))
    }
}

struct RowSymbol: View {
    @ScaledMetric(relativeTo: .body) private var paddingAmount: CGFloat = 8
    @Environment(\.colorSchemeContrast) private var contrast
    let name: String
    var tint: Color = .accentColor

    var body: some View {
        Image(systemName: name)
            .font(.body.weight(.semibold))
            .foregroundStyle(tint)
            .padding(paddingAmount)
            .background(tint.opacity(contrast == .increased ? 0.22 : 0.12), in: RoundedRectangle(cornerRadius: 10))
            .accessibilityHidden(true)
    }
}

struct InlineMessage: View {
    @Environment(\.colorSchemeContrast) private var contrast
    let title: LocalizedStringKey
    let detail: Text
    var symbol = "info.circle"
    var tint: Color = .accentColor

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            RowSymbol(name: symbol, tint: tint)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                detail
                    .font(.subheadline)
                    .foregroundStyle(contrast == .increased ? .primary : .secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

struct RowMenu<Actions: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        Menu(content: actions) {
            Image(systemName: "ellipsis")
                .font(.body.weight(.semibold))
                .foregroundStyle(Color.appSecondaryLabel)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(Text(title))
    }
}

struct LabeledContentRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorSchemeContrast) private var contrast
    let label: Text
    let value: String

    init(_ label: LocalizedStringKey, value: String) {
        self.init(Text(label), value: value)
    }

    init(_ label: Text, value: String) {
        self.label = label
        self.value = value
    }

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    label
                    valueText
                }
            } else {
                HStack(alignment: .firstTextBaseline) {
                    label.layoutPriority(1)
                    Spacer(minLength: 12)
                    valueText.multilineTextAlignment(.trailing)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var valueText: some View {
        Text(verbatim: value)
            .foregroundStyle(contrast == .increased ? Color.primary : Color.appSecondaryLabel)
    }
}

struct LatencyBadge: View {
    @ScaledMetric(relativeTo: .caption) private var horizontalPadding: CGFloat = 8
    @ScaledMetric(relativeTo: .caption) private var verticalPadding: CGFloat = 4
    @Environment(\.colorSchemeContrast) private var contrast

    let statusText: String
    let hasProbe: Bool
    let isConnected: Bool
    var action: (() -> Void)?

    private enum VisualState {
        case running
        case measured(Int)
        case timedOut
        case idle
    }

    private var state: VisualState {
        if !hasProbe {
            return .idle
        }
        if statusText.hasSuffix(" ms"),
           let value = Int(statusText.dropLast(3).trimmingCharacters(in: .whitespaces)) {
            return .measured(value)
        }
        if statusText == String(localized: "测试中…") {
            return .running
        }
        return .timedOut
    }

    private var tint: Color {
        switch state {
        case .running: ShadowcatTheme.proxy
        case .measured(let ms):
            ms < 150 ? ShadowcatTheme.direct : (ms <= 400 ? ShadowcatTheme.drift : .secondary)
        case .timedOut: ShadowcatTheme.drift
        case .idle: .secondary
        }
    }

    var body: some View {
        if let action, isConnected {
            Button(action: action) {
                badgeContent
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("测试延迟")
            .accessibilityValue(accessibilityValueText)
        } else {
            badgeContent
                .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder
    private var badgeContent: some View {
        switch state {
        case .running:
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text("测试中…")
                    .font(.caption.weight(.medium))
            }
            .foregroundStyle(contrast == .increased ? Color.primary : Color.secondary)
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
            .background(Color.appTertiaryFill, in: Capsule())
        case .measured(let ms):
            HStack(spacing: 4) {
                Image(systemName: ms < 150 ? "bolt.fill" : (ms <= 400 ? "speedometer" : "tortoise.fill"))
                    .font(.caption2)
                    .accessibilityHidden(true)
                Text(verbatim: "\(ms) ms")
                    .font(.caption.weight(.semibold).monospacedDigit())
            }
            .foregroundStyle(tint)
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
            .background(tint.opacity(contrast == .increased ? 0.22 : 0.14), in: Capsule())
        case .timedOut:
            HStack(spacing: 4) {
                Image(systemName: "exclamationmark.circle")
                    .font(.caption2)
                    .accessibilityHidden(true)
                Text("超时")
                    .font(.caption.weight(.medium))
            }
            .foregroundStyle(ShadowcatTheme.drift)
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
            .background(ShadowcatTheme.tintFill(ShadowcatTheme.drift, contrast: contrast), in: Capsule())
        case .idle:
            if isConnected && action != nil {
                HStack(spacing: 4) {
                    Image(systemName: "speedometer")
                        .font(.caption2)
                        .accessibilityHidden(true)
                    Text("测速")
                        .font(.caption.weight(.medium))
                }
                .foregroundStyle(contrast == .increased ? Color.primary : Color.secondary)
                .padding(.horizontal, horizontalPadding)
                .padding(.vertical, verticalPadding)
                .background(Color.appTertiaryFill, in: Capsule())
            } else {
                Text("未测试")
                    .font(.caption)
                    .foregroundStyle(contrast == .increased ? Color.primary : Color.secondary)
            }
        }
    }

    private var accessibilityValueText: Text {
        switch state {
        case .running: Text("测试中…")
        case .measured(let ms): Text(verbatim: "\(ms) ms")
        case .timedOut: Text("超时")
        case .idle: Text("未测试")
        }
    }
}

struct ToastBanner: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let notice: BannerNotice
    let onDismiss: () -> Void

    var body: some View {
        Button(action: onDismiss) {
            HStack(spacing: 10) {
                Image(systemName: notice.symbol)
                    .foregroundStyle(.green)
                    .accessibilityHidden(true)
                Text(notice.message)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background {
                if reduceTransparency {
                    Capsule()
                        .fill(Color.appPanelBackground)
                        .overlay {
                            Capsule().strokeBorder(Color.appSeparator, lineWidth: 1)
                        }
                } else {
                    Capsule()
                        .fill(.regularMaterial)
                        .shadow(color: .black.opacity(0.12), radius: 8, y: 4)
                }
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }
}

struct ProfileBackupDocument: FileDocument, Sendable {
    static let readableContentTypes: [UTType] = [.json]
    let data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw ProductError.invalidConfiguration }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

extension RoutingMode {
    var title: String {
        self == .smart ? String(localized: "智能分流") : String(localized: "全局代理")
    }

    var details: String {
        switch self {
        case .smart: String(localized: "默认将中国 IP 和私有地址直连，其余流量走代理。")
        case .global: String(localized: "默认将公网流量交给代理，私有地址仍会直连。")
        }
    }
}

extension NodeSelection {
    var title: String {
        self == .manual ? String(localized: "手动选择") : String(localized: "自动测速")
    }
}

extension DNSMode {
    var title: String {
        switch self {
        case .automatic: String(localized: "自动")
        case .fakeIP: "FakeIP"
        case .realIP: String(localized: "真实 IP")
        case .custom: String(localized: "自定义 DoH")
        }
    }

    var details: String {
        switch self {
        case .automatic: String(localized: "智能分流保留全部地址均为中国 IP 的 DNS 应答，其他公网域名使用 FakeIP。")
        case .fakeIP: String(localized: "公网域名使用合成 IP。域名规则仍可匹配，IP 规则按实际到达隧道的目的 IP 匹配。")
        case .realIP: String(localized: "公网 DNS 使用代理出口访问 DoH，App 收到真实地址。")
        case .custom: String(localized: "通过代理出口访问指定的 HTTPS DNS 服务器。")
        }
    }
}

extension IPv6Policy {
    var title: String {
        switch self {
        case .disabled: String(localized: "禁用")
        case .preferIPv4: String(localized: "启用")
        case .preferIPv6: String(localized: "优先 IPv6")
        }
    }

    var details: String {
        switch self {
        case .disabled: String(localized: "仅返回 IPv4 地址，拒绝应用发起的 IPv6 连接。")
        case .preferIPv4: String(localized: "允许 IPv6，Shadowcat 解析域名时优先使用 IPv4。")
        case .preferIPv6: String(localized: "Shadowcat 解析域名时优先使用 IPv6，仍可使用 IPv4。")
        }
    }
}

extension RuleAction {
    var title: String {
        switch self {
        case .direct: String(localized: "直连")
        case .proxy: String(localized: "代理")
        case .reject: String(localized: "拒绝")
        }
    }

    var symbol: String {
        switch self {
        case .direct: "arrow.right"
        case .proxy: "arrow.turn.up.right"
        case .reject: "hand.raised"
        }
    }

    var tint: Color {
        switch self {
        case .direct: ShadowcatTheme.direct
        case .proxy: ShadowcatTheme.proxy
        case .reject: ShadowcatTheme.reject
        }
    }
}

extension RuleCondition.Kind {
    static let networkOptions = ["tcp", "udp"]
    static let protocolOptions = ["tls", "quic", "http", "stun", "bittorrent", "ssh", "rdp", "dtls"]

    var title: String {
        switch self {
        case .domain: String(localized: "完整域名")
        case .domain_suffix: String(localized: "域名后缀")
        case .domain_keyword: String(localized: "域名关键词")
        case .domain_regex: String(localized: "域名正则")
        case .ip_cidr: String(localized: "目标 IP 或 CIDR")
        case .port: String(localized: "目标端口")
        case .network: String(localized: "传输层")
        case .protocol: String(localized: "应用协议")
        case .rule_set: String(localized: "规则集")
        }
    }

    var placeholder: String {
        switch self {
        case .ip_cidr: "203.0.113.0/24"
        case .port: String(localized: "443 或 8000:8080")
        case .network: String(localized: "tcp 或 udp")
        case .protocol: String(localized: "tls、quic、http 等")
        case .domain_keyword: "example"
        case .domain_regex: #"\.example\.com$"#
        default: "example.com"
        }
    }

    var defaultSelectionValue: String {
        switch self {
        case .network: "tcp"
        case .protocol: "tls"
        case .rule_set: ProductConfig.chinaTag
        default: ""
        }
    }
}

extension ConnectionProfile {
    var modeTitle: String {
        rawFile == nil ? routing.title : String(localized: "高级 sing-box JSON")
    }
}

extension RoutingRule {
    func summaryLabel(ruleSets: [ImportedRuleSet]) -> String {
        guard let first = conditions.first else {
            return action.title
        }
        let firstValue: String
        if first.kind == .rule_set {
            if first.value == ProductConfig.chinaTag {
                firstValue = String(localized: "中国 IP")
            } else {
                firstValue = ruleSets.first(where: { $0.tag == first.value })?.name ?? first.value
            }
        } else {
            firstValue = first.value.isEmpty ? "—" : first.value
        }
        let head = "\(first.kind.title) \(firstValue)"
        if conditions.count > 1 {
            return String(localized: "\(head) 等 \(conditions.count) 项")
        }
        return head
    }
}

extension TunnelDiagnostics.Route {
    func resolvedOutboundLabel(nodes: [ProxyNode]) -> String {
        if outbound.hasPrefix("node-"),
           let node = nodes.first(where: { $0.tag == outbound }) {
            return String(localized: "代理节点 · \(node.name)")
        }
        return outboundLabel
    }

    func metadataSummary(nodes: [ProxyNode]) -> String {
        var parts = [resolvedOutboundLabel(nodes: nodes)]
        let net = network.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let proto = protocolName.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if !net.isEmpty {
            parts.append(net)
        }
        if !proto.isEmpty && proto != net {
            parts.append(proto)
        }
        if !rule.isEmpty {
            parts.append(rule)
        }
        return parts.joined(separator: " · ")
    }
}
