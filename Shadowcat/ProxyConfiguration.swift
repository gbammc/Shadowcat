import Foundation
import Network
import Security

struct ProxyNode: Codable, Identifiable, Equatable {
    var id = UUID()
    var credentialID = UUID()
    var name: String
    var host: String
    var port: UInt16
    var method: String
    var favorite = false
    var subscriptionID: UUID?

    static let methods = [
        "2022-blake3-aes-128-gcm", "2022-blake3-aes-256-gcm", "2022-blake3-chacha20-poly1305",
        "aes-128-gcm", "aes-192-gcm", "aes-256-gcm", "chacha20-ietf-poly1305", "xchacha20-ietf-poly1305"
    ]

    var tag: String { "node-\(id.uuidString)" }

    var endpoint: String {
        let address = host.contains(":") ? "[\(host)]" : host
        return "\(address):\(port)"
    }

    func validate(password: String) throws {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              Self.validHost(host), port > 0, Self.methods.contains(method), !password.isEmpty else {
            throw ProductError.invalidNode
        }
        if method.hasPrefix("2022-") {
            let bytes = method.contains("aes-128") ? 16 : 32
            guard password.split(separator: ":", omittingEmptySubsequences: false)
                .allSatisfy({ Data(base64Encoded: String($0))?.count == bytes }) else {
                throw ProductError.invalidNode
            }
        }
    }

    static func validHost(_ value: String) -> Bool {
        if IPv4Address(value) != nil || IPv6Address(value) != nil { return true }
        return !value.isEmpty && !value.contains(where: {
            $0.isWhitespace || ":/?#@[]".contains($0)
        })
    }

    func outbound(password: String, resolver: [String: String]) -> [String: Any] {
        ["type": "shadowsocks", "tag": tag, "server": host, "server_port": port,
         "method": method, "password": password, "domain_resolver": resolver]
    }

    func shareLink(password: String) throws -> String {
        try validate(password: password)
        var address = URLComponents()
        address.scheme = "ss"
        address.host = host.contains(":") ? "[\(host)]" : host
        address.port = Int(port)
        address.fragment = name
        if method.hasPrefix("2022-") {
            let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
            guard let encodedPassword = password.addingPercentEncoding(withAllowedCharacters: unreserved) else {
                throw ProductError.invalidNode
            }
            address.user = method
            address.percentEncodedPassword = encodedPassword
        } else {
            address.user = Data("\(method):\(password)".utf8).base64EncodedString()
                .replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_")
                .trimmingCharacters(in: CharacterSet(charactersIn: "="))
        }
        guard let link = address.string else { throw ProductError.invalidNode }
        return link
    }
}

struct NodeImport: Identifiable {
    var id: UUID { node.id }
    var node: ProxyNode
    var password: String

    static func parse(_ input: String) throws -> [Self] {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = (trimmed.contains("ss://") ? nil : decode64(trimmed)) ?? trimmed
        let entries = text.split(whereSeparator: \.isNewline).map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }.filter { !$0.isEmpty && !$0.hasPrefix("#") }
        guard !entries.isEmpty, entries.count <= 500 else { throw ProductError.invalidNode }
        return try entries.map(parseLink)
    }

    static func parseLink(_ link: String) throws -> Self {
        guard link.hasPrefix("ss://") else { throw ProductError.invalidNode }
        let parts = link.dropFirst(5).split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
        let name = parts.count > 1 ? parts[1].removingPercentEncoding : nil
        var authority = String(parts[0])
        if !authority.contains("@") {
            guard let decoded = decode64(authority), decoded.contains("@") else {
                throw ProductError.invalidNode
            }
            authority = decoded
        }
        guard let separator = authority.lastIndex(of: "@") else { throw ProductError.invalidNode }
        let encodedUser = String(authority[..<separator])
        guard let user = encodedUser.removingPercentEncoding else { throw ProductError.invalidNode }

        let address = String(authority[authority.index(after: separator)...])
        guard let url = URLComponents(string: "ss://\(address)"), url.queryItems?.isEmpty != false,
              url.path.isEmpty || url.path == "/", let rawHost = url.host,
              let port = url.port.flatMap(UInt16.init(exactly:)) else {
            throw ProductError.invalidNode
        }
        let authentication = user.contains(":") ? user : decode64(user) ?? ""
        let credentials = authentication.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        guard credentials.count == 2 else { throw ProductError.invalidNode }

        let host = rawHost.hasPrefix("[") && rawHost.hasSuffix("]")
            ? String(rawHost.dropFirst().dropLast()) : rawHost
        let node = ProxyNode(name: name.flatMap { $0.isEmpty ? nil : $0 } ?? host,
                             host: host, port: port, method: String(credentials[0]))
        let password = String(credentials[1])
        try node.validate(password: password)
        return Self(node: node, password: password)
    }

    private static func decode64(_ text: String) -> String? {
        var base64 = text.filter { !$0.isWhitespace }
            .replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        return Data(base64Encoded: base64).flatMap { String(data: $0, encoding: .utf8) }
    }
}

