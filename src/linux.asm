// src/linux.asm — Layer 1: Dual-Arch Portable Linux Syscall Wrappers & Memory/String Primitives
// Dependencies: Layer 0 (abi.asm)
// Targets: aapcs64 (AArch64 Linux) & sysv_x64 (x86-64 Linux).
// All 45 routines have machine-checkable portable contracts.

if_arch x86
    bits 64
end

import "abi.asm" as abi

// ============================================================================
// Machine-Checkable Contracts (45 routines)
// ============================================================================

contract sys_exit_group
    inputs    abi.arg0
    outputs   none
    clobbers  abi.syscall_clobbers, flags
    stack_max 0
    noreturn
end

contract sys_read
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.syscall_clobbers, flags
    stack_max 0
    stack_net 0
end

contract sys_write
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.syscall_clobbers, flags
    stack_max 0
    stack_net 0
end

contract sys_write_all
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg4, abi.arg5, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 0
    stack_net 0
end

contract sys_openat
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3
    outputs   abi.ret0
    clobbers  abi.t0, abi.syscall_clobbers, flags
    stack_max 0
    stack_net 0
end

contract sys_close
    inputs    abi.arg0
    outputs   abi.ret0
    clobbers  abi.syscall_clobbers, flags
    stack_max 0
    stack_net 0
end

contract sys_lseek
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.syscall_clobbers, flags
    stack_max 0
    stack_net 0
end

contract sys_getdents64
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.syscall_clobbers, flags
    stack_max 0
    stack_net 0
end

contract sys_pipe2
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.syscall_clobbers, flags
    stack_max 0
    stack_net 0
end

contract sys_ioctl
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.syscall_clobbers, flags
    stack_max 0
    stack_net 0
end

contract sys_mmap
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5
    outputs   abi.ret0
    clobbers  abi.t0, abi.syscall_clobbers, flags
    stack_max 0
    stack_net 0
end

contract sys_mmap_anon
    inputs    abi.arg0
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.syscall_clobbers, flags
    stack_max 0
    stack_net 0
end

contract sys_munmap
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.syscall_clobbers, flags
    stack_max 0
    stack_net 0
end

contract sys_poll
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.arg2, abi.arg3, abi.arg4, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 48
    stack_net 0
end

contract sys_socket
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.syscall_clobbers, flags
    stack_max 0
    stack_net 0
end

contract sys_connect
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.syscall_clobbers, flags
    stack_max 0
    stack_net 0
end

contract sys_sendmsg
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.syscall_clobbers, flags
    stack_max 0
    stack_net 0
end

contract sys_recvmsg
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.syscall_clobbers, flags
    stack_max 0
    stack_net 0
end

contract sys_ftruncate
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.syscall_clobbers, flags
    stack_max 0
    stack_net 0
end

contract sys_memfd_create
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.syscall_clobbers, flags
    stack_max 0
    stack_net 0
end

contract sys_clock_gettime
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.syscall_clobbers, flags
    stack_max 0
    stack_net 0
end

contract now_mono_ms
    inputs    none
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.t0, abi.syscall_clobbers, flags
    stack_max 32
    stack_net 0
end

contract sys_nanosleep
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.syscall_clobbers, flags
    stack_max 0
    stack_net 0
end

contract sys_getpid
    inputs    none
    outputs   abi.ret0
    clobbers  abi.syscall_clobbers, flags
    stack_max 0
    stack_net 0
end

contract sys_fork_raw
    inputs    none
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.t0, abi.syscall_clobbers, flags
    stack_max 0
    stack_net 0
end

contract sys_execve
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.syscall_clobbers, flags
    stack_max 0
    stack_net 0
end

contract sys_wait4
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3
    outputs   abi.ret0
    clobbers  abi.t0, abi.syscall_clobbers, flags
    stack_max 0
    stack_net 0
end

contract sys_kill
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.syscall_clobbers, flags
    stack_max 0
    stack_net 0
end

contract sys_setsid
    inputs    none
    outputs   abi.ret0
    clobbers  abi.syscall_clobbers, flags
    stack_max 0
    stack_net 0
end

contract sys_dup2
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.arg2, abi.syscall_clobbers, flags
    stack_max 0
    stack_net 0
end

contract sys_fcntl
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.syscall_clobbers, flags
    stack_max 0
    stack_net 0
end

contract sys_chdir
    inputs    abi.arg0
    outputs   abi.ret0
    clobbers  abi.syscall_clobbers, flags
    stack_max 0
    stack_net 0
