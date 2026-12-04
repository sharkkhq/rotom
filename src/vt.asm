// src/vt.asm — Layer 3: Streaming Paul Williams VT500 / xterm-256color / Truecolor Parser
// Dependencies: Layer 0 (abi.asm), Layer 1 (unicode.asm), Layer 2 (screen.asm)
// All public routines use SysV AMD64 ABI and have machine-checkable contracts.

bits 64

import "abi.asm" as abi
import "unicode.asm" as unicode
import "screen.asm" as screen

// ============================================================================
// Constants & Struct Contracts
// ============================================================================

VT_MAX_PARAMS = 16
VT_OSC_CAP    = 256

VT_STATE_GROUND  = 0
VT_STATE_ESC     = 1
VT_STATE_ESC_INT = 2
VT_STATE_CSI     = 3
VT_STATE_OSC     = 4
VT_STATE_OSC_ESC = 5
VT_STATE_DCS     = 6    // discard DCS/APC/PM/SOS until ST (ESC \ or BEL)
VT_STATE_DCS_ESC = 7

struct VtParser
    state:      u8                  // +0   VT_STATE_*
    private_ch: u8                  // +1   CSI private prefix ('?', '>', '<', '=', or 0)
    interm_ch:  u8                  // +2   intermediate byte (' ', '(', ')', etc.)
    nparams:    u8                  // +3   number of parsed parameters (0..16)
    has_digit:  u8                  // +4   1 if current param saw a digit
    _pad0:      u8[3]               // +5..7
    utf8:       abi.Utf8State       // +8..15
    sub_mask:   u16                 // +16  bit i set if param i was separated by ':' (ITU subparam)
    osc_len:    u16                 // +18
    _pad1:      u32                 // +20
    params:     u16[VT_MAX_PARAMS]  // +24..55
    osc_buf:    u8[VT_OSC_CAP]      // +56..311
end
assert VtParser.SIZE == 312
assert VtParser.state == 0
assert VtParser.private_ch == 1
assert VtParser.interm_ch == 2
assert VtParser.nparams == 3
assert VtParser.has_digit == 4
assert VtParser.utf8 == 8
assert VtParser.sub_mask == 16
assert VtParser.osc_len == 18
assert VtParser.params == 24
assert VtParser.osc_buf == 56

// ============================================================================
// Machine-Checkable Contracts
// ============================================================================

contract vt_init
    inputs    rdi
    outputs   none
    clobbers  rax, rcx, rdi, flags
    stack_max 0
    stack_net 0
end

contract _vt_format_u32
    inputs    rdi, rsi
    outputs   rax
    clobbers  rcx, rdx, r8, r9, flags
    stack_max 0
    stack_net 0
end

contract _vt_dispatch_osc
    inputs    rdi, rsi
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8, r9, flags
    stack_max 0
    stack_net 0
end

contract _vt_dispatch_sgr
    inputs    rdi, rsi, rdx
    outputs   none
    clobbers  rax, rcx, rdx, r8, r9, r10, r11, flags
    stack_max 64
    stack_net 0
end

contract _vt_dispatch_csi
    inputs    rdi, rsi, rdx, rcx
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 832
    stack_net 0
end

contract vt_feed
    inputs    rdi, rsi, rdx, rcx
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 960
    stack_net 0
end

// ============================================================================
// Implementation
// ============================================================================

region text, align=16

// DEC Special Graphics charset table for 0x5F..0x7E (32 entries, u16 codepoints)
align 16
_dec_gfx_table:
    word 0x0020, 0x25C6, 0x2592, 0x2409, 0x240C, 0x240D, 0x240A, 0x00B0
    word 0x00B1, 0x2424, 0x240B, 0x2518, 0x2510, 0x250C, 0x2514, 0x253C
    word 0x23BA, 0x23BB, 0x2500, 0x23BC, 0x23BD, 0x251C, 0x2524, 0x2534
    word 0x252C, 0x2502, 0x2264, 0x2265, 0x03C0, 0x2260, 0x00A3, 0x00B7

_reply_dsr_ok:
    byte 0x1B, "[0n"

_reply_da1:
    byte 0x1B, "[?62;22c"

// ============================================================================
// 1. vt_init(rdi=VtParser*)
//    Zeroes VtParser (sets state = VT_STATE_GROUND) and initializes utf8 state.
// ============================================================================
align 16
vt_init:
    mov ecx, VtParser.SIZE >> 3
    xor eax, eax
.zero_lp:
    mov qword [rdi + rcx * 8 - 8], rax
    sub ecx, 1
    jnz .zero_lp
    add rdi, VtParser.utf8
    jmp unicode.utf8_init

// ============================================================================
// Internal: _vt_format_u32(rdi=dst_buf, esi=val_u32) -> rax=bytes_written
// Formats unsigned 32-bit integer in decimal ASCII (at least 1 digit).
// ============================================================================
align 16
_vt_format_u32:
    mov eax, esi
    mov ecx, 10
    xor r8d, r8d                        // digit count
.div_lp:
    xor edx, edx
    div ecx                             // eax = quot, edx = rem
    add dl, '0'
    mov byte [rdi + r8], dl
    add r8d, 1
    test eax, eax
    jnz .div_lp

    // Reverse digits in place: [0 .. r8-1]
    xor ecx, ecx
    lea r9d, [r8d - 1]
.rev_lp:
    cmp ecx, r9d
    jae .done
    mov al, byte [rdi + rcx]
    mov dl, byte [rdi + r9]
    mov byte [rdi + rcx], dl
    mov byte [rdi + r9], al
    add ecx, 1
    sub r9d, 1
    jmp .rev_lp
.done:
    mov eax, r8d
    ret

