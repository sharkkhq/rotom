// tests/test_screen.asm — Dual-Arch Unit Tests for src/screen.asm
if_arch x86
    bits 64
end
org 0x400000

import "abi.asm" as abi
import "linux.asm" as linux
import "screen.asm" as scr

ehdr:
    emit abi.elf64_wx_header(entry=_start, base=ehdr, rx_size=text_end - ehdr, rw_off=text_end - ehdr, rw_vaddr=text_end, rw_filesz=0, rw_memsz=bss_end - text_end)

contract _start
    inputs    none
    outputs   none
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.ret0, abi.s0, abi.s1, abi.s2, abi.t0, abi.t1, abi.lr, abi.syscall_clobbers, flags
    stack_max 1024
    noreturn
end

align 16
_start:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2
        let res @ abi.ret0, t0 @ abi.t0, t1 @ abi.t1
        let s @ abi.s0, i @ abi.s1, saved @ abi.s2

        addr.near @s, g_scr             // s = Screen* throughout tests

        // ====================================================================
        // Test 1: screen_init(80, 24) & defaults & clear_dirty
        // ====================================================================
        a0 = s
        a1 = 80
        a2 = 24
        invoke scr.screen_init
        if res ~= 0 then
            tail_invoke .fail_1
        end

        t0:32 = mem32[s + scr.Screen.cols]
        if t0:32 ~= 80 then
            tail_invoke .fail_1
        end
        t0:32 = mem32[s + scr.Screen.rows]
        if t0:32 ~= 24 then
            tail_invoke .fail_1
        end
        t0:32 = mem32[s + scr.Screen.scroll_top]
        if t0:32 ~= 0 then
            tail_invoke .fail_1
        end
        t0:32 = mem32[s + scr.Screen.scroll_bot]
        if t0:32 ~= 23 then
            tail_invoke .fail_1
        end
        t0:32 = mem32[s + scr.Screen.full_dirty]
        if t0:32 ~= 1 then
            tail_invoke .fail_1
        end
        t0:32 = mem32[s + scr.Screen.modes]
        if t0:32 ~= scr.SCREEN_MODE_DECAWM | scr.SCREEN_MODE_CURSOR_VISIBLE then
            tail_invoke .fail_1
        end

        // Initial cell (0,0) must be space with COLOR_DEFAULT
        a0 = s
        a1 = 0
        invoke scr.screen_row_ptr
        t0:32 = mem32[res + abi.Cell.cp]
        if t0:32 ~= ' ' then
            tail_invoke .fail_1
        end
        movi @t1, abi.COLOR_DEFAULT
        t0:32 = mem32[res + abi.Cell.fg]
        if t0:32 ~= t1:32 then
            tail_invoke .fail_1
        end
        t0:32 = mem32[res + abi.Cell.bg]
        if t0:32 ~= t1:32 then
            tail_invoke .fail_1
        end
        t0:32 = mem8[res + abi.Cell.width]
        if t0:32 ~= 1 then
            tail_invoke .fail_1
        end

        a0 = s
        invoke scr.screen_clear_dirty
        t0:32 = mem32[s + scr.Screen.full_dirty]
        if t0:32 ~= 0 then
            tail_invoke .fail_1
        end

        // ====================================================================
        // Test 2: put_char + xenl pending wrap at col 79 + wide char wrap
        // ====================================================================
        i:32 = 0
        while i:32 <u 80 do
            a0 = s
            a1 = 'A'
            a2 = 1
            invoke scr.screen_put_char
            i:32 += 1
        end

        // After 80 chars on 80-col screen: cur_row=0, cur_col=79, wrap_pending=1
        t0:32 = mem32[s + scr.Screen.cur_row]
        if t0:32 ~= 0 then
            tail_invoke .fail_2
        end
        t0:32 = mem32[s + scr.Screen.cur_col]
        if t0:32 ~= 79 then
            tail_invoke .fail_2
        end
        t0:32 = mem8[s + scr.Screen.wrap_pending]
        if t0:32 ~= 1 then
            tail_invoke .fail_2
        end
        t0:32 = mem8[s + scr.Screen.dirty_rows]
        if t0:32 ~= 1 then
            tail_invoke .fail_2
        end

        // Row 1 col 0 must still be space
        a0 = s
        a1 = 1
        invoke scr.screen_row_ptr
        t0:32 = mem32[res + abi.Cell.cp]
        if t0:32 ~= ' ' then
            tail_invoke .fail_2
        end

        // Next char 'B' must wrap to (1, 0) and advance cursor to (1, 1)
        a0 = s
        a1 = 'B'
        a2 = 1
        invoke scr.screen_put_char
        t0:32 = mem32[s + scr.Screen.cur_row]
        if t0:32 ~= 1 then
            tail_invoke .fail_2
        end
        t0:32 = mem32[s + scr.Screen.cur_col]
        if t0:32 ~= 1 then
            tail_invoke .fail_2
        end
        t0:32 = mem8[s + scr.Screen.wrap_pending]
        if t0:32 ~= 0 then
            tail_invoke .fail_2
        end

        a0 = s
        a1 = 1
        invoke scr.screen_row_ptr
        t0:32 = mem32[res + abi.Cell.cp]
        if t0:32 ~= 'B' then
            tail_invoke .fail_2
        end

        // Wide char at col 79 must wrap to (2, 0) and write continuation cell at (2, 1)
        a0 = s
        a1 = 1
        a2 = 79
        invoke scr.screen_set_cursor
        a0 = s
        a1 = 0x4E2D                     // CJK '中'
        a2 = 2
        invoke scr.screen_put_char
        t0:32 = mem32[s + scr.Screen.cur_row]
        if t0:32 ~= 2 then
            tail_invoke .fail_2
        end
        t0:32 = mem32[s + scr.Screen.cur_col]
        if t0:32 ~= 2 then
            tail_invoke .fail_2
        end
        a0 = s
        a1 = 2
        invoke scr.screen_row_ptr
        t0:32 = mem32[res + abi.Cell.cp]
        t1:32 = 0x4E2D
        if t0:32 ~= t1:32 then
            tail_invoke .fail_2
        end
        t0:32 = mem8[res + abi.Cell.width]
        if t0:32 ~= 2 then
            tail_invoke .fail_2
        end
        t0:32 = mem32[res + abi.Cell.SIZE + abi.Cell.cp]
        if t0:32 ~= 0 then
            tail_invoke .fail_2
        end
        t0:32 = mem8[res + abi.Cell.SIZE + abi.Cell.width]
        if t0:32 ~= 0 then
            tail_invoke .fail_2
        end

        // ====================================================================
        // Test 3: Full-screen scroll pushes to history & screen_scroll_view retrieves
        // ====================================================================
        a0 = s
        invoke scr.screen_reset

        // Put '0', '1', '2' at (0,0), (1,0), (2,0)
        a0 = s
        a1 = 0
        a2 = 0
        invoke scr.screen_set_cursor
        a0 = s
        a1 = '0'
        a2 = 1
        invoke scr.screen_put_char

        a0 = s
        a1 = 1
        a2 = 0
        invoke scr.screen_set_cursor
        a0 = s
        a1 = '1'
        a2 = 1
        invoke scr.screen_put_char

        a0 = s
        a1 = 2
        a2 = 0
        invoke scr.screen_set_cursor
        a0 = s
        a1 = '2'
        a2 = 1
        invoke scr.screen_put_char

        // Scroll up 2 lines via screen_newline at bottom row
        a0 = s
        a1 = 23
        a2 = 0
        invoke scr.screen_set_cursor
        a0 = s
        invoke scr.screen_newline
        a0 = s
        invoke scr.screen_newline

        t0:32 = mem32[s + scr.Screen.hist_count]
        if t0:32 ~= 2 then
            tail_invoke .fail_3
        end
        t0:32 = mem32[s + scr.Screen.scroll_offset]
        if t0:32 ~= 0 then
            tail_invoke .fail_3
        end

        // Live visible row 0 should now be '2'
        a0 = s
        a1 = 0
        invoke scr.screen_row_ptr
        t0:32 = mem32[res + abi.Cell.cp]
        if t0:32 ~= '2' then
            tail_invoke .fail_3
        end

        // Scroll viewport UP +2 into history
        a0 = s
        a1 = 2
        invoke scr.screen_scroll_view
        t0:32 = mem32[s + scr.Screen.scroll_offset]
        if t0:32 ~= 2 then
            tail_invoke .fail_3
        end

        // Now visible row 0 = '0', row 1 = '1', row 2 = '2'
        a0 = s
        a1 = 0
        invoke scr.screen_row_ptr
        t0:32 = mem32[res + abi.Cell.cp]
        if t0:32 ~= '0' then
            tail_invoke .fail_3
        end

        a0 = s
        a1 = 1
        invoke scr.screen_row_ptr
        t0:32 = mem32[res + abi.Cell.cp]
        if t0:32 ~= '1' then
            tail_invoke .fail_3
        end

        a0 = s
        a1 = 2
        invoke scr.screen_row_ptr
        t0:32 = mem32[res + abi.Cell.cp]
        if t0:32 ~= '2' then
            tail_invoke .fail_3
        end

        // Scroll back down to live
        a0 = s
        a1 = -5                         // should clamp to 0
        invoke scr.screen_scroll_view
        t0:32 = mem32[s + scr.Screen.scroll_offset]
        if t0:32 ~= 0 then
            tail_invoke .fail_3
        end

        // ====================================================================
        // Test 4: DECSTBM scroll margins [4..9] — never touches outside or history
        // ====================================================================
        // Tag every row r=0..23 with 'a' + r at col 0
        i:32 = 0
        while i:32 <u 24 do
            a0 = s
            a1:32 = i:32
            a2 = 0
            invoke scr.screen_set_cursor
            a0 = s
            a1:32 = i:32
            a1:32 += 'a'
            a2 = 1
            invoke scr.screen_put_char
            i:32 += 1
        end

        saved:32 = mem32[s + scr.Screen.hist_count]   // save hist_count (should be 2)
        a0 = s
        a1 = 4
        a2 = 9
        invoke scr.screen_set_margins
        t0:32 = mem32[s + scr.Screen.scroll_top]
        if t0:32 ~= 4 then
            tail_invoke .fail_4
        end
        t0:32 = mem32[s + scr.Screen.scroll_bot]
        if t0:32 ~= 9 then
            tail_invoke .fail_4
        end
        t0:32 = mem32[s + scr.Screen.cur_row]
        if t0:32 ~= 0 then
            tail_invoke .fail_4
        end
        t0:32 = mem32[s + scr.Screen.cur_col]
        if t0:32 ~= 0 then
            tail_invoke .fail_4
        end

        // Scroll up 2 inside margins [4..9]
        a0 = s
        a1 = 2
        invoke scr.screen_scroll_up

        // hist_count MUST NOT change!
        t0:32 = mem32[s + scr.Screen.hist_count]
        if t0:32 ~= saved:32 then
            tail_invoke .fail_4
        end

        // Rows 0..3 untouched ('a'..'d')
        a0 = s
        a1 = 0
        invoke scr.screen_row_ptr
        t0:32 = mem32[res + abi.Cell.cp]
        if t0:32 ~= 'a' then
            tail_invoke .fail_4
        end
        a0 = s
        a1 = 3
        invoke scr.screen_row_ptr
        t0:32 = mem32[res + abi.Cell.cp]
        if t0:32 ~= 'd' then
            tail_invoke .fail_4
        end

        // Row 4 now has old row 6 ('g'), row 7 has old row 9 ('j'), rows 8..9 blank
        a0 = s
        a1 = 4
        invoke scr.screen_row_ptr
        t0:32 = mem32[res + abi.Cell.cp]
        if t0:32 ~= 'g' then
            tail_invoke .fail_4
        end
        a0 = s
        a1 = 7
        invoke scr.screen_row_ptr
        t0:32 = mem32[res + abi.Cell.cp]
        if t0:32 ~= 'j' then
            tail_invoke .fail_4
        end
        a0 = s
        a1 = 8
        invoke scr.screen_row_ptr
        t0:32 = mem32[res + abi.Cell.cp]
        if t0:32 ~= ' ' then
            tail_invoke .fail_4
        end
        a0 = s
        a1 = 9
        invoke scr.screen_row_ptr
        t0:32 = mem32[res + abi.Cell.cp]
        if t0:32 ~= ' ' then
            tail_invoke .fail_4
        end

        // Rows 10..23 untouched ('k'..'x')
        a0 = s
        a1 = 10
        invoke scr.screen_row_ptr
        t0:32 = mem32[res + abi.Cell.cp]
        if t0:32 ~= 'k' then
            tail_invoke .fail_4
        end
        a0 = s
        a1 = 23
        invoke scr.screen_row_ptr
        t0:32 = mem32[res + abi.Cell.cp]
        if t0:32 ~= 'x' then
            tail_invoke .fail_4
        end

        // Scroll down 1 inside margins via reverse_index at scroll_top (row 4)
        a0 = s
        a1 = 4
        a2 = 0
        invoke scr.screen_set_cursor
        a0 = s
        invoke scr.screen_reverse_index
        a0 = s
        a1 = 4
        invoke scr.screen_row_ptr
        t0:32 = mem32[res + abi.Cell.cp]
        if t0:32 ~= ' ' then
            tail_invoke .fail_4
        end
        a0 = s
        a1 = 5
        invoke scr.screen_row_ptr
        t0:32 = mem32[res + abi.Cell.cp]
        if t0:32 ~= 'g' then
            tail_invoke .fail_4
        end
        // Row 10 still 'k'
        a0 = s
        a1 = 10
        invoke scr.screen_row_ptr
        t0:32 = mem32[res + abi.Cell.cp]
        if t0:32 ~= 'k' then
            tail_invoke .fail_4
        end

        // insert_lines outside margins (row 2) must be a no-op
        a0 = s
        a1 = 2
        a2 = 0
        invoke scr.screen_set_cursor
        a0 = s
        a1 = 1
        invoke scr.screen_insert_lines
        a0 = s
        a1 = 2
        invoke scr.screen_row_ptr
        t0:32 = mem32[res + abi.Cell.cp]
        if t0:32 ~= 'c' then
            tail_invoke .fail_4
        end

        // ====================================================================
        // Test 5: ?1049h Alt screen + independent save_cursor + ?1049l restore
        // ====================================================================
        a0 = s
        invoke scr.screen_reset

        movi @t0, 0x00AABBCC
        mem32[s + scr.Screen.pen_fg] = t0
        a0 = s
        a1 = 5
        a2 = 12
        invoke scr.screen_set_cursor
        a0 = s
        a1 = 'P'
        a2 = 1
        invoke scr.screen_put_char      // primary cursor now (5, 13)

        // Enter alt screen (?1049h)
        a0 = s
        invoke scr.screen_enter_alt
        t0:32 = mem32[s + scr.Screen.modes]
        t0:32 &= scr.SCREEN_MODE_ALT
        if t0:32 == 0 then
            tail_invoke .fail_5
        end
        t0:32 = mem32[s + scr.Screen.cur_row]
        if t0:32 ~= 0 then
            tail_invoke .fail_5
        end
        t0:32 = mem32[s + scr.Screen.cur_col]
        if t0:32 ~= 0 then
            tail_invoke .fail_5
        end

        // Alt screen row 5 col 12 must be blank (not 'P')
        a0 = s
        a1 = 5
        invoke scr.screen_row_ptr
        t0:32 = mem32[res + 12 * abi.Cell.SIZE + abi.Cell.cp]
        if t0:32 ~= ' ' then
            tail_invoke .fail_5
        end

        // Write 'X' on alt screen and use save_cursor/restore_cursor inside alt
        a0 = s
        a1 = 10
        a2 = 20
        invoke scr.screen_set_cursor
        movi @t0, 0x00FF0000
        mem32[s + scr.Screen.pen_fg] = t0
        a0 = s
        invoke scr.screen_save_cursor   // saves into save_alt!

        a0 = s
        a1 = 2
        a2 = 3
        invoke scr.screen_set_cursor
        a0 = s
        a1 = 'X'
        a2 = 1
        invoke scr.screen_put_char

        a0 = s
        invoke scr.screen_restore_cursor
        t0:32 = mem32[s + scr.Screen.cur_row]
        if t0:32 ~= 10 then
            tail_invoke .fail_5
        end
        t0:32 = mem32[s + scr.Screen.cur_col]
        if t0:32 ~= 20 then
            tail_invoke .fail_5
        end

        // Leave alt screen (?1049l) -> must restore exact primary content & cursor!
        a0 = s
        invoke scr.screen_leave_alt
        t0:32 = mem32[s + scr.Screen.modes]
        t0:32 &= scr.SCREEN_MODE_ALT
        if t0:32 ~= 0 then
            tail_invoke .fail_5
        end
        t0:32 = mem32[s + scr.Screen.cur_row]
        if t0:32 ~= 5 then
            tail_invoke .fail_5
        end
        t0:32 = mem32[s + scr.Screen.cur_col]
        if t0:32 ~= 13 then
            tail_invoke .fail_5
        end
        t0:32 = mem32[s + scr.Screen.pen_fg]
        movi @t1, 0x00AABBCC
        if t0:32 ~= t1:32 then
            tail_invoke .fail_5
        end

        a0 = s
        a1 = 5
        invoke scr.screen_row_ptr
        t0:32 = mem32[res + 12 * abi.Cell.SIZE + abi.Cell.cp]
        if t0:32 ~= 'P' then
            tail_invoke .fail_5
        end

        // ====================================================================
        // Test 6: BCE erase (EL, ECH, ICH, DCH, ED mode 3)
        // ====================================================================
        a0 = s
        invoke scr.screen_reset

        a0 = s
        a1 = 'A'
        a2 = 1
        invoke scr.screen_put_char
        a0 = s
        a1 = 'B'
        a2 = 1
        invoke scr.screen_put_char
        a0 = s
        a1 = 'C'
        a2 = 1
        invoke scr.screen_put_char
        a0 = s
        a1 = 'D'
        a2 = 1
        invoke scr.screen_put_char
        a0 = s
        a1 = 'E'
        a2 = 1
        invoke scr.screen_put_char

        // Set BCE bg and erase from col 2 to EOL
        movi @t0, 0x00112233
        mem32[s + scr.Screen.pen_bg] = t0
        a0 = s
        a1 = 0
        a2 = 2
        invoke scr.screen_set_cursor
        a0 = s
        a1 = 0                          // mode 0 = cursor..eol
        invoke scr.screen_erase_line

        a0 = s
        a1 = 0
        invoke scr.screen_row_ptr
        t0:32 = mem32[res + 0 * abi.Cell.SIZE + abi.Cell.cp]
        if t0:32 ~= 'A' then
            tail_invoke .fail_6
        end
        t0:32 = mem32[res + 1 * abi.Cell.SIZE + abi.Cell.cp]
        if t0:32 ~= 'B' then
            tail_invoke .fail_6
        end
        t0:32 = mem32[res + 2 * abi.Cell.SIZE + abi.Cell.cp]
        if t0:32 ~= ' ' then
            tail_invoke .fail_6
        end
        movi @t1, 0x00112233
        t0:32 = mem32[res + 2 * abi.Cell.SIZE + abi.Cell.bg]
        if t0:32 ~= t1:32 then
            tail_invoke .fail_6
        end
        t0:32 = mem32[res + 79 * abi.Cell.SIZE + abi.Cell.bg]
        if t0:32 ~= t1:32 then
            tail_invoke .fail_6
        end

        // Test ICH + DCH on row 0: insert 2 at col 1 -> 'A', ' ', ' ', 'B'
        a0 = s
        a1 = 0
        a2 = 1
        invoke scr.screen_set_cursor
        a0 = s
        a1 = 2
        invoke scr.screen_insert_chars
        a0 = s
        a1 = 0
        invoke scr.screen_row_ptr
        t0:32 = mem32[res + 0 * abi.Cell.SIZE + abi.Cell.cp]
        if t0:32 ~= 'A' then
            tail_invoke .fail_6
        end
        t0:32 = mem32[res + 1 * abi.Cell.SIZE + abi.Cell.cp]
        if t0:32 ~= ' ' then
            tail_invoke .fail_6
        end
        movi @t1, 0x00112233
        t0:32 = mem32[res + 1 * abi.Cell.SIZE + abi.Cell.bg]
        if t0:32 ~= t1:32 then
            tail_invoke .fail_6
        end
        t0:32 = mem32[res + 3 * abi.Cell.SIZE + abi.Cell.cp]
        if t0:32 ~= 'B' then
            tail_invoke .fail_6
        end

        // Delete 2 at col 1 -> back to 'A', 'B'
        a0 = s
        a1 = 2
        invoke scr.screen_delete_chars
        a0 = s
        a1 = 0
        invoke scr.screen_row_ptr
        t0:32 = mem32[res + 1 * abi.Cell.SIZE + abi.Cell.cp]
        if t0:32 ~= 'B' then
            tail_invoke .fail_6
        end

        // ====================================================================
        // Test 7: screen_resize (80x24 -> 100x30 -> 40x12) preserves cells & history
        // ====================================================================
        a0 = s
        invoke scr.screen_reset

        // Push 3 lines into history: 'H', 'I', 'J'
        a0 = s
        a1 = 'H'
        a2 = 1
        invoke scr.screen_put_char
        a0 = s
        a1 = 1
        a2 = 0
        invoke scr.screen_set_cursor
        a0 = s
        a1 = 'I'
        a2 = 1
        invoke scr.screen_put_char
        a0 = s
        a1 = 2
        a2 = 0
        invoke scr.screen_set_cursor
        a0 = s
        a1 = 'J'
        a2 = 1
        invoke scr.screen_put_char
        a0 = s
        a1 = 3
        invoke scr.screen_scroll_up     // hist_count == 3

        // Put 'R' at (0, 0) and 'Z' at (10, 35)
        a0 = s
        a1 = 0
        a2 = 0
        invoke scr.screen_set_cursor
        a0 = s
        a1 = 'R'
        a2 = 1
        invoke scr.screen_put_char

        a0 = s
        a1 = 10
        a2 = 35
        invoke scr.screen_set_cursor
        a0 = s
        a1 = 'Z'
        a2 = 1
        invoke scr.screen_put_char

        // Set cursor to (20, 70)
        a0 = s
        a1 = 20
        a2 = 70
        invoke scr.screen_set_cursor

        // Grow: 80x24 -> 100x30
        a0 = s
        a1 = 100
        a2 = 30
        invoke scr.screen_resize
        if res ~= 0 then
            tail_invoke .fail_7
        end
        t0:32 = mem32[s + scr.Screen.cols]
        if t0:32 ~= 100 then
            tail_invoke .fail_7
        end
        t0:32 = mem32[s + scr.Screen.rows]
        if t0:32 ~= 30 then
            tail_invoke .fail_7
        end
        t0:32 = mem32[s + scr.Screen.hist_count]
        if t0:32 ~= 3 then
            tail_invoke .fail_7
        end

        a0 = s
        a1 = 0
        invoke scr.screen_row_ptr
        t0:32 = mem32[res + abi.Cell.cp]
        if t0:32 ~= 'R' then
            tail_invoke .fail_7
        end
        t0:32 = mem32[res + 99 * abi.Cell.SIZE + abi.Cell.cp]
        if t0:32 ~= ' ' then
            tail_invoke .fail_7
        end

        a0 = s
        a1 = 10
        invoke scr.screen_row_ptr
        t0:32 = mem32[res + 35 * abi.Cell.SIZE + abi.Cell.cp]
        if t0:32 ~= 'Z' then
            tail_invoke .fail_7
        end

        // Verify history survived grow
        a0 = s
        a1 = 3
        invoke scr.screen_scroll_view
        a0 = s
        a1 = 0
        invoke scr.screen_row_ptr
        t0:32 = mem32[res + abi.Cell.cp]
        if t0:32 ~= 'H' then
            tail_invoke .fail_7
        end

        // Shrink: 100x30 -> 40x12
        a0 = s
        a1 = 40
        a2 = 12
        invoke scr.screen_resize
        if res ~= 0 then
            tail_invoke .fail_7
        end
        t0:32 = mem32[s + scr.Screen.cols]
        if t0:32 ~= 40 then
            tail_invoke .fail_7
        end
        t0:32 = mem32[s + scr.Screen.rows]
        if t0:32 ~= 12 then
            tail_invoke .fail_7
        end
        // Cursor (20, 70) must be clamped to (11, 39)
        t0:32 = mem32[s + scr.Screen.cur_row]
        if t0:32 ~= 11 then
            tail_invoke .fail_7
        end
        t0:32 = mem32[s + scr.Screen.cur_col]
        if t0:32 ~= 39 then
            tail_invoke .fail_7
        end

        a0 = s
        a1 = 0
        invoke scr.screen_row_ptr
        t0:32 = mem32[res + abi.Cell.cp]
        if t0:32 ~= 'R' then
            tail_invoke .fail_7
        end
        a0 = s
        a1 = 10
        invoke scr.screen_row_ptr
        t0:32 = mem32[res + 35 * abi.Cell.SIZE + abi.Cell.cp]
        if t0:32 ~= 'Z' then
            tail_invoke .fail_7
        end

        // ====================================================================
        // Test 8: title sanitization & reply buffer & destroy
        // ====================================================================
        a0 = s
        addr.near @a1, raw_title
        a2 = RAW_TITLE_LEN
        invoke scr.screen_set_title
        t0:32 = mem32[s + scr.Screen.title_dirty]
        if t0:32 ~= 1 then
            tail_invoke .fail_8
        end
        t0:32 = mem32[s + scr.Screen.title_len]
        if t0:32 ~= 5 then
            tail_invoke .fail_8
        end
        a0 = s
        a0 += scr.Screen.title
        addr.near @a1, exp_title
        invoke linux.cstr_eq
        if res ~= 1 then
            tail_invoke .fail_8
        end

        a0 = s
        addr.near @a1, exp_title
        a2 = 5
        invoke scr.screen_push_reply
        t0:32 = mem32[s + scr.Screen.reply_len]
        if t0:32 ~= 5 then
            tail_invoke .fail_8
        end

        // Destroy unmaps cleanly and zeroes pointers
        a0 = s
        invoke scr.screen_destroy
        t0 = mem64[s + scr.Screen.pri_cells]
        if t0 ~= 0 then
            tail_invoke .fail_8
        end
        t0 = mem64[s + scr.Screen.alt_cells]
        if t0 ~= 0 then
            tail_invoke .fail_8
        end

        // PASS!
        a0 = abi.STDOUT
        addr.near @a1, msg_pass
        a2 = MSG_PASS_LEN
        invoke linux.sys_write_all
        a0 = 0
        tail_invoke linux.sys_exit_group

    .fail_1:
        saved = 1
        tail_invoke .fail_out
    .fail_2:
        saved = 2
        tail_invoke .fail_out
    .fail_3:
        saved = 3
        tail_invoke .fail_out
    .fail_4:
        saved = 4
        tail_invoke .fail_out
    .fail_5:
        saved = 5
        tail_invoke .fail_out
    .fail_6:
        saved = 6
        tail_invoke .fail_out
    .fail_7:
        saved = 7
        tail_invoke .fail_out
    .fail_8:
        saved = 8
    .fail_out:
        a0 = abi.STDERR
        addr.near @a1, msg_fail
        a2 = MSG_FAIL_LEN
        invoke linux.sys_write_all
        a0 = saved
        tail_invoke linux.sys_exit_group
    end

emit linux.text
emit scr.text

align 16
raw_title:     byte 0x1B, "Rot", 0x07, "om", 0x7F
raw_title_end:
RAW_TITLE_LEN = 8
assert raw_title_end - raw_title == RAW_TITLE_LEN
exp_title:     byte "Rotom", 0
msg_pass:      byte "PASS test_screen (grid + xenl + scrollback + DECSTBM + alt + BCE + resize)\n"
msg_pass_end:
MSG_PASS_LEN = 75
assert msg_pass_end - msg_pass == MSG_PASS_LEN
msg_fail:      byte "FAIL test_screen\n"
msg_fail_end:
MSG_FAIL_LEN = 17
assert msg_fail_end - msg_fail == MSG_FAIL_LEN

align 0x1000
text_end:

region bss, address=text_end
g_scr:   reserve u8[scr.Screen.SIZE], align=16
bss_end: reserve u8[0], align=16
end