enum RoutingMode: String, Codable, CaseIterable { case smart, global }
enum DNSMode: String, Codable, CaseIterable { case automatic, fakeIP, realIP, custom }
enum NodeSelection: String, Codable, CaseIterable { case manual, latency }
enum RuleAction: String, Codable, CaseIterable { case proxy, direct, reject }
enum RuleOperator: String, Codable, CaseIterable { case all, any }

enum IPv6Policy: String, Codable, CaseIterable {
    case disabled = "ipv4_only"
    case preferIPv4 = "prefer_ipv4"
    case preferIPv6 = "prefer_ipv6"

    fileprivate var localResolver: [String: String] {
        ["server": "local", "strategy": rawValue]
    }
}

struct RuleCondition: Codable, Identifiable, Equatable {
    enum Kind: String, Codable, CaseIterable {
        case domain, domain_suffix, domain_keyword, domain_regex, ip_cidr, port, network, `protocol`, rule_set
    }

    var id = UUID()
    var kind: Kind = .domain_suffix
    var value = ""

    func compile(availableRuleSets: Set<String>) throws -> [String: Any] {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw ProductError.invalidRule }
        switch kind {
        case .port:
            let range = text.split(separator: ":", omittingEmptySubsequences: false)
            if let port = UInt16(text), port > 0 { return ["port": [port]] }
            guard range.count == 2, let start = UInt16(range[0]), let end = UInt16(range[1]),
                  start > 0, start <= end else { throw ProductError.invalidRule }
            return ["port_range": ["\(start):\(end)"]]
        case .ip_cidr:
            let parts = text.split(separator: "/", omittingEmptySubsequences: false)
            let host = String(parts[0])
            let limit = IPv4Address(host) != nil ? 32 : (IPv6Address(host) != nil ? 128 : 0)
            guard limit > 0, parts.count == 1 || (parts.count == 2
                && (Int(parts[1]).map { (0...limit).contains($0) } ?? false)) else {
                throw ProductError.invalidRule
            }
            return [kind.rawValue: [text]]
        case .network:
            guard ["tcp", "udp"].contains(text.lowercased()) else { throw ProductError.invalidRule }
            return [kind.rawValue: [text.lowercased()]]
        case .protocol:
            guard ["http", "tls", "quic", "stun", "bittorrent", "ssh", "rdp", "dtls"].contains(text.lowercased())
            else { throw ProductError.invalidRule }
            return [kind.rawValue: [text.lowercased()]]
        case .rule_set:
            guard availableRuleSets.contains(text) else { throw ProductError.invalidRule }
            return [kind.rawValue: [text]]
        case .domain_regex:
            guard (try? NSRegularExpression(pattern: text)) != nil else { throw ProductError.invalidRule }
            return [kind.rawValue: [text]]
        case .domain, .domain_suffix, .domain_keyword:
            guard !text.contains(where: { $0.isWhitespace || "/:@*".contains($0) }) else {
                throw ProductError.invalidRule
            }
            return [kind.rawValue: [text.lowercased()]]
        }
    }
}

