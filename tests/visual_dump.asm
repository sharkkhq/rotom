// tests/visual_dump.asm — Headless Native-DPI Visual Snapshot Harness (1620x1020 @ 144 DPI / 150%)
// Renders realistic multi-tab, split-pane Dark Mavericks, Light Rex, and Settings-open frames
// using real Windows CascadiaMono.ttf + segoeui.ttf + std/gfx/{ttf,blit,boxdraw} + src/{ui,paint,settings,layout,vt,screen}.

if_arch x86
    bits 64
end
org 0x400000

import "std/gfx/blit.asm" as blit
import "std/gfx/ttf.asm" as sttf
import "std/gfx/boxdraw.asm" as boxdraw
import "abi.asm" as abi
import "linux.asm" as linux
import "unicode.asm" as unicode
import "font.asm" as font
import "icons.asm" as icons
import "screen.asm" as scr
import "vt.asm" as vt
import "layout.asm" as lay
import "svg.asm" as svg
import "themes.asm" as themes
import "ui.asm" as ui
import "paint.asm" as paint
import "profiles.asm" as prof
import "settings.asm" as settings

SHOT_W      = 1620
SHOT_H      = 1020
SHOT_DPI    = 144
SHOT_PIXELS = SHOT_W * SHOT_H
SHOT_BYTES  = SHOT_PIXELS * 4

ehdr:
    emit abi.elf64_wx_header(entry=_start, base=ehdr, rx_size=text_end - ehdr, rw_off=text_end - ehdr, rw_vaddr=text_end, rw_filesz=0, rw_memsz=bss_end - text_end)

// Helper: dump_raw(arg0=path_cstr, arg1=buf_ptr, arg2=byte_len)
dump_raw:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let res @ abi.ret0
        let fd @ abi.s0, buf @ abi.s1, sz @ abi.s2

        frame save abi.lr, abi.s0, abi.s1, abi.s2, align 16
            buf = a1
            sz = a2
            a1 = a0
            movi @a0, abi.AT_FDCWD
            a2 = abi.O_WRONLY | abi.O_CREAT | abi.O_TRUNC
            a3 = 0x1A4
            invoke linux.sys_openat
            if res <s 0 then
                goto .done
            end
            fd = res
            a0 = fd
            a1 = buf
            a2 = sz
            invoke linux.sys_write_all
            a0 = fd
            invoke linux.sys_close
        .done:
        end
        ret
    end

// Helper: load_ttf(arg0=path_cstr, arg1=buf_ptr, arg2=max_sz, arg3=TtfFont* out) -> ret0=1 ok
load_ttf:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4
        let res @ abi.ret0
        let buf @ abi.s0, max_sz @ abi.s1, font_out @ abi.s2, fd @ abi.s3, rd @ abi.s4

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, align 16
            buf = a1
            max_sz = a2
            font_out = a3

            a1 = a0
            movi @a0, abi.AT_FDCWD
            a2 = abi.O_RDONLY
            a3 = 0
            invoke linux.sys_openat
            if res <s 0 then
                res = 0
                goto .done
            end
            fd = res
            a0 = fd
            a1 = buf
            a2 = max_sz
            invoke linux.sys_read
            rd = res
            a0 = fd
            invoke linux.sys_close
            if rd <=s 64 then
                res = 0
                goto .done
            end

            movi @a0, sttf.TTF_WORKSPACE_SZ
            invoke linux.sys_mmap_anon
            a3 = res
            a0 = font_out
            a1 = buf
            a2 = rd
            movi @a4, sttf.TTF_WORKSPACE_SZ
            invoke sttf.ttf_init_checked
        .done:
        end
        ret
    end

