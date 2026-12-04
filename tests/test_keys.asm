// tests/test_keys.asm — Unit tests for src/keys.asm (keybindings & VT/xterm PTY encoder)
// Dual-arch portable (aapcs64 + sysv_x64)

if_arch x86
    bits 64
end
org 0x400000

import "abi.asm" as abi
import "linux.asm" as linux
import "keys.asm" as keys

ALT_TAB_DELTA = abi.ACT_TAB_SELECT_BASE - 2

ehdr:
    emit abi.elf64_wx_header(entry=_start, base=ehdr, rx_size=text_end - ehdr, rw_off=text_end - ehdr, rw_vaddr=text_end, rw_filesz=0, rw_memsz=bss_end - text_end)

contract _start
    inputs    none
    outputs   none
    clobbers  abi.ret0, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, abi.s0, abi.s1, abi.lr, abi.syscall_clobbers, flags
    stack_max 64
    noreturn
end

// expect_action(arg0=keycode, arg1=mods, arg2=expected_act) -> ret0=1 if ok else 0
contract expect_action
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.arg1, flags
    stack_max 16
    stack_net 0
end

// expect_pty(arg0=keycode, arg1=mods, arg2=app_cursor, arg3=expected_ptr, arg4=expected_len) -> ret0=1 if ok else 0
contract expect_pty
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 48
    stack_net 0
end

// expect_xkb(arg0=keycode, arg1=mods, arg2=app_cursor, arg3=xkb_sym, arg4=expected_ptr, arg5=expected_len) -> ret0=1 if ok else 0
contract expect_xkb
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 48
    stack_net 0
end

align 16
expect_action:
    do
        let expected @ abi.arg2, res @ abi.ret0
        frame save abi.lr, align 16
            invoke keys.keys_lookup_action
            if res:32 == expected:32 then
                res = 1
            else
                res = 0
            end
        end
        ret
    end

align 16
expect_pty:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4
        let exp_ptr @ abi.s0, exp_len @ abi.s1, res @ abi.ret0
        frame save abi.lr, abi.s0, abi.s1, align 16
            exp_ptr = a3
            exp_len = a4
            addr.near @a3, out_buf
            invoke keys.keys_encode_pty
            if res == exp_len then
                if exp_len == 0 then
                    res = 1
                else
                    addr.near @a0, out_buf
                    a1 = exp_ptr
                    a2 = exp_len
                    invoke linux.mem_eq
                    if res ~= 1 then
                        res = 0
                    end
                end
            else
                res = 0
            end
        end
        ret
    end

align 16
expect_xkb:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
        let exp_ptr @ abi.s0, exp_len @ abi.s1, res @ abi.ret0
        frame save abi.lr, abi.s0, abi.s1, align 16
            exp_ptr = a4
            exp_len = a5
            a4:32 = a3:32
            addr.near @a3, out_buf
            invoke keys.keys_encode_xkb
            if res == exp_len then
                if exp_len == 0 then
                    res = 1
                else
                    addr.near @a0, out_buf
                    a1 = exp_ptr
                    a2 = exp_len
                    invoke linux.mem_eq
                    if res ~= 1 then
                        res = 0
                    end
                end
            else
                res = 0
            end
        end
        ret
    end

