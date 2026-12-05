// src/screen.asm — Layer 2: Terminal Screen Grid, Ring Scrollback, DECSTBM Margins & Alt Screen
// Dependencies: Layer 0 (abi.asm), Layer 1 (linux.asm)
// Targets: aapcs64 (AArch64 Linux) & sysv_x64 (x86-64 Linux).
// All 31 routines have machine-checkable portable contracts.

if_arch x86
    bits 64
end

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
    prog_status:   u32                  // +156 abi.PROG_STATUS_* (Rex OSC 7501)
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
// Machine-Checkable Contracts (31 routines)
// ============================================================================

contract _fill_cells_bce
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3
    outputs   none
    clobbers  abi.arg0, abi.arg1, abi.t0, abi.t1, flags
    stack_max 0
    stack_net 0
end

contract _live_row_ptr
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.arg2, abi.arg3, abi.t0, flags
    stack_max 0
    stack_net 0
end

contract _rotate_region_up
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3
    outputs   none
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.ret0, abi.t0, abi.t1, flags
    stack_max 640
    stack_net 0
end

contract _rotate_region_down
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3
    outputs   none
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.ret0, abi.t0, abi.t1, flags
    stack_max 640
    stack_net 0
end

contract screen_init
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 96
    stack_net 0
end

contract screen_destroy
    inputs    abi.arg0
    outputs   none
    clobbers  abi.arg0, abi.arg1, abi.ret0, abi.t0, abi.syscall_clobbers, flags
    stack_max 32
    stack_net 0
end

contract screen_resize
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 192
    stack_net 0
end

contract screen_reset
    inputs    abi.arg0
    outputs   none
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.t0, abi.t1, flags
    stack_max 32
    stack_net 0
end

contract screen_row_ptr
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.arg1, abi.arg2, abi.arg3, abi.t0, flags
    stack_max 0
    stack_net 0
end

contract screen_put_char
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   none
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.ret0, abi.t0, abi.t1, flags
    stack_max 768
    stack_net 0
end

contract screen_newline
    inputs    abi.arg0
    outputs   none
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.ret0, abi.t0, abi.t1, flags
    stack_max 704
    stack_net 0
end

contract screen_reverse_index
    inputs    abi.arg0
    outputs   none
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.ret0, abi.t0, abi.t1, flags
    stack_max 704
    stack_net 0
end

contract screen_scroll_up
    inputs    abi.arg0, abi.arg1
    outputs   none
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.ret0, abi.t0, abi.t1, flags
    stack_max 672
    stack_net 0
end

contract screen_scroll_down
    inputs    abi.arg0, abi.arg1
    outputs   none
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.ret0, abi.t0, abi.t1, flags
    stack_max 672
    stack_net 0
end

contract screen_erase_display
    inputs    abi.arg0, abi.arg1
    outputs   none
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.ret0, abi.t0, abi.t1, flags
    stack_max 64
    stack_net 0
end

contract screen_erase_line
    inputs    abi.arg0, abi.arg1
    outputs   none
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.ret0, abi.t0, abi.t1, flags
    stack_max 48
    stack_net 0
end

contract screen_erase_chars
    inputs    abi.arg0, abi.arg1
    outputs   none
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.ret0, abi.t0, abi.t1, flags
    stack_max 48
    stack_net 0
end

contract screen_insert_chars
    inputs    abi.arg0, abi.arg1
    outputs   none
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.ret0, abi.t0, abi.t1, flags
    stack_max 64
    stack_net 0
end

contract screen_delete_chars
    inputs    abi.arg0, abi.arg1
    outputs   none
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.ret0, abi.t0, abi.t1, flags
    stack_max 64
    stack_net 0
end

contract screen_insert_lines
    inputs    abi.arg0, abi.arg1
    outputs   none
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.ret0, abi.t0, abi.t1, flags
    stack_max 672
    stack_net 0
end

contract screen_delete_lines
    inputs    abi.arg0, abi.arg1
    outputs   none
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.ret0, abi.t0, abi.t1, flags
    stack_max 672
    stack_net 0
end

contract screen_set_cursor
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   none
    clobbers  abi.arg1, abi.arg2, abi.arg3, abi.t0, flags
    stack_max 0
    stack_net 0
end

contract screen_set_margins
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   none
    clobbers  abi.arg3, abi.t0, flags
    stack_max 0
    stack_net 0
end

contract screen_save_cursor
    inputs    abi.arg0
    outputs   none
    clobbers  abi.arg1, abi.arg2, flags
    stack_max 0
    stack_net 0
end

contract screen_restore_cursor
    inputs    abi.arg0
    outputs   none
    clobbers  abi.arg1, abi.arg2, abi.arg3, flags
    stack_max 0
    stack_net 0
end

contract screen_enter_alt
    inputs    abi.arg0
    outputs   none
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.t0, abi.t1, flags
    stack_max 48
    stack_net 0
end

contract screen_leave_alt
    inputs    abi.arg0
    outputs   none
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.t0, flags
    stack_max 32
    stack_net 0
end

contract screen_scroll_view
    inputs    abi.arg0, abi.arg1
    outputs   none
    clobbers  abi.arg2, abi.arg3, abi.t0, flags
    stack_max 0
    stack_net 0
end

contract screen_set_title
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   none
    clobbers  abi.arg3, abi.arg4, abi.arg5, abi.t0, flags
    stack_max 0
    stack_net 0
end

contract screen_push_reply
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   none
    clobbers  abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, flags
    stack_max 0
    stack_net 0
end

contract screen_clear_dirty
    inputs    abi.arg0
    outputs   none
    clobbers  abi.arg1, abi.arg2, abi.arg3, abi.t0, flags
    stack_max 0
    stack_net 0
end

// ============================================================================
// Implementation
// ============================================================================

region text, align=16

// _fill_cells_bce(arg0=Cell* dst, arg1=count_u32, arg2=fg_u32, arg3=bg_u32)
// Fills `count` cells with space (' '), fg=arg2, bg=arg3, attrs=0, width=1.
_fill_cells_bce:
    do
        let dst @ abi.arg0, cnt @ abi.arg1, fg @ abi.arg2, bg @ abi.arg3
        let sp_ch @ abi.t0, attr_w @ abi.t1
        if cnt:32 == 0 then
            ret
        end
        sp_ch:32 = ' '
        movi @attr_w, 0x00010000        // attrs=0, width=1, _pad=0
        while cnt:32 ~= 0 do
            mem32[dst + abi.Cell.cp] = sp_ch
            mem32[dst + abi.Cell.fg] = fg
            mem32[dst + abi.Cell.bg] = bg
            mem32[dst + abi.Cell.attrs] = attr_w
            dst += abi.Cell.SIZE
            cnt:32 -= 1
        end
        ret
    end

// _live_row_ptr(arg0=Screen*, arg1=vis_row_u32) -> ret0=Cell*
// Returns pointer to cell 0 of live visible row `vis_row` (ignoring scroll_offset).
_live_row_ptr:
    do
        let scr @ abi.arg0, vis_row @ abi.arg1
        let idx @ abi.arg2, cap @ abi.arg3, ptr @ abi.t0
        let res @ abi.ret0
        idx:32 = mem32[scr + Screen.modes]
        idx:32 &= SCREEN_MODE_ALT
        if idx:32 ~= 0 then
            idx:32 = vis_row:32
            ptr = scr
            ptr += Screen.alt_order
            idx:32 = mem16[ptr + idx * 2]
            cap:32 = mem32[scr + Screen.cols]
            idx *= cap
            idx <<= 4
            ptr = mem64[scr + Screen.alt_cells]
            idx += ptr
            res = idx
            ret
        end
        idx:32 = mem32[scr + Screen.pri_vis_base]
        idx:32 += vis_row:32
        cap:32 = mem32[scr + Screen.pri_cap_rows]
        if idx:32 >=u cap:32 then
            idx:32 -= cap:32
        end
        ptr = scr
        ptr += Screen.pri_order
        idx:32 = mem16[ptr + idx * 2]
        cap:32 = mem32[scr + Screen.cols]
        idx *= cap
        idx <<= 4
        ptr = mem64[scr + Screen.pri_cells]
        idx += ptr
        res = idx
        ret
    end

