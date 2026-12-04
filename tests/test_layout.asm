// tests/test_layout.asm — Unit Tests for src/layout.asm
bits 64
org 0x400000

import "abi.asm" as abi
import "linux.asm" as linux
import "layout.asm" as layout

ehdr:
    emit abi.elf64_wx_header(entry=_start, base=ehdr, rx_size=text_end - ehdr, rw_off=text_end - ehdr, rw_vaddr=text_end, rw_filesz=0, rw_memsz=bss_end - text_end)

contract _start
    inputs    none
    outputs   none
    clobbers  rax, rbx, rcx, rdx, rsi, rdi, r8..r15, flags
    stack_max 1536
    noreturn
end

align 16
_start:
    // ========================================================================
    // 1. Init, Add Tabs, Navigation & Titles
    // ========================================================================
    lea rdi, [state]
    call layout.layout_init

    cmp dword [state + layout.LayoutState.tab_count], 0
    jne .fail1
    lea rdi, [state]
    call layout.layout_active_pane
    cmp eax, -1
    jne .fail1
    lea rdi, [state]
    xor esi, esi
    call layout.layout_tab_title
    test rax, rax
    jnz .fail1

    // Add 3 tabs with pane_ids 10, 20, 30
    lea rdi, [state]
    mov esi, 10
    call layout.layout_add_tab
    cmp eax, 0
    jne .fail1

    lea rdi, [state]
    mov esi, 20
    call layout.layout_add_tab
    cmp eax, 1
    jne .fail1

    lea rdi, [state]
    mov esi, 30
    call layout.layout_add_tab
    cmp eax, 2
    jne .fail1

    cmp dword [state + layout.LayoutState.tab_count], 3
    jne .fail1
    cmp dword [state + layout.LayoutState.active_tab], 2
    jne .fail1
    lea rdi, [state]
    call layout.layout_active_pane
    cmp eax, 30
    jne .fail1

    // Default title is "rotom"
    lea rdi, [state]
    xor esi, esi
    call layout.layout_tab_title
    mov rdi, rax
    lea rsi, [str_rotom]
    call linux.cstr_eq
    cmp rax, 1
    jne .fail1

    // Set tab 1 title to "editor"
    lea rdi, [state]
    mov esi, 1
    lea rdx, [str_editor]
    mov ecx, 6
    call layout.layout_set_tab_title

    lea rdi, [state]
    mov esi, 1
    call layout.layout_tab_title
    mov rdi, rax
    lea rsi, [str_editor]
    call linux.cstr_eq
    cmp rax, 1
    jne .fail1

    // Next/prev tab wrapping: currently 2 -> next -> 0 -> prev -> 2 -> prev -> 1
    lea rdi, [state]
    call layout.layout_next_tab
    cmp dword [state + layout.LayoutState.active_tab], 0
    jne .fail1

    lea rdi, [state]
    call layout.layout_prev_tab
    cmp dword [state + layout.LayoutState.active_tab], 2
    jne .fail1

    lea rdi, [state]
    call layout.layout_prev_tab
    cmp dword [state + layout.LayoutState.active_tab], 1
    jne .fail1

    // Set active tab valid & invalid
    lea rdi, [state]
    mov esi, 99
    call layout.layout_set_active_tab
    cmp eax, -1
    jne .fail1

    lea rdi, [state]
    xor esi, esi
    call layout.layout_set_active_tab
    test eax, eax
    jnz .fail1
    lea rdi, [state]
    call layout.layout_active_pane
    cmp eax, 10
    jne .fail1

    // Set active pane across tabs
    lea rdi, [state]
    mov esi, 20
    call layout.layout_set_active_pane
    test eax, eax
    jnz .fail1
    cmp dword [state + layout.LayoutState.active_tab], 1
    jne .fail1

    lea rdi, [state]
    mov esi, 999
    call layout.layout_set_active_pane
    cmp eax, -1
    jne .fail1

    // Switch back to tab 0 (pane 10)
    lea rdi, [state]
    mov esi, 10
    call layout.layout_set_active_pane
    test eax, eax
    jnz .fail1

    // ========================================================================
    // 2. Split Right + Split Down, Verify Exact Geometry & Dividers (1080x648)
    // ========================================================================
    mov dword [content_rect + abi.Rect.x], 0
    mov dword [content_rect + abi.Rect.y], abi.TABBAR_H
    mov dword [content_rect + abi.Rect.w], 1080
    mov dword [content_rect + abi.Rect.h], 648

    // Split right -> left=10, right=11 (active=11)
    lea rdi, [state]
    mov esi, abi.SPLIT_LEFT_RIGHT
    mov edx, 11
    call layout.layout_split_active
    test eax, eax
    jnz .fail2

    lea rdi, [state]
    call layout.layout_active_pane
    cmp eax, 11
    jne .fail2

    // Split down on right pane -> top=11, bottom=12 (active=12)
    lea rdi, [state]
    mov esi, abi.SPLIT_TOP_BOTTOM
    mov edx, 12
    call layout.layout_split_active
    test eax, eax
    jnz .fail2

    lea rdi, [state]
    call layout.layout_active_pane
    cmp eax, 12
    jne .fail2

    // Compute panes: expect 3 panes
    lea rdi, [state]
    lea rsi, [content_rect]
    lea rdx, [panes_out]
    mov ecx, abi.MAX_LEAVES_TAB
    call layout.layout_compute_panes
    cmp eax, 3
    jne .fail2

    // Pane 0: id=10, active=0, rect=(0, 36, 539, 648)
    cmp dword [panes_out + 0 * abi.PanePlacement.SIZE + abi.PanePlacement.pane_id], 10
    jne .fail2
    cmp dword [panes_out + 0 * abi.PanePlacement.SIZE + abi.PanePlacement.is_active], 0
    jne .fail2
    cmp dword [panes_out + 0 * abi.PanePlacement.SIZE + abi.PanePlacement.rect + abi.Rect.x], 0
    jne .fail2
    cmp dword [panes_out + 0 * abi.PanePlacement.SIZE + abi.PanePlacement.rect + abi.Rect.y], abi.TABBAR_H
    jne .fail2
    cmp dword [panes_out + 0 * abi.PanePlacement.SIZE + abi.PanePlacement.rect + abi.Rect.w], 539
    jne .fail2
    cmp dword [panes_out + 0 * abi.PanePlacement.SIZE + abi.PanePlacement.rect + abi.Rect.h], 648
    jne .fail2

    // Pane 1: id=11, active=0, rect=(540, 36, 540, 323)
    cmp dword [panes_out + 1 * abi.PanePlacement.SIZE + abi.PanePlacement.pane_id], 11
    jne .fail2
    cmp dword [panes_out + 1 * abi.PanePlacement.SIZE + abi.PanePlacement.is_active], 0
    jne .fail2
    cmp dword [panes_out + 1 * abi.PanePlacement.SIZE + abi.PanePlacement.rect + abi.Rect.x], 540
    jne .fail2
    cmp dword [panes_out + 1 * abi.PanePlacement.SIZE + abi.PanePlacement.rect + abi.Rect.y], abi.TABBAR_H
    jne .fail2
    cmp dword [panes_out + 1 * abi.PanePlacement.SIZE + abi.PanePlacement.rect + abi.Rect.w], 540
    jne .fail2
    cmp dword [panes_out + 1 * abi.PanePlacement.SIZE + abi.PanePlacement.rect + abi.Rect.h], 323
    jne .fail2

    // Pane 2: id=12, active=1, rect=(540, 360, 540, 324)
    cmp dword [panes_out + 2 * abi.PanePlacement.SIZE + abi.PanePlacement.pane_id], 12
    jne .fail2
    cmp dword [panes_out + 2 * abi.PanePlacement.SIZE + abi.PanePlacement.is_active], 1
    jne .fail2
    cmp dword [panes_out + 2 * abi.PanePlacement.SIZE + abi.PanePlacement.rect + abi.Rect.x], 540
    jne .fail2
    cmp dword [panes_out + 2 * abi.PanePlacement.SIZE + abi.PanePlacement.rect + abi.Rect.y], abi.TABBAR_H + 324
    jne .fail2
    cmp dword [panes_out + 2 * abi.PanePlacement.SIZE + abi.PanePlacement.rect + abi.Rect.w], 540
    jne .fail2
    cmp dword [panes_out + 2 * abi.PanePlacement.SIZE + abi.PanePlacement.rect + abi.Rect.h], 324
    jne .fail2

    // Compute dividers: expect 2 dividers
    lea rdi, [state]
    lea rsi, [content_rect]
    lea rdx, [divs_out]
    mov ecx, abi.MAX_LEAVES_TAB
    call layout.layout_compute_dividers
    cmp eax, 2
    jne .fail2

    // Div 0: vertical (539, 36, 1, 648)
    cmp dword [divs_out + 0 * abi.Rect.SIZE + abi.Rect.x], 539
    jne .fail2
    cmp dword [divs_out + 0 * abi.Rect.SIZE + abi.Rect.y], abi.TABBAR_H
    jne .fail2
    cmp dword [divs_out + 0 * abi.Rect.SIZE + abi.Rect.w], 1
    jne .fail2
    cmp dword [divs_out + 0 * abi.Rect.SIZE + abi.Rect.h], 648
    jne .fail2

    // Div 1: horizontal (540, 359, 540, 1)
    cmp dword [divs_out + 1 * abi.Rect.SIZE + abi.Rect.x], 540
    jne .fail2
    cmp dword [divs_out + 1 * abi.Rect.SIZE + abi.Rect.y], abi.TABBAR_H + 323
    jne .fail2
    cmp dword [divs_out + 1 * abi.Rect.SIZE + abi.Rect.w], 540
    jne .fail2
    cmp dword [divs_out + 1 * abi.Rect.SIZE + abi.Rect.h], 1
    jne .fail2

    // ========================================================================
    // 3. Directional Focus across 3-Pane Split Layout
    // ========================================================================
    // Currently active = 12 (bottom-right)
    lea rdi, [state]
    mov esi, abi.DIR_UP
    lea rdx, [content_rect]
    call layout.layout_focus_dir
    cmp eax, 11
    jne .fail3

    // From 11 (top-right) -> DIR_LEFT -> 10 (left)
    lea rdi, [state]
    mov esi, abi.DIR_LEFT
    lea rdx, [content_rect]
    call layout.layout_focus_dir
    cmp eax, 10
    jne .fail3

    // From 10 (left) -> DIR_RIGHT -> 12 (closest center in right half-plane)
    lea rdi, [state]
    mov esi, abi.DIR_RIGHT
    lea rdx, [content_rect]
    call layout.layout_focus_dir
    cmp eax, 12
    jne .fail3

    // From 12 -> DIR_UP -> 11 -> DIR_DOWN -> 12
    lea rdi, [state]
    mov esi, abi.DIR_UP
    lea rdx, [content_rect]
    call layout.layout_focus_dir
    cmp eax, 11
    jne .fail3

    lea rdi, [state]
    mov esi, abi.DIR_DOWN
    lea rdx, [content_rect]
    call layout.layout_focus_dir
    cmp eax, 12
    jne .fail3

    // ========================================================================
    // 4. Resize Active Split Ancestors & Clamping
    // ========================================================================
    lea rdi, [state]
    mov esi, abi.DIR_DOWN
    mov edx, 100
    call layout.layout_resize_active

    lea rdi, [state]
    lea rsi, [content_rect]
    lea rdx, [panes_out]
    mov ecx, abi.MAX_LEAVES_TAB
    call layout.layout_compute_panes
    cmp eax, 3
    jne .fail4
    // top_h = 647 * 600 / 1000 = 388; bot_y = 36 + 388 + 1 = 425; bot_h = 259
    cmp dword [panes_out + 1 * abi.PanePlacement.SIZE + abi.PanePlacement.rect + abi.Rect.h], 388
    jne .fail4
    cmp dword [panes_out + 2 * abi.PanePlacement.SIZE + abi.PanePlacement.rect + abi.Rect.y], abi.TABBAR_H + 389
    jne .fail4
    cmp dword [panes_out + 2 * abi.PanePlacement.SIZE + abi.PanePlacement.rect + abi.Rect.h], 259
    jne .fail4

    // Resize left by 500 -> clamps to RATIO_MIN (150): left_w = 1079 * 150 / 1000 = 161
    lea rdi, [state]
    mov esi, abi.DIR_LEFT
    mov edx, 500
    call layout.layout_resize_active

    lea rdi, [state]
    lea rsi, [content_rect]
    lea rdx, [panes_out]
    mov ecx, abi.MAX_LEAVES_TAB
    call layout.layout_compute_panes
    cmp dword [panes_out + 0 * abi.PanePlacement.SIZE + abi.PanePlacement.rect + abi.Rect.w], 161
    jne .fail4

    // ========================================================================
    // 5. Zoom Toggle & Unzoom
    // ========================================================================
    lea rdi, [state]
    call layout.layout_toggle_zoom

    lea rdi, [state]
    lea rsi, [content_rect]
    lea rdx, [panes_out]
    mov ecx, abi.MAX_LEAVES_TAB
    call layout.layout_compute_panes
    cmp eax, 1
    jne .fail5
    cmp dword [panes_out + abi.PanePlacement.pane_id], 12
    jne .fail5
    cmp dword [panes_out + abi.PanePlacement.is_active], 1
    jne .fail5
    cmp dword [panes_out + abi.PanePlacement.rect + abi.Rect.w], 1080
    jne .fail5
    cmp dword [panes_out + abi.PanePlacement.rect + abi.Rect.h], 648
    jne .fail5

    // 0 dividers when zoomed
    lea rdi, [state]
    lea rsi, [content_rect]
    lea rdx, [divs_out]
    mov ecx, abi.MAX_LEAVES_TAB
    call layout.layout_compute_dividers
    test eax, eax
    jnz .fail5

    // Unzoom
    lea rdi, [state]
    call layout.layout_toggle_zoom

    lea rdi, [state]
    lea rsi, [content_rect]
    lea rdx, [panes_out]
    mov ecx, abi.MAX_LEAVES_TAB
    call layout.layout_compute_panes
    cmp eax, 3
    jne .fail5

    lea rdi, [state]
    lea rsi, [content_rect]
    lea rdx, [divs_out]
    mov ecx, abi.MAX_LEAVES_TAB
    call layout.layout_compute_dividers
    cmp eax, 2
    jne .fail5

    // ========================================================================
    // 6. Close Middle Leaf -> Sibling Promotes, Zero Leaked Slots
    // ========================================================================
    // Set active to 11, close 11 -> sibling 12 promotes, active becomes 12
    lea rdi, [state]
    mov esi, 11
    call layout.layout_set_active_pane
    test eax, eax
    jnz .fail6

    lea rdi, [state]
    mov esi, 11
    call layout.layout_close_pane
    cmp eax, 3
    jne .fail6

    lea rdi, [state]
    call layout.layout_active_pane
    cmp eax, 12
    jne .fail6

    // Verify 2 panes and 1 divider
    lea rdi, [state]
    lea rsi, [content_rect]
    lea rdx, [panes_out]
    mov ecx, abi.MAX_LEAVES_TAB
    call layout.layout_compute_panes
    cmp eax, 2
    jne .fail6

    lea rdi, [state]
    lea rsi, [content_rect]
    lea rdx, [divs_out]
    mov ecx, abi.MAX_LEAVES_TAB
    call layout.layout_compute_dividers
    cmp eax, 1
    jne .fail6

    // Verify exact non-free node count in tab 0 == 3 (zero leaked slots!)
    xor ecx, ecx
    xor edx, edx
    lea rbx, [state + layout.LayoutState.tabs + layout.TabState.nodes]
