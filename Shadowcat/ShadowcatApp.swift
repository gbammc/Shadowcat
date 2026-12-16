import Combine
import NetworkExtension
import SwiftUI
import UniformTypeIdentifiers

#if os(macOS)
import AppKit
import ShadowcatUpdater
#endif

@main
struct ShadowcatApp: App {
    #if os(macOS)
    @NSApplicationDelegateAdaptor private var delegate: ShadowcatApplicationDelegate
    #else
    @State private var session = ShadowcatSession()
    #endif

    var body: some Scene {
        #if os(macOS)
        Window("Shadowcat", id: DesktopWindow.id) {
            ShadowcatRootView(session: delegate.session)
                .frame(minWidth: DesktopWindow.minimum.width, minHeight: DesktopWindow.minimum.height)
        }
        .defaultSize(DesktopWindow.initial)
        .windowResizability(.contentMinSize)
        .windowToolbarStyle(.unified)
        .commands { DesktopCommands(session: delegate.session, delegate: delegate) }

        MenuBarExtra {
            ShadowcatStatusMenu(
                store: delegate.session.store,
                tunnel: delegate.session.tunnel,
                diagnostics: delegate.session.diagnostics,
                router: delegate.session.router,
                launchAtLogin: delegate.session.launchAtLogin,
                delegate: delegate
            )
        } label: {
            ShadowcatStatusIcon(tunnel: delegate.session.tunnel)
        }
        #else
        WindowGroup {
            ShadowcatRootView(session: session)
                .task { await session.start() }
        }
        #endif
    }
}

#if os(macOS)
private enum DesktopWindow {
    static let id = "main"
    static let minimum = CGSize(width: 720, height: 540)
    static let initial = CGSize(width: 1100, height: 730)
}

private enum DesktopCommand {
    case show(MacDestination)
    case createNode
    case importNodes
    case pasteNodeLink
    case toggleTunnel
    case reconnectTunnel

    var key: KeyEquivalent {
        switch self {
        case .show(let destination): destination.shortcut
        case .createNode: "n"
        case .importNodes: "i"
        case .pasteNodeLink: "i"
        case .toggleTunnel: "c"
        case .reconnectTunnel: "r"
        }
    }

    var modifiers: EventModifiers {
        switch self {
        case .importNodes, .toggleTunnel, .reconnectTunnel: [.command, .shift]
        case .pasteNodeLink: [.command, .option]
        case .show, .createNode: .command
        }
    }

    init?(event: NSEvent) {
        guard let character = event.charactersIgnoringModifiers?.lowercased() else { return nil }
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if flags == [.command, .shift] {
            switch character {
            case String(Self.importNodes.key.character): self = .importNodes
            case String(Self.toggleTunnel.key.character): self = .toggleTunnel
            case String(Self.reconnectTunnel.key.character): self = .reconnectTunnel
            default: return nil
            }
        } else if flags == [.command, .option], character == String(Self.pasteNodeLink.key.character) {
            self = .pasteNodeLink
        } else if flags == .command, character == String(Self.createNode.key.character) {
            self = .createNode
        } else if flags == .command, let destination = MacDestination.allCases.first(where: {
            character == String($0.shortcut.character)
        }) {
            self = .show(destination)
        } else {
            return nil
        }
    }

    @MainActor
    func perform(using session: ShadowcatSession) {
        let router = session.router
        switch self {
        case .show(let destination):
            router.macDestination = destination
        case .createNode:
            router.macDestination = .nodes
            router.present(.createNode)
        case .importNodes:
            router.macDestination = .nodes
            router.present(.linkImporter())
        case .pasteNodeLink:
            router.macDestination = .nodes
            router.importFromClipboard(store: session.store)
        case .toggleTunnel:
            guard !session.tunnel.isBusy else { return }
            if session.tunnel.isActive {
                if session.tunnel.canDisconnect {
                    router.disconnectTunnel(tunnel: session.tunnel)
                }
            } else if session.store.hasConfiguration {
                router.connectActiveProfile(store: session.store, tunnel: session.tunnel)
            }
        case .reconnectTunnel:
            guard !session.tunnel.isBusy else { return }
            if router.needsReconnect && session.tunnel.canDisconnect {
                router.reconnectActiveProfile(store: session.store, tunnel: session.tunnel)
            }
        }
    }
}

