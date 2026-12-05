// src/sysfont.asm — Layer 3: Zero-Dependency Linux System Monospace Font Discovery
// Dependencies: Layer 0 (abi.asm), Layer 1 (linux.asm), Layer 2 (ttf.asm)
// Discovers and loads the system's default monospace font into abi.FontAtlas:
//   1. Explicit --font <path> (or "builtin" to keep embedded JetBrains Mono)
//   2. fc-match -f %{file}\n monospace / monospace:bold (exact Fontconfig match)
//   3. Pure-syscall fallback: parses ~/.config/kdeglobals, ~/.config/fontconfig/fonts.conf,
//      /etc/fonts/local.conf, /etc/fonts/conf.d/*.conf (by numeric prefix) and scans
//      standard Linux font directories via SYS_GETDENTS64.
//   4. Graceful fallback to embedded JetBrains Mono (atlas.loaded == 0).
// Zero libc, zero libfontconfig, zero writable globals. Dual-arch portable (aapcs64 + sysv_x64).

if_arch x86
    bits 64
end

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
// Machine-Checkable Portable Contracts (14 routines)
// ============================================================================

contract _sf_tolower
    inputs    abi.arg0
    outputs   abi.ret0
    clobbers  flags
    stack_max 0
    stack_net 0
end

contract _sf_copy_cstr
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.arg2, abi.arg3, abi.t0, flags
    stack_max 0
    stack_net 0
end

contract _sf_join_path
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3
    outputs   abi.ret0
    clobbers  abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 0
    stack_net 0
end

contract _sf_norm_contains
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, flags
    stack_max 0
    stack_net 0
end

contract _sf_has_ttf_ext
    inputs    abi.arg0
    outputs   abi.ret0
    clobbers  abi.arg1, abi.arg2, flags
    stack_max 0
    stack_net 0
end

contract _sf_find_substr
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.arg1, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 0
    stack_net 0
end

contract _sf_run_fcmatch
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 256
    stack_net 0
end

contract _sf_parse_fc_xml
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 256
    stack_net 0
end

contract _sf_read_fc_file
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 384
    stack_net 0
end

contract _sf_extract_kde_fixed
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 256
    stack_net 0
end

contract _sf_discover_family
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 512
    stack_net 0
end

contract _sf_scan_dir_for_family
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 256
    stack_net 0
end

contract _sf_find_in_std_dirs
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 384
    stack_net 0
end

contract sysfont_discover_and_load
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.ret1, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 1408
    stack_net 0
end

contract sysfont_enumerate
    inputs    abi.arg0, abi.arg1
    outputs   none
    clobbers  abi.ret0, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 512
    stack_net 0
end

contract sysfont_load_entry
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.ret1, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 1408
    stack_net 0
end

contract sysfont_load_custom
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.ret1, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 1408
    stack_net 0
end

// ============================================================================
// Implementation (pure RX region text, align=16)
// ============================================================================

region text, align=16

// _sf_tolower(arg0=ch) -> ret0=lowercase ch
_sf_tolower:
    do
        let ch_in @ abi.arg0, res @ abi.ret0
        res:32 = ch_in:32
        if res:32 >=u 'A' then
            if res:32 <=u 'Z' then
                res:32 += 32
            end
        end
        ret
    end

// _sf_copy_cstr(arg0=dst, arg1=src, arg2=cap) -> ret0=written_len (excluding NUL)
_sf_copy_cstr:
    do
        let dst @ abi.arg0, src @ abi.arg1, cap @ abi.arg2
        let idx @ abi.arg3, byte_v @ abi.t0, res @ abi.ret0
        if cap == 0 then
            res = 0
            ret
        end
        cap -= 1
        idx = 0
        while idx <u cap do
            byte_v:32 = mem8[src + idx]
            if byte_v:32 == 0 then
                break
            end
            mem8[dst + idx] = byte_v:32
            idx += 1
        end
        byte_v:32 = 0
        mem8[dst + idx] = byte_v:32
        res = idx
        ret
    end

// _sf_join_path(arg0=dst, arg1=dir, arg2=name, arg3=cap) -> ret0=total_len (0 if overflow)
_sf_join_path:
    do
        let dst @ abi.arg0, dir @ abi.arg1, name @ abi.arg2, cap @ abi.arg3
        let idx @ abi.arg4, byte_v @ abi.arg5, ni @ abi.t0, tmp @ abi.t1
        let res @ abi.ret0
        if cap <u 2 then
            byte_v:32 = 0
            mem8[dst] = byte_v:32
            res = 0
            ret
        end
        cap -= 1
        idx = 0
        byte_v:32 = mem8[dir + idx]
        while byte_v:32 ~= 0 do
            if idx >=u cap then
                byte_v:32 = 0
                mem8[dst] = byte_v:32
                res = 0
                ret
            end
            mem8[dst + idx] = byte_v:32
            idx += 1
            byte_v:32 = mem8[dir + idx]
        end
        if idx ~= 0 then
            tmp = idx
            tmp -= 1
            byte_v:32 = mem8[dst + tmp]
            if byte_v:32 ~= '/' then
                if idx >=u cap then
                    byte_v:32 = 0
                    mem8[dst] = byte_v:32
                    res = 0
                    ret
                end
                byte_v:32 = '/'
                mem8[dst + idx] = byte_v:32
                idx += 1
            end
        end
        ni = 0
        byte_v:32 = mem8[name + ni]
        while byte_v:32 ~= 0 do
            if idx >=u cap then
                byte_v:32 = 0
                mem8[dst] = byte_v:32
                res = 0
                ret
            end
            mem8[dst + idx] = byte_v:32
            idx += 1
            ni += 1
            byte_v:32 = mem8[name + ni]
        end
        byte_v:32 = 0
        mem8[dst + idx] = byte_v:32
        res = idx
        ret
    end

