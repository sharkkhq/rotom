// src/keys.asm — Layer 2: Keybinding Lookup & VT/xterm PTY Key Encoder
// Dependencies: Layer 0 (abi.asm)
// Pure leaf routines (stack_max 0), SysV AMD64 ABI, machine-checkable contracts.

bits 64

import "abi.asm" as abi

// ============================================================================
// Evdev Keycode Constants (Linux <linux/input-event-codes.h>)
// ============================================================================

KEY_ESC        = 1
KEY_1          = 2
KEY_9          = 10
KEY_0          = 11
KEY_MINUS      = 12
KEY_EQUAL      = 13
KEY_BACKSPACE  = 14
KEY_TAB        = 15
KEY_W          = 17
KEY_E          = 18
KEY_T          = 20
KEY_LEFTBRACE  = 26
KEY_RIGHTBRACE = 27
KEY_ENTER      = 28
KEY_S          = 31
KEY_D          = 32
KEY_Z          = 44
KEY_F1         = 59
KEY_F2         = 60
KEY_F3         = 61
KEY_F4         = 62
KEY_F5         = 63
KEY_F6         = 64
KEY_F7         = 65
KEY_F8         = 66
KEY_F9         = 67
KEY_F10        = 68
KEY_KPMINUS    = 74
KEY_KPPLUS     = 78
KEY_F11        = 87
KEY_F12        = 88
KEY_KPENTER    = 96
KEY_HOME       = 102
KEY_UP         = 103
KEY_PAGEUP     = 104
KEY_LEFT       = 105
KEY_RIGHT      = 106
KEY_END        = 107
KEY_DOWN       = 108
KEY_PAGEDOWN   = 109
KEY_INSERT     = 110
KEY_DELETE     = 111

MOD_ACTION_MASK = abi.MOD_SHIFT | abi.MOD_CTRL | abi.MOD_ALT | abi.MOD_SUPER
MOD_CTRL_SHIFT  = abi.MOD_CTRL | abi.MOD_SHIFT
MOD_CTRL_ALT    = abi.MOD_CTRL | abi.MOD_ALT

XKB_SP_FLAG       = 0x80000000
XKB_MOD_ONLY_FLAG = 0x40000000

// ============================================================================
// Machine-Checkable Contracts
// ============================================================================

contract keys_lookup_action
    inputs    rdi, rsi
    outputs   rax
    clobbers  rsi, flags
    stack_max 0
    stack_net 0
end

contract keys_encode_pty
    inputs    rdi, rsi, rdx, rcx
    outputs   rax
    clobbers  r8, r9, r10, r11, flags
    stack_max 0
    stack_net 0
end

contract keys_encode_xkb
    inputs    rdi, rsi, rdx, rcx, r8
    outputs   rax
    clobbers  rdi, r8, r9, r10, r11, flags
    stack_max 0
    stack_net 0
end

// ============================================================================
// Implementation
// ============================================================================

region text, align=16

// keys_lookup_action(edi=evdev_keycode_u32, esi=mods_u8) -> eax=u32 (abi.ACT_*)
keys_lookup_action:
    and esi, MOD_ACTION_MASK

    cmp esi, MOD_CTRL_SHIFT
    je .ctrl_shift
    cmp esi, MOD_CTRL_ALT
    je .ctrl_alt
    cmp esi, abi.MOD_CTRL
    je .ctrl_only
    cmp esi, abi.MOD_ALT
    je .alt_only
    cmp esi, abi.MOD_SHIFT
    je .shift_only
    xor eax, eax
    ret

.ctrl_shift:
    cmp edi, KEY_T
    je .act_tab_new
    cmp edi, KEY_W
    je .act_pane_close
    cmp edi, KEY_D
    je .act_split_right
    cmp edi, KEY_E
    je .act_split_down
    cmp edi, KEY_LEFT
    je .act_focus_left
    cmp edi, KEY_RIGHT
    je .act_focus_right
    cmp edi, KEY_UP
    je .act_focus_up
    cmp edi, KEY_DOWN
    je .act_focus_down
    cmp edi, KEY_Z
    je .act_pane_zoom
    cmp edi, KEY_TAB
    je .act_tab_prev
    cmp edi, KEY_RIGHTBRACE
    je .act_alpha_inc
    cmp edi, KEY_LEFTBRACE
    je .act_alpha_dec
    cmp edi, KEY_EQUAL
    je .act_scale_inc
    cmp edi, KEY_KPPLUS
    je .act_scale_inc
    cmp edi, KEY_MINUS
    je .act_scale_dec
    cmp edi, KEY_KPMINUS
    je .act_scale_dec
    cmp edi, KEY_0
    je .act_scale_reset
    cmp edi, KEY_S
    je .act_style_cycle
    xor eax, eax
    ret

