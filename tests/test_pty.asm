// tests/test_pty.asm — Layer 2 PTY Integration Tests
bits 64
org 0x400000

import "abi.asm" as abi
import "linux.asm" as linux
import "pty.asm" as pty

ehdr:
    emit abi.elf64_wx_header(entry=_start, base=ehdr, rx_size=text_end - ehdr, rw_off=text_end - ehdr, rw_vaddr=text_end, rw_filesz=0, rw_memsz=bss_end - text_end)

contract _start
    inputs    none
    outputs   none
    clobbers  rax, rbx, rcx, rdx, rsi, rdi, r8..r15, flags
    stack_max 2560
    noreturn
end

contract drain_pty_until_eof
    inputs    rdi, rsi, rdx
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 96
    stack_net 0
end

contract mem_contains
    inputs    rdi, rsi, rdx, rcx
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 64
    stack_net 0
end

// drain_pty_until_eof(rdi=Pty*, rsi=out_buf, rdx=out_cap) -> rax=total_bytes or -errno
align 16
drain_pty_until_eof:
    frame save rbx, r12, r13, r14, r15, locals(pfd: abi.PollFd), align 16
        mov rbx, rdi                        // Pty*
        mov r12, rsi                        // out_buf
        mov r13, rdx                        // out_cap
        xor r14d, r14d                      // total bytes read

.poll_lp:
        cmp r14, r13
        jae .done_ok

        mov eax, dword [rbx + pty.Pty.master_fd]
        mov dword [rsp + frame.pfd + abi.PollFd.fd], eax
        mov word [rsp + frame.pfd + abi.PollFd.events], abi.POLLIN
        mov word [rsp + frame.pfd + abi.PollFd.revents], 0

        lea rdi, [rsp + frame.pfd]
        mov esi, 1
        mov edx, 5000                       // 5s timeout
        call linux.sys_poll
        test rax, rax
        jg .drain_lp
        jz .timeout
        cmp rax, -abi.EINTR
        je .poll_lp
        jmp .done_err

.drain_lp:
        cmp r14, r13
        jae .done_ok

        mov rdi, rbx
        lea rsi, [r12 + r14]
        mov rdx, r13
        sub rdx, r14
        call pty.pty_read
        test rax, rax
        jg .got_bytes
        jz .done_ok
        cmp rax, -abi.EINTR
        je .drain_lp
        cmp rax, -abi.EIO
        je .done_ok
        cmp rax, -abi.EAGAIN
        jne .done_err

        // EAGAIN: if POLLHUP/POLLERR/POLLNVAL was set, all trailing bytes are drained
        movzx eax, word [rsp + frame.pfd + abi.PollFd.revents]
        test eax, abi.POLLHUP | abi.POLLERR | abi.POLLNVAL
        jnz .done_ok
        jmp .poll_lp

.got_bytes:
        add r14, rax
        jmp .drain_lp

.timeout:
        mov rax, -abi.EAGAIN
        jmp .done_err

.done_ok:
        mov rax, r14
.done_err:
    end
    ret

// mem_contains(rdi=haystack, rsi=hlen, rdx=needle, rcx=nlen) -> rax=1 if found else 0
align 16
mem_contains:
    test rcx, rcx
    jnz .check_len
    mov eax, 1
    ret
.check_len:
    cmp rcx, rsi
    jbe .search
    xor eax, eax
    ret
.search:
    frame save rbx, r12, r13, r14, r15, align 16
        mov rbx, rdi                        // haystack
        mov r12, rsi
        sub r12, rcx                        // max start offset (inclusive)
        mov r13, rdx                        // needle
        mov r14, rcx                        // nlen
        xor r15d, r15d                      // offset i = 0
.lp:
        lea rdi, [rbx + r15]
        mov rsi, r13
        mov rdx, r14
        call linux.mem_eq
        cmp rax, 1
        je .found
        add r15, 1
        cmp r15, r12
        jbe .lp
        xor eax, eax
        jmp .done
.found:
        mov eax, 1
.done:
    end
    ret

