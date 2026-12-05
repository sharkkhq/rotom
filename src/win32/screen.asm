// src/win32_screen.asm — Windows VirtualAlloc Screen Lifecycle Adapter for src/screen.asm
// Target: aapcs64 (Windows 11 ARM64).
// Reuses screen.Screen struct and all 28 OS-independent screen/VT/paint operations.

import "../abi.asm" as abi
import "../linux.asm" as linux
import "../screen.asm" as scr
import "api.asm" as w32

region text, align=16

// win_screen_init(x0=Screen*, w1=cols, w2=rows) -> x0=0 ok or -errno
align 4
win_screen_init:
    stp  x29, x30, [sp, -64]!
    mov  x29, sp
    stp  x19, x20, [sp, 16]
    stp  x21, x22, [sp, 32]
    stp  x23, x24, [sp, 48]

    mov  x19, x0                        // scr
    mov  w20, w1                        // cols
    mov  w21, w2                        // rows
    cbz  x19, .fail_inval

    cmp  w20, 1
    b.hs .c_lo
    mov  w20, 1
.c_lo:
    cmp  w20, abi.MAX_COLS
    b.ls .c_hi
    mov  w20, abi.MAX_COLS
.c_hi:
    cmp  w21, 1
    b.hs .r_lo
    mov  w21, 1
.r_lo:
    cmp  w21, abi.MAX_ROWS
    b.ls .r_hi
    mov  w21, abi.MAX_ROWS
.r_hi:
    // Zero Screen struct
    mov  x0, x19
    mov  x1, scr.Screen.SIZE
    bl   linux.mem_zero

    // pri_cap = rows + HISTORY_LINES
    add  w22, w21, abi.HISTORY_LINES    // pri_cap

    // pri_bytes = pri_cap * cols * 16
    mov  w23, w22
    mov  w9, w20
    mul  x23, x23, x9
    lsl  x23, x23, 4
    mov  x0, x23
    bl   w32.win_mmap_anon
    cmp  x0, 0
    b.lt .done
    str  x0, [x19, scr.Screen.pri_cells]
    str  x23, [x19, scr.Screen.pri_bytes]

    // alt_bytes = rows * cols * 16
    mov  w24, w21
    mov  w9, w20
    mul  x24, x24, x9
    lsl  x24, x24, 4
    mov  x0, x24
    bl   w32.win_mmap_anon
    cmp  x0, 0
    b.ge .alloc_ok

    // Roll back pri_cells
    mov  x24, x0
    ldr  x0, [x19, scr.Screen.pri_cells]
    ldr  x1, [x19, scr.Screen.pri_bytes]
    bl   w32.win_munmap
    str  xzr, [x19, scr.Screen.pri_cells]
    str  xzr, [x19, scr.Screen.pri_bytes]
    mov  x0, x24
    b    .done

.alloc_ok:
    str  x0, [x19, scr.Screen.alt_cells]
    str  x24, [x19, scr.Screen.alt_bytes]

    str  w20, [x19, scr.Screen.cols]
    str  w21, [x19, scr.Screen.rows]
    str  w22, [x19, scr.Screen.pri_cap_rows]
    str  wzr, [x19, scr.Screen.scroll_top]
    sub  w9, w21, 1
    str  w9, [x19, scr.Screen.scroll_bot]

    movi x9, abi.COLOR_DEFAULT
    str  w9, [x19, scr.Screen.pen_fg]
    str  w9, [x19, scr.Screen.pen_bg]
    str  w9, [x19, scr.Screen.save_pri + scr.SavedCursor.fg]
    str  w9, [x19, scr.Screen.save_pri + scr.SavedCursor.bg]
    str  w9, [x19, scr.Screen.save_alt + scr.SavedCursor.fg]
    str  w9, [x19, scr.Screen.save_alt + scr.SavedCursor.bg]

    mov  w9, scr.SCREEN_MODE_DECAWM | scr.SCREEN_MODE_CURSOR_VISIBLE
    str  w9, [x19, scr.Screen.modes]
    mov  w9, 1
    str  w9, [x19, scr.Screen.full_dirty]

    // Init pri_order[i] = i
    add  x10, x19, scr.Screen.pri_order
    mov  w9, 0
.po_lp:
    cmp  w9, w22
    b.hs .ao_init
    strh w9, [x10, x9, lsl 1]
    add  w9, w9, 1
    b    .po_lp

.ao_init:
    add  x10, x19, scr.Screen.alt_order
    mov  w9, 0
.ao_lp:
    cmp  w9, w21
    b.hs .fill_init
    strh w9, [x10, x9, lsl 1]
    add  w9, w9, 1
    b    .ao_lp

.fill_init:
    ldr  x0, [x19, scr.Screen.pri_cells]
    mul  w1, w21, w20
    movi x2, abi.COLOR_DEFAULT
    movi x3, abi.COLOR_DEFAULT
    bl   scr._fill_cells_bce

    ldr  x0, [x19, scr.Screen.alt_cells]
    mul  w1, w21, w20
    movi x2, abi.COLOR_DEFAULT
    movi x3, abi.COLOR_DEFAULT
    bl   scr._fill_cells_bce

    mov  x0, 0
    b    .done

