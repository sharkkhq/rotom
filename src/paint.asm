// src/paint.asm — Layer 2: Premultiplied ARGB8888 Renderer, Smoked-Glass Tab Bar,
// Split Dividers, Cell Grid, Cursor Styles & Alpha Test Card
// Dependencies: Layer 0 (abi.asm), Layer 1 (font.asm), Layer 2 (screen.asm, layout.asm)
// Every pixel written to abi.Surface.pixels is premultiplied 0xAARRGGBB (R,G,B <= A).
// All routines use SysV AMD64 ABI and have machine-checkable contracts.

bits 64

import "abi.asm" as abi
import "font.asm" as font
import "icons.asm" as icons
import "screen.asm" as screen
import "layout.asm" as layout

// ============================================================================
// Palette, UI Colors & Style / Flag Constants
// ============================================================================

COLOR_BG_TAHOE     = 0x0014151B
COLOR_BG_CLASSIC   = 0x001C1C1E
COLOR_BG_MINIMAL   = 0x000F1117
COLOR_BG_DEFAULT   = COLOR_BG_TAHOE

COLOR_FG_TAHOE     = 0x00E6E9EF
COLOR_FG_CLASSIC   = 0x00F5F5F7
COLOR_FG_MINIMAL   = 0x00E6E9EF
COLOR_FG_DEFAULT   = COLOR_FG_TAHOE

COLOR_ACCENT             = 0x007AA2F7
COLOR_ACCENT_ARGB        = 0xFF7AA2F7
COLOR_ACCENT_CLASSIC     = 0x000A84FF
COLOR_ACCENT_CLASSIC_ARGB = 0xFF0A84FF

COLOR_TABBAR_BG          = 0x00131315
COLOR_HDR_CLASSIC        = 0x00131315
COLOR_FRAME_HAIRLINE     = 0xFF262A38
COLOR_FRAME_DARK_STROKE  = 0x00050608
COLOR_FRAME_DARK_FROST   = 0x00040508
COLOR_FROST_SHEEN        = 0x00E8F0FF
COLOR_FROST_CAPSULE      = 0x00EEF3FF
// Pre-blended idempotent translucent divider: rgba(255,255,255,24) over smoked glass (#14151B @ 218)
COLOR_DIVIDER_GLASS_ARGB = 0xDD27282D

COLOR_TL_CLOSE           = 0x00FF5F57
COLOR_TL_MIN             = 0x00FEBC2E
COLOR_TL_MAX             = 0x0028C840
COLOR_TL_MUTED           = 0x003D4254
COLOR_TL_MINIMAL_FOC     = 0x003C4152
COLOR_TL_MINIMAL_UNFOC   = 0x002C303D

COLOR_TL_GLYPH_CLOSE     = 0x003B0B0A
COLOR_TL_GLYPH_MIN       = 0x005A3D04
COLOR_TL_GLYPH_MAX       = 0x000B4314

// paint_header_bar chrome_flags (ecx)
PAINT_CHROME_FOCUSED         = 1 << 0
PAINT_CHROME_CSD             = 1 << 1
PAINT_CHROME_HOVER_TL        = 1 << 2
PAINT_CHROME_HOVER_NEW       = 1 << 3
PAINT_CHROME_STYLE_SHIFT     = 4            // bits 4..5: 0=TAHOE, 1=CLASSIC, 2=MINIMAL
PAINT_CHROME_STYLE_MASK      = 0x30
PAINT_CHROME_FROST           = 1 << 6       // bit 6: compositor backdrop blur active (heavier frost)
PAINT_CHROME_HOVER_TAB_SHIFT = 8

// paint_window_frame style packing in ecx (bit 0 = has_alpha, bits 8..9 = style, bit 10 = frost)
PAINT_FRAME_STYLE_SHIFT      = 8
PAINT_FRAME_STYLE_MASK       = 0x300
PAINT_FRAME_FROST            = 1 << 10

// _paint_blend_pill6 flag in r9d bit 24: use cool frosted white (0xEEF3FF) for capsule fill
PILL6_FLAG_FROST_TINT        = 1 << 24

// Title & tab colors across styles
COLOR_TAHOE_SINGLE_FOC  = 0x00C8CDD8
COLOR_TAHOE_SINGLE_UNF  = 0x007C8292
COLOR_TAHOE_TAB_ACT     = 0x00F2F4F8
COLOR_TAHOE_TAB_INACT   = 0x00868D9E
COLOR_TAHOE_TAB_HOV     = 0x00C0C6D6

COLOR_CLASSIC_TAB_ACT   = 0x00F5F5F7
COLOR_CLASSIC_TAB_INACT = 0x008E8E93
COLOR_CLASSIC_TAB_HOV   = 0x00C8C8CE

COLOR_MINIMAL_TAB_ACT   = 0x00E8ECF4
COLOR_MINIMAL_TAB_INACT = 0x006B738A
COLOR_MINIMAL_TAB_HOV   = 0x00A6AFC8

COLOR_TAB_FG_ACT        = 0x00F2F4F8
COLOR_TAB_FG_INACT      = 0x00868D9E
COLOR_TAB_FG_INACT_HOV  = 0x00C0C6D6
COLOR_TAB_CLOSE_ACT     = 0x00868D9E
COLOR_TAB_CLOSE_ACT_HOV = 0x00D8DEE9
COLOR_TAB_CLOSE_INACT   = 0x0052586B
COLOR_TAB_CLOSE_HOV     = 0x009AA3B8
COLOR_TAB_NEW_ARGB      = 0xFF8A94B2
COLOR_TAB_NEW_HOV_ARGB  = 0xFFE6E9EF

COLOR_CURSOR_ARGB       = 0xFFE6E9EF
COLOR_CURSOR_CLASSIC    = 0xFFF5F5F7
COLOR_CURSOR_TEXT       = COLOR_BG_TAHOE

// paint_pane flags_u32 (r8d)
PAINT_FLAG_ACTIVE_PANE  = 1 << 0
PAINT_FLAG_WIN_FOCUSED  = 1 << 1
PAINT_FLAG_CURSOR_BLINK = 1 << 2
PAINT_FLAG_MULTI_PANE   = 1 << 3
PAINT_FLAG_FORCE_FULL   = 1 << 4
PAINT_FLAG_STYLE_SHIFT  = 5                 // bits 5..6: 0=TAHOE, 1=CLASSIC, 2=MINIMAL
PAINT_FLAG_STYLE_MASK   = 0x60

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

contract _paint_blend_color_rect
    inputs    rdi, rsi, rdx, rcx, r8, r9
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 96
    stack_net 0
end

contract _paint_blend_white_rect
    inputs    rdi, rsi, rdx, rcx, r8, r9
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 96
    stack_net 0
end

contract _paint_blend_pill6
    inputs    rdi, rsi, rdx, rcx, r8, r9
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 256
    stack_net 0
end

contract _paint_draw_smart_title
    inputs    rdi, rsi, rdx, rcx, r8, r9
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 576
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

contract _paint_draw_icon
    inputs    rdi, rsi, rdx, rcx, r8
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 224
    stack_net 0
end

contract _paint_apply_corner_px
    inputs    rdi, rsi, rdx, rcx
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 48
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
    stack_max 1280
    stack_net 0
end

contract paint_tabbar
    inputs    rdi, rsi, rdx
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 1280
    stack_net 0
end

contract paint_window_frame
    inputs    rdi, rsi, rdx, rcx
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 256
    stack_net 0
end

contract paint_dividers
    inputs    rdi, rsi, rdx
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 128
    stack_net 0
end

contract paint_pane
    inputs    rdi, rsi, rdx, rcx, r8, r9
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 1280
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
// Internal: _paint_blend_color_rect(rdi=abi.Surface*, esi=x, edx=y, ecx=w, r8d=h, r9d=(alpha_u8<<24)|rgb24)
// Blends translucent color rgba(r, g, b, alpha_u8) over clipped rect [x, x+w) x [y, y+h).
// ----------------------------------------------------------------------------
_paint_blend_color_rect:
    frame save rbx, rbp, r12, r13, r14, r15, locals(rgb: u32), align 16
        test rdi, rdi
        jz .done
        mov rbx, qword [rdi + abi.Surface.pixels]
        test rbx, rbx
        jz .done
        test ecx, ecx
        jle .done
        test r8d, r8d
        jle .done

        mov eax, r9d
        and eax, 0x00FFFFFF
        mov dword [rsp + frame.rgb], eax
        shr r9d, 24
        test r9d, r9d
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
        mov esi, dword [rsp + frame.rgb]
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
// Internal: _paint_blend_white_rect(rdi=abi.Surface*, esi=x, edx=y, ecx=w, r8d=h, r9d=alpha_u8)
// Blends translucent white rgba(255, 255, 255, alpha_u8) over clipped rect [x, x+w) x [y, y+h).
// ----------------------------------------------------------------------------
_paint_blend_white_rect:
    and r9d, 0xFF
    shl r9d, 24
    or r9d, 0x00FFFFFF
    jmp _paint_blend_color_rect

