// src/abi.asm — Layer 0: Frozen ABI Constants, Shared Structs & W^X ELF64 Header
// Emits 0 bytes on import. Zero dependencies.
// Owned by the integrator; all Rotom modules import this file.

// ============================================================================
// ELF64 W^X Executable Header Constants & Template
// ============================================================================

ELF_MAG0       = 0x7f
ELF_MAG1       = 'E'
ELF_MAG2       = 'L'
ELF_MAG3       = 'F'
ELFCLASS64     = 2
ELFDATA2LSB    = 1
EV_CURRENT     = 1
ELFOSABI_NONE  = 0
ET_EXEC        = 2
EM_X86_64      = 62
EM_AARCH64     = 183
if_arch aarch64
    ELF_MACHINE = EM_AARCH64
elseif_arch x86
    ELF_MACHINE = EM_X86_64
else
    assert 0
end
PT_LOAD        = 1
PT_GNU_STACK   = 0x6474e551
PF_X           = 1
PF_W           = 2
PF_R           = 4

ELF64_EHDR_SIZE = 64
ELF64_PHDR_SIZE = 56

// Parameterized W^X ELF64 Header (232 bytes: Ehdr + RX PT_LOAD + RW PT_LOAD + NX GNU_STACK)
// Precondition: text_end / rw_vaddr must be 0x1000-aligned so RX and RW never share a page.
region elf64_wx_header(entry, base, rx_size, rw_off, rw_vaddr, rw_filesz, rw_memsz)
    byte ELF_MAG0, ELF_MAG1, ELF_MAG2, ELF_MAG3
    byte ELFCLASS64, ELFDATA2LSB, EV_CURRENT, ELFOSABI_NONE
    fill 8, 0
    word ET_EXEC
    word ELF_MACHINE
    dword EV_CURRENT
    qword entry
    qword ELF64_EHDR_SIZE       // e_phoff = 64
    qword 0                     // e_shoff = 0
    dword 0                     // e_flags = 0
    word ELF64_EHDR_SIZE        // e_ehsize = 64
    word ELF64_PHDR_SIZE        // e_phentsize = 56
    word 3                      // e_phnum = 3
    word 0, 0, 0
    // PT_LOAD[0]: Read + Execute (code + rodata)
    dword PT_LOAD
    dword PF_R | PF_X
    qword 0
    qword base
    qword base
    qword rx_size
    qword rx_size
    qword 0x1000
    // PT_LOAD[1]: Read + Write (data + BSS, non-executable)
    dword PT_LOAD
    dword PF_R | PF_W
    qword rw_off
    qword rw_vaddr
    qword rw_vaddr
    qword rw_filesz
    qword rw_memsz
    qword 0x1000
    // PT_GNU_STACK: Read + Write (non-executable stack)
    dword PT_GNU_STACK
    dword PF_R | PF_W
    qword 0, 0, 0, 0, 0, 16
end

// ============================================================================
// Linux Syscall Numbers (Dual-Arch: aarch64 + x86-64)
// ============================================================================

if_arch aarch64
    SYS_DUP3            = 24
    SYS_FCNTL           = 25
    SYS_IOCTL           = 29
    SYS_FTRUNCATE       = 46
    SYS_CHDIR           = 49
    SYS_OPENAT          = 56
    SYS_CLOSE           = 57
    SYS_PIPE2           = 59
    SYS_GETDENTS64      = 61
    SYS_LSEEK           = 62
    SYS_READ            = 63
    SYS_WRITE           = 64
    SYS_PPOLL           = 73
    SYS_SIGNALFD4       = 74
    SYS_READLINKAT      = 78
    SYS_TIMERFD_CREATE  = 85
    SYS_TIMERFD_SETTIME = 86
    SYS_EXIT            = 93
    SYS_EXIT_GROUP      = 94
    SYS_NANOSLEEP       = 101
    SYS_CLOCK_GETTIME   = 113
    SYS_KILL            = 129
    SYS_RT_SIGACTION    = 134
    SYS_RT_SIGPROCMASK  = 135
    SYS_SETSID          = 157
    SYS_GETPID          = 172
    SYS_SOCKET          = 198
    SYS_CONNECT         = 203
    SYS_SENDMSG         = 211
    SYS_RECVMSG         = 212
    SYS_MUNMAP          = 215
    SYS_CLONE           = 220
    SYS_EXECVE          = 221
    SYS_MMAP            = 222
    SYS_WAIT4           = 260
    SYS_MEMFD_CREATE    = 279
