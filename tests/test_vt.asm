// tests/test_vt.asm — Dual-Arch Unit & Streaming Equivalence Tests for src/vt.asm
if_arch x86
    bits 64
end
org 0x400000

import "abi.asm" as abi
import "linux.asm" as linux
import "unicode.asm" as unicode
import "screen.asm" as scr
import "vt.asm" as vt

ehdr:
    emit abi.elf64_wx_header(entry=_start, base=ehdr, rx_size=text_end - ehdr, rw_off=text_end - ehdr, rw_vaddr=text_end, rw_filesz=0, rw_memsz=bss_end - text_end)

contract _start
    inputs    none
    outputs   none
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.ret0, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, abi.t0, abi.t1, abi.lr, abi.syscall_clobbers, flags
    stack_max 2048
    noreturn
end

align 16
_start:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let a4 @ abi.arg4, a5 @ abi.arg5, t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0
        let scr_a @ abi.s0, scr_b @ abi.s1, vt_a @ abi.s2, vt_b @ abi.s3
        let cur @ abi.s4, lim @ abi.s5

        // ====================================================================
        // Test 1: Chunk-Boundary Torture Test (Bulk vs 1-byte-at-a-time)
        // ====================================================================
        addr.near @scr_a, g_scr_a
        addr.near @scr_b, g_scr_b
        addr.near @vt_a, g_vt_a
        addr.near @vt_b, g_vt_b

        a0 = scr_a
        a1 = 80
        a2 = 24
        invoke scr.screen_init
        if res ~= 0 then
            tail_invoke .fail_1
        end

        a0 = scr_b
        a1 = 80
        a2 = 24
        invoke scr.screen_init
        if res ~= 0 then
            tail_invoke .fail_1
        end

        a0 = vt_a
        invoke vt.vt_init
        a0 = vt_b
        invoke vt.vt_init

        // Feed entire golden fixture into screenA in a single vt_feed call
        a0 = vt_a
        a1 = scr_a
        addr.near @a2, fixture_start
        addr.near @a3, fixture_end
        a3 -= a2
        invoke vt.vt_feed

        // Feed golden fixture into screenB 1 byte at a time
        addr.near @cur, fixture_start
        addr.near @lim, fixture_end
        while cur <u lim do
            a0 = vt_b
            a1 = scr_b
            a2 = cur
            a3 = 1
            invoke vt.vt_feed
            cur += 1
        end

        // Compare cursor, wrap_pending, pen_fg, pen_bg, pen_attrs, modes
        t0:32 = mem32[scr_a + scr.Screen.cur_row]
        t1:32 = mem32[scr_b + scr.Screen.cur_row]
        if t0:32 ~= t1:32 then
            tail_invoke .fail_1
        end
        t0:32 = mem32[scr_a + scr.Screen.cur_col]
        t1:32 = mem32[scr_b + scr.Screen.cur_col]
        if t0:32 ~= t1:32 then
            tail_invoke .fail_1
        end
        t0:32 = mem8[scr_a + scr.Screen.wrap_pending]
        t1:32 = mem8[scr_b + scr.Screen.wrap_pending]
        if t0:32 ~= t1:32 then
            tail_invoke .fail_1
        end
        t0:32 = mem32[scr_a + scr.Screen.pen_fg]
        t1:32 = mem32[scr_b + scr.Screen.pen_fg]
        if t0:32 ~= t1:32 then
            tail_invoke .fail_1
        end
        t0:32 = mem32[scr_a + scr.Screen.pen_bg]
        t1:32 = mem32[scr_b + scr.Screen.pen_bg]
        if t0:32 ~= t1:32 then
            tail_invoke .fail_1
        end
        t0:32 = mem16[scr_a + scr.Screen.pen_attrs]
        t1:32 = mem16[scr_b + scr.Screen.pen_attrs]
        if t0:32 ~= t1:32 then
            tail_invoke .fail_1
        end
        t0:32 = mem32[scr_a + scr.Screen.modes]
        t1:32 = mem32[scr_b + scr.Screen.modes]
        if t0:32 ~= t1:32 then
            tail_invoke .fail_1
        end

        // Compare title_len and title == "rotom-shell" on both screens
        t0:32 = mem32[scr_a + scr.Screen.title_len]
        if t0:32 ~= 11 then
            tail_invoke .fail_1
        end
        t0:32 = mem32[scr_b + scr.Screen.title_len]
        if t0:32 ~= 11 then
            tail_invoke .fail_1
        end
        cur:32 = 0
        addr.near @a2, exp_title
        a4 = scr_a
        a4 += scr.Screen.title
        a5 = scr_b
        a5 += scr.Screen.title
        while cur:32 <u 11 do
            t0:32 = mem8[a2 + cur]
            t1:32 = mem8[a4 + cur]
            if t1:32 ~= t0:32 then
                tail_invoke .fail_1
            end
            t1:32 = mem8[a5 + cur]
            if t1:32 ~= t0:32 then
                tail_invoke .fail_1
            end
            cur:32 += 1
        end

        // Compare EVERY visible cell (24 rows x 80 cols x 16 bytes) bit-for-bit
        cur:32 = 0
        while cur:32 <u 24 do
            a0 = scr_a
            a1:32 = cur:32
            invoke scr.screen_row_ptr
            lim = res                   // rowA

            a0 = scr_b
            a1:32 = cur:32
            invoke scr.screen_row_ptr
            a4 = res                    // rowB

            a5:32 = 0                   // qword idx (80 * 16 / 8 = 160 qwords)
            while a5:32 <u 160 do
                t0 = mem64[lim + a5 * 8]
                t1 = mem64[a4 + a5 * 8]
                if t0 ~= t1 then
                    tail_invoke .fail_1
                end
                a5:32 += 1
            end
            cur:32 += 1
        end

        // Verify actual decoded cells in screenA:
        // Row 0:
        //   col 0: 'A' with fg=RGB(12,34,56)=0x000C2238, bg=RGB(90,100,110)=0x005A646E, attrs=BOLD|UNDERLINE
        //   col 1: 'B' with bg=RGB(90,100,110)=0x005A646E, attrs=BOLD (4:0 cleared underline!)
        //   col 2: 'C' with fg=INDEXED|196, bg=INDEXED|27, attrs=0
        //   col 3: U+2500 ('─'), col 4: U+250C ('┌'), col 5: U+2510 ('┐')
        //   col 6: U+4E2D ('中') width=2, col 7: continuation cp=0 width=0
        a0 = scr_a
        a1 = 0
        invoke scr.screen_row_ptr
        lim = res

        // col 0: 'A'
        t0:32 = mem32[lim + 0 * abi.Cell.SIZE + abi.Cell.cp]
        if t0:32 ~= 'A' then
            tail_invoke .fail_2
        end
        movi @t1, 0x000C2238
        t0:32 = mem32[lim + 0 * abi.Cell.SIZE + abi.Cell.fg]
        if t0:32 ~= t1:32 then
            tail_invoke .fail_2
        end
        movi @t1, 0x005A646E
        t0:32 = mem32[lim + 0 * abi.Cell.SIZE + abi.Cell.bg]
        if t0:32 ~= t1:32 then
            tail_invoke .fail_2
        end
        t0:32 = mem16[lim + 0 * abi.Cell.SIZE + abi.Cell.attrs]
        if t0:32 ~= abi.ATTR_BOLD | abi.ATTR_UNDERLINE then
            tail_invoke .fail_2
        end

        // col 1: 'B' (4:0 cleared underline, 48:2::90:100:110 kept RGB bg)
        t0:32 = mem32[lim + 1 * abi.Cell.SIZE + abi.Cell.cp]
        if t0:32 ~= 'B' then
            tail_invoke .fail_2
        end
        movi @t1, 0x005A646E
        t0:32 = mem32[lim + 1 * abi.Cell.SIZE + abi.Cell.bg]
        if t0:32 ~= t1:32 then
            tail_invoke .fail_2
        end
        t0:32 = mem16[lim + 1 * abi.Cell.SIZE + abi.Cell.attrs]
        if t0:32 ~= abi.ATTR_BOLD then
            tail_invoke .fail_2
        end

        // col 2: 'C' (256-color fg=196, bg=27)
        t0:32 = mem32[lim + 2 * abi.Cell.SIZE + abi.Cell.cp]
        if t0:32 ~= 'C' then
            tail_invoke .fail_2
        end
        movi @t1, abi.COLOR_TAG_INDEXED | 196
        t0:32 = mem32[lim + 2 * abi.Cell.SIZE + abi.Cell.fg]
        if t0:32 ~= t1:32 then
            tail_invoke .fail_2
        end
        movi @t1, abi.COLOR_TAG_INDEXED | 27
        t0:32 = mem32[lim + 2 * abi.Cell.SIZE + abi.Cell.bg]
        if t0:32 ~= t1:32 then
            tail_invoke .fail_2
        end
        t0:32 = mem16[lim + 2 * abi.Cell.SIZE + abi.Cell.attrs]
        if t0:32 ~= 0 then
            tail_invoke .fail_2
        end

        // col 3..5: UTF-8 box drawing '─', '┌', '┐'
        t1:32 = 0x2500
        t0:32 = mem32[lim + 3 * abi.Cell.SIZE + abi.Cell.cp]
        if t0:32 ~= t1:32 then
            tail_invoke .fail_2
        end
        t1:32 = 0x250C
        t0:32 = mem32[lim + 4 * abi.Cell.SIZE + abi.Cell.cp]
        if t0:32 ~= t1:32 then
            tail_invoke .fail_2
        end
        t1:32 = 0x2510
        t0:32 = mem32[lim + 5 * abi.Cell.SIZE + abi.Cell.cp]
        if t0:32 ~= t1:32 then
            tail_invoke .fail_2
        end

        // col 6..7: CJK '中' (width 2 + continuation width 0)
        t1:32 = 0x4E2D
        t0:32 = mem32[lim + 6 * abi.Cell.SIZE + abi.Cell.cp]
        if t0:32 ~= t1:32 then
            tail_invoke .fail_2
        end
        t0:32 = mem8[lim + 6 * abi.Cell.SIZE + abi.Cell.width]
        if t0:32 ~= 2 then
            tail_invoke .fail_2
        end
        t0:32 = mem32[lim + 7 * abi.Cell.SIZE + abi.Cell.cp]
        if t0:32 ~= 0 then
            tail_invoke .fail_2
        end
        t0:32 = mem8[lim + 7 * abi.Cell.SIZE + abi.Cell.width]
        if t0:32 ~= 0 then
            tail_invoke .fail_2
        end

        // Row 1: xenl wrap test — 80 'X's followed by \r\n should NOT skip row 2!
        // Next char 'Y' lands at row 2, col 0.
        a0 = scr_a
        a1 = 1
        invoke scr.screen_row_ptr
        t0:32 = mem32[res + 0 * abi.Cell.SIZE + abi.Cell.cp]
        if t0:32 ~= 'X' then
            tail_invoke .fail_2
        end
        t0:32 = mem32[res + 79 * abi.Cell.SIZE + abi.Cell.cp]
        if t0:32 ~= 'X' then
            tail_invoke .fail_2
        end

        a0 = scr_a
        a1 = 2
        invoke scr.screen_row_ptr
        t0:32 = mem32[res + 0 * abi.Cell.SIZE + abi.Cell.cp]
        if t0:32 ~= 'Y' then
            tail_invoke .fail_2
        end

        // Verify we left alt screen cleanly and restored primary cursor & pen
        t0:32 = mem32[scr_a + scr.Screen.modes]
        t0:32 &= scr.SCREEN_MODE_ALT
        if t0:32 ~= 0 then
            tail_invoke .fail_2
        end

        // ====================================================================
        // Test 3: CSI 6 n (CPR), CSI c (DA1), CSI 5 n (DSR OK)
        // ====================================================================
        a0 = scr_a
        invoke scr.screen_reset
        a0 = vt_a
        invoke vt.vt_init
        t0:32 = 0
        mem32[scr_a + scr.Screen.reply_len] = t0

        // Move cursor to (12, 34) 1-based -> (11, 33) 0-based, then CSI 6 n
        a0 = vt_a
        a1 = scr_a
        addr.near @a2, seq_cpr
        addr.near @a3, seq_cpr_end
        a3 -= a2
        invoke vt.vt_feed

        t0:32 = mem32[scr_a + scr.Screen.reply_len]
        if t0:32 ~= 8 then
            tail_invoke .fail_3
        end
        cur:32 = 0
        addr.near @a2, exp_cpr
        a4 = scr_a
        a4 += scr.Screen.reply_buf
        while cur:32 <u 8 do
            t0:32 = mem8[a2 + cur]
            t1:32 = mem8[a4 + cur]
            if t1:32 ~= t0:32 then
                tail_invoke .fail_3
            end
            cur:32 += 1
        end

        // DA1
        t0:32 = 0
        mem32[scr_a + scr.Screen.reply_len] = t0
        a0 = vt_a
        a1 = scr_a
        addr.near @a2, seq_da1
        addr.near @a3, seq_da1_end
        a3 -= a2
        invoke vt.vt_feed

        t0:32 = mem32[scr_a + scr.Screen.reply_len]
        if t0:32 ~= 9 then
            tail_invoke .fail_3
        end
        cur:32 = 0
        addr.near @a2, exp_da1
        a4 = scr_a
        a4 += scr.Screen.reply_buf
        while cur:32 <u 9 do
            t0:32 = mem8[a2 + cur]
            t1:32 = mem8[a4 + cur]
            if t1:32 ~= t0:32 then
                tail_invoke .fail_3
            end
            cur:32 += 1
        end

        // DSR 5
        t0:32 = 0
        mem32[scr_a + scr.Screen.reply_len] = t0
        a0 = vt_a
        a1 = scr_a
        addr.near @a2, seq_dsr5
        addr.near @a3, seq_dsr5_end
        a3 -= a2
        invoke vt.vt_feed

        t0:32 = mem32[scr_a + scr.Screen.reply_len]
        if t0:32 ~= 4 then
            tail_invoke .fail_3
        end
        cur:32 = 0
        addr.near @a2, exp_dsr5
        a4 = scr_a
        a4 += scr.Screen.reply_buf
        while cur:32 <u 4 do
            t0:32 = mem8[a2 + cur]
            t1:32 = mem8[a4 + cur]
            if t1:32 ~= t0:32 then
                tail_invoke .fail_3
            end
            cur:32 += 1
        end

        // ====================================================================
        // Test 4: DECSCUSR (\x1b[6 q -> BEAM, \x1b[4 q -> UNDERLINE, \x1b[2 q -> BLOCK)
        // ====================================================================
        a0 = vt_a
        a1 = scr_a
        addr.near @a2, seq_beam
        addr.near @a3, seq_beam_end
        a3 -= a2
        invoke vt.vt_feed
        t0:32 = mem8[scr_a + scr.Screen.cursor_style]
        if t0:32 ~= abi.CURSOR_BEAM then
            tail_invoke .fail_4
        end

        a0 = vt_a
        a1 = scr_a
        addr.near @a2, seq_underline
        addr.near @a3, seq_underline_end
        a3 -= a2
        invoke vt.vt_feed
        t0:32 = mem8[scr_a + scr.Screen.cursor_style]
        if t0:32 ~= abi.CURSOR_UNDERLINE then
            tail_invoke .fail_4
        end

        a0 = vt_a
        a1 = scr_a
        addr.near @a2, seq_block
        addr.near @a3, seq_block_end
        a3 -= a2
        invoke vt.vt_feed
        t0:32 = mem8[scr_a + scr.Screen.cursor_style]
        if t0:32 ~= abi.CURSOR_BLOCK then
            tail_invoke .fail_4
        end

        // ====================================================================
        // Test 5: DEC Special Graphics Charset (\x1b(0qjk\x1b(Bq)
        // ====================================================================
        a0 = scr_a
        invoke scr.screen_reset
        a0 = vt_a
        invoke vt.vt_init

        a0 = vt_a
        a1 = scr_a
        addr.near @a2, seq_dec_gfx
        addr.near @a3, seq_dec_gfx_end
        a3 -= a2
        invoke vt.vt_feed

        a0 = scr_a
        a1 = 0
        invoke scr.screen_row_ptr
        lim = res
        t1:32 = 0x2500
        t0:32 = mem32[lim + 0 * abi.Cell.SIZE + abi.Cell.cp]
        if t0:32 ~= t1:32 then
            tail_invoke .fail_5
        end
        t1:32 = 0x2518
        t0:32 = mem32[lim + 1 * abi.Cell.SIZE + abi.Cell.cp]
        if t0:32 ~= t1:32 then
            tail_invoke .fail_5
        end
        t1:32 = 0x2510
        t0:32 = mem32[lim + 2 * abi.Cell.SIZE + abi.Cell.cp]
        if t0:32 ~= t1:32 then
            tail_invoke .fail_5
        end
        t0:32 = mem32[lim + 3 * abi.Cell.SIZE + abi.Cell.cp]
        if t0:32 ~= 'q' then
            tail_invoke .fail_5
        end

        // ====================================================================
        // Test 6: DECSTBM CUU/CUD margin clamping, OSC ST, CAN abort, DECSET/DECRST
        // ====================================================================
        a0 = scr_a
        invoke scr.screen_reset
        a0 = vt_a
        invoke vt.vt_init

        a0 = vt_a
        a1 = scr_a
        addr.near @a2, seq_margins_cuu
        addr.near @a3, seq_margins_cuu_end
        a3 -= a2
        invoke vt.vt_feed
        t0:32 = mem32[scr_a + scr.Screen.cur_row]
        if t0:32 ~= 4 then
            tail_invoke .fail_6
        end

        a0 = vt_a
        a1 = scr_a
        addr.near @a2, seq_margins_cud
        addr.near @a3, seq_margins_cud_end
        a3 -= a2
        invoke vt.vt_feed
        t0:32 = mem32[scr_a + scr.Screen.cur_row]
        if t0:32 ~= 9 then
            tail_invoke .fail_6
        end

        // OSC 0 terminated by ST (ESC \) + DECSET ?1h ?2004h ?25l + CAN abort
        a0 = vt_a
        a1 = scr_a
        addr.near @a2, seq_osc_st_modes
        addr.near @a3, seq_osc_st_modes_end
        a3 -= a2
        invoke vt.vt_feed

        t0:32 = mem32[scr_a + scr.Screen.title_len]
        if t0:32 ~= 2 then
            tail_invoke .fail_6
        end
        t0:32 = mem8[scr_a + scr.Screen.title]
        if t0:32 ~= 'O' then
            tail_invoke .fail_6
        end
        t0:32 = mem8[scr_a + scr.Screen.title + 1]
        if t0:32 ~= 'K' then
            tail_invoke .fail_6
        end

        t1:32 = mem32[scr_a + scr.Screen.modes]
        t0:32 = t1:32
        t0:32 &= scr.SCREEN_MODE_DECCKM
        if t0:32 == 0 then
            tail_invoke .fail_6
        end
        t0:32 = t1:32
        t0:32 &= scr.SCREEN_MODE_BRACKETED_PASTE
        if t0:32 == 0 then
            tail_invoke .fail_6
        end
        t0:32 = t1:32
        t0:32 &= scr.SCREEN_MODE_CURSOR_VISIBLE
        if t0:32 ~= 0 then
            tail_invoke .fail_6
        end

        // ====================================================================
        // Test 7: Short 5-field colon truecolor followed by ;1 bold attribute
        //   \x1b[0;48:2:200:100:50;1mZ  -> bg=(200,100,50) AND ATTR_BOLD set!
        //   \x1b[0;48:2::200:100:50;1mW -> bg=(200,100,50) AND ATTR_BOLD set!
        // ====================================================================
        a0 = scr_a
        invoke scr.screen_reset
        a0 = vt_a
        invoke vt.vt_init

        a0 = vt_a
        a1 = scr_a
        addr.near @a2, t7_seq
        addr.near @a3, t7_seq_end
        a3 -= a2
        invoke vt.vt_feed

        a0 = scr_a
        a1 = 0
        invoke scr.screen_row_ptr
        lim = res

        t0:32 = mem32[lim + abi.Cell.cp]
        if t0:32 ~= 'Z' then
            tail_invoke .fail_6
        end
        movi @t1, 0x00C86432
        t0:32 = mem32[lim + abi.Cell.bg]
        if t0:32 ~= t1:32 then
            tail_invoke .fail_6
        end
        t0:32 = mem16[lim + abi.Cell.attrs]
        t0:32 &= abi.ATTR_BOLD
        if t0:32 == 0 then
            tail_invoke .fail_6
        end

        t0:32 = mem32[lim + 16 + abi.Cell.cp]
        if t0:32 ~= 'W' then
            tail_invoke .fail_6
        end
        movi @t1, 0x00C86432
        t0:32 = mem32[lim + 16 + abi.Cell.bg]
        if t0:32 ~= t1:32 then
            tail_invoke .fail_6
        end
        t0:32 = mem16[lim + 16 + abi.Cell.attrs]
        t0:32 &= abi.ATTR_BOLD
        if t0:32 == 0 then
            tail_invoke .fail_6
        end

        // Clean up screens
        a0 = scr_a
        invoke scr.screen_destroy
        a0 = scr_b
        invoke scr.screen_destroy

        // PASS
        a0 = abi.STDOUT
        addr.near @a1, msg_pass
        addr.near @a2, msg_pass_end
        a2 -= a1
        invoke linux.sys_write_all
        a0 = 0
        invoke linux.sys_exit_group

    .fail_1:
        cur = 1
        tail_invoke .fail_out
    .fail_2:
        cur = 2
        tail_invoke .fail_out
    .fail_3:
        cur = 3
        tail_invoke .fail_out
    .fail_4:
        cur = 4
        tail_invoke .fail_out
    .fail_5:
        cur = 5
        tail_invoke .fail_out
    .fail_6:
        cur = 6
    .fail_out:
        a0 = abi.STDERR
        addr.near @a1, msg_fail
        addr.near @a2, msg_fail_end
        a2 -= a1
        invoke linux.sys_write_all
        a0 = cur
        invoke linux.sys_exit_group
    end