// ============================================================================
// Internal: _vt_dispatch_osc(rdi=VtParser*, rsi=screen.Screen*)
// Dispatches OSC 0;title and OSC 2;title to screen_set_title.
// ============================================================================
align 16
_vt_dispatch_osc:
    movzx edx, word [rdi + VtParser.osc_len]
    cmp edx, 2
    jb .done
    mov al, byte [rdi + VtParser.osc_buf + 1]
    cmp al, ';'
    jne .done
    mov al, byte [rdi + VtParser.osc_buf]
    cmp al, '0'
    je .set_title
    cmp al, '2'
    jne .done
.set_title:
    sub edx, 2
    lea rax, [rdi + VtParser.osc_buf + 2]
    mov rdi, rsi                        // Screen*
    mov rsi, rax                        // buf = &osc_buf[2]
    jmp screen.screen_set_title
.done:
    ret

// ============================================================================
// Internal: _vt_dispatch_sgr(rdi=VtParser*, rsi=screen.Screen*, edx=count_u32)
// Handles SGR CSI ... m including 256-color and 24-bit Truecolor (; and :).
// ============================================================================
align 16
_vt_dispatch_sgr:
    frame save rbx, r12, r13, r14, align 16
        mov rbx, rdi                    // VtParser*
        mov r12, rsi                    // Screen*
        mov r13d, edx                   // count

        test r13d, r13d
        jnz .loop_init

        // Empty SGR -> reset pen
        mov dword [r12 + screen.Screen.pen_fg], abi.COLOR_DEFAULT
        mov dword [r12 + screen.Screen.pen_bg], abi.COLOR_DEFAULT
        mov word [r12 + screen.Screen.pen_attrs], 0
        jmp .done

.loop_init:
        xor r14d, r14d                  // i = 0
.lp:
        cmp r14d, r13d
        jae .done

        movzx eax, word [rbx + VtParser.params + r14 * 2]

        test eax, eax
        jz .sgr_reset
        cmp eax, 1
        je .sgr_bold
        cmp eax, 2
        je .sgr_dim
        cmp eax, 3
        je .sgr_italic
        cmp eax, 4
        je .sgr_underline
        cmp eax, 5
        je .sgr_blink
        cmp eax, 7
        je .sgr_inverse
        cmp eax, 8
        je .sgr_hidden
        cmp eax, 9
        je .sgr_strike
        cmp eax, 22
        je .sgr_no_bold_dim
        cmp eax, 23
        je .sgr_no_italic
        cmp eax, 24
        je .sgr_no_underline
        cmp eax, 25
        je .sgr_no_blink
        cmp eax, 27
        je .sgr_no_inverse
        cmp eax, 28
        je .sgr_no_hidden
        cmp eax, 29
        je .sgr_no_strike
        cmp eax, 38
        je .sgr_ext_fg
        cmp eax, 39
        je .sgr_def_fg
        cmp eax, 48
        je .sgr_ext_bg
        cmp eax, 49
        je .sgr_def_bg

        // 30..37: standard fg
        mov ecx, eax
        sub ecx, 30
        cmp ecx, 7
        jbe .sgr_fg_std

        // 40..47: standard bg
        mov ecx, eax
        sub ecx, 40
        cmp ecx, 7
        jbe .sgr_bg_std

        // 90..97: bright fg (8..15)
        mov ecx, eax
        sub ecx, 90
        cmp ecx, 7
        jbe .sgr_fg_bright

        // 100..107: bright bg (8..15)
        mov ecx, eax
        sub ecx, 100
        cmp ecx, 7
        jbe .sgr_bg_bright

        jmp .next

.sgr_reset:
        mov dword [r12 + screen.Screen.pen_fg], abi.COLOR_DEFAULT
        mov dword [r12 + screen.Screen.pen_bg], abi.COLOR_DEFAULT
        mov word [r12 + screen.Screen.pen_attrs], 0
        jmp .next

.sgr_bold:
        or word [r12 + screen.Screen.pen_attrs], abi.ATTR_BOLD
        jmp .next

.sgr_dim:
        or word [r12 + screen.Screen.pen_attrs], abi.ATTR_DIM
        jmp .next

.sgr_italic:
        or word [r12 + screen.Screen.pen_attrs], abi.ATTR_ITALIC
        jmp .next

.sgr_underline:
        // Check ITU colon subparam: 4:0 clears underline, 4:1..5 sets underline
        movzx edx, word [rbx + VtParser.sub_mask]
        mov ecx, r14d
        bt edx, ecx
        jnc .sgr_ul_set
        lea eax, [r14d + 1]
        cmp eax, r13d
        jae .sgr_ul_set
        mov r14d, eax
        movzx eax, word [rbx + VtParser.params + r14 * 2]
        test eax, eax
        jz .sgr_no_underline
.sgr_ul_set:
        or word [r12 + screen.Screen.pen_attrs], abi.ATTR_UNDERLINE
        jmp .next

.sgr_blink:
        or word [r12 + screen.Screen.pen_attrs], abi.ATTR_BLINK
        jmp .next

.sgr_inverse:
        or word [r12 + screen.Screen.pen_attrs], abi.ATTR_INVERSE
        jmp .next

.sgr_hidden:
        or word [r12 + screen.Screen.pen_attrs], abi.ATTR_HIDDEN
        jmp .next

.sgr_strike:
        or word [r12 + screen.Screen.pen_attrs], abi.ATTR_STRIKE
        jmp .next

.sgr_no_bold_dim:
        and word [r12 + screen.Screen.pen_attrs], ~(abi.ATTR_BOLD | abi.ATTR_DIM)
        jmp .next

.sgr_no_italic:
        and word [r12 + screen.Screen.pen_attrs], ~abi.ATTR_ITALIC
        jmp .next

