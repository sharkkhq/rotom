// src/profiles.asm — Layer 2: Windows Terminal-Style Shell Profile Store & CRUD Engine
// Supports viewing, adding, editing (Name, Command, Start Dir, Badge Color), deleting,
// setting default, and parsing UTF-16LE `wsl.exe --list --quiet` distro output.
// Zero syscalls, zero heap, dual-arch portable (sysv_x64 + aapcs64) with proven contracts.

if_arch x86
    bits 64
end

import "abi.asm" as abi

// ============================================================================
// Constants & Caller-Owned Structs
// ============================================================================

PROFILE_MAX       = 12
PROFILE_NAME_CAP  = 32
PROFILE_CMD_CAP   = 128
PROFILE_CWD_CAP   = 64

PROF_KIND_CUSTOM  = 0
PROF_KIND_PWSH    = 1
PROF_KIND_CMD     = 2
PROF_KIND_WSL     = 3
PROF_KIND_GITBASH = 4
PROF_KIND_SHELL   = 5

PROF_FIELD_NONE   = 0
PROF_FIELD_NAME   = 1
PROF_FIELD_CMD    = 2
PROF_FIELD_CWD    = 3

// Badge palette presets for profiles
PROF_COL_BLUE     = 0x002563EB      // PowerShell 7 / Aqua
PROF_COL_INDIGO   = 0x005E5CE6      // Windows PowerShell / MSYS2
PROF_COL_EMERALD  = 0x0010B981      // Zsh / Fish / Nushell
PROF_COL_AMBER    = 0x00E95420      // Ubuntu / WSL orange
PROF_COL_CORAL    = 0x00D97757      // Git Bash / Custom coral
PROF_COL_GRAPHITE = 0x003B4252      // Command Prompt graphite

struct Profile
    used:      u32                  // +0
    kind:      u32                  // +4
    badge_rgb: u32                  // +8
    name_len:  u32                  // +12
    cmd_len:   u32                  // +16
    cwd_len:   u32                  // +20
    _pad0:     u64                  // +24
    name:      u8[PROFILE_NAME_CAP] // +32..63
    cmd:       u8[PROFILE_CMD_CAP]  // +64..191
    cwd:       u8[PROFILE_CWD_CAP]  // +192..255
end
assert Profile.SIZE == 256

struct ProfileStore
    count:       u32                    // +0   active profiles (0..PROFILE_MAX)
    default_idx: u32                    // +4   default profile index
    selected:    u32                    // +8   selected profile index in Settings UI
    scroll_off:  u32                    // +12  first visible profile index in Settings list
    items:       Profile[PROFILE_MAX]   // +16..3087
end
assert ProfileStore.SIZE == 3088

// ============================================================================
// Machine-Checkable Contracts
// ============================================================================

contract _prof_copy_cstr
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.arg3, abi.t0, abi.t1, flags
    stack_max 0
    stack_net 0
end

contract profiles_init
    inputs    abi.arg0
    outputs   none
    clobbers  abi.arg0, abi.arg1, abi.arg2, flags
    stack_max 0
    stack_net 0
end

contract profiles_get
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.t0, flags
    stack_max 0
    stack_net 0
end

contract profiles_get_default
    inputs    abi.arg0
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.t0, flags
    stack_max 32
    stack_net 0
end

contract profiles_add
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 128
    stack_net 0
end

contract profiles_delete
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 64
    stack_net 0
end

contract profiles_set_default
    inputs    abi.arg0, abi.arg1
    outputs   none
    clobbers  abi.t0, flags
    stack_max 0
    stack_net 0
end

contract profiles_set_badge
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   none
    clobbers  abi.ret0, abi.t0, flags
    stack_max 32
    stack_net 0
end

contract profiles_field_append
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 64
    stack_net 0
end

contract profiles_field_backspace
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.t0, abi.t1, flags
    stack_max 64
    stack_net 0
end

contract profiles_parse_wsl_utf16
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 384
    stack_net 0
end

// ============================================================================
// Implementation
// ============================================================================

region text, align=16

