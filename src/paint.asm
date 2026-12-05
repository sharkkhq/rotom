// src/paint.asm — Layer 2: Premultiplied ARGB8888 Renderer, Smoked-Glass Tab Bar,
// Split Dividers, Cell Grid, Cursor Styles & Alpha Test Card
// Dependencies: Layer 0 (abi.asm), Layer 1 (font.asm, icons.asm), Layer 2 (screen.asm, layout.asm)
// Every pixel written to abi.Surface.pixels is premultiplied 0xAARRGGBB (R,G,B <= A).
// Dual-arch portable Kyogre assembly (sysv_x64 + aapcs64) with machine-checkable contracts.

if_arch x86
    bits 64
end

import "std/gfx/blit.asm" as blit
import "std/gfx/ttf.asm" as sttf
import "std/gfx/boxdraw.asm" as boxdraw
import "abi.asm" as abi
import "font.asm" as font
import "icons.asm" as icons
import "screen.asm" as screen
import "layout.asm" as layout
import "svg.asm" as svg
import "themes.asm" as themes
import "ui.asm" as ui

// ============================================================================
// Palette, UI Colors & Style / Flag Constants
// ============================================================================

COLOR_BG_TAHOE     = 0x00101216
COLOR_BG_CLASSIC   = 0x00101216
COLOR_BG_MINIMAL   = 0x00090A0D
COLOR_BG_MAVERICKS = 0x00101216
COLOR_BG_LIGHT     = 0x00FAFAFC
COLOR_BG_MIDNIGHT  = 0x000B101B
COLOR_BG_DEFAULT   = COLOR_BG_TAHOE

COLOR_FG_TAHOE     = 0x00ECEFF4
COLOR_FG_CLASSIC   = 0x00ECEFF4
COLOR_FG_MINIMAL   = 0x00ECEFF4
COLOR_FG_MAVERICKS = 0x00ECEFF4
COLOR_FG_LIGHT     = 0x0014171C
COLOR_FG_DEFAULT   = COLOR_FG_TAHOE

COLOR_ACCENT              = 0x007AA2F7
COLOR_ACCENT_ARGB         = 0xFF7AA2F7
COLOR_ACCENT_CLASSIC      = 0x000A84FF
COLOR_ACCENT_CLASSIC_ARGB = 0xFF0A84FF
COLOR_ACCENT_AQUA         = 0x000A84FF
COLOR_ACCENT_EMERALD      = 0x0028C840
COLOR_ACCENT_AMBER        = 0x00FEBC2E
COLOR_ACCENT_ROSE         = 0x00FF5F57
COLOR_METRO_CLOSE_HOV     = 0x00C42B1C

COLOR_TABBAR_BG          = 0x00131315
COLOR_HDR_CLASSIC        = 0x00131315
COLOR_FRAME_HAIRLINE     = 0xFF262A38
COLOR_FRAME_DARK_STROKE  = 0x00050608
COLOR_FRAME_DARK_FROST   = 0x00040508
COLOR_FROST_SHEEN        = 0x00E8F0FF
COLOR_FROST_CAPSULE      = 0x00EEF3FF
// Pre-blended idempotent translucent divider: rgba(255,255,255,24) over smoked glass (#14151B @ 218)
COLOR_DIVIDER_GLASS_ARGB = 0xDD27282D

COLOR_TL_CLOSE           = 0x00FF5F57
COLOR_TL_MIN             = 0x00FEBC2E
COLOR_TL_MAX             = 0x0028C840
COLOR_TL_MUTED           = 0x003D4254
COLOR_TL_MINIMAL_FOC     = 0x003C4152
COLOR_TL_MINIMAL_UNFOC   = 0x002C303D

COLOR_TL_GLYPH_CLOSE     = 0x003B0B0A
COLOR_TL_GLYPH_MIN       = 0x005A3D04
COLOR_TL_GLYPH_MAX       = 0x000B4314

// paint_header_bar chrome_flags (arg3)
PAINT_CHROME_FOCUSED         = 1 << 0
PAINT_CHROME_CSD             = 1 << 1
PAINT_CHROME_HOVER_TL        = 1 << 2
PAINT_CHROME_HOVER_NEW       = 1 << 3
PAINT_CHROME_STYLE_SHIFT     = 4            // bits 4..5: 0=TAHOE, 1=CLASSIC, 2=MINIMAL, 3=MAVERICKS
PAINT_CHROME_STYLE_MASK      = 0x30
PAINT_CHROME_FROST           = 1 << 6       // bit 6: compositor backdrop blur active (heavier frost)
PAINT_CHROME_HOVER_SETTINGS  = 1 << 7       // bit 7: hovering header Settings sliders button
PAINT_CHROME_HOVER_TAB_SHIFT = 8            // bits 8..15: hovered tab index + 1
PAINT_CHROME_HOVER_MIN       = 1 << 16      // bit 16: hovering Metro Minimize button
PAINT_CHROME_HOVER_MAX       = 1 << 17      // bit 17: hovering Metro Maximize/Restore button
PAINT_CHROME_HOVER_CLOSE     = 1 << 18      // bit 18: hovering Metro Close button (#E81123)
PAINT_CHROME_MAXIMIZED       = 1 << 19      // bit 19: draw Restore double-square on Metro Max button
PAINT_CHROME_SETTINGS_OPEN   = 1 << 20      // bit 20: Settings panel currently open (highlight btn)

// paint_window_frame style packing in arg3 (bit 0 = has_alpha, bits 8..9 = style, bit 10 = frost)
PAINT_FRAME_STYLE_SHIFT      = 8
PAINT_FRAME_STYLE_MASK       = 0x300
PAINT_FRAME_FROST            = 1 << 10

// _paint_blend_pill6 flag in arg5 bit 24: use cool frosted white (0xEEF3FF) for capsule fill
PILL6_FLAG_FROST_TINT        = 1 << 24

// Title & tab colors across styles
COLOR_TAHOE_SINGLE_FOC  = 0x00C8CDD8
COLOR_TAHOE_SINGLE_UNF  = 0x007C8292
COLOR_TAHOE_TAB_ACT     = 0x00F2F4F8
COLOR_TAHOE_TAB_INACT   = 0x00868D9E
COLOR_TAHOE_TAB_HOV     = 0x00C0C6D6

COLOR_CLASSIC_TAB_ACT   = 0x00F5F5F7
COLOR_CLASSIC_TAB_INACT = 0x008E8E93
COLOR_CLASSIC_TAB_HOV   = 0x00C8C8CE

COLOR_MINIMAL_TAB_ACT   = 0x00E8ECF4
COLOR_MINIMAL_TAB_INACT = 0x006B738A
COLOR_MINIMAL_TAB_HOV   = 0x00A6AFC8

COLOR_TAB_FG_ACT        = 0x00F2F4F8
COLOR_TAB_FG_INACT      = 0x00868D9E
COLOR_TAB_FG_INACT_HOV  = 0x00C0C6D6
COLOR_TAB_CLOSE_ACT     = 0x00868D9E
COLOR_TAB_CLOSE_ACT_HOV = 0x00D8DEE9
COLOR_TAB_CLOSE_INACT   = 0x0052586B
COLOR_TAB_CLOSE_HOV     = 0x009AA3B8
COLOR_TAB_NEW_ARGB      = 0xFF8A94B2
COLOR_TAB_NEW_HOV_ARGB  = 0xFFE6E9EF

COLOR_CURSOR_ARGB       = 0xFFE6E9EF
COLOR_CURSOR_CLASSIC    = 0xFFF5F5F7
COLOR_CURSOR_TEXT       = COLOR_BG_TAHOE

// paint_pane flags_u32 (arg4)
PAINT_FLAG_ACTIVE_PANE  = 1 << 0
PAINT_FLAG_WIN_FOCUSED  = 1 << 1
PAINT_FLAG_CURSOR_BLINK = 1 << 2
PAINT_FLAG_MULTI_PANE   = 1 << 3
PAINT_FLAG_FORCE_FULL    = 1 << 4
PAINT_FLAG_STYLE_SHIFT   = 5                 // bits 5..6: 0=TAHOE, 1=CLASSIC, 2=MINIMAL, 3=MAVERICKS
PAINT_FLAG_STYLE_MASK    = 0x60
PAINT_FLAG_HOV_ACT_SHIFT = 8                 // bits 8..10: hovered pane header icon (0=none, 1=split-v, 2=split-h, 3=zoom, 4=close)
PAINT_FLAG_HOV_ACT_MASK  = 0x700
PAINT_FLAG_ZOOMED        = 1 << 11           // bit 11: pane is zoomed (highlights zoom icon in accent!)

// ============================================================================
// Machine-Checkable Contracts (21 routines)
// ============================================================================

contract _paint_blend_over
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 0
    stack_net 0
end

contract _paint_lerp_premul
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 0
    stack_net 0
end

contract _paint_blend_color_rect
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5
    outputs   none
    clobbers  abi.ret0, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 96
    stack_net 0
end

contract _paint_blend_white_rect
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5
    outputs   none
    clobbers  abi.ret0, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 96
    stack_net 0
end

contract _paint_blend_pill6
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5
    outputs   none
    clobbers  abi.ret0, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 256
    stack_net 0
end

contract _paint_draw_smart_title
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5
    outputs   none
    clobbers  abi.ret0, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 576
    stack_net 0
end

contract _paint_dim_rgb
    inputs    abi.arg0
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg3, abi.t0, abi.t1, flags
    stack_max 0
    stack_net 0
end

contract _paint_blit_alpha
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5
    outputs   none
    clobbers  abi.ret0, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 160
    stack_net 0
end

contract _paint_draw_disc12
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3
    outputs   none
    clobbers  abi.ret0, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 128
    stack_net 0
end

contract _paint_draw_icon
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4
    outputs   none
    clobbers  abi.ret0, abi.ret1, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 8320
    stack_net 0
end

contract _paint_apply_corner_px
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 64
    stack_net 0
end

contract _paint_resolve_accent_rgb
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.t0, flags
    stack_max 0
    stack_net 0
end

contract _paint_resolve_bg_rgb
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.t0, flags
    stack_max 0
    stack_net 0
end

contract _paint_chrome_tab
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5
    outputs   none
    clobbers  abi.ret0, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 512
    stack_net 0
end

contract _paint_metro_controls
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   none
    clobbers  abi.ret0, abi.ret1, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 8448
    stack_net 0
end

contract _paint_settings_btn
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3
    outputs   none
    clobbers  abi.ret0, abi.ret1, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 8832
    stack_net 0
end

contract paint_resolve_color
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 0
    stack_net 0
end

contract paint_premul_rgb
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg3, abi.arg4, abi.t0, flags
    stack_max 0
    stack_net 0
end

contract paint_fill_rect
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5
    outputs   none
    clobbers  abi.ret0, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 0
    stack_net 0
end

contract paint_draw_text_line
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5
    outputs   none
    clobbers  abi.ret0, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 256
    stack_net 0
end

contract paint_header_bar
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3
    outputs   none
    clobbers  abi.ret0, abi.ret1, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 10752
    stack_net 0
end

contract paint_tabbar
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   none
    clobbers  abi.ret0, abi.ret1, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 10752
    stack_net 0
end

contract paint_window_frame
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3
    outputs   none
    clobbers  abi.ret0, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 256
    stack_net 0
end

contract paint_dividers
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   none
    clobbers  abi.ret0, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 128
    stack_net 0
end

contract paint_pane
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5
    outputs   none
    clobbers  abi.ret0, abi.ret1, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 11264
    stack_net 0
end

contract paint_test_card
    inputs    abi.arg0, abi.arg1
    outputs   none
    clobbers  abi.ret0, abi.ret1, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 8704
    stack_net 0
end

// ============================================================================
// Implementation & Read-Only Palette Tables (in region text, align=16)
// ============================================================================

region text, align=16

// ----------------------------------------------------------------------------
// Internal: _paint_blend_over(arg0=bg_premul_argb, arg1=fg_rgb24, arg2=cov_u8) -> ret0=premul_argb
// Porter-Duff src-over for opaque foreground (fg_a = 255) with 8-bit coverage cov
// over premultiplied background bg_premul_argb.
// Guarantees out_r, out_g, out_b <= out_a <= 255.
// ----------------------------------------------------------------------------
_paint_blend_over:
    do
        let bg_in @ abi.arg0, fg @ abi.arg1, cov @ abi.arg2
        let tmp @ abi.arg3, inv @ abi.arg4, acc @ abi.arg5
        let bg @ abi.t0, part @ abi.t1, res @ abi.ret0

        bg:32 = bg_in:32
        cov:32 &= 0xFF
        if cov:32 == 0 then
            res:32 = bg:32
            ret
        end
        if cov:32 == 255 then
            res:32 = fg:32
            res:32 &= 0x00FFFFFF
            res:32 |= 0xFF000000
            ret
        end

        inv:32 = 255
        inv:32 -= cov:32                    // inv = 255 - cov

        // out_a = cov + mul255(bg_a, inv)
        res:32 = bg:32
        res:32 >>= 24
        res:32 *= inv:32
        res:32 += 128
        tmp:32 = res:32
        tmp:32 >>= 8
        res:32 += tmp:32
        res:32 >>= 8
        res:32 += cov:32
        res:32 <<= 24
        acc:32 = res:32

        // out_r = mul255(fg_r, cov) + mul255(bg_pr, inv)
        res:32 = fg:32
        res:32 >>= 16
        res:32 &= 0xFF
        res:32 *= cov:32
        res:32 += 128
        tmp:32 = res:32
        tmp:32 >>= 8
        res:32 += tmp:32
        res:32 >>= 8
        part:32 = res:32

        res:32 = bg:32
        res:32 >>= 16
        res:32 &= 0xFF
        res:32 *= inv:32
        res:32 += 128
        tmp:32 = res:32
        tmp:32 >>= 8
        res:32 += tmp:32
        res:32 >>= 8
        res:32 += part:32
        res:32 <<= 16
        acc:32 |= res:32

        // out_g = mul255(fg_g, cov) + mul255(bg_pg, inv)
        res:32 = fg:32
        res:32 >>= 8
        res:32 &= 0xFF
        res:32 *= cov:32
        res:32 += 128
        tmp:32 = res:32
        tmp:32 >>= 8
        res:32 += tmp:32
        res:32 >>= 8
        part:32 = res:32

        res:32 = bg:32
        res:32 >>= 8
        res:32 &= 0xFF
        res:32 *= inv:32
        res:32 += 128
        tmp:32 = res:32
        tmp:32 >>= 8
        res:32 += tmp:32
        res:32 >>= 8
        res:32 += part:32
        res:32 <<= 8
        acc:32 |= res:32

        // out_b = mul255(fg_b, cov) + mul255(bg_pb, inv)
        res:32 = fg:32
        res:32 &= 0xFF
        res:32 *= cov:32
        res:32 += 128
        tmp:32 = res:32
        tmp:32 >>= 8
        res:32 += tmp:32
        res:32 >>= 8
        part:32 = res:32

        res:32 = bg:32
        res:32 &= 0xFF
        res:32 *= inv:32
        res:32 += 128
        tmp:32 = res:32
        tmp:32 >>= 8
        res:32 += tmp:32
        res:32 >>= 8
        res:32 += part:32
        res:32 |= acc:32
        ret
    end

// ----------------------------------------------------------------------------
// Internal: _paint_lerp_premul(arg0=bg_premul, arg1=fg_premul, arg2=cov_u8) -> ret0=premul_argb
// Channel-wise linear interpolation between two premultiplied ARGB8888 pixels.
// Since mul255 is monotone in its first argument, guarantees out_r,g,b <= out_a <= 255.
// ----------------------------------------------------------------------------
_paint_lerp_premul:
    do
        let bg_in @ abi.arg0, fg @ abi.arg1, cov @ abi.arg2
        let tmp @ abi.arg3, inv @ abi.arg4, acc @ abi.arg5
        let bg @ abi.t0, part @ abi.t1, res @ abi.ret0

        bg:32 = bg_in:32
        cov:32 &= 0xFF
        if cov:32 == 0 then
            res:32 = bg:32
            ret
        end
        if cov:32 == 255 then
            res:32 = fg:32
            ret
        end

        inv:32 = 255
        inv:32 -= cov:32

        // out_a = mul255(fg_a, cov) + mul255(bg_a, inv)
        res:32 = fg:32
        res:32 >>= 24
        res:32 *= cov:32
        res:32 += 128
        tmp:32 = res:32
        tmp:32 >>= 8
        res:32 += tmp:32
        res:32 >>= 8
        part:32 = res:32

        res:32 = bg:32
        res:32 >>= 24
        res:32 *= inv:32
        res:32 += 128
        tmp:32 = res:32
        tmp:32 >>= 8
        res:32 += tmp:32
        res:32 >>= 8
        res:32 += part:32
        res:32 <<= 24
        acc:32 = res:32

        // out_r = mul255(fg_r, cov) + mul255(bg_r, inv)
        res:32 = fg:32
        res:32 >>= 16
        res:32 &= 0xFF
        res:32 *= cov:32
        res:32 += 128
        tmp:32 = res:32
        tmp:32 >>= 8
        res:32 += tmp:32
        res:32 >>= 8
        part:32 = res:32

        res:32 = bg:32
        res:32 >>= 16
        res:32 &= 0xFF
        res:32 *= inv:32
        res:32 += 128
        tmp:32 = res:32
        tmp:32 >>= 8
        res:32 += tmp:32
        res:32 >>= 8
        res:32 += part:32
        res:32 <<= 16
        acc:32 |= res:32

        // out_g = mul255(fg_g, cov) + mul255(bg_g, inv)
        res:32 = fg:32
        res:32 >>= 8
        res:32 &= 0xFF
        res:32 *= cov:32
        res:32 += 128
        tmp:32 = res:32
        tmp:32 >>= 8
        res:32 += tmp:32
        res:32 >>= 8
        part:32 = res:32

        res:32 = bg:32
        res:32 >>= 8
        res:32 &= 0xFF
        res:32 *= inv:32
        res:32 += 128
        tmp:32 = res:32
        tmp:32 >>= 8
        res:32 += tmp:32
        res:32 >>= 8
        res:32 += part:32
        res:32 <<= 8
        acc:32 |= res:32

        // out_b = mul255(fg_b, cov) + mul255(bg_b, inv)
        res:32 = fg:32
        res:32 &= 0xFF
        res:32 *= cov:32
        res:32 += 128
        tmp:32 = res:32
        tmp:32 >>= 8
        res:32 += tmp:32
        res:32 >>= 8
        part:32 = res:32

        res:32 = bg:32
        res:32 &= 0xFF
        res:32 *= inv:32
        res:32 += 128
        tmp:32 = res:32
        tmp:32 >>= 8
        res:32 += tmp:32
        res:32 >>= 8
        res:32 += part:32
        res:32 |= acc:32
        ret
    end

// ----------------------------------------------------------------------------
// Internal: _paint_blend_color_rect(arg0=abi.Surface*, arg1=x, arg2=y, arg3=w, arg4=h, arg5=(alpha_u8<<24)|rgb24)
// Blends translucent color rgba(r, g, b, alpha_u8) over clipped rect [x, x+w) x [y, y+h).
// ----------------------------------------------------------------------------
_paint_blend_color_rect:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let a4 @ abi.arg4, a5 @ abi.arg5, t0 @ abi.t0, t1 @ abi.t1
        let res @ abi.ret0
        let row_ptr @ abi.s0, stride @ abi.s1, cw @ abi.s2, clip_h @ abi.s3
        let alpha @ abi.s4, col @ abi.s5

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, locals(rgb: u32), align 16
            if a0 == 0 then
                goto .done
            end
            row_ptr = mem64[a0 + abi.Surface.pixels]
            if row_ptr == 0 then
                goto .done
            end
            if a3:32 <=s 0 then
                goto .done
            end
            if a4:32 <=s 0 then
                goto .done
            end

            t0:32 = a5:32
            t0:32 &= 0x00FFFFFF
            mem32[stack + frame.rgb] = t0:32
            a5:32 >>= 24
            if a5:32 == 0 then
                goto .done
            end

            // Clip X: [a1, t0)
            t0:32 = a1:32
            t0:32 += a3:32
            if a1:32 <s 0 then
                a1:32 = 0
            end
            t1:32 = mem32[a0 + abi.Surface.width]
            if t0:32 >s t1:32 then
                t0:32 = t1:32
            end
            if a1:32 >=s t0:32 then
                goto .done
            end
            t0:32 -= a1:32                  // t0 = cw (> 0)

            // Clip Y: [a2, a4)
            a4:32 += a2:32
            if a2:32 <s 0 then
                a2:32 = 0
            end
            t1:32 = mem32[a0 + abi.Surface.height]
            if a4:32 >s t1:32 then
                a4:32 = t1:32
            end
            if a2:32 >=s a4:32 then
                goto .done
            end
            a4:32 -= a2:32                  // a4 = ch (> 0)

            stride:32 = mem32[a0 + abi.Surface.stride_bytes]
            t1:32 = a2:32
            t1 *= stride
            row_ptr += t1
            t1:32 = a1:32
            t1 <<= 2
            row_ptr += t1

            cw:32 = t0:32
            clip_h:32 = a4:32
            alpha:32 = a5:32

            repeat
                col = 0
                repeat
                    a0:32 = mem32[row_ptr + col * 4]
                    a1:32 = mem32[stack + frame.rgb]
                    a2:32 = alpha:32
                    invoke _paint_blend_over
                    mem32[row_ptr + col * 4] = res:32
                    col += 1
                until col == cw
                row_ptr += stride
                clip_h:32 -= 1
            until clip_h:32 == 0

        .done:
        end
        ret
    end

// ----------------------------------------------------------------------------
// Internal: _paint_blend_white_rect(arg0=abi.Surface*, arg1=x, arg2=y, arg3=w, arg4=h, arg5=alpha_u8)
// Blends translucent white rgba(255, 255, 255, alpha_u8) over clipped rect [x, x+w) x [y, y+h).
// ----------------------------------------------------------------------------
_paint_blend_white_rect:
    do
        let a5 @ abi.arg5, t0 @ abi.t0
        a5:32 &= 0xFF
        a5:32 <<= 24
        movi @t0, 0x00FFFFFF
        a5:32 |= t0:32
        tail_invoke _paint_blend_color_rect
    end

// ----------------------------------------------------------------------------
// Internal: _paint_blend_pill6(
//     arg0=abi.Surface*, arg1=x, arg2=y, arg3=w, arg4=h,
//     arg5=(frost_flag << 24) | (rim_alpha << 16) | (top_alpha << 8) | fill_alpha
// )
// Blends a 6px-radius Liquid Glass rounded capsule over existing glass pixels.
// Requires w >= 12 and h >= 12. Preserves R,G,B <= A <= 255 everywhere.
// ----------------------------------------------------------------------------
_paint_blend_pill6:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let a4 @ abi.arg4, a5 @ abi.arg5, t0 @ abi.t0, t1 @ abi.t1
        let res @ abi.ret0
        let top_row @ abi.s0, bot_row @ abi.s1, dy @ abi.s2, dx_i @ abi.s3
        let lx @ abi.s4, rx @ abi.s5

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, locals(surf: u64, x: i32, y: i32, w: i32, h: i32, fill_a: u32, top_a: u32, rim_a: u32, fill_rgb: u32, c_cov: u32, r_cov: u32, surf_w: i32, surf_h: i32, stride: u32), align 16
            if a0 == 0 then
                goto .done
            end
            t0 = mem64[a0 + abi.Surface.pixels]
            if t0 == 0 then
                goto .done
            end
            if a3:32 <s 12 then
                goto .done
            end
            if a4:32 <s 12 then
                goto .done
            end

            mem64[stack + frame.surf] = a0
            mem32[stack + frame.x] = a1:32
            mem32[stack + frame.y] = a2:32
            mem32[stack + frame.w] = a3:32
            mem32[stack + frame.h] = a4:32

            t0:32 = a5:32
            t0:32 &= 0xFF
            mem32[stack + frame.fill_a] = t0:32
            t0:32 = a5:32
            t0:32 >>= 8
            t0:32 &= 0xFF
            mem32[stack + frame.top_a] = t0:32
            t0:32 = a5:32
            t0:32 >>= 16
            t0:32 &= 0xFF
            mem32[stack + frame.rim_a] = t0:32

            movi @t0, 0x00FFFFFF
            t1:32 = a5:32
            t1:32 &= PILL6_FLAG_FROST_TINT
            if t1:32 ~= 0 then
                movi @t0, COLOR_FROST_CAPSULE
            end
            mem32[stack + frame.fill_rgb] = t0:32

            t0:32 = mem32[a0 + abi.Surface.width]
            mem32[stack + frame.surf_w] = t0:32
            t0:32 = mem32[a0 + abi.Surface.height]
            mem32[stack + frame.surf_h] = t0:32
            t0:32 = mem32[a0 + abi.Surface.stride_bytes]
            mem32[stack + frame.stride] = t0:32

            // 1. Interior fill (if fill_a > 0)
            t0:32 = mem32[stack + frame.fill_a]
            if t0:32 ~= 0 then
                // Middle band: [x, y+6, w, h-12)
                a4:32 = mem32[stack + frame.h]
                a4:32 -= 12
                if a4:32 >s 0 then
                    a0 = mem64[stack + frame.surf]
                    a1:32 = mem32[stack + frame.x]
                    a2:32 = mem32[stack + frame.y]
                    a2:32 += 6
                    a3:32 = mem32[stack + frame.w]
                    a5:32 = mem32[stack + frame.fill_a]
                    a5:32 <<= 24
                    t0:32 = mem32[stack + frame.fill_rgb]
                    a5:32 |= t0:32
                    invoke _paint_blend_color_rect
                end

                // Top middle strip: [x+6, y, w-12, 6)
                a3:32 = mem32[stack + frame.w]
                a3:32 -= 12
                if a3:32 >s 0 then
                    a0 = mem64[stack + frame.surf]
                    a1:32 = mem32[stack + frame.x]
                    a1:32 += 6
                    a2:32 = mem32[stack + frame.y]
                    a4:32 = 6
                    a5:32 = mem32[stack + frame.fill_a]
                    a5:32 <<= 24
                    t0:32 = mem32[stack + frame.fill_rgb]
                    a5:32 |= t0:32
                    invoke _paint_blend_color_rect

                    // Bottom middle strip: [x+6, y+h-6, w-12, 6)
                    a0 = mem64[stack + frame.surf]
                    a1:32 = mem32[stack + frame.x]
                    a1:32 += 6
                    a2:32 = mem32[stack + frame.y]
                    t0:32 = mem32[stack + frame.h]
                    a2:32 += t0:32
                    a2:32 -= 6
                    a3:32 = mem32[stack + frame.w]
                    a3:32 -= 12
                    a4:32 = 6
                    a5:32 = mem32[stack + frame.fill_a]
                    a5:32 <<= 24
                    t0:32 = mem32[stack + frame.fill_rgb]
                    a5:32 |= t0:32
                    invoke _paint_blend_color_rect
                end
            end

            // 2. 6x6 AA rounded corners (TL, TR, BL, BR)
            dy:32 = 0
            while dy:32 <u 6 do
                // top_row = row ptr at y + dy (0 if out of bounds)
                top_row = 0
                t0:32 = mem32[stack + frame.y]
                t0:32 += dy:32
                if t0:32 >=s 0 then
                    t1:32 = mem32[stack + frame.surf_h]
                    if t0:32 <s t1:32 then
                        t1:32 = mem32[stack + frame.stride]
                        t0 *= t1
                        a0 = mem64[stack + frame.surf]
                        top_row = mem64[a0 + abi.Surface.pixels]
                        top_row += t0
                    end
                end

                // bot_row = row ptr at y + h - 1 - dy (0 if out of bounds)
                bot_row = 0
                t0:32 = mem32[stack + frame.y]
                t1:32 = mem32[stack + frame.h]
                t0:32 += t1:32
                t0:32 -= 1
                t0:32 -= dy:32
                if t0:32 >=s 0 then
                    t1:32 = mem32[stack + frame.surf_h]
                    if t0:32 <s t1:32 then
                        t1:32 = mem32[stack + frame.stride]
                        t0 *= t1
                        a0 = mem64[stack + frame.surf]
                        bot_row = mem64[a0 + abi.Surface.pixels]
                        bot_row += t0
                    end
                end

                dx_i:32 = 0
                while dx_i:32 <u 6 do
                    t0:32 = 6
                    t0:32 *= dy:32
                    t0:32 += dx_i:32

                    addr.near @a3, paint_tab_corner_mask
                    a2:32 = mem8[a3 + t0]
                    t1:32 = mem32[stack + frame.fill_a]
                    a2:32 *= t1:32
                    a2:32 += 128
                    a2:32 >>= 8
                    mem32[stack + frame.c_cov] = a2:32

                    addr.near @a3, paint_tab_corner_rim
                    a4:32 = mem8[a3 + t0]
                    t1:32 = mem32[stack + frame.rim_a]
                    a4:32 *= t1:32
                    a4:32 += 15
                    a4:32 >>= 5
                    mem32[stack + frame.r_cov] = a4:32

                    t0:32 = a2:32
                    t0:32 |= a4:32
                    if t0:32 ~= 0 then
                        lx:32 = mem32[stack + frame.x]
                        lx:32 += dx_i:32
                        rx:32 = mem32[stack + frame.x]
                        t0:32 = mem32[stack + frame.w]
                        rx:32 += t0:32
                        rx:32 -= 1
                        rx:32 -= dx_i:32

                        // Combine effective blend cov = min(255, c_cov + r_cov)
                        a2:32 += a4:32
                        if a2:32 >s 255 then
                            a2:32 = 255
                        end
                        mem32[stack + frame.c_cov] = a2:32

                        if top_row ~= 0 then
                            // TL
                            if lx:32 >=s 0 then
                                t0:32 = mem32[stack + frame.surf_w]
                                if lx:32 <s t0:32 then
                                    a0:32 = mem32[top_row + lx * 4]
                                    a1:32 = mem32[stack + frame.fill_rgb]
                                    a2:32 = mem32[stack + frame.c_cov]
                                    invoke _paint_blend_over
                                    mem32[top_row + lx * 4] = res:32
                                end
                            end
                            // TR
                            if rx:32 >=s 0 then
                                t0:32 = mem32[stack + frame.surf_w]
                                if rx:32 <s t0:32 then
                                    a0:32 = mem32[top_row + rx * 4]
                                    a1:32 = mem32[stack + frame.fill_rgb]
                                    a2:32 = mem32[stack + frame.c_cov]
                                    invoke _paint_blend_over
                                    mem32[top_row + rx * 4] = res:32
                                end
                            end
                        end

                        if bot_row ~= 0 then
                            // BL
                            if lx:32 >=s 0 then
                                t0:32 = mem32[stack + frame.surf_w]
                                if lx:32 <s t0:32 then
                                    a0:32 = mem32[bot_row + lx * 4]
                                    a1:32 = mem32[stack + frame.fill_rgb]
                                    a2:32 = mem32[stack + frame.c_cov]
                                    invoke _paint_blend_over
                                    mem32[bot_row + lx * 4] = res:32
                                end
                            end
                            // BR
                            if rx:32 >=s 0 then
                                t0:32 = mem32[stack + frame.surf_w]
                                if rx:32 <s t0:32 then
                                    a0:32 = mem32[bot_row + rx * 4]
                                    a1:32 = mem32[stack + frame.fill_rgb]
                                    a2:32 = mem32[stack + frame.c_cov]
                                    invoke _paint_blend_over
                                    mem32[bot_row + rx * 4] = res:32
                                end
                            end
                        end
                    end

                    dx_i:32 += 1
                end
                dy:32 += 1
            end

            // 3. Straight specular rim edges (top highlight + bottom/left/right rim)
            a5:32 = mem32[stack + frame.top_a]
            if a5:32 ~= 0 then
                a3:32 = mem32[stack + frame.w]
                a3:32 -= 12
                if a3:32 >s 0 then
                    a0 = mem64[stack + frame.surf]
                    a1:32 = mem32[stack + frame.x]
                    a1:32 += 6
                    a2:32 = mem32[stack + frame.y]
                    a4:32 = 1
                    invoke _paint_blend_white_rect
                end
            end

            a5:32 = mem32[stack + frame.rim_a]
            if a5:32 ~= 0 then
                a3:32 = mem32[stack + frame.w]
                a3:32 -= 12
                if a3:32 >s 0 then
                    a0 = mem64[stack + frame.surf]
                    a1:32 = mem32[stack + frame.x]
                    a1:32 += 6
                    a2:32 = mem32[stack + frame.y]
                    t0:32 = mem32[stack + frame.h]
                    a2:32 += t0:32
                    a2:32 -= 1
                    a4:32 = 1
                    a5:32 = mem32[stack + frame.rim_a]
                    invoke _paint_blend_white_rect
                end

                a4:32 = mem32[stack + frame.h]
                a4:32 -= 12
                if a4:32 >s 0 then
                    // Left edge
                    a0 = mem64[stack + frame.surf]
                    a1:32 = mem32[stack + frame.x]
                    a2:32 = mem32[stack + frame.y]
                    a2:32 += 6
                    a3:32 = 1
                    a5:32 = mem32[stack + frame.rim_a]
                    invoke _paint_blend_white_rect

                    // Right edge
                    a0 = mem64[stack + frame.surf]
                    a1:32 = mem32[stack + frame.x]
                    t0:32 = mem32[stack + frame.w]
                    a1:32 += t0:32
                    a1:32 -= 1
                    a2:32 = mem32[stack + frame.y]
                    a2:32 += 6
                    a3:32 = 1
                    a4:32 = mem32[stack + frame.h]
                    a4:32 -= 12
                    a5:32 = mem32[stack + frame.rim_a]
                    invoke _paint_blend_white_rect
                end
            end

        .done:
        end
        ret
    end

