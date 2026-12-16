import Network
import SwiftUI

#if os(macOS)
import AppKit
#else
import UIKit
#endif

enum ShadowcatTheme {
    static let proxy = adaptiveColor(
        light: (0.369, 0.220, 0.910),
        lightHighContrast: (0.271, 0.125, 0.784),
        dark: (0.663, 0.557, 1.000),
        darkHighContrast: (0.769, 0.690, 1.000)
    )

    static let proxyDeep = adaptiveColor(
        light: (0.275, 0.133, 0.659),
        lightHighContrast: (0.200, 0.086, 0.529),
        dark: (0.471, 0.322, 0.878),
        darkHighContrast: (0.588, 0.451, 0.961)
    )

    static let proxyFill = adaptiveColor(
        light: (0.369, 0.220, 0.910),
        lightHighContrast: (0.271, 0.125, 0.784),
        dark: (0.424, 0.271, 0.859),
        darkHighContrast: (0.369, 0.220, 0.810)
    )

    static let markChevron = adaptiveColor(
        light: (0.608, 0.333, 1.000),
        lightHighContrast: (0.482, 0.212, 0.898),
        dark: (0.715, 0.490, 1.000),
        darkHighContrast: (0.800, 0.620, 1.000)
    )

    static let markTail = adaptiveColor(
        light: (0.369, 0.200, 0.612),
        lightHighContrast: (0.286, 0.133, 0.510),
        dark: (0.538, 0.320, 0.875),
        darkHighContrast: (0.643, 0.439, 0.945)
    )

    static let direct = adaptiveColor(
        light: (0.043, 0.478, 0.424),
        lightHighContrast: (0.024, 0.369, 0.322),
        dark: (0.235, 0.878, 0.792),
        darkHighContrast: (0.435, 0.949, 0.878)
    )

    static let drift = adaptiveColor(
        light: (0.659, 0.349, 0.000),
        lightHighContrast: (0.522, 0.263, 0.000),
        dark: (1.000, 0.706, 0.263),
        darkHighContrast: (1.000, 0.796, 0.471)
    )

    static let reject = adaptiveColor(
        light: (0.769, 0.169, 0.216),
        lightHighContrast: (0.620, 0.102, 0.141),
        dark: (1.000, 0.451, 0.490),
        darkHighContrast: (1.000, 0.604, 0.631)
    )

    #if os(macOS)
    static let canvas = Color(nsColor: .windowBackgroundColor)

