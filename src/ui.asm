// src/ui.asm — Layer 2: Reusable Mavericks / Rex Native-DPI UI Widget Framework
// Powered by Kyogre upstream std/gfx/blit.asm (4x4 SSAA rounded rects, discs, gamma masks)
// and std/gfx/ttf.asm (native-DPI proportional Segoe UI / Sans + monospace glyph caches).
// Zero syscalls, zero globals, dual-arch portable (sysv_x64 + aapcs64) with proven contracts.

if_arch x86
    bits 64
end

import "std/gfx/blit.asm" as blit
import "std/gfx/ttf.asm" as sttf
import "abi.asm" as abi
import "font.asm" as font
import "svg.asm" as svg

// ============================================================================
// Constants & Caller-Owned Context Struct
// ============================================================================

UI_BTN_ACTIVE = 1 << 0          // accent-filled primary button
UI_BTN_HOVER  = 1 << 1          // subtle hover state
UI_BTN_THUMB  = 1 << 2          // elevated segmented-control thumb
UI_BTN_SUBTLE = 1 << 3          // transparent when idle

// Pixel-snapped geometric icon IDs (zero subpixel blur at 96/120/144/192 DPI)
UI_ICO_CLOSE    = 0
UI_ICO_PLUS     = 1
UI_ICO_MIN      = 2
UI_ICO_MAX      = 3
UI_ICO_RESTORE  = 4
UI_ICO_SPLIT_V  = 5
UI_ICO_SPLIT_H  = 6
UI_ICO_ZOOM     = 7
UI_ICO_UNZOOM   = 8
UI_ICO_SLIDERS  = 9
UI_ICO_TERMINAL = 10
UI_ICO_LAYERS   = 11
UI_ICO_PALETTE  = 12
UI_ICO_KEYS     = 13
UI_ICO_TYPE     = 14
UI_ICO_COUNT    = 15

// elementary OS sculpted Dark Slate luminance hierarchy
UI_DARK_PANEL_BG = 0x001E222B
UI_DARK_HDR_TOP  = 0x00252933
UI_DARK_HDR_BOT  = 0x00171A21
UI_DARK_WELL_BG  = 0x0013161C
UI_DARK_FG_PRI   = 0x00ECEFF4
UI_DARK_FG_SEC   = 0x009099A8
UI_DARK_GUTTER   = 0x00161920
UI_DARK_CARD_BG  = 0x00242934
UI_DARK_THUMB_BG = 0x003A4150

// elementary OS sculpted Silver-Ivory Light luminance hierarchy
UI_LITE_PANEL_BG = 0x00F7F8FA
UI_LITE_HDR_TOP  = 0x00F7F8FB
UI_LITE_HDR_BOT  = 0x00E3E5EC
UI_LITE_WELL_BG  = 0x00DFE1EA
UI_LITE_FG_PRI   = 0x00171A21
UI_LITE_FG_SEC   = 0x005B6372
UI_LITE_GUTTER   = 0x00EEF0F5
UI_LITE_CARD_BG  = 0x00FFFFFF
UI_LITE_THUMB_BG = 0x00FFFFFF

struct UiContext
    blit:     blit.BlitSurface      // +0..39  (40B)
    surf:     u64                   // +40     *abi.Surface
    ttf:      u64                   // +48     *sttf.TtfFont (monospace fallback)
    ui_ttf:   u64                   // +56     *sttf.TtfFont (proportional system UI font: Segoe UI)
    dpi:      u32                   // +64     96..480 (96=100%, 144=150%, 192=200%)
    accent:   u32                   // +68     0x00RRGGBB
    is_light: u32                   // +72     0=dark Mavericks, 1=Rex/Mavericks Silver Light
    bg_alpha: u32                   // +76
    panel_bg: u32                   // +80
    hdr_top:  u32                   // +84
    hdr_bot:  u32                   // +88
    well_bg:  u32                   // +92
    fg_pri:   u32                   // +96
    fg_sec:   u32                   // +100
    thumb_bg: u32                   // +104
    _pad0:    u32                   // +108
end
assert UiContext.SIZE == 112
assert UiContext.blit == 0
assert UiContext.surf == 40
assert UiContext.ttf == 48
assert UiContext.ui_ttf == 56
assert UiContext.dpi == 64

// ============================================================================
// Machine-Checkable Contracts
// ============================================================================

contract ui_dpi_from_flags
    inputs    abi.arg0
    outputs   abi.ret0
    clobbers  flags
    stack_max 0
    stack_net 0
end

contract _ui_udiv32
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.arg2, flags
    stack_max 0
    stack_net 0
end

contract ui_dp
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.t0, abi.t1, flags
    stack_max 32
    stack_net 0
end

contract ui_lerp_rgb
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 0
    stack_net 0
end

contract ui_ctx_init
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4
    outputs   none
    clobbers  abi.ret0, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.t0, abi.t1, flags
    stack_max 64
    stack_net 0
end

contract _ui_font_dims
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0, abi.ret1
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.t0, abi.t1, flags
    stack_max 64
    stack_net 0
end

contract _ui_glyph_adv
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 256
    stack_net 0
end

contract ui_measure_text
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3
    outputs   abi.ret0
    clobbers  abi.ret1, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 384
    stack_net 0
end

contract ui_vgrad_rect
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5
    outputs   none
    clobbers  abi.ret0, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 224
    stack_net 0
end

contract ui_round_card
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5
    outputs   none
    clobbers  abi.ret0, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 448
    stack_net 0
end

contract ui_well
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   none
    clobbers  abi.ret0, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 384
    stack_net 0
end

contract ui_text
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5
    outputs   none
    clobbers  abi.ret0, abi.ret1, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 960
    stack_net 0
end

contract ui_text_clipped
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5
    outputs   none
    clobbers  abi.ret0, abi.ret1, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 1152
    stack_net 0
end

contract ui_button
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3
    outputs   none
    clobbers  abi.ret0, abi.ret1, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 1152
    stack_net 0
end

contract ui_swatch
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3
    outputs   none
    clobbers  abi.ret0, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 448
    stack_net 0
end

contract ui_slider
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4
    outputs   none
    clobbers  abi.ret0, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 512
    stack_net 0
end

contract ui_px_icon
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5
    outputs   none
    clobbers  abi.ret0, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 384
    stack_net 0
end

contract ui_icon_close
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4
    outputs   none
    clobbers  abi.ret0, abi.ret1, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 512
    stack_net 0
end

contract ui_icon_plus
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4
    outputs   none
    clobbers  abi.ret0, abi.ret1, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 512
    stack_net 0
end

contract ui_icon_sliders
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4
    outputs   none
    clobbers  abi.ret0, abi.ret1, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 512
    stack_net 0
end

contract ui_app_badge
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4
    outputs   none
    clobbers  abi.ret0, abi.ret1, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 640
    stack_net 0
end

contract ui_pane_actions
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3
    outputs   none
    clobbers  abi.ret0, abi.ret1, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 768
    stack_net 0
end

contract ui_panel
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3
    outputs   none
    clobbers  abi.ret0, abi.ret1, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 9216
    stack_net 0
end

contract ui_jewel_disc
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4
    outputs   none
    clobbers  abi.ret0, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 384
    stack_net 0
end

contract ui_divider
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3
    outputs   none
    clobbers  abi.ret0, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 160
    stack_net 0
end

contract ui_toggle_switch
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4
    outputs   none
    clobbers  abi.ret0, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 640
    stack_net 0
end

contract ui_text_input
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4
    outputs   none
    clobbers  abi.ret0, abi.ret1, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 1280
    stack_net 0
end

contract ui_spinbox
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4
    outputs   none
    clobbers  abi.ret0, abi.ret1, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 1280
    stack_net 0
end

contract ui_hex_input
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4
    outputs   none
    clobbers  abi.ret0, abi.ret1, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 1408
    stack_net 0
end

// ============================================================================
// Implementation
// ============================================================================

region text, align=16

// 1. ui_dpi_from_flags(arg0=ui_flags_u32) -> ret0=dpi (96..480)
ui_dpi_from_flags:
    do
        let uif @ abi.arg0, res @ abi.ret0
        res:32 = uif:32
        res:32 >>= abi.UI_DPI_SHIFT
        res:32 &= 0x1FF
        if res:32 <u 96 then
            res:32 = 96
        end
        if res:32 >u 480 then
            res:32 = 480
        end
        ret
    end

// _ui_udiv32(arg0=num_u32, arg1=den_u32) -> ret0=num/den
_ui_udiv32:
    do
        let num @ abi.arg0, den @ abi.arg1, res @ abi.ret0
        if den:32 == 0 then
            res:32 = 0
            ret
        end
        res:32 = num:32
        if_arch x86
            xor edx, edx
            div @den:32
        elseif_arch aarch64
            udiv @res:32, @res:32, @den:32
        end
        ret
    end

// 2. ui_dp(arg0=logical_px_i32, arg1=dpi_u32) -> ret0=physical_px_i32
ui_dp:
    do
        let px @ abi.arg0, dpi @ abi.arg1
        let t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0

        if dpi:32 <=u 96 then
            res:32 = px:32
            ret
        end
        if px:32 == 0 then
            res:32 = 0
            ret
        end
        frame save abi.lr, align 16
            t1:32 = 0
            t0:32 = px:32
            if t0:32 <s 0 then
                t1:32 = 1
                t0:32 = -t0:32
            end
            t0:32 *= dpi:32
            t0:32 += 48
            px:32 = t0:32
            dpi:32 = 96
            invoke _ui_udiv32
            if t1:32 ~= 0 then
                res:32 = -res:32
            end
        end
        ret
    end

// 3. ui_lerp_rgb(arg0=rgb0, arg1=rgb1, arg2=t_0_255) -> ret0=0x00RRGGBB
ui_lerp_rgb:
    do
        let c0 @ abi.arg0, c1 @ abi.arg1, t @ abi.arg2
        let inv @ abi.arg3, r @ abi.arg4, g @ abi.arg5
        let t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0

        inv:32 = 255
        inv:32 -= t:32

        t0:32 = c0:32
        t0:32 >>= 16
        t0:32 &= 0xFF
        t0:32 *= inv:32
        t1:32 = c1:32
        t1:32 >>= 16
        t1:32 &= 0xFF
        t1:32 *= t:32
        t0:32 += t1:32
        t0:32 += 127
        t0:32 >>= 8
        r:32 = t0:32
        r:32 <<= 16

        t0:32 = c0:32
        t0:32 >>= 8
        t0:32 &= 0xFF
        t0:32 *= inv:32
        t1:32 = c1:32
        t1:32 >>= 8
        t1:32 &= 0xFF
        t1:32 *= t:32
        t0:32 += t1:32
        t0:32 += 127
        t0:32 >>= 8
        g:32 = t0:32
        g:32 <<= 8

        t0:32 = c0:32
        t0:32 &= 0xFF
        t0:32 *= inv:32
        t1:32 = c1:32
        t1:32 &= 0xFF
        t1:32 *= t:32
        t0:32 += t1:32
        t0:32 += 127
        t0:32 >>= 8

        res:32 = r:32
        res:32 |= g:32
        res:32 |= t0:32
        ret
    end

// 4. ui_ctx_init(arg0=UiContext*, arg1=abi.Surface*, arg2=ui_flags_u32, arg3=accent_rgb, arg4=bg_alpha)
ui_ctx_init:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4
        let t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0
        let s_ctx @ abi.s0, s_surf @ abi.s1, s_uif @ abi.s2

        frame save abi.lr, abi.s0, abi.s1, abi.s2, align 16
            s_ctx = a0
            s_surf = a1
            s_uif:32 = a2:32

            mem64[s_ctx + UiContext.surf] = s_surf
            mem32[s_ctx + UiContext.accent] = a3:32
            mem32[s_ctx + UiContext.bg_alpha] = a4:32

            // Extract monospace ttf & proportional ui_ttf from Surface.font_atlas
            t0 = 0
            t1 = 0
            if s_surf ~= 0 then
                a0 = mem64[s_surf + abi.Surface.font_atlas]
                if a0 ~= 0 then
                    movi @a1, abi.FontAtlas.ttf_font
                    t0 = mem64[a0 + a1]
                    movi @a1, abi.FontAtlas.ui_ttf
                    t1 = mem64[a0 + a1]
                end
            end
            mem64[s_ctx + UiContext.ttf] = t0
            mem64[s_ctx + UiContext.ui_ttf] = t1

            a0:32 = s_uif:32
            invoke ui_dpi_from_flags
            mem32[s_ctx + UiContext.dpi] = res:32

            if s_surf ~= 0 then
                a0 = s_ctx
                a1 = mem64[s_surf + abi.Surface.pixels]
                a2:32 = mem32[s_surf + abi.Surface.width]
                a3:32 = mem32[s_surf + abi.Surface.height]
                a4:32 = mem32[s_surf + abi.Surface.stride_bytes]
                a4:32 >>= 2
                invoke blit.blit_surface_init
            end

            t0:32 = s_uif:32
            t0:32 &= abi.UI_THEME_MASK
            t0:32 >>= abi.UI_THEME_SHIFT
            if t0:32 == abi.THEME_LIGHT then
                t1:32 = 1
                mem32[s_ctx + UiContext.is_light] = t1:32
                movi @t1, UI_LITE_PANEL_BG
                mem32[s_ctx + UiContext.panel_bg] = t1:32
                movi @t1, UI_LITE_HDR_TOP
                mem32[s_ctx + UiContext.hdr_top] = t1:32
                movi @t1, UI_LITE_HDR_BOT
                mem32[s_ctx + UiContext.hdr_bot] = t1:32
                movi @t1, UI_LITE_WELL_BG
                mem32[s_ctx + UiContext.well_bg] = t1:32
                movi @t1, UI_LITE_FG_PRI
                mem32[s_ctx + UiContext.fg_pri] = t1:32
                movi @t1, UI_LITE_FG_SEC
                mem32[s_ctx + UiContext.fg_sec] = t1:32
                movi @t1, UI_LITE_THUMB_BG
                mem32[s_ctx + UiContext.thumb_bg] = t1:32
            else
                t1:32 = 0
                mem32[s_ctx + UiContext.is_light] = t1:32
                movi @t1, UI_DARK_PANEL_BG
                mem32[s_ctx + UiContext.panel_bg] = t1:32
                movi @t1, UI_DARK_HDR_TOP
                mem32[s_ctx + UiContext.hdr_top] = t1:32
                movi @t1, UI_DARK_HDR_BOT
                mem32[s_ctx + UiContext.hdr_bot] = t1:32
                movi @t1, UI_DARK_WELL_BG
                mem32[s_ctx + UiContext.well_bg] = t1:32
                movi @t1, UI_DARK_FG_PRI
                mem32[s_ctx + UiContext.fg_pri] = t1:32
                movi @t1, UI_DARK_FG_SEC
                mem32[s_ctx + UiContext.fg_sec] = t1:32
                movi @t1, UI_DARK_THUMB_BG
                mem32[s_ctx + UiContext.thumb_bg] = t1:32
            end
        end
        ret
    end