.ctrl_alt:
    cmp edi, KEY_LEFT
    je .act_resize_left
    cmp edi, KEY_RIGHT
    je .act_resize_right
    cmp edi, KEY_UP
    je .act_resize_up
    cmp edi, KEY_DOWN
    je .act_resize_down
    xor eax, eax
    ret

.ctrl_only:
    cmp edi, KEY_TAB
    je .act_tab_next
    xor eax, eax
    ret

.alt_only:
    cmp edi, KEY_1
    jb .none
    cmp edi, KEY_9
    ja .none
    lea eax, [edi + (abi.ACT_TAB_SELECT_BASE - KEY_1)]
    ret

.shift_only:
    cmp edi, KEY_PAGEUP
    je .act_scroll_up
    cmp edi, KEY_PAGEDOWN
    je .act_scroll_down
.none:
    xor eax, eax
    ret

.act_tab_new:
    mov eax, abi.ACT_TAB_NEW
    ret
.act_pane_close:
    mov eax, abi.ACT_PANE_CLOSE
    ret
.act_split_right:
    mov eax, abi.ACT_SPLIT_RIGHT
    ret
.act_split_down:
    mov eax, abi.ACT_SPLIT_DOWN
    ret
.act_focus_left:
    mov eax, abi.ACT_FOCUS_LEFT
    ret
.act_focus_right:
    mov eax, abi.ACT_FOCUS_RIGHT
    ret
.act_focus_up:
    mov eax, abi.ACT_FOCUS_UP
    ret
.act_focus_down:
    mov eax, abi.ACT_FOCUS_DOWN
    ret
.act_pane_zoom:
    mov eax, abi.ACT_PANE_ZOOM
    ret
.act_tab_prev:
    mov eax, abi.ACT_TAB_PREV
    ret
.act_tab_next:
    mov eax, abi.ACT_TAB_NEXT
    ret
.act_alpha_inc:
    mov eax, abi.ACT_ALPHA_INC
    ret
.act_alpha_dec:
    mov eax, abi.ACT_ALPHA_DEC
    ret
.act_scale_inc:
    mov eax, abi.ACT_SCALE_INC
    ret
.act_scale_dec:
    mov eax, abi.ACT_SCALE_DEC
    ret
.act_scale_reset:
    mov eax, abi.ACT_SCALE_RESET
    ret
.act_resize_left:
    mov eax, abi.ACT_RESIZE_LEFT
    ret
.act_resize_right:
    mov eax, abi.ACT_RESIZE_RIGHT
    ret
.act_resize_up:
    mov eax, abi.ACT_RESIZE_UP
    ret
.act_resize_down:
    mov eax, abi.ACT_RESIZE_DOWN
    ret
.act_scroll_up:
    mov eax, abi.ACT_SCROLL_UP
    ret
.act_scroll_down:
    mov eax, abi.ACT_SCROLL_DOWN
    ret
.act_style_cycle:
    mov eax, abi.ACT_STYLE_CYCLE
    ret