    static let cardSurface = Color(nsColor: NSColor(name: nil) { appearance in
        if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
            return NSColor(srgbRed: 0.145, green: 0.153, blue: 0.184, alpha: 1)
        }
        return NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 1)
    })

    static let recessedSurface = Color(nsColor: NSColor(name: nil) { appearance in
        if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
            return NSColor(srgbRed: 0.114, green: 0.122, blue: 0.149, alpha: 1)
        }
        return NSColor(srgbRed: 0.953, green: 0.957, blue: 0.973, alpha: 1)
    })

    static let hairline = Color(nsColor: .separatorColor)
    #else
    static let canvas = Color(uiColor: .systemGroupedBackground)

    static let cardSurface = Color(uiColor: UIColor { traits in
        if traits.userInterfaceStyle == .dark {
            return UIColor(red: 0.118, green: 0.125, blue: 0.157, alpha: 1)
        }
        return .secondarySystemGroupedBackground
    })

    static let recessedSurface = Color(uiColor: UIColor { traits in
        if traits.userInterfaceStyle == .dark {
            return UIColor(red: 0.082, green: 0.090, blue: 0.118, alpha: 1)
        }
        return UIColor(red: 0.949, green: 0.953, blue: 0.973, alpha: 1)
    })

    static let hairline = Color(uiColor: .separator)
    #endif

    static func tintFill(_ color: Color, contrast: ColorSchemeContrast) -> Color {
        color.opacity(contrast == .increased ? 0.22 : 0.11)
    }

    static func tintBorder(_ color: Color, contrast: ColorSchemeContrast) -> Color {
        color.opacity(contrast == .increased ? 0.65 : 0.30)
    }

    private static func adaptiveColor(
        light: (CGFloat, CGFloat, CGFloat),
        lightHighContrast: (CGFloat, CGFloat, CGFloat),
        dark: (CGFloat, CGFloat, CGFloat),
        darkHighContrast: (CGFloat, CGFloat, CGFloat)
    ) -> Color {
        #if os(macOS)
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua, .accessibilityHighContrastDarkAqua, .accessibilityHighContrastAqua]) == .darkAqua
                || appearance.bestMatch(from: [.darkAqua, .aqua, .accessibilityHighContrastDarkAqua, .accessibilityHighContrastAqua]) == .accessibilityHighContrastDarkAqua
            let isHighContrast = appearance.bestMatch(from: [.accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua, .aqua, .darkAqua]) == .accessibilityHighContrastAqua
                || appearance.bestMatch(from: [.accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua, .aqua, .darkAqua]) == .accessibilityHighContrastDarkAqua
            let rgb: (CGFloat, CGFloat, CGFloat)
            switch (isDark, isHighContrast) {
            case (false, false): rgb = light
            case (false, true): rgb = lightHighContrast
            case (true, false): rgb = dark
            case (true, true): rgb = darkHighContrast
            }
            return NSColor(srgbRed: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1)
        })
        #else
        Color(uiColor: UIColor { traits in
            let isDark = traits.userInterfaceStyle == .dark
            let isHighContrast = traits.accessibilityContrast == .high
            let rgb: (CGFloat, CGFloat, CGFloat)
            switch (isDark, isHighContrast) {
            case (false, false): rgb = light
            case (false, true): rgb = lightHighContrast
            case (true, false): rgb = dark
            case (true, true): rgb = darkHighContrast
            }
            return UIColor(red: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1)
        })
        #endif
    }
}

enum TunnelConduitState: Equatable, Sendable {
    case needsSetup
    case ready(profileName: String)
    case transitioning(statusText: String)
    case connected(profileName: String, activeNodeName: String?, needsReconnect: Bool)

    var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }

    var needsReconnect: Bool {
        if case .connected(_, _, let drift) = self { return drift }
        return false
    }

    var headline: String {
        switch self {
        case .needsSetup:
            String(localized: "尚未配置代理节点")
        case .ready:
            String(localized: "就绪，尚未连接")
        case .transitioning(let statusText):
            statusText
        case .connected(_, _, true):
            String(localized: "隧道运行中 · 有未应用更改")
        case .connected:
            String(localized: "隧道已接管流量")
        }
    }

    var accentColor: Color {
        switch self {
        case .needsSetup, .ready: .secondary
        case .transitioning: ShadowcatTheme.proxy
        case .connected(_, _, true): ShadowcatTheme.drift
        case .connected: ShadowcatTheme.proxy
        }
    }

    @MainActor
    static func resolve(
        store: ProxyStore,
        tunnel: TunnelController,
        diagnostics: TunnelDiagnostics,
        needsReconnect: Bool
    ) -> Self {
        if tunnel.isConnected {
            let profileName = tunnel.connectedProfile ?? store.profile?.name ?? "Shadowcat"
            let nodeName = activeNodeDisplayName(store: store, diagnostics: diagnostics)
            return .connected(profileName: profileName, activeNodeName: nodeName, needsReconnect: needsReconnect)
        }
        if tunnel.isActive {
            return .transitioning(statusText: tunnel.statusDescription)
        }
        if tunnel.isBusy {
            return .transitioning(statusText: tunnel.statusDescription == String(localized: "未连接")
                ? String(localized: "正在同步状态…")
                : tunnel.statusDescription)
        }
        if store.hasConfiguration, let profileName = store.profile?.name {
            return .ready(profileName: profileName)
        }
        return .needsSetup
    }

    @MainActor
    static func activeNodeDisplayName(store: ProxyStore, diagnostics: TunnelDiagnostics) -> String? {
        activeNodeDisplayName(store: store, selectedTag: diagnostics.selectedTag)
    }

    @MainActor
    static func activeNodeDisplayName(store: ProxyStore, selectedTag: String?) -> String? {
        if let tag = selectedTag,
           let node = store.state.nodes.first(where: { $0.tag == tag }) {
            return node.name
        }
        guard let profile = store.profile else { return nil }
        if profile.rawFile != nil {
            return String(localized: "高级 JSON")
        }
        if profile.selection == .latency {
            return String(localized: "自动测速")
        }
        return (store.state.nodes.first(where: { $0.id == profile.selectedNode }) ?? store.state.nodes.first)?.name
    }
}