// _ui_font_dims(arg0=UiContext*, arg1=size_sel_u32) -> ret0=phys_gw, ret1=phys_gh
// Computes exact 1:1 aspect-ratio-preserving (gw, gh) for proportional UI font or mono fallback.
// size_sel: 0 = 12pt UI (16dp box), 1 = 13pt Title (18dp box), 2 = 11pt Footer (14dp box)
_ui_font_dims:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1
        let t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0, res1 @ abi.ret1
        let ctx @ abi.s0, s_ttf @ abi.s1, gh_s @ abi.s2

        frame save abi.lr, abi.s0, abi.s1, abi.s2, align 16
            ctx = a0
            s_ttf = mem64[ctx + UiContext.ui_ttf]
            if s_ttf == 0 then
                s_ttf = mem64[ctx + UiContext.ttf]
            end
            if s_ttf == 0 then
                res:32 = abi.GLYPH_W
                res1:32 = abi.GLYPH_H
                goto .done
            end

            // Target logical em-box height: 0 -> 15dp (~12pt), 1 -> 17dp (~13pt), 2 -> 13dp (~10.5pt)
            a0:32 = 15
            if a1:32 == 1 then
                a0:32 = 17
            elseif a1:32 == 2 then
                a0:32 = 13
            end
            a1:32 = mem32[ctx + UiContext.dpi]
            invoke ui_dp
            if res:32 >u 60 then
                res:32 = 60
            end
            gh_s:32 = res:32

            // Exact 1:1 aspect-preserving gw = (adv_width * gh + em_h/2) / em_h
            t0:32 = mem32[s_ttf + sttf.TtfFont.ascent]
            t1:32 = mem32[s_ttf + sttf.TtfFont.descent]
            t0:32 -= t1:32                  // em_h = ascent - descent (descent <= 0)
            if t0:32 <s 64 then
                t0:32 = mem32[s_ttf + sttf.TtfFont.upem]
            end
            a0:32 = mem32[s_ttf + sttf.TtfFont.adv_width]
            a0:32 *= gh_s:32
            t1:32 = t0:32
            t1:32 >>= 1
            a0:32 += t1:32
            a1:32 = t0:32
            invoke _ui_udiv32
            if res:32 <u 4 then
                res:32 = 4
            end
            if res:32 >u 32 then
                res:32 = 32
            end
            res1:32 = gh_s:32
        .done:
        end
        ret
    end

// _ui_glyph_adv(arg0=*sttf.TtfFont, arg1=cp_u32, arg2=phys_gw) -> ret0=advance_px
// Reads exact proportional character advance from TrueType hmtx table!
_ui_glyph_adv:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2
        let t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0
        let f_s @ abi.s0, gw_s @ abi.s1

        frame save abi.lr, abi.s0, abi.s1, align 16
            f_s = a0
            gw_s:32 = a2:32
            if f_s == 0 then
                res:32 = gw_s:32
                goto .done
            end

            invoke sttf.ttf_cmap_lookup
            t0:32 = mem32[f_s + sttf.TtfFont.num_hmetrics]
            if t0:32 == 0 then
                res:32 = gw_s:32
                goto .done
            end
            if res:32 >=u t0:32 then
                res:32 = t0:32
                res:32 -= 1
            end
            t0 = res
            t0 <<= 2
            t1:32 = mem32[f_s + sttf.TtfFont.hmtx_off]
            t0 += t1
            t1 = mem64[f_s + sttf.TtfFont.size]
            if t0 >=u t1 then
                res:32 = gw_s:32
                goto .done
            end
            t1 = mem64[f_s + sttf.TtfFont.data]
            t0 += t1
            // Big-endian u16 advanceWidth
            a0:32 = mem8[t0 + 0]
            a0:32 <<= 8
            a1:32 = mem8[t0 + 1]
            a0:32 |= a1:32

            // adv_px = (adv_fu * phys_gw + adv_M / 2) / adv_M
            a1:32 = mem32[f_s + sttf.TtfFont.adv_width]
            if a1:32 == 0 then
                res:32 = gw_s:32
                goto .done
            end
            a0:32 *= gw_s:32
            t0:32 = a1:32
            t0:32 >>= 1
            a0:32 += t0:32
            invoke _ui_udiv32
            if res:32 <u 2 then
                res:32 = 2
            end
        .done:
        end
        ret
    end

// ui_measure_text(arg0=UiContext*, arg1=str_ptr, arg2=len_u32, arg3=size_sel_u32) -> ret0=width_px
ui_measure_text:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let t0 @ abi.t0, res @ abi.ret0, res1 @ abi.ret1
        let ctx @ abi.s0, str_p @ abi.s1, rem @ abi.s2, total @ abi.s3, gw_s @ abi.s4, f_s @ abi.s5

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, align 16
            total:32 = 0
            if a0 == 0 then
                goto .done
            end
            if a1 == 0 then
                goto .done
            end
            if a2:32 <=s 0 then
                goto .done
            end

            ctx = a0
            str_p = a1
            rem:32 = a2:32
            f_s = mem64[ctx + UiContext.ui_ttf]
            if f_s == 0 then
                f_s = mem64[ctx + UiContext.ttf]
            end

            a0 = ctx
            a1:32 = a3:32
            invoke _ui_font_dims
            gw_s:32 = res:32

            if f_s == 0 then
                total:32 = rem:32
                total:32 *= gw_s:32
                goto .done
            end

            // Check if monospace fallback (ui_ttf == 0)
            t0 = mem64[ctx + UiContext.ui_ttf]
            if t0 == 0 then
                total:32 = rem:32
                total:32 *= gw_s:32
                goto .done
            end

            while rem:32 ~= 0 do
                a1:32 = mem8[str_p]
                a0 = f_s
                a2:32 = gw_s:32
                invoke _ui_glyph_adv
                total:32 += res:32
                str_p += 1
                rem:32 -= 1
            end

        .done:
            res:32 = total:32
        end
        ret
    end

// 5. ui_vgrad_rect(arg0=UiContext*, arg1=x, arg2=y, arg3=dims_wh=(h<<16)|w,
//                  arg4=(alpha<<24)|top_rgb, arg5=bot_rgb)
ui_vgrad_rect:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
        let t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0
        let ctx @ abi.s0, rx @ abi.s1, ry @ abi.s2, rw @ abi.s3, rh @ abi.s4, row @ abi.s5

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, locals(top_rgb: u32, bot_rgb: u32, alp: u32), align 16
            ctx = a0
            rx:32 = a1:32
            ry:32 = a2:32
            rw:32 = a3:32
            rw:32 &= 0xFFFF
            rh:32 = a3:32
            rh:32 >>= 16
            rh:32 &= 0xFFFF
            t0:32 = a4:32
            t0:32 &= 0x00FFFFFF
            mem32[stack + frame.top_rgb] = t0:32
            t0:32 = a4:32
            t0:32 >>= 24
            t0:32 &= 0xFF
            mem32[stack + frame.alp] = t0:32
            mem32[stack + frame.bot_rgb] = a5:32

            if rw:32 <=s 0 then
                goto .done
            end
            if rh:32 <=s 0 then
                goto .done
            end

            row:32 = 0
            while row:32 <u rh:32 do
                if rh:32 <=u 1 then
                    a2:32 = 0
                else
                    t0:32 = row:32
                    t1:32 = 255
                    t0:32 *= t1:32
                    a0:32 = t0:32
                    a1:32 = rh:32
                    a1:32 -= 1
                    invoke _ui_udiv32
                    a2:32 = res:32
                end

                a0:32 = mem32[stack + frame.top_rgb]
                a1:32 = mem32[stack + frame.bot_rgb]
                invoke ui_lerp_rgb
                // Subtle elementary OS anodized micro-texture (+2 / -1 / +1 / 0 per scanline)
                t0:32 = mem32[stack + frame.top_rgb]
                t1:32 = mem32[stack + frame.bot_rgb]
                if t0:32 ~= t1:32 then
                    t0:32 = row:32
                    t0:32 &= 3
                    if t0:32 == 0 then
                        // Nudge RGB +2 (clamped per channel via ui_lerp_rgb toward white by t=3)
                        a0:32 = res:32
                        movi @a1, 0x00FFFFFF
                        a2:32 = 3
                        invoke ui_lerp_rgb
                    elseif t0:32 == 1 then
                        // Nudge RGB -2 toward black by t=4
                        a0:32 = res:32
                        a1:32 = 0
                        a2:32 = 4
                        invoke ui_lerp_rgb
                    elseif t0:32 == 2 then
                        // Nudge RGB +1 toward white by t=2
                        a0:32 = res:32
                        movi @a1, 0x00FFFFFF
                        a2:32 = 2
                        invoke ui_lerp_rgb
                    end
                end
                a0:32 = res:32
                a1:32 = mem32[stack + frame.alp]
                invoke blit.premul_rgb

                a5:32 = res:32
                a0 = ctx
                a1:32 = rx:32
                a2:32 = ry:32
                a2:32 += row:32
                a3:32 = rw:32
                a4:32 = 1
                invoke blit.fill_rect
                row:32 += 1
            end
        .done:
        end
        ret
    end

// 6. ui_round_card(arg0=UiContext*, arg1=abi.Rect*, arg2=radius_px, arg3=fill_premul,
//                  arg4=border_premul, arg5=shadow_alpha)
ui_round_card:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
        let t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0
        let ctx @ abi.s0, rx @ abi.s1, ry @ abi.s2, rw @ abi.s3, rh @ abi.s4, rad @ abi.s5

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, locals(fill_p: u32, bdr_p: u32, sh_a: u32), align 16
            ctx = a0
            rx:32 = mem32[a1 + abi.Rect.x]
            ry:32 = mem32[a1 + abi.Rect.y]
            rw:32 = mem32[a1 + abi.Rect.w]
            rh:32 = mem32[a1 + abi.Rect.h]
            rad:32 = a2:32
            mem32[stack + frame.fill_p] = a3:32
            mem32[stack + frame.bdr_p] = a4:32
            mem32[stack + frame.sh_a] = a5:32

            if rw:32 <=s 2 then
                goto .done
            end
            if rh:32 <=s 2 then
                goto .done
            end

            // Silky 5-layer feathered macOS Gaussian-style drop shadow (zero hard offset slabs!)
            t0:32 = mem32[stack + frame.sh_a]
            if t0:32 ~= 0 then
                // Layer 1 (outermost soft halo: alpha = sh_a / 14)
                a0:32 = 0
                a1:32 = t0:32
                a1:32 >>= 4
                if a1:32 <u 4 then
                    a1:32 = 4
                end
                invoke blit.premul_rgb
                a5:32 = res:32
                a0 = ctx
                a1:32 = rx:32
                a1:32 -= 10
                a2:32 = ry:32
                a2:32 -= 2
                a3:32 = rh:32
                a3:32 += 18
                a3:32 <<= 16
                t1:32 = rw:32
                t1:32 += 20
                a3:32 |= t1:32
                a4:32 = rad:32
                a4:32 += 8
                invoke blit.fill_round_rect_aa

                // Layer 2 (wide ambient: alpha = sh_a / 10)
                a0:32 = 0
                a1:32 = mem32[stack + frame.sh_a]
                a1:32 >>= 3
                invoke blit.premul_rgb
                a5:32 = res:32
                a0 = ctx
                a1:32 = rx:32
                a1:32 -= 7
                a2:32 = ry:32
                a2:32 -= 1
                a3:32 = rh:32
                a3:32 += 13
                a3:32 <<= 16
                t1:32 = rw:32
                t1:32 += 14
                a3:32 |= t1:32
                a4:32 = rad:32
                a4:32 += 6
                invoke blit.fill_round_rect_aa

                // Layer 3 (mid-soft: alpha = sh_a / 6)
                a0:32 = 0
                a1:32 = mem32[stack + frame.sh_a]
                a1:32 >>= 3
                a1:32 += 4
                invoke blit.premul_rgb
                a5:32 = res:32
                a0 = ctx
                a1:32 = rx:32
                a1:32 -= 4
                a2:32 = ry:32
                a3:32 = rh:32
                a3:32 += 8
                a3:32 <<= 16
                t1:32 = rw:32
                t1:32 += 8
                a3:32 |= t1:32
                a4:32 = rad:32
                a4:32 += 4
                invoke blit.fill_round_rect_aa

                // Layer 4 (near penumbra: alpha = sh_a / 4)
                a0:32 = 0
                a1:32 = mem32[stack + frame.sh_a]
                a1:32 >>= 2
                invoke blit.premul_rgb
                a5:32 = res:32
                a0 = ctx
                a1:32 = rx:32
                a1:32 -= 2
                a2:32 = ry:32
                a2:32 += 1
                a3:32 = rh:32
                a3:32 += 4
                a3:32 <<= 16
                t1:32 = rw:32
                t1:32 += 4
                a3:32 |= t1:32
                a4:32 = rad:32
                a4:32 += 2
                invoke blit.fill_round_rect_aa
            end

            t0:32 = mem32[stack + frame.bdr_p]
            if t0:32 ~= 0 then
                a0 = ctx
                a1:32 = rx:32
                a2:32 = ry:32
                a3:32 = rh:32
                a3:32 <<= 16
                a3:32 |= rw:32
                a4:32 = rad:32
                a5:32 = t0:32
                invoke blit.fill_round_rect_aa

                a0 = ctx
                a1:32 = rx:32
                a1:32 += 1
                a2:32 = ry:32
                a2:32 += 1
                a3:32 = rh:32
                a3:32 -= 2
                a3:32 <<= 16
                t1:32 = rw:32
                t1:32 -= 2
                a3:32 |= t1:32
                a4:32 = rad:32
                if a4:32 >u 0 then
                    a4:32 -= 1
                end
                a5:32 = mem32[stack + frame.fill_p]
                invoke blit.fill_round_rect_aa
            else
                a0 = ctx
                a1:32 = rx:32
                a2:32 = ry:32
                a3:32 = rh:32
                a3:32 <<= 16
                a3:32 |= rw:32
                a4:32 = rad:32
                a5:32 = mem32[stack + frame.fill_p]
                invoke blit.fill_round_rect_aa
            end
        .done:
        end
        ret
    end

// 7. ui_well(arg0=UiContext*, arg1=abi.Rect*, arg2=radius_px)
// Sleek macOS / Rex recessed track (8% fg tint, no heavy borders).
ui_well:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
        let t0 @ abi.t0, res @ abi.ret0
        let ctx @ abi.s0, rx @ abi.s1, ry @ abi.s2, rw @ abi.s3, rh @ abi.s4, rad @ abi.s5

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, align 16
            ctx = a0
            rx:32 = mem32[a1 + abi.Rect.x]
            ry:32 = mem32[a1 + abi.Rect.y]
            rw:32 = mem32[a1 + abi.Rect.w]
            rh:32 = mem32[a1 + abi.Rect.h]
            rad:32 = a2:32

            t0:32 = mem32[ctx + UiContext.is_light]
            if t0:32 ~= 0 then
                movi @a0, 0x00000000
                a1:32 = 18
            else
                movi @a0, 0x00000000
                a1:32 = 64
            end
            invoke blit.premul_rgb
            a5:32 = res:32
            a0 = ctx
            a1:32 = rx:32
            a2:32 = ry:32
            a3:32 = rh:32
            a3:32 <<= 16
            a3:32 |= rw:32
            a4:32 = rad:32
            invoke blit.fill_round_rect_aa

            // Recessed elementary OS 1px inner top shadow + subtle 1px bottom catch-light
            t0:32 = rw:32
            t0:32 -= rad:32
            t0:32 -= rad:32
            if t0:32 >s 4 then
                a0 = ctx
                a1:32 = rx:32
                a1:32 += rad:32
                a2:32 = ry:32
                a3:32 = t0:32
                a4:32 = 1
                t0:32 = mem32[ctx + UiContext.is_light]
                if t0:32 ~= 0 then
                    movi @a5, (24 << 24) | 0x00000000
                else
                    movi @a5, (48 << 24) | 0x00000000
                end
                invoke blit.blend_color_rect

                t0:32 = rw:32
                t0:32 -= rad:32
                t0:32 -= rad:32
                a0 = ctx
                a1:32 = rx:32
                a1:32 += rad:32
                a2:32 = ry:32
                a2:32 += rh:32
                a2:32 -= 1
                a3:32 = t0:32
                a4:32 = 1
                t0:32 = mem32[ctx + UiContext.is_light]
                if t0:32 ~= 0 then
                    movi @a5, 0x8C8C8C8C            // premul white @ 140
                else
                    movi @a5, 0x0C0C0C0C            // premul white @ 12
                end
                invoke blit.blend_color_rect
            end
        end
        ret
    end

