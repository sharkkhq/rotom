// tests/test_smoke.asm — Dual-Arch Smoke Test: W^X ELF64 + abi.asm + linux.asm
if_arch x86
    bits 64
end
org 0x400000

import "abi.asm" as abi
import "linux.asm" as linux

ehdr:
    emit abi.elf64_wx_header(entry=_start, base=ehdr, rx_size=text_end - ehdr, rw_off=text_end - ehdr, rw_vaddr=text_end, rw_filesz=0, rw_memsz=bss_end - text_end)

contract _start
    inputs    none
    outputs   none
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.ret0, abi.s0, abi.t0, abi.t1, abi.lr, abi.syscall_clobbers, flags
    stack_max 64
    noreturn
end

align 16
_start:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2
        let res @ abi.ret0, ptr @ abi.s0, tmp @ abi.t0, expected @ abi.t1

        // 1. Test mem_zero + mem_copy + mem_eq
        addr.near @a0, buf_a
        a1 = 64
        invoke linux.mem_zero

        addr.near @a0, buf_a
        addr.near @a1, msg_hello
        a2 = 12
        invoke linux.mem_copy

        addr.near @a0, buf_a
        addr.near @a1, msg_hello
        a2 = 12
        invoke linux.mem_eq
        if res ~= 1 then
            tail_invoke .fail
        end

        // 2. Test mem_set32
        addr.near @a0, buf_u32
        movi @a1, 0xD8111319
        a2 = 16
        invoke linux.mem_set32
        addr.near @ptr, buf_u32
        tmp:32 = mem32[ptr + 60]
        movi @expected, 0xD8111319
        if tmp:32 ~= expected:32 then
            tail_invoke .fail
        end

        // 3. Test cstr_len + cstr_eq
        addr.near @a0, msg_hello
        invoke linux.cstr_len
        if res ~= 12 then
            tail_invoke .fail
        end

        addr.near @a0, msg_hello
        addr.near @a1, buf_a
        invoke linux.cstr_eq
        if res ~= 1 then
            tail_invoke .fail
        end

        // 4. Test mmap_anon + munmap
        a0 = 4096
        invoke linux.sys_mmap_anon
        if res <s 0 then
            tail_invoke .fail
        end
        ptr = res
        movi @expected, 0x12345678
        mem32[ptr] = expected
        tmp:32 = mem32[ptr]
        if tmp:32 ~= expected:32 then
            tail_invoke .fail
        end
        a0 = ptr
        a1 = 4096
        invoke linux.sys_munmap
        if res ~= 0 then
            tail_invoke .fail
        end

        // 5. Test now_mono_ms (> 0)
        invoke linux.now_mono_ms
        if res == 0 then
            tail_invoke .fail
        end

        // 6. Test sys_poll(0, 0, 0) == 0 (exercises ppoll on AArch64 & poll on x86-64)
        a0 = 0
        a1 = 0
        a2 = 0
        invoke linux.sys_poll
        if res ~= 0 then
            tail_invoke .fail
        end

        // Print PASS and exit 0
        a0 = abi.STDOUT
        addr.near @a1, msg_pass
        a2 = MSG_PASS_LEN
        invoke linux.sys_write_all

        a0 = 0
        tail_invoke linux.sys_exit_group

    .fail:
        a0 = abi.STDERR
        addr.near @a1, msg_fail
        a2 = MSG_FAIL_LEN
        invoke linux.sys_write_all
        a0 = 1
        tail_invoke linux.sys_exit_group
    end

emit linux.text

align 16
msg_hello:    byte "ROTOM_SMOKE!", 0
msg_pass:     byte "PASS test_smoke (W^X ELF64 + abi + linux)\n"
msg_pass_end:
MSG_PASS_LEN = 42
assert msg_pass_end - msg_pass == MSG_PASS_LEN
msg_fail:     byte "FAIL test_smoke\n"
msg_fail_end:
MSG_FAIL_LEN = 16
assert msg_fail_end - msg_fail == MSG_FAIL_LEN

align 0x1000
text_end:

region bss, address=text_end
buf_a:   reserve u8[64], align=16
buf_u32: reserve u32[16], align=16
bss_end: reserve u8[0], align=16
end