// ----------------------------------------------------------------------------
// Internal: _paint_blend_pill6(
//     rdi=abi.Surface*, esi=x, edx=y, ecx=w, r8d=h,
//     r9d=(frost_flag << 24) | (rim_alpha << 16) | (top_alpha << 8) | fill_alpha
// )
// Blends a 6px-radius Liquid Glass rounded capsule over existing glass pixels.
// Requires w >= 12 and h >= 12. Preserves R,G,B <= A <= 255 everywhere.
// ----------------------------------------------------------------------------
_paint_blend_pill6:
    frame save rbx, rbp, r12, r13, r14, r15, locals(surf: u64, x: i32, y: i32, w: i32, h: i32, fill_a: u32, top_a: u32, rim_a: u32, fill_rgb: u32, dy: i32, dx: i32, c_cov: u32, r_cov: u32, surf_w: i32, surf_h: i32, stride: u32), align 16
        test rdi, rdi
        jz .done
        cmp qword [rdi + abi.Surface.pixels], 0
        je .done
        cmp ecx, 12
        jl .done
        cmp r8d, 12
        jl .done

        mov qword [rsp + frame.surf], rdi
        mov dword [rsp + frame.x], esi
        mov dword [rsp + frame.y], edx
        mov dword [rsp + frame.w], ecx
        mov dword [rsp + frame.h], r8d

        mov eax, r9d
        and eax, 0xFF
        mov dword [rsp + frame.fill_a], eax
        mov eax, r9d
        shr eax, 8
        and eax, 0xFF
        mov dword [rsp + frame.top_a], eax
        mov eax, r9d
        shr eax, 16
        and eax, 0xFF
        mov dword [rsp + frame.rim_a], eax
        mov eax, 0x00FFFFFF
        test r9d, PILL6_FLAG_FROST_TINT
        jz .fill_rgb_ok
        mov eax, COLOR_FROST_CAPSULE
.fill_rgb_ok:
        mov dword [rsp + frame.fill_rgb], eax

        mov eax, dword [rdi + abi.Surface.width]
        mov dword [rsp + frame.surf_w], eax
        mov eax, dword [rdi + abi.Surface.height]
        mov dword [rsp + frame.surf_h], eax
        mov eax, dword [rdi + abi.Surface.stride_bytes]
        mov dword [rsp + frame.stride], eax

        // 1. Interior fill (if fill_a > 0)
        mov r9d, dword [rsp + frame.fill_a]
        test r9d, r9d
        jz .corners_start

        // Middle band: [x, y+6, w, h-12)
        mov r8d, dword [rsp + frame.h]
        sub r8d, 12
        jle .fill_top_band
        mov rdi, qword [rsp + frame.surf]
        mov esi, dword [rsp + frame.x]
        mov edx, dword [rsp + frame.y]
        add edx, 6
        mov ecx, dword [rsp + frame.w]
        mov r9d, dword [rsp + frame.fill_a]
        shl r9d, 24
        or r9d, dword [rsp + frame.fill_rgb]
        call _paint_blend_color_rect

.fill_top_band:
        // Top middle strip: [x+6, y, w-12, 6)
        mov ecx, dword [rsp + frame.w]
        sub ecx, 12
        jle .corners_start
        mov rdi, qword [rsp + frame.surf]
        mov esi, dword [rsp + frame.x]
        add esi, 6
        mov edx, dword [rsp + frame.y]
        mov r8d, 6
        mov r9d, dword [rsp + frame.fill_a]
        shl r9d, 24
        or r9d, dword [rsp + frame.fill_rgb]
        call _paint_blend_color_rect

        // Bottom middle strip: [x+6, y+h-6, w-12, 6)
        mov rdi, qword [rsp + frame.surf]
        mov esi, dword [rsp + frame.x]
        add esi, 6
        mov edx, dword [rsp + frame.y]
        add edx, dword [rsp + frame.h]
        sub edx, 6
        mov ecx, dword [rsp + frame.w]
        sub ecx, 12
        mov r8d, 6
        mov r9d, dword [rsp + frame.fill_a]
        shl r9d, 24
        or r9d, dword [rsp + frame.fill_rgb]
        call _paint_blend_color_rect

.corners_start:
        // 2. 6x6 AA rounded corners (TL, TR, BL, BR)
        mov dword [rsp + frame.dy], 0
.cy_lp:
        mov r12d, dword [rsp + frame.dy]
        cmp r12d, 6
        jae .rim_edges

        // Compute top row ptr rbx (0 if out of bounds) & bottom row ptr rbp (0 if out of bounds)
        xor rbx, rbx
        mov eax, dword [rsp + frame.y]
        add eax, r12d
        test eax, eax
        js .bot_row_calc
        cmp eax, dword [rsp + frame.surf_h]
        jge .bot_row_calc
        mov ecx, dword [rsp + frame.stride]
        imul rax, rcx
        mov rdx, qword [rsp + frame.surf]
        mov rbx, qword [rdx + abi.Surface.pixels]
        add rbx, rax

.bot_row_calc:
        xor rbp, rbp
        mov eax, dword [rsp + frame.y]
        add eax, dword [rsp + frame.h]
        sub eax, 1
        sub eax, r12d
        test eax, eax
        js .cx_init
        cmp eax, dword [rsp + frame.surf_h]
        jge .cx_init
        mov ecx, dword [rsp + frame.stride]
        imul rax, rcx
        mov rdx, qword [rsp + frame.surf]
        mov rbp, qword [rdx + abi.Surface.pixels]
        add rbp, rax

.cx_init:
        mov dword [rsp + frame.dx], 0
.cx_lp:
        mov r13d, dword [rsp + frame.dx]
        cmp r13d, 6
        jae .cy_next

        mov eax, r12d
        imul eax, eax, 6
        add eax, r13d
        lea rcx, [paint_tab_corner_mask]
        movzx edx, byte [rcx + rax]
        imul edx, dword [rsp + frame.fill_a]
        add edx, 128
        shr edx, 8
        mov dword [rsp + frame.c_cov], edx

        lea rcx, [paint_tab_corner_rim]
        movzx edx, byte [rcx + rax]
        imul edx, dword [rsp + frame.rim_a]
        add edx, 15
        shr edx, 5
        mov dword [rsp + frame.r_cov], edx

        mov eax, dword [rsp + frame.c_cov]
        or eax, edx
        jz .cx_next

        // r14d = lx = x + dx, r15d = rx = x + w - 1 - dx
        mov r14d, dword [rsp + frame.x]
        add r14d, r13d
        mov r15d, dword [rsp + frame.x]
        add r15d, dword [rsp + frame.w]
        sub r15d, 1
        sub r15d, r13d

        // Combine effective white blend cov = min(255, c_cov + r_cov)
        mov eax, dword [rsp + frame.c_cov]
        add eax, dword [rsp + frame.r_cov]
        cmp eax, 255
        jle .cov_ok
        mov eax, 255
.cov_ok:
        mov dword [rsp + frame.c_cov], eax

        // TL
        test rbx, rbx
        jz .do_bl
        test r14d, r14d
        js .do_tr
        cmp r14d, dword [rsp + frame.surf_w]
        jge .do_tr
        mov edi, dword [rbx + r14 * 4]
        mov esi, dword [rsp + frame.fill_rgb]
        mov edx, dword [rsp + frame.c_cov]
        call _paint_blend_over
        mov dword [rbx + r14 * 4], eax

.do_tr:
        test r15d, r15d
        js .do_bl
        cmp r15d, dword [rsp + frame.surf_w]
        jge .do_bl
        mov edi, dword [rbx + r15 * 4]
        mov esi, dword [rsp + frame.fill_rgb]
        mov edx, dword [rsp + frame.c_cov]
        call _paint_blend_over
        mov dword [rbx + r15 * 4], eax

.do_bl:
        test rbp, rbp
        jz .cx_next
        test r14d, r14d
        js .do_br
        cmp r14d, dword [rsp + frame.surf_w]
        jge .do_br
        mov edi, dword [rbp + r14 * 4]
        mov esi, dword [rsp + frame.fill_rgb]
        mov edx, dword [rsp + frame.c_cov]
        call _paint_blend_over
        mov dword [rbp + r14 * 4], eax

.do_br:
        test r15d, r15d
        js .cx_next
        cmp r15d, dword [rsp + frame.surf_w]
        jge .cx_next
        mov edi, dword [rbp + r15 * 4]
        mov esi, dword [rsp + frame.fill_rgb]
        mov edx, dword [rsp + frame.c_cov]
        call _paint_blend_over
        mov dword [rbp + r15 * 4], eax

.cx_next:
        add dword [rsp + frame.dx], 1
        jmp .cx_lp
.cy_next:
        add dword [rsp + frame.dy], 1
        jmp .cy_lp

.rim_edges:
        // 3. Straight specular rim edges (top highlight + bottom/left/right rim)
        mov r9d, dword [rsp + frame.top_a]
        test r9d, r9d
        jz .chk_bot_rim
        mov ecx, dword [rsp + frame.w]
        sub ecx, 12
        jle .chk_bot_rim
        mov rdi, qword [rsp + frame.surf]
        mov esi, dword [rsp + frame.x]
        add esi, 6
        mov edx, dword [rsp + frame.y]
        mov r8d, 1
        call _paint_blend_white_rect

.chk_bot_rim:
        mov r9d, dword [rsp + frame.rim_a]
        test r9d, r9d
        jz .done

        mov ecx, dword [rsp + frame.w]
        sub ecx, 12
        jle .chk_side_rims
        mov rdi, qword [rsp + frame.surf]
        mov esi, dword [rsp + frame.x]
        add esi, 6
        mov edx, dword [rsp + frame.y]
        add edx, dword [rsp + frame.h]
        sub edx, 1
        mov r8d, 1
        mov r9d, dword [rsp + frame.rim_a]
        call _paint_blend_white_rect

.chk_side_rims:
        mov r8d, dword [rsp + frame.h]
        sub r8d, 12
        jle .done
        // Left edge
        mov rdi, qword [rsp + frame.surf]
        mov esi, dword [rsp + frame.x]
        mov edx, dword [rsp + frame.y]
        add edx, 6
        mov ecx, 1
        mov r9d, dword [rsp + frame.rim_a]
        call _paint_blend_white_rect
        // Right edge
        mov rdi, qword [rsp + frame.surf]
        mov esi, dword [rsp + frame.x]
        add esi, dword [rsp + frame.w]
        sub esi, 1
        mov edx, dword [rsp + frame.y]
        add edx, 6
        mov ecx, 1
        mov r8d, dword [rsp + frame.h]
        sub r8d, 12
        mov r9d, dword [rsp + frame.rim_a]
        call _paint_blend_white_rect

