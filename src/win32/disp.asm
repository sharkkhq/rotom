// src/win32_disp.asm — Native Windows 11 Translucent Glass CSD Display Backend
// Target: aapcs64 (Windows 11 ARM64).
// Uses WS_EX_LAYERED + UpdateLayeredWindow (32-bit top-down premultiplied DIBSection)
// for zero-flicker per-pixel translucency, 12px/10px AA rounded corners, native drag-move,
// smooth edge-resize, dynamic cursors, and ordered abi.InputEvent FIFO.

import "../abi.asm" as abi
import "../linux.asm" as linux
import "../keys.asm" as keys
import "api.asm" as w32

WIN_EV_CAP  = 128
WIN_EV_MASK = WIN_EV_CAP - 1

struct WinDisplay
    hwnd:        u64                    // +0
    hinst:       u64                    // +8
    mem_dc:      u64                    // +16  compatible DC holding DIBSection
    hbmp:        u64                    // +24  current 32-bit top-down DIBSection
    dib_bits:    u64                    // +32  direct pixel pointer inside DIBSection
    dib_w:       u32                    // +40  DIBSection physical width
    dib_h:       u32                    // +44  DIBSection physical height
    width:       u32                    // +48  logical width (96-DPI px)
    height:      u32                    // +52  logical height (96-DPI px)
    phys_w:      u32                    // +56  physical window width (device px)
    phys_h:      u32                    // +60  physical window height (device px)
    dpi:         u32                    // +64  active monitor DPI (96=100%, 144=150%, 192=200%)
    win_state:   u32                    // +68  abi.WIN_STATE_*
    cur_shape:   u32                    // +72  abi.CURSOR_SHAPE_*
    _pad0:       u32                    // +76
    cur_h:       u64                    // +80  active HCURSOR
    // Separable box-area DPI upscaling scratch (lazily allocated when phys != logical)
    scale_buf:   u64                    // +88  x_lut(dw*4) + row_a(dw*4) + row_b(dw*4)
    scale_cap:   u32                    // +96  allocated dst_w capacity
    scale_sw:    u32                    // +100 cached x_lut src_w
    scale_dw:    u32                    // +104 cached x_lut dst_w
    // Interactive drag-resize state (physical screen coordinates)
    resizing:    u32                    // +108 abi.EDGE_* (0 = idle)
    rsz_mx:      i32                    // +112 start screen cursor X
    rsz_my:      i32                    // +116 start screen cursor Y
    rsz_rect:    w32.WinRect            // +120..135 start window rect
    // Ordered InputEvent FIFO
    ev_head:     u32                    // +136
    ev_tail:     u32                    // +140
    ev_q:        abi.InputEvent[WIN_EV_CAP] // +144..4239 (128 * 32 = 4096)
end
assert WinDisplay.ev_q == 144

region text, align=16

// ---- DPI Conversion Helpers ----

// _wd_clamp_dpi(w0=dpi) -> w0 clamped to [96, 480]
align 4
_wd_clamp_dpi:
    cmp  w0, w32.WIN_DEFAULT_DPI
    b.hs .hi
    mov  w0, w32.WIN_DEFAULT_DPI
    ret
.hi:
    cmp  w0, 480
    b.ls .ok
    mov  w0, 480
.ok:
    ret

// _wd_log_to_phys_dim(w0=log_dim, w1=dpi) -> w0 = max(1, (log_dim * dpi + 48) / 96)
align 4
_wd_log_to_phys_dim:
    mov  w9, w0
    mov  w10, w1
    mul  x9, x9, x10
    add  x9, x9, 48
    mov  x10, w32.WIN_DEFAULT_DPI
    udiv x0, x9, x10
    cmp  w0, 1
    b.hs .ok
    mov  w0, 1
.ok:
    ret

// _wd_phys_to_log_dim(w0=phys_dim, w1=dpi) -> w0 = max(1, (phys_dim * 96 + dpi/2) / dpi)
align 4
_wd_phys_to_log_dim:
    mov  w9, w0
    mov  x10, w32.WIN_DEFAULT_DPI
    mul  x9, x9, x10
    mov  w10, w1
    lsr  x11, x10, 1
    add  x9, x9, x11
    udiv x0, x9, x10
    cmp  w0, 1
    b.hs .ok
    mov  w0, 1
.ok:
    ret

// _wd_phys_to_log_coord(w0=signed_phys, w1=dpi) -> w0 = (signed_phys * 96) / dpi
align 4
_wd_phys_to_log_coord:
    sxtw x9, w0
    mov  x10, w32.WIN_DEFAULT_DPI
    mul  x9, x9, x10
    sxtw x10, w1
    sdiv x0, x9, x10
    ret

// _wd_push_ev(x0=WinDisplay*, x1=abi.InputEvent*)
align 4
_wd_push_ev:
    ldr  w9, [x0, WinDisplay.ev_tail]
    add  w10, w9, 1
    and  w10, w10, WIN_EV_MASK
    ldr  w11, [x0, WinDisplay.ev_head]
    cmp  w10, w11
    b.eq .full
    add  x12, x0, WinDisplay.ev_q
    add  x12, x12, x9, lsl 5            // * 32
    ldp  x2, x3, [x1, 0]
    ldp  x4, x5, [x1, 16]
    stp  x2, x3, [x12, 0]
    stp  x4, x5, [x12, 16]
    str  w10, [x0, WinDisplay.ev_tail]
.full:
    ret

// _wd_get_mods() -> w0=abi.MOD_* bitmask
align 4
_wd_get_mods:
    stp  x29, x30, [sp, -32]!
    mov  x29, sp
    str  x19, [sp, 16]
    mov  w19, 0

    mov  w0, w32.WIN_VK_SHIFT
    bl   w32.u32_GetKeyState
    tst  w0, 0x8000
    b.eq .m_ctrl
    orr  w19, w19, abi.MOD_SHIFT
.m_ctrl:
    mov  w0, w32.WIN_VK_CONTROL
    bl   w32.u32_GetKeyState
    tst  w0, 0x8000
    b.eq .m_alt
    orr  w19, w19, abi.MOD_CTRL
.m_alt:
    mov  w0, w32.WIN_VK_MENU
    bl   w32.u32_GetKeyState
    tst  w0, 0x8000
    b.eq .m_caps
    orr  w19, w19, abi.MOD_ALT
.m_caps:
    mov  w0, w32.WIN_VK_CAPITAL
    bl   w32.u32_GetKeyState
    tst  w0, 1
    b.eq .m_done
    orr  w19, w19, abi.MOD_CAPS
.m_done:
    mov  w0, w19
    ldr  x19, [sp, 16]
    ldp  x29, x30, [sp], 32
    ret

// _wd_scancode_to_evdev(x0=lParam) -> w0=evdev keycode (0 if unmapped)
align 4
_wd_scancode_to_evdev:
    lsr  x9, x0, 16
    and  w10, w9, 0xFF                  // scan code
    tst  w9, 0x100                      // bit 24 of lParam = extended flag
    b.ne .ext
    // Standard PS/2 Set 1 scan codes 1..88 match Linux evdev 1:1
    cmp  w10, 88
    b.hi .zero
    mov  w0, w10
    ret