// _prof_copy_cstr(arg0=dst, arg1=src_or_0, arg2=cap) -> ret0=copied_len (NUL-terminated)
_prof_copy_cstr:
    do
        let dst @ abi.arg0, src @ abi.arg1, cap @ abi.arg2, idx @ abi.arg3
        let t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0

        idx:32 = 0
        if dst == 0 then
            res:32 = 0
            ret
        end
        if cap:32 == 0 then
            res:32 = 0
            ret
        end
        if src ~= 0 then
            t0:32 = cap:32
            t0:32 -= 1
            while idx:32 <u t0:32 do
                t1:32 = mem8[src + idx]
                if t1:32 == 0 then
                    goto .term
                end
                mem8[dst + idx] = t1:32
                idx:32 += 1
            end
        end
    .term:
        t0:32 = 0
        mem8[dst + idx] = t0:32
        res:32 = idx:32
        ret
    end

// 1. profiles_init(arg0=ProfileStore*)
profiles_init:
    do
        let ptr @ abi.arg0, cnt @ abi.arg1, zero @ abi.arg2
        if ptr ~= 0 then
            zero = 0
            cnt = ProfileStore.SIZE >> 3
            while cnt ~= 0 do
                mem64[ptr] = zero
                ptr += 8
                cnt -= 1
            end
        end
        ret
    end

// 2. profiles_get(arg0=ProfileStore*, arg1=idx_u32) -> ret0=Profile* or 0
profiles_get:
    do
        let store @ abi.arg0, idx @ abi.arg1, t0 @ abi.t0, res @ abi.ret0
        if store == 0 then
            res = 0
            ret
        end
        t0:32 = mem32[store + ProfileStore.count]
        if idx:32 >=u t0:32 then
            res = 0
            ret
        end
        t0 = idx
        t0 <<= 8                        // Profile.SIZE == 256
        t0 += ProfileStore.items
        res := store
        res += t0
        ret
    end

// 3. profiles_get_default(arg0=ProfileStore*) -> ret0=Profile* or 0
profiles_get_default:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, t0 @ abi.t0, res @ abi.ret0
        frame save abi.lr, align 16
            if a0 == 0 then
                res = 0
                goto .done
            end
            a2 = a0
            a1:32 = mem32[a2 + ProfileStore.default_idx]
            invoke profiles_get
            if res == 0 then
                t0:32 = mem32[a2 + ProfileStore.count]
                if t0:32 ~= 0 then
                    a0 = a2
                    a1:32 = 0
                    invoke profiles_get
                end
            end
        .done:
        end
        ret
    end

// 4. profiles_add(arg0=ProfileStore*, arg1=name_cstr, arg2=cmd_cstr, arg3=cwd_cstr,
//                 arg4=badge_rgb, arg5=kind) -> ret0=new_idx or -1
profiles_add:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
        let t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0
        let store @ abi.s0, idx @ abi.s1, prof @ abi.s2, s_name @ abi.s3, s_cmd @ abi.s4, s_cwd @ abi.s5

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, locals(rgb: u32, knd: u32), align 16
            if a0 == 0 then
                res:32 = -1
                goto .done
            end
            store = a0
            idx:32 = mem32[store + ProfileStore.count]
            if idx:32 >=u PROFILE_MAX then
                res:32 = -1
                goto .done
            end

            s_name = a1
            s_cmd = a2
            s_cwd = a3
            mem32[stack + frame.rgb] = a4:32
            mem32[stack + frame.knd] = a5:32

            // prof = &store->items[idx]
            t0 = idx
            t0 <<= 8
            t0 += ProfileStore.items
            prof = store
            prof += t0

            // Zero Profile slot (256B = 32 qwords)
            t0 = 0
            t1 = 0
            while t1 <u 32 do
                mem64[prof + t1 * 8] = t0
                t1 += 1
            end

            t0:32 = 1
            mem32[prof + Profile.used] = t0:32
            t0:32 = mem32[stack + frame.knd]
            mem32[prof + Profile.kind] = t0:32
            t0:32 = mem32[stack + frame.rgb]
            t0:32 &= 0x00FFFFFF
            if t0:32 == 0 then
                movi @t0, PROF_COL_BLUE
            end
            mem32[prof + Profile.badge_rgb] = t0:32

            a0 = prof
            a0 += Profile.name
            a1 = s_name
            a2:32 = PROFILE_NAME_CAP
            invoke _prof_copy_cstr
            mem32[prof + Profile.name_len] = res:32

            a0 = prof
            a0 += Profile.cmd
            a1 = s_cmd
            a2:32 = PROFILE_CMD_CAP
            invoke _prof_copy_cstr
            mem32[prof + Profile.cmd_len] = res:32

            a0 = prof
            a0 += Profile.cwd
            a1 = s_cwd
            a2:32 = PROFILE_CWD_CAP
            invoke _prof_copy_cstr
            mem32[prof + Profile.cwd_len] = res:32

            t0:32 = idx:32
            t0:32 += 1
            mem32[store + ProfileStore.count] = t0:32
            res:32 = idx:32
        .done:
        end
        ret
    end

