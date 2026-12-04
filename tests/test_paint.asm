// tests/test_paint.asm — Headless Unit & Invariant Tests for src/paint.asm
// Verifies color resolution, premultiplied ARGB8888 math, tab bar, split panes,
// dividers, truecolor + box-drawing + cursor rendering, scale=2, and paint_test_card,
// with a full 800x600 (480,000 pixel) premultiplied-alpha invariant sweep.
bits 64
org 0x400000

import "abi.asm" as abi
import "linux.asm" as linux
import "font.asm" as font
import "screen.asm" as screen
import "layout.asm" as layout
import "paint.asm" as paint

SURF_W = 800
SURF_H = 600
SURF_PIXELS = SURF_W * SURF_H

ehdr:
    emit abi.elf64_wx_header(entry=_start, base=ehdr, rx_size=text_end - ehdr, rw_off=text_end - ehdr, rw_vaddr=text_end, rw_filesz=0, rw_memsz=bss_end - text_end)

contract _sweep_premul
    inputs    rdi, rsi
    outputs   rax
    clobbers  rcx, rdx, r8, r9, flags
    stack_max 0
    stack_net 0
end

contract _start
    inputs    none
    outputs   none
    clobbers  rax, rbx, rcx, rdx, rsi, rdi, r8..r15, flags
    stack_max 2048
    noreturn
end

// Helper: _sweep_premul(rdi=u32* pixels, rsi=count) -> rax=1 if ALL pixels satisfy R,G,B <= A else 0
align 16
_sweep_premul:
    xor rcx, rcx
.lp:
    cmp rcx, rsi
    jae .ok
    mov eax, dword [rdi + rcx * 4]
    mov edx, eax
    shr edx, 24                         // edx = A
    mov r8d, eax
    shr r8d, 16
    and r8d, 0xFF                       // r8d = R
    cmp r8d, edx
    ja .bad
    mov r9d, eax
    shr r9d, 8
    and r9d, 0xFF                       // r9d = G
    cmp r9d, edx
    ja .bad
    and eax, 0xFF                       // eax = B
    cmp eax, edx
    ja .bad
    add rcx, 1
    jmp .lp
.ok:
    mov eax, 1
    ret
.bad:
    xor eax, eax
    ret