private struct DesktopCommands: Commands {
    @Environment(\.openWindow) private var openWindow
    let session: ShadowcatSession
    let delegate: ShadowcatApplicationDelegate

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            UpdateCommands(updater: delegate.updater)
        }

        CommandGroup(after: .newItem) {
            command("手动添加节点…", action: .createNode)
            command("导入节点链接…", action: .importNodes)
            command("从剪贴板粘贴节点", action: .pasteNodeLink)
        }

        CommandGroup(after: .sidebar) {
            ForEach(MacDestination.allCases) { destination in
                command(destination.title, action: .show(destination))
            }
        }

        CommandMenu("隧道") {
            TunnelMenuCommands(session: session)
        }
    }

    private func command(_ title: LocalizedStringKey, action: DesktopCommand) -> some View {
        Button(title) {
            action.perform(using: session)
            openWindow(id: DesktopWindow.id)
        }
        .keyboardShortcut(action.key, modifiers: action.modifiers)
    }
}

private struct TunnelMenuCommands: View {
    @ObservedObject private var store: ProxyStore
    @ObservedObject private var tunnel: TunnelController
    private let router: AppRouter

    init(session: ShadowcatSession) {
        self.store = session.store
        self.tunnel = session.tunnel
        self.router = session.router
    }

    var body: some View {
        if tunnel.isActive {
            Button(tunnel.isConnected ? "断开 VPN" : "取消连接") {
                router.disconnectTunnel(tunnel: tunnel)
            }
            .keyboardShortcut("c", modifiers: [.command, .shift])
            .disabled(tunnel.isBusy || !tunnel.canDisconnect)
        } else {
            Button("连接 VPN") {
                router.connectActiveProfile(store: store, tunnel: tunnel)
            }
            .keyboardShortcut("c", modifiers: [.command, .shift])
            .disabled(tunnel.isBusy || !store.hasConfiguration)
        }

        Button("重新连接以应用更改") {
            router.reconnectActiveProfile(store: store, tunnel: tunnel)
        }
        .keyboardShortcut("r", modifiers: [.command, .shift])
        .disabled(tunnel.isBusy || !tunnel.canDisconnect || !router.needsReconnect)

        if let profile = store.profile, profile.rawFile == nil {
            Divider()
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
        }
    }
}

@MainActor
private final class ShadowcatApplicationDelegate: NSObject, NSApplicationDelegate, ObservableObject {
    let session = ShadowcatSession()
    let updater = ReleaseUpdater()
    @Published private(set) var hidesDockIcon = false
    private var workspaceKeyMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        setDockIconHidden(UserDefaults.standard.bool(forKey: MacDesktopPreferences.hideDockIconKey))
        updater.start()
        workspaceKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, hidesDockIcon,
                  event.window?.isMainWindow == true, event.window?.attachedSheet == nil,
                  let command = DesktopCommand(event: event) else { return event }
            if !event.isARepeat {
                command.perform(using: session)
            }
            return nil
        }
        Task { await session.start() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationWillTerminate(_ notification: Notification) {
        session.persistConnectionStateForTermination()
        if let workspaceKeyMonitor {
            NSEvent.removeMonitor(workspaceKeyMonitor)
        }
        AppClipboard.clearNodeLink()
    }

    func setDockIconHidden(_ hidden: Bool) {
        guard NSApp.setActivationPolicy(hidden ? .accessory : .regular) else { return }
        hidesDockIcon = hidden
        UserDefaults.standard.set(hidden, forKey: MacDesktopPreferences.hideDockIconKey)
    }
}

