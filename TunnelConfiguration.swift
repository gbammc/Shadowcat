import Foundation

enum TunnelConfiguration {
    private static let appExtensionIdentifier = "me.alvinzhu.Shadowcat.ShadowcatTunnel"
    #if os(macOS)
    static let systemExtensionIdentifier = "me.alvinzhu.Shadowcat.SystemTunnel"
    static let systemExtensionAppGroup = "4Y65NZLKET.me.alvinzhu.Shadowcat.SystemTunnel"
    static let systemExtensionMachService = "\(systemExtensionAppGroup).command"
    #if SHADOWCAT_SYSTEM_EXTENSION
    static let usesSystemExtension = true
    #else
    static let usesSystemExtension = FileManager.default.fileExists(atPath: Bundle.main.bundleURL
        .appendingPathComponent("Contents/Library/SystemExtensions/\(systemExtensionIdentifier).systemextension")
        .path)
    #endif
    static var providerBundleIdentifier: String {
        usesSystemExtension ? systemExtensionIdentifier : appExtensionIdentifier
    }
    #else
    static let providerBundleIdentifier = appExtensionIdentifier
    #endif

    #if SHADOWCAT_SYSTEM_EXTENSION
    private static let appGroup = systemExtensionAppGroup
    #else
    private static let appGroup = "group.me.alvinzhu.Shadowcat"
    #endif
    #if os(iOS)
    private static let writeOptions: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
    #else
    private static let writeOptions: Data.WritingOptions = .atomic
    #endif

