// src/linux.asm — Layer 1: Pure x86-64 Linux Syscall Wrappers & Memory/String Primitives
// Dependencies: Layer 0 (abi.asm)
// All routines use SysV AMD64 ABI and have machine-checkable contracts.

bits 64

import "abi.asm" as abi

// ============================================================================
// Machine-Checkable Contracts
// ============================================================================

contract sys_exit_group
    inputs    rdi
    outputs   none
    clobbers  rax, rcx, r11, flags
    stack_max 0
    noreturn
end

contract sys_read
    inputs    rdi, rsi, rdx
    outputs   rax
    clobbers  rcx, r11, flags
    stack_max 0
    stack_net 0
end

contract sys_write
    inputs    rdi, rsi, rdx
    outputs   rax
    clobbers  rcx, r11, flags
    stack_max 0
    stack_net 0
end

contract sys_write_all
    inputs    rdi, rsi, rdx
    outputs   rax
    clobbers  rcx, rdx, rsi, r8, r9, r10, r11, flags
    stack_max 0
    stack_net 0
end

contract sys_openat
    inputs    rdi, rsi, rdx, rcx
    outputs   rax
    clobbers  rcx, r10, r11, flags
    stack_max 0
    stack_net 0
end

contract sys_close
    inputs    rdi
    outputs   rax
    clobbers  rcx, r11, flags
    stack_max 0
    stack_net 0
end

contract sys_lseek
    inputs    rdi, rsi, rdx
    outputs   rax
    clobbers  rcx, r11, flags
    stack_max 0
    stack_net 0
end

contract sys_getdents64
    inputs    rdi, rsi, rdx
    outputs   rax
    clobbers  rcx, r11, flags
    stack_max 0
    stack_net 0
end

contract sys_pipe2
    inputs    rdi, rsi
    outputs   rax
    clobbers  rcx, r11, flags
    stack_max 0
    stack_net 0
end

contract sys_ioctl
    inputs    rdi, rsi, rdx
    outputs   rax
    clobbers  rcx, r11, flags
    stack_max 0
    stack_net 0
end

contract sys_mmap
    inputs    rdi, rsi, rdx, rcx, r8, r9
    outputs   rax
    clobbers  rcx, r10, r11, flags
    stack_max 0
    stack_net 0
end

contract sys_mmap_anon
    inputs    rdi
    outputs   rax
    clobbers  rdi, rsi, rdx, rcx, r8, r9, r10, r11, flags
    stack_max 0
    stack_net 0
end

contract sys_munmap
    inputs    rdi, rsi
    outputs   rax
    clobbers  rcx, r11, flags
    stack_max 0
    stack_net 0
end

contract sys_poll
    inputs    rdi, rsi, rdx
    outputs   rax
    clobbers  rcx, r11, flags
    stack_max 0
    stack_net 0
end

contract sys_socket
    inputs    rdi, rsi, rdx
    outputs   rax
    clobbers  rcx, r11, flags
    stack_max 0
    stack_net 0
end

contract sys_connect
    inputs    rdi, rsi, rdx
    outputs   rax
    clobbers  rcx, r11, flags
    stack_max 0
    stack_net 0
end

contract sys_sendmsg
    inputs    rdi, rsi, rdx
    outputs   rax
    clobbers  rcx, r11, flags
    stack_max 0
    stack_net 0
end

contract sys_recvmsg
    inputs    rdi, rsi, rdx
    outputs   rax
    clobbers  rcx, r11, flags
    stack_max 0
    stack_net 0
end

contract sys_ftruncate
    inputs    rdi, rsi
    outputs   rax
    clobbers  rcx, r11, flags
    stack_max 0
    stack_net 0
end

contract sys_memfd_create
    inputs    rdi, rsi
    outputs   rax
    clobbers  rcx, r11, flags
    stack_max 0
    stack_net 0
end

contract sys_clock_gettime
    inputs    rdi, rsi
    outputs   rax
    clobbers  rcx, r11, flags
    stack_max 0
    stack_net 0
end

contract now_mono_ms
    inputs    none
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r11, flags
    stack_max 32
    stack_net 0
