// tests/test_keys.asm — Unit tests for src/keys.asm (keybindings & VT/xterm PTY encoder)
bits 64
org 0x400000

import "abi.asm" as abi
import "linux.asm" as linux
import "keys.asm" as keys

ehdr:
    emit abi.elf64_wx_header(entry=_start, base=ehdr, rx_size=text_end - ehdr, rw_off=text_end - ehdr, rw_vaddr=text_end, rw_filesz=0, rw_memsz=bss_end - text_end)

contract _start
    inputs    none
    outputs   none
    clobbers  rax, rbx, rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 64
    noreturn
end

// expect_action(edi=keycode, esi=mods, edx=expected_act) -> eax=1 if ok else 0
contract expect_action
    inputs    rdi, rsi, rdx
    outputs   rax
    clobbers  rsi, flags
    stack_max 16
    stack_net 0
end

// expect_pty(edi=keycode, esi=mods, edx=app_cursor, rcx=expected_ptr, r8=expected_len) -> eax=1 if ok else 0
contract expect_pty
    inputs    rdi, rsi, rdx, rcx, r8
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 32
    stack_net 0
end

// expect_xkb(edi=keycode, esi=mods, edx=app_cursor, rcx=xkb_sym, r8=expected_ptr, r9=expected_len) -> eax=1 if ok else 0
contract expect_xkb
    inputs    rdi, rsi, rdx, rcx, r8, r9
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 32
    stack_net 0
end

align 16
expect_action:
    call keys.keys_lookup_action
    cmp eax, edx
    jne .ea_fail
    mov eax, 1
    ret
.ea_fail:
    xor eax, eax
    ret

align 16
expect_pty:
    push rbx
    push r12
    sub rsp, 8
    mov rbx, rcx
    mov r12, r8
    lea rcx, [out_buf]
    call keys.keys_encode_pty
    cmp rax, r12
    jne .ep_fail
    test r12, r12
    jz .ep_ok
    lea rdi, [out_buf]
    mov rsi, rbx
    mov rdx, r12
    call linux.mem_eq
    cmp rax, 1
    jne .ep_fail
.ep_ok:
    mov eax, 1
    jmp .ep_done
.ep_fail:
    xor eax, eax
.ep_done:
    add rsp, 8
    pop r12
    pop rbx
    ret

align 16
expect_xkb:
    push rbx
    push r12
    sub rsp, 8
    mov rbx, r8                             // expected_ptr
    mov r12, r9                             // expected_len
    mov r8d, ecx                            // xkb_sym
    lea rcx, [out_buf]
    call keys.keys_encode_xkb
    cmp rax, r12
    jne .ex_fail
    test r12, r12
    jz .ex_ok
    lea rdi, [out_buf]
    mov rsi, rbx
    mov rdx, r12
    call linux.mem_eq
    cmp rax, 1
    jne .ex_fail
.ex_ok:
    mov eax, 1
    jmp .ex_done
.ex_fail:
    xor eax, eax
.ex_done:
    add rsp, 8
    pop r12
    pop rbx
    ret

