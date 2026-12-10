import MapKit
import QuartzCore
import SwiftUI
import UIKit

/// 一次「把镜头挪过去」的请求。带 generation 是为了允许重复聚焦同一个点。
struct MapFocus: Equatable {
    var position: LatLng
    var spanMeters: Double
    var generation: Int
}

/// UIKit 的 MKMapView 包装。
///
/// 用 MKMapView 而不是 SwiftUI 的 `Map`，是因为这里需要两件 SwiftUI Map 做不好的事：
/// 1. 点按 / 长按拿到精确坐标（`MapReader` 在 iOS 17 才可用，且换算有偏差）；
/// 2. 差分更新覆盖物 —— 模拟每 100 ms 产生一帧，整图重建会明显掉帧。
struct MapCanvas: UIViewRepresentable {
    var waypoints: [LatLng] = []
    var route: [LatLng] = []
    var trail: [LatLng] = []
    var current: LatLng?
    var focus: MapFocus?
    var showsTrail: Bool = true
    var onTap: (LatLng) -> Void = { _ in }
    var onLongPress: (LatLng) -> Void = { _ in }

    func makeCoordinator() -> Coordinator {
        return Coordinator(self)
    }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView(frame: .zero)
        map.delegate = context.coordinator
        map.mapType = .standard
        map.isRotateEnabled = false
        map.isPitchEnabled = false
        map.showsCompass = false
        map.showsScale = false
        map.showsUserLocation = false
        map.showsBuildings = true
        map.preferredConfiguration = MKStandardMapConfiguration(elevationStyle: .flat)

