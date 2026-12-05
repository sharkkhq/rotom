// src/main_win32.asm — Native Windows 11 ARM64 PE32+ Rotom Terminal Emulator
// Target: aapcs64 (binary-identical calling convention to win64_a64 on Windows 11 ARM64).
// Produces a standalone, zero-libc, zero-FreeType PE32+ GUI executable (`rotom.exe`)
// using native Win32 Layered Glass CSD, Windows ConPTY, Cascadia Mono/Consolas TTF
// via Rotom's 8x8 SSAA TrueType engine, and vendored Phosphor Icons.

org 0

import "std/abi/pe64.asm" as pe
import "std/pe64_exe.asm" as peexe
import "std/gfx/blit.asm" as blit
import "std/gfx/ttf.asm" as sttf
import "std/gfx/boxdraw.asm" as boxdraw

import "../abi.asm" as abi
import "../linux.asm" as linux
import "../unicode.asm" as unicode
import "../font.asm" as font
import "../icons.asm" as icons
import "../ttf.asm" as ttf
import "../keys.asm" as keys
import "../layout.asm" as lay
import "../screen.asm" as scr
import "../vt.asm" as vt
import "../svg.asm" as svg
import "../themes.asm" as themes
import "../ui.asm" as ui
import "../paint.asm" as paint
import "../profiles.asm" as prof
import "../settings.asm" as settings
import "api.asm" as w32
import "screen.asm" as wscr
import "font.asm" as wfont
import "pty.asm" as wpty
import "disp.asm" as wdisp

// ============================================================================
// Constants & Caller-Owned State Structs
// ============================================================================

WAPP_READ_CAP     = 16384
WAPP_PTY_BUDGET   = 131072
WAPP_BLINK_MS     = 550
WAPP_RESIZE_STEP  = 50
WAPP_ALPHA_STEP   = 16
WAPP_SCROLL_LINES = 3
WAPP_MAX_PANES    = 32

struct WinAppConfig
    width:         u32
    height:        u32
    bg_alpha:      u32
    scale:         u32
    ui_style:      u32
    test_card:     u32
    self_test:     u32
    ui_flags:      u32
    opt_cmd:       u64
    opt_font:      u64
    opt_dump_raw:  u64
    open_settings: u32
    _pad_cfg:      u32
end

struct WinPaneSlot
    used:         u32
    last_cur_row: u32
    pty:          wpty.WinPty
    scr:          scr.Screen
    vt:           vt.VtParser
end

struct WinAppState
    disp:                wdisp.WinDisplay
    layout:              lay.LayoutState
    surf:                abi.Surface
    surf_cap:            u64
    opt_cmd:             u64
    bg_alpha:            u32
    scale:               u32
    focused:             u32
    blink_on:            u32
    test_card:           u32
    self_test:           u32
    need_paint:          u32
    full_repaint:        u32
    running:             u32
    hover_chrome:        u32
    last_cursor:         u32
    ui_style:            u32
    ui_flags:            u32
    hover_pane_id:       i32
    hover_pane_act:      u32
    settings:            settings.SettingsState
    profiles:            prof.ProfileStore
    prefs:               abi.RotomPrefs
    fonts:               abi.FontCatalog
    last_blink_ms:       u64
    last_title_click_ms: u64
    font_atlas:          abi.FontAtlas
    read_buf:            u8[WAPP_READ_CAP]
    panes:               WinPaneSlot[WAPP_MAX_PANES]
end

// ============================================================================
// PE32+ GUI Executable Header (ARM64)
// ============================================================================

emit peexe.headers(machine=pe.PE_HOST_MACHINE, entry=win_main, text_start=text_start, text_end=text_end, rdata_start=rdata_start, rdata_end=rdata_end, data_start=data_start, data_vsize=0x2000, import_rva=idt_start, import_size=idt_end - idt_start, iat_rva=iat_start, iat_size=iat_end - iat_start, subsystem=pe.IMAGE_SUBSYSTEM_WINDOWS_GUI)

// ============================================================================
// .text Section
// ============================================================================

text_start:

emit w32.text
emit linux.text
emit unicode.text
emit font.text
emit icons.text
emit ttf.text
emit keys.text
emit lay.text
emit scr.text
emit vt.text
emit blit.text
emit sttf.text
emit boxdraw.text
emit svg.text
emit themes.text
emit ui.text
emit paint.text
emit prof.text
emit settings.text
emit wscr.text
emit wfont.text
emit wpty.text
emit wdisp.text

// ---- Helpers ----

// _wapp_pane_slot(x0=WinAppState*, w1=pane_id) -> x0=WinPaneSlot* or 0
align 4
_wapp_pane_slot:
    cmp  w1, WAPP_MAX_PANES
    b.hs .null
    mov  w9, w1
    movi x10, WinPaneSlot.SIZE
    mul  x9, x9, x10
    movi x10, WinAppState.panes
    add  x0, x0, x10
    add  x0, x0, x9
    ldr  w9, [x0, WinPaneSlot.used]
    cbz  w9, .null
    ret
.null:
    mov  x0, 0
    ret

// _wapp_content_rect(x0=WinAppState*, x1=abi.Rect* out)
align 4
_wapp_content_rect:
    stp  x29, x30, [sp, -32]!
    mov  x29, sp
    stp  x19, x20, [sp, 16]
    mov  x19, x0
    mov  x20, x1

    movi x9, WinAppState.layout
    add  x0, x19, x9
    bl   lay.layout_header_h
    mov  w11, w0                        // scaled hdr_h (e.g. 60px at 150% DPI)

    str  wzr, [x20, abi.Rect.x]
    str  w11, [x20, abi.Rect.y]
    movi x10, WinAppState.surf
    add  x10, x19, x10
    ldr  w9, [x10, abi.Surface.width]
    str  w9, [x20, abi.Rect.w]
    ldr  w9, [x10, abi.Surface.height]
    subs w9, w9, w11
    b.ge .h_ok
    mov  w9, 0
.h_ok:
    str  w9, [x20, abi.Rect.h]
    ldp  x19, x20, [sp, 16]
    ldp  x29, x30, [sp], 32
    ret

// _wapp_pane_dims(x0=abi.Rect*, w1=scale, w2=dpi, x3=abi.RotomPrefs*_or_0) -> w0=cols, w1=rows
align 4
_wapp_pane_dims:
    stp  x29, x30, [sp, -64]!
    mov  x29, sp
    stp  x19, x20, [sp, 16]
    stp  x21, x22, [sp, 32]
    stp  x23, x24, [sp, 48]

    mov  x19, x0                        // Rect*
    mov  x23, x3                        // RotomPrefs*
    cmp  w1, 1
    b.hs .sc_lo
    mov  w1, 1
.sc_lo:
    cmp  w1, 2
    b.ls .sc_hi
    mov  w1, 2
.sc_hi:
    mov  w20, w1                        // scale
    cmp  w2, 96
    b.hs .dpi_ok
    mov  w2, 96
.dpi_ok:
    mov  w21, w2                        // dpi

    // Extract font_pt -> gh_dp (default 13), line_height (default 123), pad_x (default 12), pad_y (default 8)
    mov  w24, 13                        // gh_dp
    mov  w0, 12                         // pad_x dp
    cbz  x23, .px_dp
    ldr  w9, [x23, abi.RotomPrefs.font_pt]
    cmp  w9, 8
    b.lo .chk_px
    cmp  w9, 32
    b.hi .chk_px
    add  w24, w9, 1
.chk_px:
    ldr  w9, [x23, abi.RotomPrefs.pad_x]
    cmp  w9, 32
    b.hi .px_dp
    mov  w0, w9
.px_dp:
    mov  w1, w21
    bl   ui.ui_dp
    lsl  w22, w0, 1                     // 2 * pad_x
    mul  w9, w24, w21
    add  w9, w9, 96
    mov  w10, 192
    udiv w0, w9, w10
    mul  w10, w0, w20                   // cell_w
    cmp  w10, 5
    b.hs .cw_ok
    mov  w10, 5
.cw_ok:
    ldr  w9, [x19, abi.Rect.w]
    subs w9, w9, w22
    b.le .c_one
    udiv w9, w9, w10
    cmp  w9, 1
    b.hs .c_hi
.c_one:
    mov  w9, 1
.c_hi:
    cmp  w9, abi.MAX_COLS
    b.ls .c_done
    mov  w9, abi.MAX_COLS
.c_done:
    mov  w22, w9                        // save cols

    // pad_y_total = ui_dp(pad_y * 2 + 4, dpi)
    mov  w0, 20
    cbz  x23, .py_dp
    ldr  w9, [x23, abi.RotomPrefs.pad_y]
    cmp  w9, 32
    b.hi .py_dp
    lsl  w0, w9, 1
    add  w0, w0, 4
.py_dp:
    mov  w1, w21
    bl   ui.ui_dp
    mov  w12, w0
    stp  x12, xzr, [sp, -16]!
    mov  w0, w24                        // gh_dp
    mov  w1, w21
    bl   ui.ui_dp
    ldp  x12, xzr, [sp], 16
    mul  w10, w0, w20                   // phys_gh
    mov  w9, 123
    cbz  x23, .lh_go
    ldr  w11, [x23, abi.RotomPrefs.line_height]
    cmp  w11, 95
    b.lo .lh_go
    cmp  w11, 180
    b.hi .lh_go
    mov  w9, w11
.lh_go:
    mul  w0, w10, w9
    add  w0, w0, 50
    mov  w11, 100
    udiv w10, w0, w11                   // cell_h
    cmp  w10, 1
    b.hs .ch_ok
    mov  w10, 1
.ch_ok:
    ldr  w11, [x19, abi.Rect.h]
    subs w11, w11, w12
    b.le .r_one
    udiv w11, w11, w10
    cmp  w11, 1
    b.hs .r_hi
.r_one:
    mov  w11, 1
.r_hi:
    cmp  w11, abi.MAX_ROWS
    b.ls .r_done
    mov  w11, abi.MAX_ROWS
.r_done:
    mov  w0, w22
    mov  w1, w11
    ldp  x23, x24, [sp, 48]
    ldp  x21, x22, [sp, 32]
    ldp  x19, x20, [sp, 16]
    ldp  x29, x30, [sp], 64
    ret

// _wapp_ensure_surface(x0=WinAppState*, w1=w, w2=h) -> x0=0 ok, -errno
align 4
_wapp_ensure_surface:
    stp  x29, x30, [sp, -48]!
    mov  x29, sp
    stp  x19, x20, [sp, 16]
    stp  x21, x22, [sp, 32]

    mov  x19, x0
    mov  w20, w1
    mov  w21, w2
    cmp  w20, 1
    b.hs .w_ok
    mov  w20, 1
.w_ok:
    cmp  w21, 1
    b.hs .h_ok
    mov  w21, 1
.h_ok:
    mov  w22, w20
    mov  w9, w21
    mul  x22, x22, x9
    lsl  x22, x22, 2                    // needed bytes

    movi x10, WinAppState.surf
    add  x10, x19, x10
    ldr  x9, [x10, abi.Surface.pixels]
    cbz  x9, .realloc
    movi x11, WinAppState.surf_cap
    ldr  x11, [x19, x11]
    cmp  x22, x11
    b.ls .set_dims

.realloc:
    cbz  x9, .do_alloc
    mov  x0, x9
    mov  x1, 0
    bl   w32.win_munmap
    movi x10, WinAppState.surf
    add  x10, x19, x10
    str  xzr, [x10, abi.Surface.pixels]
    movi x11, WinAppState.surf_cap
    str  xzr, [x19, x11]

.do_alloc:
    mov  x0, x22
    bl   w32.win_mmap_anon
    cmp  x0, 0
    b.lt .done
    movi x10, WinAppState.surf
    add  x10, x19, x10
    str  x0, [x10, abi.Surface.pixels]
    movi x11, WinAppState.surf_cap
    str  x22, [x19, x11]

.set_dims:
    movi x10, WinAppState.surf
    add  x10, x19, x10
    str  w20, [x10, abi.Surface.width]
    str  w21, [x10, abi.Surface.height]
    lsl  w9, w20, 2
    str  w9, [x10, abi.Surface.stride_bytes]
    str  wzr, [x10, abi.Surface.reserved]
    mov  x0, 0
.done:
    ldp  x21, x22, [sp, 32]
    ldp  x19, x20, [sp, 16]
    ldp  x29, x30, [sp], 48
    ret

// _wapp_refresh_tab_title(x0=WinAppState*, w1=tab_idx)
// Computes crisp short names for all leaf panes in tab_idx and formats the multi-pane tab title!
align 4
_wapp_refresh_tab_title:
    stp  x29, x30, [sp, -64]!
    mov  x29, sp
    stp  x19, x20, [sp, 16]
    stp  x21, x22, [sp, 32]
    stp  x23, x24, [sp, 48]

    mov  x19, x0                        // WinAppState*
    mov  w20, w1                        // tab_idx
    // Stack layout: +0 ids[16](64B), +64 ptrs[16](128B), +192 shorts[16*32](512B), +704 out[64](64B) -> 768B
    sub  sp, sp, 768

    movi x9, WinAppState.layout
    add  x0, x19, x9
    mov  w1, w20
    mov  x2, sp                         // ids
    mov  w3, abi.MAX_LEAVES_TAB
    bl   lay.layout_tab_leaf_panes
    mov  w21, w0                        // pcnt
    cbz  w21, .done

    // Determine active pane ID for this tab
    movi x9, WinAppState.layout
    add  x0, x19, x9
    bl   lay.layout_active_pane
    mov  w22, w0                        // active_pid

    add  x23, sp, 192                   // default active_short = shorts[0]
    mov  w24, 0                         // i = 0
.lp:
    cmp  w24, w21
    b.hs .fmt
    ldr  w1, [sp, x24, lsl 2]           // pid = ids[i]
    mov  x0, x19
    bl   _wapp_pane_slot
    lsl  x9, x24, 5                     // i * 32
    add  x10, sp, 192
    add  x2, x10, x9                    // dst = &shorts[i]
    add  x11, sp, 64
    str  x2, [x11, x24, lsl 3]          // ptrs[i] = dst
    ldr  w9, [sp, x24, lsl 2]
    cmp  w9, w22
    b.ne .not_act
    mov  x23, x2                        // active_short = dst
.not_act:
    cbz  x0, .empty_src
    ldr  w1, [x0, WinPaneSlot.scr + scr.Screen.title_len]
    add  x0, x0, WinPaneSlot.scr + scr.Screen.title
    b    .do_short
.empty_src:
    mov  x0, 0
    mov  w1, 0
.do_short:
    mov  w3, 32
    bl   lay.layout_short_title
    add  w24, w24, 1
    b    .lp

.fmt:
    movi x9, WinAppState.ui_flags
    ldr  w0, [x19, x9]
    lsr  w0, w0, abi.UI_TAB_TITLE_SHIFT
    and  w0, w0, 3                      // mode
    mov  x1, x23                        // active_short
    add  x2, sp, 64                     // ptrs
    mov  w3, w21                        // pcnt
    add  x4, sp, 704                    // out_buf
    mov  w5, 64
    bl   lay.layout_format_tab_title
    mov  w3, w0                         // out_len

    movi x9, WinAppState.layout
    add  x0, x19, x9
    mov  w1, w20
    add  x2, sp, 704
    bl   lay.layout_set_tab_title

.done:
    add  sp, sp, 768
    ldp  x23, x24, [sp, 48]
    ldp  x21, x22, [sp, 32]
    ldp  x19, x20, [sp, 16]
    ldp  x29, x30, [sp], 64
    ret

// _wapp_sync_window_title(x0=WinAppState*)
align 4
_wapp_sync_window_title:
    stp  x29, x30, [sp, -32]!
    mov  x29, sp
    str  x19, [sp, 16]
    mov  x19, x0
    movi x9, WinAppState.layout
    add  x10, x19, x9
    ldr  w1, [x10, lay.LayoutState.active_tab]
    mov  x0, x19
    bl   _wapp_refresh_tab_title
    movi x9, WinAppState.layout
    add  x0, x19, x9
    ldr  w1, [x0, lay.LayoutState.active_tab]
    bl   lay.layout_tab_title
    cbz  x0, .done
    mov  x1, x0
    mov  x0, x19                        // &app->disp (offset 0)
    bl   wdisp.win_disp_set_title
.done:
    ldr  x19, [sp, 16]
    ldp  x29, x30, [sp], 32
    ret

// _wapp_sync_sizes(x0=WinAppState*)
align 4
_wapp_sync_sizes:
    stp  x29, x30, [sp, -64]!
    mov  x29, sp
    stp  x19, x20, [sp, 16]
    stp  x21, x22, [sp, 32]
    stp  x23, x24, [sp, 48]

    mov  x19, x0
    sub  sp, sp, 416                    // +0 crect (16B), +16 placements (16*24=384B)

    mov  x0, x19
    mov  x1, sp
    bl   _wapp_content_rect

    movi x9, WinAppState.layout
    add  x0, x19, x9
    mov  x1, sp
    add  x2, sp, 16
    mov  w3, abi.MAX_LEAVES_TAB
    bl   lay.layout_compute_panes
    mov  w20, w0                        // count
    mov  w21, 0