.sgr_no_underline:
        and word [r12 + screen.Screen.pen_attrs], ~abi.ATTR_UNDERLINE
        jmp .next

.sgr_no_blink:
        and word [r12 + screen.Screen.pen_attrs], ~abi.ATTR_BLINK
        jmp .next

.sgr_no_inverse:
        and word [r12 + screen.Screen.pen_attrs], ~abi.ATTR_INVERSE
        jmp .next

.sgr_no_hidden:
        and word [r12 + screen.Screen.pen_attrs], ~abi.ATTR_HIDDEN
        jmp .next

.sgr_no_strike:
        and word [r12 + screen.Screen.pen_attrs], ~abi.ATTR_STRIKE
        jmp .next

.sgr_fg_std:
        or ecx, abi.COLOR_TAG_INDEXED
        mov dword [r12 + screen.Screen.pen_fg], ecx
        jmp .next

.sgr_bg_std:
        or ecx, abi.COLOR_TAG_INDEXED
        mov dword [r12 + screen.Screen.pen_bg], ecx
        jmp .next

.sgr_fg_bright:
        add ecx, 8
        or ecx, abi.COLOR_TAG_INDEXED
        mov dword [r12 + screen.Screen.pen_fg], ecx
        jmp .next

.sgr_bg_bright:
        add ecx, 8
        or ecx, abi.COLOR_TAG_INDEXED
        mov dword [r12 + screen.Screen.pen_bg], ecx
        jmp .next

.sgr_def_fg:
        mov dword [r12 + screen.Screen.pen_fg], abi.COLOR_DEFAULT
        jmp .next

.sgr_def_bg:
        mov dword [r12 + screen.Screen.pen_bg], abi.COLOR_DEFAULT
        jmp .next

.sgr_ext_fg:
        xor r8d, r8d                    // is_bg = 0
        jmp .sgr_ext_common

.sgr_ext_bg:
        mov r8d, 1                      // is_bg = 1

.sgr_ext_common:
        // Need at least params[i + 1]
        lea eax, [r14d + 1]
        cmp eax, r13d
        jae .next
        movzx edx, word [rbx + VtParser.params + rax * 2]

        cmp edx, 5
        je .ext_256
        cmp edx, 2
        je .ext_rgb
        jmp .next

.ext_256:
        lea eax, [r14d + 2]
        cmp eax, r13d
        jae .next
        movzx ecx, word [rbx + VtParser.params + rax * 2]
        and ecx, 0xFF
        or ecx, abi.COLOR_TAG_INDEXED
        mov r14d, eax                   // advance i += 2
        jmp .ext_store

.ext_rgb:
        // Check colon syntax: bit i or bit (i+1) in sub_mask
        movzx r9d, word [rbx + VtParser.sub_mask]
        mov ecx, r14d
        bt r9d, ecx
        jc .ext_rgb_colon
        lea ecx, [r14d + 1]
        bt r9d, ecx
        jnc .ext_rgb_5field

.ext_rgb_colon:
        // 6-field ITU colon form: 38:2:<cs>:R:G:B (or mixed 38:2::R;G;B) if (i + 5 < count)
        // and either bit(i+4) is set (6-field pure colon) or (bit(i+2) && !bit(i+3)) (mixed ::R;G;B).
        // Short 5-field colon form 38:2:R:G:B;1 has bit(i+2)=1, bit(i+3)=1, bit(i+4)=0 -> 5-field!
        lea eax, [r14d + 5]
        cmp eax, r13d
        jae .ext_rgb_5field
        lea ecx, [r14d + 4]
        bt r9d, ecx
        jc .ext_rgb_6field
        lea ecx, [r14d + 2]
        bt r9d, ecx
        jnc .ext_rgb_5field
        lea ecx, [r14d + 3]
        bt r9d, ecx
        jc .ext_rgb_5field

.ext_rgb_6field:
        // Read (R, G, B) from (i+3, i+4, i+5)
        lea r10d, [r14d + 3]
        mov r14d, eax                   // advance i += 5
        jmp .ext_rgb_pack

.ext_rgb_5field:
        // 5-field form: 38;2;R;G;B or 38:2:R:G:B -> (i+2, i+3, i+4)
        lea eax, [r14d + 4]
        cmp eax, r13d
        jae .next
        lea r10d, [r14d + 2]
        mov r14d, eax                   // advance i += 4

.ext_rgb_pack:
        movzx ecx, word [rbx + VtParser.params + r10 * 2]
        and ecx, 0xFF
        shl ecx, 16
        movzx eax, word [rbx + VtParser.params + r10 * 2 + 2]
        and eax, 0xFF
        shl eax, 8
        or ecx, eax
        movzx eax, word [rbx + VtParser.params + r10 * 2 + 4]
        and eax, 0xFF
        or ecx, eax
        or ecx, abi.COLOR_TAG_RGB

.ext_store:
        test r8d, r8d
        jnz .ext_store_bg
        mov dword [r12 + screen.Screen.pen_fg], ecx
        jmp .next
.ext_store_bg:
        mov dword [r12 + screen.Screen.pen_bg], ecx

.next:
        add r14d, 1
        jmp .lp

.done:
    end
    ret

// ============================================================================
// Internal: _vt_dispatch_csi(rdi=VtParser*, rsi=screen.Screen*, edx=final_u8, ecx=count_u32)
// ============================================================================
align 16
_vt_dispatch_csi:
    frame save rbx, r12, r13, r14, r15, locals(reply_tmp: u8[32]), align 16
        mov rbx, rdi                    // VtParser*
        mov r12, rsi                    // Screen*
        mov r13d, edx                   // final byte
        mov r14d, ecx                   // count

        // Check DECSCUSR: CSI Ps SP q
        cmp byte [rbx + VtParser.interm_ch], ' '
        jne .check_private
        cmp r13d, 'q'
        jne .done
        cmp byte [rbx + VtParser.private_ch], 0
        jne .done
        // p0(0)
        xor eax, eax
        test r14d, r14d
        jz .decscusr_got
        movzx eax, word [rbx + VtParser.params]
