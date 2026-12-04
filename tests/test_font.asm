// tests/test_font.asm — Unit Tests for src/font.asm
// Tests JetBrains Mono 9x18 Regular/Bold atlas, fallback glyph, gamma LUT,
// procedural range detection, and pixel-perfect Box Drawing / Block Elements / Braille rasterizer.
bits 64
org 0x400000

import "abi.asm" as abi
import "linux.asm" as linux
import "font.asm" as font

ehdr:
    emit abi.elf64_wx_header(entry=_start, base=ehdr, rx_size=text_end - ehdr, rw_off=text_end - ehdr, rw_vaddr=text_end, rw_filesz=0, rw_memsz=bss_end - text_end)

contract _start
    inputs    none
    outputs   none
    clobbers  rax, rbx, rcx, rdx, rsi, rdi, r8..r11, r12, r13, r14, r15, flags
    stack_max 128
    noreturn
end

align 16
_start:
    // ------------------------------------------------------------------------
    // 1. font_ascii_glyph(' ', 0) must be all zeros (162 bytes)
    // ------------------------------------------------------------------------
    mov edi, ' '
    xor esi, esi
    call font.font_ascii_glyph
    mov rbx, rax
    xor ecx, ecx
    xor edx, edx
.sp_lp:
    movzx eax, byte [rbx + rcx]
    add edx, eax
    add ecx, 1
    cmp ecx, 162
    jl .sp_lp
    test edx, edx
    jnz .fail

    // ------------------------------------------------------------------------
    // 2. font_ascii_glyph('A', 0) vs ('A', 1): non-zero, differ, Bold ink > Regular ink
    // ------------------------------------------------------------------------
    mov edi, 'A'
    xor esi, esi
    call font.font_ascii_glyph
    mov r12, rax                // r12 = Regular 'A'

    mov edi, 'A'
    mov esi, 1
    call font.font_ascii_glyph
    mov r13, rax                // r13 = Bold 'A'

    xor ecx, ecx
    xor r8d, r8d                // r8d = Regular ink sum
    xor r9d, r9d                // r9d = Bold ink sum
    xor r10d, r10d              // r10d = diff count
.a_lp:
    movzx eax, byte [r12 + rcx]
    movzx edx, byte [r13 + rcx]
    add r8d, eax
    add r9d, edx
    cmp eax, edx
    je .a_same
    add r10d, 1
.a_same:
    add ecx, 1
    cmp ecx, 162
    jl .a_lp

    test r8d, r8d
    jz .fail
    test r9d, r9d
    jz .fail
    test r10d, r10d
    jz .fail
    cmp r9d, r8d                // Bold ink must exceed Regular ink
    jle .fail

    // ------------------------------------------------------------------------
    // 3. font_ascii_glyph(0xFFFF, 0) returns non-empty fallback glyph
    // ------------------------------------------------------------------------
    mov edi, 0xFFFF
    xor esi, esi
    call font.font_ascii_glyph
    mov r12, rax

    mov edi, 0x001F
    mov esi, 1
    call font.font_ascii_glyph
    cmp rax, r12                // both out-of-range codepoints return same fallback
    jne .fail

    xor ecx, ecx
    xor edx, edx
