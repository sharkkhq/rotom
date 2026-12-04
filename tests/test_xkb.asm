// tests/test_xkb.asm — Unit tests for src/xkb.asm (XKB text keymap compiler & lookup)
bits 64
org 0x400000

import "abi.asm" as abi
import "linux.asm" as linux
import "xkb.asm" as xkb

ehdr:
    emit abi.elf64_wx_header(entry=_start, base=ehdr, rx_size=text_end - ehdr, rw_off=text_end - ehdr, rw_vaddr=text_end, rw_filesz=0, rw_memsz=bss_end - text_end)

contract _start
    inputs    none
    outputs   none
    clobbers  rax, rbx, rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 256
    noreturn
end

// expect_lookup(esi=evdev, edx=mods, ecx=group, r8d=expected_sym) -> eax=1 if ok else 0
contract expect_lookup
    inputs    rsi, rdx, rcx, r8
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 32
    stack_net 0
end

// expect_canon(edi=sym, esi=expected_evdev) -> eax=1 if ok else 0
contract expect_canon
    inputs    rdi, rsi
    outputs   rax
    clobbers  rcx, flags
    stack_max 16
    stack_net 0
end

align 16
expect_lookup:
    push rbx
    mov ebx, r8d
    lea rdi, [km_buf]
    call xkb.xkb_lookup
    cmp eax, ebx
    jne .el_fail
    mov eax, 1
    pop rbx
    ret
.el_fail:
    xor eax, eax
    pop rbx
    ret

align 16
expect_canon:
    call xkb.xkb_sym_to_canon_evdev
    cmp eax, esi
    jne .ec_fail
    mov eax, 1
    ret
.ec_fail:
    xor eax, eax
    ret