// 8. ui_text(arg0=UiContext*, arg1=x, arg2=y, arg3=str_ptr, arg4=len, arg5=(size_sel<<24)|rgb24)
// Draws proportional system UI text (Segoe UI) at native DPI with gamma-corrected AA!
ui_text:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
        let t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0, res1 @ abi.ret1
        let ctx @ abi.s0, cur_x @ abi.s1, y_s @ abi.s2, str_p @ abi.s3, rem @ abi.s4, col_p @ abi.s5

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, locals(gw: u32, gh: u32, is_prop: u32, ttf_p: u64, fa_p: u64), align 16
            if a0 == 0 then
                goto .done
            end
            if a3 == 0 then
                goto .done
            end
            if a4:32 <=s 0 then
                goto .done
            end

            ctx = a0
            cur_x:32 = a1:32
            y_s:32 = a2:32
            str_p = a3
            rem:32 = a4:32

            t0:32 = a5:32
            t0:32 >>= 24
            t0:32 &= 0x0F                   // size_sel
            col_p:32 = a5:32
            col_p:32 &= 0x00FFFFFF
            col_p:32 |= 0xFF000000

            // Prefer proportional system UI font (ui_ttf), fallback to mono ttf -> font.asm
            t1 = mem64[ctx + UiContext.ui_ttf]
            if t1 ~= 0 then
                mem64[stack + frame.ttf_p] = t1
                a0:32 = 1
                mem32[stack + frame.is_prop] = a0:32
            else
                t1 = mem64[ctx + UiContext.ttf]
                mem64[stack + frame.ttf_p] = t1
                a0:32 = 0
                mem32[stack + frame.is_prop] = a0:32
            end

            a0 = ctx
            a1:32 = t0:32
            invoke _ui_font_dims
            mem32[stack + frame.gw] = res:32
            mem32[stack + frame.gh] = res1:32

            t1 = mem64[stack + frame.ttf_p]
            if t1 == 0 then
                t1 = mem64[ctx + UiContext.surf]
                t0 = 0
                if t1 ~= 0 then
                    t0 = mem64[t1 + abi.Surface.font_atlas]
                end
                mem64[stack + frame.fa_p] = t0
            end

            while rem:32 ~= 0 do
                t0:32 = mem8[str_p]
                t1 = mem64[stack + frame.ttf_p]
                if t1 ~= 0 then
                    if t0:32 >u 0x20 then
                        a0 = t1
                        a1:32 = t0:32
                        a2:32 = mem32[stack + frame.gw]
                        a3:32 = mem32[stack + frame.gh]
                        invoke sttf.ttf_get_glyph
                        if res ~= 0 then
                            a3 = res
                            a3 += sttf.TtfCacheEntry.alpha
                            a0 = ctx
                            a1:32 = cur_x:32
                            a2:32 = y_s:32
                            a4:32 = mem32[stack + frame.gh]
                            a4:32 <<= 16
                            t1:32 = mem32[stack + frame.gw]
                            a4:32 |= t1:32
                            a5:32 = col_p:32
                            invoke blit.blit_alpha_mask_gamma
                        end
                    end

                    // Advance cursor by exact proportional hmtx width when ui_ttf is active!
                    t0:32 = mem32[stack + frame.is_prop]
                    if t0:32 ~= 0 then
                        a0 = mem64[stack + frame.ttf_p]
                        a1:32 = mem8[str_p]
                        a2:32 = mem32[stack + frame.gw]
                        invoke _ui_glyph_adv
                        cur_x:32 += res:32
                    else
                        t0:32 = mem32[stack + frame.gw]
                        cur_x:32 += t0:32
                    end
                else
                    if t0:32 >u 0x20 then
                        if t0:32 <=u 0x7E then
                            a0:32 = t0:32
                            a1:32 = 0
                            a2 = mem64[stack + frame.fa_p]
                            invoke font.font_ascii_glyph_atlas
                            if res ~= 0 then
                                a3 = res
                                a0 = ctx
                                a1:32 = cur_x:32
                                a2:32 = y_s:32
                                movi @a4, (abi.GLYPH_H << 16) | abi.GLYPH_W
                                a5:32 = col_p:32
                                invoke blit.blit_alpha_mask
                            end
                        end
                    end
                    cur_x:32 += abi.GLYPH_W
                end

                str_p += 1
                rem:32 -= 1
            end
        .done:
        end
        ret
    end

// 8b. ui_text_clipped(arg0=UiContext*, arg1=x, arg2=y, arg3=str_ptr,
//                     arg4=(max_w_u16<<16)|len_u16, arg5=(size_sel<<24)|rgb24)
// Draws proportional UI text strictly clipped to max_w pixels, appending crisp U+2026 ellipsis when truncated!
ui_text_clipped:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
        let t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0, res1 @ abi.ret1
        let ctx @ abi.s0, str_p @ abi.s1, slen @ abi.s2, max_w @ abi.s3, gw_s @ abi.s4, acc_w @ abi.s5

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, locals(x_s: i32, y_s: i32, col_arg: u32, sz_sel: u32, gh_s: u32, old_x1: i32, fit_len: u32, ell_w: u32, i_idx: u32, ttf_p: u64, is_prop: u32), align 16
            if a0 == 0 then
                goto .done
            end
            if a3 == 0 then
                goto .done
            end
            slen:32 = a4:32
            slen:32 &= 0xFFFF
            max_w:32 = a4:32
            max_w:32 >>= 16
            max_w:32 &= 0xFFFF
            if slen:32 == 0 then
                goto .done
            end
            if max_w:32 <u 4 then
                goto .done
            end

            ctx = a0
            mem32[stack + frame.x_s] = a1:32
            mem32[stack + frame.y_s] = a2:32
            str_p = a3
            mem32[stack + frame.col_arg] = a5:32
            t0:32 = a5:32
            t0:32 >>= 24
            t0:32 &= 0x0F
            mem32[stack + frame.sz_sel] = t0:32

            // Save & tighten clip_x1 to min(old_x1, x + max_w)
            t1:32 = mem32[ctx + blit.BlitSurface.clip_x1]
            mem32[stack + frame.old_x1] = t1:32
            t0:32 = mem32[stack + frame.x_s]
            t0:32 += max_w:32
            if t0:32 <s t1:32 then
                mem32[ctx + blit.BlitSurface.clip_x1] = t0:32
            end

            // Resolve active font & metrics
            t1 = mem64[ctx + UiContext.ui_ttf]
            if t1 ~= 0 then
                mem64[stack + frame.ttf_p] = t1
                t0:32 = 1
                mem32[stack + frame.is_prop] = t0:32
            else
                t1 = mem64[ctx + UiContext.ttf]
                mem64[stack + frame.ttf_p] = t1
                t0:32 = 0
                mem32[stack + frame.is_prop] = t0:32
            end

            a0 = ctx
            a1:32 = mem32[stack + frame.sz_sel]
            invoke _ui_font_dims
            gw_s:32 = res:32
            mem32[stack + frame.gh_s] = res1:32

            // Measure full text width
            a0 = ctx
            a1 = str_p
            a2:32 = slen:32
            a3:32 = mem32[stack + frame.sz_sel]
            invoke ui_measure_text
            if res:32 <=u max_w:32 then
                a0 = ctx
                a1:32 = mem32[stack + frame.x_s]
                a2:32 = mem32[stack + frame.y_s]
                a3 = str_p
                a4:32 = slen:32
                a5:32 = mem32[stack + frame.col_arg]
                invoke ui_text
                goto .restore_clip
            end

            // Compute ellipsis advance (U+2026)
            t1 = mem64[stack + frame.ttf_p]
            if t1 ~= 0 then
                t0:32 = mem32[stack + frame.is_prop]
                if t0:32 ~= 0 then
                    a0 = t1
                    movi @a1, 0x2026
                    a2:32 = gw_s:32
                    invoke _ui_glyph_adv
                    mem32[stack + frame.ell_w] = res:32
                else
                    mem32[stack + frame.ell_w] = gw_s:32
                end
            else
                t0:32 = abi.GLYPH_W
                mem32[stack + frame.ell_w] = t0:32
            end

            // Find longest prefix fitting inside (max_w - ell_w)
            t1:32 = mem32[stack + frame.ell_w]
            if max_w:32 <=u t1:32 then
                goto .restore_clip
            end
            max_w:32 -= t1:32
            acc_w:32 = 0
            t0:32 = 0
            mem32[stack + frame.i_idx] = t0:32
            mem32[stack + frame.fit_len] = t0:32
        .fit_lp:
            t0:32 = mem32[stack + frame.i_idx]
            if t0:32 >=u slen:32 then
                goto .fit_done
            end
            t1 = mem64[stack + frame.ttf_p]
            if t1 ~= 0 then
                a0:32 = mem32[stack + frame.is_prop]
                if a0:32 ~= 0 then
                    a0 = t1
                    a1:32 = mem8[str_p + t0]
                    a2:32 = gw_s:32
                    invoke _ui_glyph_adv
                    t1:32 = res:32
                else
                    t1:32 = gw_s:32
                end
            else
                t1:32 = abi.GLYPH_W
            end
            a0:32 = acc_w:32
            a0:32 += t1:32
            if a0:32 >u max_w:32 then
                goto .fit_done
            end
            acc_w:32 = a0:32
            t0:32 = mem32[stack + frame.i_idx]
            t0:32 += 1
            mem32[stack + frame.i_idx] = t0:32
            mem32[stack + frame.fit_len] = t0:32
            goto .fit_lp

        .fit_done:
            // Draw fitting prefix
            t0:32 = mem32[stack + frame.fit_len]
            if t0:32 ~= 0 then
                a0 = ctx
                a1:32 = mem32[stack + frame.x_s]
                a2:32 = mem32[stack + frame.y_s]
                a3 = str_p
                a4:32 = t0:32
                a5:32 = mem32[stack + frame.col_arg]
                invoke ui_text
            end

            // Draw crisp U+2026 ellipsis at x_s + acc_w
            t1 = mem64[stack + frame.ttf_p]
            if t1 ~= 0 then
                a0 = t1
                movi @a1, 0x2026
                a2:32 = gw_s:32
                a3:32 = mem32[stack + frame.gh_s]
                invoke sttf.ttf_get_glyph
                if res ~= 0 then
                    a3 = res
                    a3 += sttf.TtfCacheEntry.alpha
                    a0 = ctx
                    a1:32 = mem32[stack + frame.x_s]
                    a1:32 += acc_w:32
                    a2:32 = mem32[stack + frame.y_s]
                    a4:32 = mem32[stack + frame.gh_s]
                    a4:32 <<= 16
                    a4:32 |= gw_s:32
                    a5:32 = mem32[stack + frame.col_arg]
                    a5:32 &= 0x00FFFFFF
                    a5:32 |= 0xFF000000
                    invoke blit.blit_alpha_mask_gamma
                end
            end

        .restore_clip:
            t0:32 = mem32[stack + frame.old_x1]
            mem32[ctx + blit.BlitSurface.clip_x1] = t0:32
        .done:
        end
        ret
    end

// 9. ui_button(arg0=UiContext*, arg1=abi.Rect*, arg2=cstr_label, arg3=UI_BTN_* flags)
// Supports macOS segmented elevated thumb (UI_BTN_THUMB), accent primary (UI_BTN_ACTIVE), and hover pills!
ui_button:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let a4 @ abi.arg4, a5 @ abi.arg5, t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0, res1 @ abi.ret1
        let ctx @ abi.s0, rx @ abi.s1, ry @ abi.s2, rw @ abi.s3, rh @ abi.s4, flg @ abi.s5

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, locals(lbl: u64, rect: abi.Rect, rad: u32, fill_p: u32, lbl_len: u32, gh: u32), align 16
            ctx = a0
            rx:32 = mem32[a1 + abi.Rect.x]
            ry:32 = mem32[a1 + abi.Rect.y]
            rw:32 = mem32[a1 + abi.Rect.w]
            rh:32 = mem32[a1 + abi.Rect.h]
            mem32[stack + frame.rect + abi.Rect.x] = rx:32
            mem32[stack + frame.rect + abi.Rect.y] = ry:32
            mem32[stack + frame.rect + abi.Rect.w] = rw:32
            mem32[stack + frame.rect + abi.Rect.h] = rh:32
            mem64[stack + frame.lbl] = a2
            flg:32 = a3:32

            a0:32 = 5
            a1:32 = mem32[ctx + UiContext.dpi]
            invoke ui_dp
            mem32[stack + frame.rad] = res:32

            t0:32 = flg:32
            t0:32 &= UI_BTN_THUMB
            if t0:32 ~= 0 then
                // Authentic macOS elevated segmented-control thumb (no harsh blue wall!)
                a0:32 = mem32[ctx + UiContext.thumb_bg]
                a1:32 = 255
                invoke blit.premul_rgb
                mem32[stack + frame.fill_p] = res:32

                t1:32 = mem32[ctx + UiContext.is_light]
                if t1:32 ~= 0 then
                    movi @a0, 0x00000000
                    a1:32 = 28
                    invoke blit.premul_rgb
                    a4:32 = res:32
                    a5:32 = 0
                else
                    movi @a0, 0x00FFFFFF
                    a1:32 = 38
                    invoke blit.premul_rgb
                    a4:32 = res:32
                    a5:32 = 0
                end
                a0 = ctx
                addr_stack @a1, frame.rect
                a2:32 = mem32[stack + frame.rad]
                a3:32 = mem32[stack + frame.fill_p]
                invoke ui_round_card

                // elementary OS sculpted bevel: subtle 1px top specular highlight + lower-half shade
                t0:32 = mem32[stack + frame.rad]
                t1:32 = rw:32
                t1:32 -= t0:32
                t1:32 -= t0:32
                if t1:32 >s 4 then
                    a0 = ctx
                    a1:32 = rx:32
                    a1:32 += t0:32
                    a2:32 = ry:32
                    a2:32 += 1
                    a3:32 = t1:32
                    a4:32 = 1
                    t0:32 = mem32[ctx + UiContext.is_light]
                    if t0:32 ~= 0 then
                        movi @a5, 0xC8C8C8C8        // premul white @ 200
                    else
                        movi @a5, 0x20202020        // premul white @ 32
                    end
                    invoke blit.blend_color_rect

                    t0:32 = mem32[stack + frame.rad]
                    t1:32 = rw:32
                    t1:32 -= t0:32
                    t1:32 -= t0:32
                    a0 = ctx
                    a1:32 = rx:32
                    a1:32 += t0:32
                    a2:32 = rh:32
                    a2:32 >>= 1
                    a2:32 += ry:32
                    a3:32 = t1:32
                    a4:32 = rh:32
                    a4:32 >>= 1
                    a4:32 -= 1
                    if a4:32 >s 1 then
                        movi @a5, (14 << 24) | 0x00000000
                        invoke blit.blend_color_rect
                    end
                end
            else
                t0:32 = flg:32
                t0:32 &= UI_BTN_ACTIVE
                if t0:32 ~= 0 then
                    a0:32 = mem32[ctx + UiContext.accent]
                    a1:32 = 255
                    invoke blit.premul_rgb
                    mem32[stack + frame.fill_p] = res:32
                    movi @a0, 0x00FFFFFF
                    a1:32 = 42
                    invoke blit.premul_rgb
                    a4:32 = res:32
                    a0 = ctx
                    addr_stack @a1, frame.rect
                    a2:32 = mem32[stack + frame.rad]
                    a3:32 = mem32[stack + frame.fill_p]
                    a5:32 = 28
                    invoke ui_round_card

                    // elementary OS sculpted primary button: 1px top sheen + lower-half depth
                    t0:32 = mem32[stack + frame.rad]
                    t1:32 = rw:32
                    t1:32 -= t0:32
                    t1:32 -= t0:32
                    if t1:32 >s 4 then
                        a0 = ctx
                        a1:32 = rx:32
                        a1:32 += t0:32
                        a2:32 = ry:32
                        a2:32 += 1
                        a3:32 = t1:32
                        a4:32 = 1
                        movi @a5, 0x38383838        // premul white @ 56
                        invoke blit.blend_color_rect

                        t0:32 = mem32[stack + frame.rad]
                        t1:32 = rw:32
                        t1:32 -= t0:32
                        t1:32 -= t0:32
                        a0 = ctx
                        a1:32 = rx:32
                        a1:32 += t0:32
                        a2:32 = rh:32
                        a2:32 >>= 1
                        a2:32 += ry:32
                        a3:32 = t1:32
                        a4:32 = rh:32
                        a4:32 >>= 1
                        a4:32 -= 1
                        if a4:32 >s 1 then
                            movi @a5, (22 << 24) | 0x00000000
                            invoke blit.blend_color_rect
                        end
                    end
                else
                    t0:32 = flg:32
                    t0:32 &= UI_BTN_HOVER
                    if t0:32 ~= 0 then
                        t1:32 = mem32[ctx + UiContext.is_light]
                        if t1:32 ~= 0 then
                            movi @a0, 0x00000000
                            a1:32 = 16
                        else
                            movi @a0, 0x00FFFFFF
                            a1:32 = 20
                        end
                        invoke blit.premul_rgb
                        a5:32 = res:32
                        a0 = ctx
                        a1:32 = rx:32
                        a2:32 = ry:32
                        a3:32 = rh:32
                        a3:32 <<= 16
                        a3:32 |= rw:32
                        a4:32 = mem32[stack + frame.rad]
                        invoke blit.fill_round_rect_aa
                    end
                end
            end

            // Centered proportional UI label
            a3 = mem64[stack + frame.lbl]
            if a3 ~= 0 then
                t0 = 0
                while t0:32 <u 40 do
                    t1:32 = mem8[a3 + t0]
                    if t1:32 == 0 then
                        goto .got_len
                    end
                    t0:32 += 1
                end
            .got_len:
                mem32[stack + frame.lbl_len] = t0:32

                a0 = ctx
                a1:32 = 0
                invoke _ui_font_dims
                mem32[stack + frame.gh] = res1:32

                a0 = ctx
                a1 = mem64[stack + frame.lbl]
                a2:32 = mem32[stack + frame.lbl_len]
                a3:32 = 0
                invoke ui_measure_text
                a1:32 = rw:32
                a1:32 -= res:32
                a1:32 >>= 1
                if a1:32 <s 2 then
                    a1:32 = 2
                end
                a1:32 += rx:32

                a2:32 = rh:32
                t1:32 = mem32[stack + frame.gh]
                a2:32 -= t1:32
                a2:32 >>= 1
                a2:32 += ry:32

                a5:32 = mem32[ctx + UiContext.fg_sec]
                t1:32 = flg:32
                t1:32 &= UI_BTN_THUMB | UI_BTN_HOVER
                if t1:32 ~= 0 then
                    a5:32 = mem32[ctx + UiContext.fg_pri]
                end
                t1:32 = flg:32
                t1:32 &= UI_BTN_ACTIVE
                if t1:32 ~= 0 then
                    movi @a5, 0x00FFFFFF
                end
                a0 = ctx
                a3 = mem64[stack + frame.lbl]
                a4:32 = mem32[stack + frame.lbl_len]
                invoke ui_text
            end
        end
        ret
    end