struct ShadowcatPrismMark: View {
    enum Tone: Equatable {
        case idle
        case transitioning
        case active
        case drift
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let tone: Tone
    var size: CGFloat = 28

    @State private var pulse = false

    private var upperColor: Color {
        switch tone {
        case .idle: Color.secondary.opacity(0.65)
        case .transitioning, .active: ShadowcatTheme.markChevron
        case .drift: ShadowcatTheme.drift
        }
    }

    private var lowerColor: Color {
        switch tone {
        case .idle: Color.secondary.opacity(0.35)
        case .transitioning, .active: ShadowcatTheme.markTail
        case .drift: ShadowcatTheme.drift.opacity(0.62)
        }
    }

    var body: some View {
        ZStack {
            UpperPrismFold()
                .fill(upperColor)
            LowerPrismFacet()
                .fill(lowerColor)
        }
        .frame(width: size, height: size)
        .opacity(tone == .transitioning && !reduceMotion ? (pulse ? 0.52 : 1.0) : 1.0)
        .onAppear { updatePulse() }
        .onChange(of: tone) { _, _ in updatePulse() }
        .accessibilityHidden(true)
    }

    private func updatePulse() {
        guard tone == .transitioning, !reduceMotion else {
            withAnimation(nil) {
                pulse = false
            }
            return
        }
        withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
            pulse = true
        }
    }
}

private enum ShadowcatMarkGeometry {
    // Matches Shadowcat/AppIcon.icon/Assets/Chevron.svg and Tail.svg (1024x1024 canvas).
    static let sourceBounds = CGRect(x: 170.45, y: 172.0, width: 681.8, height: 681.8)

    static let chevron: [CGPoint] = [
        CGPoint(x: 540.4, y: 172.0),
        CGPoint(x: 766.8, y: 172.0),
        CGPoint(x: 540.0, y: 398.8),
        CGPoint(x: 738.4, y: 597.2),
        CGPoint(x: 625.2, y: 710.4),
        CGPoint(x: 313.6, y: 398.8),
    ]

    static let tail: [CGPoint] = [
        CGPoint(x: 469.9, y: 639.8),
        CGPoint(x: 583.0, y: 752.9),
        CGPoint(x: 482.1, y: 853.8),
        CGPoint(x: 255.9, y: 853.8),
    ]

    static func path(for points: [CGPoint], in rect: CGRect) -> Path {
        let scale = min(rect.width / sourceBounds.width, rect.height / sourceBounds.height)
        let offsetX = rect.midX - sourceBounds.midX * scale
        let offsetY = rect.midY - sourceBounds.midY * scale
        var path = Path()
        for (index, point) in points.enumerated() {
            let mapped = CGPoint(x: point.x * scale + offsetX, y: point.y * scale + offsetY)
            if index == 0 {
                path.move(to: mapped)
            } else {
                path.addLine(to: mapped)
            }
        }
        path.closeSubpath()
        return path
    }
}

private struct UpperPrismFold: Shape {
    func path(in rect: CGRect) -> Path {
        ShadowcatMarkGeometry.path(for: ShadowcatMarkGeometry.chevron, in: rect)
    }
}

