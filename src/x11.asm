// src/x11.asm — Layer 2: Zero-Dependency Native X11 Wire-Protocol Backend (x86-64)
// Dependencies: Layer 0 (abi.asm), Layer 1 (linux.asm)
// Speaks raw AF_UNIX X11 binary wire protocol (/tmp/.X11-unix/X<N> + MIT-MAGIC-COOKIE-1 .Xauthority),
// 32-bit TrueColor ARGB visual with CreateColormap + graceful 24-bit fallback,
// ordered 64-entry InputEvent FIFO, and zero-copy chunked ZPixmap PutImage presentation.
// All routines are contract-verified by `kyogre check --contracts`.

bits 64

import "abi.asm" as abi
import "linux.asm" as linux
import "xkb.asm" as xkb

// ============================================================================
// X11 Core Binary Wire Protocol Constants
// ============================================================================

X11_REQ_CREATE_WINDOW   = 1
X11_REQ_DESTROY_WINDOW  = 4
X11_REQ_MAP_WINDOW      = 8
X11_REQ_INTERN_ATOM     = 16
X11_REQ_CHANGE_PROPERTY = 18
X11_REQ_SEND_EVENT      = 25
X11_REQ_UNGRAB_POINTER  = 27
X11_REQ_CREATE_GC       = 55
X11_REQ_FREE_GC         = 60
X11_REQ_PUT_IMAGE       = 72
X11_REQ_CREATE_COLORMAP = 78
X11_REQ_GET_KEYBOARD_MAPPING = 101

X11_CLASS_INPUT_OUTPUT  = 1
X11_VISUAL_TRUE_COLOR   = 4

X11_CW_BACK_PIXEL       = 1 << 1        // 0x0002
X11_CW_BORDER_PIXEL     = 1 << 3        // 0x0008
X11_CW_EVENT_MASK       = 1 << 11       // 0x0800
X11_CW_COLORMAP         = 1 << 13       // 0x2000

X11_CW_MASK_ARGB32      = X11_CW_BACK_PIXEL | X11_CW_BORDER_PIXEL | X11_CW_EVENT_MASK | X11_CW_COLORMAP
X11_CW_MASK_FALLBACK    = X11_CW_BACK_PIXEL | X11_CW_EVENT_MASK

X11_EV_KEY_PRESS_MASK        = 1 << 0
X11_EV_KEY_RELEASE_MASK      = 1 << 1
X11_EV_BUTTON_PRESS_MASK     = 1 << 2
X11_EV_BUTTON_RELEASE_MASK   = 1 << 3
X11_EV_POINTER_MOTION_MASK   = 1 << 6
X11_EV_EXPOSURE_MASK         = 1 << 15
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
// Machine-Checkable Contracts (SysV AMD64)
// ============================================================================

contract x11_read_exact
    inputs    rdi, rsi, rdx
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 48
    stack_net 0
end

contract x11_intern_atom
    inputs    rdi, rsi, rdx
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 192
    stack_net 0
end

contract x11_load_xauth
    inputs    rdi, rsi, rdx, rcx, r8
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 352
    stack_net 0
end

contract x11_push_ev
    inputs    rdi, rsi
    outputs   none
    clobbers  rax, rcx, rdx, flags
    stack_max 0
    stack_net 0
end

contract x11_keysym_to_rotom
    inputs    rdi
    outputs   rax
    clobbers  flags
    stack_max 0
    stack_net 0
end

contract x11_refresh_keymap
    inputs    rdi
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 448
    stack_net 0
end

contract x11_open
    inputs    rdi, rsi, rdx
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 17664
    stack_net 0
end

contract x11_fd
    inputs    rdi
    outputs   rax
    clobbers  flags
    stack_max 0
    stack_net 0
end

contract x11_pump
    inputs    rdi
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 640
    stack_net 0
end

contract x11_next_event
    inputs    rdi, rsi
    outputs   rax
    clobbers  rcx, rdx, flags
    stack_max 0
    stack_net 0
end

contract x11_present
    inputs    rdi, rsi, rdx, rcx
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 128
    stack_net 0
end

contract x11_set_title
    inputs    rdi, rsi
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 320
    stack_net 0
end

contract x11_close
    inputs    rdi
    outputs   none
    clobbers  rax, rcx, rdi, r11, flags
    stack_max 32
    stack_net 0
end

contract x11_win_state
    inputs    rdi
    outputs   rax
    clobbers  flags
    stack_max 0
    stack_net 0
end

contract x11_has_blur
    inputs    rdi
    outputs   rax
    clobbers  flags
    stack_max 0
    stack_net 0
end

contract x11_window_op
    inputs    rdi, rsi, rdx
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 128
    stack_net 0
end

// ============================================================================
// Implementation
// ============================================================================

region text, align=16

// Internal: x11_read_exact(edi=fd, rsi=buf, rdx=len) -> rax=0 ok / -errno
x11_read_exact:
    frame save rbx, r12, r13, align 16
        mov ebx, edi
        mov r12, rsi
        mov r13, rdx
    .lp:
        test r13, r13
        jz .ok
        mov edi, ebx
        mov rsi, r12
        mov rdx, r13
        call linux.sys_read
        test rax, rax
        jg .adv
        jz .eof
        cmp rax, -abi.EINTR
        je .lp
        jmp .done
    .adv:
        add r12, rax
        sub r13, rax
        jmp .lp
    .eof:
        mov rax, -abi.EPIPE
        jmp .done
    .ok:
        xor eax, eax
    .done:
    end
    ret

// Internal: x11_intern_atom(edi=fd, rsi=name_cstr, edx=name_len) -> rax=atom_id (0 on error)
x11_intern_atom:
    frame save rbx, r12, locals(tx: u8[80], rx: u8[32]), align 16
        mov ebx, edi
        mov r12d, edx
        cmp r12d, 64
        ja .zero

        // Header (8B): opcode=16, only_if_exists=0, req_len_dwords=(8+padded)/4, name_len, pad=0
        lea eax, [r12d + 3]
        and eax, -4
        lea ecx, [eax + 8]
        mov edx, ecx
        shr edx, 2
        mov byte [rsp + frame.tx + 0], X11_REQ_INTERN_ATOM
        mov byte [rsp + frame.tx + 1], 0
        mov [rsp + frame.tx + 2], dx
        mov [rsp + frame.tx + 4], r12w
        mov word [rsp + frame.tx + 6], 0

        xor r8d, r8d
    .cp:
        cmp r8d, r12d
        jae .pad
        mov r9b, [rsi + r8]
        mov [rsp + frame.tx + 8 + r8], r9b
        add r8d, 1
        jmp .cp
    .pad:
        cmp r8d, eax
        jae .send
        mov byte [rsp + frame.tx + 8 + r8], 0
        add r8d, 1
        jmp .pad
    .send:
        mov edi, ebx
        lea rsi, [rsp + frame.tx]
        mov edx, ecx
        call linux.sys_write_all
        test rax, rax
        jl .zero

        // Read 32B reply (skip any interleaved events until reply byte == 1)
    .rd_lp:
        mov edi, ebx
        lea rsi, [rsp + frame.rx]
        mov edx, 32
        call x11_read_exact
        test rax, rax
        jnz .zero
        movzx eax, byte [rsp + frame.rx + 0]
        cmp eax, 1
        je .got_reply
        test eax, eax
        jz .zero
        jmp .rd_lp
    .got_reply:
        mov eax, [rsp + frame.rx + 8]
        jmp .done
    .zero:
        xor eax, eax
    .done:
    end
    ret

// Internal: x11_load_xauth(rdi=envp, rsi=disp_num_cstr, rdx=disp_num_len, rcx=out_cookie16, r8=buf16k) -> rax=16 if found / 0 if none
// Reads up to 16 KiB in a loop from $XAUTHORITY (fallback $HOME/.Xauthority).
// Matches family == 256 (FamilyLocal) or 65535 (FamilyWild), display number string (or empty), MIT-MAGIC-COOKIE-1.
x11_load_xauth:
    frame save rbx, r12, r13, r14, r15, locals(path: u8[256], cookie_out: u64, disp_ptr: u64, disp_len: u32, buf_len: u32), align 16
        mov rbx, rdi                        // envp
        mov [rsp + frame.disp_ptr], rsi
        mov [rsp + frame.disp_len], edx
        mov [rsp + frame.cookie_out], rcx
        mov r14, r8                         // buf16k (16384 bytes)

        // Try $XAUTHORITY first, else $HOME/.Xauthority
        mov rdi, rbx
        lea rsi, [rel .s_env_xauth]
        call linux.env_lookup
        test rax, rax
        jnz .open_path

        mov rdi, rbx
        lea rsi, [rel .s_env_home]
        call linux.env_lookup
        test rax, rax
        jz .none
        lea r8, [rsp + frame.path]
        xor ecx, ecx
    .cp_home:
        mov dl, [rax + rcx]
        test dl, dl
        jz .add_xa
        cmp ecx, 230
        jae .none
        mov [r8 + rcx], dl
        add ecx, 1
        jmp .cp_home
    .add_xa:
        lea rsi, [rel .s_dot_xauth]
        xor edx, edx
    .cp_xa:
        mov r9b, [rsi + rdx]
        mov [r8 + rcx], r9b
        add ecx, 1
        add edx, 1
        test r9b, r9b
        jnz .cp_xa
        lea rax, [rsp + frame.path]

    .open_path:
        mov edi, abi.AT_FDCWD
        mov rsi, rax
        mov edx, abi.O_RDONLY | abi.O_CLOEXEC
        xor ecx, ecx
        call linux.sys_openat
        test rax, rax
        jl .none
        mov r15d, eax                       // fd

        // Read up to 16 KiB in a loop
        xor r12d, r12d                      // total bytes read
    .rd_lp:
        cmp r12d, X11_SETUP_BUF_BYTES
        jae .rd_done
        mov edi, r15d
        lea rsi, [r14 + r12]
        mov edx, X11_SETUP_BUF_BYTES
        sub edx, r12d
        call linux.sys_read
        test rax, rax
        jg .rd_adv
        jz .rd_done
        cmp rax, -abi.EINTR
        je .rd_lp
        jmp .rd_done
    .rd_adv:
        add r12d, eax
        jmp .rd_lp
    .rd_done:
        mov edi, r15d
        call linux.sys_close
        cmp r12d, 32
        jb .none
        mov [rsp + frame.buf_len], r12d

        // Parse .Xauthority big-endian records:
        // family(be16), alen(be16), addr, nlen(be16), num, mlen(be16), name, dlen(be16), data
        xor r13d, r13d                      // pos
    .rec_lp:
        mov ebx, [rsp + frame.buf_len]
        lea eax, [r13d + 4]
        cmp eax, ebx
        ja .none

        // family (be16)
        movzx eax, byte [r14 + r13 + 0]
        shl eax, 8
        movzx ecx, byte [r14 + r13 + 1]
        or eax, ecx
        xor r15d, r15d                      // match_ok = 0
        cmp eax, X11_XAUTH_FAMILY_LOCAL
        je .fam_ok
        cmp eax, X11_XAUTH_FAMILY_WILD
        jne .skip_addr
    .fam_ok:
        mov r15d, 1

    .skip_addr:
        // alen (be16)
        movzx eax, byte [r14 + r13 + 2]
        shl eax, 8
        movzx ecx, byte [r14 + r13 + 3]
        or eax, ecx
        lea r13d, [r13d + 4 + eax]
        lea eax, [r13d + 2]
        cmp eax, ebx
        ja .none

        // nlen (be16)
        movzx eax, byte [r14 + r13 + 0]
        shl eax, 8
        movzx ecx, byte [r14 + r13 + 1]
        or eax, ecx                         // nlen
        lea r12d, [r13d + 2]                // num offset
        lea r13d, [r12d + eax]
        lea ecx, [r13d + 2]
        cmp ecx, ebx
        ja .none

        // Check display number match (only if family matched)
        test r15d, r15d
        jz .read_name
        test eax, eax                       // nlen == 0 -> wildcard match
        jz .read_name
        cmp eax, [rsp + frame.disp_len]
        jne .num_fail
        lea rdi, [r14 + r12]
        mov rsi, [rsp + frame.disp_ptr]
        mov edx, eax
        call linux.mem_eq
        test rax, rax
        jnz .read_name
    .num_fail:
        xor r15d, r15d

    .read_name:
        // mlen (be16)
        movzx eax, byte [r14 + r13 + 0]
        shl eax, 8
        movzx ecx, byte [r14 + r13 + 1]
        or eax, ecx                         // mlen
        lea r12d, [r13d + 2]                // name offset
        lea r13d, [r12d + eax]
        lea ecx, [r13d + 2]
        cmp ecx, ebx
        ja .none

        // dlen (be16)
        movzx ecx, byte [r14 + r13 + 0]
        shl ecx, 8
        movzx edx, byte [r14 + r13 + 1]
        or ecx, edx                         // dlen
        lea r8d, [r13d + 2]                 // data offset
        lea r13d, [r8d + ecx]
        cmp r13d, ebx
        ja .none

        test r15d, r15d
        jz .rec_lp
        cmp eax, 18
        jne .rec_lp
        cmp ecx, 16
        jne .rec_lp

        mov r15d, r8d                       // preserve data offset across mem_eq
        lea rdi, [r14 + r12]
        lea rsi, [rel x11_s_mit]
        mov edx, 18
        call linux.mem_eq
        test rax, rax
        jz .rec_lp

        // Copy 16-byte cookie into out_cookie16
        mov rdi, [rsp + frame.cookie_out]
        lea rsi, [r14 + r15]
        mov rax, [rsi + 0]
        mov [rdi + 0], rax
        mov rax, [rsi + 8]
        mov [rdi + 8], rax
        mov eax, 16
        jmp .done
    .none:
        xor eax, eax
    .done:
    end
    ret

