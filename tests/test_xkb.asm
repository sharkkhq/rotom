// tests/test_xkb.asm — Unit tests for src/xkb.asm (XKB text keymap compiler & lookup)
if_arch x86
    bits 64
end
org 0x400000

import "abi.asm" as abi
import "linux.asm" as linux
import "xkb.asm" as xkb

ehdr:
    emit abi.elf64_wx_header(entry=_start, base=ehdr, rx_size=text_end - ehdr, rw_off=text_end - ehdr, rw_vaddr=text_end, rw_filesz=0, rw_memsz=bss_end - text_end)

contract _start
    inputs    none
    outputs   none
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.ret0, abi.t0, abi.t1, abi.s0, abi.lr, abi.syscall_clobbers, flags
    stack_max 256
    noreturn
end

// expect_lookup(arg1=evdev, arg2=mods, arg3=group, arg4=expected_sym) -> ret0=1 if ok else 0
contract expect_lookup
    inputs    abi.arg1, abi.arg2, abi.arg3, abi.arg4
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 32
    stack_net 0
end

// expect_canon(arg0=sym, arg1=expected_evdev) -> ret0=1 if ok else 0
contract expect_canon
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.arg1, abi.arg2, flags
    stack_max 32
    stack_net 0
end

align 16
expect_lookup:
    do
        let km @ abi.arg0, ev @ abi.arg1, mods @ abi.arg2, grp @ abi.arg3, exp @ abi.arg4
        let saved_exp @ abi.s0, res @ abi.ret0
        frame save abi.lr, abi.s0, align 16
            saved_exp:32 = exp:32
            addr.near @km, km_buf
            invoke xkb.xkb_lookup
            if res:32 == saved_exp:32 then
                res = 1
            else
                res = 0
            end
        end
        ret
    end

align 16
expect_canon:
    do
        let sym @ abi.arg0, exp @ abi.arg1
        let saved_exp @ abi.s0, res @ abi.ret0
        frame save abi.lr, abi.s0, align 16
            saved_exp:32 = exp:32
            invoke xkb.xkb_sym_to_canon_evdev
            if res:32 == saved_exp:32 then
                res = 1
            else
                res = 0
            end
        end
        ret
    end

