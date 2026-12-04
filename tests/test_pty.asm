// tests/test_pty.asm — Layer 2 Dual-Arch Portable PTY Integration Tests
if_arch x86
    bits 64
end
org 0x400000

import "abi.asm" as abi
import "linux.asm" as linux
import "pty.asm" as pty

ehdr:
    emit abi.elf64_wx_header(entry=_start, base=ehdr, rx_size=text_end - ehdr, rw_off=text_end - ehdr, rw_vaddr=text_end, rw_filesz=0, rw_memsz=bss_end - text_end)

contract _start
    inputs    none
    outputs   none
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.ret0, abi.t0, abi.t1, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, abi.lr, abi.syscall_clobbers, flags
    stack_max 2560
    noreturn
end

contract fail_exit
    inputs    abi.arg0
    outputs   none
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg4, abi.arg5, abi.ret0, abi.t0, abi.t1, abi.s0, abi.lr, abi.syscall_clobbers, flags
    stack_max 32
    noreturn
end

contract drain_pty_until_eof
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 128
    stack_net 0
end

contract mem_contains
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.t0, flags
    stack_max 64
    stack_net 0
end

// fail_exit(arg0=code)
align 16
fail_exit:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2
        let code @ abi.s0
        code = a0
        a0 = abi.STDERR
        addr.near @a1, msg_fail
        a2 = MSG_FAIL_LEN
        invoke linux.sys_write_all
        a0 = code
        invoke linux.sys_exit_group
    end

// drain_pty_until_eof(arg0=Pty*, arg1=out_buf, arg2=out_cap) -> ret0=total_bytes or -errno
align 16
drain_pty_until_eof:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2
        let tmp @ abi.t0, res @ abi.ret0
        let pty_ptr @ abi.s0, out_buf @ abi.s1, out_cap @ abi.s2
        let total @ abi.s3, done_flag @ abi.s4

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, locals(pfd: abi.PollFd), align 16
            pty_ptr = a0
            out_buf = a1
            out_cap = a2
            total = 0
            done_flag = 0
            res = 0

            while done_flag == 0 do
                if total >=u out_cap then
                    res = total
                    break
                end

                tmp:32 = mem32[pty_ptr + pty.Pty.master_fd]
                mem32[stack + frame.pfd + abi.PollFd.fd] = tmp:32
                tmp = abi.POLLIN
                mem16[stack + frame.pfd + abi.PollFd.events] = tmp
                tmp = 0
                mem16[stack + frame.pfd + abi.PollFd.revents] = tmp

                addr_stack @a0, frame.pfd
                a1 = 1
                a2 = 5000
                invoke linux.sys_poll

                if res >s 0 then
                    while total <u out_cap do
                        a0 = pty_ptr
                        a1 = out_buf
                        a1 += total
                        a2 = out_cap
                        a2 -= total
                        invoke pty.pty_read

                        if res >s 0 then
                            total += res
                        elseif res == 0 then
                            res = total
                            done_flag = 1
                            break
                        else
                            tmp = -abi.EINTR
                            if res ~= tmp then
                                tmp = -abi.EIO
                                if res == tmp then
                                    res = total
                                    done_flag = 1
                                    break
                                end
                                tmp = -abi.EAGAIN
                                if res ~= tmp then
                                    done_flag = 1
                                    break
                                end
                                // EAGAIN: if POLLHUP/POLLERR/POLLNVAL was set, all trailing bytes are drained
                                tmp = mem16[stack + frame.pfd + abi.PollFd.revents]
                                tmp:32 &= abi.POLLHUP | abi.POLLERR | abi.POLLNVAL
                                if tmp:32 ~= 0 then
                                    res = total
                                    done_flag = 1
                                end
                                break
                            end
                        end
                    end
                    if done_flag == 0 then
                        if total >=u out_cap then
                            res = total
                            done_flag = 1
                        end
                    end
                elseif res == 0 then
                    res = -abi.EAGAIN
                    done_flag = 1
                else
                    tmp = -abi.EINTR
                    if res ~= tmp then
                        done_flag = 1
                    end
                end
            end
        end
        ret
    end

// mem_contains(arg0=haystack, arg1=hlen, arg2=needle, arg3=nlen) -> ret0=1 if found else 0
align 16
mem_contains:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let res @ abi.ret0
        let hay @ abi.s0, max_off @ abi.s1, needle @ abi.s2, nlen @ abi.s3, idx @ abi.s4

        if a3 == 0 then
            res = 1
            ret
        end
        if a3 >u a1 then
            res = 0
            ret
        end

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, align 16
            hay = a0
            max_off = a1
            max_off -= a3
            needle = a2
            nlen = a3
            idx = 0

            res = 0
            while idx <=u max_off do
                a0 = hay
                a0 += idx
                a1 = needle
                a2 = nlen
                invoke linux.mem_eq
                if res == 1 then
                    break
                end
                idx += 1
            end
        end
        ret
    end

