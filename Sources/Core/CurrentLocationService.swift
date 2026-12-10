import CoreLocation
import Foundation

/// 只读一次真实位置，用来把路线起点放在「我现在在哪」。
///
/// 和 `SimulationEngine` 刻意解耦：模拟位置是「造出来的」，这里是「量出来的」，
/// 两者混在一起最容易写出「以为在模拟、其实在读真实 GPS」的 bug。
///
/// 权限只在用户点按钮时申请（`requestWhenInUseAuthorization`），拿到一次坐标就停，
/// 不做持续定位，也不后台定位 —— 对应 Info.plist 里那句 «仅在你主动点…时读取一次»。
@MainActor
final class CurrentLocationService: ObservableObject {
    @Published private(set) var isLocating = false
    @Published private(set) var authorization: CLAuthorizationStatus = .notDetermined

    private lazy var manager: CLLocationManager = {
        let manager = CLLocationManager()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        return manager
    }()

    private var completion: ((LatLng?) -> Void)?
    private var timeoutTask: Task<Void, Never>?

    var isAuthorized: Bool {
        return authorization == .authorizedWhenInUse || authorization == .authorizedAlways
    }

    /// 请求一次定位。无论成功、失败、被拒，`completion` 一定只回调一次。
    func requestOnce(completion: @escaping (LatLng?) -> Void) {
        guard !isLocating else { return }
        self.completion = completion
        isLocating = true

        let current = manager.authorizationStatus
        authorization = current

        switch current {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            manager.requestLocation()
        case .denied, .restricted:
            finish(nil)
        @unknown default:
            finish(nil)
        }

        // 兜底：室内或权限弹窗卡住时不要一直转圈。
        timeoutTask?.cancel()
        timeoutTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            guard !Task.isCancelled else { return }
            self?.finish(nil)
        }
    }

    func cancel() {
        timeoutTask?.cancel()
        finish(nil)
    }

    private func finish(_ position: LatLng?) {
        guard isLocating else { return }
        isLocating = false
        timeoutTask?.cancel()
        timeoutTask = nil
        let callback = completion
        completion = nil
        callback?(position)
    }
}

extension CurrentLocationService: CLLocationManagerDelegate {
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        authorization = manager.authorizationStatus
        guard isLocating else { return }
        if manager.authorizationStatus == .authorizedWhenInUse
            || manager.authorizationStatus == .authorizedAlways {
            manager.requestLocation()
        } else if manager.authorizationStatus == .denied
            || manager.authorizationStatus == .restricted {
            finish(nil)
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else {
            finish(nil)
            return
        }
        let position = LatLng(location)
        finish(position.isUsable ? position : nil)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        finish(nil)
    }
}
