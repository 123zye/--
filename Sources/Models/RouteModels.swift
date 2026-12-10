import Foundation

/// 走完路径之后怎么办。
enum TravelMode: String, Codable, CaseIterable, Identifiable {
    case loop
    case pingPong
    case once

    var id: String { return rawValue }

    var title: String {
        switch self {
        case .loop: return "循环"
        case .pingPong: return "往返"
        case .once: return "单程"
        }
    }

    var detail: String {
        switch self {
        case .loop: return "到终点后瞬移回起点，无限重复"
        case .pingPong: return "到终点后原路折返"
        case .once: return "走完全程自动停下"
        }
    }

    var symbol: String {
        switch self {
        case .loop: return "arrow.triangle.2.circlepath"
        case .pingPong: return "arrow.left.arrow.right"
        case .once: return "arrow.right.to.line"
        }
    }
}

/// 路线上的一个途经点。`name` 为空时界面回退成坐标。
struct Waypoint: Identifiable, Codable, Hashable {
    var id = UUID()
    var position: LatLng
    var name: String = ""

    var displayName: String {
        return name.isEmpty ? position.shortDisplay : name
    }
}

/// 一条待执行的路线。
///
/// 有两种形态：
/// - 航点模式：用户点地图加几个点，可自动按道路规划；
/// - 轨迹模式：导入 GPX 的完整轨迹，逐点复现（不重新规划，不丢细节）。
struct RoutePlan: Codable {
    var name: String = "未命名路线"
    var waypoints: [Waypoint] = []
    var importedTrack: [LatLng] = []
    var preferTrack: Bool = false

    enum CodingKeys: String, CodingKey {
        case name
        case waypoints
        case importedTrack
        case preferTrack
    }

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? "未命名路线"
        waypoints = try container.decodeIfPresent([Waypoint].self, forKey: .waypoints) ?? []
        importedTrack = try container.decodeIfPresent([LatLng].self, forKey: .importedTrack) ?? []
        preferTrack = try container.decodeIfPresent(Bool.self, forKey: .preferTrack) ?? false
    }

    var isTrackMode: Bool {
        return preferTrack && importedTrack.count >= 2
    }

    var sourcePoints: [LatLng] {
        return isTrackMode ? importedTrack : waypoints.map { $0.position }
    }

    var isEmpty: Bool {
        return sourcePoints.count < 2
    }
}

/// 全部可调参数。独立成结构体，方便整体持久化与版本迁移。
struct AppSettings: Codable {
    // 移动
    var speedKPH: Double = 30
    var travelMode: TravelMode = .loop
    var followsRoads: Bool = true

    // 逼真度
    var jitterMeters: Double = 1.2
    var showTrail: Bool = true
    var keepAwake: Bool = true

    // 输出通道：默认走桌面桥接（非越狱设备唯一可行的路），越狱插件默认关。
    var hookEnabled: Bool = false
    var companionEnabled: Bool = true
    /// 预置为打包时那台电脑的地址（iPhone 热点 + USB 共享网络时电脑固定是 172.20.10.2）。
    /// 换电脑/换网络在「设置 → 桌面桥接」里改即可。
    var companionURL: String = "172.20.10.2:8765"

    enum CodingKeys: String, CodingKey {
        case speedKPH
        case travelMode
        case followsRoads
        case jitterMeters
        case showTrail
        case keepAwake
        case hookEnabled
        case companionEnabled
        case companionURL
    }

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        speedKPH = try container.decodeIfPresent(Double.self, forKey: .speedKPH) ?? 30
        travelMode = try container.decodeIfPresent(TravelMode.self, forKey: .travelMode) ?? .loop
        followsRoads = try container.decodeIfPresent(Bool.self, forKey: .followsRoads) ?? true
        jitterMeters = try container.decodeIfPresent(Double.self, forKey: .jitterMeters) ?? 1.2
        showTrail = try container.decodeIfPresent(Bool.self, forKey: .showTrail) ?? true
        keepAwake = try container.decodeIfPresent(Bool.self, forKey: .keepAwake) ?? true
        hookEnabled = try container.decodeIfPresent(Bool.self, forKey: .hookEnabled) ?? false
        companionEnabled = try container.decodeIfPresent(Bool.self, forKey: .companionEnabled) ?? true
        companionURL = try container.decodeIfPresent(String.self, forKey: .companionURL) ?? "172.20.10.2:8765"
    }
}