align 16
_start:
    // ========================================================================
    // 1. paint_resolve_color: default, ANSI 0..15, bold brightening, 6x6x6, gray, RGB
    // ========================================================================
    // Default FG & BG
    mov edi, abi.COLOR_DEFAULT
    mov esi, 1
    xor edx, edx
    call paint.paint_resolve_color
    cmp eax, 0x00E6E9EF
    jne .fail1

    mov edi, abi.COLOR_DEFAULT
    xor esi, esi
    xor edx, edx
    call paint.paint_resolve_color
    cmp eax, 0x0012141B
    jne .fail1

    // ANSI 0..15 spot checks
    mov edi, abi.COLOR_TAG_INDEXED | 0
    mov esi, 1
    xor edx, edx
    call paint.paint_resolve_color
    cmp eax, 0x001A1D28
    jne .fail1

    mov edi, abi.COLOR_TAG_INDEXED | 1
    mov esi, 1
    xor edx, edx
    call paint.paint_resolve_color
    cmp eax, 0x00F7768E
    jne .fail1

    mov edi, abi.COLOR_TAG_INDEXED | 4
    mov esi, 1
    xor edx, edx
    call paint.paint_resolve_color
    cmp eax, 0x007AA2F7
    jne .fail1

    mov edi, abi.COLOR_TAG_INDEXED | 15
    mov esi, 1
    xor edx, edx
    call paint.paint_resolve_color
    cmp eax, 0x00FFFFFF
    jne .fail1

    // Bold brightening: ANSI 0..7 -> 8..15 when is_fg=1, is_bold=1
    mov edi, abi.COLOR_TAG_INDEXED | 1
    mov esi, 1
    mov edx, 1
    call paint.paint_resolve_color
    cmp eax, 0x00FF899D                 // ANSI 9
    jne .fail1

    // Bold does NOT brighten background (is_fg=0)
    mov edi, abi.COLOR_TAG_INDEXED | 1
    xor esi, esi
    mov edx, 1
    call paint.paint_resolve_color
    cmp eax, 0x00F7768E                 // stays ANSI 1
    jne .fail1

    // 6x6x6 RGB cube: 16 -> 0x000000, 196 -> 0xFF0000, 231 -> 0xFFFFFF
    mov edi, abi.COLOR_TAG_INDEXED | 16
    mov esi, 1
    xor edx, edx
    call paint.paint_resolve_color
    cmp eax, 0x00000000
    jne .fail1

    mov edi, abi.COLOR_TAG_INDEXED | 196
    mov esi, 1
    xor edx, edx
    call paint.paint_resolve_color
    cmp eax, 0x00FF0000
    jne .fail1

    mov edi, abi.COLOR_TAG_INDEXED | 231
    mov esi, 1
    xor edx, edx
    call paint.paint_resolve_color
    cmp eax, 0x00FFFFFF
    jne .fail1

    // Grayscale: 232 -> 0x080808, 255 -> 0xEEEEEE
    mov edi, abi.COLOR_TAG_INDEXED | 232
    mov esi, 1
    xor edx, edx
    call paint.paint_resolve_color
    cmp eax, 0x00080808
    jne .fail1

    mov edi, abi.COLOR_TAG_INDEXED | 255
    mov esi, 1
    xor edx, edx
    call paint.paint_resolve_color
    cmp eax, 0x00EEEEEE
    jne .fail1

    // 24-bit truecolor RGB
    mov edi, 0x00123456
    mov esi, 1
    xor edx, edx
    call paint.paint_resolve_color
    cmp eax, 0x00123456
    jne .fail1

    // ========================================================================
    // 2. paint_premul_rgb: exact premultiplication & R,G,B <= A across 0..255
    // ========================================================================
    mov edi, 0x00FFFFFF
    xor esi, esi
    call paint.paint_premul_rgb
    test eax, eax
    jnz .fail2

    mov edi, 0x00123456
    mov esi, 255
    call paint.paint_premul_rgb
    cmp eax, 0xFF123456
    jne .fail2

    mov edi, 0x00FFFFFF
    mov esi, 128
    call paint.paint_premul_rgb
    cmp eax, 0x80808080
    jne .fail2

    // Sweep alpha 0..255 with 0xFF8040 and verify R,G,B <= A
    xor r12d, r12d
.pm_lp:
    cmp r12d, 256
    jae .pm_done
    mov edi, 0x00FF8040
    mov esi, r12d
    call paint.paint_premul_rgb
    mov edx, eax
    shr edx, 24                         // A
    cmp edx, r12d
    jne .fail2
    mov ecx, eax
    shr ecx, 16
    and ecx, 0xFF                       // R
    cmp ecx, edx
    ja .fail2
    mov ecx, eax
    shr ecx, 8
    and ecx, 0xFF                       // G
    cmp ecx, edx
    ja .fail2
    and eax, 0xFF                       // B
    cmp eax, edx
    ja .fail2
    add r12d, 1
    jmp .pm_lp
