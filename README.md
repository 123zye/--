# GhostRoute · 幽灵路线

一个 iOS 上的**虚拟定位 + 虚拟路线**工具：地图上点一个点就传送，画一条路线就按设定的速度和模式跑，支持 GPX 导入导出。

SwiftUI + MapKit + Network，纯原生、无第三方依赖、无后端。

<p align="center">
  <img src="Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png" width="128" alt="GhostRoute 图标">
</p>

---

## 先把能力边界说清楚

iOS 不允许普通 App 修改系统定位 —— 这是安全模型，不是权限没申请。所以「一个 ipa 装上去就能全系统改定位」在未越狱设备上**不存在**。

可行的只有三条路，本项目三条都实现了，用哪条取决于你的设备：

| 场景 | 能改系统定位吗 | 需要什么 | 本项目对应 |
| --- | --- | --- | --- |
| 未越狱，只有这个 ipa | ❌ 只能在本 App 内预览 | — | 界面 + 引擎本身 |
| 未越狱 + 一台电脑 | ✅ 全系统 | 开发者模式 + USB + `pymobiledevice3` | `Companion/` 桌面桥接 |
| 越狱 / TrollStore | ✅ 全系统，不需要电脑 | Theos 编译的 `.deb` | `Tweaks/` 插件 |

市面上那些「iOS 虚拟定位」商业软件，Linux/Windows 客户端干的就是第二行的事：手机 App 只是遥控器，真正把坐标推进设备的是电脑。
本项目的桌面桥接就是这个角色的开源实现。

> 一句话：**ipa 负责交互和路线计算，电脑或越狱插件负责让它变成"系统定位"。**

---

## 功能

| 模块 | 已实现 |
| --- | --- |
| 定位 | 地图轻点传送、长按加航点、摇杆手动挪动、坐标复制、收藏地点、"以我的真实位置为起点"（只读一次） |
| 路线 | 多航点、拖动排序、反向、自动按道路规划（`MKDirections`）、失败自动退回直线 |
| 模拟 | 3–120 km/h 连续调速、10 Hz 出帧、循环 / 往返 / 单程、进度与里程、坐标抖动 |
| 轨迹 | 实时绘制已走轨迹（虚线）、可关闭、上限 4000 点 |
| 地点 | 联想搜索 + 结果解析、一键传送 / 加航点 / 收藏 |
| GPX | 导入轨迹或航点、导出带时间戳的 GPX 1.1 |
| 输出 | 桌面 TCP 通道（断线自动重连、设备热插拔、背压丢帧）、越狱文件通道，可同时开，状态都在设置页可见 |
| 其他 | 深色界面、屏幕常亮、全部状态本地持久化 |

刻意没做的事：不持续读取真实定位（只有你点「以我的真实位置为起点」时读一次）、不上传任何数据、不做账号、不碰第三方游戏的反作弊。

---

## 目录结构

