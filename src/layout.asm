// src/layout.asm — Pure Integer Multiplexer, Split Tree & Tab Bar Layout
// Dependencies: Layer 0 (abi.asm)
// Zero syscalls, zero PTY/screen pointers, zero recursion (bounded iterative stack).
// Dual-arch portable Kyogre assembly (sysv_x64 + aapcs64) with machine-checkable contracts.

if_arch x86
    bits 64
end

import "abi.asm" as abi

// ============================================================================
// Layout Constants
// ============================================================================

NODE_FREE      = 0
NODE_LEAF      = 1
NODE_SPLIT     = 2

RATIO_DEFAULT  = 500
RATIO_MIN      = 150
RATIO_MAX      = 850

TAB_RIGHT_W    = 44
TAB_CLOSE_W    = 22
TAB_NEW_W      = 26
TAB_NEW_H      = 26
TAB_NEW_GAP    = 6

TRAV_STACK_CAP = 32

// ============================================================================
// Caller-Owned Layout Structs
// ============================================================================

// Single node in a tab's binary split tree: 16 bytes
struct SplitNode
    used:    u8         // +0   0=free, 1=leaf, 2=split
    axis:    u8         // +1   SPLIT_NONE / SPLIT_LEFT_RIGHT / SPLIT_TOP_BOTTOM
    parent:  i8         // +2   parent node index, or -1 for root
    left:    i8         // +3   left/top child node index
    right:   i8         // +4   right/bottom child node index
    _pad0:   u8         // +5
    ratio:   u16        // +6   split ratio in permille 100..900, default 500
    pane_id: i32        // +8   integer pane_id for leaves, -1 for splits
    _pad1:   u32        // +12
end
assert SplitNode.SIZE == 16
assert SplitNode.used == 0
assert SplitNode.axis == 1
assert SplitNode.parent == 2
assert SplitNode.left == 3
assert SplitNode.right == 4
assert SplitNode.ratio == 6
assert SplitNode.pane_id == 8

// Per-tab split tree and title: 656 bytes (16-byte aligned)
struct TabState
    root_node:   i32                                // +0
    active_node: i32                                // +4
    zoomed:      u32                                // +8   1 if active leaf zoomed
    leaf_count:  u32                                // +12
    title_len:   u32                                // +16
    _pad0:       u32                                // +20
    nodes:       SplitNode[abi.MAX_NODES_PER_TAB]   // +24..519 (31 * 16 = 496)
    title:       u8[abi.TITLE_CAP]                  // +520..647 (128)
    _pad1:       u64                                // +648..655 (align to 656)
end
assert TabState.SIZE == 656
assert TabState.root_node == 0
assert TabState.active_node == 4
assert TabState.zoomed == 8
assert TabState.leaf_count == 12
assert TabState.title_len == 16
assert TabState.nodes == 24
assert TabState.title == 520

// Top-level multiplexer state: 8 + 16 * 656 + 8 = 10512 bytes
struct LayoutState
    tab_count:  u32                         // +0
    active_tab: u32                         // +4
    tabs:       TabState[abi.MAX_TABS]      // +8..10503
    ui_style:   u32                         // +10504  abi.STYLE_*
    ui_flags:   u32                         // +10508  abi.UI_FLAG_* / appearance overrides
end
assert LayoutState.SIZE == 10512
assert LayoutState.tab_count == 0
assert LayoutState.active_tab == 4
assert LayoutState.tabs == 8
assert LayoutState.ui_style == 10504
assert LayoutState.ui_flags == 10508

// Internal iterative traversal stack entry: 24 bytes
struct TravItem
    node_idx: i32       // +0
    _pad:     u32       // +4
    rect:     abi.Rect  // +8..23
end
assert TravItem.SIZE == 24
assert TravItem.node_idx == 0
assert TravItem.rect == 8

// ============================================================================
// Machine-Checkable Contracts
// ============================================================================

contract layout_init
    inputs    abi.arg0
    outputs   none
    clobbers  abi.arg0, abi.arg1, abi.arg2, flags
    stack_max 0
    stack_net 0
end

contract layout_set_style
    inputs    abi.arg0, abi.arg1
    outputs   none
    clobbers  abi.arg1, flags
    stack_max 0
    stack_net 0
end

contract layout_set_ui_flags
    inputs    abi.arg0, abi.arg1
    outputs   none
    clobbers  flags
    stack_max 0
    stack_net 0
end

contract _lay_dpi
    inputs    abi.arg0
    outputs   abi.ret0
    clobbers  flags
    stack_max 0
    stack_net 0
end

contract _lay_dp
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.t0, flags
    stack_max 0
    stack_net 0
end

contract layout_header_h
    inputs    abi.arg0
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.t0, flags
    stack_max 32
    stack_net 0
end

contract layout_add_tab
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, flags
    stack_max 0
    stack_net 0
end

contract layout_split_active
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 0
    stack_net 0
end

contract layout_close_pane
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 0
    stack_net 0
end

contract layout_active_pane
    inputs    abi.arg0
    outputs   abi.ret0
    clobbers  abi.arg1, abi.arg2, abi.arg3, flags
    stack_max 0
    stack_net 0
end

contract layout_set_active_pane
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 0
    stack_net 0
end

contract layout_set_active_tab
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.arg2, flags
    stack_max 0
    stack_net 0
end

contract layout_next_tab
    inputs    abi.arg0
    outputs   none
    clobbers  abi.arg1, abi.arg2, flags
    stack_max 0
    stack_net 0
end

contract layout_prev_tab
    inputs    abi.arg0
    outputs   none
    clobbers  abi.arg1, abi.arg2, flags
    stack_max 0
    stack_net 0
end

contract layout_toggle_zoom
    inputs    abi.arg0
    outputs   none
    clobbers  abi.arg1, abi.arg2, abi.arg3, flags
    stack_max 0
    stack_net 0
end

contract layout_set_tab_title
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3
    outputs   none
    clobbers  abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 0
    stack_net 0
end

contract layout_tab_title
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.arg2, abi.arg3, flags
    stack_max 0
    stack_net 0
end

contract layout_compute_panes
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 832
    stack_net 0
end

contract layout_compute_dividers
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 832
    stack_net 0
end

contract layout_focus_dir
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 1344
    stack_net 0
end

contract layout_resize_active
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   none
    clobbers  abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 0
    stack_net 0
end

contract layout_compute_tabs
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 160
    stack_net 0
end

contract layout_new_tab_btn_rect
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   none
    clobbers  abi.ret0, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 1024
    stack_net 0
end

contract layout_top_tool_rect
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3
    outputs   none
    clobbers  abi.ret0, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.t0, abi.t1, flags
    stack_max 128
    stack_net 0
end

contract layout_settings_btn_rect
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   none
    clobbers  abi.ret0, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.t0, abi.t1, flags
    stack_max 160
    stack_net 0
end

contract layout_hit_test
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 1536
    stack_net 0
end

contract layout_hit_resize_edge
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4
    outputs   abi.ret0
    clobbers  abi.arg2, abi.arg3, abi.arg5, abi.t0, flags
    stack_max 0
    stack_net 0
end

contract layout_tab_leaf_panes
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 192
    stack_net 0
end

contract layout_short_title
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 128
    stack_net 0
end

contract layout_format_tab_title
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 192
    stack_net 0
end

// ============================================================================
// Implementation
// ============================================================================

region text, align=16

// 1. layout_init(arg0=LayoutState*)
layout_init:
    do
        let ptr @ abi.arg0, cnt @ abi.arg1, zero @ abi.arg2
        if ptr ~= 0 then
            zero = 0
            cnt = LayoutState.SIZE >> 3
            while cnt ~= 0 do
                mem64[ptr] = zero
                ptr += 8
                cnt -= 1
            end
        end
        ret
    end

// 1b. layout_set_style(arg0=LayoutState*, arg1=style_u32)
layout_set_style:
    do
        let state @ abi.arg0, style @ abi.arg1
        if state ~= 0 then
            if style:32 >=u abi.STYLE_COUNT then
                style:32 = 0
            end
            mem32[state + LayoutState.ui_style] = style:32
        end
        ret
    end

// 1c. layout_set_ui_flags(arg0=LayoutState*, arg1=ui_flags_u32)
layout_set_ui_flags:
    do
        let state @ abi.arg0, flags_in @ abi.arg1
        if state ~= 0 then
            mem32[state + LayoutState.ui_flags] = flags_in:32
        end
        ret
    end

// _lay_dpi(arg0=LayoutState*) -> ret0=dpi (96..480)
_lay_dpi:
    do
        let st @ abi.arg0, res @ abi.ret0
        if st == 0 then
            res:32 = 96
            ret
        end
        res:32 = mem32[st + LayoutState.ui_flags]
        res:32 >>= abi.UI_DPI_SHIFT
        res:32 &= 0x1FF
        if res:32 <u 96 then
            res:32 = 96
        end
        if res:32 >u 480 then
            res:32 = 480
        end
        ret
    end

// _lay_dp(arg0=val_u32, arg1=dpi_u32) -> ret0=(val * dpi + 48) / 96 (fast-path dpi <= 96)
_lay_dp:
    do
        let val @ abi.arg0, dpi @ abi.arg1
        let t0 @ abi.t0, res @ abi.ret0
        if dpi:32 <=u 96 then
            res:32 = val:32
            ret
        end
        t0:32 = val:32
        t0:32 *= dpi:32
        t0:32 += 48
        dpi:32 = 96
        res:32 = t0:32
        if_arch x86
            xor edx, edx
            div @dpi:32
        elseif_arch aarch64
            udiv @res:32, @t0:32, @dpi:32
        end
        ret
    end

// 1d. layout_header_h(arg0=LayoutState*) -> ret0=scaled header bar height in px
layout_header_h:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, t0 @ abi.t0, res @ abi.ret0
        frame save abi.lr, align 16
            t0:32 = abi.TABBAR_H
            if a0 ~= 0 then
                a1:32 = mem32[a0 + LayoutState.ui_style]
                if a1:32 == abi.STYLE_GNOME then
                    t0:32 = 40              // GNOME / Adwaita headerbar height
                end
                a1:32 = mem32[a0 + LayoutState.ui_flags]
                a1:32 &= abi.UI_TAB_VIS_MASK
                a1:32 >>= abi.UI_TAB_VIS_SHIFT
                if a1:32 == abi.TAB_VIS_COMPACT then
                    t0:32 = 32              // slim 32dp compact top bar
                end
            end
            invoke _lay_dpi
            a1:32 = res:32
            a0:32 = t0:32
            invoke _lay_dp
        end
        ret
    end

// 2. layout_add_tab(arg0=LayoutState*, arg1=pane_id_i32) -> ret0=tab_idx (or -1 if full)
layout_add_tab:
    do
        let state @ abi.arg0, pane_id @ abi.arg1
        let tab_idx @ abi.arg2, tab @ abi.arg3, ptr @ abi.arg4, cnt @ abi.arg5
        let tmp @ abi.t0, res @ abi.ret0

        if state == 0 then
            res:32 = -1
            ret
        end
        tab_idx:32 = mem32[state + LayoutState.tab_count]
        if tab_idx:32 >=u abi.MAX_TABS then
            res:32 = -1
            ret
        end

        // tab = &state->tabs[tab_idx]
        tmp = TabState.SIZE
        tab = tab_idx
        tab *= tmp
        tab += LayoutState.tabs
        tab += state

        // Zero TabState (656 bytes = 82 qwords)
        ptr = tab
        cnt = TabState.SIZE >> 3
        tmp = 0
        while cnt ~= 0 do
            mem64[ptr] = tmp
            ptr += 8
            cnt -= 1
        end

        // Initialize tab fields (root_node, active_node, zoomed are already 0)
        tmp:32 = 1
        mem32[tab + TabState.leaf_count] = tmp:32
        tmp:32 = 5
        mem32[tab + TabState.title_len] = tmp:32

        // Default title "rotom\0" (NUL already zeroed)
        tmp:32 = 'r'
        mem8[tab + TabState.title + 0] = tmp:32
        tmp:32 = 'o'
        mem8[tab + TabState.title + 1] = tmp:32
        tmp:32 = 't'
        mem8[tab + TabState.title + 2] = tmp:32
        tmp:32 = 'o'
        mem8[tab + TabState.title + 3] = tmp:32
        tmp:32 = 'm'
        mem8[tab + TabState.title + 4] = tmp:32

        // Initialize root leaf node 0
        ptr = tab
        ptr += TabState.nodes
        tmp:32 = NODE_LEAF
        mem8[ptr + SplitNode.used] = tmp:32
        tmp:32 = abi.SPLIT_NONE
        mem8[ptr + SplitNode.axis] = tmp:32
        tmp:32 = -1
        mem8[ptr + SplitNode.parent] = tmp:32
        mem8[ptr + SplitNode.left] = tmp:32
        mem8[ptr + SplitNode.right] = tmp:32
        tmp:32 = RATIO_DEFAULT
        mem16[ptr + SplitNode.ratio] = tmp:32
        mem32[ptr + SplitNode.pane_id] = pane_id:32

        // Update LayoutState tab_count and active_tab
        tmp:32 = tab_idx:32
        tmp:32 += 1
        mem32[state + LayoutState.tab_count] = tmp:32
        mem32[state + LayoutState.active_tab] = tab_idx:32

        res:32 = tab_idx:32
        ret
    end

