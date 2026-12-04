// src/xkb.asm — Pure-Assembly XKB Text Keymap Compiler & Lookup
// Zero dependencies, zero OS calls, zero heap allocations.
// All code and read-only tables live inside `region text, align=16`.
// Compiles standard multi-layout XKB keymaps (US/DE/FR/etc.) and synthetic
// `wtype` keymaps sent over Wayland `wl_keyboard.keymap`.

bits 64

// ============================================================================
// Constants & Structs
// ============================================================================

XKB_MAX_KEYS      = 256
XKB_MAX_GROUPS    = 2
XKB_MAX_LEVELS    = 4
XKB_MAX_TYPES     = 32
XKB_MAX_MAP_ENTS  = 16

// XKB modifier bitmask (matches XKB core + virtual mod positions)
XKB_MOD_SHIFT     = 1 << 0              // 0x01
XKB_MOD_LOCK      = 1 << 1              // 0x02 (CapsLock)
XKB_MOD_CTRL      = 1 << 2              // 0x04
XKB_MOD_MOD1      = 1 << 3              // 0x08 (Alt)
XKB_MOD_MOD2      = 1 << 4              // 0x10 (NumLock)
XKB_MOD_MOD3      = 1 << 5              // 0x20 (LevelFive)
XKB_MOD_MOD4      = 1 << 6              // 0x40 (Super)
XKB_MOD_MOD5      = 1 << 7              // 0x80 (LevelThree / AltGr)

// Encoded symbol flags returned by xkb_keysym_to_sym / xkb_lookup
//   0                       -> unmapped
//   1..0x10FFFF             -> Unicode scalar value
//   XKB_SP_FLAG | evdev     -> special key (canonical Linux evdev code in low bits)
//   XKB_MOD_ONLY_FLAG       -> modifier key (emits 0 PTY bytes)
XKB_SP_FLAG       = 0x80000000
XKB_MOD_ONLY_FLAG = 0x40000000

struct XkbType
    name_hash: u32                      // +0   FNV-1a 32-bit hash of type name
    mod_mask:  u8                       // +4   active modifier mask
    map_cnt:   u8                       // +5   number of map[] entries (0..16)
    pad0:      u16                      // +6
    map_mods:  u8[16]                   // +8..23
    map_lvl:   u8[16]                   // +24..39 (0..3)
end
assert XkbType.SIZE == 40

struct XkbKeymap
    valid:    u32                       // +0   1 if compiled keymap is active
    type_cnt: u32                       // +4   number of parsed xkb_types (0..32)
    kc_hash:  u32[256]                  // +8..1031    FNV-1a hash of <NAME> per evdev (0..255)
    mod_map:  u8[256]                   // +1032..1287 modifier_map bitmask per evdev
    key_type: u8[512]                   // +1288..1799 type index per [evdev*2 + grp] (0xFF = auto)
    syms:     u32[2048]                 // +1800..9991 sym per [evdev*8 + grp*4 + lvl]
    types:    u8[1280]                  // +9992..11271 XkbType[32] (32 * 40 = 1280)
end
assert XkbKeymap.SIZE == 11272

// ============================================================================
// Machine-Checkable Contracts
// ============================================================================

contract xkb_fnv1a
    inputs    rdi, rsi
    outputs   rax
    clobbers  rcx, rdx, flags
    stack_max 0
    stack_net 0
end

contract xkb_mod_name_bit
    inputs    rdi, rsi
    outputs   rax
    clobbers  rcx, rdx, flags
    stack_max 0
    stack_net 0
end

contract xkb_keysym_to_sym
    inputs    rdi, rsi
    outputs   rax
    clobbers  rcx, rdx, r8, r9, r10, flags
    stack_max 16
    stack_net 0
end

contract xkb_compile
    inputs    rdi, rsi, rdx
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 128
    stack_net 0
end

contract xkb_lookup
    inputs    rdi, rsi, rdx, rcx
    outputs   rax
    clobbers  rcx, rdx, rsi, r8, r9, r10, r11, flags
    stack_max 0
    stack_net 0
end

contract xkb_sym_to_canon_evdev
    inputs    rdi
    outputs   rax
    clobbers  rcx, flags
    stack_max 0
    stack_net 0
end

// ============================================================================
// Implementation & Read-Only Tables (all inside region text)
// ============================================================================

region text, align=16

// xkb_fnv1a(rdi=str, rsi=len) -> eax=FNV-1a 32-bit hash
xkb_fnv1a:
    mov eax, 0x811C9DC5
    xor ecx, ecx
.lp:
    cmp rcx, rsi
    jae .done
    movzx edx, byte [rdi + rcx]
    xor eax, edx
    imul eax, 0x01000193
    add rcx, 1
    jmp .lp
.done:
    ret

// xkb_mod_name_bit(rdi=name, rsi=len) -> eax=XKB_MOD_* bitmask (0 if unknown)
align 16
xkb_mod_name_bit:
    test rsi, rsi
    jz .zero
    movzx eax, byte [rdi]
    cmp rsi, 5
    je .len5
    cmp rsi, 4
    je .len4
    cmp rsi, 7
    je .len7
    cmp rsi, 3
    je .len3
    cmp rsi, 10
    je .len10
    cmp rsi, 9
    je .len9
    jmp .zero
.len3:
    cmp al, 'A'                         // Alt
    jne .zero
    mov eax, XKB_MOD_MOD1
    ret
.len4:
    cmp al, 'L'                         // Lock
    jne .l4_mod
    mov eax, XKB_MOD_LOCK
    ret
.l4_mod:
    cmp al, 'M'                         // Mod1..Mod5
    jne .zero
    movzx ecx, byte [rdi + 3]
    cmp cl, '1'
    je .m1
    cmp cl, '2'
    je .m2
    cmp cl, '3'
    je .m3
    cmp cl, '4'
    je .m4
    cmp cl, '5'
    je .m5
    jmp .zero
.m1:
    mov eax, XKB_MOD_MOD1
    ret
.m2:
    mov eax, XKB_MOD_MOD2
    ret
.m3:
    mov eax, XKB_MOD_MOD3
    ret
.m4:
    mov eax, XKB_MOD_MOD4
    ret
.m5:
    mov eax, XKB_MOD_MOD5
    ret
.len5:
    cmp al, 'S'
    jne .zero
    cmp byte [rdi + 1], 'h'             // Shift
    je .is_sh
    cmp byte [rdi + 1], 'u'             // Super
    je .is_su
    jmp .zero
.is_sh:
    mov eax, XKB_MOD_SHIFT
    ret
.is_su:
    mov eax, XKB_MOD_MOD4
    ret
.len7:
    cmp al, 'C'                         // Control
    je .is_ct
    cmp al, 'N'                         // NumLock
    je .is_nl
    jmp .zero
.is_ct:
    mov eax, XKB_MOD_CTRL
    ret
.is_nl:
    mov eax, XKB_MOD_MOD2
    ret
.len9:
    cmp al, 'L'                         // LevelFive
    jne .zero
    mov eax, XKB_MOD_MOD3
    ret
