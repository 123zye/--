import Combine
import Foundation
import SwiftUI
import UIKit

/// 全局状态与业务编排。
///
/// 视图只跟它打交道；三个输出通道（越狱插件 / 桌面桥接 / 仅本机预览）
/// 的开关与失败处理都收敛在这里，视图不需要知道细节。
@MainActor
final class AppModel: ObservableObject {
    // MARK: 持久化状态

    @Published var settings: AppSettings {
        didSet { onSettingsChanged() }
    }

    @Published var route: RoutePlan {
        didSet { scheduleRouteSave() }
    }

    @Published var favorites: [SavedPlace] {
        didSet { LocalStore.save(favorites, "favorites") }
    }

    // MARK: 瞬时状态

    @Published var focus: MapFocus?
    @Published var toast: String?
    @Published var routeWarning: String?
    @Published var isBuildingRoute = false

    // MARK: 子对象

    let engine = SimulationEngine()
    let hook = HookBridge()
    let companion = CompanionLink()
    let search = PlaceSearch()
    let locationService = CurrentLocationService()

    private var cancellables: Set<AnyCancellable> = []
    private var toastTask: Task<Void, Never>?
    private var settingsSaveItem: DispatchWorkItem?
    private var routeSaveItem: DispatchWorkItem?
    private var buildGeneration = 0

    // MARK: - 生命周期

    init() {
        let loadedSettings = LocalStore.load(AppSettings.self, "settings") ?? AppSettings()
        settings = loadedSettings
        route = LocalStore.load(RoutePlan.self, "route") ?? RoutePlan()
        favorites = LocalStore.load([SavedPlace].self, "favorites") ?? []

        engine.speedKPH = loadedSettings.speedKPH
        engine.travelMode = loadedSettings.travelMode
        engine.jitterMeters = loadedSettings.jitterMeters

        engine.onSample = { [weak self] sample in
            self?.dispatch(sample)
        }

        mirrorChildChanges()
    }

    /// 子对象的状态变化要冒泡到 AppModel，否则只观察 AppModel 的视图不会刷新。
    private func mirrorChildChanges() {
        let publishers: [ObservableObjectPublisher] = [
            engine.objectWillChange,
            hook.objectWillChange,
            companion.objectWillChange,
            search.objectWillChange
        ]
        for publisher in publishers {
            publisher
                .sink { [weak self] _ in
                    self?.objectWillChange.send()
                }
                .store(in: &cancellables)
        }
    }

    func onAppear() {
        UIApplication.shared.isIdleTimerDisabled = settings.keepAwake
        if settings.companionEnabled, !companion.status.isOnline {
            companion.connect(raw: settings.companionURL)
        }
        if let start = route.sourcePoints.first {
            focus(on: start, spanMeters: max(900, GeoMath.spanMeters(of: route.sourcePoints)))
        }
        if engine.path == nil, route.sourcePoints.count >= 2 {
            Task { await rebuildRoute(keepingPosition: false) }
        }
    }

    func onScenePhase(_ phase: ScenePhase) {
        if phase == .background {
            flushSaves()
            if settings.hookEnabled, let sample = engine.sample {
                hook.publish(sample, force: true)
            }
        }
        if phase == .active {
            UIApplication.shared.isIdleTimerDisabled = settings.keepAwake
            if settings.companionEnabled {
                companion.kick()
            }
        }
    }

    // MARK: - 设置

