// src/sysfont.asm — Layer 3: Zero-Dependency Linux System Monospace Font Discovery
// Dependencies: Layer 0 (abi.asm), Layer 1 (linux.asm), Layer 2 (ttf.asm)
// Discovers and loads the system's default monospace font into abi.FontAtlas:
//   1. Explicit --font <path> (or "builtin" to keep embedded JetBrains Mono)
//   2. fc-match -f %{file}\n monospace / monospace:bold (exact Fontconfig match)
//   3. Pure-syscall fallback: parses ~/.config/kdeglobals, ~/.config/fontconfig/fonts.conf,
//      /etc/fonts/local.conf, /etc/fonts/conf.d/*.conf (by numeric prefix) and scans
//      standard Linux font directories via SYS_GETDENTS64.
//   4. Graceful fallback to embedded JetBrains Mono (atlas.loaded == 0).
// Zero libc, zero libfontconfig, zero writable globals. Strict Kyogre contracts.

bits 64

import "abi.asm" as abi
import "linux.asm" as linux
import "ttf.asm" as ttf

// ============================================================================
// Constants & Temporary Discovery Workspace
// ============================================================================

SF_PATH_CAP     = 512
SF_FAM_CAP      = 128
SF_XML_CAP      = 16384
SF_DIRENT_CAP   = 4096
SF_STACK_DIRS   = 64

struct SysFontWork
    reg_path:   u8[SF_PATH_CAP]                     // +0
    bold_path:  u8[SF_PATH_CAP]                     // +512
    tmp_path:   u8[SF_PATH_CAP]                     // +1024
    best_conf:  u8[SF_PATH_CAP]                     // +1536  lowest-prefix matching conf filename
    family:     u8[SF_FAM_CAP]                      // +2048
    cand_fam:   u8[SF_FAM_CAP]                      // +2176
    xml_buf:    u8[SF_XML_CAP]                      // +2304
    dent_buf:   u8[SF_DIRENT_CAP]                   // +18688
    dir_stack:  u8[SF_STACK_DIRS * SF_PATH_CAP]     // +22784 (32768 bytes)
    dir_depth:  u8[SF_STACK_DIRS]                   // +55552
    has_reg:    u32                                 // +55616
    has_bold:   u32                                 // +55620
    reg_is_lt:  u32                                 // +55624 (1 if current reg_path is Light/Thin)
    _pad0:      u32                                 // +55628
end
assert SysFontWork.reg_path == 0
assert SysFontWork.bold_path == 512
assert SysFontWork.family == 2048

// ============================================================================
// Machine-Checkable Contracts
// ============================================================================

contract _sf_tolower
    inputs    rdi
    outputs   rax
    clobbers  flags
    stack_max 0
    stack_net 0
end

contract _sf_copy_cstr
    inputs    rdi, rsi, rdx
    outputs   rax
    clobbers  rcx, rdx, flags
    stack_max 0
    stack_net 0
end

contract _sf_join_path
    inputs    rdi, rsi, rdx, rcx
    outputs   rax
    clobbers  rcx, r8, r9, flags
    stack_max 0
    stack_net 0
end

contract _sf_norm_contains
    inputs    rdi, rsi
    outputs   rax
    clobbers  rcx, rdx, r8, r9, r10, r11, flags
    stack_max 0
    stack_net 0
end

contract _sf_has_ttf_ext
    inputs    rdi
    outputs   rax
    clobbers  rcx, rdx, flags
    stack_max 0
    stack_net 0
end

contract _sf_find_substr
    inputs    rdi, rsi, rdx
    outputs   rax
    clobbers  rcx, rsi, r8, r9, r10, flags
    stack_max 0
    stack_net 0
end

contract _sf_run_fcmatch
    inputs    rdi, rsi, rdx, rcx
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 256
    stack_net 0
end

contract _sf_parse_fc_xml
    inputs    rdi, rsi, rdx, rcx
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 256
    stack_net 0
end

contract _sf_read_fc_file
    inputs    rdi, rsi, rdx, rcx
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 384
    stack_net 0
end

contract _sf_extract_kde_fixed
    inputs    rdi, rsi, rdx, rcx
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 256
    stack_net 0
end

contract _sf_discover_family
    inputs    rdi, rsi
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 512
    stack_net 0
end

contract _sf_scan_dir_for_family
    inputs    rdi, rsi, rdx
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 256
    stack_net 0
end

contract _sf_find_in_std_dirs
    inputs    rdi, rsi, rdx
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 384
    stack_net 0
end

contract sysfont_discover_and_load
    inputs    rdi, rsi, rdx
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 1280
    stack_net 0
end

// ============================================================================
// Implementation (pure RX region text, align=16)
// ============================================================================

region text, align=16

// _sf_tolower(edi=ch) -> eax=lowercase ch
_sf_tolower:
    mov eax, edi
    cmp eax, 'A'
    jb .done
    cmp eax, 'Z'
    ja .done
    add eax, 32
.done:
    ret

// _sf_copy_cstr(rdi=dst, rsi=src, rdx=cap) -> rax=written_len (excluding NUL)
_sf_copy_cstr:
    xor eax, eax
    test rdx, rdx
    jz .done
    sub rdx, 1
.lp:
    cmp rax, rdx
    jae .nul
    mov cl, byte [rsi + rax]
    test cl, cl
    jz .nul
    mov byte [rdi + rax], cl
    add rax, 1
    jmp .lp
.nul:
    mov byte [rdi + rax], 0
.done:
    ret

// _sf_join_path(rdi=dst, rsi=dir, rdx=name, rcx=cap) -> rax=total_len (0 if overflow)
_sf_join_path:
    xor eax, eax
    cmp rcx, 2
    jb .fail
    sub rcx, 1
