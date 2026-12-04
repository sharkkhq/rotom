// src/paint.asm — Layer 2: Premultiplied ARGB8888 Renderer, Smoked-Glass Tab Bar,
// Split Dividers, Cell Grid, Cursor Styles & Alpha Test Card
// Dependencies: Layer 0 (abi.asm), Layer 1 (font.asm), Layer 2 (screen.asm, layout.asm)
// Every pixel written to abi.Surface.pixels is premultiplied 0xAARRGGBB (R,G,B <= A).
// All routines use SysV AMD64 ABI and have machine-checkable contracts.

bits 64

import "abi.asm" as abi
import "font.asm" as font
import "screen.asm" as screen
import "layout.asm" as layout

// ============================================================================
// Palette, UI Colors & Pane Paint Flags
// ============================================================================

COLOR_BG_DEFAULT   = 0x0012141B
COLOR_FG_DEFAULT   = 0x00E6E9EF
COLOR_ACCENT       = 0x007AA2F7
COLOR_ACCENT_ARGB  = 0xFF7AA2F7

COLOR_TABBAR_BG       = 0x000B0D13
COLOR_FRAME_HAIRLINE  = 0xFF282D3E
COLOR_DIVIDER_ARGB    = 0xFF2A2F40

COLOR_TL_CLOSE        = 0x00FF5F56
COLOR_TL_MIN          = 0x00FFBD2E
COLOR_TL_MAX          = 0x0027C93F
COLOR_TL_MUTED        = 0x003D4254

COLOR_TL_GLYPH_CLOSE  = 0x003B0B0A
COLOR_TL_GLYPH_MIN    = 0x005A3D04
COLOR_TL_GLYPH_MAX    = 0x000B4314

// 5x5 traffic-light hover glyph bitmasks (bit gy*5 + gx)
TL_GLYPH_MASK_CLOSE   = (0x11) | (0x0A << 5) | (0x04 << 10) | (0x0A << 15) | (0x11 << 20)
TL_GLYPH_MASK_MIN     = (0x1F << 10)
TL_GLYPH_MASK_MAX     = (0x04) | (0x04 << 5) | (0x1F << 10) | (0x04 << 15) | (0x04 << 20)

// paint_header_bar chrome_flags (ecx)
PAINT_CHROME_FOCUSED         = 1 << 0
PAINT_CHROME_CSD             = 1 << 1
PAINT_CHROME_HOVER_TL        = 1 << 2
PAINT_CHROME_HOVER_NEW       = 1 << 3
PAINT_CHROME_HOVER_TAB_SHIFT = 8

COLOR_TAB_FG_ACT        = 0x00E6E9EF
COLOR_TAB_FG_INACT      = 0x007A84A2
COLOR_TAB_FG_INACT_HOV  = 0x00B8C2DC
COLOR_TAB_CLOSE_ACT     = 0x007A84A2
COLOR_TAB_CLOSE_ACT_HOV = 0x00C8D0E4
COLOR_TAB_CLOSE_INACT   = 0x004B5268
COLOR_TAB_CLOSE_HOV     = 0x008C96B4
COLOR_TAB_NEW_ARGB      = 0xFF8A94B2
COLOR_TAB_NEW_HOV_ARGB  = 0xFFE6E9EF

COLOR_CURSOR_ARGB  = 0xFFE6E9EF
COLOR_CURSOR_TEXT  = 0x0012141B

// paint_pane flags_u32 (r8d)
PAINT_FLAG_ACTIVE_PANE  = 1 << 0
PAINT_FLAG_WIN_FOCUSED  = 1 << 1
PAINT_FLAG_CURSOR_BLINK = 1 << 2
PAINT_FLAG_MULTI_PANE   = 1 << 3
PAINT_FLAG_FORCE_FULL   = 1 << 4

// ============================================================================
// Machine-Checkable Contracts
// ============================================================================

contract _paint_blend_over
    inputs    rdi, rsi, rdx
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 0
    stack_net 0
end

contract _paint_lerp_premul
    inputs    rdi, rsi, rdx
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 0
    stack_net 0
end

contract _paint_blend_white_rect
    inputs    rdi, rsi, rdx, rcx, r8, r9
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 96
    stack_net 0
end

contract _paint_dim_rgb
    inputs    rdi
    outputs   rax
    clobbers  rcx, rdx, flags
    stack_max 0
    stack_net 0
end

contract _paint_blit_alpha
    inputs    rdi, rsi, rdx, rcx, r8, r9
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 160
    stack_net 0
end

contract _paint_draw_disc12
    inputs    rdi, rsi, rdx, rcx
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 128
    stack_net 0
end

contract _paint_draw_glyph5
    inputs    rdi, rsi, rdx, rcx, r8
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 64
    stack_net 0
end

contract _paint_apply_corner_px
    inputs    rdi, rsi, rdx
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 32
    stack_net 0
end

contract paint_resolve_color
    inputs    rdi, rsi, rdx
    outputs   rax
    clobbers  rcx, rdx, rdi, r8, r9, flags
    stack_max 0
    stack_net 0
end

contract paint_premul_rgb
    inputs    rdi, rsi
    outputs   rax
    clobbers  rcx, rdx, rsi, r8, r9, flags
    stack_max 0
    stack_net 0
end

contract paint_fill_rect
    inputs    rdi, rsi, rdx, rcx, r8, r9
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 0
    stack_net 0
end

contract paint_draw_text_line
    inputs    rdi, rsi, rdx, rcx, r8, r9
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 256
    stack_net 0
end

contract paint_header_bar
    inputs    rdi, rsi, rdx, rcx
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 768
    stack_net 0
end

contract paint_tabbar
    inputs    rdi, rsi, rdx
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 768
    stack_net 0
end

contract paint_window_frame
    inputs    rdi, rsi, rdx, rcx
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 160
    stack_net 0
end

contract paint_dividers
    inputs    rdi, rsi, rdx
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 64
    stack_net 0
end

contract paint_pane
    inputs    rdi, rsi, rdx, rcx, r8, r9
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 1152
    stack_net 0
end

contract paint_test_card
    inputs    rdi, rsi
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 384
    stack_net 0
end

// ============================================================================
// Implementation & Read-Only Palette Tables (in region text, align=16)
// ============================================================================

region text, align=16

// ----------------------------------------------------------------------------
// Internal: _paint_blend_over(edi=bg_premul_argb, esi=fg_rgb24, edx=cov_u8) -> eax=premul_argb
// Porter-Duff src-over for opaque foreground (fg_a = 255) with 8-bit coverage cov
// over premultiplied background bg_premul_argb.
// Guarantees out_r, out_g, out_b <= out_a <= 255.
// ----------------------------------------------------------------------------
_paint_blend_over:
    and edx, 0xFF
    jz .ret_bg
    cmp edx, 255
    je .ret_fg

    mov r8d, 255
    sub r8d, edx                        // r8d = inv = 255 - cov

    // out_a = cov + mul255(bg_a, inv)
    mov eax, edi
    shr eax, 24                         // bg_a
    imul eax, r8d
    add eax, 128
    mov ecx, eax
    shr ecx, 8
    add eax, ecx
    shr eax, 8
    add eax, edx                        // out_a
    shl eax, 24
    mov r9d, eax                        // r9d = out_a << 24

    // out_r = mul255(fg_r, cov) + mul255(bg_pr, inv)
    mov eax, esi
    shr eax, 16
    and eax, 0xFF
    imul eax, edx
    add eax, 128
    mov ecx, eax
    shr ecx, 8
    add eax, ecx
    shr eax, 8
    mov r10d, eax

    mov eax, edi
    shr eax, 16
    and eax, 0xFF
    imul eax, r8d
    add eax, 128
    mov ecx, eax
    shr ecx, 8
    add eax, ecx
    shr eax, 8
    add eax, r10d
    shl eax, 16
    or r9d, eax

    // out_g = mul255(fg_g, cov) + mul255(bg_pg, inv)
    mov eax, esi
    shr eax, 8
    and eax, 0xFF
    imul eax, edx
    add eax, 128
    mov ecx, eax
    shr ecx, 8
    add eax, ecx
    shr eax, 8
    mov r10d, eax

    mov eax, edi
    shr eax, 8
    and eax, 0xFF
    imul eax, r8d
    add eax, 128
    mov ecx, eax
    shr ecx, 8
    add eax, ecx
    shr eax, 8
    add eax, r10d
    shl eax, 8
    or r9d, eax

    // out_b = mul255(fg_b, cov) + mul255(bg_pb, inv)
    mov eax, esi
    and eax, 0xFF
    imul eax, edx
    add eax, 128
    mov ecx, eax
    shr ecx, 8
    add eax, ecx
    shr eax, 8
    mov r10d, eax

    mov eax, edi
    and eax, 0xFF
    imul eax, r8d
    add eax, 128
    mov ecx, eax
    shr ecx, 8
    add eax, ecx
    shr eax, 8
    add eax, r10d
    or eax, r9d
    ret

.ret_bg:
    mov eax, edi
    ret

.ret_fg:
    mov eax, esi
    and eax, 0x00FFFFFF
    or eax, 0xFF000000
    ret

// ----------------------------------------------------------------------------
// Internal: _paint_lerp_premul(edi=bg_premul, esi=fg_premul, edx=cov_u8) -> eax=premul_argb
// Channel-wise linear interpolation between two premultiplied ARGB8888 pixels.
// Since mul255 is monotone in its first argument, guarantees out_r,g,b <= out_a <= 255.
// ----------------------------------------------------------------------------
_paint_lerp_premul:
    and edx, 0xFF
    jz .ret_bg
    cmp edx, 255
    je .ret_fg

    mov r8d, 255
    sub r8d, edx                        // r8d = inv = 255 - cov

    // out_a = mul255(fg_a, cov) + mul255(bg_a, inv)
    mov eax, esi
    shr eax, 24
    imul eax, edx
    add eax, 128
    mov ecx, eax
    shr ecx, 8
    add eax, ecx
    shr eax, 8
    mov r10d, eax

    mov eax, edi
    shr eax, 24
    imul eax, r8d
    add eax, 128
    mov ecx, eax
    shr ecx, 8
    add eax, ecx
    shr eax, 8
    add eax, r10d
    shl eax, 24
    mov r9d, eax

    // out_r = mul255(fg_r, cov) + mul255(bg_r, inv)
    mov eax, esi
    shr eax, 16
    and eax, 0xFF
    imul eax, edx
    add eax, 128
    mov ecx, eax
    shr ecx, 8
    add eax, ecx
    shr eax, 8
    mov r10d, eax

    mov eax, edi
    shr eax, 16
    and eax, 0xFF
    imul eax, r8d
    add eax, 128
    mov ecx, eax
    shr ecx, 8
    add eax, ecx
    shr eax, 8
    add eax, r10d
    shl eax, 16
    or r9d, eax

    // out_g = mul255(fg_g, cov) + mul255(bg_g, inv)
    mov eax, esi
    shr eax, 8
    and eax, 0xFF
    imul eax, edx
    add eax, 128
    mov ecx, eax
    shr ecx, 8
    add eax, ecx
    shr eax, 8
    mov r10d, eax

    mov eax, edi
    shr eax, 8
    and eax, 0xFF
    imul eax, r8d
    add eax, 128
    mov ecx, eax
    shr ecx, 8
    add eax, ecx
    shr eax, 8
    add eax, r10d
    shl eax, 8
    or r9d, eax

    // out_b = mul255(fg_b, cov) + mul255(bg_b, inv)
    mov eax, esi
    and eax, 0xFF
    imul eax, edx
    add eax, 128
    mov ecx, eax
    shr ecx, 8
    add eax, ecx
    shr eax, 8
    mov r10d, eax

    mov eax, edi
    and eax, 0xFF
    imul eax, r8d
    add eax, 128
    mov ecx, eax
    shr ecx, 8
    add eax, ecx
    shr eax, 8
    add eax, r10d
    or eax, r9d
    ret