.fb_lp:
    movzx eax, byte [r12 + rcx]
    add edx, eax
    add ecx, 1
    cmp ecx, 162
    jl .fb_lp
    test edx, edx
    jz .fail

    // ------------------------------------------------------------------------
    // 4. font_gamma_apply(0)==0, (255)==255, (128)>128, (0x1FF)==255
    // ------------------------------------------------------------------------
    xor edi, edi
    call font.font_gamma_apply
    test eax, eax
    jnz .fail

    mov edi, 255
    call font.font_gamma_apply
    cmp eax, 255
    jne .fail

    mov edi, 128
    call font.font_gamma_apply
    cmp eax, 128
    jle .fail
    cmp eax, 255
    jge .fail

    mov edi, 0x1FF
    call font.font_gamma_apply
    cmp eax, 255
    jne .fail

    // ------------------------------------------------------------------------
    // 5. font_is_procedural range checks
    // ------------------------------------------------------------------------
    mov edi, 0x2500
    call font.font_is_procedural
    cmp eax, 1
    jne .fail

    mov edi, 0x2588
    call font.font_is_procedural
    cmp eax, 1
    jne .fail

    mov edi, 0x259F
    call font.font_is_procedural
    cmp eax, 1
    jne .fail

    mov edi, 0x2800
    call font.font_is_procedural
    cmp eax, 1
    jne .fail

    mov edi, 0x28FF
    call font.font_is_procedural
    cmp eax, 1
    jne .fail

    mov edi, 'A'
    call font.font_is_procedural
    test eax, eax
    jnz .fail

    mov edi, 0x24FF
    call font.font_is_procedural
    test eax, eax
    jnz .fail

    mov edi, 0x25A0
    call font.font_is_procedural
    test eax, eax
    jnz .fail

    mov edi, 0x2900
    call font.font_is_procedural
    test eax, eax
    jnz .fail

    // ------------------------------------------------------------------------
    // 6. Procedural '─' (0x2500) at 9x20: hits x=0 and x=8 at y=10
    // ------------------------------------------------------------------------
    mov edi, 0x2500
    lea rsi, [cell_buf]
    mov edx, 9
    mov ecx, 20
    call font.font_rasterize_procedural
    cmp eax, 1
    jne .fail
    cmp byte [cell_buf + 10 * 9 + 0], 255
    jne .fail
    cmp byte [cell_buf + 10 * 9 + 8], 255
    jne .fail
    cmp byte [cell_buf + 0], 0
    jne .fail

    // ------------------------------------------------------------------------
    // 7. Procedural '│' (0x2502) at 9x20: hits y=0 and y=19 at x=4
    // ------------------------------------------------------------------------
    mov edi, 0x2502
    lea rsi, [cell_buf]
    mov edx, 9
    mov ecx, 20
    call font.font_rasterize_procedural
    cmp eax, 1
    jne .fail
    cmp byte [cell_buf + 0 * 9 + 4], 255
    jne .fail
    cmp byte [cell_buf + 19 * 9 + 4], 255
    jne .fail
    cmp byte [cell_buf + 10 * 9 + 0], 0
    jne .fail

    // ------------------------------------------------------------------------
    // 8. Procedural rounded corner '╭' (0x256D) at 9x20
    // ------------------------------------------------------------------------
    mov edi, 0x256D
    lea rsi, [cell_buf]
    mov edx, 9
    mov ecx, 20
    call font.font_rasterize_procedural
    cmp eax, 1
    jne .fail
    cmp byte [cell_buf + 10 * 9 + 8], 255       // right edge
    jne .fail
    cmp byte [cell_buf + 19 * 9 + 4], 255       // bottom edge
    jne .fail
    movzx eax, byte [cell_buf + 10 * 9 + 4]     // AA corner pixel
    test eax, eax
    jz .fail
    cmp eax, 255
    jae .fail

    // ------------------------------------------------------------------------
    // 9. Procedural double corner '╔' (0x2554) at 9x20: seamless outer & inner joints
    // ------------------------------------------------------------------------
    mov edi, 0x2554
    lea rsi, [cell_buf]
    mov edx, 9
    mov ecx, 20
    call font.font_rasterize_procedural
    cmp eax, 1
    jne .fail
    cmp byte [cell_buf + 9 * 9 + 8], 255        // upper right edge
    jne .fail
    cmp byte [cell_buf + 11 * 9 + 8], 255       // lower right edge
    jne .fail
    cmp byte [cell_buf + 19 * 9 + 3], 255       // left bottom edge
    jne .fail
    cmp byte [cell_buf + 19 * 9 + 5], 255       // right bottom edge
    jne .fail
    cmp byte [cell_buf + 9 * 9 + 3], 255        // outer corner pixel
    jne .fail

    // ------------------------------------------------------------------------
    // 10. Procedural '█' (0x2588) at 9x20: every pixel == 255
    // ------------------------------------------------------------------------
    mov edi, 0x2588
    lea rsi, [cell_buf]
    mov edx, 9
    mov ecx, 20
    call font.font_rasterize_procedural
    cmp eax, 1
    jne .fail
    lea rbx, [cell_buf]
    xor ecx, ecx
.full_lp:
    cmp byte [rbx + rcx], 255
    jne .fail
    add ecx, 1
    cmp ecx, 180
    jl .full_lp

    // ------------------------------------------------------------------------
    // 11. Procedural '░' (0x2591) at 9x20: every pixel == 64
    // ------------------------------------------------------------------------
    mov edi, 0x2591
    lea rsi, [cell_buf]
    mov edx, 9
    mov ecx, 20
    call font.font_rasterize_procedural
    cmp eax, 1
    jne .fail
    lea rbx, [cell_buf]
    xor ecx, ecx