align 16
_start:
    // ========================================================================
    // 1. Empty / invalid keymap must fail cleanly
    // ========================================================================
    lea rdi, [km_buf]
    xor esi, esi
    xor edx, edx
    call xkb.xkb_compile
    test eax, eax
    jnz .fail

    mov esi, 1
    xor edx, edx
    xor ecx, ecx
    xor r8d, r8d
    call expect_lookup
    test eax, eax
    jz .fail

    // ========================================================================
    // 2. Realistic wtype-style synthetic XKB keymap
    // ========================================================================
    lea rdi, [km_buf]
    lea rsi, [wtype_keymap]
    mov rdx, wtype_keymap_end - wtype_keymap
    call xkb.xkb_compile
    cmp eax, 1
    jne .fail

    // <K1> = 9 -> evdev 1 -> 'p'
    mov esi, 1
    xor edx, edx
    xor ecx, ecx
    mov r8d, 'p'
    call expect_lookup
    test eax, eax
    jz .fail

    // <K2> = 10 -> evdev 2 -> U256d (0x256D)
    mov esi, 2
    xor edx, edx
    xor ecx, ecx
    mov r8d, 0x256D
    call expect_lookup
    test eax, eax
    jz .fail

    // <K3> = 11 -> evdev 3 -> Return (XKB_SP_FLAG | 28)
    mov esi, 3
    xor edx, edx
    xor ecx, ecx
    mov r8d, xkb.XKB_SP_FLAG | 28
    call expect_lookup
    test eax, eax
    jz .fail

    // <K4> = 12 -> evdev 4 -> 'd'
    mov esi, 4
    xor edx, edx
    xor ecx, ecx
    mov r8d, 'd'
    call expect_lookup
    test eax, eax
    jz .fail

    // <K5> = 13 -> evdev 5 -> U1F680 (0x1F680)
    mov esi, 5
    xor edx, edx
    xor ecx, ecx
    mov r8d, 0x1F680
    call expect_lookup
    test eax, eax
    jz .fail

    // <K6> = 14 -> evdev 6 -> 0x01002500 (0x2500)
    mov esi, 6
    xor edx, edx
    xor ecx, ecx
    mov r8d, 0x2500
    call expect_lookup
    test eax, eax
    jz .fail

    // ========================================================================
    // 3. xkb_sym_to_canon_evdev mapping
    // ========================================================================
    mov edi, 'd'
    mov esi, 32
    call expect_canon
    test eax, eax
    jz .fail

    mov edi, 'D'
    mov esi, 32
    call expect_canon
    test eax, eax
    jz .fail

    mov edi, 'a'
    mov esi, 30
    call expect_canon
    test eax, eax
    jz .fail

    mov edi, 'e'
    mov esi, 18
    call expect_canon
    test eax, eax
    jz .fail

    mov edi, 't'
    mov esi, 20
    call expect_canon
    test eax, eax
    jz .fail

    mov edi, 'w'
    mov esi, 17
    call expect_canon
    test eax, eax
    jz .fail

    mov edi, 'z'
    mov esi, 44
    call expect_canon
    test eax, eax
    jz .fail

    mov edi, '1'
    mov esi, 2
    call expect_canon
    test eax, eax
    jz .fail

    mov edi, '9'
    mov esi, 10
    call expect_canon
    test eax, eax
    jz .fail

    mov edi, '0'
    mov esi, 11
    call expect_canon
    test eax, eax
    jz .fail

    mov edi, '-'
    mov esi, 12
    call expect_canon
    test eax, eax
    jz .fail

    mov edi, '='
    mov esi, 13
    call expect_canon
    test eax, eax
    jz .fail

    mov edi, '['
    mov esi, 26
    call expect_canon
    test eax, eax
    jz .fail

    mov edi, ']'
    mov esi, 27
    call expect_canon
    test eax, eax
    jz .fail

    mov edi, xkb.XKB_SP_FLAG | 28
    mov esi, 28
    call expect_canon
    test eax, eax
    jz .fail

    mov edi, 0x256D
    xor esi, esi
    call expect_canon
    test eax, eax
    jz .fail

    mov edi, xkb.XKB_MOD_ONLY_FLAG
    xor esi, esi
    call expect_canon
    test eax, eax
    jz .fail

    // ========================================================================
    // 4. Standard multi-level / multi-group XKB keymap
    // ========================================================================
    lea rdi, [km_buf]
    lea rsi, [std_keymap]
    mov rdx, std_keymap_end - std_keymap
    call xkb.xkb_compile
    cmp eax, 1
    jne .fail

    // <AD01> = 24 -> evdev 16: ALPHABETIC [ q, Q ] (Group1), [ a, A ] (Group2)
    mov esi, 16
    xor edx, edx
    xor ecx, ecx
    mov r8d, 'q'
    call expect_lookup
    test eax, eax
    jz .fail

    // Shift + 'q' -> 'Q'
    mov esi, 16
    mov edx, xkb.XKB_MOD_SHIFT
    xor ecx, ecx
    mov r8d, 'Q'
    call expect_lookup
    test eax, eax
    jz .fail

    // CapsLock + 'q' -> 'Q'
    mov esi, 16
    mov edx, xkb.XKB_MOD_LOCK
    xor ecx, ecx
    mov r8d, 'Q'
    call expect_lookup
    test eax, eax
    jz .fail

    // Shift + CapsLock + 'q' -> 'q'
    mov esi, 16
    mov edx, xkb.XKB_MOD_SHIFT | xkb.XKB_MOD_LOCK
    xor ecx, ecx
    mov r8d, 'q'
    call expect_lookup
    test eax, eax
    jz .fail

    // Group 2 (group=1): plain -> 'a', CapsLock -> 'A'
    mov esi, 16
    xor edx, edx
    mov ecx, 1
    mov r8d, 'a'
    call expect_lookup
    test eax, eax
    jz .fail

    mov esi, 16
    mov edx, xkb.XKB_MOD_LOCK
    mov ecx, 1
    mov r8d, 'A'
    call expect_lookup
    test eax, eax
    jz .fail

    // <AE02> = 11 -> evdev 3: TWO_LEVEL [ 2, at ]
    mov esi, 3
    xor edx, edx
    xor ecx, ecx
    mov r8d, '2'
    call expect_lookup
    test eax, eax
    jz .fail

    // Shift + '2' -> '@'
    mov esi, 3
    mov edx, xkb.XKB_MOD_SHIFT
    xor ecx, ecx
    mov r8d, '@'
    call expect_lookup
    test eax, eax
    jz .fail

    // CapsLock + '2' -> '2' (NOT '@')
    mov esi, 3
    mov edx, xkb.XKB_MOD_LOCK
    xor ecx, ecx
    mov r8d, '2'
    call expect_lookup
    test eax, eax
    jz .fail

    // <RTRN> = 36 -> evdev 28: [ Return ] -> XKB_SP_FLAG | 28
    mov esi, 28
    xor edx, edx
    xor ecx, ecx
    mov r8d, xkb.XKB_SP_FLAG | 28
    call expect_lookup
    test eax, eax
    jz .fail

    // Untyped <AC01> = 38 -> evdev 30: [ a, A ] -> CapsLock yields 'A', Shift+Caps yields 'a'
    mov esi, 30
    mov edx, xkb.XKB_MOD_LOCK
    xor ecx, ecx
    mov r8d, 'A'
    call expect_lookup
    test eax, eax
    jz .fail

    mov esi, 30
    mov edx, xkb.XKB_MOD_SHIFT | xkb.XKB_MOD_LOCK
    xor ecx, ecx
    mov r8d, 'a'
    call expect_lookup
    test eax, eax
    jz .fail

    // Untyped <AE01> = 10 -> evdev 2: [ 1, exclam ] -> CapsLock still yields '1', Shift yields '!'
    mov esi, 2
    mov edx, xkb.XKB_MOD_LOCK
    xor ecx, ecx
    mov r8d, '1'
    call expect_lookup
    test eax, eax
    jz .fail

    mov esi, 2
    mov edx, xkb.XKB_MOD_SHIFT
    xor ecx, ecx
    mov r8d, '!'
    call expect_lookup
    test eax, eax
    jz .fail

    // FOUR_LEVEL <AD03> = 26 -> evdev 18: [ e, E, EuroSign, eacute ]
    mov esi, 18
    mov edx, xkb.XKB_MOD_MOD5
    xor ecx, ecx
    mov r8d, 0x20AC
    call expect_lookup
    test eax, eax
    jz .fail

    mov esi, 18
    mov edx, xkb.XKB_MOD_SHIFT | xkb.XKB_MOD_MOD5
    xor ecx, ecx
    mov r8d, 0x00E9
    call expect_lookup
    test eax, eax
    jz .fail

    // Modifier key <LFSH> = 50 -> evdev 42 -> XKB_MOD_ONLY_FLAG
    mov esi, 42
    xor edx, edx
    xor ecx, ecx
    mov r8d, xkb.XKB_MOD_ONLY_FLAG
    call expect_lookup
    test eax, eax
    jz .fail

    // Special keys: F1 (59), F12 (88), Up (103), Insert (110), Delete (111)
    mov esi, 59
    xor edx, edx
    xor ecx, ecx
    mov r8d, xkb.XKB_SP_FLAG | 59
    call expect_lookup
    test eax, eax
    jz .fail

    mov esi, 88
    xor edx, edx
    xor ecx, ecx
    mov r8d, xkb.XKB_SP_FLAG | 88
    call expect_lookup
    test eax, eax
    jz .fail

    mov esi, 103
    xor edx, edx
    xor ecx, ecx
    mov r8d, xkb.XKB_SP_FLAG | 103
    call expect_lookup
    test eax, eax
    jz .fail

    mov esi, 110
    xor edx, edx
    xor ecx, ecx
    mov r8d, xkb.XKB_SP_FLAG | 110
    call expect_lookup
    test eax, eax
    jz .fail

    mov esi, 111
    xor edx, edx
    xor ecx, ecx
    mov r8d, xkb.XKB_SP_FLAG | 111
    call expect_lookup
    test eax, eax
    jz .fail

    // Unmapped evdev -> 0
    mov esi, 200
    xor edx, edx
    xor ecx, ecx
    xor r8d, r8d
    call expect_lookup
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
emit xkb.text