// _sf_norm_contains(arg0=haystack_cstr, arg1=needle_cstr) -> ret0=1 if normalized needle in haystack else 0
// Case-insensitive match ignoring spaces, '-', '_' in both strings.
_sf_norm_contains:
    do
        let hay @ abi.arg0, ndl @ abi.arg1
        let h_start @ abi.arg2, hi @ abi.arg3, ni @ abi.arg4
        let hc @ abi.arg5, nc @ abi.t0
        let res @ abi.ret0
        h_start = 0
    .outer:
        hc:32 = mem8[hay + h_start]
        if hc:32 == 0 then
            res:32 = 0
            ret
        end
        if hc:32 == ' ' then
            goto .outer_next
        end
        if hc:32 == '-' then
            goto .outer_next
        end
        if hc:32 == '_' then
            goto .outer_next
        end

        hi = h_start
        ni = 0
    .inner:
    .skip_n:
        nc:32 = mem8[ndl + ni]
        if nc:32 == 0 then
            res:32 = 1
            ret
        end
        if nc:32 == ' ' then
            ni += 1
            goto .skip_n
        end
        if nc:32 == '-' then
            ni += 1
            goto .skip_n
        end
        if nc:32 == '_' then
            ni += 1
            goto .skip_n
        end

    .skip_h:
        hc:32 = mem8[hay + hi]
        if hc:32 == 0 then
            res:32 = 0
            ret
        end
        if hc:32 == ' ' then
            hi += 1
            goto .skip_h
        end
        if hc:32 == '-' then
            hi += 1
            goto .skip_h
        end
        if hc:32 == '_' then
            hi += 1
            goto .skip_h
        end

        if nc:32 >=u 'A' then
            if nc:32 <=u 'Z' then
                nc:32 += 32
            end
        end
        if hc:32 >=u 'A' then
            if hc:32 <=u 'Z' then
                hc:32 += 32
            end
        end
        if nc:32 ~= hc:32 then
            goto .outer_next
        end
        hi += 1
        ni += 1
        goto .inner

    .outer_next:
        h_start += 1
        goto .outer
    end

// _sf_has_ttf_ext(arg0=name_cstr) -> ret0=1 if ends with .ttf or .ttc (case-insensitive)
_sf_has_ttf_ext:
    do
        let name @ abi.arg0, len @ abi.arg1, ch_v @ abi.arg2
        let res @ abi.ret0
        len = 0
        ch_v:32 = mem8[name + len]
        while ch_v:32 ~= 0 do
            len += 1
            ch_v:32 = mem8[name + len]
        end
        if len <u 5 then
            res:32 = 0
            ret
        end
        len -= 4
        ch_v:32 = mem8[name + len]
        if ch_v:32 ~= '.' then
            res:32 = 0
            ret
        end
        len += 1
        ch_v:32 = mem8[name + len]
        ch_v:32 |= 0x20
        if ch_v:32 ~= 't' then
            res:32 = 0
            ret
        end
        len += 1
        ch_v:32 = mem8[name + len]
        ch_v:32 |= 0x20
        if ch_v:32 ~= 't' then
            res:32 = 0
            ret
        end
        len += 1
        ch_v:32 = mem8[name + len]
        ch_v:32 |= 0x20
        if ch_v:32 == 'f' then
            res:32 = 1
            ret
        end
        if ch_v:32 == 'c' then
            res:32 = 1
            ret
        end
        res:32 = 0
        ret
    end

// _sf_find_substr(arg0=buf, arg1=buf_len, arg2=needle_cstr) -> ret0=offset or -1
_sf_find_substr:
    do
        let buf @ abi.arg0, buf_len @ abi.arg1, ndl @ abi.arg2
        let nlen @ abi.arg3, i @ abi.arg4, j @ abi.arg5
        let c1 @ abi.t0, c2 @ abi.t1
        let res @ abi.ret0

        nlen = 0
        c1:32 = mem8[ndl + nlen]
        while c1:32 ~= 0 do
            nlen += 1
            c1:32 = mem8[ndl + nlen]
        end
        if nlen == 0 then
            res = 0
            ret
        end
        if buf_len <u nlen then
            res = -1
            ret
        end
        buf_len -= nlen                         // max_start = buf_len - needle_len
        i = 0
        while i <=u buf_len do
            j = 0
            while j <u nlen do
                c1 = i
                c1 += j
                c1:32 = mem8[buf + c1]
                c2:32 = mem8[ndl + j]
                if c1:32 ~= c2:32 then
                    break
                end
                j += 1
            end
            if j >=u nlen then
                res = i
                ret
            end
            i += 1
        end
        res = -1
        ret
    end