.ext:
    cmp  w10, 0x1C
    b.ne .e_47
    mov  w0, keys.KEY_KPENTER
    ret
.e_47:
    cmp  w10, 0x47
    b.ne .e_48
    mov  w0, keys.KEY_HOME
    ret
.e_48:
    cmp  w10, 0x48
    b.ne .e_49
    mov  w0, keys.KEY_UP
    ret
.e_49:
    cmp  w10, 0x49
    b.ne .e_4B
    mov  w0, keys.KEY_PAGEUP
    ret
.e_4B:
    cmp  w10, 0x4B
    b.ne .e_4D
    mov  w0, keys.KEY_LEFT
    ret
.e_4D:
    cmp  w10, 0x4D
    b.ne .e_4F
    mov  w0, keys.KEY_RIGHT
    ret
.e_4F:
    cmp  w10, 0x4F
    b.ne .e_50
    mov  w0, keys.KEY_END
    ret
.e_50:
    cmp  w10, 0x50
    b.ne .e_51
    mov  w0, keys.KEY_DOWN
    ret
.e_51:
    cmp  w10, 0x51
    b.ne .e_52
    mov  w0, keys.KEY_PAGEDOWN
    ret
.e_52:
    cmp  w10, 0x52
    b.ne .e_53
    mov  w0, keys.KEY_INSERT
    ret
.e_53:
    cmp  w10, 0x53
    b.ne .zero
    mov  w0, keys.KEY_DELETE
    ret
.zero:
    mov  w0, 0
    ret

// _wd_wndproc(x0=hwnd, w1=msg, x2=wParam, x3=lParam) -> x0=LRESULT
align 4
_wd_wndproc:
    stp  x29, x30, [sp, -96]!
    mov  x29, sp
    stp  x19, x20, [sp, 16]
    stp  x21, x22, [sp, 32]
    stp  x23, x24, [sp, 48]

    mov  x19, x0                        // hwnd
    mov  w20, w1                        // msg
    mov  x21, x2                        // wParam
    mov  x22, x3                        // lParam

    // WM_NCCREATE: stash WinDisplay* from CREATESTRUCT.lpCreateParams (+0) into GWLP_USERDATA
    cmp  w20, w32.WIN_WM_NCCREATE
    b.ne .get_ud
    ldr  x2, [x22, 0]                   // lpCreateParams = WinDisplay*
    mov  x0, x19
    mov  w1, w32.WIN_GWLP_USERDATA
    bl   w32.u32_SetWindowLongPtrA
    mov  x0, 1
    b    .done

.get_ud:
    mov  x0, x19
    mov  w1, w32.WIN_GWLP_USERDATA
    bl   w32.u32_GetWindowLongPtrA
    mov  x23, x0                        // WinDisplay*
    cbz  x23, .def_proc

    // ---- WM_CLOSE / WM_DESTROY ----
    cmp  w20, w32.WIN_WM_CLOSE
    b.eq .on_close
    cmp  w20, w32.WIN_WM_DESTROY
    b.eq .on_destroy

    // ---- WM_SETCURSOR ----
    cmp  w20, w32.WIN_WM_SETCURSOR
    b.ne .chk_focus
    and  w9, w22, 0xFFFF
    cmp  w9, w32.WIN_HTCLIENT
    b.ne .def_proc
    ldr  x0, [x23, WinDisplay.cur_h]
    cbz  x0, .def_proc
    bl   w32.u32_SetCursor
    mov  x0, 1
    b    .done

.chk_focus:
    cmp  w20, w32.WIN_WM_SETFOCUS
    b.eq .on_focus_in
    cmp  w20, w32.WIN_WM_KILLFOCUS
    b.eq .on_focus_out

    // ---- WM_DPICHANGED ----
    cmp  w20, w32.WIN_WM_DPICHANGED
    b.eq .on_dpichanged

    // ---- WM_SIZE ----
    cmp  w20, w32.WIN_WM_SIZE
    b.eq .on_size

    // ---- WM_MOUSEMOVE ----
    cmp  w20, w32.WIN_WM_MOUSEMOVE
    b.eq .on_motion

    // ---- Mouse buttons ----
    cmp  w20, w32.WIN_WM_LBUTTONDOWN
    b.eq .on_lbtn_dn
    cmp  w20, w32.WIN_WM_LBUTTONDBLCLK
    b.eq .on_lbtn_dn
    cmp  w20, w32.WIN_WM_LBUTTONUP
    b.eq .on_lbtn_up
    cmp  w20, w32.WIN_WM_RBUTTONDOWN
    b.eq .on_rbtn_dn
    cmp  w20, w32.WIN_WM_MBUTTONDOWN
    b.eq .on_mbtn_dn

    // ---- Mouse wheel ----
    cmp  w20, w32.WIN_WM_MOUSEWHEEL
    b.eq .on_wheel

    // ---- Keyboard ----
    cmp  w20, w32.WIN_WM_KEYDOWN
    b.eq .on_key_dn
    cmp  w20, w32.WIN_WM_SYSKEYDOWN
    b.eq .on_key_dn
    cmp  w20, w32.WIN_WM_KEYUP
    b.eq .on_key_up
    cmp  w20, w32.WIN_WM_SYSKEYUP
    b.eq .on_key_up
    b    .def_proc

.on_close:
    sub  sp, sp, 32
    mov  x0, sp
    mov  x1, abi.InputEvent.SIZE
    bl   linux.mem_zero
    mov  w9, abi.EV_CLOSE
    str  w9, [sp, abi.InputEvent.kind]
    mov  x0, x23
    mov  x1, sp
    bl   _wd_push_ev
    add  sp, sp, 32
    mov  x0, 0
    b    .done

.on_destroy:
    mov  w0, 0
    bl   w32.u32_PostQuitMessage
    mov  x0, 0
    b    .done

.on_focus_in:
    ldr  w9, [x23, WinDisplay.win_state]
    orr  w9, w9, abi.WIN_STATE_FOCUSED
    str  w9, [x23, WinDisplay.win_state]
    mov  w24, 1
    b    .emit_focus
.on_focus_out:
    ldr  w9, [x23, WinDisplay.win_state]
    bic  w9, w9, abi.WIN_STATE_FOCUSED
    str  w9, [x23, WinDisplay.win_state]
    mov  w24, 0
.emit_focus:
    sub  sp, sp, 32
    mov  x0, sp
    mov  x1, abi.InputEvent.SIZE
    bl   linux.mem_zero
    mov  w9, abi.EV_FOCUS
    str  w9, [sp, abi.InputEvent.kind]
    str  w24, [sp, abi.InputEvent.flags]
    mov  x0, x23
    mov  x1, sp
    bl   _wd_push_ev
    add  sp, sp, 32
    mov  x0, 0
    b    .done

