// src/wayland.asm — Layer 2: Dual-Arch Portable Native Wayland Wire-Protocol Client
// Dependencies: Layer 0 (abi.asm), Layer 1 (linux.asm, xkb.asm).
// Targets: aapcs64 (AArch64 Linux) & sysv_x64 (x86-64 Linux).
// Features:
//   - True ARGB8888 premultiplied transparency (macOS Terminal glass via null opaque region)
//   - Triple-buffered memfd wl_shm_pool + wl_buffer.release tracking
//   - Deferred xdg_surface.configure ack + xdg_wm_base.ping/pong
//   - Ordered 64-entry InputEvent FIFO with full keyboard, modifiers, repeat_info & pointer
//   - Zero fd leaks (recvmsg uses MSG_DONTWAIT|MSG_CMSG_CLOEXEC and closes all SCM_RIGHTS fds)
//   - Optional zxdg_decoration_manager_v1 SERVER_SIDE decoration

if_arch x86
    bits 64
end

import "abi.asm" as abi
import "linux.asm" as linux
import "xkb.asm" as xkb

// ============================================================================
// Wayland 1.x & xdg-shell Binary Wire Protocol Constants
// ============================================================================

// Static initial client object IDs (dynamic IDs start at WL_ID_FIRST_DYN)
WL_ID_DISPLAY    = 1
WL_ID_REGISTRY   = 2
WL_ID_SYNC_CB    = 3
WL_ID_COMPOSITOR = 4
WL_ID_SHM        = 5
WL_ID_XDG_WM     = 6
WL_ID_SURFACE    = 7
WL_ID_XDG_SURF   = 8
WL_ID_TOPLEVEL   = 9
WL_ID_FIRST_DYN  = 10

// wl_display
WL_DISPLAY_REQ_SYNC         = 0
WL_DISPLAY_REQ_GET_REGISTRY = 1
WL_DISPLAY_EV_ERROR         = 0
WL_DISPLAY_EV_DELETE_ID     = 1

// wl_registry
WL_REGISTRY_REQ_BIND        = 0
WL_REGISTRY_EV_GLOBAL       = 0

// wl_callback
WL_CALLBACK_EV_DONE         = 0

// wl_compositor & wl_region
WL_COMPOSITOR_REQ_CREATE_SURFACE = 0
WL_COMPOSITOR_REQ_CREATE_REGION  = 1
WL_REGION_REQ_DESTROY            = 0
WL_REGION_REQ_ADD                = 1

// wl_shm / wl_shm_pool / wl_buffer
WL_SHM_REQ_CREATE_POOL      = 0
WL_SHM_POOL_REQ_CREATE_BUF  = 0
WL_SHM_POOL_REQ_DESTROY     = 1
WL_BUFFER_REQ_DESTROY       = 0
WL_BUFFER_EV_RELEASE        = 0
WL_SHM_FORMAT_ARGB8888      = 0

// wl_surface
WL_SURFACE_REQ_DESTROY           = 0
WL_SURFACE_REQ_ATTACH            = 1
WL_SURFACE_REQ_DAMAGE            = 2
WL_SURFACE_REQ_FRAME             = 3
WL_SURFACE_REQ_SET_OPAQUE_REGION = 4
WL_SURFACE_REQ_COMMIT            = 6

// xdg_wm_base / xdg_surface / xdg_toplevel
XDG_WM_BASE_REQ_DESTROY             = 0
XDG_WM_BASE_REQ_GET_XDG_SURFACE     = 2
XDG_WM_BASE_REQ_PONG                = 3
XDG_WM_BASE_EV_PING                 = 0

XDG_SURFACE_REQ_DESTROY             = 0
XDG_SURFACE_REQ_GET_TOPLEVEL        = 1
XDG_SURFACE_REQ_SET_WINDOW_GEOMETRY = 3
XDG_SURFACE_REQ_ACK_CONFIGURE       = 4
XDG_SURFACE_EV_CONFIGURE            = 0

XDG_TOPLEVEL_REQ_DESTROY            = 0
XDG_TOPLEVEL_REQ_SET_TITLE          = 2
XDG_TOPLEVEL_REQ_SET_APP_ID         = 3
XDG_TOPLEVEL_REQ_MOVE               = 5
XDG_TOPLEVEL_REQ_RESIZE             = 6
XDG_TOPLEVEL_REQ_SET_MIN_SIZE       = 8
XDG_TOPLEVEL_REQ_SET_MAXIMIZED      = 9
XDG_TOPLEVEL_REQ_UNSET_MAXIMIZED    = 10
XDG_TOPLEVEL_REQ_SET_MINIMIZED      = 13
XDG_TOPLEVEL_EV_CONFIGURE           = 0
XDG_TOPLEVEL_EV_CLOSE               = 1

XDG_TOPLEVEL_STATE_MAXIMIZED        = 1
XDG_TOPLEVEL_STATE_FULLSCREEN       = 2
XDG_TOPLEVEL_STATE_ACTIVATED        = 4
XDG_TOPLEVEL_STATE_TILED_LEFT       = 5
XDG_TOPLEVEL_STATE_TILED_RIGHT      = 6
XDG_TOPLEVEL_STATE_TILED_TOP        = 7
XDG_TOPLEVEL_STATE_TILED_BOTTOM     = 8

// zxdg_decoration_manager_v1 / zxdg_toplevel_decoration_v1
ZXDG_DECOR_MGR_REQ_GET_TOPLEVEL     = 1
ZXDG_TOPLEVEL_DECOR_REQ_SET_MODE    = 1
ZXDG_TOPLEVEL_DECOR_MODE_CLIENT     = 1
ZXDG_TOPLEVEL_DECOR_MODE_SERVER     = 2

// wp_cursor_shape_manager_v1 / wp_cursor_shape_device_v1
WP_CURSOR_SHAPE_MGR_REQ_GET_POINTER = 1
WP_CURSOR_SHAPE_DEV_REQ_DESTROY     = 0
WP_CURSOR_SHAPE_DEV_REQ_SET_SHAPE   = 1

// org_kde_kwin_blur_manager / org_kde_kwin_blur
KWIN_BLUR_MGR_REQ_CREATE            = 0
KWIN_BLUR_REQ_COMMIT                = 0
KWIN_BLUR_REQ_SET_REGION            = 1
KWIN_BLUR_REQ_RELEASE               = 2

// Official wp_cursor_shape_device_v1::shape values (cursor-shape-v1.xml)
WP_CURSOR_SHAPE_DEFAULT             = 1
WP_CURSOR_SHAPE_POINTER             = 4
WP_CURSOR_SHAPE_TEXT                = 9
WP_CURSOR_SHAPE_EW_RESIZE           = 26
WP_CURSOR_SHAPE_NS_RESIZE           = 27
WP_CURSOR_SHAPE_NESW_RESIZE         = 28
WP_CURSOR_SHAPE_NWSE_RESIZE         = 29

// wl_seat / wl_pointer / wl_keyboard
WL_SEAT_REQ_GET_POINTER     = 0
WL_SEAT_REQ_GET_KEYBOARD    = 1
WL_SEAT_EV_CAPABILITIES     = 0
WL_SEAT_CAP_POINTER         = 1
WL_SEAT_CAP_KEYBOARD        = 2

WL_POINTER_EV_ENTER         = 0
WL_POINTER_EV_LEAVE         = 1
WL_POINTER_EV_MOTION        = 2
WL_POINTER_EV_BUTTON        = 3
WL_POINTER_EV_AXIS          = 4

WL_KEYBOARD_EV_KEYMAP       = 0
WL_KEYBOARD_EV_ENTER        = 1
WL_KEYBOARD_EV_LEAVE        = 2
WL_KEYBOARD_EV_KEY          = 3
WL_KEYBOARD_EV_MODIFIERS    = 4
WL_KEYBOARD_EV_REPEAT_INFO  = 5
WL_KEYBOARD_KEYMAP_FORMAT_XKB_V1 = 1

// Linux input button codes
LINUX_BTN_LEFT   = 0x110
LINUX_BTN_RIGHT  = 0x111
LINUX_BTN_MIDDLE = 0x112

// Ancillary SCM_RIGHTS single-fd layout (LP64 Linux: x86-64 & AArch64)
CMSG_LEN_FD   = 20
CMSG_SPACE_FD = 24

struct CmsghdrFd
    cmsg_len:   u64     // +0
    cmsg_level: i32     // +8
    cmsg_type:  i32     // +12
    fd:         i32     // +16
    _pad:       u32     // +20
end
assert CmsghdrFd.SIZE == 24

// ============================================================================
// WlDisplay State Struct & Flags
// ============================================================================

WL_RX_BUF_CAP   = 8192
WL_EV_RING_CAP  = 64
WL_EV_RING_MASK = 63
WL_BUF_SLOTS    = 3
WL_FD_Q_CAP     = 16
WL_FD_Q_MASK    = 15

WL_F_HAS_COMP   = 1 << 0
WL_F_HAS_SHM    = 1 << 1
WL_F_HAS_XDG    = 1 << 2
WL_F_HAS_SEAT   = 1 << 3
WL_F_SYNC_DONE  = 1 << 4
WL_F_CONFIGURED = 1 << 5
WL_F_HAS_KBD    = 1 << 6
WL_F_HAS_PTR    = 1 << 7
WL_F_HAS_DECOR  = 1 << 8
WL_F_OPEN_DONE  = 1 << 9

// Caller-owned Wayland display state (21808 bytes)
struct WlDisplay
    // Publicly documented header fields
    width:           u32            // +0    active surface width in pixels
    height:          u32            // +4    active surface height in pixels
    repeat_rate:     u32            // +8    key repeat rate (Hz, default 35)
    repeat_delay_ms: u32            // +12   key repeat delay (ms, default 300)

    // File descriptors & SHM mapping
    fd:              i32            // +16   Wayland AF_UNIX socket fd (-1 if closed)
    shm_fd:          i32            // +20   memfd_create fd (-1 if closed)
    shm_ptr:         u64            // +24   mmap base of 3 * frame_bytes SHM pool
    shm_size:        u64            // +32   total mapped SHM bytes (3 * frame_bytes)
    frame_bytes:     u64            // +40   single frame bytes = width * height * 4

    // Protocol state & flags
    flags:           u32            // +48   WL_F_* bitmask
    rx_len:          u32            // +52   unread bytes in rx_buf
    next_id:         u32            // +56   strictly monotonic Wayland new_id allocator
    last_slot:       u32            // +60   last presented SHM slot (0..2)

    // Registry global names & versions
    comp_name:       u32            // +64
    comp_ver:        u32            // +68
    shm_name:        u32            // +72
    xdg_name:        u32            // +76
    xdg_ver:         u32            // +80
    seat_name:       u32            // +84
    seat_ver:        u32            // +88
    decor_name:      u32            // +92

    // Bound dynamic object IDs
    seat_id:         u32            // +96
    kbd_id:          u32            // +100
    ptr_id:          u32            // +104
    pool_id:         u32            // +108
    buf_id:          u32[3]         // +112..123  triple-buffered wl_buffer IDs
    buf_busy:        u32[3]         // +124..135  1=compositor owns slot, 0=free

    // Deferred xdg_surface.configure & opacity tracking
    pending_serial:  u32            // +136
    pending_w:       u32            // +140
    pending_h:       u32            // +144
    cfg_pending:     u32            // +148  1 if xdg_surface.configure awaits ack on next present
    last_opaque:     u32            // +152  0=transparent, 1=opaque, 0xFFFFFFFF=unset

    // Input state
    mods:            u32            // +156  canonical MOD_* bitmask
    ptr_x:           i32            // +160  latest pointer x in window pixels
    ptr_y:           i32            // +164  latest pointer y in window pixels

    // Ordered InputEvent FIFO ring (64 * 32 = 2048 bytes)
    ev_head:         u32            // +168  consumer index
    ev_tail:         u32            // +172  producer index
    ev_ring:         u8[2048]       // +176..2223  64 x abi.InputEvent (32B each)

    // Wire RX buffer (8192 bytes)
    rx_buf:          u8[WL_RX_BUF_CAP] // +2224..10415

    // XKB keyboard state & SCM_RIGHTS fd FIFO queue
    raw_mods:         u32            // +10416 exact depressed|latched|(locked&2)
    xkb_group:        u32            // +10420 active XKB layout group
    fd_q_head:        u32            // +10424 SCM_RIGHTS fd queue consumer index
    fd_q_tail:        u32            // +10428 SCM_RIGHTS fd queue producer index
    fd_q:             i32[WL_FD_Q_CAP] // +10432..10495 received SCM_RIGHTS fds

    // Window state, pointer serials & wp_cursor_shape_v1
    win_state:        u32            // +10496 abi.WIN_STATE_* bitmask
    btn_serial:       u32            // +10500 latest wl_pointer.button serial
    ptr_enter_serial: u32            // +10504 latest wl_pointer.enter serial
    cshape_mgr_name:  u32            // +10508 global name for wp_cursor_shape_manager_v1
    cshape_mgr_id:    u32            // +10512 bound wp_cursor_shape_manager_v1 id (0 if absent)
    cshape_dev_id:    u32            // +10516 bound wp_cursor_shape_device_v1 id (0 if none)

    // Compositor backdrop blur (org_kde_kwin_blur_manager + Hyprland)
    blur_mgr_name:    u32            // +10520 global name for org_kde_kwin_blur_manager
    blur_mgr_id:      u32            // +10524 bound org_kde_kwin_blur_manager id (0 if absent)
    blur_id:          u32            // +10528 created org_kde_kwin_blur id (0 if none)
    has_blur:         u32            // +10532 1 if KWin blur active or Hyprland detected, else 0

    xkb_map:          xkb.XkbKeymap  // +10536..21807 compiled XKB keymap (11272B)
end
assert WlDisplay.SIZE == 21808
assert WlDisplay.width == 0
assert WlDisplay.height == 4
assert WlDisplay.repeat_rate == 8
assert WlDisplay.repeat_delay_ms == 12
assert WlDisplay.ev_ring == 176
assert WlDisplay.rx_buf == 2224

// ============================================================================
// Machine-Checkable Contracts (17 routines, Dual-Arch Portable)
// ============================================================================

contract wl_append_str
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.arg2, abi.arg3, abi.arg4, abi.t0, flags
    stack_max 0
    stack_net 0
end

contract wl_push_event
    inputs    abi.arg0, abi.arg1
    outputs   none
    clobbers  abi.arg2, abi.arg3, abi.t0, abi.t1, flags
    stack_max 0
    stack_net 0
end

contract wl_send_raw
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 256
    stack_net 0
end

contract wl_dispatch_one
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 384
    stack_net 0
end

contract wl_poll_internal
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 832
    stack_net 0
end

contract wl_recreate_shm
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 448
    stack_net 0
end

contract wl_open
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 1376
    stack_net 0
end

contract wl_fd
    inputs    abi.arg0
    outputs   abi.ret0
    clobbers  flags
    stack_max 0
    stack_net 0
end

contract wl_pump
    inputs    abi.arg0
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 832
    stack_net 0