// _rotate_region_up(arg0=Screen*, arg1=top_u32, arg2=bot_u32, arg3=n_u32)
// Rotates rows [top..bot] UP by n lines (1 <= n <= bot - top + 1),
// clears the bottom n rows in [top..bot] with BCE, and marks [top..bot] dirty.
_rotate_region_up:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let a4 @ abi.arg4, a5 @ abi.arg5, t0 @ abi.t0, t1 @ abi.t1
        let res @ abi.ret0
        let scr @ abi.s0, top @ abi.s1, bot @ abi.s2, n @ abi.s3, len @ abi.s4
        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, locals(tmp: u16[abi.MAX_ROWS]), align 16
            scr = a0
            top:32 = a1:32
            bot:32 = a2:32
            n:32 = a3:32
            len:32 = bot:32
            len:32 -= top:32
            len:32 += 1

            addr_stack @a5, frame.tmp   // a5 = &tmp[0]
            t0:32 = mem32[scr + Screen.modes]
            t0:32 &= SCREEN_MODE_ALT
            if t0:32 == 0 then
                // Primary region rotation via pri_order
                a2:32 = mem32[scr + Screen.pri_vis_base]
                a3:32 = mem32[scr + Screen.pri_cap_rows]
                a4 = scr
                a4 += Screen.pri_order  // a4 = &pri_order[0]

                // Copy order[top..bot] into tmp[0..len-1]
                t0:32 = 0
                while t0:32 <u len:32 do
                    a0:32 = a2:32
                    a0:32 += top:32
                    a0:32 += t0:32
                    if a0:32 >=u a3:32 then
                        a0:32 -= a3:32
                    end
                    t1:32 = mem16[a4 + a0 * 2]
                    mem16[a5 + t0 * 2] = t1
                    t0:32 += 1
                end

                // Write rotated order back
                t0:32 = 0
                while t0:32 <u len:32 do
                    a1:32 = t0:32
                    a1:32 += n:32
                    if a1:32 >=u len:32 then
                        a1:32 -= len:32
                    end
                    t1:32 = mem16[a5 + a1 * 2]
                    a0:32 = a2:32
                    a0:32 += top:32
                    a0:32 += t0:32
                    if a0:32 >=u a3:32 then
                        a0:32 -= a3:32
                    end
                    mem16[a4 + a0 * 2] = t1
                    t0:32 += 1
                end
            else
                // Alt screen region rotation via alt_order
                a4 = scr
                a4 += Screen.alt_order  // a4 = &alt_order[0]

                t0:32 = 0
                while t0:32 <u len:32 do
                    a0:32 = top:32
                    a0:32 += t0:32
                    t1:32 = mem16[a4 + a0 * 2]
                    mem16[a5 + t0 * 2] = t1
                    t0:32 += 1
                end

                t0:32 = 0
                while t0:32 <u len:32 do
                    a1:32 = t0:32
                    a1:32 += n:32
                    if a1:32 >=u len:32 then
                        a1:32 -= len:32
                    end
                    t1:32 = mem16[a5 + a1 * 2]
                    a0:32 = top:32
                    a0:32 += t0:32
                    mem16[a4 + a0 * 2] = t1
                    t0:32 += 1
                end
            end

            // Clear bottom n rows: r = bot - n + 1 .. bot
            len:32 = bot:32
            len:32 -= n:32
            len:32 += 1
            while len:32 <=u bot:32 do
                a0 = scr
                a1:32 = len:32
                invoke _live_row_ptr
                a0 := res
                a1:32 = mem32[scr + Screen.cols]
                a2:32 = mem32[scr + Screen.pen_fg]
                a3:32 = mem32[scr + Screen.pen_bg]
                invoke _fill_cells_bce
                len:32 += 1
            end

            // Mark [top..bot] dirty
            a4 = scr
            a4 += Screen.dirty_rows
            t1:32 = 1
            t0:32 = top:32
            while t0:32 <=u bot:32 do
                mem8[a4 + t0] = t1
                t0:32 += 1
            end
        end
        ret
    end

// _rotate_region_down(arg0=Screen*, arg1=top_u32, arg2=bot_u32, arg3=n_u32)
// Rotates rows [top..bot] DOWN by n lines (1 <= n <= bot - top + 1),
// clears the top n rows in [top..bot] with BCE, and marks [top..bot] dirty.
_rotate_region_down:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let a4 @ abi.arg4, a5 @ abi.arg5, t0 @ abi.t0, t1 @ abi.t1
        let res @ abi.ret0
        let scr @ abi.s0, top @ abi.s1, bot @ abi.s2, n @ abi.s3, len @ abi.s4
        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, locals(tmp: u16[abi.MAX_ROWS]), align 16
            scr = a0
            top:32 = a1:32
            bot:32 = a2:32
            n:32 = a3:32
            len:32 = bot:32
            len:32 -= top:32
            len:32 += 1

            addr_stack @a5, frame.tmp   // a5 = &tmp[0]
            t0:32 = mem32[scr + Screen.modes]
            t0:32 &= SCREEN_MODE_ALT
            if t0:32 == 0 then
                a2:32 = mem32[scr + Screen.pri_vis_base]
                a3:32 = mem32[scr + Screen.pri_cap_rows]
                a4 = scr
                a4 += Screen.pri_order

                t0:32 = 0
                while t0:32 <u len:32 do
                    a0:32 = a2:32
                    a0:32 += top:32
                    a0:32 += t0:32
                    if a0:32 >=u a3:32 then
                        a0:32 -= a3:32
                    end
                    t1:32 = mem16[a4 + a0 * 2]
                    mem16[a5 + t0 * 2] = t1
                    t0:32 += 1
                end

                t0:32 = 0
                while t0:32 <u len:32 do
                    a1:32 = t0:32
                    a1:32 += len:32
                    a1:32 -= n:32
                    if a1:32 >=u len:32 then
                        a1:32 -= len:32
                    end
                    t1:32 = mem16[a5 + a1 * 2]
                    a0:32 = a2:32
                    a0:32 += top:32
                    a0:32 += t0:32
                    if a0:32 >=u a3:32 then
                        a0:32 -= a3:32
                    end
                    mem16[a4 + a0 * 2] = t1
                    t0:32 += 1
                end
            else
                a4 = scr
                a4 += Screen.alt_order

                t0:32 = 0
                while t0:32 <u len:32 do
                    a0:32 = top:32
                    a0:32 += t0:32
                    t1:32 = mem16[a4 + a0 * 2]
                    mem16[a5 + t0 * 2] = t1
                    t0:32 += 1
                end

                t0:32 = 0
                while t0:32 <u len:32 do
                    a1:32 = t0:32
                    a1:32 += len:32
                    a1:32 -= n:32
                    if a1:32 >=u len:32 then
                        a1:32 -= len:32
                    end
                    t1:32 = mem16[a5 + a1 * 2]
                    a0:32 = top:32
                    a0:32 += t0:32
                    mem16[a4 + a0 * 2] = t1
                    t0:32 += 1
                end
            end

            // Clear top n rows: r = top .. top + n - 1
            len:32 = top:32
            n:32 += top:32              // end_exclusive = top + n
            while len:32 <u n:32 do
                a0 = scr
                a1:32 = len:32
                invoke _live_row_ptr
                a0 := res
                a1:32 = mem32[scr + Screen.cols]
                a2:32 = mem32[scr + Screen.pen_fg]
                a3:32 = mem32[scr + Screen.pen_bg]
                invoke _fill_cells_bce
                len:32 += 1
            end

            // Mark [top..bot] dirty
            a4 = scr
            a4 += Screen.dirty_rows
            t1:32 = 1
            t0:32 = top:32
            while t0:32 <=u bot:32 do
                mem8[a4 + t0] = t1
                t0:32 += 1
            end
        end
        ret
    end

// ============================================================================
// 1. screen_init(arg0=Screen*, arg1=cols_u32, arg2=rows_u32) -> ret0=0 or -errno
// ============================================================================
screen_init:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0
        let scr @ abi.s0, cols @ abi.s1, rows @ abi.s2, pri_cap @ abi.s3, bytes @ abi.s4
        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, align 16
            scr = a0
            cols:32 = a1:32
            rows:32 = a2:32

            // Clamp cols to [1, MAX_COLS]
            if cols:32 <u 1 then
                cols:32 = 1
            end
            if cols:32 >u abi.MAX_COLS then
                cols:32 = abi.MAX_COLS
            end
            // Clamp rows to [1, MAX_ROWS]
            if rows:32 <u 1 then
                rows:32 = 1
            end
            if rows:32 >u abi.MAX_ROWS then
                rows:32 = abi.MAX_ROWS
            end

            // Zero entire Screen struct
            a0 = scr
            a1 = Screen.SIZE
            invoke linux.mem_zero

            // pri_cap_rows = rows + HISTORY_LINES
            pri_cap:32 = rows:32
            pri_cap:32 += abi.HISTORY_LINES

            // Allocate pri_cells: pri_cap_rows * cols * 16
            bytes = pri_cap
            bytes *= cols
            bytes <<= 4
            a0 = bytes
            invoke linux.sys_mmap_anon
            if res >=s 0 then
                mem64[scr + Screen.pri_cells] = res
                mem64[scr + Screen.pri_bytes] = bytes

                // Allocate alt_cells: rows * cols * 16
                bytes = rows
                bytes *= cols
                bytes <<= 4
                a0 = bytes
                invoke linux.sys_mmap_anon
                if res <s 0 then
                    cols = res          // preserve -errno
                    a0 = mem64[scr + Screen.pri_cells]
                    a1 = mem64[scr + Screen.pri_bytes]
                    invoke linux.sys_munmap
                    t0 = 0
                    mem64[scr + Screen.pri_cells] = t0
                    mem64[scr + Screen.pri_bytes] = t0
                    res = cols
                else
                    mem64[scr + Screen.alt_cells] = res
                    mem64[scr + Screen.alt_bytes] = bytes

                    // Store dimensions & defaults
                    mem32[scr + Screen.cols] = cols
                    mem32[scr + Screen.rows] = rows
                    mem32[scr + Screen.pri_cap_rows] = pri_cap
                    t0:32 = 0
                    mem32[scr + Screen.scroll_top] = t0
                    t0:32 = rows:32
                    t0:32 -= 1
                    mem32[scr + Screen.scroll_bot] = t0

                    movi @t0, abi.COLOR_DEFAULT
                    mem32[scr + Screen.pen_fg] = t0
                    mem32[scr + Screen.pen_bg] = t0
                    mem32[scr + Screen.save_pri + SavedCursor.fg] = t0
                    mem32[scr + Screen.save_pri + SavedCursor.bg] = t0
                    mem32[scr + Screen.save_alt + SavedCursor.fg] = t0
                    mem32[scr + Screen.save_alt + SavedCursor.bg] = t0

                    t0:32 = SCREEN_MODE_DECAWM | SCREEN_MODE_CURSOR_VISIBLE
                    mem32[scr + Screen.modes] = t0
                    t0:32 = 1
                    mem32[scr + Screen.full_dirty] = t0

                    // Init pri_order[i] = i (0..pri_cap_rows-1)
                    t1 = scr
                    t1 += Screen.pri_order
                    t0:32 = 0
                    while t0:32 <u pri_cap:32 do
                        mem16[t1 + t0 * 2] = t0
                        t0:32 += 1
                    end

                    // Init alt_order[i] = i (0..rows-1)
                    t1 = scr
                    t1 += Screen.alt_order
                    t0:32 = 0
                    while t0:32 <u rows:32 do
                        mem16[t1 + t0 * 2] = t0
                        t0:32 += 1
                    end

                    // Fill initial visible primary rows & alt rows with default spaces
                    a1:32 = rows:32
                    a1:32 *= cols:32
                    a0 = mem64[scr + Screen.pri_cells]
                    movi @a2, abi.COLOR_DEFAULT
                    movi @a3, abi.COLOR_DEFAULT
                    invoke _fill_cells_bce

                    a1:32 = rows:32
                    a1:32 *= cols:32
                    a0 = mem64[scr + Screen.alt_cells]
                    movi @a2, abi.COLOR_DEFAULT
                    movi @a3, abi.COLOR_DEFAULT
                    invoke _fill_cells_bce

                    res = 0
                end
            end
        end
        ret
    end

