// src/app.asm — Layer 4: Rotom Terminal Emulator Event Loop, Multiplexer & Lifecycle (Dual-Arch Portable)
// Dependencies: abi, linux, keys, layout, pty, screen, vt, display, paint, sysfont
// Targets: aapcs64 (AArch64 Linux) & sysv_x64 (x86-64 Linux).
// Zero globals: AppState is allocated via sys_mmap_anon on entry and munmap'd on exit.
// All 19 routines have machine-checkable portable contracts.

if_arch x86
    bits 64
end

import "abi.asm" as abi
import "linux.asm" as linux
import "keys.asm" as keys
import "layout.asm" as lay
import "pty.asm" as pty
import "screen.asm" as scr
import "vt.asm" as vt
import "display.asm" as disp
import "paint.asm" as paint
import "profiles.asm" as prof
import "settings.asm" as settings
import "themes.asm" as themes
import "sysfont.asm" as sysfont

// ============================================================================
// Constants & Structs
// ============================================================================

APP_READ_BUF_CAP  = 16384
APP_PTY_BUDGET    = 131072
APP_BLINK_MS      = 550
APP_RESIZE_STEP   = 50
APP_ALPHA_STEP    = 16
APP_SCROLL_LINES  = 3
APP_POLL_CAP      = abi.MAX_PANES + 3
APP_CWD_CAP       = 512

struct AppConfig
    backend_mode: u32               // +0   DISP_AUTO / DISP_WAYLAND / DISP_X11
    width:        u32               // +4   default DEFAULT_WIN_W
    height:       u32               // +8   default DEFAULT_WIN_H
    bg_alpha:     u32               // +12  default DEFAULT_BG_ALPHA
    scale:        u32               // +16  default 1, valid 1..2
    test_card:    u32               // +20  1 for --test-card, else 0
    opt_cmd:      u64               // +24  NUL-terminated command string from -e <cmd>, or 0
    ui_style:     u32               // +32  STYLE_TAHOE / STYLE_CLASSIC / STYLE_MINIMAL
    _pad:         u32               // +36
    opt_font:     u64               // +40  NUL-terminated font path or "builtin" from --font, or 0
end
assert AppConfig.SIZE == 48
assert AppConfig.backend_mode == 0
assert AppConfig.width == 4
assert AppConfig.height == 8
assert AppConfig.bg_alpha == 12
assert AppConfig.scale == 16
assert AppConfig.test_card == 20
assert AppConfig.opt_cmd == 24
assert AppConfig.ui_style == 32
assert AppConfig.opt_font == 40

struct PaneSlot
    used:         u32               // +0
    last_cur_row: u32               // +4
    pty:          pty.Pty           // +8
    scr:          scr.Screen
    vt:           vt.VtParser
end
assert PaneSlot.used == 0
assert PaneSlot.pty == 8
assert PaneSlot.SIZE == 8 + pty.Pty.SIZE + scr.Screen.SIZE + vt.VtParser.SIZE

struct AppState
    disp:          disp.Display
    layout:        lay.LayoutState
    surf:          abi.Surface
    surf_cap:      u64
    envp:          u64
    opt_cmd:       u64
    bg_alpha:      u32
    scale:         u32
    focused:       u32
    blink_on:      u32
    test_card:     u32
    need_paint:    u32
    full_repaint:  u32
    running:       u32
    sigfd:         i32
    timerfd:       i32
    rep_active:    u32
    rep_key:       u32
    rep_mods:      u32
    rep_sym:       u32
    rep_rate:      u32
    rep_delay_ms:  u32
    rr_cursor:           u32
    win_state:           u32
    hover_chrome:        u32
    last_cursor:         u32
    ui_style:            u32
    has_blur:            u32
    ui_flags:            u32
    hover_pane_id:       i32
    hover_pane_act:      u32
    settings:            settings.SettingsState
    last_blink_ms:       u64
    last_title_click_ms: u64
    profiles:            prof.ProfileStore
    prefs:               abi.RotomPrefs
    fonts:               abi.FontCatalog
    read_buf:            u8[APP_READ_BUF_CAP]
    font_atlas:          abi.FontAtlas
    panes:               PaneSlot[abi.MAX_PANES]
end

// ============================================================================
// Machine-Checkable Contracts (19 routines, Dual-Arch Portable)
// ============================================================================

contract _app_pane_slot
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.t0, abi.t1, flags
    stack_max 0
    stack_net 0
end

contract _app_content_rect
    inputs    abi.arg0, abi.arg1
    outputs   none
    clobbers  abi.ret0, abi.arg0, abi.arg1, abi.arg2, abi.t0, abi.t1, flags
    stack_max 64
    stack_net 0
end

contract app_pane_dims
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0, abi.ret1
    clobbers  abi.arg3, abi.arg4, abi.t0, abi.t1, flags
    stack_max 0
    stack_net 0
end

contract _app_ensure_surface
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 96
    stack_net 0
end

contract _app_sync_window_title
    inputs    abi.arg0
    outputs   none
    clobbers  abi.ret0, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 1536
    stack_net 0
end

contract app_sync_active_tab_sizes
    inputs    abi.arg0
    outputs   none
    clobbers  abi.ret0, abi.ret1, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 1408
    stack_net 0
end

contract app_spawn_pane
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 2560
    stack_net 0
end

contract app_close_pane
    inputs    abi.arg0, abi.arg1
    outputs   none
    clobbers  abi.ret0, abi.ret1, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 1792
    stack_net 0
end

contract app_close_tab
    inputs    abi.arg0, abi.arg1
    outputs   none
    clobbers  abi.ret0, abi.ret1, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 2048
    stack_net 0
end

contract _app_active_pane_cwd
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 256
    stack_net 0
end

contract _app_set_repeat_timer
    inputs    abi.arg0, abi.arg1
    outputs   none
    clobbers  abi.ret0, abi.ret1, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 128
    stack_net 0
end

contract _app_stop_repeat
    inputs    abi.arg0
    outputs   none
    clobbers  abi.ret0, abi.ret1, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 128
    stack_net 0
end

contract _app_send_key_to_active_pane
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3
    outputs   none
    clobbers  abi.ret0, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 256
    stack_net 0
end

contract _app_handle_action
    inputs    abi.arg0, abi.arg1
    outputs   none
    clobbers  abi.ret0, abi.ret1, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 3328
    stack_net 0
end

contract _app_handle_event
    inputs    abi.arg0, abi.arg1
    outputs   none
    clobbers  abi.ret0, abi.ret1, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 3520
    stack_net 0
end

contract _app_drain_pane
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 1792
    stack_net 0
end

contract _app_reap_children
    inputs    abi.arg0
    outputs   none
    clobbers  abi.ret0, abi.ret1, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 2048
    stack_net 0
end

contract _app_paint_and_present
    inputs    abi.arg0
    outputs   none
    clobbers  abi.ret0, abi.ret1, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 12288
    stack_net 0
end

contract app_run
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.ret1, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 20480
    stack_net 0
end

// ============================================================================
// Implementation
// ============================================================================

region text, align=16

// _app_pane_slot(arg0=AppState*, arg1=pane_id_i32) -> ret0=PaneSlot* (or 0)
_app_pane_slot:
    do
        let st @ abi.arg0, pid @ abi.arg1
        let res @ abi.ret0, t0 @ abi.t0, t1 @ abi.t1
        if pid:32 >=u abi.MAX_PANES then
            res = 0
            ret
        end
        t0:32 = pid:32
        movi @t1, PaneSlot.SIZE
        t0 *= t1
        movi @t1, AppState.panes
        t1 += st
        t1 += t0
        t0:32 = mem32[t1 + PaneSlot.used]
        if t0:32 == 0 then
            res = 0
            ret
        end
        res = t1
        ret
    end

// _app_content_rect(arg0=AppState*, arg1=abi.Rect* out)
_app_content_rect:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1
        let res @ abi.ret0, t0 @ abi.t0, t1 @ abi.t1
        let st @ abi.s0, out @ abi.s1

        frame save abi.lr, abi.s0, abi.s1, align 16
            st = a0
            out = a1
            movi @a0, AppState.layout
            a0 += st
            invoke lay.layout_header_h
            t0 = 0
            mem32[out + abi.Rect.x] = t0
            mem32[out + abi.Rect.y] = res
            movi @t1, AppState.surf
            t1 += st
            t0:32 = mem32[t1 + abi.Surface.width]
            mem32[out + abi.Rect.w] = t0
            t0:32 = mem32[t1 + abi.Surface.height]
            t0:32 -= res:32
            if t0:32 <s 0 then
                t0 = 0
            end
            mem32[out + abi.Rect.h] = t0
        end
        ret
    end

// app_pane_dims(arg0=abi.Rect*, arg1=scale_u32) -> ret0=cols, ret1=rows
app_pane_dims:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1
        let num @ abi.ret0, rem @ abi.ret1
        let denom @ abi.arg3, cols_saved @ abi.arg4
        let sc @ abi.t0, rect @ abi.t1

        rect = a0
        sc:32 = a1:32
        if sc:32 <u 1 then
            sc = 1
        end
        if sc:32 >u 2 then
            sc = 2
        end

        // cols = clamp((rect.w - 2*PANE_PAD_X) / (CELL_W * scale), 1, MAX_COLS)
        num:32 = mem32[rect + abi.Rect.w]
        num:32 -= abi.PANE_PAD_X * 2
        if num:32 <=s 0 then
            num = 1
        else
            denom = abi.CELL_W
            denom:32 *= sc:32
            if_arch x86
                xor edx, edx
                div @denom:32
            elseif_arch aarch64
                udiv @num:32, @num:32, @denom:32
            end
            if num:32 <u 1 then
                num = 1
            end
        end
        if num:32 >u abi.MAX_COLS then
            num = abi.MAX_COLS
        end
        cols_saved:32 = num:32

        // rows = clamp((rect.h - 2*PANE_PAD_Y) / (CELL_H * scale), 1, MAX_ROWS)
        num:32 = mem32[rect + abi.Rect.h]
        num:32 -= abi.PANE_PAD_Y * 2
        if num:32 <=s 0 then
            num = 1
        else
            denom = abi.CELL_H
            denom:32 *= sc:32
            if_arch x86
                xor edx, edx
                div @denom:32
            elseif_arch aarch64
                udiv @num:32, @num:32, @denom:32
            end
            if num:32 <u 1 then
                num = 1
            end
        end
        if num:32 >u abi.MAX_ROWS then
            num = abi.MAX_ROWS
        end

        rem:32 = num:32
        num:32 = cols_saved:32
        ret
    end

// _app_ensure_surface(arg0=AppState*, arg1=width_u32, arg2=height_u32) -> ret0=0 or -errno
_app_ensure_surface:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2
        let res @ abi.ret0, t0 @ abi.t0, t1 @ abi.t1
        let st @ abi.s0, w @ abi.s1, h @ abi.s2, needed @ abi.s3

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, align 16
            st = a0
            w:32 = a1:32
            h:32 = a2:32

            // Clamp dimensions to [1, 16384]
            if w:32 <u 1 then
                w = 1
            end
            t0 = 16384
            if w:32 >u t0:32 then
                w = 16384
            end
            if h:32 <u 1 then
                h = 1
            end
            if h:32 >u t0:32 then
                h = 16384
            end

            // needed = width * height * 4
            needed = w
            needed *= h
            needed <<= 2

            movi @t0, AppState.surf
            t0 += st
            t1 = mem64[t0 + abi.Surface.pixels]
            if t1 ~= 0 then
                a0 = mem64[t0 + (AppState.surf_cap - AppState.surf)]
                if needed <=u a0 then
                    goto .set_dims
                end
                // Munmap old surface
                a0 = t1
                a1 = mem64[t0 + (AppState.surf_cap - AppState.surf)]
                invoke linux.sys_munmap
                movi @t0, AppState.surf
                t0 += st
                t1 = 0
                mem64[t0 + abi.Surface.pixels] = t1
                mem64[t0 + (AppState.surf_cap - AppState.surf)] = t1
            end

            a0 = needed
            invoke linux.sys_mmap_anon
            if res <s 0 then
                goto .done
            end
            movi @t0, AppState.surf
            t0 += st
            mem64[t0 + abi.Surface.pixels] = res
            mem64[t0 + (AppState.surf_cap - AppState.surf)] = needed

        .set_dims:
            movi @t0, AppState.surf
            t0 += st
            mem32[t0 + abi.Surface.width] = w
            mem32[t0 + abi.Surface.height] = h
            t1:32 = w:32
            t1:32 <<= 2
            mem32[t0 + abi.Surface.stride_bytes] = t1
            t1 = 0
            mem32[t0 + abi.Surface.reserved] = t1
            res = 0
        .done:
        end
        ret
    end

// _app_sync_window_title(arg0=AppState*)
// Formats the active tab's smart multi-pane title and syncs it to the OS window title!
_app_sync_window_title:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
        let res @ abi.ret0, t0 @ abi.t0, t1 @ abi.t1
        let st @ abi.s0, tab_i @ abi.s1, pcnt @ abi.s2, act_pid @ abi.s3, act_ptr @ abi.s4, idx @ abi.s5

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, locals(ids: u32[abi.MAX_LEAVES_TAB], ptrs: u64[abi.MAX_LEAVES_TAB], shorts: u8[abi.MAX_LEAVES_TAB * 32], out_buf: u8[64]), align 16
            st = a0
            movi @a0, AppState.layout
            a0 += st
            tab_i:32 = mem32[a0 + lay.LayoutState.active_tab]
            a1:32 = tab_i:32
            addr_stack @a2, frame.ids
            a3:32 = abi.MAX_LEAVES_TAB
            invoke lay.layout_tab_leaf_panes
            pcnt:32 = res:32
            if pcnt:32 == 0 then
                goto .set_os
            end

            movi @a0, AppState.layout
            a0 += st
            invoke lay.layout_active_pane
            act_pid:32 = res:32

            addr_stack @act_ptr, frame.shorts
            idx:32 = 0
            while idx:32 <u pcnt:32 do
                addr_stack @a0, frame.ids
                a1:32 = mem32[a0 + idx * 4]
                a0 = st
                invoke _app_pane_slot       // res = PaneSlot*
                t0 = idx
                t0 <<= 5
                addr_stack @a2, frame.shorts
                a2 += t0                    // dst = &shorts[idx]
                addr_stack @a3, frame.ptrs
                mem64[a3 + idx * 8] = a2
                addr_stack @t1, frame.ids
                t1:32 = mem32[t1 + idx * 4]
                if t1:32 == act_pid:32 then
                    act_ptr = a2
                end
                if res ~= 0 then
                    movi @t0, PaneSlot.scr
                    t0 += res
                    a1:32 = mem32[t0 + scr.Screen.title_len]
                    a0 = t0
                    a0 += scr.Screen.title
                else
                    a0 = 0
                    a1:32 = 0
                end
                a3:32 = 32
                invoke lay.layout_short_title
                idx:32 += 1
            end

            movi @t0, AppState.ui_flags
            a0:32 = mem32[st + t0]
            a0:32 &= abi.UI_TAB_TITLE_MASK
            a0:32 >>= abi.UI_TAB_TITLE_SHIFT
            a1 = act_ptr
            addr_stack @a2, frame.ptrs
            a3:32 = pcnt:32
            addr_stack @a4, frame.out_buf
            a5:32 = 64
            invoke lay.layout_format_tab_title
            a3:32 = res:32

            movi @a0, AppState.layout
            a0 += st
            a1:32 = tab_i:32
            addr_stack @a2, frame.out_buf
            invoke lay.layout_set_tab_title

        .set_os:
            movi @a0, AppState.layout
            a0 += st
            a1:32 = tab_i:32
            invoke lay.layout_tab_title
            if res ~= 0 then
                a1 = res
                a0 = st
                invoke disp.disp_set_title
            end
        end
        ret
    end

