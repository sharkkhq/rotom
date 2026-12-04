// src/pty.asm — Layer 2: Dual-Arch Portable Linux PTY Lifecycle, Non-Blocking I/O & Child Process Control
// Dependencies: Layer 0 (abi.asm), Layer 1 (linux.asm)
// Targets: aapcs64 (AArch64 Linux) & sysv_x64 (x86-64 Linux).
// All 9 routines have machine-checkable portable contracts.

if_arch x86
    bits 64
end

import "abi.asm" as abi
import "linux.asm" as linux

// ============================================================================
// Constants & Caller-Owned Pty Struct
// ============================================================================

PTY_TX_CAP  = 16384
PTY_TX_MASK = PTY_TX_CAP - 1

struct Pty
    master_fd:   i32             // +0   (-1 if closed)
    child_pid:   i32             // +4   (>0 if spawned)
    rows:        u16             // +8
    cols:        u16             // +10
    alive:       u32             // +12  1 if child active, 0 if exited/closed
    exit_status: i32             // +16  raw wait4 status
    tx_head:     u32             // +20  ring read index (0..PTY_TX_CAP-1)
    tx_tail:     u32             // +24  ring write index (0..PTY_TX_CAP-1)
    tx_len:      u32             // +28  queued bytes pending write to master_fd
    tx_buf:      u8[PTY_TX_CAP]  // +32..16415
end
assert Pty.SIZE == 16416
assert Pty.master_fd == 0
assert Pty.child_pid == 4
assert Pty.rows == 8
assert Pty.cols == 10
assert Pty.alive == 12
assert Pty.exit_status == 16
assert Pty.tx_head == 20
assert Pty.tx_tail == 24
assert Pty.tx_len == 28
assert Pty.tx_buf == 32

// ============================================================================
// Machine-Checkable Portable Contracts (9 routines)
// ============================================================================

contract pty_u32_to_dec
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, flags
    stack_max 0
    stack_net 0
end

contract pty_has_prefix
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, flags
    stack_max 0
    stack_net 0
end

contract pty_spawn
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 2400
    stack_net 0
end

contract pty_resize
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.t0, abi.syscall_clobbers, flags
    stack_max 64
    stack_net 0
end

contract pty_queue_write
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 96
    stack_net 0
end

contract pty_flush_tx
    inputs    abi.arg0
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 64
    stack_net 0
end

contract pty_read
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.arg0, abi.syscall_clobbers, flags
    stack_max 0
    stack_net 0
end

contract pty_get_cwd
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.syscall_clobbers, flags
    stack_max 96
    stack_net 0
end

contract pty_close
    inputs    abi.arg0
    outputs   none
    clobbers  abi.arg0, abi.arg1, abi.ret0, abi.t0, abi.syscall_clobbers, flags
    stack_max 32
    stack_net 0
end

// ============================================================================
// Implementation
// ============================================================================

region text, align=16

// Internal: pty_u32_to_dec(arg0=dst, arg1=val:u32) -> ret0=ptr after last digit
pty_u32_to_dec:
    do
        let dst @ abi.arg0, val @ abi.arg1
        let start @ abi.arg2, q @ abi.arg3
        let magic @ abi.arg4, ten @ abi.arg5
        let tmp @ abi.t0, res @ abi.ret0

        val:32 = val:32
        if val:32 == 0 then
            tmp = '0'
            mem8[dst] = tmp
            dst += 1
            res := dst
            ret
        end

        start = dst
        // Exact reciprocal for all u32 in [0, 2^32 - 1]: (val * 0xCCCCCCCD) >> 35 == val / 10
        movi @magic, 0xCCCCCCCD
        ten = 10
        repeat
            q = val
            q *= magic
            q >>= 35
            tmp = q
            tmp *= ten
            val -= tmp
            val += '0'
            mem8[dst] = val
            dst += 1
            val = q
        until val == 0

        // Reverse written digits in-place
        q = dst
        q -= 1
        while start <u q do
            val = mem8[start]
            tmp = mem8[q]
            mem8[start] = tmp
            mem8[q] = val
            start += 1
            q -= 1
        end

        res := dst
        ret
    end