align 16
_start:
    // ========================================================================
    // 1. Keybinding shortcuts (keys_lookup_action)
    // ========================================================================

    // Ctrl+Shift shortcuts
    mov edi, 20                             // T
    mov esi, abi.MOD_CTRL | abi.MOD_SHIFT
    mov edx, abi.ACT_TAB_NEW
    call expect_action
    test eax, eax
    jz .fail

    // CapsLock must be ignored for shortcuts
    mov edi, 20                             // T + CapsLock
    mov esi, abi.MOD_CTRL | abi.MOD_SHIFT | abi.MOD_CAPS
    mov edx, abi.ACT_TAB_NEW
    call expect_action
    test eax, eax
    jz .fail

    mov edi, 17                             // W
    mov esi, abi.MOD_CTRL | abi.MOD_SHIFT
    mov edx, abi.ACT_PANE_CLOSE
    call expect_action
    test eax, eax
    jz .fail

    mov edi, 32                             // D
    mov esi, abi.MOD_CTRL | abi.MOD_SHIFT
    mov edx, abi.ACT_SPLIT_RIGHT
    call expect_action
    test eax, eax
    jz .fail

    mov edi, 18                             // E
    mov esi, abi.MOD_CTRL | abi.MOD_SHIFT
    mov edx, abi.ACT_SPLIT_DOWN
    call expect_action
    test eax, eax
    jz .fail

    mov edi, 105                            // LEFT
    mov esi, abi.MOD_CTRL | abi.MOD_SHIFT
    mov edx, abi.ACT_FOCUS_LEFT
    call expect_action
    test eax, eax
    jz .fail

    mov edi, 106                            // RIGHT
    mov esi, abi.MOD_CTRL | abi.MOD_SHIFT
    mov edx, abi.ACT_FOCUS_RIGHT
    call expect_action
    test eax, eax
    jz .fail

    mov edi, 103                            // UP
    mov esi, abi.MOD_CTRL | abi.MOD_SHIFT
    mov edx, abi.ACT_FOCUS_UP
    call expect_action
    test eax, eax
    jz .fail

    mov edi, 108                            // DOWN
    mov esi, abi.MOD_CTRL | abi.MOD_SHIFT
    mov edx, abi.ACT_FOCUS_DOWN
    call expect_action
    test eax, eax
    jz .fail

    mov edi, 44                             // Z
    mov esi, abi.MOD_CTRL | abi.MOD_SHIFT
    mov edx, abi.ACT_PANE_ZOOM
    call expect_action
    test eax, eax
    jz .fail

    mov edi, 15                             // TAB
    mov esi, abi.MOD_CTRL | abi.MOD_SHIFT
    mov edx, abi.ACT_TAB_PREV
    call expect_action
    test eax, eax
    jz .fail

    mov edi, 27                             // ]
    mov esi, abi.MOD_CTRL | abi.MOD_SHIFT
    mov edx, abi.ACT_ALPHA_INC
    call expect_action
    test eax, eax
    jz .fail

    mov edi, 26                             // [
    mov esi, abi.MOD_CTRL | abi.MOD_SHIFT
    mov edx, abi.ACT_ALPHA_DEC
    call expect_action
    test eax, eax
    jz .fail

    mov edi, 13                             // =
    mov esi, abi.MOD_CTRL | abi.MOD_SHIFT
    mov edx, abi.ACT_SCALE_INC
    call expect_action
    test eax, eax
    jz .fail

    mov edi, 78                             // KPPLUS
    mov esi, abi.MOD_CTRL | abi.MOD_SHIFT
    mov edx, abi.ACT_SCALE_INC
    call expect_action
    test eax, eax
    jz .fail

    mov edi, 12                             // -
    mov esi, abi.MOD_CTRL | abi.MOD_SHIFT
    mov edx, abi.ACT_SCALE_DEC
    call expect_action
    test eax, eax
    jz .fail

    mov edi, 74                             // KPMINUS
    mov esi, abi.MOD_CTRL | abi.MOD_SHIFT
    mov edx, abi.ACT_SCALE_DEC
    call expect_action
    test eax, eax
    jz .fail

    mov edi, 11                             // 0
    mov esi, abi.MOD_CTRL | abi.MOD_SHIFT
    mov edx, abi.ACT_SCALE_RESET
    call expect_action
    test eax, eax
    jz .fail

    mov edi, 31                             // S
    mov esi, abi.MOD_CTRL | abi.MOD_SHIFT
    mov edx, abi.ACT_STYLE_CYCLE
    call expect_action
    test eax, eax
    jz .fail

    // Ctrl+Alt resize shortcuts
    mov edi, 105                            // LEFT
    mov esi, abi.MOD_CTRL | abi.MOD_ALT
    mov edx, abi.ACT_RESIZE_LEFT
    call expect_action
    test eax, eax
    jz .fail

    mov edi, 106                            // RIGHT
    mov esi, abi.MOD_CTRL | abi.MOD_ALT
    mov edx, abi.ACT_RESIZE_RIGHT
    call expect_action
    test eax, eax
    jz .fail

    mov edi, 103                            // UP
    mov esi, abi.MOD_CTRL | abi.MOD_ALT
    mov edx, abi.ACT_RESIZE_UP
    call expect_action
    test eax, eax
    jz .fail

    mov edi, 108                            // DOWN
    mov esi, abi.MOD_CTRL | abi.MOD_ALT
    mov edx, abi.ACT_RESIZE_DOWN
    call expect_action
    test eax, eax
    jz .fail

    // Ctrl+Tab
    mov edi, 15
    mov esi, abi.MOD_CTRL
    mov edx, abi.ACT_TAB_NEXT
    call expect_action
    test eax, eax
    jz .fail

    // Alt+1..9 -> ACT_TAB_SELECT_BASE + (0..8)
    mov ebx, 2
