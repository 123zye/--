import SwiftUI
import UniformTypeIdentifiers

struct RouteScreen: View {
    @EnvironmentObject private var model: AppModel

    @State private var isImporting = false
    @State private var isExporting = false
    @State private var exportDocument: GPXDocument?
    @State private var confirmClear = false

    var body: some View {
        NavigationStack {
            List {
                summarySection
                waypointSection
                movementSection
                gpxSection
                warningSection
                actionSection
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle("路线")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    EditButton()
                        .tint(Theme.accent)
                }
            }
            .fileImporter(
                isPresented: $isImporting,
                allowedContentTypes: [.gpxRoute, .xml]
            ) { result in
                switch result {
                case .success(let url):
                    model.importGPX(from: url)
                case .failure(let error):
                    model.showToast("导入失败：\(error.localizedDescription)")
                }
            }
            .fileExporter(
                isPresented: $isExporting,
                document: exportDocument,
                contentType: .xml,
                defaultFilename: exportFilename
            ) { result in
                switch result {
                case .success:
                    model.showToast("GPX 已导出")
                case .failure(let error):
                    model.showToast("导出失败：\(error.localizedDescription)")
                }
            }
            .confirmationDialog("清空这条路线？", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("清空", role: .destructive) {
                    model.clearRoute()
                }
                Button("取消", role: .cancel) {}
            }
        }
    }

    private var exportFilename: String {
        let base = model.route.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return (base.isEmpty ? "GhostRoute" : base) + ".gpx"
    }

    // MARK: - 概览

    private var summarySection: some View {
        Section {
            HStack(spacing: 8) {
                MetricTile(
                    title: "总长",
                    value: Fmt.distance(model.totalDistance),
                    symbol: "ruler"
                )
                MetricTile(
                    title: "预计用时",
                    value: Fmt.eta(distance: model.totalDistance, speedKPH: model.settings.speedKPH),
                    symbol: "clock"
                )
                MetricTile(
                    title: "航点",
                    value: "\(model.route.waypoints.count)",
                    symbol: "mappin.and.ellipse"
                )
            }
            .listRowInsets(EdgeInsets(top: 6, leading: 10, bottom: 6, trailing: 10))
            .listRowBackground(Color.clear)
        }
    }

    // MARK: - 航点

    private var waypointSection: some View {
        Section {
            if model.route.waypoints.isEmpty {
                Text("在地图上长按添加航点，或到「地点」里搜索后点「加航点」。")
                    .font(.footnote)
                    .foregroundStyle(Theme.dimText)
            }

            ForEach(Array(model.route.waypoints.enumerated()), id: \.element.id) { index, waypoint in
                Button {
                    model.focus(on: waypoint.position)
                } label: {
                    HStack(spacing: 12) {
                        Text("\(index + 1)")
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .foregroundStyle(Theme.accent)
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(Theme.accent.opacity(0.16)))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(waypoint.displayName)
                                .font(.subheadline)
                                .foregroundStyle(.white)
                            Text(waypoint.position.display)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(Theme.dimText)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "location.viewfinder")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.dimText)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .onMove { source, destination in
                model.moveWaypoints(from: source, to: destination)
            }
            .onDelete { offsets in
                model.removeWaypoints(at: offsets)
            }

            HStack {
                Button {
                    model.focusOnCurrent()
                    model.showToast("在地图上长按即可添加航点")
                } label: {
                    Label("加航点", systemImage: "plus")
                }
                Spacer()
                Button {
                    model.reverseRoute()
                } label: {
                    Label("反向", systemImage: "arrow.left.arrow.right")
                }
                .disabled(model.route.sourcePoints.count < 2)
            }
            .font(.footnote)
            .buttonStyle(.borderless)
            .tint(Theme.accent)
        } header: {
            Text("航点")
        } footer: {
            Text("右上角「编辑」可以拖动排序、左滑删除。")
        }
    }

    // MARK: - 移动参数

    private var movementSection: some View {
        Section {
            Picker("走完以后", selection: $model.settings.travelMode) {
                ForEach(TravelMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("速度")
                    Spacer()
                    Text(Fmt.speed(model.settings.speedKPH))
                        .font(.system(size: 13, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Theme.accent)
                }
                Slider(value: $model.settings.speedKPH, in: 3...120, step: 1)
                    .tint(Theme.accent)
                Text(model.settings.travelMode.detail)
                    .font(.caption2)
                    .foregroundStyle(Theme.dimText)
            }

            Toggle("按道路规划", isOn: $model.settings.followsRoads)
                .onChange(of: model.settings.followsRoads) { _, _ in
                    model.rebuildRouteInBackground()
                }

            Toggle("显示已走轨迹", isOn: $model.settings.showTrail)

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("坐标抖动")
                    Spacer()
                    Text(String(format: "%.1f m", model.settings.jitterMeters))
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundStyle(Theme.dimText)
                }
                Slider(value: $model.settings.jitterMeters, in: 0...5, step: 0.1)
                    .tint(Theme.accent)
            }
        } header: {
            Text("移动")
        } footer: {
            Text("抖动让轨迹看起来更像真实 GPS；做定位测试时建议设成 0，结果才好比对。")
        }
    }

    // MARK: - GPX

    private var gpxSection: some View {
        Section {
            Button {
                exportDocument = GPXDocument(text: model.exportGPXText())
                isExporting = true
            } label: {
                Label("导出 GPX", systemImage: "square.and.arrow.up")
            }

            Button {
                isImporting = true
            } label: {
                Label("导入 GPX 轨迹", systemImage: "square.and.arrow.down")
            }

            if model.route.isTrackMode {
                HStack {
                    Label("轨迹模式", systemImage: "waveform.path")
                    Spacer()
                    Text("\(model.route.importedTrack.count) 点")
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(Theme.dimText)
                }
                Button("切回航点模式") {
                    model.route.preferTrack = false
                    model.rebuildRouteInBackground()
                }
                .font(.footnote)
                .tint(Theme.accent)
            }
        } header: {
            Text("GPX")
        } footer: {
            Text("导出的文件可以在 Xcode 里当 GPX 模拟位置用，也能导入其他地图工具。")
        }
    }

    @ViewBuilder
    private var warningSection: some View {
        if let warning = model.routeWarning {
            Section {
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(Theme.amber)
            }
        }
        if model.isBuildingRoute {
            Section {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("正在按道路规划…")
                        .font(.footnote)
                        .foregroundStyle(Theme.dimText)
                }
            }
        }
    }

    // MARK: - 执行

    private var actionSection: some View {
        Section {
            if model.engine.isRunning {
                Button {
                    model.pause()
                } label: {
                    Label("暂停", systemImage: "pause.fill")
                }
                .tint(Theme.accent)
            } else {
                Button {
                    model.start()
                } label: {
                    Label("开始模拟", systemImage: "play.fill")
                }
                .tint(Theme.accent)
            }

            Button(role: .destructive) {
                model.stop()
            } label: {
                Label("停止并恢复真实定位", systemImage: "stop.fill")
            }

            Button(role: .destructive) {
                confirmClear = true
            } label: {
                Label("清空路线", systemImage: "trash")
            }
        } footer: {
            Text("「开始」只驱动模拟引擎；能否真正改变系统定位，取决于「设置」里哪条输出通道可用。")
        }
    }
}