elseif_arch x86
    SYS_READ            = 0
    SYS_WRITE           = 1
    SYS_CLOSE           = 3
    SYS_POLL            = 7
    SYS_LSEEK           = 8
    SYS_MMAP            = 9
    SYS_MUNMAP          = 11
    SYS_RT_SIGACTION    = 13
    SYS_RT_SIGPROCMASK  = 14
    SYS_IOCTL           = 16
    SYS_DUP2            = 33
    SYS_NANOSLEEP       = 35
    SYS_GETPID          = 39
    SYS_SOCKET          = 41
    SYS_CONNECT         = 42
    SYS_SENDMSG         = 46
    SYS_RECVMSG         = 47
    SYS_CLONE           = 56
    SYS_EXECVE          = 59
    SYS_EXIT            = 60
    SYS_WAIT4           = 61
    SYS_KILL            = 62
    SYS_FCNTL           = 72
    SYS_FTRUNCATE       = 77
    SYS_CHDIR           = 80
    SYS_SETSID          = 112
    SYS_GETDENTS64      = 217
    SYS_CLOCK_GETTIME   = 228
    SYS_EXIT_GROUP      = 231
    SYS_OPENAT          = 257
    SYS_READLINKAT      = 267
    SYS_TIMERFD_CREATE  = 283
    SYS_TIMERFD_SETTIME = 286
    SYS_SIGNALFD4       = 289
    SYS_PIPE2           = 293
    SYS_MEMFD_CREATE    = 319
else
    assert 0
end

// ============================================================================
// Linux File, Signal, Socket, Poll, Timer & PTY Constants
// ============================================================================

STDIN  = 0
STDOUT = 1
STDERR = 2

AT_FDCWD   = -100
O_RDONLY   = 0
O_WRONLY   = 1
O_RDWR     = 2
O_CREAT    = 0x40
O_NOCTTY   = 0x100
O_TRUNC    = 0x200
O_NONBLOCK = 0x800
if_arch aarch64
    O_DIRECTORY = 0x4000
elseif_arch x86
    O_DIRECTORY = 0x10000
else
    assert 0
end
O_CLOEXEC  = 0x80000

SEEK_SET = 0
SEEK_CUR = 1
SEEK_END = 2

DT_UNKNOWN = 0
DT_DIR     = 4
DT_REG     = 8
DT_LNK     = 10

F_GETFL = 3
F_SETFL = 4

PROT_NONE  = 0
PROT_READ  = 1
PROT_WRITE = 2
MAP_SHARED    = 0x01
MAP_PRIVATE   = 0x02
MAP_ANONYMOUS = 0x20

// Errno values (negated in raw syscall returns)
EPERM   = 1
ENOENT  = 2
ESRCH   = 3
EINTR   = 4
EIO     = 5
EBADF   = 9
ECHILD  = 10
EAGAIN  = 11
ENOMEM  = 12
EACCES  = 13
EFAULT  = 14
EEXIST  = 17
EINVAL  = 22
EMFILE  = 24
ENOTTY  = 25
EPIPE   = 32
ERANGE  = 34
ENOSYS  = 38

// Sockets & ancillary messages
AF_UNIX          = 1
SOCK_STREAM      = 1
SOCK_NONBLOCK    = 0x800
SOCK_CLOEXEC     = 0x80000
SOL_SOCKET       = 1
SCM_RIGHTS       = 1
MSG_DONTWAIT     = 0x40
MSG_NOSIGNAL     = 0x4000
MSG_CMSG_CLOEXEC = 0x40000000

// Poll events
POLLIN   = 0x0001
POLLOUT  = 0x0004
POLLERR  = 0x0008
POLLHUP  = 0x0010
POLLNVAL = 0x0020

// memfd / clock / timerfd / signalfd
MFD_CLOEXEC     = 0x0001
CLOCK_MONOTONIC = 1
TFD_NONBLOCK    = 0x800
TFD_CLOEXEC     = 0x80000
SFD_NONBLOCK    = 0x800
SFD_CLOEXEC     = 0x80000

// Signals & wait4
SIGHUP       = 1
SIGINT       = 2
SIGQUIT      = 3
SIGKILL      = 9
SIGPIPE      = 13
SIGTERM      = 15
SIGCHLD      = 17
SIGTSTP      = 20
SIG_BLOCK    = 0
SIG_UNBLOCK  = 1
SIG_SETMASK  = 2
SIG_DFL      = 0
SIG_IGN      = 1
SA_RESTORER  = 0x04000000
WNOHANG      = 1