// ----------------------------------------------------------------------------
// _sf_run_fcmatch(arg0=pattern_cstr, arg1=envp, arg2=out_path, arg3=cap) -> ret0=len (0 if unavailable)
// Runs `fc-match -f %{file}\n <pattern>` via pipe2 + fork + execve + wait4.
// ----------------------------------------------------------------------------
_sf_run_fcmatch:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let r0 @ abi.ret0, t0 @ abi.t0, t1 @ abi.t1
        let s_pat @ abi.s0, s_envp @ abi.s1, s_out @ abi.s2
        let s_cap @ abi.s3, s_pid @ abi.s4, s_tot @ abi.s5

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, locals(pipefd: i32[2], wstatus: i32, argv: u64[5]), align 16
            s_pat = a0
            s_envp = a1
            s_out = a2
            s_cap:32 = a3:32

            if s_out == 0 then
                r0:32 = 0
                goto .done
            end
            if s_cap:32 <u 2 then
                goto .ret_zero
            end
            t0:32 = 0
            mem8[s_out] = t0:32

            // pipe2(&pipefd, O_CLOEXEC)
            addr_stack @a0, frame.pipefd
            movi @a1, abi.O_CLOEXEC
            invoke linux.sys_pipe2
            if r0 <s 0 then
                goto .ret_zero
            end

            invoke linux.sys_fork_raw
            if r0 <s 0 then
                goto .fail_pipe
            end
            if r0 == 0 then
                goto .in_child
            end

            // ---- Parent ----
            s_pid:32 = r0:32
            a0:32 = mem32[stack + frame.pipefd + 4]
            invoke linux.sys_close              // close write end

            s_tot:32 = 0
        .rd_lp:
            t0:32 = s_cap:32
            t0:32 -= 1
            if s_tot:32 >=u t0:32 then
                goto .rd_done
            end
            a0:32 = mem32[stack + frame.pipefd]
            a1 = s_out
            a1 += s_tot
            a2:32 = t0:32
            a2:32 -= s_tot:32
            invoke linux.sys_read
            if r0 >s 0 then
                s_tot:32 += r0:32
                goto .rd_lp
            end
            t1 = -abi.EINTR
            if r0 == t1 then
                goto .rd_lp
            end

        .rd_done:
            a0:32 = mem32[stack + frame.pipefd]
            invoke linux.sys_close

            // Reap child synchronously (prevent zombies)
        .wait_lp:
            a0:32 = s_pid:32
            addr_stack @a1, frame.wstatus
            a2 = 0
            a3 = 0
            invoke linux.sys_wait4
            t1 = -abi.EINTR
            if r0 == t1 then
                goto .wait_lp
            end

            // Verify exit status == 0
            t0:32 = mem32[stack + frame.wstatus]
            if t0:32 ~= 0 then
                goto .ret_zero
            end

            // Trim trailing whitespace / CR / LF
        .trim:
            if s_tot:32 == 0 then
                goto .ret_zero
            end
            t0:32 = s_tot:32
            t0:32 -= 1
            r0:32 = mem8[s_out + t0]
            if r0:32 == 10 then
                s_tot:32 -= 1
                goto .trim
            end
            if r0:32 == 13 then
                s_tot:32 -= 1
                goto .trim
            end
            if r0:32 == ' ' then
                s_tot:32 -= 1
                goto .trim
            end
            t0:32 = 0
            mem8[s_out + s_tot] = t0:32
            r0:32 = s_tot:32
            goto .done

            // ---- Child ----
        .in_child:
            // Redirect stdout to pipe write end
            a0:32 = mem32[stack + frame.pipefd + 4]
            a1:32 = abi.STDOUT
            invoke linux.sys_dup2

            // Silence stderr -> /dev/null
            a0 = abi.AT_FDCWD
            addr.near @a1, str_dev_null
            a2:32 = abi.O_WRONLY
            a3:32 = 0
            invoke linux.sys_openat
            if r0 >=s 0 then
                s_pid:32 = r0:32
                if s_pid:32 ~= abi.STDERR then
                    a0:32 = s_pid:32
                    a1:32 = abi.STDERR
                    invoke linux.sys_dup2
                    a0:32 = s_pid:32
                    invoke linux.sys_close
                end
            end

            a0:32 = mem32[stack + frame.pipefd]
            invoke linux.sys_close
            a0:32 = mem32[stack + frame.pipefd + 4]
            invoke linux.sys_close

            // Build argv = ["fc-match", "-f", "%{file}\n", pattern, NULL]
            addr.near @r0, str_fcmatch_arg0
            mem64[stack + frame.argv] = r0
            addr.near @r0, str_fcmatch_arg1
            mem64[stack + frame.argv + 8] = r0
            addr.near @r0, str_fcmatch_arg2
            mem64[stack + frame.argv + 16] = r0
            mem64[stack + frame.argv + 24] = s_pat
            r0 = 0
            mem64[stack + frame.argv + 32] = r0

            // Try standard Linux paths for fc-match
            addr.near @a0, str_fcmatch_usr
            addr_stack @a1, frame.argv
            a2 = s_envp
            invoke linux.sys_execve

            addr.near @a0, str_fcmatch_bin
            addr_stack @a1, frame.argv
            a2 = s_envp
            invoke linux.sys_execve

            addr.near @a0, str_fcmatch_local
            addr_stack @a1, frame.argv
            a2 = s_envp
            invoke linux.sys_execve

            addr.near @a0, str_fcmatch_nix
            addr_stack @a1, frame.argv
            a2 = s_envp
            invoke linux.sys_execve

            a0:32 = 127
            invoke linux.sys_exit_group

        .fail_pipe:
            a0:32 = mem32[stack + frame.pipefd]
            invoke linux.sys_close
            a0:32 = mem32[stack + frame.pipefd + 4]
            invoke linux.sys_close
        .ret_zero:
            t0:32 = 0
            mem8[s_out] = t0:32
            r0:32 = 0
        .done:
        end
        ret
    end

// ----------------------------------------------------------------------------
// _sf_parse_fc_xml(arg0=xml_buf, arg1=xml_len, arg2=out_fam, arg3=cap) -> ret0=1 if found else 0
// Scans Fontconfig XML for a monospace alias/match rule and extracts the preferred family.
// Handles both:
//   <test name="family"><string>monospace</string></test> ... <edit ...><string>FAM</string>
//   <alias><family>monospace</family><prefer><family>FAM</family>
// ----------------------------------------------------------------------------
_sf_parse_fc_xml:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let a4 @ abi.arg4, a5 @ abi.arg5, r0 @ abi.ret0
        let t0 @ abi.t0
        let s_buf @ abi.s0, s_win @ abi.s1, s_len @ abi.s2
        let s_out @ abi.s3, s_cap @ abi.s4, s_pos @ abi.s5

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, locals(tag_pos: u64), align 16
            s_buf = a0
            s_len = a1
            s_out = a2
            s_cap:32 = a3:32
            s_pos = 0

        .scan_lp:
            if s_pos >=u s_len then
                goto .not_found
            end

            // Find next occurrence of "monospace"
            a0 = s_buf
            a0 += s_pos
            a1 = s_len
            a1 -= s_pos
            addr.near @a2, str_monospace
            invoke _sf_find_substr
            if r0 <s 0 then
                goto .not_found
            end

            s_pos += r0
            s_pos += 9                          // advance past "monospace"

            // Window of up to 512 bytes after "monospace"
            s_win = s_len
            s_win -= s_pos
            if s_win >u 512 then
                s_win = 512
            end

            // Case A: <prefer> ... <family>FAM</family>
            a0 = s_buf
            a0 += s_pos
            a1 = s_win
            addr.near @a2, str_tag_prefer
            invoke _sf_find_substr
            if r0 <s 0 then
                goto .try_edit
            end

            a4 = s_pos
            a4 += r0
            a4 += 8                             // after "<prefer>"
            mem64[stack + frame.tag_pos] = a4
            a5 = s_len
            a5 -= a4
            if a5 >u 256 then
                a5 = 256
            end
            a0 = s_buf
            a0 += a4
            a1 = a5
            addr.near @a2, str_tag_family
            invoke _sf_find_substr
            if r0 <s 0 then
                goto .try_edit
            end
            a4 = mem64[stack + frame.tag_pos]
            a4 += r0
            a4 += 8                             // start of family text
            goto .extract_until_lt

        .try_edit:
            // Case B: <edit ... <string>FAM</string>
            a0 = s_buf
            a0 += s_pos
            a1 = s_win
            addr.near @a2, str_tag_edit
            invoke _sf_find_substr
            if r0 <s 0 then
                goto .scan_lp
            end

            a4 = s_pos
            a4 += r0
            a4 += 5
            mem64[stack + frame.tag_pos] = a4
            a5 = s_len
            a5 -= a4
            if a5 >u 256 then
                a5 = 256
            end
            a0 = s_buf
            a0 += a4
            a1 = a5
            addr.near @a2, str_tag_string
            invoke _sf_find_substr
            if r0 <s 0 then
                goto .scan_lp
            end
            a4 = mem64[stack + frame.tag_pos]
            a4 += r0
            a4 += 8                             // start of string text

        .extract_until_lt:
            // Skip leading whitespace
        .skip_ws:
            if a4 >=u s_len then
                goto .scan_lp
            end
            r0:32 = mem8[s_buf + a4]
            if r0:32 == ' ' then
                a4 += 1
                goto .skip_ws
            end
            if r0:32 == 9 then
                a4 += 1
                goto .skip_ws
            end
            if r0:32 == 10 then
                a4 += 1
                goto .skip_ws
            end
            if r0:32 == 13 then
                a4 += 1
                goto .skip_ws
            end

            a3:32 = 0
            a2:32 = s_cap:32
            a2:32 -= 1
        .cf_lp:
            if a4 >=u s_len then
                goto .cf_end
            end
            if a3:32 >=u a2:32 then
                goto .cf_end
            end
            r0:32 = mem8[s_buf + a4]
            if r0:32 == '<' then
                goto .cf_end
            end
            if r0:32 == 10 then
                goto .cf_end
            end
            if r0:32 == 13 then
                goto .cf_end
            end
            mem8[s_out + a3] = r0:32
            a4 += 1
            a3:32 += 1
            goto .cf_lp

        .cf_end:
            // Trim trailing spaces
        .cf_trim:
            if a3:32 == 0 then
                goto .scan_lp
            end
            t0:32 = a3:32
            t0:32 -= 1
            r0:32 = mem8[s_out + t0]
            if r0:32 == ' ' then
                a3:32 -= 1
                goto .cf_trim
            end
            t0:32 = 0
            mem8[s_out + a3] = t0:32

            // Reject if extracted family is literally "monospace"
            a0 = s_out
            addr.near @a1, str_monospace
            invoke linux.cstr_eq
            if r0:32 ~= 0 then
                goto .scan_lp
            end

            r0:32 = 1
            goto .done

        .not_found:
            r0:32 = 0
        .done:
        end
        ret
    end