// ============================================================================
// 2. screen_destroy(arg0=Screen*)
// ============================================================================
screen_destroy:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, t0 @ abi.t0
        let scr @ abi.s0
        frame save abi.lr, abi.s0, align 16
            scr = a0
            a0 = mem64[scr + Screen.pri_cells]
            if a0 ~= 0 then
                a1 = mem64[scr + Screen.pri_bytes]
                invoke linux.sys_munmap
                t0 = 0
                mem64[scr + Screen.pri_cells] = t0
                mem64[scr + Screen.pri_bytes] = t0
            end
            a0 = mem64[scr + Screen.alt_cells]
            if a0 ~= 0 then
                a1 = mem64[scr + Screen.alt_bytes]
                invoke linux.sys_munmap
                t0 = 0
                mem64[scr + Screen.alt_cells] = t0
                mem64[scr + Screen.alt_bytes] = t0
            end
        end
        ret
    end

// ============================================================================
// 3. screen_resize(arg0=Screen*, arg1=new_cols, arg2=new_rows) -> ret0=0 or -errno
// ============================================================================
screen_resize:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0
        let scr @ abi.s0, new_cols @ abi.s1, new_rows @ abi.s2
        let dst_row @ abi.s3, idx @ abi.s4
        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, locals(new_pri: u64, new_pri_sz: u64, new_alt: u64, new_alt_sz: u64, new_pri_cap: u32, copy_cols: u32, copy_rows: u32, copy_hist: u32, old_cols: u32, old_rows: u32, old_pri_cap: u32, old_vis_base: u32), align 16
            scr = a0
            new_cols:32 = a1:32
            new_rows:32 = a2:32

            // Clamp new_cols to [1, MAX_COLS]
            if new_cols:32 <u 1 then
                new_cols:32 = 1
            end
            if new_cols:32 >u abi.MAX_COLS then
                new_cols:32 = abi.MAX_COLS
            end
            // Clamp new_rows to [1, MAX_ROWS]
            if new_rows:32 <u 1 then
                new_rows:32 = 1
            end
            if new_rows:32 >u abi.MAX_ROWS then
                new_rows:32 = abi.MAX_ROWS
            end

            // No-op if unchanged
            t0:32 = mem32[scr + Screen.cols]
            t1:32 = mem32[scr + Screen.rows]
            a2:32 = 0                   // unchanged flag
            if new_cols:32 == t0:32 then
                if new_rows:32 == t1:32 then
                    a2:32 = 1
                end
            end
            if a2:32 ~= 0 then
                res = 0
            else
                mem32[stack + frame.old_cols] = t0
                mem32[stack + frame.old_rows] = t1
                t0:32 = mem32[scr + Screen.pri_cap_rows]
                mem32[stack + frame.old_pri_cap] = t0
                t0:32 = mem32[scr + Screen.pri_vis_base]
                mem32[stack + frame.old_vis_base] = t0

                // new_pri_cap = new_rows + HISTORY_LINES
                t0:32 = new_rows:32
                t0:32 += abi.HISTORY_LINES
                mem32[stack + frame.new_pri_cap] = t0

                // Allocate new_pri_cells
                a0 = t0
                a0 *= new_cols
                a0 <<= 4
                mem64[stack + frame.new_pri_sz] = a0
                invoke linux.sys_mmap_anon
                if res >=s 0 then
                    mem64[stack + frame.new_pri] = res

                    // Allocate new_alt_cells
                    a0 = new_rows
                    a0 *= new_cols
                    a0 <<= 4
                    mem64[stack + frame.new_alt_sz] = a0
                    invoke linux.sys_mmap_anon
                    if res <s 0 then
                        new_cols = res          // preserve -errno
                        a0 = mem64[stack + frame.new_pri]
                        a1 = mem64[stack + frame.new_pri_sz]
                        invoke linux.sys_munmap
                        res = new_cols
                    else
                        mem64[stack + frame.new_alt] = res

                        // copy_cols = min(old_cols, new_cols)
                        t0:32 = mem32[stack + frame.old_cols]
                        if t0:32 >u new_cols:32 then
                            t0:32 = new_cols:32
                        end
                        mem32[stack + frame.copy_cols] = t0

                        // copy_rows = min(old_rows, new_rows)
                        t0:32 = mem32[stack + frame.old_rows]
                        if t0:32 >u new_rows:32 then
                            t0:32 = new_rows:32
                        end
                        mem32[stack + frame.copy_rows] = t0

                        // copy_hist = min(old_hist_count, HISTORY_LINES)
                        t0:32 = mem32[scr + Screen.hist_count]
                        if t0:32 >u abi.HISTORY_LINES then
                            t0:32 = abi.HISTORY_LINES
                        end
                        mem32[stack + frame.copy_hist] = t0

                        // ---- Copy primary history rows 0..copy_hist-1 into new_pri rows 0..copy_hist-1 ----
                        idx:32 = 0
                        t0:32 = mem32[stack + frame.copy_hist]
                        while idx:32 <u t0:32 do
                            // old_slot = (old_vis_base + old_pri_cap - copy_hist + k) % old_pri_cap
                            // Range is [0, 2*old_pri_cap - 2], so at most one subtraction needed.
                            a1:32 = mem32[stack + frame.old_vis_base]
                            t1:32 = mem32[stack + frame.old_pri_cap]
                            a1:32 += t1:32
                            a1:32 -= t0:32
                            a1:32 += idx:32
                            if a1:32 >=u t1:32 then
                                a1:32 -= t1:32
                            end
                            t0 = scr
                            t0 += Screen.pri_order
                            a1:32 = mem16[t0 + a1 * 2]
                            t1:32 = mem32[stack + frame.old_cols]
                            a1 *= t1
                            a1 <<= 4
                            t0 = mem64[scr + Screen.pri_cells]
                            a1 += t0                // a1 = old row ptr

                            // dst = new_pri + k * new_cols * 16
                            dst_row = idx
                            dst_row *= new_cols
                            dst_row <<= 4
                            t0 = mem64[stack + frame.new_pri]
                            dst_row += t0
                            a0 = dst_row

                            a2:32 = mem32[stack + frame.copy_cols]
                            a2 <<= 4
                            invoke linux.mem_copy

                            // Fill extended columns if new_cols > copy_cols
                            t0:32 = mem32[stack + frame.copy_cols]
                            a1:32 = new_cols:32
                            a1:32 -= t0:32
                            if a1:32 ~= 0 then
                                t0 <<= 4
                                a0 = dst_row
                                a0 += t0
                                movi @a2, abi.COLOR_DEFAULT
                                movi @a3, abi.COLOR_DEFAULT
                                invoke _fill_cells_bce
                            end
                            idx:32 += 1
                            t0:32 = mem32[stack + frame.copy_hist]
                        end

                        // ---- Copy primary visible rows 0..copy_rows-1 into new_pri rows copy_hist.. ----
                        idx:32 = 0
                        t0:32 = mem32[stack + frame.copy_rows]
                        while idx:32 <u t0:32 do
                            // old_slot = (old_vis_base + y) % old_pri_cap
                            a1:32 = mem32[stack + frame.old_vis_base]
                            a1:32 += idx:32
                            t1:32 = mem32[stack + frame.old_pri_cap]
                            if a1:32 >=u t1:32 then
                                a1:32 -= t1:32
                            end
                            t0 = scr
                            t0 += Screen.pri_order
                            a1:32 = mem16[t0 + a1 * 2]
                            t1:32 = mem32[stack + frame.old_cols]
                            a1 *= t1
                            a1 <<= 4
                            t0 = mem64[scr + Screen.pri_cells]
                            a1 += t0

                            // dst = new_pri + (copy_hist + y) * new_cols * 16
                            dst_row:32 = mem32[stack + frame.copy_hist]
                            dst_row:32 += idx:32
                            dst_row *= new_cols
                            dst_row <<= 4
                            t0 = mem64[stack + frame.new_pri]
                            dst_row += t0
                            a0 = dst_row

                            a2:32 = mem32[stack + frame.copy_cols]
                            a2 <<= 4
                            invoke linux.mem_copy

                            t0:32 = mem32[stack + frame.copy_cols]
                            a1:32 = new_cols:32
                            a1:32 -= t0:32
                            if a1:32 ~= 0 then
                                t0 <<= 4
                                a0 = dst_row
                                a0 += t0
                                movi @a2, abi.COLOR_DEFAULT
                                movi @a3, abi.COLOR_DEFAULT
                                invoke _fill_cells_bce
                            end
                            idx:32 += 1
                            t0:32 = mem32[stack + frame.copy_rows]
                        end

                        // ---- Fill new blank primary rows copy_rows..new_rows-1 ----
                        while idx:32 <u new_rows:32 do
                            a0:32 = mem32[stack + frame.copy_hist]
                            a0:32 += idx:32
                            a0 *= new_cols
                            a0 <<= 4
                            t0 = mem64[stack + frame.new_pri]
                            a0 += t0
                            a1:32 = new_cols:32
                            movi @a2, abi.COLOR_DEFAULT
                            movi @a3, abi.COLOR_DEFAULT
                            invoke _fill_cells_bce
                            idx:32 += 1
                        end

                        // ---- Copy alt rows 0..copy_rows-1 ----
                        idx:32 = 0
                        t0:32 = mem32[stack + frame.copy_rows]
                        while idx:32 <u t0:32 do
                            t0 = scr
                            t0 += Screen.alt_order
                            a1:32 = mem16[t0 + idx * 2]
                            t1:32 = mem32[stack + frame.old_cols]
                            a1 *= t1
                            a1 <<= 4
                            t0 = mem64[scr + Screen.alt_cells]
                            a1 += t0

                            dst_row = idx
                            dst_row *= new_cols
                            dst_row <<= 4
                            t0 = mem64[stack + frame.new_alt]
                            dst_row += t0
                            a0 = dst_row

                            a2:32 = mem32[stack + frame.copy_cols]
                            a2 <<= 4
                            invoke linux.mem_copy

                            t0:32 = mem32[stack + frame.copy_cols]
                            a1:32 = new_cols:32
                            a1:32 -= t0:32
                            if a1:32 ~= 0 then
                                t0 <<= 4
                                a0 = dst_row
                                a0 += t0
                                movi @a2, abi.COLOR_DEFAULT
                                movi @a3, abi.COLOR_DEFAULT
                                invoke _fill_cells_bce
                            end
                            idx:32 += 1
                            t0:32 = mem32[stack + frame.copy_rows]
                        end

                        // ---- Fill new blank alt rows copy_rows..new_rows-1 ----
                        while idx:32 <u new_rows:32 do
                            a0 = idx
                            a0 *= new_cols
                            a0 <<= 4
                            t0 = mem64[stack + frame.new_alt]
                            a0 += t0
                            a1:32 = new_cols:32
                            movi @a2, abi.COLOR_DEFAULT
                            movi @a3, abi.COLOR_DEFAULT
                            invoke _fill_cells_bce
                            idx:32 += 1
                        end

                        // ---- Commit: unmap old buffers and swap in new state ----
                        a0 = mem64[scr + Screen.pri_cells]
                        a1 = mem64[scr + Screen.pri_bytes]
                        invoke linux.sys_munmap

                        a0 = mem64[scr + Screen.alt_cells]
                        a1 = mem64[scr + Screen.alt_bytes]
                        invoke linux.sys_munmap

                        t0 = mem64[stack + frame.new_pri]
                        mem64[scr + Screen.pri_cells] = t0
                        t0 = mem64[stack + frame.new_pri_sz]
                        mem64[scr + Screen.pri_bytes] = t0
                        t0 = mem64[stack + frame.new_alt]
                        mem64[scr + Screen.alt_cells] = t0
                        t0 = mem64[stack + frame.new_alt_sz]
                        mem64[scr + Screen.alt_bytes] = t0

                        mem32[scr + Screen.cols] = new_cols
                        mem32[scr + Screen.rows] = new_rows
                        a2:32 = mem32[stack + frame.new_pri_cap]
                        mem32[scr + Screen.pri_cap_rows] = a2
                        t0:32 = 0
                        mem32[scr + Screen.scroll_top] = t0
                        t1:32 = new_rows:32
                        t1:32 -= 1
                        mem32[scr + Screen.scroll_bot] = t1

                        t1:32 = mem32[stack + frame.copy_hist]
                        mem32[scr + Screen.pri_vis_base] = t1
                        mem32[scr + Screen.hist_count] = t1
                        mem32[scr + Screen.scroll_offset] = t0
                        mem8[scr + Screen.wrap_pending] = t0
                        t1:32 = 1
                        mem32[scr + Screen.full_dirty] = t1

                        // Reset identity order tables
                        t1 = scr
                        t1 += Screen.pri_order
                        t0:32 = 0
                        while t0:32 <u a2:32 do
                            mem16[t1 + t0 * 2] = t0
                            t0:32 += 1
                        end

                        t1 = scr
                        t1 += Screen.alt_order
                        t0:32 = 0
                        while t0:32 <u new_rows:32 do
                            mem16[t1 + t0 * 2] = t0
                            t0:32 += 1
                        end

                        // Clamp active and saved cursors
                        a2:32 = new_rows:32
                        a2:32 -= 1                  // max_row
                        a3:32 = new_cols:32
                        a3:32 -= 1                  // max_col

                        t0:32 = mem32[scr + Screen.cur_row]
                        if t0:32 >u a2:32 then
                            mem32[scr + Screen.cur_row] = a2
                        end
                        t0:32 = mem32[scr + Screen.cur_col]
                        if t0:32 >u a3:32 then
                            mem32[scr + Screen.cur_col] = a3
                        end
                        t0:32 = mem32[scr + Screen.save_pri + SavedCursor.row]
                        if t0:32 >u a2:32 then
                            mem32[scr + Screen.save_pri + SavedCursor.row] = a2
                        end
                        t0:32 = mem32[scr + Screen.save_pri + SavedCursor.col]
                        if t0:32 >u a3:32 then
                            mem32[scr + Screen.save_pri + SavedCursor.col] = a3
                        end
                        t0:32 = mem32[scr + Screen.save_alt + SavedCursor.row]
                        if t0:32 >u a2:32 then
                            mem32[scr + Screen.save_alt + SavedCursor.row] = a2
                        end
                        t0:32 = mem32[scr + Screen.save_alt + SavedCursor.col]
                        if t0:32 >u a3:32 then
                            mem32[scr + Screen.save_alt + SavedCursor.col] = a3
                        end
                        res = 0
                    end
                end
            end
        end
        ret
    end

