// src/wayland.asm — Layer 2: Zero-Dependency Native Wayland Wire-Protocol Client (x86-64)
// Dependencies: Layer 0 (abi.asm), Layer 1 (linux.asm).
// Features:
//   - True ARGB8888 premultiplied transparency (macOS Terminal glass via null opaque region)
//   - Triple-buffered memfd wl_shm_pool + wl_buffer.release tracking
//   - Deferred xdg_surface.configure ack + xdg_wm_base.ping/pong
//   - Ordered 64-entry InputEvent FIFO with full keyboard, modifiers, repeat_info & pointer
//   - Zero fd leaks (recvmsg uses MSG_DONTWAIT|MSG_CMSG_CLOEXEC and closes all SCM_RIGHTS fds)
//   - Optional zxdg_decoration_manager_v1 SERVER_SIDE decoration

bits 64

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

// Ancillary SCM_RIGHTS single-fd layout (x86-64 Linux)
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

// Caller-owned Wayland display state (10416 bytes)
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
// Machine-Checkable Contracts (SysV AMD64)
// ============================================================================

contract wl_append_str
    inputs    rdi, rsi
    outputs   rax
    clobbers  rcx, rdx, r8, flags
    stack_max 0
    stack_net 0
end

contract wl_push_event
    inputs    rdi, rsi
    outputs   none
    clobbers  rax, rcx, rdx, flags
    stack_max 0
    stack_net 0
end

contract wl_send_raw
    inputs    rdi, rsi, rdx, rcx
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 224
    stack_net 0
end

contract wl_dispatch_one
    inputs    rdi, rsi, rdx
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 352
    stack_net 0
end

contract wl_poll_internal
    inputs    rdi, rsi
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 784
    stack_net 0
end

contract wl_recreate_shm
    inputs    rdi, rsi, rdx
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 416
    stack_net 0
end

contract wl_open
    inputs    rdi, rsi, rdx
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 1312
    stack_net 0
end

contract wl_fd
    inputs    rdi
    outputs   rax
    clobbers  flags
    stack_max 0
    stack_net 0
end

contract wl_pump
    inputs    rdi
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 800
    stack_net 0
end

contract wl_next_event
    inputs    rdi, rsi
    outputs   rax
    clobbers  rcx, rdx, flags
    stack_max 0
    stack_net 0
end

contract wl_present
    inputs    rdi, rsi, rdx, rcx
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 640
    stack_net 0
end

contract wl_set_title
    inputs    rdi, rsi
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 416
    stack_net 0
end

contract wl_repeat_info
    inputs    rdi, rsi, rdx
    outputs   none
    clobbers  rax, flags
    stack_max 0
    stack_net 0
end

contract wl_close
    inputs    rdi
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 64
    stack_net 0
end

contract wl_win_state
    inputs    rdi
    outputs   rax
    clobbers  flags
    stack_max 0
    stack_net 0
end

contract wl_window_op
    inputs    rdi, rsi, rdx
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 288
    stack_net 0
end

contract wl_has_blur
    inputs    rdi
    outputs   rax
    clobbers  flags
    stack_max 0
    stack_net 0
end

// ============================================================================
// Implementation
// ============================================================================

region text, align=16

// Internal: wl_append_str(rdi=u8* dst, rsi=cstr) -> rax=total_wire_bytes (4 + padded_len)
// Writes Wayland wire string: u32 (len+1) + bytes + NUL + 0..3 zero pad bytes (capped at 120 chars).
wl_append_str:
    xor ecx, ecx
.len_lp:
    cmp byte [rsi + rcx], 0
    je .got_len
    add ecx, 1
    cmp ecx, 120
    jb .len_lp
.got_len:
    lea edx, [ecx + 1]
    mov [rdi], edx
    xor eax, eax
.cp_lp:
    cmp eax, ecx
    je .cp_nul
    mov r8b, [rsi + rax]
    mov [rdi + 4 + rax], r8b
    add eax, 1
    jmp .cp_lp
.cp_nul:
    mov byte [rdi + 4 + rax], 0
    add eax, 1
.pad_lp:
    test eax, 3
    jz .pad_done
    mov byte [rdi + 4 + rax], 0
    add eax, 1
    jmp .pad_lp
.pad_done:
    lea eax, [eax + 4]
    ret

// Internal: wl_push_event(rdi=WlDisplay*, rsi=abi.InputEvent* ev)
// Enqueues 32-byte InputEvent into ev_ring[64]. If full, drops oldest event so latest is preserved.
wl_push_event:
    mov eax, [rdi + WlDisplay.ev_tail]
    mov ecx, [rdi + WlDisplay.ev_head]
    mov edx, eax
    sub edx, ecx
    cmp edx, WL_EV_RING_CAP
    jb .store
    add ecx, 1
    mov [rdi + WlDisplay.ev_head], ecx
.store:
    mov edx, eax
    and edx, WL_EV_RING_MASK
    shl edx, 5                      // slot * 32
    lea rcx, [rdi + WlDisplay.ev_ring]
    add rcx, rdx
    mov rdx, [rsi + 0]
    mov [rcx + 0], rdx
    mov rdx, [rsi + 8]
    mov [rcx + 8], rdx
    mov rdx, [rsi + 16]
    mov [rcx + 16], rdx
    mov rdx, [rsi + 24]
    mov [rcx + 24], rdx
    add eax, 1
    mov [rdi + WlDisplay.ev_tail], eax
    ret

// Internal: wl_send_raw(edi=sock_fd, rsi=buf, rdx=len, ecx=opt_fd_or_neg1) -> rax=0 ok / -errno
// Sends all bytes via sendmsg(MSG_NOSIGNAL), attaching opt_fd via SCM_RIGHTS when ecx >= 0.
wl_send_raw:
    frame save rbx, r12, r13, r14, locals(iov: abi.Iovec, msg: abi.Msghdr, cmsg: CmsghdrFd, pfd: abi.PollFd), align 16
        mov ebx, edi                // sock_fd
        mov r12, rsi                // cur_buf
        mov r13, rdx                // rem_len
        mov [rsp + frame.cmsg + CmsghdrFd.fd], ecx
        mov r14d, 40                // bounded EAGAIN poll retries
    .lp:
        test r13, r13
        jz .ok
        mov [rsp + frame.iov + abi.Iovec.iov_base], r12
        mov [rsp + frame.iov + abi.Iovec.iov_len], r13
        mov qword [rsp + frame.msg + abi.Msghdr.msg_name], 0
        mov dword [rsp + frame.msg + abi.Msghdr.msg_namelen], 0
        lea rax, [rsp + frame.iov]
        mov [rsp + frame.msg + abi.Msghdr.msg_iov], rax
        mov qword [rsp + frame.msg + abi.Msghdr.msg_iovlen], 1
        mov qword [rsp + frame.msg + abi.Msghdr.msg_control], 0
        mov qword [rsp + frame.msg + abi.Msghdr.msg_controllen], 0
        mov dword [rsp + frame.msg + abi.Msghdr.msg_flags], 0

        mov eax, [rsp + frame.cmsg + CmsghdrFd.fd]
        cmp eax, 0
        jl .do_send
        mov qword [rsp + frame.cmsg + CmsghdrFd.cmsg_len], CMSG_LEN_FD
        mov dword [rsp + frame.cmsg + CmsghdrFd.cmsg_level], abi.SOL_SOCKET
        mov dword [rsp + frame.cmsg + CmsghdrFd.cmsg_type], abi.SCM_RIGHTS
        lea rax, [rsp + frame.cmsg]
        mov [rsp + frame.msg + abi.Msghdr.msg_control], rax
        mov qword [rsp + frame.msg + abi.Msghdr.msg_controllen], CMSG_SPACE_FD
    .do_send:
        mov edi, ebx
        lea rsi, [rsp + frame.msg]
        mov edx, abi.MSG_NOSIGNAL
        call linux.sys_sendmsg
        test rax, rax
        jg .sent
        cmp rax, -abi.EINTR
        je .lp
        cmp rax, -abi.EAGAIN
        jne .done
        test r14d, r14d
        jz .eagain_fail
        sub r14d, 1
        mov [rsp + frame.pfd + abi.PollFd.fd], ebx
        mov word [rsp + frame.pfd + abi.PollFd.events], abi.POLLOUT
        mov word [rsp + frame.pfd + abi.PollFd.revents], 0
        lea rdi, [rsp + frame.pfd]
        mov esi, 1
        mov edx, 50
        call linux.sys_poll
        cmp rax, -abi.EINTR
        je .lp
        test rax, rax
        jl .done
        test word [rsp + frame.pfd + abi.PollFd.revents], abi.POLLERR | abi.POLLHUP
        jz .lp
        mov rax, -abi.EPIPE
        jmp .done
    .eagain_fail:
        mov rax, -abi.EAGAIN
        jmp .done
    .sent:
        mov dword [rsp + frame.cmsg + CmsghdrFd.fd], -1
        add r12, rax
        sub r13, rax
        jmp .lp
    .ok:
        xor eax, eax
    .done:
    end
    ret

