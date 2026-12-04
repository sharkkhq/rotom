// src/screen.asm — Layer 2: Terminal Screen Grid, Ring Scrollback, DECSTBM Margins & Alt Screen
// Dependencies: Layer 0 (abi.asm), Layer 1 (linux.asm)
// All routines use SysV AMD64 ABI and have machine-checkable contracts.

bits 64

import "abi.asm" as abi
import "linux.asm" as linux

// ============================================================================
// Screen Constants & Struct Contracts
// ============================================================================

SCREEN_MODE_DECAWM          = 1 << 0    // auto-wrap (default ON)
SCREEN_MODE_DECOM           = 1 << 1    // origin mode (default OFF)
SCREEN_MODE_DECCKM          = 1 << 2    // application cursor keys (default OFF)
SCREEN_MODE_ALT             = 1 << 3    // alternate screen active
SCREEN_MODE_BRACKETED_PASTE = 1 << 4    // ?2004h
SCREEN_MODE_CURSOR_VISIBLE  = 1 << 5    // ?25h (default ON)

SCREEN_MAX_TOTAL_ROWS = abi.MAX_ROWS + abi.HISTORY_LINES   // 2304

struct SavedCursor
    row:          u32                   // +0
    col:          u32                   // +4
    fg:           u32                   // +8
    bg:           u32                   // +12
    attrs:        u16                   // +16
    wrap_pending: u8                    // +18
    decom:        u8                    // +19
    charset_g0:   u8                    // +20  (0=ASCII, 1=DEC line drawing)
    _pad:         u8[3]                 // +21..23
end
assert SavedCursor.SIZE == 24
assert SavedCursor.row == 0
assert SavedCursor.col == 4
assert SavedCursor.fg == 8
assert SavedCursor.bg == 12
assert SavedCursor.attrs == 16
assert SavedCursor.wrap_pending == 18
assert SavedCursor.decom == 19
assert SavedCursor.charset_g0 == 20

struct Screen
    // Backing buffers (mmap_anon owned by Screen)
    pri_cells:     u64                  // +0   Cell* (pri_cap_rows * cols)
    pri_bytes:     u64                  // +8
    alt_cells:     u64                  // +16  Cell* (rows * cols)
    alt_bytes:     u64                  // +24

    // Dimensions & margins
    cols:          u32                  // +32
    rows:          u32                  // +36
    pri_cap_rows:  u32                  // +40  = rows + HISTORY_LINES
    scroll_top:    u32                  // +44  inclusive 0..rows-1
    scroll_bot:    u32                  // +48  inclusive 0..rows-1

    // Primary ring buffer indexing
    pri_vis_base:  u32                  // +52  logical index in pri_order of visible row 0
    hist_count:    u32                  // +56  valid scrollback lines above pri_vis_base (0..HISTORY_LINES)
    scroll_offset: u32                  // +60  lines scrolled UP into history (0 = live bottom)

    // Active cursor & pen
    cur_row:       u32                  // +64
    cur_col:       u32                  // +68
    pen_fg:        u32                  // +72
    pen_bg:        u32                  // +76
    pen_attrs:     u16                  // +80
    wrap_pending:  u8                   // +82
    cursor_style:  u8                   // +83  CURSOR_BLOCK/UNDERLINE/BEAM
    charset_g0:    u8                   // +84  0=ASCII, 1=DEC graphics
    _pad0:         u8[3]                // +85..87
    modes:         u32                  // +88  SCREEN_MODE_*
    full_dirty:    u32                  // +92  1 if entire screen needs repaint

    // Independent primary & alt DECSC/DECRC save slots
    save_pri:      SavedCursor          // +96..119
    save_alt:      SavedCursor          // +120..143

    // OSC title & terminal reply buffer
    title_len:     u32                  // +144
    title_dirty:   u32                  // +148
    reply_len:     u32                  // +152
    _pad1:         u32                  // +156
    title:         u8[abi.TITLE_CAP]    // +160..287
    reply_buf:     u8[64]               // +288..351

    // Per-visible-row dirty flags & row indirection tables
    dirty_rows:    u8[abi.MAX_ROWS]               // +352..607
    alt_order:     u16[abi.MAX_ROWS]              // +608..1119
    pri_order:     u16[SCREEN_MAX_TOTAL_ROWS]     // +1120..5727
end
assert Screen.SIZE == 5728
assert Screen.pri_cells == 0
assert Screen.alt_cells == 16
assert Screen.cols == 32
assert Screen.rows == 36
assert Screen.pri_cap_rows == 40
assert Screen.scroll_top == 44
assert Screen.scroll_bot == 48
assert Screen.pri_vis_base == 52
assert Screen.hist_count == 56
assert Screen.scroll_offset == 60
assert Screen.cur_row == 64
assert Screen.cur_col == 68
assert Screen.pen_fg == 72
assert Screen.pen_bg == 76
assert Screen.pen_attrs == 80
assert Screen.wrap_pending == 82
assert Screen.modes == 88
assert Screen.full_dirty == 92
assert Screen.save_pri == 96
assert Screen.save_alt == 120
assert Screen.title_len == 144
assert Screen.title == 160
assert Screen.reply_buf == 288
assert Screen.dirty_rows == 352
assert Screen.alt_order == 608
assert Screen.pri_order == 1120

// ============================================================================
// Machine-Checkable Contracts
// ============================================================================

contract _fill_cells_bce
    inputs    rdi, rsi, rdx, rcx
    outputs   none
    clobbers  rdi, rsi, flags
    stack_max 0
    stack_net 0
end

contract _live_row_ptr
    inputs    rdi, rsi
    outputs   rax
    clobbers  rcx, rdx, flags
    stack_max 0
    stack_net 0
end

contract _rotate_region_up
    inputs    rdi, rsi, rdx, rcx
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 640
    stack_net 0
end

contract _rotate_region_down
    inputs    rdi, rsi, rdx, rcx
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 640
    stack_net 0
end

contract screen_init
    inputs    rdi, rsi, rdx
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 96
    stack_net 0
end

contract screen_destroy
    inputs    rdi
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 32
    stack_net 0
end

contract screen_resize
    inputs    rdi, rsi, rdx
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 192
    stack_net 0
end

contract screen_reset
    inputs    rdi
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 32
    stack_net 0
end

contract screen_row_ptr
    inputs    rdi, rsi
    outputs   rax
    clobbers  rcx, rdx, rsi, flags
    stack_max 0
    stack_net 0
end

contract screen_put_char
    inputs    rdi, rsi, rdx
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 768
    stack_net 0
end

contract screen_newline
    inputs    rdi
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 704
    stack_net 0
end

contract screen_reverse_index
    inputs    rdi
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 704
    stack_net 0
end

contract screen_scroll_up
    inputs    rdi, rsi
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 672
    stack_net 0
end

contract screen_scroll_down
    inputs    rdi, rsi
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 672
    stack_net 0
end

contract screen_erase_display
    inputs    rdi, rsi
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 64
    stack_net 0
end

contract screen_erase_line
    inputs    rdi, rsi
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 32
    stack_net 0
end

contract screen_erase_chars
    inputs    rdi, rsi
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 32
    stack_net 0
end

contract screen_insert_chars
    inputs    rdi, rsi
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 64
    stack_net 0
end

contract screen_delete_chars
    inputs    rdi, rsi
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 64
    stack_net 0
end

contract screen_insert_lines
    inputs    rdi, rsi
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 672
    stack_net 0
end

contract screen_delete_lines
    inputs    rdi, rsi
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 672
    stack_net 0
end

contract screen_set_cursor
    inputs    rdi, rsi, rdx
    outputs   none
    clobbers  rax, rcx, rdx, rsi, flags
    stack_max 0
    stack_net 0
end

contract screen_set_margins
    inputs    rdi, rsi, rdx
    outputs   none
    clobbers  rax, flags
    stack_max 0
    stack_net 0
end

contract screen_save_cursor
    inputs    rdi
    outputs   none
    clobbers  rax, rsi, flags
    stack_max 0
    stack_net 0
end

contract screen_restore_cursor
    inputs    rdi
    outputs   none
    clobbers  rax, rcx, rsi, flags
    stack_max 0
    stack_net 0
end

contract screen_enter_alt
    inputs    rdi
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 48
    stack_net 0
end

contract screen_leave_alt
    inputs    rdi
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, flags
    stack_max 32
    stack_net 0
end

contract screen_scroll_view
    inputs    rdi, rsi
    outputs   none
    clobbers  rax, rcx, flags
    stack_max 0
    stack_net 0
end

contract screen_set_title
    inputs    rdi, rsi, rdx
    outputs   none
    clobbers  rax, rcx, rdx, rsi, r8, r9, flags
    stack_max 0
    stack_net 0
end

contract screen_push_reply
    inputs    rdi, rsi, rdx
    outputs   none
    clobbers  rax, rcx, rdx, rsi, r8, flags
    stack_max 0
    stack_net 0
end

contract screen_clear_dirty
    inputs    rdi
    outputs   none
    clobbers  rax, rcx, rdi, flags
    stack_max 0
    stack_net 0
end

// ============================================================================
// Implementation
// ============================================================================

region text, align=16

