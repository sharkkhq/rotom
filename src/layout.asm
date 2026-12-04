// src/layout.asm — Pure Integer Multiplexer, Split Tree & Tab Bar Layout
// Dependencies: Layer 0 (abi.asm)
// Zero syscalls, zero PTY/screen pointers, zero recursion (bounded iterative stack).
// All routines use SysV AMD64 ABI and have machine-checkable contracts.

bits 64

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
    inputs    rdi
    outputs   none
    clobbers  rax, rcx, rdi, flags
    stack_max 0
    stack_net 0
end

contract layout_set_style
    inputs    rdi, rsi
    outputs   none
    clobbers  rax, flags
    stack_max 0
    stack_net 0
end

contract layout_add_tab
    inputs    rdi, rsi
    outputs   rax
    clobbers  rcx, rdx, r8, r9, flags
    stack_max 0
    stack_net 0
end

contract layout_split_active
    inputs    rdi, rsi, rdx
    outputs   rax
    clobbers  rcx, r8, r9, r10, r11, flags
    stack_max 0
    stack_net 0
end

contract layout_close_pane
    inputs    rdi, rsi
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 0
    stack_net 0
end

contract layout_active_pane
    inputs    rdi
    outputs   rax
    clobbers  rcx, rdx, flags
    stack_max 0
    stack_net 0
end

contract layout_set_active_pane
    inputs    rdi, rsi
    outputs   rax
    clobbers  rcx, rdx, r8, r9, r10, flags
    stack_max 0
    stack_net 0
end

contract layout_set_active_tab
    inputs    rdi, rsi
    outputs   rax
    clobbers  flags
    stack_max 0
    stack_net 0
end

contract layout_next_tab
    inputs    rdi
    outputs   none
    clobbers  rax, rcx, flags
    stack_max 0
    stack_net 0
end

contract layout_prev_tab
    inputs    rdi
    outputs   none
    clobbers  rax, rcx, flags
    stack_max 0
    stack_net 0
end

contract layout_toggle_zoom
    inputs    rdi
    outputs   none
    clobbers  rax, rcx, rdx, flags
    stack_max 0
    stack_net 0
end

contract layout_set_tab_title
    inputs    rdi, rsi, rdx, rcx
    outputs   none
    clobbers  rax, rcx, rdx, r8, r9, flags
    stack_max 0
    stack_net 0
end

contract layout_tab_title
    inputs    rdi, rsi
    outputs   rax
    clobbers  rcx, flags
    stack_max 0
    stack_net 0
end

contract layout_compute_panes
    inputs    rdi, rsi, rdx, rcx
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 832
    stack_net 0
end

contract layout_compute_dividers
    inputs    rdi, rsi, rdx, rcx
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 832
    stack_net 0
end

contract layout_focus_dir
    inputs    rdi, rsi, rdx
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 1344
    stack_net 0
end

contract layout_resize_active
    inputs    rdi, rsi, rdx
    outputs   none
    clobbers  rax, rcx, rdx, r8, r9, r10, flags
    stack_max 0
    stack_net 0
end

contract layout_compute_tabs
    inputs    rdi, rsi, rdx, rcx
    outputs   rax
    clobbers  rcx, rdx, rsi, r8, r9, r10, r11, flags
    stack_max 0
    stack_net 0
end

contract layout_new_tab_btn_rect
    inputs    rdi, rsi, rdx
    outputs   none
    clobbers  rax, rcx, rdx, r8, r9, flags
    stack_max 0
    stack_net 0
end

contract layout_hit_test
    inputs    rdi, rsi, rdx, rcx, r8
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8, r9, r10, r11, flags
    stack_max 1344
    stack_net 0
end

contract layout_hit_resize_edge
    inputs    rdi, rsi, rdx, rcx, r8
    outputs   rax
    clobbers  rcx, rdx, flags
    stack_max 0
    stack_net 0
end

// ============================================================================
// Implementation
// ============================================================================

region text, align=16

// 1. layout_init(rdi=LayoutState*)
layout_init:
    test rdi, rdi
    jz .done
    xor eax, eax
    mov ecx, LayoutState.SIZE >> 3
    rep stosq
.done:
    ret

// 1b. layout_set_style(rdi=LayoutState*, esi=style_u32)
layout_set_style:
    test rdi, rdi
    jz .done
    mov eax, esi
    cmp eax, abi.STYLE_COUNT
    jb .store
    xor eax, eax
.store:
    mov [rdi + LayoutState.ui_style], eax
.done:
    ret

// 2. layout_add_tab(rdi=LayoutState*, esi=pane_id_i32) -> eax=tab_idx (or -1 if full)
layout_add_tab:
    test rdi, rdi
    jz .full
    mov eax, [rdi + LayoutState.tab_count]
    cmp eax, abi.MAX_TABS
    jae .full

    // r8 = &state->tabs[tab_idx]
    mov ecx, eax
    imul rcx, rcx, TabState.SIZE
    lea r8, [rdi + LayoutState.tabs + rcx]

    // Zero TabState (656 bytes = 82 qwords)
    xor r9d, r9d
    mov ecx, TabState.SIZE >> 3
.zlp:
    mov [r8 + rcx * 8 - 8], r9
    sub ecx, 1
    jnz .zlp

    // Initialize tab fields
    mov dword [r8 + TabState.root_node], 0
    mov dword [r8 + TabState.active_node], 0
    mov dword [r8 + TabState.zoomed], 0
    mov dword [r8 + TabState.leaf_count], 1
    mov dword [r8 + TabState.title_len], 5

    // Default title "rotom\0"
    mov byte [r8 + TabState.title + 0], 'r'
    mov byte [r8 + TabState.title + 1], 'o'
    mov byte [r8 + TabState.title + 2], 't'
    mov byte [r8 + TabState.title + 3], 'o'
    mov byte [r8 + TabState.title + 4], 'm'
    mov byte [r8 + TabState.title + 5], 0

    // Initialize root leaf node 0
    lea r9, [r8 + TabState.nodes]
    mov byte  [r9 + SplitNode.used], NODE_LEAF
    mov byte  [r9 + SplitNode.axis], abi.SPLIT_NONE
    mov byte  [r9 + SplitNode.parent], -1
    mov byte  [r9 + SplitNode.left], -1
    mov byte  [r9 + SplitNode.right], -1
    mov word  [r9 + SplitNode.ratio], RATIO_DEFAULT
    mov dword [r9 + SplitNode.pane_id], esi

    // Update LayoutState tab_count and active_tab
    lea ecx, [eax + 1]
    mov [rdi + LayoutState.tab_count], ecx
    mov [rdi + LayoutState.active_tab], eax
    ret

.full:
    mov eax, -1
    ret

// 3. layout_split_active(rdi=LayoutState*, esi=axis_u32, edx=new_pane_id_i32) -> eax=0 or -1
layout_split_active:
    test rdi, rdi
    jz .err
    cmp esi, abi.SPLIT_LEFT_RIGHT
    je .axis_ok
    cmp esi, abi.SPLIT_TOP_BOTTOM
    jne .err
.axis_ok:
    mov eax, [rdi + LayoutState.tab_count]
    test eax, eax
    jz .err
    mov ecx, [rdi + LayoutState.active_tab]
    cmp ecx, eax
    jae .err

    // r8 = &state->tabs[active_tab]
    imul rcx, rcx, TabState.SIZE
    lea r8, [rdi + LayoutState.tabs + rcx]

    // Check leaf capacity
    mov eax, [r8 + TabState.leaf_count]
    cmp eax, abi.MAX_LEAVES_TAB
    jae .err

    // Validate active_node is a leaf
    mov eax, [r8 + TabState.active_node]
    cmp eax, abi.MAX_NODES_PER_TAB
    jae .err
    mov r9d, eax
    shl r9d, 4
    lea r9, [r8 + TabState.nodes + r9]
    cmp byte [r9 + SplitNode.used], NODE_LEAF
    jne .err

    // Find two free slots: r10d = left_idx, r11d = right_idx
    mov r10d, -1
    mov r11d, -1
    xor ecx, ecx