// ============================================================================
// 4. screen_reset(arg0=Screen*) — Full RIS reset
// ============================================================================
screen_reset:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let t0 @ abi.t0, t1 @ abi.t1
        let scr @ abi.s0
        frame save abi.lr, abi.s0, align 16
            scr = a0

            t0:32 = 0
            mem32[scr + Screen.scroll_top] = t0
            t1:32 = mem32[scr + Screen.rows]
            t1:32 -= 1
            mem32[scr + Screen.scroll_bot] = t1

            mem32[scr + Screen.pri_vis_base] = t0
            mem32[scr + Screen.hist_count] = t0
            mem32[scr + Screen.scroll_offset] = t0

            mem32[scr + Screen.cur_row] = t0
            mem32[scr + Screen.cur_col] = t0
            mem16[scr + Screen.pen_attrs] = t0
            mem8[scr + Screen.wrap_pending] = t0
            mem8[scr + Screen.charset_g0] = t0
            t1:32 = abi.CURSOR_BLOCK
            mem8[scr + Screen.cursor_style] = t1

            movi @t0, abi.COLOR_DEFAULT
            mem32[scr + Screen.pen_fg] = t0
            mem32[scr + Screen.pen_bg] = t0
            t0:32 = SCREEN_MODE_DECAWM | SCREEN_MODE_CURSOR_VISIBLE
            mem32[scr + Screen.modes] = t0
            t0:32 = 1
            mem32[scr + Screen.full_dirty] = t0

            // Reset saved cursors
            a0 = scr
            a0 += Screen.save_pri
            a1 = SavedCursor.SIZE * 2
            invoke linux.mem_zero
            movi @t0, abi.COLOR_DEFAULT
            mem32[scr + Screen.save_pri + SavedCursor.fg] = t0
            mem32[scr + Screen.save_pri + SavedCursor.bg] = t0
            mem32[scr + Screen.save_alt + SavedCursor.fg] = t0
            mem32[scr + Screen.save_alt + SavedCursor.bg] = t0

            // Reset identity order tables
            a2:32 = mem32[scr + Screen.pri_cap_rows]
            t1 = scr
            t1 += Screen.pri_order
            t0:32 = 0
            while t0:32 <u a2:32 do
                mem16[t1 + t0 * 2] = t0
                t0:32 += 1
            end

            a2:32 = mem32[scr + Screen.rows]
            t1 = scr
            t1 += Screen.alt_order
            t0:32 = 0
            while t0:32 <u a2:32 do
                mem16[t1 + t0 * 2] = t0
                t0:32 += 1
            end

            // Fill primary and alt screens with default spaces
            a1:32 = mem32[scr + Screen.rows]
            t0:32 = mem32[scr + Screen.cols]
            a1:32 *= t0:32
            a0 = mem64[scr + Screen.pri_cells]
            movi @a2, abi.COLOR_DEFAULT
            movi @a3, abi.COLOR_DEFAULT
            invoke _fill_cells_bce

            a1:32 = mem32[scr + Screen.rows]
            t0:32 = mem32[scr + Screen.cols]
            a1:32 *= t0:32
            a0 = mem64[scr + Screen.alt_cells]
            movi @a2, abi.COLOR_DEFAULT
            movi @a3, abi.COLOR_DEFAULT
            invoke _fill_cells_bce
        end
        ret
    end

