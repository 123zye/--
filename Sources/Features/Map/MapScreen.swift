import SwiftUI
import UIKit

struct MapScreen: View {
    @EnvironmentObject private var model: AppModel
    @State private var showJoystick = false

    var body: some View {
        ZStack(alignment: .top) {
            MapCanvas(
                waypoints: model.route.waypoints.map { $0.position },
                route: model.previewPath,
                trail: model.engine.trail,
                current: model.engine.sample?.position,
                focus: model.focus,
                showsTrail: model.settings.showTrail,
                onTap: { position in
                    model.teleport(to: position)
                },
                onLongPress: { position in
                    model.addWaypoint(at: position)
                }
            )
            .ignoresSafeArea()

            VStack(spacing: 10) {
                headerCard
                Spacer(minLength: 0)
                HStack(alignment: .bottom) {
                    if showJoystick {
                        JoystickView { vector in
                            model.engine.setManualVector(vector)
                        }
                        .transition(.scale(scale: 0.85).combined(with: .opacity))
                    }
                    Spacer(minLength: 0)
                    sideButtons
                }
                controlCard
            }
            .padding(.horizontal, 14)
            .padding(.top, 4)
            .padding(.bottom, 8)
            .animation(.spring(response: 0.32, dampingFraction: 0.82), value: showJoystick)
        }
        .overlay(alignment: .bottom) {
            if let toast = model.toast {
                ToastView(text: toast)
                    .padding(.bottom, 218)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: model.toast)
    }

    // MARK: - 顶部坐标条

    private var headerCard: some View {
        GlassCard(padding: 12) {
            HStack(spacing: 12) {
                Circle()
                    .fill(model.engine.isRunning ? Theme.accent : Color.white.opacity(0.25))
                    .frame(width: 8, height: 8)

                VStack(alignment: .leading, spacing: 3) {
                    Text(model.engine.sample?.position.localizedDisplay ?? "还没有位置 · 轻点地图选一个")
                        .font(.system(size: 13, weight: .medium, design: .monospaced))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text(statusText)
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.dimText)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)

                if model.settings.companionEnabled {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(model.companion.status.isOnline ? Theme.accent : Theme.amber)
                            .frame(width: 5, height: 5)
                        Text(model.companion.status.isOnline ? "桥接" : "未连")
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(Theme.dimText)
                    }
                }

                Button {
                    guard let position = model.engine.sample?.position else { return }
                    UIPasteboard.general.string = position.display
                    model.showToast("坐标已复制")
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.7))
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var statusText: String {
        if let warning = model.routeWarning {
            return warning
        }
        let mode = model.settings.travelMode.title
        let total = Fmt.distance(model.totalDistance)
        return "\(mode) · 全程 \(total) · 已走 \(Fmt.distance(model.engine.traveled)) · \(model.engine.frameCount) 帧"
    }

    // MARK: - 右侧悬浮按钮

    private var sideButtons: some View {
        VStack(spacing: 10) {
            CircleIconButton(symbol: "dpad", active: showJoystick) {
                showJoystick.toggle()
            }
            CircleIconButton(symbol: "location.fill") {
                model.focusOnCurrent()
            }
            CircleIconButton(symbol: "scope") {
                model.useRealLocationAsStart()
            }
            CircleIconButton(symbol: "bookmark.fill") {
                model.saveCurrentAsFavorite()
            }
        }
    }

    // MARK: - 底部控制卡

    private var controlCard: some View {
        GlassCard(padding: 14) {
            VStack(spacing: 12) {
                HStack(spacing: 14) {
                    Button(action: togglePlay) {
                        Image(systemName: model.engine.isRunning ? "pause.fill" : "play.fill")
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(.black)
                            .frame(width: 54, height: 54)
                            .background(Circle().fill(Theme.accent))
                    }
                    .buttonStyle(.plain)

                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(model.settings.travelMode.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                            Spacer()
                            Text(model.engine.isRunning ? "运行中" : "已暂停")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(model.engine.isRunning ? Theme.accent : Theme.dimText)
                        }
                        ProgressView(value: min(1, max(0, model.engine.progress)))
                            .tint(Theme.accent)
                        Text("\(Fmt.distance(model.engine.traveled)) / \(Fmt.distance(model.totalDistance))")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(Theme.dimText)
                    }

                    Button {
                        model.stop()
                        showJoystick = false
                    } label: {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.white.opacity(0.8))
                            .frame(width: 42, height: 42)
                            .background(Circle().fill(Color.white.opacity(0.10)))
                    }
                    .buttonStyle(.plain)
                }

                Divider().overlay(Theme.stroke)

                HStack(spacing: 10) {
                    Image(systemName: "speedometer")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.dimText)
                    Slider(value: $model.settings.speedKPH, in: 3...120, step: 1)
                        .tint(Theme.accent)
                    Text(Fmt.speed(model.settings.speedKPH))
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white)
                        .frame(width: 78, alignment: .trailing)
                }

                Picker("模式", selection: $model.settings.travelMode) {
                    ForEach(TravelMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                Text("轻点地图 = 传送　长按地图 = 加航点")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.dimText)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func togglePlay() {
        if model.engine.isRunning {
            model.pause()
        } else {
            model.start()
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }
}
