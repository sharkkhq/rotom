// src/display.asm — Layer 3: Unified Cross-Platform Display Dispatcher
// Dependencies: Layer 0 (abi.asm), Layer 2 (wayland.asm, x11.asm)
// Auto-selects native Wayland first and falls back cleanly to X11, or honors forced mode.
// Prepared with clean platform dispatch slots for future Win32/DWM and macOS/Cocoa backends.

bits 64

import "abi.asm" as abi
import "wayland.asm" as wl
import "x11.asm" as x11

// Unified caller-owned display handle (embeds WlDisplay or X11Display union storage)
// Note: WlDisplay.SIZE (21808) > X11Display.SIZE (4272) -> Display.SIZE == 21824
struct Display
    backend:   u32                   // +0   DISP_WAYLAND (1) or DISP_X11 (2), 0 if closed
    width:     u32                   // +4   current width in pixels
    height:    u32                   // +8   current height in pixels
    has_alpha: u32                   // +12  1 if transparent ARGB active, else 0
    storage:   u8[wl.WlDisplay.SIZE] // +16..21823
end
assert Display.SIZE == 16 + wl.WlDisplay.SIZE
assert Display.SIZE == 21824
assert Display.storage == 16
assert wl.WlDisplay.SIZE >= x11.X11Display.SIZE

// ============================================================================
// Machine-Checkable Contracts
// ============================================================================

contract disp_open
    inputs    rdi, rsi, rdx
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 17760
    stack_net 0
end

contract disp_fd
    inputs    rdi
    outputs   rax
    clobbers  rdi, flags
    stack_max 0
    stack_net 0
end

contract disp_pump
    inputs    rdi
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 832
    stack_net 0
end

contract disp_next_event
    inputs    rdi, rsi
    outputs   rax
    clobbers  rcx, rdx, rdi, flags
    stack_max 0
    stack_net 0
end

contract disp_present
    inputs    rdi, rsi, rdx, rcx
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 672
    stack_net 0
end

contract disp_set_title
    inputs    rdi, rsi
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 448
    stack_net 0
end

contract disp_repeat_info
    inputs    rdi, rsi, rdx
    outputs   none
    clobbers  rax, rdi, flags
    stack_max 0
    stack_net 0
end

contract disp_close
    inputs    rdi
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 96
    stack_net 0
end

contract disp_win_state
    inputs    rdi
    outputs   rax
    clobbers  rdi, flags
    stack_max 0
    stack_net 0
end

contract disp_has_blur
    inputs    rdi
    outputs   rax
    clobbers  rdi, flags
    stack_max 0
    stack_net 0
end

contract disp_window_op
    inputs    rdi, rsi, rdx
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 288
    stack_net 0
end

// ============================================================================
// Implementation
// ============================================================================

region text, align=16

// disp_open(rdi=Display*, rsi=envp, rdx=abi.DisplayOpts*) -> rax=0 or -errno
disp_open:
    frame save rbx, r12, r13, align 16
        mov rbx, rdi
        mov r12, rsi
        mov r13, rdx

        mov dword [rbx + Display.backend], 0
        mov dword [rbx + Display.width], 0
        mov dword [rbx + Display.height], 0
        mov dword [rbx + Display.has_alpha], 0

        mov eax, [r13 + abi.DisplayOpts.backend_mode]
        and eax, abi.DISP_BACKEND_MASK
        cmp eax, abi.DISP_WIN32
        je .unimpl_platform             // Future Windows Win32/DWM CSD backend entry point
        cmp eax, abi.DISP_MACOS
        je .unimpl_platform             // Future macOS Cocoa/NSWindow CSD backend entry point
        cmp eax, abi.DISP_X11
        je .try_x11

        // DISP_AUTO or DISP_WAYLAND: try Wayland first (opts.backend_mode preserves DISP_OPT_SSD)
        lea rdi, [rbx + Display.storage]
        mov rsi, r12
        mov rdx, r13
        call wl.wl_open
        test rax, rax
        jz .wl_ok

        // If forced Wayland, return its exact error
        mov ecx, [r13 + abi.DisplayOpts.backend_mode]
        and ecx, abi.DISP_BACKEND_MASK
        cmp ecx, abi.DISP_WAYLAND
        je .done

    .try_x11:
        lea rdi, [rbx + Display.storage]
        mov rsi, r12
        mov rdx, r13
        call x11.x11_open
        test rax, rax
        jnz .done

        mov dword [rbx + Display.backend], abi.DISP_X11
        mov eax, [rbx + Display.storage + x11.X11Display.width]
        mov [rbx + Display.width], eax
        mov eax, [rbx + Display.storage + x11.X11Display.height]
        mov [rbx + Display.height], eax
        mov eax, [rbx + Display.storage + x11.X11Display.has_alpha]
        mov [rbx + Display.has_alpha], eax
        xor eax, eax
        jmp .done

    .wl_ok:
        mov dword [rbx + Display.backend], abi.DISP_WAYLAND
        mov eax, [rbx + Display.storage + wl.WlDisplay.width]
        mov [rbx + Display.width], eax
        mov eax, [rbx + Display.storage + wl.WlDisplay.height]
        mov [rbx + Display.height], eax
        mov dword [rbx + Display.has_alpha], 1
        xor eax, eax
        jmp .done

    .unimpl_platform:
        // Win32/DWM (DISP_WIN32) and macOS/Cocoa (DISP_MACOS) dispatch slots
        mov rax, -abi.ENOSYS

    .done:
    end
    ret