.s_env_xauth: byte "XAUTHORITY=", 0
.s_env_home:  byte "HOME=", 0
.s_dot_xauth: byte "/.Xauthority", 0
x11_s_mit:    byte "MIT-MAGIC-COOKIE-1", 0

// Internal: x11_push_ev(rdi=X11Display*, rsi=abi.InputEvent*)
// Appends 32-byte InputEvent into ev_ring[64] if space available.
x11_push_ev:
    mov eax, [rdi + X11Display.ev_count]
    cmp eax, X11_EV_RING_CAP
    jae .full
    mov ecx, [rdi + X11Display.ev_tail]
    and ecx, X11_EV_RING_MASK
    shl ecx, 5                              // * 32
    lea rdx, [rdi + X11Display.ev_ring]
    add rdx, rcx
    mov rax, [rsi + 0]
    mov [rdx + 0], rax
    mov rax, [rsi + 8]
    mov [rdx + 8], rax
    mov rax, [rsi + 16]
    mov [rdx + 16], rax
    mov rax, [rsi + 24]
    mov [rdx + 24], rax
    mov eax, [rdi + X11Display.ev_tail]
    add eax, 1
    and eax, X11_EV_RING_MASK
    mov [rdi + X11Display.ev_tail], eax
    add dword [rdi + X11Display.ev_count], 1
.full:
    ret

// Internal: x11_keysym_to_rotom(edi=x11_keysym_u32) -> eax=rotom_sym
// Converts numeric X11 keysym into Rotom's decoded xkb_sym format:
//   0                       -> unmapped
//   1..0x10FFFF             -> Unicode scalar value
//   XKB_SP_FLAG | evdev     -> special key (canonical Linux evdev code)
//   XKB_MOD_ONLY_FLAG       -> modifier key
x11_keysym_to_rotom:
    mov eax, edi
    test eax, eax
    jz .zero

    // ASCII / Latin-1: 0x0020..0x00FF -> return directly
    cmp eax, 0x0020
    jb .zero
    cmp eax, 0x00FF
    jbe .done

    // X11 Unicode keysym: 0x01000000..0x0110FFFF -> edi & 0x00FFFFFF
    cmp eax, 0x01000000
    jb .chk_special
    cmp eax, 0x0110FFFF
    ja .zero
    and eax, 0x00FFFFFF
    ret

.chk_special:
    cmp eax, 0xFF0D                     // Return
    je .sp_ret
    cmp eax, 0xFF8D                     // KP_Enter
    je .sp_ret
    cmp eax, 0xFF1B                     // Escape
    je .sp_esc
    cmp eax, 0xFF09                     // Tab
    je .sp_tab
    cmp eax, 0xFE20                     // ISO_Left_Tab
    je .sp_tab
    cmp eax, 0xFF08                     // BackSpace
    je .sp_bs
    cmp eax, 0xFFFF                     // Delete
    je .sp_del
    cmp eax, 0xFF9F                     // KP_Delete
    je .sp_del
    cmp eax, 0xFF63                     // Insert
    je .sp_ins
    cmp eax, 0xFF9E                     // KP_Insert
    je .sp_ins
    cmp eax, 0xFF50                     // Home
    je .sp_home
    cmp eax, 0xFF95                     // KP_Home
    je .sp_home
    cmp eax, 0xFF51                     // Left
    je .sp_left
    cmp eax, 0xFF96                     // KP_Left
    je .sp_left
    cmp eax, 0xFF52                     // Up
    je .sp_up
    cmp eax, 0xFF97                     // KP_Up
    je .sp_up
    cmp eax, 0xFF53                     // Right
    je .sp_right
    cmp eax, 0xFF98                     // KP_Right
    je .sp_right
    cmp eax, 0xFF54                     // Down
    je .sp_down
    cmp eax, 0xFF99                     // KP_Down
    je .sp_down
    cmp eax, 0xFF55                     // Prior / Page_Up
    je .sp_pgup
    cmp eax, 0xFF9A                     // KP_Prior
    je .sp_pgup
    cmp eax, 0xFF56                     // Next / Page_Down
    je .sp_pgdn
    cmp eax, 0xFF9B                     // KP_Next
    je .sp_pgdn
    cmp eax, 0xFF57                     // End
    je .sp_end
    cmp eax, 0xFF9C                     // KP_End
    je .sp_end

    // F1..F10: 0xFFBE..0xFFC7 -> 59..68
    cmp eax, 0xFFBE
    jb .chk_kp
    cmp eax, 0xFFC7
    ja .chk_f11
    sub eax, 0xFFBE - 59
    or eax, xkb.XKB_SP_FLAG
    ret
.chk_f11:
    cmp eax, 0xFFC8                     // F11
    je .sp_f11
    cmp eax, 0xFFC9                     // F12
    je .sp_f12

    // Modifiers: 0xFFE1..0xFFEE
    cmp eax, 0xFFE1
    jb .zero
    cmp eax, 0xFFEE
    ja .zero
    mov eax, xkb.XKB_MOD_ONLY_FLAG
    ret

.chk_kp:
    // Keypad digits & operators: 0xFFAA..0xFFB9
    cmp eax, 0xFFB0
    jb .chk_kp_op
    cmp eax, 0xFFB9
    ja .zero
    sub eax, 0xFFB0 - '0'
    ret
.chk_kp_op:
    cmp eax, 0xFFAB                     // KP_Add
    je .kp_plus
    cmp eax, 0xFFAD                     // KP_Subtract
    je .kp_minus
    cmp eax, 0xFFAA                     // KP_Multiply
    je .kp_mul
    cmp eax, 0xFFAF                     // KP_Divide
    je .kp_div
    cmp eax, 0xFFAE                     // KP_Decimal
    je .kp_dot
    cmp eax, 0xFE03                     // ISO_Level3_Shift
    je .is_mod
    cmp eax, 0xFE11                     // ISO_Level5_Shift
    je .is_mod
    cmp eax, 0xFF7E                     // Mode_switch
    je .is_mod
    jmp .zero

.is_mod:
    mov eax, xkb.XKB_MOD_ONLY_FLAG
    ret
.kp_plus:
    mov eax, '+'
    ret
.kp_minus:
    mov eax, '-'
    ret
.kp_mul:
    mov eax, '*'
    ret
.kp_div:
    mov eax, '/'
    ret
.kp_dot:
    mov eax, '.'
    ret
.sp_ret:
    mov eax, xkb.XKB_SP_FLAG | 28
    ret
.sp_esc:
    mov eax, xkb.XKB_SP_FLAG | 1
    ret
.sp_tab:
    mov eax, xkb.XKB_SP_FLAG | 15
    ret
.sp_bs:
    mov eax, xkb.XKB_SP_FLAG | 14
    ret
.sp_del:
    mov eax, xkb.XKB_SP_FLAG | 111
    ret
.sp_ins:
    mov eax, xkb.XKB_SP_FLAG | 110
    ret
.sp_home:
    mov eax, xkb.XKB_SP_FLAG | 102
    ret
.sp_left:
    mov eax, xkb.XKB_SP_FLAG | 105
    ret
.sp_up:
    mov eax, xkb.XKB_SP_FLAG | 103
    ret
.sp_right:
    mov eax, xkb.XKB_SP_FLAG | 106
    ret
.sp_down:
    mov eax, xkb.XKB_SP_FLAG | 108
    ret
.sp_pgup:
    mov eax, xkb.XKB_SP_FLAG | 104
    ret
.sp_pgdn:
    mov eax, xkb.XKB_SP_FLAG | 109
    ret
.sp_end:
    mov eax, xkb.XKB_SP_FLAG | 107
    ret
.sp_f11:
    mov eax, xkb.XKB_SP_FLAG | 87
    ret
.sp_f12:
    mov eax, xkb.XKB_SP_FLAG | 88
    ret
