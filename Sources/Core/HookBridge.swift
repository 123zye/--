import CoreFoundation
import Foundation
import UIKit

/// 越狱通道：把每一帧坐标写成 JSON 文件，再发一个 Darwin 通知。
///
/// 为什么走文件而不是 XPC / 通知带 payload：
/// Darwin 通知不能携带数据，而 `CFPreferences` 跨进程读写要 App Group 或额外 entitlement。
/// 写一个双方都能读的文件最直接，调试时 `cat` 一下就知道 App 到底发了什么。
///
/// 非越狱设备上，App 沙盒不允许写 `/var/mobile/...`，`probe()` 会探测失败并降级为
/// `.localFallback`（文件写在自己容器里，仅用于自检，插件读不到）。
@MainActor
final class HookBridge: ObservableObject {
    enum Availability: Equatable {
        /// 还没探测
        case unknown
        /// 已就绪：路径可写，越狱插件能读到
        case ready(path: String)
        /// 只能写自己容器，插件读不到（非越狱设备的正常结果）
        case localFallback(path: String)
        /// 完全写不进去
        case unavailable(reason: String)

        var isUsableByTweak: Bool {
            if case .ready = self { return true }
            return false
        }

        var label: String {
            switch self {
            case .unknown:
                return "未探测"
            case .ready(let path):
                return "已就绪 · \(path)"
            case .localFallback:
                return "仅本机（插件不可见）"
            case .unavailable(let reason):
                return "不可用 · \(reason)"
            }
        }

        var symbol: String {
            switch self {
            case .ready: return "checkmark.seal.fill"
            case .localFallback: return "internaldrive"
            case .unavailable: return "exclamationmark.triangle.fill"
            case .unknown: return "questionmark.circle"
            }
        }
    }

    static let darwinNotification = "com.ghostroute.locationChanged"
    static let preferencesDomain = "com.ghostroute.hook"
    static let fileName = "state.json"

    @Published private(set) var availability: Availability = .unknown
    @Published private(set) var isJailbroken = false
    @Published private(set) var writeCount = 0

    private var stateURL: URL?
    private var lastWrite = Date.distantPast
    private var lastActive = false

    init() {
        detectJailbreak()
        probe()
    }

    var isUsableByTweak: Bool {
        return availability.isUsableByTweak
    }

    /// 重新探测（用户可能刚刚装了插件或换了安装方式）。
    func probe() {
        stateURL = nil
        availability = .unknown

        // 越狱路径优先：rootful 与 rootless(TrollStore/roothide) 两种前缀。
        let privileged = [
            "/var/mobile/Library/GhostRoute",
            "/var/jb/var/mobile/Library/GhostRoute",
            "/private/var/mobile/Library/GhostRoute"
        ]
        for path in privileged {
            if prepare(directory: path) {
                let url = URL(fileURLWithPath: path).appendingPathComponent(Self.fileName)
                stateURL = url
                availability = .ready(path: path)
                return
            }
        }

        let fallback = LocalStore.directory.appendingPathComponent("hook", isDirectory: true).path
        if prepare(directory: fallback) {
            stateURL = URL(fileURLWithPath: fallback).appendingPathComponent(Self.fileName)
            availability = .localFallback(path: fallback)
        } else {
            availability = .unavailable(reason: "沙盒不可写")
        }
    }

    private func prepare(directory path: String) -> Bool {
        let manager = FileManager.default
        do {
            try manager.createDirectory(atPath: path, withIntermediateDirectories: true)
        } catch {
            return false
        }
        let probeFile = (path as NSString).appendingPathComponent(".write-test")
        do {
            try Data("ok".utf8).write(to: URL(fileURLWithPath: probeFile), options: .atomic)
            try? manager.removeItem(atPath: probeFile)
            return true
        } catch {
            return false
        }
    }

    private func detectJailbreak() {
        let paths = [
            "/var/jb",
            "/Applications/Cydia.app",
            "/Applications/Sileo.app",
            "/Applications/Zebra.app",
            "/usr/sbin/sshd",
            "/usr/libexec/cydia",
            "/private/preboot"
        ]
        isJailbroken = paths.contains { FileManager.default.fileExists(atPath: $0) }
        if !isJailbroken, let url = URL(string: "cydia://"), UIApplication.shared.canOpenURL(url) {
            isJailbroken = true
        }
    }

    // MARK: - 写状态

    /// 写一帧。节流到 4 Hz —— 插件按 0.5 s 轮询，写再快也没有意义，反而耗电。
    func publish(_ sample: SimulationSample, force: Bool = false) {
        guard stateURL != nil else { return }
        let now = Date()
        if !force, lastActive, now.timeIntervalSince(lastWrite) < 0.22 {
            return
        }
        lastWrite = now
        lastActive = true
        write([
            "active": true,
            "lat": sample.latitude,
            "lon": sample.longitude,
            "heading": sample.heading,
            "speed": sample.speed,
            "ts": sample.timestamp,
            "source": "GhostRoute"
        ])
    }

    /// 停止模拟：让插件立刻回到真实定位。
    func clear() {
        guard stateURL != nil else { return }
        lastActive = false
        write([
            "active": false,
            "lat": 0,
            "lon": 0,
            "heading": 0,
            "speed": 0,
            "ts": Date().timeIntervalSince1970,
            "source": "GhostRoute"
        ])
    }

    private func write(_ payload: [String: Any]) {
        guard let url = stateURL else { return }
        do {
            let data = try JSONSerialization.data(withJSONObject: payload, options: [])
            try data.write(to: url, options: .atomic)
            writeCount += 1
            postDarwinNotification()
        } catch {
            availability = .unavailable(reason: error.localizedDescription)
        }
    }

    private func postDarwinNotification() {
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        let name = Self.darwinNotification as CFString
        CFNotificationCenterPostNotification(center, name, nil, nil, true)
    }
}