// PTY ioctls (x86-64 Linux)
TIOCSCTTY   = 0x540E
TIOCSWINSZ  = 0x5414
TIOCGPTN    = 0x80045430
TIOCSPTLCK  = 0x40045431
TIOCGPTPEER = 0x5441

// ============================================================================
// Linux Kernel Structs (x86-64)
// ============================================================================

struct Timespec
    tv_sec:  i64        // +0
    tv_nsec: i64        // +8
end
assert Timespec.SIZE == 16

struct Itimerspec
    int_sec:  i64       // +0
    int_nsec: i64       // +8
    val_sec:  i64       // +16
    val_nsec: i64       // +24
end
assert Itimerspec.SIZE == 32

struct PollFd
    fd:      i32        // +0
    events:  i16        // +4
    revents: i16        // +6
end
assert PollFd.SIZE == 8
assert PollFd.events == 4
assert PollFd.revents == 6

struct SockAddrUn
    sun_family: u16     // +0
    sun_path:   u8[108] // +2..109
end
assert SockAddrUn.SIZE == 110
assert SockAddrUn.sun_path == 2

struct Iovec
    iov_base: u64       // +0
    iov_len:  u64       // +8
end
assert Iovec.SIZE == 16

struct Msghdr
    msg_name:       u64 // +0
    msg_namelen:    u32 // +8
    _pad0:          u32 // +12
    msg_iov:        u64 // +16
    msg_iovlen:     u64 // +24
    msg_control:    u64 // +32
    msg_controllen: u64 // +40
    msg_flags:      i32 // +48
    _pad1:          u32 // +52
end
assert Msghdr.SIZE == 56
assert Msghdr.msg_iov == 16
assert Msghdr.msg_control == 32
assert Msghdr.msg_controllen == 40

struct Cmsghdr
    cmsg_len:   u64     // +0
    cmsg_level: i32     // +8
    cmsg_type:  i32     // +12
end
assert Cmsghdr.SIZE == 16

struct Winsize
    ws_row:    u16      // +0
    ws_col:    u16      // +2
    ws_xpixel: u16      // +4
    ws_ypixel: u16      // +6
end
assert Winsize.SIZE == 8

struct KernelSigAction
    sa_handler:  u64    // +0
    sa_flags:    u64    // +8
    sa_restorer: u64    // +16
    sa_mask:     u64    // +24
end
assert KernelSigAction.SIZE == 32

// ============================================================================
// Rotom UI, Typography, Color & Capacity Constants
// ============================================================================

// Embedded anti-aliased monospace glyph & cell dimensions (at scale=1)
GLYPH_W          = 9
GLYPH_H          = 18
CELL_W           = 9
CELL_H           = 20           // 1px top + 18px glyph + 1px bottom breathing room
TABBAR_H         = 38           // clean unified single-row top bar height (dp)
TRAFFIC_LIGHT_W  = 78           // macOS left traffic-light zone (3x12dp discs at x=18,38,58)
CORNER_RADIUS    = 10           // clean outer window corner radius (0 when maximized)
RESIZE_BORDER    = 6            // outer pixel band for native edge/corner drag-to-resize
PANE_PAD_X       = 12           // balanced terminal content padding
PANE_PAD_Y       = 8
DIVIDER_PX       = 1

// Cross-platform window chrome styles (--style windows|macos|gnome|kde, live cycle Ctrl+Shift+S)
STYLE_WINDOWS    = 0            // Windows 11 flat caption tiles (right: 3x46dp, red close hover)
STYLE_MACOS      = 1            // macOS traffic lights (left: 3x12dp circles)
STYLE_GNOME      = 2            // GNOME / Adwaita flat circular window buttons (right)
STYLE_KDE        = 3            // KDE / Breeze outlined circular window buttons (right)
STYLE_COUNT      = 4
// Legacy aliases kept for CLI/test compatibility
STYLE_TAHOE      = STYLE_WINDOWS
STYLE_CLASSIC    = STYLE_MACOS
STYLE_MINIMAL    = STYLE_GNOME
STYLE_MAVERICKS  = STYLE_KDE