end

contract sys_readlinkat
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3
    outputs   abi.ret0
    clobbers  abi.t0, abi.syscall_clobbers, flags
    stack_max 0
    stack_net 0
end

contract sys_rt_sigprocmask
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3
    outputs   abi.ret0
    clobbers  abi.t0, abi.syscall_clobbers, flags
    stack_max 0
    stack_net 0
end

contract sys_rt_sigaction
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3
    outputs   abi.ret0
    clobbers  abi.t0, abi.syscall_clobbers, flags
    stack_max 0
    stack_net 0
end

contract sys_signalfd4
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3
    outputs   abi.ret0
    clobbers  abi.t0, abi.syscall_clobbers, flags
    stack_max 0
    stack_net 0
end

contract sys_timerfd_create
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.syscall_clobbers, flags
    stack_max 0
    stack_net 0
end

contract sys_timerfd_settime
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3
    outputs   abi.ret0
    clobbers  abi.t0, abi.syscall_clobbers, flags
    stack_max 0
    stack_net 0
end

contract mem_copy
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.arg1, abi.arg2, abi.arg3, abi.t0, flags
    stack_max 0
    stack_net 0
end

contract mem_zero
    inputs    abi.arg0, abi.arg1
    outputs   none
    clobbers  abi.arg0, abi.arg1, abi.arg2, flags
    stack_max 0
    stack_net 0
end

contract mem_set32
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   none
    clobbers  abi.arg0, abi.arg2, flags
    stack_max 0
    stack_net 0
end

contract mem_eq
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.t0, flags
    stack_max 0
    stack_net 0
end

contract cstr_len
    inputs    abi.arg0
    outputs   abi.ret0
    clobbers  abi.arg1, abi.arg2, flags
    stack_max 0
    stack_net 0
end

contract cstr_eq
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, flags
    stack_max 0
    stack_net 0
end

contract env_lookup
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg2, abi.arg3, abi.arg4, abi.arg5, flags
    stack_max 0
    stack_net 0
end

// ============================================================================
// Implementation
// ============================================================================

region text, align=16

sys_exit_group:
    do
        if_arch aarch64
            mov x8, abi.SYS_EXIT_GROUP
            svc 0
            brk 0
        elseif_arch x86
            mov eax, abi.SYS_EXIT_GROUP
            syscall
            ud2
        end
    end

sys_read:
    do
        if_arch aarch64
            mov x8, abi.SYS_READ
            svc 0
        elseif_arch x86
            mov eax, abi.SYS_READ
            syscall
        end
        ret
    end

sys_write:
    do
        if_arch aarch64
            mov x8, abi.SYS_WRITE
            svc 0
        elseif_arch x86
            mov eax, abi.SYS_WRITE
            syscall
        end
        ret
    end

// sys_write_all(arg0=fd, arg1=buf, arg2=len) -> ret0=0 on ok or -errno
sys_write_all:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2
        let ptr @ abi.arg4, rem @ abi.arg5
        let fd_saved @ abi.t0, tmp @ abi.t1
        let res @ abi.ret0
        fd_saved = a0
        ptr = a1
        rem = a2
        while rem ~= 0 do
            a0 = fd_saved
            a1 = ptr
            a2 = rem
            if_arch aarch64
                mov x8, abi.SYS_WRITE
                svc 0
            elseif_arch x86
                mov eax, abi.SYS_WRITE
                syscall
            end
            if res >s 0 then
                ptr += res
                rem -= res
            else
                tmp = -abi.EINTR
                if res ~= tmp then
                    if res == 0 then
                        res = -abi.EPIPE
                    end
                    ret
                end
            end
        end
        res = 0
        ret
    end

sys_openat:
    do
        if_arch aarch64
            mov x8, abi.SYS_OPENAT
            svc 0
        elseif_arch x86
            mov r10, rcx
            mov eax, abi.SYS_OPENAT
            syscall
        end
        ret
    end

sys_close:
    do
        if_arch aarch64
            mov x8, abi.SYS_CLOSE
            svc 0
        elseif_arch x86
            mov eax, abi.SYS_CLOSE
            syscall
        end
        ret
    end

sys_lseek:
    do
        if_arch aarch64
            mov x8, abi.SYS_LSEEK
            svc 0
        elseif_arch x86
            mov eax, abi.SYS_LSEEK
            syscall
        end
        ret
    end

sys_getdents64:
    do
        if_arch aarch64
            mov x8, abi.SYS_GETDENTS64
            svc 0
        elseif_arch x86
            mov eax, abi.SYS_GETDENTS64
            syscall
        end
        ret
    end