.on_dpichanged:
    and  w0, w21, 0xFFFF                // new DPI X
    bl   _wd_clamp_dpi
    str  w0, [x23, WinDisplay.dpi]
    // Apply Windows' suggested physical window rect (lParam = RECT*)
    cbz  x22, .ret_zero
    ldr  w2, [x22, w32.WinRect.left]
    ldr  w3, [x22, w32.WinRect.top]
    ldr  w4, [x22, w32.WinRect.right]
    ldr  w5, [x22, w32.WinRect.bottom]
    sub  w4, w4, w2                     // suggested width
    sub  w5, w5, w3                     // suggested height
    mov  x0, x19
    mov  x1, 0
    mov  w6, w32.WIN_SWP_NOZORDER | w32.WIN_SWP_NOACTIVATE
    bl   w32.u32_SetWindowPos
    b    .ret_zero

.on_size:
    and  w9, w22, 0xFFFF                // new_phys_w
    lsr  w10, w22, 16
    and  w10, w10, 0xFFFF               // new_phys_h
    cbz  w9, .ret_zero
    cbz  w10, .ret_zero
    // Native 1:1 physical pixel surface (zero upscaling blur!)
    str  w9, [x23, WinDisplay.phys_w]
    str  w10, [x23, WinDisplay.phys_h]
    str  w9, [x23, WinDisplay.width]
    str  w10, [x23, WinDisplay.height]

    // Update WIN_STATE_MAXIMIZED via IsZoomed
    stp  x9, x10, [sp, -16]!
    mov  x0, x19
    bl   w32.u32_IsZoomed
    ldr  w11, [x23, WinDisplay.win_state]
    bic  w11, w11, abi.WIN_STATE_MAXIMIZED
    cbz  w0, .nz_ok
    orr  w11, w11, abi.WIN_STATE_MAXIMIZED
.nz_ok:
    str  w11, [x23, WinDisplay.win_state]
    ldp  x9, x10, [sp], 16

    sub  sp, sp, 32
    mov  x0, sp
    mov  x1, abi.InputEvent.SIZE
    bl   linux.mem_zero
    mov  w11, abi.EV_RESIZE
    str  w11, [sp, abi.InputEvent.kind]
    str  w9, [sp, abi.InputEvent.a]
    str  w10, [sp, abi.InputEvent.b]
    ldr  w11, [x23, WinDisplay.dpi]
    str  w11, [sp, abi.InputEvent.c]    // carry active DPI for WM_DPICHANGED
    mov  x0, x23
    mov  x1, sp
    bl   _wd_push_ev
    add  sp, sp, 32
    b    .ret_zero

.on_motion:
    // Check if actively edge-resizing via SetCapture
    ldr  w24, [x23, WinDisplay.resizing]
    cbz  w24, .motion_normal

    sub  sp, sp, 16
    mov  x0, sp
    bl   w32.u32_GetCursorPos
    ldr  w9, [sp, w32.WinPoint.x]       // cur_mx
    ldr  w10, [sp, w32.WinPoint.y]      // cur_my
    add  sp, sp, 16

    ldr  w11, [x23, WinDisplay.rsz_mx]
    ldr  w12, [x23, WinDisplay.rsz_my]
    sub  w9, w9, w11                    // dx
    sub  w10, w10, w12                  // dy

    ldr  w1, [x23, WinDisplay.rsz_rect + w32.WinRect.left]
    ldr  w2, [x23, WinDisplay.rsz_rect + w32.WinRect.top]
    ldr  w3, [x23, WinDisplay.rsz_rect + w32.WinRect.right]
    ldr  w4, [x23, WinDisplay.rsz_rect + w32.WinRect.bottom]

    tst  w24, abi.EDGE_LEFT
    b.eq .rsz_r
    add  w1, w1, w9
.rsz_r:
    tst  w24, abi.EDGE_RIGHT
    b.eq .rsz_t
    add  w3, w3, w9
.rsz_t:
    tst  w24, abi.EDGE_TOP
    b.eq .rsz_b
    add  w2, w2, w10
.rsz_b:
    tst  w24, abi.EDGE_BOTTOM
    b.eq .rsz_apply
    add  w4, w4, w10
.rsz_apply:
    sub  w3, w3, w1                     // new_phys_w
    sub  w4, w4, w2                     // new_phys_h
    // Clamp minimum physical size to 320x200 logical pixels at active DPI
    ldr  w11, [x23, WinDisplay.dpi]
    cbnz w11, .rsz_dpi_ok
    mov  w11, w32.WIN_DEFAULT_DPI
.rsz_dpi_ok:
    mov  w12, 320
    mul  w12, w12, w11
    mov  w13, w32.WIN_DEFAULT_DPI
    udiv w12, w12, w13                  // min_phys_w
    cmp  w3, w12
    b.ge .rw_ok
    mov  w3, w12
.rw_ok:
    mov  w12, 200
    mul  w12, w12, w11
    udiv w12, w12, w13                  // min_phys_h
    cmp  w4, w12
    b.ge .rh_ok
    mov  w4, w12
.rh_ok:
    mov  x0, x19
    mov  w5, 1
    bl   w32.u32_MoveWindow
    b    .ret_zero

.motion_normal:
    sxth w12, w22                       // 1:1 physical client X
    lsr  w13, w22, 16
    sxth w13, w13                       // 1:1 physical client Y

    sub  sp, sp, 32
    mov  x0, sp
    mov  x1, abi.InputEvent.SIZE
    bl   linux.mem_zero
    mov  w11, abi.EV_POINTER_MOTION
    str  w11, [sp, abi.InputEvent.kind]
    str  w12, [sp, abi.InputEvent.a]
    str  w13, [sp, abi.InputEvent.b]
    mov  x0, x23
    mov  x1, sp
    bl   _wd_push_ev
    add  sp, sp, 32
    b    .ret_zero

.on_lbtn_up:
    ldr  w9, [x23, WinDisplay.resizing]
    cbz  w9, .lbtn_up_ev
    str  wzr, [x23, WinDisplay.resizing]
    bl   w32.u32_ReleaseCapture
    b    .ret_zero
.lbtn_up_ev:
    sub  sp, sp, 32
    mov  x0, sp
    mov  x1, abi.InputEvent.SIZE
    bl   linux.mem_zero
    mov  w11, abi.EV_POINTER_BUTTON
    str  w11, [sp, abi.InputEvent.kind]
    mov  w11, abi.EVF_RELEASE
    str  w11, [sp, abi.InputEvent.flags]
    mov  w11, abi.BTN_LEFT
    str  w11, [sp, abi.InputEvent.c]
    mov  x0, x23
    mov  x1, sp
    bl   _wd_push_ev
    add  sp, sp, 32
    b    .ret_zero

.on_lbtn_dn:
    mov  w24, abi.BTN_LEFT
    b    .emit_btn
.on_rbtn_dn:
    mov  w24, abi.BTN_RIGHT
    b    .emit_btn
.on_mbtn_dn:
    mov  w24, abi.BTN_MIDDLE
.emit_btn:
    sxth w12, w22                       // 1:1 physical client X
    lsr  w13, w22, 16
    sxth w13, w13                       // 1:1 physical client Y

    sub  sp, sp, 32
    mov  x0, sp
    mov  x1, abi.InputEvent.SIZE
    bl   linux.mem_zero
    mov  w11, abi.EV_POINTER_BUTTON
    str  w11, [sp, abi.InputEvent.kind]
    mov  w11, abi.EVF_PRESS
    str  w11, [sp, abi.InputEvent.flags]
    str  w12, [sp, abi.InputEvent.a]
    str  w13, [sp, abi.InputEvent.b]
    str  w24, [sp, abi.InputEvent.c]
    mov  x0, x23
    mov  x1, sp
    bl   _wd_push_ev
    add  sp, sp, 32
    b    .ret_zero

