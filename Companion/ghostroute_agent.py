#!/usr/bin/env python3
"""GhostRoute 桌面桥接。

非越狱设备上，App 无法自己修改系统定位。可行做法是：
    手机 App（遥控器） --TCP/Wi-Fi--> 本脚本 --USB--> 设备的开发者服务

本脚本负责：
  1. 监听一个 TCP 端口，按行收 JSON（NDJSON）；
  2. 用「最新帧优先」的推送线程把坐标交给 pymobiledevice3；
  3. 设备掉线时自动重连，App 不需要跟着断。

为什么要有推送线程：一次 DVT `set` 可能要 50–150 ms，而 App 按 6 Hz 发帧。
如果在 asyncio 事件循环里同步调用，帧会越积越多、延迟越来越大。
推送线程只保留「最新一帧」，链路慢的时候自动丢旧帧 —— 位置流里旧帧没有价值。

用法：
    python3 ghostroute_agent.py --info              # 看本机局域网地址
    python3 ghostroute_agent.py --list-devices      # 看连着哪些设备
    python3 ghostroute_agent.py                     # 默认：auto 后端
    python3 ghostroute_agent.py --backend mock      # 不连设备，只打印
    python3 ghostroute_agent.py --selftest          # 自检（不需要设备）
"""

from __future__ import annotations

import argparse
import asyncio
import importlib
import json
import logging
import shlex
import shutil
import socket
import subprocess
import sys
import threading
import time
from typing import Any, Callable, Dict, List, Optional, Tuple

VERSION = "1.1"
DEFAULT_PORT = 8765
MAX_LINE = 64 * 1024

LOG = logging.getLogger("ghostroute")

DVT_PROXY_CANDIDATES = [
    ("pymobiledevice3.services.dvt.instruments.dvt_proxy_service", "DvtSecureSocketProxyService"),
    ("pymobiledevice3.services.dvt.dvt_secure_socket_proxy", "DvtSecureSocketProxyService"),
]
LOCATION_CANDIDATES = [
    ("pymobiledevice3.services.dvt.instruments.location_simulation", "LocationSimulation"),
]


def _load_symbol(candidates: List[Tuple[str, str]]) -> Any:
    last_error: Optional[BaseException] = None
    for module_name, attribute in candidates:
        try:
            module = importlib.import_module(module_name)
            return getattr(module, attribute)
        except Exception as exc:  # ImportError / AttributeError 都算
            last_error = exc
    raise RuntimeError("无法导入 pymobiledevice3 的 DVT 服务: %s" % last_error)


# --------------------------------------------------------------------------- #
# 设备链路
# --------------------------------------------------------------------------- #


class Link:
    """一条能接收坐标的链路。mock / cli / dvt 三种实现。"""

    name = "base"

    def set_location(self, latitude: float, longitude: float) -> bool:
        """返回 True 表示这一帧真的发出去了；False 表示主动跳过（不是故障）。"""
        raise NotImplementedError

    def clear(self) -> None:
        pass

    def close(self) -> None:
        pass


class MockLink(Link):
    """不连设备，只打印。用于没有 iPhone 的机器上验证 App 与协议。"""

    name = "mock"

    def __init__(self) -> None:
        self.count = 0

    def set_location(self, latitude: float, longitude: float) -> bool:
        if self.count % 20 == 0:
            LOG.info("mock #%d  %.6f, %.6f", self.count, latitude, longitude)
        self.count += 1
        return True