    static func directory() throws -> URL {
        guard let container = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: appGroup
        ) else {
            throw ConfigurationError.missingAppGroup
        }
        return container.appendingPathComponent("SingBox", isDirectory: true)
    }

    static func configurationURL() throws -> URL {
        try directory().appendingPathComponent("config.json")
    }

    struct StartupFailure: Codable, Equatable, Sendable {
        let stage: String
        let message: String
        let timestamp: Date

        var displayMessage: String {
            let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                return TunnelConfiguration.startupFailure
            }
            if stage.isEmpty {
                return trimmed
            }
            return "\(stage)失败：\(trimmed)"
        }
    }

    static func recordStartupStatus(_ status: String) {
        guard let url = try? directory().appendingPathComponent("startup-status.txt") else { return }
        try? write(Data(status.utf8), to: url)
    }

    static func startupStatus() -> String? {
        guard let url = try? directory().appendingPathComponent("startup-status.txt") else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    static func recordStartupFailure(stage: String, error: Error) {
        guard let url = try? directory().appendingPathComponent("startup-failure.json") else { return }
        let sanitized = sanitizeErrorText(error.localizedDescription)
        let failure = StartupFailure(stage: stage, message: sanitized, timestamp: Date())
        guard let data = try? JSONEncoder().encode(failure) else { return }
        try? write(data, to: url)
    }

    static func startupFailureDetail() -> StartupFailure? {
        guard let url = try? directory().appendingPathComponent("startup-failure.json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(StartupFailure.self, from: data)
    }

    static func clearStartupFailure() {
        guard let url = try? directory().appendingPathComponent("startup-failure.json") else { return }
        try? FileManager.default.removeItem(at: url)
    }

    static func sanitizeErrorText(_ raw: String) -> String {
        var text = stripANSIEscapes(raw)
        text = text.replacingOccurrences(of: #""password"\s*:\s*"[^"]*""#, with: #""password": "[REDACTED]""#, options: .regularExpression)
        text = text.replacingOccurrences(of: #"ss://[^\s"'<>]+"#, with: "ss://[REDACTED]", options: .regularExpression)
        text = text.replacingOccurrences(of: #"(?i)(password|token|secret)=[^\s&;,"']+"#, with: "$1=[REDACTED]", options: .regularExpression)
        text = text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let maxCharacters = 400
        if text.count > maxCharacters {
            return String(text.prefix(maxCharacters)) + "…"
        }
        return text
    }

    private static func stripANSIEscapes(_ text: String) -> String {
        guard text.utf8.contains(0x1B) else { return text }
        var output = String.UnicodeScalarView()
        output.reserveCapacity(text.unicodeScalars.count)
        var iterator = text.unicodeScalars.makeIterator()
        while let scalar = iterator.next() {
            if scalar.value == 0x1B {
                if let next = iterator.next(), next == "[" {
                    while let param = iterator.next() {
                        if (0x40...0x7E).contains(param.value) { break }
                    }
                }
                continue
            }
            output.append(scalar)
        }
        return String(output)
    }

    static let startupFailure = "启动失败。上次成功的 VPN 配置已保留。"

    static let stagedConfigurationOption = "shadowcat-staged-configuration"

    static func stagedConfigurationURL() throws -> URL {
        try directory().appendingPathComponent("pending.json")
    }

    static func write(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: writeOptions)
    }

    static func applyingDefaultProxyDNS(to source: String) throws -> String? {
        guard var config = (try? JSONSerialization.jsonObject(with: Data(source.utf8))) as? [String: Any],
              let tunnel = fullTunnelInbound(in: config),
              usesShadowsocksForAllTraffic(config),
              var dns = config["dns"] as? [String: Any],
              let servers = dns["servers"] as? [[String: Any]], servers.count == 1,
              let local = servers.first, local["type"] as? String == "local", local.count == 2,
              let localTag = local["tag"] as? String, !localTag.isEmpty,
              hasNoEntries(dns["rules"])
        else { return nil }

        let fakeIPTag = localTag == "shadowcat-fakeip" ? "shadowcat-proxy-dns" : "shadowcat-fakeip"
        let addresses = tunnel["address"] as? [String] ?? [tunnel["address"] as? String].compactMap { $0 }
        var fakeIP = ["type": "fakeip", "tag": fakeIPTag]
        if addresses.contains(where: { !$0.contains(":") }) {
            fakeIP["inet4_range"] = "198.19.0.0/16"
        }
        if addresses.contains(where: { $0.contains(":") }) {
            fakeIP["inet6_range"] = "fc00:200::/40"
        }
        guard !addresses.isEmpty else { return nil }

        dns["servers"] = servers + [fakeIP]
        dns["rules"] = [
            ["domain_suffix": ["local", "localhost", "lan", "internal", "home.arpa"], "action": "route", "server": localTag],
            ["domain_regex": [#"\.[^.]+$"#], "query_type": ["A", "AAAA"], "action": "route", "server": fakeIPTag]
        ]
        config["dns"] = dns

        guard var experimental = config["experimental"] as? [String: Any]
                ?? (config["experimental"] == nil ? [:] : nil) else { return nil }
        if experimental["cache_file"] == nil {
            experimental["cache_file"] = ["enabled": true, "path": "proxy-dns.db", "store_fakeip": true]
            config["experimental"] = experimental
        }

        return String(decoding: try JSONSerialization.data(withJSONObject: config), as: UTF8.self)
    }

    private static func fullTunnelInbound(in config: [String: Any]) -> [String: Any]? {
        guard let inbounds = config["inbounds"] as? [[String: Any]],
              inbounds.count == 1, let tunnel = inbounds.first, tunnel["type"] as? String == "tun",
              tunnel["auto_route"] as? Bool == true,
              tunnel["dns_mode"] == nil || tunnel["dns_mode"] as? String == "hijack",
              tunnel.allSatisfy({ key, value in
                  !(key.hasPrefix("route_") || key.contains("_route_")) || hasNoEntries(value)
              })
        else { return nil }
        return tunnel
    }

    private static func usesShadowsocksForAllTraffic(_ config: [String: Any]) -> Bool {
        guard let outbounds = config["outbounds"] as? [[String: Any]],
              let route = config["route"] as? [String: Any],
              let rules = route["rules"] as? [[String: Any]] ?? (route["rules"] == nil ? [] : nil)
        else { return false }

        let defaultOutbound: [String: Any]?
        if let tag = route["final"] as? String, !tag.isEmpty {
            defaultOutbound = outbounds.first { $0["tag"] as? String == tag }
        } else {
            defaultOutbound = outbounds.first
        }
        return defaultOutbound?["type"] as? String == "shadowsocks" && rules.allSatisfy { rule in
            ["sniff", "hijack-dns"].contains(rule["action"] as? String ?? "")
        }
    }

    private static func hasNoEntries(_ value: Any?) -> Bool {
        value == nil || (value as? [Any])?.isEmpty == true
    }

    enum ConfigurationError: LocalizedError {
        case missingAppGroup
        case missingTunnelInbound

        var errorDescription: String? {
            switch self {
            case .missingAppGroup: "The Shadowcat App Group is unavailable. Check the signing entitlements."
            case .missingTunnelInbound: "Select a sing-box client configuration containing a TUN inbound."
            }
        }
    }
}

enum LocalProxyCommand: Codable, Sendable {
    static let portRange = 1024...65535

    case status
    case start(port: Int)
    case stop
}

enum LocalProxyReply: Codable, Sendable, Equatable {
    case stopped
    case running(port: Int)
    case startFailed(port: Int)
    case unavailable
}

#if os(macOS)
struct SystemTunnelLaunch: Codable, Sendable {
    static let optionKey = "shadowcat-system-tunnel-launch"
    static let userIDKey = "shadowcat-system-tunnel-user-id"

    private let configuration: Data
    private let localRuleSets: [Data]

    init(configuration: Data, workingDirectory: URL) throws {
        self.configuration = configuration
        let json = try Self.decodeConfiguration(configuration)
        let route = json["route"] as? [String: Any]
        let ruleSets = route?["rule_set"] as? [[String: Any]] ?? []
        localRuleSets = try ruleSets.filter { $0["type"] as? String == "local" }.map { ruleSet in
            guard let path = ruleSet["path"] as? String, !path.isEmpty else {
                throw LaunchError.invalidConfiguration
            }
            let file = URL(fileURLWithPath: path, relativeTo: workingDirectory)
            return try Data(contentsOf: file)
        }
    }

    func materializeConfiguration(in directory: URL) throws -> Data {
        var json = try Self.decodeConfiguration(configuration)
        guard var route = json["route"] as? [String: Any],
              var ruleSets = route["rule_set"] as? [[String: Any]] else {
            guard localRuleSets.isEmpty else { throw LaunchError.invalidConfiguration }
            return configuration
        }
        let localIndexes = ruleSets.indices.filter { ruleSets[$0]["type"] as? String == "local" }
        guard localIndexes.count == localRuleSets.count else { throw LaunchError.invalidConfiguration }
        for (position, entry) in zip(localIndexes, localRuleSets).enumerated() {
            let (index, data) = entry
            let pathExtension = (ruleSets[index]["path"] as? String).map { ($0 as NSString).pathExtension }
            let suffix = pathExtension == "srs" ? "srs" : "json"
            let file = directory.appendingPathComponent("\(position).\(suffix)")
            try TunnelConfiguration.write(data, to: file)
            ruleSets[index]["path"] = file.path
        }
        route["rule_set"] = ruleSets
        json["route"] = route
        return try JSONSerialization.data(withJSONObject: json)
    }

    private static func decodeConfiguration(_ configuration: Data) throws -> [String: Any] {
        guard let json = try JSONSerialization.jsonObject(with: configuration) as? [String: Any] else {
            throw LaunchError.invalidConfiguration
        }
        return json
    }

    private enum LaunchError: LocalizedError {
        case invalidConfiguration

        var errorDescription: String? { "The system extension received an invalid VPN configuration." }
    }
}
#endif
