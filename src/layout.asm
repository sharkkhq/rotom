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
    _pad_s:     u32                         // +10508
end
assert LayoutState.SIZE == 10512
assert LayoutState.tab_count == 0
assert LayoutState.active_tab == 4
assert LayoutState.tabs == 8
assert LayoutState.ui_style == 10504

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
    stack_max 32
    stack_net 0
end

contract layout_new_tab_btn_rect
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   none
    clobbers  abi.ret0, abi.arg0, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 0
    stack_net 0
end

contract layout_hit_test
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 1344
    stack_net 0
end

contract layout_hit_resize_edge
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4
    outputs   abi.ret0
    clobbers  abi.arg2, abi.arg3, abi.arg5, abi.t0, flags
    stack_max 0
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
layout_compute_tabs:
    do
        let state @ abi.arg0, win_w @ abi.arg1, out_in @ abi.arg2, max_out @ abi.arg3
        let tab_count @ abi.arg4, step @ abi.arg5, tab_y @ abi.t0, tab_h @ abi.t1
        let q @ abi.ret0
        let out @ abi.s0, active_tab @ abi.s1
        // Loop aliases (arg1=cur_x, arg2=i, arg3=limit, arg4=tab_w)
        let cur_x @ abi.arg1, i @ abi.arg2, limit @ abi.arg3, tab_w @ abi.arg4

        frame save abi.s0, abi.s1, align 16
            if state == 0 then
                goto .ret_zero
            end
            if out_in == 0 then
                goto .ret_zero
            end
            if max_out:32 <=s 0 then
                goto .ret_zero
            end

            tab_count:32 = mem32[state + LayoutState.tab_count]
            if tab_count:32 == 0 then
                goto .ret_zero
            end

            out = out_in
            active_tab:32 = mem32[state + LayoutState.active_tab]
            // limit = min(tab_count, max_out)
            if tab_count:32 <u max_out:32 then
                limit:32 = tab_count:32
            end

            q:32 = mem32[state + LayoutState.ui_style]
            if q:32 == abi.STYLE_CLASSIC then
                goto .style_classic
            end
            if q:32 == abi.STYLE_MINIMAL then
                goto .style_minimal
            end

            // STYLE_TAHOE (0): progressive disclosure (<= 1 tab -> 0)
            if tab_count:32 <=u 1 then
                goto .ret_zero
            end
            if win_w:32 <=u abi.TRAFFIC_LIGHT_W + 6 + TAB_RIGHT_W then
                goto .ret_zero
            end
            q:32 = win_w:32
            q:32 -= abi.TRAFFIC_LIGHT_W + 6 + TAB_RIGHT_W

            // If avail < tab_count * 40, clamp avail cleanly
            tab_y:32 = tab_count:32
            tab_h:32 = 40
            tab_y:32 *= tab_h:32
            if q:32 <u tab_y:32 then
                q:32 = tab_y:32
            end

            // tab_w = (avail - (tab_count - 1) * 4) / tab_count
            tab_y:32 = tab_count:32
            tab_y:32 -= 1
            tab_y:32 <<= 2
            q:32 -= tab_y:32
            if_arch x86
                xor edx, edx
                div @tab_count:32
            elseif_arch aarch64
                udiv @q:32, @q:32, @tab_count:32
            end
            tab_w:32 = q:32
            cur_x:32 = abi.TRAFFIC_LIGHT_W + 6
            tab_y:32 = 6
            tab_h:32 = 28
            step:32 = tab_w:32
            step:32 += 4
            goto .emit_loop

        .style_classic:
            if win_w:32 <=u abi.TRAFFIC_LIGHT_W + TAB_RIGHT_W then
                goto .ret_zero
            end
            q:32 = win_w:32
            q:32 -= abi.TRAFFIC_LIGHT_W + TAB_RIGHT_W
            if_arch x86
                xor edx, edx
                div @tab_count:32
            elseif_arch aarch64
                udiv @q:32, @q:32, @tab_count:32
            end
            if q:32 <s 110 then
                q:32 = 110
            end
            if q:32 >s 220 then
                q:32 = 220
            end
            tab_w:32 = q:32
            cur_x:32 = abi.TRAFFIC_LIGHT_W
            tab_y:32 = 8
            tab_h:32 = abi.TABBAR_H - 8
            step:32 = tab_w:32
            goto .emit_loop

        .style_minimal:
            if win_w:32 <=u abi.TRAFFIC_LIGHT_W + 4 + TAB_RIGHT_W then
                goto .ret_zero
            end
            q:32 = win_w:32
            q:32 -= abi.TRAFFIC_LIGHT_W + 4 + TAB_RIGHT_W
            if_arch x86
                xor edx, edx
                div @tab_count:32
            elseif_arch aarch64
                udiv @q:32, @q:32, @tab_count:32
            end
            if q:32 <s 100 then
                q:32 = 100
            end
            if q:32 >s 190 then
                q:32 = 190
            end
            tab_w:32 = q:32
            cur_x:32 = abi.TRAFFIC_LIGHT_W + 4
            tab_y:32 = 6
            tab_h:32 = abi.TABBAR_H - 6
            step:32 = tab_w:32
            step:32 += 4

        .emit_loop:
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
layout_new_tab_btn_rect:
    do
        let state @ abi.arg0, win_w @ abi.arg1, out_in @ abi.arg2
        let tab_count @ abi.arg3, btn_x @ abi.arg4, out @ abi.arg5
        let btn_y @ abi.t0, tmp @ abi.t1, q @ abi.ret0

        out = out_in
        if out == 0 then
            ret
        end

        if state == 0 then
            goto .style_tahoe
        end
        tab_count:32 = mem32[state + LayoutState.tab_count]
        q:32 = mem32[state + LayoutState.ui_style]
        if q:32 == abi.STYLE_CLASSIC then
            goto .style_classic
        end
        if q:32 == abi.STYLE_MINIMAL then
            goto .style_minimal
        end

    .style_tahoe:
        // Trailing right edge: { x = max(0, win_w - 38), y = 6, w = 28, h = 28 }
        q:32 = win_w:32
        q:32 -= 38
        if q:32 <s 0 then
            q:32 = 0
        end
        mem32[out + abi.Rect.x] = q:32
        q:32 = 6
        mem32[out + abi.Rect.y] = q:32
        q:32 = 28
        mem32[out + abi.Rect.w] = q:32
        mem32[out + abi.Rect.h] = q:32
        ret

    .style_classic:
        btn_x:32 = abi.TRAFFIC_LIGHT_W
        if tab_count:32 ~= 0 then
            if win_w:32 >u abi.TRAFFIC_LIGHT_W + TAB_RIGHT_W then
                q:32 = win_w:32
                q:32 -= abi.TRAFFIC_LIGHT_W + TAB_RIGHT_W
                if_arch x86
                    xor edx, edx
                    div @tab_count:32
                elseif_arch aarch64
                    udiv @q:32, @q:32, @tab_count:32
                end
                if q:32 <s 110 then
                    q:32 = 110
                end
                if q:32 >s 220 then
                    q:32 = 220
                end
                q:32 *= tab_count:32
                btn_x:32 = q:32
                btn_x:32 += abi.TRAFFIC_LIGHT_W
            end
        end
        btn_x:32 += TAB_NEW_GAP
        btn_y:32 = 9
        goto .clamp_and_store

    .style_minimal:
        btn_x:32 = abi.TRAFFIC_LIGHT_W + 4
        if tab_count:32 ~= 0 then
            if win_w:32 >u abi.TRAFFIC_LIGHT_W + 4 + TAB_RIGHT_W then
                q:32 = win_w:32
                q:32 -= abi.TRAFFIC_LIGHT_W + 4 + TAB_RIGHT_W
                if_arch x86
                    xor edx, edx
                    div @tab_count:32
                elseif_arch aarch64
                    udiv @q:32, @q:32, @tab_count:32
                end
                if q:32 <s 100 then
                    q:32 = 100
                end
                if q:32 >s 190 then
                    q:32 = 190
                end
                q:32 *= tab_count:32
                tmp:32 = tab_count:32
                tmp:32 -= 1
                tmp:32 <<= 2
                q:32 += tmp:32
                btn_x:32 = q:32
                btn_x:32 += abi.TRAFFIC_LIGHT_W + 4
            end
        end
        btn_x:32 += TAB_NEW_GAP
        btn_y:32 = 7

    .clamp_and_store:
        // Clamp x + 26 <= win_w - 8  =>  x <= max(0, win_w - 34)
        q:32 = win_w:32
        q:32 -= 34
        if q:32 <s 0 then
            q:32 = 0
        end
        if btn_x:32 >s q:32 then
            btn_x:32 = q:32
        end
        mem32[out + abi.Rect.x] = btn_x:32
        mem32[out + abi.Rect.y] = btn_y:32
        q:32 = TAB_NEW_W
        mem32[out + abi.Rect.w] = q:32
        q:32 = TAB_NEW_H
        mem32[out + abi.Rect.h] = q:32
        ret
    end

