// src/app.asm — Layer 4: Rotom Terminal Emulator Event Loop, Multiplexer & Lifecycle
// Dependencies: abi, linux, keys, layout, pty, screen, vt, display, paint
// Zero globals: AppState is allocated via sys_mmap_anon on entry and munmap'd on exit.
// All routines use SysV AMD64 ABI and have machine-checkable contracts.

bits 64

import "abi.asm" as abi
import "linux.asm" as linux
import "keys.asm" as keys
import "layout.asm" as lay
import "pty.asm" as pty
import "screen.asm" as scr
import "vt.asm" as vt
import "display.asm" as disp
import "paint.asm" as paint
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
    _pad_app:            u32
    last_blink_ms:       u64
    last_title_click_ms: u64
    read_buf:            u8[APP_READ_BUF_CAP]
    font_atlas:          abi.FontAtlas
    panes:               PaneSlot[abi.MAX_PANES]
end

// ============================================================================
// Machine-Checkable Contracts
// ============================================================================

contract _app_pane_slot
    inputs    rdi, rsi
    outputs   rax
    clobbers  rcx, flags
    stack_max 0
    stack_net 0
end

contract _app_content_rect
    inputs    rdi, rsi
    outputs   none
    clobbers  rax, flags
    stack_max 0
    stack_net 0
end

contract app_pane_dims
    inputs    rdi, rsi
    outputs   rax, rdx
    clobbers  rcx, rsi, r8, flags
    stack_max 0
    stack_net 0
end

contract _app_ensure_surface
    inputs    rdi, rsi, rdx
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 64
    stack_net 0
end

contract _app_sync_window_title
    inputs    rdi
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 512
    stack_net 0
end

contract app_sync_active_tab_sizes
    inputs    rdi
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 1408
    stack_net 0
end

contract app_spawn_pane
    inputs    rdi, rsi, rdx, rcx, r8
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 2560
    stack_net 0
end

contract app_close_pane
    inputs    rdi, rsi
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 1536
    stack_net 0
end

contract app_close_tab
    inputs    rdi, rsi
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 1728
    stack_net 0
end

contract _app_active_pane_cwd
    inputs    rdi, rsi, rdx
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 192
    stack_net 0
end

contract _app_set_repeat_timer
    inputs    rdi, rsi
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 96
    stack_net 0
end

contract _app_stop_repeat
    inputs    rdi
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 128
    stack_net 0
end

contract _app_send_key_to_active_pane
    inputs    rdi, rsi, rdx, rcx
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 192
    stack_net 0
end

contract _app_handle_action
    inputs    rdi, rsi
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 3328
    stack_net 0
end

contract _app_handle_event
    inputs    rdi, rsi
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 3520
    stack_net 0
end

contract _app_drain_pane
    inputs    rdi, rsi
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 1152
    stack_net 0
end

contract _app_reap_children
    inputs    rdi
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 1856
    stack_net 0
end

contract _app_paint_and_present
    inputs    rdi
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 2432
    stack_net 0
end

contract app_run
    inputs    rdi, rsi
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 20480
    stack_net 0
end

// ============================================================================
// Implementation
// ============================================================================

region text, align=16

// _app_pane_slot(rdi=AppState*, esi=pane_id_i32) -> rax=PaneSlot* (or 0)
_app_pane_slot:
    cmp esi, abi.MAX_PANES
    jae .null
    mov ecx, esi
    imul rcx, rcx, PaneSlot.SIZE
    lea rax, [rdi + AppState.panes + rcx]
    cmp dword [rax + PaneSlot.used], 0
    je .null
    ret
.null:
    xor eax, eax
    ret

// _app_content_rect(rdi=AppState*, rsi=abi.Rect* out)
_app_content_rect:
    mov dword [rsi + abi.Rect.x], 0
    mov dword [rsi + abi.Rect.y], abi.TABBAR_H
    mov eax, [rdi + AppState.surf + abi.Surface.width]
    mov [rsi + abi.Rect.w], eax
    mov eax, [rdi + AppState.surf + abi.Surface.height]
    sub eax, abi.TABBAR_H
    jns .h_ok
    xor eax, eax
.h_ok:
    mov [rsi + abi.Rect.h], eax
    ret

// app_pane_dims(rdi=abi.Rect*, esi=scale_u32) -> eax=cols, edx=rows
app_pane_dims:
    // Clamp scale to 1..2
    cmp esi, 1
    jae .sc_lo
    mov esi, 1
.sc_lo:
    cmp esi, 2
    jbe .sc_hi
    mov esi, 2
.sc_hi:
    // cols = clamp((rect.w - 2*PANE_PAD_X) / (CELL_W * scale), 1, MAX_COLS)
    mov eax, [rdi + abi.Rect.w]
    sub eax, abi.PANE_PAD_X * 2
    jle .cols_one
    mov ecx, abi.CELL_W
    imul ecx, esi
    xor edx, edx
    div ecx
    cmp eax, 1
    jae .cols_hi
.cols_one:
    mov eax, 1
.cols_hi:
    cmp eax, abi.MAX_COLS
    jbe .cols_done
    mov eax, abi.MAX_COLS
.cols_done:
    mov r8d, eax                    // save cols

    // rows = clamp((rect.h - 2*PANE_PAD_Y) / (CELL_H * scale), 1, MAX_ROWS)
    mov eax, [rdi + abi.Rect.h]
    sub eax, abi.PANE_PAD_Y * 2
    jle .rows_one
    mov ecx, abi.CELL_H
    imul ecx, esi
    xor edx, edx
    div ecx
    cmp eax, 1
    jae .rows_hi
.rows_one:
    mov eax, 1
.rows_hi:
    cmp eax, abi.MAX_ROWS
    jbe .rows_done
    mov eax, abi.MAX_ROWS
.rows_done:
    mov edx, eax                    // rows
    mov eax, r8d                    // cols
    ret

// _app_ensure_surface(rdi=AppState*, esi=width_u32, edx=height_u32) -> rax=0 or -errno
_app_ensure_surface:
    frame save rbx, r12, r13, r14, align 16
        mov rbx, rdi
        mov r12d, esi
        mov r13d, edx

        // Clamp dimensions to [1, 16384]
        cmp r12d, 1
        jae .w_lo
        mov r12d, 1
    .w_lo:
        cmp r12d, 16384
        jbe .w_hi
        mov r12d, 16384
    .w_hi:
        cmp r13d, 1
        jae .h_lo
        mov r13d, 1
    .h_lo:
        cmp r13d, 16384
        jbe .h_hi
        mov r13d, 16384
    .h_hi:
        // needed = width * height * 4
        mov eax, r12d
        imul rax, r13
        shl rax, 2
        mov r14, rax

        cmp qword [rbx + AppState.surf + abi.Surface.pixels], 0
        je .realloc
        cmp r14, [rbx + AppState.surf_cap]
        jbe .set_dims

    .realloc:
        mov rdi, [rbx + AppState.surf + abi.Surface.pixels]
        test rdi, rdi
        jz .do_mmap
        mov rsi, [rbx + AppState.surf_cap]
        call linux.sys_munmap
        mov qword [rbx + AppState.surf + abi.Surface.pixels], 0
        mov qword [rbx + AppState.surf_cap], 0

    .do_mmap:
        mov rdi, r14
        call linux.sys_mmap_anon
        test rax, rax
        js .done
        mov [rbx + AppState.surf + abi.Surface.pixels], rax
        mov [rbx + AppState.surf_cap], r14

    .set_dims:
        mov [rbx + AppState.surf + abi.Surface.width], r12d
        mov [rbx + AppState.surf + abi.Surface.height], r13d
        mov eax, r12d
        shl eax, 2
        mov [rbx + AppState.surf + abi.Surface.stride_bytes], eax
        mov dword [rbx + AppState.surf + abi.Surface.reserved], 0
        xor eax, eax
    .done:
    end
    ret

// _app_sync_window_title(rdi=AppState*)
_app_sync_window_title:
    frame save rbx, align 16
        mov rbx, rdi
        lea rdi, [rbx + AppState.layout]
        mov esi, [rbx + AppState.layout + lay.LayoutState.active_tab]
        call lay.layout_tab_title
        test rax, rax
        jz .done
        lea rdi, [rbx + AppState.disp]
        mov rsi, rax
        call disp.disp_set_title
    .done:
    end
    ret

// app_sync_active_tab_sizes(rdi=AppState*)
app_sync_active_tab_sizes:
    frame save rbx, r12, r13, r14, r15, locals(crect: abi.Rect, placements: abi.PanePlacement[abi.MAX_LEAVES_TAB]), align 16
        mov rbx, rdi
        lea rsi, [rsp + frame.crect]
        call _app_content_rect

        lea rdi, [rbx + AppState.layout]
        lea rsi, [rsp + frame.crect]
        lea rdx, [rsp + frame.placements]
        mov ecx, abi.MAX_LEAVES_TAB
        call lay.layout_compute_panes
        mov r12d, eax                   // count
        xor r13d, r13d                  // i = 0
    .lp:
        cmp r13d, r12d
        jae .done
        mov eax, r13d
        imul rax, rax, abi.PanePlacement.SIZE
        lea r14, [rsp + frame.placements + rax]

        mov rdi, rbx
        mov esi, [r14 + abi.PanePlacement.pane_id]
        call _app_pane_slot
        test rax, rax
        jz .next
        mov r15, rax                    // PaneSlot*

        lea rdi, [r14 + abi.PanePlacement.rect]
        mov esi, [rbx + AppState.scale]
        call app_pane_dims              // eax = cols, edx = rows
        mov r14d, eax                   // cols
        mov r8d, edx                    // rows (save across call via stack or r14/etc -> wait, let's pack in r14)
        shl r8, 32
        or r14, r8                      // r14 low=cols, high=rows

        lea rdi, [r15 + PaneSlot.scr]
        mov esi, r14d
        mov rdx, r14
        shr rdx, 32
        call scr.screen_resize

        lea rdi, [r15 + PaneSlot.pty]
        mov esi, r14d
        mov rdx, r14
        shr rdx, 32
        call pty.pty_resize

    .next:
        add r13d, 1
        jmp .lp
    .done:
    end
    ret