.ret_bg:
    mov eax, edi
    ret

.ret_fg:
    mov eax, esi
    ret

// ----------------------------------------------------------------------------
// Internal: _paint_blend_white_rect(rdi=abi.Surface*, esi=x, edx=y, ecx=w, r8d=h, r9d=alpha_u8)
// Blends translucent white rgba(255, 255, 255, alpha_u8) over clipped rect [x, x+w) x [y, y+h).
// ----------------------------------------------------------------------------
_paint_blend_white_rect:
    frame save rbx, rbp, r12, r13, r14, r15, align 16
        test rdi, rdi
        jz .done
        mov rbx, qword [rdi + abi.Surface.pixels]
        test rbx, rbx
        jz .done
        test ecx, ecx
        jle .done
        test r8d, r8d
        jle .done
        and r9d, 0xFF
        jz .done

        // Clip X: [esi, r10d)
        lea r10d, [esi + ecx]
        test esi, esi
        jns .x0_ok
        xor esi, esi
.x0_ok:
        mov eax, dword [rdi + abi.Surface.width]
        cmp r10d, eax
        jle .x1_ok
        mov r10d, eax
.x1_ok:
        cmp esi, r10d
        jge .done
        sub r10d, esi                       // r10d = cw (> 0)

        // Clip Y: [edx, r8d)
        add r8d, edx
        test edx, edx
        jns .y0_ok
        xor edx, edx
.y0_ok:
        mov eax, dword [rdi + abi.Surface.height]
        cmp r8d, eax
        jle .y1_ok
        mov r8d, eax
.y1_ok:
        cmp edx, r8d
        jge .done
        sub r8d, edx                        // r8d = ch (> 0)

        mov ebp, dword [rdi + abi.Surface.stride_bytes]
        mov eax, edx
        imul rax, rbp
        add rbx, rax
        mov eax, esi
        shl rax, 2
        add rbx, rax                        // rbx = row start pixel ptr

        mov r12d, r10d                      // r12d = cw
        mov r13d, r8d                       // r13d = ch
        mov r14d, r9d                       // r14d = alpha_u8

.row_lp:
        xor r15d, r15d                      // col = 0..cw-1
.col_lp:
        cmp r15d, r12d
        jae .next_row
        mov edi, dword [rbx + r15 * 4]
        mov esi, 0x00FFFFFF
        mov edx, r14d
        call _paint_blend_over
        mov dword [rbx + r15 * 4], eax
        add r15d, 1
        jmp .col_lp

.next_row:
        add rbx, rbp
        sub r13d, 1
        jnz .row_lp

.done:
    end
    ret

// ----------------------------------------------------------------------------
// Internal: _paint_dim_rgb(edi=rgb24) -> eax=rgb24 (~80% brightness: (c * 204) >> 8)
// ----------------------------------------------------------------------------
_paint_dim_rgb:
    mov eax, edi
    shr eax, 16
    and eax, 0xFF
    imul eax, eax, 204
    shr eax, 8
    shl eax, 16
    mov ecx, eax

    mov eax, edi
    shr eax, 8
    and eax, 0xFF
    imul eax, eax, 204
    shr eax, 8
    shl eax, 8
    or ecx, eax

    mov eax, edi
    and eax, 0xFF
    imul eax, eax, 204
    shr eax, 8
    or eax, ecx
    ret

// ----------------------------------------------------------------------------
// Internal: _paint_blit_alpha(
//     rdi = abi.Surface*,
//     rsi = u8* cov_buf,
//     rdx = (dst_y_i32 << 32) | (dst_x_i32 & 0xFFFFFFFF),
//     rcx = (buf_h_u32 << 32) | (buf_w_u32 & 0xFFFFFFFF),
//     r8d = fg_rgb24,
//     r9  = abi.Rect* clip_rect (0 -> full surface)
// )
// Blits an 8-bit coverage buffer onto Surface using gamma boost + premultiplied src-over.
// ----------------------------------------------------------------------------
_paint_blit_alpha:
    frame save rbx, rbp, r12, r13, r14, r15, locals(surf: u64, buf: u64, dst_x: i32, dst_y: i32, buf_w: i32, buf_h: i32, x_start: i32, x_end: i32, y_end: i32, fg_rgb: u32, fg_opaque: u32, stride: u32), align 16
        test rdi, rdi
        jz .done
        test rsi, rsi
        jz .done
        mov rax, qword [rdi + abi.Surface.pixels]
        test rax, rax
        jz .done

        mov qword [rsp + frame.surf], rdi
        mov qword [rsp + frame.buf], rsi
        mov dword [rsp + frame.dst_x], edx
        sar rdx, 32
        mov dword [rsp + frame.dst_y], edx
        mov dword [rsp + frame.buf_w], ecx
        shr rcx, 32
        mov dword [rsp + frame.buf_h], ecx

        and r8d, 0x00FFFFFF
        mov dword [rsp + frame.fg_rgb], r8d
        or r8d, 0xFF000000
        mov dword [rsp + frame.fg_opaque], r8d

        mov eax, dword [rdi + abi.Surface.stride_bytes]
        mov dword [rsp + frame.stride], eax

        // Compute effective clip bounds: [r10d, r11d) x [r12d, r13d)
        xor r10d, r10d                          // clip_x0 = 0
        xor r12d, r12d                          // clip_y0 = 0
        mov r11d, dword [rdi + abi.Surface.width]   // clip_x1 = surf.width
        mov r13d, dword [rdi + abi.Surface.height]  // clip_y1 = surf.height

        test r9, r9
        jz .clip_ready

        mov eax, dword [r9 + abi.Rect.x]
        cmp eax, r10d
        jle .cx0_ok
        mov r10d, eax
.cx0_ok:
        mov eax, dword [r9 + abi.Rect.y]
        cmp eax, r12d
        jle .cy0_ok
        mov r12d, eax
.cy0_ok:
        mov eax, dword [r9 + abi.Rect.x]
        add eax, dword [r9 + abi.Rect.w]
        cmp eax, r11d
        jge .cx1_ok
        mov r11d, eax
.cx1_ok:
        mov eax, dword [r9 + abi.Rect.y]
        add eax, dword [r9 + abi.Rect.h]
        cmp eax, r13d
        jge .clip_ready
        mov r13d, eax

.clip_ready:
        cmp r10d, r11d
        jge .done
        cmp r12d, r13d
        jge .done

        // x_start = max(0, clip_x0 - dst_x), x_end = min(buf_w, clip_x1 - dst_x)
        mov eax, r10d
        sub eax, dword [rsp + frame.dst_x]
        test eax, eax
        jns .xs_ok
        xor eax, eax
.xs_ok:
        mov dword [rsp + frame.x_start], eax

        mov edx, r11d
        sub edx, dword [rsp + frame.dst_x]
        cmp edx, dword [rsp + frame.buf_w]
        jle .xe_ok
        mov edx, dword [rsp + frame.buf_w]
.xe_ok:
        cmp eax, edx
        jge .done
        mov dword [rsp + frame.x_end], edx

        // y_start = max(0, clip_y0 - dst_y), y_end = min(buf_h, clip_y1 - dst_y)
        mov r14d, r12d
        sub r14d, dword [rsp + frame.dst_y]
        test r14d, r14d
        jns .ys_ok
        xor r14d, r14d
.ys_ok:
        mov edx, r13d
        sub edx, dword [rsp + frame.dst_y]
        cmp edx, dword [rsp + frame.buf_h]
        jle .ye_ok
        mov edx, dword [rsp + frame.buf_h]
.ye_ok:
        cmp r14d, edx
        jge .done
        mov dword [rsp + frame.y_end], edx

        // Precompute initial row pointers:
        // rbx = surface pixel ptr at (dst_x + x_start, dst_y + y_start)
        // rbp = cov_buf ptr at (x_start, y_start)
        mov rax, qword [rsp + frame.surf]
        mov rbx, qword [rax + abi.Surface.pixels]
        mov eax, dword [rsp + frame.dst_y]
        add eax, r14d
        imul rax, rax, 1
        mov ecx, dword [rsp + frame.stride]
        imul rax, rcx
        add rbx, rax
        mov eax, dword [rsp + frame.dst_x]
        add eax, dword [rsp + frame.x_start]
        shl rax, 2
        add rbx, rax

        mov eax, r14d
        imul eax, dword [rsp + frame.buf_w]
        add eax, dword [rsp + frame.x_start]
        mov rbp, qword [rsp + frame.buf]
        add rbp, rax

        mov r12d, dword [rsp + frame.x_end]
        sub r12d, dword [rsp + frame.x_start]   // r12d = cols_to_draw (> 0)

.row_lp:
        cmp r14d, dword [rsp + frame.y_end]
        jge .done

        xor r15d, r15d                          // r15d = col offset 0..r12d-1
.col_lp:
        cmp r15d, r12d
        jge .next_row

        movzx edi, byte [rbp + r15]
        test edi, edi
        jz .next_col
        cmp edi, 255
        je .opaque_px

        call font.font_gamma_apply
        mov edx, eax                            // cov_gamma
        mov edi, dword [rbx + r15 * 4]          // bg_premul_argb
        mov esi, dword [rsp + frame.fg_rgb]
        call _paint_blend_over
        mov dword [rbx + r15 * 4], eax
        jmp .next_col

.opaque_px:
        mov eax, dword [rsp + frame.fg_opaque]
        mov dword [rbx + r15 * 4], eax

.next_col:
        add r15d, 1
        jmp .col_lp

.next_row:
        mov eax, dword [rsp + frame.stride]
        add rbx, rax
        mov eax, dword [rsp + frame.buf_w]
        add rbp, rax
        add r14d, 1
        jmp .row_lp

.done:
    end
    ret

// ----------------------------------------------------------------------------
// Internal: _paint_draw_disc12(rdi=abi.Surface*, esi=cx, edx=cy, ecx=rgb24)
// Draws a 12x12 anti-aliased filled circle centered at (cx, cy) using paint_tl_disc.
// ----------------------------------------------------------------------------
_paint_draw_disc12:
    frame save rbx, rbp, r12, r13, r14, r15, locals(pixels: u64, y0: i32, surf_w: i32, surf_h: i32, stride: u32), align 16
        test rdi, rdi
        jz .done
        mov rax, qword [rdi + abi.Surface.pixels]
        test rax, rax
        jz .done

        mov qword [rsp + frame.pixels], rax
        lea r12d, [esi - 6]                     // x0 = cx - 6
        lea eax, [edx - 6]
        mov dword [rsp + frame.y0], eax         // y0 = cy - 6
        mov eax, dword [rdi + abi.Surface.width]
        mov dword [rsp + frame.surf_w], eax
        mov eax, dword [rdi + abi.Surface.height]
        mov dword [rsp + frame.surf_h], eax
        mov eax, dword [rdi + abi.Surface.stride_bytes]
        mov dword [rsp + frame.stride], eax
        mov r13d, ecx
        and r13d, 0x00FFFFFF

        lea rbp, [paint_tl_disc]
        xor r14d, r14d                          // dy = 0..11
