import Combine
import Foundation
import NetworkExtension
#if os(macOS)
import SystemExtensions
#endif

@MainActor
final class TunnelController: ObservableObject {
    @Published private(set) var isBusy = false
    @Published private(set) var error: String?
    @Published private(set) var startupFailure: TunnelConfiguration.StartupFailure?
    @Published private(set) var onDemand = false
    @Published private(set) var connectedProfile: String?
    @Published private(set) var localProxy: LocalProxyReply = .unavailable
    @Published private var localProxyRequest: UUID?
    @Published private var status: NEVPNStatus = .disconnected {
        didSet {
            guard oldValue != status else { return }
            localProxyRequest = nil
            localProxy = .unavailable
            if isConnected {
                #if os(macOS)
                syncLocalProxy()
                #else
                sendLocalProxy(.status)
                #endif
            }
        }
    }

    private var manager: NETunnelProviderManager?
    private var awaitingConnection = false
    private var preparingConnection = false
    private var pendingStatusSync: Task<Void, Never>?
    #if os(macOS)
    private let extensionActivation = TunnelExtensionActivation()
    #endif

    var isActive: Bool { status != .disconnected && status != .invalid }
    var isConnected: Bool { status == .connected }
    var canDisconnect: Bool { isActive && status != .disconnecting }
    var isUpdatingLocalProxy: Bool { localProxyRequest != nil }

    var statusDescription: String {
        switch status {
        case .invalid, .disconnected:
            preparingConnection ? String(localized: "正在连接…") : String(localized: "未连接")
        case .connecting: String(localized: "正在连接…")
        case .connected: String(localized: "隧道已连接")
        case .reasserting: String(localized: "正在恢复连接…")
        case .disconnecting: String(localized: "正在断开…")
        @unknown default: String(localized: "状态未知")
        }
    }

    func refreshStatus() {
        guard !isBusy, !awaitingConnection, let connection = manager?.connection else { return }
        let live = connection.status
        if status != live {
            status = live
        }
        if live == .disconnected || live == .invalid {
            if connectedProfile != nil {
                connectedProfile = nil
            }
        }
    }