struct RoutingRule: Codable, Identifiable, Equatable {
    var id = UUID()
    var name = ""
    var enabled = true
    var match: RuleOperator = .all
    var conditions = [RuleCondition()]
    var action: RuleAction = .proxy

    func compile(availableRuleSets: Set<String>) throws -> [String: Any] {
        guard !conditions.isEmpty else { throw ProductError.invalidRule }
        let terms = try conditions.map { try $0.compile(availableRuleSets: availableRuleSets) }
        var rule = terms.count == 1 ? terms[0] : [
            "type": "logical", "mode": match == .all ? "and" : "or", "rules": terms
        ]
        if action == .reject {
            rule["action"] = "reject"
        } else {
            rule["action"] = "route"
            rule["outbound"] = action == .direct ? "direct" : "proxy"
        }
        return rule
    }
}

struct ImportedRuleSet: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var binary: Bool
    var sourceURL: URL?
    var tag: String { "set-\(id.uuidString)" }
    var fileName: String { "\(tag).\(binary ? "srs" : "json")" }
}

struct Subscription: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var updatedAt: Date
}

struct ConnectionProfile: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var rawFile: String?
    var routing: RoutingMode = .smart
    var dns: DNSMode = .automatic
    var dnsURL = ""
    var ipv6Policy: IPv6Policy = .disabled
    var selectedNode: UUID?
    var selection: NodeSelection = .manual
    var rules: [RoutingRule] = []
}

private extension KeyedDecodingContainer {
    func decode(_ type: IPv6Policy.Type, forKey key: Key) throws -> IPv6Policy {
        try decodeIfPresent(type, forKey: key) ?? .disabled
    }
}

struct ProxyDomain: Equatable, Hashable, Sendable {
    let host: String
    let registrableSuffix: String

    var hasDistinctRegistrableSuffix: Bool {
        host != registrableSuffix
    }

    private static let excludedTLDs: Set<String> = [
        "localhost", "local", "lan", "internal", "arpa", "db", "srs", "json", "txt", "log", "plist", "go", "swift"
    ]

    private static let multiPartTLDs: Set<String> = [
        "com.cn", "net.cn", "org.cn", "gov.cn", "edu.cn", "ac.cn",
        "com.hk", "org.hk", "edu.hk", "gov.hk", "idv.hk",
        "com.tw", "org.tw", "net.tw", "edu.tw", "gov.tw", "idv.tw",
        "co.uk", "org.uk", "me.uk", "ac.uk", "gov.uk",
        "co.jp", "ne.jp", "or.jp", "ac.jp", "go.jp", "gr.jp", "ed.jp", "lg.jp",
        "co.kr", "or.kr", "ne.kr", "go.kr", "ac.kr",
        "com.au", "net.au", "org.au", "edu.au", "gov.au",
        "co.nz", "org.nz", "net.nz", "govt.nz", "ac.nz",
        "com.sg", "org.sg", "edu.sg", "gov.sg", "net.sg",
        "com.my", "net.my", "org.my", "edu.my", "gov.my",
        "co.id", "or.id", "ac.id", "go.id", "web.id",
        "co.th", "in.th", "or.th", "ac.th", "go.th",
        "com.vn", "net.vn", "org.vn", "edu.vn", "gov.vn",
        "com.ph", "net.ph", "org.ph", "edu.ph", "gov.ph",
        "co.in", "net.in", "org.in", "ac.in", "edu.in", "gov.in",
        "com.br", "net.br", "org.br", "edu.br", "gov.br",
        "com.mx", "org.mx", "gob.mx", "edu.mx",
        "com.ar", "org.ar", "gob.ar",
        "co.za", "org.za", "gov.za", "ac.za",
        "co.il", "org.il", "ac.il", "gov.il",
        "com.tr", "org.tr", "gov.tr", "edu.tr",
        "com.ru", "org.ru", "net.ru", "com.ua", "org.ua", "net.ua"
    ]