    private func onSettingsChanged() {
        engine.speedKPH = settings.speedKPH
        engine.travelMode = settings.travelMode
        engine.jitterMeters = settings.jitterMeters
        UIApplication.shared.isIdleTimerDisabled = settings.keepAwake

        settingsSaveItem?.cancel()
        let snapshot = settings
        let item = DispatchWorkItem {
            LocalStore.save(snapshot, "settings")
        }
        settingsSaveItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: item)
    }

    private func scheduleRouteSave() {
        routeSaveItem?.cancel()
        let snapshot = route
        let item = DispatchWorkItem {
            LocalStore.save(snapshot, "route")
        }
        routeSaveItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: item)
    }

    func flushSaves() {
        LocalStore.save(settings, "settings")
        LocalStore.save(route, "route")
        LocalStore.save(favorites, "favorites")
    }

    // MARK: - 路径

    /// 重算路径。道路规划是网络请求，可能慢，所以走 async；用 generation 丢弃过期结果。
    func rebuildRoute(keepingPosition: Bool = true) async {
        buildGeneration += 1
        let generation = buildGeneration
        let points = route.sourcePoints

        guard points.count >= 2 else {
            engine.detachPath()
            routeWarning = nil
            return
        }

        if route.isTrackMode || !settings.followsRoads {
            engine.attach(RouteBuilder.straightPath(points), keepingPosition: keepingPosition)
            routeWarning = nil
            return
        }

        isBuildingRoute = true
        let waypoints = route.waypoints
        let result = await RouteBuilder.roadPath(waypoints)
        guard generation == buildGeneration else { return }
        isBuildingRoute = false
        routeWarning = result.warning
        engine.attach(result.path, keepingPosition: keepingPosition)

        if let start = result.path.coordinates.first, focus == nil {
            focus(on: start, spanMeters: GeoMath.spanMeters(of: result.path.coordinates))
        }
    }

    func rebuildRouteInBackground() {
        Task { await rebuildRoute() }
    }

    // MARK: - 编辑路线

    func addWaypoint(at position: LatLng, name: String = "") {
        guard position.isUsable else { return }
        if route.preferTrack {
            route.preferTrack = false
        }
        route.waypoints.append(Waypoint(position: position, name: name))
        showToast("已添加第 \(route.waypoints.count) 个航点")
        rebuildRouteInBackground()
    }

    func removeWaypoints(at offsets: IndexSet) {
        route.waypoints.remove(atOffsets: offsets)
        if route.preferTrack {
            route.preferTrack = false
        }
        rebuildRouteInBackground()
    }

    func moveWaypoints(from source: IndexSet, to destination: Int) {
        route.waypoints.move(fromOffsets: source, toOffset: destination)
        if route.preferTrack {
            route.preferTrack = false
        }
        rebuildRouteInBackground()
    }

    func reverseRoute() {
        route.waypoints.reverse()
        if !route.importedTrack.isEmpty {
            route.importedTrack.reverse()
        }
        rebuildRouteInBackground()
        showToast("路线已反向")
    }

    func clearRoute() {
        buildGeneration += 1
        route.waypoints.removeAll()
        route.importedTrack.removeAll()
        route.preferTrack = false
        engine.detachPath()
        engine.pause()
        routeWarning = nil
        showToast("路线已清空")
    }

    // MARK: - 播放

    func start() {
        Task {
            if !engine.hasRoute {
                await rebuildRoute(keepingPosition: false)
            }
            guard engine.hasRoute else {
                showToast("至少需要两个航点才能开始")
                return
            }
            engine.start()
            UIApplication.shared.isIdleTimerDisabled = settings.keepAwake
            showToast("开始模拟 · \(Fmt.speed(settings.speedKPH))")
        }
    }

    func pause() {
        engine.pause()
        showToast("已暂停，停在当前位置")
    }

    func stop() {
        engine.reset()
        hook.clear()
        companion.sendClear()
        showToast("已停止，设备恢复真实定位")
    }

    // MARK: - 地图操作

    func teleport(to position: LatLng) {
        guard position.isUsable else { return }
        engine.teleport(to: position)
        if settings.hookEnabled, let sample = engine.sample {
            hook.publish(sample, force: true)
        }
        focus(on: position, spanMeters: 1400)
    }

    func focus(on position: LatLng?, spanMeters: Double = 900) {
        guard let position = position, position.isUsable else { return }
        let generation = (focus?.generation ?? 0) + 1
        focus = MapFocus(position: position, spanMeters: spanMeters, generation: generation)
    }

    func focusOnCurrent() {
        guard let sample = engine.sample else {
            showToast("还没有位置")
            return
        }
        focus(on: sample.position, spanMeters: 900)
    }

    /// 把「我现在在哪」作为起点。只读一次真实位置，不做持续定位。
    func useRealLocationAsStart() {
        locationService.requestOnce { [weak self] position in
            guard let self = self else { return }
            guard let position = position, position.isUsable else {
                self.showToast("拿不到真实位置，去系统设置里检查定位权限")
                return
            }
            self.teleport(to: position)
            self.showToast("起点已设为你的当前位置")
        }
    }

    // MARK: - 收藏

    func saveCurrentAsFavorite() {
        guard let sample = engine.sample else {
            showToast("先在地图上点一个位置")
            return
        }
        saveFavorite(name: "收藏 \(favorites.count + 1)", position: sample.position)
    }

    func saveFavorite(name: String, position: LatLng) {
        guard position.isUsable else { return }
        favorites.insert(SavedPlace(name: name, position: position), at: 0)
        showToast("已收藏 \(name)")
    }

    func deleteFavorites(at offsets: IndexSet) {
        favorites.remove(atOffsets: offsets)
    }

    // MARK: - 输出通道

    func setHookEnabled(_ enabled: Bool) {
        settings.hookEnabled = enabled
        if enabled {
            hook.probe()
            if let sample = engine.sample {
                hook.publish(sample, force: true)
            }
        } else {
            hook.clear()
        }
    }

    func setCompanionEnabled(_ enabled: Bool) {
        settings.companionEnabled = enabled
        if enabled {
            companion.connect(raw: settings.companionURL)
        } else {
            companion.sendClear()
            companion.disconnect()
        }
    }

    func connectCompanion() {
        companion.connect(raw: settings.companionURL)
    }

    func disconnectCompanion() {
        companion.sendClear()
        companion.disconnect()
        settings.companionEnabled = false
    }

    func testCompanion() {
        if companion.status.isOnline {
            companion.ping()
            showToast("已发送心跳，等电脑端回应")
        } else {
            connectCompanion()
            showToast("正在连接 \(settings.companionURL)")
        }
    }

    // MARK: - GPX

    func exportGPXText() -> String {
        return GPXCodec.export(route, speedKPH: settings.speedKPH)
    }

    func importGPX(from url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped { url.stopAccessingSecurityScopedResource() }
        }
        do {
            let data = try Data(contentsOf: url)
            let payload = try GPXCodec.parse(data: data)
            route.name = url.deletingPathExtension().lastPathComponent
            route.importedTrack = payload.track
            route.preferTrack = payload.track.count >= 2
            if route.waypoints.isEmpty {
                route.waypoints = payload.waypoints
            }
            Task { await rebuildRoute(keepingPosition: false) }
            focus(on: payload.track.first ?? payload.waypoints.first?.position,
                  spanMeters: max(900, GeoMath.spanMeters(of: payload.track)))
            showToast("已导入 \(payload.track.count) 个轨迹点")
        } catch {
            showToast("导入失败：\(error.localizedDescription)")
        }
    }

    // MARK: - 提示

    func showToast(_ text: String) {
        toast = text
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            guard !Task.isCancelled else { return }
            self?.toast = nil
        }
    }

    // MARK: - 分发

    private func dispatch(_ sample: SimulationSample) {
        if settings.hookEnabled {
            hook.publish(sample)
        }
        if settings.companionEnabled {
            companion.send(sample)
        }
    }

    // MARK: - 派生数据

    var previewPath: [LatLng] {
        if let path = engine.path, path.isUsable {
            return path.coordinates
        }
        return route.sourcePoints
    }

    var totalDistance: Double {
        if let path = engine.path, path.isUsable {
            return path.totalDistance
        }
        return GeoMath.length(of: route.sourcePoints)
    }
}