// ----------------------------------------------------------------------------
// _sf_read_fc_file(arg0=path_cstr, arg1=xml_buf_16k, arg2=out_fam, arg3=cap) -> ret0=1 if found
// ----------------------------------------------------------------------------
_sf_read_fc_file:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let r0 @ abi.ret0, t0 @ abi.t0
        let s_fd @ abi.s0, s_xml @ abi.s1, s_out @ abi.s2
        let s_cap @ abi.s3, s_nread @ abi.s4

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, align 16
            s_xml = a1
            s_out = a2
            s_cap:32 = a3:32

            a1 = a0
            a0 = abi.AT_FDCWD
            movi @a2, abi.O_RDONLY | abi.O_CLOEXEC
            a3:32 = 0
            invoke linux.sys_openat
            if r0 <s 0 then
                r0:32 = 0
                goto .done
            end
            s_fd:32 = r0:32

            a0:32 = s_fd:32
            a1 = s_xml
            a2:32 = SF_XML_CAP - 1
            invoke linux.sys_read
            s_nread = r0

            a0:32 = s_fd:32
            invoke linux.sys_close

            if s_nread <=s 0 then
                r0:32 = 0
                goto .done
            end
            t0:32 = 0
            mem8[s_xml + s_nread] = t0:32

            a0 = s_xml
            a1 = s_nread
            a2 = s_out
            a3:32 = s_cap:32
            invoke _sf_parse_fc_xml

        .done:
        end
        ret
    end

// ----------------------------------------------------------------------------
// _sf_extract_kde_fixed(arg0=envp, arg1=work, arg2=out_fam, arg3=cap) -> ret0=1 if found
// Reads $HOME/.config/kdeglobals for `fixed=<FamilyName>,...`.
// ----------------------------------------------------------------------------
_sf_extract_kde_fixed:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let a4 @ abi.arg4, r0 @ abi.ret0, t0 @ abi.t0
        let s_work @ abi.s0, s_out @ abi.s1, s_cap @ abi.s2
        let s_fd @ abi.s3, s_nread @ abi.s4

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, align 16
            s_work = a1
            s_out = a2
            s_cap:32 = a3:32

            addr.near @a1, str_env_home
            invoke linux.env_lookup
            if r0 == 0 then
                goto .ret_zero
            end

            a1 = r0
            a0 = s_work
            a0 += SysFontWork.tmp_path
            addr.near @a2, str_kdeglobals_rel
            a3:32 = SF_PATH_CAP
            invoke _sf_join_path
            if r0:32 == 0 then
                goto .ret_zero
            end

            a0 = abi.AT_FDCWD
            a1 = s_work
            a1 += SysFontWork.tmp_path
            movi @a2, abi.O_RDONLY | abi.O_CLOEXEC
            a3:32 = 0
            invoke linux.sys_openat
            if r0 <s 0 then
                goto .ret_zero
            end
            s_fd:32 = r0:32

            a0:32 = s_fd:32
            a1 = s_work
            a1 += SysFontWork.xml_buf
            a2:32 = SF_XML_CAP - 1
            invoke linux.sys_read
            s_nread = r0

            a0:32 = s_fd:32
            invoke linux.sys_close

            if s_nread <=s 0 then
                goto .ret_zero
            end
            a0 = s_work
            a0 += SysFontWork.xml_buf
            t0:32 = 0
            mem8[a0 + s_nread] = t0:32

            a1 = s_nread
            addr.near @a2, str_kde_fixed
            invoke _sf_find_substr
            if r0 <s 0 then
                goto .ret_zero
            end

            // Copy family after "\nfixed=" until ',' or '\n' or '\r'
            a4 = s_work
            a4 += SysFontWork.xml_buf
            a4 += r0
            a4 += 7
            a3:32 = 0
            a2:32 = s_cap:32
            a2:32 -= 1
            while a3:32 <u a2:32 do
                r0:32 = mem8[a4 + a3]
                if r0:32 == 0 then
                    break
                end
                if r0:32 == ',' then
                    break
                end
                if r0:32 == 10 then
                    break
                end
                if r0:32 == 13 then
                    break
                end
                mem8[s_out + a3] = r0:32
                a3:32 += 1
            end
            t0:32 = 0
            mem8[s_out + a3] = t0:32
            if a3:32 == 0 then
                goto .ret_zero
            end
            r0:32 = 1
            goto .done

        .ret_zero:
            r0:32 = 0
        .done:
        end
        ret
    end