.pm_done:

    // ========================================================================
    // 2b. Verify _sweep_premul rejects non-premultiplied pixel (R > A)
    // ========================================================================
    mov dword [fb], 0x80FFFFFF          // invalid: R=255 > A=128
    lea rdi, [fb]
    mov esi, 1
    call _sweep_premul
    test eax, eax
    jnz .fail2

    // ========================================================================
    // 3. Full 800x600 Surface Composition: Tabbar + Split Panes + Dividers
    // ========================================================================
    lea rdi, [surf]
    lea rax, [fb]
    mov qword [rdi + abi.Surface.pixels], rax
    mov dword [rdi + abi.Surface.width], SURF_W
    mov dword [rdi + abi.Surface.height], SURF_H
    mov dword [rdi + abi.Surface.stride_bytes], SURF_W * 4
    mov dword [rdi + abi.Surface.reserved], 0

    // Init LayoutState: 2 tabs, split active tab left-right
    lea rdi, [lstate]
    call layout.layout_init

    lea rdi, [lstate]
    mov esi, 1
    call layout.layout_add_tab

    lea rdi, [lstate]
    xor esi, esi
    lea rdx, [str_tab0]
    mov ecx, 5
    call layout.layout_set_tab_title

    lea rdi, [lstate]
    mov esi, 2
    call layout.layout_add_tab

    lea rdi, [lstate]
    mov esi, 1
    lea rdx, [str_tab1]
    mov ecx, 6
    call layout.layout_set_tab_title

    lea rdi, [lstate]
    mov esi, abi.SPLIT_LEFT_RIGHT
    mov edx, 3
    call layout.layout_split_active

    // Init Screen (36x20) with truecolor text, box-drawing '─', and block cursor
    lea rdi, [scr]
    mov esi, 36
    mov edx, 20
    call screen.screen_init
    test rax, rax
    jnz .fail3

    // Write "ROTOM" in truecolor 0x00FF55AA with default bg
    mov dword [scr + screen.Screen.pen_fg], 0x00FF55AA
    mov dword [scr + screen.Screen.pen_bg], abi.COLOR_DEFAULT
    mov word [scr + screen.Screen.pen_attrs], abi.ATTR_BOLD | abi.ATTR_UNDERLINE

    lea rdi, [scr]
    mov esi, 'R'
    mov edx, 1
    call screen.screen_put_char
    lea rdi, [scr]
    mov esi, 'O'
    mov edx, 1
    call screen.screen_put_char
    lea rdi, [scr]
    mov esi, 'T'
    mov edx, 1
    call screen.screen_put_char
    lea rdi, [scr]
    mov esi, 'O'
    mov edx, 1
    call screen.screen_put_char
    lea rdi, [scr]
    mov esi, 'M'
    mov edx, 1
    call screen.screen_put_char

    // Write procedural box-drawing '─' (U+2500) at col 5
    mov word [scr + screen.Screen.pen_attrs], 0
    mov dword [scr + screen.Screen.pen_fg], abi.COLOR_TAG_INDEXED | 4
    lea rdi, [scr]
    mov esi, 0x2500
    mov edx, 1
    call screen.screen_put_char

    // Cursor is now at (row=0, col=6), style = CURSOR_BLOCK
    mov byte [scr + screen.Screen.cursor_style], abi.CURSOR_BLOCK

    // Paint top tab bar
    lea rdi, [surf]
    lea rsi, [lstate]
    mov edx, abi.DEFAULT_BG_ALPHA
    call paint.paint_tabbar

    // Compute content rect [0, TABBAR_H, 800, 600 - TABBAR_H)
    mov dword [content_rect + abi.Rect.x], 0
    mov dword [content_rect + abi.Rect.y], abi.TABBAR_H
    mov dword [content_rect + abi.Rect.w], SURF_W
    mov dword [content_rect + abi.Rect.h], SURF_H - abi.TABBAR_H

    lea rdi, [lstate]
    lea rsi, [content_rect]
    lea rdx, [panes]
    mov ecx, abi.MAX_LEAVES_TAB
    call layout.layout_compute_panes
    cmp eax, 2
    jne .fail3
    mov r12d, eax                       // 2 panes

    // Paint both panes (pane 0 inactive, pane 1 active)
    lea rbx, [panes]
    xor r13d, r13d
