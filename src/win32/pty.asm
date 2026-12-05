// src/win32_pty.asm — Native Windows 10/11 ConPTY Pseudoconsole Manager
// Target: aapcs64 (Windows 11 ARM64).
// Uses KERNEL32 CreatePseudoConsole / ResizePseudoConsole / ClosePseudoConsole + anonymous pipes.

import "../abi.asm" as abi
import "../linux.asm" as linux
import "api.asm" as w32

struct WinPty
    hpc:       u64              // +0   HPCON handle
    in_write:  u64              // +8   write end of PTY input pipe
    out_read:  u64              // +16  read end of PTY output pipe
    h_process: u64              // +24  child process HANDLE
    alive:     u32              // +32
    _pad0:     u32              // +36
end
assert WinPty.SIZE == 40

region text, align=16

// win_pty_spawn(x0=WinPty*, w1=cols, w2=rows, x3=opt_cwd_or_0, x4=opt_cmd_or_0) -> x0=0 ok, -1 err
align 4
win_pty_spawn:
    stp  x29, x30, [sp, -112]!
    mov  x29, sp
    stp  x19, x20, [sp, 16]
    stp  x21, x22, [sp, 32]
    stp  x23, x24, [sp, 48]
    stp  x25, x26, [sp, 64]
    stp  x27, x28, [sp, 80]

    mov  x19, x0                        // WinPty*
    mov  w20, w1                        // cols
    mov  w21, w2                        // rows
    mov  x22, x3                        // opt_cwd
    mov  x23, x4                        // opt_cmd

    // Reserve local stack space:
    //   +0..15:    outargs for CreateProcessA (16B)
    //   +16..47:   in_read, in_write, out_read, out_write (4 qwords)
    //   +48..55:   attr_size (u64)
    //   +56..167:  siex (WinStartupInfoExA = 112B)
    //   +168..191: pi (WinProcessInfo = 24B)
    //   +192..319: attr_buf (128B)
    //   +320..831: cmd_buf (512B writable!)
    sub  sp, sp, 832

    // Zero WinPty struct
    mov  x0, x19
    mov  x1, WinPty.SIZE
    bl   linux.mem_zero

    // Clamp cols/rows >= 1
    cmp  w20, 1
    b.ge .c_ok
    mov  w20, 80
.c_ok:
    cmp  w21, 1
    b.ge .r_ok
    mov  w21, 24
.r_ok:
    // Create input pipe (in_read, in_write)
    add  x0, sp, 16                     // &in_read
    add  x1, sp, 24                     // &in_write
    mov  x2, 0
    mov  x3, 0
    bl   w32.k32_CreatePipe
    cbz  w0, .fail

    // Create output pipe (out_read, out_write)
    add  x0, sp, 32                     // &out_read
    add  x1, sp, 40                     // &out_write
    mov  x2, 0
    mov  x3, 0
    bl   w32.k32_CreatePipe
    cbz  w0, .fail_p1

    ldr  x24, [sp, 16]                  // in_read
    ldr  x25, [sp, 24]                  // in_write
    ldr  x26, [sp, 32]                  // out_read
    ldr  x27, [sp, 40]                  // out_write

    // CreatePseudoConsole(COORD=(rows<<16)|cols, in_read, out_write, 0, &pty->hpc)
    and  w0, w20, 0xFFFF
    orr  w0, w0, w21, lsl 16
    mov  x1, x24
    mov  x2, x27
    mov  x3, 0
    add  x4, x19, WinPty.hpc
    bl   w32.k32_CreatePseudoConsole
    // Close our duplicates of ConPTY's sides immediately
    mov  w28, w0                        // save HRESULT
    mov  x0, x24
    bl   w32.k32_CloseHandle
    mov  x0, x27
    bl   w32.k32_CloseHandle
    cbnz w28, .fail_p2                  // S_OK == 0

    // InitializeProcThreadAttributeList(NULL, 1, 0, &attr_size)
    mov  x0, 0
    mov  x1, 1
    mov  x2, 0
    add  x3, sp, 48
    str  xzr, [sp, 48]
    bl   w32.k32_InitializeProcThreadAttributeList
    ldr  x9, [sp, 48]
    cbz  x9, .fail_hpc
    cmp  x9, 128
    b.hi .fail_hpc

    // InitializeProcThreadAttributeList(attr_buf, 1, 0, &attr_size)
    add  x0, sp, 192
    mov  x1, 1
    mov  x2, 0
    add  x3, sp, 48
    bl   w32.k32_InitializeProcThreadAttributeList
    cbz  w0, .fail_hpc

    // UpdateProcThreadAttribute(attr_buf, 0, PROC_THREAD_ATTRIBUTE_PSEUDOCONSOLE, hPC, 8, NULL, NULL)
    add  x0, sp, 192
    mov  x1, 0
    movi x2, w32.WIN_PROC_THREAD_ATTRIBUTE_PSEUDOCONSOLE
    ldr  x3, [x19, WinPty.hpc]
    mov  x4, 8
    mov  x5, 0
    mov  x6, 0
    bl   w32.k32_UpdateProcThreadAttribute
    cbz  w0, .fail_attr

    // Prepare STARTUPINFOEXA at sp + 56
    // Set STARTF_USESTDHANDLES (0x100) with NULL std handles so Windows ALWAYS
    // attaches the child to our ConPTY even if the parent has redirected stdio!
    add  x0, sp, 56
    mov  x1, w32.WinStartupInfoExA.SIZE
    bl   linux.mem_zero
    mov  w9, w32.WinStartupInfoExA.SIZE
    str  w9, [sp, 56 + w32.WinStartupInfoExA.cb]
    mov  w9, 0x00000100                 // STARTF_USESTDHANDLES
    str  w9, [sp, 56 + w32.WinStartupInfoExA.dwFlags]
    add  x9, sp, 192
    str  x9, [sp, 56 + w32.WinStartupInfoExA.lpAttributeList]

    // Zero PROCESS_INFORMATION at sp + 168
    add  x0, sp, 168
    mov  x1, w32.WinProcessInfo.SIZE
    bl   linux.mem_zero

    // Populate writable cmd_buf at sp + 320
    cbz  x23, .use_comspec
    ldrb w9, [x23]
    cbz  w9, .use_comspec
    // Copy opt_cmd into cmd_buf (max 511 bytes)
    add  x10, sp, 320
    mov  x11, 0
