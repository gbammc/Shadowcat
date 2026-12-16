// Network Extension integration adapted from SagerNet/sing-box-for-apple, revision
// 4e3e8e12b43e52a268e64dd308d47ef63b9389f3 (GPL-3.0-or-later).
import Foundation
import Libbox
import Network
import NetworkExtension

final class SingBoxPlatform: NSObject, LibboxPlatformInterfaceProtocol, LibboxCommandServerHandlerProtocol {
    private weak var tunnel: PacketTunnelProvider?
    private let lock = NSLock()
    private let monitorQueue = DispatchQueue(label: "me.alvinzhu.Shadowcat.network-path")
    private var monitor: NWPathMonitor?
    private var networkSettings: NEPacketTunnelNetworkSettings?

    init(tunnel: PacketTunnelProvider) {
        self.tunnel = tunnel
    }

    func openTun(_ options: LibboxTunOptionsProtocol?, ret0_: UnsafeMutablePointer<Int32>?) throws {
        guard let options, let ret0_, let tunnel else { throw PlatformError.missingTunnelParameters }

        let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: "127.0.0.1")
        settings.mtu = NSNumber(value: options.getMTU())
        let autoRoute = options.getAutoRoute()
        let dnsMode = options.getDNSMode()?.value ?? ""
        let dnsServers = dnsMode != LibboxDNSModeDisabled && (autoRoute || !dnsMode.isEmpty)
            ? strings(try options.getDNSServerAddress())
            : []

        let ipv4Addresses = prefixes(options.getInet4Address())
        if !ipv4Addresses.isEmpty {
            let ipv4 = NEIPv4Settings(
                addresses: ipv4Addresses.map { $0.address() },
                subnetMasks: ipv4Addresses.map { $0.mask() }
            )
            let routes = ipv4Routes(options.getInet4RouteAddress())
            ipv4.includedRoutes = autoRoute
                ? (routes.isEmpty ? [.default()] : routes)
                : dnsServers.filter { !$0.contains(":") }.map {
                    NEIPv4Route(destinationAddress: $0, subnetMask: "255.255.255.255")
                }
            ipv4.excludedRoutes = ipv4Routes(options.getInet4RouteExcludeAddress())
            settings.ipv4Settings = ipv4
        }

        let ipv6Addresses = prefixes(options.getInet6Address())
        if !ipv6Addresses.isEmpty {
            let ipv6 = NEIPv6Settings(
                addresses: ipv6Addresses.map { $0.address() },
                networkPrefixLengths: ipv6Addresses.map { NSNumber(value: $0.prefix()) }
            )
            let routes = ipv6Routes(options.getInet6RouteAddress())
            ipv6.includedRoutes = autoRoute
                ? (routes.isEmpty ? [.default()] : routes)
                : dnsServers.filter { $0.contains(":") }.map {
                    NEIPv6Route(destinationAddress: $0, networkPrefixLength: 128)
                }
            ipv6.excludedRoutes = ipv6Routes(options.getInet6RouteExcludeAddress())
            settings.ipv6Settings = ipv6
        }

        if !dnsServers.isEmpty {
            let dns = NEDNSSettings(servers: dnsServers)
            #if os(macOS)
            let includesIPv4Default = settings.ipv4Settings?.includedRoutes?.contains {
                $0.destinationSubnetMask == "0.0.0.0"
            } == true
            let includesIPv6Default = settings.ipv6Settings?.includedRoutes?.contains {
                $0.destinationNetworkPrefixLength.intValue == 0
            } == true
            // macOS ranks an explicit DNS root differently from an unscoped supplemental resolver.
            dns.matchDomains = includesIPv4Default || includesIPv6Default ? ["."] : [""]
            #else
            dns.matchDomains = [""]
            #endif
            dns.matchDomainsNoSearch = true
            settings.dnsSettings = dns
        }

        if options.isHTTPProxyEnabled() {
            let proxy = NEProxySettings()
            let server = NEProxyServer(address: options.getHTTPProxyServer(), port: Int(options.getHTTPProxyServerPort()))
            proxy.httpServer = server
            proxy.httpsServer = server
            proxy.httpEnabled = true
            proxy.httpsEnabled = true
            proxy.exceptionList = strings(options.getHTTPProxyBypassDomain())
            proxy.matchDomains = strings(options.getHTTPProxyMatchDomain())
            settings.proxySettings = proxy
        }