// Internal: wl_dispatch_one(rdi=WlDisplay*, rsi=u8* msg_ptr, edx=msg_size) -> rax=0 ok / -errno
wl_dispatch_one:
    frame save rbx, r12, r13, r14, locals(tx: u32[8], ev: abi.InputEvent), align 16
        mov rbx, rdi                // WlDisplay*
        mov r12, rsi                // msg_ptr
        mov r13d, edx               // msg_size
        mov r8d, [r12 + 0]          // obj_id
        mov r9d, [r12 + 4]
        and r9d, 0xffff             // opcode

        // 0. wl_display (id 1): error(0) -> -EPIPE
        cmp r8d, WL_ID_DISPLAY
        jne .chk_reg
        test r9d, r9d
        jnz .ok
        mov rax, -abi.EPIPE
        jmp .done

    .chk_reg:
        // 1. wl_registry.global(name, interface_str, version)
        cmp r8d, WL_ID_REGISTRY
        jne .chk_cb
        test r9d, r9d
        jnz .ok
        cmp r13d, 20
        jb .ok
        mov r14d, [r12 + 8]         // global name
        mov r11d, [r12 + 12]        // str_len (including NUL)
        test r11d, r11d
        jz .ok
        lea eax, [r11d + 3]
        and eax, -4
        add eax, 16
        lea ecx, [eax + 4]
        cmp ecx, r13d
        ja .ok
        mov r13d, [r12 + rax]       // global version (saved in r13d across mem_eq)
        lea rdi, [r12 + 16]         // interface string

        // Match "wl_compositor" (14B)
        cmp r11d, 14
        jne .chk_shm
        lea rsi, [rel wl_s_comp]
        mov edx, 14
        call linux.mem_eq
        test rax, rax
        jz .ok
        mov [rbx + WlDisplay.comp_name], r14d
        cmp r13d, 4
        jbe .cv_ok
        mov r13d, 4
    .cv_ok:
        mov [rbx + WlDisplay.comp_ver], r13d
        or dword [rbx + WlDisplay.flags], WL_F_HAS_COMP
        jmp .ok

    .chk_shm:
        // Match "wl_shm" (7B)
        cmp r11d, 7
        jne .chk_xdg
        lea rsi, [rel wl_s_shm]
        mov edx, 7
        call linux.mem_eq
        test rax, rax
        jz .ok
        mov [rbx + WlDisplay.shm_name], r14d
        or dword [rbx + WlDisplay.flags], WL_F_HAS_SHM
        jmp .ok

    .chk_xdg:
        // Match "xdg_wm_base" (12B)
        cmp r11d, 12
        jne .chk_seat
        lea rsi, [rel wl_s_xdg]
        mov edx, 12
        call linux.mem_eq
        test rax, rax
        jz .ok
        mov [rbx + WlDisplay.xdg_name], r14d
        cmp r13d, 2
        jbe .xv_ok
        mov r13d, 2
    .xv_ok:
        mov [rbx + WlDisplay.xdg_ver], r13d
        or dword [rbx + WlDisplay.flags], WL_F_HAS_XDG
        jmp .ok

    .chk_seat:
        // Match "wl_seat" (8B)
        cmp r11d, 8
        jne .chk_decor
        lea rsi, [rel wl_s_seat]
        mov edx, 8
        call linux.mem_eq
        test rax, rax
        jz .ok
        mov [rbx + WlDisplay.seat_name], r14d
        cmp r13d, 5
        jbe .sv_ok
        mov r13d, 5
    .sv_ok:
        mov [rbx + WlDisplay.seat_ver], r13d
        or dword [rbx + WlDisplay.flags], WL_F_HAS_SEAT
        jmp .ok

    .chk_decor:
        // Match "zxdg_decoration_manager_v1" (27B) or "wp_cursor_shape_manager_v1" (27B)
        cmp r11d, 27
        jne .chk_blur
        lea rsi, [rel wl_s_decor]
        mov edx, 27
        call linux.mem_eq
        test rax, rax
        jz .chk_cshape
        mov [rbx + WlDisplay.decor_name], r14d
        or dword [rbx + WlDisplay.flags], WL_F_HAS_DECOR
        jmp .ok

    .chk_cshape:
        lea rdi, [r12 + 16]
        lea rsi, [rel wl_s_cshape]
        mov edx, 27
        call linux.mem_eq
        test rax, rax
        jz .ok
        mov [rbx + WlDisplay.cshape_mgr_name], r14d
        jmp .ok

    .chk_blur:
        // Match "org_kde_kwin_blur_manager" (26B incl. NUL)
        cmp r11d, 26
        jne .ok
        lea rsi, [rel wl_s_kwin_blur]
        mov edx, 26
        call linux.mem_eq
        test rax, rax
        jz .ok
        mov [rbx + WlDisplay.blur_mgr_name], r14d
        jmp .ok

    .chk_cb:
        // 2. wl_callback.done (id 3)
        cmp r8d, WL_ID_SYNC_CB
        jne .chk_xdg_wm
        or dword [rbx + WlDisplay.flags], WL_F_SYNC_DONE
        jmp .ok

    .chk_xdg_wm:
        // 3. xdg_wm_base.ping(serial) -> immediately send xdg_wm_base.pong(serial)
        cmp r8d, WL_ID_XDG_WM
        jne .chk_xdg_surf
        test r9d, r9d
        jnz .ok
        cmp r13d, 12
        jb .ok
        mov eax, [r12 + 8]
        mov dword [rsp + frame.tx + 0], WL_ID_XDG_WM
        mov dword [rsp + frame.tx + 4], (12 << 16) | XDG_WM_BASE_REQ_PONG
        mov [rsp + frame.tx + 8], eax
        mov edi, [rbx + WlDisplay.fd]
        lea rsi, [rsp + frame.tx]
        mov edx, 12
        mov ecx, -1
        call wl_send_raw
        jmp .done

    .chk_xdg_surf:
        // 4. xdg_surface.configure(serial): deferred ack + push EV_RESIZE if size changed
        cmp r8d, WL_ID_XDG_SURF
        jne .chk_toplevel
        test r9d, r9d
        jnz .ok
        cmp r13d, 12
        jb .ok
        mov eax, [r12 + 8]
        mov [rbx + WlDisplay.pending_serial], eax
        mov dword [rbx + WlDisplay.cfg_pending], 1
        or dword [rbx + WlDisplay.flags], WL_F_CONFIGURED
        test dword [rbx + WlDisplay.flags], WL_F_OPEN_DONE
        jz .ok
        mov eax, [rbx + WlDisplay.pending_w]
        mov ecx, [rbx + WlDisplay.pending_h]
        test eax, eax
        jz .ok
        test ecx, ecx
        jz .ok
        cmp eax, [rbx + WlDisplay.width]
        jne .push_res
        cmp ecx, [rbx + WlDisplay.height]
        je .ok
    .push_res:
        mov dword [rsp + frame.ev + abi.InputEvent.kind], abi.EV_RESIZE
        mov dword [rsp + frame.ev + abi.InputEvent.flags], 0
        mov [rsp + frame.ev + abi.InputEvent.a], eax
        mov [rsp + frame.ev + abi.InputEvent.b], ecx
        mov dword [rsp + frame.ev + abi.InputEvent.c], 1
        mov dword [rsp + frame.ev + abi.InputEvent.d], 0
        mov qword [rsp + frame.ev + abi.InputEvent.time_ms], 0
        mov rdi, rbx
        lea rsi, [rsp + frame.ev]
        call wl_push_event
        jmp .ok

    .chk_toplevel:
        // 5. xdg_toplevel.configure(0) / close(1)
        cmp r8d, WL_ID_TOPLEVEL
        jne .chk_seat_ev
        cmp r9d, XDG_TOPLEVEL_EV_CLOSE
        jne .chk_tl_cfg
        mov dword [rsp + frame.ev + abi.InputEvent.kind], abi.EV_CLOSE
        mov dword [rsp + frame.ev + abi.InputEvent.flags], 0
        mov dword [rsp + frame.ev + abi.InputEvent.a], 0
        mov dword [rsp + frame.ev + abi.InputEvent.b], 0
        mov dword [rsp + frame.ev + abi.InputEvent.c], 0
        mov dword [rsp + frame.ev + abi.InputEvent.d], 0
        mov qword [rsp + frame.ev + abi.InputEvent.time_ms], 0
        mov rdi, rbx
        lea rsi, [rsp + frame.ev]
        call wl_push_event
        jmp .ok
    .chk_tl_cfg:
        test r9d, r9d
        jnz .ok
        cmp r13d, 16
        jb .ok
        mov eax, [r12 + 8]          // w (0 = keep current)
        mov ecx, [r12 + 12]         // h (0 = keep current)
        mov [rbx + WlDisplay.pending_w], eax
        mov [rbx + WlDisplay.pending_h], ecx
        cmp r13d, 20
        jb .ok
        mov edx, [r12 + 16]         // states_byte_len
        mov eax, r13d
        sub eax, 20                 // clamp to available payload bytes
        cmp edx, eax
        jbe .tl_len_ok
        mov edx, eax
    .tl_len_ok:
        mov r8d, [rbx + WlDisplay.win_state]
        mov r9d, r8d
        and r9d, abi.WIN_STATE_CSD
        xor ecx, ecx
    .tl_st_lp:
        lea eax, [ecx + 4]
        cmp eax, edx
        ja .tl_st_done
        mov eax, [r12 + 20 + rcx]
        cmp eax, XDG_TOPLEVEL_STATE_MAXIMIZED
        jne .tl_st_fs
        or r9d, abi.WIN_STATE_MAXIMIZED
        jmp .tl_st_nx
    .tl_st_fs:
        cmp eax, XDG_TOPLEVEL_STATE_FULLSCREEN
        jne .tl_st_act
        or r9d, abi.WIN_STATE_FULLSCREEN
        jmp .tl_st_nx
    .tl_st_act:
        cmp eax, XDG_TOPLEVEL_STATE_ACTIVATED
        jne .tl_st_tiled
        or r9d, abi.WIN_STATE_FOCUSED
        jmp .tl_st_nx
    .tl_st_tiled:
        cmp eax, XDG_TOPLEVEL_STATE_TILED_LEFT
        jb .tl_st_nx
        cmp eax, XDG_TOPLEVEL_STATE_TILED_BOTTOM
        ja .tl_st_nx
        or r9d, abi.WIN_STATE_TILED
    .tl_st_nx:
        add ecx, 4
        jmp .tl_st_lp
    .tl_st_done:
        cmp r9d, r8d
        je .ok
        mov [rbx + WlDisplay.win_state], r9d
        test dword [rbx + WlDisplay.flags], WL_F_OPEN_DONE
        jz .ok
        mov dword [rsp + frame.ev + abi.InputEvent.kind], abi.EV_STATE
        mov [rsp + frame.ev + abi.InputEvent.flags], r9d
        mov dword [rsp + frame.ev + abi.InputEvent.a], 0
        mov dword [rsp + frame.ev + abi.InputEvent.b], 0
        mov dword [rsp + frame.ev + abi.InputEvent.c], 0
        mov dword [rsp + frame.ev + abi.InputEvent.d], 0
        mov qword [rsp + frame.ev + abi.InputEvent.time_ms], 0
        mov rdi, rbx
        lea rsi, [rsp + frame.ev]
        call wl_push_event
        jmp .ok

    .chk_seat_ev:
        // 6. wl_seat.capabilities(caps) -> get_keyboard & get_pointer
        mov eax, [rbx + WlDisplay.seat_id]
        test eax, eax
        jz .chk_kbd
        cmp r8d, eax
        jne .chk_kbd
        test r9d, r9d
        jnz .ok
        cmp r13d, 12
        jb .ok
        mov r14d, [r12 + 8]         // caps
        test r14d, WL_SEAT_CAP_KEYBOARD
        jz .seat_kbd_rem
        test dword [rbx + WlDisplay.flags], WL_F_HAS_KBD
        jnz .seat_ptr
        or dword [rbx + WlDisplay.flags], WL_F_HAS_KBD
        mov eax, [rbx + WlDisplay.next_id]
        mov [rbx + WlDisplay.kbd_id], eax
        add dword [rbx + WlDisplay.next_id], 1
        mov ecx, [rbx + WlDisplay.seat_id]
        mov [rsp + frame.tx + 0], ecx
        mov dword [rsp + frame.tx + 4], (12 << 16) | WL_SEAT_REQ_GET_KEYBOARD
        mov [rsp + frame.tx + 8], eax
        mov edi, [rbx + WlDisplay.fd]
        lea rsi, [rsp + frame.tx]
        mov edx, 12
        mov ecx, -1
        call wl_send_raw
        test rax, rax
        jnz .done
        jmp .seat_ptr
    .seat_kbd_rem:
        test dword [rbx + WlDisplay.flags], WL_F_HAS_KBD
        jz .seat_ptr
        and dword [rbx + WlDisplay.flags], ~WL_F_HAS_KBD
        mov ecx, [rbx + WlDisplay.kbd_id]
        mov dword [rbx + WlDisplay.kbd_id], 0
        mov dword [rbx + WlDisplay.mods], 0
        mov dword [rbx + WlDisplay.raw_mods], 0
        cmp dword [rbx + WlDisplay.seat_ver], 3
        jb .seat_ptr
        test ecx, ecx
        jz .seat_ptr
        // wl_keyboard.release (opcode 0, 8 bytes)
        mov [rsp + frame.tx + 0], ecx
        mov dword [rsp + frame.tx + 4], (8 << 16) | 0
        mov edi, [rbx + WlDisplay.fd]
        lea rsi, [rsp + frame.tx]
        mov edx, 8
        mov ecx, -1
        call wl_send_raw
        test rax, rax
        jnz .done
    .seat_ptr:
        test r14d, WL_SEAT_CAP_POINTER
        jz .seat_ptr_rem
        test dword [rbx + WlDisplay.flags], WL_F_HAS_PTR
        jnz .ok
        or dword [rbx + WlDisplay.flags], WL_F_HAS_PTR
        mov eax, [rbx + WlDisplay.next_id]
        mov [rbx + WlDisplay.ptr_id], eax
        add dword [rbx + WlDisplay.next_id], 1
        mov ecx, [rbx + WlDisplay.seat_id]
        mov [rsp + frame.tx + 0], ecx
        mov dword [rsp + frame.tx + 4], (12 << 16) | WL_SEAT_REQ_GET_POINTER
        mov [rsp + frame.tx + 8], eax
        mov edi, [rbx + WlDisplay.fd]
        lea rsi, [rsp + frame.tx]
        mov edx, 12
        mov ecx, -1
        call wl_send_raw
        test rax, rax
        jnz .done
        mov ecx, [rbx + WlDisplay.cshape_mgr_id]
        test ecx, ecx
        jz .ok
        mov eax, [rbx + WlDisplay.next_id]
        mov [rbx + WlDisplay.cshape_dev_id], eax
        add dword [rbx + WlDisplay.next_id], 1
        mov [rsp + frame.tx + 0], ecx
        mov dword [rsp + frame.tx + 4], (16 << 16) | WP_CURSOR_SHAPE_MGR_REQ_GET_POINTER
        mov [rsp + frame.tx + 8], eax
        mov edx, [rbx + WlDisplay.ptr_id]
        mov [rsp + frame.tx + 12], edx
        mov edi, [rbx + WlDisplay.fd]
        lea rsi, [rsp + frame.tx]
        mov edx, 16
        mov ecx, -1
        call wl_send_raw
        jmp .done
    .seat_ptr_rem:
        test dword [rbx + WlDisplay.flags], WL_F_HAS_PTR
        jz .ok
        and dword [rbx + WlDisplay.flags], ~WL_F_HAS_PTR
        mov r14d, [rbx + WlDisplay.ptr_id]
        mov dword [rbx + WlDisplay.ptr_id], 0
        mov eax, [rbx + WlDisplay.cshape_dev_id]
        test eax, eax
        jz .seat_ptr_rel
        mov dword [rbx + WlDisplay.cshape_dev_id], 0
        mov [rsp + frame.tx + 0], eax
        mov dword [rsp + frame.tx + 4], (8 << 16) | WP_CURSOR_SHAPE_DEV_REQ_DESTROY
        mov edi, [rbx + WlDisplay.fd]
        lea rsi, [rsp + frame.tx]
        mov edx, 8
        mov ecx, -1
        call wl_send_raw
        test rax, rax
        jnz .done
    .seat_ptr_rel:
        cmp dword [rbx + WlDisplay.seat_ver], 3
        jb .ok
        test r14d, r14d
        jz .ok
        // wl_pointer.release (opcode 1, 8 bytes)
        mov [rsp + frame.tx + 0], r14d
        mov dword [rsp + frame.tx + 4], (8 << 16) | 1
        mov edi, [rbx + WlDisplay.fd]
        lea rsi, [rsp + frame.tx]
        mov edx, 8
        mov ecx, -1
        call wl_send_raw
        jmp .done

    .chk_kbd:
        // 7. wl_keyboard events: keymap(0), enter(1), leave(2), key(3), modifiers(4), repeat_info(5)
        mov eax, [rbx + WlDisplay.kbd_id]
        test eax, eax
        jz .chk_ptr
        cmp r8d, eax
        jne .chk_ptr

        cmp r9d, WL_KEYBOARD_EV_KEY
        jne .kbd_keymap
        cmp r13d, 24
        jb .ok
        mov eax, [r12 + 12]         // time (u32 ms)
        mov r14d, [r12 + 16]        // key (evdev)
        mov edx, [r12 + 20]         // state (0=release, 1=press)
        mov r8d, abi.EVF_RELEASE
        test edx, edx
        jz .kbd_key_fill
        mov r8d, abi.EVF_PRESS
    .kbd_key_fill:
        mov dword [rsp + frame.ev + abi.InputEvent.kind], abi.EV_KEY
        mov [rsp + frame.ev + abi.InputEvent.flags], r8d
        mov [rsp + frame.ev + abi.InputEvent.a], r14d
        mov edx, [rbx + WlDisplay.mods]
        mov [rsp + frame.ev + abi.InputEvent.b], edx
        mov dword [rsp + frame.ev + abi.InputEvent.c], 0
        mov dword [rsp + frame.ev + abi.InputEvent.d], 0
        mov [rsp + frame.ev + abi.InputEvent.time_ms], rax

        cmp dword [rbx + WlDisplay.xkb_map + xkb.XkbKeymap.valid], 0
        je .kbd_key_push

        // Lookup active symbol with raw XKB modifiers & group
        lea rdi, [rbx + WlDisplay.xkb_map]
        mov esi, r14d
        mov edx, [rbx + WlDisplay.raw_mods]
        mov ecx, [rbx + WlDisplay.xkb_group]
        call xkb.xkb_lookup
        mov r13d, eax
        mov [rsp + frame.ev + abi.InputEvent.c], eax

        // Lookup unmodified base symbol -> canonical QWERTY evdev for shortcuts
        lea rdi, [rbx + WlDisplay.xkb_map]
        mov esi, r14d
        xor edx, edx
        mov ecx, [rbx + WlDisplay.xkb_group]
        call xkb.xkb_lookup
        mov edi, eax
        call xkb.xkb_sym_to_canon_evdev
        test eax, eax
        jnz .kbd_set_canon
        test r13d, xkb.XKB_SP_FLAG
        jz .kbd_key_push
        mov eax, r13d
        and eax, 0xFF
    .kbd_set_canon:
        mov [rsp + frame.ev + abi.InputEvent.a], eax
    .kbd_key_push:
        mov rdi, rbx
        lea rsi, [rsp + frame.ev]
        call wl_push_event
        jmp .ok

    .kbd_keymap:
        test r9d, r9d
        jnz .kbd_enter
        cmp r13d, 16
        jb .ok
        // Pop one SCM_RIGHTS fd from fd_q (if available)
        mov eax, [rbx + WlDisplay.fd_q_head]
        cmp eax, [rbx + WlDisplay.fd_q_tail]
        je .ok
        mov ecx, eax
        and ecx, WL_FD_Q_MASK
        mov r14d, [rbx + WlDisplay.fd_q + rcx * 4]
        add eax, 1
        mov [rbx + WlDisplay.fd_q_head], eax
        test r14d, r14d
        js .ok

        // Compile XKB v1 keymap if format == 1 and 0 < size <= 1048576
        cmp dword [r12 + 8], WL_KEYBOARD_KEYMAP_FORMAT_XKB_V1
        jne .kbd_km_close
        mov r13d, [r12 + 12]
        test r13d, r13d
        jz .kbd_km_close
        cmp r13d, 1048576
        ja .kbd_km_close

        xor edi, edi
        mov esi, r13d
        mov edx, abi.PROT_READ
        mov ecx, abi.MAP_PRIVATE
        mov r8d, r14d
        xor r9d, r9d
        call linux.sys_mmap
        cmp rax, -4095
        jae .kbd_km_close
        mov r12, rax

        lea rdi, [rbx + WlDisplay.xkb_map]
        mov rsi, r12
        mov edx, r13d
        call xkb.xkb_compile

        mov rdi, r12
        mov rsi, r13
        call linux.sys_munmap

    .kbd_km_close:
        mov edi, r14d
        call linux.sys_close
        jmp .ok

    .kbd_enter:
        cmp r9d, WL_KEYBOARD_EV_ENTER
        jne .kbd_leave
        or dword [rbx + WlDisplay.win_state], abi.WIN_STATE_FOCUSED
        mov dword [rsp + frame.ev + abi.InputEvent.kind], abi.EV_FOCUS
        mov dword [rsp + frame.ev + abi.InputEvent.flags], 1
        mov dword [rsp + frame.ev + abi.InputEvent.a], 0
        mov dword [rsp + frame.ev + abi.InputEvent.b], 0
        mov dword [rsp + frame.ev + abi.InputEvent.c], 0
        mov dword [rsp + frame.ev + abi.InputEvent.d], 0
        mov qword [rsp + frame.ev + abi.InputEvent.time_ms], 0
        mov rdi, rbx
        lea rsi, [rsp + frame.ev]
        call wl_push_event
        jmp .ok

    .kbd_leave:
        cmp r9d, WL_KEYBOARD_EV_LEAVE
        jne .kbd_mods
        // Clear modifier state on keyboard leave; window focus is governed by xdg_toplevel ACTIVATED
        mov dword [rbx + WlDisplay.mods], 0
        mov dword [rbx + WlDisplay.raw_mods], 0
        jmp .ok

    .kbd_mods:
        cmp r9d, WL_KEYBOARD_EV_MODIFIERS
        jne .kbd_rep
        cmp r13d, 28
        jb .ok
        mov eax, [r12 + 12]         // depressed
        or eax, [r12 + 16]          // latched
        mov ecx, [r12 + 20]         // locked
        and ecx, 2                  // CapsLock bit
        or eax, ecx                 // eff = depressed | latched | (locked & 2)
        mov [rbx + WlDisplay.raw_mods], eax
        mov edx, [r12 + 24]         // group
        mov [rbx + WlDisplay.xkb_group], edx
        mov ecx, eax
        and ecx, 0x0F               // Shift(0)->1, Caps(1)->2, Ctrl(2)->4, Alt(3)->8
        test eax, 0x40              // Super/Mod4 (bit 6)
        jz .kbd_mods_st
        or ecx, abi.MOD_SUPER
    .kbd_mods_st:
        mov [rbx + WlDisplay.mods], ecx
        jmp .ok

    .kbd_rep:
        cmp r9d, WL_KEYBOARD_EV_REPEAT_INFO
        jne .ok
        cmp r13d, 16
        jb .ok
        mov eax, [r12 + 8]          // rate
        mov ecx, [r12 + 12]         // delay_ms
        mov [rbx + WlDisplay.repeat_rate], eax
        mov [rbx + WlDisplay.repeat_delay_ms], ecx
        jmp .ok

    .chk_ptr:
        // 8. wl_pointer events: enter(0), motion(2), button(3), axis(4)
        mov eax, [rbx + WlDisplay.ptr_id]
        test eax, eax
        jz .chk_buf_rel
        cmp r8d, eax
        jne .chk_buf_rel

        cmp r9d, WL_POINTER_EV_MOTION
        jne .ptr_btn
        cmp r13d, 20
        jb .ok
        mov edx, [r12 + 8]          // time
        mov eax, [r12 + 12]         // sx (24.8)
        sar eax, 8
        mov ecx, [r12 + 16]         // sy (24.8)
        sar ecx, 8
        mov [rbx + WlDisplay.ptr_x], eax
        mov [rbx + WlDisplay.ptr_y], ecx
        mov dword [rsp + frame.ev + abi.InputEvent.kind], abi.EV_POINTER_MOTION
        mov dword [rsp + frame.ev + abi.InputEvent.flags], 0
        mov [rsp + frame.ev + abi.InputEvent.a], eax
        mov [rsp + frame.ev + abi.InputEvent.b], ecx
        mov dword [rsp + frame.ev + abi.InputEvent.c], 0
        mov dword [rsp + frame.ev + abi.InputEvent.d], 0
        mov [rsp + frame.ev + abi.InputEvent.time_ms], rdx
        mov rdi, rbx
        lea rsi, [rsp + frame.ev]
        call wl_push_event
        jmp .ok

    .ptr_btn:
        cmp r9d, WL_POINTER_EV_BUTTON
        jne .ptr_axis
        cmp r13d, 24
        jb .ok
        mov eax, [r12 + 8]          // serial
        mov [rbx + WlDisplay.btn_serial], eax
        mov r10d, [r12 + 12]        // time
        mov eax, [r12 + 16]         // Linux BTN_*
        mov ecx, [r12 + 20]         // state (0=up, 1=down)
        mov edx, abi.BTN_LEFT
        cmp eax, LINUX_BTN_LEFT
        je .ptr_btn_ok
        mov edx, abi.BTN_MIDDLE
        cmp eax, LINUX_BTN_MIDDLE
        je .ptr_btn_ok
        mov edx, abi.BTN_RIGHT
        cmp eax, LINUX_BTN_RIGHT
        jne .ok
    .ptr_btn_ok:
        mov r8d, abi.EVF_RELEASE
        test ecx, ecx
        jz .ptr_btn_push
        mov r8d, abi.EVF_PRESS
    .ptr_btn_push:
        mov dword [rsp + frame.ev + abi.InputEvent.kind], abi.EV_POINTER_BUTTON
        mov [rsp + frame.ev + abi.InputEvent.flags], r8d
        mov eax, [rbx + WlDisplay.ptr_x]
        mov [rsp + frame.ev + abi.InputEvent.a], eax
        mov eax, [rbx + WlDisplay.ptr_y]
        mov [rsp + frame.ev + abi.InputEvent.b], eax
        mov [rsp + frame.ev + abi.InputEvent.c], edx
        mov eax, [rbx + WlDisplay.mods]
        mov [rsp + frame.ev + abi.InputEvent.d], eax
        mov [rsp + frame.ev + abi.InputEvent.time_ms], r10
        mov rdi, rbx
        lea rsi, [rsp + frame.ev]
        call wl_push_event
        jmp .ok

    .ptr_axis:
        cmp r9d, WL_POINTER_EV_AXIS
        jne .ptr_enter
        cmp r13d, 20
        jb .ok
        cmp dword [r12 + 12], 0     // axis == 0 (vertical)
        jne .ok
        mov eax, [r12 + 16]         // signed 24.8 value
        test eax, eax
        jz .ok
        mov ecx, 1
        cmp eax, 0
        jge .ptr_axis_push
        mov ecx, -1
    .ptr_axis_push:
        mov edx, [r12 + 8]          // time
        mov dword [rsp + frame.ev + abi.InputEvent.kind], abi.EV_POINTER_AXIS
        mov dword [rsp + frame.ev + abi.InputEvent.flags], 0
        mov [rsp + frame.ev + abi.InputEvent.a], ecx
        mov dword [rsp + frame.ev + abi.InputEvent.b], 0
        mov dword [rsp + frame.ev + abi.InputEvent.c], 0
        mov dword [rsp + frame.ev + abi.InputEvent.d], 0
        mov [rsp + frame.ev + abi.InputEvent.time_ms], rdx
        mov rdi, rbx
        lea rsi, [rsp + frame.ev]
        call wl_push_event
        jmp .ok

    .ptr_enter:
        test r9d, r9d
        jnz .ptr_leave
        cmp r13d, 24
        jb .ok
        mov eax, [r12 + 8]          // serial
        mov [rbx + WlDisplay.ptr_enter_serial], eax
        mov eax, [r12 + 16]
        sar eax, 8
        mov ecx, [r12 + 20]
        sar ecx, 8
        mov [rbx + WlDisplay.ptr_x], eax
        mov [rbx + WlDisplay.ptr_y], ecx
        mov dword [rsp + frame.ev + abi.InputEvent.kind], abi.EV_POINTER_MOTION
        mov dword [rsp + frame.ev + abi.InputEvent.flags], 0
        mov [rsp + frame.ev + abi.InputEvent.a], eax
        mov [rsp + frame.ev + abi.InputEvent.b], ecx
        mov dword [rsp + frame.ev + abi.InputEvent.c], 0
        mov dword [rsp + frame.ev + abi.InputEvent.d], 0
        mov qword [rsp + frame.ev + abi.InputEvent.time_ms], 0
        mov rdi, rbx
        lea rsi, [rsp + frame.ev]
        call wl_push_event
        jmp .ok

    .ptr_leave:
        cmp r9d, WL_POINTER_EV_LEAVE
        jne .ok
        mov dword [rsp + frame.ev + abi.InputEvent.kind], abi.EV_POINTER_MOTION
        mov dword [rsp + frame.ev + abi.InputEvent.flags], 0
        mov dword [rsp + frame.ev + abi.InputEvent.a], -1
        mov dword [rsp + frame.ev + abi.InputEvent.b], -1
        mov dword [rsp + frame.ev + abi.InputEvent.c], 0
        mov dword [rsp + frame.ev + abi.InputEvent.d], 0
        mov qword [rsp + frame.ev + abi.InputEvent.time_ms], 0
        mov rdi, rbx
        lea rsi, [rsp + frame.ev]
        call wl_push_event
        jmp .ok

    .chk_buf_rel:
        // 9. wl_buffer.release() [opcode 0, size 8] -> clear buf_busy[i]
        test r9d, r9d
        jnz .ok
        cmp r13d, 8
        jb .ok
        xor ecx, ecx
    .rel_lp:
        cmp ecx, WL_BUF_SLOTS
        jae .ok
        cmp [rbx + WlDisplay.buf_id + rcx * 4], r8d
        je .rel_hit
        add ecx, 1
        jmp .rel_lp
    .rel_hit:
        mov dword [rbx + WlDisplay.buf_busy + rcx * 4], 0

    .ok:
        xor eax, eax
    .done:
    end
    ret