```
GhostRoute/
├── project.yml                       # XcodeGen 工程描述
├── Resources/
│   ├── Info.plist                    # 本地网络权限、启动屏、文件共享
│   ├── GhostRoute-Jailbreak.entitlements  # 仅越狱版构建使用
│   └── Assets.xcassets/              # AppIcon / AccentColor / LaunchBackground
├── Sources/
│   ├── App/
│   │   ├── GhostRouteApp.swift       # 入口
│   │   ├── RootView.swift            # 四个 Tab
│   │   └── AppModel.swift            # 全局状态 + 业务编排（视图只跟它打交道）
│   ├── Models/
│   │   ├── LocationModels.swift      # LatLng / SimulationSample / SavedPlace
│   │   └── RouteModels.swift         # TravelMode / Waypoint / RoutePlan / AppSettings
│   ├── Core/
│   │   ├── GeoMath.swift             # Haversine、方位角、球面正算
│   │   ├── RoutePath.swift           # 折线 + 按里程二分取点
│   │   ├── RouteBuilder.swift        # MKDirections 分段规划与拼接
│   │   ├── SimulationEngine.swift    # 10 Hz 引擎（核心）
│   │   ├── HookBridge.swift          # 越狱通道：写文件 + Darwin 通知
│   │   ├── CompanionLink.swift       # 桌面通道：NWConnection + NDJSON
│   │   ├── PlaceSearch.swift         # 联想 + 解析
│   │   ├── CurrentLocationService.swift # 只读一次真实位置（起点用）
│   │   ├── NetworkInfo.swift         # 本机 Wi-Fi 地址（排障用）
│   │   ├── GPXCodec.swift            # GPX 读写
│   │   ├── Persistence.swift         # 一个模型一个 JSON
│   │   └── Formatters.swift          # 显示格式
│   └── Features/
│       ├── Map/                      # MapCanvas(MKMapView 包装) + MapScreen
│       ├── Route/                    # 路线页、地点页、GPXDocument
│       ├── Settings/                 # 设置页（通道状态都在这）
│       └── Common/                   # 主题、卡片、摇杆
├── Tweaks/GhostRouteHook/            # Theos 插件（Hook CLLocationManager）
├── Companion/ghostroute_agent.py     # 电脑端桥接（pymobiledevice3）
├── Companion/start_agent.bat         # Windows 一键启动（查 Python/装依赖/放行防火墙/启动）
├── Companion/*_autostart.bat         # Windows 开机自启 安装/卸载
├── scripts/
│   ├── build_ipa.sh                  # macOS 上打包 .ipa
│   └── validate.py                   # 静态自检，不需要 Xcode
├── Tools/make_icon.py                # 生成 1024 图标
├── docs/PROTOCOL.md                  # 两条通道的协议
└── docs/DESKTOP_BRIDGE.md            # 桌面桥接保姆级步骤 + 故障排查
```

---

## 构建

### 环境