.scan:
    cmp ecx, abi.MAX_NODES_PER_TAB
    jae .err
    mov r9d, ecx
    shl r9d, 4
    cmp byte [r8 + TabState.nodes + r9 + SplitNode.used], NODE_FREE
    jne .scan_next
    cmp r10d, -1
    jne .got_second
    mov r10d, ecx
    jmp .scan_next
.got_second:
    mov r11d, ecx
    jmp .slots_found
.scan_next:
    add ecx, 1
    jmp .scan

.slots_found:
    // r9 = &nodes[act]
    mov ecx, eax
    shl ecx, 4
    lea r9, [r8 + TabState.nodes + rcx]

    // Save old pane_id in ecx
    mov ecx, [r9 + SplitNode.pane_id]

    // Convert nodes[act] into SPLIT node (parent remains unchanged)
    mov byte  [r9 + SplitNode.used], NODE_SPLIT
    mov byte  [r9 + SplitNode.axis], sil
    mov byte  [r9 + SplitNode.left], r10b
    mov byte  [r9 + SplitNode.right], r11b
    mov word  [r9 + SplitNode.ratio], RATIO_DEFAULT
    mov dword [r9 + SplitNode.pane_id], -1

    // Populate left child (old leaf) at r10d
    mov r9d, r10d
    shl r9d, 4
    lea r9, [r8 + TabState.nodes + r9]
    mov byte  [r9 + SplitNode.used], NODE_LEAF
    mov byte  [r9 + SplitNode.axis], abi.SPLIT_NONE
    mov byte  [r9 + SplitNode.parent], al
    mov byte  [r9 + SplitNode.left], -1
    mov byte  [r9 + SplitNode.right], -1
    mov word  [r9 + SplitNode.ratio], RATIO_DEFAULT
    mov dword [r9 + SplitNode.pane_id], ecx

    // Populate right child (new leaf) at r11d
    mov r9d, r11d
    shl r9d, 4
    lea r9, [r8 + TabState.nodes + r9]
    mov byte  [r9 + SplitNode.used], NODE_LEAF
    mov byte  [r9 + SplitNode.axis], abi.SPLIT_NONE
    mov byte  [r9 + SplitNode.parent], al
    mov byte  [r9 + SplitNode.left], -1
    mov byte  [r9 + SplitNode.right], -1
    mov word  [r9 + SplitNode.ratio], RATIO_DEFAULT
    mov dword [r9 + SplitNode.pane_id], edx

    // Update tab metadata
    mov [r8 + TabState.active_node], r11d
    add dword [r8 + TabState.leaf_count], 1
    mov dword [r8 + TabState.zoomed], 0
    xor eax, eax
    ret

.err:
    mov eax, -1
    ret

// 4. layout_close_pane(rdi=LayoutState*, esi=pane_id_i32) -> eax=remaining_tab_count (or -1)
layout_close_pane:
    test rdi, rdi
    jz .not_found
    mov r10d, [rdi + LayoutState.tab_count]
    test r10d, r10d
    jz .not_found

    // Search tabs t = 0..tab_count-1 (r8d) and nodes n = 0..MAX_NODES_PER_TAB-1 (r9d)
    xor r8d, r8d
.tab_lp:
    cmp r8d, r10d
    jae .not_found
    mov rcx, r8
    imul rcx, rcx, TabState.SIZE
    lea r11, [rdi + LayoutState.tabs + rcx]
    xor r9d, r9d
.node_lp:
    cmp r9d, abi.MAX_NODES_PER_TAB
    jae .next_tab
    mov ecx, r9d
    shl ecx, 4
    cmp byte [r11 + TabState.nodes + rcx + SplitNode.used], NODE_LEAF
    jne .next_node
    cmp dword [r11 + TabState.nodes + rcx + SplitNode.pane_id], esi
    je .found
.next_node:
    add r9d, 1
    jmp .node_lp
.next_tab:
    add r8d, 1
    jmp .tab_lp

.found:
    // r8d = tab_idx, r9d = node_idx, r11 = &tabs[tab_idx], r10d = tab_count
    // Check if only leaf in tab (leaf_count <= 1 or parent < 0)
    mov ecx, r9d
    shl ecx, 4
    movsx edx, byte [r11 + TabState.nodes + rcx + SplitNode.parent]
    cmp dword [r11 + TabState.leaf_count], 1
    jbe .remove_tab
    test edx, edx
    js .remove_tab

    // Has parent split p = edx
    mov eax, edx
    shl eax, 4
    // Find sibling sib in esi
    movsx esi, byte [r11 + TabState.nodes + rax + SplitNode.left]
    cmp esi, r9d
    jne .have_sib
    movsx esi, byte [r11 + TabState.nodes + rax + SplitNode.right]
.have_sib:
    // Grandparent gp = nodes[p].parent (in r8d, tab_idx no longer needed)
    movsx r8d, byte [r11 + TabState.nodes + rax + SplitNode.parent]

    // nodes[sib].parent = gp
    mov ecx, esi
    shl ecx, 4
    mov byte [r11 + TabState.nodes + rcx + SplitNode.parent], r8b

    // Attach sib to grandparent or root_node
    test r8d, r8d
    jns .attach_gp
    mov [r11 + TabState.root_node], esi
    jmp .free_nodes
.attach_gp:
    mov ecx, r8d
    shl ecx, 4
    movsx eax, byte [r11 + TabState.nodes + rcx + SplitNode.left]
    cmp eax, edx
    jne .attach_right
    mov byte [r11 + TabState.nodes + rcx + SplitNode.left], sil
    jmp .free_nodes
.attach_right:
    mov byte [r11 + TabState.nodes + rcx + SplitNode.right], sil

.free_nodes:
    // Zero closed leaf n (r9d) and parent split p (edx)
    mov ecx, r9d
    shl ecx, 4
    mov qword [r11 + TabState.nodes + rcx + 0], 0
    mov qword [r11 + TabState.nodes + rcx + 8], 0

    mov ecx, edx
    shl ecx, 4
    mov qword [r11 + TabState.nodes + rcx + 0], 0
    mov qword [r11 + TabState.nodes + rcx + 8], 0

    sub dword [r11 + TabState.leaf_count], 1
    mov dword [r11 + TabState.zoomed], 0

    // If active_node == closed leaf (r9d), descend sib to first leaf
    cmp [r11 + TabState.active_node], r9d
    jne .ret_count
    mov eax, esi
.descend:
    mov ecx, eax
    shl ecx, 4
    cmp byte [r11 + TabState.nodes + rcx + SplitNode.used], NODE_SPLIT
    jne .set_act
    movsx eax, byte [r11 + TabState.nodes + rcx + SplitNode.left]
    jmp .descend
.set_act:
    mov [r11 + TabState.active_node], eax
.ret_count:
    mov eax, r10d
    ret

.remove_tab:
    // Shift tabs [r8d + 1 .. r10d - 1] left by 1
    mov eax, r10d
    sub eax, 1                      // new tab_count
    mov [rdi + LayoutState.tab_count], eax

    // Number of tabs to shift = eax - r8d
    mov ecx, eax
    sub ecx, r8d
    jbe .zero_last

    // dst = r11 (&tabs[r8d]), src = r11 + TabState.SIZE
    mov rdx, r11
    lea rsi, [r11 + TabState.SIZE]
    imul rcx, rcx, TabState.SIZE >> 3
    // Copy qwords forward (dst < src, safe overlap)
    mov r9, rdi                     // save LayoutState*
    mov rdi, rdx
    rep movsq
    mov rdi, r9

.zero_last:
    // Zero vacated slot at tabs[eax]
    mov rcx, rax
    imul rcx, rcx, TabState.SIZE
    lea rdx, [rdi + LayoutState.tabs + rcx]
    xor r9d, r9d
    mov ecx, TabState.SIZE >> 3
.zlast:
    mov [rdx + rcx * 8 - 8], r9
    sub ecx, 1
    jnz .zlast

    // Clamp active_tab
    test eax, eax
    jnz .clamp_nz
    mov dword [rdi + LayoutState.active_tab], 0
    ret
