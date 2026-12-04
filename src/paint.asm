// src/paint.asm — Layer 2: Premultiplied ARGB8888 Renderer, Smoked-Glass Tab Bar,
// Split Dividers, Cell Grid, Cursor Styles & Alpha Test Card
// Dependencies: Layer 0 (abi.asm), Layer 1 (font.asm, icons.asm), Layer 2 (screen.asm, layout.asm)
// Every pixel written to abi.Surface.pixels is premultiplied 0xAARRGGBB (R,G,B <= A).
// Dual-arch portable Kyogre assembly (sysv_x64 + aapcs64) with machine-checkable contracts.

if_arch x86
    bits 64
end

import "abi.asm" as abi
import "font.asm" as font
import "icons.asm" as icons
import "screen.asm" as screen
import "layout.asm" as layout

// ============================================================================
// Palette, UI Colors & Style / Flag Constants
// ============================================================================

COLOR_BG_TAHOE     = 0x0014151B
COLOR_BG_CLASSIC   = 0x001C1C1E
COLOR_BG_MINIMAL   = 0x000F1117
COLOR_BG_DEFAULT   = COLOR_BG_TAHOE

COLOR_FG_TAHOE     = 0x00E6E9EF
COLOR_FG_CLASSIC   = 0x00F5F5F7
COLOR_FG_MINIMAL   = 0x00E6E9EF
COLOR_FG_DEFAULT   = COLOR_FG_TAHOE

COLOR_ACCENT              = 0x007AA2F7
COLOR_ACCENT_ARGB         = 0xFF7AA2F7
COLOR_ACCENT_CLASSIC      = 0x000A84FF
COLOR_ACCENT_CLASSIC_ARGB = 0xFF0A84FF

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
PAINT_CHROME_STYLE_SHIFT     = 4            // bits 4..5: 0=TAHOE, 1=CLASSIC, 2=MINIMAL
PAINT_CHROME_STYLE_MASK      = 0x30
PAINT_CHROME_FROST           = 1 << 6       // bit 6: compositor backdrop blur active (heavier frost)
PAINT_CHROME_HOVER_TAB_SHIFT = 8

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
PAINT_FLAG_FORCE_FULL   = 1 << 4
PAINT_FLAG_STYLE_SHIFT  = 5                 // bits 5..6: 0=TAHOE, 1=CLASSIC, 2=MINIMAL
PAINT_FLAG_STYLE_MASK   = 0x60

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
    clobbers  abi.ret0, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 224
    stack_net 0
end

contract _paint_apply_corner_px
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 64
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
    clobbers  abi.ret0, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 1280
    stack_net 0
end

contract paint_tabbar
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   none
    clobbers  abi.ret0, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 1280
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
    clobbers  abi.ret0, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 1280
    stack_net 0
end