end

contract wl_next_event
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.arg2, abi.arg3, flags
    stack_max 0
    stack_net 0
end

contract wl_present
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 672
    stack_net 0
end

contract wl_set_title
    inputs    abi.arg0, abi.arg1
    outputs   none
    clobbers  abi.ret0, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 448
    stack_net 0
end

contract wl_repeat_info
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   none
    clobbers  abi.t0, flags
    stack_max 0
    stack_net 0
end

contract wl_close
    inputs    abi.arg0
    outputs   none
    clobbers  abi.ret0, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 64
    stack_net 0
end

contract wl_win_state
    inputs    abi.arg0
    outputs   abi.ret0
    clobbers  flags
    stack_max 0
    stack_net 0
end

contract wl_window_op
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 320
    stack_net 0
end

contract wl_has_blur
    inputs    abi.arg0
    outputs   abi.ret0
    clobbers  flags
    stack_max 0
    stack_net 0
end

// ============================================================================
// Implementation
// ============================================================================

region text, align=16

// Internal: wl_append_str(arg0=u8* dst, arg1=cstr) -> ret0=total_wire_bytes (4 + padded_len)
// Writes Wayland wire string: u32 (len+1) + bytes + NUL + 0..3 zero pad bytes (capped at 120 chars).
wl_append_str:
    do
        let dst @ abi.arg0, src @ abi.arg1
        let slen @ abi.arg2, idx @ abi.arg3, ptr @ abi.arg4, bval @ abi.t0
        let res @ abi.ret0

        slen = 0
        while slen:32 <u 120 do
            bval = mem8[src + slen]
            if bval:32 == 0 then
                break
            end
            slen:32 += 1
        end
        bval:32 = slen:32
        bval:32 += 1
        mem32[dst] = bval

        ptr = dst
        ptr += 4
        idx = 0
        while idx:32 <u slen:32 do
            bval = mem8[src + idx]
            mem8[ptr + idx] = bval
            idx:32 += 1
        end
        bval = 0
        mem8[ptr + idx] = bval
        idx:32 += 1
        repeat
            slen:32 = idx:32
            slen:32 &= 3
            if slen:32 == 0 then
                break
            end
            mem8[ptr + idx] = bval
            idx:32 += 1
        until slen:32 == 0
        idx:32 += 4
        res:32 = idx:32
        ret
    end

// Internal: wl_push_event(arg0=WlDisplay*, arg1=abi.InputEvent* ev)
// Enqueues 32-byte InputEvent into ev_ring[64]. If full, drops oldest event so latest is preserved.
align 16
wl_push_event:
    do
        let disp @ abi.arg0, ev @ abi.arg1
        let tail @ abi.arg2, head @ abi.arg3, tmp @ abi.t0, ptr @ abi.t1

        tail = mem32[disp + WlDisplay.ev_tail]
        head = mem32[disp + WlDisplay.ev_head]
        tmp:32 = tail:32
        tmp:32 -= head:32
        if tmp:32 >=u WL_EV_RING_CAP then
            head:32 += 1
            mem32[disp + WlDisplay.ev_head] = head
        end
        ptr:32 = tail:32
        ptr:32 &= WL_EV_RING_MASK
        ptr:32 <<= 5                    // slot * 32
        ptr += disp
        ptr += WlDisplay.ev_ring

        tmp = mem64[ev + 0]
        mem64[ptr + 0] = tmp
        tmp = mem64[ev + 8]
        mem64[ptr + 8] = tmp
        tmp = mem64[ev + 16]
        mem64[ptr + 16] = tmp
        tmp = mem64[ev + 24]
        mem64[ptr + 24] = tmp

        tail:32 += 1
        mem32[disp + WlDisplay.ev_tail] = tail
        ret
    end

// Internal: wl_send_raw(arg0=sock_fd, arg1=buf, arg2=len, arg3=opt_fd_or_neg1) -> ret0=0 ok / -errno
// Sends all bytes via sendmsg(MSG_NOSIGNAL), attaching opt_fd via SCM_RIGHTS when opt_fd >= 0.
align 16
wl_send_raw:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let t0 @ abi.t0, t1 @ abi.t1
        let res @ abi.ret0
        let sock_fd @ abi.s0, cur_buf @ abi.s1, rem_len @ abi.s2, retries @ abi.s3

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, locals(iov: abi.Iovec, msg: abi.Msghdr, cmsg: CmsghdrFd, pfd: abi.PollFd), align 16
            sock_fd:32 = a0:32
            cur_buf = a1
            rem_len = a2
            mem32[stack + frame.cmsg + CmsghdrFd.fd] = a3
            retries = 40                // bounded EAGAIN poll retries

        .lp:
            if rem_len == 0 then
                goto .ok
            end
            mem64[stack + frame.iov + abi.Iovec.iov_base] = cur_buf
            mem64[stack + frame.iov + abi.Iovec.iov_len] = rem_len
            t0 = 0
            mem64[stack + frame.msg + abi.Msghdr.msg_name] = t0
            mem32[stack + frame.msg + abi.Msghdr.msg_namelen] = t0
            addr_stack @t1, frame.iov
            mem64[stack + frame.msg + abi.Msghdr.msg_iov] = t1
            t1 = 1
            mem64[stack + frame.msg + abi.Msghdr.msg_iovlen] = t1
            mem64[stack + frame.msg + abi.Msghdr.msg_control] = t0
            mem64[stack + frame.msg + abi.Msghdr.msg_controllen] = t0
            mem32[stack + frame.msg + abi.Msghdr.msg_flags] = t0

            t0 = mem32[stack + frame.cmsg + CmsghdrFd.fd]
            if t0:32 >=s 0 then
                t1 = CMSG_LEN_FD
                mem64[stack + frame.cmsg + CmsghdrFd.cmsg_len] = t1
                t1 = abi.SOL_SOCKET
                mem32[stack + frame.cmsg + CmsghdrFd.cmsg_level] = t1
                t1 = abi.SCM_RIGHTS
                mem32[stack + frame.cmsg + CmsghdrFd.cmsg_type] = t1
                addr_stack @t1, frame.cmsg
                mem64[stack + frame.msg + abi.Msghdr.msg_control] = t1
                t1 = CMSG_SPACE_FD
                mem64[stack + frame.msg + abi.Msghdr.msg_controllen] = t1
            end

            a0:32 = sock_fd:32
            addr_stack @a1, frame.msg
            a2 = abi.MSG_NOSIGNAL
            invoke linux.sys_sendmsg
            if res >s 0 then
                t0 = -1
                mem32[stack + frame.cmsg + CmsghdrFd.fd] = t0
                cur_buf += res
                rem_len -= res
                goto .lp
            end
            t0 = -abi.EINTR
            if res == t0 then
                goto .lp
            end
            t0 = -abi.EAGAIN
            if res ~= t0 then
                goto .done
            end
            if retries:32 == 0 then
                res = -abi.EAGAIN
                goto .done
            end
            retries:32 -= 1
            mem32[stack + frame.pfd + abi.PollFd.fd] = sock_fd
            t0 = abi.POLLOUT
            mem16[stack + frame.pfd + abi.PollFd.events] = t0
            t0 = 0
            mem16[stack + frame.pfd + abi.PollFd.revents] = t0
            addr_stack @a0, frame.pfd
            a1 = 1
            a2 = 50
            invoke linux.sys_poll
            t0 = -abi.EINTR
            if res == t0 then
                goto .lp
            end
            if res <s 0 then
                goto .done
            end
            t0 = mem16[stack + frame.pfd + abi.PollFd.revents]
            t0:32 &= abi.POLLERR | abi.POLLHUP
            if t0:32 == 0 then
                goto .lp
            end
            res = -abi.EPIPE
            goto .done

        .ok:
            res = 0
        .done:
        end
        ret
    end