        let tap = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleTap(_:))
        )
        let press = UILongPressGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleLongPress(_:))
        )
        press.minimumPressDuration = 0.45
        map.addGestureRecognizer(tap)
        map.addGestureRecognizer(press)

        context.coordinator.mapView = map

        let start = current ?? focus?.position ?? waypoints.first
            ?? LatLng(latitude: 31.2304, longitude: 121.4737)
        map.setRegion(
            MKCoordinateRegion(
                center: start.coordinate,
                latitudinalMeters: 1600,
                longitudinalMeters: 1600
            ),
            animated: false
        )
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self

        // 1. 镜头
        if let focus = focus, focus.generation != coordinator.lastFocusGeneration {
            coordinator.lastFocusGeneration = focus.generation
            map.setRegion(
                MKCoordinateRegion(
                    center: focus.position.coordinate,
                    latitudinalMeters: focus.spanMeters,
                    longitudinalMeters: focus.spanMeters
                ),
                animated: true
            )
        }

        // 2. 路线
        if route != coordinator.lastRoute {
            coordinator.lastRoute = route
            if let old = coordinator.routePolyline {
                map.removeOverlay(old)
                coordinator.routePolyline = nil
            }
            if route.count >= 2 {
                let coordinates = route.map { $0.coordinate }
                let polyline = MKPolyline(coordinates: coordinates, count: coordinates.count)
                coordinator.routePolyline = polyline
                map.addOverlay(polyline, level: .aboveRoads)
            }
        }

        // 3. 已走轨迹：按时间节流，比按点数判断更稳（点数会到上限）
        let now = CACurrentMediaTime()
        let visibleCount = showsTrail ? trail.count : 0
        let needsRebuild = visibleCount != coordinator.lastTrailCount
            || (showsTrail && now - coordinator.lastTrailBuild > 0.2 && trail.count >= 2)
        if needsRebuild {
            coordinator.lastTrailBuild = now
            coordinator.lastTrailCount = visibleCount
            if let old = coordinator.trailPolyline {
                map.removeOverlay(old)
                coordinator.trailPolyline = nil
            }
            if visibleCount >= 2 {
                let slice = Array(trail.suffix(1800))
                let coordinates = slice.map { $0.coordinate }
                let polyline = MKPolyline(coordinates: coordinates, count: coordinates.count)
                coordinator.trailPolyline = polyline
                map.addOverlay(polyline, level: .aboveRoads)
            }
        }

        // 4. 航点
        if waypoints != coordinator.lastWaypoints {
            coordinator.lastWaypoints = waypoints
            map.removeAnnotations(coordinator.waypointAnnotations)
            var annotations: [MKAnnotation] = []
            annotations.reserveCapacity(waypoints.count)
            for (index, position) in waypoints.enumerated() {
                annotations.append(WaypointAnnotation(position: position, index: index))
            }
            coordinator.waypointAnnotations = annotations
            map.addAnnotations(annotations)
        }

        // 5. 当前位置
        if current != coordinator.lastCurrent {
            coordinator.lastCurrent = current
            if let puck = coordinator.puck {
                map.removeAnnotation(puck)
                coordinator.puck = nil
            }
            if let position = current {
                let annotation = PuckAnnotation(position: position)
                coordinator.puck = annotation
                map.addAnnotation(annotation)
            }
        }
    }

    // MARK: - Coordinator

    final class Coordinator: NSObject, MKMapViewDelegate {
        var parent: MapCanvas
        weak var mapView: MKMapView?

        var lastRoute: [LatLng] = []
        var lastTrailCount: Int = -1
        var lastTrailBuild: CFTimeInterval = 0
        var lastWaypoints: [LatLng] = []
        var lastCurrent: LatLng?
        var lastFocusGeneration: Int = -1

        var routePolyline: MKPolyline?
        var trailPolyline: MKPolyline?
        var waypointAnnotations: [MKAnnotation] = []
        var puck: PuckAnnotation?

        init(_ parent: MapCanvas) {
            self.parent = parent
        }

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard gesture.state == .ended, let mapView = mapView else { return }
            let point = gesture.location(in: mapView)
            parent.onTap(LatLng(mapView.convert(point, toCoordinateFrom: mapView)))
        }

        @objc func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
            guard gesture.state == .began, let mapView = mapView else { return }
            let point = gesture.location(in: mapView)
            let coordinate = mapView.convert(point, toCoordinateFrom: mapView)
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            parent.onLongPress(LatLng(coordinate))
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            guard let polyline = overlay as? MKPolyline else {
                return MKOverlayRenderer(overlay: overlay)
            }
            let renderer = MKPolylineRenderer(polyline: polyline)
            if polyline === routePolyline {
                renderer.strokeColor = UIColor(Theme.accent).withAlphaComponent(0.92)
                renderer.lineWidth = 5
                renderer.lineJoin = .round
                renderer.lineCap = .round
            } else {
                renderer.strokeColor = UIColor(Theme.amber).withAlphaComponent(0.55)
                renderer.lineWidth = 3
                renderer.lineDashPattern = [1, 5]
                renderer.lineCap = .round
            }
            return renderer
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            if let puck = annotation as? PuckAnnotation {
                let identifier = "ghostroute.puck"
                let view = mapView.dequeueReusableAnnotationView(withIdentifier: identifier) as? MKAnnotationView
                    ?? MKAnnotationView(annotation: annotation, reuseIdentifier: identifier)
                view.annotation = puck
                view.image = Self.puckImage
                view.canShowCallout = false
                view.displayPriority = .required
                view.zPriority = .max
                return view
            }
            if let waypoint = annotation as? WaypointAnnotation {
                let identifier = "ghostroute.waypoint"
                let view = mapView.dequeueReusableAnnotationView(withIdentifier: identifier) as? MKMarkerAnnotationView
                    ?? MKMarkerAnnotationView(annotation: annotation, reuseIdentifier: identifier)
                view.annotation = waypoint
                view.markerTintColor = UIColor(Theme.accent)
                view.glyphTintColor = .black
                view.glyphText = "\(waypoint.index + 1)"
                view.displayPriority = .required
                view.animatesWhenAdded = false
                view.canShowCallout = false
                view.titleVisibility = .hidden
                view.subtitleVisibility = .hidden
                return view
            }
            return nil
        }

        static let puckImage: UIImage = {
            let size = CGSize(width: 30, height: 30)
            let renderer = UIGraphicsImageRenderer(size: size)
            return renderer.image { context in
                let cg = context.cgContext
                let rect = CGRect(origin: .zero, size: size)
                cg.setFillColor(UIColor(Theme.accent).withAlphaComponent(0.22).cgColor)
                cg.fillEllipse(in: rect)
                cg.setFillColor(UIColor.white.cgColor)
                cg.fillEllipse(in: rect.insetBy(dx: 7, dy: 7))
                cg.setFillColor(UIColor(Theme.accent).cgColor)
                cg.fillEllipse(in: rect.insetBy(dx: 10, dy: 10))
            }
        }()
    }
}

final class WaypointAnnotation: NSObject, MKAnnotation {
    let coordinate: CLLocationCoordinate2D
    let index: Int

    var title: String? {
        return "\(index + 1)"
    }

    init(position: LatLng, index: Int) {
        self.coordinate = position.coordinate
        self.index = index
        super.init()
    }
}

final class PuckAnnotation: NSObject, MKAnnotation {
    let coordinate: CLLocationCoordinate2D

    var title: String? {
        return "当前位置"
    }

    init(position: LatLng) {
        self.coordinate = position.coordinate
        super.init()
    }
}
