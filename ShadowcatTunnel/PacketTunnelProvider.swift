import Foundation
import Libbox
import NetworkExtension
import os

final class PacketTunnelProvider: NEPacketTunnelProvider {
    private let serviceQueue = DispatchQueue(label: "me.alvinzhu.Shadowcat.libbox")
    private let logger = Logger(subsystem: "me.alvinzhu.Shadowcat", category: "Tunnel")
    private var server: LibboxCommandServer?
    private var localProxy: (port: Int, listener: LibboxLocalProxy)?
    private var platform: SingBoxPlatform?
    #if SHADOWCAT_SYSTEM_EXTENSION
    private var systemRuleSetDirectory: URL?
    private var systemCommandReservation: UUID?
    #endif

    override func startTunnel(
        options: [String: NSObject]?, completionHandler: @escaping @Sendable (Error?) -> Void
    ) {
        #if SHADOWCAT_SYSTEM_EXTENSION
        let launch = options?[SystemTunnelLaunch.optionKey] as? Data
        #else
        let staged = (options?[TunnelConfiguration.stagedConfigurationOption] as? NSNumber)?.boolValue == true
        #endif
        serviceQueue.async {
            TunnelConfiguration.clearStartupFailure()
            TunnelConfiguration.recordStartupStatus("启动 VPN 扩展")
            do {
                #if SHADOWCAT_SYSTEM_EXTENSION
                try self.startSystemTunnel(launch)
                #else
                try self.startCore(staged: staged)
                #endif
                TunnelConfiguration.clearStartupFailure()
                TunnelConfiguration.recordStartupStatus("VPN 核心已启动")
                completionHandler(nil)
            } catch {
                let failedStage = TunnelConfiguration.startupStatus() ?? "启动 VPN 扩展"
                self.logger.error("VPN startup failed at \(failedStage, privacy: .public): \(error.localizedDescription, privacy: .private)")
                TunnelConfiguration.recordStartupFailure(stage: failedStage, error: error)
                TunnelConfiguration.recordStartupStatus(TunnelConfiguration.startupFailure)
                completionHandler(error)
            }
        }
    }

    override func stopTunnel(
        with _: NEProviderStopReason, completionHandler: @escaping @Sendable () -> Void
    ) {
        serviceQueue.async {
            self.stopCore()
            completionHandler()
        }
    }

    override func handleAppMessage(_ messageData: Data, completionHandler: (@Sendable (Data?) -> Void)? = nil) {
        serviceQueue.async {
            guard let command = try? JSONDecoder().decode(LocalProxyCommand.self, from: messageData) else {
                completionHandler?(nil)
                return
            }
            let reply = self.handleLocalProxy(command)
            completionHandler?(try? JSONEncoder().encode(reply))
        }
    }

    private func handleLocalProxy(_ command: LocalProxyCommand) -> LocalProxyReply {
        guard let server else { return .unavailable }
        switch command {
        case .status:
            break
        case .start(let port):
            if let localProxy { return .running(port: localProxy.port) }
            guard LocalProxyCommand.portRange.contains(port) else { return .startFailed(port: port) }
            do {
                localProxy = (port, try server.startLocalProxy(Int32(port)))
            } catch {
                logger.error("Local proxy failed on port \(port): \(error.localizedDescription, privacy: .public)")
                return .startFailed(port: port)
            }
        case .stop:
            do {
                try closeLocalProxy()
            } catch {
                return .unavailable
            }
        }
        return localProxy.map { .running(port: $0.port) } ?? .stopped
    }

    private func closeLocalProxy() throws {
        defer { localProxy = nil }
        try localProxy?.listener.close()
    }