private struct LowerPrismFacet: Shape {
    func path(in rect: CGRect) -> Path {
        ShadowcatMarkGeometry.path(for: ShadowcatMarkGeometry.tail, in: rect)
    }
}

struct SurfaceCard<Content: View>: View {
    @Environment(\.colorSchemeContrast) private var contrast
    var padding: CGFloat = 16
    var cornerRadius: CGFloat = 12
    var accentBorder: Color?
    var fillsHeight: Bool = false
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, maxHeight: fillsHeight ? .infinity : nil, alignment: .topLeading)
            .background(ShadowcatTheme.cardSurface, in: .rect(cornerRadius: cornerRadius))
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius)
                    .strokeBorder(
                        accentBorder.map { ShadowcatTheme.tintBorder($0, contrast: contrast) }
                            ?? ShadowcatTheme.hairline,
                        lineWidth: accentBorder == nil ? 1 : 1.25
                    )
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
    }
}

struct StatusPill: View {
    @Environment(\.colorSchemeContrast) private var contrast
    let text: String
    let symbol: String
    let tint: Color

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: symbol)
                .font(.caption2.weight(.semibold))
                .accessibilityHidden(true)
            Text(verbatim: text)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .fixedSize(horizontal: true, vertical: false)
        .background(ShadowcatTheme.tintFill(tint, contrast: contrast), in: Capsule())
        .overlay {
            Capsule()
                .strokeBorder(ShadowcatTheme.tintBorder(tint, contrast: contrast), lineWidth: 0.75)
        }
    }
}

struct ActionTag: View {
    let action: RuleAction

    private var tint: Color {
        switch action {
        case .proxy: ShadowcatTheme.proxy
        case .direct: ShadowcatTheme.direct
        case .reject: ShadowcatTheme.reject
        }
    }

    var body: some View {
        StatusPill(text: action.title, symbol: action.symbol, tint: tint)
    }
}

struct ConduitConnector: View {
    enum State {
        case idle
        case active
        case drift
    }

    let state: State
    var axis: Axis = .horizontal

    private var lineColor: Color {
        switch state {
        case .idle: ShadowcatTheme.hairline.opacity(0.65)
        case .active: ShadowcatTheme.proxy
        case .drift: ShadowcatTheme.drift
        }
    }

    var body: some View {
        ZStack {
            if axis == .horizontal {
                if state == .drift {
                    Rectangle()
                        .stroke(lineColor, style: StrokeStyle(lineWidth: 2, dash: [4, 3]))
                        .frame(height: 1)
                } else {
                    Rectangle()
                        .fill(lineColor)
                        .frame(height: 2)
                }
            } else {
                if state == .drift {
                    Rectangle()
                        .stroke(lineColor, style: StrokeStyle(lineWidth: 2, dash: [3, 3]))
                        .frame(width: 1)
                } else {
                    Rectangle()
                        .fill(lineColor)
                        .frame(width: 2)
                }
            }

            Image(systemName: state == .drift ? "exclamationmark" : (axis == .horizontal ? "chevron.right" : "chevron.down"))
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(state == .idle ? Color.secondary : Color.white)
                .frame(width: 18, height: 18)
                .background(
                    state == .idle ? ShadowcatTheme.cardSurface : lineColor,
                    in: Circle()
                )
                .overlay {
                    if state == .idle {
                        Circle().strokeBorder(ShadowcatTheme.hairline, lineWidth: 1)
                    }
                }
        }
        .frame(
            width: axis == .horizontal ? 28 : 22,
            height: axis == .horizontal ? 22 : 24
        )
        .accessibilityHidden(true)
    }
}

enum RouteSimulationStage: Equatable, Sendable {
    case ipv6Blocked
    case customRule(UUID)
    case privateLAN
    case chinaGeoIP
    case finalProxy
}

struct RouteSimulationResult: Equatable, Sendable {
    let query: String
    let stage: RouteSimulationStage
    let action: RuleAction
    let headline: String
    let explanation: String
    let isDynamicHint: Bool
}

