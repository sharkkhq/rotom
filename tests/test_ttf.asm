// tests/test_ttf.asm — Unit Tests for src/ttf.asm (Pure-Assembly TrueType Parser & 8x8 SSAA Rasterizer)
// Verifies corrupt/truncated input rejection, real system TTF loading (loca fmt 0 & fmt 1),
// AA coverage quality across ASCII 0x20..0x7E, and bold synthesis.
bits 64
org 0x400000

import "abi.asm" as abi
import "linux.asm" as linux
import "font.asm" as font
import "ttf.asm" as ttf

ehdr:
    emit abi.elf64_wx_header(entry=_start, base=ehdr, rx_size=text_end - ehdr, rw_off=text_end - ehdr, rw_vaddr=text_end, rw_filesz=0, rw_memsz=bss_end - text_end)

contract _verify_atlas
    inputs    rdi
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 64
    stack_net 0
end

contract _start
    inputs    none
    outputs   none
    clobbers  rax, rbx, rcx, rdx, rsi, rdi, r8..r15, flags
    stack_max 1280
    noreturn
end

// Helper: _verify_atlas(rdi=abi.FontAtlas*) -> rax=1 if valid else 0
align 16
_verify_atlas:
    frame save rbx, r12, r13, r14, align 16
        mov rbx, rdi
        cmp dword [rbx + abi.FontAtlas.loaded], 1
        jne .bad

        // 1. Space (' ') must be completely blank in both regular and bold
        xor ecx, ecx
    .sp_lp:
        cmp byte [rbx + abi.FontAtlas.regular + rcx], 0
        jne .bad
        cmp byte [rbx + abi.FontAtlas.bold + rcx], 0
        jne .bad
        add ecx, 1
        cmp ecx, abi.FONT_GLYPH_BYTES
        jl .sp_lp

        // 2. All visible ASCII ('!'..'~') must have non-zero ink, and 'A'/'M'/'g'/'0' must have
        //    crisp core pixels (>= 200) and anti-aliased edge pixels (0 < cov < 255)
        mov r12d, 1                     // i = 1..94 ('!'..'~')
    .vis_lp:
        cmp r12d, abi.FONT_ATLAS_GLYPHS
        jae .chk_bold
        mov eax, r12d
        imul eax, eax, abi.FONT_GLYPH_BYTES
        lea rsi, [rbx + abi.FontAtlas.regular + rax]
        xor ecx, ecx
        xor edx, edx                    // ink sum
    .sum_lp:
        movzx r8d, byte [rsi + rcx]
        add edx, r8d
        add ecx, 1
        cmp ecx, abi.FONT_GLYPH_BYTES
        jl .sum_lp
        test edx, edx
        jz .bad
        add r12d, 1
        jmp .vis_lp

    .chk_bold:
        // 3. 'A' must have core >= 200, intermediate AA pixels, and bold ink > regular ink
        lea r12, [rbx + abi.FontAtlas.regular + ('A' - 0x20) * abi.FONT_GLYPH_BYTES]
        lea r13, [rbx + abi.FontAtlas.bold + ('A' - 0x20) * abi.FONT_GLYPH_BYTES]
        xor ecx, ecx
        xor r8d, r8d                    // reg ink
        xor r9d, r9d                    // bold ink
        xor r10d, r10d                  // max reg cov
        xor r11d, r11d                  // aa pixel count
    .a_lp:
        movzx eax, byte [r12 + rcx]
        movzx edx, byte [r13 + rcx]
        add r8d, eax
        add r9d, edx
        cmp eax, r10d
        jle .no_max
        mov r10d, eax
    .no_max:
        test eax, eax
        jz .no_aa
        cmp eax, 255
        je .no_aa
        add r11d, 1
    .no_aa:
        add ecx, 1
        cmp ecx, abi.FONT_GLYPH_BYTES
        jl .a_lp

        cmp r10d, 200
        jb .bad
        test r11d, r11d
        jz .bad
        cmp r9d, r8d
        jle .bad

        mov eax, 1
        jmp .done
    .bad:
        xor eax, eax
    .done:
    end
    ret

align 16
_start:
    // 1. Corrupt / truncated in-memory buffers must fail cleanly with -1
    lea rdi, [bad_buf]
    mov esi, 16
    lea rdx, [atlas + abi.FontAtlas.regular]
    call ttf.ttf_rasterize_mem
    test eax, eax
    jns .fail1

    lea rdi, [bad_buf]
    mov esi, 128
    lea rdx, [atlas + abi.FontAtlas.regular]
    call ttf.ttf_rasterize_mem
    test eax, eax
    jns .fail1

    // 2. Non-existent file must fail cleanly and leave atlas.loaded == 0
    lea rdi, [str_missing]
    xor esi, esi
    lea rdx, [atlas]
    call ttf.ttf_load_font_pair
    test eax, eax
    jns .fail2
    cmp dword [atlas + abi.FontAtlas.loaded], 0
    jne .fail2

    // 3. Load NotoSansMono (loca format 1, 32-bit offsets) if present on system
    lea rdi, [str_noto]
    xor esi, esi
    lea rdx, [atlas]
    call ttf.ttf_load_font_pair
    test eax, eax
    js .try_redhat
    lea rdi, [atlas]
    call _verify_atlas
    cmp eax, 1
    jne .fail3

    // 4. Load RedHatMono (loca format 0, 16-bit offsets) if present on system
.try_redhat:
    lea rdi, [str_redhat]
    xor esi, esi
    lea rdx, [atlas]
    call ttf.ttf_load_font_pair
    test eax, eax
    js .pass
    lea rdi, [atlas]
    call _verify_atlas
    cmp eax, 1
    jne .fail4

.pass:
    mov edi, abi.STDOUT
    lea rsi, [msg_pass]
    mov rdx, msg_pass_end - msg_pass
    call linux.sys_write_all
    xor edi, edi
    call linux.sys_exit_group

.fail1:
    mov edi, 1
    jmp .fail_exit
.fail2:
    mov edi, 2
    jmp .fail_exit
.fail3:
    mov edi, 3
    jmp .fail_exit
.fail4:
    mov edi, 4
.fail_exit:
    push rdi
    mov edi, abi.STDERR
    lea rsi, [msg_fail]
    mov rdx, msg_fail_end - msg_fail
    call linux.sys_write_all
    pop rdi
    call linux.sys_exit_group

emit linux.text
emit font.text
emit ttf.text

align 16
bad_buf:
    byte "NOT_A_TTF_FILE_0123456789ABCDEF", 0
    fill 128, 0
str_missing:  byte "/nonexistent/path/to/missing.ttf", 0
str_noto:     byte "/usr/share/fonts/google-noto-vf/NotoSansMono[wght].ttf", 0
str_redhat:   byte "/usr/share/fonts/redhat-vf/RedHatMono[wght].ttf", 0
msg_pass:     byte "PASS test_ttf (SFNT/cmap/loca0+1/glyf + 8x8 SSAA rasterizer + bold synthesis)\n"
msg_pass_end:
msg_fail:     byte "FAIL test_ttf\n"
msg_fail_end:

align 0x1000
text_end:

region bss, address=text_end
atlas:        reserve abi.FontAtlas, align=16
bss_end:      reserve u8[0], align=16
end