.fail_inval:
    mov  x0, -abi.EINVAL
.done:
    ldp  x23, x24, [sp, 48]
    ldp  x21, x22, [sp, 32]
    ldp  x19, x20, [sp, 16]
    ldp  x29, x30, [sp], 64
    ret

// win_screen_destroy(x0=Screen*)
align 4
win_screen_destroy:
    stp  x29, x30, [sp, -32]!
    mov  x29, sp
    str  x19, [sp, 16]
    mov  x19, x0
    cbz  x19, .done

    ldr  x0, [x19, scr.Screen.pri_cells]
    cbz  x0, .chk_alt
    ldr  x1, [x19, scr.Screen.pri_bytes]
    bl   w32.win_munmap
    str  xzr, [x19, scr.Screen.pri_cells]
    str  xzr, [x19, scr.Screen.pri_bytes]

.chk_alt:
    ldr  x0, [x19, scr.Screen.alt_cells]
    cbz  x0, .done
    ldr  x1, [x19, scr.Screen.alt_bytes]
    bl   w32.win_munmap
    str  xzr, [x19, scr.Screen.alt_cells]
    str  xzr, [x19, scr.Screen.alt_bytes]

.done:
    ldr  x19, [sp, 16]
    ldp  x29, x30, [sp], 32
    ret

// win_screen_resize(x0=Screen*, w1=new_cols, w2=new_rows) -> x0=0 ok or -errno
align 4
win_screen_resize:
    stp  x29, x30, [sp, -96]!
    mov  x29, sp
    stp  x19, x20, [sp, 16]
    stp  x21, x22, [sp, 32]
    stp  x23, x24, [sp, 48]
    stp  x25, x26, [sp, 64]
    stp  x27, x28, [sp, 80]

    mov  x19, x0                        // scr
    mov  w20, w1                        // new_cols
    mov  w21, w2                        // new_rows
    cbz  x19, .fail_inval

    cmp  w20, 1
    b.hs .nc_lo
    mov  w20, 1
.nc_lo:
    cmp  w20, abi.MAX_COLS
    b.ls .nc_hi
    mov  w20, abi.MAX_COLS
.nc_hi:
    cmp  w21, 1
    b.hs .nr_lo
    mov  w21, 1
.nr_lo:
    cmp  w21, abi.MAX_ROWS
    b.ls .nr_hi
    mov  w21, abi.MAX_ROWS
.nr_hi:
    ldr  w9, [x19, scr.Screen.cols]
    ldr  w10, [x19, scr.Screen.rows]
    cmp  w20, w9
    b.ne .do_resize
    cmp  w21, w10
    b.ne .do_resize
    mov  x0, 0
    b    .done

.do_resize:
    // Save old pointers & dims
    ldr  x25, [x19, scr.Screen.pri_cells]   // old_pri
    ldr  x26, [x19, scr.Screen.alt_cells]   // old_alt
    ldr  w27, [x19, scr.Screen.cols]        // old_cols
    ldr  w28, [x19, scr.Screen.rows]        // old_rows

    // Allocate new pri & alt
    add  w22, w21, abi.HISTORY_LINES        // new_pri_cap
    mov  w23, w22
    mov  w9, w20
    mul  x23, x23, x9
    lsl  x23, x23, 4                        // new_pri_bytes
    mov  x0, x23
    bl   w32.win_mmap_anon
    cmp  x0, 0
    b.lt .done
    mov  x24, x0                            // new_pri

    mov  w0, w21
    mov  w9, w20
    mul  x0, x0, x9
    lsl  x0, x0, 4                          // new_alt_bytes
    stp  x0, x23, [sp, -16]!                // save new_alt_bytes, new_pri_bytes
    bl   w32.win_mmap_anon
    cmp  x0, 0
    b.ge .new_ok
    add  sp, sp, 16
    mov  x23, x0
    mov  x0, x24
    mov  x1, 0
    bl   w32.win_munmap
    mov  x0, x23
    b    .done

.new_ok:
    // x0 = new_alt; stack[0] = new_alt_bytes, stack[8] = new_pri_bytes
    mov  x23, x0                            // new_alt

    // Fill new_pri visible rows & new_alt with default spaces
    mov  x0, x24
    mul  w1, w21, w20
    movi x2, abi.COLOR_DEFAULT
    movi x3, abi.COLOR_DEFAULT
    bl   scr._fill_cells_bce

    mov  x0, x23
    mul  w1, w21, w20
    movi x2, abi.COLOR_DEFAULT
    movi x3, abi.COLOR_DEFAULT
    bl   scr._fill_cells_bce

    // Copy min(old_rows, new_rows) visible primary rows into new_pri[0..copy_rows-1]
    mov  w9, w28
    cmp  w9, w21
    b.ls .cr_ok
    mov  w9, w21
.cr_ok:
    mov  w10, w27
    cmp  w10, w20
    b.ls .cc_ok
    mov  w10, w20
