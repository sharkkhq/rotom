// src/pty.asm — Layer 2: Linux PTY Lifecycle, Non-Blocking I/O & Child Process Control
// Dependencies: Layer 0 (abi.asm), Layer 1 (linux.asm)
// All public routines use SysV AMD64 ABI and have machine-checkable contracts.

bits 64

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
// Machine-Checkable Contracts
// ============================================================================

contract pty_u32_to_dec
    inputs    rdi, rsi
    outputs   rax
    clobbers  rcx, rdx, rdi, r8, r9, flags
    stack_max 0
    stack_net 0
end

contract pty_has_prefix
    inputs    rdi, rsi
    outputs   rax
    clobbers  rcx, rdi, rsi, flags
    stack_max 0
    stack_net 0
end

contract pty_spawn
    inputs    rdi, rsi, rdx, rcx, r8, r9
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 2400
    stack_net 0
end

contract pty_resize
    inputs    rdi, rsi, rdx
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r11, flags
    stack_max 64
    stack_net 0
end

contract pty_queue_write
    inputs    rdi, rsi, rdx
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 64
    stack_net 0
end

contract pty_flush_tx
    inputs    rdi
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 64
    stack_net 0
end

contract pty_read
    inputs    rdi, rsi, rdx
    outputs   rax
    clobbers  rcx, rdi, r11, flags
    stack_max 0
    stack_net 0
end

contract pty_get_cwd
    inputs    rdi, rsi, rdx
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 96
    stack_net 0
end

contract pty_close
    inputs    rdi
    outputs   none
    clobbers  rax, rcx, rsi, rdi, r11, flags
    stack_max 32
    stack_net 0
end

// ============================================================================
// Implementation
// ============================================================================

region text, align=16

// Internal: pty_u32_to_dec(rdi=dst, esi=val) -> rax=ptr after last digit
pty_u32_to_dec:
    mov r8, rdi
    mov eax, esi
    test eax, eax
    jnz .digits
    mov byte [rdi], '0'
    lea rax, [rdi + 1]
    ret
.digits:
    mov ecx, 10
.dlp:
    xor edx, edx
    div ecx
    add dl, '0'
    mov byte [rdi], dl
    add rdi, 1
    test eax, eax
    jnz .dlp
    mov rax, rdi
    lea r9, [rdi - 1]
.rev:
    cmp r8, r9
    jae .done
    mov cl, byte [r8]
    mov dl, byte [r9]
    mov byte [r8], dl
    mov byte [r9], cl
    add r8, 1
    sub r9, 1
    jmp .rev
.done:
    ret

// Internal: pty_has_prefix(rdi=str, rsi=prefix) -> rax=1 if str starts with prefix else 0
pty_has_prefix:
.lp:
    mov al, byte [rsi]
    test al, al
    jz .yes
    mov cl, byte [rdi]
    cmp al, cl
    jne .no
    add rdi, 1
    add rsi, 1
    jmp .lp
.yes:
    mov eax, 1
    ret
.no:
    xor eax, eax
    ret

// pty_spawn(rdi=Pty*, esi=cols_u32, edx=rows_u32, rcx=envp_ptr, r8=opt_cwd_cstr, r9=opt_cmd_cstr)
// -> rax=0 on success or -errno
pty_spawn:
    frame save rbx, rbp, r12, r13, r14, r15, locals(ws: abi.Winsize, int_arg: i32, saved_cols: u32, saved_rows: u32, sigmask: u64, saved_cwd: u64, saved_cmd: u64, sa: abi.KernelSigAction, pts_path: u8[32], argv: u64[4], child_envp: u64[256]), align 16
        mov rbx, rdi
        mov r12, rcx
        mov r13, -1                         // mfd
        mov r14, -1                         // sfd

        // Clamp cols and rows to 1..65535
        cmp esi, 1
        jae .cols_lo_ok
        mov esi, 1
.cols_lo_ok:
        cmp esi, 65535
        jbe .cols_hi_ok
        mov esi, 65535
.cols_hi_ok:
        cmp edx, 1
        jae .rows_lo_ok
        mov edx, 1
.rows_lo_ok:
        cmp edx, 65535
        jbe .rows_hi_ok
        mov edx, 65535