.pane_lp:
    cmp r13d, r12d
    jae .paint_divs
    mov eax, r13d
    imul rax, rax, abi.PanePlacement.SIZE
    lea r14, [rbx + rax]

    mov r8d, paint.PAINT_FLAG_MULTI_PANE | paint.PAINT_FLAG_FORCE_FULL | paint.PAINT_FLAG_WIN_FOCUSED | paint.PAINT_FLAG_CURSOR_BLINK
    cmp dword [r14 + abi.PanePlacement.is_active], 0
    je .pane_call
    or r8d, paint.PAINT_FLAG_ACTIVE_PANE
.pane_call:
    lea rdi, [surf]
    lea rsi, [scr]
    lea rdx, [r14 + abi.PanePlacement.rect]
    mov ecx, abi.DEFAULT_BG_ALPHA
    mov r9d, 1                          // scale = 1
    call paint.paint_pane
    add r13d, 1
    jmp .pane_lp

.paint_divs:
    lea rdi, [lstate]
    lea rsi, [content_rect]
    lea rdx, [divs]
    mov ecx, abi.MAX_NODES_PER_TAB
    call layout.layout_compute_dividers
    cmp eax, 1
    jne .fail3

    lea rdi, [surf]
    lea rsi, [divs]
    mov edx, eax
    call paint.paint_dividers

    // Full 800x600 premultiplied alpha invariant sweep!
    lea rdi, [fb]
    mov esi, SURF_PIXELS
    call _sweep_premul
    cmp eax, 1
    jne .fail4

    // Check divider pixel is opaque 0xFF2A2F40
    lea rbx, [fb]
    mov eax, dword [divs + abi.Rect.y]
    imul eax, SURF_W
    add eax, dword [divs + abi.Rect.x]
    cmp dword [rbx + rax * 4], 0xFF2A2F40
    jne .fail4

    // Check active pane (panes[1]) has:
    // - top accent bar at (rect.x + 10, rect.y) == 0xFF7AA2F7
    lea r14, [panes + abi.PanePlacement.SIZE]
    mov eax, dword [r14 + abi.PanePlacement.rect + abi.Rect.y]
    imul eax, SURF_W
    add eax, dword [r14 + abi.PanePlacement.rect + abi.Rect.x]
    add eax, 10
    cmp dword [rbx + rax * 4], 0xFF7AA2F7
    jne .fail4

    // - translucent default background pixel in empty bottom-right of pane has A == DEFAULT_BG_ALPHA
    mov eax, dword [r14 + abi.PanePlacement.rect + abi.Rect.y]
    add eax, 300
    imul eax, SURF_W
    add eax, dword [r14 + abi.PanePlacement.rect + abi.Rect.x]
    add eax, 200
    mov eax, dword [rbx + rax * 4]
    shr eax, 24
    cmp eax, abi.DEFAULT_BG_ALPHA
    jne .fail4

    // - box-drawing '─' at col 5, row 0 has opaque core pixel (A == 255) at center y = grid_y + 10
    mov eax, dword [r14 + abi.PanePlacement.rect + abi.Rect.y]
    add eax, abi.PANE_PAD_Y + 10
    imul eax, SURF_W
    add eax, dword [r14 + abi.PanePlacement.rect + abi.Rect.x]
    add eax, abi.PANE_PAD_X + 5 * abi.CELL_W + 4
    mov eax, dword [rbx + rax * 4]
    shr eax, 24
    cmp eax, 255
    jne .fail4

    // - block cursor at col 6, row 0 has opaque #E6E9EF (0xFFE6E9EF)
    mov eax, dword [r14 + abi.PanePlacement.rect + abi.Rect.y]
    add eax, abi.PANE_PAD_Y + 2
    imul eax, SURF_W
    add eax, dword [r14 + abi.PanePlacement.rect + abi.Rect.x]
    add eax, abi.PANE_PAD_X + 6 * abi.CELL_W + 2
    cmp dword [rbx + rax * 4], 0xFFE6E9EF
    jne .fail4

    // Also test scale = 2 on active pane and re-verify premultiplied invariant!
    lea rdi, [surf]
    lea rsi, [scr]
    lea rdx, [r14 + abi.PanePlacement.rect]
    mov ecx, abi.DEFAULT_BG_ALPHA
    mov r8d, paint.PAINT_FLAG_ACTIVE_PANE | paint.PAINT_FLAG_WIN_FOCUSED | paint.PAINT_FLAG_CURSOR_BLINK | paint.PAINT_FLAG_FORCE_FULL
    mov r9d, 2
    call paint.paint_pane

    lea rdi, [fb]
    mov esi, SURF_PIXELS
    call _sweep_premul
    cmp eax, 1
    jne .fail4

    // Test unfocused hollow cursor (win_focused == 0) + ATTR_INVERSE + ATTR_STRIKE
    mov word [scr + screen.Screen.pen_attrs], abi.ATTR_INVERSE | abi.ATTR_STRIKE
    mov dword [scr + screen.Screen.pen_fg], abi.COLOR_DEFAULT
    mov dword [scr + screen.Screen.pen_bg], abi.COLOR_DEFAULT
    lea rdi, [scr]
    mov esi, 'I'
    mov edx, 1
    call screen.screen_put_char         // col 6 now has inverse 'I', cursor at col 7

    lea rdi, [surf]
    lea rsi, [scr]
    lea rdx, [r14 + abi.PanePlacement.rect]
    mov ecx, abi.DEFAULT_BG_ALPHA
    mov r8d, paint.PAINT_FLAG_ACTIVE_PANE | paint.PAINT_FLAG_CURSOR_BLINK | paint.PAINT_FLAG_FORCE_FULL
    mov r9d, 1
    call paint.paint_pane

    // Verify hollow cursor top-left pixel at col 7 is #E6E9EF and interior pixel is translucent bg
    lea rbx, [fb]
    mov eax, dword [r14 + abi.PanePlacement.rect + abi.Rect.y]
    add eax, abi.PANE_PAD_Y
    imul eax, SURF_W
    add eax, dword [r14 + abi.PanePlacement.rect + abi.Rect.x]
    add eax, abi.PANE_PAD_X + 7 * abi.CELL_W
    cmp dword [rbx + rax * 4], 0xFFE6E9EF
    jne .fail4

    mov eax, dword [r14 + abi.PanePlacement.rect + abi.Rect.y]
    add eax, abi.PANE_PAD_Y + 5
    imul eax, SURF_W
    add eax, dword [r14 + abi.PanePlacement.rect + abi.Rect.x]
    add eax, abi.PANE_PAD_X + 7 * abi.CELL_W + 4
    mov eax, dword [rbx + rax * 4]
    shr eax, 24
    cmp eax, abi.DEFAULT_BG_ALPHA
    jne .fail4

    // Verify inverse cell at col 6 has opaque #E6E9EF background at top-left corner
    mov eax, dword [r14 + abi.PanePlacement.rect + abi.Rect.y]
    add eax, abi.PANE_PAD_Y
    imul eax, SURF_W
    add eax, dword [r14 + abi.PanePlacement.rect + abi.Rect.x]
    add eax, abi.PANE_PAD_X + 6 * abi.CELL_W
    cmp dword [rbx + rax * 4], 0xFFE6E9EF
    jne .fail4

    lea rdi, [fb]
    mov esi, SURF_PIXELS
    call _sweep_premul
    cmp eax, 1
    jne .fail4

    // Clean up screen mmap
    lea rdi, [scr]
    call screen.screen_destroy

    // ========================================================================
    // 4. paint_test_card + Full 480,000-pixel Premultiplied Alpha Sweep
    // ========================================================================
    lea rdi, [surf]
    mov esi, abi.DEFAULT_BG_ALPHA
    call paint.paint_test_card

    lea rdi, [fb]
    mov esi, SURF_PIXELS
    call _sweep_premul
    cmp eax, 1
    jne .fail5

    // Corner pixel (0, 0) must be translucent glass with A == DEFAULT_BG_ALPHA
    mov eax, dword [fb]
    shr eax, 24
    cmp eax, abi.DEFAULT_BG_ALPHA
    jne .fail5

    // First swatch at (40, 80) must be opaque 0xFFF7768E
    mov eax, dword [fb + (80 * SURF_W + 40) * 4]
    cmp eax, 0xFFF7768E
    jne .fail5

    // Text region (32..176, 36..54) must contain opaque glyph core pixels (A == 255)
    lea rbx, [fb]
    xor r12d, r12d                      // opaque count
    mov r13d, 36