// 3. layout_split_active(arg0=LayoutState*, arg1=axis_u32, arg2=new_pane_id_i32) -> ret0=0 or -1
layout_split_active:
    do
        let state @ abi.arg0, axis @ abi.arg1, new_pane_id @ abi.arg2
        let tab @ abi.arg3, act @ abi.arg4, left_idx @ abi.arg5
        let right_idx @ abi.t0, tmp @ abi.t1, res @ abi.ret0
        // After tab is computed, arg0 is dead and reused as scan idx / old_pane_id
        let idx @ abi.arg0
        // After axis is stored, arg1 is dead and reused as scratch val
        let val @ abi.arg1

        if state == 0 then
            goto .err
        end
        if axis:32 ~= abi.SPLIT_LEFT_RIGHT then
            if axis:32 ~= abi.SPLIT_TOP_BOTTOM then
                goto .err
            end
        end

        tmp:32 = mem32[state + LayoutState.tab_count]
        if tmp:32 == 0 then
            goto .err
        end
        tab:32 = mem32[state + LayoutState.active_tab]
        if tab:32 >=u tmp:32 then
            goto .err
        end

        // tab = &state->tabs[active_tab]
        tmp = TabState.SIZE
        tab *= tmp
        tab += LayoutState.tabs
        tab += state

        // Check leaf capacity
        tmp:32 = mem32[tab + TabState.leaf_count]
        if tmp:32 >=u abi.MAX_LEAVES_TAB then
            goto .err
        end

        // Validate active_node is a leaf
        act:32 = mem32[tab + TabState.active_node]
        if act:32 >=u abi.MAX_NODES_PER_TAB then
            goto .err
        end
        tmp = act
        tmp <<= 4
        tmp += TabState.nodes
        tmp += tab
        left_idx:32 = mem8[tmp + SplitNode.used]
        if left_idx:32 ~= NODE_LEAF then
            goto .err
        end

        // Find two free slots: left_idx, right_idx
        left_idx:32 = -1
        right_idx:32 = -1
        idx:32 = 0
        while idx:32 <u abi.MAX_NODES_PER_TAB do
            tmp = idx
            tmp <<= 4
            tmp += TabState.nodes
            tmp += tab
            tmp:32 = mem8[tmp + SplitNode.used]
            if tmp:32 == NODE_FREE then
                if left_idx:32 <s 0 then
                    left_idx:32 = idx:32
                else
                    right_idx:32 = idx:32
                    goto .slots_found
                end
            end
            idx:32 += 1
        end
        goto .err

    .slots_found:
        // tmp = &nodes[act]
        tmp = act
        tmp <<= 4
        tmp += TabState.nodes
        tmp += tab

        // Save old pane_id in idx (arg0)
        idx:32 = mem32[tmp + SplitNode.pane_id]

        // Convert nodes[act] into SPLIT node (parent remains unchanged)
        mem8[tmp + SplitNode.axis] = axis:32
        // axis (arg1) is now free as val
        val:32 = NODE_SPLIT
        mem8[tmp + SplitNode.used] = val:32
        mem8[tmp + SplitNode.left] = left_idx:32
        mem8[tmp + SplitNode.right] = right_idx:32
        val:32 = RATIO_DEFAULT
        mem16[tmp + SplitNode.ratio] = val:32
        val:32 = -1
        mem32[tmp + SplitNode.pane_id] = val:32

        // Populate left child (old leaf) at left_idx
        tmp = left_idx
        tmp <<= 4
        tmp += TabState.nodes
        tmp += tab
        val:32 = NODE_LEAF
        mem8[tmp + SplitNode.used] = val:32
        val:32 = abi.SPLIT_NONE
        mem8[tmp + SplitNode.axis] = val:32
        mem8[tmp + SplitNode.parent] = act:32
        val:32 = -1
        mem8[tmp + SplitNode.left] = val:32
        mem8[tmp + SplitNode.right] = val:32
        val:32 = RATIO_DEFAULT
        mem16[tmp + SplitNode.ratio] = val:32
        mem32[tmp + SplitNode.pane_id] = idx:32

        // Populate right child (new leaf) at right_idx
        tmp = right_idx
        tmp <<= 4
        tmp += TabState.nodes
        tmp += tab
        val:32 = NODE_LEAF
        mem8[tmp + SplitNode.used] = val:32
        val:32 = abi.SPLIT_NONE
        mem8[tmp + SplitNode.axis] = val:32
        mem8[tmp + SplitNode.parent] = act:32
        val:32 = -1
        mem8[tmp + SplitNode.left] = val:32
        mem8[tmp + SplitNode.right] = val:32
        val:32 = RATIO_DEFAULT
        mem16[tmp + SplitNode.ratio] = val:32
        mem32[tmp + SplitNode.pane_id] = new_pane_id:32

        // Update tab metadata
        mem32[tab + TabState.active_node] = right_idx:32
        val:32 = mem32[tab + TabState.leaf_count]
        val:32 += 1
        mem32[tab + TabState.leaf_count] = val:32
        val:32 = 0
        mem32[tab + TabState.zoomed] = val:32

        res:32 = 0
        ret

    .err:
        res:32 = -1
        ret
    end

// 4. layout_close_pane(arg0=LayoutState*, arg1=pane_id_i32) -> ret0=remaining_tab_count (or -1)
layout_close_pane:
    do
        let state @ abi.arg0, pane_id @ abi.arg1
        let tab_count @ abi.arg2, tab_idx @ abi.arg3
        let node_idx @ abi.arg4, tab_ptr @ abi.arg5
        let t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0
        // Aliases reused after .found
        let parent @ abi.arg1
        let sib @ abi.arg0
        let gp @ abi.arg3
        // Aliases reused in .remove_tab
        let cnt @ abi.arg1
        let dst @ abi.arg4

        if state == 0 then
            goto .not_found
        end
        tab_count:32 = mem32[state + LayoutState.tab_count]
        if tab_count:32 == 0 then
            goto .not_found
        end

        // Search tabs 0..tab_count-1 and nodes 0..MAX_NODES_PER_TAB-1
        tab_idx:32 = 0
        while tab_idx:32 <u tab_count:32 do
            t0 = TabState.SIZE
            tab_ptr = tab_idx
            tab_ptr *= t0
            tab_ptr += LayoutState.tabs
            tab_ptr += state

            node_idx:32 = 0
            while node_idx:32 <u abi.MAX_NODES_PER_TAB do
                t0 = node_idx
                t0 <<= 4
                t0 += TabState.nodes
                t0 += tab_ptr
                t1:32 = mem8[t0 + SplitNode.used]
                if t1:32 == NODE_LEAF then
                    t1:32 = mem32[t0 + SplitNode.pane_id]
                    if t1:32 == pane_id:32 then
                        goto .found
                    end
                end
                node_idx:32 += 1
            end
            tab_idx:32 += 1
        end
        goto .not_found

    .found:
        // t0 = &tab_ptr->nodes[node_idx]
        parent = smem8[t0 + SplitNode.parent]
        t1:32 = mem32[tab_ptr + TabState.leaf_count]
        if t1:32 <=u 1 then
            goto .remove_tab
        end
        if parent:32 <s 0 then
            goto .remove_tab
        end

        // Has parent split p = parent; state (arg0) & tab_idx (arg3) no longer needed
        t0 = parent
        t0 <<= 4
        t0 += TabState.nodes
        t0 += tab_ptr
        sib = smem8[t0 + SplitNode.left]
        if sib:32 == node_idx:32 then
            sib = smem8[t0 + SplitNode.right]
        end
        gp = smem8[t0 + SplitNode.parent]

        // nodes[sib].parent = gp
        t0 = sib
        t0 <<= 4
        t0 += TabState.nodes
        t0 += tab_ptr
        mem8[t0 + SplitNode.parent] = gp:32

        // Attach sib to grandparent or root_node
        if gp:32 <s 0 then
            mem32[tab_ptr + TabState.root_node] = sib:32
        else
            t0 = gp
            t0 <<= 4
            t0 += TabState.nodes
            t0 += tab_ptr
            t1 = smem8[t0 + SplitNode.left]
            if t1:32 == parent:32 then
                mem8[t0 + SplitNode.left] = sib:32
            else
                mem8[t0 + SplitNode.right] = sib:32
            end
        end

        // Zero closed leaf node_idx and parent split
        t1 = 0
        t0 = node_idx
        t0 <<= 4
        t0 += TabState.nodes
        t0 += tab_ptr
        mem64[t0] = t1
        mem64[t0 + 8] = t1

        t0 = parent
        t0 <<= 4
        t0 += TabState.nodes
        t0 += tab_ptr
        mem64[t0] = t1
        mem64[t0 + 8] = t1

        t0:32 = mem32[tab_ptr + TabState.leaf_count]
        t0:32 -= 1
        mem32[tab_ptr + TabState.leaf_count] = t0:32
        mem32[tab_ptr + TabState.zoomed] = t1:32

        // If active_node == closed leaf, descend sib to first leaf
        t0:32 = mem32[tab_ptr + TabState.active_node]
        if t0:32 == node_idx:32 then
        .descend:
            t0 = sib
            t0 <<= 4
            t0 += TabState.nodes
            t0 += tab_ptr
            t1:32 = mem8[t0 + SplitNode.used]
            if t1:32 == NODE_SPLIT then
                sib = smem8[t0 + SplitNode.left]
                goto .descend
            end
            mem32[tab_ptr + TabState.active_node] = sib:32
        end
        res:32 = tab_count:32
        ret

    .remove_tab:
        // Shift tabs [tab_idx + 1 .. tab_count - 1] left by 1
        tab_count:32 -= 1
        mem32[state + LayoutState.tab_count] = tab_count:32

        if tab_count:32 >u tab_idx:32 then
            cnt = tab_count
            cnt -= tab_idx
            t0 = TabState.SIZE >> 3
            cnt *= t0
            dst = tab_ptr
            t0 = tab_ptr
            t0 += TabState.SIZE
            while cnt ~= 0 do
                t1 = mem64[t0]
                mem64[dst] = t1
                t0 += 8
                dst += 8
                cnt -= 1
            end
        end

        // Zero vacated slot at tabs[tab_count]
        t0 = TabState.SIZE
        dst = tab_count
        dst *= t0
        dst += LayoutState.tabs
        dst += state
        cnt = TabState.SIZE >> 3
        t1 = 0
        while cnt ~= 0 do
            mem64[dst] = t1
            dst += 8
            cnt -= 1
        end

        // Clamp active_tab
        if tab_count:32 == 0 then
            mem32[state + LayoutState.active_tab] = t1:32
        else
            t0:32 = mem32[state + LayoutState.active_tab]
            if t0:32 >u tab_idx:32 then
                t0:32 -= 1
            end
            if t0:32 >=u tab_count:32 then
                t0:32 = tab_count:32
                t0:32 -= 1
            end
            mem32[state + LayoutState.active_tab] = t0:32
        end
        res:32 = tab_count:32
        ret

    .not_found:
        res:32 = -1
        ret
    end

// 5. layout_active_pane(arg0=LayoutState*) -> ret0=pane_id_i32 (or -1 if empty)
layout_active_pane:
    do
        let state @ abi.arg0, cnt @ abi.arg1, idx @ abi.arg2, ptr @ abi.arg3
        let res @ abi.ret0

        if state == 0 then
            goto .empty
        end
        cnt:32 = mem32[state + LayoutState.tab_count]
        if cnt:32 == 0 then
            goto .empty
        end
        idx:32 = mem32[state + LayoutState.active_tab]
        if idx:32 >=u cnt:32 then
            goto .empty
        end
        cnt = TabState.SIZE
        ptr = idx
        ptr *= cnt
        ptr += LayoutState.tabs
        ptr += state

        idx:32 = mem32[ptr + TabState.active_node]
        if idx:32 >=u abi.MAX_NODES_PER_TAB then
            goto .empty
        end
        idx <<= 4
        ptr += TabState.nodes
        ptr += idx
        cnt:32 = mem8[ptr + SplitNode.used]
        if cnt:32 ~= NODE_LEAF then
            goto .empty
        end
        res:32 = mem32[ptr + SplitNode.pane_id]
        ret

    .empty:
        res:32 = -1
        ret
    end

// 6. layout_set_active_pane(arg0=LayoutState*, arg1=pane_id_i32) -> ret0=0 if found else -1
layout_set_active_pane:
    do
        let state @ abi.arg0, target @ abi.arg1
        let tab_count @ abi.arg2, tab_idx @ abi.arg3
        let node_idx @ abi.arg4, tab_ptr @ abi.arg5
        let t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0

        if state == 0 then
            res:32 = -1
            ret
        end
        tab_count:32 = mem32[state + LayoutState.tab_count]
        tab_idx:32 = 0
        while tab_idx:32 <u tab_count:32 do
            t0 = TabState.SIZE
            tab_ptr = tab_idx
            tab_ptr *= t0
            tab_ptr += LayoutState.tabs
            tab_ptr += state

            node_idx:32 = 0
            while node_idx:32 <u abi.MAX_NODES_PER_TAB do
                t0 = node_idx
                t0 <<= 4
                t0 += TabState.nodes
                t0 += tab_ptr
                t1:32 = mem8[t0 + SplitNode.used]
                if t1:32 == NODE_LEAF then
                    t1:32 = mem32[t0 + SplitNode.pane_id]
                    if t1:32 == target:32 then
                        mem32[state + LayoutState.active_tab] = tab_idx:32
                        mem32[tab_ptr + TabState.active_node] = node_idx:32
                        res:32 = 0
                        ret
                    end
                end
                node_idx:32 += 1
            end
            tab_idx:32 += 1
        end
        res:32 = -1
        ret
    end

// 7. layout_set_active_tab(arg0=LayoutState*, arg1=tab_idx_u32) -> ret0=0 if valid else -1
layout_set_active_tab:
    do
        let state @ abi.arg0, tab_idx @ abi.arg1, cnt @ abi.arg2, res @ abi.ret0
        if state == 0 then
            res:32 = -1
            ret
        end
        cnt:32 = mem32[state + LayoutState.tab_count]
        if tab_idx:32 >=u cnt:32 then
            res:32 = -1
            ret
        end
        mem32[state + LayoutState.active_tab] = tab_idx:32
        res:32 = 0
        ret
    end

// 8a. layout_next_tab(arg0=LayoutState*)
layout_next_tab:
    do
        let state @ abi.arg0, cnt @ abi.arg1, act @ abi.arg2
        if state ~= 0 then
            cnt:32 = mem32[state + LayoutState.tab_count]
            if cnt:32 >u 1 then
                act:32 = mem32[state + LayoutState.active_tab]
                act:32 += 1
                if act:32 >=u cnt:32 then
                    act:32 = 0
                end
                mem32[state + LayoutState.active_tab] = act:32
            end
        end
        ret
    end

// 8b. layout_prev_tab(arg0=LayoutState*)
layout_prev_tab:
    do
        let state @ abi.arg0, cnt @ abi.arg1, act @ abi.arg2
        if state ~= 0 then
            cnt:32 = mem32[state + LayoutState.tab_count]
            if cnt:32 >u 1 then
                act:32 = mem32[state + LayoutState.active_tab]
                if act:32 == 0 then
                    act:32 = cnt:32
                    act:32 -= 1
                else
                    act:32 -= 1
                end
                mem32[state + LayoutState.active_tab] = act:32
            end
        end
        ret
    end