.rows_hi_ok:
        mov dword [rsp + frame.saved_cols], esi
        mov dword [rsp + frame.saved_rows], edx
        mov qword [rsp + frame.saved_cwd], r8
        mov qword [rsp + frame.saved_cmd], r9

        // Zero Pty and initialize master_fd = -1
        mov rdi, rbx
        mov esi, Pty.SIZE
        call linux.mem_zero
        mov dword [rbx + Pty.master_fd], -1

        // Open /dev/ptmx
        mov rdi, abi.AT_FDCWD
        lea rsi, [str_dev_ptmx]
        mov edx, abi.O_RDWR | abi.O_NOCTTY | abi.O_NONBLOCK | abi.O_CLOEXEC
        xor ecx, ecx
        call linux.sys_openat
        test rax, rax
        js .err_close
        mov r13, rax                        // mfd

        // Unlock slave: int zero = 0; ioctl(mfd, TIOCSPTLCK, &zero)
        mov dword [rsp + frame.int_arg], 0
        mov rdi, r13
        mov esi, abi.TIOCSPTLCK
        lea rdx, [rsp + frame.int_arg]
        call linux.sys_ioctl
        test rax, rax
        js .err_close

        // Acquire slave fd via TIOCGPTPEER
        mov rdi, r13
        mov esi, abi.TIOCGPTPEER
        mov edx, abi.O_RDWR | abi.O_NOCTTY | abi.O_CLOEXEC
        call linux.sys_ioctl
        test rax, rax
        jns .got_slave

        // Fallback: TIOCGPTN -> format "/dev/pts/<ptn>" -> openat
        mov rdi, r13
        mov esi, abi.TIOCGPTN
        lea rdx, [rsp + frame.int_arg]
        call linux.sys_ioctl
        test rax, rax
        js .err_close

        lea rdi, [rsp + frame.pts_path]
        lea rsi, [str_dev_pts_pfx]
        mov edx, 9
        call linux.mem_copy

        lea rdi, [rsp + frame.pts_path + 9]
        mov esi, dword [rsp + frame.int_arg]
        call pty_u32_to_dec
        mov byte [rax], 0

        mov rdi, abi.AT_FDCWD
        lea rsi, [rsp + frame.pts_path]
        mov edx, abi.O_RDWR | abi.O_NOCTTY | abi.O_CLOEXEC
        xor ecx, ecx
        call linux.sys_openat
        test rax, rax
        js .err_close

.got_slave:
        mov r14, rax                        // sfd

        // Set initial Winsize on master_fd
        mov eax, dword [rsp + frame.saved_rows]
        mov word [rsp + frame.ws + abi.Winsize.ws_row], ax
        mov eax, dword [rsp + frame.saved_cols]
        mov word [rsp + frame.ws + abi.Winsize.ws_col], ax
        mov word [rsp + frame.ws + abi.Winsize.ws_xpixel], 0
        mov word [rsp + frame.ws + abi.Winsize.ws_ypixel], 0

        mov rdi, r13
        mov esi, abi.TIOCSWINSZ
        lea rdx, [rsp + frame.ws]
        call linux.sys_ioctl
        test rax, rax
        js .err_close

        // Fork child
        call linux.sys_fork_raw
        test rax, rax
        js .err_close
        jz .child

        // ---- Parent (rax = child_pid > 0) ----
        mov r15, rax
        mov rdi, r14
        call linux.sys_close                // CRITICAL: parent must not keep slave fd open

        mov dword [rbx + Pty.master_fd], r13d
        mov dword [rbx + Pty.child_pid], r15d
        mov eax, dword [rsp + frame.saved_rows]
        mov word [rbx + Pty.rows], ax
        mov eax, dword [rsp + frame.saved_cols]
        mov word [rbx + Pty.cols], ax
        mov dword [rbx + Pty.alive], 1
        xor eax, eax
        jmp .done

        // ---- Child (rax == 0) ----