end

contract sys_nanosleep
    inputs    rdi, rsi
    outputs   rax
    clobbers  rcx, r11, flags
    stack_max 0
    stack_net 0
end

contract sys_getpid
    inputs    none
    outputs   rax
    clobbers  rcx, r11, flags
    stack_max 0
    stack_net 0
end

contract sys_fork_raw
    inputs    none
    outputs   rax
    clobbers  rdi, rsi, rdx, rcx, r8, r10, r11, flags
    stack_max 0
    stack_net 0
end

contract sys_execve
    inputs    rdi, rsi, rdx
    outputs   rax
    clobbers  rcx, r11, flags
    stack_max 0
    stack_net 0
end

contract sys_wait4
    inputs    rdi, rsi, rdx, rcx
    outputs   rax
    clobbers  rcx, r10, r11, flags
    stack_max 0
    stack_net 0
end

contract sys_kill
    inputs    rdi, rsi
    outputs   rax
    clobbers  rcx, r11, flags
    stack_max 0
    stack_net 0
end

contract sys_setsid
    inputs    none
    outputs   rax
    clobbers  rcx, r11, flags
    stack_max 0
    stack_net 0
end

contract sys_dup2
    inputs    rdi, rsi
    outputs   rax
    clobbers  rcx, r11, flags
    stack_max 0
    stack_net 0
end

contract sys_fcntl
    inputs    rdi, rsi, rdx
    outputs   rax
    clobbers  rcx, r11, flags
    stack_max 0
    stack_net 0
end

contract sys_chdir
    inputs    rdi
    outputs   rax
    clobbers  rcx, r11, flags
    stack_max 0
    stack_net 0
end

contract sys_readlinkat
    inputs    rdi, rsi, rdx, rcx
    outputs   rax
    clobbers  rcx, r10, r11, flags
    stack_max 0
    stack_net 0
end

contract sys_rt_sigprocmask
    inputs    rdi, rsi, rdx, rcx
    outputs   rax
    clobbers  rcx, r10, r11, flags
    stack_max 0
    stack_net 0
end

contract sys_rt_sigaction
    inputs    rdi, rsi, rdx, rcx
    outputs   rax
    clobbers  rcx, r10, r11, flags
    stack_max 0
    stack_net 0
end

contract sys_signalfd4
    inputs    rdi, rsi, rdx, rcx
    outputs   rax
    clobbers  rcx, r10, r11, flags
    stack_max 0
    stack_net 0
end

contract sys_timerfd_create
    inputs    rdi, rsi
    outputs   rax
    clobbers  rcx, r11, flags
    stack_max 0
    stack_net 0
end

contract sys_timerfd_settime
    inputs    rdi, rsi, rdx, rcx
    outputs   rax
    clobbers  rcx, r10, r11, flags
    stack_max 0
    stack_net 0
end

contract mem_copy
    inputs    rdi, rsi, rdx
    outputs   rax
    clobbers  rcx, rsi, rdi, flags
    stack_max 0
    stack_net 0
end

contract mem_zero
    inputs    rdi, rsi
    outputs   none
    clobbers  rax, rcx, rdi, flags
    stack_max 0
    stack_net 0
end

contract mem_set32
    inputs    rdi, rsi, rdx
    outputs   none
    clobbers  rax, rcx, rdi, flags
    stack_max 0
    stack_net 0
end

contract mem_eq
    inputs    rdi, rsi, rdx
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, flags
    stack_max 0
    stack_net 0
end

contract cstr_len
    inputs    rdi
    outputs   rax
    clobbers  rcx, flags
    stack_max 0
    stack_net 0
end

contract cstr_eq
    inputs    rdi, rsi
    outputs   rax
    clobbers  rcx, rdx, rdi, rsi, flags
    stack_max 0
    stack_net 0
end

contract env_lookup
    inputs    rdi, rsi
    outputs   rax
    clobbers  rcx, rdx, rdi, r8, r9, flags
    stack_max 0
    stack_net 0
end

// ============================================================================
// Implementation
// ============================================================================

region text, align=16