.lp1:
    mov r8b, byte [rsi + rax]
    test r8b, r8b
    jz .slash
    cmp rax, rcx
    jae .fail
    mov byte [rdi + rax], r8b
    add rax, 1
    jmp .lp1
.slash:
    test rax, rax
    jz .lp2_init
    cmp byte [rdi + rax - 1], '/'
    je .lp2_init
    cmp rax, rcx
    jae .fail
    mov byte [rdi + rax], '/'
    add rax, 1
.lp2_init:
    xor r9d, r9d
.lp2:
    mov r8b, byte [rdx + r9]
    test r8b, r8b
    jz .ok
    cmp rax, rcx
    jae .fail
    mov byte [rdi + rax], r8b
    add rax, 1
    add r9, 1
    jmp .lp2
.ok:
    mov byte [rdi + rax], 0
    ret
.fail:
    mov byte [rdi], 0
    xor eax, eax
    ret

// _sf_norm_contains(rdi=haystack_cstr, rsi=needle_cstr) -> eax=1 if normalized needle in haystack else 0
// Case-insensitive match ignoring spaces, '-', '_' in both strings.
_sf_norm_contains:
    xor r8d, r8d                        // h_start = 0
.outer:
    movzx eax, byte [rdi + r8]
    test eax, eax
    jz .no
    // Skip ignorable chars at start
    cmp al, ' '
    je .outer_next
    cmp al, '-'
    je .outer_next
    cmp al, '_'
    je .outer_next

    mov r9, r8                          // hi = h_start
    xor r10d, r10d                      // ni = 0
.inner:
    // Advance ni past ignorable chars
.skip_n:
    movzx ecx, byte [rsi + r10]
    test ecx, ecx
    jz .yes                             // matched entire needle!
    cmp cl, ' '
    je .adv_n
    cmp cl, '-'
    je .adv_n
    cmp cl, '_'
    je .adv_n
    jmp .skip_h
.adv_n:
    add r10, 1
    jmp .skip_n

.skip_h:
    movzx edx, byte [rdi + r9]
    test edx, edx
    jz .no
    cmp dl, ' '
    je .adv_h
    cmp dl, '-'
    je .adv_h
    cmp dl, '_'
    je .adv_h
    jmp .cmp_ch
.adv_h:
    add r9, 1
    jmp .skip_h

.cmp_ch:
    // Lowercase cl and dl
    cmp cl, 'A'
    jb .c_ok
    cmp cl, 'Z'
    ja .c_ok
    add cl, 32
.c_ok:
    cmp dl, 'A'
    jb .d_ok
    cmp dl, 'Z'
    ja .d_ok
    add dl, 32
.d_ok:
    cmp cl, dl
    jne .outer_next
    add r9, 1
    add r10, 1
    jmp .inner

.outer_next:
    add r8, 1
    jmp .outer

.yes:
    mov eax, 1
    ret
.no:
    xor eax, eax
    ret

// _sf_has_ttf_ext(rdi=name_cstr) -> eax=1 if ends with .ttf or .ttc (case-insensitive)
_sf_has_ttf_ext:
    xor ecx, ecx
.len:
    cmp byte [rdi + rcx], 0
    je .chk
    add ecx, 1
    jmp .len
.chk:
    cmp ecx, 5
    jb .no
    cmp byte [rdi + rcx - 4], '.'
    jne .no
    movzx eax, byte [rdi + rcx - 3]
    or eax, 0x20
    cmp al, 't'
    jne .no
    movzx eax, byte [rdi + rcx - 2]
    or eax, 0x20
    cmp al, 't'
    jne .no
    movzx eax, byte [rdi + rcx - 1]
    or eax, 0x20
    cmp al, 'f'
    je .yes
    cmp al, 'c'
    je .yes
.no:
    xor eax, eax
    ret
.yes:
    mov eax, 1
    ret

// _sf_find_substr(rdi=buf, rsi=buf_len, rdx=needle_cstr) -> rax=offset or -1
_sf_find_substr:
    xor r8d, r8d                        // needle_len
.nl:
    cmp byte [rdx + r8], 0
    je .n_ok
    add r8, 1
    jmp .nl
.n_ok:
    test r8, r8
    jz .ret_zero
    cmp rsi, r8
    jb .nf
    sub rsi, r8                         // max_start = buf_len - needle_len
    xor r9d, r9d                        // i = 0
.lp:
    cmp r9, rsi
    ja .nf
    xor r10d, r10d
.cmp_lp:
    cmp r10, r8
    jae .found
    lea rcx, [r9 + r10]
    mov al, byte [rdi + rcx]
    cmp al, byte [rdx + r10]
    jne .next
    add r10, 1
    jmp .cmp_lp
.next:
    add r9, 1
    jmp .lp
.found:
    mov rax, r9
    ret
.ret_zero:
    xor eax, eax
    ret
.nf:
    mov rax, -1
    ret

