import Combine
import Foundation
import Libbox

@MainActor
final class ProxyStore: ObservableObject {
    @Published private(set) var state = ProductState()
    @Published private(set) var missingPasswordIDs: Set<UUID> = []
    @Published var error: String?

    private var root: URL?

    var profile: ConnectionProfile? { state.profile }
    var hasConfiguration: Bool { root != nil && (profile?.rawFile != nil || !state.nodes.isEmpty) }
    var activeProfileSubtitle: String {
        guard state.profiles.count > 1, let name = profile?.name else { return "" }
        return String(localized: "方案 · \(name)")
    }

    func load() {
        guard root == nil else { return }
        do {
            let directory = try TunnelConfiguration.directory()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let model = directory.appendingPathComponent("profiles.json")
            if FileManager.default.fileExists(atPath: model.path) {
                state = try JSONDecoder().decode(ProductState.self, from: Data(contentsOf: model))
            }
            root = directory
            if !state.didMigrate { try migrateValidationProfile() }
            missingPasswordIDs = computeMissingPasswordNodeIDs(for: state.nodes)
        } catch {
            root = nil
            self.error = error.localizedDescription
        }
    }

    func updateProfile(_ profile: ConnectionProfile) throws {
        var updated = state
        if let index = updated.profiles.firstIndex(where: { $0.id == profile.id }) {
            updated.profiles[index] = profile
        } else {
            updated.profiles.append(profile)
            updated.selectedProfile = profile.id
        }
        if profile.rawFile == nil {
            try ProductConfig.validateDNS(profile)
            let available = Set(state.ruleSets.map(\.tag)).union([ProductConfig.chinaTag])
            for rule in profile.rules { _ = try rule.compile(availableRuleSets: available) }
            if !updated.nodes.isEmpty { try Self.validate(compile(profile, using: updated)) }
        }
        try commit(updated)
    }

    func selectProfile(_ id: UUID) throws {
        guard state.profiles.contains(where: { $0.id == id }) else { return }
        var updated = state
        updated.selectedProfile = id
        try commit(updated)
    }

    func deleteProfile(_ id: UUID) throws {
        guard state.profiles.count > 1, let profile = state.profiles.first(where: { $0.id == id }) else { return }
        var updated = state
        updated.profiles.removeAll { $0.id == id }
        if updated.selectedProfile == id { updated.selectedProfile = updated.profiles.first?.id }
        try commit(updated)
        if let rawFile = profile.rawFile { removeFile(rawFile) }
    }

    func saveNode(_ item: NodeImport) throws {
        try item.node.validate(password: item.password)
        var updated = state
        let previous = updated.nodes.first(where: { $0.id == item.id })
        if let index = updated.nodes.firstIndex(where: { $0.id == item.id }),
           let previous, try password(for: previous) == item.password {
            var node = item.node
            node.credentialID = previous.credentialID
            updated.nodes[index] = node
            try commit(updated)
            return
        }
        var node = item.node
        node.credentialID = UUID()
        if let index = updated.nodes.firstIndex(where: { $0.id == item.id }) {
            updated.nodes[index] = node
        } else {
            updated.nodes.append(node)
        }
        try commit(updated, adding: [(node.credentialID, item.password)])
        if let previous { ProductKeychain.remove(previous.credentialID) }
    }

