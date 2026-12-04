// tests/test_unicode.asm — Unit Tests for src/unicode.asm (UTF-8 decoder & wcwidth)
// Dual-arch portable Kyogre assembly (sysv_x64 + aapcs64).
if_arch x86
    bits 64
end
org 0x400000

import "abi.asm" as abi
import "linux.asm" as linux
import "unicode.asm" as unicode

MSG_PASS_LEN = 35
MSG_FAIL_LEN = 18

ehdr:
    emit abi.elf64_wx_header(entry=_start, base=ehdr, rx_size=text_end - ehdr, rw_off=text_end - ehdr, rw_vaddr=text_end, rw_filesz=0, rw_memsz=bss_end - text_end)

contract fail_exit
    inputs    none
    outputs   none
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.ret0, abi.ret1, abi.t0, abi.t1, abi.lr, abi.syscall_clobbers, flags
    stack_max 128
    noreturn
end

contract _start
    inputs    none
    outputs   none
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.ret0, abi.ret1, abi.t0, abi.t1, abi.s0, abi.s1, abi.lr, abi.syscall_clobbers, flags
    stack_max 128
    noreturn
end

align 16
fail_exit:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2
        a0 = abi.STDERR
        addr.near @a1, msg_fail
        a2 = MSG_FAIL_LEN
        invoke linux.sys_write_all
        a0 = 1
        invoke linux.sys_exit_group
    end

