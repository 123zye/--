import SwiftUI

struct SettingsScreen: View {
    @EnvironmentObject private var model: AppModel
    @State private var companionField = ""
    @State private var phoneAddress: NetworkInfo.InterfaceAddress?
    @State private var confirmReset = false

    var body: some View {
        NavigationStack {
            List {
                bridgeSection
                simulationSection
                hookSection
                aboutSection
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                companionField = model.settings.companionURL
                phoneAddress = NetworkInfo.wifiAddress()
            }
            .confirmationDialog("恢复默认设置？", isPresented: $confirmReset, titleVisibility: .visible) {
                Button("恢复默认", role: .destructive) {
                    model.settings = AppSettings()
                    companionField = model.settings.companionURL
                }
                Button("取消", role: .cancel) {}
            }
        }
    }

    // MARK: - 桌面桥接（主路径）

    private var bridgeSection: some View {
        Section {
            Toggle(
                "启用桌面桥接",
                isOn: Binding(
                    get: { model.settings.companionEnabled },
                    set: { model.setCompanionEnabled($0) }
                )
            )
            .tint(Theme.accent)

            TextField("例如 192.168.1.100:8765", text: $companionField)
                .font(.system(.footnote, design: .monospaced))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.numbersAndPunctuation)
                .submitLabel(.connect)
                .onChange(of: companionField) { _, newValue in
                    model.settings.companionURL = newValue
                }
                .onSubmit {
                    model.connectCompanion()
                }

            HStack(spacing: 12) {
                Button("连接") {
                    model.connectCompanion()
                }
                .font(.footnote)
                .tint(Theme.accent)

                Button("测试") {
                    model.testCompanion()
                }
                .font(.footnote)
                .tint(Theme.accent)

                Button("断开") {
                    model.disconnectCompanion()
                }
                .font(.footnote)
                .tint(Theme.dimText)

                Spacer(minLength: 0)

                Text(model.companion.status.label)
                    .font(.system(size: 10))
                    .foregroundStyle(companionTint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }

            StatusRow(
                symbol: model.companion.status.symbol,
                title: model.companion.status.isOnline ? "通道已建立" : "通道未建立",
                detail: companionDetail,
                tint: companionTint
            )

            if let message = model.companion.lastMessage, !message.isEmpty {
                Text(message)
                    .font(.caption2)
                    .foregroundStyle(Theme.dimText)
            }

            HStack(spacing: 6) {
                Image(systemName: "wifi")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.dimText)
                Text(phoneAddress.map { "本机 Wi-Fi \($0.display)" } ?? "本机 Wi-Fi 未连接")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Theme.dimText)
            }

            if let warning = subnetWarning {
                Text(warning)
                    .font(.caption2)
                    .foregroundStyle(Theme.amber)
            }
        } header: {
            Text("桌面桥接 · 推荐")
        } footer: {
            Text("电脑上运行 Companion/ghostroute_agent.py，手机与电脑同一 Wi-Fi。坐标经 TCP 交给电脑，再由电脑通过 USB 推进设备的开发者服务。断线会自动重连。")
        }
    }

    private var companionDetail: String {
        var parts: [String] = []
        if let backend = model.companion.backend {
            parts.append("后端 \(backend)")
        }
        parts.append(model.companion.deviceConnected ? "设备已连" : "设备未连")
        parts.append("已发 \(model.companion.queuedFrames)")
        parts.append("推送 \(model.companion.pushedFrames)")
        if model.companion.droppedFrames > 0 {
            parts.append("丢 \(model.companion.droppedFrames)")
        }
        return parts.joined(separator: " · ")
    }

    /// 手机和电脑不在同一网段时，连接必然失败，提前说清楚。
    /// 用手机自己的掩码长度去算两边网段 —— 校园网 /16 不会被误判。
    private var subnetWarning: String? {
        guard
            let local = phoneAddress,
            let phoneNetwork = NetworkInfo.networkPrefix(local.address, prefixLength: local.prefixLength),
            let host = CompanionLink.parseEndpoint(model.settings.companionURL)?.host,
            let hostNetwork = NetworkInfo.networkPrefix(host, prefixLength: local.prefixLength),
            phoneNetwork != hostNetwork
        else {
            return nil
        }
        return "手机在 \(phoneNetwork)，填的是 \(host)，不在同一网段。"
    }

    private var companionTint: Color {
        switch model.companion.status {
        case .online:
            return Theme.accent
        case .waiting, .connecting:
            return Theme.amber
        case .offline:
            return Theme.danger
        case .idle:
            return Theme.dimText
        }
    }

    // MARK: - 模拟本身

    private var simulationSection: some View {
        Section {
            Toggle("屏幕常亮", isOn: $model.settings.keepAwake)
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
            Text("模拟")
        } footer: {
            Text("iOS 会挂起后台的普通 App。锁屏后引擎会暂停，但已经推到电脑的位置会保持 —— 桌面桥接的一个额外好处。")
        }
    }

    // MARK: - 越狱通道（可选）

    private var hookSection: some View {
        Section {
            Toggle(
                "启用越狱注入",
                isOn: Binding(
                    get: { model.settings.hookEnabled },
                    set: { model.setHookEnabled($0) }
                )
            )
            .tint(Theme.accent)

            StatusRow(
                symbol: model.hook.availability.symbol,
                title: hookTitle,
                detail: hookDetail,
                tint: hookTint
            )

            HStack {
                Text("已写入")
                    .font(.caption)
                    .foregroundStyle(Theme.dimText)
                Spacer()
                Text("\(model.hook.writeCount) 帧")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(Theme.dimText)
                Button("重新探测") {
                    model.hook.probe()
                    model.showToast("已重新探测通道")
                }
                .font(.caption)
                .tint(Theme.accent)
            }
        } header: {
            Text("越狱插件 · 可选")
        } footer: {
            Text("只有装了 Tweaks/ 里的 GhostRouteHook 才有意义。未越狱设备上这里是「仅本机」，属正常现象，不影响桌面桥接。")
        }
    }

    private var hookTitle: String {
        switch model.hook.availability {
        case .ready:
            return "插件通道已就绪"
        case .localFallback:
            return "仅本机（插件读不到）"
        case .unavailable:
            return "通道不可用"
        case .unknown:
            return "未探测"
        }
    }

    private var hookDetail: String {
        switch model.hook.availability {
        case .ready(let path):
            return path + "/state.json"
        case .localFallback(let path):
            return "写在自己容器里：" + path
        case .unavailable(let reason):
            return reason
        case .unknown:
            return "点「重新探测」试试"
        }
    }

    private var hookTint: Color {
        switch model.hook.availability {
        case .ready:
            return Theme.accent
        case .localFallback:
            return Theme.amber
        case .unavailable:
            return Theme.danger
        case .unknown:
            return Theme.dimText
        }
    }

    // MARK: - 关于

    private var aboutSection: some View {
        Section {
            LabeledContent("版本", value: "1.1 (2)")
            LabeledContent("Bundle ID", value: "com.example.GhostRoute")
            LabeledContent("模拟频率", value: "10 Hz")
            LabeledContent("已出帧", value: "\(model.engine.frameCount)")

            Button("恢复默认设置", role: .destructive) {
                confirmReset = true
            }
            .font(.footnote)

            Text("本工具面向开发测试、位置隐私与教学演示。请勿用于游戏位置作弊、伪造打卡，或任何违反第三方服务条款与当地法律法规的用途。")
                .font(.caption2)
                .foregroundStyle(Theme.dimText)
                .fixedSize(horizontal: false, vertical: true)
        } header: {
            Text("关于")
        }
    }
}