align 16
_start:
    // Linux x86-64 enters _start with rsp 16-byte aligned.
    // Stack layout: [rsp] = argc, [rsp+8] = argv[0], ..., [rsp + argc*8 + 16] = envp[0]
    mov rax, qword [rsp]
    lea r12, [rsp + rax * 8 + 16]           // r12 = envp

    // ========================================================================
    // Test 1: Spawn command, verify TERM & COLORTERM, drain trailing bytes,
    //         reap via wait4, verify exit code 42.
    // ========================================================================
    lea rdi, [g_pty]
    mov esi, 80
    mov edx, 24
    mov rcx, r12
    xor r8d, r8d
    lea r9, [cmd_test1]
    call pty.pty_spawn
    test rax, rax
    jnz .fail_1

    lea rdi, [g_pty]
    lea rsi, [g_out]
    mov edx, 4096
    call drain_pty_until_eof
    test rax, rax
    js .fail_2
    mov r13, rax                            // captured output len

    // Reap child via wait4(child_pid, &status, 0, 0)
    mov edi, dword [g_pty + pty.Pty.child_pid]
    lea rsi, [g_status]
    xor edx, edx
    xor ecx, ecx
    call linux.sys_wait4
    mov ecx, dword [g_pty + pty.Pty.child_pid]
    cmp rax, rcx
    jne .fail_3

    // Assert (status >> 8) & 0xFF == 42
    mov eax, dword [g_status]
    shr eax, 8
    and eax, 0xFF
    cmp eax, 42
    jne .fail_4

    // Close master_fd cleanly (child already reaped)
    mov dword [g_pty + pty.Pty.alive], 0
    lea rdi, [g_pty]
    call pty.pty_close
    cmp dword [g_pty + pty.Pty.master_fd], -1
    jne .fail_5

    // Verify captured output contains "ROTOM_PTY_OK_xterm-256color_truecolor"
    lea rdi, [g_out]
    mov rsi, r13
    lea rdx, [expect_test1]
    mov rcx, expect_test1_end - expect_test1
    call mem_contains
    cmp rax, 1
    jne .fail_6

    // ========================================================================
    // Test 2: Interactive read/write (including ring wrap-around + flush),
    //         pty_resize(100, 30), pty_get_cwd, close
    // ========================================================================
    lea rdi, [g_pty]
    mov esi, 80
    mov edx, 24
    mov rcx, r12
    xor r8d, r8d
    lea r9, [cmd_test2]
    call pty.pty_spawn
    test rax, rax
    jnz .fail_7

    // Test pty_resize(100, 30)
    lea rdi, [g_pty]
    mov esi, 100
    mov edx, 30
    call pty.pty_resize
    test rax, rax
    jnz .fail_8
    cmp word [g_pty + pty.Pty.cols], 100
    jne .fail_8
    cmp word [g_pty + pty.Pty.rows], 30
    jne .fail_8

    // Test pty_resize no-op (same dimensions)
    lea rdi, [g_pty]
    mov esi, 100
    mov edx, 30
    call pty.pty_resize
    test rax, rax
    jnz .fail_8

    // Test pty_get_cwd
    lea rdi, [g_pty]
    lea rsi, [g_cwd]
    mov edx, 256
    call pty.pty_get_cwd
    test rax, rax
    jle .fail_9
    lea rcx, [g_cwd]
    cmp byte [rcx], '/'
    jne .fail_9
    cmp byte [rcx + rax], 0
    jne .fail_9

    // Test ring wrap-around in pty_queue_write + pty_flush_tx:
    // Force queueing at PTY_TX_CAP - 3 so "hello\n" (6 bytes) wraps 3+3, then flush.
    mov r14d, dword [g_pty + pty.Pty.master_fd]
    mov dword [g_pty + pty.Pty.master_fd], -1
    mov dword [g_pty + pty.Pty.tx_head], pty.PTY_TX_CAP - 3
    mov dword [g_pty + pty.Pty.tx_tail], pty.PTY_TX_CAP - 3

    lea rdi, [g_pty]
    lea rsi, [input_hello]
    mov edx, 6
    call pty.pty_queue_write
    cmp rax, 6
    jne .fail_10
    cmp dword [g_pty + pty.Pty.tx_len], 6
    jne .fail_10
    cmp dword [g_pty + pty.Pty.tx_tail], 3
    jne .fail_10

    mov dword [g_pty + pty.Pty.master_fd], r14d
    lea rdi, [g_pty]
    call pty.pty_flush_tx
    test rax, rax
    jnz .fail_10
    cmp dword [g_pty + pty.Pty.tx_head], 3
    jne .fail_10

    // Drain output until EOF and verify "GOT:hello"
    lea rdi, [g_pty]
    lea rsi, [g_out]
    mov edx, 4096
    call drain_pty_until_eof
    test rax, rax
    js .fail_11
    mov r13, rax

    lea rdi, [g_out]
    mov rsi, r13
    lea rdx, [expect_test2]
    mov rcx, expect_test2_end - expect_test2
    call mem_contains
    cmp rax, 1
    jne .fail_12

    // Reap second child and assert exit code 0
    mov edi, dword [g_pty + pty.Pty.child_pid]
    lea rsi, [g_status]
    xor edx, edx
    xor ecx, ecx
    call linux.sys_wait4
    mov ecx, dword [g_pty + pty.Pty.child_pid]
    cmp rax, rcx
    jne .fail_13
    mov eax, dword [g_status]
    shr eax, 8
    and eax, 0xFF
    test eax, eax
    jnz .fail_13

    // Close cleanly
    mov dword [g_pty + pty.Pty.alive], 0
    lea rdi, [g_pty]
    call pty.pty_close
    cmp dword [g_pty + pty.Pty.master_fd], -1
    jne .fail_14
    cmp dword [g_pty + pty.Pty.alive], 0
    jne .fail_14

    // Print PASS and exit 0
    mov edi, abi.STDOUT
    lea rsi, [msg_pass]
    mov rdx, msg_pass_end - msg_pass
    call linux.sys_write_all

    xor edi, edi
    call linux.sys_exit_group