// ----------------------------------------------------------------------------
// _sf_run_fcmatch(rdi=pattern_cstr, rsi=envp, rdx=out_path, ecx=cap) -> eax=len (0 if unavailable)
// Runs `fc-match -f %{file}\n <pattern>` via pipe2 + fork + execve + wait4.
// ----------------------------------------------------------------------------
_sf_run_fcmatch:
    frame save rbx, rbp, r12, r13, r14, r15, locals(pipefd: i32[2], wstatus: i32, argv: u64[5]), align 16
        mov rbx, rdi                    // pattern
        mov rbp, rsi                    // envp
        mov r12, rdx                    // out_path
        mov r13d, ecx                   // cap

        test r12, r12
        jz .ret_zero
        cmp r13d, 2
        jb .ret_zero
        mov byte [r12], 0

        // pipe2(&pipefd, O_CLOEXEC)
        lea rdi, [rsp + frame.pipefd]
        mov esi, abi.O_CLOEXEC
        call linux.sys_pipe2
        test rax, rax
        js .ret_zero

        call linux.sys_fork_raw
        test rax, rax
        js .fail_pipe
        jz .in_child

        // ---- Parent ----
        mov r14d, eax                   // child_pid
        mov edi, [rsp + frame.pipefd + 4]
        call linux.sys_close            // close write end

        xor r15d, r15d                  // total read
        lea r8d, [r13d - 1]
    .rd_lp:
        cmp r15d, r8d
        jae .rd_done
        mov edi, [rsp + frame.pipefd + 0]
        lea rsi, [r12 + r15]
        mov edx, r8d
        sub edx, r15d
        call linux.sys_read
        test rax, rax
        jg .rd_adv
        cmp rax, -abi.EINTR
        je .rd_lp
        jmp .rd_done
    .rd_adv:
        add r15d, eax
        jmp .rd_lp

    .rd_done:
        mov edi, [rsp + frame.pipefd + 0]
        call linux.sys_close

        // Reap child synchronously (prevent zombies)
    .wait_lp:
        mov edi, r14d
        lea rsi, [rsp + frame.wstatus]
        xor edx, edx
        xor ecx, ecx
        call linux.sys_wait4
        cmp rax, -abi.EINTR
        je .wait_lp

        // Verify exit status == 0
        cmp dword [rsp + frame.wstatus], 0
        jne .ret_zero

        // Trim trailing whitespace / CR / LF
    .trim:
        test r15d, r15d
        jz .ret_zero
        movzx eax, byte [r12 + r15 - 1]
        cmp al, 10
        je .trim_dec
        cmp al, 13
        je .trim_dec
        cmp al, ' '
        je .trim_dec
        jmp .trim_ok
    .trim_dec:
        sub r15d, 1
        jmp .trim
    .trim_ok:
        mov byte [r12 + r15], 0
        mov eax, r15d
        jmp .done

        // ---- Child ----
    .in_child:
        // Redirect stdout to pipe write end
        mov edi, [rsp + frame.pipefd + 4]
        mov esi, abi.STDOUT
        call linux.sys_dup2
        // Silence stderr -> /dev/null
        mov edi, abi.AT_FDCWD
        lea rsi, [str_dev_null]
        mov edx, abi.O_WRONLY
        xor ecx, ecx
        call linux.sys_openat
        test rax, rax
        js .child_close_pipe
        mov edi, eax
        cmp edi, abi.STDERR
        je .child_close_pipe
        mov esi, abi.STDERR
        call linux.sys_dup2
        call linux.sys_close
    .child_close_pipe:
        mov edi, [rsp + frame.pipefd + 0]
        call linux.sys_close
        mov edi, [rsp + frame.pipefd + 4]
        call linux.sys_close

        // Build argv = ["fc-match", "-f", "%{file}\n", pattern, NULL]
        lea rax, [str_fcmatch_arg0]
        mov [rsp + frame.argv + 0], rax
        lea rax, [str_fcmatch_arg1]
        mov [rsp + frame.argv + 8], rax
        lea rax, [str_fcmatch_arg2]
        mov [rsp + frame.argv + 16], rax
        mov [rsp + frame.argv + 24], rbx
        mov qword [rsp + frame.argv + 32], 0

        // Try standard Linux paths for fc-match
        lea rdi, [str_fcmatch_usr]
        lea rsi, [rsp + frame.argv]
        mov rdx, rbp
        call linux.sys_execve

        lea rdi, [str_fcmatch_bin]
        lea rsi, [rsp + frame.argv]
        mov rdx, rbp
        call linux.sys_execve

        lea rdi, [str_fcmatch_local]
        lea rsi, [rsp + frame.argv]
        mov rdx, rbp
        call linux.sys_execve

        lea rdi, [str_fcmatch_nix]
        lea rsi, [rsp + frame.argv]
        mov rdx, rbp
        call linux.sys_execve

        mov edi, 127
        call linux.sys_exit_group

    .fail_pipe:
        mov edi, [rsp + frame.pipefd + 0]
        call linux.sys_close
        mov edi, [rsp + frame.pipefd + 4]
        call linux.sys_close
    .ret_zero:
        mov byte [r12], 0
        xor eax, eax
    .done:
    end
    ret