wl_s_comp:      byte "wl_compositor", 0
wl_s_shm:       byte "wl_shm", 0
wl_s_xdg:       byte "xdg_wm_base", 0
wl_s_seat:      byte "wl_seat", 0
wl_s_decor:     byte "zxdg_decoration_manager_v1", 0
wl_s_cshape:    byte "wp_cursor_shape_manager_v1", 0
wl_s_kwin_blur: byte "org_kde_kwin_blur_manager", 0
wl_s_hypr_sig:  byte "HYPRLAND_INSTANCE_SIGNATURE=", 0
wl_s_memfd:     byte "rotom-shm", 0

// Internal: wl_poll_internal(rdi=WlDisplay*, esi=timeout_ms) -> rax=0 ok / -errno
// When timeout_ms > 0, waits with poll(POLLIN); always drains non-blockingly with MSG_DONTWAIT|MSG_CMSG_CLOEXEC
// and closes every received SCM_RIGHTS fd so keymap fds never leak.
wl_poll_internal:
    frame save rbx, r12, r13, r14, r15, locals(pfd: abi.PollFd, iov: abi.Iovec, msg: abi.Msghdr, cbuf: u8[256], ev: abi.InputEvent), align 16
        test rdi, rdi
        jz .bad
        mov rbx, rdi
        mov eax, [rbx + WlDisplay.fd]
        test eax, eax
        js .bad
        test esi, esi
        jz .recv_lp

        mov [rsp + frame.pfd + abi.PollFd.fd], eax
        mov word [rsp + frame.pfd + abi.PollFd.events], abi.POLLIN
        mov word [rsp + frame.pfd + abi.PollFd.revents], 0
        lea rdi, [rsp + frame.pfd]
        mov edx, esi                // timeout_ms
        mov esi, 1
        call linux.sys_poll
        test rax, rax
        jl .poll_err
        jz .parse
        test word [rsp + frame.pfd + abi.PollFd.revents], abi.POLLERR | abi.POLLHUP
        jnz .hup

    .recv_lp:
        mov r13d, [rbx + WlDisplay.rx_len]
        mov eax, WL_RX_BUF_CAP
        sub eax, r13d
        jz .parse
        lea rcx, [rbx + WlDisplay.rx_buf]
        add rcx, r13
        mov [rsp + frame.iov + abi.Iovec.iov_base], rcx
        mov [rsp + frame.iov + abi.Iovec.iov_len], rax
        mov qword [rsp + frame.msg + abi.Msghdr.msg_name], 0
        mov dword [rsp + frame.msg + abi.Msghdr.msg_namelen], 0
        lea rax, [rsp + frame.iov]
        mov [rsp + frame.msg + abi.Msghdr.msg_iov], rax
        mov qword [rsp + frame.msg + abi.Msghdr.msg_iovlen], 1
        lea rax, [rsp + frame.cbuf]
        mov [rsp + frame.msg + abi.Msghdr.msg_control], rax
        mov qword [rsp + frame.msg + abi.Msghdr.msg_controllen], 256
        mov dword [rsp + frame.msg + abi.Msghdr.msg_flags], 0

        mov edi, [rbx + WlDisplay.fd]
        lea rsi, [rsp + frame.msg]
        mov edx, abi.MSG_DONTWAIT | abi.MSG_CMSG_CLOEXEC
        call linux.sys_recvmsg
        test rax, rax
        jg .got_bytes
        jz .hup
        cmp rax, -abi.EAGAIN
        je .parse
        cmp rax, -abi.EINTR
        je .recv_lp
        jmp .done

    .got_bytes:
        add [rbx + WlDisplay.rx_len], eax
        // Queue ancillary SCM_RIGHTS fds (e.g. wl_keyboard.keymap) into fd_q; close on overflow.
        mov r14, [rsp + frame.msg + abi.Msghdr.msg_controllen]
        cmp r14, 20
        jb .parse
        xor r13d, r13d              // cmsg offset
    .cmsg_lp:
        lea rax, [r13 + 16]
        cmp rax, r14
        ja .parse
        lea rcx, [rsp + frame.cbuf]
        add rcx, r13
        mov r12, [rcx + abi.Cmsghdr.cmsg_len]
        cmp r12, 16
        jb .parse
        lea rax, [r13 + r12]
        cmp rax, r14
        ja .parse
        cmp dword [rcx + abi.Cmsghdr.cmsg_level], abi.SOL_SOCKET
        jne .cmsg_nx
        cmp dword [rcx + abi.Cmsghdr.cmsg_type], abi.SCM_RIGHTS
        jne .cmsg_nx
        mov r15d, 16                // fd byte offset inside cmsg
    .fd_lp:
        lea rax, [r15 + 4]
        cmp rax, r12
        ja .cmsg_nx
        lea rcx, [rsp + frame.cbuf]
        add rcx, r13
        mov edi, [rcx + r15]
        mov eax, [rbx + WlDisplay.fd_q_tail]
        mov edx, eax
        sub edx, [rbx + WlDisplay.fd_q_head]
        cmp edx, WL_FD_Q_CAP
        jae .fd_overflow
        mov edx, eax
        and edx, WL_FD_Q_MASK
        mov [rbx + WlDisplay.fd_q + rdx * 4], edi
        add eax, 1
        mov [rbx + WlDisplay.fd_q_tail], eax
        jmp .fd_next
    .fd_overflow:
        call linux.sys_close
    .fd_next:
        add r15, 4
        jmp .fd_lp
    .cmsg_nx:
        add r12, 7
        and r12, -8
        add r13, r12
        jmp .cmsg_lp

    .parse:
        xor r13d, r13d              // cursor inside rx_buf
        mov r14d, [rbx + WlDisplay.rx_len]
    .msg_lp:
        mov eax, r14d
        sub eax, r13d
        cmp eax, 8
        jb .compact
        lea rsi, [rbx + WlDisplay.rx_buf]
        add rsi, r13
        mov r15d, [rsi + 4]
        shr r15d, 16                // msg_size
        cmp r15d, 8
        jb .hup
        cmp r15d, eax
        ja .compact
        mov rdi, rbx
        mov edx, r15d
        call wl_dispatch_one
        test rax, rax
        jnz .done
        add r13d, r15d
        jmp .msg_lp

    .compact:
        mov eax, r14d
        sub eax, r13d
        mov [rbx + WlDisplay.rx_len], eax
        test r13d, r13d
        jz .ok
        test eax, eax
        jz .recv_lp
        lea rdi, [rbx + WlDisplay.rx_buf]
        lea rsi, [rbx + WlDisplay.rx_buf]
        add rsi, r13
        mov edx, eax
        call linux.mem_copy
        jmp .recv_lp

    .ok:
        xor eax, eax
        jmp .done
    .poll_err:
        cmp rax, -abi.EINTR
        je .ok
        jmp .done
    .hup:
        mov dword [rsp + frame.ev + abi.InputEvent.kind], abi.EV_CLOSE
        mov dword [rsp + frame.ev + abi.InputEvent.flags], 0
        mov dword [rsp + frame.ev + abi.InputEvent.a], 0
        mov dword [rsp + frame.ev + abi.InputEvent.b], 0
        mov dword [rsp + frame.ev + abi.InputEvent.c], 0
        mov dword [rsp + frame.ev + abi.InputEvent.d], 0
        mov qword [rsp + frame.ev + abi.InputEvent.time_ms], 0
        mov rdi, rbx
        lea rsi, [rsp + frame.ev]
        call wl_push_event
        mov rax, -abi.EPIPE
        jmp .done
    .bad:
        mov rax, -abi.EINVAL
    .done:
    end
    ret