.fail_1:
    mov ebx, 1
    jmp .fail_out
.fail_2:
    mov ebx, 2
    jmp .fail_out
.fail_3:
    mov ebx, 3
    jmp .fail_out
.fail_4:
    mov ebx, 4
    jmp .fail_out
.fail_5:
    mov ebx, 5
    jmp .fail_out
.fail_6:
    mov ebx, 6
    jmp .fail_out
.fail_7:
    mov ebx, 7
    jmp .fail_out
.fail_8:
    mov ebx, 8
    jmp .fail_out
.fail_9:
    mov ebx, 9
    jmp .fail_out
.fail_10:
    mov ebx, 10
    jmp .fail_out
.fail_11:
    mov ebx, 11
    jmp .fail_out
.fail_12:
    mov ebx, 12
    jmp .fail_out
.fail_13:
    mov ebx, 13
    jmp .fail_out
.fail_14:
    mov ebx, 14
.fail_out:
    mov edi, abi.STDERR
    lea rsi, [msg_fail]
    mov rdx, msg_fail_end - msg_fail
    call linux.sys_write_all
    mov edi, ebx
    call linux.sys_exit_group

emit linux.text
emit pty.text

align 16
cmd_test1:      byte "printf \"ROTOM_PTY_OK_%s_%s\\n\" \"$TERM\" \"$COLORTERM\"; exit 42", 0
expect_test1:   byte "ROTOM_PTY_OK_xterm-256color_truecolor"
expect_test1_end:
cmd_test2:      byte "read line; echo \"GOT:$line\"", 0
input_hello:    byte "hello\n"
expect_test2:   byte "GOT:hello"
expect_test2_end:
msg_pass:       byte "PASS test_pty (spawn, env, drain, exit42, interactive, resize, cwd, close)\n"
msg_pass_end:
msg_fail:       byte "FAIL test_pty\n"
msg_fail_end:

align 0x1000
text_end:

region bss, address=text_end
g_pty:      reserve u8[pty.Pty.SIZE], align=16
g_out:      reserve u8[4096], align=16
g_cwd:      reserve u8[256], align=16
g_status:   reserve i32[1], align=4
bss_end:    reserve u8[0], align=16
end