align 16
_start:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4
        let res @ abi.ret0

        // ========================================================================
        // 1. Empty / invalid keymap must fail cleanly
        // ========================================================================
        addr.near @a0, km_buf
        a1 = 0
        a2 = 0
        invoke xkb.xkb_compile
        if res:32 ~= 0 then
            goto .fail
        end

        a1 = 1
        a2 = 0
        a3 = 0
        a4 = 0
        invoke expect_lookup
        if res:32 == 0 then
            goto .fail
        end

        // ========================================================================
        // 2. Realistic wtype-style synthetic XKB keymap
        // ========================================================================
        addr.near @a0, km_buf
        addr.near @a1, wtype_keymap
        addr.near @a2, wtype_keymap_end
        a2 -= a1
        invoke xkb.xkb_compile
        if res:32 ~= 1 then
            goto .fail
        end

        // <K1> = 9 -> evdev 1 -> 'p'
        a1 = 1
        a2 = 0
        a3 = 0
        a4 = 'p'
        invoke expect_lookup
        if res:32 == 0 then
            goto .fail
        end

        // <K2> = 10 -> evdev 2 -> U256d (0x256D)
        a1 = 2
        a2 = 0
        a3 = 0
        a4 = 0x256D
        invoke expect_lookup
        if res:32 == 0 then
            goto .fail
        end

        // <K3> = 11 -> evdev 3 -> Return (XKB_SP_FLAG | 28)
        a1 = 3
        a2 = 0
        a3 = 0
        movi @a4, xkb.XKB_SP_FLAG | 28
        invoke expect_lookup
        if res:32 == 0 then
            goto .fail
        end

        // <K4> = 12 -> evdev 4 -> 'd'
        a1 = 4
        a2 = 0
        a3 = 0
        a4 = 'd'
        invoke expect_lookup
        if res:32 == 0 then
            goto .fail
        end

        // <K5> = 13 -> evdev 5 -> U1F680 (0x1F680)
        a1 = 5
        a2 = 0
        a3 = 0
        movi @a4, 0x1F680
        invoke expect_lookup
        if res:32 == 0 then
            goto .fail
        end

        // <K6> = 14 -> evdev 6 -> 0x01002500 (0x2500)
        a1 = 6
        a2 = 0
        a3 = 0
        a4 = 0x2500
        invoke expect_lookup
        if res:32 == 0 then
            goto .fail
        end

        // ========================================================================
        // 3. xkb_sym_to_canon_evdev mapping
        // ========================================================================
        a0 = 'd'
        a1 = 32
        invoke expect_canon
        if res:32 == 0 then
            goto .fail
        end

        a0 = 'D'
        a1 = 32
        invoke expect_canon
        if res:32 == 0 then
            goto .fail
        end

        a0 = 'a'
        a1 = 30
        invoke expect_canon
        if res:32 == 0 then
            goto .fail
        end

        a0 = 'e'
        a1 = 18
        invoke expect_canon
        if res:32 == 0 then
            goto .fail
        end

        a0 = 't'
        a1 = 20
        invoke expect_canon
        if res:32 == 0 then
            goto .fail
        end

        a0 = 'w'
        a1 = 17
        invoke expect_canon
        if res:32 == 0 then
            goto .fail
        end

        a0 = 'z'
        a1 = 44
        invoke expect_canon
        if res:32 == 0 then
            goto .fail
        end

        a0 = '1'
        a1 = 2
        invoke expect_canon
        if res:32 == 0 then
            goto .fail
        end

        a0 = '9'
        a1 = 10
        invoke expect_canon
        if res:32 == 0 then
            goto .fail
        end

        a0 = '0'
        a1 = 11
        invoke expect_canon
        if res:32 == 0 then
            goto .fail
        end

        a0 = '-'
        a1 = 12
        invoke expect_canon
        if res:32 == 0 then
            goto .fail
        end

        a0 = '='
        a1 = 13
        invoke expect_canon
        if res:32 == 0 then
            goto .fail
        end

        a0 = '['
        a1 = 26
        invoke expect_canon
        if res:32 == 0 then
            goto .fail
        end

        a0 = ']'
        a1 = 27
        invoke expect_canon
        if res:32 == 0 then
            goto .fail
        end

        movi @a0, xkb.XKB_SP_FLAG | 28
        a1 = 28
        invoke expect_canon
        if res:32 == 0 then
            goto .fail
        end

        a0 = 0x256D
        a1 = 0
        invoke expect_canon
        if res:32 == 0 then
            goto .fail
        end

        movi @a0, xkb.XKB_MOD_ONLY_FLAG
        a1 = 0
        invoke expect_canon
        if res:32 == 0 then
            goto .fail
        end

        // ========================================================================
        // 4. Standard multi-level / multi-group XKB keymap
        // ========================================================================
        addr.near @a0, km_buf
        addr.near @a1, std_keymap
        addr.near @a2, std_keymap_end
        a2 -= a1
        invoke xkb.xkb_compile
        if res:32 ~= 1 then
            goto .fail
        end

        // <AD01> = 24 -> evdev 16: ALPHABETIC [ q, Q ] (Group1), [ a, A ] (Group2)
        a1 = 16
        a2 = 0
        a3 = 0
        a4 = 'q'
        invoke expect_lookup
        if res:32 == 0 then
            goto .fail
        end

        // Shift + 'q' -> 'Q'
        a1 = 16
        a2 = xkb.XKB_MOD_SHIFT
        a3 = 0
        a4 = 'Q'
        invoke expect_lookup
        if res:32 == 0 then
            goto .fail
        end

        // CapsLock + 'q' -> 'Q'
        a1 = 16
        a2 = xkb.XKB_MOD_LOCK
        a3 = 0
        a4 = 'Q'
        invoke expect_lookup
        if res:32 == 0 then
            goto .fail
        end

        // Shift + CapsLock + 'q' -> 'q'
        a1 = 16
        a2 = xkb.XKB_MOD_SHIFT | xkb.XKB_MOD_LOCK
        a3 = 0
        a4 = 'q'
        invoke expect_lookup
        if res:32 == 0 then
            goto .fail
        end

        // Group 2 (group=1): plain -> 'a', CapsLock -> 'A'
        a1 = 16
        a2 = 0
        a3 = 1
        a4 = 'a'
        invoke expect_lookup
        if res:32 == 0 then
            goto .fail
        end

        a1 = 16
        a2 = xkb.XKB_MOD_LOCK
        a3 = 1
        a4 = 'A'
        invoke expect_lookup
        if res:32 == 0 then
            goto .fail
        end

        // <AE02> = 11 -> evdev 3: TWO_LEVEL [ 2, at ]
        a1 = 3
        a2 = 0
        a3 = 0
        a4 = '2'
        invoke expect_lookup
        if res:32 == 0 then
            goto .fail
        end

        // Shift + '2' -> '@'
        a1 = 3
        a2 = xkb.XKB_MOD_SHIFT
        a3 = 0
        a4 = '@'
        invoke expect_lookup
        if res:32 == 0 then
            goto .fail
        end

        // CapsLock + '2' -> '2' (NOT '@')
        a1 = 3
        a2 = xkb.XKB_MOD_LOCK
        a3 = 0
        a4 = '2'
        invoke expect_lookup
        if res:32 == 0 then
            goto .fail
        end

        // <RTRN> = 36 -> evdev 28: [ Return ] -> XKB_SP_FLAG | 28
        a1 = 28
        a2 = 0
        a3 = 0
        movi @a4, xkb.XKB_SP_FLAG | 28
        invoke expect_lookup
        if res:32 == 0 then
            goto .fail
        end

        // Untyped <AC01> = 38 -> evdev 30: [ a, A ] -> CapsLock yields 'A', Shift+Caps yields 'a'
        a1 = 30
        a2 = xkb.XKB_MOD_LOCK
        a3 = 0
        a4 = 'A'
        invoke expect_lookup
        if res:32 == 0 then
            goto .fail
        end

        a1 = 30
        a2 = xkb.XKB_MOD_SHIFT | xkb.XKB_MOD_LOCK
        a3 = 0
        a4 = 'a'
        invoke expect_lookup
        if res:32 == 0 then
            goto .fail
        end

        // Untyped <AE01> = 10 -> evdev 2: [ 1, exclam ] -> CapsLock still yields '1', Shift yields '!'
        a1 = 2
        a2 = xkb.XKB_MOD_LOCK
        a3 = 0
        a4 = '1'
        invoke expect_lookup
        if res:32 == 0 then
            goto .fail
        end

        a1 = 2
        a2 = xkb.XKB_MOD_SHIFT
        a3 = 0
        a4 = '!'
        invoke expect_lookup
        if res:32 == 0 then
            goto .fail
        end

        // FOUR_LEVEL <AD03> = 26 -> evdev 18: [ e, E, EuroSign, eacute ]
        a1 = 18
        a2 = xkb.XKB_MOD_MOD5
        a3 = 0
        a4 = 0x20AC
        invoke expect_lookup
        if res:32 == 0 then
            goto .fail
        end

        a1 = 18
        a2 = xkb.XKB_MOD_SHIFT | xkb.XKB_MOD_MOD5
        a3 = 0
        a4 = 0x00E9
        invoke expect_lookup
        if res:32 == 0 then
            goto .fail
        end

        // Modifier key <LFSH> = 50 -> evdev 42 -> XKB_MOD_ONLY_FLAG
        a1 = 42
        a2 = 0
        a3 = 0
        movi @a4, xkb.XKB_MOD_ONLY_FLAG
        invoke expect_lookup
        if res:32 == 0 then
            goto .fail
        end

        // Special keys: F1 (59), F12 (88), Up (103), Insert (110), Delete (111)
        a1 = 59
        a2 = 0
        a3 = 0
        movi @a4, xkb.XKB_SP_FLAG | 59
        invoke expect_lookup
        if res:32 == 0 then
            goto .fail
        end

        a1 = 88
        a2 = 0
        a3 = 0
        movi @a4, xkb.XKB_SP_FLAG | 88
        invoke expect_lookup
        if res:32 == 0 then
            goto .fail
        end

        a1 = 103
        a2 = 0
        a3 = 0
        movi @a4, xkb.XKB_SP_FLAG | 103
        invoke expect_lookup
        if res:32 == 0 then
            goto .fail
        end

        a1 = 110
        a2 = 0
        a3 = 0
        movi @a4, xkb.XKB_SP_FLAG | 110
        invoke expect_lookup
        if res:32 == 0 then
            goto .fail
        end

        a1 = 111
        a2 = 0
        a3 = 0
        movi @a4, xkb.XKB_SP_FLAG | 111
        invoke expect_lookup
        if res:32 == 0 then
            goto .fail
        end

        // Unmapped evdev -> 0
        a1 = 200
        a2 = 0
        a3 = 0
        a4 = 0
        invoke expect_lookup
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