// ----------------------------------------------------------------------------
// Internal: _paint_draw_smart_title(
//     arg0=abi.Surface*, arg1=box_x, arg2=box_w, arg3=y, arg4=cstr, arg5=fg_rgb24
// )
// Strips noisy "user@host:" prefix when ':' is preceded by '@', centers cleanly
// inside [box_x, box_x + box_w), and truncates with U+2026 ellipsis if wider.
// ----------------------------------------------------------------------------
_paint_draw_smart_title:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let a4 @ abi.arg4, a5 @ abi.arg5, t0 @ abi.t0, t1 @ abi.t1
        let res @ abi.ret0
        let scan @ abi.s0, disp_str @ abi.s1, max_chars @ abi.s2
        let seen_at @ abi.s3, slen @ abi.s4, disp_chars @ abi.s5

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, locals(ell_buf: u8[176], surf: u64, box_x: i32, box_w: i32, y: i32, fg_rgb: u32, start_x: i32, draw_chars: u32, use_ell: u32), align 16
            if a0 == 0 then
                goto .done
            end
            if a4 == 0 then
                goto .done
            end
            if a2:32 <s abi.GLYPH_W then
                goto .done
            end

            mem64[stack + frame.surf] = a0
            mem32[stack + frame.box_x] = a1:32
            mem32[stack + frame.box_w] = a2:32
            mem32[stack + frame.y] = a3:32
            a5:32 &= 0x00FFFFFF
            mem32[stack + frame.fg_rgb] = a5:32

            // max_chars = box_w / GLYPH_W
            res:32 = a2:32
            a3:32 = abi.GLYPH_W
            if_arch aarch64
                udiv @res:32, @res:32, @a3:32
            elseif_arch x86
                xor edx, edx
                div @a3:32
            end
            if res:32 == 0 then
                goto .done
            end
            max_chars:32 = res:32

            // Smart prefix strip: if ':' appears after '@' and has trailing text, skip past ':'
            disp_str = a4
            scan = a4
            seen_at:32 = 0
        .scan_prefix:
            t0:32 = mem8[scan]
            if t0:32 == 0 then
                goto .measure_len
            end
            if t0:32 == '@' then
                seen_at:32 = 1
            elseif t0:32 == ':' then
                if seen_at:32 ~= 0 then
                    t1:32 = mem8[scan + 1]
                    if t1:32 ~= 0 then
                        disp_str = scan
                        disp_str += 1
                    end
                    goto .measure_len
                end
            end
            scan += 1
            goto .scan_prefix

        .measure_len:
            slen:32 = 0
            while slen:32 <u 256 do
                t0:32 = mem8[disp_str + slen]
                if t0:32 == 0 then
                    goto .len_done
                end
                slen:32 += 1
            end
        .len_done:
            if slen:32 == 0 then
                goto .done
            end

            // Decide draw_chars & use_ell
            t0:32 = 0
            mem32[stack + frame.use_ell] = t0:32
            if slen:32 <=u max_chars:32 then
                mem32[stack + frame.draw_chars] = slen:32
                disp_chars:32 = slen:32
            elseif max_chars:32 <u 2 then
                t0:32 = 1
                mem32[stack + frame.draw_chars] = t0:32
                disp_chars:32 = 1
            else
                t0:32 = max_chars:32
                t0:32 -= 1
                mem32[stack + frame.draw_chars] = t0:32
                t0:32 = 1
                mem32[stack + frame.use_ell] = t0:32
                disp_chars:32 = max_chars:32
            end

            // start_x = box_x + max(0, (box_w - disp_chars * GLYPH_W) / 2)
            t0:32 = abi.GLYPH_W
            t0:32 *= disp_chars:32
            t1:32 = mem32[stack + frame.box_w]
            t1:32 -= t0:32
            if t1:32 >s 0 then
                t1:32 >>= 1
            else
                t1:32 = 0
            end
            t0:32 = mem32[stack + frame.box_x]
            t1:32 += t0:32
            mem32[stack + frame.start_x] = t1:32

            // Draw prefix text
            a0 = mem64[stack + frame.surf]
            a1:32 = t1:32
            a2:32 = mem32[stack + frame.y]
            a3 = disp_str
            a4:32 = mem32[stack + frame.draw_chars]
            a5:32 = mem32[stack + frame.fg_rgb]
            invoke paint_draw_text_line

            // Optional crisp procedural ellipsis U+2026
            t0:32 = mem32[stack + frame.use_ell]
            if t0:32 ~= 0 then
                a0:32 = 0x2026
                addr_stack @a1, frame.ell_buf
                a2:32 = abi.GLYPH_W
                a3:32 = abi.GLYPH_H
                invoke font.font_rasterize_procedural

                t0:32 = mem32[stack + frame.draw_chars]
                t1:32 = abi.GLYPH_W
                t0:32 *= t1:32
                t1:32 = mem32[stack + frame.start_x]
                t0:32 += t1:32              // ell_x (zero-extended in 64-bit)
                a2:32 = mem32[stack + frame.y]
                a2 <<= 32
                a2 |= t0

                a0 = mem64[stack + frame.surf]
                addr_stack @a1, frame.ell_buf
                movi @a3, (abi.GLYPH_H << 32) | abi.GLYPH_W
                a4:32 = mem32[stack + frame.fg_rgb]
                a5 = 0
                invoke _paint_blit_alpha
            end

        .done:
        end
        ret
    end

// ----------------------------------------------------------------------------
// Internal: _paint_dim_rgb(arg0=rgb24) -> ret0=rgb24 (~76% brightness: (c * 195) >> 8, ~24% dim)
// ----------------------------------------------------------------------------
_paint_dim_rgb:
    do
        let rgb_in @ abi.arg0, acc @ abi.arg3, rgb @ abi.t0, k195 @ abi.t1, res @ abi.ret0
        rgb:32 = rgb_in:32
        k195:32 = 195

        res:32 = rgb:32
        res:32 >>= 16
        res:32 &= 0xFF
        res:32 *= k195:32
        res:32 >>= 8
        res:32 <<= 16
        acc:32 = res:32

        res:32 = rgb:32
        res:32 >>= 8
        res:32 &= 0xFF
        res:32 *= k195:32
        res:32 >>= 8
        res:32 <<= 8
        acc:32 |= res:32

        res:32 = rgb:32
        res:32 &= 0xFF
        res:32 *= k195:32
        res:32 >>= 8
        res:32 |= acc:32
        ret
    end

// ----------------------------------------------------------------------------
// Internal: _paint_blit_alpha(
//     arg0 = abi.Surface*,
//     arg1 = u8* cov_buf,
//     arg2 = (dst_y_i32 << 32) | (dst_x_i32 & 0xFFFFFFFF),
//     arg3 = (buf_h_u32 << 32) | (buf_w_u32 & 0xFFFFFFFF),
//     arg4 = fg_rgb24,
//     arg5 = abi.Rect* clip_rect (0 -> full surface)
// )
// Blits an 8-bit coverage buffer onto Surface using gamma boost + premultiplied src-over.
// ----------------------------------------------------------------------------
_paint_blit_alpha:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let a4 @ abi.arg4, a5 @ abi.arg5, t0 @ abi.t0, t1 @ abi.t1
        let res @ abi.ret0
        let dst_row @ abi.s0, src_row @ abi.s1, cols @ abi.s2, cy1 @ abi.s3
        let row_y @ abi.s4, col @ abi.s5

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, locals(surf: u64, buf: u64, dst_x: i32, dst_y: i32, buf_w: i32, buf_h: i32, x_start: i32, x_end: i32, y_end: i32, fg_rgb: u32, fg_opaque: u32, stride: u32), align 16
            if a0 == 0 then
                goto .done
            end
            if a1 == 0 then
                goto .done
            end
            t0 = mem64[a0 + abi.Surface.pixels]
            if t0 == 0 then
                goto .done
            end

            mem64[stack + frame.surf] = a0
            mem64[stack + frame.buf] = a1
            mem32[stack + frame.dst_x] = a2:32
            a2 >>>= 32
            mem32[stack + frame.dst_y] = a2:32
            mem32[stack + frame.buf_w] = a3:32
            a3 >>= 32
            mem32[stack + frame.buf_h] = a3:32

            a4:32 &= 0x00FFFFFF
            mem32[stack + frame.fg_rgb] = a4:32
            a4:32 |= 0xFF000000
            mem32[stack + frame.fg_opaque] = a4:32

            t0:32 = mem32[a0 + abi.Surface.stride_bytes]
            mem32[stack + frame.stride] = t0:32

            // Effective clip bounds: [t0, t1) x [cols, cy1)
            t0:32 = 0                               // clip_x0
            cols:32 = 0                             // clip_y0
            t1:32 = mem32[a0 + abi.Surface.width]   // clip_x1
            cy1:32 = mem32[a0 + abi.Surface.height] // clip_y1

            if a5 ~= 0 then
                a2:32 = mem32[a5 + abi.Rect.x]
                if a2:32 >s t0:32 then
                    t0:32 = a2:32
                end
                a2:32 = mem32[a5 + abi.Rect.y]
                if a2:32 >s cols:32 then
                    cols:32 = a2:32
                end
                a2:32 = mem32[a5 + abi.Rect.x]
                a3:32 = mem32[a5 + abi.Rect.w]
                a2:32 += a3:32
                if a2:32 <s t1:32 then
                    t1:32 = a2:32
                end
                a2:32 = mem32[a5 + abi.Rect.y]
                a3:32 = mem32[a5 + abi.Rect.h]
                a2:32 += a3:32
                if a2:32 <s cy1:32 then
                    cy1:32 = a2:32
                end
            end

            if t0:32 >=s t1:32 then
                goto .done
            end
            if cols:32 >=s cy1:32 then
                goto .done
            end

            // x_start = max(0, clip_x0 - dst_x), x_end = min(buf_w, clip_x1 - dst_x)
            a2:32 = mem32[stack + frame.dst_x]
            t0:32 -= a2:32
            if t0:32 <s 0 then
                t0:32 = 0
            end
            mem32[stack + frame.x_start] = t0:32

            t1:32 -= a2:32
            a3:32 = mem32[stack + frame.buf_w]
            if t1:32 >s a3:32 then
                t1:32 = a3:32
            end
            if t0:32 >=s t1:32 then
                goto .done
            end
            mem32[stack + frame.x_end] = t1:32

            // row_y = y_start = max(0, clip_y0 - dst_y), y_end = min(buf_h, clip_y1 - dst_y)
            a2:32 = mem32[stack + frame.dst_y]
            row_y:32 = cols:32
            row_y:32 -= a2:32
            if row_y:32 <s 0 then
                row_y:32 = 0
            end
            cy1:32 -= a2:32
            a3:32 = mem32[stack + frame.buf_h]
            if cy1:32 >s a3:32 then
                cy1:32 = a3:32
            end
            if row_y:32 >=s cy1:32 then
                goto .done
            end
            mem32[stack + frame.y_end] = cy1:32

            // Initial row pointers:
            // dst_row = surf.pixels + (dst_y + y_start) * stride + (dst_x + x_start) * 4
            // src_row = buf + y_start * buf_w + x_start
            a0 = mem64[stack + frame.surf]
            dst_row = mem64[a0 + abi.Surface.pixels]
            t0:32 = mem32[stack + frame.dst_y]
            t0:32 += row_y:32
            t1:32 = mem32[stack + frame.stride]
            t0 *= t1
            dst_row += t0
            t0:32 = mem32[stack + frame.dst_x]
            t1:32 = mem32[stack + frame.x_start]
            t0:32 += t1:32
            t0 <<= 2
            dst_row += t0

            t0:32 = mem32[stack + frame.buf_w]
            t0:32 *= row_y:32
            t1:32 = mem32[stack + frame.x_start]
            t0:32 += t1:32
            src_row = mem64[stack + frame.buf]
            src_row += t0

            cols:32 = mem32[stack + frame.x_end]
            t1:32 = mem32[stack + frame.x_start]
            cols:32 -= t1:32                // cols_to_draw (> 0)

            while row_y:32 <s cy1:32 do
                col = 0
                while col:32 <s cols:32 do
                    a0:32 = mem8[src_row + col]
                    if a0:32 == 255 then
                        t0:32 = mem32[stack + frame.fg_opaque]
                        mem32[dst_row + col * 4] = t0:32
                    elseif a0:32 ~= 0 then
                        invoke font.font_gamma_apply
                        a2:32 = res:32
                        a0:32 = mem32[dst_row + col * 4]
                        a1:32 = mem32[stack + frame.fg_rgb]
                        invoke _paint_blend_over
                        mem32[dst_row + col * 4] = res:32
                    end
                    col += 1
                end
                t0:32 = mem32[stack + frame.stride]
                dst_row += t0
                t0:32 = mem32[stack + frame.buf_w]
                src_row += t0
                row_y:32 += 1
            end

        .done:
        end
        ret
    end

// ----------------------------------------------------------------------------
// Internal: _paint_draw_disc12(arg0=abi.Surface*, arg1=cx, arg2=cy, arg3=rgb24)
// Draws a 12x12 anti-aliased filled circle centered at (cx, cy) using paint_tl_disc.
// ----------------------------------------------------------------------------
_paint_draw_disc12:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0
        let row_ptr @ abi.s0, disc_ptr @ abi.s1, disc_x0 @ abi.s2, rgb @ abi.s3
        let dy @ abi.s4, dx_i @ abi.s5

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, locals(pixels: u64, y0: i32, surf_w: i32, surf_h: i32, stride: u32), align 16
            if a0 == 0 then
                goto .done
            end
            t0 = mem64[a0 + abi.Surface.pixels]
            if t0 == 0 then
                goto .done
            end

            mem64[stack + frame.pixels] = t0
            disc_x0:32 = a1:32
            disc_x0:32 -= 6
            t0:32 = a2:32
            t0:32 -= 6
            mem32[stack + frame.y0] = t0:32
            t0:32 = mem32[a0 + abi.Surface.width]
            mem32[stack + frame.surf_w] = t0:32
            t0:32 = mem32[a0 + abi.Surface.height]
            mem32[stack + frame.surf_h] = t0:32
            t0:32 = mem32[a0 + abi.Surface.stride_bytes]
            mem32[stack + frame.stride] = t0:32
            rgb:32 = a3:32
            rgb:32 &= 0x00FFFFFF

            addr.near @disc_ptr, paint_tl_disc
            dy:32 = 0
            while dy:32 <u 12 do
                t0:32 = mem32[stack + frame.y0]
                t0:32 += dy:32
                if t0:32 >=s 0 then
                    t1:32 = mem32[stack + frame.surf_h]
                    if t0:32 <s t1:32 then
                        t1:32 = mem32[stack + frame.stride]
                        t0 *= t1
                        row_ptr = mem64[stack + frame.pixels]
                        row_ptr += t0

                        dx_i:32 = 0
                        while dx_i:32 <u 12 do
                            t0:32 = disc_x0:32
                            t0:32 += dx_i:32
                            if t0:32 >=s 0 then
                                t1:32 = mem32[stack + frame.surf_w]
                                if t0:32 <s t1:32 then
                                    a2:32 = mem8[disc_ptr + dx_i]
                                    if a2:32 ~= 0 then
                                        a0:32 = mem32[row_ptr + t0 * 4]
                                        a1:32 = rgb:32
                                        invoke _paint_blend_over
                                        t0:32 = disc_x0:32
                                        t0:32 += dx_i:32
                                        mem32[row_ptr + t0 * 4] = res:32
                                    end
                                end
                            end
                            dx_i:32 += 1
                        end
                    end
                end
                disc_ptr += 12
                dy:32 += 1
            end

        .done:
        end
        ret
    end

// ----------------------------------------------------------------------------
// Internal: _paint_draw_icon(arg0=abi.Surface*, arg1=cx, arg2=cy, arg3=icon_id_u32, arg4=rgb24)
// Draws a native runtime SVG Phosphor icon centered at (cx, cy) at exact physical DPI!
// ----------------------------------------------------------------------------
_paint_draw_icon:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let a4 @ abi.arg4, a5 @ abi.arg5, t0 @ abi.t0
        let res @ abi.ret0
        let surf @ abi.s0, center_x @ abi.s1, cy @ abi.s2, rgb @ abi.s3, svg_id @ abi.s4, lsz @ abi.s5

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, locals(bsurf: blit.BlitSurface), align 16
            if a0 == 0 then
                goto .done
            end
            surf = a0
            center_x:32 = a1:32
            cy:32 = a2:32
            rgb:32 = a4:32

            // Map legacy icons.ICON_* enum -> native svg.SVG_ICON_* + logical dp size
            if a3:32 == icons.ICON_TAB_CLOSE then
                svg_id:32 = svg.SVG_ICON_CLOSE
                lsz:32 = 10
            elseif a3:32 == icons.ICON_TAB_NEW then
                svg_id:32 = svg.SVG_ICON_PLUS
                lsz:32 = 13
            elseif a3:32 == icons.ICON_WIN_CLOSE then
                svg_id:32 = svg.SVG_ICON_TL_CLOSE
                lsz:32 = 7
            elseif a3:32 == icons.ICON_WIN_MIN then
                svg_id:32 = svg.SVG_ICON_TL_MIN
                lsz:32 = 7
            elseif a3:32 == icons.ICON_WIN_MAX then
                svg_id:32 = svg.SVG_ICON_TL_MAX
                lsz:32 = 7
            elseif a3:32 == icons.ICON_SPLIT_V then
                svg_id:32 = svg.SVG_ICON_SPLIT_V
                lsz:32 = 12
            elseif a3:32 == icons.ICON_SPLIT_H then
                svg_id:32 = svg.SVG_ICON_SPLIT_H
                lsz:32 = 12
            elseif a3:32 == icons.ICON_ZOOM then
                svg_id:32 = svg.SVG_ICON_ZOOM
                lsz:32 = 12
            elseif a3:32 == icons.ICON_TERMINAL then
                svg_id:32 = svg.SVG_ICON_TERMINAL
                lsz:32 = 13
            else
                goto .done
            end

            // Init BlitSurface from abi.Surface
            addr_stack @a0, frame.bsurf
            a1 = mem64[surf + abi.Surface.pixels]
            if a1 == 0 then
                goto .done
            end
            a2:32 = mem32[surf + abi.Surface.width]
            a3:32 = mem32[surf + abi.Surface.height]
            a4:32 = mem32[surf + abi.Surface.stride_bytes]
            a4:32 >>= 2
            invoke blit.blit_surface_init

            // Scale logical dp -> physical px from Surface.reserved UI flags
            a0:32 = mem32[surf + abi.Surface.reserved]
            invoke ui.ui_dpi_from_flags
            a1:32 = res:32
            a0:32 = lsz:32
            invoke ui.ui_dp

            a3:32 = res:32
            addr_stack @a0, frame.bsurf
            a1:32 = center_x:32
            a2:32 = cy:32
            a4:32 = svg_id:32
            a5:32 = rgb:32
            invoke svg.svg_blit_icon
        .done:
        end
        ret
    end

// ----------------------------------------------------------------------------
// Internal: _paint_apply_corner_px(arg0=pixel, arg1=mask_cov, arg2=rim_cov, arg3=dark_cov) -> ret0=new_pixel
// Applies optional outer dark glass contrast stroke, optional inner frosted-glass
// specular rim highlight, then scales all 4 premultiplied channels (A, R, G, B)
// by mask_cov / 255. Preserves R,G,B <= A <= 255.
// ----------------------------------------------------------------------------
_paint_apply_corner_px:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let a4 @ abi.arg4, t0 @ abi.t0, res @ abi.ret0
        let mask_cov @ abi.s0, rim_cov @ abi.s1, px @ abi.s2

        frame save abi.lr, abi.s0, abi.s1, abi.s2, align 16
            mask_cov:32 = a1:32
            mask_cov:32 &= 0xFF
            if mask_cov:32 == 0 then
                res:32 = 0
                goto .done
            end
            px:32 = a0:32
            rim_cov:32 = a2:32
            rim_cov:32 &= 0xFF

            a3:32 &= 0xFF
            if a3:32 ~= 0 then
                a0:32 = px:32
                movi @a1, COLOR_FRAME_DARK_STROKE
                a2:32 = a3:32
                invoke _paint_blend_over
                px:32 = res:32
            end

            if rim_cov:32 ~= 0 then
                a0:32 = px:32
                movi @a1, 0x00FFFFFF
                a2:32 = rim_cov:32
                invoke _paint_blend_over
                px:32 = res:32
            end

            if mask_cov:32 == 255 then
                res:32 = px:32
                goto .done
            end

            // Scale A
            res:32 = px:32
            res:32 >>= 24
            res:32 *= mask_cov:32
            res:32 += 128
            t0:32 = res:32
            t0:32 >>= 8
            res:32 += t0:32
            res:32 >>= 8
            res:32 <<= 24
            a4:32 = res:32

            // Scale R
            res:32 = px:32
            res:32 >>= 16
            res:32 &= 0xFF
            res:32 *= mask_cov:32
            res:32 += 128
            t0:32 = res:32
            t0:32 >>= 8
            res:32 += t0:32
            res:32 >>= 8
            res:32 <<= 16
            a4:32 |= res:32

            // Scale G
            res:32 = px:32
            res:32 >>= 8
            res:32 &= 0xFF
            res:32 *= mask_cov:32
            res:32 += 128
            t0:32 = res:32
            t0:32 >>= 8
            res:32 += t0:32
            res:32 >>= 8
            res:32 <<= 8
            a4:32 |= res:32

            // Scale B
            res:32 = px:32
            res:32 &= 0xFF
            res:32 *= mask_cov:32
            res:32 += 128
            t0:32 = res:32
            t0:32 >>= 8
            res:32 += t0:32
            res:32 >>= 8
            res:32 |= a4:32

        .done:
        end
        ret
    end

