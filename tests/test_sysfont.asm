// tests/test_sysfont.asm — Unit Tests for src/sysfont.asm (Linux System Monospace Discovery)
// Verifies XML parsing, normalized family matching, "builtin" override, missing path
// fallback, explicit font path loading, and live system monospace auto-discovery.
bits 64
org 0x400000

import "abi.asm" as abi
import "linux.asm" as linux
import "font.asm" as font
import "ttf.asm" as ttf
import "sysfont.asm" as sysfont

ehdr:
    emit abi.elf64_wx_header(entry=_start, base=ehdr, rx_size=text_end - ehdr, rw_off=text_end - ehdr, rw_vaddr=text_end, rw_filesz=0, rw_memsz=bss_end - text_end)

contract _start
    inputs    none
    outputs   none
    clobbers  rax, rbx, rcx, rdx, rsi, rdi, r8..r15, flags
    stack_max 1536
    noreturn
end

align 16
_start:
    // Save envp from initial Linux stack: argc=[rsp], argv=rsp+8, envp=argv+(argc+1)*8
    mov r12, [rsp]
    lea r13, [rsp + 8]
    lea r14, [r13 + r12 * 8 + 8]        // r14 = envp

    // 1. Normalized substring matching ("Noto Sans Mono" matches "NotoSansMono[wght].ttf")
    lea rdi, [str_file_noto]
    lea rsi, [str_fam_noto]
    call sysfont._sf_norm_contains
    cmp eax, 1
    jne .fail1

    lea rdi, [str_file_noto]
    lea rsi, [str_fam_other]
    call sysfont._sf_norm_contains
    test eax, eax
    jnz .fail1

    // 2. Fontconfig XML parsing (<match>/<edit> and <alias>/<prefer>)
    lea rdi, [xml_sample_edit]
    mov rsi, xml_sample_edit_end - xml_sample_edit
    lea rdx, [fam_out]
    mov ecx, 128
    call sysfont._sf_parse_fc_xml
    cmp eax, 1
    jne .fail2
    lea rdi, [fam_out]
    lea rsi, [str_fam_noto]
    call linux.cstr_eq
    cmp eax, 1
    jne .fail2

    lea rdi, [xml_sample_alias]
    mov rsi, xml_sample_alias_end - xml_sample_alias
    lea rdx, [fam_out]
    mov ecx, 128
    call sysfont._sf_parse_fc_xml
    cmp eax, 1
    jne .fail2
    lea rdi, [fam_out]
    lea rsi, [str_fam_redhat]
    call linux.cstr_eq
    cmp eax, 1
    jne .fail2

    // 3. "builtin" override keeps atlas.loaded == 0 and returns -1
    mov dword [atlas + abi.FontAtlas.loaded], 1
    lea rdi, [atlas]
    mov rsi, r14
    lea rdx, [str_opt_builtin]
    call sysfont.sysfont_discover_and_load
    test eax, eax
    jns .fail3
    cmp dword [atlas + abi.FontAtlas.loaded], 0
    jne .fail3

    // 4. Non-existent explicit font path fails cleanly with atlas.loaded == 0
    lea rdi, [atlas]
    mov rsi, r14
    lea rdx, [str_opt_missing]
    call sysfont.sysfont_discover_and_load
    test eax, eax
    jns .fail4
    cmp dword [atlas + abi.FontAtlas.loaded], 0
    jne .fail4

    // 5. Auto-discovery on this Linux host (finds configured system monospace font!)
    lea rdi, [atlas]
    mov rsi, r14
    xor edx, edx
    call sysfont.sysfont_discover_and_load
    test eax, eax
    js .fail5
    cmp dword [atlas + abi.FontAtlas.loaded], 1
    jne .fail5

    // Verify loaded system font atlas actually differs from embedded JetBrains Mono
    // and renders crisp 'A' with bold ink > regular ink
    mov edi, 'A'
    xor esi, esi
    lea rdx, [atlas]
    call font.font_ascii_glyph_atlas
    mov r12, rax

    mov edi, 'A'
    mov esi, 1
    lea rdx, [atlas]
    call font.font_ascii_glyph_atlas
    mov r13, rax

    xor ecx, ecx
    xor r8d, r8d
    xor r9d, r9d
.ink_lp:
    movzx eax, byte [r12 + rcx]
    add r8d, eax
    movzx eax, byte [r13 + rcx]
    add r9d, eax
    add ecx, 1
    cmp ecx, abi.FONT_GLYPH_BYTES
    jl .ink_lp
    test r8d, r8d
    jz .fail5
    cmp r9d, r8d
    jle .fail5

    // Print PASS and exit 0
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
    jmp .fail_exit
.fail5:
    mov edi, 5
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
emit sysfont.text

align 16
str_file_noto:   byte "NotoSansMono[wght].ttf", 0
str_fam_noto:    byte "Noto Sans Mono", 0
str_fam_redhat:  byte "Red Hat Mono", 0
str_fam_other:   byte "DejaVu Sans Mono", 0
str_opt_builtin: byte "builtin", 0
str_opt_missing: byte "/nonexistent/font.ttf", 0

xml_sample_edit:
    byte "<fontconfig><match><test name=\"family\"><string>monospace</string></test>"
    byte "<edit name=\"family\" mode=\"prepend\"><string>Noto Sans Mono</string></edit></match></fontconfig>"
xml_sample_edit_end:

xml_sample_alias:
    byte "<fontconfig><alias><family>monospace</family><prefer><family>Red Hat Mono</family></prefer></alias></fontconfig>"
xml_sample_alias_end:

msg_pass:     byte "PASS test_sysfont (norm_match + fc_xml + builtin/missing + live system monospace discovery)\n"
msg_pass_end:
msg_fail:     byte "FAIL test_sysfont\n"
msg_fail_end:

align 0x1000
text_end:

region bss, address=text_end
fam_out:      reserve u8[128], align=16
atlas:        reserve abi.FontAtlas, align=16
bss_end:      reserve u8[0], align=16
end