.child:
        // Close master_fd in child
        mov rdi, r13
        call linux.sys_close

        // Unblock ALL signals so child does not inherit parent's blocked SIGCHLD
        mov qword [rsp + frame.sigmask], 0
        mov edi, abi.SIG_SETMASK
        lea rsi, [rsp + frame.sigmask]
        xor edx, edx
        mov ecx, 8
        call linux.sys_rt_sigprocmask

        // Reset SIGPIPE to SIG_DFL
        lea rdi, [rsp + frame.sa]
        mov esi, abi.KernelSigAction.SIZE
        call linux.mem_zero
        mov edi, abi.SIGPIPE
        lea rsi, [rsp + frame.sa]
        xor edx, edx
        mov ecx, 8
        call linux.sys_rt_sigaction

        // New session & controlling terminal
        call linux.sys_setsid
        mov rdi, r14
        mov esi, abi.TIOCSCTTY
        xor edx, edx
        call linux.sys_ioctl

        // Attach slave PTY to stdin/stdout/stderr
        mov rdi, r14
        xor esi, esi
        call linux.sys_dup2
        mov rdi, r14
        mov esi, 1
        call linux.sys_dup2
        mov rdi, r14
        mov esi, 2
        call linux.sys_dup2

        cmp r14, 2
        jle .after_close_sfd
        mov rdi, r14
        call linux.sys_close
.after_close_sfd:

        // Optional chdir
        mov rdi, qword [rsp + frame.saved_cwd]
        test rdi, rdi
        jz .build_env
        cmp byte [rdi], 0
        je .build_env
        call linux.sys_chdir

.build_env:
        // Copy up to 253 pointers from incoming envp, skipping TERM= and COLORTERM=
        lea rbp, [rsp + frame.child_envp]
        xor r15d, r15d                      // count
        mov r13, r12                        // cursor over incoming envp
        test r13, r13
        jz .append_env
.env_lp:
        cmp r15, 253
        jae .append_env
        mov r14, qword [r13]
        test r14, r14
        jz .append_env
        add r13, 8

        mov rdi, r14
        lea rsi, [str_term_key]
        call pty_has_prefix
        test rax, rax
        jnz .env_lp

        mov rdi, r14
        lea rsi, [str_colorterm_key]
        call pty_has_prefix
        test rax, rax
        jnz .env_lp

        mov qword [rbp + r15 * 8], r14
        add r15, 1
        jmp .env_lp

.append_env:
        lea rax, [str_term_env]
        mov qword [rbp + r15 * 8], rax
        add r15, 1
        lea rax, [str_colorterm_env]
        mov qword [rbp + r15 * 8], rax
        add r15, 1
        mov qword [rbp + r15 * 8], 0

        // Exec command or login/default shell
        mov rax, qword [rsp + frame.saved_cmd]
        test rax, rax
        jz .exec_shell

        // argv = ["/bin/sh", "-c", opt_cmd_cstr, NULL]
        lea rcx, [str_bin_sh]
        mov qword [rsp + frame.argv + 0], rcx
        lea rdx, [str_dash_c]
        mov qword [rsp + frame.argv + 8], rdx
        mov qword [rsp + frame.argv + 16], rax
        mov qword [rsp + frame.argv + 24], 0

        mov rdi, rcx
        lea rsi, [rsp + frame.argv]
        mov rdx, rbp
        call linux.sys_execve
        jmp .child_fail

.exec_shell:
        mov rdi, r12
        lea rsi, [str_shell_key]
        call linux.env_lookup
        test rax, rax
        jz .exec_fallback_sh
        cmp byte [rax], 0
        je .exec_fallback_sh

        mov qword [rsp + frame.argv + 0], rax
        mov qword [rsp + frame.argv + 8], 0
        mov rdi, rax
        lea rsi, [rsp + frame.argv]
        mov rdx, rbp
        call linux.sys_execve

.exec_fallback_sh:
        lea rcx, [str_bin_sh]
        mov qword [rsp + frame.argv + 0], rcx
        mov qword [rsp + frame.argv + 8], 0
        mov rdi, rcx
        lea rsi, [rsp + frame.argv]
        mov rdx, rbp
        call linux.sys_execve

.child_fail:
        mov edi, 127
        call linux.sys_exit_group

.err_close:
        mov r15, rax
        test r14, r14
        js .close_mfd
        mov rdi, r14
        call linux.sys_close
