// tests/test_paint.asm — Headless Unit & Invariant Tests for src/paint.asm (Dual-Arch Portable)
// Verifies color resolution, premultiplied ARGB8888 math, tab bar, split panes,
// dividers, truecolor + box-drawing + cursor rendering, scale=2, and paint_test_card,
// with a full 800x600 (480,000 pixel) premultiplied-alpha invariant sweep.

if_arch x86
    bits 64
end
org 0x400000

import "abi.asm" as abi
import "linux.asm" as linux
import "font.asm" as font
import "icons.asm" as icons
import "screen.asm" as screen
import "layout.asm" as layout
import "paint.asm" as paint

SURF_W = 800
SURF_H = 600
SURF_PIXELS = SURF_W * SURF_H

ehdr:
    emit abi.elf64_wx_header(entry=_start, base=ehdr, rx_size=text_end - ehdr, rw_off=text_end - ehdr, rw_vaddr=text_end, rw_filesz=0, rw_memsz=bss_end - text_end)

contract _sweep_premul
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.arg2, abi.arg3, abi.arg4, abi.arg5, flags
    stack_max 0
    stack_net 0
end

contract _start
    inputs    none
    outputs   none
    clobbers  abi.ret0, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, abi.lr, abi.syscall_clobbers, flags
    stack_max 2048
    noreturn
end

// Helper: _sweep_premul(arg0=u32* pixels, arg1=count) -> ret0=1 if ALL pixels satisfy R,G,B <= A else 0
align 16
_sweep_premul:
    do
        let pixels @ abi.arg0, count @ abi.arg1
        let idx @ abi.arg2, a @ abi.arg3, c @ abi.arg4, px @ abi.arg5
        let res @ abi.ret0

        idx = 0
        while idx <u count do
            px:32 = mem32[pixels + idx * 4]
            a:32 = px:32
            a:32 >>= 24                     // A
            c:32 = px:32
            c:32 >>= 16
            c:32 &= 0xFF                    // R
            if c:32 >u a:32 then
                res:32 = 0
                ret
            end
            c:32 = px:32
            c:32 >>= 8
            c:32 &= 0xFF                    // G
            if c:32 >u a:32 then
                res:32 = 0
                ret
            end
            c:32 = px:32
            c:32 &= 0xFF                    // B
            if c:32 >u a:32 then
                res:32 = 0
                ret
            end
            idx += 1
        end
        res:32 = 1
        ret
    end