emit linux.text
emit unicode.text
emit scr.text
emit vt.text

align 16
// Rich golden fixture for Test 1 (Bulk vs 1-byte streaming equivalence)
fixture_start:
    // 24-bit truecolor fg (semicolon) + ITU colon bg (mixed ; ) + bold + curly underline (4:3) -> 'A'
    byte 0x1B, "[38;2;12;34;56;48:2::90;100;110;1;4:3mA"
    // ITU colon bg (pure :) + clear underline (4:0) -> 'B'
    byte 0x1B, "[48:2::90:100:110;4:0mB"
    // Reset + 256-color fg=196, bg=27 -> 'C'
    byte 0x1B, "[0;38;5;196;48;5;27mC"
    // Reset + UTF-8 3-byte box drawing '─' (E2 94 80), '┌' (E2 94 8C), '┐' (E2 94 90)
    byte 0x1B, "[0m", 0xE2, 0x94, 0x80, 0xE2, 0x94, 0x8C, 0xE2, 0x94, 0x90
    // CJK wide char '中' (E4 B8 AD)
    byte 0xE4, 0xB8, 0xAD
    // Move to row 2 (1-based) col 1, write 80 'X's (xenl pending wrap) + \r\n + 'Y'
    byte 0x1B, "[2;1H"
    byte "XXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXX"
    byte "XXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXX"
    byte 0x0D, 0x0A, "Y"
    // DECSTBM rows 4..8, move to row 8, newline scrolls region, reset margins
    byte 0x1B, "[4;8r", 0x1B, "[4;1HM1", 0x1B, "[8;1HM5", 0x0A, "M6", 0x1B, "[r"
    // Save cursor & enter alt screen (?1049h), ESC 7, write on alt, ESC 8, leave alt (?1049l)
    byte 0x1B, "[10;5H", 0x1B, "[?1049h", 0x1B, "7", "ALT", 0x1B, "8", 0x1B, "[?1049l"
    // DCS discard until ST (ESC \)
    byte 0x1B, "P+q544E", 0x1B, "\\"
    // OSC 2 title terminated by BEL
    byte 0x1B, "]2;rotom-shell", 0x07