@MainActor
private final class ReleaseUpdater: ObservableObject {
    private var controller: SPUStandardUpdaterController?
    @Published private(set) var canCheckForUpdates = false

    // Only the Developer ID packaging step adds the signed feed and its verification key.
    let isConfigured = {
        let bundle = Bundle.main
        return (bundle.object(forInfoDictionaryKey: "SUFeedURL") as? String)?.hasPrefix("https://") == true
            && (bundle.object(forInfoDictionaryKey: "SUPublicEDKey") as? String)
                .flatMap { Data(base64Encoded: $0) }?.count == 32
            && bundle.object(forInfoDictionaryKey: "SURequireSignedFeed") as? Bool == true
    }()

    func start() {
        guard isConfigured, controller == nil else { return }
        let controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil)
        self.controller = controller
        controller.updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheckForUpdates)
        controller.startUpdater()
    }

    func checkForUpdates() {
        guard canCheckForUpdates else { return }
        NSApp.activate()
        controller?.checkForUpdates(nil)
    }
}

private struct UpdateCommands: View {
    @ObservedObject var updater: ReleaseUpdater

    var body: some View {
        if updater.isConfigured {
            Button("检查更新…", action: updater.checkForUpdates)
                .disabled(!updater.canCheckForUpdates)
        }
    }
}

private struct ShadowcatStatusIcon: View {
    @ObservedObject var tunnel: TunnelController

    var body: some View {
        Label("Shadowcat", image: tunnel.isConnected ? .shadowcatStatusConnected : .shadowcatStatus)
            .accessibilityValue(Text(tunnel.statusDescription))
    }
}

private struct ShadowcatStatusMenu: View {
    @Environment(\.openWindow) private var openWindow
    @ObservedObject var store: ProxyStore
    @ObservedObject var tunnel: TunnelController
    let diagnostics: TunnelDiagnostics
    let router: AppRouter
    let launchAtLogin: MacLaunchAtLogin
    @ObservedObject var delegate: ShadowcatApplicationDelegate

    private var activeNodeName: String? {
        TunnelConduitState.activeNodeDisplayName(store: store, selectedTag: router.activeSelectedTag)
    }

    private var activeLocalProxyPort: Int? {
        guard case .running(let port) = tunnel.localProxy else { return nil }
        return port
    }