// Internal: wl_dispatch_one(arg0=WlDisplay*, arg1=u8* msg_ptr, arg2=msg_size) -> ret0=0 ok / -errno
align 16
wl_dispatch_one:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let a4 @ abi.arg4, a5 @ abi.arg5
        let t0 @ abi.t0, t1 @ abi.t1
        let res @ abi.ret0
        let disp @ abi.s0, msg @ abi.s1, msz @ abi.s2, aux @ abi.s3

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, locals(tx: u32[8], ev: abi.InputEvent), align 16
            disp = a0
            msg = a1
            msz:32 = a2:32
            a4 = mem32[msg + 0]         // obj_id
            a5 = mem32[msg + 4]
            a5:32 &= 0xFFFF             // opcode

            // 0. wl_display (id 1): error(0) -> -EPIPE
            if a4:32 == WL_ID_DISPLAY then
                if a5:32 == 0 then
                    res = -abi.EPIPE
                    goto .done
                end
                goto .ok
            end

            // 1. wl_registry.global(name, interface_str, version)
            if a4:32 == WL_ID_REGISTRY then
                if a5:32 ~= 0 then
                    goto .ok
                end
                if msz:32 <u 20 then
                    goto .ok
                end
                aux = mem32[msg + 8]    // global name
                a3 = mem32[msg + 12]    // str_len (including NUL)
                if a3:32 == 0 then
                    goto .ok
                end
                t0:32 = a3:32
                t0:32 += 3
                t0:32 &= -4
                t0:32 += 16
                t1:32 = t0:32
                t1:32 += 4
                if t1:32 >u msz:32 then
                    goto .ok
                end
                msz = mem32[msg + t0]   // global version (saved across mem_eq)
                a0 = msg
                a0 += 16                // interface string

                // Match "wl_compositor" (14B)
                if a3:32 == 14 then
                    addr.near @a1, wl_s_comp
                    a2 = 14
                    invoke linux.mem_eq
                    if res == 0 then
                        goto .ok
                    end
                    mem32[disp + WlDisplay.comp_name] = aux
                    if msz:32 >u 4 then
                        msz = 4
                    end
                    mem32[disp + WlDisplay.comp_ver] = msz
                    t0 = mem32[disp + WlDisplay.flags]
                    t0:32 |= WL_F_HAS_COMP
                    mem32[disp + WlDisplay.flags] = t0
                    goto .ok
                end

                // Match "wl_shm" (7B)
                if a3:32 == 7 then
                    addr.near @a1, wl_s_shm
                    a2 = 7
                    invoke linux.mem_eq
                    if res == 0 then
                        goto .ok
                    end
                    mem32[disp + WlDisplay.shm_name] = aux
                    t0 = mem32[disp + WlDisplay.flags]
                    t0:32 |= WL_F_HAS_SHM
                    mem32[disp + WlDisplay.flags] = t0
                    goto .ok
                end

                // Match "xdg_wm_base" (12B)
                if a3:32 == 12 then
                    addr.near @a1, wl_s_xdg
                    a2 = 12
                    invoke linux.mem_eq
                    if res == 0 then
                        goto .ok
                    end
                    mem32[disp + WlDisplay.xdg_name] = aux
                    if msz:32 >u 2 then
                        msz = 2
                    end
                    mem32[disp + WlDisplay.xdg_ver] = msz
                    t0 = mem32[disp + WlDisplay.flags]
                    t0:32 |= WL_F_HAS_XDG
                    mem32[disp + WlDisplay.flags] = t0
                    goto .ok
                end

                // Match "wl_seat" (8B)
                if a3:32 == 8 then
                    addr.near @a1, wl_s_seat
                    a2 = 8
                    invoke linux.mem_eq
                    if res == 0 then
                        goto .ok
                    end
                    mem32[disp + WlDisplay.seat_name] = aux
                    if msz:32 >u 5 then
                        msz = 5
                    end
                    mem32[disp + WlDisplay.seat_ver] = msz
                    t0 = mem32[disp + WlDisplay.flags]
                    t0:32 |= WL_F_HAS_SEAT
                    mem32[disp + WlDisplay.flags] = t0
                    goto .ok
                end

                // Match "zxdg_decoration_manager_v1" (27B) or "wp_cursor_shape_manager_v1" (27B)
                if a3:32 == 27 then
                    addr.near @a1, wl_s_decor
                    a2 = 27
                    invoke linux.mem_eq
                    if res ~= 0 then
                        mem32[disp + WlDisplay.decor_name] = aux
                        t0 = mem32[disp + WlDisplay.flags]
                        t0:32 |= WL_F_HAS_DECOR
                        mem32[disp + WlDisplay.flags] = t0
                        goto .ok
                    end
                    a0 = msg
                    a0 += 16
                    addr.near @a1, wl_s_cshape
                    a2 = 27
                    invoke linux.mem_eq
                    if res ~= 0 then
                        mem32[disp + WlDisplay.cshape_mgr_name] = aux
                    end
                    goto .ok
                end

                // Match "org_kde_kwin_blur_manager" (26B incl. NUL)
                if a3:32 == 26 then
                    addr.near @a1, wl_s_kwin_blur
                    a2 = 26
                    invoke linux.mem_eq
                    if res ~= 0 then
                        mem32[disp + WlDisplay.blur_mgr_name] = aux
                    end
                end
                goto .ok
            end

            // 2. wl_callback.done (id 3)
            if a4:32 == WL_ID_SYNC_CB then
                t0 = mem32[disp + WlDisplay.flags]
                t0:32 |= WL_F_SYNC_DONE
                mem32[disp + WlDisplay.flags] = t0
                goto .ok
            end

            // 3. xdg_wm_base.ping(serial) -> immediately send xdg_wm_base.pong(serial)
            if a4:32 == WL_ID_XDG_WM then
                if a5:32 ~= 0 then
                    goto .ok
                end
                if msz:32 <u 12 then
                    goto .ok
                end
                t0 = WL_ID_XDG_WM
                mem32[stack + frame.tx + 0] = t0
                movi @t0, (12 << 16) | XDG_WM_BASE_REQ_PONG
                mem32[stack + frame.tx + 4] = t0
                t0 = mem32[msg + 8]
                mem32[stack + frame.tx + 8] = t0
                a0 = mem32[disp + WlDisplay.fd]
                addr_stack @a1, frame.tx
                a2 = 12
                a3 = -1
                invoke wl_send_raw
                goto .done
            end

            // 4. xdg_surface.configure(serial): deferred ack + push EV_RESIZE if size changed
            if a4:32 == WL_ID_XDG_SURF then
                if a5:32 ~= 0 then
                    goto .ok
                end
                if msz:32 <u 12 then
                    goto .ok
                end
                t0 = mem32[msg + 8]
                mem32[disp + WlDisplay.pending_serial] = t0
                t0 = 1
                mem32[disp + WlDisplay.cfg_pending] = t0
                t0 = mem32[disp + WlDisplay.flags]
                t0:32 |= WL_F_CONFIGURED
                mem32[disp + WlDisplay.flags] = t0
                t0:32 &= WL_F_OPEN_DONE
                if t0:32 == 0 then
                    goto .ok
                end
                t0 = mem32[disp + WlDisplay.pending_w]
                t1 = mem32[disp + WlDisplay.pending_h]
                if t0:32 == 0 then
                    goto .ok
                end
                if t1:32 == 0 then
                    goto .ok
                end
                a2 = mem32[disp + WlDisplay.width]
                if t0:32 == a2:32 then
                    a2 = mem32[disp + WlDisplay.height]
                    if t1:32 == a2:32 then
                        goto .ok
                    end
                end
                a2 = abi.EV_RESIZE
                mem32[stack + frame.ev + abi.InputEvent.kind] = a2
                a2 = 0
                mem32[stack + frame.ev + abi.InputEvent.flags] = a2
                mem32[stack + frame.ev + abi.InputEvent.a] = t0
                mem32[stack + frame.ev + abi.InputEvent.b] = t1
                a3 = 1
                mem32[stack + frame.ev + abi.InputEvent.c] = a3
                mem32[stack + frame.ev + abi.InputEvent.d] = a2
                mem64[stack + frame.ev + abi.InputEvent.time_ms] = a2
                a0 = disp
                addr_stack @a1, frame.ev
                invoke wl_push_event
                goto .ok
            end

            // 5. xdg_toplevel.configure(0) / close(1)
            if a4:32 == WL_ID_TOPLEVEL then
                if a5:32 == XDG_TOPLEVEL_EV_CLOSE then
                    t0 = abi.EV_CLOSE
                    mem32[stack + frame.ev + abi.InputEvent.kind] = t0
                    t0 = 0
                    mem32[stack + frame.ev + abi.InputEvent.flags] = t0
                    mem32[stack + frame.ev + abi.InputEvent.a] = t0
                    mem32[stack + frame.ev + abi.InputEvent.b] = t0
                    mem32[stack + frame.ev + abi.InputEvent.c] = t0
                    mem32[stack + frame.ev + abi.InputEvent.d] = t0
                    mem64[stack + frame.ev + abi.InputEvent.time_ms] = t0
                    a0 = disp
                    addr_stack @a1, frame.ev
                    invoke wl_push_event
                    goto .ok
                end
                if a5:32 ~= 0 then
                    goto .ok
                end
                if msz:32 <u 16 then
                    goto .ok
                end
                t0 = mem32[msg + 8]     // w (0 = keep current)
                t1 = mem32[msg + 12]    // h (0 = keep current)
                mem32[disp + WlDisplay.pending_w] = t0
                mem32[disp + WlDisplay.pending_h] = t1
                if msz:32 <u 20 then
                    goto .ok
                end
                a2 = mem32[msg + 16]    // states_byte_len
                t0:32 = msz:32
                t0:32 -= 20             // clamp to available payload bytes
                if a2:32 >u t0:32 then
                    a2:32 = t0:32
                end
                a4 = mem32[disp + WlDisplay.win_state]
                a5:32 = a4:32
                a5:32 &= abi.WIN_STATE_CSD
                a3 = 0
                a0 = msg
                a0 += 20
            .tl_st_lp:
                t0:32 = a3:32
                t0:32 += 4
                if t0:32 >u a2:32 then
                    goto .tl_st_done
                end
                t0 = mem32[a0 + a3]
                if t0:32 == XDG_TOPLEVEL_STATE_MAXIMIZED then
                    a5:32 |= abi.WIN_STATE_MAXIMIZED
                elseif t0:32 == XDG_TOPLEVEL_STATE_FULLSCREEN then
                    a5:32 |= abi.WIN_STATE_FULLSCREEN
                elseif t0:32 == XDG_TOPLEVEL_STATE_ACTIVATED then
                    a5:32 |= abi.WIN_STATE_FOCUSED
                elseif t0:32 >=u XDG_TOPLEVEL_STATE_TILED_LEFT then
                    if t0:32 <=u XDG_TOPLEVEL_STATE_TILED_BOTTOM then
                        a5:32 |= abi.WIN_STATE_TILED
                    end
                end
                a3:32 += 4
                goto .tl_st_lp
            .tl_st_done:
                if a5:32 == a4:32 then
                    goto .ok
                end
                mem32[disp + WlDisplay.win_state] = a5
                t0 = mem32[disp + WlDisplay.flags]
                t0:32 &= WL_F_OPEN_DONE
                if t0:32 == 0 then
                    goto .ok
                end
                t0 = abi.EV_STATE
                mem32[stack + frame.ev + abi.InputEvent.kind] = t0
                mem32[stack + frame.ev + abi.InputEvent.flags] = a5
                t0 = 0
                mem32[stack + frame.ev + abi.InputEvent.a] = t0
                mem32[stack + frame.ev + abi.InputEvent.b] = t0
                mem32[stack + frame.ev + abi.InputEvent.c] = t0
                mem32[stack + frame.ev + abi.InputEvent.d] = t0
                mem64[stack + frame.ev + abi.InputEvent.time_ms] = t0
                a0 = disp
                addr_stack @a1, frame.ev
                invoke wl_push_event
                goto .ok
            end

            // 6. wl_seat.capabilities(caps) -> get_keyboard & get_pointer
            t0 = mem32[disp + WlDisplay.seat_id]
            if t0:32 ~= 0 then
                if a4:32 == t0:32 then
                    if a5:32 ~= 0 then
                        goto .ok
                    end
                    if msz:32 <u 12 then
                        goto .ok
                    end
                    aux = mem32[msg + 8]        // caps
                    t1:32 = aux:32
                    t1:32 &= WL_SEAT_CAP_KEYBOARD
                    if t1:32 ~= 0 then
                        t0 = mem32[disp + WlDisplay.flags]
                        t1:32 = t0:32
                        t1:32 &= WL_F_HAS_KBD
                        if t1:32 == 0 then
                            t0:32 |= WL_F_HAS_KBD
                            mem32[disp + WlDisplay.flags] = t0
                            t0 = mem32[disp + WlDisplay.next_id]
                            mem32[disp + WlDisplay.kbd_id] = t0
                            t1:32 = t0:32
                            t1:32 += 1
                            mem32[disp + WlDisplay.next_id] = t1
                            t1 = mem32[disp + WlDisplay.seat_id]
                            mem32[stack + frame.tx + 0] = t1
                            movi @t1, (12 << 16) | WL_SEAT_REQ_GET_KEYBOARD
                            mem32[stack + frame.tx + 4] = t1
                            mem32[stack + frame.tx + 8] = t0
                            a0 = mem32[disp + WlDisplay.fd]
                            addr_stack @a1, frame.tx
                            a2 = 12
                            a3 = -1
                            invoke wl_send_raw
                            if res ~= 0 then
                                goto .done
                            end
                        end
                    else
                        t0 = mem32[disp + WlDisplay.flags]
                        t1:32 = t0:32
                        t1:32 &= WL_F_HAS_KBD
                        if t1:32 ~= 0 then
                            t0:32 &= ~WL_F_HAS_KBD
                            mem32[disp + WlDisplay.flags] = t0
                            t0 = mem32[disp + WlDisplay.kbd_id]
                            t1 = 0
                            mem32[disp + WlDisplay.kbd_id] = t1
                            mem32[disp + WlDisplay.mods] = t1
                            mem32[disp + WlDisplay.raw_mods] = t1
                            t1 = mem32[disp + WlDisplay.seat_ver]
                            if t1:32 >=u 3 then
                                if t0:32 ~= 0 then
                                    // wl_keyboard.release (opcode 0, 8 bytes)
                                    mem32[stack + frame.tx + 0] = t0
                                    movi @t1, (8 << 16) | 0
                                    mem32[stack + frame.tx + 4] = t1
                                    a0 = mem32[disp + WlDisplay.fd]
                                    addr_stack @a1, frame.tx
                                    a2 = 8
                                    a3 = -1
                                    invoke wl_send_raw
                                    if res ~= 0 then
                                        goto .done
                                    end
                                end
                            end
                        end
                    end

                    t1:32 = aux:32
                    t1:32 &= WL_SEAT_CAP_POINTER
                    if t1:32 ~= 0 then
                        t0 = mem32[disp + WlDisplay.flags]
                        t1:32 = t0:32
                        t1:32 &= WL_F_HAS_PTR
                        if t1:32 ~= 0 then
                            goto .ok
                        end
                        t0:32 |= WL_F_HAS_PTR
                        mem32[disp + WlDisplay.flags] = t0
                        t0 = mem32[disp + WlDisplay.next_id]
                        mem32[disp + WlDisplay.ptr_id] = t0
                        t1:32 = t0:32
                        t1:32 += 1
                        mem32[disp + WlDisplay.next_id] = t1
                        t1 = mem32[disp + WlDisplay.seat_id]
                        mem32[stack + frame.tx + 0] = t1
                        movi @t1, (12 << 16) | WL_SEAT_REQ_GET_POINTER
                        mem32[stack + frame.tx + 4] = t1
                        mem32[stack + frame.tx + 8] = t0
                        a0 = mem32[disp + WlDisplay.fd]
                        addr_stack @a1, frame.tx
                        a2 = 12
                        a3 = -1
                        invoke wl_send_raw
                        if res ~= 0 then
                            goto .done
                        end
                        t1 = mem32[disp + WlDisplay.cshape_mgr_id]
                        if t1:32 == 0 then
                            goto .ok
                        end
                        t0 = mem32[disp + WlDisplay.next_id]
                        mem32[disp + WlDisplay.cshape_dev_id] = t0
                        a2:32 = t0:32
                        a2:32 += 1
                        mem32[disp + WlDisplay.next_id] = a2
                        mem32[stack + frame.tx + 0] = t1
                        movi @t1, (16 << 16) | WP_CURSOR_SHAPE_MGR_REQ_GET_POINTER
                        mem32[stack + frame.tx + 4] = t1
                        mem32[stack + frame.tx + 8] = t0
                        t0 = mem32[disp + WlDisplay.ptr_id]
                        mem32[stack + frame.tx + 12] = t0
                        a0 = mem32[disp + WlDisplay.fd]
                        addr_stack @a1, frame.tx
                        a2 = 16
                        a3 = -1
                        invoke wl_send_raw
                        goto .done
                    else
                        t0 = mem32[disp + WlDisplay.flags]
                        t1:32 = t0:32
                        t1:32 &= WL_F_HAS_PTR
                        if t1:32 == 0 then
                            goto .ok
                        end
                        t0:32 &= ~WL_F_HAS_PTR
                        mem32[disp + WlDisplay.flags] = t0
                        aux = mem32[disp + WlDisplay.ptr_id]
                        t0 = 0
                        mem32[disp + WlDisplay.ptr_id] = t0
                        t0 = mem32[disp + WlDisplay.cshape_dev_id]
                        if t0:32 ~= 0 then
                            t1 = 0
                            mem32[disp + WlDisplay.cshape_dev_id] = t1
                            mem32[stack + frame.tx + 0] = t0
                            movi @t1, (8 << 16) | WP_CURSOR_SHAPE_DEV_REQ_DESTROY
                            mem32[stack + frame.tx + 4] = t1
                            a0 = mem32[disp + WlDisplay.fd]
                            addr_stack @a1, frame.tx
                            a2 = 8
                            a3 = -1
                            invoke wl_send_raw
                            if res ~= 0 then
                                goto .done
                            end
                        end
                        t0 = mem32[disp + WlDisplay.seat_ver]
                        if t0:32 <u 3 then
                            goto .ok
                        end
                        if aux:32 == 0 then
                            goto .ok
                        end
                        // wl_pointer.release (opcode 1, 8 bytes)
                        mem32[stack + frame.tx + 0] = aux
                        movi @t0, (8 << 16) | 1
                        mem32[stack + frame.tx + 4] = t0
                        a0 = mem32[disp + WlDisplay.fd]
                        addr_stack @a1, frame.tx
                        a2 = 8
                        a3 = -1
                        invoke wl_send_raw
                        goto .done
                    end
                end
            end

            // 7. wl_keyboard events: keymap(0), enter(1), leave(2), key(3), modifiers(4), repeat_info(5)
            t0 = mem32[disp + WlDisplay.kbd_id]
            if t0:32 ~= 0 then
                if a4:32 == t0:32 then
                    if a5:32 == WL_KEYBOARD_EV_KEY then
                        if msz:32 <u 24 then
                            goto .ok
                        end
                        t0 = mem32[msg + 12]    // time (u32 ms, zero-extended)
                        aux = mem32[msg + 16]   // key (evdev)
                        a2 = mem32[msg + 20]    // state (0=release, 1=press)
                        t1 = abi.EVF_RELEASE
                        if a2:32 ~= 0 then
                            t1 = abi.EVF_PRESS
                        end
                        a2 = abi.EV_KEY
                        mem32[stack + frame.ev + abi.InputEvent.kind] = a2
                        mem32[stack + frame.ev + abi.InputEvent.flags] = t1
                        mem32[stack + frame.ev + abi.InputEvent.a] = aux
                        a2 = mem32[disp + WlDisplay.mods]
                        mem32[stack + frame.ev + abi.InputEvent.b] = a2
                        a2 = 0
                        mem32[stack + frame.ev + abi.InputEvent.c] = a2
                        mem32[stack + frame.ev + abi.InputEvent.d] = a2
                        mem64[stack + frame.ev + abi.InputEvent.time_ms] = t0

                        t0 = mem32[disp + WlDisplay.xkb_map + xkb.XkbKeymap.valid]
                        if t0:32 ~= 0 then
                            // Lookup active symbol with raw XKB modifiers & group
                            a0 = WlDisplay.xkb_map
                            a0 += disp
                            a1:32 = aux:32
                            a2 = mem32[disp + WlDisplay.raw_mods]
                            a3 = mem32[disp + WlDisplay.xkb_group]
                            invoke xkb.xkb_lookup
                            msz:32 = res:32
                            mem32[stack + frame.ev + abi.InputEvent.c] = msz

                            // Lookup unmodified base symbol -> canonical QWERTY evdev for shortcuts
                            a0 = WlDisplay.xkb_map
                            a0 += disp
                            a1:32 = aux:32
                            a2 = 0
                            a3 = mem32[disp + WlDisplay.xkb_group]
                            invoke xkb.xkb_lookup
                            a0:32 = res:32
                            invoke xkb.xkb_sym_to_canon_evdev
                            if res:32 ~= 0 then
                                mem32[stack + frame.ev + abi.InputEvent.a] = res
                            else
                                t0:32 = msz:32
                                t0:32 &= xkb.XKB_SP_FLAG
                                if t0:32 ~= 0 then
                                    t0:32 = msz:32
                                    t0:32 &= 0xFF
                                    mem32[stack + frame.ev + abi.InputEvent.a] = t0
                                end
                            end
                        end
                        a0 = disp
                        addr_stack @a1, frame.ev
                        invoke wl_push_event
                        goto .ok
                    end

                    if a5:32 == WL_KEYBOARD_EV_KEYMAP then
                        if msz:32 <u 16 then
                            goto .ok
                        end
                        // Pop one SCM_RIGHTS fd from fd_q (if available)
                        t0 = mem32[disp + WlDisplay.fd_q_head]
                        t1 = mem32[disp + WlDisplay.fd_q_tail]
                        if t0:32 == t1:32 then
                            goto .ok
                        end
                        a2:32 = t0:32
                        a2:32 &= WL_FD_Q_MASK
                        a3 = WlDisplay.fd_q
                        a3 += disp
                        aux = mem32[a3 + a2 * 4]
                        t0:32 += 1
                        mem32[disp + WlDisplay.fd_q_head] = t0
                        if aux:32 <s 0 then
                            goto .ok
                        end

                        // Compile XKB v1 keymap if format == 1 and 0 < size <= 1048576
                        t0 = mem32[msg + 8]
                        if t0:32 == WL_KEYBOARD_KEYMAP_FORMAT_XKB_V1 then
                            msz = mem32[msg + 12]
                            if msz:32 ~= 0 then
                                movi @t1, 1048576
                                if msz:32 <=u t1:32 then
                                    a0 = 0
                                    a1:32 = msz:32
                                    a2 = abi.PROT_READ
                                    a3 = abi.MAP_PRIVATE
                                    a4:32 = aux:32
                                    a5 = 0
                                    invoke linux.sys_mmap
                                    t0 = -4095
                                    if res <u t0 then
                                        msg = res
                                        a0 = WlDisplay.xkb_map
                                        a0 += disp
                                        a1 = msg
                                        a2:32 = msz:32
                                        invoke xkb.xkb_compile
                                        a0 = msg
                                        a1:32 = msz:32
                                        invoke linux.sys_munmap
                                    end
                                end
                            end
                        end
                        a0:32 = aux:32
                        invoke linux.sys_close
                        goto .ok
                    end

                    if a5:32 == WL_KEYBOARD_EV_ENTER then
                        t0 = mem32[disp + WlDisplay.win_state]
                        t0:32 |= abi.WIN_STATE_FOCUSED
                        mem32[disp + WlDisplay.win_state] = t0
                        t0 = abi.EV_FOCUS
                        mem32[stack + frame.ev + abi.InputEvent.kind] = t0
                        t0 = 1
                        mem32[stack + frame.ev + abi.InputEvent.flags] = t0
                        t0 = 0
                        mem32[stack + frame.ev + abi.InputEvent.a] = t0
                        mem32[stack + frame.ev + abi.InputEvent.b] = t0
                        mem32[stack + frame.ev + abi.InputEvent.c] = t0
                        mem32[stack + frame.ev + abi.InputEvent.d] = t0
                        mem64[stack + frame.ev + abi.InputEvent.time_ms] = t0
                        a0 = disp
                        addr_stack @a1, frame.ev
                        invoke wl_push_event
                        goto .ok
                    end

                    if a5:32 == WL_KEYBOARD_EV_LEAVE then
                        // Clear modifier state on keyboard leave; window focus is governed by xdg_toplevel ACTIVATED
                        t0 = 0
                        mem32[disp + WlDisplay.mods] = t0
                        mem32[disp + WlDisplay.raw_mods] = t0
                        goto .ok
                    end

                    if a5:32 == WL_KEYBOARD_EV_MODIFIERS then
                        if msz:32 <u 28 then
                            goto .ok
                        end
                        t0 = mem32[msg + 12]    // depressed
                        t1 = mem32[msg + 16]    // latched
                        t0:32 |= t1:32
                        t1 = mem32[msg + 20]    // locked
                        t1:32 &= 2              // CapsLock bit
                        t0:32 |= t1:32          // eff = depressed | latched | (locked & 2)
                        mem32[disp + WlDisplay.raw_mods] = t0
                        t1 = mem32[msg + 24]    // group
                        mem32[disp + WlDisplay.xkb_group] = t1
                        a2:32 = t0:32
                        a2:32 &= 0x0F           // Shift(0)->1, Caps(1)->2, Ctrl(2)->4, Alt(3)->8
                        t0:32 &= 0x40           // Super/Mod4 (bit 6)
                        if t0:32 ~= 0 then
                            a2:32 |= abi.MOD_SUPER
                        end
                        mem32[disp + WlDisplay.mods] = a2
                        goto .ok
                    end

                    if a5:32 == WL_KEYBOARD_EV_REPEAT_INFO then
                        if msz:32 <u 16 then
                            goto .ok
                        end
                        t0 = mem32[msg + 8]     // rate
                        t1 = mem32[msg + 12]    // delay_ms
                        mem32[disp + WlDisplay.repeat_rate] = t0
                        mem32[disp + WlDisplay.repeat_delay_ms] = t1
                    end
                    goto .ok
                end
            end

            // 8. wl_pointer events: enter(0), leave(1), motion(2), button(3), axis(4)
            t0 = mem32[disp + WlDisplay.ptr_id]
            if t0:32 ~= 0 then
                if a4:32 == t0:32 then
                    if a5:32 == WL_POINTER_EV_MOTION then
                        if msz:32 <u 20 then
                            goto .ok
                        end
                        a2 = mem32[msg + 8]     // time (zero-extended)
                        t0 = mem32[msg + 12]    // sx (24.8)
                        t0:32 >>>= 8
                        t1 = mem32[msg + 16]    // sy (24.8)
                        t1:32 >>>= 8
                        mem32[disp + WlDisplay.ptr_x] = t0
                        mem32[disp + WlDisplay.ptr_y] = t1
                        a3 = abi.EV_POINTER_MOTION
                        mem32[stack + frame.ev + abi.InputEvent.kind] = a3
                        a3 = 0
                        mem32[stack + frame.ev + abi.InputEvent.flags] = a3
                        mem32[stack + frame.ev + abi.InputEvent.a] = t0
                        mem32[stack + frame.ev + abi.InputEvent.b] = t1
                        mem32[stack + frame.ev + abi.InputEvent.c] = a3
                        mem32[stack + frame.ev + abi.InputEvent.d] = a3
                        mem64[stack + frame.ev + abi.InputEvent.time_ms] = a2
                        a0 = disp
                        addr_stack @a1, frame.ev
                        invoke wl_push_event
                        goto .ok
                    end

                    if a5:32 == WL_POINTER_EV_BUTTON then
                        if msz:32 <u 24 then
                            goto .ok
                        end
                        t0 = mem32[msg + 8]     // serial
                        mem32[disp + WlDisplay.btn_serial] = t0
                        t1 = mem32[msg + 12]    // time (zero-extended)
                        t0 = mem32[msg + 16]    // Linux BTN_*
                        a3 = mem32[msg + 20]    // state (0=up, 1=down)
                        if t0:32 == LINUX_BTN_LEFT then
                            a2 = abi.BTN_LEFT
                        elseif t0:32 == LINUX_BTN_MIDDLE then
                            a2 = abi.BTN_MIDDLE
                        elseif t0:32 == LINUX_BTN_RIGHT then
                            a2 = abi.BTN_RIGHT
                        else
                            goto .ok
                        end
                        t0 = abi.EVF_RELEASE
                        if a3:32 ~= 0 then
                            t0 = abi.EVF_PRESS
                        end
                        a3 = abi.EV_POINTER_BUTTON
                        mem32[stack + frame.ev + abi.InputEvent.kind] = a3
                        mem32[stack + frame.ev + abi.InputEvent.flags] = t0
                        a3 = mem32[disp + WlDisplay.ptr_x]
                        mem32[stack + frame.ev + abi.InputEvent.a] = a3
                        a3 = mem32[disp + WlDisplay.ptr_y]
                        mem32[stack + frame.ev + abi.InputEvent.b] = a3
                        mem32[stack + frame.ev + abi.InputEvent.c] = a2
                        a3 = mem32[disp + WlDisplay.mods]
                        mem32[stack + frame.ev + abi.InputEvent.d] = a3
                        mem64[stack + frame.ev + abi.InputEvent.time_ms] = t1
                        a0 = disp
                        addr_stack @a1, frame.ev
                        invoke wl_push_event
                        goto .ok
                    end

                    if a5:32 == WL_POINTER_EV_AXIS then
                        if msz:32 <u 20 then
                            goto .ok
                        end
                        t0 = mem32[msg + 12]    // axis == 0 (vertical)
                        if t0:32 ~= 0 then
                            goto .ok
                        end
                        t0 = mem32[msg + 16]    // signed 24.8 value
                        if t0:32 == 0 then
                            goto .ok
                        end
                        a3 = 1
                        if t0:32 <s 0 then
                            a3 = -1
                        end
                        a2 = mem32[msg + 8]     // time (zero-extended)
                        t0 = abi.EV_POINTER_AXIS
                        mem32[stack + frame.ev + abi.InputEvent.kind] = t0
                        t0 = 0
                        mem32[stack + frame.ev + abi.InputEvent.flags] = t0
                        mem32[stack + frame.ev + abi.InputEvent.a] = a3
                        mem32[stack + frame.ev + abi.InputEvent.b] = t0
                        mem32[stack + frame.ev + abi.InputEvent.c] = t0
                        mem32[stack + frame.ev + abi.InputEvent.d] = t0
                        mem64[stack + frame.ev + abi.InputEvent.time_ms] = a2
                        a0 = disp
                        addr_stack @a1, frame.ev
                        invoke wl_push_event
                        goto .ok
                    end

                    if a5:32 == WL_POINTER_EV_ENTER then
                        if msz:32 <u 24 then
                            goto .ok
                        end
                        t0 = mem32[msg + 8]     // serial
                        mem32[disp + WlDisplay.ptr_enter_serial] = t0
                        t0 = mem32[msg + 16]
                        t0:32 >>>= 8
                        t1 = mem32[msg + 20]
                        t1:32 >>>= 8
                        mem32[disp + WlDisplay.ptr_x] = t0
                        mem32[disp + WlDisplay.ptr_y] = t1
                        a2 = abi.EV_POINTER_MOTION
                        mem32[stack + frame.ev + abi.InputEvent.kind] = a2
                        a2 = 0
                        mem32[stack + frame.ev + abi.InputEvent.flags] = a2
                        mem32[stack + frame.ev + abi.InputEvent.a] = t0
                        mem32[stack + frame.ev + abi.InputEvent.b] = t1
                        mem32[stack + frame.ev + abi.InputEvent.c] = a2
                        mem32[stack + frame.ev + abi.InputEvent.d] = a2
                        mem64[stack + frame.ev + abi.InputEvent.time_ms] = a2
                        a0 = disp
                        addr_stack @a1, frame.ev
                        invoke wl_push_event
                        goto .ok
                    end

                    if a5:32 == WL_POINTER_EV_LEAVE then
                        t0 = abi.EV_POINTER_MOTION
                        mem32[stack + frame.ev + abi.InputEvent.kind] = t0
                        t0 = 0
                        mem32[stack + frame.ev + abi.InputEvent.flags] = t0
                        t1 = -1
                        mem32[stack + frame.ev + abi.InputEvent.a] = t1
                        mem32[stack + frame.ev + abi.InputEvent.b] = t1
                        mem32[stack + frame.ev + abi.InputEvent.c] = t0
                        mem32[stack + frame.ev + abi.InputEvent.d] = t0
                        mem64[stack + frame.ev + abi.InputEvent.time_ms] = t0
                        a0 = disp
                        addr_stack @a1, frame.ev
                        invoke wl_push_event
                    end
                    goto .ok
                end
            end

            // 9. wl_buffer.release() [opcode 0, size 8] -> clear buf_busy[i]
            if a5:32 ~= 0 then
                goto .ok
            end
            if msz:32 <u 8 then
                goto .ok
            end
            a2 = 0
            a0 = disp
            a0 += WlDisplay.buf_id
            while a2:32 <u WL_BUF_SLOTS do
                t0 = mem32[a0 + a2 * 4]
                if t0:32 == a4:32 then
                    a1 = disp
                    a1 += WlDisplay.buf_busy
                    t0 = 0
                    mem32[a1 + a2 * 4] = t0
                    goto .ok
                end
                a2:32 += 1
            end

        .ok:
            res = 0
        .done:
        end
        ret
    end