enum RouteMatchEvaluator {
    static func evaluate(
        rawQuery: String,
        profile: ConnectionProfile,
        ruleSets: [ImportedRuleSet],
        activeNodeName: String?
    ) -> RouteSimulationResult? {
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let targetHost = extractHost(from: trimmed)
        guard !targetHost.isEmpty else { return nil }
        let ipv4 = IPv4Address(targetHost)
        let ipv6 = IPv6Address(targetHost)
        if ipv6 != nil && profile.ipv6Policy == .disabled {
            return RouteSimulationResult(
                query: targetHost,
                stage: .ipv6Blocked,
                action: .reject,
                headline: String(localized: "当前配置已禁用 IPv6"),
                explanation: String(localized: "IPv6 连接会在匹配自定义规则前被拒绝。"),
                isDynamicHint: false
            )
        }
        let isIP = ipv4 != nil || ipv6 != nil

        var precedingDynamicHint: (index: Int, name: String, detail: String)?

        for (index, rule) in profile.rules.enumerated() where rule.enabled {
            switch evaluateRule(rule, host: targetHost, ipv4: ipv4, ipv6: ipv6, ruleSets: ruleSets) {
            case .matched(let detail):
                let note = precedingDynamicHint.map {
                    String(localized: "\(detail)（上方 #\($0.index + 1)「\($0.name)」含运行时条件，实际连接可能先命中该规则）")
                } ?? detail
                return RouteSimulationResult(
                    query: targetHost,
                    stage: .customRule(rule.id),
                    action: rule.action,
                    headline: String(localized: "命中 #\(index + 1)「\(rule.name.isEmpty ? rule.action.title : rule.name)」"),
                    explanation: note,
                    isDynamicHint: precedingDynamicHint != nil
                )
            case .needsRuntimeData(let detail):
                if precedingDynamicHint == nil {
                    let displayName = rule.name.isEmpty ? rule.action.title : rule.name
                    precedingDynamicHint = (index, displayName, detail)
                }
                continue
            case .noMatch:
                continue
            }
        }

        if isPrivateOrLocal(host: targetHost, ipv4: ipv4, ipv6: ipv6) {
            let base = String(localized: "本机、局域网与保留地址始终直连。")
            let note = precedingDynamicHint.map {
                String(localized: "\(base)上方 #\($0.index + 1)「\($0.name)」含运行时条件。")
            } ?? base
            return RouteSimulationResult(
                query: targetHost,
                stage: .privateLAN,
                action: .direct,
                headline: String(localized: "内置兜底 · 局域网及私有地址"),
                explanation: note,
                isDynamicHint: precedingDynamicHint != nil
            )
        }

        if profile.routing == .smart && !isIP && isLikelyChinaDomain(targetHost) {
            return RouteSimulationResult(
                query: targetHost,
                stage: .chinaGeoIP,
                action: .direct,
                headline: String(localized: "内置兜底 · 中国 IP（运行时 GeoIP 判定）"),
                explanation: String(localized: "智能分流会在 DNS 解析后用本地 geoip-cn.srs 检查目的 IP，中国 IP 直连。"),
                isDynamicHint: true
            )
        }

        let exitLabel = activeNodeName.map { String(localized: "转发至「\($0)」") }
            ?? String(localized: "转发至当前代理出口")
        let baseNote = profile.routing == .smart
            ? String(localized: "未命中静态自定义规则；若目的 IP 不在中国 IP 段内，将\(exitLabel)。")
            : String(localized: "全局代理模式下，所有非私有公网流量均\(exitLabel)。")
        let note = precedingDynamicHint.map {
            String(localized: "\(baseNote)上方 #\($0.index + 1)「\($0.name)」含运行时条件，连接建立时将优先判定。")
        } ?? baseNote

        return RouteSimulationResult(
            query: targetHost,
            stage: .finalProxy,
            action: .proxy,
            headline: String(localized: "最终兜底 · 其余公网流量"),
            explanation: note,
            isDynamicHint: profile.routing == .smart || precedingDynamicHint != nil
        )
    }