.row_lp:
        cmp r14d, 12
        jae .done
        mov eax, dword [rsp + frame.y0]
        add eax, r14d                           // py = y0 + dy
        test eax, eax
        js .next_row
        cmp eax, dword [rsp + frame.surf_h]
        jge .next_row

        mov ecx, dword [rsp + frame.stride]
        imul rax, rcx
        mov rbx, qword [rsp + frame.pixels]
        add rbx, rax                            // rbx = row ptr

        xor r15d, r15d                          // dx = 0..11
.col_lp:
        cmp r15d, 12
        jae .next_row
        lea eax, [r12d + r15d]                  // px = x0 + dx
        test eax, eax
        js .next_col
        cmp eax, dword [rsp + frame.surf_w]
        jge .next_col

        movzx edx, byte [rbp + r15]
        test edx, edx
        jz .next_col

        mov edi, dword [rbx + rax * 4]
        mov esi, r13d
        call _paint_blend_over
        lea ecx, [r12d + r15d]
        mov dword [rbx + rcx * 4], eax

.next_col:
        add r15d, 1
        jmp .col_lp

.next_row:
        add rbp, 12
        add r14d, 1
        jmp .row_lp

.done:
    end
    ret

// ----------------------------------------------------------------------------
// Internal: _paint_draw_glyph5(rdi=abi.Surface*, esi=cx, edx=cy, ecx=mask25, r8d=rgb24)
// Draws a crisp 5x5 opaque icon centered at (cx, cy).
// ----------------------------------------------------------------------------
_paint_draw_glyph5:
    frame save rbx, r12, r13, r14, r15, align 16
        test rdi, rdi
        jz .done
        mov r9, qword [rdi + abi.Surface.pixels]
        test r9, r9
        jz .done

        mov r10d, dword [rdi + abi.Surface.width]
        mov r11d, dword [rdi + abi.Surface.height]
        mov ebx, dword [rdi + abi.Surface.stride_bytes]
        lea r12d, [esi - 2]                     // x0 = cx - 2
        lea r13d, [edx - 2]                     // y0 = cy - 2
        mov r14d, ecx                           // 25-bit mask
        mov r15d, r8d
        and r15d, 0x00FFFFFF
        or r15d, 0xFF000000                     // opaque ARGB

        xor edx, edx                            // gy = 0..4
.row_lp:
        cmp edx, 5
        jae .done
        xor ecx, ecx                            // gx = 0..4
.col_lp:
        cmp ecx, 5
        jae .next_row
        shr r14d, 1
        jnc .next_col

        lea eax, [r13d + edx]                   // py
        test eax, eax
        js .next_col
        cmp eax, r11d
        jge .next_col

        lea esi, [r12d + ecx]                   // px
        test esi, esi
        js .next_col
        cmp esi, r10d
        jge .next_col

        imul rax, rbx
        shl rsi, 2
        add rax, rsi
        mov dword [r9 + rax], r15d

.next_col:
        add ecx, 1
        jmp .col_lp

.next_row:
        add edx, 1
        jmp .row_lp

.done:
    end
    ret

// ----------------------------------------------------------------------------
// Internal: _paint_apply_corner_px(edi=pixel, esi=mask_cov, edx=rim_cov) -> eax=new_pixel
// Applies optional frosted-glass rim highlight, then scales all 4 premultiplied
// channels (A, R, G, B) by mask_cov / 255. Preserves R,G,B <= A <= 255.
// ----------------------------------------------------------------------------
_paint_apply_corner_px:
    frame save rbx, align 16
        and esi, 0xFF
        jz .ret_zero
        mov ebx, esi                            // ebx = mask_cov (1..255)

        and edx, 0xFF
        jz .after_rim
        mov esi, 0x00FFFFFF
        call _paint_blend_over
        mov edi, eax

.after_rim:
        cmp ebx, 255
        je .ret_edi

        // Scale A
        mov eax, edi
        shr eax, 24
        imul eax, ebx
        add eax, 128
        mov ecx, eax
        shr ecx, 8
        add eax, ecx
        shr eax, 8
        shl eax, 24
        mov r8d, eax

        // Scale R
        mov eax, edi
        shr eax, 16
        and eax, 0xFF
        imul eax, ebx
        add eax, 128
        mov ecx, eax
        shr ecx, 8
        add eax, ecx
        shr eax, 8
        shl eax, 16
        or r8d, eax

        // Scale G
        mov eax, edi
        shr eax, 8
        and eax, 0xFF
        imul eax, ebx
        add eax, 128
        mov ecx, eax
        shr ecx, 8
        add eax, ecx
        shr eax, 8
        shl eax, 8
        or r8d, eax

        // Scale B
        mov eax, edi
        and eax, 0xFF
        imul eax, ebx
        add eax, 128
        mov ecx, eax
        shr ecx, 8
        add eax, ecx
        shr eax, 8
        or eax, r8d
        jmp .done

.ret_zero:
        xor eax, eax
        jmp .done

.ret_edi:
        mov eax, edi
.done:
    end
    ret

// ============================================================================
// 1. paint_resolve_color(edi=tagged_color_u32, esi=is_fg_u32, edx=is_bold_u32) -> eax=rgb24_u32
// ============================================================================
paint_resolve_color:
    mov eax, edi
    and eax, abi.COLOR_TAG_MASK
    jz .is_rgb
    cmp eax, abi.COLOR_TAG_INDEXED
    je .is_indexed

    // Default (COLOR_TAG_DEFAULT or unknown tag)
    mov eax, COLOR_BG_DEFAULT
    mov ecx, COLOR_FG_DEFAULT
    test esi, esi
    cmovnz eax, ecx
    ret

.is_rgb:
    mov eax, edi
    and eax, 0x00FFFFFF
    ret

.is_indexed:
    and edi, 0xFF
    // Bold brightens ANSI 0..7 -> 8..15 for foreground
    test esi, esi
    jz .no_bright
    test edx, edx
    jz .no_bright
    cmp edi, 8
    jae .no_bright
    add edi, 8
.no_bright:
    cmp edi, 16
    jae .chk_cube
    lea rcx, [paint_ansi16]
    mov eax, dword [rcx + rdi * 4]
    ret

.chk_cube:
    cmp edi, 232
    jae .is_gray
    // 6x6x6 RGB cube (16..231)
    mov eax, edi
    sub eax, 16
    xor edx, edx
    mov ecx, 36
    div ecx                                 // eax = r_idx, edx = rem (0..35)
    mov r8d, eax                            // r8d = r_idx
    mov eax, edx
    xor edx, edx
    mov ecx, 6
    div ecx                                 // eax = g_idx, edx = b_idx
    lea r9, [paint_cube6]
    movzx r8d, byte [r9 + r8]
    shl r8d, 16
    movzx eax, byte [r9 + rax]
    shl eax, 8
    or r8d, eax
    movzx eax, byte [r9 + rdx]
    or eax, r8d
    ret

.is_gray:
    // 24-step grayscale (232..255): v = 8 + (idx - 232) * 10
    sub edi, 232
    imul edi, edi, 10
    add edi, 8
    mov eax, edi
    shl eax, 8
    or eax, edi
    shl eax, 8
    or eax, edi
    ret

// ============================================================================
// 2. paint_premul_rgb(edi=rgb24_u32, esi=alpha_u32) -> eax=premul_argb32
// ============================================================================
paint_premul_rgb:
    test esi, esi
    jns .a_nonneg
    xor esi, esi
.a_nonneg:
    cmp esi, 255
    jle .a_ok
    mov esi, 255
.a_ok:
    test esi, esi
    jz .ret_zero
    cmp esi, 255
    je .ret_opaque

    // r = mul255((rgb >> 16) & 0xFF, alpha)
    mov eax, edi
    shr eax, 16
    and eax, 0xFF
    imul eax, esi
    add eax, 128
    mov ecx, eax
    shr ecx, 8
    add eax, ecx
    shr eax, 8
    shl eax, 16
    mov r8d, eax

    // g = mul255((rgb >> 8) & 0xFF, alpha)
    mov eax, edi
    shr eax, 8
    and eax, 0xFF
    imul eax, esi
    add eax, 128
    mov ecx, eax
    shr ecx, 8
    add eax, ecx
    shr eax, 8
    shl eax, 8
    or r8d, eax

    // b = mul255(rgb & 0xFF, alpha)
    mov eax, edi
    and eax, 0xFF
    imul eax, esi
    add eax, 128
    mov ecx, eax
    shr ecx, 8
    add eax, ecx
    shr eax, 8
    or r8d, eax

    shl esi, 24
    mov eax, r8d
    or eax, esi
    ret

.ret_zero:
    xor eax, eax
    ret

.ret_opaque:
    mov eax, edi
    and eax, 0x00FFFFFF
    or eax, 0xFF000000
    ret

// ============================================================================
// 3. paint_fill_rect(rdi=abi.Surface*, esi=x, edx=y, ecx=w, r8d=h, r9d=premul_argb32)
// ============================================================================
paint_fill_rect:
    test rdi, rdi
    jz .done
    mov r10, qword [rdi + abi.Surface.pixels]
    test r10, r10
    jz .done
    test ecx, ecx
    jle .done
    test r8d, r8d
    jle .done

    // Clip X: [esi, r11d)
    lea r11d, [esi + ecx]                   // x1 = x + w
    test esi, esi
    jns .x0_ok
    xor esi, esi
.x0_ok:
    mov eax, dword [rdi + abi.Surface.width]
    cmp r11d, eax
    jle .x1_ok
    mov r11d, eax
.x1_ok:
    cmp esi, r11d
    jge .done
    sub r11d, esi                           // r11d = cw (> 0)

    // Clip Y: [edx, r8d)
    add r8d, edx                            // y1 = y + h
    test edx, edx
    jns .y0_ok
    xor edx, edx
.y0_ok:
    mov eax, dword [rdi + abi.Surface.height]
    cmp r8d, eax
    jle .y1_ok
    mov r8d, eax
.y1_ok:
    cmp edx, r8d
    jge .done
    sub r8d, edx                            // r8d = ch (> 0)

    // Row stride & starting pixel ptr
    mov ecx, dword [rdi + abi.Surface.stride_bytes]
    mov eax, edx
    imul rax, rcx
    add r10, rax
    mov eax, esi
    shl rax, 2
    add r10, rax                            // r10 = dst row start

    mov rsi, rcx                            // rsi = stride_bytes
    mov eax, r9d                            // eax = premul_argb32
.row_lp:
    mov rdi, r10
    mov ecx, r11d
    rep stosd
    add r10, rsi
    sub r8d, 1
    jnz .row_lp

.done:
    ret

// ============================================================================
// 4. paint_draw_text_line(rdi=abi.Surface*, esi=x, edx=y, rcx=cstr, r8d=max_chars, r9d=fg_rgb24)
// ============================================================================
paint_draw_text_line:
    frame save rbx, rbp, r12, r13, r14, r15, align 16
        test rdi, rdi
        jz .done
        test rcx, rcx
        jz .done
        test r8d, r8d
        jle .done
        cmp qword [rdi + abi.Surface.pixels], 0
        je .done

        mov rbx, rdi                        // Surface*
        mov r12d, esi                       // cur_x
        mov r13d, edx                       // y
        mov rbp, rcx                        // cstr
        mov r14d, r8d                       // max_chars
        mov r15d, r9d                       // fg_rgb24
        and r15d, 0x00FFFFFF

