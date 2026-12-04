// src/unicode.asm — Layer 1: Streaming UTF-8 Decoder & Terminal Display Width (wcwidth)
// Dependencies: Layer 0 (abi.asm)
// All public routines use SysV AMD64 ABI and have machine-checkable contracts.

bits 64

import "abi.asm" as abi

// ============================================================================
// Machine-Checkable Contracts
// ============================================================================

contract utf8_init
    inputs    rdi
    outputs   none
    clobbers  none
    stack_max 0
    stack_net 0
end

contract utf8_feed
    inputs    rdi, rsi
    outputs   rax
    clobbers  rcx, rdx, flags
    stack_max 0
    stack_net 0
end

contract unicode_wcwidth
    inputs    rdi
    outputs   rax
    clobbers  rcx, flags
    stack_max 0
    stack_net 0
end

// ============================================================================
// Implementation
// ============================================================================

region text, align=16

// utf8_init(rdi=abi.Utf8State*)
// Zeroes acc, rem, min_cp (all 8 bytes of Utf8State).
utf8_init:
    mov qword [rdi], 0
    ret

// utf8_feed(rdi=abi.Utf8State*, esi=byte_u8) -> rax=i64
// Streaming byte-by-byte UTF-8 decoder:
//   >= 0 : decoded Unicode scalar value (0x0000..0x10FFFF) or 0xFFFD on error
//   -1   : valid prefix/continuation accepted, need more bytes
utf8_feed:
    movzx eax, sil
    mov cl, byte [rdi + abi.Utf8State.rem]
    test cl, cl
    jnz .in_seq

    // Fast path: ASCII 0x00..0x7F when rem == 0
    cmp eax, 0x80
    jb .done

    // 2-byte lead: 0xC2..0xDF (0xC0..0xC1 are overlong -> 0xFFFD)
    mov edx, eax
    sub edx, 0xC2
    cmp edx, 0xDF - 0xC2
    jbe .lead2

    // 3-byte lead: 0xE0..0xEF
    mov edx, eax
    sub edx, 0xE0
    cmp edx, 0xEF - 0xE0
    jbe .lead3

    // 4-byte lead: 0xF0..0xF4 (0xF5..0xFF are out of range -> 0xFFFD)
    mov edx, eax
    sub edx, 0xF0
    cmp edx, 0xF4 - 0xF0
    jbe .lead4

    // Invalid lead / stray continuation (0x80..0xC1, 0xF5..0xFF)
    mov eax, 0xFFFD
    ret

.lead2:
    and eax, 0x1F
    mov dword [rdi + abi.Utf8State.acc], eax
    mov byte [rdi + abi.Utf8State.rem], 1
    mov byte [rdi + abi.Utf8State.min_cp], 1
    mov rax, -1
    ret

.lead3:
    and eax, 0x0F
    mov dword [rdi + abi.Utf8State.acc], eax
    mov byte [rdi + abi.Utf8State.rem], 2
    mov byte [rdi + abi.Utf8State.min_cp], 2
    mov rax, -1
    ret

.lead4:
    and eax, 0x07
    mov dword [rdi + abi.Utf8State.acc], eax
    mov byte [rdi + abi.Utf8State.rem], 3
    mov byte [rdi + abi.Utf8State.min_cp], 3
    mov rax, -1
    ret

.in_seq:
    // Continuation byte must match 10xxxxxx (0x80..0xBF)
    mov edx, eax
    and edx, 0xC0
    cmp edx, 0x80
    jne .invalid

    and eax, 0x3F
    mov edx, dword [rdi + abi.Utf8State.acc]
    shl edx, 6
    or edx, eax
    sub cl, 1
    jnz .need_more

    // Sequence complete; capture min_cp and reset state
    movzx ecx, byte [rdi + abi.Utf8State.min_cp]
    mov qword [rdi], 0

    cmp ecx, 1
    je .chk2
    cmp ecx, 2
    je .chk3
    cmp ecx, 3
    je .chk4
    jmp .ret_fffd

.chk2:
    cmp edx, 0x80
    jb .ret_fffd
    mov eax, edx
    ret

.chk3:
    cmp edx, 0x800
    jb .ret_fffd
    // Reject UTF-16 surrogates 0xD800..0xDFFF
    mov eax, edx
    sub eax, 0xD800
    cmp eax, 0xDFFF - 0xD800
    jbe .ret_fffd
    mov eax, edx
    ret

.chk4:
    cmp edx, 0x10000
    jb .ret_fffd
    cmp edx, 0x10FFFF
    ja .ret_fffd
    mov eax, edx
    ret

.need_more:
    mov dword [rdi + abi.Utf8State.acc], edx
    mov byte [rdi + abi.Utf8State.rem], cl
    mov rax, -1
    ret

.invalid:
    mov qword [rdi], 0
.ret_fffd:
    mov eax, 0xFFFD