// ----------------------------------------------------------------------------
// _sf_parse_fc_xml(rdi=xml_buf, rsi=xml_len, rdx=out_fam, ecx=cap) -> eax=1 if found else 0
// Scans Fontconfig XML for a monospace alias/match rule and extracts the preferred family.
// Handles both:
//   <test name="family"><string>monospace</string></test> ... <edit ...><string>FAM</string>
//   <alias><family>monospace</family><prefer><family>FAM</family>
// ----------------------------------------------------------------------------
_sf_parse_fc_xml:
    frame save rbx, rbp, r12, r13, r14, r15, locals(tag_pos: u64), align 16
        mov rbx, rdi                    // xml_buf
        mov r12, rsi                    // xml_len
        mov r13, rdx                    // out_fam
        mov r14d, ecx                   // cap
        xor r15d, r15d                  // search pos

    .scan_lp:
        cmp r15, r12
        jae .not_found

        // Find next occurrence of "monospace"
        lea rdi, [rbx + r15]
        mov rsi, r12
        sub rsi, r15
        lea rdx, [str_monospace]
        call _sf_find_substr
        test rax, rax
        js .not_found

        add r15, rax
        add r15, 9                      // advance past "monospace"

        // Window of up to 512 bytes after "monospace"
        mov rbp, r12
        sub rbp, r15
        cmp rbp, 512
        jbe .win_ok
        mov ebp, 512
    .win_ok:
        // Case A: <prefer> ... <family>FAM</family>
        lea rdi, [rbx + r15]
        mov rsi, rbp
        lea rdx, [str_tag_prefer]
        call _sf_find_substr
        test rax, rax
        js .try_edit

        lea r8, [r15 + rax + 8]         // after "<prefer>"
        mov [rsp + frame.tag_pos], r8
        mov r9, r12
        sub r9, r8
        cmp r9, 256
        jbe .pref_w_ok
        mov r9d, 256
    .pref_w_ok:
        lea rdi, [rbx + r8]
        mov rsi, r9
        lea rdx, [str_tag_family]
        call _sf_find_substr
        test rax, rax
        js .try_edit
        mov r8, [rsp + frame.tag_pos]
        lea r8, [r8 + rax + 8]          // start of family text
        jmp .extract_until_lt

    .try_edit:
        // Case B: <edit ... <string>FAM</string>
        lea rdi, [rbx + r15]
        mov rsi, rbp
        lea rdx, [str_tag_edit]
        call _sf_find_substr
        test rax, rax
        js .scan_lp

        lea r8, [r15 + rax + 5]
        mov [rsp + frame.tag_pos], r8
        mov r9, r12
        sub r9, r8
        cmp r9, 256
        jbe .edit_w_ok
        mov r9d, 256
    .edit_w_ok:
        lea rdi, [rbx + r8]
        mov rsi, r9
        lea rdx, [str_tag_string]
        call _sf_find_substr
        test rax, rax
        js .scan_lp
        mov r8, [rsp + frame.tag_pos]
        lea r8, [r8 + rax + 8]          // start of string text

    .extract_until_lt:
        // Skip leading whitespace
    .skip_ws:
        cmp r8, r12
        jae .scan_lp
        movzx eax, byte [rbx + r8]
        cmp al, ' '
        je .ws_inc
        cmp al, 9
        je .ws_inc
        cmp al, 10
        je .ws_inc
        cmp al, 13
        je .ws_inc
        jmp .copy_fam
    .ws_inc:
        add r8, 1
        jmp .skip_ws

    .copy_fam:
        xor ecx, ecx
        lea edx, [r14d - 1]
    .cf_lp:
        cmp r8, r12
        jae .cf_end
        cmp ecx, edx
        jae .cf_end
        mov al, byte [rbx + r8]
        cmp al, '<'
        je .cf_end
        cmp al, 10
        je .cf_end
        cmp al, 13
        je .cf_end
        mov byte [r13 + rcx], al
        add r8, 1
        add ecx, 1
        jmp .cf_lp

    .cf_end:
        // Trim trailing spaces
    .cf_trim:
        test ecx, ecx
        jz .scan_lp
        cmp byte [r13 + rcx - 1], ' '
        jne .cf_nul
        sub ecx, 1
        jmp .cf_trim
    .cf_nul:
        mov byte [r13 + rcx], 0

        // Reject if extracted family is literally "monospace"
        mov rdi, r13
        lea rsi, [str_monospace]
        call linux.cstr_eq
        test eax, eax
        jnz .scan_lp

        mov eax, 1
        jmp .done

    .not_found:
        xor eax, eax
    .done:
    end
    ret

// ----------------------------------------------------------------------------
// _sf_read_fc_file(rdi=path_cstr, rsi=xml_buf_16k, rdx=out_fam, ecx=cap) -> eax=1 if found
// ----------------------------------------------------------------------------
_sf_read_fc_file:
    frame save rbx, r12, r13, r14, align 16
        mov r12, rsi                    // xml_buf
        mov r13, rdx                    // out_fam
        mov r14d, ecx                   // cap

        mov rsi, rdi
        mov edi, abi.AT_FDCWD
        mov edx, abi.O_RDONLY | abi.O_CLOEXEC
        xor ecx, ecx
        call linux.sys_openat
        test rax, rax
        js .ret_zero
        mov ebx, eax                    // fd

        mov edi, ebx
        mov rsi, r12
        mov edx, SF_XML_CAP - 1
        call linux.sys_read
        mov r8, rax                     // nread

        mov edi, ebx
        call linux.sys_close

        test r8, r8
        jle .ret_zero
        mov byte [r12 + r8], 0

        mov rdi, r12
        mov rsi, r8
        mov rdx, r13
        mov ecx, r14d
        call _sf_parse_fc_xml
        jmp .done

    .ret_zero:
        xor eax, eax
    .done:
    end
    ret