    private static let multiTenantSuffixes: Set<String> = [
        "github.io", "gitlab.io", "vercel.app", "now.sh", "pages.dev", "workers.dev",
        "r2.dev", "netlify.app", "fly.dev", "onrender.com", "railway.app", "herokuapp.com",
        "appspot.com", "web.app", "firebaseapp.com", "cloudfunctions.net", "run.app",
        "cloudfront.net", "amazonaws.com", "azurewebsites.net", "azureedge.net",
        "aliyuncs.com", "myqcloud.com", "fastly.net", "akamaized.net", "akamaihd.net"
    ]

    static func parse(_ raw: String) -> Self? {
        let trimSet = CharacterSet.whitespacesAndNewlines
            .union(CharacterSet(charactersIn: "()[]{}<>\"',;"))
        var trimmed = raw.trimmingCharacters(in: trimSet)
        guard !trimmed.isEmpty else { return nil }

        let candidate: String
        if trimmed.contains("://") {
            if trimmed.hasSuffix(":") { trimmed.removeLast() }
            guard let components = URLComponents(string: trimmed),
                  let urlHost = components.host else { return nil }
            candidate = urlHost
        } else {
            var slice = trimmed[...]
            if slice.hasPrefix("*.") {
                slice = slice.dropFirst(2)
            } else if slice.hasPrefix(".") {
                slice = slice.dropFirst()
            }
            if let stop = slice.firstIndex(where: { "/?#".contains($0) }) {
                slice = slice[..<stop]
            }
            if slice.hasSuffix(":"), !slice.contains("::") {
                slice = slice.dropLast()
            }
            guard !slice.hasPrefix("[") else { return nil }
            let parts = slice.split(separator: ":", omittingEmptySubsequences: false)
            if parts.count == 1 {
                candidate = String(parts[0])
            } else if parts.count == 2 {
                let portText = parts[1]
                if !portText.isEmpty {
                    guard let port = UInt16(portText), port > 0 else { return nil }
                }
                candidate = String(parts[0])
            } else {
                return nil
            }
        }

        var normalized = candidate.lowercased()
        while normalized.hasSuffix(".") { normalized.removeLast() }
        guard !normalized.isEmpty,
              normalized.utf8.count <= 253,
              !normalized.hasSuffix(".home.arpa"),
              IPv4Address(normalized) == nil,
              IPv6Address(normalized) == nil else {
            return nil
        }

        let labels = normalized.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard labels.count >= 2, labels.allSatisfy(Self.isValidLabel) else { return nil }

        let tld = labels[labels.count - 1]
        guard !excludedTLDs.contains(tld), Self.isValidTLD(tld) else { return nil }

        let lastTwo = "\(labels[labels.count - 2]).\(tld)"
        let suffix: String
        if multiPartTLDs.contains(lastTwo) {
            guard labels.count >= 3 else { return nil }
            suffix = labels.suffix(3).joined(separator: ".")
        } else if multiTenantSuffixes.contains(where: { normalized == $0 || normalized.hasSuffix(".\($0)") }) {
            suffix = normalized
        } else {
            suffix = lastTwo
        }
        return Self(host: normalized, registrableSuffix: suffix)
    }

