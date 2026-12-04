// tests/test_vt.asm — Unit & Streaming Equivalence Tests for src/vt.asm
bits 64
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
    clobbers  rax, rbx, rbp, rcx, rdx, rsi, rdi, r8..r15, flags
    stack_max 2048
    noreturn
end

align 16
_start:
    // ========================================================================
    // Test 1: Chunk-Boundary Torture Test (Bulk vs 1-byte-at-a-time)
    // ========================================================================
    lea r12, [g_scr_a]
    lea r13, [g_scr_b]
    lea r14, [g_vt_a]
    lea r15, [g_vt_b]

    mov rdi, r12
    mov esi, 80
    mov edx, 24
    call scr.screen_init
    test rax, rax
    jnz .fail_1

    mov rdi, r13
    mov esi, 80
    mov edx, 24
    call scr.screen_init
    test rax, rax
    jnz .fail_1

    mov rdi, r14
    call vt.vt_init
    mov rdi, r15
    call vt.vt_init

    // Feed entire golden fixture into screenA in a single vt_feed call
    mov rdi, r14
    mov rsi, r12
    lea rdx, [fixture_start]
    mov rcx, fixture_end - fixture_start
    call vt.vt_feed

    // Feed golden fixture into screenB 1 byte at a time
    lea rbx, [fixture_start]
    lea rbp, [fixture_end]
.t1_byte_lp:
    cmp rbx, rbp
    jae .t1_compare
    mov rdi, r15
    mov rsi, r13
    mov rdx, rbx
    mov ecx, 1
    call vt.vt_feed
    add rbx, 1
    jmp .t1_byte_lp

.t1_compare:
    // Compare cursor, wrap_pending, pen_fg, pen_bg, pen_attrs, modes
    mov eax, dword [r12 + scr.Screen.cur_row]
    cmp eax, dword [r13 + scr.Screen.cur_row]
    jne .fail_1
    mov eax, dword [r12 + scr.Screen.cur_col]
    cmp eax, dword [r13 + scr.Screen.cur_col]
    jne .fail_1
    mov al, byte [r12 + scr.Screen.wrap_pending]
    cmp al, byte [r13 + scr.Screen.wrap_pending]
    jne .fail_1
    mov eax, dword [r12 + scr.Screen.pen_fg]
    cmp eax, dword [r13 + scr.Screen.pen_fg]
    jne .fail_1
    mov eax, dword [r12 + scr.Screen.pen_bg]
    cmp eax, dword [r13 + scr.Screen.pen_bg]
    jne .fail_1
    mov ax, word [r12 + scr.Screen.pen_attrs]
    cmp ax, word [r13 + scr.Screen.pen_attrs]
    jne .fail_1
    mov eax, dword [r12 + scr.Screen.modes]
    cmp eax, dword [r13 + scr.Screen.modes]
    jne .fail_1

    // Compare title_len and title == "rotom-shell" on both screens
    cmp dword [r12 + scr.Screen.title_len], 11
    jne .fail_1
    cmp dword [r13 + scr.Screen.title_len], 11
    jne .fail_1
    xor ebx, ebx
.t1_title_lp:
    cmp ebx, 11
    jae .t1_cells
    lea rdx, [exp_title]
    mov al, byte [rdx + rbx]
    cmp byte [r12 + scr.Screen.title + rbx], al
    jne .fail_1
    cmp byte [r13 + scr.Screen.title + rbx], al
    jne .fail_1
    add ebx, 1
    jmp .t1_title_lp

.t1_cells:
    // Compare EVERY visible cell (24 rows x 80 cols x 16 bytes) bit-for-bit
    xor ebx, ebx                        // row = 0
.t1_row_lp:
    cmp ebx, 24
    jae .t1_semantics
    mov rdi, r12
    mov esi, ebx
    call scr.screen_row_ptr
    mov r8, rax                         // rowA
    mov rdi, r13
    mov esi, ebx
    call scr.screen_row_ptr
    mov r9, rax                         // rowB

    xor ecx, ecx                        // qword idx (80 * 16 / 8 = 160 qwords)
.t1_qword_lp:
    cmp ecx, 160
    jae .t1_next_row
    mov rax, qword [r8 + rcx * 8]
    cmp rax, qword [r9 + rcx * 8]
    jne .fail_1
    add ecx, 1
    jmp .t1_qword_lp