// 10. ui_swatch(arg0=UiContext*, arg1=abi.Rect*, arg2=swatch_rgb, arg3=UI_BTN_* flags)
// macOS System Settings circular 18dp AA color swatch with crisp 2dp offset selection ring!
ui_swatch:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let a4 @ abi.arg4, t0 @ abi.t0, res @ abi.ret0
        let ctx @ abi.s0, pcx @ abi.s1, pcy @ abi.s2, rad @ abi.s3, rgb @ abi.s4, flg @ abi.s5

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, align 16
            ctx = a0
            // Center of swatch rect
            pcx:32 = mem32[a1 + abi.Rect.w]
            pcx:32 >>= 1
            t0:32 = mem32[a1 + abi.Rect.x]
            pcx:32 += t0:32
            pcy:32 = mem32[a1 + abi.Rect.h]
            pcy:32 >>= 1
            t0:32 = mem32[a1 + abi.Rect.y]
            pcy:32 += t0:32
            rgb:32 = a2:32
            flg:32 = a3:32

            // Circle radius = dp(7, dpi) -> 14dp diameter (ample room for 2dp selection halo!)
            a0:32 = 7
            a1:32 = mem32[ctx + UiContext.dpi]
            invoke ui_dp
            rad:32 = res:32

            // Active selection: crisp 2px offset halo ring in swatch color!
            t0:32 = flg:32
            t0:32 &= UI_BTN_ACTIVE
            if t0:32 ~= 0 then
                // Outer colored ring (rad + 4)
                a0 = ctx
                a1:32 = pcx:32
                a2:32 = pcy:32
                a3:32 = rad:32
                a3:32 += 4
                a4:32 = rgb:32
                a4:32 |= 0xFF000000
                invoke blit.fill_disc_aa

                // Panel-bg gap ring (rad + 2)
                a0 = ctx
                a1:32 = pcx:32
                a2:32 = pcy:32
                a3:32 = rad:32
                a3:32 += 2
                a4:32 = mem32[ctx + UiContext.panel_bg]
                a4:32 |= 0xFF000000
                invoke blit.fill_disc_aa
            else
                t0:32 = flg:32
                t0:32 &= UI_BTN_HOVER
                if t0:32 ~= 0 then
                    movi @a0, 0x00FFFFFF
                    a1:32 = 72
                    invoke blit.premul_rgb
                    a4:32 = res:32
                    a0 = ctx
                    a1:32 = pcx:32
                    a2:32 = pcy:32
                    a3:32 = rad:32
                    a3:32 += 3
                    invoke blit.fill_disc_aa
                end
            end

            // Inner swatch disc
            a0 = ctx
            a1:32 = pcx:32
            a2:32 = pcy:32
            a3:32 = rad:32
            a4:32 = rgb:32
            a4:32 |= 0xFF000000
            invoke blit.fill_disc_aa
        end
        ret
    end

// 11. ui_slider(arg0=UiContext*, arg1=abi.Rect* track_rect, arg2=val_u32, arg3=min_u32, arg4=max_u32)
// Sleek macOS 4dp track slider + accent fill + clean 16dp pure white AA knob with soft drop shadow.
ui_slider:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
        let t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0
        let ctx @ abi.s0, rx @ abi.s1, ry @ abi.s2, rw @ abi.s3, rh @ abi.s4, fill_w @ abi.s5

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, locals(tr: abi.Rect, tr_h: u32, kn_r: u32), align 16
            ctx = a0
            rx:32 = mem32[a1 + abi.Rect.x]
            ry:32 = mem32[a1 + abi.Rect.y]
            rw:32 = mem32[a1 + abi.Rect.w]
            rh:32 = mem32[a1 + abi.Rect.h]

            if a2:32 <u a3:32 then
                a2:32 = a3:32
            end
            if a2:32 >u a4:32 then
                a2:32 = a4:32
            end
            t0:32 = a2:32
            t0:32 -= a3:32
            t0:32 *= rw:32
            t1:32 = a4:32
            t1:32 -= a3:32
            if t1:32 == 0 then
                t1:32 = 1
            end
            a0:32 = t0:32
            a1:32 = t1:32
            invoke _ui_udiv32
            fill_w:32 = res:32

            // Track height = dp(4, dpi), knob radius = dp(8, dpi) -> 16dp circle
            a0:32 = 4
            a1:32 = mem32[ctx + UiContext.dpi]
            invoke ui_dp
            mem32[stack + frame.tr_h] = res:32

            a0:32 = 8
            a1:32 = mem32[ctx + UiContext.dpi]
            invoke ui_dp
            mem32[stack + frame.kn_r] = res:32

            t0:32 = rh:32
            t1:32 = mem32[stack + frame.tr_h]
            t0:32 -= t1:32
            t0:32 >>= 1
            t0:32 += ry:32
            mem32[stack + frame.tr + abi.Rect.x] = rx:32
            mem32[stack + frame.tr + abi.Rect.y] = t0:32
            mem32[stack + frame.tr + abi.Rect.w] = rw:32
            mem32[stack + frame.tr + abi.Rect.h] = t1:32

            a0 = ctx
            addr_stack @a1, frame.tr
            a2:32 = t1:32
            a2:32 >>= 1
            invoke ui_well

            if fill_w:32 >u 2 then
                a0 = ctx
                a1:32 = rx:32
                a2:32 = mem32[stack + frame.tr + abi.Rect.y]
                t1:32 = mem32[stack + frame.tr_h]
                a3:32 = t1:32
                a3:32 <<= 16
                a3:32 |= fill_w:32
                a4:32 = t1:32
                a4:32 >>= 1
                a5:32 = mem32[ctx + UiContext.accent]
                a5:32 |= 0xFF000000
                invoke blit.fill_round_rect_aa
            end

            // Soft drop shadow + clean pure white macOS slider thumb (no inner dot!)
            a0:32 = 0
            a1:32 = 58
            invoke blit.premul_rgb
            a4:32 = res:32
            a0 = ctx
            a1:32 = rx:32
            a1:32 += fill_w:32
            a2:32 = rh:32
            a2:32 >>= 1
            a2:32 += ry:32
            a2:32 += 2
            a3:32 = mem32[stack + frame.kn_r]
            a3:32 += 1
            invoke blit.fill_disc_aa

            a0 = ctx
            a1:32 = rx:32
            a1:32 += fill_w:32
            a2:32 = rh:32
            a2:32 >>= 1
            a2:32 += ry:32
            a3:32 = mem32[stack + frame.kn_r]
            movi @a4, 0xFFFFFFFF
            invoke blit.fill_disc_aa
        end
        ret
    end