    static func stripANSI(_ text: String) -> String {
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

    private static func isValidLabel(_ label: String) -> Bool {
        let bytes = Array(label.utf8)
        guard (1...63).contains(bytes.count),
              bytes.first != UInt8(ascii: "-"),
              bytes.last != UInt8(ascii: "-") else {
            return false
        }
        return bytes.allSatisfy { byte in
            (97...122).contains(byte) || (48...57).contains(byte) || byte == UInt8(ascii: "-")
        }
    }

    private static func isValidTLD(_ tld: String) -> Bool {
        if tld.hasPrefix("xn--") {
            return tld.utf8.count >= 5
        }
        return tld.utf8.count >= 2 && tld.utf8.allSatisfy { (97...122).contains($0) }
    }
}

enum ProxyRuleScope: Equatable, Sendable {
    case suffix
    case exact
}

enum DomainProxyCoverage: Equatable, Sendable {
    case notProxied
    case proxiedExact
    case proxiedSuffix
}

enum ProxyRuleMutation: Equatable {
    case unchanged(target: String)
    case updated(ConnectionProfile, target: String)
}

extension ConnectionProfile {
    func proxyCoverage(for domain: ProxyDomain) -> DomainProxyCoverage {
        for rule in rules where rule.enabled {
            if rule.action != .proxy && rule.mayMatch(host: domain.host) {
                return .notProxied
            }
            if rule.action == .proxy && rule.unconditionallyMatches(host: domain.host) {
                if rule.unconditionallyCoversSuffix(domain.registrableSuffix)
                    && !hasPrecedingNonProxyConflict(for: domain.registrableSuffix, before: rule.id) {
                    return .proxiedSuffix
                }
                return .proxiedExact
            }
        }
        return .notProxied
    }

    func addingProxyDomain(_ domain: ProxyDomain, scope: ProxyRuleScope = .suffix) -> ProxyRuleMutation {
        let targetKind: RuleCondition.Kind = scope == .suffix ? .domain_suffix : .domain
        let targetValue = scope == .suffix ? domain.registrableSuffix : domain.host
        let coverage = proxyCoverage(for: domain)
        if scope == .suffix && coverage == .proxiedSuffix {
            return .unchanged(target: targetValue)
        }
        if scope == .exact && coverage != .notProxied {
            return .unchanged(target: targetValue)
        }

        var updated = self
        let matchingIndices = updated.rules.indices.filter { index in
            let item = updated.rules[index]
            guard item.conditions.count == 1 else { return false }
            let cond = item.conditions[0]
            return cond.kind == targetKind
                && cond.value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == targetValue
        }

        let reconciled: RoutingRule
        if let firstIndex = matchingIndices.first {
            var existing = updated.rules[firstIndex]
            existing.enabled = true
            existing.action = .proxy
            if existing.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                existing.name = targetValue
            }
            for index in matchingIndices.reversed() {
                updated.rules.remove(at: index)
            }
            reconciled = existing
        } else {
            reconciled = RoutingRule(
                name: targetValue,
                enabled: true,
                match: .all,
                conditions: [RuleCondition(kind: targetKind, value: targetValue)],
                action: .proxy
            )
        }
        updated.rules.insert(reconciled, at: 0)
        return .updated(updated, target: targetValue)
    }

    private func hasPrecedingNonProxyConflict(for suffix: String, before ruleID: UUID) -> Bool {
        for rule in rules where rule.enabled {
            if rule.id == ruleID { return false }
            if rule.action != .proxy && rule.mayMatchAnyHost(inSuffix: suffix) { return true }
        }
        return false
    }
}

private extension RoutingRule {
    func unconditionallyMatches(host: String) -> Bool {
        guard !conditions.isEmpty else { return false }
        if conditions.count == 1 {
            return conditions[0].matchesExactOrSuffix(host: host)
        }
        return match == .any && conditions.contains { $0.matchesExactOrSuffix(host: host) }
    }

    func unconditionallyCoversSuffix(_ suffix: String) -> Bool {
        guard !conditions.isEmpty else { return false }
        if conditions.count == 1 {
            return conditions[0].coversSuffix(suffix)
        }
        return match == .any && conditions.contains { $0.coversSuffix(suffix) }
    }