// Internal: pty_has_prefix(arg0=str, arg1=prefix) -> ret0=1 if str starts with prefix else 0
pty_has_prefix:
    do
        let str @ abi.arg0, pfx @ abi.arg1
        let pc @ abi.arg2, sc @ abi.arg3
        let res @ abi.ret0

        pc = mem8[pfx]
        while pc ~= 0 do
            sc = mem8[str]
            if pc ~= sc then
                res = 0
                ret
            end
            str += 1
            pfx += 1
            pc = mem8[pfx]
        end
        res = 1
        ret
    end

// pty_spawn(arg0=Pty*, arg1=cols_u32, arg2=rows_u32, arg3=envp_ptr, arg4=opt_cwd_cstr, arg5=opt_cmd_cstr)
// -> ret0=0 on success or -errno
pty_spawn:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2
        let a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
        let tmp @ abi.t0, res @ abi.ret0
        let pty_ptr @ abi.s0, envp @ abi.s1
        let mfd @ abi.s2, sfd @ abi.s3
        let env_out @ abi.s4, cnt @ abi.s5

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, locals(ws: abi.Winsize, int_arg: i32, saved_cols: u32, saved_rows: u32, sigmask: u64, saved_cwd: u64, saved_cmd: u64, sa: abi.KernelSigAction, pts_path: u8[32], argv: u64[4], child_envp: u64[256]), align 16
            pty_ptr = a0
            envp = a3
            mfd = -1
            sfd = -1

            // Clamp cols and rows to 1..65535
            a1:32 = a1:32
            if a1:32 <u 1 then
                a1:32 = 1
            end
            tmp = 65535
            if a1:32 >u tmp:32 then
                a1:32 = tmp:32
            end
            a2:32 = a2:32
            if a2:32 <u 1 then
                a2:32 = 1
            end
            if a2:32 >u tmp:32 then
                a2:32 = tmp:32
            end
            mem32[stack + frame.saved_cols] = a1:32
            mem32[stack + frame.saved_rows] = a2:32
            mem64[stack + frame.saved_cwd] = a4
            mem64[stack + frame.saved_cmd] = a5

            // Zero Pty and initialize master_fd = -1
            a0 = pty_ptr
            a1 = Pty.SIZE
            invoke linux.mem_zero
            tmp = -1
            mem32[pty_ptr + Pty.master_fd] = tmp:32

            // Open /dev/ptmx
            a0 = abi.AT_FDCWD
            addr.near @a1, str_dev_ptmx
            movi @a2, abi.O_RDWR | abi.O_NOCTTY | abi.O_NONBLOCK | abi.O_CLOEXEC
            a3 = 0
            invoke linux.sys_openat

            if res >=s 0 then
                mfd = res

                // Unlock slave: int zero = 0; ioctl(mfd, TIOCSPTLCK, &zero)
                tmp = 0
                mem32[stack + frame.int_arg] = tmp:32
                a0 = mfd
                movi @a1, abi.TIOCSPTLCK
                addr_stack @a2, frame.int_arg
                invoke linux.sys_ioctl

                if res >=s 0 then
                    // Acquire slave fd via TIOCGPTPEER
                    a0 = mfd
                    a1 = abi.TIOCGPTPEER
                    movi @a2, abi.O_RDWR | abi.O_NOCTTY | abi.O_CLOEXEC
                    invoke linux.sys_ioctl

                    if res <s 0 then
                        // Fallback: TIOCGPTN -> format "/dev/pts/<ptn>" -> openat
                        a0 = mfd
                        movi @a1, abi.TIOCGPTN
                        addr_stack @a2, frame.int_arg
                        invoke linux.sys_ioctl

                        if res >=s 0 then
                            addr_stack @a0, frame.pts_path
                            addr.near @a1, str_dev_pts_pfx
                            a2 = 9
                            invoke linux.mem_copy

                            addr_stack @a0, frame.pts_path + 9
                            a1:32 = mem32[stack + frame.int_arg]
                            invoke pty_u32_to_dec
                            tmp = 0
                            mem8[res] = tmp

                            a0 = abi.AT_FDCWD
                            addr_stack @a1, frame.pts_path
                            movi @a2, abi.O_RDWR | abi.O_NOCTTY | abi.O_CLOEXEC
                            a3 = 0
                            invoke linux.sys_openat
                        end
                    end

                    if res >=s 0 then
                        sfd = res

                        // Set initial Winsize on master_fd
                        tmp:32 = mem32[stack + frame.saved_rows]
                        mem16[stack + frame.ws + abi.Winsize.ws_row] = tmp
                        tmp:32 = mem32[stack + frame.saved_cols]
                        mem16[stack + frame.ws + abi.Winsize.ws_col] = tmp
                        tmp = 0
                        mem16[stack + frame.ws + abi.Winsize.ws_xpixel] = tmp
                        mem16[stack + frame.ws + abi.Winsize.ws_ypixel] = tmp

                        a0 = mfd
                        a1 = abi.TIOCSWINSZ
                        addr_stack @a2, frame.ws
                        invoke linux.sys_ioctl

                        if res >=s 0 then
                            // Fork child
                            invoke linux.sys_fork_raw

                            if res >s 0 then
                                // ---- Parent (res = child_pid > 0) ----
                                cnt = res
                                a0 = sfd
                                invoke linux.sys_close      // CRITICAL: parent must not keep slave fd open

                                mem32[pty_ptr + Pty.master_fd] = mfd:32
                                mem32[pty_ptr + Pty.child_pid] = cnt:32
                                tmp:32 = mem32[stack + frame.saved_rows]
                                mem16[pty_ptr + Pty.rows] = tmp
                                tmp:32 = mem32[stack + frame.saved_cols]
                                mem16[pty_ptr + Pty.cols] = tmp
                                tmp = 1
                                mem32[pty_ptr + Pty.alive] = tmp:32
                                res = 0
                            elseif res == 0 then
                                // ---- Child (res == 0) ----
                                // Close master_fd in child
                                a0 = mfd
                                invoke linux.sys_close

                                // Unblock ALL signals so child does not inherit parent's blocked SIGCHLD
                                tmp = 0
                                mem64[stack + frame.sigmask] = tmp
                                a0 = abi.SIG_SETMASK
                                addr_stack @a1, frame.sigmask
                                a2 = 0
                                a3 = 8
                                invoke linux.sys_rt_sigprocmask

                                // Reset SIGPIPE to SIG_DFL
                                addr_stack @a0, frame.sa
                                a1 = abi.KernelSigAction.SIZE
                                invoke linux.mem_zero
                                a0 = abi.SIGPIPE
                                addr_stack @a1, frame.sa
                                a2 = 0
                                a3 = 8
                                invoke linux.sys_rt_sigaction

                                // New session & controlling terminal
                                invoke linux.sys_setsid
                                a0 = sfd
                                a1 = abi.TIOCSCTTY
                                a2 = 0
                                invoke linux.sys_ioctl

                                // Attach slave PTY to stdin/stdout/stderr
                                a0 = sfd
                                a1 = 0
                                invoke linux.sys_dup2
                                a0 = sfd
                                a1 = 1
                                invoke linux.sys_dup2
                                a0 = sfd
                                a1 = 2
                                invoke linux.sys_dup2

                                if sfd >s 2 then
                                    a0 = sfd
                                    invoke linux.sys_close
                                end

                                // Optional chdir
                                a0 = mem64[stack + frame.saved_cwd]
                                if a0 ~= 0 then
                                    tmp = mem8[a0]
                                    if tmp ~= 0 then
                                        invoke linux.sys_chdir
                                    end
                                end

                                // Copy up to 253 pointers from incoming envp, skipping TERM= and COLORTERM=
                                addr_stack @env_out, frame.child_envp
                                cnt = 0
                                mfd = envp                  // reuse s2 as cursor over incoming envp
                                if mfd ~= 0 then
                                    while cnt <u 253 do
                                        sfd = mem64[mfd]    // reuse s3 as current env entry ptr
                                        if sfd == 0 then
                                            break
                                        end
                                        mfd += 8

                                        a0 = sfd
                                        addr.near @a1, str_term_key
                                        invoke pty_has_prefix
                                        if res == 0 then
                                            a0 = sfd
                                            addr.near @a1, str_colorterm_key
                                            invoke pty_has_prefix
                                            if res == 0 then
                                                mem64[env_out + cnt * 8] = sfd
                                                cnt += 1
                                            end
                                        end
                                    end
                                end

                                addr.near @tmp, str_term_env
                                mem64[env_out + cnt * 8] = tmp
                                cnt += 1
                                addr.near @tmp, str_colorterm_env
                                mem64[env_out + cnt * 8] = tmp
                                cnt += 1
                                tmp = 0
                                mem64[env_out + cnt * 8] = tmp

                                // Exec command or login/default shell
                                tmp = mem64[stack + frame.saved_cmd]
                                if tmp ~= 0 then
                                    // argv = ["/bin/sh", "-c", opt_cmd_cstr, NULL]
                                    addr.near @a0, str_bin_sh
                                    mem64[stack + frame.argv + 0] = a0
                                    addr.near @a1, str_dash_c
                                    mem64[stack + frame.argv + 8] = a1
                                    mem64[stack + frame.argv + 16] = tmp
                                    tmp = 0
                                    mem64[stack + frame.argv + 24] = tmp

                                    addr_stack @a1, frame.argv
                                    a2 = env_out
                                    invoke linux.sys_execve
                                else
                                    a0 = envp
                                    addr.near @a1, str_shell_key
                                    invoke linux.env_lookup
                                    if res ~= 0 then
                                        tmp = mem8[res]
                                        if tmp ~= 0 then
                                            mem64[stack + frame.argv + 0] = res
                                            tmp = 0
                                            mem64[stack + frame.argv + 8] = tmp
                                            a0 := res
                                            addr_stack @a1, frame.argv
                                            a2 = env_out
                                            invoke linux.sys_execve
                                        end
                                    end

                                    addr.near @a0, str_bin_sh
                                    mem64[stack + frame.argv + 0] = a0
                                    tmp = 0
                                    mem64[stack + frame.argv + 8] = tmp
                                    addr_stack @a1, frame.argv
                                    a2 = env_out
                                    invoke linux.sys_execve
                                end

                                a0 = 127
                                invoke linux.sys_exit_group
                            end
                        end
                    end
                end
            end

            // Error cleanup path (res < 0)
            if res <s 0 then
                cnt = res
                if sfd >=s 0 then
                    a0 = sfd
                    invoke linux.sys_close
                end
                if mfd >=s 0 then
                    a0 = mfd
                    invoke linux.sys_close
                end
                res = cnt
            end
        end
        ret
    end