.lp:
    cmp  w21, w20
    b.hs .done
    mov  w9, abi.PanePlacement.SIZE
    mul  w9, w21, w9
    add  x22, sp, 16
    add  x22, x22, x9                   // PanePlacement*

    mov  x0, x19
    ldr  w1, [x22, abi.PanePlacement.pane_id]
    bl   _wapp_pane_slot
    cbz  x0, .next
    mov  x23, x0                        // WinPaneSlot*

    add  x0, x22, abi.PanePlacement.rect
    movi x9, WinAppState.scale
    ldr  w1, [x19, x9]
    ldr  w2, [x19, wdisp.WinDisplay.dpi]
    movi x9, WinAppState.prefs
    add  x3, x19, x9
    bl   _wapp_pane_dims                // w0=cols, w1=rows
    mov  w24, w0
    mov  w22, w1

    add  x0, x23, WinPaneSlot.scr
    mov  w1, w24
    mov  w2, w22
    bl   wscr.win_screen_resize

    add  x0, x23, WinPaneSlot.pty
    mov  w1, w24
    mov  w2, w22
    bl   wpty.win_pty_resize

.next:
    add  w21, w21, 1
    b    .lp

.done:
    add  sp, sp, 416
    ldp  x23, x24, [sp, 48]
    ldp  x21, x22, [sp, 32]
    ldp  x19, x20, [sp, 16]
    ldp  x29, x30, [sp], 64
    ret

// _wapp_spawn_pane(x0=WinAppState*, w1=cols, w2=rows, x3=opt_cmd) -> w0=pane_id or -1
align 4
_wapp_spawn_pane:
    stp  x29, x30, [sp, -64]!
    mov  x29, sp
    stp  x19, x20, [sp, 16]
    stp  x21, x22, [sp, 32]
    stp  x23, x24, [sp, 48]

    mov  x19, x0
    mov  w20, w1
    mov  w21, w2
    mov  x22, x3

    // Scan for free pane slot
    mov  w23, 0
.scan:
    cmp  w23, WAPP_MAX_PANES
    b.hs .fail
    mov  w9, w23
    movi x10, WinPaneSlot.SIZE
    mul  x9, x9, x10
    movi x10, WinAppState.panes
    add  x24, x19, x10
    add  x24, x24, x9
    ldr  w9, [x24, WinPaneSlot.used]
    cbz  w9, .found
    add  w23, w23, 1
    b    .scan

.found:
    add  x0, x24, WinPaneSlot.scr
    mov  w1, w20
    mov  w2, w21
    bl   wscr.win_screen_init
    cmp  x0, 0
    b.lt .fail

    movi x9, WinPaneSlot.vt
    add  x0, x24, x9
    bl   vt.vt_init

    // Resolve command & working dir: if opt_cmd == 0, use Default Profile!
    mov  x12, 0                         // cwd = inherit (saved across profiles_get_default)
    cbnz x22, .do_pty_spawn
    movi x10, WinAppState.profiles
    add  x0, x19, x10
    bl   prof.profiles_get_default
    mov  x12, 0                         // re-init cwd = NULL after call (caller-saved regs clobbered!)
    cbz  x0, .do_pty_spawn
    ldr  w11, [x0, prof.Profile.cmd_len]
    cbz  w11, .chk_prof_cwd
    add  x22, x0, prof.Profile.cmd
.chk_prof_cwd:
    ldr  w11, [x0, prof.Profile.cwd_len]
    cbz  w11, .do_pty_spawn
    add  x12, x0, prof.Profile.cwd
.do_pty_spawn:
    add  x0, x24, WinPaneSlot.pty
    mov  w1, w20
    mov  w2, w21
    mov  x3, x12                        // cwd (NULL or profile cwd)
    mov  x4, x22                        // cmd (NULL or opt_cmd or profile cmd)
    bl   wpty.win_pty_spawn
    cmp  x0, 0
    b.ge .spawn_ok
    // If custom/default profile command failed to spawn (e.g., broken path or alias), fall back to COMSPEC/cmd.exe!
    cbz  x22, .rollback
    add  x0, x24, WinPaneSlot.pty
    mov  w1, w20
    mov  w2, w21
    mov  x3, 0
    mov  x4, 0
    bl   wpty.win_pty_spawn
    cmp  x0, 0
    b.lt .rollback
.spawn_ok:

    mov  w9, 1
    str  w9, [x24, WinPaneSlot.used]
    str  wzr, [x24, WinPaneSlot.last_cur_row]
    mov  w0, w23
    b    .done

.rollback:
    add  x0, x24, WinPaneSlot.scr
    bl   wscr.win_screen_destroy
.fail:
    mov  w0, -1
.done:
    ldp  x23, x24, [sp, 48]
    ldp  x21, x22, [sp, 32]
    ldp  x19, x20, [sp, 16]
    ldp  x29, x30, [sp], 64
    ret

// _wapp_close_pane(x0=WinAppState*, w1=pane_id)
align 4
_wapp_close_pane:
    stp  x29, x30, [sp, -48]!
    mov  x29, sp
    stp  x19, x20, [sp, 16]
    str  x21, [sp, 32]

    mov  x19, x0
    mov  w20, w1
    bl   _wapp_pane_slot
    cbz  x0, .close_lay
    mov  x21, x0
    add  x0, x21, WinPaneSlot.pty
    bl   wpty.win_pty_close
    add  x0, x21, WinPaneSlot.scr
    bl   wscr.win_screen_destroy
    str  wzr, [x21, WinPaneSlot.used]

.close_lay:
    movi x9, WinAppState.layout
    add  x0, x19, x9
    mov  w1, w20
    bl   lay.layout_close_pane
    cmp  w0, 0
    b.le .stop_app

    mov  x0, x19
    bl   _wapp_sync_sizes
    mov  x0, x19
    bl   _wapp_sync_window_title
    mov  w9, 1
    movi x10, WinAppState.full_repaint
    str  w9, [x19, x10]
    movi x10, WinAppState.need_paint
    str  w9, [x19, x10]
    b    .done

.stop_app:
    movi x10, WinAppState.running
    str  wzr, [x19, x10]
.done:
    ldr  x21, [sp, 32]
    ldp  x19, x20, [sp, 16]
    ldp  x29, x30, [sp], 48
    ret

// _wapp_close_tab(x0=WinAppState*, w1=tab_idx)
align 4
_wapp_close_tab:
    stp  x29, x30, [sp, -48]!
    mov  x29, sp
    stp  x19, x20, [sp, 16]
    stp  x21, x22, [sp, 32]

    mov  x19, x0
    movi x9, WinAppState.layout
    add  x10, x19, x9
    ldr  w11, [x10, lay.LayoutState.tab_count]
    cmp  w1, w11
    b.hs .done

    sub  sp, sp, 64                     // pane_ids[16]
    mov  w9, w1
    movi x11, lay.TabState.SIZE
    mul  x9, x9, x11
    add  x10, x10, lay.LayoutState.tabs
    add  x10, x10, x9                   // TabState*
    mov  w20, 0                         // count
    mov  w9, 0                          // node idx
.scan:
    cmp  w9, abi.MAX_NODES_PER_TAB
    b.hs .cl_init
    lsl  w11, w9, 4
    add  x12, x10, lay.TabState.nodes
    add  x12, x12, x11
    ldrb w13, [x12, lay.SplitNode.used]
    cmp  w13, lay.NODE_LEAF
    b.ne .scan_nx
    cmp  w20, abi.MAX_LEAVES_TAB
    b.hs .cl_init
    ldr  w13, [x12, lay.SplitNode.pane_id]
    str  w13, [sp, x20, lsl 2]
    add  w20, w20, 1
.scan_nx:
    add  w9, w9, 1
    b    .scan

.cl_init:
    mov  w21, 0
.cl_lp:
    cmp  w21, w20
    b.hs .cl_done
    mov  x0, x19
    ldr  w1, [sp, x21, lsl 2]
    bl   _wapp_close_pane
    add  w21, w21, 1
    b    .cl_lp

.cl_done:
    add  sp, sp, 64
.done:
    ldp  x21, x22, [sp, 32]
    ldp  x19, x20, [sp, 16]
    ldp  x29, x30, [sp], 48
    ret

// _wapp_send_key(x0=WinAppState*, w1=evdev, w2=mods, w3=xkb_sym)
align 4
_wapp_send_key:
    stp  x29, x30, [sp, -64]!
    mov  x29, sp
    stp  x19, x20, [sp, 16]
    stp  x21, x22, [sp, 32]
    str  x23, [sp, 48]

    mov  x19, x0
    mov  w20, w1
    mov  w21, w2
    mov  w22, w3

    movi x9, WinAppState.test_card
    ldr  w9, [x19, x9]
    cbnz w9, .done

    movi x9, WinAppState.layout
    add  x0, x19, x9
    bl   lay.layout_active_pane
    cmp  w0, 0
    b.lt .done

    mov  w1, w0
    mov  x0, x19
    bl   _wapp_pane_slot
    cbz  x0, .done
    mov  x23, x0                        // WinPaneSlot*

    sub  sp, sp, 32                     // key_buf[32]
    ldr  w9, [x23, WinPaneSlot.scr + scr.Screen.modes]
    tst  w9, scr.SCREEN_MODE_DECCKM
    cset w2, ne
    mov  w0, w20
    mov  w1, w21
    mov  x3, sp
    mov  w4, w22
    bl   keys.keys_encode_xkb
    cbz  w0, .pop_done
    mov  w20, w0

    // Snap scrollback to bottom
    ldr  w9, [x23, WinPaneSlot.scr + scr.Screen.scroll_offset]
    cbz  w9, .wr
    str  wzr, [x23, WinPaneSlot.scr + scr.Screen.scroll_offset]
    mov  w9, 1
    str  w9, [x23, WinPaneSlot.scr + scr.Screen.full_dirty]

.wr:
    add  x0, x23, WinPaneSlot.pty
    mov  x1, sp
    mov  w2, w20
    bl   wpty.win_pty_write

    mov  w9, 1
    movi x10, WinAppState.blink_on
    str  w9, [x19, x10]
    bl   w32.win_now_mono_ms
    movi x10, WinAppState.last_blink_ms
    str  x0, [x19, x10]
    mov  w9, 1
    movi x10, WinAppState.need_paint
    str  w9, [x19, x10]

.pop_done:
    add  sp, sp, 32
.done:
    ldr  x23, [sp, 48]
    ldp  x21, x22, [sp, 32]
    ldp  x19, x20, [sp, 16]
    ldp  x29, x30, [sp], 64
    ret

// _wapp_handle_action(x0=WinAppState*, w1=action)
align 4
_wapp_handle_action:
    stp  x29, x30, [sp, -48]!
    mov  x29, sp
    stp  x19, x20, [sp, 16]
    str  x21, [sp, 32]

    mov  x19, x0
    mov  w20, w1
    sub  sp, sp, 16                     // crect

    cmp  w20, abi.ACT_ALPHA_INC
    b.eq .act_alpha_inc
    cmp  w20, abi.ACT_ALPHA_DEC
    b.eq .act_alpha_dec
    cmp  w20, abi.ACT_SCALE_INC
    b.eq .act_scale_inc
    cmp  w20, abi.ACT_SCALE_DEC
    b.eq .act_scale_dec
    cmp  w20, abi.ACT_SCALE_RESET
    b.eq .act_scale_reset
    cmp  w20, abi.ACT_STYLE_CYCLE
    b.eq .act_style_cycle
    cmp  w20, abi.ACT_SETTINGS_TOGGLE
    b.eq .act_settings_toggle

    movi x9, WinAppState.test_card
    ldr  w9, [x19, x9]
    cbnz w9, .done

    cmp  w20, abi.ACT_TAB_NEW
    b.eq .act_tab_new
    cmp  w20, abi.ACT_PANE_CLOSE
    b.eq .act_pane_close
    cmp  w20, abi.ACT_SPLIT_RIGHT
    b.eq .act_split_r
    cmp  w20, abi.ACT_SPLIT_DOWN
    b.eq .act_split_d
    cmp  w20, abi.ACT_FOCUS_LEFT
    b.eq .act_foc_l
    cmp  w20, abi.ACT_FOCUS_RIGHT
    b.eq .act_foc_r
    cmp  w20, abi.ACT_FOCUS_UP
    b.eq .act_foc_u
    cmp  w20, abi.ACT_FOCUS_DOWN
    b.eq .act_foc_d
    cmp  w20, abi.ACT_RESIZE_LEFT
    b.eq .act_rsz_l
    cmp  w20, abi.ACT_RESIZE_RIGHT
    b.eq .act_rsz_r
    cmp  w20, abi.ACT_RESIZE_UP
    b.eq .act_rsz_u
    cmp  w20, abi.ACT_RESIZE_DOWN
    b.eq .act_rsz_d
    cmp  w20, abi.ACT_PANE_ZOOM
    b.eq .act_zoom
    cmp  w20, abi.ACT_TAB_NEXT
    b.eq .act_tab_next
    cmp  w20, abi.ACT_TAB_PREV
    b.eq .act_tab_prev
    cmp  w20, abi.ACT_SCROLL_UP
    b.eq .act_scr_u
    cmp  w20, abi.ACT_SCROLL_DOWN
    b.eq .act_scr_d
    sub  w9, w20, abi.ACT_TAB_SELECT_BASE
    cmp  w9, 9
    b.lo .act_tab_sel
    b    .done

.act_tab_new:
    mov  x0, x19
    mov  x1, sp
    bl   _wapp_content_rect
    mov  x0, sp
    movi x9, WinAppState.scale
    ldr  w1, [x19, x9]
    ldr  w2, [x19, wdisp.WinDisplay.dpi]
    movi x9, WinAppState.prefs
    add  x3, x19, x9
    bl   _wapp_pane_dims                // w0=cols, w1=rows
    mov  w2, w1
    mov  w1, w0
    mov  x0, x19
    mov  x3, 0
    bl   _wapp_spawn_pane
    cmp  w0, 0
    b.lt .done
    mov  w21, w0
    movi x9, WinAppState.layout
    add  x0, x19, x9
    mov  w1, w21
    bl   lay.layout_add_tab
    cmp  w0, 0
    b.ge .sync_repaint
    mov  x0, x19
    mov  w1, w21
    bl   _wapp_close_pane
    b    .done

.act_pane_close:
    movi x9, WinAppState.layout
    add  x0, x19, x9
    bl   lay.layout_active_pane
    cmp  w0, 0
    b.lt .done
    mov  w1, w0
    mov  x0, x19
    bl   _wapp_close_pane
    b    .done

.act_split_r:
    mov  w20, abi.SPLIT_LEFT_RIGHT
    b    .do_split
.act_split_d:
    mov  w20, abi.SPLIT_TOP_BOTTOM
.do_split:
    mov  x0, x19
    mov  w1, 80
    mov  w2, 24
    mov  x3, 0
    bl   _wapp_spawn_pane
    cmp  w0, 0
    b.lt .done
    mov  w21, w0
    movi x9, WinAppState.layout
    add  x0, x19, x9
    mov  w1, w20
    mov  w2, w21
    bl   lay.layout_split_active
    cmp  w0, 0
    b.ge .sync_repaint
    mov  x0, x19
    mov  w1, w21
    bl   _wapp_close_pane
    b    .done

.act_foc_l:
    mov  w20, abi.DIR_LEFT
    b    .do_foc
.act_foc_r:
    mov  w20, abi.DIR_RIGHT
    b    .do_foc
.act_foc_u:
    mov  w20, abi.DIR_UP
    b    .do_foc
.act_foc_d:
    mov  w20, abi.DIR_DOWN
.do_foc:
    mov  x0, x19
    mov  x1, sp
    bl   _wapp_content_rect
    movi x9, WinAppState.layout
    add  x0, x19, x9
    mov  w1, w20
    mov  x2, sp
    bl   lay.layout_focus_dir
    b    .repaint_only

.act_rsz_l:
    mov  w20, abi.DIR_LEFT
    b    .do_rsz
.act_rsz_r:
    mov  w20, abi.DIR_RIGHT
    b    .do_rsz
.act_rsz_u:
    mov  w20, abi.DIR_UP
    b    .do_rsz
.act_rsz_d:
    mov  w20, abi.DIR_DOWN
.do_rsz:
    movi x9, WinAppState.layout
    add  x0, x19, x9
    mov  w1, w20
    mov  w2, WAPP_RESIZE_STEP
    bl   lay.layout_resize_active
    b    .sync_repaint

.act_zoom:
    movi x9, WinAppState.layout
    add  x0, x19, x9
    bl   lay.layout_toggle_zoom
    b    .sync_repaint

.act_tab_next:
    movi x9, WinAppState.layout
    add  x0, x19, x9
    bl   lay.layout_next_tab
    b    .sync_repaint

.act_tab_prev:
    movi x9, WinAppState.layout
    add  x0, x19, x9
    bl   lay.layout_prev_tab
    b    .sync_repaint

.act_tab_sel:
    movi x10, WinAppState.layout
    add  x0, x19, x10
    mov  w1, w9
    bl   lay.layout_set_active_tab
    cbnz w0, .done
    b    .sync_repaint

.act_alpha_inc:
    movi x10, WinAppState.bg_alpha
    ldr  w9, [x19, x10]
    add  w9, w9, WAPP_ALPHA_STEP
    cmp  w9, abi.MAX_BG_ALPHA
    b.ls .st_a
    mov  w9, abi.MAX_BG_ALPHA
    b    .st_a
.act_alpha_dec:
    movi x10, WinAppState.bg_alpha
    ldr  w9, [x19, x10]
    subs w9, w9, WAPP_ALPHA_STEP
    cmp  w9, abi.MIN_BG_ALPHA
    b.ge .st_a
    mov  w9, abi.MIN_BG_ALPHA
