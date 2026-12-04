// src/x11.asm — Layer 2: Zero-Dependency Native X11 Wire-Protocol Backend (Dual-Arch Portable)
// Dependencies: Layer 0 (abi.asm), Layer 1 (linux.asm), xkb.asm
// Targets: aapcs64 (AArch64 Linux) & sysv_x64 (x86-64 Linux).
// Speaks raw AF_UNIX X11 binary wire protocol (/tmp/.X11-unix/X<N> + MIT-MAGIC-COOKIE-1 .Xauthority),
// 32-bit TrueColor ARGB visual with CreateColormap + graceful 24-bit fallback,
// ordered 64-entry InputEvent FIFO, and zero-copy chunked ZPixmap PutImage presentation.
// All 16 routines are contract-verified by `kyogre check --target sysv_x64,aapcs64 --contracts`.

if_arch x86
    bits 64
end

import "abi.asm" as abi
import "linux.asm" as linux
import "xkb.asm" as xkb

// ============================================================================
// X11 Core Binary Wire Protocol Constants
// ============================================================================

X11_REQ_CREATE_WINDOW        = 1
X11_REQ_DESTROY_WINDOW       = 4
X11_REQ_MAP_WINDOW           = 8
X11_REQ_INTERN_ATOM          = 16
X11_REQ_CHANGE_PROPERTY      = 18
X11_REQ_SEND_EVENT           = 25
X11_REQ_UNGRAB_POINTER       = 27
X11_REQ_CREATE_GC            = 55
X11_REQ_FREE_GC              = 60
X11_REQ_PUT_IMAGE            = 72
X11_REQ_CREATE_COLORMAP      = 78
X11_REQ_GET_KEYBOARD_MAPPING = 101

X11_CLASS_INPUT_OUTPUT  = 1
X11_VISUAL_TRUE_COLOR   = 4

X11_CW_BACK_PIXEL       = 1 << 1        // 0x0002
X11_CW_BORDER_PIXEL     = 1 << 3        // 0x0008
X11_CW_EVENT_MASK       = 1 << 11       // 0x0800
X11_CW_COLORMAP         = 1 << 13       // 0x2000

X11_CW_MASK_ARGB32      = X11_CW_BACK_PIXEL | X11_CW_BORDER_PIXEL | X11_CW_EVENT_MASK | X11_CW_COLORMAP
X11_CW_MASK_FALLBACK    = X11_CW_BACK_PIXEL | X11_CW_EVENT_MASK

X11_EV_KEY_PRESS_MASK             = 1 << 0
X11_EV_KEY_RELEASE_MASK           = 1 << 1
X11_EV_BUTTON_PRESS_MASK          = 1 << 2
X11_EV_BUTTON_RELEASE_MASK        = 1 << 3
X11_EV_POINTER_MOTION_MASK        = 1 << 6
X11_EV_EXPOSURE_MASK              = 1 << 15
X11_EV_STRUCTURE_NOTIFY_MASK      = 1 << 17
X11_EV_SUBSTRUCTURE_NOTIFY_MASK   = 1 << 19
X11_EV_SUBSTRUCTURE_REDIRECT_MASK = 1 << 20
X11_EV_FOCUS_CHANGE_MASK          = 1 << 21

X11_ROOT_SEND_MASK = X11_EV_SUBSTRUCTURE_NOTIFY_MASK | X11_EV_SUBSTRUCTURE_REDIRECT_MASK
assert X11_ROOT_SEND_MASK == 0x00180000

X11_MOVERESIZE_SIZE_TOPLEFT     = 0
X11_MOVERESIZE_SIZE_TOP         = 1
X11_MOVERESIZE_SIZE_TOPRIGHT    = 2
X11_MOVERESIZE_SIZE_RIGHT       = 3
X11_MOVERESIZE_SIZE_BOTTOMRIGHT = 4
X11_MOVERESIZE_SIZE_BOTTOM      = 5
X11_MOVERESIZE_SIZE_BOTTOMLEFT  = 6
X11_MOVERESIZE_SIZE_LEFT        = 7
X11_MOVERESIZE_MOVE             = 8

X11_NET_WM_STATE_TOGGLE   = 2
X11_ICONIC_STATE          = 3
X11_MWM_HINTS_DECORATIONS = 2

X11_EVENT_MASK = X11_EV_KEY_PRESS_MASK | X11_EV_KEY_RELEASE_MASK | X11_EV_BUTTON_PRESS_MASK | X11_EV_BUTTON_RELEASE_MASK | X11_EV_POINTER_MOTION_MASK | X11_EV_EXPOSURE_MASK | X11_EV_STRUCTURE_NOTIFY_MASK | X11_EV_FOCUS_CHANGE_MASK
assert X11_EVENT_MASK == 0x0022804F
assert X11_CW_MASK_ARGB32 == 0x280A
assert X11_CW_MASK_FALLBACK == 0x0802

X11_ATOM_ATOM           = 4
X11_ATOM_CARDINAL       = 6
X11_ATOM_STRING         = 31
X11_ATOM_WM_NAME        = 39
X11_ATOM_WM_CLASS       = 67
X11_PROP_MODE_REPLACE   = 0

X11_IMAGE_ZPIXMAP       = 2

X11_EVENT_KEY_PRESS      = 2
X11_EVENT_KEY_RELEASE    = 3
X11_EVENT_BUTTON_PRESS   = 4
X11_EVENT_BUTTON_RELEASE = 5
X11_EVENT_MOTION_NOTIFY  = 6
X11_EVENT_FOCUS_IN       = 9
X11_EVENT_FOCUS_OUT      = 10
X11_EVENT_EXPOSE         = 12
X11_EVENT_CONFIGURE      = 22
X11_EVENT_CLIENT_MESSAGE = 33
X11_EVENT_MAPPING_NOTIFY = 34
X11_MAPPING_KEYBOARD     = 1

X11_EVDEV_KEYCODE_OFFSET = 8

X11_XAUTH_FAMILY_LOCAL   = 256
X11_XAUTH_FAMILY_WILD    = 65535

X11_SETUP_BUF_BYTES      = 16384
X11_MAX_PUT_BYTES        = 131072
X11_MIN_PUT_BYTES        = 16360

X11_EV_RING_CAP          = 64
X11_EV_RING_MASK         = 63
X11_EV_RING_BYTES        = X11_EV_RING_CAP * abi.InputEvent.SIZE

// ============================================================================
// X11Display State Struct (4272 bytes, caller-owned, zero globals)
// ============================================================================

struct X11Display
    fd:          i32                    // +0   AF_UNIX socket fd (-1 if closed)
    width:       u32                    // +4   current window width in pixels
    height:      u32                    // +8   current window height in pixels
    has_alpha:   u32                    // +12  1 if 32-bit ARGB visual active, 0 if fallback
    win_depth:   u32                    // +16  window depth (32 or root_depth)
    root_depth:  u32                    // +20  root screen depth
    root_win:    u32                    // +24  root window XID
    root_visual: u32                    // +28  root visual ID
    win_visual:  u32                    // +32  selected visual ID
    rid_base:    u32                    // +36  XID resource base
    rid_mask:    u32                    // +40  XID resource mask
    max_req_len: u32                    // +44  max request length in 4-byte dwords
    wid:         u32                    // +48  window XID (rid_base + 1)
    gc:          u32                    // +52  GC XID (rid_base + 2)
    cmap:        u32                    // +56  colormap XID (rid_base + 3 if ARGB, else 0)
    wm_proto:    u32                    // +60  WM_PROTOCOLS atom
    wm_delete:   u32                    // +64  WM_DELETE_WINDOW atom
    rx_len:      u32                    // +68  partial bytes buffered in rx_ev (0..31)
    ev_head:     u32                    // +72  event ring consumer index (0..63)
    ev_tail:     u32                    // +76  event ring producer index (0..63)
    ev_count:    u32                    // +80  queued event count (0..64)
    min_kc:      u8                     // +84  min_keycode from X11 Setup Reply (+34)
    max_kc:      u8                     // +85  max_keycode from X11 Setup Reply (+35)
    keymap_valid: u8                    // +86  1 if km_syms populated via GetKeyboardMapping
    _kpad:       u8                     // +87
    rx_ev:       u8[32]                 // +88..119 partial 32-byte wire event buffer
    _pad1:       u8[8]                  // +120..127 align ev_ring to 16 bytes
    ev_ring:     u8[X11_EV_RING_BYTES]  // +128..2175 64 x 32-byte InputEvent FIFO
    km_syms:     u32[512]               // +2176..4223 [kc*2 + 0/1] normal/shift Rotom xkb_sym
    win_state:   u32                    // +4224 abi.WIN_STATE_* bitmask
    last_root_x: i32                    // +4228 latched from ButtonPress i16 ev[20]
    last_root_y: i32                    // +4232 latched from ButtonPress i16 ev[22]
    atom_motif:        u32              // +4236 _MOTIF_WM_HINTS atom
    atom_moveresize:   u32              // +4240 _NET_WM_MOVERESIZE atom
    atom_change_state: u32              // +4244 WM_CHANGE_STATE atom
    atom_net_state:    u32              // +4248 _NET_WM_STATE atom
    atom_max_vert:     u32              // +4252 _NET_WM_STATE_MAXIMIZED_VERT atom
    atom_max_horz:     u32              // +4256 _NET_WM_STATE_MAXIMIZED_HORZ atom
    has_blur:          u32              // +4260 1 if compositor backdrop blur confirmed, else 0
    _csd_pad:          u8[8]            // +4264..4271 pad to 16-byte alignment
end
assert X11Display.SIZE == 4272
assert X11Display.width == 4
assert X11Display.height == 8
assert X11Display.has_alpha == 12
assert X11Display.ev_ring == 128
assert X11Display.km_syms == 2176

// ============================================================================
// Machine-Checkable Portable Contracts (16 routines)
// ============================================================================

contract x11_read_exact
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.t0, abi.syscall_clobbers, flags
    stack_max 64
    stack_net 0
end

contract x11_intern_atom
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 256
    stack_net 0
end

contract x11_load_xauth
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 448
    stack_net 0
end

contract x11_push_ev
    inputs    abi.arg0, abi.arg1
    outputs   none
    clobbers  abi.arg2, abi.arg3, abi.t0, flags
    stack_max 0
    stack_net 0
end

contract x11_keysym_to_rotom
    inputs    abi.arg0
    outputs   abi.ret0
    clobbers  abi.arg1, flags
    stack_max 0
    stack_net 0
end

contract x11_refresh_keymap
    inputs    abi.arg0
    outputs   none
    clobbers  abi.ret0, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 512
    stack_net 0
end

contract x11_open
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 1024
    stack_net 0
end

contract x11_fd
    inputs    abi.arg0
    outputs   abi.ret0
    clobbers  flags
    stack_max 0
    stack_net 0
end

contract x11_pump
    inputs    abi.arg0
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 768
    stack_net 0
end

contract x11_next_event
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.arg2, abi.arg3, flags
    stack_max 0
    stack_net 0
end

contract x11_present
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 192
    stack_net 0
end

contract x11_set_title
    inputs    abi.arg0, abi.arg1
    outputs   none
    clobbers  abi.ret0, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 384
    stack_net 0
end

contract x11_close
    inputs    abi.arg0
    outputs   none
    clobbers  abi.ret0, abi.arg0, abi.t0, abi.syscall_clobbers, flags
    stack_max 32
    stack_net 0
end

contract x11_win_state
    inputs    abi.arg0
    outputs   abi.ret0
    clobbers  flags
    stack_max 0
    stack_net 0
end

contract x11_has_blur
    inputs    abi.arg0
    outputs   abi.ret0
    clobbers  flags
    stack_max 0
    stack_net 0
end

contract x11_window_op
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 192
    stack_net 0
end

// ============================================================================
// Implementation
// ============================================================================

region text, align=16

// Internal: x11_read_exact(arg0=fd, arg1=buf, arg2=len) -> ret0=0 ok / -errno
x11_read_exact:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2
        let res @ abi.ret0, tmp @ abi.t0
        let fd @ abi.s0, buf @ abi.s1, rem @ abi.s2

        frame save abi.lr, abi.s0, abi.s1, abi.s2, align 16
            fd:32 = a0:32
            buf = a1
            rem = a2
            while rem ~= 0 do
                a0:32 = fd:32
                a1 = buf
                a2 = rem
                invoke linux.sys_read
                if res >s 0 then
                    buf += res
                    rem -= res
                elseif res == 0 then
                    res = -abi.EPIPE
                    goto .done
                else
                    tmp = -abi.EINTR
                    if res ~= tmp then
                        goto .done
                    end
                end
            end
            res = 0
        .done:
        end
        ret
    end