align 16
wtype_keymap:
    byte "xkb_keymap {\n"
    byte "xkb_keycodes \"(unnamed)\" {\n"
    byte "  minimum = 8;\n"
    byte "  maximum = 255;\n"
    byte "  <K1> = 9;\n"
    byte "  <K2> = 10;\n"
    byte "  <K3> = 11;\n"
    byte "  <K4> = 12;\n"
    byte "  <K5> = 13;\n"
    byte "  <K6> = 14;\n"
    byte "};\n"
    byte "xkb_types \"(unnamed)\" { include \"complete\" };\n"
    byte "xkb_compatibility \"(unnamed)\" { include \"complete\" };\n"
    byte "xkb_symbols \"(unnamed)\" {\n"
    byte "  key <K1> { [ p ] };\n"
    byte "  key <K2> { [ U256d ] };\n"
    byte "  key <K3> { [ Return ] };\n"
    byte "  key <K4> { [ d ] };\n"
    byte "  key <K5> { [ U1F680 ] };\n"
    byte "  key <K6> { [ 0x01002500 ] };\n"
    byte "};\n"
    byte "};\n"
wtype_keymap_end:

align 16
std_keymap:
    byte "xkb_keymap {\n"
    byte "xkb_keycodes \"evdev\" {\n"
    byte "  <AE01> = 10;\n"
    byte "  <AE02> = 11;\n"
    byte "  <AD01> = 24;\n"
    byte "  <AD03> = 26;\n"
    byte "  <RTRN> = 36;\n"
    byte "  <AC01> = 38;\n"
    byte "  <LFSH> = 50;\n"
    byte "  <FK01> = 67;\n"
    byte "  <FK12> = 96;\n"
    byte "  <UP>   = 111;\n"
    byte "  <INS>  = 118;\n"
    byte "  <DELE> = 119;\n"
    byte "  alias <MENU> = <RTRN>;\n"
    byte "};\n"
    byte "xkb_types \"complete\" {\n"
    byte "  type \"ONE_LEVEL\" {\n"
    byte "    modifiers = none;\n"
    byte "  };\n"
    byte "  type \"TWO_LEVEL\" {\n"
    byte "    modifiers = Shift;\n"
    byte "    map[Shift] = Level2;\n"
    byte "  };\n"
    byte "  type \"ALPHABETIC\" {\n"
    byte "    modifiers = Shift+Lock;\n"
    byte "    map[Shift] = Level2;\n"
    byte "    map[Lock] = Level2;\n"
    byte "  };\n"
    byte "  type \"FOUR_LEVEL\" {\n"
    byte "    modifiers = Shift+LevelThree;\n"
    byte "    map[Shift] = Level2;\n"
    byte "    map[LevelThree] = Level3;\n"
    byte "    map[Shift+LevelThree] = Level4;\n"
    byte "  };\n"
    byte "};\n"
    byte "xkb_symbols \"pc+us+fr:2\" {\n"
    byte "  key <AD01> { type = \"ALPHABETIC\", symbols[Group1] = [ q, Q ], symbols[Group2] = [ a, A ] };\n"
    byte "  key <AE02> { type = \"TWO_LEVEL\", symbols[Group1] = [ 2, at ] };\n"
    byte "  key <RTRN> { type = \"ONE_LEVEL\", [ Return ] };\n"
    byte "  key <AC01> { [ a, A ] };\n"
    byte "  key <AE01> { [ 1, exclam ] };\n"
    byte "  key <AD03> { type = \"FOUR_LEVEL\", symbols[Group1] = [ e, E, EuroSign, eacute ] };\n"
    byte "  key <LFSH> { [ Shift_L ] };\n"
    byte "  key <FK01> { [ F1 ] };\n"
    byte "  key <FK12> { [ F12 ] };\n"
    byte "  key <UP>   { [ Up ] };\n"
    byte "  key <INS>  { [ Insert ] };\n"
    byte "  key <DELE> { [ Delete ] };\n"
    byte "  modifier_map Shift { <LFSH> };\n"
    byte "};\n"
    byte "};\n"
std_keymap_end:

msg_pass: byte "PASS test_xkb (wtype + multi-level XKB keymap compiler & lookup)\n"
msg_pass_end:
msg_fail: byte "FAIL test_xkb\n"
msg_fail_end:

align 0x1000
text_end:

region bss, address=text_end
km_buf: reserve u8[xkb.XkbKeymap.SIZE], align=16
bss_end: reserve u8[0], align=16
end