// keys_encode_pty(edi=evdev_keycode_u32, esi=mods_u8, edx=app_cursor_u32, rcx=out_buf_32) -> eax=u32 (byte_count)
keys_encode_pty:
    mov r8d, edi

    // Special control/navigation keys
    cmp r8d, KEY_ESC
    je .k_esc
    cmp r8d, KEY_ENTER
    je .k_enter
    cmp r8d, KEY_KPENTER
    je .k_enter
    cmp r8d, KEY_BACKSPACE
    je .k_backspace
    cmp r8d, KEY_TAB
    je .k_tab

    // Cursor & Home/End keys
    cmp r8d, KEY_UP
    je .k_up
    cmp r8d, KEY_DOWN
    je .k_down
    cmp r8d, KEY_RIGHT
    je .k_right
    cmp r8d, KEY_LEFT
    je .k_left
    cmp r8d, KEY_HOME
    je .k_home
    cmp r8d, KEY_END
    je .k_end

    // F1..F4 (SS3 / CSI 1;m)
    cmp r8d, KEY_F1
    je .k_f1
    cmp r8d, KEY_F2
    je .k_f2
    cmp r8d, KEY_F3
    je .k_f3
    cmp r8d, KEY_F4
    je .k_f4

    // Tilde keys (Insert/Delete/PgUp/PgDn/F5..F12)
    cmp r8d, KEY_INSERT
    je .k_ins
    cmp r8d, KEY_DELETE
    je .k_del
    cmp r8d, KEY_PAGEUP
    je .k_pgup
    cmp r8d, KEY_PAGEDOWN
    je .k_pgdn
    cmp r8d, KEY_F5
    je .k_f5
    cmp r8d, KEY_F6
    je .k_f6
    cmp r8d, KEY_F7
    je .k_f7
    cmp r8d, KEY_F8
    je .k_f8
    cmp r8d, KEY_F9
    je .k_f9
    cmp r8d, KEY_F10
    je .k_f10
    cmp r8d, KEY_F11
    je .k_f11
    cmp r8d, KEY_F12
    je .k_f12

    // Printable US QWERTY table lookup (0..127)
    cmp r8d, 128
    jae .ret_zero

    lea r10, [evdev_base]
    movzx r9d, byte [r10 + r8]
    test r9d, r9d
    jz .ret_zero

    // Ctrl modifier overrides printable ASCII
    test esi, abi.MOD_CTRL
    jnz .k_ctrl

    // Determine effective Shift: CapsLock ONLY inverts Shift for 'a'..'z'
    xor r10d, r10d
    test esi, abi.MOD_SHIFT
    jz .no_shift_bit
    mov r10d, 1
.no_shift_bit:
    cmp r9d, 'a'
    jb .apply_shift
    cmp r9d, 'z'
    ja .apply_shift
    test esi, abi.MOD_CAPS
    jz .apply_shift
    xor r10d, 1
.apply_shift:
    test r10d, r10d
    jz .emit_single
    lea r10, [evdev_shift]
    movzx r9d, byte [r10 + r8]
    jmp .emit_single

.k_ctrl:
    cmp r9d, 'a'
    jb .ctrl_special
    cmp r9d, 'z'
    ja .ctrl_special
    and r9d, 0x1F
    jmp .emit_single

.ctrl_special:
    cmp r9d, ' '
    je .ctrl_nul
    cmp r9d, '2'
    je .ctrl_nul
    cmp r9d, '['
    je .ctrl_esc
    cmp r9d, 0x5C               // '\\'
    je .ctrl_fs
    cmp r9d, ']'
    je .ctrl_gs
    cmp r9d, '6'
    je .ctrl_rs
    cmp r9d, '-'
    je .ctrl_us
    cmp r9d, '/'
    je .ctrl_us
    jmp .ret_zero

.ctrl_nul:
    xor r9d, r9d
    jmp .emit_single
.ctrl_esc:
    mov r9d, 0x1B
    jmp .emit_single
.ctrl_fs:
    mov r9d, 0x1C
    jmp .emit_single
.ctrl_gs:
    mov r9d, 0x1D
    jmp .emit_single
.ctrl_rs:
    mov r9d, 0x1E
    jmp .emit_single
.ctrl_us:
    mov r9d, 0x1F
    jmp .emit_single

.k_esc:
    mov byte [rcx], 0x1B
    mov eax, 1
    ret

.k_enter:
    mov r9d, 0x0D
    jmp .emit_single

.k_backspace:
    mov r9d, 0x7F
    test esi, abi.MOD_CTRL
    jz .emit_single
    mov r9d, 0x08
    jmp .emit_single

.k_tab:
    test esi, abi.MOD_SHIFT
    jnz .k_shift_tab
    mov r9d, 0x09
    jmp .emit_single

.k_shift_tab:
    mov byte [rcx], 0x1B
    mov byte [rcx + 1], '['
    mov byte [rcx + 2], 'Z'
    mov eax, 3
    ret

// Single-byte char in r9b, prefixed with 0x1B if MOD_ALT is set
.emit_single:
    test esi, abi.MOD_ALT
    jnz .emit_alt_single
    mov byte [rcx], r9b
    mov eax, 1
    ret