// 9. layout_toggle_zoom(arg0=LayoutState*)
layout_toggle_zoom:
    do
        let state @ abi.arg0, cnt @ abi.arg1, idx @ abi.arg2, tab @ abi.arg3
        if state == 0 then
            ret
        end
        cnt:32 = mem32[state + LayoutState.tab_count]
        if cnt:32 == 0 then
            ret
        end
        idx:32 = mem32[state + LayoutState.active_tab]
        if idx:32 >=u cnt:32 then
            ret
        end
        cnt = TabState.SIZE
        tab = idx
        tab *= cnt
        tab += LayoutState.tabs
        tab += state

        cnt:32 = mem32[tab + TabState.leaf_count]
        if cnt:32 >u 1 then
            idx:32 = mem32[tab + TabState.zoomed]
            idx:32 ~= 1
            mem32[tab + TabState.zoomed] = idx:32
        else
            idx:32 = 0
            mem32[tab + TabState.zoomed] = idx:32
        end
        ret
    end

// 10. layout_set_tab_title(arg0=LayoutState*, arg1=tab_idx_u32, arg2=str_ptr, arg3=str_len)
layout_set_tab_title:
    do
        let state @ abi.arg0, tab_idx @ abi.arg1, str_ptr @ abi.arg2, str_len @ abi.arg3
        let tab @ abi.arg4, dst @ abi.arg5, i @ abi.t0, byte_val @ abi.t1

        if state == 0 then
            ret
        end
        byte_val:32 = mem32[state + LayoutState.tab_count]
        if tab_idx:32 >=u byte_val:32 then
            ret
        end

        byte_val = TabState.SIZE
        tab = tab_idx
        tab *= byte_val
        tab += LayoutState.tabs
        tab += state

        if str_ptr == 0 then
            str_len:32 = 0
        end
        if str_len:32 >u abi.TITLE_CAP - 1 then
            str_len:32 = abi.TITLE_CAP - 1
        end
        mem32[tab + TabState.title_len] = str_len:32

        dst = tab
        dst += TabState.title
        i:32 = 0
        while i:32 <u str_len:32 do
            byte_val:32 = mem8[str_ptr + i]
            mem8[dst + i] = byte_val:32
            i:32 += 1
        end
        byte_val:32 = 0
        mem8[dst + i] = byte_val:32
        ret
    end

// 11. layout_tab_title(arg0=LayoutState*, arg1=tab_idx_u32) -> ret0=cstr_ptr (or 0)
layout_tab_title:
    do
        let state @ abi.arg0, tab_idx @ abi.arg1, cnt @ abi.arg2, ptr @ abi.arg3
        let res @ abi.ret0
        if state == 0 then
            res = 0
            ret
        end
        cnt:32 = mem32[state + LayoutState.tab_count]
        if tab_idx:32 >=u cnt:32 then
            res = 0
            ret
        end
        cnt = TabState.SIZE
        ptr = tab_idx
        ptr *= cnt
        ptr += LayoutState.tabs
        ptr += TabState.title
        ptr += state
        res = ptr
        ret
    end

// 12. layout_compute_panes(arg0=LayoutState*, arg1=abi.Rect*, arg2=abi.PanePlacement*, arg3=max_out) -> ret0=count
layout_compute_panes:
    do
        let state @ abi.arg0, crect @ abi.arg1, out_in @ abi.arg2, max_in @ abi.arg3
        let tab @ abi.s0, out @ abi.s1, max_out @ abi.s2, emitted @ abi.s3, sp_idx @ abi.s4
        // Loop registers (all distinct from ret0 and arg2/edx during div)
        let rx @ abi.arg1, ry @ abi.arg3, rw @ abi.arg4, rh @ abi.arg5
        let node_ptr @ abi.t0, node_idx @ abi.t1
        let q @ abi.ret0, d @ abi.arg2

        frame save abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, locals(trav: TravItem[TRAV_STACK_CAP]), align 16
            if state == 0 then
                goto .ret_zero
            end
            if crect == 0 then
                goto .ret_zero
            end
            if out_in == 0 then
                goto .ret_zero
            end
            if max_in:32 <=s 0 then
                goto .ret_zero
            end

            rw:32 = mem32[state + LayoutState.tab_count]
            if rw:32 == 0 then
                goto .ret_zero
            end
            rh:32 = mem32[state + LayoutState.active_tab]
            if rh:32 >=u rw:32 then
                goto .ret_zero
            end

            // tab = &state->tabs[active_tab]
            node_ptr = TabState.SIZE
            tab = rh
            tab *= node_ptr
            tab += LayoutState.tabs
            tab += state

            out = out_in
            max_out:32 = max_in:32
            emitted:32 = 0

            // Handle zoomed mode: emit only active leaf filling content_rect
            rw:32 = mem32[tab + TabState.zoomed]
            if rw:32 == 1 then
                rw:32 = mem32[tab + TabState.active_node]
                if rw:32 >=u abi.MAX_NODES_PER_TAB then
                    goto .ret_zero
                end
                rw <<= 4
                node_ptr = tab
                node_ptr += TabState.nodes
                node_ptr += rw
                rh:32 = mem8[node_ptr + SplitNode.used]
                if rh:32 ~= NODE_LEAF then
                    goto .ret_zero
                end
                rh:32 = mem32[node_ptr + SplitNode.pane_id]
                mem32[out + abi.PanePlacement.pane_id] = rh:32
                rh:32 = 1
                mem32[out + abi.PanePlacement.is_active] = rh:32
                rh:32 = mem32[crect + abi.Rect.x]
                mem32[out + abi.PanePlacement.rect + abi.Rect.x] = rh:32
                rh:32 = mem32[crect + abi.Rect.y]
                mem32[out + abi.PanePlacement.rect + abi.Rect.y] = rh:32
                rh:32 = mem32[crect + abi.Rect.w]
                mem32[out + abi.PanePlacement.rect + abi.Rect.w] = rh:32
                rh:32 = mem32[crect + abi.Rect.h]
                mem32[out + abi.PanePlacement.rect + abi.Rect.h] = rh:32
                q:32 = 1
                goto .done
            end

            // Push root_node with *content_rect onto trav[0]
            rw:32 = mem32[tab + TabState.root_node]
            if rw:32 >=u abi.MAX_NODES_PER_TAB then
                goto .ret_zero
            end
            addr_stack @node_ptr, frame.trav
            mem32[node_ptr + TravItem.node_idx] = rw:32
            rh:32 = mem32[crect + abi.Rect.x]
            mem32[node_ptr + TravItem.rect + abi.Rect.x] = rh:32
            rh:32 = mem32[crect + abi.Rect.y]
            mem32[node_ptr + TravItem.rect + abi.Rect.y] = rh:32
            rh:32 = mem32[crect + abi.Rect.w]
            mem32[node_ptr + TravItem.rect + abi.Rect.w] = rh:32
            rh:32 = mem32[crect + abi.Rect.h]
            mem32[node_ptr + TravItem.rect + abi.Rect.h] = rh:32
            sp_idx:32 = 1

        .loop:
            if sp_idx:32 == 0 then
                goto .ret_count
            end
            if emitted:32 >=u max_out:32 then
                goto .ret_count
            end

            // Pop item from trav[--sp_idx]
            sp_idx:32 -= 1
            d = sp_idx
            q = TravItem.SIZE
            d *= q
            addr_stack @q, frame.trav
            q += d
            node_idx:32 = mem32[q + TravItem.node_idx]
            rx:32 = mem32[q + TravItem.rect + abi.Rect.x]
            ry:32 = mem32[q + TravItem.rect + abi.Rect.y]
            rw:32 = mem32[q + TravItem.rect + abi.Rect.w]
            rh:32 = mem32[q + TravItem.rect + abi.Rect.h]

            if node_idx:32 >=u abi.MAX_NODES_PER_TAB then
                goto .loop
            end
            node_ptr = node_idx
            node_ptr <<= 4
            node_ptr += TabState.nodes
            node_ptr += tab
            q:32 = mem8[node_ptr + SplitNode.used]
            if q:32 == NODE_LEAF then
                goto .emit_leaf
            end
            if q:32 ~= NODE_SPLIT then
                goto .loop
            end

            // Split node: check axis
            q:32 = mem8[node_ptr + SplitNode.axis]
            if q:32 == abi.SPLIT_LEFT_RIGHT then
                goto .split_lr
            end
            if q:32 ~= abi.SPLIT_TOP_BOTTOM then
                goto .loop
            end

            // SPLIT_TOP_BOTTOM: avail = max(0, h - DIVIDER_PX)
            q:32 = rh:32
            q:32 -= abi.DIVIDER_PX
            if q:32 <s 0 then
                q:32 = 0
            end
            d:32 = mem16[node_ptr + SplitNode.ratio]
            q:32 *= d:32
            node_idx:32 = 1000
            if_arch x86
                xor edx, edx
                div @node_idx:32
            elseif_arch aarch64
                udiv @q:32, @q:32, @node_idx:32
            end
            node_idx:32 = q:32              // node_idx = top_h

            // Push bottom child (right) first
            if sp_idx:32 >=u TRAV_STACK_CAP then
                goto .loop
            end
            d = sp_idx
            q = TravItem.SIZE
            d *= q
            addr_stack @q, frame.trav
            q += d
            d = smem8[node_ptr + SplitNode.right]
            mem32[q + TravItem.node_idx] = d:32
            mem32[q + TravItem.rect + abi.Rect.x] = rx:32
            d:32 = ry:32
            d:32 += node_idx:32
            d:32 += abi.DIVIDER_PX
            mem32[q + TravItem.rect + abi.Rect.y] = d:32
            mem32[q + TravItem.rect + abi.Rect.w] = rw:32
            d:32 = rh:32
            d:32 -= node_idx:32
            d:32 -= abi.DIVIDER_PX
            if d:32 <s 0 then
                d:32 = 0
            end
            mem32[q + TravItem.rect + abi.Rect.h] = d:32
            sp_idx:32 += 1

            // Push top child (left) second
            if sp_idx:32 >=u TRAV_STACK_CAP then
                goto .loop
            end
            d = sp_idx
            q = TravItem.SIZE
            d *= q
            addr_stack @q, frame.trav
            q += d
            d = smem8[node_ptr + SplitNode.left]
            mem32[q + TravItem.node_idx] = d:32
            mem32[q + TravItem.rect + abi.Rect.x] = rx:32
            mem32[q + TravItem.rect + abi.Rect.y] = ry:32
            mem32[q + TravItem.rect + abi.Rect.w] = rw:32
            mem32[q + TravItem.rect + abi.Rect.h] = node_idx:32
            sp_idx:32 += 1
            goto .loop

        .split_lr:
            // SPLIT_LEFT_RIGHT: avail = max(0, w - DIVIDER_PX)
            q:32 = rw:32
            q:32 -= abi.DIVIDER_PX
            if q:32 <s 0 then
                q:32 = 0
            end
            d:32 = mem16[node_ptr + SplitNode.ratio]
            q:32 *= d:32
            node_idx:32 = 1000
            if_arch x86
                xor edx, edx
                div @node_idx:32
            elseif_arch aarch64
                udiv @q:32, @q:32, @node_idx:32
            end
            node_idx:32 = q:32              // node_idx = left_w

            // Push right child first
            if sp_idx:32 >=u TRAV_STACK_CAP then
                goto .loop
            end
            d = sp_idx
            q = TravItem.SIZE
            d *= q
            addr_stack @q, frame.trav
            q += d
            d = smem8[node_ptr + SplitNode.right]
            mem32[q + TravItem.node_idx] = d:32
            d:32 = rx:32
            d:32 += node_idx:32
            d:32 += abi.DIVIDER_PX
            mem32[q + TravItem.rect + abi.Rect.x] = d:32
            mem32[q + TravItem.rect + abi.Rect.y] = ry:32
            d:32 = rw:32
            d:32 -= node_idx:32
            d:32 -= abi.DIVIDER_PX
            if d:32 <s 0 then
                d:32 = 0
            end
            mem32[q + TravItem.rect + abi.Rect.w] = d:32
            mem32[q + TravItem.rect + abi.Rect.h] = rh:32
            sp_idx:32 += 1

            // Push left child second
            if sp_idx:32 >=u TRAV_STACK_CAP then
                goto .loop
            end
            d = sp_idx
            q = TravItem.SIZE
            d *= q
            addr_stack @q, frame.trav
            q += d
            d = smem8[node_ptr + SplitNode.left]
            mem32[q + TravItem.node_idx] = d:32
            mem32[q + TravItem.rect + abi.Rect.x] = rx:32
            mem32[q + TravItem.rect + abi.Rect.y] = ry:32
            mem32[q + TravItem.rect + abi.Rect.w] = node_idx:32
            mem32[q + TravItem.rect + abi.Rect.h] = rh:32
            sp_idx:32 += 1
            goto .loop

        .emit_leaf:
            q = emitted
            d = abi.PanePlacement.SIZE
            q *= d
            q += out
            d:32 = mem32[node_ptr + SplitNode.pane_id]
            mem32[q + abi.PanePlacement.pane_id] = d:32
            d:32 = mem32[tab + TabState.active_node]
            if node_idx:32 == d:32 then
                d:32 = 1
            else
                d:32 = 0
            end
            mem32[q + abi.PanePlacement.is_active] = d:32
            mem32[q + abi.PanePlacement.rect + abi.Rect.x] = rx:32
            mem32[q + abi.PanePlacement.rect + abi.Rect.y] = ry:32
            mem32[q + abi.PanePlacement.rect + abi.Rect.w] = rw:32
            mem32[q + abi.PanePlacement.rect + abi.Rect.h] = rh:32
            emitted:32 += 1
            goto .loop

        .ret_count:
            q:32 = emitted:32
            goto .done
        .ret_zero:
            q:32 = 0
        .done:
        end
        ret
    end

