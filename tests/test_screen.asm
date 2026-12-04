// tests/test_screen.asm — Unit Tests for src/screen.asm
bits 64
org 0x400000

import "abi.asm" as abi
import "linux.asm" as linux
import "screen.asm" as scr

ehdr:
    emit abi.elf64_wx_header(entry=_start, base=ehdr, rx_size=text_end - ehdr, rw_off=text_end - ehdr, rw_vaddr=text_end, rw_filesz=0, rw_memsz=bss_end - text_end)

contract _start
    inputs    none
    outputs   none
    clobbers  rax, rbx, rcx, rdx, rsi, rdi, r8..r15, flags
    stack_max 1024
    noreturn
end

align 16
_start:
    lea r12, [g_scr]                    // r12 = Screen* throughout tests

    // ========================================================================
    // Test 1: screen_init(80, 24) & defaults & clear_dirty
    // ========================================================================
    mov rdi, r12
    mov esi, 80
    mov edx, 24
    call scr.screen_init
    test rax, rax
    jnz .fail_1

    cmp dword [r12 + scr.Screen.cols], 80
    jne .fail_1
    cmp dword [r12 + scr.Screen.rows], 24
    jne .fail_1
    cmp dword [r12 + scr.Screen.scroll_top], 0
    jne .fail_1
    cmp dword [r12 + scr.Screen.scroll_bot], 23
    jne .fail_1
    cmp dword [r12 + scr.Screen.full_dirty], 1
    jne .fail_1
    mov eax, dword [r12 + scr.Screen.modes]
    cmp eax, scr.SCREEN_MODE_DECAWM | scr.SCREEN_MODE_CURSOR_VISIBLE
    jne .fail_1

    // Initial cell (0,0) must be space with COLOR_DEFAULT
    mov rdi, r12
    xor esi, esi
    call scr.screen_row_ptr
    cmp dword [rax + abi.Cell.cp], ' '
    jne .fail_1
    cmp dword [rax + abi.Cell.fg], abi.COLOR_DEFAULT
    jne .fail_1
    cmp dword [rax + abi.Cell.bg], abi.COLOR_DEFAULT
    jne .fail_1
    cmp byte [rax + abi.Cell.width], 1
    jne .fail_1

    mov rdi, r12
    call scr.screen_clear_dirty
    cmp dword [r12 + scr.Screen.full_dirty], 0
    jne .fail_1

    // ========================================================================
    // Test 2: put_char + xenl pending wrap at col 79 + wide char wrap
    // ========================================================================
    xor r13d, r13d
.t2_fill:
    cmp r13d, 80
    jae .t2_check_xenl
    mov rdi, r12
    mov esi, 'A'
    mov edx, 1
    call scr.screen_put_char
    add r13d, 1
    jmp .t2_fill

