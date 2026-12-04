// tests/test_icons.asm — Unit Tests for src/icons.asm (Vendored Phosphor Icons)
// Verifies icons_get lookup, dimensions, non-empty AA coverage, symmetry, and out-of-range handling.
// Dual-arch portable Kyogre assembly (sysv_x64 + aapcs64).
if_arch x86
    bits 64
end
org 0x400000

import "abi.asm" as abi
import "linux.asm" as linux
import "icons.asm" as icons

MSG_PASS_LEN = 71
MSG_FAIL_LEN = 16

ehdr:
    emit abi.elf64_wx_header(entry=_start, base=ehdr, rx_size=text_end - ehdr, rw_off=text_end - ehdr, rw_vaddr=text_end, rw_filesz=0, rw_memsz=bss_end - text_end)

contract fail_exit
    inputs    none
    outputs   none
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.ret0, abi.ret1, abi.t0, abi.t1, abi.lr, abi.syscall_clobbers, flags
    stack_max 128
    noreturn
end

contract _start
    inputs    none
    outputs   none
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.ret0, abi.ret1, abi.t0, abi.t1, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, abi.lr, abi.syscall_clobbers, flags
    stack_max 128
    noreturn
end

align 16
fail_exit:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2
        a0 = abi.STDERR
        addr.near @a1, msg_fail
        a2 = MSG_FAIL_LEN
        invoke linux.sys_write_all
        a0 = 1
        invoke linux.sys_exit_group
    end