.zero:
    xor eax, eax
.done:
    ret

// Internal: x11_refresh_keymap(rdi=X11Display*)
// Queries GetKeyboardMapping (opcode 101) for [min_kc..max_kc] and populates km_syms[512].
x11_refresh_keymap:
    frame save rbx, r12, r13, r14, r15, locals(tx: u8[8], rx: u8[32], row_buf: u8[256], kpk: u32, col1_raw: u32, need_dw: u32), align 16
        mov rbx, rdi
        cmp dword [rbx + X11Display.fd], 0
        jl .done
        movzx r12d, byte [rbx + X11Display.min_kc]
        movzx r13d, byte [rbx + X11Display.max_kc]
        cmp r12d, 8
        jb .done
        cmp r12d, r13d
        ja .done

        // Build 8-byte GetKeyboardMapping request
        mov eax, r13d
        sub eax, r12d
        add eax, 1                          // count = max_kc - min_kc + 1 (1..248)
        mov byte [rsp + frame.tx + 0], X11_REQ_GET_KEYBOARD_MAPPING
        mov byte [rsp + frame.tx + 1], 0
        mov word [rsp + frame.tx + 2], 2    // 2 dwords = 8 bytes
        mov [rsp + frame.tx + 4], r12b      // first_keycode
        mov [rsp + frame.tx + 5], al        // count
        mov word [rsp + frame.tx + 6], 0

        mov edi, [rbx + X11Display.fd]
        lea rsi, [rsp + frame.tx]
        mov edx, 8
        call linux.sys_write_all
        test rax, rax
        jl .done

        // Read 32-byte reply (skipping any interleaved events until reply byte == 1)
    .rd_hdr:
        mov edi, [rbx + X11Display.fd]
        lea rsi, [rsp + frame.rx]
        mov edx, 32
        call x11_read_exact
        test rax, rax
        jnz .done
        movzx eax, byte [rsp + frame.rx + 0]
        cmp eax, 1
        je .got_hdr
        test eax, eax
        jz .done                            // X11 error
        jmp .rd_hdr

    .got_hdr:
        movzx eax, byte [rsp + frame.rx + 1] // keysyms_per_keycode (kpk)
        mov [rsp + frame.kpk], eax
        mov r15d, [rsp + frame.rx + 4]       // remaining reply dwords

        // Zero km_syms[512] (2048 bytes)
        lea rdi, [rbx + X11Display.km_syms]
        mov esi, 2048
        call linux.mem_zero

        cmp dword [rsp + frame.kpk], 0
        je .drain_extra

        // Read and decode each keycode kc = r12d .. r13d
    .kc_lp:
        cmp r12d, r13d
        ja .drain_extra
        test r15d, r15d
        jz .mark_valid

        // need_dw = min(kpk, rem_dwords)
        mov eax, [rsp + frame.kpk]
        cmp eax, r15d
        jbe .have_need
        mov eax, r15d
    .have_need:
        mov [rsp + frame.need_dw], eax

        // Read first chunk (up to 64 dwords = 256 bytes) into row_buf
        mov r14d, eax
        cmp r14d, 64
        jbe .have_first
        mov r14d, 64
    .have_first:
        mov edi, [rbx + X11Display.fd]
        lea rsi, [rsp + frame.row_buf]
        mov edx, r14d
        shl edx, 2
        call x11_read_exact
        test rax, rax
        jnz .done
        sub r15d, r14d
        sub [rsp + frame.need_dw], r14d

        // Extract col 0 and col 1 from first chunk
        mov edi, [rsp + frame.row_buf + 0]
        xor ecx, ecx
        cmp r14d, 2
        jb .got_cols
        mov ecx, [rsp + frame.row_buf + 4]
    .got_cols:
        mov [rsp + frame.col1_raw], ecx

        // Convert col 0 -> r14d (sym0)
        call x11_keysym_to_rotom
        mov r14d, eax

        // Convert col 1 -> eax (sym1); if 0, uppercase 'a'..'z' or copy sym0
        mov edi, [rsp + frame.col1_raw]
        call x11_keysym_to_rotom
        test eax, eax
        jnz .store_syms
        mov eax, r14d
        cmp eax, 'a'
        jb .store_syms
        cmp eax, 'z'
        ja .store_syms
        sub eax, 32
    .store_syms:
        mov ecx, r12d
        shl ecx, 1
        mov [rbx + X11Display.km_syms + rcx * 4], r14d
        mov [rbx + X11Display.km_syms + rcx * 4 + 4], eax

        // Drain any remaining dwords for this keycode if kpk > 64
    .drain_kc:
        mov r14d, [rsp + frame.need_dw]
        test r14d, r14d
        jz .kc_next
        cmp r14d, 64
        jbe .dk_rd
        mov r14d, 64
    .dk_rd:
        mov edi, [rbx + X11Display.fd]
        lea rsi, [rsp + frame.row_buf]
        mov edx, r14d
        shl edx, 2
        call x11_read_exact
        test rax, rax
        jnz .done
        sub r15d, r14d
        sub [rsp + frame.need_dw], r14d
        jmp .drain_kc

    .kc_next:
        add r12d, 1
        jmp .kc_lp

        // Drain any trailing reply dwords so socket stream stays synchronized
    .drain_extra:
        test r15d, r15d
        jz .mark_valid
        mov r14d, r15d
        cmp r14d, 64
        jbe .de_rd
        mov r14d, 64
    .de_rd:
        mov edi, [rbx + X11Display.fd]
        lea rsi, [rsp + frame.row_buf]
        mov edx, r14d
        shl edx, 2
        call x11_read_exact
        test rax, rax
        jnz .done
        sub r15d, r14d
        jmp .drain_extra

    .mark_valid:
        cmp dword [rsp + frame.kpk], 0
        je .done
        mov byte [rbx + X11Display.keymap_valid], 1
    .done:
    end
    ret

// ============================================================================
// Public API
// ============================================================================