// ============================================================================
// 5. screen_row_ptr(arg0=Screen*, arg1=vis_row_u32) -> ret0=Cell*
// ============================================================================
screen_row_ptr:
    do
        let scr @ abi.arg0, vis_row @ abi.arg1
        let slot @ abi.arg2, cap @ abi.arg3, ptr @ abi.t0
        let res @ abi.ret0
        cap:32 = mem32[scr + Screen.rows]
        if vis_row:32 >=u cap:32 then
            vis_row:32 = cap:32
            vis_row:32 -= 1
        end
        slot:32 = mem32[scr + Screen.modes]
        slot:32 &= SCREEN_MODE_ALT
        if slot:32 ~= 0 then
            slot:32 = vis_row:32
            ptr = scr
            ptr += Screen.alt_order
            slot:32 = mem16[ptr + slot * 2]
            cap:32 = mem32[scr + Screen.cols]
            slot *= cap
            slot <<= 4
            ptr = mem64[scr + Screen.alt_cells]
            slot += ptr
            res = slot
            ret
        end

        // Primary: slot = (pri_vis_base + pri_cap_rows - scroll_offset + vis_row) % pri_cap_rows
        // Bounded in [0, 3 * pri_cap_rows - 1], so while-subtract runs at most twice.
        cap:32 = mem32[scr + Screen.pri_cap_rows]
        slot:32 = mem32[scr + Screen.pri_vis_base]
        slot:32 += cap:32
        ptr:32 = mem32[scr + Screen.scroll_offset]
        slot:32 -= ptr:32
        slot:32 += vis_row:32
        while slot:32 >=u cap:32 do
            slot:32 -= cap:32
        end
        ptr = scr
        ptr += Screen.pri_order
        slot:32 = mem16[ptr + slot * 2]
        cap:32 = mem32[scr + Screen.cols]
        slot *= cap
        slot <<= 4
        ptr = mem64[scr + Screen.pri_cells]
        slot += ptr
        res = slot
        ret
    end

// ============================================================================
// 6. screen_put_char(arg0=Screen*, arg1=cp_u32, arg2=char_width_u32)
// ============================================================================
screen_put_char:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let a4 @ abi.arg4, a5 @ abi.arg5, t0 @ abi.t0, t1 @ abi.t1
        let res @ abi.ret0
        let scr @ abi.s0, cp @ abi.s1, cw @ abi.s2
        if a2:32 == 0 then
            ret
        end
        frame save abi.lr, abi.s0, abi.s1, abi.s2, align 16
            scr = a0
            cp:32 = a1:32
            cw:32 = a2:32
            if cw:32 >u 2 then
                cw:32 = 2
            end

            // Handle xenl pending wrap
            t0:32 = mem8[scr + Screen.wrap_pending]
            if t0:32 ~= 0 then
                t0:32 = 0
                mem8[scr + Screen.wrap_pending] = t0
                t1:32 = mem32[scr + Screen.modes]
                t1:32 &= SCREEN_MODE_DECAWM
                if t1:32 ~= 0 then
                    mem32[scr + Screen.cur_col] = t0
                    a0 = scr
                    invoke screen_newline
                end
            end

            // Wide char handling at last column
            if cw:32 == 2 then
                t0:32 = mem32[scr + Screen.cols]
                if t0:32 <=u 1 then
                    cw:32 = 1           // 1-col screen cannot hold width-2 cell
                else
                    t0:32 -= 1          // cols - 1
                    t1:32 = mem32[scr + Screen.cur_col]
                    if t1:32 >=u t0:32 then
                        t1:32 = mem32[scr + Screen.modes]
                        t1:32 &= SCREEN_MODE_DECAWM
                        if t1:32 ~= 0 then
                            // Wide char at last col with DECAWM: clear last cell, wrap to next line
                            a0 = scr
                            a1:32 = mem32[scr + Screen.cur_row]
                            invoke _live_row_ptr
                            t0:32 = mem32[scr + Screen.cur_col]
                            t0 <<= 4
                            a0 := res
                            a0 += t0
                            a1:32 = 1
                            a2:32 = mem32[scr + Screen.pen_fg]
                            a3:32 = mem32[scr + Screen.pen_bg]
                            invoke _fill_cells_bce
                            t0:32 = mem32[scr + Screen.cur_row]
                            t1 = scr
                            t1 += Screen.dirty_rows
                            a1:32 = 1
                            mem8[t1 + t0] = a1
                            a1:32 = 0
                            mem32[scr + Screen.cur_col] = a1
                            a0 = scr
                            invoke screen_newline
                        end
                    end
                end
            end

            // Write cell at (cur_row, cur_col)
            a0 = scr
            a1:32 = mem32[scr + Screen.cur_row]
            invoke _live_row_ptr
            t0:32 = mem32[scr + Screen.cur_col]
            t0 <<= 4
            a2 = res
            a2 += t0                    // a2 = Cell* at (cur_row, cur_col)

            a3:32 = mem32[scr + Screen.pen_fg]
            a4:32 = mem32[scr + Screen.pen_bg]
            a5:32 = mem16[scr + Screen.pen_attrs]
            t1:32 = 0
            mem32[a2 + abi.Cell.cp] = cp
            mem32[a2 + abi.Cell.fg] = a3
            mem32[a2 + abi.Cell.bg] = a4
            mem16[a2 + abi.Cell.attrs] = a5
            mem8[a2 + abi.Cell.width] = cw
            mem8[a2 + abi.Cell._pad] = t1

            // Continuation cell for wide chars
            if cw:32 == 2 then
                t0:32 = mem32[scr + Screen.cur_col]
                t0:32 += 1
                a1:32 = mem32[scr + Screen.cols]
                if t0:32 <u a1:32 then
                    a2 += abi.Cell.SIZE
                    mem32[a2 + abi.Cell.cp] = t1
                    mem32[a2 + abi.Cell.fg] = a3
                    mem32[a2 + abi.Cell.bg] = a4
                    mem16[a2 + abi.Cell.attrs] = a5
                    mem8[a2 + abi.Cell.width] = t1
                    mem8[a2 + abi.Cell._pad] = t1
                end
            end

            // Mark cur_row dirty
            t0:32 = mem32[scr + Screen.cur_row]
            t1 = scr
            t1 += Screen.dirty_rows
            a1:32 = 1
            mem8[t1 + t0] = a1

            // Advance cursor column
            t0:32 = mem32[scr + Screen.cur_col]
            t0:32 += cw:32
            a2:32 = mem32[scr + Screen.cols]
            if t0:32 <u a2:32 then
                mem32[scr + Screen.cur_col] = t0
            else
                a2:32 -= 1
                mem32[scr + Screen.cur_col] = a2
                t1:32 = mem32[scr + Screen.modes]
                t1:32 &= SCREEN_MODE_DECAWM
                if t1:32 ~= 0 then
                    mem8[scr + Screen.wrap_pending] = a1
                end
            end
        end
        ret
    end

// ============================================================================
// 7. screen_newline(arg0=Screen*)
// ============================================================================
screen_newline:
    do
        let scr @ abi.arg0, a1 @ abi.arg1, r @ abi.t0, lim @ abi.t1
        frame save abi.lr, align 16
            r:32 = 0
            mem8[scr + Screen.wrap_pending] = r
            r:32 = mem32[scr + Screen.cur_row]
            lim:32 = mem32[scr + Screen.scroll_bot]
            if r:32 == lim:32 then
                a1:32 = 1
                invoke screen_scroll_up
            else
                r:32 += 1
                lim:32 = mem32[scr + Screen.rows]
                if r:32 <u lim:32 then
                    mem32[scr + Screen.cur_row] = r
                end
            end
        end
        ret
    end

// ============================================================================
// 8. screen_reverse_index(arg0=Screen*)
// ============================================================================
screen_reverse_index:
    do
        let scr @ abi.arg0, a1 @ abi.arg1, r @ abi.t0, top @ abi.t1
        frame save abi.lr, align 16
            r:32 = 0
            mem8[scr + Screen.wrap_pending] = r
            r:32 = mem32[scr + Screen.cur_row]
            top:32 = mem32[scr + Screen.scroll_top]
            if r:32 == top:32 then
                a1:32 = 1
                invoke screen_scroll_down
            else
                if r:32 ~= 0 then
                    r:32 -= 1
                    mem32[scr + Screen.cur_row] = r
                end
            end
        end
        ret
    end

// ============================================================================
// 9. screen_scroll_up(arg0=Screen*, arg1=n_u32)
// ============================================================================
screen_scroll_up:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0
        let scr @ abi.s0, n @ abi.s1
        if a1:32 == 0 then
            ret
        end
        frame save abi.lr, abi.s0, abi.s1, align 16
            scr = a0
            n:32 = a1:32

            // Clamp n to scroll_bot - scroll_top + 1
            t0:32 = mem32[scr + Screen.scroll_bot]
            t1:32 = mem32[scr + Screen.scroll_top]
            t0:32 -= t1:32
            t0:32 += 1
            if n:32 >u t0:32 then
                n:32 = t0:32
            end

            // Check fast primary full-screen path: !ALT && scroll_top == 0 && scroll_bot == rows - 1
            a2:32 = 0                   // fast_flag = 0
            t0:32 = mem32[scr + Screen.modes]
            t0:32 &= SCREEN_MODE_ALT
            if t0:32 == 0 then
                t0:32 = mem32[scr + Screen.scroll_top]
                if t0:32 == 0 then
                    t0:32 = mem32[scr + Screen.rows]
                    t0:32 -= 1
                    t1:32 = mem32[scr + Screen.scroll_bot]
                    if t1:32 == t0:32 then
                        a2:32 = 1
                    end
                end
            end

            if a2:32 ~= 0 then
                // Fast O(1) per line primary ring-buffer advance
                while n:32 ~= 0 do
                    t0:32 = mem32[scr + Screen.pri_vis_base]
                    t0:32 += 1
                    t1:32 = mem32[scr + Screen.pri_cap_rows]
                    if t0:32 >=u t1:32 then
                        t0:32 = 0
                    end
                    mem32[scr + Screen.pri_vis_base] = t0

                    t0:32 = mem32[scr + Screen.hist_count]
                    if t0:32 <u abi.HISTORY_LINES then
                        t0:32 += 1
                        mem32[scr + Screen.hist_count] = t0
                    end

                    // Clear newly exposed bottom row (rows - 1) with BCE
                    a0 = scr
                    a1:32 = mem32[scr + Screen.rows]
                    a1:32 -= 1
                    invoke _live_row_ptr
                    a0 := res
                    a1:32 = mem32[scr + Screen.cols]
                    a2:32 = mem32[scr + Screen.pen_fg]
                    a3:32 = mem32[scr + Screen.pen_bg]
                    invoke _fill_cells_bce

                    n:32 -= 1
                end

                // Mark all rows dirty + full_dirty
                t1:32 = 1
                mem32[scr + Screen.full_dirty] = t1
                a2:32 = mem32[scr + Screen.rows]
                a3 = scr
                a3 += Screen.dirty_rows
                t0:32 = 0
                while t0:32 <u a2:32 do
                    mem8[a3 + t0] = t1
                    t0:32 += 1
                end
            else
                a0 = scr
                a1:32 = mem32[scr + Screen.scroll_top]
                a2:32 = mem32[scr + Screen.scroll_bot]
                a3:32 = n:32
                invoke _rotate_region_up
                t0:32 = mem32[scr + Screen.scroll_top]
                if t0:32 == 0 then
                    t0:32 = mem32[scr + Screen.rows]
                    t0:32 -= 1
                    t1:32 = mem32[scr + Screen.scroll_bot]
                    if t1:32 == t0:32 then
                        t0:32 = 1
                        mem32[scr + Screen.full_dirty] = t0
                    end
                end
            end
        end
        ret
    end