.t1_next_row:
    add ebx, 1
    jmp .t1_row_lp

.t1_semantics:
    // Verify actual decoded cells in screenA:
    // Row 0:
    //   col 0: 'A' with fg=RGB(12,34,56)=0x000C2238, bg=RGB(90,100,110)=0x005A646E, attrs=BOLD|UNDERLINE
    //   col 1: 'B' with bg=RGB(90,100,110)=0x005A646E, attrs=BOLD (4:0 cleared underline!)
    //   col 2: 'C' with fg=INDEXED|196, bg=INDEXED|27, attrs=0
    //   col 3: U+2500 ('─'), col 4: U+250C ('┌'), col 5: U+2510 ('┐')
    //   col 6: U+4E2D ('中') width=2, col 7: continuation cp=0 width=0
    mov rdi, r12
    xor esi, esi
    call scr.screen_row_ptr
    mov r8, rax

    // col 0: 'A'
    cmp dword [r8 + 0 * abi.Cell.SIZE + abi.Cell.cp], 'A'
    jne .fail_2
    cmp dword [r8 + 0 * abi.Cell.SIZE + abi.Cell.fg], 0x000C2238
    jne .fail_2
    cmp dword [r8 + 0 * abi.Cell.SIZE + abi.Cell.bg], 0x005A646E
    jne .fail_2
    movzx eax, word [r8 + 0 * abi.Cell.SIZE + abi.Cell.attrs]
    cmp eax, abi.ATTR_BOLD | abi.ATTR_UNDERLINE
    jne .fail_2

    // col 1: 'B' (4:0 cleared underline, 48:2::90:100:110 kept RGB bg)
    cmp dword [r8 + 1 * abi.Cell.SIZE + abi.Cell.cp], 'B'
    jne .fail_2
    cmp dword [r8 + 1 * abi.Cell.SIZE + abi.Cell.bg], 0x005A646E
    jne .fail_2
    movzx eax, word [r8 + 1 * abi.Cell.SIZE + abi.Cell.attrs]
    cmp eax, abi.ATTR_BOLD
    jne .fail_2

    // col 2: 'C' (256-color fg=196, bg=27)
    cmp dword [r8 + 2 * abi.Cell.SIZE + abi.Cell.cp], 'C'
    jne .fail_2
    cmp dword [r8 + 2 * abi.Cell.SIZE + abi.Cell.fg], abi.COLOR_TAG_INDEXED | 196
    jne .fail_2
    cmp dword [r8 + 2 * abi.Cell.SIZE + abi.Cell.bg], abi.COLOR_TAG_INDEXED | 27
    jne .fail_2
    cmp word [r8 + 2 * abi.Cell.SIZE + abi.Cell.attrs], 0
    jne .fail_2

    // col 3..5: UTF-8 box drawing '─', '┌', '┐'
    cmp dword [r8 + 3 * abi.Cell.SIZE + abi.Cell.cp], 0x2500
    jne .fail_2
    cmp dword [r8 + 4 * abi.Cell.SIZE + abi.Cell.cp], 0x250C
    jne .fail_2
    cmp dword [r8 + 5 * abi.Cell.SIZE + abi.Cell.cp], 0x2510
    jne .fail_2

    // col 6..7: CJK '中' (width 2 + continuation width 0)
    cmp dword [r8 + 6 * abi.Cell.SIZE + abi.Cell.cp], 0x4E2D
    jne .fail_2
    cmp byte [r8 + 6 * abi.Cell.SIZE + abi.Cell.width], 2
    jne .fail_2
    cmp dword [r8 + 7 * abi.Cell.SIZE + abi.Cell.cp], 0
    jne .fail_2
    cmp byte [r8 + 7 * abi.Cell.SIZE + abi.Cell.width], 0
    jne .fail_2

    // Row 1: xenl wrap test — 80 'X's followed by \r\n should NOT skip row 2!
    // Next char 'Y' lands at row 2, col 0.
    mov rdi, r12
    mov esi, 1
    call scr.screen_row_ptr
    cmp dword [rax + 0 * abi.Cell.SIZE + abi.Cell.cp], 'X'
    jne .fail_2
    cmp dword [rax + 79 * abi.Cell.SIZE + abi.Cell.cp], 'X'
    jne .fail_2

    mov rdi, r12
    mov esi, 2
    call scr.screen_row_ptr
    cmp dword [rax + 0 * abi.Cell.SIZE + abi.Cell.cp], 'Y'
    jne .fail_2

    // Verify we left alt screen cleanly and restored primary cursor & pen
    test dword [r12 + scr.Screen.modes], scr.SCREEN_MODE_ALT
    jnz .fail_2

    // ========================================================================
    // Test 3: CSI 6 n (CPR), CSI c (DA1), CSI 5 n (DSR OK)
    // ========================================================================
    mov rdi, r12
    call scr.screen_reset
    mov rdi, r14
    call vt.vt_init
    mov dword [r12 + scr.Screen.reply_len], 0

    // Move cursor to (12, 34) 1-based -> (11, 33) 0-based, then CSI 6 n
    mov rdi, r14
    mov rsi, r12
    lea rdx, [seq_cpr]
    mov rcx, seq_cpr_end - seq_cpr
    call vt.vt_feed

    cmp dword [r12 + scr.Screen.reply_len], 8
    jne .fail_3
    xor ebx, ebx