// Internal: wl_recreate_shm(rdi=WlDisplay*, esi=new_w, edx=new_h) -> rax=0 ok / -errno
// Destroys old triple-buffered SHM pool/buffers and allocates a new ARGB8888 3-slot pool.
wl_recreate_shm:
    frame save rbx, r12, r13, r14, r15, locals(tx: u32[32]), align 16
        test rdi, rdi
        jz .bad
        test esi, esi
        jz .bad
        test edx, edx
        jz .bad
        cmp esi, 8192
        ja .bad
        cmp edx, 8192
        ja .bad
        mov rbx, rdi
        mov r14d, esi               // new_w
        mov r15d, edx               // new_h

        // Destroy old wl_buffer[0..2] + wl_shm_pool if active
        cmp dword [rbx + WlDisplay.pool_id], 0
        je .unmap_old
        mov eax, [rbx + WlDisplay.buf_id + 0]
        mov [rsp + frame.tx + 0], eax
        mov dword [rsp + frame.tx + 4], (8 << 16) | WL_BUFFER_REQ_DESTROY
        mov eax, [rbx + WlDisplay.buf_id + 4]
        mov [rsp + frame.tx + 8], eax
        mov dword [rsp + frame.tx + 12], (8 << 16) | WL_BUFFER_REQ_DESTROY
        mov eax, [rbx + WlDisplay.buf_id + 8]
        mov [rsp + frame.tx + 16], eax
        mov dword [rsp + frame.tx + 20], (8 << 16) | WL_BUFFER_REQ_DESTROY
        mov eax, [rbx + WlDisplay.pool_id]
        mov [rsp + frame.tx + 24], eax
        mov dword [rsp + frame.tx + 28], (8 << 16) | WL_SHM_POOL_REQ_DESTROY
        mov edi, [rbx + WlDisplay.fd]
        lea rsi, [rsp + frame.tx]
        mov edx, 32
        mov ecx, -1
        call wl_send_raw
        mov dword [rbx + WlDisplay.pool_id], 0
        mov dword [rbx + WlDisplay.buf_id + 0], 0
        mov dword [rbx + WlDisplay.buf_id + 4], 0
        mov dword [rbx + WlDisplay.buf_id + 8], 0
        mov dword [rbx + WlDisplay.buf_busy + 0], 0
        mov dword [rbx + WlDisplay.buf_busy + 4], 0
        mov dword [rbx + WlDisplay.buf_busy + 8], 0

    .unmap_old:
        mov rdi, [rbx + WlDisplay.shm_ptr]
        test rdi, rdi
        jz .close_old_fd
        mov rsi, [rbx + WlDisplay.shm_size]
        call linux.sys_munmap
        mov qword [rbx + WlDisplay.shm_ptr], 0
        mov qword [rbx + WlDisplay.shm_size], 0
    .close_old_fd:
        mov edi, [rbx + WlDisplay.shm_fd]
        cmp edi, 0
        jl .alloc_new
        call linux.sys_close
        mov dword [rbx + WlDisplay.shm_fd], -1

    .alloc_new:
        mov [rbx + WlDisplay.width], r14d
        mov [rbx + WlDisplay.height], r15d
        mov dword [rbx + WlDisplay.last_slot], 2

        mov eax, r14d
        mul r15                     // rdx:rax = w * h
        shl rax, 2                  // frame_bytes = w * h * 4
        mov [rbx + WlDisplay.frame_bytes], rax
        lea r12, [rax + rax * 2]    // shm_size = 3 * frame_bytes
        mov [rbx + WlDisplay.shm_size], r12

        lea rdi, [rel wl_s_memfd]
        mov esi, abi.MFD_CLOEXEC
        call linux.sys_memfd_create
        test rax, rax
        jl .done
        mov [rbx + WlDisplay.shm_fd], eax

        mov edi, eax
        mov rsi, r12
        call linux.sys_ftruncate
        test rax, rax
        jl .done

        xor edi, edi
        mov rsi, r12
        mov edx, abi.PROT_READ | abi.PROT_WRITE
        mov ecx, abi.MAP_SHARED
        mov r8d, [rbx + WlDisplay.shm_fd]
        xor r9d, r9d
        call linux.sys_mmap
        cmp rax, -4095
        jae .nomem
        mov [rbx + WlDisplay.shm_ptr], rax

        // Allocate strictly monotonic IDs: pool_id, buf_id[0..2]
        mov r13d, [rbx + WlDisplay.next_id]
        mov [rbx + WlDisplay.pool_id], r13d
        lea eax, [r13d + 1]
        mov [rbx + WlDisplay.buf_id + 0], eax
        lea eax, [r13d + 2]
        mov [rbx + WlDisplay.buf_id + 4], eax
        lea eax, [r13d + 3]
        mov [rbx + WlDisplay.buf_id + 8], eax
        add dword [rbx + WlDisplay.next_id], 4
        mov dword [rbx + WlDisplay.buf_busy + 0], 0
        mov dword [rbx + WlDisplay.buf_busy + 4], 0
        mov dword [rbx + WlDisplay.buf_busy + 8], 0

        // wl_shm.create_pool(pool_id, shm_fd via SCM_RIGHTS, shm_size)
        mov dword [rsp + frame.tx + 0], WL_ID_SHM
        mov dword [rsp + frame.tx + 4], (16 << 16) | WL_SHM_REQ_CREATE_POOL
        mov [rsp + frame.tx + 8], r13d
        mov [rsp + frame.tx + 12], r12d
        mov edi, [rbx + WlDisplay.fd]
        lea rsi, [rsp + frame.tx]
        mov edx, 16
        mov ecx, [rbx + WlDisplay.shm_fd]
        call wl_send_raw
        test rax, rax
        jnz .done

        // Create 3 ARGB8888 wl_buffer objects at offsets 0, frame_bytes, 2*frame_bytes (96B)
        mov r12d, r14d
        shl r12d, 2                 // stride = w * 4
        mov r8, [rbx + WlDisplay.frame_bytes]
        lea r9, [r8 + r8]           // 2 * frame_bytes

        // Slot 0 (offset 0)
        mov [rsp + frame.tx + 0], r13d
        mov dword [rsp + frame.tx + 4], (32 << 16) | WL_SHM_POOL_REQ_CREATE_BUF
        mov eax, [rbx + WlDisplay.buf_id + 0]
        mov [rsp + frame.tx + 8], eax
        mov dword [rsp + frame.tx + 12], 0
        mov [rsp + frame.tx + 16], r14d
        mov [rsp + frame.tx + 20], r15d
        mov [rsp + frame.tx + 24], r12d
        mov dword [rsp + frame.tx + 28], WL_SHM_FORMAT_ARGB8888

        // Slot 1 (offset frame_bytes)
        mov [rsp + frame.tx + 32], r13d
        mov dword [rsp + frame.tx + 36], (32 << 16) | WL_SHM_POOL_REQ_CREATE_BUF
        mov eax, [rbx + WlDisplay.buf_id + 4]
        mov [rsp + frame.tx + 40], eax
        mov [rsp + frame.tx + 44], r8d
        mov [rsp + frame.tx + 48], r14d
        mov [rsp + frame.tx + 52], r15d
        mov [rsp + frame.tx + 56], r12d
        mov dword [rsp + frame.tx + 60], WL_SHM_FORMAT_ARGB8888

        // Slot 2 (offset 2 * frame_bytes)
        mov [rsp + frame.tx + 64], r13d
        mov dword [rsp + frame.tx + 68], (32 << 16) | WL_SHM_POOL_REQ_CREATE_BUF
        mov eax, [rbx + WlDisplay.buf_id + 8]
        mov [rsp + frame.tx + 72], eax
        mov [rsp + frame.tx + 76], r9d
        mov [rsp + frame.tx + 80], r14d
        mov [rsp + frame.tx + 84], r15d
        mov [rsp + frame.tx + 88], r12d
        mov dword [rsp + frame.tx + 92], WL_SHM_FORMAT_ARGB8888

        mov edi, [rbx + WlDisplay.fd]
        lea rsi, [rsp + frame.tx]
        mov edx, 96
        mov ecx, -1
        call wl_send_raw
        jmp .done

    .nomem:
        mov rax, -abi.ENOMEM
        jmp .done
    .bad:
        mov rax, -abi.EINVAL
    .done:
    end
    ret