// 5. profiles_delete(arg0=ProfileStore*, arg1=idx_u32) -> ret0=1 deleted, 0 refused
profiles_delete:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
        let t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0
        let store @ abi.s0, idx @ abi.s1, cnt @ abi.s2

        frame save abi.lr, abi.s0, abi.s1, abi.s2, align 16
            if a0 == 0 then
                res:32 = 0
                goto .done
            end
            store = a0
            idx:32 = a1:32
            cnt:32 = mem32[store + ProfileStore.count]
            // Always keep at least 1 profile!
            if cnt:32 <=u 1 then
                res:32 = 0
                goto .done
            end
            if idx:32 >=u cnt:32 then
                res:32 = 0
                goto .done
            end

            // Shift items[idx+1 .. cnt-1] down by 1 slot (256B = 32 qwords each)
            a2:32 = idx:32
            a3:32 = cnt:32
            a3:32 -= 1
            while a2:32 <u a3:32 do
                t0 = a2
                t0 <<= 8
                t0 += ProfileStore.items
                a4 = store
                a4 += t0                    // dst
                a5 = a4
                a5 += Profile.SIZE          // src
                t1 = 0
                while t1 <u 32 do
                    t0 = mem64[a5 + t1 * 8]
                    mem64[a4 + t1 * 8] = t0
                    t1 += 1
                end
                a2:32 += 1
            end

            // Clear vacated last slot
            t0 = a3
            t0 <<= 8
            t0 += ProfileStore.items
            a4 = store
            a4 += t0
            t0 = 0
            t1 = 0
            while t1 <u 32 do
                mem64[a4 + t1 * 8] = t0
                t1 += 1
            end

            mem32[store + ProfileStore.count] = a3:32

            // Fix default_idx & selected
            t0:32 = mem32[store + ProfileStore.default_idx]
            if t0:32 == idx:32 then
                t0:32 = 0
                mem32[store + ProfileStore.default_idx] = t0:32
            elseif t0:32 >u idx:32 then
                t0:32 -= 1
                mem32[store + ProfileStore.default_idx] = t0:32
            end

            t0:32 = mem32[store + ProfileStore.selected]
            if t0:32 >=u a3:32 then
                t0:32 = a3:32
                t0:32 -= 1
                mem32[store + ProfileStore.selected] = t0:32
            end

            res:32 = 1
        .done:
        end
        ret
    end

// 6. profiles_set_default(arg0=ProfileStore*, arg1=idx_u32)
profiles_set_default:
    do
        let store @ abi.arg0, idx @ abi.arg1, t0 @ abi.t0
        if store ~= 0 then
            t0:32 = mem32[store + ProfileStore.count]
            if idx:32 <u t0:32 then
                mem32[store + ProfileStore.default_idx] = idx:32
            end
        end
        ret
    end

// 7. profiles_set_badge(arg0=ProfileStore*, arg1=idx_u32, arg2=rgb24)
profiles_set_badge:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, t0 @ abi.t0, res @ abi.ret0
        frame save abi.lr, align 16
            invoke profiles_get
            if res ~= 0 then
                t0:32 = a2:32
                t0:32 &= 0x00FFFFFF
                mem32[res + Profile.badge_rgb] = t0:32
            end
        end
        ret
    end