// Internal: x11_intern_atom(arg0=fd, arg1=name_cstr, arg2=name_len) -> ret0=atom_id (0 on error)
align 16
x11_intern_atom:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2
        let a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
        let t0 @ abi.t0, t1 @ abi.t1
        let res @ abi.ret0
        let fd @ abi.s0, nlen @ abi.s1

        frame save abi.lr, abi.s0, abi.s1, locals(tx: u8[80], rx: u8[32]), align 16
            fd:32 = a0:32
            nlen:32 = a2:32
            if nlen:32 >u 64 then
                goto .zero
            end

            // Header (8B): opcode=16, only_if_exists=0, req_len_dwords=(8+padded)/4, name_len, pad=0
            a3:32 = nlen:32
            a3:32 += 3
            a3:32 &= -4                         // padded name len
            a4:32 = a3:32
            a4:32 += 8                          // total request bytes
            t0:32 = a4:32
            t0:32 >>= 2                         // req_len_dwords

            t1 = X11_REQ_INTERN_ATOM
            mem8[stack + frame.tx + 0] = t1
            t1 = 0
            mem8[stack + frame.tx + 1] = t1
            mem16[stack + frame.tx + 2] = t0
            mem16[stack + frame.tx + 4] = nlen
            mem16[stack + frame.tx + 6] = t1

            addr_stack @t0, frame.tx + 8
            a5 = 0
            while a5:32 <u nlen:32 do
                t1 = mem8[a1 + a5]
                mem8[t0 + a5] = t1
                a5:32 += 1
            end
            t1 = 0
            while a5:32 <u a3:32 do
                mem8[t0 + a5] = t1
                a5:32 += 1
            end

            a0:32 = fd:32
            addr_stack @a1, frame.tx
            a2:32 = a4:32
            invoke linux.sys_write_all
            if res <s 0 then
                goto .zero
            end

            // Read 32B reply (skip any interleaved events until reply byte == 1)
        .rd_lp:
            a0:32 = fd:32
            addr_stack @a1, frame.rx
            a2 = 32
            invoke x11_read_exact
            if res ~= 0 then
                goto .zero
            end
            t0 = mem8[stack + frame.rx + 0]
            if t0:32 == 1 then
                res = mem32[stack + frame.rx + 8]
                goto .done
            end
            if t0:32 == 0 then
                goto .zero
            end
            goto .rd_lp

        .zero:
            res = 0
        .done:
        end
        ret
    end

// Internal: x11_load_xauth(arg0=envp, arg1=disp_num_cstr, arg2=disp_num_len, arg3=out_cookie16, arg4=buf16k) -> ret0=16 if found / 0 if none
// Reads up to 16 KiB in a loop from $XAUTHORITY (fallback $HOME/.Xauthority).
// Matches family == 256 (FamilyLocal) or 65535 (FamilyWild), display number string (or empty), MIT-MAGIC-COOKIE-1.
align 16
x11_load_xauth:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2
        let a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
        let t0 @ abi.t0, t1 @ abi.t1
        let res @ abi.ret0
        let envp_or_len @ abi.s0, tot_or_off @ abi.s1, pos @ abi.s2, buf @ abi.s3, fd_or_ok @ abi.s4

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, locals(path: u8[256], cookie_out: u64, disp_ptr: u64, disp_len: u32, buf_len: u32), align 16
            envp_or_len = a0                    // envp
            mem64[stack + frame.disp_ptr] = a1
            mem32[stack + frame.disp_len] = a2
            mem64[stack + frame.cookie_out] = a3
            buf = a4                            // buf16k (16384 bytes)

            // Try $XAUTHORITY first, else $HOME/.Xauthority
            a0 = envp_or_len
            addr.near @a1, x11_s_env_xauth
            invoke linux.env_lookup
            if res ~= 0 then
                a1 = res
                goto .open_path
            end

            a0 = envp_or_len
            addr.near @a1, x11_s_env_home
            invoke linux.env_lookup
            if res == 0 then
                goto .none
            end
            a5 = res                            // home_cstr
            addr_stack @a4, frame.path
            a3 = 0
        .cp_home:
            t0 = mem8[a5 + a3]
            if t0:32 == 0 then
                goto .add_xa
            end
            if a3:32 >=u 230 then
                goto .none
            end
            mem8[a4 + a3] = t0
            a3:32 += 1
            goto .cp_home
        .add_xa:
            addr.near @a1, x11_s_dot_xauth
            a2 = 0
            repeat
                t0 = mem8[a1 + a2]
                mem8[a4 + a3] = t0
                a3:32 += 1
                a2:32 += 1
            until t0:32 == 0
            addr_stack @a1, frame.path

        .open_path:
            a0 = abi.AT_FDCWD
            movi @a2, abi.O_RDONLY | abi.O_CLOEXEC
            a3 = 0
            invoke linux.sys_openat
            if res <s 0 then
                goto .none
            end
            fd_or_ok:32 = res:32                // fd

            // Read up to 16 KiB in a loop
            tot_or_off = 0                      // total bytes read
        .rd_lp:
            t0 = X11_SETUP_BUF_BYTES
            if tot_or_off:32 >=u t0:32 then
                goto .rd_done
            end
            a0:32 = fd_or_ok:32
            a1 = buf
            a1 += tot_or_off
            a2 = X11_SETUP_BUF_BYTES
            a2:32 -= tot_or_off:32
            invoke linux.sys_read
            if res >s 0 then
                tot_or_off:32 += res:32
                goto .rd_lp
            end
            if res == 0 then
                goto .rd_done
            end
            t0 = -abi.EINTR
            if res == t0 then
                goto .rd_lp
            end
        .rd_done:
            a0:32 = fd_or_ok:32
            invoke linux.sys_close
            if tot_or_off:32 <u 32 then
                goto .none
            end
            mem32[stack + frame.buf_len] = tot_or_off

            // Parse .Xauthority big-endian records:
            // family(be16), alen(be16), addr, nlen(be16), num, mlen(be16), name, dlen(be16), data
            pos = 0
        .rec_lp:
            envp_or_len = mem32[stack + frame.buf_len]
            t0:32 = pos:32
            t0:32 += 4
            if t0:32 >u envp_or_len:32 then
                goto .none
            end

            // family (be16)
            a5 = buf
            a5 += pos
            t0 = mem8[a5 + 0]
            t0:32 <<= 8
            t1 = mem8[a5 + 1]
            t0:32 |= t1:32
            fd_or_ok = 0                        // match_ok = 0
            if t0:32 == X11_XAUTH_FAMILY_LOCAL then
                fd_or_ok = 1
            else
                t1 = X11_XAUTH_FAMILY_WILD
                if t0:32 == t1:32 then
                    fd_or_ok = 1
                end
            end

            // alen (be16)
            t0 = mem8[a5 + 2]
            t0:32 <<= 8
            t1 = mem8[a5 + 3]
            t0:32 |= t1:32
            pos:32 += 4
            pos:32 += t0:32
            t0:32 = pos:32
            t0:32 += 2
            if t0:32 >u envp_or_len:32 then
                goto .none
            end

            // nlen (be16)
            a5 = buf
            a5 += pos
            a2 = mem8[a5 + 0]
            a2:32 <<= 8
            t1 = mem8[a5 + 1]
            a2:32 |= t1:32                      // nlen
            tot_or_off:32 = pos:32
            tot_or_off:32 += 2                  // num offset
            pos:32 = tot_or_off:32
            pos:32 += a2:32
            t0:32 = pos:32
            t0:32 += 2
            if t0:32 >u envp_or_len:32 then
                goto .none
            end

            // Check display number match (only if family matched)
            if fd_or_ok:32 ~= 0 then
                if a2:32 ~= 0 then
                    t0 = mem32[stack + frame.disp_len]
                    if a2:32 ~= t0:32 then
                        fd_or_ok = 0
                    else
                        a0 = buf
                        a0 += tot_or_off
                        a1 = mem64[stack + frame.disp_ptr]
                        invoke linux.mem_eq
                        if res == 0 then
                            fd_or_ok = 0
                        end
                    end
                end
            end

            // mlen (be16)
            a5 = buf
            a5 += pos
            a3 = mem8[a5 + 0]
            a3:32 <<= 8
            t1 = mem8[a5 + 1]
            a3:32 |= t1:32                      // mlen
            tot_or_off:32 = pos:32
            tot_or_off:32 += 2                  // name offset
            pos:32 = tot_or_off:32
            pos:32 += a3:32
            t0:32 = pos:32
            t0:32 += 2
            if t0:32 >u envp_or_len:32 then
                goto .none
            end

            // dlen (be16)
            a5 = buf
            a5 += pos
            a4 = mem8[a5 + 0]
            a4:32 <<= 8
            t1 = mem8[a5 + 1]
            a4:32 |= t1:32                      // dlen
            t0:32 = pos:32
            t0:32 += 2                          // data offset
            pos:32 = t0:32
            pos:32 += a4:32
            if pos:32 >u envp_or_len:32 then
                goto .none
            end

            if fd_or_ok:32 == 0 then
                goto .rec_lp
            end
            if a3:32 ~= 18 then
                goto .rec_lp
            end
            if a4:32 ~= 16 then
                goto .rec_lp
            end

            fd_or_ok:32 = t0:32                 // preserve data offset across mem_eq
            a0 = buf
            a0 += tot_or_off
            addr.near @a1, x11_s_mit
            a2 = 18
            invoke linux.mem_eq
            if res == 0 then
                goto .rec_lp
            end

            // Copy 16-byte cookie into out_cookie16
            a0 = mem64[stack + frame.cookie_out]
            a1 = buf
            a1 += fd_or_ok
            t0 = mem64[a1 + 0]
            mem64[a0 + 0] = t0
            t0 = mem64[a1 + 8]
            mem64[a0 + 8] = t0
            res = 16
            goto .done

        .none:
            res = 0
        .done:
        end
        ret
    end

x11_s_env_xauth: byte "XAUTHORITY=", 0
x11_s_env_home:  byte "HOME=", 0
x11_s_dot_xauth: byte "/.Xauthority", 0
x11_s_mit:       byte "MIT-MAGIC-COOKIE-1", 0

// Internal: x11_push_ev(arg0=X11Display*, arg1=abi.InputEvent*)
// Appends 32-byte InputEvent into ev_ring[64] if space available.
align 16
x11_push_ev:
    do
        let d @ abi.arg0, ev @ abi.arg1
        let cnt @ abi.arg2, idx @ abi.arg3, tmp @ abi.t0

        cnt = mem32[d + X11Display.ev_count]
        if cnt:32 >=u X11_EV_RING_CAP then
            ret
        end
        idx = mem32[d + X11Display.ev_tail]
        idx:32 &= X11_EV_RING_MASK
        idx:32 <<= 5                            // * 32
        tmp = d
        tmp += X11Display.ev_ring
        tmp += idx
        idx = mem64[ev + 0]
        mem64[tmp + 0] = idx
        idx = mem64[ev + 8]
        mem64[tmp + 8] = idx
        idx = mem64[ev + 16]
        mem64[tmp + 16] = idx
        idx = mem64[ev + 24]
        mem64[tmp + 24] = idx
        idx = mem32[d + X11Display.ev_tail]
        idx:32 += 1
        idx:32 &= X11_EV_RING_MASK
        mem32[d + X11Display.ev_tail] = idx
        cnt:32 += 1
        mem32[d + X11Display.ev_count] = cnt
        ret
    end