.cnt_nodes:
    cmp ecx, abi.MAX_NODES_PER_TAB
    jae .chk_nodes
    mov eax, ecx
    shl eax, 4
    cmp byte [rbx + rax + layout.SplitNode.used], layout.NODE_FREE
    je .cnt_next
    add edx, 1
.cnt_next:
    add ecx, 1
    jmp .cnt_nodes
.chk_nodes:
    cmp edx, 3
    jne .fail6

    // Close pane 12 -> only pane 10 remains in tab 0, leaf_count == 1
    lea rdi, [state]
    mov esi, 12
    call layout.layout_close_pane
    cmp eax, 3
    jne .fail6

    lea rdi, [state]
    call layout.layout_active_pane
    cmp eax, 10
    jne .fail6

    // Also test closing a leaf whose sibling is a SPLIT subtree:
    // Split right (10 | 13), then split right pane down (10 | (13 / 14)),
    // focus 10, close 10 -> split (13 / 14) promotes to root and active descends to 13!
    lea rdi, [state]
    mov esi, abi.SPLIT_LEFT_RIGHT
    mov edx, 13
    call layout.layout_split_active
    test eax, eax
    jnz .fail6

    lea rdi, [state]
    mov esi, abi.SPLIT_TOP_BOTTOM
    mov edx, 14
    call layout.layout_split_active
    test eax, eax
    jnz .fail6

    lea rdi, [state]
    mov esi, 10
    call layout.layout_set_active_pane
    test eax, eax
    jnz .fail6

    lea rdi, [state]
    mov esi, 10
    call layout.layout_close_pane
    cmp eax, 3
    jne .fail6

    lea rdi, [state]
    call layout.layout_active_pane
    cmp eax, 13
    jne .fail6

    // Clean up 13 and 14, leaving a single pane 10-equivalent (14) so section 7 removes tab 0
    lea rdi, [state]
    mov esi, 13
    call layout.layout_close_pane
    cmp eax, 3
    jne .fail6

    lea rdi, [state]
    call layout.layout_active_pane
    cmp eax, 14
    jne .fail6

    // Zoom on single-leaf tab stays 0
    lea rdi, [state]
    call layout.layout_toggle_zoom
    cmp dword [state + layout.LayoutState.tabs + layout.TabState.zoomed], 0
    jne .fail6

    // ========================================================================
    // 7. Close Last Leaf of Tab -> Tab Removed & Remaining Tabs Shift Cleanly
    // ========================================================================
    lea rdi, [state]
    mov esi, 14
    call layout.layout_close_pane
    cmp eax, 2
    jne .fail7

    cmp dword [state + layout.LayoutState.tab_count], 2
    jne .fail7
    cmp dword [state + layout.LayoutState.active_tab], 0
    jne .fail7

    // Tab 0 is now former tab 1 (pane 20, title "editor")
    lea rdi, [state]
    call layout.layout_active_pane
    cmp eax, 20
    jne .fail7

    lea rdi, [state]
    xor esi, esi
    call layout.layout_tab_title
    mov rdi, rax
    lea rsi, [str_editor]
    call linux.cstr_eq
    cmp rax, 1
    jne .fail7

    // Closing nonexistent pane returns -1
    lea rdi, [state]
    mov esi, 999
    call layout.layout_close_pane
    cmp eax, -1
    jne .fail7

    // ========================================================================
    // 8. Unified CSD Header Bar Layout & Hit Testing (Tahoe, Classic, Minimal)
    // ========================================================================
    // Split tab 0 right -> left=20, right=21
    lea rdi, [state]
    mov esi, abi.SPLIT_LEFT_RIGHT
    mov edx, 21
    call layout.layout_split_active
    test eax, eax
    jnz .fail8

    // Test layout_set_style clamping (out-of-range -> STYLE_TAHOE)
    lea rdi, [state]
    mov esi, 99
    call layout.layout_set_style
    cmp dword [state + layout.LayoutState.ui_style], abi.STYLE_TAHOE
    jne .fail8

    // --- 8a. STYLE_TAHOE (0) with 2 tabs ---
    // Narrow window guard: win_w <= TRAFFIC_LIGHT_W + 6 + 44 (128) -> returns 0
    lea rdi, [state]
    mov esi, abi.TRAFFIC_LIGHT_W + 6 + 44
    lea rdx, [tabs_out]
    mov ecx, abi.MAX_TABS
    call layout.layout_compute_tabs
    test eax, eax
    jnz .fail8

    // Narrow clamp: win_w = 160 (avail = 32 < 2*40 = 80) -> clamped avail = 80, tab_w = (80-4)/2 = 38
    lea rdi, [state]
    mov esi, 160
    lea rdx, [tabs_out]
    mov ecx, abi.MAX_TABS
    call layout.layout_compute_tabs
    cmp eax, 2
    jne .fail8
    cmp dword [tabs_out + 0 * abi.TabPlacement.SIZE + abi.TabPlacement.rect + abi.Rect.w], 38
    jne .fail8

    // Full-width Tahoe 2-tab at win_w = 1080: spans [84..1036), avail = 952, tab_w = (952-4)/2 = 474
    lea rdi, [state]
    mov esi, 1080
    lea rdx, [tabs_out]
    mov ecx, abi.MAX_TABS
    call layout.layout_compute_tabs
    cmp eax, 2
    jne .fail8

    // Tahoe Tab 0: x=84, y=6, w=474, h=28, active=1
    cmp dword [tabs_out + 0 * abi.TabPlacement.SIZE + abi.TabPlacement.tab_idx], 0
    jne .fail8
    cmp dword [tabs_out + 0 * abi.TabPlacement.SIZE + abi.TabPlacement.is_active], 1
    jne .fail8
    cmp dword [tabs_out + 0 * abi.TabPlacement.SIZE + abi.TabPlacement.rect + abi.Rect.x], 84
    jne .fail8
    cmp dword [tabs_out + 0 * abi.TabPlacement.SIZE + abi.TabPlacement.rect + abi.Rect.y], 6
    jne .fail8
    cmp dword [tabs_out + 0 * abi.TabPlacement.SIZE + abi.TabPlacement.rect + abi.Rect.w], 474
    jne .fail8
    cmp dword [tabs_out + 0 * abi.TabPlacement.SIZE + abi.TabPlacement.rect + abi.Rect.h], 28
    jne .fail8

    // Tahoe Tab 1: x=562 (84 + 474 + 4), y=6, w=474, h=28, active=0 (right edge = 1036 = 1080 - 44)
    cmp dword [tabs_out + 1 * abi.TabPlacement.SIZE + abi.TabPlacement.tab_idx], 1
    jne .fail8
    cmp dword [tabs_out + 1 * abi.TabPlacement.SIZE + abi.TabPlacement.is_active], 0
    jne .fail8
    cmp dword [tabs_out + 1 * abi.TabPlacement.SIZE + abi.TabPlacement.rect + abi.Rect.x], 562
    jne .fail8
    cmp dword [tabs_out + 1 * abi.TabPlacement.SIZE + abi.TabPlacement.rect + abi.Rect.y], 6
    jne .fail8
    cmp dword [tabs_out + 1 * abi.TabPlacement.SIZE + abi.TabPlacement.rect + abi.Rect.w], 474
    jne .fail8
    cmp dword [tabs_out + 1 * abi.TabPlacement.SIZE + abi.TabPlacement.rect + abi.Rect.h], 28
    jne .fail8

    // Tahoe '+' button: trailing right edge { x = 1080 - 38 = 1042, y = 6, w = 28, h = 28 }
    lea rdi, [state]
    mov esi, 1080
    lea rdx, [btn_rect]
    call layout.layout_new_tab_btn_rect
    cmp dword [btn_rect + abi.Rect.x], 1042
    jne .fail8
    cmp dword [btn_rect + abi.Rect.y], 6
    jne .fail8
    cmp dword [btn_rect + abi.Rect.w], 28
    jne .fail8
    cmp dword [btn_rect + abi.Rect.h], 28
    jne .fail8

    // Updated traffic lights (centered at x=22, 42, 62, y=20; py in [12, 28])
    lea rdi, [state]
    mov esi, 22
    mov edx, 20
    lea rcx, [content_rect]
    lea r8, [hit_id]
    call layout.layout_hit_test
    cmp eax, abi.HIT_WIN_CLOSE
    jne .fail8

    lea rdi, [state]
    mov esi, 42
    mov edx, 20
    lea rcx, [content_rect]
    lea r8, [hit_id]
    call layout.layout_hit_test
    cmp eax, abi.HIT_WIN_MIN
    jne .fail8

    lea rdi, [state]
    mov esi, 62
    mov edx, 20
    lea rcx, [content_rect]
    lea r8, [hit_id]
    call layout.layout_hit_test
    cmp eax, abi.HIT_WIN_MAX
    jne .fail8

    // Gap between traffic lights (px=32, py=20) -> HIT_TITLE_DRAG
    lea rdi, [state]
    mov esi, 32
    mov edx, 20
    lea rcx, [content_rect]
    lea r8, [hit_id]
    call layout.layout_hit_test
    cmp eax, abi.HIT_TITLE_DRAG
    jne .fail8

    // Tahoe hit tests: tab 0 body (200, 20), tab 0 close (550, 20), tab 1 body (700, 20), '+' (1050, 20)
    lea rdi, [state]
    mov esi, 200
    mov edx, 20
    lea rcx, [content_rect]
    lea r8, [hit_id]
    call layout.layout_hit_test
    cmp eax, abi.HIT_TAB_ITEM
    jne .fail8
    cmp dword [hit_id], 0
    jne .fail8

    lea rdi, [state]
    mov esi, 550
    mov edx, 20
    lea rcx, [content_rect]
    lea r8, [hit_id]
    call layout.layout_hit_test
    cmp eax, abi.HIT_TAB_CLOSE
    jne .fail8
    cmp dword [hit_id], 0
    jne .fail8

    lea rdi, [state]
    mov esi, 700
    mov edx, 20
    lea rcx, [content_rect]
    lea r8, [hit_id]
    call layout.layout_hit_test
    cmp eax, abi.HIT_TAB_ITEM
    jne .fail8
    cmp dword [hit_id], 1
    jne .fail8

    lea rdi, [state]
    mov esi, 1050
    mov edx, 20
    lea rcx, [content_rect]
    lea r8, [hit_id]
    call layout.layout_hit_test
    cmp eax, abi.HIT_TAB_NEW
    jne .fail8

    // --- 8b. STYLE_CLASSIC (1) with 2 tabs ---
    lea rdi, [state]
    mov esi, abi.STYLE_CLASSIC
    call layout.layout_set_style
    cmp dword [state + layout.LayoutState.ui_style], abi.STYLE_CLASSIC
    jne .fail8

    // Narrow guard: win_w <= TRAFFIC_LIGHT_W + 44 (122) -> returns 0
    lea rdi, [state]
    mov esi, abi.TRAFFIC_LIGHT_W + 44
    lea rdx, [tabs_out]
    mov ecx, abi.MAX_TABS
    call layout.layout_compute_tabs
    test eax, eax
    jnz .fail8

    // Classic 2-tab at win_w = 1080: x=78, y=8, w=220, h=32, gap=0
    lea rdi, [state]
    mov esi, 1080
    lea rdx, [tabs_out]
    mov ecx, abi.MAX_TABS
    call layout.layout_compute_tabs
    cmp eax, 2
    jne .fail8

    cmp dword [tabs_out + 0 * abi.TabPlacement.SIZE + abi.TabPlacement.tab_idx], 0
    jne .fail8
    cmp dword [tabs_out + 0 * abi.TabPlacement.SIZE + abi.TabPlacement.is_active], 1
    jne .fail8
    cmp dword [tabs_out + 0 * abi.TabPlacement.SIZE + abi.TabPlacement.rect + abi.Rect.x], abi.TRAFFIC_LIGHT_W
    jne .fail8
    cmp dword [tabs_out + 0 * abi.TabPlacement.SIZE + abi.TabPlacement.rect + abi.Rect.y], 8
    jne .fail8
    cmp dword [tabs_out + 0 * abi.TabPlacement.SIZE + abi.TabPlacement.rect + abi.Rect.w], 220
    jne .fail8
    cmp dword [tabs_out + 0 * abi.TabPlacement.SIZE + abi.TabPlacement.rect + abi.Rect.h], 32
    jne .fail8

    cmp dword [tabs_out + 1 * abi.TabPlacement.SIZE + abi.TabPlacement.tab_idx], 1
    jne .fail8
    cmp dword [tabs_out + 1 * abi.TabPlacement.SIZE + abi.TabPlacement.is_active], 0
    jne .fail8
    cmp dword [tabs_out + 1 * abi.TabPlacement.SIZE + abi.TabPlacement.rect + abi.Rect.x], 298
    jne .fail8
    cmp dword [tabs_out + 1 * abi.TabPlacement.SIZE + abi.TabPlacement.rect + abi.Rect.y], 8
    jne .fail8
    cmp dword [tabs_out + 1 * abi.TabPlacement.SIZE + abi.TabPlacement.rect + abi.Rect.w], 220
    jne .fail8
    cmp dword [tabs_out + 1 * abi.TabPlacement.SIZE + abi.TabPlacement.rect + abi.Rect.h], 32
    jne .fail8

    // Classic '+' button: x = 78 + 2*220 + 6 = 524, y = 9, w = 26, h = 26
    lea rdi, [state]
    mov esi, 1080
    lea rdx, [btn_rect]
    call layout.layout_new_tab_btn_rect
    cmp dword [btn_rect + abi.Rect.x], 524
    jne .fail8
    cmp dword [btn_rect + abi.Rect.y], 9
    jne .fail8
    cmp dword [btn_rect + abi.Rect.w], 26
    jne .fail8
    cmp dword [btn_rect + abi.Rect.h], 26
    jne .fail8

    // Classic hit tests: tab 0 body (120, 39), tab 0 close (288, 20), tab 1 (350, 20), '+' (530, 20), drag (700, 20)
    lea rdi, [state]
    mov esi, 120
    mov edx, 39
    lea rcx, [content_rect]
    lea r8, [hit_id]
    call layout.layout_hit_test
    cmp eax, abi.HIT_TAB_ITEM
    jne .fail8
    cmp dword [hit_id], 0
    jne .fail8

    lea rdi, [state]
    mov esi, 288
    mov edx, 20
    lea rcx, [content_rect]
    lea r8, [hit_id]
    call layout.layout_hit_test
    cmp eax, abi.HIT_TAB_CLOSE
    jne .fail8
    cmp dword [hit_id], 0
    jne .fail8

    lea rdi, [state]
    mov esi, 350
    mov edx, 20
    lea rcx, [content_rect]
    lea r8, [hit_id]
    call layout.layout_hit_test
    cmp eax, abi.HIT_TAB_ITEM
    jne .fail8
    cmp dword [hit_id], 1
    jne .fail8

    lea rdi, [state]
    mov esi, 530
    mov edx, 20
    lea rcx, [content_rect]
    lea r8, [hit_id]
    call layout.layout_hit_test
    cmp eax, abi.HIT_TAB_NEW
    jne .fail8

    lea rdi, [state]
    mov esi, 700
    mov edx, 20
    lea rcx, [content_rect]
    lea r8, [hit_id]
    call layout.layout_hit_test
    cmp eax, abi.HIT_TITLE_DRAG
    jne .fail8

    // --- 8c. STYLE_MINIMAL (2) with 2 tabs ---
    lea rdi, [state]
    mov esi, abi.STYLE_MINIMAL
    call layout.layout_set_style
    cmp dword [state + layout.LayoutState.ui_style], abi.STYLE_MINIMAL
    jne .fail8

    // Minimal 2-tab at win_w = 1080: x0=82, y=6, w=190, h=34, gap=4
    lea rdi, [state]
    mov esi, 1080
    lea rdx, [tabs_out]
    mov ecx, abi.MAX_TABS
    call layout.layout_compute_tabs
    cmp eax, 2
    jne .fail8

    cmp dword [tabs_out + 0 * abi.TabPlacement.SIZE + abi.TabPlacement.rect + abi.Rect.x], 82
    jne .fail8
    cmp dword [tabs_out + 0 * abi.TabPlacement.SIZE + abi.TabPlacement.rect + abi.Rect.y], 6
    jne .fail8
    cmp dword [tabs_out + 0 * abi.TabPlacement.SIZE + abi.TabPlacement.rect + abi.Rect.w], 190
    jne .fail8
    cmp dword [tabs_out + 0 * abi.TabPlacement.SIZE + abi.TabPlacement.rect + abi.Rect.h], 34
    jne .fail8

    cmp dword [tabs_out + 1 * abi.TabPlacement.SIZE + abi.TabPlacement.rect + abi.Rect.x], 276
    jne .fail8
    cmp dword [tabs_out + 1 * abi.TabPlacement.SIZE + abi.TabPlacement.rect + abi.Rect.y], 6
    jne .fail8
    cmp dword [tabs_out + 1 * abi.TabPlacement.SIZE + abi.TabPlacement.rect + abi.Rect.w], 190
    jne .fail8
    cmp dword [tabs_out + 1 * abi.TabPlacement.SIZE + abi.TabPlacement.rect + abi.Rect.h], 34
    jne .fail8

    // Minimal '+' button: last_tab_right = 276 + 190 = 466, x = 472, y = 7, w = 26, h = 26
    lea rdi, [state]
    mov esi, 1080
    lea rdx, [btn_rect]
    call layout.layout_new_tab_btn_rect
    cmp dword [btn_rect + abi.Rect.x], 472
    jne .fail8
    cmp dword [btn_rect + abi.Rect.y], 7
    jne .fail8
    cmp dword [btn_rect + abi.Rect.w], 26
    jne .fail8
    cmp dword [btn_rect + abi.Rect.h], 26
    jne .fail8

    // Minimal hit tests: gap between tabs (274, 20) -> HIT_TITLE_DRAG, '+' (480, 20) -> HIT_TAB_NEW
    lea rdi, [state]
    mov esi, 274
    mov edx, 20
    lea rcx, [content_rect]
    lea r8, [hit_id]
    call layout.layout_hit_test
    cmp eax, abi.HIT_TITLE_DRAG
    jne .fail8

    lea rdi, [state]
    mov esi, 480
    mov edx, 20
    lea rcx, [content_rect]
    lea r8, [hit_id]
    call layout.layout_hit_test
    cmp eax, abi.HIT_TAB_NEW
    jne .fail8

    // --- 8d. Pane hit tests (left pane 20, right pane 21, divider gap) ---
    lea rdi, [state]
    mov esi, 100
    mov edx, 100
    lea rcx, [content_rect]
    lea r8, [hit_id]
    call layout.layout_hit_test
    cmp eax, abi.HIT_PANE
    jne .fail8
    cmp dword [hit_id], 20
    jne .fail8

    lea rdi, [state]
    mov esi, 800
    mov edx, 100
    lea rcx, [content_rect]
    lea r8, [hit_id]
    call layout.layout_hit_test
    cmp eax, abi.HIT_PANE
    jne .fail8
    cmp dword [hit_id], 21
    jne .fail8

    lea rdi, [state]
    mov esi, 539
    mov edx, 100
    lea rcx, [content_rect]
    lea r8, [hit_id]
    call layout.layout_hit_test
    cmp eax, abi.HIT_NONE
    jne .fail8

    // --- 8e. STYLE_TAHOE (0) single-tab progressive disclosure ---
    // Close tab 1 (pane 30) so tab_count == 1
    lea rdi, [state]
    mov esi, 30
    call layout.layout_close_pane
    cmp eax, 1
    jne .fail8

    lea rdi, [state]
    mov esi, abi.STYLE_TAHOE
    call layout.layout_set_style

    // Tahoe 1-tab returns 0 tabs!
    lea rdi, [state]
    mov esi, 1080
    lea rdx, [tabs_out]
    mov ecx, abi.MAX_TABS
    call layout.layout_compute_tabs
    test eax, eax
    jnz .fail8

    // Tahoe 1-tab '+' still sits at trailing right edge {1042, 6, 28, 28}
    lea rdi, [state]
    mov esi, 1080
    lea rdx, [btn_rect]
    call layout.layout_new_tab_btn_rect
    cmp dword [btn_rect + abi.Rect.x], 1042
    jne .fail8
    cmp dword [btn_rect + abi.Rect.y], 6
    jne .fail8
    cmp dword [btn_rect + abi.Rect.w], 28
    jne .fail8
    cmp dword [btn_rect + abi.Rect.h], 28
    jne .fail8

    // Center header on 1-tab Tahoe is draggable title area, trailing '+' is HIT_TAB_NEW
    lea rdi, [state]
    mov esi, 500
    mov edx, 20
    lea rcx, [content_rect]
    lea r8, [hit_id]
    call layout.layout_hit_test
    cmp eax, abi.HIT_TITLE_DRAG
    jne .fail8

    lea rdi, [state]
    mov esi, 1050
    mov edx, 20
    lea rcx, [content_rect]
    lea r8, [hit_id]
    call layout.layout_hit_test
    cmp eax, abi.HIT_TAB_NEW
    jne .fail8

    // ========================================================================
    // 9. Outer Resize Edge Detection (layout_hit_resize_edge)
    // ========================================================================
    // Top-left corner (0, 0) -> EDGE_TOP_LEFT
    xor edi, edi
    xor esi, esi
    mov edx, 1080
    mov ecx, 680
    mov r8d, abi.WIN_STATE_CSD
    call layout.layout_hit_resize_edge
    cmp eax, abi.EDGE_TOP_LEFT
    jne .fail9

    // Bottom-right corner (1079, 679) -> EDGE_BOTTOM_RIGHT
    mov edi, 1079
    mov esi, 679
    mov edx, 1080
    mov ecx, 680
    mov r8d, abi.WIN_STATE_CSD
    call layout.layout_hit_resize_edge
    cmp eax, abi.EDGE_BOTTOM_RIGHT
    jne .fail9

    // Left edge (2, 300) -> EDGE_LEFT
    mov edi, 2
    mov esi, 300
    mov edx, 1080
    mov ecx, 680
    mov r8d, abi.WIN_STATE_CSD
    call layout.layout_hit_resize_edge
    cmp eax, abi.EDGE_LEFT
    jne .fail9

    // Right edge (1076, 300) -> EDGE_RIGHT
    mov edi, 1076
    mov esi, 300
    mov edx, 1080
    mov ecx, 680
    mov r8d, abi.WIN_STATE_CSD
    call layout.layout_hit_resize_edge
    cmp eax, abi.EDGE_RIGHT
    jne .fail9

    // Top edge (500, 2) -> EDGE_TOP
    mov edi, 500
    mov esi, 2
    mov edx, 1080
    mov ecx, 680
    mov r8d, abi.WIN_STATE_CSD
    call layout.layout_hit_resize_edge
    cmp eax, abi.EDGE_TOP
    jne .fail9

    // Bottom edge (500, 676) -> EDGE_BOTTOM
    mov edi, 500
    mov esi, 676
    mov edx, 1080
    mov ecx, 680
    mov r8d, abi.WIN_STATE_CSD
    call layout.layout_hit_resize_edge
    cmp eax, abi.EDGE_BOTTOM
    jne .fail9

    // Interior (500, 300) -> EDGE_NONE
    mov edi, 500
    mov esi, 300
    mov edx, 1080
    mov ecx, 680
    mov r8d, abi.WIN_STATE_CSD
    call layout.layout_hit_resize_edge
    cmp eax, abi.EDGE_NONE
    jne .fail9

    // Just inside border (6, 6) -> EDGE_NONE
    mov edi, abi.RESIZE_BORDER
    mov esi, abi.RESIZE_BORDER
    mov edx, 1080
    mov ecx, 680
    mov r8d, abi.WIN_STATE_CSD
    call layout.layout_hit_resize_edge
    cmp eax, abi.EDGE_NONE
    jne .fail9

    // Disabled when WIN_STATE_TILED -> EDGE_NONE
    xor edi, edi
    xor esi, esi
    mov edx, 1080
    mov ecx, 680
    mov r8d, abi.WIN_STATE_CSD | abi.WIN_STATE_TILED
    call layout.layout_hit_resize_edge
    cmp eax, abi.EDGE_NONE
    jne .fail9

    // Disabled when WIN_STATE_MAXIMIZED -> EDGE_NONE
    xor edi, edi
    xor esi, esi
    mov edx, 1080
    mov ecx, 680
    mov r8d, abi.WIN_STATE_CSD | abi.WIN_STATE_MAXIMIZED
    call layout.layout_hit_resize_edge
    cmp eax, abi.EDGE_NONE
    jne .fail9

    // Disabled when WIN_STATE_FULLSCREEN -> EDGE_NONE
    xor edi, edi
    xor esi, esi
    mov edx, 1080
    mov ecx, 680
    mov r8d, abi.WIN_STATE_CSD | abi.WIN_STATE_FULLSCREEN
    call layout.layout_hit_resize_edge
    cmp eax, abi.EDGE_NONE
    jne .fail9

    // Disabled when !WIN_STATE_CSD -> EDGE_NONE
    xor edi, edi
    xor esi, esi
    mov edx, 1080
    mov ecx, 680
    xor r8d, r8d
    call layout.layout_hit_resize_edge
    cmp eax, abi.EDGE_NONE
    jne .fail9

    // Out-of-bounds (-1, 0) -> EDGE_NONE
    mov edi, -1
    xor esi, esi
    mov edx, 1080
    mov ecx, 680
    mov r8d, abi.WIN_STATE_CSD
    call layout.layout_hit_resize_edge
    cmp eax, abi.EDGE_NONE
    jne .fail9

    // All tests passed!
    mov edi, abi.STDOUT
    lea rsi, [msg_pass]
    mov rdx, msg_pass_end - msg_pass
    call linux.sys_write_all
    xor edi, edi
    call linux.sys_exit_group

