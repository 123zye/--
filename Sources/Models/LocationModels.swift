import CoreLocation
import Foundation

/// 经纬度。App 内部统一用它，避免把 `CLLocationCoordinate2D`（非 Codable）带进模型。
struct LatLng: Codable, Hashable, Sendable {
    var latitude: Double
    var longitude: Double

    init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    init(_ coordinate: CLLocationCoordinate2D) {
        self.init(latitude: coordinate.latitude, longitude: coordinate.longitude)
    }

    init(_ location: CLLocation) {
        self.init(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude)
    }

    var coordinate: CLLocationCoordinate2D {
        return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    /// 过滤掉 (0,0) 这类明显无效的点，避免地图缩放到几内亚湾。
    var isUsable: Bool {
        guard latitude.isFinite, longitude.isFinite else { return false }
        guard abs(latitude) <= 90, abs(longitude) <= 180 else { return false }
        if abs(latitude) < 0.000001 && abs(longitude) < 0.000001 { return false }
        return true
    }

    var display: String {
        return String(format: "%.6f, %.6f", latitude, longitude)
    }

    var shortDisplay: String {
        return String(format: "%.5f, %.5f", latitude, longitude)
    }

    /// 中国区常用「北纬 / 东经」写法，仅用于界面展示。
    var localizedDisplay: String {
        let ns = latitude >= 0 ? "N" : "S"
        let ew = longitude >= 0 ? "E" : "W"
        return String(format: "%.5f°%@, %.5f°%@", abs(latitude), ns, abs(longitude), ew)
    }
}

/// 一帧「上交给系统」的位置。字段名和 Hook 文件、桌面桥接的 JSON 完全对齐。
struct SimulationSample: Codable, Sendable {
    var latitude: Double
    var longitude: Double
    var heading: Double
    var speed: Double
    var timestamp: Double

    enum CodingKeys: String, CodingKey {
        case latitude = "lat"
        case longitude = "lon"
        case heading
        case speed
        case ts
    }

    var position: LatLng {
        return LatLng(latitude: latitude, longitude: longitude)
    }

    init(latitude: Double, longitude: Double, heading: Double, speed: Double, timestamp: Double) {
        self.latitude = latitude
        self.longitude = longitude
        self.heading = heading
        self.speed = speed
        self.timestamp = timestamp
    }

    init(position: LatLng, heading: Double, speed: Double) {
        self.init(
            latitude: position.latitude,
            longitude: position.longitude,
            heading: heading,
            speed: speed,
            timestamp: Date().timeIntervalSince1970
        )
    }
}

/// 收藏的地点。
struct SavedPlace: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var position: LatLng
    var savedAt = Date()
}
