// src/main.asm — Layer 5: Rotom ELF64 Entrypoint, CLI Parser & Region Layout (Dual-Arch Portable)
// Produces a pure W^X, zero-dependency, static Linux ELF64 binary on both AArch64 and x86-64.
// All routines have machine-checkable portable contracts.

if_arch x86
    bits 64
end
org 0x400000

import "std/gfx/blit.asm" as blit
import "std/gfx/ttf.asm" as sttf
import "std/gfx/boxdraw.asm" as boxdraw
import "abi.asm" as abi
import "linux.asm" as linux
import "unicode.asm" as unicode
import "font.asm" as font
import "icons.asm" as icons
import "ttf.asm" as ttf
import "sysfont.asm" as sysfont
import "keys.asm" as keys
import "layout.asm" as lay
import "pty.asm" as pty
import "screen.asm" as scr
import "vt.asm" as vt
import "xkb.asm" as xkb
import "wayland.asm" as wl
import "x11.asm" as x11_be
import "display.asm" as disp
import "svg.asm" as svg
import "themes.asm" as themes
import "ui.asm" as ui
import "paint.asm" as paint
import "profiles.asm" as prof
import "settings.asm" as settings
import "app.asm" as app

// ============================================================================
// W^X ELF64 Executable Header
// ============================================================================

ehdr:
    emit abi.elf64_wx_header(entry=_start, base=ehdr, rx_size=text_end - ehdr, rw_off=text_end - ehdr, rw_vaddr=text_end, rw_filesz=0, rw_memsz=bss_end - text_end)

// ============================================================================
// Machine-Checkable Contracts (3 routines, Dual-Arch Portable)
// ============================================================================

contract _parse_u32
    inputs    abi.arg0
    outputs   abi.ret0
    clobbers  abi.arg1, abi.arg2, abi.t0, abi.t1, flags
    stack_max 0
    stack_net 0
end

contract main_entry
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.ret1, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 20640
    stack_net 0
end

contract _start
    inputs    none
    outputs   none
    clobbers  abi.ret0, abi.ret1, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, abi.lr, abi.syscall_clobbers, flags
    stack_max 20672
    noreturn
end

// ============================================================================
// Entrypoint & CLI Parser
// ============================================================================

align 16
// _parse_u32(arg0=cstr) -> ret0=value (0..0xFFFFFFFF) or -1 on error
_parse_u32:
    do
        let a0 @ abi.arg0, ptr @ abi.arg1, lim @ abi.arg2
        let res @ abi.ret0, t0 @ abi.t0, t1 @ abi.t1

        if a0 == 0 then
            res = -1
            ret
        end
        ptr = a0
        t0:32 = mem8[ptr]
        if t0:32 == 0 then
            res = -1
            ret
        end
        res = 0
        movi @lim, 0xFFFFFFFF
    .lp:
        t0:32 = mem8[ptr]
        if t0:32 == 0 then
            ret
        end
        t0:32 -= '0'
        if t0:32 >u 9 then
            res = -1
            ret
        end
        t1 = 10
        res *= t1
        res += t0
        if res >u lim then
            res = -1
            ret
        end
        ptr += 1
        goto .lp
    end