wl_s_comp:      byte "wl_compositor", 0
wl_s_shm:       byte "wl_shm", 0
wl_s_xdg:       byte "xdg_wm_base", 0
wl_s_seat:      byte "wl_seat", 0
wl_s_decor:     byte "zxdg_decoration_manager_v1", 0
wl_s_cshape:    byte "wp_cursor_shape_manager_v1", 0
wl_s_kwin_blur: byte "org_kde_kwin_blur_manager", 0
wl_s_hypr_sig:  byte "HYPRLAND_INSTANCE_SIGNATURE=", 0
wl_s_memfd:     byte "rotom-shm", 0
wl_s_env_wl:    byte "WAYLAND_DISPLAY=", 0
wl_s_env_xdg:   byte "XDG_RUNTIME_DIR=", 0
wl_s_def_title: byte "Rotom", 0
wl_s_def_appid: byte "rotom", 0

// Internal: wl_poll_internal(arg0=WlDisplay*, arg1=timeout_ms) -> ret0=0 ok / -errno
// When timeout_ms > 0, waits with poll(POLLIN); always drains non-blockingly with MSG_DONTWAIT|MSG_CMSG_CLOEXEC
// and queues/closes received SCM_RIGHTS fds so keymap fds never leak.
align 16
wl_poll_internal:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let t0 @ abi.t0, t1 @ abi.t1
        let res @ abi.ret0
        let disp @ abi.s0, cmsg_len @ abi.s1, cur @ abi.s2, lim @ abi.s3, step @ abi.s4

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, locals(pfd: abi.PollFd, iov: abi.Iovec, msg: abi.Msghdr, cbuf: u8[256], ev: abi.InputEvent), align 16
            if a0 == 0 then
                goto .bad
            end
            disp = a0
            t0 = mem32[disp + WlDisplay.fd]
            if t0:32 <s 0 then
                goto .bad
            end
            if a1:32 ~= 0 then
                mem32[stack + frame.pfd + abi.PollFd.fd] = t0
                t1 = abi.POLLIN
                mem16[stack + frame.pfd + abi.PollFd.events] = t1
                t1 = 0
                mem16[stack + frame.pfd + abi.PollFd.revents] = t1
                a2:32 = a1:32           // timeout_ms
                addr_stack @a0, frame.pfd
                a1 = 1
                invoke linux.sys_poll
                if res <s 0 then
                    t0 = -abi.EINTR
                    if res == t0 then
                        goto .ok
                    end
                    goto .done
                end
                if res == 0 then
                    goto .parse
                end
                t0 = mem16[stack + frame.pfd + abi.PollFd.revents]
                t0:32 &= abi.POLLERR | abi.POLLHUP
                if t0:32 ~= 0 then
                    goto .hup
                end
            end

        .recv_lp:
            cur = mem32[disp + WlDisplay.rx_len]
            t0 = WL_RX_BUF_CAP
            t0:32 -= cur:32
            if t0:32 == 0 then
                goto .parse
            end
            t1 = disp
            t1 += WlDisplay.rx_buf
            t1 += cur
            mem64[stack + frame.iov + abi.Iovec.iov_base] = t1
            mem64[stack + frame.iov + abi.Iovec.iov_len] = t0
            t0 = 0
            mem64[stack + frame.msg + abi.Msghdr.msg_name] = t0
            mem32[stack + frame.msg + abi.Msghdr.msg_namelen] = t0
            addr_stack @t1, frame.iov
            mem64[stack + frame.msg + abi.Msghdr.msg_iov] = t1
            t1 = 1
            mem64[stack + frame.msg + abi.Msghdr.msg_iovlen] = t1
            addr_stack @t1, frame.cbuf
            mem64[stack + frame.msg + abi.Msghdr.msg_control] = t1
            t1 = 256
            mem64[stack + frame.msg + abi.Msghdr.msg_controllen] = t1
            mem32[stack + frame.msg + abi.Msghdr.msg_flags] = t0

            a0 = mem32[disp + WlDisplay.fd]
            addr_stack @a1, frame.msg
            movi @a2, abi.MSG_DONTWAIT | abi.MSG_CMSG_CLOEXEC
            invoke linux.sys_recvmsg
            if res >s 0 then
                goto .got_bytes
            end
            if res == 0 then
                goto .hup
            end
            t0 = -abi.EAGAIN
            if res == t0 then
                goto .parse
            end
            t0 = -abi.EINTR
            if res == t0 then
                goto .recv_lp
            end
            goto .done

        .got_bytes:
            t0 = mem32[disp + WlDisplay.rx_len]
            t0:32 += res:32
            mem32[disp + WlDisplay.rx_len] = t0
            // Queue ancillary SCM_RIGHTS fds (e.g. wl_keyboard.keymap) into fd_q; close on overflow.
            lim = mem64[stack + frame.msg + abi.Msghdr.msg_controllen]
            if lim <u 20 then
                goto .parse
            end
            cur = 0                     // cmsg offset
        .cmsg_lp:
            t0 = cur
            t0 += 16
            if t0 >u lim then
                goto .parse
            end
            addr_stack @a3, frame.cbuf
            a3 += cur
            cmsg_len = mem64[a3 + abi.Cmsghdr.cmsg_len]
            if cmsg_len <u 16 then
                goto .parse
            end
            t0 = cur
            t0 += cmsg_len
            if t0 >u lim then
                goto .parse
            end
            t0 = mem32[a3 + abi.Cmsghdr.cmsg_level]
            if t0:32 ~= abi.SOL_SOCKET then
                goto .cmsg_nx
            end
            t0 = mem32[a3 + abi.Cmsghdr.cmsg_type]
            if t0:32 ~= abi.SCM_RIGHTS then
                goto .cmsg_nx
            end
            step = 16                   // fd byte offset inside cmsg
        .fd_lp:
            t0 = step
            t0 += 4
            if t0 >u cmsg_len then
                goto .cmsg_nx
            end
            addr_stack @a3, frame.cbuf
            a3 += cur
            a0 = mem32[a3 + step]
            t0 = mem32[disp + WlDisplay.fd_q_tail]
            t1 = mem32[disp + WlDisplay.fd_q_head]
            a2:32 = t0:32
            a2:32 -= t1:32
            if a2:32 >=u WL_FD_Q_CAP then
                invoke linux.sys_close
            else
                a2:32 = t0:32
                a2:32 &= WL_FD_Q_MASK
                a3 = WlDisplay.fd_q
                a3 += disp
                mem32[a3 + a2 * 4] = a0
                t0:32 += 1
                mem32[disp + WlDisplay.fd_q_tail] = t0
            end
            step += 4
            goto .fd_lp
        .cmsg_nx:
            cmsg_len += 7
            cmsg_len &= -8
            cur += cmsg_len
            goto .cmsg_lp

        .parse:
            cur = 0                     // cursor inside rx_buf
            lim = mem32[disp + WlDisplay.rx_len]
        .msg_lp:
            t0:32 = lim:32
            t0:32 -= cur:32
            if t0:32 <u 8 then
                goto .compact
            end
            a1 = disp
            a1 += WlDisplay.rx_buf
            a1 += cur
            step = mem32[a1 + 4]
            step:32 >>= 16              // msg_size
            if step:32 <u 8 then
                goto .hup
            end
            if step:32 >u t0:32 then
                goto .compact
            end
            a0 = disp
            a2:32 = step:32
            invoke wl_dispatch_one
            if res ~= 0 then
                goto .done
            end
            cur:32 += step:32
            goto .msg_lp

        .compact:
            t0:32 = lim:32
            t0:32 -= cur:32
            mem32[disp + WlDisplay.rx_len] = t0
            if cur:32 == 0 then
                goto .ok
            end
            if t0:32 == 0 then
                goto .recv_lp
            end
            a0 = disp
            a0 += WlDisplay.rx_buf
            a1 = a0
            a1 += cur
            a2:32 = t0:32
            invoke linux.mem_copy
            goto .recv_lp

        .ok:
            res = 0
            goto .done
        .hup:
            t0 = abi.EV_CLOSE
            mem32[stack + frame.ev + abi.InputEvent.kind] = t0
            t0 = 0
            mem32[stack + frame.ev + abi.InputEvent.flags] = t0
            mem32[stack + frame.ev + abi.InputEvent.a] = t0
            mem32[stack + frame.ev + abi.InputEvent.b] = t0
            mem32[stack + frame.ev + abi.InputEvent.c] = t0
            mem32[stack + frame.ev + abi.InputEvent.d] = t0
            mem64[stack + frame.ev + abi.InputEvent.time_ms] = t0
            a0 = disp
            addr_stack @a1, frame.ev
            invoke wl_push_event
            res = -abi.EPIPE
            goto .done
        .bad:
            res = -abi.EINVAL
        .done:
        end
        ret
    end