.len10:
    cmp al, 'L'                         // LevelThree
    jne .zero
    mov eax, XKB_MOD_MOD5
    ret
.zero:
    xor eax, eax
    ret

// xkb_keysym_to_sym(rdi=sym_name, rsi=len) -> eax=sym_u32 (0 if unknown)
align 16
xkb_keysym_to_sym:
    test rsi, rsi
    jz .zero
    // Single ASCII character ("a", "A", "1", etc.)
    cmp rsi, 1
    jne .chk_uhex
    movzx eax, byte [rdi]
    ret

.chk_uhex:
    // Uxxxx / Uxxxxxx Unicode hex keysym (e.g. U256d, U00E9, U1F680)
    cmp byte [rdi], 'U'
    jne .chk_0x
    cmp rsi, 5
    jb .tbl_lookup
    cmp rsi, 7
    ja .tbl_lookup
    mov r8d, 1
    mov r9d, 1                          // flag: Uxxxx form
    jmp .parse_hex

.chk_0x:
    // 0x... hex keysym literal
    cmp rsi, 3
    jb .tbl_lookup
    cmp byte [rdi], '0'
    jne .tbl_lookup
    movzx eax, byte [rdi + 1]
    cmp al, 'x'
    je .is_0x
    cmp al, 'X'
    jne .tbl_lookup
.is_0x:
    mov r8d, 2
    xor r9d, r9d                        // flag: 0x... form

.parse_hex:
    xor eax, eax
.hx_lp:
    cmp r8, rsi
    jae .hx_done
    movzx edx, byte [rdi + r8]
    cmp dl, '0'
    jb .tbl_lookup
    cmp dl, '9'
    jbe .hx_d
    cmp dl, 'A'
    jb .tbl_lookup
    cmp dl, 'F'
    jbe .hx_u
    cmp dl, 'a'
    jb .tbl_lookup
    cmp dl, 'f'
    ja .tbl_lookup
    sub dl, 'a' - 10
    jmp .hx_add
.hx_u:
    sub dl, 'A' - 10
    jmp .hx_add
.hx_d:
    sub dl, '0'
.hx_add:
    shl eax, 4
    or eax, edx
    add r8, 1
    jmp .hx_lp

.hx_done:
    test r9d, r9d
    jz .hx_0x_decode
    // Uxxxx: must be a valid Unicode scalar value <= 0x10FFFF
    cmp eax, 0x10FFFF
    ja .zero
    ret

.hx_0x_decode:
    // 0x0100XXXX (X11 Unicode keysym) -> strip 0x01000000
    mov ecx, eax
    and ecx, 0xFF000000
    cmp ecx, 0x01000000
    jne .hx_chk_latin1
    and eax, 0x00FFFFFF
    cmp eax, 0x10FFFF
    ja .zero
    ret

.hx_chk_latin1:
    // 0x0020..0x00FF -> Latin-1 codepoint directly
    cmp eax, 0x0020
    jb .zero
    cmp eax, 0x00FF
    jbe .ret_eax

    // Standard X11 special keysyms (0xFF00..0xFFFF)
    cmp eax, 0xFF0D                     // Return
    je .hx_ret
    cmp eax, 0xFF8D                     // KP_Enter
    je .hx_ret
    cmp eax, 0xFF1B                     // Escape
    je .hx_esc
    cmp eax, 0xFF09                     // Tab
    je .hx_tab
    cmp eax, 0xFE20                     // ISO_Left_Tab
    je .hx_tab
    cmp eax, 0xFF08                     // BackSpace
    je .hx_bs
    cmp eax, 0xFFFF                     // Delete
    je .hx_del
    cmp eax, 0xFF63                     // Insert
    je .hx_ins
    cmp eax, 0xFF50                     // Home
    je .hx_home
    cmp eax, 0xFF51                     // Left
    je .hx_left
    cmp eax, 0xFF52                     // Up
    je .hx_up
    cmp eax, 0xFF53                     // Right
    je .hx_right
    cmp eax, 0xFF54                     // Down
    je .hx_down
    cmp eax, 0xFF55                     // Prior / Page_Up
    je .hx_pgup
    cmp eax, 0xFF56                     // Next / Page_Down
    je .hx_pgdn
    cmp eax, 0xFF57                     // End
    je .hx_end
    // F1..F10: 0xFFBE..0xFFC7 -> 59..68
    cmp eax, 0xFFBE
    jb .hx_chk_mod
    cmp eax, 0xFFC7
    ja .hx_chk_f11
    sub eax, 0xFFBE - 59
    or eax, XKB_SP_FLAG
    ret
.hx_chk_f11:
    cmp eax, 0xFFC8                     // F11
    je .hx_f11
    cmp eax, 0xFFC9                     // F12
    je .hx_f12
.hx_chk_mod:
    // Modifiers: 0xFFE1..0xFFEE
    cmp eax, 0xFFE1
    jb .zero
    cmp eax, 0xFFEE
    ja .zero
    mov eax, XKB_MOD_ONLY_FLAG
    ret

.hx_ret:
    mov eax, XKB_SP_FLAG | 28
    ret
.hx_esc:
    mov eax, XKB_SP_FLAG | 1
    ret
.hx_tab:
    mov eax, XKB_SP_FLAG | 15
    ret
.hx_bs:
    mov eax, XKB_SP_FLAG | 14
    ret
.hx_del:
    mov eax, XKB_SP_FLAG | 111
    ret
.hx_ins:
    mov eax, XKB_SP_FLAG | 110
    ret
.hx_home:
    mov eax, XKB_SP_FLAG | 102
    ret
.hx_left:
    mov eax, XKB_SP_FLAG | 105
    ret
.hx_up:
    mov eax, XKB_SP_FLAG | 103
    ret
.hx_right:
    mov eax, XKB_SP_FLAG | 106
    ret
.hx_down:
    mov eax, XKB_SP_FLAG | 108
    ret
.hx_pgup:
    mov eax, XKB_SP_FLAG | 104
    ret
.hx_pgdn:
    mov eax, XKB_SP_FLAG | 109
    ret
.hx_end:
    mov eax, XKB_SP_FLAG | 107
    ret
.hx_f11:
    mov eax, XKB_SP_FLAG | 87
    ret
.hx_f12:
    mov eax, XKB_SP_FLAG | 88
    ret

.tbl_lookup:
    call xkb_fnv1a                      // eax = FNV-1a 32-bit hash
    lea r9, [rel xkb_sym_table]
.tb_lp:
    mov r10d, [r9]
    test r10d, r10d
    jz .zero
    cmp r10d, eax
    je .tb_hit
    add r9, 8
    jmp .tb_lp
.tb_hit:
    mov eax, [r9 + 4]
    ret

.zero:
    xor eax, eax
.ret_eax:
    ret