// pty_resize(arg0=Pty*, arg1=cols_u32, arg2=rows_u32) -> ret0=0 or -errno
pty_resize:
    do
        let pty_ptr @ abi.arg0, cols @ abi.arg1, rows @ abi.arg2
        let cur @ abi.arg3, tmp @ abi.t0, res @ abi.ret0

        // Clamp cols and rows to 1..65535
        cols:32 = cols:32
        if cols:32 <u 1 then
            cols:32 = 1
        end
        tmp = 65535
        if cols:32 >u tmp:32 then
            cols:32 = tmp:32
        end
        rows:32 = rows:32
        if rows:32 <u 1 then
            rows:32 = 1
        end
        if rows:32 >u tmp:32 then
            rows:32 = tmp:32
        end

        cur = mem16[pty_ptr + Pty.cols]
        if cur:32 == cols:32 then
            cur = mem16[pty_ptr + Pty.rows]
            if cur:32 == rows:32 then
                res = 0
                ret
            end
        end

        frame save abi.lr, locals(ws: abi.Winsize), align 16
            mem16[pty_ptr + Pty.cols] = cols
            mem16[pty_ptr + Pty.rows] = rows
            cur:32 = mem32[pty_ptr + Pty.master_fd]
            if cur:32 <s 0 then
                res = -abi.EBADF
            else
                mem16[stack + frame.ws + abi.Winsize.ws_row] = rows
                mem16[stack + frame.ws + abi.Winsize.ws_col] = cols
                tmp = 0
                mem16[stack + frame.ws + abi.Winsize.ws_xpixel] = tmp
                mem16[stack + frame.ws + abi.Winsize.ws_ypixel] = tmp

                pty_ptr:32 = cur:32
                cols = abi.TIOCSWINSZ
                addr_stack @rows, frame.ws
                invoke linux.sys_ioctl
            end
        end
        ret
    end