// ----------------------------------------------------------------------------
// _sf_extract_kde_fixed(rdi=envp, rsi=work, rdx=out_fam, ecx=cap) -> eax=1 if found
// Reads $HOME/.config/kdeglobals for `fixed=<FamilyName>,...`.
// ----------------------------------------------------------------------------
_sf_extract_kde_fixed:
    frame save rbx, r12, r13, r14, align 16
        mov rbx, rsi                    // SysFontWork*
        mov r12, rdx                    // out_fam
        mov r13d, ecx                   // cap

        lea rsi, [str_env_home]
        call linux.env_lookup
        test rax, rax
        jz .ret_zero

        lea rdi, [rbx + SysFontWork.tmp_path]
        mov rsi, rax
        lea rdx, [str_kdeglobals_rel]
        mov ecx, SF_PATH_CAP
        call _sf_join_path
        test eax, eax
        jz .ret_zero

        mov edi, abi.AT_FDCWD
        lea rsi, [rbx + SysFontWork.tmp_path]
        mov edx, abi.O_RDONLY | abi.O_CLOEXEC
        xor ecx, ecx
        call linux.sys_openat
        test rax, rax
        js .ret_zero
        mov r14d, eax                   // fd

        mov edi, r14d
        lea rsi, [rbx + SysFontWork.xml_buf]
        mov edx, SF_XML_CAP - 1
        call linux.sys_read
        mov r8, rax

        mov edi, r14d
        call linux.sys_close

        test r8, r8
        jle .ret_zero
        mov byte [rbx + SysFontWork.xml_buf + r8], 0

        lea rdi, [rbx + SysFontWork.xml_buf]
        mov rsi, r8
        lea rdx, [str_kde_fixed]
        call _sf_find_substr
        test rax, rax
        js .ret_zero

        // Copy family after "\nfixed=" until ',' or '\n' or '\r'
        lea r9, [rbx + SysFontWork.xml_buf + rax + 7]
        xor ecx, ecx
        lea edx, [r13d - 1]
    .cp_lp:
        cmp ecx, edx
        jae .cp_end
        mov al, byte [r9 + rcx]
        test al, al
        jz .cp_end
        cmp al, ','
        je .cp_end
        cmp al, 10
        je .cp_end
        cmp al, 13
        je .cp_end
        mov byte [r12 + rcx], al
        add ecx, 1
        jmp .cp_lp
    .cp_end:
        mov byte [r12 + rcx], 0
        test ecx, ecx
        jz .ret_zero
        mov eax, 1
        jmp .done

    .ret_zero:
        xor eax, eax
    .done:
    end
    ret

// ----------------------------------------------------------------------------
// _sf_discover_family(rdi=SysFontWork*, rsi=envp) -> eax=1 if work.family populated else 0
// Checks kdeglobals, ~/.config/fontconfig/fonts.conf, /etc/fonts/local.conf,
// and /etc/fonts/conf.d/*.conf (picking the lexicographically lowest matching prefix).
// ----------------------------------------------------------------------------
_sf_discover_family:
    frame save rbx, rbp, r12, r13, r14, r15, align 16
        mov rbx, rdi                    // SysFontWork*
        mov rbp, rsi                    // envp
        mov byte [rbx + SysFontWork.family], 0

        // 1. KDE Plasma fixed font (~/.config/kdeglobals)
        mov rdi, rbp
        mov rsi, rbx
        lea rdx, [rbx + SysFontWork.family]
        mov ecx, SF_FAM_CAP
        call _sf_extract_kde_fixed
        test eax, eax
        jnz .found

        // 2. User Fontconfig (~/.config/fontconfig/fonts.conf)
        mov rdi, rbp
        lea rsi, [str_env_home]
        call linux.env_lookup
        test rax, rax
        jz .chk_local_conf

        lea rdi, [rbx + SysFontWork.tmp_path]
        mov rsi, rax
        lea rdx, [str_user_fc_rel]
        mov ecx, SF_PATH_CAP
        call _sf_join_path
        test eax, eax
        jz .chk_local_conf

        lea rdi, [rbx + SysFontWork.tmp_path]
        lea rsi, [rbx + SysFontWork.xml_buf]
        lea rdx, [rbx + SysFontWork.family]
        mov ecx, SF_FAM_CAP
        call _sf_read_fc_file
        test eax, eax
        jnz .found

    .chk_local_conf:
        // 3. /etc/fonts/local.conf
        lea rdi, [str_etc_local_conf]
        lea rsi, [rbx + SysFontWork.xml_buf]
        lea rdx, [rbx + SysFontWork.family]
        mov ecx, SF_FAM_CAP
        call _sf_read_fc_file
        test eax, eax
        jnz .found

        // 4. Scan /etc/fonts/conf.d/*.conf picking lowest-sorted matching .conf filename
        mov byte [rbx + SysFontWork.best_conf], 0
        mov edi, abi.AT_FDCWD
        lea rsi, [str_etc_confd]
        mov edx, abi.O_RDONLY | abi.O_DIRECTORY | abi.O_CLOEXEC
        xor ecx, ecx
        call linux.sys_openat
        test rax, rax
        js .not_found
        mov r12d, eax                   // dir_fd

    .gd_lp:
        mov edi, r12d
        lea rsi, [rbx + SysFontWork.dent_buf]
        mov edx, SF_DIRENT_CAP
        call linux.sys_getdents64
        test rax, rax
        jle .gd_done
        mov r13, rax                    // nbytes
        xor r14d, r14d                  // pos

    .ent_lp:
        cmp r14, r13
        jae .gd_lp
        lea r15, [rbx + SysFontWork.dent_buf + r14]
        movzx eax, word [r15 + 16]      // d_reclen
        test eax, eax
        jz .gd_done
        add r14, rax

        lea r8, [r15 + 19]              // d_name
        cmp byte [r8], '.'
        je .ent_lp

        // If we already have a best_conf, skip any filename >= best_conf lexicographically!
        cmp byte [rbx + SysFontWork.best_conf], 0
        je .try_conf
        // Lexicographical compare r8 vs best_conf
        xor ecx, ecx
    .lex_lp:
        movzx eax, byte [r8 + rcx]
        movzx edx, byte [rbx + SysFontWork.best_conf + rcx]
        cmp eax, edx
        jb .try_conf                    // r8 < best_conf -> higher priority!
        ja .ent_lp                      // r8 > best_conf -> lower priority, skip!
        test eax, eax
        jz .ent_lp
        add ecx, 1
        jmp .lex_lp

    .try_conf:
        lea rdi, [rbx + SysFontWork.tmp_path]
        lea rsi, [str_etc_confd]
        mov rdx, r8
        mov ecx, SF_PATH_CAP
        call _sf_join_path
        test eax, eax
        jz .ent_lp

        lea rdi, [rbx + SysFontWork.tmp_path]
        lea rsi, [rbx + SysFontWork.xml_buf]
        lea rdx, [rbx + SysFontWork.cand_fam]
        mov ecx, SF_FAM_CAP
        call _sf_read_fc_file
        test eax, eax
        jz .ent_lp

        // Found a higher-priority monospace config! Record best_conf & family.
        lea rdi, [rbx + SysFontWork.best_conf]
        lea rsi, [r15 + 19]
        mov edx, SF_PATH_CAP
        call _sf_copy_cstr

        lea rdi, [rbx + SysFontWork.family]
        lea rsi, [rbx + SysFontWork.cand_fam]
        mov edx, SF_FAM_CAP
        call _sf_copy_cstr
        jmp .ent_lp

    .gd_done:
        mov edi, r12d
        call linux.sys_close
        cmp byte [rbx + SysFontWork.family], 0
        jne .found

    .not_found:
        xor eax, eax
        jmp .done
    .found:
        mov eax, 1
    .done:
    end
    ret