align 16
_start:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let a4 @ abi.arg4, a5 @ abi.arg5, t0 @ abi.t0, t1 @ abi.t1
        let res @ abi.ret0
        let p_fb @ abi.s0, p_surf @ abi.s1, sv2 @ abi.s2
        let sv3 @ abi.s3, sv4 @ abi.s4, sv5 @ abi.s5

        addr.near @p_fb, fb
        addr.near @p_surf, surf

        // ====================================================================
        // 1. paint_resolve_color: default, ANSI 0..15, bold brightening, 6x6x6, gray, RGB
        // ====================================================================
        movi @a0, abi.COLOR_DEFAULT
        a1:32 = 1
        a2:32 = 0
        invoke paint.paint_resolve_color
        movi @t0, 0x00E6E9EF
        if res:32 ~= t0:32 then
            goto .fail1
        end

        movi @a0, abi.COLOR_DEFAULT
        a1:32 = 0
        a2:32 = 0
        invoke paint.paint_resolve_color
        movi @t0, 0x0014151B
        if res:32 ~= t0:32 then
            goto .fail1
        end

        // ANSI 0..15 spot checks
        movi @a0, abi.COLOR_TAG_INDEXED | 0
        a1:32 = 1
        a2:32 = 0
        invoke paint.paint_resolve_color
        movi @t0, 0x001A1D28
        if res:32 ~= t0:32 then
            goto .fail1
        end

        movi @a0, abi.COLOR_TAG_INDEXED | 1
        a1:32 = 1
        a2:32 = 0
        invoke paint.paint_resolve_color
        movi @t0, 0x00F7768E
        if res:32 ~= t0:32 then
            goto .fail1
        end

        movi @a0, abi.COLOR_TAG_INDEXED | 4
        a1:32 = 1
        a2:32 = 0
        invoke paint.paint_resolve_color
        movi @t0, 0x007AA2F7
        if res:32 ~= t0:32 then
            goto .fail1
        end

        movi @a0, abi.COLOR_TAG_INDEXED | 15
        a1:32 = 1
        a2:32 = 0
        invoke paint.paint_resolve_color
        movi @t0, 0x00FFFFFF
        if res:32 ~= t0:32 then
            goto .fail1
        end

        // Bold brightening: ANSI 0..7 -> 8..15 when is_fg=1, is_bold=1
        movi @a0, abi.COLOR_TAG_INDEXED | 1
        a1:32 = 1
        a2:32 = 1
        invoke paint.paint_resolve_color
        movi @t0, 0x00FF899D
        if res:32 ~= t0:32 then
            goto .fail1
        end

        // Bold does NOT brighten background (is_fg=0)
        movi @a0, abi.COLOR_TAG_INDEXED | 1
        a1:32 = 0
        a2:32 = 1
        invoke paint.paint_resolve_color
        movi @t0, 0x00F7768E
        if res:32 ~= t0:32 then
            goto .fail1
        end

        // 6x6x6 RGB cube: 16 -> 0x000000, 196 -> 0xFF0000, 231 -> 0xFFFFFF
        movi @a0, abi.COLOR_TAG_INDEXED | 16
        a1:32 = 1
        a2:32 = 0
        invoke paint.paint_resolve_color
        if res:32 ~= 0 then
            goto .fail1
        end

        movi @a0, abi.COLOR_TAG_INDEXED | 196
        a1:32 = 1
        a2:32 = 0
        invoke paint.paint_resolve_color
        movi @t0, 0x00FF0000
        if res:32 ~= t0:32 then
            goto .fail1
        end

        movi @a0, abi.COLOR_TAG_INDEXED | 231
        a1:32 = 1
        a2:32 = 0
        invoke paint.paint_resolve_color
        movi @t0, 0x00FFFFFF
        if res:32 ~= t0:32 then
            goto .fail1
        end

        // Grayscale: 232 -> 0x080808, 255 -> 0xEEEEEE
        movi @a0, abi.COLOR_TAG_INDEXED | 232
        a1:32 = 1
        a2:32 = 0
        invoke paint.paint_resolve_color
        movi @t0, 0x00080808
        if res:32 ~= t0:32 then
            goto .fail1
        end

        movi @a0, abi.COLOR_TAG_INDEXED | 255
        a1:32 = 1
        a2:32 = 0
        invoke paint.paint_resolve_color
        movi @t0, 0x00EEEEEE
        if res:32 ~= t0:32 then
            goto .fail1
        end

        // 24-bit truecolor RGB
        movi @a0, 0x00123456
        a1:32 = 1
        a2:32 = 0
        invoke paint.paint_resolve_color
        movi @t0, 0x00123456
        if res:32 ~= t0:32 then
            goto .fail1
        end

        // ====================================================================
        // 2. paint_premul_rgb: exact premultiplication & R,G,B <= A across 0..255
        // ====================================================================
        movi @a0, 0x00FFFFFF
        a1:32 = 0
        invoke paint.paint_premul_rgb
        if res:32 ~= 0 then
            goto .fail2
        end

        movi @a0, 0x00123456
        a1:32 = 255
        invoke paint.paint_premul_rgb
        movi @t0, 0xFF123456
        if res:32 ~= t0:32 then
            goto .fail2
        end

        movi @a0, 0x00FFFFFF
        a1:32 = 128
        invoke paint.paint_premul_rgb
        movi @t0, 0x80808080
        if res:32 ~= t0:32 then
            goto .fail2
        end

        // Sweep alpha 0..255 with 0xFF8040 and verify R,G,B <= A
        sv2:32 = 0
        while sv2:32 <u 256 do
            movi @a0, 0x00FF8040
            a1:32 = sv2:32
            invoke paint.paint_premul_rgb
            t0:32 = res:32
            t0:32 >>= 24                    // A
            if t0:32 ~= sv2:32 then
                goto .fail2
            end
            t1:32 = res:32
            t1:32 >>= 16
            t1:32 &= 0xFF                   // R
            if t1:32 >u t0:32 then
                goto .fail2
            end
            t1:32 = res:32
            t1:32 >>= 8
            t1:32 &= 0xFF                   // G
            if t1:32 >u t0:32 then
                goto .fail2
            end
            t1:32 = res:32
            t1:32 &= 0xFF                   // B
            if t1:32 >u t0:32 then
                goto .fail2
            end
            sv2:32 += 1
        end

        // ====================================================================
        // 2b. Verify _sweep_premul rejects non-premultiplied pixel (R > A)
        // ====================================================================
        movi @t0, 0x80FFFFFF
        mem32[p_fb] = t0:32
        a0 = p_fb
        a1 = 1
        invoke _sweep_premul
        if res:32 ~= 0 then
            goto .fail2
        end

        // ====================================================================
        // 3. Full 800x600 Surface Composition: Tabbar + Split Panes + Dividers
        // ====================================================================
        mem64[p_surf + abi.Surface.pixels] = p_fb
        t0:32 = SURF_W
        mem32[p_surf + abi.Surface.width] = t0:32
        t0:32 = SURF_H
        mem32[p_surf + abi.Surface.height] = t0:32
        t0:32 = SURF_W * 4
        mem32[p_surf + abi.Surface.stride_bytes] = t0:32
        t0:32 = 0
        mem32[p_surf + abi.Surface.reserved] = t0:32

        // Init LayoutState: 2 tabs, split active tab left-right
        addr.near @sv5, lstate
        a0 = sv5
        invoke layout.layout_init

        a0 = sv5
        a1:32 = 1
        invoke layout.layout_add_tab

        a0 = sv5
        a1:32 = 0
        addr.near @a2, str_tab0
        a3:32 = 5
        invoke layout.layout_set_tab_title

        a0 = sv5
        a1:32 = 2
        invoke layout.layout_add_tab

        a0 = sv5
        a1:32 = 1
        addr.near @a2, str_tab1
        a3:32 = 6
        invoke layout.layout_set_tab_title

        a0 = sv5
        a1:32 = abi.SPLIT_LEFT_RIGHT
        a2:32 = 3
        invoke layout.layout_split_active

        // Init Screen (36x20) with truecolor text, box-drawing '─', and block cursor
        addr.near @sv4, scr
        a0 = sv4
        a1:32 = 36
        a2:32 = 20
        invoke screen.screen_init
        if res ~= 0 then
            goto .fail3
        end

        // Write "ROTOM" in truecolor 0x00FF55AA with default bg
        movi @t0, 0x00FF55AA
        mem32[sv4 + screen.Screen.pen_fg] = t0:32
        movi @t0, abi.COLOR_DEFAULT
        mem32[sv4 + screen.Screen.pen_bg] = t0:32
        t0:32 = abi.ATTR_BOLD | abi.ATTR_UNDERLINE
        mem16[sv4 + screen.Screen.pen_attrs] = t0:32

        a0 = sv4
        a1:32 = 'R'
        a2:32 = 1
        invoke screen.screen_put_char
        a0 = sv4
        a1:32 = 'O'
        a2:32 = 1
        invoke screen.screen_put_char
        a0 = sv4
        a1:32 = 'T'
        a2:32 = 1
        invoke screen.screen_put_char
        a0 = sv4
        a1:32 = 'O'
        a2:32 = 1
        invoke screen.screen_put_char
        a0 = sv4
        a1:32 = 'M'
        a2:32 = 1
        invoke screen.screen_put_char

        // Write procedural box-drawing '─' (U+2500) at col 5
        t0:32 = 0
        mem16[sv4 + screen.Screen.pen_attrs] = t0:32
        movi @t0, abi.COLOR_TAG_INDEXED | 4
        mem32[sv4 + screen.Screen.pen_fg] = t0:32
        a0 = sv4
        a1:32 = 0x2500
        a2:32 = 1
        invoke screen.screen_put_char

        // Cursor is now at (row=0, col=6), style = CURSOR_BLOCK
        t0:32 = abi.CURSOR_BLOCK
        mem8[sv4 + screen.Screen.cursor_style] = t0:32

        // Paint top tab bar
        a0 = p_surf
        a1 = sv5
        a2:32 = abi.DEFAULT_BG_ALPHA
        invoke paint.paint_tabbar

        // Compute content rect [0, TABBAR_H, 800, 600 - TABBAR_H)
        addr.near @a1, content_rect
        t0:32 = 0
        mem32[a1 + abi.Rect.x] = t0:32
        t0:32 = abi.TABBAR_H
        mem32[a1 + abi.Rect.y] = t0:32
        t0:32 = SURF_W
        mem32[a1 + abi.Rect.w] = t0:32
        t0:32 = SURF_H - abi.TABBAR_H
        mem32[a1 + abi.Rect.h] = t0:32

        a0 = sv5
        addr.near @a2, panes
        a3:32 = abi.MAX_LEAVES_TAB
        invoke layout.layout_compute_panes
        if res:32 ~= 2 then
            goto .fail3
        end
        sv2:32 = res:32

        // Paint both panes (pane 0 inactive, pane 1 active)
        sv3:32 = 0
        while sv3:32 <u sv2:32 do
            t0 = sv3
            t1 = abi.PanePlacement.SIZE
            t0 *= t1
            addr.near @a2, panes
            a2 += t0
            a4:32 = paint.PAINT_FLAG_MULTI_PANE | paint.PAINT_FLAG_FORCE_FULL | paint.PAINT_FLAG_WIN_FOCUSED | paint.PAINT_FLAG_CURSOR_BLINK
            t0:32 = mem32[a2 + abi.PanePlacement.is_active]
            if t0:32 ~= 0 then
                a4:32 |= paint.PAINT_FLAG_ACTIVE_PANE
            end
            a0 = p_surf
            a1 = sv4
            a2 += abi.PanePlacement.rect
            a3:32 = abi.DEFAULT_BG_ALPHA
            a5:32 = 1
            invoke paint.paint_pane
            sv3:32 += 1
        end

        // Dividers
        a0 = sv5
        addr.near @a1, content_rect
        addr.near @a2, divs
        a3:32 = abi.MAX_NODES_PER_TAB
        invoke layout.layout_compute_dividers
        if res:32 ~= 1 then
            goto .fail3
        end

        a2:32 = res:32
        a0 = p_surf
        addr.near @a1, divs
        invoke paint.paint_dividers

        // Full 800x600 premultiplied alpha invariant sweep!
        a0 = p_fb
        movi @a1, SURF_PIXELS
        invoke _sweep_premul
        if res:32 ~= 1 then
            goto .fail4
        end

        // Check divider pixel is translucent white blend over glass (A > DEFAULT_BG_ALPHA && A < 255)
        addr.near @a0, divs
        t0:32 = mem32[a0 + abi.Rect.y]
        t1:32 = SURF_W
        t0:32 *= t1:32
        t1:32 = mem32[a0 + abi.Rect.x]
        t0:32 += t1:32
        t0:32 = mem32[p_fb + t0 * 4]
        t0:32 >>= 24
        if t0:32 <=u abi.DEFAULT_BG_ALPHA then
            goto .fail4
        end
        if t0:32 >=u 255 then
            goto .fail4
        end

        // Check active pane (panes[1]) in STYLE_TAHOE:
        addr.near @sv3, panes
        sv3 += abi.PanePlacement.SIZE

        // - NO loud top accent bar: (rect.x + 10, rect.y) has A == DEFAULT_BG_ALPHA
        t0:32 = mem32[sv3 + abi.PanePlacement.rect + abi.Rect.y]
        t1:32 = SURF_W
        t0:32 *= t1:32
        t1:32 = mem32[sv3 + abi.PanePlacement.rect + abi.Rect.x]
        t0:32 += t1:32
        t0:32 += 10
        t0:32 = mem32[p_fb + t0 * 4]
        t0:32 >>= 24
        if t0:32 ~= abi.DEFAULT_BG_ALPHA then
            goto .fail4
        end

        // - translucent default background pixel in empty bottom-right of pane has A == DEFAULT_BG_ALPHA
        t0:32 = mem32[sv3 + abi.PanePlacement.rect + abi.Rect.y]
        t0:32 += 300
        t1:32 = SURF_W
        t0:32 *= t1:32
        t1:32 = mem32[sv3 + abi.PanePlacement.rect + abi.Rect.x]
        t0:32 += t1:32
        t0:32 += 200
        t0:32 = mem32[p_fb + t0 * 4]
        t0:32 >>= 24
        if t0:32 ~= abi.DEFAULT_BG_ALPHA then
            goto .fail4
        end

        // - box-drawing '─' at col 5, row 0 has opaque core pixel (A == 255) at center y = grid_y + 10
        t0:32 = mem32[sv3 + abi.PanePlacement.rect + abi.Rect.y]
        t0:32 += abi.PANE_PAD_Y + 10
        t1:32 = SURF_W
        t0:32 *= t1:32
        t1:32 = mem32[sv3 + abi.PanePlacement.rect + abi.Rect.x]
        t0:32 += t1:32
        t0:32 += abi.PANE_PAD_X + 5 * abi.CELL_W + 4
        t0:32 = mem32[p_fb + t0 * 4]
        t0:32 >>= 24
        if t0:32 ~= 255 then
            goto .fail4
        end

        // - block cursor at col 6, row 0 has opaque #E6E9EF (0xFFE6E9EF)
        t0:32 = mem32[sv3 + abi.PanePlacement.rect + abi.Rect.y]
        t0:32 += abi.PANE_PAD_Y + 2
        t1:32 = SURF_W
        t0:32 *= t1:32
        t1:32 = mem32[sv3 + abi.PanePlacement.rect + abi.Rect.x]
        t0:32 += t1:32
        t0:32 += abi.PANE_PAD_X + 6 * abi.CELL_W + 2
        t0:32 = mem32[p_fb + t0 * 4]
        movi @t1, 0xFFE6E9EF
        if t0:32 ~= t1:32 then
            goto .fail4
        end

        // Also test scale = 2 on active pane and re-verify premultiplied invariant!
        a0 = p_surf
        a1 = sv4
        a2 = sv3
        a2 += abi.PanePlacement.rect
        a3:32 = abi.DEFAULT_BG_ALPHA
        a4:32 = paint.PAINT_FLAG_ACTIVE_PANE | paint.PAINT_FLAG_WIN_FOCUSED | paint.PAINT_FLAG_CURSOR_BLINK | paint.PAINT_FLAG_FORCE_FULL
        a5:32 = 2
        invoke paint.paint_pane

        a0 = p_fb
        movi @a1, SURF_PIXELS
        invoke _sweep_premul
        if res:32 ~= 1 then
            goto .fail4
        end

        // Test unfocused hollow cursor (win_focused == 0) + ATTR_INVERSE + ATTR_STRIKE
        t0:32 = abi.ATTR_INVERSE | abi.ATTR_STRIKE
        mem16[sv4 + screen.Screen.pen_attrs] = t0:32
        movi @t0, abi.COLOR_DEFAULT
        mem32[sv4 + screen.Screen.pen_fg] = t0:32
        mem32[sv4 + screen.Screen.pen_bg] = t0:32
        a0 = sv4
        a1:32 = 'I'
        a2:32 = 1
        invoke screen.screen_put_char

        a0 = p_surf
        a1 = sv4
        a2 = sv3
        a2 += abi.PanePlacement.rect
        a3:32 = abi.DEFAULT_BG_ALPHA
        a4:32 = paint.PAINT_FLAG_ACTIVE_PANE | paint.PAINT_FLAG_CURSOR_BLINK | paint.PAINT_FLAG_FORCE_FULL
        a5:32 = 1
        invoke paint.paint_pane

        // Verify hollow cursor top-left pixel at col 7 is #E6E9EF and interior pixel is translucent bg
        t0:32 = mem32[sv3 + abi.PanePlacement.rect + abi.Rect.y]
        t0:32 += abi.PANE_PAD_Y
        t1:32 = SURF_W
        t0:32 *= t1:32
        t1:32 = mem32[sv3 + abi.PanePlacement.rect + abi.Rect.x]
        t0:32 += t1:32
        t0:32 += abi.PANE_PAD_X + 7 * abi.CELL_W
        t0:32 = mem32[p_fb + t0 * 4]
        movi @t1, 0xFFE6E9EF
        if t0:32 ~= t1:32 then
            goto .fail4
        end

        t0:32 = mem32[sv3 + abi.PanePlacement.rect + abi.Rect.y]
        t0:32 += abi.PANE_PAD_Y + 5
        t1:32 = SURF_W
        t0:32 *= t1:32
        t1:32 = mem32[sv3 + abi.PanePlacement.rect + abi.Rect.x]
        t0:32 += t1:32
        t0:32 += abi.PANE_PAD_X + 7 * abi.CELL_W + 4
        t0:32 = mem32[p_fb + t0 * 4]
        t0:32 >>= 24
        if t0:32 ~= abi.DEFAULT_BG_ALPHA then
            goto .fail4
        end

        // Verify inverse cell at col 6 has opaque #E6E9EF background at top-left corner
        t0:32 = mem32[sv3 + abi.PanePlacement.rect + abi.Rect.y]
        t0:32 += abi.PANE_PAD_Y
        t1:32 = SURF_W
        t0:32 *= t1:32
        t1:32 = mem32[sv3 + abi.PanePlacement.rect + abi.Rect.x]
        t0:32 += t1:32
        t0:32 += abi.PANE_PAD_X + 6 * abi.CELL_W
        t0:32 = mem32[p_fb + t0 * 4]
        movi @t1, 0xFFE6E9EF
        if t0:32 ~= t1:32 then
            goto .fail4
        end

        a0 = p_fb
        movi @a1, SURF_PIXELS
        invoke _sweep_premul
        if res:32 ~= 1 then
            goto .fail4
        end

        // Clean up screen mmap
        a0 = sv4
        invoke screen.screen_destroy

        // ====================================================================
        // 4. paint_test_card + Full 480,000-pixel Premultiplied Alpha Sweep
        // ====================================================================
        a0 = p_surf
        a1:32 = abi.DEFAULT_BG_ALPHA
        invoke paint.paint_test_card

        a0 = p_fb
        movi @a1, SURF_PIXELS
        invoke _sweep_premul
        if res:32 ~= 1 then
            goto .fail5
        end

        // Corner pixel (0, 0) must be translucent glass with A == DEFAULT_BG_ALPHA
        t0:32 = mem32[p_fb]
        t0:32 >>= 24
        if t0:32 ~= abi.DEFAULT_BG_ALPHA then
            goto .fail5
        end

        // First swatch at (40, 80) must be opaque 0xFFF7768E
        movi @t0, 80 * SURF_W + 40
        t0:32 = mem32[p_fb + t0 * 4]
        movi @t1, 0xFFF7768E
        if t0:32 ~= t1:32 then
            goto .fail5
        end

        // Text region (32..176, 36..54) must contain opaque glyph core pixels (A == 255)
        sv2:32 = 0                           // opaque count
        sv3:32 = 36
        while sv3:32 <u 54 do
            a2:32 = 32
            while a2:32 <u 176 do
                t0:32 = sv3:32
                t1:32 = SURF_W
                t0:32 *= t1:32
                t0:32 += a2:32
                t0:32 = mem32[p_fb + t0 * 4]
                t0:32 >>= 24
                if t0:32 == 255 then
                    sv2:32 += 1
                end
                a2:32 += 1
            end
            sv3:32 += 1
        end
        if sv2:32 == 0 then
            goto .fail5
        end

        // ====================================================================
        // 5a. STYLE_TAHOE (1-tab progressive disclosure + smart title shortening)
        // ====================================================================
        addr.near @sv2, lstate1
        a0 = sv2
        invoke layout.layout_init
        a0 = sv2
        a1:32 = 1
        invoke layout.layout_add_tab
        a0 = sv2
        a1:32 = 0
        addr.near @a2, str_smart_title
        movi @a3, str_smart_title_end - str_smart_title - 1
        invoke layout.layout_set_tab_title

        a0 = p_surf
        a1 = sv2
        a2:32 = abi.DEFAULT_BG_ALPHA
        a3:32 = paint.PAINT_CHROME_FOCUSED | paint.PAINT_CHROME_CSD | paint.PAINT_CHROME_HOVER_TL | (abi.STYLE_TAHOE << paint.PAINT_CHROME_STYLE_SHIFT)
        invoke paint.paint_header_bar

        // Progressive disclosure: NO bottom hairline at (400, TABBAR_H - 1), exact #14151B glass!
        movi @a0, paint.COLOR_BG_TAHOE
        a1:32 = abi.DEFAULT_BG_ALPHA
        invoke paint.paint_premul_rgb
        movi @t0, (abi.TABBAR_H - 1) * SURF_W + 400
        t0:32 = mem32[p_fb + t0 * 4]
        if t0:32 ~= res:32 then
            goto .fail6
        end

        // Traffic lights centered at (22, 20), (42, 20), (62, 20)
        movi @t0, 20 * SURF_W + 22
        t0:32 = mem32[p_fb + t0 * 4]
        movi @t1, 0xFF3B0B0A
        if t0:32 ~= t1:32 then
            goto .fail6
        end
        movi @t0, 18 * SURF_W + 22
        t0:32 = mem32[p_fb + t0 * 4]
        movi @t1, 0xFFFF5F57
        if t0:32 ~= t1:32 then
            goto .fail6
        end
        movi @t0, 20 * SURF_W + 42
        t0:32 = mem32[p_fb + t0 * 4]
        t0:32 >>= 16
        t0:32 &= 0xFF
        if t0:32 >=u 0x90 then
            goto .fail6
        end
        movi @t0, 18 * SURF_W + 42
        t0:32 = mem32[p_fb + t0 * 4]
        movi @t1, 0xFFFEBC2E
        if t0:32 ~= t1:32 then
            goto .fail6
        end
        movi @t0, 20 * SURF_W + 62
        t0:32 = mem32[p_fb + t0 * 4]
        t0:32 >>= 8
        t0:32 &= 0xFF
        if t0:32 >=u 0x60 then
            goto .fail6
        end
        movi @t0, 18 * SURF_W + 60
        t0:32 = mem32[p_fb + t0 * 4]
        movi @t1, 0xFF28C840
        if t0:32 ~= t1:32 then
            goto .fail6
        end

        // Trailing '+' button in TAHOE: center (776, 20)
        movi @t0, 20 * SURF_W + 776
        t0:32 = mem32[p_fb + t0 * 4]
        movi @t1, paint.COLOR_TAB_NEW_ARGB
        if t0:32 ~= t1:32 then
            goto .fail6
        end

        // Centered smart-shortened title renders opaque glyph core pixels in [300..500, 11..29)
        a3:32 = 0                           // opaque count
        sv3:32 = 11
        while sv3:32 <u 29 do
            a2:32 = 300
            while a2:32 <u 500 do
                t0:32 = sv3:32
                t1:32 = SURF_W
                t0:32 *= t1:32
                t0:32 += a2:32
                t0:32 = mem32[p_fb + t0 * 4]
                t0:32 >>= 24
                if t0:32 == 255 then
                    a3:32 += 1
                end
                a2:32 += 1
            end
            sv3:32 += 1
        end
        if a3:32 == 0 then
            goto .fail6
        end

        a0 = p_fb
        movi @a1, SURF_PIXELS
        invoke _sweep_premul
        if res:32 ~= 1 then
            goto .fail6
        end

        // Unfocused TAHOE CSD header (no hover): all 3 traffic lights muted #3D4254
        a0 = p_surf
        a1 = sv2
        a2:32 = abi.DEFAULT_BG_ALPHA
        a3:32 = paint.PAINT_CHROME_CSD | (abi.STYLE_TAHOE << paint.PAINT_CHROME_STYLE_SHIFT)
        invoke paint.paint_header_bar

        movi @t1, 0xFF3D4254
        movi @t0, 20 * SURF_W + 22
        t0:32 = mem32[p_fb + t0 * 4]
        if t0:32 ~= t1:32 then
            goto .fail6
        end
        movi @t0, 20 * SURF_W + 42
        t0:32 = mem32[p_fb + t0 * 4]
        if t0:32 ~= t1:32 then
            goto .fail6
        end
        movi @t0, 20 * SURF_W + 62
        t0:32 = mem32[p_fb + t0 * 4]
        if t0:32 ~= t1:32 then
            goto .fail6
        end

        a0 = p_fb
        movi @a1, SURF_PIXELS
        invoke _sweep_premul
        if res:32 ~= 1 then
            goto .fail6
        end

        // ====================================================================
        // 5b. STYLE_TAHOE (2-tab Liquid Glass capsules + long title ellipsis + hover)
        // ====================================================================
        a0 = sv5
        a1:32 = abi.STYLE_TAHOE
        invoke layout.layout_set_style
        a0 = sv5
        a1:32 = 1
        addr.near @a2, str_long_title
        movi @a3, str_long_title_end - str_long_title - 1
        invoke layout.layout_set_tab_title

        a0 = p_surf
        a1 = sv5
        a2:32 = abi.DEFAULT_BG_ALPHA
        a3:32 = paint.PAINT_CHROME_FOCUSED | paint.PAINT_CHROME_CSD | paint.PAINT_CHROME_HOVER_NEW | (1 << paint.PAINT_CHROME_HOVER_TAB_SHIFT) | (abi.STYLE_TAHOE << paint.PAINT_CHROME_STYLE_SHIFT)
        invoke paint.paint_header_bar

        // 2-tab TAHOE has subtle bottom hairline at (400, 39)
        movi @t0, (abi.TABBAR_H - 1) * SURF_W + 400
        t0:32 = mem32[p_fb + t0 * 4]
        t0:32 >>= 24
        if t0:32 <=u abi.DEFAULT_BG_ALPHA then
            goto .fail6
        end
        if t0:32 >=u 255 then
            goto .fail6
        end

        // '+' button hovered center (776, 20) brightens to 0xFFE6E9EF
        movi @t0, 20 * SURF_W + 776
        t0:32 = mem32[p_fb + t0 * 4]
        movi @t1, paint.COLOR_TAB_NEW_HOV_ARGB
        if t0:32 ~= t1:32 then
            goto .fail6
        end

        // Active tab 1 capsule interior (600, 8) has elevated glass alpha > DEFAULT_BG_ALPHA
        movi @t0, 8 * SURF_W + 600
        t0:32 = mem32[p_fb + t0 * 4]
        t0:32 >>= 24
        if t0:32 <=u abi.DEFAULT_BG_ALPHA then
            goto .fail6
        end

        // Toggle zoom on active split tab and verify Phosphor corners-out badge renders cleanly
        a0 = sv5
        invoke layout.layout_toggle_zoom
        a0 = p_surf
        a1 = sv5
        a2:32 = abi.DEFAULT_BG_ALPHA
        a3:32 = paint.PAINT_CHROME_FOCUSED | paint.PAINT_CHROME_CSD | (abi.STYLE_TAHOE << paint.PAINT_CHROME_STYLE_SHIFT)
        invoke paint.paint_header_bar
        a0 = sv5
        invoke layout.layout_toggle_zoom

        a0 = p_fb
        movi @a1, SURF_PIXELS
        invoke _sweep_premul
        if res:32 ~= 1 then
            goto .fail6
        end

        // ====================================================================
        // 5c. STYLE_CLASSIC (Sonoma Graphite attached folder tabs + Apple Blue + 10px corners)
        // ====================================================================
        a0 = sv5
        a1:32 = abi.STYLE_CLASSIC
        invoke layout.layout_set_style

        a0 = p_surf
        a1 = sv5
        a2:32 = abi.DEFAULT_BG_ALPHA
        a3:32 = paint.PAINT_CHROME_FOCUSED | paint.PAINT_CHROME_CSD | (abi.STYLE_CLASSIC << paint.PAINT_CHROME_STYLE_SHIFT)
        invoke paint.paint_header_bar

        // Active tab 1 in CLASSIC: erases bottom hairline with #1C1C1E at DEFAULT_BG_ALPHA
        movi @a0, paint.COLOR_BG_CLASSIC
        a1:32 = abi.DEFAULT_BG_ALPHA
        invoke paint.paint_premul_rgb
        movi @t0, (abi.TABBAR_H - 1) * SURF_W + 400
        t0:32 = mem32[p_fb + t0 * 4]
        if t0:32 ~= res:32 then
            goto .fail6
        end

        // 2px Apple Blue (#0A84FF) top edge indicator at (400, 8)
        movi @t0, 8 * SURF_W + 400
        t0:32 = mem32[p_fb + t0 * 4]
        movi @t1, paint.COLOR_ACCENT_CLASSIC_ARGB
        if t0:32 ~= t1:32 then
            goto .fail6
        end

        // Paint active split pane in STYLE_CLASSIC -> verify 2px Apple Blue top indicator
        a0 = sv4
        a1:32 = 36
        a2:32 = 20
        invoke screen.screen_init
        if res ~= 0 then
            goto .fail6
        end

        addr.near @sv3, panes
        sv3 += abi.PanePlacement.SIZE
        a0 = p_surf
        a1 = sv4
        a2 = sv3
        a2 += abi.PanePlacement.rect
        a3:32 = abi.DEFAULT_BG_ALPHA
        a4:32 = paint.PAINT_FLAG_ACTIVE_PANE | paint.PAINT_FLAG_MULTI_PANE | paint.PAINT_FLAG_WIN_FOCUSED | paint.PAINT_FLAG_CURSOR_BLINK | paint.PAINT_FLAG_FORCE_FULL | (abi.STYLE_CLASSIC << paint.PAINT_FLAG_STYLE_SHIFT)
        a5:32 = 1
        invoke paint.paint_pane

        t0:32 = mem32[sv3 + abi.PanePlacement.rect + abi.Rect.y]
        t1:32 = SURF_W
        t0:32 *= t1:32
        t1:32 = mem32[sv3 + abi.PanePlacement.rect + abi.Rect.x]
        t0:32 += t1:32
        t0:32 += 10
        t0:32 = mem32[p_fb + t0 * 4]
        movi @t1, paint.COLOR_ACCENT_CLASSIC_ARGB
        if t0:32 ~= t1:32 then
            goto .fail6
        end

        // Apply 10x10 CLASSIC rounded window frame
        a0 = p_surf
        a1:32 = abi.DEFAULT_BG_ALPHA
        a2:32 = abi.WIN_STATE_CSD | abi.WIN_STATE_FOCUSED
        a3:32 = 1 | (abi.STYLE_CLASSIC << paint.PAINT_FRAME_STYLE_SHIFT)
        invoke paint.paint_window_frame

        // 10x10 corner (0,0) transparent, AA corner pixel (4, 1) has 0 < A < 255
        t0:32 = mem32[p_fb]
        if t0:32 ~= 0 then
            goto .fail6
        end
        movi @t0, 1 * SURF_W + 4
        t0:32 = mem32[p_fb + t0 * 4]
        t0:32 >>= 24
        if t0:32 == 0 then
            goto .fail6
        end
        if t0:32 >=u 255 then
            goto .fail6
        end

        a0 = p_fb
        movi @a1, SURF_PIXELS
        invoke _sweep_premul
        if res:32 ~= 1 then
            goto .fail6
        end

        // ====================================================================
        // 5d. STYLE_MINIMAL (Obsidian borderless underline tabs + monochrome traffic lights)
        // ====================================================================
        a0 = sv5
        a1:32 = abi.STYLE_MINIMAL
        invoke layout.layout_set_style

        // Focused WITHOUT hover: traffic lights are quiet monochrome #3C4152
        a0 = p_surf
        a1 = sv5
        a2:32 = abi.DEFAULT_BG_ALPHA
        a3:32 = paint.PAINT_CHROME_FOCUSED | paint.PAINT_CHROME_CSD | (abi.STYLE_MINIMAL << paint.PAINT_CHROME_STYLE_SHIFT)
        invoke paint.paint_header_bar

        movi @t1, 0xFF3C4152
        movi @t0, 20 * SURF_W + 22
        t0:32 = mem32[p_fb + t0 * 4]
        if t0:32 ~= t1:32 then
            goto .fail6
        end
        movi @t0, 20 * SURF_W + 42
        t0:32 = mem32[p_fb + t0 * 4]
        if t0:32 ~= t1:32 then
            goto .fail6
        end
        movi @t0, 20 * SURF_W + 62
        t0:32 = mem32[p_fb + t0 * 4]
        if t0:32 ~= t1:32 then
            goto .fail6
        end

        // Active tab 1 in MINIMAL: 2px #7AA2F7 bottom underline at (350, 38..39)
        movi @t1, paint.COLOR_ACCENT_ARGB
        movi @t0, 38 * SURF_W + 350
        t0:32 = mem32[p_fb + t0 * 4]
        if t0:32 ~= t1:32 then
            goto .fail6
        end
        movi @t0, 39 * SURF_W + 350
        t0:32 = mem32[p_fb + t0 * 4]
        if t0:32 ~= t1:32 then
            goto .fail6
        end

        // Focused WITH traffic-light hover: lights up in full macOS colors + glyphs!
        a0 = p_surf
        a1 = sv5
        a2:32 = abi.DEFAULT_BG_ALPHA
        a3:32 = paint.PAINT_CHROME_FOCUSED | paint.PAINT_CHROME_CSD | paint.PAINT_CHROME_HOVER_TL | (abi.STYLE_MINIMAL << paint.PAINT_CHROME_STYLE_SHIFT)
        invoke paint.paint_header_bar

        movi @t0, 18 * SURF_W + 22
        t0:32 = mem32[p_fb + t0 * 4]
        movi @t1, 0xFFFF5F57
        if t0:32 ~= t1:32 then
            goto .fail6
        end
        movi @t0, 18 * SURF_W + 42
        t0:32 = mem32[p_fb + t0 * 4]
        movi @t1, 0xFFFEBC2E
        if t0:32 ~= t1:32 then
            goto .fail6
        end
        movi @t0, 18 * SURF_W + 60
        t0:32 = mem32[p_fb + t0 * 4]
        movi @t1, 0xFF28C840
        if t0:32 ~= t1:32 then
            goto .fail6
        end

        // Paint active split pane in STYLE_MINIMAL -> obsidian #0F1117 glass, NO top accent bar!
        a0 = p_surf
        a1 = sv4
        a2 = sv3
        a2 += abi.PanePlacement.rect
        a3:32 = abi.DEFAULT_BG_ALPHA
        a4:32 = paint.PAINT_FLAG_ACTIVE_PANE | paint.PAINT_FLAG_MULTI_PANE | paint.PAINT_FLAG_WIN_FOCUSED | paint.PAINT_FLAG_CURSOR_BLINK | paint.PAINT_FLAG_FORCE_FULL | (abi.STYLE_MINIMAL << paint.PAINT_FLAG_STYLE_SHIFT)
        a5:32 = 1
        invoke paint.paint_pane

        movi @a0, paint.COLOR_BG_MINIMAL
        a1:32 = abi.DEFAULT_BG_ALPHA
        invoke paint.paint_premul_rgb
        t0:32 = mem32[sv3 + abi.PanePlacement.rect + abi.Rect.y]
        t1:32 = SURF_W
        t0:32 *= t1:32
        t1:32 = mem32[sv3 + abi.PanePlacement.rect + abi.Rect.x]
        t0:32 += t1:32
        t0:32 += 10
        t0:32 = mem32[p_fb + t0 * 4]
        if t0:32 ~= res:32 then
            goto .fail6
        end

        a0 = sv4
        invoke screen.screen_destroy

        a0 = p_fb
        movi @a1, SURF_PIXELS
        invoke _sweep_premul
        if res:32 ~= 1 then
            goto .fail6
        end

        // ====================================================================
        // 6. paint_window_frame: 12x12 Golden Gate dual-contrast rounded corners & rim
        // ====================================================================
        a0 = p_surf
        a1:32 = abi.DEFAULT_BG_ALPHA
        invoke paint.paint_test_card

        a0 = p_surf
        a1:32 = abi.DEFAULT_BG_ALPHA
        a2:32 = abi.WIN_STATE_CSD | abi.WIN_STATE_FOCUSED
        a3:32 = 1
        invoke paint.paint_window_frame

        // All 4 outer corners must be 0x00000000
        t0:32 = mem32[p_fb]
        if t0:32 ~= 0 then
            goto .fail7
        end
        movi @t0, SURF_W - 1
        t0:32 = mem32[p_fb + t0 * 4]
        if t0:32 ~= 0 then
            goto .fail7
        end
        movi @t0, (SURF_H - 1) * SURF_W
        t0:32 = mem32[p_fb + t0 * 4]
        if t0:32 ~= 0 then
            goto .fail7
        end
        movi @t0, (SURF_H - 1) * SURF_W + (SURF_W - 1)
        t0:32 = mem32[p_fb + t0 * 4]
        if t0:32 ~= 0 then
            goto .fail7
        end

        // Interior pixel (400, 300) retains translucent glass A == DEFAULT_BG_ALPHA
        movi @t0, 300 * SURF_W + 400
        t0:32 = mem32[p_fb + t0 * 4]
        t0:32 >>= 24
        if t0:32 ~= abi.DEFAULT_BG_ALPHA then
            goto .fail7
        end

        // Dual-contrast top edge: y=0 dark outer stroke, y=1 bright inner specular rim
        movi @t0, 400
        a0:32 = mem32[p_fb + t0 * 4]
        t1:32 = a0:32
        t1:32 >>= 24
        if t1:32 <=u abi.DEFAULT_BG_ALPHA then
            goto .fail7
        end

        movi @t0, SURF_W + 400
        a1:32 = mem32[p_fb + t0 * 4]
        t1:32 = a1:32
        t1:32 >>= 24
        if t1:32 <=u abi.DEFAULT_BG_ALPHA then
            goto .fail7
        end

        a0:32 >>= 16
        a0:32 &= 0xFF                       // R at y=0
        a1:32 >>= 16
        a1:32 &= 0xFF                       // R at y=1
        if a1:32 <=u a0:32 then
            goto .fail7
        end

        // 12x12 AA rounded corner perimeter pixel (6, 1) has 0 < A < DEFAULT_BG_ALPHA
        movi @t0, SURF_W + 6
        t0:32 = mem32[p_fb + t0 * 4]
        t0:32 >>= 24
        if t0:32 == 0 then
            goto .fail7
        end
        if t0:32 >=u abi.DEFAULT_BG_ALPHA then
            goto .fail7
        end

        a0 = p_fb
        movi @a1, SURF_PIXELS
        invoke _sweep_premul
        if res:32 ~= 1 then
            goto .fail7
        end

        // ====================================================================
        // 7. paint_window_frame: WIN_STATE_TILED flattens corners to 0xFF262A38
        // ====================================================================
        a0 = p_surf
        a1:32 = abi.DEFAULT_BG_ALPHA
        a2:32 = abi.WIN_STATE_CSD | abi.WIN_STATE_TILED
        a3:32 = 1
        invoke paint.paint_window_frame

        movi @t1, 0xFF262A38
        t0:32 = mem32[p_fb]
        if t0:32 ~= t1:32 then
            goto .fail8
        end
        movi @t0, SURF_W - 1
        t0:32 = mem32[p_fb + t0 * 4]
        if t0:32 ~= t1:32 then
            goto .fail8
        end
        movi @t0, (SURF_H - 1) * SURF_W
        t0:32 = mem32[p_fb + t0 * 4]
        if t0:32 ~= t1:32 then
            goto .fail8
        end
        movi @t0, (SURF_H - 1) * SURF_W + (SURF_W - 1)
        t0:32 = mem32[p_fb + t0 * 4]
        if t0:32 ~= t1:32 then
            goto .fail8
        end

        a0 = p_fb
        movi @a1, SURF_PIXELS
        invoke _sweep_premul
        if res:32 ~= 1 then
            goto .fail8
        end

        // ====================================================================
        // 8. Heavy Frosted-Glass Material (STYLE_TAHOE + PAINT_CHROME_FROST + PAINT_FRAME_FROST)
        // ====================================================================
        a0 = p_surf
        a1:32 = abi.FROST_BG_ALPHA
        invoke paint.paint_test_card

        a0 = p_surf
        a1 = sv2
        a2:32 = abi.FROST_BG_ALPHA
        a3:32 = paint.PAINT_CHROME_FOCUSED | paint.PAINT_CHROME_CSD | paint.PAINT_CHROME_FROST | (abi.STYLE_TAHOE << paint.PAINT_CHROME_STYLE_SHIFT)
        invoke paint.paint_header_bar

        // Compare (150, 2) vs (150, 30): A(y=2) > A(y=30) && B(y=2) > B(y=30)
        movi @t0, 2 * SURF_W + 150
        a0:32 = mem32[p_fb + t0 * 4]
        movi @t0, 30 * SURF_W + 150
        a1:32 = mem32[p_fb + t0 * 4]
        t0:32 = a0:32
        t0:32 >>= 24
        t1:32 = a1:32
        t1:32 >>= 24
        if t0:32 <=u t1:32 then
            goto .fail9
        end
        a0:32 &= 0xFF
        a1:32 &= 0xFF
        if a0:32 <=u a1:32 then
            goto .fail9
        end

        // Row y=35 is below the 0..31 sheen band -> exact FROST_BG_ALPHA glass
        movi @a0, paint.COLOR_BG_TAHOE
        a1:32 = abi.FROST_BG_ALPHA
        invoke paint.paint_premul_rgb
        movi @t0, 35 * SURF_W + 150
        t0:32 = mem32[p_fb + t0 * 4]
        if t0:32 ~= res:32 then
            goto .fail9
        end

        // 8b. 2-tab STYLE_TAHOE with PAINT_CHROME_FROST: active capsule gleams brighter than non-frost
        a0 = sv5
        a1:32 = abi.STYLE_TAHOE
        invoke layout.layout_set_style

        a0 = p_surf
        a1 = sv5
        a2:32 = abi.FROST_BG_ALPHA
        a3:32 = paint.PAINT_CHROME_FOCUSED | paint.PAINT_CHROME_CSD | (abi.STYLE_TAHOE << paint.PAINT_CHROME_STYLE_SHIFT)
        invoke paint.paint_header_bar
        movi @t0, 8 * SURF_W + 600
        sv3:32 = mem32[p_fb + t0 * 4]
        sv3:32 &= 0xFF                       // non-frost B

        a0 = p_surf
        a1 = sv5
        a2:32 = abi.FROST_BG_ALPHA
        a3:32 = paint.PAINT_CHROME_FOCUSED | paint.PAINT_CHROME_CSD | paint.PAINT_CHROME_FROST | (abi.STYLE_TAHOE << paint.PAINT_CHROME_STYLE_SHIFT)
        invoke paint.paint_header_bar
        movi @t0, 8 * SURF_W + 600
        t0:32 = mem32[p_fb + t0 * 4]
        t0:32 &= 0xFF                       // frost B
        if t0:32 <=u sv3:32 then
            goto .fail9
        end

        // Apply PAINT_FRAME_FROST over frosted header + surface and run 480k sweep
        a0 = p_surf
        a1:32 = abi.FROST_BG_ALPHA
        a2:32 = abi.WIN_STATE_CSD | abi.WIN_STATE_FOCUSED
        a3:32 = 1 | (abi.STYLE_TAHOE << paint.PAINT_FRAME_STYLE_SHIFT) | paint.PAINT_FRAME_FROST
        invoke paint.paint_window_frame

        a0 = p_fb
        movi @a1, SURF_PIXELS
        invoke _sweep_premul
        if res:32 ~= 1 then
            goto .fail9
        end

        // 8c. Isolated 2px frosted top inner bevel check on uniform FROST_BG_ALPHA surface
        a0 = p_surf
        a1:32 = abi.FROST_BG_ALPHA
        invoke paint.paint_test_card

        a0 = p_surf
        a1:32 = abi.FROST_BG_ALPHA
        a2:32 = abi.WIN_STATE_CSD | abi.WIN_STATE_FOCUSED
        a3:32 = 1 | (abi.STYLE_TAHOE << paint.PAINT_FRAME_STYLE_SHIFT) | paint.PAINT_FRAME_FROST
        invoke paint.paint_window_frame

        // y=3 at x=400 is untouched FROST_BG_ALPHA
        movi @t0, 3 * SURF_W + 400
        a0:32 = mem32[p_fb + t0 * 4]
        t1:32 = a0:32
        t1:32 >>= 24
        if t1:32 ~= abi.FROST_BG_ALPHA then
            goto .fail9
        end
        sv2:32 = a0:32
        sv2:32 &= 0xFF                       // B at y=3

        // y=2 at x=400 has soft frost diffusion bevel
        movi @t0, 2 * SURF_W + 400
        a0:32 = mem32[p_fb + t0 * 4]
        t1:32 = a0:32
        t1:32 >>= 24
        if t1:32 <=u abi.FROST_BG_ALPHA then
            goto .fail9
        end
        sv3:32 = a0:32
        sv3:32 &= 0xFF                       // B at y=2
        if sv3:32 <=u sv2:32 then
            goto .fail9
        end

        // y=1 at x=400 has bright specular bevel
        movi @t0, 1 * SURF_W + 400
        a0:32 = mem32[p_fb + t0 * 4]
        t1:32 = a0:32
        t1:32 >>= 24
        if t1:32 <=u abi.FROST_BG_ALPHA then
            goto .fail9
        end
        a0:32 &= 0xFF                       // B at y=1
        if a0:32 <=u sv3:32 then
            goto .fail9
        end

        a0 = p_fb
        movi @a1, SURF_PIXELS
        invoke _sweep_premul
        if res:32 ~= 1 then
            goto .fail9
        end

        // ====================================================================
        // 9. Runtime Surface.font_atlas integration test
        // ====================================================================
        addr.near @sv2, custom_atlas
        t0 = sv2
        t0 += abi.FontAtlas.regular + ('!' - 0x20) * abi.FONT_GLYPH_BYTES
        t1 = 0
        a0:32 = 0xFF
        while t1 <u abi.FONT_GLYPH_BYTES do
            mem8[t0 + t1] = a0:32
            t1 += 1
        end
        movi @t0, abi.FontAtlas.loaded
        a0:32 = 1
        mem32[sv2 + t0] = a0:32

        mem64[p_surf + abi.Surface.font_atlas] = sv2

        a0 = p_surf
        a1:32 = 40
        a2:32 = 40
        addr.near @a3, str_bang
        a4:32 = 1
        movi @a5, 0x00AABBCC
        invoke paint.paint_draw_text_line

        movi @t0, 40 * SURF_W + 40
        t0:32 = mem32[p_fb + t0 * 4]
        movi @t1, 0xFFAABBCC
        if t0:32 ~= t1:32 then
            goto .fail9
        end
        t0 = 0
        mem64[p_surf + abi.Surface.font_atlas] = t0

        a0 = p_fb
        movi @a1, SURF_PIXELS
        invoke _sweep_premul
        if res:32 ~= 1 then
            goto .fail9
        end

        // All tests passed!
        a0:32 = abi.STDOUT
        addr.near @a1, msg_pass
        movi @a2, msg_pass_end - msg_pass
        invoke linux.sys_write_all
        a0:32 = 0
        invoke linux.sys_exit_group

    .fail1:
        sv2:32 = 1
        goto .fail_exit
    .fail2:
        sv2:32 = 2
        goto .fail_exit
    .fail3:
        sv2:32 = 3
        goto .fail_exit
    .fail4:
        sv2:32 = 4
        goto .fail_exit
    .fail5:
        sv2:32 = 5
        goto .fail_exit
    .fail6:
        sv2:32 = 6
        goto .fail_exit
    .fail7:
        sv2:32 = 7
        goto .fail_exit
    .fail8:
        sv2:32 = 8
        goto .fail_exit
    .fail9:
        sv2:32 = 9
    .fail_exit:
        a0:32 = abi.STDERR
        addr.near @a1, msg_fail
        movi @a2, msg_fail_end - msg_fail
        invoke linux.sys_write_all
        a0:32 = sv2:32
        invoke linux.sys_exit_group
    end