fixture_end:

exp_title:        byte "rotom-shell", 0

seq_cpr:          byte 0x1B, "[12;34H", 0x1B, "[6n"
seq_cpr_end:
exp_cpr:          byte 0x1B, "[12;34R"

seq_da1:          byte 0x1B, "[c"
seq_da1_end:
exp_da1:          byte 0x1B, "[?62;22c"

seq_dsr5:         byte 0x1B, "[5n"
seq_dsr5_end:
exp_dsr5:         byte 0x1B, "[0n"

seq_beam:         byte 0x1B, "[6 q"
seq_beam_end:
seq_underline:    byte 0x1B, "[4 q"
seq_underline_end:
seq_block:        byte 0x1B, "[2 q"
seq_block_end:

seq_dec_gfx:      byte 0x1B, "(0qjk", 0x1B, "(Bq"
seq_dec_gfx_end:

seq_margins_cuu:  byte 0x1B, "[5;10r", 0x1B, "[6;1H", 0x1B, "[20A"
seq_margins_cuu_end:
seq_margins_cud:  byte 0x1B, "[20B"
seq_margins_cud_end:

seq_osc_st_modes: byte 0x1B, "]0;OK", 0x1B, "\\", 0x1B, "[?1;2004h", 0x1B, "[?25l", 0x1B, "[99", 0x18
seq_osc_st_modes_end:

msg_pass:         byte "PASS test_vt (streaming-equiv + SGR-RGB/ITU + UTF8/CJK + xenl + DECSTBM + alt + OSC + CPR/DA1 + DECSCUSR + DEC-gfx)\n"
msg_pass_end:
msg_fail:         byte "FAIL test_vt\n"
msg_fail_end:
t7_seq:           byte 0x1B, "[0;48:2:200:100:50;1mZ", 0x1B, "[0;48:2::200:100:50;1mW"
t7_seq_end:

align 0x1000
text_end:

region bss, address=text_end
g_scr_a: reserve u8[scr.Screen.SIZE], align=16
g_scr_b: reserve u8[scr.Screen.SIZE], align=16
g_vt_a:  reserve u8[vt.VtParser.SIZE], align=16
g_vt_b:  reserve u8[vt.VtParser.SIZE], align=16
bss_end: reserve u8[0], align=16
end
