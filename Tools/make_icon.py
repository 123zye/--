"""生成 App 图标（1024×1024，Xcode 15+ 单尺寸 iOS AppIcon）。

用法（在 GhostRoute/ 目录下执行）：
    python Tools/make_icon.py

输出：
    Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png

依赖 Pillow（macOS: pip3 install pillow；Windows: py -m pip install pillow）。

绘制思路与 StrideRun 一致：4 倍超采样 + 圆点密铺笔画 + 高斯模糊，
避免 Pillow 直接 line(joint=...) 在缩小后出现齿纹。
"""
from __future__ import annotations

import math
import os

from PIL import Image, ImageChops, ImageDraw, ImageFilter

SIZE = 1024
SS = 4
W = SIZE * SS

MINT = (46, 227, 180)
MINT_DIM = (24, 138, 112)
AMBER = (255, 159, 69)
BG_TOP = (7, 12, 22)
BG_BOTTOM = (12, 32, 40)
WHITE = (245, 250, 252)


def blend(c1, c2, t):
    return tuple(int(round(c1[i] + (c2[i] - c1[i]) * t)) for i in range(3))


def vertical_gradient():
    img = Image.new("RGB", (W, W), BG_TOP)
    draw = ImageDraw.Draw(img)
    for y in range(W):
        draw.line([(0, y), (W, y)], fill=blend(BG_TOP, BG_BOTTOM, y / (W - 1)))
    return img


def add_glow(img):
    glow = Image.new("RGB", (W, W), (0, 0, 0))
    gdraw = ImageDraw.Draw(glow)
    cx, cy, max_r = W * 0.30, W * 0.24, W * 0.66
    steps = 80
    for i in range(steps, 0, -1):
        r = max_r * i / steps
        a = (1 - i / steps) ** 2
        gdraw.ellipse(
            [cx - r, cy - r, cx + r, cy + r],
            fill=blend((0, 0, 0), (20, 110, 96), a * 0.85),
        )
    glow = glow.filter(ImageFilter.GaussianBlur(W * 0.05))
    return Image.blend(img, glow, 0.55)


def grid(img):
    """淡淡的经纬网格，暗示「地图」。"""
    layer = Image.new("RGB", (W, W), (0, 0, 0))
    draw = ImageDraw.Draw(layer)
    step = W // 8
    for i in range(1, 8):
        color = (16, 44, 52)
        draw.line([(i * step, 0), (i * step, W)], fill=color, width=SS * 2)
        draw.line([(0, i * step), (W, i * step)], fill=color, width=SS * 2)
    layer = layer.filter(ImageFilter.GaussianBlur(SS * 1.5))
    return Image.blend(img, layer, 0.55)


def bezier(p0, p1, p2, p3, steps=1200):
    pts = []
    for i in range(steps + 1):
        t = i / steps
        mt = 1 - t
        x = mt ** 3 * p0[0] + 3 * mt ** 2 * t * p1[0] + 3 * mt * t ** 2 * p2[0] + t ** 3 * p3[0]
        y = mt ** 3 * p0[1] + 3 * mt ** 2 * t * p1[1] + 3 * mt * t ** 2 * p2[1] + t ** 3 * p3[1]
        pts.append((x, y))
    return pts


def stroke_mask(pts, width):
    mask = Image.new("L", (W, W), 0)
    draw = ImageDraw.Draw(mask)
    r = width / 2.0
    dense = []
    for (x0, y0), (x1, y1) in zip(pts, pts[1:]):
        seg = max(abs(x1 - x0), abs(y1 - y0))
        steps = max(int(seg / 1.0), 1)
        for i in range(steps):
            t = i / steps
            dense.append((x0 + (x1 - x0) * t, y0 + (y1 - y0) * t))
    dense.append(pts[-1])
    for (x, y) in dense:
        draw.ellipse([x - r, y - r, x + r, y + r], fill=255)
    return mask.filter(ImageFilter.GaussianBlur(SS * 0.8))


def dashed_mask(pts, width, on=26, off=20):
    """按弧长切段得到的虚线蒙版。"""
    unit = width / 2.0
    mask = Image.new("L", (W, W), 0)
    draw = ImageDraw.Draw(mask)
    period = (on + off) * SS
    travelled = 0.0
    for (x0, y0), (x1, y1) in zip(pts, pts[1:]):
        seg = math.hypot(x1 - x0, y1 - y0)
        if seg <= 0:
            continue
        steps = max(int(seg), 1)
        for i in range(steps):
            t = i / steps
            x = x0 + (x1 - x0) * t
            y = y0 + (y1 - y0) * t
            if (travelled % period) < on * SS:
                draw.ellipse([x - unit, y - unit, x + unit, y + unit], fill=255)
        travelled += seg
    return mask.filter(ImageFilter.GaussianBlur(SS * 0.8))