.clamp_nz:
    mov ecx, [rdi + LayoutState.active_tab]
    cmp ecx, r8d
    jbe .check_hi
    sub ecx, 1
.check_hi:
    cmp ecx, eax
    jb .store_act
    lea ecx, [eax - 1]
.store_act:
    mov [rdi + LayoutState.active_tab], ecx
    ret

.not_found:
    mov eax, -1
    ret

// 5. layout_active_pane(rdi=LayoutState*) -> eax=pane_id_i32 (or -1 if empty)
layout_active_pane:
    test rdi, rdi
    jz .empty
    mov eax, [rdi + LayoutState.tab_count]
    test eax, eax
    jz .empty
    mov ecx, [rdi + LayoutState.active_tab]
    cmp ecx, eax
    jae .empty
    imul rcx, rcx, TabState.SIZE
    lea rdx, [rdi + LayoutState.tabs + rcx]
    mov eax, [rdx + TabState.active_node]
    cmp eax, abi.MAX_NODES_PER_TAB
    jae .empty
    shl eax, 4
    cmp byte [rdx + TabState.nodes + rax + SplitNode.used], NODE_LEAF
    jne .empty
    mov eax, [rdx + TabState.nodes + rax + SplitNode.pane_id]
    ret
.empty:
    mov eax, -1
    ret

// 6. layout_set_active_pane(rdi=LayoutState*, esi=pane_id_i32) -> eax=0 if found else -1
layout_set_active_pane:
    test rdi, rdi
    jz .nf
    mov r10d, [rdi + LayoutState.tab_count]
    xor r8d, r8d
.tlp:
    cmp r8d, r10d
    jae .nf
    mov rcx, r8
    imul rcx, rcx, TabState.SIZE
    lea rdx, [rdi + LayoutState.tabs + rcx]
    xor r9d, r9d
.nlp:
    cmp r9d, abi.MAX_NODES_PER_TAB
    jae .tnext
    mov ecx, r9d
    shl ecx, 4
    cmp byte [rdx + TabState.nodes + rcx + SplitNode.used], NODE_LEAF
    jne .nnext
    cmp dword [rdx + TabState.nodes + rcx + SplitNode.pane_id], esi
    je .hit
.nnext:
    add r9d, 1
    jmp .nlp
.tnext:
    add r8d, 1
    jmp .tlp
.hit:
    mov [rdi + LayoutState.active_tab], r8d
    mov [rdx + TabState.active_node], r9d
    xor eax, eax
    ret
.nf:
    mov eax, -1
    ret

// 7. layout_set_active_tab(rdi=LayoutState*, esi=tab_idx_u32) -> eax=0 if valid else -1
layout_set_active_tab:
    test rdi, rdi
    jz .bad
    cmp esi, [rdi + LayoutState.tab_count]
    jae .bad
    mov [rdi + LayoutState.active_tab], esi
    xor eax, eax
    ret
.bad:
    mov eax, -1
    ret

// 8a. layout_next_tab(rdi=LayoutState*)
layout_next_tab:
    test rdi, rdi
    jz .done
    mov ecx, [rdi + LayoutState.tab_count]
    cmp ecx, 1
    jbe .done
    mov eax, [rdi + LayoutState.active_tab]
    add eax, 1
    cmp eax, ecx
    jb .store
    xor eax, eax
.store:
    mov [rdi + LayoutState.active_tab], eax
.done:
    ret

// 8b. layout_prev_tab(rdi=LayoutState*)
layout_prev_tab:
    test rdi, rdi
    jz .done
    mov ecx, [rdi + LayoutState.tab_count]
    cmp ecx, 1
    jbe .done
    mov eax, [rdi + LayoutState.active_tab]
    test eax, eax
    jnz .dec
    lea eax, [ecx - 1]
    jmp .store
.dec:
    sub eax, 1
.store:
    mov [rdi + LayoutState.active_tab], eax
.done:
    ret

// 9. layout_toggle_zoom(rdi=LayoutState*)
layout_toggle_zoom:
    test rdi, rdi
    jz .done
    mov eax, [rdi + LayoutState.tab_count]
    test eax, eax
    jz .done
    mov ecx, [rdi + LayoutState.active_tab]
    cmp ecx, eax
    jae .done
    imul rcx, rcx, TabState.SIZE
    lea rdx, [rdi + LayoutState.tabs + rcx]
    cmp dword [rdx + TabState.leaf_count], 1
    ja .flip
    mov dword [rdx + TabState.zoomed], 0
    ret
.flip:
    xor dword [rdx + TabState.zoomed], 1
.done:
    ret

// 10. layout_set_tab_title(rdi=LayoutState*, esi=tab_idx_u32, rdx=str_ptr, ecx=str_len)
layout_set_tab_title:
    test rdi, rdi
    jz .done
    cmp esi, [rdi + LayoutState.tab_count]
    jae .done
    mov eax, esi
    imul rax, rax, TabState.SIZE
    lea r8, [rdi + LayoutState.tabs + rax]

    test rdx, rdx
    jnz .check_len
    xor ecx, ecx
.check_len:
    cmp ecx, abi.TITLE_CAP - 1
    jbe .copy_prep
    mov ecx, abi.TITLE_CAP - 1
.copy_prep:
    mov [r8 + TabState.title_len], ecx
    xor r9d, r9d
.clp:
    cmp r9d, ecx
    jae .nul
    mov al, [rdx + r9]
    mov [r8 + TabState.title + r9], al
    add r9d, 1
    jmp .clp
.nul:
    mov byte [r8 + TabState.title + r9], 0
.done:
    ret

// 11. layout_tab_title(rdi=LayoutState*, esi=tab_idx_u32) -> rax=cstr_ptr (or 0)
layout_tab_title:
    test rdi, rdi
    jz .bad
    cmp esi, [rdi + LayoutState.tab_count]
    jae .bad
    mov ecx, esi
    imul rcx, rcx, TabState.SIZE
    lea rax, [rdi + LayoutState.tabs + rcx + TabState.title]
    ret
.bad:
    xor eax, eax
    ret