// app_sync_active_tab_sizes(arg0=AppState*)
app_sync_active_tab_sizes:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let res @ abi.ret0, res1 @ abi.ret1, t0 @ abi.t0, t1 @ abi.t1
        let st @ abi.s0, count @ abi.s1, idx @ abi.s2, dims @ abi.s3, pane @ abi.s4

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, locals(crect: abi.Rect, placements: abi.PanePlacement[abi.MAX_LEAVES_TAB]), align 16
            st = a0
            addr_stack @a1, frame.crect
            invoke _app_content_rect

            movi @a0, AppState.layout
            a0 += st
            addr_stack @a1, frame.crect
            addr_stack @a2, frame.placements
            a3 = abi.MAX_LEAVES_TAB
            invoke lay.layout_compute_panes
            count:32 = res:32
            idx = 0

            while idx:32 <u count:32 do
                t0 = idx
                t1 = abi.PanePlacement.SIZE
                t0 *= t1
                addr_stack @dims, frame.placements
                dims += t0

                a0 = st
                a1:32 = mem32[dims + abi.PanePlacement.pane_id]
                invoke _app_pane_slot
                if res ~= 0 then
                    pane = res
                    a0 = dims
                    a0 += abi.PanePlacement.rect
                    movi @t0, AppState.scale
                    a1:32 = mem32[st + t0]
                    invoke app_pane_dims        // res=cols, res1=rows
                    dims:32 = res:32
                    t0:32 = res1:32
                    t0 <<= 32
                    dims |= t0                  // low32=cols, high32=rows

                    movi @a0, PaneSlot.scr
                    a0 += pane
                    a1:32 = dims:32
                    a2 = dims
                    a2 >>= 32
                    invoke scr.screen_resize

                    a0 = pane
                    a0 += PaneSlot.pty
                    a1:32 = dims:32
                    a2 = dims
                    a2 >>= 32
                    invoke pty.pty_resize
                end
                idx:32 += 1
            end
        end
        ret
    end

// app_spawn_pane(arg0=AppState*, arg1=cols_u32, arg2=rows_u32, arg3=opt_cwd_cstr, arg4=opt_cmd_cstr) -> ret0=pane_id (or -1)
app_spawn_pane:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
        let res @ abi.ret0, t0 @ abi.t0, t1 @ abi.t1
        let st @ abi.s0, cols @ abi.s1, rows @ abi.s2, pid @ abi.s3, pane @ abi.s4

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, locals(cwd_ptr: u64, cmd_ptr: u64), align 16
            st = a0
            cols:32 = a1:32
            rows:32 = a2:32
            mem64[stack + frame.cwd_ptr] = a3
            mem64[stack + frame.cmd_ptr] = a4

            // Find free PaneSlot
            pid = 0
        .scan:
            if pid:32 >=u abi.MAX_PANES then
                goto .fail
            end
            t0 = pid
            movi @t1, PaneSlot.SIZE
            t0 *= t1
            movi @pane, AppState.panes
            pane += st
            pane += t0
            t0:32 = mem32[pane + PaneSlot.used]
            if t0:32 == 0 then
                goto .found
            end
            pid:32 += 1
            goto .scan

        .found:
            // Init Screen
            movi @a0, PaneSlot.scr
            a0 += pane
            a1:32 = cols:32
            a2:32 = rows:32
            invoke scr.screen_init
            if res <s 0 then
                goto .fail
            end

            // Init VtParser
            movi @a0, PaneSlot.vt
            a0 += pane
            invoke vt.vt_init

            // Spawn PTY
            a0 = pane
            a0 += PaneSlot.pty
            a1:32 = cols:32
            a2:32 = rows:32
            movi @t0, AppState.envp
            a3 = mem64[st + t0]
            a4 = mem64[stack + frame.cwd_ptr]
            a5 = mem64[stack + frame.cmd_ptr]
            invoke pty.pty_spawn
            if res <s 0 then
                goto .rollback
            end

            t0 = 1
            mem32[pane + PaneSlot.used] = t0
            res:32 = pid:32
            goto .done

        .rollback:
            movi @a0, PaneSlot.scr
            a0 += pane
            invoke scr.screen_destroy
        .fail:
            res = -1
        .done:
        end
        ret
    end

// app_close_pane(arg0=AppState*, arg1=pane_id_i32)
app_close_pane:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1
        let res @ abi.ret0, t0 @ abi.t0, t1 @ abi.t1
        let st @ abi.s0, pid @ abi.s1, pane @ abi.s2

        frame save abi.lr, abi.s0, abi.s1, abi.s2, align 16
            st = a0
            pid:32 = a1:32

            invoke _app_pane_slot
            if res ~= 0 then
                pane = res
                a0 = pane
                a0 += PaneSlot.pty
                invoke pty.pty_close
                movi @a0, PaneSlot.scr
                a0 += pane
                invoke scr.screen_destroy
                t0 = 0
                mem32[pane + PaneSlot.used] = t0
            end

            movi @a0, AppState.layout
            a0 += st
            a1:32 = pid:32
            invoke lay.layout_close_pane
            if res:32 <s 0 then
                movi @t0, AppState.layout + lay.LayoutState.tab_count
                t1:32 = mem32[st + t0]
                if t1:32 == 0 then
                    movi @t0, AppState.running
                    t1 = 0
                    mem32[st + t0] = t1
                end
            elseif res:32 == 0 then
                movi @t0, AppState.running
                t1 = 0
                mem32[st + t0] = t1
            else
                a0 = st
                invoke app_sync_active_tab_sizes
                a0 = st
                invoke _app_sync_window_title
                movi @t0, AppState.surf
                t0 += st
                t1 = 1
                mem32[t0 + (AppState.full_repaint - AppState.surf)] = t1
                mem32[t0 + (AppState.need_paint - AppState.surf)] = t1
            end
        end
        ret
    end

// app_close_tab(arg0=AppState*, arg1=tab_idx_u32)
app_close_tab:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4
        let t0 @ abi.t0, t1 @ abi.t1
        let st @ abi.s0, count @ abi.s1, idx @ abi.s2

        frame save abi.lr, abi.s0, abi.s1, abi.s2, locals(pane_ids: i32[abi.MAX_LEAVES_TAB]), align 16
            st = a0
            movi @t0, AppState.layout + lay.LayoutState.tab_count
            t1:32 = mem32[st + t0]
            if a1:32 >=u t1:32 then
                goto .done
            end

            // Collect all leaf pane_ids in tabs[tab_idx]
            a2:32 = a1:32
            movi @t0, lay.TabState.SIZE
            a2 *= t0
            movi @t0, AppState.layout + lay.LayoutState.tabs
            a2 += st
            a2 += t0                    // a2 = &tabs[tab_idx]
            a2 += lay.TabState.nodes    // a2 = &tabs[tab_idx].nodes[0]

            addr_stack @a4, frame.pane_ids
            count = 0
            a3 = 0                      // node idx
            while a3:32 <u abi.MAX_NODES_PER_TAB do
                t0 = a3
                t0 <<= 4
                t0 += a2
                t1:32 = mem8[t0 + lay.SplitNode.used]
                if t1:32 == lay.NODE_LEAF then
                    if count:32 >=u abi.MAX_LEAVES_TAB then
                        goto .close_lp_init
                    end
                    t1:32 = mem32[t0 + lay.SplitNode.pane_id]
                    mem32[a4 + count * 4] = t1
                    count:32 += 1
                end
                a3:32 += 1
            end

        .close_lp_init:
            idx = 0
            while idx:32 <u count:32 do
                a0 = st
                addr_stack @t0, frame.pane_ids
                a1:32 = mem32[t0 + idx * 4]
                invoke app_close_pane
                idx:32 += 1
            end
        .done:
        end
        ret
    end

// _app_active_pane_cwd(arg0=AppState*, arg1=out_buf, arg2=cap) -> ret0=out_buf if ok else 0
_app_active_pane_cwd:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2
        let res @ abi.ret0
        let st @ abi.s0, out_buf @ abi.s1, cap @ abi.s2

        frame save abi.lr, abi.s0, abi.s1, abi.s2, align 16
            st = a0
            out_buf = a1
            cap = a2

            movi @a0, AppState.layout
            a0 += st
            invoke lay.layout_active_pane
            if res:32 <s 0 then
                res = 0
                goto .done
            end

            a1:32 = res:32
            a0 = st
            invoke _app_pane_slot
            if res == 0 then
                goto .done
            end

            a0 := res
            a0 += PaneSlot.pty
            a1 = out_buf
            a2 = cap
            invoke pty.pty_get_cwd
            if res <=s 0 then
                res = 0
            else
                res = out_buf
            end
        .done:
        end
        ret
    end

// _app_set_repeat_timer(arg0=AppState*, arg1=arm_u32)
_app_set_repeat_timer:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let num @ abi.ret0, rem @ abi.ret1, t0 @ abi.t0, t1 @ abi.t1
        let st @ abi.s0

        frame save abi.lr, abi.s0, locals(its: abi.Itimerspec), align 16
            st = a0
            movi @t0, AppState.surf
            t0 += st
            t1:32 = mem32[t0 + (AppState.timerfd - AppState.surf)]
            if t1:32 <s 0 then
                goto .done
            end

            // Zero Itimerspec
            t1 = 0
            mem64[stack + frame.its + abi.Itimerspec.int_sec] = t1
            mem64[stack + frame.its + abi.Itimerspec.int_nsec] = t1
            mem64[stack + frame.its + abi.Itimerspec.val_sec] = t1
            mem64[stack + frame.its + abi.Itimerspec.val_nsec] = t1

            if a1:32 ~= 0 then
                a3:32 = mem32[t0 + (AppState.rep_rate - AppState.surf)]
                if a3:32 ~= 0 then
                    // Initial delay: rep_delay_ms (default 400 if 0)
                    num:32 = mem32[t0 + (AppState.rep_delay_ms - AppState.surf)]
                    if num:32 == 0 then
                        num = 400
                    end
                    t1 = 1000
                    if_arch x86
                        xor edx, edx
                        div @t1:32
                    elseif_arch aarch64
                        udiv @a2:32, @num:32, @t1:32
                        msub @rem:32, @a2:32, @t1:32, @num:32
                        mov @num:32, @a2:32
                    end
                    mem64[stack + frame.its + abi.Itimerspec.val_sec] = num
                    movi @t1, 1000000
                    rem *= t1
                    mem64[stack + frame.its + abi.Itimerspec.val_nsec] = rem

                    // Repeat interval: 1_000_000_000 / rep_rate ns
                    movi @num, 1000000000
                    if_arch x86
                        xor edx, edx
                        div @a3:32
                    elseif_arch aarch64
                        udiv @num:32, @num:32, @a3:32
                    end
                    movi @t1, 1000000000
                    if_arch x86
                        xor edx, edx
                        div @t1:32
                    elseif_arch aarch64
                        udiv @a2:32, @num:32, @t1:32
                        msub @rem:32, @a2:32, @t1:32, @num:32
                        mov @num:32, @a2:32
                    end
                    mem64[stack + frame.its + abi.Itimerspec.int_sec] = num
                    mem64[stack + frame.its + abi.Itimerspec.int_nsec] = rem
                end
            end

            movi @t0, AppState.timerfd
            a0:32 = mem32[st + t0]
            a1 = 0
            addr_stack @a2, frame.its
            a3 = 0
            invoke linux.sys_timerfd_settime
        .done:
        end
        ret
    end

// _app_stop_repeat(arg0=AppState*)
_app_stop_repeat:
    do
        let st @ abi.arg0, a1 @ abi.arg1
        let t0 @ abi.t0, t1 @ abi.t1

        movi @t0, AppState.rep_active
        t1:32 = mem32[st + t0]
        if t1:32 == 0 then
            ret
        end
        t1 = 0
        mem32[st + t0] = t1
        a1 = 0
        tail_invoke _app_set_repeat_timer
    end

// _app_send_key_to_active_pane(arg0=AppState*, arg1=evdev_u32, arg2=mods_u32, arg3=xkb_sym_u32)
_app_send_key_to_active_pane:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4
        let res @ abi.ret0, t0 @ abi.t0, t1 @ abi.t1
        let st @ abi.s0, evdev @ abi.s1, mods @ abi.s2, pane @ abi.s3, xkb_sym @ abi.s4

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, locals(key_buf: u8[32]), align 16
            st = a0
            evdev:32 = a1:32
            mods:32 = a2:32
            xkb_sym:32 = a3:32

            movi @t0, AppState.test_card
            t1:32 = mem32[st + t0]
            if t1:32 ~= 0 then
                goto .done
            end

            movi @a0, AppState.layout
            a0 += st
            invoke lay.layout_active_pane
            if res:32 <s 0 then
                goto .done
            end

            a1:32 = res:32
            a0 = st
            invoke _app_pane_slot
            if res == 0 then
                goto .done
            end
            pane = res

            // Check DECCKM (application cursor keys)
            movi @t0, PaneSlot.scr + scr.Screen.modes
            t1:32 = mem32[pane + t0]
            t1:32 &= scr.SCREEN_MODE_DECCKM
            a2 = 0
            if t1:32 ~= 0 then
                a2 = 1
            end

            a0:32 = evdev:32
            a1:32 = mods:32
            addr_stack @a3, frame.key_buf
            a4:32 = xkb_sym:32
            invoke keys.keys_encode_xkb
            if res:32 == 0 then
                goto .done
            end
            evdev:32 = res:32           // byte_count

            // Snap scrollback to live bottom on keystroke
            movi @t0, PaneSlot.scr
            t0 += pane
            t1:32 = mem32[t0 + scr.Screen.scroll_offset]
            if t1:32 ~= 0 then
                t1 = 0
                mem32[t0 + scr.Screen.scroll_offset] = t1
                t1 = 1
                mem32[t0 + scr.Screen.full_dirty] = t1
            end

            a0 = pane
            a0 += PaneSlot.pty
            addr_stack @a1, frame.key_buf
            a2:32 = evdev:32
            invoke pty.pty_queue_write

            // Keep cursor solid while typing
            movi @t0, AppState.blink_on
            t1 = 1
            mem32[st + t0] = t1
            invoke linux.now_mono_ms
            movi @t0, AppState.surf
            t0 += st
            mem64[t0 + (AppState.last_blink_ms - AppState.surf)] = res
            t1 = 1
            mem32[t0 + (AppState.need_paint - AppState.surf)] = t1
        .done:
        end
        ret
    end