// Helper: feed_panes(arg0=is_light)
feed_panes:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let is_lite @ abi.s0

        frame save abi.lr, abi.s0, align 16
            is_lite:32 = a0:32

            addr.near @a0, scr0
            a1 = 74
            a2 = 38
            invoke scr.screen_init
            addr.near @a0, vt0
            invoke vt.vt_init

            addr.near @a0, scr1
            a1 = 74
            a2 = 18
            invoke scr.screen_init
            addr.near @a0, vt1
            invoke vt.vt_init

            addr.near @a0, scr2
            a1 = 74
            a2 = 18
            invoke scr.screen_init
            addr.near @a0, vt2
            invoke vt.vt_init

            if is_lite:32 ~= 0 then
                addr.near @a0, vt0
                addr.near @a1, scr0
                addr.near @a2, demo_p0_lite
                movi @a3, demo_p0_lite_end - demo_p0_lite
                invoke vt.vt_feed

                addr.near @a0, vt1
                addr.near @a1, scr1
                addr.near @a2, demo_p1_lite
                movi @a3, demo_p1_lite_end - demo_p1_lite
                invoke vt.vt_feed

                addr.near @a0, vt2
                addr.near @a1, scr2
                addr.near @a2, demo_p2_lite
                movi @a3, demo_p2_lite_end - demo_p2_lite
                invoke vt.vt_feed
            else
                addr.near @a0, vt0
                addr.near @a1, scr0
                addr.near @a2, demo_p0_dark
                movi @a3, demo_p0_dark_end - demo_p0_dark
                invoke vt.vt_feed

                addr.near @a0, vt1
                addr.near @a1, scr1
                addr.near @a2, demo_p1_dark
                movi @a3, demo_p1_dark_end - demo_p1_dark
                invoke vt.vt_feed

                addr.near @a0, vt2
                addr.near @a1, scr2
                addr.near @a2, demo_p2_dark
                movi @a3, demo_p2_dark_end - demo_p2_dark
                invoke vt.vt_feed
            end
        end
        ret
    end