.shd_lp:
    cmp byte [rbx + rcx], 64
    jne .fail
    add ecx, 1
    cmp ecx, 180
    jl .shd_lp

    // ------------------------------------------------------------------------
    // 12. Procedural '▒' (0x2592) == 128, '▓' (0x2593) == 192, '▀' (0x2580), '▖' (0x2596)
    // ------------------------------------------------------------------------
    mov edi, 0x2592
    lea rsi, [cell_buf]
    mov edx, 9
    mov ecx, 20
    call font.font_rasterize_procedural
    cmp eax, 1
    jne .fail
    cmp byte [cell_buf], 128
    jne .fail

    mov edi, 0x2593
    lea rsi, [cell_buf]
    mov edx, 9
    mov ecx, 20
    call font.font_rasterize_procedural
    cmp eax, 1
    jne .fail
    cmp byte [cell_buf], 192
    jne .fail

    mov edi, 0x2580
    lea rsi, [cell_buf]
    mov edx, 9
    mov ecx, 20
    call font.font_rasterize_procedural
    cmp eax, 1
    jne .fail
    cmp byte [cell_buf + 0], 255
    jne .fail
    cmp byte [cell_buf + 19 * 9 + 0], 0
    jne .fail

    mov edi, 0x2596
    lea rsi, [cell_buf]
    mov edx, 9
    mov ecx, 20
    call font.font_rasterize_procedural
    cmp eax, 1
    jne .fail
    cmp byte [cell_buf + 19 * 9 + 0], 255       // lower-left
    jne .fail
    cmp byte [cell_buf + 0 * 9 + 8], 0          // upper-right
    jne .fail

    // ------------------------------------------------------------------------
    // 13. Procedural Braille 0x28FF (non-zero dots) and 0x2800 (all zeros)
    // ------------------------------------------------------------------------
    mov edi, 0x28FF
    lea rsi, [cell_buf]
    mov edx, 9
    mov ecx, 20
    call font.font_rasterize_procedural
    cmp eax, 1
    jne .fail
    lea rbx, [cell_buf]
    xor ecx, ecx
    xor edx, edx
.br1_lp:
    movzx eax, byte [rbx + rcx]
    test eax, eax
    jz .br1_skip
    add edx, 1
.br1_skip:
    add ecx, 1
    cmp ecx, 180
    jl .br1_lp
    test edx, edx
    jz .fail
    cmp edx, 180                // must have gaps between dots
    jge .fail

    mov edi, 0x2800
    lea rsi, [cell_buf]
    mov edx, 9
    mov ecx, 20
    call font.font_rasterize_procedural
    cmp eax, 1
    jne .fail
    lea rbx, [cell_buf]
    xor ecx, ecx
.br0_lp:
    cmp byte [rbx + rcx], 0
    jne .fail
    add ecx, 1
    cmp ecx, 180
    jl .br0_lp

    // ------------------------------------------------------------------------
    // 14. Scaled procedural '─' (0x2500) at 18x40 + unhandled 'A' returns 0
    // ------------------------------------------------------------------------
    mov edi, 0x2500
    lea rsi, [cell_buf_big]
    mov edx, 18
    mov ecx, 40
    call font.font_rasterize_procedural
    cmp eax, 1
    jne .fail
    cmp byte [cell_buf_big + 20 * 18 + 0], 255
    jne .fail
    cmp byte [cell_buf_big + 20 * 18 + 17], 255
    jne .fail

    mov edi, 'A'
    lea rsi, [cell_buf]
    mov edx, 9
    mov ecx, 20
    call font.font_rasterize_procedural
    test eax, eax
    jnz .fail

    // ------------------------------------------------------------------------
    // 15. Prompt/UI/Powerline: all 27 new codepoints are procedural & non-empty
    // ------------------------------------------------------------------------
    xor r12d, r12d
.prompt_lp:
    cmp r12d, 27
    jge .prompt_neg
    lea rbx, [prompt_cps]
    mov edi, dword [rbx + r12 * 4]
    call font.font_is_procedural
    cmp eax, 1
    jne .fail

    // Rasterize at 9x20 and verify non-empty
    lea rbx, [prompt_cps]
    mov edi, dword [rbx + r12 * 4]
    lea rsi, [cell_buf]
    mov edx, 9
    mov ecx, 20
    call font.font_rasterize_procedural
    cmp eax, 1
    jne .fail
    lea rbx, [cell_buf]
    xor ecx, ecx
    xor edx, edx