.lp:
        test r14d, r14d
        jz .done
        movzx edi, byte [rbp]
        test edi, edi
        jz .done

        // Stop once cur_x >= surf.width
        cmp r12d, dword [rbx + abi.Surface.width]
        jge .done

        // Skip glyphs completely to the left of surface
        lea eax, [r12d + abi.GLYPH_W]
        test eax, eax
        jle .next_ch

        cmp edi, ' '
        je .next_ch

        xor esi, esi                        // Regular weight
        call font.font_ascii_glyph          // rax = 9x18 glyph ptr

        mov rdi, rbx
        mov rsi, rax
        mov edx, r13d
        shl rdx, 32
        mov eax, r12d
        or rdx, rax                         // rdx = (y << 32) | (cur_x & 0xFFFFFFFF)
        mov rcx, (abi.GLYPH_H << 32) | abi.GLYPH_W
        mov r8d, r15d
        xor r9d, r9d                        // full surface clip
        call _paint_blit_alpha

.next_ch:
        add rbp, 1
        add r12d, abi.GLYPH_W
        sub r14d, 1
        jmp .lp

.done:
    end
    ret

// ============================================================================
// 5a. paint_header_bar(rdi=abi.Surface*, rsi=layout.LayoutState*, edx=bg_alpha_u32, ecx=chrome_flags_u32)
// Renders Rotom's seamless smoked-glass CSD header + integrated Safari/Ghostty-style tabs:
// recessed header strip, whisper-thin bottom hairline, traffic lights, continuous active tab
// with 6px rounded top corners & glass rim, open inactive tabs with hover glow & separators,
// and a minimal '+' button right after the last tab.
// ============================================================================
paint_header_bar:
    frame save rbx, rbp, r12, r13, r14, r15, locals(tabs: abi.TabPlacement[abi.MAX_TABS], btn_rect: abi.Rect, act_argb: u32, tab_cnt: u32, chrome_flags: u32, hover_tab: u32, tab_hov: u32, tx: i32, ty: i32, tw: i32, cdy: i32, cdx: i32, c_cov: u32, c_rim: u32), align 16
        test rdi, rdi
        jz .done
        cmp qword [rdi + abi.Surface.pixels], 0
        je .done

        mov rbx, rdi                        // Surface*
        mov rbp, rsi                        // LayoutState*
        mov r12d, edx                       // bg_alpha
        mov dword [rsp + frame.chrome_flags], ecx
        mov eax, ecx
        shr eax, PAINT_CHROME_HOVER_TAB_SHIFT
        and eax, 0xFF
        mov dword [rsp + frame.hover_tab], eax

        // Clamp bg_alpha to [0, 255]
        test r12d, r12d
        jns .ba_nonneg
        xor r12d, r12d
.ba_nonneg:
        cmp r12d, 255
        jle .ba_ok
        mov r12d, 255
.ba_ok:
        // 1. Recessed smoked-glass header strip: #0B0D13 at min(bg_alpha + 14, 240)
        lea esi, [r12d + 14]
        cmp esi, 240
        jle .tba_ok
        mov esi, 240
.tba_ok:
        mov edi, COLOR_TABBAR_BG
        call paint_premul_rgb
        mov r9d, eax
        mov rdi, rbx
        xor esi, esi
        xor edx, edx
        mov ecx, dword [rbx + abi.Surface.width]
        mov r8d, abi.TABBAR_H
        call paint_fill_rect

        // 2. Whisper-thin bottom hairline: blend rgba(255, 255, 255, 22) across y = TABBAR_H - 1
        mov rdi, rbx
        xor esi, esi
        mov edx, abi.TABBAR_H - 1
        mov ecx, dword [rbx + abi.Surface.width]
        mov r8d, 1
        mov r9d, 22
        call _paint_blend_white_rect

        // 3. macOS Traffic-light CSD controls (Close/Min/Max at x=20,40,60, y=18)
        test dword [rsp + frame.chrome_flags], PAINT_CHROME_CSD
        jz .prep_tabs

        mov r13d, COLOR_TL_MUTED
        mov r14d, COLOR_TL_MUTED
        mov r15d, COLOR_TL_MUTED
        test dword [rsp + frame.chrome_flags], PAINT_CHROME_FOCUSED | PAINT_CHROME_HOVER_TL
        jz .draw_tl_discs
        mov r13d, COLOR_TL_CLOSE
        mov r14d, COLOR_TL_MIN
        mov r15d, COLOR_TL_MAX

.draw_tl_discs:
        mov rdi, rbx
        mov esi, 20
        mov edx, 18
        mov ecx, r13d
        call _paint_draw_disc12

        mov rdi, rbx
        mov esi, 40
        mov edx, 18
        mov ecx, r14d
        call _paint_draw_disc12

        mov rdi, rbx
        mov esi, 60
        mov edx, 18
        mov ecx, r15d
        call _paint_draw_disc12

        // Hover glyphs (x / - / +) when pointer hovers over traffic-light zone
        test dword [rsp + frame.chrome_flags], PAINT_CHROME_HOVER_TL
        jz .prep_tabs

        mov rdi, rbx
        mov esi, 20
        mov edx, 18
        mov ecx, TL_GLYPH_MASK_CLOSE
        mov r8d, COLOR_TL_GLYPH_CLOSE
        call _paint_draw_glyph5

        mov rdi, rbx
        mov esi, 40
        mov edx, 18
        mov ecx, TL_GLYPH_MASK_MIN
        mov r8d, COLOR_TL_GLYPH_MIN
        call _paint_draw_glyph5

        mov rdi, rbx
        mov esi, 60
        mov edx, 18
        mov ecx, TL_GLYPH_MASK_MAX
        mov r8d, COLOR_TL_GLYPH_MAX
        call _paint_draw_glyph5

.prep_tabs:
        // Active tab glass: exact terminal body color (#12141B) premultiplied at bg_alpha
        mov edi, COLOR_BG_DEFAULT
        mov esi, r12d
        call paint_premul_rgb
        mov dword [rsp + frame.act_argb], eax

        // 4. Integrated tabs (when LayoutState* != 0)
        test rbp, rbp
        jz .draw_new_btn

        mov rdi, rbp
        mov esi, dword [rbx + abi.Surface.width]
        lea rdx, [rsp + frame.tabs]
        mov ecx, abi.MAX_TABS
        call layout.layout_compute_tabs
        mov dword [rsp + frame.tab_cnt], eax

        xor r13d, r13d                      // r13d = i
.tab_lp:
        cmp r13d, dword [rsp + frame.tab_cnt]
        jae .draw_new_btn

        mov eax, r13d
        imul rax, rax, abi.TabPlacement.SIZE
        lea r14, [rsp + frame.tabs + rax]   // r14 = &tabs[i]

        mov eax, dword [r14 + abi.TabPlacement.rect + abi.Rect.x]
        mov dword [rsp + frame.tx], eax
        mov eax, dword [r14 + abi.TabPlacement.rect + abi.Rect.y]
        mov dword [rsp + frame.ty], eax
        mov eax, dword [r14 + abi.TabPlacement.rect + abi.Rect.w]
        mov dword [rsp + frame.tw], eax

        // tab_hov = (hover_tab == i + 1)
        xor eax, eax
        lea ecx, [r13d + 1]
        cmp ecx, dword [rsp + frame.hover_tab]
        sete al
        mov dword [rsp + frame.tab_hov], eax

        mov r15d, dword [r14 + abi.TabPlacement.is_active]
        test r15d, r15d
        jz .tab_inactive

        // --- Active Tab: continuous smoked glass rising from terminal body ---
        // Lower body [tx, ty+6, tw, th-6) -> y = 12..35 (erases bottom hairline)
        mov rdi, rbx
        mov esi, dword [rsp + frame.tx]
        mov edx, dword [rsp + frame.ty]
        add edx, 6
        mov ecx, dword [rsp + frame.tw]
        mov r8d, dword [r14 + abi.TabPlacement.rect + abi.Rect.h]
        sub r8d, 6
        mov r9d, dword [rsp + frame.act_argb]
        call paint_fill_rect

        // Top middle strip [tx+6, ty, tw-12, 6) -> y = 6..11
        mov rdi, rbx
        mov esi, dword [rsp + frame.tx]
        add esi, 6
        mov edx, dword [rsp + frame.ty]
        mov ecx, dword [rsp + frame.tw]
        sub ecx, 12
        mov r8d, 6
        mov r9d, dword [rsp + frame.act_argb]
        call paint_fill_rect

        // 6x6 AA rounded top-left & top-right corners + specular glass rim
        mov dword [rsp + frame.cdy], 0
.tc_y:
        mov eax, dword [rsp + frame.cdy]
        cmp eax, 6
        jae .tc_done
        add eax, dword [rsp + frame.ty]     // py = ty + cdy
        test eax, eax
        js .tc_ynext
        cmp eax, dword [rbx + abi.Surface.height]
        jge .tc_ynext

        // r15 = row pixel ptr at py
        mov ecx, dword [rbx + abi.Surface.stride_bytes]
        imul rax, rcx
        mov r15, qword [rbx + abi.Surface.pixels]
        add r15, rax

        mov dword [rsp + frame.cdx], 0
.tc_x:
        mov ecx, dword [rsp + frame.cdx]
        cmp ecx, 6
        jae .tc_ynext

        mov eax, dword [rsp + frame.cdy]
        imul eax, eax, 6
        add eax, ecx
        lea rdx, [paint_tab_corner_mask]
        movzx esi, byte [rdx + rax]
        mov dword [rsp + frame.c_cov], esi
        lea rdx, [paint_tab_corner_rim]
        movzx edx, byte [rdx + rax]
        mov dword [rsp + frame.c_rim], edx

        // Top-left corner pixel: px = tx + cdx
        mov eax, dword [rsp + frame.tx]
        add eax, dword [rsp + frame.cdx]
        test eax, eax
        js .tc_right
        cmp eax, dword [rbx + abi.Surface.width]
        jge .tc_right

        mov edi, dword [r15 + rax * 4]
        mov esi, dword [rsp + frame.act_argb]
        mov edx, dword [rsp + frame.c_cov]
        call _paint_lerp_premul
        mov edx, dword [rsp + frame.c_rim]
        test edx, edx
        jz .tc_store_l
        mov edi, eax
        mov esi, 0x00FFFFFF
        call _paint_blend_over
.tc_store_l:
        mov ecx, dword [rsp + frame.tx]
        add ecx, dword [rsp + frame.cdx]
        mov dword [r15 + rcx * 4], eax

.tc_right:
        // Top-right corner pixel: px = tx + tw - 1 - cdx
        mov eax, dword [rsp + frame.tx]
        add eax, dword [rsp + frame.tw]
        sub eax, 1
        sub eax, dword [rsp + frame.cdx]
        test eax, eax
        js .tc_xnext
        cmp eax, dword [rbx + abi.Surface.width]
        jge .tc_xnext

        mov edi, dword [r15 + rax * 4]
        mov esi, dword [rsp + frame.act_argb]
        mov edx, dword [rsp + frame.c_cov]
        call _paint_lerp_premul
        mov edx, dword [rsp + frame.c_rim]
        test edx, edx
        jz .tc_store_r
        mov edi, eax
        mov esi, 0x00FFFFFF
        call _paint_blend_over
