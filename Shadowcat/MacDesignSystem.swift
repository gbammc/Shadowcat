#if os(macOS)
import SwiftUI

typealias MacTheme = ShadowcatTheme
typealias MacSurfaceCard = SurfaceCard
typealias MacStatusPill = StatusPill
typealias MacActionTag = ActionTag

enum MacDestination: String, Hashable, CaseIterable, Identifiable, Sendable {
    case overview
    case nodes
    case routing
    case activity
    case ruleSets
    case profiles

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .overview: "总览"
        case .nodes: "节点"
        case .routing: "分流"
        case .activity: "实时活动"
        case .ruleSets: "规则集与 GeoIP"
        case .profiles: "配置方案"
        }
    }

    var symbol: String {
        switch self {
        case .overview: "point.3.connected.trianglepath.dotted"
        case .nodes: "server.rack"
        case .routing: "arrow.triangle.branch"
        case .activity: "waveform.path.ecg"
        case .ruleSets: "square.stack.3d.up"
        case .profiles: "slider.horizontal.3"
        }
    }

    var shortcut: KeyEquivalent {
        switch self {
        case .overview: "1"
        case .nodes: "2"
        case .routing: "3"
        case .activity: "4"
        case .ruleSets: "5"
        case .profiles: "6"
        }
    }

    var workspaceGroup: WorkspaceGroup {
        switch self {
        case .overview, .nodes, .routing, .activity: .primary
        case .ruleSets, .profiles: .configuration
        }
    }

    enum WorkspaceGroup {
        case primary
        case configuration
    }

    static var primaryItems: [Self] { [.overview, .nodes, .routing, .activity] }
    static var configurationItems: [Self] { [.ruleSets, .profiles] }
}
#endif