contract paint_test_card
    inputs    abi.arg0, abi.arg1
    outputs   none
    clobbers  abi.ret0, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 384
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
// Draws a vendored anti-aliased Phosphor icon centered at (cx, cy) via premultiplied src-over.
// ----------------------------------------------------------------------------
_paint_draw_icon:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let a4 @ abi.arg4, a5 @ abi.arg5, t0 @ abi.t0, t1 @ abi.t1
        let res0 @ abi.ret0, res1 @ abi.ret1
        let surf @ abi.s0, center_x @ abi.s1, cy @ abi.s2, rgb @ abi.s3

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, align 16
            if a0 == 0 then
                goto .done
            end
            surf = a0
            center_x:32 = a1:32
            cy:32 = a2:32
            rgb:32 = a4:32

            a0:32 = a3:32
            invoke icons.icons_get          // res0 = cov_ptr, res1 = (h << 16) | w
            if res0 == 0 then
                goto .done
            end

            t0 = res0                       // save cov_ptr
            t1:32 = res1:32                 // save dims
            a4:32 = t1:32
            a4:32 &= 0xFFFF                 // w
            a5:32 = t1:32
            a5:32 >>= 16                    // h

            // dst_x = center_x - (w >> 1), dst_y = cy - (h >> 1)
            a3:32 = a4:32
            a3:32 >>= 1
            center_x:32 -= a3:32
            a3:32 = a5:32
            a3:32 >>= 1
            cy:32 -= a3:32

            // Pack a2 = (dst_y << 32) | (dst_x & 0xFFFFFFFF)
            a2:32 = cy:32
            a2 <<= 32
            t1:32 = center_x:32
            a2 |= t1

            // Pack a3 = (h << 32) | w
            a3:32 = a5:32
            a3 <<= 32
            a3 |= a4

            a0 = surf
            a1 = t0
            a4:32 = rgb:32
            a5 = 0                          // full surface clip
            invoke _paint_blit_alpha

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
// 5a. paint_header_bar(arg0=abi.Surface*, arg1=layout.LayoutState*, arg2=bg_alpha_u32, arg3=chrome_flags_u32)
// Renders Rotom's 3 cohesive visual styles (STYLE_TAHOE, STYLE_CLASSIC, STYLE_MINIMAL)
// packed in chrome_flags bits 4..5.
// ============================================================================
paint_header_bar:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let a4 @ abi.arg4, a5 @ abi.arg5, t0 @ abi.t0, t1 @ abi.t1
        let res @ abi.ret0
        let surf @ abi.s0, lstate @ abi.s1, bg_alpha @ abi.s2
        let sv3 @ abi.s3, sv4 @ abi.s4, sv5 @ abi.s5

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, locals(tabs: abi.TabPlacement[abi.MAX_TABS], btn_rect: abi.Rect, act_argb: u32, tab_cnt: u32, layout_tab_cnt: u32, chrome_flags: u32, style: u32, hover_tab: u32, tab_hov: u32, tx: i32, ty: i32, tw: i32, th: i32, title_y: i32, cdy: i32, cdx: i32, c_cov: u32, c_rim: u32), align 16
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

            // Unpack style (bits 4..5), default invalid 3 -> STYLE_TAHOE
            t0:32 = a3:32
            t0:32 >>= PAINT_CHROME_STYLE_SHIFT
            t0:32 &= 3
            if t0:32 >=u abi.STYLE_COUNT then
                t0:32 = 0
            end
            mem32[stack + frame.style] = t0:32

            t0:32 = a3:32
            t0:32 >>= PAINT_CHROME_HOVER_TAB_SHIFT
            t0:32 &= 0xFF
            mem32[stack + frame.hover_tab] = t0:32

            // Clamp bg_alpha to [0, 255]
            if bg_alpha:32 <s 0 then
                bg_alpha:32 = 0
            end
            if bg_alpha:32 >s 255 then
                bg_alpha:32 = 255
            end

            t0:32 = 0
            if lstate ~= 0 then
                t0:32 = mem32[lstate + layout.LayoutState.tab_count]
            end
            mem32[stack + frame.layout_tab_cnt] = t0:32

            // 1. Style-specific header background + bottom hairline
            t0:32 = mem32[stack + frame.style]
            if t0:32 == abi.STYLE_CLASSIC then
                // STYLE_CLASSIC: recessed #131315 at min(bg_alpha + 16, 242)
                a1:32 = bg_alpha:32
                a1:32 += 16
                if a1:32 >s 242 then
                    a1:32 = 242
                end
                movi @a0, COLOR_HDR_CLASSIC
                invoke paint_premul_rgb
                a5:32 = res:32
                a0 = surf
                a1:32 = 0
                a2:32 = 0
                a3:32 = mem32[surf + abi.Surface.width]
                a4:32 = abi.TABBAR_H
                invoke paint_fill_rect

                // Subtle rgba(255,255,255,22) bottom hairline at y = 39
                a0 = surf
                a1:32 = 0
                a2:32 = abi.TABBAR_H - 1
                a3:32 = mem32[surf + abi.Surface.width]
                a4:32 = 1
                a5:32 = 22
                invoke _paint_blend_white_rect
            elseif t0:32 == abi.STYLE_MINIMAL then
                // STYLE_MINIMAL: seamless obsidian #0F1117 at bg_alpha
                movi @a0, COLOR_BG_MINIMAL
                a1:32 = bg_alpha:32
                invoke paint_premul_rgb
                a5:32 = res:32
                a0 = surf
                a1:32 = 0
                a2:32 = 0
                a3:32 = mem32[surf + abi.Surface.width]
                a4:32 = abi.TABBAR_H
                invoke paint_fill_rect

                // Ultra-subtle rgba(255,255,255,14) bottom hairline at y = 39
                a0 = surf
                a1:32 = 0
                a2:32 = abi.TABBAR_H - 1
                a3:32 = mem32[surf + abi.Surface.width]
                a4:32 = 1
                a5:32 = 14
                invoke _paint_blend_white_rect
            else
                // STYLE_TAHOE: continuous #14151B glass at exact bg_alpha
                movi @a0, COLOR_BG_TAHOE
                a1:32 = bg_alpha:32
                invoke paint_premul_rgb
                a5:32 = res:32
                a0 = surf
                a1:32 = 0
                a2:32 = 0
                a3:32 = mem32[surf + abi.Surface.width]
                a4:32 = abi.TABBAR_H
                invoke paint_fill_rect

                // Subtle rgba(255,255,255,14) bottom hairline ONLY when tab_count >= 2
                t0:32 = mem32[stack + frame.layout_tab_cnt]
                if t0:32 >=u 2 then
                    a0 = surf
                    a1:32 = 0
                    a2:32 = abi.TABBAR_H - 1
                    a3:32 = mem32[surf + abi.Surface.width]
                    a4:32 = 1
                    a5:32 = 14
                    invoke _paint_blend_white_rect
                end
            end

            // 1b. Etched frosted-glass top sheen (y = 0..31) when compositor blur is active
            t0:32 = mem32[stack + frame.chrome_flags]
            t0:32 &= PAINT_CHROME_FROST
            if t0:32 ~= 0 then
                sv3:32 = 0                   // y = 0..31
                while sv3:32 <u 32 do
                    t0:32 = 32
                    t0:32 -= sv3:32
                    t1:32 = 18
                    t0:32 *= t1:32
                    t0:32 >>= 5             // sheen_a = ((32 - y) * 18) >> 5
                    if t0:32 ~= 0 then
                        t0:32 <<= 24
                        movi @t1, COLOR_FROST_SHEEN
                        t0:32 |= t1:32
                        a0 = surf
                        a1:32 = 0
                        a2:32 = sv3:32
                        a3:32 = mem32[surf + abi.Surface.width]
                        a4:32 = 1
                        a5:32 = t0:32
                        invoke _paint_blend_color_rect
                    end
                    sv3:32 += 1
                end
            end

            // 2. macOS Traffic-light CSD controls centered at (22, 20), (42, 20), (62, 20)
            t0:32 = mem32[stack + frame.chrome_flags]
            t0:32 &= PAINT_CHROME_CSD
            if t0:32 ~= 0 then
                t0:32 = mem32[stack + frame.style]
                if t0:32 == abi.STYLE_MINIMAL then
                    t1:32 = mem32[stack + frame.chrome_flags]
                    t1:32 &= PAINT_CHROME_HOVER_TL
                    if t1:32 ~= 0 then
                        movi @sv3, COLOR_TL_CLOSE
                        movi @sv4, COLOR_TL_MIN
                        movi @sv5, COLOR_TL_MAX
                    else
                        movi @sv3, COLOR_TL_MINIMAL_UNFOC
                        t1:32 = mem32[stack + frame.chrome_flags]
                        t1:32 &= PAINT_CHROME_FOCUSED
                        if t1:32 ~= 0 then
                            movi @sv3, COLOR_TL_MINIMAL_FOC
                        end
                        sv4:32 = sv3:32
                        sv5:32 = sv3:32
                    end
                else
                    movi @sv3, COLOR_TL_MUTED
                    movi @sv4, COLOR_TL_MUTED
                    movi @sv5, COLOR_TL_MUTED
                    t1:32 = mem32[stack + frame.chrome_flags]
                    t0:32 = PAINT_CHROME_FOCUSED | PAINT_CHROME_HOVER_TL
                    t1:32 &= t0:32
                    if t1:32 ~= 0 then
                        movi @sv3, COLOR_TL_CLOSE
                        movi @sv4, COLOR_TL_MIN
                        movi @sv5, COLOR_TL_MAX
                    end
                end

                a0 = surf
                a1:32 = 22
                a2:32 = 20
                a3:32 = sv3:32
                invoke _paint_draw_disc12

                a0 = surf
                a1:32 = 42
                a2:32 = 20
                a3:32 = sv4:32
                invoke _paint_draw_disc12

                a0 = surf
                a1:32 = 62
                a2:32 = 20
                a3:32 = sv5:32
                invoke _paint_draw_disc12

                // Vendored Phosphor hover icons over traffic lights
                t0:32 = mem32[stack + frame.chrome_flags]
                t0:32 &= PAINT_CHROME_HOVER_TL
                if t0:32 ~= 0 then
                    a0 = surf
                    a1:32 = 22
                    a2:32 = 20
                    a3:32 = icons.ICON_WIN_CLOSE
                    movi @a4, COLOR_TL_GLYPH_CLOSE
                    invoke _paint_draw_icon

                    a0 = surf
                    a1:32 = 42
                    a2:32 = 20
                    a3:32 = icons.ICON_WIN_MIN
                    movi @a4, COLOR_TL_GLYPH_MIN
                    invoke _paint_draw_icon

                    a0 = surf
                    a1:32 = 62
                    a2:32 = 20
                    a3:32 = icons.ICON_WIN_MAX
                    movi @a4, COLOR_TL_GLYPH_MAX
                    invoke _paint_draw_icon
                end
            end

            // Precompute CLASSIC active tab glass (#1C1C1E at bg_alpha)
            movi @a0, COLOR_BG_CLASSIC
            a1:32 = bg_alpha:32
            invoke paint_premul_rgb
            mem32[stack + frame.act_argb] = res:32

            // 3. Integrated tabs (when LayoutState* != 0 and tab_count > 0)
            if lstate == 0 then
                goto .draw_new_btn
            end
            t0:32 = mem32[stack + frame.layout_tab_cnt]
            if t0:32 == 0 then
                goto .draw_new_btn
            end

            // STYLE_TAHOE progressive disclosure: single tab -> centered smart title, no tab chrome!
            t1:32 = mem32[stack + frame.style]
            if t1:32 == abi.STYLE_TAHOE then
                if t0:32 <=u 1 then
                    goto .draw_single_centered
                end
            end

            // Compute tab placements
            a0 = lstate
            a1:32 = mem32[surf + abi.Surface.width]
            addr_stack @a2, frame.tabs
            a3:32 = abi.MAX_TABS
            invoke layout.layout_compute_tabs
            mem32[stack + frame.tab_cnt] = res:32
            if res:32 == 0 then
                goto .draw_single_centered
            end

            sv3:32 = 0                       // sv3 = tab loop index i
        .tab_lp:
            t0:32 = mem32[stack + frame.tab_cnt]
            if sv3:32 >=u t0:32 then
                goto .draw_new_btn
            end

            // sv4 = &tabs[i]
            t0 = sv3
            t1 = abi.TabPlacement.SIZE
            t0 *= t1
            addr_stack @sv4, frame.tabs
            sv4 += t0

            t0:32 = mem32[sv4 + abi.TabPlacement.rect + abi.Rect.x]
            mem32[stack + frame.tx] = t0:32
            t0:32 = mem32[sv4 + abi.TabPlacement.rect + abi.Rect.y]
            mem32[stack + frame.ty] = t0:32
            t0:32 = mem32[sv4 + abi.TabPlacement.rect + abi.Rect.w]
            mem32[stack + frame.tw] = t0:32
            t0:32 = mem32[sv4 + abi.TabPlacement.rect + abi.Rect.h]
            mem32[stack + frame.th] = t0:32

            // tab_hov = (hover_tab == i + 1)
            t0:32 = sv3:32
            t0:32 += 1
            t1:32 = mem32[stack + frame.hover_tab]
            if t0:32 == t1:32 then
                t0:32 = 1
            else
                t0:32 = 0
            end
            mem32[stack + frame.tab_hov] = t0:32

            sv5:32 = mem32[sv4 + abi.TabPlacement.is_active]

            // Dispatch tab rendering by style
            t0:32 = mem32[stack + frame.style]
            if t0:32 == abi.STYLE_CLASSIC then
                // ============================================================
                // STYLE_CLASSIC: Attached Sonoma Graphite folder tabs
                // ============================================================
                t0:32 = 13
                mem32[stack + frame.title_y] = t0:32
                if sv5:32 ~= 0 then
                    // Lower body [tx, 14, tw, 26) -> y = 14..39
                    a0 = surf
                    a1:32 = mem32[stack + frame.tx]
                    a2:32 = 14
                    a3:32 = mem32[stack + frame.tw]
                    a4:32 = abi.TABBAR_H - 14
                    a5:32 = mem32[stack + frame.act_argb]
                    invoke paint_fill_rect

                    // Top middle strip [tx+6, 8, tw-12, 6)
                    a3:32 = mem32[stack + frame.tw]
                    a3:32 -= 12
                    if a3:32 >s 0 then
                        a0 = surf
                        a1:32 = mem32[stack + frame.tx]
                        a1:32 += 6
                        a2:32 = 8
                        a4:32 = 6
                        a5:32 = mem32[stack + frame.act_argb]
                        invoke paint_fill_rect

                        // 6x6 AA rounded top-left & top-right corners + specular rim at y = 8..13
                        t0:32 = 0
                        mem32[stack + frame.cdy] = t0:32
                        while t0:32 <u 6 do
                            t0:32 += 8      // py = 8 + cdy
                            if t0:32 >=s 0 then
                                t1:32 = mem32[surf + abi.Surface.height]
                                if t0:32 <s t1:32 then
                                    t1:32 = mem32[surf + abi.Surface.stride_bytes]
                                    t0 *= t1
                                    sv5 = mem64[surf + abi.Surface.pixels]
                                    sv5 += t0

                                    t0:32 = 0
                                    mem32[stack + frame.cdx] = t0:32
                                    while t0:32 <u 6 do
                                        t1:32 = mem32[stack + frame.cdy]
                                        a3:32 = 6
                                        t1:32 *= a3:32
                                        t1:32 += t0:32

                                        addr.near @a3, paint_tab_corner_mask
                                        a1:32 = mem8[a3 + t1]
                                        mem32[stack + frame.c_cov] = a1:32
                                        addr.near @a3, paint_tab_corner_rim
                                        a1:32 = mem8[a3 + t1]
                                        mem32[stack + frame.c_rim] = a1:32

                                        // Top-left corner pixel: px = tx + cdx
                                        t0:32 = mem32[stack + frame.tx]
                                        t1:32 = mem32[stack + frame.cdx]
                                        t0:32 += t1:32
                                        if t0:32 >=s 0 then
                                            t1:32 = mem32[surf + abi.Surface.width]
                                            if t0:32 <s t1:32 then
                                                a0:32 = mem32[sv5 + t0 * 4]
                                                a1:32 = mem32[stack + frame.act_argb]
                                                a2:32 = mem32[stack + frame.c_cov]
                                                invoke _paint_lerp_premul
                                                a2:32 = mem32[stack + frame.c_rim]
                                                if a2:32 ~= 0 then
                                                    a0:32 = res:32
                                                    movi @a1, 0x00FFFFFF
                                                    invoke _paint_blend_over
                                                end
                                                t0:32 = mem32[stack + frame.tx]
                                                t1:32 = mem32[stack + frame.cdx]
                                                t0:32 += t1:32
                                                mem32[sv5 + t0 * 4] = res:32
                                            end
                                        end

                                        // Top-right corner pixel: px = tx + tw - 1 - cdx
                                        t0:32 = mem32[stack + frame.tx]
                                        t1:32 = mem32[stack + frame.tw]
                                        t0:32 += t1:32
                                        t0:32 -= 1
                                        t1:32 = mem32[stack + frame.cdx]
                                        t0:32 -= t1:32
                                        if t0:32 >=s 0 then
                                            t1:32 = mem32[surf + abi.Surface.width]
                                            if t0:32 <s t1:32 then
                                                a0:32 = mem32[sv5 + t0 * 4]
                                                a1:32 = mem32[stack + frame.act_argb]
                                                a2:32 = mem32[stack + frame.c_cov]
                                                invoke _paint_lerp_premul
                                                a2:32 = mem32[stack + frame.c_rim]
                                                if a2:32 ~= 0 then
                                                    a0:32 = res:32
                                                    movi @a1, 0x00FFFFFF
                                                    invoke _paint_blend_over
                                                end
                                                t0:32 = mem32[stack + frame.tx]
                                                t1:32 = mem32[stack + frame.tw]
                                                t0:32 += t1:32
                                                t0:32 -= 1
                                                t1:32 = mem32[stack + frame.cdx]
                                                t0:32 -= t1:32
                                                mem32[sv5 + t0 * 4] = res:32
                                            end
                                        end

                                        t0:32 = mem32[stack + frame.cdx]
                                        t0:32 += 1
                                        mem32[stack + frame.cdx] = t0:32
                                    end
                                end
                            end
                            t0:32 = mem32[stack + frame.cdy]
                            t0:32 += 1
                            mem32[stack + frame.cdy] = t0:32
                        end
                    end

                    sv5:32 = 1               // restore is_active = 1

                    // Subtle rgba(255,255,255,28) left/right rim
                    a0 = surf
                    a1:32 = mem32[stack + frame.tx]
                    a2:32 = 14
                    a3:32 = 1
                    a4:32 = abi.TABBAR_H - 14
                    a5:32 = 28
                    invoke _paint_blend_white_rect

                    a0 = surf
                    a1:32 = mem32[stack + frame.tx]
                    t0:32 = mem32[stack + frame.tw]
                    a1:32 += t0:32
                    a1:32 -= 1
                    a2:32 = 14
                    a3:32 = 1
                    a4:32 = abi.TABBAR_H - 14
                    a5:32 = 28
                    invoke _paint_blend_white_rect

                    // 2px Apple Blue (#0A84FF) top edge indicator inset 6px
                    a3:32 = mem32[stack + frame.tw]
                    a3:32 -= 12
                    if a3:32 >s 0 then
                        a0 = surf
                        a1:32 = mem32[stack + frame.tx]
                        a1:32 += 6
                        a2:32 = 8
                        a4:32 = 2
                        movi @a5, COLOR_ACCENT_CLASSIC_ARGB
                        invoke paint_fill_rect
                    end
                else
                    t0:32 = mem32[stack + frame.tab_hov]
                    if t0:32 ~= 0 then
                        a0 = surf
                        a1:32 = mem32[stack + frame.tx]
                        a1:32 += 2
                        a2:32 = 9
                        a3:32 = mem32[stack + frame.tw]
                        a3:32 -= 4
                        a4:32 = 28
                        a5:32 = 12
                        invoke _paint_blend_white_rect
                    end
                end
            elseif t0:32 == abi.STYLE_MINIMAL then
                // ============================================================
                // STYLE_MINIMAL: Borderless underline tabs
                // ============================================================
                t0:32 = 11
                mem32[stack + frame.title_y] = t0:32
                if sv5:32 ~= 0 then
                    a3:32 = mem32[stack + frame.tw]
                    a3:32 -= 20
                    if a3:32 >s 0 then
                        a0 = surf
                        a1:32 = mem32[stack + frame.tx]
                        a1:32 += 10
                        a2:32 = abi.TABBAR_H - 2
                        a4:32 = 2
                        movi @a5, COLOR_ACCENT_ARGB
                        invoke paint_fill_rect
                    end
                end
            else
                // ============================================================
                // STYLE_TAHOE (tab_count >= 2): 6px Liquid Glass capsules
                // ============================================================
                t0:32 = 11
                mem32[stack + frame.title_y] = t0:32
                if sv5:32 ~= 0 then
                    movi @a5, (18 << 16) | (34 << 8) | 24
                    t0:32 = mem32[stack + frame.chrome_flags]
                    t0:32 &= PAINT_CHROME_FROST
                    if t0:32 ~= 0 then
                        movi @a5, PILL6_FLAG_FROST_TINT | (18 << 16) | (54 << 8) | 36
                    end
                    a0 = surf
                    a1:32 = mem32[stack + frame.tx]
                    a2:32 = 6
                    a3:32 = mem32[stack + frame.tw]
                    a4:32 = 28
                    invoke _paint_blend_pill6
                else
                    t0:32 = mem32[stack + frame.tab_hov]
                    if t0:32 ~= 0 then
                        a0 = surf
                        a1:32 = mem32[stack + frame.tx]
                        a2:32 = 6
                        a3:32 = mem32[stack + frame.tw]
                        a4:32 = 28
                        a5:32 = 10
                        invoke _paint_blend_pill6
                    end
                end
            end

            // ================================================================
            // Common Smart-Shortened Centered Title, Close 'x', and Separators
            // ================================================================
            // Optional Phosphor zoom badge on left of tab when pane is zoomed
            t0:32 = mem32[sv4 + abi.TabPlacement.tab_idx]
            if t0:32 <u abi.MAX_TABS then
                t1 = layout.TabState.SIZE
                t0 *= t1
                t0 += layout.LayoutState.tabs
                t0 += lstate
                t0:32 = mem32[t0 + layout.TabState.zoomed]
                if t0:32 ~= 0 then
                    t1:32 = mem32[stack + frame.tw]
                    if t1:32 >=s 48 then
                        movi @a4, COLOR_ACCENT
                        t0:32 = mem32[stack + frame.style]
                        if t0:32 == abi.STYLE_CLASSIC then
                            movi @a4, COLOR_ACCENT_CLASSIC
                        end
                        a0 = surf
                        a1:32 = mem32[stack + frame.tx]
                        a1:32 += 12
                        a2:32 = mem32[stack + frame.th]
                        a2:32 >>= 1
                        t0:32 = mem32[stack + frame.ty]
                        a2:32 += t0:32
                        a3:32 = icons.ICON_ZOOM
                        invoke _paint_draw_icon
                    end
                end
            end

            // Fetch & draw smart title
            a0 = lstate
            a1:32 = mem32[sv4 + abi.TabPlacement.tab_idx]
            invoke layout.layout_tab_title
            if res ~= 0 then
                a4 = res
                a2:32 = mem32[stack + frame.tw]
                a2:32 -= 32
                if a2:32 >=s abi.GLYPH_W then
                    t0:32 = mem32[stack + frame.style]
                    if t0:32 == abi.STYLE_CLASSIC then
                        if sv5:32 ~= 0 then
                            movi @a5, COLOR_CLASSIC_TAB_ACT
                        else
                            movi @a5, COLOR_CLASSIC_TAB_INACT
                            t1:32 = mem32[stack + frame.tab_hov]
                            if t1:32 ~= 0 then
                                movi @a5, COLOR_CLASSIC_TAB_HOV
                            end
                        end
                    elseif t0:32 == abi.STYLE_MINIMAL then
                        if sv5:32 ~= 0 then
                            movi @a5, COLOR_MINIMAL_TAB_ACT
                        else
                            movi @a5, COLOR_MINIMAL_TAB_INACT
                            t1:32 = mem32[stack + frame.tab_hov]
                            if t1:32 ~= 0 then
                                movi @a5, COLOR_MINIMAL_TAB_HOV
                            end
                        end
                    else
                        if sv5:32 ~= 0 then
                            movi @a5, COLOR_TAHOE_TAB_ACT
                        else
                            movi @a5, COLOR_TAHOE_TAB_INACT
                            t1:32 = mem32[stack + frame.tab_hov]
                            if t1:32 ~= 0 then
                                movi @a5, COLOR_TAHOE_TAB_HOV
                            end
                        end
                    end
                    a0 = surf
                    a1:32 = mem32[stack + frame.tx]
                    a1:32 += 10
                    a3:32 = mem32[stack + frame.title_y]
                    invoke _paint_draw_smart_title
                end
            end

            // Vendored Phosphor 'x' close icon centered in right 22px close zone
            t0:32 = mem32[stack + frame.tw]
            if t0:32 >=s 24 then
                t1:32 = 0
                a0:32 = mem32[stack + frame.style]
                if a0:32 == abi.STYLE_CLASSIC then
                    t1:32 = 1
                elseif sv5:32 ~= 0 then
                    t1:32 = 1
                else
                    a0:32 = mem32[stack + frame.tab_hov]
                    if a0:32 ~= 0 then
                        t1:32 = 1
                    end
                end
                if t1:32 ~= 0 then
                    a0 = surf
                    a1:32 = mem32[stack + frame.tx]
                    a1:32 += t0:32
                    a1:32 -= 11
                    a2:32 = mem32[stack + frame.th]
                    a2:32 >>= 1
                    t1:32 = mem32[stack + frame.ty]
                    a2:32 += t1:32
                    a3:32 = icons.ICON_TAB_CLOSE
                    if sv5:32 ~= 0 then
                        movi @a4, COLOR_TAB_CLOSE_ACT
                        t1:32 = mem32[stack + frame.tab_hov]
                        if t1:32 ~= 0 then
                            movi @a4, COLOR_TAB_CLOSE_ACT_HOV
                        end
                    else
                        movi @a4, COLOR_TAB_CLOSE_INACT
                        t1:32 = mem32[stack + frame.tab_hov]
                        if t1:32 ~= 0 then
                            movi @a4, COLOR_TAB_CLOSE_HOV
                        end
                    end
                    invoke _paint_draw_icon
                end
            end

            // Vertical separator between adjacent inactive tabs (TAHOE & CLASSIC only)
            t0:32 = mem32[stack + frame.style]
            if t0:32 ~= abi.STYLE_MINIMAL then
                if sv5:32 == 0 then
                    t1:32 = sv3:32
                    t1:32 += 1
                    a0:32 = mem32[stack + frame.tab_cnt]
                    if t1:32 <u a0:32 then
                        a0 = abi.TabPlacement.SIZE
                        t1 *= a0
                        addr_stack @a0, frame.tabs
                        a0 += t1
                        t1:32 = mem32[a0 + abi.TabPlacement.is_active]
                        if t1:32 == 0 then
                            a0 = surf
                            a1:32 = mem32[stack + frame.tx]
                            t1:32 = mem32[stack + frame.tw]
                            a1:32 += t1:32
                            a1:32 -= 1
                            a2:32 = 12
                            a3:32 = 1
                            a4:32 = 16
                            a5:32 = 16
                            if t0:32 == abi.STYLE_CLASSIC then
                                a2:32 = 13
                                a4:32 = 17
                                a5:32 = 18
                            end
                            invoke _paint_blend_white_rect
                        end
                    end
                end
            end

            sv3:32 += 1
            goto .tab_lp

        .draw_single_centered:
            // If the single tab has a zoomed split pane, show subtle Phosphor corners-out badge
            t0:32 = mem32[lstate + layout.LayoutState.active_tab]
            if t0:32 <u abi.MAX_TABS then
                t1 = layout.TabState.SIZE
                t0 *= t1
                t0 += layout.LayoutState.tabs
                t0 += lstate
                t0:32 = mem32[t0 + layout.TabState.zoomed]
                if t0:32 ~= 0 then
                    a0 = surf
                    a1:32 = 92
                    a2:32 = 20
                    a3:32 = icons.ICON_ZOOM
                    movi @a4, COLOR_ACCENT
                    invoke _paint_draw_icon
                end
            end

            a0 = lstate
            a1:32 = mem32[lstate + layout.LayoutState.active_tab]
            invoke layout.layout_tab_title
            if res ~= 0 then
                a2:32 = mem32[surf + abi.Surface.width]
                a2:32 -= 128
                if a2:32 >=s abi.GLYPH_W then
                    movi @a5, COLOR_TAHOE_SINGLE_UNF
                    t0:32 = mem32[stack + frame.chrome_flags]
                    t0:32 &= PAINT_CHROME_FOCUSED
                    if t0:32 ~= 0 then
                        movi @a5, COLOR_TAHOE_SINGLE_FOC
                    end
                    a4 = res
                    a0 = surf
                    a1:32 = 84
                    a3:32 = 11
                    invoke _paint_draw_smart_title
                end
            end

        .draw_new_btn:
            // 4. Minimal '+' new-tab button at trailing right
            t0:32 = mem32[surf + abi.Surface.width]
            if t0:32 <s 38 then
                goto .done
            end

            a0 = lstate
            a1:32 = t0:32
            addr_stack @a2, frame.btn_rect
            invoke layout.layout_new_tab_btn_rect

            movi @sv3, COLOR_TAB_NEW_ARGB
            t0:32 = mem32[stack + frame.chrome_flags]
            t0:32 &= PAINT_CHROME_HOVER_NEW
            if t0:32 ~= 0 then
                t0:32 = mem32[stack + frame.style]
                if t0:32 == abi.STYLE_TAHOE then
                    a0 = surf
                    a1:32 = mem32[stack + frame.btn_rect + abi.Rect.x]
                    a2:32 = mem32[stack + frame.btn_rect + abi.Rect.y]
                    a3:32 = mem32[stack + frame.btn_rect + abi.Rect.w]
                    a4:32 = mem32[stack + frame.btn_rect + abi.Rect.h]
                    movi @a5, (14 << 16) | (24 << 8) | 22
                    invoke _paint_blend_pill6
                else
                    a0 = surf
                    a1:32 = mem32[stack + frame.btn_rect + abi.Rect.x]
                    a1:32 += 2
                    a2:32 = mem32[stack + frame.btn_rect + abi.Rect.y]
                    a2:32 += 2
                    a3:32 = mem32[stack + frame.btn_rect + abi.Rect.w]
                    a3:32 -= 4
                    a4:32 = mem32[stack + frame.btn_rect + abi.Rect.h]
                    a4:32 -= 4
                    a5:32 = 20
                    invoke _paint_blend_white_rect
                end
                movi @sv3, COLOR_TAB_NEW_HOV_ARGB
            end

            // Vendored Phosphor '+' icon centered in btn_rect
            sv4:32 = mem32[stack + frame.btn_rect + abi.Rect.w]
            sv4:32 >>= 1
            t0:32 = mem32[stack + frame.btn_rect + abi.Rect.x]
            sv4:32 += t0:32
            sv5:32 = mem32[stack + frame.btn_rect + abi.Rect.h]
            sv5:32 >>= 1
            t0:32 = mem32[stack + frame.btn_rect + abi.Rect.y]
            sv5:32 += t0:32

            a0 = surf
            a1:32 = sv4:32
            a2:32 = sv5:32
            a3:32 = icons.ICON_TAB_NEW
            a4:32 = sv3:32
            a4:32 &= 0x00FFFFFF
            invoke _paint_draw_icon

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

            // Select 10px tables for STYLE_CLASSIC, 12px tables for STYLE_TAHOE / STYLE_MINIMAL
            t0:32 = a3:32
            t0:32 >>= PAINT_FRAME_STYLE_SHIFT
            t0:32 &= 3
            if t0:32 == abi.STYLE_CLASSIC then
                t0:32 = 10
                mem32[stack + frame.rad] = t0:32
                addr.near @t0, paint_corner10_mask
                mem64[stack + frame.mask_tbl] = t0
                addr.near @t0, paint_corner10_dark
                mem64[stack + frame.dark_tbl] = t0
                addr.near @t0, paint_corner10_rim
                mem64[stack + frame.rim_tbl] = t0
            else
                t0:32 = 12
                mem32[stack + frame.rad] = t0:32
                addr.near @t0, paint_corner12_mask
                mem64[stack + frame.mask_tbl] = t0
                addr.near @t0, paint_corner12_dark
                mem64[stack + frame.dark_tbl] = t0
                addr.near @t0, paint_corner12_rim
                mem64[stack + frame.rim_tbl] = t0
            end

            // Straight span lengths: sv4 = rad, sv5 = horiz_w = w - 2*rad
            sv4:32 = mem32[stack + frame.rad]
            sv5:32 = sv2:32
            sv5:32 -= sv4:32
            sv5:32 -= sv4:32

            // sv1 = outer dark contrast stroke
            movi @sv1, (110 << 24) | COLOR_FRAME_DARK_STROKE
            t0:32 = mem32[stack + frame.is_frost]
            if t0:32 ~= 0 then
                movi @sv1, (132 << 24) | COLOR_FRAME_DARK_FROST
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
        let a4 @ abi.arg4, a5 @ abi.arg5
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

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, locals(proc_buf: u8[720], clip: abi.Rect, surf: u64, scr_ptr: u64, pane: u64, flags: u32, style: u32, scale: u32, cell_w: u32, cell_h: u32, def_bg_rgb: u32, def_fg_rgb: u32, cur_argb: u32, def_bg_argb: u32, do_full: u32, draw_cur: u32, dim_pane: u32, grid_x: i32, grid_y: i32, pane_r: i32, pane_b: i32, row_idx: u32, col_idx: u32, row_y: i32, cell_x: i32, cur_fg: u32, cur_bg: u32, cur_attrs: u32, cur_cp: u32, is_cur_cell: u32), align 16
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

            t0:32 = abi.CELL_W
            t0:32 *= a5:32
            mem32[stack + frame.cell_w] = t0:32
            t0:32 = abi.CELL_H
            t0:32 *= a5:32
            mem32[stack + frame.cell_h] = t0:32

            // Store pane clip rect & right/bottom bounds
            t0:32 = mem32[a2 + abi.Rect.x]
            mem32[stack + frame.clip + abi.Rect.x] = t0:32
            t1:32 = t0:32
            t1:32 += abi.PANE_PAD_X
            mem32[stack + frame.grid_x] = t1:32
            t1:32 = mem32[a2 + abi.Rect.w]
            mem32[stack + frame.clip + abi.Rect.w] = t1:32
            t0:32 += t1:32
            mem32[stack + frame.pane_r] = t0:32

            t0:32 = mem32[a2 + abi.Rect.y]
            mem32[stack + frame.clip + abi.Rect.y] = t0:32
            t1:32 = t0:32
            t1:32 += abi.PANE_PAD_Y
            mem32[stack + frame.grid_y] = t1:32
            t1:32 = mem32[a2 + abi.Rect.h]
            mem32[stack + frame.clip + abi.Rect.h] = t1:32
            t0:32 += t1:32
            mem32[stack + frame.pane_b] = t0:32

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

            // Style-specific default BG, FG & cursor palette
            t1:32 = mem32[stack + frame.style]
            if t1:32 == abi.STYLE_CLASSIC then
                movi @a0, COLOR_BG_CLASSIC
                mem32[stack + frame.def_bg_rgb] = a0:32
                movi @t1, COLOR_FG_CLASSIC
                mem32[stack + frame.def_fg_rgb] = t1:32
                movi @t1, COLOR_CURSOR_CLASSIC
                mem32[stack + frame.cur_argb] = t1:32
            elseif t1:32 == abi.STYLE_MINIMAL then
                movi @a0, COLOR_BG_MINIMAL
                mem32[stack + frame.def_bg_rgb] = a0:32
                movi @t1, COLOR_FG_MINIMAL
                mem32[stack + frame.def_fg_rgb] = t1:32
                movi @t1, COLOR_CURSOR_ARGB
                mem32[stack + frame.cur_argb] = t1:32
            else
                movi @a0, COLOR_BG_TAHOE
                if t0:32 ~= 0 then
                    movi @a0, 0x00121319
                end
                mem32[stack + frame.def_bg_rgb] = a0:32
                movi @t1, COLOR_FG_TAHOE
                mem32[stack + frame.def_fg_rgb] = t1:32
                movi @t1, COLOR_CURSOR_ARGB
                mem32[stack + frame.cur_argb] = t1:32
            end

            a1:32 = a3:32                   // bg_alpha
            invoke paint_premul_rgb
            mem32[stack + frame.def_bg_argb] = res:32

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

            // If full repaint, clear entire pane rect
            t0:32 = mem32[stack + frame.do_full]
            if t0:32 ~= 0 then
                a0 = mem64[stack + frame.surf]
                t1 = mem64[stack + frame.pane]
                a1:32 = mem32[t1 + abi.Rect.x]
                a2:32 = mem32[t1 + abi.Rect.y]
                a3:32 = mem32[t1 + abi.Rect.w]
                a4:32 = mem32[t1 + abi.Rect.h]
                a5:32 = mem32[stack + frame.def_bg_argb]
                invoke paint_fill_rect
            end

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

            // Focused block cursor overrides fg/bg
            t0:32 = 0
            if fg_tmp:32 ~= 0 then
                t1:32 = mem32[stack + frame.flags]
                t1:32 &= PAINT_FLAG_WIN_FOCUSED
                if t1:32 ~= 0 then
                    t1:32 = mem8[scr + screen.Screen.cursor_style]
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
                        a1:32 = 1
                        a2:32 = sv3:32
                        invoke paint_resolve_color
                        fg_tmp:32 = res:32
                    end

                    a0:32 = mem32[cell_ptr + abi.Cell.bg]
                    movi @t1, abi.COLOR_DEFAULT
                    if a0:32 == t1:32 then
                        res:32 = mem32[stack + frame.def_bg_argb]
                    else
                        a1:32 = 0
                        a2:32 = 0
                        invoke paint_resolve_color
                        res:32 |= 0xFF000000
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

                // Apply ATTR_DIM or inactive-pane dimming to fg_tmp
                t0:32 = attrs:32
                t0:32 &= abi.ATTR_DIM
                t1:32 = mem32[stack + frame.dim_pane]
                t0:32 |= t1:32
                if t0:32 ~= 0 then
                    a0:32 = fg_tmp:32
                    invoke _paint_dim_rgb
                    fg_tmp:32 = res:32
                end
                mem32[stack + frame.cur_fg] = fg_tmp:32
            end

            // Clipped cell background fill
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

            // Draw glyph unless ATTR_HIDDEN or blank or continuation cell (width==0)
            t0:32 = attrs:32
            t0:32 &= abi.ATTR_HIDDEN
            if t0:32 == 0 then
                t0:32 = mem8[cell_ptr + abi.Cell.width]
                if t0:32 ~= 0 then
                    a0:32 = mem32[stack + frame.cur_cp]
                    if a0:32 ~= 0 then
                        if a0:32 ~= ' ' then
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
            // STYLE_CLASSIC only: 2px Apple Blue (#0A84FF) active split-pane top indicator
            t0:32 = mem32[stack + frame.style]
            if t0:32 == abi.STYLE_CLASSIC then
                t0:32 = mem32[stack + frame.flags]
                t1:32 = PAINT_FLAG_ACTIVE_PANE | PAINT_FLAG_MULTI_PANE
                t0:32 &= t1:32
                if t0:32 == t1:32 then
                    a0 = mem64[stack + frame.surf]
                    t1 = mem64[stack + frame.pane]
                    a1:32 = mem32[t1 + abi.Rect.x]
                    a2:32 = mem32[t1 + abi.Rect.y]
                    a3:32 = mem32[t1 + abi.Rect.w]
                    a4:32 = 2
                    movi @a5, COLOR_ACCENT_CLASSIC_ARGB
                    invoke paint_fill_rect
                end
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
