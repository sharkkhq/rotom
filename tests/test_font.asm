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
msg_pass:     byte "PASS test_font (atlas + gamma + procedural box/block/braille)\n"
msg_pass_end:
msg_fail:     byte "FAIL test_font\n"
msg_fail_end:

align 0x1000
text_end:

region bss, address=text_end
cell_buf:     reserve u8[180], align=16
cell_buf_big: reserve u8[720], align=16
bss_end:      reserve u8[0], align=16
end