// ============================================================================
// 1. paint_resolve_color(arg0=tagged_color_u32, arg1=is_fg_u32, arg2=is_bold_u32) -> ret0=rgb24_u32
// ============================================================================
paint_resolve_color:
    do
        let tagged @ abi.arg0, is_fg @ abi.arg1, is_bold @ abi.arg2
        let div_r @ abi.arg3, r_idx @ abi.arg4, tbl @ abi.arg5
        let idx @ abi.t0, tmp @ abi.t1, res @ abi.ret0

        idx:32 = tagged:32
        tmp:32 = idx:32
        tmp:32 &= abi.COLOR_TAG_MASK
        if tmp:32 == 0 then
            res:32 = idx:32
            res:32 &= 0x00FFFFFF
            ret
        end

        movi @div_r, abi.COLOR_TAG_INDEXED
        if tmp:32 ~= div_r:32 then
            // Default (COLOR_TAG_DEFAULT or unknown tag)
            if is_fg:32 ~= 0 then
                movi @res, COLOR_FG_DEFAULT
            else
                movi @res, COLOR_BG_DEFAULT
            end
            ret
        end

        // Indexed color 0..255
        idx:32 &= 0xFF
        // Bold brightens ANSI 0..7 -> 8..15 for foreground
        if is_fg:32 ~= 0 then
            if is_bold:32 ~= 0 then
                if idx:32 <u 8 then
                    idx:32 += 8
                end
            end
        end

        if idx:32 <u 16 then
            addr.near @tbl, paint_ansi16
            res:32 = mem32[tbl + idx * 4]
            ret
        end

        if idx:32 <u 232 then
            // 6x6x6 RGB cube (16..231)
            idx:32 -= 16
            res:32 = idx:32
            div_r:32 = 36
            if_arch aarch64
                udiv @res:32, @res:32, @div_r:32
            elseif_arch x86
                xor edx, edx
                div @div_r:32
            end
            r_idx:32 = res:32               // r_idx = (idx - 16) / 36
            tmp:32 = res:32
            tmp:32 *= div_r:32
            idx:32 -= tmp:32                // idx = rem (0..35)

            res:32 = idx:32
            div_r:32 = 6
            if_arch aarch64
                udiv @res:32, @res:32, @div_r:32
            elseif_arch x86
                xor edx, edx
                div @div_r:32
            end
            tmp:32 = res:32                 // g_idx
            tmp:32 *= div_r:32
            idx:32 -= tmp:32                // b_idx

            addr.near @tbl, paint_cube6
            r_idx:32 = mem8[tbl + r_idx]
            r_idx:32 <<= 16
            res:32 = mem8[tbl + res]
            res:32 <<= 8
            r_idx:32 |= res:32
            idx:32 = mem8[tbl + idx]
            res:32 = r_idx:32
            res:32 |= idx:32
            ret
        end

        // 24-step grayscale (232..255): v = 8 + (idx - 232) * 10
        idx:32 -= 232
        tmp:32 = 10
        idx:32 *= tmp:32
        idx:32 += 8
        res:32 = idx:32
        res:32 <<= 8
        res:32 |= idx:32
        res:32 <<= 8
        res:32 |= idx:32
        ret
    end

// ============================================================================
// 2. paint_premul_rgb(arg0=rgb24_u32, arg1=alpha_u32) -> ret0=premul_argb32
// ============================================================================
paint_premul_rgb:
    do
        let rgb_in @ abi.arg0, alpha @ abi.arg1
        let tmp @ abi.arg3, acc @ abi.arg4, rgb @ abi.t0, res @ abi.ret0

        rgb:32 = rgb_in:32
        if alpha:32 <s 0 then
            alpha:32 = 0
        end
        if alpha:32 >s 255 then
            alpha:32 = 255
        end
        if alpha:32 == 0 then
            res:32 = 0
            ret
        end
        if alpha:32 == 255 then
            res:32 = rgb:32
            res:32 &= 0x00FFFFFF
            res:32 |= 0xFF000000
            ret
        end

        // r = mul255((rgb >> 16) & 0xFF, alpha)
        res:32 = rgb:32
        res:32 >>= 16
        res:32 &= 0xFF
        res:32 *= alpha:32
        res:32 += 128
        tmp:32 = res:32
        tmp:32 >>= 8
        res:32 += tmp:32
        res:32 >>= 8
        res:32 <<= 16
        acc:32 = res:32

        // g = mul255((rgb >> 8) & 0xFF, alpha)
        res:32 = rgb:32
        res:32 >>= 8
        res:32 &= 0xFF
        res:32 *= alpha:32
        res:32 += 128
        tmp:32 = res:32
        tmp:32 >>= 8
        res:32 += tmp:32
        res:32 >>= 8
        res:32 <<= 8
        acc:32 |= res:32

        // b = mul255(rgb & 0xFF, alpha)
        res:32 = rgb:32
        res:32 &= 0xFF
        res:32 *= alpha:32
        res:32 += 128
        tmp:32 = res:32
        tmp:32 >>= 8
        res:32 += tmp:32
        res:32 >>= 8
        acc:32 |= res:32

        alpha:32 <<= 24
        res:32 = acc:32
        res:32 |= alpha:32
        ret
    end

// ============================================================================
// 3. paint_fill_rect(arg0=abi.Surface*, arg1=x, arg2=y, arg3=w, arg4=h, arg5=premul_argb32)
// ============================================================================
paint_fill_rect:
    do
        let surf @ abi.arg0, x @ abi.arg1, y @ abi.arg2
        let w @ abi.arg3, h @ abi.arg4, color @ abi.arg5
        let row_ptr @ abi.t0, cw @ abi.t1, tmp @ abi.ret0

        if surf == 0 then
            ret
        end
        row_ptr = mem64[surf + abi.Surface.pixels]
        if row_ptr == 0 then
            ret
        end
        if w:32 <=s 0 then
            ret
        end
        if h:32 <=s 0 then
            ret
        end

        // Clip X: [x, cw)
        cw:32 = x:32
        cw:32 += w:32
        if x:32 <s 0 then
            x:32 = 0
        end
        w:32 = mem32[surf + abi.Surface.width]
        if cw:32 >s w:32 then
            cw:32 = w:32
        end
        if x:32 >=s cw:32 then
            ret
        end
        cw:32 -= x:32                       // cw (> 0)

        // Clip Y: [y, h)
        h:32 += y:32
        if y:32 <s 0 then
            y:32 = 0
        end
        w:32 = mem32[surf + abi.Surface.height]
        if h:32 >s w:32 then
            h:32 = w:32
        end
        if y:32 >=s h:32 then
            ret
        end
        h:32 -= y:32                        // ch (> 0)

        // Row stride & starting pixel ptr (surf is dead after loading stride_bytes)
        w:32 = mem32[surf + abi.Surface.stride_bytes]   // w = stride_bytes
        tmp:32 = y:32
        tmp *= w
        row_ptr += tmp
        tmp:32 = x:32
        tmp <<= 2
        row_ptr += tmp

        // Fill ch rows of cw pixels
        repeat
            tmp = 0
            repeat
                mem32[row_ptr + tmp * 4] = color:32
                tmp += 1
            until tmp == cw
            row_ptr += w
            h:32 -= 1
        until h:32 == 0
        ret
    end

// ============================================================================
// 4. paint_draw_text_line(arg0=abi.Surface*, arg1=x, arg2=y, arg3=cstr, arg4=max_chars, arg5=fg_rgb24)
// ============================================================================
paint_draw_text_line:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let a4 @ abi.arg4, a5 @ abi.arg5, t0 @ abi.t0, res @ abi.ret0
        let surf @ abi.s0, str_ptr @ abi.s1, cur_x @ abi.s2, y @ abi.s3
        let rem @ abi.s4, fg @ abi.s5

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, align 16
            if a0 == 0 then
                goto .done
            end
            if a3 == 0 then
                goto .done
            end
            if a4:32 <=s 0 then
                goto .done
            end
            t0 = mem64[a0 + abi.Surface.pixels]
            if t0 == 0 then
                goto .done
            end

            surf = a0
            cur_x:32 = a1:32
            y:32 = a2:32
            str_ptr = a3
            rem:32 = a4:32
            fg:32 = a5:32
            fg:32 &= 0x00FFFFFF

            while rem:32 ~= 0 do
                a0:32 = mem8[str_ptr]
                if a0:32 == 0 then
                    goto .done
                end

                // Stop once cur_x >= surf.width
                t0:32 = mem32[surf + abi.Surface.width]
                if cur_x:32 >=s t0:32 then
                    goto .done
                end

                // Skip glyphs completely to the left of surface or spaces
                t0:32 = cur_x:32
                t0:32 += abi.GLYPH_W
                if t0:32 >s 0 then
                    if a0:32 ~= ' ' then
                        a1:32 = 0           // Regular weight
                        a2 = mem64[surf + abi.Surface.font_atlas]
                        invoke font.font_ascii_glyph_atlas

                        a1 = res
                        a0 = surf
                        a2:32 = y:32
                        a2 <<= 32
                        t0:32 = cur_x:32
                        a2 |= t0
                        movi @a3, (abi.GLYPH_H << 32) | abi.GLYPH_W
                        a4:32 = fg:32
                        a5 = 0              // full surface clip
                        invoke _paint_blit_alpha
                    end
                end

                str_ptr += 1
                cur_x:32 += abi.GLYPH_W
                rem:32 -= 1
            end

        .done:
        end
        ret
    end

// ============================================================================
// 4f. _paint_resolve_accent_rgb(arg0=style_u32, arg1=ui_flags_u32) -> ret0=0x00RRGGBB
// ============================================================================
_paint_resolve_accent_rgb:
    do
        let style @ abi.arg0, uif @ abi.arg1, t0 @ abi.t0, res @ abi.ret0
        if uif:32 == 0 then
            if style:32 == abi.STYLE_CLASSIC then
                movi @res, COLOR_ACCENT_CLASSIC
                ret
            end
            if style:32 == abi.STYLE_MAVERICKS then
                movi @res, COLOR_ACCENT_AQUA
                ret
            end
            movi @res, COLOR_ACCENT
            ret
        end
        t0:32 = uif:32
        t0:32 &= abi.UI_ACCENT_MASK
        t0:32 >>= abi.UI_ACCENT_SHIFT
        if t0:32 == abi.ACCENT_PERIWINKLE then
            movi @res, 0x008B5CF6
            ret
        end
        if t0:32 == abi.ACCENT_EMERALD then
            movi @res, COLOR_ACCENT_EMERALD
            ret
        end
        if t0:32 == abi.ACCENT_AMBER then
            movi @res, COLOR_ACCENT_AMBER
            ret
        end
        if t0:32 == abi.ACCENT_ROSE then
            movi @res, COLOR_ACCENT_ROSE
            ret
        end
        movi @res, COLOR_ACCENT_AQUA
        ret
    end

// ============================================================================
// 4g. _paint_resolve_bg_rgb(arg0=style_u32, arg1=ui_flags_u32) -> ret0=0x00RRGGBB
// ============================================================================
_paint_resolve_bg_rgb:
    do
        let style @ abi.arg0, uif @ abi.arg1, t0 @ abi.t0, res @ abi.ret0
        t0:32 = uif:32
        t0:32 &= abi.UI_THEME_MASK
        t0:32 >>= abi.UI_THEME_SHIFT
        if t0:32 == abi.THEME_GRAPHITE then
            movi @res, COLOR_BG_MIDNIGHT
            ret
        end
        if t0:32 == abi.THEME_LIGHT then
            movi @res, COLOR_BG_LIGHT
            ret
        end
        if t0:32 == abi.THEME_OBSIDIAN then
            movi @res, COLOR_BG_MINIMAL
            ret
        end
        movi @res, COLOR_BG_TAHOE
        ret
    end

// ============================================================================
// 4h. _paint_chrome_tab(arg0=Surface*, arg1=tx_y_packed, arg2=tw_h_packed,
//                       arg3=alpha_and_flags, arg4=base_bg_rgb, arg5=accent_rgb)
// Tightened Mavericks / Rex classic Chrome sloped trapezoidal tab:
// DPI-proportional AA diagonal shoulders, whisper-quiet beveled edges, smooth
// vertical Mavericks gradient, and light/dark theme adaptation.
// arg3: bits 0..7 = bg_alpha, bit 8 = is_active, bit 9 = is_hover, bit 10 = is_light.
// ============================================================================
_paint_chrome_tab:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let a4 @ abi.arg4, a5 @ abi.arg5, t0 @ abi.t0, t1 @ abi.t1
        let res @ abi.ret0
        let surf @ abi.s0, row_ptr @ abi.s1, row_i @ abi.s2
        let ins @ abi.s3, frac @ abi.s4, fill_argb @ abi.s5

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, locals(tx: i32, ty: i32, tw: i32, th: i32, bg_a: u32, is_act: u32, is_hov: u32, is_lite: u32, top_rgb: u32, bot_rgb: u32, accent_rgb: u32, surf_w: i32, surf_h: i32, stride: u32, rim_a: u32, bdr_a: u32, slope_w: u32, slope_step: u32), align 16
            surf = a0
            mem32[stack + frame.tx] = a1:32
            a1 >>= 32
            mem32[stack + frame.ty] = a1:32
            mem32[stack + frame.tw] = a2:32
            a2 >>= 32
            mem32[stack + frame.th] = a2:32

            t0:32 = a3:32
            t0:32 &= 0xFF
            mem32[stack + frame.bg_a] = t0:32
            t0:32 = a3:32
            t0:32 >>= 8
            t0:32 &= 1
            mem32[stack + frame.is_act] = t0:32
            t0:32 = a3:32
            t0:32 >>= 9
            t0:32 &= 1
            mem32[stack + frame.is_hov] = t0:32
            t0:32 = a3:32
            t0:32 >>= 10
            t0:32 &= 1
            mem32[stack + frame.is_lite] = t0:32
            mem32[stack + frame.accent_rgb] = a5:32

            t0:32 = mem32[surf + abi.Surface.width]
            mem32[stack + frame.surf_w] = t0:32
            t0:32 = mem32[surf + abi.Surface.height]
            mem32[stack + frame.surf_h] = t0:32
            t0:32 = mem32[surf + abi.Surface.stride_bytes]
            mem32[stack + frame.stride] = t0:32

            // Inactive unhovered Chrome tabs: transparent (no muddy overlapping trapezoids!)
            t0:32 = mem32[stack + frame.is_act]
            t1:32 = mem32[stack + frame.is_hov]
            t0:32 |= t1:32
            if t0:32 == 0 then
                goto .rows_done
            end

            // Crisp analytic AA Chrome slope: 72/256 (~0.28 px/row -> clean ~74-deg slope)
            t0:32 = 72
            mem32[stack + frame.slope_step] = t0:32
            t0:32 = mem32[stack + frame.th]
            t1:32 = 72
            t0:32 *= t1:32
            t0:32 >>= 8
            mem32[stack + frame.slope_w] = t0:32

            // Active tab merges cleanly into window gutter (#1A1B21 dark / #ECEBF1 light)!
            t0:32 = mem32[stack + frame.is_lite]
            if t0:32 ~= 0 then
                t1:32 = 22
                mem32[stack + frame.bdr_a] = t1:32
                t1:32 = mem32[stack + frame.is_act]
                if t1:32 ~= 0 then
                    movi @t0, 0x00F6F5FA
                    mem32[stack + frame.top_rgb] = t0:32
                    movi @t0, ui.UI_LITE_GUTTER
                    mem32[stack + frame.bot_rgb] = t0:32
                    t1:32 = 150
                    mem32[stack + frame.rim_a] = t1:32
                else
                    movi @t0, 0x00E4E3EC
                    mem32[stack + frame.top_rgb] = t0:32
                    movi @t0, 0x00DDDCE6
                    mem32[stack + frame.bot_rgb] = t0:32
                    t1:32 = 40
                    mem32[stack + frame.rim_a] = t1:32
                end
            else
                t1:32 = 36
                mem32[stack + frame.bdr_a] = t1:32
                t1:32 = mem32[stack + frame.is_act]
                if t1:32 ~= 0 then
                    movi @t0, 0x0023252E
                    mem32[stack + frame.top_rgb] = t0:32
                    movi @t0, ui.UI_DARK_GUTTER
                    mem32[stack + frame.bot_rgb] = t0:32
                    t1:32 = 22
                    mem32[stack + frame.rim_a] = t1:32
                else
                    movi @t0, 0x001E2028
                    mem32[stack + frame.top_rgb] = t0:32
                    movi @t0, 0x001A1C23
                    mem32[stack + frame.bot_rgb] = t0:32
                    t1:32 = 10
                    mem32[stack + frame.rim_a] = t1:32
                end
            end

            row_i:32 = 0
            while row_i:32 <u 96 do
                t0:32 = mem32[stack + frame.th]
                if row_i:32 >=u t0:32 then
                    goto .rows_done
                end

                // py = ty + row_i
                t0:32 = mem32[stack + frame.ty]
                t0:32 += row_i:32
                if t0:32 <s 0 then
                    goto .next_row
                end
                t1:32 = mem32[stack + frame.surf_h]
                if t0:32 >=s t1:32 then
                    goto .rows_done
                end

                // row_ptr = surf.pixels + py * stride
                t1:32 = mem32[stack + frame.stride]
                t0 *= t1
                row_ptr = mem64[surf + abi.Surface.pixels]
                row_ptr += t0

                // Sloped diagonal inset: ins_fp = (th - 1 - row_i) * slope_step
                t0:32 = mem32[stack + frame.th]
                t0:32 -= 1
                t0:32 -= row_i:32
                if t0:32 <s 0 then
                    t0:32 = 0
                end
                t1:32 = mem32[stack + frame.slope_step]
                t0:32 *= t1:32
                ins:32 = t0:32
                ins:32 >>= 8
                frac:32 = t0:32
                frac:32 &= 255
                t0:32 = 255
                t0:32 -= frac:32
                frac:32 = t0:32

                // Smooth vertical Mavericks gradient via ui_lerp_rgb(top_rgb, bot_rgb, row_t)
                // row_t = min(255, (row_i * 255) / max(1, th - 1)) -> approx (row_i * 256) / th
                t0:32 = row_i:32
                t0:32 <<= 8
                t1:32 = mem32[stack + frame.th]
                if t1:32 == 0 then
                    t1:32 = 1
                end
                a0:32 = t0:32
                a1:32 = t1:32
                invoke ui._ui_udiv32
                if res:32 >u 255 then
                    res:32 = 255
                end
                a2:32 = res:32
                a0:32 = mem32[stack + frame.top_rgb]
                a1:32 = mem32[stack + frame.bot_rgb]
                invoke ui.ui_lerp_rgb
                a0:32 = res:32
                a1:32 = mem32[stack + frame.bg_a]
                t0:32 = mem32[stack + frame.is_act]
                if t0:32 == 0 then
                    a1:32 += 12
                    if a1:32 >s 248 then
                        a1:32 = 248
                    end
                end
                invoke paint_premul_rgb
                fill_argb:32 = res:32

                // Span [xL .. xR]
                a2:32 = mem32[stack + frame.tx]
                a2:32 += ins:32
                a3:32 = mem32[stack + frame.tx]
                t0:32 = mem32[stack + frame.tw]
                a3:32 += t0:32
                a3:32 -= 1
                a3:32 -= ins:32
                if a2:32 >=s a3:32 then
                    goto .next_row
                end

                // Left smooth AA diagonal pixel (xL - 1): blend fill_argb by frac
                t0:32 = a2:32
                t0:32 -= 1
                if t0:32 >=s 0 then
                    t1:32 = mem32[stack + frame.surf_w]
                    if t0:32 <s t1:32 then
                        a0:32 = mem32[row_ptr + t0 * 4]
                        a1:32 = fill_argb:32
                        a2:32 = frac:32
                        invoke _paint_lerp_premul
                        // Whisper-quiet anti-aliased edge tint
                        a0:32 = res:32
                        a1:32 = 0
                        a2:32 = mem32[stack + frame.bdr_a]
                        a2:32 *= frac:32
                        a2:32 >>= 8
                        invoke _paint_blend_over
                        t0:32 = mem32[stack + frame.tx]
                        t0:32 += ins:32
                        t0:32 -= 1
                        mem32[row_ptr + t0 * 4] = res:32
                    end
                end

                // Right smooth AA diagonal pixel (xR + 1)
                t0:32 = mem32[stack + frame.tx]
                t1:32 = mem32[stack + frame.tw]
                t0:32 += t1:32
                t0:32 -= ins:32
                if t0:32 >=s 0 then
                    t1:32 = mem32[stack + frame.surf_w]
                    if t0:32 <s t1:32 then
                        a0:32 = mem32[row_ptr + t0 * 4]
                        a1:32 = fill_argb:32
                        a2:32 = frac:32
                        invoke _paint_lerp_premul
                        a0:32 = res:32
                        a1:32 = 0
                        a2:32 = mem32[stack + frame.bdr_a]
                        a2:32 *= frac:32
                        a2:32 >>= 8
                        invoke _paint_blend_over
                        t0:32 = mem32[stack + frame.tx]
                        t1:32 = mem32[stack + frame.tw]
                        t0:32 += t1:32
                        t0:32 -= ins:32
                        mem32[row_ptr + t0 * 4] = res:32
                    end
                end

                // Fill interior [xL .. xR]
                a2:32 = mem32[stack + frame.tx]
                a2:32 += ins:32
                a3:32 = mem32[stack + frame.tx]
                t0:32 = mem32[stack + frame.tw]
                a3:32 += t0:32
                a3:32 -= 1
                a3:32 -= ins:32
                t0:32 = a2:32
                t1:32 = mem32[stack + frame.surf_w]
                if t0:32 <s 0 then
                    t0:32 = 0
                end
                a5:32 = a3:32
                if a5:32 >=s t1:32 then
                    a5:32 = t1:32
                    a5:32 -= 1
                end
                while t0:32 <=s a5:32 do
                    mem32[row_ptr + t0 * 4] = fill_argb:32
                    t0:32 += 1
                end

                // Whisper-quiet 1px soft outer border at xL & xR (blended over fill_argb, never harsh black!)
                t1:32 = mem32[stack + frame.surf_w]
                if a2:32 >=s 0 then
                    if a2:32 <s t1:32 then
                        a0:32 = mem32[row_ptr + a2 * 4]
                        a1:32 = 0
                        a2:32 = mem32[stack + frame.bdr_a]
                        invoke _paint_blend_over
                        t0:32 = mem32[stack + frame.tx]
                        t0:32 += ins:32
                        mem32[row_ptr + t0 * 4] = res:32
                    end
                end
                t0:32 = mem32[stack + frame.tx]
                t1:32 = mem32[stack + frame.tw]
                t0:32 += t1:32
                t0:32 -= 1
                t0:32 -= ins:32
                if t0:32 >=s 0 then
                    t1:32 = mem32[stack + frame.surf_w]
                    if t0:32 <s t1:32 then
                        a0:32 = mem32[row_ptr + t0 * 4]
                        a1:32 = 0
                        a2:32 = mem32[stack + frame.bdr_a]
                        invoke _paint_blend_over
                        t0:32 = mem32[stack + frame.tx]
                        t1:32 = mem32[stack + frame.tw]
                        t0:32 += t1:32
                        t0:32 -= 1
                        t0:32 -= ins:32
                        mem32[row_ptr + t0 * 4] = res:32
                    end
                end

                // Subtle 1px inner specular highlight on shoulders (row >= 1)
                if row_i:32 >=u 1 then
                    t0:32 = mem32[stack + frame.tx]
                    t0:32 += ins:32
                    t0:32 += 1
                    if t0:32 >=s 0 then
                        t1:32 = mem32[stack + frame.surf_w]
                        if t0:32 <s t1:32 then
                            a0:32 = mem32[row_ptr + t0 * 4]
                            movi @a1, 0x00FFFFFF
                            a2:32 = mem32[stack + frame.rim_a]
                            invoke _paint_blend_over
                            t0:32 = mem32[stack + frame.tx]
                            t0:32 += ins:32
                            t0:32 += 1
                            mem32[row_ptr + t0 * 4] = res:32
                        end
                    end

                    t0:32 = mem32[stack + frame.tx]
                    t1:32 = mem32[stack + frame.tw]
                    t0:32 += t1:32
                    t0:32 -= 2
                    t0:32 -= ins:32
                    if t0:32 >=s 0 then
                        t1:32 = mem32[stack + frame.surf_w]
                        if t0:32 <s t1:32 then
                            a0:32 = mem32[row_ptr + t0 * 4]
                            movi @a1, 0x00FFFFFF
                            a2:32 = mem32[stack + frame.rim_a]
                            invoke _paint_blend_over
                            t0:32 = mem32[stack + frame.tx]
                            t1:32 = mem32[stack + frame.tw]
                            t0:32 += t1:32
                            t0:32 -= 2
                            t0:32 -= ins:32
                            mem32[row_ptr + t0 * 4] = res:32
                        end
                    end
                end

                // Top horizontal edge (row 0 = subtle dark top border, row 1 = subtle bright specular)
                if row_i:32 == 0 then
                    a1:32 = mem32[stack + frame.tx]
                    a1:32 += ins:32
                    a3:32 = mem32[stack + frame.tw]
                    a3:32 -= ins:32
                    a3:32 -= ins:32
                    if a3:32 >s 0 then
                        a0 = surf
                        a2:32 = mem32[stack + frame.ty]
                        a4:32 = 1
                        a5:32 = mem32[stack + frame.bdr_a]
                        a5:32 <<= 24
                        invoke _paint_blend_color_rect
                    end
                elseif row_i:32 == 1 then
                    a1:32 = mem32[stack + frame.tx]
                    a1:32 += ins:32
                    a1:32 += 1
                    a3:32 = mem32[stack + frame.tw]
                    a3:32 -= ins:32
                    a3:32 -= ins:32
                    a3:32 -= 2
                    if a3:32 >s 0 then
                        a0 = surf
                        a2:32 = mem32[stack + frame.ty]
                        a2:32 += 1
                        a4:32 = 1
                        a5:32 = mem32[stack + frame.rim_a]
                        invoke _paint_blend_white_rect
                    end
                end

            .next_row:
                row_i:32 += 1
            end

        .rows_done:
        end
        ret
    end