// _fill_cells_bce(rdi=Cell* dst, esi=count_u32, edx=fg_u32, ecx=bg_u32)
// Fills `count` cells with space (' '), fg=edx, bg=ecx, attrs=0, width=1.
_fill_cells_bce:
    test esi, esi
    jz .done
.lp:
    mov dword [rdi + abi.Cell.cp], ' '
    mov dword [rdi + abi.Cell.fg], edx
    mov dword [rdi + abi.Cell.bg], ecx
    mov dword [rdi + abi.Cell.attrs], 0x00010000    // attrs=0, width=1, _pad=0
    add rdi, abi.Cell.SIZE
    sub esi, 1
    jnz .lp
.done:
    ret

// _live_row_ptr(rdi=Screen*, esi=vis_row_u32) -> rax=Cell*
// Returns pointer to cell 0 of live visible row `vis_row` (ignoring scroll_offset).
_live_row_ptr:
    mov eax, dword [rdi + Screen.modes]
    test eax, SCREEN_MODE_ALT
    jnz .alt
    mov eax, dword [rdi + Screen.pri_vis_base]
    add eax, esi
    mov ecx, dword [rdi + Screen.pri_cap_rows]
    cmp eax, ecx
    jb .no_wrap
    sub eax, ecx
.no_wrap:
    movzx eax, word [rdi + Screen.pri_order + rax * 2]
    mov edx, dword [rdi + Screen.cols]
    imul rax, rdx
    shl rax, 4
    add rax, qword [rdi + Screen.pri_cells]
    ret
.alt:
    movzx eax, word [rdi + Screen.alt_order + rsi * 2]
    mov edx, dword [rdi + Screen.cols]
    imul rax, rdx
    shl rax, 4
    add rax, qword [rdi + Screen.alt_cells]
    ret

// _rotate_region_up(rdi=Screen*, esi=top_u32, edx=bot_u32, ecx=n_u32)
// Rotates rows [top..bot] UP by n lines (1 <= n <= bot - top + 1),
// clears the bottom n rows in [top..bot] with BCE, and marks [top..bot] dirty.
_rotate_region_up:
    frame save rbx, r12, r13, r14, r15, locals(tmp: u16[abi.MAX_ROWS]), align 16
        mov rbx, rdi                    // Screen*
        mov r12d, esi                   // top
        mov r13d, edx                   // bot
        mov r14d, ecx                   // n
        mov r15d, edx
        sub r15d, esi
        add r15d, 1                     // len = bot - top + 1

        mov eax, dword [rbx + Screen.modes]
        test eax, SCREEN_MODE_ALT
        jnz .alt_rot

        // Primary region rotation via pri_order
        mov r8d, dword [rbx + Screen.pri_vis_base]
        mov r9d, dword [rbx + Screen.pri_cap_rows]

        // Copy order[top..bot] into tmp[0..len-1]
        xor r10d, r10d
.pri_copy:
        cmp r10d, r15d
        jae .pri_write_init
        mov eax, r8d
        add eax, r12d
        add eax, r10d
        cmp eax, r9d
        jb .pc_ok
        sub eax, r9d
.pc_ok:
        movzx edx, word [rbx + Screen.pri_order + rax * 2]
        mov word [rsp + frame.tmp + r10 * 2], dx
        add r10d, 1
        jmp .pri_copy

.pri_write_init:
        xor r10d, r10d
.pri_write:
        cmp r10d, r15d
        jae .clear_bot
        mov eax, r10d
        add eax, r14d                   // src = i + n
        cmp eax, r15d
        jb .pw_src_ok
        sub eax, r15d
.pw_src_ok:
        movzx edx, word [rsp + frame.tmp + rax * 2]
        mov eax, r8d
        add eax, r12d
        add eax, r10d
        cmp eax, r9d
        jb .pw_dst_ok
        sub eax, r9d
.pw_dst_ok:
        mov word [rbx + Screen.pri_order + rax * 2], dx
        add r10d, 1
        jmp .pri_write

.alt_rot:
        // Alt screen region rotation via alt_order
        xor r10d, r10d
.alt_copy:
        cmp r10d, r15d
        jae .alt_write_init
        mov eax, r12d
        add eax, r10d
        movzx edx, word [rbx + Screen.alt_order + rax * 2]
        mov word [rsp + frame.tmp + r10 * 2], dx
        add r10d, 1
        jmp .alt_copy

.alt_write_init:
        xor r10d, r10d
.alt_write:
        cmp r10d, r15d
        jae .clear_bot
        mov eax, r10d
        add eax, r14d                   // src = i + n
        cmp eax, r15d
        jb .aw_src_ok
        sub eax, r15d
.aw_src_ok:
        movzx edx, word [rsp + frame.tmp + rax * 2]
        mov eax, r12d
        add eax, r10d
        mov word [rbx + Screen.alt_order + rax * 2], dx
        add r10d, 1
        jmp .alt_write

.clear_bot:
        // Clear bottom n rows: r = bot - n + 1 .. bot
        mov r15d, r13d
        sub r15d, r14d
        add r15d, 1                     // r = bot - n + 1
.clr_lp:
        cmp r15d, r13d
        ja .mark_dirty
        mov rdi, rbx
        mov esi, r15d
        call _live_row_ptr
        mov rdi, rax
        mov esi, dword [rbx + Screen.cols]
        mov edx, dword [rbx + Screen.pen_fg]
        mov ecx, dword [rbx + Screen.pen_bg]
        call _fill_cells_bce
        add r15d, 1
        jmp .clr_lp

.mark_dirty:
        mov eax, r12d
.dirty_lp:
        cmp eax, r13d
        ja .done
        mov byte [rbx + Screen.dirty_rows + rax], 1
        add eax, 1
        jmp .dirty_lp
.done:
    end
    ret

// _rotate_region_down(rdi=Screen*, esi=top_u32, edx=bot_u32, ecx=n_u32)
// Rotates rows [top..bot] DOWN by n lines (1 <= n <= bot - top + 1),
// clears the top n rows in [top..bot] with BCE, and marks [top..bot] dirty.
_rotate_region_down:
    frame save rbx, r12, r13, r14, r15, locals(tmp: u16[abi.MAX_ROWS]), align 16
        mov rbx, rdi                    // Screen*
        mov r12d, esi                   // top
        mov r13d, edx                   // bot
        mov r14d, ecx                   // n
        mov r15d, edx
        sub r15d, esi
        add r15d, 1                     // len = bot - top + 1

        mov eax, dword [rbx + Screen.modes]
        test eax, SCREEN_MODE_ALT
        jnz .alt_rot

        mov r8d, dword [rbx + Screen.pri_vis_base]
        mov r9d, dword [rbx + Screen.pri_cap_rows]

        xor r10d, r10d
.pri_copy:
        cmp r10d, r15d
        jae .pri_write_init
        mov eax, r8d
        add eax, r12d
        add eax, r10d
        cmp eax, r9d
        jb .pc_ok
        sub eax, r9d
.pc_ok:
        movzx edx, word [rbx + Screen.pri_order + rax * 2]
        mov word [rsp + frame.tmp + r10 * 2], dx
        add r10d, 1
        jmp .pri_copy

.pri_write_init:
        xor r10d, r10d
.pri_write:
        cmp r10d, r15d
        jae .clear_top
        mov eax, r10d
        add eax, r15d
        sub eax, r14d                   // src = (i + len - n) % len
        cmp eax, r15d
        jb .pw_src_ok
        sub eax, r15d
.pw_src_ok:
        movzx edx, word [rsp + frame.tmp + rax * 2]
        mov eax, r8d
        add eax, r12d
        add eax, r10d
        cmp eax, r9d
        jb .pw_dst_ok
        sub eax, r9d
.pw_dst_ok:
        mov word [rbx + Screen.pri_order + rax * 2], dx
        add r10d, 1
        jmp .pri_write

.alt_rot:
        xor r10d, r10d
.alt_copy:
        cmp r10d, r15d
        jae .alt_write_init
        mov eax, r12d
        add eax, r10d
        movzx edx, word [rbx + Screen.alt_order + rax * 2]
        mov word [rsp + frame.tmp + r10 * 2], dx
        add r10d, 1
        jmp .alt_copy

.alt_write_init:
        xor r10d, r10d
.alt_write:
        cmp r10d, r15d
        jae .clear_top
        mov eax, r10d
        add eax, r15d
        sub eax, r14d                   // src = (i + len - n) % len
        cmp eax, r15d
        jb .aw_src_ok
        sub eax, r15d
.aw_src_ok:
        movzx edx, word [rsp + frame.tmp + rax * 2]
        mov eax, r12d
        add eax, r10d
        mov word [rbx + Screen.alt_order + rax * 2], dx
        add r10d, 1
        jmp .alt_write

.clear_top:
        // Clear top n rows: r = top .. top + n - 1
        mov r15d, r12d
        add r14d, r12d                  // end_exclusive = top + n
.clr_lp:
        cmp r15d, r14d
        jae .mark_dirty
        mov rdi, rbx
        mov esi, r15d
        call _live_row_ptr
        mov rdi, rax
        mov esi, dword [rbx + Screen.cols]
        mov edx, dword [rbx + Screen.pen_fg]
        mov ecx, dword [rbx + Screen.pen_bg]
        call _fill_cells_bce
        add r15d, 1
        jmp .clr_lp

.mark_dirty:
        mov eax, r12d