// 8. profiles_field_append(arg0=ProfileStore*, arg1=idx_u32, arg2=PROF_FIELD_*, arg3=ch_u8) -> ret0=1 changed
profiles_field_append:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
        let t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0
        let fld @ abi.s0, chr @ abi.s1

        frame save abi.lr, abi.s0, abi.s1, align 16
            fld:32 = a2:32
            chr:32 = a3:32
            if chr:32 <u 0x20 then
                res:32 = 0
                goto .done
            end
            if chr:32 >u 0x7E then
                res:32 = 0
                goto .done
            end

            invoke profiles_get
            if res == 0 then
                goto .done
            end

            if fld:32 == PROF_FIELD_NAME then
                t0:32 = mem32[res + Profile.name_len]
                if t0:32 >=u PROFILE_NAME_CAP - 1 then
                    res:32 = 0
                    goto .done
                end
                a4 = res
                a4 += Profile.name
                mem8[a4 + t0] = chr:32
                t0:32 += 1
                t1:32 = 0
                mem8[a4 + t0] = t1:32
                mem32[res + Profile.name_len] = t0:32
                res:32 = 1
                goto .done
            elseif fld:32 == PROF_FIELD_CMD then
                t0:32 = mem32[res + Profile.cmd_len]
                if t0:32 >=u PROFILE_CMD_CAP - 1 then
                    res:32 = 0
                    goto .done
                end
                a4 = res
                a4 += Profile.cmd
                mem8[a4 + t0] = chr:32
                t0:32 += 1
                t1:32 = 0
                mem8[a4 + t0] = t1:32
                mem32[res + Profile.cmd_len] = t0:32
                res:32 = 1
                goto .done
            elseif fld:32 == PROF_FIELD_CWD then
                t0:32 = mem32[res + Profile.cwd_len]
                if t0:32 >=u PROFILE_CWD_CAP - 1 then
                    res:32 = 0
                    goto .done
                end
                a4 = res
                a4 += Profile.cwd
                mem8[a4 + t0] = chr:32
                t0:32 += 1
                t1:32 = 0
                mem8[a4 + t0] = t1:32
                mem32[res + Profile.cwd_len] = t0:32
                res:32 = 1
                goto .done
            end
            res:32 = 0
        .done:
        end
        ret
    end

// 9. profiles_field_backspace(arg0=ProfileStore*, arg1=idx_u32, arg2=PROF_FIELD_*) -> ret0=1 changed
profiles_field_backspace:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4
        let t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0
        let fld @ abi.s0

        frame save abi.lr, abi.s0, align 16
            fld:32 = a2:32
            invoke profiles_get
            if res == 0 then
                goto .done
            end

            if fld:32 == PROF_FIELD_NAME then
                t0:32 = mem32[res + Profile.name_len]
                if t0:32 == 0 then
                    res:32 = 0
                    goto .done
                end
                t0:32 -= 1
                a4 = res
                a4 += Profile.name
                t1:32 = 0
                mem8[a4 + t0] = t1:32
                mem32[res + Profile.name_len] = t0:32
                res:32 = 1
                goto .done
            elseif fld:32 == PROF_FIELD_CMD then
                t0:32 = mem32[res + Profile.cmd_len]
                if t0:32 == 0 then
                    res:32 = 0
                    goto .done
                end
                t0:32 -= 1
                a4 = res
                a4 += Profile.cmd
                t1:32 = 0
                mem8[a4 + t0] = t1:32
                mem32[res + Profile.cmd_len] = t0:32
                res:32 = 1
                goto .done
            elseif fld:32 == PROF_FIELD_CWD then
                t0:32 = mem32[res + Profile.cwd_len]
                if t0:32 == 0 then
                    res:32 = 0
                    goto .done
                end
                t0:32 -= 1
                a4 = res
                a4 += Profile.cwd
                t1:32 = 0
                mem8[a4 + t0] = t1:32
                mem32[res + Profile.cwd_len] = t0:32
                res:32 = 1
                goto .done
            end
            res:32 = 0
        .done:
        end
        ret
    end