.cp_cmd:
    cmp  x11, 511
    b.hs .cp_nul
    ldrb w9, [x23, x11]
    strb w9, [x10, x11]
    cbz  w9, .spawn_now
    add  x11, x11, 1
    b    .cp_cmd
.cp_nul:
    strb wzr, [x10, x11]
    b    .spawn_now

.use_comspec:
    addr x0, s_comspec
    add  x1, sp, 320
    mov  x2, 512
    bl   w32.k32_GetEnvironmentVariableA
    cbnz w0, .spawn_now
    // Fallback to "cmd.exe"
    addr x1, s_cmd_exe
    add  x0, sp, 320
    mov  x2, 8
    bl   linux.mem_copy

.spawn_now:
    // CreateProcessA(NULL, cmd_buf, NULL, NULL, FALSE, EXTENDED_STARTUPINFO_PRESENT, NULL, opt_cwd, &siex, &pi)
    add  x9, sp, 56
    str  x9, [sp, 0]
    add  x9, sp, 168
    str  x9, [sp, 8]
    mov  x0, 0
    add  x1, sp, 320
    mov  x2, 0
    mov  x3, 0
    mov  x4, 0
    movi x5, w32.WIN_EXTENDED_STARTUPINFO_PRESENT
    mov  x6, 0
    mov  x7, x22
    bl   w32.k32_CreateProcessA
    mov  w28, w0

    // DeleteProcThreadAttributeList(attr_buf)
    add  x0, sp, 192
    bl   w32.k32_DeleteProcThreadAttributeList

    cbz  w28, .fail_hpc

    // Close thread handle, store process handle & pipes
    ldr  x0, [sp, 168 + w32.WinProcessInfo.hThread]
    bl   w32.k32_CloseHandle

    ldr  x9, [sp, 168 + w32.WinProcessInfo.hProcess]
    str  x9, [x19, WinPty.h_process]
    str  x25, [x19, WinPty.in_write]
    str  x26, [x19, WinPty.out_read]
    mov  w9, 1
    str  w9, [x19, WinPty.alive]
    mov  x0, 0
    b    .done

.fail_attr:
    add  x0, sp, 192
    bl   w32.k32_DeleteProcThreadAttributeList
.fail_hpc:
    ldr  x0, [x19, WinPty.hpc]
    bl   w32.k32_ClosePseudoConsole
    str  xzr, [x19, WinPty.hpc]
.fail_p2:
    mov  x0, x25
    bl   w32.k32_CloseHandle
    mov  x0, x26
    bl   w32.k32_CloseHandle
    b    .fail
.fail_p1:
    ldr  x0, [sp, 16]
    bl   w32.k32_CloseHandle
    ldr  x0, [sp, 24]
    bl   w32.k32_CloseHandle
.fail:
    mov  x0, -1
.done:
    add  sp, sp, 832
    ldp  x27, x28, [sp, 80]
    ldp  x25, x26, [sp, 64]
    ldp  x23, x24, [sp, 48]
    ldp  x21, x22, [sp, 32]
    ldp  x19, x20, [sp, 16]
    ldp  x29, x30, [sp], 112
    ret

