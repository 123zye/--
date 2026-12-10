import Foundation
import MapKit

/// 把航点变成可执行的路径。
///
/// 两条通道：
/// - 道路规划：走 `MKDirections`，逐段请求后拼接。任何一段失败就退回直线，并给出提示；
/// - 直线连接：不请求网络，适合离线、跨海、或只想按大致方向走。
enum RouteBuilder {
    enum BuildError: LocalizedError {
        case noRoute

        var errorDescription: String? {
            switch self {
            case .noRoute:
                return "这一段没有可用的道路路线"
            }
        }
    }

    static func straightPath(_ points: [LatLng]) -> RoutePath {
        return RoutePath(coordinates: points)
    }

    /// 分段规划并拼成一条完整路径。
    @MainActor
    static func roadPath(
        _ waypoints: [Waypoint],
        transport: MKDirectionsTransportType = .automobile
    ) async -> (path: RoutePath, warning: String?) {
        let points = waypoints.map { $0.position }
        guard points.count >= 2 else {
            return (RoutePath(coordinates: points), nil)
        }

        var merged: [LatLng] = [points[0]]
        var failedLegs = 0

        for index in 1..<points.count {
            let from = points[index - 1]
            let to = points[index]
            do {
                let leg = try await legPath(from: from, to: to, transport: transport)
                if leg.count >= 2 {
                    merged.append(contentsOf: leg.dropFirst())
                } else {
                    merged.append(to)
                }
            } catch {
                failedLegs += 1
                merged.append(to)
            }
        }

        var warning: String?
        if failedLegs > 0 {
            if failedLegs == points.count - 1 {
                warning = "道路规划全部失败（多半是网络问题），已退回直线连接。"
            } else {
                warning = "有 \(failedLegs) 段没规划出道路，该段用直线替代。"
            }
        }
        return (RoutePath(coordinates: merged), warning)
    }

    @MainActor
    private static func legPath(
        from: LatLng,
        to: LatLng,
        transport: MKDirectionsTransportType
    ) async throws -> [LatLng] {
        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: from.coordinate))
        request.destination = MKMapItem(placemark: MKPlacemark(coordinate: to.coordinate))
        request.transportType = transport
        request.requestsAlternateRoutes = false

        let directions = MKDirections(request: request)

        let response: MKDirections.Response = try await withCheckedThrowingContinuation { continuation in
            directions.calculate { response, error in
                if let response = response {
                    continuation.resume(returning: response)
                } else {
                    continuation.resume(throwing: error ?? BuildError.noRoute)
                }
            }
        }

        guard let route = response.routes.min(by: { $0.expectedTravelTime < $1.expectedTravelTime }) else {
            throw BuildError.noRoute
        }
        return route.polyline.coordinates
    }
}

extension MKPolyline {
    var coordinates: [LatLng] {
        guard pointCount > 0 else { return [] }
        var buffer = [CLLocationCoordinate2D](
            repeating: kCLLocationCoordinate2DInvalid,
            count: pointCount
        )
        getCoordinates(&buffer, range: NSRange(location: 0, length: pointCount))
        return buffer.map { LatLng($0) }
    }
}