// ============================================================================
// xkb_compile(rdi=XkbKeymap*, rsi=text_ptr, rdx=text_len) -> eax (1=ok, 0=fail)
// Compiles an XKB keymap string in 3 passes:
//   Pass 1: xkb_keycodes -> <NAME> = code; (evdev = code - 8)
//   Pass 2: xkb_types    -> type "NAME" { modifiers=...; map[...]=LevelN; }
//   Pass 3: xkb_symbols  -> key <NAME> { type=...; [ ... ] / symbols[GroupN]=[ ... ] }
//                           plus modifier_map <Mod> { <NAME>, ... }
// ============================================================================
align 16
xkb_compile:
    frame save rbx, r12, r13, r14, r15, locals(cur_type_ptr: u64, cur_combo: u32, cur_ev: u32, cur_grp: u32, cur_lvl: u32, cur_mod: u32, type_has_grp: u32, pad0: u32), align 16
        // Zero XkbKeymap (11272 bytes = 1409 qwords)
        xor eax, eax
        mov ecx, XkbKeymap.SIZE >> 3
        mov r8, rdi
    .z_lp:
        mov [r8], rax
        add r8, 8
        sub ecx, 1
        jnz .z_lp

        // Initialize key_type[0..511] = 0xFF (auto)
        lea r8, [rdi + XkbKeymap.key_type]
        mov ecx, 512
    .kt_init:
        mov byte [r8 + rcx - 1], 0xFF
        sub ecx, 1
        jnz .kt_init

        test rsi, rsi
        jz .fail
        test rdx, rdx
        jz .fail

        mov rbx, rdi                    // XkbKeymap*
        mov r12, rsi                    // text_ptr
        mov r13, rdx                    // text_len

        // ============================================================
        // PASS 1: Scan xkb_keycodes for `<NAME> = <num>;`
        // ============================================================
        xor r14, r14
    .p1_find:
        lea rax, [r14 + 12]
        cmp rax, r13
        jae .p2_start
        cmp dword [r12 + r14], 0x5F626B78       // "xkb_"
        jne .p1_f_nxt
        cmp dword [r12 + r14 + 4], 0x6379656B   // "keyc"
        je .p1_in_sec
    .p1_f_nxt:
        add r14, 1
        jmp .p1_find

    .p1_in_sec:
    .p1_ob:
        cmp r14, r13
        jae .p2_start
        cmp byte [r12 + r14], '{'
        je .p1_scan
        add r14, 1
        jmp .p1_ob

    .p1_scan:
        add r14, 1
    .p1_lp:
        cmp r14, r13
        jae .p2_start
        movzx eax, byte [r12 + r14]
        cmp al, '}'
        je .p2_start
        cmp al, '<'
        jne .p1_nxt
        // Hash chars between '<' and '>' into r15d
        add r14, 1
        lea rdi, [r12 + r14]
        xor rsi, rsi
    .p1_t_lp:
        cmp r14, r13
        jae .p2_start
        cmp byte [r12 + r14], '>'
        je .p1_t_end
        add rsi, 1
        add r14, 1
        jmp .p1_t_lp
    .p1_t_end:
        add r14, 1
        test rsi, rsi
        jz .p1_lp
        call xkb_fnv1a
        mov r15d, eax
        // Skip whitespace, expect '='
    .p1_sp1:
        cmp r14, r13
        jae .p2_start
        movzx eax, byte [r12 + r14]
        cmp al, ' '
        je .p1_sp1_n
        cmp al, 9
        je .p1_sp1_n
        cmp al, '='
        jne .p1_lp
        add r14, 1
        jmp .p1_sp2
    .p1_sp1_n:
        add r14, 1
        jmp .p1_sp1
    .p1_sp2:
        cmp r14, r13
        jae .p2_start
        movzx eax, byte [r12 + r14]
        cmp al, ' '
        je .p1_sp2_n
        cmp al, 9
        je .p1_sp2_n
        jmp .p1_num
    .p1_sp2_n:
        add r14, 1
        jmp .p1_sp2
    .p1_num:
        // Parse decimal keycode (if '<', this was an alias — 0 digits parsed -> skipped)
        xor edx, edx
        xor ecx, ecx
    .p1_n_lp:
        cmp r14, r13
        jae .p1_n_done
        movzx eax, byte [r12 + r14]
        cmp al, '0'
        jb .p1_n_done
        cmp al, '9'
        ja .p1_n_done
        sub al, '0'
        imul edx, 10
        add edx, eax
        add ecx, 1
        add r14, 1
        jmp .p1_n_lp
    .p1_n_done:
        test ecx, ecx
        jz .p1_lp
        // evdev = xkb_code - 8
        cmp edx, 8
        jb .p1_lp
        sub edx, 8
        cmp edx, XKB_MAX_KEYS
        jae .p1_lp
        mov [rbx + XkbKeymap.kc_hash + rdx * 4], r15d
        jmp .p1_lp
    .p1_nxt:
        add r14, 1
        jmp .p1_lp

        // ============================================================
        // PASS 2: Scan xkb_types for `type "NAME" { modifiers=...; map[...]=LevelN; }`
        // ============================================================
    .p2_start:
        xor r14, r14
    .p2_find:
        lea rax, [r14 + 9]
        cmp rax, r13
        jae .p3_start
        cmp dword [r12 + r14], 0x5F626B78       // "xkb_"
        jne .p2_f_nxt
        cmp dword [r12 + r14 + 4], 0x65707974   // "type"
        je .p2_in_sec
    .p2_f_nxt:
        add r14, 1
        jmp .p2_find

    .p2_in_sec:
    .p2_ob:
        cmp r14, r13
        jae .p3_start
        cmp byte [r12 + r14], '{'
        je .p2_body
        add r14, 1
        jmp .p2_ob

    .p2_body:
        add r14, 1
        mov r15d, 1                     // brace depth = 1
    .p2_lp:
        cmp r14, r13
        jae .p3_start
        movzx eax, byte [r12 + r14]
        cmp al, '{'
        jne .p2_chk_cb
        add r15d, 1
        add r14, 1
        jmp .p2_lp
    .p2_chk_cb:
        cmp al, '}'
        jne .p2_chk_type
        sub r15d, 1
        add r14, 1
        test r15d, r15d
        jz .p3_start
        jmp .p2_lp

    .p2_chk_type:
        // Match `type` followed by whitespace and `"` at depth 1
        cmp r15d, 1
        jne .p2_nxt
        lea rax, [r14 + 6]
        cmp rax, r13
        jae .p3_start
        cmp dword [r12 + r14], 0x65707974       // "type"
        jne .p2_nxt
        movzx eax, byte [r12 + r14 + 4]
        cmp al, ' '
        je .p2_t_sp
        cmp al, 9
        jne .p2_nxt
    .p2_t_sp:
        add r14, 5
    .p2_t_findq:
        cmp r14, r13
        jae .p3_start
        movzx eax, byte [r12 + r14]
        cmp al, ' '
        je .p2_t_fqn
        cmp al, 9
        je .p2_t_fqn
        cmp al, '"'
        je .p2_t_q
        jmp .p2_lp
    .p2_t_fqn:
        add r14, 1
        jmp .p2_t_findq

    .p2_t_q:
        add r14, 1
        lea rdi, [r12 + r14]
        xor rsi, rsi
    .p2_tn_lp:
        cmp r14, r13
        jae .p3_start
        cmp byte [r12 + r14], '"'
        je .p2_tn_end
        add rsi, 1
        add r14, 1
        jmp .p2_tn_lp
    .p2_tn_end:
        add r14, 1
        call xkb_fnv1a                  // eax = type name hash
        mov ecx, [rbx + XkbKeymap.type_cnt]
        cmp ecx, XKB_MAX_TYPES
        jae .p2_lp
        imul edx, ecx, XkbType.SIZE
        lea r8, [rbx + XkbKeymap.types + rdx]
        mov [r8 + XkbType.name_hash], eax
        mov byte [r8 + XkbType.mod_mask], 0
        mov byte [r8 + XkbType.map_cnt], 0
        mov [rsp + frame.cur_type_ptr], r8
        add dword [rbx + XkbKeymap.type_cnt], 1

        // Find '{' of this type block
    .p2_tob:
        cmp r14, r13
        jae .p3_start
        cmp byte [r12 + r14], '{'
        je .p2_tbody
        add r14, 1
        jmp .p2_tob

    .p2_tbody:
        add r14, 1
    .p2_tlp:
        cmp r14, r13
        jae .p3_start
        movzx eax, byte [r12 + r14]
        cmp al, '}'
        je .p2_tdone
        // Check "modifiers" (9 chars)
        lea rax, [r14 + 9]
        cmp rax, r13
        jae .p2_chk_map
        cmp dword [r12 + r14], 0x69646F6D       // "modi"
        jne .p2_chk_map
        cmp dword [r12 + r14 + 4], 0x72656966   // "fier"
        jne .p2_chk_map
        add r14, 9
    .p2_meq:
        cmp r14, r13
        jae .p3_start
        cmp byte [r12 + r14], '='
        je .p2_mlist
        add r14, 1
        jmp .p2_meq
    .p2_mlist:
        add r14, 1
    .p2_m_tok:
        cmp r14, r13
        jae .p3_start
        movzx eax, byte [r12 + r14]
        cmp al, ';'
        je .p2_tnxt
        cmp al, ' '
        je .p2_m_sk
        cmp al, '+'
        je .p2_m_sk
        cmp al, 9
        je .p2_m_sk
        lea rdi, [r12 + r14]
        xor rsi, rsi
    .p2_m_id:
        cmp r14, r13
        jae .p2_m_eval
        movzx eax, byte [r12 + r14]
        cmp al, '0'
        jb .p2_m_eval
        cmp al, 'z'
        ja .p2_m_eval
        add rsi, 1
        add r14, 1
        jmp .p2_m_id
    .p2_m_eval:
        test rsi, rsi
        jz .p2_m_sk
        call xkb_mod_name_bit
        mov r8, [rsp + frame.cur_type_ptr]
        or [r8 + XkbType.mod_mask], al
        jmp .p2_m_tok
    .p2_m_sk:
        add r14, 1
        jmp .p2_m_tok

    .p2_chk_map:
        // Check "map[" (4 chars)
        lea rax, [r14 + 4]
        cmp rax, r13
        jae .p2_tnxt
        cmp dword [r12 + r14], 0x5B70616D       // "map["
        jne .p2_tnxt
        add r14, 4
        mov dword [rsp + frame.cur_combo], 0
    .p2_map_tok:
        cmp r14, r13
        jae .p3_start
        movzx eax, byte [r12 + r14]
        cmp al, ']'
        je .p2_map_lvl
        cmp al, ' '
        je .p2_map_sk
        cmp al, '+'
        je .p2_map_sk
        cmp al, 9
        je .p2_map_sk
        lea rdi, [r12 + r14]
        xor rsi, rsi
    .p2_map_id:
        cmp r14, r13
        jae .p2_map_ev
        movzx eax, byte [r12 + r14]
        cmp al, '0'
        jb .p2_map_ev
        cmp al, 'z'
        ja .p2_map_ev
        add rsi, 1
        add r14, 1
        jmp .p2_map_id
    .p2_map_ev:
        test rsi, rsi
        jz .p2_map_sk
        call xkb_mod_name_bit
        or [rsp + frame.cur_combo], eax
        jmp .p2_map_tok
    .p2_map_sk:
        add r14, 1
        jmp .p2_map_tok

    .p2_map_lvl:
        // Scan forward to "Level<1..4>" OR bare "<1..4>" after '=' before ';'
    .p2_lvl_sc:
        cmp r14, r13
        jae .p3_start
        movzx eax, byte [r12 + r14]
        cmp al, ';'
        je .p2_tnxt
        cmp al, '1'
        jb .p2_chk_L
        cmp al, '4'
        jbe .p2_got_lvl
    .p2_chk_L:
        cmp al, 'L'
        jne .p2_lvl_n
        lea rax, [r14 + 5]
        cmp rax, r13
        jae .p2_tnxt
        cmp dword [r12 + r14 + 1], 0x6C657665   // "evel"
        jne .p2_lvl_n
        movzx eax, byte [r12 + r14 + 5]
        cmp al, '1'
        jb .p2_lvl_n
        cmp al, '4'
        ja .p2_lvl_n
        add r14, 5
    .p2_got_lvl:
        sub al, '1'                     // 0-based level 0..3
        mov r8, [rsp + frame.cur_type_ptr]
        movzx ecx, byte [r8 + XkbType.map_cnt]
        cmp ecx, XKB_MAX_MAP_ENTS
        jae .p2_lvl_n
        mov r9b, byte [rsp + frame.cur_combo]
        mov [r8 + XkbType.map_mods + rcx], r9b
        mov [r8 + XkbType.map_lvl + rcx], al
        add ecx, 1
        mov [r8 + XkbType.map_cnt], cl
        add r14, 1
        jmp .p2_tlp
    .p2_lvl_n:
        add r14, 1
        jmp .p2_lvl_sc

    .p2_tnxt:
        add r14, 1
        jmp .p2_tlp
    .p2_tdone:
        add r14, 1
        jmp .p2_lp

    .p2_nxt:
        add r14, 1
        jmp .p2_lp

        // ============================================================
        // PASS 3: Scan xkb_symbols for `key <NAME> { ... }` and `modifier_map`
        // ============================================================
    .p3_start:
        xor r14, r14
    .p3_find:
        lea rax, [r14 + 11]
        cmp rax, r13
        jae .done
        cmp dword [r12 + r14], 0x5F626B78       // "xkb_"
        jne .p3_f_nxt
        cmp dword [r12 + r14 + 4], 0x626D7973   // "symb"
        je .p3_in_sec
    .p3_f_nxt:
        add r14, 1
        jmp .p3_find

    .p3_in_sec:
    .p3_ob:
        cmp r14, r13
        jae .done
        cmp byte [r12 + r14], '{'
        je .p3_body
        add r14, 1
        jmp .p3_ob

    .p3_body:
        add r14, 1
    .p3_lp:
        cmp r14, r13
        jae .done
        movzx eax, byte [r12 + r14]
        cmp al, '}'
        je .done

        // Check `key` followed by space/tab (and not mid-identifier)
        lea rax, [r14 + 5]
        cmp rax, r13
        jae .done
        cmp byte [r12 + r14], 'k'
        jne .p3_chk_mm
        cmp byte [r12 + r14 + 1], 'e'
        jne .p3_chk_mm
        cmp byte [r12 + r14 + 2], 'y'
        jne .p3_chk_mm
        movzx eax, byte [r12 + r14 + 3]
        cmp al, ' '
        je .p3_k_prev
        cmp al, 9
        jne .p3_chk_mm
    .p3_k_prev:
        test r14, r14
        jz .p3_k_ok
        movzx eax, byte [r12 + r14 - 1]
        cmp al, '_'
        je .p3_nxt
        cmp al, 'a'
        jb .p3_k_ok
        cmp al, 'z'
        jbe .p3_nxt
    .p3_k_ok:
        add r14, 4
        // Skip whitespace to '<'
    .p3_k_sp:
        cmp r14, r13
        jae .done
        movzx eax, byte [r12 + r14]
        cmp al, ' '
        je .p3_k_spn
        cmp al, 9
        je .p3_k_spn
        cmp al, '<'
        jne .p3_lp
        jmp .p3_k_tag
    .p3_k_spn:
        add r14, 1
        jmp .p3_k_sp

    .p3_k_tag:
        // Hash chars inside <NAME> into r15d
        add r14, 1
        lea rdi, [r12 + r14]
        xor rsi, rsi
    .p3_kt_lp:
        cmp r14, r13
        jae .done
        cmp byte [r12 + r14], '>'
        je .p3_kt_end
        add rsi, 1
        add r14, 1
        jmp .p3_kt_lp
    .p3_kt_end:
        add r14, 1
        test rsi, rsi
        jz .p3_skip_kblock
        call xkb_fnv1a
        mov r15d, eax

        // Resolve r15d hash -> evdev via kc_hash[0..255]
        xor ecx, ecx
    .p3_res_lp:
        cmp ecx, XKB_MAX_KEYS
        jae .p3_skip_kblock
        cmp [rbx + XkbKeymap.kc_hash + rcx * 4], r15d
        je .p3_res_hit
        add ecx, 1
        jmp .p3_res_lp
    .p3_res_hit:
        mov [rsp + frame.cur_ev], ecx
        mov dword [rsp + frame.cur_grp], 0

        // Find '{' of key block
    .p3_kob:
        cmp r14, r13
        jae .done
        cmp byte [r12 + r14], '{'
        je .p3_kbody
        add r14, 1
        jmp .p3_kob

    .p3_kbody:
        add r14, 1
    .p3_klp:
        cmp r14, r13
        jae .done
        movzx eax, byte [r12 + r14]
        cmp al, '}'
        je .p3_kdone

        // Check `type` (for type="NAME" or type[GroupN]="NAME")
        lea rax, [r14 + 5]
        cmp rax, r13
        jae .p3_chk_lb
        cmp dword [r12 + r14], 0x65707974       // "type"
        jne .p3_chk_grp
        add r14, 4
        mov dword [rsp + frame.cur_grp], 0
        mov dword [rsp + frame.type_has_grp], 0
        cmp byte [r12 + r14], '['
        jne .p3_t_q
        mov dword [rsp + frame.type_has_grp], 1
    .p3_tg_lp:
        cmp r14, r13
        jae .done
        movzx eax, byte [r12 + r14]
        cmp al, ']'
        je .p3_t_q
        cmp al, '1'
        jb .p3_tg_n
        cmp al, '2'
        ja .p3_tg_n
        sub al, '1'
        mov [rsp + frame.cur_grp], eax
    .p3_tg_n:
        add r14, 1
        jmp .p3_tg_lp
    .p3_t_q:
        cmp r14, r13
        jae .done
        cmp byte [r12 + r14], '"'
        je .p3_t_name
        cmp byte [r12 + r14], '}'
        je .p3_kdone
        add r14, 1
        jmp .p3_t_q
    .p3_t_name:
        add r14, 1
        lea rdi, [r12 + r14]
        xor rsi, rsi
    .p3_tn_lp:
        cmp r14, r13
        jae .done
        cmp byte [r12 + r14], '"'
        je .p3_tn_done
        add rsi, 1
        add r14, 1
        jmp .p3_tn_lp
    .p3_tn_done:
        add r14, 1
        call xkb_fnv1a                  // eax = type name hash
        xor ecx, ecx
    .p3_tf_lp:
        cmp ecx, [rbx + XkbKeymap.type_cnt]
        jae .p3_klp
        imul edx, ecx, XkbType.SIZE
        cmp [rbx + XkbKeymap.types + rdx + XkbType.name_hash], eax
        je .p3_tf_hit
        add ecx, 1
        jmp .p3_tf_lp
    .p3_tf_hit:
        mov edx, [rsp + frame.cur_ev]
        shl edx, 1
        cmp dword [rsp + frame.type_has_grp], 0
        jne .p3_tf_one
        // Unqualified `type = "NAME"` applies to both groups
        mov [rbx + XkbKeymap.key_type + rdx], cl
        mov [rbx + XkbKeymap.key_type + rdx + 1], cl
        jmp .p3_klp
    .p3_tf_one:
        add edx, [rsp + frame.cur_grp]
        mov [rbx + XkbKeymap.key_type + rdx], cl
        jmp .p3_klp

    .p3_chk_grp:
        // Check `symbols[GroupN]` -> set cur_grp
        lea rax, [r14 + 14]
        cmp rax, r13
        jae .p3_chk_lb
        cmp dword [r12 + r14], 0x626D7973       // "symb"
        jne .p3_chk_lb
        add r14, 7
        mov dword [rsp + frame.cur_grp], 0
    .p3_sg_lp:
        cmp r14, r13
        jae .done
        movzx eax, byte [r12 + r14]
        cmp al, ']'
        je .p3_sg_end
        cmp al, '1'
        jb .p3_sg_n
        cmp al, '4'
        ja .p3_sg_n
        sub al, '1'
        mov [rsp + frame.cur_grp], eax
    .p3_sg_n:
        add r14, 1
        jmp .p3_sg_lp
    .p3_sg_end:
        add r14, 1
        jmp .p3_klp

    .p3_chk_lb:
        // `[ sym0, sym1, sym2, sym3 ]` -> parse keysym list for cur_grp
        cmp byte [r12 + r14], '['
        jne .p3_knxt
        add r14, 1
        mov dword [rsp + frame.cur_lvl], 0
    .p3_sym_lp:
        cmp r14, r13
        jae .done
        movzx eax, byte [r12 + r14]
        cmp al, ']'
        je .p3_sym_done
        cmp al, '}'
        je .p3_kdone
        cmp al, ','
        jne .p3_sym_sp
        add dword [rsp + frame.cur_lvl], 1
        add r14, 1
        jmp .p3_sym_lp
    .p3_sym_sp:
        cmp al, ' '
        je .p3_sym_sk
        cmp al, 9
        je .p3_sym_sk
        cmp al, 10
        je .p3_sym_sk
        cmp al, 13
        je .p3_sym_sk
        // Read keysym identifier token
        lea rdi, [r12 + r14]
        xor rsi, rsi
    .p3_sym_id:
        cmp r14, r13
        jae .p3_sym_eval
        movzx eax, byte [r12 + r14]
        cmp al, ','
        je .p3_sym_eval
        cmp al, ']'
        je .p3_sym_eval
        cmp al, ' '
        je .p3_sym_eval
        cmp al, 9
        je .p3_sym_eval
        cmp al, 10
        je .p3_sym_eval
        cmp al, 13
        je .p3_sym_eval
        add rsi, 1
        add r14, 1
        jmp .p3_sym_id
    .p3_sym_eval:
        mov ecx, [rsp + frame.cur_grp]
        cmp ecx, XKB_MAX_GROUPS
        jae .p3_sym_lp
        mov edx, [rsp + frame.cur_lvl]
        cmp edx, XKB_MAX_LEVELS
        jae .p3_sym_lp
        call xkb_keysym_to_sym
        test eax, eax
        jz .p3_sym_lp
        // Store at syms[(cur_ev * 8) + (cur_grp * 4) + cur_lvl]
        mov ecx, [rsp + frame.cur_ev]
        shl ecx, 3
        mov edx, [rsp + frame.cur_grp]
        shl edx, 2
        add ecx, edx
        add ecx, [rsp + frame.cur_lvl]
        mov [rbx + XkbKeymap.syms + rcx * 4], eax
        mov dword [rbx + XkbKeymap.valid], 1
        jmp .p3_sym_lp
    .p3_sym_sk:
        add r14, 1
        jmp .p3_sym_lp
    .p3_sym_done:
        add r14, 1
        add dword [rsp + frame.cur_grp], 1
        jmp .p3_klp

    .p3_knxt:
        add r14, 1
        jmp .p3_klp
    .p3_kdone:
        add r14, 1
        jmp .p3_lp

    .p3_skip_kblock:
        cmp r14, r13
        jae .done
        cmp byte [r12 + r14], '}'
        je .p3_kdone
        add r14, 1
        jmp .p3_skip_kblock

    .p3_chk_mm:
        // Check `modifier_map ` (13 chars)
        lea rax, [r14 + 13]
        cmp rax, r13
        jae .p3_nxt
        cmp dword [r12 + r14], 0x69646F6D       // "modi"
        jne .p3_nxt
        cmp dword [r12 + r14 + 8], 0x70616D5F   // "_map"
        jne .p3_nxt
        add r14, 12
    .p3_mm_sp:
        cmp r14, r13
        jae .done
        movzx eax, byte [r12 + r14]
        cmp al, ' '
        je .p3_mm_spn
        cmp al, 9
        jne .p3_mm_name
    .p3_mm_spn:
        add r14, 1
        jmp .p3_mm_sp
    .p3_mm_name:
        lea rdi, [r12 + r14]
        xor rsi, rsi
    .p3_mm_id:
        cmp r14, r13
        jae .done
        movzx eax, byte [r12 + r14]
        cmp al, ' '
        je .p3_mm_ev
        cmp al, 9
        je .p3_mm_ev
        cmp al, '{'
        je .p3_mm_ev
        add rsi, 1
        add r14, 1
        jmp .p3_mm_id
    .p3_mm_ev:
        test rsi, rsi
        jz .p3_mm_n
        call xkb_mod_name_bit
        mov [rsp + frame.cur_mod], eax
    .p3_mm_lp:
        cmp r14, r13
        jae .done
        movzx eax, byte [r12 + r14]
        cmp al, '}'
        je .p3_kdone
        cmp al, '<'
        jne .p3_mm_n
        add r14, 1
        lea rdi, [r12 + r14]
        xor rsi, rsi
    .p3_mm_t:
        cmp r14, r13
        jae .done
        cmp byte [r12 + r14], '>'
        je .p3_mm_te
        add rsi, 1
        add r14, 1
        jmp .p3_mm_t
    .p3_mm_te:
        add r14, 1
        test rsi, rsi
        jz .p3_mm_lp
        call xkb_fnv1a
        mov r15d, eax
        xor ecx, ecx
    .p3_mm_res:
        cmp ecx, XKB_MAX_KEYS
        jae .p3_mm_lp
        cmp [rbx + XkbKeymap.kc_hash + rcx * 4], r15d
        je .p3_mm_hit
        add ecx, 1
        jmp .p3_mm_res
    .p3_mm_hit:
        mov al, byte [rsp + frame.cur_mod]
        or [rbx + XkbKeymap.mod_map + rcx], al
        jmp .p3_mm_lp
    .p3_mm_n:
        add r14, 1
        jmp .p3_mm_lp

    .p3_nxt:
        add r14, 1
        jmp .p3_lp

    .done:
        mov eax, [rbx + XkbKeymap.valid]
        jmp .ret
    .fail:
        xor eax, eax
    .ret:
    end
    ret

