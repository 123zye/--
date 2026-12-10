import Foundation
import Network

/// 桌面桥接通道。
///
/// 非越狱设备上，App 自己没有任何办法改系统定位 —— 这是 iOS 的安全模型决定的。
/// 业界通行的做法是：手机 App 当遥控器，电脑上用 USB 把坐标推进设备的开发者服务
/// （`pymobiledevice3 developer dvt simulate-location`）。
///
/// 这里实现的是遥控侧：一条到电脑的 TCP 长连接，按行 JSON（NDJSON）通信。
/// 断线会自动重连（指数退避），所以电脑端重启 agent、拔插数据线都不用在手机上手动点。
/// 协议见 docs/PROTOCOL.md。
@MainActor
final class CompanionLink: ObservableObject {
    enum Status: Equatable {
        case idle
        case connecting
        /// TCP 已通，电脑端也连上了设备
        case online(String)
        /// TCP 已通，但电脑端还没连上设备（USB 没插好 / 开发者模式没开）
        case waiting(String)
        case offline(String)

        var label: String {
            switch self {
            case .idle: return "未连接"
            case .connecting: return "连接中…"
            case .online(let endpoint): return "已连接 \(endpoint)"
            case .waiting(let reason): return "已连电脑 · \(reason)"
            case .offline(let reason): return "断开：\(reason)"
            }
        }

        /// TCP 层是否通。waiting 也算通 —— 帧已经在往电脑送了。
        var isOnline: Bool {
            switch self {
            case .online, .waiting: return true
            case .idle, .connecting, .offline: return false
            }
        }

        var symbol: String {
            switch self {
            case .idle: return "cable.connector"
            case .connecting: return "arrow.triangle.2.circlepath"
            case .online: return "checkmark.seal.fill"
            case .waiting: return "exclamationmark.circle.fill"
            case .offline: return "exclamationmark.triangle.fill"
            }
        }
    }

    @Published private(set) var status: Status = .idle
    /// App 自己发出去的帧数。
    @Published private(set) var queuedFrames = 0
    /// 电脑确认已经推到设备上的帧数。
    @Published private(set) var pushedFrames = 0
    @Published private(set) var droppedFrames = 0
    @Published private(set) var deviceConnected = false
    @Published private(set) var backend: String?
    @Published private(set) var lastMessage: String?

    // 连接意图：区分「用户手动断开」和「网络自己断的」，后者才自动重连。
    private var wantsConnection = false
    private var endpointHost = ""
    private var endpointPort: NWEndpoint.Port?
    private var endpointText = ""

    private var connection: NWConnection?
    private let queue = DispatchQueue(label: "com.ghostroute.companion")
    private var buffer = Data()
    private var lastSent = Date.distantPast

    private var attempt = 0
    private var retryTask: Task<Void, Never>?

    // MARK: - 地址解析

    /// 接受 `192.168.1.5:8765`、`ws://192.168.1.5:8765/`、`host` 三种写法。
    static func parseEndpoint(_ raw: String) -> (host: String, port: UInt16)? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        for prefix in ["ws://", "wss://", "http://", "https://", "tcp://"] {
            if text.lowercased().hasPrefix(prefix) {
                text.removeFirst(prefix.count)
            }
        }
        if let slash = text.firstIndex(of: "/") {
            text = String(text[text.startIndex..<slash])
        }
        guard !text.isEmpty else { return nil }