// ============================================================================
// 4i. _paint_metro_controls(arg0=Surface*, arg1=chrome_flags, arg2=bg_alpha)
// Native-DPI Windows Metro caption buttons flush top-right on Mavericks chrome:
//   Minimize, Maximize/Restore, Close (#E81123 hover) rendered via native runtime Phosphor SVGs!
// ============================================================================
_paint_metro_controls:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let a4 @ abi.arg4, a5 @ abi.arg5, t0 @ abi.t0, t1 @ abi.t1
        let res @ abi.ret0
        let surf @ abi.s0, cflags @ abi.s1, win_w @ abi.s2, fg_rgb @ abi.s3, btn_x @ abi.s4
        let bw @ abi.s5

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, locals(uictx: ui.UiContext, dpi: u32, hdr_h: u32, g_sz: u32, mid_y: u32, is_lite: u32, style: u32, rad: u32), align 16
            surf = a0
            cflags:32 = a1:32
            win_w:32 = mem32[surf + abi.Surface.width]

            t0:32 = cflags:32
            t0:32 >>= PAINT_CHROME_STYLE_SHIFT
            t0:32 &= 3
            mem32[stack + frame.style] = t0:32

            // Init UiContext for crisp pixel-snapped icon rendering
            addr_stack @a0, frame.uictx
            a1 = surf
            a2:32 = mem32[surf + abi.Surface.reserved]
            movi @a3, COLOR_ACCENT_AQUA
            a4:32 = 255
            invoke ui.ui_ctx_init

            t0:32 = mem32[stack + frame.uictx + ui.UiContext.dpi]
            mem32[stack + frame.dpi] = t0:32
            t1:32 = mem32[stack + frame.uictx + ui.UiContext.is_light]
            mem32[stack + frame.is_lite] = t1:32

            // Header height matching layout_header_h
            a0:32 = abi.TABBAR_H
            t0:32 = mem32[stack + frame.style]
            if t0:32 == abi.STYLE_GNOME then
                a0:32 = 40
            end
            t0:32 = mem32[surf + abi.Surface.reserved]
            t0:32 &= abi.UI_TAB_VIS_MASK
            t0:32 >>= abi.UI_TAB_VIS_SHIFT
            if t0:32 == abi.TAB_VIS_COMPACT then
                a0:32 = 32
            end
            a1:32 = mem32[stack + frame.dpi]
            invoke ui.ui_dp
            mem32[stack + frame.hdr_h] = res:32
            res:32 >>= 1
            mem32[stack + frame.mid_y] = res:32

            // Pixel-snapped 10dp caption glyph size (10px @ 96 DPI, 15px @ 144 DPI, 20px @ 192 DPI)
            a0:32 = 10
            a1:32 = mem32[stack + frame.dpi]
            invoke ui.ui_dp
            mem32[stack + frame.g_sz] = res:32

            // Base icon foreground color (dimmed on window blur)
            t1:32 = mem32[stack + frame.is_lite]
            t0:32 = cflags:32
            t0:32 &= PAINT_CHROME_FOCUSED
            if t1:32 ~= 0 then
                if t0:32 ~= 0 then
                    movi @fg_rgb, 0x001E222B
                else
                    movi @fg_rgb, 0x008A92A0
                end
            else
                if t0:32 ~= 0 then
                    movi @fg_rgb, 0x00D8DEE9
                else
                    movi @fg_rgb, 0x00646D7E
                end
            end

            t0:32 = mem32[stack + frame.style]
            if t0:32 == abi.STYLE_GNOME then
                goto .draw_gnome
            elseif t0:32 == abi.STYLE_KDE then
                goto .draw_kde
            end

            // ================================================================
            // STYLE_WINDOWS (0): 3 flush-right 46dp square Win11 caption tiles
            // ================================================================
            a0:32 = abi.METRO_BTN_W
            a1:32 = mem32[stack + frame.dpi]
            invoke ui.ui_dp
            bw:32 = res:32

            // 1. Minimize tile
            btn_x:32 = win_w:32
            btn_x:32 -= bw:32
            btn_x:32 -= bw:32
            btn_x:32 -= bw:32
            t0:32 = cflags:32
            t0:32 &= PAINT_CHROME_HOVER_MIN
            if t0:32 ~= 0 then
                a0 = surf
                a1:32 = btn_x:32
                a2:32 = 0
                a3:32 = bw:32
                a4:32 = mem32[stack + frame.hdr_h]
                a4:32 -= 1
                t1:32 = mem32[stack + frame.is_lite]
                if t1:32 ~= 0 then
                    movi @a5, (18 << 24) | 0x00000000
                else
                    movi @a5, (20 << 24) | 0x00FFFFFF
                end
                invoke _paint_blend_color_rect
            end
            addr_stack @a0, frame.uictx
            a1:32 = bw:32
            a1:32 >>= 1
            a1:32 += btn_x:32
            a2:32 = mem32[stack + frame.mid_y]
            a3:32 = mem32[stack + frame.g_sz]
            a4:32 = ui.UI_ICO_MIN
            a5:32 = fg_rgb:32
            invoke ui.ui_px_icon

            // 2. Maximize / Restore tile
            btn_x:32 += bw:32
            t0:32 = cflags:32
            t0:32 &= PAINT_CHROME_HOVER_MAX
            if t0:32 ~= 0 then
                a0 = surf
                a1:32 = btn_x:32
                a2:32 = 0
                a3:32 = bw:32
                a4:32 = mem32[stack + frame.hdr_h]
                a4:32 -= 1
                t1:32 = mem32[stack + frame.is_lite]
                if t1:32 ~= 0 then
                    movi @a5, (18 << 24) | 0x00000000
                else
                    movi @a5, (20 << 24) | 0x00FFFFFF
                end
                invoke _paint_blend_color_rect
            end
            addr_stack @a0, frame.uictx
            a1:32 = bw:32
            a1:32 >>= 1
            a1:32 += btn_x:32
            a2:32 = mem32[stack + frame.mid_y]
            a3:32 = mem32[stack + frame.g_sz]
            a4:32 = ui.UI_ICO_MAX
            t0:32 = cflags:32
            t0:32 &= PAINT_CHROME_MAXIMIZED
            if t0:32 ~= 0 then
                a4:32 = ui.UI_ICO_RESTORE
            end
            a5:32 = fg_rgb:32
            invoke ui.ui_px_icon

            // 3. Close tile (authentic Win11 #C42B1C red fill + pure white 'x' on hover)
            btn_x:32 += bw:32
            t0:32 = cflags:32
            t0:32 &= PAINT_CHROME_HOVER_CLOSE
            if t0:32 ~= 0 then
                a0 = surf
                a1:32 = btn_x:32
                a2:32 = 0
                a3:32 = bw:32
                a4:32 = mem32[stack + frame.hdr_h]
                a4:32 -= 1
                movi @a5, 0xFF000000 | COLOR_METRO_CLOSE_HOV
                invoke paint_fill_rect
                movi @fg_rgb, 0x00FFFFFF
            end
            addr_stack @a0, frame.uictx
            a1:32 = bw:32
            a1:32 >>= 1
            a1:32 += btn_x:32
            a2:32 = mem32[stack + frame.mid_y]
            a3:32 = mem32[stack + frame.g_sz]
            a4:32 = ui.UI_ICO_CLOSE
            a5:32 = fg_rgb:32
            invoke ui.ui_px_icon
            goto .done

            // ================================================================
            // STYLE_GNOME (2): 3x24dp Adwaita circular buttons (8dp gap, 10dp margin)
            // ================================================================
        .draw_gnome:
            a0:32 = 12
            a1:32 = mem32[stack + frame.dpi]
            invoke ui.ui_dp
            mem32[stack + frame.rad] = res:32
            a0:32 = 32
            a1:32 = mem32[stack + frame.dpi]
            invoke ui.ui_dp
            bw:32 = res:32                      // center-to-center pitch = 32dp
            a0:32 = 86
            a1:32 = mem32[stack + frame.dpi]
            invoke ui.ui_dp
            btn_x:32 = win_w:32
            btn_x:32 -= res:32                  // Min center x = win_w - dp(86)

            // Min circle
            t1:32 = mem32[stack + frame.is_lite]
            t0:32 = cflags:32
            t0:32 &= PAINT_CHROME_HOVER_MIN
            if t1:32 ~= 0 then
                a0:32 = 0x00000000
                a1:32 = 14
                if t0:32 ~= 0 then
                    a1:32 = 30
                end
            else
                movi @a0, 0x00FFFFFF
                a1:32 = 14
                if t0:32 ~= 0 then
                    a1:32 = 34
                end
            end
            invoke blit.premul_rgb
            a4:32 = res:32
            addr_stack @a0, frame.uictx
            a1:32 = btn_x:32
            a2:32 = mem32[stack + frame.mid_y]
            a3:32 = mem32[stack + frame.rad]
            invoke blit.fill_disc_aa
            addr_stack @a0, frame.uictx
            a1:32 = btn_x:32
            a2:32 = mem32[stack + frame.mid_y]
            a3:32 = mem32[stack + frame.g_sz]
            a4:32 = ui.UI_ICO_MIN
            a5:32 = fg_rgb:32
            invoke ui.ui_px_icon

            // Max circle
            btn_x:32 += bw:32
            t1:32 = mem32[stack + frame.is_lite]
            t0:32 = cflags:32
            t0:32 &= PAINT_CHROME_HOVER_MAX
            if t1:32 ~= 0 then
                a0:32 = 0x00000000
                a1:32 = 14
                if t0:32 ~= 0 then
                    a1:32 = 30
                end
            else
                movi @a0, 0x00FFFFFF
                a1:32 = 14
                if t0:32 ~= 0 then
                    a1:32 = 34
                end
            end
            invoke blit.premul_rgb
            a4:32 = res:32
            addr_stack @a0, frame.uictx
            a1:32 = btn_x:32
            a2:32 = mem32[stack + frame.mid_y]
            a3:32 = mem32[stack + frame.rad]
            invoke blit.fill_disc_aa
            addr_stack @a0, frame.uictx
            a1:32 = btn_x:32
            a2:32 = mem32[stack + frame.mid_y]
            a3:32 = mem32[stack + frame.g_sz]
            a4:32 = ui.UI_ICO_MAX
            t0:32 = cflags:32
            t0:32 &= PAINT_CHROME_MAXIMIZED
            if t0:32 ~= 0 then
                a4:32 = ui.UI_ICO_RESTORE
            end
            a5:32 = fg_rgb:32
            invoke ui.ui_px_icon

            // Close circle (quiet neutral until hover -> red disc + white 'x')
            btn_x:32 += bw:32
            t0:32 = cflags:32
            t0:32 &= PAINT_CHROME_HOVER_CLOSE
            if t0:32 ~= 0 then
                movi @a0, COLOR_METRO_CLOSE_HOV
                a1:32 = 235
                invoke blit.premul_rgb
                a4:32 = res:32
                movi @fg_rgb, 0x00FFFFFF
            else
                t1:32 = mem32[stack + frame.is_lite]
                if t1:32 ~= 0 then
                    a0:32 = 0x00000000
                    a1:32 = 16
                else
                    movi @a0, 0x00FFFFFF
                    a1:32 = 16
                end
                invoke blit.premul_rgb
                a4:32 = res:32
            end
            addr_stack @a0, frame.uictx
            a1:32 = btn_x:32
            a2:32 = mem32[stack + frame.mid_y]
            a3:32 = mem32[stack + frame.rad]
            invoke blit.fill_disc_aa
            addr_stack @a0, frame.uictx
            a1:32 = btn_x:32
            a2:32 = mem32[stack + frame.mid_y]
            a3:32 = mem32[stack + frame.g_sz]
            a4:32 = ui.UI_ICO_CLOSE
            a5:32 = fg_rgb:32
            invoke ui.ui_px_icon
            goto .done

            // ================================================================
            // STYLE_KDE (3): 3x22dp Breeze circular outlined buttons (6dp gap)
            // ================================================================
        .draw_kde:
            a0:32 = 11
            a1:32 = mem32[stack + frame.dpi]
            invoke ui.ui_dp
            mem32[stack + frame.rad] = res:32
            a0:32 = 28
            a1:32 = mem32[stack + frame.dpi]
            invoke ui.ui_dp
            bw:32 = res:32                      // pitch = 28dp
            a0:32 = 77
            a1:32 = mem32[stack + frame.dpi]
            invoke ui.ui_dp
            btn_x:32 = win_w:32
            btn_x:32 -= res:32                  // Min center x = win_w - dp(77)

            // Min Breeze button (outlined disc on hover)
            t0:32 = cflags:32
            t0:32 &= PAINT_CHROME_HOVER_MIN
            if t0:32 ~= 0 then
                t1:32 = mem32[stack + frame.is_lite]
                if t1:32 ~= 0 then
                    a0:32 = 0x00000000
                    a1:32 = 28
                else
                    movi @a0, 0x00FFFFFF
                    a1:32 = 34
                end
                invoke blit.premul_rgb
                a4:32 = res:32
                addr_stack @a0, frame.uictx
                a1:32 = btn_x:32
                a2:32 = mem32[stack + frame.mid_y]
                a3:32 = mem32[stack + frame.rad]
                invoke blit.fill_disc_aa
            end
            addr_stack @a0, frame.uictx
            a1:32 = btn_x:32
            a2:32 = mem32[stack + frame.mid_y]
            a3:32 = mem32[stack + frame.g_sz]
            a4:32 = ui.UI_ICO_MIN
            a5:32 = fg_rgb:32
            invoke ui.ui_px_icon

            // Max Breeze button
            btn_x:32 += bw:32
            t0:32 = cflags:32
            t0:32 &= PAINT_CHROME_HOVER_MAX
            if t0:32 ~= 0 then
                t1:32 = mem32[stack + frame.is_lite]
                if t1:32 ~= 0 then
                    a0:32 = 0x00000000
                    a1:32 = 28
                else
                    movi @a0, 0x00FFFFFF
                    a1:32 = 34
                end
                invoke blit.premul_rgb
                a4:32 = res:32
                addr_stack @a0, frame.uictx
                a1:32 = btn_x:32
                a2:32 = mem32[stack + frame.mid_y]
                a3:32 = mem32[stack + frame.rad]
                invoke blit.fill_disc_aa
            end
            addr_stack @a0, frame.uictx
            a1:32 = btn_x:32
            a2:32 = mem32[stack + frame.mid_y]
            a3:32 = mem32[stack + frame.g_sz]
            a4:32 = ui.UI_ICO_MAX
            t0:32 = cflags:32
            t0:32 &= PAINT_CHROME_MAXIMIZED
            if t0:32 ~= 0 then
                a4:32 = ui.UI_ICO_RESTORE
            end
            a5:32 = fg_rgb:32
            invoke ui.ui_px_icon

            // Close Breeze button (crisp red circle on hover, subtle ring idle)
            btn_x:32 += bw:32
            t0:32 = cflags:32
            t0:32 &= PAINT_CHROME_HOVER_CLOSE
            if t0:32 ~= 0 then
                movi @a0, 0x00DA4453
                a1:32 = 230
                invoke blit.premul_rgb
                a4:32 = res:32
                addr_stack @a0, frame.uictx
                a1:32 = btn_x:32
                a2:32 = mem32[stack + frame.mid_y]
                a3:32 = mem32[stack + frame.rad]
                invoke blit.fill_disc_aa
                movi @fg_rgb, 0x00FFFFFF
            else
                movi @a0, 0x00DA4453
                a1:32 = 42
                invoke blit.premul_rgb
                a4:32 = res:32
                addr_stack @a0, frame.uictx
                a1:32 = btn_x:32
                a2:32 = mem32[stack + frame.mid_y]
                a3:32 = mem32[stack + frame.rad]
                invoke blit.fill_disc_aa
            end
            addr_stack @a0, frame.uictx
            a1:32 = btn_x:32
            a2:32 = mem32[stack + frame.mid_y]
            a3:32 = mem32[stack + frame.g_sz]
            a4:32 = ui.UI_ICO_CLOSE
            a5:32 = fg_rgb:32
            invoke ui.ui_px_icon

        .done:
        end
        ret
    end

// ============================================================================
// 4j. _paint_settings_btn(arg0=Surface*, arg1=abi.Rect*, arg2=chrome_flags, arg3=accent_rgb)
// Pixel-snapped Settings button (6dp hover pill + crisp sliders icon).
// ============================================================================
_paint_settings_btn:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let a4 @ abi.arg4, a5 @ abi.arg5, t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0
        let surf @ abi.s0, rx @ abi.s1, ry @ abi.s2, rw @ abi.s3, rh @ abi.s4, fg_rgb @ abi.s5

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, locals(uictx: ui.UiContext, rect: abi.Rect, cflags: u32, acc: u32), align 16
            surf = a0
            rx:32 = mem32[a1 + abi.Rect.x]
            ry:32 = mem32[a1 + abi.Rect.y]
            rw:32 = mem32[a1 + abi.Rect.w]
            rh:32 = mem32[a1 + abi.Rect.h]
            mem32[stack + frame.rect + abi.Rect.x] = rx:32
            mem32[stack + frame.rect + abi.Rect.y] = ry:32
            mem32[stack + frame.rect + abi.Rect.w] = rw:32
            mem32[stack + frame.rect + abi.Rect.h] = rh:32
            mem32[stack + frame.cflags] = a2:32
            mem32[stack + frame.acc] = a3:32

            addr_stack @a0, frame.uictx
            a1 = surf
            a2:32 = mem32[surf + abi.Surface.reserved]
            a3:32 = mem32[stack + frame.acc]
            a4:32 = 255
            invoke ui.ui_ctx_init

            t0:32 = mem32[stack + frame.uictx + ui.UiContext.fg_sec]
            fg_rgb:32 = t0:32

            t0:32 = mem32[stack + frame.cflags]
            t1:32 = t0:32
            t1:32 &= PAINT_CHROME_SETTINGS_OPEN
            if t1:32 ~= 0 then
                a0:32 = mem32[stack + frame.acc]
                a1:32 = 42
                invoke blit.premul_rgb
                a5:32 = res:32
                a3:32 = rh:32
                a3:32 <<= 16
                a3:32 |= rw:32
                a4:32 = 6
                addr_stack @a0, frame.uictx
                a1:32 = rx:32
                a2:32 = ry:32
                invoke blit.fill_round_rect_aa
                fg_rgb:32 = mem32[stack + frame.acc]
            else
                t1:32 = t0:32
                t1:32 &= PAINT_CHROME_HOVER_SETTINGS
                if t1:32 ~= 0 then
                    t1:32 = mem32[stack + frame.uictx + ui.UiContext.is_light]
                    if t1:32 ~= 0 then
                        a0:32 = 0x00000000
                        a1:32 = 16
                    else
                        movi @a0, 0x00FFFFFF
                        a1:32 = 18
                    end
                    invoke blit.premul_rgb
                    a5:32 = res:32
                    a3:32 = rh:32
                    a3:32 <<= 16
                    a3:32 |= rw:32
                    a4:32 = 6
                    addr_stack @a0, frame.uictx
                    a1:32 = rx:32
                    a2:32 = ry:32
                    invoke blit.fill_round_rect_aa
                    fg_rgb:32 = mem32[stack + frame.uictx + ui.UiContext.fg_pri]
                end
            end

            a0:32 = 12
            a1:32 = mem32[stack + frame.uictx + ui.UiContext.dpi]
            invoke ui.ui_dp
            a3:32 = res:32
            a1:32 = rw:32
            a1:32 >>= 1
            a1:32 += rx:32
            a2:32 = rh:32
            a2:32 >>= 1
            a2:32 += ry:32
            a4:32 = ui.UI_ICO_SLIDERS
            a5:32 = fg_rgb:32
            addr_stack @a0, frame.uictx
            invoke ui.ui_px_icon
        end
        ret
    end