.t2_check_xenl:
    // After 80 chars on 80-col screen: cur_row=0, cur_col=79, wrap_pending=1
    cmp dword [r12 + scr.Screen.cur_row], 0
    jne .fail_2
    cmp dword [r12 + scr.Screen.cur_col], 79
    jne .fail_2
    cmp byte [r12 + scr.Screen.wrap_pending], 1
    jne .fail_2
    cmp byte [r12 + scr.Screen.dirty_rows], 1
    jne .fail_2

    // Row 1 col 0 must still be space
    mov rdi, r12
    mov esi, 1
    call scr.screen_row_ptr
    cmp dword [rax + abi.Cell.cp], ' '
    jne .fail_2

    // Next char 'B' must wrap to (1, 0) and advance cursor to (1, 1)
    mov rdi, r12
    mov esi, 'B'
    mov edx, 1
    call scr.screen_put_char
    cmp dword [r12 + scr.Screen.cur_row], 1
    jne .fail_2
    cmp dword [r12 + scr.Screen.cur_col], 1
    jne .fail_2
    cmp byte [r12 + scr.Screen.wrap_pending], 0
    jne .fail_2

    mov rdi, r12
    mov esi, 1
    call scr.screen_row_ptr
    cmp dword [rax + abi.Cell.cp], 'B'
    jne .fail_2

    // Wide char at col 79 must wrap to (2, 0) and write continuation cell at (2, 1)
    mov rdi, r12
    mov esi, 1
    mov edx, 79
    call scr.screen_set_cursor
    mov rdi, r12
    mov esi, 0x4E2D                     // CJK '中'
    mov edx, 2
    call scr.screen_put_char
    cmp dword [r12 + scr.Screen.cur_row], 2
    jne .fail_2
    cmp dword [r12 + scr.Screen.cur_col], 2
    jne .fail_2
    mov rdi, r12
    mov esi, 2
    call scr.screen_row_ptr
    cmp dword [rax + abi.Cell.cp], 0x4E2D
    jne .fail_2
    cmp byte [rax + abi.Cell.width], 2
    jne .fail_2
    cmp dword [rax + abi.Cell.SIZE + abi.Cell.cp], 0
    jne .fail_2
    cmp byte [rax + abi.Cell.SIZE + abi.Cell.width], 0
    jne .fail_2

    // ========================================================================
    // Test 3: Full-screen scroll pushes to history & screen_scroll_view retrieves
    // ========================================================================
    mov rdi, r12
    call scr.screen_reset

    // Put '0', '1', '2' at (0,0), (1,0), (2,0)
    mov rdi, r12
    xor esi, esi
    xor edx, edx
    call scr.screen_set_cursor
    mov rdi, r12
    mov esi, '0'
    mov edx, 1
    call scr.screen_put_char

    mov rdi, r12
    mov esi, 1
    xor edx, edx
    call scr.screen_set_cursor
    mov rdi, r12
    mov esi, '1'
    mov edx, 1
    call scr.screen_put_char

    mov rdi, r12
    mov esi, 2
    xor edx, edx
    call scr.screen_set_cursor
    mov rdi, r12
    mov esi, '2'
    mov edx, 1
    call scr.screen_put_char

    // Scroll up 2 lines via screen_newline at bottom row
    mov rdi, r12
    mov esi, 23
    xor edx, edx
    call scr.screen_set_cursor
    mov rdi, r12
    call scr.screen_newline
    mov rdi, r12
    call scr.screen_newline

    cmp dword [r12 + scr.Screen.hist_count], 2
    jne .fail_3
    cmp dword [r12 + scr.Screen.scroll_offset], 0
    jne .fail_3

    // Live visible row 0 should now be '2'
    mov rdi, r12
    xor esi, esi
    call scr.screen_row_ptr
    cmp dword [rax + abi.Cell.cp], '2'
    jne .fail_3

    // Scroll viewport UP +2 into history
    mov rdi, r12
    mov esi, 2
    call scr.screen_scroll_view
    cmp dword [r12 + scr.Screen.scroll_offset], 2
    jne .fail_3

    // Now visible row 0 = '0', row 1 = '1', row 2 = '2'
    mov rdi, r12
    xor esi, esi
    call scr.screen_row_ptr
    cmp dword [rax + abi.Cell.cp], '0'
    jne .fail_3

    mov rdi, r12
    mov esi, 1
    call scr.screen_row_ptr
    cmp dword [rax + abi.Cell.cp], '1'
    jne .fail_3

    mov rdi, r12
    mov esi, 2
    call scr.screen_row_ptr
    cmp dword [rax + abi.Cell.cp], '2'
    jne .fail_3

    // Scroll back down to live
    mov rdi, r12
    mov esi, -5                         // should clamp to 0
    call scr.screen_scroll_view
    cmp dword [r12 + scr.Screen.scroll_offset], 0
    jne .fail_3

    // ========================================================================
    // Test 4: DECSTBM scroll margins [4..9] — never touches outside or history
    // ========================================================================
    // Tag every row r=0..23 with 'a' + r at col 0
    xor r13d, r13d
