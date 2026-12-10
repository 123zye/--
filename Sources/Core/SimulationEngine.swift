import CoreGraphics
import Foundation

/// 模拟位置的生产者。
///
/// 只做一件事：以 10 Hz 的固定节奏，把「当前应该在哪」算出来并广播出去。
/// 具体怎么用（写文件给越狱插件 / 通过桌面桥接推给设备 / 只在本机地图上显示）
/// 交给 `AppModel` 决定，引擎不关心。
@MainActor
final class SimulationEngine: ObservableObject {
    // MARK: 对外状态

    @Published private(set) var sample: SimulationSample?
    @Published private(set) var isRunning = false
    @Published private(set) var traveled: Double = 0
    @Published private(set) var trail: [LatLng] = []
    @Published private(set) var path: RoutePath?
    @Published private(set) var frameCount: Int = 0
    @Published private(set) var lastTickAt: Date?

    /// 每帧回调。AppModel 在这里分发到各个输出通道。
    var onSample: ((SimulationSample) -> Void)?

    // MARK: 可调参数（由 AppModel 从 settings 同步进来）

    var speedKPH: Double = 30
    var travelMode: TravelMode = .loop
    var jitterMeters: Double = 1.2

    // MARK: 内部

    private let tickInterval: TimeInterval = 0.1
    private let maxTrailCount = 4000
    private var direction: Double = 1
    private var ticker: Task<Void, Never>?
    private var manualVector: CGVector = .zero
    private var clock = Date()

    private var routeLength: Double {
        return path?.totalDistance ?? 0
    }

    var progress: Double {
        guard routeLength > 0 else { return 0 }
        return min(1, max(0, traveled / routeLength))
    }

    var hasRoute: Bool {
        return path?.isUsable == true
    }

    // MARK: - 路径

    /// 装载路径。`keepingPosition` 为 true 时尽量保持当前里程不跳变。
    func attach(_ newPath: RoutePath, keepingPosition: Bool = true) {
        let previousRatio = progress
        path = newPath
        guard newPath.isUsable else {
            traveled = 0
            direction = 1
            return
        }
        if keepingPosition {
            traveled = min(newPath.totalDistance, max(0, previousRatio * newPath.totalDistance))
        } else {
            traveled = 0
            direction = 1
            clearTrail()
        }
        if sample == nil, let start = newPath.point(at: traveled) {
            sample = SimulationSample(position: start.position, heading: start.heading, speed: 0)
        }
    }

    func detachPath() {
        path = nil
        traveled = 0
        direction = 1
    }

    // MARK: - 启停

    func start() {
        guard !isRunning else { return }
        guard hasRoute || sample != nil else { return }
        isRunning = true
        clock = Date()
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                let interval = self?.tickInterval ?? 0.1
                try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
                guard let self = self, !Task.isCancelled else { return }
                self.tick()
            }
        }
    }

    func pause() {
        isRunning = false
        ticker?.cancel()
        ticker = nil
    }

    /// 停止并回到起点。
    func reset() {
        pause()
        traveled = 0
        direction = 1
        clearTrail()
        frameCount = 0
        if let start = path?.point(at: 0) {
            let newSample = SimulationSample(position: start.position, heading: start.heading, speed: 0)
            sample = newSample
            onSample?(newSample)
        }
    }

    // MARK: - 手动干预

    /// 直接跳到某点。路线仍在，但里程归零（下次播放从起点重新开始）。
    func teleport(to target: LatLng) {
        guard target.isUsable else { return }
        traveled = 0
        direction = 1
        let newSample = SimulationSample(
            position: target,
            heading: sample?.heading ?? 0,
            speed: 0
        )
        sample = newSample
        clearTrail()
        appendTrail(target)
        onSample?(newSample)
    }

    /// 摇杆：dx 向右（东），dy 向下（南），范围 -1…1。
    func setManualVector(_ vector: CGVector) {
        manualVector = vector
    }

    /// 按「米 + 方位角」挪一步，供快捷按钮使用。
    func nudge(meters: Double, bearing: Double) {
        guard let origin = sample?.position, origin.isUsable else { return }
        let next = GeoMath.offset(origin, meters: meters, bearing: bearing)
        let newSample = SimulationSample(position: next, heading: bearing, speed: max(0, meters))
        sample = newSample
        onSample?(newSample)
        appendTrail(next)
        frameCount += 1
    }

    // MARK: - 主循环

    private func tick() {
        let now = Date()
        let delta = min(max(now.timeIntervalSince(clock), 0), 0.5)
        clock = now
        guard delta > 0 else { return }
        lastTickAt = now

        if manualVector.dx != 0 || manualVector.dy != 0 {
            applyManual(delta: delta)
            return
        }

        guard let path = path, path.isUsable else { return }

        let speed = max(0.4, speedKPH / 3.6)
        traveled += direction * speed * delta

        switch travelMode {
        case .loop:
            if routeLength > 1, traveled >= routeLength {
                traveled = traveled.truncatingRemainder(dividingBy: routeLength)
                clearTrail()
            }
        case .pingPong:
            if traveled >= routeLength {
                traveled = routeLength
                direction = -1
            } else if traveled <= 0 {
                traveled = 0
                direction = 1
            }
        case .once:
            if traveled >= routeLength {
                traveled = routeLength
                if let hit = path.point(at: routeLength) {
                    publish(hit.position, heading: hit.heading, speed: 0)
                }
                pause()
                return
            }
        }

        guard let hit = path.point(at: max(0, traveled)) else { return }
        publish(hit.position, heading: hit.heading, speed: speed)
        appendTrail(hit.position)
    }

    private func applyManual(delta: Double) {
        let magnitude = min(1, hypot(manualVector.dx, manualVector.dy))
        guard magnitude > 0.03 else { return }
        guard let origin = sample?.position, origin.isUsable else { return }

        let speed = 14.0 * magnitude
        let heading = (GeoMath.degrees(atan2(manualVector.dx, -manualVector.dy)) + 360)
            .truncatingRemainder(dividingBy: 360)
        let next = GeoMath.offset(origin, meters: speed * delta, bearing: heading)
        publish(next, heading: heading, speed: speed)
        appendTrail(next)
    }

    /// 加一点平滑漂移，避免坐标像被钉死在毫米级 —— 真实 GPS 不会这么干净。
    private func publish(_ position: LatLng, heading: Double, speed: Double) {
        var output = position
        if jitterMeters > 0.05 {
            let t = Date().timeIntervalSinceReferenceDate
            let radius = jitterMeters * (0.45 + 0.55 * abs(sin(t * 0.55)))
            let bearing = (t * 37).truncatingRemainder(dividingBy: 360)
            output = GeoMath.offset(position, meters: radius, bearing: bearing)
        }

        let newSample = SimulationSample(position: output, heading: heading, speed: speed)
        sample = newSample
        frameCount += 1
        onSample?(newSample)
    }

    private func appendTrail(_ point: LatLng) {
        if let last = trail.last, GeoMath.distance(last, point) < 2.5 {
            return
        }
        trail.append(point)
        if trail.count > maxTrailCount {
            trail.removeFirst(trail.count - maxTrailCount)
        }
    }

    private func clearTrail() {
        trail.removeAll(keepingCapacity: true)
    }
}