// ============================================================================
// 5a. paint_header_bar(arg0=abi.Surface*, arg1=layout.LayoutState*, arg2=bg_alpha_u32, arg3=chrome_flags_u32)
// Unified calm flat top bar across Windows 11, macOS, GNOME/Adwaita, and KDE/Breeze.
// ============================================================================
paint_header_bar:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let a4 @ abi.arg4, a5 @ abi.arg5, t0 @ abi.t0, t1 @ abi.t1
        let res @ abi.ret0, res1 @ abi.ret1
        let surf @ abi.s0, lstate @ abi.s1, bg_alpha @ abi.s2
        let sv3 @ abi.s3, sv4 @ abi.s4, sv5 @ abi.s5

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, locals(uictx: ui.UiContext, tabs: abi.TabPlacement[abi.MAX_TABS], btn_rect: abi.Rect, prefs_p: u64, tab_cnt: u32, chrome_flags: u32, style: u32, ui_flags: u32, accent_rgb: u32, hdr_h: u32, dpi_s: u32, hover_tab: u32, tx: i32, ty: i32, tw: i32, th: i32, ico_sz: u32, is_zoomed: u32), align 16
            if a0 == 0 then
                goto .done
            end
            t0 = mem64[a0 + abi.Surface.pixels]
            if t0 == 0 then
                goto .done
            end

            surf = a0
            lstate = a1
            bg_alpha:32 = a2:32
            mem32[stack + frame.chrome_flags] = a3:32

            t0:32 = a3:32
            t0:32 >>= PAINT_CHROME_STYLE_SHIFT
            t0:32 &= 3
            if t0:32 >=u abi.STYLE_COUNT then
                t0:32 = 0
            end
            mem32[stack + frame.style] = t0:32

            t1:32 = mem32[surf + abi.Surface.reserved]
            if lstate ~= 0 then
                t1:32 = mem32[lstate + layout.LayoutState.ui_flags]
            end
            mem32[stack + frame.ui_flags] = t1:32

            a0:32 = t0:32
            a1:32 = t1:32
            invoke _paint_resolve_accent_rgb
            mem32[stack + frame.accent_rgb] = res:32

            addr_stack @a0, frame.uictx
            a1 = surf
            a2:32 = mem32[stack + frame.ui_flags]
            a3:32 = mem32[stack + frame.accent_rgb]
            a4:32 = 255
            invoke ui.ui_ctx_init

            t0:32 = mem32[stack + frame.uictx + ui.UiContext.dpi]
            mem32[stack + frame.dpi_s] = t0:32

            if lstate ~= 0 then
                a0 = lstate
                invoke layout.layout_header_h
                mem32[stack + frame.hdr_h] = res:32
            else
                a0:32 = abi.TABBAR_H
                a1:32 = mem32[stack + frame.dpi_s]
                invoke ui.ui_dp
                mem32[stack + frame.hdr_h] = res:32
            end

            t0:32 = mem32[stack + frame.chrome_flags]
            t0:32 >>= PAINT_CHROME_HOVER_TAB_SHIFT
            t0:32 &= 0xFF
            mem32[stack + frame.hover_tab] = t0:32

            // Check if active tab is zoomed (for top-bar Zoom icon state)
            t0:32 = 0
            if lstate ~= 0 then
                t1:32 = mem32[lstate + layout.LayoutState.tab_count]
                a0:32 = mem32[lstate + layout.LayoutState.active_tab]
                if a0:32 <u t1:32 then
                    a1 = a0
                    a2 = layout.TabState.SIZE
                    a1 *= a2
                    a1 += layout.LayoutState.tabs
                    a1 += lstate
                    t0:32 = mem32[a1 + layout.TabState.zoomed]
                end
            end
            mem32[stack + frame.is_zoomed] = t0:32

            // Extract optional RotomPrefs* from surf->font_atlas->prefs_ptr
            t0 = 0
            a0 = mem64[surf + abi.Surface.font_atlas]
            if a0 ~= 0 then
                movi @t1, abi.FontAtlas.prefs_ptr
                t0 = mem64[a0 + t1]
            end
            mem64[stack + frame.prefs_p] = t0
            if t0 ~= 0 then
                t1:32 = mem32[t0 + abi.RotomPrefs.flags]
                t1:32 &= abi.PREF_CUSTOM_ACC
                if t1:32 ~= 0 then
                    t1:32 = mem32[t0 + abi.RotomPrefs.custom_acc]
                    mem32[stack + frame.accent_rgb] = t1:32
                    mem32[stack + frame.uictx + ui.UiContext.accent] = t1:32
                end
            end

            // ---- 1. elementary OS sculpted vertical gradient + brushed micro-texture ----
            t0:32 = mem32[stack + frame.ui_flags]
            t0:32 &= abi.UI_THEME_MASK
            t0:32 >>= abi.UI_THEME_SHIFT
            if t0:32 == abi.THEME_LIGHT then
                movi @a4, (255 << 24) | ui.UI_LITE_HDR_TOP
                movi @a5, ui.UI_LITE_HDR_BOT
            elseif t0:32 == abi.THEME_GRAPHITE then
                movi @a4, (255 << 24) | 0x001B253A
                movi @a5, 0x000F1624
            elseif t0:32 == abi.THEME_OBSIDIAN then
                movi @a4, (255 << 24) | 0x001A1D26
                movi @a5, 0x000F1117
            else
                movi @a4, (255 << 24) | ui.UI_DARK_HDR_TOP
                movi @a5, ui.UI_DARK_HDR_BOT
            end
            // If RotomPrefs.PREF_TINT_CHROME is enabled, tint chrome with the selected built-in theme!
            t0 = mem64[stack + frame.prefs_p]
            if t0 ~= 0 then
                t1:32 = mem32[t0 + abi.RotomPrefs.flags]
                t1:32 &= abi.PREF_TINT_CHROME
                if t1:32 ~= 0 then
                    a0:32 = mem32[t0 + abi.RotomPrefs.theme_id]
                    invoke themes.themes_get
                    a4:32 = mem32[res + themes.ThemeDesc.chrome_top]
                    a4:32 |= 0xFF000000
                    a5:32 = mem32[res + themes.ThemeDesc.chrome_bot]
                end
            end
            a3:32 = mem32[stack + frame.hdr_h]
            a3:32 <<= 16
            t0:32 = mem32[surf + abi.Surface.width]
            a3:32 |= t0:32
            addr_stack @a0, frame.uictx
            a1:32 = 0
            a2:32 = 0
            invoke ui.ui_vgrad_rect

            // Signature elementary OS 1px inner top specular highlight (controlled by PREF_SPECULAR!)
            t1:32 = 1
            t0 = mem64[stack + frame.prefs_p]
            if t0 ~= 0 then
                t1:32 = mem32[t0 + abi.RotomPrefs.flags]
                t1:32 &= abi.PREF_SPECULAR
            end
            if t1:32 ~= 0 then
                t0:32 = mem32[stack + frame.uictx + ui.UiContext.is_light]
                if t0:32 ~= 0 then
                    movi @a5, (190 << 24) | 0x00FFFFFF
                else
                    movi @a5, (22 << 24) | 0x00FFFFFF
                end
                a0 = surf
                a1:32 = 0
                a2:32 = 1
                a3:32 = mem32[surf + abi.Surface.width]
                a4:32 = 1
                invoke _paint_blend_color_rect
            end

            // Whisper-quiet 1px inner bottom catch-light (y = hdr_h - 2)
            t0:32 = mem32[stack + frame.uictx + ui.UiContext.is_light]
            if t0:32 ~= 0 then
                movi @a5, (90 << 24) | 0x00FFFFFF
            else
                movi @a5, (8 << 24) | 0x00FFFFFF
            end
            a0 = surf
            a1:32 = 0
            a2:32 = mem32[stack + frame.hdr_h]
            a2:32 -= 2
            a3:32 = mem32[surf + abi.Surface.width]
            a4:32 = 1
            invoke _paint_blend_color_rect

            // Exact 1 physical pixel crisp bottom border hairline (y = hdr_h - 1)
            t0:32 = mem32[stack + frame.uictx + ui.UiContext.is_light]
            if t0:32 ~= 0 then
                movi @a5, (48 << 24) | 0x00000000
            else
                movi @a5, (115 << 24) | 0x00000000
            end
            a0 = surf
            a1:32 = 0
            a2:32 = mem32[stack + frame.hdr_h]
            a2:32 -= 1
            a3:32 = mem32[surf + abi.Surface.width]
            a4:32 = 1
            invoke _paint_blend_color_rect

            // ---- 2. Platform-native window controls (hidden when UI_FLAG_WIN_METRO / Hide Controls set) ----
            t0:32 = mem32[stack + frame.chrome_flags]
            t0:32 &= PAINT_CHROME_CSD
            if t0:32 == 0 then
                goto .draw_top_tools
            end
            t0:32 = mem32[stack + frame.ui_flags]
            t0:32 &= abi.UI_FLAG_WIN_METRO
            if t0:32 ~= 0 then
                goto .draw_top_tools
            end
            t0:32 = mem32[stack + frame.style]
            if t0:32 == abi.STYLE_MACOS then
                // macOS left traffic lights: 3x12dp discs at logical x = 18, 38, 58
                a0:32 = 6
                a1:32 = mem32[stack + frame.dpi_s]
                invoke ui.ui_dp
                sv4:32 = res:32                     // radius = dp(6)
                sv5:32 = mem32[stack + frame.hdr_h]
                sv5:32 >>= 1                        // cy = hdr_h / 2

                // Close disc (#FF5F57)
                a0:32 = 18
                a1:32 = mem32[stack + frame.dpi_s]
                invoke ui.ui_dp
                sv3:32 = res:32
                t0:32 = mem32[stack + frame.chrome_flags]
                t0:32 &= PAINT_CHROME_FOCUSED
                if t0:32 ~= 0 then
                    movi @a4, 0xFF000000 | COLOR_TL_CLOSE
                else
                    movi @a4, 0xFF4B505A
                end
                addr_stack @a0, frame.uictx
                a1:32 = sv3:32
                a2:32 = sv5:32
                a3:32 = sv4:32
                invoke blit.fill_disc_aa
                t0:32 = mem32[stack + frame.chrome_flags]
                t0:32 &= PAINT_CHROME_HOVER_TL
                if t0:32 ~= 0 then
                    addr_stack @a0, frame.uictx
                    a1:32 = sv3:32
                    a2:32 = sv5:32
                    a3:32 = sv4:32
                    a3:32 += 1
                    a4:32 = ui.UI_ICO_CLOSE
                    movi @a5, COLOR_TL_GLYPH_CLOSE
                    invoke ui.ui_px_icon
                end

                // Minimize disc (#FEBC2E)
                a0:32 = 38
                a1:32 = mem32[stack + frame.dpi_s]
                invoke ui.ui_dp
                sv3:32 = res:32
                t0:32 = mem32[stack + frame.chrome_flags]
                t0:32 &= PAINT_CHROME_FOCUSED
                if t0:32 ~= 0 then
                    movi @a4, 0xFF000000 | COLOR_TL_MIN
                else
                    movi @a4, 0xFF4B505A
                end
                addr_stack @a0, frame.uictx
                a1:32 = sv3:32
                a2:32 = sv5:32
                a3:32 = sv4:32
                invoke blit.fill_disc_aa
                t0:32 = mem32[stack + frame.chrome_flags]
                t0:32 &= PAINT_CHROME_HOVER_TL
                if t0:32 ~= 0 then
                    addr_stack @a0, frame.uictx
                    a1:32 = sv3:32
                    a2:32 = sv5:32
                    a3:32 = sv4:32
                    a3:32 += 1
                    a4:32 = ui.UI_ICO_MIN
                    movi @a5, COLOR_TL_GLYPH_MIN
                    invoke ui.ui_px_icon
                end

                // Maximize disc (#28C840)
                a0:32 = 58
                a1:32 = mem32[stack + frame.dpi_s]
                invoke ui.ui_dp
                sv3:32 = res:32
                t0:32 = mem32[stack + frame.chrome_flags]
                t0:32 &= PAINT_CHROME_FOCUSED
                if t0:32 ~= 0 then
                    movi @a4, 0xFF000000 | COLOR_TL_MAX
                else
                    movi @a4, 0xFF4B505A
                end
                addr_stack @a0, frame.uictx
                a1:32 = sv3:32
                a2:32 = sv5:32
                a3:32 = sv4:32
                invoke blit.fill_disc_aa
                t0:32 = mem32[stack + frame.chrome_flags]
                t0:32 &= PAINT_CHROME_HOVER_TL
                if t0:32 ~= 0 then
                    addr_stack @a0, frame.uictx
                    a1:32 = sv3:32
                    a2:32 = sv5:32
                    a3:32 = sv4:32
                    a3:32 += 1
                    a4:32 = ui.UI_ICO_PLUS
                    movi @a5, COLOR_TL_GLYPH_MAX
                    invoke ui.ui_px_icon
                end
            else
                // Windows / GNOME / KDE right-side window controls
                a0 = surf
                a1:32 = mem32[stack + frame.chrome_flags]
                a2:32 = bg_alpha:32
                invoke _paint_metro_controls
            end

            // ---- 3. Right-side top toolbar: [Split-V] [Split-H] [Zoom] [Settings] ----
        .draw_top_tools:
            if lstate == 0 then
                goto .done
            end
            a0:32 = 12
            a1:32 = mem32[stack + frame.dpi_s]
            invoke ui.ui_dp
            mem32[stack + frame.ico_sz] = res:32

            // Slot 0: Split-V
            a0 = lstate
            a1:32 = mem32[surf + abi.Surface.width]
            a2:32 = 0
            addr_stack @a3, frame.btn_rect
            invoke layout.layout_top_tool_rect
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.btn_rect + abi.Rect.w]
            a1:32 >>= 1
            t0:32 = mem32[stack + frame.btn_rect + abi.Rect.x]
            a1:32 += t0:32
            a2:32 = mem32[stack + frame.btn_rect + abi.Rect.h]
            a2:32 >>= 1
            t0:32 = mem32[stack + frame.btn_rect + abi.Rect.y]
            a2:32 += t0:32
            a3:32 = mem32[stack + frame.ico_sz]
            a4:32 = ui.UI_ICO_SPLIT_V
            a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_sec]
            invoke ui.ui_px_icon

            // Slot 1: Split-H
            a0 = lstate
            a1:32 = mem32[surf + abi.Surface.width]
            a2:32 = 1
            addr_stack @a3, frame.btn_rect
            invoke layout.layout_top_tool_rect
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.btn_rect + abi.Rect.w]
            a1:32 >>= 1
            t0:32 = mem32[stack + frame.btn_rect + abi.Rect.x]
            a1:32 += t0:32
            a2:32 = mem32[stack + frame.btn_rect + abi.Rect.h]
            a2:32 >>= 1
            t0:32 = mem32[stack + frame.btn_rect + abi.Rect.y]
            a2:32 += t0:32
            a3:32 = mem32[stack + frame.ico_sz]
            a4:32 = ui.UI_ICO_SPLIT_H
            a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_sec]
            invoke ui.ui_px_icon

            // Slot 2: Zoom / Unzoom (highlighted in accent when zoomed!)
            a0 = lstate
            a1:32 = mem32[surf + abi.Surface.width]
            a2:32 = 2
            addr_stack @a3, frame.btn_rect
            invoke layout.layout_top_tool_rect
            t0:32 = mem32[stack + frame.is_zoomed]
            if t0:32 ~= 0 then
                a0:32 = mem32[stack + frame.accent_rgb]
                a1:32 = 40
                invoke blit.premul_rgb
                a5:32 = res:32
                a3:32 = mem32[stack + frame.btn_rect + abi.Rect.h]
                a3:32 <<= 16
                t1:32 = mem32[stack + frame.btn_rect + abi.Rect.w]
                a3:32 |= t1:32
                a4:32 = 6
                addr_stack @a0, frame.uictx
                a1:32 = mem32[stack + frame.btn_rect + abi.Rect.x]
                a2:32 = mem32[stack + frame.btn_rect + abi.Rect.y]
                invoke blit.fill_round_rect_aa
                a4:32 = ui.UI_ICO_UNZOOM
                a5:32 = mem32[stack + frame.accent_rgb]
            else
                a4:32 = ui.UI_ICO_ZOOM
                a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_sec]
            end
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.btn_rect + abi.Rect.w]
            a1:32 >>= 1
            t0:32 = mem32[stack + frame.btn_rect + abi.Rect.x]
            a1:32 += t0:32
            a2:32 = mem32[stack + frame.btn_rect + abi.Rect.h]
            a2:32 >>= 1
            t0:32 = mem32[stack + frame.btn_rect + abi.Rect.y]
            a2:32 += t0:32
            a3:32 = mem32[stack + frame.ico_sz]
            invoke ui.ui_px_icon

            // Slot 3: Settings button (when enabled)
            t0:32 = mem32[stack + frame.ui_flags]
            t0:32 &= abi.UI_FLAG_SETTINGS_BTN
            if t0:32 ~= 0 then
                a0 = lstate
                a1:32 = mem32[surf + abi.Surface.width]
                addr_stack @a2, frame.btn_rect
                invoke layout.layout_settings_btn_rect
                a0 = surf
                addr_stack @a1, frame.btn_rect
                a2:32 = mem32[stack + frame.chrome_flags]
                a3:32 = mem32[stack + frame.accent_rgb]
                invoke _paint_settings_btn
            end

            // ---- 4. Flat Tabs (or Quiet Single-Tab Title) + '+' Button ----
            a0 = lstate
            a1:32 = mem32[surf + abi.Surface.width]
            addr_stack @a2, frame.tabs
            a3:32 = abi.MAX_TABS
            invoke layout.layout_compute_tabs
            mem32[stack + frame.tab_cnt] = res:32

            if res:32 == 0 then
                // Quiet single-tab mode: centered clean title
                t0:32 = mem32[lstate + layout.LayoutState.tab_count]
                if t0:32 ~= 0 then
                    a0 = lstate
                    a1:32 = mem32[lstate + layout.LayoutState.active_tab]
                    invoke layout.layout_tab_title
                    a3 = res
                    t1:32 = 0
                    if a3 ~= 0 then
                        while t1:32 <u 64 do
                            t0:32 = mem8[a3 + t1]
                            if t0:32 == 0 then
                                goto .qtitle_len_ok
                            end
                            t1:32 += 1
                        end
                    end
                .qtitle_len_ok:
                    if t1:32 == 0 then
                        addr.near @a3, s_pane_def_title
                        t1:32 = 8
                    end
                    mem32[stack + frame.tw] = t1:32
                    // Measure width for crisp horizontal centering
                    addr_stack @a0, frame.uictx
                    a1 = a3
                    a2:32 = t1:32
                    a3:32 = 0
                    invoke ui.ui_measure_text
                    // res = text_w; center horizontally & vertically using 14dp UI text height
                    t0:32 = mem32[surf + abi.Surface.width]
                    t0:32 -= res:32
                    t0:32 >>= 1
                    mem32[stack + frame.tx] = t0:32
                    a0:32 = 14
                    a1:32 = mem32[stack + frame.dpi_s]
                    invoke ui.ui_dp
                    t1:32 = mem32[stack + frame.hdr_h]
                    t1:32 -= res:32
                    t1:32 >>= 1
                    mem32[stack + frame.ty] = t1:32

                    a0 = lstate
                    a1:32 = mem32[lstate + layout.LayoutState.active_tab]
                    invoke layout.layout_tab_title
                    a3 = res
                    a4:32 = mem32[stack + frame.tw]
                    if a3 == 0 then
                        addr.near @a3, s_pane_def_title
                        a4:32 = 8
                    else
                        t0:32 = mem8[a3]
                        if t0:32 == 0 then
                            addr.near @a3, s_pane_def_title
                            a4:32 = 8
                        end
                    end
                    t0:32 = mem32[stack + frame.chrome_flags]
                    t0:32 &= PAINT_CHROME_FOCUSED
                    if t0:32 ~= 0 then
                        a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_pri]
                    else
                        a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_sec]
                    end
                    addr_stack @a0, frame.uictx
                    a1:32 = mem32[stack + frame.tx]
                    a2:32 = mem32[stack + frame.ty]
                    invoke ui.ui_text
                end
                goto .draw_new_btn
            end

            // Multi-tab / Always flat tab strip
            sv3:32 = 0
        .tab_lp:
            t0:32 = mem32[stack + frame.tab_cnt]
            if sv3:32 >=u t0:32 then
                goto .draw_new_btn
            end

            sv4 = sv3
            t1 = abi.TabPlacement.SIZE
            sv4 *= t1
            addr_stack @t1, frame.tabs
            sv4 += t1

            t0:32 = mem32[sv4 + abi.TabPlacement.rect + abi.Rect.x]
            mem32[stack + frame.tx] = t0:32
            t0:32 = mem32[sv4 + abi.TabPlacement.rect + abi.Rect.y]
            mem32[stack + frame.ty] = t0:32
            t0:32 = mem32[sv4 + abi.TabPlacement.rect + abi.Rect.w]
            mem32[stack + frame.tw] = t0:32
            t0:32 = mem32[sv4 + abi.TabPlacement.rect + abi.Rect.h]
            mem32[stack + frame.th] = t0:32

            sv5:32 = mem32[sv4 + abi.TabPlacement.is_active]

            // Active tab: elementary OS sculpted vertical gradient + 1px top highlight + 2px accent underline
            if sv5:32 ~= 0 then
                t0:32 = mem32[stack + frame.uictx + ui.UiContext.is_light]
                if t0:32 ~= 0 then
                    movi @a4, (255 << 24) | 0x00FFFFFF
                    movi @a5, 0x00F1F2F7
                else
                    movi @a4, (255 << 24) | 0x002E3442
                    movi @a5, 0x001E222B
                end
                a3:32 = mem32[stack + frame.th]
                a3:32 <<= 16
                t1:32 = mem32[stack + frame.tw]
                a3:32 |= t1:32
                addr_stack @a0, frame.uictx
                a1:32 = mem32[stack + frame.tx]
                a2:32 = mem32[stack + frame.ty]
                invoke ui.ui_vgrad_rect

                // 1px crisp top inner specular highlight on active tab
                t0:32 = mem32[stack + frame.uictx + ui.UiContext.is_light]
                if t0:32 ~= 0 then
                    movi @a5, (210 << 24) | 0x00FFFFFF
                else
                    movi @a5, (32 << 24) | 0x00FFFFFF
                end
                a0 = surf
                a1:32 = mem32[stack + frame.tx]
                a2:32 = mem32[stack + frame.ty]
                a2:32 += 1
                a3:32 = mem32[stack + frame.tw]
                a4:32 = 1
                invoke _paint_blend_color_rect

                // 2px physical accent underline inset dp(8) from edges
                a0:32 = 8
                a1:32 = mem32[stack + frame.dpi_s]
                invoke ui.ui_dp
                a1:32 = mem32[stack + frame.tx]
                a1:32 += res:32
                a3:32 = mem32[stack + frame.tw]
                a3:32 -= res:32
                a3:32 -= res:32
                if a3:32 >s 4 then
                    a0 = surf
                    a2:32 = mem32[stack + frame.ty]
                    t0:32 = mem32[stack + frame.th]
                    a2:32 += t0:32
                    a2:32 -= 2
                    a4:32 = 2
                    a5:32 = mem32[stack + frame.accent_rgb]
                    a5:32 |= 0xFF000000
                    invoke paint_fill_rect
                end

                // Rex OSC 7501 Program Status activity dot on active tab (working=blue, waiting=amber, done=green, error=red)
                t0 = mem64[stack + frame.prefs_p]
                if t0 ~= 0 then
                    t1:32 = mem32[t0 + abi.RotomPrefs.prog_status]
                    if t1:32 ~= abi.PROG_STATUS_IDLE then
                        if t1:32 == abi.PROG_STATUS_WORKING then
                            movi @a4, 0xFF0A84FF
                        elseif t1:32 == abi.PROG_STATUS_WAITING then
                            movi @a4, 0xFFFF9F0A
                        elseif t1:32 == abi.PROG_STATUS_DONE then
                            movi @a4, 0xFF30D158
                        else
                            movi @a4, 0xFFFF453A
                        end
                        a0:32 = 10
                        a1:32 = mem32[stack + frame.dpi_s]
                        invoke ui.ui_dp
                        a1:32 = mem32[stack + frame.tx]
                        a1:32 += res:32
                        a2:32 = mem32[stack + frame.th]
                        a2:32 >>= 1
                        t0:32 = mem32[stack + frame.ty]
                        a2:32 += t0:32
                        a3:32 = 3
                        addr_stack @a0, frame.uictx
                        invoke blit.fill_disc_aa
                    end
                end
            else
                // Inactive tab hover tint
                t0:32 = sv3:32
                t0:32 += 1
                t1:32 = mem32[stack + frame.hover_tab]
                if t0:32 == t1:32 then
                    t1:32 = mem32[stack + frame.uictx + ui.UiContext.is_light]
                    if t1:32 ~= 0 then
                        movi @a5, (10 << 24) | 0x00000000
                    else
                        movi @a5, (12 << 24) | 0x00FFFFFF
                    end
                    a0 = surf
                    a1:32 = mem32[stack + frame.tx]
                    a2:32 = mem32[stack + frame.ty]
                    a3:32 = mem32[stack + frame.tw]
                    a4:32 = mem32[stack + frame.th]
                    invoke _paint_blend_color_rect
                end
            end

            // Crisp 1px vertical hairline on right edge of each tab
            t0:32 = mem32[stack + frame.uictx + ui.UiContext.is_light]
            if t0:32 ~= 0 then
                movi @a5, (18 << 24) | 0x00000000
            else
                movi @a5, (16 << 24) | 0x00FFFFFF
            end
            a0 = surf
            a1:32 = mem32[stack + frame.tx]
            t1:32 = mem32[stack + frame.tw]
            a1:32 += t1:32
            a1:32 -= 1
            a2:32 = mem32[stack + frame.ty]
            a2:32 += 6
            a3:32 = 1
            a4:32 = mem32[stack + frame.th]
            a4:32 -= 12
            if a4:32 >s 4 then
                invoke _paint_blend_color_rect
            end

            // Tab title text (clipped cleanly before close 'x')
            a0:32 = 34
            a1:32 = mem32[stack + frame.dpi_s]
            invoke ui.ui_dp
            a4:32 = mem32[stack + frame.tw]
            a4:32 -= res:32                     // max_w = tw - dp(34)
            if a4:32 <s 16 then
                a4:32 = 16
            end
            a4:32 <<= 16
            mem32[stack + frame.ico_sz] = a4:32

            a0 = lstate
            a1:32 = mem32[sv4 + abi.TabPlacement.tab_idx]
            invoke layout.layout_tab_title
            a3 = res
            t1:32 = 0
            if a3 ~= 0 then
                while t1:32 <u 64 do
                    t0:32 = mem8[a3 + t1]
                    if t0:32 == 0 then
                        goto .mtab_len_ok
                    end
                    t1:32 += 1
                end
            end
        .mtab_len_ok:
            if t1:32 == 0 then
                addr.near @a3, s_pane_def_title
                t1:32 = 8
            end
            a4:32 = mem32[stack + frame.ico_sz]
            a4:32 |= t1:32
            a0:32 = 12
            a1:32 = mem32[stack + frame.dpi_s]
            invoke ui.ui_dp
            a1:32 = mem32[stack + frame.tx]
            a1:32 += res:32
            a2:32 = mem32[stack + frame.th]
            a2:32 -= res:32
            a2:32 >>= 1
            t0:32 = mem32[stack + frame.ty]
            a2:32 += t0:32
            if sv5:32 ~= 0 then
                a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_pri]
            else
                a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_sec]
            end
            addr_stack @a0, frame.uictx
            invoke ui.ui_text_clipped

            // Pixel-snapped 'x' close icon on active or hovered tab
            t0:32 = sv5:32
            t1:32 = sv3:32
            t1:32 += 1
            a0:32 = mem32[stack + frame.hover_tab]
            if t1:32 == a0:32 then
                t0:32 = 1
            end
            if t0:32 ~= 0 then
                a0:32 = 14
                a1:32 = mem32[stack + frame.dpi_s]
                invoke ui.ui_dp
                a1:32 = mem32[stack + frame.tx]
                t1:32 = mem32[stack + frame.tw]
                a1:32 += t1:32
                a1:32 -= res:32                 // cx = tx + tw - dp(14)
                mem32[stack + frame.ico_sz] = a1:32
                a0:32 = 8
                a1:32 = mem32[stack + frame.dpi_s]
                invoke ui.ui_dp
                a3:32 = res:32
                addr_stack @a0, frame.uictx
                a1:32 = mem32[stack + frame.ico_sz]
                a2:32 = mem32[stack + frame.th]
                a2:32 >>= 1
                t1:32 = mem32[stack + frame.ty]
                a2:32 += t1:32
                a4:32 = ui.UI_ICO_CLOSE
                a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_sec]
                invoke ui.ui_px_icon
            end

            sv3:32 += 1
            goto .tab_lp

            // ---- 5. '+' New Tab button (pixel-snapped '+') ----
        .draw_new_btn:
            a0 = lstate
            a1:32 = mem32[surf + abi.Surface.width]
            addr_stack @a2, frame.btn_rect
            invoke layout.layout_new_tab_btn_rect

            t0:32 = mem32[stack + frame.chrome_flags]
            t0:32 &= PAINT_CHROME_HOVER_NEW
            if t0:32 ~= 0 then
                t1:32 = mem32[stack + frame.uictx + ui.UiContext.is_light]
                if t1:32 ~= 0 then
                    a0:32 = 0x00000000
                    a1:32 = 16
                else
                    movi @a0, 0x00FFFFFF
                    a1:32 = 18
                end
                invoke blit.premul_rgb
                a5:32 = res:32
                a3:32 = mem32[stack + frame.btn_rect + abi.Rect.h]
                a3:32 <<= 16
                t1:32 = mem32[stack + frame.btn_rect + abi.Rect.w]
                a3:32 |= t1:32
                a4:32 = 6
                addr_stack @a0, frame.uictx
                a1:32 = mem32[stack + frame.btn_rect + abi.Rect.x]
                a2:32 = mem32[stack + frame.btn_rect + abi.Rect.y]
                invoke blit.fill_round_rect_aa
                sv3:32 = mem32[stack + frame.uictx + ui.UiContext.fg_pri]
            else
                sv3:32 = mem32[stack + frame.uictx + ui.UiContext.fg_sec]
            end

            a0:32 = 11
            a1:32 = mem32[stack + frame.dpi_s]
            invoke ui.ui_dp
            a3:32 = res:32
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.btn_rect + abi.Rect.w]
            a1:32 >>= 1
            t0:32 = mem32[stack + frame.btn_rect + abi.Rect.x]
            a1:32 += t0:32
            a2:32 = mem32[stack + frame.btn_rect + abi.Rect.h]
            a2:32 >>= 1
            t0:32 = mem32[stack + frame.btn_rect + abi.Rect.y]
            a2:32 += t0:32
            a4:32 = ui.UI_ICO_PLUS
            a5:32 = sv3:32
            invoke ui.ui_px_icon

        .done:
        end
        ret
    end

// ============================================================================
// 5b. paint_tabbar(arg0=abi.Surface*, arg1=layout.LayoutState*, arg2=bg_alpha_u32)
// Backward-compatible wrapper calling paint_header_bar with focused CSD chrome.
// ============================================================================
paint_tabbar:
    do
        let a3 @ abi.arg3
        a3:32 = PAINT_CHROME_FOCUSED | PAINT_CHROME_CSD
        tail_invoke paint_header_bar
    end

// ============================================================================
// 5c. paint_window_frame(arg0=abi.Surface*, arg1=bg_alpha_u32, arg2=win_state_u32, arg3=has_alpha_and_style_u32)
// ============================================================================
paint_window_frame:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let a4 @ abi.arg4, a5 @ abi.arg5, t0 @ abi.t0, t1 @ abi.t1
        let res @ abi.ret0
        let sv0 @ abi.s0, sv1 @ abi.s1, sv2 @ abi.s2
        let sv3 @ abi.s3, sv4 @ abi.s4, sv5 @ abi.s5

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, locals(surf: u64, pixels: u64, mask_tbl: u64, dark_tbl: u64, rim_tbl: u64, w: i32, h: i32, stride: u32, rad: i32, dy: i32, dx: i32, mask_cov: u32, dark_cov: u32, rim_cov: u32, bot_rim: u32, is_frost: u32), align 16
            if a0 == 0 then
                goto .done
            end
            t0 = mem64[a0 + abi.Surface.pixels]
            if t0 == 0 then
                goto .done
            end

            sv2:32 = mem32[a0 + abi.Surface.width]       // w
            sv3:32 = mem32[a0 + abi.Surface.height]      // h
            if sv2:32 <=s 0 then
                goto .done
            end
            if sv3:32 <=s 0 then
                goto .done
            end

            mem64[stack + frame.surf] = a0
            mem64[stack + frame.pixels] = t0
            mem32[stack + frame.w] = sv2:32
            mem32[stack + frame.h] = sv3:32
            t0:32 = mem32[a0 + abi.Surface.stride_bytes]
            mem32[stack + frame.stride] = t0:32

            // use_round = (arg3 & 1) && CSD && !(TILED|MAXIMIZED|FULLSCREEN) && w>=32 && h>=32
            t0:32 = a3:32
            t0:32 &= 1
            if t0:32 == 0 then
                goto .square_frame
            end
            t0:32 = a2:32
            t0:32 &= abi.WIN_STATE_CSD
            if t0:32 == 0 then
                goto .square_frame
            end
            t0:32 = a2:32
            t0:32 &= abi.WIN_STATE_TILED | abi.WIN_STATE_MAXIMIZED | abi.WIN_STATE_FULLSCREEN
            if t0:32 ~= 0 then
                goto .square_frame
            end
            if sv2:32 <s 32 then
                goto .square_frame
            end
            if sv3:32 <s 32 then
                goto .square_frame
            end

            // Unpack frost bit (bit 10)
            t0:32 = a3:32
            t0:32 &= PAINT_FRAME_FROST
            if t0:32 ~= 0 then
                t0:32 = 1
            end
            mem32[stack + frame.is_frost] = t0:32

            // Select corner radius: honor explicit Surface.reserved UI_CORNER_* override,
            // else follow style (MAVERICKS -> 6px, CLASSIC -> 10px, TAHOE/MINIMAL -> 12px)
            t1:32 = mem32[a0 + abi.Surface.reserved]
            t1:32 &= abi.UI_CORNER_MASK
            t1:32 >>= abi.UI_CORNER_SHIFT
            if t1:32 == abi.CORNER_SHARP then
                goto .square_frame
            end

            t0:32 = a3:32
            t0:32 >>= PAINT_FRAME_STYLE_SHIFT
            t0:32 &= 3
            if t1:32 == abi.CORNER_MAVERICKS then
                goto .use_rad6
            end
            if t1:32 == abi.CORNER_ROUND then
                goto .use_rad12
            end
            if t0:32 == abi.STYLE_MAVERICKS then
                goto .use_rad12
            end
            if t0:32 == abi.STYLE_CLASSIC then
                t0:32 = 10
                mem32[stack + frame.rad] = t0:32
                addr.near @t0, paint_corner10_mask
                mem64[stack + frame.mask_tbl] = t0
                addr.near @t0, paint_corner10_dark
                mem64[stack + frame.dark_tbl] = t0
                addr.near @t0, paint_corner10_rim
                mem64[stack + frame.rim_tbl] = t0
                goto .rad_ready
            end
        .use_rad12:
            t0:32 = 12
            mem32[stack + frame.rad] = t0:32
            addr.near @t0, paint_corner12_mask
            mem64[stack + frame.mask_tbl] = t0
            addr.near @t0, paint_corner12_dark
            mem64[stack + frame.dark_tbl] = t0
            addr.near @t0, paint_corner12_rim
            mem64[stack + frame.rim_tbl] = t0
            goto .rad_ready
        .use_rad6:
            t0:32 = 6
            mem32[stack + frame.rad] = t0:32
            addr.near @t0, paint_tab_corner_mask
            mem64[stack + frame.mask_tbl] = t0
            addr.near @t0, paint_corner6_dark
            mem64[stack + frame.dark_tbl] = t0
            addr.near @t0, paint_corner6_rim
            mem64[stack + frame.rim_tbl] = t0
        .rad_ready:

            // Straight span lengths: sv4 = rad, sv5 = horiz_w = w - 2*rad
            sv4:32 = mem32[stack + frame.rad]
            sv5:32 = sv2:32
            sv5:32 -= sv4:32
            sv5:32 -= sv4:32

            // sv1 = outer dark contrast stroke (whisper-quiet rgba(0,0,0,0.17) on Light theme!)
            movi @sv1, (110 << 24) | COLOR_FRAME_DARK_STROKE
            t0:32 = mem32[stack + frame.is_frost]
            if t0:32 ~= 0 then
                movi @sv1, (132 << 24) | COLOR_FRAME_DARK_FROST
            end
            a0 = mem64[stack + frame.surf]
            t0:32 = mem32[a0 + abi.Surface.reserved]
            t0:32 &= abi.UI_THEME_MASK
            t0:32 >>= abi.UI_THEME_SHIFT
            if t0:32 == abi.THEME_LIGHT then
                movi @sv1, (44 << 24) | 0x00000000
            end

            // 1. Top straight edges
            a0 = mem64[stack + frame.surf]
            a1:32 = sv4:32
            a2:32 = 0
            a3:32 = sv5:32
            a4:32 = 1
            a5:32 = sv1:32
            invoke _paint_blend_color_rect

            a5:32 = 46
            t0:32 = mem32[stack + frame.is_frost]
            if t0:32 ~= 0 then
                a5:32 = 64
            end
            a0 = mem64[stack + frame.surf]
            a1:32 = sv4:32
            a2:32 = 1
            a3:32 = sv5:32
            a4:32 = 1
            invoke _paint_blend_white_rect

            t0:32 = mem32[stack + frame.is_frost]
            if t0:32 ~= 0 then
                a0 = mem64[stack + frame.surf]
                a1:32 = sv4:32
                a2:32 = 2
                a3:32 = sv5:32
                a4:32 = 1
                movi @a5, (22 << 24) | COLOR_FROST_SHEEN
                invoke _paint_blend_color_rect
            end

            // 2. Bottom straight edges
            a0 = mem64[stack + frame.surf]
            a1:32 = sv4:32
            a2:32 = sv3:32
            a2:32 -= 1
            a3:32 = sv5:32
            a4:32 = 1
            a5:32 = sv1:32
            invoke _paint_blend_color_rect

            a5:32 = 14
            t0:32 = mem32[stack + frame.is_frost]
            if t0:32 ~= 0 then
                a5:32 = 20
            end
            a0 = mem64[stack + frame.surf]
            a1:32 = sv4:32
            a2:32 = sv3:32
            a2:32 -= 2
            a3:32 = sv5:32
            a4:32 = 1
            invoke _paint_blend_white_rect

            // 3. Left & Right straight edges (sv5 = vert_h = h - 2*rad)
            sv5:32 = sv3:32
            sv5:32 -= sv4:32
            sv5:32 -= sv4:32

            a0 = mem64[stack + frame.surf]
            a1:32 = 0
            a2:32 = sv4:32
            a3:32 = 1
            a4:32 = sv5:32
            a5:32 = sv1:32
            invoke _paint_blend_color_rect

            a0 = mem64[stack + frame.surf]
            a1:32 = sv2:32
            a1:32 -= 1
            a2:32 = sv4:32
            a3:32 = 1
            a4:32 = sv5:32
            a5:32 = sv1:32
            invoke _paint_blend_color_rect

            a5:32 = 22
            t0:32 = mem32[stack + frame.is_frost]
            if t0:32 ~= 0 then
                a5:32 = 32
            end
            a0 = mem64[stack + frame.surf]
            a1:32 = 1
            a2:32 = sv4:32
            a3:32 = 1
            a4:32 = sv5:32
            invoke _paint_blend_white_rect

            a5:32 = 22
            t0:32 = mem32[stack + frame.is_frost]
            if t0:32 ~= 0 then
                a5:32 = 32
            end
            a0 = mem64[stack + frame.surf]
            a1:32 = sv2:32
            a1:32 -= 2
            a2:32 = sv4:32
            a3:32 = 1
            a4:32 = sv5:32
            invoke _paint_blend_white_rect

            // 4. rad x rad AA rounded corner mask + dual-contrast rim mirrored to TL, TR, BL, BR
            t0:32 = 0
            mem32[stack + frame.dy] = t0:32
        .cy_lp:
            t0:32 = mem32[stack + frame.dy]
            t1:32 = mem32[stack + frame.rad]
            if t0:32 >=u t1:32 then
                goto .done
            end

            // sv0 = top row (y = dy), sv1 = bottom row (y = h - 1 - dy)
            t1:32 = mem32[stack + frame.stride]
            a0 = t0
            a0 *= t1
            sv0 = mem64[stack + frame.pixels]
            sv0 += a0

            a0:32 = sv3:32
            a0:32 -= 1
            a0:32 -= t0:32
            a0 *= t1
            sv1 = mem64[stack + frame.pixels]
            sv1 += a0

            sv4:32 = 0                       // dx
            mem32[stack + frame.dx] = sv4:32
        .cx_lp:
            t0:32 = mem32[stack + frame.rad]
            if sv4:32 >=u t0:32 then
                t0:32 = mem32[stack + frame.dy]
                t0:32 += 1
                mem32[stack + frame.dy] = t0:32
                goto .cy_lp
            end

            // idx = dy * rad + dx
            t1:32 = mem32[stack + frame.dy]
            t1:32 *= t0:32
            t1:32 += sv4:32
            a0 = mem64[stack + frame.mask_tbl]
            a1:32 = mem8[a0 + t1]           // mask_cov
            a0 = mem64[stack + frame.dark_tbl]
            a4:32 = mem8[a0 + t1]           // dark_cov
            a0 = mem64[stack + frame.rim_tbl]
            a2:32 = mem8[a0 + t1]           // rim_cov

            // Fast skip untouched interior corner pixels
            t0:32 = 0
            if a1:32 == 255 then
                t1:32 = a4:32
                t1:32 |= a2:32
                if t1:32 == 0 then
                    t0:32 = 1
                end
            end
            if t0:32 == 0 then
                t1:32 = mem32[stack + frame.is_frost]
                if t1:32 ~= 0 then
                    // Boost corner dark & rim coverage (110->132, 40->60)
                    t0:32 = 307
                    a4:32 *= t0:32
                    a4:32 >>= 8
                    t0:32 = a2:32
                    t0:32 += a2:32
                    a2:32 += t0:32
                    a2:32 >>= 1
                end
                mem32[stack + frame.mask_cov] = a1:32
                mem32[stack + frame.dark_cov] = a4:32
                mem32[stack + frame.rim_cov] = a2:32
                a2:32 >>= 1
                mem32[stack + frame.bot_rim] = a2:32

                // sv5 = mirrored x = w - 1 - dx
                sv5:32 = sv2:32
                sv5:32 -= 1
                sv5:32 -= sv4:32

                // TL: (dx, dy)
                a0:32 = mem32[sv0 + sv4 * 4]
                a1:32 = mem32[stack + frame.mask_cov]
                a2:32 = mem32[stack + frame.rim_cov]
                a3:32 = mem32[stack + frame.dark_cov]
                invoke _paint_apply_corner_px
                mem32[sv0 + sv4 * 4] = res:32

                // TR: (w - 1 - dx, dy)
                a0:32 = mem32[sv0 + sv5 * 4]
                a1:32 = mem32[stack + frame.mask_cov]
                a2:32 = mem32[stack + frame.rim_cov]
                a3:32 = mem32[stack + frame.dark_cov]
                invoke _paint_apply_corner_px
                mem32[sv0 + sv5 * 4] = res:32

                // BL: (dx, h - 1 - dy)
                a0:32 = mem32[sv1 + sv4 * 4]
                a1:32 = mem32[stack + frame.mask_cov]
                a2:32 = mem32[stack + frame.bot_rim]
                a3:32 = mem32[stack + frame.dark_cov]
                invoke _paint_apply_corner_px
                mem32[sv1 + sv4 * 4] = res:32

                // BR: (w - 1 - dx, h - 1 - dy)
                a0:32 = mem32[sv1 + sv5 * 4]
                a1:32 = mem32[stack + frame.mask_cov]
                a2:32 = mem32[stack + frame.bot_rim]
                a3:32 = mem32[stack + frame.dark_cov]
                invoke _paint_apply_corner_px
                mem32[sv1 + sv5 * 4] = res:32
            end

            sv4:32 += 1
            mem32[stack + frame.dx] = sv4:32
            goto .cx_lp

        .square_frame:
            // Clean 1px square outer hairline (0xFF262A38) along all 4 edges
            a0 = mem64[stack + frame.surf]
            a1:32 = 0
            a2:32 = 0
            a3:32 = sv2:32
            a4:32 = 1
            movi @a5, COLOR_FRAME_HAIRLINE
            invoke paint_fill_rect

            a0 = mem64[stack + frame.surf]
            a1:32 = 0
            a2:32 = sv3:32
            a2:32 -= 1
            a3:32 = sv2:32
            a4:32 = 1
            movi @a5, COLOR_FRAME_HAIRLINE
            invoke paint_fill_rect

            a0 = mem64[stack + frame.surf]
            a1:32 = 0
            a2:32 = 0
            a3:32 = 1
            a4:32 = sv3:32
            movi @a5, COLOR_FRAME_HAIRLINE
            invoke paint_fill_rect

            a0 = mem64[stack + frame.surf]
            a1:32 = sv2:32
            a1:32 -= 1
            a2:32 = 0
            a3:32 = 1
            a4:32 = sv3:32
            movi @a5, COLOR_FRAME_HAIRLINE
            invoke paint_fill_rect

        .done:
        end
        ret
    end