// ----------------------------------------------------------------------------
// _sf_discover_family(arg0=SysFontWork*, arg1=envp) -> ret0=1 if work.family populated else 0
// Checks kdeglobals, ~/.config/fontconfig/fonts.conf, /etc/fonts/local.conf,
// and /etc/fonts/conf.d/*.conf (picking the lexicographically lowest matching prefix).
// ----------------------------------------------------------------------------
_sf_discover_family:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let a4 @ abi.arg4, a5 @ abi.arg5, r0 @ abi.ret0
        let t0 @ abi.t0
        let s_work @ abi.s0, s_envp @ abi.s1, s_dfd @ abi.s2
        let s_nbytes @ abi.s3, s_pos @ abi.s4, s_ent @ abi.s5

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, align 16
            s_work = a0
            s_envp = a1
            t0:32 = 0
            mem8[s_work + SysFontWork.family] = t0:32

            // 1. KDE Plasma fixed font (~/.config/kdeglobals)
            a0 = s_envp
            a1 = s_work
            a2 = s_work
            a2 += SysFontWork.family
            a3:32 = SF_FAM_CAP
            invoke _sf_extract_kde_fixed
            if r0:32 ~= 0 then
                goto .found
            end

            // 2. User Fontconfig (~/.config/fontconfig/fonts.conf)
            a0 = s_envp
            addr.near @a1, str_env_home
            invoke linux.env_lookup
            if r0 ~= 0 then
                a1 = r0
                a0 = s_work
                a0 += SysFontWork.tmp_path
                addr.near @a2, str_user_fc_rel
                a3:32 = SF_PATH_CAP
                invoke _sf_join_path
                if r0:32 ~= 0 then
                    a0 = s_work
                    a0 += SysFontWork.tmp_path
                    a1 = s_work
                    a1 += SysFontWork.xml_buf
                    a2 = s_work
                    a2 += SysFontWork.family
                    a3:32 = SF_FAM_CAP
                    invoke _sf_read_fc_file
                    if r0:32 ~= 0 then
                        goto .found
                    end
                end
            end

            // 3. /etc/fonts/local.conf
            addr.near @a0, str_etc_local_conf
            a1 = s_work
            a1 += SysFontWork.xml_buf
            a2 = s_work
            a2 += SysFontWork.family
            a3:32 = SF_FAM_CAP
            invoke _sf_read_fc_file
            if r0:32 ~= 0 then
                goto .found
            end

            // 4. Scan /etc/fonts/conf.d/*.conf picking lowest-sorted matching .conf filename
            t0:32 = 0
            mem8[s_work + SysFontWork.best_conf] = t0:32
            a0 = abi.AT_FDCWD
            addr.near @a1, str_etc_confd
            movi @a2, abi.O_RDONLY | abi.O_DIRECTORY | abi.O_CLOEXEC
            a3:32 = 0
            invoke linux.sys_openat
            if r0 <s 0 then
                goto .not_found
            end
            s_dfd:32 = r0:32

        .gd_lp:
            a0:32 = s_dfd:32
            movi @a1, SysFontWork.dent_buf
            a1 += s_work
            a2:32 = SF_DIRENT_CAP
            invoke linux.sys_getdents64
            if r0 <=s 0 then
                goto .gd_done
            end
            s_nbytes = r0
            s_pos = 0

        .ent_lp:
            if s_pos >=u s_nbytes then
                goto .gd_lp
            end
            movi @s_ent, SysFontWork.dent_buf
            s_ent += s_work
            s_ent += s_pos
            r0:32 = mem16[s_ent + 16]           // d_reclen
            if r0:32 == 0 then
                goto .gd_done
            end
            s_pos += r0

            a4 = s_ent
            a4 += 19                            // d_name
            r0:32 = mem8[a4]
            if r0:32 == '.' then
                goto .ent_lp
            end

            // If we already have a best_conf, skip any filename >= best_conf lexicographically
            r0:32 = mem8[s_work + SysFontWork.best_conf]
            if r0:32 ~= 0 then
                a5 = s_work
                a5 += SysFontWork.best_conf
                a3 = 0
            .lex_lp:
                r0:32 = mem8[a4 + a3]
                t0:32 = mem8[a5 + a3]
                if r0:32 <u t0:32 then
                    goto .try_conf              // d_name < best_conf -> higher priority
                end
                if r0:32 >u t0:32 then
                    goto .ent_lp                // d_name > best_conf -> lower priority
                end
                if r0:32 == 0 then
                    goto .ent_lp
                end
                a3 += 1
                goto .lex_lp
            end

        .try_conf:
            a0 = s_work
            a0 += SysFontWork.tmp_path
            addr.near @a1, str_etc_confd
            a2 = a4
            a3:32 = SF_PATH_CAP
            invoke _sf_join_path
            if r0:32 == 0 then
                goto .ent_lp
            end

            a0 = s_work
            a0 += SysFontWork.tmp_path
            a1 = s_work
            a1 += SysFontWork.xml_buf
            a2 = s_work
            a2 += SysFontWork.cand_fam
            a3:32 = SF_FAM_CAP
            invoke _sf_read_fc_file
            if r0:32 == 0 then
                goto .ent_lp
            end

            // Found a higher-priority monospace config! Record best_conf & family.
            a0 = s_work
            a0 += SysFontWork.best_conf
            a1 = s_ent
            a1 += 19
            a2:32 = SF_PATH_CAP
            invoke _sf_copy_cstr

            a0 = s_work
            a0 += SysFontWork.family
            a1 = s_work
            a1 += SysFontWork.cand_fam
            a2:32 = SF_FAM_CAP
            invoke _sf_copy_cstr
            goto .ent_lp

        .gd_done:
            a0:32 = s_dfd:32
            invoke linux.sys_close
            r0:32 = mem8[s_work + SysFontWork.family]
            if r0:32 ~= 0 then
                goto .found
            end

        .not_found:
            r0:32 = 0
            goto .done
        .found:
            r0:32 = 1
        .done:
        end
        ret
    end