.st_a:
    str  w9, [x19, x10]
    b    .repaint_only

.act_settings_toggle:
    movi x10, WinAppState.settings
    add  x10, x19, x10
    ldr  w9, [x10, settings.SettingsState.open]
    eor  w9, w9, 1
    str  w9, [x10, settings.SettingsState.open]
    str  wzr, [x10, settings.SettingsState.dragging_alpha]
    mov  w9, -1
    str  w9, [x10, settings.SettingsState.hover_row]
    str  w9, [x10, settings.SettingsState.hover_col]
    movi x10, WinAppState.hover_pane_id
    str  w9, [x19, x10]
    movi x10, WinAppState.hover_pane_act
    str  wzr, [x19, x10]
    b    .repaint_only

.act_style_cycle:
    movi x10, WinAppState.ui_style
    ldr  w9, [x19, x10]
    add  w9, w9, 1
    cmp  w9, abi.STYLE_COUNT
    b.lo .st_st
    mov  w9, 0
.st_st:
    str  w9, [x19, x10]
    movi x10, WinAppState.layout
    add  x0, x19, x10
    mov  w1, w9
    bl   lay.layout_set_style
    movi x10, WinAppState.hover_chrome
    str  wzr, [x19, x10]
    mov  w9, -1
    movi x10, WinAppState.hover_pane_id
    str  w9, [x19, x10]
    movi x10, WinAppState.hover_pane_act
    str  wzr, [x19, x10]
    b    .repaint_only

.act_scale_inc:
    movi x10, WinAppState.scale
    ldr  w9, [x19, x10]
    add  w9, w9, 1
    cmp  w9, 2
    b.ls .st_sc
    mov  w9, 2
    b    .st_sc
.act_scale_dec:
    movi x10, WinAppState.scale
    ldr  w9, [x19, x10]
    sub  w9, w9, 1
    cmp  w9, 1
    b.hs .st_sc
    mov  w9, 1
    b    .st_sc
.act_scale_reset:
    mov  w9, 1
.st_sc:
    movi x10, WinAppState.scale
    ldr  w11, [x19, x10]
    cmp  w9, w11
    b.eq .done
    str  w9, [x19, x10]
    b    .sync_repaint

.act_scr_u:
    mov  w21, 0
    b    .do_scr
.act_scr_d:
    mov  w21, 1
.do_scr:
    movi x9, WinAppState.layout
    add  x0, x19, x9
    bl   lay.layout_active_pane
    cmp  w0, 0
    b.lt .done
    mov  w1, w0
    mov  x0, x19
    bl   _wapp_pane_slot
    cbz  x0, .done
    ldr  w1, [x0, WinPaneSlot.scr + scr.Screen.rows]
    lsr  w1, w1, 1
    cmp  w1, 1
    b.hs .st_ok
    mov  w1, 1
.st_ok:
    cbz  w21, .scr_go
    neg  w1, w1
.scr_go:
    add  x0, x0, WinPaneSlot.scr
    bl   scr.screen_scroll_view
    mov  w9, 1
    movi x10, WinAppState.need_paint
    str  w9, [x19, x10]
    b    .done

.sync_repaint:
    mov  x0, x19
    bl   _wapp_sync_sizes
    mov  x0, x19
    bl   _wapp_sync_window_title
.repaint_only:
    mov  w9, 1
    movi x10, WinAppState.full_repaint
    str  w9, [x19, x10]
    movi x10, WinAppState.need_paint
    str  w9, [x19, x10]

.done:
    add  sp, sp, 16
    ldr  x21, [sp, 32]
    ldp  x19, x20, [sp, 16]
    ldp  x29, x30, [sp], 48
    ret

// _wapp_file_exists(x0=path_cstr) -> w0=1 if regular file (or MSIX alias) exists else 0
align 4
_wapp_file_exists:
    stp  x29, x30, [sp, -16]!
    mov  x29, sp
    bl   w32.k32_GetFileAttributesA
    cmn  w0, 1                          // INVALID_FILE_ATTRIBUTES (0xFFFFFFFF)?
    b.eq .no
    tst  w0, 0x10                       // FILE_ATTRIBUTE_DIRECTORY?
    b.ne .no
    mov  w0, 1
    b    .done
.no:
    mov  w0, 0
.done:
    ldp  x29, x30, [sp], 16
    ret

// _wapp_find_on_path(x0=exe_name, x1=out_buf, w2=cap) -> w0=len (0 if not found)
align 4
_wapp_find_on_path:
    stp  x29, x30, [sp, -16]!
    mov  x29, sp
    mov  x4, x1                         // lpBuffer
    mov  w3, w2                         // nBufferLength
    mov  x1, x0                         // lpFileName
    mov  x0, 0                          // lpPath = NULL (search PATH)
    mov  x2, 0                          // lpExtension = NULL
    mov  x5, 0                          // lpFilePart = NULL
    bl   w32.k32_SearchPathA
    ldp  x29, x30, [sp], 16
    ret

// _wapp_join_env_path(x0=env_name, x1=suffix, x2=out_buf, w3=cap) -> w0=1 if file exists else 0
align 4
_wapp_join_env_path:
    stp  x29, x30, [sp, -48]!
    mov  x29, sp
    stp  x19, x20, [sp, 16]
    stp  x21, x22, [sp, 32]
    mov  x19, x1                        // suffix
    mov  x20, x2                        // out_buf
    mov  w21, w3                        // cap
    mov  x1, x20
    mov  w2, w21
    bl   w32.k32_GetEnvironmentVariableA
    cbz  w0, .no
    cmp  w0, w21
    b.hs .no
    mov  w9, w0
.app_lp:
    ldrb w10, [x19], 1
    cmp  w9, w21
    b.hs .no
    strb w10, [x20, x9]
    cbz  w10, .app_ok
    add  w9, w9, 1
    b    .app_lp
.app_ok:
    mov  x0, x20
    bl   _wapp_file_exists
    b    .done
.no:
    mov  w0, 0
.done:
    ldp  x21, x22, [sp, 32]
    ldp  x19, x20, [sp, 16]
    ldp  x29, x30, [sp], 48
    ret

// _wapp_discover_wsl(x0=ProfileStore*) -> w0=added_cnt
// Runs `wsl.exe --list --quiet` silently via anonymous pipe (CREATE_NO_WINDOW) and registers every distro!
align 4
_wapp_discover_wsl:
    stp  x29, x30, [sp, -64]!
    mov  x29, sp
    stp  x19, x20, [sp, 16]
    stp  x21, x22, [sp, 32]
    stp  x23, x24, [sp, 48]

    mov  x19, x0                        // ProfileStore*
    // Stack: +0 outargs(16B), +16 r_pipe(8B), +24 w_pipe(8B), +32 sa(24B), +56 si(104B), +160 pi(24B), +184 cmd(64B), +248 nread(8B), +256 buf(1024B) -> 1280B
    sub  sp, sp, 1280

    // SECURITY_ATTRIBUTES { nLength=24, lpSecurityDescriptor=0, bInheritHandle=TRUE }
    mov  w9, 24
    str  w9, [sp, 32]
    str  xzr, [sp, 40]
    mov  w9, 1
    str  w9, [sp, 48]

    add  x0, sp, 16
    add  x1, sp, 24
    add  x2, sp, 32
    mov  w3, 0
    bl   w32.k32_CreatePipe
    cbz  w0, .ret_zero

    ldr  x20, [sp, 16]                  // r_pipe
    ldr  x21, [sp, 24]                  // w_pipe

    // Zero STARTUPINFOA (104B at sp+56) & PROCESS_INFORMATION (24B at sp+160)
    add  x0, sp, 56
    mov  x1, 128
    bl   linux.mem_zero
    mov  w9, 104
    str  w9, [sp, 56]                   // cb = 104
    mov  w9, 0x00000100                 // STARTF_USESTDHANDLES
    str  w9, [sp, 56 + 60]              // dwFlags
    str  x21, [sp, 56 + 88]             // hStdOutput = w_pipe
    str  x21, [sp, 56 + 96]             // hStdError = w_pipe

    // Copy writable command "C:\Windows\System32\wsl.exe --list --quiet"
    add  x0, sp, 184
    addr x1, s_wsl_list_cmd
    mov  x2, 43
    bl   linux.mem_copy

    add  x9, sp, 56
    str  x9, [sp, 0]
    add  x9, sp, 160
    str  x9, [sp, 8]
    mov  x0, 0
    add  x1, sp, 184
    mov  x2, 0
    mov  x3, 0
    mov  w4, 1                          // bInheritHandles = TRUE
    movi w5, 0x08000000                 // CREATE_NO_WINDOW
    mov  x6, 0
    mov  x7, 0
    bl   w32.k32_CreateProcessA
    mov  w22, w0

    // Always close parent's write end immediately so ReadFile hits EOF cleanly!
    mov  x0, x21
    bl   w32.k32_CloseHandle
    cbz  w22, .fail_r

    // Wait up to 800ms for wsl.exe --list --quiet
    ldr  x0, [sp, 160]
    mov  w1, 800
    bl   w32.k32_WaitForSingleObject

    // Read captured UTF-16LE distro list
    mov  x23, 0                         // total bytes read
.rd_lp:
    cmp  x23, 1020
    b.hs .rd_done
    mov  x0, x20
    add  x1, sp, 256
    add  x1, x1, x23
    mov  w2, 1020
    sub  w2, w2, w23
    add  x3, sp, 248
    str  wzr, [sp, 248]
    mov  x4, 0
    bl   w32.k32_ReadFile
    cbz  w0, .rd_done
    ldr  w9, [sp, 248]
    cbz  w9, .rd_done
    add  x23, x23, x9
    b    .rd_lp

.rd_done:
    ldr  x0, [sp, 160]
    bl   w32.k32_CloseHandle
    ldr  x0, [sp, 168]
    bl   w32.k32_CloseHandle
    mov  x0, x20
    bl   w32.k32_CloseHandle

    cbz  x23, .ret_zero
    mov  x0, x19
    add  x1, sp, 256
    mov  w2, w23
    bl   prof.profiles_parse_wsl_utf16
    b    .done

.fail_r:
    mov  x0, x20
    bl   w32.k32_CloseHandle
.ret_zero:
    mov  w0, 0
.done:
    add  sp, sp, 1280
    ldp  x23, x24, [sp, 48]
    ldp  x21, x22, [sp, 32]
    ldp  x19, x20, [sp, 16]
    ldp  x29, x30, [sp], 64
    ret

// _wapp_discover_profiles(x0=WinAppState*)
// Auto-discovers PowerShell 7 (PATH / Store / Program Files), Windows PowerShell, Command Prompt,
// Git Bash (Program Files / Scoop / LocalAppData), WSL distros, Visual Studio Developer Prompts,
// MSYS2, Cygwin & Nushell!
align 4
_wapp_discover_profiles:
    stp  x29, x30, [sp, -48]!
    mov  x29, sp
    stp  x19, x20, [sp, 16]
    stp  x21, x22, [sp, 32]
    sub  sp, sp, 512                    // [sp+0..255]=path_buf, [sp+256..511]=cmd_buf

    movi x10, WinAppState.profiles
    add  x19, x0, x10                   // ProfileStore*
    mov  x0, x19
    bl   prof.profiles_init

    // 1. PowerShell 7 (pwsh.exe via PATH — catches Store/WindowsApps, Program Files, Scoop, Winget!)
    addr x0, s_exe_pwsh
    mov  x1, sp
    mov  w2, 256
    bl   _wapp_find_on_path
    cbnz w0, .add_pwsh7_path
    addr x0, s_prof_pwsh7_cmd
    bl   _wapp_file_exists
    cbz  w0, .chk_winps
    mov  x0, x19
    addr x1, s_prof_pwsh7_nm
    addr x2, s_prof_pwsh7_cmd
    mov  x3, 0
    movi w4, prof.PROF_COL_BLUE
    mov  w5, prof.PROF_KIND_PWSH
    bl   prof.profiles_add
    b    .chk_winps
.add_pwsh7_path:
    mov  x0, x19
    addr x1, s_prof_pwsh7_nm
    mov  x2, sp
    mov  x3, 0
    movi w4, prof.PROF_COL_BLUE
    mov  w5, prof.PROF_KIND_PWSH
    bl   prof.profiles_add

.chk_winps:
    // 2. Windows PowerShell
    addr x0, s_prof_winps_cmd
    bl   _wapp_file_exists
    cbz  w0, .chk_cmd
    mov  x0, x19
    addr x1, s_prof_winps_nm
    addr x2, s_prof_winps_cmd
    mov  x3, 0
    movi w4, prof.PROF_COL_INDIGO
    mov  w5, prof.PROF_KIND_PWSH
    bl   prof.profiles_add

.chk_cmd:
    // 3. Command Prompt (always available on Windows)
    mov  x0, x19
    addr x1, s_prof_cmd_nm
    addr x2, s_prof_cmd_cmd
    mov  x3, 0
    movi w4, prof.PROF_COL_GRAPHITE
    mov  w5, prof.PROF_KIND_CMD
    bl   prof.profiles_add

    // 4. WSL Distros (dynamic discovery via wsl.exe --list --quiet UTF-16LE)
    addr x0, s_prof_wsl_bin
    bl   _wapp_file_exists
    cbz  w0, .chk_gitb
    mov  x0, x19
    bl   _wapp_discover_wsl
    cbnz w0, .chk_gitb
    mov  x0, x19
    addr x1, s_prof_wsl_nm
    addr x2, s_prof_wsl_cmd
    mov  x3, 0
    movi w4, prof.PROF_COL_AMBER
    mov  w5, prof.PROF_KIND_WSL
    bl   prof.profiles_add

.chk_gitb:
    // 5. Git Bash (Program Files, Scoop, LocalAppData)
    addr x0, s_prof_gitb1_cmd
    bl   _wapp_file_exists
    cbnz w0, .add_gitb1
    addr x0, s_prof_gitb2_cmd
    bl   _wapp_file_exists
    cbnz w0, .add_gitb2
    addr x0, s_env_userprof
    addr x1, s_suf_scoop_git
    mov  x2, sp
    mov  w3, 256
    bl   _wapp_join_env_path
    cbnz w0, .add_gitb_buf
    addr x0, s_env_localapp
    addr x1, s_suf_local_git
    mov  x2, sp
    mov  w3, 256
    bl   _wapp_join_env_path
    cbz  w0, .chk_vs
.add_gitb_buf:
    mov  x0, x19
    addr x1, s_prof_gitb_nm
    mov  x2, sp
    mov  x3, 0
    movi w4, prof.PROF_COL_CORAL
    mov  w5, prof.PROF_KIND_GITBASH
    bl   prof.profiles_add
    b    .chk_vs
.add_gitb1:
    mov  x0, x19
    addr x1, s_prof_gitb_nm
    addr x2, s_prof_gitb1_cmd
    mov  x3, 0
    movi w4, prof.PROF_COL_CORAL
    mov  w5, prof.PROF_KIND_GITBASH
    bl   prof.profiles_add
    b    .chk_vs
.add_gitb2:
    mov  x0, x19
    addr x1, s_prof_gitb_nm
    addr x2, s_prof_gitb2_cmd
    mov  x3, 0
    movi w4, prof.PROF_COL_CORAL
    mov  w5, prof.PROF_KIND_GITBASH
    bl   prof.profiles_add

.chk_vs:
    // 6. Visual Studio Developer Command Prompt (VS 18 / VS 2022) — double-NUL string list (PIC!)
    addr x20, vs_devcmd_list
.vs_cmd_lp:
    ldrb w9, [x20]
    cbz  w9, .chk_vs_ps
    mov  x0, x20
    bl   _wapp_file_exists
    cbnz w0, .add_vs_cmd
.vs_cmd_skip:
    ldrb w9, [x20], 1
    cbnz w9, .vs_cmd_skip
    b    .vs_cmd_lp
.add_vs_cmd:
    // Build `cmd.exe /k "<VsDevCmd.bat>"` into sp+256
    add  x10, sp, 256
    addr x11, s_vs_cmd_pfx
.vsc_p1:
    ldrb w9, [x11], 1
    cbz  w9, .vsc_p2_init
    strb w9, [x10], 1
    b    .vsc_p1
.vsc_p2_init:
    mov  x11, x20
.vsc_p2:
    ldrb w9, [x11], 1
    cbz  w9, .vsc_p3
    strb w9, [x10], 1
    b    .vsc_p2
.vsc_p3:
    mov  w9, '"'
    strb w9, [x10], 1
    strb wzr, [x10]
    mov  x0, x19
    addr x1, s_prof_vscmd_nm
    add  x2, sp, 256
    mov  x3, 0
    movi w4, prof.PROF_COL_INDIGO
    mov  w5, prof.PROF_KIND_CMD
    bl   prof.profiles_add

.chk_vs_ps:
    // 7. Visual Studio Developer PowerShell (VS 18 / VS 2022) — double-NUL string list (PIC!)
    addr x20, vs_devps_list
.vs_ps_lp:
    ldrb w9, [x20]
    cbz  w9, .chk_msys
    mov  x0, x20
    bl   _wapp_file_exists
    cbnz w0, .add_vs_ps
.vs_ps_skip:
    ldrb w9, [x20], 1
    cbnz w9, .vs_ps_skip
    b    .vs_ps_lp
.add_vs_ps:
    add  x10, sp, 256
    addr x11, s_vs_ps_pfx
