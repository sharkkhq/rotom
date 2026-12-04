// src/unicode.asm — Layer 1: Streaming UTF-8 Decoder & Terminal Display Width (wcwidth)
// Dependencies: Layer 0 (abi.asm)
// Dual-arch portable Kyogre assembly (sysv_x64 + aapcs64) with machine-checkable contracts.

if_arch x86
    bits 64
end

import "abi.asm" as abi

// ============================================================================
// Machine-Checkable Contracts
// ============================================================================

contract utf8_init
    inputs    abi.arg0
    outputs   none
    clobbers  abi.t0
    stack_max 0
    stack_net 0
end

contract utf8_feed
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.arg2, abi.arg3, abi.t0, flags
    stack_max 0
    stack_net 0
end

contract unicode_wcwidth
    inputs    abi.arg0
    outputs   abi.ret0
    clobbers  abi.arg3, abi.t0, flags
    stack_max 0
    stack_net 0
end

// ============================================================================
// Implementation
// ============================================================================

region text, align=16

// utf8_init(arg0=abi.Utf8State*)
// Zeroes acc, rem, min_cp (all 8 bytes of Utf8State).
utf8_init:
    do
        let st @ abi.arg0, z @ abi.t0
        z = 0
        mem64[st] = z
        ret
    end

// utf8_feed(arg0=abi.Utf8State*, arg1=byte_u8) -> ret0=i64
// Streaming byte-by-byte UTF-8 decoder:
//   >= 0 : decoded Unicode scalar value (0x0000..0x10FFFF) or 0xFFFD on error
//   -1   : valid prefix/continuation accepted, need more bytes
utf8_feed:
    do
        let st @ abi.arg0, in_b @ abi.arg1
        let val @ abi.arg2, rem @ abi.arg3, tmp @ abi.t0
        let res @ abi.ret0

        val = zext8(in_b)
        rem = mem8[st + abi.Utf8State.rem]
        if rem == 0 then
            // Fast path: ASCII 0x00..0x7F when rem == 0
            if val:32 <u 0x80 then
                res = val
                ret
            end

            // 2-byte lead: 0xC2..0xDF (0xC0..0xC1 are overlong -> 0xFFFD)
            tmp:32 = val:32
            tmp:32 -= 0xC2
            if tmp:32 <=u 0xDF - 0xC2 then
                val:32 &= 0x1F
                mem32[st + abi.Utf8State.acc] = val:32
                tmp = 1
                mem8[st + abi.Utf8State.rem] = tmp
                mem8[st + abi.Utf8State.min_cp] = tmp
                res = -1
                ret
            end

            // 3-byte lead: 0xE0..0xEF
            tmp:32 = val:32
            tmp:32 -= 0xE0
            if tmp:32 <=u 0xEF - 0xE0 then
                val:32 &= 0x0F
                mem32[st + abi.Utf8State.acc] = val:32
                tmp = 2
                mem8[st + abi.Utf8State.rem] = tmp
                mem8[st + abi.Utf8State.min_cp] = tmp
                res = -1
                ret
            end

            // 4-byte lead: 0xF0..0xF4 (0xF5..0xFF are out of range -> 0xFFFD)
            tmp:32 = val:32
            tmp:32 -= 0xF0
            if tmp:32 <=u 0xF4 - 0xF0 then
                val:32 &= 0x07
                mem32[st + abi.Utf8State.acc] = val:32
                tmp = 3
                mem8[st + abi.Utf8State.rem] = tmp
                mem8[st + abi.Utf8State.min_cp] = tmp
                res = -1
                ret
            end

            // Invalid lead / stray continuation (0x80..0xC1, 0xF5..0xFF)
            res = 0xFFFD
            ret
        end

        // In sequence: continuation byte must match 10xxxxxx (0x80..0xBF)
        tmp:32 = val:32
        tmp:32 &= 0xC0
        if tmp:32 ~= 0x80 then
            tmp = 0
            mem64[st] = tmp
            res = 0xFFFD
            ret
        end

        val:32 &= 0x3F
        tmp = mem32[st + abi.Utf8State.acc]
        tmp:32 <<= 6
        tmp:32 |= val:32
        rem:32 -= 1
        if rem:32 ~= 0 then
            mem32[st + abi.Utf8State.acc] = tmp:32
            mem8[st + abi.Utf8State.rem] = rem
            res = -1
            ret
        end

        // Sequence complete; capture min_cp and reset state
        rem = mem8[st + abi.Utf8State.min_cp]
        val = 0
        mem64[st] = val

        if rem:32 == 1 then
            if tmp:32 <u 0x80 then
                res = 0xFFFD
                ret
            end
            res:32 = tmp:32
            ret
        end

        if rem:32 == 2 then
            if tmp:32 <u 0x800 then
                res = 0xFFFD
                ret
            end
            // Reject UTF-16 surrogates 0xD800..0xDFFF
            val = 0xD800
            if tmp:32 >=u val:32 then
                val = 0xDFFF
                if tmp:32 <=u val:32 then
                    res = 0xFFFD
                    ret
                end
            end
            res:32 = tmp:32
            ret
        end

        if rem:32 == 3 then
            movi @val, 0x10000
            if tmp:32 <u val:32 then
                res = 0xFFFD
                ret
            end
            movi @val, 0x10FFFF
            if tmp:32 >u val:32 then
                res = 0xFFFD
                ret
            end
            res:32 = tmp:32
            ret
        end

        res = 0xFFFD
        ret
    end

