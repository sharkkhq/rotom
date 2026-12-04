// src/display.asm — Layer 3: Unified Cross-Platform Display Dispatcher (Dual-Arch Portable)
// Dependencies: Layer 0 (abi.asm), Layer 2 (wayland.asm, x11_be.asm)
// Targets: aapcs64 (AArch64 Linux) & sysv_x64 (x86-64 Linux).
// Auto-selects native Wayland first and falls back cleanly to X11, or honors forced mode.
// Prepared with clean platform dispatch slots for future Win32/DWM and macOS/Cocoa backends.

if_arch x86
    bits 64
end

import "abi.asm" as abi
import "wayland.asm" as wl
import "x11.asm" as x11_be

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
assert wl.WlDisplay.SIZE >= x11_be.X11Display.SIZE

// ============================================================================
// Machine-Checkable Contracts (11 routines, Dual-Arch Portable)
// ============================================================================

contract disp_open
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 1440
    stack_net 0
end

contract disp_fd
    inputs    abi.arg0
    outputs   abi.ret0
    clobbers  abi.arg0, abi.t0, flags
    stack_max 0
    stack_net 0
end

contract disp_pump
    inputs    abi.arg0
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 832
    stack_net 0
end

contract disp_next_event
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg2, abi.arg3, flags
    stack_max 0
    stack_net 0
end

contract disp_present
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 672
    stack_net 0
end

contract disp_set_title
    inputs    abi.arg0, abi.arg1
    outputs   none
    clobbers  abi.ret0, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 448
    stack_net 0
end

contract disp_repeat_info
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   none
    clobbers  abi.arg0, abi.t0, flags
    stack_max 0
    stack_net 0
end

contract disp_close
    inputs    abi.arg0
    outputs   none
    clobbers  abi.ret0, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 64
    stack_net 0
end

contract disp_win_state
    inputs    abi.arg0
    outputs   abi.ret0
    clobbers  abi.arg0, abi.t0, flags
    stack_max 0
    stack_net 0
end

contract disp_has_blur
    inputs    abi.arg0
    outputs   abi.ret0
    clobbers  abi.arg0, abi.t0, flags
    stack_max 0
    stack_net 0
end

contract disp_window_op
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 320
    stack_net 0
end

// ============================================================================
// Implementation
// ============================================================================

region text, align=16

// disp_open(arg0=Display*, arg1=envp, arg2=abi.DisplayOpts*) -> ret0=0 or -errno
disp_open:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2
        let tmp @ abi.t0, res @ abi.ret0
        let disp @ abi.s0, envp @ abi.s1, opts @ abi.s2

        frame save abi.lr, abi.s0, abi.s1, abi.s2, align 16
            disp = a0
            envp = a1
            opts = a2

            tmp = 0
            mem32[disp + Display.backend] = tmp
            mem32[disp + Display.width] = tmp
            mem32[disp + Display.height] = tmp
            mem32[disp + Display.has_alpha] = tmp

            tmp = mem32[opts + abi.DisplayOpts.backend_mode]
            tmp:32 &= abi.DISP_BACKEND_MASK
            if tmp:32 == abi.DISP_WIN32 then
                goto .unimpl_platform   // Future Windows Win32/DWM CSD backend entry point
            end
            if tmp:32 == abi.DISP_MACOS then
                goto .unimpl_platform   // Future macOS Cocoa/NSWindow CSD backend entry point
            end
            if tmp:32 == abi.DISP_X11 then
                goto .try_x11
            end

            // DISP_AUTO or DISP_WAYLAND: try Wayland first (opts.backend_mode preserves DISP_OPT_SSD)
            a0 = disp
            a0 += Display.storage
            a1 = envp
            a2 = opts
            invoke wl.wl_open
            if res == 0 then
                goto .wl_ok
            end

            // If forced Wayland, return its exact error
            tmp = mem32[opts + abi.DisplayOpts.backend_mode]
            tmp:32 &= abi.DISP_BACKEND_MASK
            if tmp:32 == abi.DISP_WAYLAND then
                goto .done
            end

        .try_x11:
            a0 = disp
            a0 += Display.storage
            a1 = envp
            a2 = opts
            invoke x11_be.x11_open
            if res ~= 0 then
                goto .done
            end

            tmp = abi.DISP_X11
            mem32[disp + Display.backend] = tmp
            tmp = mem32[disp + Display.storage + x11_be.X11Display.width]
            mem32[disp + Display.width] = tmp
            tmp = mem32[disp + Display.storage + x11_be.X11Display.height]
            mem32[disp + Display.height] = tmp
            tmp = mem32[disp + Display.storage + x11_be.X11Display.has_alpha]
            mem32[disp + Display.has_alpha] = tmp
            res = 0
            goto .done

        .wl_ok:
            tmp = abi.DISP_WAYLAND
            mem32[disp + Display.backend] = tmp
            tmp = mem32[disp + Display.storage + wl.WlDisplay.width]
            mem32[disp + Display.width] = tmp
            tmp = mem32[disp + Display.storage + wl.WlDisplay.height]
            mem32[disp + Display.height] = tmp
            tmp = 1
            mem32[disp + Display.has_alpha] = tmp
            res = 0
            goto .done

        .unimpl_platform:
            // Win32/DWM (DISP_WIN32) and macOS/Cocoa (DISP_MACOS) dispatch slots
            res = -abi.ENOSYS

        .done:
        end
        ret
    end

// disp_fd(arg0=Display*) -> ret0=fd (or -1)
align 16
disp_fd:
    do
        let disp @ abi.arg0, bk @ abi.t0, res @ abi.ret0

        bk = mem32[disp + Display.backend]
        if bk:32 == abi.DISP_WAYLAND then
            disp += Display.storage
            tail_invoke wl.wl_fd
        end
        if bk:32 == abi.DISP_X11 then
            disp += Display.storage
            tail_invoke x11_be.x11_fd
        end
        res = -1
        ret
    end

