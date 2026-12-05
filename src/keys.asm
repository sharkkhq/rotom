// src/keys.asm — Layer 2: Keybinding Lookup & VT/xterm PTY Key Encoder
// Dependencies: Layer 0 (abi.asm)
// Pure leaf routines (stack_max 0), dual-arch portable (aapcs64 + sysv_x64), machine-checkable contracts.

if_arch x86
    bits 64
end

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
KEY_COMMA      = 51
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

ALT_TAB_DELTA = abi.ACT_TAB_SELECT_BASE - KEY_1

XKB_SP_FLAG       = 0x80000000
XKB_MOD_ONLY_FLAG = 0x40000000

// ============================================================================
// Machine-Checkable Contracts
// ============================================================================

contract keys_lookup_action
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.arg1, flags
    stack_max 0
    stack_net 0
end

contract keys_encode_pty
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3
    outputs   abi.ret0
    clobbers  abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 0
    stack_net 0
end

contract keys_encode_xkb
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 0
    stack_net 0
end

// ============================================================================
// Implementation
// ============================================================================

region text, align=16

// keys_lookup_action(arg0=evdev_keycode_u32, arg1=mods_u8) -> ret0=u32 (abi.ACT_*)
keys_lookup_action:
    do
        let key @ abi.arg0, mods @ abi.arg1, res @ abi.ret0

        // Mask to MOD_ACTION_MASK (0x1D = 0x1F & ~MOD_CAPS) using AArch64-encodable bitmasks
        mods:32 &= 0x1F
        mods:32 &= 0xFFFFFFFD

        match mods
            when MOD_CTRL_SHIFT then
                mods:32 = key:32
                match mods
                    when KEY_T then
                        res = abi.ACT_TAB_NEW
                        ret
                    when KEY_W then
                        res = abi.ACT_PANE_CLOSE
                        ret
                    when KEY_D then
                        res = abi.ACT_SPLIT_RIGHT
                        ret
                    when KEY_E then
                        res = abi.ACT_SPLIT_DOWN
                        ret
                    when KEY_LEFT then
                        res = abi.ACT_FOCUS_LEFT
                        ret
                    when KEY_RIGHT then
                        res = abi.ACT_FOCUS_RIGHT
                        ret
                    when KEY_UP then
                        res = abi.ACT_FOCUS_UP
                        ret
                    when KEY_DOWN then
                        res = abi.ACT_FOCUS_DOWN
                        ret
                    when KEY_Z then
                        res = abi.ACT_PANE_ZOOM
                        ret
                    when KEY_TAB then
                        res = abi.ACT_TAB_PREV
                        ret
                    when KEY_RIGHTBRACE then
                        res = abi.ACT_ALPHA_INC
                        ret
                    when KEY_LEFTBRACE then
                        res = abi.ACT_ALPHA_DEC
                        ret
                    when KEY_EQUAL, KEY_KPPLUS then
                        res = abi.ACT_SCALE_INC
                        ret
                    when KEY_MINUS, KEY_KPMINUS then
                        res = abi.ACT_SCALE_DEC
                        ret
                    when KEY_0 then
                        res = abi.ACT_SCALE_RESET
                        ret
                    when KEY_S then
                        res = abi.ACT_STYLE_CYCLE
                        ret
                    when KEY_COMMA then
                        res = abi.ACT_SETTINGS_TOGGLE
                        ret
                end
            when MOD_CTRL_ALT then
                mods:32 = key:32
                match mods
                    when KEY_LEFT then
                        res = abi.ACT_RESIZE_LEFT
                        ret
                    when KEY_RIGHT then
                        res = abi.ACT_RESIZE_RIGHT
                        ret
                    when KEY_UP then
                        res = abi.ACT_RESIZE_UP
                        ret
                    when KEY_DOWN then
                        res = abi.ACT_RESIZE_DOWN
                        ret
                end
            when abi.MOD_CTRL then
                if key:32 == KEY_TAB then
                    res = abi.ACT_TAB_NEXT
                    ret
                end
                if key:32 == KEY_COMMA then
                    res = abi.ACT_SETTINGS_TOGGLE
                    ret
                end
            when abi.MOD_ALT then
                if key:32 >=u KEY_1 then
                    if key:32 <=u KEY_9 then
                        res:32 := key:32
                        res:32 += ALT_TAB_DELTA
                        ret
                    end
                end
            when abi.MOD_SHIFT then
                mods:32 = key:32
                match mods
                    when KEY_PAGEUP then
                        res = abi.ACT_SCROLL_UP
                        ret
                    when KEY_PAGEDOWN then
                        res = abi.ACT_SCROLL_DOWN
                        ret
                end
        end

        res = 0
        ret
    end