.decscusr_got:
        cmp eax, 2
        jbe .cs_block
        cmp eax, 4
        jbe .cs_underline
        cmp eax, 6
        jbe .cs_beam
        jmp .done
.cs_block:
        mov byte [r12 + screen.Screen.cursor_style], abi.CURSOR_BLOCK
        jmp .done
.cs_underline:
        mov byte [r12 + screen.Screen.cursor_style], abi.CURSOR_UNDERLINE
        jmp .done
.cs_beam:
        mov byte [r12 + screen.Screen.cursor_style], abi.CURSOR_BEAM
        jmp .done

.check_private:
        // Ignore unknown intermediates
        cmp byte [rbx + VtParser.interm_ch], 0
        jne .done

        // Private prefix '?' -> DECSET ('h') / DECRST ('l')
        movzx eax, byte [rbx + VtParser.private_ch]
        test eax, eax
        jz .std_csi
        cmp eax, '?'
        jne .done
        cmp r13d, 'h'
        je .dec_mode
        cmp r13d, 'l'
        je .dec_mode
        jmp .done

.dec_mode:
        // r15d = 1 for 'h' (set), 0 for 'l' (reset)
        xor r15d, r15d
        cmp r13d, 'h'
        sete r15b
        xor r13d, r13d                  // i = 0
.dec_lp:
        cmp r13d, r14d
        jae .done
        movzx eax, word [rbx + VtParser.params + r13 * 2]
        cmp eax, 1
        je .dm_decckm
        cmp eax, 6
        je .dm_decom
        cmp eax, 7
        je .dm_decawm
        cmp eax, 25
        je .dm_cursor_vis
        cmp eax, 47
        je .dm_alt
        cmp eax, 1047
        je .dm_alt
        cmp eax, 1049
        je .dm_alt
        cmp eax, 2004
        je .dm_bpaste
        jmp .dec_next

.dm_decckm:
        test r15d, r15d
        jz .dm_decckm_clr
        or dword [r12 + screen.Screen.modes], screen.SCREEN_MODE_DECCKM
        jmp .dec_next
.dm_decckm_clr:
        and dword [r12 + screen.Screen.modes], ~screen.SCREEN_MODE_DECCKM
        jmp .dec_next

.dm_decom:
        test r15d, r15d
        jz .dm_decom_clr
        or dword [r12 + screen.Screen.modes], screen.SCREEN_MODE_DECOM
        jmp .dm_decom_home
.dm_decom_clr:
        and dword [r12 + screen.Screen.modes], ~screen.SCREEN_MODE_DECOM
.dm_decom_home:
        mov rdi, r12
        xor esi, esi
        xor edx, edx
        call screen.screen_set_cursor
        jmp .dec_next

.dm_decawm:
        test r15d, r15d
        jz .dm_decawm_clr
        or dword [r12 + screen.Screen.modes], screen.SCREEN_MODE_DECAWM
        jmp .dec_next
.dm_decawm_clr:
        and dword [r12 + screen.Screen.modes], ~screen.SCREEN_MODE_DECAWM
        jmp .dec_next

.dm_cursor_vis:
        test r15d, r15d
        jz .dm_cvis_clr
        or dword [r12 + screen.Screen.modes], screen.SCREEN_MODE_CURSOR_VISIBLE
        jmp .dec_next
.dm_cvis_clr:
        and dword [r12 + screen.Screen.modes], ~screen.SCREEN_MODE_CURSOR_VISIBLE
        jmp .dec_next

.dm_alt:
        mov rdi, r12
        test r15d, r15d
        jz .dm_alt_leave
        call screen.screen_enter_alt
        jmp .dec_next
.dm_alt_leave:
        call screen.screen_leave_alt
        jmp .dec_next

.dm_bpaste:
        test r15d, r15d
        jz .dm_bp_clr
        or dword [r12 + screen.Screen.modes], screen.SCREEN_MODE_BRACKETED_PASTE
        jmp .dec_next
.dm_bp_clr:
        and dword [r12 + screen.Screen.modes], ~screen.SCREEN_MODE_BRACKETED_PASTE

.dec_next:
        add r13d, 1
        jmp .dec_lp

        // ---- Standard CSI commands (private_ch == 0, interm_ch == 0) ----
.std_csi:
        // Precompute r15d = p0(0) and eax = p1(0)
        xor r15d, r15d
        test r14d, r14d
        jz .p0_ready
        movzx r15d, word [rbx + VtParser.params]
.p0_ready:
        mov eax, r15d
        test eax, eax
        jnz .p1_ready
        mov eax, 1                      // eax = p1(0), r15d = p0(0)
.p1_ready:

        cmp r13d, 'm'
        je .csi_sgr
        cmp r13d, 'A'
        je .csi_cuu
        cmp r13d, 'B'
        je .csi_cud
        cmp r13d, 'C'
        je .csi_cuf
        cmp r13d, 'D'
        je .csi_cub
        cmp r13d, 'E'
        je .csi_cnl
        cmp r13d, 'F'
        je .csi_cpl
        cmp r13d, 'G'
        je .csi_cha
        cmp r13d, '`'
        je .csi_cha
        cmp r13d, 'd'
        je .csi_vpa
        cmp r13d, 'H'
        je .csi_cup
        cmp r13d, 'f'
        je .csi_cup
        cmp r13d, 'J'
        je .csi_ed
        cmp r13d, 'K'
        je .csi_el
        cmp r13d, 'X'
        je .csi_ech
        cmp r13d, '@'
        je .csi_ich
        cmp r13d, 'P'
        je .csi_dch
        cmp r13d, 'L'
        je .csi_il
        cmp r13d, 'M'
        je .csi_dl
        cmp r13d, 'S'
        je .csi_su
        cmp r13d, 'T'
        je .csi_sd
        cmp r13d, 'r'
        je .csi_decstbm
        cmp r13d, 's'
        je .csi_scosc
        cmp r13d, 'u'
        je .csi_scorc
        cmp r13d, 'n'
        je .csi_dsr
        cmp r13d, 'c'
        je .csi_da1
        jmp .done