// ============================================================================
// xkb_lookup(rdi=XkbKeymap*, esi=evdev_u32, edx=raw_xkb_mods_u32, ecx=group_u32) -> eax=sym_u32
// Returns:
//   0                       if unmapped
//   XKB_SP_FLAG | evdev     for special keys
//   XKB_MOD_ONLY_FLAG       for modifier keys
//   1..0x10FFFF             Unicode scalar value
// ============================================================================
align 16
xkb_lookup:
    cmp dword [rdi + XkbKeymap.valid], 0
    je .zero
    cmp esi, XKB_MAX_KEYS
    jae .zero
    and ecx, 1                          // group 0 or 1

    // Compute base = evdev * 8 + grp * 4 in r11d
    mov r11d, esi
    shl r11d, 3
    mov eax, ecx
    shl eax, 2
    add r11d, eax

    // Determine shift level from key_type[evdev*2 + grp]
    mov eax, esi
    shl eax, 1
    add eax, ecx
    movzx r8d, byte [rdi + XkbKeymap.key_type + rax]
    xor r9d, r9d                        // default level = 0
    cmp r8d, [rdi + XkbKeymap.type_cnt]
    jae .auto_lvl

    // Use compiled XkbType
    imul r8d, XkbType.SIZE
    lea r10, [rdi + XkbKeymap.types + r8]
    movzx eax, byte [r10 + XkbType.mod_mask]
    and eax, edx                        // masked_mods = raw_mods & mod_mask
    movzx r8d, byte [r10 + XkbType.map_cnt]
    xor r9d, r9d