// keys_encode_pty(arg0=evdev_keycode_u32, arg1=mods_u8, arg2=app_cursor_u32, arg3=out_buf_32) -> ret0=u32 (byte_count)
align 16
keys_encode_pty:
    do
        let key @ abi.arg0, mods @ abi.arg1, app_cursor @ abi.arg2, out @ abi.arg3
        let kc @ abi.arg4, cval @ abi.arg5, tmp0 @ abi.t0, tmp1 @ abi.t1, res @ abi.ret0

        kc:32 = key:32

        match kc
            // Special control/navigation keys
            when KEY_ESC goto .k_esc
            when KEY_ENTER, KEY_KPENTER goto .k_enter
            when KEY_BACKSPACE goto .k_backspace
            when KEY_TAB goto .k_tab

            // Cursor & Home/End keys
            when KEY_UP goto .k_up
            when KEY_DOWN goto .k_down
            when KEY_RIGHT goto .k_right
            when KEY_LEFT goto .k_left
            when KEY_HOME goto .k_home
            when KEY_END goto .k_end

            // F1..F4 (SS3 / CSI 1;m)
            when KEY_F1 goto .k_f1
            when KEY_F2 goto .k_f2
            when KEY_F3 goto .k_f3
            when KEY_F4 goto .k_f4

            // Tilde keys (Insert/Delete/PgUp/PgDn/F5..F12)
            when KEY_INSERT goto .k_ins
            when KEY_DELETE goto .k_del
            when KEY_PAGEUP goto .k_pgup
            when KEY_PAGEDOWN goto .k_pgdn
            when KEY_F5 goto .k_f5
            when KEY_F6 goto .k_f6
            when KEY_F7 goto .k_f7
            when KEY_F8 goto .k_f8
            when KEY_F9 goto .k_f9
            when KEY_F10 goto .k_f10
            when KEY_F11 goto .k_f11
            when KEY_F12 goto .k_f12
        end

        // Printable US QWERTY table lookup (0..127)
        if kc:32 >=u 128 then
            goto .ret_zero
        end

        addr.near @tmp0, evdev_base
        cval = mem8[tmp0 + kc]
        if cval:32 == 0 then
            goto .ret_zero
        end

        // Ctrl modifier overrides printable ASCII
        tmp1:32 = mods:32
        tmp1:32 &= abi.MOD_CTRL
        if tmp1:32 ~= 0 then
            goto .k_ctrl
        end

        // Determine effective Shift: CapsLock ONLY inverts Shift for 'a'..'z'
        tmp0 = 0
        tmp1:32 = mods:32
        tmp1:32 &= abi.MOD_SHIFT
        if tmp1:32 ~= 0 then
            tmp0 = 1
        end
        if cval:32 >=u 'a' then
            if cval:32 <=u 'z' then
                tmp1:32 = mods:32
                tmp1:32 &= abi.MOD_CAPS
                if tmp1:32 ~= 0 then
                    tmp0:32 ~= 1
                end
            end
        end
        if tmp0:32 ~= 0 then
            addr.near @tmp0, evdev_shift
            cval = mem8[tmp0 + kc]
        end
        goto .emit_single

    .k_ctrl:
        if cval:32 >=u 'a' then
            if cval:32 <=u 'z' then
                cval:32 &= 0x1F
                goto .emit_single
            end
        end

        match cval
            when ' ', '2' then
                cval = 0
                goto .emit_single
            when '[' then
                cval = 0x1B
                goto .emit_single
            when 0x5C then          // '\\'
                cval = 0x1C
                goto .emit_single
            when ']' then
                cval = 0x1D
                goto .emit_single
            when '6' then
                cval = 0x1E
                goto .emit_single
            when '-', '/' then
                cval = 0x1F
                goto .emit_single
        end
        goto .ret_zero

    .k_esc:
        tmp1 = 0x1B
        mem8[out] = tmp1
        res = 1
        ret

    .k_enter:
        cval = 0x0D
        goto .emit_single

    .k_backspace:
        cval = 0x7F
        tmp1:32 = mods:32
        tmp1:32 &= abi.MOD_CTRL
        if tmp1:32 ~= 0 then
            cval = 0x08
        end
        goto .emit_single

    .k_tab:
        tmp1:32 = mods:32
        tmp1:32 &= abi.MOD_SHIFT
        if tmp1:32 ~= 0 then
            tmp1 = 0x1B
            mem8[out] = tmp1
            tmp1 = '['
            mem8[out + 1] = tmp1
            tmp1 = 'Z'
            mem8[out + 2] = tmp1
            res = 3
            ret
        end
        cval = 0x09
        goto .emit_single

    // Single-byte char in cval, prefixed with 0x1B if MOD_ALT is set
    .emit_single:
        tmp1:32 = mods:32
        tmp1:32 &= abi.MOD_ALT
        if tmp1:32 ~= 0 then
            tmp1 = 0x1B
            mem8[out] = tmp1
            mem8[out + 1] = cval
            res = 2
            ret
        end
        mem8[out] = cval
        res = 1
        ret

    // Cursor / Home / End dispatch
    .k_up:
        cval = 'A'
        goto .emit_cursor
    .k_down:
        cval = 'B'
        goto .emit_cursor
    .k_right:
        cval = 'C'
        goto .emit_cursor
    .k_left:
        cval = 'D'
        goto .emit_cursor
    .k_home:
        cval = 'H'
        goto .emit_cursor
    .k_end:
        cval = 'F'
    .emit_cursor:
        tmp0 = 1
        tmp1:32 = mods:32
        tmp1:32 &= abi.MOD_SHIFT
        if tmp1:32 ~= 0 then
            tmp0:32 += 1
        end
        tmp1:32 = mods:32
        tmp1:32 &= abi.MOD_ALT
        if tmp1:32 ~= 0 then
            tmp0:32 += 2
        end
        tmp1:32 = mods:32
        tmp1:32 &= abi.MOD_CTRL
        if tmp1:32 ~= 0 then
            tmp0:32 += 4
        end
        tmp1 = 0x1B
        mem8[out] = tmp1
        if tmp0:32 ~= 1 then
            goto .emit_csi_1_mod
        end
        tmp1 = '['
        if app_cursor:32 ~= 0 then
            tmp1 = 'O'
        end
        mem8[out + 1] = tmp1
        mem8[out + 2] = cval
        res = 3
        ret

    // F1..F4 dispatch (SS3 when unmodified, CSI 1;m when modified)
    .k_f1:
        cval = 'P'
        goto .emit_ss3
    .k_f2:
        cval = 'Q'
        goto .emit_ss3
    .k_f3:
        cval = 'R'
        goto .emit_ss3
    .k_f4:
        cval = 'S'
    .emit_ss3:
        tmp0 = 1
        tmp1:32 = mods:32
        tmp1:32 &= abi.MOD_SHIFT
        if tmp1:32 ~= 0 then
            tmp0:32 += 1
        end
        tmp1:32 = mods:32
        tmp1:32 &= abi.MOD_ALT
        if tmp1:32 ~= 0 then
            tmp0:32 += 2
        end
        tmp1:32 = mods:32
        tmp1:32 &= abi.MOD_CTRL
        if tmp1:32 ~= 0 then
            tmp0:32 += 4
        end
        tmp1 = 0x1B
        mem8[out] = tmp1
        if tmp0:32 ~= 1 then
            goto .emit_csi_1_mod
        end
        tmp1 = 'O'
        mem8[out + 1] = tmp1
        mem8[out + 2] = cval
        res = 3
        ret

    // Shared 6-byte CSI 1;<m><cval> emitter: [out]=0x1B already written, tmp0=m (2..8), cval=final
    .emit_csi_1_mod:
        tmp1 = '['
        mem8[out + 1] = tmp1
        tmp1 = '1'
        mem8[out + 2] = tmp1
        tmp1 = ';'
        mem8[out + 3] = tmp1
        tmp0:32 += '0'
        mem8[out + 4] = tmp0
        mem8[out + 5] = cval
        res = 6
        ret

    // Tilde keys dispatch
    .k_ins:
        cval = 2
        goto .emit_tilde
    .k_del:
        cval = 3
        goto .emit_tilde
    .k_pgup:
        cval = 5
        goto .emit_tilde
    .k_pgdn:
        cval = 6
        goto .emit_tilde
    .k_f5:
        cval = 15
        goto .emit_tilde
    .k_f6:
        cval = 17
        goto .emit_tilde
    .k_f7:
        cval = 18
        goto .emit_tilde
    .k_f8:
        cval = 19
        goto .emit_tilde
    .k_f9:
        cval = 20
        goto .emit_tilde
    .k_f10:
        cval = 21
        goto .emit_tilde
    .k_f11:
        cval = 23
        goto .emit_tilde
    .k_f12:
        cval = 24
    .emit_tilde:
        tmp0 = 1
        tmp1:32 = mods:32
        tmp1:32 &= abi.MOD_SHIFT
        if tmp1:32 ~= 0 then
            tmp0:32 += 1
        end
        tmp1:32 = mods:32
        tmp1:32 &= abi.MOD_ALT
        if tmp1:32 ~= 0 then
            tmp0:32 += 2
        end
        tmp1:32 = mods:32
        tmp1:32 &= abi.MOD_CTRL
        if tmp1:32 ~= 0 then
            tmp0:32 += 4
        end

        tmp1 = 0x1B
        mem8[out] = tmp1
        tmp1 = '['
        mem8[out + 1] = tmp1

        if cval:32 <u 10 then
            cval:32 += '0'
            mem8[out + 2] = cval
            tmp1 = 3
        else
            if cval:32 <u 20 then
                tmp1 = '1'
                mem8[out + 2] = tmp1
                cval:32 -= 10
            else
                tmp1 = '2'
                mem8[out + 2] = tmp1
                cval:32 -= 20
            end
            cval:32 += '0'
            mem8[out + 3] = cval
            tmp1 = 4
        end

        if tmp0:32 ~= 1 then
            cval = ';'
            mem8[out + tmp1] = cval
            tmp1:32 += 1
            tmp0:32 += '0'
            mem8[out + tmp1] = tmp0
            tmp1:32 += 1
        end

        cval = '~'
        mem8[out + tmp1] = cval
        tmp1:32 += 1
        res:32 = tmp1:32
        ret

    .ret_zero:
        res = 0
        ret
    end