.tc_store_r:
        mov ecx, dword [rsp + frame.tx]
        add ecx, dword [rsp + frame.tw]
        sub ecx, 1
        sub ecx, dword [rsp + frame.cdx]
        mov dword [r15 + rcx * 4], eax

.tc_xnext:
        add dword [rsp + frame.cdx], 1
        jmp .tc_x
.tc_ynext:
        add dword [rsp + frame.cdy], 1
        jmp .tc_y

.tc_done:
        mov r15d, 1                         // restore is_active = 1

        // Delicate 1px translucent white glass highlight (rgba(255,255,255,30)):
        // Left edge: x = tx, y = 12..35
        mov rdi, rbx
        mov esi, dword [rsp + frame.tx]
        mov edx, dword [rsp + frame.ty]
        add edx, 6
        mov ecx, 1
        mov r8d, dword [r14 + abi.TabPlacement.rect + abi.Rect.h]
        sub r8d, 6
        mov r9d, 30
        call _paint_blend_white_rect

        // Top edge: y = 6, x = tx+6..tx+tw-7
        mov rdi, rbx
        mov esi, dword [rsp + frame.tx]
        add esi, 6
        mov edx, dword [rsp + frame.ty]
        mov ecx, dword [rsp + frame.tw]
        sub ecx, 12
        mov r8d, 1
        mov r9d, 30
        call _paint_blend_white_rect

        // Right edge: x = tx+tw-1, y = 12..35 (NO bottom edge!)
        mov rdi, rbx
        mov esi, dword [rsp + frame.tx]
        add esi, dword [rsp + frame.tw]
        sub esi, 1
        mov edx, dword [rsp + frame.ty]
        add edx, 6
        mov ecx, 1
        mov r8d, dword [r14 + abi.TabPlacement.rect + abi.Rect.h]
        sub r8d, 6
        mov r9d, 30
        call _paint_blend_white_rect
        jmp .tab_title

.tab_inactive:
        // --- Inactive Tab: open on recessed header glass, soft hover glow ---
        cmp dword [rsp + frame.tab_hov], 0
        je .tab_title
        mov rdi, rbx
        mov esi, dword [rsp + frame.tx]
        add esi, 2
        mov edx, 7
        mov ecx, dword [rsp + frame.tw]
        sub ecx, 4
        mov r8d, 26
        mov r9d, 12
        call _paint_blend_white_rect

.tab_title:
        mov rdi, rbp
        mov esi, dword [r14 + abi.TabPlacement.tab_idx]
        call layout.layout_tab_title
        test rax, rax
        jz .tab_close
        mov rcx, rax                        // title_cstr

        // max_chars = (tw - 34) / GLYPH_W
        mov eax, dword [rsp + frame.tw]
        sub eax, 34
        jle .tab_close
        xor edx, edx
        mov r8d, abi.GLYPH_W
        div r8d
        test eax, eax
        jz .tab_close
        mov r8d, eax                        // max_chars

        mov rdi, rbx
        mov esi, dword [rsp + frame.tx]
        add esi, 12
        mov edx, 12
        mov r9d, COLOR_TAB_FG_ACT
        test r15d, r15d
        jnz .draw_title
        mov r9d, COLOR_TAB_FG_INACT
        cmp dword [rsp + frame.tab_hov], 0
        je .draw_title
        mov r9d, COLOR_TAB_FG_INACT_HOV
.draw_title:
        call paint_draw_text_line

.tab_close:
        // Subtle 'x' close button at (tx + tw - 18, 12)
        mov eax, dword [rsp + frame.tw]
        cmp eax, 24
        jl .tab_sep
        mov rdi, rbx
        mov esi, dword [rsp + frame.tx]
        add esi, eax
        sub esi, 18
        mov edx, 12
        lea rcx, [str_close_x]
        mov r8d, 1
        test r15d, r15d
        jz .close_inact
        mov r9d, COLOR_TAB_CLOSE_ACT
        cmp dword [rsp + frame.tab_hov], 0
        je .draw_close
        mov r9d, COLOR_TAB_CLOSE_ACT_HOV
        jmp .draw_close
.close_inact:
        mov r9d, COLOR_TAB_CLOSE_INACT
        cmp dword [rsp + frame.tab_hov], 0
        je .draw_close
        mov r9d, COLOR_TAB_CLOSE_HOV
.draw_close:
        call paint_draw_text_line

.tab_sep:
        // Inactive tab vertical separator at x = tx + tw - 1, y = 12..28
        // ONLY when i + 1 < tab_cnt AND tabs[i + 1].is_active == 0
        test r15d, r15d
        jnz .next_tab
        lea eax, [r13d + 1]
        cmp eax, dword [rsp + frame.tab_cnt]
        jae .next_tab
        imul rax, rax, abi.TabPlacement.SIZE
        cmp dword [rsp + frame.tabs + rax + abi.TabPlacement.is_active], 0
        jne .next_tab

        mov rdi, rbx
        mov esi, dword [rsp + frame.tx]
        add esi, dword [rsp + frame.tw]
        sub esi, 1
        mov edx, 12
        mov ecx, 1
        mov r8d, 17
        mov r9d, 18
        call _paint_blend_white_rect

.next_tab:
        add r13d, 1
        jmp .tab_lp

.draw_new_btn:
        // 5. Minimal '+' new-tab button right after the last tab
        cmp dword [rbx + abi.Surface.width], 38
        jl .done

        mov rdi, rbp
        mov esi, dword [rbx + abi.Surface.width]
        lea rdx, [rsp + frame.btn_rect]
        call layout.layout_new_tab_btn_rect

        mov r13d, COLOR_TAB_NEW_ARGB
        test dword [rsp + frame.chrome_flags], PAINT_CHROME_HOVER_NEW
        jz .draw_plus_cross

        // Soft hover glow across centered 22x22 area
        mov rdi, rbx
        mov esi, dword [rsp + frame.btn_rect + abi.Rect.x]
        add esi, 2
        mov edx, dword [rsp + frame.btn_rect + abi.Rect.y]
        add edx, 2
        mov ecx, 22
        mov r8d, 22
        mov r9d, 20
        call _paint_blend_white_rect
        mov r13d, COLOR_TAB_NEW_HOV_ARGB

.draw_plus_cross:
        // Pixel-centered 9x9 '+' cross at (btn.x + 13, btn.y + 13)
        // Horizontal bar: [cx-4..cx+4, cy]
        mov rdi, rbx
        mov esi, dword [rsp + frame.btn_rect + abi.Rect.x]
        add esi, 9                          // (btn.x + 13) - 4
        mov edx, dword [rsp + frame.btn_rect + abi.Rect.y]
        add edx, 13
        mov ecx, 9
        mov r8d, 1
        mov r9d, r13d
        call paint_fill_rect

        // Vertical bar: [cx, cy-4..cy+4]
        mov rdi, rbx
        mov esi, dword [rsp + frame.btn_rect + abi.Rect.x]
        add esi, 13
        mov edx, dword [rsp + frame.btn_rect + abi.Rect.y]
        add edx, 9                          // (btn.y + 13) - 4
        mov ecx, 1
        mov r8d, 9
        mov r9d, r13d
        call paint_fill_rect

.done:
    end
    ret

// ============================================================================
// 5b. paint_tabbar(rdi=abi.Surface*, rsi=layout.LayoutState*, edx=bg_alpha_u32)
// Backward-compatible wrapper calling paint_header_bar with focused CSD chrome.
// ============================================================================
paint_tabbar:
    mov ecx, PAINT_CHROME_FOCUSED | PAINT_CHROME_CSD
    jmp paint_header_bar

// ============================================================================
// 5c. paint_window_frame(rdi=abi.Surface*, esi=bg_alpha_u32, edx=win_state_u32, ecx=has_alpha_u32)
// Applies frosted-glass 1px inner specular rim + 10px AA rounded corners when
// floating CSD + ARGB alpha, or a crisp 1px square hairline when tiled/max/SSD.
// ============================================================================
paint_window_frame:
    frame save rbx, rbp, r12, r13, r14, r15, locals(surf: u64, pixels: u64, w: i32, h: i32, stride: u32, dy: i32, dx: i32, mask_cov: u32, rim_cov: u32), align 16
        test rdi, rdi
        jz .done
        mov rax, qword [rdi + abi.Surface.pixels]
        test rax, rax
        jz .done

        mov r12d, dword [rdi + abi.Surface.width]
        mov r13d, dword [rdi + abi.Surface.height]
        test r12d, r12d
        jle .done
        test r13d, r13d
        jle .done

        mov qword [rsp + frame.surf], rdi
        mov qword [rsp + frame.pixels], rax
        mov dword [rsp + frame.w], r12d
        mov dword [rsp + frame.h], r13d
        mov eax, dword [rdi + abi.Surface.stride_bytes]
        mov dword [rsp + frame.stride], eax

        // use_round = has_alpha && CSD && !(TILED|MAXIMIZED|FULLSCREEN) && w>=32 && h>=32
        test ecx, ecx
        jz .square_frame
        test edx, abi.WIN_STATE_CSD
        jz .square_frame
        test edx, abi.WIN_STATE_TILED | abi.WIN_STATE_MAXIMIZED | abi.WIN_STATE_FULLSCREEN
        jnz .square_frame
        cmp r12d, 32
        jl .square_frame
        cmp r13d, 32
        jl .square_frame

        // 1. Top straight specular rim: y=0, x=10..w-11, rgba(255,255,255,42)
        mov rbx, qword [rsp + frame.pixels]
        mov r14d, 10
        lea r15d, [r12d - 10]
.top_rim_lp:
        cmp r14d, r15d
        jge .bot_rim_prep
        mov edi, dword [rbx + r14 * 4]
        mov esi, 0x00FFFFFF
        mov edx, 42
        call _paint_blend_over
        mov dword [rbx + r14 * 4], eax
        add r14d, 1
        jmp .top_rim_lp

.bot_rim_prep:
        // 2. Bottom straight rim: y=h-1, x=10..w-11, rgba(255,255,255,26)
        mov eax, r13d
        sub eax, 1
        mov ecx, dword [rsp + frame.stride]
        imul rax, rcx
        mov rbx, qword [rsp + frame.pixels]
        add rbx, rax
        mov r14d, 10
        lea r15d, [r12d - 10]
.bot_rim_lp:
        cmp r14d, r15d
        jge .side_rim_prep
        mov edi, dword [rbx + r14 * 4]
        mov esi, 0x00FFFFFF
        mov edx, 26
        call _paint_blend_over
        mov dword [rbx + r14 * 4], eax
        add r14d, 1
        jmp .bot_rim_lp

.side_rim_prep:
        // 3. Left (x=0) & Right (x=w-1) straight rims: y=10..h-11, rgba(255,255,255,26)
        mov eax, 10
        mov ecx, dword [rsp + frame.stride]
        imul rax, rcx
        mov rbx, qword [rsp + frame.pixels]
        add rbx, rax
        mov r14d, 10
        lea r15d, [r13d - 10]