// ----------------------------------------------------------------------------
// _sf_scan_dir_for_family(arg0=SysFontWork*, arg1=root_dir_cstr, arg2=family_cstr) -> ret0=1 if reg found
// Iteratively scans root_dir (up to depth 4) via SYS_GETDENTS64 for .ttf/.ttc
// files matching family_cstr, filling work.reg_path and optional work.bold_path.
// ----------------------------------------------------------------------------
_sf_scan_dir_for_family:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let r0 @ abi.ret0, t0 @ abi.t0, t1 @ abi.t1
        let s_work @ abi.s0, s_fam @ abi.s1, s_cur @ abi.s2
        let s_ent @ abi.s3, s_name @ abi.s4, s_aux @ abi.s5

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, locals(sp_cnt: u32, cur_depth: u32, dir_fd: i32, dent_len: u32, dent_pos: u32, cur_dir: u64), align 16
            s_work = a0
            s_fam = a2

            // Push root_dir at stack[0], depth = 0
            movi @a0, SysFontWork.dir_stack
            a0 += s_work
            a2:32 = SF_PATH_CAP
            invoke _sf_copy_cstr
            if r0:32 == 0 then
                goto .done_chk
            end
            movi @t0, SysFontWork.dir_depth
            t1:32 = 0
            mem8[s_work + t0] = t1:32
            t1:32 = 1
            mem32[stack + frame.sp_cnt] = t1:32

        .stack_lp:
            r0:32 = mem32[stack + frame.sp_cnt]
            if r0:32 == 0 then
                goto .done_chk
            end
            r0:32 -= 1
            mem32[stack + frame.sp_cnt] = r0:32

            movi @t0, SysFontWork.dir_depth
            t0 += s_work
            t1:32 = mem8[t0 + r0]
            mem32[stack + frame.cur_depth] = t1:32

            r0 <<= 9                            // * SF_PATH_CAP (512)
            movi @s_cur, SysFontWork.dir_stack
            s_cur += s_work
            s_cur += r0
            mem64[stack + frame.cur_dir] = s_cur

            // Open directory
            a0 = abi.AT_FDCWD
            a1 = s_cur
            movi @a2, abi.O_RDONLY | abi.O_DIRECTORY | abi.O_CLOEXEC
            a3:32 = 0
            invoke linux.sys_openat
            if r0 <s 0 then
                goto .stack_lp
            end
            mem32[stack + frame.dir_fd] = r0:32

        .rd_dir:
            a0:32 = mem32[stack + frame.dir_fd]
            movi @a1, SysFontWork.dent_buf
            a1 += s_work
            a2:32 = SF_DIRENT_CAP
            invoke linux.sys_getdents64
            if r0 <=s 0 then
                goto .close_dir
            end
            mem32[stack + frame.dent_len] = r0:32
            t0:32 = 0
            mem32[stack + frame.dent_pos] = t0:32

        .ent_lp:
            r0:32 = mem32[stack + frame.dent_pos]
            t0:32 = mem32[stack + frame.dent_len]
            if r0:32 >=u t0:32 then
                goto .rd_dir
            end

            movi @s_ent, SysFontWork.dent_buf
            s_ent += s_work
            s_ent += r0
            t1:32 = mem16[s_ent + 16]           // d_reclen
            if t1:32 == 0 then
                goto .close_dir
            end
            r0:32 += t1:32
            mem32[stack + frame.dent_pos] = r0:32

            s_name = s_ent
            s_name += 19                        // d_name
            r0:32 = mem8[s_name]
            if r0:32 == '.' then
                goto .ent_lp
            end

            s_aux:32 = mem8[s_ent + 18]         // d_type

            // Check if .ttf / .ttc file
            a0 = s_name
            invoke _sf_has_ttf_ext
            if r0:32 ~= 0 then
                goto .check_font_file
            end

            // Otherwise if directory (or symlink/unknown) and depth < 4, push subdir
            t0:32 = mem32[stack + frame.cur_depth]
            if t0:32 >=u 4 then
                goto .ent_lp
            end
            if s_aux:32 == abi.DT_DIR then
                goto .push_sub
            end
            if s_aux:32 == abi.DT_UNKNOWN then
                goto .push_sub
            end
            if s_aux:32 ~= abi.DT_LNK then
                goto .ent_lp
            end

        .push_sub:
            t0:32 = mem32[stack + frame.sp_cnt]
            if t0:32 >=u SF_STACK_DIRS then
                goto .ent_lp
            end
            t0 <<= 9                            // * SF_PATH_CAP (512)
            movi @a0, SysFontWork.dir_stack
            a0 += s_work
            a0 += t0
            a1 = mem64[stack + frame.cur_dir]
            a2 = s_name
            a3:32 = SF_PATH_CAP
            invoke _sf_join_path
            if r0:32 == 0 then
                goto .ent_lp
            end
            r0:32 = mem32[stack + frame.sp_cnt]
            t1:32 = mem32[stack + frame.cur_depth]
            t1:32 += 1
            movi @t0, SysFontWork.dir_depth
            t0 += s_work
            mem8[t0 + r0] = t1:32
            r0:32 += 1
            mem32[stack + frame.sp_cnt] = r0:32
            goto .ent_lp

        .check_font_file:
            // Must match requested family name
            a0 = s_name
            a1 = s_fam
            invoke _sf_norm_contains
            if r0:32 == 0 then
                goto .ent_lp
            end

            // Reject Italic / Oblique faces
            a0 = s_name
            addr.near @a1, str_italic
            invoke _sf_norm_contains
            if r0:32 ~= 0 then
                goto .ent_lp
            end
            a0 = s_name
            addr.near @a1, str_oblique
            invoke _sf_norm_contains
            if r0:32 ~= 0 then
                goto .ent_lp
            end

            // Check if Bold
            a0 = s_name
            addr.near @a1, str_bold
            invoke _sf_norm_contains
            if r0:32 ~= 0 then
                goto .is_bold
            end

            // Regular candidate: prefer non-Light/non-Thin over Light/Thin
            a0 = s_name
            addr.near @a1, str_light
            invoke _sf_norm_contains
            s_aux:32 = r0:32
            if s_aux:32 == 0 then
                a0 = s_name
                addr.near @a1, str_thin
                invoke _sf_norm_contains
                s_aux:32 = r0:32
            end

            movi @t0, SysFontWork.has_reg
            r0:32 = mem32[s_work + t0]
            if r0:32 ~= 0 then
                // Already have a regular: only replace if old was light/thin and new is NOT
                movi @t0, SysFontWork.reg_is_lt
                r0:32 = mem32[s_work + t0]
                if r0:32 == 0 then
                    goto .ent_lp
                end
                if s_aux:32 ~= 0 then
                    goto .ent_lp
                end
            end

            a0 = s_work                         // SysFontWork.reg_path == 0
            a1 = mem64[stack + frame.cur_dir]
            a2 = s_name
            a3:32 = SF_PATH_CAP
            invoke _sf_join_path
            if r0:32 == 0 then
                goto .ent_lp
            end
            movi @t0, SysFontWork.has_reg
            t1:32 = 1
            mem32[s_work + t0] = t1:32
            movi @t0, SysFontWork.reg_is_lt
            mem32[s_work + t0] = s_aux:32
            goto .ent_lp

        .is_bold:
            movi @t0, SysFontWork.has_bold
            r0:32 = mem32[s_work + t0]
            if r0:32 ~= 0 then
                goto .ent_lp
            end
            a0 = s_work
            a0 += SysFontWork.bold_path
            a1 = mem64[stack + frame.cur_dir]
            a2 = s_name
            a3:32 = SF_PATH_CAP
            invoke _sf_join_path
            if r0:32 == 0 then
                goto .ent_lp
            end
            movi @t0, SysFontWork.has_bold
            t1:32 = 1
            mem32[s_work + t0] = t1:32
            goto .ent_lp

        .close_dir:
            a0:32 = mem32[stack + frame.dir_fd]
            invoke linux.sys_close
            goto .stack_lp

        .done_chk:
            movi @t0, SysFontWork.has_reg
            r0:32 = mem32[s_work + t0]
        end
        ret
    end