    var body: some View {
        if tunnel.isConnected, let nodeName = activeNodeName {
            Text("\(tunnel.statusDescription) · \(nodeName)")
        } else {
            Text(tunnel.statusDescription)
        }

        if tunnel.error != nil || store.error != nil {
            Button("查看错误") {
                router.macDestination = .overview
                openMainWindow()
            }
        }

        if router.needsReconnect && tunnel.canDisconnect {
            Button("重新连接以应用更改") {
                router.reconnectActiveProfile(store: store, tunnel: tunnel)
            }
            .disabled(tunnel.isBusy)
        }

        if tunnel.isActive {
            Button(tunnel.isConnected ? "断开 VPN" : "取消连接") { router.disconnectTunnel(tunnel: tunnel) }
                .disabled(tunnel.isBusy || !tunnel.canDisconnect)
        } else if store.hasConfiguration {
            Button("连接 VPN") { router.connectActiveProfile(store: store, tunnel: tunnel) }
                .disabled(tunnel.isBusy)
        } else {
            Button("添加节点…") {
                router.macDestination = .nodes
                openMainWindow()
            }
        }

        if let profile = store.profile, profile.rawFile == nil {
            Divider()

            Menu("分流模式：\(profile.routing.title)") {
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
            }

            if !store.state.nodes.isEmpty {
                Menu("代理节点：\(activeNodeName ?? String(localized: "自动测速"))") {
                    Button {
                        var updated = profile
                        updated.selection = .latency
                        do {
                            try store.updateProfile(updated)
                        } catch {
                            store.error = error.localizedDescription
                        }
                    } label: {
                        if profile.selection == .latency {
                            Label("自动测速", systemImage: "checkmark")
                        } else {
                            Text("自动测速")
                        }
                    }

                    Divider()

                    let sortedNodes = store.state.nodes.sorted { left, right in
                        if left.favorite != right.favorite { return left.favorite }
                        return left.name.localizedStandardCompare(right.name) == .orderedAscending
                    }
                    let selectedID = (store.state.nodes.first { $0.id == profile.selectedNode } ?? store.state.nodes.first)?.id
                    let missingPasswordIDs = store.missingPasswordIDs
                    ForEach(sortedNodes) { node in
                        let isMissingPassword = missingPasswordIDs.contains(node.id)
                        let isSelected = !isMissingPassword && profile.selection == .manual && node.id == selectedID
                        Button {
                            selectNodeFromMenu(node, profile: profile)
                        } label: {
                            let baseLabel = node.favorite ? "★ \(node.name)" : node.name
                            if isMissingPassword {
                                Label("\(baseLabel) · \(String(localized: "缺密码"))", systemImage: "exclamationmark.triangle")
                            } else if isSelected {
                                Label(baseLabel, systemImage: "checkmark")
                            } else {
                                Text(verbatim: baseLabel)
                            }
                        }
                    }
                }
            }
        }

        if tunnel.isConnected && tunnel.localProxy != .unavailable {
            Divider()
            if let port = activeLocalProxyPort {
                Button("复制本地代理地址 (127.0.0.1:\(String(port)))") {
                    AppClipboard.copy("http://127.0.0.1:\(port)")
                }
                Button("关闭本地代理") {
                    tunnel.stopLocalProxy()
                }
                .disabled(tunnel.isUpdatingLocalProxy)
            } else {
                let preferredPort = MacDesktopPreferences.localProxyPort()
                Button("开启本地代理 (:\(String(preferredPort)))") {
                    tunnel.startLocalProxy(port: preferredPort)
                }
                .disabled(tunnel.isUpdatingLocalProxy)
            }
        }

        Divider()

        Button("打开 Shadowcat", action: openMainWindow)
        Button("实时活动") {
            router.macDestination = .activity
            openMainWindow()
        }
        UpdateCommands(updater: delegate.updater)

        Toggle("开机自动启动", isOn: Binding(
            get: { launchAtLogin.isEnabled },
            set: launchAtLogin.setEnabled
        ))
        if launchAtLogin.requiresApproval {
            Button("在系统设置中允许开机启动…", action: launchAtLogin.openLoginItemsSettings)
        }
        Toggle("隐藏 Dock 图标", isOn: Binding(
            get: { delegate.hidesDockIcon },
            set: delegate.setDockIconHidden
        ))

        Divider()

        Button("退出 Shadowcat") { NSApp.terminate(nil) }
    }

    private func selectNodeFromMenu(_ node: ProxyNode, profile: ConnectionProfile) {
        do {
            guard try store.password(for: node) != nil else {
                router.macDestination = .nodes
                router.present(.editNode(NodeImport(node: node, password: "")))
                openMainWindow()
                return
            }
            var updated = profile
            updated.selection = .manual
            updated.selectedNode = node.id
            try store.updateProfile(updated)
            if tunnel.isConnected,
               tunnel.connectedProfile == updated.name,
               router.appliedSnapshot?.usesManualSelector == true,
               router.appliedSnapshot?.compiledNodeTags.contains(node.tag) == true {
                diagnostics.select(node.tag)
            }
        } catch {
            store.error = error.localizedDescription
        }
    }

    private func openMainWindow() {
        openWindow(id: DesktopWindow.id)
        NSApp.activate()
    }
}
#endif