align 16
_start:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2
        let a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
        let tmp @ abi.t0, tmp2 @ abi.t1, res @ abi.ret0
        let envp @ abi.s0, out_len @ abi.s1, saved_mfd @ abi.s2
        let pty_ptr @ abi.s3

        // Linux enters _start with sp 16-byte aligned.
        // Stack layout: [sp] = argc, [sp+8] = argv[0], ..., [sp + argc*8 + 16] = envp[0]
        if_arch aarch64
            ldr @tmp, [sp]
            add @tmp, @tmp, 2
            add @envp, sp, @tmp, lsl 3
        elseif_arch x86
            mov @tmp, qword [rsp]
            lea @envp, [rsp + @tmp * 8 + 16]
        end

        addr.near @pty_ptr, g_pty

        // ========================================================================
        // Test 1: Spawn command, verify TERM & COLORTERM, drain trailing bytes,
        //         reap via wait4, verify exit code 42.
        // ========================================================================
        a0 = pty_ptr
        a1 = 80
        a2 = 24
        a3 = envp
        a4 = 0
        addr.near @a5, cmd_test1
        invoke pty.pty_spawn
        if res ~= 0 then
            a0 = 1
            tail_invoke fail_exit
        end

        a0 = pty_ptr
        addr.near @a1, g_out
        a2 = 4096
        invoke drain_pty_until_eof
        if res <s 0 then
            a0 = 2
            tail_invoke fail_exit
        end
        out_len = res

        // Reap child via wait4(child_pid, &status, 0, 0)
        a0:32 = mem32[pty_ptr + pty.Pty.child_pid]
        addr.near @a1, g_status
        a2 = 0
        a3 = 0
        invoke linux.sys_wait4
        tmp:32 = mem32[pty_ptr + pty.Pty.child_pid]
        if res ~= tmp then
            a0 = 3
            tail_invoke fail_exit
        end

        // Assert (status >> 8) & 0xFF == 42
        addr.near @tmp2, g_status
        tmp:32 = mem32[tmp2]
        tmp:32 >>= 8
        tmp:32 &= 0xFF
        if tmp:32 ~= 42 then
            a0 = 4
            tail_invoke fail_exit
        end

        // Close master_fd cleanly (child already reaped)
        tmp = 0
        mem32[pty_ptr + pty.Pty.alive] = tmp:32
        a0 = pty_ptr
        invoke pty.pty_close
        tmp:32 = mem32[pty_ptr + pty.Pty.master_fd]
        tmp2 = -1
        if tmp:32 ~= tmp2:32 then
            a0 = 5
            tail_invoke fail_exit
        end

        // Verify captured output contains "ROTOM_PTY_OK_xterm-256color_truecolor"
        addr.near @a0, g_out
        a1 = out_len
        addr.near @a2, expect_test1
        a3 = EXPECT_TEST1_LEN
        invoke mem_contains
        if res ~= 1 then
            a0 = 6
            tail_invoke fail_exit
        end

        // ========================================================================
        // Test 2: Interactive read/write (including ring wrap-around + flush),
        //         pty_resize(100, 30), pty_get_cwd, close
        // ========================================================================
        a0 = pty_ptr
        a1 = 80
        a2 = 24
        a3 = envp
        a4 = 0
        addr.near @a5, cmd_test2
        invoke pty.pty_spawn
        if res ~= 0 then
            a0 = 7
            tail_invoke fail_exit
        end

        // Test pty_resize(100, 30)
        a0 = pty_ptr
        a1 = 100
        a2 = 30
        invoke pty.pty_resize
        if res ~= 0 then
            a0 = 8
            tail_invoke fail_exit
        end
        tmp = mem16[pty_ptr + pty.Pty.cols]
        if tmp ~= 100 then
            a0 = 8
            tail_invoke fail_exit
        end
        tmp = mem16[pty_ptr + pty.Pty.rows]
        if tmp ~= 30 then
            a0 = 8
            tail_invoke fail_exit
        end

        // Test pty_resize no-op (same dimensions)
        a0 = pty_ptr
        a1 = 100
        a2 = 30
        invoke pty.pty_resize
        if res ~= 0 then
            a0 = 8
            tail_invoke fail_exit
        end

        // Test pty_get_cwd
        a0 = pty_ptr
        addr.near @a1, g_cwd
        a2 = 256
        invoke pty.pty_get_cwd
        if res <=s 0 then
            a0 = 9
            tail_invoke fail_exit
        end
        addr.near @tmp2, g_cwd
        tmp = mem8[tmp2]
        if tmp ~= '/' then
            a0 = 9
            tail_invoke fail_exit
        end
        tmp = mem8[tmp2 + res]
        if tmp ~= 0 then
            a0 = 9
            tail_invoke fail_exit
        end

        // Test ring wrap-around in pty_queue_write + pty_flush_tx:
        // Force queueing at PTY_TX_CAP - 3 so "hello\n" (6 bytes) wraps 3+3, then flush.
        saved_mfd:32 = mem32[pty_ptr + pty.Pty.master_fd]
        tmp = -1
        mem32[pty_ptr + pty.Pty.master_fd] = tmp:32
        tmp = pty.PTY_TX_CAP - 3
        mem32[pty_ptr + pty.Pty.tx_head] = tmp:32
        mem32[pty_ptr + pty.Pty.tx_tail] = tmp:32

        a0 = pty_ptr
        addr.near @a1, input_hello
        a2 = 6
        invoke pty.pty_queue_write
        if res ~= 6 then
            a0 = 10
            tail_invoke fail_exit
        end
        tmp:32 = mem32[pty_ptr + pty.Pty.tx_len]
        if tmp:32 ~= 6 then
            a0 = 10
            tail_invoke fail_exit
        end
        tmp:32 = mem32[pty_ptr + pty.Pty.tx_tail]
        if tmp:32 ~= 3 then
            a0 = 10
            tail_invoke fail_exit
        end

        mem32[pty_ptr + pty.Pty.master_fd] = saved_mfd:32
        a0 = pty_ptr
        invoke pty.pty_flush_tx
        if res ~= 0 then
            a0 = 10
            tail_invoke fail_exit
        end
        tmp:32 = mem32[pty_ptr + pty.Pty.tx_head]
        if tmp:32 ~= 3 then
            a0 = 10
            tail_invoke fail_exit
        end

        // Drain output until EOF and verify "GOT:hello"
        a0 = pty_ptr
        addr.near @a1, g_out
        a2 = 4096
        invoke drain_pty_until_eof
        if res <s 0 then
            a0 = 11
            tail_invoke fail_exit
        end
        out_len = res

        addr.near @a0, g_out
        a1 = out_len
        addr.near @a2, expect_test2
        a3 = EXPECT_TEST2_LEN
        invoke mem_contains
        if res ~= 1 then
            a0 = 12
            tail_invoke fail_exit
        end

        // Reap second child and assert exit code 0
        a0:32 = mem32[pty_ptr + pty.Pty.child_pid]
        addr.near @a1, g_status
        a2 = 0
        a3 = 0
        invoke linux.sys_wait4
        tmp:32 = mem32[pty_ptr + pty.Pty.child_pid]
        if res ~= tmp then
            a0 = 13
            tail_invoke fail_exit
        end
        addr.near @tmp2, g_status
        tmp:32 = mem32[tmp2]
        tmp:32 >>= 8
        tmp:32 &= 0xFF
        if tmp:32 ~= 0 then
            a0 = 13
            tail_invoke fail_exit
        end

        // Close cleanly
        tmp = 0
        mem32[pty_ptr + pty.Pty.alive] = tmp:32
        a0 = pty_ptr
        invoke pty.pty_close
        tmp:32 = mem32[pty_ptr + pty.Pty.master_fd]
        tmp2 = -1
        if tmp:32 ~= tmp2:32 then
            a0 = 14
            tail_invoke fail_exit
        end
        tmp:32 = mem32[pty_ptr + pty.Pty.alive]
        if tmp:32 ~= 0 then
            a0 = 14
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
emit pty.text

EXPECT_TEST1_LEN = 37
EXPECT_TEST2_LEN = 9
MSG_PASS_LEN     = 75
MSG_FAIL_LEN     = 14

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

assert (expect_test1_end - expect_test1) == EXPECT_TEST1_LEN
assert (expect_test2_end - expect_test2) == EXPECT_TEST2_LEN
assert (msg_pass_end - msg_pass) == MSG_PASS_LEN
assert (msg_fail_end - msg_fail) == MSG_FAIL_LEN

align 0x1000
text_end:

region bss, address=text_end
g_pty:      reserve u8[pty.Pty.SIZE], align=16
g_out:      reserve u8[4096], align=16
g_cwd:      reserve u8[256], align=16
g_status:   reserve i32[1], align=4
bss_end:    reserve u8[0], align=16
end