// ============================================================================
// 10. screen_scroll_down(arg0=Screen*, arg1=n_u32)
// ============================================================================
screen_scroll_down:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let t0 @ abi.t0, t1 @ abi.t1
        let scr @ abi.s0
        if a1:32 == 0 then
            ret
        end
        frame save abi.lr, abi.s0, align 16
            scr = a0

            t0:32 = mem32[scr + Screen.scroll_bot]
            t1:32 = mem32[scr + Screen.scroll_top]
            t0:32 -= t1:32
            t0:32 += 1
            if a1:32 >u t0:32 then
                a1:32 = t0:32
            end

            a3:32 = a1:32
            a0 = scr
            a1:32 = mem32[scr + Screen.scroll_top]
            a2:32 = mem32[scr + Screen.scroll_bot]
            invoke _rotate_region_down

            t0:32 = mem32[scr + Screen.scroll_top]
            if t0:32 == 0 then
                t0:32 = mem32[scr + Screen.rows]
                t0:32 -= 1
                t1:32 = mem32[scr + Screen.scroll_bot]
                if t1:32 == t0:32 then
                    t0:32 = 1
                    mem32[scr + Screen.full_dirty] = t0
                end
            end
        end
        ret
    end

// ============================================================================
// 11. screen_erase_display(arg0=Screen*, arg1=mode_u32)
//     0 = cursor..end, 1 = start..cursor, 2 = all visible, 3 = all + scrollback
// ============================================================================
screen_erase_display:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0
        let scr @ abi.s0, row @ abi.s1, lim @ abi.s2
        frame save abi.lr, abi.s0, abi.s1, abi.s2, align 16
            scr = a0
            t0:32 = 0
            mem8[scr + Screen.wrap_pending] = t0

            if a1:32 == 0 then
                // Cursor to end of current line
                row:32 = mem32[scr + Screen.cur_row]
                a0 = scr
                a1:32 = row:32
                invoke _live_row_ptr
                t0:32 = mem32[scr + Screen.cur_col]
                a1:32 = mem32[scr + Screen.cols]
                a1:32 -= t0:32
                t0 <<= 4
                a0 := res
                a0 += t0
                a2:32 = mem32[scr + Screen.pen_fg]
                a3:32 = mem32[scr + Screen.pen_bg]
                invoke _fill_cells_bce
                t0 = scr
                t0 += Screen.dirty_rows
                t1:32 = 1
                mem8[t0 + row] = t1

                // All rows below cur_row
                row:32 += 1
                lim:32 = mem32[scr + Screen.rows]
                while row:32 <u lim:32 do
                    a0 = scr
                    a1:32 = row:32
                    invoke _live_row_ptr
                    a0 := res
                    a1:32 = mem32[scr + Screen.cols]
                    a2:32 = mem32[scr + Screen.pen_fg]
                    a3:32 = mem32[scr + Screen.pen_bg]
                    invoke _fill_cells_bce
                    t0 = scr
                    t0 += Screen.dirty_rows
                    t1:32 = 1
                    mem8[t0 + row] = t1
                    row:32 += 1
                end
            elseif a1:32 == 1 then
                // All rows above cur_row
                row:32 = 0
                lim:32 = mem32[scr + Screen.cur_row]
                while row:32 <u lim:32 do
                    a0 = scr
                    a1:32 = row:32
                    invoke _live_row_ptr
                    a0 := res
                    a1:32 = mem32[scr + Screen.cols]
                    a2:32 = mem32[scr + Screen.pen_fg]
                    a3:32 = mem32[scr + Screen.pen_bg]
                    invoke _fill_cells_bce
                    t0 = scr
                    t0 += Screen.dirty_rows
                    t1:32 = 1
                    mem8[t0 + row] = t1
                    row:32 += 1
                end
                // Current row 0..cur_col inclusive
                a0 = scr
                a1:32 = lim:32
                invoke _live_row_ptr
                a0 := res
                a1:32 = mem32[scr + Screen.cur_col]
                a1:32 += 1
                a2:32 = mem32[scr + Screen.pen_fg]
                a3:32 = mem32[scr + Screen.pen_bg]
                invoke _fill_cells_bce
                t0 = scr
                t0 += Screen.dirty_rows
                t1:32 = 1
                mem8[t0 + lim] = t1
            elseif a1:32 <=u 3 then
                if a1:32 == 3 then
                    mem32[scr + Screen.hist_count] = t0
                    mem32[scr + Screen.scroll_offset] = t0
                end
                row:32 = 0
                lim:32 = mem32[scr + Screen.rows]
                while row:32 <u lim:32 do
                    a0 = scr
                    a1:32 = row:32
                    invoke _live_row_ptr
                    a0 := res
                    a1:32 = mem32[scr + Screen.cols]
                    a2:32 = mem32[scr + Screen.pen_fg]
                    a3:32 = mem32[scr + Screen.pen_bg]
                    invoke _fill_cells_bce
                    t0 = scr
                    t0 += Screen.dirty_rows
                    t1:32 = 1
                    mem8[t0 + row] = t1
                    row:32 += 1
                end
                t1:32 = 1
                mem32[scr + Screen.full_dirty] = t1
            end
        end
        ret
    end

// ============================================================================
// 12. screen_erase_line(arg0=Screen*, arg1=mode_u32)
//     0 = cursor..eol, 1 = bol..cursor, 2 = whole line
// ============================================================================
screen_erase_line:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0
        let scr @ abi.s0, mode @ abi.s1
        t0:32 = 0
        mem8[a0 + Screen.wrap_pending] = t0
        if a1:32 >u 2 then
            ret
        end
        frame save abi.lr, abi.s0, abi.s1, align 16
            scr = a0
            mode:32 = a1:32

            a0 = scr
            a1:32 = mem32[scr + Screen.cur_row]
            invoke _live_row_ptr

            if mode:32 == 0 then
                t0:32 = mem32[scr + Screen.cur_col]
                a1:32 = mem32[scr + Screen.cols]
                a1:32 -= t0:32
                t0 <<= 4
                a0 := res
                a0 += t0
            elseif mode:32 == 1 then
                a0 := res
                a1:32 = mem32[scr + Screen.cur_col]
                a1:32 += 1
            else
                a0 := res
                a1:32 = mem32[scr + Screen.cols]
            end

            a2:32 = mem32[scr + Screen.pen_fg]
            a3:32 = mem32[scr + Screen.pen_bg]
            invoke _fill_cells_bce

            t0:32 = mem32[scr + Screen.cur_row]
            t1 = scr
            t1 += Screen.dirty_rows
            a1:32 = 1
            mem8[t1 + t0] = a1
        end
        ret
    end

// ============================================================================
// 13. screen_erase_chars(arg0=Screen*, arg1=n_u32) — ECH CSI Ps X
// ============================================================================
screen_erase_chars:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0
        let scr @ abi.s0, cnt @ abi.s1
        t0:32 = 0
        mem8[a0 + Screen.wrap_pending] = t0
        if a1:32 == 0 then
            ret
        end
        frame save abi.lr, abi.s0, abi.s1, align 16
            scr = a0
            cnt:32 = a1:32
            t0:32 = mem32[scr + Screen.cols]
            t1:32 = mem32[scr + Screen.cur_col]
            t0:32 -= t1:32
            if cnt:32 >u t0:32 then
                cnt:32 = t0:32
            end

            a0 = scr
            a1:32 = mem32[scr + Screen.cur_row]
            invoke _live_row_ptr
            t0:32 = mem32[scr + Screen.cur_col]
            t0 <<= 4
            a0 := res
            a0 += t0
            a1:32 = cnt:32
            a2:32 = mem32[scr + Screen.pen_fg]
            a3:32 = mem32[scr + Screen.pen_bg]
            invoke _fill_cells_bce

            t0:32 = mem32[scr + Screen.cur_row]
            t1 = scr
            t1 += Screen.dirty_rows
            a1:32 = 1
            mem8[t1 + t0] = a1
        end
        ret
    end

