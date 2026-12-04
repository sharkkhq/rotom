// tests/test_font.asm — Unit Tests for src/font.asm
// Tests JetBrains Mono 9x18 Regular/Bold atlas, fallback glyph, gamma LUT,
// procedural range detection, and pixel-perfect Box Drawing / Block Elements / Braille rasterizer.
if_arch x86
    bits 64
end
org 0x400000

import "abi.asm" as abi
import "linux.asm" as linux
import "font.asm" as font

ehdr:
    emit abi.elf64_wx_header(entry=_start, base=ehdr, rx_size=text_end - ehdr, rw_off=text_end - ehdr, rw_vaddr=text_end, rw_filesz=0, rw_memsz=bss_end - text_end)

contract _start
    inputs    none
    outputs   none
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.ret0, abi.t0, abi.t1, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, abi.lr, abi.syscall_clobbers, flags
    stack_max 128
    noreturn
end

align 16
_start:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let a4 @ abi.arg4, a5 @ abi.arg5, r0 @ abi.ret0
        let t0 @ abi.t0, t1 @ abi.t1
        let sv0 @ abi.s0, sv1 @ abi.s1, sv2 @ abi.s2, sv3 @ abi.s3, sv4 @ abi.s4, sv5 @ abi.s5

        // --------------------------------------------------------------------
        // 1. font_ascii_glyph(' ', 0) must be all zeros (162 bytes)
        // --------------------------------------------------------------------
        a0:32 = ' '
        a1:32 = 0
        invoke font.font_ascii_glyph
        sv0 = r0
        a3 = 0
        a2:32 = 0
        repeat
            t0:32 = mem8[sv0 + a3]
            a2:32 += t0:32
            a3 += 1
        until a3 == 162
        if a2:32 ~= 0 then
            goto .fail
        end

        // --------------------------------------------------------------------
        // 2. font_ascii_glyph('A', 0) vs ('A', 1): non-zero, differ, Bold ink > Regular ink
        // --------------------------------------------------------------------
        a0:32 = 'A'
        a1:32 = 0
        invoke font.font_ascii_glyph
        sv2 = r0                         // Regular 'A'

        a0:32 = 'A'
        a1:32 = 1
        invoke font.font_ascii_glyph
        sv3 = r0                         // Bold 'A'

        a3 = 0
        a4:32 = 0                       // Regular ink sum
        a5:32 = 0                       // Bold ink sum
        t0:32 = 0                       // diff count
        repeat
            t1:32 = mem8[sv2 + a3]
            a2:32 = mem8[sv3 + a3]
            a4:32 += t1:32
            a5:32 += a2:32
            if t1:32 ~= a2:32 then
                t0:32 += 1
            end
            a3 += 1
        until a3 == 162

        if a4:32 == 0 then
            goto .fail
        end
        if a5:32 == 0 then
            goto .fail
        end
        if t0:32 == 0 then
            goto .fail
        end
        if a5:32 <=s a4:32 then
            goto .fail
        end

        // --------------------------------------------------------------------
        // 3. font_ascii_glyph(0xFFFF, 0) returns non-empty fallback glyph
        // --------------------------------------------------------------------
        a0:32 = 0xFFFF
        a1:32 = 0
        invoke font.font_ascii_glyph
        sv2 = r0

        a0:32 = 0x001F
        a1:32 = 1
        invoke font.font_ascii_glyph
        if r0 ~= sv2 then
            goto .fail
        end

        a3 = 0
        a2:32 = 0
        repeat
            t0:32 = mem8[sv2 + a3]
            a2:32 += t0:32
            a3 += 1
        until a3 == 162
        if a2:32 == 0 then
            goto .fail
        end

        // --------------------------------------------------------------------
        // 4. font_gamma_apply(0)==0, (255)==255, (128)>128 && <255, (0x1FF)==255
        // --------------------------------------------------------------------
        a0:32 = 0
        invoke font.font_gamma_apply
        if r0:32 ~= 0 then
            goto .fail
        end

        a0:32 = 255
        invoke font.font_gamma_apply
        if r0:32 ~= 255 then
            goto .fail
        end

        a0:32 = 128
        invoke font.font_gamma_apply
        if r0:32 <=s 128 then
            goto .fail
        end
        if r0:32 >=s 255 then
            goto .fail
        end

        a0:32 = 0x1FF
        invoke font.font_gamma_apply
        if r0:32 ~= 255 then
            goto .fail
        end

        // --------------------------------------------------------------------
        // 5. font_is_procedural range checks
        // --------------------------------------------------------------------
        a0:32 = 0x2500
        invoke font.font_is_procedural
        if r0:32 ~= 1 then
            goto .fail
        end

        a0:32 = 0x2588
        invoke font.font_is_procedural
        if r0:32 ~= 1 then
            goto .fail
        end

        a0:32 = 0x259F
        invoke font.font_is_procedural
        if r0:32 ~= 1 then
            goto .fail
        end

        a0:32 = 0x2800
        invoke font.font_is_procedural
        if r0:32 ~= 1 then
            goto .fail
        end

        a0:32 = 0x28FF
        invoke font.font_is_procedural
        if r0:32 ~= 1 then
            goto .fail
        end

        a0:32 = 'A'
        invoke font.font_is_procedural
        if r0:32 ~= 0 then
            goto .fail
        end

        a0:32 = 0x24FF
        invoke font.font_is_procedural
        if r0:32 ~= 0 then
            goto .fail
        end

        a0:32 = 0x25A0
        invoke font.font_is_procedural
        if r0:32 ~= 0 then
            goto .fail
        end

        a0:32 = 0x2900
        invoke font.font_is_procedural
        if r0:32 ~= 0 then
            goto .fail
        end

        // --------------------------------------------------------------------
        // 6. Procedural '─' (0x2500) at 9x20: hits x=0 and x=8 at y=10
        // --------------------------------------------------------------------
        addr.near @sv0, cell_buf
        a0:32 = 0x2500
        a1 = sv0
        a2:32 = 9
        a3:32 = 20
        invoke font.font_rasterize_procedural
        if r0:32 ~= 1 then
            goto .fail
        end
        t0:32 = mem8[sv0 + 10 * 9 + 0]
        if t0:32 ~= 255 then
            goto .fail
        end
        t0:32 = mem8[sv0 + 10 * 9 + 8]
        if t0:32 ~= 255 then
            goto .fail
        end
        t0:32 = mem8[sv0]
        if t0:32 ~= 0 then
            goto .fail
        end

        // --------------------------------------------------------------------
        // 7. Procedural '│' (0x2502) at 9x20: hits y=0 and y=19 at x=4
        // --------------------------------------------------------------------
        a0:32 = 0x2502
        a1 = sv0
        a2:32 = 9
        a3:32 = 20
        invoke font.font_rasterize_procedural
        if r0:32 ~= 1 then
            goto .fail
        end
        t0:32 = mem8[sv0 + 0 * 9 + 4]
        if t0:32 ~= 255 then
            goto .fail
        end
        t0:32 = mem8[sv0 + 19 * 9 + 4]
        if t0:32 ~= 255 then
            goto .fail
        end
        t0:32 = mem8[sv0 + 10 * 9 + 0]
        if t0:32 ~= 0 then
            goto .fail
        end

        // --------------------------------------------------------------------
        // 8. Procedural rounded corner '╭' (0x256D) at 9x20
        // --------------------------------------------------------------------
        a0:32 = 0x256D
        a1 = sv0
        a2:32 = 9
        a3:32 = 20
        invoke font.font_rasterize_procedural
        if r0:32 ~= 1 then
            goto .fail
        end
        t0:32 = mem8[sv0 + 10 * 9 + 8]
        if t0:32 ~= 255 then
            goto .fail
        end
        t0:32 = mem8[sv0 + 19 * 9 + 4]
        if t0:32 ~= 255 then
            goto .fail
        end
        t0:32 = mem8[sv0 + 10 * 9 + 4]
        if t0:32 == 0 then
            goto .fail
        end
        if t0:32 >=u 255 then
            goto .fail
        end

        // --------------------------------------------------------------------
        // 9. Procedural double corner '╔' (0x2554) at 9x20: seamless outer & inner joints
        // --------------------------------------------------------------------
        a0:32 = 0x2554
        a1 = sv0
        a2:32 = 9
        a3:32 = 20
        invoke font.font_rasterize_procedural
        if r0:32 ~= 1 then
            goto .fail
        end
        t0:32 = mem8[sv0 + 9 * 9 + 8]
        if t0:32 ~= 255 then
            goto .fail
        end
        t0:32 = mem8[sv0 + 11 * 9 + 8]
        if t0:32 ~= 255 then
            goto .fail
        end
        t0:32 = mem8[sv0 + 19 * 9 + 3]
        if t0:32 ~= 255 then
            goto .fail
        end
        t0:32 = mem8[sv0 + 19 * 9 + 5]
        if t0:32 ~= 255 then
            goto .fail
        end
        t0:32 = mem8[sv0 + 9 * 9 + 3]
        if t0:32 ~= 255 then
            goto .fail
        end

        // --------------------------------------------------------------------
        // 10. Procedural '█' (0x2588) at 9x20: every pixel == 255
        // --------------------------------------------------------------------
        a0:32 = 0x2588
        a1 = sv0
        a2:32 = 9
        a3:32 = 20
        invoke font.font_rasterize_procedural
        if r0:32 ~= 1 then
            goto .fail
        end
        a3 = 0
        repeat
            t0:32 = mem8[sv0 + a3]
            if t0:32 ~= 255 then
                goto .fail
            end
            a3 += 1
        until a3 == 180

        // --------------------------------------------------------------------
        // 11. Procedural '░' (0x2591) at 9x20: every pixel == 64
        // --------------------------------------------------------------------
        a0:32 = 0x2591
        a1 = sv0
        a2:32 = 9
        a3:32 = 20
        invoke font.font_rasterize_procedural
        if r0:32 ~= 1 then
            goto .fail
        end
        a3 = 0
        repeat
            t0:32 = mem8[sv0 + a3]
            if t0:32 ~= 64 then
                goto .fail
            end
            a3 += 1
        until a3 == 180

        // --------------------------------------------------------------------
        // 12. Procedural '▒' (0x2592)==128, '▓' (0x2593)==192, '▀' (0x2580), '▖' (0x2596)
        // --------------------------------------------------------------------
        a0:32 = 0x2592
        a1 = sv0
        a2:32 = 9
        a3:32 = 20
        invoke font.font_rasterize_procedural
        if r0:32 ~= 1 then
            goto .fail
        end
        t0:32 = mem8[sv0]
        if t0:32 ~= 128 then
            goto .fail
        end

        a0:32 = 0x2593
        a1 = sv0
        a2:32 = 9
        a3:32 = 20
        invoke font.font_rasterize_procedural
        if r0:32 ~= 1 then
            goto .fail
        end
        t0:32 = mem8[sv0]
        if t0:32 ~= 192 then
            goto .fail
        end

        a0:32 = 0x2580
        a1 = sv0
        a2:32 = 9
        a3:32 = 20
        invoke font.font_rasterize_procedural
        if r0:32 ~= 1 then
            goto .fail
        end
        t0:32 = mem8[sv0]
        if t0:32 ~= 255 then
            goto .fail
        end
        t0:32 = mem8[sv0 + 19 * 9 + 0]
        if t0:32 ~= 0 then
            goto .fail
        end

        a0:32 = 0x2596
        a1 = sv0
        a2:32 = 9
        a3:32 = 20
        invoke font.font_rasterize_procedural
        if r0:32 ~= 1 then
            goto .fail
        end
        t0:32 = mem8[sv0 + 19 * 9 + 0]
        if t0:32 ~= 255 then
            goto .fail
        end
        t0:32 = mem8[sv0 + 0 * 9 + 8]
        if t0:32 ~= 0 then
            goto .fail
        end

        // --------------------------------------------------------------------
        // 13. Procedural Braille 0x28FF (non-zero dots) and 0x2800 (all zeros)
        // --------------------------------------------------------------------
        a0:32 = 0x28FF
        a1 = sv0
        a2:32 = 9
        a3:32 = 20
        invoke font.font_rasterize_procedural
        if r0:32 ~= 1 then
            goto .fail
        end
        a3 = 0
        a2:32 = 0
        repeat
            t0:32 = mem8[sv0 + a3]
            if t0:32 ~= 0 then
                a2:32 += 1
            end
            a3 += 1
        until a3 == 180
        if a2:32 == 0 then
            goto .fail
        end
        if a2:32 >=s 180 then
            goto .fail
        end

        a0:32 = 0x2800
        a1 = sv0
        a2:32 = 9
        a3:32 = 20
        invoke font.font_rasterize_procedural
        if r0:32 ~= 1 then
            goto .fail
        end
        a3 = 0
        repeat
            t0:32 = mem8[sv0 + a3]
            if t0:32 ~= 0 then
                goto .fail
            end
            a3 += 1
        until a3 == 180

        // --------------------------------------------------------------------
        // 14. Scaled procedural '─' (0x2500) at 18x40 + unhandled 'A' returns 0
        // --------------------------------------------------------------------
        addr.near @sv1, cell_buf_big
        a0:32 = 0x2500
        a1 = sv1
        a2:32 = 18
        a3:32 = 40
        invoke font.font_rasterize_procedural
        if r0:32 ~= 1 then
            goto .fail
        end
        t0:32 = mem8[sv1 + 20 * 18 + 0]
        if t0:32 ~= 255 then
            goto .fail
        end
        t0:32 = mem8[sv1 + 20 * 18 + 17]
        if t0:32 ~= 255 then
            goto .fail
        end

        a0:32 = 'A'
        a1 = sv0
        a2:32 = 9
        a3:32 = 20
        invoke font.font_rasterize_procedural
        if r0:32 ~= 0 then
            goto .fail
        end

        // --------------------------------------------------------------------
        // 15. Prompt/UI/Powerline: all 27 new codepoints are procedural & non-empty
        // --------------------------------------------------------------------
        addr.near @sv4, prompt_cps
        sv2 = 0
        repeat
            a0:32 = mem32[sv4 + sv2 * 4]
            invoke font.font_is_procedural
            if r0:32 ~= 1 then
                goto .fail
            end

            // Rasterize at 9x20 and verify non-empty
            a0:32 = mem32[sv4 + sv2 * 4]
            a1 = sv0
            a2:32 = 9
            a3:32 = 20
            invoke font.font_rasterize_procedural
            if r0:32 ~= 1 then
                goto .fail
            end
            a3 = 0
            a2:32 = 0
            repeat
                t0:32 = mem8[sv0 + a3]
                a2:32 += t0:32
                a3 += 1
            until a3 == 180
            if a2:32 == 0 then
                goto .fail
            end

            // Rasterize at 18x40 and verify non-empty
            a0:32 = mem32[sv4 + sv2 * 4]
            a1 = sv1
            a2:32 = 18
            a3:32 = 40
            invoke font.font_rasterize_procedural
            if r0:32 ~= 1 then
                goto .fail
            end
            a3 = 0
            a2:32 = 0
            repeat
                t0:32 = mem8[sv1 + a3]
                a2:32 += t0:32
                a3 += 1
            until a3 == 720
            if a2:32 == 0 then
                goto .fail
            end

            sv2 += 1
        until sv2 == 27

        // Adjacent non-procedural codepoints must return 0
        a0:32 = 0xE0AF
        invoke font.font_is_procedural
        if r0:32 ~= 0 then
            goto .fail
        end
        a0:32 = 0xE0B4
        invoke font.font_is_procedural
        if r0:32 ~= 0 then
            goto .fail
        end
        a0:32 = 0x2770
        invoke font.font_is_procedural
        if r0:32 ~= 0 then
            goto .fail
        end

        // --------------------------------------------------------------------
        // 16. Prompt chevron '❯' (U+276F) at 9x20
        // --------------------------------------------------------------------
        a0:32 = 0x276F
        a1 = sv0
        a2:32 = 9
        a3:32 = 20
        invoke font.font_rasterize_procedural
        if r0:32 ~= 1 then
            goto .fail
        end
        t0:32 = mem8[sv0 + 5 * 9 + 1]
        if t0:32 ~= 255 then
            goto .fail
        end
        t0:32 = mem8[sv0 + 9 * 9 + 6]
        if t0:32 ~= 255 then
            goto .fail
        end
        t0:32 = mem8[sv0 + 5 * 9 + 7]
        if t0:32 ~= 0 then
            goto .fail
        end
        t0:32 = mem8[sv0 + 9 * 9 + 1]
        if t0:32 ~= 0 then
            goto .fail
        end

        // --------------------------------------------------------------------
        // 17. Right arrow '→' (U+2192) at 9x20
        // --------------------------------------------------------------------
        a0:32 = 0x2192
        a1 = sv0
        a2:32 = 9
        a3:32 = 20
        invoke font.font_rasterize_procedural
        if r0:32 ~= 1 then
            goto .fail
        end
        t0:32 = mem8[sv0 + 10 * 9 + 1]
        if t0:32 ~= 255 then
            goto .fail
        end
        t0:32 = mem8[sv0 + 10 * 9 + 4]
        if t0:32 ~= 255 then
            goto .fail
        end
        t0:32 = mem8[sv0 + 10 * 9 + 7]
        if t0:32 ~= 255 then
            goto .fail
        end
        t0:32 = mem8[sv0 + 9 * 9 + 6]
        if t0:32 ~= 255 then
            goto .fail
        end
        t0:32 = mem8[sv0 + 11 * 9 + 6]
        if t0:32 ~= 255 then
            goto .fail
        end
        t0:32 = mem8[sv0]
        if t0:32 ~= 0 then
            goto .fail
        end

        // --------------------------------------------------------------------
        // 18. Checkmark '✓' (U+2713) at 9x20
        // --------------------------------------------------------------------
        a0:32 = 0x2713
        a1 = sv0
        a2:32 = 9
        a3:32 = 20
        invoke font.font_rasterize_procedural
        if r0:32 ~= 1 then
            goto .fail
        end
        t0:32 = mem8[sv0 + 10 * 9 + 1]
        if t0:32 ~= 255 then
            goto .fail
        end
        t0:32 = mem8[sv0 + 15 * 9 + 3]
        if t0:32 ~= 255 then
            goto .fail
        end
        t0:32 = mem8[sv0 + 5 * 9 + 7]
        if t0:32 ~= 255 then
            goto .fail
        end
        t0:32 = mem8[sv0 + 5 * 9 + 1]
        if t0:32 ~= 0 then
            goto .fail
        end

        // --------------------------------------------------------------------
        // 19. Powerline right triangle U+E0B0 & left triangle U+E0B2 at 9x20
        // --------------------------------------------------------------------
        a0:32 = 0xE0B0
        a1 = sv0
        a2:32 = 9
        a3:32 = 20
        invoke font.font_rasterize_procedural
        if r0:32 ~= 1 then
            goto .fail
        end
        t0:32 = mem8[sv0 + 0 * 9 + 0]
        if t0:32 ~= 255 then
            goto .fail
        end
        t0:32 = mem8[sv0 + 0 * 9 + 8]
        if t0:32 ~= 0 then
            goto .fail
        end
        t0:32 = mem8[sv0 + 9 * 9 + 0]
        if t0:32 ~= 255 then
            goto .fail
        end
        t0:32 = mem8[sv0 + 9 * 9 + 8]
        if t0:32 ~= 255 then
            goto .fail
        end
        t0:32 = mem8[sv0 + 19 * 9 + 0]
        if t0:32 ~= 255 then
            goto .fail
        end
        t0:32 = mem8[sv0 + 19 * 9 + 8]
        if t0:32 ~= 0 then
            goto .fail
        end

        a0:32 = 0xE0B2
        a1 = sv0
        a2:32 = 9
        a3:32 = 20
        invoke font.font_rasterize_procedural
        if r0:32 ~= 1 then
            goto .fail
        end
        t0:32 = mem8[sv0 + 0 * 9 + 8]
        if t0:32 ~= 255 then
            goto .fail
        end
        t0:32 = mem8[sv0 + 0 * 9 + 0]
        if t0:32 ~= 0 then
            goto .fail
        end
        t0:32 = mem8[sv0 + 9 * 9 + 0]
        if t0:32 ~= 255 then
            goto .fail
        end
        t0:32 = mem8[sv0 + 9 * 9 + 8]
        if t0:32 ~= 255 then
            goto .fail
        end
        t0:32 = mem8[sv0 + 19 * 9 + 8]
        if t0:32 ~= 255 then
            goto .fail
        end
        t0:32 = mem8[sv0 + 19 * 9 + 0]
        if t0:32 ~= 0 then
            goto .fail
        end

        // --------------------------------------------------------------------
        // 20. font_ascii_glyph_atlas (NULL & unloaded -> embedded fallback; loaded -> custom)
        //     + font_synthesize_bold (space stays 0, 'A' bold ink > regular ink)
        // --------------------------------------------------------------------
        a0:32 = 'A'
        a1:32 = 0
        invoke font.font_ascii_glyph
        sv2 = r0                         // embedded regular 'A'

        // NULL atlas -> returns embedded regular 'A'
        a0:32 = 'A'
        a1:32 = 0
        a2 = 0
        invoke font.font_ascii_glyph_atlas
        if r0 ~= sv2 then
            goto .fail
        end

        // Unloaded atlas (loaded == 0) -> returns embedded regular 'A'
        addr.near @sv5, test_atlas
        movi @t0, abi.FontAtlas.loaded
        t1:32 = 0
        mem32[sv5 + t0] = t1:32
        a0:32 = 'A'
        a1:32 = 0
        a2 = sv5
        invoke font.font_ascii_glyph_atlas
        if r0 ~= sv2 then
            goto .fail
        end

        // Populate test_atlas.regular['A'] from embedded regular 'A', synthesize bold, mark loaded
        movi @t0, abi.FontAtlas.regular + ('A' - 0x20) * abi.FONT_GLYPH_BYTES
        a0 = sv5
        a0 += t0
        a1 = sv2
        a2:32 = abi.FONT_GLYPH_BYTES
        invoke linux.mem_copy

        a0 = sv5
        invoke font.font_synthesize_bold
        movi @t0, abi.FontAtlas.loaded
        t1:32 = 1
        mem32[sv5 + t0] = t1:32

        // Space in synthesized bold must remain all zeros
        a0:32 = ' '
        a1:32 = 1
        a2 = sv5
        invoke font.font_ascii_glyph_atlas
        sv0 = r0
        a3 = 0
        repeat
            t0:32 = mem8[sv0 + a3]
            if t0:32 ~= 0 then
                goto .fail
            end
            a3 += 1
        until a3 == abi.FONT_GLYPH_BYTES

        // Loaded regular & bold 'A' must point inside test_atlas and bold ink > regular ink
        a0:32 = 'A'
        a1:32 = 0
        a2 = sv5
        invoke font.font_ascii_glyph_atlas
        sv2 = r0
        movi @t0, abi.FontAtlas.regular + ('A' - 0x20) * abi.FONT_GLYPH_BYTES
        t0 += sv5
        if sv2 ~= t0 then
            goto .fail
        end

        a0:32 = 'A'
        a1:32 = 1
        a2 = sv5
        invoke font.font_ascii_glyph_atlas
        sv3 = r0
        movi @t0, abi.FontAtlas.bold + ('A' - 0x20) * abi.FONT_GLYPH_BYTES
        t0 += sv5
        if sv3 ~= t0 then
            goto .fail
        end

        a3 = 0
        a4:32 = 0
        a5:32 = 0
        repeat
            t0:32 = mem8[sv2 + a3]
            a4:32 += t0:32
            t0:32 = mem8[sv3 + a3]
            a5:32 += t0:32
            a3 += 1
        until a3 == abi.FONT_GLYPH_BYTES
        if a5:32 <=s a4:32 then
            goto .fail
        end

        // Print PASS and exit 0
        a0:32 = abi.STDOUT
        addr.near @a1, msg_pass
        addr.near @a2, msg_pass_end
        a2 -= a1
        invoke linux.sys_write_all

        a0:32 = 0
        invoke linux.sys_exit_group

    .fail:
        a0:32 = abi.STDERR
        addr.near @a1, msg_fail
        addr.near @a2, msg_fail_end
        a2 -= a1
        invoke linux.sys_write_all
        a0:32 = 1
        invoke linux.sys_exit_group
    end

emit linux.text
emit font.text

align 16
prompt_cps:
    dword 0x276F, 0x276E, 0x279C, 0x2192, 0x2190, 0x2191, 0x2193, 0x00BB, 0x00AB
    dword 0x2713, 0x2714, 0x2717, 0x2718, 0x2022, 0x25CF, 0x25C6, 0x25C7, 0x00B7
    dword 0x2026, 0x25B8, 0x25B6, 0x25BE, 0x25BC, 0xE0B0, 0xE0B1, 0xE0B2, 0xE0B3

align 16
msg_pass:     byte "PASS test_font (atlas + gamma + procedural box/block/braille/prompt/powerline)\n"
msg_pass_end:
msg_fail:     byte "FAIL test_font\n"
msg_fail_end:

align 0x1000
text_end:

region bss, address=text_end
cell_buf:     reserve u8[180], align=16
cell_buf_big: reserve u8[720], align=16
test_atlas:   reserve abi.FontAtlas, align=16
bss_end:      reserve u8[0], align=16
end
