#if os(macOS)
import SwiftUI

struct MacWorkspaceView: View {
    @Environment(AppRouter.self) private var router
    @EnvironmentObject private var store: ProxyStore
    @EnvironmentObject private var tunnel: TunnelController
    @EnvironmentObject private var diagnostics: TunnelDiagnostics

    var body: some View {
        NavigationSplitView {
            List(selection: Binding<MacDestination?>(
                get: { router.macDestination },
                set: { if let destination = $0 { router.macDestination = destination } }
            )) {
                Section("工作区") {
                    ForEach(MacDestination.primaryItems) { item in
                        sidebarRow(item)
                            .tag(item)
                            .accessibilityIdentifier("workspace.\(item.rawValue)")
                    }
                }

                Section("数据与方案") {
                    ForEach(MacDestination.configurationItems) { item in
                        sidebarRow(item)
                            .tag(item)
                            .accessibilityIdentifier("workspace.\(item.rawValue)")
                    }
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 176, ideal: 204, max: 250)
        } detail: {
            detailView(router.macDestination)
                .toolbar {
                    if router.macDestination != .overview && router.needsReconnect && tunnel.canDisconnect {
                        ToolbarItem(placement: .primaryAction) {
                            Button {
                                router.reconnectActiveProfile(store: store, tunnel: tunnel)
                            } label: {
                                Label("重连生效", systemImage: "arrow.triangle.2.circlepath")
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(MacTheme.drift)
                            .disabled(tunnel.isBusy)
                            .help("配置已修改，点按立即重连使更改生效")
                            .accessibilityIdentifier("workspace.vpnReconnect")
                        }
                    }
                }
        }
        .navigationSplitViewStyle(.balanced)
    }

    private func sidebarRow(_ item: MacDestination) -> some View {
        HStack {
            Label(item.title, systemImage: item.symbol)
            Spacer(minLength: 4)
            if let badge = sidebarBadge(for: item) {
                Text(verbatim: badge)
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(MacTheme.hairline.opacity(0.22), in: Capsule())
            }
        }
    }

    private func sidebarBadge(for item: MacDestination) -> String? {
        switch item {
        case .overview:
            return nil
        case .nodes:
            return store.state.nodes.isEmpty ? nil : "\(store.state.nodes.count)"
        case .routing:
            let count = store.profile?.rules.filter(\.enabled).count ?? 0
            return count > 0 ? "\(count)" : nil
        case .activity:
            return tunnel.isConnected && !diagnostics.routes.isEmpty ? "\(diagnostics.routes.count)" : nil
        case .ruleSets:
            return store.state.ruleSets.isEmpty ? nil : "\(store.state.ruleSets.count)"
        case .profiles:
            return store.state.profiles.count > 1 ? "\(store.state.profiles.count)" : nil
        }
    }

    @ViewBuilder
    private func detailView(_ destination: MacDestination) -> some View {
        switch destination {
        case .overview:
            MacOverviewView()
        case .nodes:
            MacNodesView()
        case .routing:
            MacRoutingView()
        case .activity:
            MacActivityView()
        case .ruleSets:
            MacRuleSetsView()
        case .profiles:
            MacProfilesView()
        }
    }
}
#endif
