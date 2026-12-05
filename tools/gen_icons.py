#!/usr/bin/env python3
"""
tools/gen_icons.py — Deterministic 16x16 SSAA rasterizer for vendored Phosphor Icons.

Reads official MIT-licensed Phosphor SVGs from assets/icons/phosphor/ and emits
src/icons.asm (Layer 1, pure RX text region, zero dependencies, Kyogre contracts).
Uses only Python 3 standard library.
"""

import math
import os
import re
import xml.etree.ElementTree as ET

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SVG_DIR = os.path.join(ROOT, "assets", "icons", "phosphor")
OUT_ASM = os.path.join(ROOT, "src", "icons.asm")

# (ASM constant, label, svg filename, target width, target height, inset_256)
# inset_256 crops symmetric empty outer margin from the 256x256 Phosphor viewBox
# so tiny icons (like 8x8 traffic-light glyphs) fill their pixel box cleanly.
ICONS = [
    ("ICON_WIN_CLOSE", "icon_win_close", "x-bold.svg",       7,  7, 34.0),
    ("ICON_WIN_MIN",   "icon_win_min",   "minus-bold.svg",   7,  7, 34.0),
    ("ICON_WIN_MAX",   "icon_win_max",   "plus-bold.svg",    7,  7, 34.0),
    ("ICON_TAB_CLOSE", "icon_tab_close", "x.svg",           11, 11, 24.0),
    ("ICON_TAB_NEW",   "icon_tab_new",   "plus.svg",        13, 13, 18.0),
    ("ICON_ZOOM",      "icon_zoom",      "corners-out.svg", 11, 11, 16.0),
    ("ICON_TERMINAL",  "icon_terminal",  "terminal.svg",    13, 13, 16.0),
    ("ICON_SPLIT_V",   "icon_split_v",   "columns.svg",     13, 13, 16.0),
    ("ICON_SPLIT_H",   "icon_split_h",   "rows.svg",        13, 13, 16.0),
]

TOKEN_RE = re.compile(r"[MmLlHhVvCcSsQqTtAaZz]|[-+]?(?:\d*\.\d+|\d+\.?)(?:[eE][-+]?\d+)?")


def arc_to_segments(x1, y1, rx, ry, phi_deg, large_arc, sweep, x2, y2, steps=16):
    """W3C SVG F.6.5 endpoint-to-center arc conversion flattened to line segments."""
    if x1 == x2 and y1 == y2:
        return []
    rx = abs(rx)
    ry = abs(ry)
    if rx < 1e-9 or ry < 1e-9:
        return [(x1, y1, x2, y2)]

    phi = math.radians(phi_deg % 360.0)
    cos_p = math.cos(phi)
    sin_p = math.sin(phi)

    dx2 = (x1 - x2) * 0.5
    dy2 = (y1 - y2) * 0.5
    x1p = cos_p * dx2 + sin_p * dy2
    y1p = -sin_p * dx2 + cos_p * dy2

    rx2 = rx * rx
    ry2 = ry * ry
    x1p2 = x1p * x1p
    y1p2 = y1p * y1p

    lam = x1p2 / rx2 + y1p2 / ry2
    if lam > 1.0:
        s = math.sqrt(lam)
        rx *= s
        ry *= s
        rx2 = rx * rx
        ry2 = ry * ry

    num = max(0.0, rx2 * ry2 - rx2 * y1p2 - ry2 * x1p2)
    den = rx2 * y1p2 + ry2 * x1p2
    coef = math.sqrt(num / den) if den > 1e-12 else 0.0
    if large_arc == sweep:
        coef = -coef

    cxp = coef * (rx * y1p) / ry
    cyp = coef * -(ry * x1p) / rx

    cx = cos_p * cxp - sin_p * cyp + (x1 + x2) * 0.5
    cy = sin_p * cxp + cos_p * cyp + (y1 + y2) * 0.5

    def vec_angle(ux, uy, vx, vy):
        dot = ux * vx + uy * vy
        mag = math.hypot(ux, uy) * math.hypot(vx, vy)
        c = max(-1.0, min(1.0, dot / mag)) if mag > 1e-12 else 1.0
        ang = math.acos(c)
        if ux * vy - uy * vx < 0:
            ang = -ang
        return ang

    theta1 = vec_angle(1.0, 0.0, (x1p - cxp) / rx, (y1p - cyp) / ry)
    dtheta = vec_angle(
        (x1p - cxp) / rx,
        (y1p - cyp) / ry,
        (-x1p - cxp) / rx,
        (-y1p - cyp) / ry,
    )
    if not sweep and dtheta > 0:
        dtheta -= 2.0 * math.pi
    elif sweep and dtheta < 0:
        dtheta += 2.0 * math.pi

    segs = []
    px, py = x1, y1
    for i in range(1, steps + 1):
        t = theta1 + dtheta * (i / steps)
        ct = math.cos(t)
        st = math.sin(t)
        nx = cos_p * (rx * ct) - sin_p * (ry * st) + cx
        ny = sin_p * (rx * ct) + cos_p * (ry * st) + cy
        segs.append((px, py, nx, ny))
        px, py = nx, ny
    return segs