align 16
// main_entry(arg0=argc, arg1=argv, arg2=envp) -> ret0=exit_code
main_entry:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2
        let res @ abi.ret0, t0 @ abi.t0
        let cur @ abi.s0, argc @ abi.s1, argv @ abi.s2, envp @ abi.s3, idx @ abi.s4

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, locals(cfg: app.AppConfig), align 16
            argc = a0
            argv = a1
            envp = a2

            // Defaults
            t0 = abi.DISP_AUTO
            mem32[stack + frame.cfg + app.AppConfig.backend_mode] = t0
            t0 = abi.DEFAULT_WIN_W
            mem32[stack + frame.cfg + app.AppConfig.width] = t0
            t0 = abi.DEFAULT_WIN_H
            mem32[stack + frame.cfg + app.AppConfig.height] = t0
            t0 = 255
            mem32[stack + frame.cfg + app.AppConfig.bg_alpha] = t0
            t0 = 1
            mem32[stack + frame.cfg + app.AppConfig.scale] = t0
            t0 = 0
            mem32[stack + frame.cfg + app.AppConfig.test_card] = t0
            mem64[stack + frame.cfg + app.AppConfig.opt_cmd] = t0
            // Linux platform default: KDE Breeze when XDG_CURRENT_DESKTOP starts with "KDE", else GNOME Adwaita
            t0 = abi.STYLE_GNOME
            a0 = envp
            addr.near @a1, env_xdg_desk
            invoke linux.env_lookup
            if res ~= 0 then
                a0:32 = mem8[res]
                if a0:32 == 'K' then
                    t0 = abi.STYLE_KDE
                end
            end
            mem32[stack + frame.cfg + app.AppConfig.ui_style] = t0
            t0 = 0
            mem32[stack + frame.cfg + app.AppConfig._pad] = t0
            mem64[stack + frame.cfg + app.AppConfig.opt_font] = t0

            // Iterate argv[1..argc-1]
            idx = 1
        .arg_lp:
            if idx >=s argc then
                goto .run_app
            end
            cur = mem64[argv + idx * 8]
            if cur == 0 then
                goto .run_app
            end

            // -h / --help
            a0 = cur
            addr.near @a1, opt_h
            invoke linux.cstr_eq
            if res ~= 0 then
                goto .show_help
            end

            a0 = cur
            addr.near @a1, opt_help
            invoke linux.cstr_eq
            if res ~= 0 then
                goto .show_help
            end

            // --wayland
            a0 = cur
            addr.near @a1, opt_wayland
            invoke linux.cstr_eq
            if res ~= 0 then
                goto .set_wayland
            end

            // --x11
            a0 = cur
            addr.near @a1, opt_x11
            invoke linux.cstr_eq
            if res ~= 0 then
                goto .set_x11
            end

            // --ssd
            a0 = cur
            addr.near @a1, opt_ssd
            invoke linux.cstr_eq
            if res ~= 0 then
                goto .set_ssd
            end

            // --test-card
            a0 = cur
            addr.near @a1, opt_test_card
            invoke linux.cstr_eq
            if res ~= 0 then
                goto .set_test_card
            end

            // --alpha <0..255>
            a0 = cur
            addr.near @a1, opt_alpha
            invoke linux.cstr_eq
            if res ~= 0 then
                goto .set_alpha
            end

            // --width <px>
            a0 = cur
            addr.near @a1, opt_width
            invoke linux.cstr_eq
            if res ~= 0 then
                goto .set_width
            end

            // --height <px>
            a0 = cur
            addr.near @a1, opt_height
            invoke linux.cstr_eq
            if res ~= 0 then
                goto .set_height
            end

            // --scale <1|2>
            a0 = cur
            addr.near @a1, opt_scale
            invoke linux.cstr_eq
            if res ~= 0 then
                goto .set_scale
            end

            // --style <tahoe|classic|minimal>
            a0 = cur
            addr.near @a1, opt_style
            invoke linux.cstr_eq
            if res ~= 0 then
                goto .set_style
            end

            // --font <path|builtin>
            a0 = cur
            addr.near @a1, opt_font
            invoke linux.cstr_eq
            if res ~= 0 then
                goto .set_font
            end

            // -e <cmd>
            a0 = cur
            addr.near @a1, opt_e
            invoke linux.cstr_eq
            if res ~= 0 then
                goto .set_cmd
            end

            goto .bad_usage

        .set_wayland:
            t0:32 = mem32[stack + frame.cfg + app.AppConfig.backend_mode]
            t0:32 &= ~abi.DISP_BACKEND_MASK
            t0:32 |= abi.DISP_WAYLAND
            mem32[stack + frame.cfg + app.AppConfig.backend_mode] = t0
            idx += 1
            goto .arg_lp

        .set_x11:
            t0:32 = mem32[stack + frame.cfg + app.AppConfig.backend_mode]
            t0:32 &= ~abi.DISP_BACKEND_MASK
            t0:32 |= abi.DISP_X11
            mem32[stack + frame.cfg + app.AppConfig.backend_mode] = t0
            idx += 1
            goto .arg_lp

        .set_ssd:
            t0:32 = mem32[stack + frame.cfg + app.AppConfig.backend_mode]
            t0:32 |= abi.DISP_OPT_SSD
            mem32[stack + frame.cfg + app.AppConfig.backend_mode] = t0
            idx += 1
            goto .arg_lp

        .set_test_card:
            t0 = 1
            mem32[stack + frame.cfg + app.AppConfig.test_card] = t0
            idx += 1
            goto .arg_lp

        .set_alpha:
            idx += 1
            if idx >=s argc then
                goto .bad_usage
            end
            a0 = mem64[argv + idx * 8]
            invoke _parse_u32
            if res <s 0 then
                goto .bad_usage
            end
            if res >u 255 then
                goto .bad_usage
            end
            mem32[stack + frame.cfg + app.AppConfig.bg_alpha] = res
            idx += 1
            goto .arg_lp

        .set_width:
            idx += 1
            if idx >=s argc then
                goto .bad_usage
            end
            a0 = mem64[argv + idx * 8]
            invoke _parse_u32
            if res <s 160 then
                goto .bad_usage
            end
            t0 = 16384
            if res >s t0 then
                goto .bad_usage
            end
            mem32[stack + frame.cfg + app.AppConfig.width] = res
            idx += 1
            goto .arg_lp

        .set_height:
            idx += 1
            if idx >=s argc then
                goto .bad_usage
            end
            a0 = mem64[argv + idx * 8]
            invoke _parse_u32
            if res <s 120 then
                goto .bad_usage
            end
            t0 = 16384
            if res >s t0 then
                goto .bad_usage
            end
            mem32[stack + frame.cfg + app.AppConfig.height] = res
            idx += 1
            goto .arg_lp

        .set_scale:
            idx += 1
            if idx >=s argc then
                goto .bad_usage
            end
            a0 = mem64[argv + idx * 8]
            invoke _parse_u32
            if res <s 1 then
                goto .bad_usage
            end
            if res >s 2 then
                goto .bad_usage
            end
            mem32[stack + frame.cfg + app.AppConfig.scale] = res
            idx += 1
            goto .arg_lp

        .set_style:
            idx += 1
            if idx >=s argc then
                goto .bad_usage
            end
            cur = mem64[argv + idx * 8]
            if cur == 0 then
                goto .bad_usage
            end
            a0 = cur
            addr.near @a1, val_kde
            invoke linux.cstr_eq
            if res ~= 0 then
                t0 = abi.STYLE_KDE
                mem32[stack + frame.cfg + app.AppConfig.ui_style] = t0
                idx += 1
                goto .arg_lp
            end
            a0 = cur
            addr.near @a1, val_mavericks
            invoke linux.cstr_eq
            if res ~= 0 then
                t0 = abi.STYLE_KDE
                mem32[stack + frame.cfg + app.AppConfig.ui_style] = t0
                idx += 1
                goto .arg_lp
            end
            a0 = cur
            addr.near @a1, val_windows
            invoke linux.cstr_eq
            if res ~= 0 then
                t0 = abi.STYLE_WINDOWS
                mem32[stack + frame.cfg + app.AppConfig.ui_style] = t0
                idx += 1
                goto .arg_lp
            end
            a0 = cur
            addr.near @a1, val_tahoe
            invoke linux.cstr_eq
            if res ~= 0 then
                t0 = abi.STYLE_WINDOWS
                mem32[stack + frame.cfg + app.AppConfig.ui_style] = t0
                idx += 1
                goto .arg_lp
            end
            a0 = cur
            addr.near @a1, val_macos
            invoke linux.cstr_eq
            if res ~= 0 then
                t0 = abi.STYLE_MACOS
                mem32[stack + frame.cfg + app.AppConfig.ui_style] = t0
                idx += 1
                goto .arg_lp
            end
            a0 = cur
            addr.near @a1, val_classic
            invoke linux.cstr_eq
            if res ~= 0 then
                t0 = abi.STYLE_MACOS
                mem32[stack + frame.cfg + app.AppConfig.ui_style] = t0
                idx += 1
                goto .arg_lp
            end
            a0 = cur
            addr.near @a1, val_gnome
            invoke linux.cstr_eq
            if res ~= 0 then
                t0 = abi.STYLE_GNOME
                mem32[stack + frame.cfg + app.AppConfig.ui_style] = t0
                idx += 1
                goto .arg_lp
            end
            a0 = cur
            addr.near @a1, val_minimal
            invoke linux.cstr_eq
            if res ~= 0 then
                t0 = abi.STYLE_GNOME
                mem32[stack + frame.cfg + app.AppConfig.ui_style] = t0
                idx += 1
                goto .arg_lp
            end
            goto .bad_usage

        .set_font:
            idx += 1
            if idx >=s argc then
                goto .bad_usage
            end
            t0 = mem64[argv + idx * 8]
            if t0 == 0 then
                goto .bad_usage
            end
            mem64[stack + frame.cfg + app.AppConfig.opt_font] = t0
            idx += 1
            goto .arg_lp

        .set_cmd:
            idx += 1
            if idx >=s argc then
                goto .bad_usage
            end
            t0 = mem64[argv + idx * 8]
            if t0 == 0 then
                goto .bad_usage
            end
            mem64[stack + frame.cfg + app.AppConfig.opt_cmd] = t0
            idx += 1
            goto .arg_lp

        .show_help:
            a0 = abi.STDOUT
            addr.near @a1, msg_usage
            addr.near @a2, msg_usage_end
            a2 -= a1
            invoke linux.sys_write_all
            res = 0
            goto .done

        .bad_usage:
            a0 = abi.STDERR
            addr.near @a1, msg_usage
            addr.near @a2, msg_usage_end
            a2 -= a1
            invoke linux.sys_write_all
            res = 2
            goto .done

        .run_app:
            addr_stack @a0, frame.cfg
            a1 = envp
            invoke app.app_run

        .done:
        end
        ret
    end

