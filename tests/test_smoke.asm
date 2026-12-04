// tests/test_smoke.asm — Milestone 0 Smoke Test: W^X ELF64 + abi.asm + linux.asm
bits 64
org 0x400000

import "abi.asm" as abi
import "linux.asm" as linux

ehdr:
    emit abi.elf64_wx_header(entry=_start, base=ehdr, rx_size=text_end - ehdr, rw_off=text_end - ehdr, rw_vaddr=text_end, rw_filesz=0, rw_memsz=bss_end - text_end)

contract _start
    inputs    none
    outputs   none
    clobbers  rax, rbx, rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 64
    noreturn
end

align 16
_start:
    // Linux x86-64 enters _start with rsp 16-byte aligned; no adjustment needed before call.

    // 1. Test mem_zero + mem_copy + mem_eq
    lea rdi, [buf_a]
    mov esi, 64
    call linux.mem_zero

    lea rdi, [buf_a]
    lea rsi, [msg_hello]
    mov edx, 12
    call linux.mem_copy

    lea rdi, [buf_a]
    lea rsi, [msg_hello]
    mov edx, 12
    call linux.mem_eq
    cmp rax, 1
    jne .fail

    // 2. Test mem_set32
    lea rdi, [buf_u32]
    mov esi, 0xD8111319
    mov edx, 16
    call linux.mem_set32
    cmp dword [buf_u32 + 60], 0xD8111319
    jne .fail

    // 3. Test cstr_len + cstr_eq
    lea rdi, [msg_hello]
    call linux.cstr_len
    cmp rax, 12
    jne .fail

    lea rdi, [msg_hello]
    lea rsi, [buf_a]
    call linux.cstr_eq
    cmp rax, 1
    jne .fail

    // 4. Test mmap_anon + munmap
    mov edi, 4096
    call linux.sys_mmap_anon
    test rax, rax
    js .fail
    mov rbx, rax
    mov dword [rbx], 0x12345678
    cmp dword [rbx], 0x12345678
    jne .fail
    mov rdi, rbx
    mov esi, 4096
    call linux.sys_munmap
    test rax, rax
    jnz .fail

    // 5. Test now_mono_ms (> 0)
    call linux.now_mono_ms
    test rax, rax
    jz .fail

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

align 16
msg_hello:    byte "ROTOM_SMOKE!", 0
msg_pass:     byte "PASS test_smoke (W^X ELF64 + abi + linux)\n"
msg_pass_end:
msg_fail:     byte "FAIL test_smoke\n"
msg_fail_end:

align 0x1000
text_end:

region bss, address=text_end
buf_a:   reserve u8[64], align=16
buf_u32: reserve u32[16], align=16
bss_end: reserve u8[0], align=16
end