.dirty_lp:
        cmp eax, r13d
        ja .done
        mov byte [rbx + Screen.dirty_rows + rax], 1
        add eax, 1
        jmp .dirty_lp
.done:
    end
    ret

// ============================================================================
// 1. screen_init(rdi=Screen*, esi=cols_u32, edx=rows_u32) -> rax=0 or -errno
// ============================================================================
screen_init:
    frame save rbx, r12, r13, r14, r15, align 16
        mov rbx, rdi                    // Screen*
        mov r12d, esi                   // cols
        mov r13d, edx                   // rows

        // Clamp cols to [1, MAX_COLS]
        cmp r12d, 1
        jae .cols_min_ok
        mov r12d, 1
.cols_min_ok:
        cmp r12d, abi.MAX_COLS
        jbe .cols_max_ok
        mov r12d, abi.MAX_COLS
.cols_max_ok:
        // Clamp rows to [1, MAX_ROWS]
        cmp r13d, 1
        jae .rows_min_ok
        mov r13d, 1
.rows_min_ok:
        cmp r13d, abi.MAX_ROWS
        jbe .rows_max_ok
        mov r13d, abi.MAX_ROWS
.rows_max_ok:

        // Zero entire Screen struct
        mov rdi, rbx
        mov esi, Screen.SIZE
        call linux.mem_zero

        // pri_cap_rows = rows + HISTORY_LINES
        mov r14d, r13d
        add r14d, abi.HISTORY_LINES

        // Allocate pri_cells: pri_cap_rows * cols * 16
        mov eax, r14d
        imul rax, r12
        shl rax, 4
        mov r15, rax                    // pri_bytes
        mov rdi, rax
        call linux.sys_mmap_anon
        test rax, rax
        js .err_ret
        mov qword [rbx + Screen.pri_cells], rax
        mov qword [rbx + Screen.pri_bytes], r15

        // Allocate alt_cells: rows * cols * 16
        mov eax, r13d
        imul rax, r12
        shl rax, 4
        mov r15, rax                    // alt_bytes
        mov rdi, rax
        call linux.sys_mmap_anon
        test rax, rax
        js .err_unmap_pri
        mov qword [rbx + Screen.alt_cells], rax
        mov qword [rbx + Screen.alt_bytes], r15

        // Store dimensions & defaults
        mov dword [rbx + Screen.cols], r12d
        mov dword [rbx + Screen.rows], r13d
        mov dword [rbx + Screen.pri_cap_rows], r14d
        mov dword [rbx + Screen.scroll_top], 0
        lea eax, [r13d - 1]
        mov dword [rbx + Screen.scroll_bot], eax

        mov dword [rbx + Screen.pen_fg], abi.COLOR_DEFAULT
        mov dword [rbx + Screen.pen_bg], abi.COLOR_DEFAULT
        mov dword [rbx + Screen.modes], SCREEN_MODE_DECAWM | SCREEN_MODE_CURSOR_VISIBLE
        mov dword [rbx + Screen.full_dirty], 1

        // Default colors for saved cursors
        mov dword [rbx + Screen.save_pri + SavedCursor.fg], abi.COLOR_DEFAULT
        mov dword [rbx + Screen.save_pri + SavedCursor.bg], abi.COLOR_DEFAULT
        mov dword [rbx + Screen.save_alt + SavedCursor.fg], abi.COLOR_DEFAULT
        mov dword [rbx + Screen.save_alt + SavedCursor.bg], abi.COLOR_DEFAULT

        // Init pri_order[i] = i (0..pri_cap_rows-1)
        xor ecx, ecx
.init_pri_ord:
        cmp ecx, r14d
        jae .init_alt_ord_start
        mov word [rbx + Screen.pri_order + rcx * 2], cx
        add ecx, 1
        jmp .init_pri_ord

.init_alt_ord_start:
        xor ecx, ecx
.init_alt_ord:
        cmp ecx, r13d
        jae .fill_cells
        mov word [rbx + Screen.alt_order + rcx * 2], cx
        add ecx, 1
        jmp .init_alt_ord

.fill_cells:
        // Fill initial visible primary rows & alt rows with default spaces
        mov esi, r13d
        imul esi, r12d                  // rows * cols
        mov rdi, qword [rbx + Screen.pri_cells]
        mov edx, abi.COLOR_DEFAULT
        mov ecx, abi.COLOR_DEFAULT
        call _fill_cells_bce

        mov esi, r13d
        imul esi, r12d
        mov rdi, qword [rbx + Screen.alt_cells]
        mov edx, abi.COLOR_DEFAULT
        mov ecx, abi.COLOR_DEFAULT
        call _fill_cells_bce

        xor eax, eax
        jmp .done

.err_unmap_pri:
        mov r12, rax                    // preserve -errno
        mov rdi, qword [rbx + Screen.pri_cells]
        mov rsi, qword [rbx + Screen.pri_bytes]
        call linux.sys_munmap
        mov qword [rbx + Screen.pri_cells], 0
        mov qword [rbx + Screen.pri_bytes], 0
        mov rax, r12
.err_ret:
.done:
    end
    ret

// ============================================================================
// 2. screen_destroy(rdi=Screen*)
// ============================================================================
screen_destroy:
    frame save rbx, align 16
        mov rbx, rdi
        mov rdi, qword [rbx + Screen.pri_cells]
        test rdi, rdi
        jz .chk_alt
        mov rsi, qword [rbx + Screen.pri_bytes]
        call linux.sys_munmap
        mov qword [rbx + Screen.pri_cells], 0
        mov qword [rbx + Screen.pri_bytes], 0
.chk_alt:
        mov rdi, qword [rbx + Screen.alt_cells]
        test rdi, rdi
        jz .done
        mov rsi, qword [rbx + Screen.alt_bytes]
        call linux.sys_munmap
        mov qword [rbx + Screen.alt_cells], 0
        mov qword [rbx + Screen.alt_bytes], 0
.done:
    end
    ret

// ============================================================================
// 3. screen_resize(rdi=Screen*, esi=new_cols, edx=new_rows) -> rax=0 or -errno
// ============================================================================
screen_resize:
    frame save rbx, r12, r13, r14, r15, locals(new_pri: u64, new_pri_sz: u64, new_alt: u64, new_alt_sz: u64, new_pri_cap: u32, copy_cols: u32, copy_rows: u32, copy_hist: u32, old_cols: u32, old_rows: u32, old_pri_cap: u32, old_vis_base: u32), align 16
        mov rbx, rdi                    // Screen*
        mov r12d, esi                   // new_cols
        mov r13d, edx                   // new_rows

        // Clamp new_cols to [1, MAX_COLS]
        cmp r12d, 1
        jae .nc_min
        mov r12d, 1
.nc_min:
        cmp r12d, abi.MAX_COLS
        jbe .nc_max
        mov r12d, abi.MAX_COLS
.nc_max:
        // Clamp new_rows to [1, MAX_ROWS]
        cmp r13d, 1
        jae .nr_min
        mov r13d, 1
.nr_min:
        cmp r13d, abi.MAX_ROWS
        jbe .nr_max
        mov r13d, abi.MAX_ROWS
.nr_max:

        // No-op if unchanged
        mov eax, dword [rbx + Screen.cols]
        mov ecx, dword [rbx + Screen.rows]
        cmp r12d, eax
        jne .do_resize
        cmp r13d, ecx
        jne .do_resize
        xor eax, eax
        jmp .done

.do_resize:
        mov dword [rsp + frame.old_cols], eax
        mov dword [rsp + frame.old_rows], ecx
        mov edx, dword [rbx + Screen.pri_cap_rows]
        mov dword [rsp + frame.old_pri_cap], edx
        mov edx, dword [rbx + Screen.pri_vis_base]
        mov dword [rsp + frame.old_vis_base], edx

        // new_pri_cap = new_rows + HISTORY_LINES
        mov r14d, r13d
        add r14d, abi.HISTORY_LINES
        mov dword [rsp + frame.new_pri_cap], r14d

        // Allocate new_pri_cells
        mov eax, r14d
        imul rax, r12
        shl rax, 4
        mov qword [rsp + frame.new_pri_sz], rax
        mov rdi, rax
        call linux.sys_mmap_anon
        test rax, rax
        js .err_ret
        mov qword [rsp + frame.new_pri], rax

        // Allocate new_alt_cells
        mov eax, r13d
        imul rax, r12
        shl rax, 4
        mov qword [rsp + frame.new_alt_sz], rax
        mov rdi, rax
        call linux.sys_mmap_anon
        test rax, rax
        js .err_unmap_new_pri
        mov qword [rsp + frame.new_alt], rax

        // copy_cols = min(old_cols, new_cols)
        mov eax, dword [rsp + frame.old_cols]
        cmp eax, r12d
        jbe .cc_ok
        mov eax, r12d
.cc_ok:
        mov dword [rsp + frame.copy_cols], eax

        // copy_rows = min(old_rows, new_rows)
        mov eax, dword [rsp + frame.old_rows]
        cmp eax, r13d
        jbe .cr_ok
        mov eax, r13d
.cr_ok:
        mov dword [rsp + frame.copy_rows], eax

        // copy_hist = min(old_hist_count, HISTORY_LINES)
        mov eax, dword [rbx + Screen.hist_count]
        cmp eax, abi.HISTORY_LINES
        jbe .ch_ok
        mov eax, abi.HISTORY_LINES