// unicode_wcwidth(arg0=cp_u32) -> ret0=u32
// Returns terminal display cell width: 0, 1, or 2.
unicode_wcwidth:
    do
        let cp @ abi.arg0, d @ abi.arg3, lim @ abi.t0, res @ abi.ret0

        // Fast paths for C0, printable ASCII, DEL/C1, and Latin
        if cp:32 <u 0x20 then
            res = 0
            ret
        end
        if cp:32 <u 0x7F then
            res = 1
            ret
        end
        if cp:32 <u 0xA0 then
            res = 0
            ret
        end
        if cp:32 <u 0x0300 then
            res = 1
            ret
        end

        // ---- Zero-width combining marks & format controls ----
        // 0x0300..0x036F Combining Diacritical Marks
        d:32 = cp:32
        d:32 -= 0x0300
        if d:32 <=u 0x036F - 0x0300 then
            res = 0
            ret
        end

        // 0x1AB0..0x1AFF Combining Diacritical Marks Extended
        lim = 0x1AB0
        d:32 = cp:32
        d:32 -= lim:32
        if d:32 <=u 0x1AFF - 0x1AB0 then
            res = 0
            ret
        end

        // 0x1DC0..0x1DFF Combining Diacritical Marks Supplement
        lim = 0x1DC0
        d:32 = cp:32
        d:32 -= lim:32
        if d:32 <=u 0x1DFF - 0x1DC0 then
            res = 0
            ret
        end

        // 0x200B..0x200F ZWSP / ZWNJ / ZWJ / LRM / RLM
        lim = 0x200B
        d:32 = cp:32
        d:32 -= lim:32
        if d:32 <=u 0x200F - 0x200B then
            res = 0
            ret
        end

        // 0x20D0..0x20FF Combining Diacritical Marks for Symbols
        lim = 0x20D0
        d:32 = cp:32
        d:32 -= lim:32
        if d:32 <=u 0x20FF - 0x20D0 then
            res = 0
            ret
        end

        // 0xFE00..0xFE0F Variation Selectors
        lim = 0xFE00
        d:32 = cp:32
        d:32 -= lim:32
        if d:32 <=u 0xFE0F - 0xFE00 then
            res = 0
            ret
        end

        // 0xFE20..0xFE2F Combining Half Marks
        lim = 0xFE20
        d:32 = cp:32
        d:32 -= lim:32
        if d:32 <=u 0xFE2F - 0xFE20 then
            res = 0
            ret
        end

        // 0xFEFF Zero Width No-Break Space (BOM)
        lim = 0xFEFF
        if cp:32 == lim:32 then
            res = 0
            ret
        end

        // ---- Wide (2-cell) East Asian / CJK / Fullwidth / Emoji ----
        // 0x1100..0x115F Hangul Jamo init. consonants
        lim = 0x1100
        d:32 = cp:32
        d:32 -= lim:32
        if d:32 <=u 0x115F - 0x1100 then
            res = 2
            ret
        end

        // 0x2329..0x232A Angle brackets
        lim = 0x2329
        d:32 = cp:32
        d:32 -= lim:32
        if d:32 <=u 0x232A - 0x2329 then
            res = 2
            ret
        end

        // 0x2E80..0x303E CJK Radicals .. Ideographic Half Fill Space
        lim = 0x2E80
        d:32 = cp:32
        d:32 -= lim:32
        if d:32 <=u 0x303E - 0x2E80 then
            res = 2
            ret
        end

        // 0x3040..0xA4CF Hiragana .. Yi Radicals
        lim = 0x3040
        d:32 = cp:32
        d:32 -= lim:32
        lim = 0xA4CF - 0x3040
        if d:32 <=u lim:32 then
            res = 2
            ret
        end

        // 0xAC00..0xD7A3 Hangul Syllables
        lim = 0xAC00
        d:32 = cp:32
        d:32 -= lim:32
        lim = 0xD7A3 - 0xAC00
        if d:32 <=u lim:32 then
            res = 2
            ret
        end

        // 0xF900..0xFAFF CJK Compatibility Ideographs
        lim = 0xF900
        d:32 = cp:32
        d:32 -= lim:32
        if d:32 <=u 0xFAFF - 0xF900 then
            res = 2
            ret
        end

        // 0xFE10..0xFE19 Vertical Forms
        lim = 0xFE10
        d:32 = cp:32
        d:32 -= lim:32
        if d:32 <=u 0xFE19 - 0xFE10 then
            res = 2
            ret
        end

        // 0xFE30..0xFE6F CJK Compatibility Forms .. Small Form Variants
        lim = 0xFE30
        d:32 = cp:32
        d:32 -= lim:32
        if d:32 <=u 0xFE6F - 0xFE30 then
            res = 2
            ret
        end

        // 0xFF00..0xFF60 Fullwidth Forms
        lim = 0xFF00
        d:32 = cp:32
        d:32 -= lim:32
        if d:32 <=u 0xFF60 - 0xFF00 then
            res = 2
            ret
        end

        // 0xFFE0..0xFFE6 Fullwidth Symbol Variants
        lim = 0xFFE0
        d:32 = cp:32
        d:32 -= lim:32
        if d:32 <=u 0xFFE6 - 0xFFE0 then
            res = 2
            ret
        end

        // 0x1F300..0x1FAFF Emoji & Pictographs
        movi @lim, 0x1F300
        d:32 = cp:32
        d:32 -= lim:32
        if d:32 <=u 0x1FAFF - 0x1F300 then
            res = 2
            ret
        end

        // 0x20000..0x3FFFD CJK Extension B..G & Tertiary Ideographic Plane
        movi @lim, 0x20000
        d:32 = cp:32
        d:32 -= lim:32
        movi @lim, 0x3FFFD - 0x20000
        if d:32 <=u lim:32 then
            res = 2
            ret
        end

        res = 1
        ret
    end

end