.on_wheel:
    asr  w9, w21, 16                    // signed wheel delta (+120 up, -120 down)
    neg  w9, w9                         // Rotom convention: <0 scroll up, >0 scroll down
    sub  sp, sp, 32
    mov  x0, sp
    mov  x1, abi.InputEvent.SIZE
    bl   linux.mem_zero
    mov  w10, abi.EV_POINTER_AXIS
    str  w10, [sp, abi.InputEvent.kind]
    str  w9, [sp, abi.InputEvent.a]
    mov  x0, x23
    mov  x1, sp
    bl   _wd_push_ev
    add  sp, sp, 32
    b    .ret_zero

.on_key_dn:
    mov  w24, abi.EVF_PRESS
    b    .emit_key
.on_key_up:
    mov  w24, abi.EVF_RELEASE
.emit_key:
    mov  x0, x22
    bl   _wd_scancode_to_evdev
    cbz  w0, .ret_zero
    mov  w21, w0                        // evdev keycode
    bl   _wd_get_mods
    mov  w22, w0                        // mods

    sub  sp, sp, 32
    mov  x0, sp
    mov  x1, abi.InputEvent.SIZE
    bl   linux.mem_zero
    mov  w9, abi.EV_KEY
    str  w9, [sp, abi.InputEvent.kind]
    str  w24, [sp, abi.InputEvent.flags]
    str  w21, [sp, abi.InputEvent.a]
    str  w22, [sp, abi.InputEvent.b]
    str  wzr, [sp, abi.InputEvent.c]    // xkb_sym = 0 (keys_encode_xkb uses evdev + mods)
    mov  x0, x23
    mov  x1, sp
    bl   _wd_push_ev
    add  sp, sp, 32
    b    .ret_zero

.def_proc:
    mov  x0, x19
    mov  w1, w20
    mov  x2, x21
    mov  x3, x22
    bl   w32.u32_DefWindowProcA
    b    .done

.ret_zero:
    mov  x0, 0
.done:
    ldp  x23, x24, [sp, 48]
    ldp  x21, x22, [sp, 32]
    ldp  x19, x20, [sp, 16]
    ldp  x29, x30, [sp], 96
    ret

// win_disp_open(x0=WinDisplay*, w1=log_width, w2=log_height, w3=show_flag, x4=title_cstr) -> x0=0 ok, -1 err
align 4
win_disp_open:
    stp  x29, x30, [sp, -80]!
    mov  x29, sp
    stp  x19, x20, [sp, 16]
    stp  x21, x22, [sp, 32]
    stp  x23, x24, [sp, 48]
    stp  x25, x26, [sp, 64]

    mov  x19, x0                        // WinDisplay*
    mov  w20, w1                        // logical width
    mov  w21, w2                        // logical height
    mov  w22, w3                        // show_flag (1=show, 0=hidden)
    mov  x23, x4                        // title

    mov  x0, x19
    mov  x1, WinDisplay.SIZE
    bl   linux.mem_zero

    // Enable Per-Monitor DPI Awareness v2 (handles 100%/125%/150%/175%/200%+ & WM_DPICHANGED)
    movi x0, w32.WIN_DPI_AWARENESS_CONTEXT_PM_V2
    bl   w32.u32_SetProcessDpiAwarenessContext
    cbnz x0, .dpi_q
    bl   w32.u32_SetProcessDPIAware

.dpi_q:
    bl   w32.u32_GetDpiForSystem
    bl   _wd_clamp_dpi
    str  w0, [x19, WinDisplay.dpi]

    // Scale requested logical window size -> OS physical pixel size
    mov  w1, w0
    mov  w0, w20
    bl   _wd_log_to_phys_dim
    mov  w25, w0                        // phys_w

    ldr  w1, [x19, WinDisplay.dpi]
    mov  w0, w21
    bl   _wd_log_to_phys_dim
    mov  w26, w0                        // phys_h

    str  w25, [x19, WinDisplay.width]
    str  w26, [x19, WinDisplay.height]
    str  w25, [x19, WinDisplay.phys_w]
    str  w26, [x19, WinDisplay.phys_h]

    mov  x0, 0
    bl   w32.k32_GetModuleHandleA
    mov  x24, x0
    str  x24, [x19, WinDisplay.hinst]

    // Default arrow cursor
    mov  x0, 0
    mov  x1, w32.WIN_IDC_ARROW
    bl   w32.u32_LoadCursorA
    str  x0, [x19, WinDisplay.cur_h]

    // RegisterClassExA
    sub  sp, sp, 128                    // +0..31 outargs, +32..111 WndClassExA
    add  x0, sp, 32
    mov  x1, w32.WinWndClassExA.SIZE
    bl   linux.mem_zero
    mov  w9, w32.WinWndClassExA.SIZE
    str  w9, [sp, 32 + w32.WinWndClassExA.cbSize]
    mov  w9, w32.WIN_CS_HREDRAW | w32.WIN_CS_VREDRAW | w32.WIN_CS_DBLCLKS
    str  w9, [sp, 32 + w32.WinWndClassExA.style]
    addr x9, _wd_wndproc
    str  x9, [sp, 32 + w32.WinWndClassExA.lpfnWndProc]
    str  x24, [sp, 32 + w32.WinWndClassExA.hInstance]
    ldr  x9, [x19, WinDisplay.cur_h]
    str  x9, [sp, 32 + w32.WinWndClassExA.hCursor]
    addr x9, s_win_cls
    str  x9, [sp, 32 + w32.WinWndClassExA.lpszClassName]
    add  x0, sp, 32
    bl   w32.u32_RegisterClassExA

    // Center physical window on primary display
    mov  w0, w32.WIN_SM_CXSCREEN
    bl   w32.u32_GetSystemMetrics
    sub  w9, w0, w25
    asr  w9, w9, 1
    cmp  w9, 0
    b.ge .cx_ok
    mov  w9, 40
.cx_ok:
    mov  w0, w32.WIN_SM_CYSCREEN
    stp  x9, xzr, [sp, -16]!
    bl   w32.u32_GetSystemMetrics
    ldp  x9, xzr, [sp], 16
    sub  w10, w0, w26
    asr  w10, w10, 1
    cmp  w10, 0
    b.ge .cy_ok
    mov  w10, 40
