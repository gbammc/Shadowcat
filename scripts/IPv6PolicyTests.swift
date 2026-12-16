import Foundation
import Libbox

@main
struct IPv6PolicyTests {
    typealias Object = [String: Any]

    static func main() throws {
        let node = ProxyNode(name: "Example", host: "node.example.org", port: 8388, method: "aes-256-gcm")
        let rule = RoutingRule(conditions: [RuleCondition(kind: .ip_cidr, value: "::/0")], action: .direct)
        var profile = ConnectionProfile(name: "Example", dnsURL: "https://dns.example.org/dns-query",
                                        selectedNode: node.id, rules: [rule])
        try checkMigration(profile)
        var count = 0
        for (policy, strategy) in [(IPv6Policy.disabled, "ipv4_only"), (.preferIPv4, "prefer_ipv4"),
                                   (.preferIPv6, "prefer_ipv6")] {
            profile.ipv6Policy = policy
            let data = try JSONEncoder().encode(profile)
            let restored = try JSONDecoder().decode(ConnectionProfile.self, from: data)
            precondition(restored == profile)
            for routing in RoutingMode.allCases {
                profile.routing = routing
                for dns in DNSMode.allCases {
                    profile.dns = dns
                    for selection in NodeSelection.allCases {
                        profile.selection = selection
                        try checkConfig(profile, node: node, strategy: strategy)
                        count += 1
                    }
                }
            }
        }
        print("Passed legacy profile migration, round trips and \(count) configurations with Libbox \(LibboxVersion()).")
    }

    static func checkMigration(_ profile: ConnectionProfile) throws {
        precondition(profile.ipv6Policy == .disabled)
        let state = ProductState(profiles: [profile], selectedProfile: profile.id)
        var legacy = try JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as! Object
        var profiles = legacy["profiles"] as! [Object]
        profiles[0].removeValue(forKey: "ipv6Policy")
        legacy["profiles"] = profiles
        let data = try JSONSerialization.data(withJSONObject: legacy)
        let restored = try JSONDecoder().decode(ProductState.self, from: data)
        precondition(restored == state, "Upgrading must keep rules, DNS, selection and profile IDs")
    }

    static func checkConfig(_ profile: ConnectionProfile, node: ProxyNode, strategy: String) throws {
        let resources = URL(fileURLWithPath: "Resources")
        let config = try ProductConfig.compile(
            profile: profile, nodes: [node], passwords: [node.id: "test"], ruleSets: [], directory: resources,
            chinaData: resources.appendingPathComponent("geoip-cn.srs"),
            otherData: resources.appendingPathComponent("geoip-other.srs")
        )
        var error: NSError?
        guard LibboxCheckConfig(String(decoding: config, as: UTF8.self), &error) else {
            throw error ?? ProductError.invalidConfiguration
        }

        let json = try JSONSerialization.jsonObject(with: config) as! Object
        let dns = json["dns"] as! Object
        let rules = dns["rules"] as! [Object]
        let servers = dns["servers"] as! [Object]
        let disabled = profile.ipv6Policy == .disabled
        precondition(dns["strategy"] as? String == strategy)
        let emptyAAAA = rules.firstIndex {
            $0["query_type"] as? [String] == ["AAAA"] && $0["action"] as? String == "predefined"
                && $0["rcode"] as? String == "NOERROR"
        }
        precondition(emptyAAAA == (disabled ? 0 : nil))
        let fakeIP = servers.first { $0["type"] as? String == "fakeip" }
        precondition((fakeIP != nil) == (profile.dns == .automatic || profile.dns == .fakeIP))
        if let fakeIP {
            precondition(fakeIP["inet4_range"] != nil && (fakeIP["inet6_range"] == nil) == disabled)
            let types = rules.first { $0["server"] as? String == "fakeip" && $0["query_type"] != nil }
            precondition(types?["query_type"] as? [String] == (disabled ? ["A"] : ["A", "AAAA"]))
        }

        let resolver = ["server": "local", "strategy": strategy]
        if profile.dns == .custom {
            let doh = servers.first { $0["type"] as? String == "https" }
            precondition(doh?["domain_resolver"] as? [String: String] == resolver)
        }
        let outbounds = json["outbounds"] as! [Object]
        for kind in ["direct", "shadowsocks"] {
            let outbound = outbounds.first { $0["type"] as? String == kind }
            precondition(outbound?["domain_resolver"] as? [String: String] == resolver)
        }
        let tun = (json["inbounds"] as! [Object])[0]
        precondition((tun["address"] as! [String]).contains { $0.contains(":") })
        let route = json["route"] as! Object
        precondition(route["default_domain_resolver"] as? [String: String] == resolver)
        let routes = route["rules"] as! [Object]
        let reject = routes.firstIndex { $0["ip_version"] as? Int == 6 }
        precondition((reject != nil) == disabled)
        if let reject {
            let hijack = routes.firstIndex { $0["action"] as? String == "hijack-dns" }!
            let custom = routes.firstIndex { $0["ip_cidr"] as? [String] == ["::/0"] }!
            precondition(hijack < reject && reject < custom)
            precondition(routes[reject]["action"] as? String == "reject" && routes[reject]["no_drop"] as? Bool == true)
        }
    }
}