.ml_lp:
    cmp r9d, r8d
    jae .lvl_zero
    cmp byte [r10 + XkbType.map_mods + r9], al
    je .ml_hit
    add r9d, 1
    jmp .ml_lp
.ml_hit:
    movzx r9d, byte [r10 + XkbType.map_lvl + r9]
    jmp .fetch_sym
.lvl_zero:
    xor r9d, r9d
    jmp .fetch_sym

.auto_lvl:
    // Smart auto-level fallback when no explicit xkb_type is attached:
    //   - Shift selects level 1
    //   - CapsLock (Lock) XORs level 1 ONLY for alphabetic base keys ('a'..'z', Latin-1 lowercase)
    //   - AltGr (Mod5 / LevelThree) adds 2
    test edx, XKB_MOD_SHIFT
    jz .auto_chk_lock
    mov r9d, 1
.auto_chk_lock:
    test edx, XKB_MOD_LOCK
    jz .auto_chk_altgr
    mov eax, [rdi + XkbKeymap.syms + r11 * 4]
    cmp eax, 'a'
    jb .auto_chk_altgr
    cmp eax, 'z'
    jbe .auto_toggle_lock
    cmp eax, 0x00E0
    jb .auto_chk_altgr
    cmp eax, 0x00FE
    ja .auto_chk_altgr
    cmp eax, 0x00F7                     // division sign is not a letter
    je .auto_chk_altgr