// _app_handle_action(arg0=AppState*, arg1=action_u32)
_app_handle_action:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4
        let res @ abi.ret0, res1 @ abi.ret1, t0 @ abi.t0, t1 @ abi.t1
        let st @ abi.s0, act @ abi.s1, tmp_s @ abi.s2

        frame save abi.lr, abi.s0, abi.s1, abi.s2, locals(crect: abi.Rect, cwd_buf: u8[APP_CWD_CAP]), align 16
            st = a0
            act:32 = a1:32

            // Alpha & scale shortcuts work even in test_card mode
            if act:32 == abi.ACT_ALPHA_INC then
                goto .act_alpha_inc
            end
            if act:32 == abi.ACT_ALPHA_DEC then
                goto .act_alpha_dec
            end
            if act:32 == abi.ACT_SCALE_INC then
                goto .act_scale_inc
            end
            if act:32 == abi.ACT_SCALE_DEC then
                goto .act_scale_dec
            end
            if act:32 == abi.ACT_SCALE_RESET then
                goto .act_scale_reset
            end
            if act:32 == abi.ACT_STYLE_CYCLE then
                goto .act_style_cycle
            end
            if act:32 == abi.ACT_SETTINGS_TOGGLE then
                goto .act_settings_toggle
            end

            // Other shortcuts only apply in normal terminal mode
            movi @t0, AppState.test_card
            t1:32 = mem32[st + t0]
            if t1:32 ~= 0 then
                goto .done
            end

            if act:32 == abi.ACT_TAB_NEW then
                goto .act_tab_new
            end
            if act:32 == abi.ACT_PANE_CLOSE then
                goto .act_pane_close
            end
            if act:32 == abi.ACT_SPLIT_RIGHT then
                goto .act_split_right
            end
            if act:32 == abi.ACT_SPLIT_DOWN then
                goto .act_split_down
            end
            if act:32 == abi.ACT_FOCUS_LEFT then
                goto .act_focus_left
            end
            if act:32 == abi.ACT_FOCUS_RIGHT then
                goto .act_focus_right
            end
            if act:32 == abi.ACT_FOCUS_UP then
                goto .act_focus_up
            end
            if act:32 == abi.ACT_FOCUS_DOWN then
                goto .act_focus_down
            end
            if act:32 == abi.ACT_RESIZE_LEFT then
                goto .act_resize_left
            end
            if act:32 == abi.ACT_RESIZE_RIGHT then
                goto .act_resize_right
            end
            if act:32 == abi.ACT_RESIZE_UP then
                goto .act_resize_up
            end
            if act:32 == abi.ACT_RESIZE_DOWN then
                goto .act_resize_down
            end
            if act:32 == abi.ACT_PANE_ZOOM then
                goto .act_pane_zoom
            end
            if act:32 == abi.ACT_TAB_NEXT then
                goto .act_tab_next
            end
            if act:32 == abi.ACT_TAB_PREV then
                goto .act_tab_prev
            end
            if act:32 == abi.ACT_SCROLL_UP then
                goto .act_scroll_up
            end
            if act:32 == abi.ACT_SCROLL_DOWN then
                goto .act_scroll_down
            end

            // ACT_TAB_SELECT_BASE .. +8
            t0:32 = act:32
            t0:32 -= abi.ACT_TAB_SELECT_BASE
            if t0:32 <u 9 then
                goto .act_tab_select
            end
            goto .done

        .act_tab_new:
            a0 = st
            addr_stack @a1, frame.cwd_buf
            a2 = APP_CWD_CAP
            invoke _app_active_pane_cwd
            tmp_s = res                 // cwd_ptr or 0

            a0 = st
            addr_stack @a1, frame.crect
            invoke _app_content_rect
            addr_stack @a0, frame.crect
            movi @t0, AppState.scale
            a1:32 = mem32[st + t0]
            invoke app_pane_dims        // res=cols, res1=rows

            a2:32 = res1:32
            a1:32 = res:32
            a0 = st
            a3 = tmp_s
            a4 = 0                      // interactive shell
            invoke app_spawn_pane
            if res:32 <s 0 then
                goto .done
            end
            tmp_s:32 = res:32           // new pane_id

            movi @a0, AppState.layout
            a0 += st
            a1:32 = tmp_s:32
            invoke lay.layout_add_tab
            if res:32 >=s 0 then
                goto .sync_and_repaint
            end

            // Tabs full -> roll back spawned pane
            a0 = st
            a1:32 = tmp_s:32
            invoke _app_pane_slot
            if res == 0 then
                goto .done
            end
            tmp_s = res
            a0 = tmp_s
            a0 += PaneSlot.pty
            invoke pty.pty_close
            movi @a0, PaneSlot.scr
            a0 += tmp_s
            invoke scr.screen_destroy
            t0 = 0
            mem32[tmp_s + PaneSlot.used] = t0
            goto .done

        .act_pane_close:
            movi @a0, AppState.layout
            a0 += st
            invoke lay.layout_active_pane
            if res:32 <s 0 then
                goto .done
            end
            a1:32 = res:32
            a0 = st
            invoke app_close_pane
            goto .done

        .act_split_right:
            act = abi.SPLIT_LEFT_RIGHT
            goto .do_split
        .act_split_down:
            act = abi.SPLIT_TOP_BOTTOM
        .do_split:
            a0 = st
            addr_stack @a1, frame.cwd_buf
            a2 = APP_CWD_CAP
            invoke _app_active_pane_cwd
            a3 = res

            a0 = st
            a1 = 80
            a2 = 24
            a4 = 0
            invoke app_spawn_pane
            if res:32 <s 0 then
                goto .done
            end
            tmp_s:32 = res:32           // new pane_id

            movi @a0, AppState.layout
            a0 += st
            a1:32 = act:32
            a2:32 = tmp_s:32
            invoke lay.layout_split_active
            if res:32 >=s 0 then
                goto .sync_and_repaint
            end

            // Split failed -> roll back spawned pane
            a0 = st
            a1:32 = tmp_s:32
            invoke _app_pane_slot
            if res == 0 then
                goto .done
            end
            tmp_s = res
            a0 = tmp_s
            a0 += PaneSlot.pty
            invoke pty.pty_close
            movi @a0, PaneSlot.scr
            a0 += tmp_s
            invoke scr.screen_destroy
            t0 = 0
            mem32[tmp_s + PaneSlot.used] = t0
            goto .done

        .act_focus_left:
            act = abi.DIR_LEFT
            goto .do_focus
        .act_focus_right:
            act = abi.DIR_RIGHT
            goto .do_focus
        .act_focus_up:
            act = abi.DIR_UP
            goto .do_focus
        .act_focus_down:
            act = abi.DIR_DOWN
        .do_focus:
            a0 = st
            addr_stack @a1, frame.crect
            invoke _app_content_rect
            movi @a0, AppState.layout
            a0 += st
            a1:32 = act:32
            addr_stack @a2, frame.crect
            invoke lay.layout_focus_dir
            goto .repaint_only

        .act_resize_left:
            act = abi.DIR_LEFT
            goto .do_resize
        .act_resize_right:
            act = abi.DIR_RIGHT
            goto .do_resize
        .act_resize_up:
            act = abi.DIR_UP
            goto .do_resize
        .act_resize_down:
            act = abi.DIR_DOWN
        .do_resize:
            movi @a0, AppState.layout
            a0 += st
            a1:32 = act:32
            a2 = APP_RESIZE_STEP
            invoke lay.layout_resize_active
            goto .sync_and_repaint

        .act_pane_zoom:
            movi @a0, AppState.layout
            a0 += st
            invoke lay.layout_toggle_zoom
            goto .sync_and_repaint

        .act_tab_next:
            movi @a0, AppState.layout
            a0 += st
            invoke lay.layout_next_tab
            goto .sync_and_repaint

        .act_tab_prev:
            movi @a0, AppState.layout
            a0 += st
            invoke lay.layout_prev_tab
            goto .sync_and_repaint

        .act_tab_select:
            movi @a0, AppState.layout
            a0 += st
            a1:32 = t0:32
            invoke lay.layout_set_active_tab
            if res:32 ~= 0 then
                goto .done
            end
            goto .sync_and_repaint

        .act_alpha_inc:
            movi @t0, AppState.bg_alpha
            t1:32 = mem32[st + t0]
            t1:32 += APP_ALPHA_STEP
            if t1:32 >u abi.MAX_BG_ALPHA then
                t1 = abi.MAX_BG_ALPHA
            end
            goto .store_alpha
        .act_alpha_dec:
            movi @t0, AppState.bg_alpha
            t1:32 = mem32[st + t0]
            t1:32 -= APP_ALPHA_STEP
            if t1:32 <s abi.MIN_BG_ALPHA then
                t1 = abi.MIN_BG_ALPHA
            end
        .store_alpha:
            mem32[st + t0] = t1
            goto .repaint_only

        .act_settings_toggle:
            movi @t0, AppState.settings
            t0 += st
            t1:32 = mem32[t0 + settings.SettingsState.open]
            if t1:32 == 0 then
                t1 = 1
            else
                t1 = 0
            end
            mem32[t0 + settings.SettingsState.open] = t1
            t1 = 0
            mem32[t0 + settings.SettingsState.dragging_alpha] = t1
            t1 = -1
            mem32[t0 + settings.SettingsState.hover_row] = t1
            mem32[t0 + settings.SettingsState.hover_col] = t1
            movi @t0, AppState.surf
            t0 += st
            mem32[t0 + (AppState.hover_pane_id - AppState.surf)] = t1
            t1 = 0
            mem32[t0 + (AppState.hover_pane_act - AppState.surf)] = t1
            goto .repaint_only

        .act_style_cycle:
            movi @t0, AppState.ui_style
            t1:32 = mem32[st + t0]
            t1:32 += 1
            if t1:32 >=u abi.STYLE_COUNT then
                t1 = 0
            end
            mem32[st + t0] = t1
            movi @a0, AppState.layout
            a0 += st
            a1:32 = t1:32
            invoke lay.layout_set_style
            movi @t0, AppState.surf
            t0 += st
            t1 = 0
            mem32[t0 + (AppState.hover_chrome - AppState.surf)] = t1
            mem32[t0 + (AppState.hover_pane_act - AppState.surf)] = t1
            t1 = -1
            mem32[t0 + (AppState.hover_pane_id - AppState.surf)] = t1
            goto .repaint_only

        .act_scale_inc:
            movi @t0, AppState.scale
            t1:32 = mem32[st + t0]
            t1:32 += 1
            if t1:32 >u 2 then
                t1 = 2
            end
            goto .store_scale
        .act_scale_dec:
            movi @t0, AppState.scale
            t1:32 = mem32[st + t0]
            t1:32 -= 1
            if t1:32 <u 1 then
                t1 = 1
            end
            goto .store_scale
        .act_scale_reset:
            t1 = 1
        .store_scale:
            movi @t0, AppState.surf
            t0 += st
            a0:32 = mem32[t0 + (AppState.scale - AppState.surf)]
            if t1:32 == a0:32 then
                goto .done
            end
            mem32[t0 + (AppState.scale - AppState.surf)] = t1
            a0:32 = mem32[t0 + (AppState.test_card - AppState.surf)]
            if a0:32 ~= 0 then
                goto .repaint_only
            end
            goto .sync_and_repaint

        .act_scroll_up:
            tmp_s = 0                   // 0 = up
            goto .do_scroll
        .act_scroll_down:
            tmp_s = 1                   // 1 = down
        .do_scroll:
            movi @a0, AppState.layout
            a0 += st
            invoke lay.layout_active_pane
            if res:32 <s 0 then
                goto .done
            end
            a1:32 = res:32
            a0 = st
            invoke _app_pane_slot
            if res == 0 then
                goto .done
            end
            movi @a0, PaneSlot.scr
            a0 += res
            a1:32 = mem32[a0 + scr.Screen.rows]
            a1:32 >>= 1
            if a1:32 <u 1 then
                a1 = 1
            end
            if tmp_s:32 ~= 0 then
                a1:32 = -a1:32
            end
            invoke scr.screen_scroll_view
            movi @t0, AppState.need_paint
            t1 = 1
            mem32[st + t0] = t1
            goto .done

        .sync_and_repaint:
            a0 = st
            invoke app_sync_active_tab_sizes
            a0 = st
            invoke _app_sync_window_title
        .repaint_only:
            movi @t0, AppState.surf
            t0 += st
            t1 = 1
            mem32[t0 + (AppState.full_repaint - AppState.surf)] = t1
            mem32[t0 + (AppState.need_paint - AppState.surf)] = t1
        .done:
        end
        ret
    end