.cy_ok:
    // CreateWindowExA(WS_EX_LAYERED | WS_EX_APPWINDOW, cls, title, WS_POPUP|..., x, y, phys_w, phys_h, 0, 0, hinst, WinDisplay*)
    str  xzr, [sp, 0]                   // hWndParent = NULL
    str  xzr, [sp, 8]                   // hMenu = NULL
    str  x24, [sp, 16]                  // hInstance
    str  x19, [sp, 24]                  // lpParam = WinDisplay*

    movi x0, w32.WIN_WS_EX_LAYERED | w32.WIN_WS_EX_APPWINDOW
    addr x1, s_win_cls
    mov  x2, x23
    movi x3, w32.WIN_WS_POPUP | w32.WIN_WS_MINIMIZEBOX | w32.WIN_WS_MAXIMIZEBOX | w32.WIN_WS_SYSMENU
    sxtw x4, w9                         // X
    sxtw x5, w10                        // Y
    mov  w6, w25                        // nWidth (physical)
    mov  w7, w26                        // nHeight (physical)
    bl   w32.u32_CreateWindowExA
    add  sp, sp, 128

    cbz  x0, .fail
    str  x0, [x19, WinDisplay.hwnd]

    // Re-check per-monitor DPI on the actual created HWND
    bl   w32.u32_GetDpiForWindow
    bl   _wd_clamp_dpi
    ldr  w9, [x19, WinDisplay.dpi]
    cmp  w0, w9
    b.eq .dpi_matched
    str  w0, [x19, WinDisplay.dpi]
    mov  w1, w0
    mov  w0, w20
    bl   _wd_log_to_phys_dim
    mov  w25, w0
    ldr  w1, [x19, WinDisplay.dpi]
    mov  w0, w21
    bl   _wd_log_to_phys_dim
    mov  w26, w0
    str  w25, [x19, WinDisplay.phys_w]
    str  w26, [x19, WinDisplay.phys_h]
    ldr  x0, [x19, WinDisplay.hwnd]
    mov  x1, 0
    mov  w2, 0
    mov  w3, 0
    mov  w4, w25
    mov  w5, w26
    mov  w6, w32.WIN_SWP_NOMOVE | w32.WIN_SWP_NOZORDER | w32.WIN_SWP_NOACTIVATE
    bl   w32.u32_SetWindowPos
.dpi_matched:
    str  w25, [x19, WinDisplay.width]
    str  w26, [x19, WinDisplay.height]
    str  w25, [x19, WinDisplay.phys_w]
    str  w26, [x19, WinDisplay.phys_h]
    mov  w9, abi.WIN_STATE_CSD | abi.WIN_STATE_FOCUSED
    str  w9, [x19, WinDisplay.win_state]

    // Create memory DC for DIBSection presentation
    mov  x0, 0
    bl   w32.gdi_CreateCompatibleDC
    str  x0, [x19, WinDisplay.mem_dc]

    cbz  w22, .ok
    ldr  x0, [x19, WinDisplay.hwnd]
    mov  w1, w32.WIN_SW_SHOWNORMAL
    bl   w32.u32_ShowWindow

.ok:
    mov  x0, 0
    b    .done
.fail:
    mov  x0, -1
.done:
    ldp  x25, x26, [sp, 64]
    ldp  x23, x24, [sp, 48]
    ldp  x21, x22, [sp, 32]
    ldp  x19, x20, [sp, 16]
    ldp  x29, x30, [sp], 80
    ret

// win_disp_pump(x0=WinDisplay*) -> drains all queued Win32 messages into ev_q
align 4
win_disp_pump:
    stp  x29, x30, [sp, -64]!
    mov  x29, sp
.lp:
    mov  x0, sp
    add  x0, x0, 16                     // &msg (48B at sp+16..63)
    mov  x1, 0
    mov  w2, 0
    mov  w3, 0
    mov  w4, w32.WIN_PM_REMOVE
    bl   w32.u32_PeekMessageA
    cbz  w0, .done
    add  x0, sp, 16
    bl   w32.u32_TranslateMessage
    add  x0, sp, 16
    bl   w32.u32_DispatchMessageA
    b    .lp
.done:
    ldp  x29, x30, [sp], 64
    ret

// win_disp_next_event(x0=WinDisplay*, x1=abi.InputEvent* out) -> w0=1 if popped else 0
align 4
win_disp_next_event:
    ldr  w9, [x0, WinDisplay.ev_head]
    ldr  w10, [x0, WinDisplay.ev_tail]
    cmp  w9, w10
    b.eq .empty
    add  x11, x0, WinDisplay.ev_q
    add  x11, x11, x9, lsl 5
    ldp  x2, x3, [x11, 0]
    ldp  x4, x5, [x11, 16]
    stp  x2, x3, [x1, 0]
    stp  x4, x5, [x1, 16]
    add  w9, w9, 1
    and  w9, w9, WIN_EV_MASK
    str  w9, [x0, WinDisplay.ev_head]
    mov  w0, 1
    ret
.empty:
    mov  w0, 0
    ret

// ---- Exact Box-Area Premultiplied SWAR DPI Upscaler ----

// _wd_ensure_scale_buf(x0=WinDisplay*, w1=sw, w2=dw) -> x0=scale_buf or 0
align 4
_wd_ensure_scale_buf:
    stp  x29, x30, [sp, -48]!
    mov  x29, sp
    stp  x19, x20, [sp, 16]
    stp  x21, x22, [sp, 32]

    mov  x19, x0                        // WinDisplay*
    mov  w20, w1                        // sw
    mov  w21, w2                        // dw

    ldr  x22, [x19, WinDisplay.scale_buf]
    cbz  x22, .alloc
    ldr  w9, [x19, WinDisplay.scale_cap]
    cmp  w21, w9
    b.ls .chk_lut

.alloc:
    cbz  x22, .do_alloc
    mov  x0, x22
    mov  x1, 0
    bl   w32.win_munmap
    str  xzr, [x19, WinDisplay.scale_buf]
    str  wzr, [x19, WinDisplay.scale_cap]
    str  wzr, [x19, WinDisplay.scale_sw]
    str  wzr, [x19, WinDisplay.scale_dw]

.do_alloc:
    mov  w0, w21
    mov  w9, 12                         // x_lut(4) + row_a(4) + row_b(4) per dst px
    mul  x0, x0, x9
    bl   w32.win_mmap_anon
    cmp  x0, 0
    b.lt .fail
    mov  x22, x0
    str  x22, [x19, WinDisplay.scale_buf]
    str  w21, [x19, WinDisplay.scale_cap]
    str  wzr, [x19, WinDisplay.scale_sw]
    str  wzr, [x19, WinDisplay.scale_dw]

.chk_lut:
    ldr  w9, [x19, WinDisplay.scale_sw]
    cmp  w9, w20
    b.ne .build_lut
    ldr  w9, [x19, WinDisplay.scale_dw]
    cmp  w9, w21
    b.eq .ok

.build_lut:
    mov  w9, 0                          // dx = 0..dw-1
    mov  w11, w20                       // sw (u64)
    mov  w12, w21                       // dw (u64)
.lut_lp:
    cmp  w9, w21
    b.hs .lut_done
    mov  w10, w9
    mul  x10, x10, x11                  // dx * sw
    udiv x13, x10, x12                  // i0 = (dx * sw) / dw
    cmp  w21, w20
    b.lo .lut_nearest

    add  x10, x10, x11                  // (dx + 1) * sw
    sub  x14, x10, 1
    udiv x14, x14, x12                  // i1 = ((dx + 1) * sw - 1) / dw
    sub  w15, w20, 1
    cmp  w14, w15
    b.ls .i1_ok
    mov  w14, w15