// Internal: x11_keysym_to_rotom(arg0=x11_keysym_u32) -> ret0=rotom_sym
// Converts numeric X11 keysym into Rotom's decoded xkb_sym format:
//   0                       -> unmapped
//   1..0x10FFFF             -> Unicode scalar value
//   XKB_SP_FLAG | evdev     -> special key (canonical Linux evdev code)
//   XKB_MOD_ONLY_FLAG       -> modifier key
align 16
x11_keysym_to_rotom:
    do
        let ks @ abi.arg0, tmp @ abi.arg1, res @ abi.ret0

        res:32 = ks:32
        if res:32 == 0 then
            goto .zero
        end

        // ASCII / Latin-1: 0x0020..0x00FF -> return directly
        if res:32 <u 0x0020 then
            goto .zero
        end
        if res:32 <=u 0x00FF then
            ret
        end

        // X11 Unicode keysym: 0x01000000..0x0110FFFF -> ks & 0x00FFFFFF
        movi @tmp, 0x01000000
        if res:32 >=u tmp:32 then
            movi @tmp, 0x0110FFFF
            if res:32 >u tmp:32 then
                goto .zero
            end
            res:32 &= 0x00FFFFFF
            ret
        end

        // Standard X11 special keysyms
        tmp = 0xFF0D                            // Return
        if res:32 == tmp:32 then
            movi @res, xkb.XKB_SP_FLAG | 28
            ret
        end
        tmp = 0xFF8D                            // KP_Enter
        if res:32 == tmp:32 then
            movi @res, xkb.XKB_SP_FLAG | 28
            ret
        end
        tmp = 0xFF1B                            // Escape
        if res:32 == tmp:32 then
            movi @res, xkb.XKB_SP_FLAG | 1
            ret
        end
        tmp = 0xFF09                            // Tab
        if res:32 == tmp:32 then
            movi @res, xkb.XKB_SP_FLAG | 15
            ret
        end
        tmp = 0xFE20                            // ISO_Left_Tab
        if res:32 == tmp:32 then
            movi @res, xkb.XKB_SP_FLAG | 15
            ret
        end
        tmp = 0xFF08                            // BackSpace
        if res:32 == tmp:32 then
            movi @res, xkb.XKB_SP_FLAG | 14
            ret
        end
        tmp = 0xFFFF                            // Delete
        if res:32 == tmp:32 then
            movi @res, xkb.XKB_SP_FLAG | 111
            ret
        end
        tmp = 0xFF9F                            // KP_Delete
        if res:32 == tmp:32 then
            movi @res, xkb.XKB_SP_FLAG | 111
            ret
        end
        tmp = 0xFF63                            // Insert
        if res:32 == tmp:32 then
            movi @res, xkb.XKB_SP_FLAG | 110
            ret
        end
        tmp = 0xFF9E                            // KP_Insert
        if res:32 == tmp:32 then
            movi @res, xkb.XKB_SP_FLAG | 110
            ret
        end
        tmp = 0xFF50                            // Home
        if res:32 == tmp:32 then
            movi @res, xkb.XKB_SP_FLAG | 102
            ret
        end
        tmp = 0xFF95                            // KP_Home
        if res:32 == tmp:32 then
            movi @res, xkb.XKB_SP_FLAG | 102
            ret
        end
        tmp = 0xFF51                            // Left
        if res:32 == tmp:32 then
            movi @res, xkb.XKB_SP_FLAG | 105
            ret
        end
        tmp = 0xFF96                            // KP_Left
        if res:32 == tmp:32 then
            movi @res, xkb.XKB_SP_FLAG | 105
            ret
        end
        tmp = 0xFF52                            // Up
        if res:32 == tmp:32 then
            movi @res, xkb.XKB_SP_FLAG | 103
            ret
        end
        tmp = 0xFF97                            // KP_Up
        if res:32 == tmp:32 then
            movi @res, xkb.XKB_SP_FLAG | 103
            ret
        end
        tmp = 0xFF53                            // Right
        if res:32 == tmp:32 then
            movi @res, xkb.XKB_SP_FLAG | 106
            ret
        end
        tmp = 0xFF98                            // KP_Right
        if res:32 == tmp:32 then
            movi @res, xkb.XKB_SP_FLAG | 106
            ret
        end
        tmp = 0xFF54                            // Down
        if res:32 == tmp:32 then
            movi @res, xkb.XKB_SP_FLAG | 108
            ret
        end
        tmp = 0xFF99                            // KP_Down
        if res:32 == tmp:32 then
            movi @res, xkb.XKB_SP_FLAG | 108
            ret
        end
        tmp = 0xFF55                            // Prior / Page_Up
        if res:32 == tmp:32 then
            movi @res, xkb.XKB_SP_FLAG | 104
            ret
        end
        tmp = 0xFF9A                            // KP_Prior
        if res:32 == tmp:32 then
            movi @res, xkb.XKB_SP_FLAG | 104
            ret
        end
        tmp = 0xFF56                            // Next / Page_Down
        if res:32 == tmp:32 then
            movi @res, xkb.XKB_SP_FLAG | 109
            ret
        end
        tmp = 0xFF9B                            // KP_Next
        if res:32 == tmp:32 then
            movi @res, xkb.XKB_SP_FLAG | 109
            ret
        end
        tmp = 0xFF57                            // End
        if res:32 == tmp:32 then
            movi @res, xkb.XKB_SP_FLAG | 107
            ret
        end
        tmp = 0xFF9C                            // KP_End
        if res:32 == tmp:32 then
            movi @res, xkb.XKB_SP_FLAG | 107
            ret
        end

        // F1..F10: 0xFFBE..0xFFC7 -> 59..68
        tmp = 0xFFBE
        if res:32 <u tmp:32 then
            goto .chk_kp
        end
        tmp = 0xFFC7
        if res:32 <=u tmp:32 then
            tmp = 0xFFBE - 59
            res:32 -= tmp:32
            res:32 |= xkb.XKB_SP_FLAG
            ret
        end
        tmp = 0xFFC8                            // F11
        if res:32 == tmp:32 then
            movi @res, xkb.XKB_SP_FLAG | 87
            ret
        end
        tmp = 0xFFC9                            // F12
        if res:32 == tmp:32 then
            movi @res, xkb.XKB_SP_FLAG | 88
            ret
        end

        // Modifiers: 0xFFE1..0xFFEE
        tmp = 0xFFE1
        if res:32 <u tmp:32 then
            goto .zero
        end
        tmp = 0xFFEE
        if res:32 >u tmp:32 then
            goto .zero
        end
        movi @res, xkb.XKB_MOD_ONLY_FLAG
        ret

    .chk_kp:
        // Keypad digits & operators: 0xFFAA..0xFFB9
        tmp = 0xFFB0
        if res:32 >=u tmp:32 then
            tmp = 0xFFB9
            if res:32 >u tmp:32 then
                goto .zero
            end
            tmp = 0xFFB0 - '0'
            res:32 -= tmp:32
            ret
        end
        tmp = 0xFFAB                            // KP_Add
        if res:32 == tmp:32 then
            res = '+'
            ret
        end
        tmp = 0xFFAD                            // KP_Subtract
        if res:32 == tmp:32 then
            res = '-'
            ret
        end
        tmp = 0xFFAA                            // KP_Multiply
        if res:32 == tmp:32 then
            res = '*'
            ret
        end
        tmp = 0xFFAF                            // KP_Divide
        if res:32 == tmp:32 then
            res = '/'
            ret
        end
        tmp = 0xFFAE                            // KP_Decimal
        if res:32 == tmp:32 then
            res = '.'
            ret
        end
        tmp = 0xFE03                            // ISO_Level3_Shift
        if res:32 == tmp:32 then
            movi @res, xkb.XKB_MOD_ONLY_FLAG
            ret
        end
        tmp = 0xFE11                            // ISO_Level5_Shift
        if res:32 == tmp:32 then
            movi @res, xkb.XKB_MOD_ONLY_FLAG
            ret
        end
        tmp = 0xFF7E                            // Mode_switch
        if res:32 == tmp:32 then
            movi @res, xkb.XKB_MOD_ONLY_FLAG
            ret
        end

    .zero:
        res = 0
        ret
    end

// Internal: x11_refresh_keymap(arg0=X11Display*)
// Queries GetKeyboardMapping (opcode 101) for [min_kc..max_kc] and populates km_syms[512].
align 16
x11_refresh_keymap:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2
        let a3 @ abi.arg3, t0 @ abi.t0, t1 @ abi.t1
        let res @ abi.ret0
        let disp @ abi.s0, kc @ abi.s1, max_kc @ abi.s2, chunk_or_sym0 @ abi.s3, rem_dw @ abi.s4

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, locals(tx: u8[8], rx: u8[32], row_buf: u8[256], kpk: u32, col1_raw: u32, need_dw: u32), align 16
            disp = a0
            t0 = smem32[disp + X11Display.fd]
            if t0:32 <s 0 then
                goto .done
            end
            kc = mem8[disp + X11Display.min_kc]
            max_kc = mem8[disp + X11Display.max_kc]
            if kc:32 <u 8 then
                goto .done
            end
            if kc:32 >u max_kc:32 then
                goto .done
            end

            // Build 8-byte GetKeyboardMapping request
            t0:32 = max_kc:32
            t0:32 -= kc:32
            t0:32 += 1                          // count = max_kc - min_kc + 1 (1..248)
            t1 = X11_REQ_GET_KEYBOARD_MAPPING
            mem8[stack + frame.tx + 0] = t1
            t1 = 0
            mem8[stack + frame.tx + 1] = t1
            t1 = 2                              // 2 dwords = 8 bytes
            mem16[stack + frame.tx + 2] = t1
            mem8[stack + frame.tx + 4] = kc     // first_keycode
            mem8[stack + frame.tx + 5] = t0     // count
            t1 = 0
            mem16[stack + frame.tx + 6] = t1

            a0 = mem32[disp + X11Display.fd]
            addr_stack @a1, frame.tx
            a2 = 8
            invoke linux.sys_write_all
            if res <s 0 then
                goto .done
            end

            // Read 32-byte reply (skipping any interleaved events until reply byte == 1)
        .rd_hdr:
            a0 = mem32[disp + X11Display.fd]
            addr_stack @a1, frame.rx
            a2 = 32
            invoke x11_read_exact
            if res ~= 0 then
                goto .done
            end
            t0 = mem8[stack + frame.rx + 0]
            if t0:32 == 1 then
                goto .got_hdr
            end
            if t0:32 == 0 then
                goto .done                      // X11 error
            end
            goto .rd_hdr

        .got_hdr:
            t0 = mem8[stack + frame.rx + 1]     // keysyms_per_keycode (kpk)
            mem32[stack + frame.kpk] = t0
            rem_dw = mem32[stack + frame.rx + 4] // remaining reply dwords

            // Zero km_syms[512] (2048 bytes)
            a0 = disp
            a0 += X11Display.km_syms
            a1 = 2048
            invoke linux.mem_zero

            t0 = mem32[stack + frame.kpk]
            if t0:32 == 0 then
                goto .drain_extra
            end

            // Read and decode each keycode kc .. max_kc
        .kc_lp:
            if kc:32 >u max_kc:32 then
                goto .drain_extra
            end
            if rem_dw:32 == 0 then
                goto .mark_valid
            end

            // need_dw = min(kpk, rem_dw)
            t0 = mem32[stack + frame.kpk]
            if t0:32 >u rem_dw:32 then
                t0:32 = rem_dw:32
            end
            mem32[stack + frame.need_dw] = t0

            // Read first chunk (up to 64 dwords = 256 bytes) into row_buf
            chunk_or_sym0:32 = t0:32
            if chunk_or_sym0:32 >u 64 then
                chunk_or_sym0 = 64
            end
            a0 = mem32[disp + X11Display.fd]
            addr_stack @a1, frame.row_buf
            a2:32 = chunk_or_sym0:32
            a2:32 <<= 2
            invoke x11_read_exact
            if res ~= 0 then
                goto .done
            end
            rem_dw:32 -= chunk_or_sym0:32
            t0 = mem32[stack + frame.need_dw]
            t0:32 -= chunk_or_sym0:32
            mem32[stack + frame.need_dw] = t0

            // Extract col 0 and col 1 from first chunk
            a0 = mem32[stack + frame.row_buf + 0]
            t0 = 0
            if chunk_or_sym0:32 >=u 2 then
                t0 = mem32[stack + frame.row_buf + 4]
            end
            mem32[stack + frame.col1_raw] = t0

            // Convert col 0 -> chunk_or_sym0 (sym0)
            invoke x11_keysym_to_rotom
            chunk_or_sym0:32 = res:32

            // Convert col 1 -> res (sym1); if 0, uppercase 'a'..'z' or copy sym0
            a0 = mem32[stack + frame.col1_raw]
            invoke x11_keysym_to_rotom
            if res:32 == 0 then
                res:32 = chunk_or_sym0:32
                if res:32 >=u 'a' then
                    if res:32 <=u 'z' then
                        res:32 -= 32
                    end
                end
            end

            a3:32 = kc:32
            a3:32 <<= 1
            t0 = disp
            t0 += X11Display.km_syms
            mem32[t0 + a3 * 4] = chunk_or_sym0
            a3:32 += 1
            mem32[t0 + a3 * 4] = res

            // Drain any remaining dwords for this keycode if kpk > 64
        .drain_kc:
            chunk_or_sym0 = mem32[stack + frame.need_dw]
            if chunk_or_sym0:32 == 0 then
                kc:32 += 1
                goto .kc_lp
            end
            if chunk_or_sym0:32 >u 64 then
                chunk_or_sym0 = 64
            end
            a0 = mem32[disp + X11Display.fd]
            addr_stack @a1, frame.row_buf
            a2:32 = chunk_or_sym0:32
            a2:32 <<= 2
            invoke x11_read_exact
            if res ~= 0 then
                goto .done
            end
            rem_dw:32 -= chunk_or_sym0:32
            t0 = mem32[stack + frame.need_dw]
            t0:32 -= chunk_or_sym0:32
            mem32[stack + frame.need_dw] = t0
            goto .drain_kc

            // Drain any trailing reply dwords so socket stream stays synchronized
        .drain_extra:
            while rem_dw:32 ~= 0 do
                chunk_or_sym0:32 = rem_dw:32
                if chunk_or_sym0:32 >u 64 then
                    chunk_or_sym0 = 64
                end
                a0 = mem32[disp + X11Display.fd]
                addr_stack @a1, frame.row_buf
                a2:32 = chunk_or_sym0:32
                a2:32 <<= 2
                invoke x11_read_exact
                if res ~= 0 then
                    goto .done
                end
                rem_dw:32 -= chunk_or_sym0:32
            end

        .mark_valid:
            t0 = mem32[stack + frame.kpk]
            if t0:32 ~= 0 then
                t1 = 1
                mem8[disp + X11Display.keymap_valid] = t1
            end
        .done:
        end
        ret
    end