// _app_handle_event(arg0=AppState*, arg1=abi.InputEvent*)
_app_handle_event:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4
        let res @ abi.ret0, t0 @ abi.t0, t1 @ abi.t1
        let st @ abi.s0, ev @ abi.s1

        frame save abi.lr, abi.s0, abi.s1, locals(crect: abi.Rect, mut: settings.SettingsMut, hit_id: u32, hit_kind: u32, new_hover: u32, new_hov_pid: i32, new_hov_pact: u32, hdr_h: u32), align 16
            st = a0
            ev = a1

            t0:32 = mem32[ev + abi.InputEvent.kind]
            if t0:32 == abi.EV_CLOSE then
                goto .ev_close
            end
            if t0:32 == abi.EV_EXPOSE then
                goto .ev_expose
            end
            if t0:32 == abi.EV_STATE then
                goto .ev_state
            end
            if t0:32 == abi.EV_FOCUS then
                goto .ev_focus
            end
            if t0:32 == abi.EV_RESIZE then
                goto .ev_resize
            end
            if t0:32 == abi.EV_POINTER_MOTION then
                goto .ev_motion
            end
            if t0:32 == abi.EV_POINTER_BUTTON then
                goto .ev_button
            end
            if t0:32 == abi.EV_POINTER_AXIS then
                goto .ev_axis
            end
            if t0:32 == abi.EV_KEY then
                goto .ev_key
            end
            goto .done

        .ev_close:
            movi @t0, AppState.running
            t1 = 0
            mem32[st + t0] = t1
            goto .done

        .ev_expose:
            movi @t0, AppState.surf
            t0 += st
            t1 = 1
            mem32[t0 + (AppState.full_repaint - AppState.surf)] = t1
            mem32[t0 + (AppState.need_paint - AppState.surf)] = t1
            goto .done

        .ev_state:
            movi @t0, AppState.surf
            t0 += st
            t1:32 = mem32[ev + abi.InputEvent.flags]
            mem32[t0 + (AppState.win_state - AppState.surf)] = t1
            t1:32 &= abi.WIN_STATE_FOCUSED
            a0 = 0
            if t1:32 ~= 0 then
                a0 = 1
            end
            mem32[t0 + (AppState.focused - AppState.surf)] = a0
            a0 = 1
            mem32[t0 + (AppState.full_repaint - AppState.surf)] = a0
            mem32[t0 + (AppState.need_paint - AppState.surf)] = a0
            goto .done

        .ev_focus:
            movi @t0, AppState.surf
            t0 += st
            t1:32 = mem32[ev + abi.InputEvent.flags]
            if t1:32 == 0 then
                a0 = 0
                mem32[t0 + (AppState.focused - AppState.surf)] = a0
                a1:32 = mem32[t0 + (AppState.win_state - AppState.surf)]
                a1:32 &= ~abi.WIN_STATE_FOCUSED
                mem32[t0 + (AppState.win_state - AppState.surf)] = a1
                a0 = st
                invoke _app_stop_repeat
            else
                a0 = 1
                mem32[t0 + (AppState.focused - AppState.surf)] = a0
                a1:32 = mem32[t0 + (AppState.win_state - AppState.surf)]
                a1:32 |= abi.WIN_STATE_FOCUSED
                mem32[t0 + (AppState.win_state - AppState.surf)] = a1
            end
            invoke linux.now_mono_ms
            movi @t0, AppState.surf
            t0 += st
            t1 = 1
            mem32[t0 + (AppState.blink_on - AppState.surf)] = t1
            mem64[t0 + (AppState.last_blink_ms - AppState.surf)] = res
            mem32[t0 + (AppState.full_repaint - AppState.surf)] = t1
            mem32[t0 + (AppState.need_paint - AppState.surf)] = t1
            goto .done

        .ev_resize:
            a1:32 = mem32[ev + abi.InputEvent.a]
            a2:32 = mem32[ev + abi.InputEvent.b]
            if a1:32 <=s 0 then
                goto .done
            end
            if a2:32 <=s 0 then
                goto .done
            end
            a0 = st
            invoke _app_ensure_surface
            if res <s 0 then
                goto .done
            end
            movi @t0, AppState.test_card
            t1:32 = mem32[st + t0]
            if t1:32 == 0 then
                a0 = st
                invoke app_sync_active_tab_sizes
            end
            movi @t0, AppState.surf
            t0 += st
            t1 = 1
            mem32[t0 + (AppState.full_repaint - AppState.surf)] = t1
            mem32[t0 + (AppState.need_paint - AppState.surf)] = t1
            goto .done

        .ev_motion:
            // If Settings panel is open, route pointer motion to Settings (hover + opacity slider drag)
            movi @t0, AppState.settings
            t0 += st
            t1:32 = mem32[t0 + settings.SettingsState.open]
            if t1:32 ~= 0 then
                movi @t1, AppState.surf
                t1 += st
                a0:32 = mem32[t1 + (AppState.ui_style - AppState.surf)]
                mem32[stack + frame.mut + settings.SettingsMut.ui_style] = a0
                a0:32 = mem32[t1 + (AppState.ui_flags - AppState.surf)]
                mem32[stack + frame.mut + settings.SettingsMut.ui_flags] = a0
                a0:32 = mem32[t1 + (AppState.bg_alpha - AppState.surf)]
                mem32[stack + frame.mut + settings.SettingsMut.bg_alpha] = a0
                a0:32 = mem32[t1 + (AppState.scale - AppState.surf)]
                mem32[stack + frame.mut + settings.SettingsMut.scale] = a0
                movi @a0, AppState.profiles
                a0 += st
                mem64[stack + frame.mut + settings.SettingsMut.profiles] = a0
                a0:32 = -1
                mem32[stack + frame.mut + settings.SettingsMut.launch_idx] = a0
                movi @a0, AppState.prefs
                a0 += st
                mem64[stack + frame.mut + settings.SettingsMut.prefs] = a0
                movi @a0, AppState.fonts
                a0 += st
                mem64[stack + frame.mut + settings.SettingsMut.fonts] = a0

                a3:32 = mem32[t1 + abi.Surface.height]
                a3 <<= 32
                a0:32 = mem32[t1 + abi.Surface.width]
                a3 |= a0
                a0 = t0
                a1:32 = mem32[ev + abi.InputEvent.a]
                a2:32 = mem32[ev + abi.InputEvent.b]
                addr_stack @a4, frame.mut
                invoke settings.settings_handle_motion
                if res:32 ~= 0 then
                    movi @t1, AppState.surf
                    t1 += st
                    a0:32 = mem32[stack + frame.mut + settings.SettingsMut.bg_alpha]
                    mem32[t1 + (AppState.bg_alpha - AppState.surf)] = a0
                    a0 = 1
                    mem32[t1 + (AppState.full_repaint - AppState.surf)] = a0
                    mem32[t1 + (AppState.need_paint - AppState.surf)] = a0
                end
                goto .done
            end

            // 1. Compute hover_chrome (traffic lights / Metro buttons, hovered tab, '+', settings) & pane action hover
            t0 = 0
            mem32[stack + frame.new_hover] = t0
            mem32[stack + frame.new_hov_pact] = t0
            t0 = -1
            mem32[stack + frame.new_hov_pid] = t0
            t0 = abi.HIT_NONE
            mem32[stack + frame.hit_kind] = t0

            movi @a0, AppState.layout
            a0 += st
            invoke lay.layout_header_h
            mem32[stack + frame.hdr_h] = res

            a0:32 = mem32[ev + abi.InputEvent.a]
            a1:32 = mem32[ev + abi.InputEvent.b]
            if a0:32 <s 0 then
                goto .mot_cmp_hover
            end
            if a1:32 <s 0 then
                goto .mot_cmp_hover
            end
            movi @t0, AppState.surf
            t0 += st
            t1:32 = mem32[t0 + (AppState.test_card - AppState.surf)]
            if t1:32 ~= 0 then
                goto .mot_cmp_hover
            end

            // Traffic-light hover cluster: [10..74] x [6..34] when in header, CSD & !WIN_METRO
            t1:32 = mem32[stack + frame.hdr_h]
            if a1:32 <s t1:32 then
                t1:32 = mem32[t0 + (AppState.ui_flags - AppState.surf)]
                t1:32 &= abi.UI_FLAG_WIN_METRO
                if t1:32 == 0 then
                    t1:32 = mem32[t0 + (AppState.win_state - AppState.surf)]
                    t1:32 &= abi.WIN_STATE_CSD
                    if t1:32 ~= 0 then
                        if a0:32 >=s 10 then
                            if a0:32 <=s 74 then
                                if a1:32 >=s 6 then
                                    if a1:32 <=s 34 then
                                        t1:32 = mem32[stack + frame.new_hover]
                                        t1:32 |= paint.PAINT_CHROME_HOVER_TL
                                        mem32[stack + frame.new_hover] = t1
                                    end
                                end
                            end
                        end
                    end
                end
            end

            a0 = st
            addr_stack @a1, frame.crect
            invoke _app_content_rect
            movi @a0, AppState.layout
            a0 += st
            a1:32 = mem32[ev + abi.InputEvent.a]
            a2:32 = mem32[ev + abi.InputEvent.b]
            addr_stack @a3, frame.crect
            addr_stack @a4, frame.hit_id
            invoke lay.layout_hit_test
            mem32[stack + frame.hit_kind] = res

            if res:32 == abi.HIT_TAB_ITEM then
                goto .mot_hov_tab
            end
            if res:32 == abi.HIT_TAB_CLOSE then
                goto .mot_hov_tab
            end
            if res:32 == abi.HIT_TAB_NEW then
                t0:32 = mem32[stack + frame.new_hover]
                t0:32 |= paint.PAINT_CHROME_HOVER_NEW
                mem32[stack + frame.new_hover] = t0
            elseif res:32 == abi.HIT_SETTINGS then
                t0:32 = mem32[stack + frame.new_hover]
                t0:32 |= paint.PAINT_CHROME_HOVER_SETTINGS
                mem32[stack + frame.new_hover] = t0
            elseif res:32 == abi.HIT_WIN_MIN then
                t0:32 = mem32[stack + frame.new_hover]
                t0:32 |= paint.PAINT_CHROME_HOVER_MIN
                mem32[stack + frame.new_hover] = t0
            elseif res:32 == abi.HIT_WIN_MAX then
                t0:32 = mem32[stack + frame.new_hover]
                t0:32 |= paint.PAINT_CHROME_HOVER_MAX
                mem32[stack + frame.new_hover] = t0
            elseif res:32 == abi.HIT_WIN_CLOSE then
                t0:32 = mem32[stack + frame.new_hover]
                t0:32 |= paint.PAINT_CHROME_HOVER_CLOSE
                mem32[stack + frame.new_hover] = t0
            elseif res:32 >=u abi.HIT_PANE_SPLIT_V then
                if res:32 <=u abi.HIT_PANE_CLOSE then
                    t0:32 = res:32
                    t0:32 -= abi.HIT_PANE_SPLIT_V - 1
                    mem32[stack + frame.new_hov_pact] = t0
                    t0:32 = mem32[stack + frame.hit_id]
                    mem32[stack + frame.new_hov_pid] = t0
                end
            end
            goto .mot_cmp_hover

        .mot_hov_tab:
            t0:32 = mem32[stack + frame.hit_id]
            t0:32 += 1
            t0:32 <<= paint.PAINT_CHROME_HOVER_TAB_SHIFT
            t1:32 = mem32[stack + frame.new_hover]
            t1:32 |= t0:32
            mem32[stack + frame.new_hover] = t1

        .mot_cmp_hover:
            movi @t0, AppState.surf
            t0 += st
            a2 = 0
            a0:32 = mem32[stack + frame.new_hover]
            a1:32 = mem32[t0 + (AppState.hover_chrome - AppState.surf)]
            if a0:32 ~= a1:32 then
                mem32[t0 + (AppState.hover_chrome - AppState.surf)] = a0
                a2 = 1
            end
            a0:32 = mem32[stack + frame.new_hov_pid]
            a1:32 = mem32[t0 + (AppState.hover_pane_id - AppState.surf)]
            if a0:32 ~= a1:32 then
                mem32[t0 + (AppState.hover_pane_id - AppState.surf)] = a0
                a2 = 1
            end
            a0:32 = mem32[stack + frame.new_hov_pact]
            a1:32 = mem32[t0 + (AppState.hover_pane_act - AppState.surf)]
            if a0:32 ~= a1:32 then
                mem32[t0 + (AppState.hover_pane_act - AppState.surf)] = a0
                a2 = 1
            end
            if a2:32 ~= 0 then
                t1 = 1
                mem32[t0 + (AppState.full_repaint - AppState.surf)] = t1
                mem32[t0 + (AppState.need_paint - AppState.surf)] = t1
            end

            // 2. Determine desired cursor shape: resize edge -> pane action icons -> header bar -> terminal text
            a0:32 = mem32[ev + abi.InputEvent.a]
            a1:32 = mem32[ev + abi.InputEvent.b]
            a2:32 = mem32[t0 + abi.Surface.width]
            a3:32 = mem32[t0 + abi.Surface.height]
            a4:32 = mem32[t0 + (AppState.win_state - AppState.surf)]
            invoke lay.layout_hit_resize_edge
            if res:32 ~= 0 then
                if res:32 == abi.EDGE_TOP_LEFT then
                    a2 = abi.CURSOR_SHAPE_NWSE
                elseif res:32 == abi.EDGE_BOTTOM_RIGHT then
                    a2 = abi.CURSOR_SHAPE_NWSE
                elseif res:32 == abi.EDGE_TOP_RIGHT then
                    a2 = abi.CURSOR_SHAPE_NESW
                elseif res:32 == abi.EDGE_BOTTOM_LEFT then
                    a2 = abi.CURSOR_SHAPE_NESW
                elseif res:32 == abi.EDGE_LEFT then
                    a2 = abi.CURSOR_SHAPE_EW
                elseif res:32 == abi.EDGE_RIGHT then
                    a2 = abi.CURSOR_SHAPE_EW
                else
                    a2 = abi.CURSOR_SHAPE_NS
                end
                goto .mot_apply_cur
            end

            a0:32 = mem32[stack + frame.hit_kind]
            if a0:32 >=u abi.HIT_PANE_SPLIT_V then
                if a0:32 <=u abi.HIT_PANE_CLOSE then
                    a2 = abi.CURSOR_SHAPE_POINTER
                    goto .mot_apply_cur
                end
            end

            t0:32 = mem32[ev + abi.InputEvent.b]
            t1:32 = mem32[stack + frame.hdr_h]
            if t0:32 >=s t1:32 then
                a2 = abi.CURSOR_SHAPE_TEXT
                goto .mot_apply_cur
            end
            movi @t0, AppState.surf
            t0 += st
            t1:32 = mem32[t0 + (AppState.test_card - AppState.surf)]
            if t1:32 ~= 0 then
                a2 = 0                  // abi.CURSOR_SHAPE_DEFAULT
                goto .mot_apply_cur
            end

            // In header bar: reuse hit_kind computed above
            a0:32 = mem32[stack + frame.hit_kind]
            if a0:32 == abi.HIT_TAB_ITEM then
                a2 = abi.CURSOR_SHAPE_POINTER
            elseif a0:32 == abi.HIT_TAB_CLOSE then
                a2 = abi.CURSOR_SHAPE_POINTER
            elseif a0:32 == abi.HIT_TAB_NEW then
                a2 = abi.CURSOR_SHAPE_POINTER
            elseif a0:32 == abi.HIT_SETTINGS then
                a2 = abi.CURSOR_SHAPE_POINTER
            elseif a0:32 == abi.HIT_WIN_CLOSE then
                goto .cur_tl_ptr
            elseif a0:32 == abi.HIT_WIN_MIN then
                goto .cur_tl_ptr
            elseif a0:32 == abi.HIT_WIN_MAX then
                goto .cur_tl_ptr
            else
                a2 = 0
            end
            goto .mot_apply_cur

        .cur_tl_ptr:
            t1:32 = mem32[t0 + (AppState.win_state - AppState.surf)]
            t1:32 &= abi.WIN_STATE_CSD
            if t1:32 ~= 0 then
                a2 = abi.CURSOR_SHAPE_POINTER
            else
                a2 = 0
            end

        .mot_apply_cur:
            movi @t0, AppState.last_cursor
            t1:32 = mem32[st + t0]
            if a2:32 ~= t1:32 then
                mem32[st + t0] = a2
                a0 = st
                a1 = abi.WIN_OP_SET_CURSOR
                invoke disp.disp_window_op
            end
            goto .done

        .ev_button:
            movi @t0, AppState.surf
            t0 += st
            t1:32 = mem32[t0 + (AppState.test_card - AppState.surf)]
            if t1:32 ~= 0 then
                goto .done
            end
            t1:32 = mem32[ev + abi.InputEvent.flags]
            t1:32 &= abi.EVF_PRESS
            if t1:32 == 0 then
                // Button release stops any active Settings opacity slider drag
                movi @t0, AppState.settings
                t0 += st
                t1 = 0
                mem32[t0 + settings.SettingsState.dragging_alpha] = t1
                goto .done
            end
            t1:32 = mem32[ev + abi.InputEvent.c]
            if t1:32 ~= abi.BTN_LEFT then
                goto .done
            end

            // If Settings panel is open, route click to Settings
            movi @a0, AppState.settings
            a0 += st
            t1:32 = mem32[a0 + settings.SettingsState.open]
            if t1:32 ~= 0 then
                a1:32 = mem32[t0 + (AppState.ui_style - AppState.surf)]
                mem32[stack + frame.mut + settings.SettingsMut.ui_style] = a1
                a1:32 = mem32[t0 + (AppState.ui_flags - AppState.surf)]
                mem32[stack + frame.mut + settings.SettingsMut.ui_flags] = a1
                a1:32 = mem32[t0 + (AppState.bg_alpha - AppState.surf)]
                mem32[stack + frame.mut + settings.SettingsMut.bg_alpha] = a1
                a1:32 = mem32[t0 + (AppState.scale - AppState.surf)]
                mem32[stack + frame.mut + settings.SettingsMut.scale] = a1
                movi @a1, AppState.profiles
                a1 += st
                mem64[stack + frame.mut + settings.SettingsMut.profiles] = a1
                a1:32 = -1
                mem32[stack + frame.mut + settings.SettingsMut.launch_idx] = a1
                movi @a1, AppState.prefs
                a1 += st
                mem64[stack + frame.mut + settings.SettingsMut.prefs] = a1
                movi @a1, AppState.fonts
                a1 += st
                mem64[stack + frame.mut + settings.SettingsMut.fonts] = a1

                a3:32 = mem32[t0 + abi.Surface.height]
                a3 <<= 32
                a1:32 = mem32[t0 + abi.Surface.width]
                a3 |= a1
                a1:32 = mem32[ev + abi.InputEvent.a]
                a2:32 = mem32[ev + abi.InputEvent.b]
                addr_stack @a4, frame.mut
                invoke settings.settings_handle_click
                if res:32 ~= 0 then
                    goto .commit_settings_mut
                end
                goto .done
            end

            // First: check outer resize band for native drag-to-resize
            a0:32 = mem32[ev + abi.InputEvent.a]
            a1:32 = mem32[ev + abi.InputEvent.b]
            a2:32 = mem32[t0 + abi.Surface.width]
            a3:32 = mem32[t0 + abi.Surface.height]
            a4:32 = mem32[t0 + (AppState.win_state - AppState.surf)]
            invoke lay.layout_hit_resize_edge
            if res:32 ~= 0 then
                a2:32 = res:32
                a0 = st
                a1 = abi.WIN_OP_START_RESIZE
                invoke disp.disp_window_op
                goto .done
            end

            a0 = st
            addr_stack @a1, frame.crect
            invoke _app_content_rect

            movi @a0, AppState.layout
            a0 += st
            a1:32 = mem32[ev + abi.InputEvent.a]
            a2:32 = mem32[ev + abi.InputEvent.b]
            addr_stack @a3, frame.crect
            addr_stack @a4, frame.hit_id
            invoke lay.layout_hit_test

            if res:32 == abi.HIT_SETTINGS then
                a0 = st
                a1 = abi.ACT_SETTINGS_TOGGLE
                invoke _app_handle_action
                goto .done
            end
            if res:32 == abi.HIT_WIN_CLOSE then
                movi @t0, AppState.surf
                t0 += st
                t1:32 = mem32[t0 + (AppState.win_state - AppState.surf)]
                t1:32 &= abi.WIN_STATE_CSD
                if t1:32 ~= 0 then
                    t1 = 0
                    mem32[t0 + (AppState.running - AppState.surf)] = t1
                end
            elseif res:32 == abi.HIT_WIN_MIN then
                movi @t0, AppState.win_state
                t1:32 = mem32[st + t0]
                t1:32 &= abi.WIN_STATE_CSD
                if t1:32 ~= 0 then
                    a0 = st
                    a1 = abi.WIN_OP_MINIMIZE
                    a2 = 0
                    invoke disp.disp_window_op
                end
            elseif res:32 == abi.HIT_WIN_MAX then
                movi @t0, AppState.win_state
                t1:32 = mem32[st + t0]
                t1:32 &= abi.WIN_STATE_CSD
                if t1:32 ~= 0 then
                    a0 = st
                    a1 = abi.WIN_OP_TOGGLE_MAX
                    a2 = 0
                    invoke disp.disp_window_op
                end
            elseif res:32 == abi.HIT_TITLE_DRAG then
                invoke linux.now_mono_ms
                movi @t0, AppState.last_title_click_ms
                t1 = mem64[st + t0]
                if t1 ~= 0 then
                    a2 = res
                    a2 -= t1
                    if a2 <=u 350 then
                        t1 = 0
                        mem64[st + t0] = t1
                        a0 = st
                        a1 = abi.WIN_OP_TOGGLE_MAX
                        a2 = 0
                        invoke disp.disp_window_op
                        goto .done
                    end
                end
                mem64[st + t0] = res
                a0 = st
                a1 = abi.WIN_OP_START_MOVE
                a2 = 0
                invoke disp.disp_window_op
            elseif res:32 == abi.HIT_TAB_NEW then
                a0 = st
                a1 = abi.ACT_TAB_NEW
                invoke _app_handle_action
            elseif res:32 == abi.HIT_TAB_ITEM then
                movi @a0, AppState.layout
                a0 += st
                a1:32 = mem32[stack + frame.hit_id]
                invoke lay.layout_set_active_tab
                if res:32 == 0 then
                    a0 = st
                    invoke app_sync_active_tab_sizes
                    a0 = st
                    invoke _app_sync_window_title
                    movi @t0, AppState.surf
                    t0 += st
                    t1 = 1
                    mem32[t0 + (AppState.full_repaint - AppState.surf)] = t1
                    mem32[t0 + (AppState.need_paint - AppState.surf)] = t1
                end
            elseif res:32 == abi.HIT_TAB_CLOSE then
                a0 = st
                a1:32 = mem32[stack + frame.hit_id]
                invoke app_close_tab
            elseif res:32 == abi.HIT_PANE_SPLIT_V then
                movi @a0, AppState.layout
                a0 += st
                a1:32 = mem32[stack + frame.hit_id]
                invoke lay.layout_set_active_pane
                a0 = st
                a1 = abi.ACT_SPLIT_RIGHT
                invoke _app_handle_action
            elseif res:32 == abi.HIT_PANE_SPLIT_H then
                movi @a0, AppState.layout
                a0 += st
                a1:32 = mem32[stack + frame.hit_id]
                invoke lay.layout_set_active_pane
                a0 = st
                a1 = abi.ACT_SPLIT_DOWN
                invoke _app_handle_action
            elseif res:32 == abi.HIT_PANE_ZOOM then
                movi @a0, AppState.layout
                a0 += st
                a1:32 = mem32[stack + frame.hit_id]
                invoke lay.layout_set_active_pane
                a0 = st
                a1 = abi.ACT_PANE_ZOOM
                invoke _app_handle_action
            elseif res:32 == abi.HIT_PANE_CLOSE then
                movi @a0, AppState.layout
                a0 += st
                a1:32 = mem32[stack + frame.hit_id]
                invoke lay.layout_set_active_pane
                a0 = st
                a1 = abi.ACT_PANE_CLOSE
                invoke _app_handle_action
            elseif res:32 == abi.HIT_PANE then
                movi @a0, AppState.layout
                a0 += st
                a1:32 = mem32[stack + frame.hit_id]
                invoke lay.layout_set_active_pane
                if res:32 == 0 then
                    a0 = st
                    invoke _app_sync_window_title
                    movi @t0, AppState.surf
                    t0 += st
                    t1 = 1
                    mem32[t0 + (AppState.full_repaint - AppState.surf)] = t1
                    mem32[t0 + (AppState.need_paint - AppState.surf)] = t1
                end
            end
            goto .done

        .ev_axis:
            movi @t0, AppState.test_card
            t1:32 = mem32[st + t0]
            if t1:32 ~= 0 then
                goto .done
            end
            t1:32 = mem32[ev + abi.InputEvent.a]
            if t1:32 == 0 then
                goto .done
            end
            movi @a0, AppState.layout
            a0 += st
            invoke lay.layout_active_pane
            if res:32 <s 0 then
                goto .done
            end
            a1:32 = res:32
            a0 = st
            invoke _app_pane_slot
            if res == 0 then
                goto .done
            end
            movi @a0, PaneSlot.scr
            a0 += res
            t1:32 = mem32[ev + abi.InputEvent.a]
            a1 = APP_SCROLL_LINES
            if t1:32 >=s 0 then
                a1 = -APP_SCROLL_LINES
            end
            invoke scr.screen_scroll_view
            movi @t0, AppState.need_paint
            t1 = 1
            mem32[st + t0] = t1
            goto .done

        .ev_key:
            t0:32 = mem32[ev + abi.InputEvent.flags]
            t0:32 &= abi.EVF_RELEASE
            if t0:32 ~= 0 then
                movi @t0, AppState.surf
                t0 += st
                t1:32 = mem32[t0 + (AppState.rep_active - AppState.surf)]
                if t1:32 ~= 0 then
                    a0:32 = mem32[ev + abi.InputEvent.a]
                    a1:32 = mem32[t0 + (AppState.rep_key - AppState.surf)]
                    if a0:32 == a1:32 then
                        a0 = st
                        invoke _app_stop_repeat
                    end
                end
                goto .done
            end

            // If Settings panel is open, route keys to Settings navigation
            movi @a0, AppState.settings
            a0 += st
            t1:32 = mem32[a0 + settings.SettingsState.open]
            if t1:32 ~= 0 then
                movi @t0, AppState.surf
                t0 += st
                a1:32 = mem32[t0 + (AppState.ui_style - AppState.surf)]
                mem32[stack + frame.mut + settings.SettingsMut.ui_style] = a1
                a1:32 = mem32[t0 + (AppState.ui_flags - AppState.surf)]
                mem32[stack + frame.mut + settings.SettingsMut.ui_flags] = a1
                a1:32 = mem32[t0 + (AppState.bg_alpha - AppState.surf)]
                mem32[stack + frame.mut + settings.SettingsMut.bg_alpha] = a1
                a1:32 = mem32[t0 + (AppState.scale - AppState.surf)]
                mem32[stack + frame.mut + settings.SettingsMut.scale] = a1
                movi @a1, AppState.profiles
                a1 += st
                mem64[stack + frame.mut + settings.SettingsMut.profiles] = a1
                a1:32 = -1
                mem32[stack + frame.mut + settings.SettingsMut.launch_idx] = a1
                movi @a1, AppState.prefs
                a1 += st
                mem64[stack + frame.mut + settings.SettingsMut.prefs] = a1
                movi @a1, AppState.fonts
                a1 += st
                mem64[stack + frame.mut + settings.SettingsMut.fonts] = a1

                a1:32 = mem32[ev + abi.InputEvent.a]
                a2:32 = mem32[ev + abi.InputEvent.b]
                addr_stack @a3, frame.mut
                invoke settings.settings_handle_key
                if res:32 ~= 0 then
                    goto .commit_settings_mut
                end
                goto .done
            end

            a0:32 = mem32[ev + abi.InputEvent.a]
            a1:32 = mem32[ev + abi.InputEvent.b]
            invoke keys.keys_lookup_action
            if res:32 ~= 0 then
                // Shortcut action: stop any active repeat timer on fresh press
                ev:32 = res:32
                a0 = st
                invoke _app_stop_repeat
                a0 = st
                a1:32 = ev:32
                invoke _app_handle_action
                goto .done
            end

            a0 = st
            a1:32 = mem32[ev + abi.InputEvent.a]
            a2:32 = mem32[ev + abi.InputEvent.b]
            a3:32 = mem32[ev + abi.InputEvent.c]
            invoke _app_send_key_to_active_pane

            // Arm Wayland repeat timer on fresh press (X11 returns rep_rate=0)
            t0:32 = mem32[ev + abi.InputEvent.flags]
            t1:32 = t0:32
            t1:32 &= abi.EVF_PRESS
            if t1:32 == 0 then
                goto .done
            end
            t0:32 &= abi.EVF_REPEAT
            if t0:32 ~= 0 then
                goto .done
            end

            a0 = st
            movi @a1, AppState.rep_rate
            a1 += st
            movi @a2, AppState.rep_delay_ms
            a2 += st
            invoke disp.disp_repeat_info

            movi @t0, AppState.surf
            t0 += st
            t1:32 = mem32[t0 + (AppState.rep_rate - AppState.surf)]
            if t1:32 == 0 then
                goto .done
            end
            t1:32 = mem32[ev + abi.InputEvent.a]
            mem32[t0 + (AppState.rep_key - AppState.surf)] = t1
            t1:32 = mem32[ev + abi.InputEvent.b]
            mem32[t0 + (AppState.rep_mods - AppState.surf)] = t1
            t1:32 = mem32[ev + abi.InputEvent.c]
            mem32[t0 + (AppState.rep_sym - AppState.surf)] = t1
            t1 = 1
            mem32[t0 + (AppState.rep_active - AppState.surf)] = t1
            a0 = st
            a1 = 1
            invoke _app_set_repeat_timer
            goto .done

        .commit_settings_mut:
            ev:32 = res:32
            movi @t0, AppState.surf
            t0 += st
            a1:32 = mem32[stack + frame.mut + settings.SettingsMut.ui_style]
            mem32[t0 + (AppState.ui_style - AppState.surf)] = a1
            a2:32 = mem32[stack + frame.mut + settings.SettingsMut.ui_flags]
            mem32[t0 + (AppState.ui_flags - AppState.surf)] = a2
            mem32[t0 + abi.Surface.reserved] = a2
            a3:32 = mem32[stack + frame.mut + settings.SettingsMut.bg_alpha]
            mem32[t0 + (AppState.bg_alpha - AppState.surf)] = a3
            a4:32 = mem32[stack + frame.mut + settings.SettingsMut.scale]
            mem32[t0 + (AppState.scale - AppState.surf)] = a4

            movi @a0, AppState.layout
            a0 += st
            invoke lay.layout_set_style
            movi @a0, AppState.layout
            a0 += st
            movi @t0, AppState.ui_flags
            a1:32 = mem32[st + t0]
            invoke lay.layout_set_ui_flags

            t0:32 = ev:32
            t0:32 &= settings.SETTINGS_CHG_FONT
            if t0:32 ~= 0 then
                movi @t0, AppState.fonts
                t0 += st
                a1:32 = mem32[t0 + abi.FontCatalog.selected]
                if a1:32 <s 0 then
                    movi @a1, abi.FontCatalog.custom_path
                    a1 += t0
                    movi @a0, AppState.font_atlas
                    a0 += st
                    invoke sysfont.sysfont_load_custom
                else
                    t1:32 = mem32[t0 + abi.FontCatalog.count]
                    if a1:32 <u t1:32 then
                        t1:32 = abi.FontEntry.SIZE
                        a1:32 *= t1:32
                        a1 += t0
                        a1 += abi.FontCatalog.items
                        movi @a0, AppState.font_atlas
                        a0 += st
                        invoke sysfont.sysfont_load_entry
                    end
                end
            end
            t0:32 = ev:32
            t0:32 &= settings.SETTINGS_CHG_SYNC
            if t0:32 ~= 0 then
                a0 = st
                invoke app_sync_active_tab_sizes
                a0 = st
                invoke _app_sync_window_title
            end
            t0:32 = ev:32
            t0:32 &= settings.SETTINGS_CHG_LAUNCH
            if t0:32 ~= 0 then
                a1:32 = mem32[stack + frame.mut + settings.SettingsMut.launch_idx]
                if a1:32 >=s 0 then
                    movi @a0, AppState.profiles
                    a0 += st
                    invoke prof.profiles_get
                    if res ~= 0 then
                        a4 = res
                        a4 += prof.Profile.cmd
                        a3 = 0
                        t0:32 = mem32[res + prof.Profile.cwd_len]
                        if t0:32 ~= 0 then
                            a3 = res
                            a3 += prof.Profile.cwd
                        end
                        a0 = st
                        a1:32 = 80
                        a2:32 = 24
                        invoke app_spawn_pane
                        if res:32 >=s 0 then
                            movi @a0, AppState.layout
                            a0 += st
                            a1:32 = res:32
                            invoke lay.layout_add_tab
                            a0 = st
                            invoke app_sync_active_tab_sizes
                            a0 = st
                            invoke _app_sync_window_title
                        end
                    end
                end
            end
            movi @t0, AppState.surf
            t0 += st
            t1 = 1
            mem32[t0 + (AppState.full_repaint - AppState.surf)] = t1
            mem32[t0 + (AppState.need_paint - AppState.surf)] = t1
        .done:
        end
        ret
    end