align 16
_start:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2
        let res @ abi.ret0
        if_arch x86
            mov @a0, [rsp]
            lea @a1, [rsp + 8]
            lea @a2, [@a1 + @a0 * 8 + 8]
        elseif_arch aarch64
            ldr @a0, [sp]
            add @a1, sp, 8
            add @a2, @a1, @a0, lsl 3
            add @a2, @a2, 8
        end
        invoke main_entry
        a0:32 := res:32
        invoke linux.sys_exit_group
    end

// ============================================================================
// Emit Module Text Regions (Clean Dependency Order)
// ============================================================================

emit linux.text
emit unicode.text
emit font.text
emit icons.text
emit ttf.text
emit sysfont.text
emit keys.text
emit lay.text
emit pty.text
emit scr.text
emit vt.text
emit xkb.text
emit wl.text
emit x11_be.text
emit disp.text
emit blit.text
emit sttf.text
emit boxdraw.text
emit svg.text
emit themes.text
emit ui.text
emit paint.text
emit prof.text
emit settings.text
emit app.text

// ============================================================================
// Read-Only CLI Option & Usage Strings
// ============================================================================

align 8
opt_h:         byte "-h", 0
opt_help:      byte "--help", 0
opt_wayland:   byte "--wayland", 0
opt_x11:       byte "--x11", 0
opt_ssd:       byte "--ssd", 0
opt_alpha:     byte "--alpha", 0
opt_width:     byte "--width", 0
opt_height:    byte "--height", 0
opt_scale:     byte "--scale", 0
opt_style:     byte "--style", 0
opt_font:      byte "--font", 0
val_windows:   byte "windows", 0
val_macos:     byte "macos", 0
val_gnome:     byte "gnome", 0
val_kde:       byte "kde", 0
val_mavericks: byte "mavericks", 0
val_tahoe:     byte "tahoe", 0
val_classic:   byte "classic", 0
val_minimal:   byte "minimal", 0
env_xdg_desk:  byte "XDG_CURRENT_DESKTOP", 0
opt_test_card: byte "--test-card", 0
opt_e:         byte "-e", 0