align 16
_start:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2
        let r0 @ abi.ret0
        let st @ abi.s0, exp @ abi.s1
        let tmp @ abi.t0

        // 1. Test utf8_init clears dirty state
        addr.near @st, u8_state
        tmp = -1
        mem64[st] = tmp
        a0 = st
        invoke unicode.utf8_init
        tmp = mem64[st]
        if tmp ~= 0 then
            tail_invoke fail_exit
        end

        // 2. Test ASCII fast path ('A', 0x00, 0x7F)
        a0 = st
        a1 = 'A'
        invoke unicode.utf8_feed
        if r0 ~= 'A' then
            tail_invoke fail_exit
        end

        a0 = st
        a1 = 0x00
        invoke unicode.utf8_feed
        if r0 ~= 0x00 then
            tail_invoke fail_exit
        end

        a0 = st
        a1 = 0x7F
        invoke unicode.utf8_feed
        if r0 ~= 0x7F then
            tail_invoke fail_exit
        end

        // 3. Test 2-byte UTF-8: 'é' U+00E9 = C3 A9
        exp = -1
        a0 = st
        a1 = 0xC3
        invoke unicode.utf8_feed
        if r0 ~= exp then
            tail_invoke fail_exit
        end

        a0 = st
        a1 = 0xA9
        invoke unicode.utf8_feed
        if r0 ~= 0x00E9 then
            tail_invoke fail_exit
        end

        // 2-byte lower/upper boundaries: U+0080 (C2 80) and U+07FF (DF BF)
        a0 = st
        a1 = 0xC2
        invoke unicode.utf8_feed
        if r0 ~= exp then
            tail_invoke fail_exit
        end
        a0 = st
        a1 = 0x80
        invoke unicode.utf8_feed
        if r0 ~= 0x0080 then
            tail_invoke fail_exit
        end

        a0 = st
        a1 = 0xDF
        invoke unicode.utf8_feed
        if r0 ~= exp then
            tail_invoke fail_exit
        end
        a0 = st
        a1 = 0xBF
        invoke unicode.utf8_feed
        if r0 ~= 0x07FF then
            tail_invoke fail_exit
        end

        // 4. Test 3-byte UTF-8: '─' U+2500 = E2 94 80
        a0 = st
        a1 = 0xE2
        invoke unicode.utf8_feed
        if r0 ~= exp then
            tail_invoke fail_exit
        end
        a0 = st
        a1 = 0x94
        invoke unicode.utf8_feed
        if r0 ~= exp then
            tail_invoke fail_exit
        end
        a0 = st
        a1 = 0x80
        invoke unicode.utf8_feed
        tmp = 0x2500
        if r0 ~= tmp then
            tail_invoke fail_exit
        end

        // 3-byte UTF-8: '中' U+4E2D = E4 B8 AD
        a0 = st
        a1 = 0xE4
        invoke unicode.utf8_feed
        if r0 ~= exp then
            tail_invoke fail_exit
        end
        a0 = st
        a1 = 0xB8
        invoke unicode.utf8_feed
        if r0 ~= exp then
            tail_invoke fail_exit
        end
        a0 = st
        a1 = 0xAD
        invoke unicode.utf8_feed
        tmp = 0x4E2D
        if r0 ~= tmp then
            tail_invoke fail_exit
        end

        // 3-byte valid boundaries around surrogates: U+D7FF (ED 9F BF) & U+E000 (EE 80 80)
        a0 = st
        a1 = 0xED
        invoke unicode.utf8_feed
        if r0 ~= exp then
            tail_invoke fail_exit
        end
        a0 = st
        a1 = 0x9F
        invoke unicode.utf8_feed
        if r0 ~= exp then
            tail_invoke fail_exit
        end
        a0 = st
        a1 = 0xBF
        invoke unicode.utf8_feed
        tmp = 0xD7FF
        if r0 ~= tmp then
            tail_invoke fail_exit
        end

        a0 = st
        a1 = 0xEE
        invoke unicode.utf8_feed
        if r0 ~= exp then
            tail_invoke fail_exit
        end
        a0 = st
        a1 = 0x80
        invoke unicode.utf8_feed
        if r0 ~= exp then
            tail_invoke fail_exit
        end
        a0 = st
        a1 = 0x80
        invoke unicode.utf8_feed
        tmp = 0xE000
        if r0 ~= tmp then
            tail_invoke fail_exit
        end

        // 5. Test 4-byte UTF-8: '🚀' U+1F680 = F0 9F 9A 80
        a0 = st
        a1 = 0xF0
        invoke unicode.utf8_feed
        if r0 ~= exp then
            tail_invoke fail_exit
        end
        a0 = st
        a1 = 0x9F
        invoke unicode.utf8_feed
        if r0 ~= exp then
            tail_invoke fail_exit
        end
        a0 = st
        a1 = 0x9A
        invoke unicode.utf8_feed
        if r0 ~= exp then
            tail_invoke fail_exit
        end
        a0 = st
        a1 = 0x80
        invoke unicode.utf8_feed
        movi @tmp, 0x1F680
        if r0 ~= tmp then
            tail_invoke fail_exit
        end

        // 4-byte upper boundary: U+10FFFF = F4 8F BF BF
        a0 = st
        a1 = 0xF4
        invoke unicode.utf8_feed
        if r0 ~= exp then
            tail_invoke fail_exit
        end
        a0 = st
        a1 = 0x8F
        invoke unicode.utf8_feed
        if r0 ~= exp then
            tail_invoke fail_exit
        end
        a0 = st
        a1 = 0xBF
        invoke unicode.utf8_feed
        if r0 ~= exp then
            tail_invoke fail_exit
        end
        a0 = st
        a1 = 0xBF
        invoke unicode.utf8_feed
        movi @tmp, 0x10FFFF
        if r0 ~= tmp then
            tail_invoke fail_exit
        end

        // 6. Overlong rejection: 0xC0 0xAF -> both 0xFFFD
        a0 = st
        a1 = 0xC0
        invoke unicode.utf8_feed
        tmp = 0xFFFD
        if r0 ~= tmp then
            tail_invoke fail_exit
        end
        a0 = st
        a1 = 0xAF
        invoke unicode.utf8_feed
        tmp = 0xFFFD
        if r0 ~= tmp then
            tail_invoke fail_exit
        end

        // Overlong 3-byte: 0xE0 0x80 0xAF -> -1, -1, 0xFFFD
        a0 = st
        a1 = 0xE0
        invoke unicode.utf8_feed
        if r0 ~= exp then
            tail_invoke fail_exit
        end
        a0 = st
        a1 = 0x80
        invoke unicode.utf8_feed
        if r0 ~= exp then
            tail_invoke fail_exit
        end
        a0 = st
        a1 = 0xAF
        invoke unicode.utf8_feed
        tmp = 0xFFFD
        if r0 ~= tmp then
            tail_invoke fail_exit
        end

        // Overlong 4-byte: 0xF0 0x80 0x80 0xAF -> -1, -1, -1, 0xFFFD
        a0 = st
        a1 = 0xF0
        invoke unicode.utf8_feed
        if r0 ~= exp then
            tail_invoke fail_exit
        end
        a0 = st
        a1 = 0x80
        invoke unicode.utf8_feed
        if r0 ~= exp then
            tail_invoke fail_exit
        end
        a0 = st
        a1 = 0x80
        invoke unicode.utf8_feed
        if r0 ~= exp then
            tail_invoke fail_exit
        end
        a0 = st
        a1 = 0xAF
        invoke unicode.utf8_feed
        tmp = 0xFFFD
        if r0 ~= tmp then
            tail_invoke fail_exit
        end

        // 7. Surrogate rejection: 0xED 0xA0 0x80 (U+D800) & 0xED 0xBF 0xBF (U+DFFF) -> 0xFFFD
        a0 = st
        a1 = 0xED
        invoke unicode.utf8_feed
        if r0 ~= exp then
            tail_invoke fail_exit
        end
        a0 = st
        a1 = 0xA0
        invoke unicode.utf8_feed
        if r0 ~= exp then
            tail_invoke fail_exit
        end
        a0 = st
        a1 = 0x80
        invoke unicode.utf8_feed
        tmp = 0xFFFD
        if r0 ~= tmp then
            tail_invoke fail_exit
        end

        a0 = st
        a1 = 0xED
        invoke unicode.utf8_feed
        if r0 ~= exp then
            tail_invoke fail_exit
        end
        a0 = st
        a1 = 0xBF
        invoke unicode.utf8_feed
        if r0 ~= exp then
            tail_invoke fail_exit
        end
        a0 = st
        a1 = 0xBF
        invoke unicode.utf8_feed
        tmp = 0xFFFD
        if r0 ~= tmp then
            tail_invoke fail_exit
        end

        // 8. Out-of-range rejection: 0xF4 0x90 0x80 0x80 (U+110000) -> 0xFFFD
        a0 = st
        a1 = 0xF4
        invoke unicode.utf8_feed
        if r0 ~= exp then
            tail_invoke fail_exit
        end
        a0 = st
        a1 = 0x90
        invoke unicode.utf8_feed
        if r0 ~= exp then
            tail_invoke fail_exit
        end
        a0 = st
        a1 = 0x80
        invoke unicode.utf8_feed
        if r0 ~= exp then
            tail_invoke fail_exit
        end
        a0 = st
        a1 = 0x80
        invoke unicode.utf8_feed
        tmp = 0xFFFD
        if r0 ~= tmp then
            tail_invoke fail_exit
        end

        // Invalid lead 0xF5..0xFF -> 0xFFFD
        a0 = st
        a1 = 0xF5
        invoke unicode.utf8_feed
        tmp = 0xFFFD
        if r0 ~= tmp then
            tail_invoke fail_exit
        end

        // 9. Stray continuation byte: 0x80 -> 0xFFFD
        a0 = st
        a1 = 0x80
        invoke unicode.utf8_feed
        tmp = 0xFFFD
        if r0 ~= tmp then
            tail_invoke fail_exit
        end

        // 10. Truncated sequence interrupted by ASCII resets state
        a0 = st
        a1 = 0xE2
        invoke unicode.utf8_feed
        if r0 ~= exp then
            tail_invoke fail_exit
        end
        a0 = st
        a1 = 'A'
        invoke unicode.utf8_feed
        tmp = 0xFFFD
        if r0 ~= tmp then
            tail_invoke fail_exit
        end
        a0 = st
        a1 = 'B'
        invoke unicode.utf8_feed
        if r0 ~= 'B' then
            tail_invoke fail_exit
        end

        // 11. Test unicode_wcwidth
        // Width 0: NUL, C0, DEL, C1, combining marks, ZWJ/ZWNJ, BOM
        a0 = 0x0000
        invoke unicode.unicode_wcwidth
        if r0:32 ~= 0 then
            tail_invoke fail_exit
        end

        a0 = 0x001F
        invoke unicode.unicode_wcwidth
        if r0:32 ~= 0 then
            tail_invoke fail_exit
        end

        a0 = 0x007F
        invoke unicode.unicode_wcwidth
        if r0:32 ~= 0 then
            tail_invoke fail_exit
        end

        a0 = 0x009F
        invoke unicode.unicode_wcwidth
        if r0:32 ~= 0 then
            tail_invoke fail_exit
        end

        a0 = 0x0301
        invoke unicode.unicode_wcwidth
        if r0:32 ~= 0 then
            tail_invoke fail_exit
        end

        a0 = 0x200D
        invoke unicode.unicode_wcwidth
        if r0:32 ~= 0 then
            tail_invoke fail_exit
        end

        a0 = 0xFE0F
        invoke unicode.unicode_wcwidth
        if r0:32 ~= 0 then
            tail_invoke fail_exit
        end

        a0 = 0xFEFF
        invoke unicode.unicode_wcwidth
        if r0:32 ~= 0 then
            tail_invoke fail_exit
        end

        // Width 1: ASCII, Latin, Box drawing, Braille, Powerline
        a0 = 'A'
        invoke unicode.unicode_wcwidth
        if r0:32 ~= 1 then
            tail_invoke fail_exit
        end

        a0 = 0x00E9
        invoke unicode.unicode_wcwidth
        if r0:32 ~= 1 then
            tail_invoke fail_exit
        end

        a0 = 0x2500
        invoke unicode.unicode_wcwidth
        if r0:32 ~= 1 then
            tail_invoke fail_exit
        end

        a0 = 0x2800
        invoke unicode.unicode_wcwidth
        if r0:32 ~= 1 then
            tail_invoke fail_exit
        end

        a0 = 0xE0A0
        invoke unicode.unicode_wcwidth
        if r0:32 ~= 1 then
            tail_invoke fail_exit
        end

        // Width 2: Hangul Jamo, CJK, Hangul Syllables, Fullwidth, Emoji, CJK Ext B
        a0 = 0x1100
        invoke unicode.unicode_wcwidth
        if r0:32 ~= 2 then
            tail_invoke fail_exit
        end

        a0 = 0x4E2D
        invoke unicode.unicode_wcwidth
        if r0:32 ~= 2 then
            tail_invoke fail_exit
        end

        a0 = 0xAC00
        invoke unicode.unicode_wcwidth
        if r0:32 ~= 2 then
            tail_invoke fail_exit
        end

        a0 = 0xFF01
        invoke unicode.unicode_wcwidth
        if r0:32 ~= 2 then
            tail_invoke fail_exit
        end

        movi @a0, 0x1F680
        invoke unicode.unicode_wcwidth
        if r0:32 ~= 2 then
            tail_invoke fail_exit
        end

        movi @a0, 0x20000
        invoke unicode.unicode_wcwidth
        if r0:32 ~= 2 then
            tail_invoke fail_exit
        end

        // Print PASS and exit 0
        a0 = abi.STDOUT
        addr.near @a1, msg_pass
        a2 = MSG_PASS_LEN
        invoke linux.sys_write_all

        a0 = 0
        invoke linux.sys_exit_group
    end

emit linux.text
emit unicode.text

align 16
msg_pass:     byte "PASS test_unicode (utf8 + wcwidth)\n"
msg_pass_end:
assert msg_pass_end - msg_pass == MSG_PASS_LEN
msg_fail:     byte "FAIL test_unicode\n"
msg_fail_end:
assert msg_fail_end - msg_fail == MSG_FAIL_LEN

align 0x1000
text_end:

region bss, address=text_end
u8_state: reserve abi.Utf8State, align=8
bss_end:  reserve u8[0], align=16
end