// Internal: wl_recreate_shm(arg0=WlDisplay*, arg1=new_w, arg2=new_h) -> ret0=0 ok / -errno
// Destroys old triple-buffered SHM pool/buffers and allocates a new ARGB8888 3-slot pool.
align 16
wl_recreate_shm:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let a4 @ abi.arg4, a5 @ abi.arg5
        let t0 @ abi.t0, t1 @ abi.t1
        let res @ abi.ret0
        let disp @ abi.s0, shm_sz @ abi.s1, pool_id @ abi.s2, new_w @ abi.s3, new_h @ abi.s4

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, locals(tx: u32[32]), align 16
            if a0 == 0 then
                goto .bad
            end
            if a1:32 == 0 then
                goto .bad
            end
            if a2:32 == 0 then
                goto .bad
            end
            t0 = 8192
            if a1:32 >u t0:32 then
                goto .bad
            end
            if a2:32 >u t0:32 then
                goto .bad
            end
            disp = a0
            new_w:32 = a1:32
            new_h:32 = a2:32

            // Destroy old wl_buffer[0..2] + wl_shm_pool if active
            t0 = mem32[disp + WlDisplay.pool_id]
            if t0:32 ~= 0 then
                movi @t1, (8 << 16) | WL_BUFFER_REQ_DESTROY
                t0 = mem32[disp + WlDisplay.buf_id + 0]
                mem32[stack + frame.tx + 0] = t0
                mem32[stack + frame.tx + 4] = t1
                t0 = mem32[disp + WlDisplay.buf_id + 4]
                mem32[stack + frame.tx + 8] = t0
                mem32[stack + frame.tx + 12] = t1
                t0 = mem32[disp + WlDisplay.buf_id + 8]
                mem32[stack + frame.tx + 16] = t0
                mem32[stack + frame.tx + 20] = t1
                t0 = mem32[disp + WlDisplay.pool_id]
                mem32[stack + frame.tx + 24] = t0
                movi @t1, (8 << 16) | WL_SHM_POOL_REQ_DESTROY
                mem32[stack + frame.tx + 28] = t1
                a0 = mem32[disp + WlDisplay.fd]
                addr_stack @a1, frame.tx
                a2 = 32
                a3 = -1
                invoke wl_send_raw
                t0 = 0
                mem32[disp + WlDisplay.pool_id] = t0
                mem32[disp + WlDisplay.buf_id + 0] = t0
                mem32[disp + WlDisplay.buf_id + 4] = t0
                mem32[disp + WlDisplay.buf_id + 8] = t0
                mem32[disp + WlDisplay.buf_busy + 0] = t0
                mem32[disp + WlDisplay.buf_busy + 4] = t0
                mem32[disp + WlDisplay.buf_busy + 8] = t0
            end

            // Unmap old SHM pool
            a0 = mem64[disp + WlDisplay.shm_ptr]
            if a0 ~= 0 then
                a1 = mem64[disp + WlDisplay.shm_size]
                invoke linux.sys_munmap
                t0 = 0
                mem64[disp + WlDisplay.shm_ptr] = t0
                mem64[disp + WlDisplay.shm_size] = t0
            end

            // Close old SHM fd
            a0 = mem32[disp + WlDisplay.shm_fd]
            if a0:32 >=s 0 then
                invoke linux.sys_close
                t0 = -1
                mem32[disp + WlDisplay.shm_fd] = t0
            end

            // Allocate new triple-buffered SHM pool
            mem32[disp + WlDisplay.width] = new_w
            mem32[disp + WlDisplay.height] = new_h
            t0 = 2
            mem32[disp + WlDisplay.last_slot] = t0

            t0:32 = new_w:32
            t0 *= new_h
            t0 <<= 2                    // frame_bytes = w * h * 4
            mem64[disp + WlDisplay.frame_bytes] = t0
            shm_sz = t0
            shm_sz += t0
            shm_sz += t0                // shm_size = 3 * frame_bytes
            mem64[disp + WlDisplay.shm_size] = shm_sz

            addr.near @a0, wl_s_memfd
            a1 = abi.MFD_CLOEXEC
            invoke linux.sys_memfd_create
            if res <s 0 then
                goto .done
            end
            mem32[disp + WlDisplay.shm_fd] = res

            a0:32 = res:32
            a1 = shm_sz
            invoke linux.sys_ftruncate
            if res <s 0 then
                goto .done
            end

            a0 = 0
            a1 = shm_sz
            a2 = abi.PROT_READ | abi.PROT_WRITE
            a3 = abi.MAP_SHARED
            a4 = mem32[disp + WlDisplay.shm_fd]
            a5 = 0
            invoke linux.sys_mmap
            t0 = -4095
            if res >=u t0 then
                res = -abi.ENOMEM
                goto .done
            end
            mem64[disp + WlDisplay.shm_ptr] = res

            // Allocate strictly monotonic IDs: pool_id, buf_id[0..2]
            pool_id = mem32[disp + WlDisplay.next_id]
            mem32[disp + WlDisplay.pool_id] = pool_id
            t0:32 = pool_id:32
            t0:32 += 1
            mem32[disp + WlDisplay.buf_id + 0] = t0
            t0:32 += 1
            mem32[disp + WlDisplay.buf_id + 4] = t0
            t0:32 += 1
            mem32[disp + WlDisplay.buf_id + 8] = t0
            t0:32 += 1
            mem32[disp + WlDisplay.next_id] = t0
            t0 = 0
            mem32[disp + WlDisplay.buf_busy + 0] = t0
            mem32[disp + WlDisplay.buf_busy + 4] = t0
            mem32[disp + WlDisplay.buf_busy + 8] = t0

            // wl_shm.create_pool(pool_id, shm_fd via SCM_RIGHTS, shm_size)
            t0 = WL_ID_SHM
            mem32[stack + frame.tx + 0] = t0
            movi @t0, (16 << 16) | WL_SHM_REQ_CREATE_POOL
            mem32[stack + frame.tx + 4] = t0
            mem32[stack + frame.tx + 8] = pool_id
            mem32[stack + frame.tx + 12] = shm_sz
            a0 = mem32[disp + WlDisplay.fd]
            addr_stack @a1, frame.tx
            a2 = 16
            a3 = mem32[disp + WlDisplay.shm_fd]
            invoke wl_send_raw
            if res ~= 0 then
                goto .done
            end

            // Create 3 ARGB8888 wl_buffer objects at offsets 0, frame_bytes, 2*frame_bytes (96B)
            shm_sz:32 = new_w:32
            shm_sz:32 <<= 2             // stride = w * 4
            a4 = mem64[disp + WlDisplay.frame_bytes]
            a5 = a4
            a5 += a4                    // 2 * frame_bytes
            movi @t1, (32 << 16) | WL_SHM_POOL_REQ_CREATE_BUF

            // Slot 0 (offset 0)
            mem32[stack + frame.tx + 0] = pool_id
            mem32[stack + frame.tx + 4] = t1
            t0 = mem32[disp + WlDisplay.buf_id + 0]
            mem32[stack + frame.tx + 8] = t0
            t0 = 0
            mem32[stack + frame.tx + 12] = t0
            mem32[stack + frame.tx + 16] = new_w
            mem32[stack + frame.tx + 20] = new_h
            mem32[stack + frame.tx + 24] = shm_sz
            mem32[stack + frame.tx + 28] = t0   // WL_SHM_FORMAT_ARGB8888 == 0

            // Slot 1 (offset frame_bytes)
            mem32[stack + frame.tx + 32] = pool_id
            mem32[stack + frame.tx + 36] = t1
            t0 = mem32[disp + WlDisplay.buf_id + 4]
            mem32[stack + frame.tx + 40] = t0
            mem32[stack + frame.tx + 44] = a4
            mem32[stack + frame.tx + 48] = new_w
            mem32[stack + frame.tx + 52] = new_h
            mem32[stack + frame.tx + 56] = shm_sz
            t0 = WL_SHM_FORMAT_ARGB8888
            mem32[stack + frame.tx + 60] = t0

            // Slot 2 (offset 2 * frame_bytes)
            mem32[stack + frame.tx + 64] = pool_id
            mem32[stack + frame.tx + 68] = t1
            t0 = mem32[disp + WlDisplay.buf_id + 8]
            mem32[stack + frame.tx + 72] = t0
            mem32[stack + frame.tx + 76] = a5
            mem32[stack + frame.tx + 80] = new_w
            mem32[stack + frame.tx + 84] = new_h
            mem32[stack + frame.tx + 88] = shm_sz
            t0 = WL_SHM_FORMAT_ARGB8888
            mem32[stack + frame.tx + 92] = t0

            a0 = mem32[disp + WlDisplay.fd]
            addr_stack @a1, frame.tx
            a2 = 96
            a3 = -1
            invoke wl_send_raw
            goto .done

        .bad:
            res = -abi.EINVAL
        .done:
        end
        ret
    end

// ============================================================================
// Public API
// ============================================================================