def ramp_mask(pts, width, from_frac=0.35):
    """沿弧长把透明度从 0 线性升到 255，用来做「路径渐亮」而不产生接缝。"""
    unit = width / 2.0
    mask = Image.new("L", (W, W), 0)
    draw = ImageDraw.Draw(mask)
    total = sum(math.hypot(x1 - x0, y1 - y0) for (x0, y0), (x1, y1) in zip(pts, pts[1:]))
    if total <= 0:
        return mask
    travelled = 0.0
    for (x0, y0), (x1, y1) in zip(pts, pts[1:]):
        seg = math.hypot(x1 - x0, y1 - y0)
        if seg <= 0:
            continue
        steps = max(int(seg), 1)
        for i in range(steps):
            t = i / steps
            x = x0 + (x1 - x0) * t
            y = y0 + (y1 - y0) * t
            frac = (travelled + seg * t) / total
            a = 0.0 if frac <= from_frac else (frac - from_frac) / (1 - from_frac)
            draw.ellipse([x - unit, y - unit, x + unit, y + unit], fill=int(255 * min(1.0, a) ** 0.75))
        travelled += seg
    return mask.filter(ImageFilter.GaussianBlur(SS * 0.9))


def composite(base, mask, color, alpha=1.0):
    layer = Image.new("RGB", (W, W), color)
    if alpha < 1.0:
        mask = mask.point(lambda v: int(v * alpha))
    return Image.composite(layer, base, mask)


def main():
    img = vertical_gradient()
    img = add_glow(img)
    img = grid(img)

    route = bezier(
        (W * 0.18, W * 0.80),
        (W * 0.34, W * 0.34),
        (W * 0.58, W * 0.86),
        (W * 0.83, W * 0.30),
    )

    width = int(W * 0.046)

    # 投影
    shadow = stroke_mask([(x, y + W * 0.014) for x, y in route], int(width * 1.4))
    img = composite(img, shadow, (0, 0, 0), alpha=0.5)

    # 整条路径的暗色底，再叠一层沿弧长渐亮的主色，避免接缝
    img = composite(img, stroke_mask(route, width), MINT_DIM, alpha=0.85)
    img = composite(img, ramp_mask(route, width, from_frac=0.30), MINT)

    draw = ImageDraw.Draw(img, "RGBA")

    # 起点：空心环
    sx, sy = route[0]
    ro = W * 0.052
    rw = W * 0.015
    draw.ellipse([sx - ro, sy - ro, sx + ro, sy + ro], fill=MINT_DIM)
    draw.ellipse([sx - ro + rw, sy - ro + rw, sx + ro - rw, sy + ro - rw], fill=blend(BG_BOTTOM, BG_TOP, 0.4))

    # 中间航点
    for idx in (0.25, 0.62):
        px, py = route[int(len(route) * idx)]
        r = W * 0.020
        draw.ellipse([px - r, py - r, px + r, py + r], fill=WHITE)
        draw.ellipse([px - r * 0.45, py - r * 0.45, px + r * 0.45, py + r * 0.45], fill=MINT)

    # 终点：琥珀色「当前位置」光点
    ex, ey = route[-1]
    halo = W * 0.085
    halo_layer = Image.new("RGB", (W, W), (0, 0, 0))
    hdraw = ImageDraw.Draw(halo_layer)
    for i in range(24, 0, -1):
        r = halo * i / 24
        hdraw.ellipse(
            [ex - r, ey - r, ex + r, ey + r],
            fill=blend((0, 0, 0), AMBER, (1 - i / 24) ** 2 * 0.55),
        )
    halo_layer = halo_layer.filter(ImageFilter.GaussianBlur(W * 0.012))
    img = ImageChops.add(img, halo_layer)

    draw = ImageDraw.Draw(img, "RGBA")
    outer = W * 0.058
    draw.ellipse([ex - outer, ey - outer, ex + outer, ey + outer], fill=AMBER)
    inner = W * 0.026
    draw.ellipse([ex - inner, ey - inner, ex + inner, ey + inner], fill=WHITE)

    img = img.resize((SIZE, SIZE), Image.LANCZOS)

    out = os.path.join(
        os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
        "Resources", "Assets.xcassets", "AppIcon.appiconset", "AppIcon-1024.png",
    )
    os.makedirs(os.path.dirname(out), exist_ok=True)
    img.save(out, "PNG")
    print("wrote", out, img.size)


if __name__ == "__main__":
    main()