// ============================================================================
// Public API
// ============================================================================

// x11_open(arg0=X11Display*, arg1=envp, arg2=abi.DisplayOpts*) -> ret0=0 or -errno
// Allocates temporary 16 KiB setup/xauth buffer via sys_mmap_anon and munmaps before returning.
align 16
x11_open:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2
        let a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
        let t0 @ abi.t0, t1 @ abi.t1
        let res @ abi.ret0
        let disp @ abi.s0, tmp_s @ abi.s1, envp @ abi.s2, win_w @ abi.s3, win_h @ abi.s4

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, locals(setup_ptr: u64, opts_ptr: u64, setup_total: u32, d_rem: u32, v_rem: u32, pad0: u32, cookie: u8[16], disp_num: u8[16], tx: u8[256], sa: abi.SockAddrUn), align 16
            t0 = 0
            mem64[stack + frame.setup_ptr] = t0
            if a0 == 0 then
                goto .bad
            end
            if a1 == 0 then
                goto .bad
            end
            if a2 == 0 then
                goto .bad
            end

            disp = a0                           // X11Display*
            envp = a1                           // envp
            mem64[stack + frame.opts_ptr] = a2  // DisplayOpts*

            win_w = mem32[a2 + abi.DisplayOpts.width]
            if win_w:32 == 0 then
                win_w = abi.DEFAULT_WIN_W
            end
            win_h = mem32[a2 + abi.DisplayOpts.height]
            if win_h:32 == 0 then
                win_h = abi.DEFAULT_WIN_H
            end

            a0 = disp
            a1 = X11Display.SIZE
            invoke linux.mem_zero
            t0 = -1
            mem32[disp + X11Display.fd] = t0
            mem32[disp + X11Display.width] = win_w
            mem32[disp + X11Display.height] = win_h

            // 1. Parse DISPLAY from envp (find ':' then digits -> disp_num)
            a0 = envp
            addr.near @a1, x11_s_env_disp
            invoke linux.env_lookup
            if res == 0 then
                goto .no_disp
            end
            a5 = res
        .find_colon:
            t0 = mem8[a5]
            if t0:32 == 0 then
                goto .no_disp
            end
            a5 += 1
            if t0:32 ~= ':' then
                goto .find_colon
            end
            addr_stack @a4, frame.disp_num
            a3 = 0
        .cp_num:
            t0 = mem8[a5 + a3]
            if t0:32 <u '0' then
                goto .got_num
            end
            if t0:32 >u '9' then
                goto .got_num
            end
            if a3:32 >=u 10 then
                goto .got_num
            end
            mem8[a4 + a3] = t0
            a3:32 += 1
            goto .cp_num
        .got_num:
            if a3:32 == 0 then
                goto .no_disp
            end
            t0 = 0
            mem8[a4 + a3] = t0
            tmp_s:32 = a3:32                    // disp_num_len

            // 2. Connect AF_UNIX /tmp/.X11-unix/X<disp_num>
            addr_stack @a0, frame.sa
            a1 = abi.SockAddrUn.SIZE
            invoke linux.mem_zero
            t0 = abi.AF_UNIX
            mem16[stack + frame.sa + abi.SockAddrUn.sun_family] = t0
            addr_stack @a0, frame.sa + abi.SockAddrUn.sun_path
            addr.near @a1, x11_s_x11_pfx
            a2 = 16
            invoke linux.mem_copy
            addr_stack @a0, frame.sa + abi.SockAddrUn.sun_path + 16
            addr_stack @a1, frame.disp_num
            a2:32 = tmp_s:32
            invoke linux.mem_copy
            addr_stack @a0, frame.sa + abi.SockAddrUn.sun_path + 16
            t0 = 0
            mem8[a0 + tmp_s] = t0

            a0 = abi.AF_UNIX
            movi @a1, abi.SOCK_STREAM | abi.SOCK_CLOEXEC
            a2 = 0
            invoke linux.sys_socket
            if res <s 0 then
                goto .done
            end
            mem32[disp + X11Display.fd] = res

            a0:32 = res:32
            addr_stack @a1, frame.sa
            a2:32 = tmp_s:32
            a2:32 += 19                         // 2 + 16 + disp_num_len + 1
            invoke linux.sys_connect
            if res <s 0 then
                goto .fail_close
            end

            // Allocate 16 KiB temporary buffer for .Xauthority & X11 Setup Reply
            a0 = X11_SETUP_BUF_BYTES
            invoke linux.sys_mmap_anon
            if res <s 0 then
                goto .fail_close
            end
            mem64[stack + frame.setup_ptr] = res

            // 3. Load MIT-MAGIC-COOKIE-1 (reusing 16 KiB setup buffer as scratch) & send Connection Setup
            a0 = envp
            addr_stack @a1, frame.disp_num
            a2:32 = tmp_s:32
            addr_stack @a3, frame.cookie
            a4 = mem64[stack + frame.setup_ptr]
            invoke x11_load_xauth
            tmp_s:32 = res:32                   // 16 if found, 0 if none

            addr_stack @a0, frame.tx
            a1 = 64
            invoke linux.mem_zero
            t0 = 'l'                            // little-endian
            mem8[stack + frame.tx + 0] = t0
            t0 = 11                             // major = 11
            mem16[stack + frame.tx + 2] = t0
            t0 = 0                              // minor = 0
            mem16[stack + frame.tx + 4] = t0
            a2 = 12
            if tmp_s:32 ~= 0 then
                t0 = 18                         // len("MIT-MAGIC-COOKIE-1")
                mem16[stack + frame.tx + 6] = t0
                t0 = 16                         // cookie len
                mem16[stack + frame.tx + 8] = t0
                addr_stack @a0, frame.tx + 12
                addr.near @a1, x11_s_mit
                a2 = 18
                invoke linux.mem_copy           // padded to 20B (12..31)
                t0 = mem64[stack + frame.cookie + 0]
                mem64[stack + frame.tx + 32] = t0
                t0 = mem64[stack + frame.cookie + 8]
                mem64[stack + frame.tx + 40] = t0
                a2 = 48                         // 12 + 20 + 16
            end
            a0 = mem32[disp + X11Display.fd]
            addr_stack @a1, frame.tx
            invoke linux.sys_write_all
            if res <s 0 then
                goto .fail_close
            end

            // 4. Read 8-byte Setup Reply header + full body into 16 KiB setup buffer
            a0 = mem32[disp + X11Display.fd]
            a1 = mem64[stack + frame.setup_ptr]
            a2 = 8
            invoke x11_read_exact
            if res ~= 0 then
                goto .fail_close
            end
            a5 = mem64[stack + frame.setup_ptr]
            t0 = mem8[a5 + 0]
            if t0:32 ~= 1 then                  // Success
                goto .fail_io
            end
            tmp_s = mem16[a5 + 6]
            tmp_s:32 <<= 2                      // extra_bytes = dwords * 4
            t0 = X11_SETUP_BUF_BYTES - 8
            if tmp_s:32 >u t0:32 then
                goto .fail_io
            end
            a0 = mem32[disp + X11Display.fd]
            a1 = a5
            a1 += 8
            a2:32 = tmp_s:32
            invoke x11_read_exact
            if res ~= 0 then
                goto .fail_close
            end
            t0:32 = tmp_s:32
            t0:32 += 8
            mem32[stack + frame.setup_total] = t0

            // Parse Setup Reply body (header is setup[0..7], body starts at setup[8]):
            //   +12 (body+4):  rid_base (u32)
            //   +16 (body+8):  rid_mask (u32)
            //   +24 (body+16): vendor_len (u16)
            //   +26 (body+18): max_req_len (u16, in 4-byte dwords)
            //   +29 (body+21): num_formats (u8)
            //   +34 (body+26): min_keycode (u8)
            //   +35 (body+27): max_keycode (u8)
            a5 = mem64[stack + frame.setup_ptr]
            t0 = mem32[a5 + 12]
            mem32[disp + X11Display.rid_base] = t0
            t1:32 = t0:32
            t1:32 += 1
            mem32[disp + X11Display.wid] = t1
            t1:32 = t0:32
            t1:32 += 2
            mem32[disp + X11Display.gc] = t1

            t0 = mem32[a5 + 16]
            mem32[disp + X11Display.rid_mask] = t0

            t0 = mem8[a5 + 34]
            mem8[disp + X11Display.min_kc] = t0
            t0 = mem8[a5 + 35]
            mem8[disp + X11Display.max_kc] = t0

            t0 = mem16[a5 + 26]
            t1 = 4096
            if t0:32 <u t1:32 then
                t0:32 = t1:32
            end
            mem32[disp + X11Display.max_req_len] = t0

            t0 = mem16[a5 + 24]                 // vendor_len
            t0:32 += 3
            t0:32 &= -4
            t1 = mem8[a5 + 29]                  // num_formats
            t1:32 <<= 3                         // formats * 8
            a4:32 = t0:32
            a4:32 += t1:32
            a4:32 += 40                         // first SCREEN offset
            t0:32 = a4:32
            t0:32 += 40
            t1 = mem32[stack + frame.setup_total]
            if t0:32 >u t1:32 then
                goto .fail_io
            end

            a3 = a5
            a3 += a4
            t0 = mem32[a3 + 0]
            mem32[disp + X11Display.root_win] = t0
            t0 = mem32[a3 + 32]
            mem32[disp + X11Display.root_visual] = t0
            t0 = mem8[a3 + 38]
            mem32[disp + X11Display.root_depth] = t0
            t0 = mem8[a3 + 39]                  // num_allowed_depths
            mem32[stack + frame.d_rem] = t0

            // 5. Scan allowed_depths for 32-bit TrueColor ARGB visual
            //    depth==32 && class==4 && R==0x00FF0000 && G==0x0000FF00 && B==0x000000FF
            tmp_s = 0                           // argb_visual = 0 (not found)
            a4:32 += 40                         // cur = first DEPTH
            a2 = mem32[stack + frame.setup_total]
        .depth_lp:
            t0 = mem32[stack + frame.d_rem]
            if t0:32 == 0 then
                goto .scan_done
            end
            t0:32 -= 1
            mem32[stack + frame.d_rem] = t0

            t0:32 = a4:32
            t0:32 += 8
            if t0:32 >u a2:32 then
                goto .scan_done
            end
            a3 = a5
            a3 += a4
            a1 = mem8[a3 + 0]                   // depth
            t0 = mem16[a3 + 2]                  // nvisuals
            mem32[stack + frame.v_rem] = t0
            a4:32 += 8

        .vis_lp:
            t0 = mem32[stack + frame.v_rem]
            if t0:32 == 0 then
                goto .depth_lp
            end
            t0:32 -= 1
            mem32[stack + frame.v_rem] = t0

            t0:32 = a4:32
            t0:32 += 24
            if t0:32 >u a2:32 then
                goto .scan_done
            end
            if a1:32 == 32 then
                a3 = a5
                a3 += a4
                t0 = mem8[a3 + 4]
                if t0:32 == X11_VISUAL_TRUE_COLOR then
                    t0 = mem32[a3 + 8]
                    movi @t1, 0x00FF0000
                    if t0:32 == t1:32 then
                        t0 = mem32[a3 + 12]
                        t1 = 0x0000FF00
                        if t0:32 == t1:32 then
                            t0 = mem32[a3 + 16]
                            if t0:32 == 0x000000FF then
                                tmp_s = mem32[a3 + 0] // found 32-bit ARGB visual!
                                goto .scan_done
                            end
                        end
                    end
                end
            end
            a4:32 += 24
            goto .vis_lp

        .scan_done:
            if tmp_s:32 == 0 then
                goto .create_fallback
            end

            // 6a. 32-bit ARGB visual path: CreateColormap + CreateWindow(depth=32) + CreateGC
            a3 = mem32[disp + X11Display.rid_base]
            a3:32 += 3
            mem32[disp + X11Display.cmap] = a3
            mem32[disp + X11Display.win_visual] = tmp_s
            t0 = 32
            mem32[disp + X11Display.win_depth] = t0
            t0 = 1
            mem32[disp + X11Display.has_alpha] = t0

            // CreateColormap (16B at tx+0)
            t0 = X11_REQ_CREATE_COLORMAP
            mem8[stack + frame.tx + 0] = t0
            t0 = 0                              // alloc = None
            mem8[stack + frame.tx + 1] = t0
            t0 = 4                              // 4 dwords = 16B
            mem16[stack + frame.tx + 2] = t0
            mem32[stack + frame.tx + 4] = a3    // cmap_id
            t0 = mem32[disp + X11Display.root_win]
            mem32[stack + frame.tx + 8] = t0
            mem32[stack + frame.tx + 12] = tmp_s // argb_visual

            // CreateWindow (48B = 12 dwords at tx+16)
            t0 = X11_REQ_CREATE_WINDOW
            mem8[stack + frame.tx + 16] = t0
            t0 = 32
            mem8[stack + frame.tx + 17] = t0
            t0 = 12
            mem16[stack + frame.tx + 18] = t0
            t0 = mem32[disp + X11Display.wid]
            mem32[stack + frame.tx + 20] = t0
            t0 = mem32[disp + X11Display.root_win]
            mem32[stack + frame.tx + 24] = t0
            t0 = 0
            mem16[stack + frame.tx + 28] = t0   // x
            mem16[stack + frame.tx + 30] = t0   // y
            mem16[stack + frame.tx + 32] = win_w
            mem16[stack + frame.tx + 34] = win_h
            mem16[stack + frame.tx + 36] = t0   // border_width
            t0 = X11_CLASS_INPUT_OUTPUT
            mem16[stack + frame.tx + 38] = t0
            mem32[stack + frame.tx + 40] = tmp_s // visual
            t0 = X11_CW_MASK_ARGB32
            mem32[stack + frame.tx + 44] = t0
            t0 = 0
            mem32[stack + frame.tx + 48] = t0   // CWBackPixel
            mem32[stack + frame.tx + 52] = t0   // CWBorderPixel (mandatory for 32-bit!)
            movi @t0, X11_EVENT_MASK
            mem32[stack + frame.tx + 56] = t0
            mem32[stack + frame.tx + 60] = a3   // CWColormap

            // CreateGC (16B at tx+64)
            t0 = X11_REQ_CREATE_GC
            mem8[stack + frame.tx + 64] = t0
            t0 = 0
            mem8[stack + frame.tx + 65] = t0
            t0 = 4
            mem16[stack + frame.tx + 66] = t0
            t0 = mem32[disp + X11Display.gc]
            mem32[stack + frame.tx + 68] = t0
            t0 = mem32[disp + X11Display.wid]
            mem32[stack + frame.tx + 72] = t0
            t0 = 0
            mem32[stack + frame.tx + 76] = t0

            a0 = mem32[disp + X11Display.fd]
            addr_stack @a1, frame.tx
            a2 = 80                             // 16 + 48 + 16
            invoke linux.sys_write_all
            if res <s 0 then
                goto .fail_close
            end
            goto .set_props

        .create_fallback:
            // 6b. 24-bit (root_depth) fallback: CreateWindow + CreateGC
            t0 = 0
            mem32[disp + X11Display.cmap] = t0
            a3 = mem32[disp + X11Display.root_visual]
            mem32[disp + X11Display.win_visual] = a3
            a4 = mem32[disp + X11Display.root_depth]
            mem32[disp + X11Display.win_depth] = a4
            mem32[disp + X11Display.has_alpha] = t0

            // CreateWindow (40B = 10 dwords at tx+0)
            t0 = X11_REQ_CREATE_WINDOW
            mem8[stack + frame.tx + 0] = t0
            mem8[stack + frame.tx + 1] = a4
            t0 = 10
            mem16[stack + frame.tx + 2] = t0
            t0 = mem32[disp + X11Display.wid]
            mem32[stack + frame.tx + 4] = t0
            t0 = mem32[disp + X11Display.root_win]
            mem32[stack + frame.tx + 8] = t0
            t0 = 0
            mem16[stack + frame.tx + 12] = t0
            mem16[stack + frame.tx + 14] = t0
            mem16[stack + frame.tx + 16] = win_w
            mem16[stack + frame.tx + 18] = win_h
            mem16[stack + frame.tx + 20] = t0
            t0 = X11_CLASS_INPUT_OUTPUT
            mem16[stack + frame.tx + 22] = t0
            mem32[stack + frame.tx + 24] = a3   // root_visual
            t0 = X11_CW_MASK_FALLBACK
            mem32[stack + frame.tx + 28] = t0
            movi @t0, 0x0012141B
            mem32[stack + frame.tx + 32] = t0
            movi @t0, X11_EVENT_MASK
            mem32[stack + frame.tx + 36] = t0

            // CreateGC (16B at tx+40)
            t0 = X11_REQ_CREATE_GC
            mem8[stack + frame.tx + 40] = t0
            t0 = 0
            mem8[stack + frame.tx + 41] = t0
            t0 = 4
            mem16[stack + frame.tx + 42] = t0
            t0 = mem32[disp + X11Display.gc]
            mem32[stack + frame.tx + 44] = t0
            t0 = mem32[disp + X11Display.wid]
            mem32[stack + frame.tx + 48] = t0
            t0 = 0
            mem32[stack + frame.tx + 52] = t0

            a0 = mem32[disp + X11Display.fd]
            addr_stack @a1, frame.tx
            a2 = 56                             // 40 + 16
            invoke linux.sys_write_all
            if res <s 0 then
                goto .fail_close
            end

        .set_props:
            // 7. ChangeProperty WM_CLASS = "<app_id>\0<app_id>\0"
            t0 = mem64[stack + frame.opts_ptr]
            a1 = mem64[t0 + abi.DisplayOpts.app_id_cstr]
            if a1 == 0 then
                addr.near @a1, x11_s_wm_class_def
            else
                t0 = mem8[a1]
                if t0:32 == 0 then
                    addr.near @a1, x11_s_wm_class_def
                end
            end
            tmp_s = 0
            while tmp_s:32 <u 56 do
                t0 = mem8[a1 + tmp_s]
                if t0:32 == 0 then
                    break
                end
                tmp_s:32 += 1
            end
            a4:32 = tmp_s:32
            a4:32 += 1                          // single string + NUL
            a5:32 = a4:32
            a5:32 += a4:32                      // total payload = 2 * (len + 1)
            a3:32 = a5:32
            a3:32 += 3
            a3:32 &= -4                         // padded payload
            a2:32 = a3:32
            a2:32 += 24                         // total request bytes
            t0:32 = a2:32
            t0:32 >>= 2

            t1 = X11_REQ_CHANGE_PROPERTY
            mem8[stack + frame.tx + 0] = t1
            t1 = X11_PROP_MODE_REPLACE
            mem8[stack + frame.tx + 1] = t1
            mem16[stack + frame.tx + 2] = t0
            t0 = mem32[disp + X11Display.wid]
            mem32[stack + frame.tx + 4] = t0
            t0 = X11_ATOM_WM_CLASS
            mem32[stack + frame.tx + 8] = t0
            t0 = X11_ATOM_STRING
            mem32[stack + frame.tx + 12] = t0
            t0 = 8
            mem8[stack + frame.tx + 16] = t0
            t0 = 0
            mem8[stack + frame.tx + 17] = t0
            mem16[stack + frame.tx + 18] = t0
            mem32[stack + frame.tx + 20] = a5

            addr_stack @t0, frame.tx + 24
            a0 = 0
            while a0:32 <u tmp_s:32 do
                t1 = mem8[a1 + a0]
                mem8[t0 + a0] = t1
                t0 += a4
                mem8[t0 + a0] = t1
                t0 -= a4
                a0:32 += 1
            end
            t1 = 0
            mem8[t0 + tmp_s] = t1
            t0 += a4
            mem8[t0 + tmp_s] = t1
            t0 -= a4
            a0:32 = a5:32
            while a0:32 <u a3:32 do
                mem8[t0 + a0] = t1
                a0:32 += 1
            end

            a0 = mem32[disp + X11Display.fd]
            addr_stack @a1, frame.tx
            invoke linux.sys_write_all
            if res <s 0 then
                goto .fail_close
            end

            // 8. Optional WM_NAME from DisplayOpts.title_cstr
            t0 = mem64[stack + frame.opts_ptr]
            a1 = mem64[t0 + abi.DisplayOpts.title_cstr]
            if a1 ~= 0 then
                a0 = disp
                invoke x11_set_title
            end

            // 9. Intern WM_PROTOCOLS & WM_DELETE_WINDOW, set EWMH _NET_WM_WINDOW_TYPE
            a0 = mem32[disp + X11Display.fd]
            addr.near @a1, x11_s_wm_proto
            a2 = 12
            invoke x11_intern_atom
            mem32[disp + X11Display.wm_proto] = res

            a0 = mem32[disp + X11Display.fd]
            addr.near @a1, x11_s_wm_del
            a2 = 16
            invoke x11_intern_atom
            mem32[disp + X11Display.wm_delete] = res

            // Set EWMH _NET_WM_WINDOW_TYPE = _NET_WM_WINDOW_TYPE_NORMAL
            a0 = mem32[disp + X11Display.fd]
            addr.near @a1, x11_s_net_wtype
            a2 = 19
            invoke x11_intern_atom
            tmp_s:32 = res:32
            a0 = mem32[disp + X11Display.fd]
            addr.near @a1, x11_s_net_wnorm
            a2 = 26
            invoke x11_intern_atom
            if tmp_s:32 ~= 0 then
                if res:32 ~= 0 then
                    t0 = X11_REQ_CHANGE_PROPERTY
                    mem8[stack + frame.tx + 0] = t0
                    t0 = X11_PROP_MODE_REPLACE
                    mem8[stack + frame.tx + 1] = t0
                    t0 = 7
                    mem16[stack + frame.tx + 2] = t0
                    t0 = mem32[disp + X11Display.wid]
                    mem32[stack + frame.tx + 4] = t0
                    mem32[stack + frame.tx + 8] = tmp_s
                    t0 = X11_ATOM_ATOM
                    mem32[stack + frame.tx + 12] = t0
                    t0 = 32
                    mem8[stack + frame.tx + 16] = t0
                    t0 = 0
                    mem8[stack + frame.tx + 17] = t0
                    mem16[stack + frame.tx + 18] = t0
                    t0 = 1
                    mem32[stack + frame.tx + 20] = t0
                    mem32[stack + frame.tx + 24] = res
                    a0 = mem32[disp + X11Display.fd]
                    addr_stack @a1, frame.tx
                    a2 = 28
                    invoke linux.sys_write_all
                    if res <s 0 then
                        goto .fail_close
                    end
                end
            end

            // 9b. Intern EWMH window-operation atoms
            a0 = mem32[disp + X11Display.fd]
            addr.near @a1, x11_s_net_moveresize
            a2 = 18
            invoke x11_intern_atom
            mem32[disp + X11Display.atom_moveresize] = res

            a0 = mem32[disp + X11Display.fd]
            addr.near @a1, x11_s_wm_change_state
            a2 = 15
            invoke x11_intern_atom
            mem32[disp + X11Display.atom_change_state] = res

            a0 = mem32[disp + X11Display.fd]
            addr.near @a1, x11_s_net_state
            a2 = 13
            invoke x11_intern_atom
            mem32[disp + X11Display.atom_net_state] = res

            a0 = mem32[disp + X11Display.fd]
            addr.near @a1, x11_s_net_max_vert
            a2 = 28
            invoke x11_intern_atom
            mem32[disp + X11Display.atom_max_vert] = res

            a0 = mem32[disp + X11Display.fd]
            addr.near @a1, x11_s_net_max_horz
            a2 = 28
            invoke x11_intern_atom
            mem32[disp + X11Display.atom_max_horz] = res

            // Unified CSD by default; opt out via abi.DISP_OPT_SSD
            t0 = mem64[stack + frame.opts_ptr]
            t0 = mem32[t0 + abi.DisplayOpts.backend_mode]
            t0:32 &= abi.DISP_OPT_SSD
            if t0:32 ~= 0 then
                t0 = abi.WIN_STATE_FOCUSED
                mem32[disp + X11Display.win_state] = t0
            else
                t0 = abi.WIN_STATE_CSD | abi.WIN_STATE_FOCUSED
                mem32[disp + X11Display.win_state] = t0

                a0 = mem32[disp + X11Display.fd]
                addr.near @a1, x11_s_motif_hints
                a2 = 15
                invoke x11_intern_atom
                mem32[disp + X11Display.atom_motif] = res
                if res:32 ~= 0 then
                    // ChangeProperty _MOTIF_WM_HINTS = [MWM_HINTS_DECORATIONS(2), 0, 0, 0, 0] (44B = 11 dwords)
                    t0 = X11_REQ_CHANGE_PROPERTY
                    mem8[stack + frame.tx + 0] = t0
                    t0 = X11_PROP_MODE_REPLACE
                    mem8[stack + frame.tx + 1] = t0
                    t0 = 11
                    mem16[stack + frame.tx + 2] = t0
                    t0 = mem32[disp + X11Display.wid]
                    mem32[stack + frame.tx + 4] = t0
                    mem32[stack + frame.tx + 8] = res
                    mem32[stack + frame.tx + 12] = res
                    t0 = 32
                    mem8[stack + frame.tx + 16] = t0
                    t0 = 0
                    mem8[stack + frame.tx + 17] = t0
                    mem16[stack + frame.tx + 18] = t0
                    t0 = 5
                    mem32[stack + frame.tx + 20] = t0
                    t0 = X11_MWM_HINTS_DECORATIONS
                    mem32[stack + frame.tx + 24] = t0
                    t0 = 0
                    mem32[stack + frame.tx + 28] = t0
                    mem32[stack + frame.tx + 32] = t0
                    mem32[stack + frame.tx + 36] = t0
                    mem32[stack + frame.tx + 40] = t0
                    a0 = mem32[disp + X11Display.fd]
                    addr_stack @a1, frame.tx
                    a2 = 44
                    invoke linux.sys_write_all
                    if res <s 0 then
                        goto .fail_close
                    end
                end
            end

            // 9c. Request compositor backdrop blur when 32-bit ARGB is active
            //     (keep has_blur = 0 conservatively: X11 doesn't guarantee compositor honors blur)
            t0 = mem32[disp + X11Display.has_alpha]
            if t0:32 ~= 0 then
                a0 = mem32[disp + X11Display.fd]
                addr.near @a1, x11_s_kde_blur
                a2 = 30
                invoke x11_intern_atom
                if res:32 ~= 0 then
                    t0 = X11_REQ_CHANGE_PROPERTY
                    mem8[stack + frame.tx + 0] = t0
                    t0 = X11_PROP_MODE_REPLACE
                    mem8[stack + frame.tx + 1] = t0
                    t0 = 7
                    mem16[stack + frame.tx + 2] = t0
                    t0 = mem32[disp + X11Display.wid]
                    mem32[stack + frame.tx + 4] = t0
                    mem32[stack + frame.tx + 8] = res
                    t0 = X11_ATOM_CARDINAL
                    mem32[stack + frame.tx + 12] = t0
                    t0 = 32
                    mem8[stack + frame.tx + 16] = t0
                    t0 = 0
                    mem8[stack + frame.tx + 17] = t0
                    mem16[stack + frame.tx + 18] = t0
                    t0 = 1
                    mem32[stack + frame.tx + 20] = t0
                    t0 = 0
                    mem32[stack + frame.tx + 24] = t0
                    a0 = mem32[disp + X11Display.fd]
                    addr_stack @a1, frame.tx
                    a2 = 28
                    invoke linux.sys_write_all
                    if res <s 0 then
                        goto .fail_close
                    end
                end
            end

            // 10. Query live X11 keyboard mapping (GetKeyboardMapping) before MapWindow
            a0 = disp
            invoke x11_refresh_keymap

            a2 = 0
            t0 = mem32[disp + X11Display.wm_proto]
            if t0:32 ~= 0 then
                t1 = mem32[disp + X11Display.wm_delete]
                if t1:32 ~= 0 then
                    a3 = X11_REQ_CHANGE_PROPERTY
                    mem8[stack + frame.tx + 0] = a3
                    a3 = X11_PROP_MODE_REPLACE
                    mem8[stack + frame.tx + 1] = a3
                    a3 = 7
                    mem16[stack + frame.tx + 2] = a3
                    a3 = mem32[disp + X11Display.wid]
                    mem32[stack + frame.tx + 4] = a3
                    mem32[stack + frame.tx + 8] = t0
                    a3 = X11_ATOM_ATOM
                    mem32[stack + frame.tx + 12] = a3
                    a3 = 32
                    mem8[stack + frame.tx + 16] = a3
                    a3 = 0
                    mem8[stack + frame.tx + 17] = a3
                    mem16[stack + frame.tx + 18] = a3
                    a3 = 1
                    mem32[stack + frame.tx + 20] = a3
                    mem32[stack + frame.tx + 24] = t1
                    a2 = 28
                end
            end

            // MapWindow (8B = 2 dwords)
            addr_stack @t0, frame.tx
            t0 += a2
            t1 = X11_REQ_MAP_WINDOW
            mem8[t0 + 0] = t1
            t1 = 0
            mem8[t0 + 1] = t1
            t1 = 2
            mem16[t0 + 2] = t1
            t1 = mem32[disp + X11Display.wid]
            mem32[t0 + 4] = t1
            a2:32 += 8
            a0 = mem32[disp + X11Display.fd]
            addr_stack @a1, frame.tx
            invoke linux.sys_write_all
            if res <s 0 then
                goto .fail_close
            end

            res = 0
            goto .done

        .fail_io:
            res = -abi.EIO
        .fail_close:
            tmp_s = res
            a0 = disp
            invoke x11_close
            res = tmp_s
            goto .done
        .no_disp:
            res = -abi.ENOENT
            goto .done
        .bad:
            res = -abi.EINVAL
        .done:
            tmp_s = res
            a0 = mem64[stack + frame.setup_ptr]
            if a0 ~= 0 then
                a1 = X11_SETUP_BUF_BYTES
                invoke linux.sys_munmap
            end
            res = tmp_s
        end
        ret
    end