    func mayMatch(host: String) -> Bool {
        guard !conditions.isEmpty else { return false }
        let checkCondition: (RuleCondition) -> Bool = { condition in
            let trimmed = condition.value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return false }
            switch condition.kind {
            case .domain, .domain_suffix:
                return condition.matchesExactOrSuffix(host: host)
            case .domain_keyword:
                return host.contains(trimmed.lowercased())
            case .domain_regex:
                return host.range(of: trimmed, options: .regularExpression) != nil
            case .ip_cidr, .port, .network, .protocol, .rule_set:
                return true
            }
        }
        return match == .all ? conditions.allSatisfy(checkCondition) : conditions.contains(where: checkCondition)
    }

    func mayMatchAnyHost(inSuffix suffix: String) -> Bool {
        guard !conditions.isEmpty else { return false }
        let checkCondition: (RuleCondition) -> Bool = { condition in
            let trimmed = condition.value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return false }
            switch condition.kind {
            case .domain:
                let raw = trimmed.lowercased()
                return raw == suffix || raw.hasSuffix(".\(suffix)")
            case .domain_suffix:
                let raw = trimmed.lowercased()
                let clean = raw.hasPrefix(".") ? String(raw.dropFirst()) : raw
                guard !clean.isEmpty else { return false }
                return suffix == clean || suffix.hasSuffix(".\(clean)") || clean.hasSuffix(".\(suffix)")
            case .domain_keyword, .domain_regex, .ip_cidr, .port, .network, .protocol, .rule_set:
                return true
            }
        }
        return match == .all ? conditions.allSatisfy(checkCondition) : conditions.contains(where: checkCondition)
    }
}

private extension RuleCondition {
    func matchesExactOrSuffix(host: String) -> Bool {
        let raw = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !raw.isEmpty else { return false }
        switch kind {
        case .domain:
            return host == raw
        case .domain_suffix:
            if raw.hasPrefix(".") {
                return host.hasSuffix(raw)
            }
            return host == raw || host.hasSuffix(".\(raw)")
        default:
            return false
        }
    }

    func coversSuffix(_ suffix: String) -> Bool {
        guard kind == .domain_suffix else { return false }
        let raw = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !raw.isEmpty, !raw.hasPrefix(".") else { return false }
        return suffix == raw || suffix.hasSuffix(".\(raw)")
    }
}

extension ConnectionProfile {
    static var defaultName: String { String(localized: "默认配置") }
}

struct ProductState: Codable, Equatable {
    var profiles = [ConnectionProfile(name: ConnectionProfile.defaultName)]
    var selectedProfile: UUID?
    var nodes: [ProxyNode] = []
    var ruleSets: [ImportedRuleSet] = []
    var subscriptions: [Subscription] = []
    var didMigrate = false
    var geoIPRevision: UUID?
    var geoIPUpdatedAt: Date?

    var profile: ConnectionProfile? {
        profiles.first(where: { $0.id == selectedProfile }) ?? profiles.first
    }
}

enum ProductError: LocalizedError {
    case invalidNode, invalidRule, invalidDNS, missingNode, missingRuleData
    case missingNodePassword(String), missingNodePasswords, missingSubscriptionAddress
    case invalidLink, invalidRuleSet, transferFailed, keychain(OSStatus), invalidConfiguration

    var errorDescription: String? {
        switch self {
        case .invalidNode: String(localized: "Shadowsocks 节点无效，请检查地址、端口、加密方式和密码。")
        case .invalidRule: String(localized: "规则条件无效，请检查值和关联的规则集。")
        case .invalidDNS: String(localized: "请输入有效的 HTTPS DNS 地址。")
        case .missingNode: String(localized: "请先添加并选择一个节点。")
        case .missingNodePassword(let name): String(localized: "此设备上找不到节点「\(name)」的密码。请重新导入节点，或编辑节点补填密码。")
        case .missingNodePasswords: String(localized: "此设备上的节点缺少密码。请重新导入节点，或编辑节点补填密码。")
        case .missingSubscriptionAddress: String(localized: "此设备上找不到订阅地址。请移除订阅后重新添加，已下载的节点会保留。")
        case .missingRuleData: String(localized: "缺少内置中国 IP 规则数据。")
        case .invalidLink: String(localized: "请输入有效的 HTTPS 链接。")
        case .invalidRuleSet: String(localized: "无法读取规则集，请使用 sing-box 的 SRS 或 JSON 格式。")
        case .transferFailed: String(localized: "下载失败，原有数据已保留。")
        case .keychain(let status): String(localized: "无法访问系统钥匙串（\(status)）。")
        case .invalidConfiguration: String(localized: "sing-box 配置无效。请检查配置语法、字段和文件引用。")
        }
    }
}