// Helper: render_scene(arg0=ui_style, arg1=ui_flags, arg2=bg_alpha, arg3=settings_open, arg4=out_path)
render_scene:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
        let res @ abi.ret0, t0 @ abi.t0, t1 @ abi.t1
        let st_u @ abi.s0, flg_u @ abi.s1, alp_u @ abi.s2, sopen @ abi.s3, out_p @ abi.s4
        let p_surf @ abi.s5

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, locals(crect: abi.Rect, panes: abi.PanePlacement[abi.MAX_LEAVES_TAB], divs: abi.Rect[abi.MAX_NODES_PER_TAB], mut: settings.SettingsMut, pcnt: u32, idx: u32, hdr_h: u32), align 16
            st_u:32 = a0:32
            flg_u:32 = a1:32
            alp_u:32 = a2:32
            sopen:32 = a3:32
            out_p = a4

            // Feed theme-matched demo panes
            t0:32 = flg_u:32
            t0:32 &= abi.UI_THEME_MASK
            t0:32 >>= abi.UI_THEME_SHIFT
            a0:32 = 0
            if t0:32 == abi.THEME_LIGHT then
                a0:32 = 1
            end
            invoke feed_panes

            // Configure LayoutState
            addr.near @a0, lstate
            a1:32 = st_u:32
            invoke lay.layout_set_style
            addr.near @a0, lstate
            a1:32 = flg_u:32
            invoke lay.layout_set_ui_flags

            // Configure Surface
            addr.near @p_surf, surf
            mem32[p_surf + abi.Surface.reserved] = flg_u:32

            // Zero framebuffer
            a0 = mem64[p_surf + abi.Surface.pixels]
            movi @a1, SHOT_BYTES
            invoke linux.mem_zero

            // 1. Header bar
            a0 = p_surf
            addr.near @a1, lstate
            a2:32 = alp_u:32
            a3:32 = paint.PAINT_CHROME_FOCUSED | paint.PAINT_CHROME_CSD
            t0:32 = st_u:32
            t0:32 <<= paint.PAINT_CHROME_STYLE_SHIFT
            a3:32 |= t0:32
            if sopen:32 ~= 0 then
                a3:32 |= paint.PAINT_CHROME_SETTINGS_OPEN
            end
            invoke paint.paint_header_bar

            // 2. Content rect & split panes
            addr.near @a0, lstate
            invoke lay.layout_header_h
            mem32[stack + frame.hdr_h] = res:32
            t0 = 0
            mem32[stack + frame.crect + abi.Rect.x] = t0:32
            mem32[stack + frame.crect + abi.Rect.y] = res:32
            t0 = SHOT_W
            mem32[stack + frame.crect + abi.Rect.w] = t0:32
            t0 = SHOT_H
            t0:32 -= res:32
            mem32[stack + frame.crect + abi.Rect.h] = t0:32

            addr.near @a0, lstate
            addr_stack @a1, frame.crect
            addr_stack @a2, frame.panes
            a3 = abi.MAX_LEAVES_TAB
            invoke lay.layout_compute_panes
            mem32[stack + frame.pcnt] = res:32

            addr.near @a0, lstate
            addr_stack @a1, frame.crect
            addr_stack @a2, frame.divs
            a3 = abi.MAX_NODES_PER_TAB
            invoke lay.layout_compute_dividers

            a2:32 = res:32
            a0 = p_surf
            addr_stack @a1, frame.divs
            invoke paint.paint_dividers

            // 3. Paint visible panes
            t0 = 0
            mem32[stack + frame.idx] = t0:32
        .p_lp:
            t0:32 = mem32[stack + frame.idx]
            t1:32 = mem32[stack + frame.pcnt]
            if t0:32 >=u t1:32 then
                goto .p_done
            end
            t1 = abi.PanePlacement.SIZE
            t0 *= t1
            addr_stack @a2, frame.panes
            a2 += t0
            t1:32 = mem32[a2 + abi.PanePlacement.pane_id]
            if t1:32 == 0 then
                addr.near @a1, scr0
            elseif t1:32 == 1 then
                addr.near @a1, scr1
            else
                addr.near @a1, scr2
            end
            a4:32 = paint.PAINT_FLAG_WIN_FOCUSED | paint.PAINT_FLAG_CURSOR_BLINK | paint.PAINT_FLAG_FORCE_FULL | paint.PAINT_FLAG_MULTI_PANE
            t1:32 = mem32[a2 + abi.PanePlacement.is_active]
            if t1:32 ~= 0 then
                a4:32 |= paint.PAINT_FLAG_ACTIVE_PANE
            end
            t1:32 = st_u:32
            t1:32 <<= paint.PAINT_FLAG_STYLE_SHIFT
            a4:32 |= t1:32
            a2 += abi.PanePlacement.rect
            a0 = p_surf
            a3:32 = alp_u:32
            a5 = 1
            invoke paint.paint_pane

            t0:32 = mem32[stack + frame.idx]
            t0:32 += 1
            mem32[stack + frame.idx] = t0:32
            goto .p_lp
        .p_done:

            // 4. Optional Settings panel
            if sopen:32 ~= 0 then
                addr.near @a1, sstate
                t0 = 1
                mem32[a1 + settings.SettingsState.open] = t0:32
                t0 = 0
                mem32[a1 + settings.SettingsState.sel_row] = t0:32
                t0 = -1
                mem32[a1 + settings.SettingsState.hover_row] = t0:32
                mem32[a1 + settings.SettingsState.hover_col] = t0:32
                mem32[stack + frame.mut + settings.SettingsMut.ui_style] = st_u:32
                mem32[stack + frame.mut + settings.SettingsMut.ui_flags] = flg_u:32
                mem32[stack + frame.mut + settings.SettingsMut.bg_alpha] = alp_u:32
                t0 = 1
                mem32[stack + frame.mut + settings.SettingsMut.scale] = t0:32

                a0 = p_surf
                addr_stack @a2, frame.mut
                invoke settings.settings_paint
            end

            // 5. Window frame
            a0 = p_surf
            a1:32 = alp_u:32
            a2 = abi.WIN_STATE_CSD | abi.WIN_STATE_FOCUSED
            a3:32 = 1
            t0:32 = st_u:32
            t0:32 <<= paint.PAINT_FRAME_STYLE_SHIFT
            a3:32 |= t0:32
            invoke paint.paint_window_frame

            // 6. Dump raw BGRA8888
            a0 = out_p
            a1 = mem64[p_surf + abi.Surface.pixels]
            movi @a2, SHOT_BYTES
            invoke dump_raw
        end
        ret
    end