// app_spawn_pane(rdi=AppState*, esi=cols_u32, edx=rows_u32, rcx=opt_cwd_cstr, r8=opt_cmd_cstr) -> eax=pane_id (or -1)
app_spawn_pane:
    frame save rbx, rbp, r12, r13, r14, r15, locals(cwd_ptr: u64, cmd_ptr: u64), align 16
        mov rbx, rdi
        mov r12d, esi                   // cols
        mov r13d, edx                   // rows
        mov [rsp + frame.cwd_ptr], rcx
        mov [rsp + frame.cmd_ptr], r8

        // Find free PaneSlot
        xor r14d, r14d
    .scan:
        cmp r14d, abi.MAX_PANES
        jae .fail
        mov eax, r14d
        imul rax, rax, PaneSlot.SIZE
        lea r15, [rbx + AppState.panes + rax]
        cmp dword [r15 + PaneSlot.used], 0
        je .found
        add r14d, 1
        jmp .scan

    .found:
        // Init Screen
        lea rdi, [r15 + PaneSlot.scr]
        mov esi, r12d
        mov edx, r13d
        call scr.screen_init
        test rax, rax
        js .fail

        // Init VtParser
        lea rdi, [r15 + PaneSlot.vt]
        call vt.vt_init

        // Spawn PTY
        lea rdi, [r15 + PaneSlot.pty]
        mov esi, r12d
        mov edx, r13d
        mov rcx, [rbx + AppState.envp]
        mov r8, [rsp + frame.cwd_ptr]
        mov r9, [rsp + frame.cmd_ptr]
        call pty.pty_spawn
        test rax, rax
        js .rollback

        mov dword [r15 + PaneSlot.used], 1
        mov eax, r14d
        jmp .done

    .rollback:
        lea rdi, [r15 + PaneSlot.scr]
        call scr.screen_destroy
    .fail:
        mov eax, -1
    .done:
    end
    ret

// app_close_pane(rdi=AppState*, esi=pane_id_i32)
app_close_pane:
    frame save rbx, r12, r13, align 16
        mov rbx, rdi
        mov r12d, esi

        mov rdi, rbx
        mov esi, r12d
        call _app_pane_slot
        test rax, rax
        jz .close_layout
        mov r13, rax

        lea rdi, [r13 + PaneSlot.pty]
        call pty.pty_close
        lea rdi, [r13 + PaneSlot.scr]
        call scr.screen_destroy
        mov dword [r13 + PaneSlot.used], 0

    .close_layout:
        lea rdi, [rbx + AppState.layout]
        mov esi, r12d
        call lay.layout_close_pane
        test eax, eax
        js .check_empty
        jz .stop_app

        mov rdi, rbx
        call app_sync_active_tab_sizes
        mov rdi, rbx
        call _app_sync_window_title
        mov dword [rbx + AppState.full_repaint], 1
        mov dword [rbx + AppState.need_paint], 1
        jmp .done

    .check_empty:
        cmp dword [rbx + AppState.layout + lay.LayoutState.tab_count], 0
        jne .done
    .stop_app:
        mov dword [rbx + AppState.running], 0
    .done:
    end
    ret

// app_close_tab(rdi=AppState*, esi=tab_idx_u32)
app_close_tab:
    frame save rbx, r12, r13, locals(pane_ids: i32[abi.MAX_LEAVES_TAB]), align 16
        mov rbx, rdi
        cmp esi, [rbx + AppState.layout + lay.LayoutState.tab_count]
        jae .done

        // Collect all leaf pane_ids in tabs[tab_idx]
        mov eax, esi
        imul rax, rax, lay.TabState.SIZE
        lea r8, [rbx + AppState.layout + lay.LayoutState.tabs + rax]
        xor r12d, r12d                  // count = 0
        xor ecx, ecx                    // node idx = 0
    .scan:
        cmp ecx, abi.MAX_NODES_PER_TAB
        jae .close_lp_init
        mov edx, ecx
        shl edx, 4
        cmp byte [r8 + lay.TabState.nodes + rdx + lay.SplitNode.used], lay.NODE_LEAF
        jne .scan_next
        cmp r12d, abi.MAX_LEAVES_TAB
        jae .close_lp_init
        mov eax, [r8 + lay.TabState.nodes + rdx + lay.SplitNode.pane_id]
        mov [rsp + frame.pane_ids + r12 * 4], eax
        add r12d, 1
    .scan_next:
        add ecx, 1
        jmp .scan

    .close_lp_init:
        xor r13d, r13d
    .close_lp:
        cmp r13d, r12d
        jae .done
        mov rdi, rbx
        mov esi, [rsp + frame.pane_ids + r13 * 4]
        call app_close_pane
        add r13d, 1
        jmp .close_lp
    .done:
    end
    ret

// _app_active_pane_cwd(rdi=AppState*, rsi=out_buf, rdx=cap) -> rax=out_buf if ok else 0
_app_active_pane_cwd:
    frame save rbx, r12, r13, align 16
        mov rbx, rdi
        mov r12, rsi
        mov r13, rdx

        lea rdi, [rbx + AppState.layout]
        call lay.layout_active_pane
        test eax, eax
        js .none

        mov rdi, rbx
        mov esi, eax
        call _app_pane_slot
        test rax, rax
        jz .none

        lea rdi, [rax + PaneSlot.pty]
        mov rsi, r12
        mov rdx, r13
        call pty.pty_get_cwd
        test rax, rax
        jle .none
        mov rax, r12
        jmp .done
    .none:
        xor eax, eax
    .done:
    end
    ret

// _app_set_repeat_timer(rdi=AppState*, esi=arm_u32)
_app_set_repeat_timer:
    frame save rbx, locals(its: abi.Itimerspec), align 16
        mov rbx, rdi
        mov eax, [rbx + AppState.timerfd]
        test eax, eax
        js .done

        // Zero Itimerspec
        mov qword [rsp + frame.its + abi.Itimerspec.int_sec], 0
        mov qword [rsp + frame.its + abi.Itimerspec.int_nsec], 0
        mov qword [rsp + frame.its + abi.Itimerspec.val_sec], 0
        mov qword [rsp + frame.its + abi.Itimerspec.val_nsec], 0

        test esi, esi
        jz .apply
        mov ecx, [rbx + AppState.rep_rate]
        test ecx, ecx
        jz .apply

        // Initial delay: rep_delay_ms (default 400 if 0)
        mov eax, [rbx + AppState.rep_delay_ms]
        test eax, eax
        jnz .delay_ok
        mov eax, 400
    .delay_ok:
        xor edx, edx
        mov r8d, 1000
        div r8d                         // eax = sec, edx = rem_ms
        mov [rsp + frame.its + abi.Itimerspec.val_sec], rax
        imul rdx, rdx, 1000000
        mov [rsp + frame.its + abi.Itimerspec.val_nsec], rdx

        // Repeat interval: 1_000_000_000 / rep_rate ns
        mov eax, 1000000000
        xor edx, edx
        div ecx                         // eax = interval_ns
        xor edx, edx
        mov r8d, 1000000000
        div r8d                         // eax = sec, edx = nsec
        mov [rsp + frame.its + abi.Itimerspec.int_sec], rax
        mov [rsp + frame.its + abi.Itimerspec.int_nsec], rdx

    .apply:
        mov edi, [rbx + AppState.timerfd]
        xor esi, esi
        lea rdx, [rsp + frame.its]
        xor ecx, ecx
        call linux.sys_timerfd_settime
    .done:
    end
    ret

// _app_stop_repeat(rdi=AppState*)
_app_stop_repeat:
    cmp dword [rdi + AppState.rep_active], 0
    je .done
    mov dword [rdi + AppState.rep_active], 0
    xor esi, esi
    jmp _app_set_repeat_timer
.done:
    ret

// _app_send_key_to_active_pane(rdi=AppState*, esi=evdev_u32, edx=mods_u32, ecx=xkb_sym_u32)
_app_send_key_to_active_pane:
    frame save rbx, r12, r13, r14, r15, locals(key_buf: u8[32]), align 16
        mov rbx, rdi
        mov r12d, esi                   // evdev
        mov r13d, edx                   // mods
        mov r15d, ecx                   // xkb_sym

        cmp dword [rbx + AppState.test_card], 0
        jne .done

        lea rdi, [rbx + AppState.layout]
        call lay.layout_active_pane
        test eax, eax
        js .done

        mov rdi, rbx
        mov esi, eax
        call _app_pane_slot
        test rax, rax
        jz .done
        mov r14, rax                    // PaneSlot*

        // Check DECCKM (application cursor keys)
        xor edx, edx
        test dword [r14 + PaneSlot.scr + scr.Screen.modes], scr.SCREEN_MODE_DECCKM
        setnz dl

        mov edi, r12d
        mov esi, r13d
        lea rcx, [rsp + frame.key_buf]
        mov r8d, r15d
        call keys.keys_encode_xkb
        test eax, eax
        jz .done
        mov r12d, eax                   // byte_count

        // Snap scrollback to live bottom on keystroke
        cmp dword [r14 + PaneSlot.scr + scr.Screen.scroll_offset], 0
        je .write_pty
        mov dword [r14 + PaneSlot.scr + scr.Screen.scroll_offset], 0
        mov dword [r14 + PaneSlot.scr + scr.Screen.full_dirty], 1

    .write_pty:
        lea rdi, [r14 + PaneSlot.pty]
        lea rsi, [rsp + frame.key_buf]
        mov edx, r12d
        call pty.pty_queue_write

        // Keep cursor solid while typing
        mov dword [rbx + AppState.blink_on], 1
        call linux.now_mono_ms
        mov [rbx + AppState.last_blink_ms], rax
        mov dword [rbx + AppState.need_paint], 1
    .done:
    end
    ret