// 17. layout_hit_test(arg0=LayoutState*, arg1=px_i32, arg2=py_i32, arg3=abi.Rect* content_rect, arg4=out_id_u32*) -> ret0=abi.HIT_*
layout_hit_test:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let a4 @ abi.arg4, a5 @ abi.arg5, t0 @ abi.t0, t1 @ abi.t1
        let res @ abi.ret0
        let state @ abi.s0, px @ abi.s1, py @ abi.s2, crect @ abi.s3, out_id @ abi.s4

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, locals(buf: abi.PanePlacement[abi.MAX_LEAVES_TAB]), align 16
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

            if py:32 >=s abi.TABBAR_H then
                goto .test_panes
            end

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

            // 1. Check traffic lights (py in [12, 28]; discs at x=22, 42, 62, y=20)
            if py:32 >=s 12 then
                if py:32 <=s 28 then
                    if px:32 >=s 14 then
                        if px:32 <=s 30 then
                            res:32 = abi.HIT_WIN_CLOSE
                            goto .done
                        end
                    end
                    if px:32 >=s 34 then
                        if px:32 <=s 50 then
                            res:32 = abi.HIT_WIN_MIN
                            goto .done
                        end
                    end
                    if px:32 >=s 54 then
                        if px:32 <=s 70 then
                            res:32 = abi.HIT_WIN_MAX
                            goto .done
                        end
                    end
                end
            end

            // 2. Check tab rects from layout_compute_tabs
            a0 = state
            // a1 already = win_w
            addr_stack @a2, frame.buf
            a3:32 = abi.MAX_TABS
            invoke layout_compute_tabs
            a3:32 = res:32                  // count
            a2:32 = 0                       // i = 0
            while a2:32 <u a3:32 do
                a4 = a2
                t0 = abi.TabPlacement.SIZE
                a4 *= t0
                addr_stack @t0, frame.buf
                a4 += t0

                a5:32 = mem32[a4 + abi.TabPlacement.rect + abi.Rect.x]
                t0:32 = mem32[a4 + abi.TabPlacement.rect + abi.Rect.w]
                if px:32 >=s a5:32 then
                    t1:32 = a5:32
                    t1:32 += t0:32          // t1 = right edge
                    if px:32 <s t1:32 then
                        a5:32 = mem32[a4 + abi.TabPlacement.rect + abi.Rect.y]
                        t0:32 = mem32[a4 + abi.TabPlacement.rect + abi.Rect.h]
                        if py:32 >=s a5:32 then
                            a5:32 += t0:32
                            if py:32 <s a5:32 then
                                // Hit tab! Write tab_idx to *out_id
                                t0:32 = mem32[a4 + abi.TabPlacement.tab_idx]
                                if out_id ~= 0 then
                                    mem32[out_id] = t0:32
                                end
                                // Rightmost TAB_CLOSE_W (22) pixels -> HIT_TAB_CLOSE
                                t1:32 -= TAB_CLOSE_W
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

end