def parse_svg_path(d):
    """Parse an SVG path 'd' attribute into a list of directed line segments (x0, y0, x1, y1)."""
    tokens = TOKEN_RE.findall(d)
    idx = 0
    n = len(tokens)
    cmd = None
    cx = cy = 0.0
    sx = sy = 0.0
    prev_ctrl = None
    edges = []

    def is_cmd(tok):
        return len(tok) == 1 and tok.isalpha()

    def next_f():
        nonlocal idx
        val = float(tokens[idx])
        idx += 1
        return val

    while idx < n:
        if is_cmd(tokens[idx]):
            cmd = tokens[idx]
            idx += 1
        if cmd in ("Z", "z"):
            if cx != sx or cy != sy:
                edges.append((cx, cy, sx, sy))
            cx, cy = sx, sy
            prev_ctrl = None
            cmd = None
            continue

        if cmd in ("M", "m"):
            x = next_f()
            y = next_f()
            if cmd == "m":
                x += cx
                y += cy
            cx, cy = x, y
            sx, sy = x, y
            prev_ctrl = None
            cmd = "L" if cmd == "M" else "l"
        elif cmd in ("L", "l"):
            x = next_f()
            y = next_f()
            if cmd == "l":
                x += cx
                y += cy
            edges.append((cx, cy, x, y))
            cx, cy = x, y
            prev_ctrl = None
        elif cmd in ("H", "h"):
            x = next_f()
            if cmd == "h":
                x += cx
            edges.append((cx, cy, x, cy))
            cx = x
            prev_ctrl = None
        elif cmd in ("V", "v"):
            y = next_f()
            if cmd == "v":
                y += cy
            edges.append((cx, cy, cx, y))
            cy = y
            prev_ctrl = None
        elif cmd in ("C", "c"):
            x1, y1, x2, y2, x, y = next_f(), next_f(), next_f(), next_f(), next_f(), next_f()
            if cmd == "c":
                x1 += cx; y1 += cy; x2 += cx; y2 += cy; x += cx; y += cy
            px, py = cx, cy
            for i in range(1, 13):
                t = i / 12.0
                mt = 1.0 - t
                nx = mt**3 * cx + 3 * mt**2 * t * x1 + 3 * mt * t**2 * x2 + t**3 * x
                ny = mt**3 * cy + 3 * mt**2 * t * y1 + 3 * mt * t**2 * y2 + t**3 * y
                edges.append((px, py, nx, ny))
                px, py = nx, ny
            prev_ctrl = (x2, y2)
            cx, cy = x, y
        elif cmd in ("Q", "q"):
            x1, y1, x, y = next_f(), next_f(), next_f(), next_f()
            if cmd == "q":
                x1 += cx; y1 += cy; x += cx; y += cy
            px, py = cx, cy
            for i in range(1, 13):
                t = i / 12.0
                mt = 1.0 - t
                nx = mt * mt * cx + 2 * mt * t * x1 + t * t * x
                ny = mt * mt * cy + 2 * mt * t * y1 + t * t * y
                edges.append((px, py, nx, ny))
                px, py = nx, ny
            prev_ctrl = (x1, y1)
            cx, cy = x, y
        elif cmd in ("A", "a"):
            rx = next_f()
            ry = next_f()
            rot = next_f()
            large = int(next_f())
            sweep = int(next_f())
            x = next_f()
            y = next_f()
            if cmd == "a":
                x += cx
                y += cy
            edges.extend(arc_to_segments(cx, cy, rx, ry, rot, large, sweep, x, y, steps=16))
            cx, cy = x, y
            prev_ctrl = None
        else:
            raise ValueError(f"Unsupported SVG command: {cmd}")

    return edges