// 11b. ui_px_icon(arg0=UiContext*, arg1=cx, arg2=cy, arg3=sz_px, arg4=UI_ICO_*, arg5=rgb24)
// Pixel-snapped geometric icon renderer: exact integer physical-pixel strokes (1px <=120 DPI,
// 2px >=144 DPI), parity-matched bounding box for exact symmetry, ZERO subpixel blur!
ui_px_icon:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
        let t0 @ abi.t0, t1 @ abi.t1
        let ctx @ abi.s0, ox @ abi.s1, oy @ abi.s2, sz @ abi.s3, sw @ abi.s4, col @ abi.s5

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, locals(ico: u32, p0: i32, p1: i32, p2: i32), align 16
            ctx = a0
            mem32[stack + frame.ico] = a4:32
            col:32 = a5:32
            col:32 &= 0x00FFFFFF
            col:32 |= 0xFF000000

            // Stroke width: 1px at <=120 DPI (or tiny sz<=11), 2px at >=144 DPI
            t0:32 = mem32[ctx + UiContext.dpi]
            sw:32 = 1
            if t0:32 >u 120 then
                if a3:32 >s 11 then
                    sw:32 = 2
                end
            end

            // Clamp & parity-match sz to sw so centered bars have exact symmetry
            sz:32 = a3:32
            if sz:32 <s 6 then
                sz:32 = 6
            end
            t0:32 = sz:32
            t0:32 += sw:32
            t0:32 &= 1
            if t0:32 ~= 0 then
                sz:32 -= 1
            end

            // Top-left integer origin centered at (cx, cy)
            t0:32 = sz:32
            t0:32 >>= 1
            ox:32 = a1:32
            ox:32 -= t0:32
            oy:32 = a2:32
            oy:32 -= t0:32

            t0:32 = mem32[stack + frame.ico]

            // ---- UI_ICO_CLOSE (0): razor-sharp symmetric 45-deg 'x' ----
            if t0:32 == UI_ICO_CLOSE then
                t1:32 = sz:32
                t1:32 -= sw:32
                mem32[stack + frame.p1] = t1:32     // max_i = sz - sw
                t1:32 = 0
                mem32[stack + frame.p0] = t1:32     // i = 0
            .close_lp:
                t1:32 = mem32[stack + frame.p0]
                t0:32 = mem32[stack + frame.p1]
                if t1:32 >s t0:32 then
                    goto .done
                end
                // Left-to-right diagonal: (ox + i, oy + i, sw, 1)
                a0 = ctx
                a1:32 = ox:32
                a1:32 += t1:32
                a2:32 = oy:32
                a2:32 += t1:32
                a3:32 = sw:32
                a4:32 = 1
                a5:32 = col:32
                invoke blit.fill_rect
                // Right-to-left diagonal: (ox + max_i - i, oy + i, sw, 1)
                t1:32 = mem32[stack + frame.p0]
                t0:32 = mem32[stack + frame.p1]
                a0 = ctx
                a1:32 = t0:32
                a1:32 -= t1:32
                a1:32 += ox:32
                a2:32 = oy:32
                a2:32 += t1:32
                a3:32 = sw:32
                a4:32 = 1
                a5:32 = col:32
                invoke blit.fill_rect

                t1:32 = mem32[stack + frame.p0]
                t1:32 += 1
                mem32[stack + frame.p0] = t1:32
                goto .close_lp
            end

            // ---- UI_ICO_PLUS (1): 2 exact integer bars ----
            if t0:32 == UI_ICO_PLUS then
                t1:32 = sz:32
                t1:32 -= sw:32
                t1:32 >>= 1
                mem32[stack + frame.p0] = t1:32
                a0 = ctx
                a1:32 = ox:32
                a2:32 = oy:32
                a2:32 += t1:32
                a3:32 = sz:32
                a4:32 = sw:32
                a5:32 = col:32
                invoke blit.fill_rect
                t1:32 = mem32[stack + frame.p0]
                a0 = ctx
                a1:32 = ox:32
                a1:32 += t1:32
                a2:32 = oy:32
                a3:32 = sw:32
                a4:32 = sz:32
                a5:32 = col:32
                invoke blit.fill_rect
                goto .done
            end

            // ---- UI_ICO_MIN (2): 1 exact horizontal bar ----
            if t0:32 == UI_ICO_MIN then
                t1:32 = sz:32
                t1:32 -= sw:32
                t1:32 >>= 1
                a0 = ctx
                a1:32 = ox:32
                a2:32 = oy:32
                a2:32 += t1:32
                a3:32 = sz:32
                a4:32 = sw:32
                a5:32 = col:32
                invoke blit.fill_rect
                goto .done
            end

            // ---- UI_ICO_MAX (3): crisp hollow square (4 exact bars) ----
            if t0:32 == UI_ICO_MAX then
                a0 = ctx
                a1:32 = ox:32
                a2:32 = oy:32
                a3:32 = sz:32
                a4:32 = sw:32
                a5:32 = col:32
                invoke blit.fill_rect
                a0 = ctx
                a1:32 = ox:32
                a2:32 = oy:32
                a2:32 += sz:32
                a2:32 -= sw:32
                a3:32 = sz:32
                a4:32 = sw:32
                a5:32 = col:32
                invoke blit.fill_rect
                a0 = ctx
                a1:32 = ox:32
                a2:32 = oy:32
                a3:32 = sw:32
                a4:32 = sz:32
                a5:32 = col:32
                invoke blit.fill_rect
                a0 = ctx
                a1:32 = ox:32
                a1:32 += sz:32
                a1:32 -= sw:32
                a2:32 = oy:32
                a3:32 = sw:32
                a4:32 = sz:32
                a5:32 = col:32
                invoke blit.fill_rect
                goto .done
            end

            // ---- UI_ICO_RESTORE (4): crisp overlapped twin rectangles ----
            if t0:32 == UI_ICO_RESTORE then
                t1:32 = sw:32
                t1:32 += 1
                if t1:32 <s 2 then
                    t1:32 = 2
                end
                mem32[stack + frame.p0] = t1:32     // off
                t0:32 = sz:32
                t0:32 -= t1:32
                mem32[stack + frame.p1] = t0:32     // fw = sz - off
                // Front rect top/bottom/left/right
                a0 = ctx
                a1:32 = ox:32
                a2:32 = oy:32
                a2:32 += t1:32
                a3:32 = t0:32
                a4:32 = sw:32
                a5:32 = col:32
                invoke blit.fill_rect
                t0:32 = mem32[stack + frame.p1]
                a0 = ctx
                a1:32 = ox:32
                a2:32 = oy:32
                a2:32 += sz:32
                a2:32 -= sw:32
                a3:32 = t0:32
                a4:32 = sw:32
                a5:32 = col:32
                invoke blit.fill_rect
                t1:32 = mem32[stack + frame.p0]
                t0:32 = mem32[stack + frame.p1]
                a0 = ctx
                a1:32 = ox:32
                a2:32 = oy:32
                a2:32 += t1:32
                a3:32 = sw:32
                a4:32 = t0:32
                a5:32 = col:32
                invoke blit.fill_rect
                t1:32 = mem32[stack + frame.p0]
                t0:32 = mem32[stack + frame.p1]
                a0 = ctx
                a1:32 = ox:32
                a1:32 += t0:32
                a1:32 -= sw:32
                a2:32 = oy:32
                a2:32 += t1:32
                a3:32 = sw:32
                a4:32 = t0:32
                a5:32 = col:32
                invoke blit.fill_rect
                // Back L-hook: top + right
                t1:32 = mem32[stack + frame.p0]
                t0:32 = mem32[stack + frame.p1]
                a0 = ctx
                a1:32 = ox:32
                a1:32 += t1:32
                a2:32 = oy:32
                a3:32 = t0:32
                a4:32 = sw:32
                a5:32 = col:32
                invoke blit.fill_rect
                t0:32 = mem32[stack + frame.p1]
                a0 = ctx
                a1:32 = ox:32
                a1:32 += sz:32
                a1:32 -= sw:32
                a2:32 = oy:32
                a3:32 = sw:32
                a4:32 = t0:32
                a5:32 = col:32
                invoke blit.fill_rect
                goto .done
            end

            // ---- UI_ICO_SPLIT_V (5) & UI_ICO_SPLIT_H (6): crisp box + center bar ----
            if t0:32 == UI_ICO_SPLIT_V then
                goto .draw_split_box
            end
            if t0:32 == UI_ICO_SPLIT_H then
            .draw_split_box:
                a0 = ctx
                a1:32 = ox:32
                a2:32 = oy:32
                a2:32 += 1
                a3:32 = sz:32
                a4:32 = sw:32
                a5:32 = col:32
                invoke blit.fill_rect
                a0 = ctx
                a1:32 = ox:32
                a2:32 = oy:32
                a2:32 += sz:32
                a2:32 -= 1
                a2:32 -= sw:32
                a3:32 = sz:32
                a4:32 = sw:32
                a5:32 = col:32
                invoke blit.fill_rect
                a0 = ctx
                a1:32 = ox:32
                a2:32 = oy:32
                a2:32 += 1
                a3:32 = sw:32
                a4:32 = sz:32
                a4:32 -= 2
                a5:32 = col:32
                invoke blit.fill_rect
                a0 = ctx
                a1:32 = ox:32
                a1:32 += sz:32
                a1:32 -= sw:32
                a2:32 = oy:32
                a2:32 += 1
                a3:32 = sw:32
                a4:32 = sz:32
                a4:32 -= 2
                a5:32 = col:32
                invoke blit.fill_rect

                t1:32 = sz:32
                t1:32 -= sw:32
                t1:32 >>= 1
                t0:32 = mem32[stack + frame.ico]
                if t0:32 == UI_ICO_SPLIT_V then
                    a0 = ctx
                    a1:32 = ox:32
                    a1:32 += t1:32
                    a2:32 = oy:32
                    a2:32 += 1
                    a3:32 = sw:32
                    a4:32 = sz:32
                    a4:32 -= 2
                    a5:32 = col:32
                    invoke blit.fill_rect
                else
                    a0 = ctx
                    a1:32 = ox:32
                    a2:32 = oy:32
                    a2:32 += t1:32
                    a3:32 = sz:32
                    a4:32 = sw:32
                    a5:32 = col:32
                    invoke blit.fill_rect
                end
                goto .done
            end

            // ---- UI_ICO_ZOOM (7): 4 crisp outward corner L-brackets ----
            if t0:32 == UI_ICO_ZOOM then
                t1:32 = sz:32
                t1:32 >>= 2
                t1:32 += sw:32
                if t1:32 <s 4 then
                    t1:32 = 4
                end
                mem32[stack + frame.p0] = t1:32     // arm
                // Top-left
                a0 = ctx
                a1:32 = ox:32
                a2:32 = oy:32
                a3:32 = t1:32
                a4:32 = sw:32
                a5:32 = col:32
                invoke blit.fill_rect
                t1:32 = mem32[stack + frame.p0]
                a0 = ctx
                a1:32 = ox:32
                a2:32 = oy:32
                a3:32 = sw:32
                a4:32 = t1:32
                a5:32 = col:32
                invoke blit.fill_rect
                // Top-right
                t1:32 = mem32[stack + frame.p0]
                a0 = ctx
                a1:32 = ox:32
                a1:32 += sz:32
                a1:32 -= t1:32
                a2:32 = oy:32
                a3:32 = t1:32
                a4:32 = sw:32
                a5:32 = col:32
                invoke blit.fill_rect
                t1:32 = mem32[stack + frame.p0]
                a0 = ctx
                a1:32 = ox:32
                a1:32 += sz:32
                a1:32 -= sw:32
                a2:32 = oy:32
                a3:32 = sw:32
                a4:32 = t1:32
                a5:32 = col:32
                invoke blit.fill_rect
                // Bottom-left
                t1:32 = mem32[stack + frame.p0]
                a0 = ctx
                a1:32 = ox:32
                a2:32 = oy:32
                a2:32 += sz:32
                a2:32 -= sw:32
                a3:32 = t1:32
                a4:32 = sw:32
                a5:32 = col:32
                invoke blit.fill_rect
                t1:32 = mem32[stack + frame.p0]
                a0 = ctx
                a1:32 = ox:32
                a2:32 = oy:32
                a2:32 += sz:32
                a2:32 -= t1:32
                a3:32 = sw:32
                a4:32 = t1:32
                a5:32 = col:32
                invoke blit.fill_rect
                // Bottom-right
                t1:32 = mem32[stack + frame.p0]
                a0 = ctx
                a1:32 = ox:32
                a1:32 += sz:32
                a1:32 -= t1:32
                a2:32 = oy:32
                a2:32 += sz:32
                a2:32 -= sw:32
                a3:32 = t1:32
                a4:32 = sw:32
                a5:32 = col:32
                invoke blit.fill_rect
                t1:32 = mem32[stack + frame.p0]
                a0 = ctx
                a1:32 = ox:32
                a1:32 += sz:32
                a1:32 -= sw:32
                a2:32 = oy:32
                a2:32 += sz:32
                a2:32 -= t1:32
                a3:32 = sw:32
                a4:32 = t1:32
                a5:32 = col:32
                invoke blit.fill_rect
                goto .done
            end

            // ---- UI_ICO_UNZOOM (8): 4 crisp inward corner brackets ----
            if t0:32 == UI_ICO_UNZOOM then
                t1:32 = sz:32
                t1:32 >>= 2
                t1:32 += sw:32
                if t1:32 <s 4 then
                    t1:32 = 4
                end
                mem32[stack + frame.p0] = t1:32
                // Top-left inner
                a0 = ctx
                a1:32 = ox:32
                a2:32 = oy:32
                a2:32 += t1:32
                a2:32 -= sw:32
                a3:32 = t1:32
                a4:32 = sw:32
                a5:32 = col:32
                invoke blit.fill_rect
                t1:32 = mem32[stack + frame.p0]
                a0 = ctx
                a1:32 = ox:32
                a1:32 += t1:32
                a1:32 -= sw:32
                a2:32 = oy:32
                a3:32 = sw:32
                a4:32 = t1:32
                a5:32 = col:32
                invoke blit.fill_rect
                // Top-right inner
                t1:32 = mem32[stack + frame.p0]
                a0 = ctx
                a1:32 = ox:32
                a1:32 += sz:32
                a1:32 -= t1:32
                a2:32 = oy:32
                a2:32 += t1:32
                a2:32 -= sw:32
                a3:32 = t1:32
                a4:32 = sw:32
                a5:32 = col:32
                invoke blit.fill_rect
                t1:32 = mem32[stack + frame.p0]
                a0 = ctx
                a1:32 = ox:32
                a1:32 += sz:32
                a1:32 -= t1:32
                a2:32 = oy:32
                a3:32 = sw:32
                a4:32 = t1:32
                a5:32 = col:32
                invoke blit.fill_rect
                // Bottom-left inner
                t1:32 = mem32[stack + frame.p0]
                a0 = ctx
                a1:32 = ox:32
                a2:32 = oy:32
                a2:32 += sz:32
                a2:32 -= t1:32
                a3:32 = t1:32
                a4:32 = sw:32
                a5:32 = col:32
                invoke blit.fill_rect
                t1:32 = mem32[stack + frame.p0]
                a0 = ctx
                a1:32 = ox:32
                a1:32 += t1:32
                a1:32 -= sw:32
                a2:32 = oy:32
                a2:32 += sz:32
                a2:32 -= t1:32
                a3:32 = sw:32
                a4:32 = t1:32
                a5:32 = col:32
                invoke blit.fill_rect
                // Bottom-right inner
                t1:32 = mem32[stack + frame.p0]
                a0 = ctx
                a1:32 = ox:32
                a1:32 += sz:32
                a1:32 -= t1:32
                a2:32 = oy:32
                a2:32 += sz:32
                a2:32 -= t1:32
                a3:32 = t1:32
                a4:32 = sw:32
                a5:32 = col:32
                invoke blit.fill_rect
                t1:32 = mem32[stack + frame.p0]
                a0 = ctx
                a1:32 = ox:32
                a1:32 += sz:32
                a1:32 -= t1:32
                a2:32 = oy:32
                a2:32 += sz:32
                a2:32 -= t1:32
                a3:32 = sw:32
                a4:32 = t1:32
                a5:32 = col:32
                invoke blit.fill_rect
                goto .done
            end

            // ---- UI_ICO_SLIDERS (9): 3 crisp horizontal tracks + 3 staggered knobs ----
            if t0:32 == UI_ICO_SLIDERS then
                t1:32 = sw:32
                t1:32 += 1
                mem32[stack + frame.p1] = t1:32     // knob_w
                t1:32 = sw:32
                t1:32 <<= 1
                t1:32 += sw:32
                mem32[stack + frame.p2] = t1:32     // knob_h = sw * 3

                // Track 0 (top) + knob
                a0 = ctx
                a1:32 = ox:32
                a2:32 = oy:32
                a2:32 += sw:32
                a3:32 = sz:32
                a4:32 = sw:32
                a5:32 = col:32
                invoke blit.fill_rect
                a0 = ctx
                a1:32 = sz:32
                a1:32 >>= 2
                a1:32 += ox:32
                a2:32 = oy:32
                a3:32 = mem32[stack + frame.p1]
                a4:32 = mem32[stack + frame.p2]
                a5:32 = col:32
                invoke blit.fill_rect

                // Track 1 (mid) + knob
                t1:32 = sz:32
                t1:32 -= sw:32
                t1:32 >>= 1
                mem32[stack + frame.p0] = t1:32
                a0 = ctx
                a1:32 = ox:32
                a2:32 = oy:32
                a2:32 += t1:32
                a3:32 = sz:32
                a4:32 = sw:32
                a5:32 = col:32
                invoke blit.fill_rect
                t0:32 = mem32[stack + frame.p0]
                a0 = ctx
                a1:32 = sz:32
                a1:32 <<= 2
                a1:32 += sz:32
                a1:32 >>= 3
                a1:32 += ox:32
                a2:32 = oy:32
                a2:32 += t0:32
                a2:32 -= sw:32
                a3:32 = mem32[stack + frame.p1]
                a4:32 = mem32[stack + frame.p2]
                a5:32 = col:32
                invoke blit.fill_rect

                // Track 2 (bot) + knob
                a0 = ctx
                a1:32 = ox:32
                a2:32 = oy:32
                a2:32 += sz:32
                a2:32 -= sw:32
                a2:32 -= sw:32
                a3:32 = sz:32
                a4:32 = sw:32
                a5:32 = col:32
                invoke blit.fill_rect
                t0:32 = mem32[stack + frame.p2]
                a0 = ctx
                a1:32 = sz:32
                a1:32 >>= 2
                a1:32 += sw:32
                a1:32 += ox:32
                a2:32 = oy:32
                a2:32 += sz:32
                a2:32 -= t0:32
                a3:32 = mem32[stack + frame.p1]
                a4:32 = t0:32
                a5:32 = col:32
                invoke blit.fill_rect
                goto .done
            end

            // ---- UI_ICO_TERMINAL (10): crisp '>' chevron + '_' underscore ----
            if t0:32 == UI_ICO_TERMINAL then
                t1:32 = sz:32
                t1:32 >>= 2
                if t1:32 <s 2 then
                    t1:32 = 2
                end
                mem32[stack + frame.p1] = t1:32     // leg
                t0:32 = sz:32
                t0:32 >>= 1
                t0:32 -= t1:32
                t0:32 += oy:32
                mem32[stack + frame.p2] = t0:32     // top_y
                t1:32 = 0
                mem32[stack + frame.p0] = t1:32
            .term_lp:
                t1:32 = mem32[stack + frame.p0]
                t0:32 = mem32[stack + frame.p1]
                if t1:32 >s t0:32 then
                    goto .term_under
                end
                a0 = ctx
                a1:32 = ox:32
                a1:32 += 1
                a1:32 += t1:32
                a2:32 = mem32[stack + frame.p2]
                a2:32 += t1:32
                a3:32 = sw:32
                a4:32 = 1
                a5:32 = col:32
                invoke blit.fill_rect
                t1:32 = mem32[stack + frame.p0]
                t0:32 = mem32[stack + frame.p1]
                a0 = ctx
                a1:32 = t0:32
                a1:32 -= t1:32
                a1:32 += ox:32
                a1:32 += 1
                a2:32 = mem32[stack + frame.p2]
                a2:32 += t0:32
                a2:32 += t1:32
                a3:32 = sw:32
                a4:32 = 1
                a5:32 = col:32
                invoke blit.fill_rect
                t1:32 = mem32[stack + frame.p0]
                t1:32 += 1
                mem32[stack + frame.p0] = t1:32
                goto .term_lp
            .term_under:
                t0:32 = mem32[stack + frame.p1]
                t1:32 = mem32[stack + frame.p2]
                a0 = ctx
                a1:32 = sz:32
                a1:32 >>= 1
                a1:32 += ox:32
                a1:32 += 1
                a2:32 = t1:32
                a2:32 += t0:32
                a2:32 += t0:32
                a2:32 -= sw:32
                a2:32 += 1
                a3:32 = sz:32
                a3:32 >>= 1
                a3:32 -= 2
                if a3:32 <s 3 then
                    a3:32 = 3
                end
                a4:32 = sw:32
                a5:32 = col:32
                invoke blit.fill_rect
                goto .done
            end

            // ---- UI_ICO_LAYERS (11): crisp stacked profiles/shell cards ----
            if t0:32 == UI_ICO_LAYERS then
                t1:32 = sw:32
                t1:32 += 2
                mem32[stack + frame.p0] = t1:32     // step
                t0:32 = sz:32
                t0:32 -= t1:32
                mem32[stack + frame.p1] = t0:32     // card_sz
                a0 = ctx
                a1:32 = ox:32
                a2:32 = oy:32
                a3:32 = t0:32
                a4:32 = sw:32
                a5:32 = col:32
                invoke blit.fill_rect
                t0:32 = mem32[stack + frame.p1]
                a0 = ctx
                a1:32 = ox:32
                a2:32 = oy:32
                a2:32 += t0:32
                a2:32 -= sw:32
                a3:32 = t0:32
                a4:32 = sw:32
                a5:32 = col:32
                invoke blit.fill_rect
                t0:32 = mem32[stack + frame.p1]
                a0 = ctx
                a1:32 = ox:32
                a2:32 = oy:32
                a3:32 = sw:32
                a4:32 = t0:32
                a5:32 = col:32
                invoke blit.fill_rect
                t0:32 = mem32[stack + frame.p1]
                a0 = ctx
                a1:32 = ox:32
                a1:32 += t0:32
                a1:32 -= sw:32
                a2:32 = oy:32
                a3:32 = sw:32
                a4:32 = t0:32
                a5:32 = col:32
                invoke blit.fill_rect
                t1:32 = mem32[stack + frame.p0]
                t0:32 = mem32[stack + frame.p1]
                a0 = ctx
                a1:32 = ox:32
                a1:32 += t1:32
                a2:32 = oy:32
                a2:32 += sz:32
                a2:32 -= sw:32
                a3:32 = t0:32
                a4:32 = sw:32
                a5:32 = col:32
                invoke blit.fill_rect
                t1:32 = mem32[stack + frame.p0]
                t0:32 = mem32[stack + frame.p1]
                a0 = ctx
                a1:32 = ox:32
                a1:32 += sz:32
                a1:32 -= sw:32
                a2:32 = oy:32
                a2:32 += t1:32
                a3:32 = sw:32
                a4:32 = t0:32
                a5:32 = col:32
                invoke blit.fill_rect
                goto .done
            end

            // ---- UI_ICO_PALETTE (12): crisp 2x2 appearance swatch grid ----
            if t0:32 == UI_ICO_PALETTE then
                t1:32 = sw:32
                if t1:32 <s 2 then
                    t1:32 = 2
                end
                mem32[stack + frame.p0] = t1:32     // gap
                t0:32 = sz:32
                t0:32 -= t1:32
                t0:32 >>= 1
                mem32[stack + frame.p1] = t0:32     // tile
                // Top-left solid
                a0 = ctx
                a1:32 = ox:32
                a2:32 = oy:32
                a3:32 = t0:32
                a4:32 = t0:32
                a5:32 = col:32
                invoke blit.fill_rect
                // Top-right hollow (4 bars)
                t0:32 = mem32[stack + frame.p1]
                t1:32 = mem32[stack + frame.p0]
                a0 = ctx
                a1:32 = ox:32
                a1:32 += t0:32
                a1:32 += t1:32
                a2:32 = oy:32
                a3:32 = t0:32
                a4:32 = sw:32
                a5:32 = col:32
                invoke blit.fill_rect
                t0:32 = mem32[stack + frame.p1]
                t1:32 = mem32[stack + frame.p0]
                a0 = ctx
                a1:32 = ox:32
                a1:32 += t0:32
                a1:32 += t1:32
                a2:32 = oy:32
                a2:32 += t0:32
                a2:32 -= sw:32
                a3:32 = t0:32
                a4:32 = sw:32
                a5:32 = col:32
                invoke blit.fill_rect
                t0:32 = mem32[stack + frame.p1]
                t1:32 = mem32[stack + frame.p0]
                a0 = ctx
                a1:32 = ox:32
                a1:32 += t0:32
                a1:32 += t1:32
                a2:32 = oy:32
                a3:32 = sw:32
                a4:32 = t0:32
                a5:32 = col:32
                invoke blit.fill_rect
                t0:32 = mem32[stack + frame.p1]
                t1:32 = mem32[stack + frame.p0]
                a0 = ctx
                a1:32 = ox:32
                a1:32 += t0:32
                a1:32 += t1:32
                a1:32 += t0:32
                a1:32 -= sw:32
                a2:32 = oy:32
                a3:32 = sw:32
                a4:32 = t0:32
                a5:32 = col:32
                invoke blit.fill_rect
                // Bottom-left solid
                t0:32 = mem32[stack + frame.p1]
                t1:32 = mem32[stack + frame.p0]
                a0 = ctx
                a1:32 = ox:32
                a2:32 = oy:32
                a2:32 += t0:32
                a2:32 += t1:32
                a3:32 = t0:32
                a4:32 = t0:32
                a5:32 = col:32
                invoke blit.fill_rect
                // Bottom-right solid
                t0:32 = mem32[stack + frame.p1]
                t1:32 = mem32[stack + frame.p0]
                a0 = ctx
                a1:32 = ox:32
                a1:32 += t0:32
                a1:32 += t1:32
                a2:32 = oy:32
                a2:32 += t0:32
                a2:32 += t1:32
                a3:32 = t0:32
                a4:32 = t0:32
                a5:32 = col:32
                invoke blit.fill_rect
                goto .done
            end

            // ---- UI_ICO_KEYS (13): crisp keyboard / shortcuts glyph ----
            if t0:32 == UI_ICO_KEYS then
                t1:32 = sz:32
                t1:32 >>= 2
                mem32[stack + frame.p0] = t1:32
                t0:32 = sz:32
                t0:32 -= t1:32
                t0:32 -= t1:32
                if t0:32 <s 6 then
                    t0:32 = 6
                end
                mem32[stack + frame.p1] = t0:32     // kb_h
                a0 = ctx
                a1:32 = ox:32
                a2:32 = oy:32
                a2:32 += t1:32
                a3:32 = sz:32
                a4:32 = sw:32
                a5:32 = col:32
                invoke blit.fill_rect
                t1:32 = mem32[stack + frame.p0]
                t0:32 = mem32[stack + frame.p1]
                a0 = ctx
                a1:32 = ox:32
                a2:32 = oy:32
                a2:32 += t1:32
                a2:32 += t0:32
                a2:32 -= sw:32
                a3:32 = sz:32
                a4:32 = sw:32
                a5:32 = col:32
                invoke blit.fill_rect
                t1:32 = mem32[stack + frame.p0]
                t0:32 = mem32[stack + frame.p1]
                a0 = ctx
                a1:32 = ox:32
                a2:32 = oy:32
                a2:32 += t1:32
                a3:32 = sw:32
                a4:32 = t0:32
                a5:32 = col:32
                invoke blit.fill_rect
                t1:32 = mem32[stack + frame.p0]
                t0:32 = mem32[stack + frame.p1]
                a0 = ctx
                a1:32 = ox:32
                a1:32 += sz:32
                a1:32 -= sw:32
                a2:32 = oy:32
                a2:32 += t1:32
                a3:32 = sw:32
                a4:32 = t0:32
                a5:32 = col:32
                invoke blit.fill_rect
                // Inner bar
                a0 = ctx
                a1:32 = sz:32
                a1:32 >>= 2
                a1:32 += ox:32
                a2:32 = sz:32
                a2:32 -= sw:32
                a2:32 >>= 1
                a2:32 += oy:32
                a3:32 = sz:32
                a3:32 >>= 1
                a4:32 = sw:32
                a5:32 = col:32
                invoke blit.fill_rect
                goto .done
            end

            // ---- UI_ICO_TYPE (14): crisp serifed typography 'T' glyph ----
            if t0:32 == UI_ICO_TYPE then
                // Top horizontal bar
                a0 = ctx
                a1:32 = ox:32
                a2:32 = oy:32
                a2:32 += sw:32
                a3:32 = sz:32
                a4:32 = sw:32
                a5:32 = col:32
                invoke blit.fill_rect
                // Left & right tiny drop serifs
                a0 = ctx
                a1:32 = ox:32
                a2:32 = oy:32
                a2:32 += sw:32
                a3:32 = sw:32
                a4:32 = sw:32
                a4:32 <<= 1
                a5:32 = col:32
                invoke blit.fill_rect
                a0 = ctx
                a1:32 = ox:32
                a1:32 += sz:32
                a1:32 -= sw:32
                a2:32 = oy:32
                a2:32 += sw:32
                a3:32 = sw:32
                a4:32 = sw:32
                a4:32 <<= 1
                a5:32 = col:32
                invoke blit.fill_rect
                // Centered vertical stem
                a0 = ctx
                a1:32 = sz:32
                a1:32 -= sw:32
                a1:32 >>= 1
                a1:32 += ox:32
                a2:32 = oy:32
                a2:32 += sw:32
                a3:32 = sw:32
                a4:32 = sz:32
                a4:32 -= sw:32
                a4:32 -= sw:32
                a5:32 = col:32
                invoke blit.fill_rect
                // Bottom foot
                a0 = ctx
                a1:32 = sz:32
                a1:32 >>= 2
                a1:32 += ox:32
                a2:32 = oy:32
                a2:32 += sz:32
                a2:32 -= sw:32
                a2:32 -= sw:32
                a3:32 = sz:32
                a3:32 >>= 1
                a4:32 = sw:32
                a5:32 = col:32
                invoke blit.fill_rect
            end
        .done:
        end
        ret
    end