.done:
    end
    ret

// ----------------------------------------------------------------------------
// Internal: _paint_draw_smart_title(
//     rdi=abi.Surface*, esi=box_x, edx=box_w, ecx=y, r8=cstr, r9d=fg_rgb24
// )
// Strips noisy "user@host:" prefix when ':' is preceded by '@', centers cleanly
// inside [box_x, box_x + box_w), and truncates with U+2026 ellipsis if wider.
// ----------------------------------------------------------------------------
_paint_draw_smart_title:
    frame save rbx, rbp, r12, r13, r14, r15, locals(ell_buf: u8[176], surf: u64, box_x: i32, box_w: i32, y: i32, fg_rgb: u32, start_x: i32, draw_chars: u32, use_ell: u32), align 16
        test rdi, rdi
        jz .done
        test r8, r8
        jz .done
        cmp edx, abi.GLYPH_W
        jl .done

        mov qword [rsp + frame.surf], rdi
        mov dword [rsp + frame.box_x], esi
        mov dword [rsp + frame.box_w], edx
        mov dword [rsp + frame.y], ecx
        and r9d, 0x00FFFFFF
        mov dword [rsp + frame.fg_rgb], r9d

        // max_chars = box_w / GLYPH_W
        mov eax, edx
        xor edx, edx
        mov ecx, abi.GLYPH_W
        div ecx
        test eax, eax
        jz .done
        mov r12d, eax                       // r12d = max_chars

        // Smart prefix strip: if ':' appears after '@' and has trailing text, skip past ':'
        mov rbp, r8                         // rbp = displayed cstr
        mov rbx, r8                         // scan ptr
        xor r13d, r13d                      // seen_at = 0
.scan_prefix:
        movzx eax, byte [rbx]
        test eax, eax
        jz .measure_len
        cmp eax, '@'
        jne .chk_colon
        mov r13d, 1
        jmp .scan_next
.chk_colon:
        cmp eax, ':'
        jne .scan_next
        test r13d, r13d
        jz .scan_next
        cmp byte [rbx + 1], 0
        je .measure_len
        lea rbp, [rbx + 1]
        jmp .measure_len
.scan_next:
        add rbx, 1
        jmp .scan_prefix

.measure_len:
        xor r14d, r14d                      // n = strlen(rbp)
.len_lp:
        cmp byte [rbp + r14], 0
        je .len_done
        add r14d, 1
        cmp r14d, 256                       // safety cap
        jb .len_lp
.len_done:
        test r14d, r14d
        jz .done

        // Decide draw_chars & use_ell
        mov dword [rsp + frame.use_ell], 0
        cmp r14d, r12d
        jbe .fits
        // Truncate
        cmp r12d, 2
        jb .single_char
        lea eax, [r12d - 1]
        mov dword [rsp + frame.draw_chars], eax
        mov dword [rsp + frame.use_ell], 1
        mov r15d, r12d                      // disp_chars = max_chars
        jmp .center_x
.single_char:
        mov dword [rsp + frame.draw_chars], 1
        mov r15d, 1
        jmp .center_x
.fits:
        mov dword [rsp + frame.draw_chars], r14d
        mov r15d, r14d                      // disp_chars = n

.center_x:
        // start_x = box_x + (box_w - disp_chars * GLYPH_W) / 2
        mov eax, r15d
        imul eax, eax, abi.GLYPH_W
        mov ecx, dword [rsp + frame.box_w]
        sub ecx, eax
        jle .no_pad
        shr ecx, 1
        jmp .set_sx
.no_pad:
        xor ecx, ecx
.set_sx:
        add ecx, dword [rsp + frame.box_x]
        mov dword [rsp + frame.start_x], ecx

        // Draw prefix text
        mov rdi, qword [rsp + frame.surf]
        mov esi, ecx
        mov edx, dword [rsp + frame.y]
        mov rcx, rbp
        mov r8d, dword [rsp + frame.draw_chars]
        mov r9d, dword [rsp + frame.fg_rgb]
        call paint_draw_text_line

        // Optional crisp procedural ellipsis U+2026
        cmp dword [rsp + frame.use_ell], 0
        je .done

        mov edi, 0x2026
        lea rsi, [rsp + frame.ell_buf]
        mov edx, abi.GLYPH_W
        mov ecx, abi.GLYPH_H
        call font.font_rasterize_procedural

        mov eax, dword [rsp + frame.draw_chars]
        imul eax, eax, abi.GLYPH_W
        add eax, dword [rsp + frame.start_x]
        mov edx, dword [rsp + frame.y]
        shl rdx, 32
        mov eax, eax                        // zero-extend low 32 bits
        or rdx, rax

        mov rdi, qword [rsp + frame.surf]
        lea rsi, [rsp + frame.ell_buf]
        mov rcx, (abi.GLYPH_H << 32) | abi.GLYPH_W
        mov r8d, dword [rsp + frame.fg_rgb]
        xor r9d, r9d
        call _paint_blit_alpha

.done:
    end
    ret

// ----------------------------------------------------------------------------
// Internal: _paint_dim_rgb(edi=rgb24) -> eax=rgb24 (~76% brightness: (c * 195) >> 8, ~24% dim)
// ----------------------------------------------------------------------------
_paint_dim_rgb:
    mov eax, edi
    shr eax, 16
    and eax, 0xFF
    imul eax, eax, 195
    shr eax, 8
    shl eax, 16
    mov ecx, eax

    mov eax, edi
    shr eax, 8
    and eax, 0xFF
    imul eax, eax, 195
    shr eax, 8
    shl eax, 8
    or ecx, eax

    mov eax, edi
    and eax, 0xFF
    imul eax, eax, 195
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
// Internal: _paint_draw_icon(rdi=abi.Surface*, esi=cx, edx=cy, ecx=icon_id_u32, r8d=rgb24)
// Draws a vendored anti-aliased Phosphor icon centered at (cx, cy) via premultiplied src-over.
// ----------------------------------------------------------------------------
_paint_draw_icon:
    frame save rbx, r12, r13, r14, align 16
        test rdi, rdi
        jz .done
        mov rbx, rdi                            // Surface*
        mov r12d, esi                           // cx
        mov r13d, edx                           // cy
        mov r14d, r8d                           // rgb24

        mov edi, ecx
        call icons.icons_get                    // rax = cov_ptr, edx = (h << 16) | w
        test rax, rax
        jz .done

        mov r8d, edx
        and r8d, 0xFFFF                         // w
        mov r9d, edx
        shr r9d, 16                             // h

        // dst_x = cx - (w >> 1), dst_y = cy - (h >> 1)
        mov ecx, r8d
        shr ecx, 1
        sub r12d, ecx                           // dst_x
        mov ecx, r9d
        shr ecx, 1
        sub r13d, ecx                           // dst_y

        // Pack rdx = (dst_y << 32) | (dst_x & 0xFFFFFFFF)
        mov edx, r13d
        shl rdx, 32
        mov ecx, r12d
        or rdx, rcx

        // Pack rcx = (h << 32) | w
        mov ecx, r9d
        shl rcx, 32
        mov r9d, r8d
        or rcx, r9

        mov rdi, rbx
        mov rsi, rax
        mov r8d, r14d
        xor r9d, r9d                            // full surface clip
        call _paint_blit_alpha

.done:
    end
    ret

// ----------------------------------------------------------------------------
// Internal: _paint_apply_corner_px(edi=pixel, esi=mask_cov, edx=rim_cov, ecx=dark_cov) -> eax=new_pixel
// Applies optional outer dark glass contrast stroke, optional inner frosted-glass
// specular rim highlight, then scales all 4 premultiplied channels (A, R, G, B)
// by mask_cov / 255. Preserves R,G,B <= A <= 255.
// ----------------------------------------------------------------------------
_paint_apply_corner_px:
    frame save rbx, r12, align 16
        and esi, 0xFF
        jz .ret_zero
        mov ebx, esi                            // ebx = mask_cov (1..255)
        mov r12d, edx                           // r12d = rim_cov
        and r12d, 0xFF

        and ecx, 0xFF
        jz .after_dark
        mov esi, COLOR_FRAME_DARK_STROKE
        mov edx, ecx
        call _paint_blend_over
        mov edi, eax

.after_dark:
        test r12d, r12d
        jz .after_rim
        mov esi, 0x00FFFFFF
        mov edx, r12d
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
        mov rdx, qword [rbx + abi.Surface.font_atlas]
        call font.font_ascii_glyph_atlas    // rax = 9x18 glyph ptr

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
// Renders Rotom's 3 cohesive visual styles (STYLE_TAHOE, STYLE_CLASSIC, STYLE_MINIMAL)
// packed in chrome_flags bits 4..5:
//   - STYLE_TAHOE:   Continuous smoked-glass header (#14151B), progressive disclosure
//                    (centered smart title at 1 tab; 6px Liquid Glass capsules at 2+ tabs).
//   - STYLE_CLASSIC: Recessed graphite header (#131315), attached #1C1C1E folder tabs
//                    with 2px Apple Blue (#0A84FF) top accent indicator.
//   - STYLE_MINIMAL: Seamless obsidian header (#0F1117), monochrome traffic lights at rest,
//                    borderless tabs with 2px #7AA2F7 bottom underline.
// ============================================================================
paint_header_bar:
    frame save rbx, rbp, r12, r13, r14, r15, locals(tabs: abi.TabPlacement[abi.MAX_TABS], btn_rect: abi.Rect, act_argb: u32, tab_cnt: u32, layout_tab_cnt: u32, chrome_flags: u32, style: u32, hover_tab: u32, tab_hov: u32, tx: i32, ty: i32, tw: i32, th: i32, title_y: i32, cdy: i32, cdx: i32, c_cov: u32, c_rim: u32), align 16
        test rdi, rdi
        jz .done
        cmp qword [rdi + abi.Surface.pixels], 0
        je .done

        mov rbx, rdi                        // Surface*
        mov rbp, rsi                        // LayoutState*
        mov r12d, edx                       // bg_alpha
        mov dword [rsp + frame.chrome_flags], ecx

        // Unpack style (bits 4..5), default invalid 3 -> STYLE_TAHOE
        mov eax, ecx
        shr eax, PAINT_CHROME_STYLE_SHIFT
        and eax, 3
        cmp eax, abi.STYLE_COUNT
        jb .style_ok
        xor eax, eax