// ----------------------------------------------------------------------------
// _sf_scan_dir_for_family(rdi=SysFontWork*, rsi=root_dir_cstr, rdx=family_cstr) -> eax=1 if reg found
// Iteratively scans root_dir (up to depth 4) via SYS_GETDENTS64 for .ttf/.ttc
// files matching family_cstr, filling work.reg_path and optional work.bold_path.
// ----------------------------------------------------------------------------
_sf_scan_dir_for_family:
    frame save rbx, rbp, r12, r13, r14, r15, locals(sp_cnt: u32, cur_depth: u32, dir_fd: i32, dent_len: u32, dent_pos: u32, cur_dir: u64), align 16
        mov rbx, rdi                    // SysFontWork*
        mov rbp, rdx                    // family_cstr

        // Push root_dir at stack[0], depth = 0
        lea rdi, [rbx + SysFontWork.dir_stack]
        mov edx, SF_PATH_CAP
        call _sf_copy_cstr
        test eax, eax
        jz .done_chk
        mov byte [rbx + SysFontWork.dir_depth + 0], 0
        mov dword [rsp + frame.sp_cnt], 1

    .stack_lp:
        mov eax, [rsp + frame.sp_cnt]
        test eax, eax
        jz .done_chk
        sub eax, 1
        mov [rsp + frame.sp_cnt], eax

        movzx ecx, byte [rbx + SysFontWork.dir_depth + rax]
        mov [rsp + frame.cur_depth], ecx

        imul rax, rax, SF_PATH_CAP
        lea r12, [rbx + SysFontWork.dir_stack + rax]
        mov [rsp + frame.cur_dir], r12

        // Open directory
        mov edi, abi.AT_FDCWD
        mov rsi, r12
        mov edx, abi.O_RDONLY | abi.O_DIRECTORY | abi.O_CLOEXEC
        xor ecx, ecx
        call linux.sys_openat
        test rax, rax
        js .stack_lp
        mov [rsp + frame.dir_fd], eax

    .rd_dir:
        mov edi, [rsp + frame.dir_fd]
        lea rsi, [rbx + SysFontWork.dent_buf]
        mov edx, SF_DIRENT_CAP
        call linux.sys_getdents64
        test rax, rax
        jle .close_dir
        mov [rsp + frame.dent_len], eax
        mov dword [rsp + frame.dent_pos], 0

    .ent_lp:
        mov eax, [rsp + frame.dent_pos]
        cmp eax, [rsp + frame.dent_len]
        jae .rd_dir

        lea r13, [rbx + SysFontWork.dent_buf + rax]
        movzx ecx, word [r13 + 16]      // d_reclen
        test ecx, ecx
        jz .close_dir
        add eax, ecx
        mov [rsp + frame.dent_pos], eax

        lea r14, [r13 + 19]             // d_name
        cmp byte [r14], '.'
        je .ent_lp

        movzx r15d, byte [r13 + 18]     // d_type

        // Check if .ttf / .ttc file
        mov rdi, r14
        call _sf_has_ttf_ext
        test eax, eax
        jnz .check_font_file

        // Otherwise if directory (or symlink/unknown) and depth < 4, push subdir
        cmp dword [rsp + frame.cur_depth], 4
        jae .ent_lp
        cmp r15d, abi.DT_DIR
        je .push_sub
        test r15d, r15d                 // abi.DT_UNKNOWN == 0
        jz .push_sub
        cmp r15d, abi.DT_LNK
        jne .ent_lp

    .push_sub:
        mov eax, [rsp + frame.sp_cnt]
        cmp eax, SF_STACK_DIRS
        jae .ent_lp
        mov ecx, eax
        imul rcx, rcx, SF_PATH_CAP
        lea rdi, [rbx + SysFontWork.dir_stack + rcx]
        mov rsi, [rsp + frame.cur_dir]
        mov rdx, r14
        mov ecx, SF_PATH_CAP
        call _sf_join_path
        test eax, eax
        jz .ent_lp
        mov eax, [rsp + frame.sp_cnt]
        mov ecx, [rsp + frame.cur_depth]
        add ecx, 1
        mov byte [rbx + SysFontWork.dir_depth + rax], cl
        add eax, 1
        mov [rsp + frame.sp_cnt], eax
        jmp .ent_lp

    .check_font_file:
        // Must match requested family name
        mov rdi, r14
        mov rsi, rbp
        call _sf_norm_contains
        test eax, eax
        jz .ent_lp

        // Reject Italic / Oblique faces
        mov rdi, r14
        lea rsi, [str_italic]
        call _sf_norm_contains
        test eax, eax
        jnz .ent_lp
        mov rdi, r14
        lea rsi, [str_oblique]
        call _sf_norm_contains
        test eax, eax
        jnz .ent_lp

        // Check if Bold
        mov rdi, r14
        lea rsi, [str_bold]
        call _sf_norm_contains
        test eax, eax
        jnz .is_bold

        // Regular candidate: prefer non-Light/non-Thin over Light/Thin
        mov rdi, r14
        lea rsi, [str_light]
        call _sf_norm_contains
        mov r15d, eax
        test r15d, r15d
        jnz .reg_decide
        mov rdi, r14
        lea rsi, [str_thin]
        call _sf_norm_contains
        mov r15d, eax

    .reg_decide:
        cmp dword [rbx + SysFontWork.has_reg], 0
        je .store_reg
        // Already have a regular: only replace if old was light/thin and new is NOT
        cmp dword [rbx + SysFontWork.reg_is_lt], 0
        je .ent_lp
        test r15d, r15d
        jnz .ent_lp

    .store_reg:
        lea rdi, [rbx + SysFontWork.reg_path]
        mov rsi, [rsp + frame.cur_dir]
        mov rdx, r14
        mov ecx, SF_PATH_CAP
        call _sf_join_path
        test eax, eax
        jz .ent_lp
        mov dword [rbx + SysFontWork.has_reg], 1
        mov [rbx + SysFontWork.reg_is_lt], r15d
        jmp .ent_lp

    .is_bold:
        cmp dword [rbx + SysFontWork.has_bold], 0
        jne .ent_lp
        lea rdi, [rbx + SysFontWork.bold_path]
        mov rsi, [rsp + frame.cur_dir]
        mov rdx, r14
        mov ecx, SF_PATH_CAP
        call _sf_join_path
        test eax, eax
        jz .ent_lp
        mov dword [rbx + SysFontWork.has_bold], 1
        jmp .ent_lp

    .close_dir:
        mov edi, [rsp + frame.dir_fd]
        call linux.sys_close
        jmp .stack_lp

    .done_chk:
        mov eax, [rbx + SysFontWork.has_reg]
    end
    ret