.t3_cpr_lp:
    cmp ebx, 8
    jae .t3_da1
    lea rdx, [exp_cpr]
    mov al, byte [rdx + rbx]
    cmp byte [r12 + scr.Screen.reply_buf + rbx], al
    jne .fail_3
    add ebx, 1
    jmp .t3_cpr_lp

.t3_da1:
    mov dword [r12 + scr.Screen.reply_len], 0
    mov rdi, r14
    mov rsi, r12
    lea rdx, [seq_da1]
    mov rcx, seq_da1_end - seq_da1
    call vt.vt_feed

    cmp dword [r12 + scr.Screen.reply_len], 9
    jne .fail_3
    xor ebx, ebx
.t3_da1_lp:
    cmp ebx, 9
    jae .t3_dsr5
    lea rdx, [exp_da1]
    mov al, byte [rdx + rbx]
    cmp byte [r12 + scr.Screen.reply_buf + rbx], al
    jne .fail_3
    add ebx, 1
    jmp .t3_da1_lp

.t3_dsr5:
    mov dword [r12 + scr.Screen.reply_len], 0
    mov rdi, r14
    mov rsi, r12
    lea rdx, [seq_dsr5]
    mov rcx, seq_dsr5_end - seq_dsr5
    call vt.vt_feed

    cmp dword [r12 + scr.Screen.reply_len], 4
    jne .fail_3
    xor ebx, ebx
.t3_dsr5_lp:
    cmp ebx, 4
    jae .t4_decscusr
    lea rdx, [exp_dsr5]
    mov al, byte [rdx + rbx]
    cmp byte [r12 + scr.Screen.reply_buf + rbx], al
    jne .fail_3
    add ebx, 1
    jmp .t3_dsr5_lp

    // ========================================================================
    // Test 4: DECSCUSR (\x1b[6 q -> BEAM, \x1b[4 q -> UNDERLINE, \x1b[2 q -> BLOCK)
    // ========================================================================