.cc_ok:
    lsl  w10, w10, 4                        // copy_bytes = min_cols * 16

    // Copy visible primary rows using old pri_order / pri_vis_base
    stp  x9, x10, [sp, -16]!                // save copy_rows, copy_bytes
    mov  w11, 0
.cpri_lp:
    ldr  w9, [sp, 0]
    cmp  w11, w9
    b.hs .calt_start
    ldr  w12, [x19, scr.Screen.pri_vis_base]
    add  w12, w12, w11
    ldr  w13, [x19, scr.Screen.pri_cap_rows]
    cmp  w12, w13
    b.lo .pidx_ok
    sub  w12, w12, w13
.pidx_ok:
    add  x14, x19, scr.Screen.pri_order
    ldrh w12, [x14, x12, lsl 1]
    mov  w12, w12
    mov  w13, w27
    mul  x12, x12, x13
    lsl  x12, x12, 4
    add  x1, x25, x12                       // src

    mov  w12, w11
    mov  w13, w20
    mul  x12, x12, x13
    lsl  x12, x12, 4
    add  x0, x24, x12                       // dst
    ldr  w2, [sp, 8]                        // copy_bytes
    stp  x11, xzr, [sp, -16]!
    bl   linux.mem_copy
    ldp  x11, xzr, [sp], 16
    add  w11, w11, 1
    b    .cpri_lp

.calt_start:
    mov  w11, 0
.calt_lp:
    ldr  w9, [sp, 0]
    cmp  w11, w9
    b.hs .copy_done
    add  x14, x19, scr.Screen.alt_order
    ldrh w12, [x14, x11, lsl 1]
    mov  w12, w12
    mov  w13, w27
    mul  x12, x12, x13
    lsl  x12, x12, 4
    add  x1, x26, x12                       // src

    mov  w12, w11
    mov  w13, w20
    mul  x12, x12, x13
    lsl  x12, x12, 4
    add  x0, x23, x12                       // dst
    ldr  w2, [sp, 8]
    stp  x11, xzr, [sp, -16]!
    bl   linux.mem_copy
    ldp  x11, xzr, [sp], 16
    add  w11, w11, 1
    b    .calt_lp

.copy_done:
    add  sp, sp, 16                         // pop copy_rows, copy_bytes
    ldp  x27, x28, [sp], 16                 // pop new_alt_bytes, new_pri_bytes

    // Free old backing buffers
    mov  x0, x25
    mov  x1, 0
    bl   w32.win_munmap
    mov  x0, x26
    mov  x1, 0
    bl   w32.win_munmap

    // Commit new buffers & reset order tables
    str  x24, [x19, scr.Screen.pri_cells]
    str  x28, [x19, scr.Screen.pri_bytes]
    str  x23, [x19, scr.Screen.alt_cells]
    str  x27, [x19, scr.Screen.alt_bytes]
    str  w20, [x19, scr.Screen.cols]
    str  w21, [x19, scr.Screen.rows]
    str  w22, [x19, scr.Screen.pri_cap_rows]
    str  wzr, [x19, scr.Screen.scroll_top]
    sub  w9, w21, 1
    str  w9, [x19, scr.Screen.scroll_bot]
    str  wzr, [x19, scr.Screen.pri_vis_base]
    str  wzr, [x19, scr.Screen.hist_count]
    str  wzr, [x19, scr.Screen.scroll_offset]

    // Clamp cursor inside new grid
    ldr  w9, [x19, scr.Screen.cur_col]
    sub  w10, w20, 1
    cmp  w9, w10
    b.ls .cc_cl
    str  w10, [x19, scr.Screen.cur_col]
.cc_cl:
    ldr  w9, [x19, scr.Screen.cur_row]
    sub  w10, w21, 1
    cmp  w9, w10
    b.ls .cr_cl
    str  w10, [x19, scr.Screen.cur_row]
.cr_cl:
    strb wzr, [x19, scr.Screen.wrap_pending]

    // Reset pri_order & alt_order
    add  x10, x19, scr.Screen.pri_order
    mov  w9, 0
.rpo_lp:
    cmp  w9, w22
    b.hs .rao_init
    strh w9, [x10, x9, lsl 1]
    add  w9, w9, 1
    b    .rpo_lp
.rao_init:
    add  x10, x19, scr.Screen.alt_order
    mov  w9, 0
.rao_lp:
    cmp  w9, w21
    b.hs .mark_dirty
    strh w9, [x10, x9, lsl 1]
    add  w9, w9, 1
    b    .rao_lp

.mark_dirty:
    mov  w9, 1
    str  w9, [x19, scr.Screen.full_dirty]
    mov  x0, 0
    b    .done

.fail_inval:
    mov  x0, -abi.EINVAL
.done:
    ldp  x27, x28, [sp, 80]
    ldp  x25, x26, [sp, 64]
    ldp  x23, x24, [sp, 48]
    ldp  x21, x22, [sp, 32]
    ldp  x19, x20, [sp, 16]
    ldp  x29, x30, [sp], 96
    ret

end