.csi_sgr:
        mov rdi, rbx
        mov rsi, r12
        mov edx, r14d
        call _vt_dispatch_sgr
        jmp .done

.csi_cpl:
        mov dword [r12 + screen.Screen.cur_col], 0
.csi_cuu:
        mov byte [r12 + screen.Screen.wrap_pending], 0
        mov ecx, dword [r12 + screen.Screen.cur_row]
        // Stay within [scroll_top..scroll_bot] if cursor started inside margins
        xor edx, edx                    // min_row = 0
        cmp ecx, dword [r12 + screen.Screen.scroll_top]
        jb .cuu_clamp
        cmp ecx, dword [r12 + screen.Screen.scroll_bot]
        ja .cuu_clamp
        mov edx, dword [r12 + screen.Screen.scroll_top]
.cuu_clamp:
        mov r8d, ecx
        sub r8d, edx                    // max_up = cur_row - min_row
        cmp eax, r8d
        jae .cuu_hit_min
        sub ecx, eax
        mov dword [r12 + screen.Screen.cur_row], ecx
        jmp .done
.cuu_hit_min:
        mov dword [r12 + screen.Screen.cur_row], edx
        jmp .done

.csi_cnl:
        mov dword [r12 + screen.Screen.cur_col], 0
.csi_cud:
        mov byte [r12 + screen.Screen.wrap_pending], 0
        mov ecx, dword [r12 + screen.Screen.cur_row]
        mov edx, dword [r12 + screen.Screen.rows]
        sub edx, 1                      // max_row = rows - 1
        cmp ecx, dword [r12 + screen.Screen.scroll_top]
        jb .cud_clamp
        cmp ecx, dword [r12 + screen.Screen.scroll_bot]
        ja .cud_clamp
        mov edx, dword [r12 + screen.Screen.scroll_bot]
.cud_clamp:
        add ecx, eax
        cmp ecx, edx
        jbe .cud_store
        mov ecx, edx
.cud_store:
        mov dword [r12 + screen.Screen.cur_row], ecx
        jmp .done

.csi_cuf:
        mov byte [r12 + screen.Screen.wrap_pending], 0
        mov ecx, dword [r12 + screen.Screen.cur_col]
        add ecx, eax
        mov edx, dword [r12 + screen.Screen.cols]
        sub edx, 1
        cmp ecx, edx
        jbe .cuf_store
        mov ecx, edx
.cuf_store:
        mov dword [r12 + screen.Screen.cur_col], ecx
        jmp .done

.csi_cub:
        mov byte [r12 + screen.Screen.wrap_pending], 0
        mov ecx, dword [r12 + screen.Screen.cur_col]
        cmp ecx, eax
        jbe .cub_zero
        sub ecx, eax
        mov dword [r12 + screen.Screen.cur_col], ecx
        jmp .done
.cub_zero:
        mov dword [r12 + screen.Screen.cur_col], 0
        jmp .done

.csi_cha:
        mov byte [r12 + screen.Screen.wrap_pending], 0
        sub eax, 1                      // col = p1(0) - 1
        mov edx, dword [r12 + screen.Screen.cols]
        sub edx, 1
        cmp eax, edx
        jbe .cha_store
        mov eax, edx
.cha_store:
        mov dword [r12 + screen.Screen.cur_col], eax
        jmp .done

.csi_vpa:
        lea esi, [eax - 1]              // row = p1(0) - 1
        mov edx, dword [r12 + screen.Screen.cur_col]
        mov rdi, r12
        call screen.screen_set_cursor
        jmp .done

.csi_cup:
        lea esi, [eax - 1]              // row = p1(0) - 1
        mov edx, 1                      // default p1(1) = 1
        cmp r14d, 2
        jb .cup_call
        movzx ecx, word [rbx + VtParser.params + 2]
        test ecx, ecx
        jz .cup_call
        mov edx, ecx
.cup_call:
        sub edx, 1                      // col = p1(1) - 1
        mov rdi, r12
        call screen.screen_set_cursor
        jmp .done

.csi_ed:
        mov rdi, r12
        mov esi, r15d                   // p0(0)
        call screen.screen_erase_display
        jmp .done

.csi_el:
        mov rdi, r12
        mov esi, r15d                   // p0(0)
        call screen.screen_erase_line
        jmp .done

.csi_ech:
        mov rdi, r12
        mov esi, eax                    // p1(0)
        call screen.screen_erase_chars
        jmp .done

.csi_ich:
        mov rdi, r12
        mov esi, eax                    // p1(0)
        call screen.screen_insert_chars
        jmp .done

.csi_dch:
        mov rdi, r12
        mov esi, eax                    // p1(0)
        call screen.screen_delete_chars
        jmp .done

.csi_il:
        mov rdi, r12
        mov esi, eax                    // p1(0)
        call screen.screen_insert_lines
        jmp .done

.csi_dl:
        mov rdi, r12
        mov esi, eax                    // p1(0)
        call screen.screen_delete_lines
        jmp .done

