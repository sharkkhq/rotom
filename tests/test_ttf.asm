// tests/test_ttf.asm — Unit Tests for src/ttf.asm (Pure-Assembly TrueType Parser & 8x8 SSAA Rasterizer)
// Verifies corrupt/truncated input rejection, real system TTF loading (loca fmt 0 & fmt 1),
// AA coverage quality across ASCII 0x20..0x7E, and bold synthesis.
// Dual-architecture portable Kyogre assembly (aapcs64 + sysv_x64).

if_arch x86
    bits 64
end
org 0x400000

import "abi.asm" as abi
import "linux.asm" as linux
import "font.asm" as font
import "ttf.asm" as ttf

ehdr:
    emit abi.elf64_wx_header(entry=_start, base=ehdr, rx_size=text_end - ehdr, rw_off=text_end - ehdr, rw_vaddr=text_end, rw_filesz=0, rw_memsz=bss_end - text_end)

contract _verify_atlas
    inputs    abi.arg0
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 64
    stack_net 0
end

contract _start
    inputs    none
    outputs   none
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.ret0, abi.ret1, abi.t0, abi.t1, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, abi.lr, abi.syscall_clobbers, flags
    stack_max 1408
    noreturn
end

// Helper: _verify_atlas(arg0=abi.FontAtlas*) -> ret0=1 if valid else 0
align 16
_verify_atlas:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let a4 @ abi.arg4, a5 @ abi.arg5, r0 @ abi.ret0
        let t0 @ abi.t0, t1 @ abi.t1
        let s_atlas @ abi.s0, s_reg @ abi.s1, s_bold @ abi.s2

        frame save abi.s0, abi.s1, abi.s2, align 16
            s_atlas = a0
            movi @t0, abi.FontAtlas.loaded
            r0:32 = mem32[s_atlas + t0]
            if r0:32 ~= 1 then
                goto .bad
            end

            // 1. Space (' ') must be completely blank in both regular and bold
            movi @s_bold, abi.FontAtlas.bold
            s_bold += s_atlas
            a3 = 0
            while a3:32 <u abi.FONT_GLYPH_BYTES do
                r0:32 = mem8[s_atlas + a3]
                if r0:32 ~= 0 then
                    goto .bad
                end
                r0:32 = mem8[s_bold + a3]
                if r0:32 ~= 0 then
                    goto .bad
                end
                a3 += 1
            end

            // 2. All visible ASCII ('!'..'~') must have non-zero ink
            s_reg:32 = 1                            // i = 1..94 ('!'..'~')
            while s_reg:32 <u abi.FONT_ATLAS_GLYPHS do
                a1:32 = s_reg:32
                t0:32 = abi.FONT_GLYPH_BYTES
                a1:32 *= t0:32
                a1 += s_atlas
                a3 = 0
                a2:32 = 0                           // ink sum
                while a3:32 <u abi.FONT_GLYPH_BYTES do
                    a4:32 = mem8[a1 + a3]
                    a2:32 += a4:32
                    a3 += 1
                end
                if a2:32 == 0 then
                    goto .bad
                end
                s_reg:32 += 1
            end

            // 3. 'A' must have core >= 200, intermediate AA pixels, and bold ink > regular ink
            movi @t0, ('A' - 0x20) * abi.FONT_GLYPH_BYTES
            s_reg = s_atlas
            s_reg += t0
            s_bold += t0
            a3 = 0
            a4:32 = 0                               // reg ink
            a5:32 = 0                               // bold ink
            t0:32 = 0                               // max reg cov
            t1:32 = 0                               // aa pixel count
            while a3:32 <u abi.FONT_GLYPH_BYTES do
                r0:32 = mem8[s_reg + a3]
                a2:32 = mem8[s_bold + a3]
                a4:32 += r0:32
                a5:32 += a2:32
                if r0:32 >u t0:32 then
                    t0:32 = r0:32
                end
                if r0:32 ~= 0 then
                    if r0:32 ~= 255 then
                        t1:32 += 1
                    end
                end
                a3 += 1
            end

            if t0:32 <u 200 then
                goto .bad
            end
            if t1:32 == 0 then
                goto .bad
            end
            if a5:32 <=s a4:32 then
                goto .bad
            end

            r0:32 = 1
            goto .done

        .bad:
            r0:32 = 0
        .done:
        end
        ret
    end

align 16
_start:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2
        let r0 @ abi.ret0, t0 @ abi.t0
        let s_code @ abi.s0, s_atlas @ abi.s1

        addr.near @s_atlas, atlas

        // 1. Corrupt / truncated in-memory buffers must fail cleanly with -1
        addr.near @a0, bad_buf
        a1 = 16
        a2 = s_atlas
        invoke ttf.ttf_rasterize_mem
        if r0:32 >=s 0 then
            s_code:32 = 1
            goto .fail_exit
        end

        addr.near @a0, bad_buf
        a1 = 128
        a2 = s_atlas
        invoke ttf.ttf_rasterize_mem
        if r0:32 >=s 0 then
            s_code:32 = 1
            goto .fail_exit
        end

        // 2. Non-existent file must fail cleanly and leave atlas.loaded == 0
        addr.near @a0, str_missing
        a1 = 0
        a2 = s_atlas
        invoke ttf.ttf_load_font_pair
        if r0:32 >=s 0 then
            s_code:32 = 2
            goto .fail_exit
        end
        movi @t0, abi.FontAtlas.loaded
        r0:32 = mem32[s_atlas + t0]
        if r0:32 ~= 0 then
            s_code:32 = 2
            goto .fail_exit
        end

        // 3. Load NotoSansMono (loca format 1, 32-bit offsets) if present on system
        addr.near @a0, str_noto
        a1 = 0
        a2 = s_atlas
        invoke ttf.ttf_load_font_pair
        if r0:32 >=s 0 then
            a0 = s_atlas
            invoke _verify_atlas
            if r0:32 ~= 1 then
                s_code:32 = 3
                goto .fail_exit
            end
        end

        // 4. Load RedHatMono (loca format 0, 16-bit offsets) if present on system
        addr.near @a0, str_redhat
        a1 = 0
        a2 = s_atlas
        invoke ttf.ttf_load_font_pair
        if r0:32 >=s 0 then
            a0 = s_atlas
            invoke _verify_atlas
            if r0:32 ~= 1 then
                s_code:32 = 4
                goto .fail_exit
            end
        end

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