// ============================================================================
// Public API
// ============================================================================

// wl_open(rdi=WlDisplay*, rsi=envp, rdx=abi.DisplayOpts*) -> rax=0 ok / -errno
wl_open:
    frame save rbx, r12, r13, r14, r15, locals(sa: abi.SockAddrUn, tx: u8[256], title_p: u64, appid_p: u64, bg_alpha: u32, backend_mode: u32), align 16
        test rdi, rdi
        jz .bad
        test rsi, rsi
        jz .bad
        test rdx, rdx
        jz .bad
        mov rbx, rdi                // WlDisplay*
        mov r13, rsi                // envp
        mov eax, [rdx + abi.DisplayOpts.backend_mode]
        mov [rsp + frame.backend_mode], eax
        mov r14d, [rdx + abi.DisplayOpts.width]
        test r14d, r14d
        jnz .w_ok
        mov r14d, abi.DEFAULT_WIN_W
    .w_ok:
        mov r15d, [rdx + abi.DisplayOpts.height]
        test r15d, r15d
        jnz .h_ok
        mov r15d, abi.DEFAULT_WIN_H
    .h_ok:
        mov eax, [rdx + abi.DisplayOpts.bg_alpha]
        mov [rsp + frame.bg_alpha], eax
        mov rax, [rdx + abi.DisplayOpts.title_cstr]
        mov [rsp + frame.title_p], rax
        mov rax, [rdx + abi.DisplayOpts.app_id_cstr]
        mov [rsp + frame.appid_p], rax

        // Zero WlDisplay and initialize defaults
        mov rdi, rbx
        mov esi, WlDisplay.SIZE
        call linux.mem_zero
        mov [rbx + WlDisplay.width], r14d
        mov [rbx + WlDisplay.height], r15d
        mov dword [rbx + WlDisplay.repeat_rate], 35
        mov dword [rbx + WlDisplay.repeat_delay_ms], 300
        mov dword [rbx + WlDisplay.fd], -1
        mov dword [rbx + WlDisplay.shm_fd], -1
        mov dword [rbx + WlDisplay.next_id], WL_ID_FIRST_DYN
        mov dword [rbx + WlDisplay.last_slot], 2
        mov dword [rbx + WlDisplay.last_opaque], 0xffffffff
        mov eax, abi.WIN_STATE_CSD | abi.WIN_STATE_FOCUSED
        test dword [rsp + frame.backend_mode], abi.DISP_OPT_SSD
        jz .init_win_state
        mov eax, abi.WIN_STATE_FOCUSED
    .init_win_state:
        mov [rbx + WlDisplay.win_state], eax

        // Detect Hyprland compositor for native backdrop blur
        mov rdi, r13
        lea rsi, [rel wl_s_hypr_sig]
        call linux.env_lookup
        test rax, rax
        jz .chk_wl_env
        cmp byte [rax], 0
        je .chk_wl_env
        mov dword [rbx + WlDisplay.has_blur], 1
    .chk_wl_env:

        // 1. Socket discovery: WAYLAND_DISPLAY (+ XDG_RUNTIME_DIR if relative)
        mov rdi, r13
        lea rsi, [rel .s_env_wl]
        call linux.env_lookup
        test rax, rax
        jz .no_env
        cmp byte [rax], 0
        je .no_env
        mov r12, rax                // WAYLAND_DISPLAY

        xor eax, eax
        cmp byte [r12], '/'
        je .have_xdg
        mov rdi, r13
        lea rsi, [rel .s_env_xdg]
        call linux.env_lookup
        test rax, rax
        jz .no_env
        cmp byte [rax], 0
        je .no_env
    .have_xdg:
        mov r13, rax                // XDG_RUNTIME_DIR (or 0 if absolute)

        lea rdi, [rsp + frame.sa]
        mov esi, abi.SockAddrUn.SIZE
        call linux.mem_zero
        mov word [rsp + frame.sa + abi.SockAddrUn.sun_family], abi.AF_UNIX
        lea r8, [rsp + frame.sa + abi.SockAddrUn.sun_path]
        xor r9d, r9d

        test r13, r13
        jz .cp_disp
    .cp_xdg:
        mov cl, [r13]
        test cl, cl
        jz .add_slash
        cmp r9d, 100
        jae .no_env
        mov [r8 + r9], cl
        add r13, 1
        add r9d, 1
        jmp .cp_xdg
    .add_slash:
        mov byte [r8 + r9], '/'
        add r9d, 1
    .cp_disp:
        mov cl, [r12]
        test cl, cl
        jz .path_done
        cmp r9d, 107
        jae .no_env
        mov [r8 + r9], cl
        add r12, 1
        add r9d, 1
        jmp .cp_disp
    .path_done:
        mov byte [r8 + r9], 0

        // 2. socket(AF_UNIX, SOCK_STREAM|SOCK_NONBLOCK|SOCK_CLOEXEC, 0) + connect()
        mov r12d, r9d               // save path_len across syscall
        mov edi, abi.AF_UNIX
        mov esi, abi.SOCK_STREAM | abi.SOCK_NONBLOCK | abi.SOCK_CLOEXEC
        xor edx, edx
        call linux.sys_socket
        cmp rax, 0
        jl .done
        mov [rbx + WlDisplay.fd], eax

        mov edi, eax
        lea rsi, [rsp + frame.sa]
        lea edx, [r12d + 3]         // sun_family(2) + path_len + NUL
        call linux.sys_connect
        cmp rax, 0
        jl .fail_close

        // 3. wl_display.get_registry(2) + wl_display.sync(3)
        mov dword [rsp + frame.tx + 0],  WL_ID_DISPLAY
        mov dword [rsp + frame.tx + 4],  (12 << 16) | WL_DISPLAY_REQ_GET_REGISTRY
        mov dword [rsp + frame.tx + 8],  WL_ID_REGISTRY
        mov dword [rsp + frame.tx + 12], WL_ID_DISPLAY
        mov dword [rsp + frame.tx + 16], (12 << 16) | WL_DISPLAY_REQ_SYNC
        mov dword [rsp + frame.tx + 20], WL_ID_SYNC_CB
        mov edi, [rbx + WlDisplay.fd]
        lea rsi, [rsp + frame.tx]
        mov edx, 24
        mov ecx, -1
        call wl_send_raw
        test rax, rax
        jnz .fail_close

        // Wait for initial registry sync (WL_F_SYNC_DONE)
        mov r12d, 40
    .wait_reg:
        test dword [rbx + WlDisplay.flags], WL_F_SYNC_DONE
        jnz .reg_ready
        mov rdi, rbx
        mov esi, 50
        call wl_poll_internal
        test rax, rax
        jnz .fail_close
        sub r12d, 1
        jnz .wait_reg
        mov rax, -abi.EIO
        jmp .fail_close

    .reg_ready:
        mov eax, [rbx + WlDisplay.flags]
        and eax, WL_F_HAS_COMP | WL_F_HAS_SHM | WL_F_HAS_XDG
        cmp eax, WL_F_HAS_COMP | WL_F_HAS_SHM | WL_F_HAS_XDG
        jne .no_env_close

        // 4. Bind wl_compositor (4), wl_shm (5), xdg_wm_base (6)
        mov dword [rsp + frame.tx + 0], WL_ID_REGISTRY
        mov dword [rsp + frame.tx + 4], (40 << 16) | WL_REGISTRY_REQ_BIND
        mov eax, [rbx + WlDisplay.comp_name]
        mov [rsp + frame.tx + 8], eax
        lea rdi, [rsp + frame.tx + 12]
        lea rsi, [rel wl_s_comp]
        call wl_append_str          // 20B (12..31)
        mov eax, [rbx + WlDisplay.comp_ver]
        mov [rsp + frame.tx + 32], eax
        mov dword [rsp + frame.tx + 36], WL_ID_COMPOSITOR
        mov edi, [rbx + WlDisplay.fd]
        lea rsi, [rsp + frame.tx]
        mov edx, 40
        mov ecx, -1
        call wl_send_raw
        test rax, rax
        jnz .fail_close

        mov dword [rsp + frame.tx + 0], WL_ID_REGISTRY
        mov dword [rsp + frame.tx + 4], (32 << 16) | WL_REGISTRY_REQ_BIND
        mov eax, [rbx + WlDisplay.shm_name]
        mov [rsp + frame.tx + 8], eax
        lea rdi, [rsp + frame.tx + 12]
        lea rsi, [rel wl_s_shm]
        call wl_append_str          // 12B (12..23)
        mov dword [rsp + frame.tx + 24], 1
        mov dword [rsp + frame.tx + 28], WL_ID_SHM
        mov edi, [rbx + WlDisplay.fd]
        lea rsi, [rsp + frame.tx]
        mov edx, 32
        mov ecx, -1
        call wl_send_raw
        test rax, rax
        jnz .fail_close

        mov dword [rsp + frame.tx + 0], WL_ID_REGISTRY
        mov dword [rsp + frame.tx + 4], (36 << 16) | WL_REGISTRY_REQ_BIND
        mov eax, [rbx + WlDisplay.xdg_name]
        mov [rsp + frame.tx + 8], eax
        lea rdi, [rsp + frame.tx + 12]
        lea rsi, [rel wl_s_xdg]
        call wl_append_str          // 16B (12..27)
        mov eax, [rbx + WlDisplay.xdg_ver]
        mov [rsp + frame.tx + 28], eax
        mov dword [rsp + frame.tx + 32], WL_ID_XDG_WM
        mov edi, [rbx + WlDisplay.fd]
        lea rsi, [rsp + frame.tx]
        mov edx, 36
        mov ecx, -1
        call wl_send_raw
        test rax, rax
        jnz .fail_close

        // 5. Create wl_surface(7) -> xdg_surface(8) -> xdg_toplevel(9)
        mov dword [rsp + frame.tx + 0],  WL_ID_COMPOSITOR
        mov dword [rsp + frame.tx + 4],  (12 << 16) | WL_COMPOSITOR_REQ_CREATE_SURFACE
        mov dword [rsp + frame.tx + 8],  WL_ID_SURFACE

        mov dword [rsp + frame.tx + 12], WL_ID_XDG_WM
        mov dword [rsp + frame.tx + 16], (16 << 16) | XDG_WM_BASE_REQ_GET_XDG_SURFACE
        mov dword [rsp + frame.tx + 20], WL_ID_XDG_SURF
        mov dword [rsp + frame.tx + 24], WL_ID_SURFACE

        mov dword [rsp + frame.tx + 28], WL_ID_XDG_SURF
        mov dword [rsp + frame.tx + 32], (12 << 16) | XDG_SURFACE_REQ_GET_TOPLEVEL
        mov dword [rsp + frame.tx + 36], WL_ID_TOPLEVEL

        mov edi, [rbx + WlDisplay.fd]
        lea rsi, [rsp + frame.tx]
        mov edx, 40
        mov ecx, -1
        call wl_send_raw
        test rax, rax
        jnz .fail_close

        // 6. Optional zxdg_decoration_manager_v1 -> CLIENT_SIDE (1) by default, SERVER_SIDE (2) if DISP_OPT_SSD
        test dword [rbx + WlDisplay.flags], WL_F_HAS_DECOR
        jz .bind_cshape
        mov r12d, [rbx + WlDisplay.next_id]
        add dword [rbx + WlDisplay.next_id], 1
        mov dword [rsp + frame.tx + 0], WL_ID_REGISTRY
        mov dword [rsp + frame.tx + 4], (52 << 16) | WL_REGISTRY_REQ_BIND
        mov eax, [rbx + WlDisplay.decor_name]
        mov [rsp + frame.tx + 8], eax
        lea rdi, [rsp + frame.tx + 12]
        lea rsi, [rel wl_s_decor]
        call wl_append_str          // 32B (12..43)
        mov dword [rsp + frame.tx + 44], 1
        mov [rsp + frame.tx + 48], r12d
        mov edi, [rbx + WlDisplay.fd]
        lea rsi, [rsp + frame.tx]
        mov edx, 52
        mov ecx, -1
        call wl_send_raw
        test rax, rax
        jnz .fail_close

        mov eax, [rbx + WlDisplay.next_id]
        add dword [rbx + WlDisplay.next_id], 1
        mov [rsp + frame.tx + 0], r12d
        mov dword [rsp + frame.tx + 4], (16 << 16) | ZXDG_DECOR_MGR_REQ_GET_TOPLEVEL
        mov [rsp + frame.tx + 8], eax
        mov dword [rsp + frame.tx + 12], WL_ID_TOPLEVEL
        mov [rsp + frame.tx + 16], eax
        mov dword [rsp + frame.tx + 20], (12 << 16) | ZXDG_TOPLEVEL_DECOR_REQ_SET_MODE
        mov ecx, ZXDG_TOPLEVEL_DECOR_MODE_CLIENT
        test dword [rbx + WlDisplay.win_state], abi.WIN_STATE_CSD
        jnz .decor_mode_ok
        mov ecx, ZXDG_TOPLEVEL_DECOR_MODE_SERVER
    .decor_mode_ok:
        mov [rsp + frame.tx + 24], ecx
        mov edi, [rbx + WlDisplay.fd]
        lea rsi, [rsp + frame.tx]
        mov edx, 28
        mov ecx, -1
        call wl_send_raw
        test rax, rax
        jnz .fail_close

    .bind_cshape:
        // 6b. Optional wp_cursor_shape_manager_v1 bind (version 1)
        mov eax, [rbx + WlDisplay.cshape_mgr_name]
        test eax, eax
        jz .bind_blur
        mov r12d, [rbx + WlDisplay.next_id]
        mov [rbx + WlDisplay.cshape_mgr_id], r12d
        add dword [rbx + WlDisplay.next_id], 1
        mov dword [rsp + frame.tx + 0], WL_ID_REGISTRY
        mov dword [rsp + frame.tx + 4], (52 << 16) | WL_REGISTRY_REQ_BIND
        mov [rsp + frame.tx + 8], eax
        lea rdi, [rsp + frame.tx + 12]
        lea rsi, [rel wl_s_cshape]
        call wl_append_str          // 32B (12..43)
        mov dword [rsp + frame.tx + 44], 1
        mov [rsp + frame.tx + 48], r12d
        mov edi, [rbx + WlDisplay.fd]
        lea rsi, [rsp + frame.tx]
        mov edx, 52
        mov ecx, -1
        call wl_send_raw
        test rax, rax
        jnz .fail_close

    .bind_blur:
        // 6c. Optional org_kde_kwin_blur_manager bind (version 1) + create + set_region(0) + commit
        mov eax, [rbx + WlDisplay.blur_mgr_name]
        test eax, eax
        jz .bind_seat
        mov r12d, [rbx + WlDisplay.next_id]
        mov [rbx + WlDisplay.blur_mgr_id], r12d
        add dword [rbx + WlDisplay.next_id], 1
        mov dword [rsp + frame.tx + 0], WL_ID_REGISTRY
        mov dword [rsp + frame.tx + 4], (52 << 16) | WL_REGISTRY_REQ_BIND
        mov [rsp + frame.tx + 8], eax
        lea rdi, [rsp + frame.tx + 12]
        lea rsi, [rel wl_s_kwin_blur]
        call wl_append_str          // 32B (12..43)
        mov dword [rsp + frame.tx + 44], 1
        mov [rsp + frame.tx + 48], r12d
        mov edi, [rbx + WlDisplay.fd]
        lea rsi, [rsp + frame.tx]
        mov edx, 52
        mov ecx, -1
        call wl_send_raw
        test rax, rax
        jnz .fail_close

        mov eax, [rbx + WlDisplay.next_id]
        mov [rbx + WlDisplay.blur_id], eax
        add dword [rbx + WlDisplay.next_id], 1
        mov [rsp + frame.tx + 0], r12d
        mov dword [rsp + frame.tx + 4], (16 << 16) | KWIN_BLUR_MGR_REQ_CREATE
        mov [rsp + frame.tx + 8], eax
        mov dword [rsp + frame.tx + 12], WL_ID_SURFACE
        mov [rsp + frame.tx + 16], eax
        mov dword [rsp + frame.tx + 20], (12 << 16) | KWIN_BLUR_REQ_SET_REGION
        mov dword [rsp + frame.tx + 24], 0
        mov [rsp + frame.tx + 28], eax
        mov dword [rsp + frame.tx + 32], (8 << 16) | KWIN_BLUR_REQ_COMMIT
        mov edi, [rbx + WlDisplay.fd]
        lea rsi, [rsp + frame.tx]
        mov edx, 36
        mov ecx, -1
        call wl_send_raw
        test rax, rax
        jnz .fail_close
        mov dword [rbx + WlDisplay.has_blur], 1

    .bind_seat:
        // 7. Optional wl_seat bind (version min(seat_ver, 5))
        test dword [rbx + WlDisplay.flags], WL_F_HAS_SEAT
        jz .set_meta
        mov eax, [rbx + WlDisplay.next_id]
        mov [rbx + WlDisplay.seat_id], eax
        add dword [rbx + WlDisplay.next_id], 1
        mov dword [rsp + frame.tx + 0], WL_ID_REGISTRY
        mov dword [rsp + frame.tx + 4], (32 << 16) | WL_REGISTRY_REQ_BIND
        mov ecx, [rbx + WlDisplay.seat_name]
        mov [rsp + frame.tx + 8], ecx
        lea rdi, [rsp + frame.tx + 12]
        lea rsi, [rel wl_s_seat]
        call wl_append_str          // 12B (12..23)
        mov ecx, [rbx + WlDisplay.seat_ver]
        mov [rsp + frame.tx + 24], ecx
        mov eax, [rbx + WlDisplay.seat_id]
        mov [rsp + frame.tx + 28], eax
        mov edi, [rbx + WlDisplay.fd]
        lea rsi, [rsp + frame.tx]
        mov edx, 32
        mov ecx, -1
        call wl_send_raw
        test rax, rax
        jnz .fail_close

    .set_meta:
        // 8. Title, app_id, min_size, null opaque region (if translucent), initial empty commit
        mov rsi, [rsp + frame.title_p]
        test rsi, rsi
        jnz .have_title
        lea rsi, [rel .s_def_title]
    .have_title:
        mov dword [rsp + frame.tx + 0], WL_ID_TOPLEVEL
        lea rdi, [rsp + frame.tx + 8]
        call wl_append_str
        lea edx, [eax + 8]
        mov ecx, edx
        shl ecx, 16
        or ecx, XDG_TOPLEVEL_REQ_SET_TITLE
        mov [rsp + frame.tx + 4], ecx
        mov edi, [rbx + WlDisplay.fd]
        lea rsi, [rsp + frame.tx]
        mov ecx, -1
        call wl_send_raw
        test rax, rax
        jnz .fail_close

        mov rsi, [rsp + frame.appid_p]
        test rsi, rsi
        jnz .have_appid
        lea rsi, [rel .s_def_appid]
    .have_appid:
        mov dword [rsp + frame.tx + 0], WL_ID_TOPLEVEL
        lea rdi, [rsp + frame.tx + 8]
        call wl_append_str
        lea edx, [eax + 8]
        mov ecx, edx
        shl ecx, 16
        or ecx, XDG_TOPLEVEL_REQ_SET_APP_ID
        mov [rsp + frame.tx + 4], ecx

        // Append set_min_size(256, 256) (16B) + set_opaque_region(0) (12B) + commit (8B)
        mov dword [rsp + frame.tx + rdx + 0], WL_ID_TOPLEVEL
        mov dword [rsp + frame.tx + rdx + 4], (16 << 16) | XDG_TOPLEVEL_REQ_SET_MIN_SIZE
        mov dword [rsp + frame.tx + rdx + 8], 256
        mov dword [rsp + frame.tx + rdx + 12], 256
        mov dword [rsp + frame.tx + rdx + 16], WL_ID_SURFACE
        mov dword [rsp + frame.tx + rdx + 20], (12 << 16) | WL_SURFACE_REQ_SET_OPAQUE_REGION
        mov dword [rsp + frame.tx + rdx + 24], 0
        mov dword [rsp + frame.tx + rdx + 28], WL_ID_SURFACE
        mov dword [rsp + frame.tx + rdx + 32], (8 << 16) | WL_SURFACE_REQ_COMMIT
        add edx, 36
        mov edi, [rbx + WlDisplay.fd]
        lea rsi, [rsp + frame.tx]
        mov ecx, -1
        call wl_send_raw
        test rax, rax
        jnz .fail_close
        mov dword [rbx + WlDisplay.last_opaque], 0

        // 9. Wait for initial xdg_surface.configure (WL_F_CONFIGURED)
        mov r12d, 40
    .wait_cfg:
        test dword [rbx + WlDisplay.flags], WL_F_CONFIGURED
        jnz .cfg_ready
        mov rdi, rbx
        mov esi, 50
        call wl_poll_internal
        test rax, rax
        jnz .fail_close
        sub r12d, 1
        jnz .wait_cfg
        mov rax, -abi.EIO
        jmp .fail_close

    .cfg_ready:
        // Adopt initial configured dimensions if nonzero
        mov eax, [rbx + WlDisplay.pending_w]
        mov ecx, [rbx + WlDisplay.pending_h]
        test eax, eax
        jz .ack_init
        test ecx, ecx
        jz .ack_init
        cmp eax, 8192
        ja .ack_init
        cmp ecx, 8192
        ja .ack_init
        mov r14d, eax
        mov r15d, ecx
    .ack_init:
        mov [rbx + WlDisplay.width], r14d
        mov [rbx + WlDisplay.height], r15d

        // Ack initial configure + set_window_geometry(0, 0, w, h)
        mov dword [rsp + frame.tx + 0], WL_ID_XDG_SURF
        mov dword [rsp + frame.tx + 4], (12 << 16) | XDG_SURFACE_REQ_ACK_CONFIGURE
        mov eax, [rbx + WlDisplay.pending_serial]
        mov [rsp + frame.tx + 8], eax
        mov dword [rsp + frame.tx + 12], WL_ID_XDG_SURF
        mov dword [rsp + frame.tx + 16], (24 << 16) | XDG_SURFACE_REQ_SET_WINDOW_GEOMETRY
        mov dword [rsp + frame.tx + 20], 0
        mov dword [rsp + frame.tx + 24], 0
        mov [rsp + frame.tx + 28], r14d
        mov [rsp + frame.tx + 32], r15d
        mov edi, [rbx + WlDisplay.fd]
        lea rsi, [rsp + frame.tx]
        mov edx, 36
        mov ecx, -1
        call wl_send_raw
        test rax, rax
        jnz .fail_close
        mov dword [rbx + WlDisplay.cfg_pending], 0

        // 10. Allocate triple-buffered ARGB8888 SHM pool at (r14d, r15d)
        mov rdi, rbx
        mov esi, r14d
        mov edx, r15d
        call wl_recreate_shm
        test rax, rax
        jnz .fail_close

        or dword [rbx + WlDisplay.flags], WL_F_OPEN_DONE
        xor eax, eax
        jmp .done

    .no_env_close:
        mov rax, -abi.ENOENT
    .fail_close:
        mov r12, rax
        mov rdi, rbx
        call wl_close
        mov rax, r12
        jmp .done
    .no_env:
        mov rax, -abi.ENOENT
        jmp .done
    .bad:
        mov rax, -abi.EINVAL
    .done:
    end
    ret