private struct ShadowcatRootView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var store: ProxyStore
    @ObservedObject private var tunnel: TunnelController
    @ObservedObject private var diagnostics: TunnelDiagnostics
    @Bindable private var router: AppRouter
    #if os(macOS)
    private let launchAtLogin: MacLaunchAtLogin
    #endif

    init(session: ShadowcatSession) {
        store = session.store
        tunnel = session.tunnel
        diagnostics = session.diagnostics
        router = session.router
        #if os(macOS)
        launchAtLogin = session.launchAtLogin
        #endif
    }

    var body: some View {
        workspace
        .onOpenURL { url in
            router.handleIncomingURL(url)
        }
        .sheet(item: $router.sheet, onDismiss: handleSheetDismissed) { destination in
            sheetView(for: destination)
                .environment(router)
                .environmentObject(store)
                .environmentObject(tunnel)
                .environmentObject(diagnostics)
                #if os(macOS)
                .formStyle(.grouped)
                .textContentType(NSTextContentType(rawValue: "none"))
                .frame(minWidth: 440, idealWidth: 520)
                #endif
        }
        .fileImporter(
            isPresented: $router.isShowingProfileImporter,
            allowedContentTypes: router.activeProfileImportTarget?.allowedContentTypes ?? [.json]
        ) { result in
            do {
                let url = try result.get()
                switch router.activeProfileImportTarget {
                case .rawSingBoxJSON:
                    try store.importRaw(url)
                    router.showBanner(String(localized: "已导入 sing-box 配置"))
                case .profileBackup:
                    try store.importProfile(url)
                    router.showBanner(String(localized: "已恢复分流备份"))
                case .none:
                    break
                }
            } catch {
                store.error = error.localizedDescription
            }
        }
        .fileExporter(
            isPresented: $router.isExportingBackup,
            document: router.backupDocument,
            contentType: .json,
            defaultFilename: router.backupFilename
        ) { result in
            switch result {
            case .success:
                router.showBanner(String(localized: "已导出配置备份"))
            case .failure(let error):
                store.error = error.localizedDescription
            }
        }
        .overlay(alignment: .top) {
            if let notice = router.banner {
                ToastBanner(notice: notice) {
                    withAnimation(reduceMotion ? nil : .snappy) {
                        router.banner = nil
                    }
                }
                .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
            }
        }
        .task(id: router.banner?.id) {
            guard let id = router.banner?.id else { return }
            try? await Task.sleep(for: .milliseconds(2800))
            guard !Task.isCancelled, router.banner?.id == id else { return }
            withAnimation(reduceMotion ? nil : .snappy) {
                router.banner = nil
            }
        }
        .alert(
            "操作失败",
            isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })
        ) {
            Button("好") { store.error = nil }
        } message: {
            Text(store.error ?? "")
        }
        .environment(router)
        #if os(macOS)
        .environment(launchAtLogin)
        #endif
        .environmentObject(store)
        .environmentObject(tunnel)
        .environmentObject(diagnostics)
        .tint(Color.appTint)
    }

    private var workspace: some View {
        #if os(macOS)
        MacWorkspaceView()
        #else
        TabView(selection: $router.selectedTab) {
            Tab("连接", systemImage: "point.3.connected.trianglepath.dotted", value: AppTab.connection) {
                page(.connection)
            }
            Tab("节点", systemImage: "server.rack", value: AppTab.nodes) {
                page(.nodes)
            }
            Tab("分流", systemImage: "arrow.triangle.branch", value: AppTab.routing) {
                page(.routing)
            }
            Tab("活动", systemImage: "waveform.path.ecg", value: AppTab.activity) {
                page(.activity)
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .tabBarMinimizeBehavior(.never)
        #endif
    }

    #if !os(macOS)
    @ViewBuilder
    private func page(_ tab: AppTab) -> some View {
        switch tab {
        case .connection:
            NavigationStack(path: $router.connectionPath) {
                ConnectionView()
                    .navigationDestination(for: ConnectionRoute.self) { route in
                        switch route {
                        case .profiles:
                            ProfilesView()
                        case .diagnostics:
                            DiagnosticsView()
                        }
                    }
            }
        case .nodes:
            NavigationStack { NodesView() }
        case .routing:
            NavigationStack(path: $router.routingPath) {
                RoutingView()
                    .navigationDestination(for: RoutingRoute.self) { route in
                        switch route {
                        case .profiles:
                            ProfilesView()
                        case .ruleSets:
                            RuleSetsView()
                        }
                    }
            }
        case .activity:
            NavigationStack { DiagnosticsView() }
        }
    }
    #endif

    @ViewBuilder
    private func sheetView(for destination: AppSheet) -> some View {
        switch destination {
        case .nodeQuickPicker:
            NodeQuickPickerSheet()
        case .createNode:
            NodeEditorSheet(item: NodeEditorSheet.emptyNode, isNew: true)
        case .editNode(let item):
            NodeEditorSheet(item: item, isNew: false)
        case .linkImporter(let prefilled, let initialError):
            LinkImportSheet(initialInput: prefilled, initialError: initialError)
        #if os(iOS)
        case .qrScanner:
            QRScannerSheet { payload in
                router.handleScannedNodePayload(payload, store: store, returnFocusTo: router.returnFocusTarget)
            }
        #endif
        case .nodeLinkExport(let item):
            NodeLinkExportSheet(export: item)
        case .subscriptionEditor:
            SubscriptionEditorSheet()
        case .profileEditor(let mode):
            ProfileEditorSheet(mode: mode)
        case .dnsEditor(let profile):
            DNSEditorSheet(profile: profile)
        case .ruleEditor(let context):
            RuleEditorSheet(context: context)
        case .remoteRuleSetEditor:
            RemoteRuleSetEditorSheet()
        }
    }

    private func handleSheetDismissed() {
        if let next = router.queuedSheet {
            router.queuedSheet = nil
            router.sheet = next
            return
        }
        guard let target = router.returnFocusTarget else { return }
        router.returnFocusTarget = nil
        router.restoredFocusTarget = target
    }
}

@MainActor
private final class ShadowcatSession {
    private struct TunnelState: Equatable {
        let isActive: Bool
        let isConnected: Bool
        let isBusy: Bool
        let connectedProfile: String?
    }

    let store = ProxyStore()
    let tunnel = TunnelController()
    let diagnostics = TunnelDiagnostics()
    let router = AppRouter()
    #if os(macOS)
    let launchAtLogin = MacLaunchAtLogin()
    private var didAttemptLaunchRestore = false
    #endif

    private var subscriptions = Set<AnyCancellable>()
    private var previousTunnelState: TunnelState?

    func start() async {
        guard subscriptions.isEmpty else { return }

        NotificationCenter.default.publisher(for: .NEVPNStatusDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak tunnel] notification in tunnel?.statusDidChange(notification) }
            .store(in: &subscriptions)

        store.$state.dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                router.refreshReconnectState(store: store, tunnel: tunnel)
            }
            .store(in: &subscriptions)

        diagnostics.$selectedTag
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] tag in
                guard let self, self.router.activeSelectedTag != tag else { return }
                self.router.activeSelectedTag = tag
            }
            .store(in: &subscriptions)

        tunnel.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.synchronizeTunnelState() }
            .store(in: &subscriptions)

        synchronizeTunnelState()
        store.load()
        await tunnel.restore()
        synchronizeTunnelState()
        #if os(macOS)
        restoreLastConnectionIfNeeded()
        #endif
    }

    #if os(macOS)
    func persistConnectionStateForTermination() {
        if tunnel.canDisconnect || router.stagedReconnect != nil {
            MacDesktopPreferences.setLastConnectionActive(true)
        } else if tunnel.isActive || previousTunnelState?.isActive == true {
            MacDesktopPreferences.setLastConnectionActive(false)
        }
    }

    private static let launchRestoreGraceWindow: TimeInterval = 12

    private func restoreLastConnectionIfNeeded() {
        guard !didAttemptLaunchRestore else { return }
        didAttemptLaunchRestore = true
        if !tunnel.isActive {
            attemptLaunchAutoConnect()
        } else if tunnel.canDisconnect, !tunnel.isConnected, MacDesktopPreferences.lastConnectionActive() {
            router.launchRestoreDeadline = Date().addingTimeInterval(Self.launchRestoreGraceWindow)
        }
    }

    private func recoverFromLaunchDisconnectIfNeeded() {
        let deadline = router.launchRestoreDeadline
        router.launchRestoreDeadline = nil
        if let deadline, Date() <= deadline {
            attemptLaunchAutoConnect()
        } else {
            MacDesktopPreferences.setLastConnectionActive(false)
        }
    }

    private func attemptLaunchAutoConnect() {
        guard MacDesktopPreferences.lastConnectionActive(), store.hasConfiguration else { return }
        router.connectActiveProfile(store: store, tunnel: tunnel)
    }
    #endif

    private func synchronizeTunnelState() {
        let state = TunnelState(
            isActive: tunnel.isActive,
            isConnected: tunnel.isConnected,
            isBusy: tunnel.isBusy,
            connectedProfile: tunnel.connectedProfile
        )
        #if os(macOS)
        if state.isActive, !tunnel.canDisconnect {
            router.launchRestoreDeadline = nil
        }
        #endif
        let previous = previousTunnelState
        guard previous != state else { return }
        previousTunnelState = state

        if previous?.isConnected != state.isConnected {
            diagnostics.setConnected(state.isConnected)
            if state.isConnected {
                #if os(macOS)
                router.launchRestoreDeadline = nil
                MacDesktopPreferences.setLastConnectionActive(true)
                #endif
                router.seedAppliedSnapshotFromDiskIfNeeded()
                restoreOnDemandIfReady()
            } else if router.stagedReconnect == nil {
                router.appliedSnapshot = nil
                router.hasPendingDatasetRefresh = false
            }
        }

        if previous?.isActive == true, !state.isActive {
            if router.stagedReconnect != nil {
                resumeStagedReconnectIfReady()
            } else {
                router.pendingOnDemandRestore = false
                router.appliedSnapshot = nil
                router.hasPendingDatasetRefresh = false
                #if os(macOS)
                recoverFromLaunchDisconnectIfNeeded()
                #endif
            }
        }

        if previous?.isBusy != state.isBusy {
            resumeStagedReconnectIfReady()
            restoreOnDemandIfReady()
        }

        if previous?.isActive != state.isActive
            || previous?.isConnected != state.isConnected
            || previous?.connectedProfile != state.connectedProfile {
            router.refreshReconnectState(store: store, tunnel: tunnel)
        }
    }

    private func resumeStagedReconnectIfReady() {
        guard !tunnel.isActive, !tunnel.isBusy, let staged = router.stagedReconnect else { return }
        router.stagedReconnect = nil
        router.appliedSnapshot = TunnelSnapshot(data: staged.data)
        router.hasPendingDatasetRefresh = false
        router.pendingOnDemandRestore = staged.restoreOnDemand
        Task {
            await tunnel.connect(data: staged.data, profile: staged.profileName)
            if !tunnel.isActive && !tunnel.isBusy {
                router.pendingOnDemandRestore = false
                router.appliedSnapshot = nil
            }
            router.refreshReconnectState(store: store, tunnel: tunnel)
        }
    }

    private func restoreOnDemandIfReady() {
        guard tunnel.isConnected, !tunnel.isBusy, router.pendingOnDemandRestore else { return }
        router.pendingOnDemandRestore = false
        Task {
            await tunnel.setOnDemand(true)
        }
    }
}