.csi_su:
        mov rdi, r12
        mov esi, eax                    // p1(0)
        call screen.screen_scroll_up
        jmp .done

.csi_sd:
        mov rdi, r12
        mov esi, eax                    // p1(0)
        call screen.screen_scroll_down
        jmp .done

.csi_decstbm:
        lea esi, [eax - 1]              // top = p1(0) - 1
        mov edx, dword [r12 + screen.Screen.rows]
        sub edx, 1                      // default bot = rows - 1
        cmp r14d, 2
        jb .decstbm_call
        movzx ecx, word [rbx + VtParser.params + 2]
        test ecx, ecx
        jz .decstbm_call
        lea edx, [ecx - 1]
.decstbm_call:
        mov rdi, r12
        call screen.screen_set_margins
        jmp .done

.csi_scosc:
        mov rdi, r12
        call screen.screen_save_cursor
        jmp .done

.csi_scorc:
        mov rdi, r12
        call screen.screen_restore_cursor
        jmp .done

.csi_dsr:
        cmp r15d, 6
        je .dsr_cpr
        cmp r15d, 5
        jne .done
        mov rdi, r12
        lea rsi, [_reply_dsr_ok]
        mov edx, 4
        call screen.screen_push_reply
        jmp .done

.dsr_cpr:
        // Format "\x1b[<row+1>;<col+1>R" into reply_tmp
        lea r15, [rsp + frame.reply_tmp]
        mov byte [r15], 0x1B
        mov byte [r15 + 1], '['
        lea rdi, [r15 + 2]
        mov esi, dword [r12 + screen.Screen.cur_row]
        add esi, 1
        call _vt_format_u32
        lea r13d, [eax + 2]             // len so far
        mov byte [r15 + r13], ';'
        add r13d, 1
        lea rdi, [r15 + r13]
        mov esi, dword [r12 + screen.Screen.cur_col]
        add esi, 1
        call _vt_format_u32
        add r13d, eax
        mov byte [r15 + r13], 'R'
        add r13d, 1
        mov rdi, r12
        mov rsi, r15
        mov edx, r13d
        call screen.screen_push_reply
        jmp .done

.csi_da1:
        test r15d, r15d
        jnz .done
        mov rdi, r12
        lea rsi, [_reply_da1]
        mov edx, 9
        call screen.screen_push_reply

.done:
    end
    ret

// ============================================================================
// 2. vt_feed(rdi=VtParser*, rsi=screen.Screen*, rdx=bytes_ptr, rcx=len_u64)
//    Streams `len` bytes through the VT500 state machine into `Screen`.
// ============================================================================
align 16
vt_feed:
    frame save rbx, r12, r13, r14, r15, align 16
        mov rbx, rdi                    // VtParser*
        mov r12, rsi                    // Screen*
        mov r13, rdx                    // bytes_ptr
        mov r14, rcx                    // remaining len

.byte_lp:
        test r14, r14
        jz .done

        movzx r15d, byte [r13]
        add r13, 1
        sub r14, 1

        // ---- Anywhere controls: CAN (0x18), SUB (0x1A), ESC (0x1B) ----
        cmp r15d, 0x18
        je .abort_ground
        cmp r15d, 0x1A
        je .abort_ground
        cmp r15d, 0x1B
        je .handle_esc

        movzx eax, byte [rbx + VtParser.state]
        test eax, eax
        jz .st_ground
        cmp eax, VT_STATE_ESC
        je .st_esc
        cmp eax, VT_STATE_ESC_INT
        je .st_esc_int
        cmp eax, VT_STATE_CSI
        je .st_csi
        cmp eax, VT_STATE_OSC
        je .st_osc
        cmp eax, VT_STATE_OSC_ESC
        je .st_osc_esc
        cmp eax, VT_STATE_DCS
        je .st_dcs
        cmp eax, VT_STATE_DCS_ESC
        je .st_dcs_esc

.abort_ground:
        mov byte [rbx + VtParser.state], VT_STATE_GROUND
        lea rdi, [rbx + VtParser.utf8]
        call unicode.utf8_init
        jmp .byte_lp

.handle_esc:
        movzx eax, byte [rbx + VtParser.state]
        cmp eax, VT_STATE_OSC
        je .esc_from_osc
        cmp eax, VT_STATE_DCS
        je .esc_from_dcs
        // Enter VT_STATE_ESC and reset ESC/CSI parser fields
        mov byte [rbx + VtParser.state], VT_STATE_ESC
        mov byte [rbx + VtParser.private_ch], 0
        mov byte [rbx + VtParser.interm_ch], 0
        mov byte [rbx + VtParser.nparams], 0
        mov byte [rbx + VtParser.has_digit], 0
        mov word [rbx + VtParser.sub_mask], 0
        mov word [rbx + VtParser.params], 0
        lea rdi, [rbx + VtParser.utf8]
        call unicode.utf8_init
        jmp .byte_lp

.esc_from_osc:
        mov byte [rbx + VtParser.state], VT_STATE_OSC_ESC
        jmp .byte_lp

.esc_from_dcs:
        mov byte [rbx + VtParser.state], VT_STATE_DCS_ESC
        jmp .byte_lp

        // ---- C0 inline execution (shared by GROUND, ESC, ESC_INT, CSI) ----
.exec_c0:
        cmp r15d, 0x08                  // BS
        je .c0_bs
        cmp r15d, 0x09                  // HT
        je .c0_ht
        cmp r15d, 0x0A                  // LF
        je .c0_lf
        cmp r15d, 0x0B                  // VT
        je .c0_lf
        cmp r15d, 0x0C                  // FF
        je .c0_lf
        cmp r15d, 0x0D                  // CR
        je .c0_cr
        jmp .byte_lp