.vsp_p1:
    ldrb w9, [x11], 1
    cbz  w9, .vsp_p2_init
    strb w9, [x10], 1
    b    .vsp_p1
.vsp_p2_init:
    mov  x11, x20
.vsp_p2:
    ldrb w9, [x11], 1
    cbz  w9, .vsp_p3
    strb w9, [x10], 1
    b    .vsp_p2
.vsp_p3:
    mov  w9, '"'
    strb w9, [x10], 1
    strb wzr, [x10]
    mov  x0, x19
    addr x1, s_prof_vsps_nm
    add  x2, sp, 256
    mov  x3, 0
    movi w4, prof.PROF_COL_INDIGO
    mov  w5, prof.PROF_KIND_PWSH
    bl   prof.profiles_add

.chk_msys:
    // 8. MSYS2 Bash
    addr x0, s_prof_msys_cmd
    bl   _wapp_file_exists
    cbz  w0, .chk_cyg
    mov  x0, x19
    addr x1, s_prof_msys_nm
    addr x2, s_prof_msys_cmd
    mov  x3, 0
    movi w4, prof.PROF_COL_INDIGO
    mov  w5, prof.PROF_KIND_SHELL
    bl   prof.profiles_add

.chk_cyg:
    // 9. Cygwin Bash
    addr x0, s_prof_cyg_cmd
    bl   _wapp_file_exists
    cbz  w0, .chk_nu
    mov  x0, x19
    addr x1, s_prof_cyg_nm
    addr x2, s_prof_cyg_cmd
    mov  x3, 0
    movi w4, prof.PROF_COL_EMERALD
    mov  w5, prof.PROF_KIND_SHELL
    bl   prof.profiles_add

.chk_nu:
    // 10. Nushell (PATH or Program Files)
    addr x0, s_exe_nu
    mov  x1, sp
    mov  w2, 256
    bl   _wapp_find_on_path
    cbnz w0, .add_nu_buf
    addr x0, s_prof_nu_cmd
    bl   _wapp_file_exists
    cbz  w0, .done
    mov  x0, x19
    addr x1, s_prof_nu_nm
    addr x2, s_prof_nu_cmd
    mov  x3, 0
    movi w4, prof.PROF_COL_EMERALD
    mov  w5, prof.PROF_KIND_SHELL
    bl   prof.profiles_add
    b    .done
.add_nu_buf:
    mov  x0, x19
    addr x1, s_prof_nu_nm
    mov  x2, sp
    mov  x3, 0
    movi w4, prof.PROF_COL_EMERALD
    mov  w5, prof.PROF_KIND_SHELL
    bl   prof.profiles_add

.done:
    add  sp, sp, 512
    ldp  x21, x22, [sp, 32]
    ldp  x19, x20, [sp, 16]
    ldp  x29, x30, [sp], 48
    ret

// _wapp_launch_profile_tab(x0=WinAppState*, w1=prof_idx)
// Spawns a brand-new tab running the chosen profile's command & starting directory!
align 4
_wapp_launch_profile_tab:
    stp  x29, x30, [sp, -48]!
    mov  x29, sp
    stp  x19, x20, [sp, 16]
    str  x21, [sp, 32]
    sub  sp, sp, 16                     // crect

    mov  x19, x0
    movi x10, WinAppState.profiles
    add  x0, x19, x10
    bl   prof.profiles_get
    cbz  x0, .done
    mov  x20, x0                        // Profile*

    mov  x0, x19
    mov  x1, sp
    bl   _wapp_content_rect
    mov  x0, sp
    movi x10, WinAppState.scale
    ldr  w1, [x19, x10]
    ldr  w2, [x19, wdisp.WinDisplay.dpi]
    movi x10, WinAppState.prefs
    add  x3, x19, x10
    bl   _wapp_pane_dims                // w0=cols, w1=rows
    mov  w2, w1
    mov  w1, w0
    mov  x0, x19
    add  x3, x20, prof.Profile.cmd
    bl   _wapp_spawn_pane
    cmp  w0, 0
    b.lt .done
    mov  w21, w0
    movi x10, WinAppState.layout
    add  x0, x19, x10
    mov  w1, w21
    bl   lay.layout_add_tab
    cmp  w0, 0
    b.lt .done
    mov  x0, x19
    bl   _wapp_sync_sizes
    mov  x0, x19
    bl   _wapp_sync_window_title
.done:
    add  sp, sp, 16
    ldr  x21, [sp, 32]
    ldp  x19, x20, [sp, 16]
    ldp  x29, x30, [sp], 48
    ret

// _wapp_load_mut(x0=WinAppState*, x1=SettingsMut* out)
align 4
_wapp_load_mut:
    movi x10, WinAppState.ui_style
    ldr  w9, [x0, x10]
    str  w9, [x1, settings.SettingsMut.ui_style]
    movi x10, WinAppState.ui_flags
    ldr  w9, [x0, x10]
    str  w9, [x1, settings.SettingsMut.ui_flags]
    movi x10, WinAppState.bg_alpha
    ldr  w9, [x0, x10]
    str  w9, [x1, settings.SettingsMut.bg_alpha]
    movi x10, WinAppState.scale
    ldr  w9, [x0, x10]
    str  w9, [x1, settings.SettingsMut.scale]
    movi x10, WinAppState.profiles
    add  x9, x0, x10
    str  x9, [x1, settings.SettingsMut.profiles]
    mov  w9, -1
    str  w9, [x1, settings.SettingsMut.launch_idx]
    movi x10, WinAppState.prefs
    add  x9, x0, x10
    str  x9, [x1, settings.SettingsMut.prefs]
    movi x10, WinAppState.fonts
    add  x9, x0, x10
    str  x9, [x1, settings.SettingsMut.fonts]
    ret

// _wapp_commit_mut(x0=WinAppState*, x1=SettingsMut*, w2=chg_flags)
align 4
_wapp_commit_mut:
    stp  x29, x30, [sp, -64]!
    mov  x29, sp
    stp  x19, x20, [sp, 16]
    stp  x21, x22, [sp, 32]
    str  x23, [sp, 48]
    mov  x19, x0
    mov  w20, w2
    mov  x23, x1

    ldr  w9, [x1, settings.SettingsMut.ui_style]
    movi x10, WinAppState.ui_style
    str  w9, [x19, x10]
    ldr  w11, [x1, settings.SettingsMut.ui_flags]
    movi x10, WinAppState.ui_flags
    str  w11, [x19, x10]
    ldr  w12, [x1, settings.SettingsMut.bg_alpha]
    movi x10, WinAppState.bg_alpha
    str  w12, [x19, x10]
    ldr  w13, [x1, settings.SettingsMut.scale]
    movi x10, WinAppState.scale
    str  w13, [x19, x10]

    movi x10, WinAppState.layout
    add  x0, x19, x10
    mov  w1, w9
    bl   lay.layout_set_style
    movi x10, WinAppState.layout
    add  x0, x19, x10
    movi x10, WinAppState.ui_flags
    ldr  w1, [x19, x10]
    bl   lay.layout_set_ui_flags

    movi x10, WinAppState.surf
    add  x10, x19, x10
    movi x11, WinAppState.ui_flags
    ldr  w1, [x19, x11]
    str  w1, [x10, abi.Surface.reserved]

    tst  w20, settings.SETTINGS_CHG_FONT
    b.eq .chk_sync_w
    movi x10, WinAppState.fonts
    add  x9, x19, x10
    ldr  w11, [x9, abi.FontCatalog.selected]
    cmn  w11, 1                         // 0xFFFFFFFF = custom_path
    b.ne .font_by_idx
    movi x10, WinAppState.font_atlas
    add  x0, x19, x10
    movi x12, abi.FontCatalog.custom_path
    add  x1, x9, x12
    bl   wfont.win_font_load_custom
    b    .chk_sync_w
.font_by_idx:
    ldr  w12, [x9, abi.FontCatalog.count]
    cmp  w11, w12
    b.hs .chk_sync_w
    mov  w12, abi.FontEntry.SIZE
    umull x13, w11, w12
    add  x1, x9, abi.FontCatalog.items
    add  x1, x1, x13                    // FontEntry*
    movi x10, WinAppState.font_atlas
    add  x0, x19, x10                   // FontAtlas*
    bl   wfont.win_font_load_entry

.chk_sync_w:
    tst  w20, settings.SETTINGS_CHG_SYNC
    b.eq .no_sync
    mov  x0, x19
    bl   _wapp_sync_sizes
    // Refresh formatted multi-pane titles for all tabs (reflects Multi-Pane Name changes live!)
    movi x9, WinAppState.layout
    add  x9, x19, x9
    ldr  w22, [x9, lay.LayoutState.tab_count]
    mov  w21, 0
.rt_lp:
    cmp  w21, w22
    b.hs .rt_done
    mov  x0, x19
    mov  w1, w21
    bl   _wapp_refresh_tab_title
    add  w21, w21, 1
    b    .rt_lp
.rt_done:
    mov  x0, x19
    bl   _wapp_sync_window_title
.no_sync:
    tst  w20, settings.SETTINGS_CHG_LAUNCH
    b.eq .chk_paint
    ldr  w1, [x23, settings.SettingsMut.launch_idx]
    cmp  w1, 0
    b.lt .chk_paint
    mov  x0, x19
    bl   _wapp_launch_profile_tab
.chk_paint:
    tst  w20, settings.SETTINGS_CHG_PAINT
    b.eq .done
    mov  w9, 1
    movi x10, WinAppState.full_repaint
    str  w9, [x19, x10]
    movi x10, WinAppState.need_paint
    str  w9, [x19, x10]
.done:
    ldr  x23, [sp, 48]
    ldp  x21, x22, [sp, 32]
    ldp  x19, x20, [sp, 16]
    ldp  x29, x30, [sp], 64
    ret

// _wapp_handle_event(x0=WinAppState*, x1=abi.InputEvent*)
align 4
_wapp_handle_event:
    stp  x29, x30, [sp, -48]!
    mov  x29, sp
    stp  x19, x20, [sp, 16]
    str  x21, [sp, 32]

    mov  x19, x0
    mov  x20, x1
    sub  sp, sp, 80                     // +0 crect(16B), +16 hit_id(4B), +20 hit_kind(4B), +24 new_hov(4B), +32 SettingsMut(48B)

    ldr  w9, [x20, abi.InputEvent.kind]
    cmp  w9, abi.EV_CLOSE
    b.eq .ev_close
    cmp  w9, abi.EV_FOCUS
    b.eq .ev_focus
    cmp  w9, abi.EV_RESIZE
    b.eq .ev_resize
    cmp  w9, abi.EV_POINTER_MOTION
    b.eq .ev_motion
    cmp  w9, abi.EV_POINTER_BUTTON
    b.eq .ev_button
    cmp  w9, abi.EV_POINTER_AXIS
    b.eq .ev_axis
    cmp  w9, abi.EV_KEY
    b.eq .ev_key
    b    .done

.ev_close:
    movi x10, WinAppState.running
    str  wzr, [x19, x10]
    b    .done

.ev_focus:
    ldr  w9, [x20, abi.InputEvent.flags]
    cmp  w9, 0
    cset w9, ne
    movi x10, WinAppState.focused
    str  w9, [x19, x10]
    mov  w9, 1
    movi x10, WinAppState.blink_on
    str  w9, [x19, x10]
    bl   w32.win_now_mono_ms
    movi x10, WinAppState.last_blink_ms
    str  x0, [x19, x10]
    mov  w9, 1
    movi x10, WinAppState.full_repaint
    str  w9, [x19, x10]
    movi x10, WinAppState.need_paint
    str  w9, [x19, x10]
    b    .done

.ev_resize:
    // Refresh DPI bits in ui_flags if monitor DPI changed (WM_DPICHANGED)
    ldr  w9, [x20, abi.InputEvent.c]
    cmp  w9, 96
    b.lo .rsz_dims
    and  w9, w9, 0x1FF
    movi x10, WinAppState.ui_flags
    ldr  w11, [x19, x10]
    movi x12, 0xFE00FFFF
    and  w11, w11, w12
    orr  w11, w11, w9, lsl abi.UI_DPI_SHIFT
    str  w11, [x19, x10]
    movi x10, WinAppState.layout
    add  x0, x19, x10
    mov  w1, w11
    bl   lay.layout_set_ui_flags
.rsz_dims:
    ldr  w1, [x20, abi.InputEvent.a]
    ldr  w2, [x20, abi.InputEvent.b]
    cmp  w1, 1
    b.lt .done
    cmp  w2, 1
    b.lt .done
    mov  x0, x19
    bl   _wapp_ensure_surface
    cmp  x0, 0
    b.lt .done
    movi x10, WinAppState.test_card
    ldr  w9, [x19, x10]
    cbnz w9, .rsz_paint
    mov  x0, x19
    bl   _wapp_sync_sizes
.rsz_paint:
    mov  w9, 1
    movi x10, WinAppState.full_repaint
    str  w9, [x19, x10]
    movi x10, WinAppState.need_paint
    str  w9, [x19, x10]
    b    .done

.ev_motion:
    // If Settings panel is open, route motion to Settings (hover + opacity slider drag)
    movi x10, WinAppState.settings
    add  x10, x19, x10
    ldr  w9, [x10, settings.SettingsState.open]
    cbz  w9, .mot_normal
    mov  x0, x19
    add  x1, sp, 32
    bl   _wapp_load_mut
    movi x10, WinAppState.surf
    add  x10, x19, x10
    ldr  w3, [x10, abi.Surface.width]
    ldr  w9, [x10, abi.Surface.height]
    orr  x3, x3, x9, lsl 32
    movi x10, WinAppState.settings
    add  x0, x19, x10
    ldr  w1, [x20, abi.InputEvent.a]
    ldr  w2, [x20, abi.InputEvent.b]
    add  x4, sp, 32
    bl   settings.settings_handle_motion
    cbz  w0, .done
    mov  x0, x19
    add  x1, sp, 32
    mov  w2, settings.SETTINGS_CHG_PAINT
    bl   _wapp_commit_mut
    b    .done

.mot_normal:
    str  wzr, [sp, 24]                  // new_hov = 0
    str  wzr, [sp, 20]                  // hit_kind = HIT_NONE
    mov  w9, -1
    str  w9, [sp, 28]                   // new_hov_pane_id = -1 (uses 4B at +28)
    str  wzr, [sp, 32]                  // new_hov_pane_act = 0 (reuses +32 since Settings closed)
    movi x9, WinAppState.layout
    add  x0, x19, x9
    bl   lay.layout_header_h
    mov  w21, w0                        // scaled hdr_h

    ldr  w9, [x20, abi.InputEvent.a]
    ldr  w10, [x20, abi.InputEvent.b]
    cmp  w9, 0
    b.lt .mot_cmp
    cmp  w10, 0
    b.lt .mot_cmp
    cmp  w10, w21
    b.ge .mot_hit_pane

    // Traffic light hover cluster (only when !WIN_METRO; scaled cleanly with hdr_h)
    movi x11, WinAppState.ui_flags
    ldr  w11, [x19, x11]
    tst  w11, abi.UI_FLAG_WIN_METRO
    b.ne .mot_hit
    lsl  w12, w21, 1                    // ~2 * hdr_h (~120px at 150%)
    cmp  w9, w12
    b.gt .mot_hit
    mov  w11, paint.PAINT_CHROME_HOVER_TL
    str  w11, [sp, 24]

.mot_hit:
.mot_hit_pane:
    mov  x0, x19
    mov  x1, sp
    bl   _wapp_content_rect
    movi x9, WinAppState.layout
    add  x0, x19, x9
    ldr  w1, [x20, abi.InputEvent.a]
    ldr  w2, [x20, abi.InputEvent.b]
    mov  x3, sp
    add  x4, sp, 16
    bl   lay.layout_hit_test
    str  w0, [sp, 20]

    cmp  w0, abi.HIT_TAB_ITEM
    b.eq .mot_htab
    cmp  w0, abi.HIT_TAB_CLOSE
    b.eq .mot_htab
    cmp  w0, abi.HIT_TAB_NEW
    b.eq .mot_hnew
    cmp  w0, abi.HIT_SETTINGS
    b.eq .mot_hset
    cmp  w0, abi.HIT_WIN_MIN
    b.eq .mot_hmin
    cmp  w0, abi.HIT_WIN_MAX
    b.eq .mot_hmax
    cmp  w0, abi.HIT_WIN_CLOSE
    b.eq .mot_hcls
    cmp  w0, abi.HIT_PANE
    b.eq .mot_hpane
    cmp  w0, abi.HIT_PANE_SPLIT_V
    b.lo .mot_cmp
    cmp  w0, abi.HIT_PANE_CLOSE
    b.hi .mot_cmp
    // Hovering one of the 4 Rex pane header action icons (1..4)!
    sub  w9, w0, abi.HIT_PANE_SPLIT_V - 1
    str  w9, [sp, 32]                   // new_hov_pane_act (1..4)
    ldr  w9, [sp, 16]                   // pane_id
    str  w9, [sp, 28]                   // new_hov_pane_id
    b    .mot_cmp

.mot_hpane:
    // Rex Focus Follows Mouse (PREF_FOCUS_MOUSE): auto-focus hovered split pane!
    movi x10, WinAppState.prefs
    add  x10, x19, x10
    ldr  w9, [x10, abi.RotomPrefs.flags]
    tst  w9, abi.PREF_FOCUS_MOUSE
    b.eq .mot_cmp
    movi x10, WinAppState.layout
    add  x0, x19, x10
    bl   lay.layout_active_pane
    ldr  w1, [sp, 16]
    cmp  w0, w1
    b.eq .mot_cmp
    movi x10, WinAppState.layout
    add  x0, x19, x10
    bl   lay.layout_set_active_pane
    mov  w9, 1
    movi x10, WinAppState.full_repaint
    str  w9, [x19, x10]
    movi x10, WinAppState.need_paint
    str  w9, [x19, x10]
    b    .mot_cmp