x11_s_env_disp:        byte "DISPLAY=", 0
x11_s_x11_pfx:         byte "/tmp/.X11-unix/X"
x11_s_wm_class_def:    byte "rotom", 0
x11_s_wm_proto:        byte "WM_PROTOCOLS", 0
x11_s_wm_del:          byte "WM_DELETE_WINDOW", 0
x11_s_net_wtype:       byte "_NET_WM_WINDOW_TYPE", 0
x11_s_net_wnorm:       byte "_NET_WM_WINDOW_TYPE_NORMAL", 0
x11_s_motif_hints:     byte "_MOTIF_WM_HINTS", 0
x11_s_net_moveresize:  byte "_NET_WM_MOVERESIZE", 0
x11_s_wm_change_state: byte "WM_CHANGE_STATE", 0
x11_s_net_state:       byte "_NET_WM_STATE", 0
x11_s_net_max_vert:    byte "_NET_WM_STATE_MAXIMIZED_VERT", 0
x11_s_net_max_horz:    byte "_NET_WM_STATE_MAXIMIZED_HORZ", 0
x11_s_kde_blur:        byte "_KDE_NET_WM_BLUR_BEHIND_REGION", 0

// x11_fd(arg0=X11Display*) -> ret0=i32 (-1 if null/closed)
align 16
x11_fd:
    do
        let d @ abi.arg0, res @ abi.ret0
        if d == 0 then
            res = -1
            ret
        end
        res = smem32[d + X11Display.fd]
        ret
    end