.i1_ok:
    cmp  w13, w14
    b.ne .straddle
.lut_nearest:
    mov  w14, 0
    b    .st_lut

.straddle:
    // w1 = (((dx + 1) * sw - i1 * dw) * 256 + sw/2) / sw
    mul  x15, x14, x12
    sub  x10, x10, x15
    lsl  x10, x10, 8
    lsr  x15, x11, 1
    add  x10, x10, x15
    udiv x10, x10, x11
    cmp  w10, 256
    b.lo .w1_ok
    mov  w13, w14
    mov  w14, 0
    b    .st_lut
.w1_ok:
    mov  w14, w10

.st_lut:
    lsl  w13, w13, 16
    orr  w13, w13, w14
    str  w13, [x22, x9, lsl 2]
    add  w9, w9, 1
    b    .lut_lp

.lut_done:
    str  w20, [x19, WinDisplay.scale_sw]
    str  w21, [x19, WinDisplay.scale_dw]

.ok:
    mov  x0, x22
    b    .done
.fail:
    mov  x0, 0
.done:
    ldp  x21, x22, [sp, 32]
    ldp  x19, x20, [sp, 16]
    ldp  x29, x30, [sp], 48
    ret

// _wd_hscale_row(x0=src_row, x1=dst_row, x2=x_lut, w3=dw)
align 4
_wd_hscale_row:
    movi x14, 0x00FF00FF
    movi x15, 0x00800080
    mov  w4, 0
.lp:
    cmp  w4, w3
    b.hs .done
    ldr  w5, [x2, x4, lsl 2]
    lsr  w6, w5, 16                     // i0
    and  w5, w5, 0xFFFF                 // w1 (0..255)
    ldr  w7, [x0, x6, lsl 2]            // p0
    cbz  w5, .st
    add  w6, w6, 1
    ldr  w8, [x0, x6, lsl 2]            // p1
    mov  w9, 256
    sub  w9, w9, w5                     // w0 = 256 - w1

    // SWAR premultiplied RB channels
    and  x10, x7, x14
    and  x11, x8, x14
    mul  x10, x10, x9
    mul  x11, x11, x5
    add  x10, x10, x11
    add  x10, x10, x15
    lsr  x10, x10, 8
    and  x10, x10, x14

    // SWAR premultiplied AG channels
    lsr  x11, x7, 8
    and  x11, x11, x14
    lsr  x12, x8, 8
    and  x12, x12, x14
    mul  x11, x11, x9
    mul  x12, x12, x5
    add  x11, x11, x12
    add  x11, x11, x15
    lsr  x11, x11, 8
    and  x11, x11, x14
    lsl  x11, x11, 8

    orr  w7, w10, w11
.st:
    str  w7, [x1, x4, lsl 2]
    add  w4, w4, 1
    b    .lp
.done:
    ret

// _wd_vblend_row(x0=row_a, x1=row_b, x2=dst_row, w3=dw, w4=wy1)
align 4
_wd_vblend_row:
    movi x14, 0x00FF00FF
    movi x15, 0x00800080
    mov  w9, 256
    sub  w9, w9, w4                     // w0 = 256 - wy1
    mov  w5, 0
.lp:
    cmp  w5, w3
    b.hs .done
    ldr  w7, [x0, x5, lsl 2]
    ldr  w8, [x1, x5, lsl 2]

    and  x10, x7, x14
    and  x11, x8, x14
    mul  x10, x10, x9
    mul  x11, x11, x4
    add  x10, x10, x11
    add  x10, x10, x15
    lsr  x10, x10, 8
    and  x10, x10, x14

    lsr  x11, x7, 8
    and  x11, x11, x14
    lsr  x12, x8, 8
    and  x12, x12, x14
    mul  x11, x11, x9
    mul  x12, x12, x4
    add  x11, x11, x12
    add  x11, x11, x15
    lsr  x11, x11, 8
    and  x11, x11, x14
    lsl  x11, x11, 8

    orr  w7, w10, w11
    str  w7, [x2, x5, lsl 2]
    add  w5, w5, 1
    b    .lp
.done:
    ret

// _wd_blit_box_area(x0=WinDisplay*, x1=src, w2=sw, w3=sh, x4=dst, w5=dw, w6=dh)
align 4
_wd_blit_box_area:
    stp  x29, x30, [sp, -112]!
    mov  x29, sp
    stp  x19, x20, [sp, 16]
    stp  x21, x22, [sp, 32]
    stp  x23, x24, [sp, 48]
    stp  x25, x26, [sp, 64]
    stp  x27, x28, [sp, 80]

    mov  x19, x1                        // src
    mov  w20, w2                        // sw
    mov  w21, w3                        // sh
    mov  x22, x4                        // dst
    mov  w23, w5                        // dw
    mov  w24, w6                        // dh

    mov  w1, w20
    mov  w2, w23
    bl   _wd_ensure_scale_buf
    cbz  x0, .done
    mov  x25, x0                        // x_lut

    mov  w9, w23
    lsl  x9, x9, 2                      // dw * 4
    add  x26, x25, x9                   // row_a
    add  x27, x26, x9                   // row_b

    mov  w28, -1                        // cached_a
    str  w28, [sp, 96]                  // cached_b = -1
    str  wzr, [sp, 100]                 // dy = 0

.row_lp:
    ldr  w9, [sp, 100]                  // dy
    cmp  w9, w24
    b.hs .done

    // Box-area vertical mapping: (dy, dh, sh) -> sy0 (w13), wy1 (w14)
    mov  w10, w9
    mov  w11, w21                       // sh
    mov  w12, w24                       // dh
    mul  x10, x10, x11                  // dy * sh
    udiv x13, x10, x12                  // sy0 = (dy * sh) / dh
    cmp  w24, w21
    b.lo .y_near

    add  x10, x10, x11                  // (dy + 1) * sh
    sub  x14, x10, 1
    udiv x14, x14, x12                  // sy1
    sub  w15, w21, 1
    cmp  w14, w15
    b.ls .sy1_ok
    mov  w14, w15
.sy1_ok:
    cmp  w13, w14
    b.ne .y_straddle
.y_near:
    mov  w14, 0
    b    .have_y

.y_straddle:
    mul  x15, x14, x12
    sub  x10, x10, x15
    lsl  x10, x10, 8
    lsr  x15, x11, 1
    add  x10, x10, x15
    udiv x10, x10, x11
    cmp  w10, 256
    b.lo .wy1_ok
    mov  w13, w14
    mov  w14, 0
    b    .have_y
.wy1_ok:
    mov  w14, w10

.have_y:
    // Save sy0 (w13) & wy1 (w14) at [sp, 104] & [sp, 108]
    str  w13, [sp, 104]
    str  w14, [sp, 108]

    // Ensure row_a (x26) holds horizontally-scaled src row sy0
    cmp  w28, w13
    b.eq .row_a_ready
    ldr  w9, [sp, 96]                   // cached_b
    cmp  w9, w13
    b.ne .compute_a
    // Swap row_a <-> row_b and cached_a <-> cached_b
    mov  x10, x26
    mov  x26, x27
    mov  x27, x10
    str  w28, [sp, 96]
    mov  w28, w13
    b    .row_a_ready