// Modifiable UI appearance bitfield packed into LayoutState.ui_flags & Surface.reserved (u32)
// Zero-initialized value preserves exact legacy behavior for existing tests.
UI_FLAG_WIN_METRO     = 1 << 0  // 0 = macOS traffic lights (left), 1 = Windows Metro caption buttons (right)
UI_TAB_SHAPE_SHIFT    = 1       // bits 1..3: 0=Auto, 1=Chrome, 2=Rounded, 3=Pill, 4=Flat
UI_TAB_SHAPE_MASK     = 0x000E
UI_THEME_SHIFT        = 4       // bits 4..5: 0=Auto, 1=Graphite, 2=Light (Mavericks/Rex), 3=Obsidian
UI_THEME_MASK         = 0x0030
UI_ACCENT_SHIFT       = 6       // bits 6..8: 0=Aqua, 1=Periwinkle, 2=Emerald, 3=Amber, 4=Rose
UI_ACCENT_MASK        = 0x01C0
UI_CORNER_SHIFT       = 9       // bits 9..10: 0=Auto, 1=Sharp(0px), 2=Mavericks(6px), 3=Round(12px)
UI_CORNER_MASK        = 0x0600
UI_CURSOR_SHIFT       = 11      // bits 11..12: 0=Auto, 1=Block, 2=Underline, 3=Beam
UI_CURSOR_MASK        = 0x1800
UI_FLAG_SETTINGS_BTN  = 1 << 13 // 1 = show clickable Settings button in header bar
UI_PANE_HDR_SHIFT     = 14      // bits 14..15: 0=Auto, 1=Always, 2=Splits, 3=Hidden
UI_PANE_HDR_MASK      = 0xC000
UI_DPI_SHIFT          = 16      // bits 16..24: active OS DPI (0 -> 96 DPI = 100%; 144 = 150%; 192 = 200%)
UI_DPI_MASK           = 0x01FF0000
UI_PANE_STYLE_SHIFT   = 25      // bits 25..26: 0=Auto, 1=Flush, 2=Cards, 3=Gapped
UI_PANE_STYLE_MASK    = 0x06000000
UI_TAB_VIS_SHIFT      = 27      // bits 27..28: 0=Auto, 1=Progressive(1-tab hidden), 2=Always, 3=Compact(32dp)
UI_TAB_VIS_MASK       = 0x18000000
UI_TAB_TITLE_SHIFT    = 29      // bits 29..30: 0=Smart, 1=Count, 2=List, 3=Active
UI_TAB_TITLE_MASK     = 0x60000000

PANE_HDR_AUTO     = 0
PANE_HDR_ALWAYS   = 1
PANE_HDR_SPLITS   = 2
PANE_HDR_OFF      = 3

PANE_STYLE_AUTO   = 0
PANE_STYLE_FLUSH  = 1
PANE_STYLE_CARDS  = 2
PANE_STYLE_GAPPED = 3

TAB_VIS_AUTO      = 0
TAB_VIS_PD        = 1
TAB_VIS_ALWAYS    = 2
TAB_VIS_COMPACT   = 3

TAB_TITLE_SMART   = 0
TAB_TITLE_COUNT   = 1
TAB_TITLE_LIST    = 2
TAB_TITLE_ACTIVE  = 3

TAB_SHAPE_AUTO    = 0
TAB_SHAPE_CHROME  = 1
TAB_SHAPE_ROUNDED = 2
TAB_SHAPE_PILL    = 3
TAB_SHAPE_FLAT    = 4

WIN_CTRL_MAC      = 0
WIN_CTRL_METRO    = 1

THEME_AUTO        = 0
THEME_GRAPHITE    = 1
THEME_LIGHT       = 2
THEME_OBSIDIAN    = 3
THEME_MIDNIGHT    = 3           // alias kept for compatibility

ACCENT_AQUA       = 0
ACCENT_PERIWINKLE = 1
ACCENT_EMERALD    = 2
ACCENT_AMBER      = 3
ACCENT_ROSE       = 4
ACCENT_COUNT      = 5

CORNER_AUTO       = 0
CORNER_SHARP      = 1
CORNER_MAVERICKS  = 2
CORNER_ROUND      = 3

METRO_BTN_W       = 46          // Windows 11 flat caption tile width (dp)
METRO_ZONE_W      = 138         // 3 * 46dp (Min, Max/Restore, Close)
GNOME_BTN_SZ      = 24          // GNOME / Adwaita circular window button diameter (dp)
GNOME_ZONE_W      = 104         // 3 * 24 + 2 * 8 gap + 16 margin (dp)
KDE_BTN_SZ        = 22          // KDE / Breeze circular outlined window button diameter (dp)
KDE_ZONE_W        = 92          // 3 * 22 + 2 * 6 gap + 16 margin (dp)
TOP_TOOL_BTN_W    = 28          // unified top bar action button width/height (dp)
TOP_TOOL_GAP      = 4           // gap between top bar action buttons (dp)
SETTINGS_BTN_W    = 28
SETTINGS_BTN_H    = 28