sys_pipe2:
    do
        if_arch aarch64
            mov x8, abi.SYS_PIPE2
            svc 0
        elseif_arch x86
            mov eax, abi.SYS_PIPE2
            syscall
        end
        ret
    end

sys_ioctl:
    do
        if_arch aarch64
            mov x8, abi.SYS_IOCTL
            svc 0
        elseif_arch x86
            mov eax, abi.SYS_IOCTL
            syscall
        end
        ret
    end

sys_mmap:
    do
        if_arch aarch64
            mov x8, abi.SYS_MMAP
            svc 0
        elseif_arch x86
            mov r10, rcx
            mov eax, abi.SYS_MMAP
            syscall
        end
        ret
    end

// sys_mmap_anon(arg0=size) -> ret0=ptr (or negative errno)
sys_mmap_anon:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2
        let a4 @ abi.arg4, a5 @ abi.arg5
        a1 = a0
        a0 = 0
        a2 = abi.PROT_READ | abi.PROT_WRITE
        a4 = -1
        a5 = 0
        if_arch aarch64
            mov x3, abi.MAP_PRIVATE | abi.MAP_ANONYMOUS
            mov x8, abi.SYS_MMAP
            svc 0
        elseif_arch x86
            mov r10d, abi.MAP_PRIVATE | abi.MAP_ANONYMOUS
            mov eax, abi.SYS_MMAP
            syscall
        end
        ret
    end

sys_munmap:
    do
        if_arch aarch64
            mov x8, abi.SYS_MUNMAP
            svc 0
        elseif_arch x86
            mov eax, abi.SYS_MUNMAP
            syscall
        end
        ret
    end

// sys_poll(arg0=fds, arg1=nfds, arg2=timeout_ms) -> ret0
sys_poll:
    do
        if_arch aarch64
            sub sp, sp, 16
            cmp w2, 0
            b.lt .ppoll_inf
            mov w2, w2
            mov x9, 1000
            udiv x10, x2, x9
            mul x9, x10, x9
            sub x9, x2, x9
            movz x3, 0x4240
            movk x3, 0x000f, lsl 16
            mul x9, x9, x3
            str x10, [sp, abi.Timespec.tv_sec]
            str x9, [sp, abi.Timespec.tv_nsec]
            mov x2, sp
            b .ppoll_call
        .ppoll_inf:
            mov x2, 0
        .ppoll_call:
            mov x3, 0
            mov x4, 8
            mov x8, abi.SYS_PPOLL
            svc 0
            add sp, sp, 16
        elseif_arch x86
            mov eax, abi.SYS_POLL
            syscall
        end
        ret
    end

sys_socket:
    do
        if_arch aarch64
            mov x8, abi.SYS_SOCKET
            svc 0
        elseif_arch x86
            mov eax, abi.SYS_SOCKET
            syscall
        end
        ret
    end

sys_connect:
    do
        if_arch aarch64
            mov x8, abi.SYS_CONNECT
            svc 0
        elseif_arch x86
            mov eax, abi.SYS_CONNECT
            syscall
        end
        ret
    end

sys_sendmsg:
    do
        if_arch aarch64
            mov x8, abi.SYS_SENDMSG
            svc 0
        elseif_arch x86
            mov eax, abi.SYS_SENDMSG
            syscall
        end
        ret
    end

sys_recvmsg:
    do
        if_arch aarch64
            mov x8, abi.SYS_RECVMSG
            svc 0
        elseif_arch x86
            mov eax, abi.SYS_RECVMSG
            syscall
        end
        ret
    end

sys_ftruncate:
    do
        if_arch aarch64
            mov x8, abi.SYS_FTRUNCATE
            svc 0
        elseif_arch x86
            mov eax, abi.SYS_FTRUNCATE
            syscall
        end
        ret
    end

sys_memfd_create:
    do
        if_arch aarch64
            mov x8, abi.SYS_MEMFD_CREATE
            svc 0
        elseif_arch x86
            mov eax, abi.SYS_MEMFD_CREATE
            syscall
        end
        ret
    end

sys_clock_gettime:
    do
        if_arch aarch64
            mov x8, abi.SYS_CLOCK_GETTIME
            svc 0
        elseif_arch x86
            mov eax, abi.SYS_CLOCK_GETTIME
            syscall
        end
        ret
    end