align 16
_start:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4
        let res @ abi.ret0, t0 @ abi.t0, t1 @ abi.t1

        movi @a0, SHOT_BYTES
        invoke linux.sys_mmap_anon
        addr.near @t0, surf
        mem64[t0 + abi.Surface.pixels] = res
        t1 = SHOT_W
        mem32[t0 + abi.Surface.width] = t1:32
        t1 = SHOT_H
        mem32[t0 + abi.Surface.height] = t1:32
        t1 = SHOT_W * 4
        mem32[t0 + abi.Surface.stride_bytes] = t1:32
        addr.near @t1, fatlas
        mem64[t0 + abi.Surface.font_atlas] = t1

        // Load real Windows CascadiaMono.ttf into FontAtlas.ttf_font
        addr.near @a0, path_mono
        addr.near @a1, mono_file_buf
        movi @a2, 524288
        addr.near @a3, ttf_mono_obj
        invoke load_ttf
        if res ~= 0 then
            addr.near @t0, fatlas
            addr.near @t1, ttf_mono_obj
            movi @a0, abi.FontAtlas.ttf_font
            mem64[t0 + a0] = t1
            movi @a0, abi.FontAtlas.loaded
            t1 = 1
            mem32[t0 + a0] = t1:32
        end

        // Load real Windows segoeui.ttf into FontAtlas.ui_ttf (proportional system UI font!)
        addr.near @a0, path_ui
        addr.near @a1, ui_file_buf
        movi @a2, 1048576
        addr.near @a3, ttf_ui_obj
        invoke load_ttf
        if res ~= 0 then
            addr.near @t0, fatlas
            addr.near @t1, ttf_ui_obj
            movi @a0, abi.FontAtlas.ui_ttf
            mem64[t0 + a0] = t1
        end

        // Build 3-tab + 3-pane split layout
        addr.near @a0, lstate
        invoke lay.layout_init
        addr.near @a0, lstate
        a1 = 0
        invoke lay.layout_add_tab
        addr.near @a0, lstate
        a1 = 0
        addr.near @a2, title_tab0
        a3 = 11
        invoke lay.layout_set_tab_title

        addr.near @a0, lstate
        a1 = 3
        invoke lay.layout_add_tab
        addr.near @a0, lstate
        a1 = 1
        addr.near @a2, title_tab1
        a3 = 11
        invoke lay.layout_set_tab_title

        addr.near @a0, lstate
        a1 = 4
        invoke lay.layout_add_tab
        addr.near @a0, lstate
        a1 = 2
        addr.near @a2, title_tab2
        a3 = 6
        invoke lay.layout_set_tab_title

        addr.near @a0, lstate
        a1 = 0
        invoke lay.layout_set_active_tab
        addr.near @a0, lstate
        a1 = abi.SPLIT_LEFT_RIGHT
        a2 = 1
        invoke lay.layout_split_active
        addr.near @a0, lstate
        a1 = abi.SPLIT_TOP_BOTTOM
        a2 = 2
        invoke lay.layout_split_active
        addr.near @a0, lstate
        a1 = 0
        invoke lay.layout_set_active_pane

        // Shot 1: Mavericks Dark + Windows Metro + Chrome Tabs
        a0 = abi.STYLE_MAVERICKS
        movi @a1, abi.UI_FLAG_WIN_METRO | abi.UI_FLAG_SETTINGS_BTN | (SHOT_DPI << abi.UI_DPI_SHIFT)
        a2 = 250
        a3 = 0
        addr.near @a4, out_shot1
        invoke render_scene

        // Shot 2: Mavericks Rex Light + Windows Metro + Chrome Tabs
        a0 = abi.STYLE_MAVERICKS
        movi @a1, abi.UI_FLAG_WIN_METRO | abi.UI_FLAG_SETTINGS_BTN | (abi.THEME_LIGHT << abi.UI_THEME_SHIFT) | (SHOT_DPI << abi.UI_DPI_SHIFT)
        a2 = 255
        a3 = 0
        addr.near @a4, out_shot2
        invoke render_scene

        // Shot 3: Mavericks Dark + macOS Traffic Lights + Settings Panel Open
        a0 = abi.STYLE_MAVERICKS
        movi @a1, abi.UI_FLAG_SETTINGS_BTN | (SHOT_DPI << abi.UI_DPI_SHIFT)
        a2 = 250
        a3 = 1
        addr.near @a4, out_shot3
        invoke render_scene

        // Shot 4: Mavericks Rex Light + macOS Traffic Lights + Settings Panel Open
        a0 = abi.STYLE_MAVERICKS
        movi @a1, abi.UI_FLAG_SETTINGS_BTN | (abi.THEME_LIGHT << abi.UI_THEME_SHIFT) | (SHOT_DPI << abi.UI_DPI_SHIFT)
        a2 = 255
        a3 = 1
        addr.near @a4, out_shot4
        invoke render_scene

        a0 = 0
        invoke linux.sys_exit_group
    end