    func restore() async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            manager = try await loadManager()
            status = manager?.connection.status ?? .disconnected
            onDemand = manager?.isOnDemandEnabled ?? false
            if isActive {
                let configuration = manager?.protocolConfiguration as? NETunnelProviderProtocol
                connectedProfile = configuration?.providerConfiguration?["profile"] as? String
                startupFailure = nil
            } else {
                startupFailure = TunnelConfiguration.startupFailureDetail()
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    func connect(data: Data, profile: String) async {
        guard !isBusy, !isActive else { return }
        pendingStatusSync?.cancel()
        pendingStatusSync = nil
        isBusy = true
        preparingConnection = true
        defer {
            preparingConnection = false
            isBusy = false
        }
        error = nil
        startupFailure = nil
        TunnelConfiguration.clearStartupFailure()

        do {
            let launchOptions: [String: NSObject]
            var providerConfiguration: [String: Any] = ["profile": profile]
            #if os(macOS)
            if TunnelConfiguration.usesSystemExtension {
                let directory = try TunnelConfiguration.directory().appendingPathComponent("work", isDirectory: true)
                let launch = try SystemTunnelLaunch(configuration: data, workingDirectory: directory)
                let encoder = PropertyListEncoder()
                encoder.outputFormat = .binary
                launchOptions = [SystemTunnelLaunch.optionKey: try encoder.encode(launch) as NSData]
                providerConfiguration[SystemTunnelLaunch.userIDKey] = NSNumber(value: getuid())
                try await extensionActivation.activate()
            } else {
                launchOptions = try stageAppExtensionConfiguration(data)
            }
            #else
            launchOptions = try stageAppExtensionConfiguration(data)
            #endif
            let manager = try await loadManager() ?? NETunnelProviderManager()
            let configuration = manager.protocolConfiguration as? NETunnelProviderProtocol ?? NETunnelProviderProtocol()
            configuration.providerBundleIdentifier = TunnelConfiguration.providerBundleIdentifier
            configuration.serverAddress = "Shadowcat"
            configuration.providerConfiguration = providerConfiguration
            manager.protocolConfiguration = configuration
            manager.localizedDescription = "Shadowcat"
            manager.isEnabled = true
            try await manager.saveToPreferences()
            try await manager.loadFromPreferences()
            self.manager = manager
            guard let session = manager.connection as? NETunnelProviderSession else {
                throw ProductError.invalidConfiguration
            }
            awaitingConnection = true
            TunnelConfiguration.recordStartupStatus(String(localized: "等待系统启动 VPN 扩展。"))
            try session.startTunnel(options: launchOptions)
            connectedProfile = profile
            let liveStatus = session.status
            if liveStatus == .disconnected {
                status = .connecting
                scheduleSyntheticConnectingSync(for: session)
            } else {
                applyObservedStatus(liveStatus, from: session)
            }
        } catch {
            pendingStatusSync?.cancel()
            pendingStatusSync = nil
            awaitingConnection = false
            status = manager?.connection.status ?? .disconnected
            connectedProfile = nil
            self.error = error.localizedDescription
        }
    }

    func disconnect() async {
        guard !isBusy else { return }
        if onDemand {
            await setOnDemand(false)
            guard !onDemand else { return }
        }
        pendingStatusSync?.cancel()
        pendingStatusSync = nil
        awaitingConnection = false
        guard let connection = manager?.connection else {
            status = .disconnected
            connectedProfile = nil
            return
        }
        let live = connection.status
        if live == .disconnected || live == .invalid {
            status = live
            connectedProfile = nil
            return
        }
        connection.stopVPNTunnel()
        let updated = connection.status
        if updated == .disconnected || updated == .invalid {
            status = updated
            connectedProfile = nil
        } else {
            status = (updated == .connected || updated == .connecting || updated == .reasserting)
                ? .disconnecting
                : updated
            scheduleDisconnectSync(for: connection)
        }
    }

    func setOnDemand(_ enabled: Bool) async {
        guard !isBusy, let manager, (enabled ? isConnected : true) else { return }
        isBusy = true
        defer { isBusy = false }
        let previous = manager.isOnDemandEnabled
        do {
            manager.onDemandRules = enabled ? [NEOnDemandRuleConnect()] : nil
            manager.isOnDemandEnabled = enabled
            try await manager.saveToPreferences()
            onDemand = enabled
        } catch {
            manager.isOnDemandEnabled = previous
            manager.onDemandRules = previous ? [NEOnDemandRuleConnect()] : nil
            self.error = error.localizedDescription
        }
    }

    #if os(macOS)
    func startLocalProxy(port: Int) {
        guard isConnected, !isUpdatingLocalProxy, LocalProxyCommand.portRange.contains(port) else { return }
        sendLocalProxy(.start(port: port))
    }

    func stopLocalProxy() {
        guard isConnected, !isUpdatingLocalProxy else { return }
        MacDesktopPreferences.setLocalProxyEnabled(false)
        sendLocalProxy(.stop)
    }

    func syncLocalProxy() {
        if MacDesktopPreferences.localProxyEnabledByDefault() {
            sendLocalProxy(.start(port: MacDesktopPreferences.localProxyPort()))
        } else {
            sendLocalProxy(.status)
        }
    }
    #endif

    func sendLocalProxy(_ command: LocalProxyCommand) {
        guard isConnected, !isUpdatingLocalProxy,
              let session = manager?.connection as? NETunnelProviderSession,
              session.status == .connected else { return }

        let request = UUID()
        localProxyRequest = request
        let finish: @MainActor @Sendable (Data?) -> Void = { [weak self] data in
            guard let self, self.localProxyRequest == request else { return }
            self.localProxyRequest = nil
            let reply = data.flatMap { try? JSONDecoder().decode(LocalProxyReply.self, from: $0) } ?? .unavailable
            if self.localProxy != reply {
                self.localProxy = reply
            }
            #if os(macOS)
            if case .start = command, case .running(let runningPort) = reply {
                MacDesktopPreferences.setLocalProxyPort(runningPort)
                MacDesktopPreferences.setLocalProxyEnabled(true)
            }
            #endif
        }
        do {
            try session.sendProviderMessage(JSONEncoder().encode(command)) { data in
                Task { @MainActor in finish(data) }
            }
            Task {
                try? await Task.sleep(for: .seconds(5))
                finish(nil)
            }
        } catch {
            finish(nil)
        }
    }

    func statusDidChange(_ notification: Notification) {
        guard let connection = manager?.connection,
              notification.object as? NEVPNConnection === connection else { return }
        applyObservedStatus(connection.status, from: connection)
    }

    private func applyObservedStatus(_ live: NEVPNStatus, from connection: NEVPNConnection) {
        if live != .disconnected || !awaitingConnection {
            pendingStatusSync?.cancel()
            pendingStatusSync = nil
        }
        if status != live {
            status = live
        }
        if live == .connected {
            awaitingConnection = false
            startupFailure = nil
        } else if live == .disconnected || live == .invalid {
            pendingStatusSync?.cancel()
            pendingStatusSync = nil
            if connectedProfile != nil {
                connectedProfile = nil
            }
            guard awaitingConnection else { return }
            handleStoppedWhileAwaiting(connection: connection)
        }
    }

    private func scheduleSyntheticConnectingSync(for connection: NEVPNConnection) {
        pendingStatusSync?.cancel()
        pendingStatusSync = Task { [weak self] in
            for _ in 0..<10 {
                try? await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled, let self else { return }
                guard self.manager?.connection === connection, self.awaitingConnection else { return }
                let live = connection.status
                if live != .disconnected {
                    self.applyObservedStatus(live, from: connection)
                    return
                }
            }
            guard !Task.isCancelled, let self,
                  self.manager?.connection === connection,
                  self.awaitingConnection,
                  connection.status == .disconnected else { return }
            self.applyObservedStatus(.disconnected, from: connection)
        }
    }

    private func scheduleDisconnectSync(for connection: NEVPNConnection) {
        pendingStatusSync?.cancel()
        pendingStatusSync = Task { [weak self] in
            for _ in 0..<10 {
                try? await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled, let self else { return }
                guard self.manager?.connection === connection, !self.awaitingConnection else { return }
                let live = connection.status
                if live == .disconnected || live == .invalid {
                    self.status = live
                    self.connectedProfile = nil
                    return
                }
            }
            guard !Task.isCancelled, let self,
                  self.manager?.connection === connection,
                  !self.awaitingConnection else { return }
            let live = connection.status
            self.status = live
            if live == .disconnected || live == .invalid {
                self.connectedProfile = nil
            }
        }
    }

    private func handleStoppedWhileAwaiting(connection: NEVPNConnection) {
        awaitingConnection = false
        #if os(macOS)
        if TunnelConfiguration.usesSystemExtension {
            let fallback = String(localized: "VPN 在启动时停止。")
            error = fallback
            fetchLastDisconnectError(from: connection, replacing: fallback)
            return
        }
        #endif
        if let detail = TunnelConfiguration.startupFailureDetail() {
            startupFailure = detail
            error = detail.displayMessage
            return
        }
        let fallback = TunnelConfiguration.startupStatus() == TunnelConfiguration.startupFailure
            ? String(localized: "启动失败。上次成功的 VPN 配置已保留。")
            : String(localized: "VPN 在启动时停止。")
        error = fallback
        fetchLastDisconnectError(from: connection, replacing: fallback)
    }

    private func fetchLastDisconnectError(from connection: NEVPNConnection, replacing fallback: String) {
        Task {
            do {
                try await connection.fetchLastDisconnectError()
            } catch let failure {
                guard manager?.connection === connection, !isActive, self.error == fallback else { return }
                let sanitized = TunnelConfiguration.sanitizeErrorText(failure.localizedDescription)
                guard !sanitized.isEmpty else { return }
                let detail = TunnelConfiguration.StartupFailure(
                    stage: String(localized: "启动 VPN 扩展"),
                    message: sanitized,
                    timestamp: Date()
                )
                self.startupFailure = detail
                self.error = detail.displayMessage
            }
        }
    }

    private func stageAppExtensionConfiguration(_ data: Data) throws -> [String: NSObject] {
        try TunnelConfiguration.write(data, to: TunnelConfiguration.stagedConfigurationURL())
        return [TunnelConfiguration.stagedConfigurationOption: true as NSNumber]
    }

    private func loadManager() async throws -> NETunnelProviderManager? {
        let managers = try await NETunnelProviderManager.loadAllFromPreferences()
        if let matchingManager = managers.first(where: {
            ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier
                == TunnelConfiguration.providerBundleIdentifier
        }) {
            return matchingManager
        }
        #if os(macOS)
        if TunnelConfiguration.usesSystemExtension { return nil }
        #endif
        return managers.first(where: {
            $0.localizedDescription == "Shadowcat"
                && ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == nil
        })
    }
}

#if os(macOS)
@MainActor
private final class TunnelExtensionActivation: NSObject, @preconcurrency OSSystemExtensionRequestDelegate {
    private var activeRequest: OSSystemExtensionRequest?
    private var continuation: CheckedContinuation<Void, Error>?