enum ProductConfig {
    static let chinaTag = "geoip-cn"
    static let otherTag = "geoip-other"
    static let manualProbeTag = "proxy-health"
    static let healthURL = "https://cp.cloudflare.com/generate_204"

    static func compile(profile: ConnectionProfile, nodes: [ProxyNode], passwords: [UUID: String],
                        ruleSets: [ImportedRuleSet], directory: URL, chinaData: URL?, otherData: URL?) throws -> Data {
        let selected = nodes.first(where: { $0.id == profile.selectedNode }) ?? nodes.first
        guard let selected else { throw ProductError.missingNode }
        let resolver = profile.ipv6Policy.localResolver
        let nodeOutbounds = try nodes.map { node in
            guard let password = passwords[node.id] else { throw ProductError.missingNode }
            try node.validate(password: password)
            return node.outbound(password: password, resolver: resolver)
        }
        var outbounds: [[String: Any]] = [["type": "direct", "tag": "direct", "domain_resolver": resolver]]
        outbounds += nodeOutbounds
        if profile.selection == .latency {
            outbounds.append(["type": "urltest", "tag": "proxy", "outbounds": nodes.map(\.tag),
                              "url": healthURL, "interval": "5m", "tolerance": 50])
        } else {
            outbounds.append(["type": "selector", "tag": "proxy", "outbounds": nodes.map(\.tag),
                              "default": selected.tag])
            outbounds.append(["type": "urltest", "tag": manualProbeTag, "outbounds": nodes.map(\.tag),
                              "url": healthURL, "interval": "5m"])
        }

        var sets = ruleSets.map {
            localSet($0.tag, directory.appendingPathComponent($0.fileName), binary: $0.binary)
        }
        let available = Set(ruleSets.map(\.tag)).union([chinaTag])
        let needsChina = profile.routing == .smart
            || profile.rules.contains { rule in
                rule.enabled && rule.conditions.contains { $0.kind == .rule_set && $0.value == chinaTag }
            }
        if needsChina {
            guard let chinaData, let otherData else { throw ProductError.missingRuleData }
            sets.append(localSet(chinaTag, chinaData, binary: true))
            sets.append(localSet(otherTag, otherData, binary: true))
        }

        var rules: [[String: Any]] = [
            ["action": "sniff"],
            ["protocol": "dns", "action": "hijack-dns"]
        ]
        if profile.ipv6Policy == .disabled {
            // Keep IPv6 routed into the TUN so cached and literal addresses cannot bypass the policy.
            rules.append(["ip_version": 6, "action": "reject", "no_drop": true])
        }
        rules += try profile.rules.filter(\.enabled).map { try $0.compile(availableRuleSets: available) }
        rules.append(["ip_is_private": true, "action": "route", "outbound": "direct"])
        if profile.routing == .smart {
            rules.append(["rule_set": [chinaTag], "action": "route", "outbound": "direct"])
        }

        let config: [String: Any] = [
            "log": ["level": "info"],
            "inbounds": [["type": "tun", "tag": "tun", "address": ["172.19.0.1/30", "fdfe:dcba:9876::1/126"],
                          "auto_route": true]],
            "dns": try dns(profile),
            "route": ["rules": rules, "rule_set": sets, "final": "proxy", "default_domain_resolver": resolver],
            "outbounds": outbounds,
            "experimental": ["cache_file": ["enabled": true, "path": "proxy-dns.db",
                                            "cache_id": profile.id.uuidString, "store_fakeip": true]]
        ]
        return try JSONSerialization.data(withJSONObject: config, options: [.sortedKeys])
    }