.auto_toggle_lock:
    xor r9d, 1
.auto_chk_altgr:
    test edx, XKB_MOD_MOD5
    jz .fetch_sym
    add r9d, 2

.fetch_sym:
    cmp r9d, XKB_MAX_LEVELS
    jae .fallback_l0
    lea eax, [r11d + r9d]
    mov eax, [rdi + XkbKeymap.syms + rax * 4]
    test eax, eax
    jnz .ret
.fallback_l0:
    mov eax, [rdi + XkbKeymap.syms + r11 * 4]
    ret

.zero:
    xor eax, eax
.ret:
    ret

// ============================================================================
// xkb_sym_to_canon_evdev(edi=base_sym_u32) -> eax=canon_evdev_u32
// Maps base keysym to canonical Linux QWERTY evdev code for layout-independent
// shortcuts (wtype, QWERTY, AZERTY, Dvorak, Colemak). Returns 0 if unmapped.
// ============================================================================
align 16
xkb_sym_to_canon_evdev:
    // Special key: XKB_SP_FLAG | ev -> ev
    test edi, XKB_SP_FLAG
    jz .chk_alpha
    mov eax, edi
    and eax, 0xFF
    ret

.chk_alpha:
    // Ignore modifier-only or non-ASCII
    cmp edi, 0x7F
    ja .zero
    mov eax, edi
    // Fold 'A'..'Z' -> 'a'..'z'
    cmp eax, 'A'
    jb .chk_digits
    cmp eax, 'Z'
    ja .chk_lower
    add eax, 32