sys_exit_group:
    mov eax, abi.SYS_EXIT_GROUP
    syscall
    ud2

sys_read:
    mov eax, abi.SYS_READ
    syscall
    ret

sys_write:
    mov eax, abi.SYS_WRITE
    syscall
    ret

// sys_write_all(rdi=fd, rsi=buf, rdx=len) -> rax=0 on ok or -errno
sys_write_all:
    mov r8, rsi
    mov r9, rdx
.lp:
    test r9, r9
    jz .ok
    mov rsi, r8
    mov rdx, r9
    mov eax, abi.SYS_WRITE
    syscall
    test rax, rax
    jg .adv
    cmp rax, -abi.EINTR
    je .lp
    test rax, rax
    jnz .err
    mov rax, -abi.EPIPE
.err:
    ret
.adv:
    add r8, rax
    sub r9, rax
    jmp .lp
.ok:
    xor eax, eax
    ret

sys_openat:
    mov r10, rcx
    mov eax, abi.SYS_OPENAT
    syscall
    ret

sys_close:
    mov eax, abi.SYS_CLOSE
    syscall
    ret

sys_lseek:
    mov eax, abi.SYS_LSEEK
    syscall
    ret

sys_getdents64:
    mov eax, abi.SYS_GETDENTS64
    syscall
    ret

sys_pipe2:
    mov eax, abi.SYS_PIPE2
    syscall
    ret

sys_ioctl:
    mov eax, abi.SYS_IOCTL
    syscall
    ret

sys_mmap:
    mov r10, rcx
    mov eax, abi.SYS_MMAP
    syscall
    ret

// sys_mmap_anon(rdi=size) -> rax=ptr (or negative errno)
sys_mmap_anon:
    mov rsi, rdi
    xor edi, edi
    mov edx, abi.PROT_READ | abi.PROT_WRITE
    mov r10d, abi.MAP_PRIVATE | abi.MAP_ANONYMOUS
    mov r8, -1
    xor r9d, r9d
    mov eax, abi.SYS_MMAP
    syscall
    ret

sys_munmap:
    mov eax, abi.SYS_MUNMAP
    syscall
    ret

sys_poll:
    mov eax, abi.SYS_POLL
    syscall
    ret

sys_socket:
    mov eax, abi.SYS_SOCKET
    syscall
    ret

sys_connect:
    mov eax, abi.SYS_CONNECT
    syscall
    ret

sys_sendmsg:
    mov eax, abi.SYS_SENDMSG
    syscall
    ret

sys_recvmsg:
    mov eax, abi.SYS_RECVMSG
    syscall
    ret

sys_ftruncate:
    mov eax, abi.SYS_FTRUNCATE
    syscall
    ret

sys_memfd_create:
    mov eax, abi.SYS_MEMFD_CREATE
    syscall
    ret

sys_clock_gettime:
    mov eax, abi.SYS_CLOCK_GETTIME
    syscall
    ret

// now_mono_ms() -> rax=monotonic milliseconds
now_mono_ms:
    frame locals(ts: abi.Timespec), align 16
        mov edi, abi.CLOCK_MONOTONIC
        lea rsi, [rsp + frame.ts]
        mov eax, abi.SYS_CLOCK_GETTIME
        syscall
        mov rdi, [rsp + frame.ts + abi.Timespec.tv_sec]
        imul rdi, rdi, 1000
        mov rax, [rsp + frame.ts + abi.Timespec.tv_nsec]
        xor edx, edx
        mov ecx, 1000000
        div rcx
        add rax, rdi
    end
    ret

sys_nanosleep:
    mov eax, abi.SYS_NANOSLEEP
    syscall
    ret

sys_getpid:
    mov eax, abi.SYS_GETPID
    syscall
    ret

// sys_fork_raw() -> rax=0 in child, child_pid in parent, or -errno
sys_fork_raw:
    mov edi, abi.SIGCHLD
    xor esi, esi
    xor edx, edx
    xor r10d, r10d
    xor r8d, r8d
    mov eax, abi.SYS_CLONE
    syscall
    ret