.done:
    ret

// unicode_wcwidth(edi=cp_u32) -> eax=u32
// Returns terminal display cell width: 0, 1, or 2.
unicode_wcwidth:
    // Fast paths for C0, printable ASCII, DEL/C1, and Latin
    cmp edi, 0x20
    jb .w0
    cmp edi, 0x7F
    jb .w1
    cmp edi, 0xA0
    jb .w0
    cmp edi, 0x0300
    jb .w1

    // ---- Zero-width combining marks & format controls ----
    // 0x0300..0x036F Combining Diacritical Marks
    mov ecx, edi
    sub ecx, 0x0300
    cmp ecx, 0x036F - 0x0300
    jbe .w0

    // 0x1AB0..0x1AFF Combining Diacritical Marks Extended
    mov ecx, edi
    sub ecx, 0x1AB0
    cmp ecx, 0x1AFF - 0x1AB0
    jbe .w0

    // 0x1DC0..0x1DFF Combining Diacritical Marks Supplement
    mov ecx, edi
    sub ecx, 0x1DC0
    cmp ecx, 0x1DFF - 0x1DC0
    jbe .w0

    // 0x200B..0x200F ZWSP / ZWNJ / ZWJ / LRM / RLM
    mov ecx, edi
    sub ecx, 0x200B
    cmp ecx, 0x200F - 0x200B
    jbe .w0

    // 0x20D0..0x20FF Combining Diacritical Marks for Symbols
    mov ecx, edi
    sub ecx, 0x20D0
    cmp ecx, 0x20FF - 0x20D0
    jbe .w0

    // 0xFE00..0xFE0F Variation Selectors
    mov ecx, edi
    sub ecx, 0xFE00
    cmp ecx, 0xFE0F - 0xFE00
    jbe .w0

    // 0xFE20..0xFE2F Combining Half Marks
    mov ecx, edi
    sub ecx, 0xFE20
    cmp ecx, 0xFE2F - 0xFE20
    jbe .w0

    // 0xFEFF Zero Width No-Break Space (BOM)
    cmp edi, 0xFEFF
    je .w0

    // ---- Wide (2-cell) East Asian / CJK / Fullwidth / Emoji ----
    // 0x1100..0x115F Hangul Jamo init. consonants
    mov ecx, edi
    sub ecx, 0x1100
    cmp ecx, 0x115F - 0x1100
    jbe .w2

    // 0x2329..0x232A Angle brackets
    mov ecx, edi
    sub ecx, 0x2329
    cmp ecx, 0x232A - 0x2329
    jbe .w2

    // 0x2E80..0x303E CJK Radicals .. Ideographic Half Fill Space
    mov ecx, edi
    sub ecx, 0x2E80
    cmp ecx, 0x303E - 0x2E80
    jbe .w2

    // 0x3040..0xA4CF Hiragana .. Yi Radicals
    mov ecx, edi
    sub ecx, 0x3040
    cmp ecx, 0xA4CF - 0x3040
    jbe .w2

    // 0xAC00..0xD7A3 Hangul Syllables
    mov ecx, edi
    sub ecx, 0xAC00
    cmp ecx, 0xD7A3 - 0xAC00
    jbe .w2

    // 0xF900..0xFAFF CJK Compatibility Ideographs
    mov ecx, edi
    sub ecx, 0xF900
    cmp ecx, 0xFAFF - 0xF900
    jbe .w2

    // 0xFE10..0xFE19 Vertical Forms
    mov ecx, edi
    sub ecx, 0xFE10
    cmp ecx, 0xFE19 - 0xFE10
    jbe .w2

    // 0xFE30..0xFE6F CJK Compatibility Forms .. Small Form Variants
    mov ecx, edi
    sub ecx, 0xFE30
    cmp ecx, 0xFE6F - 0xFE30
    jbe .w2

    // 0xFF00..0xFF60 Fullwidth Forms
    mov ecx, edi
    sub ecx, 0xFF00
    cmp ecx, 0xFF60 - 0xFF00
    jbe .w2

    // 0xFFE0..0xFFE6 Fullwidth Symbol Variants
    mov ecx, edi
    sub ecx, 0xFFE0
    cmp ecx, 0xFFE6 - 0xFFE0
    jbe .w2

    // 0x1F300..0x1FAFF Emoji & Pictographs
    mov ecx, edi
    sub ecx, 0x1F300
    cmp ecx, 0x1FAFF - 0x1F300
    jbe .w2

    // 0x20000..0x3FFFD CJK Extension B..G & Tertiary Ideographic Plane
    mov ecx, edi
    sub ecx, 0x20000
    cmp ecx, 0x3FFFD - 0x20000
    jbe .w2

.w1:
    mov eax, 1
    ret
.w0:
    xor eax, eax
    ret
.w2:
    mov eax, 2
    ret

end
