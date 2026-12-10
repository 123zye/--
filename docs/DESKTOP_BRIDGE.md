# 桌面桥接：让 iPhone 真的用上模拟位置

这条路不需要越狱，代价是**要一台电脑**，并且全程用 USB 连着手机。

```
┌──────────────┐   Wi-Fi / TCP    ┌──────────────────┐   USB    ┌──────────────┐
│ GhostRoute   │  NDJSON :8765    │ ghostroute_agent │  usbmux  │   iPhone     │
│ (手机 App)    │ ───────────────► │ (电脑上的脚本)    │ ───────► │ DVT 定位模拟  │
└──────────────┘                  └──────────────────┘          └──────────────┘
```

手机只负责算坐标和发帧；真正让系统定位变成模拟值的是电脑通过 USB 调用的开发者服务。

---

## 手机和电脑怎么连（选一种）

| 方式 | 地址 | 优点 | 注意 |
| --- | --- | --- | --- |
| **A. 手机开热点 + USB 共享网络**（推荐） | `172.20.10.2:8765` | 手机和电脑直连，不依赖路由器，绕过 AP 隔离；二维码/密码都不用 | 手机「设置 → 个人热点」打开，电脑插 USB |
| B. 同一个 Wi-Fi | 电脑 `--info` 打出来的地址 | 不占手机电量 | 路由器若开了「AP 隔离 / 客户端隔离」会连不上 |
| C. USB 只做桥接、Wi-Fi 传数据 | 同 B | 同 B | USB 必须一直插着（agent 要用） |

方式 A 的地址是固定的：iPhone 做热点时，USB 共享网络那一侧永远是 `172.20.10.2`，手机自己是 `172.20.10.1`。
App 里默认填的就是这个，所以插上数据线、开热点就能直接连，不用改任何设置。

---

## 一次性准备

### 1. 手机

1. **开启开发者模式**：设置 → 隐私与安全性 → 开发者模式 → 打开 → **重启** → 重启后解锁、再确认一次。
   没有这个入口的话，用 Xcode 连一次手机，或执行 `pymobiledevice3 amfi enable-developer-mode`
   （版本不同命令名可能不一样，`pymobiledevice3 amfi --help` 查一下）。
2. **信任这台电脑**：插上 USB，手机上点「信任」，输入锁屏密码。
3. 装好 GhostRoute（Xcode 真机运行，或 `build/ipa` 里的包）。
4. 用方式 A 的话，顺手打开 **设置 → 个人热点**。

### 2. 电脑

> **Python 3.9+ 是硬要求**（`pymobiledevice3` 不支持 3.7/3.8）。
> 装 3.11 最稳：<https://www.python.org/downloads/windows/>，安装时勾 **Add python.exe to PATH**。

**Windows —— 双击就行**

直接双击 `Companion\start_agent.bat`。它会依次：

1. 找 3.9+ 的 Python（`py -3.13`…`py -3.9`、`python`）；
2. 首次运行自动 `pip install pymobiledevice3`；
3. 自动添加防火墙入站规则 `GhostRoute 8765`（会弹一次 UAC）；
4. 打印本机地址并启动桥接。

单独查环境：`start_agent.bat --doctor`。

**macOS / 想手动控制**

```bash
python3 -m pip install -U pymobiledevice3
python3 Companion/ghostroute_agent.py --list-devices
```

> Windows 手动装依赖时**务必写版本号**：`py -3.11 -m pip install -U pymobiledevice3`。
> 裸 `py` 会挑机器上最新的解释器（可能是 3.14/3.15），那些版本 `pymobiledevice3` 的依赖常常还没有轮子。

> Windows 还必须装 **Apple Mobile Device 驱动**（来自 Apple 官网的 iTunes，**不要用微软商店版**），
> 否则 `usbmux` 找不到设备。装完重启一次。

`--list-devices` 能列出 UDID 就说明驱动和配对都通了。列不出来先别往下走，逐项看：

| 现象 | 处理 |
| --- | --- |
| 列表为空 | 换一根**能传数据**的 USB 线（很多线只能充电） |
| 列表为空、手机也没弹「信任」 | 驱动没装 / 手机锁屏 / 换 USB 口 |
| Windows 设备管理器里有黄色感叹号 | 重装 Apple Mobile Device 驱动 |

### 3. 开机自启（可选）

`install_autostart.bat` 会在「启动」文件夹放一个最小化的快捷方式，登录后自动跑桥接；
`uninstall_autostart.bat` 删掉它。关掉那个最小化的窗口就是停止桥接。

---

## 三步跑起来

### 第 1 步：电脑上启动 agent

```bash
# Windows：双击
Companion\start_agent.bat

# macOS
python3 Companion/ghostroute_agent.py --info      # 先看电脑的局域网 IP
python3 Companion/ghostroute_agent.py             # 再启动
```

看到这些就对了：

```
HH:MM:SS INFO    监听 0.0.0.0:8765
HH:MM:SS INFO    手机端：GhostRoute → 设置 → 桌面桥接，填 电脑IP:8765
HH:MM:SS INFO    设备已连接（dvt）
```

`设备已连接` 是懒加载的：真的收到第一帧才会去连设备，所以刚启动没这行是正常的。

### 第 2 步：放行防火墙

> 双击 `start_agent.bat` 的话这一步它已经做了（会弹一次 UAC 授权），可以跳过。