sys_execve:
    mov eax, abi.SYS_EXECVE
    syscall
    ret

sys_wait4:
    mov r10, rcx
    mov eax, abi.SYS_WAIT4
    syscall
    ret

sys_kill:
    mov eax, abi.SYS_KILL
    syscall
    ret

sys_setsid:
    mov eax, abi.SYS_SETSID
    syscall
    ret

sys_dup2:
    mov eax, abi.SYS_DUP2
    syscall
    ret

sys_fcntl:
    mov eax, abi.SYS_FCNTL
    syscall
    ret

sys_chdir:
    mov eax, abi.SYS_CHDIR
    syscall
    ret

sys_readlinkat:
    mov r10, rcx
    mov eax, abi.SYS_READLINKAT
    syscall
    ret

sys_rt_sigprocmask:
    mov r10, rcx
    mov eax, abi.SYS_RT_SIGPROCMASK
    syscall
    ret

sys_rt_sigaction:
    mov r10, rcx
    mov eax, abi.SYS_RT_SIGACTION
    syscall
    ret

sys_signalfd4:
    mov r10, rcx
    mov eax, abi.SYS_SIGNALFD4
    syscall
    ret

sys_timerfd_create:
    mov eax, abi.SYS_TIMERFD_CREATE
    syscall
    ret

sys_timerfd_settime:
    mov r10, rcx
    mov eax, abi.SYS_TIMERFD_SETTIME
    syscall
    ret

// ============================================================================
// Fast Memory & C-String Primitives (DF=0 SysV AMD64)
// ============================================================================

// mem_copy(rdi=dst, rsi=src, rdx=len) -> rax=original dst
mem_copy:
    mov rax, rdi
    mov rcx, rdx
    shr rcx, 3
    rep movsq
    mov rcx, rdx
    and rcx, 7
    rep movsb
    ret

// mem_zero(rdi=dst, rsi=len)
mem_zero:
    xor eax, eax
    mov rcx, rsi
    shr rcx, 3
    rep stosq
    mov rcx, rsi
    and rcx, 7
    rep stosb
    ret

// mem_set32(rdi=dst_u32, esi=val_u32, rdx=count_u32)
mem_set32:
    mov eax, esi
    mov rcx, rdx
    rep stosd
    ret

// mem_eq(rdi=a, rsi=b, rdx=len) -> rax=1 if equal else 0
mem_eq:
    test rdx, rdx
    jz .eq
.lp:
    mov al, [rdi]
    mov cl, [rsi]
    cmp al, cl
    jne .ne
    add rdi, 1
    add rsi, 1
    sub rdx, 1
    jnz .lp
.eq:
    mov eax, 1
    ret
.ne:
    xor eax, eax
    ret

// cstr_len(rdi=s) -> rax=length (excluding NUL)
cstr_len:
    xor eax, eax
    test rdi, rdi
    jz .done
.lp:
    cmp byte [rdi + rax], 0
    je .done
    add rax, 1
    jmp .lp
.done:
    ret

// cstr_eq(rdi=a, rsi=b) -> rax=1 if equal else 0
cstr_eq:
.lp:
    mov al, [rdi]
    mov cl, [rsi]
    cmp al, cl
    jne .ne
    test al, al
    jz .eq
    add rdi, 1
    add rsi, 1
    jmp .lp
.eq:
    mov eax, 1
    ret
.ne:
    xor eax, eax
    ret

// env_lookup(rdi=char** envp, rsi=key_with_eq_cstr e.g. "DISPLAY=") -> rax=val_cstr or 0
env_lookup:
    test rdi, rdi
    jz .nf
    test rsi, rsi
    jz .nf
.elp:
    mov r8, [rdi]
    test r8, r8
    jz .nf
    mov r9, rsi
    mov rdx, r8
.clp:
    mov al, [r9]
    test al, al
    jz .hit
    mov cl, [rdx]
    cmp al, cl
    jne .nx
    add r9, 1
    add rdx, 1
    jmp .clp
.hit:
    mov rax, rdx
    ret
.nx:
    add rdi, 8
    jmp .elp
.nf:
    xor eax, eax
    ret

end