// _app_drain_pane(arg0=AppState*, arg1=pane_id_i32) -> ret0=1 if closed/EOF else 0
_app_drain_pane:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
        let res @ abi.ret0, t0 @ abi.t0, t1 @ abi.t1
        let st @ abi.s0, pid @ abi.s1, pane @ abi.s2, budget @ abi.s3, closed @ abi.s4, got_any @ abi.s5

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, align 16
            st = a0
            pid:32 = a1:32

            invoke _app_pane_slot
            if res == 0 then
                res = 0
                goto .done
            end
            pane = res

            movi @budget, APP_PTY_BUDGET
            closed = 0
            got_any = 0

        .lp:
            if budget:32 == 0 then
                goto .finish
            end

            a2:32 = budget:32
            t0 = APP_READ_BUF_CAP
            if a2:32 >u t0:32 then
                a2 = APP_READ_BUF_CAP
            end
            a0 = pane
            a0 += PaneSlot.pty
            movi @a1, AppState.read_buf
            a1 += st
            invoke pty.pty_read
            if res >s 0 then
                goto .got_bytes
            end
            if res == 0 then
                closed = 1
                goto .finish
            end
            t0 = -abi.EAGAIN
            if res == t0 then
                goto .finish
            end
            t0 = -abi.EINTR
            if res == t0 then
                goto .finish
            end
            // -EIO or other fatal read error -> peer closed
            closed = 1
            goto .finish

        .got_bytes:
            got_any = 1
            budget:32 -= res:32
            a3 = res                    // len

            // Feed VT parser
            movi @a0, PaneSlot.vt
            a0 += pane
            movi @a1, PaneSlot.scr
            a1 += pane
            movi @a2, AppState.read_buf
            a2 += st
            invoke vt.vt_feed

            // Flush any terminal replies (CPR/DA1/DSR) back to PTY
            movi @t0, PaneSlot.scr
            t0 += pane
            a2:32 = mem32[t0 + scr.Screen.reply_len]
            if a2:32 ~= 0 then
                t1 = 0
                mem32[t0 + scr.Screen.reply_len] = t1
                a0 = pane
                a0 += PaneSlot.pty
                a1 = t0
                a1 += scr.Screen.reply_buf
                invoke pty.pty_queue_write
            end

            movi @t0, PaneSlot.scr + scr.Screen.title_dirty
            t1:32 = mem32[pane + t0]
            if t1:32 == 0 then
                goto .lp
            end
            t1 = 0
            mem32[pane + t0] = t1

            // Find owning tab for pane_id (pid) and update its title
            movi @t0, AppState.layout + lay.LayoutState.tab_count
            a4:32 = mem32[st + t0]      // tab_count
            a5 = 0                      // tab_idx
            while a5:32 <u a4:32 do
                t0 = a5
                movi @t1, lay.TabState.SIZE
                t0 *= t1
                movi @t1, AppState.layout + lay.LayoutState.tabs
                t0 += st
                t0 += t1
                t0 += lay.TabState.nodes    // &tabs[a5].nodes[0]

                a2 = 0                      // node_idx
                while a2:32 <u abi.MAX_NODES_PER_TAB do
                    t1 = a2
                    t1 <<= 4
                    t1 += t0
                    a3:32 = mem8[t1 + lay.SplitNode.used]
                    if a3:32 == lay.NODE_LEAF then
                        a3:32 = mem32[t1 + lay.SplitNode.pane_id]
                        if a3:32 == pid:32 then
                            movi @a0, AppState.layout
                            a0 += st
                            a1:32 = a5:32
                            movi @a2, PaneSlot.scr
                            a2 += pane
                            a3:32 = mem32[a2 + scr.Screen.title_len]
                            a2 += scr.Screen.title
                            invoke lay.layout_set_tab_title
                            goto .check_win_title
                        end
                    end
                    a2:32 += 1
                end
                a5:32 += 1
            end

        .check_win_title:
            a0 = st
            invoke _app_sync_window_title
            goto .lp

        .finish:
            if got_any:32 ~= 0 then
                movi @t0, AppState.need_paint
                t1 = 1
                mem32[st + t0] = t1
            end
            res:32 = closed:32
        .done:
        end
        ret
    end