// pty_queue_write(arg0=Pty*, arg1=buf, arg2=len) -> ret0=bytes_accepted
pty_queue_write:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2
        let res @ abi.ret0
        let pty_ptr @ abi.s0, buf @ abi.s1, rem @ abi.s2
        let accepted @ abi.s3, to_copy @ abi.s4, first @ abi.s5
        let tmp @ abi.t0, tmp2 @ abi.t1

        if a2 == 0 then
            res = 0
            ret
        end

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, align 16
            pty_ptr = a0
            buf = a1
            rem = a2
            accepted = 0

            // If tx_len == 0 and master_fd >= 0, attempt one immediate non-blocking write
            tmp:32 = mem32[pty_ptr + Pty.tx_len]
            if tmp:32 == 0 then
                tmp:32 = mem32[pty_ptr + Pty.master_fd]
                if tmp:32 >=s 0 then
                    a0:32 = tmp:32
                    a1 = buf
                    a2 = rem
                    invoke linux.sys_write
                    if res >s 0 then
                        accepted += res
                        buf += res
                        rem -= res
                    end
                end
            end

            if rem ~= 0 then
                // Remaining capacity = PTY_TX_CAP - tx_len
                tmp = PTY_TX_CAP
                tmp2:32 = mem32[pty_ptr + Pty.tx_len]
                tmp -= tmp2
                if tmp ~= 0 then
                    // to_copy = min(rem, cap)
                    to_copy = rem
                    if to_copy >u tmp then
                        to_copy = tmp
                    end

                    // Contiguous space from tx_tail to end of tx_buf
                    tmp2:32 = mem32[pty_ptr + Pty.tx_tail]
                    first = PTY_TX_CAP
                    first -= tmp2
                    if first >u to_copy then
                        first = to_copy
                    end

                    // Copy first chunk: dst = &tx_buf[tail], src = buf, len = first
                    a0 = pty_ptr
                    a0 += Pty.tx_buf
                    a0 += tmp2
                    a1 = buf
                    a2 = first
                    invoke linux.mem_copy

                    // Check if second wrapped chunk is needed
                    a2 = to_copy
                    a2 -= first
                    if a2 ~= 0 then
                        a0 = pty_ptr
                        a0 += Pty.tx_buf
                        a1 = buf
                        a1 += first
                        invoke linux.mem_copy
                    end

                    // Update ring indices
                    tmp:32 = mem32[pty_ptr + Pty.tx_tail]
                    tmp:32 += to_copy:32
                    tmp:32 &= PTY_TX_MASK
                    mem32[pty_ptr + Pty.tx_tail] = tmp:32

                    tmp:32 = mem32[pty_ptr + Pty.tx_len]
                    tmp:32 += to_copy:32
                    mem32[pty_ptr + Pty.tx_len] = tmp:32

                    accepted += to_copy
                end
            end

            res = accepted
        end
        ret
    end