.side_rim_lp:
        cmp r14d, r15d
        jge .corners_prep

        // Left pixel (x=0)
        mov edi, dword [rbx]
        mov esi, 0x00FFFFFF
        mov edx, 26
        call _paint_blend_over
        mov dword [rbx], eax

        // Right pixel (x=w-1)
        lea eax, [r12d - 1]
        mov edi, dword [rbx + rax * 4]
        mov esi, 0x00FFFFFF
        mov edx, 26
        call _paint_blend_over
        lea ecx, [r12d - 1]
        mov dword [rbx + rcx * 4], eax

        mov eax, dword [rsp + frame.stride]
        add rbx, rax
        add r14d, 1
        jmp .side_rim_lp

.corners_prep:
        // 4. 10x10 AA rounded corner mask + rim mirrored to TL, TR, BL, BR
        mov dword [rsp + frame.dy], 0
.cy_lp:
        mov eax, dword [rsp + frame.dy]
        cmp eax, 10
        jae .done

        // rbx = top row (y = dy), rbp = bottom row (y = h - 1 - dy)
        mov ecx, dword [rsp + frame.stride]
        imul rax, rcx
        mov rbx, qword [rsp + frame.pixels]
        add rbx, rax

        mov eax, r13d
        sub eax, 1
        sub eax, dword [rsp + frame.dy]
        imul rax, rcx
        mov rbp, qword [rsp + frame.pixels]
        add rbp, rax

        mov dword [rsp + frame.dx], 0
.cx_lp:
        mov r14d, dword [rsp + frame.dx]
        cmp r14d, 10
        jae .cy_next

        // idx = dy * 10 + dx
        mov eax, dword [rsp + frame.dy]
        imul eax, eax, 10
        add eax, r14d
        lea rcx, [paint_corner_mask]
        movzx esi, byte [rcx + rax]
        lea rcx, [paint_corner_rim]
        movzx edx, byte [rcx + rax]

        // Fast skip untouched interior corner pixels
        cmp esi, 255
        jne .do_corner_px
        test edx, edx
        jz .cx_next

.do_corner_px:
        mov dword [rsp + frame.mask_cov], esi
        mov dword [rsp + frame.rim_cov], edx

        // r15d = mirrored x = w - 1 - dx
        mov r15d, r12d
        sub r15d, 1
        sub r15d, r14d

        // TL: (dx, dy)
        mov edi, dword [rbx + r14 * 4]
        call _paint_apply_corner_px
        mov dword [rbx + r14 * 4], eax

        // TR: (w - 1 - dx, dy)
        mov edi, dword [rbx + r15 * 4]
        mov esi, dword [rsp + frame.mask_cov]
        mov edx, dword [rsp + frame.rim_cov]
        call _paint_apply_corner_px
        mov dword [rbx + r15 * 4], eax

        // BL: (dx, h - 1 - dy)
        mov edi, dword [rbp + r14 * 4]
        mov esi, dword [rsp + frame.mask_cov]
        mov edx, dword [rsp + frame.rim_cov]
        call _paint_apply_corner_px
        mov dword [rbp + r14 * 4], eax

        // BR: (w - 1 - dx, h - 1 - dy)
        mov edi, dword [rbp + r15 * 4]
        mov esi, dword [rsp + frame.mask_cov]
        mov edx, dword [rsp + frame.rim_cov]
        call _paint_apply_corner_px
        mov dword [rbp + r15 * 4], eax

.cx_next:
        add dword [rsp + frame.dx], 1
        jmp .cx_lp

.cy_next:
        add dword [rsp + frame.dy], 1
        jmp .cy_lp

.square_frame:
        // Clean 1px square outer hairline (0xFF282D3E) along all 4 edges
        // Top
        mov rdi, qword [rsp + frame.surf]
        xor esi, esi
        xor edx, edx
        mov ecx, r12d
        mov r8d, 1
        mov r9d, COLOR_FRAME_HAIRLINE
        call paint_fill_rect
        // Bottom
        mov rdi, qword [rsp + frame.surf]
        xor esi, esi
        lea edx, [r13d - 1]
        mov ecx, r12d
        mov r8d, 1
        mov r9d, COLOR_FRAME_HAIRLINE
        call paint_fill_rect
        // Left
        mov rdi, qword [rsp + frame.surf]
        xor esi, esi
        xor edx, edx
        mov ecx, 1
        mov r8d, r13d
        mov r9d, COLOR_FRAME_HAIRLINE
        call paint_fill_rect
        // Right
        mov rdi, qword [rsp + frame.surf]
        lea esi, [r12d - 1]
        xor edx, edx
        mov ecx, 1
        mov r8d, r13d
        mov r9d, COLOR_FRAME_HAIRLINE
        call paint_fill_rect

.done:
    end
    ret

// ============================================================================
// 6. paint_dividers(rdi=abi.Surface*, rsi=abi.Rect* divs, edx=div_count)
// ============================================================================
paint_dividers:
    frame save rbx, r12, r13, align 16
        test rdi, rdi
        jz .done
        test rsi, rsi
        jz .done
        test edx, edx
        jle .done

        mov rbx, rdi                        // Surface*
        mov r12, rsi                        // Rect* divs
        mov r13d, edx                       // remaining count
.lp:
        mov rdi, rbx
        mov esi, dword [r12 + abi.Rect.x]
        mov edx, dword [r12 + abi.Rect.y]
        mov ecx, dword [r12 + abi.Rect.w]
        mov r8d, dword [r12 + abi.Rect.h]
        mov r9d, COLOR_DIVIDER_ARGB
        call paint_fill_rect

        add r12, abi.Rect.SIZE
        sub r13d, 1
        jnz .lp
.done:
    end
    ret

// ============================================================================
// 7. paint_pane(rdi=abi.Surface*, rsi=screen.Screen*, rdx=abi.Rect* pane_rect,
//               ecx=bg_alpha_u32, r8d=flags_u32, r9d=scale_u32)
// ============================================================================
paint_pane:
    frame save rbx, rbp, r12, r13, r14, r15, locals(proc_buf: u8[720], clip: abi.Rect, surf: u64, scr: u64, pane: u64, flags: u32, scale: u32, cell_w: u32, cell_h: u32, def_bg_argb: u32, do_full: u32, draw_cur: u32, dim_pane: u32, grid_x: i32, grid_y: i32, pane_r: i32, pane_b: i32, row_idx: u32, col_idx: u32, row_y: i32, cell_x: i32, cur_fg: u32, cur_bg: u32, cur_attrs: u32, cur_cp: u32, is_cur_cell: u32), align 16
        test rdi, rdi
        jz .done
        test rsi, rsi
        jz .done
        test rdx, rdx
        jz .done
        cmp qword [rdi + abi.Surface.pixels], 0
        je .done

        mov eax, dword [rdx + abi.Rect.w]
        test eax, eax
        jle .done
        mov eax, dword [rdx + abi.Rect.h]
        test eax, eax
        jle .done

        mov qword [rsp + frame.surf], rdi
        mov qword [rsp + frame.scr], rsi
        mov qword [rsp + frame.pane], rdx
        mov dword [rsp + frame.flags], r8d

        // Clamp scale to [1, 2]
        cmp r9d, 1
        jge .sc_min_ok
        mov r9d, 1
.sc_min_ok:
        cmp r9d, 2
        jle .sc_max_ok
        mov r9d, 2
.sc_max_ok:
        mov dword [rsp + frame.scale], r9d

        mov eax, abi.CELL_W
        imul eax, r9d
        mov dword [rsp + frame.cell_w], eax
        mov eax, abi.CELL_H
        imul eax, r9d
        mov dword [rsp + frame.cell_h], eax

        // Store pane clip rect & right/bottom bounds
        mov eax, dword [rdx + abi.Rect.x]
        mov dword [rsp + frame.clip + abi.Rect.x], eax
        lea r10d, [eax + abi.PANE_PAD_X]
        mov dword [rsp + frame.grid_x], r10d
        mov r10d, dword [rdx + abi.Rect.w]
        mov dword [rsp + frame.clip + abi.Rect.w], r10d
        add eax, r10d
        mov dword [rsp + frame.pane_r], eax

        mov eax, dword [rdx + abi.Rect.y]
        mov dword [rsp + frame.clip + abi.Rect.y], eax
        lea r10d, [eax + abi.PANE_PAD_Y]
        mov dword [rsp + frame.grid_y], r10d
        mov r10d, dword [rdx + abi.Rect.h]
        mov dword [rsp + frame.clip + abi.Rect.h], r10d
        add eax, r10d
        mov dword [rsp + frame.pane_b], eax

        // Default background premultiplied ARGB
        mov edi, COLOR_BG_DEFAULT
        mov esi, ecx
        call paint_premul_rgb
        mov dword [rsp + frame.def_bg_argb], eax

        // do_full = (flags & FORCE_FULL) || (scr.full_dirty != 0)
        mov rbx, qword [rsp + frame.scr]
        xor eax, eax
        test dword [rsp + frame.flags], PAINT_FLAG_FORCE_FULL
        jnz .set_full
        cmp dword [rbx + screen.Screen.full_dirty], 0
        je .store_full
.set_full:
        mov eax, 1
.store_full:
        mov dword [rsp + frame.do_full], eax

        // draw_cur = active_pane && scroll_offset==0 && cursor_visible && cursor_blink_on
        xor eax, eax
        test dword [rsp + frame.flags], PAINT_FLAG_ACTIVE_PANE
        jz .store_cur
        test dword [rsp + frame.flags], PAINT_FLAG_CURSOR_BLINK
        jz .store_cur
        cmp dword [rbx + screen.Screen.scroll_offset], 0
        jne .store_cur
        test dword [rbx + screen.Screen.modes], screen.SCREEN_MODE_CURSOR_VISIBLE
        jz .store_cur
        mov eax, 1
.store_cur:
        mov dword [rsp + frame.draw_cur], eax

        // dim_pane = (!active_pane) && multi_pane
        xor eax, eax
        test dword [rsp + frame.flags], PAINT_FLAG_ACTIVE_PANE
        jnz .store_dim
        test dword [rsp + frame.flags], PAINT_FLAG_MULTI_PANE
        jz .store_dim
        mov eax, 1
.store_dim:
        mov dword [rsp + frame.dim_pane], eax

        // If full repaint, clear entire pane rect (including padding)
        cmp dword [rsp + frame.do_full], 0
        je .rows_start
        mov rdi, qword [rsp + frame.surf]
        mov rdx, qword [rsp + frame.pane]
        mov esi, dword [rdx + abi.Rect.x]
        mov ecx, dword [rdx + abi.Rect.w]
        mov r8d, dword [rdx + abi.Rect.h]
        mov edx, dword [rdx + abi.Rect.y]
        mov r9d, dword [rsp + frame.def_bg_argb]
        call paint_fill_rect

.rows_start:
        mov dword [rsp + frame.row_idx], 0

.row_lp:
        mov rbx, qword [rsp + frame.scr]
        mov eax, dword [rsp + frame.row_idx]
        cmp eax, dword [rbx + screen.Screen.rows]
        jae .after_rows

        // row_y = grid_y + row_idx * cell_h
        mov ecx, eax
        imul ecx, dword [rsp + frame.cell_h]
        add ecx, dword [rsp + frame.grid_y]
        cmp ecx, dword [rsp + frame.pane_b]
        jge .after_rows
        mov dword [rsp + frame.row_y], ecx

        // Skip clean row unless do_full != 0
        cmp dword [rsp + frame.do_full], 0
        jne .row_dirty
        cmp byte [rbx + screen.Screen.dirty_rows + rax], 0
        je .next_row