// 12. ui_icon_close(arg0=UiContext*, arg1=cx, arg2=cy, arg3=sz_px, arg4=rgb24)
ui_icon_close:
    do
        let a4 @ abi.arg4, a5 @ abi.arg5
        frame save abi.lr, align 16
            a5:32 = a4:32
            a4:32 = UI_ICO_CLOSE
            invoke ui_px_icon
        end
        ret
    end

// 13. ui_icon_plus(arg0=UiContext*, arg1=cx, arg2=cy, arg3=sz_px, arg4=rgb24)
ui_icon_plus:
    do
        let a4 @ abi.arg4, a5 @ abi.arg5
        frame save abi.lr, align 16
            a5:32 = a4:32
            a4:32 = UI_ICO_PLUS
            invoke ui_px_icon
        end
        ret
    end

// 14. ui_icon_sliders(arg0=UiContext*, arg1=cx, arg2=cy, arg3=sz_px, arg4=rgb24)
ui_icon_sliders:
    do
        let a4 @ abi.arg4, a5 @ abi.arg5
        frame save abi.lr, align 16
            a5:32 = a4:32
            a4:32 = UI_ICO_SLIDERS
            invoke ui_px_icon
        end
        ret
    end

// 15. ui_app_badge(arg0=UiContext*, arg1=x, arg2=y, arg3=sz_px, arg4=badge_rgb)
// Rounded-square badge with pixel-snapped terminal ('>_') mark!
ui_app_badge:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
        let t0 @ abi.t0
        let ctx @ abi.s0, rx @ abi.s1, ry @ abi.s2, sz @ abi.s3, rgb @ abi.s4, ins @ abi.s5

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, align 16
            ctx = a0
            rx:32 = a1:32
            ry:32 = a2:32
            sz:32 = a3:32
            rgb:32 = a4:32
            ins:32 = sz:32
            ins:32 >>= 2

            // Rounded-square badge (radius = sz / 4)
            a0 = ctx
            a1:32 = rx:32
            a2:32 = ry:32
            a3:32 = sz:32
            a3:32 <<= 16
            a3:32 |= sz:32
            a4:32 = ins:32
            a5:32 = rgb:32
            a5:32 |= 0xFF000000
            invoke blit.fill_round_rect_aa

            // Pixel-snapped terminal ('>_') glyph centered inside badge
            a0 = ctx
            a1:32 = sz:32
            a1:32 >>= 1
            a1:32 += rx:32
            a2:32 = sz:32
            a2:32 >>= 1
            a2:32 += ry:32
            a3:32 = sz:32
            a3:32 -= ins:32
            a4:32 = UI_ICO_TERMINAL
            movi @a5, 0x00FFFFFF
            invoke ui_px_icon
        end
        ret
    end

// 16. ui_pane_actions(arg0=UiContext*, arg1=right_x, arg2=mid_y,
//                     arg3=(zoomed_bit<<27)|(hov_act_0_4<<24)|fg_rgb)
// Draws 4 razor-sharp pixel-snapped pane action icons (split-V, split-H, zoom/unzoom, close)
ui_pane_actions:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
        let t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0
        let ctx @ abi.s0, rx @ abi.s1, my @ abi.s2, fg_rgb @ abi.s3, sz @ abi.s4, step @ abi.s5

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, locals(hov_act: u32, zoomed: u32, hov_rad: u32, hov_bg: u32, cur_col: u32), align 16
            ctx = a0
            rx:32 = a1:32
            my:32 = a2:32

            t0:32 = a3:32
            t0:32 >>= 24
            t0:32 &= 7
            mem32[stack + frame.hov_act] = t0:32
            t0:32 = a3:32
            t0:32 >>= 27
            t0:32 &= 1
            mem32[stack + frame.zoomed] = t0:32

            fg_rgb:32 = a3:32
            fg_rgb:32 &= 0x00FFFFFF

            a0:32 = 11
            a1:32 = mem32[ctx + UiContext.dpi]
            invoke ui_dp
            sz:32 = res:32

            a0:32 = 18
            a1:32 = mem32[ctx + UiContext.dpi]
            invoke ui_dp
            step:32 = res:32

            a0:32 = 9
            a1:32 = mem32[ctx + UiContext.dpi]
            invoke ui_dp
            mem32[stack + frame.hov_rad] = res:32

            t0:32 = mem32[ctx + UiContext.is_light]
            if t0:32 ~= 0 then
                movi @a0, 0x00000000
                a1:32 = 18
            else
                movi @a0, 0x00FFFFFF
                a1:32 = 20
            end
            invoke blit.premul_rgb
            mem32[stack + frame.hov_bg] = res:32

            // ---- 1. Rightmost: Close 'x' (hov_act == 4) ----
            t0:32 = fg_rgb:32
            t1:32 = mem32[stack + frame.hov_act]
            if t1:32 == 4 then
                movi @a0, 0x00C42B1C
                a1:32 = 220
                invoke blit.premul_rgb
                a4:32 = res:32
                a0 = ctx
                a1:32 = rx:32
                a2:32 = my:32
                a3:32 = mem32[stack + frame.hov_rad]
                invoke blit.fill_disc_aa
                movi @t0, 0x00FFFFFF
            end
            a0 = ctx
            a1:32 = rx:32
            a2:32 = my:32
            a3:32 = sz:32
            a4:32 = UI_ICO_CLOSE
            a5:32 = t0:32
            invoke ui_px_icon

            // ---- 2. Zoom / Unzoom (hov_act == 3) ----
            rx:32 -= step:32
            t0:32 = fg_rgb:32
            t1:32 = mem32[stack + frame.zoomed]
            if t1:32 ~= 0 then
                t0:32 = mem32[ctx + UiContext.accent]
            end
            t1:32 = mem32[stack + frame.hov_act]
            if t1:32 == 3 then
                mem32[stack + frame.cur_col] = t0:32
                a0 = ctx
                a1:32 = rx:32
                a2:32 = my:32
                a3:32 = mem32[stack + frame.hov_rad]
                a4:32 = mem32[stack + frame.hov_bg]
                invoke blit.fill_disc_aa
                t0:32 = mem32[ctx + UiContext.fg_pri]
                t1:32 = mem32[stack + frame.zoomed]
                if t1:32 ~= 0 then
                    t0:32 = mem32[ctx + UiContext.accent]
                end
            end
            a0 = ctx
            a1:32 = rx:32
            a2:32 = my:32
            a3:32 = sz:32
            a4:32 = UI_ICO_ZOOM
            t1:32 = mem32[stack + frame.zoomed]
            if t1:32 ~= 0 then
                a4:32 = UI_ICO_UNZOOM
            end
            a5:32 = t0:32
            invoke ui_px_icon

            // ---- 3. Split-H rows (hov_act == 2) ----
            rx:32 -= step:32
            t0:32 = fg_rgb:32
            t1:32 = mem32[stack + frame.hov_act]
            if t1:32 == 2 then
                a0 = ctx
                a1:32 = rx:32
                a2:32 = my:32
                a3:32 = mem32[stack + frame.hov_rad]
                a4:32 = mem32[stack + frame.hov_bg]
                invoke blit.fill_disc_aa
                t0:32 = mem32[ctx + UiContext.fg_pri]
            end
            a0 = ctx
            a1:32 = rx:32
            a2:32 = my:32
            a3:32 = sz:32
            a4:32 = UI_ICO_SPLIT_H
            a5:32 = t0:32
            invoke ui_px_icon

            // ---- 4. Split-V columns (hov_act == 1) ----
            rx:32 -= step:32
            t0:32 = fg_rgb:32
            t1:32 = mem32[stack + frame.hov_act]
            if t1:32 == 1 then
                a0 = ctx
                a1:32 = rx:32
                a2:32 = my:32
                a3:32 = mem32[stack + frame.hov_rad]
                a4:32 = mem32[stack + frame.hov_bg]
                invoke blit.fill_disc_aa
                t0:32 = mem32[ctx + UiContext.fg_pri]
            end
            a0 = ctx
            a1:32 = rx:32
            a2:32 = my:32
            a3:32 = sz:32
            a4:32 = UI_ICO_SPLIT_V
            a5:32 = t0:32
            invoke ui_px_icon
        end
        ret
    end