    func importNodes(_ items: [NodeImport], subscription: Subscription? = nil, source: String? = nil) throws {
        var updated = state
        var secrets: [(UUID, String)] = []
        var obsolete: Set<UUID> = []
        var candidates = try state.nodes.map { (node: $0, password: try password(for: $0)) }
        var present = Set<UUID>()
        for item in items {
            try item.node.validate(password: item.password)
            let matches = candidates.indices.filter { index in
                let node = candidates[index].node
                return node.host.caseInsensitiveCompare(item.node.host) == .orderedSame
                    && node.port == item.node.port && node.method == item.node.method
            }
            if let existing = matches.first(where: { candidates[$0].password == item.password }) {
                present.insert(candidates[existing].node.id)
                continue
            }
            if matches.count == 1, let index = matches.first, candidates[index].password == nil,
               candidates[index].node.subscriptionID == subscription?.id {
                var node = candidates[index].node
                node.credentialID = UUID()
                updated.nodes[index] = node
                candidates[index] = (node, item.password)
                secrets.append((node.credentialID, item.password))
                present.insert(node.id)
                continue
            }
            var node = item.node
            node.subscriptionID = subscription?.id
            secrets.append((node.credentialID, item.password))
            updated.nodes.append(node)
            candidates.append((node, item.password))
            present.insert(node.id)
        }
        if var subscription {
            subscription.updatedAt = Date()
            if let index = updated.subscriptions.firstIndex(where: { $0.id == subscription.id }) {
                updated.subscriptions[index] = subscription
                updated.nodes.removeAll {
                    let shouldRemove = $0.subscriptionID == subscription.id && !present.contains($0.id)
                    if shouldRemove { obsolete.insert($0.credentialID) }
                    return shouldRemove
                }
            } else if let source {
                updated.subscriptions.append(subscription)
                secrets.append((subscription.id, source))
            }
        }
        try commit(updated, adding: secrets)
        obsolete.forEach(ProductKeychain.remove)
    }

    func password(for node: ProxyNode) throws -> String? { try ProductKeychain.readIfPresent(node.credentialID) }

    func missingPasswordNodeIDs() -> Set<UUID> {
        let missing = computeMissingPasswordNodeIDs(for: state.nodes)
        if missingPasswordIDs != missing {
            missingPasswordIDs = missing
        }
        return missing
    }

    private func computeMissingPasswordNodeIDs(for nodes: [ProxyNode]) -> Set<UUID> {
        var missing: Set<UUID> = []
        for node in nodes {
            do {
                if try password(for: node) == nil {
                    missing.insert(node.id)
                }
            } catch {
                continue
            }
        }
        return missing
    }

    func exportNodeLink(_ node: ProxyNode) throws -> String {
        guard let password = try password(for: node) else { throw ProductError.missingNodePassword(node.name) }
        return try node.shareLink(password: password)
    }

    func deleteNode(_ node: ProxyNode) throws {
        var updated = state
        updated.nodes.removeAll { $0.id == node.id }
        try commit(updated)
        ProductKeychain.remove(node.credentialID)
    }

    func favorite(_ node: ProxyNode) throws {
        guard let index = state.nodes.firstIndex(where: { $0.id == node.id }) else { return }
        var updated = state
        updated.nodes[index].favorite.toggle()
        try commit(updated)
    }

    func subscriptionPreview(_ text: String) async throws -> [NodeImport] {
        let data = try await download(text, limit: 1_000_000)
        guard let body = String(data: data, encoding: .utf8) else { throw ProductError.invalidNode }
        return try NodeImport.parse(body)
    }

    func refreshSubscription(_ subscription: Subscription) async throws {
        guard let source = try ProductKeychain.readIfPresent(subscription.id) else {
            throw ProductError.missingSubscriptionAddress
        }
        let items = try await subscriptionPreview(source)
        try importNodes(items, subscription: subscription)
    }

    func removeSubscription(_ subscription: Subscription) throws {
        var updated = state
        updated.subscriptions.removeAll { $0.id == subscription.id }
        // Keep downloaded nodes as editable local entries.
        for index in updated.nodes.indices where updated.nodes[index].subscriptionID == subscription.id {
            updated.nodes[index].subscriptionID = nil
        }
        try commit(updated)
        ProductKeychain.remove(subscription.id)
    }

    func importRaw(_ url: URL) throws {
        let data = try readImport(url)
        let raw = try saveRaw(data, name: url.deletingPathExtension().lastPathComponent)
        do { try updateProfile(raw) }
        catch {
            if let file = raw.rawFile { removeFile(file) }
            throw error
        }
    }