.mot_hnew:
    ldr  w9, [sp, 24]
    orr  w9, w9, paint.PAINT_CHROME_HOVER_NEW
    str  w9, [sp, 24]
    b    .mot_cmp
.mot_hset:
    ldr  w9, [sp, 24]
    orr  w9, w9, paint.PAINT_CHROME_HOVER_SETTINGS
    str  w9, [sp, 24]
    b    .mot_cmp
.mot_hmin:
    ldr  w9, [sp, 24]
    orr  w9, w9, paint.PAINT_CHROME_HOVER_MIN
    str  w9, [sp, 24]
    b    .mot_cmp
.mot_hmax:
    ldr  w9, [sp, 24]
    orr  w9, w9, paint.PAINT_CHROME_HOVER_MAX
    str  w9, [sp, 24]
    b    .mot_cmp
.mot_hcls:
    ldr  w9, [sp, 24]
    orr  w9, w9, paint.PAINT_CHROME_HOVER_CLOSE
    str  w9, [sp, 24]
    b    .mot_cmp

.mot_htab:
    ldr  w9, [sp, 16]
    add  w9, w9, 1
    lsl  w9, w9, paint.PAINT_CHROME_HOVER_TAB_SHIFT
    ldr  w10, [sp, 24]
    orr  w10, w10, w9
    str  w10, [sp, 24]

.mot_cmp:
    mov  w12, 0                         // changed = 0
    ldr  w9, [sp, 24]
    movi x10, WinAppState.hover_chrome
    ldr  w11, [x19, x10]
    cmp  w9, w11
    b.eq .mot_cmp_pa
    str  w9, [x19, x10]
    mov  w12, 1
.mot_cmp_pa:
    ldr  w9, [sp, 28]
    movi x10, WinAppState.hover_pane_id
    ldr  w11, [x19, x10]
    cmp  w9, w11
    b.eq .mot_cmp_pa2
    str  w9, [x19, x10]
    mov  w12, 1
.mot_cmp_pa2:
    ldr  w9, [sp, 32]
    movi x10, WinAppState.hover_pane_act
    ldr  w11, [x19, x10]
    cmp  w9, w11
    b.eq .mot_cmp_done
    str  w9, [x19, x10]
    mov  w12, 1
.mot_cmp_done:
    cbz  w12, .mot_cur
    mov  w9, 1
    movi x10, WinAppState.full_repaint
    str  w9, [x19, x10]
    movi x10, WinAppState.need_paint
    str  w9, [x19, x10]

.mot_cur:
    // Cursor shape: resize edge -> header controls -> terminal text
    ldr  w0, [x20, abi.InputEvent.a]
    ldr  w1, [x20, abi.InputEvent.b]
    movi x10, WinAppState.surf
    add  x10, x19, x10
    ldr  w2, [x10, abi.Surface.width]
    ldr  w3, [x10, abi.Surface.height]
    ldr  w4, [x19, wdisp.WinDisplay.win_state]
    bl   lay.layout_hit_resize_edge
    cbz  w0, .mot_no_edge

    cmp  w0, abi.EDGE_TOP_LEFT
    b.eq .c_nwse
    cmp  w0, abi.EDGE_BOTTOM_RIGHT
    b.eq .c_nwse
    cmp  w0, abi.EDGE_TOP_RIGHT
    b.eq .c_nesw
    cmp  w0, abi.EDGE_BOTTOM_LEFT
    b.eq .c_nesw
    cmp  w0, abi.EDGE_LEFT
    b.eq .c_ew
    cmp  w0, abi.EDGE_RIGHT
    b.eq .c_ew
    mov  w2, abi.CURSOR_SHAPE_NS
    b    .apply_cur
.c_nwse:
    mov  w2, abi.CURSOR_SHAPE_NWSE
    b    .apply_cur
.c_nesw:
    mov  w2, abi.CURSOR_SHAPE_NESW
    b    .apply_cur
.c_ew:
    mov  w2, abi.CURSOR_SHAPE_EW
    b    .apply_cur

.mot_no_edge:
    ldr  w9, [sp, 20]
    cmp  w9, abi.HIT_PANE_SPLIT_V
    b.lo .mot_chk_hdr
    cmp  w9, abi.HIT_PANE_CLOSE
    b.ls .c_ptr
.mot_chk_hdr:
    ldr  w9, [x20, abi.InputEvent.b]
    cmp  w9, w21
    b.ge .c_text
    ldr  w9, [sp, 20]
    cmp  w9, abi.HIT_TAB_ITEM
    b.eq .c_ptr
    cmp  w9, abi.HIT_TAB_CLOSE
    b.eq .c_ptr
    cmp  w9, abi.HIT_TAB_NEW
    b.eq .c_ptr
    cmp  w9, abi.HIT_WIN_CLOSE
    b.eq .c_ptr
    cmp  w9, abi.HIT_WIN_MIN
    b.eq .c_ptr
    cmp  w9, abi.HIT_WIN_MAX
    b.eq .c_ptr
    cmp  w9, abi.HIT_SETTINGS
    b.eq .c_ptr
    mov  w2, abi.CURSOR_SHAPE_DEFAULT
    b    .apply_cur
.c_ptr:
    mov  w2, abi.CURSOR_SHAPE_POINTER
    b    .apply_cur
.c_text:
    mov  w2, abi.CURSOR_SHAPE_TEXT

.apply_cur:
    movi x10, WinAppState.last_cursor
    ldr  w9, [x19, x10]
    cmp  w2, w9
    b.eq .done
    str  w2, [x19, x10]
    mov  x0, x19
    mov  w1, abi.WIN_OP_SET_CURSOR
    bl   wdisp.win_disp_window_op
    b    .done

.ev_button:
    // Release stops any active Settings opacity slider drag
    ldr  w9, [x20, abi.InputEvent.flags]
    tst  w9, abi.EVF_RELEASE
    b.eq .btn_press
    movi x10, WinAppState.settings
    add  x10, x19, x10
    str  wzr, [x10, settings.SettingsState.dragging_alpha]
    b    .done

.btn_press:
    ldr  w9, [x20, abi.InputEvent.c]
    cmp  w9, abi.BTN_LEFT
    b.ne .done

    // If Settings modal is open, route click to Settings panel
    movi x10, WinAppState.settings
    add  x10, x19, x10
    ldr  w9, [x10, settings.SettingsState.open]
    cbz  w9, .btn_resize_chk
    mov  x0, x19
    add  x1, sp, 32
    bl   _wapp_load_mut
    movi x10, WinAppState.surf
    add  x10, x19, x10
    ldr  w3, [x10, abi.Surface.width]
    ldr  w9, [x10, abi.Surface.height]
    orr  x3, x3, x9, lsl 32
    movi x10, WinAppState.settings
    add  x0, x19, x10
    ldr  w1, [x20, abi.InputEvent.a]
    ldr  w2, [x20, abi.InputEvent.b]
    add  x4, sp, 32
    bl   settings.settings_handle_click
    cbz  w0, .done
    mov  w2, w0
    mov  x0, x19
    add  x1, sp, 32
    bl   _wapp_commit_mut
    b    .done

.btn_resize_chk:
    // Check resize band first
    ldr  w0, [x20, abi.InputEvent.a]
    ldr  w1, [x20, abi.InputEvent.b]
    movi x10, WinAppState.surf
    add  x10, x19, x10
    ldr  w2, [x10, abi.Surface.width]
    ldr  w3, [x10, abi.Surface.height]
    ldr  w4, [x19, wdisp.WinDisplay.win_state]
    bl   lay.layout_hit_resize_edge
    cbz  w0, .btn_hit
    mov  w2, w0
    mov  x0, x19
    mov  w1, abi.WIN_OP_START_RESIZE
    bl   wdisp.win_disp_window_op
    b    .done

.btn_hit:
    mov  x0, x19
    mov  x1, sp
    bl   _wapp_content_rect
    movi x9, WinAppState.layout
    add  x0, x19, x9
    ldr  w1, [x20, abi.InputEvent.a]
    ldr  w2, [x20, abi.InputEvent.b]
    mov  x3, sp
    add  x4, sp, 16
    bl   lay.layout_hit_test

    cmp  w0, abi.HIT_WIN_CLOSE
    b.eq .ev_close
    cmp  w0, abi.HIT_WIN_MIN
    b.eq .hit_min
    cmp  w0, abi.HIT_WIN_MAX
    b.eq .hit_max
    cmp  w0, abi.HIT_SETTINGS
    b.eq .hit_settings
    cmp  w0, abi.HIT_TITLE_DRAG
    b.eq .hit_drag
    cmp  w0, abi.HIT_TAB_NEW
    b.eq .hit_tnew
    cmp  w0, abi.HIT_TAB_ITEM
    b.eq .hit_titem
    cmp  w0, abi.HIT_TAB_CLOSE
    b.eq .hit_tclose
    cmp  w0, abi.HIT_PANE_SPLIT_V
    b.eq .hit_psplit_v
    cmp  w0, abi.HIT_PANE_SPLIT_H
    b.eq .hit_psplit_h
    cmp  w0, abi.HIT_PANE_ZOOM
    b.eq .hit_pzoom
    cmp  w0, abi.HIT_PANE_CLOSE
    b.eq .hit_pclose
    cmp  w0, abi.HIT_PANE
    b.eq .hit_pane
    b    .done

.hit_min:
    mov  x0, x19
    mov  w1, abi.WIN_OP_MINIMIZE
    mov  w2, 0
    bl   wdisp.win_disp_window_op
    b    .done

.hit_max:
    mov  x0, x19
    mov  w1, abi.WIN_OP_TOGGLE_MAX
    mov  w2, 0
    bl   wdisp.win_disp_window_op
    b    .done

.hit_settings:
    mov  x0, x19
    mov  w1, abi.ACT_SETTINGS_TOGGLE
    bl   _wapp_handle_action
    b    .done

.hit_drag:
    bl   w32.win_now_mono_ms
    movi x10, WinAppState.last_title_click_ms
    ldr  x9, [x19, x10]
    cbz  x9, .drag_single
    sub  x11, x0, x9
    cmp  x11, 350
    b.hi .drag_single
    str  xzr, [x19, x10]
    b    .hit_max
.drag_single:
    str  x0, [x19, x10]
    mov  x0, x19
    mov  w1, abi.WIN_OP_START_MOVE
    mov  w2, 0
    bl   wdisp.win_disp_window_op
    b    .done

.hit_tnew:
    mov  x0, x19
    mov  w1, abi.ACT_TAB_NEW
    bl   _wapp_handle_action
    b    .done

.hit_titem:
    movi x9, WinAppState.layout
    add  x0, x19, x9
    ldr  w1, [sp, 16]
    bl   lay.layout_set_active_tab
    cbnz w0, .done
    mov  x0, x19
    bl   _wapp_sync_sizes
    mov  x0, x19
    bl   _wapp_sync_window_title
    mov  w9, 1
    movi x10, WinAppState.full_repaint
    str  w9, [x19, x10]
    movi x10, WinAppState.need_paint
    str  w9, [x19, x10]
    b    .done

.hit_tclose:
    mov  x0, x19
    ldr  w1, [sp, 16]
    bl   _wapp_close_tab
    b    .done

.hit_psplit_v:
    movi x9, WinAppState.layout
    add  x0, x19, x9
    ldr  w1, [sp, 16]
    bl   lay.layout_set_active_pane
    mov  x0, x19
    mov  w1, abi.ACT_SPLIT_RIGHT
    bl   _wapp_handle_action
    b    .done

.hit_psplit_h:
    movi x9, WinAppState.layout
    add  x0, x19, x9
    ldr  w1, [sp, 16]
    bl   lay.layout_set_active_pane
    mov  x0, x19
    mov  w1, abi.ACT_SPLIT_DOWN
    bl   _wapp_handle_action
    b    .done

.hit_pzoom:
    movi x9, WinAppState.layout
    add  x0, x19, x9
    ldr  w1, [sp, 16]
    bl   lay.layout_set_active_pane
    mov  x0, x19
    mov  w1, abi.ACT_PANE_ZOOM
    bl   _wapp_handle_action
    b    .done

.hit_pclose:
    movi x9, WinAppState.layout
    add  x0, x19, x9
    ldr  w1, [sp, 16]
    bl   lay.layout_set_active_pane
    mov  x0, x19
    mov  w1, abi.ACT_PANE_CLOSE
    bl   _wapp_handle_action
    b    .done

.hit_pane:
    movi x9, WinAppState.layout
    add  x0, x19, x9
    ldr  w1, [sp, 16]
    bl   lay.layout_set_active_pane
    cbnz w0, .done
    mov  x0, x19
    bl   _wapp_sync_window_title
    mov  w9, 1
    movi x10, WinAppState.full_repaint
    str  w9, [x19, x10]
    movi x10, WinAppState.need_paint
    str  w9, [x19, x10]
    b    .done

.ev_axis:
    ldr  w21, [x20, abi.InputEvent.a]
    cbz  w21, .done
    movi x9, WinAppState.layout
    add  x0, x19, x9
    bl   lay.layout_active_pane
    cmp  w0, 0
    b.lt .done
    mov  w1, w0
    mov  x0, x19
    bl   _wapp_pane_slot
    cbz  x0, .done
    movi x10, WinAppState.prefs
    add  x10, x19, x10
    ldr  w1, [x10, abi.RotomPrefs.scroll_lines]
    cmp  w1, 1
    b.hs .ax_sl_ok
    mov  w1, WAPP_SCROLL_LINES
.ax_sl_ok:
    cmp  w21, 0
    b.lt .ax_go
    neg  w1, w1
.ax_go:
    add  x0, x0, WinPaneSlot.scr
    bl   scr.screen_scroll_view
    mov  w9, 1
    movi x10, WinAppState.need_paint
    str  w9, [x19, x10]
    b    .done

.ev_key:
    ldr  w9, [x20, abi.InputEvent.flags]
    tst  w9, abi.EVF_RELEASE
    b.ne .done
    // If Settings panel is open, route keys to Settings keyboard navigation
    movi x10, WinAppState.settings
    add  x10, x19, x10
    ldr  w9, [x10, settings.SettingsState.open]
    cbz  w9, .key_norm
    mov  x0, x19
    add  x1, sp, 32
    bl   _wapp_load_mut
    movi x10, WinAppState.settings
    add  x0, x19, x10
    ldr  w1, [x20, abi.InputEvent.a]
    ldr  w2, [x20, abi.InputEvent.b]
    add  x3, sp, 32
    bl   settings.settings_handle_key
    cbz  w0, .done
    mov  w2, w0
    mov  x0, x19
    add  x1, sp, 32
    bl   _wapp_commit_mut
    b    .done

.key_norm:
    ldr  w0, [x20, abi.InputEvent.a]
    ldr  w1, [x20, abi.InputEvent.b]
    bl   keys.keys_lookup_action
    cbz  w0, .key_pty
    mov  w1, w0
    mov  x0, x19
    bl   _wapp_handle_action
    b    .done
.key_pty:
    mov  x0, x19
    ldr  w1, [x20, abi.InputEvent.a]
    ldr  w2, [x20, abi.InputEvent.b]
    ldr  w3, [x20, abi.InputEvent.c]
    bl   _wapp_send_key

.done:
    add  sp, sp, 80
    ldr  x21, [sp, 32]
    ldp  x19, x20, [sp, 16]
    ldp  x29, x30, [sp], 48
    ret

// _wapp_drain_pane(x0=WinAppState*, w1=pane_id) -> w0=1 if EOF else 0
align 4
_wapp_drain_pane:
    stp  x29, x30, [sp, -64]!
    mov  x29, sp
    stp  x19, x20, [sp, 16]
    stp  x21, x22, [sp, 32]
    stp  x23, x24, [sp, 48]

    mov  x19, x0
    mov  w20, w1
    bl   _wapp_pane_slot
    cbz  x0, .ret_zero
    mov  x21, x0                        // WinPaneSlot*

    movi x22, WAPP_PTY_BUDGET           // remaining byte budget
    mov  w23, 0                         // closed
    mov  w24, 0                         // got_any
.lp:
    cbz  w22, .finish
    mov  w2, w22
    cmp  w2, WAPP_READ_CAP
    b.ls .chk_ok
    mov  w2, WAPP_READ_CAP
.chk_ok:
    add  x0, x21, WinPaneSlot.pty
    movi x9, WinAppState.read_buf
    add  x1, x19, x9
    bl   wpty.win_pty_read
    cmp  x0, 0
    b.gt .got_bytes
    b.eq .eof
    b    .finish                        // -EAGAIN -> idle

.eof:
    mov  w23, 1
    b    .finish

.got_bytes:
    mov  w24, 1
    sub  w22, w22, w0
    mov  x3, x0                         // len
    movi x9, WinPaneSlot.vt
    add  x0, x21, x9
    add  x1, x21, WinPaneSlot.scr
    movi x9, WinAppState.read_buf
    add  x2, x19, x9
    bl   vt.vt_feed

    // Flush VT replies (CPR/DA1/DSR) back to ConPTY
    ldr  w2, [x21, WinPaneSlot.scr + scr.Screen.reply_len]
    cbz  w2, .chk_title
    str  wzr, [x21, WinPaneSlot.scr + scr.Screen.reply_len]
    add  x0, x21, WinPaneSlot.pty
    add  x1, x21, WinPaneSlot.scr + scr.Screen.reply_buf
    bl   wpty.win_pty_write