.chk_lower:
    cmp eax, 'a'
    jb .chk_punct
    cmp eax, 'z'
    ja .zero
    sub eax, 'a'
    lea rcx, [rel xkb_alpha_evdev_tbl]
    movzx eax, byte [rcx + rax]
    ret

.chk_digits:
    cmp eax, '1'
    jb .chk_punct
    cmp eax, '9'
    ja .chk_punct
    sub eax, '1' - 2                    // '1'..'9' -> 2..10
    ret

.chk_punct:
    cmp eax, '0'
    je .is_0
    cmp eax, '-'
    je .is_minus
    cmp eax, '='
    je .is_equal
    cmp eax, '['
    je .is_lbrack
    cmp eax, ']'
    je .is_rbrack
.zero:
    xor eax, eax
    ret
.is_0:
    mov eax, 11
    ret
.is_minus:
    mov eax, 12
    ret
.is_equal:
    mov eax, 13
    ret
.is_lbrack:
    mov eax, 26
    ret
.is_rbrack:
    mov eax, 27
    ret

// ============================================================================
// Read-Only Lookup Tables (in region text)
// ============================================================================

align 8
// QWERTY evdev codes for 'a'..'z'
xkb_alpha_evdev_tbl:
    byte 30, 48, 46, 32, 18, 33, 34, 35, 23, 36, 37, 38, 50  // a..m
    byte 49, 24, 25, 16, 19, 31, 20, 22, 47, 17, 45, 21, 44  // n..z