// ============================================================================
// 6. paint_dividers(arg0=abi.Surface*, arg1=abi.Rect* divs, arg2=div_count)
// ============================================================================
paint_dividers:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let a4 @ abi.arg4, a5 @ abi.arg5, t0 @ abi.t0, t1 @ abi.t1
        let surf @ abi.s0, divs @ abi.s1, rem @ abi.s2

        frame save abi.lr, abi.s0, abi.s1, abi.s2, align 16
            if a0 == 0 then
                goto .done
            end
            if a1 == 0 then
                goto .done
            end
            if a2:32 <=s 0 then
                goto .done
            end

            surf = a0
            divs = a1
            rem:32 = a2:32
            repeat
                a0 = surf
                a1:32 = mem32[divs + abi.Rect.x]
                a2:32 = mem32[divs + abi.Rect.y]
                a3:32 = mem32[divs + abi.Rect.w]
                a4:32 = mem32[divs + abi.Rect.h]
                movi @a5, COLOR_DIVIDER_GLASS_ARGB
                t0:32 = mem32[surf + abi.Surface.reserved]
                if t0:32 ~= 0 then
                    t1:32 = t0:32
                    t1:32 &= abi.UI_THEME_MASK
                    t1:32 >>= abi.UI_THEME_SHIFT
                    if t1:32 == abi.THEME_LIGHT then
                        movi @a5, 0xFFD8DCE4
                    else
                        movi @a5, 0xFF2D333E
                    end
                end
                invoke paint_fill_rect
                divs += abi.Rect.SIZE
                rem:32 -= 1
            until rem:32 == 0

        .done:
        end
        ret
    end