// ----------------------------------------------------------------------------
// _sf_find_in_std_dirs(arg0=SysFontWork*, arg1=envp, arg2=family_cstr) -> ret0=1 if reg_path found
// Searches ~/.local/share/fonts, ~/.fonts, /usr/local/share/fonts, /usr/share/fonts.
// ----------------------------------------------------------------------------
_sf_find_in_std_dirs:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let r0 @ abi.ret0, t0 @ abi.t0, t1 @ abi.t1
        let s_work @ abi.s0, s_envp @ abi.s1, s_fam @ abi.s2, s_home @ abi.s3

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, align 16
            s_work = a0
            s_envp = a1
            s_fam = a2

            t1:32 = 0
            movi @t0, SysFontWork.has_reg
            mem32[s_work + t0] = t1:32
            movi @t0, SysFontWork.has_bold
            mem32[s_work + t0] = t1:32
            movi @t0, SysFontWork.reg_is_lt
            mem32[s_work + t0] = t1:32
            mem8[s_work + SysFontWork.reg_path] = t1:32
            mem8[s_work + SysFontWork.bold_path] = t1:32

            // Check $HOME/.local/share/fonts and $HOME/.fonts
            a0 = s_envp
            addr.near @a1, str_env_home
            invoke linux.env_lookup
            s_home = r0
            if s_home ~= 0 then
                a0 = s_work
                a0 += SysFontWork.tmp_path
                a1 = s_home
                addr.near @a2, str_home_fonts1
                a3:32 = SF_PATH_CAP
                invoke _sf_join_path
                if r0:32 ~= 0 then
                    a0 = s_work
                    a1 = s_work
                    a1 += SysFontWork.tmp_path
                    a2 = s_fam
                    invoke _sf_scan_dir_for_family
                    if r0:32 ~= 0 then
                        goto .found
                    end
                end

                a0 = s_work
                a0 += SysFontWork.tmp_path
                a1 = s_home
                addr.near @a2, str_home_fonts2
                a3:32 = SF_PATH_CAP
                invoke _sf_join_path
                if r0:32 ~= 0 then
                    a0 = s_work
                    a1 = s_work
                    a1 += SysFontWork.tmp_path
                    a2 = s_fam
                    invoke _sf_scan_dir_for_family
                    if r0:32 ~= 0 then
                        goto .found
                    end
                end
            end

            a0 = s_work
            addr.near @a1, str_usr_local_fonts
            a2 = s_fam
            invoke _sf_scan_dir_for_family
            if r0:32 ~= 0 then
                goto .found
            end

            a0 = s_work
            addr.near @a1, str_usr_share_fonts
            a2 = s_fam
            invoke _sf_scan_dir_for_family
            if r0:32 ~= 0 then
                goto .found
            end

            r0:32 = 0
            goto .done
        .found:
            r0:32 = 1
        .done:
        end
        ret
    end

// ----------------------------------------------------------------------------
// sysfont_discover_and_load(arg0=abi.FontAtlas*, arg1=envp, arg2=opt_font_cstr_or_null) -> ret0=0 ok, -1 fallback
// ----------------------------------------------------------------------------
sysfont_discover_and_load:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let r0 @ abi.ret0, t0 @ abi.t0, t1 @ abi.t1
        let s_work @ abi.s0, s_fb @ abi.s1, s_atlas @ abi.s2
        let s_envp @ abi.s3, s_opt @ abi.s4, s_idx @ abi.s5

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, align 16
            s_atlas = a0
            s_envp = a1
            s_opt = a2

            if s_atlas == 0 then
                goto .ret_err
            end
            movi @t0, abi.FontAtlas.loaded
            t1:32 = 0
            mem32[s_atlas + t0] = t1:32

            // 1. Handle explicit --font override
            if s_opt ~= 0 then
                r0:32 = mem8[s_opt]
                if r0:32 ~= 0 then
                    a0 = s_opt
                    addr.near @a1, str_builtin
                    invoke linux.cstr_eq
                    if r0:32 ~= 0 then
                        goto .ret_err           // explicitly requested embedded JetBrains Mono
                    end

                    a0 = s_opt
                    a1 = 0
                    a2 = s_atlas
                    invoke ttf.ttf_load_font_pair
                    goto .done
                end
            end

            // Allocate temporary SysFontWork via mmap_anon
            movi @a0, SysFontWork.SIZE
            invoke linux.sys_mmap_anon
            if r0 <s 0 then
                goto .ret_err
            end
            s_work = r0

            // 2. Try fc-match (exact Fontconfig resolution)
            addr.near @a0, str_monospace
            a1 = s_envp
            a2 = s_work                         // SysFontWork.reg_path == 0
            a3:32 = SF_PATH_CAP
            invoke _sf_run_fcmatch
            if r0:32 ~= 0 then
                addr.near @a0, str_monospace_bold
                a1 = s_envp
                a2 = s_work
                a2 += SysFontWork.bold_path
                a3:32 = SF_PATH_CAP
                invoke _sf_run_fcmatch

                a0 = s_work                     // SysFontWork.reg_path == 0
                a1 = s_work
                a1 += SysFontWork.bold_path
                a2 = s_atlas
                invoke ttf.ttf_load_font_pair
                if r0:32 == 0 then
                    goto .ok_free
                end
            end

            // 3. Pure-syscall Linux Fontconfig/KDE config discovery
            a0 = s_work
            a1 = s_envp
            invoke _sf_discover_family
            if r0:32 ~= 0 then
                a0 = s_work
                a1 = s_envp
                a2 = s_work
                a2 += SysFontWork.family
                invoke _sf_find_in_std_dirs
                if r0:32 ~= 0 then
                    a0 = s_work                 // SysFontWork.reg_path == 0
                    a1 = s_work
                    a1 += SysFontWork.bold_path
                    a2 = s_atlas
                    invoke ttf.ttf_load_font_pair
                    if r0:32 == 0 then
                        goto .ok_free
                    end
                end
            end

            // 4. Scan standard font dirs for common Linux monospace families
            s_idx = 0
        .fb_lp:
            addr.near @t0, sf_fallback_families
            s_fb = mem64[t0 + s_idx * 8]
            if s_fb == 0 then
                goto .fail_free
            end

            a0 = s_work
            a1 = s_envp
            a2 = s_fb
            invoke _sf_find_in_std_dirs
            if r0:32 ~= 0 then
                a0 = s_work                     // SysFontWork.reg_path == 0
                a1 = s_work
                a1 += SysFontWork.bold_path
                a2 = s_atlas
                invoke ttf.ttf_load_font_pair
                if r0:32 == 0 then
                    goto .ok_free
                end
            end

            s_idx += 1
            goto .fb_lp

        .ok_free:
            a0 = s_work
            movi @a1, SysFontWork.SIZE
            invoke linux.sys_munmap
            r0:32 = 0
            goto .done

        .fail_free:
            a0 = s_work
            movi @a1, SysFontWork.SIZE
            invoke linux.sys_munmap
        .ret_err:
            r0 = -1
        .done:
        end
        ret
    end

