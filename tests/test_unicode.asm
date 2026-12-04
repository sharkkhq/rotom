// tests/test_unicode.asm — Unit Tests for src/unicode.asm (UTF-8 decoder & wcwidth)
bits 64
org 0x400000

import "abi.asm" as abi
import "linux.asm" as linux
import "unicode.asm" as unicode

ehdr:
    emit abi.elf64_wx_header(entry=_start, base=ehdr, rx_size=text_end - ehdr, rw_off=text_end - ehdr, rw_vaddr=text_end, rw_filesz=0, rw_memsz=bss_end - text_end)

contract _start
    inputs    none
    outputs   none
    clobbers  rax, rbx, rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 64
    noreturn
end

align 16
_start:
    // 1. Test utf8_init clears dirty state
    lea rbx, [u8_state]
    mov qword [rbx], -1
    mov rdi, rbx
    call unicode.utf8_init
    cmp qword [rbx], 0
    jne .fail

    // 2. Test ASCII fast path ('A', 0x00, 0x7F)
    mov rdi, rbx
    mov esi, 'A'
    call unicode.utf8_feed
    cmp rax, 'A'
    jne .fail

    mov rdi, rbx
    mov esi, 0x00
    call unicode.utf8_feed
    cmp rax, 0x00
    jne .fail

    mov rdi, rbx
    mov esi, 0x7F
    call unicode.utf8_feed
    cmp rax, 0x7F
    jne .fail

    // 3. Test 2-byte UTF-8: 'é' U+00E9 = C3 A9
    mov rdi, rbx
    mov esi, 0xC3
    call unicode.utf8_feed
    cmp rax, -1
    jne .fail

    mov rdi, rbx
    mov esi, 0xA9
    call unicode.utf8_feed
    cmp rax, 0x00E9
    jne .fail

    // 2-byte lower/upper boundaries: U+0080 (C2 80) and U+07FF (DF BF)
    mov rdi, rbx
    mov esi, 0xC2
    call unicode.utf8_feed
    cmp rax, -1
    jne .fail
    mov rdi, rbx
    mov esi, 0x80
    call unicode.utf8_feed
    cmp rax, 0x0080
    jne .fail

    mov rdi, rbx
    mov esi, 0xDF
    call unicode.utf8_feed
    cmp rax, -1
    jne .fail
    mov rdi, rbx
    mov esi, 0xBF
    call unicode.utf8_feed
    cmp rax, 0x07FF
    jne .fail

    // 4. Test 3-byte UTF-8: '─' U+2500 = E2 94 80
    mov rdi, rbx
    mov esi, 0xE2
    call unicode.utf8_feed
    cmp rax, -1
    jne .fail
    mov rdi, rbx
    mov esi, 0x94
    call unicode.utf8_feed
    cmp rax, -1
    jne .fail
    mov rdi, rbx
    mov esi, 0x80
    call unicode.utf8_feed
    cmp rax, 0x2500
    jne .fail

    // 3-byte UTF-8: '中' U+4E2D = E4 B8 AD
    mov rdi, rbx
    mov esi, 0xE4
    call unicode.utf8_feed
    cmp rax, -1
    jne .fail
    mov rdi, rbx
    mov esi, 0xB8
    call unicode.utf8_feed
    cmp rax, -1
    jne .fail
    mov rdi, rbx
    mov esi, 0xAD
    call unicode.utf8_feed
    cmp rax, 0x4E2D
    jne .fail

    // 3-byte valid boundaries around surrogates: U+D7FF (ED 9F BF) & U+E000 (EE 80 80)
    mov rdi, rbx
    mov esi, 0xED
    call unicode.utf8_feed
    cmp rax, -1
    jne .fail
    mov rdi, rbx
    mov esi, 0x9F
    call unicode.utf8_feed
    cmp rax, -1
    jne .fail
    mov rdi, rbx
    mov esi, 0xBF
    call unicode.utf8_feed
    cmp rax, 0xD7FF
    jne .fail

    mov rdi, rbx
    mov esi, 0xEE
    call unicode.utf8_feed
    cmp rax, -1
    jne .fail
    mov rdi, rbx
    mov esi, 0x80
    call unicode.utf8_feed
    cmp rax, -1
    jne .fail
    mov rdi, rbx
    mov esi, 0x80
    call unicode.utf8_feed
    cmp rax, 0xE000
    jne .fail

    // 5. Test 4-byte UTF-8: '🚀' U+1F680 = F0 9F 9A 80
    mov rdi, rbx
    mov esi, 0xF0
    call unicode.utf8_feed
    cmp rax, -1
    jne .fail
    mov rdi, rbx
    mov esi, 0x9F
    call unicode.utf8_feed
    cmp rax, -1
    jne .fail
    mov rdi, rbx
    mov esi, 0x9A
    call unicode.utf8_feed
    cmp rax, -1
    jne .fail
    mov rdi, rbx
    mov esi, 0x80
    call unicode.utf8_feed
    cmp rax, 0x1F680
    jne .fail

    // 4-byte upper boundary: U+10FFFF = F4 8F BF BF
    mov rdi, rbx
    mov esi, 0xF4
    call unicode.utf8_feed
    cmp rax, -1
    jne .fail
    mov rdi, rbx
    mov esi, 0x8F
    call unicode.utf8_feed
    cmp rax, -1
    jne .fail
    mov rdi, rbx
    mov esi, 0xBF
    call unicode.utf8_feed
    cmp rax, -1
    jne .fail
    mov rdi, rbx
    mov esi, 0xBF
    call unicode.utf8_feed
    cmp rax, 0x10FFFF
    jne .fail

    // 6. Overlong rejection: 0xC0 0xAF -> both 0xFFFD
    mov rdi, rbx
    mov esi, 0xC0
    call unicode.utf8_feed
    cmp rax, 0xFFFD
    jne .fail
    mov rdi, rbx
    mov esi, 0xAF
    call unicode.utf8_feed
    cmp rax, 0xFFFD
    jne .fail

    // Overlong 3-byte: 0xE0 0x80 0xAF -> -1, -1, 0xFFFD
    mov rdi, rbx
    mov esi, 0xE0
    call unicode.utf8_feed
    cmp rax, -1
    jne .fail
    mov rdi, rbx
    mov esi, 0x80
    call unicode.utf8_feed
    cmp rax, -1
    jne .fail
    mov rdi, rbx
    mov esi, 0xAF
    call unicode.utf8_feed
    cmp rax, 0xFFFD
    jne .fail

    // Overlong 4-byte: 0xF0 0x80 0x80 0xAF -> -1, -1, -1, 0xFFFD
    mov rdi, rbx
    mov esi, 0xF0
    call unicode.utf8_feed
    cmp rax, -1
    jne .fail
    mov rdi, rbx
    mov esi, 0x80
    call unicode.utf8_feed
    cmp rax, -1
    jne .fail
    mov rdi, rbx
    mov esi, 0x80
    call unicode.utf8_feed
    cmp rax, -1
    jne .fail
    mov rdi, rbx
    mov esi, 0xAF
    call unicode.utf8_feed
    cmp rax, 0xFFFD
    jne .fail

    // 7. Surrogate rejection: 0xED 0xA0 0x80 (U+D800) & 0xED 0xBF 0xBF (U+DFFF) -> 0xFFFD
    mov rdi, rbx
    mov esi, 0xED
    call unicode.utf8_feed
    cmp rax, -1
    jne .fail
    mov rdi, rbx
    mov esi, 0xA0
    call unicode.utf8_feed
    cmp rax, -1
    jne .fail
    mov rdi, rbx
    mov esi, 0x80
    call unicode.utf8_feed
    cmp rax, 0xFFFD
    jne .fail

    mov rdi, rbx
    mov esi, 0xED
    call unicode.utf8_feed
    cmp rax, -1
    jne .fail
    mov rdi, rbx
    mov esi, 0xBF
    call unicode.utf8_feed
    cmp rax, -1
    jne .fail
    mov rdi, rbx
    mov esi, 0xBF
    call unicode.utf8_feed
    cmp rax, 0xFFFD
    jne .fail

    // 8. Out-of-range rejection: 0xF4 0x90 0x80 0x80 (U+110000) -> 0xFFFD
    mov rdi, rbx
    mov esi, 0xF4
    call unicode.utf8_feed
    cmp rax, -1
    jne .fail
    mov rdi, rbx
    mov esi, 0x90
    call unicode.utf8_feed
    cmp rax, -1
    jne .fail
    mov rdi, rbx
    mov esi, 0x80
    call unicode.utf8_feed
    cmp rax, -1
    jne .fail
    mov rdi, rbx
    mov esi, 0x80
    call unicode.utf8_feed
    cmp rax, 0xFFFD
    jne .fail

    // Invalid lead 0xF5..0xFF -> 0xFFFD
    mov rdi, rbx
    mov esi, 0xF5
    call unicode.utf8_feed
    cmp rax, 0xFFFD
    jne .fail

    // 9. Stray continuation byte: 0x80 -> 0xFFFD
    mov rdi, rbx
    mov esi, 0x80
    call unicode.utf8_feed
    cmp rax, 0xFFFD
    jne .fail

    // 10. Truncated sequence interrupted by ASCII resets state
    mov rdi, rbx
    mov esi, 0xE2
    call unicode.utf8_feed
    cmp rax, -1
    jne .fail
    mov rdi, rbx
    mov esi, 'A'
    call unicode.utf8_feed
    cmp rax, 0xFFFD
    jne .fail
    mov rdi, rbx
    mov esi, 'B'
    call unicode.utf8_feed
    cmp rax, 'B'
    jne .fail

    // 11. Test unicode_wcwidth
    // Width 0: NUL, C0, DEL, C1, combining marks, ZWJ/ZWNJ, BOM
    mov edi, 0x0000
    call unicode.unicode_wcwidth
    cmp eax, 0
    jne .fail

    mov edi, 0x001F
    call unicode.unicode_wcwidth
    cmp eax, 0
    jne .fail

    mov edi, 0x007F
    call unicode.unicode_wcwidth
    cmp eax, 0
    jne .fail

    mov edi, 0x009F
    call unicode.unicode_wcwidth
    cmp eax, 0
    jne .fail

    mov edi, 0x0301
    call unicode.unicode_wcwidth
    cmp eax, 0
    jne .fail

    mov edi, 0x200D
    call unicode.unicode_wcwidth
    cmp eax, 0
    jne .fail

    mov edi, 0xFE0F
    call unicode.unicode_wcwidth
    cmp eax, 0
    jne .fail

    mov edi, 0xFEFF
    call unicode.unicode_wcwidth
    cmp eax, 0
    jne .fail

    // Width 1: ASCII, Latin, Box drawing, Braille, Powerline
    mov edi, 'A'
    call unicode.unicode_wcwidth
    cmp eax, 1
    jne .fail

    mov edi, 0x00E9
    call unicode.unicode_wcwidth
    cmp eax, 1
    jne .fail

    mov edi, 0x2500
    call unicode.unicode_wcwidth
    cmp eax, 1
    jne .fail

    mov edi, 0x2800
    call unicode.unicode_wcwidth
    cmp eax, 1
    jne .fail

    mov edi, 0xE0A0
    call unicode.unicode_wcwidth
    cmp eax, 1
    jne .fail

    // Width 2: Hangul Jamo, CJK, Hangul Syllables, Fullwidth, Emoji, CJK Ext B
    mov edi, 0x1100
    call unicode.unicode_wcwidth
    cmp eax, 2
    jne .fail

    mov edi, 0x4E2D
    call unicode.unicode_wcwidth
    cmp eax, 2
    jne .fail

    mov edi, 0xAC00
    call unicode.unicode_wcwidth
    cmp eax, 2
    jne .fail

    mov edi, 0xFF01
    call unicode.unicode_wcwidth
    cmp eax, 2
    jne .fail

    mov edi, 0x1F680
    call unicode.unicode_wcwidth
    cmp eax, 2
    jne .fail

    mov edi, 0x20000
    call unicode.unicode_wcwidth
    cmp eax, 2
    jne .fail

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
emit unicode.text

align 16
msg_pass:     byte "PASS test_unicode (utf8 + wcwidth)\n"
msg_pass_end:
msg_fail:     byte "FAIL test_unicode\n"
msg_fail_end:

align 0x1000
text_end:

region bss, address=text_end
u8_state: reserve abi.Utf8State, align=8
bss_end:  reserve u8[0], align=16
end