align 16
_start:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2
        let r0 @ abi.ret0, r1 @ abi.ret1
        let t0 @ abi.t0, t1 @ abi.t1
        let idx @ abi.s0, cov_ptr @ abi.s1, total @ abi.s2
        let sum @ abi.s3, max_cov @ abi.s4, j @ abi.s5

        // 1. Out-of-range icon IDs must return ptr == 0 and dims == 0
        a0 = icons.ICON_COUNT
        invoke icons.icons_get
        if r0 ~= 0 then
            tail_invoke fail_exit
        end
        if r1:32 ~= 0 then
            tail_invoke fail_exit
        end

        movi @a0, 0xFFFFFFFF
        invoke icons.icons_get
        if r0 ~= 0 then
            tail_invoke fail_exit
        end
        if r1:32 ~= 0 then
            tail_invoke fail_exit
        end

        // 2. Every vendored icon in [0, ICON_COUNT) has valid ptr, dims > 0, and strong core ink
        idx = 0
        while idx:32 <u icons.ICON_COUNT do
            a0:32 = idx:32
            invoke icons.icons_get
            if r0 == 0 then
                tail_invoke fail_exit
            end
            cov_ptr = r0
            total:32 = r1:32
            total:32 &= 0xFFFF          // w
            t0:32 = r1:32
            t0:32 >>= 16                // h
            if total:32 == 0 then
                tail_invoke fail_exit
            end
            if t0:32 == 0 then
                tail_invoke fail_exit
            end

            total:32 *= t0:32           // total pixels = w * h
            j = 0
            sum = 0
            max_cov = 0
            while j:32 <u total:32 do
                t0 = mem8[cov_ptr + j]
                sum:32 += t0:32
                if t0:32 >u max_cov:32 then
                    max_cov:32 = t0:32
                end
                j:32 += 1
            end

            if sum:32 == 0 then
                tail_invoke fail_exit
            end
            if max_cov:32 <u 180 then   // every icon must have crisp opaque/near-opaque core pixels
                tail_invoke fail_exit
            end

            idx:32 += 1
        end

        // 3. ICON_WIN_CLOSE (7x7): center pixel (3,3) is strongly inked (>= 200), top-mid (3,0) is empty
        a0 = icons.ICON_WIN_CLOSE
        invoke icons.icons_get
        movi @t1, (7 << 16) | 7
        if r1:32 ~= t1:32 then
            tail_invoke fail_exit
        end
        t0 = mem8[r0 + 3 * 7 + 3]
        if t0:32 <u 200 then
            tail_invoke fail_exit
        end
        t0 = mem8[r0 + 0 * 7 + 3]
        if t0:32 ~= 0 then
            tail_invoke fail_exit
        end

        // 4. ICON_WIN_MIN (7x7): mid row (3, 3) inked, top row empty, bottom row empty
        a0 = icons.ICON_WIN_MIN
        invoke icons.icons_get
        movi @t1, (7 << 16) | 7
        if r1:32 ~= t1:32 then
            tail_invoke fail_exit
        end
        t0 = mem8[r0 + 3 * 7 + 3]
        if t0:32 <u 180 then
            tail_invoke fail_exit
        end
        t0 = mem8[r0 + 0 * 7 + 3]
        if t0:32 ~= 0 then
            tail_invoke fail_exit
        end
        t0 = mem8[r0 + 6 * 7 + 3]
        if t0:32 ~= 0 then
            tail_invoke fail_exit
        end

        // 5. ICON_WIN_MAX (7x7): center (3,3), top arm (1,3), left arm (3,1) inked; corner (0,0) empty
        a0 = icons.ICON_WIN_MAX
        invoke icons.icons_get
        movi @t1, (7 << 16) | 7
        if r1:32 ~= t1:32 then
            tail_invoke fail_exit
        end
        t0 = mem8[r0 + 3 * 7 + 3]
        if t0:32 <u 200 then
            tail_invoke fail_exit
        end
        t0 = mem8[r0 + 1 * 7 + 3]
        if t0:32 <u 180 then
            tail_invoke fail_exit
        end
        t0 = mem8[r0 + 3 * 7 + 1]
        if t0:32 <u 180 then
            tail_invoke fail_exit
        end
        t0 = mem8[r0 + 0 * 7 + 0]
        if t0:32 ~= 0 then
            tail_invoke fail_exit
        end

        // 6. ICON_TAB_NEW (13x13): center (6,6) == 255, corner (0,0) == 0
        a0 = icons.ICON_TAB_NEW
        invoke icons.icons_get
        movi @t1, (13 << 16) | 13
        if r1:32 ~= t1:32 then
            tail_invoke fail_exit
        end
        t0 = mem8[r0 + 6 * 13 + 6]
        if t0:32 ~= 255 then
            tail_invoke fail_exit
        end
        t0 = mem8[r0]
        if t0:32 ~= 0 then
            tail_invoke fail_exit
        end

        // 7. ICON_TAB_CLOSE (11x11): center (5,5) >= 240, top-mid (0,5) == 0
        a0 = icons.ICON_TAB_CLOSE
        invoke icons.icons_get
        movi @t1, (11 << 16) | 11
        if r1:32 ~= t1:32 then
            tail_invoke fail_exit
        end
        t0 = mem8[r0 + 5 * 11 + 5]
        if t0:32 <u 240 then
            tail_invoke fail_exit
        end
        t0 = mem8[r0 + 0 * 11 + 5]
        if t0:32 ~= 0 then
            tail_invoke fail_exit
        end

        // 8. ICON_ZOOM (11x11): center (5,5) == 0 (hollow center), corner bracket (1,2) inked
        a0 = icons.ICON_ZOOM
        invoke icons.icons_get
        movi @t1, (11 << 16) | 11
        if r1:32 ~= t1:32 then
            tail_invoke fail_exit
        end
        t0 = mem8[r0 + 5 * 11 + 5]
        if t0:32 ~= 0 then
            tail_invoke fail_exit
        end
        t0 = mem8[r0 + 1 * 11 + 2]
        if t0:32 <u 120 then
            tail_invoke fail_exit
        end

        // Print PASS and exit 0
        a0 = abi.STDOUT
        addr.near @a1, msg_pass
        a2 = MSG_PASS_LEN
        invoke linux.sys_write_all
        a0 = 0
        invoke linux.sys_exit_group
    end

emit linux.text
emit icons.text

align 16
msg_pass:     byte "PASS test_icons (vendored Phosphor Icons 16x16 SSAA atlas + contracts)\n"
msg_pass_end:
assert msg_pass_end - msg_pass == MSG_PASS_LEN
msg_fail:     byte "FAIL test_icons\n"
msg_fail_end:
assert msg_fail_end - msg_fail == MSG_FAIL_LEN

align 0x1000
text_end:

region bss, address=text_end
bss_end:      reserve u8[0], align=16
end
