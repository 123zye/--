import CoreLocation
import Foundation

/// 折线路径 + 按里程取点。
///
/// 整个模拟都建立在「沿路径前进了多少米」这一个标量上，
/// 好处是：帧率波动不会影响速度，暂停/恢复只是停止累加，往返只是把增量取反。
struct RoutePath {
    struct Segment {
        let start: LatLng
        let end: LatLng
        let length: Double
        /// 该段起点在整条路径上的里程。
        let offset: Double
    }

    let coordinates: [LatLng]
    let segments: [Segment]
    let totalDistance: Double

    init(coordinates raw: [LatLng]) {
        var points: [LatLng] = []
        points.reserveCapacity(raw.count)
        for point in raw where point.isUsable {
            if let last = points.last, GeoMath.distance(last, point) < 0.3 {
                continue
            }
            points.append(point)
        }

        var built: [Segment] = []
        built.reserveCapacity(max(0, points.count - 1))
        var offset: Double = 0
        for (a, b) in zip(points, points.dropFirst()) {
            let length = GeoMath.distance(a, b)
            if length <= 0.01 { continue }
            built.append(Segment(start: a, end: b, length: length, offset: offset))
            offset += length
        }

        self.coordinates = points
        self.segments = built
        self.totalDistance = offset
    }

    var isUsable: Bool {
        return !segments.isEmpty && totalDistance > 1
    }

    /// 按里程取位置与航向。超出范围自动夹到两端。
    func point(at distance: Double) -> (position: LatLng, heading: Double)? {
        guard let first = segments.first, let last = segments.last else { return nil }

        if distance <= 0 {
            return (first.start, GeoMath.bearing(from: first.start, to: first.end))
        }
        if distance >= totalDistance {
            return (last.end, GeoMath.bearing(from: last.start, to: last.end))
        }

        // 二分：段数可能上千（GPX 轨迹），线性扫会拖慢 10 Hz 的 tick。
        var low = 0
        var high = segments.count - 1
        while low < high {
            let mid = (low + high) / 2
            let segment = segments[mid]
            if distance < segment.offset {
                high = mid - 1
            } else if distance > segment.offset + segment.length {
                low = mid + 1
            } else {
                low = mid
                break
            }
        }
        let index = min(max(low, 0), segments.count - 1)
        let segment = segments[index]
        let t = (distance - segment.offset) / segment.length
        return (
            GeoMath.interpolate(segment.start, segment.end, t: t),
            GeoMath.bearing(from: segment.start, to: segment.end)
        )
    }

    /// 按固定间隔重采样。导出 GPX 或做平滑时用。
    func resampled(every step: Double) -> [LatLng] {
        guard step > 0.5, isUsable else { return coordinates }
        var output: [LatLng] = [coordinates[0]]
        var travelled = step
        while travelled < totalDistance {
            if let hit = point(at: travelled) {
                output.append(hit.position)
            }
            travelled += step
        }
        if let end = coordinates.last {
            output.append(end)
        }
        return output
    }

    /// 里程 → 进度（0…1）。
    func progress(for distance: Double) -> Double {
        guard totalDistance > 0 else { return 0 }
        return min(1, max(0, distance / totalDistance))
    }
}