// 13. layout_compute_dividers(arg0=LayoutState*, arg1=abi.Rect*, arg2=abi.Rect* out, arg3=max_out) -> ret0=count
layout_compute_dividers:
    do
        let state @ abi.arg0, crect @ abi.arg1, out_in @ abi.arg2, max_in @ abi.arg3
        let tab @ abi.s0, out @ abi.s1, max_out @ abi.s2, emitted @ abi.s3, sp_idx @ abi.s4
        let rx @ abi.arg1, ry @ abi.arg3, rw @ abi.arg4, rh @ abi.arg5
        let node_ptr @ abi.t0, node_idx @ abi.t1
        let q @ abi.ret0, d @ abi.arg2

        frame save abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, locals(trav: TravItem[TRAV_STACK_CAP]), align 16
            if state == 0 then
                goto .ret_zero
            end
            if crect == 0 then
                goto .ret_zero
            end
            if out_in == 0 then
                goto .ret_zero
            end
            if max_in:32 <=s 0 then
                goto .ret_zero
            end

            rw:32 = mem32[state + LayoutState.tab_count]
            if rw:32 == 0 then
                goto .ret_zero
            end
            rh:32 = mem32[state + LayoutState.active_tab]
            if rh:32 >=u rw:32 then
                goto .ret_zero
            end

            node_ptr = TabState.SIZE
            tab = rh
            tab *= node_ptr
            tab += LayoutState.tabs
            tab += state

            // 0 dividers if zoomed
            rw:32 = mem32[tab + TabState.zoomed]
            if rw:32 == 1 then
                goto .ret_zero
            end

            out = out_in
            max_out:32 = max_in:32
            emitted:32 = 0

            rw:32 = mem32[tab + TabState.root_node]
            if rw:32 >=u abi.MAX_NODES_PER_TAB then
                goto .ret_zero
            end
            addr_stack @node_ptr, frame.trav
            mem32[node_ptr + TravItem.node_idx] = rw:32
            rh:32 = mem32[crect + abi.Rect.x]
            mem32[node_ptr + TravItem.rect + abi.Rect.x] = rh:32
            rh:32 = mem32[crect + abi.Rect.y]
            mem32[node_ptr + TravItem.rect + abi.Rect.y] = rh:32
            rh:32 = mem32[crect + abi.Rect.w]
            mem32[node_ptr + TravItem.rect + abi.Rect.w] = rh:32
            rh:32 = mem32[crect + abi.Rect.h]
            mem32[node_ptr + TravItem.rect + abi.Rect.h] = rh:32
            sp_idx:32 = 1

        .loop:
            if sp_idx:32 == 0 then
                goto .ret_count
            end
            if emitted:32 >=u max_out:32 then
                goto .ret_count
            end

            sp_idx:32 -= 1
            d = sp_idx
            q = TravItem.SIZE
            d *= q
            addr_stack @q, frame.trav
            q += d
            node_idx:32 = mem32[q + TravItem.node_idx]
            rx:32 = mem32[q + TravItem.rect + abi.Rect.x]
            ry:32 = mem32[q + TravItem.rect + abi.Rect.y]
            rw:32 = mem32[q + TravItem.rect + abi.Rect.w]
            rh:32 = mem32[q + TravItem.rect + abi.Rect.h]

            if node_idx:32 >=u abi.MAX_NODES_PER_TAB then
                goto .loop
            end
            node_ptr = node_idx
            node_ptr <<= 4
            node_ptr += TabState.nodes
            node_ptr += tab
            q:32 = mem8[node_ptr + SplitNode.used]
            if q:32 ~= NODE_SPLIT then
                goto .loop
            end

            q:32 = mem8[node_ptr + SplitNode.axis]
            if q:32 == abi.SPLIT_LEFT_RIGHT then
                goto .div_lr
            end
            if q:32 ~= abi.SPLIT_TOP_BOTTOM then
                goto .loop
            end

            // SPLIT_TOP_BOTTOM
            q:32 = rh:32
            q:32 -= abi.DIVIDER_PX
            if q:32 <s 0 then
                q:32 = 0
            end
            d:32 = mem16[node_ptr + SplitNode.ratio]
            q:32 *= d:32
            node_idx:32 = 1000
            if_arch x86
                xor edx, edx
                div @node_idx:32
            elseif_arch aarch64
                udiv @q:32, @q:32, @node_idx:32
            end
            node_idx:32 = q:32              // node_idx = top_h

            // Emit horizontal divider rect (x, y + top_h, w, DIVIDER_PX)
            q = emitted
            q <<= 4
            q += out
            mem32[q + abi.Rect.x] = rx:32
            d:32 = ry:32
            d:32 += node_idx:32
            mem32[q + abi.Rect.y] = d:32
            mem32[q + abi.Rect.w] = rw:32
            d:32 = abi.DIVIDER_PX
            mem32[q + abi.Rect.h] = d:32
            emitted:32 += 1

            // Push bottom child
            if sp_idx:32 >=u TRAV_STACK_CAP then
                goto .loop
            end
            d = sp_idx
            q = TravItem.SIZE
            d *= q
            addr_stack @q, frame.trav
            q += d
            d = smem8[node_ptr + SplitNode.right]
            mem32[q + TravItem.node_idx] = d:32
            mem32[q + TravItem.rect + abi.Rect.x] = rx:32
            d:32 = ry:32
            d:32 += node_idx:32
            d:32 += abi.DIVIDER_PX
            mem32[q + TravItem.rect + abi.Rect.y] = d:32
            mem32[q + TravItem.rect + abi.Rect.w] = rw:32
            d:32 = rh:32
            d:32 -= node_idx:32
            d:32 -= abi.DIVIDER_PX
            if d:32 <s 0 then
                d:32 = 0
            end
            mem32[q + TravItem.rect + abi.Rect.h] = d:32
            sp_idx:32 += 1

            // Push top child
            if sp_idx:32 >=u TRAV_STACK_CAP then
                goto .loop
            end
            d = sp_idx
            q = TravItem.SIZE
            d *= q
            addr_stack @q, frame.trav
            q += d
            d = smem8[node_ptr + SplitNode.left]
            mem32[q + TravItem.node_idx] = d:32
            mem32[q + TravItem.rect + abi.Rect.x] = rx:32
            mem32[q + TravItem.rect + abi.Rect.y] = ry:32
            mem32[q + TravItem.rect + abi.Rect.w] = rw:32
            mem32[q + TravItem.rect + abi.Rect.h] = node_idx:32
            sp_idx:32 += 1
            goto .loop

        .div_lr:
            // SPLIT_LEFT_RIGHT
            q:32 = rw:32
            q:32 -= abi.DIVIDER_PX
            if q:32 <s 0 then
                q:32 = 0
            end
            d:32 = mem16[node_ptr + SplitNode.ratio]
            q:32 *= d:32
            node_idx:32 = 1000
            if_arch x86
                xor edx, edx
                div @node_idx:32
            elseif_arch aarch64
                udiv @q:32, @q:32, @node_idx:32
            end
            node_idx:32 = q:32              // node_idx = left_w

            // Emit vertical divider rect (x + left_w, y, DIVIDER_PX, h)
            q = emitted
            q <<= 4
            q += out
            d:32 = rx:32
            d:32 += node_idx:32
            mem32[q + abi.Rect.x] = d:32
            mem32[q + abi.Rect.y] = ry:32
            d:32 = abi.DIVIDER_PX
            mem32[q + abi.Rect.w] = d:32
            mem32[q + abi.Rect.h] = rh:32
            emitted:32 += 1

            // Push right child
            if sp_idx:32 >=u TRAV_STACK_CAP then
                goto .loop
            end
            d = sp_idx
            q = TravItem.SIZE
            d *= q
            addr_stack @q, frame.trav
            q += d
            d = smem8[node_ptr + SplitNode.right]
            mem32[q + TravItem.node_idx] = d:32
            d:32 = rx:32
            d:32 += node_idx:32
            d:32 += abi.DIVIDER_PX
            mem32[q + TravItem.rect + abi.Rect.x] = d:32
            mem32[q + TravItem.rect + abi.Rect.y] = ry:32
            d:32 = rw:32
            d:32 -= node_idx:32
            d:32 -= abi.DIVIDER_PX
            if d:32 <s 0 then
                d:32 = 0
            end
            mem32[q + TravItem.rect + abi.Rect.w] = d:32
            mem32[q + TravItem.rect + abi.Rect.h] = rh:32
            sp_idx:32 += 1

            // Push left child
            if sp_idx:32 >=u TRAV_STACK_CAP then
                goto .loop
            end
            d = sp_idx
            q = TravItem.SIZE
            d *= q
            addr_stack @q, frame.trav
            q += d
            d = smem8[node_ptr + SplitNode.left]
            mem32[q + TravItem.node_idx] = d:32
            mem32[q + TravItem.rect + abi.Rect.x] = rx:32
            mem32[q + TravItem.rect + abi.Rect.y] = ry:32
            mem32[q + TravItem.rect + abi.Rect.w] = node_idx:32
            mem32[q + TravItem.rect + abi.Rect.h] = rh:32
            sp_idx:32 += 1
            goto .loop

        .ret_count:
            q:32 = emitted:32
            goto .done
        .ret_zero:
            q:32 = 0
        .done:
        end
        ret
    end

// 14. layout_focus_dir(arg0=LayoutState*, arg1=dir_u32, arg2=abi.Rect* content_rect) -> ret0=new_active_pane_id
layout_focus_dir:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let a4 @ abi.arg4, a5 @ abi.arg5, t0 @ abi.t0, t1 @ abi.t1
        let res @ abi.ret0
        let state @ abi.s0, dir @ abi.s1, pcount @ abi.s2, act_idx @ abi.s3, cand_i @ abi.s4

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, locals(panes: abi.PanePlacement[abi.MAX_LEAVES_TAB], best_score: i64, ax0: i32, ay0: i32, ax1: i32, ay1: i32, acx2: i32, acy2: i32, best_id: i32), align 16
            state = a0
            dir:32 = a1:32
            t0 = a2                     // content_rect

            if state == 0 then
                goto .ret_err
            end
            if t0 == 0 then
                goto .ret_err
            end

            // Compute all active tab leaf placements
            a0 = state
            a1 = t0
            addr_stack @a2, frame.panes
            a3:32 = abi.MAX_LEAVES_TAB
            invoke layout_compute_panes
            pcount:32 = res:32
            if pcount:32 == 0 then
                goto .ret_err
            end

            // Find active placement
            act_idx:32 = -1
            t0:32 = 0
            while t0:32 <u pcount:32 do
                t1 = t0
                a4 = abi.PanePlacement.SIZE
                t1 *= a4
                addr_stack @a4, frame.panes
                a4 += t1
                a5:32 = mem32[a4 + abi.PanePlacement.is_active]
                if a5:32 == 1 then
                    act_idx:32 = t0:32
                    goto .got_act
                end
                t0:32 += 1
            end
        .got_act:
            if act_idx:32 <s 0 then
                goto .ret_err
            end

            // Load active pane geometry into locals
            t1 = act_idx
            a4 = abi.PanePlacement.SIZE
            t1 *= a4
            addr_stack @a4, frame.panes
            a4 += t1

            t0:32 = mem32[a4 + abi.PanePlacement.pane_id]
            mem32[stack + frame.best_id] = t0:32
            movi @t0, 0x7FFFFFFFFFFFFFFF
            mem64[stack + frame.best_score] = t0

            // If only 1 pane (or zoomed), return current active pane_id
            if pcount:32 <=u 1 then
                goto .done_ret_best
            end

            t0:32 = mem32[a4 + abi.PanePlacement.rect + abi.Rect.x]
            t1:32 = mem32[a4 + abi.PanePlacement.rect + abi.Rect.w]
            mem32[stack + frame.ax0] = t0:32
            a5:32 = t0:32
            a5:32 += t1:32
            mem32[stack + frame.ax1] = a5:32
            a5:32 = t0:32
            a5:32 += t0:32
            a5:32 += t1:32
            mem32[stack + frame.acx2] = a5:32

            t0:32 = mem32[a4 + abi.PanePlacement.rect + abi.Rect.y]
            t1:32 = mem32[a4 + abi.PanePlacement.rect + abi.Rect.h]
            mem32[stack + frame.ay0] = t0:32
            a5:32 = t0:32
            a5:32 += t1:32
            mem32[stack + frame.ay1] = a5:32
            a5:32 = t0:32
            a5:32 += t0:32
            a5:32 += t1:32
            mem32[stack + frame.acy2] = a5:32

            // Evaluate every other leaf
            cand_i:32 = 0
            while cand_i:32 <u pcount:32 do
                if cand_i:32 == act_idx:32 then
                    goto .cand_next
                end

                // a4 = &panes[cand_i]
                t1 = cand_i
                a4 = abi.PanePlacement.SIZE
                t1 *= a4
                addr_stack @a4, frame.panes
                a4 += t1

                // Candidate bounds and doubled center:
                // a1 = cx0, a2 = cy0, a3 = cx1, a5 = cy1, t0 = ccx2, t1 = ccy2
                a1:32 = mem32[a4 + abi.PanePlacement.rect + abi.Rect.x]
                t0:32 = mem32[a4 + abi.PanePlacement.rect + abi.Rect.w]
                a3:32 = a1:32
                a3:32 += t0:32
                t0:32 += a1:32
                t0:32 += a1:32              // t0 = ccx2

                a2:32 = mem32[a4 + abi.PanePlacement.rect + abi.Rect.y]
                t1:32 = mem32[a4 + abi.PanePlacement.rect + abi.Rect.h]
                a5:32 = a2:32
                a5:32 += t1:32
                t1:32 += a2:32
                t1:32 += a2:32              // t1 = ccy2

                if dir:32 == abi.DIR_LEFT then
                    // Require ccx2 < acx2
                    res:32 = mem32[stack + frame.acx2]
                    res:32 -= t0:32
                    if res:32 <=s 0 then
                        goto .cand_next
                    end
                    // secondary = |ccy2 - acy2|
                    t0:32 = mem32[stack + frame.acy2]
                    t1:32 -= t0:32
                    if t1:32 <s 0 then
                        t1:32 = -t1:32
                    end
                    res:32 += t1:32
                    res = sext32(res)
                    // Check Y overlap: cy0 < ay1 && ay0 < cy1
                    t0:32 = mem32[stack + frame.ay1]
                    if a2:32 >=s t0:32 then
                        goto .no_ov
                    end
                    t0:32 = mem32[stack + frame.ay0]
                    if t0:32 >=s a5:32 then
                        goto .no_ov
                    end
                    goto .cmp_best
                elseif dir:32 == abi.DIR_RIGHT then
                    // Require ccx2 > acx2
                    res:32 = t0:32
                    t0:32 = mem32[stack + frame.acx2]
                    res:32 -= t0:32
                    if res:32 <=s 0 then
                        goto .cand_next
                    end
                    t0:32 = mem32[stack + frame.acy2]
                    t1:32 -= t0:32
                    if t1:32 <s 0 then
                        t1:32 = -t1:32
                    end
                    res:32 += t1:32
                    res = sext32(res)
                    t0:32 = mem32[stack + frame.ay1]
                    if a2:32 >=s t0:32 then
                        goto .no_ov
                    end
                    t0:32 = mem32[stack + frame.ay0]
                    if t0:32 >=s a5:32 then
                        goto .no_ov
                    end
                    goto .cmp_best
                elseif dir:32 == abi.DIR_UP then
                    // Require ccy2 < acy2
                    res:32 = mem32[stack + frame.acy2]
                    res:32 -= t1:32
                    if res:32 <=s 0 then
                        goto .cand_next
                    end
                    // secondary = |ccx2 - acx2|
                    t1:32 = mem32[stack + frame.acx2]
                    t0:32 -= t1:32
                    if t0:32 <s 0 then
                        t0:32 = -t0:32
                    end
                    res:32 += t0:32
                    res = sext32(res)
                    // Check X overlap: cx0 < ax1 && ax0 < cx1
                    t0:32 = mem32[stack + frame.ax1]
                    if a1:32 >=s t0:32 then
                        goto .no_ov
                    end
                    t0:32 = mem32[stack + frame.ax0]
                    if t0:32 >=s a3:32 then
                        goto .no_ov
                    end
                    goto .cmp_best
                elseif dir:32 == abi.DIR_DOWN then
                    // Require ccy2 > acy2
                    res:32 = t1:32
                    t1:32 = mem32[stack + frame.acy2]
                    res:32 -= t1:32
                    if res:32 <=s 0 then
                        goto .cand_next
                    end
                    t1:32 = mem32[stack + frame.acx2]
                    t0:32 -= t1:32
                    if t0:32 <s 0 then
                        t0:32 = -t0:32
                    end
                    res:32 += t0:32
                    res = sext32(res)
                    t0:32 = mem32[stack + frame.ax1]
                    if a1:32 >=s t0:32 then
                        goto .no_ov
                    end
                    t0:32 = mem32[stack + frame.ax0]
                    if t0:32 >=s a3:32 then
                        goto .no_ov
                    end
                    goto .cmp_best
                else
                    goto .cand_next
                end

            .no_ov:
                movi @t0, 0x40000000
                res += t0
            .cmp_best:
                t0 = mem64[stack + frame.best_score]
                if res <s t0 then
                    mem64[stack + frame.best_score] = res
                    t1:32 = mem32[a4 + abi.PanePlacement.pane_id]
                    mem32[stack + frame.best_id] = t1:32
                end

            .cand_next:
                cand_i:32 += 1
            end

            // Apply best
            a0 = state
            a1:32 = mem32[stack + frame.best_id]
            invoke layout_set_active_pane
        .done_ret_best:
            res:32 = mem32[stack + frame.best_id]
            goto .done

        .ret_err:
            res:32 = -1
        .done:
        end
        ret
    end