DEFAULT_WIN_W    = 1080
DEFAULT_WIN_H    = 680
ALPHA_AUTO       = 0xFFFFFFFF   // auto-adapt: FROST_BG_ALPHA with blur, OPAQUE_BG_ALPHA without
FROST_BG_ALPHA   = 186          // ~73% heavy frosted glass when compositor blurs (Hyprland/KWin)
OPAQUE_BG_ALPHA  = 255          // 100% opaque default (no translucency by default)
DEFAULT_BG_ALPHA = 218          // fallback / test default (~85.5%)
MIN_BG_ALPHA     = 64
MAX_BG_ALPHA     = 255

// Limits
MAX_TABS          = 16
MAX_NODES_PER_TAB = 31          // binary split tree holding up to 16 leaf panes
MAX_LEAVES_TAB    = 16
MAX_PANES         = 64          // global pane pool across all tabs
MAX_COLS          = 512
MAX_ROWS          = 256
HISTORY_LINES     = 2048
TITLE_CAP         = 128

// Display backend modes (low 8 bits = backend selector; bit 8 = opt-out of CSD)
DISP_AUTO         = 0
DISP_WAYLAND      = 1
DISP_X11          = 2
DISP_WIN32        = 3           // prepared for future Windows Win32/DWM CSD backend
DISP_MACOS        = 4           // prepared for future macOS Cocoa/NSWindow CSD backend
DISP_BACKEND_MASK = 0xFF
DISP_OPT_SSD      = 1 << 8      // request server-side decorations instead of unified CSD

// Platform-neutral window state bitmask (Wayland xdg_toplevel, X11 EWMH, Win32, macOS)
WIN_STATE_MAXIMIZED  = 1 << 0
WIN_STATE_FULLSCREEN = 1 << 1
WIN_STATE_TILED      = 1 << 2
WIN_STATE_FOCUSED    = 1 << 3
WIN_STATE_CSD        = 1 << 4   // 1 when client owns unified decorations

// Platform-neutral resize edge bitmask (matches Wayland xdg_toplevel_resize_edge 1:1)
EDGE_NONE         = 0
EDGE_TOP          = 1
EDGE_BOTTOM       = 2
EDGE_LEFT         = 4
EDGE_TOP_LEFT     = 5
EDGE_BOTTOM_LEFT  = 6
EDGE_RIGHT        = 8
EDGE_TOP_RIGHT    = 9
EDGE_BOTTOM_RIGHT = 10

// Platform-neutral cursor shapes (maps 1:1 to Wayland wp_cursor_shape_v1, X11, Win32, macOS)
CURSOR_SHAPE_DEFAULT = 0
CURSOR_SHAPE_TEXT    = 1
CURSOR_SHAPE_POINTER = 2
CURSOR_SHAPE_EW      = 3
CURSOR_SHAPE_NS      = 4
CURSOR_SHAPE_NWSE    = 5
CURSOR_SHAPE_NESW    = 6

// Platform-neutral window operations for disp_window_op(disp, op, arg)
WIN_OP_START_MOVE   = 1         // native compositor/OS drag-move
WIN_OP_START_RESIZE = 2         // arg = EDGE_*
WIN_OP_MINIMIZE     = 3
WIN_OP_TOGGLE_MAX   = 4
WIN_OP_SET_CURSOR   = 5         // arg = CURSOR_SHAPE_*

// Tagged 32-bit cell colors (alpha belongs to paint, never stored in Cell!)
//   0x00RRGGBB -> 24-bit truecolor RGB
//   0x010000ii -> indexed palette color 0..255
//   0x02000000 -> terminal default foreground / background
COLOR_TAG_MASK    = 0xFF000000
COLOR_TAG_RGB     = 0x00000000
COLOR_TAG_INDEXED = 0x01000000
COLOR_TAG_DEFAULT = 0x02000000
COLOR_DEFAULT     = 0x02000000

// Cell attribute bitmask (u16)
ATTR_BOLD      = 1 << 0
ATTR_DIM       = 1 << 1
ATTR_ITALIC    = 1 << 2
ATTR_UNDERLINE = 1 << 3
ATTR_INVERSE   = 1 << 4
ATTR_STRIKE    = 1 << 5
ATTR_BLINK     = 1 << 6
ATTR_HIDDEN    = 1 << 7

// Cursor styles (DECSCUSR)
CURSOR_BLOCK     = 0
CURSOR_UNDERLINE = 1
CURSOR_BEAM      = 2

// Canonical Modifier Flags (u8)
MOD_SHIFT = 1 << 0              // 0x01
MOD_CAPS  = 1 << 1              // 0x02
MOD_CTRL  = 1 << 2              // 0x04
MOD_ALT   = 1 << 3              // 0x08 (Mod1)
MOD_SUPER = 1 << 4              // 0x10 (Mod4)