// wl_open(arg0=WlDisplay*, arg1=envp, arg2=abi.DisplayOpts*) -> ret0=0 ok / -errno
align 16
wl_open:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let a4 @ abi.arg4, a5 @ abi.arg5
        let t0 @ abi.t0, t1 @ abi.t1
        let res @ abi.ret0
        let disp @ abi.s0, tmp_s @ abi.s1, env_p @ abi.s2, win_w @ abi.s3, win_h @ abi.s4

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, locals(title_p: u64, appid_p: u64, bg_alpha: u32, backend_mode: u32, tx: u8[256], sa: abi.SockAddrUn), align 16
            if a0 == 0 then
                goto .bad
            end
            if a1 == 0 then
                goto .bad
            end
            if a2 == 0 then
                goto .bad
            end
            disp = a0
            env_p = a1                  // envp
            t0 = mem32[a2 + abi.DisplayOpts.backend_mode]
            mem32[stack + frame.backend_mode] = t0
            win_w = mem32[a2 + abi.DisplayOpts.width]
            if win_w:32 == 0 then
                win_w = abi.DEFAULT_WIN_W
            end
            win_h = mem32[a2 + abi.DisplayOpts.height]
            if win_h:32 == 0 then
                win_h = abi.DEFAULT_WIN_H
            end
            t0 = mem32[a2 + abi.DisplayOpts.bg_alpha]
            mem32[stack + frame.bg_alpha] = t0
            t0 = mem64[a2 + abi.DisplayOpts.title_cstr]
            mem64[stack + frame.title_p] = t0
            t0 = mem64[a2 + abi.DisplayOpts.app_id_cstr]
            mem64[stack + frame.appid_p] = t0

            // Zero WlDisplay and initialize defaults
            a0 = disp
            a1 = WlDisplay.SIZE
            invoke linux.mem_zero
            mem32[disp + WlDisplay.width] = win_w
            mem32[disp + WlDisplay.height] = win_h
            t0 = 35
            mem32[disp + WlDisplay.repeat_rate] = t0
            t0 = 300
            mem32[disp + WlDisplay.repeat_delay_ms] = t0
            t0 = -1
            mem32[disp + WlDisplay.fd] = t0
            mem32[disp + WlDisplay.shm_fd] = t0
            t0 = WL_ID_FIRST_DYN
            mem32[disp + WlDisplay.next_id] = t0
            t0 = 2
            mem32[disp + WlDisplay.last_slot] = t0
            movi @t0, 0xFFFFFFFF
            mem32[disp + WlDisplay.last_opaque] = t0
            t0 = abi.WIN_STATE_CSD | abi.WIN_STATE_FOCUSED
            t1 = mem32[stack + frame.backend_mode]
            t1:32 &= abi.DISP_OPT_SSD
            if t1:32 ~= 0 then
                t0 = abi.WIN_STATE_FOCUSED
            end
            mem32[disp + WlDisplay.win_state] = t0

            // Detect Hyprland compositor for native backdrop blur
            a0 = env_p
            addr.near @a1, wl_s_hypr_sig
            invoke linux.env_lookup
            if res ~= 0 then
                t0 = mem8[res]
                if t0:32 ~= 0 then
                    t0 = 1
                    mem32[disp + WlDisplay.has_blur] = t0
                end
            end

            // 1. Socket discovery: WAYLAND_DISPLAY (+ XDG_RUNTIME_DIR if relative)
            a0 = env_p
            addr.near @a1, wl_s_env_wl
            invoke linux.env_lookup
            if res == 0 then
                goto .no_env
            end
            t0 = mem8[res]
            if t0:32 == 0 then
                goto .no_env
            end
            tmp_s = res                 // WAYLAND_DISPLAY

            t1 = 0
            if t0:32 ~= '/' then
                a0 = env_p
                addr.near @a1, wl_s_env_xdg
                invoke linux.env_lookup
                if res == 0 then
                    goto .no_env
                end
                t0 = mem8[res]
                if t0:32 == 0 then
                    goto .no_env
                end
                t1 = res
            end
            env_p = t1                  // XDG_RUNTIME_DIR (or 0 if absolute)

            addr_stack @a0, frame.sa
            a1 = abi.SockAddrUn.SIZE
            invoke linux.mem_zero
            t0 = abi.AF_UNIX
            mem16[stack + frame.sa + abi.SockAddrUn.sun_family] = t0
            addr_stack @a4, frame.sa + abi.SockAddrUn.sun_path
            a5 = 0

            if env_p ~= 0 then
                while a5:32 <u 100 do
                    t0 = mem8[env_p]
                    if t0:32 == 0 then
                        break
                    end
                    mem8[a4 + a5] = t0
                    env_p += 1
                    a5:32 += 1
                end
                t0 = mem8[env_p]
                if t0:32 ~= 0 then
                    goto .no_env
                end
                t0 = '/'
                mem8[a4 + a5] = t0
                a5:32 += 1
            end
            while a5:32 <u 107 do
                t0 = mem8[tmp_s]
                if t0:32 == 0 then
                    break
                end
                mem8[a4 + a5] = t0
                tmp_s += 1
                a5:32 += 1
            end
            t0 = mem8[tmp_s]
            if t0:32 ~= 0 then
                goto .no_env
            end
            t0 = 0
            mem8[a4 + a5] = t0

            // 2. socket(AF_UNIX, SOCK_STREAM|SOCK_NONBLOCK|SOCK_CLOEXEC, 0) + connect()
            tmp_s:32 = a5:32            // save path_len across syscall
            a0 = abi.AF_UNIX
            movi @a1, abi.SOCK_STREAM | abi.SOCK_NONBLOCK | abi.SOCK_CLOEXEC
            a2 = 0
            invoke linux.sys_socket
            if res <s 0 then
                goto .done
            end
            mem32[disp + WlDisplay.fd] = res

            a0:32 = res:32
            addr_stack @a1, frame.sa
            a2:32 = tmp_s:32
            a2:32 += 3                  // sun_family(2) + path_len + NUL
            invoke linux.sys_connect
            if res <s 0 then
                goto .fail_close
            end

            // 3. wl_display.get_registry(2) + wl_display.sync(3)
            t0 = WL_ID_DISPLAY
            mem32[stack + frame.tx + 0] = t0
            movi @t1, (12 << 16) | WL_DISPLAY_REQ_GET_REGISTRY
            mem32[stack + frame.tx + 4] = t1
            t1 = WL_ID_REGISTRY
            mem32[stack + frame.tx + 8] = t1
            mem32[stack + frame.tx + 12] = t0
            movi @t1, (12 << 16) | WL_DISPLAY_REQ_SYNC
            mem32[stack + frame.tx + 16] = t1
            t1 = WL_ID_SYNC_CB
            mem32[stack + frame.tx + 20] = t1
            a0 = mem32[disp + WlDisplay.fd]
            addr_stack @a1, frame.tx
            a2 = 24
            a3 = -1
            invoke wl_send_raw
            if res ~= 0 then
                goto .fail_close
            end

            // Wait for initial registry sync (WL_F_SYNC_DONE)
            tmp_s = 40
        .wait_reg:
            t0 = mem32[disp + WlDisplay.flags]
            t0:32 &= WL_F_SYNC_DONE
            if t0:32 ~= 0 then
                goto .reg_ready
            end
            a0 = disp
            a1 = 50
            invoke wl_poll_internal
            if res ~= 0 then
                goto .fail_close
            end
            tmp_s:32 -= 1
            if tmp_s:32 ~= 0 then
                goto .wait_reg
            end
            res = -abi.EIO
            goto .fail_close

        .reg_ready:
            t0 = mem32[disp + WlDisplay.flags]
            t0:32 &= WL_F_HAS_COMP | WL_F_HAS_SHM | WL_F_HAS_XDG
            if t0:32 ~= WL_F_HAS_COMP | WL_F_HAS_SHM | WL_F_HAS_XDG then
                goto .no_env_close
            end

            // 4. Bind wl_compositor (4), wl_shm (5), xdg_wm_base (6)
            t0 = WL_ID_REGISTRY
            mem32[stack + frame.tx + 0] = t0
            movi @t0, (40 << 16) | WL_REGISTRY_REQ_BIND
            mem32[stack + frame.tx + 4] = t0
            t0 = mem32[disp + WlDisplay.comp_name]
            mem32[stack + frame.tx + 8] = t0
            addr_stack @a0, frame.tx + 12
            addr.near @a1, wl_s_comp
            invoke wl_append_str        // 20B (12..31)
            t0 = mem32[disp + WlDisplay.comp_ver]
            mem32[stack + frame.tx + 32] = t0
            t0 = WL_ID_COMPOSITOR
            mem32[stack + frame.tx + 36] = t0
            a0 = mem32[disp + WlDisplay.fd]
            addr_stack @a1, frame.tx
            a2 = 40
            a3 = -1
            invoke wl_send_raw
            if res ~= 0 then
                goto .fail_close
            end

            t0 = WL_ID_REGISTRY
            mem32[stack + frame.tx + 0] = t0
            movi @t0, (32 << 16) | WL_REGISTRY_REQ_BIND
            mem32[stack + frame.tx + 4] = t0
            t0 = mem32[disp + WlDisplay.shm_name]
            mem32[stack + frame.tx + 8] = t0
            addr_stack @a0, frame.tx + 12
            addr.near @a1, wl_s_shm
            invoke wl_append_str        // 12B (12..23)
            t0 = 1
            mem32[stack + frame.tx + 24] = t0
            t0 = WL_ID_SHM
            mem32[stack + frame.tx + 28] = t0
            a0 = mem32[disp + WlDisplay.fd]
            addr_stack @a1, frame.tx
            a2 = 32
            a3 = -1
            invoke wl_send_raw
            if res ~= 0 then
                goto .fail_close
            end

            t0 = WL_ID_REGISTRY
            mem32[stack + frame.tx + 0] = t0
            movi @t0, (36 << 16) | WL_REGISTRY_REQ_BIND
            mem32[stack + frame.tx + 4] = t0
            t0 = mem32[disp + WlDisplay.xdg_name]
            mem32[stack + frame.tx + 8] = t0
            addr_stack @a0, frame.tx + 12
            addr.near @a1, wl_s_xdg
            invoke wl_append_str        // 16B (12..27)
            t0 = mem32[disp + WlDisplay.xdg_ver]
            mem32[stack + frame.tx + 28] = t0
            t0 = WL_ID_XDG_WM
            mem32[stack + frame.tx + 32] = t0
            a0 = mem32[disp + WlDisplay.fd]
            addr_stack @a1, frame.tx
            a2 = 36
            a3 = -1
            invoke wl_send_raw
            if res ~= 0 then
                goto .fail_close
            end

            // 5. Create wl_surface(7) -> xdg_surface(8) -> xdg_toplevel(9)
            t0 = WL_ID_COMPOSITOR
            mem32[stack + frame.tx + 0] = t0
            movi @t0, (12 << 16) | WL_COMPOSITOR_REQ_CREATE_SURFACE
            mem32[stack + frame.tx + 4] = t0
            t0 = WL_ID_SURFACE
            mem32[stack + frame.tx + 8] = t0

            t1 = WL_ID_XDG_WM
            mem32[stack + frame.tx + 12] = t1
            movi @t1, (16 << 16) | XDG_WM_BASE_REQ_GET_XDG_SURFACE
            mem32[stack + frame.tx + 16] = t1
            t1 = WL_ID_XDG_SURF
            mem32[stack + frame.tx + 20] = t1
            mem32[stack + frame.tx + 24] = t0

            mem32[stack + frame.tx + 28] = t1
            movi @t0, (12 << 16) | XDG_SURFACE_REQ_GET_TOPLEVEL
            mem32[stack + frame.tx + 32] = t0
            t0 = WL_ID_TOPLEVEL
            mem32[stack + frame.tx + 36] = t0

            a0 = mem32[disp + WlDisplay.fd]
            addr_stack @a1, frame.tx
            a2 = 40
            a3 = -1
            invoke wl_send_raw
            if res ~= 0 then
                goto .fail_close
            end

            // 6. Optional zxdg_decoration_manager_v1 -> CLIENT_SIDE (1) by default, SERVER_SIDE (2) if DISP_OPT_SSD
            t0 = mem32[disp + WlDisplay.flags]
            t0:32 &= WL_F_HAS_DECOR
            if t0:32 ~= 0 then
                tmp_s = mem32[disp + WlDisplay.next_id]
                t0:32 = tmp_s:32
                t0:32 += 1
                mem32[disp + WlDisplay.next_id] = t0
                t0 = WL_ID_REGISTRY
                mem32[stack + frame.tx + 0] = t0
                movi @t0, (52 << 16) | WL_REGISTRY_REQ_BIND
                mem32[stack + frame.tx + 4] = t0
                t0 = mem32[disp + WlDisplay.decor_name]
                mem32[stack + frame.tx + 8] = t0
                addr_stack @a0, frame.tx + 12
                addr.near @a1, wl_s_decor
                invoke wl_append_str    // 32B (12..43)
                t0 = 1
                mem32[stack + frame.tx + 44] = t0
                mem32[stack + frame.tx + 48] = tmp_s
                a0 = mem32[disp + WlDisplay.fd]
                addr_stack @a1, frame.tx
                a2 = 52
                a3 = -1
                invoke wl_send_raw
                if res ~= 0 then
                    goto .fail_close
                end

                t0 = mem32[disp + WlDisplay.next_id]
                t1:32 = t0:32
                t1:32 += 1
                mem32[disp + WlDisplay.next_id] = t1
                mem32[stack + frame.tx + 0] = tmp_s
                movi @t1, (16 << 16) | ZXDG_DECOR_MGR_REQ_GET_TOPLEVEL
                mem32[stack + frame.tx + 4] = t1
                mem32[stack + frame.tx + 8] = t0
                t1 = WL_ID_TOPLEVEL
                mem32[stack + frame.tx + 12] = t1
                mem32[stack + frame.tx + 16] = t0
                movi @t1, (12 << 16) | ZXDG_TOPLEVEL_DECOR_REQ_SET_MODE
                mem32[stack + frame.tx + 20] = t1
                t0 = ZXDG_TOPLEVEL_DECOR_MODE_CLIENT
                t1 = mem32[disp + WlDisplay.win_state]
                t1:32 &= abi.WIN_STATE_CSD
                if t1:32 == 0 then
                    t0 = ZXDG_TOPLEVEL_DECOR_MODE_SERVER
                end
                mem32[stack + frame.tx + 24] = t0
                a0 = mem32[disp + WlDisplay.fd]
                addr_stack @a1, frame.tx
                a2 = 28
                a3 = -1
                invoke wl_send_raw
                if res ~= 0 then
                    goto .fail_close
                end
            end

            // 6b. Optional wp_cursor_shape_manager_v1 bind (version 1)
            t0 = mem32[disp + WlDisplay.cshape_mgr_name]
            if t0:32 ~= 0 then
                tmp_s = mem32[disp + WlDisplay.next_id]
                mem32[disp + WlDisplay.cshape_mgr_id] = tmp_s
                t1:32 = tmp_s:32
                t1:32 += 1
                mem32[disp + WlDisplay.next_id] = t1
                t1 = WL_ID_REGISTRY
                mem32[stack + frame.tx + 0] = t1
                movi @t1, (52 << 16) | WL_REGISTRY_REQ_BIND
                mem32[stack + frame.tx + 4] = t1
                mem32[stack + frame.tx + 8] = t0
                addr_stack @a0, frame.tx + 12
                addr.near @a1, wl_s_cshape
                invoke wl_append_str    // 32B (12..43)
                t0 = 1
                mem32[stack + frame.tx + 44] = t0
                mem32[stack + frame.tx + 48] = tmp_s
                a0 = mem32[disp + WlDisplay.fd]
                addr_stack @a1, frame.tx
                a2 = 52
                a3 = -1
                invoke wl_send_raw
                if res ~= 0 then
                    goto .fail_close
                end
            end

            // 6c. Optional org_kde_kwin_blur_manager bind (version 1) + create + set_region(0) + commit
            t0 = mem32[disp + WlDisplay.blur_mgr_name]
            if t0:32 ~= 0 then
                tmp_s = mem32[disp + WlDisplay.next_id]
                mem32[disp + WlDisplay.blur_mgr_id] = tmp_s
                t1:32 = tmp_s:32
                t1:32 += 1
                mem32[disp + WlDisplay.next_id] = t1
                t1 = WL_ID_REGISTRY
                mem32[stack + frame.tx + 0] = t1
                movi @t1, (52 << 16) | WL_REGISTRY_REQ_BIND
                mem32[stack + frame.tx + 4] = t1
                mem32[stack + frame.tx + 8] = t0
                addr_stack @a0, frame.tx + 12
                addr.near @a1, wl_s_kwin_blur
                invoke wl_append_str    // 32B (12..43)
                t0 = 1
                mem32[stack + frame.tx + 44] = t0
                mem32[stack + frame.tx + 48] = tmp_s
                a0 = mem32[disp + WlDisplay.fd]
                addr_stack @a1, frame.tx
                a2 = 52
                a3 = -1
                invoke wl_send_raw
                if res ~= 0 then
                    goto .fail_close
                end

                t0 = mem32[disp + WlDisplay.next_id]
                mem32[disp + WlDisplay.blur_id] = t0
                t1:32 = t0:32
                t1:32 += 1
                mem32[disp + WlDisplay.next_id] = t1
                mem32[stack + frame.tx + 0] = tmp_s
                movi @t1, (16 << 16) | KWIN_BLUR_MGR_REQ_CREATE
                mem32[stack + frame.tx + 4] = t1
                mem32[stack + frame.tx + 8] = t0
                t1 = WL_ID_SURFACE
                mem32[stack + frame.tx + 12] = t1
                mem32[stack + frame.tx + 16] = t0
                movi @t1, (12 << 16) | KWIN_BLUR_REQ_SET_REGION
                mem32[stack + frame.tx + 20] = t1
                t1 = 0
                mem32[stack + frame.tx + 24] = t1
                mem32[stack + frame.tx + 28] = t0
                movi @t1, (8 << 16) | KWIN_BLUR_REQ_COMMIT
                mem32[stack + frame.tx + 32] = t1
                a0 = mem32[disp + WlDisplay.fd]
                addr_stack @a1, frame.tx
                a2 = 36
                a3 = -1
                invoke wl_send_raw
                if res ~= 0 then
                    goto .fail_close
                end
                t0 = 1
                mem32[disp + WlDisplay.has_blur] = t0
            end

            // 7. Optional wl_seat bind (version min(seat_ver, 5))
            t0 = mem32[disp + WlDisplay.flags]
            t0:32 &= WL_F_HAS_SEAT
            if t0:32 ~= 0 then
                t0 = mem32[disp + WlDisplay.next_id]
                mem32[disp + WlDisplay.seat_id] = t0
                t1:32 = t0:32
                t1:32 += 1
                mem32[disp + WlDisplay.next_id] = t1
                t0 = WL_ID_REGISTRY
                mem32[stack + frame.tx + 0] = t0
                movi @t0, (32 << 16) | WL_REGISTRY_REQ_BIND
                mem32[stack + frame.tx + 4] = t0
                t0 = mem32[disp + WlDisplay.seat_name]
                mem32[stack + frame.tx + 8] = t0
                addr_stack @a0, frame.tx + 12
                addr.near @a1, wl_s_seat
                invoke wl_append_str    // 12B (12..23)
                t0 = mem32[disp + WlDisplay.seat_ver]
                mem32[stack + frame.tx + 24] = t0
                t0 = mem32[disp + WlDisplay.seat_id]
                mem32[stack + frame.tx + 28] = t0
                a0 = mem32[disp + WlDisplay.fd]
                addr_stack @a1, frame.tx
                a2 = 32
                a3 = -1
                invoke wl_send_raw
                if res ~= 0 then
                    goto .fail_close
                end
            end

            // 8. Title, app_id, min_size, null opaque region (if translucent), initial empty commit
            a1 = mem64[stack + frame.title_p]
            if a1 == 0 then
                addr.near @a1, wl_s_def_title
            end
            t0 = WL_ID_TOPLEVEL
            mem32[stack + frame.tx + 0] = t0
            addr_stack @a0, frame.tx + 8
            invoke wl_append_str
            a2:32 = res:32
            a2:32 += 8
            t0:32 = a2:32
            t0:32 <<= 16
            t0:32 |= XDG_TOPLEVEL_REQ_SET_TITLE
            mem32[stack + frame.tx + 4] = t0
            a0 = mem32[disp + WlDisplay.fd]
            addr_stack @a1, frame.tx
            a3 = -1
            invoke wl_send_raw
            if res ~= 0 then
                goto .fail_close
            end

            a1 = mem64[stack + frame.appid_p]
            if a1 == 0 then
                addr.near @a1, wl_s_def_appid
            end
            t0 = WL_ID_TOPLEVEL
            mem32[stack + frame.tx + 0] = t0
            addr_stack @a0, frame.tx + 8
            invoke wl_append_str
            a2:32 = res:32
            a2:32 += 8
            t0:32 = a2:32
            t0:32 <<= 16
            t0:32 |= XDG_TOPLEVEL_REQ_SET_APP_ID
            mem32[stack + frame.tx + 4] = t0

            // Append set_min_size(256, 256) (16B) + set_opaque_region(0) (12B) + commit (8B)
            addr_stack @a4, frame.tx
            a4 += a2
            t0 = WL_ID_TOPLEVEL
            mem32[a4 + 0] = t0
            movi @t0, (16 << 16) | XDG_TOPLEVEL_REQ_SET_MIN_SIZE
            mem32[a4 + 4] = t0
            t0 = 256
            mem32[a4 + 8] = t0
            mem32[a4 + 12] = t0
            t0 = WL_ID_SURFACE
            mem32[a4 + 16] = t0
            movi @t1, (12 << 16) | WL_SURFACE_REQ_SET_OPAQUE_REGION
            mem32[a4 + 20] = t1
            t1 = 0
            mem32[a4 + 24] = t1
            mem32[a4 + 28] = t0
            movi @t1, (8 << 16) | WL_SURFACE_REQ_COMMIT
            mem32[a4 + 32] = t1
            a2:32 += 36
            a0 = mem32[disp + WlDisplay.fd]
            addr_stack @a1, frame.tx
            a3 = -1
            invoke wl_send_raw
            if res ~= 0 then
                goto .fail_close
            end
            t0 = 0
            mem32[disp + WlDisplay.last_opaque] = t0

            // 9. Wait for initial xdg_surface.configure (WL_F_CONFIGURED)
            tmp_s = 40
        .wait_cfg:
            t0 = mem32[disp + WlDisplay.flags]
            t0:32 &= WL_F_CONFIGURED
            if t0:32 ~= 0 then
                goto .cfg_ready
            end
            a0 = disp
            a1 = 50
            invoke wl_poll_internal
            if res ~= 0 then
                goto .fail_close
            end
            tmp_s:32 -= 1
            if tmp_s:32 ~= 0 then
                goto .wait_cfg
            end
            res = -abi.EIO
            goto .fail_close

        .cfg_ready:
            // Adopt initial configured dimensions if nonzero and <= 8192
            t0 = mem32[disp + WlDisplay.pending_w]
            t1 = mem32[disp + WlDisplay.pending_h]
            if t0:32 ~= 0 then
                if t1:32 ~= 0 then
                    a2 = 8192
                    if t0:32 <=u a2:32 then
                        if t1:32 <=u a2:32 then
                            win_w:32 = t0:32
                            win_h:32 = t1:32
                        end
                    end
                end
            end
            mem32[disp + WlDisplay.width] = win_w
            mem32[disp + WlDisplay.height] = win_h

            // Ack initial configure + set_window_geometry(0, 0, w, h)
            t0 = WL_ID_XDG_SURF
            mem32[stack + frame.tx + 0] = t0
            movi @t1, (12 << 16) | XDG_SURFACE_REQ_ACK_CONFIGURE
            mem32[stack + frame.tx + 4] = t1
            t1 = mem32[disp + WlDisplay.pending_serial]
            mem32[stack + frame.tx + 8] = t1
            mem32[stack + frame.tx + 12] = t0
            movi @t1, (24 << 16) | XDG_SURFACE_REQ_SET_WINDOW_GEOMETRY
            mem32[stack + frame.tx + 16] = t1
            t1 = 0
            mem32[stack + frame.tx + 20] = t1
            mem32[stack + frame.tx + 24] = t1
            mem32[stack + frame.tx + 28] = win_w
            mem32[stack + frame.tx + 32] = win_h
            a0 = mem32[disp + WlDisplay.fd]
            addr_stack @a1, frame.tx
            a2 = 36
            a3 = -1
            invoke wl_send_raw
            if res ~= 0 then
                goto .fail_close
            end
            t0 = 0
            mem32[disp + WlDisplay.cfg_pending] = t0

            // 10. Allocate triple-buffered ARGB8888 SHM pool at (win_w, win_h)
            a0 = disp
            a1:32 = win_w:32
            a2:32 = win_h:32
            invoke wl_recreate_shm
            if res ~= 0 then
                goto .fail_close
            end

            t0 = mem32[disp + WlDisplay.flags]
            t0:32 |= WL_F_OPEN_DONE
            mem32[disp + WlDisplay.flags] = t0
            res = 0
            goto .done

        .no_env_close:
            res = -abi.ENOENT
        .fail_close:
            tmp_s = res
            a0 = disp
            invoke wl_close
            res = tmp_s
            goto .done
        .no_env:
            res = -abi.ENOENT
            goto .done
        .bad:
            res = -abi.EINVAL
        .done:
        end
        ret
    end