class CliLink(Link):
    """兜底：每帧起一个 `pymobiledevice3 ... simulate-location set` 进程。

    兼容性最好，但慢（每帧数百 ms）。上一帧还没退出时直接返回 False，
    让推送泵丢掉这一帧 —— 这是背压，不是故障，所以不能触发重连。
    """

    name = "cli"
    DEFAULT_TEMPLATE = (
        "pymobiledevice3 developer dvt simulate-location set --lat {lat} --lon {lon}"
    )

    def __init__(self, template: Optional[str] = None, udid: Optional[str] = None) -> None:
        self.template = template or self.DEFAULT_TEMPLATE
        self.udid = udid
        self._process: Optional[subprocess.Popen] = None
        self._warned = False

    def set_location(self, latitude: float, longitude: float) -> bool:
        if self._process is not None and self._process.poll() is None:
            return False

        command = self.template.format(lat="%.7f" % latitude, lon="%.7f" % longitude)
        if self.udid:
            command += " --udid " + self.udid
        try:
            self._process = subprocess.Popen(
                shlex.split(command),
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            )
        except Exception as exc:
            if not self._warned:
                self._warned = True
                LOG.error("无法执行 pymobiledevice3: %s", exc)
            raise RuntimeError("pymobiledevice3 执行失败: %s" % exc)
        return True

    def clear(self) -> None:
        template = self.template.replace(" set ", " clear ")
        try:
            subprocess.Popen(
                shlex.split(template.format(lat="0", lon="0")),
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            )
        except Exception:
            pass


class DvtLink(Link):
    """走 pymobiledevice3 的 DVT 通道，长连接、逐帧 set。"""

    name = "dvt"

    @staticmethod
    def available() -> bool:
        try:
            importlib.import_module("pymobiledevice3")
            return True
        except Exception:
            return False

    def __init__(self, udid: Optional[str] = None) -> None:
        from pymobiledevice3.lockdown import create_using_usbmux

        proxy_class = _load_symbol(DVT_PROXY_CANDIDATES)
        location_class = _load_symbol(LOCATION_CANDIDATES)

        self._lockdown = create_using_usbmux(serial=udid)
        self._ensure_developer_image()
        self._dvt = proxy_class(lockdown=self._lockdown)
        self._dvt.__enter__()
        self._simulation = location_class(self._dvt)

    def _ensure_developer_image(self) -> None:
        """iOS 17 上 DVT 需要开发者磁盘映像。装不上就继续试，让真正的错误冒出来。"""
        try:
            from pymobiledevice3.services.mobile_image_mounter import DeveloperDiskImageMounter

            mounter = DeveloperDiskImageMounter(self._lockdown)
            if not mounter.is_image_mounted():
                LOG.info("正在挂载开发者磁盘映像…")
                mounter.mount()
        except Exception as exc:
            LOG.debug("开发者映像自动挂载跳过: %s", exc)

    def set_location(self, latitude: float, longitude: float) -> bool:
        try:
            self._simulation.set(latitude, longitude)
        except TypeError:
            self._simulation.set(latitude=latitude, longitude=longitude)
        return True

    def clear(self) -> None:
        try:
            self._simulation.clear()
        except Exception as exc:
            LOG.warning("清除模拟位置失败: %s", exc)

    def close(self) -> None:
        try:
            self._dvt.__exit__(None, None, None)
        except Exception:
            pass


# --------------------------------------------------------------------------- #
# 监督者：负责建链与掉线重连
# --------------------------------------------------------------------------- #