// _app_reap_children(arg0=AppState*)
_app_reap_children:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let res @ abi.ret0, t0 @ abi.t0, t1 @ abi.t1
        let st @ abi.s0, child_pid @ abi.s1, pid @ abi.s2

        frame save abi.lr, abi.s0, abi.s1, abi.s2, locals(siginfo: u8[128], wstatus: i32), align 16
            st = a0

            // Drain signalfd
            movi @t0, AppState.sigfd
            t1:32 = mem32[st + t0]
            if t1:32 >=s 0 then
                repeat
                    movi @t0, AppState.sigfd
                    a0:32 = mem32[st + t0]
                    addr_stack @a1, frame.siginfo
                    a2 = 128
                    invoke linux.sys_read
                until res <=s 0
            end

        .wait_lp:
            a0 = -1
            addr_stack @a1, frame.wstatus
            a2 = abi.WNOHANG
            a3 = 0
            invoke linux.sys_wait4
            if res <=s 0 then
                goto .done
            end
            child_pid:32 = res:32

            // Find matching active PaneSlot
            pid = 0
            while pid:32 <u abi.MAX_PANES do
                t0 = pid
                movi @t1, PaneSlot.SIZE
                t0 *= t1
                movi @a2, AppState.panes
                a2 += st
                a2 += t0
                t0:32 = mem32[a2 + PaneSlot.used]
                if t0:32 ~= 0 then
                    t0:32 = mem32[a2 + PaneSlot.pty + pty.Pty.child_pid]
                    if t0:32 == child_pid:32 then
                        t0 = 0
                        mem32[a2 + PaneSlot.pty + pty.Pty.alive] = t0
                        t0:32 = mem32[stack + frame.wstatus]
                        mem32[a2 + PaneSlot.pty + pty.Pty.exit_status] = t0

                        // Drain any trailing bytes before closing pane
                        a0 = st
                        a1:32 = pid:32
                        invoke _app_drain_pane

                        a0 = st
                        a1:32 = pid:32
                        invoke app_close_pane
                        goto .wait_lp
                    end
                end
                pid:32 += 1
            end
            goto .wait_lp

        .done:
        end
        ret
    end

// _app_paint_and_present(arg0=AppState*)
_app_paint_and_present:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
        let res @ abi.ret0, t0 @ abi.t0, t1 @ abi.t1
        let st @ abi.s0, pcount @ abi.s1, pidx @ abi.s2, pl @ abi.s3, pane @ abi.s4

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, locals(crect: abi.Rect, mut: settings.SettingsMut, placements: abi.PanePlacement[abi.MAX_LEAVES_TAB], dividers: abi.Rect[abi.MAX_NODES_PER_TAB]), align 16
            st = a0
            movi @t0, AppState.surf
            t0 += st
            t1 = mem64[t0 + abi.Surface.pixels]
            if t1 == 0 then
                goto .done
            end

            // Sync ui_flags into Surface.reserved so paint_pane & paint_window_frame see live prefs
            t1:32 = mem32[t0 + (AppState.ui_flags - AppState.surf)]
            mem32[t0 + abi.Surface.reserved] = t1

            t1:32 = mem32[t0 + (AppState.test_card - AppState.surf)]
            if t1:32 ~= 0 then
                a0 = t0
                a1:32 = mem32[t0 + (AppState.bg_alpha - AppState.surf)]
                invoke paint.paint_test_card
                goto .present
            end

            // 1. Compute content rect & visible panes first so we know if any pane needs full_dirty promotion
            a0 = st
            addr_stack @a1, frame.crect
            invoke _app_content_rect

            movi @a0, AppState.layout
            a0 += st
            addr_stack @a1, frame.crect
            addr_stack @a2, frame.placements
            a3 = abi.MAX_LEAVES_TAB
            invoke lay.layout_compute_panes
            pcount:32 = res:32

            // Promote full_repaint = 1 if settings.open != 0 OR any visible pane has scr.full_dirty != 0
            // (guarantees paint_window_frame & settings scrim NEVER double-blend on partial cursor blinks!)
            movi @t0, AppState.surf
            t0 += st
            t1:32 = mem32[t0 + (AppState.full_repaint - AppState.surf)]
            if t1:32 == 0 then
                t1:32 = mem32[t0 + (AppState.settings + settings.SettingsState.open - AppState.surf)]
                if t1:32 ~= 0 then
                    t1 = 1
                    mem32[t0 + (AppState.full_repaint - AppState.surf)] = t1
                else
                    pidx = 0
                    while pidx:32 <u pcount:32 do
                        t0 = pidx
                        t1 = abi.PanePlacement.SIZE
                        t0 *= t1
                        addr_stack @pl, frame.placements
                        pl += t0
                        a0 = st
                        a1:32 = mem32[pl + abi.PanePlacement.pane_id]
                        invoke _app_pane_slot
                        if res ~= 0 then
                            movi @t1, PaneSlot.scr + scr.Screen.full_dirty
                            t1:32 = mem32[res + t1]
                            if t1:32 ~= 0 then
                                movi @t0, AppState.full_repaint
                                t1 = 1
                                mem32[st + t0] = t1
                                goto .chk_chrome
                            end
                        end
                        pidx:32 += 1
                    end
                end
            end

        .chk_chrome:
            // 2. Unified CSD Header + Tab Bar & Dividers (ONLY on full frames!)
            movi @t0, AppState.surf
            t0 += st
            t1:32 = mem32[t0 + (AppState.full_repaint - AppState.surf)]
            if t1:32 ~= 0 then
                a3 = 0
                t1:32 = mem32[t0 + (AppState.focused - AppState.surf)]
                if t1:32 ~= 0 then
                    a3:32 |= paint.PAINT_CHROME_FOCUSED
                end
                t1:32 = mem32[t0 + (AppState.win_state - AppState.surf)]
                a2:32 = t1:32
                a2:32 &= abi.WIN_STATE_CSD
                if a2:32 ~= 0 then
                    a3:32 |= paint.PAINT_CHROME_CSD
                end
                a2:32 = t1:32
                a2:32 &= abi.WIN_STATE_MAXIMIZED
                if a2:32 ~= 0 then
                    a3:32 |= paint.PAINT_CHROME_MAXIMIZED
                end
                t1:32 = mem32[t0 + (AppState.settings - AppState.surf) + settings.SettingsState.open]
                if t1:32 ~= 0 then
                    a3:32 |= paint.PAINT_CHROME_SETTINGS_OPEN
                end
                t1:32 = mem32[t0 + (AppState.hover_chrome - AppState.surf)]
                a3:32 |= t1:32
                t1:32 = mem32[t0 + (AppState.ui_style - AppState.surf)]
                t1:32 <<= paint.PAINT_CHROME_STYLE_SHIFT
                a3:32 |= t1:32
                t1:32 = mem32[t0 + (AppState.has_blur - AppState.surf)]
                if t1:32 ~= 0 then
                    a3:32 |= paint.PAINT_CHROME_FROST
                else
                    t1:32 = mem32[t0 + (AppState.bg_alpha - AppState.surf)]
                    if t1:32 <=u 215 then
                        a3:32 |= paint.PAINT_CHROME_FROST
                    end
                end
                a0 = t0
                movi @a1, AppState.layout
                a1 += st
                a2:32 = mem32[t0 + (AppState.bg_alpha - AppState.surf)]
                invoke paint.paint_header_bar

                movi @a0, AppState.layout
                a0 += st
                addr_stack @a1, frame.crect
                addr_stack @a2, frame.dividers
                a3 = abi.MAX_NODES_PER_TAB
                invoke lay.layout_compute_dividers

                a2:32 = res:32
                movi @a0, AppState.surf
                a0 += st
                addr_stack @a1, frame.dividers
                invoke paint.paint_dividers
            end

            // 3. Paint each visible pane
            pidx = 0
            while pidx:32 <u pcount:32 do
                t0 = pidx
                t1 = abi.PanePlacement.SIZE
                t0 *= t1
                addr_stack @pl, frame.placements
                pl += t0

                a0 = st
                a1:32 = mem32[pl + abi.PanePlacement.pane_id]
                invoke _app_pane_slot
                if res ~= 0 then
                    pane = res

                    // Ensure previous and current cursor rows are always marked dirty
                    t0:32 = mem32[pane + PaneSlot.last_cur_row]
                    movi @a1, PaneSlot.scr
                    a1 += pane
                    t1:32 = mem32[a1 + scr.Screen.cur_row]
                    if t0:32 ~= t1:32 then
                        a2 = a1
                        a2 += scr.Screen.dirty_rows
                        a3 = 1
                        if t0:32 <u abi.MAX_ROWS then
                            mem8[a2 + t0] = a3
                        end
                        if t1:32 <u abi.MAX_ROWS then
                            mem8[a2 + t1] = a3
                        end
                        mem32[pane + PaneSlot.last_cur_row] = t1
                    end

                    movi @a0, AppState.surf
                    a0 += st
                    a4 = 0
                    t1:32 = mem32[pl + abi.PanePlacement.is_active]
                    if t1:32 ~= 0 then
                        a4:32 |= paint.PAINT_FLAG_ACTIVE_PANE
                    end
                    t1:32 = mem32[a0 + (AppState.focused - AppState.surf)]
                    if t1:32 ~= 0 then
                        a4:32 |= paint.PAINT_FLAG_WIN_FOCUSED
                    end
                    t1:32 = mem32[a0 + (AppState.blink_on - AppState.surf)]
                    if t1:32 ~= 0 then
                        a4:32 |= paint.PAINT_FLAG_CURSOR_BLINK
                    end
                    if pcount:32 >u 1 then
                        a4:32 |= paint.PAINT_FLAG_MULTI_PANE
                    end
                    t1:32 = mem32[a0 + (AppState.full_repaint - AppState.surf)]
                    if t1:32 ~= 0 then
                        a4:32 |= paint.PAINT_FLAG_FORCE_FULL
                    end
                    t1:32 = mem32[a0 + (AppState.ui_style - AppState.surf)]
                    t1:32 <<= paint.PAINT_FLAG_STYLE_SHIFT
                    a4:32 |= t1:32

                    // Pack hovered Rex pane header action icon (1..4) if this pane is hovered
                    t0:32 = mem32[pl + abi.PanePlacement.pane_id]
                    t1:32 = mem32[a0 + (AppState.hover_pane_id - AppState.surf)]
                    if t0:32 == t1:32 then
                        t1:32 = mem32[a0 + (AppState.hover_pane_act - AppState.surf)]
                        t1:32 &= 7
                        t1:32 <<= paint.PAINT_FLAG_HOV_ACT_SHIFT
                        a4:32 |= t1:32
                    end

                    // Pack PAINT_FLAG_ZOOMED if active tab is zoomed
                    movi @t0, AppState.layout
                    t0 += st
                    t1:32 = mem32[t0 + lay.LayoutState.active_tab]
                    if t1:32 <u abi.MAX_TABS then
                        a2 = lay.TabState.SIZE
                        t1 *= a2
                        t0 += lay.LayoutState.tabs
                        t0 += t1
                        t1:32 = mem32[t0 + lay.TabState.zoomed]
                        if t1:32 ~= 0 then
                            a4:32 |= paint.PAINT_FLAG_ZOOMED
                        end
                    end

                    // a0 = &st->surf, a1 = &pane->scr
                    a2 = pl
                    a2 += abi.PanePlacement.rect
                    a3:32 = mem32[a0 + (AppState.bg_alpha - AppState.surf)]
                    a5:32 = mem32[a0 + (AppState.scale - AppState.surf)]
                    invoke paint.paint_pane

                    movi @a0, PaneSlot.scr
                    a0 += pane
                    invoke scr.screen_clear_dirty
                end
                pidx:32 += 1
            end

            // 3b. Render interactive Settings modal overlay if open
            movi @a0, AppState.surf
            a0 += st
            t1:32 = mem32[a0 + (AppState.settings - AppState.surf) + settings.SettingsState.open]
            if t1:32 ~= 0 then
                t1:32 = mem32[a0 + (AppState.ui_style - AppState.surf)]
                mem32[stack + frame.mut + settings.SettingsMut.ui_style] = t1
                t1:32 = mem32[a0 + (AppState.ui_flags - AppState.surf)]
                mem32[stack + frame.mut + settings.SettingsMut.ui_flags] = t1
                t1:32 = mem32[a0 + (AppState.bg_alpha - AppState.surf)]
                mem32[stack + frame.mut + settings.SettingsMut.bg_alpha] = t1
                t1:32 = mem32[a0 + (AppState.scale - AppState.surf)]
                mem32[stack + frame.mut + settings.SettingsMut.scale] = t1
                movi @t1, AppState.profiles
                t1 += st
                mem64[stack + frame.mut + settings.SettingsMut.profiles] = t1
                t1:32 = -1
                mem32[stack + frame.mut + settings.SettingsMut.launch_idx] = t1
                movi @t1, AppState.prefs
                t1 += st
                mem64[stack + frame.mut + settings.SettingsMut.prefs] = t1
                movi @t1, AppState.fonts
                t1 += st
                mem64[stack + frame.mut + settings.SettingsMut.fonts] = t1
                movi @a1, AppState.settings
                a1 += st
                addr_stack @a2, frame.mut
                invoke settings.settings_paint
            end

            // 4. Rounded corners + frosted-glass specular rim (ONLY on full frames -> zero double-blend!)
            movi @a0, AppState.surf
            a0 += st
            t0:32 = mem32[a0 + (AppState.full_repaint - AppState.surf)]
            if t0:32 ~= 0 then
                a1:32 = mem32[a0 + (AppState.bg_alpha - AppState.surf)]
                a2:32 = mem32[a0 + (AppState.win_state - AppState.surf)]
                a3:32 = mem32[st + disp.Display.has_alpha]
                t1:32 = mem32[a0 + (AppState.ui_style - AppState.surf)]
                t1:32 <<= paint.PAINT_FRAME_STYLE_SHIFT
                a3:32 |= t1:32
                t1:32 = mem32[a0 + (AppState.has_blur - AppState.surf)]
                if t1:32 ~= 0 then
                    a3:32 |= paint.PAINT_FRAME_FROST
                elseif a1:32 <=u 215 then
                    a3:32 |= paint.PAINT_FRAME_FROST
                end
                invoke paint.paint_window_frame
            end

        .present:
            // is_opaque = 0 whenever bg_alpha < 255 OR rounded corners are active
            movi @t0, AppState.surf
            t0 += st
            a3 = 0
            t1:32 = mem32[t0 + (AppState.bg_alpha - AppState.surf)]
            if t1:32 >=u 255 then
                t1:32 = mem32[st + disp.Display.has_alpha]
                if t1:32 == 0 then
                    a3 = 1
                else
                    t1:32 = mem32[t0 + (AppState.win_state - AppState.surf)]
                    a2:32 = t1:32
                    a2:32 &= abi.WIN_STATE_CSD
                    if a2:32 == 0 then
                        a3 = 1
                    else
                        t1:32 &= abi.WIN_STATE_TILED | abi.WIN_STATE_MAXIMIZED | abi.WIN_STATE_FULLSCREEN
                        if t1:32 ~= 0 then
                            a3 = 1
                        end
                    end
                end
            end
            a0 = st
            a1 = t0
            a2 = 0
            invoke disp.disp_present

            movi @t0, AppState.surf
            t0 += st
            t1 = 0
            mem32[t0 + (AppState.need_paint - AppState.surf)] = t1
            mem32[t0 + (AppState.full_repaint - AppState.surf)] = t1
        .done:
        end
        ret
    end