// win_pty_resize(x0=WinPty*, w1=cols, w2=rows)
align 4
win_pty_resize:
    cbz  x0, .done
    ldr  x0, [x0, WinPty.hpc]
    cbz  x0, .done
    and  w1, w1, 0xFFFF
    orr  w1, w1, w2, lsl 16
    b    w32.k32_ResizePseudoConsole
.done:
    ret

// win_pty_write(x0=WinPty*, x1=buf, w2=len) -> x0=bytes_written
align 4
win_pty_write:
    stp  x29, x30, [sp, -32]!
    mov  x29, sp
    cbz  x0, .ret_zero
    cbz  w2, .ret_zero
    ldr  x0, [x0, WinPty.in_write]
    cbz  x0, .ret_zero
    add  x3, sp, 16
    str  wzr, [sp, 16]
    mov  x4, 0
    bl   w32.k32_WriteFile
    cbz  w0, .ret_zero
    ldr  w0, [sp, 16]
    b    .done
.ret_zero:
    mov  x0, 0
.done:
    ldp  x29, x30, [sp], 32
    ret

// win_pty_read(x0=WinPty*, x1=buf, w2=cap) -> x0=>0 bytes, 0 EOF, -EAGAIN idle
align 4
win_pty_read:
    stp  x29, x30, [sp, -48]!
    mov  x29, sp
    stp  x19, x20, [sp, 16]
    stp  x21, x22, [sp, 32]

    mov  x19, x0                        // WinPty*
    mov  x20, x1                        // buf
    mov  w21, w2                        // cap
    cbz  x19, .eof
    ldr  x22, [x19, WinPty.out_read]
    cbz  x22, .eof

    // PeekNamedPipe(out_read, NULL, 0, NULL, &avail, NULL)
    sub  sp, sp, 16
    str  wzr, [sp, 0]
    mov  x0, x22
    mov  x1, 0
    mov  x2, 0
    mov  x3, 0
    add  x4, sp, 0
    mov  x5, 0
    bl   w32.k32_PeekNamedPipe
    ldr  w9, [sp, 0]
    add  sp, sp, 16
    cbz  w0, .eof                       // broken pipe -> EOF

    cbnz w9, .do_read

    // Nothing queued: check if child process already exited
    ldr  x0, [x19, WinPty.h_process]
    cbz  x0, .eof
    mov  x1, 0                          // timeout = 0ms poll
    bl   w32.k32_WaitForSingleObject
    cmp  w0, w32.WIN_WAIT_OBJECT_0
    b.eq .eof
    mov  x0, -abi.EAGAIN
    b    .done

.do_read:
    // Read min(avail, cap)
    cmp  w9, w21
    b.ls .cnt_ok
    mov  w9, w21
.cnt_ok:
    sub  sp, sp, 16
    str  wzr, [sp, 0]
    mov  x0, x22
    mov  x1, x20
    mov  w2, w9
    add  x3, sp, 0
    mov  x4, 0
    bl   w32.k32_ReadFile
    ldr  w9, [sp, 0]
    add  sp, sp, 16
    cbz  w0, .eof
    mov  w0, w9
    b    .done

.eof:
    mov  x0, 0
.done:
    ldp  x21, x22, [sp, 32]
    ldp  x19, x20, [sp, 16]
    ldp  x29, x30, [sp], 48
    ret

// win_pty_close(x0=WinPty*)
align 4
win_pty_close:
    stp  x29, x30, [sp, -32]!
    mov  x29, sp
    str  x19, [sp, 16]
    mov  x19, x0
    cbz  x19, .done

    str  wzr, [x19, WinPty.alive]

    ldr  x0, [x19, WinPty.hpc]
    cbz  x0, .c_in
    bl   w32.k32_ClosePseudoConsole
    str  xzr, [x19, WinPty.hpc]

.c_in:
    ldr  x0, [x19, WinPty.in_write]
    cbz  x0, .c_out
    bl   w32.k32_CloseHandle
    str  xzr, [x19, WinPty.in_write]

.c_out:
    ldr  x0, [x19, WinPty.out_read]
    cbz  x0, .c_proc
    bl   w32.k32_CloseHandle
    str  xzr, [x19, WinPty.out_read]

.c_proc:
    ldr  x0, [x19, WinPty.h_process]
    cbz  x0, .done
    mov  x1, 0
    bl   w32.k32_TerminateProcess
    ldr  x0, [x19, WinPty.h_process]
    bl   w32.k32_CloseHandle
    str  xzr, [x19, WinPty.h_process]

.done:
    ldr  x19, [sp, 16]
    ldp  x29, x30, [sp], 32
    ret

align 8
s_comspec: cstr "COMSPEC"
s_cmd_exe: cstr "cmd.exe"

end