// x11_pump(arg0=X11Display*) -> ret0=0 or -errno
// Non-blocking drain of pending 32-byte X11 events using MSG_DONTWAIT into ev_ring[64].
align 16
x11_pump:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2
        let a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
        let t0 @ abi.t0, t1 @ abi.t1
        let res @ abi.ret0
        let disp @ abi.s0

        frame save abi.lr, abi.s0, locals(iov: abi.Iovec, msg: abi.Msghdr, ev: abi.InputEvent), align 16
            if a0 == 0 then
                goto .bad
            end
            disp = a0
            t0 = smem32[disp + X11Display.fd]
            if t0:32 <s 0 then
                goto .bad
            end

        .drain_lp:
            t0 = mem32[disp + X11Display.rx_len]
            t1 = 32
            t1:32 -= t0:32
            a3 = disp
            a3 += X11Display.rx_ev
            a3 += t0
            mem64[stack + frame.iov + abi.Iovec.iov_base] = a3
            mem64[stack + frame.iov + abi.Iovec.iov_len] = t1

            t0 = 0
            mem64[stack + frame.msg + abi.Msghdr.msg_name] = t0
            mem32[stack + frame.msg + abi.Msghdr.msg_namelen] = t0
            mem32[stack + frame.msg + abi.Msghdr._pad0] = t0
            addr_stack @t1, frame.iov
            mem64[stack + frame.msg + abi.Msghdr.msg_iov] = t1
            t1 = 1
            mem64[stack + frame.msg + abi.Msghdr.msg_iovlen] = t1
            mem64[stack + frame.msg + abi.Msghdr.msg_control] = t0
            mem64[stack + frame.msg + abi.Msghdr.msg_controllen] = t0
            mem32[stack + frame.msg + abi.Msghdr.msg_flags] = t0
            mem32[stack + frame.msg + abi.Msghdr._pad1] = t0

            a0 = mem32[disp + X11Display.fd]
            addr_stack @a1, frame.msg
            a2 = abi.MSG_DONTWAIT
            invoke linux.sys_recvmsg
            if res >s 0 then
                goto .got_bytes
            end
            if res == 0 then
                goto .eof
            end
            t0 = -abi.EINTR
            if res == t0 then
                goto .drain_lp
            end
            t0 = -abi.EAGAIN
            if res == t0 then
                goto .ok
            end
            goto .done

        .got_bytes:
            t0 = mem32[disp + X11Display.rx_len]
            res:32 += t0:32
            if res:32 <u 32 then
                mem32[disp + X11Display.rx_len] = res
                goto .ok
            end
            t0 = 0
            mem32[disp + X11Display.rx_len] = t0

            // Zero staging InputEvent
            mem64[stack + frame.ev + 0] = t0
            mem64[stack + frame.ev + 8] = t0
            mem64[stack + frame.ev + 16] = t0
            mem64[stack + frame.ev + 24] = t0

            t0 = mem8[disp + X11Display.rx_ev + 0]
            t0:32 &= 0x7F
            if t0:32 == X11_EVENT_KEY_PRESS then
                t1 = abi.EVF_PRESS
                mem32[stack + frame.ev + abi.InputEvent.flags] = t1
                goto .ev_key_common
            end
            if t0:32 == X11_EVENT_KEY_RELEASE then
                t1 = abi.EVF_RELEASE
                mem32[stack + frame.ev + abi.InputEvent.flags] = t1
                goto .ev_key_common
            end
            if t0:32 == X11_EVENT_BUTTON_PRESS then
                goto .ev_btn_press
            end
            if t0:32 == X11_EVENT_BUTTON_RELEASE then
                goto .ev_btn_rel
            end
            if t0:32 == X11_EVENT_MOTION_NOTIFY then
                goto .ev_motion
            end
            if t0:32 == X11_EVENT_FOCUS_IN then
                t0 = mem32[disp + X11Display.win_state]
                t0:32 |= abi.WIN_STATE_FOCUSED
                mem32[disp + X11Display.win_state] = t0
                t0 = abi.EV_FOCUS
                mem32[stack + frame.ev + abi.InputEvent.kind] = t0
                t0 = 1
                mem32[stack + frame.ev + abi.InputEvent.flags] = t0
                goto .push_it
            end
            if t0:32 == X11_EVENT_FOCUS_OUT then
                t0 = mem32[disp + X11Display.win_state]
                t0:32 &= -(abi.WIN_STATE_FOCUSED + 1)
                mem32[disp + X11Display.win_state] = t0
                t0 = abi.EV_FOCUS
                mem32[stack + frame.ev + abi.InputEvent.kind] = t0
                t0 = 0
                mem32[stack + frame.ev + abi.InputEvent.flags] = t0
                goto .push_it
            end
            if t0:32 == X11_EVENT_EXPOSE then
                t0 = mem16[disp + X11Display.rx_ev + 16]
                if t0:32 ~= 0 then
                    goto .drain_lp
                end
                t0 = abi.EV_EXPOSE
                mem32[stack + frame.ev + abi.InputEvent.kind] = t0
                goto .push_it
            end
            if t0:32 == X11_EVENT_CONFIGURE then
                goto .ev_cfg
            end
            if t0:32 == X11_EVENT_CLIENT_MESSAGE then
                t0 = mem32[disp + X11Display.wm_delete]
                if t0:32 == 0 then
                    goto .drain_lp
                end
                t1 = mem32[disp + X11Display.rx_ev + 12]
                if t0:32 ~= t1:32 then
                    goto .drain_lp
                end
                t0 = abi.EV_CLOSE
                mem32[stack + frame.ev + abi.InputEvent.kind] = t0
                goto .push_it
            end
            if t0:32 == X11_EVENT_MAPPING_NOTIFY then
                t0 = mem8[disp + X11Display.rx_ev + 4]
                if t0:32 == X11_MAPPING_KEYBOARD then
                    a0 = disp
                    invoke x11_refresh_keymap
                end
                goto .drain_lp
            end
            goto .drain_lp

        .ev_key_common:
            a3 = mem8[disp + X11Display.rx_ev + 1]
            if a3:32 <u X11_EVDEV_KEYCODE_OFFSET then
                goto .drain_lp                  // ignore invalid keycode < 8
            end
            a4:32 = a3:32
            a4:32 -= X11_EVDEV_KEYCODE_OFFSET
            t0 = abi.EV_KEY
            mem32[stack + frame.ev + abi.InputEvent.kind] = t0
            mem32[stack + frame.ev + abi.InputEvent.a] = a4
            a4 = mem16[disp + X11Display.rx_ev + 28]
            t0:32 = a4:32
            a4:32 &= 0x0F                       // Shift(1)|Caps(2)|Ctrl(4)|Alt(8)
            t0:32 &= 0x40                       // Mod4 (1<<6)
            t0:32 >>= 2                         // -> MOD_SUPER (1<<4 = 16)
            a4:32 |= t0:32
            mem32[stack + frame.ev + abi.InputEvent.b] = a4
            t0 = mem32[disp + X11Display.rx_ev + 4]
            mem64[stack + frame.ev + abi.InputEvent.time_ms] = t0

            t0 = mem8[disp + X11Display.keymap_valid]
            if t0:32 == 0 then
                goto .push_it
            end

            // Resolve via live X11 keyboard mapping: km_syms[kc * 2 + 0/1]
            a3:32 <<= 1
            t0 = disp
            t0 += X11Display.km_syms
            a5 = mem32[t0 + a3 * 4]             // base_sym
            a3:32 += 1
            t1 = mem32[t0 + a3 * 4]             // shift_sym

            // Select level: shift = (mods & MOD_SHIFT) ? 1 : 0; CapsLock XORs alphabetic base keys
            a2 = 0
            t0:32 = a4:32
            t0:32 &= abi.MOD_SHIFT
            if t0:32 ~= 0 then
                a2 = 1
            end
            t0:32 = a4:32
            t0:32 &= abi.MOD_CAPS
            if t0:32 ~= 0 then
                if a5:32 >=u 'a' then
                    if a5:32 <=u 'z' then
                        a2:32 ~= 1
                    elseif a5:32 >=u 0x00E0 then
                        if a5:32 <=u 0x00FE then
                            if a5:32 ~= 0x00F7 then
                                a2:32 ~= 1
                            end
                        end
                    end
                end
            end
            a3:32 = a5:32
            if a2:32 ~= 0 then
                if t1:32 ~= 0 then
                    a3:32 = t1:32
                end
            end
            mem32[stack + frame.ev + abi.InputEvent.c] = a3

            // Canonical QWERTY evdev for layout-independent shortcuts
            a0:32 = a5:32
            invoke xkb.xkb_sym_to_canon_evdev
            if res:32 ~= 0 then
                mem32[stack + frame.ev + abi.InputEvent.a] = res
            else
                t0 = mem32[stack + frame.ev + abi.InputEvent.c]
                t1:32 = t0:32
                t1:32 &= xkb.XKB_SP_FLAG
                if t1:32 ~= 0 then
                    t0:32 &= 0xFF
                    mem32[stack + frame.ev + abi.InputEvent.a] = t0
                end
            end
            goto .push_it

        .ev_btn_press:
            t0 = smem16[disp + X11Display.rx_ev + 20]
            mem32[disp + X11Display.last_root_x] = t0
            t0 = smem16[disp + X11Display.rx_ev + 22]
            mem32[disp + X11Display.last_root_y] = t0
            a3 = mem8[disp + X11Display.rx_ev + 1]
            if a3:32 == 4 then
                t0 = abi.EV_POINTER_AXIS
                mem32[stack + frame.ev + abi.InputEvent.kind] = t0
                t0 = -1
                mem32[stack + frame.ev + abi.InputEvent.a] = t0
                t0 = mem32[disp + X11Display.rx_ev + 4]
                mem64[stack + frame.ev + abi.InputEvent.time_ms] = t0
                goto .push_it
            end
            if a3:32 == 5 then
                t0 = abi.EV_POINTER_AXIS
                mem32[stack + frame.ev + abi.InputEvent.kind] = t0
                t0 = 1
                mem32[stack + frame.ev + abi.InputEvent.a] = t0
                t0 = mem32[disp + X11Display.rx_ev + 4]
                mem64[stack + frame.ev + abi.InputEvent.time_ms] = t0
                goto .push_it
            end
            if a3:32 <u 1 then
                goto .drain_lp
            end
            if a3:32 >u 3 then
                goto .drain_lp
            end
            t0 = abi.EVF_PRESS
            mem32[stack + frame.ev + abi.InputEvent.flags] = t0
            goto .ev_btn_common

        .ev_btn_rel:
            a3 = mem8[disp + X11Display.rx_ev + 1]
            if a3:32 <u 1 then
                goto .drain_lp
            end
            if a3:32 >u 3 then
                goto .drain_lp
            end
            t0 = abi.EVF_RELEASE
            mem32[stack + frame.ev + abi.InputEvent.flags] = t0

        .ev_btn_common:
            t0 = abi.EV_POINTER_BUTTON
            mem32[stack + frame.ev + abi.InputEvent.kind] = t0
            t0 = smem16[disp + X11Display.rx_ev + 24]
            mem32[stack + frame.ev + abi.InputEvent.a] = t0
            t0 = smem16[disp + X11Display.rx_ev + 26]
            mem32[stack + frame.ev + abi.InputEvent.b] = t0
            mem32[stack + frame.ev + abi.InputEvent.c] = a3
            t0 = mem16[disp + X11Display.rx_ev + 28]
            t1:32 = t0:32
            t0:32 &= 0x0F
            t1:32 &= 0x40
            t1:32 >>= 2
            t0:32 |= t1:32
            mem32[stack + frame.ev + abi.InputEvent.d] = t0
            t0 = mem32[disp + X11Display.rx_ev + 4]
            mem64[stack + frame.ev + abi.InputEvent.time_ms] = t0
            goto .push_it

        .ev_motion:
            t0 = abi.EV_POINTER_MOTION
            mem32[stack + frame.ev + abi.InputEvent.kind] = t0
            t0 = smem16[disp + X11Display.rx_ev + 24]
            mem32[stack + frame.ev + abi.InputEvent.a] = t0
            t0 = smem16[disp + X11Display.rx_ev + 26]
            mem32[stack + frame.ev + abi.InputEvent.b] = t0
            t0 = mem32[disp + X11Display.rx_ev + 4]
            mem64[stack + frame.ev + abi.InputEvent.time_ms] = t0
            goto .push_it

        .ev_cfg:
            t0 = mem16[disp + X11Display.rx_ev + 20]
            t1 = mem16[disp + X11Display.rx_ev + 22]
            if t0:32 == 0 then
                goto .drain_lp
            end
            if t1:32 == 0 then
                goto .drain_lp
            end
            a3 = mem32[disp + X11Display.width]
            a4 = mem32[disp + X11Display.height]
            if t0:32 == a3:32 then
                if t1:32 == a4:32 then
                    goto .drain_lp
                end
            end
            mem32[disp + X11Display.width] = t0
            mem32[disp + X11Display.height] = t1
            a3 = abi.EV_RESIZE
            mem32[stack + frame.ev + abi.InputEvent.kind] = a3
            mem32[stack + frame.ev + abi.InputEvent.a] = t0
            mem32[stack + frame.ev + abi.InputEvent.b] = t1
            a3 = 1
            mem32[stack + frame.ev + abi.InputEvent.c] = a3

        .push_it:
            a0 = disp
            addr_stack @a1, frame.ev
            invoke x11_push_ev
            goto .drain_lp

        .ok:
            res = 0
            goto .done
        .eof:
            res = -abi.EPIPE
            goto .done
        .bad:
            res = -abi.EINVAL
        .done:
        end
        ret
    end