.emit_alt_single:
    mov byte [rcx], 0x1B
    mov byte [rcx + 1], r9b
    mov eax, 2
    ret

// Cursor / Home / End dispatch
.k_up:
    mov r9d, 'A'
    jmp .emit_cursor
.k_down:
    mov r9d, 'B'
    jmp .emit_cursor
.k_right:
    mov r9d, 'C'
    jmp .emit_cursor
.k_left:
    mov r9d, 'D'
    jmp .emit_cursor
.k_home:
    mov r9d, 'H'
    jmp .emit_cursor
.k_end:
    mov r9d, 'F'
.emit_cursor:
    mov r10d, 1
    test esi, abi.MOD_SHIFT
    jz .ec_alt
    add r10d, 1
.ec_alt:
    test esi, abi.MOD_ALT
    jz .ec_ctrl
    add r10d, 2
.ec_ctrl:
    test esi, abi.MOD_CTRL
    jz .ec_go
    add r10d, 4
.ec_go:
    mov byte [rcx], 0x1B
    cmp r10d, 1
    jne .emit_csi_1_mod
    mov r11b, '['
    test edx, edx
    jz .ec_plain
    mov r11b, 'O'
.ec_plain:
    mov byte [rcx + 1], r11b
    mov byte [rcx + 2], r9b
    mov eax, 3
    ret

// F1..F4 dispatch (SS3 when unmodified, CSI 1;m when modified)
.k_f1:
    mov r9d, 'P'
    jmp .emit_ss3
.k_f2:
    mov r9d, 'Q'
    jmp .emit_ss3
.k_f3:
    mov r9d, 'R'
    jmp .emit_ss3
.k_f4:
    mov r9d, 'S'
.emit_ss3:
    mov r10d, 1
    test esi, abi.MOD_SHIFT
    jz .es_alt
    add r10d, 1
.es_alt:
    test esi, abi.MOD_ALT
    jz .es_ctrl
    add r10d, 2
.es_ctrl:
    test esi, abi.MOD_CTRL
    jz .es_go
    add r10d, 4
.es_go:
    mov byte [rcx], 0x1B
    cmp r10d, 1
    jne .emit_csi_1_mod
    mov byte [rcx + 1], 'O'
    mov byte [rcx + 2], r9b
    mov eax, 3
    ret

// Shared 6-byte CSI 1;<m><ch> emitter: [rcx]=0x1B already written, r10d=m (2..8), r9b=ch
.emit_csi_1_mod:
    mov byte [rcx + 1], '['
    mov byte [rcx + 2], '1'
    mov byte [rcx + 3], ';'
    add r10b, '0'
    mov byte [rcx + 4], r10b
    mov byte [rcx + 5], r9b
    mov eax, 6
    ret

// Tilde keys dispatch
.k_ins:
    mov r9d, 2
    jmp .emit_tilde
.k_del:
    mov r9d, 3
    jmp .emit_tilde
.k_pgup:
    mov r9d, 5
    jmp .emit_tilde
.k_pgdn:
    mov r9d, 6
    jmp .emit_tilde
.k_f5:
    mov r9d, 15
    jmp .emit_tilde
.k_f6:
    mov r9d, 17
    jmp .emit_tilde
.k_f7:
    mov r9d, 18
    jmp .emit_tilde
.k_f8:
    mov r9d, 19
    jmp .emit_tilde
.k_f9:
    mov r9d, 20
    jmp .emit_tilde
.k_f10:
    mov r9d, 21
    jmp .emit_tilde
.k_f11:
    mov r9d, 23
    jmp .emit_tilde
.k_f12:
    mov r9d, 24
.emit_tilde:
    mov r10d, 1
    test esi, abi.MOD_SHIFT
    jz .et_alt
    add r10d, 1
.et_alt:
    test esi, abi.MOD_ALT
    jz .et_ctrl
    add r10d, 2
.et_ctrl:
    test esi, abi.MOD_CTRL
    jz .et_go
    add r10d, 4
.et_go:
    mov byte [rcx], 0x1B
    mov byte [rcx + 1], '['
    cmp r9d, 10
    jae .et_two_digits
    add r9b, '0'
    mov byte [rcx + 2], r9b
    mov r11d, 3
    jmp .et_mod