// pty_flush_tx(arg0=Pty*) -> ret0=remaining_tx_len (or -errno on fatal error)
pty_flush_tx:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2
        let res @ abi.ret0
        let pty_ptr @ abi.s0, chunk @ abi.s1
        let tmp @ abi.t0, tmp2 @ abi.t1

        tmp:32 = mem32[a0 + Pty.tx_len]
        if tmp:32 == 0 then
            res = 0
            ret
        end

        frame save abi.lr, abi.s0, abi.s1, align 16
            pty_ptr = a0
            tmp:32 = mem32[pty_ptr + Pty.master_fd]
            if tmp:32 <s 0 then
                res = -abi.EBADF
            else
                res = 0
                tmp2:32 = mem32[pty_ptr + Pty.tx_len]
                while tmp2:32 ~= 0 do
                    tmp:32 = mem32[pty_ptr + Pty.tx_head]
                    chunk = PTY_TX_CAP
                    chunk -= tmp
                    if chunk >u tmp2 then
                        chunk = tmp2
                    end

                    a0:32 = mem32[pty_ptr + Pty.master_fd]
                    a1 = pty_ptr
                    a1 += Pty.tx_buf
                    a1 += tmp
                    a2 = chunk
                    invoke linux.sys_write

                    if res >s 0 then
                        tmp:32 = mem32[pty_ptr + Pty.tx_head]
                        tmp:32 += res:32
                        tmp:32 &= PTY_TX_MASK
                        mem32[pty_ptr + Pty.tx_head] = tmp:32

                        tmp2:32 = mem32[pty_ptr + Pty.tx_len]
                        tmp2:32 -= res:32
                        mem32[pty_ptr + Pty.tx_len] = tmp2:32

                        if res ~= chunk then
                            res:32 = tmp2:32
                            break
                        end
                        if tmp2:32 == 0 then
                            res = 0
                            break
                        end
                    else
                        if res == 0 then
                            res:32 = mem32[pty_ptr + Pty.tx_len]
                            break
                        end
                        tmp = -abi.EAGAIN
                        if res == tmp then
                            res:32 = mem32[pty_ptr + Pty.tx_len]
                            break
                        end
                        tmp = -abi.EINTR
                        if res == tmp then
                            res:32 = mem32[pty_ptr + Pty.tx_len]
                            break
                        end
                        // Fatal -errno in res
                        break
                    end
                end
            end
        end
        ret
    end