// 17. ui_panel(arg0=UiContext*, arg1=abi.Rect*, arg2=title_cstr, arg3=close_hover)
// Seamless 10dp AA rounded macOS Preferences modal sheet (no peeking square corners!).
ui_panel:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let a4 @ abi.arg4, a5 @ abi.arg5, t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0, res1 @ abi.ret1
        let ctx @ abi.s0, rx @ abi.s1, ry @ abi.s2, rw @ abi.s3, rh @ abi.s4, cl_hov @ abi.s5

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, locals(rect: abi.Rect, title: u64, rad: u32, hdr_h: u32, fill_p: u32, tlen: u32, th_px: u32, cl_cx: i32, cl_cy: i32), align 16
            ctx = a0
            rx:32 = mem32[a1 + abi.Rect.x]
            ry:32 = mem32[a1 + abi.Rect.y]
            rw:32 = mem32[a1 + abi.Rect.w]
            rh:32 = mem32[a1 + abi.Rect.h]
            mem32[stack + frame.rect + abi.Rect.x] = rx:32
            mem32[stack + frame.rect + abi.Rect.y] = ry:32
            mem32[stack + frame.rect + abi.Rect.w] = rw:32
            mem32[stack + frame.rect + abi.Rect.h] = rh:32
            mem64[stack + frame.title] = a2
            cl_hov:32 = a3:32

            a0:32 = 12
            a1:32 = mem32[ctx + UiContext.dpi]
            invoke ui_dp
            mem32[stack + frame.rad] = res:32

            a0:32 = 44
            a1:32 = mem32[ctx + UiContext.dpi]
            invoke ui_dp
            mem32[stack + frame.hdr_h] = res:32

            // Main rounded modal card with deep macOS soft drop shadow & subtle 0.5pt rim
            a0:32 = mem32[ctx + UiContext.panel_bg]
            a1:32 = 255
            invoke blit.premul_rgb
            mem32[stack + frame.fill_p] = res:32

            t0:32 = mem32[ctx + UiContext.is_light]
            if t0:32 ~= 0 then
                movi @a0, 0x00000000
                a1:32 = 36
            else
                movi @a0, 0x00FFFFFF
                a1:32 = 26
            end
            invoke blit.premul_rgb
            a4:32 = res:32

            a0 = ctx
            addr_stack @a1, frame.rect
            a2:32 = mem32[stack + frame.rad]
            a3:32 = mem32[stack + frame.fill_p]
            a5:32 = 80
            invoke ui_round_card

            // Clean macOS modal: no heavy edge-to-edge titlebar rule (inset groups carry the rhythm!)

            // Centered 13pt proportional macOS modal title
            a3 = mem64[stack + frame.title]
            if a3 ~= 0 then
                t0 = 0
                while t0:32 <u 48 do
                    t1:32 = mem8[a3 + t0]
                    if t1:32 == 0 then
                        goto .got_tlen
                    end
                    t0:32 += 1
                end
            .got_tlen:
                mem32[stack + frame.tlen] = t0:32
                a0 = ctx
                a1:32 = 1
                invoke _ui_font_dims
                mem32[stack + frame.th_px] = res1:32

                a0 = ctx
                a1 = mem64[stack + frame.title]
                a2:32 = mem32[stack + frame.tlen]
                a3:32 = 1
                invoke ui_measure_text
                a1:32 = rw:32
                a1:32 -= res:32
                a1:32 >>= 1
                a1:32 += rx:32

                a2:32 = mem32[stack + frame.hdr_h]
                t1:32 = mem32[stack + frame.th_px]
                a2:32 -= t1:32
                a2:32 >>= 1
                a2:32 += ry:32

                a0 = ctx
                a3 = mem64[stack + frame.title]
                a4:32 = mem32[stack + frame.tlen]
                a5:32 = mem32[ctx + UiContext.fg_pri]
                a5:32 |= 0x01000000
                invoke ui_text
            end

            // Crisp 12dp 'x' inside a 22dp hover circle aligned with title center!
            a0:32 = 22
            a1:32 = mem32[ctx + UiContext.dpi]
            invoke ui_dp
            t0:32 = rx:32
            t0:32 += rw:32
            t0:32 -= res:32
            mem32[stack + frame.cl_cx] = t0:32
            t1:32 = mem32[stack + frame.hdr_h]
            t1:32 >>= 1
            t1:32 += ry:32
            mem32[stack + frame.cl_cy] = t1:32

            if cl_hov:32 ~= 0 then
                t0:32 = mem32[ctx + UiContext.is_light]
                if t0:32 ~= 0 then
                    movi @a0, 0x00000000
                    a1:32 = 20
                else
                    movi @a0, 0x00FFFFFF
                    a1:32 = 24
                end
                invoke blit.premul_rgb
                a4:32 = res:32
                a0:32 = 11
                a1:32 = mem32[ctx + UiContext.dpi]
                invoke ui_dp
                a3:32 = res:32
                a0 = ctx
                a1:32 = mem32[stack + frame.cl_cx]
                a2:32 = mem32[stack + frame.cl_cy]
                invoke blit.fill_disc_aa
            end

            a0:32 = 10
            a1:32 = mem32[ctx + UiContext.dpi]
            invoke ui_dp
            a3:32 = res:32
            a0 = ctx
            a1:32 = mem32[stack + frame.cl_cx]
            a2:32 = mem32[stack + frame.cl_cy]
            a4:32 = mem32[ctx + UiContext.fg_sec]
            if cl_hov:32 ~= 0 then
                a4:32 = mem32[ctx + UiContext.fg_pri]
            end
            invoke ui_icon_close
        end
        ret
    end

// 18. ui_jewel_disc(arg0=UiContext*, arg1=cx, arg2=cy, arg3=radius_px, arg4=rgb24)
// Refined Mavericks Aqua traffic-light jewel orb (subtle 1px dark rim + soft specular glint).
ui_jewel_disc:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4
        let res @ abi.ret0
        let ctx @ abi.s0, px_c @ abi.s1, py_c @ abi.s2, rad @ abi.s3, rgb @ abi.s4

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, align 16
            ctx = a0
            px_c:32 = a1:32
            py_c:32 = a2:32
            rad:32 = a3:32
            rgb:32 = a4:32

            // Subtle 1px dark outer jewel rim
            a0:32 = 0
            a1:32 = 54
            invoke blit.premul_rgb
            a4:32 = res:32
            a0 = ctx
            a1:32 = px_c:32
            a2:32 = py_c:32
            a3:32 = rad:32
            a3:32 += 1
            invoke blit.fill_disc_aa

            // Main jewel orb
            a0 = ctx
            a1:32 = px_c:32
            a2:32 = py_c:32
            a3:32 = rad:32
            a4:32 = rgb:32
            a4:32 |= 0xFF000000
            invoke blit.fill_disc_aa

            // Subtle soft top specular sheen
            movi @a0, 0x00FFFFFF
            a1:32 = 52
            invoke blit.premul_rgb
            a4:32 = res:32
            a0 = ctx
            a1:32 = px_c:32
            a2:32 = rad:32
            a2:32 >>= 2
            a3:32 = py_c:32
            a3:32 -= a2:32
            a2:32 = a3:32
            a3:32 = rad:32
            a3:32 >>= 1
            if a3:32 <u 2 then
                a3:32 = 2
            end
            invoke blit.fill_disc_aa
        end
        ret
    end

// 19. ui_divider(arg0=UiContext*, arg1=x, arg2=y, arg3=w)
ui_divider:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
        let t0 @ abi.t0, res @ abi.ret0
        let ctx @ abi.s0, rx @ abi.s1, ry @ abi.s2, rw @ abi.s3

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, align 16
            ctx = a0
            rx:32 = a1:32
            ry:32 = a2:32
            rw:32 = a3:32

            t0:32 = mem32[ctx + UiContext.is_light]
            if t0:32 ~= 0 then
                movi @a0, 0x00000000
                a1:32 = 18
            else
                movi @a0, 0x00FFFFFF
                a1:32 = 16
            end
            invoke blit.premul_rgb
            a5:32 = res:32
            a0 = ctx
            a1:32 = rx:32
            a2:32 = ry:32
            a3:32 = rw:32
            a4:32 = 1
            invoke blit.blend_color_rect
        end
        ret
    end

// ============================================================================
// 20. ui_toggle_switch(arg0=UiContext*, arg1=x_px, arg2=y_px, arg3=is_on, arg4=is_hovered)
// macOS / Windows 11 pill toggle switch (38dp x 20dp) with accent track & sculpted thumb.
// ============================================================================
ui_toggle_switch:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
        let t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0
        let ctx @ abi.s0, rx @ abi.s1, ry @ abi.s2, is_on @ abi.s3, hov @ abi.s4, dpi @ abi.s5

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, locals(tw: u32, th: u32, rad: u32, knob_r: u32, tr: abi.Rect, fill_p: u32), align 16
            ctx = a0
            rx:32 = a1:32
            ry:32 = a2:32
            is_on:32 = a3:32
            hov:32 = a4:32
            dpi:32 = mem32[ctx + UiContext.dpi]

            a0:32 = 38
            a1:32 = dpi:32
            invoke ui_dp
            mem32[stack + frame.tw] = res:32

            a0:32 = 20
            a1:32 = dpi:32
            invoke ui_dp
            mem32[stack + frame.th] = res:32
            t0:32 = res:32
            t0:32 >>= 1
            mem32[stack + frame.rad] = t0:32

            mem32[stack + frame.tr + abi.Rect.x] = rx:32
            mem32[stack + frame.tr + abi.Rect.y] = ry:32
            t0:32 = mem32[stack + frame.tw]
            mem32[stack + frame.tr + abi.Rect.w] = t0:32
            t0:32 = mem32[stack + frame.th]
            mem32[stack + frame.tr + abi.Rect.h] = t0:32

            // Track fill & border
            if is_on:32 ~= 0 then
                a0:32 = mem32[ctx + UiContext.accent]
                a0:32 |= 0xFF000000
                mem32[stack + frame.fill_p] = a0:32
                movi @a0, 0x00FFFFFF
                a1:32 = 36
                invoke blit.premul_rgb
                a4:32 = res:32
            else
                t0:32 = mem32[ctx + UiContext.is_light]
                if t0:32 ~= 0 then
                    movi @a0, 0x00CFD5E0
                    if hov:32 ~= 0 then
                        movi @a0, 0x00C2C9D6
                    end
                    a0:32 |= 0xFF000000
                    mem32[stack + frame.fill_p] = a0:32
                    movi @a0, 0x00000000
                    a1:32 = 36
                else
                    movi @a0, 0x00343946
                    if hov:32 ~= 0 then
                        movi @a0, 0x003E4454
                    end
                    a0:32 |= 0xFF000000
                    mem32[stack + frame.fill_p] = a0:32
                    movi @a0, 0x00FFFFFF
                    a1:32 = 30
                end
                invoke blit.premul_rgb
                a4:32 = res:32
            end

            a0 = ctx
            addr_stack @a1, frame.tr
            a2:32 = mem32[stack + frame.rad]
            a3:32 = mem32[stack + frame.fill_p]
            a5:32 = 0
            invoke ui_round_card

            // Circular thumb (radius = th/2 - dp(2))
            a0:32 = 2
            a1:32 = dpi:32
            invoke ui_dp
            t0:32 = mem32[stack + frame.rad]
            t0:32 -= res:32
            if t0:32 <u 4 then
                t0:32 = 4
            end
            mem32[stack + frame.knob_r] = t0:32

            // cx = ON ? (rx + tw - rad) : (rx + rad); cy = ry + rad
            if is_on:32 ~= 0 then
                a1:32 = rx:32
                t1:32 = mem32[stack + frame.tw]
                a1:32 += t1:32
                t1:32 = mem32[stack + frame.rad]
                a1:32 -= t1:32
            else
                a1:32 = rx:32
                t1:32 = mem32[stack + frame.rad]
                a1:32 += t1:32
            end
            a2:32 = ry:32
            t1:32 = mem32[stack + frame.rad]
            a2:32 += t1:32

            // Subtle drop shadow + crisp white knob
            a0 = ctx
            a2:32 += 1
            a3:32 = mem32[stack + frame.knob_r]
            movi @a4, 0x30000000
            invoke blit.fill_disc_aa

            if is_on:32 ~= 0 then
                a1:32 = rx:32
                t1:32 = mem32[stack + frame.tw]
                a1:32 += t1:32
                t1:32 = mem32[stack + frame.rad]
                a1:32 -= t1:32
            else
                a1:32 = rx:32
                t1:32 = mem32[stack + frame.rad]
                a1:32 += t1:32
            end
            a2:32 = ry:32
            t1:32 = mem32[stack + frame.rad]
            a2:32 += t1:32
            a0 = ctx
            a3:32 = mem32[stack + frame.knob_r]
            movi @a4, 0xFFFFFFFF
            invoke blit.fill_disc_aa
        end
        ret
    end