// x11_open(rdi=X11Display*, rsi=envp, rdx=abi.DisplayOpts*) -> rax=0 or -errno
x11_open:
    frame save rbx, r12, r13, r14, r15, locals(sa: abi.SockAddrUn, cookie: u8[16], disp_num: u8[16], tx: u8[256], setup: u8[X11_SETUP_BUF_BYTES], setup_total: u32, d_rem: u32, v_rem: u32, opts_ptr: u64), align 16
        test rdi, rdi
        jz .bad
        test rsi, rsi
        jz .bad
        test rdx, rdx
        jz .bad

        mov rbx, rdi                        // X11Display*
        mov r13, rsi                        // envp
        mov [rsp + frame.opts_ptr], rdx     // DisplayOpts*

        mov r14d, [rdx + abi.DisplayOpts.width]
        test r14d, r14d
        jnz .have_w
        mov r14d, abi.DEFAULT_WIN_W
    .have_w:
        mov r15d, [rdx + abi.DisplayOpts.height]
        test r15d, r15d
        jnz .have_h
        mov r15d, abi.DEFAULT_WIN_H
    .have_h:

        mov rdi, rbx
        mov esi, X11Display.SIZE
        call linux.mem_zero
        mov dword [rbx + X11Display.fd], -1
        mov [rbx + X11Display.width], r14d
        mov [rbx + X11Display.height], r15d

        // 1. Parse DISPLAY from envp (find ':' then digits -> disp_num)
        mov rdi, r13
        lea rsi, [rel .s_env_disp]
        call linux.env_lookup
        test rax, rax
        jz .no_disp
    .find_colon:
        mov cl, [rax]
        test cl, cl
        jz .no_disp
        add rax, 1
        cmp cl, ':'
        jne .find_colon
        xor ecx, ecx
    .cp_num:
        mov dl, [rax + rcx]
        cmp dl, '0'
        jb .got_num
        cmp dl, '9'
        ja .got_num
        cmp ecx, 10
        jae .got_num
        mov [rsp + frame.disp_num + rcx], dl
        add ecx, 1
        jmp .cp_num
    .got_num:
        test ecx, ecx
        jz .no_disp
        mov byte [rsp + frame.disp_num + rcx], 0
        mov r12d, ecx                       // disp_num_len

        // 2. Connect AF_UNIX /tmp/.X11-unix/X<disp_num>
        lea rdi, [rsp + frame.sa]
        mov esi, abi.SockAddrUn.SIZE
        call linux.mem_zero
        mov word [rsp + frame.sa + abi.SockAddrUn.sun_family], abi.AF_UNIX
        lea rdi, [rsp + frame.sa + abi.SockAddrUn.sun_path]
        lea rsi, [rel .s_x11_pfx]
        mov edx, 16
        call linux.mem_copy
        lea rdi, [rsp + frame.sa + abi.SockAddrUn.sun_path + 16]
        lea rsi, [rsp + frame.disp_num]
        mov edx, r12d
        call linux.mem_copy
        mov byte [rsp + frame.sa + abi.SockAddrUn.sun_path + 16 + r12], 0

        mov edi, abi.AF_UNIX
        mov esi, abi.SOCK_STREAM | abi.SOCK_CLOEXEC
        xor edx, edx
        call linux.sys_socket
        test rax, rax
        jl .done
        mov [rbx + X11Display.fd], eax

        mov edi, eax
        lea rsi, [rsp + frame.sa]
        lea edx, [r12d + 19]                // 2 + 16 + disp_num_len + 1
        call linux.sys_connect
        test rax, rax
        jl .fail_close

        // 3. Load MIT-MAGIC-COOKIE-1 (reusing 16 KiB setup buffer as scratch) & send Connection Setup
        mov rdi, r13
        lea rsi, [rsp + frame.disp_num]
        mov edx, r12d
        lea rcx, [rsp + frame.cookie]
        lea r8, [rsp + frame.setup]
        call x11_load_xauth
        mov r12d, eax                       // 16 if found, 0 if none

        lea rdi, [rsp + frame.tx]
        mov esi, 64
        call linux.mem_zero
        mov byte [rsp + frame.tx + 0], 'l'  // little-endian
        mov word [rsp + frame.tx + 2], 11   // major = 11
        mov word [rsp + frame.tx + 4], 0    // minor = 0
        mov edx, 12
        test r12d, r12d
        jz .send_setup
        mov word [rsp + frame.tx + 6], 18   // len("MIT-MAGIC-COOKIE-1")
        mov word [rsp + frame.tx + 8], 16   // cookie len
        lea rdi, [rsp + frame.tx + 12]
        lea rsi, [rel x11_s_mit]
        mov edx, 18
        call linux.mem_copy                 // padded to 20B (12..31)
        mov rax, [rsp + frame.cookie + 0]
        mov [rsp + frame.tx + 32], rax
        mov rax, [rsp + frame.cookie + 8]
        mov [rsp + frame.tx + 40], rax
        mov edx, 48                         // 12 + 20 + 16
    .send_setup:
        mov edi, [rbx + X11Display.fd]
        lea rsi, [rsp + frame.tx]
        call linux.sys_write_all
        test rax, rax
        jl .fail_close

        // 4. Read 8-byte Setup Reply header + full body into 16 KiB setup buffer
        mov edi, [rbx + X11Display.fd]
        lea rsi, [rsp + frame.setup]
        mov edx, 8
        call x11_read_exact
        test rax, rax
        jnz .fail_close
        cmp byte [rsp + frame.setup + 0], 1 // Success
        jne .fail_io
        movzx r12d, word [rsp + frame.setup + 6]
        shl r12d, 2                         // extra_bytes = dwords * 4
        cmp r12d, X11_SETUP_BUF_BYTES - 8
        ja .fail_io
        mov edi, [rbx + X11Display.fd]
        lea rsi, [rsp + frame.setup + 8]
        mov edx, r12d
        call x11_read_exact
        test rax, rax
        jnz .fail_close
        lea eax, [r12d + 8]
        mov [rsp + frame.setup_total], eax

        // Parse Setup Reply body (header is setup[0..7], body starts at setup[8]):
        //   +12 (body+4):  rid_base (u32)
        //   +16 (body+8):  rid_mask (u32)
        //   +24 (body+16): vendor_len (u16)
        //   +26 (body+18): max_req_len (u16, in 4-byte dwords)
        //   +29 (body+21): num_formats (u8)
        //   +34 (body+26): min_keycode (u8)
        //   +35 (body+27): max_keycode (u8)
        mov eax, [rsp + frame.setup + 12]
        mov [rbx + X11Display.rid_base], eax
        lea ecx, [eax + 1]
        mov [rbx + X11Display.wid], ecx
        lea ecx, [eax + 2]
        mov [rbx + X11Display.gc], ecx

        mov eax, [rsp + frame.setup + 16]
        mov [rbx + X11Display.rid_mask], eax

        mov al, [rsp + frame.setup + 34]
        mov [rbx + X11Display.min_kc], al
        mov al, [rsp + frame.setup + 35]
        mov [rbx + X11Display.max_kc], al

        movzx eax, word [rsp + frame.setup + 26]
        cmp eax, 4096
        jae .have_maxreq
        mov eax, 4096
    .have_maxreq:
        mov [rbx + X11Display.max_req_len], eax

        movzx eax, word [rsp + frame.setup + 24] // vendor_len
        add eax, 3
        and eax, -4
        movzx ecx, byte [rsp + frame.setup + 29] // num_formats
        shl ecx, 3                               // formats * 8
        lea r8d, [eax + ecx + 40]                // first SCREEN offset
        lea eax, [r8d + 40]
        cmp eax, [rsp + frame.setup_total]
        ja .fail_io

        mov eax, [rsp + frame.setup + r8 + 0]
        mov [rbx + X11Display.root_win], eax
        mov eax, [rsp + frame.setup + r8 + 32]
        mov [rbx + X11Display.root_visual], eax
        movzx eax, byte [rsp + frame.setup + r8 + 38]
        mov [rbx + X11Display.root_depth], eax
        movzx eax, byte [rsp + frame.setup + r8 + 39] // num_allowed_depths
        mov [rsp + frame.d_rem], eax

        // 5. Scan allowed_depths for 32-bit TrueColor ARGB visual
        //    depth==32 && class==4 && R==0x00FF0000 && G==0x0000FF00 && B==0x000000FF
        xor r12d, r12d                      // argb_visual = 0 (not found)
        lea r9d, [r8d + 40]                 // cur = first DEPTH
        mov r10d, [rsp + frame.setup_total]
    .depth_lp:
        mov eax, [rsp + frame.d_rem]
        test eax, eax
        jz .scan_done
        sub eax, 1
        mov [rsp + frame.d_rem], eax

        lea ecx, [r9d + 8]
        cmp ecx, r10d
        ja .scan_done
        movzx r11d, byte [rsp + frame.setup + r9 + 0] // depth
        movzx eax, word [rsp + frame.setup + r9 + 2]  // nvisuals
        mov [rsp + frame.v_rem], eax
        add r9d, 8

    .vis_lp:
        mov eax, [rsp + frame.v_rem]
        test eax, eax
        jz .depth_lp
        sub eax, 1
        mov [rsp + frame.v_rem], eax

        lea ecx, [r9d + 24]
        cmp ecx, r10d
        ja .scan_done
        cmp r11d, 32
        jne .vis_next
        cmp byte [rsp + frame.setup + r9 + 4], X11_VISUAL_TRUE_COLOR
        jne .vis_next
        cmp dword [rsp + frame.setup + r9 + 8], 0x00FF0000
        jne .vis_next
        cmp dword [rsp + frame.setup + r9 + 12], 0x0000FF00
        jne .vis_next
        cmp dword [rsp + frame.setup + r9 + 16], 0x000000FF
        jne .vis_next
        mov r12d, [rsp + frame.setup + r9 + 0] // found 32-bit ARGB visual!
        jmp .scan_done
    .vis_next:
        add r9d, 24
        jmp .vis_lp

    .scan_done:
        test r12d, r12d
        jz .create_fallback

        // 6a. 32-bit ARGB visual path: CreateColormap + CreateWindow(depth=32) + CreateGC
        mov eax, [rbx + X11Display.rid_base]
        add eax, 3
        mov [rbx + X11Display.cmap], eax
        mov [rbx + X11Display.win_visual], r12d
        mov dword [rbx + X11Display.win_depth], 32
        mov dword [rbx + X11Display.has_alpha], 1

        // CreateColormap (16B at tx+0)
        mov byte [rsp + frame.tx + 0], X11_REQ_CREATE_COLORMAP
        mov byte [rsp + frame.tx + 1], 0        // alloc = None
        mov word [rsp + frame.tx + 2], 4        // 4 dwords = 16B
        mov [rsp + frame.tx + 4], eax           // cmap_id
        mov ecx, [rbx + X11Display.root_win]
        mov [rsp + frame.tx + 8], ecx
        mov [rsp + frame.tx + 12], r12d         // argb_visual

        // CreateWindow (48B = 12 dwords at tx+16)
        mov byte [rsp + frame.tx + 16], X11_REQ_CREATE_WINDOW
        mov byte [rsp + frame.tx + 17], 32
        mov word [rsp + frame.tx + 18], 12
        mov ecx, [rbx + X11Display.wid]
        mov [rsp + frame.tx + 20], ecx
        mov ecx, [rbx + X11Display.root_win]
        mov [rsp + frame.tx + 24], ecx
        mov word [rsp + frame.tx + 28], 0       // x
        mov word [rsp + frame.tx + 30], 0       // y
        mov [rsp + frame.tx + 32], r14w         // width
        mov [rsp + frame.tx + 34], r15w         // height
        mov word [rsp + frame.tx + 36], 0       // border_width
        mov word [rsp + frame.tx + 38], X11_CLASS_INPUT_OUTPUT
        mov [rsp + frame.tx + 40], r12d         // visual
        mov dword [rsp + frame.tx + 44], X11_CW_MASK_ARGB32
        mov dword [rsp + frame.tx + 48], 0x00000000 // CWBackPixel
        mov dword [rsp + frame.tx + 52], 0x00000000 // CWBorderPixel (mandatory for 32-bit!)
        mov dword [rsp + frame.tx + 56], X11_EVENT_MASK
        mov [rsp + frame.tx + 60], eax          // CWColormap

        // CreateGC (16B at tx+64)
        mov byte [rsp + frame.tx + 64], X11_REQ_CREATE_GC
        mov byte [rsp + frame.tx + 65], 0
        mov word [rsp + frame.tx + 66], 4
        mov ecx, [rbx + X11Display.gc]
        mov [rsp + frame.tx + 68], ecx
        mov ecx, [rbx + X11Display.wid]
        mov [rsp + frame.tx + 72], ecx
        mov dword [rsp + frame.tx + 76], 0

        mov edi, [rbx + X11Display.fd]
        lea rsi, [rsp + frame.tx]
        mov edx, 80                             // 16 + 48 + 16
        call linux.sys_write_all
        test rax, rax
        jl .fail_close
        jmp .set_props

    .create_fallback:
        // 6b. 24-bit (root_depth) fallback: CreateWindow + CreateGC
        mov dword [rbx + X11Display.cmap], 0
        mov eax, [rbx + X11Display.root_visual]
        mov [rbx + X11Display.win_visual], eax
        mov ecx, [rbx + X11Display.root_depth]
        mov [rbx + X11Display.win_depth], ecx
        mov dword [rbx + X11Display.has_alpha], 0

        // CreateWindow (40B = 10 dwords at tx+0)
        mov byte [rsp + frame.tx + 0], X11_REQ_CREATE_WINDOW
        mov [rsp + frame.tx + 1], cl
        mov word [rsp + frame.tx + 2], 10
        mov ecx, [rbx + X11Display.wid]
        mov [rsp + frame.tx + 4], ecx
        mov ecx, [rbx + X11Display.root_win]
        mov [rsp + frame.tx + 8], ecx
        mov word [rsp + frame.tx + 12], 0
        mov word [rsp + frame.tx + 14], 0
        mov [rsp + frame.tx + 16], r14w
        mov [rsp + frame.tx + 18], r15w
        mov word [rsp + frame.tx + 20], 0
        mov word [rsp + frame.tx + 22], X11_CLASS_INPUT_OUTPUT
        mov [rsp + frame.tx + 24], eax          // root_visual
        mov dword [rsp + frame.tx + 28], X11_CW_MASK_FALLBACK
        mov dword [rsp + frame.tx + 32], 0x0012141B
        mov dword [rsp + frame.tx + 36], X11_EVENT_MASK

        // CreateGC (16B at tx+40)
        mov byte [rsp + frame.tx + 40], X11_REQ_CREATE_GC
        mov byte [rsp + frame.tx + 41], 0
        mov word [rsp + frame.tx + 42], 4
        mov ecx, [rbx + X11Display.gc]
        mov [rsp + frame.tx + 44], ecx
        mov ecx, [rbx + X11Display.wid]
        mov [rsp + frame.tx + 48], ecx
        mov dword [rsp + frame.tx + 52], 0

        mov edi, [rbx + X11Display.fd]
        lea rsi, [rsp + frame.tx]
        mov edx, 56                             // 40 + 16
        call linux.sys_write_all
        test rax, rax
        jl .fail_close

    .set_props:
        // 7. ChangeProperty WM_CLASS = "<app_id>\0<app_id>\0"
        mov rax, [rsp + frame.opts_ptr]
        mov rsi, [rax + abi.DisplayOpts.app_id_cstr]
        test rsi, rsi
        jz .def_cls
        cmp byte [rsi], 0
        jne .got_cls
    .def_cls:
        lea rsi, [rel .s_wm_class_def]
    .got_cls:
        xor r12d, r12d
    .clen:
        cmp byte [rsi + r12], 0
        je .got_clen
        add r12d, 1
        cmp r12d, 56
        jb .clen
    .got_clen:
        lea r8d, [r12d + 1]                     // single string + NUL
        lea r9d, [r8d + r8d]                    // total payload = 2 * (len + 1)
        lea eax, [r9d + 3]
        and eax, -4                             // padded payload
        lea ecx, [eax + 24]                     // total request bytes
        mov edx, ecx
        shr edx, 2
        mov byte [rsp + frame.tx + 0], X11_REQ_CHANGE_PROPERTY
        mov byte [rsp + frame.tx + 1], X11_PROP_MODE_REPLACE
        mov [rsp + frame.tx + 2], dx
        mov r10d, [rbx + X11Display.wid]
        mov [rsp + frame.tx + 4], r10d
        mov dword [rsp + frame.tx + 8], X11_ATOM_WM_CLASS
        mov dword [rsp + frame.tx + 12], X11_ATOM_STRING
        mov byte [rsp + frame.tx + 16], 8
        mov byte [rsp + frame.tx + 17], 0
        mov word [rsp + frame.tx + 18], 0
        mov [rsp + frame.tx + 20], r9d
        xor r10d, r10d
    .ccp:
        cmp r10d, r12d
        jae .cnul
        mov r11b, [rsi + r10]
        mov [rsp + frame.tx + 24 + r10], r11b
        lea edx, [r10d + r8d]
        mov [rsp + frame.tx + 24 + rdx], r11b
        add r10d, 1
        jmp .ccp
    .cnul:
        mov byte [rsp + frame.tx + 24 + r12], 0
        lea edx, [r12d + r8d]
        mov byte [rsp + frame.tx + 24 + rdx], 0
        mov r10d, r9d
    .cpad:
        cmp r10d, eax
        jae .csend
        mov byte [rsp + frame.tx + 24 + r10], 0
        add r10d, 1
        jmp .cpad
    .csend:
        mov edi, [rbx + X11Display.fd]
        lea rsi, [rsp + frame.tx]
        mov edx, ecx
        call linux.sys_write_all
        test rax, rax
        jl .fail_close

        // 8. Optional WM_NAME from DisplayOpts.title_cstr
        mov rax, [rsp + frame.opts_ptr]
        mov rsi, [rax + abi.DisplayOpts.title_cstr]
        test rsi, rsi
        jz .do_atoms
        mov rdi, rbx
        call x11_set_title

    .do_atoms:
        // 9. Intern WM_PROTOCOLS & WM_DELETE_WINDOW, set WM_PROTOCOLS, and MapWindow
        mov edi, [rbx + X11Display.fd]
        lea rsi, [rel .s_wm_proto]
        mov edx, 12
        call x11_intern_atom
        mov [rbx + X11Display.wm_proto], eax

        mov edi, [rbx + X11Display.fd]
        lea rsi, [rel .s_wm_del]
        mov edx, 16
        call x11_intern_atom
        mov [rbx + X11Display.wm_delete], eax

        // Set EWMH _NET_WM_WINDOW_TYPE = _NET_WM_WINDOW_TYPE_NORMAL
        mov edi, [rbx + X11Display.fd]
        lea rsi, [rel .s_net_wtype]
        mov edx, 19
        call x11_intern_atom
        mov r12d, eax
        mov edi, [rbx + X11Display.fd]
        lea rsi, [rel .s_net_wnorm]
        mov edx, 26
        call x11_intern_atom
        test r12d, r12d
        jz .do_csd
        test eax, eax
        jz .do_csd
        mov byte [rsp + frame.tx + 0], X11_REQ_CHANGE_PROPERTY
        mov byte [rsp + frame.tx + 1], X11_PROP_MODE_REPLACE
        mov word [rsp + frame.tx + 2], 7
        mov ecx, [rbx + X11Display.wid]
        mov [rsp + frame.tx + 4], ecx
        mov [rsp + frame.tx + 8], r12d
        mov dword [rsp + frame.tx + 12], X11_ATOM_ATOM
        mov byte [rsp + frame.tx + 16], 32
        mov byte [rsp + frame.tx + 17], 0
        mov word [rsp + frame.tx + 18], 0
        mov dword [rsp + frame.tx + 20], 1
        mov [rsp + frame.tx + 24], eax
        mov edi, [rbx + X11Display.fd]
        lea rsi, [rsp + frame.tx]
        mov edx, 28
        call linux.sys_write_all
        test rax, rax
        jl .fail_close

    .do_csd:
        // 9b. Intern EWMH window-operation atoms
        mov edi, [rbx + X11Display.fd]
        lea rsi, [rel .s_net_moveresize]
        mov edx, 18
        call x11_intern_atom
        mov [rbx + X11Display.atom_moveresize], eax

        mov edi, [rbx + X11Display.fd]
        lea rsi, [rel .s_wm_change_state]
        mov edx, 15
        call x11_intern_atom
        mov [rbx + X11Display.atom_change_state], eax

        mov edi, [rbx + X11Display.fd]
        lea rsi, [rel .s_net_state]
        mov edx, 13
        call x11_intern_atom
        mov [rbx + X11Display.atom_net_state], eax

        mov edi, [rbx + X11Display.fd]
        lea rsi, [rel .s_net_max_vert]
        mov edx, 28
        call x11_intern_atom
        mov [rbx + X11Display.atom_max_vert], eax

        mov edi, [rbx + X11Display.fd]
        lea rsi, [rel .s_net_max_horz]
        mov edx, 28
        call x11_intern_atom
        mov [rbx + X11Display.atom_max_horz], eax

        // Unified CSD by default; opt out via abi.DISP_OPT_SSD
        mov rax, [rsp + frame.opts_ptr]
        test dword [rax + abi.DisplayOpts.backend_mode], abi.DISP_OPT_SSD
        jnz .use_ssd

        mov dword [rbx + X11Display.win_state], abi.WIN_STATE_CSD | abi.WIN_STATE_FOCUSED

        mov edi, [rbx + X11Display.fd]
        lea rsi, [rel .s_motif_hints]
        mov edx, 15
        call x11_intern_atom
        mov [rbx + X11Display.atom_motif], eax
        test eax, eax
        jz .do_blur

        // ChangeProperty _MOTIF_WM_HINTS = [MWM_HINTS_DECORATIONS(2), 0, 0, 0, 0] (44B = 11 dwords)
        mov byte [rsp + frame.tx + 0], X11_REQ_CHANGE_PROPERTY
        mov byte [rsp + frame.tx + 1], X11_PROP_MODE_REPLACE
        mov word [rsp + frame.tx + 2], 11
        mov ecx, [rbx + X11Display.wid]
        mov [rsp + frame.tx + 4], ecx
        mov [rsp + frame.tx + 8], eax
        mov [rsp + frame.tx + 12], eax
        mov byte [rsp + frame.tx + 16], 32
        mov byte [rsp + frame.tx + 17], 0
        mov word [rsp + frame.tx + 18], 0
        mov dword [rsp + frame.tx + 20], 5
        mov dword [rsp + frame.tx + 24], X11_MWM_HINTS_DECORATIONS
        mov dword [rsp + frame.tx + 28], 0
        mov dword [rsp + frame.tx + 32], 0
        mov dword [rsp + frame.tx + 36], 0
        mov dword [rsp + frame.tx + 40], 0
        mov edi, [rbx + X11Display.fd]
        lea rsi, [rsp + frame.tx]
        mov edx, 44
        call linux.sys_write_all
        test rax, rax
        jl .fail_close
        jmp .do_blur

    .use_ssd:
        mov dword [rbx + X11Display.win_state], abi.WIN_STATE_FOCUSED

    .do_blur:
        // 9c. Request compositor backdrop blur when 32-bit ARGB is active
        //     (keep has_blur = 0 conservatively: X11 doesn't guarantee compositor honors blur)
        cmp dword [rbx + X11Display.has_alpha], 0
        je .do_map
        mov edi, [rbx + X11Display.fd]
        lea rsi, [rel .s_kde_blur]
        mov edx, 30
        call x11_intern_atom
        test eax, eax
        jz .do_map
        mov byte [rsp + frame.tx + 0], X11_REQ_CHANGE_PROPERTY
        mov byte [rsp + frame.tx + 1], X11_PROP_MODE_REPLACE
        mov word [rsp + frame.tx + 2], 7
        mov ecx, [rbx + X11Display.wid]
        mov [rsp + frame.tx + 4], ecx
        mov [rsp + frame.tx + 8], eax
        mov dword [rsp + frame.tx + 12], X11_ATOM_CARDINAL
        mov byte [rsp + frame.tx + 16], 32
        mov byte [rsp + frame.tx + 17], 0
        mov word [rsp + frame.tx + 18], 0
        mov dword [rsp + frame.tx + 20], 1
        mov dword [rsp + frame.tx + 24], 0
        mov edi, [rbx + X11Display.fd]
        lea rsi, [rsp + frame.tx]
        mov edx, 28
        call linux.sys_write_all
        test rax, rax
        jl .fail_close

    .do_map:
        // 10. Query live X11 keyboard mapping (GetKeyboardMapping) before MapWindow
        mov rdi, rbx
        call x11_refresh_keymap

        xor edx, edx
        cmp dword [rbx + X11Display.wm_proto], 0
        je .map_win
        mov eax, [rbx + X11Display.wm_delete]
        test eax, eax
        jz .map_win
        mov byte [rsp + frame.tx + 0], X11_REQ_CHANGE_PROPERTY
        mov byte [rsp + frame.tx + 1], X11_PROP_MODE_REPLACE
        mov word [rsp + frame.tx + 2], 7
        mov ecx, [rbx + X11Display.wid]
        mov [rsp + frame.tx + 4], ecx
        mov ecx, [rbx + X11Display.wm_proto]
        mov [rsp + frame.tx + 8], ecx
        mov dword [rsp + frame.tx + 12], X11_ATOM_ATOM
        mov byte [rsp + frame.tx + 16], 32
        mov byte [rsp + frame.tx + 17], 0
        mov word [rsp + frame.tx + 18], 0
        mov dword [rsp + frame.tx + 20], 1
        mov [rsp + frame.tx + 24], eax
        mov edx, 28
    .map_win:
        // MapWindow (8B = 2 dwords)
        mov byte [rsp + frame.tx + rdx + 0], X11_REQ_MAP_WINDOW
        mov byte [rsp + frame.tx + rdx + 1], 0
        mov word [rsp + frame.tx + rdx + 2], 2
        mov ecx, [rbx + X11Display.wid]
        mov [rsp + frame.tx + rdx + 4], ecx
        add edx, 8
        mov edi, [rbx + X11Display.fd]
        lea rsi, [rsp + frame.tx]
        call linux.sys_write_all
        test rax, rax
        jl .fail_close

        xor eax, eax
        jmp .done

    .fail_io:
        mov rax, -abi.EIO
    .fail_close:
        mov r12, rax
        mov rdi, rbx
        call x11_close
        mov rax, r12
        jmp .done
    .no_disp:
        mov rax, -abi.ENOENT
        jmp .done
    .bad:
        mov rax, -abi.EINVAL
    .done:
    end
    ret