align 16
_start:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
        let idx @ abi.s0, res @ abi.ret0

        // ========================================================================
        // 1. Keybinding shortcuts (keys_lookup_action)
        // ========================================================================

        // Ctrl+Shift shortcuts
        a0 = 20                             // T
        a1 = abi.MOD_CTRL | abi.MOD_SHIFT
        a2 = abi.ACT_TAB_NEW
        invoke expect_action
        if res:32 == 0 then
            goto .fail
        end

        // CapsLock must be ignored for shortcuts
        a0 = 20                             // T + CapsLock
        a1 = abi.MOD_CTRL | abi.MOD_SHIFT | abi.MOD_CAPS
        a2 = abi.ACT_TAB_NEW
        invoke expect_action
        if res:32 == 0 then
            goto .fail
        end

        a0 = 17                             // W
        a1 = abi.MOD_CTRL | abi.MOD_SHIFT
        a2 = abi.ACT_PANE_CLOSE
        invoke expect_action
        if res:32 == 0 then
            goto .fail
        end

        a0 = 32                             // D
        a1 = abi.MOD_CTRL | abi.MOD_SHIFT
        a2 = abi.ACT_SPLIT_RIGHT
        invoke expect_action
        if res:32 == 0 then
            goto .fail
        end

        a0 = 18                             // E
        a1 = abi.MOD_CTRL | abi.MOD_SHIFT
        a2 = abi.ACT_SPLIT_DOWN
        invoke expect_action
        if res:32 == 0 then
            goto .fail
        end

        a0 = 105                            // LEFT
        a1 = abi.MOD_CTRL | abi.MOD_SHIFT
        a2 = abi.ACT_FOCUS_LEFT
        invoke expect_action
        if res:32 == 0 then
            goto .fail
        end

        a0 = 106                            // RIGHT
        a1 = abi.MOD_CTRL | abi.MOD_SHIFT
        a2 = abi.ACT_FOCUS_RIGHT
        invoke expect_action
        if res:32 == 0 then
            goto .fail
        end

        a0 = 103                            // UP
        a1 = abi.MOD_CTRL | abi.MOD_SHIFT
        a2 = abi.ACT_FOCUS_UP
        invoke expect_action
        if res:32 == 0 then
            goto .fail
        end

        a0 = 108                            // DOWN
        a1 = abi.MOD_CTRL | abi.MOD_SHIFT
        a2 = abi.ACT_FOCUS_DOWN
        invoke expect_action
        if res:32 == 0 then
            goto .fail
        end

        a0 = 44                             // Z
        a1 = abi.MOD_CTRL | abi.MOD_SHIFT
        a2 = abi.ACT_PANE_ZOOM
        invoke expect_action
        if res:32 == 0 then
            goto .fail
        end

        a0 = 15                             // TAB
        a1 = abi.MOD_CTRL | abi.MOD_SHIFT
        a2 = abi.ACT_TAB_PREV
        invoke expect_action
        if res:32 == 0 then
            goto .fail
        end

        a0 = 27                             // ]
        a1 = abi.MOD_CTRL | abi.MOD_SHIFT
        a2 = abi.ACT_ALPHA_INC
        invoke expect_action
        if res:32 == 0 then
            goto .fail
        end

        a0 = 26                             // [
        a1 = abi.MOD_CTRL | abi.MOD_SHIFT
        a2 = abi.ACT_ALPHA_DEC
        invoke expect_action
        if res:32 == 0 then
            goto .fail
        end

        a0 = 13                             // =
        a1 = abi.MOD_CTRL | abi.MOD_SHIFT
        a2 = abi.ACT_SCALE_INC
        invoke expect_action
        if res:32 == 0 then
            goto .fail
        end

        a0 = 78                             // KPPLUS
        a1 = abi.MOD_CTRL | abi.MOD_SHIFT
        a2 = abi.ACT_SCALE_INC
        invoke expect_action
        if res:32 == 0 then
            goto .fail
        end

        a0 = 12                             // -
        a1 = abi.MOD_CTRL | abi.MOD_SHIFT
        a2 = abi.ACT_SCALE_DEC
        invoke expect_action
        if res:32 == 0 then
            goto .fail
        end

        a0 = 74                             // KPMINUS
        a1 = abi.MOD_CTRL | abi.MOD_SHIFT
        a2 = abi.ACT_SCALE_DEC
        invoke expect_action
        if res:32 == 0 then
            goto .fail
        end

        a0 = 11                             // 0
        a1 = abi.MOD_CTRL | abi.MOD_SHIFT
        a2 = abi.ACT_SCALE_RESET
        invoke expect_action
        if res:32 == 0 then
            goto .fail
        end

        a0 = 31                             // S
        a1 = abi.MOD_CTRL | abi.MOD_SHIFT
        a2 = abi.ACT_STYLE_CYCLE
        invoke expect_action
        if res:32 == 0 then
            goto .fail
        end

        // Ctrl+Alt resize shortcuts
        a0 = 105                            // LEFT
        a1 = abi.MOD_CTRL | abi.MOD_ALT
        a2 = abi.ACT_RESIZE_LEFT
        invoke expect_action
        if res:32 == 0 then
            goto .fail
        end

        a0 = 106                            // RIGHT
        a1 = abi.MOD_CTRL | abi.MOD_ALT
        a2 = abi.ACT_RESIZE_RIGHT
        invoke expect_action
        if res:32 == 0 then
            goto .fail
        end

        a0 = 103                            // UP
        a1 = abi.MOD_CTRL | abi.MOD_ALT
        a2 = abi.ACT_RESIZE_UP
        invoke expect_action
        if res:32 == 0 then
            goto .fail
        end

        a0 = 108                            // DOWN
        a1 = abi.MOD_CTRL | abi.MOD_ALT
        a2 = abi.ACT_RESIZE_DOWN
        invoke expect_action
        if res:32 == 0 then
            goto .fail
        end

        // Ctrl+Tab
        a0 = 15
        a1 = abi.MOD_CTRL
        a2 = abi.ACT_TAB_NEXT
        invoke expect_action
        if res:32 == 0 then
            goto .fail
        end

        // Alt+1..9 -> ACT_TAB_SELECT_BASE + (0..8)
        idx = 2
        repeat
            a0:32 = idx:32
            a1 = abi.MOD_ALT
            a2:32 = idx:32
            a2:32 += ALT_TAB_DELTA
            invoke expect_action
            if res:32 == 0 then
                goto .fail
            end
            idx:32 += 1
        until idx:32 >u 10

        // Shift+PageUp / Shift+PageDown
        a0 = 104
        a1 = abi.MOD_SHIFT
        a2 = abi.ACT_SCROLL_UP
        invoke expect_action
        if res:32 == 0 then
            goto .fail
        end

        a0 = 109
        a1 = abi.MOD_SHIFT
        a2 = abi.ACT_SCROLL_DOWN
        invoke expect_action
        if res:32 == 0 then
            goto .fail
        end

        // Non-shortcut keys -> ACT_NONE
        a0 = 20                             // plain T
        a1 = 0
        a2 = abi.ACT_NONE
        invoke expect_action
        if res:32 == 0 then
            goto .fail
        end

        a0 = 20                             // Ctrl+T (no Shift)
        a1 = abi.MOD_CTRL
        a2 = abi.ACT_NONE
        invoke expect_action
        if res:32 == 0 then
            goto .fail
        end

        a0 = 20                             // Ctrl+Shift+Super+T
        a1 = abi.MOD_CTRL | abi.MOD_SHIFT | abi.MOD_SUPER
        a2 = abi.ACT_NONE
        invoke expect_action
        if res:32 == 0 then
            goto .fail
        end

        a0 = 11                             // Alt+0
        a1 = abi.MOD_ALT
        a2 = abi.ACT_NONE
        invoke expect_action
        if res:32 == 0 then
            goto .fail
        end

        a0 = 104                            // PageUp without Shift
        a1 = 0
        a2 = abi.ACT_NONE
        invoke expect_action
        if res:32 == 0 then
            goto .fail
        end

        // ========================================================================
        // 2. Printable ASCII, Shift, CapsLock, Ctrl, Alt, Enter, BS, Tab, Esc
        // ========================================================================

        // Plain 'a'
        a0 = 30
        a1 = 0
        a2 = 0
        addr.near @a3, seq_a
        a4 = 1
        invoke expect_pty
        if res:32 == 0 then
            goto .fail
        end

        // Shift + 'a' -> 'A'
        a0 = 30
        a1 = abi.MOD_SHIFT
        a2 = 0
        addr.near @a3, seq_A
        a4 = 1
        invoke expect_pty
        if res:32 == 0 then
            goto .fail
        end

        // CapsLock + 'a' -> 'A'
        a0 = 30
        a1 = abi.MOD_CAPS
        a2 = 0
        addr.near @a3, seq_A
        a4 = 1
        invoke expect_pty
        if res:32 == 0 then
            goto .fail
        end

        // Shift + CapsLock + 'a' -> 'a'
        a0 = 30
        a1 = abi.MOD_SHIFT | abi.MOD_CAPS
        a2 = 0
        addr.near @a3, seq_a
        a4 = 1
        invoke expect_pty
        if res:32 == 0 then
            goto .fail
        end

        // CapsLock + '1' -> '1' (NOT '!')
        a0 = 2
        a1 = abi.MOD_CAPS
        a2 = 0
        addr.near @a3, seq_1
        a4 = 1
        invoke expect_pty
        if res:32 == 0 then
            goto .fail
        end

        // Shift + '1' -> '!'
        a0 = 2
        a1 = abi.MOD_SHIFT
        a2 = 0
        addr.near @a3, seq_bang
        a4 = 1
        invoke expect_pty
        if res:32 == 0 then
            goto .fail
        end

        // CapsLock + ';' -> ';' (NOT ':')
        a0 = 39
        a1 = abi.MOD_CAPS
        a2 = 0
        addr.near @a3, seq_semi
        a4 = 1
        invoke expect_pty
        if res:32 == 0 then
            goto .fail
        end

        // Ctrl+C -> 0x03
        a0 = 46
        a1 = abi.MOD_CTRL
        a2 = 0
        addr.near @a3, seq_ctrl_c
        a4 = 1
        invoke expect_pty
        if res:32 == 0 then
            goto .fail
        end

        // Ctrl+D -> 0x04
        a0 = 32
        a1 = abi.MOD_CTRL
        a2 = 0
        addr.near @a3, seq_ctrl_d
        a4 = 1
        invoke expect_pty
        if res:32 == 0 then
            goto .fail
        end

        // Ctrl+Space -> 0x00
        a0 = 57
        a1 = abi.MOD_CTRL
        a2 = 0
        addr.near @a3, seq_nul
        a4 = 1
        invoke expect_pty
        if res:32 == 0 then
            goto .fail
        end

        // Ctrl+2 -> 0x00
        a0 = 3
        a1 = abi.MOD_CTRL
        a2 = 0
        addr.near @a3, seq_nul
        a4 = 1
        invoke expect_pty
        if res:32 == 0 then
            goto .fail
        end

        // Ctrl+[ -> 0x1B, Ctrl+\ -> 0x1C, Ctrl+] -> 0x1D, Ctrl+6 -> 0x1E, Ctrl+- -> 0x1F, Ctrl+/ -> 0x1F
        a0 = 26
        a1 = abi.MOD_CTRL
        a2 = 0
        addr.near @a3, seq_esc
        a4 = 1
        invoke expect_pty
        if res:32 == 0 then
            goto .fail
        end

        a0 = 43
        a1 = abi.MOD_CTRL
        a2 = 0
        addr.near @a3, seq_1c
        a4 = 1
        invoke expect_pty
        if res:32 == 0 then
            goto .fail
        end

        a0 = 27
        a1 = abi.MOD_CTRL
        a2 = 0
        addr.near @a3, seq_1d
        a4 = 1
        invoke expect_pty
        if res:32 == 0 then
            goto .fail
        end

        a0 = 7
        a1 = abi.MOD_CTRL
        a2 = 0
        addr.near @a3, seq_1e
        a4 = 1
        invoke expect_pty
        if res:32 == 0 then
            goto .fail
        end

        a0 = 12
        a1 = abi.MOD_CTRL
        a2 = 0
        addr.near @a3, seq_1f
        a4 = 1
        invoke expect_pty
        if res:32 == 0 then
            goto .fail
        end

        a0 = 53
        a1 = abi.MOD_CTRL
        a2 = 0
        addr.near @a3, seq_1f
        a4 = 1
        invoke expect_pty
        if res:32 == 0 then
            goto .fail
        end

        // Alt+B -> "\x1bb"
        a0 = 48
        a1 = abi.MOD_ALT
        a2 = 0
        addr.near @a3, seq_alt_b
        a4 = 2
        invoke expect_pty
        if res:32 == 0 then
            goto .fail
        end

        // Enter -> "\r"
        a0 = 28
        a1 = 0
        a2 = 0
        addr.near @a3, seq_cr
        a4 = 1
        invoke expect_pty
        if res:32 == 0 then
            goto .fail
        end

        // KPEnter + Alt -> "\x1b\r"
        a0 = 96
        a1 = abi.MOD_ALT
        a2 = 0
        addr.near @a3, seq_alt_cr
        a4 = 2
        invoke expect_pty
        if res:32 == 0 then
            goto .fail
        end

        // Backspace -> "\x7f"
        a0 = 14
        a1 = 0
        a2 = 0
        addr.near @a3, seq_del_char
        a4 = 1
        invoke expect_pty
        if res:32 == 0 then
            goto .fail
        end

        // Ctrl+Backspace -> "\x08"
        a0 = 14
        a1 = abi.MOD_CTRL
        a2 = 0
        addr.near @a3, seq_bs
        a4 = 1
        invoke expect_pty
        if res:32 == 0 then
            goto .fail
        end

        // Alt+Backspace -> "\x1b\x7f"
        a0 = 14
        a1 = abi.MOD_ALT
        a2 = 0
        addr.near @a3, seq_alt_del
        a4 = 2
        invoke expect_pty
        if res:32 == 0 then
            goto .fail
        end

        // Tab -> "\t"
        a0 = 15
        a1 = 0
        a2 = 0
        addr.near @a3, seq_tab
        a4 = 1
        invoke expect_pty
        if res:32 == 0 then
            goto .fail
        end

        // Shift+Tab -> "\x1b[Z"
        a0 = 15
        a1 = abi.MOD_SHIFT
        a2 = 0
        addr.near @a3, seq_shift_tab
        a4 = 3
        invoke expect_pty
        if res:32 == 0 then
            goto .fail
        end

        // Esc -> "\x1b"
        a0 = 1
        a1 = 0
        a2 = 0
        addr.near @a3, seq_esc
        a4 = 1
        invoke expect_pty
        if res:32 == 0 then
            goto .fail
        end

        // ========================================================================
        // 3. Arrows, Home/End, F1..F4, Tilde keys
        // ========================================================================

        // UP normal (app_cursor=0) -> "\x1b[A"
        a0 = 103
        a1 = 0
        a2 = 0
        addr.near @a3, seq_up_norm
        a4 = 3
        invoke expect_pty
        if res:32 == 0 then
            goto .fail
        end

        // UP app_cursor=1 -> "\x1bOA"
        a0 = 103
        a1 = 0
        a2 = 1
        addr.near @a3, seq_up_app
        a4 = 3
        invoke expect_pty
        if res:32 == 0 then
            goto .fail
        end

        // Ctrl+LEFT -> "\x1b[1;5D" (even when app_cursor=1)
        a0 = 105
        a1 = abi.MOD_CTRL
        a2 = 1
        addr.near @a3, seq_ctrl_left
        a4 = 6
        invoke expect_pty
        if res:32 == 0 then
            goto .fail
        end

        // HOME normal -> "\x1b[H", END app_cursor=1 -> "\x1bOF"
        a0 = 102
        a1 = 0
        a2 = 0
        addr.near @a3, seq_home_norm
        a4 = 3
        invoke expect_pty
        if res:32 == 0 then
            goto .fail
        end

        a0 = 107
        a1 = 0
        a2 = 1
        addr.near @a3, seq_end_app
        a4 = 3
        invoke expect_pty
        if res:32 == 0 then
            goto .fail
        end

        // Delete -> "\x1b[3~"
        a0 = 111
        a1 = 0
        a2 = 0
        addr.near @a3, seq_delete
        a4 = 4
        invoke expect_pty
        if res:32 == 0 then
            goto .fail
        end

        // Ctrl+F5 -> "\x1b[15;5~"
        a0 = 63
        a1 = abi.MOD_CTRL
        a2 = 0
        addr.near @a3, seq_ctrl_f5
        a4 = 7
        invoke expect_pty
        if res:32 == 0 then
            goto .fail
        end

        // F1 -> "\x1bOP"
        a0 = 59
        a1 = 0
        a2 = 0
        addr.near @a3, seq_f1
        a4 = 3
        invoke expect_pty
        if res:32 == 0 then
            goto .fail
        end

        // Shift+F1 -> "\x1b[1;2P"
        a0 = 59
        a1 = abi.MOD_SHIFT
        a2 = 0
        addr.near @a3, seq_shift_f1
        a4 = 6
        invoke expect_pty
        if res:32 == 0 then
            goto .fail
        end

        // F12 -> "\x1b[24~"
        a0 = 88
        a1 = 0
        a2 = 0
        addr.near @a3, seq_f12
        a4 = 5
        invoke expect_pty
        if res:32 == 0 then
            goto .fail
        end

        // Alt+F12 -> "\x1b[24;3~"
        a0 = 88
        a1 = abi.MOD_ALT
        a2 = 0
        addr.near @a3, seq_alt_f12
        a4 = 7
        invoke expect_pty
        if res:32 == 0 then
            goto .fail
        end

        // ========================================================================
        // 4. Modifier-only & unknown keys return 0
        // ========================================================================

        a0 = 42                             // LShift
        a1 = abi.MOD_SHIFT
        a2 = 0
        a3 = 0
        a4 = 0
        invoke expect_pty
        if res:32 == 0 then
            goto .fail
        end

        a0 = 29                             // LCtrl
        a1 = abi.MOD_CTRL
        a2 = 0
        a3 = 0
        a4 = 0
        invoke expect_pty
        if res:32 == 0 then
            goto .fail
        end

        a0 = 56                             // LAlt
        a1 = abi.MOD_ALT
        a2 = 0
        a3 = 0
        a4 = 0
        invoke expect_pty
        if res:32 == 0 then
            goto .fail
        end

        a0 = 125                            // LSuper
        a1 = abi.MOD_SUPER
        a2 = 0
        a3 = 0
        a4 = 0
        invoke expect_pty
        if res:32 == 0 then
            goto .fail
        end

        a0 = 58                             // CapsLock
        a1 = abi.MOD_CAPS
        a2 = 0
        a3 = 0
        a4 = 0
        invoke expect_pty
        if res:32 == 0 then
            goto .fail
        end

        a0 = 200                            // Unknown keycode >= 128
        a1 = 0
        a2 = 0
        a3 = 0
        a4 = 0
        invoke expect_pty
        if res:32 == 0 then
            goto .fail
        end

        // ========================================================================
        // 5. XKB PTY encoder (keys_encode_xkb): fallback, special, UTF-8, Ctrl/Alt
        // ========================================================================

        // xkb_sym == 0 falls back to keys_encode_pty (evdev 30 -> 'a')
        a0 = 30
        a1 = 0
        a2 = 0
        a3 = 0
        addr.near @a4, seq_a
        a5 = 1
        invoke expect_xkb
        if res:32 == 0 then
            goto .fail
        end

        // xkb_sym == 0 falls back to keys_encode_pty (evdev 103 -> "\x1b[A")
        a0 = 103
        a1 = 0
        a2 = 0
        a3 = 0
        addr.near @a4, seq_up_norm
        a5 = 3
        invoke expect_xkb
        if res:32 == 0 then
            goto .fail
        end

        // XKB_MOD_ONLY_FLAG -> 0 bytes
        a0 = 30
        a1 = abi.MOD_SHIFT
        a2 = 0
        movi @a3, keys.XKB_MOD_ONLY_FLAG
        a4 = 0
        a5 = 0
        invoke expect_xkb
        if res:32 == 0 then
            goto .fail
        end

        // XKB_SP_FLAG | 28 (Return) with synthetic wtype keycode 99 -> "\r"
        a0 = 99
        a1 = 0
        a2 = 0
        movi @a3, keys.XKB_SP_FLAG | 28
        addr.near @a4, seq_cr
        a5 = 1
        invoke expect_xkb
        if res:32 == 0 then
            goto .fail
        end

        // XKB_SP_FLAG | 103 (Up) with app_cursor=1 -> "\x1bOA"
        a0 = 99
        a1 = 0
        a2 = 1
        movi @a3, keys.XKB_SP_FLAG | 103
        addr.near @a4, seq_up_app
        a5 = 3
        invoke expect_xkb
        if res:32 == 0 then
            goto .fail
        end

        // XKB_SP_FLAG | 105 (Left) with MOD_CTRL -> "\x1b[1;5D"
        a0 = 99
        a1 = abi.MOD_CTRL
        a2 = 1
        movi @a3, keys.XKB_SP_FLAG | 105
        addr.near @a4, seq_ctrl_left
        a5 = 6
        invoke expect_xkb
        if res:32 == 0 then
            goto .fail
        end

        // 1-byte ASCII 'z' on QWERTZ Y evdev (21) -> "z"
        a0 = 21
        a1 = 0
        a2 = 0
        a3 = 'z'
        addr.near @a4, seq_z
        a5 = 1
        invoke expect_xkb
        if res:32 == 0 then
            goto .fail
        end

        // 1-byte ASCII 'z' + Alt -> "\x1bz"
        a0 = 21
        a1 = abi.MOD_ALT
        a2 = 0
        a3 = 'z'
        addr.near @a4, seq_alt_z
        a5 = 2
        invoke expect_xkb
        if res:32 == 0 then
            goto .fail
        end

        // 2-byte UTF-8 'é' (U+00E9) -> C3 A9
        a0 = 99
        a1 = 0
        a2 = 0
        a3 = 0x00E9
        addr.near @a4, seq_utf8_eacute
        a5 = 2
        invoke expect_xkb
        if res:32 == 0 then
            goto .fail
        end

        // 2-byte UTF-8 'é' + Alt -> 1B C3 A9
        a0 = 99
        a1 = abi.MOD_ALT
        a2 = 0
        a3 = 0x00E9
        addr.near @a4, seq_alt_eacute
        a5 = 3
        invoke expect_xkb
        if res:32 == 0 then
            goto .fail
        end

        // 3-byte UTF-8 '╭' (U+256D) -> E2 95 AD
        a0 = 99
        a1 = 0
        a2 = 0
        a3 = 0x256D
        addr.near @a4, seq_utf8_arc
        a5 = 3
        invoke expect_xkb
        if res:32 == 0 then
            goto .fail
        end

        // 3-byte UTF-8 '─' (U+2500) -> E2 94 80
        a0 = 99
        a1 = 0
        a2 = 0
        a3 = 0x2500
        addr.near @a4, seq_utf8_hline
        a5 = 3
        invoke expect_xkb
        if res:32 == 0 then
            goto .fail
        end

        // 4-byte UTF-8 U+1F680 -> F0 9F 9A 80
        a0 = 99
        a1 = 0
        a2 = 0
        movi @a3, 0x1F680
        addr.near @a4, seq_utf8_rocket
        a5 = 4
        invoke expect_xkb
        if res:32 == 0 then
            goto .fail
        end

        // Ctrl + 'c' -> 0x03, Ctrl + 'D' -> 0x04
        a0 = 99
        a1 = abi.MOD_CTRL
        a2 = 0
        a3 = 'c'
        addr.near @a4, seq_ctrl_c
        a5 = 1
        invoke expect_xkb
        if res:32 == 0 then
            goto .fail
        end

        a0 = 99
        a1 = abi.MOD_CTRL | abi.MOD_SHIFT
        a2 = 0
        a3 = 'D'
        addr.near @a4, seq_ctrl_d
        a5 = 1
        invoke expect_xkb
        if res:32 == 0 then
            goto .fail
        end

        // Ctrl + ' ' -> 0x00, '[' -> 0x1B, '\\' -> 0x1C, ']' -> 0x1D, '^' -> 0x1E, '_' -> 0x1F
        a0 = 99
        a1 = abi.MOD_CTRL
        a2 = 0
        a3 = ' '
        addr.near @a4, seq_nul
        a5 = 1
        invoke expect_xkb
        if res:32 == 0 then
            goto .fail
        end

        a0 = 99
        a1 = abi.MOD_CTRL
        a2 = 0
        a3 = '['
        addr.near @a4, seq_esc
        a5 = 1
        invoke expect_xkb
        if res:32 == 0 then
            goto .fail
        end

        a0 = 99
        a1 = abi.MOD_CTRL
        a2 = 0
        a3 = 0x5C
        addr.near @a4, seq_1c
        a5 = 1
        invoke expect_xkb
        if res:32 == 0 then
            goto .fail
        end

        a0 = 99
        a1 = abi.MOD_CTRL
        a2 = 0
        a3 = ']'
        addr.near @a4, seq_1d
        a5 = 1
        invoke expect_xkb
        if res:32 == 0 then
            goto .fail
        end

        a0 = 99
        a1 = abi.MOD_CTRL
        a2 = 0
        a3 = '^'
        addr.near @a4, seq_1e
        a5 = 1
        invoke expect_xkb
        if res:32 == 0 then
            goto .fail
        end

        a0 = 99
        a1 = abi.MOD_CTRL
        a2 = 0
        a3 = '_'
        addr.near @a4, seq_1f
        a5 = 1
        invoke expect_xkb
        if res:32 == 0 then
            goto .fail
        end

        // Ctrl + Alt + 'c' -> 0x1B, 0x03
        a0 = 99
        a1 = abi.MOD_CTRL | abi.MOD_ALT
        a2 = 0
        a3 = 'c'
        addr.near @a4, seq_ctrl_alt_c
        a5 = 2
        invoke expect_xkb
        if res:32 == 0 then
            goto .fail
        end

        // Ctrl + non-ASCII (0x256D) -> 0 bytes
        a0 = 99
        a1 = abi.MOD_CTRL
        a2 = 0
        a3 = 0x256D
        a4 = 0
        a5 = 0
        invoke expect_xkb
        if res:32 == 0 then
            goto .fail
        end

        // Print PASS and exit 0
        a0 = abi.STDOUT
        addr.near @a1, msg_pass
        addr.near @a2, msg_pass_end
        a2 -= a1
        invoke linux.sys_write_all

        a0 = 0
        invoke linux.sys_exit_group

    .fail:
        a0 = abi.STDERR
        addr.near @a1, msg_fail
        addr.near @a2, msg_fail_end
        a2 -= a1
        invoke linux.sys_write_all
        a0 = 1
        invoke linux.sys_exit_group
    end