.ch_ok:
        mov dword [rsp + frame.copy_hist], eax

        // ---- Copy primary history rows 0..copy_hist-1 into new_pri rows 0..copy_hist-1 ----
        xor r15d, r15d                  // k = 0
.hist_lp:
        cmp r15d, dword [rsp + frame.copy_hist]
        jae .pri_vis_start
        // old_slot = (old_vis_base + old_pri_cap - copy_hist + k) % old_pri_cap
        mov eax, dword [rsp + frame.old_vis_base]
        add eax, dword [rsp + frame.old_pri_cap]
        sub eax, dword [rsp + frame.copy_hist]
        add eax, r15d
        xor edx, edx
        div dword [rsp + frame.old_pri_cap]     // edx = old_slot
        movzx eax, word [rbx + Screen.pri_order + rdx * 2]
        mov ecx, dword [rsp + frame.old_cols]
        imul rax, rcx
        shl rax, 4
        add rax, qword [rbx + Screen.pri_cells] // rsi = old row ptr
        mov rsi, rax

        // dst = new_pri + k * new_cols * 16
        mov eax, r15d
        imul rax, r12
        shl rax, 4
        add rax, qword [rsp + frame.new_pri]
        mov rdi, rax
        mov r14, rax                            // save dst row start

        mov edx, dword [rsp + frame.copy_cols]
        shl rdx, 4
        call linux.mem_copy

        // Fill extended columns if new_cols > copy_cols
        mov esi, r12d
        sub esi, dword [rsp + frame.copy_cols]
        jz .hist_nx
        mov eax, dword [rsp + frame.copy_cols]
        shl rax, 4
        lea rdi, [r14 + rax]
        mov edx, abi.COLOR_DEFAULT
        mov ecx, abi.COLOR_DEFAULT
        call _fill_cells_bce
.hist_nx:
        add r15d, 1
        jmp .hist_lp

        // ---- Copy primary visible rows 0..copy_rows-1 into new_pri rows copy_hist.. ----
.pri_vis_start:
        xor r15d, r15d                  // y = 0
.pri_vis_lp:
        cmp r15d, dword [rsp + frame.copy_rows]
        jae .pri_blank_start
        // old_slot = (old_vis_base + y) % old_pri_cap
        mov eax, dword [rsp + frame.old_vis_base]
        add eax, r15d
        mov ecx, dword [rsp + frame.old_pri_cap]
        cmp eax, ecx
        jb .pv_slot_ok
        sub eax, ecx
.pv_slot_ok:
        movzx eax, word [rbx + Screen.pri_order + rax * 2]
        mov ecx, dword [rsp + frame.old_cols]
        imul rax, rcx
        shl rax, 4
        add rax, qword [rbx + Screen.pri_cells]
        mov rsi, rax

        // dst = new_pri + (copy_hist + y) * new_cols * 16
        mov eax, dword [rsp + frame.copy_hist]
        add eax, r15d
        imul rax, r12
        shl rax, 4
        add rax, qword [rsp + frame.new_pri]
        mov rdi, rax
        mov r14, rax

        mov edx, dword [rsp + frame.copy_cols]
        shl rdx, 4
        call linux.mem_copy

        mov esi, r12d
        sub esi, dword [rsp + frame.copy_cols]
        jz .pv_nx
        mov eax, dword [rsp + frame.copy_cols]
        shl rax, 4
        lea rdi, [r14 + rax]
        mov edx, abi.COLOR_DEFAULT
        mov ecx, abi.COLOR_DEFAULT
        call _fill_cells_bce
.pv_nx:
        add r15d, 1
        jmp .pri_vis_lp

        // ---- Fill new blank primary rows copy_rows..new_rows-1 ----
.pri_blank_start:
        cmp r15d, r13d
        jae .alt_copy_start
        mov eax, dword [rsp + frame.copy_hist]
        add eax, r15d
        imul rax, r12
        shl rax, 4
        add rax, qword [rsp + frame.new_pri]
        mov rdi, rax
        mov esi, r12d
        mov edx, abi.COLOR_DEFAULT
        mov ecx, abi.COLOR_DEFAULT
        call _fill_cells_bce
        add r15d, 1
        jmp .pri_blank_start

        // ---- Copy alt rows 0..copy_rows-1 ----
.alt_copy_start:
        xor r15d, r15d                  // y = 0
.alt_lp:
        cmp r15d, dword [rsp + frame.copy_rows]
        jae .alt_blank_start
        movzx eax, word [rbx + Screen.alt_order + r15 * 2]
        mov ecx, dword [rsp + frame.old_cols]
        imul rax, rcx
        shl rax, 4
        add rax, qword [rbx + Screen.alt_cells]
        mov rsi, rax

        mov eax, r15d
        imul rax, r12
        shl rax, 4
        add rax, qword [rsp + frame.new_alt]
        mov rdi, rax
        mov r14, rax

        mov edx, dword [rsp + frame.copy_cols]
        shl rdx, 4
        call linux.mem_copy

        mov esi, r12d
        sub esi, dword [rsp + frame.copy_cols]
        jz .alt_nx
        mov eax, dword [rsp + frame.copy_cols]
        shl rax, 4
        lea rdi, [r14 + rax]
        mov edx, abi.COLOR_DEFAULT
        mov ecx, abi.COLOR_DEFAULT
        call _fill_cells_bce
.alt_nx:
        add r15d, 1
        jmp .alt_lp

        // ---- Fill new blank alt rows copy_rows..new_rows-1 ----
.alt_blank_start:
        cmp r15d, r13d
        jae .commit
        mov eax, r15d
        imul rax, r12
        shl rax, 4
        add rax, qword [rsp + frame.new_alt]
        mov rdi, rax
        mov esi, r12d
        mov edx, abi.COLOR_DEFAULT
        mov ecx, abi.COLOR_DEFAULT
        call _fill_cells_bce
        add r15d, 1
        jmp .alt_blank_start

        // ---- Commit: unmap old buffers and swap in new state ----
.commit:
        mov rdi, qword [rbx + Screen.pri_cells]
        mov rsi, qword [rbx + Screen.pri_bytes]
        call linux.sys_munmap

        mov rdi, qword [rbx + Screen.alt_cells]
        mov rsi, qword [rbx + Screen.alt_bytes]
        call linux.sys_munmap

        mov rax, qword [rsp + frame.new_pri]
        mov qword [rbx + Screen.pri_cells], rax
        mov rax, qword [rsp + frame.new_pri_sz]
        mov qword [rbx + Screen.pri_bytes], rax
        mov rax, qword [rsp + frame.new_alt]
        mov qword [rbx + Screen.alt_cells], rax
        mov rax, qword [rsp + frame.new_alt_sz]
        mov qword [rbx + Screen.alt_bytes], rax

        mov dword [rbx + Screen.cols], r12d
        mov dword [rbx + Screen.rows], r13d
        mov eax, dword [rsp + frame.new_pri_cap]
        mov dword [rbx + Screen.pri_cap_rows], eax
        mov dword [rbx + Screen.scroll_top], 0
        lea ecx, [r13d - 1]
        mov dword [rbx + Screen.scroll_bot], ecx

        mov edx, dword [rsp + frame.copy_hist]
        mov dword [rbx + Screen.pri_vis_base], edx
        mov dword [rbx + Screen.hist_count], edx
        mov dword [rbx + Screen.scroll_offset], 0
        mov byte [rbx + Screen.wrap_pending], 0
        mov dword [rbx + Screen.full_dirty], 1

        // Reset identity order tables
        xor ecx, ecx
.rst_pri_ord:
        cmp ecx, eax
        jae .rst_alt_ord_start
        mov word [rbx + Screen.pri_order + rcx * 2], cx
        add ecx, 1
        jmp .rst_pri_ord

.rst_alt_ord_start:
        xor ecx, ecx
.rst_alt_ord:
        cmp ecx, r13d
        jae .clamp_cursors
        mov word [rbx + Screen.alt_order + rcx * 2], cx
        add ecx, 1
        jmp .rst_alt_ord

.clamp_cursors:
        lea eax, [r13d - 1]             // max_row
        lea ecx, [r12d - 1]             // max_col

        cmp dword [rbx + Screen.cur_row], eax
        jbe .cr1_ok
        mov dword [rbx + Screen.cur_row], eax
.cr1_ok:
        cmp dword [rbx + Screen.cur_col], ecx
        jbe .cc1_ok
        mov dword [rbx + Screen.cur_col], ecx
.cc1_ok:
        cmp dword [rbx + Screen.save_pri + SavedCursor.row], eax
        jbe .sr1_ok
        mov dword [rbx + Screen.save_pri + SavedCursor.row], eax
.sr1_ok:
        cmp dword [rbx + Screen.save_pri + SavedCursor.col], ecx
        jbe .sc1_ok
        mov dword [rbx + Screen.save_pri + SavedCursor.col], ecx
.sc1_ok:
        cmp dword [rbx + Screen.save_alt + SavedCursor.row], eax
        jbe .sr2_ok
        mov dword [rbx + Screen.save_alt + SavedCursor.row], eax