.style_ok:
        mov dword [rsp + frame.style], eax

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
        xor eax, eax
        test rbp, rbp
        jz .store_ltc
        mov eax, dword [rbp + layout.LayoutState.tab_count]
.store_ltc:
        mov dword [rsp + frame.layout_tab_cnt], eax

        // 1. Style-specific header background + bottom hairline
        mov eax, dword [rsp + frame.style]
        cmp eax, abi.STYLE_CLASSIC
        je .bg_classic
        cmp eax, abi.STYLE_MINIMAL
        je .bg_minimal

        // STYLE_TAHOE: continuous #14151B glass at exact bg_alpha
        mov edi, COLOR_BG_TAHOE
        mov esi, r12d
        call paint_premul_rgb
        mov r9d, eax
        mov rdi, rbx
        xor esi, esi
        xor edx, edx
        mov ecx, dword [rbx + abi.Surface.width]
        mov r8d, abi.TABBAR_H
        call paint_fill_rect

        // Subtle rgba(255,255,255,14) bottom hairline ONLY when tab_count >= 2
        cmp dword [rsp + frame.layout_tab_cnt], 2
        jb .frost_sheen
        mov rdi, rbx
        xor esi, esi
        mov edx, abi.TABBAR_H - 1
        mov ecx, dword [rbx + abi.Surface.width]
        mov r8d, 1
        mov r9d, 14
        call _paint_blend_white_rect
        jmp .frost_sheen

.bg_classic:
        // STYLE_CLASSIC: recessed #131315 at min(bg_alpha + 16, 242)
        lea esi, [r12d + 16]
        cmp esi, 242
        jle .cl_a_ok
        mov esi, 242
.cl_a_ok:
        mov edi, COLOR_HDR_CLASSIC
        call paint_premul_rgb
        mov r9d, eax
        mov rdi, rbx
        xor esi, esi
        xor edx, edx
        mov ecx, dword [rbx + abi.Surface.width]
        mov r8d, abi.TABBAR_H
        call paint_fill_rect

        // Subtle rgba(255,255,255,22) bottom hairline at y = 39
        mov rdi, rbx
        xor esi, esi
        mov edx, abi.TABBAR_H - 1
        mov ecx, dword [rbx + abi.Surface.width]
        mov r8d, 1
        mov r9d, 22
        call _paint_blend_white_rect
        jmp .frost_sheen

.bg_minimal:
        // STYLE_MINIMAL: seamless obsidian #0F1117 at bg_alpha
        mov edi, COLOR_BG_MINIMAL
        mov esi, r12d
        call paint_premul_rgb
        mov r9d, eax
        mov rdi, rbx
        xor esi, esi
        xor edx, edx
        mov ecx, dword [rbx + abi.Surface.width]
        mov r8d, abi.TABBAR_H
        call paint_fill_rect

        // Ultra-subtle rgba(255,255,255,14) bottom hairline at y = 39
        mov rdi, rbx
        xor esi, esi
        mov edx, abi.TABBAR_H - 1
        mov ecx, dword [rbx + abi.Surface.width]
        mov r8d, 1
        mov r9d, 14
        call _paint_blend_white_rect

.frost_sheen:
        // 1b. Etched frosted-glass top sheen (y = 0..31) when compositor blur is active
        test dword [rsp + frame.chrome_flags], PAINT_CHROME_FROST
        jz .draw_tl
        xor r13d, r13d                      // y = 0..31
.sheen_lp:
        cmp r13d, 32
        jae .draw_tl
        mov eax, 32
        sub eax, r13d
        imul eax, eax, 18
        shr eax, 5                          // sheen_a = ((32 - y) * 18) >> 5
        test eax, eax
        jz .sheen_next
        shl eax, 24
        or eax, COLOR_FROST_SHEEN
        mov rdi, rbx
        xor esi, esi
        mov edx, r13d
        mov ecx, dword [rbx + abi.Surface.width]
        mov r8d, 1
        mov r9d, eax
        call _paint_blend_color_rect
.sheen_next:
        add r13d, 1
        jmp .sheen_lp

.draw_tl:
        // 2. macOS Traffic-light CSD controls centered at (22, 20), (42, 20), (62, 20)
        test dword [rsp + frame.chrome_flags], PAINT_CHROME_CSD
        jz .prep_tabs

        cmp dword [rsp + frame.style], abi.STYLE_MINIMAL
        je .tl_minimal

        // STYLE_TAHOE & STYLE_CLASSIC: vibrant when focused or hovered, muted when unfocused
        mov r13d, COLOR_TL_MUTED
        mov r14d, COLOR_TL_MUTED
        mov r15d, COLOR_TL_MUTED
        test dword [rsp + frame.chrome_flags], PAINT_CHROME_FOCUSED | PAINT_CHROME_HOVER_TL
        jz .draw_tl_discs
        mov r13d, COLOR_TL_CLOSE
        mov r14d, COLOR_TL_MIN
        mov r15d, COLOR_TL_MAX
        jmp .draw_tl_discs

.tl_minimal:
        // STYLE_MINIMAL: monochrome at rest, vibrant macOS colors on hover
        test dword [rsp + frame.chrome_flags], PAINT_CHROME_HOVER_TL
        jnz .tl_min_vibrant
        mov r13d, COLOR_TL_MINIMAL_UNFOC
        test dword [rsp + frame.chrome_flags], PAINT_CHROME_FOCUSED
        jz .tl_min_set
        mov r13d, COLOR_TL_MINIMAL_FOC
.tl_min_set:
        mov r14d, r13d
        mov r15d, r13d
        jmp .draw_tl_discs
.tl_min_vibrant:
        mov r13d, COLOR_TL_CLOSE
        mov r14d, COLOR_TL_MIN
        mov r15d, COLOR_TL_MAX

.draw_tl_discs:
        mov rdi, rbx
        mov esi, 22
        mov edx, 20
        mov ecx, r13d
        call _paint_draw_disc12

        mov rdi, rbx
        mov esi, 42
        mov edx, 20
        mov ecx, r14d
        call _paint_draw_disc12

        mov rdi, rbx
        mov esi, 62
        mov edx, 20
        mov ecx, r15d
        call _paint_draw_disc12

        // Vendored Phosphor hover icons (x-bold / minus-bold / plus-bold) over traffic lights
        test dword [rsp + frame.chrome_flags], PAINT_CHROME_HOVER_TL
        jz .prep_tabs

        mov rdi, rbx
        mov esi, 22
        mov edx, 20
        mov ecx, icons.ICON_WIN_CLOSE
        mov r8d, COLOR_TL_GLYPH_CLOSE
        call _paint_draw_icon

        mov rdi, rbx
        mov esi, 42
        mov edx, 20
        mov ecx, icons.ICON_WIN_MIN
        mov r8d, COLOR_TL_GLYPH_MIN
        call _paint_draw_icon

        mov rdi, rbx
        mov esi, 62
        mov edx, 20
        mov ecx, icons.ICON_WIN_MAX
        mov r8d, COLOR_TL_GLYPH_MAX
        call _paint_draw_icon

.prep_tabs:
        // Precompute CLASSIC active tab glass (#1C1C1E at bg_alpha)
        mov edi, COLOR_BG_CLASSIC
        mov esi, r12d
        call paint_premul_rgb
        mov dword [rsp + frame.act_argb], eax

        // 3. Integrated tabs (when LayoutState* != 0 and tab_count > 0)
        test rbp, rbp
        jz .draw_new_btn
        cmp dword [rsp + frame.layout_tab_cnt], 0
        je .draw_new_btn

        // STYLE_TAHOE progressive disclosure: single tab -> centered smart title, no tab chrome!
        cmp dword [rsp + frame.style], abi.STYLE_TAHOE
        jne .compute_tabs
        cmp dword [rsp + frame.layout_tab_cnt], 1
        ja .compute_tabs

.draw_single_centered:
        // If the single tab has a zoomed split pane, show subtle Phosphor corners-out badge
        mov eax, dword [rbp + layout.LayoutState.active_tab]
        cmp eax, abi.MAX_TABS
        jae .single_title
        imul rax, rax, layout.TabState.SIZE
        cmp dword [rbp + layout.LayoutState.tabs + rax + layout.TabState.zoomed], 0
        je .single_title
        mov rdi, rbx
        mov esi, 92
        mov edx, 20
        mov ecx, icons.ICON_ZOOM
        mov r8d, COLOR_ACCENT
        call _paint_draw_icon

.single_title:
        mov rdi, rbp
        mov esi, dword [rbp + layout.LayoutState.active_tab]
        call layout.layout_tab_title
        test rax, rax
        jz .draw_new_btn

        mov edx, dword [rbx + abi.Surface.width]
        sub edx, 128                        // [84, win_w - 44) -> w = win_w - 128
        cmp edx, abi.GLYPH_W
        jl .draw_new_btn

        mov r9d, COLOR_TAHOE_SINGLE_UNF
        test dword [rsp + frame.chrome_flags], PAINT_CHROME_FOCUSED
        jz .single_draw
        mov r9d, COLOR_TAHOE_SINGLE_FOC