// 12. layout_compute_panes(rdi=LayoutState*, rsi=abi.Rect*, rdx=abi.PanePlacement*, ecx=max_out) -> eax=count
layout_compute_panes:
    frame save rbx, r12, r13, r14, r15, locals(stack: TravItem[TRAV_STACK_CAP]), align 16
        xor eax, eax
        test rdi, rdi
        jz .done
        test rsi, rsi
        jz .done
        test rdx, rdx
        jz .done
        test ecx, ecx
        jle .done

        mov r8d, [rdi + LayoutState.tab_count]
        test r8d, r8d
        jz .done
        mov r9d, [rdi + LayoutState.active_tab]
        cmp r9d, r8d
        jae .done

        // rbx = &state->tabs[active_tab]
        imul r9, r9, TabState.SIZE
        lea rbx, [rdi + LayoutState.tabs + r9]

        // r12 = out ptr, r13d = max_out, r14d = emitted count
        mov r12, rdx
        mov r13d, ecx
        xor r14d, r14d

        // Handle zoomed mode: emit only active leaf filling content_rect
        cmp dword [rbx + TabState.zoomed], 1
        jne .traverse
        mov r8d, [rbx + TabState.active_node]
        cmp r8d, abi.MAX_NODES_PER_TAB
        jae .done
        shl r8d, 4
        cmp byte [rbx + TabState.nodes + r8 + SplitNode.used], NODE_LEAF
        jne .done
        mov eax, [rbx + TabState.nodes + r8 + SplitNode.pane_id]
        mov [r12 + abi.PanePlacement.pane_id], eax
        mov dword [r12 + abi.PanePlacement.is_active], 1
        mov eax, [rsi + abi.Rect.x]
        mov [r12 + abi.PanePlacement.rect + abi.Rect.x], eax
        mov eax, [rsi + abi.Rect.y]
        mov [r12 + abi.PanePlacement.rect + abi.Rect.y], eax
        mov eax, [rsi + abi.Rect.w]
        mov [r12 + abi.PanePlacement.rect + abi.Rect.w], eax
        mov eax, [rsi + abi.Rect.h]
        mov [r12 + abi.PanePlacement.rect + abi.Rect.h], eax
        mov eax, 1
        jmp .done

    .traverse:
        // Push root_node with *content_rect onto stack[0]
        mov r8d, [rbx + TabState.root_node]
        cmp r8d, abi.MAX_NODES_PER_TAB
        jae .done
        lea r15, [rsp + frame.stack]
        mov [r15 + TravItem.node_idx], r8d
        mov eax, [rsi + abi.Rect.x]
        mov [r15 + TravItem.rect + abi.Rect.x], eax
        mov eax, [rsi + abi.Rect.y]
        mov [r15 + TravItem.rect + abi.Rect.y], eax
        mov eax, [rsi + abi.Rect.w]
        mov [r15 + TravItem.rect + abi.Rect.w], eax
        mov eax, [rsi + abi.Rect.h]
        mov [r15 + TravItem.rect + abi.Rect.h], eax
        mov r15d, 1                     // sp = 1

    .loop:
        test r15d, r15d
        jz .ret_count
        cmp r14d, r13d
        jae .ret_count

        // Pop item into registers:
        // r8d = node_idx, edi = x, esi = y, r9d = w, r10d = h
        sub r15d, 1
        mov eax, r15d
        imul rax, rax, TravItem.SIZE
        lea rcx, [rsp + frame.stack + rax]
        mov r8d,  [rcx + TravItem.node_idx]
        mov edi,  [rcx + TravItem.rect + abi.Rect.x]
        mov esi,  [rcx + TravItem.rect + abi.Rect.y]
        mov r9d,  [rcx + TravItem.rect + abi.Rect.w]
        mov r10d, [rcx + TravItem.rect + abi.Rect.h]

        cmp r8d, abi.MAX_NODES_PER_TAB
        jae .loop
        mov eax, r8d
        shl eax, 4
        lea r11, [rbx + TabState.nodes + rax]
        movzx eax, byte [r11 + SplitNode.used]
        cmp eax, NODE_LEAF
        je .emit_leaf
        cmp eax, NODE_SPLIT
        jne .loop

        // Split node: check axis
        movzx eax, byte [r11 + SplitNode.axis]
        cmp eax, abi.SPLIT_LEFT_RIGHT
        je .split_lr
        cmp eax, abi.SPLIT_TOP_BOTTOM
        jne .loop

        // SPLIT_TOP_BOTTOM:
        // avail = max(0, h - DIVIDER_PX)
        mov eax, r10d
        sub eax, abi.DIVIDER_PX
        jns .tb_avail_ok
        xor eax, eax
    .tb_avail_ok:
        movzx ecx, word [r11 + SplitNode.ratio]
        imul eax, ecx
        xor edx, edx
        mov ecx, 1000
        div ecx                         // eax = top_h
        mov r8d, eax                    // r8d = top_h

        // Push bottom child (right) first
        cmp r15d, TRAV_STACK_CAP
        jae .loop
        mov ecx, r15d
        imul rcx, rcx, TravItem.SIZE
        lea rcx, [rsp + frame.stack + rcx]
        movsx edx, byte [r11 + SplitNode.right]
        mov [rcx + TravItem.node_idx], edx
        mov [rcx + TravItem.rect + abi.Rect.x], edi
        lea eax, [esi + r8d + abi.DIVIDER_PX]
        mov [rcx + TravItem.rect + abi.Rect.y], eax
        mov [rcx + TravItem.rect + abi.Rect.w], r9d
        mov eax, r10d
        sub eax, r8d
        sub eax, abi.DIVIDER_PX
        jns .tb_bh_ok
        xor eax, eax
    .tb_bh_ok:
        mov [rcx + TravItem.rect + abi.Rect.h], eax
        add r15d, 1

        // Push top child (left) second
        cmp r15d, TRAV_STACK_CAP
        jae .loop
        mov ecx, r15d
        imul rcx, rcx, TravItem.SIZE
        lea rcx, [rsp + frame.stack + rcx]
        movsx edx, byte [r11 + SplitNode.left]
        mov [rcx + TravItem.node_idx], edx
        mov [rcx + TravItem.rect + abi.Rect.x], edi
        mov [rcx + TravItem.rect + abi.Rect.y], esi
        mov [rcx + TravItem.rect + abi.Rect.w], r9d
        mov [rcx + TravItem.rect + abi.Rect.h], r8d
        add r15d, 1
        jmp .loop

    .split_lr:
        // SPLIT_LEFT_RIGHT:
        // avail = max(0, w - DIVIDER_PX)
        mov eax, r9d
        sub eax, abi.DIVIDER_PX
        jns .lr_avail_ok
        xor eax, eax
    .lr_avail_ok:
        movzx ecx, word [r11 + SplitNode.ratio]
        imul eax, ecx
        xor edx, edx
        mov ecx, 1000
        div ecx                         // eax = left_w
        mov r8d, eax                    // r8d = left_w

        // Push right child first
        cmp r15d, TRAV_STACK_CAP
        jae .loop
        mov ecx, r15d
        imul rcx, rcx, TravItem.SIZE
        lea rcx, [rsp + frame.stack + rcx]
        movsx edx, byte [r11 + SplitNode.right]
        mov [rcx + TravItem.node_idx], edx
        lea eax, [edi + r8d + abi.DIVIDER_PX]
        mov [rcx + TravItem.rect + abi.Rect.x], eax
        mov [rcx + TravItem.rect + abi.Rect.y], esi
        mov eax, r9d
        sub eax, r8d
        sub eax, abi.DIVIDER_PX
        jns .lr_rw_ok
        xor eax, eax
    .lr_rw_ok:
        mov [rcx + TravItem.rect + abi.Rect.w], eax
        mov [rcx + TravItem.rect + abi.Rect.h], r10d
        add r15d, 1

        // Push left child second
        cmp r15d, TRAV_STACK_CAP
        jae .loop
        mov ecx, r15d
        imul rcx, rcx, TravItem.SIZE
        lea rcx, [rsp + frame.stack + rcx]
        movsx edx, byte [r11 + SplitNode.left]
        mov [rcx + TravItem.node_idx], edx
        mov [rcx + TravItem.rect + abi.Rect.x], edi
        mov [rcx + TravItem.rect + abi.Rect.y], esi
        mov [rcx + TravItem.rect + abi.Rect.w], r8d
        mov [rcx + TravItem.rect + abi.Rect.h], r10d
        add r15d, 1
        jmp .loop

    .emit_leaf:
        mov eax, r14d
        imul rax, rax, abi.PanePlacement.SIZE
        lea rcx, [r12 + rax]
        mov eax, [r11 + SplitNode.pane_id]
        mov [rcx + abi.PanePlacement.pane_id], eax
        xor edx, edx
        cmp r8d, [rbx + TabState.active_node]
        sete dl
        mov [rcx + abi.PanePlacement.is_active], edx
        mov [rcx + abi.PanePlacement.rect + abi.Rect.x], edi
        mov [rcx + abi.PanePlacement.rect + abi.Rect.y], esi
        mov [rcx + abi.PanePlacement.rect + abi.Rect.w], r9d
        mov [rcx + abi.PanePlacement.rect + abi.Rect.h], r10d
        add r14d, 1
        jmp .loop

    .ret_count:
        mov eax, r14d
    .done:
    end
    ret