        let parts = text.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: true)
        guard let host = parts.first, !host.isEmpty else { return nil }
        if parts.count == 1 {
            return (String(host), 8765)
        }
        guard let port = UInt16(parts[1]), port > 0 else { return nil }
        return (String(host), port)
    }

    // MARK: - 连接

    func connect(raw: String) {
        guard let parsed = Self.parseEndpoint(raw), let port = NWEndpoint.Port(rawValue: parsed.port) else {
            status = .offline("地址格式应为 host:port")
            return
        }
        endpointHost = parsed.host
        endpointPort = port
        endpointText = "\(parsed.host):\(parsed.port)"
        wantsConnection = true
        attempt = 0
        open()
    }

    /// 回到前台或用户点「重连」时调用：只有在确实没连上、又没有待执行的重试时才立即拨号。
    func kick() {
        guard wantsConnection, !status.isOnline, retryTask == nil else { return }
        open()
    }

    func disconnect() {
        wantsConnection = false
        retryTask?.cancel()
        retryTask = nil
        teardownConnection()
        queuedFrames = 0
        pushedFrames = 0
        droppedFrames = 0
        deviceConnected = false
        backend = nil
        status = .idle
    }

    private func open() {
        retryTask?.cancel()
        retryTask = nil
        teardownConnection()

        guard wantsConnection, let port = endpointPort, !endpointHost.isEmpty else { return }

        status = .connecting
        let connection = NWConnection(
            host: NWEndpoint.Host(endpointHost),
            port: port,
            using: .tcp
        )
        self.connection = connection

        connection.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                guard let self = self else { return }
                self.handle(state: state)
            }
        }
        connection.start(queue: queue)
        receive(on: connection)
    }

    private func teardownConnection() {
        connection?.stateUpdateHandler = nil
        connection?.cancel()
        connection = nil
        buffer.removeAll(keepingCapacity: true)
    }

    private func scheduleReconnect(_ reason: String) {
        guard wantsConnection else { return }
        retryTask?.cancel()
        attempt = min(attempt + 1, 6)
        let delay = min(30.0, pow(1.8, Double(attempt)))
        lastMessage = "\(reason)，\(Int(delay.rounded())) 秒后重试"
        retryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled, let self = self, self.wantsConnection else { return }
            self.retryTask = nil
            self.open()
        }
    }

    // MARK: - 发送

    /// 每帧都会调用，但只按 6 Hz 发出去 —— DVT 那条链路没必要 10 Hz。
    func send(_ sample: SimulationSample) {
        guard status.isOnline else { return }
        let now = Date()
        guard now.timeIntervalSince(lastSent) >= 0.16 else { return }
        lastSent = now
        sendFrame([
            "type": "location",
            "lat": sample.latitude,
            "lon": sample.longitude,
            "heading": sample.heading,
            "speed": sample.speed,
            "ts": sample.timestamp
        ])
    }

    /// 停止时通知电脑端清除模拟（设备会回到真实定位）。
    func sendClear() {
        guard status.isOnline else { return }
        sendFrame(["type": "clear"])
    }

    func ping() {
        guard status.isOnline else { return }
        sendFrame(["type": "ping"])
    }

    private func sendHello() {
        sendFrame([
            "type": "hello",
            "client": "GhostRoute",
            "version": "1.0"
        ])
    }

    private func sendFrame(_ object: [String: Any]) {
        guard let connection = connection else { return }
        guard var data = try? JSONSerialization.data(withJSONObject: object) else { return }
        data.append(0x0A)
        connection.send(content: data, completion: .contentProcessed { _ in })
        if object["type"] as? String == "location" {
            queuedFrames += 1
        }
    }

    // MARK: - 接收

    nonisolated private func receive(on connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            if let data = data, !data.isEmpty {
                Task { @MainActor in
                    self?.consume(data)
                }
            }
            if error != nil || isComplete {
                Task { @MainActor in
                    self?.handleDrop()
                }
                return
            }
            self?.receive(on: connection)
        }
    }

    private func consume(_ data: Data) {
        buffer.append(data)
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = buffer[buffer.startIndex..<newline]
            buffer.removeSubrange(buffer.startIndex...newline)
            guard !line.isEmpty else { continue }
            if let object = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any] {
                handle(message: object)
            }
        }
        if buffer.count > 64 * 1024 {
            buffer.removeAll(keepingCapacity: true)
        }
    }

    private func handle(message object: [String: Any]) {
        switch object["type"] as? String {
        case "hello":
            backend = object["backend"] as? String
            deviceConnected = object["connected"] as? Bool ?? false
            lastMessage = "桥接就绪 · \(backend ?? "未知后端")"
            refreshDeviceStatus()
        case "ack":
            if let count = object["count"] as? Int {
                pushedFrames = count
            }
            if let dropped = object["dropped"] as? Int {
                droppedFrames = dropped
            }
            if let device = object["device"] as? Bool {
                deviceConnected = device
                refreshDeviceStatus()
            }
        case "status":
            deviceConnected = object["device"] as? Bool ?? false
            if let message = object["message"] as? String {
                lastMessage = message
            }
            refreshDeviceStatus()
        case "error":
            lastMessage = object["message"] as? String ?? "电脑端报错"
        case "pong":
            lastMessage = "心跳正常"
        default:
            break
        }
    }

    private func refreshDeviceStatus() {
        guard status.isOnline else { return }
        if deviceConnected {
            status = .online(endpointText)
        } else {
            status = .waiting("等待设备（检查 USB 与开发者模式）")
        }
    }

    private func handle(state: NWConnection.State) {
        switch state {
        case .ready:
            attempt = 0
            status = .online(endpointText)
            sendHello()
        case .waiting(let error):
            status = .offline(error.localizedDescription)
            scheduleReconnect("连不上 \(endpointText)")
        case .failed(let error):
            teardownConnection()
            status = .offline(error.localizedDescription)
            scheduleReconnect(error.localizedDescription)
        case .cancelled:
            if wantsConnection {
                scheduleReconnect("连接被关闭")
            }
        default:
            break
        }
    }

    private func handleDrop() {
        guard status.isOnline || status == .connecting else { return }
        teardownConnection()
        status = .offline("对端关闭")
        scheduleReconnect("电脑端断开")
    }
}