.close_mfd:
        test r13, r13
        js .ret_err
        mov rdi, r13
        call linux.sys_close
.ret_err:
        mov rax, r15

.done:
    end
    ret

// pty_resize(rdi=Pty*, esi=cols_u32, edx=rows_u32) -> rax=0 or -errno
pty_resize:
    // Clamp cols and rows to 1..65535
    cmp esi, 1
    jae .c_lo
    mov esi, 1
.c_lo:
    cmp esi, 65535
    jbe .c_hi
    mov esi, 65535
.c_hi:
    cmp edx, 1
    jae .r_lo
    mov edx, 1
.r_lo:
    cmp edx, 65535
    jbe .r_hi
    mov edx, 65535
.r_hi:
    movzx eax, word [rdi + Pty.cols]
    cmp eax, esi
    jne .do_resize
    movzx eax, word [rdi + Pty.rows]
    cmp eax, edx
    jne .do_resize
    xor eax, eax
    ret

.do_resize:
    frame locals(ws: abi.Winsize), align 16
        mov word [rdi + Pty.cols], si
        mov word [rdi + Pty.rows], dx
        mov eax, dword [rdi + Pty.master_fd]
        test eax, eax
        js .ebadf

        mov word [rsp + frame.ws + abi.Winsize.ws_row], dx
        mov word [rsp + frame.ws + abi.Winsize.ws_col], si
        mov word [rsp + frame.ws + abi.Winsize.ws_xpixel], 0
        mov word [rsp + frame.ws + abi.Winsize.ws_ypixel], 0

        mov edi, eax
        mov esi, abi.TIOCSWINSZ
        lea rdx, [rsp + frame.ws]
        call linux.sys_ioctl
        jmp .done
.ebadf:
        mov rax, -abi.EBADF
.done:
    end
    ret

// pty_queue_write(rdi=Pty*, rsi=buf, rdx=len) -> rax=bytes_accepted
pty_queue_write:
    test rdx, rdx
    jnz .nonempty
    xor eax, eax
    ret
.nonempty:
    frame save rbx, rbp, r12, r13, r14, r15, align 16
        mov rbx, rdi                        // pty
        mov r12, rsi                        // buf
        mov r13, rdx                        // remaining len
        xor r14d, r14d                      // bytes accepted

        // If tx_len == 0 and master_fd >= 0, attempt one immediate non-blocking write
        cmp dword [rbx + Pty.tx_len], 0
        jne .enqueue
        mov edi, dword [rbx + Pty.master_fd]
        test edi, edi
        js .enqueue

        mov rsi, r12
        mov rdx, r13
        call linux.sys_write
        test rax, rax
        jle .enqueue

        add r14, rax
        add r12, rax
        sub r13, rax
        jz .done

.enqueue:
        // Remaining capacity = PTY_TX_CAP - tx_len
        mov eax, PTY_TX_CAP
        sub eax, dword [rbx + Pty.tx_len]
        test eax, eax
        jz .done

        // r15 = min(r13, cap)
        mov r15, r13
        cmp r15, rax
        jbe .cap_ok
        mov r15, rax
.cap_ok:
        // Contiguous space from tx_tail to end of tx_buf
        mov eax, dword [rbx + Pty.tx_tail]
        mov ebp, PTY_TX_CAP
        sub ebp, eax
        cmp rbp, r15
        jbe .first_ok
        mov rbp, r15
.first_ok:
        // Copy first chunk: dst = &tx_buf[tail], src = r12, len = rbp
        lea rdi, [rbx + Pty.tx_buf + rax]
        mov rsi, r12
        mov rdx, rbp
        call linux.mem_copy

        // Check if second wrapped chunk is needed
        mov rdx, r15
        sub rdx, rbp
        jz .update_ring

        lea rdi, [rbx + Pty.tx_buf]
        lea rsi, [r12 + rbp]
        call linux.mem_copy

.update_ring:
        mov eax, dword [rbx + Pty.tx_tail]
        add eax, r15d
        and eax, PTY_TX_MASK
        mov dword [rbx + Pty.tx_tail], eax
        add dword [rbx + Pty.tx_len], r15d
        add r14, r15