// 13. layout_compute_dividers(rdi=LayoutState*, rsi=abi.Rect*, rdx=abi.Rect* out, ecx=max_out) -> eax=count
layout_compute_dividers:
    frame save rbx, r12, r13, r14, r15, locals(stack: TravItem[TRAV_STACK_CAP]), align 16
        xor eax, eax
        test rdi, rdi
        jz .done
        test rsi, rsi
        jz .done
        test rdx, rdx
        jz .done
        test ecx, ecx
        jle .done

        mov r8d, [rdi + LayoutState.tab_count]
        test r8d, r8d
        jz .done
        mov r9d, [rdi + LayoutState.active_tab]
        cmp r9d, r8d
        jae .done

        imul r9, r9, TabState.SIZE
        lea rbx, [rdi + LayoutState.tabs + r9]

        // 0 dividers if zoomed
        cmp dword [rbx + TabState.zoomed], 1
        je .done

        mov r12, rdx
        mov r13d, ecx
        xor r14d, r14d

        mov r8d, [rbx + TabState.root_node]
        cmp r8d, abi.MAX_NODES_PER_TAB
        jae .done
        lea r15, [rsp + frame.stack]
        mov [r15 + TravItem.node_idx], r8d
        mov eax, [rsi + abi.Rect.x]
        mov [r15 + TravItem.rect + abi.Rect.x], eax
        mov eax, [rsi + abi.Rect.y]
        mov [r15 + TravItem.rect + abi.Rect.y], eax
        mov eax, [rsi + abi.Rect.w]
        mov [r15 + TravItem.rect + abi.Rect.w], eax
        mov eax, [rsi + abi.Rect.h]
        mov [r15 + TravItem.rect + abi.Rect.h], eax
        mov r15d, 1

    .loop:
        test r15d, r15d
        jz .ret_count
        cmp r14d, r13d
        jae .ret_count

        sub r15d, 1
        mov eax, r15d
        imul rax, rax, TravItem.SIZE
        lea rcx, [rsp + frame.stack + rax]
        mov r8d,  [rcx + TravItem.node_idx]
        mov edi,  [rcx + TravItem.rect + abi.Rect.x]
        mov esi,  [rcx + TravItem.rect + abi.Rect.y]
        mov r9d,  [rcx + TravItem.rect + abi.Rect.w]
        mov r10d, [rcx + TravItem.rect + abi.Rect.h]

        cmp r8d, abi.MAX_NODES_PER_TAB
        jae .loop
        mov eax, r8d
        shl eax, 4
        lea r11, [rbx + TabState.nodes + rax]
        cmp byte [r11 + SplitNode.used], NODE_SPLIT
        jne .loop

        movzx eax, byte [r11 + SplitNode.axis]
        cmp eax, abi.SPLIT_LEFT_RIGHT
        je .div_lr
        cmp eax, abi.SPLIT_TOP_BOTTOM
        jne .loop

        // SPLIT_TOP_BOTTOM
        mov eax, r10d
        sub eax, abi.DIVIDER_PX
        jns .tb_avail_ok
        xor eax, eax
    .tb_avail_ok:
        movzx ecx, word [r11 + SplitNode.ratio]
        imul eax, ecx
        xor edx, edx
        mov ecx, 1000
        div ecx
        mov r8d, eax                    // r8d = top_h

        // Emit horizontal divider rect (x, y + top_h, w, DIVIDER_PX)
        mov eax, r14d
        shl eax, 4
        lea rcx, [r12 + rax]
        mov [rcx + abi.Rect.x], edi
        lea eax, [esi + r8d]
        mov [rcx + abi.Rect.y], eax
        mov [rcx + abi.Rect.w], r9d
        mov dword [rcx + abi.Rect.h], abi.DIVIDER_PX
        add r14d, 1

        // Push bottom child
        cmp r15d, TRAV_STACK_CAP
        jae .loop
        mov ecx, r15d
        imul rcx, rcx, TravItem.SIZE
        lea rcx, [rsp + frame.stack + rcx]
        movsx edx, byte [r11 + SplitNode.right]
        mov [rcx + TravItem.node_idx], edx
        mov [rcx + TravItem.rect + abi.Rect.x], edi
        lea eax, [esi + r8d + abi.DIVIDER_PX]
        mov [rcx + TravItem.rect + abi.Rect.y], eax
        mov [rcx + TravItem.rect + abi.Rect.w], r9d
        mov eax, r10d
        sub eax, r8d
        sub eax, abi.DIVIDER_PX
        jns .tb_bh_ok
        xor eax, eax
    .tb_bh_ok:
        mov [rcx + TravItem.rect + abi.Rect.h], eax
        add r15d, 1

        // Push top child
        cmp r15d, TRAV_STACK_CAP
        jae .loop
        mov ecx, r15d
        imul rcx, rcx, TravItem.SIZE
        lea rcx, [rsp + frame.stack + rcx]
        movsx edx, byte [r11 + SplitNode.left]
        mov [rcx + TravItem.node_idx], edx
        mov [rcx + TravItem.rect + abi.Rect.x], edi
        mov [rcx + TravItem.rect + abi.Rect.y], esi
        mov [rcx + TravItem.rect + abi.Rect.w], r9d
        mov [rcx + TravItem.rect + abi.Rect.h], r8d
        add r15d, 1
        jmp .loop

    .div_lr:
        // SPLIT_LEFT_RIGHT
        mov eax, r9d
        sub eax, abi.DIVIDER_PX
        jns .lr_avail_ok
        xor eax, eax
    .lr_avail_ok:
        movzx ecx, word [r11 + SplitNode.ratio]
        imul eax, ecx
        xor edx, edx
        mov ecx, 1000
        div ecx
        mov r8d, eax                    // r8d = left_w

        // Emit vertical divider rect (x + left_w, y, DIVIDER_PX, h)
        mov eax, r14d
        shl eax, 4
        lea rcx, [r12 + rax]
        lea eax, [edi + r8d]
        mov [rcx + abi.Rect.x], eax
        mov [rcx + abi.Rect.y], esi
        mov dword [rcx + abi.Rect.w], abi.DIVIDER_PX
        mov [rcx + abi.Rect.h], r10d
        add r14d, 1

        // Push right child
        cmp r15d, TRAV_STACK_CAP
        jae .loop
        mov ecx, r15d
        imul rcx, rcx, TravItem.SIZE
        lea rcx, [rsp + frame.stack + rcx]
        movsx edx, byte [r11 + SplitNode.right]
        mov [rcx + TravItem.node_idx], edx
        lea eax, [edi + r8d + abi.DIVIDER_PX]
        mov [rcx + TravItem.rect + abi.Rect.x], eax
        mov [rcx + TravItem.rect + abi.Rect.y], esi
        mov eax, r9d
        sub eax, r8d
        sub eax, abi.DIVIDER_PX
        jns .lr_rw_ok
        xor eax, eax
    .lr_rw_ok:
        mov [rcx + TravItem.rect + abi.Rect.w], eax
        mov [rcx + TravItem.rect + abi.Rect.h], r10d
        add r15d, 1

        // Push left child
        cmp r15d, TRAV_STACK_CAP
        jae .loop
        mov ecx, r15d
        imul rcx, rcx, TravItem.SIZE
        lea rcx, [rsp + frame.stack + rcx]
        movsx edx, byte [r11 + SplitNode.left]
        mov [rcx + TravItem.node_idx], edx
        mov [rcx + TravItem.rect + abi.Rect.x], edi
        mov [rcx + TravItem.rect + abi.Rect.y], esi
        mov [rcx + TravItem.rect + abi.Rect.w], r8d
        mov [rcx + TravItem.rect + abi.Rect.h], r10d
        add r15d, 1
        jmp .loop

    .ret_count:
        mov eax, r14d
    .done:
    end
    ret