def load_svg_edges(svg_path):
    tree = ET.parse(svg_path)
    root = tree.getroot()
    edges = []
    for elem in root.iter():
        tag = elem.tag.split("}")[-1]
        if tag == "path":
            d = elem.attrib.get("d", "")
            edges.extend(parse_svg_path(d))
    return edges


def rasterize_ssaa(edges, width, height, inset=0.0, ss=16):
    """Rasterize 256x256 vector edges into width x height 8-bit coverage using ss x ss SSAA."""
    view_min = inset
    view_span = 256.0 - 2.0 * inset
    sx_scale = (width * ss) / view_span
    sy_scale = (height * ss) / view_span

    sub_w = width * ss
    sub_h = height * ss

    # Build horizontal crossing lists per sub-row for non-zero winding rule
    crossings = [[] for _ in range(sub_h)]
    for x0, y0, x1, y1 in edges:
        ax = (x0 - view_min) * sx_scale
        ay = (y0 - view_min) * sy_scale
        bx = (x1 - view_min) * sx_scale
        by = (y1 - view_min) * sy_scale
        if ay == by:
            continue
        if ay < by:
            direction = 1
        else:
            direction = -1
            ax, ay, bx, by = bx, by, ax, ay

        r0 = max(0, int(math.ceil(ay - 0.5)))
        r1 = min(sub_h, int(math.ceil(by - 0.5)))
        inv_dy = 1.0 / (by - ay)
        for r in range(r0, r1):
            y_mid = r + 0.5
            x_cross = ax + (y_mid - ay) * (bx - ax) * inv_dy
            crossings[r].append((x_cross, direction))

    counts = [0] * (width * height)
    for r in range(sub_h):
        row = crossings[r]
        if not row:
            continue
        row.sort(key=lambda item: item[0])
        py = r // ss
        row_off = py * width
        winding = 0
        # Walk intervals between consecutive crossings
        for i, (xc, d) in enumerate(row):
            winding += d
            if i + 1 < len(row) and winding != 0:
                x_start = max(0, int(math.ceil(xc - 0.5)))
                x_end = min(sub_w, int(math.ceil(row[i + 1][0] - 0.5)))
                for sx in range(x_start, x_end):
                    counts[row_off + (sx // ss)] += 1

    max_samples = ss * ss
    return [min(255, (c * 255 + (max_samples // 2)) // max_samples) for c in counts]


def emit_asm(rendered):
    lines = [
        "// src/icons.asm — Layer 1: Vendored Phosphor Icons 8-Bit Anti-Aliased Coverage Atlas",
        "// AUTO-GENERATED by tools/gen_icons.py from assets/icons/phosphor/*.svg",
        "// Source: Phosphor Icons (MIT License, https://phosphoricons.com) — see assets/icons/phosphor/LICENSE",
        "// Dependencies: Layer 0 (abi.asm)",
        "// Dual-arch portable Kyogre assembly (sysv_x64 + aapcs64) with machine-checkable contracts.",
        "",
        "if_arch x86",
        "    bits 64",
        "end",
        "",
        'import "abi.asm" as abi',
        "",
        "// ============================================================================",
        "// Vendored Phosphor Icon IDs",
        "// ============================================================================",
        "",
    ]
    for idx, (const_name, _, svg_file, w, h, _) in enumerate(ICONS):
        lines.append(f"{const_name:<16} = {idx:<2}   // {svg_file} ({w}x{h} 16x16 SSAA)")
    lines.append(f"{'ICON_COUNT':<16} = {len(ICONS)}")
    lines += [
        "",
        "// ============================================================================",
        "// Machine-Checkable Contracts",
        "// ============================================================================",
        "",
        "contract icons_get",
        "    inputs    abi.arg0",
        "    outputs   abi.ret0, abi.ret1",
        "    clobbers  abi.arg3, flags",
        "    stack_max 0",
        "    stack_net 0",
        "end",
        "",
        "// ============================================================================",
        "// Implementation & Embedded Read-Only Tables (all in region text, align=16)",
        "// ============================================================================",
        "",
        "region text, align=16",
        "",
        "// ----------------------------------------------------------------------------",
        "// icons_get(arg0=icon_id_u32) -> ret0=u8* cov_ptr (or 0), ret1=(h << 16) | w",
        "// ----------------------------------------------------------------------------",
        "icons_get:",
        "    do",
        "        let id @ abi.arg0, ptr @ abi.ret0, dims @ abi.ret1, tbl @ abi.arg3",
        "        if id:32 >=u ICON_COUNT then",
        "            ptr = 0",
        "            dims = 0",
        "            ret",
        "        end",
        "        dims:32 = id:32",
        "        addr.near @tbl, icons_off_table",
        "        ptr:32 = mem32[tbl + dims * 4]",
        "        ptr += tbl",
        "        addr.near @tbl, icons_dim_table",
        "        dims = mem32[tbl + dims * 4]",
        "        ret",
        "    end",
        "",
        "align 16",
        "icons_off_table:",
    ]
    for _, label, _, _, _, _ in ICONS:
        lines.append(f"    dword {label} - icons_off_table")
    lines += [
        "",
        "align 16",
        "icons_dim_table:",
    ]
    for _, _, _, w, h, _ in ICONS:
        lines.append(f"    dword ({h} << 16) | {w}")
    lines.append("")

    for (const_name, label, svg_file, w, h, _), cov in zip(ICONS, rendered):
        lines.append(f"// {const_name}: assets/icons/phosphor/{svg_file} ({w}x{h} = {w * h} bytes)")
        lines.append("align 16")
        lines.append(f"{label}:")
        for y in range(h):
            row = cov[y * w : (y + 1) * w]
            hex_bytes = ", ".join(f"0x{b:02X}" for b in row)
            lines.append(f"    byte {hex_bytes}")
        lines.append("")

    lines.append("end")
    lines.append("")
    return "\n".join(lines)


def preview_ascii(name, cov, w, h):
    ramp = " .:-=+*#%@"
    print(f"=== {name} ({w}x{h}) ===")
    for y in range(h):
        row = "".join(ramp[(cov[y * w + x] * (len(ramp) - 1)) // 255] * 2 for x in range(w))
        print(f"  |{row}|")


def main():
    rendered = []
    for const_name, label, svg_file, w, h, inset in ICONS:
        svg_path = os.path.join(SVG_DIR, svg_file)
        edges = load_svg_edges(svg_path)
        cov = rasterize_ssaa(edges, w, h, inset=inset, ss=16)
        rendered.append(cov)
        preview_ascii(f"{const_name} ({svg_file})", cov, w, h)

    asm = emit_asm(rendered)
    with open(OUT_ASM, "w", encoding="utf-8") as f:
        f.write(asm)
    print(f"\nWrote {OUT_ASM} ({len(asm)} bytes)")


if __name__ == "__main__":
    main()