// 15. layout_resize_active(arg0=LayoutState*, arg1=dir_u32, arg2=delta_permille_i32)
layout_resize_active:
    do
        let state @ abi.arg0, dir @ abi.arg1, delta @ abi.arg2
        let target_axis @ abi.arg3, tab @ abi.arg4, cur @ abi.arg5
        let t0 @ abi.t0, t1 @ abi.t1

        if state == 0 then
            ret
        end
        t0:32 = mem32[state + LayoutState.tab_count]
        if t0:32 == 0 then
            ret
        end
        t1:32 = mem32[state + LayoutState.active_tab]
        if t1:32 >=u t0:32 then
            ret
        end

        if dir:32 == abi.DIR_LEFT then
            target_axis:32 = abi.SPLIT_LEFT_RIGHT
            delta:32 = -delta:32
        elseif dir:32 == abi.DIR_RIGHT then
            target_axis:32 = abi.SPLIT_LEFT_RIGHT
        elseif dir:32 == abi.DIR_UP then
            target_axis:32 = abi.SPLIT_TOP_BOTTOM
            delta:32 = -delta:32
        elseif dir:32 == abi.DIR_DOWN then
            target_axis:32 = abi.SPLIT_TOP_BOTTOM
        else
            ret
        end

        t0 = TabState.SIZE
        tab = t1
        tab *= t0
        tab += LayoutState.tabs
        tab += state

        cur:32 = mem32[tab + TabState.active_node]
        if cur:32 >=u abi.MAX_NODES_PER_TAB then
            ret
        end

    .walk:
        t0 = cur
        t0 <<= 4
        t0 += TabState.nodes
        t0 += tab
        cur = smem8[t0 + SplitNode.parent]
        if cur:32 <s 0 then
            ret
        end
        if cur:32 >=u abi.MAX_NODES_PER_TAB then
            ret
        end
        t0 = cur
        t0 <<= 4
        t0 += TabState.nodes
        t0 += tab
        t1:32 = mem8[t0 + SplitNode.used]
        if t1:32 ~= NODE_SPLIT then
            goto .walk
        end
        t1:32 = mem8[t0 + SplitNode.axis]
        if t1:32 ~= target_axis:32 then
            goto .walk
        end
        t1:32 = mem16[t0 + SplitNode.ratio]
        t1:32 += delta:32
        if t1:32 <s RATIO_MIN then
            t1:32 = RATIO_MIN
        end
        if t1:32 >s RATIO_MAX then
            t1:32 = RATIO_MAX
        end
        mem16[t0 + SplitNode.ratio] = t1:32
        ret
    end

// 16. layout_compute_tabs(arg0=LayoutState*, arg1=win_w_u32, arg2=abi.TabPlacement* out, arg3=max_out) -> ret0=count
// Unified flat tab strip shared across Windows, macOS, GNOME, and KDE!
// Quiet single-tab mode (returns 0) when tab_count == 1 unless TAB_VIS_ALWAYS / TAB_VIS_COMPACT.
layout_compute_tabs:
    do
        let state @ abi.arg0, win_w @ abi.arg1, out_in @ abi.arg2, max_out @ abi.arg3
        let tab_count @ abi.arg4, step @ abi.arg5, tab_y @ abi.t0, tab_h @ abi.t1
        let q @ abi.ret0
        let out @ abi.s0, active_tab @ abi.s1, left_x @ abi.s2, right_res @ abi.s3
        let dpi_s @ abi.s4, st_s @ abi.s5
        let cur_x @ abi.arg1, i @ abi.arg2, limit @ abi.arg3, tab_w @ abi.arg4

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, locals(win_w_s: u32, cnt_s: u32, lim_s: u32, hdr_h: u32, min_w: u32, max_w: u32), align 16
            if state == 0 then
                goto .ret_zero
            end
            if out_in == 0 then
                goto .ret_zero
            end
            if max_out:32 <=s 0 then
                goto .ret_zero
            end

            st_s = state
            out = out_in
            mem32[stack + frame.win_w_s] = win_w:32
            tab_count:32 = mem32[st_s + LayoutState.tab_count]
            if tab_count:32 == 0 then
                goto .ret_zero
            end
            mem32[stack + frame.cnt_s] = tab_count:32

            // Quiet single-tab mode unless TAB_VIS_ALWAYS or TAB_VIS_COMPACT
            q:32 = mem32[st_s + LayoutState.ui_flags]
            q:32 &= abi.UI_TAB_VIS_MASK
            q:32 >>= abi.UI_TAB_VIS_SHIFT
            if tab_count:32 <=u 1 then
                if q:32 == abi.TAB_VIS_AUTO then
                    goto .ret_zero
                end
                if q:32 == abi.TAB_VIS_PD then
                    goto .ret_zero
                end
            end

            active_tab:32 = mem32[st_s + LayoutState.active_tab]
            limit:32 = max_out:32
            if tab_count:32 <u limit:32 then
                limit:32 = tab_count:32
            end
            mem32[stack + frame.lim_s] = limit:32

            // Resolve DPI & unified header height
            state = st_s
            invoke _lay_dpi
            dpi_s:32 = q:32
            state = st_s
            invoke layout_header_h
            mem32[stack + frame.hdr_h] = q:32

            // Platform-aware leading & trailing chrome insets
            tab_y:32 = mem32[st_s + LayoutState.ui_style]
            if tab_y:32 == abi.STYLE_MACOS then
                left_x:32 = abi.TRAFFIC_LIGHT_W
                right_res:32 = 10 + 136 + 44        // right margin + 4 top tools + '+' & drag guard
            elseif tab_y:32 == abi.STYLE_GNOME then
                left_x:32 = 8
                right_res:32 = abi.GNOME_ZONE_W + 136 + 44
            elseif tab_y:32 == abi.STYLE_KDE then
                left_x:32 = 8
                right_res:32 = abi.KDE_ZONE_W + 136 + 44
            else
                left_x:32 = 8
                right_res:32 = abi.METRO_ZONE_W + 136 + 44
            end

            state:32 = left_x:32
            win_w:32 = dpi_s:32
            invoke _lay_dp
            left_x:32 = q:32
            state:32 = right_res:32
            win_w:32 = dpi_s:32
            invoke _lay_dp
            right_res:32 = q:32
            state:32 = 96
            win_w:32 = dpi_s:32
            invoke _lay_dp
            mem32[stack + frame.min_w] = q:32
            state:32 = 210
            win_w:32 = dpi_s:32
            invoke _lay_dp
            mem32[stack + frame.max_w] = q:32

            win_w:32 = mem32[stack + frame.win_w_s]
            tab_count:32 = mem32[stack + frame.cnt_s]
            tab_y:32 = left_x:32
            tab_y:32 += right_res:32
            if win_w:32 <=u tab_y:32 then
                goto .ret_zero
            end
            q:32 = win_w:32
            q:32 -= tab_y:32
            if_arch x86
                xor edx, edx
                div @tab_count:32
            elseif_arch aarch64
                udiv @q:32, @q:32, @tab_count:32
            end
            tab_h:32 = mem32[stack + frame.min_w]
            if q:32 <s tab_h:32 then
                q:32 = tab_h:32
            end
            tab_h:32 = mem32[stack + frame.max_w]
            if q:32 >s tab_h:32 then
                q:32 = tab_h:32
            end
            tab_w:32 = q:32
            cur_x:32 = left_x:32
            tab_y:32 = 0
            tab_h:32 = mem32[stack + frame.hdr_h]
            tab_h:32 -= 1                           // leave 1 physical px for bottom hairline
            step:32 = tab_w:32
            limit:32 = mem32[stack + frame.lim_s]

            i:32 = 0
            while i:32 <u limit:32 do
                mem32[out + abi.TabPlacement.tab_idx] = i:32
                if i:32 == active_tab:32 then
                    q:32 = 1
                else
                    q:32 = 0
                end
                mem32[out + abi.TabPlacement.is_active] = q:32
                mem32[out + abi.TabPlacement.rect + abi.Rect.x] = cur_x:32
                mem32[out + abi.TabPlacement.rect + abi.Rect.y] = tab_y:32
                mem32[out + abi.TabPlacement.rect + abi.Rect.w] = tab_w:32
                mem32[out + abi.TabPlacement.rect + abi.Rect.h] = tab_h:32

                cur_x:32 += step:32
                out += abi.TabPlacement.SIZE
                i:32 += 1
            end
            q:32 = limit:32
            goto .done

        .ret_zero:
            q:32 = 0
        .done:
        end
        ret
    end

// 16b. layout_new_tab_btn_rect(arg0=LayoutState*, arg1=win_w_u32, arg2=abi.Rect* out)
// Places '+' immediately after the last visible tab, or at leading inset in quiet 1-tab mode.
layout_new_tab_btn_rect:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0
        let st @ abi.s0, win_w @ abi.s1, out @ abi.s2, dpi_s @ abi.s3, btn_x @ abi.s4

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, locals(tabs: abi.TabPlacement[abi.MAX_TABS], guard_x: i32), align 16
            if a2 == 0 then
                goto .done
            end
            st = a0
            win_w:32 = a1:32
            out = a2

            dpi_s:32 = 96
            if st ~= 0 then
                a0 = st
                invoke _lay_dpi
                dpi_s:32 = res:32
            end

            // Compute visible tabs to place '+' right after the last tab
            res:32 = 0
            if st ~= 0 then
                a0 = st
                a1:32 = win_w:32
                addr_stack @a2, frame.tabs
                a3:32 = abi.MAX_TABS
                invoke layout_compute_tabs
            end

            if res:32 ~= 0 then
                t0:32 = res:32
                t0:32 -= 1
                t1 = abi.TabPlacement.SIZE
                t0 *= t1
                addr_stack @t1, frame.tabs
                t0 += t1
                btn_x:32 = mem32[t0 + abi.TabPlacement.rect + abi.Rect.x]
                t1:32 = mem32[t0 + abi.TabPlacement.rect + abi.Rect.w]
                btn_x:32 += t1:32
                a0:32 = 6
                a1:32 = dpi_s:32
                invoke _lay_dp
                btn_x:32 += res:32
            else
                // Quiet 1-tab mode: place '+' neatly on the leading edge
                a0:32 = 10
                if st ~= 0 then
                    t0:32 = mem32[st + LayoutState.ui_style]
                    if t0:32 == abi.STYLE_MACOS then
                        a0:32 = abi.TRAFFIC_LIGHT_W
                    end
                end
                a1:32 = dpi_s:32
                invoke _lay_dp
                btn_x:32 = res:32
            end

            // Clamp against left edge of right toolbar cluster
            a0 = st
            a1:32 = win_w:32
            a2:32 = 0
            addr_stack @a3, frame.tabs
            invoke layout_top_tool_rect
            addr_stack @t0, frame.tabs
            t1:32 = mem32[t0 + abi.Rect.x]
            a0:32 = 34
            a1:32 = dpi_s:32
            invoke _lay_dp
            t1:32 -= res:32
            if t1:32 <s 0 then
                t1:32 = 0
            end
            if btn_x:32 >s t1:32 then
                btn_x:32 = t1:32
            end
            mem32[out + abi.Rect.x] = btn_x:32

            a0:32 = abi.TOP_TOOL_BTN_W
            a1:32 = dpi_s:32
            invoke _lay_dp
            mem32[out + abi.Rect.w] = res:32
            mem32[out + abi.Rect.h] = res:32

            a0 = st
            invoke layout_header_h
            t0:32 = mem32[out + abi.Rect.h]
            res:32 -= t0:32
            res:32 >>= 1
            mem32[out + abi.Rect.y] = res:32
        .done:
        end
        ret
    end

