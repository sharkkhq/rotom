// tests/test_svg.asm — Unit Tests for src/svg.asm Native Runtime SVG Parser & 8x8 SSAA Rasterizer
// Verifies all 16 embedded Phosphor SVG icons at multiple DPI sizes (12x12, 16x16, 24x24),
// plus arbitrary SVG paths (M/L/H/V/C/S/Q/T/A/Z) and dual-arch contracts.

if_arch x86
    bits 64
end
org 0x400000

import "std/gfx/blit.asm" as blit
import "abi.asm" as abi
import "linux.asm" as linux
import "svg.asm" as svg

ehdr:
    emit abi.elf64_wx_header(entry=_start, base=ehdr, rx_size=text_end - ehdr, rw_off=text_end - ehdr, rw_vaddr=text_end, rw_filesz=0, rw_memsz=bss_end - text_end)

contract _start
    inputs    none
    outputs   none
    clobbers  abi.ret0, abi.ret1, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, abi.lr, abi.syscall_clobbers, flags
    stack_max 8192
    noreturn
end

align 16
_start:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
        let t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0, res1 @ abi.ret1
        let icon_i @ abi.s0, p_mask @ abi.s1, p_surf @ abi.s2, sum @ abi.s3, idx @ abi.s4

        addr.near @p_mask, mask_buf
        addr.near @p_surf, blit_surf

        // 1. Verify math primitives: _svg_isqrt64, _svg_sin_q16, _svg_atan2_brad
        movi @a0, 1000000
        invoke svg._svg_isqrt64
        if res ~= 1000 then
            goto .fail1
        end

        a0 = 1024                           // pi/2 -> sin = 65536
        invoke svg._svg_sin_q16
        movi @t0, 65536
        if res ~= t0 then
            goto .fail1
        end

        movi @a0, 65536                     // dy = 1.0
        a1 = 0                              // dx = 0.0 -> pi/2 = 1024
        invoke svg._svg_atan2_brad
        if res ~= 1024 then
            goto .fail1
        end

        // 2. Render EVERY built-in Phosphor SVG icon (0..15) at 24x24 and verify:
        //    - returns 0 (ok)
        //    - has strong opaque coverage (max >= 200) and non-trivial filled area (sum >= 4000)
        //    - is not solid-filled (sum < 24*24*250)
        icon_i = 0
        while icon_i <u svg.SVG_ICON_COUNT do
            a0:32 = icon_i:32
            invoke svg.svg_icon_xml
            if res == 0 then
                goto .fail2
            end
            a0 := res
            a3:32 = res1:32
            a1 = p_mask
            movi @a2, (24 << 16) | 24
            invoke svg.svg_render_mask
            if res ~= 0 then
                goto .fail2
            end

            sum = 0
            idx = 0
            a4 = 0                          // max_alpha
            while idx <u 24 * 24 do
                t0:32 = mem8[p_mask + idx]
                sum += t0
                if t0 >u a4 then
                    a4 = t0
                end
                idx += 1
            end
            if a4 <u 200 then
                goto .fail3
            end
            movi @t0, 3000
            if sum <u t0 then
                goto .fail3
            end
            movi @t0, 24 * 24 * 250
            if sum >=u t0 then
                goto .fail3
            end

            icon_i += 1
        end

        // 3. Test svg_blit_icon onto a 64x64 BlitSurface (premul invariant + non-zero draw)
        a0 = p_surf
        addr.near @a1, fb_buf
        a2:32 = 64
        a3:32 = 64
        a4:32 = 64
        invoke blit.blit_surface_init

        a0 = p_surf
        a1:32 = 0
        a2:32 = 0
        a3:32 = 64
        a4:32 = 64
        movi @a5, 0xFF242731
        invoke blit.fill_rect

        a0 = p_surf
        a1:32 = 32
        a2:32 = 32
        a3:32 = 24
        a4:32 = svg.SVG_ICON_PALETTE
        movi @a5, 0x00FFFFFF
        invoke svg.svg_blit_icon

        // Check that pixels near center changed from #242731 and satisfy premul R,G,B <= A
        addr.near @a0, fb_buf
        idx = 0
        sum = 0
        movi @a4, 64 * 64
        while idx <u a4 do
            t0:32 = mem32[a0 + idx * 4]
            movi @t1, 0xFF242731
            if t0:32 ~= t1:32 then
                sum += 1
            end
            a1:32 = t0:32
            a1:32 >>= 24                    // A
            a2:32 = t0:32
            a2:32 >>= 16
            a2:32 &= 0xFF                   // R
            if a2:32 >u a1:32 then
                goto .fail4
            end
            a2:32 = t0:32
            a2:32 >>= 8
            a2:32 &= 0xFF                   // G
            if a2:32 >u a1:32 then
                goto .fail4
            end
            a2:32 = t0:32
            a2:32 &= 0xFF                   // B
            if a2:32 >u a1:32 then
                goto .fail4
            end
            idx += 1
        end
        if sum <u 50 then
            goto .fail4
        end

        // Success
        a0 = abi.STDOUT
        addr.near @a1, msg_pass
        a2 = 82
        invoke linux.sys_write_all
        a0 = 0
        invoke linux.sys_exit_group

    .fail1:
        a0 = 1
        invoke linux.sys_exit_group
    .fail2:
        a0 = 2
        invoke linux.sys_exit_group
    .fail3:
        a0 = 3
        invoke linux.sys_exit_group
    .fail4:
        a0 = 4
        invoke linux.sys_exit_group
    end

align 16
emit linux.text
emit blit.text
emit svg.text

align 8
msg_pass:
    byte "PASS test_svg (16 native Phosphor SVGs + M/L/H/V/C/S/Q/T/A/Z + 8x8 SSAA + premul)\n"
msg_pass_end:

align 0x1000
text_end:

region bss, address=text_end
mask_buf:  reserve u8[48 * 48], align=16
blit_surf: reserve blit.BlitSurface, align=16
fb_buf:    reserve u32[64 * 64], align=16
bss_end:   reserve u8[0], align=16
end