// disp_pump(arg0=Display*) -> ret0=0 or -errno
align 16
disp_pump:
    do
        let disp @ abi.arg0, bk @ abi.t0, res @ abi.ret0

        bk = mem32[disp + Display.backend]
        if bk:32 == abi.DISP_WAYLAND then
            disp += Display.storage
            tail_invoke wl.wl_pump
        end
        if bk:32 == abi.DISP_X11 then
            disp += Display.storage
            tail_invoke x11_be.x11_pump
        end
        res = -abi.EBADF
        ret
    end

// disp_next_event(arg0=Display*, arg1=abi.InputEvent* out) -> ret0=1 if popped else 0
align 16
disp_next_event:
    do
        let disp @ abi.arg0, bk @ abi.arg2, res @ abi.ret0

        bk = mem32[disp + Display.backend]
        if bk:32 == abi.DISP_WAYLAND then
            disp += Display.storage
            tail_invoke wl.wl_next_event
        end
        if bk:32 == abi.DISP_X11 then
            disp += Display.storage
            tail_invoke x11_be.x11_next_event
        end
        res = 0
        ret
    end

// disp_present(arg0=Display*, arg1=abi.Surface*, arg2=abi.Rect* dmg_or_null, arg3=is_opaque) -> ret0=0 or -errno
align 16
disp_present:
    do
        let disp @ abi.arg0, surf @ abi.arg1
        let tmp @ abi.t0, res @ abi.ret0

        tmp = mem32[surf + abi.Surface.width]
        mem32[disp + Display.width] = tmp
        tmp = mem32[surf + abi.Surface.height]
        mem32[disp + Display.height] = tmp

        tmp = mem32[disp + Display.backend]
        if tmp:32 == abi.DISP_WAYLAND then
            disp += Display.storage
            tail_invoke wl.wl_present
        end
        if tmp:32 == abi.DISP_X11 then
            disp += Display.storage
            tail_invoke x11_be.x11_present
        end
        res = -abi.EBADF
        ret
    end

// disp_set_title(arg0=Display*, arg1=title_cstr)
align 16
disp_set_title:
    do
        let disp @ abi.arg0, bk @ abi.t0

        bk = mem32[disp + Display.backend]
        if bk:32 == abi.DISP_WAYLAND then
            disp += Display.storage
            tail_invoke wl.wl_set_title
        end
        if bk:32 == abi.DISP_X11 then
            disp += Display.storage
            tail_invoke x11_be.x11_set_title
        end
        ret
    end

// disp_repeat_info(arg0=Display*, arg1=out_rate_u32*, arg2=out_delay_ms_u32*)
align 16
disp_repeat_info:
    do
        let disp @ abi.arg0, out_rate @ abi.arg1, out_delay @ abi.arg2
        let tmp @ abi.t0

        tmp = mem32[disp + Display.backend]
        if tmp:32 == abi.DISP_WAYLAND then
            disp += Display.storage
            tail_invoke wl.wl_repeat_info
        end
        // X11 uses server-side key repeat; signal 0 rate so app doesn't double-repeat
        tmp = 0
        if out_rate ~= 0 then
            mem32[out_rate] = tmp
        end
        if out_delay ~= 0 then
            mem32[out_delay] = tmp
        end
        ret
    end

// disp_close(arg0=Display*)
align 16
disp_close:
    do
        let disp @ abi.arg0, bk @ abi.t0, zero @ abi.t1

        bk = mem32[disp + Display.backend]
        zero = 0
        mem32[disp + Display.backend] = zero
        if bk:32 == abi.DISP_WAYLAND then
            disp += Display.storage
            tail_invoke wl.wl_close
        end
        if bk:32 == abi.DISP_X11 then
            disp += Display.storage
            tail_invoke x11_be.x11_close
        end
        ret
    end

// disp_win_state(arg0=Display*) -> ret0=abi.WIN_STATE_* (0 if closed/unimplemented)
align 16
disp_win_state:
    do
        let disp @ abi.arg0, bk @ abi.t0, res @ abi.ret0

        bk = mem32[disp + Display.backend]
        if bk:32 == abi.DISP_WAYLAND then
            disp += Display.storage
            tail_invoke wl.wl_win_state
        end
        if bk:32 == abi.DISP_X11 then
            disp += Display.storage
            tail_invoke x11_be.x11_win_state
        end
        res = 0
        ret
    end

// disp_has_blur(arg0=Display*) -> ret0=1 if compositor backdrop blur is confirmed, else 0
align 16
disp_has_blur:
    do
        let disp @ abi.arg0, bk @ abi.t0, res @ abi.ret0

        bk = mem32[disp + Display.backend]
        if bk:32 == abi.DISP_WAYLAND then
            disp += Display.storage
            tail_invoke wl.wl_has_blur
        end
        if bk:32 == abi.DISP_X11 then
            disp += Display.storage
            tail_invoke x11_be.x11_has_blur
        end
        res = 0
        ret
    end

// disp_window_op(arg0=Display*, arg1=op_u32, arg2=arg_u32) -> ret0=0 or -errno
align 16
disp_window_op:
    do
        let disp @ abi.arg0, bk @ abi.t0, res @ abi.ret0

        bk = mem32[disp + Display.backend]
        if bk:32 == abi.DISP_WAYLAND then
            disp += Display.storage
            tail_invoke wl.wl_window_op
        end
        if bk:32 == abi.DISP_X11 then
            disp += Display.storage
            tail_invoke x11_be.x11_window_op
        end
        res = -abi.ENOSYS
        ret
    end

end