// ----------------------------------------------------------------------------
// _sf_find_in_std_dirs(rdi=SysFontWork*, rsi=envp, rdx=family_cstr) -> eax=1 if reg_path found
// Searches ~/.local/share/fonts, ~/.fonts, /usr/local/share/fonts, /usr/share/fonts.
// ----------------------------------------------------------------------------
_sf_find_in_std_dirs:
    frame save rbx, rbp, r12, r13, align 16
        mov rbx, rdi                    // SysFontWork*
        mov rbp, rsi                    // envp
        mov r12, rdx                    // family_cstr

        mov dword [rbx + SysFontWork.has_reg], 0
        mov dword [rbx + SysFontWork.has_bold], 0
        mov dword [rbx + SysFontWork.reg_is_lt], 0
        mov byte [rbx + SysFontWork.reg_path], 0
        mov byte [rbx + SysFontWork.bold_path], 0

        // Check $HOME/.local/share/fonts and $HOME/.fonts
        mov rdi, rbp
        lea rsi, [str_env_home]
        call linux.env_lookup
        mov r13, rax
        test r13, r13
        jz .std_sys

        lea rdi, [rbx + SysFontWork.tmp_path]
        mov rsi, r13
        lea rdx, [str_home_fonts1]
        mov ecx, SF_PATH_CAP
        call _sf_join_path
        test eax, eax
        jz .try_home2
        mov rdi, rbx
        lea rsi, [rbx + SysFontWork.tmp_path]
        mov rdx, r12
        call _sf_scan_dir_for_family
        test eax, eax
        jnz .found

    .try_home2:
        lea rdi, [rbx + SysFontWork.tmp_path]
        mov rsi, r13
        lea rdx, [str_home_fonts2]
        mov ecx, SF_PATH_CAP
        call _sf_join_path
        test eax, eax
        jz .std_sys
        mov rdi, rbx
        lea rsi, [rbx + SysFontWork.tmp_path]
        mov rdx, r12
        call _sf_scan_dir_for_family
        test eax, eax
        jnz .found

    .std_sys:
        mov rdi, rbx
        lea rsi, [str_usr_local_fonts]
        mov rdx, r12
        call _sf_scan_dir_for_family
        test eax, eax
        jnz .found

        mov rdi, rbx
        lea rsi, [str_usr_share_fonts]
        mov rdx, r12
        call _sf_scan_dir_for_family
        test eax, eax
        jnz .found

        xor eax, eax
        jmp .done
    .found:
        mov eax, 1
    .done:
    end
    ret

