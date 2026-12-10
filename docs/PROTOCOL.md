# GhostRoute 传输协议

两条通道各有一套极简协议，都用 JSON 描述位置帧，字段名尽量一致。

---

## 1. 越狱通道：状态文件

App → 文件 → 插件。没有网络、没有握手，只有一个约定好的路径和字段。

**路径**（按顺序尝试）：

1. `/var/mobile/Library/GhostRoute/state.json`
2. `/var/jb/var/mobile/Library/GhostRoute/state.json`
3. 兜底：`<App 容器>/Library/Application Support/GhostRoute/hook/state.json`（插件读不到，仅自检）

**写入节奏**：4 Hz（滑动窗口节流的是 0.22 s），停止时立即写一次 `active: false`。

**内容**：

```json
{
  "active": true,
  "lat": 31.230416,
  "lon": 121.473701,
  "heading": 87.5,
  "speed": 8.33,
  "ts": 1733836800.123,
  "source": "GhostRoute"
}
```

| 字段 | 类型 | 说明 |
| --- | --- | --- |
| `active` | bool | `false` 时插件立刻回到真实定位 |
| `lat` / `lon` | double | WGS-84 十进制度 |
| `heading` | double | 航向角，正北 0°，顺时针 |
| `speed` | double | m/s（插件直接塞进 `CLLocation.speed`） |
| `ts` | double | Unix 时间戳（秒），仅用于排错 |

写入后 App 会 post 一个 Darwin 通知 `com.ghostroute.locationChanged`；
插件目前不依赖它（每次回调都重新读文件），保留是为了将来做「立即生效」。

> 为什么是文件而不是 XPC：越狱插件注入在目标 App 的进程里，受该 App 的沙盒约束。
> 文件路径 + 一个 `com.apple.security.exception.files.absolute-path.read-write` 例外，
> 是兼容性最好的做法，而且 `cat` 一下就能排错。

---

## 2. 桌面通道：NDJSON over TCP

默认端口 `8765`，一条连接、双向、每行一个 JSON 对象（`\n` 分隔，UTF-8）。
刻意不用 WebSocket：少一层帧解析，`nc` 就能手工调试。

### 握手

连接建立后，**电脑端先发**：

```json
{"type":"hello","agent":"ghostroute","version":"1.1","backend":"dvt","connected":true}
```

`backend` 可能是 `dvt`（pymobiledevice3 直连）、`cli`（命令行兜底）或 `mock`（不连设备）。
`connected` 表示电脑端此刻是否已经连上 iPhone —— 它是 `false` 时 TCP 仍然可用，App 会继续推帧，
电脑端在后台重连设备，连上后自动恢复。

### 位置帧

App → 电脑，6 Hz（`CompanionLink` 内部节流到 0.16 s）：

```json
{"type":"location","lat":31.230416,"lon":121.473701,"heading":87.5,"speed":8.33,"ts":1733836800.123}
```

### 确认

电脑 → App，每 N 帧一次（默认 10）：

```json
{"type":"ack","count":118,"dropped":6,"device":true}
```

- `count`：**真的推到设备上**的累计帧数（不是收到的帧数）；
- `dropped`：因为链路慢而被丢弃的旧帧数 —— 不是错误，是背压；
- `device`：电脑端此刻是否连着设备。

App 直接用它刷新「推送 N 帧 / 丢 M」。

### 设备状态

电脑 → App，最多 2 秒一次（避免刷屏）：

```json
{"type":"status","device":false,"message":"等待设备连接（检查 USB 与开发者模式）"}
```

App 收到 `device: false` 时把状态显示为「已连电脑 · 等待设备」，仍然保持连接。

### 停止

App → 电脑：

```json
{"type":"clear"}
```

电脑端应调用 `LocationSimulation.clear()`，设备恢复真实定位。会收到一条 `ack`。

### 心跳

```json
{"type":"ping"}      // App → 电脑
{"type":"pong","count":120}   // 电脑 → App
```

### 错误

```json
{"type":"error","message":"bad location"}
```

常见原因：`pymobiledevice3` 没装、设备没连、没开开发者模式、DVT 端口被占用。
App 会把 `message` 显示在「设置 → 桌面桥接」下面。

### 约束

- 单行不超过 64 KB（服务端 `asyncio.start_server(limit=...)`）。
- 服务端**不排队**：推送线程只保留最新一帧，链路慢时旧帧直接丢弃并计入 `dropped`。
  位置流里旧帧没有价值，排队只会让画面越来越滞后。
- 字段缺失或类型不对时只回 `error`，不断连接。
- `clear` 会先清掉还没推送的帧，避免「停了又被旧帧拉回去」。

---

## 3. GPX

导入导出都是 GPX 1.1：

- 航点 → `<wpt lat lon>`，`<name>` 里放备注名；
- 轨迹 → `<trk><trkseg><trkpt lat lon><time>…`，`time` 按当前速度累加（仅用于让其他工具能算出配速）；
- 导入时同时接受 `wpt` / `rtept` / `trkpt`；`trkpt` 少于 2 个就退回用航点连直线。

导出文件既能在 Xcode 里当 *Simulate Location* 的 GPX 用，也能导入 Strava / GPSVisualizer 等工具。