// ============================================================================
// 7. paint_pane(arg0=abi.Surface*, arg1=screen.Screen*, arg2=abi.Rect* pane_rect,
//               arg3=bg_alpha_u32, arg4=flags_u32, arg5=scale_u32)
// flags_u32 bits 5..6 = style (0=TAHOE, 1=CLASSIC, 2=MINIMAL).
// ============================================================================
paint_pane:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let a4 @ abi.arg4, a5 @ abi.arg5, t0 @ abi.t0, t1 @ abi.t1
        let res @ abi.ret0
        let scr @ abi.s0, row_cells @ abi.s1, cell_ptr @ abi.s2
        let sv3 @ abi.s3, attrs @ abi.s4, fg_tmp @ abi.s5

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, locals(proc_buf: u8[2048], uictx: ui.UiContext, card_r: abi.Rect, clip: abi.Rect, surf: u64, scr_ptr: u64, pane: u64, ttf_p: u64, prefs_p: u64, theme_p: u64, flags: u32, style: u32, has_hdr: u32, p_style: u32, scale: u32, dpi_s: u32, phys_gw: u32, phys_gh: u32, glyph_y_off: u32, cell_w: u32, cell_h: u32, def_bg_rgb: u32, def_fg_rgb: u32, cur_argb: u32, def_bg_argb: u32, do_full: u32, draw_cur: u32, dim_pane: u32, grid_x: i32, grid_y: i32, pane_r: i32, pane_b: i32, row_idx: u32, col_idx: u32, row_y: i32, cell_x: i32, cur_fg: u32, cur_bg: u32, cur_attrs: u32, cur_cp: u32, is_cur_cell: u32), align 16
            if a0 == 0 then
                goto .done
            end
            if a1 == 0 then
                goto .done
            end
            if a2 == 0 then
                goto .done
            end
            t0 = mem64[a0 + abi.Surface.pixels]
            if t0 == 0 then
                goto .done
            end

            t0:32 = mem32[a2 + abi.Rect.w]
            if t0:32 <=s 0 then
                goto .done
            end
            t0:32 = mem32[a2 + abi.Rect.h]
            if t0:32 <=s 0 then
                goto .done
            end

            mem64[stack + frame.surf] = a0
            mem64[stack + frame.scr_ptr] = a1
            mem64[stack + frame.pane] = a2
            mem32[stack + frame.flags] = a4:32
            scr = a1

            // Unpack style (bits 5..6)
            t0:32 = a4:32
            t0:32 >>= PAINT_FLAG_STYLE_SHIFT
            t0:32 &= 3
            if t0:32 >=u abi.STYLE_COUNT then
                t0:32 = 0
            end
            mem32[stack + frame.style] = t0:32

            // Clamp scale to [1, 2]
            if a5:32 <s 1 then
                a5:32 = 1
            end
            if a5:32 >s 2 then
                a5:32 = 2
            end
            mem32[stack + frame.scale] = a5:32
            // Save bg_alpha (a3) cleanly into def_bg_argb temporarily while initializing UiContext
            mem32[stack + frame.def_bg_argb] = a3:32

            // Initialize UiContext (BlitSurface + native-DPI TTF + light/dark tokens)
            a0:32 = mem32[stack + frame.style]
            t1 = mem64[stack + frame.surf]
            a1:32 = mem32[t1 + abi.Surface.reserved]
            invoke _paint_resolve_accent_rgb
            a3:32 = res:32
            addr_stack @a0, frame.uictx
            a1 = mem64[stack + frame.surf]
            a2:32 = mem32[a1 + abi.Surface.reserved]
            a4:32 = mem32[stack + frame.def_bg_argb]
            invoke ui.ui_ctx_init

            t0 = mem64[stack + frame.uictx + ui.UiContext.ttf]
            mem64[stack + frame.ttf_p] = t0
            t1:32 = mem32[stack + frame.uictx + ui.UiContext.dpi]
            mem32[stack + frame.dpi_s] = t1:32

            // Load optional RotomPrefs* and ThemeDesc* from surf->font_atlas->prefs_ptr
            t0 = 0
            mem64[stack + frame.prefs_p] = t0
            mem64[stack + frame.theme_p] = t0
            a0 = mem64[stack + frame.surf]
            a1 = mem64[a0 + abi.Surface.font_atlas]
            if a1 ~= 0 then
                movi @a2, abi.FontAtlas.prefs_ptr
                t0 = mem64[a1 + a2]
                if t0 ~= 0 then
                    mem64[stack + frame.prefs_p] = t0
                    a0:32 = mem32[t0 + abi.RotomPrefs.theme_id]
                    invoke themes.themes_get
                    mem64[stack + frame.theme_p] = res
                end
            end

            t0 = mem64[stack + frame.ttf_p]
            if t0 ~= 0 then
                // Dynamic font_pt (9..20, default 12) & line_height (100..150%, default 120%)
                sv3:32 = 13                         // default logical glyph height dp (12pt -> 13dp)
                attrs:32 = 123                      // default line height %
                a2 = mem64[stack + frame.prefs_p]
                if a2 ~= 0 then
                    t1:32 = mem32[a2 + abi.RotomPrefs.font_pt]
                    if t1:32 >=u 8 then
                        if t1:32 <=u 32 then
                            sv3:32 = t1:32
                            sv3:32 += 1
                        end
                    end
                    t1:32 = mem32[a2 + abi.RotomPrefs.line_height]
                    if t1:32 >=u 95 then
                        if t1:32 <=u 180 then
                            attrs:32 = t1:32
                        end
                    end
                end

                a0:32 = sv3:32
                t1:32 = mem32[stack + frame.dpi_s]
                a0:32 *= t1:32
                a0:32 += 96
                a1:32 = 192
                invoke ui._ui_udiv32
                t0:32 = mem32[stack + frame.scale]
                res:32 *= t0:32
                if res:32 <u 5 then
                    res:32 = 5
                end
                if res:32 >u 32 then
                    res:32 = 32
                end
                mem32[stack + frame.phys_gw] = res:32
                mem32[stack + frame.cell_w] = res:32

                a0:32 = sv3:32
                a1:32 = mem32[stack + frame.dpi_s]
                invoke ui.ui_dp
                t0:32 = mem32[stack + frame.scale]
                res:32 *= t0:32
                if res:32 >u 64 then
                    res:32 = 64
                end
                mem32[stack + frame.phys_gh] = res:32

                // cell_h = (phys_gh * line_height + 50) / 100
                a0:32 = res:32
                a0:32 *= attrs:32
                a0:32 += 50
                a1:32 = 100
                invoke ui._ui_udiv32
                t0:32 = mem32[stack + frame.phys_gh]
                if res:32 <u t0:32 then
                    res:32 = t0:32
                end
                if res:32 >u 64 then
                    res:32 = 64
                end
                mem32[stack + frame.cell_h] = res:32
                res:32 -= t0:32
                res:32 >>= 1
                mem32[stack + frame.glyph_y_off] = res:32
            else
                a5:32 = mem32[stack + frame.scale]
                t0:32 = abi.CELL_W
                t0:32 *= a5:32
                mem32[stack + frame.cell_w] = t0:32
                mem32[stack + frame.phys_gw] = t0:32
                t0:32 = abi.CELL_H
                t0:32 *= a5:32
                mem32[stack + frame.cell_h] = t0:32
                t0:32 = abi.GLYPH_H
                t0:32 *= a5:32
                mem32[stack + frame.phys_gh] = t0:32
                mem32[stack + frame.glyph_y_off] = a5:32
            end

            // Resolve granular pane header visibility (has_hdr) & pane framing style (p_style) from Surface.reserved!
            a2 = mem64[stack + frame.surf]
            t1:32 = mem32[a2 + abi.Surface.reserved]
            t0:32 = t1:32
            t0:32 &= abi.UI_PANE_HDR_MASK
            t0:32 >>= abi.UI_PANE_HDR_SHIFT
            a3:32 = 0
            if t0:32 == abi.PANE_HDR_ALWAYS then
                a3:32 = 1
            elseif t0:32 == abi.PANE_HDR_SPLITS then
                t0:32 = mem32[stack + frame.flags]
                t0:32 &= PAINT_FLAG_MULTI_PANE
                if t0:32 ~= 0 then
                    a3:32 = 1
                end
            end
            mem32[stack + frame.has_hdr] = a3:32

            t0:32 = t1:32
            t0:32 &= abi.UI_PANE_STYLE_MASK
            t0:32 >>= abi.UI_PANE_STYLE_SHIFT
            if t0:32 == abi.PANE_STYLE_AUTO then
                t0:32 = abi.PANE_STYLE_FLUSH
            end
            mem32[stack + frame.p_style] = t0:32

            // Compute card_r (pane inset by 0dp Flush / 4dp Cards / 6dp Gapped) + grid padding & clip
            a0:32 = 0
            if t0:32 == abi.PANE_STYLE_CARDS then
                a0:32 = 4
            elseif t0:32 == abi.PANE_STYLE_GAPPED then
                a0:32 = 6
            end
            if a0:32 ~= 0 then
                a1:32 = mem32[stack + frame.dpi_s]
                invoke ui.ui_dp
                sv3:32 = res:32                     // inset_px
            else
                sv3:32 = 0
            end
            a2 = mem64[stack + frame.pane]
            t0:32 = mem32[a2 + abi.Rect.x]
            t0:32 += sv3:32
            mem32[stack + frame.card_r + abi.Rect.x] = t0:32
            t0:32 = mem32[a2 + abi.Rect.y]
            t0:32 += sv3:32
            mem32[stack + frame.card_r + abi.Rect.y] = t0:32
            t0:32 = mem32[a2 + abi.Rect.w]
            t0:32 -= sv3:32
            t0:32 -= sv3:32
            mem32[stack + frame.card_r + abi.Rect.w] = t0:32
            t0:32 = mem32[a2 + abi.Rect.h]
            t0:32 -= sv3:32
            t0:32 -= sv3:32
            mem32[stack + frame.card_r + abi.Rect.h] = t0:32

            a0:32 = abi.PANE_PAD_X
            t1 = mem64[stack + frame.prefs_p]
            if t1 ~= 0 then
                t0:32 = mem32[t1 + abi.RotomPrefs.pad_x]
                if t0:32 <=u 32 then
                    a0:32 = t0:32
                end
            end
            a1:32 = mem32[stack + frame.dpi_s]
            invoke ui.ui_dp
            a3:32 = res:32                          // side pad

            t0:32 = mem32[stack + frame.has_hdr]
            if t0:32 ~= 0 then
                a0:32 = 34                          // 28dp pane header + 6dp breathing room
            else
                a0:32 = abi.PANE_PAD_Y
                t1 = mem64[stack + frame.prefs_p]
                if t1 ~= 0 then
                    t0:32 = mem32[t1 + abi.RotomPrefs.pad_y]
                    if t0:32 <=u 28 then
                        a0:32 = t0:32
                    end
                end
            end
            a1:32 = mem32[stack + frame.dpi_s]
            invoke ui.ui_dp
            a4:32 = res:32                          // top pad

            t0:32 = mem32[stack + frame.p_style]
            if t0:32 ~= abi.PANE_STYLE_FLUSH then
                a0:32 = 8
                a1:32 = mem32[stack + frame.dpi_s]
                invoke ui.ui_dp
                sv3:32 = res:32                     // bottom pad inside rounded card
            else
                sv3:32 = 0
            end

            t0:32 = mem32[stack + frame.card_r + abi.Rect.x]
            t1:32 = t0:32
            t1:32 += a3:32
            mem32[stack + frame.grid_x] = t1:32
            t1:32 = mem32[stack + frame.p_style]
            if t1:32 ~= abi.PANE_STYLE_FLUSH then
                t1:32 = mem32[stack + frame.grid_x]
                mem32[stack + frame.clip + abi.Rect.x] = t1:32
                t1:32 = mem32[stack + frame.card_r + abi.Rect.w]
                t0:32 += t1:32
                t0:32 -= a3:32
                mem32[stack + frame.pane_r] = t0:32
                t1:32 = mem32[stack + frame.clip + abi.Rect.x]
                t0:32 -= t1:32
                if t0:32 <s 0 then
                    t0:32 = 0
                end
                mem32[stack + frame.clip + abi.Rect.w] = t0:32
            else
                mem32[stack + frame.clip + abi.Rect.x] = t0:32
                t1:32 = mem32[stack + frame.card_r + abi.Rect.w]
                mem32[stack + frame.clip + abi.Rect.w] = t1:32
                t0:32 += t1:32
                mem32[stack + frame.pane_r] = t0:32
            end

            t0:32 = mem32[stack + frame.card_r + abi.Rect.y]
            t1:32 = t0:32
            t1:32 += a4:32
            mem32[stack + frame.grid_y] = t1:32
            t1:32 = mem32[stack + frame.has_hdr]
            if t1:32 ~= 0 then
                t1:32 = mem32[stack + frame.grid_y]
                mem32[stack + frame.clip + abi.Rect.y] = t1:32
                t1:32 = mem32[stack + frame.card_r + abi.Rect.h]
                t0:32 += t1:32
                t0:32 -= sv3:32
                mem32[stack + frame.pane_b] = t0:32
                t1:32 = mem32[stack + frame.clip + abi.Rect.y]
                t0:32 -= t1:32
                if t0:32 <s 0 then
                    t0:32 = 0
                end
                mem32[stack + frame.clip + abi.Rect.h] = t0:32
            else
                mem32[stack + frame.clip + abi.Rect.y] = t0:32
                t1:32 = mem32[stack + frame.card_r + abi.Rect.h]
                t0:32 += t1:32
                t0:32 -= sv3:32
                mem32[stack + frame.pane_b] = t0:32
                t1:32 = mem32[stack + frame.clip + abi.Rect.y]
                t0:32 -= t1:32
                if t0:32 <s 0 then
                    t0:32 = 0
                end
                mem32[stack + frame.clip + abi.Rect.h] = t0:32
            end

            // Clip uictx.blit to outer pane bounds while drawing card & header
            addr_stack @a0, frame.uictx
            a2 = mem64[stack + frame.pane]
            a1:32 = mem32[a2 + abi.Rect.x]
            a3:32 = mem32[a2 + abi.Rect.w]
            a3:32 += a1:32
            a4:32 = mem32[a2 + abi.Rect.y]
            t0:32 = mem32[a2 + abi.Rect.h]
            t0:32 += a4:32
            a2:32 = a4:32
            a4:32 = t0:32
            invoke blit.blit_set_clip

            // Restore a3 = bg_alpha, a4 = flags for palette section below
            a3:32 = mem32[stack + frame.def_bg_argb]
            a4:32 = mem32[stack + frame.flags]

            // dim_pane = (!active_pane) && multi_pane
            t0:32 = 0
            t1:32 = a4:32
            t1:32 &= PAINT_FLAG_ACTIVE_PANE
            if t1:32 == 0 then
                t1:32 = a4:32
                t1:32 &= PAINT_FLAG_MULTI_PANE
                if t1:32 ~= 0 then
                    t0:32 = 1
                end
            end
            mem32[stack + frame.dim_pane] = t0:32

            // Style & theme-specific default BG, FG & cursor palette
            a0:32 = mem32[stack + frame.style]
            t1 = mem64[stack + frame.surf]
            a1:32 = mem32[t1 + abi.Surface.reserved]
            invoke _paint_resolve_bg_rgb
            a0:32 = res:32

            t1:32 = mem32[stack + frame.style]
            if t1:32 == abi.STYLE_CLASSIC then
                mem32[stack + frame.def_bg_rgb] = a0:32
                movi @t1, COLOR_FG_CLASSIC
                mem32[stack + frame.def_fg_rgb] = t1:32
                movi @t1, COLOR_CURSOR_CLASSIC
                mem32[stack + frame.cur_argb] = t1:32
            elseif t1:32 == abi.STYLE_MAVERICKS then
                mem32[stack + frame.def_bg_rgb] = a0:32
                movi @t1, COLOR_FG_MAVERICKS
                mem32[stack + frame.def_fg_rgb] = t1:32
                t1:32 = mem32[stack + frame.uictx + ui.UiContext.accent]
                t1:32 |= 0xFF000000
                mem32[stack + frame.cur_argb] = t1:32
            elseif t1:32 == abi.STYLE_MINIMAL then
                mem32[stack + frame.def_bg_rgb] = a0:32
                movi @t1, COLOR_FG_MINIMAL
                mem32[stack + frame.def_fg_rgb] = t1:32
                movi @t1, COLOR_CURSOR_ARGB
                mem32[stack + frame.cur_argb] = t1:32
            else
                t0:32 = mem32[stack + frame.dim_pane]
                if t0:32 ~= 0 then
                    t1 = mem64[stack + frame.surf]
                    t1:32 = mem32[t1 + abi.Surface.reserved]
                    t1:32 &= abi.UI_THEME_MASK
                    if t1:32 == 0 then
                        movi @a0, 0x00121319
                    end
                end
                mem32[stack + frame.def_bg_rgb] = a0:32
                movi @t1, COLOR_FG_TAHOE
                mem32[stack + frame.def_fg_rgb] = t1:32
                movi @t1, COLOR_CURSOR_ARGB
                mem32[stack + frame.cur_argb] = t1:32
            end

            // Rex / Mavericks Light theme override (crisp white card + deep ink text)
            t1:32 = mem32[stack + frame.uictx + ui.UiContext.is_light]
            if t1:32 ~= 0 then
                movi @a0, COLOR_BG_LIGHT
                mem32[stack + frame.def_bg_rgb] = a0:32
                movi @t1, COLOR_FG_LIGHT
                mem32[stack + frame.def_fg_rgb] = t1:32
                t1:32 = mem32[stack + frame.uictx + ui.UiContext.accent]
                t1:32 |= 0xFF000000
                mem32[stack + frame.cur_argb] = t1:32
            end

            // Apply selected built-in ThemeDesc palette (12 Rex-style themes) when RotomPrefs is bound!
            t0 = mem64[stack + frame.theme_p]
            if t0 ~= 0 then
                a0:32 = mem32[t0 + themes.ThemeDesc.bg]
                mem32[stack + frame.def_bg_rgb] = a0:32
                t1:32 = mem32[t0 + themes.ThemeDesc.fg]
                mem32[stack + frame.def_fg_rgb] = t1:32
                t1:32 = mem32[t0 + themes.ThemeDesc.cursor]
                t1:32 |= 0xFF000000
                mem32[stack + frame.cur_argb] = t1:32
            end

            // Apply user-typed custom hex overrides (PREF_CUSTOM_BG / FG / CUR)
            t0 = mem64[stack + frame.prefs_p]
            if t0 ~= 0 then
                t1:32 = mem32[t0 + abi.RotomPrefs.flags]
                a1:32 = t1:32
                a1:32 &= abi.PREF_CUSTOM_BG
                if a1:32 ~= 0 then
                    a0:32 = mem32[t0 + abi.RotomPrefs.custom_bg]
                    mem32[stack + frame.def_bg_rgb] = a0:32
                end
                a1:32 = t1:32
                a1:32 &= abi.PREF_CUSTOM_FG
                if a1:32 ~= 0 then
                    a1:32 = mem32[t0 + abi.RotomPrefs.custom_fg]
                    mem32[stack + frame.def_fg_rgb] = a1:32
                end
                a1:32 = t1:32
                a1:32 &= abi.PREF_CUSTOM_CUR
                if a1:32 ~= 0 then
                    a1:32 = mem32[t0 + abi.RotomPrefs.custom_cur]
                    a1:32 |= 0xFF000000
                    mem32[stack + frame.cur_argb] = a1:32
                end
            end

            // Respect RotomPrefs.inactive_dim == 0 -> keep unfocused split panes full brightness
            t0 = mem64[stack + frame.prefs_p]
            if t0 ~= 0 then
                t1:32 = mem32[t0 + abi.RotomPrefs.inactive_dim]
                if t1:32 == 0 then
                    mem32[stack + frame.dim_pane] = t1:32
                end
            end

            a1:32 = a3:32                   // bg_alpha
            invoke paint_premul_rgb
            mem32[stack + frame.def_bg_argb] = res:32

            // When p_style == CARDS, ui_round_card composites border (alpha 22/16) over gutter,
            // then card_raw_argb (at bg_alpha) over that! Compute that exact 2-step composite so
            // incremental do_full==0 prompt redraws match the card interior BIT-FOR-BIT!
            t0:32 = mem32[stack + frame.p_style]
            if t0:32 == abi.PANE_STYLE_CARDS then
                t1:32 = mem32[stack + frame.uictx + ui.UiContext.is_light]
                if t1:32 ~= 0 then
                    movi @a0, ui.UI_LITE_GUTTER
                else
                    movi @a0, ui.UI_DARK_GUTTER
                end
                a1:32 = mem32[stack + frame.uictx + ui.UiContext.bg_alpha]
                invoke paint_premul_rgb
                a0:32 = res:32                              // gutter_argb
                t1:32 = mem32[stack + frame.uictx + ui.UiContext.is_light]
                if t1:32 ~= 0 then
                    a1:32 = 0x00000000
                    a2:32 = 16
                else
                    movi @a1, 0x00FFFFFF
                    a2:32 = 22
                end
                invoke _paint_blend_over                    // border over gutter
                a0:32 = res:32
                a1:32 = mem32[stack + frame.def_bg_rgb]
                a2:32 = mem32[stack + frame.uictx + ui.UiContext.bg_alpha]
                invoke _paint_blend_over                    // card over (border over gutter)
                mem32[stack + frame.def_bg_argb] = res:32
            end

            // do_full = (flags & FORCE_FULL) || (scr.full_dirty != 0)
            t0:32 = 0
            t1:32 = mem32[stack + frame.flags]
            t1:32 &= PAINT_FLAG_FORCE_FULL
            if t1:32 ~= 0 then
                t0:32 = 1
            else
                t1:32 = mem32[scr + screen.Screen.full_dirty]
                if t1:32 ~= 0 then
                    t0:32 = 1
                end
            end
            mem32[stack + frame.do_full] = t0:32

            // draw_cur = active_pane && cursor_blink && scroll_offset==0 && cursor_visible
            t0:32 = 0
            t1:32 = mem32[stack + frame.flags]
            a0:32 = t1:32
            a0:32 &= PAINT_FLAG_ACTIVE_PANE
            if a0:32 ~= 0 then
                a0:32 = t1:32
                a0:32 &= PAINT_FLAG_CURSOR_BLINK
                if a0:32 ~= 0 then
                    a0:32 = mem32[scr + screen.Screen.scroll_offset]
                    if a0:32 == 0 then
                        a0:32 = mem32[scr + screen.Screen.modes]
                        a0:32 &= screen.SCREEN_MODE_CURSOR_VISIBLE
                        if a0:32 ~= 0 then
                            t0:32 = 1
                        end
                    end
                end
            end
            mem32[stack + frame.draw_cur] = t0:32

            // If full repaint, clear entire pane rect (Flush, Cards, or Gapped) + optional 28dp pane header!
            t0:32 = mem32[stack + frame.do_full]
            if t0:32 ~= 0 then
                t1:32 = mem32[stack + frame.p_style]
                if t1:32 == abi.PANE_STYLE_CARDS then
                    // 1. Floating backdrop gutter (#1A1B21 dark / #ECEBF1 light)
                    t1:32 = mem32[stack + frame.uictx + ui.UiContext.is_light]
                    if t1:32 ~= 0 then
                        movi @a0, ui.UI_LITE_GUTTER
                    else
                        movi @a0, ui.UI_DARK_GUTTER
                    end
                    a1:32 = mem32[stack + frame.uictx + ui.UiContext.bg_alpha]
                    invoke paint_premul_rgb
                    a5:32 = res:32
                    a0 = mem64[stack + frame.surf]
                    t1 = mem64[stack + frame.pane]
                    a1:32 = mem32[t1 + abi.Rect.x]
                    a2:32 = mem32[t1 + abi.Rect.y]
                    a3:32 = mem32[t1 + abi.Rect.w]
                    a4:32 = mem32[t1 + abi.Rect.h]
                    invoke paint_fill_rect

                    // 2. 10dp AA rounded floating pane card
                    a0:32 = mem32[stack + frame.def_bg_rgb]
                    a1:32 = mem32[stack + frame.uictx + ui.UiContext.bg_alpha]
                    invoke paint_premul_rgb
                    sv3:32 = res:32

                    t1:32 = mem32[stack + frame.uictx + ui.UiContext.is_light]
                    if t1:32 ~= 0 then
                        movi @a0, 0x00000000
                        a1:32 = 16
                    else
                        movi @a0, 0x00FFFFFF
                        a1:32 = 22
                    end
                    invoke blit.premul_rgb
                    mem32[stack + frame.row_y] = res:32     // border_premul

                    a0:32 = 10
                    a1:32 = mem32[stack + frame.dpi_s]
                    invoke ui.ui_dp
                    a2:32 = res:32
                    addr_stack @a0, frame.uictx
                    addr_stack @a1, frame.card_r
                    a3:32 = sv3:32
                    a4:32 = mem32[stack + frame.row_y]
                    a5:32 = 0
                    invoke ui.ui_round_card
                elseif t1:32 == abi.PANE_STYLE_GAPPED then
                    // Soft inset gapped panes: subtle gutter backdrop + 6dp borderless rounded surface
                    t1:32 = mem32[stack + frame.uictx + ui.UiContext.is_light]
                    if t1:32 ~= 0 then
                        movi @a0, ui.UI_LITE_GUTTER
                    else
                        movi @a0, 0x000D0E13
                    end
                    a1:32 = mem32[stack + frame.uictx + ui.UiContext.bg_alpha]
                    invoke paint_premul_rgb
                    a5:32 = res:32
                    a0 = mem64[stack + frame.surf]
                    t1 = mem64[stack + frame.pane]
                    a1:32 = mem32[t1 + abi.Rect.x]
                    a2:32 = mem32[t1 + abi.Rect.y]
                    a3:32 = mem32[t1 + abi.Rect.w]
                    a4:32 = mem32[t1 + abi.Rect.h]
                    invoke paint_fill_rect

                    a0:32 = 6
                    a1:32 = mem32[stack + frame.dpi_s]
                    invoke ui.ui_dp
                    a4:32 = res:32
                    addr_stack @a0, frame.uictx
                    a1:32 = mem32[stack + frame.card_r + abi.Rect.x]
                    a2:32 = mem32[stack + frame.card_r + abi.Rect.y]
                    a3:32 = mem32[stack + frame.card_r + abi.Rect.h]
                    a3:32 <<= 16
                    t0:32 = mem32[stack + frame.card_r + abi.Rect.w]
                    a3:32 |= t0:32
                    a5:32 = mem32[stack + frame.def_bg_argb]
                    invoke blit.fill_round_rect_aa
                else
                    // PANE_STYLE_FLUSH: edge-to-edge pane fill
                    a0 = mem64[stack + frame.surf]
                    t1 = mem64[stack + frame.pane]
                    a1:32 = mem32[t1 + abi.Rect.x]
                    a2:32 = mem32[t1 + abi.Rect.y]
                    a3:32 = mem32[t1 + abi.Rect.w]
                    a4:32 = mem32[t1 + abi.Rect.h]
                    a5:32 = mem32[stack + frame.def_bg_argb]
                    invoke paint_fill_rect

                    // elementary OS soft 3px top drop-shadow under unified headerbar
                    t0:32 = mem32[stack + frame.has_hdr]
                    if t0:32 == 0 then
                        a0 = mem64[stack + frame.surf]
                        t1 = mem64[stack + frame.pane]
                        a1:32 = mem32[t1 + abi.Rect.x]
                        a2:32 = mem32[t1 + abi.Rect.y]
                        a3:32 = mem32[t1 + abi.Rect.w]
                        a4:32 = 1
                        movi @a5, (38 << 24) | 0x00000000
                        invoke _paint_blend_color_rect
                        a0 = mem64[stack + frame.surf]
                        t1 = mem64[stack + frame.pane]
                        a1:32 = mem32[t1 + abi.Rect.x]
                        a2:32 = mem32[t1 + abi.Rect.y]
                        a2:32 += 1
                        a3:32 = mem32[t1 + abi.Rect.w]
                        a4:32 = 1
                        movi @a5, (18 << 24) | 0x00000000
                        invoke _paint_blend_color_rect
                        a0 = mem64[stack + frame.surf]
                        t1 = mem64[stack + frame.pane]
                        a1:32 = mem32[t1 + abi.Rect.x]
                        a2:32 = mem32[t1 + abi.Rect.y]
                        a2:32 += 2
                        a3:32 = mem32[t1 + abi.Rect.w]
                        a4:32 = 1
                        movi @a5, (6 << 24) | 0x00000000
                        invoke _paint_blend_color_rect
                    end
                end

                // Optional 28dp Pane Header Bar: [13dp app badge] + [title] + [4 native SVG action icons]
                t1:32 = mem32[stack + frame.has_hdr]
                if t1:32 ~= 0 then
                    // In FLUSH mode, draw a whisper-subtle 1px separator hairline under the 28dp pane header
                    t0:32 = mem32[stack + frame.p_style]
                    if t0:32 == abi.PANE_STYLE_FLUSH then
                        a0:32 = 28
                        a1:32 = mem32[stack + frame.dpi_s]
                        invoke ui.ui_dp
                        sv3:32 = mem32[stack + frame.card_r + abi.Rect.y]
                        sv3:32 += res:32
                        t1:32 = mem32[stack + frame.uictx + ui.UiContext.is_light]
                        if t1:32 ~= 0 then
                            movi @a5, (14 << 24) | 0x00000000
                        else
                            movi @a5, (16 << 24) | 0x00FFFFFF
                        end
                        a0 = mem64[stack + frame.surf]
                        a1:32 = mem32[stack + frame.card_r + abi.Rect.x]
                        a2:32 = sv3:32
                        a3:32 = mem32[stack + frame.card_r + abi.Rect.w]
                        a4:32 = 1
                        invoke _paint_blend_color_rect
                    end

                    a0:32 = 13
                    a1:32 = mem32[stack + frame.dpi_s]
                    invoke ui.ui_dp
                    sv3:32 = res:32                     // badge_sz

                    a0:32 = 9
                    a1:32 = mem32[stack + frame.dpi_s]
                    invoke ui.ui_dp
                    t0:32 = mem32[stack + frame.card_r + abi.Rect.y]
                    t0:32 += res:32
                    mem32[stack + frame.row_y] = t0:32  // badge_y

                    a0:32 = 12
                    a1:32 = mem32[stack + frame.dpi_s]
                    invoke ui.ui_dp
                    a1:32 = mem32[stack + frame.card_r + abi.Rect.x]
                    a1:32 += res:32                     // badge_x
                    a2:32 = mem32[stack + frame.row_y]  // badge_y

                    t0:32 = mem32[stack + frame.flags]
                    t0:32 &= PAINT_FLAG_ACTIVE_PANE
                    if t0:32 ~= 0 then
                        a4:32 = mem32[stack + frame.uictx + ui.UiContext.accent]
                    else
                        movi @a4, 0x004B9A68            // Secondary pane emerald badge
                    end
                    a3:32 = sv3:32
                    addr_stack @a0, frame.uictx
                    invoke ui.ui_app_badge

                    // Pane title from Screen.title (or "Terminal" fallback) strictly clipped before right action icons!
                    a0:32 = 31
                    a1:32 = mem32[stack + frame.dpi_s]
                    invoke ui.ui_dp
                    sv3:32 = mem32[stack + frame.card_r + abi.Rect.x]
                    sv3:32 += res:32                    // title_x

                    a0:32 = 8
                    a1:32 = mem32[stack + frame.dpi_s]
                    invoke ui.ui_dp
                    t0:32 = mem32[stack + frame.card_r + abi.Rect.y]
                    t0:32 += res:32
                    mem32[stack + frame.row_y] = t0:32  // title_y

                    a0:32 = 128
                    a1:32 = mem32[stack + frame.dpi_s]
                    invoke ui.ui_dp
                    t0:32 = mem32[stack + frame.card_r + abi.Rect.w]
                    t0:32 -= res:32
                    if t0:32 <s 16 then
                        t0:32 = 16
                    end
                    a4:32 = t0:32
                    a4:32 <<= 16

                    t1:32 = mem32[scr + screen.Screen.title_len]
                    if t1:32 ~= 0 then
                        if t1:32 >u 80 then
                            t1:32 = 80
                        end
                        a3 = scr
                        a3 += screen.Screen.title
                    else
                        addr.near @a3, s_pane_def_title
                        t1:32 = 8
                    end
                    a4:32 |= t1:32
                    a1:32 = sv3:32
                    a2:32 = mem32[stack + frame.row_y]
                    a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_pri]
                    t0:32 = mem32[stack + frame.dim_pane]
                    if t0:32 ~= 0 then
                        a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_sec]
                    end
                    addr_stack @a0, frame.uictx
                    invoke ui.ui_text_clipped

                    // Right-aligned 4 sleek native SVG pane action icons (split-v, split-h, zoom/unzoom, close)
                    a0:32 = 16
                    a1:32 = mem32[stack + frame.dpi_s]
                    invoke ui.ui_dp
                    sv3:32 = mem32[stack + frame.card_r + abi.Rect.x]
                    t0:32 = mem32[stack + frame.card_r + abi.Rect.w]
                    sv3:32 += t0:32
                    sv3:32 -= res:32                    // right_x

                    a0:32 = 15
                    a1:32 = mem32[stack + frame.dpi_s]
                    invoke ui.ui_dp
                    a2:32 = mem32[stack + frame.card_r + abi.Rect.y]
                    a2:32 += res:32                     // mid_y

                    a1:32 = sv3:32
                    a3:32 = mem32[stack + frame.uictx + ui.UiContext.fg_sec]
                    t0:32 = mem32[stack + frame.flags]
                    t0:32 >>= PAINT_FLAG_HOV_ACT_SHIFT
                    t0:32 &= 0x0F                       // bits 0..2 = hov_act (0..4), bit 3 = zoomed
                    t0:32 <<= 24
                    a3:32 |= t0:32
                    addr_stack @a0, frame.uictx
                    invoke ui.ui_pane_actions
                end
            end

            // Tighten uictx.blit clip to strict inner terminal content bounds (protects rounded card corners!)
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.clip + abi.Rect.x]
            a2:32 = mem32[stack + frame.clip + abi.Rect.y]
            a3:32 = mem32[stack + frame.pane_r]
            a4:32 = mem32[stack + frame.pane_b]
            invoke blit.blit_set_clip

            t0:32 = 0
            mem32[stack + frame.row_idx] = t0:32

        .row_lp:
            t0:32 = mem32[stack + frame.row_idx]
            t1:32 = mem32[scr + screen.Screen.rows]
            if t0:32 >=u t1:32 then
                goto .after_rows
            end

            // row_y = grid_y + row_idx * cell_h
            t1:32 = mem32[stack + frame.cell_h]
            t1:32 *= t0:32
            a0:32 = mem32[stack + frame.grid_y]
            t1:32 += a0:32
            a0:32 = mem32[stack + frame.pane_b]
            if t1:32 >=s a0:32 then
                goto .after_rows
            end
            mem32[stack + frame.row_y] = t1:32

            // Skip clean row unless do_full != 0
            t1:32 = mem32[stack + frame.do_full]
            if t1:32 == 0 then
                a0 = scr
                a0 += screen.Screen.dirty_rows
                t1:32 = mem8[a0 + t0]
                if t1:32 == 0 then
                    goto .next_row
                end
            end

            a0 = scr
            a1:32 = t0:32
            invoke screen.screen_row_ptr
            row_cells = res

            t0:32 = 0
            mem32[stack + frame.col_idx] = t0:32

        .col_lp:
            t0:32 = mem32[stack + frame.col_idx]
            t1:32 = mem32[scr + screen.Screen.cols]
            if t0:32 >=u t1:32 then
                goto .next_row
            end

            // cell_x = grid_x + col_idx * cell_w
            t1:32 = mem32[stack + frame.cell_w]
            t1:32 *= t0:32
            a0:32 = mem32[stack + frame.grid_x]
            t1:32 += a0:32
            a0:32 = mem32[stack + frame.pane_r]
            if t1:32 >=s a0:32 then
                goto .next_row
            end
            mem32[stack + frame.cell_x] = t1:32

            // cell_ptr = &row_cells[col_idx]
            t1 = t0
            t1 <<= 4
            cell_ptr = row_cells
            cell_ptr += t1

            t0:32 = mem32[cell_ptr + abi.Cell.cp]
            mem32[stack + frame.cur_cp] = t0:32
            attrs:32 = mem16[cell_ptr + abi.Cell.attrs]
            mem32[stack + frame.cur_attrs] = attrs:32

            // Check if cursor is on this cell
            fg_tmp:32 = 0
            t0:32 = mem32[stack + frame.draw_cur]
            if t0:32 ~= 0 then
                t0:32 = mem32[stack + frame.row_idx]
                t1:32 = mem32[scr + screen.Screen.cur_row]
                if t0:32 == t1:32 then
                    t0:32 = mem32[stack + frame.col_idx]
                    t1:32 = mem32[scr + screen.Screen.cur_col]
                    if t0:32 == t1:32 then
                        fg_tmp:32 = 1
                    end
                end
            end
            mem32[stack + frame.is_cur_cell] = fg_tmp:32

            // Focused block cursor overrides fg/bg (honors UI_CURSOR_* override in Surface.reserved)
            t0:32 = 0
            if fg_tmp:32 ~= 0 then
                t1:32 = mem32[stack + frame.flags]
                t1:32 &= PAINT_FLAG_WIN_FOCUSED
                if t1:32 ~= 0 then
                    t1:32 = mem8[scr + screen.Screen.cursor_style]
                    a0 = mem64[stack + frame.surf]
                    a0:32 = mem32[a0 + abi.Surface.reserved]
                    a0:32 &= abi.UI_CURSOR_MASK
                    a0:32 >>= abi.UI_CURSOR_SHIFT
                    if a0:32 ~= 0 then
                        t1:32 = a0:32
                        t1:32 -= 1
                    else
                        a0 = mem64[stack + frame.prefs_p]
                        if a0 ~= 0 then
                            a0:32 = mem32[a0 + abi.RotomPrefs.flags]
                            a0:32 &= abi.PREF_FORCE_CUR
                            if a0:32 ~= 0 then
                                t1:32 = abi.CURSOR_BLOCK
                            end
                        end
                    end
                    if t1:32 == abi.CURSOR_BLOCK then
                        t0:32 = 1
                    end
                end
            end

            if t0:32 ~= 0 then
                t1:32 = mem32[stack + frame.cur_argb]
                mem32[stack + frame.cur_bg] = t1:32
                t1:32 = mem32[stack + frame.def_bg_rgb]
                mem32[stack + frame.cur_fg] = t1:32
            else
                // is_bold in sv3
                sv3:32 = attrs:32
                sv3:32 &= abi.ATTR_BOLD
                if sv3:32 ~= 0 then
                    sv3:32 = 1
                end

                t0:32 = attrs:32
                t0:32 &= abi.ATTR_INVERSE
                if t0:32 == 0 then
                    // Normal (non-inverse)
                    a0:32 = mem32[cell_ptr + abi.Cell.fg]
                    movi @t1, abi.COLOR_DEFAULT
                    if a0:32 == t1:32 then
                        fg_tmp:32 = mem32[stack + frame.def_fg_rgb]
                    else
                        t0 = mem64[stack + frame.theme_p]
                        if t0 ~= 0 then
                            t1:32 = a0:32
                            t1:32 >>= 24
                            if t1:32 == 1 then
                                t1:32 = a0:32
                                t1:32 &= 0xFF
                                if t1:32 <u 8 then
                                    if sv3:32 ~= 0 then
                                        t1:32 += 8
                                    end
                                end
                                if t1:32 <u 16 then
                                    t1 <<= 2
                                    t0 += themes.ThemeDesc.ansi
                                    fg_tmp:32 = mem32[t0 + t1]
                                    goto .fg_resolved
                                end
                            end
                        end
                        a1:32 = 1
                        a2:32 = sv3:32
                        invoke paint_resolve_color
                        fg_tmp:32 = res:32
                    .fg_resolved:
                    end

                    a0:32 = mem32[cell_ptr + abi.Cell.bg]
                    movi @t1, abi.COLOR_DEFAULT
                    if a0:32 == t1:32 then
                        res:32 = mem32[stack + frame.def_bg_argb]
                    else
                        t0 = mem64[stack + frame.theme_p]
                        if t0 ~= 0 then
                            t1:32 = a0:32
                            t1:32 >>= 24
                            if t1:32 == 1 then
                                t1:32 = a0:32
                                t1:32 &= 0xFF
                                if t1:32 <u 16 then
                                    t1 <<= 2
                                    t0 += themes.ThemeDesc.ansi
                                    res:32 = mem32[t0 + t1]
                                    res:32 |= 0xFF000000
                                    goto .bg_resolved
                                end
                            end
                        end
                        a1:32 = 0
                        a2:32 = 0
                        invoke paint_resolve_color
                        res:32 |= 0xFF000000
                    .bg_resolved:
                    end
                else
                    // Inverse: fg from cell.bg, bg from cell.fg (opaque)
                    a0:32 = mem32[cell_ptr + abi.Cell.bg]
                    movi @t1, abi.COLOR_DEFAULT
                    if a0:32 == t1:32 then
                        fg_tmp:32 = mem32[stack + frame.def_bg_rgb]
                    else
                        a1:32 = 0
                        a2:32 = 0
                        invoke paint_resolve_color
                        fg_tmp:32 = res:32
                    end

                    a0:32 = mem32[cell_ptr + abi.Cell.fg]
                    movi @t1, abi.COLOR_DEFAULT
                    if a0:32 == t1:32 then
                        res:32 = mem32[stack + frame.def_fg_rgb]
                        res:32 |= 0xFF000000
                    else
                        a1:32 = 1
                        a2:32 = sv3:32
                        invoke paint_resolve_color
                        res:32 |= 0xFF000000
                    end
                end

                mem32[stack + frame.cur_bg] = res:32

                // Apply Rex Improve Text Contrast boost when PREF_CONTRAST is enabled
                t0 = mem64[stack + frame.prefs_p]
                if t0 ~= 0 then
                    t1:32 = mem32[t0 + abi.RotomPrefs.flags]
                    t1:32 &= abi.PREF_CONTRAST
                    if t1:32 ~= 0 then
                        a0:32 = fg_tmp:32
                        a1:32 = mem32[stack + frame.cur_bg]
                        t0:32 = mem32[stack + frame.def_bg_argb]
                        if a1:32 == t0:32 then
                            a1:32 = mem32[stack + frame.def_bg_rgb]
                        else
                            a1:32 &= 0x00FFFFFF
                        end
                        invoke themes.themes_contrast_boost
                        fg_tmp:32 = res:32
                    end
                end

                // Apply ATTR_DIM or inactive-pane dimming to fg_tmp
                t0:32 = attrs:32
                t0:32 &= abi.ATTR_DIM
                t1:32 = mem32[stack + frame.dim_pane]
                t0:32 |= t1:32
                if t0:32 ~= 0 then
                    a0:32 = fg_tmp:32
                    invoke _paint_dim_rgb
                    fg_tmp:32 = res:32
                    // Stronger inactive dim when prefs.inactive_dim >= 30
                    t0 = mem64[stack + frame.prefs_p]
                    if t0 ~= 0 then
                        t1:32 = mem32[stack + frame.dim_pane]
                        if t1:32 ~= 0 then
                            t1:32 = mem32[t0 + abi.RotomPrefs.inactive_dim]
                            if t1:32 >=u 30 then
                                a0:32 = fg_tmp:32
                                invoke _paint_dim_rgb
                                fg_tmp:32 = res:32
                            end
                        end
                    end
                end
                mem32[stack + frame.cur_fg] = fg_tmp:32
            end

            // Clipped cell background fill (skip redundant default-bg fills when card already cleared!)
            t0:32 = mem32[stack + frame.do_full]
            if t0:32 ~= 0 then
                a5:32 = mem32[stack + frame.cur_bg]
                t1:32 = mem32[stack + frame.def_bg_argb]
                if a5:32 == t1:32 then
                    goto .after_cell_bg
                end
            end
            a3:32 = mem32[stack + frame.pane_r]
            t0:32 = mem32[stack + frame.cell_x]
            a3:32 -= t0:32
            t1:32 = mem32[stack + frame.cell_w]
            if a3:32 >s t1:32 then
                a3:32 = t1:32
            end
            a4:32 = mem32[stack + frame.pane_b]
            t0:32 = mem32[stack + frame.row_y]
            a4:32 -= t0:32
            t1:32 = mem32[stack + frame.cell_h]
            if a4:32 >s t1:32 then
                a4:32 = t1:32
            end
            a0 = mem64[stack + frame.surf]
            a1:32 = mem32[stack + frame.cell_x]
            a2:32 = mem32[stack + frame.row_y]
            a5:32 = mem32[stack + frame.cur_bg]
            invoke paint_fill_rect
        .after_cell_bg:

            // Draw glyph unless ATTR_HIDDEN or blank or continuation cell (width==0)
            t0:32 = attrs:32
            t0:32 &= abi.ATTR_HIDDEN
            if t0:32 == 0 then
                t0:32 = mem8[cell_ptr + abi.Cell.width]
                if t0:32 ~= 0 then
                    a0:32 = mem32[stack + frame.cur_cp]
                    if a0:32 ~= 0 then
                        if a0:32 ~= ' ' then
                            t1 = mem64[stack + frame.ttf_p]
                            if t1 ~= 0 then
                                // ---- Native-DPI Path (std/gfx/boxdraw + std/gfx/ttf + blit_alpha_mask_gamma) ----
                                invoke boxdraw.boxdraw_is_supported
                                if res:32 ~= 0 then
                                    addr_stack @a0, frame.proc_buf
                                    a1:32 = mem32[stack + frame.cur_cp]
                                    a2:32 = mem32[stack + frame.cell_h]
                                    a2:32 <<= 16
                                    a3:32 = mem32[stack + frame.cell_w]
                                    a2:32 |= a3:32
                                    invoke boxdraw.boxdraw_render_mask
                                    if res:32 >s 0 then
                                        addr_stack @a0, frame.uictx
                                        a1:32 = mem32[stack + frame.cell_x]
                                        a2:32 = mem32[stack + frame.row_y]
                                        addr_stack @a3, frame.proc_buf
                                        a4:32 = mem32[stack + frame.cell_h]
                                        a4:32 <<= 16
                                        t0:32 = mem32[stack + frame.cell_w]
                                        a4:32 |= t0:32
                                        a5:32 = mem32[stack + frame.cur_fg]
                                        a5:32 |= 0xFF000000
                                        invoke blit.blit_alpha_mask
                                    end
                                else
                                    a0 = mem64[stack + frame.ttf_p]
                                    a1:32 = mem32[stack + frame.cur_cp]
                                    a2:32 = mem32[stack + frame.phys_gw]
                                    a3:32 = mem32[stack + frame.phys_gh]
                                    invoke sttf.ttf_get_glyph
                                    if res ~= 0 then
                                        a3 = res
                                        a3 += sttf.TtfCacheEntry.alpha
                                        addr_stack @a0, frame.uictx
                                        a1:32 = mem32[stack + frame.cell_x]
                                        a2:32 = mem32[stack + frame.row_y]
                                        t0:32 = mem32[stack + frame.glyph_y_off]
                                        a2:32 += t0:32
                                        a4:32 = mem32[stack + frame.phys_gh]
                                        a4:32 <<= 16
                                        t0:32 = mem32[stack + frame.phys_gw]
                                        a4:32 |= t0:32
                                        a5:32 = mem32[stack + frame.cur_fg]
                                        a5:32 |= 0xFF000000
                                        invoke blit.blit_alpha_mask_gamma

                                        // Crisp synthetic bold: +1px horizontal embolden pass at soft alpha
                                        t0:32 = attrs:32
                                        t0:32 &= abi.ATTR_BOLD
                                        if t0:32 ~= 0 then
                                            a0 = mem64[stack + frame.ttf_p]
                                            a1:32 = mem32[stack + frame.cur_cp]
                                            a2:32 = mem32[stack + frame.phys_gw]
                                            a3:32 = mem32[stack + frame.phys_gh]
                                            invoke sttf.ttf_get_glyph
                                            if res ~= 0 then
                                                // Save cached entry alpha ptr across premul_rgb in sv3
                                                sv3 = res
                                                sv3 += sttf.TtfCacheEntry.alpha
                                                a0:32 = mem32[stack + frame.cur_fg]
                                                a1:32 = 150
                                                invoke blit.premul_rgb
                                                a5:32 = res:32
                                                addr_stack @a0, frame.uictx
                                                a1:32 = mem32[stack + frame.cell_x]
                                                a1:32 += 1
                                                a2:32 = mem32[stack + frame.row_y]
                                                t0:32 = mem32[stack + frame.glyph_y_off]
                                                a2:32 += t0:32
                                                a3 = sv3
                                                a4:32 = mem32[stack + frame.phys_gh]
                                                a4:32 <<= 16
                                                t0:32 = mem32[stack + frame.phys_gw]
                                                a4:32 |= t0:32
                                                invoke blit.blit_alpha_mask_gamma
                                            end
                                        end
                                    end
                                end
                            else
                            invoke font.font_is_procedural
                            if res:32 ~= 0 then
                                // Procedural glyph at full (cell_w, cell_h)
                                a0:32 = mem32[stack + frame.cur_cp]
                                addr_stack @a1, frame.proc_buf
                                a2:32 = mem32[stack + frame.cell_w]
                                a3:32 = mem32[stack + frame.cell_h]
                                invoke font.font_rasterize_procedural

                                a0 = mem64[stack + frame.surf]
                                addr_stack @a1, frame.proc_buf
                                a2:32 = mem32[stack + frame.row_y]
                                a2 <<= 32
                                t0:32 = mem32[stack + frame.cell_x]
                                a2 |= t0
                                a3:32 = mem32[stack + frame.cell_h]
                                a3 <<= 32
                                t0:32 = mem32[stack + frame.cell_w]
                                a3 |= t0
                                a4:32 = mem32[stack + frame.cur_fg]
                                addr_stack @a5, frame.clip
                                invoke _paint_blit_alpha
                            else
                                a0:32 = mem32[stack + frame.cur_cp]
                                a1:32 = attrs:32
                                a1:32 &= abi.ATTR_BOLD
                                if a1:32 ~= 0 then
                                    a1:32 = 1
                                end
                                t0 = mem64[stack + frame.surf]
                                a2 = mem64[t0 + abi.Surface.font_atlas]
                                invoke font.font_ascii_glyph_atlas

                                t0:32 = mem32[stack + frame.scale]
                                if t0:32 == 2 then
                                    // Expand 9x18 glyph into 18x36 in proc_buf (2x2 blocks)
                                    a1 = res                // src
                                    addr_stack @a0, frame.proc_buf  // dst0
                                    a2 = a0
                                    a2 += 18                // dst1
                                    a4:32 = 0               // gy = 0..17
                                    while a4:32 <u abi.GLYPH_H do
                                        a5 = 0              // gx = 0..8
                                        while a5:32 <u abi.GLYPH_W do
                                            t0:32 = mem8[a1 + a5]
                                            mem8[a0] = t0:32
                                            mem8[a0 + 1] = t0:32
                                            mem8[a2] = t0:32
                                            mem8[a2 + 1] = t0:32
                                            a0 += 2
                                            a2 += 2
                                            a5 += 1
                                        end
                                        a1 += abi.GLYPH_W
                                        a0 += 18
                                        a2 += 18
                                        a4:32 += 1
                                    end

                                    a0 = mem64[stack + frame.surf]
                                    addr_stack @a1, frame.proc_buf
                                    a2:32 = mem32[stack + frame.row_y]
                                    a2:32 += 2
                                    a2 <<= 32
                                    t0:32 = mem32[stack + frame.cell_x]
                                    a2 |= t0
                                    movi @a3, ((abi.GLYPH_H * 2) << 32) | (abi.GLYPH_W * 2)
                                    a4:32 = mem32[stack + frame.cur_fg]
                                    addr_stack @a5, frame.clip
                                    invoke _paint_blit_alpha
                                else
                                    // Scale 1x: blit directly at (cell_x, row_y + 1)
                                    a1 = res
                                    a0 = mem64[stack + frame.surf]
                                    a2:32 = mem32[stack + frame.row_y]
                                    a2:32 += 1
                                    a2 <<= 32
                                    t0:32 = mem32[stack + frame.cell_x]
                                    a2 |= t0
                                    movi @a3, (abi.GLYPH_H << 32) | abi.GLYPH_W
                                    a4:32 = mem32[stack + frame.cur_fg]
                                    addr_stack @a5, frame.clip
                                    invoke _paint_blit_alpha
                                end
                            end
                            end
                        end
                    end
                end
            end

            // Underline: 1px line at y = cell_h - 2 in fg color
            t0:32 = attrs:32
            t0:32 &= abi.ATTR_UNDERLINE
            if t0:32 ~= 0 then
                a2:32 = mem32[stack + frame.row_y]
                t1:32 = mem32[stack + frame.cell_h]
                a2:32 += t1:32
                a2:32 -= 2
                t1:32 = mem32[stack + frame.pane_b]
                if a2:32 <s t1:32 then
                    a3:32 = mem32[stack + frame.pane_r]
                    t0:32 = mem32[stack + frame.cell_x]
                    a3:32 -= t0:32
                    t1:32 = mem32[stack + frame.cell_w]
                    if a3:32 >s t1:32 then
                        a3:32 = t1:32
                    end
                    a0 = mem64[stack + frame.surf]
                    a1:32 = mem32[stack + frame.cell_x]
                    a4:32 = 1
                    a5:32 = mem32[stack + frame.cur_fg]
                    a5:32 |= 0xFF000000
                    invoke paint_fill_rect
                end
            end

            // Strikethrough: 1px line at y = cell_h / 2 in fg color
            t0:32 = attrs:32
            t0:32 &= abi.ATTR_STRIKE
            if t0:32 ~= 0 then
                a2:32 = mem32[stack + frame.cell_h]
                a2:32 >>= 1
                t1:32 = mem32[stack + frame.row_y]
                a2:32 += t1:32
                t1:32 = mem32[stack + frame.pane_b]
                if a2:32 <s t1:32 then
                    a3:32 = mem32[stack + frame.pane_r]
                    t0:32 = mem32[stack + frame.cell_x]
                    a3:32 -= t0:32
                    t1:32 = mem32[stack + frame.cell_w]
                    if a3:32 >s t1:32 then
                        a3:32 = t1:32
                    end
                    a0 = mem64[stack + frame.surf]
                    a1:32 = mem32[stack + frame.cell_x]
                    a4:32 = 1
                    a5:32 = mem32[stack + frame.cur_fg]
                    a5:32 |= 0xFF000000
                    invoke paint_fill_rect
                end
            end

            // Cursor overlays (hollow, underline, beam)
            t0:32 = mem32[stack + frame.is_cur_cell]
            if t0:32 ~= 0 then
                t1:32 = mem32[stack + frame.flags]
                t1:32 &= PAINT_FLAG_WIN_FOCUSED
                if t1:32 == 0 then
                    // Unfocused window: 1px hollow rectangle outline
                    a0 = mem64[stack + frame.surf]
                    a1:32 = mem32[stack + frame.cell_x]
                    a2:32 = mem32[stack + frame.row_y]
                    a3:32 = mem32[stack + frame.cell_w]
                    a4:32 = 1
                    a5:32 = mem32[stack + frame.cur_argb]
                    invoke paint_fill_rect

                    a0 = mem64[stack + frame.surf]
                    a1:32 = mem32[stack + frame.cell_x]
                    a2:32 = mem32[stack + frame.row_y]
                    t0:32 = mem32[stack + frame.cell_h]
                    a2:32 += t0:32
                    a2:32 -= 1
                    a3:32 = mem32[stack + frame.cell_w]
                    a4:32 = 1
                    a5:32 = mem32[stack + frame.cur_argb]
                    invoke paint_fill_rect

                    a0 = mem64[stack + frame.surf]
                    a1:32 = mem32[stack + frame.cell_x]
                    a2:32 = mem32[stack + frame.row_y]
                    a3:32 = 1
                    a4:32 = mem32[stack + frame.cell_h]
                    a5:32 = mem32[stack + frame.cur_argb]
                    invoke paint_fill_rect

                    a0 = mem64[stack + frame.surf]
                    a1:32 = mem32[stack + frame.cell_x]
                    t0:32 = mem32[stack + frame.cell_w]
                    a1:32 += t0:32
                    a1:32 -= 1
                    a2:32 = mem32[stack + frame.row_y]
                    a3:32 = 1
                    a4:32 = mem32[stack + frame.cell_h]
                    a5:32 = mem32[stack + frame.cur_argb]
                    invoke paint_fill_rect
                else
                    t0:32 = mem8[scr + screen.Screen.cursor_style]
                    a0 = mem64[stack + frame.surf]
                    a0:32 = mem32[a0 + abi.Surface.reserved]
                    a0:32 &= abi.UI_CURSOR_MASK
                    a0:32 >>= abi.UI_CURSOR_SHIFT
                    if a0:32 ~= 0 then
                        t0:32 = a0:32
                        t0:32 -= 1
                    else
                        a0 = mem64[stack + frame.prefs_p]
                        if a0 ~= 0 then
                            a0:32 = mem32[a0 + abi.RotomPrefs.flags]
                            a0:32 &= abi.PREF_FORCE_CUR
                            if a0:32 ~= 0 then
                                t0:32 = abi.CURSOR_BLOCK
                            end
                        end
                    end
                    if t0:32 == abi.CURSOR_UNDERLINE then
                        a4:32 = mem32[stack + frame.scale]
                        a4:32 <<= 1
                        a2:32 = mem32[stack + frame.row_y]
                        t1:32 = mem32[stack + frame.cell_h]
                        a2:32 += t1:32
                        a2:32 -= a4:32
                        a0 = mem64[stack + frame.surf]
                        a1:32 = mem32[stack + frame.cell_x]
                        a3:32 = mem32[stack + frame.cell_w]
                        a5:32 = mem32[stack + frame.cur_argb]
                        invoke paint_fill_rect
                    elseif t0:32 == abi.CURSOR_BEAM then
                        a3:32 = mem32[stack + frame.scale]
                        a3:32 <<= 1
                        a0 = mem64[stack + frame.surf]
                        a1:32 = mem32[stack + frame.cell_x]
                        a2:32 = mem32[stack + frame.row_y]
                        a4:32 = mem32[stack + frame.cell_h]
                        a5:32 = mem32[stack + frame.cur_argb]
                        invoke paint_fill_rect
                    end
                end
            end

            t0:32 = mem32[stack + frame.col_idx]
            t0:32 += 1
            mem32[stack + frame.col_idx] = t0:32
            goto .col_lp

        .next_row:
            t0:32 = mem32[stack + frame.row_idx]
            t0:32 += 1
            mem32[stack + frame.row_idx] = t0:32
            goto .row_lp

        .after_rows:
            // Active split-pane focus highlight (Top Bar / Full Ring / Left Edge / Off)
            t0:32 = mem32[stack + frame.has_hdr]
            if t0:32 ~= 0 then
                goto .done
            end
            t0:32 = mem32[stack + frame.flags]
            t1:32 = PAINT_FLAG_ACTIVE_PANE | PAINT_FLAG_MULTI_PANE
            t0:32 &= t1:32
            if t0:32 ~= t1:32 then
                goto .done
            end

            sv3:32 = abi.PREF_ACTIVE_TOP
            t0 = mem64[stack + frame.prefs_p]
            if t0 ~= 0 then
                sv3:32 = mem32[t0 + abi.RotomPrefs.active_border]
            end
            if sv3:32 == abi.PREF_ACTIVE_OFF then
                goto .done
            end

            a0:32 = mem32[stack + frame.style]
            t1 = mem64[stack + frame.surf]
            a1:32 = mem32[t1 + abi.Surface.reserved]
            invoke _paint_resolve_accent_rgb
            attrs:32 = res:32
            t0 = mem64[stack + frame.prefs_p]
            if t0 ~= 0 then
                t1:32 = mem32[t0 + abi.RotomPrefs.flags]
                t1:32 &= abi.PREF_CUSTOM_ACC
                if t1:32 ~= 0 then
                    attrs:32 = mem32[t0 + abi.RotomPrefs.custom_acc]
                end
            end
            attrs:32 |= 0xFF000000

            if sv3:32 == abi.PREF_ACTIVE_LEFT then
                // Crisp 3px accent left edge indicator
                a0 = mem64[stack + frame.surf]
                t1 = mem64[stack + frame.pane]
                a1:32 = mem32[t1 + abi.Rect.x]
                a2:32 = mem32[t1 + abi.Rect.y]
                a3:32 = 3
                a4:32 = mem32[t1 + abi.Rect.h]
                a5:32 = attrs:32
                invoke paint_fill_rect
                goto .done
            end

            // Top edge (used by both PREF_ACTIVE_TOP and PREF_ACTIVE_RING)
            a0 = mem64[stack + frame.surf]
            t1 = mem64[stack + frame.pane]
            a1:32 = mem32[t1 + abi.Rect.x]
            a2:32 = mem32[t1 + abi.Rect.y]
            a3:32 = mem32[t1 + abi.Rect.w]
            a4:32 = 2
            a5:32 = attrs:32
            invoke paint_fill_rect

            if sv3:32 == abi.PREF_ACTIVE_RING then
                // Bottom edge
                a0 = mem64[stack + frame.surf]
                t1 = mem64[stack + frame.pane]
                a1:32 = mem32[t1 + abi.Rect.x]
                a2:32 = mem32[t1 + abi.Rect.y]
                a4:32 = mem32[t1 + abi.Rect.h]
                a2:32 += a4:32
                a2:32 -= 2
                a3:32 = mem32[t1 + abi.Rect.w]
                a4:32 = 2
                a5:32 = attrs:32
                invoke paint_fill_rect
                // Left edge
                a0 = mem64[stack + frame.surf]
                t1 = mem64[stack + frame.pane]
                a1:32 = mem32[t1 + abi.Rect.x]
                a2:32 = mem32[t1 + abi.Rect.y]
                a3:32 = 2
                a4:32 = mem32[t1 + abi.Rect.h]
                a5:32 = attrs:32
                invoke paint_fill_rect
                // Right edge
                a0 = mem64[stack + frame.surf]
                t1 = mem64[stack + frame.pane]
                a1:32 = mem32[t1 + abi.Rect.x]
                a3:32 = mem32[t1 + abi.Rect.w]
                a1:32 += a3:32
                a1:32 -= 2
                a2:32 = mem32[t1 + abi.Rect.y]
                a3:32 = 2
                a4:32 = mem32[t1 + abi.Rect.h]
                a5:32 = attrs:32
                invoke paint_fill_rect
            end

        .done:
        end
        ret
    end