.compute_a:
    mov  w9, w13
    mov  w10, w20
    mul  x9, x9, x10
    add  x0, x19, x9, lsl 2             // src + sy0 * sw * 4
    mov  x1, x26
    mov  x2, x25
    mov  w3, w23
    bl   _wd_hscale_row
    ldr  w28, [sp, 104]                 // cached_a = sy0

.row_a_ready:
    ldr  w14, [sp, 108]                 // wy1
    cbnz w14, .blend_y

    // wy1 == 0: direct fast memcpy of row_a -> dst_row!
    ldr  w9, [sp, 100]                  // dy
    mov  w10, w23
    mul  x9, x9, x10
    add  x0, x22, x9, lsl 2             // dst_row
    mov  x1, x26
    mov  w2, w23
    lsl  x2, x2, 2
    bl   linux.mem_copy
    b    .row_next

.blend_y:
    ldr  w13, [sp, 104]
    add  w13, w13, 1                    // sy1 = sy0 + 1
    ldr  w9, [sp, 96]                   // cached_b
    cmp  w9, w13
    b.eq .row_b_ready
    mov  w9, w13
    mov  w10, w20
    mul  x9, x9, x10
    add  x0, x19, x9, lsl 2             // src + sy1 * sw * 4
    mov  x1, x27
    mov  x2, x25
    mov  w3, w23
    bl   _wd_hscale_row
    ldr  w13, [sp, 104]
    add  w13, w13, 1
    str  w13, [sp, 96]                  // cached_b = sy1

.row_b_ready:
    ldr  w9, [sp, 100]                  // dy
    mov  w10, w23
    mul  x9, x9, x10
    add  x2, x22, x9, lsl 2             // dst_row
    mov  x0, x26
    mov  x1, x27
    mov  w3, w23
    ldr  w4, [sp, 108]                  // wy1
    bl   _wd_vblend_row

.row_next:
    ldr  w9, [sp, 100]
    add  w9, w9, 1
    str  w9, [sp, 100]
    b    .row_lp

.done:
    ldp  x27, x28, [sp, 80]
    ldp  x25, x26, [sp, 64]
    ldp  x23, x24, [sp, 48]
    ldp  x21, x22, [sp, 32]
    ldp  x19, x20, [sp, 16]
    ldp  x29, x30, [sp], 112
    ret

// win_disp_present(x0=WinDisplay*, x1=abi.Surface*)
align 4
win_disp_present:
    stp  x29, x30, [sp, -64]!
    mov  x29, sp
    stp  x19, x20, [sp, 16]
    stp  x21, x22, [sp, 32]
    stp  x23, x24, [sp, 48]

    mov  x19, x0                        // WinDisplay*
    mov  x20, x1                        // Surface*
    ldr  x21, [x19, WinDisplay.hwnd]
    cbz  x21, .done
    ldr  x22, [x20, abi.Surface.pixels]
    cbz  x22, .done
    ldr  w9, [x20, abi.Surface.width]
    ldr  w10, [x20, abi.Surface.height]
    cbz  w9, .done
    cbz  w10, .done

    // Target physical DIB dimensions (matches OS DPI-scaled window size)
    ldr  w23, [x19, WinDisplay.phys_w]
    ldr  w24, [x19, WinDisplay.phys_h]
    cbnz w23, .pw_ok
    mov  w23, w9
.pw_ok:
    cbnz w24, .ph_ok
    mov  w24, w10
.ph_ok:

    // Recreate DIBSection if physical dimensions changed or missing
    ldr  w9, [x19, WinDisplay.dib_w]
    ldr  w10, [x19, WinDisplay.dib_h]
    cmp  w9, w23
    b.ne .recreate_dib
    cmp  w10, w24
    b.ne .recreate_dib
    ldr  x9, [x19, WinDisplay.dib_bits]
    cbnz x9, .copy_pixels

.recreate_dib:
    ldr  x0, [x19, WinDisplay.hbmp]
    cbz  x0, .new_dib
    bl   w32.gdi_DeleteObject
    str  xzr, [x19, WinDisplay.hbmp]
    str  xzr, [x19, WinDisplay.dib_bits]

.new_dib:
    sub  sp, sp, 64                     // +0..39 WinBitmapInfoHeader, +48..55 ppvBits
    mov  x0, sp
    mov  x1, w32.WinBitmapInfoHeader.SIZE
    bl   linux.mem_zero
    mov  w9, w32.WinBitmapInfoHeader.SIZE
    str  w9, [sp, w32.WinBitmapInfoHeader.biSize]
    str  w23, [sp, w32.WinBitmapInfoHeader.biWidth]
    neg  w9, w24                        // negative height = top-down DIB!
    str  w9, [sp, w32.WinBitmapInfoHeader.biHeight]
    mov  w9, 1
    strh w9, [sp, w32.WinBitmapInfoHeader.biPlanes]
    mov  w9, 32
    strh w9, [sp, w32.WinBitmapInfoHeader.biBitCount]
    str  wzr, [sp, w32.WinBitmapInfoHeader.biCompression]

    ldr  x0, [x19, WinDisplay.mem_dc]
    mov  x1, sp                         // pbmi
    mov  w2, w32.WIN_DIB_RGB_COLORS
    add  x3, sp, 48                     // &bits
    str  xzr, [sp, 48]
    mov  x4, 0
    mov  w5, 0
    bl   w32.gdi_CreateDIBSection
    ldr  x9, [sp, 48]
    add  sp, sp, 64
    cbz  x0, .done
    cbz  x9, .done

    str  x0, [x19, WinDisplay.hbmp]
    str  x9, [x19, WinDisplay.dib_bits]
    str  w23, [x19, WinDisplay.dib_w]
    str  w24, [x19, WinDisplay.dib_h]

    mov  x1, x0
    ldr  x0, [x19, WinDisplay.mem_dc]
    bl   w32.gdi_SelectObject

.copy_pixels:
    ldr  w2, [x20, abi.Surface.width]
    ldr  w3, [x20, abi.Surface.height]
    cmp  w2, w23
    b.ne .do_scale
    cmp  w3, w24
    b.ne .do_scale

    // 100% DPI (1:1): bit-for-bit identical premultiplied 0xAARRGGBB -> BGRA DIB!
    ldr  x0, [x19, WinDisplay.dib_bits]
    mov  x1, x22
    mov  w2, w23
    mov  w9, w24
    mul  x2, x2, x9
    lsl  x2, x2, 2
    bl   linux.mem_copy
    b    .present_ulw

.do_scale:
    // HiDPI (>100% OS scaling): crisp box-area SWAR premultiplied resample
    mov  x0, x19
    mov  x1, x22
    ldr  w2, [x20, abi.Surface.width]
    ldr  w3, [x20, abi.Surface.height]
    ldr  x4, [x19, WinDisplay.dib_bits]
    mov  w5, w23
    mov  w6, w24
    bl   _wd_blit_box_area