.done:
        mov rax, r14
    end
    ret

// pty_flush_tx(rdi=Pty*) -> rax=remaining_tx_len (or -errno on fatal error)
pty_flush_tx:
    cmp dword [rdi + Pty.tx_len], 0
    jne .has_data
    xor eax, eax
    ret
.has_data:
    frame save rbx, r12, align 16
        mov rbx, rdi
        mov eax, dword [rbx + Pty.master_fd]
        test eax, eax
        js .ebadf

.lp:
        mov ecx, dword [rbx + Pty.tx_len]
        test ecx, ecx
        jz .ret_len

        mov eax, dword [rbx + Pty.tx_head]
        mov r12d, PTY_TX_CAP
        sub r12d, eax                       // contiguous bytes to end of ring
        cmp r12d, ecx
        jbe .chunk_ok
        mov r12d, ecx
.chunk_ok:
        mov edi, dword [rbx + Pty.master_fd]
        lea rsi, [rbx + Pty.tx_buf + rax]
        mov rdx, r12
        call linux.sys_write
        test rax, rax
        jg .wrote
        jz .ret_len
        cmp rax, -abi.EAGAIN
        je .ret_len
        cmp rax, -abi.EINTR
        je .ret_len
        jmp .done                           // fatal -errno in rax

.wrote:
        mov ecx, dword [rbx + Pty.tx_head]
        add ecx, eax
        and ecx, PTY_TX_MASK
        mov dword [rbx + Pty.tx_head], ecx
        sub dword [rbx + Pty.tx_len], eax
        cmp rax, r12
        je .lp                              // full chunk written; try wrapped tail if any

.ret_len:
        mov eax, dword [rbx + Pty.tx_len]
        jmp .done

.ebadf:
        mov rax, -abi.EBADF

.done:
    end
    ret

// pty_read(rdi=Pty*, rsi=buf, rdx=cap) -> rax=bytes_read or -errno
pty_read:
    mov edi, dword [rdi + Pty.master_fd]
    test edi, edi
    js .ebadf
    jmp linux.sys_read
.ebadf:
    mov rax, -abi.EBADF
    ret

// pty_get_cwd(rdi=Pty*, rsi=out_buf, rdx=cap) -> rax=len or -errno
pty_get_cwd:
    test rsi, rsi
    jz .einval
    cmp rdx, 2
    jb .einval
    mov eax, dword [rdi + Pty.child_pid]
    test eax, eax
    jle .esrch

    frame save rbx, r12, r13, locals(path: u8[32]), align 16
        mov rbx, rsi                        // out_buf
        mov r12, rdx                        // cap
        mov r13d, eax                       // child_pid

        // Format "/proc/<child_pid>/cwd\0"
        lea rdi, [rsp + frame.path]
        lea rsi, [str_proc_pfx]
        mov edx, 6
        call linux.mem_copy

        lea rdi, [rsp + frame.path + 6]
        mov esi, r13d
        call pty_u32_to_dec

        mov rdi, rax
        lea rsi, [str_cwd_sfx]
        mov edx, 5
        call linux.mem_copy

        mov rdi, abi.AT_FDCWD
        lea rsi, [rsp + frame.path]
        mov rdx, rbx
        lea rcx, [r12 - 1]
        call linux.sys_readlinkat
        test rax, rax
        js .done
        mov byte [rbx + rax], 0
.done:
    end
    ret

.einval:
    mov rax, -abi.EINVAL
    ret
.esrch:
    mov rax, -abi.ESRCH
    ret

// pty_close(rdi=Pty*)
pty_close:
    frame save rbx, align 16
        mov rbx, rdi
        mov eax, dword [rbx + Pty.master_fd]
        test eax, eax
        js .chk_child
        mov dword [rbx + Pty.master_fd], -1
        mov edi, eax
        call linux.sys_close

.chk_child:
        cmp dword [rbx + Pty.alive], 0
        je .done
        mov dword [rbx + Pty.alive], 0
        mov edi, dword [rbx + Pty.child_pid]
        test edi, edi
        jle .done
        mov esi, abi.SIGHUP
        call linux.sys_kill
.done:
    end
    ret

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