    func exportProfile(_ profile: ConnectionProfile) throws -> Data {
        guard profile.rawFile == nil else { throw ProductError.invalidConfiguration }
        let directory = try directory()
        let tags = Set(profile.rules.flatMap { $0.conditions.filter { $0.kind == .rule_set }.map(\.value) })
        let ruleSets = try state.ruleSets.filter { tags.contains($0.tag) }.map { item in
            var description = item
            description.sourceURL = nil
            return ProfileBackup.RuleFile(spec: description,
                                          data: try Data(contentsOf: directory.appendingPathComponent(item.fileName)))
        }
        var snapshot = profile
        snapshot.selectedNode = nil
        let backup = ProfileBackup(profile: snapshot, ruleSets: ruleSets)
        return try JSONEncoder().encode(backup)
    }

    func importProfile(_ url: URL) throws {
        let backup = try JSONDecoder().decode(ProfileBackup.self, from: readImport(url))
        guard backup.version == 1, backup.profile.rawFile == nil, backup.ruleSets.count <= 50,
              Set(backup.ruleSets.map { $0.spec.tag }).count == backup.ruleSets.count else {
            throw ProductError.invalidConfiguration
        }
        var updated = state
        var profile = backup.profile
        profile.id = UUID()
        profile.selectedNode = nil

        var copied: [URL] = []
        var tagMapping = [String: String]()
        do {
            for file in backup.ruleSets {
                let set = ImportedRuleSet(name: file.spec.name, binary: file.spec.binary)
                let target = try directory().appendingPathComponent(set.fileName)
                try TunnelConfiguration.write(file.data, to: target)
                copied.append(target)
                try Self.validateRuleSet(target, binary: set.binary)
                tagMapping[file.spec.tag] = set.tag
                updated.ruleSets.append(set)
            }
            let tags = Set(updated.ruleSets.map(\.tag)).union([ProductConfig.chinaTag])
            for rule in profile.rules.indices {
                for condition in profile.rules[rule].conditions.indices {
                    let value = profile.rules[rule].conditions[condition]
                    if value.kind == .rule_set, let tag = tagMapping[value.value] {
                        profile.rules[rule].conditions[condition].value = tag
                    }
                }
                _ = try profile.rules[rule].compile(availableRuleSets: tags)
            }
            try ProductConfig.validateDNS(profile)
            if !updated.nodes.isEmpty {
                try Self.validate(compile(profile, using: updated))
            }
            updated.profiles.append(profile)
            updated.selectedProfile = profile.id
            try commit(updated)
        } catch {
            for file in copied { try? FileManager.default.removeItem(at: file) }
            throw error
        }
    }

    private struct ProfileBackup: Codable {
        struct RuleFile: Codable {
            let spec: ImportedRuleSet
            let data: Data
        }
        var version = 1
        var profile: ConnectionProfile
        var ruleSets: [RuleFile]
    }

    func copyShadowsocksNodes(from profile: ConnectionProfile) throws {
        guard let source = profile.rawFile else { return }
        let data = try Data(contentsOf: directory().appendingPathComponent(source))
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let outbounds = json["outbounds"] as? [[String: Any]] else { throw ProductError.invalidConfiguration }
        let items = outbounds.compactMap(Self.plainShadowsocks)
        guard !items.isEmpty else { throw ProductError.invalidNode }
        try importNodes(items)
        if let managed = state.profiles.first(where: { $0.rawFile == nil }) {
            try selectProfile(managed.id)
        } else {
            try updateProfile(ConnectionProfile(name: ConnectionProfile.defaultName))
        }
    }

