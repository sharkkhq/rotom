// tests/test_sysfont.asm — Unit Tests for src/sysfont.asm (Linux System Monospace Discovery)
// Verifies XML parsing, normalized family matching, "builtin" override, missing path
// fallback, explicit font path loading, and live system monospace auto-discovery.
// Dual-architecture portable Kyogre assembly (aapcs64 + sysv_x64).

if_arch x86
    bits 64
end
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
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.ret0, abi.ret1, abi.t0, abi.t1, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, abi.lr, abi.syscall_clobbers, flags
    stack_max 1536
    noreturn
end

align 16
_start:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let a4 @ abi.arg4, a5 @ abi.arg5, r0 @ abi.ret0
        let t0 @ abi.t0, t1 @ abi.t1
        let s_envp @ abi.s0, s_atlas @ abi.s1, s_reg @ abi.s2
        let s_bold @ abi.s3, s_code @ abi.s4

        // Save envp from initial Linux stack: argc=[sp], argv=sp+8, envp=sp+16+argc*8
        if_arch aarch64
            ldr @t0, [sp]
            add @s_envp, sp, 16
        elseif_arch x86
            mov @t0, [rsp]
            lea @s_envp, [rsp + 16]
        end
        t0 <<= 3
        s_envp += t0

        addr.near @s_atlas, atlas

        // 1. Normalized substring matching ("Noto Sans Mono" matches "NotoSansMono[wght].ttf")
        addr.near @a0, str_file_noto
        addr.near @a1, str_fam_noto
        invoke sysfont._sf_norm_contains
        if r0:32 ~= 1 then
            s_code:32 = 1
            goto .fail_exit
        end

        addr.near @a0, str_file_noto
        addr.near @a1, str_fam_other
        invoke sysfont._sf_norm_contains
        if r0:32 ~= 0 then
            s_code:32 = 1
            goto .fail_exit
        end

        // 2. Fontconfig XML parsing (<match>/<edit> and <alias>/<prefer>)
        addr.near @a0, xml_sample_edit
        addr.near @a1, xml_sample_edit_end
        a1 -= a0
        addr.near @a2, fam_out
        a3:32 = 128
        invoke sysfont._sf_parse_fc_xml
        if r0:32 ~= 1 then
            s_code:32 = 2
            goto .fail_exit
        end
        addr.near @a0, fam_out
        addr.near @a1, str_fam_noto
        invoke linux.cstr_eq
        if r0:32 ~= 1 then
            s_code:32 = 2
            goto .fail_exit
        end

        addr.near @a0, xml_sample_alias
        addr.near @a1, xml_sample_alias_end
        a1 -= a0
        addr.near @a2, fam_out
        a3:32 = 128
        invoke sysfont._sf_parse_fc_xml
        if r0:32 ~= 1 then
            s_code:32 = 2
            goto .fail_exit
        end
        addr.near @a0, fam_out
        addr.near @a1, str_fam_redhat
        invoke linux.cstr_eq
        if r0:32 ~= 1 then
            s_code:32 = 2
            goto .fail_exit
        end

        // 3. "builtin" override keeps atlas.loaded == 0 and returns -1
        movi @t0, abi.FontAtlas.loaded
        t1:32 = 1
        mem32[s_atlas + t0] = t1:32
        a0 = s_atlas
        a1 = s_envp
        addr.near @a2, str_opt_builtin
        invoke sysfont.sysfont_discover_and_load
        if r0:32 >=s 0 then
            s_code:32 = 3
            goto .fail_exit
        end
        movi @t0, abi.FontAtlas.loaded
        r0:32 = mem32[s_atlas + t0]
        if r0:32 ~= 0 then
            s_code:32 = 3
            goto .fail_exit
        end

        // 4. Non-existent explicit font path fails cleanly with atlas.loaded == 0
        a0 = s_atlas
        a1 = s_envp
        addr.near @a2, str_opt_missing
        invoke sysfont.sysfont_discover_and_load
        if r0:32 >=s 0 then
            s_code:32 = 4
            goto .fail_exit
        end
        movi @t0, abi.FontAtlas.loaded
        r0:32 = mem32[s_atlas + t0]
        if r0:32 ~= 0 then
            s_code:32 = 4
            goto .fail_exit
        end

        // 5. Auto-discovery on this Linux host (finds configured system monospace font!)
        a0 = s_atlas
        a1 = s_envp
        a2 = 0
        invoke sysfont.sysfont_discover_and_load
        if r0:32 <s 0 then
            s_code:32 = 5
            goto .fail_exit
        end
        movi @t0, abi.FontAtlas.loaded
        r0:32 = mem32[s_atlas + t0]
        if r0:32 ~= 1 then
            s_code:32 = 5
            goto .fail_exit
        end

        // Verify loaded system font atlas renders crisp 'A' with bold ink > regular ink
        a0:32 = 'A'
        a1:32 = 0
        a2 = s_atlas
        invoke font.font_ascii_glyph_atlas
        s_reg = r0

        a0:32 = 'A'
        a1:32 = 1
        a2 = s_atlas
        invoke font.font_ascii_glyph_atlas
        s_bold = r0

        a3 = 0
        a4:32 = 0
        a5:32 = 0
        while a3:32 <u abi.FONT_GLYPH_BYTES do
            r0:32 = mem8[s_reg + a3]
            a4:32 += r0:32
            r0:32 = mem8[s_bold + a3]
            a5:32 += r0:32
            a3 += 1
        end
        if a4:32 == 0 then
            s_code:32 = 5
            goto .fail_exit
        end
        if a5:32 <=s a4:32 then
            s_code:32 = 5
            goto .fail_exit
        end

        // Print PASS and exit 0
        a0:32 = abi.STDOUT
        addr.near @a1, msg_pass
        addr.near @a2, msg_pass_end
        a2 -= a1
        invoke linux.sys_write_all
        a0:32 = 0
        invoke linux.sys_exit_group

    .fail_exit:
        a0:32 = abi.STDERR
        addr.near @a1, msg_fail
        addr.near @a2, msg_fail_end
        a2 -= a1
        invoke linux.sys_write_all
        a0:32 = s_code:32
        invoke linux.sys_exit_group
    end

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