// ============================================================================
// 8. paint_test_card(arg0=abi.Surface*, arg1=bg_alpha_u32)
// Renders a translucent smoked-glass alpha test card with opaque RGB truecolor
// swatches, box-drawing frame, and "ROTOM ALPHA TEST" text.
// ============================================================================
paint_test_card:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let a4 @ abi.arg4, a5 @ abi.arg5, t0 @ abi.t0, res @ abi.ret0
        let surf @ abi.s0, bg_alpha @ abi.s1, sv2 @ abi.s2, sv3 @ abi.s3

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, align 16
            if a0 == 0 then
                goto .done
            end
            t0 = mem64[a0 + abi.Surface.pixels]
            if t0 == 0 then
                goto .done
            end

            surf = a0
            bg_alpha:32 = a1:32

            // Translucent glass background across entire surface
            movi @a0, COLOR_BG_DEFAULT
            a1:32 = bg_alpha:32
            invoke paint_premul_rgb
            a5:32 = res:32
            a0 = surf
            a1:32 = 0
            a2:32 = 0
            a3:32 = mem32[surf + abi.Surface.width]
            a4:32 = mem32[surf + abi.Surface.height]
            invoke paint_fill_rect

            // Outer box frame inset by 16px in opaque accent #7AA2F7
            sv2:32 = mem32[surf + abi.Surface.width]
            sv2:32 -= 32
            sv3:32 = mem32[surf + abi.Surface.height]
            sv3:32 -= 32
            if sv2:32 >s 0 then
                if sv3:32 >s 0 then
                    // Top 2px accent border
                    a0 = surf
                    a1:32 = 16
                    a2:32 = 16
                    a3:32 = sv2:32
                    a4:32 = 2
                    movi @a5, COLOR_ACCENT_ARGB
                    invoke paint_fill_rect

                    // Bottom 1px border
                    a0 = surf
                    a1:32 = 16
                    a2:32 = sv3:32
                    a2:32 += 15
                    a3:32 = sv2:32
                    a4:32 = 1
                    movi @a5, COLOR_ACCENT_ARGB
                    invoke paint_fill_rect

                    // Left 1px border
                    a0 = surf
                    a1:32 = 16
                    a2:32 = 16
                    a3:32 = 1
                    a4:32 = sv3:32
                    movi @a5, COLOR_ACCENT_ARGB
                    invoke paint_fill_rect

                    // Right 1px border
                    a0 = surf
                    a1:32 = sv2:32
                    a1:32 += 15
                    a2:32 = 16
                    a3:32 = 1
                    a4:32 = sv3:32
                    movi @a5, COLOR_ACCENT_ARGB
                    invoke paint_fill_rect
                end
            end

            // "ROTOM ALPHA TEST" crisp anti-aliased text
            a0 = surf
            a1:32 = 32
            a2:32 = 36
            addr.near @a3, str_alpha_test
            a4:32 = 16
            movi @a5, COLOR_FG_DEFAULT
            invoke paint_draw_text_line

            // 7 opaque truecolor RGB swatches at y=72, 64x48 each, 12px gap
            sv2:32 = 0
            sv3:32 = 32
            while sv2:32 <u 7 do
                addr.near @t0, paint_test_swatches
                a5:32 = mem32[t0 + sv2 * 4]
                a0 = surf
                a1:32 = sv3:32
                a2:32 = 72
                a3:32 = 64
                a4:32 = 48
                invoke paint_fill_rect
                sv3:32 += 76
                sv2:32 += 1
            end

            // Vendored Phosphor icon set showcase at y = 148, 28px spacing
            sv2:32 = 0
            sv3:32 = 40
            while sv2:32 <u icons.ICON_COUNT do
                a0 = surf
                a1:32 = sv3:32
                a2:32 = 148
                a3:32 = sv2:32
                movi @a4, COLOR_FG_DEFAULT
                invoke _paint_draw_icon
                sv3:32 += 28
                sv2:32 += 1
            end

        .done:
        end
        ret
    end

// ============================================================================
// Read-Only Palette Tables & Static UI Strings
// ============================================================================

align 16
paint_ansi16:
    // 0..7: TokyoNight / macOS Smoked-Glass ANSI normal
    dword 0x001A1D28, 0x00F7768E, 0x009ECE6A, 0x00E0AF68
    dword 0x007AA2F7, 0x00BB9AF7, 0x007DCFFF, 0x00C0CAF5
    // 8..15: Bright ANSI
    dword 0x00565F89, 0x00FF899D, 0x00B9F27C, 0x00FFCB6B
    dword 0x008DB0FF, 0x00D0A9FF, 0x00A4DAFF, 0x00FFFFFF

align 16
paint_cube6:
    byte 0, 95, 135, 175, 215, 255

align 16
paint_test_swatches:
    dword 0xFFF7768E, 0xFF9ECE6A, 0xFF7AA2F7, 0xFFE0AF68
    dword 0xFFBB9AF7, 0xFF7DCFFF, 0xFFFFFFFF

str_alpha_test:
    byte "ROTOM ALPHA TEST", 0

s_pane_def_title:
    byte "Terminal", 0

// 12x12 (144-byte) precomputed 8-bit AA coverage disc table (radius 6px, 16x16 SSAA)
align 16
paint_tl_disc:
    byte   0,   0,   8, 114, 205, 249, 249, 205, 114,   8,   0,   0
    byte   0,  28, 212, 255, 255, 255, 255, 255, 255, 212,  28,   0
    byte   8, 212, 255, 255, 255, 255, 255, 255, 255, 255, 212,   8
    byte 114, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 114
    byte 205, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 205
    byte 249, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 249
    byte 249, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 249
    byte 205, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 205
    byte 114, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 114
    byte   8, 212, 255, 255, 255, 255, 255, 255, 255, 255, 212,   8
    byte   0,  28, 212, 255, 255, 255, 255, 255, 255, 212,  28,   0
    byte   0,   0,   8, 114, 205, 249, 249, 205, 114,   8,   0,   0

// 12x12 (144-byte) precomputed 8-bit AA rounded corner mask (radius 12px, 16x16 SSAA)
align 16
paint_corner12_mask:
    byte   0,   0,   0,   0,   0,   0,   0,  33, 122, 186, 230, 253
    byte   0,   0,   0,   0,   0,  32, 167, 253, 255, 255, 255, 255
    byte   0,   0,   0,   0,  92, 243, 255, 255, 255, 255, 255, 255
    byte   0,   0,   0, 120, 255, 255, 255, 255, 255, 255, 255, 255
    byte   0,   0,  92, 255, 255, 255, 255, 255, 255, 255, 255, 255
    byte   0,  32, 243, 255, 255, 255, 255, 255, 255, 255, 255, 255
    byte   0, 167, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255
    byte  33, 253, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255
    byte 122, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255
    byte 186, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255
    byte 230, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255
    byte 253, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255

// 12x12 (144-byte) precomputed 1px outer dark glass contrast stroke alpha (max 110, 16x16 SSAA)
align 16
paint_corner12_dark:
    byte   0,   0,   0,   0,   0,   0,   0,  14,  52,  80,  99, 109
    byte   0,   0,   0,   0,   0,  14,  72, 101,  63,  32,  12,   1
    byte   0,   0,   0,   0,  40, 101,  53,   4,   0,   0,   0,   0
    byte   0,   0,   0,  52,  95,  18,   0,   0,   0,   0,   0,   0
    byte   0,   0,  40,  95,  12,   0,   0,   0,   0,   0,   0,   0
    byte   0,  14, 101,  18,   0,   0,   0,   0,   0,   0,   0,   0
    byte   0,  72,  53,   0,   0,   0,   0,   0,   0,   0,   0,   0
    byte  14, 101,   4,   0,   0,   0,   0,   0,   0,   0,   0,   0
    byte  52,  63,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0
    byte  80,  32,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0
    byte  99,  12,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0
    byte 109,   1,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0

// 12x12 (144-byte) precomputed 1px inner specular glass rim alpha (max 40, 16x16 SSAA)
align 16
paint_corner12_rim:
    byte   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0
    byte   0,   0,   0,   0,   0,   0,   0,   3,  17,  28,  36,  40
    byte   0,   0,   0,   0,   0,   1,  21,  37,  26,  13,   5,   0
    byte   0,   0,   0,   0,   5,  33,  26,   4,   0,   0,   0,   0
    byte   0,   0,   0,   5,  35,  16,   0,   0,   0,   0,   0,   0
    byte   0,   0,   1,  33,  16,   0,   0,   0,   0,   0,   0,   0
    byte   0,   0,  21,  26,   0,   0,   0,   0,   0,   0,   0,   0
    byte   0,   3,  37,   4,   0,   0,   0,   0,   0,   0,   0,   0
    byte   0,  17,  26,   0,   0,   0,   0,   0,   0,   0,   0,   0
    byte   0,  28,  13,   0,   0,   0,   0,   0,   0,   0,   0,   0
    byte   0,  36,   5,   0,   0,   0,   0,   0,   0,   0,   0,   0
    byte   0,  40,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0

// 10x10 (100-byte) precomputed 8-bit AA rounded corner mask (radius 10px, 16x16 SSAA)
align 16
paint_corner10_mask:
    byte   0,   0,   0,   0,   0,   8,  92, 173, 225, 252
    byte   0,   0,   0,   0,  88, 229, 255, 255, 255, 255
    byte   0,   0,   3, 151, 255, 255, 255, 255, 255, 255
    byte   0,   0, 151, 255, 255, 255, 255, 255, 255, 255
    byte   0,  88, 255, 255, 255, 255, 255, 255, 255, 255
    byte   8, 229, 255, 255, 255, 255, 255, 255, 255, 255
    byte  92, 255, 255, 255, 255, 255, 255, 255, 255, 255
    byte 173, 255, 255, 255, 255, 255, 255, 255, 255, 255
    byte 225, 255, 255, 255, 255, 255, 255, 255, 255, 255
    byte 252, 255, 255, 255, 255, 255, 255, 255, 255, 255

// 10x10 (100-byte) precomputed 1px outer dark glass contrast stroke alpha (max 110, 16x16 SSAA)
align 16
paint_corner10_dark:
    byte   0,   0,   0,   0,   0,   3,  40,  75,  97, 109
    byte   0,   0,   0,   0,  38,  98,  79,  40,  14,   2
    byte   0,   0,   1,  65,  92,  24,   0,   0,   0,   0
    byte   0,   0,  65,  82,   5,   0,   0,   0,   0,   0
    byte   0,  38,  92,   5,   0,   0,   0,   0,   0,   0
    byte   3,  98,  24,   0,   0,   0,   0,   0,   0,   0
    byte  40,  79,   0,   0,   0,   0,   0,   0,   0,   0
    byte  75,  40,   0,   0,   0,   0,   0,   0,   0,   0
    byte  97,  14,   0,   0,   0,   0,   0,   0,   0,   0
    byte 109,   2,   0,   0,   0,   0,   0,   0,   0,   0

// 10x10 (100-byte) precomputed 1px inner specular glass rim alpha (max 40, 16x16 SSAA)
align 16
paint_corner10_rim:
    byte   0,   0,   0,   0,   0,   0,   0,   0,   0,   0
    byte   0,   0,   0,   0,   0,   0,  11,  26,  35,  39
    byte   0,   0,   0,   0,   7,  31,  32,  16,   6,   1
    byte   0,   0,   0,  10,  37,  16,   0,   0,   0,   0
    byte   0,   0,   7,  37,  10,   0,   0,   0,   0,   0
    byte   0,   0,  31,  16,   0,   0,   0,   0,   0,   0
    byte   0,  11,  32,   0,   0,   0,   0,   0,   0,   0
    byte   0,  26,  16,   0,   0,   0,   0,   0,   0,   0
    byte   0,  35,   6,   0,   0,   0,   0,   0,   0,   0
    byte   0,  39,   1,   0,   0,   0,   0,   0,   0,   0

// 6x6 (36-byte) precomputed 8-bit AA rounded top-corner coverage table (radius 6px, 16x16 SSAA)
align 16
paint_tab_corner_mask:
    byte   0,   0,   8, 114, 205, 249
    byte   0,  28, 212, 255, 255, 255
    byte   8, 212, 255, 255, 255, 255
    byte 114, 255, 255, 255, 255, 255
    byte 205, 255, 255, 255, 255, 255
    byte 249, 255, 255, 255, 255, 255

// 6x6 (36-byte) precomputed 1px outer dark contrast stroke for Mavericks 6px corners (max 110)
align 16
paint_corner6_dark:
    byte   0,   0,   6,  72, 102, 110
    byte   0,  22,  98,  52,  10,   0
    byte   6,  98,  28,   0,   0,   0
    byte  72,  52,   0,   0,   0,   0
    byte 102,  10,   0,   0,   0,   0
    byte 110,   0,   0,   0,   0,   0

// 6x6 (36-byte) precomputed 1px inner specular glass rim for Mavericks 6px corners (row/col 0 = 0!)
align 16
paint_corner6_rim:
    byte   0,   0,   0,   0,   0,   0
    byte   0,   0,  18,  34,  38,  40
    byte   0,  18,  34,  10,   0,   0
    byte   0,  34,  10,   0,   0,   0
    byte   0,  38,   0,   0,   0,   0
    byte   0,  40,   0,   0,   0,   0

// 6x6 (36-byte) precomputed 1px inner glass highlight for active tab top corners (max alpha 30, 16x16 SSAA)
align 16
paint_tab_corner_rim:
    byte   0,   0,   1,  13,  24,  29
    byte   0,   3,  25,  21,   7,   1
    byte   1,  25,  13,   0,   0,   0
    byte  13,  21,   0,   0,   0,   0
    byte  24,   7,   0,   0,   0,   0
    byte  29,   1,   0,   0,   0,   0

end