.chk_title:
    ldr  w9, [x21, WinPaneSlot.scr + scr.Screen.title_dirty]
    cbz  w9, .lp
    str  wzr, [x21, WinPaneSlot.scr + scr.Screen.title_dirty]
    // Recompute formatted multi-pane tab title & window title
    mov  x0, x19
    bl   _wapp_sync_window_title
    mov  w9, 1
    movi x10, WinAppState.full_repaint
    str  w9, [x19, x10]
    b    .lp

.finish:
    cbz  w24, .ret_c
    mov  w9, 1
    movi x10, WinAppState.need_paint
    str  w9, [x19, x10]
.ret_c:
    mov  w0, w23
    b    .done
.ret_zero:
    mov  w0, 0
.done:
    ldp  x23, x24, [sp, 48]
    ldp  x21, x22, [sp, 32]
    ldp  x19, x20, [sp, 16]
    ldp  x29, x30, [sp], 64
    ret

// _wapp_paint_and_present(x0=WinAppState*)
align 4
_wapp_paint_and_present:
    stp  x29, x30, [sp, -64]!
    mov  x29, sp
    stp  x19, x20, [sp, 16]
    stp  x21, x22, [sp, 32]
    stp  x23, x24, [sp, 48]

    mov  x19, x0
    movi x10, WinAppState.surf
    add  x20, x19, x10                  // Surface*
    ldr  x9, [x20, abi.Surface.pixels]
    cbz  x9, .done

    // Local buffers: +0 crect(16B), +16 placements(384B), +400 dividers(496B), +896 SettingsMut(48B)
    sub  sp, sp, 944

    movi x10, WinAppState.test_card
    ldr  w9, [x19, x10]
    cbz  w9, .paint_norm

    mov  w9, 1
    movi x10, WinAppState.full_repaint
    str  w9, [x19, x10]
    mov  x0, x20
    movi x10, WinAppState.bg_alpha
    ldr  w1, [x19, x10]
    bl   paint.paint_test_card
    b    .paint_frame

.paint_norm:
    // Sync ui_flags into Surface.reserved so paint_pane & paint_window_frame see live prefs
    movi x10, WinAppState.ui_flags
    ldr  w9, [x19, x10]
    str  w9, [x20, abi.Surface.reserved]

    // 1. Compute content rect & visible panes first so we know if any pane needs full_dirty promotion
    mov  x0, x19
    mov  x1, sp
    bl   _wapp_content_rect

    movi x10, WinAppState.layout
    add  x0, x19, x10
    mov  x1, sp
    add  x2, sp, 16
    mov  w3, abi.MAX_LEAVES_TAB
    bl   lay.layout_compute_panes
    mov  w21, w0                        // pane_count

    // Promote full_repaint = 1 if settings.open != 0 OR any visible pane has scr.full_dirty != 0
    // (guarantees paint_window_frame & settings scrim NEVER double-blend on partial cursor blinks!)
    movi x10, WinAppState.full_repaint
    ldr  w9, [x19, x10]
    cbnz w9, .do_chrome_and_divs
    movi x10, WinAppState.settings
    add  x10, x19, x10
    ldr  w9, [x10, settings.SettingsState.open]
    cbnz w9, .promote_full
    mov  w22, 0
.chk_fd_lp:
    cmp  w22, w21
    b.hs .skip_chrome
    mov  w9, abi.PanePlacement.SIZE
    mul  w9, w22, w9
    add  x23, sp, 16
    add  x23, x23, x9
    mov  x0, x19
    ldr  w1, [x23, abi.PanePlacement.pane_id]
    bl   _wapp_pane_slot
    cbz  x0, .chk_fd_nx
    ldr  w9, [x0, WinPaneSlot.scr + scr.Screen.full_dirty]
    cbnz w9, .promote_full
.chk_fd_nx:
    add  w22, w22, 1
    b    .chk_fd_lp
.promote_full:
    mov  w9, 1
    movi x10, WinAppState.full_repaint
    str  w9, [x19, x10]

.do_chrome_and_divs:
    // Forward active pane's OSC 7501 Program Status to RotomPrefs.prog_status for tab activity dot!
    movi x10, WinAppState.layout
    add  x0, x19, x10
    bl   lay.layout_active_pane
    mov  w11, abi.PROG_STATUS_IDLE
    cmp  w0, 0
    b.lt .ps_store
    mov  w1, w0
    mov  x0, x19
    bl   _wapp_pane_slot
    cbz  x0, .ps_store
    ldr  w11, [x0, WinPaneSlot.scr + scr.Screen.prog_status]
.ps_store:
    movi x10, WinAppState.prefs
    add  x10, x19, x10
    str  w11, [x10, abi.RotomPrefs.prog_status]

    // 2. Header / Tab bar (only on full frames!)
    mov  w3, paint.PAINT_CHROME_CSD
    movi x10, WinAppState.focused
    ldr  w9, [x19, x10]
    cbz  w9, .hc_hov
    orr  w3, w3, paint.PAINT_CHROME_FOCUSED
.hc_hov:
    movi x10, WinAppState.hover_chrome
    ldr  w9, [x19, x10]
    orr  w3, w3, w9
    ldr  w9, [x19, wdisp.WinDisplay.win_state]
    tst  w9, abi.WIN_STATE_MAXIMIZED
    b.eq .hc_set
    orr  w3, w3, paint.PAINT_CHROME_MAXIMIZED
.hc_set:
    movi x10, WinAppState.settings
    add  x10, x19, x10
    ldr  w9, [x10, settings.SettingsState.open]
    cbz  w9, .hc_st
    orr  w3, w3, paint.PAINT_CHROME_SETTINGS_OPEN
.hc_st:
    movi x10, WinAppState.ui_style
    ldr  w9, [x19, x10]
    orr  w3, w3, w9, lsl paint.PAINT_CHROME_STYLE_SHIFT

    mov  x0, x20
    movi x10, WinAppState.layout
    add  x1, x19, x10
    movi x10, WinAppState.bg_alpha
    ldr  w2, [x19, x10]
    bl   paint.paint_header_bar

    // 2b. Dividers (only on full frames!)
    movi x10, WinAppState.layout
    add  x0, x19, x10
    mov  x1, sp
    add  x2, sp, 400
    mov  w3, abi.MAX_NODES_PER_TAB
    bl   lay.layout_compute_dividers

    mov  w2, w0
    mov  x0, x20
    add  x1, sp, 400
    bl   paint.paint_dividers

.skip_chrome:
    // 3. Paint each visible pane
    mov  w22, 0
.pane_lp:
    cmp  w22, w21
    b.hs .paint_frame
    mov  w9, abi.PanePlacement.SIZE
    mul  w9, w22, w9
    add  x23, sp, 16
    add  x23, x23, x9                   // PanePlacement*

    mov  x0, x19
    ldr  w1, [x23, abi.PanePlacement.pane_id]
    bl   _wapp_pane_slot
    cbz  x0, .pane_nx
    mov  x24, x0                        // WinPaneSlot*

    // Mark previous & current cursor rows dirty
    ldr  w9, [x24, WinPaneSlot.last_cur_row]
    ldr  w10, [x24, WinPaneSlot.scr + scr.Screen.cur_row]
    cmp  w9, w10
    b.eq .cur_same
    cmp  w9, abi.MAX_ROWS
    b.hs .mk_new
    mov  w11, 1
    add  x12, x24, WinPaneSlot.scr + scr.Screen.dirty_rows
    strb w11, [x12, x9]
.mk_new:
    cmp  w10, abi.MAX_ROWS
    b.hs .st_cr
    mov  w11, 1
    add  x12, x24, WinPaneSlot.scr + scr.Screen.dirty_rows
    strb w11, [x12, x10]
.st_cr:
    str  w10, [x24, WinPaneSlot.last_cur_row]
.cur_same:

    mov  w4, 0
    ldr  w9, [x23, abi.PanePlacement.is_active]
    cbz  w9, .pf_foc
    orr  w4, w4, paint.PAINT_FLAG_ACTIVE_PANE
.pf_foc:
    movi x10, WinAppState.focused
    ldr  w9, [x19, x10]
    cbz  w9, .pf_blk
    orr  w4, w4, paint.PAINT_FLAG_WIN_FOCUSED
.pf_blk:
    movi x10, WinAppState.blink_on
    ldr  w9, [x19, x10]
    cbz  w9, .pf_mp
    orr  w4, w4, paint.PAINT_FLAG_CURSOR_BLINK
.pf_mp:
    cmp  w21, 1
    b.ls .pf_full
    orr  w4, w4, paint.PAINT_FLAG_MULTI_PANE
.pf_full:
    movi x10, WinAppState.full_repaint
    ldr  w9, [x19, x10]
    cbz  w9, .pf_st
    orr  w4, w4, paint.PAINT_FLAG_FORCE_FULL
.pf_st:
    movi x10, WinAppState.ui_style
    ldr  w9, [x19, x10]
    orr  w4, w4, w9, lsl paint.PAINT_FLAG_STYLE_SHIFT

    // Pack hovered Rex pane action icon (1..4) if this pane is hovered!
    ldr  w9, [x23, abi.PanePlacement.pane_id]
    movi x10, WinAppState.hover_pane_id
    ldr  w11, [x19, x10]
    cmp  w9, w11
    b.ne .pf_zm
    movi x10, WinAppState.hover_pane_act
    ldr  w9, [x19, x10]
    and  w9, w9, 7
    orr  w4, w4, w9, lsl paint.PAINT_FLAG_HOV_ACT_SHIFT
.pf_zm:
    // Pack PAINT_FLAG_ZOOMED if active tab is zoomed
    movi x10, WinAppState.layout
    add  x10, x19, x10
    ldr  w9, [x10, lay.LayoutState.active_tab]
    cmp  w9, abi.MAX_TABS
    b.hs .pf_go
    mov  w11, lay.TabState.SIZE
    mul  w9, w9, w11
    add  x10, x10, lay.LayoutState.tabs
    add  x10, x10, x9
    ldr  w9, [x10, lay.TabState.zoomed]
    cbz  w9, .pf_go
    orr  w4, w4, paint.PAINT_FLAG_ZOOMED
.pf_go:

    mov  x0, x20
    add  x1, x24, WinPaneSlot.scr
    add  x2, x23, abi.PanePlacement.rect
    movi x10, WinAppState.bg_alpha
    ldr  w3, [x19, x10]
    movi x10, WinAppState.scale
    ldr  w5, [x19, x10]
    bl   paint.paint_pane

    add  x0, x24, WinPaneSlot.scr
    bl   scr.screen_clear_dirty

.pane_nx:
    add  w22, w22, 1
    b    .pane_lp

.paint_frame:
    // 3b. Render interactive Settings modal overlay if open
    movi x10, WinAppState.settings
    add  x10, x19, x10
    ldr  w9, [x10, settings.SettingsState.open]
    cbz  w9, .do_frame
    mov  x0, x19
    add  x1, sp, 896
    bl   _wapp_load_mut
    mov  x0, x20
    movi x10, WinAppState.settings
    add  x1, x19, x10
    add  x2, sp, 896
    bl   settings.settings_paint

.do_frame:
    // 4. Rounded corners + dual-contrast specular rim (ONLY on full frames — zero double-blend!)
    movi x10, WinAppState.full_repaint
    ldr  w9, [x19, x10]
    cbz  w9, .do_present
    mov  x0, x20
    movi x10, WinAppState.bg_alpha
    ldr  w1, [x19, x10]
    ldr  w2, [x19, wdisp.WinDisplay.win_state]
    movi x10, WinAppState.ui_style
    ldr  w9, [x19, x10]
    mov  w3, 1                          // has_alpha = 1
    orr  w3, w3, w9, lsl paint.PAINT_FRAME_STYLE_SHIFT
    bl   paint.paint_window_frame

.do_present:
    // 5. Present via UpdateLayeredWindow
    mov  x0, x19
    mov  x1, x20
    bl   wdisp.win_disp_present

    movi x10, WinAppState.need_paint
    str  wzr, [x19, x10]
    movi x10, WinAppState.full_repaint
    str  wzr, [x19, x10]

    add  sp, sp, 944
.done:
    ldp  x23, x24, [sp, 48]
    ldp  x21, x22, [sp, 32]
    ldp  x19, x20, [sp, 16]
    ldp  x29, x30, [sp], 64
    ret

// ---- Windows Command-Line Tokenizer & Parser ----

// _wparse_u32(x0=cstr) -> x0=val or -1
align 4
_wparse_u32:
    cbz  x0, .bad
    ldrb w9, [x0]
    cbz  w9, .bad
    mov  x10, 0
.lp:
    ldrb w9, [x0], 1
    cbz  w9, .ok
    sub  w9, w9, '0'
    cmp  w9, 9
    b.hi .bad
    mov  x11, 10
    mul  x10, x10, x11
    add  x10, x10, x9
    b    .lp
.ok:
    mov  x0, x10
    ret
.bad:
    mov  x0, -1
    ret

// _wparse_cmdline(x0=WinAppConfig*, x1=cmdline_copy_buf_1024)
align 4
_wparse_cmdline:
    stp  x29, x30, [sp, -64]!
    mov  x29, sp
    stp  x19, x20, [sp, 16]
    stp  x21, x22, [sp, 32]
    str  x23, [sp, 48]

    mov  x19, x0                        // WinAppConfig*
    mov  x20, x1                        // writable 1024B copy

    bl   w32.k32_GetCommandLineA
    // Copy command line into x20 (up to 1023 bytes)
    mov  x9, 0
.cp:
    cmp  x9, 1023
    b.hs .cp_end
    ldrb w10, [x0, x9]
    strb w10, [x20, x9]
    cbz  w10, .tok
    add  x9, x9, 1
    b    .cp
.cp_end:
    strb wzr, [x20, x9]

.tok:
    // Tokenize in-place into argv[32] on stack
    sub  sp, sp, 256
    mov  w21, 0                         // argc
    mov  x22, x20                       // p
.t_lp:
    ldrb w9, [x22]
    cbz  w9, .parse_args
    cmp  w9, ' '
    b.eq .t_sp
    cmp  w9, 9
    b.eq .t_sp
    cmp  w21, 32
    b.hs .parse_args
    cmp  w9, '"'
    b.ne .t_bare
    add  x22, x22, 1
    str  x22, [sp, x21, lsl 3]
    add  w21, w21, 1
.t_q:
    ldrb w9, [x22]
    cbz  w9, .parse_args
    cmp  w9, '"'
    b.eq .t_end
    add  x22, x22, 1
    b    .t_q
.t_bare:
    str  x22, [sp, x21, lsl 3]
    add  w21, w21, 1
.t_b:
    ldrb w9, [x22]
    cbz  w9, .parse_args
    cmp  w9, ' '
    b.eq .t_end
    cmp  w9, 9
    b.eq .t_end
    add  x22, x22, 1
    b    .t_b
.t_end:
    strb wzr, [x22]
.t_sp:
    add  x22, x22, 1
    b    .t_lp

.parse_args:
    mov  w22, 1                         // i = 1..argc-1
.a_lp:
    cmp  w22, w21
    b.hs .done
    ldr  x23, [sp, x22, lsl 3]

    mov  x0, x23
    addr x1, s_opt_test_card
    bl   linux.cstr_eq
    cbz  w0, .chk_st
    mov  w9, 1
    str  w9, [x19, WinAppConfig.test_card]
    b    .a_nx

.chk_st:
    mov  x0, x23
    addr x1, s_opt_self_test
    bl   linux.cstr_eq
    cbz  w0, .chk_alpha
    mov  w9, 1
    str  w9, [x19, WinAppConfig.self_test]
    b    .a_nx

.chk_alpha:
    mov  x0, x23
    addr x1, s_opt_alpha
    bl   linux.cstr_eq
    cbz  w0, .chk_width
    add  w22, w22, 1
    cmp  w22, w21
    b.hs .done
    ldr  x0, [sp, x22, lsl 3]
    bl   _wparse_u32
    cmp  x0, 0
    b.lt .a_nx
    cmp  x0, 255
    b.hi .a_nx
    str  w0, [x19, WinAppConfig.bg_alpha]
    b    .a_nx

.chk_width:
    mov  x0, x23
    addr x1, s_opt_width
    bl   linux.cstr_eq
    cbz  w0, .chk_height
    add  w22, w22, 1
    cmp  w22, w21
    b.hs .done
    ldr  x0, [sp, x22, lsl 3]
    bl   _wparse_u32
    cmp  x0, 320
    b.lt .a_nx
    str  w0, [x19, WinAppConfig.width]
    b    .a_nx

.chk_height:
    mov  x0, x23
    addr x1, s_opt_height
    bl   linux.cstr_eq
    cbz  w0, .chk_scale
    add  w22, w22, 1
    cmp  w22, w21
    b.hs .done
    ldr  x0, [sp, x22, lsl 3]
    bl   _wparse_u32
    cmp  x0, 200
    b.lt .a_nx
    str  w0, [x19, WinAppConfig.height]
    b    .a_nx