// Input Event Kinds (u32)
EV_NONE           = 0
EV_KEY            = 1
EV_POINTER_MOTION = 2
EV_POINTER_BUTTON = 3
EV_POINTER_AXIS   = 4
EV_RESIZE         = 5
EV_FOCUS          = 6
EV_CLOSE          = 7
EV_EXPOSE         = 8
EV_STATE          = 9           // flags = WIN_STATE_* bitmask

// Input Event Flags (u32)
EVF_PRESS   = 1
EVF_RELEASE = 2
EVF_REPEAT  = 4

// Pointer buttons
BTN_LEFT   = 1
BTN_MIDDLE = 2
BTN_RIGHT  = 3

// Layout split axes
SPLIT_NONE       = 0
SPLIT_LEFT_RIGHT = 1            // vertical divider separating left | right
SPLIT_TOP_BOTTOM = 2            // horizontal divider separating top / bottom

// Directional navigation
DIR_LEFT  = 0
DIR_RIGHT = 1
DIR_UP    = 2
DIR_DOWN  = 3

// Shortcut Actions (u16)
ACT_NONE            = 0
ACT_TAB_NEW         = 1
ACT_PANE_CLOSE      = 2
ACT_SPLIT_RIGHT     = 3
ACT_SPLIT_DOWN      = 4
ACT_FOCUS_LEFT      = 5
ACT_FOCUS_RIGHT     = 6
ACT_FOCUS_UP        = 7
ACT_FOCUS_DOWN      = 8
ACT_TAB_NEXT        = 9
ACT_TAB_PREV        = 10
ACT_PANE_ZOOM       = 11
ACT_ALPHA_INC       = 12
ACT_ALPHA_DEC       = 13
ACT_SCALE_INC       = 14
ACT_SCALE_DEC       = 15
ACT_SCALE_RESET     = 16
ACT_SCROLL_UP       = 17
ACT_SCROLL_DOWN     = 18
ACT_RESIZE_LEFT     = 19
ACT_RESIZE_RIGHT    = 20
ACT_RESIZE_UP       = 21
ACT_RESIZE_DOWN     = 22
ACT_STYLE_CYCLE     = 23        // Ctrl+Shift+S: cycle mavericks -> tahoe -> classic -> minimal
ACT_SETTINGS_TOGGLE = 24        // Ctrl+, / Ctrl+Shift+,: toggle interactive Settings panel
ACT_TAB_SELECT_BASE = 32        // 32..40 -> select tab 0..8

// Unified header & viewport hit-test results
HIT_NONE        = 0
HIT_TAB_ITEM    = 1
HIT_TAB_CLOSE   = 2
HIT_TAB_NEW     = 3
HIT_PANE        = 4
HIT_DIVIDER     = 5
HIT_WIN_CLOSE   = 6             // close button (macOS traffic light or Windows Metro)
HIT_WIN_MIN     = 7             // minimize button
HIT_WIN_MAX     = 8             // maximize/restore button
HIT_TITLE_DRAG  = 9             // empty header space (drag to move, dbl-click to maximize)
HIT_RESIZE_EDGE  = 10            // outer resize band (out_id = EDGE_*)
HIT_SETTINGS     = 11            // header Settings sliders button
HIT_PANE_SPLIT_V = 12            // Rex pane header action: split left/right (out_id = pane_id)
HIT_PANE_SPLIT_H = 13            // Rex pane header action: split top/bottom (out_id = pane_id)
HIT_PANE_ZOOM    = 14            // Rex pane header action: toggle pane zoom (out_id = pane_id)
HIT_PANE_CLOSE   = 15            // Rex pane header action: close pane (out_id = pane_id)

// ============================================================================
// Frozen Cross-Module Struct Contracts
// ============================================================================

// Single terminal cell: 16 bytes (4 cells per 64-byte cache line)
struct Cell
    cp:    u32          // +0   Unicode scalar value (0 or 0x20 = space)
    fg:    u32          // +4   tagged color (COLOR_TAG_*)
    bg:    u32          // +8   tagged color (COLOR_TAG_*)
    attrs: u16          // +12  ATTR_* bitmask
    width: u8           // +14  1 = normal, 2 = wide lead, 0 = continuation
    _pad:  u8           // +15
end
assert Cell.SIZE == 16
assert Cell.cp == 0
assert Cell.fg == 4
assert Cell.bg == 8
assert Cell.attrs == 12
assert Cell.width == 14