.single_draw:
        mov rdi, rbx
        mov esi, 84
        mov ecx, 11
        mov r8, rax
        call _paint_draw_smart_title
        jmp .draw_new_btn

.compute_tabs:
        mov rdi, rbp
        mov esi, dword [rbx + abi.Surface.width]
        lea rdx, [rsp + frame.tabs]
        mov ecx, abi.MAX_TABS
        call layout.layout_compute_tabs
        mov dword [rsp + frame.tab_cnt], eax
        test eax, eax
        jz .draw_single_centered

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
        mov eax, dword [r14 + abi.TabPlacement.rect + abi.Rect.h]
        mov dword [rsp + frame.th], eax

        // tab_hov = (hover_tab == i + 1)
        xor eax, eax
        lea ecx, [r13d + 1]
        cmp ecx, dword [rsp + frame.hover_tab]
        sete al
        mov dword [rsp + frame.tab_hov], eax

        mov r15d, dword [r14 + abi.TabPlacement.is_active]

        // Dispatch tab rendering by style
        mov eax, dword [rsp + frame.style]
        cmp eax, abi.STYLE_CLASSIC
        je .tab_classic
        cmp eax, abi.STYLE_MINIMAL
        je .tab_minimal

        // ====================================================================
        // STYLE_TAHOE (tab_count >= 2): 6px Liquid Glass capsules
        // ====================================================================
        mov dword [rsp + frame.title_y], 11
        test r15d, r15d
        jz .tahoe_inact

        // Active tab: elevated 6px concentric Liquid Glass capsule
        // Richer gleaming frosted capsule (fill=36 0xEEF3FF, top=54 0xFFFFFF) when blur is active
        mov r9d, (18 << 16) | (34 << 8) | 24
        test dword [rsp + frame.chrome_flags], PAINT_CHROME_FROST
        jz .tahoe_act_pill
        mov r9d, PILL6_FLAG_FROST_TINT | (18 << 16) | (54 << 8) | 36
.tahoe_act_pill:
        mov rdi, rbx
        mov esi, dword [rsp + frame.tx]
        mov edx, 6
        mov ecx, dword [rsp + frame.tw]
        mov r8d, 28
        call _paint_blend_pill6
        jmp .tab_title_common

.tahoe_inact:
        // Inactive tab: flat & quiet; subtle rgba(255,255,255,10) capsule hover glow
        cmp dword [rsp + frame.tab_hov], 0
        je .tab_title_common
        mov rdi, rbx
        mov esi, dword [rsp + frame.tx]
        mov edx, 6
        mov ecx, dword [rsp + frame.tw]
        mov r8d, 28
        mov r9d, 10
        call _paint_blend_pill6
        jmp .tab_title_common

        // ====================================================================
        // STYLE_CLASSIC: Attached Sonoma Graphite folder tabs
        // ====================================================================
.tab_classic:
        mov dword [rsp + frame.title_y], 13
        test r15d, r15d
        jz .classic_inact

        // Active folder tab: y = 8..39 (height = 32), 6px rounded top corners, #1C1C1E at bg_alpha
        // Lower body [tx, 14, tw, 26) -> y = 14..39 (erases bottom hairline)
        mov rdi, rbx
        mov esi, dword [rsp + frame.tx]
        mov edx, 14
        mov ecx, dword [rsp + frame.tw]
        mov r8d, abi.TABBAR_H - 14
        mov r9d, dword [rsp + frame.act_argb]
        call paint_fill_rect

        // Top middle strip [tx+6, 8, tw-12, 6) -> y = 8..13
        mov ecx, dword [rsp + frame.tw]
        sub ecx, 12
        jle .cl_corners_done
        mov rdi, rbx
        mov esi, dword [rsp + frame.tx]
        add esi, 6
        mov edx, 8
        mov r8d, 6
        mov r9d, dword [rsp + frame.act_argb]
        call paint_fill_rect

        // 6x6 AA rounded top-left & top-right corners + specular rim at y = 8..13
        mov dword [rsp + frame.cdy], 0
.tc_y:
        mov eax, dword [rsp + frame.cdy]
        cmp eax, 6
        jae .cl_corners_done
        add eax, 8                          // py = 8 + cdy
        test eax, eax
        js .tc_ynext
        cmp eax, dword [rbx + abi.Surface.height]
        jge .tc_ynext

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

.cl_corners_done:
        mov r15d, 1                         // restore is_active = 1

        // Subtle rgba(255,255,255,28) left/top/right rim (NO bottom edge!)
        mov rdi, rbx
        mov esi, dword [rsp + frame.tx]
        mov edx, 14
        mov ecx, 1
        mov r8d, abi.TABBAR_H - 14
        mov r9d, 28
        call _paint_blend_white_rect

        mov rdi, rbx
        mov esi, dword [rsp + frame.tx]
        add esi, dword [rsp + frame.tw]
        sub esi, 1
        mov edx, 14
        mov ecx, 1
        mov r8d, abi.TABBAR_H - 14
        mov r9d, 28
        call _paint_blend_white_rect

        // Refined 2px Apple Blue (#0A84FF) top edge indicator inset 6px inside rounded corners
        mov ecx, dword [rsp + frame.tw]
        sub ecx, 12
        jle .tab_title_common
        mov rdi, rbx
        mov esi, dword [rsp + frame.tx]
        add esi, 6
        mov edx, 8
        mov r8d, 2
        mov r9d, COLOR_ACCENT_CLASSIC_ARGB
        call paint_fill_rect
        jmp .tab_title_common

.classic_inact:
        cmp dword [rsp + frame.tab_hov], 0
        je .tab_title_common
        mov rdi, rbx
        mov esi, dword [rsp + frame.tx]
        add esi, 2
        mov edx, 9
        mov ecx, dword [rsp + frame.tw]
        sub ecx, 4
        mov r8d, 28
        mov r9d, 12
        call _paint_blend_white_rect
        jmp .tab_title_common

        // ====================================================================
        // STYLE_MINIMAL: Borderless underline tabs (NO boxes, NO capsules!)
        // ====================================================================
.tab_minimal:
        mov dword [rsp + frame.title_y], 11
        test r15d, r15d
        jz .tab_title_common

        // Razor-clean 2px #7AA2F7 bottom underline at y = 38..39, inset 10px from each side
        mov ecx, dword [rsp + frame.tw]
        sub ecx, 20
        jle .tab_title_common
        mov rdi, rbx
        mov esi, dword [rsp + frame.tx]
        add esi, 10
        mov edx, abi.TABBAR_H - 2
        mov r8d, 2
        mov r9d, COLOR_ACCENT_ARGB
        call paint_fill_rect

        // ====================================================================
        // Common Smart-Shortened Centered Title, Close 'x', and Separators
        // ====================================================================
.tab_title_common:
        // Optional Phosphor zoom badge (corners-out) on left of tab when pane is zoomed
        mov eax, dword [r14 + abi.TabPlacement.tab_idx]
        cmp eax, abi.MAX_TABS
        jae .tab_title_fetch
        imul rax, rax, layout.TabState.SIZE
        cmp dword [rbp + layout.LayoutState.tabs + rax + layout.TabState.zoomed], 0
        je .tab_title_fetch
        cmp dword [rsp + frame.tw], 48
        jl .tab_title_fetch

        mov r8d, COLOR_ACCENT
        cmp dword [rsp + frame.style], abi.STYLE_CLASSIC
        jne .draw_tab_zoom
        mov r8d, COLOR_ACCENT_CLASSIC
.draw_tab_zoom:
        mov rdi, rbx
        mov esi, dword [rsp + frame.tx]
        add esi, 12
        mov edx, dword [rsp + frame.th]
        shr edx, 1
        add edx, dword [rsp + frame.ty]
        mov ecx, icons.ICON_ZOOM
        call _paint_draw_icon

.tab_title_fetch:
        mov rdi, rbp
        mov esi, dword [r14 + abi.TabPlacement.tab_idx]
        call layout.layout_tab_title
        test rax, rax
        jz .tab_close
        mov r8, rax                         // title_cstr

        // Center inside [tx + 10, tx + tw - 22) -> box_w = tw - 32
        mov edx, dword [rsp + frame.tw]
        sub edx, 32
        cmp edx, abi.GLYPH_W
        jl .tab_close

        // Select title fg by style + active/hover state
        mov eax, dword [rsp + frame.style]
        cmp eax, abi.STYLE_CLASSIC
        je .fg_classic
        cmp eax, abi.STYLE_MINIMAL
        je .fg_minimal

        // TAHOE title fg
        mov r9d, COLOR_TAHOE_TAB_ACT
        test r15d, r15d
        jnz .draw_smart_t
        mov r9d, COLOR_TAHOE_TAB_INACT
        cmp dword [rsp + frame.tab_hov], 0
        je .draw_smart_t
        mov r9d, COLOR_TAHOE_TAB_HOV
        jmp .draw_smart_t

.fg_classic:
        mov r9d, COLOR_CLASSIC_TAB_ACT
        test r15d, r15d
        jnz .draw_smart_t
        mov r9d, COLOR_CLASSIC_TAB_INACT
        cmp dword [rsp + frame.tab_hov], 0
        je .draw_smart_t
        mov r9d, COLOR_CLASSIC_TAB_HOV
        jmp .draw_smart_t