.chk_scale:
    mov  x0, x23
    addr x1, s_opt_scale
    bl   linux.cstr_eq
    cbz  w0, .chk_style
    add  w22, w22, 1
    cmp  w22, w21
    b.hs .done
    ldr  x0, [sp, x22, lsl 3]
    bl   _wparse_u32
    cmp  x0, 1
    b.lt .a_nx
    cmp  x0, 2
    b.gt .a_nx
    str  w0, [x19, WinAppConfig.scale]
    b    .a_nx

.chk_style:
    mov  x0, x23
    addr x1, s_opt_style
    bl   linux.cstr_eq
    cbz  w0, .chk_controls
    add  w22, w22, 1
    cmp  w22, w21
    b.hs .done
    ldr  x23, [sp, x22, lsl 3]
    mov  x0, x23
    addr x1, s_val_kde
    bl   linux.cstr_eq
    cbnz w0, .st_kde_set
    mov  x0, x23
    addr x1, s_val_mavericks
    bl   linux.cstr_eq
    cbz  w0, .st_mac
.st_kde_set:
    mov  w9, abi.STYLE_KDE
    str  w9, [x19, WinAppConfig.ui_style]
    b    .a_nx
.st_mac:
    mov  x0, x23
    addr x1, s_val_macos
    bl   linux.cstr_eq
    cbnz w0, .st_mac_set
    mov  x0, x23
    addr x1, s_val_classic
    bl   linux.cstr_eq
    cbz  w0, .st_gnm
.st_mac_set:
    mov  w9, abi.STYLE_MACOS
    str  w9, [x19, WinAppConfig.ui_style]
    b    .a_nx
.st_gnm:
    mov  x0, x23
    addr x1, s_val_gnome
    bl   linux.cstr_eq
    cbnz w0, .st_gnm_set
    mov  x0, x23
    addr x1, s_val_minimal
    bl   linux.cstr_eq
    cbz  w0, .st_win
.st_gnm_set:
    mov  w9, abi.STYLE_GNOME
    str  w9, [x19, WinAppConfig.ui_style]
    b    .a_nx
.st_win:
    mov  w9, abi.STYLE_WINDOWS
    str  w9, [x19, WinAppConfig.ui_style]
    b    .a_nx

.chk_controls:
    mov  x0, x23
    addr x1, s_opt_controls
    bl   linux.cstr_eq
    cbz  w0, .chk_font
    add  w22, w22, 1
    cmp  w22, w21
    b.hs .done
    ldr  x23, [sp, x22, lsl 3]
    mov  x0, x23
    addr x1, s_val_mac
    bl   linux.cstr_eq
    cbz  w0, .ctrl_met
    ldr  w9, [x19, WinAppConfig.ui_flags]
    bic  w9, w9, abi.UI_FLAG_WIN_METRO
    str  w9, [x19, WinAppConfig.ui_flags]
    b    .a_nx
.ctrl_met:
    ldr  w9, [x19, WinAppConfig.ui_flags]
    orr  w9, w9, abi.UI_FLAG_WIN_METRO
    str  w9, [x19, WinAppConfig.ui_flags]
    b    .a_nx

.chk_font:
    mov  x0, x23
    addr x1, s_opt_font
    bl   linux.cstr_eq
    cbz  w0, .chk_e
    add  w22, w22, 1
    cmp  w22, w21
    b.hs .done
    ldr  x9, [sp, x22, lsl 3]
    str  x9, [x19, WinAppConfig.opt_font]
    b    .a_nx

.chk_e:
    mov  x0, x23
    addr x1, s_opt_e
    bl   linux.cstr_eq
    cbz  w0, .chk_dump
    add  w22, w22, 1
    cmp  w22, w21
    b.hs .done
    ldr  x9, [sp, x22, lsl 3]
    str  x9, [x19, WinAppConfig.opt_cmd]
    b    .a_nx

.chk_dump:
    mov  x0, x23
    addr x1, s_opt_dump_raw
    bl   linux.cstr_eq
    cbz  w0, .chk_theme
    add  w22, w22, 1
    cmp  w22, w21
    b.hs .done
    ldr  x9, [sp, x22, lsl 3]
    str  x9, [x19, WinAppConfig.opt_dump_raw]
    b    .a_nx

.chk_theme:
    mov  x0, x23
    addr x1, s_opt_theme
    bl   linux.cstr_eq
    cbz  w0, .chk_oset
    add  w22, w22, 1
    cmp  w22, w21
    b.hs .done
    ldr  x23, [sp, x22, lsl 3]
    mov  x0, x23
    addr x1, s_val_light
    bl   linux.cstr_eq
    cbz  w0, .a_nx
    ldr  w9, [x19, WinAppConfig.ui_flags]
    bic  w9, w9, abi.UI_THEME_MASK
    orr  w9, w9, abi.THEME_LIGHT << abi.UI_THEME_SHIFT
    str  w9, [x19, WinAppConfig.ui_flags]
    b    .a_nx

.chk_oset:
    mov  x0, x23
    addr x1, s_opt_open_set
    bl   linux.cstr_eq
    cbz  w0, .chk_dsplits
    mov  w9, 1
    str  w9, [x19, WinAppConfig.open_settings]
    b    .a_nx

.chk_dsplits:
    mov  x0, x23
    addr x1, s_opt_demo_splits
    bl   linux.cstr_eq
    cbz  w0, .chk_stab
    mov  w9, 1
    str  w9, [x19, WinAppConfig._pad_cfg]
    b    .a_nx

.chk_stab:
    mov  x0, x23
    addr x1, s_opt_set_tab
    bl   linux.cstr_eq
    cbz  w0, .a_nx
    add  w22, w22, 1
    cmp  w22, w21
    b.hs .done
    ldr  x0, [sp, x22, lsl 3]
    bl   _wparse_u32
    cmp  x0, 0
    b.lt .a_nx
    cmp  x0, settings.SETTINGS_TAB_COUNT - 1
    b.hi .a_nx
    add  w0, w0, 1
    str  w0, [x19, WinAppConfig.open_settings]

.a_nx:
    add  w22, w22, 1
    b    .a_lp

.done:
    add  sp, sp, 256
    ldr  x23, [sp, 48]
    ldp  x21, x22, [sp, 32]
    ldp  x19, x20, [sp, 16]
    ldp  x29, x30, [sp], 64
    ret

// ============================================================================
// PE32+ Entrypoint: win_main()
// ============================================================================

align 4
win_main:
    // Pre-commit 64 KiB of Windows stack pages (avoids Win64 4 KiB PAGE_GUARD skips!)
    mov  x9, sp
    mov  w10, 16
.stk_probe:
    sub  x9, x9, 4096
    ldr  x11, [x9]
    sub  w10, w10, 1
    cbnz w10, .stk_probe

    stp  x29, x30, [sp, -96]!
    mov  x29, sp
    stp  x19, x20, [sp, 16]
    stp  x21, x22, [sp, 32]
    stp  x23, x24, [sp, 48]

    // Allocate config + cmdline copy on stack (1152 bytes)
    sub  sp, sp, 1152                   // +0 cfg(64B), +64 crect(16B), +80 ev(32B), +112 cmdbuf(1024B)
    mov  x0, sp
    mov  x1, WinAppConfig.SIZE
    bl   linux.mem_zero

    // Defaults: Tahoe Liquid Glass + Windows Metro caption buttons + Settings
    mov  w9, abi.DEFAULT_WIN_W
    str  w9, [sp, WinAppConfig.width]
    mov  w9, abi.DEFAULT_WIN_H
    str  w9, [sp, WinAppConfig.height]
    mov  w9, 255                        // 100% opaque by default (no translucency unless adjusted)
    str  w9, [sp, WinAppConfig.bg_alpha]
    mov  w9, 1
    str  w9, [sp, WinAppConfig.scale]
    mov  w9, abi.STYLE_WINDOWS
    str  w9, [sp, WinAppConfig.ui_style]
    mov  w9, abi.UI_FLAG_SETTINGS_BTN
    str  w9, [sp, WinAppConfig.ui_flags]

    mov  x0, sp
    add  x1, sp, 112
    bl   _wparse_cmdline

    // Allocate WinAppState via VirtualAlloc (zero-initialized by Windows!)
    movi x0, WinAppState.SIZE
    bl   w32.win_mmap_anon
    cmp  x0, 0
    b.lt .exit_err
    mov  x19, x0                        // WinAppState*

    // Copy config fields into WinAppState
    ldr  w9, [sp, WinAppConfig.bg_alpha]
    movi x10, WinAppState.bg_alpha
    str  w9, [x19, x10]
    ldr  w9, [sp, WinAppConfig.scale]
    movi x10, WinAppState.scale
    str  w9, [x19, x10]
    ldr  w9, [sp, WinAppConfig.ui_style]
    movi x10, WinAppState.ui_style
    str  w9, [x19, x10]
    ldr  w9, [sp, WinAppConfig.ui_flags]
    movi x10, WinAppState.ui_flags
    str  w9, [x19, x10]
    ldr  w9, [sp, WinAppConfig.test_card]
    movi x10, WinAppState.test_card
    str  w9, [x19, x10]
    ldr  w9, [sp, WinAppConfig.self_test]
    movi x10, WinAppState.self_test
    str  w9, [x19, x10]
    ldr  x9, [sp, WinAppConfig.opt_cmd]
    movi x10, WinAppState.opt_cmd
    str  x9, [x19, x10]

    mov  w9, 1
    movi x10, WinAppState.focused
    str  w9, [x19, x10]
    movi x10, WinAppState.blink_on
    str  w9, [x19, x10]
    movi x10, WinAppState.need_paint
    str  w9, [x19, x10]
    movi x10, WinAppState.full_repaint
    str  w9, [x19, x10]
    movi x10, WinAppState.running
    str  w9, [x19, x10]
    mov  w9, 0xFFFFFFFF
    movi x10, WinAppState.last_cursor
    str  w9, [x19, x10]
    movi x10, WinAppState.hover_pane_id
    str  w9, [x19, x10]

    // 0b. Initialize Rex-inspired RotomPrefs + enumerate installed monospace fonts
    movi x10, WinAppState.prefs
    add  x0, x19, x10
    bl   themes.prefs_init_default
    movi x10, WinAppState.fonts
    add  x0, x19, x10
    bl   wfont.win_font_enumerate

    // 1. Load Windows system monospace font (Cascadia Mono / Consolas / fallback)
    movi x10, WinAppState.font_atlas
    add  x0, x19, x10
    ldr  x1, [sp, WinAppConfig.opt_font]
    bl   wfont.win_font_discover_and_load
    movi x10, WinAppState.font_atlas
    add  x9, x19, x10
    movi x11, WinAppState.prefs
    add  x11, x19, x11
    movi x12, abi.FontAtlas.prefs_ptr
    str  x11, [x9, x12]
    movi x10, WinAppState.surf
    add  x10, x19, x10
    str  x9, [x10, abi.Surface.font_atlas]

    // 2. Open Win32 layered translucent glass window (hidden in --self-test)
    mov  x0, x19
    ldr  w1, [sp, WinAppConfig.width]
    ldr  w2, [sp, WinAppConfig.height]
    ldr  w9, [sp, WinAppConfig.self_test]
    cmp  w9, 0
    cset w3, eq                         // show = !self_test
    addr x4, s_title_rotom
    bl   wdisp.win_disp_open
    cmp  x0, 0
    b.lt .err_11

    // Pack active OS DPI into ui_flags bits 16..24 (for native-DPI layout, chrome, text & Settings!)
    ldr  w9, [x19, wdisp.WinDisplay.dpi]
    and  w9, w9, 0x1FF
    movi x10, WinAppState.ui_flags
    ldr  w11, [x19, x10]
    movi x12, 0xFE00FFFF                // ~UI_DPI_MASK
    and  w11, w11, w12
    orr  w11, w11, w9, lsl abi.UI_DPI_SHIFT
    str  w11, [x19, x10]
    movi x10, WinAppState.font_atlas
    add  x10, x19, x10
    movi x11, abi.FontAtlas.dpi
    str  w9, [x10, x11]

    // 3. Allocate Surface
    mov  x0, x19
    ldr  w1, [x19, wdisp.WinDisplay.width]
    ldr  w2, [x19, wdisp.WinDisplay.height]
    bl   _wapp_ensure_surface
    cmp  x0, 0
    b.lt .err_12

    // 4. Init layout
    movi x10, WinAppState.layout
    add  x0, x19, x10
    bl   lay.layout_init
    movi x10, WinAppState.layout
    add  x0, x19, x10
    movi x11, WinAppState.ui_style
    ldr  w1, [x19, x11]
    bl   lay.layout_set_style
    movi x10, WinAppState.layout
    add  x0, x19, x10
    movi x11, WinAppState.ui_flags
    ldr  w1, [x19, x11]
    bl   lay.layout_set_ui_flags

    // Discover all installed Windows shell profiles (PowerShell 7, Windows PowerShell, CMD, Git Bash, WSL distros, MSYS2, Nushell)
    mov  x0, x19
    bl   _wapp_discover_profiles

    // Spawn initial shell pane (unless --test-card)
    movi x10, WinAppState.test_card
    ldr  w9, [x19, x10]
    cbnz w9, .init_paint

    mov  x0, x19
    add  x1, sp, 64
    bl   _wapp_content_rect
    add  x0, sp, 64
    movi x10, WinAppState.scale
    ldr  w1, [x19, x10]
    ldr  w2, [x19, wdisp.WinDisplay.dpi]
    movi x10, WinAppState.prefs
    add  x3, x19, x10
    bl   _wapp_pane_dims                // w0=cols, w1=rows
    mov  w2, w1
    mov  w1, w0
    mov  x0, x19
    movi x10, WinAppState.opt_cmd
    ldr  x3, [x19, x10]
    cbnz x3, .sp_go
    movi x10, WinAppState.self_test
    ldr  w9, [x19, x10]
    cbz  w9, .sp_go
    addr x3, s_selftest_cmd
.sp_go:
    bl   _wapp_spawn_pane
    cmp  w0, 0
    b.lt .err_13

    mov  w1, w0
    movi x10, WinAppState.layout
    add  x0, x19, x10
    bl   lay.layout_add_tab

.init_paint:
    bl   w32.win_now_mono_ms
    movi x10, WinAppState.last_blink_ms
    str  x0, [x19, x10]

    mov  x0, x19
    bl   _wapp_paint_and_present

    // ---- --self-test E2E Verification Mode ----
    movi x10, WinAppState.self_test
    ldr  w9, [x19, x10]
    cbz  w9, .main_lp

    // Verify font_atlas loaded (CascadiaMono / Consolas on Windows!)
    movi x10, WinAppState.font_atlas
    add  x10, x19, x10
    movi x11, abi.FontAtlas.loaded
    ldr  w9, [x10, x11]
    cbz  w9, .err_14

    // In live ConPTY mode (not --test-card), pump & drain up to 1500ms and
    // verify VT output bytes actually arrived into Screen!
    movi x10, WinAppState.test_card
    ldr  w9, [x19, x10]
    cbnz w9, .st_sweep

    mov  w20, 150
    mov  w21, 0                         // got_output flag
.st_lp:
    mov  x0, x19
    bl   wdisp.win_disp_pump
    mov  x0, x19
    mov  w1, 0
    bl   _wapp_drain_pane
    movi x10, WinAppState.need_paint
    ldr  w9, [x19, x10]
    orr  w21, w21, w9
    cbnz w21, .st_got_out
    mov  w0, 10
    bl   w32.k32_Sleep
    sub  w20, w20, 1
    cbnz w20, .st_lp
    b    .cleanup_err                   // ConPTY MUST have delivered output into Screen!

.st_got_out:
    // Drain one more burst (200ms) so full real shell prompt & OSC title arrive onto Screen
    mov  w20, 20
.st_tail:
    mov  w0, 10
    bl   w32.k32_Sleep
    mov  x0, x19
    bl   wdisp.win_disp_pump
    mov  x0, x19
    mov  w1, 0
    bl   _wapp_drain_pane
    sub  w20, w20, 1
    cbnz w20, .st_tail

    // Render live ConPTY frame (with Settings open only if --open-settings was passed!)
    mov  w9, 1
    movi x10, WinAppState.full_repaint
    str  w9, [x19, x10]
    ldr  w11, [sp, WinAppConfig.open_settings]
    cbz  w11, .st_chk_splits
    movi x10, WinAppState.settings
    add  x10, x19, x10
    str  w9, [x10, settings.SettingsState.open]
    sub  w11, w11, 1
    str  w11, [x10, settings.SettingsState.active_tab]
.st_chk_splits:
    // Optional --demo-splits: exercise live Split-Right + Split-Down (3 real ConPTY panes!) + icon hover
    ldr  w11, [sp, WinAppConfig._pad_cfg]
    cbz  w11, .st_paint_main
    mov  x0, x19
    mov  w1, abi.ACT_SPLIT_RIGHT
    bl   _wapp_handle_action
    mov  x0, x19
    mov  w1, abi.ACT_SPLIT_DOWN
    bl   _wapp_handle_action
    // Wait 250ms & drain all 3 live ConPTY panes!
    mov  w20, 25