// 14. layout_focus_dir(rdi=LayoutState*, esi=dir_u32, rdx=abi.Rect* content_rect) -> eax=new_active_pane_id
layout_focus_dir:
    frame save rbx, r12, r13, r14, r15, locals(panes: abi.PanePlacement[abi.MAX_LEAVES_TAB], ax0: i32, ay0: i32, ax1: i32, ay1: i32, acx2: i32, acy2: i32, best_id: i32, best_score: i64), align 16
        mov rbx, rdi                    // rbx = LayoutState*
        mov r12d, esi                   // r12d = dir
        mov r13, rdx                    // r13 = content_rect

        test rbx, rbx
        jz .ret_err
        test r13, r13
        jz .ret_err

        // Compute all active tab leaf placements
        mov rdi, rbx
        mov rsi, r13
        lea rdx, [rsp + frame.panes]
        mov ecx, abi.MAX_LEAVES_TAB
        call layout_compute_panes
        mov r14d, eax                   // r14d = pane count
        test r14d, r14d
        jz .ret_err

        // Find active placement
        xor ecx, ecx
        mov r15d, -1
    .find_act:
        cmp ecx, r14d
        jae .check_act
        mov eax, ecx
        imul rax, rax, abi.PanePlacement.SIZE
        cmp dword [rsp + frame.panes + rax + abi.PanePlacement.is_active], 1
        je .got_act
        add ecx, 1
        jmp .find_act
    .got_act:
        mov r15d, ecx
    .check_act:
        cmp r15d, -1
        je .ret_err

        // Load active pane geometry
        mov eax, r15d
        imul rax, rax, abi.PanePlacement.SIZE
        lea r8, [rsp + frame.panes + rax]
        mov edi, [r8 + abi.PanePlacement.pane_id]
        mov [rsp + frame.best_id], edi
        mov rax, 0x7FFFFFFFFFFFFFFF
        mov [rsp + frame.best_score], rax

        // If only 1 pane (or zoomed), return current active pane_id
        cmp r14d, 1
        jbe .done_ret_best

        mov eax, [r8 + abi.PanePlacement.rect + abi.Rect.x]
        mov ecx, [r8 + abi.PanePlacement.rect + abi.Rect.w]
        mov [rsp + frame.ax0], eax
        lea edx, [eax + ecx]
        mov [rsp + frame.ax1], edx
        lea edx, [eax + eax]
        add edx, ecx
        mov [rsp + frame.acx2], edx

        mov eax, [r8 + abi.PanePlacement.rect + abi.Rect.y]
        mov ecx, [r8 + abi.PanePlacement.rect + abi.Rect.h]
        mov [rsp + frame.ay0], eax
        lea edx, [eax + ecx]
        mov [rsp + frame.ay1], edx
        lea edx, [eax + eax]
        add edx, ecx
        mov [rsp + frame.acy2], edx

        // Evaluate every other leaf
        xor r13d, r13d                  // r13d = i
    .cand_lp:
        cmp r13d, r14d
        jae .apply_best
        cmp r13d, r15d
        je .cand_next

        mov eax, r13d
        imul rax, rax, abi.PanePlacement.SIZE
        lea r8, [rsp + frame.panes + rax]

        // Candidate bounds and doubled center:
        // edi = cx0, esi = cy0, r9d = cx1, r10d = cy1
        mov edi, [r8 + abi.PanePlacement.rect + abi.Rect.x]
        mov eax, [r8 + abi.PanePlacement.rect + abi.Rect.w]
        lea r9d, [edi + eax]
        lea ecx, [edi + edi]
        add ecx, eax                    // ecx = ccx2

        mov esi, [r8 + abi.PanePlacement.rect + abi.Rect.y]
        mov eax, [r8 + abi.PanePlacement.rect + abi.Rect.h]
        lea r10d, [esi + eax]
        lea edx, [esi + esi]
        add edx, eax                    // edx = ccy2

        // Direction dispatch (DIR_LEFT == 0)
        test r12d, r12d
        jz .dir_left
        cmp r12d, abi.DIR_RIGHT
        je .dir_right
        cmp r12d, abi.DIR_UP
        je .dir_up
        cmp r12d, abi.DIR_DOWN
        je .dir_down
        jmp .cand_next

    .dir_left:
        // Require ccx2 < acx2
        mov eax, [rsp + frame.acx2]
        sub eax, ecx
        jle .cand_next
        // secondary = |ccy2 - acy2|
        mov r11d, edx
        sub r11d, [rsp + frame.acy2]
        jns .lr_abs
        neg r11d
    .lr_abs:
        add eax, r11d                   // Manhattan distance
        movsxd rax, eax
        // Check Y overlap: cy0 < ay1 && ay0 < cy1
        cmp esi, [rsp + frame.ay1]
        jge .no_ov
        cmp [rsp + frame.ay0], r10d
        jge .no_ov
        jmp .cmp_best

    .dir_right:
        // Require ccx2 > acx2
        mov eax, ecx
        sub eax, [rsp + frame.acx2]
        jle .cand_next
        mov r11d, edx
        sub r11d, [rsp + frame.acy2]
        jns .lr_abs
        neg r11d
        jmp .lr_abs

    .dir_up:
        // Require ccy2 < acy2
        mov eax, [rsp + frame.acy2]
        sub eax, edx
        jle .cand_next
        // secondary = |ccx2 - acx2|
        mov r11d, ecx
        sub r11d, [rsp + frame.acx2]
        jns .ud_abs
        neg r11d
    .ud_abs:
        add eax, r11d
        movsxd rax, eax
        // Check X overlap: cx0 < ax1 && ax0 < cx1
        cmp edi, [rsp + frame.ax1]
        jge .no_ov
        cmp [rsp + frame.ax0], r9d
        jge .no_ov
        jmp .cmp_best

    .dir_down:
        // Require ccy2 > acy2
        mov eax, edx
        sub eax, [rsp + frame.acy2]
        jle .cand_next
        mov r11d, ecx
        sub r11d, [rsp + frame.acx2]
        jns .ud_abs
        neg r11d
        jmp .ud_abs

    .no_ov:
        add rax, 0x40000000
    .cmp_best:
        cmp rax, [rsp + frame.best_score]
        jge .cand_next
        mov [rsp + frame.best_score], rax
        mov ecx, [r8 + abi.PanePlacement.pane_id]
        mov [rsp + frame.best_id], ecx

    .cand_next:
        add r13d, 1
        jmp .cand_lp

    .apply_best:
        mov rdi, rbx
        mov esi, [rsp + frame.best_id]
        call layout_set_active_pane
    .done_ret_best:
        mov eax, [rsp + frame.best_id]
        jmp .done

    .ret_err:
        mov eax, -1
    .done:
    end
    ret

// 15. layout_resize_active(rdi=LayoutState*, esi=dir_u32, edx=delta_permille_i32)
layout_resize_active:
    test rdi, rdi
    jz .done
    mov eax, [rdi + LayoutState.tab_count]
    test eax, eax
    jz .done
    mov ecx, [rdi + LayoutState.active_tab]
    cmp ecx, eax
    jae .done

    // Determine target_axis (r8d) and signed delta (r9d)
    cmp esi, abi.DIR_LEFT
    je .left
    cmp esi, abi.DIR_RIGHT
    je .right
    cmp esi, abi.DIR_UP
    je .up
    cmp esi, abi.DIR_DOWN
    je .down
    ret
.left:
    mov r8d, abi.SPLIT_LEFT_RIGHT
    mov r9d, edx
    neg r9d
    jmp .walk_prep
.right:
    mov r8d, abi.SPLIT_LEFT_RIGHT
    mov r9d, edx
    jmp .walk_prep
.up:
    mov r8d, abi.SPLIT_TOP_BOTTOM
    mov r9d, edx
    neg r9d
    jmp .walk_prep
.down:
    mov r8d, abi.SPLIT_TOP_BOTTOM
    mov r9d, edx

.walk_prep:
    imul rcx, rcx, TabState.SIZE
    lea r10, [rdi + LayoutState.tabs + rcx]
    mov eax, [r10 + TabState.active_node]
    cmp eax, abi.MAX_NODES_PER_TAB
    jae .done

.walk:
    mov ecx, eax
    shl ecx, 4
    movsx eax, byte [r10 + TabState.nodes + rcx + SplitNode.parent]
    test eax, eax
    js .done
    cmp eax, abi.MAX_NODES_PER_TAB
    jae .done
    mov ecx, eax
    shl ecx, 4
    cmp byte [r10 + TabState.nodes + rcx + SplitNode.used], NODE_SPLIT
    jne .walk
    movzx edx, byte [r10 + TabState.nodes + rcx + SplitNode.axis]
    cmp edx, r8d
    jne .walk

    // Adjust ratio and clamp to [RATIO_MIN, RATIO_MAX]
    movzx edx, word [r10 + TabState.nodes + rcx + SplitNode.ratio]
    add edx, r9d
    cmp edx, RATIO_MIN
    jge .chk_max
    mov edx, RATIO_MIN
.chk_max:
    cmp edx, RATIO_MAX
    jle .store
    mov edx, RATIO_MAX
.store:
    mov word [r10 + TabState.nodes + rcx + SplitNode.ratio], dx
.done:
    ret