msg_usage:
    byte "rotom - pure assembly terminal emulator (Wayland + X11)", 10
    byte "Usage: rotom [OPTIONS]", 10
    byte 10
    byte "Options:", 10
    byte "  --wayland                Force native Wayland backend", 10
    byte "  --x11                    Force native X11 backend", 10
    byte "  --ssd                    Request server-side window decorations (disable CSD)", 10
    byte "  --style <mavericks|tahoe|classic|minimal>  UI theme style (default: tahoe; Ctrl+, Settings)", 10
    byte "  --font <path|builtin>    TrueType font path or 'builtin' (default: system monospace font)", 10
    byte "  --alpha <0..255>         Background opacity (default: auto: 186 frosted w/ blur, 244 opaque without)", 10
    byte "  --width <px>             Initial window width (default: 1080)", 10
    byte "  --height <px>            Initial window height (default: 680)", 10
    byte "  --scale <1|2>            UI/glyph integer scale factor (default: 1)", 10
    byte "  --test-card              Render premultiplied alpha test card", 10
    byte "  -e <cmd>                 Execute command via /bin/sh -c <cmd>", 10
    byte "  -h, --help               Show this help message and exit", 10
msg_usage_end:

align 0x1000
text_end:

region bss, address=text_end
bss_end: reserve u8[0], align=16
end