.txt_y:
    cmp r13d, 54
    jae .txt_chk
    mov r14d, 32
.txt_x:
    cmp r14d, 176
    jae .txt_ynext
    mov eax, r13d
    imul eax, SURF_W
    add eax, r14d
    mov eax, dword [rbx + rax * 4]
    shr eax, 24
    cmp eax, 255
    jne .txt_xnext
    add r12d, 1
.txt_xnext:
    add r14d, 1
    jmp .txt_x
.txt_ynext:
    add r13d, 1
    jmp .txt_y
.txt_chk:
    test r12d, r12d
    jz .fail5

    // ========================================================================
    // 5. paint_header_bar: seamless integrated tabs, hover states & traffic lights
    // ========================================================================
    lea rdi, [surf]
    lea rsi, [lstate]
    mov edx, abi.DEFAULT_BG_ALPHA
    mov ecx, paint.PAINT_CHROME_FOCUSED | paint.PAINT_CHROME_CSD | paint.PAINT_CHROME_HOVER_TL
    call paint.paint_header_bar

    // Open header bottom hairline at (600, TABBAR_H - 1): translucent white blend over recessed header
    mov eax, dword [fb + ((abi.TABBAR_H - 1) * SURF_W + 600) * 4]
    shr eax, 24
    mov ecx, dword [fb + (18 * SURF_W + 600) * 4]
    shr ecx, 24
    cmp eax, ecx                        // hairline alpha > recessed header alpha
    jbe .fail6
    cmp eax, 255                        // still translucent (not a solid opaque bar)
    jae .fail6

    // Active tab 1 (x=296..515, y=6..35) erases bottom hairline with exact terminal body glass!
    mov edi, paint.COLOR_BG_DEFAULT
    mov esi, abi.DEFAULT_BG_ALPHA
    call paint.paint_premul_rgb
    cmp dword [fb + ((abi.TABBAR_H - 1) * SURF_W + 400) * 4], eax
    jne .fail6

    // Active tab top-left 6px rounded outer corner (296, 6) stays recessed header glass
    mov ecx, dword [fb + (18 * SURF_W + 600) * 4]
    cmp dword [fb + (6 * SURF_W + 296) * 4], ecx
    jne .fail6

    // '+' button idle center at (522 + 13 = 535, 7 + 13 = 20) == 0xFF8A94B2
    cmp dword [fb + (20 * SURF_W + 535) * 4], paint.COLOR_TAB_NEW_ARGB
    jne .fail6

    // Traffic lights focused + hover:
    // Close: center (20,18) has 'x' glyph 0xFF3B0B0A; core (20,16) has red 0xFFFF5F56
    mov eax, dword [fb + (18 * SURF_W + 20) * 4]
    cmp eax, 0xFF3B0B0A
    jne .fail6
    mov eax, dword [fb + (16 * SURF_W + 20) * 4]
    cmp eax, 0xFFFF5F56
    jne .fail6

    // Minimize: center (40,18) has '-' glyph 0xFF5A3D04; core (40,16) has amber 0xFFFFBD2E
    mov eax, dword [fb + (18 * SURF_W + 40) * 4]
    cmp eax, 0xFF5A3D04
    jne .fail6
    mov eax, dword [fb + (16 * SURF_W + 40) * 4]
    cmp eax, 0xFFFFBD2E
    jne .fail6

    // Maximize: center (60,18) has '+' glyph 0xFF0B4314; core (58,16) has green 0xFF27C93F
    mov eax, dword [fb + (18 * SURF_W + 60) * 4]
    cmp eax, 0xFF0B4314
    jne .fail6
    mov eax, dword [fb + (16 * SURF_W + 58) * 4]
    cmp eax, 0xFF27C93F
    jne .fail6

    lea rdi, [fb]
    mov esi, SURF_PIXELS
    call _sweep_premul
    cmp eax, 1
    jne .fail6

    // Hover inactive tab 0 (1 << 8) + '+' button (PAINT_CHROME_HOVER_NEW)
    lea rdi, [surf]
    lea rsi, [lstate]
    mov edx, abi.DEFAULT_BG_ALPHA
    mov ecx, paint.PAINT_CHROME_FOCUSED | paint.PAINT_CHROME_CSD | paint.PAINT_CHROME_HOVER_NEW | (1 << paint.PAINT_CHROME_HOVER_TAB_SHIFT)
    call paint.paint_header_bar

    // '+' button hovered center (535, 20) brightens to 0xFFE6E9EF
    cmp dword [fb + (20 * SURF_W + 535) * 4], paint.COLOR_TAB_NEW_HOV_ARGB
    jne .fail6

    // Inactive tab 0 hover glow at (200, 10) has higher alpha than recessed header (600, 10)
    mov eax, dword [fb + (10 * SURF_W + 200) * 4]
    shr eax, 24
    mov ecx, dword [fb + (10 * SURF_W + 600) * 4]
    shr ecx, 24
    cmp eax, ecx
    jbe .fail6

    lea rdi, [fb]
    mov esi, SURF_PIXELS
    call _sweep_premul
    cmp eax, 1
    jne .fail6

    // Unfocused CSD header (no hover): all 3 traffic lights muted #3D4254
    lea rdi, [surf]
    lea rsi, [lstate]
    mov edx, abi.DEFAULT_BG_ALPHA
    mov ecx, paint.PAINT_CHROME_CSD
    call paint.paint_header_bar

    mov eax, dword [fb + (18 * SURF_W + 20) * 4]
    cmp eax, 0xFF3D4254
    jne .fail6
    mov eax, dword [fb + (18 * SURF_W + 40) * 4]
    cmp eax, 0xFF3D4254
    jne .fail6
    mov eax, dword [fb + (18 * SURF_W + 60) * 4]
    cmp eax, 0xFF3D4254
    jne .fail6

    lea rdi, [fb]
    mov esi, SURF_PIXELS
    call _sweep_premul
    cmp eax, 1
    jne .fail6

    // ========================================================================
    // 6. paint_window_frame: floating CSD+ARGB rounded corners & specular rim
    // ========================================================================
    // Refill surface with translucent glass test card so interior has DEFAULT_BG_ALPHA
    lea rdi, [surf]
    mov esi, abi.DEFAULT_BG_ALPHA
    call paint.paint_test_card

    lea rdi, [surf]
    mov esi, abi.DEFAULT_BG_ALPHA
    mov edx, abi.WIN_STATE_CSD | abi.WIN_STATE_FOCUSED
    mov ecx, 1                          // has_alpha = 1
    call paint.paint_window_frame

    // All 4 outer corners must be 0x00000000 (100% transparent)
    cmp dword [fb + (0 * SURF_W + 0) * 4], 0
    jne .fail7
    cmp dword [fb + (0 * SURF_W + (SURF_W - 1)) * 4], 0
    jne .fail7
    cmp dword [fb + ((SURF_H - 1) * SURF_W + 0) * 4], 0
    jne .fail7
    cmp dword [fb + ((SURF_H - 1) * SURF_W + (SURF_W - 1)) * 4], 0
    jne .fail7

    // Interior pixel (400, 300) retains translucent glass A == DEFAULT_BG_ALPHA
    mov eax, dword [fb + (300 * SURF_W + 400) * 4]
    shr eax, 24
    cmp eax, abi.DEFAULT_BG_ALPHA
    jne .fail7

    // Top straight specular rim at (400, 0) has A > DEFAULT_BG_ALPHA
    mov eax, dword [fb + (0 * SURF_W + 400) * 4]
    shr eax, 24
    cmp eax, abi.DEFAULT_BG_ALPHA
    jbe .fail7

    // AA rounded corner perimeter pixel (4, 1) has 0 < A < DEFAULT_BG_ALPHA
    mov eax, dword [fb + (1 * SURF_W + 4) * 4]
    shr eax, 24
    test eax, eax
    jz .fail7
    cmp eax, abi.DEFAULT_BG_ALPHA
    jae .fail7

    // Full 480,000-pixel premultiplied invariant sweep
    lea rdi, [fb]
    mov esi, SURF_PIXELS
    call _sweep_premul
    cmp eax, 1
    jne .fail7

    // ========================================================================
    // 7. paint_window_frame: WIN_STATE_TILED flattens corners to 0xFF282D3E
    // ========================================================================
    lea rdi, [surf]
    mov esi, abi.DEFAULT_BG_ALPHA
    mov edx, abi.WIN_STATE_CSD | abi.WIN_STATE_TILED
    mov ecx, 1
    call paint.paint_window_frame

    cmp dword [fb + (0 * SURF_W + 0) * 4], 0xFF282D3E
    jne .fail8
    cmp dword [fb + (0 * SURF_W + (SURF_W - 1)) * 4], 0xFF282D3E
    jne .fail8
    cmp dword [fb + ((SURF_H - 1) * SURF_W + 0) * 4], 0xFF282D3E
    jne .fail8
    cmp dword [fb + ((SURF_H - 1) * SURF_W + (SURF_W - 1)) * 4], 0xFF282D3E
    jne .fail8

    lea rdi, [fb]
    mov esi, SURF_PIXELS
    call _sweep_premul
    cmp eax, 1
    jne .fail8

    // All tests passed!
    mov edi, abi.STDOUT
    lea rsi, [msg_pass]
    mov rdx, msg_pass_end - msg_pass
    call linux.sys_write_all
    xor edi, edi
    call linux.sys_exit_group