.c0_bs:
        mov byte [r12 + screen.Screen.wrap_pending], 0
        mov eax, dword [r12 + screen.Screen.cur_col]
        test eax, eax
        jz .byte_lp
        sub eax, 1
        mov dword [r12 + screen.Screen.cur_col], eax
        jmp .byte_lp

.c0_ht:
        mov byte [r12 + screen.Screen.wrap_pending], 0
        mov eax, dword [r12 + screen.Screen.cur_col]
        add eax, 8
        and eax, ~7
        mov ecx, dword [r12 + screen.Screen.cols]
        sub ecx, 1
        cmp eax, ecx
        jbe .c0_ht_store
        mov eax, ecx
.c0_ht_store:
        mov dword [r12 + screen.Screen.cur_col], eax
        jmp .byte_lp

.c0_lf:
        mov rdi, r12
        call screen.screen_newline
        jmp .byte_lp

.c0_cr:
        mov byte [r12 + screen.Screen.wrap_pending], 0
        mov dword [r12 + screen.Screen.cur_col], 0
        jmp .byte_lp

        // ---- VT_STATE_GROUND ----
.st_ground:
        cmp r15d, 0x20
        jb .exec_c0

        lea rdi, [rbx + VtParser.utf8]
        mov esi, r15d
        call unicode.utf8_feed
        test rax, rax
        js .byte_lp                     // -1: need more UTF-8 bytes

        mov r15d, eax                   // decoded codepoint
        mov edi, r15d
        call unicode.unicode_wcwidth
        test eax, eax
        jz .byte_lp

        // DEC Special Graphics charset mapping (0x5F..0x7E)
        cmp byte [r12 + screen.Screen.charset_g0], 1
        jne .ground_put
        mov ecx, r15d
        sub ecx, 0x5F
        cmp ecx, 0x7E - 0x5F
        ja .ground_put
        lea rdx, [_dec_gfx_table]
        movzx r15d, word [rdx + rcx * 2]
        mov eax, 1

.ground_put:
        mov rdi, r12
        mov esi, r15d
        mov edx, eax
        call screen.screen_put_char
        jmp .byte_lp

        // ---- VT_STATE_ESC ----
.st_esc:
        cmp r15d, 0x20
        jb .exec_c0
        cmp r15d, 0x7F
        je .byte_lp

        cmp r15d, '['
        je .esc_csi
        cmp r15d, ']'
        je .esc_osc
        cmp r15d, 'P'
        je .esc_dcs
        cmp r15d, '_'
        je .esc_dcs
        cmp r15d, '^'
        je .esc_dcs
        cmp r15d, 'X'
        je .esc_dcs
        cmp r15d, '7'
        je .esc_decsc
        cmp r15d, '8'
        je .esc_decrc
        cmp r15d, 'D'
        je .esc_ind
        cmp r15d, 'E'
        je .esc_nel
        cmp r15d, 'M'
        je .esc_ri
        cmp r15d, 'c'
        je .esc_ris

        // Intermediate bytes 0x20..0x2F ('(', ')', '*', '+', etc.)
        cmp r15d, 0x2F
        jbe .esc_int

        mov byte [rbx + VtParser.state], VT_STATE_GROUND
        jmp .byte_lp

.esc_csi:
        mov byte [rbx + VtParser.state], VT_STATE_CSI
        mov byte [rbx + VtParser.private_ch], 0
        mov byte [rbx + VtParser.interm_ch], 0
        mov byte [rbx + VtParser.nparams], 0
        mov byte [rbx + VtParser.has_digit], 0
        mov word [rbx + VtParser.sub_mask], 0
        mov word [rbx + VtParser.params], 0
        jmp .byte_lp

.esc_osc:
        mov byte [rbx + VtParser.state], VT_STATE_OSC
        mov word [rbx + VtParser.osc_len], 0
        jmp .byte_lp

.esc_dcs:
        mov byte [rbx + VtParser.state], VT_STATE_DCS
        jmp .byte_lp

.esc_int:
        mov byte [rbx + VtParser.interm_ch], r15b
        mov byte [rbx + VtParser.state], VT_STATE_ESC_INT
        jmp .byte_lp

.esc_decsc:
        mov rdi, r12
        call screen.screen_save_cursor
        mov byte [rbx + VtParser.state], VT_STATE_GROUND
        jmp .byte_lp

.esc_decrc:
        mov rdi, r12
        call screen.screen_restore_cursor
        mov byte [rbx + VtParser.state], VT_STATE_GROUND
        jmp .byte_lp

.esc_ind:
        mov rdi, r12
        call screen.screen_newline
        mov byte [rbx + VtParser.state], VT_STATE_GROUND
        jmp .byte_lp

.esc_nel:
        mov dword [r12 + screen.Screen.cur_col], 0
        mov rdi, r12
        call screen.screen_newline
        mov byte [rbx + VtParser.state], VT_STATE_GROUND
        jmp .byte_lp

.esc_ri:
        mov rdi, r12
        call screen.screen_reverse_index
        mov byte [rbx + VtParser.state], VT_STATE_GROUND
        jmp .byte_lp

.esc_ris:
        mov rdi, r12
        call screen.screen_reset
        mov byte [rbx + VtParser.state], VT_STATE_GROUND
        jmp .byte_lp

        // ---- VT_STATE_ESC_INT ----
.st_esc_int:
        cmp r15d, 0x20
        jb .exec_c0
        cmp r15d, 0x7F
        je .byte_lp
        cmp r15d, 0x2F
        jbe .esc_int_more

        cmp byte [rbx + VtParser.interm_ch], '('
        jne .esc_int_done
        cmp r15d, '0'
        je .set_g0_dec
        cmp r15d, 'B'
        je .set_g0_ascii
        jmp .esc_int_done