.p9_sum:
    movzx eax, byte [rbx + rcx]
    add edx, eax
    add ecx, 1
    cmp ecx, 180
    jl .p9_sum
    test edx, edx
    jz .fail

    // Rasterize at 18x40 and verify non-empty
    lea rbx, [prompt_cps]
    mov edi, dword [rbx + r12 * 4]
    lea rsi, [cell_buf_big]
    mov edx, 18
    mov ecx, 40
    call font.font_rasterize_procedural
    cmp eax, 1
    jne .fail
    lea rbx, [cell_buf_big]
    xor ecx, ecx
    xor edx, edx
.p18_sum:
    movzx eax, byte [rbx + rcx]
    add edx, eax
    add ecx, 1
    cmp ecx, 720
    jl .p18_sum
    test edx, edx
    jz .fail

    add r12d, 1
    jmp .prompt_lp

.prompt_neg:
    // Adjacent non-procedural codepoints must return 0
    mov edi, 0xE0AF
    call font.font_is_procedural
    test eax, eax
    jnz .fail
    mov edi, 0xE0B4
    call font.font_is_procedural
    test eax, eax
    jnz .fail
    mov edi, 0x2770
    call font.font_is_procedural
    test eax, eax
    jnz .fail

    // ------------------------------------------------------------------------
    // 16. Prompt chevron '❯' (U+276F) at 9x20
    // ------------------------------------------------------------------------
    mov edi, 0x276F
    lea rsi, [cell_buf]
    mov edx, 9
    mov ecx, 20
    call font.font_rasterize_procedural
    cmp eax, 1
    jne .fail
    cmp byte [cell_buf + 5 * 9 + 1], 255        // top-left arm
    jne .fail
    cmp byte [cell_buf + 9 * 9 + 6], 255        // right tip at mid-height
    jne .fail
    cmp byte [cell_buf + 5 * 9 + 7], 0          // top-right empty
    jne .fail
    cmp byte [cell_buf + 9 * 9 + 1], 0          // left-mid hollow
    jne .fail

    // ------------------------------------------------------------------------
    // 17. Right arrow '→' (U+2192) at 9x20
    // ------------------------------------------------------------------------
    mov edi, 0x2192
    lea rsi, [cell_buf]
    mov edx, 9
    mov ecx, 20
    call font.font_rasterize_procedural
    cmp eax, 1
    jne .fail
    cmp byte [cell_buf + 10 * 9 + 1], 255       // shaft left
    jne .fail
    cmp byte [cell_buf + 10 * 9 + 4], 255       // shaft center
    jne .fail
    cmp byte [cell_buf + 10 * 9 + 7], 255       // shaft tip
    jne .fail
    cmp byte [cell_buf + 9 * 9 + 6], 255        // upper arrowhead wing
    jne .fail
    cmp byte [cell_buf + 11 * 9 + 6], 255       // lower arrowhead wing
    jne .fail
    cmp byte [cell_buf + 0], 0                  // top-left empty
    jne .fail

    // ------------------------------------------------------------------------
    // 18. Checkmark '✓' (U+2713) at 9x20
    // ------------------------------------------------------------------------
    mov edi, 0x2713
    lea rsi, [cell_buf]
    mov edx, 9
    mov ecx, 20
    call font.font_rasterize_procedural
    cmp eax, 1
    jne .fail
    cmp byte [cell_buf + 10 * 9 + 1], 255       // left-mid start
    jne .fail
    cmp byte [cell_buf + 15 * 9 + 3], 255       // bottom vertex
    jne .fail
    cmp byte [cell_buf + 5 * 9 + 7], 255        // top-right tip
    jne .fail
    cmp byte [cell_buf + 5 * 9 + 1], 0          // top-left empty
    jne .fail

    // ------------------------------------------------------------------------
    // 19. Powerline right triangle U+E0B0 & left triangle U+E0B2 at 9x20
    // ------------------------------------------------------------------------
    mov edi, 0xE0B0
    lea rsi, [cell_buf]
    mov edx, 9
    mov ecx, 20
    call font.font_rasterize_procedural
    cmp eax, 1
    jne .fail
    cmp byte [cell_buf + 0 * 9 + 0], 255        // top-left filled
    jne .fail
    cmp byte [cell_buf + 0 * 9 + 8], 0          // top-right empty
    jne .fail
    cmp byte [cell_buf + 9 * 9 + 0], 255        // mid-left filled
    jne .fail
    cmp byte [cell_buf + 9 * 9 + 8], 255        // mid-right tip reaches cell_w-1
    jne .fail
    cmp byte [cell_buf + 19 * 9 + 0], 255       // bottom-left filled
    jne .fail
    cmp byte [cell_buf + 19 * 9 + 8], 0         // bottom-right empty
    jne .fail

    mov edi, 0xE0B2
    lea rsi, [cell_buf]
    mov edx, 9
    mov ecx, 20
    call font.font_rasterize_procedural
    cmp eax, 1
    jne .fail
    cmp byte [cell_buf + 0 * 9 + 8], 255        // top-right filled
    jne .fail
    cmp byte [cell_buf + 0 * 9 + 0], 0          // top-left empty
    jne .fail
    cmp byte [cell_buf + 9 * 9 + 0], 255        // mid-left tip reaches 0
    jne .fail
    cmp byte [cell_buf + 9 * 9 + 8], 255        // mid-right filled
    jne .fail
    cmp byte [cell_buf + 19 * 9 + 8], 255       // bottom-right filled
    jne .fail
    cmp byte [cell_buf + 19 * 9 + 0], 0         // bottom-left empty
    jne .fail

    // ------------------------------------------------------------------------
    // 20. font_ascii_glyph_atlas (NULL & unloaded -> embedded fallback; loaded -> custom)
    //     + font_synthesize_bold (space stays 0, 'A' bold ink > regular ink)
    // ------------------------------------------------------------------------
    mov edi, 'A'
    xor esi, esi
    call font.font_ascii_glyph
    mov r12, rax                                // embedded regular 'A'

    // NULL atlas -> returns embedded regular 'A'
    mov edi, 'A'
    xor esi, esi
    xor edx, edx
    call font.font_ascii_glyph_atlas
    cmp rax, r12
    jne .fail

    // Unloaded atlas (loaded == 0) -> returns embedded regular 'A'
    mov dword [test_atlas + abi.FontAtlas.loaded], 0
    mov edi, 'A'
    xor esi, esi
    lea rdx, [test_atlas]
    call font.font_ascii_glyph_atlas
    cmp rax, r12
    jne .fail

    // Populate test_atlas.regular['A'] from embedded regular 'A', synthesize bold, mark loaded
    lea rdi, [test_atlas + abi.FontAtlas.regular + ('A' - 0x20) * abi.FONT_GLYPH_BYTES]
    mov rsi, r12
    mov edx, abi.FONT_GLYPH_BYTES
    call linux.mem_copy

    lea rdi, [test_atlas]
    call font.font_synthesize_bold
    mov dword [test_atlas + abi.FontAtlas.loaded], 1

    // Space in synthesized bold must remain all zeros
    mov edi, ' '
    mov esi, 1
    lea rdx, [test_atlas]
    call font.font_ascii_glyph_atlas
    mov rbx, rax
    xor ecx, ecx
