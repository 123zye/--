#!/usr/bin/env python3
"""GhostRoute 工程静态自检（不需要 Xcode）。

在 Windows / Linux / macOS 上都能跑：

    python3 scripts/validate.py

检查项：
  1. Swift 文件括号平衡（能正确跳过注释、字符串、raw string、多行字符串）；
  2. 类型声明重复 / 关键符号缺失；
  3. 视图里 `model.xxx` / `engine.xxx` 等成员调用是否真的存在（抓拼写错误）；
  4. project.yml 引用的路径、Info.plist 必需键、Assets JSON、图标尺寸；
  5. 越狱插件的 %hook / %end 配对；
  6. Companion 脚本能否通过 py_compile。

退出码 0 表示全部通过。
"""

from __future__ import annotations

import json
import os
import py_compile
import plistlib
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# Windows 控制台默认是 GBK，中文会变乱码；能改就改成 UTF-8。
try:
    if (sys.stdout.encoding or "").lower().replace("-", "") != "utf8":
        sys.stdout.reconfigure(encoding="utf-8")
except Exception:
    pass

errors: list = []
warnings: list = []


def fail(message: str) -> None:
    errors.append(message)


def warn(message: str) -> None:
    warnings.append(message)


# --------------------------------------------------------------------------- #
# Swift 词法：去掉注释与字符串，保留结构字符
# --------------------------------------------------------------------------- #


def strip_swift(text: str) -> str:
    out = []
    i = 0
    n = len(text)
    while i < n:
        if text.startswith("//", i):
            j = text.find("\n", i)
            i = n if j < 0 else j
            continue
        if text.startswith("/*", i):
            j = text.find("*/", i + 2)
            i = n if j < 0 else j + 2
            continue
        if text.startswith('"""', i):
            j = text.find('"""', i + 3)
            i = n if j < 0 else j + 3
            out.append('""')
            continue
        if text[i] == "#":
            match = re.match(r'(#+)"', text[i:])
            if match:
                hashes = match.group(1)
                start = i + len(hashes) + 1
                end_marker = '"' + hashes
                j = text.find(end_marker, start)
                i = n if j < 0 else j + len(end_marker)
                out.append('""')
                continue
        if text[i] == '"':
            i += 1
            while i < n:
                ch = text[i]
                if ch == "\\":
                    i += 2
                    continue
                if ch == '"':
                    i += 1
                    break
                if ch == "\n":
                    break
                i += 1
            out.append('""')
            continue
        out.append(text[i])
        i += 1
    return "".join(out)


PAIRS = {"{": "}", "(": ")", "[": "]"}
OPENERS = set(PAIRS)
CLOSERS = {v: k for k, v in PAIRS.items()}


def check_balance(path: str, text: str) -> None:
    stripped = strip_swift(text)
    stack = []
    line = 1
    for ch in stripped:
        if ch == "\n":
            line += 1
        elif ch in OPENERS:
            stack.append((ch, line))
        elif ch in CLOSERS:
            if not stack:
                fail("%s:%d 多余的 %s" % (relative(path), line, ch))
                return
            opener, open_line = stack.pop()
            if PAIRS[opener] != ch:
                fail(
                    "%s:%d %s 与第 %d 行的 %s 不匹配"
                    % (relative(path), line, ch, open_line, opener)
                )
                return
    for opener, open_line in stack:
        fail("%s:%d %s 没有闭合" % (relative(path), open_line, opener))


def relative(path: str) -> str:
    return os.path.relpath(path, ROOT).replace("\\", "/")


# --------------------------------------------------------------------------- #
# 收集
# --------------------------------------------------------------------------- #

SWIFT_FILES = []
for base, _dirs, files in os.walk(os.path.join(ROOT, "Sources")):
    for name in sorted(files):
        if name.endswith(".swift"):
            SWIFT_FILES.append(os.path.join(base, name))

if not SWIFT_FILES:
    fail("Sources/ 下没有找到任何 .swift 文件")

TEXT = {os.path.normpath(path): open(path, encoding="utf-8").read() for path in SWIFT_FILES}

DECL_RE = re.compile(
    r"^(?P<indent>[ \t]*)"
    r"(?:@[A-Za-z]+(?:\([^)]*\))?\s+)*"
    r"(?:public\s+|internal\s+|private\s+|fileprivate\s+|final\s+|open\s+|indirect\s+)*"
    r"(class|struct|enum|protocol|typealias|actor)\s+([A-Za-z_][A-Za-z0-9_]*)",
    re.MULTILINE,
)

declarations: dict = {}
top_level: dict = {}
for path, text in TEXT.items():
    for match in DECL_RE.finditer(text):
        kind, name = match.group(2), match.group(3)
        declarations.setdefault(name, []).append((relative(path), kind))
        if match.group("indent") == "":
            top_level.setdefault(name, []).append(relative(path))