.t4_tag:
    cmp r13d, 24
    jae .t4_set_margins
    mov rdi, r12
    mov esi, r13d
    xor edx, edx
    call scr.screen_set_cursor
    mov rdi, r12
    lea esi, [r13d + 'a']
    mov edx, 1
    call scr.screen_put_char
    add r13d, 1
    jmp .t4_tag

.t4_set_margins:
    mov r14d, dword [r12 + scr.Screen.hist_count]   // save hist_count (should be 2)
    mov rdi, r12
    mov esi, 4
    mov edx, 9
    call scr.screen_set_margins
    cmp dword [r12 + scr.Screen.scroll_top], 4
    jne .fail_4
    cmp dword [r12 + scr.Screen.scroll_bot], 9
    jne .fail_4
    cmp dword [r12 + scr.Screen.cur_row], 0
    jne .fail_4
    cmp dword [r12 + scr.Screen.cur_col], 0
    jne .fail_4

    // Scroll up 2 inside margins [4..9]
    mov rdi, r12
    mov esi, 2
    call scr.screen_scroll_up

    // hist_count MUST NOT change!
    cmp dword [r12 + scr.Screen.hist_count], r14d
    jne .fail_4

    // Rows 0..3 untouched ('a'..'d')
    mov rdi, r12
    xor esi, esi
    call scr.screen_row_ptr
    cmp dword [rax + abi.Cell.cp], 'a'
    jne .fail_4
    mov rdi, r12
    mov esi, 3
    call scr.screen_row_ptr
    cmp dword [rax + abi.Cell.cp], 'd'
    jne .fail_4

    // Row 4 now has old row 6 ('g'), row 7 has old row 9 ('j'), rows 8..9 blank
    mov rdi, r12
    mov esi, 4
    call scr.screen_row_ptr
    cmp dword [rax + abi.Cell.cp], 'g'
    jne .fail_4
    mov rdi, r12
    mov esi, 7
    call scr.screen_row_ptr
    cmp dword [rax + abi.Cell.cp], 'j'
    jne .fail_4
    mov rdi, r12
    mov esi, 8
    call scr.screen_row_ptr
    cmp dword [rax + abi.Cell.cp], ' '
    jne .fail_4
    mov rdi, r12
    mov esi, 9
    call scr.screen_row_ptr
    cmp dword [rax + abi.Cell.cp], ' '
    jne .fail_4

    // Rows 10..23 untouched ('k'..'x')
    mov rdi, r12
    mov esi, 10
    call scr.screen_row_ptr
    cmp dword [rax + abi.Cell.cp], 'k'
    jne .fail_4
    mov rdi, r12
    mov esi, 23
    call scr.screen_row_ptr
    cmp dword [rax + abi.Cell.cp], 'x'
    jne .fail_4

    // Scroll down 1 inside margins via reverse_index at scroll_top (row 4)
    mov rdi, r12
    mov esi, 4
    xor edx, edx
    call scr.screen_set_cursor
    mov rdi, r12
    call scr.screen_reverse_index
    mov rdi, r12
    mov esi, 4
    call scr.screen_row_ptr
    cmp dword [rax + abi.Cell.cp], ' '
    jne .fail_4
    mov rdi, r12
    mov esi, 5
    call scr.screen_row_ptr
    cmp dword [rax + abi.Cell.cp], 'g'
    jne .fail_4
    // Row 10 still 'k'
    mov rdi, r12
    mov esi, 10
    call scr.screen_row_ptr
    cmp dword [rax + abi.Cell.cp], 'k'
    jne .fail_4

    // insert_lines outside margins (row 2) must be a no-op
    mov rdi, r12
    mov esi, 2
    xor edx, edx
    call scr.screen_set_cursor
    mov rdi, r12
    mov esi, 1
    call scr.screen_insert_lines
    mov rdi, r12
    mov esi, 2
    call scr.screen_row_ptr
    cmp dword [rax + abi.Cell.cp], 'c'
    jne .fail_4

    // ========================================================================
    // Test 5: ?1049h Alt screen + independent save_cursor + ?1049l restore
    // ========================================================================
    mov rdi, r12
    call scr.screen_reset

    mov dword [r12 + scr.Screen.pen_fg], 0x00AABBCC
    mov rdi, r12
    mov esi, 5
    mov edx, 12
    call scr.screen_set_cursor
    mov rdi, r12
    mov esi, 'P'
    mov edx, 1
    call scr.screen_put_char            // primary cursor now (5, 13)

    // Enter alt screen (?1049h)
    mov rdi, r12
    call scr.screen_enter_alt
    test dword [r12 + scr.Screen.modes], scr.SCREEN_MODE_ALT
    jz .fail_5
    cmp dword [r12 + scr.Screen.cur_row], 0
    jne .fail_5
    cmp dword [r12 + scr.Screen.cur_col], 0
    jne .fail_5

    // Alt screen row 5 col 12 must be blank (not 'P')
    mov rdi, r12
    mov esi, 5
    call scr.screen_row_ptr
    cmp dword [rax + 12 * abi.Cell.SIZE + abi.Cell.cp], ' '
    jne .fail_5

    // Write 'X' on alt screen and use save_cursor/restore_cursor inside alt
    mov rdi, r12
    mov esi, 10
    mov edx, 20
    call scr.screen_set_cursor
    mov dword [r12 + scr.Screen.pen_fg], 0x00FF0000
    mov rdi, r12
    call scr.screen_save_cursor         // saves into save_alt!

    mov rdi, r12
    mov esi, 2
    mov edx, 3
    call scr.screen_set_cursor
    mov rdi, r12
    mov esi, 'X'
    mov edx, 1
    call scr.screen_put_char

    mov rdi, r12
    call scr.screen_restore_cursor
    cmp dword [r12 + scr.Screen.cur_row], 10
    jne .fail_5
    cmp dword [r12 + scr.Screen.cur_col], 20
    jne .fail_5

    // Leave alt screen (?1049l) -> must restore exact primary content & cursor!
    mov rdi, r12
    call scr.screen_leave_alt
    test dword [r12 + scr.Screen.modes], scr.SCREEN_MODE_ALT
    jnz .fail_5
    cmp dword [r12 + scr.Screen.cur_row], 5
    jne .fail_5
    cmp dword [r12 + scr.Screen.cur_col], 13
    jne .fail_5
    cmp dword [r12 + scr.Screen.pen_fg], 0x00AABBCC
    jne .fail_5

    mov rdi, r12
    mov esi, 5
    call scr.screen_row_ptr
    cmp dword [rax + 12 * abi.Cell.SIZE + abi.Cell.cp], 'P'
    jne .fail_5

    // ========================================================================
    // Test 6: BCE erase (EL, ECH, ICH, DCH, ED mode 3)
    // ========================================================================
    mov rdi, r12
    call scr.screen_reset

    mov rdi, r12
    mov esi, 'A'
    mov edx, 1
    call scr.screen_put_char
    mov rdi, r12
    mov esi, 'B'
    mov edx, 1
    call scr.screen_put_char
    mov rdi, r12
    mov esi, 'C'
    mov edx, 1
    call scr.screen_put_char
    mov rdi, r12
    mov esi, 'D'
    mov edx, 1
    call scr.screen_put_char
    mov rdi, r12
    mov esi, 'E'
    mov edx, 1
    call scr.screen_put_char

    // Set BCE bg and erase from col 2 to EOL
    mov dword [r12 + scr.Screen.pen_bg], 0x00112233
    mov rdi, r12
    xor esi, esi
    mov edx, 2
    call scr.screen_set_cursor
    mov rdi, r12
    xor esi, esi                        // mode 0 = cursor..eol
    call scr.screen_erase_line

    mov rdi, r12
    xor esi, esi
    call scr.screen_row_ptr
    cmp dword [rax + 0 * abi.Cell.SIZE + abi.Cell.cp], 'A'
    jne .fail_6
    cmp dword [rax + 1 * abi.Cell.SIZE + abi.Cell.cp], 'B'
    jne .fail_6
    cmp dword [rax + 2 * abi.Cell.SIZE + abi.Cell.cp], ' '
    jne .fail_6
    cmp dword [rax + 2 * abi.Cell.SIZE + abi.Cell.bg], 0x00112233
    jne .fail_6
    cmp dword [rax + 79 * abi.Cell.SIZE + abi.Cell.bg], 0x00112233
    jne .fail_6

    // Test ICH + DCH on row 0: insert 2 at col 1 -> 'A', ' ', ' ', 'B'
    mov rdi, r12
    xor esi, esi
    mov edx, 1
    call scr.screen_set_cursor
    mov rdi, r12
    mov esi, 2
    call scr.screen_insert_chars
    mov rdi, r12
    xor esi, esi
    call scr.screen_row_ptr
    cmp dword [rax + 0 * abi.Cell.SIZE + abi.Cell.cp], 'A'
    jne .fail_6
    cmp dword [rax + 1 * abi.Cell.SIZE + abi.Cell.cp], ' '
    jne .fail_6
    cmp dword [rax + 1 * abi.Cell.SIZE + abi.Cell.bg], 0x00112233
    jne .fail_6
    cmp dword [rax + 3 * abi.Cell.SIZE + abi.Cell.cp], 'B'
    jne .fail_6

    // Delete 2 at col 1 -> back to 'A', 'B'
    mov rdi, r12
    mov esi, 2
    call scr.screen_delete_chars
    mov rdi, r12
    xor esi, esi
    call scr.screen_row_ptr
    cmp dword [rax + 1 * abi.Cell.SIZE + abi.Cell.cp], 'B'
    jne .fail_6

    // ========================================================================
    // Test 7: screen_resize (80x24 -> 100x30 -> 40x12) preserves cells & history
    // ========================================================================
    mov rdi, r12
    call scr.screen_reset

    // Push 3 lines into history: 'H', 'I', 'J'
    mov rdi, r12
    mov esi, 'H'
    mov edx, 1
    call scr.screen_put_char
    mov rdi, r12
    mov esi, 1
    xor edx, edx
    call scr.screen_set_cursor
    mov rdi, r12
    mov esi, 'I'
    mov edx, 1
    call scr.screen_put_char
    mov rdi, r12
    mov esi, 2
    xor edx, edx
    call scr.screen_set_cursor
    mov rdi, r12
    mov esi, 'J'
    mov edx, 1
    call scr.screen_put_char
    mov rdi, r12
    mov esi, 3
    call scr.screen_scroll_up           // hist_count == 3

    // Put 'R' at (0, 0) and 'Z' at (10, 35)
    mov rdi, r12
    xor esi, esi
    xor edx, edx
    call scr.screen_set_cursor
    mov rdi, r12
    mov esi, 'R'
    mov edx, 1
    call scr.screen_put_char

    mov rdi, r12
    mov esi, 10
    mov edx, 35
    call scr.screen_set_cursor
    mov rdi, r12
    mov esi, 'Z'
    mov edx, 1
    call scr.screen_put_char

    // Set cursor to (20, 70)
    mov rdi, r12
    mov esi, 20
    mov edx, 70
    call scr.screen_set_cursor

    // Grow: 80x24 -> 100x30
    mov rdi, r12
    mov esi, 100
    mov edx, 30
    call scr.screen_resize
    test rax, rax
    jnz .fail_7
    cmp dword [r12 + scr.Screen.cols], 100
    jne .fail_7
    cmp dword [r12 + scr.Screen.rows], 30
    jne .fail_7
    cmp dword [r12 + scr.Screen.hist_count], 3
    jne .fail_7

    mov rdi, r12
    xor esi, esi
    call scr.screen_row_ptr
    cmp dword [rax + abi.Cell.cp], 'R'
    jne .fail_7
    cmp dword [rax + 99 * abi.Cell.SIZE + abi.Cell.cp], ' '
    jne .fail_7

    mov rdi, r12
    mov esi, 10
    call scr.screen_row_ptr
    cmp dword [rax + 35 * abi.Cell.SIZE + abi.Cell.cp], 'Z'
    jne .fail_7

    // Verify history survived grow
    mov rdi, r12
    mov esi, 3
    call scr.screen_scroll_view
    mov rdi, r12
    xor esi, esi
    call scr.screen_row_ptr
    cmp dword [rax + abi.Cell.cp], 'H'
    jne .fail_7

    // Shrink: 100x30 -> 40x12
    mov rdi, r12
    mov esi, 40
    mov edx, 12
    call scr.screen_resize
    test rax, rax
    jnz .fail_7
    cmp dword [r12 + scr.Screen.cols], 40
    jne .fail_7
    cmp dword [r12 + scr.Screen.rows], 12
    jne .fail_7
    // Cursor (20, 70) must be clamped to (11, 39)
    cmp dword [r12 + scr.Screen.cur_row], 11
    jne .fail_7
    cmp dword [r12 + scr.Screen.cur_col], 39
    jne .fail_7

    mov rdi, r12
    xor esi, esi
    call scr.screen_row_ptr
    cmp dword [rax + abi.Cell.cp], 'R'
    jne .fail_7
    mov rdi, r12
    mov esi, 10
    call scr.screen_row_ptr
    cmp dword [rax + 35 * abi.Cell.SIZE + abi.Cell.cp], 'Z'
    jne .fail_7

    // ========================================================================
    // Test 8: title sanitization & reply buffer & destroy
    // ========================================================================
    mov rdi, r12
    lea rsi, [raw_title]
    mov edx, raw_title_end - raw_title
    call scr.screen_set_title
    cmp dword [r12 + scr.Screen.title_dirty], 1
    jne .fail_8
    cmp dword [r12 + scr.Screen.title_len], 5
    jne .fail_8
    lea rdi, [r12 + scr.Screen.title]
    lea rsi, [exp_title]
    call linux.cstr_eq
    cmp rax, 1
    jne .fail_8

    mov rdi, r12
    lea rsi, [exp_title]
    mov edx, 5
    call scr.screen_push_reply
    cmp dword [r12 + scr.Screen.reply_len], 5
    jne .fail_8

    // Destroy unmaps cleanly and zeroes pointers
    mov rdi, r12
    call scr.screen_destroy
    cmp qword [r12 + scr.Screen.pri_cells], 0
    jne .fail_8
    cmp qword [r12 + scr.Screen.alt_cells], 0
    jne .fail_8

    // PASS!
    mov edi, abi.STDOUT
    lea rsi, [msg_pass]
    mov rdx, msg_pass_end - msg_pass
    call linux.sys_write_all
    xor edi, edi
    call linux.sys_exit_group

