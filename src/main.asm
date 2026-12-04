// src/main.asm — Layer 5: Rotom ELF64 Entrypoint, CLI Parser & Region Layout
// Produces a pure W^X, zero-dependency, static Linux x86-64 ELF64 binary.
// All routines use SysV AMD64 ABI and have machine-checkable contracts.

bits 64
org 0x400000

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
import "x11.asm" as x11
import "display.asm" as disp
import "paint.asm" as paint
import "app.asm" as app

// ============================================================================
// W^X ELF64 Executable Header
// ============================================================================

ehdr:
    emit abi.elf64_wx_header(entry=_start, base=ehdr, rx_size=text_end - ehdr, rw_off=text_end - ehdr, rw_vaddr=text_end, rw_filesz=0, rw_memsz=bss_end - text_end)

// ============================================================================
// Machine-Checkable Contracts
// ============================================================================

contract _parse_u32
    inputs    rdi
    outputs   rax
    clobbers  rcx, rdx, rdi, flags
    stack_max 0
    stack_net 0
end

contract main_entry
    inputs    rdi, rsi, rdx
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 20608
    stack_net 0
end

contract _start
    inputs    none
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 20624
    noreturn
end

// ============================================================================
// Entrypoint & CLI Parser
// ============================================================================

align 16
// _parse_u32(rdi=cstr) -> rax=value (0..0xFFFFFFFF) or -1 on error
_parse_u32:
    test rdi, rdi
    jz .bad
    movzx ecx, byte [rdi]
    test ecx, ecx
    jz .bad
    xor eax, eax
.lp:
    movzx ecx, byte [rdi]
    test ecx, ecx
    jz .ok
    sub ecx, '0'
    cmp ecx, 9
    ja .bad
    imul rax, rax, 10
    add rax, rcx
    mov edx, 0xFFFFFFFF
    cmp rax, rdx
    ja .bad
    add rdi, 1
    jmp .lp
.ok:
    ret
.bad:
    mov rax, -1
    ret