.et_two_digits:
    cmp r9d, 20
    jae .et_twenties
    mov byte [rcx + 2], '1'
    sub r9d, 10
    jmp .et_ones
.et_twenties:
    mov byte [rcx + 2], '2'
    sub r9d, 20
.et_ones:
    add r9b, '0'
    mov byte [rcx + 3], r9b
    mov r11d, 4
.et_mod:
    cmp r10d, 1
    je .et_finish
    mov byte [rcx + r11], ';'
    add r10b, '0'
    mov byte [rcx + r11 + 1], r10b
    add r11d, 2
.et_finish:
    mov byte [rcx + r11], '~'
    lea eax, [r11 + 1]
    ret

.ret_zero:
    xor eax, eax
    ret

// keys_encode_xkb(edi=evdev_u32, esi=mods_u8, edx=app_cursor_u32, rcx=out_buf_32, r8d=xkb_sym_u32) -> eax=u32 (byte_count)
align 16
keys_encode_xkb:
    test r8d, r8d
    jz keys_encode_pty
    test r8d, XKB_MOD_ONLY_FLAG
    jnz .xkb_zero
    test r8d, XKB_SP_FLAG
    jz .xkb_unicode
    mov edi, r8d
    and edi, 0xFF
    jmp keys_encode_pty

.xkb_unicode:
    cmp r8d, 0x10FFFF
    ja .xkb_zero
    test esi, abi.MOD_CTRL
    jnz .xkb_ctrl

    // Optional ESC prefix when MOD_ALT is set
    xor r10d, r10d
    test esi, abi.MOD_ALT
    jz .utf8_enc
    mov byte [rcx], 0x1B
    mov r10d, 1

.utf8_enc:
    cmp r8d, 0x80
    jae .utf8_2
    mov [rcx + r10], r8b
    lea eax, [r10d + 1]
    ret

.utf8_2:
    cmp r8d, 0x800
    jae .utf8_3
    mov eax, r8d
    shr eax, 6
    or eax, 0xC0
    mov [rcx + r10], al
    mov eax, r8d
    and eax, 0x3F
    or eax, 0x80
    mov [rcx + r10 + 1], al
    lea eax, [r10d + 2]
    ret

.utf8_3:
    cmp r8d, 0x10000
    jae .utf8_4
    mov eax, r8d
    shr eax, 12
    or eax, 0xE0
    mov [rcx + r10], al
    mov eax, r8d
    shr eax, 6
    and eax, 0x3F
    or eax, 0x80
    mov [rcx + r10 + 1], al
    mov eax, r8d
    and eax, 0x3F
    or eax, 0x80
    mov [rcx + r10 + 2], al
    lea eax, [r10d + 3]
    ret

.utf8_4:
    mov eax, r8d
    shr eax, 18
    or eax, 0xF0
    mov [rcx + r10], al
    mov eax, r8d
    shr eax, 12
    and eax, 0x3F
    or eax, 0x80
    mov [rcx + r10 + 1], al
    mov eax, r8d
    shr eax, 6
    and eax, 0x3F
    or eax, 0x80
    mov [rcx + r10 + 2], al
    mov eax, r8d
    and eax, 0x3F
    or eax, 0x80
    mov [rcx + r10 + 3], al
    lea eax, [r10d + 4]
    ret

.xkb_ctrl:
    cmp r8d, 'a'
    jb .xc_upper
    cmp r8d, 'z'
    ja .xkb_zero
    mov r9d, r8d
    and r9d, 0x1F
    jmp .xkb_emit_ctrl

.xc_upper:
    cmp r8d, 'A'
    jb .xc_special
    cmp r8d, 'Z'
    ja .xc_special
    mov r9d, r8d
    and r9d, 0x1F
    jmp .xkb_emit_ctrl

.xc_special:
    cmp r8d, ' '
    je .xc_nul
    cmp r8d, '@'
    je .xc_nul
    cmp r8d, '2'
    je .xc_nul
    cmp r8d, '['
    je .xc_esc
    cmp r8d, 0x5C                   // '\\'
    je .xc_fs
    cmp r8d, ']'
    je .xc_gs
    cmp r8d, '^'
    je .xc_rs
    cmp r8d, '6'
    je .xc_rs
    cmp r8d, '_'
    je .xc_us
    cmp r8d, '-'
    je .xc_us
    cmp r8d, '/'
    je .xc_us
    jmp .xkb_zero