// ============================================================================
// 14a. screen_insert_chars(arg0=Screen*, arg1=n_u32) — ICH CSI Ps @
// ============================================================================
screen_insert_chars:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let a4 @ abi.arg4, a5 @ abi.arg5, t0 @ abi.t0, t1 @ abi.t1
        let res @ abi.ret0
        let scr @ abi.s0, n @ abi.s1
        t0:32 = 0
        mem8[a0 + Screen.wrap_pending] = t0
        if a1:32 == 0 then
            ret
        end
        frame save abi.lr, abi.s0, abi.s1, align 16
            scr = a0
            n:32 = a1:32
            t0:32 = mem32[scr + Screen.cols]
            t1:32 = mem32[scr + Screen.cur_col]
            t0:32 -= t1:32
            if n:32 >u t0:32 then
                n:32 = t0:32
            end

            a0 = scr
            a1:32 = mem32[scr + Screen.cur_row]
            invoke _live_row_ptr        // res = row_ptr

            // move_cnt = cols - cur_col - n
            a3:32 = mem32[scr + Screen.cols]
            t0:32 = mem32[scr + Screen.cur_col]
            a3:32 -= t0:32
            a3:32 -= n:32
            if a3:32 ~= 0 then
                // Copy backwards: src = row_ptr + (cur_col + move_cnt - 1) * 16
                a4:32 = t0:32
                a4:32 += a3:32
                a4:32 -= 1
                a5:32 = a4:32
                a5:32 += n:32
                a4 <<= 4
                a5 <<= 4
                a4 += res
                a5 += res
                while a3:32 ~= 0 do
                    t0 = mem64[a4]
                    t1 = mem64[a4 + 8]
                    mem64[a5] = t0
                    mem64[a5 + 8] = t1
                    a4 -= abi.Cell.SIZE
                    a5 -= abi.Cell.SIZE
                    a3:32 -= 1
                end
            end

            // Fill vacated n cells starting at cur_col
            t0:32 = mem32[scr + Screen.cur_col]
            t0 <<= 4
            a0 := res
            a0 += t0
            a1:32 = n:32
            a2:32 = mem32[scr + Screen.pen_fg]
            a3:32 = mem32[scr + Screen.pen_bg]
            invoke _fill_cells_bce

            t0:32 = mem32[scr + Screen.cur_row]
            t1 = scr
            t1 += Screen.dirty_rows
            a1:32 = 1
            mem8[t1 + t0] = a1
        end
        ret
    end

// ============================================================================
// 14b. screen_delete_chars(arg0=Screen*, arg1=n_u32) — DCH CSI Ps P
// ============================================================================
screen_delete_chars:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let a4 @ abi.arg4, a5 @ abi.arg5, t0 @ abi.t0, t1 @ abi.t1
        let res @ abi.ret0
        let scr @ abi.s0, n @ abi.s1
        t0:32 = 0
        mem8[a0 + Screen.wrap_pending] = t0
        if a1:32 == 0 then
            ret
        end
        frame save abi.lr, abi.s0, abi.s1, align 16
            scr = a0
            n:32 = a1:32
            t0:32 = mem32[scr + Screen.cols]
            t1:32 = mem32[scr + Screen.cur_col]
            t0:32 -= t1:32
            if n:32 >u t0:32 then
                n:32 = t0:32
            end

            a0 = scr
            a1:32 = mem32[scr + Screen.cur_row]
            invoke _live_row_ptr        // res = row_ptr

            // move_cnt = cols - cur_col - n
            a3:32 = mem32[scr + Screen.cols]
            t0:32 = mem32[scr + Screen.cur_col]
            a3:32 -= t0:32
            a3:32 -= n:32
            if a3:32 ~= 0 then
                // Copy forwards: dst = cur_col + i, src = cur_col + n + i
                a5:32 = t0:32
                a4:32 = t0:32
                a4:32 += n:32
                a4 <<= 4
                a5 <<= 4
                a4 += res
                a5 += res
                while a3:32 ~= 0 do
                    t0 = mem64[a4]
                    t1 = mem64[a4 + 8]
                    mem64[a5] = t0
                    mem64[a5 + 8] = t1
                    a4 += abi.Cell.SIZE
                    a5 += abi.Cell.SIZE
                    a3:32 -= 1
                end
            end

            // Fill vacated n cells at end of line (cols - n)
            t0:32 = mem32[scr + Screen.cols]
            t0:32 -= n:32
            t0 <<= 4
            a0 := res
            a0 += t0
            a1:32 = n:32
            a2:32 = mem32[scr + Screen.pen_fg]
            a3:32 = mem32[scr + Screen.pen_bg]
            invoke _fill_cells_bce

            t0:32 = mem32[scr + Screen.cur_row]
            t1 = scr
            t1 += Screen.dirty_rows
            a1:32 = 1
            mem8[t1 + t0] = a1
        end
        ret
    end

// ============================================================================
// 15a. screen_insert_lines(arg0=Screen*, arg1=n_u32) — IL CSI Ps L
// ============================================================================
screen_insert_lines:
    do
        let scr @ abi.arg0, n @ abi.arg1, bot @ abi.arg2, cnt @ abi.arg3
        let cur @ abi.t0, lim @ abi.t1
        cur:32 = 0
        mem8[scr + Screen.wrap_pending] = cur
        if n:32 == 0 then
            ret
        end
        cur:32 = mem32[scr + Screen.cur_row]
        lim:32 = mem32[scr + Screen.scroll_top]
        if cur:32 <u lim:32 then
            ret
        end
        bot:32 = mem32[scr + Screen.scroll_bot]
        if cur:32 >u bot:32 then
            ret
        end
        frame save abi.lr, align 16
            // Clamp n to scroll_bot - cur_row + 1
            cnt:32 = bot:32
            cnt:32 -= cur:32
            cnt:32 += 1
            if n:32 <u cnt:32 then
                cnt:32 = n:32
            end
            n:32 = cur:32               // top = cur_row, bot = scroll_bot, cnt = n
            invoke _rotate_region_down
        end
        ret
    end

// ============================================================================
// 15b. screen_delete_lines(arg0=Screen*, arg1=n_u32) — DL CSI Ps M
// ============================================================================
screen_delete_lines:
    do
        let scr @ abi.arg0, n @ abi.arg1, bot @ abi.arg2, cnt @ abi.arg3
        let cur @ abi.t0, lim @ abi.t1
        cur:32 = 0
        mem8[scr + Screen.wrap_pending] = cur
        if n:32 == 0 then
            ret
        end
        cur:32 = mem32[scr + Screen.cur_row]
        lim:32 = mem32[scr + Screen.scroll_top]
        if cur:32 <u lim:32 then
            ret
        end
        bot:32 = mem32[scr + Screen.scroll_bot]
        if cur:32 >u bot:32 then
            ret
        end
        frame save abi.lr, align 16
            // Clamp n to scroll_bot - cur_row + 1
            cnt:32 = bot:32
            cnt:32 -= cur:32
            cnt:32 += 1
            if n:32 <u cnt:32 then
                cnt:32 = n:32
            end
            n:32 = cur:32               // top = cur_row, bot = scroll_bot, cnt = n
            invoke _rotate_region_up
        end
        ret
    end

// ============================================================================
// 16. screen_set_cursor(arg0=Screen*, arg1=row_i32, arg2=col_i32)
// ============================================================================
screen_set_cursor:
    do
        let scr @ abi.arg0, row @ abi.arg1, col @ abi.arg2
        let lim @ abi.arg3, t0 @ abi.t0
        t0:32 = 0
        mem8[scr + Screen.wrap_pending] = t0

        // Clamp col to [0, cols - 1]
        if col:32 <s 0 then
            col:32 = 0
        end
        lim:32 = mem32[scr + Screen.cols]
        lim:32 -= 1
        if col:32 >u lim:32 then
            col:32 = lim:32
        end
        mem32[scr + Screen.cur_col] = col

        // Handle DECOM origin mode vs absolute row
        t0:32 = mem32[scr + Screen.modes]
        t0:32 &= SCREEN_MODE_DECOM
        if t0:32 ~= 0 then
            if row:32 <s 0 then
                row:32 = 0
            end
            t0:32 = mem32[scr + Screen.scroll_top]
            lim:32 = mem32[scr + Screen.scroll_bot]
            row:32 += t0:32
            if row:32 >u lim:32 then
                row:32 = lim:32
            end
            mem32[scr + Screen.cur_row] = row
            ret
        end

        if row:32 <s 0 then
            row:32 = 0
        end
        lim:32 = mem32[scr + Screen.rows]
        lim:32 -= 1
        if row:32 >u lim:32 then
            row:32 = lim:32
        end
        mem32[scr + Screen.cur_row] = row
        ret
    end

// ============================================================================
// 17. screen_set_margins(arg0=Screen*, arg1=top_u32, arg2=bot_u32)
// ============================================================================
screen_set_margins:
    do
        let scr @ abi.arg0, top @ abi.arg1, bot @ abi.arg2
        let rows @ abi.arg3, t0 @ abi.t0
        if top:32 >=u bot:32 then
            ret
        end
        rows:32 = mem32[scr + Screen.rows]
        if bot:32 >=u rows:32 then
            ret
        end
        mem32[scr + Screen.scroll_top] = top
        mem32[scr + Screen.scroll_bot] = bot
        t0:32 = 0
        mem8[scr + Screen.wrap_pending] = t0
        mem32[scr + Screen.cur_col] = t0
        rows:32 = mem32[scr + Screen.modes]
        rows:32 &= SCREEN_MODE_DECOM
        if rows:32 ~= 0 then
            t0:32 = top:32
        end
        mem32[scr + Screen.cur_row] = t0
        ret
    end