// _app_handle_action(rdi=AppState*, esi=action_u32)
_app_handle_action:
    frame save rbx, r12, r13, locals(crect: abi.Rect, cwd_buf: u8[APP_CWD_CAP]), align 16
        mov rbx, rdi
        mov r12d, esi

        // Alpha & scale shortcuts work even in test_card mode
        cmp r12d, abi.ACT_ALPHA_INC
        je .act_alpha_inc
        cmp r12d, abi.ACT_ALPHA_DEC
        je .act_alpha_dec
        cmp r12d, abi.ACT_SCALE_INC
        je .act_scale_inc
        cmp r12d, abi.ACT_SCALE_DEC
        je .act_scale_dec
        cmp r12d, abi.ACT_SCALE_RESET
        je .act_scale_reset
        cmp r12d, abi.ACT_STYLE_CYCLE
        je .act_style_cycle

        // Other shortcuts only apply in normal terminal mode
        cmp dword [rbx + AppState.test_card], 0
        jne .done

        cmp r12d, abi.ACT_TAB_NEW
        je .act_tab_new
        cmp r12d, abi.ACT_PANE_CLOSE
        je .act_pane_close
        cmp r12d, abi.ACT_SPLIT_RIGHT
        je .act_split_right
        cmp r12d, abi.ACT_SPLIT_DOWN
        je .act_split_down
        cmp r12d, abi.ACT_FOCUS_LEFT
        je .act_focus_left
        cmp r12d, abi.ACT_FOCUS_RIGHT
        je .act_focus_right
        cmp r12d, abi.ACT_FOCUS_UP
        je .act_focus_up
        cmp r12d, abi.ACT_FOCUS_DOWN
        je .act_focus_down
        cmp r12d, abi.ACT_RESIZE_LEFT
        je .act_resize_left
        cmp r12d, abi.ACT_RESIZE_RIGHT
        je .act_resize_right
        cmp r12d, abi.ACT_RESIZE_UP
        je .act_resize_up
        cmp r12d, abi.ACT_RESIZE_DOWN
        je .act_resize_down
        cmp r12d, abi.ACT_PANE_ZOOM
        je .act_pane_zoom
        cmp r12d, abi.ACT_TAB_NEXT
        je .act_tab_next
        cmp r12d, abi.ACT_TAB_PREV
        je .act_tab_prev
        cmp r12d, abi.ACT_SCROLL_UP
        je .act_scroll_up
        cmp r12d, abi.ACT_SCROLL_DOWN
        je .act_scroll_down

        // ACT_TAB_SELECT_BASE .. +8
        mov eax, r12d
        sub eax, abi.ACT_TAB_SELECT_BASE
        cmp eax, 9
        jb .act_tab_select
        jmp .done

    .act_tab_new:
        mov rdi, rbx
        lea rsi, [rsp + frame.cwd_buf]
        mov edx, APP_CWD_CAP
        call _app_active_pane_cwd
        mov r13, rax                    // cwd_ptr or 0

        mov rdi, rbx
        lea rsi, [rsp + frame.crect]
        call _app_content_rect
        lea rdi, [rsp + frame.crect]
        mov esi, [rbx + AppState.scale]
        call app_pane_dims              // eax=cols, edx=rows

        mov rdi, rbx
        mov esi, eax
        // edx already = rows
        mov rcx, r13
        xor r8d, r8d                    // interactive shell
        call app_spawn_pane
        test eax, eax
        js .done
        mov r13d, eax                   // new pane_id

        lea rdi, [rbx + AppState.layout]
        mov esi, r13d
        call lay.layout_add_tab
        test eax, eax
        jns .sync_and_repaint

        // Tabs full -> roll back spawned pane
        mov rdi, rbx
        mov esi, r13d
        call _app_pane_slot
        test rax, rax
        jz .done
        mov r13, rax
        lea rdi, [r13 + PaneSlot.pty]
        call pty.pty_close
        lea rdi, [r13 + PaneSlot.scr]
        call scr.screen_destroy
        mov dword [r13 + PaneSlot.used], 0
        jmp .done

    .act_pane_close:
        lea rdi, [rbx + AppState.layout]
        call lay.layout_active_pane
        test eax, eax
        js .done
        mov rdi, rbx
        mov esi, eax
        call app_close_pane
        jmp .done

    .act_split_right:
        mov r12d, abi.SPLIT_LEFT_RIGHT
        jmp .do_split
    .act_split_down:
        mov r12d, abi.SPLIT_TOP_BOTTOM
    .do_split:
        mov rdi, rbx
        lea rsi, [rsp + frame.cwd_buf]
        mov edx, APP_CWD_CAP
        call _app_active_pane_cwd
        mov rcx, rax

        mov rdi, rbx
        mov esi, 80
        mov edx, 24
        xor r8d, r8d
        call app_spawn_pane
        test eax, eax
        js .done
        mov r13d, eax                   // new pane_id

        lea rdi, [rbx + AppState.layout]
        mov esi, r12d
        mov edx, r13d
        call lay.layout_split_active
        test eax, eax
        jns .sync_and_repaint

        // Split failed -> roll back spawned pane
        mov rdi, rbx
        mov esi, r13d
        call _app_pane_slot
        test rax, rax
        jz .done
        mov r13, rax
        lea rdi, [r13 + PaneSlot.pty]
        call pty.pty_close
        lea rdi, [r13 + PaneSlot.scr]
        call scr.screen_destroy
        mov dword [r13 + PaneSlot.used], 0
        jmp .done

    .act_focus_left:
        mov r12d, abi.DIR_LEFT
        jmp .do_focus
    .act_focus_right:
        mov r12d, abi.DIR_RIGHT
        jmp .do_focus
    .act_focus_up:
        mov r12d, abi.DIR_UP
        jmp .do_focus
    .act_focus_down:
        mov r12d, abi.DIR_DOWN
    .do_focus:
        mov rdi, rbx
        lea rsi, [rsp + frame.crect]
        call _app_content_rect
        lea rdi, [rbx + AppState.layout]
        mov esi, r12d
        lea rdx, [rsp + frame.crect]
        call lay.layout_focus_dir
        mov dword [rbx + AppState.full_repaint], 1
        mov dword [rbx + AppState.need_paint], 1
        jmp .done

    .act_resize_left:
        mov r12d, abi.DIR_LEFT
        jmp .do_resize
    .act_resize_right:
        mov r12d, abi.DIR_RIGHT
        jmp .do_resize
    .act_resize_up:
        mov r12d, abi.DIR_UP
        jmp .do_resize
    .act_resize_down:
        mov r12d, abi.DIR_DOWN
    .do_resize:
        lea rdi, [rbx + AppState.layout]
        mov esi, r12d
        mov edx, APP_RESIZE_STEP
        call lay.layout_resize_active
        jmp .sync_and_repaint

    .act_pane_zoom:
        lea rdi, [rbx + AppState.layout]
        call lay.layout_toggle_zoom
        jmp .sync_and_repaint

    .act_tab_next:
        lea rdi, [rbx + AppState.layout]
        call lay.layout_next_tab
        jmp .sync_and_repaint

    .act_tab_prev:
        lea rdi, [rbx + AppState.layout]
        call lay.layout_prev_tab
        jmp .sync_and_repaint

    .act_tab_select:
        lea rdi, [rbx + AppState.layout]
        mov esi, eax
        call lay.layout_set_active_tab
        test eax, eax
        jnz .done
        jmp .sync_and_repaint

    .act_alpha_inc:
        mov eax, [rbx + AppState.bg_alpha]
        add eax, APP_ALPHA_STEP
        cmp eax, abi.MAX_BG_ALPHA
        jbe .store_alpha
        mov eax, abi.MAX_BG_ALPHA
        jmp .store_alpha
    .act_alpha_dec:
        mov eax, [rbx + AppState.bg_alpha]
        sub eax, APP_ALPHA_STEP
        cmp eax, abi.MIN_BG_ALPHA
        jge .store_alpha
        mov eax, abi.MIN_BG_ALPHA
    .store_alpha:
        mov [rbx + AppState.bg_alpha], eax
        mov dword [rbx + AppState.full_repaint], 1
        mov dword [rbx + AppState.need_paint], 1
        jmp .done

    .act_style_cycle:
        mov eax, [rbx + AppState.ui_style]
        add eax, 1
        cmp eax, abi.STYLE_COUNT
        jb .store_style
        xor eax, eax
    .store_style:
        mov [rbx + AppState.ui_style], eax
        lea rdi, [rbx + AppState.layout]
        mov esi, eax
        call lay.layout_set_style
        mov dword [rbx + AppState.hover_chrome], 0
        mov dword [rbx + AppState.full_repaint], 1
        mov dword [rbx + AppState.need_paint], 1
        jmp .done

    .act_scale_inc:
        mov eax, [rbx + AppState.scale]
        add eax, 1
        cmp eax, 2
        jbe .store_scale
        mov eax, 2
        jmp .store_scale
    .act_scale_dec:
        mov eax, [rbx + AppState.scale]
        sub eax, 1
        cmp eax, 1
        jae .store_scale
        mov eax, 1
        jmp .store_scale
    .act_scale_reset:
        mov eax, 1
    .store_scale:
        cmp eax, [rbx + AppState.scale]
        je .done
        mov [rbx + AppState.scale], eax
        cmp dword [rbx + AppState.test_card], 0
        jne .repaint_only
        jmp .sync_and_repaint

    .act_scroll_up:
        xor r13d, r13d                  // 0 = up
        jmp .do_scroll
    .act_scroll_down:
        mov r13d, 1                     // 1 = down
    .do_scroll:
        lea rdi, [rbx + AppState.layout]
        call lay.layout_active_pane
        test eax, eax
        js .done
        mov rdi, rbx
        mov esi, eax
        call _app_pane_slot
        test rax, rax
        jz .done
        mov ecx, [rax + PaneSlot.scr + scr.Screen.rows]
        shr ecx, 1
        cmp ecx, 1
        jae .step_ok
        mov ecx, 1
    .step_ok:
        test r13d, r13d
        jz .scroll_apply
        neg ecx
    .scroll_apply:
        lea rdi, [rax + PaneSlot.scr]
        mov esi, ecx
        call scr.screen_scroll_view
        mov dword [rbx + AppState.need_paint], 1
        jmp .done

    .sync_and_repaint:
        mov rdi, rbx
        call app_sync_active_tab_sizes
        mov rdi, rbx
        call _app_sync_window_title
    .repaint_only:
        mov dword [rbx + AppState.full_repaint], 1
        mov dword [rbx + AppState.need_paint], 1
    .done:
    end
    ret