class Supervisor:
    """持有当前链路；断了就按退避重建，调用方永远不关心设备状态。"""

    def __init__(
        self,
        factory: Callable[[], Link],
        label: str = "device",
        retry_base: float = 0.5,
        retry_cap: float = 30.0,
    ) -> None:
        self._factory = factory
        self.label = label
        self._retry_base = retry_base
        self._retry_cap = retry_cap
        self._link: Optional[Link] = None
        self._retry_at = 0.0
        self._failures = 0
        self.frames = 0

    @property
    def connected(self) -> bool:
        return self._link is not None

    @property
    def name(self) -> str:
        return self._link.name if self._link is not None else self.label

    def _ensure_link(self) -> Optional[Link]:
        if self._link is not None:
            return self._link
        if time.monotonic() < self._retry_at:
            return None
        try:
            self._link = self._factory()
            LOG.info("设备已连接（%s）", self._link.name)
            self._failures = 0
            return self._link
        except Exception as exc:
            self._failures += 1
            delay = min(self._retry_cap, self._retry_base * (1.6 ** (self._failures - 1)))
            self._retry_at = time.monotonic() + delay
            LOG.warning(
                "连接设备失败（第 %d 次）：%s —— %.2f 秒后重试",
                self._failures,
                exc,
                delay,
            )
            return None

    def _drop(self) -> None:
        if self._link is not None:
            self._link.close()
        self._link = None
        self._retry_at = time.monotonic() + self._retry_base

    def apply(self, latitude: float, longitude: float) -> bool:
        link = self._ensure_link()
        if link is None:
            return False
        try:
            applied = link.set_location(latitude, longitude)
        except Exception as exc:
            LOG.warning("推送失败，准备重连：%s", exc)
            self._drop()
            return False
        if applied:
            self.frames += 1
        return applied

    def clear(self) -> None:
        if self._link is not None:
            self._link.clear()

    def close(self) -> None:
        if self._link is not None:
            self._link.close()
            self._link = None


# --------------------------------------------------------------------------- #
# 推送泵：最新帧优先
# --------------------------------------------------------------------------- #


class LocationPump:
    """单线程、只保留最新一帧。链路慢的时候丢旧帧，永远不排队。"""

    def __init__(self, supervisor: Supervisor, max_rate: float = 12.0) -> None:
        self._supervisor = supervisor
        self._pending: Optional[Tuple[float, float]] = None
        self._lock = threading.Lock()
        self._wake = threading.Event()
        self._stop = threading.Event()
        self._min_interval = 1.0 / max_rate if max_rate > 0 else 0.0
        self._thread = threading.Thread(target=self._run, name="ghostroute-pump", daemon=True)
        self.sent = 0
        self.dropped = 0
        self.waiting = 0

    def start(self) -> None:
        self._thread.start()

    def submit(self, latitude: float, longitude: float) -> None:
        with self._lock:
            if self._pending is not None:
                self.dropped += 1
            self._pending = (latitude, longitude)
        self._wake.set()

    def flush(self) -> None:
        """丢掉还没推的帧（停止模拟时用，避免「停了又被旧帧拉回去」）。"""
        with self._lock:
            self._pending = None

    def _run(self) -> None:
        while not self._stop.is_set():
            if not self._wake.wait(0.5):
                continue
            self._wake.clear()

            with self._lock:
                payload, self._pending = self._pending, None
            if payload is None:
                continue

            started = time.monotonic()
            if self._supervisor.apply(*payload):
                self.sent += 1
            else:
                self.waiting += 1

            elapsed = time.monotonic() - started
            if elapsed < self._min_interval:
                time.sleep(self._min_interval - elapsed)

    def stop(self) -> None:
        self._stop.set()
        self._wake.set()
        self._thread.join(timeout=2.0)


# --------------------------------------------------------------------------- #
# 服务端
# --------------------------------------------------------------------------- #