// wl_fd(arg0=WlDisplay*) -> ret0=i32 socket fd (or -1)
align 16
wl_fd:
    do
        let disp @ abi.arg0, res @ abi.ret0
        if disp == 0 then
            res = -1
            ret
        end
        res = smem32[disp + WlDisplay.fd]
        ret
    end

// wl_pump(arg0=WlDisplay*) -> ret0=0 ok / -errno
align 16
wl_pump:
    do
        let timeout @ abi.arg1
        timeout = 0
        tail_invoke wl_poll_internal
    end

// wl_next_event(arg0=WlDisplay*, arg1=abi.InputEvent* out) -> ret0=1 if event popped, else 0
align 16
wl_next_event:
    do
        let disp @ abi.arg0, out @ abi.arg1
        let head @ abi.arg2, ptr @ abi.arg3
        let res @ abi.ret0

        if disp == 0 then
            res = 0
            ret
        end
        if out == 0 then
            res = 0
            ret
        end
        head = mem32[disp + WlDisplay.ev_head]
        ptr = mem32[disp + WlDisplay.ev_tail]
        if head:32 == ptr:32 then
            res = 0
            ret
        end
        ptr:32 = head:32
        ptr:32 &= WL_EV_RING_MASK
        ptr:32 <<= 5                    // slot * 32
        ptr += disp
        ptr += WlDisplay.ev_ring

        head:32 += 1
        mem32[disp + WlDisplay.ev_head] = head

        // Reuse head as qword copy scratch
        head = mem64[ptr + 0]
        mem64[out + 0] = head
        head = mem64[ptr + 8]
        mem64[out + 8] = head
        head = mem64[ptr + 16]
        mem64[out + 16] = head
        head = mem64[ptr + 24]
        mem64[out + 24] = head

        res = 1
        ret
    end