// _app_handle_event(rdi=AppState*, rsi=abi.InputEvent*)
_app_handle_event:
    frame save rbx, r12, locals(crect: abi.Rect, hit_id: u32, hit_kind: u32, new_hover: u32), align 16
        mov rbx, rdi
        mov r12, rsi

        mov eax, [r12 + abi.InputEvent.kind]
        cmp eax, abi.EV_CLOSE
        je .ev_close
        cmp eax, abi.EV_EXPOSE
        je .ev_expose
        cmp eax, abi.EV_STATE
        je .ev_state
        cmp eax, abi.EV_FOCUS
        je .ev_focus
        cmp eax, abi.EV_RESIZE
        je .ev_resize
        cmp eax, abi.EV_POINTER_MOTION
        je .ev_motion
        cmp eax, abi.EV_POINTER_BUTTON
        je .ev_button
        cmp eax, abi.EV_POINTER_AXIS
        je .ev_axis
        cmp eax, abi.EV_KEY
        je .ev_key
        jmp .done

    .ev_close:
        mov dword [rbx + AppState.running], 0
        jmp .done

    .ev_expose:
        mov dword [rbx + AppState.full_repaint], 1
        mov dword [rbx + AppState.need_paint], 1
        jmp .done

    .ev_state:
        mov eax, [r12 + abi.InputEvent.flags]
        mov [rbx + AppState.win_state], eax
        xor ecx, ecx
        test eax, abi.WIN_STATE_FOCUSED
        setnz cl
        mov [rbx + AppState.focused], ecx
        mov dword [rbx + AppState.full_repaint], 1
        mov dword [rbx + AppState.need_paint], 1
        jmp .done

    .ev_focus:
        xor eax, eax
        cmp dword [r12 + abi.InputEvent.flags], 0
        setne al
        mov [rbx + AppState.focused], eax
        test eax, eax
        jnz .focus_on
        and dword [rbx + AppState.win_state], ~abi.WIN_STATE_FOCUSED
        mov rdi, rbx
        call _app_stop_repeat
        jmp .focus_common
    .focus_on:
        or dword [rbx + AppState.win_state], abi.WIN_STATE_FOCUSED
    .focus_common:
        mov dword [rbx + AppState.blink_on], 1
        call linux.now_mono_ms
        mov [rbx + AppState.last_blink_ms], rax
        mov dword [rbx + AppState.full_repaint], 1
        mov dword [rbx + AppState.need_paint], 1
        jmp .done

    .ev_resize:
        mov esi, [r12 + abi.InputEvent.a]
        mov edx, [r12 + abi.InputEvent.b]
        test esi, esi
        jle .done
        test edx, edx
        jle .done
        mov rdi, rbx
        call _app_ensure_surface
        test rax, rax
        js .done
        cmp dword [rbx + AppState.test_card], 0
        jne .resize_paint
        mov rdi, rbx
        call app_sync_active_tab_sizes
    .resize_paint:
        mov dword [rbx + AppState.full_repaint], 1
        mov dword [rbx + AppState.need_paint], 1
        jmp .done

    .ev_motion:
        // 1. Compute hover_chrome (traffic lights, hovered tab, '+' button)
        mov dword [rsp + frame.new_hover], 0
        mov dword [rsp + frame.hit_kind], abi.HIT_NONE

        mov ecx, [r12 + abi.InputEvent.a]
        mov edx, [r12 + abi.InputEvent.b]
        test ecx, ecx
        js .mot_cmp_hover
        test edx, edx
        js .mot_cmp_hover
        cmp edx, abi.TABBAR_H
        jge .mot_cmp_hover
        cmp dword [rbx + AppState.test_card], 0
        jne .mot_cmp_hover

        // Traffic-light hover cluster: [10..74] x [6..34] when CSD is active
        test dword [rbx + AppState.win_state], abi.WIN_STATE_CSD
        jz .mot_hit_header
        cmp ecx, 10
        jl .mot_hit_header
        cmp ecx, 74
        jg .mot_hit_header
        cmp edx, 6
        jl .mot_hit_header
        cmp edx, 34
        jg .mot_hit_header
        or dword [rsp + frame.new_hover], paint.PAINT_CHROME_HOVER_TL

    .mot_hit_header:
        mov rdi, rbx
        lea rsi, [rsp + frame.crect]
        call _app_content_rect
        lea rdi, [rbx + AppState.layout]
        mov esi, [r12 + abi.InputEvent.a]
        mov edx, [r12 + abi.InputEvent.b]
        lea rcx, [rsp + frame.crect]
        lea r8, [rsp + frame.hit_id]
        call lay.layout_hit_test
        mov [rsp + frame.hit_kind], eax

        cmp eax, abi.HIT_TAB_ITEM
        je .mot_hov_tab
        cmp eax, abi.HIT_TAB_CLOSE
        je .mot_hov_tab
        cmp eax, abi.HIT_TAB_NEW
        je .mot_hov_new
        jmp .mot_cmp_hover

    .mot_hov_tab:
        mov ecx, [rsp + frame.hit_id]
        add ecx, 1
        shl ecx, paint.PAINT_CHROME_HOVER_TAB_SHIFT
        or [rsp + frame.new_hover], ecx
        jmp .mot_cmp_hover

    .mot_hov_new:
        or dword [rsp + frame.new_hover], paint.PAINT_CHROME_HOVER_NEW

    .mot_cmp_hover:
        mov eax, [rsp + frame.new_hover]
        cmp eax, [rbx + AppState.hover_chrome]
        je .mot_cursor
        mov [rbx + AppState.hover_chrome], eax
        mov dword [rbx + AppState.full_repaint], 1
        mov dword [rbx + AppState.need_paint], 1

    .mot_cursor:
        // 2. Determine desired cursor shape: resize edge -> header bar -> terminal text
        mov edi, [r12 + abi.InputEvent.a]
        mov esi, [r12 + abi.InputEvent.b]
        mov edx, [rbx + AppState.surf + abi.Surface.width]
        mov ecx, [rbx + AppState.surf + abi.Surface.height]
        mov r8d, [rbx + AppState.win_state]
        call lay.layout_hit_resize_edge
        test eax, eax
        jz .mot_not_edge

        cmp eax, abi.EDGE_TOP_LEFT
        je .cur_nwse
        cmp eax, abi.EDGE_BOTTOM_RIGHT
        je .cur_nwse
        cmp eax, abi.EDGE_TOP_RIGHT
        je .cur_nesw
        cmp eax, abi.EDGE_BOTTOM_LEFT
        je .cur_nesw
        cmp eax, abi.EDGE_LEFT
        je .cur_ew
        cmp eax, abi.EDGE_RIGHT
        je .cur_ew
        mov edx, abi.CURSOR_SHAPE_NS
        jmp .mot_apply_cur
    .cur_nwse:
        mov edx, abi.CURSOR_SHAPE_NWSE
        jmp .mot_apply_cur
    .cur_nesw:
        mov edx, abi.CURSOR_SHAPE_NESW
        jmp .mot_apply_cur
    .cur_ew:
        mov edx, abi.CURSOR_SHAPE_EW
        jmp .mot_apply_cur

    .mot_not_edge:
        cmp dword [r12 + abi.InputEvent.b], abi.TABBAR_H
        jge .cur_text
        cmp dword [rbx + AppState.test_card], 0
        jne .cur_default

        // In header bar: reuse hit_kind computed above
        mov eax, [rsp + frame.hit_kind]
        cmp eax, abi.HIT_TAB_ITEM
        je .cur_pointer
        cmp eax, abi.HIT_TAB_CLOSE
        je .cur_pointer
        cmp eax, abi.HIT_TAB_NEW
        je .cur_pointer
        cmp eax, abi.HIT_WIN_CLOSE
        je .cur_tl_ptr
        cmp eax, abi.HIT_WIN_MIN
        je .cur_tl_ptr
        cmp eax, abi.HIT_WIN_MAX
        je .cur_tl_ptr
        jmp .cur_default
    .cur_tl_ptr:
        test dword [rbx + AppState.win_state], abi.WIN_STATE_CSD
        jz .cur_default
    .cur_pointer:
        mov edx, abi.CURSOR_SHAPE_POINTER
        jmp .mot_apply_cur
    .cur_default:
        xor edx, edx                    // abi.CURSOR_SHAPE_DEFAULT == 0
        jmp .mot_apply_cur
    .cur_text:
        mov edx, abi.CURSOR_SHAPE_TEXT

    .mot_apply_cur:
        cmp edx, [rbx + AppState.last_cursor]
        je .done
        mov [rbx + AppState.last_cursor], edx
        lea rdi, [rbx + AppState.disp]
        mov esi, abi.WIN_OP_SET_CURSOR
        call disp.disp_window_op
        jmp .done

    .ev_button:
        cmp dword [rbx + AppState.test_card], 0
        jne .done
        test dword [r12 + abi.InputEvent.flags], abi.EVF_PRESS
        jz .done
        cmp dword [r12 + abi.InputEvent.c], abi.BTN_LEFT
        jne .done

        // First: check outer resize band for native drag-to-resize
        mov edi, [r12 + abi.InputEvent.a]
        mov esi, [r12 + abi.InputEvent.b]
        mov edx, [rbx + AppState.surf + abi.Surface.width]
        mov ecx, [rbx + AppState.surf + abi.Surface.height]
        mov r8d, [rbx + AppState.win_state]
        call lay.layout_hit_resize_edge
        test eax, eax
        jz .btn_hit_layout
        lea rdi, [rbx + AppState.disp]
        mov esi, abi.WIN_OP_START_RESIZE
        mov edx, eax
        call disp.disp_window_op
        jmp .done

    .btn_hit_layout:
        mov rdi, rbx
        lea rsi, [rsp + frame.crect]
        call _app_content_rect

        lea rdi, [rbx + AppState.layout]
        mov esi, [r12 + abi.InputEvent.a]
        mov edx, [r12 + abi.InputEvent.b]
        lea rcx, [rsp + frame.crect]
        lea r8, [rsp + frame.hit_id]
        call lay.layout_hit_test

        cmp eax, abi.HIT_WIN_CLOSE
        je .hit_win_close
        cmp eax, abi.HIT_WIN_MIN
        je .hit_win_min
        cmp eax, abi.HIT_WIN_MAX
        je .hit_win_max
        cmp eax, abi.HIT_TITLE_DRAG
        je .hit_title_drag
        cmp eax, abi.HIT_TAB_NEW
        je .hit_tab_new
        cmp eax, abi.HIT_TAB_ITEM
        je .hit_tab_item
        cmp eax, abi.HIT_TAB_CLOSE
        je .hit_tab_close
        cmp eax, abi.HIT_PANE
        je .hit_pane
        jmp .done

    .hit_win_close:
        test dword [rbx + AppState.win_state], abi.WIN_STATE_CSD
        jz .done
        mov dword [rbx + AppState.running], 0
        jmp .done

    .hit_win_min:
        test dword [rbx + AppState.win_state], abi.WIN_STATE_CSD
        jz .done
        lea rdi, [rbx + AppState.disp]
        mov esi, abi.WIN_OP_MINIMIZE
        xor edx, edx
        call disp.disp_window_op
        jmp .done

    .hit_win_max:
        test dword [rbx + AppState.win_state], abi.WIN_STATE_CSD
        jz .done
        lea rdi, [rbx + AppState.disp]
        mov esi, abi.WIN_OP_TOGGLE_MAX
        xor edx, edx
        call disp.disp_window_op
        jmp .done

    .hit_title_drag:
        call linux.now_mono_ms
        mov rcx, [rbx + AppState.last_title_click_ms]
        test rcx, rcx
        jz .title_single
        mov rdx, rax
        sub rdx, rcx
        cmp rdx, 350
        ja .title_single
        mov qword [rbx + AppState.last_title_click_ms], 0
        lea rdi, [rbx + AppState.disp]
        mov esi, abi.WIN_OP_TOGGLE_MAX
        xor edx, edx
        call disp.disp_window_op
        jmp .done
    .title_single:
        mov [rbx + AppState.last_title_click_ms], rax
        lea rdi, [rbx + AppState.disp]
        mov esi, abi.WIN_OP_START_MOVE
        xor edx, edx
        call disp.disp_window_op
        jmp .done

    .hit_tab_new:
        mov rdi, rbx
        mov esi, abi.ACT_TAB_NEW
        call _app_handle_action
        jmp .done

    .hit_tab_item:
        lea rdi, [rbx + AppState.layout]
        mov esi, [rsp + frame.hit_id]
        call lay.layout_set_active_tab
        test eax, eax
        jnz .done
        mov rdi, rbx
        call app_sync_active_tab_sizes
        mov rdi, rbx
        call _app_sync_window_title
        mov dword [rbx + AppState.full_repaint], 1
        mov dword [rbx + AppState.need_paint], 1
        jmp .done

    .hit_tab_close:
        mov rdi, rbx
        mov esi, [rsp + frame.hit_id]
        call app_close_tab
        jmp .done

    .hit_pane:
        lea rdi, [rbx + AppState.layout]
        mov esi, [rsp + frame.hit_id]
        call lay.layout_set_active_pane
        test eax, eax
        jnz .done
        mov rdi, rbx
        call _app_sync_window_title
        mov dword [rbx + AppState.full_repaint], 1
        mov dword [rbx + AppState.need_paint], 1
        jmp .done

    .ev_axis:
        cmp dword [rbx + AppState.test_card], 0
        jne .done
        mov ecx, [r12 + abi.InputEvent.a]
        test ecx, ecx
        jz .done
        lea rdi, [rbx + AppState.layout]
        call lay.layout_active_pane
        test eax, eax
        js .done
        mov rdi, rbx
        mov esi, eax
        call _app_pane_slot
        test rax, rax
        jz .done
        mov esi, APP_SCROLL_LINES
        cmp dword [r12 + abi.InputEvent.a], 0
        jl .axis_apply
        mov esi, -APP_SCROLL_LINES
    .axis_apply:
        lea rdi, [rax + PaneSlot.scr]
        call scr.screen_scroll_view
        mov dword [rbx + AppState.need_paint], 1
        jmp .done

    .ev_key:
        test dword [r12 + abi.InputEvent.flags], abi.EVF_RELEASE
        jz .key_press_or_rep
        cmp dword [rbx + AppState.rep_active], 0
        je .done
        mov eax, [r12 + abi.InputEvent.a]
        cmp eax, [rbx + AppState.rep_key]
        jne .done
        mov rdi, rbx
        call _app_stop_repeat
        jmp .done

    .key_press_or_rep:
        mov edi, [r12 + abi.InputEvent.a]
        mov esi, [r12 + abi.InputEvent.b]
        call keys.keys_lookup_action
        test eax, eax
        jz .key_to_pty

        // Shortcut action: stop any active repeat timer on fresh press
        mov r12d, eax
        mov rdi, rbx
        call _app_stop_repeat
        mov rdi, rbx
        mov esi, r12d
        call _app_handle_action
        jmp .done

    .key_to_pty:
        mov rdi, rbx
        mov esi, [r12 + abi.InputEvent.a]
        mov edx, [r12 + abi.InputEvent.b]
        mov ecx, [r12 + abi.InputEvent.c]
        call _app_send_key_to_active_pane

        // Arm Wayland repeat timer on fresh press (X11 returns rep_rate=0)
        mov eax, [r12 + abi.InputEvent.flags]
        test eax, abi.EVF_PRESS
        jz .done
        test eax, abi.EVF_REPEAT
        jnz .done

        lea rdi, [rbx + AppState.disp]
        lea rsi, [rbx + AppState.rep_rate]
        lea rdx, [rbx + AppState.rep_delay_ms]
        call disp.disp_repeat_info

        cmp dword [rbx + AppState.rep_rate], 0
        je .done
        mov eax, [r12 + abi.InputEvent.a]
        mov [rbx + AppState.rep_key], eax
        mov eax, [r12 + abi.InputEvent.b]
        mov [rbx + AppState.rep_mods], eax
        mov eax, [r12 + abi.InputEvent.c]
        mov [rbx + AppState.rep_sym], eax
        mov dword [rbx + AppState.rep_active], 1
        mov rdi, rbx
        mov esi, 1
        call _app_set_repeat_timer

    .done:
    end
    ret