.present_ulw:

    // UpdateLayeredWindow(hwnd, screenDC, NULL, &size, memDC, &ptSrc, 0, &blend, ULW_ALPHA)
    mov  x0, 0
    bl   w32.u32_GetDC
    mov  x22, x0                        // screenDC

    sub  sp, sp, 48                     // +0 outarg dwFlags, +16 size, +24 ptSrc, +32 blend
    mov  w9, w32.WIN_ULW_ALPHA
    str  w9, [sp, 0]
    str  w23, [sp, 16 + w32.WinSize.cx]
    str  w24, [sp, 16 + w32.WinSize.cy]
    str  xzr, [sp, 24]                  // ptSrc = (0, 0)
    movi x9, 0x01FF0000                 // AC_SRC_OVER(0), 0, alpha=255, AC_SRC_ALPHA(1)
    str  w9, [sp, 32]

    mov  x0, x21                        // hwnd
    mov  x1, x22                        // hdcDst
    mov  x2, 0                          // pptDst = NULL (keep window position)
    add  x3, sp, 16                     // psize
    ldr  x4, [x19, WinDisplay.mem_dc]   // hdcSrc
    add  x5, sp, 24                     // pptSrc
    mov  w6, 0                          // crKey
    add  x7, sp, 32                     // pblend
    bl   w32.u32_UpdateLayeredWindow
    add  sp, sp, 48

    mov  x0, 0
    mov  x1, x22
    bl   w32.u32_ReleaseDC

.done:
    ldp  x23, x24, [sp, 48]
    ldp  x21, x22, [sp, 32]
    ldp  x19, x20, [sp, 16]
    ldp  x29, x30, [sp], 64
    ret

// win_disp_set_title(x0=WinDisplay*, x1=cstr)
align 4
win_disp_set_title:
    cbz  x0, .done
    ldr  x0, [x0, WinDisplay.hwnd]
    cbz  x0, .done
    b    w32.u32_SetWindowTextA
.done:
    ret

// win_disp_window_op(x0=WinDisplay*, w1=op, w2=arg)
align 4
win_disp_window_op:
    stp  x29, x30, [sp, -48]!
    mov  x29, sp
    stp  x19, x20, [sp, 16]
    str  x21, [sp, 32]

    mov  x19, x0                        // WinDisplay*
    mov  w20, w1                        // op
    mov  w21, w2                        // arg
    ldr  x0, [x19, WinDisplay.hwnd]
    cbz  x0, .done

    cmp  w20, abi.WIN_OP_START_MOVE
    b.eq .op_move
    cmp  w20, abi.WIN_OP_START_RESIZE
    b.eq .op_resize
    cmp  w20, abi.WIN_OP_MINIMIZE
    b.eq .op_min
    cmp  w20, abi.WIN_OP_TOGGLE_MAX
    b.eq .op_max
    cmp  w20, abi.WIN_OP_SET_CURSOR
    b.eq .op_cursor
    b    .done

.op_move:
    bl   w32.u32_ReleaseCapture
    ldr  x0, [x19, WinDisplay.hwnd]
    mov  w1, w32.WIN_WM_NCLBUTTONDOWN
    mov  x2, w32.WIN_HTCAPTION
    mov  x3, 0
    bl   w32.u32_SendMessageA
    b    .done

.op_resize:
    str  w21, [x19, WinDisplay.resizing]
    ldr  x0, [x19, WinDisplay.hwnd]
    add  x1, x19, WinDisplay.rsz_rect
    bl   w32.u32_GetWindowRect
    add  x0, x19, WinDisplay.rsz_mx
    bl   w32.u32_GetCursorPos
    ldr  x0, [x19, WinDisplay.hwnd]
    bl   w32.u32_SetCapture
    b    .done

.op_min:
    ldr  x0, [x19, WinDisplay.hwnd]
    mov  w1, w32.WIN_SW_MINIMIZE
    bl   w32.u32_ShowWindow
    b    .done

.op_max:
    ldr  x0, [x19, WinDisplay.hwnd]
    bl   w32.u32_IsZoomed
    mov  w1, w32.WIN_SW_MAXIMIZE
    cbz  w0, .do_sw
    mov  w1, w32.WIN_SW_RESTORE
.do_sw:
    ldr  x0, [x19, WinDisplay.hwnd]
    bl   w32.u32_ShowWindow
    b    .done

.op_cursor:
    str  w21, [x19, WinDisplay.cur_shape]
    mov  x1, w32.WIN_IDC_ARROW
    cmp  w21, abi.CURSOR_SHAPE_TEXT
    b.ne .c_ptr
    mov  x1, w32.WIN_IDC_IBEAM
    b    .c_load
.c_ptr:
    cmp  w21, abi.CURSOR_SHAPE_POINTER
    b.ne .c_ew
    mov  x1, w32.WIN_IDC_HAND
    b    .c_load
.c_ew:
    cmp  w21, abi.CURSOR_SHAPE_EW
    b.ne .c_ns
    mov  x1, w32.WIN_IDC_SIZEWE
    b    .c_load
.c_ns:
    cmp  w21, abi.CURSOR_SHAPE_NS
    b.ne .c_nwse
    mov  x1, w32.WIN_IDC_SIZENS
    b    .c_load
.c_nwse:
    cmp  w21, abi.CURSOR_SHAPE_NWSE
    b.ne .c_nesw
    mov  x1, w32.WIN_IDC_SIZENWSE
    b    .c_load
.c_nesw:
    cmp  w21, abi.CURSOR_SHAPE_NESW
    b.ne .c_load
    mov  x1, w32.WIN_IDC_SIZENESW
.c_load:
    mov  x0, 0
    bl   w32.u32_LoadCursorA
    str  x0, [x19, WinDisplay.cur_h]
    bl   w32.u32_SetCursor

.done:
    ldr  x21, [sp, 32]
    ldp  x19, x20, [sp, 16]
    ldp  x29, x30, [sp], 48
    ret

// win_disp_close(x0=WinDisplay*)
align 4
win_disp_close:
    stp  x29, x30, [sp, -32]!
    mov  x29, sp
    str  x19, [sp, 16]
    mov  x19, x0
    cbz  x19, .done

    ldr  x0, [x19, WinDisplay.scale_buf]
    cbz  x0, .c_bmp
    mov  x1, 0
    bl   w32.win_munmap
    str  xzr, [x19, WinDisplay.scale_buf]

.c_bmp:
    ldr  x0, [x19, WinDisplay.hbmp]
    cbz  x0, .c_dc
    bl   w32.gdi_DeleteObject
    str  xzr, [x19, WinDisplay.hbmp]

.c_dc:
    ldr  x0, [x19, WinDisplay.mem_dc]
    cbz  x0, .c_hwnd
    bl   w32.gdi_DeleteDC
    str  xzr, [x19, WinDisplay.mem_dc]

.c_hwnd:
    ldr  x0, [x19, WinDisplay.hwnd]
    cbz  x0, .done
    bl   w32.u32_DestroyWindow
    str  xzr, [x19, WinDisplay.hwnd]

.done:
    ldr  x19, [sp, 16]
    ldp  x29, x30, [sp], 32
    ret

align 8
s_win_cls: cstr "RotomWin32GlassCls"

end