.fail1:
    mov edi, 1
    jmp .fail_exit
.fail2:
    mov edi, 2
    jmp .fail_exit
.fail3:
    mov edi, 3
    jmp .fail_exit
.fail4:
    mov edi, 4
    jmp .fail_exit
.fail5:
    mov edi, 5
    jmp .fail_exit
.fail6:
    mov edi, 6
    jmp .fail_exit
.fail7:
    mov edi, 7
    jmp .fail_exit
.fail8:
    mov edi, 8
.fail_exit:
    push rdi
    mov edi, abi.STDERR
    lea rsi, [msg_fail]
    mov rdx, msg_fail_end - msg_fail
    call linux.sys_write_all
    pop rdi
    call linux.sys_exit_group

emit linux.text
emit font.text
emit screen.text
emit layout.text
emit paint.text

align 16
str_tab0:     byte "shell", 0
str_tab1:     byte "editor", 0
msg_pass:     byte "PASS test_paint (colors + premul + header_bar + csd_chrome + window_frame + panes + dividers + test_card + 480k sweep)\n"
msg_pass_end:
msg_fail:     byte "FAIL test_paint\n"
msg_fail_end:

align 0x1000
text_end:

region bss, address=text_end
surf:         reserve abi.Surface, align=16
content_rect: reserve abi.Rect, align=16
lstate:       reserve layout.LayoutState, align=16
scr:          reserve screen.Screen, align=16
panes:        reserve abi.PanePlacement[abi.MAX_LEAVES_TAB], align=16
divs:         reserve abi.Rect[abi.MAX_NODES_PER_TAB], align=16
fb:           reserve u32[SURF_PIXELS], align=16
bss_end:      reserve u8[0], align=16
end