.s_env_wl:    byte "WAYLAND_DISPLAY=", 0
.s_env_xdg:   byte "XDG_RUNTIME_DIR=", 0
.s_def_title: byte "Rotom", 0
.s_def_appid: byte "rotom", 0

// wl_fd(rdi=WlDisplay*) -> eax=i32 socket fd (or -1)
wl_fd:
    test rdi, rdi
    jz .neg
    mov eax, [rdi + WlDisplay.fd]
    ret
.neg:
    mov eax, -1
    ret

// wl_pump(rdi=WlDisplay*) -> rax=0 ok / -errno
wl_pump:
    xor esi, esi
    jmp wl_poll_internal

// wl_next_event(rdi=WlDisplay*, rsi=abi.InputEvent* out) -> eax=1 if event popped, else 0
wl_next_event:
    test rdi, rdi
    jz .empty
    test rsi, rsi
    jz .empty
    mov eax, [rdi + WlDisplay.ev_head]
    cmp eax, [rdi + WlDisplay.ev_tail]
    je .empty
    mov edx, eax
    and edx, WL_EV_RING_MASK
    shl edx, 5                      // slot * 32
    lea rcx, [rdi + WlDisplay.ev_ring]
    add rcx, rdx
    mov rdx, [rcx + 0]
    mov [rsi + 0], rdx
    mov rdx, [rcx + 8]
    mov [rsi + 8], rdx
    mov rdx, [rcx + 16]
    mov [rsi + 16], rdx
    mov rdx, [rcx + 24]
    mov [rsi + 24], rdx
    add eax, 1
    mov [rdi + WlDisplay.ev_head], eax
    mov eax, 1
    ret