// ============================================================================
// sysfont_enumerate(arg0=abi.FontCatalog*, arg1=envp)
// Scans standard Linux font directories for up to 7 monospace families + Built-in fallback.
// ============================================================================
sysfont_enumerate:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let r0 @ abi.ret0, t0 @ abi.t0, t1 @ abi.t1
        let s_cat @ abi.s0, s_envp @ abi.s1, s_work @ abi.s2
        let s_idx @ abi.s3, s_fb @ abi.s4, s_ent @ abi.s5

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, align 16
            s_cat = a0
            s_envp = a1
            if s_cat == 0 then
                goto .done
            end
            t0:32 = 0
            mem32[s_cat + abi.FontCatalog.count] = t0:32
            mem32[s_cat + abi.FontCatalog.selected] = t0:32
            mem32[s_cat + abi.FontCatalog.scroll_off] = t0:32

            movi @a0, SysFontWork.SIZE
            invoke linux.sys_mmap_anon
            if r0 <s 0 then
                goto .add_builtin
            end
            s_work = r0

            s_idx = 0
        .enum_lp:
            t0:32 = mem32[s_cat + abi.FontCatalog.count]
            if t0:32 >=u abi.FONT_CATALOG_MAX - 1 then
                goto .free_work
            end
            addr.near @t1, sf_fallback_families
            s_fb = mem64[t1 + s_idx * 8]
            if s_fb == 0 then
                goto .free_work
            end

            a0 = s_work
            a1 = s_envp
            a2 = s_fb
            invoke _sf_find_in_std_dirs
            if r0:32 ~= 0 then
                // Append discovered entry to FontCatalog
                t0:32 = mem32[s_cat + abi.FontCatalog.count]
                t1:32 = abi.FontEntry.SIZE
                t0:32 *= t1:32
                s_ent = s_cat
                s_ent += abi.FontCatalog.items
                s_ent += t0

                a0 = s_ent                      // name[32]
                a1 = s_fb
                a2:32 = 32
                invoke _sf_copy_cstr

                a0 = s_ent
                a0 += abi.FontEntry.path        // path[128]
                a1 = s_work                     // SysFontWork.reg_path == 0
                a2:32 = 128
                invoke _sf_copy_cstr

                t0:32 = mem32[s_cat + abi.FontCatalog.count]
                t0:32 += 1
                mem32[s_cat + abi.FontCatalog.count] = t0:32
            end

            s_idx += 1
            goto .enum_lp

        .free_work:
            a0 = s_work
            movi @a1, SysFontWork.SIZE
            invoke linux.sys_munmap

        .add_builtin:
            t0:32 = mem32[s_cat + abi.FontCatalog.count]
            if t0:32 <u abi.FONT_CATALOG_MAX then
                t1:32 = abi.FontEntry.SIZE
                t0:32 *= t1:32
                s_ent = s_cat
                s_ent += abi.FontCatalog.items
                s_ent += t0

                a0 = s_ent
                addr.near @a1, str_builtin_disp
                a2:32 = 32
                invoke _sf_copy_cstr

                t0:32 = 0
                mem8[s_ent + abi.FontEntry.path] = t0:32
                t0:32 = mem32[s_cat + abi.FontCatalog.count]
                t0:32 += 1
                mem32[s_cat + abi.FontCatalog.count] = t0:32
            end
        .done:
        end
        ret
    end

// ============================================================================
// sysfont_load_entry(arg0=abi.FontAtlas*, arg1=abi.FontEntry*) -> ret0=0 ok, -1 err
// ============================================================================
sysfont_load_entry:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2
        let r0 @ abi.ret0, t0 @ abi.t0, t1 @ abi.t1

        if a0 == 0 then
            r0 = -1
            ret
        end
        if a1 == 0 then
            r0 = -1
            ret
        end

        t0:32 = mem8[a1 + abi.FontEntry.path]
        if t0:32 == 0 then
            // Switch to embedded JetBrains Mono
            movi @t0, abi.FontAtlas.loaded
            t1:32 = 0
            mem32[a0 + t0] = t1:32
            movi @t0, abi.FontAtlas.ttf_font
            t1 = 0
            mem64[a0 + t0] = t1
            r0 = 0
            ret
        end

        a2 = a0                         // atlas
        a0 = a1
        a0 += abi.FontEntry.path        // reg_path
        a1 = 0                          // synth bold
        tail_invoke ttf.ttf_load_font_pair
    end

sysfont_load_custom:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2
        let r0 @ abi.ret0, t0 @ abi.t0

        if a0 == 0 then
            r0 = -1
            ret
        end
        if a1 == 0 then
            r0 = -1
            ret
        end
        t0:32 = mem8[a1]
        if t0:32 == 0 then
            r0 = -1
            ret
        end
        a2 = a0                         // atlas
        a0 = a1                         // reg_path
        a1 = 0                          // synth bold
        tail_invoke ttf.ttf_load_font_pair
    end

// ============================================================================
// Read-Only Strings & Priority Fallback Table (in region text)
// ============================================================================

align 8
str_builtin:         byte "builtin", 0
str_builtin_disp:    byte "Built-in JetBrains Mono", 0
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