.sb_sp:
    cmp byte [rbx + rcx], 0
    jne .fail
    add ecx, 1
    cmp ecx, abi.FONT_GLYPH_BYTES
    jl .sb_sp

    // Loaded regular & bold 'A' must point inside test_atlas and bold ink > regular ink
    mov edi, 'A'
    xor esi, esi
    lea rdx, [test_atlas]
    call font.font_ascii_glyph_atlas
    mov r12, rax
    lea rcx, [test_atlas + abi.FontAtlas.regular + ('A' - 0x20) * abi.FONT_GLYPH_BYTES]
    cmp r12, rcx
    jne .fail

    mov edi, 'A'
    mov esi, 1
    lea rdx, [test_atlas]
    call font.font_ascii_glyph_atlas
    mov r13, rax
    lea rcx, [test_atlas + abi.FontAtlas.bold + ('A' - 0x20) * abi.FONT_GLYPH_BYTES]
    cmp r13, rcx
    jne .fail

    xor ecx, ecx
    xor r8d, r8d
    xor r9d, r9d
.sb_ink:
    movzx eax, byte [r12 + rcx]
    add r8d, eax
    movzx eax, byte [r13 + rcx]
    add r9d, eax
    add ecx, 1
    cmp ecx, abi.FONT_GLYPH_BYTES
    jl .sb_ink
    cmp r9d, r8d
    jle .fail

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