.s_env_disp:     byte "DISPLAY=", 0
.s_x11_pfx:      byte "/tmp/.X11-unix/X"
.s_wm_class_def: byte "rotom", 0
.s_wm_proto:     byte "WM_PROTOCOLS", 0
.s_wm_del:       byte "WM_DELETE_WINDOW", 0
.s_net_wtype:      byte "_NET_WM_WINDOW_TYPE", 0
.s_net_wnorm:      byte "_NET_WM_WINDOW_TYPE_NORMAL", 0
.s_motif_hints:    byte "_MOTIF_WM_HINTS", 0
.s_net_moveresize: byte "_NET_WM_MOVERESIZE", 0
.s_wm_change_state: byte "WM_CHANGE_STATE", 0
.s_net_state:      byte "_NET_WM_STATE", 0
.s_net_max_vert:   byte "_NET_WM_STATE_MAXIMIZED_VERT", 0
.s_net_max_horz:   byte "_NET_WM_STATE_MAXIMIZED_HORZ", 0
.s_kde_blur:       byte "_KDE_NET_WM_BLUR_BEHIND_REGION", 0

// x11_fd(rdi=X11Display*) -> eax=i32 (-1 if null/closed)
x11_fd:
    test rdi, rdi
    jz .none
    mov eax, [rdi + X11Display.fd]
    ret