emit linux.text
emit unicode.text
emit font.text
emit icons.text
emit scr.text
emit vt.text
emit lay.text
emit blit.text
emit sttf.text
emit boxdraw.text
emit svg.text
emit themes.text
emit ui.text
emit paint.text
emit prof.text
emit settings.text

align 8
path_mono:  cstr "/mnt/c/Windows/Fonts/CascadiaMono.ttf"
path_ui:    cstr "/mnt/c/Windows/Fonts/segoeui.ttf"
out_shot1:  cstr "/tmp/opencode/shot_dark_metro.raw"
out_shot2:  cstr "/tmp/opencode/shot_light_metro.raw"
out_shot3:  cstr "/tmp/opencode/shot_settings.raw"
out_shot4:  cstr "/tmp/opencode/shot_settings_light.raw"

title_tab0: byte "Claude Code"
title_tab1: byte "Git Changes"
title_tab2: byte "Neovim"

// Dark theme panes (real OSC 0 pane titles + Unicode glyphs + full-width 74-col diffs + 4.5:1 dim text!)
demo_p0_dark:
    byte 27, "]0;Claude Code - ~/code/storefront", 7
    byte 27, "[38;2;158;166;184m❯", 27, "[0m Add Apple Pay to the checkout sheet. Keep the card fallback", 13, 10
    byte "  and cover both with tests.", 13, 10, 13, 10
    byte 27, "[38;2;126;231;135m● ", 27, "[0m", 27, "[1mRead", 27, "[0m", 27, "[38;2;158;166;184m(src/checkout/CheckoutSheet.tsx)", 27, "[0m", 13, 10
    byte 27, "[38;2;158;166;184m  │ Read 214 lines", 27, "[0m", 13, 10, 13, 10
    byte 27, "[38;2;126;231;135m● ", 27, "[0m", 27, "[1mUpdate", 27, "[0m", 27, "[38;2;158;166;184m(src/checkout/CheckoutSheet.tsx)", 27, "[0m", 13, 10
    byte 27, "[48;2;36;58;46m  43 ", 27, "[38;2;126;231;135m+", 27, "[38;2;230;237;243m   {canPay && (                                                     ", 27, "[0m", 13, 10
    byte 27, "[48;2;36;58;46m  44 ", 27, "[38;2;126;231;135m+", 27, "[38;2;230;237;243m     <ApplePayButton onPay={confirm} />                             ", 27, "[0m", 13, 10
    byte 27, "[48;2;36;58;46m  45 ", 27, "[38;2;126;231;135m+", 27, "[38;2;230;237;243m   )}                                                               ", 27, "[0m", 13, 10
    byte 27, "[48;2;68;40;45m  46 ", 27, "[38;2;248;129;121m-", 27, "[38;2;230;237;243m   <CardForm onSubmit={pay} />                                      ", 27, "[0m", 13, 10
    byte 27, "[48;2;36;58;46m  46 ", 27, "[38;2;126;231;135m+", 27, "[38;2;230;237;243m   <CardForm onSubmit={confirm} />                                  ", 27, "[0m", 13, 10, 13, 10
    byte 27, "[38;2;126;231;135m● ", 27, "[0m", 27, "[1mBash", 27, "[0m", 27, "[38;2;158;166;184m(pnpm vitest run checkout)", 27, "[0m", 13, 10
    byte "  ", 27, "[38;2;126;231;135m✓ 12 passed", 27, "[38;2;158;166;184m (1.38s)", 27, "[0m", 13, 10, 13, 10
    byte 27, "[38;2;121;192;255m~/code/storefront ", 27, "[38;2;210;168;255mfeat/apple-pay ", 27, "[38;2;158;166;184m❯ ", 27, "[0m"
demo_p0_dark_end:

demo_p1_dark:
    byte 27, "]0;Vite - ~/code/storefront", 7
    byte 27, "[38;2;121;192;255m~/code/storefront ", 27, "[38;2;210;168;255mfeat/apple-pay ", 27, "[38;2;158;166;184m❯ ", 27, "[0mpnpm dev", 13, 10, 13, 10
    byte 27, "[38;2;126;231;135m  VITE v7.1.4", 27, "[38;2;158;166;184m  ready in 312 ms", 27, "[0m", 13, 10, 13, 10
    byte "  ", 27, "[38;2;126;231;135m→ ", 27, "[0mLocal:   ", 27, "[38;2;121;192;255mhttp://localhost:5173/", 27, "[0m", 13, 10
    byte "  ", 27, "[38;2;126;231;135m→ ", 27, "[0mNetwork: ", 27, "[38;2;121;192;255mhttp://10.0.1.24:5173/", 27, "[0m", 13, 10, 13, 10
    byte 27, "[38;2;158;166;184m10:38:52 [vite] hmr update CheckoutSheet.tsx", 27, "[0m", 13, 10
    byte 27, "[38;2;158;166;184m10:39:20 [vite] hmr update ApplePayButton.tsx", 27, "[0m", 13, 10
demo_p1_dark_end:

demo_p2_dark:
    byte 27, "]0;Deploy - ~/code/storefront", 7
    byte 27, "[38;2;121;192;255m~/code/storefront ", 27, "[38;2;210;168;255mfeat/apple-pay ", 27, "[38;2;158;166;184m❯ ", 27, "[0mvc deploy", 13, 10
    byte 27, "[38;2;158;166;184mVercel CLI 48.2.0", 27, "[0m", 13, 10
    byte "Preview: ", 27, "[38;2;121;192;255mstorefront-git-apple-pay.vercel.app", 27, "[0m", 13, 10, 13, 10
    byte 27, "[1mBuilding", 27, "[0m", 13, 10
    byte "  ", 27, "[38;2;126;231;135m✓ ", 27, "[0mInstalled dependencies ", 27, "[38;2;158;166;184m(4s)", 27, "[0m", 13, 10
    byte "  ", 27, "[38;2;126;231;135m✓ ", 27, "[0mCompiled 214 modules ", 27, "[38;2;158;166;184m(11s)", 27, "[0m", 13, 10
    byte "  ", 27, "[38;2;126;231;135m✓ ", 27, "[0mPreview ready ", 27, "[38;2;158;166;184m[24s]", 27, "[0m", 13, 10
demo_p2_dark_end:

// Light Rex theme panes (pastel full-width 74-col diffs + GitHub Light / Rex semantic ink!)
demo_p0_lite:
    byte 27, "]0;Claude Code - ~/code/storefront", 7
    byte 27, "[38;2;110;119;129m❯", 27, "[0m Add Apple Pay to the checkout sheet. Keep the card fallback", 13, 10
    byte "  and cover both with tests.", 13, 10, 13, 10
    byte 27, "[38;2;26;127;55m● ", 27, "[0m", 27, "[1mRead", 27, "[0m", 27, "[38;2;110;119;129m(src/checkout/CheckoutSheet.tsx)", 27, "[0m", 13, 10
    byte 27, "[38;2;110;119;129m  │ Read 214 lines", 27, "[0m", 13, 10, 13, 10
    byte 27, "[38;2;26;127;55m● ", 27, "[0m", 27, "[1mUpdate", 27, "[0m", 27, "[38;2;110;119;129m(src/checkout/CheckoutSheet.tsx)", 27, "[0m", 13, 10
    byte 27, "[48;2;230;244;234m  43 ", 27, "[38;2;26;127;55m+", 27, "[38;2;27;30;38m   {canPay && (                                                     ", 27, "[0m", 13, 10
    byte 27, "[48;2;230;244;234m  44 ", 27, "[38;2;26;127;55m+", 27, "[38;2;27;30;38m     <ApplePayButton onPay={confirm} />                             ", 27, "[0m", 13, 10
    byte 27, "[48;2;230;244;234m  45 ", 27, "[38;2;26;127;55m+", 27, "[38;2;27;30;38m   )}                                                               ", 27, "[0m", 13, 10
    byte 27, "[48;2;251;233;235m  46 ", 27, "[38;2;207;34;46m-", 27, "[38;2;27;30;38m   <CardForm onSubmit={pay} />                                      ", 27, "[0m", 13, 10
    byte 27, "[48;2;230;244;234m  46 ", 27, "[38;2;26;127;55m+", 27, "[38;2;27;30;38m   <CardForm onSubmit={confirm} />                                  ", 27, "[0m", 13, 10, 13, 10
    byte 27, "[38;2;26;127;55m● ", 27, "[0m", 27, "[1mBash", 27, "[0m", 27, "[38;2;110;119;129m(pnpm vitest run checkout)", 27, "[0m", 13, 10
    byte "  ", 27, "[38;2;26;127;55m✓ 12 passed", 27, "[38;2;110;119;129m (1.38s)", 27, "[0m", 13, 10, 13, 10
    byte 27, "[38;2;9;105;218m~/code/storefront ", 27, "[38;2;130;80;223mfeat/apple-pay ", 27, "[38;2;110;119;129m❯ ", 27, "[0m"