.fail1:
    mov ebx, 1
    jmp .fail_exit
.fail2:
    mov ebx, 2
    jmp .fail_exit
.fail3:
    mov ebx, 3
    jmp .fail_exit
.fail4:
    mov ebx, 4
    jmp .fail_exit
.fail5:
    mov ebx, 5
    jmp .fail_exit
.fail6:
    mov ebx, 6
    jmp .fail_exit
.fail7:
    mov ebx, 7
    jmp .fail_exit
.fail8:
    mov ebx, 8
    jmp .fail_exit
.fail9:
    mov ebx, 9
.fail_exit:
    mov edi, abi.STDERR
    lea rsi, [msg_fail]
    mov rdx, msg_fail_end - msg_fail
    call linux.sys_write_all
    mov edi, ebx
    call linux.sys_exit_group

emit linux.text
emit layout.text

align 16
str_rotom:    byte "rotom", 0
str_editor:   byte "editor", 0
msg_pass:     byte "PASS test_layout (tabs + splits + dividers + focus + resize + zoom + close + hit_test)\n"
msg_pass_end:
msg_fail:     byte "FAIL test_layout\n"
msg_fail_end:

align 0x1000
text_end:

region bss, address=text_end
state:        reserve layout.LayoutState, align=16
content_rect: reserve abi.Rect, align=16
btn_rect:     reserve abi.Rect, align=16
panes_out:    reserve abi.PanePlacement[abi.MAX_LEAVES_TAB], align=16
divs_out:     reserve abi.Rect[abi.MAX_LEAVES_TAB], align=16
tabs_out:     reserve abi.TabPlacement[abi.MAX_TABS], align=16
hit_id:       reserve u32, align=4
bss_end:      reserve u8[0], align=16
end