    private static func localSet(_ tag: String, _ url: URL, binary: Bool) -> [String: Any] {
        ["type": "local", "tag": tag, "format": binary ? "binary" : "source", "path": url.path]
    }

    static func validateDNS(_ profile: ConnectionProfile) throws {
        _ = try dns(profile)
    }

    private static func dns(_ profile: ConnectionProfile) throws -> [String: Any] {
        var servers: [[String: Any]] = [["type": "local", "tag": "local"]]
        var remote: [String: Any] = ["type": "https", "tag": "remote", "server": "1.1.1.1",
                                     "path": "/dns-query", "detour": "proxy"]
        if profile.dns == .custom {
            guard let url = URLComponents(string: profile.dnsURL), url.scheme == "https",
                  let host = url.host, ProxyNode.validHost(host), url.user == nil, url.password == nil,
                  url.query == nil, url.fragment == nil, url.port.map({ (1...65535).contains($0) }) ?? true else {
                throw ProductError.invalidDNS
            }
            remote["server"] = host
            remote["server_port"] = url.port ?? 443
            remote["path"] = url.percentEncodedPath.isEmpty ? "/dns-query" : url.percentEncodedPath
            remote["domain_resolver"] = profile.ipv6Policy.localResolver
        }
        servers.append(remote)
        let ipv4Only = profile.ipv6Policy == .disabled
        let fakeIP = profile.dns == .automatic || profile.dns == .fakeIP
        if fakeIP {
            var server = ["type": "fakeip", "tag": "fakeip", "inet4_range": "198.19.0.0/16"]
            if !ipv4Only { server["inet6_range"] = "fc00:200::/40" }
            servers.append(server)
        }
        var rules: [[String: Any]] = [
            ["domain_suffix": ["localhost", "local", "lan", "internal", "home.arpa"], "action": "route", "server": "local"],
            ["domain_regex": ["^[^.]+$"], "action": "route", "server": "local"]
        ]
        if ipv4Only {
            rules.insert(["query_type": ["AAAA"], "action": "predefined", "rcode": "NOERROR"], at: 0)
        }
        let addressQuery = ipv4Only ? ["A"] : ["A", "AAAA"]
        if profile.routing == .smart && profile.dns == .automatic {
            rules += [
                ["query_type": addressQuery, "action": "evaluate", "server": "local", "timeout": "850ms"],
                ["match_response": true, "rule_set": [otherTag], "action": "route", "server": "fakeip"],
                ["match_response": true, "rule_set": [chinaTag], "action": "respond"]
            ]
        }
        if fakeIP {
            rules.append(["query_type": addressQuery, "action": "route", "server": "fakeip"])
            // HTTPS/SVCB address hints can bypass the synthesized A/AAAA addresses.
            rules.append(["query_type": ["HTTPS", "SVCB"], "action": "predefined", "rcode": "NOERROR"])
        }
        return ["servers": servers, "rules": rules, "final": "remote",
                "strategy": profile.ipv6Policy.rawValue, "reverse_mapping": true]
    }
}

enum ProductKeychain {
    static func readIfPresent(_ id: UUID) throws -> String? {
        var query = identity(id)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw ProductError.keychain(status) }
        guard let data = result as? Data, let secret = String(data: data, encoding: .utf8) else {
            throw ProductError.keychain(errSecDecode)
        }
        return secret
    }

    static func add(_ secret: String, id: UUID) throws {
        var item = identity(id)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        item[kSecValueData as String] = Data(secret.utf8)
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw ProductError.keychain(status) }
    }

    static func remove(_ id: UUID) {
        SecItemDelete(identity(id) as CFDictionary)
    }

    private static func identity(_ id: UUID) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "me.alvinzhu.Shadowcat.proxy",
            kSecAttrAccount as String: id.uuidString
        ]
        #if os(macOS)
        query[kSecUseDataProtectionKeychain as String] = true
        #endif
        return query
    }
}