// x11_next_event(arg0=X11Display*, arg1=abi.InputEvent* out) -> ret0=1 if popped else 0
align 16
x11_next_event:
    do
        let d @ abi.arg0, out_ev @ abi.arg1
        let idx @ abi.arg2, ptr @ abi.arg3
        let res @ abi.ret0

        if d == 0 then
            res = 0
            ret
        end
        if out_ev == 0 then
            res = 0
            ret
        end
        idx = mem32[d + X11Display.ev_count]
        if idx:32 == 0 then
            res = 0
            ret
        end
        idx = mem32[d + X11Display.ev_head]
        idx:32 &= X11_EV_RING_MASK
        idx:32 <<= 5                            // * 32
        ptr = d
        ptr += X11Display.ev_ring
        ptr += idx
        idx = mem64[ptr + 0]
        mem64[out_ev + 0] = idx
        idx = mem64[ptr + 8]
        mem64[out_ev + 8] = idx
        idx = mem64[ptr + 16]
        mem64[out_ev + 16] = idx
        idx = mem64[ptr + 24]
        mem64[out_ev + 24] = idx
        idx = mem32[d + X11Display.ev_head]
        idx:32 += 1
        idx:32 &= X11_EV_RING_MASK
        mem32[d + X11Display.ev_head] = idx
        idx = mem32[d + X11Display.ev_count]
        idx:32 -= 1
        mem32[d + X11Display.ev_count] = idx
        res = 1
        ret
    end

// x11_present(arg0=X11Display*, arg1=abi.Surface*, arg2=abi.Rect* dmg_or_null, arg3=is_opaque_u32) -> ret0=0 or -errno
// Zero-copy chunked ZPixmap PutImage over optional Y-band damage [y0, y1).
align 16
x11_present:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let t0 @ abi.t0, t1 @ abi.t1
        let res @ abi.ret0
        let disp @ abi.s0, pix @ abi.s1, surf_w @ abi.s2, y1 @ abi.s3, y0 @ abi.s4

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, locals(hdr: u8[24], rows: u32, sbytes: u32, rps: u32, stride: u32, pad0: u32), align 16
            if a0 == 0 then
                goto .bad
            end
            if a1 == 0 then
                goto .bad
            end
            disp = a0                           // X11Display*
            t0 = smem32[disp + X11Display.fd]
            if t0:32 <s 0 then
                goto .bad
            end

            pix = mem64[a1 + abi.Surface.pixels]
            if pix == 0 then
                goto .bad
            end
            surf_w = mem32[a1 + abi.Surface.width]
            y1 = mem32[a1 + abi.Surface.height]
            if surf_w:32 == 0 then
                goto .ok
            end
            if y1:32 == 0 then
                goto .ok
            end

            t0 = mem32[a1 + abi.Surface.stride_bytes]
            if t0:32 == 0 then
                t0:32 = surf_w:32
                t0:32 <<= 2
            end
            mem32[stack + frame.stride] = t0

            // Compute Y-band [y0, y1)
            y0 = 0
            if a2 ~= 0 then
                t0 = smem32[a2 + abi.Rect.h]
                if t0:32 <=s 0 then
                    goto .ok
                end
                t1 = smem32[a2 + abi.Rect.y]
                t0:32 += t1:32                  // y1 = dmg.y + dmg.h
                if t0:32 <=s 0 then
                    goto .ok
                end
                if t1:32 <s 0 then
                    t1 = 0
                end
                if t0:32 >s y1:32 then
                    t0:32 = y1:32
                end
                if t1:32 >=s t0:32 then
                    goto .ok
                end
                y0:32 = t1:32
                y1:32 = t0:32
            end

            // Advance pixel ptr to row y0: pix += y0 * stride
            t0 = y0
            t1 = mem32[stack + frame.stride]
            t0 *= t1
            pix += t0

            // Compute max_bytes = clamp(max_req_len * 4 - 24, 16360, 131072)
            res = mem32[disp + X11Display.max_req_len]
            res:32 <<= 2
            t0 = X11_MIN_PUT_BYTES + 24
            if res:32 <u t0:32 then
                res:32 = t0:32
            end
            res:32 -= 24
            movi @t0, X11_MAX_PUT_BYTES
            if res:32 >u t0:32 then
                res:32 = t0:32
            end

            // Compute rows_per_strip = max_bytes / (surf_w * 4), forced to 1 if stride != surf_w * 4
            a3:32 = surf_w:32
            a3:32 <<= 2                         // row_bytes = surf_w * 4
            t0 = mem32[stack + frame.stride]
            if a3:32 ~= t0:32 then
                res = 1
            else
                if_arch aarch64
                    udiv @res:32, @res:32, @a3:32
                elseif_arch x86
                    xor edx, edx
                    div @a3:32
                end
                if res:32 == 0 then
                    res = 1
                end
            end
            mem32[stack + frame.rps] = res

            while y0:32 <u y1:32 do
                t0 = mem32[stack + frame.rps]
                t1:32 = y1:32
                t1:32 -= y0:32
                if t0:32 >u t1:32 then
                    t0:32 = t1:32
                end
                mem32[stack + frame.rows] = t0
                t1:32 = surf_w:32
                t1:32 <<= 2                     // row_bytes
                t0:32 *= t1:32                  // strip_bytes
                mem32[stack + frame.sbytes] = t0
                t0:32 += 24
                t0:32 >>= 2                     // req_len_dwords

                t1 = X11_REQ_PUT_IMAGE
                mem8[stack + frame.hdr + 0] = t1
                t1 = X11_IMAGE_ZPIXMAP
                mem8[stack + frame.hdr + 1] = t1
                mem16[stack + frame.hdr + 2] = t0
                t1 = mem32[disp + X11Display.wid]
                mem32[stack + frame.hdr + 4] = t1
                t1 = mem32[disp + X11Display.gc]
                mem32[stack + frame.hdr + 8] = t1
                mem16[stack + frame.hdr + 12] = surf_w
                t1 = mem32[stack + frame.rows]
                mem16[stack + frame.hdr + 14] = t1
                t1 = 0
                mem16[stack + frame.hdr + 16] = t1 // dst_x = 0
                mem16[stack + frame.hdr + 18] = y0 // dst_y = cur_y
                mem8[stack + frame.hdr + 20] = t1  // left_pad = 0
                t0 = mem8[disp + X11Display.win_depth]
                mem8[stack + frame.hdr + 21] = t0
                mem16[stack + frame.hdr + 22] = t1

                a0 = mem32[disp + X11Display.fd]
                addr_stack @a1, frame.hdr
                a2 = 24
                invoke linux.sys_write_all
                if res <s 0 then
                    goto .done
                end

                a0 = mem32[disp + X11Display.fd]
                a1 = pix
                a2 = mem32[stack + frame.sbytes]
                invoke linux.sys_write_all
                if res <s 0 then
                    goto .done
                end

                t0 = mem32[stack + frame.rows]
                y0:32 += t0:32
                t1 = mem32[stack + frame.stride]
                t0 *= t1
                pix += t0
            end

        .ok:
            res = 0
            goto .done
        .bad:
            res = -abi.EINVAL
        .done:
        end
        ret
    end

