# GhostRouteHook

把 GhostRoute 写进 `/var/mobile/Library/GhostRoute/state.json` 的坐标注入 `CLLocationManager`，
让被注入的 App 读到模拟位置。

## 原理

```
GhostRoute.app                      GhostRouteHook.dylib
     │                                      │
     │ 每 0.22 s 写 state.json              │ 目标 App 调 startUpdatingLocation
     ├───────────────► 文件 ◄───────────────┤
     │                                      │ 0.5 s 定时器读文件
     │                                      ├─► [delegate locationManager:didUpdateLocations:]
```

拦截了这些点：

| Hook | 作用 |
| --- | --- |
| `-[CLLocationManager location]` | 直接读缓存位置的 App（很多工具类只读这个） |
| `-[CLLocationManager startUpdatingLocation]` | 持续更新：起一个 0.5 s 定时器往 delegate 喂坐标 |
| `-[CLLocationManager stopUpdatingLocation]` | 停掉定时器 |
| `-[CLLocationManager requestLocation]` | 单次定位：`%orig` 之后再补一次回调 |
| `+[CLLocationManager authorizationStatus]` | 模拟期间伪装成「使用期间已授权」，否则很多 App 直接忽略回调 |
| `+[CLLocationManager locationServicesEnabled]` | 同上 |

`active == false` 时所有 Hook 都走 `%orig`，**定位立刻恢复真实**，不需要重启目标 App。

## 编译

```bash
export THEOS=~/theos

cd Tweaks/GhostRouteHook
make package                          # rootful
make package THEOS_PACKAGE_SCHEME=rootless   # rootless（/var/jb）
```

依赖 [Theos](https://theos.dev)。没有 Theos 的话，用 GitHub Actions 的
[theos/theos](https://github.com/theos/theos) 镜像也能编，或者直接用 Procursus 的 toolchain 手动 `clang -dynamiclib`。

产物：`packages/com.ghostroute.hook_1.0_iphoneos-arm64.deb`。

## 安装

```bash
make install                 # 通过 ssh 装到默认设备
# 或
dpkg -i packages/com.ghostroute.hook_1.0_*.deb && killall -9 SpringBoard
```

然后**重启目标 App**（不是必须重启 SpringBoard，但 `%ctor` 里已经做了日志，方便确认）。

## 注入范围

`GhostRouteHook.plist` 里的 `Filter.Bundles` 决定注入哪些 App，默认给了地图、相机、健康、天气等常见目标。
要加新的，把 bundle id 加进去；要全局注入，直接把整个 `Filter` 删掉（但会注入所有进程，包括系统守护进程，不推荐）。

## 权限

插件注入在目标 App 的进程里，受**那个 App** 的沙盒约束。所以：

- 如果目标 App 是 App Store 装的正版，它多半写不了 `/var/mobile/Library/GhostRoute/`，
  但**读**通常是允许的（`/var/mobile/Library` 对 App 可读），所以「App 写、插件读」这个方向能工作；
- 如果读也被拒（少数系统 App），用 `Resources/GhostRoute-Jailbreak.entitlements` 把 GhostRoute 重新签名，
  它会带 `com.apple.security.exception.files.absolute-path.read-write` 例外；
- 插件本身不需要额外 entitlement。

## 调试

```bash
idevicesyslog | grep -i ghostroute        # 看插件是否加载、注入到了哪个进程
cat /var/mobile/Library/GhostRoute/state.json   # 看 App 到底写了什么
```

如果目标 App 没有反应，按这个顺序查：

1. `state.json` 里 `active` 是不是 `true`；
2. 目标 App 的 bundle id 在不在 `Filter.Bundles` 里；
3. 目标 App 是不是用私有 API 直接读定位守护进程（这种 Hook 管不到）；
4. iOS 16+ 的「开发者模式」和「精确定位」开关。

## 免责

仅供自有设备上的开发测试。改系统定位属于高风险操作，可能导致 App 检测到异常、
账号被封、或设备失去保修。使用前请确认你了解并接受这些后果。