.sr2_ok:
        cmp dword [rbx + Screen.save_alt + SavedCursor.col], ecx
        jbe .sc2_ok
        mov dword [rbx + Screen.save_alt + SavedCursor.col], ecx
.sc2_ok:
        xor eax, eax
        jmp .done

.err_unmap_new_pri:
        mov r12, rax                    // preserve -errno
        mov rdi, qword [rsp + frame.new_pri]
        mov rsi, qword [rsp + frame.new_pri_sz]
        call linux.sys_munmap
        mov rax, r12
.err_ret:
.done:
    end
    ret

// ============================================================================
// 4. screen_reset(rdi=Screen*) — Full RIS reset
// ============================================================================
screen_reset:
    frame save rbx, align 16
        mov rbx, rdi

        mov dword [rbx + Screen.scroll_top], 0
        mov eax, dword [rbx + Screen.rows]
        sub eax, 1
        mov dword [rbx + Screen.scroll_bot], eax

        mov dword [rbx + Screen.pri_vis_base], 0
        mov dword [rbx + Screen.hist_count], 0
        mov dword [rbx + Screen.scroll_offset], 0

        mov dword [rbx + Screen.cur_row], 0
        mov dword [rbx + Screen.cur_col], 0
        mov dword [rbx + Screen.pen_fg], abi.COLOR_DEFAULT
        mov dword [rbx + Screen.pen_bg], abi.COLOR_DEFAULT
        mov word [rbx + Screen.pen_attrs], 0
        mov byte [rbx + Screen.wrap_pending], 0
        mov byte [rbx + Screen.cursor_style], abi.CURSOR_BLOCK
        mov byte [rbx + Screen.charset_g0], 0
        mov dword [rbx + Screen.modes], SCREEN_MODE_DECAWM | SCREEN_MODE_CURSOR_VISIBLE
        mov dword [rbx + Screen.full_dirty], 1

        // Reset saved cursors
        lea rdi, [rbx + Screen.save_pri]
        mov esi, SavedCursor.SIZE * 2
        call linux.mem_zero
        mov dword [rbx + Screen.save_pri + SavedCursor.fg], abi.COLOR_DEFAULT
        mov dword [rbx + Screen.save_pri + SavedCursor.bg], abi.COLOR_DEFAULT
        mov dword [rbx + Screen.save_alt + SavedCursor.fg], abi.COLOR_DEFAULT
        mov dword [rbx + Screen.save_alt + SavedCursor.bg], abi.COLOR_DEFAULT

        // Reset identity order tables
        mov edx, dword [rbx + Screen.pri_cap_rows]
        xor ecx, ecx
.pri_ord:
        cmp ecx, edx
        jae .alt_ord_start
        mov word [rbx + Screen.pri_order + rcx * 2], cx
        add ecx, 1
        jmp .pri_ord

.alt_ord_start:
        mov edx, dword [rbx + Screen.rows]
        xor ecx, ecx
.alt_ord:
        cmp ecx, edx
        jae .fill_screens
        mov word [rbx + Screen.alt_order + rcx * 2], cx
        add ecx, 1
        jmp .alt_ord

.fill_screens:
        mov esi, dword [rbx + Screen.rows]
        imul esi, dword [rbx + Screen.cols]
        mov rdi, qword [rbx + Screen.pri_cells]
        mov edx, abi.COLOR_DEFAULT
        mov ecx, abi.COLOR_DEFAULT
        call _fill_cells_bce

        mov esi, dword [rbx + Screen.rows]
        imul esi, dword [rbx + Screen.cols]
        mov rdi, qword [rbx + Screen.alt_cells]
        mov edx, abi.COLOR_DEFAULT
        mov ecx, abi.COLOR_DEFAULT
        call _fill_cells_bce
    end
    ret

// ============================================================================
// 5. screen_row_ptr(rdi=Screen*, esi=vis_row_u32) -> rax=Cell*
// ============================================================================
screen_row_ptr:
    mov eax, dword [rdi + Screen.rows]
    cmp esi, eax
    jb .row_ok
    lea esi, [eax - 1]
.row_ok:
    mov eax, dword [rdi + Screen.modes]
    test eax, SCREEN_MODE_ALT
    jnz .alt

    // Primary: slot = (pri_vis_base + pri_cap_rows - scroll_offset + vis_row) % pri_cap_rows
    mov ecx, dword [rdi + Screen.pri_cap_rows]
    mov eax, dword [rdi + Screen.pri_vis_base]
    add eax, ecx
    sub eax, dword [rdi + Screen.scroll_offset]
    add eax, esi
    xor edx, edx
    div ecx                             // edx = slot
    movzx eax, word [rdi + Screen.pri_order + rdx * 2]
    mov ecx, dword [rdi + Screen.cols]
    imul rax, rcx
    shl rax, 4
    add rax, qword [rdi + Screen.pri_cells]
    ret

.alt:
    movzx eax, word [rdi + Screen.alt_order + rsi * 2]
    mov ecx, dword [rdi + Screen.cols]
    imul rax, rcx
    shl rax, 4
    add rax, qword [rdi + Screen.alt_cells]
    ret

// ============================================================================
// 6. screen_put_char(rdi=Screen*, esi=cp_u32, edx=char_width_u32)
// ============================================================================
screen_put_char:
    frame save rbx, r12, r13, align 16
        test edx, edx
        jz .done
        mov rbx, rdi                    // Screen*
        mov r12d, esi                   // cp
        mov r13d, edx                   // char_width
        cmp r13d, 2
        jbe .w_ok
        mov r13d, 2
.w_ok:
        // Handle xenl pending wrap
        cmp byte [rbx + Screen.wrap_pending], 0
        je .check_wide
        mov byte [rbx + Screen.wrap_pending], 0
        test dword [rbx + Screen.modes], SCREEN_MODE_DECAWM
        jz .check_wide
        mov dword [rbx + Screen.cur_col], 0
        mov rdi, rbx
        call screen_newline

.check_wide:
        cmp r13d, 2
        jne .write_cell
        mov eax, dword [rbx + Screen.cols]
        cmp eax, 1
        ja .wide_check_last
        mov r13d, 1                     // 1-col screen cannot hold width-2 cell
        jmp .write_cell

.wide_check_last:
        sub eax, 1                      // cols - 1
        cmp dword [rbx + Screen.cur_col], eax
        jb .write_cell
        test dword [rbx + Screen.modes], SCREEN_MODE_DECAWM
        jz .write_cell
        // Wide char at last col with DECAWM: clear last cell to space, wrap to next line
        mov rdi, rbx
        mov esi, dword [rbx + Screen.cur_row]
        call _live_row_ptr
        mov ecx, dword [rbx + Screen.cur_col]
        shl rcx, 4
        lea rdi, [rax + rcx]
        mov esi, 1
        mov edx, dword [rbx + Screen.pen_fg]
        mov ecx, dword [rbx + Screen.pen_bg]
        call _fill_cells_bce
        mov eax, dword [rbx + Screen.cur_row]
        mov byte [rbx + Screen.dirty_rows + rax], 1
        mov dword [rbx + Screen.cur_col], 0
        mov rdi, rbx
        call screen_newline

.write_cell:
        mov rdi, rbx
        mov esi, dword [rbx + Screen.cur_row]
        call _live_row_ptr
        mov ecx, dword [rbx + Screen.cur_col]
        shl rcx, 4
        lea rdx, [rax + rcx]            // Cell* at (cur_row, cur_col)

        mov dword [rdx + abi.Cell.cp], r12d
        mov r8d, dword [rbx + Screen.pen_fg]
        mov r9d, dword [rbx + Screen.pen_bg]
        movzx r10d, word [rbx + Screen.pen_attrs]
        mov dword [rdx + abi.Cell.fg], r8d
        mov dword [rdx + abi.Cell.bg], r9d
        mov word [rdx + abi.Cell.attrs], r10w
        mov byte [rdx + abi.Cell.width], r13b
        mov byte [rdx + abi.Cell._pad], 0

        // Continuation cell for wide chars
        cmp r13d, 2
        jne .mark_dirty
        mov eax, dword [rbx + Screen.cur_col]
        add eax, 1
        cmp eax, dword [rbx + Screen.cols]
        jae .mark_dirty
        add rdx, abi.Cell.SIZE
        mov dword [rdx + abi.Cell.cp], 0
        mov dword [rdx + abi.Cell.fg], r8d
        mov dword [rdx + abi.Cell.bg], r9d
        mov word [rdx + abi.Cell.attrs], r10w
        mov byte [rdx + abi.Cell.width], 0
        mov byte [rdx + abi.Cell._pad], 0

.mark_dirty:
        mov eax, dword [rbx + Screen.cur_row]
        mov byte [rbx + Screen.dirty_rows + rax], 1

        // Advance cursor column
        mov eax, dword [rbx + Screen.cur_col]
        add eax, r13d
        mov ecx, dword [rbx + Screen.cols]
        cmp eax, ecx
        jb .col_store
        sub ecx, 1
        mov dword [rbx + Screen.cur_col], ecx
        test dword [rbx + Screen.modes], SCREEN_MODE_DECAWM
        jz .done
        mov byte [rbx + Screen.wrap_pending], 1
        jmp .done

.col_store:
        mov dword [rbx + Screen.cur_col], eax
.done:
    end
    ret