.set_g0_dec:
        mov byte [r12 + screen.Screen.charset_g0], 1
        jmp .esc_int_done
.set_g0_ascii:
        mov byte [r12 + screen.Screen.charset_g0], 0
.esc_int_done:
        mov byte [rbx + VtParser.state], VT_STATE_GROUND
        jmp .byte_lp

.esc_int_more:
        mov byte [rbx + VtParser.interm_ch], r15b
        jmp .byte_lp

        // ---- VT_STATE_CSI ----
.st_csi:
        cmp r15d, 0x20
        jb .exec_c0
        cmp r15d, 0x7F
        je .byte_lp

        // Final byte: 0x40..0x7E
        cmp r15d, 0x40
        jb .csi_param_or_int
        cmp r15d, 0x7E
        ja .byte_lp

        // Finalize param count
        movzx ecx, byte [rbx + VtParser.nparams]
        test ecx, ecx
        jnz .csi_has_params
        cmp byte [rbx + VtParser.has_digit], 0
        je .csi_do_dispatch             // count = 0
.csi_has_params:
        add ecx, 1                      // count = nparams + 1
.csi_do_dispatch:
        mov rdi, rbx
        mov rsi, r12
        mov edx, r15d
        call _vt_dispatch_csi
        mov byte [rbx + VtParser.state], VT_STATE_GROUND
        jmp .byte_lp

.csi_param_or_int:
        // Intermediate: 0x20..0x2F
        cmp r15d, 0x2F
        jbe .csi_interm

        // Digit: '0'..'9' (0x30..0x39)
        mov eax, r15d
        sub eax, '0'
        cmp eax, 9
        jbe .csi_digit

        // Semicolon ';' (0x3B)
        cmp r15d, ';'
        je .csi_semi

        // Colon ':' (0x3A) — ITU subparameter separator
        cmp r15d, ':'
        je .csi_colon

        // Private prefix: '?', '>', '<', '=' (0x3C..0x3F)
        cmp byte [rbx + VtParser.nparams], 0
        jne .byte_lp
        cmp byte [rbx + VtParser.has_digit], 0
        jne .byte_lp
        mov byte [rbx + VtParser.private_ch], r15b
        jmp .byte_lp

.csi_interm:
        mov byte [rbx + VtParser.interm_ch], r15b
        jmp .byte_lp

.csi_digit:
        movzx ecx, byte [rbx + VtParser.nparams]
        movzx edx, word [rbx + VtParser.params + rcx * 2]
        imul edx, edx, 10
        add edx, eax
        cmp edx, 65535
        jbe .csi_dig_ok
        mov edx, 65535
.csi_dig_ok:
        mov word [rbx + VtParser.params + rcx * 2], dx
        mov byte [rbx + VtParser.has_digit], 1
        jmp .byte_lp

.csi_colon:
        movzx ecx, byte [rbx + VtParser.nparams]
        mov eax, 1
        shl eax, cl
        or word [rbx + VtParser.sub_mask], ax
.csi_semi:
        movzx ecx, byte [rbx + VtParser.nparams]
        cmp ecx, VT_MAX_PARAMS - 1
        jae .byte_lp
        add ecx, 1
        mov byte [rbx + VtParser.nparams], cl
        mov word [rbx + VtParser.params + rcx * 2], 0
        mov byte [rbx + VtParser.has_digit], 0
        jmp .byte_lp

        // ---- VT_STATE_OSC ----
.st_osc:
        cmp r15d, 0x07                  // BEL terminates OSC
        je .osc_finish
        movzx eax, word [rbx + VtParser.osc_len]
        cmp eax, VT_OSC_CAP - 1
        jae .byte_lp
        mov byte [rbx + VtParser.osc_buf + rax], r15b
        add eax, 1
        mov word [rbx + VtParser.osc_len], ax
        jmp .byte_lp

.osc_finish:
        mov rdi, rbx
        mov rsi, r12
        call _vt_dispatch_osc
        mov byte [rbx + VtParser.state], VT_STATE_GROUND
        jmp .byte_lp

        // ---- VT_STATE_OSC_ESC ----
.st_osc_esc:
        cmp r15d, 0x5C                  // '\\' (ST)
        je .osc_finish
        // Not ST: enter ESC and reprocess byte
        mov byte [rbx + VtParser.state], VT_STATE_ESC
        mov byte [rbx + VtParser.private_ch], 0
        mov byte [rbx + VtParser.interm_ch], 0
        mov byte [rbx + VtParser.nparams], 0
        mov byte [rbx + VtParser.has_digit], 0
        mov word [rbx + VtParser.sub_mask], 0
        mov word [rbx + VtParser.params], 0
        jmp .st_esc

        // ---- VT_STATE_DCS ----
.st_dcs:
        cmp r15d, 0x07                  // BEL terminates DCS
        jne .byte_lp
        mov byte [rbx + VtParser.state], VT_STATE_GROUND
        jmp .byte_lp

        // ---- VT_STATE_DCS_ESC ----
.st_dcs_esc:
        cmp r15d, 0x5C                  // '\\' (ST)
        je .dcs_finish
        mov byte [rbx + VtParser.state], VT_STATE_ESC
        mov byte [rbx + VtParser.private_ch], 0
        mov byte [rbx + VtParser.interm_ch], 0
        mov byte [rbx + VtParser.nparams], 0
        mov byte [rbx + VtParser.has_digit], 0
        mov word [rbx + VtParser.sub_mask], 0
        mov word [rbx + VtParser.params], 0
        jmp .st_esc

.dcs_finish:
        mov byte [rbx + VtParser.state], VT_STATE_GROUND
        jmp .byte_lp

.done:
    end
    ret

end