align 16
// main_entry(rdi=argc, rsi=argv, rdx=envp) -> eax=exit_code
main_entry:
    frame save rbx, r12, r13, r14, r15, locals(cfg: app.AppConfig), align 16
        mov r12, rdi                    // argc
        mov r13, rsi                    // argv
        mov r14, rdx                    // envp

        // Defaults
        mov dword [rsp + frame.cfg + app.AppConfig.backend_mode], abi.DISP_AUTO
        mov dword [rsp + frame.cfg + app.AppConfig.width], abi.DEFAULT_WIN_W
        mov dword [rsp + frame.cfg + app.AppConfig.height], abi.DEFAULT_WIN_H
        mov dword [rsp + frame.cfg + app.AppConfig.bg_alpha], abi.ALPHA_AUTO
        mov dword [rsp + frame.cfg + app.AppConfig.scale], 1
        mov dword [rsp + frame.cfg + app.AppConfig.test_card], 0
        mov qword [rsp + frame.cfg + app.AppConfig.opt_cmd], 0
        mov dword [rsp + frame.cfg + app.AppConfig.ui_style], abi.STYLE_TAHOE
        mov dword [rsp + frame.cfg + app.AppConfig._pad], 0
        mov qword [rsp + frame.cfg + app.AppConfig.opt_font], 0

        // Iterate argv[1..argc-1]
        mov r15d, 1
    .arg_lp:
        cmp r15, r12
        jge .run_app
        mov rbx, [r13 + r15 * 8]
        test rbx, rbx
        jz .run_app

        // -h / --help
        mov rdi, rbx
        lea rsi, [opt_h]
        call linux.cstr_eq
        test rax, rax
        jnz .show_help

        mov rdi, rbx
        lea rsi, [opt_help]
        call linux.cstr_eq
        test rax, rax
        jnz .show_help

        // --wayland
        mov rdi, rbx
        lea rsi, [opt_wayland]
        call linux.cstr_eq
        test rax, rax
        jnz .set_wayland

        // --x11
        mov rdi, rbx
        lea rsi, [opt_x11]
        call linux.cstr_eq
        test rax, rax
        jnz .set_x11

        // --ssd
        mov rdi, rbx
        lea rsi, [opt_ssd]
        call linux.cstr_eq
        test rax, rax
        jnz .set_ssd

        // --test-card
        mov rdi, rbx
        lea rsi, [opt_test_card]
        call linux.cstr_eq
        test rax, rax
        jnz .set_test_card

        // --alpha <0..255>
        mov rdi, rbx
        lea rsi, [opt_alpha]
        call linux.cstr_eq
        test rax, rax
        jnz .set_alpha

        // --width <px>
        mov rdi, rbx
        lea rsi, [opt_width]
        call linux.cstr_eq
        test rax, rax
        jnz .set_width

        // --height <px>
        mov rdi, rbx
        lea rsi, [opt_height]
        call linux.cstr_eq
        test rax, rax
        jnz .set_height

        // --scale <1|2>
        mov rdi, rbx
        lea rsi, [opt_scale]
        call linux.cstr_eq
        test rax, rax
        jnz .set_scale

        // --style <tahoe|classic|minimal>
        mov rdi, rbx
        lea rsi, [opt_style]
        call linux.cstr_eq
        test rax, rax
        jnz .set_style

        // --font <path|builtin>
        mov rdi, rbx
        lea rsi, [opt_font]
        call linux.cstr_eq
        test rax, rax
        jnz .set_font

        // -e <cmd>
        mov rdi, rbx
        lea rsi, [opt_e]
        call linux.cstr_eq
        test rax, rax
        jnz .set_cmd

        jmp .bad_usage

    .set_wayland:
        and dword [rsp + frame.cfg + app.AppConfig.backend_mode], ~abi.DISP_BACKEND_MASK
        or  dword [rsp + frame.cfg + app.AppConfig.backend_mode], abi.DISP_WAYLAND
        add r15, 1
        jmp .arg_lp

    .set_x11:
        and dword [rsp + frame.cfg + app.AppConfig.backend_mode], ~abi.DISP_BACKEND_MASK
        or  dword [rsp + frame.cfg + app.AppConfig.backend_mode], abi.DISP_X11
        add r15, 1
        jmp .arg_lp

    .set_ssd:
        or  dword [rsp + frame.cfg + app.AppConfig.backend_mode], abi.DISP_OPT_SSD
        add r15, 1
        jmp .arg_lp

    .set_test_card:
        mov dword [rsp + frame.cfg + app.AppConfig.test_card], 1
        add r15, 1
        jmp .arg_lp

    .set_alpha:
        add r15, 1
        cmp r15, r12
        jge .bad_usage
        mov rdi, [r13 + r15 * 8]
        call _parse_u32
        test rax, rax
        js .bad_usage
        cmp rax, 255
        ja .bad_usage
        mov [rsp + frame.cfg + app.AppConfig.bg_alpha], eax
        add r15, 1
        jmp .arg_lp

    .set_width:
        add r15, 1
        cmp r15, r12
        jge .bad_usage
        mov rdi, [r13 + r15 * 8]
        call _parse_u32
        cmp rax, 160
        jl .bad_usage
        cmp rax, 16384
        jg .bad_usage
        mov [rsp + frame.cfg + app.AppConfig.width], eax
        add r15, 1
        jmp .arg_lp

    .set_height:
        add r15, 1
        cmp r15, r12
        jge .bad_usage
        mov rdi, [r13 + r15 * 8]
        call _parse_u32
        cmp rax, 120
        jl .bad_usage
        cmp rax, 16384
        jg .bad_usage
        mov [rsp + frame.cfg + app.AppConfig.height], eax
        add r15, 1
        jmp .arg_lp

    .set_scale:
        add r15, 1
        cmp r15, r12
        jge .bad_usage
        mov rdi, [r13 + r15 * 8]
        call _parse_u32
        cmp rax, 1
        jl .bad_usage
        cmp rax, 2
        jg .bad_usage
        mov [rsp + frame.cfg + app.AppConfig.scale], eax
        add r15, 1
        jmp .arg_lp

    .set_style:
        add r15, 1
        cmp r15, r12
        jge .bad_usage
        mov rbx, [r13 + r15 * 8]
        test rbx, rbx
        jz .bad_usage
        mov rdi, rbx
        lea rsi, [val_tahoe]
        call linux.cstr_eq
        test rax, rax
        jnz .st_tahoe
        mov rdi, rbx
        lea rsi, [val_classic]
        call linux.cstr_eq
        test rax, rax
        jnz .st_classic
        mov rdi, rbx
        lea rsi, [val_minimal]
        call linux.cstr_eq
        test rax, rax
        jnz .st_minimal
        jmp .bad_usage
    .st_tahoe:
        mov dword [rsp + frame.cfg + app.AppConfig.ui_style], abi.STYLE_TAHOE
        add r15, 1
        jmp .arg_lp
    .st_classic:
        mov dword [rsp + frame.cfg + app.AppConfig.ui_style], abi.STYLE_CLASSIC
        add r15, 1
        jmp .arg_lp
    .st_minimal:
        mov dword [rsp + frame.cfg + app.AppConfig.ui_style], abi.STYLE_MINIMAL
        add r15, 1
        jmp .arg_lp

    .set_font:
        add r15, 1
        cmp r15, r12
        jge .bad_usage
        mov rax, [r13 + r15 * 8]
        test rax, rax
        jz .bad_usage
        mov [rsp + frame.cfg + app.AppConfig.opt_font], rax
        add r15, 1
        jmp .arg_lp

    .set_cmd:
        add r15, 1
        cmp r15, r12
        jge .bad_usage
        mov rax, [r13 + r15 * 8]
        test rax, rax
        jz .bad_usage
        mov [rsp + frame.cfg + app.AppConfig.opt_cmd], rax
        add r15, 1
        jmp .arg_lp

    .show_help:
        mov edi, abi.STDOUT
        lea rsi, [msg_usage]
        mov rdx, msg_usage_end - msg_usage
        call linux.sys_write_all
        xor eax, eax
        jmp .done

    .bad_usage:
        mov edi, abi.STDERR
        lea rsi, [msg_usage]
        mov rdx, msg_usage_end - msg_usage
        call linux.sys_write_all
        mov eax, 2
        jmp .done

    .run_app:
        lea rdi, [rsp + frame.cfg]
        mov rsi, r14
        call app.app_run

    .done:
    end
    ret

align 16
_start:
    mov rdi, [rsp]
    lea rsi, [rsp + 8]
    lea rdx, [rsi + rdi * 8 + 8]
    call main_entry
    mov edi, eax
    call linux.sys_exit_group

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
emit x11.text
emit disp.text
emit paint.text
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
val_tahoe:     byte "tahoe", 0
val_classic:   byte "classic", 0
val_minimal:   byte "minimal", 0
opt_test_card: byte "--test-card", 0
opt_e:         byte "-e", 0

msg_usage:
    byte "rotom - pure x86-64 assembly terminal emulator (Wayland + X11)", 10
    byte "Usage: rotom [OPTIONS]", 10
    byte 10
    byte "Options:", 10
    byte "  --wayland                Force native Wayland backend", 10
    byte "  --x11                    Force native X11 backend", 10
    byte "  --ssd                    Request server-side window decorations (disable CSD)", 10
    byte "  --style <tahoe|classic|minimal>  UI theme style (default: tahoe; Ctrl+Shift+S cycles)", 10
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