// ============================================================================
// 7. screen_newline(rdi=Screen*)
// ============================================================================
screen_newline:
    frame align 16
        mov byte [rdi + Screen.wrap_pending], 0
        mov eax, dword [rdi + Screen.cur_row]
        cmp eax, dword [rdi + Screen.scroll_bot]
        je .do_scroll
        add eax, 1
        cmp eax, dword [rdi + Screen.rows]
        jae .done
        mov dword [rdi + Screen.cur_row], eax
        jmp .done
.do_scroll:
        mov esi, 1
        call screen_scroll_up
.done:
    end
    ret

// ============================================================================
// 8. screen_reverse_index(rdi=Screen*)
// ============================================================================
screen_reverse_index:
    frame align 16
        mov byte [rdi + Screen.wrap_pending], 0
        mov eax, dword [rdi + Screen.cur_row]
        cmp eax, dword [rdi + Screen.scroll_top]
        je .do_scroll
        test eax, eax
        jz .done
        sub eax, 1
        mov dword [rdi + Screen.cur_row], eax
        jmp .done
.do_scroll:
        mov esi, 1
        call screen_scroll_down
.done:
    end
    ret

// ============================================================================
// 9. screen_scroll_up(rdi=Screen*, esi=n_u32)
// ============================================================================
screen_scroll_up:
    frame save rbx, r12, align 16
        test esi, esi
        jz .done
        mov rbx, rdi                    // Screen*
        mov r12d, esi                   // n

        // Clamp n to scroll_bot - scroll_top + 1
        mov eax, dword [rbx + Screen.scroll_bot]
        sub eax, dword [rbx + Screen.scroll_top]
        add eax, 1
        cmp r12d, eax
        jbe .n_ok
        mov r12d, eax
.n_ok:
        // Fast primary full-screen path?
        test dword [rbx + Screen.modes], SCREEN_MODE_ALT
        jnz .region_path
        cmp dword [rbx + Screen.scroll_top], 0
        jne .region_path
        mov eax, dword [rbx + Screen.rows]
        sub eax, 1
        cmp dword [rbx + Screen.scroll_bot], eax
        jne .region_path

        // Fast O(1) per line primary ring-buffer advance
.fast_lp:
        mov eax, dword [rbx + Screen.pri_vis_base]
        add eax, 1
        cmp eax, dword [rbx + Screen.pri_cap_rows]
        jb .base_ok
        xor eax, eax
.base_ok:
        mov dword [rbx + Screen.pri_vis_base], eax

        mov eax, dword [rbx + Screen.hist_count]
        cmp eax, abi.HISTORY_LINES
        jae .hist_maxed
        add eax, 1
        mov dword [rbx + Screen.hist_count], eax
.hist_maxed:
        // Clear newly exposed bottom row (rows - 1) with BCE
        mov rdi, rbx
        mov esi, dword [rbx + Screen.rows]
        sub esi, 1
        call _live_row_ptr
        mov rdi, rax
        mov esi, dword [rbx + Screen.cols]
        mov edx, dword [rbx + Screen.pen_fg]
        mov ecx, dword [rbx + Screen.pen_bg]
        call _fill_cells_bce

        sub r12d, 1
        jnz .fast_lp

        // Mark all rows dirty + full_dirty
        mov dword [rbx + Screen.full_dirty], 1
        mov ecx, dword [rbx + Screen.rows]
        xor eax, eax
.fast_dirty:
        cmp eax, ecx
        jae .done
        mov byte [rbx + Screen.dirty_rows + rax], 1
        add eax, 1
        jmp .fast_dirty

.region_path:
        mov rdi, rbx
        mov esi, dword [rbx + Screen.scroll_top]
        mov edx, dword [rbx + Screen.scroll_bot]
        mov ecx, r12d
        call _rotate_region_up
        cmp dword [rbx + Screen.scroll_top], 0
        jne .done
        mov eax, dword [rbx + Screen.rows]
        sub eax, 1
        cmp dword [rbx + Screen.scroll_bot], eax
        jne .done
        mov dword [rbx + Screen.full_dirty], 1
.done:
    end
    ret

// ============================================================================
// 10. screen_scroll_down(rdi=Screen*, esi=n_u32)
// ============================================================================
screen_scroll_down:
    frame save rbx, align 16
        test esi, esi
        jz .done
        mov rbx, rdi

        mov eax, dword [rbx + Screen.scroll_bot]
        sub eax, dword [rbx + Screen.scroll_top]
        add eax, 1
        cmp esi, eax
        jbe .n_ok
        mov esi, eax
.n_ok:
        mov ecx, esi
        mov rdi, rbx
        mov esi, dword [rbx + Screen.scroll_top]
        mov edx, dword [rbx + Screen.scroll_bot]
        call _rotate_region_down

        cmp dword [rbx + Screen.scroll_top], 0
        jne .done
        mov eax, dword [rbx + Screen.rows]
        sub eax, 1
        cmp dword [rbx + Screen.scroll_bot], eax
        jne .done
        mov dword [rbx + Screen.full_dirty], 1
.done:
    end
    ret

// ============================================================================
// 11. screen_erase_display(rdi=Screen*, esi=mode_u32)
//     0 = cursor..end, 1 = start..cursor, 2 = all visible, 3 = all + scrollback
// ============================================================================
screen_erase_display:
    frame save rbx, r12, r13, align 16
        mov rbx, rdi
        mov byte [rbx + Screen.wrap_pending], 0

        cmp esi, 0
        je .mode0
        cmp esi, 1
        je .mode1
        cmp esi, 2
        je .mode2
        cmp esi, 3
        je .mode3
        jmp .done

.mode0:
        // Cursor to end of current line
        mov r12d, dword [rbx + Screen.cur_row]
        mov rdi, rbx
        mov esi, r12d
        call _live_row_ptr
        mov ecx, dword [rbx + Screen.cur_col]
        mov esi, dword [rbx + Screen.cols]
        sub esi, ecx
        shl rcx, 4
        lea rdi, [rax + rcx]
        mov edx, dword [rbx + Screen.pen_fg]
        mov ecx, dword [rbx + Screen.pen_bg]
        call _fill_cells_bce
        mov byte [rbx + Screen.dirty_rows + r12], 1

        // All rows below cur_row
        add r12d, 1
        mov r13d, dword [rbx + Screen.rows]
.m0_lp:
        cmp r12d, r13d
        jae .done
        mov rdi, rbx
        mov esi, r12d
        call _live_row_ptr
        mov rdi, rax
        mov esi, dword [rbx + Screen.cols]
        mov edx, dword [rbx + Screen.pen_fg]
        mov ecx, dword [rbx + Screen.pen_bg]
        call _fill_cells_bce
        mov byte [rbx + Screen.dirty_rows + r12], 1
        add r12d, 1
        jmp .m0_lp

.mode1:
        // All rows above cur_row
        xor r12d, r12d
        mov r13d, dword [rbx + Screen.cur_row]
.m1_lp:
        cmp r12d, r13d
        jae .m1_cur
        mov rdi, rbx
        mov esi, r12d
        call _live_row_ptr
        mov rdi, rax
        mov esi, dword [rbx + Screen.cols]
        mov edx, dword [rbx + Screen.pen_fg]
        mov ecx, dword [rbx + Screen.pen_bg]
        call _fill_cells_bce
        mov byte [rbx + Screen.dirty_rows + r12], 1
        add r12d, 1
        jmp .m1_lp
.m1_cur:
        mov rdi, rbx
        mov esi, r13d
        call _live_row_ptr
        mov rdi, rax
        mov esi, dword [rbx + Screen.cur_col]
        add esi, 1
        mov edx, dword [rbx + Screen.pen_fg]
        mov ecx, dword [rbx + Screen.pen_bg]
        call _fill_cells_bce
        mov byte [rbx + Screen.dirty_rows + r13], 1
        jmp .done

.mode3:
        mov dword [rbx + Screen.hist_count], 0
        mov dword [rbx + Screen.scroll_offset], 0
.mode2:
        xor r12d, r12d
        mov r13d, dword [rbx + Screen.rows]
.m2_lp:
        cmp r12d, r13d
        jae .m2_done
        mov rdi, rbx
        mov esi, r12d
        call _live_row_ptr
        mov rdi, rax
        mov esi, dword [rbx + Screen.cols]
        mov edx, dword [rbx + Screen.pen_fg]
        mov ecx, dword [rbx + Screen.pen_bg]
        call _fill_cells_bce
        mov byte [rbx + Screen.dirty_rows + r12], 1
        add r12d, 1
        jmp .m2_lp
.m2_done:
        mov dword [rbx + Screen.full_dirty], 1
.done:
    end
    ret

// ============================================================================
// 12. screen_erase_line(rdi=Screen*, esi=mode_u32)
//     0 = cursor..eol, 1 = bol..cursor, 2 = whole line
// ============================================================================
screen_erase_line:
    frame save rbx, align 16
        mov rbx, rdi
        mov byte [rbx + Screen.wrap_pending], 0

        cmp esi, 0
        je .mode0
        cmp esi, 1
        je .mode1
        cmp esi, 2
        je .mode2
        jmp .done