    func activate() async throws {
        let request = OSSystemExtensionRequest.activationRequest(
            forExtensionWithIdentifier: TunnelConfiguration.systemExtensionIdentifier,
            queue: .main
        )
        request.delegate = self
        activeRequest = request
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            OSSystemExtensionManager.shared.submitRequest(request)
        }
    }

    func requestNeedsUserApproval(_ request: OSSystemExtensionRequest) {
        finish(request, with: .failure(ActivationError.needsApproval))
    }

    func request(
        _ request: OSSystemExtensionRequest,
        actionForReplacingExtension existing: OSSystemExtensionProperties,
        withExtension replacement: OSSystemExtensionProperties
    ) -> OSSystemExtensionRequest.ReplacementAction {
        .replace
    }

    func request(_ request: OSSystemExtensionRequest, didFinishWithResult result: OSSystemExtensionRequest.Result) {
        switch result {
        case .completed:
            finish(request, with: .success(()))
        case .willCompleteAfterReboot:
            finish(request, with: .failure(ActivationError.needsRestart))
        @unknown default:
            finish(request, with: .failure(ActivationError.unavailable))
        }
    }

    func request(_ request: OSSystemExtensionRequest, didFailWithError error: Error) {
        finish(request, with: .failure(error))
    }

    private func finish(_ request: OSSystemExtensionRequest, with result: Result<Void, Error>) {
        guard activeRequest === request else { return }
        activeRequest = nil
        let pending = continuation
        continuation = nil
        pending?.resume(with: result)
    }

    private enum ActivationError: LocalizedError {
        case needsApproval, needsRestart, unavailable

        var errorDescription: String? {
            switch self {
            case .needsApproval: String(localized: "请在系统设置中允许 Shadowcat VPN 扩展，然后重新连接。")
            case .needsRestart: String(localized: "请重新启动 Mac 以启用 Shadowcat VPN 扩展。")
            case .unavailable: String(localized: "无法启用 Shadowcat VPN 扩展。")
            }
        }
    }
}
#endif