        TunnelConfiguration.recordStartupStatus("配置虚拟网卡")
        try apply(settings, to: tunnel)
        TunnelConfiguration.recordStartupStatus("解析 TUN 接口")
        let descriptor = LibboxGetTunnelFileDescriptor()
        guard descriptor >= 0 else { throw PlatformError.missingTunnelDescriptor }
        lock.withLock { networkSettings = settings }
        ret0_.pointee = descriptor
    }

    func startDefaultInterfaceMonitor(_ listener: LibboxInterfaceUpdateListenerProtocol?) throws {
        guard let listener else { return }
        let monitor = NWPathMonitor()
        lock.withLock {
            self.monitor?.cancel()
            self.monitor = monitor
        }
        let ready = DispatchSemaphore(value: 0)
        monitor.pathUpdateHandler = { path in
            let activeInterface = path.status == .unsatisfied ? nil : path.availableInterfaces.first
            listener.updateDefaultInterface(
                activeInterface?.name ?? "",
                interfaceIndex: activeInterface.map { Int32($0.index) } ?? -1,
                isExpensive: path.isExpensive,
                isConstrained: path.isConstrained
            )
            ready.signal()
        }
        monitor.start(queue: monitorQueue)
        guard ready.wait(timeout: .now() + 10) == .success else {
            stopMonitor()
            throw PlatformError.networkMonitorTimeout
        }
    }

    func closeDefaultInterfaceMonitor(_: LibboxInterfaceUpdateListenerProtocol?) throws {
        stopMonitor()
    }

    func getInterfaces() throws -> LibboxNetworkInterfaceIteratorProtocol {
        let path = lock.withLock { monitor?.currentPath }
        let interfaces = (path?.availableInterfaces ?? []).map { interface in
            let result = LibboxNetworkInterface()
            result.name = interface.name
            result.index = Int32(interface.index)
            switch interface.type {
            case .wifi: result.type = LibboxInterfaceTypeWIFI
            case .cellular: result.type = LibboxInterfaceTypeCellular
            case .wiredEthernet: result.type = LibboxInterfaceTypeEthernet
            default: result.type = LibboxInterfaceTypeOther
            }
            return result
        }
        return NetworkInterfaces(interfaces)
    }

    func clearDNSCache() {
        guard let tunnel, let settings = lock.withLock({ networkSettings }) else { return }
        try? apply(settings, to: tunnel)
    }

    func underNetworkExtension() -> Bool { true }
    func includeAllNetworks() -> Bool {
        (tunnel?.protocolConfiguration as? NETunnelProviderProtocol)?.includeAllNetworks ?? false
    }
    func localDNSTransport() -> LibboxLocalDNSTransportProtocol? { nil }
    func usePlatformAutoDetectControl() -> Bool { false }
    func autoDetectControl(_: Int32) throws {}
    func readWIFIState() -> LibboxWIFIState? { nil }
    func send(_ notification: LibboxNotification?) throws { throw PlatformError.unsupported }
    func cancelNotification(_: String?, typeID _: Int32) throws {}
    func startNeighborMonitor(_: LibboxNeighborUpdateListenerProtocol?) throws {}
    func closeNeighborMonitor(_: LibboxNeighborUpdateListenerProtocol?) throws {}
    func registerMyInterface(_: String?) {}
    func usePlatformShell() -> Bool { false }
    func checkPlatformShell() throws { throw PlatformError.unsupported }
    func lookupUser(_: String?) throws -> LibboxPlatformUser { throw PlatformError.unsupported }
    func lookupSFTPServer(_ error: NSErrorPointer) -> String { "" }
    func readSystemSSHHostKey(_ error: NSErrorPointer) -> String { "" }
    func tailscaleHostname() -> String { "Shadowcat" }
    func usePlatformBridge() -> Bool { false }
    func createBridge(_: LibboxBridgeOptions?) throws -> LibboxBridgeSessionProtocol { throw PlatformError.unsupported }

    func openShellSession(
        _: LibboxPlatformUser?, command _: String?, environ _: LibboxStringIteratorProtocol?, term _: String?,
        rows _: Int32, cols _: Int32
    ) throws -> LibboxShellSessionProtocol { throw PlatformError.unsupported }

    func findConnectionOwner(
        _: Int32, sourceAddress _: String?, sourcePort _: Int32, destinationAddress _: String?, destinationPort _: Int32
    ) throws -> LibboxConnectionOwner { throw PlatformError.unsupported }

    func serviceStop() throws { throw PlatformError.unsupported }
    func serviceReload() throws { throw PlatformError.unsupported }
    func getSystemProxyStatus() throws -> LibboxSystemProxyStatus { LibboxSystemProxyStatus() }
    func setSystemProxyEnabled(_: Bool) throws { throw PlatformError.unsupported }
    func triggerNativeCrash() throws { throw PlatformError.unsupported }
    func connectSSHAgent(_: UnsafeMutablePointer<Int32>?) throws { throw PlatformError.unsupported }
    func writeDebugMessage(_: String?) {}

    func reset() {
        stopMonitor()
        lock.withLock { networkSettings = nil }
    }

    private func stopMonitor() {
        lock.withLock {
            monitor?.cancel()
            monitor = nil
        }
    }

    private func apply(_ settings: NEPacketTunnelNetworkSettings, to tunnel: NEPacketTunnelProvider) throws {
        let completion = NetworkSettingsCompletion()
        tunnel.setTunnelNetworkSettings(settings) { error in
            completion.finish(with: error)
        }
        try completion.wait()
    }

    private func prefixes(_ iterator: LibboxRoutePrefixIteratorProtocol?) -> [LibboxRoutePrefix] {
        guard let iterator else { return [] }
        var prefixes: [LibboxRoutePrefix] = []
        while iterator.hasNext(), let prefix = iterator.next() {
            prefixes.append(prefix)
        }
        return prefixes
    }

    private func strings(_ iterator: LibboxStringIteratorProtocol?) -> [String] {
        guard let iterator else { return [] }
        var values: [String] = []
        while iterator.hasNext() {
            values.append(iterator.next())
        }
        return values
    }

    private func ipv4Routes(_ iterator: LibboxRoutePrefixIteratorProtocol?) -> [NEIPv4Route] {
        prefixes(iterator).map { NEIPv4Route(destinationAddress: $0.address(), subnetMask: $0.mask()) }
    }

    private func ipv6Routes(_ iterator: LibboxRoutePrefixIteratorProtocol?) -> [NEIPv6Route] {
        prefixes(iterator).map {
            NEIPv6Route(destinationAddress: $0.address(), networkPrefixLength: NSNumber(value: $0.prefix()))
        }
    }
}