.row_dirty:
        mov rdi, rbx
        mov esi, eax
        call screen.screen_row_ptr
        mov rbp, rax                        // rbp = Cell* for current row

        mov dword [rsp + frame.col_idx], 0

.col_lp:
        mov rbx, qword [rsp + frame.scr]
        mov eax, dword [rsp + frame.col_idx]
        cmp eax, dword [rbx + screen.Screen.cols]
        jae .next_row

        // cell_x = grid_x + col_idx * cell_w
        mov ecx, eax
        imul ecx, dword [rsp + frame.cell_w]
        add ecx, dword [rsp + frame.grid_x]
        cmp ecx, dword [rsp + frame.pane_r]
        jge .next_row
        mov dword [rsp + frame.cell_x], ecx

        // Cell pointer r12 = &row[col_idx]
        mov edx, eax
        shl rdx, 4
        lea r12, [rbp + rdx]

        mov r13d, dword [r12 + abi.Cell.cp]
        mov dword [rsp + frame.cur_cp], r13d
        movzx r14d, word [r12 + abi.Cell.attrs]
        mov dword [rsp + frame.cur_attrs], r14d

        // Check if cursor is on this cell
        xor r15d, r15d
        cmp dword [rsp + frame.draw_cur], 0
        je .chk_cur_done
        mov eax, dword [rsp + frame.row_idx]
        cmp eax, dword [rbx + screen.Screen.cur_row]
        jne .chk_cur_done
        mov eax, dword [rsp + frame.col_idx]
        cmp eax, dword [rbx + screen.Screen.cur_col]
        jne .chk_cur_done
        mov r15d, 1
.chk_cur_done:
        mov dword [rsp + frame.is_cur_cell], r15d

        // Focused block cursor overrides fg/bg
        test r15d, r15d
        jz .normal_colors
        test dword [rsp + frame.flags], PAINT_FLAG_WIN_FOCUSED
        jz .normal_colors
        cmp byte [rbx + screen.Screen.cursor_style], abi.CURSOR_BLOCK
        jne .normal_colors

        mov dword [rsp + frame.cur_bg], COLOR_CURSOR_ARGB
        mov dword [rsp + frame.cur_fg], COLOR_CURSOR_TEXT
        jmp .fill_cell_bg

.normal_colors:
        // is_bold in r13d temporarily
        xor r13d, r13d
        test r14d, abi.ATTR_BOLD
        setnz r13b

        test r14d, abi.ATTR_INVERSE
        jnz .inv_colors

        // Normal (non-inverse)
        mov edi, dword [r12 + abi.Cell.fg]
        mov esi, 1
        mov edx, r13d
        call paint_resolve_color
        mov r15d, eax                       // r15d = fg_rgb

        mov edi, dword [r12 + abi.Cell.bg]
        cmp edi, abi.COLOR_DEFAULT
        jne .explicit_bg
        mov eax, dword [rsp + frame.def_bg_argb]
        jmp .store_colors
.explicit_bg:
        xor esi, esi
        xor edx, edx
        call paint_resolve_color
        or eax, 0xFF000000
        jmp .store_colors

.inv_colors:
        // Inverse: fg comes from cell.bg, bg comes from cell.fg (opaque!)
        mov edi, dword [r12 + abi.Cell.bg]
        xor esi, esi
        xor edx, edx
        call paint_resolve_color
        mov r15d, eax                       // r15d = fg_rgb

        mov edi, dword [r12 + abi.Cell.fg]
        mov esi, 1
        mov edx, r13d
        call paint_resolve_color
        or eax, 0xFF000000                  // opaque bg

.store_colors:
        mov dword [rsp + frame.cur_bg], eax

        // Apply ATTR_DIM or inactive-pane dimming to fg_rgb
        test r14d, abi.ATTR_DIM
        jnz .do_dim
        cmp dword [rsp + frame.dim_pane], 0
        je .no_dim
.do_dim:
        mov edi, r15d
        call _paint_dim_rgb
        mov r15d, eax
.no_dim:
        mov dword [rsp + frame.cur_fg], r15d

.fill_cell_bg:
        // Clipped cell width & height inside pane_rect
        mov ecx, dword [rsp + frame.pane_r]
        sub ecx, dword [rsp + frame.cell_x]
        cmp ecx, dword [rsp + frame.cell_w]
        jle .cw_ok
        mov ecx, dword [rsp + frame.cell_w]
.cw_ok:
        mov r8d, dword [rsp + frame.pane_b]
        sub r8d, dword [rsp + frame.row_y]
        cmp r8d, dword [rsp + frame.cell_h]
        jle .ch_ok
        mov r8d, dword [rsp + frame.cell_h]
.ch_ok:
        mov rdi, qword [rsp + frame.surf]
        mov esi, dword [rsp + frame.cell_x]
        mov edx, dword [rsp + frame.row_y]
        mov r9d, dword [rsp + frame.cur_bg]
        call paint_fill_rect

        // Draw glyph unless ATTR_HIDDEN or blank or continuation cell (width==0)
        test dword [rsp + frame.cur_attrs], abi.ATTR_HIDDEN
        jnz .decorations
        cmp byte [r12 + abi.Cell.width], 0
        je .decorations
        mov edi, dword [rsp + frame.cur_cp]
        test edi, edi
        jz .decorations
        cmp edi, ' '
        je .decorations

        call font.font_is_procedural
        test eax, eax
        jz .draw_ascii

        // Procedural glyph at full (cell_w, cell_h)
        mov edi, dword [rsp + frame.cur_cp]
        lea rsi, [rsp + frame.proc_buf]
        mov edx, dword [rsp + frame.cell_w]
        mov ecx, dword [rsp + frame.cell_h]
        call font.font_rasterize_procedural

        mov rdi, qword [rsp + frame.surf]
        lea rsi, [rsp + frame.proc_buf]
        mov edx, dword [rsp + frame.row_y]
        shl rdx, 32
        mov eax, dword [rsp + frame.cell_x]
        or rdx, rax
        mov ecx, dword [rsp + frame.cell_h]
        shl rcx, 32
        mov eax, dword [rsp + frame.cell_w]
        or rcx, rax
        mov r8d, dword [rsp + frame.cur_fg]
        lea r9, [rsp + frame.clip]
        call _paint_blit_alpha
        jmp .decorations

.draw_ascii:
        mov edi, dword [rsp + frame.cur_cp]
        xor esi, esi
        test dword [rsp + frame.cur_attrs], abi.ATTR_BOLD
        setnz sil
        call font.font_ascii_glyph          // rax = 9x18 glyph ptr

        cmp dword [rsp + frame.scale], 2
        je .ascii_2x

        // Scale 1x: blit directly at (cell_x, row_y + 1)
        mov rdi, qword [rsp + frame.surf]
        mov rsi, rax
        mov edx, dword [rsp + frame.row_y]
        add edx, 1
        shl rdx, 32
        mov eax, dword [rsp + frame.cell_x]
        or rdx, rax
        mov rcx, (abi.GLYPH_H << 32) | abi.GLYPH_W
        mov r8d, dword [rsp + frame.cur_fg]
        lea r9, [rsp + frame.clip]
        call _paint_blit_alpha
        jmp .decorations

.ascii_2x:
        // Expand 9x18 glyph into 18x36 in proc_buf (2x2 blocks)
        mov rsi, rax
        lea rdi, [rsp + frame.proc_buf]
        xor r8d, r8d                        // gy = 0..17
.sc2_y:
        cmp r8d, abi.GLYPH_H
        jae .sc2_blit
        xor r9d, r9d                        // gx = 0..8
.sc2_x:
        cmp r9d, abi.GLYPH_W
        jae .sc2_ynext
        movzx eax, byte [rsi + r9]
        mov byte [rdi + r9 * 2 + 0], al
        mov byte [rdi + r9 * 2 + 1], al
        mov byte [rdi + r9 * 2 + 18], al
        mov byte [rdi + r9 * 2 + 19], al
        add r9d, 1
        jmp .sc2_x
.sc2_ynext:
        add rsi, abi.GLYPH_W
        add rdi, abi.GLYPH_W * 4            // 2 output rows * 18 bytes = 36 bytes
        add r8d, 1
        jmp .sc2_y

.sc2_blit:
        mov rdi, qword [rsp + frame.surf]
        lea rsi, [rsp + frame.proc_buf]
        mov edx, dword [rsp + frame.row_y]
        add edx, 2                          // 1 * scale vertically centered
        shl rdx, 32
        mov eax, dword [rsp + frame.cell_x]
        or rdx, rax
        mov rcx, ((abi.GLYPH_H * 2) << 32) | (abi.GLYPH_W * 2)
        mov r8d, dword [rsp + frame.cur_fg]
        lea r9, [rsp + frame.clip]
        call _paint_blit_alpha

.decorations:
        // Underline: 1px line at y = cell_h - 2 in fg color
        test dword [rsp + frame.cur_attrs], abi.ATTR_UNDERLINE
        jz .chk_strike
        mov edx, dword [rsp + frame.row_y]
        add edx, dword [rsp + frame.cell_h]
        sub edx, 2
        cmp edx, dword [rsp + frame.pane_b]
        jge .chk_strike
        mov ecx, dword [rsp + frame.pane_r]
        sub ecx, dword [rsp + frame.cell_x]
        cmp ecx, dword [rsp + frame.cell_w]
        jle .ul_w_ok
        mov ecx, dword [rsp + frame.cell_w]
.ul_w_ok:
        mov rdi, qword [rsp + frame.surf]
        mov esi, dword [rsp + frame.cell_x]
        mov r8d, 1
        mov r9d, dword [rsp + frame.cur_fg]
        or r9d, 0xFF000000
        call paint_fill_rect

.chk_strike:
        // Strikethrough: 1px line at y = cell_h / 2 in fg color
        test dword [rsp + frame.cur_attrs], abi.ATTR_STRIKE
        jz .chk_cursor_overlay
        mov edx, dword [rsp + frame.cell_h]
        shr edx, 1
        add edx, dword [rsp + frame.row_y]
        cmp edx, dword [rsp + frame.pane_b]
        jge .chk_cursor_overlay
        mov ecx, dword [rsp + frame.pane_r]
        sub ecx, dword [rsp + frame.cell_x]
        cmp ecx, dword [rsp + frame.cell_w]
        jle .st_w_ok
        mov ecx, dword [rsp + frame.cell_w]
.st_w_ok:
        mov rdi, qword [rsp + frame.surf]
        mov esi, dword [rsp + frame.cell_x]
        mov r8d, 1
        mov r9d, dword [rsp + frame.cur_fg]
        or r9d, 0xFF000000
        call paint_fill_rect

.chk_cursor_overlay:
        cmp dword [rsp + frame.is_cur_cell], 0
        je .next_col

        test dword [rsp + frame.flags], PAINT_FLAG_WIN_FOCUSED
        jz .cur_hollow

        mov rbx, qword [rsp + frame.scr]
        movzx eax, byte [rbx + screen.Screen.cursor_style]
        cmp eax, abi.CURSOR_UNDERLINE
        je .cur_underline
        cmp eax, abi.CURSOR_BEAM
        je .cur_beam
        jmp .next_col