// 16c. layout_top_tool_rect(arg0=LayoutState*, arg1=win_w_u32, arg2=slot_0_3, arg3=abi.Rect* out)
// Right-side unified top bar action buttons: 0=Split-V, 1=Split-H, 2=Zoom, 3=Settings.
layout_top_tool_rect:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0
        let st @ abi.s0, win_w @ abi.s1, slot @ abi.s2, out @ abi.s3, dpi_s @ abi.s4

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, align 16
            if a3 == 0 then
                goto .done
            end
            st = a0
            win_w:32 = a1:32
            slot:32 = a2:32
            out = a3

            dpi_s:32 = 96
            if st ~= 0 then
                a0 = st
                invoke _lay_dpi
                dpi_s:32 = res:32
            end

            // Right window-control width in dp (reclaimed to 10dp when controls hidden)
            t0:32 = abi.METRO_ZONE_W
            if st ~= 0 then
                t1:32 = mem32[st + LayoutState.ui_flags]
                t1:32 &= abi.UI_FLAG_WIN_METRO
                if t1:32 ~= 0 then
                    t0:32 = 10
                else
                    t1:32 = mem32[st + LayoutState.ui_style]
                    if t1:32 == abi.STYLE_MACOS then
                        t0:32 = 10
                    elseif t1:32 == abi.STYLE_GNOME then
                        t0:32 = abi.GNOME_ZONE_W
                    elseif t1:32 == abi.STYLE_KDE then
                        t0:32 = abi.KDE_ZONE_W
                    end
                end
            end

            // Distance from right window edge in dp: win_ctrl_dp + 8 + (3 - slot) * 32 + 28
            t1:32 = 3
            t1:32 -= slot:32
            t1:32 <<= 5                             // * 32dp (28dp btn + 4dp gap)
            a0:32 = t0:32
            a0:32 += 36                             // 8dp gap + 28dp button width
            a0:32 += t1:32
            a1:32 = dpi_s:32
            invoke _lay_dp
            t0:32 = win_w:32
            t0:32 -= res:32
            if t0:32 <s 0 then
                t0:32 = 0
            end
            mem32[out + abi.Rect.x] = t0:32

            a0:32 = abi.TOP_TOOL_BTN_W
            a1:32 = dpi_s:32
            invoke _lay_dp
            mem32[out + abi.Rect.w] = res:32
            mem32[out + abi.Rect.h] = res:32

            a0 = st
            invoke layout_header_h
            t0:32 = mem32[out + abi.Rect.h]
            res:32 -= t0:32
            res:32 >>= 1
            mem32[out + abi.Rect.y] = res:32
        .done:
        end
        ret
    end

// 16d. layout_settings_btn_rect(arg0=LayoutState*, arg1=win_w_u32, arg2=abi.Rect* out)
layout_settings_btn_rect:
    do
        let a2 @ abi.arg2, a3 @ abi.arg3
        frame save abi.lr, align 16
            a3 = a2
            a2:32 = 3
            invoke layout_top_tool_rect
        end
        ret
    end

// 17. layout_hit_test(arg0=LayoutState*, arg1=px_i32, arg2=py_i32, arg3=abi.Rect* content_rect, arg4=out_id_u32*) -> ret0=abi.HIT_*
layout_hit_test:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let a4 @ abi.arg4, a5 @ abi.arg5, t0 @ abi.t0, t1 @ abi.t1
        let res @ abi.ret0
        let state @ abi.s0, px @ abi.s1, py @ abi.s2, crect @ abi.s3, out_id @ abi.s4

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, locals(buf: abi.PanePlacement[abi.MAX_LEAVES_TAB], dpi_s: u32, hdr_h: u32, close_w: u32), align 16
            state = a0
            px:32 = a1:32
            py:32 = a2:32
            crect = a3
            out_id = a4

            if out_id ~= 0 then
                t0:32 = 0
                mem32[out_id] = t0:32
            end

            if state == 0 then
                goto .hit_none
            end
            if crect == 0 then
                goto .hit_none
            end
            if py:32 <s 0 then
                goto .hit_none
            end

            a0 = state
            invoke _lay_dpi
            mem32[stack + frame.dpi_s] = res:32
            a0 = state
            invoke layout_header_h
            mem32[stack + frame.hdr_h] = res:32

            if py:32 >=s res:32 then
                goto .test_panes
            end

            a0:32 = TAB_CLOSE_W
            a1:32 = mem32[stack + frame.dpi_s]
            invoke _lay_dp
            mem32[stack + frame.close_w] = res:32

            // In top unified header bar: win_w = content_rect.x + content_rect.w
            a1:32 = mem32[crect + abi.Rect.x]
            t0:32 = mem32[crect + abi.Rect.w]
            a1:32 += t0:32                  // a1 = win_w
            if px:32 <s 0 then
                goto .hit_none
            end
            if px:32 >=s a1:32 then
                goto .hit_none
            end

            // 1. Check platform-native window controls (Windows / macOS / GNOME / KDE) unless hidden
            t0:32 = mem32[state + LayoutState.ui_flags]
            t0:32 &= abi.UI_FLAG_WIN_METRO
            if t0:32 ~= 0 then
                goto .chk_top_tools
            end
            t0:32 = mem32[state + LayoutState.ui_style]
            if t0:32 == abi.STYLE_MACOS then
                // macOS left traffic lights: logical x=[10..26], [30..46], [50..66], centered vertically
                t0:32 = py:32
                t1:32 = 96
                t0:32 *= t1:32
                a5:32 = mem32[stack + frame.dpi_s]
                res:32 = t0:32
                if_arch x86
                    xor edx, edx
                    div @a5:32
                elseif_arch aarch64
                    udiv @res:32, @t0:32, @a5:32
                end
                t0:32 = res:32
                if t0:32 >=s 9 then
                    if t0:32 <=s 29 then
                        t0:32 = px:32
                        t1:32 = 96
                        t0:32 *= t1:32
                        res:32 = t0:32
                        if_arch x86
                            xor edx, edx
                            div @a5:32
                        elseif_arch aarch64
                            udiv @res:32, @t0:32, @a5:32
                        end
                        t0:32 = res:32
                        if t0:32 >=s 10 then
                            if t0:32 <=s 26 then
                                res:32 = abi.HIT_WIN_CLOSE
                                goto .done
                            end
                        end
                        if t0:32 >=s 30 then
                            if t0:32 <=s 46 then
                                res:32 = abi.HIT_WIN_MIN
                                goto .done
                            end
                        end
                        if t0:32 >=s 50 then
                            if t0:32 <=s 66 then
                                res:32 = abi.HIT_WIN_MAX
                                goto .done
                            end
                        end
                    end
                end
            elseif t0:32 == abi.STYLE_GNOME then
                // GNOME / Adwaita right circular buttons: 3x24dp, 8dp gap, 10dp right margin
                a1:32 = mem32[crect + abi.Rect.x]
                t1:32 = mem32[crect + abi.Rect.w]
                a1:32 += t1:32              // win_w
                t0:32 = a1:32
                t0:32 -= px:32              // dist from right in phys px
                t1:32 = 96
                t0:32 *= t1:32
                a5:32 = mem32[stack + frame.dpi_s]
                res:32 = t0:32
                if_arch x86
                    xor edx, edx
                    div @a5:32
                elseif_arch aarch64
                    udiv @res:32, @t0:32, @a5:32
                end
                t0:32 = res:32              // dist from right in dp
                if t0:32 >=s 10 then
                    if t0:32 <=s 34 then
                        res:32 = abi.HIT_WIN_CLOSE
                        goto .done
                    end
                end
                if t0:32 >=s 42 then
                    if t0:32 <=s 66 then
                        res:32 = abi.HIT_WIN_MAX
                        goto .done
                    end
                end
                if t0:32 >=s 74 then
                    if t0:32 <=s 98 then
                        res:32 = abi.HIT_WIN_MIN
                        goto .done
                    end
                end
            elseif t0:32 == abi.STYLE_KDE then
                // KDE / Breeze right circular outlined buttons: 3x22dp, 6dp gap, 10dp right margin
                a1:32 = mem32[crect + abi.Rect.x]
                t1:32 = mem32[crect + abi.Rect.w]
                a1:32 += t1:32
                t0:32 = a1:32
                t0:32 -= px:32
                t1:32 = 96
                t0:32 *= t1:32
                a5:32 = mem32[stack + frame.dpi_s]
                res:32 = t0:32
                if_arch x86
                    xor edx, edx
                    div @a5:32
                elseif_arch aarch64
                    udiv @res:32, @t0:32, @a5:32
                end
                t0:32 = res:32
                if t0:32 >=s 10 then
                    if t0:32 <=s 32 then
                        res:32 = abi.HIT_WIN_CLOSE
                        goto .done
                    end
                end
                if t0:32 >=s 38 then
                    if t0:32 <=s 60 then
                        res:32 = abi.HIT_WIN_MAX
                        goto .done
                    end
                end
                if t0:32 >=s 66 then
                    if t0:32 <=s 88 then
                        res:32 = abi.HIT_WIN_MIN
                        goto .done
                    end
                end
            else
                // STYLE_WINDOWS: 3 flush-right 46dp caption tiles
                a0:32 = abi.METRO_BTN_W
                a1:32 = mem32[stack + frame.dpi_s]
                invoke _lay_dp
                t0:32 = res:32
                a1:32 = mem32[crect + abi.Rect.x]
                t1:32 = mem32[crect + abi.Rect.w]
                a1:32 += t1:32
                t1:32 = a1:32
                t1:32 -= t0:32
                if px:32 >=s t1:32 then
                    res:32 = abi.HIT_WIN_CLOSE
                    goto .done
                end
                t1:32 -= t0:32
                if px:32 >=s t1:32 then
                    res:32 = abi.HIT_WIN_MAX
                    goto .done
                end
                t1:32 -= t0:32
                if px:32 >=s t1:32 then
                    res:32 = abi.HIT_WIN_MIN
                    goto .done
                end
            end

            // 1b. Check right-side top toolbar cluster (0=Split-V, 1=Split-H, 2=Zoom, 3=Settings)
        .chk_top_tools:
            a2:32 = 0
            while a2:32 <u 4 do
                // Skip Settings button if UI_FLAG_SETTINGS_BTN is clear
                if a2:32 == 3 then
                    t0:32 = mem32[state + LayoutState.ui_flags]
                    t0:32 &= abi.UI_FLAG_SETTINGS_BTN
                    if t0:32 == 0 then
                        goto .top_tool_nx
                    end
                end
                mem32[stack + frame.hdr_h] = a2:32
                a0 = state
                a1:32 = mem32[crect + abi.Rect.x]
                t0:32 = mem32[crect + abi.Rect.w]
                a1:32 += t0:32
                addr_stack @a3, frame.buf
                invoke layout_top_tool_rect
                addr_stack @a4, frame.buf
                a2:32 = mem32[stack + frame.hdr_h]
                a5:32 = mem32[a4 + abi.Rect.x]
                t0:32 = mem32[a4 + abi.Rect.w]
                if px:32 >=s a5:32 then
                    a5:32 += t0:32
                    if px:32 <s a5:32 then
                        a5:32 = mem32[a4 + abi.Rect.y]
                        t0:32 = mem32[a4 + abi.Rect.h]
                        if py:32 >=s a5:32 then
                            a5:32 += t0:32
                            if py:32 <s a5:32 then
                                if a2:32 == 3 then
                                    res:32 = abi.HIT_SETTINGS
                                    goto .done
                                end
                                // Split-V / Split-H / Zoom operate on the active pane!
                                a0 = state
                                invoke layout_active_pane
                                if out_id ~= 0 then
                                    mem32[out_id] = res:32
                                end
                                a2:32 = mem32[stack + frame.hdr_h]
                                if a2:32 == 0 then
                                    res:32 = abi.HIT_PANE_SPLIT_V
                                elseif a2:32 == 1 then
                                    res:32 = abi.HIT_PANE_SPLIT_H
                                else
                                    res:32 = abi.HIT_PANE_ZOOM
                                end
                                goto .done
                            end
                        end
                    end
                end
            .top_tool_nx:
                a2:32 += 1
            end

            // 2. Check tab rects from layout_compute_tabs (active tab first for overlapping Chrome tabs!)
            a0 = state
            a1:32 = mem32[crect + abi.Rect.x]
            t0:32 = mem32[crect + abi.Rect.w]
            a1:32 += t0:32
            addr_stack @a2, frame.buf
            a3:32 = abi.MAX_TABS
            invoke layout_compute_tabs
            a3:32 = res:32                  // count

            // Pass A: active tab first
            a2:32 = 0
            while a2:32 <u a3:32 do
                a4 = a2
                t0 = abi.TabPlacement.SIZE
                a4 *= t0
                addr_stack @t0, frame.buf
                a4 += t0
                t0:32 = mem32[a4 + abi.TabPlacement.is_active]
                if t0:32 ~= 0 then
                    a5:32 = mem32[a4 + abi.TabPlacement.rect + abi.Rect.x]
                    t0:32 = mem32[a4 + abi.TabPlacement.rect + abi.Rect.w]
                    if px:32 >=s a5:32 then
                        t1:32 = a5:32
                        t1:32 += t0:32
                        if px:32 <s t1:32 then
                            a5:32 = mem32[a4 + abi.TabPlacement.rect + abi.Rect.y]
                            t0:32 = mem32[a4 + abi.TabPlacement.rect + abi.Rect.h]
                            if py:32 >=s a5:32 then
                                a5:32 += t0:32
                                if py:32 <s a5:32 then
                                    t0:32 = mem32[a4 + abi.TabPlacement.tab_idx]
                                    if out_id ~= 0 then
                                        mem32[out_id] = t0:32
                                    end
                                    t0:32 = mem32[stack + frame.close_w]
                                    t1:32 -= t0:32
                                    if px:32 <s t1:32 then
                                        res:32 = abi.HIT_TAB_ITEM
                                    else
                                        res:32 = abi.HIT_TAB_CLOSE
                                    end
                                    goto .done
                                end
                            end
                        end
                    end
                end
                a2:32 += 1
            end

            // Pass B: inactive tabs
            a2:32 = 0
            while a2:32 <u a3:32 do
                a4 = a2
                t0 = abi.TabPlacement.SIZE
                a4 *= t0
                addr_stack @t0, frame.buf
                a4 += t0
                t0:32 = mem32[a4 + abi.TabPlacement.is_active]
                if t0:32 == 0 then
                    a5:32 = mem32[a4 + abi.TabPlacement.rect + abi.Rect.x]
                    t0:32 = mem32[a4 + abi.TabPlacement.rect + abi.Rect.w]
                    if px:32 >=s a5:32 then
                        t1:32 = a5:32
                        t1:32 += t0:32
                        if px:32 <s t1:32 then
                            a5:32 = mem32[a4 + abi.TabPlacement.rect + abi.Rect.y]
                            t0:32 = mem32[a4 + abi.TabPlacement.rect + abi.Rect.h]
                            if py:32 >=s a5:32 then
                                a5:32 += t0:32
                                if py:32 <s a5:32 then
                                    t0:32 = mem32[a4 + abi.TabPlacement.tab_idx]
                                    if out_id ~= 0 then
                                        mem32[out_id] = t0:32
                                    end
                                    t0:32 = mem32[stack + frame.close_w]
                                    t1:32 -= t0:32
                                    if px:32 <s t1:32 then
                                        res:32 = abi.HIT_TAB_ITEM
                                    else
                                        res:32 = abi.HIT_TAB_CLOSE
                                    end
                                    goto .done
                                end
                            end
                        end
                    end
                end
                a2:32 += 1
            end

            // 3. Check '+' button rect from layout_new_tab_btn_rect
            a0 = state
            a1:32 = mem32[crect + abi.Rect.x]
            t0:32 = mem32[crect + abi.Rect.w]
            a1:32 += t0:32
            addr_stack @a2, frame.buf
            invoke layout_new_tab_btn_rect

            addr_stack @a4, frame.buf
            a5:32 = mem32[a4 + abi.Rect.x]
            t0:32 = mem32[a4 + abi.Rect.w]
            if px:32 >=s a5:32 then
                a5:32 += t0:32
                if px:32 <s a5:32 then
                    a5:32 = mem32[a4 + abi.Rect.y]
                    t0:32 = mem32[a4 + abi.Rect.h]
                    if py:32 >=s a5:32 then
                        a5:32 += t0:32
                        if py:32 <s a5:32 then
                            res:32 = abi.HIT_TAB_NEW
                            goto .done
                        end
                    end
                end
            end

            // 4. Open header space -> HIT_TITLE_DRAG
            res:32 = abi.HIT_TITLE_DRAG
            goto .done

        .test_panes:
            a0 = state
            a1 = crect
            addr_stack @a2, frame.buf
            a3:32 = abi.MAX_LEAVES_TAB
            invoke layout_compute_panes
            a3:32 = res:32                  // count
            a2:32 = 0                       // i = 0
            while a2:32 <u a3:32 do
                a4 = a2
                t0 = abi.PanePlacement.SIZE
                a4 *= t0
                addr_stack @t0, frame.buf
                a4 += t0

                a5:32 = mem32[a4 + abi.PanePlacement.rect + abi.Rect.x]
                t0:32 = mem32[a4 + abi.PanePlacement.rect + abi.Rect.w]
                if px:32 >=s a5:32 then
                    a5:32 += t0:32
                    if px:32 <s a5:32 then
                        a5:32 = mem32[a4 + abi.PanePlacement.rect + abi.Rect.y]
                        t0:32 = mem32[a4 + abi.PanePlacement.rect + abi.Rect.h]
                        if py:32 >=s a5:32 then
                            a5:32 += t0:32
                            if py:32 <s a5:32 then
                                t0:32 = mem32[a4 + abi.PanePlacement.pane_id]
                                if out_id ~= 0 then
                                    mem32[out_id] = t0:32
                                end
                                // Hit-test the 4 right-side pane header action icons ONLY when pane header is explicitly enabled
                                t0:32 = mem32[state + LayoutState.ui_flags]
                                t0:32 &= abi.UI_PANE_HDR_MASK
                                t0:32 >>= abi.UI_PANE_HDR_SHIFT
                                t1:32 = 0
                                if t0:32 == abi.PANE_HDR_ALWAYS then
                                    t1:32 = 1
                                elseif t0:32 == abi.PANE_HDR_SPLITS then
                                    if a3:32 >u 1 then
                                        t1:32 = 1
                                    end
                                end
                                if t1:32 ~= 0 then
                                    // Save pane rect.y and rect.right before calling _lay_dp
                                    a5:32 = mem32[a4 + abi.PanePlacement.rect + abi.Rect.y]
                                    t1:32 = mem32[a4 + abi.PanePlacement.rect + abi.Rect.x]
                                    t0:32 = mem32[a4 + abi.PanePlacement.rect + abi.Rect.w]
                                    t1:32 += t0:32                  // pane_right
                                    mem32[stack + frame.hdr_h] = a5:32
                                    mem32[stack + frame.close_w] = t1:32

                                    // Card/gap inset depends on UI_PANE_STYLE_MASK (Auto: 4dp Mavericks, 0dp others)
                                    t0:32 = mem32[state + LayoutState.ui_flags]
                                    t0:32 &= abi.UI_PANE_STYLE_MASK
                                    t0:32 >>= abi.UI_PANE_STYLE_SHIFT
                                    a0:32 = 0
                                    if t0:32 == abi.PANE_STYLE_CARDS then
                                        a0:32 = 4
                                    elseif t0:32 == abi.PANE_STYLE_GAPPED then
                                        a0:32 = 6
                                    elseif t0:32 == abi.PANE_STYLE_AUTO then
                                        t0:32 = mem32[state + LayoutState.ui_style]
                                        if t0:32 == abi.STYLE_MAVERICKS then
                                            a0:32 = 4
                                        end
                                    end
                                    if a0:32 ~= 0 then
                                        a1:32 = mem32[stack + frame.dpi_s]
                                        invoke _lay_dp              // card_inset = dp(inset, dpi)
                                    else
                                        res:32 = 0
                                    end

                                    t0:32 = mem32[stack + frame.hdr_h]
                                    t0:32 += res:32                 // card_y
                                    t1:32 = mem32[stack + frame.close_w]
                                    t1:32 -= res:32                 // card_right

                                    if py:32 >=s t0:32 then
                                        if px:32 <s t1:32 then
                                            // logical dy = (py - card_y) * 96 / dpi
                                            a0:32 = py:32
                                            a0:32 -= t0:32
                                            t0:32 = 96
                                            a0:32 *= t0:32
                                            a5:32 = mem32[stack + frame.dpi_s]
                                            res:32 = a0:32
                                            if_arch x86
                                                xor edx, edx
                                                div @a5:32
                                            elseif_arch aarch64
                                                udiv @res:32, @a0:32, @a5:32
                                            end
                                            if res:32 >=s 3 then
                                                if res:32 <s 28 then
                                                    // logical dx_right = (card_right - px) * 96 / dpi
                                                    a0:32 = t1:32
                                                    a0:32 -= px:32
                                                    t0:32 = 96
                                                    a0:32 *= t0:32
                                                    res:32 = a0:32
                                                    if_arch x86
                                                        xor edx, edx
                                                        div @a5:32
                                                    elseif_arch aarch64
                                                        udiv @res:32, @a0:32, @a5:32
                                                    end
                                                    if res:32 >=s 7 then
                                                        if res:32 <s 25 then
                                                            res:32 = abi.HIT_PANE_CLOSE
                                                            goto .done
                                                        elseif res:32 <s 43 then
                                                            res:32 = abi.HIT_PANE_ZOOM
                                                            goto .done
                                                        elseif res:32 <s 61 then
                                                            res:32 = abi.HIT_PANE_SPLIT_H
                                                            goto .done
                                                        elseif res:32 <s 79 then
                                                            res:32 = abi.HIT_PANE_SPLIT_V
                                                            goto .done
                                                        end
                                                    end
                                                end
                                            end
                                        end
                                    end
                                end
                                res:32 = abi.HIT_PANE
                                goto .done
                            end
                        end
                    end
                end
                a2:32 += 1
            end

        .hit_none:
            res:32 = 0                      // abi.HIT_NONE == 0
        .done:
        end
        ret
    end