- macOS + Xcode 15 或更新（部署目标 iOS 17.0）
- [XcodeGen](https://github.com/yonaskolb/XcodeGen)：`brew install xcodegen`
- 真机运行需要 Apple 开发者账号（免费账号即可，7 天签名）

### 方式 A：XcodeGen（推荐）

```bash
cd GhostRoute
xcodegen generate
open GhostRoute.xcodeproj
```

然后在 Xcode 里：

1. 选 `GhostRoute` target → **Signing & Capabilities** → 选 Team；Bundle ID 被占用就改一个唯一的。
2. 选真机运行。模拟器能看界面，但没什么意义（模拟器的定位本来就能随便改）。

### 方式 B：不想装 XcodeGen

新建一个 iOS App 工程（SwiftUI、名 `GhostRoute`），把 `Sources/` 下所有 `.swift` 拖进去（勾选 *Copy items if needed*、保持目录分组），再用本仓库的 `Resources/Info.plist` 替换工程自带的，`Assets.xcassets` 同理。

### 打包 .ipa

```bash
TEAM_ID=ABCDE12345 bash scripts/build_ipa.sh          # 签名 + 导出 development ipa
bash scripts/build_ipa.sh --unsigned                  # 不签名，只打包 Payload
```

产物在 `build/ipa/`。也可以用 `make ipa` / `make unsigned` / `make check`。

---

## 三条通道怎么开

### ① 仅本机预览（默认，任何设备都能用）

不需要配置。地图上的圆点、路线、轨迹都由 `SimulationEngine` 驱动，用来规划路线、验证 GPX、给别人演示都够用。
它**不会**改变系统定位，也不会影响其他 App —— 这是预期行为。

### ② 桌面桥接（未越狱设备改系统定位的正确姿势）

**这是本项目的主路径**，保姆级步骤见 **[docs/DESKTOP_BRIDGE.md](docs/DESKTOP_BRIDGE.md)**（含 Windows / macOS 的驱动、防火墙、逐条故障排查）。三步概览：

```bash
# 1. 电脑装依赖
python3 -m pip install -U pymobiledevice3   # Windows 用：py -3.11 -m pip install -U pymobiledevice3
# 2. 看 IP，然后启动
python3 Companion/ghostroute_agent.py --info
python3 Companion/ghostroute_agent.py
```

3. 手机开 **开发者模式** 并信任电脑，USB 连上；打开 GhostRoute → **设置 → 桌面桥接** 确认地址，开关默认已打开。

> 仓库里的默认地址预置为 `172.20.10.2:8765` —— 这是 **iPhone 开个人热点、电脑用 USB 共享网络** 时电脑的固定地址。
> 这个组合最省事：手机和电脑是直连的，不需要同一个路由器，也不受「AP 隔离」影响。
> 用普通 Wi-Fi 的话，改成 `--info` 打出来的地址（或改 `AppSettings.companionURL` 默认值）。
> App 的设置页会显示手机自己的 Wi-Fi 地址 + 掩码，填的地址不在同一网段时直接告警。

第一次连接时 iOS 会问「允许查找本地网络设备」，**必须点允许**（点错了去 设置 → 隐私与安全性 → 本地网络 里补）。
之后 App 显示「已连接 · 后端 dvt」，地图上每一次传送、每一帧路线都会经电脑推进设备。

断线会自动重连（指数退避，最长 30 s）：电脑端重启 agent、拔插数据线都不用在手机上重新点。
电脑端连上手机之前，App 显示「已连电脑 · 等待设备」，仍然保持连接。

### ③ 越狱插件（不需要电脑）

```bash
cd Tweaks/GhostRouteHook
export THEOS=~/theos
make package                          # rootful
make package THEOS_PACKAGE_SCHEME=rootless   # rootless（Dopamine/TrollStore 环境常见）
```

装包后重启目标 App 即可。插件会读 `/var/mobile/Library/GhostRoute/state.json`，
只要 App 里「越狱注入」是开的、并且引擎在跑，目标 App 拿到的就是模拟坐标；App 里点「停止」会写 `active: false`，定位立刻恢复真实。

iOS 16+ 需要 App 有写那个目录的权限：用 `Resources/GhostRoute-Jailbreak.entitlements` 重新签名（`ldid -S` 或 TrollStore 的自动签名都认这些键）。
装完可以用 `idevicesyslog | grep GhostRoute` 看插件有没有加载进目标进程。

细节见 [`Tweaks/README.md`](Tweaks/README.md)。

---

## 算法说明（都在 `Core/`，带注释）

- **路径表示**：一条折线预处理成 `[Segment(start, end, length, offset)]`，总里程是累加的标量。
- **按里程取点**：二分找到所在段，段内线性插值；航向取该段方位角。段数上千（GPX 轨迹）也是 O(log n)。
- **推进**：`traveled += direction × (speedKPH / 3.6) × Δt`，`Δt` 用墙钟计算并夹到 0.5 s —— 定时器被系统延迟不会导致位置突跳。
- **循环**：到终点对总里程取模并清空轨迹；**往返**：到端点把方向取反；**单程**：停在终点并暂停。
- **距离**：Haversine，地球半径 6 371 008.8 m；短距离与 `CLLocation.distance` 的差异在厘米级。
- **抖动**：按时间做正弦漂移（半径 0–jitter、方位角随时间线性转动），比每帧随机更像真实 GPS，也不会让地图上的点乱跳。
- **道路规划**：逐段请求 `MKDirections`，取耗时最短的一条，把 polyline 拼起来；任何一段失败就直线补齐并给出提示，不会让整条路线作废。

---

## 数据与隐私

- 全部状态在 `Application Support/GhostRoute/*.json`（设置、路线、收藏），删 App 即清空。
- 导出的 GPX 存在你选的位置，App 不保留副本。
- 桌面通道只在你手动开启时建立，坐标只发给**你自己填的那台电脑**。
- 没有统计、没有崩溃上报、没有网络请求（除了 MapKit 自己的地图瓦片与路径规划）。

---

## 已知限制

1. **没编译过**（见下节），首次 `xcodebuild` 可能需要按报错微调。
2. `MKDirections` 单次请求有段数限制，航点特别多（>20）时规划会明显变慢，目前没做分批与缓存。
3. 后台会被系统挂起：锁屏后模拟停止，这是 iOS 的限制。桌面桥接模式下坐标是电脑在推，App 挂起不影响已经推上去的位置（但停止命令会发不出去）。
4. 越狱通道对「不走 `CLLocationManager`」的定位方式无效 —— 比如直接读 `CoreLocation` 私有守护进程、或用 `CLLocation` 自己构造坐标的 App。
5. 没有 Apple Watch、没有 Live Activity、没有多路线管理（只有「当前路线 + 收藏点」）。
6. 地图是 MapKit 标准样式，中国大陆的偏移（GCJ-02）由系统处理，我们没有做额外纠偏。

---

## 关于这份代码的验证状态

**没有在 Xcode 里编译过。** 这份代码是在 Windows 上写的，环境里没有 Swift/Xcode 工具链。

已经做的检查（`python3 scripts/validate.py`，全部通过）：

- 25 个 Swift 文件的括号/括号对平衡（能跳过注释、普通字符串、raw string、多行字符串）；
- 50 个类型声明无重复，关键符号齐全；
- 视图里 `model.* / engine.* / hook.* / companion.* / search.*` 的每个成员调用，都能在对应类型里找到定义（防拼写错误）；
- `project.yml` 引用的路径、`Info.plist` 必需键、Assets JSON、图标尺寸（1024²）；
- 插件 `%hook`/`%end` 配对、Companion 脚本 `py_compile`；
- Companion 自检：`python3 Companion/ghostroute_agent.py --selftest` 跑三组断言 ——
  协议握手/收发、**断线重连**（模拟建链失败 2 次 + 运行中每 4 帧断一次，最终 `建链=6 成功=18`）、
  **背压丢帧**（120 帧灌进 20 Hz 的链路，实际推送 18 帧、丢弃 94 帧，不积压不卡死）；
- **桌面桥接端到端**：把 `pymobiledevice3` 换成一个只记录参数的桩程序，`--backend cli` 下 8 帧坐标全部按模板落盘，`hello` / `ping → pong` 正常；
- **地理公式数值校验**：把 `GeoMath` 的三个公式用 Python 原样实现后交叉验证 —— 任意方位走 1000 m 再反算，距离误差 < 1 mm、方位误差 < 0.001°；向东 500 m + 向北 500 m 得到 707.1 m / 45.0°；
- **里程查找对拍**：`RoutePath` 的二分查找与线性扫描在 2 万次随机查询（含重复点、< 1 m 的碎段、越界值）上零分歧。

也就是说：**逻辑与 API 是按 iOS 17 SDK 写的，但没经过编译器检验。** 首次编译若报错，最可能集中在这几处：

1. `MKAnnotationView.zPriority` / `MKMarkerAnnotationView.titleVisibility` 的可用性标注；
2. `URLSessionWebSocketTask` 换成了 `NWConnection`，`receive` 递归里的 `@Sendable` 捕获；
3. `withCheckedThrowingContinuation` 包 `MKDirections.calculate` 的泛型推断；
4. `.fileExporter` 的 `document:` 可选泛型推断。

把编译报错贴回来，我按报错逐条改。

---

## 合规声明

本项目面向**开发测试、位置隐私、教学演示**：验证自己 App 在异地时的行为、测试地理围栏、演示 GPS 原理、避免真实位置被采集。

请勿用于：游戏位置作弊、考勤/打卡伪造、外卖与网约车刷单、任何违反第三方服务条款或当地法律法规的用途。
在部分司法辖区，伪造定位以获取利益可能构成欺诈。越狱、改机、注入系统进程都有变砖与失去保修的风险，请自行承担。

使用即表示你已理解：**工具本身中立，用途由使用者负责。**