- **Windows**（管理员 PowerShell）：
  ```powershell
  New-NetFirewallRule -DisplayName "GhostRoute 8765" -Direction Inbound -Protocol TCP -LocalPort 8765 -Action Allow
  ```
- **macOS**：第一次运行会弹「是否允许传入连接」，选允许；没弹就去 系统设置 → 网络 → 防火墙 里放行。

### 第 3 步：手机上连上电脑

1. 打开 GhostRoute → **设置** → 最上面「桌面桥接 · 推荐」。
2. 地址默认已填成 `172.20.10.2:8765`（手机开热点 + USB 共享网络时电脑的固定地址）。
   用普通 Wi-Fi 就改成 `--info` 打出来的那个，**不要填 127.0.0.1**。
3. 开关「启用桌面桥接」默认已打开；如果之前关过，重新打开即可。

第一次会弹 **「允许 GhostRoute 查找本地网络设备？」** —— 必须点允许。
如果误点了拒绝：设置 → 隐私与安全性 → 本地网络 → 把 GhostRoute 打开。

连上后设置页会显示：

```
通道已建立    已连接 172.20.10.2:8765
后端 dvt · 设备已连 · 已发 128 · 推送 126
本机 Wi-Fi 172.20.10.1/28
```

回到地图页，点「开始模拟」，然后打开系统「地图」或任意用定位的 App —— 蓝点应该出现在你设定的位置。

---

## 怎么确认真的生效

按这个顺序排查，每步都能独立验证：

1. **电脑日志**有 `App 已连接` → TCP 通了；
2. 电脑日志有 `设备已连接（dvt）` → USB 和开发者服务通了；
3. App 设置页「推送 N 帧」在涨 → 坐标在往外发；
4. App 里点「测试」，电脑日志出现心跳 → 双向链路正常；
5. 系统「地图」App 里点定位按钮 → 蓝点在你设定的位置。

---

## 故障排查

| App 上显示 | 电脑上显示 | 原因 | 处理 |
| --- | --- | --- | --- |
| `断开：Connection refused` | 没日志 | agent 没启动 / 端口不对 | 确认 `--port 8765`，手机填的端口一致 |
| `断开：No route to host` | 没日志 | 不在同一网段 / 路由器开了 AP 隔离 | 手机和电脑连同一个 Wi-Fi；关掉路由器的「AP 隔离」 |
| 一直「连接中…」 | 没日志 | 防火墙拦了 / 手机没连这个网络 | 第 2 步放行 8765/TCP；手机别用 5G |
| 双击 bat 直接退出 | `No usable Python` | 没装 Python 或低于 3.9 | 装 3.11，勾选 Add to PATH |
| 双击 bat 卡在 pip | `pip install failed` | 网络 / 代理 / 权限 | 手动 `py -3.11 -m pip install -U pymobiledevice3` |
| `已连电脑 · 等待设备` | `连接设备失败（第 N 次）` | USB 没连 / 开发者模式没开 / 驱动缺失 | 看电脑日志里的具体报错，对照下面 |
| `已连电脑 · 等待设备` | `DvtUnableToConnectError` | 开发者磁盘映像没挂上 | `pymobiledevice3 mounter auto-mount`，或先跑一次 Xcode |
| `已连电脑 · 等待设备` | `DeveloperModeIsDisabledError` | 开发者模式没开 | 设置 → 隐私与安全性 → 开发者模式，重启 |
| 推送帧数在涨，但定位不动 | — | 目标 App 缓存了定位 / 没重新请求 | 杀掉目标 App 重开；或在 App 里切一次「停止 → 开始」 |
| 数值乱跳、一顿一顿 | `dropped` 在涨 | 链路慢，旧帧被丢 | 正常现象；降低 App 里的速度、或换 `dvt` 后端 |

App 里 `丢 N` 不是错误，是「发送比链路快，旧帧被丢掉了」。位置流只关心最新一帧。

拿不准就先在电脑上跑 `Companion\start_agent.bat --doctor`，它会按 Python → 依赖 → 设备 → 端口 → 地址 的顺序逐项给结论。

---

## 性能与限制

- App 端 **6 Hz** 发送（`CompanionLink` 节流到 0.16 s），引擎本身 10 Hz。
- 电脑端推送上限 **12 Hz**（`--max-rate`）。`dvt` 后端一帧约 50–150 ms，`cli` 后端约 300–600 ms。
- 锁屏后 iOS 会挂起 App，引擎暂停；但**已经推上去的位置会保持**，不会跳回真实位置。
  想长时间跑，保持 App 在前台（它会申请屏幕常亮）。
- 只监听局域网，没有任何云端、没有账号。坐标只在你自己的电脑和手机之间走。
- iOS 17 上如果系统更新过，开发者磁盘映像可能要重新挂载，`pymobiledevice3` 会自动处理；不行就手动 `pymobiledevice3 mounter auto-mount`。

---

## 一个更省事的组合

Windows 上直接双击 `Companion\start_agent.bat`，需要开机就跑就再双击一次 `install_autostart.bat`。
它会把 Python 检测、依赖安装、防火墙规则、打印地址、启动这几步串起来，失败时给出可执行的下一步。

macOS / 想手动控制：

```bash
# macOS / Linux
python3 Companion/ghostroute_agent.py --backend dvt --udid <你的UDID>
```

或者用 `python3 -m pipx install pymobiledevice3` 装到独立环境，避免和系统 Python 打架。