.fg_minimal:
        mov r9d, COLOR_MINIMAL_TAB_ACT
        test r15d, r15d
        jnz .draw_smart_t
        mov r9d, COLOR_MINIMAL_TAB_INACT
        cmp dword [rsp + frame.tab_hov], 0
        je .draw_smart_t
        mov r9d, COLOR_MINIMAL_TAB_HOV

.draw_smart_t:
        mov rdi, rbx
        mov esi, dword [rsp + frame.tx]
        add esi, 10
        mov ecx, dword [rsp + frame.title_y]
        call _paint_draw_smart_title

.tab_close:
        // Vendored Phosphor 'x' close icon centered in right 22px close zone
        // In TAHOE & MINIMAL: show on active or hovered tab; in CLASSIC: always show
        mov eax, dword [rsp + frame.tw]
        cmp eax, 24
        jl .tab_sep

        cmp dword [rsp + frame.style], abi.STYLE_CLASSIC
        je .do_close
        test r15d, r15d
        jnz .do_close
        cmp dword [rsp + frame.tab_hov], 0
        je .tab_sep

.do_close:
        mov rdi, rbx
        mov esi, dword [rsp + frame.tx]
        add esi, eax
        sub esi, 11                         // center of 22px close zone
        mov edx, dword [rsp + frame.th]
        shr edx, 1
        add edx, dword [rsp + frame.ty]     // vertical center of tab
        mov ecx, icons.ICON_TAB_CLOSE
        test r15d, r15d
        jz .close_inact
        mov r8d, COLOR_TAB_CLOSE_ACT
        cmp dword [rsp + frame.tab_hov], 0
        je .draw_close
        mov r8d, COLOR_TAB_CLOSE_ACT_HOV
        jmp .draw_close
.close_inact:
        mov r8d, COLOR_TAB_CLOSE_INACT
        cmp dword [rsp + frame.tab_hov], 0
        je .draw_close
        mov r8d, COLOR_TAB_CLOSE_HOV
.draw_close:
        call _paint_draw_icon

.tab_sep:
        // Vertical separator between adjacent inactive tabs (TAHOE & CLASSIC only)
        cmp dword [rsp + frame.style], abi.STYLE_MINIMAL
        je .next_tab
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
        mov r8d, 16
        mov r9d, 16
        cmp dword [rsp + frame.style], abi.STYLE_CLASSIC
        jne .draw_sep
        mov edx, 13
        mov r8d, 17
        mov r9d, 18
.draw_sep:
        call _paint_blend_white_rect

.next_tab:
        add r13d, 1
        jmp .tab_lp

.draw_new_btn:
        // 4. Minimal '+' new-tab button at trailing right (layout_new_tab_btn_rect)
        cmp dword [rbx + abi.Surface.width], 38
        jl .done

        mov rdi, rbp
        mov esi, dword [rbx + abi.Surface.width]
        lea rdx, [rsp + frame.btn_rect]
        call layout.layout_new_tab_btn_rect

        mov r13d, COLOR_TAB_NEW_ARGB
        test dword [rsp + frame.chrome_flags], PAINT_CHROME_HOVER_NEW
        jz .draw_plus_cross

        cmp dword [rsp + frame.style], abi.STYLE_TAHOE
        jne .new_btn_rect_hov

        // STYLE_TAHOE: soft 6px concentric rounded glass hover pill
        mov rdi, rbx
        mov esi, dword [rsp + frame.btn_rect + abi.Rect.x]
        mov edx, dword [rsp + frame.btn_rect + abi.Rect.y]
        mov ecx, dword [rsp + frame.btn_rect + abi.Rect.w]
        mov r8d, dword [rsp + frame.btn_rect + abi.Rect.h]
        mov r9d, (14 << 16) | (24 << 8) | 22
        call _paint_blend_pill6
        mov r13d, COLOR_TAB_NEW_HOV_ARGB
        jmp .draw_plus_cross

.new_btn_rect_hov:
        mov rdi, rbx
        mov esi, dword [rsp + frame.btn_rect + abi.Rect.x]
        add esi, 2
        mov edx, dword [rsp + frame.btn_rect + abi.Rect.y]
        add edx, 2
        mov ecx, dword [rsp + frame.btn_rect + abi.Rect.w]
        sub ecx, 4
        mov r8d, dword [rsp + frame.btn_rect + abi.Rect.h]
        sub r8d, 4
        mov r9d, 20
        call _paint_blend_white_rect
        mov r13d, COLOR_TAB_NEW_HOV_ARGB

.draw_plus_cross:
        // Vendored Phosphor '+' icon centered at (btn.x + btn.w/2, btn.y + btn.h/2)
        mov r14d, dword [rsp + frame.btn_rect + abi.Rect.w]
        shr r14d, 1
        add r14d, dword [rsp + frame.btn_rect + abi.Rect.x]     // r14d = cx
        mov r15d, dword [rsp + frame.btn_rect + abi.Rect.h]
        shr r15d, 1
        add r15d, dword [rsp + frame.btn_rect + abi.Rect.y]     // r15d = cy

        mov rdi, rbx
        mov esi, r14d
        mov edx, r15d
        mov ecx, icons.ICON_TAB_NEW
        mov r8d, r13d
        and r8d, 0x00FFFFFF
        call _paint_draw_icon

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
// 5c. paint_window_frame(rdi=abi.Surface*, esi=bg_alpha_u32, edx=win_state_u32, ecx=has_alpha_and_style_u32)
// ecx bit 0 = has_alpha; ecx bits 8..9 = style (0=TAHOE, 1=CLASSIC, 2=MINIMAL); bit 10 = PAINT_FRAME_FROST.
// Applies 12px (TAHOE/MINIMAL) or 10px (CLASSIC) SSAA rounded corners + dual-contrast
// Golden Gate glass rim (outer 1px dark contrast stroke + inner 1px specular key-light,
// upgraded to 2px frosted inner bevel rim when PAINT_FRAME_FROST is set)
// when floating CSD + ARGB alpha, or flattens cleanly to a 1px 0xFF262A38 square hairline.
// ============================================================================
paint_window_frame:
    frame save rbx, rbp, r12, r13, r14, r15, locals(surf: u64, pixels: u64, mask_tbl: u64, dark_tbl: u64, rim_tbl: u64, w: i32, h: i32, stride: u32, rad: i32, dy: i32, dx: i32, mask_cov: u32, dark_cov: u32, rim_cov: u32, bot_rim: u32, is_frost: u32), align 16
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

        // use_round = (ecx & 1) && CSD && !(TILED|MAXIMIZED|FULLSCREEN) && w>=32 && h>=32
        test ecx, 1
        jz .square_frame
        test edx, abi.WIN_STATE_CSD
        jz .square_frame
        test edx, abi.WIN_STATE_TILED | abi.WIN_STATE_MAXIMIZED | abi.WIN_STATE_FULLSCREEN
        jnz .square_frame
        cmp r12d, 32
        jl .square_frame
        cmp r13d, 32
        jl .square_frame

        // Unpack frost bit (bit 10)
        xor eax, eax
        test ecx, PAINT_FRAME_FROST
        setnz al
        mov dword [rsp + frame.is_frost], eax

        // Select 10px tables for STYLE_CLASSIC, 12px tables for STYLE_TAHOE / STYLE_MINIMAL
        mov eax, ecx
        shr eax, PAINT_FRAME_STYLE_SHIFT
        and eax, 3
        cmp eax, abi.STYLE_CLASSIC
        je .use_r10

        mov dword [rsp + frame.rad], 12
        lea rax, [paint_corner12_mask]
        mov qword [rsp + frame.mask_tbl], rax
        lea rax, [paint_corner12_dark]
        mov qword [rsp + frame.dark_tbl], rax
        lea rax, [paint_corner12_rim]
        mov qword [rsp + frame.rim_tbl], rax
        jmp .draw_straight_edges

.use_r10:
        mov dword [rsp + frame.rad], 10
        lea rax, [paint_corner10_mask]
        mov qword [rsp + frame.mask_tbl], rax
        lea rax, [paint_corner10_dark]
        mov qword [rsp + frame.dark_tbl], rax
        lea rax, [paint_corner10_rim]
        mov qword [rsp + frame.rim_tbl], rax

.draw_straight_edges:
        // Straight span lengths: horiz_w = w - 2*rad, vert_h = h - 2*rad
        mov r14d, dword [rsp + frame.rad]
        mov r15d, r12d
        sub r15d, r14d
        sub r15d, r14d                      // r15d = horiz_w

        // ebp = outer dark contrast stroke (normal: #050608 @ 110; frost: #040508 @ 132)
        mov ebp, (110 << 24) | COLOR_FRAME_DARK_STROKE
        cmp dword [rsp + frame.is_frost], 0
        je .dark_set
        mov ebp, (132 << 24) | COLOR_FRAME_DARK_FROST
.dark_set:

        // 1. Top straight edges (x = rad..w-rad-1):
        //    y=0: dark outer contrast stroke
        //    y=1: bright inner specular key-light (46 normal, 64 frost)
        //    y=2 (frost only): soft frost diffusion rgba(232,240,255,22)
        mov rdi, qword [rsp + frame.surf]
        mov esi, r14d
        xor edx, edx
        mov ecx, r15d
        mov r8d, 1
        mov r9d, ebp
        call _paint_blend_color_rect

        mov r9d, 46
        cmp dword [rsp + frame.is_frost], 0
        je .top_rim_draw
        mov r9d, 64
.top_rim_draw:
        mov rdi, qword [rsp + frame.surf]
        mov esi, r14d
        mov edx, 1
        mov ecx, r15d
        mov r8d, 1
        call _paint_blend_white_rect

        cmp dword [rsp + frame.is_frost], 0
        je .bot_edges
        mov rdi, qword [rsp + frame.surf]
        mov esi, r14d
        mov edx, 2
        mov ecx, r15d
        mov r8d, 1
        mov r9d, (22 << 24) | COLOR_FROST_SHEEN
        call _paint_blend_color_rect