.alt_tab_loop:
    mov edi, ebx
    mov esi, abi.MOD_ALT
    lea edx, [ebx + (abi.ACT_TAB_SELECT_BASE - 2)]
    call expect_action
    test eax, eax
    jz .fail
    add ebx, 1
    cmp ebx, 10
    jbe .alt_tab_loop

    // Shift+PageUp / Shift+PageDown
    mov edi, 104
    mov esi, abi.MOD_SHIFT
    mov edx, abi.ACT_SCROLL_UP
    call expect_action
    test eax, eax
    jz .fail

    mov edi, 109
    mov esi, abi.MOD_SHIFT
    mov edx, abi.ACT_SCROLL_DOWN
    call expect_action
    test eax, eax
    jz .fail

    // Non-shortcut keys -> ACT_NONE
    mov edi, 20                             // plain T
    xor esi, esi
    mov edx, abi.ACT_NONE
    call expect_action
    test eax, eax
    jz .fail

    mov edi, 20                             // Ctrl+T (no Shift)
    mov esi, abi.MOD_CTRL
    mov edx, abi.ACT_NONE
    call expect_action
    test eax, eax
    jz .fail

    mov edi, 20                             // Ctrl+Shift+Super+T
    mov esi, abi.MOD_CTRL | abi.MOD_SHIFT | abi.MOD_SUPER
    mov edx, abi.ACT_NONE
    call expect_action
    test eax, eax
    jz .fail

    mov edi, 11                             // Alt+0
    mov esi, abi.MOD_ALT
    mov edx, abi.ACT_NONE
    call expect_action
    test eax, eax
    jz .fail

    mov edi, 104                            // PageUp without Shift
    xor esi, esi
    mov edx, abi.ACT_NONE
    call expect_action
    test eax, eax
    jz .fail

    // ========================================================================
    // 2. Printable ASCII, Shift, CapsLock, Ctrl, Alt, Enter, BS, Tab, Esc
    // ========================================================================

    // Plain 'a'
    mov edi, 30
    xor esi, esi
    xor edx, edx
    lea rcx, [seq_a]
    mov r8d, 1
    call expect_pty
    test eax, eax
    jz .fail

    // Shift + 'a' -> 'A'
    mov edi, 30
    mov esi, abi.MOD_SHIFT
    xor edx, edx
    lea rcx, [seq_A]
    mov r8d, 1
    call expect_pty
    test eax, eax
    jz .fail

    // CapsLock + 'a' -> 'A'
    mov edi, 30
    mov esi, abi.MOD_CAPS
    xor edx, edx
    lea rcx, [seq_A]
    mov r8d, 1
    call expect_pty
    test eax, eax
    jz .fail

    // Shift + CapsLock + 'a' -> 'a'
    mov edi, 30
    mov esi, abi.MOD_SHIFT | abi.MOD_CAPS
    xor edx, edx
    lea rcx, [seq_a]
    mov r8d, 1
    call expect_pty
    test eax, eax
    jz .fail

    // CapsLock + '1' -> '1' (NOT '!')
    mov edi, 2
    mov esi, abi.MOD_CAPS
    xor edx, edx
    lea rcx, [seq_1]
    mov r8d, 1
    call expect_pty
    test eax, eax
    jz .fail

    // Shift + '1' -> '!'
    mov edi, 2
    mov esi, abi.MOD_SHIFT
    xor edx, edx
    lea rcx, [seq_bang]
    mov r8d, 1
    call expect_pty
    test eax, eax
    jz .fail

    // CapsLock + ';' -> ';' (NOT ':')
    mov edi, 39
    mov esi, abi.MOD_CAPS
    xor edx, edx
    lea rcx, [seq_semi]
    mov r8d, 1
    call expect_pty
    test eax, eax
    jz .fail

    // Ctrl+C -> 0x03
    mov edi, 46
    mov esi, abi.MOD_CTRL
    xor edx, edx
    lea rcx, [seq_ctrl_c]
    mov r8d, 1
    call expect_pty
    test eax, eax
    jz .fail

    // Ctrl+D -> 0x04
    mov edi, 32
    mov esi, abi.MOD_CTRL
    xor edx, edx
    lea rcx, [seq_ctrl_d]
    mov r8d, 1
    call expect_pty
    test eax, eax
    jz .fail

    // Ctrl+Space -> 0x00
    mov edi, 57
    mov esi, abi.MOD_CTRL
    xor edx, edx
    lea rcx, [seq_nul]
    mov r8d, 1
    call expect_pty
    test eax, eax
    jz .fail

    // Ctrl+2 -> 0x00
    mov edi, 3
    mov esi, abi.MOD_CTRL
    xor edx, edx
    lea rcx, [seq_nul]
    mov r8d, 1
    call expect_pty
    test eax, eax
    jz .fail

    // Ctrl+[ -> 0x1B, Ctrl+\ -> 0x1C, Ctrl+] -> 0x1D, Ctrl+6 -> 0x1E, Ctrl+- -> 0x1F, Ctrl+/ -> 0x1F
    mov edi, 26
    mov esi, abi.MOD_CTRL
    xor edx, edx
    lea rcx, [seq_esc]
    mov r8d, 1
    call expect_pty
    test eax, eax
    jz .fail

    mov edi, 43
    mov esi, abi.MOD_CTRL
    xor edx, edx
    lea rcx, [seq_1c]
    mov r8d, 1
    call expect_pty
    test eax, eax
    jz .fail

    mov edi, 27
    mov esi, abi.MOD_CTRL
    xor edx, edx
    lea rcx, [seq_1d]
    mov r8d, 1
    call expect_pty
    test eax, eax
    jz .fail

    mov edi, 7
    mov esi, abi.MOD_CTRL
    xor edx, edx
    lea rcx, [seq_1e]
    mov r8d, 1
    call expect_pty
    test eax, eax
    jz .fail

    mov edi, 12
    mov esi, abi.MOD_CTRL
    xor edx, edx
    lea rcx, [seq_1f]
    mov r8d, 1
    call expect_pty
    test eax, eax
    jz .fail

    mov edi, 53
    mov esi, abi.MOD_CTRL
    xor edx, edx
    lea rcx, [seq_1f]
    mov r8d, 1
    call expect_pty
    test eax, eax
    jz .fail

    // Alt+B -> "\x1bb"
    mov edi, 48
    mov esi, abi.MOD_ALT
    xor edx, edx
    lea rcx, [seq_alt_b]
    mov r8d, 2
    call expect_pty
    test eax, eax
    jz .fail

    // Enter -> "\r"
    mov edi, 28
    xor esi, esi
    xor edx, edx
    lea rcx, [seq_cr]
    mov r8d, 1
    call expect_pty
    test eax, eax
    jz .fail

    // KPEnter + Alt -> "\x1b\r"
    mov edi, 96
    mov esi, abi.MOD_ALT
    xor edx, edx
    lea rcx, [seq_alt_cr]
    mov r8d, 2
    call expect_pty
    test eax, eax
    jz .fail

    // Backspace -> "\x7f"
    mov edi, 14
    xor esi, esi
    xor edx, edx
    lea rcx, [seq_del_char]
    mov r8d, 1
    call expect_pty
    test eax, eax
    jz .fail

    // Ctrl+Backspace -> "\x08"
    mov edi, 14
    mov esi, abi.MOD_CTRL
    xor edx, edx
    lea rcx, [seq_bs]
    mov r8d, 1
    call expect_pty
    test eax, eax
    jz .fail

    // Alt+Backspace -> "\x1b\x7f"
    mov edi, 14
    mov esi, abi.MOD_ALT
    xor edx, edx
    lea rcx, [seq_alt_del]
    mov r8d, 2
    call expect_pty
    test eax, eax
    jz .fail

    // Tab -> "\t"
    mov edi, 15
    xor esi, esi
    xor edx, edx
    lea rcx, [seq_tab]
    mov r8d, 1
    call expect_pty
    test eax, eax
    jz .fail

    // Shift+Tab -> "\x1b[Z"
    mov edi, 15
    mov esi, abi.MOD_SHIFT
    xor edx, edx
    lea rcx, [seq_shift_tab]
    mov r8d, 3
    call expect_pty
    test eax, eax
    jz .fail

    // Esc -> "\x1b"
    mov edi, 1
    xor esi, esi
    xor edx, edx
    lea rcx, [seq_esc]
    mov r8d, 1
    call expect_pty
    test eax, eax
    jz .fail

    // ========================================================================
    // 3. Arrows, Home/End, F1..F4, Tilde keys
    // ========================================================================

    // UP normal (app_cursor=0) -> "\x1b[A"
    mov edi, 103
    xor esi, esi
    xor edx, edx
    lea rcx, [seq_up_norm]
    mov r8d, 3
    call expect_pty
    test eax, eax
    jz .fail

    // UP app_cursor=1 -> "\x1bOA"
    mov edi, 103
    xor esi, esi
    mov edx, 1
    lea rcx, [seq_up_app]
    mov r8d, 3
    call expect_pty
    test eax, eax
    jz .fail

    // Ctrl+LEFT -> "\x1b[1;5D" (even when app_cursor=1)
    mov edi, 105
    mov esi, abi.MOD_CTRL
    mov edx, 1
    lea rcx, [seq_ctrl_left]
    mov r8d, 6
    call expect_pty
    test eax, eax
    jz .fail

    // HOME normal -> "\x1b[H", END app_cursor=1 -> "\x1bOF"
    mov edi, 102
    xor esi, esi
    xor edx, edx
    lea rcx, [seq_home_norm]
    mov r8d, 3
    call expect_pty
    test eax, eax
    jz .fail

    mov edi, 107
    xor esi, esi
    mov edx, 1
    lea rcx, [seq_end_app]
    mov r8d, 3
    call expect_pty
    test eax, eax
    jz .fail

    // Delete -> "\x1b[3~"
    mov edi, 111
    xor esi, esi
    xor edx, edx
    lea rcx, [seq_delete]
    mov r8d, 4
    call expect_pty
    test eax, eax
    jz .fail

    // Ctrl+F5 -> "\x1b[15;5~"
    mov edi, 63
    mov esi, abi.MOD_CTRL
    xor edx, edx
    lea rcx, [seq_ctrl_f5]
    mov r8d, 7
    call expect_pty
    test eax, eax
    jz .fail

    // F1 -> "\x1bOP"
    mov edi, 59
    xor esi, esi
    xor edx, edx
    lea rcx, [seq_f1]
    mov r8d, 3
    call expect_pty
    test eax, eax
    jz .fail

    // Shift+F1 -> "\x1b[1;2P"
    mov edi, 59
    mov esi, abi.MOD_SHIFT
    xor edx, edx
    lea rcx, [seq_shift_f1]
    mov r8d, 6
    call expect_pty
    test eax, eax
    jz .fail

    // F12 -> "\x1b[24~"
    mov edi, 88
    xor esi, esi
    xor edx, edx
    lea rcx, [seq_f12]
    mov r8d, 5
    call expect_pty
    test eax, eax
    jz .fail

    // Alt+F12 -> "\x1b[24;3~"
    mov edi, 88
    mov esi, abi.MOD_ALT
    xor edx, edx
    lea rcx, [seq_alt_f12]
    mov r8d, 7
    call expect_pty
    test eax, eax
    jz .fail

    // ========================================================================
    // 4. Modifier-only & unknown keys return 0
    // ========================================================================

    mov edi, 42                             // LShift
    mov esi, abi.MOD_SHIFT
    xor edx, edx
    xor ecx, ecx
    xor r8d, r8d
    call expect_pty
    test eax, eax
    jz .fail

    mov edi, 29                             // LCtrl
    mov esi, abi.MOD_CTRL
    xor edx, edx
    xor ecx, ecx
    xor r8d, r8d
    call expect_pty
    test eax, eax
    jz .fail

    mov edi, 56                             // LAlt
    mov esi, abi.MOD_ALT
    xor edx, edx
    xor ecx, ecx
    xor r8d, r8d
    call expect_pty
    test eax, eax
    jz .fail

    mov edi, 125                            // LSuper
    mov esi, abi.MOD_SUPER
    xor edx, edx
    xor ecx, ecx
    xor r8d, r8d
    call expect_pty
    test eax, eax
    jz .fail

    mov edi, 58                             // CapsLock
    mov esi, abi.MOD_CAPS
    xor edx, edx
    xor ecx, ecx
    xor r8d, r8d
    call expect_pty
    test eax, eax
    jz .fail

    mov edi, 200                            // Unknown keycode >= 128
    xor esi, esi
    xor edx, edx
    xor ecx, ecx
    xor r8d, r8d
    call expect_pty
    test eax, eax
    jz .fail

    // ========================================================================
    // 5. XKB PTY encoder (keys_encode_xkb): fallback, special, UTF-8, Ctrl/Alt
    // ========================================================================

    // xkb_sym == 0 falls back to keys_encode_pty (evdev 30 -> 'a')
    mov edi, 30
    xor esi, esi
    xor edx, edx
    xor ecx, ecx
    lea r8, [seq_a]
    mov r9d, 1
    call expect_xkb
    test eax, eax
    jz .fail

    // xkb_sym == 0 falls back to keys_encode_pty (evdev 103 -> "\x1b[A")
    mov edi, 103
    xor esi, esi
    xor edx, edx
    xor ecx, ecx
    lea r8, [seq_up_norm]
    mov r9d, 3
    call expect_xkb
    test eax, eax
    jz .fail

    // XKB_MOD_ONLY_FLAG -> 0 bytes
    mov edi, 30
    mov esi, abi.MOD_SHIFT
    xor edx, edx
    mov ecx, keys.XKB_MOD_ONLY_FLAG
    xor r8d, r8d
    xor r9d, r9d
    call expect_xkb
    test eax, eax
    jz .fail

    // XKB_SP_FLAG | 28 (Return) with synthetic wtype keycode 99 -> "\r"
    mov edi, 99
    xor esi, esi
    xor edx, edx
    mov ecx, keys.XKB_SP_FLAG | 28
    lea r8, [seq_cr]
    mov r9d, 1
    call expect_xkb
    test eax, eax
    jz .fail

    // XKB_SP_FLAG | 103 (Up) with app_cursor=1 -> "\x1bOA"
    mov edi, 99
    xor esi, esi
    mov edx, 1
    mov ecx, keys.XKB_SP_FLAG | 103
    lea r8, [seq_up_app]
    mov r9d, 3
    call expect_xkb
    test eax, eax
    jz .fail

    // XKB_SP_FLAG | 105 (Left) with MOD_CTRL -> "\x1b[1;5D"
    mov edi, 99
    mov esi, abi.MOD_CTRL
    mov edx, 1
    mov ecx, keys.XKB_SP_FLAG | 105
    lea r8, [seq_ctrl_left]
    mov r9d, 6
    call expect_xkb
    test eax, eax
    jz .fail

    // 1-byte ASCII 'z' on QWERTZ Y evdev (21) -> "z"
    mov edi, 21
    xor esi, esi
    xor edx, edx
    mov ecx, 'z'
    lea r8, [seq_z]
    mov r9d, 1
    call expect_xkb
    test eax, eax
    jz .fail

    // 1-byte ASCII 'z' + Alt -> "\x1bz"
    mov edi, 21
    mov esi, abi.MOD_ALT
    xor edx, edx
    mov ecx, 'z'
    lea r8, [seq_alt_z]
    mov r9d, 2
    call expect_xkb
    test eax, eax
    jz .fail

    // 2-byte UTF-8 'é' (U+00E9) -> C3 A9
    mov edi, 99
    xor esi, esi
    xor edx, edx
    mov ecx, 0x00E9
    lea r8, [seq_utf8_eacute]
    mov r9d, 2
    call expect_xkb
    test eax, eax
    jz .fail

    // 2-byte UTF-8 'é' + Alt -> 1B C3 A9
    mov edi, 99
    mov esi, abi.MOD_ALT
    xor edx, edx
    mov ecx, 0x00E9
    lea r8, [seq_alt_eacute]
    mov r9d, 3
    call expect_xkb
    test eax, eax
    jz .fail

    // 3-byte UTF-8 '╭' (U+256D) -> E2 95 AD
    mov edi, 99
    xor esi, esi
    xor edx, edx
    mov ecx, 0x256D
    lea r8, [seq_utf8_arc]
    mov r9d, 3
    call expect_xkb
    test eax, eax
    jz .fail

    // 3-byte UTF-8 '─' (U+2500) -> E2 94 80
    mov edi, 99
    xor esi, esi
    xor edx, edx
    mov ecx, 0x2500
    lea r8, [seq_utf8_hline]
    mov r9d, 3
    call expect_xkb
    test eax, eax
    jz .fail

    // 4-byte UTF-8 U+1F680 -> F0 9F 9A 80
    mov edi, 99
    xor esi, esi
    xor edx, edx
    mov ecx, 0x1F680
    lea r8, [seq_utf8_rocket]
    mov r9d, 4
    call expect_xkb
    test eax, eax
    jz .fail

    // Ctrl + 'c' -> 0x03, Ctrl + 'D' -> 0x04
    mov edi, 99
    mov esi, abi.MOD_CTRL
    xor edx, edx
    mov ecx, 'c'
    lea r8, [seq_ctrl_c]
    mov r9d, 1
    call expect_xkb
    test eax, eax
    jz .fail

    mov edi, 99
    mov esi, abi.MOD_CTRL | abi.MOD_SHIFT
    xor edx, edx
    mov ecx, 'D'
    lea r8, [seq_ctrl_d]
    mov r9d, 1
    call expect_xkb
    test eax, eax
    jz .fail

    // Ctrl + ' ' -> 0x00, '[' -> 0x1B, '\\' -> 0x1C, ']' -> 0x1D, '^' -> 0x1E, '_' -> 0x1F
    mov edi, 99
    mov esi, abi.MOD_CTRL
    xor edx, edx
    mov ecx, ' '
    lea r8, [seq_nul]
    mov r9d, 1
    call expect_xkb
    test eax, eax
    jz .fail

    mov edi, 99
    mov esi, abi.MOD_CTRL
    xor edx, edx
    mov ecx, '['
    lea r8, [seq_esc]
    mov r9d, 1
    call expect_xkb
    test eax, eax
    jz .fail

    mov edi, 99
    mov esi, abi.MOD_CTRL
    xor edx, edx
    mov ecx, 0x5C
    lea r8, [seq_1c]
    mov r9d, 1
    call expect_xkb
    test eax, eax
    jz .fail

    mov edi, 99
    mov esi, abi.MOD_CTRL
    xor edx, edx
    mov ecx, ']'
    lea r8, [seq_1d]
    mov r9d, 1
    call expect_xkb
    test eax, eax
    jz .fail

    mov edi, 99
    mov esi, abi.MOD_CTRL
    xor edx, edx
    mov ecx, '^'
    lea r8, [seq_1e]
    mov r9d, 1
    call expect_xkb
    test eax, eax
    jz .fail

    mov edi, 99
    mov esi, abi.MOD_CTRL
    xor edx, edx
    mov ecx, '_'
    lea r8, [seq_1f]
    mov r9d, 1
    call expect_xkb
    test eax, eax
    jz .fail

    // Ctrl + Alt + 'c' -> 0x1B, 0x03
    mov edi, 99
    mov esi, abi.MOD_CTRL | abi.MOD_ALT
    xor edx, edx
    mov ecx, 'c'
    lea r8, [seq_ctrl_alt_c]
    mov r9d, 2
    call expect_xkb
    test eax, eax
    jz .fail

    // Ctrl + non-ASCII (0x256D) -> 0 bytes
    mov edi, 99
    mov esi, abi.MOD_CTRL
    xor edx, edx
    mov ecx, 0x256D
    xor r8d, r8d
    xor r9d, r9d
    call expect_xkb
    test eax, eax
    jz .fail

    // Print PASS and exit 0
    mov edi, abi.STDOUT
    lea rsi, [msg_pass]
    mov rdx, msg_pass_end - msg_pass
    call linux.sys_write_all

    xor edi, edi
    call linux.sys_exit_group

.fail:
    mov edi, abi.STDERR
    lea rsi, [msg_fail]
    mov rdx, msg_fail_end - msg_fail
    call linux.sys_write_all
    mov edi, 1
    call linux.sys_exit_group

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