.empty:
    xor eax, eax
    ret

// wl_present(rdi=WlDisplay*, rsi=abi.Surface*, rdx=abi.Rect* dmg_or_null, ecx=is_opaque_u32) -> rax=0 ok / -errno
wl_present:
    frame save rbx, r12, r13, r14, r15, locals(tx: u32[40]), align 16
        test rdi, rdi
        jz .bad
        test rsi, rsi
        jz .bad
        mov rbx, rdi                // WlDisplay*
        mov r12, rsi                // abi.Surface*
        mov r13, rdx                // abi.Rect* dmg_or_null
        xor r14d, r14d
        test ecx, ecx
        setne r14b                  // is_opaque normalized to 0 or 1

        cmp dword [rbx + WlDisplay.fd], 0
        jl .bad
        cmp qword [r12 + abi.Surface.pixels], 0
        je .bad
        mov eax, [r12 + abi.Surface.width]
        mov ecx, [r12 + abi.Surface.height]
        test eax, eax
        jz .bad
        test ecx, ecx
        jz .bad

        // 1. Ack deferred xdg_surface.configure + set_window_geometry if pending
        cmp dword [rbx + WlDisplay.cfg_pending], 0
        je .chk_resize
        mov dword [rsp + frame.tx + 0], WL_ID_XDG_SURF
        mov dword [rsp + frame.tx + 4], (12 << 16) | XDG_SURFACE_REQ_ACK_CONFIGURE
        mov edx, [rbx + WlDisplay.pending_serial]
        mov [rsp + frame.tx + 8], edx
        mov dword [rsp + frame.tx + 12], WL_ID_XDG_SURF
        mov dword [rsp + frame.tx + 16], (24 << 16) | XDG_SURFACE_REQ_SET_WINDOW_GEOMETRY
        mov dword [rsp + frame.tx + 20], 0
        mov dword [rsp + frame.tx + 24], 0
        mov [rsp + frame.tx + 28], eax
        mov [rsp + frame.tx + 32], ecx
        mov edi, [rbx + WlDisplay.fd]
        lea rsi, [rsp + frame.tx]
        mov edx, 36
        mov ecx, -1
        call wl_send_raw
        test rax, rax
        jnz .done
        mov dword [rbx + WlDisplay.cfg_pending], 0

    .chk_resize:
        // 2. Recreate triple-buffered SHM pool if surface dimensions changed
        mov eax, [r12 + abi.Surface.width]
        mov ecx, [r12 + abi.Surface.height]
        cmp qword [rbx + WlDisplay.shm_ptr], 0
        je .do_recreate
        cmp eax, [rbx + WlDisplay.width]
        jne .do_recreate
        cmp ecx, [rbx + WlDisplay.height]
        je .pick_slot
    .do_recreate:
        mov rdi, rbx
        mov esi, eax
        mov edx, ecx
        call wl_recreate_shm
        test rax, rax
        jnz .done
        mov dword [rbx + WlDisplay.last_opaque], 0xffffffff

    .pick_slot:
        // 3. Pick first slot i in 0..2 with buf_busy[i] == 0 (fallback (last_slot + 1) % 3)
        xor r15d, r15d
    .slot_lp:
        cmp r15d, WL_BUF_SLOTS
        jae .slot_fallback
        cmp dword [rbx + WlDisplay.buf_busy + r15 * 4], 0
        je .slot_found
        add r15d, 1
        jmp .slot_lp
    .slot_fallback:
        mov r15d, [rbx + WlDisplay.last_slot]
        add r15d, 1
        cmp r15d, WL_BUF_SLOTS
        jb .slot_found
        xor r15d, r15d
    .slot_found:

        // 4. Copy full canonical surf.pixels into shm_ptr + slot * frame_bytes
        mov rax, [rbx + WlDisplay.frame_bytes]
        mov rdx, rax                // copy length
        imul rax, r15               // slot * frame_bytes
        mov rdi, [rbx + WlDisplay.shm_ptr]
        add rdi, rax
        mov rsi, [r12 + abi.Surface.pixels]
        call linux.mem_copy

        // 5. Build attach(20B) + damage(24B) + optional opaque_region + commit(8B)
        mov eax, [rbx + WlDisplay.buf_id + r15 * 4]
        mov dword [rsp + frame.tx + 0],  WL_ID_SURFACE
        mov dword [rsp + frame.tx + 4],  (20 << 16) | WL_SURFACE_REQ_ATTACH
        mov [rsp + frame.tx + 8],  eax
        mov dword [rsp + frame.tx + 12], 0
        mov dword [rsp + frame.tx + 16], 0

        mov dword [rsp + frame.tx + 20], WL_ID_SURFACE
        mov dword [rsp + frame.tx + 24], (24 << 16) | WL_SURFACE_REQ_DAMAGE
        test r13, r13
        jz .dmg_full
        mov eax, [r13 + abi.Rect.w]
        mov ecx, [r13 + abi.Rect.h]
        test eax, eax
        jle .dmg_full
        test ecx, ecx
        jle .dmg_full
        mov edx, [r13 + abi.Rect.x]
        mov [rsp + frame.tx + 28], edx
        mov edx, [r13 + abi.Rect.y]
        mov [rsp + frame.tx + 32], edx
        mov [rsp + frame.tx + 36], eax
        mov [rsp + frame.tx + 40], ecx
        jmp .dmg_done
    .dmg_full:
        mov dword [rsp + frame.tx + 28], 0
        mov dword [rsp + frame.tx + 32], 0
        mov eax, [rbx + WlDisplay.width]
        mov [rsp + frame.tx + 36], eax
        mov eax, [rbx + WlDisplay.height]
        mov [rsp + frame.tx + 40], eax
    .dmg_done:
        mov r8d, 44                 // current tx byte length

        // Update opaque region only when opacity mode changed (or after resize)
        cmp r14d, [rbx + WlDisplay.last_opaque]
        je .append_commit
        mov [rbx + WlDisplay.last_opaque], r14d
        test r14d, r14d
        jnz .set_opaque
        // Transparent: wl_surface.set_opaque_region(0) (12B)
        mov dword [rsp + frame.tx + r8 + 0], WL_ID_SURFACE
        mov dword [rsp + frame.tx + r8 + 4], (12 << 16) | WL_SURFACE_REQ_SET_OPAQUE_REGION
        mov dword [rsp + frame.tx + r8 + 8], 0
        add r8d, 12
        jmp .append_commit
    .set_opaque:
        // Opaque: create_region + add(0,0,w,h) + set_opaque_region + destroy (56B)
        mov eax, [rbx + WlDisplay.next_id]
        add dword [rbx + WlDisplay.next_id], 1
        mov dword [rsp + frame.tx + r8 + 0], WL_ID_COMPOSITOR
        mov dword [rsp + frame.tx + r8 + 4], (12 << 16) | WL_COMPOSITOR_REQ_CREATE_REGION
        mov [rsp + frame.tx + r8 + 8], eax
        mov [rsp + frame.tx + r8 + 12], eax
        mov dword [rsp + frame.tx + r8 + 16], (24 << 16) | WL_REGION_REQ_ADD
        mov dword [rsp + frame.tx + r8 + 20], 0
        mov dword [rsp + frame.tx + r8 + 24], 0
        mov ecx, [rbx + WlDisplay.width]
        mov [rsp + frame.tx + r8 + 28], ecx
        mov ecx, [rbx + WlDisplay.height]
        mov [rsp + frame.tx + r8 + 32], ecx
        mov dword [rsp + frame.tx + r8 + 36], WL_ID_SURFACE
        mov dword [rsp + frame.tx + r8 + 40], (12 << 16) | WL_SURFACE_REQ_SET_OPAQUE_REGION
        mov [rsp + frame.tx + r8 + 44], eax
        mov [rsp + frame.tx + r8 + 48], eax
        mov dword [rsp + frame.tx + r8 + 52], (8 << 16) | WL_REGION_REQ_DESTROY
        add r8d, 56

    .append_commit:
        mov dword [rsp + frame.tx + r8 + 0], WL_ID_SURFACE
        mov dword [rsp + frame.tx + r8 + 4], (8 << 16) | WL_SURFACE_REQ_COMMIT
        add r8d, 8

        mov edi, [rbx + WlDisplay.fd]
        lea rsi, [rsp + frame.tx]
        mov edx, r8d
        mov ecx, -1
        call wl_send_raw
        test rax, rax
        jnz .done

        mov dword [rbx + WlDisplay.buf_busy + r15 * 4], 1
        mov [rbx + WlDisplay.last_slot], r15d
        xor eax, eax
        jmp .done
    .bad:
        mov rax, -abi.EINVAL
    .done:
    end
    ret