// _app_drain_pane(rdi=AppState*, esi=pane_id_i32) -> eax=1 if closed/EOF else 0
_app_drain_pane:
    frame save rbx, rbp, r12, r13, r14, r15, align 16
        mov rbx, rdi                    // AppState*
        mov r12d, esi                   // pane_id

        call _app_pane_slot
        test rax, rax
        jz .ret_zero
        mov r13, rax                    // PaneSlot*

        mov r14d, APP_PTY_BUDGET        // remaining byte budget
        xor r15d, r15d                  // closed = 0
        xor ebp, ebp                    // got_any = 0

    .lp:
        test r14d, r14d
        jz .finish

        mov edx, r14d
        cmp edx, APP_READ_BUF_CAP
        jbe .chunk_ok
        mov edx, APP_READ_BUF_CAP
    .chunk_ok:
        lea rdi, [r13 + PaneSlot.pty]
        lea rsi, [rbx + AppState.read_buf]
        call pty.pty_read
        test rax, rax
        jg .got_bytes
        jz .eof
        cmp rax, -abi.EAGAIN
        je .finish
        cmp rax, -abi.EINTR
        je .finish
        // -EIO or other fatal read error -> peer closed
    .eof:
        mov r15d, 1
        jmp .finish

    .got_bytes:
        mov ebp, 1
        sub r14d, eax
        mov rcx, rax                    // len

        // Feed VT parser
        lea rdi, [r13 + PaneSlot.vt]
        lea rsi, [r13 + PaneSlot.scr]
        lea rdx, [rbx + AppState.read_buf]
        call vt.vt_feed

        // Flush any terminal replies (CPR/DA1/DSR) back to PTY
        mov edx, [r13 + PaneSlot.scr + scr.Screen.reply_len]
        test edx, edx
        jz .check_title
        mov dword [r13 + PaneSlot.scr + scr.Screen.reply_len], 0
        lea rdi, [r13 + PaneSlot.pty]
        lea rsi, [r13 + PaneSlot.scr + scr.Screen.reply_buf]
        call pty.pty_queue_write

    .check_title:
        cmp dword [r13 + PaneSlot.scr + scr.Screen.title_dirty], 0
        je .lp
        mov dword [r13 + PaneSlot.scr + scr.Screen.title_dirty], 0

        // Find owning tab for pane_id (r12d) and update its title
        mov r8d, [rbx + AppState.layout + lay.LayoutState.tab_count]
        xor r9d, r9d
    .t_lp:
        cmp r9d, r8d
        jae .check_win_title
        mov eax, r9d
        imul rax, rax, lay.TabState.SIZE
        lea r10, [rbx + AppState.layout + lay.LayoutState.tabs + rax]
        xor r11d, r11d
    .n_lp:
        cmp r11d, abi.MAX_NODES_PER_TAB
        jae .t_next
        mov eax, r11d
        shl eax, 4
        cmp byte [r10 + lay.TabState.nodes + rax + lay.SplitNode.used], lay.NODE_LEAF
        jne .n_next
        cmp [r10 + lay.TabState.nodes + rax + lay.SplitNode.pane_id], r12d
        je .t_hit
    .n_next:
        add r11d, 1
        jmp .n_lp
    .t_next:
        add r9d, 1
        jmp .t_lp

    .t_hit:
        lea rdi, [rbx + AppState.layout]
        mov esi, r9d
        lea rdx, [r13 + PaneSlot.scr + scr.Screen.title]
        mov ecx, [r13 + PaneSlot.scr + scr.Screen.title_len]
        call lay.layout_set_tab_title

    .check_win_title:
        lea rdi, [rbx + AppState.layout]
        call lay.layout_active_pane
        cmp eax, r12d
        jne .lp
        lea rdi, [rbx + AppState.disp]
        lea rsi, [r13 + PaneSlot.scr + scr.Screen.title]
        call disp.disp_set_title
        jmp .lp

    .finish:
        test ebp, ebp
        jz .ret_closed
        mov dword [rbx + AppState.need_paint], 1
    .ret_closed:
        mov eax, r15d
        jmp .done
    .ret_zero:
        xor eax, eax
    .done:
    end
    ret