# 嵌套类型（CodingKeys / Status / Segment…）允许同名；顶层必须唯一。
for name, sites in top_level.items():
    if len(sites) > 1:
        fail("顶层类型 %s 重复声明：%s" % (name, ", ".join(sites)))

REQUIRED_SYMBOLS = [
    "GhostRouteApp",
    "RootView",
    "AppModel",
    "SimulationEngine",
    "RoutePath",
    "RouteBuilder",
    "GeoMath",
    "GPXCodec",
    "HookBridge",
    "CompanionLink",
    "PlaceSearch",
    "CurrentLocationService",
    "MapCanvas",
    "MapFocus",
    "MapScreen",
    "RouteScreen",
    "PlaceSearchScreen",
    "SettingsScreen",
    "LatLng",
    "SimulationSample",
    "RoutePlan",
    "Waypoint",
    "TravelMode",
    "AppSettings",
    "LocalStore",
    "Fmt",
    "Theme",
    "GlassCard",
    "MetricTile",
    "JoystickView",
    "GPXDocument",
    "SavedPlace",
    "PlaceHit",
]
for symbol in REQUIRED_SYMBOLS:
    if symbol not in declarations:
        fail("缺少关键类型：%s" % symbol)

# --------------------------------------------------------------------------- #
# 成员交叉引用
# --------------------------------------------------------------------------- #

MEMBER_RE = re.compile(
    r"^\s{4}(?:@Published\s+)?(?:@MainActor\s+)?(?:static\s+)?"
    r"(?:private\s*\(set\)\s+)?(?:private\s+)?(?:public\s+)?"
    r"(?:var|let|func)\s+([A-Za-z_][A-Za-z0-9_]*)",
    re.MULTILINE,
)

OWNER_FILES = {
    "model": "Sources/App/AppModel.swift",
    "engine": "Sources/Core/SimulationEngine.swift",
    "hook": "Sources/Core/HookBridge.swift",
    "companion": "Sources/Core/CompanionLink.swift",
    "search": "Sources/Core/PlaceSearch.swift",
}

owner_members: dict = {}
for owner, rel_path in OWNER_FILES.items():
    full = os.path.normpath(os.path.join(ROOT, rel_path))
    if not os.path.exists(full):
        fail("找不到 %s" % rel_path)
        continue
    owner_members[owner] = set(MEMBER_RE.findall(TEXT.get(full, "")))

# 属性包装器 / 自定义 init 里用到的成员不在 4 空格缩进层，补一遍宽松匹配
for owner, rel_path in OWNER_FILES.items():
    full = os.path.normpath(os.path.join(ROOT, rel_path))
    if not os.path.exists(full):
        continue
    loose = re.findall(r"(?:var|let|func)\s+([A-Za-z_][A-Za-z0-9_]*)", TEXT[full])
    owner_members.setdefault(owner, set()).update(loose)

IGNORED_MEMBERS = {"self", "init", "deinit", "objectWillChange"}

for path, text in TEXT.items():
    for owner in owner_members:
        for match in re.finditer(r"\b%s\.([A-Za-z_][A-Za-z0-9_]*)" % owner, text):
            member = match.group(1)
            if member in IGNORED_MEMBERS:
                continue
            if member not in owner_members[owner]:
                fail(
                    "%s: %s.%s 在 %s 里没有定义"
                    % (relative(path), owner, member, OWNER_FILES[owner])
                )

# --------------------------------------------------------------------------- #
# 括号平衡
# --------------------------------------------------------------------------- #

for path, text in TEXT.items():
    check_balance(path, text)

for path, text in TEXT.items():
    if "TODO" in text or "FIXME" in text:
        warn("%s 里还有 TODO/FIXME" % relative(path))

# --------------------------------------------------------------------------- #
# project.yml
# --------------------------------------------------------------------------- #

project_yml = os.path.join(ROOT, "project.yml")
if not os.path.exists(project_yml):
    fail("缺少 project.yml")
else:
    yml = open(project_yml, encoding="utf-8").read()
    for match in re.finditer(r"^\s*-\s*path:\s*(\S+)\s*$", yml, re.MULTILINE):
        target = os.path.join(ROOT, match.group(1))
        if not os.path.exists(target):
            fail("project.yml 引用了不存在的路径：%s" % match.group(1))
    for key in ("INFOPLIST_FILE", "PRODUCT_BUNDLE_IDENTIFIER", "ASSETCATALOG_COMPILER_APPICON_NAME"):
        value_match = re.search(r"^\s*%s:\s*(\S+)\s*$" % key, yml, re.MULTILINE)
        if not value_match:
            fail("project.yml 缺少 %s" % key)
        elif key == "INFOPLIST_FILE" and not os.path.exists(os.path.join(ROOT, value_match.group(1))):
            fail("Info.plist 路径不存在：%s" % value_match.group(1))