// now_mono_ms() -> ret0=monotonic milliseconds
now_mono_ms:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, sec @ abi.arg2
        let mul_c @ abi.t0, res @ abi.ret0
        frame save abi.lr, locals(ts: abi.Timespec), align 16
            a0 = abi.CLOCK_MONOTONIC
            addr_stack @a1, frame.ts
            invoke sys_clock_gettime
            sec = mem64[stack + frame.ts + abi.Timespec.tv_sec]
            mul_c = 1000
            sec *= mul_c
            res = mem64[stack + frame.ts + abi.Timespec.tv_nsec]
            // Exact reciprocal for tv_nsec in [0, 999_999_999]: (tv_nsec * 1125899907) >> 50 == tv_nsec / 1_000_000
            movi @mul_c, 1125899907
            res *= mul_c
            res >>= 50
            res += sec
        end
        ret
    end

sys_nanosleep:
    do
        if_arch aarch64
            mov x8, abi.SYS_NANOSLEEP
            svc 0
        elseif_arch x86
            mov eax, abi.SYS_NANOSLEEP
            syscall
        end
        ret
    end

sys_getpid:
    do
        if_arch aarch64
            mov x8, abi.SYS_GETPID
            svc 0
        elseif_arch x86
            mov eax, abi.SYS_GETPID
            syscall
        end
        ret
    end

// sys_fork_raw() -> ret0=0 in child, child_pid in parent, or -errno
sys_fork_raw:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2
        let a4 @ abi.arg4
        a0 = abi.SIGCHLD
        a1 = 0
        a2 = 0
        a4 = 0
        if_arch aarch64
            mov x3, 0
            mov x8, abi.SYS_CLONE
            svc 0
        elseif_arch x86
            xor r10d, r10d
            mov eax, abi.SYS_CLONE
            syscall
        end
        ret
    end

sys_execve:
    do
        if_arch aarch64
            mov x8, abi.SYS_EXECVE
            svc 0
        elseif_arch x86
            mov eax, abi.SYS_EXECVE
            syscall
        end
        ret
    end

sys_wait4:
    do
        if_arch aarch64
            mov x8, abi.SYS_WAIT4
            svc 0
        elseif_arch x86
            mov r10, rcx
            mov eax, abi.SYS_WAIT4
            syscall
        end
        ret
    end

sys_kill:
    do
        if_arch aarch64
            mov x8, abi.SYS_KILL
            svc 0
        elseif_arch x86
            mov eax, abi.SYS_KILL
            syscall
        end
        ret
    end

sys_setsid:
    do
        if_arch aarch64
            mov x8, abi.SYS_SETSID
            svc 0
        elseif_arch x86
            mov eax, abi.SYS_SETSID
            syscall
        end
        ret
    end

// sys_dup2(arg0=oldfd, arg1=newfd) -> ret0
sys_dup2:
    do
        if_arch aarch64
            cmp w0, w1
            b.eq .dup2_same
            mov x2, 0
            mov x8, abi.SYS_DUP3
            svc 0
        .dup2_same:
        elseif_arch x86
            mov eax, abi.SYS_DUP2
            syscall
        end
        ret
    end

sys_fcntl:
    do
        if_arch aarch64
            mov x8, abi.SYS_FCNTL
            svc 0
        elseif_arch x86
            mov eax, abi.SYS_FCNTL
            syscall
        end
        ret
    end

sys_chdir:
    do
        if_arch aarch64
            mov x8, abi.SYS_CHDIR
            svc 0
        elseif_arch x86
            mov eax, abi.SYS_CHDIR
            syscall
        end
        ret
    end

sys_readlinkat:
    do
        if_arch aarch64
            mov x8, abi.SYS_READLINKAT
            svc 0
        elseif_arch x86
            mov r10, rcx
            mov eax, abi.SYS_READLINKAT
            syscall
        end
        ret
    end

sys_rt_sigprocmask:
    do
        if_arch aarch64
            mov x8, abi.SYS_RT_SIGPROCMASK
            svc 0
        elseif_arch x86
            mov r10, rcx
            mov eax, abi.SYS_RT_SIGPROCMASK
            syscall
        end
        ret
    end

sys_rt_sigaction:
    do
        if_arch aarch64
            mov x8, abi.SYS_RT_SIGACTION
            svc 0
        elseif_arch x86
            mov r10, rcx
            mov eax, abi.SYS_RT_SIGACTION
            syscall
        end
        ret
    end

sys_signalfd4:
    do
        if_arch aarch64
            mov x8, abi.SYS_SIGNALFD4
            svc 0
        elseif_arch x86
            mov r10, rcx
            mov eax, abi.SYS_SIGNALFD4
            syscall
        end
        ret
    end