// 18. layout_hit_resize_edge(arg0=px_i32, arg1=py_i32, arg2=win_w_i32, arg3=win_h_i32, arg4=win_state_u32) -> ret0=abi.EDGE_*
layout_hit_resize_edge:
    do
        let px @ abi.arg0, py @ abi.arg1, win_w @ abi.arg2, win_h @ abi.arg3
        let win_state @ abi.arg4, edge @ abi.arg5, tmp @ abi.t0, res @ abi.ret0

        edge:32 = 0
        tmp:32 = win_state:32
        tmp:32 &= abi.WIN_STATE_TILED | abi.WIN_STATE_MAXIMIZED | abi.WIN_STATE_FULLSCREEN
        if tmp:32 ~= 0 then
            res:32 = 0
            ret
        end
        tmp:32 = win_state:32
        tmp:32 &= abi.WIN_STATE_CSD
        if tmp:32 == 0 then
            res:32 = 0
            ret
        end

        if px:32 <s 0 then
            res:32 = 0
            ret
        end
        if py:32 <s 0 then
            res:32 = 0
            ret
        end
        if px:32 >=s win_w:32 then
            res:32 = 0
            ret
        end
        if py:32 >=s win_h:32 then
            res:32 = 0
            ret
        end

        if py:32 <s abi.RESIZE_BORDER then
            edge:32 |= abi.EDGE_TOP
        end
        win_h:32 -= abi.RESIZE_BORDER
        if py:32 >=s win_h:32 then
            edge:32 |= abi.EDGE_BOTTOM
        end
        if px:32 <s abi.RESIZE_BORDER then
            edge:32 |= abi.EDGE_LEFT
        end
        win_w:32 -= abi.RESIZE_BORDER
        if px:32 >=s win_w:32 then
            edge:32 |= abi.EDGE_RIGHT
        end

        res:32 = edge:32
        ret
    end

// ============================================================================
// 19. layout_tab_leaf_panes(arg0=LayoutState*, arg1=tab_idx, arg2=out_ids_u32*, arg3=max_cnt) -> ret0=count
// Collects leaf pane IDs in left-to-right / top-to-bottom DFS tree order for tab_idx.
// ============================================================================
layout_tab_leaf_panes:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let a4 @ abi.arg4, a5 @ abi.arg5, t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0
        let tab @ abi.s0, out @ abi.s1, maxc @ abi.s2, cnt @ abi.s3, top @ abi.s4

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, locals(stk: u32[abi.MAX_NODES_PER_TAB]), align 16
            cnt:32 = 0
            if a0 == 0 then
                goto .done
            end
            if a2 == 0 then
                goto .done
            end
            if a3:32 == 0 then
                goto .done
            end
            t0:32 = mem32[a0 + LayoutState.tab_count]
            if a1:32 >=u t0:32 then
                goto .done
            end
            out = a2
            maxc:32 = a3:32

            t0 = TabState.SIZE
            tab = a1
            tab *= t0
            tab += LayoutState.tabs
            tab += a0

            t0:32 = mem32[tab + TabState.root_node]
            if t0:32 >=u abi.MAX_NODES_PER_TAB then
                goto .done
            end

            addr_stack @a4, frame.stk
            mem32[a4] = t0:32
            top:32 = 1

            while top:32 ~= 0 do
                top:32 -= 1
                a5:32 = mem32[a4 + top * 4]
                if a5:32 >=u abi.MAX_NODES_PER_TAB then
                    goto .cont
                end
                t1 = a5
                t1 <<= 4
                t1 += tab
                t1 += TabState.nodes
                t0:32 = mem8[t1 + SplitNode.used]
                if t0:32 == NODE_LEAF then
                    if cnt:32 <u maxc:32 then
                        t0:32 = mem32[t1 + SplitNode.pane_id]
                        mem32[out + cnt * 4] = t0:32
                        cnt:32 += 1
                    end
                elseif t0:32 == NODE_SPLIT then
                    // Push right then left so left pops first (DFS order!)
                    t0:32 = mem8[t1 + SplitNode.right]
                    if top:32 <u abi.MAX_NODES_PER_TAB then
                        mem32[a4 + top * 4] = t0:32
                        top:32 += 1
                    end
                    t0:32 = mem8[t1 + SplitNode.left]
                    if top:32 <u abi.MAX_NODES_PER_TAB then
                        mem32[a4 + top * 4] = t0:32
                        top:32 += 1
                    end
                end
            .cont:
            end

        .done:
            res:32 = cnt:32
        end
        ret
    end

// ============================================================================
// 20. layout_short_title(arg0=src_ptr, arg1=src_len, arg2=dst_buf, arg3=dst_cap) -> ret0=out_len
// Extracts a clean, concise short label from a raw terminal title:
//   "C:\Windows\SYSTEM32\cmd.exe" -> "cmd"
//   "Claude Code - ~/code/storefront" -> "Claude Code"
//   "sky@host: ~/projects/rotom" -> "rotom"
//   "" -> "Terminal"
// Always NUL-terminates dst_buf (when dst_cap > 0).
// ============================================================================
layout_short_title:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let a4 @ abi.arg4, a5 @ abi.arg5, t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0
        let src @ abi.s0, slen @ abi.s1, dst @ abi.s2, cap @ abi.s3, st @ abi.s4, en @ abi.s5

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, align 16
            src = a0
            slen:32 = a1:32
            dst = a2
            cap:32 = a3:32

            if dst == 0 then
                res:32 = 0
                goto .done
            end
            if cap:32 == 0 then
                res:32 = 0
                goto .done
            end

            if src == 0 then
                goto .fallback
            end
            if slen:32 == 0 then
                goto .fallback
            end

            st:32 = 0
            en:32 = slen:32

            // 1. Trim leading/trailing spaces
            while st:32 <u en:32 do
                t0:32 = mem8[src + st]
                if t0:32 ~= ' ' then
                    goto .trim_r
                end
                st:32 += 1
            end
        .trim_r:
            while en:32 >u st:32 do
                t0:32 = en:32
                t0:32 -= 1
                t1:32 = mem8[src + t0]
                if t1:32 ~= ' ' then
                    goto .chk_dash
                end
                en:32 = t0:32
            end

        .chk_dash:
            if st:32 >=u en:32 then
                goto .fallback
            end
            // 2. If contains " - " (e.g. "Claude Code - ~/code/foo"), keep head before " - "
            a4:32 = st:32
        .dash_lp:
            t0:32 = a4:32
            t0:32 += 2
            if t0:32 >=u en:32 then
                goto .chk_slash
            end
            a5 = src
            a5 += a4
            t0:32 = mem8[a5 + 0]
            if t0:32 == ' ' then
                t1:32 = mem8[a5 + 1]
                if t1:32 == '-' then
                    t1:32 = mem8[a5 + 2]
                    if t1:32 == ' ' then
                        if a4:32 >u st:32 then
                            en:32 = a4:32
                            goto .chk_slash
                        end
                    end
                end
            end
            a4:32 += 1
            goto .dash_lp

        .chk_slash:
            // 3. Strip trailing '/' or '\' (keep root "/" if length 1)
            a5:32 = st:32
            a5:32 += 1
            while en:32 >u a5:32 do
                t0:32 = en:32
                t0:32 -= 1
                t1:32 = mem8[src + t0]
                if t1:32 == '/' then
                    en:32 = t0:32
                elseif t1:32 == 92 then     // '\'
                    en:32 = t0:32
                else
                    goto .find_last_sep
                end
            end

        .find_last_sep:
            // 4. Find last '/' or '\' -> basename!
            a5:32 = st:32
            a4:32 = st:32
            while a4:32 <u en:32 do
                t0:32 = mem8[src + a4]
                if t0:32 == '/' then
                    a5:32 = a4:32
                    a5:32 += 1
                elseif t0:32 == 92 then     // '\'
                    a5:32 = a4:32
                    a5:32 += 1
                end
                a4:32 += 1
            end
            if a5:32 <u en:32 then
                st:32 = a5:32
            end

            // 5. Strip case-insensitive ".exe" suffix if len > 4
            t0:32 = en:32
            t0:32 -= st:32
            if t0:32 >u 4 then
                a4:32 = en:32
                a4:32 -= 4
                a5 = src
                a5 += a4
                t0:32 = mem8[a5 + 0]
                if t0:32 == '.' then
                    t0:32 = mem8[a5 + 1]
                    t0:32 |= 0x20
                    if t0:32 == 'e' then
                        t0:32 = mem8[a5 + 2]
                        t0:32 |= 0x20
                        if t0:32 == 'x' then
                            t0:32 = mem8[a5 + 3]
                            t0:32 |= 0x20
                            if t0:32 == 'e' then
                                en:32 = a4:32
                            end
                        end
                    end
                end
            end

            // Copy [st..en) clamped to cap - 1
            a4:32 = 0
            a5:32 = cap:32
            a5:32 -= 1
            while st:32 <u en:32 do
                if a4:32 >=u a5:32 then
                    goto .term
                end
                t0:32 = mem8[src + st]
                mem8[dst + a4] = t0:32
                st:32 += 1
                a4:32 += 1
            end
            if a4:32 == 0 then
                goto .fallback
            end
            goto .term

        .fallback:
            // Write "Terminal"
            a4:32 = 0
            a5:32 = cap:32
            a5:32 -= 1
            addr.near @a0, _lay_str_term
            while a4:32 <u 8 do
                if a4:32 >=u a5:32 then
                    goto .term
                end
                t0:32 = mem8[a0 + a4]
                mem8[dst + a4] = t0:32
                a4:32 += 1
            end

        .term:
            t0:32 = 0
            mem8[dst + a4] = t0:32
            res:32 = a4:32
        .done:
        end
        ret
    end