// wl_set_title(rdi=WlDisplay*, rsi=title_cstr)
wl_set_title:
    frame save rbx, locals(tx: u8[160]), align 16
        test rdi, rdi
        jz .done
        test rsi, rsi
        jz .done
        mov rbx, rdi
        cmp dword [rbx + WlDisplay.fd], 0
        jl .done
        mov dword [rsp + frame.tx + 0], WL_ID_TOPLEVEL
        lea rdi, [rsp + frame.tx + 8]
        call wl_append_str
        lea edx, [eax + 8]
        mov ecx, edx
        shl ecx, 16
        or ecx, XDG_TOPLEVEL_REQ_SET_TITLE
        mov [rsp + frame.tx + 4], ecx
        mov edi, [rbx + WlDisplay.fd]
        lea rsi, [rsp + frame.tx]
        mov ecx, -1
        call wl_send_raw
    .done:
    end
    ret

// wl_repeat_info(rdi=WlDisplay*, rsi=out_rate_u32*, rdx=out_delay_ms_u32*)
wl_repeat_info:
    test rdi, rdi
    jz .done
    test rsi, rsi
    jz .chk_delay
    mov eax, [rdi + WlDisplay.repeat_rate]
    mov [rsi], eax
.chk_delay:
    test rdx, rdx
    jz .done
    mov eax, [rdi + WlDisplay.repeat_delay_ms]
    mov [rdx], eax
.done:
    ret

// wl_close(rdi=WlDisplay*)
wl_close:
    frame save rbx, align 16
        test rdi, rdi
        jz .done
        mov rbx, rdi
    .drain_fd_q:
        mov eax, [rbx + WlDisplay.fd_q_head]
        cmp eax, [rbx + WlDisplay.fd_q_tail]
        je .no_fd_q
        mov ecx, eax
        and ecx, WL_FD_Q_MASK
        mov edi, [rbx + WlDisplay.fd_q + rcx * 4]
        add eax, 1
        mov [rbx + WlDisplay.fd_q_head], eax
        test edi, edi
        js .drain_fd_q
        call linux.sys_close
        jmp .drain_fd_q
    .no_fd_q:
        mov rdi, [rbx + WlDisplay.shm_ptr]
        test rdi, rdi
        jz .no_unmap
        mov rsi, [rbx + WlDisplay.shm_size]
        call linux.sys_munmap
        mov qword [rbx + WlDisplay.shm_ptr], 0
        mov qword [rbx + WlDisplay.shm_size], 0
    .no_unmap:
        mov edi, [rbx + WlDisplay.shm_fd]
        cmp edi, 0
        jl .no_sfd
        call linux.sys_close
        mov dword [rbx + WlDisplay.shm_fd], -1
    .no_sfd:
        mov edi, [rbx + WlDisplay.fd]
        cmp edi, 0
        jl .done
        call linux.sys_close
        mov dword [rbx + WlDisplay.fd], -1
    .done:
    end
    ret

// wl_win_state(rdi=WlDisplay*) -> eax=u32 (abi.WIN_STATE_* bitmask)
wl_win_state:
    test rdi, rdi
    jz .zero
    mov eax, [rdi + WlDisplay.win_state]
    ret
.zero:
    xor eax, eax
    ret

// wl_has_blur(rdi=WlDisplay*) -> eax=u32 (1 if compositor backdrop blur active, else 0)
wl_has_blur:
    test rdi, rdi
    jz .zero
    mov eax, [rdi + WlDisplay.has_blur]
    ret
.zero:
    xor eax, eax
    ret

// wl_window_op(rdi=WlDisplay*, esi=op_u32, edx=arg_u32) -> rax=0 or -errno
wl_window_op:
    frame save rbx, locals(tx: u32[8]), align 16
        test rdi, rdi
        jz .bad
        mov rbx, rdi
        cmp dword [rbx + WlDisplay.fd], 0
        jl .bad

        cmp esi, abi.WIN_OP_START_MOVE
        je .op_move
        cmp esi, abi.WIN_OP_START_RESIZE
        je .op_resize
        cmp esi, abi.WIN_OP_MINIMIZE
        je .op_min
        cmp esi, abi.WIN_OP_TOGGLE_MAX
        je .op_tmax
        cmp esi, abi.WIN_OP_SET_CURSOR
        je .op_cursor
        mov rax, -abi.ENOSYS
        jmp .done

    .op_move:
        mov eax, [rbx + WlDisplay.seat_id]
        test eax, eax
        jz .ok
        mov ecx, [rbx + WlDisplay.btn_serial]
        test ecx, ecx
        jz .ok
        mov dword [rsp + frame.tx + 0], WL_ID_TOPLEVEL
        mov dword [rsp + frame.tx + 4], (16 << 16) | XDG_TOPLEVEL_REQ_MOVE
        mov [rsp + frame.tx + 8], eax
        mov [rsp + frame.tx + 12], ecx
        mov edx, 16
        jmp .send

    .op_resize:
        test edx, edx
        jz .ok
        mov eax, [rbx + WlDisplay.seat_id]
        test eax, eax
        jz .ok
        mov ecx, [rbx + WlDisplay.btn_serial]
        test ecx, ecx
        jz .ok
        mov dword [rsp + frame.tx + 0], WL_ID_TOPLEVEL
        mov dword [rsp + frame.tx + 4], (20 << 16) | XDG_TOPLEVEL_REQ_RESIZE
        mov [rsp + frame.tx + 8], eax
        mov [rsp + frame.tx + 12], ecx
        mov [rsp + frame.tx + 16], edx
        mov edx, 20
        jmp .send

    .op_min:
        mov dword [rsp + frame.tx + 0], WL_ID_TOPLEVEL
        mov dword [rsp + frame.tx + 4], (8 << 16) | XDG_TOPLEVEL_REQ_SET_MINIMIZED
        mov edx, 8
        jmp .send

    .op_tmax:
        mov dword [rsp + frame.tx + 0], WL_ID_TOPLEVEL
        mov ecx, (8 << 16) | XDG_TOPLEVEL_REQ_SET_MAXIMIZED
        test dword [rbx + WlDisplay.win_state], abi.WIN_STATE_MAXIMIZED
        jz .tmax_send
        mov ecx, (8 << 16) | XDG_TOPLEVEL_REQ_UNSET_MAXIMIZED
    .tmax_send:
        mov [rsp + frame.tx + 4], ecx
        mov edx, 8
        jmp .send

    .op_cursor:
        mov r8d, [rbx + WlDisplay.cshape_dev_id]
        test r8d, r8d
        jz .ok
        mov r9d, [rbx + WlDisplay.ptr_enter_serial]
        test r9d, r9d
        jz .ok
        mov eax, edx
        cmp eax, 6
        jbe .cs_ok
        xor eax, eax
    .cs_ok:
        lea rcx, [rel .cshape_tbl]
        movzx eax, byte [rcx + rax]
        mov [rsp + frame.tx + 0], r8d
        mov dword [rsp + frame.tx + 4], (16 << 16) | WP_CURSOR_SHAPE_DEV_REQ_SET_SHAPE
        mov [rsp + frame.tx + 8], r9d
        mov [rsp + frame.tx + 12], eax
        mov edx, 16

    .send:
        mov edi, [rbx + WlDisplay.fd]
        lea rsi, [rsp + frame.tx]
        mov ecx, -1
        call wl_send_raw
        jmp .done

    .ok:
        xor eax, eax
        jmp .done
    .bad:
        mov rax, -abi.EINVAL
    .done:
    end
    ret

.cshape_tbl:
    byte WP_CURSOR_SHAPE_DEFAULT
    byte WP_CURSOR_SHAPE_TEXT
    byte WP_CURSOR_SHAPE_POINTER
    byte WP_CURSOR_SHAPE_EW_RESIZE
    byte WP_CURSOR_SHAPE_NS_RESIZE
    byte WP_CURSOR_SHAPE_NWSE_RESIZE
    byte WP_CURSOR_SHAPE_NESW_RESIZE

end