// keys_encode_xkb(arg0=evdev_u32, arg1=mods_u8, arg2=app_cursor_u32, arg3=out_buf_32, arg4=xkb_sym_u32) -> ret0=u32 (byte_count)
align 16
keys_encode_xkb:
    do
        let key @ abi.arg0, mods @ abi.arg1, app_cursor @ abi.arg2, out @ abi.arg3
        let sym @ abi.arg4, cval @ abi.arg5, off @ abi.t0, tmp @ abi.t1, res @ abi.ret0

        if sym:32 == 0 then
            tail_invoke keys_encode_pty
        end

        tmp:32 = sym:32
        tmp:32 &= XKB_MOD_ONLY_FLAG
        if tmp:32 ~= 0 then
            goto .xkb_zero
        end

        tmp:32 = sym:32
        tmp:32 &= XKB_SP_FLAG
        if tmp:32 ~= 0 then
            key:32 = sym:32
            key:32 &= 0xFF
            tail_invoke keys_encode_pty
        end

        // Unicode scalar value check (<= 0x10FFFF)
        movi @tmp, 0x10FFFF
        if sym:32 >u tmp:32 then
            goto .xkb_zero
        end

        tmp:32 = mods:32
        tmp:32 &= abi.MOD_CTRL
        if tmp:32 ~= 0 then
            goto .xkb_ctrl
        end

        // Optional ESC prefix when MOD_ALT is set
        off = 0
        tmp:32 = mods:32
        tmp:32 &= abi.MOD_ALT
        if tmp:32 ~= 0 then
            tmp = 0x1B
            mem8[out] = tmp
            off = 1
        end

        // UTF-8 encoding
        if sym:32 <u 0x80 then
            mem8[out + off] = sym
            off:32 += 1
            res:32 = off:32
            ret
        end

        if sym:32 <u 0x800 then
            tmp:32 = sym:32
            tmp:32 >>= 6
            tmp:32 |= 0xC0
            mem8[out + off] = tmp
            off:32 += 1
            tmp:32 = sym:32
            tmp:32 &= 0x3F
            tmp:32 |= 0x80
            mem8[out + off] = tmp
            off:32 += 1
            res:32 = off:32
            ret
        end

        movi @tmp, 0x10000
        if sym:32 <u tmp:32 then
            tmp:32 = sym:32
            tmp:32 >>= 12
            tmp:32 |= 0xE0
            mem8[out + off] = tmp
            off:32 += 1
            tmp:32 = sym:32
            tmp:32 >>= 6
            tmp:32 &= 0x3F
            tmp:32 |= 0x80
            mem8[out + off] = tmp
            off:32 += 1
            tmp:32 = sym:32
            tmp:32 &= 0x3F
            tmp:32 |= 0x80
            mem8[out + off] = tmp
            off:32 += 1
            res:32 = off:32
            ret
        end

        // 4-byte UTF-8 (0x10000..0x10FFFF)
        tmp:32 = sym:32
        tmp:32 >>= 18
        tmp:32 |= 0xF0
        mem8[out + off] = tmp
        off:32 += 1
        tmp:32 = sym:32
        tmp:32 >>= 12
        tmp:32 &= 0x3F
        tmp:32 |= 0x80
        mem8[out + off] = tmp
        off:32 += 1
        tmp:32 = sym:32
        tmp:32 >>= 6
        tmp:32 &= 0x3F
        tmp:32 |= 0x80
        mem8[out + off] = tmp
        off:32 += 1
        tmp:32 = sym:32
        tmp:32 &= 0x3F
        tmp:32 |= 0x80
        mem8[out + off] = tmp
        off:32 += 1
        res:32 = off:32
        ret

    .xkb_ctrl:
        if sym:32 >=u 'a' then
            if sym:32 <=u 'z' then
                cval:32 = sym:32
                cval:32 &= 0x1F
                goto .xkb_emit_ctrl
            end
            goto .xkb_zero
        end

        if sym:32 >=u 'A' then
            if sym:32 <=u 'Z' then
                cval:32 = sym:32
                cval:32 &= 0x1F
                goto .xkb_emit_ctrl
            end
        end

        cval:32 = sym:32
        match cval
            when ' ', '@', '2' then
                cval = 0
                goto .xkb_emit_ctrl
            when '[' then
                cval = 0x1B
                goto .xkb_emit_ctrl
            when 0x5C then          // '\\'
                cval = 0x1C
                goto .xkb_emit_ctrl
            when ']' then
                cval = 0x1D
                goto .xkb_emit_ctrl
            when '^', '6' then
                cval = 0x1E
                goto .xkb_emit_ctrl
            when '_', '-', '/' then
                cval = 0x1F
                goto .xkb_emit_ctrl
        end
        goto .xkb_zero

    .xkb_emit_ctrl:
        tmp:32 = mods:32
        tmp:32 &= abi.MOD_ALT
        if tmp:32 ~= 0 then
            tmp = 0x1B
            mem8[out] = tmp
            mem8[out + 1] = cval
            res = 2
            ret
        end
        mem8[out] = cval
        res = 1
        ret

    .xkb_zero:
        res = 0
        ret
    end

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
