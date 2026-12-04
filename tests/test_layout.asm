// tests/test_layout.asm — Unit Tests for src/layout.asm (Dual-Arch Portable)
if_arch x86
    bits 64
end
org 0x400000

import "abi.asm" as abi
import "linux.asm" as linux
import "layout.asm" as layout

ehdr:
    emit abi.elf64_wx_header(entry=_start, base=ehdr, rx_size=text_end - ehdr, rw_off=text_end - ehdr, rw_vaddr=text_end, rw_filesz=0, rw_memsz=bss_end - text_end)

contract _start
    inputs    none
    outputs   none
    clobbers  abi.ret0, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, abi.lr, abi.syscall_clobbers, flags
    stack_max 1536
    noreturn
end

align 16
_start:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4
        let res @ abi.ret0, t0 @ abi.t0, t1 @ abi.t1
        let p_state @ abi.s0, p_crect @ abi.s1, p_panes @ abi.s2
        let p_divs @ abi.s3, p_tabs @ abi.s4, p_btn @ abi.s5

        addr.near @p_state, state
        addr.near @p_crect, content_rect
        addr.near @p_panes, panes_out
        addr.near @p_divs, divs_out
        addr.near @p_tabs, tabs_out
        addr.near @p_btn, btn_rect

        // ====================================================================
        // 1. Init, Add Tabs, Navigation & Titles
        // ====================================================================
        a0 = p_state
        invoke layout.layout_init

        t0:32 = mem32[p_state + layout.LayoutState.tab_count]
        if t0:32 ~= 0 then
            goto .fail1
        end

        a0 = p_state
        invoke layout.layout_active_pane
        t0:32 = -1
        if res:32 ~= t0:32 then
            goto .fail1
        end

        a0 = p_state
        a1:32 = 0
        invoke layout.layout_tab_title
        if res ~= 0 then
            goto .fail1
        end

        // Add 3 tabs with pane_ids 10, 20, 30
        a0 = p_state
        a1:32 = 10
        invoke layout.layout_add_tab
        if res:32 ~= 0 then
            goto .fail1
        end

        a0 = p_state
        a1:32 = 20
        invoke layout.layout_add_tab
        if res:32 ~= 1 then
            goto .fail1
        end

        a0 = p_state
        a1:32 = 30
        invoke layout.layout_add_tab
        if res:32 ~= 2 then
            goto .fail1
        end

        t0:32 = mem32[p_state + layout.LayoutState.tab_count]
        if t0:32 ~= 3 then
            goto .fail1
        end
        t0:32 = mem32[p_state + layout.LayoutState.active_tab]
        if t0:32 ~= 2 then
            goto .fail1
        end

        a0 = p_state
        invoke layout.layout_active_pane
        if res:32 ~= 30 then
            goto .fail1
        end

        // Default title is "rotom"
        a0 = p_state
        a1:32 = 0
        invoke layout.layout_tab_title
        a0 := res
        addr.near @a1, str_rotom
        invoke linux.cstr_eq
        if res ~= 1 then
            goto .fail1
        end

        // Set tab 1 title to "editor"
        a0 = p_state
        a1:32 = 1
        addr.near @a2, str_editor
        a3:32 = 6
        invoke layout.layout_set_tab_title

        a0 = p_state
        a1:32 = 1
        invoke layout.layout_tab_title
        a0 := res
        addr.near @a1, str_editor
        invoke linux.cstr_eq
        if res ~= 1 then
            goto .fail1
        end

        // Next/prev tab wrapping: currently 2 -> next -> 0 -> prev -> 2 -> prev -> 1
        a0 = p_state
        invoke layout.layout_next_tab
        t0:32 = mem32[p_state + layout.LayoutState.active_tab]
        if t0:32 ~= 0 then
            goto .fail1
        end

        a0 = p_state
        invoke layout.layout_prev_tab
        t0:32 = mem32[p_state + layout.LayoutState.active_tab]
        if t0:32 ~= 2 then
            goto .fail1
        end

        a0 = p_state
        invoke layout.layout_prev_tab
        t0:32 = mem32[p_state + layout.LayoutState.active_tab]
        if t0:32 ~= 1 then
            goto .fail1
        end

        // Set active tab valid & invalid
        a0 = p_state
        a1:32 = 99
        invoke layout.layout_set_active_tab
        t0:32 = -1
        if res:32 ~= t0:32 then
            goto .fail1
        end

        a0 = p_state
        a1:32 = 0
        invoke layout.layout_set_active_tab
        if res:32 ~= 0 then
            goto .fail1
        end

        a0 = p_state
        invoke layout.layout_active_pane
        if res:32 ~= 10 then
            goto .fail1
        end

        // Set active pane across tabs
        a0 = p_state
        a1:32 = 20
        invoke layout.layout_set_active_pane
        if res:32 ~= 0 then
            goto .fail1
        end
        t0:32 = mem32[p_state + layout.LayoutState.active_tab]
        if t0:32 ~= 1 then
            goto .fail1
        end

        a0 = p_state
        a1:32 = 999
        invoke layout.layout_set_active_pane
        t0:32 = -1
        if res:32 ~= t0:32 then
            goto .fail1
        end

        // Switch back to tab 0 (pane 10)
        a0 = p_state
        a1:32 = 10
        invoke layout.layout_set_active_pane
        if res:32 ~= 0 then
            goto .fail1
        end

        // ====================================================================
        // 2. Split Right + Split Down, Verify Exact Geometry & Dividers (1080x648)
        // ====================================================================
        t0:32 = 0
        mem32[p_crect + abi.Rect.x] = t0:32
        t0:32 = abi.TABBAR_H
        mem32[p_crect + abi.Rect.y] = t0:32
        t0:32 = 1080
        mem32[p_crect + abi.Rect.w] = t0:32
        t0:32 = 648
        mem32[p_crect + abi.Rect.h] = t0:32

        // Split right -> left=10, right=11 (active=11)
        a0 = p_state
        a1:32 = abi.SPLIT_LEFT_RIGHT
        a2:32 = 11
        invoke layout.layout_split_active
        if res:32 ~= 0 then
            goto .fail2
        end

        a0 = p_state
        invoke layout.layout_active_pane
        if res:32 ~= 11 then
            goto .fail2
        end

        // Split down on right pane -> top=11, bottom=12 (active=12)
        a0 = p_state
        a1:32 = abi.SPLIT_TOP_BOTTOM
        a2:32 = 12
        invoke layout.layout_split_active
        if res:32 ~= 0 then
            goto .fail2
        end

        a0 = p_state
        invoke layout.layout_active_pane
        if res:32 ~= 12 then
            goto .fail2
        end

        // Compute panes: expect 3 panes
        a0 = p_state
        a1 = p_crect
        a2 = p_panes
        a3:32 = abi.MAX_LEAVES_TAB
        invoke layout.layout_compute_panes
        if res:32 ~= 3 then
            goto .fail2
        end

        // Pane 0: id=10, active=0, rect=(0, TABBAR_H, 539, 648)
        t0:32 = mem32[p_panes + 0 * abi.PanePlacement.SIZE + abi.PanePlacement.pane_id]
        if t0:32 ~= 10 then
            goto .fail2
        end
        t0:32 = mem32[p_panes + 0 * abi.PanePlacement.SIZE + abi.PanePlacement.is_active]
        if t0:32 ~= 0 then
            goto .fail2
        end
        t0:32 = mem32[p_panes + 0 * abi.PanePlacement.SIZE + abi.PanePlacement.rect + abi.Rect.x]
        if t0:32 ~= 0 then
            goto .fail2
        end
        t0:32 = mem32[p_panes + 0 * abi.PanePlacement.SIZE + abi.PanePlacement.rect + abi.Rect.y]
        if t0:32 ~= abi.TABBAR_H then
            goto .fail2
        end
        t0:32 = mem32[p_panes + 0 * abi.PanePlacement.SIZE + abi.PanePlacement.rect + abi.Rect.w]
        if t0:32 ~= 539 then
            goto .fail2
        end
        t0:32 = mem32[p_panes + 0 * abi.PanePlacement.SIZE + abi.PanePlacement.rect + abi.Rect.h]
        if t0:32 ~= 648 then
            goto .fail2
        end

        // Pane 1: id=11, active=0, rect=(540, TABBAR_H, 540, 323)
        t0:32 = mem32[p_panes + 1 * abi.PanePlacement.SIZE + abi.PanePlacement.pane_id]
        if t0:32 ~= 11 then
            goto .fail2
        end
        t0:32 = mem32[p_panes + 1 * abi.PanePlacement.SIZE + abi.PanePlacement.is_active]
        if t0:32 ~= 0 then
            goto .fail2
        end
        t0:32 = mem32[p_panes + 1 * abi.PanePlacement.SIZE + abi.PanePlacement.rect + abi.Rect.x]
        if t0:32 ~= 540 then
            goto .fail2
        end
        t0:32 = mem32[p_panes + 1 * abi.PanePlacement.SIZE + abi.PanePlacement.rect + abi.Rect.y]
        if t0:32 ~= abi.TABBAR_H then
            goto .fail2
        end
        t0:32 = mem32[p_panes + 1 * abi.PanePlacement.SIZE + abi.PanePlacement.rect + abi.Rect.w]
        if t0:32 ~= 540 then
            goto .fail2
        end
        t0:32 = mem32[p_panes + 1 * abi.PanePlacement.SIZE + abi.PanePlacement.rect + abi.Rect.h]
        if t0:32 ~= 323 then
            goto .fail2
        end

        // Pane 2: id=12, active=1, rect=(540, TABBAR_H + 324, 540, 324)
        t0:32 = mem32[p_panes + 2 * abi.PanePlacement.SIZE + abi.PanePlacement.pane_id]
        if t0:32 ~= 12 then
            goto .fail2
        end
        t0:32 = mem32[p_panes + 2 * abi.PanePlacement.SIZE + abi.PanePlacement.is_active]
        if t0:32 ~= 1 then
            goto .fail2
        end
        t0:32 = mem32[p_panes + 2 * abi.PanePlacement.SIZE + abi.PanePlacement.rect + abi.Rect.x]
        if t0:32 ~= 540 then
            goto .fail2
        end
        t0:32 = mem32[p_panes + 2 * abi.PanePlacement.SIZE + abi.PanePlacement.rect + abi.Rect.y]
        if t0:32 ~= abi.TABBAR_H + 324 then
            goto .fail2
        end
        t0:32 = mem32[p_panes + 2 * abi.PanePlacement.SIZE + abi.PanePlacement.rect + abi.Rect.w]
        if t0:32 ~= 540 then
            goto .fail2
        end
        t0:32 = mem32[p_panes + 2 * abi.PanePlacement.SIZE + abi.PanePlacement.rect + abi.Rect.h]
        if t0:32 ~= 324 then
            goto .fail2
        end

        // Compute dividers: expect 2 dividers
        a0 = p_state
        a1 = p_crect
        a2 = p_divs
        a3:32 = abi.MAX_LEAVES_TAB
        invoke layout.layout_compute_dividers
        if res:32 ~= 2 then
            goto .fail2
        end

        // Div 0: vertical (539, TABBAR_H, 1, 648)
        t0:32 = mem32[p_divs + 0 * abi.Rect.SIZE + abi.Rect.x]
        if t0:32 ~= 539 then
            goto .fail2
        end
        t0:32 = mem32[p_divs + 0 * abi.Rect.SIZE + abi.Rect.y]
        if t0:32 ~= abi.TABBAR_H then
            goto .fail2
        end
        t0:32 = mem32[p_divs + 0 * abi.Rect.SIZE + abi.Rect.w]
        if t0:32 ~= 1 then
            goto .fail2
        end
        t0:32 = mem32[p_divs + 0 * abi.Rect.SIZE + abi.Rect.h]
        if t0:32 ~= 648 then
            goto .fail2
        end

        // Div 1: horizontal (540, TABBAR_H + 323, 540, 1)
        t0:32 = mem32[p_divs + 1 * abi.Rect.SIZE + abi.Rect.x]
        if t0:32 ~= 540 then
            goto .fail2
        end
        t0:32 = mem32[p_divs + 1 * abi.Rect.SIZE + abi.Rect.y]
        if t0:32 ~= abi.TABBAR_H + 323 then
            goto .fail2
        end
        t0:32 = mem32[p_divs + 1 * abi.Rect.SIZE + abi.Rect.w]
        if t0:32 ~= 540 then
            goto .fail2
        end
        t0:32 = mem32[p_divs + 1 * abi.Rect.SIZE + abi.Rect.h]
        if t0:32 ~= 1 then
            goto .fail2
        end

        // ====================================================================
        // 3. Directional Focus across 3-Pane Split Layout
        // ====================================================================
        // Currently active = 12 (bottom-right)
        a0 = p_state
        a1:32 = abi.DIR_UP
        a2 = p_crect
        invoke layout.layout_focus_dir
        if res:32 ~= 11 then
            goto .fail3
        end

        // From 11 (top-right) -> DIR_LEFT -> 10 (left)
        a0 = p_state
        a1:32 = abi.DIR_LEFT
        a2 = p_crect
        invoke layout.layout_focus_dir
        if res:32 ~= 10 then
            goto .fail3
        end

        // From 10 (left) -> DIR_RIGHT -> 12
        a0 = p_state
        a1:32 = abi.DIR_RIGHT
        a2 = p_crect
        invoke layout.layout_focus_dir
        if res:32 ~= 12 then
            goto .fail3
        end

        // From 12 -> DIR_UP -> 11 -> DIR_DOWN -> 12
        a0 = p_state
        a1:32 = abi.DIR_UP
        a2 = p_crect
        invoke layout.layout_focus_dir
        if res:32 ~= 11 then
            goto .fail3
        end

        a0 = p_state
        a1:32 = abi.DIR_DOWN
        a2 = p_crect
        invoke layout.layout_focus_dir
        if res:32 ~= 12 then
            goto .fail3
        end

        // ====================================================================
        // 4. Resize Active Split Ancestors & Clamping
        // ====================================================================
        a0 = p_state
        a1:32 = abi.DIR_DOWN
        a2:32 = 100
        invoke layout.layout_resize_active

        a0 = p_state
        a1 = p_crect
        a2 = p_panes
        a3:32 = abi.MAX_LEAVES_TAB
        invoke layout.layout_compute_panes
        if res:32 ~= 3 then
            goto .fail4
        end
        // top_h = 647 * 600 / 1000 = 388; bot_y = TABBAR_H + 389; bot_h = 259
        t0:32 = mem32[p_panes + 1 * abi.PanePlacement.SIZE + abi.PanePlacement.rect + abi.Rect.h]
        if t0:32 ~= 388 then
            goto .fail4
        end
        t0:32 = mem32[p_panes + 2 * abi.PanePlacement.SIZE + abi.PanePlacement.rect + abi.Rect.y]
        if t0:32 ~= abi.TABBAR_H + 389 then
            goto .fail4
        end
        t0:32 = mem32[p_panes + 2 * abi.PanePlacement.SIZE + abi.PanePlacement.rect + abi.Rect.h]
        if t0:32 ~= 259 then
            goto .fail4
        end

        // Resize left by 500 -> clamps to RATIO_MIN (150): left_w = 1079 * 150 / 1000 = 161
        a0 = p_state
        a1:32 = abi.DIR_LEFT
        a2:32 = 500
        invoke layout.layout_resize_active

        a0 = p_state
        a1 = p_crect
        a2 = p_panes
        a3:32 = abi.MAX_LEAVES_TAB
        invoke layout.layout_compute_panes
        t0:32 = mem32[p_panes + 0 * abi.PanePlacement.SIZE + abi.PanePlacement.rect + abi.Rect.w]
        if t0:32 ~= 161 then
            goto .fail4
        end

        // ====================================================================
        // 5. Zoom Toggle & Unzoom
        // ====================================================================
        a0 = p_state
        invoke layout.layout_toggle_zoom

        a0 = p_state
        a1 = p_crect
        a2 = p_panes
        a3:32 = abi.MAX_LEAVES_TAB
        invoke layout.layout_compute_panes
        if res:32 ~= 1 then
            goto .fail5
        end
        t0:32 = mem32[p_panes + abi.PanePlacement.pane_id]
        if t0:32 ~= 12 then
            goto .fail5
        end
        t0:32 = mem32[p_panes + abi.PanePlacement.is_active]
        if t0:32 ~= 1 then
            goto .fail5
        end
        t0:32 = mem32[p_panes + abi.PanePlacement.rect + abi.Rect.w]
        if t0:32 ~= 1080 then
            goto .fail5
        end
        t0:32 = mem32[p_panes + abi.PanePlacement.rect + abi.Rect.h]
        if t0:32 ~= 648 then
            goto .fail5
        end

        // 0 dividers when zoomed
        a0 = p_state
        a1 = p_crect
        a2 = p_divs
        a3:32 = abi.MAX_LEAVES_TAB
        invoke layout.layout_compute_dividers
        if res:32 ~= 0 then
            goto .fail5
        end

        // Unzoom
        a0 = p_state
        invoke layout.layout_toggle_zoom

        a0 = p_state
        a1 = p_crect
        a2 = p_panes
        a3:32 = abi.MAX_LEAVES_TAB
        invoke layout.layout_compute_panes
        if res:32 ~= 3 then
            goto .fail5
        end

        a0 = p_state
        a1 = p_crect
        a2 = p_divs
        a3:32 = abi.MAX_LEAVES_TAB
        invoke layout.layout_compute_dividers
        if res:32 ~= 2 then
            goto .fail5
        end

        // ====================================================================
        // 6. Close Middle Leaf -> Sibling Promotes, Zero Leaked Slots
        // ====================================================================
        a0 = p_state
        a1:32 = 11
        invoke layout.layout_set_active_pane
        if res:32 ~= 0 then
            goto .fail6
        end

        a0 = p_state
        a1:32 = 11
        invoke layout.layout_close_pane
        if res:32 ~= 3 then
            goto .fail6
        end

        a0 = p_state
        invoke layout.layout_active_pane
        if res:32 ~= 12 then
            goto .fail6
        end

        // Verify 2 panes and 1 divider
        a0 = p_state
        a1 = p_crect
        a2 = p_panes
        a3:32 = abi.MAX_LEAVES_TAB
        invoke layout.layout_compute_panes
        if res:32 ~= 2 then
            goto .fail6
        end

        a0 = p_state
        a1 = p_crect
        a2 = p_divs
        a3:32 = abi.MAX_LEAVES_TAB
        invoke layout.layout_compute_dividers
        if res:32 ~= 1 then
            goto .fail6
        end

        // Verify exact non-free node count in tab 0 == 3 (zero leaked slots!)
        a2 = p_state
        a2 += layout.LayoutState.tabs + layout.TabState.nodes
        a0:32 = 0
        a1:32 = 0
        while a0:32 <u abi.MAX_NODES_PER_TAB do
            t0 = a0
            t0 <<= 4
            t0 += a2
            t1:32 = mem8[t0 + layout.SplitNode.used]
            if t1:32 ~= layout.NODE_FREE then
                a1:32 += 1
            end
            a0:32 += 1
        end
        if a1:32 ~= 3 then
            goto .fail6
        end

        // Close pane 12 -> only pane 10 remains in tab 0, leaf_count == 1
        a0 = p_state
        a1:32 = 12
        invoke layout.layout_close_pane
        if res:32 ~= 3 then
            goto .fail6
        end

        a0 = p_state
        invoke layout.layout_active_pane
        if res:32 ~= 10 then
            goto .fail6
        end

        // Test closing a leaf whose sibling is a SPLIT subtree:
        // Split right (10 | 13), split right pane down (10 | (13 / 14)),
        // focus 10, close 10 -> split (13 / 14) promotes to root and active descends to 13!
        a0 = p_state
        a1:32 = abi.SPLIT_LEFT_RIGHT
        a2:32 = 13
        invoke layout.layout_split_active
        if res:32 ~= 0 then
            goto .fail6
        end

        a0 = p_state
        a1:32 = abi.SPLIT_TOP_BOTTOM
        a2:32 = 14
        invoke layout.layout_split_active
        if res:32 ~= 0 then
            goto .fail6
        end

        a0 = p_state
        a1:32 = 10
        invoke layout.layout_set_active_pane
        if res:32 ~= 0 then
            goto .fail6
        end

        a0 = p_state
        a1:32 = 10
        invoke layout.layout_close_pane
        if res:32 ~= 3 then
            goto .fail6
        end

        a0 = p_state
        invoke layout.layout_active_pane
        if res:32 ~= 13 then
            goto .fail6
        end

        // Clean up 13, leaving single pane 14 in tab 0
        a0 = p_state
        a1:32 = 13
        invoke layout.layout_close_pane
        if res:32 ~= 3 then
            goto .fail6
        end

        a0 = p_state
        invoke layout.layout_active_pane
        if res:32 ~= 14 then
            goto .fail6
        end

        // Zoom on single-leaf tab stays 0
        a0 = p_state
        invoke layout.layout_toggle_zoom
        t0:32 = mem32[p_state + layout.LayoutState.tabs + layout.TabState.zoomed]
        if t0:32 ~= 0 then
            goto .fail6
        end

        // ====================================================================
        // 7. Close Last Leaf of Tab -> Tab Removed & Remaining Tabs Shift Cleanly
        // ====================================================================
        a0 = p_state
        a1:32 = 14
        invoke layout.layout_close_pane
        if res:32 ~= 2 then
            goto .fail7
        end

        t0:32 = mem32[p_state + layout.LayoutState.tab_count]
        if t0:32 ~= 2 then
            goto .fail7
        end
        t0:32 = mem32[p_state + layout.LayoutState.active_tab]
        if t0:32 ~= 0 then
            goto .fail7
        end

        // Tab 0 is now former tab 1 (pane 20, title "editor")
        a0 = p_state
        invoke layout.layout_active_pane
        if res:32 ~= 20 then
            goto .fail7
        end

        a0 = p_state
        a1:32 = 0
        invoke layout.layout_tab_title
        a0 := res
        addr.near @a1, str_editor
        invoke linux.cstr_eq
        if res ~= 1 then
            goto .fail7
        end

        // Closing nonexistent pane returns -1
        a0 = p_state
        a1:32 = 999
        invoke layout.layout_close_pane
        t0:32 = -1
        if res:32 ~= t0:32 then
            goto .fail7
        end

        // ====================================================================
        // 8. Unified CSD Header Bar Layout & Hit Testing (Tahoe, Classic, Minimal)
        // ====================================================================
        // Split tab 0 right -> left=20, right=21
        a0 = p_state
        a1:32 = abi.SPLIT_LEFT_RIGHT
        a2:32 = 21
        invoke layout.layout_split_active
        if res:32 ~= 0 then
            goto .fail8
        end

        // Test layout_set_style clamping (out-of-range -> STYLE_TAHOE)
        a0 = p_state
        a1:32 = 99
        invoke layout.layout_set_style
        t0:32 = mem32[p_state + layout.LayoutState.ui_style]
        if t0:32 ~= abi.STYLE_TAHOE then
            goto .fail8
        end

        // --- 8a. STYLE_TAHOE (0) with 2 tabs ---
        // Narrow window guard: win_w <= TRAFFIC_LIGHT_W + 6 + 44 (128) -> returns 0
        a0 = p_state
        a1:32 = abi.TRAFFIC_LIGHT_W + 6 + 44
        a2 = p_tabs
        a3:32 = abi.MAX_TABS
        invoke layout.layout_compute_tabs
        if res:32 ~= 0 then
            goto .fail8
        end

        // Narrow clamp: win_w = 160 -> tab_w = 38
        a0 = p_state
        a1:32 = 160
        a2 = p_tabs
        a3:32 = abi.MAX_TABS
        invoke layout.layout_compute_tabs
        if res:32 ~= 2 then
            goto .fail8
        end
        t0:32 = mem32[p_tabs + 0 * abi.TabPlacement.SIZE + abi.TabPlacement.rect + abi.Rect.w]
        if t0:32 ~= 38 then
            goto .fail8
        end

        // Full-width Tahoe 2-tab at win_w = 1080: tab_w = 474
        a0 = p_state
        a1:32 = 1080
        a2 = p_tabs
        a3:32 = abi.MAX_TABS
        invoke layout.layout_compute_tabs
        if res:32 ~= 2 then
            goto .fail8
        end

        // Tahoe Tab 0: x=84, y=6, w=474, h=28, active=1
        t0:32 = mem32[p_tabs + 0 * abi.TabPlacement.SIZE + abi.TabPlacement.tab_idx]
        if t0:32 ~= 0 then
            goto .fail8
        end
        t0:32 = mem32[p_tabs + 0 * abi.TabPlacement.SIZE + abi.TabPlacement.is_active]
        if t0:32 ~= 1 then
            goto .fail8
        end
        t0:32 = mem32[p_tabs + 0 * abi.TabPlacement.SIZE + abi.TabPlacement.rect + abi.Rect.x]
        if t0:32 ~= 84 then
            goto .fail8
        end
        t0:32 = mem32[p_tabs + 0 * abi.TabPlacement.SIZE + abi.TabPlacement.rect + abi.Rect.y]
        if t0:32 ~= 6 then
            goto .fail8
        end
        t0:32 = mem32[p_tabs + 0 * abi.TabPlacement.SIZE + abi.TabPlacement.rect + abi.Rect.w]
        if t0:32 ~= 474 then
            goto .fail8
        end
        t0:32 = mem32[p_tabs + 0 * abi.TabPlacement.SIZE + abi.TabPlacement.rect + abi.Rect.h]
        if t0:32 ~= 28 then
            goto .fail8
        end

        // Tahoe Tab 1: x=562, y=6, w=474, h=28, active=0
        t0:32 = mem32[p_tabs + 1 * abi.TabPlacement.SIZE + abi.TabPlacement.tab_idx]
        if t0:32 ~= 1 then
            goto .fail8
        end
        t0:32 = mem32[p_tabs + 1 * abi.TabPlacement.SIZE + abi.TabPlacement.is_active]
        if t0:32 ~= 0 then
            goto .fail8
        end
        t0:32 = mem32[p_tabs + 1 * abi.TabPlacement.SIZE + abi.TabPlacement.rect + abi.Rect.x]
        if t0:32 ~= 562 then
            goto .fail8
        end
        t0:32 = mem32[p_tabs + 1 * abi.TabPlacement.SIZE + abi.TabPlacement.rect + abi.Rect.y]
        if t0:32 ~= 6 then
            goto .fail8
        end
        t0:32 = mem32[p_tabs + 1 * abi.TabPlacement.SIZE + abi.TabPlacement.rect + abi.Rect.w]
        if t0:32 ~= 474 then
            goto .fail8
        end
        t0:32 = mem32[p_tabs + 1 * abi.TabPlacement.SIZE + abi.TabPlacement.rect + abi.Rect.h]
        if t0:32 ~= 28 then
            goto .fail8
        end

        // Tahoe '+' button: {1042, 6, 28, 28}
        a0 = p_state
        a1:32 = 1080
        a2 = p_btn
        invoke layout.layout_new_tab_btn_rect
        t0:32 = mem32[p_btn + abi.Rect.x]
        if t0:32 ~= 1042 then
            goto .fail8
        end
        t0:32 = mem32[p_btn + abi.Rect.y]
        if t0:32 ~= 6 then
            goto .fail8
        end
        t0:32 = mem32[p_btn + abi.Rect.w]
        if t0:32 ~= 28 then
            goto .fail8
        end
        t0:32 = mem32[p_btn + abi.Rect.h]
        if t0:32 ~= 28 then
            goto .fail8
        end

        // Traffic lights (x=22, 42, 62, y=20)
        a0 = p_state
        a1:32 = 22
        a2:32 = 20
        a3 = p_crect
        addr.near @a4, hit_id
        invoke layout.layout_hit_test
        if res:32 ~= abi.HIT_WIN_CLOSE then
            goto .fail8
        end

        a0 = p_state
        a1:32 = 42
        a2:32 = 20
        a3 = p_crect
        addr.near @a4, hit_id
        invoke layout.layout_hit_test
        if res:32 ~= abi.HIT_WIN_MIN then
            goto .fail8
        end

        a0 = p_state
        a1:32 = 62
        a2:32 = 20
        a3 = p_crect
        addr.near @a4, hit_id
        invoke layout.layout_hit_test
        if res:32 ~= abi.HIT_WIN_MAX then
            goto .fail8
        end

        // Gap between traffic lights (32, 20) -> HIT_TITLE_DRAG
        a0 = p_state
        a1:32 = 32
        a2:32 = 20
        a3 = p_crect
        addr.near @a4, hit_id
        invoke layout.layout_hit_test
        if res:32 ~= abi.HIT_TITLE_DRAG then
            goto .fail8
        end

        // Tahoe hit tests: tab 0 body (200, 20), tab 0 close (550, 20), tab 1 body (700, 20), '+' (1050, 20)
        a0 = p_state
        a1:32 = 200
        a2:32 = 20
        a3 = p_crect
        addr.near @a4, hit_id
        invoke layout.layout_hit_test
        if res:32 ~= abi.HIT_TAB_ITEM then
            goto .fail8
        end
        addr.near @t1, hit_id
        t0:32 = mem32[t1]
        if t0:32 ~= 0 then
            goto .fail8
        end

        a0 = p_state
        a1:32 = 550
        a2:32 = 20
        a3 = p_crect
        addr.near @a4, hit_id
        invoke layout.layout_hit_test
        if res:32 ~= abi.HIT_TAB_CLOSE then
            goto .fail8
        end
        addr.near @t1, hit_id
        t0:32 = mem32[t1]
        if t0:32 ~= 0 then
            goto .fail8
        end

        a0 = p_state
        a1:32 = 700
        a2:32 = 20
        a3 = p_crect
        addr.near @a4, hit_id
        invoke layout.layout_hit_test
        if res:32 ~= abi.HIT_TAB_ITEM then
            goto .fail8
        end
        addr.near @t1, hit_id
        t0:32 = mem32[t1]
        if t0:32 ~= 1 then
            goto .fail8
        end

        a0 = p_state
        a1:32 = 1050
        a2:32 = 20
        a3 = p_crect
        addr.near @a4, hit_id
        invoke layout.layout_hit_test
        if res:32 ~= abi.HIT_TAB_NEW then
            goto .fail8
        end

        // --- 8b. STYLE_CLASSIC (1) with 2 tabs ---
        a0 = p_state
        a1:32 = abi.STYLE_CLASSIC
        invoke layout.layout_set_style
        t0:32 = mem32[p_state + layout.LayoutState.ui_style]
        if t0:32 ~= abi.STYLE_CLASSIC then
            goto .fail8
        end

        // Narrow guard: win_w <= TRAFFIC_LIGHT_W + 44 (122) -> 0
        a0 = p_state
        a1:32 = abi.TRAFFIC_LIGHT_W + 44
        a2 = p_tabs
        a3:32 = abi.MAX_TABS
        invoke layout.layout_compute_tabs
        if res:32 ~= 0 then
            goto .fail8
        end

        // Classic 2-tab at win_w = 1080: x=78, y=8, w=220, h=32, gap=0
        a0 = p_state
        a1:32 = 1080
        a2 = p_tabs
        a3:32 = abi.MAX_TABS
        invoke layout.layout_compute_tabs
        if res:32 ~= 2 then
            goto .fail8
        end

        t0:32 = mem32[p_tabs + 0 * abi.TabPlacement.SIZE + abi.TabPlacement.tab_idx]
        if t0:32 ~= 0 then
            goto .fail8
        end
        t0:32 = mem32[p_tabs + 0 * abi.TabPlacement.SIZE + abi.TabPlacement.is_active]
        if t0:32 ~= 1 then
            goto .fail8
        end
        t0:32 = mem32[p_tabs + 0 * abi.TabPlacement.SIZE + abi.TabPlacement.rect + abi.Rect.x]
        if t0:32 ~= abi.TRAFFIC_LIGHT_W then
            goto .fail8
        end
        t0:32 = mem32[p_tabs + 0 * abi.TabPlacement.SIZE + abi.TabPlacement.rect + abi.Rect.y]
        if t0:32 ~= 8 then
            goto .fail8
        end
        t0:32 = mem32[p_tabs + 0 * abi.TabPlacement.SIZE + abi.TabPlacement.rect + abi.Rect.w]
        if t0:32 ~= 220 then
            goto .fail8
        end
        t0:32 = mem32[p_tabs + 0 * abi.TabPlacement.SIZE + abi.TabPlacement.rect + abi.Rect.h]
        if t0:32 ~= 32 then
            goto .fail8
        end

        t0:32 = mem32[p_tabs + 1 * abi.TabPlacement.SIZE + abi.TabPlacement.tab_idx]
        if t0:32 ~= 1 then
            goto .fail8
        end
        t0:32 = mem32[p_tabs + 1 * abi.TabPlacement.SIZE + abi.TabPlacement.is_active]
        if t0:32 ~= 0 then
            goto .fail8
        end
        t0:32 = mem32[p_tabs + 1 * abi.TabPlacement.SIZE + abi.TabPlacement.rect + abi.Rect.x]
        if t0:32 ~= 298 then
            goto .fail8
        end
        t0:32 = mem32[p_tabs + 1 * abi.TabPlacement.SIZE + abi.TabPlacement.rect + abi.Rect.y]
        if t0:32 ~= 8 then
            goto .fail8
        end
        t0:32 = mem32[p_tabs + 1 * abi.TabPlacement.SIZE + abi.TabPlacement.rect + abi.Rect.w]
        if t0:32 ~= 220 then
            goto .fail8
        end
        t0:32 = mem32[p_tabs + 1 * abi.TabPlacement.SIZE + abi.TabPlacement.rect + abi.Rect.h]
        if t0:32 ~= 32 then
            goto .fail8
        end

        // Classic '+' button: {524, 9, 26, 26}
        a0 = p_state
        a1:32 = 1080
        a2 = p_btn
        invoke layout.layout_new_tab_btn_rect
        t0:32 = mem32[p_btn + abi.Rect.x]
        if t0:32 ~= 524 then
            goto .fail8
        end
        t0:32 = mem32[p_btn + abi.Rect.y]
        if t0:32 ~= 9 then
            goto .fail8
        end
        t0:32 = mem32[p_btn + abi.Rect.w]
        if t0:32 ~= 26 then
            goto .fail8
        end
        t0:32 = mem32[p_btn + abi.Rect.h]
        if t0:32 ~= 26 then
            goto .fail8
        end

        // Classic hit tests
        a0 = p_state
        a1:32 = 120
        a2:32 = 39
        a3 = p_crect
        addr.near @a4, hit_id
        invoke layout.layout_hit_test
        if res:32 ~= abi.HIT_TAB_ITEM then
            goto .fail8
        end
        addr.near @t1, hit_id
        t0:32 = mem32[t1]
        if t0:32 ~= 0 then
            goto .fail8
        end

        a0 = p_state
        a1:32 = 288
        a2:32 = 20
        a3 = p_crect
        addr.near @a4, hit_id
        invoke layout.layout_hit_test
        if res:32 ~= abi.HIT_TAB_CLOSE then
            goto .fail8
        end
        addr.near @t1, hit_id
        t0:32 = mem32[t1]
        if t0:32 ~= 0 then
            goto .fail8
        end

        a0 = p_state
        a1:32 = 350
        a2:32 = 20
        a3 = p_crect
        addr.near @a4, hit_id
        invoke layout.layout_hit_test
        if res:32 ~= abi.HIT_TAB_ITEM then
            goto .fail8
        end
        addr.near @t1, hit_id
        t0:32 = mem32[t1]
        if t0:32 ~= 1 then
            goto .fail8
        end

        a0 = p_state
        a1:32 = 530
        a2:32 = 20
        a3 = p_crect
        addr.near @a4, hit_id
        invoke layout.layout_hit_test
        if res:32 ~= abi.HIT_TAB_NEW then
            goto .fail8
        end

        a0 = p_state
        a1:32 = 700
        a2:32 = 20
        a3 = p_crect
        addr.near @a4, hit_id
        invoke layout.layout_hit_test
        if res:32 ~= abi.HIT_TITLE_DRAG then
            goto .fail8
        end

        // --- 8c. STYLE_MINIMAL (2) with 2 tabs ---
        a0 = p_state
        a1:32 = abi.STYLE_MINIMAL
        invoke layout.layout_set_style
        t0:32 = mem32[p_state + layout.LayoutState.ui_style]
        if t0:32 ~= abi.STYLE_MINIMAL then
            goto .fail8
        end

        a0 = p_state
        a1:32 = 1080
        a2 = p_tabs
        a3:32 = abi.MAX_TABS
        invoke layout.layout_compute_tabs
        if res:32 ~= 2 then
            goto .fail8
        end

        t0:32 = mem32[p_tabs + 0 * abi.TabPlacement.SIZE + abi.TabPlacement.rect + abi.Rect.x]
        if t0:32 ~= 82 then
            goto .fail8
        end
        t0:32 = mem32[p_tabs + 0 * abi.TabPlacement.SIZE + abi.TabPlacement.rect + abi.Rect.y]
        if t0:32 ~= 6 then
            goto .fail8
        end
        t0:32 = mem32[p_tabs + 0 * abi.TabPlacement.SIZE + abi.TabPlacement.rect + abi.Rect.w]
        if t0:32 ~= 190 then
            goto .fail8
        end
        t0:32 = mem32[p_tabs + 0 * abi.TabPlacement.SIZE + abi.TabPlacement.rect + abi.Rect.h]
        if t0:32 ~= 34 then
            goto .fail8
        end

        t0:32 = mem32[p_tabs + 1 * abi.TabPlacement.SIZE + abi.TabPlacement.rect + abi.Rect.x]
        if t0:32 ~= 276 then
            goto .fail8
        end
        t0:32 = mem32[p_tabs + 1 * abi.TabPlacement.SIZE + abi.TabPlacement.rect + abi.Rect.y]
        if t0:32 ~= 6 then
            goto .fail8
        end
        t0:32 = mem32[p_tabs + 1 * abi.TabPlacement.SIZE + abi.TabPlacement.rect + abi.Rect.w]
        if t0:32 ~= 190 then
            goto .fail8
        end
        t0:32 = mem32[p_tabs + 1 * abi.TabPlacement.SIZE + abi.TabPlacement.rect + abi.Rect.h]
        if t0:32 ~= 34 then
            goto .fail8
        end

        // Minimal '+' button: {472, 7, 26, 26}
        a0 = p_state
        a1:32 = 1080
        a2 = p_btn
        invoke layout.layout_new_tab_btn_rect
        t0:32 = mem32[p_btn + abi.Rect.x]
        if t0:32 ~= 472 then
            goto .fail8
        end
        t0:32 = mem32[p_btn + abi.Rect.y]
        if t0:32 ~= 7 then
            goto .fail8
        end
        t0:32 = mem32[p_btn + abi.Rect.w]
        if t0:32 ~= 26 then
            goto .fail8
        end
        t0:32 = mem32[p_btn + abi.Rect.h]
        if t0:32 ~= 26 then
            goto .fail8
        end

        // Minimal hit tests
        a0 = p_state
        a1:32 = 274
        a2:32 = 20
        a3 = p_crect
        addr.near @a4, hit_id
        invoke layout.layout_hit_test
        if res:32 ~= abi.HIT_TITLE_DRAG then
            goto .fail8
        end

        a0 = p_state
        a1:32 = 480
        a2:32 = 20
        a3 = p_crect
        addr.near @a4, hit_id
        invoke layout.layout_hit_test
        if res:32 ~= abi.HIT_TAB_NEW then
            goto .fail8
        end

        // --- 8d. Pane hit tests (left pane 20, right pane 21, divider gap) ---
        a0 = p_state
        a1:32 = 100
        a2:32 = 100
        a3 = p_crect
        addr.near @a4, hit_id
        invoke layout.layout_hit_test
        if res:32 ~= abi.HIT_PANE then
            goto .fail8
        end
        addr.near @t1, hit_id
        t0:32 = mem32[t1]
        if t0:32 ~= 20 then
            goto .fail8
        end

        a0 = p_state
        a1:32 = 800
        a2:32 = 100
        a3 = p_crect
        addr.near @a4, hit_id
        invoke layout.layout_hit_test
        if res:32 ~= abi.HIT_PANE then
            goto .fail8
        end
        addr.near @t1, hit_id
        t0:32 = mem32[t1]
        if t0:32 ~= 21 then
            goto .fail8
        end

        a0 = p_state
        a1:32 = 539
        a2:32 = 100
        a3 = p_crect
        addr.near @a4, hit_id
        invoke layout.layout_hit_test
        if res:32 ~= abi.HIT_NONE then
            goto .fail8
        end

        // --- 8e. STYLE_TAHOE (0) single-tab progressive disclosure ---
        a0 = p_state
        a1:32 = 30
        invoke layout.layout_close_pane
        if res:32 ~= 1 then
            goto .fail8
        end

        a0 = p_state
        a1:32 = abi.STYLE_TAHOE
        invoke layout.layout_set_style

        // Tahoe 1-tab returns 0 tabs!
        a0 = p_state
        a1:32 = 1080
        a2 = p_tabs
        a3:32 = abi.MAX_TABS
        invoke layout.layout_compute_tabs
        if res:32 ~= 0 then
            goto .fail8
        end

        // Tahoe 1-tab '+' still sits at trailing right edge {1042, 6, 28, 28}
        a0 = p_state
        a1:32 = 1080
        a2 = p_btn
        invoke layout.layout_new_tab_btn_rect
        t0:32 = mem32[p_btn + abi.Rect.x]
        if t0:32 ~= 1042 then
            goto .fail8
        end
        t0:32 = mem32[p_btn + abi.Rect.y]
        if t0:32 ~= 6 then
            goto .fail8
        end
        t0:32 = mem32[p_btn + abi.Rect.w]
        if t0:32 ~= 28 then
            goto .fail8
        end
        t0:32 = mem32[p_btn + abi.Rect.h]
        if t0:32 ~= 28 then
            goto .fail8
        end

        // Center header on 1-tab Tahoe is draggable title area, trailing '+' is HIT_TAB_NEW
        a0 = p_state
        a1:32 = 500
        a2:32 = 20
        a3 = p_crect
        addr.near @a4, hit_id
        invoke layout.layout_hit_test
        if res:32 ~= abi.HIT_TITLE_DRAG then
            goto .fail8
        end

        a0 = p_state
        a1:32 = 1050
        a2:32 = 20
        a3 = p_crect
        addr.near @a4, hit_id
        invoke layout.layout_hit_test
        if res:32 ~= abi.HIT_TAB_NEW then
            goto .fail8
        end

        // ====================================================================
        // 9. Outer Resize Edge Detection (layout_hit_resize_edge)
        // ====================================================================
        // Top-left corner (0, 0) -> EDGE_TOP_LEFT
        a0:32 = 0
        a1:32 = 0
        a2:32 = 1080
        a3:32 = 680
        a4:32 = abi.WIN_STATE_CSD
        invoke layout.layout_hit_resize_edge
        if res:32 ~= abi.EDGE_TOP_LEFT then
            goto .fail9
        end

        // Bottom-right corner (1079, 679) -> EDGE_BOTTOM_RIGHT
        a0:32 = 1079
        a1:32 = 679
        a2:32 = 1080
        a3:32 = 680
        a4:32 = abi.WIN_STATE_CSD
        invoke layout.layout_hit_resize_edge
        if res:32 ~= abi.EDGE_BOTTOM_RIGHT then
            goto .fail9
        end

        // Left edge (2, 300) -> EDGE_LEFT
        a0:32 = 2
        a1:32 = 300
        a2:32 = 1080
        a3:32 = 680
        a4:32 = abi.WIN_STATE_CSD
        invoke layout.layout_hit_resize_edge
        if res:32 ~= abi.EDGE_LEFT then
            goto .fail9
        end

        // Right edge (1076, 300) -> EDGE_RIGHT
        a0:32 = 1076
        a1:32 = 300
        a2:32 = 1080
        a3:32 = 680
        a4:32 = abi.WIN_STATE_CSD
        invoke layout.layout_hit_resize_edge
        if res:32 ~= abi.EDGE_RIGHT then
            goto .fail9
        end

        // Top edge (500, 2) -> EDGE_TOP
        a0:32 = 500
        a1:32 = 2
        a2:32 = 1080
        a3:32 = 680
        a4:32 = abi.WIN_STATE_CSD
        invoke layout.layout_hit_resize_edge
        if res:32 ~= abi.EDGE_TOP then
            goto .fail9
        end

        // Bottom edge (500, 676) -> EDGE_BOTTOM
        a0:32 = 500
        a1:32 = 676
        a2:32 = 1080
        a3:32 = 680
        a4:32 = abi.WIN_STATE_CSD
        invoke layout.layout_hit_resize_edge
        if res:32 ~= abi.EDGE_BOTTOM then
            goto .fail9
        end

        // Interior (500, 300) -> EDGE_NONE
        a0:32 = 500
        a1:32 = 300
        a2:32 = 1080
        a3:32 = 680
        a4:32 = abi.WIN_STATE_CSD
        invoke layout.layout_hit_resize_edge
        if res:32 ~= abi.EDGE_NONE then
            goto .fail9
        end

        // Just inside border (6, 6) -> EDGE_NONE
        a0:32 = abi.RESIZE_BORDER
        a1:32 = abi.RESIZE_BORDER
        a2:32 = 1080
        a3:32 = 680
        a4:32 = abi.WIN_STATE_CSD
        invoke layout.layout_hit_resize_edge
        if res:32 ~= abi.EDGE_NONE then
            goto .fail9
        end

        // Disabled when WIN_STATE_TILED -> EDGE_NONE
        a0:32 = 0
        a1:32 = 0
        a2:32 = 1080
        a3:32 = 680
        a4:32 = abi.WIN_STATE_CSD | abi.WIN_STATE_TILED
        invoke layout.layout_hit_resize_edge
        if res:32 ~= abi.EDGE_NONE then
            goto .fail9
        end

        // Disabled when WIN_STATE_MAXIMIZED -> EDGE_NONE
        a0:32 = 0
        a1:32 = 0
        a2:32 = 1080
        a3:32 = 680
        a4:32 = abi.WIN_STATE_CSD | abi.WIN_STATE_MAXIMIZED
        invoke layout.layout_hit_resize_edge
        if res:32 ~= abi.EDGE_NONE then
            goto .fail9
        end

        // Disabled when WIN_STATE_FULLSCREEN -> EDGE_NONE
        a0:32 = 0
        a1:32 = 0
        a2:32 = 1080
        a3:32 = 680
        a4:32 = abi.WIN_STATE_CSD | abi.WIN_STATE_FULLSCREEN
        invoke layout.layout_hit_resize_edge
        if res:32 ~= abi.EDGE_NONE then
            goto .fail9
        end

        // Disabled when !WIN_STATE_CSD -> EDGE_NONE
        a0:32 = 0
        a1:32 = 0
        a2:32 = 1080
        a3:32 = 680
        a4:32 = 0
        invoke layout.layout_hit_resize_edge
        if res:32 ~= abi.EDGE_NONE then
            goto .fail9
        end

        // Out-of-bounds (-1, 0) -> EDGE_NONE
        a0:32 = -1
        a1:32 = 0
        a2:32 = 1080
        a3:32 = 680
        a4:32 = abi.WIN_STATE_CSD
        invoke layout.layout_hit_resize_edge
        if res:32 ~= abi.EDGE_NONE then
            goto .fail9
        end

        // All tests passed!
        a0:32 = abi.STDOUT
        addr.near @a1, msg_pass
        addr.near @a2, msg_pass_end
        a2 -= a1
        invoke linux.sys_write_all
        a0:32 = 0
        invoke linux.sys_exit_group

    .fail1:
        p_state:32 = 1
        goto .fail_exit
    .fail2:
        p_state:32 = 2
        goto .fail_exit
    .fail3:
        p_state:32 = 3
        goto .fail_exit
    .fail4:
        p_state:32 = 4
        goto .fail_exit
    .fail5:
        p_state:32 = 5
        goto .fail_exit
    .fail6:
        p_state:32 = 6
        goto .fail_exit
    .fail7:
        p_state:32 = 7
        goto .fail_exit
    .fail8:
        p_state:32 = 8
        goto .fail_exit
    .fail9:
        p_state:32 = 9
    .fail_exit:
        a0:32 = abi.STDERR
        addr.near @a1, msg_fail
        addr.near @a2, msg_fail_end
        a2 -= a1
        invoke linux.sys_write_all
        a0:32 = p_state:32
        invoke linux.sys_exit_group
    end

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