class AgentServer:
    def __init__(self, supervisor: Supervisor, pump: LocationPump, ack_every: int = 10) -> None:
        self.supervisor = supervisor
        self.pump = pump
        self.ack_every = max(1, ack_every)
        self.clients = 0
        self.frames_received = 0
        self._last_status = 0.0

    async def handle(self, reader: asyncio.StreamReader, writer: asyncio.StreamWriter) -> None:
        peer = writer.get_extra_info("peername")
        self.clients += 1
        LOG.info("App 已连接 %s（在线 %d）", peer, self.clients)
        await self._send(
            writer,
            {
                "type": "hello",
                "agent": "ghostroute",
                "version": VERSION,
                "backend": self.supervisor.name,
                "connected": self.supervisor.connected,
            },
        )

        counter = 0
        try:
            while True:
                line = await reader.readline()
                if not line:
                    break
                text = line.decode("utf-8", "replace").strip()
                if not text:
                    continue
                try:
                    message = json.loads(text)
                except json.JSONDecodeError:
                    await self._send(writer, {"type": "error", "message": "bad json"})
                    continue
                if not isinstance(message, dict):
                    continue

                kind = message.get("type")
                if kind == "location":
                    try:
                        latitude = float(message["lat"])
                        longitude = float(message["lon"])
                    except (KeyError, TypeError, ValueError):
                        await self._send(writer, {"type": "error", "message": "bad location"})
                        continue

                    self.frames_received += 1
                    self.pump.submit(latitude, longitude)
                    counter += 1

                    if counter % self.ack_every == 0:
                        await self._send(writer, self._ack())
                    elif not self.supervisor.connected:
                        await self._status(writer, "等待设备连接（检查 USB 与开发者模式）")
                elif kind == "clear":
                    self.pump.flush()
                    self.supervisor.clear()
                    await self._send(writer, self._ack())
                elif kind == "ping":
                    await self._send(writer, self._ack(kind="pong"))
                elif kind == "hello":
                    pass
                else:
                    await self._send(writer, {"type": "error", "message": "unknown type"})
        except (ConnectionResetError, asyncio.IncompleteReadError, BrokenPipeError):
            pass
        finally:
            self.clients -= 1
            LOG.info("App 断开 %s（在线 %d）", peer, self.clients)
            try:
                writer.close()
            except Exception:
                pass

    def _ack(self, kind: str = "ack") -> Dict[str, Any]:
        return {
            "type": kind,
            "count": self.pump.sent,
            "dropped": self.pump.dropped,
            "device": self.supervisor.connected,
        }

    async def _status(self, writer: asyncio.StreamWriter, message: str) -> None:
        now = time.monotonic()
        if now - self._last_status < 2.0:
            return
        self._last_status = now
        await self._send(
            writer,
            {
                "type": "status",
                "device": self.supervisor.connected,
                "message": message,
            },
        )

    @staticmethod
    async def _send(writer: asyncio.StreamWriter, payload: Dict[str, Any]) -> None:
        data = (json.dumps(payload, separators=(",", ":")) + "\n").encode("utf-8")
        try:
            writer.write(data)
            await writer.drain()
        except (ConnectionResetError, BrokenPipeError):
            pass


async def run_server(server: AgentServer, host: str, port: int) -> None:
    listener = await asyncio.start_server(server.handle, host, port, limit=MAX_LINE)
    addresses = ", ".join(str(sock.getsockname()) for sock in listener.sockets)
    LOG.info("监听 %s", addresses)
    LOG.info("手机端：GhostRoute → 设置 → 桌面桥接，填 电脑IP:%d", port)
    try:
        await listener.serve_forever()
    finally:
        listener.close()
        await listener.wait_closed()


# --------------------------------------------------------------------------- #
# 自检
# --------------------------------------------------------------------------- #


async def _protocol_selftest(supervisor: Supervisor, pump: LocationPump, host: str) -> None:
    server = AgentServer(supervisor, pump, ack_every=5)
    listener = await asyncio.start_server(server.handle, host, 0, limit=MAX_LINE)
    port = listener.sockets[0].getsockname()[1]

    reader, writer = await asyncio.open_connection(host, port)
    greeting = json.loads((await asyncio.wait_for(reader.readline(), 3.0)).decode("utf-8"))
    assert greeting.get("type") == "hello", greeting
    assert "backend" in greeting, greeting

    for index in range(12):
        frame = {
            "type": "location",
            "lat": 31.2304 + index * 0.0001,
            "lon": 121.4737 + index * 0.0001,
            "heading": 90.0,
            "speed": 5.0,
        }
        writer.write((json.dumps(frame) + "\n").encode("utf-8"))
        await writer.drain()
        await asyncio.sleep(0.05)

    writer.write((json.dumps({"type": "ping"}) + "\n").encode("utf-8"))
    await writer.drain()

    replies: List[Dict[str, Any]] = []
    for _ in range(12):
        try:
            line = await asyncio.wait_for(reader.readline(), 1.0)
        except asyncio.TimeoutError:
            break
        if not line:
            break
        replies.append(json.loads(line.decode("utf-8")))

    deadline = time.monotonic() + 3.0
    while pump.sent == 0 and time.monotonic() < deadline:
        await asyncio.sleep(0.05)

    writer.close()
    listener.close()
    await listener.wait_closed()

    kinds = [item.get("type") for item in replies]
    assert "ack" in kinds or "pong" in kinds, replies
    assert server.frames_received == 12, server.frames_received
    assert pump.sent > 0, "推送泵没有成功推过任何一帧"
    print(
        "[selftest] 协议 OK  接收=%d 推送=%d 丢弃=%d"
        % (server.frames_received, pump.sent, pump.dropped)
    )