// ============================================================================
// 18a. screen_save_cursor(arg0=Screen*) — DECSC
// ============================================================================
screen_save_cursor:
    do
        let scr @ abi.arg0, dst @ abi.arg1, val @ abi.arg2
        val:32 = mem32[scr + Screen.modes]
        val:32 &= SCREEN_MODE_ALT
        dst = scr
        if val:32 == 0 then
            dst += Screen.save_pri
        else
            dst += Screen.save_alt
        end
        val:32 = mem32[scr + Screen.cur_row]
        mem32[dst + SavedCursor.row] = val
        val:32 = mem32[scr + Screen.cur_col]
        mem32[dst + SavedCursor.col] = val
        val:32 = mem32[scr + Screen.pen_fg]
        mem32[dst + SavedCursor.fg] = val
        val:32 = mem32[scr + Screen.pen_bg]
        mem32[dst + SavedCursor.bg] = val
        val:32 = mem16[scr + Screen.pen_attrs]
        mem16[dst + SavedCursor.attrs] = val
        val:32 = mem8[scr + Screen.wrap_pending]
        mem8[dst + SavedCursor.wrap_pending] = val
        val:32 = mem32[scr + Screen.modes]
        val:32 &= SCREEN_MODE_DECOM
        if val:32 ~= 0 then
            val:32 = 1
        end
        mem8[dst + SavedCursor.decom] = val
        val:32 = mem8[scr + Screen.charset_g0]
        mem8[dst + SavedCursor.charset_g0] = val
        ret
    end

// ============================================================================
// 18b. screen_restore_cursor(arg0=Screen*) — DECRC
// ============================================================================
screen_restore_cursor:
    do
        let scr @ abi.arg0, src @ abi.arg1, val @ abi.arg2, lim @ abi.arg3
        val:32 = mem32[scr + Screen.modes]
        val:32 &= SCREEN_MODE_ALT
        src = scr
        if val:32 == 0 then
            src += Screen.save_pri
        else
            src += Screen.save_alt
        end

        val:32 = mem32[src + SavedCursor.row]
        lim:32 = mem32[scr + Screen.rows]
        lim:32 -= 1
        if val:32 >u lim:32 then
            val:32 = lim:32
        end
        mem32[scr + Screen.cur_row] = val

        val:32 = mem32[src + SavedCursor.col]
        lim:32 = mem32[scr + Screen.cols]
        lim:32 -= 1
        if val:32 >u lim:32 then
            val:32 = lim:32
        end
        mem32[scr + Screen.cur_col] = val

        val:32 = mem32[src + SavedCursor.fg]
        mem32[scr + Screen.pen_fg] = val
        val:32 = mem32[src + SavedCursor.bg]
        mem32[scr + Screen.pen_bg] = val
        val:32 = mem16[src + SavedCursor.attrs]
        mem16[scr + Screen.pen_attrs] = val
        val:32 = mem8[src + SavedCursor.wrap_pending]
        mem8[scr + Screen.wrap_pending] = val
        val:32 = mem8[src + SavedCursor.charset_g0]
        mem8[scr + Screen.charset_g0] = val

        val:32 = mem32[scr + Screen.modes]
        val:32 &= ~SCREEN_MODE_DECOM
        lim:32 = mem8[src + SavedCursor.decom]
        if lim:32 ~= 0 then
            val:32 |= SCREEN_MODE_DECOM
        end
        mem32[scr + Screen.modes] = val
        ret
    end

// ============================================================================
// 19a. screen_enter_alt(arg0=Screen*) — ?1049h
// ============================================================================
screen_enter_alt:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let t0 @ abi.t0, t1 @ abi.t1
        let scr @ abi.s0
        t0:32 = mem32[a0 + Screen.modes]
        t0:32 &= SCREEN_MODE_ALT
        if t0:32 ~= 0 then
            ret
        end
        frame save abi.lr, abi.s0, align 16
            scr = a0

            // Save primary cursor into save_pri before flipping MODE_ALT
            invoke screen_save_cursor

            t0:32 = mem32[scr + Screen.modes]
            t0:32 |= SCREEN_MODE_ALT
            mem32[scr + Screen.modes] = t0
            t0:32 = 0
            mem32[scr + Screen.scroll_top] = t0
            t1:32 = mem32[scr + Screen.rows]
            t1:32 -= 1
            mem32[scr + Screen.scroll_bot] = t1
            mem32[scr + Screen.cur_row] = t0
            mem32[scr + Screen.cur_col] = t0
            mem8[scr + Screen.wrap_pending] = t0

            // Reset alt_order to identity
            a2:32 = mem32[scr + Screen.rows]
            t1 = scr
            t1 += Screen.alt_order
            t0:32 = 0
            while t0:32 <u a2:32 do
                mem16[t1 + t0 * 2] = t0
                t0:32 += 1
            end

            // Clear alt screen cells
            a1:32 = mem32[scr + Screen.rows]
            t0:32 = mem32[scr + Screen.cols]
            a1:32 *= t0:32
            a0 = mem64[scr + Screen.alt_cells]
            movi @a2, abi.COLOR_DEFAULT
            movi @a3, abi.COLOR_DEFAULT
            invoke _fill_cells_bce

            t0:32 = 1
            mem32[scr + Screen.full_dirty] = t0
        end
        ret
    end

// ============================================================================
// 19b. screen_leave_alt(arg0=Screen*) — ?1049l
// ============================================================================
screen_leave_alt:
    do
        let a0 @ abi.arg0, t0 @ abi.t0
        let scr @ abi.s0
        t0:32 = mem32[a0 + Screen.modes]
        t0:32 &= SCREEN_MODE_ALT
        if t0:32 == 0 then
            ret
        end
        frame save abi.lr, abi.s0, align 16
            scr = a0

            t0:32 = mem32[scr + Screen.modes]
            t0:32 &= ~SCREEN_MODE_ALT
            mem32[scr + Screen.modes] = t0
            t0:32 = 0
            mem32[scr + Screen.scroll_top] = t0
            t0:32 = mem32[scr + Screen.rows]
            t0:32 -= 1
            mem32[scr + Screen.scroll_bot] = t0

            // Restore primary cursor from save_pri
            a0 = scr
            invoke screen_restore_cursor

            t0:32 = 1
            mem32[scr + Screen.full_dirty] = t0
        end
        ret
    end

// ============================================================================
// 20. screen_scroll_view(arg0=Screen*, arg1=delta_i32)
//     positive = scroll UP into history, negative = scroll DOWN toward live
// ============================================================================
screen_scroll_view:
    do
        let scr @ abi.arg0, delta @ abi.arg1
        let cur @ abi.arg2, old @ abi.arg3, lim @ abi.t0
        cur:32 = mem32[scr + Screen.modes]
        cur:32 &= SCREEN_MODE_ALT
        if cur:32 ~= 0 then
            ret
        end
        old:32 = mem32[scr + Screen.scroll_offset]
        cur:32 = old:32
        cur:32 += delta:32
        if cur:32 <s 0 then
            cur:32 = 0
        end
        lim:32 = mem32[scr + Screen.hist_count]
        if cur:32 >u lim:32 then
            cur:32 = lim:32
        end
        if cur:32 ~= old:32 then
            mem32[scr + Screen.scroll_offset] = cur
            lim:32 = 1
            mem32[scr + Screen.full_dirty] = lim
        end
        ret
    end

// ============================================================================
// 21. screen_set_title(arg0=Screen*, arg1=buf, arg2=len)
//     Copies sanitized title (strips < 0x20 and 0x7F) up to TITLE_CAP - 1 + NUL
// ============================================================================
screen_set_title:
    do
        let scr @ abi.arg0, buf @ abi.arg1, len @ abi.arg2
        let written @ abi.arg3, ridx @ abi.arg4, dst @ abi.arg5, ch_v @ abi.t0
        written:32 = 0
        ridx:32 = 0
        dst = scr
        dst += Screen.title
        while ridx:32 <u len:32 do
            if written:32 >=u abi.TITLE_CAP - 1 then
                break
            end
            ch_v:32 = mem8[buf + ridx]
            ridx:32 += 1
            if ch_v:32 >=u 0x20 then
                if ch_v:32 ~= 0x7F then
                    mem8[dst + written] = ch_v
                    written:32 += 1
                end
            end
        end
        ch_v:32 = 0
        mem8[dst + written] = ch_v
        mem32[scr + Screen.title_len] = written
        ch_v:32 = 1
        mem32[scr + Screen.title_dirty] = ch_v
        ret
    end

// ============================================================================
// 22. screen_push_reply(arg0=Screen*, arg1=buf, arg2=len)
// ============================================================================
screen_push_reply:
    do
        let scr @ abi.arg0, buf @ abi.arg1, len @ abi.arg2
        let cur_len @ abi.arg3, avail @ abi.arg4, dst @ abi.arg5, ch_v @ abi.t0
        if len:32 == 0 then
            ret
        end
        cur_len:32 = mem32[scr + Screen.reply_len]
        if cur_len:32 >=u 64 then
            ret
        end
        avail:32 = 64
        avail:32 -= cur_len:32
        if len:32 >u avail:32 then
            len:32 = avail:32
        end
        dst = scr
        dst += Screen.reply_buf
        dst += cur_len
        avail:32 = 0
        while avail:32 <u len:32 do
            ch_v:32 = mem8[buf + avail]
            mem8[dst + avail] = ch_v
            avail:32 += 1
        end
        cur_len:32 += len:32
        mem32[scr + Screen.reply_len] = cur_len
        ret
    end

// ============================================================================
// 23. screen_clear_dirty(arg0=Screen*)
// ============================================================================
screen_clear_dirty:
    do
        let scr @ abi.arg0, rows @ abi.arg1, ptr @ abi.arg2, idx @ abi.arg3, z @ abi.t0
        z:32 = 0
        mem32[scr + Screen.full_dirty] = z
        rows:32 = mem32[scr + Screen.rows]
        ptr = scr
        ptr += Screen.dirty_rows
        idx:32 = 0
        while idx:32 <u rows:32 do
            mem8[ptr + idx] = z
            idx:32 += 1
        end
        ret
    end

end