// wl_present(arg0=WlDisplay*, arg1=abi.Surface*, arg2=abi.Rect* dmg_or_null, arg3=is_opaque_u32) -> ret0=0 ok / -errno
align 16
wl_present:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let a4 @ abi.arg4, a5 @ abi.arg5
        let t0 @ abi.t0, t1 @ abi.t1
        let res @ abi.ret0
        let disp @ abi.s0, surf @ abi.s1, dmg @ abi.s2, is_op @ abi.s3, slot @ abi.s4

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, locals(tx: u32[40]), align 16
            if a0 == 0 then
                goto .bad
            end
            if a1 == 0 then
                goto .bad
            end
            disp = a0
            surf = a1
            dmg = a2
            is_op = 0
            if a3:32 ~= 0 then
                is_op = 1
            end

            t0 = mem32[disp + WlDisplay.fd]
            if t0:32 <s 0 then
                goto .bad
            end
            t0 = mem64[surf + abi.Surface.pixels]
            if t0 == 0 then
                goto .bad
            end
            t0 = mem32[surf + abi.Surface.width]
            t1 = mem32[surf + abi.Surface.height]
            if t0:32 == 0 then
                goto .bad
            end
            if t1:32 == 0 then
                goto .bad
            end

            // 1. Ack deferred xdg_surface.configure + set_window_geometry if pending
            a2 = mem32[disp + WlDisplay.cfg_pending]
            if a2:32 ~= 0 then
                a3 = WL_ID_XDG_SURF
                mem32[stack + frame.tx + 0] = a3
                movi @a4, (12 << 16) | XDG_SURFACE_REQ_ACK_CONFIGURE
                mem32[stack + frame.tx + 4] = a4
                a4 = mem32[disp + WlDisplay.pending_serial]
                mem32[stack + frame.tx + 8] = a4
                mem32[stack + frame.tx + 12] = a3
                movi @a4, (24 << 16) | XDG_SURFACE_REQ_SET_WINDOW_GEOMETRY
                mem32[stack + frame.tx + 16] = a4
                a4 = 0
                mem32[stack + frame.tx + 20] = a4
                mem32[stack + frame.tx + 24] = a4
                mem32[stack + frame.tx + 28] = t0
                mem32[stack + frame.tx + 32] = t1
                a0 = mem32[disp + WlDisplay.fd]
                addr_stack @a1, frame.tx
                a2 = 36
                a3 = -1
                invoke wl_send_raw
                if res ~= 0 then
                    goto .done
                end
                t0 = 0
                mem32[disp + WlDisplay.cfg_pending] = t0
            end

            // 2. Recreate triple-buffered SHM pool if surface dimensions changed
            t0 = mem32[surf + abi.Surface.width]
            t1 = mem32[surf + abi.Surface.height]
            a2 = mem64[disp + WlDisplay.shm_ptr]
            if a2 == 0 then
                goto .do_recreate
            end
            a2 = mem32[disp + WlDisplay.width]
            if t0:32 ~= a2:32 then
                goto .do_recreate
            end
            a2 = mem32[disp + WlDisplay.height]
            if t1:32 == a2:32 then
                goto .pick_slot
            end
        .do_recreate:
            a0 = disp
            a1:32 = t0:32
            a2:32 = t1:32
            invoke wl_recreate_shm
            if res ~= 0 then
                goto .done
            end
            movi @t0, 0xFFFFFFFF
            mem32[disp + WlDisplay.last_opaque] = t0

        .pick_slot:
            // 3. Pick first slot i in 0..2 with buf_busy[i] == 0 (fallback (last_slot + 1) % 3)
            slot = 0
            a0 = disp
            a0 += WlDisplay.buf_busy
        .slot_lp:
            if slot:32 >=u WL_BUF_SLOTS then
                slot = mem32[disp + WlDisplay.last_slot]
                slot:32 += 1
                if slot:32 >=u WL_BUF_SLOTS then
                    slot = 0
                end
                goto .slot_found
            end
            t0 = mem32[a0 + slot * 4]
            if t0:32 == 0 then
                goto .slot_found
            end
            slot:32 += 1
            goto .slot_lp
        .slot_found:

            // 4. Copy full canonical surf.pixels into shm_ptr + slot * frame_bytes
            a2 = mem64[disp + WlDisplay.frame_bytes]
            t0 = a2
            t0 *= slot
            a0 = mem64[disp + WlDisplay.shm_ptr]
            a0 += t0
            a1 = mem64[surf + abi.Surface.pixels]
            invoke linux.mem_copy

            // 5. Build attach(20B) + damage(24B) + optional opaque_region + commit(8B)
            a0 = disp
            a0 += WlDisplay.buf_id
            t0 = mem32[a0 + slot * 4]
            t1 = WL_ID_SURFACE
            mem32[stack + frame.tx + 0] = t1
            movi @a2, (20 << 16) | WL_SURFACE_REQ_ATTACH
            mem32[stack + frame.tx + 4] = a2
            mem32[stack + frame.tx + 8] = t0
            a2 = 0
            mem32[stack + frame.tx + 12] = a2
            mem32[stack + frame.tx + 16] = a2

            mem32[stack + frame.tx + 20] = t1
            movi @a2, (24 << 16) | WL_SURFACE_REQ_DAMAGE
            mem32[stack + frame.tx + 24] = a2
            if dmg ~= 0 then
                t0 = mem32[dmg + abi.Rect.w]
                t1 = mem32[dmg + abi.Rect.h]
                if t0:32 >s 0 then
                    if t1:32 >s 0 then
                        a2 = mem32[dmg + abi.Rect.x]
                        mem32[stack + frame.tx + 28] = a2
                        a2 = mem32[dmg + abi.Rect.y]
                        mem32[stack + frame.tx + 32] = a2
                        mem32[stack + frame.tx + 36] = t0
                        mem32[stack + frame.tx + 40] = t1
                        goto .dmg_done
                    end
                end
            end
            t0 = 0
            mem32[stack + frame.tx + 28] = t0
            mem32[stack + frame.tx + 32] = t0
            t0 = mem32[disp + WlDisplay.width]
            mem32[stack + frame.tx + 36] = t0
            t0 = mem32[disp + WlDisplay.height]
            mem32[stack + frame.tx + 40] = t0
        .dmg_done:
            a4 = 44                     // current tx byte length
            addr_stack @a5, frame.tx
            a5 += a4

            // Update opaque region only when opacity mode changed (or after resize)
            t0 = mem32[disp + WlDisplay.last_opaque]
            if is_op:32 ~= t0:32 then
                mem32[disp + WlDisplay.last_opaque] = is_op
                if is_op:32 == 0 then
                    // Transparent: wl_surface.set_opaque_region(0) (12B)
                    t0 = WL_ID_SURFACE
                    mem32[a5 + 0] = t0
                    movi @t0, (12 << 16) | WL_SURFACE_REQ_SET_OPAQUE_REGION
                    mem32[a5 + 4] = t0
                    t0 = 0
                    mem32[a5 + 8] = t0
                    a4:32 += 12
                    a5 += 12
                else
                    // Opaque: create_region + add(0,0,w,h) + set_opaque_region + destroy (56B)
                    t0 = mem32[disp + WlDisplay.next_id]
                    t1:32 = t0:32
                    t1:32 += 1
                    mem32[disp + WlDisplay.next_id] = t1
                    t1 = WL_ID_COMPOSITOR
                    mem32[a5 + 0] = t1
                    movi @t1, (12 << 16) | WL_COMPOSITOR_REQ_CREATE_REGION
                    mem32[a5 + 4] = t1
                    mem32[a5 + 8] = t0
                    mem32[a5 + 12] = t0
                    movi @t1, (24 << 16) | WL_REGION_REQ_ADD
                    mem32[a5 + 16] = t1
                    t1 = 0
                    mem32[a5 + 20] = t1
                    mem32[a5 + 24] = t1
                    t1 = mem32[disp + WlDisplay.width]
                    mem32[a5 + 28] = t1
                    t1 = mem32[disp + WlDisplay.height]
                    mem32[a5 + 32] = t1
                    t1 = WL_ID_SURFACE
                    mem32[a5 + 36] = t1
                    movi @t1, (12 << 16) | WL_SURFACE_REQ_SET_OPAQUE_REGION
                    mem32[a5 + 40] = t1
                    mem32[a5 + 44] = t0
                    mem32[a5 + 48] = t0
                    movi @t1, (8 << 16) | WL_REGION_REQ_DESTROY
                    mem32[a5 + 52] = t1
                    a4:32 += 56
                    a5 += 56
                end
            end

            t0 = WL_ID_SURFACE
            mem32[a5 + 0] = t0
            movi @t0, (8 << 16) | WL_SURFACE_REQ_COMMIT
            mem32[a5 + 4] = t0
            a4:32 += 8

            a0 = mem32[disp + WlDisplay.fd]
            addr_stack @a1, frame.tx
            a2:32 = a4:32
            a3 = -1
            invoke wl_send_raw
            if res ~= 0 then
                goto .done
            end

            a0 = disp
            a0 += WlDisplay.buf_busy
            t0 = 1
            mem32[a0 + slot * 4] = t0
            mem32[disp + WlDisplay.last_slot] = slot
            res = 0
            goto .done

        .bad:
            res = -abi.EINVAL
        .done:
        end
        ret
    end

// wl_set_title(arg0=WlDisplay*, arg1=title_cstr)
align 16
wl_set_title:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let t0 @ abi.t0
        let res @ abi.ret0
        let disp @ abi.s0

        frame save abi.lr, abi.s0, locals(tx: u8[160]), align 16
            if a0 == 0 then
                goto .done
            end
            if a1 == 0 then
                goto .done
            end
            disp = a0
            t0 = mem32[disp + WlDisplay.fd]
            if t0:32 <s 0 then
                goto .done
            end
            t0 = WL_ID_TOPLEVEL
            mem32[stack + frame.tx + 0] = t0
            addr_stack @a0, frame.tx + 8
            invoke wl_append_str
            a2:32 = res:32
            a2:32 += 8
            t0:32 = a2:32
            t0:32 <<= 16
            t0:32 |= XDG_TOPLEVEL_REQ_SET_TITLE
            mem32[stack + frame.tx + 4] = t0
            a0 = mem32[disp + WlDisplay.fd]
            addr_stack @a1, frame.tx
            a3 = -1
            invoke wl_send_raw
        .done:
        end
        ret
    end

// wl_repeat_info(arg0=WlDisplay*, arg1=out_rate_u32*, arg2=out_delay_ms_u32*)
align 16
wl_repeat_info:
    do
        let disp @ abi.arg0, out_rate @ abi.arg1, out_delay @ abi.arg2
        let tmp @ abi.t0

        if disp == 0 then
            ret
        end
        if out_rate ~= 0 then
            tmp = mem32[disp + WlDisplay.repeat_rate]
            mem32[out_rate] = tmp
        end
        if out_delay ~= 0 then
            tmp = mem32[disp + WlDisplay.repeat_delay_ms]
            mem32[out_delay] = tmp
        end
        ret
    end

// wl_close(arg0=WlDisplay*)
align 16
wl_close:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let t0 @ abi.t0, t1 @ abi.t1
        let disp @ abi.s0

        frame save abi.lr, abi.s0, align 16
            if a0 == 0 then
                goto .done
            end
            disp = a0
        .drain_fd_q:
            t0 = mem32[disp + WlDisplay.fd_q_head]
            t1 = mem32[disp + WlDisplay.fd_q_tail]
            if t0:32 ~= t1:32 then
                a2:32 = t0:32
                a2:32 &= WL_FD_Q_MASK
                a3 = WlDisplay.fd_q
                a3 += disp
                a0 = mem32[a3 + a2 * 4]
                t0:32 += 1
                mem32[disp + WlDisplay.fd_q_head] = t0
                if a0:32 >=s 0 then
                    invoke linux.sys_close
                end
                goto .drain_fd_q
            end

            a0 = mem64[disp + WlDisplay.shm_ptr]
            if a0 ~= 0 then
                a1 = mem64[disp + WlDisplay.shm_size]
                invoke linux.sys_munmap
                t0 = 0
                mem64[disp + WlDisplay.shm_ptr] = t0
                mem64[disp + WlDisplay.shm_size] = t0
            end

            a0 = mem32[disp + WlDisplay.shm_fd]
            if a0:32 >=s 0 then
                invoke linux.sys_close
                t0 = -1
                mem32[disp + WlDisplay.shm_fd] = t0
            end

            a0 = mem32[disp + WlDisplay.fd]
            if a0:32 >=s 0 then
                invoke linux.sys_close
                t0 = -1
                mem32[disp + WlDisplay.fd] = t0
            end
        .done:
        end
        ret
    end

// wl_win_state(arg0=WlDisplay*) -> ret0=u32 (abi.WIN_STATE_* bitmask)
align 16
wl_win_state:
    do
        let disp @ abi.arg0, res @ abi.ret0
        if disp == 0 then
            res = 0
            ret
        end
        res = mem32[disp + WlDisplay.win_state]
        ret
    end

// wl_has_blur(arg0=WlDisplay*) -> ret0=u32 (1 if compositor backdrop blur active, else 0)
align 16
wl_has_blur:
    do
        let disp @ abi.arg0, res @ abi.ret0
        if disp == 0 then
            res = 0
            ret
        end
        res = mem32[disp + WlDisplay.has_blur]
        ret
    end

// wl_window_op(arg0=WlDisplay*, arg1=op_u32, arg2=arg_u32) -> ret0=0 or -errno
align 16
wl_window_op:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let a4 @ abi.arg4, a5 @ abi.arg5
        let t0 @ abi.t0, t1 @ abi.t1
        let res @ abi.ret0
        let disp @ abi.s0

        frame save abi.lr, abi.s0, locals(tx: u32[8]), align 16
            if a0 == 0 then
                goto .bad
            end
            disp = a0
            t0 = mem32[disp + WlDisplay.fd]
            if t0:32 <s 0 then
                goto .bad
            end

            if a1:32 == abi.WIN_OP_START_MOVE then
                t0 = mem32[disp + WlDisplay.seat_id]
                if t0:32 == 0 then
                    goto .ok
                end
                t1 = mem32[disp + WlDisplay.btn_serial]
                if t1:32 == 0 then
                    goto .ok
                end
                a3 = WL_ID_TOPLEVEL
                mem32[stack + frame.tx + 0] = a3
                movi @a3, (16 << 16) | XDG_TOPLEVEL_REQ_MOVE
                mem32[stack + frame.tx + 4] = a3
                mem32[stack + frame.tx + 8] = t0
                mem32[stack + frame.tx + 12] = t1
                a2 = 16
                goto .send
            end

            if a1:32 == abi.WIN_OP_START_RESIZE then
                if a2:32 == 0 then
                    goto .ok
                end
                t0 = mem32[disp + WlDisplay.seat_id]
                if t0:32 == 0 then
                    goto .ok
                end
                t1 = mem32[disp + WlDisplay.btn_serial]
                if t1:32 == 0 then
                    goto .ok
                end
                a3 = WL_ID_TOPLEVEL
                mem32[stack + frame.tx + 0] = a3
                movi @a3, (20 << 16) | XDG_TOPLEVEL_REQ_RESIZE
                mem32[stack + frame.tx + 4] = a3
                mem32[stack + frame.tx + 8] = t0
                mem32[stack + frame.tx + 12] = t1
                mem32[stack + frame.tx + 16] = a2
                a2 = 20
                goto .send
            end

            if a1:32 == abi.WIN_OP_MINIMIZE then
                t0 = WL_ID_TOPLEVEL
                mem32[stack + frame.tx + 0] = t0
                movi @t0, (8 << 16) | XDG_TOPLEVEL_REQ_SET_MINIMIZED
                mem32[stack + frame.tx + 4] = t0
                a2 = 8
                goto .send
            end

            if a1:32 == abi.WIN_OP_TOGGLE_MAX then
                t0 = WL_ID_TOPLEVEL
                mem32[stack + frame.tx + 0] = t0
                movi @t0, (8 << 16) | XDG_TOPLEVEL_REQ_SET_MAXIMIZED
                t1 = mem32[disp + WlDisplay.win_state]
                t1:32 &= abi.WIN_STATE_MAXIMIZED
                if t1:32 ~= 0 then
                    movi @t0, (8 << 16) | XDG_TOPLEVEL_REQ_UNSET_MAXIMIZED
                end
                mem32[stack + frame.tx + 4] = t0
                a2 = 8
                goto .send
            end

            if a1:32 == abi.WIN_OP_SET_CURSOR then
                a4 = mem32[disp + WlDisplay.cshape_dev_id]
                if a4:32 == 0 then
                    goto .ok
                end
                a5 = mem32[disp + WlDisplay.ptr_enter_serial]
                if a5:32 == 0 then
                    goto .ok
                end
                t0:32 = a2:32
                if t0:32 >u 6 then
                    t0 = 0
                end
                addr.near @t1, wl_cshape_tbl
                t0 = mem8[t1 + t0]
                mem32[stack + frame.tx + 0] = a4
                movi @t1, (16 << 16) | WP_CURSOR_SHAPE_DEV_REQ_SET_SHAPE
                mem32[stack + frame.tx + 4] = t1
                mem32[stack + frame.tx + 8] = a5
                mem32[stack + frame.tx + 12] = t0
                a2 = 16
                goto .send
            end

            res = -abi.ENOSYS
            goto .done

        .send:
            a0 = mem32[disp + WlDisplay.fd]
            addr_stack @a1, frame.tx
            a3 = -1
            invoke wl_send_raw
            goto .done

        .ok:
            res = 0
            goto .done
        .bad:
            res = -abi.EINVAL
        .done:
        end
        ret
    end

wl_cshape_tbl:
    byte WP_CURSOR_SHAPE_DEFAULT
    byte WP_CURSOR_SHAPE_TEXT
    byte WP_CURSOR_SHAPE_POINTER
    byte WP_CURSOR_SHAPE_EW_RESIZE
    byte WP_CURSOR_SHAPE_NS_RESIZE
    byte WP_CURSOR_SHAPE_NWSE_RESIZE
    byte WP_CURSOR_SHAPE_NESW_RESIZE

end