// Pixel rectangle: 16 bytes, half-open [x, x+w) x [y, y+h)
struct Rect
    x: i32              // +0
    y: i32              // +4
    w: i32              // +8
    h: i32              // +12
end
assert Rect.SIZE == 16
assert Rect.x == 0
assert Rect.y == 4
assert Rect.w == 8
assert Rect.h == 12

// Runtime-loadable 9x18 ASCII font atlas (Regular + Bold): 30800 bytes
FONT_ATLAS_GLYPHS = 95
FONT_GLYPH_BYTES  = 162
FONT_ATLAS_BYTES  = 15390

struct FontAtlas
    regular: u8[FONT_ATLAS_BYTES]   // +0      95 glyphs * 9 * 18 bytes
    _pad0:   u16                    // +15390  16-byte align
    bold:    u8[FONT_ATLAS_BYTES]   // +15392  95 glyphs * 9 * 18 bytes
    _pad1:   u16                    // +30782  16-byte align
    loaded:    u32                  // +30784  1 when runtime system/custom font is active
    dpi:       u32                  // +30788  active DPI (0 -> 96 DPI)
    ttf_font:  u64                  // +30792  *std_ttf.TtfFont for native-DPI monospace terminal text
    ui_ttf:    u64                  // +30800  *std_ttf.TtfFont for proportional UI font (Segoe UI / Sans)
    prefs_ptr: u64                  // +30808  *abi.RotomPrefs (or 0 for built-in defaults)
end
assert FontAtlas.SIZE == 30816
assert FontAtlas.regular == 0
assert FontAtlas.bold == 15392
assert FontAtlas.loaded == 30784
assert FontAtlas.dpi == 30788
assert FontAtlas.ttf_font == 30792
assert FontAtlas.ui_ttf == 30800
assert FontAtlas.prefs_ptr == 30808

// Rich Rex-inspired user preferences (64 bytes, 16-byte aligned)
PREF_TINT_CHROME = 1 << 0           // Tint headerbar/tabs with active terminal theme
PREF_SPECULAR    = 1 << 1           // elementary OS 1px specular edge highlights
PREF_CONTRAST    = 1 << 2           // Minimum-contrast readability boost for dim ANSI text
PREF_FORCE_CUR   = 1 << 3           // Ignore program DECSCUSR cursor shape overrides
PREF_FOCUS_MOUSE = 1 << 4           // Focus follows mouse across split panes
PREF_AUTOBALANCE = 1 << 5           // Auto-balance split divider ratios on split/close
PREF_CUSTOM_BG   = 1 << 6           // Override theme terminal background with custom_bg
PREF_CUSTOM_FG   = 1 << 7           // Override theme terminal foreground with custom_fg
PREF_CUSTOM_CUR  = 1 << 8           // Override theme cursor color with custom_cur
PREF_CUSTOM_ACC  = 1 << 9           // Override UI accent color with custom_acc

PREF_ACTIVE_TOP  = 0                // 2px accent top edge on focused split pane
PREF_ACTIVE_RING = 1                // Full 2px accent border ring around focused split pane
PREF_ACTIVE_LEFT = 2                // 3px accent left edge on focused split pane
PREF_ACTIVE_OFF  = 3                // No active pane highlight

PROG_STATUS_IDLE    = 0             // OSC 7501 Program Status Protocol
PROG_STATUS_WORKING = 1
PROG_STATUS_WAITING = 2
PROG_STATUS_DONE    = 3
PROG_STATUS_ERROR   = 4

struct RotomPrefs
    theme_id:      u32              // +0   0..11 built-in theme ID (src/themes.asm)
    font_id:       u32              // +4   selected FontCatalog entry index (0xFFFFFFFF = custom_path)
    font_pt:       u32              // +8   font size in pt (8..32, default 12)
    line_height:   u32              // +12  line height in % (95..180, default 120)
    pad_x:         u32              // +16  horizontal pane padding dp (0..32, default 12)
    pad_y:         u32              // +20  vertical pane padding dp (0..32, default 8)
    inactive_dim:  u32              // +24  inactive pane dim % (0..60, default 15)
    active_border: u32              // +28  PREF_ACTIVE_* (0=Top, 1=Ring, 2=Left, 3=Off)
    blink_ms:      u32              // +32  cursor blink interval ms (0=Off, 150..1500, default 530)
    flags:         u32              // +36  PREF_* bitmask
    scroll_lines:  u32              // +40  wheel scroll speed (1..20, default 3)
    prog_status:   u32              // +44  active tab OSC 7501 status indicator
    custom_bg:     u32              // +48  0x00RRGGBB custom background (when PREF_CUSTOM_BG set)
    custom_fg:     u32              // +52  0x00RRGGBB custom foreground (when PREF_CUSTOM_FG set)
    custom_cur:    u32              // +56  0x00RRGGBB custom cursor (when PREF_CUSTOM_CUR set)
    custom_acc:    u32              // +60  0x00RRGGBB custom accent (when PREF_CUSTOM_ACC set)