# --------------------------------------------------------------------------- #
# plist / assets
# --------------------------------------------------------------------------- #

info_plist = os.path.join(ROOT, "Resources", "Info.plist")
if not os.path.exists(info_plist):
    fail("缺少 Resources/Info.plist")
else:
    with open(info_plist, "rb") as handle:
        info = plistlib.load(handle)
    required_keys = [
        "CFBundleDisplayName",
        "CFBundleIdentifier",
        "CFBundleShortVersionString",
        "CFBundleVersion",
        "UILaunchScreen",
        "NSLocalNetworkUsageDescription",
        "UISupportedInterfaceOrientations",
    ]
    for key in required_keys:
        if key not in info:
            fail("Info.plist 缺少 %s" % key)
    if info.get("CFBundleDisplayName") in (None, ""):
        fail("Info.plist 的 CFBundleDisplayName 为空")

entitlements = os.path.join(ROOT, "Resources", "GhostRoute-Jailbreak.entitlements")
if os.path.exists(entitlements):
    with open(entitlements, "rb") as handle:
        plistlib.load(handle)
else:
    warn("没有找到越狱版 entitlements（可选）")

assets_root = os.path.join(ROOT, "Resources", "Assets.xcassets")
icon_json = os.path.join(assets_root, "AppIcon.appiconset", "Contents.json")
if not os.path.exists(icon_json):
    fail("缺少 AppIcon.appiconset/Contents.json")
else:
    with open(icon_json, encoding="utf-8") as handle:
        icon_config = json.load(handle)
    for image in icon_config.get("images", []):
        filename = image.get("filename")
        if not filename:
            fail("AppIcon 配置里有空的 filename")
            continue
        icon_path = os.path.join(os.path.dirname(icon_json), filename)
        if not os.path.exists(icon_path):
            fail("图标文件不存在：%s" % relative(icon_path))
        else:
            try:
                from PIL import Image

                with Image.open(icon_path) as image_file:
                    if image_file.size != (1024, 1024):
                        fail("AppIcon 尺寸应为 1024×1024，实际 %s" % (image_file.size,))
            except ImportError:
                warn("没装 Pillow，跳过图标尺寸检查")

for name in ("Contents.json", "AccentColor.colorset/Contents.json", "LaunchBackground.colorset/Contents.json"):
    path = os.path.join(assets_root, name)
    if not os.path.exists(path):
        fail("缺少 Assets.xcassets/%s" % name)
        continue
    with open(path, encoding="utf-8") as handle:
        json.load(handle)

# --------------------------------------------------------------------------- #
# 越狱插件
# --------------------------------------------------------------------------- #

tweak_path = os.path.join(ROOT, "Tweaks", "GhostRouteHook", "Tweak.xm")
if not os.path.exists(tweak_path):
    fail("缺少 Tweaks/GhostRouteHook/Tweak.xm")
else:
    tweak = open(tweak_path, encoding="utf-8").read()
    hooks = len(re.findall(r"^%hook\s", tweak, re.MULTILINE))
    ends = len(re.findall(r"^%end\s*$", tweak, re.MULTILINE))
    if hooks != ends:
        fail("Tweak.xm 的 %%hook 数量 (%d) 与 %%end 数量 (%d) 不一致" % (hooks, ends))
    if hooks == 0:
        fail("Tweak.xm 里没有任何 %%hook")
    if "%ctor" not in tweak:
        warn("Tweak.xm 没有 %ctor")
    check_balance(tweak_path, tweak)

for name in ("Makefile", "control", "GhostRouteHook.plist"):
    if not os.path.exists(os.path.join(ROOT, "Tweaks", "GhostRouteHook", name)):
        fail("缺少 Tweaks/GhostRouteHook/%s" % name)

# --------------------------------------------------------------------------- #
# Python
# --------------------------------------------------------------------------- #

agent = os.path.join(ROOT, "Companion", "ghostroute_agent.py")
if not os.path.exists(agent):
    fail("缺少 Companion/ghostroute_agent.py")
else:
    try:
        py_compile.compile(agent, doraise=True)
    except py_compile.PyCompileError as exc:
        fail("ghostroute_agent.py 语法错误：%s" % exc)

# --------------------------------------------------------------------------- #
# 输出
# --------------------------------------------------------------------------- #

print("Swift 文件：%d 个" % len(SWIFT_FILES))
print("类型声明：%d 个" % len(declarations))
for owner, members in owner_members.items():
    print("  %-10s %d 个成员" % (owner, len(members)))

if warnings:
    print("\n警告：")
    for message in warnings:
        print("  - %s" % message)

if errors:
    print("\n失败：")
    for message in errors:
        print("  - %s" % message)
    print("\n共 %d 个问题。" % len(errors))
    sys.exit(1)

print("\n全部检查通过。")