    private static func plainShadowsocks(_ outbound: [String: Any]) -> NodeImport? {
        guard outbound["type"] as? String == "shadowsocks",
              let host = outbound["server"] as? String, let rawPort = outbound["server_port"] as? Int,
              let port = UInt16(exactly: rawPort), let method = outbound["method"] as? String,
              let password = outbound["password"] as? String,
              outbound["plugin"] == nil, outbound["detour"] == nil else { return nil }
        let name = (outbound["tag"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? String(localized: "原有节点")
        let node = ProxyNode(name: name, host: host, port: port, method: method)
        guard (try? node.validate(password: password)) != nil else { return nil }
        return NodeImport(node: node, password: password)
    }

    func updateGeoIP() async throws {
        let china = try await download(GeoIPData.source, limit: 1_000_000)
        let complement = try await Task.detached(priority: .utility) {
            try GeoIPData.complement(of: china)
        }.value
        let directory = try directory()
        let revision = UUID()
        let pair = directory.appendingPathComponent("geoip-\(revision)", isDirectory: true)
        try FileManager.default.createDirectory(at: pair, withIntermediateDirectories: false)
        do {
            for (name, data) in [("geoip-cn", china), ("geoip-other", complement)] {
                let file = pair.appendingPathComponent("\(name).srs")
                try TunnelConfiguration.write(data, to: file)
                try Self.validateRuleSet(file, binary: true)
            }
            var updated = state
            updated.geoIPRevision = revision
            updated.geoIPUpdatedAt = Date()
            try commit(updated)
        } catch {
            try? FileManager.default.removeItem(at: pair)
            throw error
        }
    }

    func importRuleSet(_ url: URL) throws {
        let binary = url.pathExtension.lowercased() == "srs"
        guard binary || url.pathExtension.lowercased() == "json" else { throw ProductError.invalidRuleSet }
        try installRuleSet(readImport(url), as: ImportedRuleSet(name: url.deletingPathExtension().lastPathComponent,
                                                               binary: binary))
    }

    func importRemoteRuleSet(_ text: String) async throws {
        guard let url = URL(string: text), ["srs", "json"].contains(url.pathExtension.lowercased()),
              url.user == nil, url.password == nil, url.query == nil else {
            throw ProductError.invalidLink
        }
        let item = ImportedRuleSet(name: url.deletingPathExtension().lastPathComponent,
                                   binary: url.pathExtension.lowercased() == "srs", sourceURL: url)
        let data = try await download(text, limit: 8_000_000)
        try installRuleSet(data, as: item)
    }

    func refreshRuleSet(_ item: ImportedRuleSet) async throws {
        guard let url = item.sourceURL else { return }
        let data = try await download(url.absoluteString, limit: 8_000_000)
        guard state.ruleSets.contains(where: { $0.id == item.id }) else { return }
        try installRuleSet(data, as: item)
    }

    func deleteRuleSet(_ item: ImportedRuleSet) throws {
        guard !state.profiles.contains(where: { profile in
            profile.rules.contains { rule in
                rule.conditions.contains { $0.kind == .rule_set && $0.value == item.tag }
            }
        }) else { throw ProductError.invalidRule }
        var updated = state
        updated.ruleSets.removeAll { $0.id == item.id }
        try commit(updated)
        removeFile(item.fileName)
    }

    func prepare(_ profile: ConnectionProfile) throws -> Data {
        let data: Data
        if let rawFile = profile.rawFile {
            data = try Data(contentsOf: directory().appendingPathComponent(rawFile))
        } else {
            data = try compile(profile, using: state)
        }
        try Self.validate(data)
        return data
    }

    private func directory() throws -> URL {
        guard let root else { throw TunnelConfiguration.ConfigurationError.missingAppGroup }
        return root
    }

    private func commit(_ updated: ProductState, adding secrets: [(UUID, String)] = []) throws {
        var added: [UUID] = []
        do {
            for (id, value) in secrets {
                try ProductKeychain.add(value, id: id)
                added.append(id)
            }
            let file = try directory().appendingPathComponent("profiles.json")
            try TunnelConfiguration.write(JSONEncoder().encode(updated), to: file)
            state = updated
            let missing = computeMissingPasswordNodeIDs(for: updated.nodes)
            if missingPasswordIDs != missing {
                missingPasswordIDs = missing
            }
        } catch {
            added.forEach(ProductKeychain.remove)
            throw error
        }
    }

    private func removeFile(_ file: String) {
        if let url = try? directory().appendingPathComponent(file) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func compile(_ profile: ConnectionProfile, using model: ProductState) throws -> Data {
        let dir = try directory()
        let candidates = try model.nodes.compactMap { node -> (node: ProxyNode, password: String)? in
            guard let password = try password(for: node) else { return nil }
            return (node, password)
        }
        let passwords = Dictionary(uniqueKeysWithValues: candidates.map { ($0.node.id, $0.password) })
        if profile.selection == .manual,
           let selected = model.nodes.first(where: { $0.id == profile.selectedNode }) ?? model.nodes.first,
           passwords[selected.id] == nil {
            throw ProductError.missingNodePassword(selected.name)
        }
        if candidates.isEmpty && !model.nodes.isEmpty { throw ProductError.missingNodePasswords }
        return try ProductConfig.compile(profile: profile, nodes: candidates.map(\.node), passwords: passwords,
                                         ruleSets: model.ruleSets, directory: dir,
                                         chinaData: countryRule("geoip-cn", revision: model.geoIPRevision),
                                         otherData: countryRule("geoip-other", revision: model.geoIPRevision))
    }

    private func countryRule(_ name: String, revision: UUID?) throws -> URL? {
        if let revision {
            let pair = try directory().appendingPathComponent("geoip-\(revision)", isDirectory: true)
            let china = pair.appendingPathComponent("geoip-cn.srs")
            let other = pair.appendingPathComponent("geoip-other.srs")
            if FileManager.default.fileExists(atPath: china.path), FileManager.default.fileExists(atPath: other.path) {
                return pair.appendingPathComponent("\(name).srs")
            }
        }
        guard let bundled = Bundle.main.url(forResource: name, withExtension: "srs") else { return nil }
        let data = try Data(contentsOf: bundled)
        let path = try directory().appendingPathComponent("bundled-\(name).srs")
        if (try? Data(contentsOf: path)) != data { try TunnelConfiguration.write(data, to: path) }
        return path
    }

    private func readImport(_ url: URL) throws -> Data {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= 8_000_000 else { throw ProductError.transferFailed }
        return try Data(contentsOf: url)
    }

    private func download(_ text: String, limit: Int) async throws -> Data {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)), url.scheme == "https",
              url.host != nil, url.user == nil, url.password == nil else { throw ProductError.invalidLink }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 30
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        do {
            let (bytes, response) = try await session.bytes(from: url)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  http.url?.scheme == "https", response.expectedContentLength <= limit
            else { throw ProductError.transferFailed }
            var data = Data()
            for try await byte in bytes {
                guard data.count < limit else { throw ProductError.transferFailed }
                data.append(byte)
            }
            return data
        } catch {
            throw ProductError.transferFailed
        }
    }

    private func installRuleSet(_ data: Data, as item: ImportedRuleSet) throws {
        if item.binary {
            guard data.count > 4, data.starts(with: [0x53, 0x52, 0x53]) else { throw ProductError.invalidRuleSet }
        } else {
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  json["version"] is Int, let rules = json["rules"] as? [[String: Any]], !rules.isEmpty else {
                throw ProductError.invalidRuleSet
            }
        }
        let temporary = try directory().appendingPathComponent("\(UUID()).\(item.binary ? "srs" : "json")")
        try TunnelConfiguration.write(data, to: temporary)
        defer { try? FileManager.default.removeItem(at: temporary) }
        try Self.validateRuleSet(temporary, binary: item.binary)

        let target = try directory().appendingPathComponent(item.fileName)
        let newEntry = !state.ruleSets.contains(where: { $0.id == item.id })
        try TunnelConfiguration.write(data, to: target)
        if newEntry {
            var updated = state
            updated.ruleSets.append(item)
            do { try commit(updated) }
            catch {
                try? FileManager.default.removeItem(at: target)
                throw error
            }
        }
    }

    private static func validateRuleSet(_ url: URL, binary: Bool) throws {
        let check: [String: Any] = [
            "outbounds": [["type": "direct", "tag": "direct"]],
            "route": ["rule_set": [["type": "local", "tag": "check",
                                    "format": binary ? "binary" : "source", "path": url.path]]]
        ]
        do { try Self.validate(JSONSerialization.data(withJSONObject: check)) }
        catch { throw ProductError.invalidRuleSet }
    }

    private static func validate(_ data: Data) throws {
        guard let text = String(data: data, encoding: .utf8) else { throw ProductError.invalidConfiguration }
        var nativeError: NSError?
        LibboxCheckConfig(text, &nativeError)
        guard nativeError == nil else { throw ProductError.invalidConfiguration }
    }

    private func saveRaw(_ data: Data, name: String) throws -> ConnectionProfile {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let inbounds = json["inbounds"] as? [[String: Any]],
              inbounds.contains(where: { $0["type"] as? String == "tun" }) else {
            throw TunnelConfiguration.ConfigurationError.missingTunnelInbound
        }
        try Self.validate(data)
        let file = "raw-\(UUID()).json"
        try TunnelConfiguration.write(data, to: directory().appendingPathComponent(file))
        return ConnectionProfile(name: name, rawFile: file)
    }

    private func migrateValidationProfile() throws {
        var updated = state
        updated.didMigrate = true
        let source = try TunnelConfiguration.configurationURL()
        guard FileManager.default.fileExists(atPath: source.path) else { try commit(updated); return }
        let data = try Data(contentsOf: source)
        if let item = Self.validationNode(data) {
            updated.nodes.append(item.node)
            updated.profiles[0].selectedNode = item.id
            updated.selectedProfile = updated.profiles[0].id
            try commit(updated, adding: [(item.node.credentialID, item.password)])
        } else {
            // Preserve every field in configurations outside the validation profile template.
            let raw = try saveRaw(data, name: String(localized: "原有 sing-box 配置"))
            updated.profiles.append(raw)
            updated.selectedProfile = raw.id
            do { try commit(updated) }
            catch {
                if let file = raw.rawFile { removeFile(file) }
                throw error
            }
        }
    }

    private static func validationNode(_ data: Data) -> NodeImport? {
        guard let source = String(data: data, encoding: .utf8),
              (try? TunnelConfiguration.applyingDefaultProxyDNS(to: source)) != nil,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              Set(json.keys).isSubset(of: ["log", "dns", "inbounds", "outbounds", "route"]),
              let inbounds = json["inbounds"] as? [[String: Any]], let inbound = inbounds.first,
              Set(inbound.keys).isSubset(of: ["type", "tag", "address", "auto_route"]),
              let dns = json["dns"] as? [String: Any], Set(dns.keys).isSubset(of: ["servers", "final", "rules"]),
              let route = json["route"] as? [String: Any],
              Set(route.keys).isSubset(of: ["rules", "final"]),
              (route["rules"] as? [[String: Any]] ?? []).allSatisfy({
                  Set($0.keys).isSubset(of: ["action", "protocol"])
              }),
              let outbounds = json["outbounds"] as? [[String: Any]],
              outbounds.allSatisfy({ ["direct", "shadowsocks"].contains($0["type"] as? String ?? "") }),
              outbounds.filter({ $0["type"] as? String == "shadowsocks" }).count == 1,
              let node = outbounds.first(where: { $0["type"] as? String == "shadowsocks" }),
              Set(node.keys).isSubset(of: ["type", "tag", "server", "server_port", "method", "password"]),
              let host = node["server"] as? String, let rawPort = node["server_port"] as? Int,
              let port = UInt16(exactly: rawPort), let method = node["method"] as? String,
              let password = node["password"] as? String else { return nil }

        let imported = ProxyNode(name: String(localized: "原有节点"), host: host, port: port, method: method)
        guard (try? imported.validate(password: password)) != nil else { return nil }
        return NodeImport(node: imported, password: password)
    }
}