    private enum RuleEvaluation {
        case matched(String)
        case needsRuntimeData(String)
        case noMatch
    }

    private static func evaluateRule(
        _ rule: RoutingRule,
        host: String,
        ipv4: IPv4Address?,
        ipv6: IPv6Address?,
        ruleSets: [ImportedRuleSet]
    ) -> RuleEvaluation {
        guard !rule.conditions.isEmpty else { return .noMatch }

        var matchedDetails: [String] = []
        var runtimeDetails: [String] = []
        var failedCount = 0

        for condition in rule.conditions {
            switch evaluateCondition(condition, host: host, ipv4: ipv4, ipv6: ipv6, ruleSets: ruleSets) {
            case .matched(let detail):
                matchedDetails.append(detail)
            case .needsRuntimeData(let detail):
                runtimeDetails.append(detail)
            case .noMatch:
                failedCount += 1
            }
        }

        switch rule.match {
        case .all:
            if failedCount > 0 { return .noMatch }
            if !runtimeDetails.isEmpty { return .needsRuntimeData(runtimeDetails[0]) }
            return .matched(matchedDetails.joined(separator: " 且 "))
        case .any:
            if let first = matchedDetails.first { return .matched(first) }
            if let dynamic = runtimeDetails.first { return .needsRuntimeData(dynamic) }
            return .noMatch
        }
    }

    private static func evaluateCondition(
        _ condition: RuleCondition,
        host: String,
        ipv4: IPv4Address?,
        ipv6: IPv6Address?,
        ruleSets: [ImportedRuleSet]
    ) -> RuleEvaluation {
        let value = condition.value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return .noMatch }