def _pump_selftest() -> None:
    """链路时好时坏时：建链失败要重试、推失败要重建、发送快于链路要丢帧。"""

    state = {"opened": 0, "fail_next": 2}

    class FlakyLink(Link):
        name = "flaky"

        def __init__(self) -> None:
            state["opened"] += 1
            self.calls = 0

        def set_location(self, latitude: float, longitude: float) -> bool:
            self.calls += 1
            if self.calls % 4 == 0:
                raise RuntimeError("模拟链路抖动")
            return True

    def factory() -> Link:
        if state["fail_next"] > 0:
            state["fail_next"] -= 1
            raise RuntimeError("模拟设备未就绪")
        return FlakyLink()

    supervisor = Supervisor(factory, label="flaky", retry_base=0.02, retry_cap=0.2)
    pump = LocationPump(supervisor, max_rate=20.0)
    pump.start()

    for index in range(120):
        pump.submit(31.23 + index * 1e-4, 121.47 + index * 1e-4)
        time.sleep(0.01)

    deadline = time.monotonic() + 5.0
    while time.monotonic() < deadline and pump.sent < 12:
        time.sleep(0.05)

    pump.stop()
    supervisor.close()

    assert state["opened"] >= 2, "两次建链失败后应该重试成功：opened=%d" % state["opened"]
    assert pump.dropped > 0, "发送快于链路时应该丢帧"
    assert pump.sent >= 5, "断线恢复后应该继续推送：sent=%d" % pump.sent
    print(
        "[selftest] 推送泵 OK  建链=%d 成功=%d 丢弃=%d"
        % (state["opened"], pump.sent, pump.dropped)
    )


# --------------------------------------------------------------------------- #
# 杂项
# --------------------------------------------------------------------------- #


PROXY_RANGES = ("198.18.", "198.19.")
"""Clash/Mihomo 之类代理软件的 TUN 网卡常用 198.18.0.0/15。手机连不上这种地址。"""


def _is_usable_lan(address: str) -> bool:
    if address.startswith(("127.", "169.254.")):
        return False
    if address.startswith(PROXY_RANGES):
        return False
    return address.count(".") == 3


def _lan_addresses() -> Tuple[List[str], List[str]]:
    """返回 (可用的局域网地址, 被过滤掉的地址)。"""
    candidates = set()
    try:
        probe = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        probe.connect(("8.8.8.8", 80))
        candidates.add(probe.getsockname()[0])
        probe.close()
    except Exception:
        pass
    try:
        for info in socket.getaddrinfo(socket.gethostname(), None, socket.AF_INET):
            candidates.add(info[4][0])
    except Exception:
        pass

    usable = sorted(address for address in candidates if _is_usable_lan(address))
    filtered = sorted(
        address
        for address in candidates
        if not _is_usable_lan(address) and not address.startswith("127.")
    )
    return usable, filtered