.bot_edges:
        // 2. Bottom straight edges (x = rad..w-rad-1):
        //    y=h-1: dark outer contrast stroke
        //    y=h-2: subtle inner specular rim (14 normal, 20 frost)
        mov rdi, qword [rsp + frame.surf]
        mov esi, r14d
        lea edx, [r13d - 1]
        mov ecx, r15d
        mov r8d, 1
        mov r9d, ebp
        call _paint_blend_color_rect

        mov r9d, 14
        cmp dword [rsp + frame.is_frost], 0
        je .bot_rim_draw
        mov r9d, 20
.bot_rim_draw:
        mov rdi, qword [rsp + frame.surf]
        mov esi, r14d
        lea edx, [r13d - 2]
        mov ecx, r15d
        mov r8d, 1
        call _paint_blend_white_rect

        // 3. Left & Right straight edges (y = rad..h-rad-1):
        //    x=0, x=w-1: dark outer contrast stroke
        //    x=1, x=w-2: inner specular rim (22 normal, 32 frost)
        mov r15d, r13d
        sub r15d, r14d
        sub r15d, r14d                      // r15d = vert_h

        mov rdi, qword [rsp + frame.surf]
        xor esi, esi
        mov edx, r14d
        mov ecx, 1
        mov r8d, r15d
        mov r9d, ebp
        call _paint_blend_color_rect

        mov rdi, qword [rsp + frame.surf]
        lea esi, [r12d - 1]
        mov edx, r14d
        mov ecx, 1
        mov r8d, r15d
        mov r9d, ebp
        call _paint_blend_color_rect

        mov r9d, 22
        cmp dword [rsp + frame.is_frost], 0
        je .side_l_draw
        mov r9d, 32
.side_l_draw:
        mov rdi, qword [rsp + frame.surf]
        mov esi, 1
        mov edx, r14d
        mov ecx, 1
        mov r8d, r15d
        call _paint_blend_white_rect

        mov r9d, 22
        cmp dword [rsp + frame.is_frost], 0
        je .side_r_draw
        mov r9d, 32
.side_r_draw:
        mov rdi, qword [rsp + frame.surf]
        lea esi, [r12d - 2]
        mov edx, r14d
        mov ecx, 1
        mov r8d, r15d
        call _paint_blend_white_rect

        // 4. rad x rad AA rounded corner mask + dual-contrast rim mirrored to TL, TR, BL, BR
        mov dword [rsp + frame.dy], 0
.cy_lp:
        mov eax, dword [rsp + frame.dy]
        cmp eax, dword [rsp + frame.rad]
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
        cmp r14d, dword [rsp + frame.rad]
        jae .cy_next

        // idx = dy * rad + dx
        mov eax, dword [rsp + frame.dy]
        imul eax, dword [rsp + frame.rad]
        add eax, r14d
        mov rcx, qword [rsp + frame.mask_tbl]
        movzx esi, byte [rcx + rax]
        mov rcx, qword [rsp + frame.dark_tbl]
        movzx r8d, byte [rcx + rax]
        mov rcx, qword [rsp + frame.rim_tbl]
        movzx edx, byte [rcx + rax]

        // Fast skip untouched interior corner pixels
        cmp esi, 255
        jne .do_corner_px
        mov ecx, r8d
        or ecx, edx
        jz .cx_next

.do_corner_px:
        cmp dword [rsp + frame.is_frost], 0
        je .corner_cov_ok
        // Boost corner dark & rim coverage to match frosted straight edges (110->132, 40->60)
        imul r8d, r8d, 307
        shr r8d, 8
        lea edx, [edx + edx * 2]
        shr edx, 1
.corner_cov_ok:
        mov dword [rsp + frame.mask_cov], esi
        mov dword [rsp + frame.dark_cov], r8d
        mov dword [rsp + frame.rim_cov], edx
        shr edx, 1
        mov dword [rsp + frame.bot_rim], edx

        // r15d = mirrored x = w - 1 - dx
        mov r15d, r12d
        sub r15d, 1
        sub r15d, r14d

        // TL: (dx, dy)
        mov edi, dword [rbx + r14 * 4]
        mov esi, dword [rsp + frame.mask_cov]
        mov edx, dword [rsp + frame.rim_cov]
        mov ecx, dword [rsp + frame.dark_cov]
        call _paint_apply_corner_px
        mov dword [rbx + r14 * 4], eax

        // TR: (w - 1 - dx, dy)
        mov edi, dword [rbx + r15 * 4]
        mov esi, dword [rsp + frame.mask_cov]
        mov edx, dword [rsp + frame.rim_cov]
        mov ecx, dword [rsp + frame.dark_cov]
        call _paint_apply_corner_px
        mov dword [rbx + r15 * 4], eax

        // BL: (dx, h - 1 - dy) — softer bottom specular rim
        mov edi, dword [rbp + r14 * 4]
        mov esi, dword [rsp + frame.mask_cov]
        mov edx, dword [rsp + frame.bot_rim]
        mov ecx, dword [rsp + frame.dark_cov]
        call _paint_apply_corner_px
        mov dword [rbp + r14 * 4], eax

        // BR: (w - 1 - dx, h - 1 - dy)
        mov edi, dword [rbp + r15 * 4]
        mov esi, dword [rsp + frame.mask_cov]
        mov edx, dword [rsp + frame.bot_rim]
        mov ecx, dword [rsp + frame.dark_cov]
        call _paint_apply_corner_px
        mov dword [rbp + r15 * 4], eax

.cx_next:
        add dword [rsp + frame.dx], 1
        jmp .cx_lp

.cy_next:
        add dword [rsp + frame.dy], 1
        jmp .cy_lp

.square_frame:
        // Clean 1px square outer hairline (0xFF262A38) along all 4 edges
        mov rdi, qword [rsp + frame.surf]
        xor esi, esi
        xor edx, edx
        mov ecx, r12d
        mov r8d, 1
        mov r9d, COLOR_FRAME_HAIRLINE
        call paint_fill_rect

        mov rdi, qword [rsp + frame.surf]
        xor esi, esi
        lea edx, [r13d - 1]
        mov ecx, r12d
        mov r8d, 1
        mov r9d, COLOR_FRAME_HAIRLINE
        call paint_fill_rect

        mov rdi, qword [rsp + frame.surf]
        xor esi, esi
        xor edx, edx
        mov ecx, 1
        mov r8d, r13d
        mov r9d, COLOR_FRAME_HAIRLINE
        call paint_fill_rect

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
// Draws a calm, idempotent translucent glass divider (rgba(255,255,255,24) over
// smoked glass = 0xDD27282D) so split boundaries never accumulate across frames
// and harmonize with every style and glass opacity.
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
        mov r9d, COLOR_DIVIDER_GLASS_ARGB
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
// flags_u32 bits 5..6 = style (0=TAHOE, 1=CLASSIC, 2=MINIMAL).
// ============================================================================
paint_pane:
    frame save rbx, rbp, r12, r13, r14, r15, locals(proc_buf: u8[720], clip: abi.Rect, surf: u64, scr: u64, pane: u64, flags: u32, style: u32, scale: u32, cell_w: u32, cell_h: u32, def_bg_rgb: u32, def_fg_rgb: u32, cur_argb: u32, def_bg_argb: u32, do_full: u32, draw_cur: u32, dim_pane: u32, grid_x: i32, grid_y: i32, pane_r: i32, pane_b: i32, row_idx: u32, col_idx: u32, row_y: i32, cell_x: i32, cur_fg: u32, cur_bg: u32, cur_attrs: u32, cur_cp: u32, is_cur_cell: u32), align 16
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

        // Unpack style (bits 5..6)
        mov eax, r8d
        shr eax, PAINT_FLAG_STYLE_SHIFT
        and eax, 3
        cmp eax, abi.STYLE_COUNT
        jb .st_ok
        xor eax, eax
.st_ok:
        mov dword [rsp + frame.style], eax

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

        // dim_pane = (!active_pane) && multi_pane
        xor eax, eax
        test dword [rsp + frame.flags], PAINT_FLAG_ACTIVE_PANE
        jnz .store_dim
        test dword [rsp + frame.flags], PAINT_FLAG_MULTI_PANE
        jz .store_dim
        mov eax, 1
.store_dim:
        mov dword [rsp + frame.dim_pane], eax

        // Style-specific default BG, FG & cursor palette
        mov eax, dword [rsp + frame.style]
        cmp eax, abi.STYLE_CLASSIC
        je .pal_classic
        cmp eax, abi.STYLE_MINIMAL
        je .pal_minimal

        // STYLE_TAHOE: #14151B (inactive split pane ~5% deeper: #121319)
        mov edi, COLOR_BG_TAHOE
        cmp dword [rsp + frame.dim_pane], 0
        je .pal_tahoe_fg
        mov edi, 0x00121319
.pal_tahoe_fg:
        mov dword [rsp + frame.def_bg_rgb], edi
        mov dword [rsp + frame.def_fg_rgb], COLOR_FG_TAHOE
        mov dword [rsp + frame.cur_argb], COLOR_CURSOR_ARGB
        jmp .pal_premul

.pal_classic:
        mov edi, COLOR_BG_CLASSIC
        mov dword [rsp + frame.def_bg_rgb], edi
        mov dword [rsp + frame.def_fg_rgb], COLOR_FG_CLASSIC
        mov dword [rsp + frame.cur_argb], COLOR_CURSOR_CLASSIC
        jmp .pal_premul