.xc_nul:
    xor r9d, r9d
    jmp .xkb_emit_ctrl
.xc_esc:
    mov r9d, 0x1B
    jmp .xkb_emit_ctrl
.xc_fs:
    mov r9d, 0x1C
    jmp .xkb_emit_ctrl
.xc_gs:
    mov r9d, 0x1D
    jmp .xkb_emit_ctrl
.xc_rs:
    mov r9d, 0x1E
    jmp .xkb_emit_ctrl
.xc_us:
    mov r9d, 0x1F

.xkb_emit_ctrl:
    test esi, abi.MOD_ALT
    jnz .xkb_alt_ctrl
    mov byte [rcx], r9b
    mov eax, 1
    ret
.xkb_alt_ctrl:
    mov byte [rcx], 0x1B
    mov byte [rcx + 1], r9b
    mov eax, 2
    ret

.xkb_zero:
    xor eax, eax
    ret

// ============================================================================
// US QWERTY Evdev Keycode Lookup Tables (128 bytes each)
// ============================================================================

align 16
evdev_base:
    // 0..15: none, ESC, 1..0, -, =, BS, TAB
    byte 0,   0,   '1', '2', '3', '4', '5', '6', '7', '8', '9', '0', '-', '=', 0,   0
    // 16..31: q..p, [, ], ENTER, LCTRL, a, s
    byte 'q', 'w', 'e', 'r', 't', 'y', 'u', 'i', 'o', 'p', '[', ']', 0,   0,   'a', 's'
    // 32..47: d..l, ;, ', `, LSHIFT, \, z..v
    byte 'd', 'f', 'g', 'h', 'j', 'k', 'l', ';', 0x27, 0x60, 0, 0x5C, 'z', 'x', 'c', 'v'
    // 48..63: b..m, ,, ., /, RSHIFT, KP*, LALT, SPACE, CAPS, F1..F5
    byte 'b', 'n', 'm', ',', '.', '/', 0,   '*', 0,   ' ', 0,   0,   0,   0,   0,   0
    // 64..79: F6..F10, NUMLOCK, SCROLLLOCK, KP7..KP9, KP-, KP4..KP6, KP+, KP1
    byte 0,   0,   0,   0,   0,   0,   0,   '7', '8', '9', '-', '4', '5', '6', '+', '1'
    // 80..95: KP2, KP3, KP0, KP., 84..95
    byte '2', '3', '0', '.', 0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0
    // 96..111: KPENTER, RCTRL, KP/, 99..111
    byte 0,   0,   '/', 0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0
    // 112..127: 112..127 (incl. LMETA=125, RMETA=126)
    byte 0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0

align 16
evdev_shift:
assert (evdev_shift - evdev_base) == 128
    // 0..15: none, ESC, !..), _, +, BS, TAB
    byte 0,   0,   '!', '@', '#', '$', '%', '^', '&', '*', '(', ')', '_', '+', 0,   0
    // 16..31: Q..P, {, }, ENTER, LCTRL, A, S
    byte 'Q', 'W', 'E', 'R', 'T', 'Y', 'U', 'I', 'O', 'P', '{', '}', 0,   0,   'A', 'S'
    // 32..47: D..L, :, ", ~, LSHIFT, |, Z..V
    byte 'D', 'F', 'G', 'H', 'J', 'K', 'L', ':', 0x22, '~', 0,   '|', 'Z', 'X', 'C', 'V'
    // 48..63: B..M, <, >, ?, RSHIFT, KP*, LALT, SPACE, CAPS, F1..F5
    byte 'B', 'N', 'M', '<', '>', '?', 0,   '*', 0,   ' ', 0,   0,   0,   0,   0,   0
    // 64..79: F6..F10, NUMLOCK, SCROLLLOCK, KP7..KP9, KP-, KP4..KP6, KP+, KP1
    byte 0,   0,   0,   0,   0,   0,   0,   '7', '8', '9', '-', '4', '5', '6', '+', '1'
    // 80..95: KP2, KP3, KP0, KP., 84..95
    byte '2', '3', '0', '.', 0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0
    // 96..111: KPENTER, RCTRL, KP/, 99..111
    byte 0,   0,   '/', 0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0
    // 112..127: 112..127
    byte 0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0

end