    #if SHADOWCAT_SYSTEM_EXTENSION
    private func startSystemTunnel(_ staged: Data?) throws {
        guard server == nil else { return }
        guard let configuration = protocolConfiguration as? NETunnelProviderProtocol,
              let userID = configuration.providerConfiguration?[SystemTunnelLaunch.userIDKey] as? NSNumber else {
            throw StartupError.invalidConfiguration
        }
        let commandService = SystemTunnelCommandService.shared
        let reservation = try commandService.reserve()
        defer {
            if systemCommandReservation == nil { commandService.release(reservation) }
        }
        let root = try TunnelConfiguration.directory()
        let directory = root.appendingPathComponent(String(userID.uint32Value), isDirectory: true)
        let activeURL = directory.appendingPathComponent("launch.plist")
        let launch = try staged ?? Data(contentsOf: activeURL)
        let setup = try PropertyListDecoder().decode(SystemTunnelLaunch.self, from: launch)
        let ruleSetDirectory = directory.appendingPathComponent("rules", isDirectory: true)
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: ruleSetDirectory.path) {
            try fileManager.removeItem(at: ruleSetDirectory)
        }
        try fileManager.createDirectory(
            at: ruleSetDirectory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        do {
            let data = try setup.materializeConfiguration(in: ruleSetDirectory)
            let baseDirectory = root.deletingLastPathComponent()
            try startCore(data: data, directory: directory, baseDirectory: baseDirectory) {
                if staged != nil { try TunnelConfiguration.write(launch, to: activeURL) }
            }
            systemRuleSetDirectory = ruleSetDirectory
            systemCommandReservation = reservation
            commandService.publish(
                userID: userID.uint32Value,
                socketPath: baseDirectory.appendingPathComponent("command.sock").path
            )
        } catch {
            try? fileManager.removeItem(at: ruleSetDirectory)
            throw error
        }
    }
    #else
    private func startCore(staged: Bool) throws {
        guard server == nil else { return }

        let directory = try TunnelConfiguration.directory()
        let activeURL = try TunnelConfiguration.configurationURL()
        let configURL = staged ? try TunnelConfiguration.stagedConfigurationURL() : activeURL
        guard FileManager.default.fileExists(atPath: configURL.path) else {
            throw StartupError.missingConfiguration
        }
        let data = try Data(contentsOf: configURL)
        try startCore(data: data, directory: directory, baseDirectory: directory.deletingLastPathComponent()) {
            if staged {
                try TunnelConfiguration.write(data, to: activeURL)
                try? FileManager.default.removeItem(at: configURL)
            }
        }
    }
    #endif

    private func startCore(
        data: Data, directory: URL, baseDirectory: URL,
        persistConfiguration: () throws -> Void
    ) throws {
        guard let config = String(data: data, encoding: .utf8) else { throw StartupError.invalidConfiguration }

        let options = LibboxSetupOptions()
        // Keep Libbox's Unix command socket within Darwin's path length limit.
        options.basePath = baseDirectory.path
        options.workingPath = directory.appendingPathComponent("work", isDirectory: true).path
        options.tempPath = directory.appendingPathComponent("tmp", isDirectory: true).path
        options.oomKillerEnabled = true
        options.logMaxLines = 1000
        options.crashReportSource = "NetworkExtension"

        var error: NSError?
        TunnelConfiguration.recordStartupStatus("初始化核心")
        LibboxSetup(options, &error)
        if let error { throw error }
        TunnelConfiguration.recordStartupStatus("校验配置")
        LibboxCheckConfig(config, &error)
        if let error { throw error }

        let platform = SingBoxPlatform(tunnel: self)
        TunnelConfiguration.recordStartupStatus("创建核心服务")
        guard let server = LibboxNewCommandServer(platform, platform, &error) else {
            if let error { throw error }
            throw StartupError.commandServerUnavailable
        }

        do {
            TunnelConfiguration.recordStartupStatus("启动命令监听")
            try server.start()
            TunnelConfiguration.recordStartupStatus("启动核心服务")
            try server.startOrReloadService(config, options: LibboxOverrideOptions())
            try persistConfiguration()
        } catch {
            try? server.closeService()
            server.close()
            platform.reset()
            throw error
        }
        self.platform = platform
        self.server = server
    }

    private func stopCore() {
        try? closeLocalProxy()
        #if SHADOWCAT_SYSTEM_EXTENSION
        let commandService = SystemTunnelCommandService.shared
        if systemCommandReservation != nil { commandService.unpublish() }
        #endif
        do {
            try server?.closeService()
        } catch {
            logger.error("VPN shutdown failed: \(error.localizedDescription, privacy: .private)")
        }
        server?.close()
        platform?.reset()
        server = nil
        platform = nil
        #if SHADOWCAT_SYSTEM_EXTENSION
        if let directory = systemRuleSetDirectory {
            try? FileManager.default.removeItem(at: directory)
            systemRuleSetDirectory = nil
        }
        if let reservation = systemCommandReservation {
            commandService.release(reservation)
            systemCommandReservation = nil
        }
        #endif
    }

    private enum StartupError: LocalizedError {
        case missingConfiguration, invalidConfiguration, commandServerUnavailable

        var errorDescription: String? {
            switch self {
            case .missingConfiguration: "Import a sing-box client configuration in Shadowcat before connecting."
            case .invalidConfiguration: "The sing-box configuration must be UTF-8."
            case .commandServerUnavailable: "Libbox could not create the tunnel service."
            }
        }
    }
}