private final class NetworkSettingsCompletion: @unchecked Sendable {
    private let semaphore = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var error: Error?

    func finish(with error: Error?) {
        lock.withLock { self.error = error }
        semaphore.signal()
    }

    func wait() throws {
        guard semaphore.wait(timeout: .now() + 15) == .success else { throw PlatformError.networkSettingsTimeout }
        if let error = lock.withLock({ error }) { throw error }
    }
}

private final class NetworkInterfaces: NSObject, LibboxNetworkInterfaceIteratorProtocol {
    private var remaining: ArraySlice<LibboxNetworkInterface>

    init(_ interfaces: [LibboxNetworkInterface]) {
        remaining = interfaces[...]
    }

    func hasNext() -> Bool { !remaining.isEmpty }
    func next() -> LibboxNetworkInterface? { remaining.popFirst() }
}

private enum PlatformError: LocalizedError {
    case missingTunnelParameters, missingTunnelDescriptor, networkSettingsTimeout, networkMonitorTimeout, unsupported

    var errorDescription: String? {
        switch self {
        case .missingTunnelParameters: "Libbox did not supply tunnel parameters."
        case .missingTunnelDescriptor: "The system did not expose the TUN file descriptor to Libbox."
        case .networkSettingsTimeout: "The system did not finish applying the VPN network settings."
        case .networkMonitorTimeout: "The network path monitor did not start."
        case .unsupported: "This operation is unavailable in the Shadowcat tunnel."
        }
    }
}