// x11_set_title(arg0=X11Display*, arg1=title_cstr)
align 16
x11_set_title:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2
        let a3 @ abi.arg3, a4 @ abi.arg4
        let t0 @ abi.t0, t1 @ abi.t1
        let disp @ abi.s0, tlen @ abi.s1

        frame save abi.lr, abi.s0, abi.s1, locals(tx: u8[256]), align 16
            if a0 == 0 then
                goto .done
            end
            if a1 == 0 then
                goto .done
            end
            disp = a0
            t0 = smem32[disp + X11Display.fd]
            if t0:32 <s 0 then
                goto .done
            end

            tlen = 0
            while tlen:32 <u 224 do
                t0 = mem8[a1 + tlen]
                if t0:32 == 0 then
                    break
                end
                tlen:32 += 1
            end

            a3:32 = tlen:32
            a3:32 += 3
            a3:32 &= -4                         // padded len
            a2:32 = a3:32
            a2:32 += 24                         // total request bytes
            t0:32 = a2:32
            t0:32 >>= 2                         // dwords

            t1 = X11_REQ_CHANGE_PROPERTY
            mem8[stack + frame.tx + 0] = t1
            t1 = X11_PROP_MODE_REPLACE
            mem8[stack + frame.tx + 1] = t1
            mem16[stack + frame.tx + 2] = t0
            t0 = mem32[disp + X11Display.wid]
            mem32[stack + frame.tx + 4] = t0
            t0 = X11_ATOM_WM_NAME
            mem32[stack + frame.tx + 8] = t0
            t0 = X11_ATOM_STRING
            mem32[stack + frame.tx + 12] = t0
            t0 = 8
            mem8[stack + frame.tx + 16] = t0
            t0 = 0
            mem8[stack + frame.tx + 17] = t0
            mem16[stack + frame.tx + 18] = t0
            mem32[stack + frame.tx + 20] = tlen

            addr_stack @t0, frame.tx + 24
            a4 = 0
            while a4:32 <u tlen:32 do
                t1 = mem8[a1 + a4]
                mem8[t0 + a4] = t1
                a4:32 += 1
            end
            t1 = 0
            while a4:32 <u a3:32 do
                mem8[t0 + a4] = t1
                a4:32 += 1
            end

            a0 = mem32[disp + X11Display.fd]
            addr_stack @a1, frame.tx
            invoke linux.sys_write_all
        .done:
        end
        ret
    end

// x11_close(arg0=X11Display*)
align 16
x11_close:
    do
        let a0 @ abi.arg0, t0 @ abi.t0
        let disp @ abi.s0

        frame save abi.lr, abi.s0, align 16
            if a0 ~= 0 then
                disp = a0
                a0 = smem32[disp + X11Display.fd]
                if a0:32 >=s 0 then
                    invoke linux.sys_close
                    t0 = -1
                    mem32[disp + X11Display.fd] = t0
                end
            end
        end
        ret
    end

// x11_win_state(arg0=X11Display*) -> ret0=u32 (abi.WIN_STATE_* bitmask)
align 16
x11_win_state:
    do
        let d @ abi.arg0, res @ abi.ret0
        if d == 0 then
            res = 0
            ret
        end
        res = mem32[d + X11Display.win_state]
        ret
    end

// x11_has_blur(arg0=X11Display*) -> ret0=u32 (1 if compositor backdrop blur confirmed, else 0)
align 16
x11_has_blur:
    do
        let d @ abi.arg0, res @ abi.ret0
        if d == 0 then
            res = 0
            ret
        end
        res = mem32[d + X11Display.has_blur]
        ret
    end

// x11_window_op(arg0=X11Display*, arg1=op_u32, arg2=arg_u32) -> ret0=0 or -errno
// Dispatches EWMH _NET_WM_MOVERESIZE, WM_CHANGE_STATE (IconicState), and _NET_WM_STATE (Maximized).
align 16
x11_window_op:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2
        let a3 @ abi.arg3, a4 @ abi.arg4
        let t0 @ abi.t0, t1 @ abi.t1
        let res @ abi.ret0
        let disp @ abi.s0

        frame save abi.lr, abi.s0, locals(tx: u8[56], ev: abi.InputEvent), align 16
            if a0 == 0 then
                goto .bad
            end
            disp = a0
            t0 = smem32[disp + X11Display.fd]
            if t0:32 <s 0 then
                goto .bad
            end

            if a1:32 == abi.WIN_OP_START_MOVE then
                a3 = mem32[disp + X11Display.atom_moveresize]
                if a3:32 == 0 then
                    goto .ok
                end
                a4 = X11_MOVERESIZE_MOVE
                goto .send_moveresize
            end
            if a1:32 == abi.WIN_OP_START_RESIZE then
                a3 = mem32[disp + X11Display.atom_moveresize]
                if a3:32 == 0 then
                    goto .ok
                end
                if a2:32 == abi.EDGE_TOP_LEFT then
                    a4 = X11_MOVERESIZE_SIZE_TOPLEFT
                elseif a2:32 == abi.EDGE_TOP then
                    a4 = X11_MOVERESIZE_SIZE_TOP
                elseif a2:32 == abi.EDGE_TOP_RIGHT then
                    a4 = X11_MOVERESIZE_SIZE_TOPRIGHT
                elseif a2:32 == abi.EDGE_RIGHT then
                    a4 = X11_MOVERESIZE_SIZE_RIGHT
                elseif a2:32 == abi.EDGE_BOTTOM_RIGHT then
                    a4 = X11_MOVERESIZE_SIZE_BOTTOMRIGHT
                elseif a2:32 == abi.EDGE_BOTTOM then
                    a4 = X11_MOVERESIZE_SIZE_BOTTOM
                elseif a2:32 == abi.EDGE_BOTTOM_LEFT then
                    a4 = X11_MOVERESIZE_SIZE_BOTTOMLEFT
                elseif a2:32 == abi.EDGE_LEFT then
                    a4 = X11_MOVERESIZE_SIZE_LEFT
                else
                    goto .bad
                end
                goto .send_moveresize
            end
            if a1:32 == abi.WIN_OP_MINIMIZE then
                goto .op_minimize
            end
            if a1:32 == abi.WIN_OP_TOGGLE_MAX then
                goto .op_toggle_max
            end
            if a1:32 == abi.WIN_OP_SET_CURSOR then
                goto .ok
            end
            res = -abi.ENOSYS
            goto .done

        .send_moveresize:
            // UngrabPointer (8B at tx+0..7) so WM can acquire pointer grab
            t0 = X11_REQ_UNGRAB_POINTER
            mem8[stack + frame.tx + 0] = t0
            t0 = 0
            mem8[stack + frame.tx + 1] = t0
            t0 = 2
            mem16[stack + frame.tx + 2] = t0
            t0 = 0                              // CurrentTime
            mem32[stack + frame.tx + 4] = t0

            // SendEvent _NET_WM_MOVERESIZE ClientMessage (44B at tx+8..51)
            t0 = X11_REQ_SEND_EVENT
            mem8[stack + frame.tx + 8] = t0
            t0 = 0                              // propagate = 0
            mem8[stack + frame.tx + 9] = t0
            t0 = 11                             // 44 / 4
            mem16[stack + frame.tx + 10] = t0
            t0 = mem32[disp + X11Display.root_win]
            mem32[stack + frame.tx + 12] = t0
            movi @t0, X11_ROOT_SEND_MASK
            mem32[stack + frame.tx + 16] = t0
            t0 = X11_EVENT_CLIENT_MESSAGE
            mem8[stack + frame.tx + 20] = t0
            t0 = 32                             // format = 32
            mem8[stack + frame.tx + 21] = t0
            t0 = 0
            mem16[stack + frame.tx + 22] = t0
            t0 = mem32[disp + X11Display.wid]
            mem32[stack + frame.tx + 24] = t0
            mem32[stack + frame.tx + 28] = a3   // atom_moveresize
            t0 = mem32[disp + X11Display.last_root_x]
            mem32[stack + frame.tx + 32] = t0
            t0 = mem32[disp + X11Display.last_root_y]
            mem32[stack + frame.tx + 36] = t0
            mem32[stack + frame.tx + 40] = a4   // direction (0..8)
            t0 = 1
            mem32[stack + frame.tx + 44] = t0   // button = 1 (left)
            mem32[stack + frame.tx + 48] = t0   // source = 1 (normal app)

            a0 = mem32[disp + X11Display.fd]
            addr_stack @a1, frame.tx
            a2 = 52
            invoke linux.sys_write_all
            goto .done

        .op_minimize:
            a3 = mem32[disp + X11Display.atom_change_state]
            if a3:32 == 0 then
                goto .ok
            end
            t0 = X11_REQ_SEND_EVENT
            mem8[stack + frame.tx + 0] = t0
            t0 = 0
            mem8[stack + frame.tx + 1] = t0
            t0 = 11
            mem16[stack + frame.tx + 2] = t0
            t0 = mem32[disp + X11Display.root_win]
            mem32[stack + frame.tx + 4] = t0
            movi @t0, X11_ROOT_SEND_MASK
            mem32[stack + frame.tx + 8] = t0
            t0 = X11_EVENT_CLIENT_MESSAGE
            mem8[stack + frame.tx + 12] = t0
            t0 = 32
            mem8[stack + frame.tx + 13] = t0
            t0 = 0
            mem16[stack + frame.tx + 14] = t0
            t0 = mem32[disp + X11Display.wid]
            mem32[stack + frame.tx + 16] = t0
            mem32[stack + frame.tx + 20] = a3   // atom_change_state
            t0 = X11_ICONIC_STATE
            mem32[stack + frame.tx + 24] = t0
            t0 = 0
            mem32[stack + frame.tx + 28] = t0
            mem32[stack + frame.tx + 32] = t0
            mem32[stack + frame.tx + 36] = t0
            mem32[stack + frame.tx + 40] = t0

            a0 = mem32[disp + X11Display.fd]
            addr_stack @a1, frame.tx
            a2 = 44
            invoke linux.sys_write_all
            goto .done

        .op_toggle_max:
            a3 = mem32[disp + X11Display.atom_net_state]
            if a3:32 == 0 then
                goto .ok
            end
            t0 = X11_REQ_SEND_EVENT
            mem8[stack + frame.tx + 0] = t0
            t0 = 0
            mem8[stack + frame.tx + 1] = t0
            t0 = 11
            mem16[stack + frame.tx + 2] = t0
            t0 = mem32[disp + X11Display.root_win]
            mem32[stack + frame.tx + 4] = t0
            movi @t0, X11_ROOT_SEND_MASK
            mem32[stack + frame.tx + 8] = t0
            t0 = X11_EVENT_CLIENT_MESSAGE
            mem8[stack + frame.tx + 12] = t0
            t0 = 32
            mem8[stack + frame.tx + 13] = t0
            t0 = 0
            mem16[stack + frame.tx + 14] = t0
            t0 = mem32[disp + X11Display.wid]
            mem32[stack + frame.tx + 16] = t0
            mem32[stack + frame.tx + 20] = a3   // atom_net_state
            t0 = X11_NET_WM_STATE_TOGGLE
            mem32[stack + frame.tx + 24] = t0
            t0 = mem32[disp + X11Display.atom_max_vert]
            mem32[stack + frame.tx + 28] = t0
            t0 = mem32[disp + X11Display.atom_max_horz]
            mem32[stack + frame.tx + 32] = t0
            t0 = 1                              // source = 1 (normal app)
            mem32[stack + frame.tx + 36] = t0
            t0 = 0
            mem32[stack + frame.tx + 40] = t0

            a0 = mem32[disp + X11Display.fd]
            addr_stack @a1, frame.tx
            a2 = 44
            invoke linux.sys_write_all
            if res <s 0 then
                goto .done
            end

            t1 = mem32[disp + X11Display.win_state]
            t1:32 ~= abi.WIN_STATE_MAXIMIZED
            mem32[disp + X11Display.win_state] = t1

            t0 = 0
            mem64[stack + frame.ev + 0] = t0
            mem64[stack + frame.ev + 8] = t0
            mem64[stack + frame.ev + 16] = t0
            mem64[stack + frame.ev + 24] = t0
            t0 = abi.EV_STATE
            mem32[stack + frame.ev + abi.InputEvent.kind] = t0
            mem32[stack + frame.ev + abi.InputEvent.flags] = t1
            a0 = disp
            addr_stack @a1, frame.ev
            invoke x11_push_ev

        .ok:
            res = 0
            goto .done
        .bad:
            res = -abi.EINVAL
        .done:
        end
        ret
    end

end