.none:
    mov eax, -1
    ret

// x11_pump(rdi=X11Display*) -> rax=0 or -errno
// Non-blocking drain of pending 32-byte X11 events using MSG_DONTWAIT into ev_ring[64].
x11_pump:
    frame save rbx, locals(iov: abi.Iovec, msg: abi.Msghdr, ev: abi.InputEvent), align 16
        test rdi, rdi
        jz .bad
        mov rbx, rdi
        mov eax, [rbx + X11Display.fd]
        test eax, eax
        jl .bad

    .drain_lp:
        mov eax, [rbx + X11Display.rx_len]
        mov edx, 32
        sub edx, eax
        lea rcx, [rbx + X11Display.rx_ev]
        add rcx, rax
        mov [rsp + frame.iov + abi.Iovec.iov_base], rcx
        mov [rsp + frame.iov + abi.Iovec.iov_len], rdx

        mov qword [rsp + frame.msg + abi.Msghdr.msg_name], 0
        mov dword [rsp + frame.msg + abi.Msghdr.msg_namelen], 0
        mov dword [rsp + frame.msg + abi.Msghdr._pad0], 0
        lea rax, [rsp + frame.iov]
        mov [rsp + frame.msg + abi.Msghdr.msg_iov], rax
        mov qword [rsp + frame.msg + abi.Msghdr.msg_iovlen], 1
        mov qword [rsp + frame.msg + abi.Msghdr.msg_control], 0
        mov qword [rsp + frame.msg + abi.Msghdr.msg_controllen], 0
        mov dword [rsp + frame.msg + abi.Msghdr.msg_flags], 0
        mov dword [rsp + frame.msg + abi.Msghdr._pad1], 0

        mov edi, [rbx + X11Display.fd]
        lea rsi, [rsp + frame.msg]
        mov edx, abi.MSG_DONTWAIT
        call linux.sys_recvmsg
        test rax, rax
        jg .got_bytes
        jz .eof
        cmp rax, -abi.EINTR
        je .drain_lp
        cmp rax, -abi.EAGAIN
        je .ok
        jmp .done

    .got_bytes:
        add eax, [rbx + X11Display.rx_len]
        cmp eax, 32
        jb .partial
        mov dword [rbx + X11Display.rx_len], 0

        // Zero staging InputEvent
        mov qword [rsp + frame.ev + 0], 0
        mov qword [rsp + frame.ev + 8], 0
        mov qword [rsp + frame.ev + 16], 0
        mov qword [rsp + frame.ev + 24], 0

        movzx eax, byte [rbx + X11Display.rx_ev + 0]
        and eax, 0x7F
        cmp eax, X11_EVENT_KEY_PRESS
        je .ev_key_press
        cmp eax, X11_EVENT_KEY_RELEASE
        je .ev_key_rel
        cmp eax, X11_EVENT_BUTTON_PRESS
        je .ev_btn_press
        cmp eax, X11_EVENT_BUTTON_RELEASE
        je .ev_btn_rel
        cmp eax, X11_EVENT_MOTION_NOTIFY
        je .ev_motion
        cmp eax, X11_EVENT_FOCUS_IN
        je .ev_focus_in
        cmp eax, X11_EVENT_FOCUS_OUT
        je .ev_focus_out
        cmp eax, X11_EVENT_EXPOSE
        je .ev_expose
        cmp eax, X11_EVENT_CONFIGURE
        je .ev_cfg
        cmp eax, X11_EVENT_CLIENT_MESSAGE
        je .ev_cmsg
        cmp eax, X11_EVENT_MAPPING_NOTIFY
        je .ev_mapping
        jmp .drain_lp

    .ev_mapping:
        cmp byte [rbx + X11Display.rx_ev + 4], X11_MAPPING_KEYBOARD
        jne .drain_lp
        mov rdi, rbx
        call x11_refresh_keymap
        jmp .drain_lp

    .ev_key_press:
        mov dword [rsp + frame.ev + abi.InputEvent.flags], abi.EVF_PRESS
        jmp .ev_key_common
    .ev_key_rel:
        mov dword [rsp + frame.ev + abi.InputEvent.flags], abi.EVF_RELEASE
    .ev_key_common:
        movzx ecx, byte [rbx + X11Display.rx_ev + 1]
        mov r8d, ecx
        sub r8d, X11_EVDEV_KEYCODE_OFFSET
        jl .drain_lp                        // ignore invalid keycode < 8
        mov dword [rsp + frame.ev + abi.InputEvent.kind], abi.EV_KEY
        mov [rsp + frame.ev + abi.InputEvent.a], r8d
        movzx eax, word [rbx + X11Display.rx_ev + 28]
        mov edx, eax
        and eax, 0x0F                       // Shift(1)|Caps(2)|Ctrl(4)|Alt(8)
        and edx, 0x40                       // Mod4 (1<<6)
        shr edx, 2                          // -> MOD_SUPER (1<<4 = 16)
        or eax, edx
        mov [rsp + frame.ev + abi.InputEvent.b], eax
        mov r9d, [rbx + X11Display.rx_ev + 4]
        mov [rsp + frame.ev + abi.InputEvent.time_ms], r9

        cmp byte [rbx + X11Display.keymap_valid], 0
        je .push_it

        // Resolve via live X11 keyboard mapping: km_syms[kc * 2 + 0/1]
        shl ecx, 1
        mov r8d, [rbx + X11Display.km_syms + rcx * 4]       // base_sym
        mov r9d, [rbx + X11Display.km_syms + rcx * 4 + 4]   // shift_sym

        // Select level: shift = (mods & MOD_SHIFT) ? 1 : 0; CapsLock XORs alphabetic base keys
        xor edx, edx
        test eax, abi.MOD_SHIFT
        jz .key_chk_caps
        mov edx, 1
    .key_chk_caps:
        test eax, abi.MOD_CAPS
        jz .key_sel_sym
        cmp r8d, 'a'
        jb .key_sel_sym
        cmp r8d, 'z'
        jbe .key_toggle_caps
        cmp r8d, 0x00E0
        jb .key_sel_sym
        cmp r8d, 0x00FE
        ja .key_sel_sym
        cmp r8d, 0x00F7
        je .key_sel_sym
    .key_toggle_caps:
        xor edx, 1
    .key_sel_sym:
        mov r10d, r8d
        test edx, edx
        jz .key_have_sym
        test r9d, r9d
        jz .key_have_sym
        mov r10d, r9d
    .key_have_sym:
        mov [rsp + frame.ev + abi.InputEvent.c], r10d

        // Canonical QWERTY evdev for layout-independent shortcuts
        mov edi, r8d
        call xkb.xkb_sym_to_canon_evdev
        test eax, eax
        jnz .key_set_canon
        test r10d, xkb.XKB_SP_FLAG
        jz .push_it
        mov eax, r10d
        and eax, 0xFF
    .key_set_canon:
        mov [rsp + frame.ev + abi.InputEvent.a], eax
        jmp .push_it

    .ev_btn_press:
        movsx eax, word [rbx + X11Display.rx_ev + 20]
        mov [rbx + X11Display.last_root_x], eax
        movsx eax, word [rbx + X11Display.rx_ev + 22]
        mov [rbx + X11Display.last_root_y], eax
        movzx ecx, byte [rbx + X11Display.rx_ev + 1]
        cmp ecx, 4
        je .ev_scroll_up
        cmp ecx, 5
        je .ev_scroll_dn
        cmp ecx, 1
        jb .drain_lp
        cmp ecx, 3
        ja .drain_lp
        mov dword [rsp + frame.ev + abi.InputEvent.flags], abi.EVF_PRESS
        jmp .ev_btn_common
    .ev_scroll_up:
        mov dword [rsp + frame.ev + abi.InputEvent.kind], abi.EV_POINTER_AXIS
        mov dword [rsp + frame.ev + abi.InputEvent.a], -1
        mov eax, [rbx + X11Display.rx_ev + 4]
        mov [rsp + frame.ev + abi.InputEvent.time_ms], rax
        jmp .push_it
    .ev_scroll_dn:
        mov dword [rsp + frame.ev + abi.InputEvent.kind], abi.EV_POINTER_AXIS
        mov dword [rsp + frame.ev + abi.InputEvent.a], 1
        mov eax, [rbx + X11Display.rx_ev + 4]
        mov [rsp + frame.ev + abi.InputEvent.time_ms], rax
        jmp .push_it
    .ev_btn_rel:
        movzx ecx, byte [rbx + X11Display.rx_ev + 1]
        cmp ecx, 1
        jb .drain_lp
        cmp ecx, 3
        ja .drain_lp
        mov dword [rsp + frame.ev + abi.InputEvent.flags], abi.EVF_RELEASE
    .ev_btn_common:
        mov dword [rsp + frame.ev + abi.InputEvent.kind], abi.EV_POINTER_BUTTON
        movsx eax, word [rbx + X11Display.rx_ev + 24]
        mov [rsp + frame.ev + abi.InputEvent.a], eax
        movsx eax, word [rbx + X11Display.rx_ev + 26]
        mov [rsp + frame.ev + abi.InputEvent.b], eax
        mov [rsp + frame.ev + abi.InputEvent.c], ecx
        movzx eax, word [rbx + X11Display.rx_ev + 28]
        mov edx, eax
        and eax, 0x0F
        and edx, 0x40
        shr edx, 2
        or eax, edx
        mov [rsp + frame.ev + abi.InputEvent.d], eax
        mov eax, [rbx + X11Display.rx_ev + 4]
        mov [rsp + frame.ev + abi.InputEvent.time_ms], rax
        jmp .push_it

    .ev_motion:
        mov dword [rsp + frame.ev + abi.InputEvent.kind], abi.EV_POINTER_MOTION
        movsx eax, word [rbx + X11Display.rx_ev + 24]
        mov [rsp + frame.ev + abi.InputEvent.a], eax
        movsx eax, word [rbx + X11Display.rx_ev + 26]
        mov [rsp + frame.ev + abi.InputEvent.b], eax
        mov eax, [rbx + X11Display.rx_ev + 4]
        mov [rsp + frame.ev + abi.InputEvent.time_ms], rax
        jmp .push_it

    .ev_focus_in:
        or dword [rbx + X11Display.win_state], abi.WIN_STATE_FOCUSED
        mov dword [rsp + frame.ev + abi.InputEvent.kind], abi.EV_FOCUS
        mov dword [rsp + frame.ev + abi.InputEvent.flags], 1
        jmp .push_it

    .ev_focus_out:
        and dword [rbx + X11Display.win_state], -(abi.WIN_STATE_FOCUSED + 1)
        mov dword [rsp + frame.ev + abi.InputEvent.kind], abi.EV_FOCUS
        mov dword [rsp + frame.ev + abi.InputEvent.flags], 0
        jmp .push_it

    .ev_expose:
        cmp word [rbx + X11Display.rx_ev + 16], 0
        jne .drain_lp
        mov dword [rsp + frame.ev + abi.InputEvent.kind], abi.EV_EXPOSE
        jmp .push_it

    .ev_cfg:
        movzx eax, word [rbx + X11Display.rx_ev + 20]
        movzx ecx, word [rbx + X11Display.rx_ev + 22]
        test eax, eax
        jz .drain_lp
        test ecx, ecx
        jz .drain_lp
        cmp eax, [rbx + X11Display.width]
        jne .do_resize
        cmp ecx, [rbx + X11Display.height]
        je .drain_lp
    .do_resize:
        mov [rbx + X11Display.width], eax
        mov [rbx + X11Display.height], ecx
        mov dword [rsp + frame.ev + abi.InputEvent.kind], abi.EV_RESIZE
        mov [rsp + frame.ev + abi.InputEvent.a], eax
        mov [rsp + frame.ev + abi.InputEvent.b], ecx
        mov dword [rsp + frame.ev + abi.InputEvent.c], 1
        jmp .push_it

    .ev_cmsg:
        mov eax, [rbx + X11Display.wm_delete]
        test eax, eax
        jz .drain_lp
        cmp eax, [rbx + X11Display.rx_ev + 12]
        jne .drain_lp
        mov dword [rsp + frame.ev + abi.InputEvent.kind], abi.EV_CLOSE

    .push_it:
        mov rdi, rbx
        lea rsi, [rsp + frame.ev]
        call x11_push_ev
        jmp .drain_lp

    .partial:
        mov [rbx + X11Display.rx_len], eax
    .ok:
        xor eax, eax
        jmp .done
    .eof:
        mov rax, -abi.EPIPE
        jmp .done
    .bad:
        mov rax, -abi.EINVAL
    .done:
    end
    ret