align 8
// Verified FNV-1a 32-bit hash table: (hash, sym_u32), 0-terminated
xkb_sym_table:
    // Special keys (XKB_SP_FLAG | canonical_evdev)
    dword 0xCC01B1DF, XKB_SP_FLAG | 28         // Return
    dword 0x43E9CAF7, XKB_SP_FLAG | 28         // KP_Enter
    dword 0xB7BB7226, XKB_SP_FLAG | 1          // Escape
    dword 0xFB8358EC, XKB_SP_FLAG | 15         // Tab
    dword 0xA5AC4A56, XKB_SP_FLAG | 15         // ISO_Left_Tab
    dword 0x06DDDC6C, XKB_SP_FLAG | 14         // BackSpace
    dword 0x5797EA6A, XKB_SP_FLAG | 111        // Delete
    dword 0xFE8EC2E0, XKB_SP_FLAG | 111        // KP_Delete
    dword 0x0F317948, XKB_SP_FLAG | 110        // Insert
    dword 0xF116DEB2, XKB_SP_FLAG | 110        // KP_Insert
    dword 0x42F35940, XKB_SP_FLAG | 103        // Up
    dword 0x29E632F6, XKB_SP_FLAG | 103        // KP_Up
    dword 0xA4995035, XKB_SP_FLAG | 108        // Down
    dword 0x7632E65F, XKB_SP_FLAG | 108        // KP_Down
    dword 0x92773890, XKB_SP_FLAG | 105        // Left
    dword 0x1E3655BA, XKB_SP_FLAG | 105        // KP_Left
    dword 0x1E9E9F85, XKB_SP_FLAG | 106        // Right
    dword 0x8DCC9D87, XKB_SP_FLAG | 106        // KP_Right
    dword 0x52F50EAE, XKB_SP_FLAG | 102        // Home
    dword 0x4D635470, XKB_SP_FLAG | 102        // KP_Home
    dword 0xCF93764A, XKB_SP_FLAG | 107        // End
    dword 0xB3AA5430, XKB_SP_FLAG | 107        // KP_End
    dword 0xF0345857, XKB_SP_FLAG | 104        // Prior
    dword 0x61203A5E, XKB_SP_FLAG | 104        // Page_Up
    dword 0x5E10DDE5, XKB_SP_FLAG | 104        // KP_Prior
    dword 0x1F34DBA0, XKB_SP_FLAG | 104        // KP_Page_Up
    dword 0xDCE2DA08, XKB_SP_FLAG | 109        // Next
    dword 0xC12433A7, XKB_SP_FLAG | 109        // Page_Down
    dword 0xE406F79A, XKB_SP_FLAG | 109        // KP_Next
    dword 0x52453D95, XKB_SP_FLAG | 109        // KP_Page_Down
    dword 0x13D2BB98, XKB_SP_FLAG | 59         // F1
    dword 0x16D2C051, XKB_SP_FLAG | 60         // F2
    dword 0x15D2BEBE, XKB_SP_FLAG | 61         // F3
    dword 0x18D2C377, XKB_SP_FLAG | 62         // F4
    dword 0x17D2C1E4, XKB_SP_FLAG | 63         // F5
    dword 0x1AD2C69D, XKB_SP_FLAG | 64         // F6
    dword 0x19D2C50A, XKB_SP_FLAG | 65         // F7
    dword 0x0CD2B093, XKB_SP_FLAG | 66         // F8
    dword 0x0BD2AF00, XKB_SP_FLAG | 67         // F9
    dword 0xDCBD6978, XKB_SP_FLAG | 68         // F10
    dword 0xDDBD6B0B, XKB_SP_FLAG | 87         // F11
    dword 0xDEBD6C9E, XKB_SP_FLAG | 88         // F12
    // Modifier keys (XKB_MOD_ONLY_FLAG)
    dword 0x1836FDEC, XKB_MOD_ONLY_FLAG        // Shift_L
    dword 0x2E37208E, XKB_MOD_ONLY_FLAG        // Shift_R
    dword 0x3A64306D, XKB_MOD_ONLY_FLAG        // Control_L
    dword 0x1C640133, XKB_MOD_ONLY_FLAG        // Control_R
    dword 0xB2A3564F, XKB_MOD_ONLY_FLAG        // Alt_L
    dword 0xA8A34691, XKB_MOD_ONLY_FLAG        // Alt_R
    dword 0x9CFF9D8B, XKB_MOD_ONLY_FLAG        // Meta_L
    dword 0xAAFFB395, XKB_MOD_ONLY_FLAG        // Meta_R
    dword 0x71C93247, XKB_MOD_ONLY_FLAG        // Super_L
    dword 0x57C90959, XKB_MOD_ONLY_FLAG        // Super_R
    dword 0x50CCB07A, XKB_MOD_ONLY_FLAG        // Hyper_L
    dword 0x32CC8140, XKB_MOD_ONLY_FLAG        // Hyper_R
    dword 0x94103042, XKB_MOD_ONLY_FLAG        // Caps_Lock
    dword 0x0662CA1F, XKB_MOD_ONLY_FLAG        // Shift_Lock
    dword 0x4901802B, XKB_MOD_ONLY_FLAG        // Num_Lock
    dword 0x95E90FA6, XKB_MOD_ONLY_FLAG        // Scroll_Lock
    dword 0xA503BDDF, XKB_MOD_ONLY_FLAG        // ISO_Level3_Shift
    dword 0x1C2F227D, XKB_MOD_ONLY_FLAG        // ISO_Level5_Shift
    dword 0x7D231D57, XKB_MOD_ONLY_FLAG        // Mode_switch
    // ASCII punctuation
    dword 0x3553E285, 0x20                     // space
    dword 0x28B1494D, 0x21                     // exclam
    dword 0xF1025367, 0x22                     // quotedbl
    dword 0x89C104D1, 0x23                     // numbersign
    dword 0xF364BD3F, 0x24                     // dollar
    dword 0x75F9FA5A, 0x25                     // percent
    dword 0xEBB16704, 0x26                     // ampersand
    dword 0xDFF65064, 0x27                     // apostrophe
    dword 0xD8B00142, 0x28                     // parenleft
    dword 0xB75888AF, 0x29                     // parenright
    dword 0xEF8A6081, 0x2A                     // asterisk
    dword 0xC4ADC675, 0x2B                     // plus
    dword 0xBFFA8578, 0x2C                     // comma
    dword 0xF7FA3DAF, 0x2D                     // minus
    dword 0x99C94704, 0x2E                     // period
    dword 0xCB73E8EA, 0x2F                     // slash
    dword 0x497E753C, 0x3A                     // colon
    dword 0x0415D01E, 0x3B                     // semicolon
    dword 0x216B57B8, 0x3C                     // less
    dword 0x2F7508EF, 0x3D                     // equal
    dword 0x50C80B99, 0x3E                     // greater
    dword 0x06D5A845, 0x3F                     // question
    dword 0x57251588, 0x40                     // at
    dword 0x24FCE6CA, 0x5B                     // bracketleft
    dword 0x6F17FB77, 0x5C                     // backslash
    dword 0x793FFC17, 0x5D                     // bracketright
    dword 0x99783799, 0x5E                     // asciicircum
    dword 0x34FDBABD, 0x5F                     // underscore
    dword 0x9068BB32, 0x60                     // grave
    dword 0xC02D8749, 0x7B                     // braceleft
    dword 0x76B77D1A, 0x7C                     // bar
    dword 0x005757EA, 0x7D                     // braceright
    dword 0x447E37D6, 0x7E                     // asciitilde
    // Keypad digits & operators
    dword 0x9CD26029, 0x30                     // KP_0
    dword 0x9BD25E96, 0x31                     // KP_1
    dword 0x9AD25D03, 0x32                     // KP_2
    dword 0x99D25B70, 0x33                     // KP_3
    dword 0xA0D26675, 0x34                     // KP_4
    dword 0x9FD264E2, 0x35                     // KP_5
    dword 0x9ED2634F, 0x36                     // KP_6
    dword 0x9DD261BC, 0x37                     // KP_7
    dword 0xA4D26CC1, 0x38                     // KP_8
    dword 0xA3D26B2E, 0x39                     // KP_9
    dword 0xE52A6E86, 0x2B                     // KP_Add
    dword 0x98502637, 0x2D                     // KP_Subtract
    dword 0xB58DDF8B, 0x2A                     // KP_Multiply
    dword 0x45198E8A, 0x2F                     // KP_Divide
    dword 0x89F05D1A, 0x2E                     // KP_Decimal
    dword 0xC2E32169, 0x3D                     // KP_Equal
    dword 0x3A0A5EAF, 0x20                     // KP_Space
    dword 0x061F65DA, XKB_SP_FLAG | 15         // KP_Tab
    // Common European Latin-1 & Euro
    dword 0xDCE7BC5D, 0x00E4                   // adiaeresis
    dword 0x1D5D1B7D, 0x00C4                   // Adiaeresis
    dword 0xAC383D0F, 0x00F6                   // odiaeresis
    dword 0x7D6A812F, 0x00D6                   // Odiaeresis
    dword 0xC4289591, 0x00FC                   // udiaeresis
    dword 0x3CA109B1, 0x00DC                   // Udiaeresis
    dword 0xCACE6F82, 0x00DF                   // ssharp
    dword 0x8968339C, 0x00E9                   // eacute
    dword 0xFF5E60A1, 0x00E8                   // egrave
    dword 0x4235DA1E, 0x00EA                   // ecircumflex
    dword 0xC2989ACD, 0x00E0                   // agrave
    dword 0x4C44B630, 0x00E7                   // ccedilla
    dword 0x2D2DF8B1, 0x00F9                   // ugrave
    dword 0xFCDD0CCC, 0x00A7                   // section
    dword 0x98D3BE69, 0x00B0                   // degree
    dword 0x582E1177, 0x00B5                   // mu
    dword 0xE1CBE609, 0x20AC                   // EuroSign
    dword 0x4E88AE7D, 0x00A3                   // sterling
    dword 0x28770CBA, 0x00B2                   // twosuperior
    dword 0xD33350C4, 0x00B3                   // threesuperior
    dword 0xD129BBA8, 0x00B9                   // onesuperior
    dword 0x00000000, 0x00000000               // sentinel

end