.fail_1:
    mov edi, 1
    jmp .fail_out
.fail_2:
    mov edi, 2
    jmp .fail_out
.fail_3:
    mov edi, 3
    jmp .fail_out
.fail_4:
    mov edi, 4
    jmp .fail_out
.fail_5:
    mov edi, 5
    jmp .fail_out
.fail_6:
    mov edi, 6
    jmp .fail_out
.fail_7:
    mov edi, 7
    jmp .fail_out
.fail_8:
    mov edi, 8
.fail_out:
    mov rbx, rdi
    mov edi, abi.STDERR
    lea rsi, [msg_fail]
    mov rdx, msg_fail_end - msg_fail
    call linux.sys_write_all
    mov rdi, rbx
    call linux.sys_exit_group

emit linux.text
emit scr.text

align 16
raw_title:     byte 0x1B, "Rot", 0x07, "om", 0x7F
raw_title_end:
exp_title:     byte "Rotom", 0
msg_pass:      byte "PASS test_screen (grid + xenl + scrollback + DECSTBM + alt + BCE + resize)\n"
msg_pass_end:
msg_fail:      byte "FAIL test_screen\n"
msg_fail_end:

align 0x1000
text_end:

region bss, address=text_end
g_scr:   reserve u8[scr.Screen.SIZE], align=16
bss_end: reserve u8[0], align=16
end