// 16. layout_compute_tabs(rdi=LayoutState*, esi=win_w_u32, rdx=abi.TabPlacement* out, ecx=max_out) -> eax=count
layout_compute_tabs:
    xor eax, eax
    test rdi, rdi
    jz .done
    test rdx, rdx
    jz .done
    test ecx, ecx
    jle .done

    mov r8d, [rdi + LayoutState.tab_count]
    test r8d, r8d
    jz .done

    mov r11, rdx                    // save out ptr across div
    mov eax, [rdi + LayoutState.ui_style]
    cmp eax, abi.STYLE_CLASSIC
    je .style_classic
    cmp eax, abi.STYLE_MINIMAL
    je .style_minimal

    // STYLE_TAHOE (0): progressive disclosure (<= 1 tab -> 0)
    cmp r8d, 1
    jbe .ret_zero
    cmp esi, abi.TRAFFIC_LIGHT_W + 6 + TAB_RIGHT_W
    jbe .ret_zero
    mov eax, esi
    sub eax, abi.TRAFFIC_LIGHT_W + 6 + TAB_RIGHT_W  // avail = win_w - 84 - 44

    // If avail < tab_count * 40, clamp avail cleanly
    imul r9d, r8d, 40
    cmp eax, r9d
    jae .tahoe_avail_ok
    mov eax, r9d
.tahoe_avail_ok:
    // tab_w = (avail - (tab_count - 1) * 4) / tab_count
    lea r9d, [r8d - 1]
    shl r9d, 2
    sub eax, r9d
    xor edx, edx
    div r8d                         // eax = tab_w
    mov r9d, eax                    // r9d = tab_w
    mov esi, abi.TRAFFIC_LIGHT_W + 6 // cur_x = 84
    mov r10, (28 << 32) | 6         // y = 6, h = 28
    lea eax, [r9d + 4]              // step = tab_w + 4
    jmp .emit_prep

.style_classic:
    cmp esi, abi.TRAFFIC_LIGHT_W + TAB_RIGHT_W
    jbe .ret_zero
    mov eax, esi
    sub eax, abi.TRAFFIC_LIGHT_W + TAB_RIGHT_W      // avail = win_w - 78 - 44
    xor edx, edx
    div r8d                         // eax = avail / tab_count
    cmp eax, 110
    jge .cl_chk_max
    mov eax, 110
.cl_chk_max:
    cmp eax, 220
    jle .cl_w_ok
    mov eax, 220
.cl_w_ok:
    mov r9d, eax                    // r9d = tab_w
    mov esi, abi.TRAFFIC_LIGHT_W    // cur_x = 78
    mov r10, ((abi.TABBAR_H - 8) << 32) | 8         // y = 8, h = 32
    mov eax, r9d                    // step = tab_w + 0
    jmp .emit_prep

.style_minimal:
    cmp esi, abi.TRAFFIC_LIGHT_W + 4 + TAB_RIGHT_W
    jbe .ret_zero
    mov eax, esi
    sub eax, abi.TRAFFIC_LIGHT_W + 4 + TAB_RIGHT_W  // avail = win_w - 82 - 44
    xor edx, edx
    div r8d                         // eax = avail / tab_count
    cmp eax, 100
    jge .min_chk_max
    mov eax, 100
.min_chk_max:
    cmp eax, 190
    jle .min_w_ok
    mov eax, 190
.min_w_ok:
    mov r9d, eax                    // r9d = tab_w
    mov esi, abi.TRAFFIC_LIGHT_W + 4 // cur_x = 82
    mov r10, ((abi.TABBAR_H - 6) << 32) | 6         // y = 6, h = 34
    lea eax, [r9d + 4]              // step = tab_w + 4

.emit_prep:
    mov rdx, r11                    // restore out ptr
    mov r11d, eax                   // r11d = step

    // limit = min(tab_count, max_out)
    cmp r8d, ecx
    jbe .lim_ok
    mov r8d, ecx
.lim_ok:
    xor ecx, ecx                    // ecx = i
.lp:
    cmp ecx, r8d
    jae .ret_n
    mov [rdx + abi.TabPlacement.tab_idx], ecx
    xor eax, eax
    cmp ecx, [rdi + LayoutState.active_tab]
    sete al
    mov [rdx + abi.TabPlacement.is_active], eax
    mov [rdx + abi.TabPlacement.rect + abi.Rect.x], esi
    mov [rdx + abi.TabPlacement.rect + abi.Rect.y], r10d
    mov [rdx + abi.TabPlacement.rect + abi.Rect.w], r9d
    mov rax, r10
    shr rax, 32
    mov [rdx + abi.TabPlacement.rect + abi.Rect.h], eax

    add esi, r11d
    add rdx, abi.TabPlacement.SIZE
    add ecx, 1
    jmp .lp

.ret_n:
    mov eax, r8d
    ret
.ret_zero:
    xor eax, eax
.done:
    ret

// 16b. layout_new_tab_btn_rect(rdi=LayoutState*, esi=win_w_u32, rdx=abi.Rect* out)
layout_new_tab_btn_rect:
    mov r9, rdx
    test r9, r9
    jz .done

    test rdi, rdi
    jz .style_tahoe
    mov eax, [rdi + LayoutState.ui_style]
    cmp eax, abi.STYLE_CLASSIC
    je .style_classic
    cmp eax, abi.STYLE_MINIMAL
    je .style_minimal

.style_tahoe:
    // Trailing right edge: { x = max(0, win_w - 38), y = 6, w = 28, h = 28 }
    mov eax, esi
    sub eax, 38
    jns .tahoe_x_ok
    xor eax, eax
.tahoe_x_ok:
    mov dword [r9 + abi.Rect.x], eax
    mov dword [r9 + abi.Rect.y], 6
    mov dword [r9 + abi.Rect.w], 28
    mov dword [r9 + abi.Rect.h], 28
    ret

.style_classic:
    mov r8d, abi.TRAFFIC_LIGHT_W
    mov ecx, [rdi + LayoutState.tab_count]
    test ecx, ecx
    jz .cl_have_edge
    cmp esi, abi.TRAFFIC_LIGHT_W + TAB_RIGHT_W
    jbe .cl_have_edge

    mov eax, esi
    sub eax, abi.TRAFFIC_LIGHT_W + TAB_RIGHT_W
    xor edx, edx
    div ecx                         // eax = avail / tab_count
    cmp eax, 110
    jge .cl_chk_max
    mov eax, 110
.cl_chk_max:
    cmp eax, 220
    jle .cl_w_ok
    mov eax, 220
.cl_w_ok:
    imul eax, ecx
    lea r8d, [eax + abi.TRAFFIC_LIGHT_W]
.cl_have_edge:
    add r8d, TAB_NEW_GAP            // btn_x = last_tab_right + 6
    mov edx, 9                      // btn_y = 9
    jmp .clamp_and_store

.style_minimal:
    mov r8d, abi.TRAFFIC_LIGHT_W + 4
    mov ecx, [rdi + LayoutState.tab_count]
    test ecx, ecx
    jz .min_have_edge
    cmp esi, abi.TRAFFIC_LIGHT_W + 4 + TAB_RIGHT_W
    jbe .min_have_edge

    mov eax, esi
    sub eax, abi.TRAFFIC_LIGHT_W + 4 + TAB_RIGHT_W
    xor edx, edx
    div ecx                         // eax = avail / tab_count
    cmp eax, 100
    jge .min_chk_max
    mov eax, 100
.min_chk_max:
    cmp eax, 190
    jle .min_w_ok
    mov eax, 190
.min_w_ok:
    imul eax, ecx
    lea edx, [ecx - 1]
    shl edx, 2                      // (tab_count - 1) * 4
    add eax, edx
    lea r8d, [eax + abi.TRAFFIC_LIGHT_W + 4]
.min_have_edge:
    add r8d, TAB_NEW_GAP            // btn_x = last_tab_right + 6
    mov edx, 7                      // btn_y = 7

.clamp_and_store:
    // Clamp x + 26 <= win_w - 8  =>  x <= max(0, win_w - 34)
    mov eax, esi
    sub eax, 34
    jns .max_ok
    xor eax, eax