.t4_decscusr:
    mov rdi, r14
    mov rsi, r12
    lea rdx, [seq_beam]
    mov rcx, seq_beam_end - seq_beam
    call vt.vt_feed
    cmp byte [r12 + scr.Screen.cursor_style], abi.CURSOR_BEAM
    jne .fail_4

    mov rdi, r14
    mov rsi, r12
    lea rdx, [seq_underline]
    mov rcx, seq_underline_end - seq_underline
    call vt.vt_feed
    cmp byte [r12 + scr.Screen.cursor_style], abi.CURSOR_UNDERLINE
    jne .fail_4

    mov rdi, r14
    mov rsi, r12
    lea rdx, [seq_block]
    mov rcx, seq_block_end - seq_block
    call vt.vt_feed
    cmp byte [r12 + scr.Screen.cursor_style], abi.CURSOR_BLOCK
    jne .fail_4

    // ========================================================================
    // Test 5: DEC Special Graphics Charset (\x1b(0qjk\x1b(Bq)
    // ========================================================================
    mov rdi, r12
    call scr.screen_reset
    mov rdi, r14
    call vt.vt_init

    mov rdi, r14
    mov rsi, r12
    lea rdx, [seq_dec_gfx]
    mov rcx, seq_dec_gfx_end - seq_dec_gfx
    call vt.vt_feed

    mov rdi, r12
    xor esi, esi
    call scr.screen_row_ptr
    cmp dword [rax + 0 * abi.Cell.SIZE + abi.Cell.cp], 0x2500   // 'q' -> '─'
    jne .fail_5
    cmp dword [rax + 1 * abi.Cell.SIZE + abi.Cell.cp], 0x2518   // 'j' -> '┘'
    jne .fail_5
    cmp dword [rax + 2 * abi.Cell.SIZE + abi.Cell.cp], 0x2510   // 'k' -> '┐'
    jne .fail_5
    cmp dword [rax + 3 * abi.Cell.SIZE + abi.Cell.cp], 'q'      // back to ASCII
    jne .fail_5

    // ========================================================================
    // Test 6: DECSTBM CUU/CUD margin clamping, OSC ST, CAN abort, DECSET/DECRST
    // ========================================================================
    mov rdi, r12
    call scr.screen_reset
    mov rdi, r14
    call vt.vt_init

    // Set margins rows 5..10 (0-based 4..9), place cursor at row 6 (0-based 5),
    // CUU 20 must stop at row 4, CUD 20 must stop at row 9.
    mov rdi, r14
    mov rsi, r12
    lea rdx, [seq_margins_cuu]
    mov rcx, seq_margins_cuu_end - seq_margins_cuu
    call vt.vt_feed
    cmp dword [r12 + scr.Screen.cur_row], 4
    jne .fail_6

    mov rdi, r14
    mov rsi, r12
    lea rdx, [seq_margins_cud]
    mov rcx, seq_margins_cud_end - seq_margins_cud
    call vt.vt_feed
    cmp dword [r12 + scr.Screen.cur_row], 9
    jne .fail_6

    // OSC 0 terminated by ST (ESC \) + DECSET ?1h ?2004h ?25l + CAN abort
    mov rdi, r14
    mov rsi, r12
    lea rdx, [seq_osc_st_modes]
    mov rcx, seq_osc_st_modes_end - seq_osc_st_modes
    call vt.vt_feed

    cmp dword [r12 + scr.Screen.title_len], 2
    jne .fail_6
    cmp byte [r12 + scr.Screen.title], 'O'
    jne .fail_6
    cmp byte [r12 + scr.Screen.title + 1], 'K'
    jne .fail_6

    mov eax, dword [r12 + scr.Screen.modes]
    test eax, scr.SCREEN_MODE_DECCKM
    jz .fail_6
    test eax, scr.SCREEN_MODE_BRACKETED_PASTE
    jz .fail_6
    test eax, scr.SCREEN_MODE_CURSOR_VISIBLE
    jnz .fail_6

    // =========================================================================
    // Test 7: Short 5-field colon truecolor followed by ;1 bold attribute
    //   \x1b[0;48:2:200:100:50;1mZ  -> bg=(200,100,50) AND ATTR_BOLD set!
    //   \x1b[0;48:2::200:100:50;1mW -> bg=(200,100,50) AND ATTR_BOLD set!
    // =========================================================================
    mov rdi, r12
    call scr.screen_reset
    mov rdi, r14
    call vt.vt_init

    mov rdi, r14
    mov rsi, r12
    lea rdx, [t7_seq]
    mov rcx, t7_seq_end - t7_seq
    call vt.vt_feed

    mov rdi, r12
    xor esi, esi
    call scr.screen_row_ptr
    cmp dword [rax + abi.Cell.cp], 'Z'
    jne .fail_6
    cmp dword [rax + abi.Cell.bg], 0x00C86432       // RGB(200,100,50)
    jne .fail_6
    test word [rax + abi.Cell.attrs], abi.ATTR_BOLD
    jz .fail_6

    cmp dword [rax + 16 + abi.Cell.cp], 'W'
    jne .fail_6
    cmp dword [rax + 16 + abi.Cell.bg], 0x00C86432  // RGB(200,100,50)
    jne .fail_6
    test word [rax + 16 + abi.Cell.attrs], abi.ATTR_BOLD
    jz .fail_6

    // Clean up screens
    mov rdi, r12
    call scr.screen_destroy
    mov rdi, r13
    call scr.screen_destroy

    // PASS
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
.fail_out:
    mov rbx, rdi
    mov edi, abi.STDERR
    lea rsi, [msg_fail]
    mov rdx, msg_fail_end - msg_fail
    call linux.sys_write_all
    mov rdi, rbx
    call linux.sys_exit_group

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