.mode0:
        mov rdi, rbx
        mov esi, dword [rbx + Screen.cur_row]
        call _live_row_ptr
        mov ecx, dword [rbx + Screen.cur_col]
        mov esi, dword [rbx + Screen.cols]
        sub esi, ecx
        shl rcx, 4
        lea rdi, [rax + rcx]
        jmp .do_fill

.mode1:
        mov rdi, rbx
        mov esi, dword [rbx + Screen.cur_row]
        call _live_row_ptr
        mov rdi, rax
        mov esi, dword [rbx + Screen.cur_col]
        add esi, 1
        jmp .do_fill

.mode2:
        mov rdi, rbx
        mov esi, dword [rbx + Screen.cur_row]
        call _live_row_ptr
        mov rdi, rax
        mov esi, dword [rbx + Screen.cols]

.do_fill:
        mov edx, dword [rbx + Screen.pen_fg]
        mov ecx, dword [rbx + Screen.pen_bg]
        call _fill_cells_bce
        mov eax, dword [rbx + Screen.cur_row]
        mov byte [rbx + Screen.dirty_rows + rax], 1
.done:
    end
    ret

// ============================================================================
// 13. screen_erase_chars(rdi=Screen*, esi=n_u32) — ECH CSI Ps X
// ============================================================================
screen_erase_chars:
    frame save rbx, align 16
        mov rbx, rdi
        mov byte [rbx + Screen.wrap_pending], 0
        test esi, esi
        jz .done
        mov eax, dword [rbx + Screen.cols]
        sub eax, dword [rbx + Screen.cur_col]
        cmp esi, eax
        jbe .cnt_ok
        mov esi, eax
.cnt_ok:
        mov r8d, esi                    // save count
        mov rdi, rbx
        mov esi, dword [rbx + Screen.cur_row]
        call _live_row_ptr
        mov ecx, dword [rbx + Screen.cur_col]
        shl rcx, 4
        lea rdi, [rax + rcx]
        mov esi, r8d
        mov edx, dword [rbx + Screen.pen_fg]
        mov ecx, dword [rbx + Screen.pen_bg]
        call _fill_cells_bce
        mov eax, dword [rbx + Screen.cur_row]
        mov byte [rbx + Screen.dirty_rows + rax], 1
.done:
    end
    ret

// ============================================================================
// 14a. screen_insert_chars(rdi=Screen*, esi=n_u32) — ICH CSI Ps @
// ============================================================================
screen_insert_chars:
    frame save rbx, r12, align 16
        mov rbx, rdi
        mov byte [rbx + Screen.wrap_pending], 0
        test esi, esi
        jz .done
        mov eax, dword [rbx + Screen.cols]
        sub eax, dword [rbx + Screen.cur_col]   // rem = cols - cur_col
        cmp esi, eax
        jbe .n_ok
        mov esi, eax
.n_ok:
        mov r12d, esi                   // n
        mov rdi, rbx
        mov esi, dword [rbx + Screen.cur_row]
        call _live_row_ptr              // rax = row_ptr

        // move_cnt = cols - cur_col - n
        mov ecx, dword [rbx + Screen.cols]
        sub ecx, dword [rbx + Screen.cur_col]
        sub ecx, r12d
        jz .fill_vacated

        // Copy backwards: i = move_cnt - 1 down to 0
        // src = row_ptr + (cur_col + i) * 16
        // dst = row_ptr + (cur_col + n + i) * 16
        mov r8d, dword [rbx + Screen.cur_col]
        add r8d, ecx
        sub r8d, 1                      // src_idx = cur_col + move_cnt - 1
        mov r9d, r8d
        add r9d, r12d                   // dst_idx = src_idx + n
        shl r8, 4
        shl r9, 4
        add r8, rax
        add r9, rax
.shift_r:
        mov r10, qword [r8]
        mov r11, qword [r8 + 8]
        mov qword [r9], r10
        mov qword [r9 + 8], r11
        sub r8, abi.Cell.SIZE
        sub r9, abi.Cell.SIZE
        sub ecx, 1
        jnz .shift_r

.fill_vacated:
        mov ecx, dword [rbx + Screen.cur_col]
        shl rcx, 4
        lea rdi, [rax + rcx]
        mov esi, r12d
        mov edx, dword [rbx + Screen.pen_fg]
        mov ecx, dword [rbx + Screen.pen_bg]
        call _fill_cells_bce
        mov eax, dword [rbx + Screen.cur_row]
        mov byte [rbx + Screen.dirty_rows + rax], 1
.done:
    end
    ret

// ============================================================================
// 14b. screen_delete_chars(rdi=Screen*, esi=n_u32) — DCH CSI Ps P
// ============================================================================
screen_delete_chars:
    frame save rbx, r12, align 16
        mov rbx, rdi
        mov byte [rbx + Screen.wrap_pending], 0
        test esi, esi
        jz .done
        mov eax, dword [rbx + Screen.cols]
        sub eax, dword [rbx + Screen.cur_col]   // rem = cols - cur_col
        cmp esi, eax
        jbe .n_ok
        mov esi, eax
.n_ok:
        mov r12d, esi                   // n
        mov rdi, rbx
        mov esi, dword [rbx + Screen.cur_row]
        call _live_row_ptr              // rax = row_ptr

        // move_cnt = cols - cur_col - n
        mov ecx, dword [rbx + Screen.cols]
        sub ecx, dword [rbx + Screen.cur_col]
        sub ecx, r12d
        jz .fill_vacated

        // Copy forwards: dst = cur_col + i, src = cur_col + n + i
        mov r9d, dword [rbx + Screen.cur_col]
        mov r8d, r9d
        add r8d, r12d
        shl r8, 4
        shl r9, 4
        add r8, rax
        add r9, rax
.shift_l:
        mov r10, qword [r8]
        mov r11, qword [r8 + 8]
        mov qword [r9], r10
        mov qword [r9 + 8], r11
        add r8, abi.Cell.SIZE
        add r9, abi.Cell.SIZE
        sub ecx, 1
        jnz .shift_l

.fill_vacated:
        mov ecx, dword [rbx + Screen.cols]
        sub ecx, r12d
        shl rcx, 4
        lea rdi, [rax + rcx]
        mov esi, r12d
        mov edx, dword [rbx + Screen.pen_fg]
        mov ecx, dword [rbx + Screen.pen_bg]
        call _fill_cells_bce
        mov eax, dword [rbx + Screen.cur_row]
        mov byte [rbx + Screen.dirty_rows + rax], 1
.done:
    end
    ret

// ============================================================================
// 15a. screen_insert_lines(rdi=Screen*, esi=n_u32) — IL CSI Ps L
// ============================================================================
screen_insert_lines:
    frame align 16
        mov byte [rdi + Screen.wrap_pending], 0
        test esi, esi
        jz .done
        mov eax, dword [rdi + Screen.cur_row]
        cmp eax, dword [rdi + Screen.scroll_top]
        jb .done
        mov edx, dword [rdi + Screen.scroll_bot]
        cmp eax, edx
        ja .done

        // Clamp n to scroll_bot - cur_row + 1
        mov ecx, edx
        sub ecx, eax
        add ecx, 1
        cmp esi, ecx
        jbe .n_ok
        mov esi, ecx
.n_ok:
        mov ecx, esi
        mov esi, eax                    // top = cur_row, edx = scroll_bot
        call _rotate_region_down
.done:
    end
    ret

// ============================================================================
// 15b. screen_delete_lines(rdi=Screen*, esi=n_u32) — DL CSI Ps M
// ============================================================================
screen_delete_lines:
    frame align 16
        mov byte [rdi + Screen.wrap_pending], 0
        test esi, esi
        jz .done
        mov eax, dword [rdi + Screen.cur_row]
        cmp eax, dword [rdi + Screen.scroll_top]
        jb .done
        mov edx, dword [rdi + Screen.scroll_bot]
        cmp eax, edx
        ja .done

        // Clamp n to scroll_bot - cur_row + 1
        mov ecx, edx
        sub ecx, eax
        add ecx, 1
        cmp esi, ecx
        jbe .n_ok
        mov esi, ecx
.n_ok:
        mov ecx, esi
        mov esi, eax                    // top = cur_row, edx = scroll_bot
        call _rotate_region_up
.done:
    end
    ret

// ============================================================================
// 16. screen_set_cursor(rdi=Screen*, esi=row_i32, edx=col_i32)
// ============================================================================
screen_set_cursor:
    mov byte [rdi + Screen.wrap_pending], 0

    // Clamp col (edx) to [0, cols - 1]
    test edx, edx
    jns .col_ge0
    xor edx, edx
.col_ge0:
    mov eax, dword [rdi + Screen.cols]
    sub eax, 1
    cmp edx, eax
    jbe .col_ok
    mov edx, eax
.col_ok:
    mov dword [rdi + Screen.cur_col], edx

    // Handle DECOM origin mode vs absolute row
    test dword [rdi + Screen.modes], SCREEN_MODE_DECOM
    jnz .decom

    test esi, esi
    jns .row_ge0
    xor esi, esi
.row_ge0:
    mov eax, dword [rdi + Screen.rows]
    sub eax, 1
    cmp esi, eax
    jbe .row_store
    mov esi, eax
.row_store:
    mov dword [rdi + Screen.cur_row], esi
    ret

.decom:
    mov eax, dword [rdi + Screen.scroll_top]
    mov ecx, dword [rdi + Screen.scroll_bot]
    test esi, esi
    jns .decom_ge0
    xor esi, esi