sys_timerfd_create:
    do
        if_arch aarch64
            mov x8, abi.SYS_TIMERFD_CREATE
            svc 0
        elseif_arch x86
            mov eax, abi.SYS_TIMERFD_CREATE
            syscall
        end
        ret
    end

sys_timerfd_settime:
    do
        if_arch aarch64
            mov x8, abi.SYS_TIMERFD_SETTIME
            svc 0
        elseif_arch x86
            mov r10, rcx
            mov eax, abi.SYS_TIMERFD_SETTIME
            syscall
        end
        ret
    end

// ============================================================================
// Portable Memory & C-String Primitives (stack_max 0)
// ============================================================================

// mem_copy(arg0=dst, arg1=src, arg2=len) -> ret0=original dst
mem_copy:
    do
        let dst @ abi.arg0, src @ abi.arg1, len @ abi.arg2
        let p @ abi.arg3, tmp @ abi.t0
        let res @ abi.ret0
        p = dst
        while len >=u 8 do
            tmp = mem64[src]
            mem64[p] = tmp
            src += 8
            p += 8
            len -= 8
        end
        while len ~= 0 do
            tmp = mem8[src]
            mem8[p] = tmp
            src += 1
            p += 1
            len -= 1
        end
        res := dst
        ret
    end

// mem_zero(arg0=dst, arg1=len)
mem_zero:
    do
        let dst @ abi.arg0, len @ abi.arg1, z @ abi.arg2
        z = 0
        while len >=u 8 do
            mem64[dst] = z
            dst += 8
            len -= 8
        end
        while len ~= 0 do
            mem8[dst] = z
            dst += 1
            len -= 1
        end
        ret
    end

// mem_set32(arg0=dst_u32, arg1=val_u32, arg2=count_u32)
mem_set32:
    do
        let dst @ abi.arg0, val @ abi.arg1, cnt @ abi.arg2
        while cnt ~= 0 do
            mem32[dst] = val
            dst += 4
            cnt -= 1
        end
        ret
    end

// mem_eq(arg0=a, arg1=b, arg2=len) -> ret0=1 if equal else 0
mem_eq:
    do
        let a @ abi.arg0, b @ abi.arg1, len @ abi.arg2
        let ca @ abi.arg3, cb @ abi.t0
        let res @ abi.ret0
        while len ~= 0 do
            ca = mem8[a]
            cb = mem8[b]
            if ca ~= cb then
                res = 0
                ret
            end
            a += 1
            b += 1
            len -= 1
        end
        res = 1
        ret
    end

// cstr_len(arg0=s) -> ret0=length (excluding NUL)
cstr_len:
    do
        let s @ abi.arg0, p @ abi.arg1, ch_val @ abi.arg2
        let res @ abi.ret0
        if s == 0 then
            res = 0
            ret
        end
        p = s
        ch_val = mem8[p]
        while ch_val ~= 0 do
            p += 1
            ch_val = mem8[p]
        end
        p -= s
        res = p
        ret
    end

// cstr_eq(arg0=a, arg1=b) -> ret0=1 if equal else 0
cstr_eq:
    do
        let a @ abi.arg0, b @ abi.arg1
        let ca @ abi.arg2, cb @ abi.arg3
        let res @ abi.ret0
        repeat
            ca = mem8[a]
            cb = mem8[b]
            if ca ~= cb then
                res = 0
                ret
            end
            a += 1
            b += 1
        until ca == 0
        res = 1
        ret
    end

// env_lookup(arg0=char** envp, arg1=key_with_eq_cstr e.g. "DISPLAY=") -> ret0=val_cstr or 0
env_lookup:
    do
        let envp @ abi.arg0, key @ abi.arg1
        let entry @ abi.arg2, kp @ abi.arg3
        let kc @ abi.arg4, ec @ abi.arg5
        let res @ abi.ret0
        if envp == 0 then
            res = 0
            ret
        end
        if key == 0 then
            res = 0
            ret
        end
        entry = mem64[envp]
        while entry ~= 0 do
            kp = key
            kc = mem8[kp]
            while kc ~= 0 do
                ec = mem8[entry]
                if kc ~= ec then
                    break
                end
                kp += 1
                entry += 1
                kc = mem8[kp]
            end
            if kc == 0 then
                res = entry
                ret
            end
            envp += 8
            entry = mem64[envp]
        end
        res = 0
        ret
    end

end