// ----------------------------------------------------------------------------
// sysfont_discover_and_load(rdi=abi.FontAtlas*, rsi=envp, rdx=opt_font_cstr_or_null) -> eax=0 ok, -1 fallback
// ----------------------------------------------------------------------------
sysfont_discover_and_load:
    frame save rbx, rbp, r12, r13, r14, r15, align 16
        mov r12, rdi                    // FontAtlas*
        mov r13, rsi                    // envp
        mov r14, rdx                    // opt_font_cstr

        test r12, r12
        jz .ret_err
        mov dword [r12 + abi.FontAtlas.loaded], 0

        // 1. Handle explicit --font override
        test r14, r14
        jz .auto_discover
        cmp byte [r14], 0
        je .auto_discover

        mov rdi, r14
        lea rsi, [str_builtin]
        call linux.cstr_eq
        test eax, eax
        jnz .ret_err                    // explicitly requested embedded JetBrains Mono

        mov rdi, r14
        xor esi, esi
        mov rdx, r12
        call ttf.ttf_load_font_pair
        jmp .done

    .auto_discover:
        // Allocate temporary SysFontWork via mmap_anon
        mov edi, SysFontWork.SIZE
        call linux.sys_mmap_anon
        test rax, rax
        js .ret_err
        mov rbx, rax                    // SysFontWork*

        // 2. Try fc-match (exact Fontconfig resolution)
        lea rdi, [str_monospace]
        mov rsi, r13
        lea rdx, [rbx + SysFontWork.reg_path]
        mov ecx, SF_PATH_CAP
        call _sf_run_fcmatch
        test eax, eax
        jz .try_native_fc

        lea rdi, [str_monospace_bold]
        mov rsi, r13
        lea rdx, [rbx + SysFontWork.bold_path]
        mov ecx, SF_PATH_CAP
        call _sf_run_fcmatch

        lea rdi, [rbx + SysFontWork.reg_path]
        lea rsi, [rbx + SysFontWork.bold_path]
        mov rdx, r12
        call ttf.ttf_load_font_pair
        test eax, eax
        jz .ok_free

    .try_native_fc:
        // 3. Pure-syscall Linux Fontconfig/KDE config discovery
        mov rdi, rbx
        mov rsi, r13
        call _sf_discover_family
        test eax, eax
        jz .try_fallbacks

        mov rdi, rbx
        mov rsi, r13
        lea rdx, [rbx + SysFontWork.family]
        call _sf_find_in_std_dirs
        test eax, eax
        jz .try_fallbacks

        lea rdi, [rbx + SysFontWork.reg_path]
        lea rsi, [rbx + SysFontWork.bold_path]
        mov rdx, r12
        call ttf.ttf_load_font_pair
        test eax, eax
        jz .ok_free

    .try_fallbacks:
        // 4. Scan standard font dirs for common Linux monospace families
        xor r15d, r15d
    .fb_lp:
        lea rax, [sf_fallback_families]
        mov rbp, [rax + r15 * 8]
        test rbp, rbp
        jz .fail_free

        mov rdi, rbx
        mov rsi, r13
        mov rdx, rbp
        call _sf_find_in_std_dirs
        test eax, eax
        jz .fb_next

        lea rdi, [rbx + SysFontWork.reg_path]
        lea rsi, [rbx + SysFontWork.bold_path]
        mov rdx, r12
        call ttf.ttf_load_font_pair
        test eax, eax
        jz .ok_free

    .fb_next:
        add r15, 1
        jmp .fb_lp

    .ok_free:
        mov rdi, rbx
        mov esi, SysFontWork.SIZE
        call linux.sys_munmap
        xor eax, eax
        jmp .done

    .fail_free:
        mov rdi, rbx
        mov esi, SysFontWork.SIZE
        call linux.sys_munmap
    .ret_err:
        mov eax, -1
    .done:
    end
    ret

// ============================================================================
// Read-Only Strings & Priority Fallback Table (in region text)
// ============================================================================

align 8
str_builtin:         byte "builtin", 0
str_dev_null:        byte "/dev/null", 0
str_fcmatch_arg0:    byte "fc-match", 0
str_fcmatch_arg1:    byte "-f", 0
str_fcmatch_arg2:    byte "%{file}\n", 0
str_fcmatch_usr:     byte "/usr/bin/fc-match", 0
str_fcmatch_bin:     byte "/bin/fc-match", 0
str_fcmatch_local:   byte "/usr/local/bin/fc-match", 0
str_fcmatch_nix:     byte "/run/current-system/sw/bin/fc-match", 0
str_monospace:       byte "monospace", 0
str_monospace_bold:  byte "monospace:bold", 0
str_tag_prefer:      byte "<prefer>", 0
str_tag_family:      byte "<family>", 0
str_tag_edit:        byte "<edit", 0
str_tag_string:      byte "<string>", 0
str_env_home:        byte "HOME=", 0
str_kdeglobals_rel:  byte ".config/kdeglobals", 0
str_kde_fixed:       byte 10, "fixed=", 0
str_user_fc_rel:     byte ".config/fontconfig/fonts.conf", 0
str_etc_local_conf:  byte "/etc/fonts/local.conf", 0
str_etc_confd:       byte "/etc/fonts/conf.d", 0
str_home_fonts1:     byte ".local/share/fonts", 0
str_home_fonts2:     byte ".fonts", 0
str_usr_local_fonts: byte "/usr/local/share/fonts", 0
str_usr_share_fonts: byte "/usr/share/fonts", 0
str_italic:          byte "italic", 0
str_oblique:         byte "oblique", 0
str_bold:            byte "bold", 0
str_light:           byte "light", 0
str_thin:            byte "thin", 0

str_fb_0:            byte "NotoSansMono", 0
str_fb_1:            byte "DejaVuSansMono", 0
str_fb_2:            byte "LiberationMono", 0
str_fb_3:            byte "UbuntuMono", 0
str_fb_4:            byte "RedHatMono", 0
str_fb_5:            byte "JetBrainsMono", 0
str_fb_6:            byte "Hack", 0
str_fb_7:            byte "FiraCode", 0
str_fb_8:            byte "Inconsolata", 0
str_fb_9:            byte "Cousine", 0
str_fb_10:           byte "SourceCodePro", 0
str_fb_11:           byte "Mono", 0

align 8
sf_fallback_families:
    qword str_fb_0, str_fb_1, str_fb_2, str_fb_3, str_fb_4, str_fb_5
    qword str_fb_6, str_fb_7, str_fb_8, str_fb_9, str_fb_10, str_fb_11
    qword 0

end