// app_run(arg0=AppConfig*, arg1=envp) -> ret0=exit_code
app_run:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
        let res @ abi.ret0, res1 @ abi.ret1, t0 @ abi.t0, t1 @ abi.t1
        let st @ abi.s0, sv1 @ abi.s1, sv2 @ abi.s2, sv3 @ abi.s3, sv4 @ abi.s4, sv5 @ abi.s5

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, locals(sa: abi.KernelSigAction, sigmask: u64, opts: abi.DisplayOpts, crect: abi.Rect, ev: abi.InputEvent, texp: u64, pfds: abi.PollFd[APP_POLL_CAP], pfd_pane: i32[APP_POLL_CAP], exit_code: u32, nfds: u32, sig_slot: i32, tmr_slot: i32, pane_start: u32), align 16
            sv1 = a0                    // AppConfig*
            sv2 = a1                    // envp
            t0 = 1
            mem32[stack + frame.exit_code] = t0

            // Allocate AppState via anonymous mmap (zero-initialized by kernel)
            movi @a0, AppState.SIZE
            invoke linux.sys_mmap_anon
            if res <s 0 then
                goto .ret_code
            end
            st = res                    // AppState*

            // Initialize scalar fields
            movi @t0, AppState.surf
            t0 += st
            t1 = -1
            mem32[t0 + (AppState.sigfd - AppState.surf)] = t1
            mem32[t0 + (AppState.timerfd - AppState.surf)] = t1
            mem32[t0 + (AppState.last_cursor - AppState.surf)] = t1
            mem32[t0 + (AppState.hover_pane_id - AppState.surf)] = t1
            mem64[t0 + (AppState.envp - AppState.surf)] = sv2
            t1 = mem64[sv1 + AppConfig.opt_cmd]
            mem64[t0 + (AppState.opt_cmd - AppState.surf)] = t1

            t1:32 = mem32[sv1 + AppConfig.bg_alpha]
            movi @a0, abi.ALPHA_AUTO
            if t1:32 ~= a0:32 then
                if t1:32 >u 255 then
                    t1 = 255
                end
            end
            mem32[t0 + (AppState.bg_alpha - AppState.surf)] = t1

            t1:32 = mem32[sv1 + AppConfig.scale]
            if t1:32 <u 1 then
                t1 = 1
            end
            if t1:32 >u 2 then
                t1 = 2
            end
            mem32[t0 + (AppState.scale - AppState.surf)] = t1

            t1:32 = mem32[sv1 + AppConfig.test_card]
            mem32[t0 + (AppState.test_card - AppState.surf)] = t1
            t1:32 = mem32[sv1 + AppConfig.ui_style]
            if t1:32 >=u abi.STYLE_COUNT then
                t1 = 0
            end
            mem32[t0 + (AppState.ui_style - AppState.surf)] = t1
            movi @t1, abi.UI_FLAG_SETTINGS_BTN
            mem32[t0 + (AppState.ui_flags - AppState.surf)] = t1
            t1 = 1
            mem32[t0 + (AppState.focused - AppState.surf)] = t1
            mem32[t0 + (AppState.blink_on - AppState.surf)] = t1
            mem32[t0 + (AppState.need_paint - AppState.surf)] = t1
            mem32[t0 + (AppState.full_repaint - AppState.surf)] = t1
            mem32[t0 + (AppState.running - AppState.surf)] = t1

            // 0. Initialize Rex-inspired RotomPrefs + enumerate Linux monospace fonts + load default
            movi @a0, AppState.prefs
            a0 += st
            invoke themes.prefs_init_default
            movi @a0, AppState.fonts
            a0 += st
            a1 = sv2
            invoke sysfont.sysfont_enumerate

            movi @a0, AppState.font_atlas
            a0 += st
            a1 = sv2
            a2 = mem64[sv1 + AppConfig.opt_font]
            invoke sysfont.sysfont_discover_and_load
            movi @t0, AppState.surf
            t0 += st
            movi @t1, AppState.font_atlas
            t1 += st
            mem64[t0 + abi.Surface.font_atlas] = t1
            movi @a0, AppState.prefs
            a0 += st
            movi @a1, abi.FontAtlas.prefs_ptr
            mem64[t1 + a1] = a0

            // 0b. Populate default Linux shell profiles (Bash, Zsh, Fish, sh)
            movi @a0, AppState.profiles
            a0 += st
            invoke prof.profiles_init
            movi @a0, AppState.profiles
            a0 += st
            addr.near @a1, _app_pr_bash_nm
            addr.near @a2, _app_pr_bash_cm
            a3 = 0
            movi @a4, prof.PROF_COL_EMERALD
            a5:32 = prof.PROF_KIND_SHELL
            invoke prof.profiles_add
            movi @a0, AppState.profiles
            a0 += st
            addr.near @a1, _app_pr_zsh_nm
            addr.near @a2, _app_pr_zsh_cm
            a3 = 0
            movi @a4, prof.PROF_COL_BLUE
            a5:32 = prof.PROF_KIND_SHELL
            invoke prof.profiles_add
            movi @a0, AppState.profiles
            a0 += st
            addr.near @a1, _app_pr_sh_nm
            addr.near @a2, _app_pr_sh_cm
            a3 = 0
            movi @a4, prof.PROF_COL_GRAPHITE
            a5:32 = prof.PROF_KIND_SHELL
            invoke prof.profiles_add

            // 1. Ignore SIGPIPE
            addr_stack @a0, frame.sa
            a1 = abi.KernelSigAction.SIZE
            invoke linux.mem_zero
            t0 = abi.SIG_IGN
            mem64[stack + frame.sa + abi.KernelSigAction.sa_handler] = t0
            a0 = abi.SIGPIPE
            addr_stack @a1, frame.sa
            a2 = 0
            a3 = 8
            invoke linux.sys_rt_sigaction

            // 2. Block SIGCHLD and create signalfd4
            movi @t0, 1 << (abi.SIGCHLD - 1)
            mem64[stack + frame.sigmask] = t0
            a0 = 0                      // abi.SIG_BLOCK == 0
            addr_stack @a1, frame.sigmask
            a2 = 0
            a3 = 8
            invoke linux.sys_rt_sigprocmask

            a0 = -1
            addr_stack @a1, frame.sigmask
            a2 = 8
            movi @a3, abi.SFD_NONBLOCK | abi.SFD_CLOEXEC
            invoke linux.sys_signalfd4
            if res >=s 0 then
                movi @t0, AppState.sigfd
                mem32[st + t0] = res
            end

            // 3. Create timerfd for Wayland key repeat
            a0 = abi.CLOCK_MONOTONIC
            movi @a1, abi.TFD_NONBLOCK | abi.TFD_CLOEXEC
            invoke linux.sys_timerfd_create
            if res >=s 0 then
                movi @t0, AppState.timerfd
                mem32[st + t0] = res
            end

            // 4. Open Display
            t0:32 = mem32[sv1 + AppConfig.backend_mode]
            mem32[stack + frame.opts + abi.DisplayOpts.backend_mode] = t0
            t0:32 = mem32[sv1 + AppConfig.width]
            mem32[stack + frame.opts + abi.DisplayOpts.width] = t0
            t0:32 = mem32[sv1 + AppConfig.height]
            mem32[stack + frame.opts + abi.DisplayOpts.height] = t0
            movi @t1, AppState.bg_alpha
            t0:32 = mem32[st + t1]
            mem32[stack + frame.opts + abi.DisplayOpts.bg_alpha] = t0
            addr.near @t0, str_rotom_title
            mem64[stack + frame.opts + abi.DisplayOpts.title_cstr] = t0
            mem64[stack + frame.opts + abi.DisplayOpts.app_id_cstr] = t0

            a0 = st
            a1 = sv2
            addr_stack @a2, frame.opts
            invoke disp.disp_open
            if res <s 0 then
                goto .cleanup
            end

            // Query initial window state & compositor blur capability
            a0 = st
            invoke disp.disp_win_state
            movi @t0, AppState.win_state
            mem32[st + t0] = res

            a0 = st
            invoke disp.disp_has_blur
            movi @t0, AppState.surf
            t0 += st
            mem32[t0 + (AppState.has_blur - AppState.surf)] = res

            // Resolve ALPHA_AUTO: solid opaque (255) by default
            t1:32 = mem32[t0 + (AppState.bg_alpha - AppState.surf)]
            movi @a0, abi.ALPHA_AUTO
            if t1:32 == a0:32 then
                t1 = abi.OPAQUE_BG_ALPHA
                mem32[t0 + (AppState.bg_alpha - AppState.surf)] = t1
            end

            // Query initial key repeat info
            a0 = st
            movi @a1, AppState.rep_rate
            a1 += st
            movi @a2, AppState.rep_delay_ms
            a2 += st
            invoke disp.disp_repeat_info

            // 5. Allocate canonical Surface
            a0 = st
            a1:32 = mem32[st + disp.Display.width]
            a2:32 = mem32[st + disp.Display.height]
            invoke _app_ensure_surface
            if res <s 0 then
                goto .cleanup
            end

            // 6. Initialize Layout & spawn initial shell/command pane (unless --test-card)
            movi @a0, AppState.layout
            a0 += st
            invoke lay.layout_init
            movi @a0, AppState.layout
            a0 += st
            movi @t0, AppState.ui_style
            a1:32 = mem32[st + t0]
            invoke lay.layout_set_style
            movi @a0, AppState.layout
            a0 += st
            movi @t0, AppState.ui_flags
            a1:32 = mem32[st + t0]
            invoke lay.layout_set_ui_flags

            movi @t0, AppState.test_card
            t1:32 = mem32[st + t0]
            if t1:32 == 0 then
                a0 = st
                addr_stack @a1, frame.crect
                invoke _app_content_rect
                addr_stack @a0, frame.crect
                movi @t0, AppState.scale
                a1:32 = mem32[st + t0]
                invoke app_pane_dims        // res=cols, res1=rows

                a2:32 = res1:32
                a1:32 = res:32
                a0 = st
                a3 = 0                      // inherit current cwd
                movi @t0, AppState.opt_cmd
                a4 = mem64[st + t0]
                invoke app_spawn_pane
                if res:32 <s 0 then
                    goto .cleanup
                end

                a1:32 = res:32
                movi @a0, AppState.layout
                a0 += st
                invoke lay.layout_add_tab
                if res:32 <s 0 then
                    goto .cleanup
                end
            end

            t0 = 0
            mem32[stack + frame.exit_code] = t0
            invoke linux.now_mono_ms
            movi @t0, AppState.last_blink_ms
            mem64[st + t0] = res

            // Initial paint & present
            a0 = st
            invoke _app_paint_and_present

            // ================================================================
            // Unified Main poll() Event Loop
            // ================================================================
        .main_lp:
            movi @t0, AppState.running
            t1:32 = mem32[st + t0]
            if t1:32 == 0 then
                goto .cleanup
            end

            // Build PollFd array: [0]=disp_fd, optional sigfd, optional timerfd, active panes (round-robin)
            sv3 = 0                     // nfds = 0
            t0 = -1
            mem32[stack + frame.sig_slot] = t0
            mem32[stack + frame.tmr_slot] = t0

            a0 = st
            invoke disp.disp_fd
            if res:32 <s 0 then
                goto .cleanup
            end
            mem32[stack + frame.pfds + abi.PollFd.fd] = res
            t0 = abi.POLLIN
            mem16[stack + frame.pfds + abi.PollFd.events] = t0
            t0 = 0
            mem16[stack + frame.pfds + abi.PollFd.revents] = t0
            t0 = -1
            mem32[stack + frame.pfd_pane] = t0
            sv3 = 1

            movi @t0, AppState.sigfd
            a0:32 = mem32[st + t0]
            if a0:32 >=s 0 then
                mem32[stack + frame.sig_slot] = sv3
                addr_stack @t0, frame.pfds
                t1 = sv3
                t1 <<= 3
                t0 += t1
                mem32[t0 + abi.PollFd.fd] = a0
                t1 = abi.POLLIN
                mem16[t0 + abi.PollFd.events] = t1
                t1 = 0
                mem16[t0 + abi.PollFd.revents] = t1
                addr_stack @t0, frame.pfd_pane
                t1 = -1
                mem32[t0 + sv3 * 4] = t1
                sv3:32 += 1
            end

            movi @t0, AppState.timerfd
            a0:32 = mem32[st + t0]
            if a0:32 >=s 0 then
                mem32[stack + frame.tmr_slot] = sv3
                addr_stack @t0, frame.pfds
                t1 = sv3
                t1 <<= 3
                t0 += t1
                mem32[t0 + abi.PollFd.fd] = a0
                t1 = abi.POLLIN
                mem16[t0 + abi.PollFd.events] = t1
                t1 = 0
                mem16[t0 + abi.PollFd.revents] = t1
                addr_stack @t0, frame.pfd_pane
                t1 = -1
                mem32[t0 + sv3 * 4] = t1
                sv3:32 += 1
            end

            mem32[stack + frame.pane_start] = sv3
            sv4 = 0                     // k = 0..MAX_PANES-1
            while sv4:32 <u abi.MAX_PANES do
                movi @t0, AppState.rr_cursor
                sv5:32 = mem32[st + t0]
                sv5:32 += sv4:32
                sv5:32 &= abi.MAX_PANES - 1     // pane_id
                t0 = sv5
                movi @t1, PaneSlot.SIZE
                t0 *= t1
                movi @a2, AppState.panes
                a2 += st
                a2 += t0
                t0:32 = mem32[a2 + PaneSlot.used]
                if t0:32 ~= 0 then
                    a0:32 = mem32[a2 + PaneSlot.pty + pty.Pty.master_fd]
                    if a0:32 >=s 0 then
                        a1 = abi.POLLIN
                        t0:32 = mem32[a2 + PaneSlot.pty + pty.Pty.tx_len]
                        if t0:32 ~= 0 then
                            a1:32 |= abi.POLLOUT
                        end
                        addr_stack @t0, frame.pfds
                        t1 = sv3
                        t1 <<= 3
                        t0 += t1
                        mem32[t0 + abi.PollFd.fd] = a0
                        mem16[t0 + abi.PollFd.events] = a1
                        t1 = 0
                        mem16[t0 + abi.PollFd.revents] = t1
                        addr_stack @t0, frame.pfd_pane
                        mem32[t0 + sv3 * 4] = sv5
                        sv3:32 += 1
                    end
                end
                sv4:32 += 1
            end

            mem32[stack + frame.nfds] = sv3

            // Timeout: 0 if need_paint, else 550ms if focused && !test_card, else -1
            movi @t0, AppState.surf
            t0 += st
            a2 = 0
            t1:32 = mem32[t0 + (AppState.need_paint - AppState.surf)]
            if t1:32 == 0 then
                a2 = -1
                t1:32 = mem32[t0 + (AppState.focused - AppState.surf)]
                if t1:32 ~= 0 then
                    t1:32 = mem32[t0 + (AppState.test_card - AppState.surf)]
                    if t1:32 == 0 then
                        a2 = APP_BLINK_MS
                    end
                end
            end

            addr_stack @a0, frame.pfds
            a1:32 = sv3:32
            invoke linux.sys_poll
            if res <s 0 then
                t0 = -abi.EINTR
                if res == t0 then
                    goto .main_lp
                end
                goto .cleanup
            end

            // 1. Display events
            t0:32 = mem16[stack + frame.pfds + abi.PollFd.revents]
            t1:32 = t0:32
            t1:32 &= abi.POLLERR | abi.POLLHUP | abi.POLLNVAL
            if t1:32 ~= 0 then
                movi @t0, AppState.running
                t1 = 0
                mem32[st + t0] = t1
                goto .cleanup
            end
            t0:32 &= abi.POLLIN
            if t0:32 ~= 0 then
                a0 = st
                invoke disp.disp_pump
                if res <s 0 then
                    movi @t0, AppState.running
                    t1 = 0
                    mem32[st + t0] = t1
                    goto .cleanup
                end
            end

        .drain_disp_evs:
            movi @t0, AppState.running
            t1:32 = mem32[st + t0]
            if t1:32 == 0 then
                goto .cleanup
            end
            a0 = st
            addr_stack @a1, frame.ev
            invoke disp.disp_next_event
            if res:32 ~= 0 then
                a0 = st
                addr_stack @a1, frame.ev
                invoke _app_handle_event
                goto .drain_disp_evs
            end

            // 2. Check signalfd
            t0:32 = mem32[stack + frame.sig_slot]
            if t0:32 >=s 0 then
                addr_stack @t1, frame.pfds
                t0 <<= 3
                t1 += t0
                t0:32 = mem16[t1 + abi.PollFd.revents]
                t0:32 &= abi.POLLIN
                if t0:32 ~= 0 then
                    a0 = st
                    invoke _app_reap_children
                end
            end

            // 3. Check timerfd
            movi @t0, AppState.running
            t1:32 = mem32[st + t0]
            if t1:32 == 0 then
                goto .cleanup
            end
            t0:32 = mem32[stack + frame.tmr_slot]
            if t0:32 >=s 0 then
                addr_stack @t1, frame.pfds
                t0 <<= 3
                t1 += t0
                t0:32 = mem16[t1 + abi.PollFd.revents]
                t0:32 &= abi.POLLIN
                if t0:32 ~= 0 then
                    movi @t0, AppState.timerfd
                    a0:32 = mem32[st + t0]
                    addr_stack @a1, frame.texp
                    a2 = 8
                    invoke linux.sys_read
                    movi @t0, AppState.surf
                    t0 += st
                    t1:32 = mem32[t0 + (AppState.rep_active - AppState.surf)]
                    if t1:32 ~= 0 then
                        t1:32 = mem32[t0 + (AppState.focused - AppState.surf)]
                        if t1:32 ~= 0 then
                            a0 = st
                            a1:32 = mem32[t0 + (AppState.rep_key - AppState.surf)]
                            a2:32 = mem32[t0 + (AppState.rep_mods - AppState.surf)]
                            a3:32 = mem32[t0 + (AppState.rep_sym - AppState.surf)]
                            invoke _app_send_key_to_active_pane
                        end
                    end
                end
            end

            // 4. Check panes
            sv3:32 = mem32[stack + frame.pane_start]
            sv4:32 = mem32[stack + frame.nfds]
            while sv3:32 <u sv4:32 do
                movi @t0, AppState.running
                t1:32 = mem32[st + t0]
                if t1:32 == 0 then
                    goto .cleanup
                end
                addr_stack @t0, frame.pfds
                t1 = sv3
                t1 <<= 3
                t0 += t1
                sv5:32 = mem16[t0 + abi.PollFd.revents]
                if sv5:32 ~= 0 then
                    addr_stack @t0, frame.pfd_pane
                    sv1:32 = mem32[t0 + sv3 * 4]
                    a0 = st
                    a1:32 = sv1:32
                    invoke _app_pane_slot
                    if res ~= 0 then
                        sv2 = res       // PaneSlot*

                        // Flush pending TX bytes on POLLOUT
                        t0:32 = sv5:32
                        t0:32 &= abi.POLLOUT
                        if t0:32 ~= 0 then
                            a0 = sv2
                            a0 += PaneSlot.pty
                            invoke pty.pty_flush_tx
                        end

                        t0:32 = sv5:32
                        t1 = abi.POLLIN | abi.POLLHUP | abi.POLLERR
                        t0:32 &= t1:32
                        if t0:32 ~= 0 then
                            a0 = st
                            a1:32 = sv1:32
                            invoke _app_drain_pane
                            if res:32 ~= 0 then
                                a0 = st
                                a1:32 = sv1:32
                                invoke app_close_pane
                            else
                                t0:32 = sv5:32
                                t0:32 &= abi.POLLHUP | abi.POLLERR
                                if t0:32 ~= 0 then
                                    a0 = st
                                    a1:32 = sv1:32
                                    invoke app_close_pane
                                end
                            end
                        end
                    end
                end
                sv3:32 += 1
            end

            // Advance round-robin cursor
            movi @t0, AppState.surf
            t0 += st
            t1:32 = mem32[t0 + (AppState.rr_cursor - AppState.surf)]
            t1:32 += 1
            t1:32 &= abi.MAX_PANES - 1
            mem32[t0 + (AppState.rr_cursor - AppState.surf)] = t1

            // Cursor blink check
            t1:32 = mem32[t0 + (AppState.running - AppState.surf)]
            if t1:32 == 0 then
                goto .cleanup
            end
            t1:32 = mem32[t0 + (AppState.focused - AppState.surf)]
            if t1:32 ~= 0 then
                t1:32 = mem32[t0 + (AppState.test_card - AppState.surf)]
                if t1:32 == 0 then
                    invoke linux.now_mono_ms
                    movi @t0, AppState.surf
                    t0 += st
                    t1 = res
                    a0 = mem64[t0 + (AppState.last_blink_ms - AppState.surf)]
                    t1 -= a0
                    if t1 >=u APP_BLINK_MS then
                        mem64[t0 + (AppState.last_blink_ms - AppState.surf)] = res
                        t1:32 = mem32[t0 + (AppState.blink_on - AppState.surf)]
                        t1:32 ~= 1
                        mem32[t0 + (AppState.blink_on - AppState.surf)] = t1
                        t1 = 1
                        mem32[t0 + (AppState.need_paint - AppState.surf)] = t1

                        // Mark active pane's cursor row dirty for incremental blink repaint
                        movi @a0, AppState.layout
                        a0 += st
                        invoke lay.layout_active_pane
                        if res:32 >=s 0 then
                            a1:32 = res:32
                            a0 = st
                            invoke _app_pane_slot
                            if res ~= 0 then
                                movi @t0, PaneSlot.scr
                                t0 += res
                                t1:32 = mem32[t0 + scr.Screen.cur_row]
                                if t1:32 <u abi.MAX_ROWS then
                                    t0 += scr.Screen.dirty_rows
                                    a0 = 1
                                    mem8[t0 + t1] = a0
                                end
                            end
                        end
                    end
                end
            end

            // Maybe paint
            movi @t0, AppState.surf
            t0 += st
            t1:32 = mem32[t0 + (AppState.running - AppState.surf)]
            if t1:32 == 0 then
                goto .cleanup
            end
            t1:32 = mem32[t0 + (AppState.need_paint - AppState.surf)]
            if t1:32 ~= 0 then
                a0 = st
                invoke _app_paint_and_present
            end
            goto .main_lp

            // ================================================================
            // Clean Resource Teardown
            // ================================================================
        .cleanup:
            sv3 = 0
            while sv3:32 <u abi.MAX_PANES do
                t0 = sv3
                movi @t1, PaneSlot.SIZE
                t0 *= t1
                movi @sv4, AppState.panes
                sv4 += st
                sv4 += t0
                t0:32 = mem32[sv4 + PaneSlot.used]
                if t0:32 ~= 0 then
                    a0 = sv4
                    a0 += PaneSlot.pty
                    invoke pty.pty_close
                    movi @a0, PaneSlot.scr
                    a0 += sv4
                    invoke scr.screen_destroy
                    t0 = 0
                    mem32[sv4 + PaneSlot.used] = t0
                end
                sv3:32 += 1
            end

            movi @t0, AppState.surf
            t0 += st
            a0 = mem64[t0 + abi.Surface.pixels]
            if a0 ~= 0 then
                a1 = mem64[t0 + (AppState.surf_cap - AppState.surf)]
                invoke linux.sys_munmap
            end

            movi @t0, AppState.timerfd
            a0:32 = mem32[st + t0]
            if a0:32 >=s 0 then
                invoke linux.sys_close
            end

            movi @t0, AppState.sigfd
            a0:32 = mem32[st + t0]
            if a0:32 >=s 0 then
                invoke linux.sys_close
            end

            t0:32 = mem32[st + disp.Display.backend]
            if t0:32 ~= 0 then
                a0 = st
                invoke disp.disp_close
            end

            a0 = st
            movi @a1, AppState.SIZE
            invoke linux.sys_munmap

        .ret_code:
            res:32 = mem32[stack + frame.exit_code]
        end
        ret
    end

// ============================================================================
// Read-Only Strings
// ============================================================================

align 8
str_rotom_title: byte "rotom", 0
_app_pr_bash_nm: cstr "Bash"
_app_pr_bash_cm: cstr "/bin/bash"
_app_pr_zsh_nm:  cstr "Zsh"
_app_pr_zsh_cm:  cstr "/bin/zsh"
_app_pr_sh_nm:   cstr "POSIX sh"
_app_pr_sh_cm:   cstr "/bin/sh"

end