.decom_ge0:
    add esi, eax
    cmp esi, ecx
    jbe .row_store
    mov esi, ecx
    jmp .row_store

// ============================================================================
// 17. screen_set_margins(rdi=Screen*, esi=top_u32, edx=bot_u32)
// ============================================================================
screen_set_margins:
    cmp esi, edx
    jae .done
    cmp edx, dword [rdi + Screen.rows]
    jae .done
    mov dword [rdi + Screen.scroll_top], esi
    mov dword [rdi + Screen.scroll_bot], edx
    mov byte [rdi + Screen.wrap_pending], 0
    mov dword [rdi + Screen.cur_col], 0
    xor eax, eax
    test dword [rdi + Screen.modes], SCREEN_MODE_DECOM
    jz .home_row
    mov eax, esi
.home_row:
    mov dword [rdi + Screen.cur_row], eax
.done:
    ret

// ============================================================================
// 18a. screen_save_cursor(rdi=Screen*) — DECSC
// ============================================================================
screen_save_cursor:
    lea rsi, [rdi + Screen.save_pri]
    test dword [rdi + Screen.modes], SCREEN_MODE_ALT
    jz .do_save
    lea rsi, [rdi + Screen.save_alt]
.do_save:
    mov eax, dword [rdi + Screen.cur_row]
    mov dword [rsi + SavedCursor.row], eax
    mov eax, dword [rdi + Screen.cur_col]
    mov dword [rsi + SavedCursor.col], eax
    mov eax, dword [rdi + Screen.pen_fg]
    mov dword [rsi + SavedCursor.fg], eax
    mov eax, dword [rdi + Screen.pen_bg]
    mov dword [rsi + SavedCursor.bg], eax
    mov ax, word [rdi + Screen.pen_attrs]
    mov word [rsi + SavedCursor.attrs], ax
    mov al, byte [rdi + Screen.wrap_pending]
    mov byte [rsi + SavedCursor.wrap_pending], al
    xor eax, eax
    test dword [rdi + Screen.modes], SCREEN_MODE_DECOM
    setnz al
    mov byte [rsi + SavedCursor.decom], al
    mov al, byte [rdi + Screen.charset_g0]
    mov byte [rsi + SavedCursor.charset_g0], al
    ret

// ============================================================================
// 18b. screen_restore_cursor(rdi=Screen*) — DECRC
// ============================================================================
screen_restore_cursor:
    lea rsi, [rdi + Screen.save_pri]
    test dword [rdi + Screen.modes], SCREEN_MODE_ALT
    jz .do_restore
    lea rsi, [rdi + Screen.save_alt]
.do_restore:
    mov eax, dword [rsi + SavedCursor.row]
    mov ecx, dword [rdi + Screen.rows]
    sub ecx, 1
    cmp eax, ecx
    jbe .r_ok
    mov eax, ecx
.r_ok:
    mov dword [rdi + Screen.cur_row], eax

    mov eax, dword [rsi + SavedCursor.col]
    mov ecx, dword [rdi + Screen.cols]
    sub ecx, 1
    cmp eax, ecx
    jbe .c_ok
    mov eax, ecx
.c_ok:
    mov dword [rdi + Screen.cur_col], eax

    mov eax, dword [rsi + SavedCursor.fg]
    mov dword [rdi + Screen.pen_fg], eax
    mov eax, dword [rsi + SavedCursor.bg]
    mov dword [rdi + Screen.pen_bg], eax
    mov ax, word [rsi + SavedCursor.attrs]
    mov word [rdi + Screen.pen_attrs], ax
    mov al, byte [rsi + SavedCursor.wrap_pending]
    mov byte [rdi + Screen.wrap_pending], al
    mov al, byte [rsi + SavedCursor.charset_g0]
    mov byte [rdi + Screen.charset_g0], al

    and dword [rdi + Screen.modes], ~SCREEN_MODE_DECOM
    cmp byte [rsi + SavedCursor.decom], 0
    je .done
    or dword [rdi + Screen.modes], SCREEN_MODE_DECOM
.done:
    ret

// ============================================================================
// 19a. screen_enter_alt(rdi=Screen*) — ?1049h
// ============================================================================
screen_enter_alt:
    frame save rbx, align 16
        mov rbx, rdi
        test dword [rbx + Screen.modes], SCREEN_MODE_ALT
        jnz .done

        // Save primary cursor into save_pri before flipping MODE_ALT
        call screen_save_cursor

        or dword [rbx + Screen.modes], SCREEN_MODE_ALT
        mov dword [rbx + Screen.scroll_top], 0
        mov eax, dword [rbx + Screen.rows]
        sub eax, 1
        mov dword [rbx + Screen.scroll_bot], eax
        mov dword [rbx + Screen.cur_row], 0
        mov dword [rbx + Screen.cur_col], 0
        mov byte [rbx + Screen.wrap_pending], 0

        // Reset alt_order to identity
        mov edx, dword [rbx + Screen.rows]
        xor ecx, ecx
.ord_lp:
        cmp ecx, edx
        jae .clr_alt
        mov word [rbx + Screen.alt_order + rcx * 2], cx
        add ecx, 1
        jmp .ord_lp

.clr_alt:
        mov esi, dword [rbx + Screen.rows]
        imul esi, dword [rbx + Screen.cols]
        mov rdi, qword [rbx + Screen.alt_cells]
        mov edx, abi.COLOR_DEFAULT
        mov ecx, abi.COLOR_DEFAULT
        call _fill_cells_bce

        mov dword [rbx + Screen.full_dirty], 1
.done:
    end
    ret

// ============================================================================
// 19b. screen_leave_alt(rdi=Screen*) — ?1049l
// ============================================================================
screen_leave_alt:
    frame save rbx, align 16
        mov rbx, rdi
        test dword [rbx + Screen.modes], SCREEN_MODE_ALT
        jz .done

        and dword [rbx + Screen.modes], ~SCREEN_MODE_ALT
        mov dword [rbx + Screen.scroll_top], 0
        mov eax, dword [rbx + Screen.rows]
        sub eax, 1
        mov dword [rbx + Screen.scroll_bot], eax

        // Restore primary cursor from save_pri
        mov rdi, rbx
        call screen_restore_cursor

        mov dword [rbx + Screen.full_dirty], 1
.done:
    end
    ret

// ============================================================================
// 20. screen_scroll_view(rdi=Screen*, esi=delta_i32)
//     positive = scroll UP into history, negative = scroll DOWN toward live
// ============================================================================
screen_scroll_view:
    test dword [rdi + Screen.modes], SCREEN_MODE_ALT
    jnz .done
    mov eax, dword [rdi + Screen.scroll_offset]
    mov ecx, eax
    add eax, esi                        // signed 32-bit addition
    test eax, eax
    jns .ge0
    xor eax, eax
.ge0:
    cmp eax, dword [rdi + Screen.hist_count]
    jbe .le_hist
    mov eax, dword [rdi + Screen.hist_count]
.le_hist:
    cmp eax, ecx
    je .done
    mov dword [rdi + Screen.scroll_offset], eax
    mov dword [rdi + Screen.full_dirty], 1
.done:
    ret

// ============================================================================
// 21. screen_set_title(rdi=Screen*, rsi=buf, edx=len)
//     Copies sanitized title (strips < 0x20 and 0x7F) up to TITLE_CAP - 1 + NUL
// ============================================================================
screen_set_title:
    xor ecx, ecx                        // written = 0
    xor r8d, r8d                        // read_idx = 0
    lea r9, [rdi + Screen.title]
.lp:
    cmp r8d, edx
    jae .finish
    cmp ecx, abi.TITLE_CAP - 1
    jae .finish
    movzx eax, byte [rsi + r8]
    add r8d, 1
    cmp al, 0x20
    jb .lp
    cmp al, 0x7F
    je .lp
    mov byte [r9 + rcx], al
    add ecx, 1
    jmp .lp
.finish:
    mov byte [r9 + rcx], 0
    mov dword [rdi + Screen.title_len], ecx
    mov dword [rdi + Screen.title_dirty], 1
    ret

// ============================================================================
// 22. screen_push_reply(rdi=Screen*, rsi=buf, edx=len)
// ============================================================================
screen_push_reply:
    test edx, edx
    jz .done
    mov eax, dword [rdi + Screen.reply_len]
    cmp eax, 64
    jae .done
    mov ecx, 64
    sub ecx, eax                        // avail
    cmp edx, ecx
    jbe .len_ok
    mov edx, ecx
.len_ok:
    lea r8, [rdi + Screen.reply_buf]
    add r8, rax
    xor ecx, ecx
.cp:
    cmp ecx, edx
    jae .finish
    mov al, byte [rsi + rcx]
    mov byte [r8 + rcx], al
    add ecx, 1
    jmp .cp
.finish:
    add dword [rdi + Screen.reply_len], edx
.done:
    ret

// ============================================================================
// 23. screen_clear_dirty(rdi=Screen*)
// ============================================================================
screen_clear_dirty:
    mov dword [rdi + Screen.full_dirty], 0
    mov ecx, dword [rdi + Screen.rows]
    lea rdi, [rdi + Screen.dirty_rows]
    xor eax, eax
    rep stosb
    ret

end