.pal_minimal:
        mov edi, COLOR_BG_MINIMAL
        mov dword [rsp + frame.def_bg_rgb], edi
        mov dword [rsp + frame.def_fg_rgb], COLOR_FG_MINIMAL
        mov dword [rsp + frame.cur_argb], COLOR_CURSOR_ARGB

.pal_premul:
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

        mov eax, dword [rsp + frame.cur_argb]
        mov dword [rsp + frame.cur_bg], eax
        mov eax, dword [rsp + frame.def_bg_rgb]
        mov dword [rsp + frame.cur_fg], eax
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
        cmp edi, abi.COLOR_DEFAULT
        jne .explicit_fg
        mov r15d, dword [rsp + frame.def_fg_rgb]
        jmp .norm_bg
.explicit_fg:
        mov esi, 1
        mov edx, r13d
        call paint_resolve_color
        mov r15d, eax                       // r15d = fg_rgb

.norm_bg:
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
        cmp edi, abi.COLOR_DEFAULT
        jne .inv_explicit_bg
        mov r15d, dword [rsp + frame.def_bg_rgb]
        jmp .inv_fg
.inv_explicit_bg:
        xor esi, esi
        xor edx, edx
        call paint_resolve_color
        mov r15d, eax                       // r15d = fg_rgb

.inv_fg:
        mov edi, dword [r12 + abi.Cell.fg]
        cmp edi, abi.COLOR_DEFAULT
        jne .inv_explicit_fg
        mov eax, dword [rsp + frame.def_fg_rgb]
        or eax, 0xFF000000
        jmp .store_colors
.inv_explicit_fg:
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
        mov rax, qword [rsp + frame.surf]
        mov rdx, qword [rax + abi.Surface.font_atlas]
        call font.font_ascii_glyph_atlas    // rax = 9x18 glyph ptr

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
        // Unfocused window: 1px hollow rectangle outline around cursor cell in style cursor color
        // Top edge
        mov rdi, qword [rsp + frame.surf]
        mov esi, dword [rsp + frame.cell_x]
        mov edx, dword [rsp + frame.row_y]
        mov ecx, dword [rsp + frame.cell_w]
        mov r8d, 1
        mov r9d, dword [rsp + frame.cur_argb]
        call paint_fill_rect
        // Bottom edge
        mov rdi, qword [rsp + frame.surf]
        mov esi, dword [rsp + frame.cell_x]
        mov edx, dword [rsp + frame.row_y]
        add edx, dword [rsp + frame.cell_h]
        sub edx, 1
        mov ecx, dword [rsp + frame.cell_w]
        mov r8d, 1
        mov r9d, dword [rsp + frame.cur_argb]
        call paint_fill_rect
        // Left edge
        mov rdi, qword [rsp + frame.surf]
        mov esi, dword [rsp + frame.cell_x]
        mov edx, dword [rsp + frame.row_y]
        mov ecx, 1
        mov r8d, dword [rsp + frame.cell_h]
        mov r9d, dword [rsp + frame.cur_argb]
        call paint_fill_rect
        // Right edge
        mov rdi, qword [rsp + frame.surf]
        mov esi, dword [rsp + frame.cell_x]
        add esi, dword [rsp + frame.cell_w]
        sub esi, 1
        mov edx, dword [rsp + frame.row_y]
        mov ecx, 1
        mov r8d, dword [rsp + frame.cell_h]
        mov r9d, dword [rsp + frame.cur_argb]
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
        mov r9d, dword [rsp + frame.cur_argb]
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
        mov r9d, dword [rsp + frame.cur_argb]
        call paint_fill_rect

.next_col:
        add dword [rsp + frame.col_idx], 1
        jmp .col_lp

.next_row:
        add dword [rsp + frame.row_idx], 1
        jmp .row_lp

.after_rows:
        // STYLE_CLASSIC only: subtle 2px Apple Blue (#0A84FF) active split-pane top indicator.
        // STYLE_TAHOE and STYLE_MINIMAL stay calm and noise-free (no top accent bar!).
        cmp dword [rsp + frame.style], abi.STYLE_CLASSIC
        jne .done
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
        mov r9d, COLOR_ACCENT_CLASSIC_ARGB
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
        jae .draw_icons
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

.draw_icons:
        // Vendored Phosphor icon set showcase at y = 148, 28px spacing
        xor r13d, r13d
        mov r14d, 40
.ic_lp:
        cmp r13d, icons.ICON_COUNT
        jae .done
        mov rdi, rbx
        mov esi, r14d
        mov edx, 148
        mov ecx, r13d
        mov r8d, COLOR_FG_DEFAULT
        call _paint_draw_icon
        add r14d, 28
        add r13d, 1
        jmp .ic_lp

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

// 12x12 (144-byte) precomputed 8-bit AA rounded corner mask (radius 12px, 16x16 SSAA)
align 16
paint_corner12_mask:
    byte   0,   0,   0,   0,   0,   0,   0,  33, 122, 186, 230, 253
    byte   0,   0,   0,   0,   0,  32, 167, 253, 255, 255, 255, 255
    byte   0,   0,   0,   0,  92, 243, 255, 255, 255, 255, 255, 255
    byte   0,   0,   0, 120, 255, 255, 255, 255, 255, 255, 255, 255
    byte   0,   0,  92, 255, 255, 255, 255, 255, 255, 255, 255, 255
    byte   0,  32, 243, 255, 255, 255, 255, 255, 255, 255, 255, 255
    byte   0, 167, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255
    byte  33, 253, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255
    byte 122, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255
    byte 186, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255
    byte 230, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255
    byte 253, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255

// 12x12 (144-byte) precomputed 1px outer dark glass contrast stroke alpha (max 110, 16x16 SSAA)
align 16
paint_corner12_dark:
    byte   0,   0,   0,   0,   0,   0,   0,  14,  52,  80,  99, 109
    byte   0,   0,   0,   0,   0,  14,  72, 101,  63,  32,  12,   1
    byte   0,   0,   0,   0,  40, 101,  53,   4,   0,   0,   0,   0
    byte   0,   0,   0,  52,  95,  18,   0,   0,   0,   0,   0,   0
    byte   0,   0,  40,  95,  12,   0,   0,   0,   0,   0,   0,   0
    byte   0,  14, 101,  18,   0,   0,   0,   0,   0,   0,   0,   0
    byte   0,  72,  53,   0,   0,   0,   0,   0,   0,   0,   0,   0
    byte  14, 101,   4,   0,   0,   0,   0,   0,   0,   0,   0,   0
    byte  52,  63,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0
    byte  80,  32,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0
    byte  99,  12,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0
    byte 109,   1,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0

// 12x12 (144-byte) precomputed 1px inner specular glass rim alpha (max 40, 16x16 SSAA)
align 16
paint_corner12_rim:
    byte   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0
    byte   0,   0,   0,   0,   0,   0,   0,   3,  17,  28,  36,  40
    byte   0,   0,   0,   0,   0,   1,  21,  37,  26,  13,   5,   0
    byte   0,   0,   0,   0,   5,  33,  26,   4,   0,   0,   0,   0
    byte   0,   0,   0,   5,  35,  16,   0,   0,   0,   0,   0,   0
    byte   0,   0,   1,  33,  16,   0,   0,   0,   0,   0,   0,   0
    byte   0,   0,  21,  26,   0,   0,   0,   0,   0,   0,   0,   0
    byte   0,   3,  37,   4,   0,   0,   0,   0,   0,   0,   0,   0
    byte   0,  17,  26,   0,   0,   0,   0,   0,   0,   0,   0,   0
    byte   0,  28,  13,   0,   0,   0,   0,   0,   0,   0,   0,   0
    byte   0,  36,   5,   0,   0,   0,   0,   0,   0,   0,   0,   0
    byte   0,  40,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0

// 10x10 (100-byte) precomputed 8-bit AA rounded corner mask (radius 10px, 16x16 SSAA)
align 16
paint_corner10_mask:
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

// 10x10 (100-byte) precomputed 1px outer dark glass contrast stroke alpha (max 110, 16x16 SSAA)
align 16
paint_corner10_dark:
    byte   0,   0,   0,   0,   0,   3,  40,  75,  97, 109
    byte   0,   0,   0,   0,  38,  98,  79,  40,  14,   2
    byte   0,   0,   1,  65,  92,  24,   0,   0,   0,   0
    byte   0,   0,  65,  82,   5,   0,   0,   0,   0,   0
    byte   0,  38,  92,   5,   0,   0,   0,   0,   0,   0
    byte   3,  98,  24,   0,   0,   0,   0,   0,   0,   0
    byte  40,  79,   0,   0,   0,   0,   0,   0,   0,   0
    byte  75,  40,   0,   0,   0,   0,   0,   0,   0,   0
    byte  97,  14,   0,   0,   0,   0,   0,   0,   0,   0
    byte 109,   2,   0,   0,   0,   0,   0,   0,   0,   0

// 10x10 (100-byte) precomputed 1px inner specular glass rim alpha (max 40, 16x16 SSAA)
align 16
paint_corner10_rim:
    byte   0,   0,   0,   0,   0,   0,   0,   0,   0,   0
    byte   0,   0,   0,   0,   0,   0,  11,  26,  35,  39
    byte   0,   0,   0,   0,   7,  31,  32,  16,   6,   1
    byte   0,   0,   0,  10,  37,  16,   0,   0,   0,   0
    byte   0,   0,   7,  37,  10,   0,   0,   0,   0,   0
    byte   0,   0,  31,  16,   0,   0,   0,   0,   0,   0
    byte   0,  11,  32,   0,   0,   0,   0,   0,   0,   0
    byte   0,  26,  16,   0,   0,   0,   0,   0,   0,   0
    byte   0,  35,   6,   0,   0,   0,   0,   0,   0,   0
    byte   0,  39,   1,   0,   0,   0,   0,   0,   0,   0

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