end
assert RotomPrefs.SIZE == 64

// Discovered monospace font entry (160 bytes) & FontCatalog (1424 bytes, 8 slots + custom path)
FONT_CATALOG_MAX = 8
struct FontEntry
    name: u8[32]                    // +0   Display family name (NUL-terminated)
    path: u8[128]                   // +32  Absolute TTF path (NUL-terminated)
end
assert FontEntry.SIZE == 160

struct FontCatalog
    count:       u32                // +0
    selected:    u32                // +4   0..count-1, or 0xFFFFFFFF for custom_path
    scroll_off:  u32                // +8
    _pad:        u32                // +12
    items:       FontEntry[FONT_CATALOG_MAX] // +16..1295
    custom_path: u8[128]            // +1296..1423 user-typed custom .ttf path (NUL-terminated)
end
assert FontCatalog.SIZE == 1424

// Canonical premultiplied 0xAARRGGBB software framebuffer: 32 bytes
struct Surface
    pixels:       u64   // +0   u32* top-down premultiplied ARGB8888 pixels
    width:        u32   // +8   width in pixels
    height:       u32   // +12  height in pixels
    stride_bytes: u32   // +16  row stride in bytes (width * 4)
    reserved:     u32   // +20
    font_atlas:   u64   // +24  abi.FontAtlas* (or 0 to use embedded JetBrains Mono fallback)
end
assert Surface.SIZE == 32
assert Surface.pixels == 0
assert Surface.width == 8
assert Surface.height == 12
assert Surface.stride_bytes == 16
assert Surface.font_atlas == 24

// Ordered backend-neutral input/window event: 32 bytes
struct InputEvent
    kind:    u32        // +0   EV_*
    flags:   u32        // +4   EVF_* (or focus 1/0)
    a:       i32        // +8   KEY: evdev; MOTION/BTN: x; AXIS: dy; RESIZE: w
    b:       i32        // +12  KEY: mods;  MOTION/BTN: y; AXIS: dx; RESIZE: h
    c:       i32        // +16  BTN: button (1=L,2=M,3=R); RESIZE: scale
    d:       i32        // +20  BTN: mods
    time_ms: u64        // +24  monotonic ms
end
assert InputEvent.SIZE == 32
assert InputEvent.kind == 0
assert InputEvent.flags == 4
assert InputEvent.a == 8
assert InputEvent.b == 12
assert InputEvent.c == 16
assert InputEvent.d == 20
assert InputEvent.time_ms == 24

// Display open options: 32 bytes
struct DisplayOpts
    backend_mode: u32   // +0   DISP_AUTO / DISP_WAYLAND / DISP_X11
    width:        u32   // +4   initial width in pixels
    height:       u32   // +8   initial height in pixels
    bg_alpha:     u32   // +12  initial background opacity 0..255
    title_cstr:   u64   // +16  window title NUL-terminated string
    app_id_cstr:  u64   // +24  Wayland app_id / X11 WM_CLASS string
end
assert DisplayOpts.SIZE == 32

// Leaf pane placement emitted by layout.asm: 24 bytes
struct PanePlacement
    pane_id:   u32      // +0
    is_active: u32      // +4   1 if focused leaf in active tab, else 0
    rect:      Rect     // +8..23
end
assert PanePlacement.SIZE == 24
assert PanePlacement.rect == 8

// Divider segment emitted by layout.asm: 16 bytes (just a Rect)
// Tab bar item placement emitted by layout.asm: 24 bytes
struct TabPlacement
    tab_idx:   u32      // +0
    is_active: u32      // +4
    rect:      Rect     // +8..23
end
assert TabPlacement.SIZE == 24
assert TabPlacement.rect == 8

// Incremental UTF-8 decoder state: 8 bytes (embeddable in VtParser)
struct Utf8State
    acc: u32            // +0   accumulated codepoint bits
    rem: u8             // +4   remaining continuation bytes expected (0..3)
    min_cp: u8          // +5   overlong rejection tag (0=none,1=0x80,2=0x800,3=0x10000)
    _pad: u16           // +6
end
assert Utf8State.SIZE == 8