emit linux.text
emit font.text
emit icons.text
emit screen.text
emit layout.text
emit paint.text

align 16
str_tab0:     byte "shell", 0
str_tab1:     byte "editor", 0
str_bang:     byte "!", 0
str_smart_title:
              byte "sky@sky-home:~/Projects/rotom", 0
str_smart_title_end:
str_long_title:
              byte "sky@sky-home:~/Projects/rotom/very/long/path/that/must/truncate/cleanly", 0
str_long_title_end:
msg_pass:     byte "PASS test_paint (colors + premul + tahoe_1tab + tahoe_2tab + frost_glass + classic + minimal + smart_title + 12px/10px_corners + tiled + dividers + panes + 480k sweep)\n"
msg_pass_end:
msg_fail:     byte "FAIL test_paint\n"
msg_fail_end:

align 0x1000
text_end:

region bss, address=text_end
surf:         reserve abi.Surface, align=16
content_rect: reserve abi.Rect, align=16
lstate:       reserve layout.LayoutState, align=16
lstate1:      reserve layout.LayoutState, align=16
scr:          reserve screen.Screen, align=16
panes:        reserve abi.PanePlacement[abi.MAX_LEAVES_TAB], align=16
divs:         reserve abi.Rect[abi.MAX_NODES_PER_TAB], align=16
custom_atlas: reserve abi.FontAtlas, align=16
fb:           reserve u32[SURF_PIXELS], align=16
bss_end:      reserve u8[0], align=16
end