.cur_hollow:
        // Unfocused window: 1px hollow rectangle outline around cursor cell in #E6E9EF
        // Top edge
        mov rdi, qword [rsp + frame.surf]
        mov esi, dword [rsp + frame.cell_x]
        mov edx, dword [rsp + frame.row_y]
        mov ecx, dword [rsp + frame.cell_w]
        mov r8d, 1
        mov r9d, COLOR_CURSOR_ARGB
        call paint_fill_rect
        // Bottom edge
        mov rdi, qword [rsp + frame.surf]
        mov esi, dword [rsp + frame.cell_x]
        mov edx, dword [rsp + frame.row_y]
        add edx, dword [rsp + frame.cell_h]
        sub edx, 1
        mov ecx, dword [rsp + frame.cell_w]
        mov r8d, 1
        mov r9d, COLOR_CURSOR_ARGB
        call paint_fill_rect
        // Left edge
        mov rdi, qword [rsp + frame.surf]
        mov esi, dword [rsp + frame.cell_x]
        mov edx, dword [rsp + frame.row_y]
        mov ecx, 1
        mov r8d, dword [rsp + frame.cell_h]
        mov r9d, COLOR_CURSOR_ARGB
        call paint_fill_rect
        // Right edge
        mov rdi, qword [rsp + frame.surf]
        mov esi, dword [rsp + frame.cell_x]
        add esi, dword [rsp + frame.cell_w]
        sub esi, 1
        mov edx, dword [rsp + frame.row_y]
        mov ecx, 1
        mov r8d, dword [rsp + frame.cell_h]
        mov r9d, COLOR_CURSOR_ARGB
        call paint_fill_rect
        jmp .next_col

.cur_underline:
        // 2 * scale px thick bar at bottom of cell
        mov r8d, dword [rsp + frame.scale]
        shl r8d, 1
        mov edx, dword [rsp + frame.row_y]
        add edx, dword [rsp + frame.cell_h]
        sub edx, r8d
        mov rdi, qword [rsp + frame.surf]
        mov esi, dword [rsp + frame.cell_x]
        mov ecx, dword [rsp + frame.cell_w]
        mov r9d, COLOR_CURSOR_ARGB
        call paint_fill_rect
        jmp .next_col

.cur_beam:
        // 2 * scale px thick vertical bar at left edge of cell
        mov ecx, dword [rsp + frame.scale]
        shl ecx, 1
        mov rdi, qword [rsp + frame.surf]
        mov esi, dword [rsp + frame.cell_x]
        mov edx, dword [rsp + frame.row_y]
        mov r8d, dword [rsp + frame.cell_h]
        mov r9d, COLOR_CURSOR_ARGB
        call paint_fill_rect

.next_col:
        add dword [rsp + frame.col_idx], 1
        jmp .col_lp

.next_row:
        add dword [rsp + frame.row_idx], 1
        jmp .row_lp

.after_rows:
        // Active split-pane 2px #7AA2F7 top accent bar when multiple panes exist
        mov eax, dword [rsp + frame.flags]
        and eax, PAINT_FLAG_ACTIVE_PANE | PAINT_FLAG_MULTI_PANE
        cmp eax, PAINT_FLAG_ACTIVE_PANE | PAINT_FLAG_MULTI_PANE
        jne .done

        mov rdi, qword [rsp + frame.surf]
        mov rdx, qword [rsp + frame.pane]
        mov esi, dword [rdx + abi.Rect.x]
        mov ecx, dword [rdx + abi.Rect.w]
        mov edx, dword [rdx + abi.Rect.y]
        mov r8d, 2
        mov r9d, COLOR_ACCENT_ARGB
        call paint_fill_rect

.done:
    end
    ret

// ============================================================================
// 8. paint_test_card(rdi=abi.Surface*, esi=bg_alpha_u32)
// Renders a translucent smoked-glass alpha test card with opaque RGB truecolor
// swatches, box-drawing frame, and "ROTOM ALPHA TEST" text.
// ============================================================================
paint_test_card:
    frame save rbx, r12, r13, r14, align 16
        test rdi, rdi
        jz .done
        cmp qword [rdi + abi.Surface.pixels], 0
        je .done

        mov rbx, rdi                        // Surface*
        mov r12d, esi                       // bg_alpha

        // Translucent glass background across entire surface
        mov edi, COLOR_BG_DEFAULT
        mov esi, r12d
        call paint_premul_rgb
        mov r9d, eax
        mov rdi, rbx
        xor esi, esi
        xor edx, edx
        mov ecx, dword [rbx + abi.Surface.width]
        mov r8d, dword [rbx + abi.Surface.height]
        call paint_fill_rect

        // Outer box frame inset by 16px in opaque accent #7AA2F7
        mov r13d, dword [rbx + abi.Surface.width]
        sub r13d, 32
        jle .draw_title
        mov r14d, dword [rbx + abi.Surface.height]
        sub r14d, 32
        jle .draw_title

        // Top 2px accent border
        mov rdi, rbx
        mov esi, 16
        mov edx, 16
        mov ecx, r13d
        mov r8d, 2
        mov r9d, COLOR_ACCENT_ARGB
        call paint_fill_rect

        // Bottom 1px border
        mov rdi, rbx
        mov esi, 16
        lea edx, [r14d + 15]
        mov ecx, r13d
        mov r8d, 1
        mov r9d, COLOR_ACCENT_ARGB
        call paint_fill_rect

        // Left 1px border
        mov rdi, rbx
        mov esi, 16
        mov edx, 16
        mov ecx, 1
        mov r8d, r14d
        mov r9d, COLOR_ACCENT_ARGB
        call paint_fill_rect

        // Right 1px border
        mov rdi, rbx
        lea esi, [r13d + 15]
        mov edx, 16
        mov ecx, 1
        mov r8d, r14d
        mov r9d, COLOR_ACCENT_ARGB
        call paint_fill_rect

.draw_title:
        // "ROTOM ALPHA TEST" crisp anti-aliased text
        mov rdi, rbx
        mov esi, 32
        mov edx, 36
        lea rcx, [str_alpha_test]
        mov r8d, 16
        mov r9d, COLOR_FG_DEFAULT
        call paint_draw_text_line

        // 7 opaque truecolor RGB swatches at y=72, 64x48 each, 12px gap
        xor r13d, r13d                      // swatch index 0..6
        mov r14d, 32                        // swatch x
.sw_lp:
        cmp r13d, 7
        jae .done
        lea rax, [paint_test_swatches]
        mov r9d, dword [rax + r13 * 4]
        mov rdi, rbx
        mov esi, r14d
        mov edx, 72
        mov ecx, 64
        mov r8d, 48
        call paint_fill_rect

        add r14d, 76
        add r13d, 1
        jmp .sw_lp

.done:
    end
    ret

// ============================================================================
// Read-Only Palette Tables & Static UI Strings
// ============================================================================

align 16
paint_ansi16:
    // 0..7: TokyoNight / macOS Smoked-Glass ANSI normal
    dword 0x001A1D28, 0x00F7768E, 0x009ECE6A, 0x00E0AF68
    dword 0x007AA2F7, 0x00BB9AF7, 0x007DCFFF, 0x00C0CAF5
    // 8..15: Bright ANSI
    dword 0x00565F89, 0x00FF899D, 0x00B9F27C, 0x00FFCB6B
    dword 0x008DB0FF, 0x00D0A9FF, 0x00A4DAFF, 0x00FFFFFF

align 16
paint_cube6:
    byte 0, 95, 135, 175, 215, 255

align 16
paint_test_swatches:
    dword 0xFFF7768E, 0xFF9ECE6A, 0xFF7AA2F7, 0xFFE0AF68
    dword 0xFFBB9AF7, 0xFF7DCFFF, 0xFFFFFFFF

str_close_x:
    byte "x", 0

str_alpha_test:
    byte "ROTOM ALPHA TEST", 0

// 12x12 (144-byte) precomputed 8-bit AA coverage disc table (radius 6px, 16x16 SSAA)
align 16
paint_tl_disc:
    byte   0,   0,   8, 114, 205, 249, 249, 205, 114,   8,   0,   0
    byte   0,  28, 212, 255, 255, 255, 255, 255, 255, 212,  28,   0
    byte   8, 212, 255, 255, 255, 255, 255, 255, 255, 255, 212,   8
    byte 114, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 114
    byte 205, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 205
    byte 249, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 249
    byte 249, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 249
    byte 205, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 205
    byte 114, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 114
    byte   8, 212, 255, 255, 255, 255, 255, 255, 255, 255, 212,   8
    byte   0,  28, 212, 255, 255, 255, 255, 255, 255, 212,  28,   0
    byte   0,   0,   8, 114, 205, 249, 249, 205, 114,   8,   0,   0

// 10x10 (100-byte) precomputed 8-bit AA rounded corner mask (radius 10px, 16x16 SSAA)
align 16
paint_corner_mask:
    byte   0,   0,   0,   0,   0,   8,  92, 173, 225, 252
    byte   0,   0,   0,   0,  88, 229, 255, 255, 255, 255
    byte   0,   0,   3, 151, 255, 255, 255, 255, 255, 255
    byte   0,   0, 151, 255, 255, 255, 255, 255, 255, 255
    byte   0,  88, 255, 255, 255, 255, 255, 255, 255, 255
    byte   8, 229, 255, 255, 255, 255, 255, 255, 255, 255
    byte  92, 255, 255, 255, 255, 255, 255, 255, 255, 255
    byte 173, 255, 255, 255, 255, 255, 255, 255, 255, 255
    byte 225, 255, 255, 255, 255, 255, 255, 255, 255, 255
    byte 252, 255, 255, 255, 255, 255, 255, 255, 255, 255

// 10x10 (100-byte) precomputed 1px frosted-glass specular corner rim alpha (16x16 SSAA)
align 16
paint_corner_rim:
    byte   0,   0,   0,   0,   0,   1,  12,  23,  30,  34
    byte   0,   0,   0,   0,  12,  30,  24,  12,   4,   1
    byte   0,   0,   0,  20,  28,   7,   0,   0,   0,   0
    byte   0,   0,  20,  25,   2,   0,   0,   0,   0,   0
    byte   0,  12,  28,   2,   0,   0,   0,   0,   0,   0
    byte   1,  30,   7,   0,   0,   0,   0,   0,   0,   0
    byte  12,  24,   0,   0,   0,   0,   0,   0,   0,   0
    byte  23,  12,   0,   0,   0,   0,   0,   0,   0,   0
    byte  30,   4,   0,   0,   0,   0,   0,   0,   0,   0
    byte  34,   1,   0,   0,   0,   0,   0,   0,   0,   0

// 6x6 (36-byte) precomputed 8-bit AA rounded top-corner coverage table (radius 6px, 16x16 SSAA)
align 16
paint_tab_corner_mask:
    byte   0,   0,   8, 114, 205, 249
    byte   0,  28, 212, 255, 255, 255
    byte   8, 212, 255, 255, 255, 255
    byte 114, 255, 255, 255, 255, 255
    byte 205, 255, 255, 255, 255, 255
    byte 249, 255, 255, 255, 255, 255

// 6x6 (36-byte) precomputed 1px inner glass highlight for active tab top corners (max alpha 30, 16x16 SSAA)
align 16
paint_tab_corner_rim:
    byte   0,   0,   1,  13,  24,  29
    byte   0,   3,  25,  21,   7,   1
    byte   1,  25,  13,   0,   0,   0
    byte  13,  21,   0,   0,   0,   0
    byte  24,   7,   0,   0,   0,   0
    byte  29,   1,   0,   0,   0,   0

end