demo_p0_lite_end:

demo_p1_lite:
    byte 27, "]0;Vite - ~/code/storefront", 7
    byte 27, "[38;2;9;105;218m~/code/storefront ", 27, "[38;2;130;80;223mfeat/apple-pay ", 27, "[38;2;110;119;129m❯ ", 27, "[0mpnpm dev", 13, 10, 13, 10
    byte 27, "[38;2;26;127;55m  VITE v7.1.4", 27, "[38;2;110;119;129m  ready in 312 ms", 27, "[0m", 13, 10, 13, 10
    byte "  ", 27, "[38;2;26;127;55m→ ", 27, "[0mLocal:   ", 27, "[38;2;9;105;218mhttp://localhost:5173/", 27, "[0m", 13, 10
    byte "  ", 27, "[38;2;26;127;55m→ ", 27, "[0mNetwork: ", 27, "[38;2;9;105;218mhttp://10.0.1.24:5173/", 27, "[0m", 13, 10, 13, 10
    byte 27, "[38;2;110;119;129m10:38:52 [vite] hmr update CheckoutSheet.tsx", 27, "[0m", 13, 10
    byte 27, "[38;2;110;119;129m10:39:20 [vite] hmr update ApplePayButton.tsx", 27, "[0m", 13, 10
demo_p1_lite_end:

demo_p2_lite:
    byte 27, "]0;Deploy - ~/code/storefront", 7
    byte 27, "[38;2;9;105;218m~/code/storefront ", 27, "[38;2;130;80;223mfeat/apple-pay ", 27, "[38;2;110;119;129m❯ ", 27, "[0mvc deploy", 13, 10
    byte 27, "[38;2;110;119;129mVercel CLI 48.2.0", 27, "[0m", 13, 10
    byte "Preview: ", 27, "[38;2;9;105;218mstorefront-git-apple-pay.vercel.app", 27, "[0m", 13, 10, 13, 10
    byte 27, "[1mBuilding", 27, "[0m", 13, 10
    byte "  ", 27, "[38;2;26;127;55m✓ ", 27, "[0mInstalled dependencies ", 27, "[38;2;110;119;129m(4s)", 27, "[0m", 13, 10
    byte "  ", 27, "[38;2;26;127;55m✓ ", 27, "[0mCompiled 214 modules ", 27, "[38;2;110;119;129m(11s)", 27, "[0m", 13, 10
    byte "  ", 27, "[38;2;26;127;55m✓ ", 27, "[0mPreview ready ", 27, "[38;2;110;119;129m[24s]", 27, "[0m", 13, 10
demo_p2_lite_end:

align 0x1000
text_end:

region bss, address=text_end
surf:          reserve abi.Surface, align=16
fatlas:        reserve abi.FontAtlas, align=16
ttf_mono_obj:  reserve sttf.TtfFont, align=16
ttf_ui_obj:    reserve sttf.TtfFont, align=16
lstate:        reserve lay.LayoutState, align=16
sstate:        reserve settings.SettingsState, align=16
scr0:          reserve scr.Screen, align=16
scr1:          reserve scr.Screen, align=16
scr2:          reserve scr.Screen, align=16
vt0:           reserve vt.VtParser, align=16
vt1:           reserve vt.VtParser, align=16
vt2:           reserve vt.VtParser, align=16
mono_file_buf: reserve u8[524288], align=16
ui_file_buf:   reserve u8[1048576], align=16
bss_end:       reserve u8[0], align=16
end
