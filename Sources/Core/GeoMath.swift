import CoreLocation
import Foundation

/// 纯几何工具，不依赖 CoreLocation 的球面模型，方便跨平台复用与单元测试。
enum GeoMath {
    /// 地球平均半径（WGS-84 平均）。短距离误差可忽略。
    static let earthRadius: Double = 6_371_008.8

    static func radians(_ degrees: Double) -> Double {
        return degrees * Double.pi / 180
    }

    static func degrees(_ radians: Double) -> Double {
        return radians * 180 / Double.pi
    }

    /// Haversine 距离，单位米。
    static func distance(_ a: LatLng, _ b: LatLng) -> Double {
        let phi1 = radians(a.latitude)
        let phi2 = radians(b.latitude)
        let dPhi = phi2 - phi1
        let dLambda = radians(b.longitude - a.longitude)
        let h = sin(dPhi / 2) * sin(dPhi / 2)
            + cos(phi1) * cos(phi2) * sin(dLambda / 2) * sin(dLambda / 2)
        return 2 * earthRadius * asin(min(1, sqrt(max(0, h))))
    }

    /// 从 a 指向 b 的方位角，正北 0°，顺时针 0–360。
    static func bearing(from a: LatLng, to b: LatLng) -> Double {
        let phi1 = radians(a.latitude)
        let phi2 = radians(b.latitude)
        let dLambda = radians(b.longitude - a.longitude)
        let y = sin(dLambda) * cos(phi2)
        let x = cos(phi1) * sin(phi2) - sin(phi1) * cos(phi2) * cos(dLambda)
        let value = degrees(atan2(y, x))
        return (value + 360).truncatingRemainder(dividingBy: 360)
    }

    /// 从 a 出发，沿 bearing 走 meters 米后的坐标（球面正算）。
    static func offset(_ a: LatLng, meters: Double, bearing: Double) -> LatLng {
        let delta = meters / earthRadius
        let theta = radians(bearing)
        let phi1 = radians(a.latitude)
        let lambda1 = radians(a.longitude)

        let sinPhi2 = sin(phi1) * cos(delta) + cos(phi1) * sin(delta) * cos(theta)
        let phi2 = asin(min(1, max(-1, sinPhi2)))
        let lambda2 = lambda1 + atan2(
            sin(theta) * sin(delta) * cos(phi1),
            cos(delta) - sin(phi1) * sinPhi2
        )

        var lon = degrees(lambda2)
        lon = (lon + 540).truncatingRemainder(dividingBy: 360) - 180
        return LatLng(latitude: degrees(phi2), longitude: lon)
    }

    /// 在线段上按比例取点。线段足够短时线性插值误差远小于 GPS 精度。
    static func interpolate(_ a: LatLng, _ b: LatLng, t: Double) -> LatLng {
        let clamped = min(1, max(0, t))
        return LatLng(
            latitude: a.latitude + (b.latitude - a.latitude) * clamped,
            longitude: a.longitude + (b.longitude - a.longitude) * clamped
        )
    }

    static func length(of points: [LatLng]) -> Double {
        guard points.count >= 2 else { return 0 }
        var total: Double = 0
        for (a, b) in zip(points, points.dropFirst()) {
            total += distance(a, b)
        }
        return total
    }

    /// 给一组点求一个能装下它们的区域中心（简单包围盒中心）。
    static func center(of points: [LatLng]) -> LatLng? {
        guard !points.isEmpty else { return nil }
        var minLat = points[0].latitude
        var maxLat = points[0].latitude
        var minLon = points[0].longitude
        var maxLon = points[0].longitude
        for point in points {
            minLat = min(minLat, point.latitude)
            maxLat = max(maxLat, point.latitude)
            minLon = min(minLon, point.longitude)
            maxLon = max(maxLon, point.longitude)
        }
        return LatLng(latitude: (minLat + maxLat) / 2, longitude: (minLon + maxLon) / 2)
    }

    /// 包围盒对角线（米），用来决定地图缩放跨度。
    static func spanMeters(of points: [LatLng]) -> Double {
        guard let centerPoint = center(of: points) else { return 1200 }
        var radius: Double = 0
        for point in points {
            radius = max(radius, distance(centerPoint, point))
        }
        return max(radius * 2.4, 260)
    }
}