// 10. profiles_parse_wsl_utf16(arg0=ProfileStore*, arg1=buf_ptr, arg2=byte_len) -> ret0=added_cnt
// Parses UTF-16LE (or ASCII) output from `wsl.exe --list --quiet` and registers each installed
// WSL distro as "<Distro> (WSL)" with command "wsl.exe -d <Distro>".
profiles_parse_wsl_utf16:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
        let t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0
        let store @ abi.s0, buf @ abi.s1, blen @ abi.s2, pos @ abi.s3, added @ abi.s4, nlen @ abi.s5

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, locals(dname: u8[32], dcmd: u8[64], step: u32), align 16
            added:32 = 0
            if a0 == 0 then
                goto .done
            end
            if a1 == 0 then
                goto .done
            end
            if a2:32 == 0 then
                goto .done
            end
            store = a0
            buf = a1
            blen:32 = a2:32
            pos:32 = 0

            // Detect UTF-16LE (either BOM 0xFF 0xFE or second byte == 0)
            t0:32 = 1
            if blen:32 >=u 2 then
                a3:32 = mem8[buf + 0]
                a4:32 = mem8[buf + 1]
                if a3:32 == 0xFF then
                    if a4:32 == 0xFE then
                        t0:32 = 2
                        pos:32 = 2
                    end
                elseif a4:32 == 0 then
                    t0:32 = 2
                end
            end
            mem32[stack + frame.step] = t0:32

            nlen:32 = 0
        .scan_lp:
            if pos:32 >=u blen:32 then
                goto .flush_last
            end
            t0:32 = mem8[buf + pos]
            t1:32 = mem32[stack + frame.step]
            pos:32 += t1:32

            if t0:32 == 10 then             // '\n' -> end of distro line
                goto .emit_line
            elseif t0:32 == 13 then         // '\r' -> ignore
                goto .scan_lp
            elseif t0:32 == 0 then          // NUL -> ignore
                goto .scan_lp
            end

            // Append printable ASCII char to dname (max 24 chars)
            if t0:32 >=u 0x21 then
                if t0:32 <=u 0x7E then
                    if nlen:32 <u 24 then
                        addr_stack @a3, frame.dname
                        mem8[a3 + nlen] = t0:32
                        nlen:32 += 1
                    end
                end
            end
            goto .scan_lp

        .emit_line:
            if nlen:32 == 0 then
                goto .scan_lp
            end
            // NUL-terminate dname and build dcmd = "wsl.exe -d " + dname
            addr_stack @a3, frame.dname
            t0:32 = 0
            mem8[a3 + nlen] = t0:32

            // Skip docker-desktop-data internal WSL distro if present? Keep all real distros; user can delete any!
            addr_stack @a4, frame.dcmd
            addr.near @a5, _prof_wsl_pfx
            a2:32 = 0
            while a2:32 <u 11 do            // "wsl.exe -d "
                t0:32 = mem8[a5 + a2]
                mem8[a4 + a2] = t0:32
                a2:32 += 1
            end
            a1:32 = 0
            while a1:32 <u nlen:32 do
                t0:32 = mem8[a3 + a1]
                mem8[a4 + a2] = t0:32
                a1:32 += 1
                a2:32 += 1
            end
            t0:32 = 0
            mem8[a4 + a2] = t0:32

            a0 = store
            addr_stack @a1, frame.dname
            addr_stack @a2, frame.dcmd
            a3 = 0
            movi @a4, PROF_COL_AMBER
            a5:32 = PROF_KIND_WSL
            invoke profiles_add
            if res:32 >=s 0 then
                added:32 += 1
            end
            nlen:32 = 0
            goto .scan_lp

        .flush_last:
            if nlen:32 ~= 0 then
                // Emit final line without trailing newline
                addr_stack @a3, frame.dname
                t0:32 = 0
                mem8[a3 + nlen] = t0:32
                addr_stack @a4, frame.dcmd
                addr.near @a5, _prof_wsl_pfx
                a2:32 = 0
                while a2:32 <u 11 do
                    t0:32 = mem8[a5 + a2]
                    mem8[a4 + a2] = t0:32
                    a2:32 += 1
                end
                a1:32 = 0
                while a1:32 <u nlen:32 do
                    t0:32 = mem8[a3 + a1]
                    mem8[a4 + a2] = t0:32
                    a1:32 += 1
                    a2:32 += 1
                end
                t0:32 = 0
                mem8[a4 + a2] = t0:32

                a0 = store
                addr_stack @a1, frame.dname
                addr_stack @a2, frame.dcmd
                a3 = 0
                movi @a4, PROF_COL_AMBER
                a5:32 = PROF_KIND_WSL
                invoke profiles_add
                if res:32 >=s 0 then
                    added:32 += 1
                end
            end

        .done:
            res:32 = added:32
        end
        ret
    end

align 4
_prof_wsl_pfx:
    byte "wsl.exe -d ", 0

end