// pty_read(arg0=Pty*, arg1=buf, arg2=cap) -> ret0=bytes_read or -errno
pty_read:
    do
        let a0 @ abi.arg0, res @ abi.ret0

        a0:32 = mem32[a0 + Pty.master_fd]
        if a0:32 <s 0 then
            res = -abi.EBADF
            ret
        end
        tail_invoke linux.sys_read
    end

// pty_get_cwd(arg0=Pty*, arg1=out_buf, arg2=cap) -> ret0=len or -errno
pty_get_cwd:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let tmp @ abi.t0, res @ abi.ret0
        let out_buf @ abi.s0, cap @ abi.s1, pid @ abi.s2

        if a1 == 0 then
            res = -abi.EINVAL
            ret
        end
        if a2 <u 2 then
            res = -abi.EINVAL
            ret
        end
        tmp:32 = mem32[a0 + Pty.child_pid]
        if tmp:32 <=s 0 then
            res = -abi.ESRCH
            ret
        end

        frame save abi.lr, abi.s0, abi.s1, abi.s2, locals(path: u8[32]), align 16
            out_buf = a1
            cap = a2
            pid:32 = tmp:32

            // Format "/proc/<child_pid>/cwd\0"
            addr_stack @a0, frame.path
            addr.near @a1, str_proc_pfx
            a2 = 6
            invoke linux.mem_copy

            addr_stack @a0, frame.path + 6
            a1:32 = pid:32
            invoke pty_u32_to_dec

            a0 := res
            addr.near @a1, str_cwd_sfx
            a2 = 5
            invoke linux.mem_copy

            a0 = abi.AT_FDCWD
            addr_stack @a1, frame.path
            a2 = out_buf
            a3 = cap
            a3 -= 1
            invoke linux.sys_readlinkat
            if res >=s 0 then
                tmp = 0
                mem8[out_buf + res] = tmp
            end
        end
        ret
    end

// pty_close(arg0=Pty*)
pty_close:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1
        let tmp @ abi.t0, pty_ptr @ abi.s0

        frame save abi.lr, abi.s0, align 16
            pty_ptr = a0
            tmp:32 = mem32[pty_ptr + Pty.master_fd]
            if tmp:32 >=s 0 then
                a1 = -1
                mem32[pty_ptr + Pty.master_fd] = a1:32
                a0:32 = tmp:32
                invoke linux.sys_close
            end

            tmp:32 = mem32[pty_ptr + Pty.alive]
            if tmp:32 ~= 0 then
                a1 = 0
                mem32[pty_ptr + Pty.alive] = a1:32
                tmp:32 = mem32[pty_ptr + Pty.child_pid]
                if tmp:32 >s 0 then
                    a0:32 = tmp:32
                    a1 = abi.SIGHUP
                    invoke linux.sys_kill
                end
            end
        end
        ret
    end

// ============================================================================
// Read-Only Strings (in RX text region so emit pty.text is self-contained)
// ============================================================================

align 8
str_dev_ptmx:       byte "/dev/ptmx", 0
str_dev_pts_pfx:    byte "/dev/pts/", 0
str_proc_pfx:       byte "/proc/", 0
str_cwd_sfx:        byte "/cwd", 0
str_bin_sh:         byte "/bin/sh", 0
str_dash_c:         byte "-c", 0
str_shell_key:      byte "SHELL=", 0
str_term_key:       byte "TERM=", 0
str_colorterm_key:  byte "COLORTERM=", 0
str_term_env:       byte "TERM=xterm-256color", 0
str_colorterm_env:  byte "COLORTERM=truecolor", 0

end