        switch condition.kind {
        case .domain:
            return host == value.lowercased()
                ? .matched(String(localized: "精确匹配完整域名 \(value)"))
                : .noMatch
        case .domain_suffix:
            let normalized = value.lowercased()
            let clean = normalized.hasPrefix(".") ? String(normalized.dropFirst()) : normalized
            guard !clean.isEmpty else { return .noMatch }
            let hit = normalized.hasPrefix(".")
                ? host.hasSuffix(normalized)
                : (host == clean || host.hasSuffix(".\(clean)"))
            return hit ? .matched(String(localized: "匹配域名后缀 \(value)")) : .noMatch
        case .domain_keyword:
            return host.contains(value.lowercased())
                ? .matched(String(localized: "包含域名关键词「\(value)」"))
                : .noMatch
        case .domain_regex:
            guard let regex = try? NSRegularExpression(pattern: value, options: [.caseInsensitive]) else {
                return .noMatch
            }
            let range = NSRange(host.startIndex..<host.endIndex, in: host)
            return regex.firstMatch(in: host, range: range) != nil
                ? .matched(String(localized: "匹配正则 \(value)"))
                : .noMatch
        case .ip_cidr:
            if let ipv4 {
                return matchesIPv4CIDR(ipv4, cidr: value)
                    ? .matched(String(localized: "命中 IPv4 网段 \(value)"))
                    : .noMatch
            }
            if let ipv6 {
                return matchesIPv6CIDR(ipv6, cidr: value)
                    ? .matched(String(localized: "命中 IPv6 网段 \(value)"))
                    : .noMatch
            }
            return .needsRuntimeData(String(localized: "依赖目的 IP 网段 \(value)，需在 DNS 解析后由 sing-box 判定。"))
        case .rule_set:
            let setName = value == ProductConfig.chinaTag
                ? String(localized: "中国 IP")
                : (ruleSets.first(where: { $0.tag == value })?.name ?? value)
            return .needsRuntimeData(String(localized: "依赖规则集「\(setName)」，需运行时由 sing-box 判定。"))
        case .port, .network, .protocol:
            return .needsRuntimeData(String(localized: "包含\(condition.kind.title)条件（\(value)），仅在实际连接建立时判定。"))
        }
    }

    static func extractHost(from raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.contains("://") {
            guard var urlHost = URLComponents(string: trimmed)?.host, !urlHost.isEmpty else { return "" }
            if urlHost.hasPrefix("["), urlHost.hasSuffix("]") {
                urlHost = String(urlHost.dropFirst().dropLast())
            }
            return urlHost.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        }
        var slice = trimmed[...]
        if let stop = slice.firstIndex(where: { "/?#".contains($0) }) {
            slice = slice[..<stop]
        }
        if slice.hasPrefix("["), let close = slice.firstIndex(of: "]") {
            return String(slice[slice.index(after: slice.startIndex)..<close]).lowercased()
        }
        let colonCount = slice.filter { $0 == ":" }.count
        if colonCount == 1, let colon = slice.firstIndex(of: ":") {
            slice = slice[..<colon]
        }
        return String(slice).lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
    }

    private static func isPrivateOrLocal(host: String, ipv4: IPv4Address?, ipv6: IPv6Address?) -> Bool {
        if let ipv4 {
            let b = Array(ipv4.rawValue)
            return b[0] == 10
                || b[0] == 127
                || (b[0] == 172 && (16...31).contains(b[1]))
                || (b[0] == 192 && b[1] == 168)
                || (b[0] == 169 && b[1] == 254)
                || (b[0] == 100 && (64...127).contains(b[1]))
        }
        if let ipv6 {
            let b = Array(ipv6.rawValue)
            let isLoopback = b[0..<15].allSatisfy { $0 == 0 } && b[15] == 1
            let isUniqueLocal = (b[0] & 0xfe) == 0xfc
            let isLinkLocal = b[0] == 0xfe && (b[1] & 0xc0) == 0x80
            return isLoopback || isUniqueLocal || isLinkLocal
        }
        return host == "localhost"
            || host.hasSuffix(".local")
            || host.hasSuffix(".lan")
            || host.hasSuffix(".internal")
            || host.hasSuffix(".home.arpa")
            || !host.contains(".")
    }

    private static func isLikelyChinaDomain(_ host: String) -> Bool {
        host == "cn" || host.hasSuffix(".cn")
    }

    private static func matchesIPv4CIDR(_ address: IPv4Address, cidr: String) -> Bool {
        let parts = cidr.split(separator: "/", omittingEmptySubsequences: false)
        guard let network = IPv4Address(String(parts[0])) else { return false }
        let prefix: Int
        if parts.count == 1 {
            prefix = 32
        } else if parts.count == 2, let parsed = Int(parts[1]), (0...32).contains(parsed) {
            prefix = parsed
        } else {
            return false
        }
        return prefixMatch(lhs: address.rawValue, rhs: network.rawValue, prefixBits: prefix)
    }

    private static func matchesIPv6CIDR(_ address: IPv6Address, cidr: String) -> Bool {
        let parts = cidr.split(separator: "/", omittingEmptySubsequences: false)
        guard let network = IPv6Address(String(parts[0])) else { return false }
        let prefix: Int
        if parts.count == 1 {
            prefix = 128
        } else if parts.count == 2, let parsed = Int(parts[1]), (0...128).contains(parsed) {
            prefix = parsed
        } else {
            return false
        }
        return prefixMatch(lhs: address.rawValue, rhs: network.rawValue, prefixBits: prefix)
    }

    private static func prefixMatch(lhs: Data, rhs: Data, prefixBits: Int) -> Bool {
        guard lhs.count == rhs.count else { return false }
        let fullBytes = prefixBits / 8
        let remBits = prefixBits % 8
        let left = Array(lhs)
        let right = Array(rhs)
        for index in 0..<fullBytes where left[index] != right[index] {
            return false
        }
        if remBits > 0 {
            let mask = ~UInt8(0) << (8 - remBits)
            return (left[fullBytes] & mask) == (right[fullBytes] & mask)
        }
        return true
    }
}