// disp_fd(rdi=Display*) -> eax=fd (or -1)
disp_fd:
    mov eax, [rdi + Display.backend]
    cmp eax, abi.DISP_WAYLAND
    je .wl
    cmp eax, abi.DISP_X11
    je .x11
    mov eax, -1
    ret
.wl:
    add rdi, Display.storage
    jmp wl.wl_fd
.x11:
    add rdi, Display.storage
    jmp x11.x11_fd

// disp_pump(rdi=Display*) -> rax=0 or -errno
disp_pump:
    frame save rbx, align 16
        mov rbx, rdi
        mov eax, [rbx + Display.backend]
        cmp eax, abi.DISP_WAYLAND
        je .wl
        cmp eax, abi.DISP_X11
        je .x11
        mov rax, -abi.EBADF
        jmp .done
    .wl:
        lea rdi, [rbx + Display.storage]
        call wl.wl_pump
        jmp .done
    .x11:
        lea rdi, [rbx + Display.storage]
        call x11.x11_pump
    .done:
    end
    ret

// disp_next_event(rdi=Display*, rsi=abi.InputEvent* out) -> eax=1 if popped else 0
disp_next_event:
    mov eax, [rdi + Display.backend]
    cmp eax, abi.DISP_WAYLAND
    je .wl
    cmp eax, abi.DISP_X11
    je .x11
    xor eax, eax
    ret
.wl:
    add rdi, Display.storage
    jmp wl.wl_next_event
.x11:
    add rdi, Display.storage
    jmp x11.x11_next_event

// disp_present(rdi=Display*, rsi=abi.Surface*, rdx=abi.Rect* dmg_or_null, ecx=is_opaque) -> rax=0 or -errno
disp_present:
    frame save rbx, align 16
        mov rbx, rdi
        mov eax, [rsi + abi.Surface.width]
        mov [rbx + Display.width], eax
        mov eax, [rsi + abi.Surface.height]
        mov [rbx + Display.height], eax

        mov eax, [rbx + Display.backend]
        cmp eax, abi.DISP_WAYLAND
        je .wl
        cmp eax, abi.DISP_X11
        je .x11
        mov rax, -abi.EBADF
        jmp .done
    .wl:
        lea rdi, [rbx + Display.storage]
        call wl.wl_present
        jmp .done
    .x11:
        lea rdi, [rbx + Display.storage]
        call x11.x11_present
    .done:
    end
    ret

// disp_set_title(rdi=Display*, rsi=title_cstr)
disp_set_title:
    frame save rbx, align 16
        mov rbx, rdi
        mov eax, [rbx + Display.backend]
        cmp eax, abi.DISP_WAYLAND
        je .wl
        cmp eax, abi.DISP_X11
        je .x11
        jmp .done
    .wl:
        lea rdi, [rbx + Display.storage]
        call wl.wl_set_title
        jmp .done
    .x11:
        lea rdi, [rbx + Display.storage]
        call x11.x11_set_title
    .done:
    end
    ret

// disp_repeat_info(rdi=Display*, rsi=out_rate_u32*, rdx=out_delay_ms_u32*)
disp_repeat_info:
    mov eax, [rdi + Display.backend]
    cmp eax, abi.DISP_WAYLAND
    je .wl
    // X11 uses server-side key repeat; signal 0 rate so app doesn't double-repeat
    test rsi, rsi
    jz .no_rate
    mov dword [rsi], 0
.no_rate:
    test rdx, rdx
    jz .done
    mov dword [rdx], 0
.done:
    ret
.wl:
    add rdi, Display.storage
    jmp wl.wl_repeat_info

// disp_close(rdi=Display*)
disp_close:
    frame save rbx, align 16
        mov rbx, rdi
        mov eax, [rbx + Display.backend]
        mov dword [rbx + Display.backend], 0
        cmp eax, abi.DISP_WAYLAND
        je .wl
        cmp eax, abi.DISP_X11
        je .x11
        jmp .done
    .wl:
        lea rdi, [rbx + Display.storage]
        call wl.wl_close
        jmp .done
    .x11:
        lea rdi, [rbx + Display.storage]
        call x11.x11_close
    .done:
    end
    ret

// disp_win_state(rdi=Display*) -> eax=abi.WIN_STATE_* (0 if closed/unimplemented)
disp_win_state:
    mov eax, [rdi + Display.backend]
    cmp eax, abi.DISP_WAYLAND
    je .wl
    cmp eax, abi.DISP_X11
    je .x11
    xor eax, eax
    ret
.wl:
    add rdi, Display.storage
    jmp wl.wl_win_state
.x11:
    add rdi, Display.storage
    jmp x11.x11_win_state

// disp_has_blur(rdi=Display*) -> eax=1 if compositor backdrop blur is confirmed, else 0
disp_has_blur:
    mov eax, [rdi + Display.backend]
    cmp eax, abi.DISP_WAYLAND
    je .wl
    cmp eax, abi.DISP_X11
    je .x11
    xor eax, eax
    ret
.wl:
    add rdi, Display.storage
    jmp wl.wl_has_blur
.x11:
    add rdi, Display.storage
    jmp x11.x11_has_blur

// disp_window_op(rdi=Display*, esi=op_u32, edx=arg_u32) -> rax=0 or -errno
disp_window_op:
    mov eax, [rdi + Display.backend]
    cmp eax, abi.DISP_WAYLAND
    je .wl
    cmp eax, abi.DISP_X11
    je .x11
    mov rax, -abi.ENOSYS
    ret
.wl:
    add rdi, Display.storage
    jmp wl.wl_window_op
.x11:
    add rdi, Display.storage
    jmp x11.x11_window_op

end