// ============================================================================
// 21. ui_text_input(arg0=UiContext*, arg1=abi.Rect*, arg2=text_cstr,
//                   arg3=placeholder_cstr_or_0, arg4=is_focused)
// Sunken rounded editable text field with accent focus ring & vertical caret.
// ============================================================================
ui_text_input:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
        let t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0
        let ctx @ abi.s0, r @ abi.s1, txt @ abi.s2, ph @ abi.s3, foc @ abi.s4, dpi @ abi.s5

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, locals(rad: u32, fill_p: u32, tlen: u32, pad: u32, tx: i32, ty: i32, tw: u32), align 16
            ctx = a0
            r = a1
            txt = a2
            ph = a3
            foc:32 = a4:32
            dpi:32 = mem32[ctx + UiContext.dpi]

            a0:32 = 6
            a1:32 = dpi:32
            invoke ui_dp
            mem32[stack + frame.rad] = res:32

            // Background well + border (bright accent border when focused!)
            t0:32 = mem32[ctx + UiContext.is_light]
            if t0:32 ~= 0 then
                movi @a0, 0x00FFFFFF
                a0:32 |= 0xFF000000
                mem32[stack + frame.fill_p] = a0:32
                if foc:32 ~= 0 then
                    a4:32 = mem32[ctx + UiContext.accent]
                    a4:32 |= 0xFF000000
                else
                    movi @a0, 0x00000000
                    a1:32 = 34
                    invoke blit.premul_rgb
                    a4:32 = res:32
                end
            else
                movi @a0, 0x00161921
                if foc:32 ~= 0 then
                    movi @a0, 0x001A1F2B
                end
                a0:32 |= 0xFF000000
                mem32[stack + frame.fill_p] = a0:32
                if foc:32 ~= 0 then
                    a4:32 = mem32[ctx + UiContext.accent]
                    a4:32 |= 0xFF000000
                else
                    movi @a0, 0x00FFFFFF
                    a1:32 = 24
                    invoke blit.premul_rgb
                    a4:32 = res:32
                end
            end

            a0 = ctx
            a1 = r
            a2:32 = mem32[stack + frame.rad]
            a3:32 = mem32[stack + frame.fill_p]
            a5:32 = 0
            invoke ui_round_card

            a0:32 = 8
            a1:32 = dpi:32
            invoke ui_dp
            mem32[stack + frame.pad] = res:32

            a0:32 = 15
            a1:32 = dpi:32
            invoke ui_dp
            t0:32 = mem32[r + abi.Rect.h]
            t0:32 -= res:32
            t0:32 >>= 1
            t1:32 = mem32[r + abi.Rect.y]
            t0:32 += t1:32
            mem32[stack + frame.ty] = t0:32

            t0:32 = mem32[r + abi.Rect.x]
            t1:32 = mem32[stack + frame.pad]
            t0:32 += t1:32
            mem32[stack + frame.tx] = t0:32

            // Compute text length (clamped 128)
            t0:32 = 0
            if txt ~= 0 then
                while t0:32 <u 127 do
                    t1:32 = mem8[txt + t0]
                    if t1:32 == 0 then
                        goto .len_done
                    end
                    t0:32 += 1
                end
            end
        .len_done:
            mem32[stack + frame.tlen] = t0:32

            if t0:32 ~= 0 then
                // Draw actual text clipped to field width
                a0 = ctx
                a1 = txt
                a2:32 = t0:32
                a3:32 = 0
                invoke ui_measure_text
                mem32[stack + frame.tw] = res:32

                a0 = ctx
                a1:32 = mem32[stack + frame.tx]
                a2:32 = mem32[stack + frame.ty]
                a3 = txt
                a4:32 = mem32[r + abi.Rect.w]
                t1:32 = mem32[stack + frame.pad]
                a4:32 -= t1:32
                a4:32 -= t1:32
                if a4:32 <s 4 then
                    a4:32 = 4
                end
                a4:32 <<= 16
                t1:32 = mem32[stack + frame.tlen]
                a4:32 |= t1:32
                a5:32 = mem32[ctx + UiContext.fg_pri]
                invoke ui_text_clipped
            else
                t0:32 = 0
                mem32[stack + frame.tw] = t0:32
                if foc:32 == 0 then
                    if ph ~= 0 then
                        t0:32 = 0
                        while t0:32 <u 64 do
                            t1:32 = mem8[ph + t0]
                            if t1:32 == 0 then
                                goto .ph_len_done
                            end
                            t0:32 += 1
                        end
                    .ph_len_done:
                        if t0:32 ~= 0 then
                            a0 = ctx
                            a1:32 = mem32[stack + frame.tx]
                            a2:32 = mem32[stack + frame.ty]
                            a3 = ph
                            a4:32 = mem32[r + abi.Rect.w]
                            t1:32 = mem32[stack + frame.pad]
                            a4:32 -= t1:32
                            a4:32 -= t1:32
                            if a4:32 <s 4 then
                                a4:32 = 4
                            end
                            a4:32 <<= 16
                            a4:32 |= t0:32
                            a5:32 = mem32[ctx + UiContext.fg_sec]
                            invoke ui_text_clipped
                        end
                    end
                end
            end

            // Focused vertical caret
            if foc:32 ~= 0 then
                a1:32 = mem32[stack + frame.tx]
                t0:32 = mem32[stack + frame.tw]
                a1:32 += t0:32
                a1:32 += 1
                t1:32 = mem32[r + abi.Rect.x]
                t0:32 = mem32[r + abi.Rect.w]
                t1:32 += t0:32
                t0:32 = mem32[stack + frame.pad]
                t1:32 -= t0:32
                if a1:32 >s t1:32 then
                    a1:32 = t1:32
                end
                a0 = ctx
                a2:32 = mem32[r + abi.Rect.y]
                a2:32 += 4
                a3:32 = 2
                a4:32 = mem32[r + abi.Rect.h]
                a4:32 -= 8
                if a4:32 <s 4 then
                    a4:32 = 4
                end
                a5:32 = mem32[ctx + UiContext.accent]
                a5:32 |= 0xFF000000
                invoke blit.fill_rect
            end
        end
        ret
    end

// ============================================================================
// 22. ui_spinbox(arg0=UiContext*, arg1=abi.Rect*, arg2=text_cstr,
//                arg3=is_focused, arg4=hover_part_0_3)
// Numeric stepper widget: [ - ] [  12 pt  ] [ + ] with direct typing support!
// ============================================================================
ui_spinbox:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
        let t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0
        let ctx @ abi.s0, r @ abi.s1, txt @ abi.s2, foc @ abi.s3, hov @ abi.s4, dpi @ abi.s5

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, locals(rad: u32, btn_w: u32, fill_p: u32, tlen: u32, tw: u32, tx: i32, ty: i32, ico_sz: u32), align 16
            ctx = a0
            r = a1
            txt = a2
            foc:32 = a3:32
            hov:32 = a4:32
            dpi:32 = mem32[ctx + UiContext.dpi]

            a0:32 = 6
            a1:32 = dpi:32
            invoke ui_dp
            mem32[stack + frame.rad] = res:32

            a0:32 = 26
            a1:32 = dpi:32
            invoke ui_dp
            // Clamp btn_w <= rect.w / 3
            t0:32 = mem32[r + abi.Rect.w]
            t0:32 >>= 2
            if res:32 >u t0:32 then
                res:32 = t0:32
            end
            mem32[stack + frame.btn_w] = res:32

            a0:32 = 9
            a1:32 = dpi:32
            invoke ui_dp
            mem32[stack + frame.ico_sz] = res:32

            // Outer sculpted container
            t0:32 = mem32[ctx + UiContext.is_light]
            if t0:32 ~= 0 then
                movi @a0, 0x00FFFFFF
                a0:32 |= 0xFF000000
                mem32[stack + frame.fill_p] = a0:32
                if foc:32 ~= 0 then
                    a4:32 = mem32[ctx + UiContext.accent]
                    a4:32 |= 0xFF000000
                else
                    movi @a0, 0x00000000
                    a1:32 = 34
                    invoke blit.premul_rgb
                    a4:32 = res:32
                end
            else
                movi @a0, 0x00181C24
                if foc:32 ~= 0 then
                    movi @a0, 0x001C2230
                end
                a0:32 |= 0xFF000000
                mem32[stack + frame.fill_p] = a0:32
                if foc:32 ~= 0 then
                    a4:32 = mem32[ctx + UiContext.accent]
                    a4:32 |= 0xFF000000
                else
                    movi @a0, 0x00FFFFFF
                    a1:32 = 24
                    invoke blit.premul_rgb
                    a4:32 = res:32
                end
            end

            a0 = ctx
            a1 = r
            a2:32 = mem32[stack + frame.rad]
            a3:32 = mem32[stack + frame.fill_p]
            a5:32 = 0
            invoke ui_round_card

            // Left [-] button tint + 1px divider
            t0:32 = mem32[ctx + UiContext.is_light]
            if t0:32 ~= 0 then
                movi @a0, 0x00000000
                a1:32 = 10
                if hov:32 == 1 then
                    a1:32 = 22
                end
            else
                movi @a0, 0x00FFFFFF
                a1:32 = 10
                if hov:32 == 1 then
                    a1:32 = 24
                end
            end
            invoke blit.premul_rgb
            a5:32 = res:32
            a0 = ctx
            a1:32 = mem32[r + abi.Rect.x]
            a1:32 += 1
            a2:32 = mem32[r + abi.Rect.y]
            a2:32 += 1
            a3:32 = mem32[stack + frame.btn_w]
            a3:32 -= 1
            a4:32 = mem32[r + abi.Rect.h]
            a4:32 -= 2
            invoke blit.blend_color_rect

            // Right [+] button tint
            t0:32 = mem32[ctx + UiContext.is_light]
            if t0:32 ~= 0 then
                movi @a0, 0x00000000
                a1:32 = 10
                if hov:32 == 3 then
                    a1:32 = 22
                end
            else
                movi @a0, 0x00FFFFFF
                a1:32 = 10
                if hov:32 == 3 then
                    a1:32 = 24
                end
            end
            invoke blit.premul_rgb
            a5:32 = res:32
            a0 = ctx
            a1:32 = mem32[r + abi.Rect.x]
            t0:32 = mem32[r + abi.Rect.w]
            a1:32 += t0:32
            t0:32 = mem32[stack + frame.btn_w]
            a1:32 -= t0:32
            a2:32 = mem32[r + abi.Rect.y]
            a2:32 += 1
            a3:32 = t0:32
            a3:32 -= 1
            a4:32 = mem32[r + abi.Rect.h]
            a4:32 -= 2
            invoke blit.blend_color_rect

            // Vertical hairline dividers separating [-] | value | [+]
            t0:32 = mem32[ctx + UiContext.is_light]
            if t0:32 ~= 0 then
                movi @a0, 0x00000000
                a1:32 = 22
            else
                movi @a0, 0x00FFFFFF
                a1:32 = 18
            end
            invoke blit.premul_rgb
            mem32[stack + frame.fill_p] = res:32

            a0 = ctx
            a1:32 = mem32[r + abi.Rect.x]
            t0:32 = mem32[stack + frame.btn_w]
            a1:32 += t0:32
            a2:32 = mem32[r + abi.Rect.y]
            a2:32 += 1
            a3:32 = 1
            a4:32 = mem32[r + abi.Rect.h]
            a4:32 -= 2
            a5:32 = mem32[stack + frame.fill_p]
            invoke blit.blend_color_rect

            a0 = ctx
            a1:32 = mem32[r + abi.Rect.x]
            t0:32 = mem32[r + abi.Rect.w]
            a1:32 += t0:32
            t0:32 = mem32[stack + frame.btn_w]
            a1:32 -= t0:32
            a2:32 = mem32[r + abi.Rect.y]
            a2:32 += 1
            a3:32 = 1
            a4:32 = mem32[r + abi.Rect.h]
            a4:32 -= 2
            a5:32 = mem32[stack + frame.fill_p]
            invoke blit.blend_color_rect

            // Crisp pixel-snapped '-' and '+' icons
            a0 = ctx
            a1:32 = mem32[stack + frame.btn_w]
            a1:32 >>= 1
            t0:32 = mem32[r + abi.Rect.x]
            a1:32 += t0:32
            a2:32 = mem32[r + abi.Rect.h]
            a2:32 >>= 1
            t0:32 = mem32[r + abi.Rect.y]
            a2:32 += t0:32
            a3:32 = mem32[stack + frame.ico_sz]
            a4:32 = UI_ICO_MIN
            a5:32 = mem32[ctx + UiContext.fg_pri]
            invoke ui_px_icon

            a0 = ctx
            a1:32 = mem32[r + abi.Rect.x]
            t0:32 = mem32[r + abi.Rect.w]
            a1:32 += t0:32
            t0:32 = mem32[stack + frame.btn_w]
            t0:32 >>= 1
            a1:32 -= t0:32
            a2:32 = mem32[r + abi.Rect.h]
            a2:32 >>= 1
            t0:32 = mem32[r + abi.Rect.y]
            a2:32 += t0:32
            a3:32 = mem32[stack + frame.ico_sz]
            a4:32 = UI_ICO_PLUS
            a5:32 = mem32[ctx + UiContext.fg_pri]
            invoke ui_px_icon

            // Centered numeric value text + focused caret
            t0:32 = 0
            if txt ~= 0 then
                while t0:32 <u 24 do
                    t1:32 = mem8[txt + t0]
                    if t1:32 == 0 then
                        goto .sp_len_done
                    end
                    t0:32 += 1
                end
            end
        .sp_len_done:
            mem32[stack + frame.tlen] = t0:32
            if t0:32 ~= 0 then
                a0 = ctx
                a1 = txt
                a2:32 = t0:32
                a3:32 = 0
                invoke ui_measure_text
                mem32[stack + frame.tw] = res:32
            else
                t0:32 = 0
                mem32[stack + frame.tw] = t0:32
            end

            a0:32 = 15
            a1:32 = dpi:32
            invoke ui_dp
            t0:32 = mem32[r + abi.Rect.h]
            t0:32 -= res:32
            t0:32 >>= 1
            t1:32 = mem32[r + abi.Rect.y]
            t0:32 += t1:32
            mem32[stack + frame.ty] = t0:32

            t0:32 = mem32[r + abi.Rect.w]
            t1:32 = mem32[stack + frame.tw]
            t0:32 -= t1:32
            t0:32 >>= 1
            t1:32 = mem32[r + abi.Rect.x]
            t0:32 += t1:32
            mem32[stack + frame.tx] = t0:32

            t0:32 = mem32[stack + frame.tlen]
            if t0:32 ~= 0 then
                a0 = ctx
                a1:32 = mem32[stack + frame.tx]
                a2:32 = mem32[stack + frame.ty]
                a3 = txt
                a4:32 = t0:32
                a5:32 = mem32[ctx + UiContext.fg_pri]
                invoke ui_text
            end

            if foc:32 ~= 0 then
                a0 = ctx
                a1:32 = mem32[stack + frame.tx]
                t0:32 = mem32[stack + frame.tw]
                a1:32 += t0:32
                a1:32 += 2
                a2:32 = mem32[r + abi.Rect.y]
                a2:32 += 4
                a3:32 = 2
                a4:32 = mem32[r + abi.Rect.h]
                a4:32 -= 8
                if a4:32 <s 4 then
                    a4:32 = 4
                end
                a5:32 = mem32[ctx + UiContext.accent]
                a5:32 |= 0xFF000000
                invoke blit.fill_rect
            end
        end
        ret
    end

// ============================================================================
// 23. ui_hex_input(arg0=UiContext*, arg1=abi.Rect*, arg2=rgb24,
//                  arg3=hex_cstr, arg4=is_focused)
// Live rounded color well swatch + editable #RRGGBB text input.
// ============================================================================
ui_hex_input:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
        let t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0
        let ctx @ abi.s0, r @ abi.s1, rgb @ abi.s2, txt @ abi.s3, foc @ abi.s4, dpi @ abi.s5

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, locals(sw_r: abi.Rect, tx_r: abi.Rect, sw_sz: u32, gap: u32), align 16
            ctx = a0
            r = a1
            rgb:32 = a2:32
            txt = a3
            foc:32 = a4:32
            dpi:32 = mem32[ctx + UiContext.dpi]

            t0:32 = mem32[r + abi.Rect.h]
            mem32[stack + frame.sw_sz] = t0:32

            a0:32 = 5
            a1:32 = dpi:32
            invoke ui_dp
            mem32[stack + frame.gap] = res:32

            // Left live color swatch square
            t0:32 = mem32[r + abi.Rect.x]
            mem32[stack + frame.sw_r + abi.Rect.x] = t0:32
            t0:32 = mem32[r + abi.Rect.y]
            mem32[stack + frame.sw_r + abi.Rect.y] = t0:32
            t0:32 = mem32[stack + frame.sw_sz]
            mem32[stack + frame.sw_r + abi.Rect.w] = t0:32
            mem32[stack + frame.sw_r + abi.Rect.h] = t0:32

            t0:32 = mem32[ctx + UiContext.is_light]
            if t0:32 ~= 0 then
                movi @a0, 0x00000000
                a1:32 = 42
            else
                movi @a0, 0x00FFFFFF
                a1:32 = 46
            end
            invoke blit.premul_rgb
            a4:32 = res:32
            a0:32 = 5
            a1:32 = dpi:32
            invoke ui_dp
            a2:32 = res:32
            a0 = ctx
            addr_stack @a1, frame.sw_r
            a3:32 = rgb:32
            a3:32 |= 0xFF000000
            a5:32 = 0
            invoke ui_round_card

            // Right #RRGGBB editable text field
            t0:32 = mem32[r + abi.Rect.x]
            t1:32 = mem32[stack + frame.sw_sz]
            t0:32 += t1:32
            t1:32 = mem32[stack + frame.gap]
            t0:32 += t1:32
            mem32[stack + frame.tx_r + abi.Rect.x] = t0:32
            t0:32 = mem32[r + abi.Rect.y]
            mem32[stack + frame.tx_r + abi.Rect.y] = t0:32
            t0:32 = mem32[r + abi.Rect.w]
            t1:32 = mem32[stack + frame.sw_sz]
            t0:32 -= t1:32
            t1:32 = mem32[stack + frame.gap]
            t0:32 -= t1:32
            if t0:32 <s 16 then
                t0:32 = 16
            end
            mem32[stack + frame.tx_r + abi.Rect.w] = t0:32
            t0:32 = mem32[r + abi.Rect.h]
            mem32[stack + frame.tx_r + abi.Rect.h] = t0:32

            a0 = ctx
            addr_stack @a1, frame.tx_r
            a2 = txt
            a3 = 0
            a4:32 = foc:32
            invoke ui_text_input
        end
        ret
    end

end