emit linux.text
emit keys.text

align 16
seq_a:         byte "a"
seq_A:         byte "A"
seq_1:         byte "1"
seq_bang:      byte "!"
seq_semi:      byte ";"
seq_ctrl_c:    byte 0x03
seq_ctrl_d:    byte 0x04
seq_nul:       byte 0x00
seq_esc:       byte 0x1B
seq_1c:        byte 0x1C
seq_1d:        byte 0x1D
seq_1e:        byte 0x1E
seq_1f:        byte 0x1F
seq_alt_b:     byte 0x1B, "b"
seq_cr:        byte 0x0D
seq_alt_cr:    byte 0x1B, 0x0D
seq_del_char:  byte 0x7F
seq_bs:        byte 0x08
seq_alt_del:   byte 0x1B, 0x7F
seq_tab:       byte 0x09
seq_shift_tab: byte 0x1B, "[Z"
seq_up_norm:   byte 0x1B, "[A"
seq_up_app:    byte 0x1B, "OA"
seq_ctrl_left: byte 0x1B, "[1;5D"
seq_home_norm: byte 0x1B, "[H"
seq_end_app:   byte 0x1B, "OF"
seq_delete:    byte 0x1B, "[3~"
seq_ctrl_f5:   byte 0x1B, "[15;5~"
seq_f1:        byte 0x1B, "OP"
seq_shift_f1:  byte 0x1B, "[1;2P"
seq_f12:       byte 0x1B, "[24~"
seq_alt_f12:   byte 0x1B, "[24;3~"
seq_z:         byte "z"
seq_alt_z:     byte 0x1B, "z"
seq_utf8_eacute: byte 0xC3, 0xA9
seq_alt_eacute:  byte 0x1B, 0xC3, 0xA9
seq_utf8_arc:    byte 0xE2, 0x95, 0xAD
seq_utf8_hline:  byte 0xE2, 0x94, 0x80
seq_utf8_rocket: byte 0xF0, 0x9F, 0x9A, 0x80
seq_ctrl_alt_c:  byte 0x1B, 0x03

msg_pass:      byte "PASS test_keys (actions + VT/xterm PTY encoder)\n"
msg_pass_end:
msg_fail:      byte "FAIL test_keys\n"
msg_fail_end:

align 0x1000
text_end:

region bss, address=text_end
out_buf: reserve u8[32], align=16
bss_end: reserve u8[0], align=16
end