def local_addresses(port: int = DEFAULT_PORT) -> None:
    usable, filtered = _lan_addresses()

    print("本机局域网地址（填到手机 App 里）：")
    if usable:
        for address in usable:
            print("  %s:%d" % (address, port))
    else:
        print("  （没找到可用的局域网地址，检查是否连了 Wi-Fi / 网线）")

    if len(usable) > 1:
        print("  有多条：选和手机同一网段的那条（手机 Wi-Fi 详情里能看到自己的 IP）。")

    if filtered:
        print()
        print("已跳过 %s —— 这是代理软件的 TUN 网卡，手机连不上。" % ", ".join(filtered))

    print()
    print("要求：手机与电脑同一 Wi-Fi；电脑防火墙放行 %d/TCP。" % port)
    print("手机端：GhostRoute → 设置 → 桌面桥接 → 填上面的地址 → 打开开关。")


def doctor(port: int = DEFAULT_PORT) -> int:
    """一屏自检：Python / 依赖 / 设备 / 端口 / 地址。给一键启动脚本和排障用。"""
    problems: List[str] = []
    line = "-" * 52

    print("GhostRoute 桥接自检")
    print(line)
    print("Python            %s" % sys.version.split()[0])
    if sys.version_info >= (3, 14):
        print(
            "                  (偏新：pymobiledevice3 的依赖可能还没有 %d.%d 的轮子，建议 3.11 ~ 3.13)"
            % sys.version_info[:2]
        )
    if sys.version_info < (3, 9):
        problems.append("需要 Python 3.9+（当前 %s）" % sys.version.split()[0])

    try:
        import pymobiledevice3

        version = getattr(pymobiledevice3, "__version__", "unknown")
        print("pymobiledevice3   %s" % version)
        for label, candidates in (
            ("DVT 服务", DVT_PROXY_CANDIDATES),
            ("定位服务", LOCATION_CANDIDATES),
        ):
            try:
                _load_symbol(candidates)
                print("  %-14s  OK" % label)
            except Exception as exc:
                print("  %-14s  FAIL  %s" % (label, exc))
                problems.append(label)
    except Exception:
        print("pymobiledevice3   未安装")
        problems.append("pymobiledevice3 未安装")

    try:
        from pymobiledevice3.usbmux import list_devices as usbmux_list

        devices = usbmux_list()
        if devices:
            for device in devices:
                print(
                    "设备              %s (%s)"
                    % (getattr(device, "serial", "?"), getattr(device, "connection_type", "?"))
                )
        else:
            print("设备              未检测到")
            problems.append("没有检测到 iPhone（USB 线 / 信任 / 开发者模式 / 驱动）")
    except Exception as exc:
        print("设备              无法枚举（%s）" % exc)

    probe = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    try:
        probe.bind(("0.0.0.0", port))
        print("端口 %-13d 空闲" % port)
    except OSError as exc:
        print("端口 %-13d 被占用（%s）" % (port, exc))
        problems.append("端口 %d 被占用（可能已有一个 agent 在跑）" % port)
    finally:
        probe.close()

    usable, filtered = _lan_addresses()
    print("局域网地址        %s" % (", ".join("%s:%d" % (a, port) for a in usable) or "无"))
    if filtered:
        print("                  （已过滤 %s）" % ", ".join(filtered))

    print(line)
    if problems:
        print("发现 %d 个问题：" % len(problems))
        for item in problems:
            print("  - %s" % item)
        print()
        print("按上面的提示逐项处理后，再运行 start_agent.bat。")
        return 1

    print("全部正常。可以运行 start_agent.bat 启动桥接。")
    return 0


def list_devices() -> int:
    try:
        from pymobiledevice3.usbmux import list_devices as usbmux_list

        devices = usbmux_list()
    except Exception as exc:
        print("无法枚举设备：%s" % exc)
        print("先安装依赖：python3 -m pip install -U pymobiledevice3")
        return 1

    if not devices:
        print("没有检测到 iOS 设备。逐项检查：")
        print("  1. USB 线是否支持数据传输（不是只充电的线）")
        print("  2. 手机上是否点了「信任此电脑」")
        print("  3. 设置 → 隐私与安全性 → 开发者模式 是否已开启并重启")
        print("  4. Windows 是否装了 Apple Mobile Device 驱动（iTunes，不要用微软商店版）")
        return 0

    print("已连接设备：")
    for device in devices:
        serial = getattr(device, "serial", "?")
        connection = getattr(device, "connection_type", "?")
        print("  %s  (%s)" % (serial, connection))
    return 0