.st_sp_lp:
    mov  w0, 10
    bl   w32.k32_Sleep
    mov  x0, x19
    bl   wdisp.win_disp_pump
    mov  x0, x19
    mov  w1, 0
    bl   _wapp_drain_pane
    mov  x0, x19
    mov  w1, 1
    bl   _wapp_drain_pane
    mov  x0, x19
    mov  w1, 2
    bl   _wapp_drain_pane
    sub  w20, w20, 1
    cbnz w20, .st_sp_lp
    // Focus pane 0 & simulate hovering Split-V icon on pane 0 + Close icon test
    movi x10, WinAppState.layout
    add  x0, x19, x10
    mov  w1, 0
    bl   lay.layout_set_active_pane
    mov  w9, 0
    movi x10, WinAppState.hover_pane_id
    str  w9, [x19, x10]
    mov  w9, 1                          // hover Split-V pill on pane 0!
    movi x10, WinAppState.hover_pane_act
    str  w9, [x19, x10]
    mov  w9, 1
    movi x10, WinAppState.full_repaint
    str  w9, [x19, x10]

.st_paint_main:
    mov  x0, x19
    bl   _wapp_paint_and_present

    // Exercise 10 consecutive incremental (full_repaint = 0) cursor-blink redraws before dumping
    // so visual inspection proves ZERO border brightening/darkening or background drift!
    mov  w20, 10
.st_inc_lp:
    movi x10, WinAppState.blink_on
    ldr  w9, [x19, x10]
    eor  w9, w9, 1
    str  w9, [x19, x10]
    movi x10, WinAppState.panes
    add  x10, x19, x10
    ldr  w9, [x10, WinPaneSlot.scr + scr.Screen.cur_row]
    cmp  w9, abi.MAX_ROWS
    b.hs .st_inc_nx
    mov  w11, 1
    add  x12, x10, WinPaneSlot.scr + scr.Screen.dirty_rows
    strb w11, [x12, x9]
    mov  x0, x19
    bl   _wapp_paint_and_present
.st_inc_nx:
    sub  w20, w20, 1
    cbnz w20, .st_inc_lp
.st_after_inc:

    // If --dump-raw <path> was provided, write the exact live DIBSection BGRA8888 pixels!
    ldr  x0, [sp, WinAppConfig.opt_dump_raw]
    cbz  x0, .st_after_dump
    mov  w1, w32.WIN_GENERIC_WRITE
    mov  w2, 0
    mov  x3, 0
    mov  w4, 2                          // CREATE_ALWAYS
    mov  w5, w32.WIN_FILE_ATTR_NORMAL
    mov  x6, 0
    bl   w32.k32_CreateFileA
    cmp  x0, w32.WIN_INVALID_HANDLE
    b.eq .st_after_dump
    mov  x20, x0                        // hFile
    ldr  x1, [x19, wdisp.WinDisplay.dib_bits]
    ldr  w9, [x19, wdisp.WinDisplay.dib_w]
    ldr  w10, [x19, wdisp.WinDisplay.dib_h]
    mul  w2, w9, w10
    lsl  w2, w2, 2                      // byte len
    add  x3, sp, 64                     // &written
    mov  x4, 0
    bl   w32.k32_WriteFile
    mov  x0, x20
    bl   w32.k32_CloseHandle
.st_after_dump:
    // Also exercise Settings panel render if not already open
    ldr  w11, [sp, WinAppConfig.open_settings]
    cbnz w11, .st_close_set
    mov  w9, 1
    movi x10, WinAppState.full_repaint
    str  w9, [x19, x10]
    movi x10, WinAppState.settings
    add  x10, x19, x10
    str  w9, [x10, settings.SettingsState.open]
    mov  x0, x19
    bl   _wapp_paint_and_present
.st_close_set:
    movi x10, WinAppState.settings
    add  x10, x19, x10
    str  wzr, [x10, settings.SettingsState.open]

.st_sweep:
    // Premultiplied alpha invariant sweep across logical Surface
    movi x10, WinAppState.surf
    add  x10, x19, x10
    ldr  x20, [x10, abi.Surface.pixels]
    ldr  w21, [x10, abi.Surface.width]
    ldr  w22, [x10, abi.Surface.height]
    mul  x21, x21, x22
    mov  x22, 0
.swp:
    cmp  x22, x21
    b.hs .swp_dib
    ldr  w9, [x20, x22, lsl 2]
    lsr  w10, w9, 24                    // A
    lsr  w11, w9, 16
    and  w11, w11, 0xFF                 // R
    cmp  w11, w10
    b.hi .cleanup_err
    lsr  w11, w9, 8
    and  w11, w11, 0xFF                 // G
    cmp  w11, w10
    b.hi .cleanup_err
    and  w11, w9, 0xFF                  // B
    cmp  w11, w10
    b.hi .cleanup_err
    add  x22, x22, 1
    b    .swp

.swp_dib:
    // Also verify DPI-scaled physical DIBSection pixels (e.g., 1620x1020 at 150% DPI)
    ldr  x20, [x19, wdisp.WinDisplay.dib_bits]
    cbz  x20, .cleanup_err
    ldr  w21, [x19, wdisp.WinDisplay.dib_w]
    ldr  w22, [x19, wdisp.WinDisplay.dib_h]
    mul  x21, x21, x22
    mov  x22, 0
.swp_d:
    cmp  x22, x21
    b.hs .cleanup_ok
    ldr  w9, [x20, x22, lsl 2]
    lsr  w10, w9, 24                    // A
    lsr  w11, w9, 16
    and  w11, w11, 0xFF                 // R
    cmp  w11, w10
    b.hi .cleanup_err
    lsr  w11, w9, 8
    and  w11, w11, 0xFF                 // G
    cmp  w11, w10
    b.hi .cleanup_err
    and  w11, w9, 0xFF                  // B
    cmp  w11, w10
    b.hi .cleanup_err
    add  x22, x22, 1
    b    .swp_d

    // ========================================================================
    // Interactive Main Event Loop
    // ========================================================================
.main_lp:
    movi x10, WinAppState.running
    ldr  w9, [x19, x10]
    cbz  w9, .cleanup_ok

    // Wait up to 12ms for Win32 window/input messages (keeps CPU ~0% idle & ConPTY snappy)
    mov  w0, 0
    mov  x1, 0
    mov  w2, 0
    mov  w3, 12
    movi x4, w32.WIN_QS_ALLINPUT
    bl   w32.u32_MsgWaitForMultipleObjects

    // 1. Pump Win32 messages & dispatch ordered InputEvents
    mov  x0, x19
    bl   wdisp.win_disp_pump

.ev_lp:
    movi x10, WinAppState.running
    ldr  w9, [x19, x10]
    cbz  w9, .cleanup_ok
    mov  x0, x19
    add  x1, sp, 80
    bl   wdisp.win_disp_next_event
    cbz  w0, .drain_panes
    mov  x0, x19
    add  x1, sp, 80
    bl   _wapp_handle_event
    b    .ev_lp

    // 2. Drain all active ConPTY panes
.drain_panes:
    mov  w20, 0
.dp_lp:
    cmp  w20, WAPP_MAX_PANES
    b.hs .chk_blink
    movi x10, WinAppState.running
    ldr  w9, [x19, x10]
    cbz  w9, .cleanup_ok
    mov  x0, x19
    mov  w1, w20
    bl   _wapp_pane_slot
    cbz  x0, .dp_nx
    mov  x0, x19
    mov  w1, w20
    bl   _wapp_drain_pane
    cbz  w0, .dp_nx
    mov  x0, x19
    mov  w1, w20
    bl   _wapp_close_pane
.dp_nx:
    add  w20, w20, 1
    b    .dp_lp

    // 3. Cursor blink check
.chk_blink:
    movi x10, WinAppState.running
    ldr  w9, [x19, x10]
    cbz  w9, .cleanup_ok
    movi x10, WinAppState.focused
    ldr  w9, [x19, x10]
    cbz  w9, .maybe_paint
    movi x10, WinAppState.test_card
    ldr  w9, [x19, x10]
    cbnz w9, .maybe_paint

    // Respect RotomPrefs.blink_ms (0=Off/steady, 150..1500ms)
    movi x10, WinAppState.prefs
    add  x10, x19, x10
    ldr  w13, [x10, abi.RotomPrefs.blink_ms]
    cbnz w13, .blink_cmp
    movi x10, WinAppState.blink_on
    ldr  w9, [x19, x10]
    cbnz w9, .maybe_paint
    mov  w9, 1
    str  w9, [x19, x10]
    movi x10, WinAppState.need_paint
    str  w9, [x19, x10]
    b    .maybe_paint
.blink_cmp:
    bl   w32.win_now_mono_ms
    movi x10, WinAppState.last_blink_ms
    ldr  x9, [x19, x10]
    sub  x11, x0, x9
    cmp  x11, x13
    b.lo .maybe_paint
    str  x0, [x19, x10]
    movi x10, WinAppState.blink_on
    ldr  w9, [x19, x10]
    eor  w9, w9, 1
    str  w9, [x19, x10]
    mov  w9, 1
    movi x10, WinAppState.need_paint
    str  w9, [x19, x10]

    movi x10, WinAppState.layout
    add  x0, x19, x10
    bl   lay.layout_active_pane
    cmp  w0, 0
    b.lt .maybe_paint
    mov  w1, w0
    mov  x0, x19
    bl   _wapp_pane_slot
    cbz  x0, .maybe_paint
    ldr  w9, [x0, WinPaneSlot.scr + scr.Screen.cur_row]
    cmp  w9, abi.MAX_ROWS
    b.hs .maybe_paint
    mov  w10, 1
    add  x11, x0, WinPaneSlot.scr + scr.Screen.dirty_rows
    strb w10, [x11, x9]

.maybe_paint:
    movi x10, WinAppState.need_paint
    ldr  w9, [x19, x10]
    cbz  w9, .main_lp
    mov  x0, x19
    bl   _wapp_paint_and_present
    b    .main_lp

    // ========================================================================
    // Clean Teardown
    // ========================================================================
.cleanup_ok:
    mov  w23, 0
    b    .cleanup
.err_11:
    mov  w23, 11
    b    .cleanup
.err_12:
    mov  w23, 12
    b    .cleanup
.err_13:
    mov  w23, 13
    b    .cleanup
.err_14:
    mov  w23, 14
    b    .cleanup
.cleanup_err:
    mov  w23, 15
.cleanup:
    mov  w20, 0
.cl_all:
    cmp  w20, WAPP_MAX_PANES
    b.hs .cl_surf
    mov  x0, x19
    mov  w1, w20
    bl   _wapp_pane_slot
    cbz  x0, .cl_nx
    mov  x21, x0
    add  x0, x21, WinPaneSlot.pty
    bl   wpty.win_pty_close
    add  x0, x21, WinPaneSlot.scr
    bl   wscr.win_screen_destroy
    str  wzr, [x21, WinPaneSlot.used]
.cl_nx:
    add  w20, w20, 1
    b    .cl_all

.cl_surf:
    movi x10, WinAppState.surf
    add  x10, x19, x10
    ldr  x0, [x10, abi.Surface.pixels]
    cbz  x0, .cl_disp
    mov  x1, 0
    bl   w32.win_munmap

.cl_disp:
    mov  x0, x19
    bl   wdisp.win_disp_close

    mov  x0, x19
    mov  x1, 0
    bl   w32.win_munmap

    mov  w0, w23
    bl   w32.k32_ExitProcess

.exit_err:
    mov  w0, 1
    bl   w32.k32_ExitProcess

align 0x1000
text_end:

// ============================================================================
// .rdata Section (IAT, IDT, Hint/Name Tables & Strings)
// ============================================================================

rdata_start:
iat_start:
emit w32.iat
iat_end:

idt_start:
emit w32.idt
fill 20, 0
idt_end:

emit w32.rdata

align 8
s_title_rotom:   cstr "rotom"
s_opt_test_card: cstr "--test-card"
s_opt_self_test: cstr "--self-test"
s_opt_alpha:     cstr "--alpha"
s_opt_width:     cstr "--width"
s_opt_height:    cstr "--height"
s_opt_scale:     cstr "--scale"
s_opt_style:     cstr "--style"
s_opt_controls:  cstr "--controls"
s_opt_font:      cstr "--font"
s_opt_e:         cstr "-e"
s_opt_dump_raw:  cstr "--dump-raw"
s_opt_theme:     cstr "--theme"
s_opt_open_set:    cstr "--open-settings"
s_opt_set_tab:     cstr "--settings-tab"
s_opt_demo_splits: cstr "--demo-splits"
s_val_light:       cstr "light"
s_val_mavericks: cstr "mavericks"
s_val_macos:     cstr "macos"
s_val_gnome:     cstr "gnome"
s_val_kde:       cstr "kde"
s_val_classic:   cstr "classic"
s_val_minimal:   cstr "minimal"
s_val_mac:       cstr "mac"
s_selftest_cmd:   cstr "cmd.exe /c echo ROTOM_WIN32_OK"
s_prof_pwsh7_nm:  cstr "PowerShell 7"
s_prof_pwsh7_cmd: cstr "C:\\Program Files\\PowerShell\\7\\pwsh.exe"
s_prof_winps_nm:  cstr "Windows PowerShell"
s_prof_winps_cmd: cstr "C:\\Windows\\System32\\WindowsPowerShell\\v1.0\\powershell.exe"
s_prof_cmd_nm:    cstr "Command Prompt"
s_prof_cmd_cmd:   cstr "C:\\Windows\\System32\\cmd.exe"
s_prof_gitb_nm:   cstr "Git Bash"
s_prof_gitb1_cmd: cstr "C:\\Program Files\\Git\\bin\\bash.exe"
s_prof_gitb2_cmd: cstr "C:\\Program Files\\Git\\usr\\bin\\bash.exe"
s_prof_wsl_bin:   cstr "C:\\Windows\\System32\\wsl.exe"
s_prof_wsl_nm:    cstr "WSL"
s_prof_wsl_cmd:   cstr "wsl.exe"
s_wsl_list_cmd:   cstr "C:\\Windows\\System32\\wsl.exe --list --quiet"
s_prof_msys_nm:   cstr "MSYS2 Bash"
s_prof_msys_cmd:  cstr "C:\\msys64\\usr\\bin\\bash.exe"
s_prof_cyg_nm:    cstr "Cygwin Bash"
s_prof_cyg_cmd:   cstr "C:\\cygwin64\\bin\\bash.exe"
s_prof_nu_nm:     cstr "Nushell"
s_prof_nu_cmd:    cstr "C:\\Program Files\\nu\\bin\\nu.exe"
s_exe_pwsh:       cstr "pwsh.exe"
s_exe_nu:         cstr "nu.exe"
s_env_userprof:   cstr "USERPROFILE"
s_env_localapp:   cstr "LOCALAPPDATA"
s_suf_scoop_git:  cstr "\\scoop\\apps\\git\\current\\bin\\bash.exe"
s_suf_local_git:  cstr "\\Programs\\Git\\bin\\bash.exe"
s_prof_vscmd_nm:  cstr "Developer Cmd (VS)"
s_prof_vsps_nm:   cstr "Developer PowerShell"
s_vs_cmd_pfx:     cstr "cmd.exe /k \""
s_vs_ps_pfx:      cstr "powershell.exe -NoExit -File \""
vs_devcmd_list:
    cstr "C:\\Program Files\\Microsoft Visual Studio\\18\\Enterprise\\Common7\\Tools\\VsDevCmd.bat"
    cstr "C:\\Program Files\\Microsoft Visual Studio\\18\\Professional\\Common7\\Tools\\VsDevCmd.bat"
    cstr "C:\\Program Files\\Microsoft Visual Studio\\18\\Community\\Common7\\Tools\\VsDevCmd.bat"
    cstr "C:\\Program Files\\Microsoft Visual Studio\\18\\BuildTools\\Common7\\Tools\\VsDevCmd.bat"
    cstr "C:\\Program Files\\Microsoft Visual Studio\\2022\\Enterprise\\Common7\\Tools\\VsDevCmd.bat"
    cstr "C:\\Program Files\\Microsoft Visual Studio\\2022\\Professional\\Common7\\Tools\\VsDevCmd.bat"
    cstr "C:\\Program Files\\Microsoft Visual Studio\\2022\\Community\\Common7\\Tools\\VsDevCmd.bat"
    cstr "C:\\Program Files\\Microsoft Visual Studio\\2022\\BuildTools\\Common7\\Tools\\VsDevCmd.bat"
    byte 0
vs_devps_list:
    cstr "C:\\Program Files\\Microsoft Visual Studio\\18\\Enterprise\\Common7\\Tools\\Launch-VsDevShell.ps1"
    cstr "C:\\Program Files\\Microsoft Visual Studio\\18\\Professional\\Common7\\Tools\\Launch-VsDevShell.ps1"
    cstr "C:\\Program Files\\Microsoft Visual Studio\\18\\Community\\Common7\\Tools\\Launch-VsDevShell.ps1"
    cstr "C:\\Program Files\\Microsoft Visual Studio\\18\\BuildTools\\Common7\\Tools\\Launch-VsDevShell.ps1"
    cstr "C:\\Program Files\\Microsoft Visual Studio\\2022\\Enterprise\\Common7\\Tools\\Launch-VsDevShell.ps1"
    cstr "C:\\Program Files\\Microsoft Visual Studio\\2022\\Professional\\Common7\\Tools\\Launch-VsDevShell.ps1"
    cstr "C:\\Program Files\\Microsoft Visual Studio\\2022\\Community\\Common7\\Tools\\Launch-VsDevShell.ps1"
    cstr "C:\\Program Files\\Microsoft Visual Studio\\2022\\BuildTools\\Common7\\Tools\\Launch-VsDevShell.ps1"
    byte 0

align 0x1000
rdata_end:

// ============================================================================
// .data Section (Minimal Page-Aligned Writable Data)
// ============================================================================

data_start:
    fill 0x200, 0