.max_ok:
    cmp r8d, eax
    jle .store
    mov r8d, eax
.store:
    mov dword [r9 + abi.Rect.x], r8d
    mov dword [r9 + abi.Rect.y], edx
    mov dword [r9 + abi.Rect.w], TAB_NEW_W
    mov dword [r9 + abi.Rect.h], TAB_NEW_H
.done:
    ret

// 17. layout_hit_test(rdi=LayoutState*, esi=px_i32, edx=py_i32, rcx=abi.Rect* content_rect, r8=out_id_u32*) -> eax=abi.HIT_*
layout_hit_test:
    frame save rbx, r12, r13, r14, r15, locals(buf: abi.PanePlacement[abi.MAX_LEAVES_TAB]), align 16
        mov rbx, rdi                    // LayoutState*
        mov r12d, esi                   // px
        mov r13d, edx                   // py
        mov r14, rcx                    // content_rect*
        mov r15, r8                     // out_id*

        test r15, r15
        jz .no_init_out
        mov dword [r15], 0
    .no_init_out:

        test rbx, rbx
        jz .hit_none
        test r14, r14
        jz .hit_none
        test r13d, r13d
        js .hit_none

        cmp r13d, abi.TABBAR_H
        jge .test_panes

        // In top unified header bar: win_w = content_rect.x + content_rect.w
        mov esi, [r14 + abi.Rect.x]
        add esi, [r14 + abi.Rect.w]     // esi = win_w
        test r12d, r12d
        js .hit_none
        cmp r12d, esi
        jge .hit_none

        // 1. Check traffic lights (py in [12, 28]; discs at x=22, 42, 62, y=20)
        cmp r13d, 12
        jl .check_tab_pills
        cmp r13d, 28
        jg .check_tab_pills
        cmp r12d, 14
        jl .check_tab_pills
        cmp r12d, 30
        jle .ret_win_close
        cmp r12d, 34
        jl .check_tab_pills
        cmp r12d, 50
        jle .ret_win_min
        cmp r12d, 54
        jl .check_tab_pills
        cmp r12d, 70
        jle .ret_win_max
        jmp .check_tab_pills

    .ret_win_close:
        mov eax, abi.HIT_WIN_CLOSE
        jmp .done
    .ret_win_min:
        mov eax, abi.HIT_WIN_MIN
        jmp .done
    .ret_win_max:
        mov eax, abi.HIT_WIN_MAX
        jmp .done

    .check_tab_pills:
        // 2. Check tab rects from layout_compute_tabs
        mov rdi, rbx
        // esi already = win_w
        lea rdx, [rsp + frame.buf]
        mov ecx, abi.MAX_TABS
        call layout_compute_tabs
        mov ecx, eax                    // count
        xor edx, edx                    // i = 0
    .tab_lp:
        cmp edx, ecx
        jae .check_tab_new
        mov eax, edx
        imul rax, rax, abi.TabPlacement.SIZE
        lea r8, [rsp + frame.buf + rax]

        mov r9d,  [r8 + abi.TabPlacement.rect + abi.Rect.x]
        mov r10d, [r8 + abi.TabPlacement.rect + abi.Rect.w]
        cmp r12d, r9d
        jl .tab_next
        lea r11d, [r9d + r10d]
        cmp r12d, r11d
        jge .tab_next

        mov r9d,  [r8 + abi.TabPlacement.rect + abi.Rect.y]
        mov r10d, [r8 + abi.TabPlacement.rect + abi.Rect.h]
        cmp r13d, r9d
        jl .tab_next
        add r9d, r10d
        cmp r13d, r9d
        jge .tab_next

        // Hit tab! Write tab_idx to *out_id
        mov eax, [r8 + abi.TabPlacement.tab_idx]
        test r15, r15
        jz .chk_close
        mov [r15], eax
    .chk_close:
        // Rightmost TAB_CLOSE_W (22) pixels -> HIT_TAB_CLOSE
        sub r11d, TAB_CLOSE_W
        cmp r12d, r11d
        jl .ret_tab_item
        mov eax, abi.HIT_TAB_CLOSE
        jmp .done
    .ret_tab_item:
        mov eax, abi.HIT_TAB_ITEM
        jmp .done

    .tab_next:
        add edx, 1
        jmp .tab_lp

    .check_tab_new:
        // 3. Check '+' button rect from layout_new_tab_btn_rect
        mov rdi, rbx
        mov esi, [r14 + abi.Rect.x]
        add esi, [r14 + abi.Rect.w]     // win_w
        lea rdx, [rsp + frame.buf]
        call layout_new_tab_btn_rect

        mov r9d,  [rsp + frame.buf + abi.Rect.x]
        mov r10d, [rsp + frame.buf + abi.Rect.w]
        cmp r12d, r9d
        jl .ret_title_drag
        add r9d, r10d
        cmp r12d, r9d
        jge .ret_title_drag

        mov r9d,  [rsp + frame.buf + abi.Rect.y]
        mov r10d, [rsp + frame.buf + abi.Rect.h]
        cmp r13d, r9d
        jl .ret_title_drag
        add r9d, r10d
        cmp r13d, r9d
        jge .ret_title_drag

        mov eax, abi.HIT_TAB_NEW
        jmp .done

    .ret_title_drag:
        // 4. Open header space -> HIT_TITLE_DRAG
        mov eax, abi.HIT_TITLE_DRAG
        jmp .done

    .test_panes:
        mov rdi, rbx
        mov rsi, r14
        lea rdx, [rsp + frame.buf]
        mov ecx, abi.MAX_LEAVES_TAB
        call layout_compute_panes
        mov ecx, eax
        xor edx, edx
    .pane_lp:
        cmp edx, ecx
        jae .hit_none
        mov eax, edx
        imul rax, rax, abi.PanePlacement.SIZE
        lea r8, [rsp + frame.buf + rax]

        mov r9d,  [r8 + abi.PanePlacement.rect + abi.Rect.x]
        mov r10d, [r8 + abi.PanePlacement.rect + abi.Rect.w]
        cmp r12d, r9d
        jl .pane_next
        add r9d, r10d
        cmp r12d, r9d
        jge .pane_next

        mov r9d,  [r8 + abi.PanePlacement.rect + abi.Rect.y]
        mov r10d, [r8 + abi.PanePlacement.rect + abi.Rect.h]
        cmp r13d, r9d
        jl .pane_next
        add r9d, r10d
        cmp r13d, r9d
        jge .pane_next

        mov eax, [r8 + abi.PanePlacement.pane_id]
        test r15, r15
        jz .ret_pane
        mov [r15], eax
    .ret_pane:
        mov eax, abi.HIT_PANE
        jmp .done

    .pane_next:
        add edx, 1
        jmp .pane_lp

    .hit_none:
        xor eax, eax                    // abi.HIT_NONE == 0
    .done:
    end
    ret

// 18. layout_hit_resize_edge(edi=px_i32, esi=py_i32, edx=win_w_i32, ecx=win_h_i32, r8d=win_state_u32) -> eax=abi.EDGE_*
layout_hit_resize_edge:
    xor eax, eax
    test r8d, abi.WIN_STATE_TILED | abi.WIN_STATE_MAXIMIZED | abi.WIN_STATE_FULLSCREEN
    jnz .done
    test r8d, abi.WIN_STATE_CSD
    jz .done

    test edi, edi
    js .done
    test esi, esi
    js .done
    cmp edi, edx
    jge .done
    cmp esi, ecx
    jge .done

    cmp esi, abi.RESIZE_BORDER
    jge .chk_bottom
    or eax, abi.EDGE_TOP
.chk_bottom:
    sub ecx, abi.RESIZE_BORDER
    cmp esi, ecx
    jl .chk_left
    or eax, abi.EDGE_BOTTOM
.chk_left:
    cmp edi, abi.RESIZE_BORDER
    jge .chk_right
    or eax, abi.EDGE_LEFT
.chk_right:
    sub edx, abi.RESIZE_BORDER
    cmp edi, edx
    jl .done
    or eax, abi.EDGE_RIGHT
.done:
    ret

end