// _app_reap_children(rdi=AppState*)
_app_reap_children:
    frame save rbx, r12, r13, locals(siginfo: u8[128], wstatus: i32), align 16
        mov rbx, rdi

        // Drain signalfd
        mov eax, [rbx + AppState.sigfd]
        test eax, eax
        js .wait_lp
    .drain_sfd:
        mov edi, [rbx + AppState.sigfd]
        lea rsi, [rsp + frame.siginfo]
        mov edx, 128
        call linux.sys_read
        test rax, rax
        jg .drain_sfd

    .wait_lp:
        mov rdi, -1
        lea rsi, [rsp + frame.wstatus]
        mov edx, abi.WNOHANG
        xor ecx, ecx
        call linux.sys_wait4
        test rax, rax
        jle .done
        mov r12d, eax                   // exited child_pid

        // Find matching active PaneSlot
        xor r13d, r13d
    .find_pane:
        cmp r13d, abi.MAX_PANES
        jae .wait_lp
        mov eax, r13d
        imul rax, rax, PaneSlot.SIZE
        lea r8, [rbx + AppState.panes + rax]
        cmp dword [r8 + PaneSlot.used], 0
        je .next_pane
        cmp [r8 + PaneSlot.pty + pty.Pty.child_pid], r12d
        je .matched_pane
    .next_pane:
        add r13d, 1
        jmp .find_pane

    .matched_pane:
        mov dword [r8 + PaneSlot.pty + pty.Pty.alive], 0
        mov eax, [rsp + frame.wstatus]
        mov [r8 + PaneSlot.pty + pty.Pty.exit_status], eax

        // Drain any trailing bytes before closing pane
        mov rdi, rbx
        mov esi, r13d
        call _app_drain_pane

        mov rdi, rbx
        mov esi, r13d
        call app_close_pane
        jmp .wait_lp

    .done:
    end
    ret

// _app_paint_and_present(rdi=AppState*)
_app_paint_and_present:
    frame save rbx, r12, r13, r14, r15, locals(crect: abi.Rect, placements: abi.PanePlacement[abi.MAX_LEAVES_TAB], dividers: abi.Rect[abi.MAX_NODES_PER_TAB]), align 16
        mov rbx, rdi
        cmp qword [rbx + AppState.surf + abi.Surface.pixels], 0
        je .done

        cmp dword [rbx + AppState.test_card], 0
        je .paint_normal

        lea rdi, [rbx + AppState.surf]
        mov esi, [rbx + AppState.bg_alpha]
        call paint.paint_test_card
        jmp .present

    .paint_normal:
        // 1. Unified CSD Header + Tab Bar
        xor ecx, ecx
        cmp dword [rbx + AppState.focused], 0
        je .hc_csd
        or ecx, paint.PAINT_CHROME_FOCUSED
    .hc_csd:
        test dword [rbx + AppState.win_state], abi.WIN_STATE_CSD
        jz .hc_hov
        or ecx, paint.PAINT_CHROME_CSD
    .hc_hov:
        or ecx, dword [rbx + AppState.hover_chrome]
        mov eax, [rbx + AppState.ui_style]
        shl eax, paint.PAINT_CHROME_STYLE_SHIFT
        or ecx, eax
        cmp dword [rbx + AppState.has_blur], 0
        jne .hc_frost
        cmp dword [rbx + AppState.bg_alpha], 215
        ja .hc_call
    .hc_frost:
        or ecx, paint.PAINT_CHROME_FROST
    .hc_call:
        lea rdi, [rbx + AppState.surf]
        lea rsi, [rbx + AppState.layout]
        mov edx, [rbx + AppState.bg_alpha]
        call paint.paint_header_bar

        // 2. Content rect, panes & dividers
        mov rdi, rbx
        lea rsi, [rsp + frame.crect]
        call _app_content_rect

        lea rdi, [rbx + AppState.layout]
        lea rsi, [rsp + frame.crect]
        lea rdx, [rsp + frame.placements]
        mov ecx, abi.MAX_LEAVES_TAB
        call lay.layout_compute_panes
        mov r12d, eax                   // pane_count

        lea rdi, [rbx + AppState.layout]
        lea rsi, [rsp + frame.crect]
        lea rdx, [rsp + frame.dividers]
        mov ecx, abi.MAX_NODES_PER_TAB
        call lay.layout_compute_dividers

        lea rdi, [rbx + AppState.surf]
        lea rsi, [rsp + frame.dividers]
        mov edx, eax
        call paint.paint_dividers

        // 3. Paint each visible pane
        xor r13d, r13d
    .pane_lp:
        cmp r13d, r12d
        jae .paint_frame
        mov eax, r13d
        imul rax, rax, abi.PanePlacement.SIZE
        lea r14, [rsp + frame.placements + rax]

        mov rdi, rbx
        mov esi, [r14 + abi.PanePlacement.pane_id]
        call _app_pane_slot
        test rax, rax
        jz .pane_next
        mov r15, rax

        xor r8d, r8d
        cmp dword [r14 + abi.PanePlacement.is_active], 0
        je .f_foc
        or r8d, paint.PAINT_FLAG_ACTIVE_PANE
    .f_foc:
        cmp dword [rbx + AppState.focused], 0
        je .f_blk
        or r8d, paint.PAINT_FLAG_WIN_FOCUSED
    .f_blk:
        cmp dword [rbx + AppState.blink_on], 0
        je .f_mp
        or r8d, paint.PAINT_FLAG_CURSOR_BLINK
    .f_mp:
        cmp r12d, 1
        jbe .f_full
        or r8d, paint.PAINT_FLAG_MULTI_PANE
    .f_full:
        cmp dword [rbx + AppState.full_repaint], 0
        je .f_style
        or r8d, paint.PAINT_FLAG_FORCE_FULL
    .f_style:
        mov eax, [rbx + AppState.ui_style]
        shl eax, paint.PAINT_FLAG_STYLE_SHIFT
        or r8d, eax

    .do_paint:
        // Ensure previous and current cursor rows are always marked dirty (prevents ghost cursors)
        mov eax, [r15 + PaneSlot.last_cur_row]
        mov ecx, [r15 + PaneSlot.scr + scr.Screen.cur_row]
        cmp eax, ecx
        je .same_cur_row
        cmp eax, abi.MAX_ROWS
        jae .mark_new_cur
        mov byte [r15 + PaneSlot.scr + scr.Screen.dirty_rows + rax], 1
    .mark_new_cur:
        cmp ecx, abi.MAX_ROWS
        jae .store_cur_row
        mov byte [r15 + PaneSlot.scr + scr.Screen.dirty_rows + rcx], 1
    .store_cur_row:
        mov [r15 + PaneSlot.last_cur_row], ecx
    .same_cur_row:

        lea rdi, [rbx + AppState.surf]
        lea rsi, [r15 + PaneSlot.scr]
        lea rdx, [r14 + abi.PanePlacement.rect]
        mov ecx, [rbx + AppState.bg_alpha]
        mov r9d, [rbx + AppState.scale]
        call paint.paint_pane

        lea rdi, [r15 + PaneSlot.scr]
        call scr.screen_clear_dirty

    .pane_next:
        add r13d, 1
        jmp .pane_lp

    .paint_frame:
        // 4. Rounded corners + frosted-glass specular rim (2px bevel when frosted)
        lea rdi, [rbx + AppState.surf]
        mov esi, [rbx + AppState.bg_alpha]
        mov edx, [rbx + AppState.win_state]
        mov ecx, [rbx + AppState.disp + disp.Display.has_alpha]
        mov eax, [rbx + AppState.ui_style]
        shl eax, paint.PAINT_FRAME_STYLE_SHIFT
        or ecx, eax
        cmp dword [rbx + AppState.has_blur], 0
        jne .pf_frost
        cmp dword [rbx + AppState.bg_alpha], 215
        ja .pf_call
    .pf_frost:
        or ecx, paint.PAINT_FRAME_FROST
    .pf_call:
        call paint.paint_window_frame

    .present:
        // is_opaque = 0 whenever bg_alpha < 255 OR rounded corners are active
        xor ecx, ecx
        cmp dword [rbx + AppState.bg_alpha], 255
        jb .do_present
        cmp dword [rbx + AppState.disp + disp.Display.has_alpha], 0
        je .is_opaque
        mov eax, [rbx + AppState.win_state]
        test eax, abi.WIN_STATE_CSD
        jz .is_opaque
        test eax, abi.WIN_STATE_TILED | abi.WIN_STATE_MAXIMIZED | abi.WIN_STATE_FULLSCREEN
        jz .do_present
    .is_opaque:
        mov ecx, 1
    .do_present:
        lea rdi, [rbx + AppState.disp]
        lea rsi, [rbx + AppState.surf]
        xor edx, edx
        call disp.disp_present

        mov dword [rbx + AppState.need_paint], 0
        mov dword [rbx + AppState.full_repaint], 0
    .done:
    end
    ret