// ============================================================================
// 21. layout_format_tab_title(arg0=mode_u32, arg1=active_short_cstr,
//                             arg2=short_ptrs_u64*, arg3=pane_cnt,
//                             arg4=out_buf, arg5=out_cap) -> ret0=out_len
// Formats smart multi-pane tab names:
//   TAB_TITLE_SMART  (0): 1 pane -> "cmd"; 2 same -> "cmd x2"; 2 diff -> "nvim | vite";
//                         3+ same -> "cmd x4"; 3+ diff -> "nvim +2"
//   TAB_TITLE_COUNT  (1): "cmd (3)"
//   TAB_TITLE_LIST   (2): up to 3 distinct names "nvim | vite | git" (+ "+K" if more)
//   TAB_TITLE_ACTIVE (3): active short name only
// ============================================================================
layout_format_tab_title:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let a4 @ abi.arg4, a5 @ abi.arg5, t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0
        let mode @ abi.s0, act @ abi.s1, ptrs @ abi.s2, pcnt @ abi.s3, out @ abi.s4, omax @ abi.s5

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, locals(pos: u32, all_same: u32, ucnt: u32, uniq: u64[4], extra: u32), align 16
            mode:32 = a0:32
            act = a1
            ptrs = a2
            pcnt:32 = a3:32
            out = a4
            omax:32 = a5:32

            if out == 0 then
                res:32 = 0
                goto .done
            end
            if omax:32 == 0 then
                res:32 = 0
                goto .done
            end
            omax:32 -= 1                    // reserve NUL
            t0:32 = 0
            mem32[stack + frame.pos] = t0:32

            // Helper inline macro-like copy: single pane or TAB_TITLE_ACTIVE -> copy active_short_cstr
            if pcnt:32 <=u 1 then
                goto .copy_act_only
            end
            if mode:32 == abi.TAB_TITLE_ACTIVE then
                goto .copy_act_only
            end
            if mode:32 == abi.TAB_TITLE_COUNT then
                goto .do_count
            end
            if mode:32 == abi.TAB_TITLE_LIST then
                goto .do_list
            end

            // ---- TAB_TITLE_SMART (0) ----
            // Check if all pane short titles equal ptrs[0]
            t0:32 = 1
            mem32[stack + frame.all_same] = t0:32
            if ptrs == 0 then
                t0:32 = 0
                mem32[stack + frame.all_same] = t0:32
            else
                a0 = mem64[ptrs + 0]
                a1:32 = 1
                while a1:32 <u pcnt:32 do
                    a2 = mem64[ptrs + a1 * 8]
                    // Compare cstr a0 vs a2
                    a3:32 = 0
                .cmp_lp:
                    t0:32 = mem8[a0 + a3]
                    t1:32 = mem8[a2 + a3]
                    if t0:32 ~= t1:32 then
                        t0:32 = 0
                        mem32[stack + frame.all_same] = t0:32
                        goto .smart_after_cmp
                    end
                    if t0:32 == 0 then
                        goto .cmp_eq
                    end
                    a3:32 += 1
                    goto .cmp_lp
                .cmp_eq:
                    a1:32 += 1
                end
            end

        .smart_after_cmp:
            t0:32 = mem32[stack + frame.all_same]
            if t0:32 ~= 0 then
                // All identical -> "<name> x<N>"
                a0 = act
                a1:32 = 0
                while a1:32 <u omax:32 do
                    t0:32 = mem8[a0 + a1]
                    if t0:32 == 0 then
                        goto .same_sfx
                    end
                    mem8[out + a1] = t0:32
                    a1:32 += 1
                end
            .same_sfx:
                t1:32 = a1:32
                t1:32 += 2
                if t1:32 <=u omax:32 then
                    t0:32 = ' '
                    mem8[out + a1] = t0:32
                    a1:32 += 1
                    t0:32 = 'x'
                    mem8[out + a1] = t0:32
                    a1:32 += 1
                end
                // Append pcnt (1..16)
                if pcnt:32 >=u 10 then
                    if a1:32 <u omax:32 then
                        t0:32 = '1'
                        mem8[out + a1] = t0:32
                        a1:32 += 1
                    end
                    t0:32 = pcnt:32
                    t0:32 -= 10
                    t0:32 += '0'
                else
                    t0:32 = pcnt:32
                    t0:32 += '0'
                end
                if a1:32 <u omax:32 then
                    mem8[out + a1] = t0:32
                    a1:32 += 1
                end
                mem32[stack + frame.pos] = a1:32
                goto .term
            end

            // Distinct panes! If exactly 2 panes -> "<p0> | <p1>"
            if pcnt:32 == 2 then
                if ptrs ~= 0 then
                    a1:32 = 0
                    a0 = mem64[ptrs + 0]
                    a2:32 = 0
                    while a2:32 <u 14 do
                        if a1:32 >=u omax:32 then
                            goto .term_a1
                        end
                        t0:32 = mem8[a0 + a2]
                        if t0:32 == 0 then
                            goto .two_sep
                        end
                        mem8[out + a1] = t0:32
                        a1:32 += 1
                        a2:32 += 1
                    end
                .two_sep:
                    t1:32 = a1:32
                    t1:32 += 3
                    if t1:32 <=u omax:32 then
                        t0:32 = ' '
                        mem8[out + a1] = t0:32
                        a1:32 += 1
                        t0:32 = '|'
                        mem8[out + a1] = t0:32
                        a1:32 += 1
                        t0:32 = ' '
                        mem8[out + a1] = t0:32
                        a1:32 += 1
                    end
                    a0 = mem64[ptrs + 8]
                    a2:32 = 0
                    while a2:32 <u 14 do
                        if a1:32 >=u omax:32 then
                            goto .term_a1
                        end
                        t0:32 = mem8[a0 + a2]
                        if t0:32 == 0 then
                            goto .term_a1
                        end
                        mem8[out + a1] = t0:32
                        a1:32 += 1
                        a2:32 += 1
                    end
                .term_a1:
                    mem32[stack + frame.pos] = a1:32
                    goto .term
                end
            end

            // 3+ distinct panes -> "<active> +<N-1>"
            a0 = act
            a1:32 = 0
            while a1:32 <u omax:32 do
                t0:32 = mem8[a0 + a1]
                if t0:32 == 0 then
                    goto .plus_sfx
                end
                mem8[out + a1] = t0:32
                a1:32 += 1
            end
        .plus_sfx:
            t1:32 = a1:32
            t1:32 += 2
            if t1:32 <=u omax:32 then
                t0:32 = ' '
                mem8[out + a1] = t0:32
                a1:32 += 1
                t0:32 = '+'
                mem8[out + a1] = t0:32
                a1:32 += 1
            end
            a2:32 = pcnt:32
            a2:32 -= 1
            if a2:32 >=u 10 then
                if a1:32 <u omax:32 then
                    t0:32 = '1'
                    mem8[out + a1] = t0:32
                    a1:32 += 1
                end
                a2:32 -= 10
            end
            a2:32 += '0'
            if a1:32 <u omax:32 then
                mem8[out + a1] = a2:32
                a1:32 += 1
            end
            mem32[stack + frame.pos] = a1:32
            goto .term

        // ---- TAB_TITLE_COUNT (1): "<active> (<N>)" ----
        .do_count:
            a0 = act
            a1:32 = 0
            while a1:32 <u omax:32 do
                t0:32 = mem8[a0 + a1]
                if t0:32 == 0 then
                    goto .cnt_sfx
                end
                mem8[out + a1] = t0:32
                a1:32 += 1
            end
        .cnt_sfx:
            t1:32 = a1:32
            t1:32 += 2
            if t1:32 <=u omax:32 then
                t0:32 = ' '
                mem8[out + a1] = t0:32
                a1:32 += 1
                t0:32 = '('
                mem8[out + a1] = t0:32
                a1:32 += 1
            end
            a2:32 = pcnt:32
            if a2:32 >=u 10 then
                if a1:32 <u omax:32 then
                    t0:32 = '1'
                    mem8[out + a1] = t0:32
                    a1:32 += 1
                end
                a2:32 -= 10
            end
            a2:32 += '0'
            if a1:32 <u omax:32 then
                mem8[out + a1] = a2:32
                a1:32 += 1
            end
            if a1:32 <u omax:32 then
                t0:32 = ')'
                mem8[out + a1] = t0:32
                a1:32 += 1
            end
            mem32[stack + frame.pos] = a1:32
            goto .term

        // ---- TAB_TITLE_LIST (2): up to 3 distinct names "a | b | c" (+ " +K") ----
        .do_list:
            if ptrs == 0 then
                goto .copy_act_only
            end
            t0:32 = 0
            mem32[stack + frame.ucnt] = t0:32
            mem32[stack + frame.extra] = t0:32
            a1:32 = 0                       // pane i
            while a1:32 <u pcnt:32 do
                a0 = mem64[ptrs + a1 * 8]   // candidate cstr
                // Check if already in uniq[0..ucnt-1]
                a2:32 = 0
                a4:32 = mem32[stack + frame.ucnt]
            .dup_lp:
                if a2:32 >=u a4:32 then
                    goto .not_dup
                end
                addr_stack @a5, frame.uniq
                a5 = mem64[a5 + a2 * 8]
                a3:32 = 0
            .dcmp:
                t0:32 = mem8[a0 + a3]
                t1:32 = mem8[a5 + a3]
                if t0:32 ~= t1:32 then
                    goto .dup_nx
                end
                if t0:32 == 0 then
                    goto .list_nx           // already in list
                end
                a3:32 += 1
                goto .dcmp
            .dup_nx:
                a2:32 += 1
                goto .dup_lp
            .not_dup:
                if a4:32 <u 3 then
                    addr_stack @a5, frame.uniq
                    mem64[a5 + a4 * 8] = a0
                    a4:32 += 1
                    mem32[stack + frame.ucnt] = a4:32
                else
                    t0:32 = mem32[stack + frame.extra]
                    t0:32 += 1
                    mem32[stack + frame.extra] = t0:32
                end
            .list_nx:
                a1:32 += 1
            end

            // Emit uniq[0..ucnt-1] joined by " | "
            a1:32 = 0                       // out pos
            a2:32 = 0                       // u index
            a4:32 = mem32[stack + frame.ucnt]
            while a2:32 <u a4:32 do
                if a2:32 ~= 0 then
                    t1:32 = a1:32
                    t1:32 += 3
                    if t1:32 <=u omax:32 then
                        t0:32 = ' '
                        mem8[out + a1] = t0:32
                        a1:32 += 1
                        t0:32 = '|'
                        mem8[out + a1] = t0:32
                        a1:32 += 1
                        t0:32 = ' '
                        mem8[out + a1] = t0:32
                        a1:32 += 1
                    end
                end
                addr_stack @a5, frame.uniq
                a0 = mem64[a5 + a2 * 8]
                a3:32 = 0
                while a3:32 <u 12 do
                    if a1:32 >=u omax:32 then
                        goto .list_done_emit
                    end
                    t0:32 = mem8[a0 + a3]
                    if t0:32 == 0 then
                        goto .list_emit_nx
                    end
                    mem8[out + a1] = t0:32
                    a1:32 += 1
                    a3:32 += 1
                end
            .list_emit_nx:
                a2:32 += 1
            end
        .list_done_emit:
            a2:32 = mem32[stack + frame.extra]
            if a2:32 ~= 0 then
                t1:32 = a1:32
                t1:32 += 2
                if t1:32 <=u omax:32 then
                    t0:32 = ' '
                    mem8[out + a1] = t0:32
                    a1:32 += 1
                    t0:32 = '+'
                    mem8[out + a1] = t0:32
                    a1:32 += 1
                end
                if a2:32 >u 9 then
                    a2:32 = 9
                end
                a2:32 += '0'
                if a1:32 <u omax:32 then
                    mem8[out + a1] = a2:32
                    a1:32 += 1
                end
            end
            mem32[stack + frame.pos] = a1:32
            goto .term

        .copy_act_only:
            a1:32 = 0
            if act ~= 0 then
                while a1:32 <u omax:32 do
                    t0:32 = mem8[act + a1]
                    if t0:32 == 0 then
                        goto .act_done
                    end
                    mem8[out + a1] = t0:32
                    a1:32 += 1
                end
            end
        .act_done:
            mem32[stack + frame.pos] = a1:32

        .term:
            a1:32 = mem32[stack + frame.pos]
            t0:32 = 0
            mem8[out + a1] = t0:32
            res:32 = a1:32
        .done:
        end
        ret
    end

align 4
_lay_str_term:
    byte "Terminal", 0

end