def build_supervisor(args) -> Supervisor:
    choice = args.backend

    if choice == "mock":
        return Supervisor(lambda: MockLink(), label="mock")

    if choice == "dvt":
        return Supervisor(lambda: DvtLink(args.udid), label="dvt")

    if choice == "cli":
        return Supervisor(lambda: CliLink(args.cli_template, args.udid), label="cli")

    # auto
    if DvtLink.available():
        return Supervisor(lambda: DvtLink(args.udid), label="dvt")
    if shutil.which("pymobiledevice3"):
        LOG.warning("没有 pymobiledevice3 的 Python 模块，退回 CLI 后端")
        return Supervisor(lambda: CliLink(args.cli_template, args.udid), label="cli")

    LOG.warning("没找到 pymobiledevice3，退回 mock（只打印坐标，不推设备）")
    return Supervisor(lambda: MockLink(), label="mock")


def main(argv: Optional[list] = None) -> int:
    parser = argparse.ArgumentParser(
        description="GhostRoute 桌面桥接：把 App 的模拟坐标通过 USB 推到 iPhone。"
    )
    parser.add_argument("--host", default="0.0.0.0", help="监听地址，默认 0.0.0.0")
    parser.add_argument("--port", type=int, default=DEFAULT_PORT, help="监听端口，默认 8765")
    parser.add_argument(
        "--backend",
        choices=["auto", "dvt", "cli", "mock"],
        default="auto",
        help="设备后端，默认 auto",
    )
    parser.add_argument("--udid", default=None, help="多台设备时指定 UDID")
    parser.add_argument("--cli-template", default=None, help="CLI 后端的命令模板")
    parser.add_argument("--ack-every", type=int, default=10, help="每 N 帧回一次 ack")
    parser.add_argument("--max-rate", type=float, default=12.0, help="每秒最多推送多少帧")
    parser.add_argument("--selftest", action="store_true", help="自检协议与推送泵，不需要设备")
    parser.add_argument("--doctor", action="store_true", help="一屏环境自检后退出")
    parser.add_argument("--info", action="store_true", help="打印本机局域网地址后退出")
    parser.add_argument("--list-devices", action="store_true", help="列出已连接的 iOS 设备")
    parser.add_argument("-v", "--verbose", action="store_true")
    args = parser.parse_args(argv)

    logging.basicConfig(
        level=logging.DEBUG if args.verbose else logging.INFO,
        format="%(asctime)s %(levelname)-7s %(message)s",
        datefmt="%H:%M:%S",
    )

    if sys.version_info >= (3, 14):
        LOG.warning(
            "Python %s 偏新，pymobiledevice3 可能装不上；建议 3.11 ~ 3.13",
            sys.version.split()[0],
        )

    if args.info:
        local_addresses(args.port)
        return 0

    if args.list_devices:
        return list_devices()

    if args.doctor:
        return doctor(args.port)

    if args.selftest:
        _pump_selftest()
        supervisor = Supervisor(lambda: MockLink(), label="mock")
        pump = LocationPump(supervisor)
        pump.start()
        try:
            asyncio.run(_protocol_selftest(supervisor, pump, "127.0.0.1"))
        finally:
            pump.stop()
            supervisor.close()
        print("[selftest] 全部通过")
        return 0

    supervisor = build_supervisor(args)
    pump = LocationPump(supervisor, max_rate=args.max_rate)
    pump.start()

    server = AgentServer(supervisor, pump, args.ack_every)
    LOG.info("GhostRoute 桥接 v%s 启动（后端 %s）", VERSION, supervisor.name)
    try:
        asyncio.run(run_server(server, args.host, args.port))
    except KeyboardInterrupt:
        LOG.info("收到 Ctrl-C，退出")
    finally:
        pump.stop()
        supervisor.close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