// x11_next_event(rdi=X11Display*, rsi=abi.InputEvent* out) -> eax=1 if popped else 0
x11_next_event:
    test rdi, rdi
    jz .empty
    test rsi, rsi
    jz .empty
    mov eax, [rdi + X11Display.ev_count]
    test eax, eax
    jz .empty
    mov ecx, [rdi + X11Display.ev_head]
    and ecx, X11_EV_RING_MASK
    shl ecx, 5                              // * 32
    lea rdx, [rdi + X11Display.ev_ring]
    add rdx, rcx
    mov rax, [rdx + 0]
    mov [rsi + 0], rax
    mov rax, [rdx + 8]
    mov [rsi + 8], rax
    mov rax, [rdx + 16]
    mov [rsi + 16], rax
    mov rax, [rdx + 24]
    mov [rsi + 24], rax
    mov eax, [rdi + X11Display.ev_head]
    add eax, 1
    and eax, X11_EV_RING_MASK
    mov [rdi + X11Display.ev_head], eax
    sub dword [rdi + X11Display.ev_count], 1
    mov eax, 1
    ret
.empty:
    xor eax, eax
    ret

// x11_present(rdi=X11Display*, rsi=abi.Surface*, rdx=abi.Rect* dmg_or_null, ecx=is_opaque_u32) -> rax=0 or -errno
// Zero-copy chunked ZPixmap PutImage over optional Y-band damage [y0, y1).
x11_present:
    frame save rbx, r12, r13, r14, r15, locals(hdr: u8[24], rows: u32, sbytes: u32, rps: u32, stride: u32, surf_w: u32), align 16
        test rdi, rdi
        jz .bad
        test rsi, rsi
        jz .bad
        mov rbx, rdi                        // X11Display*
        cmp dword [rbx + X11Display.fd], 0
        jl .bad

        mov r12, [rsi + abi.Surface.pixels]
        test r12, r12
        jz .bad
        mov r13d, [rsi + abi.Surface.width]
        mov r14d, [rsi + abi.Surface.height]
        test r13d, r13d
        jz .ok
        test r14d, r14d
        jz .ok
        mov [rsp + frame.surf_w], r13d

        mov eax, [rsi + abi.Surface.stride_bytes]
        test eax, eax
        jnz .have_stride
        mov eax, r13d
        shl eax, 2
    .have_stride:
        mov [rsp + frame.stride], eax

        // Compute Y-band [r15d=y0, r14d=y1)
        xor r15d, r15d
        test rdx, rdx
        jz .have_band
        mov eax, [rdx + abi.Rect.h]
        test eax, eax
        jle .ok
        mov ecx, [rdx + abi.Rect.y]
        add eax, ecx                        // y1 = dmg.y + dmg.h
        test eax, eax
        jle .ok
        test ecx, ecx
        jns .y0_ok
        xor ecx, ecx
    .y0_ok:
        cmp eax, r14d
        jle .y1_ok
        mov eax, r14d
    .y1_ok:
        cmp ecx, eax
        jge .ok
        mov r15d, ecx                       // y0
        mov r14d, eax                       // y1
    .have_band:

        // Advance pixel ptr to row y0: r12 += y0 * stride
        mov eax, r15d
        mov ecx, [rsp + frame.stride]
        imul rax, rcx
        add r12, rax

        // Compute max_bytes = clamp(max_req_len * 4 - 24, 16360, 131072)
        mov eax, [rbx + X11Display.max_req_len]
        shl eax, 2
        cmp eax, X11_MIN_PUT_BYTES + 24
        jae .max_ge_min
        mov eax, X11_MIN_PUT_BYTES + 24
    .max_ge_min:
        sub eax, 24
        cmp eax, X11_MAX_PUT_BYTES
        jbe .max_ok
        mov eax, X11_MAX_PUT_BYTES
    .max_ok:

        // Compute rows_per_strip = max_bytes / (surf_w * 4), forced to 1 if stride != surf_w * 4
        mov ecx, r13d
        shl ecx, 2                          // row_bytes = surf_w * 4
        cmp ecx, [rsp + frame.stride]
        jne .force_one_row
        xor edx, edx
        div ecx
        test eax, eax
        jnz .store_rps
    .force_one_row:
        mov eax, 1
    .store_rps:
        mov [rsp + frame.rps], eax

    .row_lp:
        cmp r15d, r14d
        jae .ok
        mov eax, [rsp + frame.rps]
        mov ecx, r14d
        sub ecx, r15d
        cmp eax, ecx
        jbe .have_rows
        mov eax, ecx
    .have_rows:
        mov [rsp + frame.rows], eax
        mov ecx, [rsp + frame.surf_w]
        shl ecx, 2                          // row_bytes
        mul ecx                             // eax = strip_bytes
        mov [rsp + frame.sbytes], eax
        lea ecx, [eax + 24]
        shr ecx, 2                          // req_len_dwords

        mov byte [rsp + frame.hdr + 0], X11_REQ_PUT_IMAGE
        mov byte [rsp + frame.hdr + 1], X11_IMAGE_ZPIXMAP
        mov [rsp + frame.hdr + 2], cx
        mov ecx, [rbx + X11Display.wid]
        mov [rsp + frame.hdr + 4], ecx
        mov ecx, [rbx + X11Display.gc]
        mov [rsp + frame.hdr + 8], ecx
        mov ax, [rsp + frame.surf_w]
        mov [rsp + frame.hdr + 12], ax
        mov ax, [rsp + frame.rows]
        mov [rsp + frame.hdr + 14], ax
        mov word [rsp + frame.hdr + 16], 0  // dst_x = 0
        mov [rsp + frame.hdr + 18], r15w    // dst_y = cur_y
        mov byte [rsp + frame.hdr + 20], 0  // left_pad = 0
        mov cl, [rbx + X11Display.win_depth]
        mov [rsp + frame.hdr + 21], cl
        mov word [rsp + frame.hdr + 22], 0

        mov edi, [rbx + X11Display.fd]
        lea rsi, [rsp + frame.hdr]
        mov edx, 24
        call linux.sys_write_all
        test rax, rax
        jl .done

        mov edi, [rbx + X11Display.fd]
        mov rsi, r12
        mov edx, [rsp + frame.sbytes]
        call linux.sys_write_all
        test rax, rax
        jl .done

        mov eax, [rsp + frame.rows]
        add r15d, eax
        mov ecx, [rsp + frame.stride]
        imul rax, rcx
        add r12, rax
        jmp .row_lp

    .ok:
        xor eax, eax
        jmp .done
    .bad:
        mov rax, -abi.EINVAL
    .done:
    end
    ret