// app_run(rdi=AppConfig*, rsi=envp) -> eax=exit_code
app_run:
    frame save rbx, rbp, r12, r13, r14, r15, locals(sa: abi.KernelSigAction, sigmask: u64, opts: abi.DisplayOpts, crect: abi.Rect, ev: abi.InputEvent, texp: u64, pfds: abi.PollFd[APP_POLL_CAP], pfd_pane: i32[APP_POLL_CAP], exit_code: u32, nfds: u32, sig_slot: i32, tmr_slot: i32, pane_start: u32), align 16
        mov r12, rdi                    // AppConfig*
        mov r13, rsi                    // envp
        mov dword [rsp + frame.exit_code], 1

        // Allocate AppState via anonymous mmap (zero-initialized by kernel)
        mov edi, AppState.SIZE
        call linux.sys_mmap_anon
        test rax, rax
        js .ret_code
        mov rbx, rax                    // AppState*

        // Initialize scalar fields
        mov dword [rbx + AppState.sigfd], -1
        mov dword [rbx + AppState.timerfd], -1
        mov dword [rbx + AppState.last_cursor], 0xFFFFFFFF
        mov [rbx + AppState.envp], r13
        mov rax, [r12 + AppConfig.opt_cmd]
        mov [rbx + AppState.opt_cmd], rax

        mov eax, [r12 + AppConfig.bg_alpha]
        cmp eax, abi.ALPHA_AUTO
        je .alpha_store_raw
        cmp eax, 255
        jbe .alpha_store_raw
        mov eax, 255
    .alpha_store_raw:
        mov [rbx + AppState.bg_alpha], eax

        mov eax, [r12 + AppConfig.scale]
        cmp eax, 1
        jae .sc_lo
        mov eax, 1
    .sc_lo:
        cmp eax, 2
        jbe .sc_hi
        mov eax, 2
    .sc_hi:
        mov [rbx + AppState.scale], eax

        mov eax, [r12 + AppConfig.test_card]
        mov [rbx + AppState.test_card], eax
        mov eax, [r12 + AppConfig.ui_style]
        cmp eax, abi.STYLE_COUNT
        jb .st_ok
        xor eax, eax
    .st_ok:
        mov [rbx + AppState.ui_style], eax
        mov dword [rbx + AppState.focused], 1
        mov dword [rbx + AppState.blink_on], 1
        mov dword [rbx + AppState.need_paint], 1
        mov dword [rbx + AppState.full_repaint], 1
        mov dword [rbx + AppState.running], 1

        // 0. Discover and load system default monospace font (or --font override)
        lea rdi, [rbx + AppState.font_atlas]
        mov rsi, r13
        mov rdx, [r12 + AppConfig.opt_font]
        call sysfont.sysfont_discover_and_load
        lea rax, [rbx + AppState.font_atlas]
        mov [rbx + AppState.surf + abi.Surface.font_atlas], rax

        // 1. Ignore SIGPIPE
        lea rdi, [rsp + frame.sa]
        mov esi, abi.KernelSigAction.SIZE
        call linux.mem_zero
        mov qword [rsp + frame.sa + abi.KernelSigAction.sa_handler], abi.SIG_IGN
        mov edi, abi.SIGPIPE
        lea rsi, [rsp + frame.sa]
        xor edx, edx
        mov ecx, 8
        call linux.sys_rt_sigaction

        // 2. Block SIGCHLD and create signalfd4
        mov qword [rsp + frame.sigmask], 1 << (abi.SIGCHLD - 1)
        xor edi, edi                    // abi.SIG_BLOCK == 0
        lea rsi, [rsp + frame.sigmask]
        xor edx, edx
        mov ecx, 8
        call linux.sys_rt_sigprocmask

        mov rdi, -1
        lea rsi, [rsp + frame.sigmask]
        mov edx, 8
        mov ecx, abi.SFD_NONBLOCK | abi.SFD_CLOEXEC
        call linux.sys_signalfd4
        test rax, rax
        js .no_sigfd
        mov [rbx + AppState.sigfd], eax
    .no_sigfd:

        // 3. Create timerfd for Wayland key repeat
        mov edi, abi.CLOCK_MONOTONIC
        mov esi, abi.TFD_NONBLOCK | abi.TFD_CLOEXEC
        call linux.sys_timerfd_create
        test rax, rax
        js .no_timerfd
        mov [rbx + AppState.timerfd], eax
    .no_timerfd:

        // 4. Open Display
        mov eax, [r12 + AppConfig.backend_mode]
        mov [rsp + frame.opts + abi.DisplayOpts.backend_mode], eax
        mov eax, [r12 + AppConfig.width]
        mov [rsp + frame.opts + abi.DisplayOpts.width], eax
        mov eax, [r12 + AppConfig.height]
        mov [rsp + frame.opts + abi.DisplayOpts.height], eax
        mov eax, [rbx + AppState.bg_alpha]
        mov [rsp + frame.opts + abi.DisplayOpts.bg_alpha], eax
        lea rax, [str_rotom_title]
        mov [rsp + frame.opts + abi.DisplayOpts.title_cstr], rax
        mov [rsp + frame.opts + abi.DisplayOpts.app_id_cstr], rax

        lea rdi, [rbx + AppState.disp]
        mov rsi, r13
        lea rdx, [rsp + frame.opts]
        call disp.disp_open
        test rax, rax
        js .cleanup

        // Query initial window state (CSD, tiled/maximized, focus) & compositor blur capability
        lea rdi, [rbx + AppState.disp]
        call disp.disp_win_state
        mov [rbx + AppState.win_state], eax

        lea rdi, [rbx + AppState.disp]
        call disp.disp_has_blur
        mov [rbx + AppState.has_blur], eax

        // Resolve ALPHA_AUTO: heavy frost (186) when compositor blurs, crisp opaque (244) when not
        cmp dword [rbx + AppState.bg_alpha], abi.ALPHA_AUTO
        jne .alpha_resolved
        test eax, eax
        jnz .alpha_use_frost
        cmp dword [rbx + AppState.disp + disp.Display.has_alpha], 0
        je .alpha_use_solid
        mov dword [rbx + AppState.bg_alpha], abi.OPAQUE_BG_ALPHA
        jmp .alpha_resolved
    .alpha_use_solid:
        mov dword [rbx + AppState.bg_alpha], 255
        jmp .alpha_resolved
    .alpha_use_frost:
        mov dword [rbx + AppState.bg_alpha], abi.FROST_BG_ALPHA
    .alpha_resolved:

        // Query initial key repeat info
        lea rdi, [rbx + AppState.disp]
        lea rsi, [rbx + AppState.rep_rate]
        lea rdx, [rbx + AppState.rep_delay_ms]
        call disp.disp_repeat_info

        // 5. Allocate canonical Surface
        mov rdi, rbx
        mov esi, [rbx + AppState.disp + disp.Display.width]
        mov edx, [rbx + AppState.disp + disp.Display.height]
        call _app_ensure_surface
        test rax, rax
        js .cleanup

        // 6. Initialize Layout & spawn initial shell/command pane (unless --test-card)
        lea rdi, [rbx + AppState.layout]
        call lay.layout_init
        lea rdi, [rbx + AppState.layout]
        mov esi, [rbx + AppState.ui_style]
        call lay.layout_set_style

        cmp dword [rbx + AppState.test_card], 0
        jne .init_done

        mov rdi, rbx
        lea rsi, [rsp + frame.crect]
        call _app_content_rect
        lea rdi, [rsp + frame.crect]
        mov esi, [rbx + AppState.scale]
        call app_pane_dims              // eax=cols, edx=rows

        mov rdi, rbx
        mov esi, eax
        xor ecx, ecx                    // inherit current cwd
        mov r8, [rbx + AppState.opt_cmd]
        call app_spawn_pane
        test eax, eax
        js .cleanup

        lea rdi, [rbx + AppState.layout]
        mov esi, eax
        call lay.layout_add_tab
        test eax, eax
        js .cleanup

    .init_done:
        mov dword [rsp + frame.exit_code], 0
        call linux.now_mono_ms
        mov [rbx + AppState.last_blink_ms], rax

        // Initial paint & present
        mov rdi, rbx
        call _app_paint_and_present

        // ====================================================================
        // Unified Main poll() Event Loop
        // ====================================================================
    .main_lp:
        cmp dword [rbx + AppState.running], 0
        je .cleanup

        // Build PollFd array: [0]=disp_fd, optional sigfd, optional timerfd, active panes (round-robin)
        xor r14d, r14d                  // nfds = 0
        mov dword [rsp + frame.sig_slot], -1
        mov dword [rsp + frame.tmr_slot], -1

        lea rdi, [rbx + AppState.disp]
        call disp.disp_fd
        test eax, eax
        js .cleanup
        mov [rsp + frame.pfds + abi.PollFd.fd], eax
        mov word [rsp + frame.pfds + abi.PollFd.events], abi.POLLIN
        mov word [rsp + frame.pfds + abi.PollFd.revents], 0
        mov dword [rsp + frame.pfd_pane], -1
        mov r14d, 1

        mov eax, [rbx + AppState.sigfd]
        test eax, eax
        js .add_tmr
        mov [rsp + frame.sig_slot], r14d
        mov [rsp + frame.pfds + r14 * 8 + abi.PollFd.fd], eax
        mov word [rsp + frame.pfds + r14 * 8 + abi.PollFd.events], abi.POLLIN
        mov word [rsp + frame.pfds + r14 * 8 + abi.PollFd.revents], 0
        mov dword [rsp + frame.pfd_pane + r14 * 4], -1
        add r14d, 1

    .add_tmr:
        mov eax, [rbx + AppState.timerfd]
        test eax, eax
        js .add_panes
        mov [rsp + frame.tmr_slot], r14d
        mov [rsp + frame.pfds + r14 * 8 + abi.PollFd.fd], eax
        mov word [rsp + frame.pfds + r14 * 8 + abi.PollFd.events], abi.POLLIN
        mov word [rsp + frame.pfds + r14 * 8 + abi.PollFd.revents], 0
        mov dword [rsp + frame.pfd_pane + r14 * 4], -1
        add r14d, 1

    .add_panes:
        mov [rsp + frame.pane_start], r14d
        xor r15d, r15d                  // k = 0..MAX_PANES-1
    .pfd_pane_lp:
        cmp r15d, abi.MAX_PANES
        jae .do_poll
        mov ebp, [rbx + AppState.rr_cursor]
        add ebp, r15d
        and ebp, abi.MAX_PANES - 1      // pane_id
        mov eax, ebp
        imul rax, rax, PaneSlot.SIZE
        lea r8, [rbx + AppState.panes + rax]
        cmp dword [r8 + PaneSlot.used], 0
        je .pfd_pane_next
        mov eax, [r8 + PaneSlot.pty + pty.Pty.master_fd]
        test eax, eax
        js .pfd_pane_next

        mov cx, abi.POLLIN
        cmp dword [r8 + PaneSlot.pty + pty.Pty.tx_len], 0
        je .store_pfd
        or cx, abi.POLLOUT
    .store_pfd:
        mov [rsp + frame.pfds + r14 * 8 + abi.PollFd.fd], eax
        mov [rsp + frame.pfds + r14 * 8 + abi.PollFd.events], cx
        mov word [rsp + frame.pfds + r14 * 8 + abi.PollFd.revents], 0
        mov [rsp + frame.pfd_pane + r14 * 4], ebp
        add r14d, 1
    .pfd_pane_next:
        add r15d, 1
        jmp .pfd_pane_lp

    .do_poll:
        mov [rsp + frame.nfds], r14d

        // Timeout: 0 if need_paint, else 550ms if focused && !test_card, else -1
        xor edx, edx
        cmp dword [rbx + AppState.need_paint], 0
        jne .call_poll
        mov edx, -1
        cmp dword [rbx + AppState.focused], 0
        je .call_poll
        cmp dword [rbx + AppState.test_card], 0
        jne .call_poll
        mov edx, APP_BLINK_MS

    .call_poll:
        lea rdi, [rsp + frame.pfds]
        mov esi, r14d
        call linux.sys_poll
        test rax, rax
        jns .poll_ok
        cmp rax, -abi.EINTR
        je .main_lp
        jmp .cleanup

    .poll_ok:
        // 1. Display events
        movzx eax, word [rsp + frame.pfds + abi.PollFd.revents]
        test eax, abi.POLLERR | abi.POLLHUP | abi.POLLNVAL
        jnz .disp_dead
        test eax, abi.POLLIN
        jz .drain_disp_evs
        lea rdi, [rbx + AppState.disp]
        call disp.disp_pump
        test rax, rax
        jns .drain_disp_evs
    .disp_dead:
        mov dword [rbx + AppState.running], 0
        jmp .cleanup

    .drain_disp_evs:
        cmp dword [rbx + AppState.running], 0
        je .cleanup
        lea rdi, [rbx + AppState.disp]
        lea rsi, [rsp + frame.ev]
        call disp.disp_next_event
        test eax, eax
        jz .check_sigfd
        mov rdi, rbx
        lea rsi, [rsp + frame.ev]
        call _app_handle_event
        jmp .drain_disp_evs

    .check_sigfd:
        mov eax, [rsp + frame.sig_slot]
        test eax, eax
        js .check_timerfd
        movzx ecx, word [rsp + frame.pfds + rax * 8 + abi.PollFd.revents]
        test ecx, abi.POLLIN
        jz .check_timerfd
        mov rdi, rbx
        call _app_reap_children

    .check_timerfd:
        cmp dword [rbx + AppState.running], 0
        je .cleanup
        mov eax, [rsp + frame.tmr_slot]
        test eax, eax
        js .check_panes
        movzx ecx, word [rsp + frame.pfds + rax * 8 + abi.PollFd.revents]
        test ecx, abi.POLLIN
        jz .check_panes
        mov edi, [rbx + AppState.timerfd]
        lea rsi, [rsp + frame.texp]
        mov edx, 8
        call linux.sys_read
        cmp dword [rbx + AppState.rep_active], 0
        je .check_panes
        cmp dword [rbx + AppState.focused], 0
        je .check_panes
        mov rdi, rbx
        mov esi, [rbx + AppState.rep_key]
        mov edx, [rbx + AppState.rep_mods]
        mov ecx, [rbx + AppState.rep_sym]
        call _app_send_key_to_active_pane

    .check_panes:
        mov r14d, [rsp + frame.pane_start]
        mov r15d, [rsp + frame.nfds]
    .chk_pane_lp:
        cmp r14d, r15d
        jae .after_panes
        cmp dword [rbx + AppState.running], 0
        je .cleanup
        movzx ebp, word [rsp + frame.pfds + r14 * 8 + abi.PollFd.revents]
        test ebp, ebp
        jz .chk_pane_next

        mov r12d, [rsp + frame.pfd_pane + r14 * 4]
        mov rdi, rbx
        mov esi, r12d
        call _app_pane_slot
        test rax, rax
        jz .chk_pane_next
        mov r13, rax                    // PaneSlot*

        // Flush pending TX bytes on POLLOUT
        test ebp, abi.POLLOUT
        jz .chk_pane_in
        lea rdi, [r13 + PaneSlot.pty]
        call pty.pty_flush_tx

    .chk_pane_in:
        test ebp, abi.POLLIN | abi.POLLHUP | abi.POLLERR
        jz .chk_pane_next
        mov rdi, rbx
        mov esi, r12d
        call _app_drain_pane
        test eax, eax
        jnz .close_dead_pane
        test ebp, abi.POLLHUP | abi.POLLERR
        jz .chk_pane_next
    .close_dead_pane:
        mov rdi, rbx
        mov esi, r12d
        call app_close_pane

    .chk_pane_next:
        add r14d, 1
        jmp .chk_pane_lp

    .after_panes:
        // Advance round-robin cursor
        mov eax, [rbx + AppState.rr_cursor]
        add eax, 1
        and eax, abi.MAX_PANES - 1
        mov [rbx + AppState.rr_cursor], eax

        // Cursor blink check
        cmp dword [rbx + AppState.running], 0
        je .cleanup
        cmp dword [rbx + AppState.focused], 0
        je .maybe_paint
        cmp dword [rbx + AppState.test_card], 0
        jne .maybe_paint
        call linux.now_mono_ms
        mov rcx, rax
        sub rcx, [rbx + AppState.last_blink_ms]
        cmp rcx, APP_BLINK_MS
        jb .maybe_paint
        mov [rbx + AppState.last_blink_ms], rax
        xor dword [rbx + AppState.blink_on], 1
        mov dword [rbx + AppState.need_paint], 1

        // Mark active pane's cursor row dirty for incremental blink repaint
        lea rdi, [rbx + AppState.layout]
        call lay.layout_active_pane
        test eax, eax
        js .maybe_paint
        mov rdi, rbx
        mov esi, eax
        call _app_pane_slot
        test rax, rax
        jz .maybe_paint
        mov ecx, [rax + PaneSlot.scr + scr.Screen.cur_row]
        cmp ecx, abi.MAX_ROWS
        jae .maybe_paint
        mov byte [rax + PaneSlot.scr + scr.Screen.dirty_rows + rcx], 1

    .maybe_paint:
        cmp dword [rbx + AppState.running], 0
        je .cleanup
        cmp dword [rbx + AppState.need_paint], 0
        je .main_lp
        mov rdi, rbx
        call _app_paint_and_present
        jmp .main_lp

        // ====================================================================
        // Clean Resource Teardown
        // ====================================================================
    .cleanup:
        xor r14d, r14d
    .close_all_lp:
        cmp r14d, abi.MAX_PANES
        jae .close_handles
        mov eax, r14d
        imul rax, rax, PaneSlot.SIZE
        lea r15, [rbx + AppState.panes + rax]
        cmp dword [r15 + PaneSlot.used], 0
        je .close_all_next
        lea rdi, [r15 + PaneSlot.pty]
        call pty.pty_close
        lea rdi, [r15 + PaneSlot.scr]
        call scr.screen_destroy
        mov dword [r15 + PaneSlot.used], 0
    .close_all_next:
        add r14d, 1
        jmp .close_all_lp

    .close_handles:
        mov rdi, [rbx + AppState.surf + abi.Surface.pixels]
        test rdi, rdi
        jz .close_tmr
        mov rsi, [rbx + AppState.surf_cap]
        call linux.sys_munmap

    .close_tmr:
        mov edi, [rbx + AppState.timerfd]
        test edi, edi
        js .close_sig
        call linux.sys_close

    .close_sig:
        mov edi, [rbx + AppState.sigfd]
        test edi, edi
        js .close_disp
        call linux.sys_close

    .close_disp:
        cmp dword [rbx + AppState.disp + disp.Display.backend], 0
        je .free_app
        lea rdi, [rbx + AppState.disp]
        call disp.disp_close

    .free_app:
        mov rdi, rbx
        mov esi, AppState.SIZE
        call linux.sys_munmap

    .ret_code:
        mov eax, [rsp + frame.exit_code]
    end
    ret

// ============================================================================
// Read-Only Strings
// ============================================================================

align 8
str_rotom_title: byte "rotom", 0

end