// x11_set_title(rdi=X11Display*, rsi=title_cstr)
x11_set_title:
    frame save rbx, r12, locals(tx: u8[256]), align 16
        test rdi, rdi
        jz .done
        test rsi, rsi
        jz .done
        mov rbx, rdi
        cmp dword [rbx + X11Display.fd], 0
        jl .done

        xor r12d, r12d
    .tlen:
        cmp byte [rsi + r12], 0
        je .got_tlen
        add r12d, 1
        cmp r12d, 224
        jb .tlen
    .got_tlen:
        lea eax, [r12d + 3]
        and eax, -4                         // padded len
        lea ecx, [eax + 24]                 // total request bytes
        mov edx, ecx
        shr edx, 2                          // dwords

        mov byte [rsp + frame.tx + 0], X11_REQ_CHANGE_PROPERTY
        mov byte [rsp + frame.tx + 1], X11_PROP_MODE_REPLACE
        mov [rsp + frame.tx + 2], dx
        mov r8d, [rbx + X11Display.wid]
        mov [rsp + frame.tx + 4], r8d
        mov dword [rsp + frame.tx + 8], X11_ATOM_WM_NAME
        mov dword [rsp + frame.tx + 12], X11_ATOM_STRING
        mov byte [rsp + frame.tx + 16], 8
        mov byte [rsp + frame.tx + 17], 0
        mov word [rsp + frame.tx + 18], 0
        mov [rsp + frame.tx + 20], r12d

        xor r8d, r8d
    .tcp:
        cmp r8d, r12d
        jae .tpad
        mov r9b, [rsi + r8]
        mov [rsp + frame.tx + 24 + r8], r9b
        add r8d, 1
        jmp .tcp
    .tpad:
        cmp r8d, eax
        jae .tsend
        mov byte [rsp + frame.tx + 24 + r8], 0
        add r8d, 1
        jmp .tpad
    .tsend:
        mov edi, [rbx + X11Display.fd]
        lea rsi, [rsp + frame.tx]
        mov edx, ecx
        call linux.sys_write_all
    .done:
    end
    ret

// x11_close(rdi=X11Display*)
x11_close:
    frame save rbx, align 16
        test rdi, rdi
        jz .done
        mov rbx, rdi
        mov edi, [rbx + X11Display.fd]
        cmp edi, 0
        jl .done
        call linux.sys_close
        mov dword [rbx + X11Display.fd], -1
    .done:
    end
    ret

// x11_win_state(rdi=X11Display*) -> eax=u32 (abi.WIN_STATE_* bitmask)
x11_win_state:
    test rdi, rdi
    jz .zero
    mov eax, [rdi + X11Display.win_state]
    ret
.zero:
    xor eax, eax
    ret

// x11_has_blur(rdi=X11Display*) -> eax=u32 (1 if compositor backdrop blur confirmed, else 0)
x11_has_blur:
    test rdi, rdi
    jz .zero
    mov eax, [rdi + X11Display.has_blur]
    ret
.zero:
    xor eax, eax
    ret

// x11_window_op(rdi=X11Display*, esi=op_u32, edx=arg_u32) -> rax=0 or -errno
// Dispatches EWMH _NET_WM_MOVERESIZE, WM_CHANGE_STATE (IconicState), and _NET_WM_STATE (Maximized).
x11_window_op:
    frame save rbx, locals(tx: u8[56], ev: abi.InputEvent), align 16
        test rdi, rdi
        jz .bad
        mov rbx, rdi
        cmp dword [rbx + X11Display.fd], 0
        jl .bad

        cmp esi, abi.WIN_OP_START_MOVE
        je .op_move
        cmp esi, abi.WIN_OP_START_RESIZE
        je .op_resize
        cmp esi, abi.WIN_OP_MINIMIZE
        je .op_minimize
        cmp esi, abi.WIN_OP_TOGGLE_MAX
        je .op_toggle_max
        cmp esi, abi.WIN_OP_SET_CURSOR
        je .ok
        mov rax, -abi.ENOSYS
        jmp .done

    .op_move:
        mov eax, [rbx + X11Display.atom_moveresize]
        test eax, eax
        jz .ok
        mov r8d, X11_MOVERESIZE_MOVE
        jmp .send_moveresize

    .op_resize:
        mov eax, [rbx + X11Display.atom_moveresize]
        test eax, eax
        jz .ok
        cmp edx, abi.EDGE_TOP_LEFT
        je .dir_tl
        cmp edx, abi.EDGE_TOP
        je .dir_t
        cmp edx, abi.EDGE_TOP_RIGHT
        je .dir_tr
        cmp edx, abi.EDGE_RIGHT
        je .dir_r
        cmp edx, abi.EDGE_BOTTOM_RIGHT
        je .dir_br
        cmp edx, abi.EDGE_BOTTOM
        je .dir_b
        cmp edx, abi.EDGE_BOTTOM_LEFT
        je .dir_bl
        cmp edx, abi.EDGE_LEFT
        je .dir_l
        jmp .bad
    .dir_tl:
        mov r8d, X11_MOVERESIZE_SIZE_TOPLEFT
        jmp .send_moveresize
    .dir_t:
        mov r8d, X11_MOVERESIZE_SIZE_TOP
        jmp .send_moveresize
    .dir_tr:
        mov r8d, X11_MOVERESIZE_SIZE_TOPRIGHT
        jmp .send_moveresize
    .dir_r:
        mov r8d, X11_MOVERESIZE_SIZE_RIGHT
        jmp .send_moveresize
    .dir_br:
        mov r8d, X11_MOVERESIZE_SIZE_BOTTOMRIGHT
        jmp .send_moveresize
    .dir_b:
        mov r8d, X11_MOVERESIZE_SIZE_BOTTOM
        jmp .send_moveresize
    .dir_bl:
        mov r8d, X11_MOVERESIZE_SIZE_BOTTOMLEFT
        jmp .send_moveresize
    .dir_l:
        mov r8d, X11_MOVERESIZE_SIZE_LEFT

    .send_moveresize:
        // UngrabPointer (8B at tx+0..7) so WM can acquire pointer grab
        mov byte [rsp + frame.tx + 0], X11_REQ_UNGRAB_POINTER
        mov byte [rsp + frame.tx + 1], 0
        mov word [rsp + frame.tx + 2], 2
        mov dword [rsp + frame.tx + 4], 0               // CurrentTime

        // SendEvent _NET_WM_MOVERESIZE ClientMessage (44B at tx+8..51)
        mov byte [rsp + frame.tx + 8], X11_REQ_SEND_EVENT
        mov byte [rsp + frame.tx + 9], 0                // propagate = 0
        mov word [rsp + frame.tx + 10], 11              // 44 / 4
        mov ecx, [rbx + X11Display.root_win]
        mov [rsp + frame.tx + 12], ecx
        mov dword [rsp + frame.tx + 16], X11_ROOT_SEND_MASK
        mov byte [rsp + frame.tx + 20], X11_EVENT_CLIENT_MESSAGE
        mov byte [rsp + frame.tx + 21], 32              // format = 32
        mov word [rsp + frame.tx + 22], 0
        mov ecx, [rbx + X11Display.wid]
        mov [rsp + frame.tx + 24], ecx
        mov [rsp + frame.tx + 28], eax                  // atom_moveresize
        mov ecx, [rbx + X11Display.last_root_x]
        mov [rsp + frame.tx + 32], ecx
        mov ecx, [rbx + X11Display.last_root_y]
        mov [rsp + frame.tx + 36], ecx
        mov [rsp + frame.tx + 40], r8d                  // direction (0..8)
        mov dword [rsp + frame.tx + 44], 1              // button = 1 (left)
        mov dword [rsp + frame.tx + 48], 1              // source = 1 (normal app)

        mov edi, [rbx + X11Display.fd]
        lea rsi, [rsp + frame.tx]
        mov edx, 52
        call linux.sys_write_all
        jmp .done

    .op_minimize:
        mov eax, [rbx + X11Display.atom_change_state]
        test eax, eax
        jz .ok
        mov byte [rsp + frame.tx + 0], X11_REQ_SEND_EVENT
        mov byte [rsp + frame.tx + 1], 0
        mov word [rsp + frame.tx + 2], 11
        mov ecx, [rbx + X11Display.root_win]
        mov [rsp + frame.tx + 4], ecx
        mov dword [rsp + frame.tx + 8], X11_ROOT_SEND_MASK
        mov byte [rsp + frame.tx + 12], X11_EVENT_CLIENT_MESSAGE
        mov byte [rsp + frame.tx + 13], 32
        mov word [rsp + frame.tx + 14], 0
        mov ecx, [rbx + X11Display.wid]
        mov [rsp + frame.tx + 16], ecx
        mov [rsp + frame.tx + 20], eax                  // atom_change_state
        mov dword [rsp + frame.tx + 24], X11_ICONIC_STATE
        mov dword [rsp + frame.tx + 28], 0
        mov dword [rsp + frame.tx + 32], 0
        mov dword [rsp + frame.tx + 36], 0
        mov dword [rsp + frame.tx + 40], 0

        mov edi, [rbx + X11Display.fd]
        lea rsi, [rsp + frame.tx]
        mov edx, 44
        call linux.sys_write_all
        jmp .done

    .op_toggle_max:
        mov eax, [rbx + X11Display.atom_net_state]
        test eax, eax
        jz .ok
        mov byte [rsp + frame.tx + 0], X11_REQ_SEND_EVENT
        mov byte [rsp + frame.tx + 1], 0
        mov word [rsp + frame.tx + 2], 11
        mov ecx, [rbx + X11Display.root_win]
        mov [rsp + frame.tx + 4], ecx
        mov dword [rsp + frame.tx + 8], X11_ROOT_SEND_MASK
        mov byte [rsp + frame.tx + 12], X11_EVENT_CLIENT_MESSAGE
        mov byte [rsp + frame.tx + 13], 32
        mov word [rsp + frame.tx + 14], 0
        mov ecx, [rbx + X11Display.wid]
        mov [rsp + frame.tx + 16], ecx
        mov [rsp + frame.tx + 20], eax                  // atom_net_state
        mov dword [rsp + frame.tx + 24], X11_NET_WM_STATE_TOGGLE
        mov ecx, [rbx + X11Display.atom_max_vert]
        mov [rsp + frame.tx + 28], ecx
        mov ecx, [rbx + X11Display.atom_max_horz]
        mov [rsp + frame.tx + 32], ecx
        mov dword [rsp + frame.tx + 36], 1              // source = 1 (normal app)
        mov dword [rsp + frame.tx + 40], 0

        mov edi, [rbx + X11Display.fd]
        lea rsi, [rsp + frame.tx]
        mov edx, 44
        call linux.sys_write_all
        test rax, rax
        jl .done

        mov eax, [rbx + X11Display.win_state]
        xor eax, abi.WIN_STATE_MAXIMIZED
        mov [rbx + X11Display.win_state], eax

        mov qword [rsp + frame.ev + 0], 0
        mov qword [rsp + frame.ev + 8], 0
        mov qword [rsp + frame.ev + 16], 0
        mov qword [rsp + frame.ev + 24], 0
        mov dword [rsp + frame.ev + abi.InputEvent.kind], abi.EV_STATE
        mov [rsp + frame.ev + abi.InputEvent.flags], eax
        mov rdi, rbx
        lea rsi, [rsp + frame.ev]
        call x11_push_ev

    .ok:
        xor eax, eax
        jmp .done
    .bad:
        mov rax, -abi.EINVAL
    .done:
    end
    ret

end
