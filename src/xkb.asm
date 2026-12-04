// src/xkb.asm — Pure-Assembly XKB Text Keymap Compiler & Lookup
// Zero dependencies, zero OS calls, zero heap allocations.
// All code and read-only tables live inside `region text, align=16`.
// Compiles standard multi-layout XKB keymaps (US/DE/FR/etc.) and synthetic
// `wtype` keymaps sent over Wayland `wl_keyboard.keymap`.

if_arch x86
    bits 64
end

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
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.arg2, abi.arg3, abi.t0, abi.t1, flags
    stack_max 0
    stack_net 0
end

contract xkb_mod_name_bit
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.arg2, abi.arg3, flags
    stack_max 0
    stack_net 0
end

contract xkb_keysym_to_sym
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 16
    stack_net 0
end

contract xkb_compile
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 128
    stack_net 0
end

contract xkb_lookup
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3
    outputs   abi.ret0
    clobbers  abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 0
    stack_net 0
end

contract xkb_sym_to_canon_evdev
    inputs    abi.arg0
    outputs   abi.ret0
    clobbers  abi.arg1, abi.arg2, flags
    stack_max 0
    stack_net 0
end

// ============================================================================
// Implementation & Read-Only Tables (all inside region text)
// ============================================================================

region text, align=16

// xkb_fnv1a(arg0=str, arg1=len) -> ret0=FNV-1a 32-bit hash
xkb_fnv1a:
    do
        let ptr @ abi.arg0, len @ abi.arg1
        let hash @ abi.arg2, idx @ abi.arg3, prime @ abi.t0, bval @ abi.t1
        let res @ abi.ret0
        movi @hash, 0x811C9DC5
        movi @prime, 0x01000193
        idx = 0
        while idx <u len do
            bval = mem8[ptr + idx]
            hash:32 ~= bval:32
            hash:32 *= prime:32
            idx += 1
        end
        res:32 = hash:32
        ret
    end

// xkb_mod_name_bit(arg0=name, arg1=len) -> ret0=XKB_MOD_* bitmask (0 if unknown)
align 16
xkb_mod_name_bit:
    do
        let name @ abi.arg0, len @ abi.arg1
        let c0 @ abi.arg2, c1 @ abi.arg3
        let res @ abi.ret0

        if len == 0 then
            res = 0
            ret
        end
        c0 = mem8[name]

        if len == 5 then
            if c0:32 == 'S' then
                c1 = mem8[name + 1]
                if c1:32 == 'h' then        // Shift
                    res = XKB_MOD_SHIFT
                    ret
                end
                if c1:32 == 'u' then        // Super
                    res = XKB_MOD_MOD4
                    ret
                end
            end
            res = 0
            ret
        end

        if len == 4 then
            if c0:32 == 'L' then            // Lock
                res = XKB_MOD_LOCK
                ret
            end
            if c0:32 == 'M' then            // Mod1..Mod5
                c1 = mem8[name + 3]
                if c1:32 == '1' then
                    res = XKB_MOD_MOD1
                    ret
                end
                if c1:32 == '2' then
                    res = XKB_MOD_MOD2
                    ret
                end
                if c1:32 == '3' then
                    res = XKB_MOD_MOD3
                    ret
                end
                if c1:32 == '4' then
                    res = XKB_MOD_MOD4
                    ret
                end
                if c1:32 == '5' then
                    res = XKB_MOD_MOD5
                    ret
                end
            end
            res = 0
            ret
        end

        if len == 7 then
            if c0:32 == 'C' then            // Control
                res = XKB_MOD_CTRL
                ret
            end
            if c0:32 == 'N' then            // NumLock
                res = XKB_MOD_MOD2
                ret
            end
            res = 0
            ret
        end

        if len == 3 then
            if c0:32 == 'A' then            // Alt
                res = XKB_MOD_MOD1
                ret
            end
            res = 0
            ret
        end

        if len == 10 then
            if c0:32 == 'L' then            // LevelThree
                res = XKB_MOD_MOD5
                ret
            end
            res = 0
            ret
        end

        if len == 9 then
            if c0:32 == 'L' then            // LevelFive
                res = XKB_MOD_MOD3
                ret
            end
            res = 0
            ret
        end

        res = 0
        ret
    end

// xkb_keysym_to_sym(arg0=sym_name, arg1=len) -> ret0=sym_u32 (0 if unknown)
align 16
xkb_keysym_to_sym:
    do
        let sym_name @ abi.arg0, len @ abi.arg1
        let c0 @ abi.arg2, acc @ abi.arg3, idx @ abi.arg4, is_u @ abi.arg5
        let tmp @ abi.t0, t1 @ abi.t1
        let res @ abi.ret0

        frame save abi.lr, align 16
            if len == 0 then
                goto .zero
            end
            // Single ASCII character ("a", "A", "1", etc.)
            if len == 1 then
                c0 = mem8[sym_name]
                res:32 = c0:32
                goto .ret
            end

            c0 = mem8[sym_name]
            // Uxxxx / Uxxxxxx Unicode hex keysym (e.g. U256d, U00E9, U1F680)
            if c0:32 == 'U' then
                if len <u 5 then
                    goto .tbl_lookup
                end
                if len >u 7 then
                    goto .tbl_lookup
                end
                idx = 1
                is_u = 1                    // flag: Uxxxx form
                goto .parse_hex
            end

            // 0x... hex keysym literal
            if len <u 3 then
                goto .tbl_lookup
            end
            if c0:32 ~= '0' then
                goto .tbl_lookup
            end
            c0 = mem8[sym_name + 1]
            if c0:32 ~= 'x' then
                if c0:32 ~= 'X' then
                    goto .tbl_lookup
                end
            end
            idx = 2
            is_u = 0                        // flag: 0x... form

        .parse_hex:
            acc = 0
            while idx <u len do
                c0 = mem8[sym_name + idx]
                if c0:32 <u '0' then
                    goto .tbl_lookup
                end
                if c0:32 <=u '9' then
                    c0:32 -= '0'
                elseif c0:32 <u 'A' then
                    goto .tbl_lookup
                elseif c0:32 <=u 'F' then
                    c0:32 -= 55             // 'A' - 10
                elseif c0:32 <u 'a' then
                    goto .tbl_lookup
                elseif c0:32 <=u 'f' then
                    c0:32 -= 87             // 'a' - 10
                else
                    goto .tbl_lookup
                end
                acc:32 <<= 4
                acc:32 |= c0:32
                idx += 1
            end

            if is_u:32 ~= 0 then
                // Uxxxx: must be a valid Unicode scalar value <= 0x10FFFF
                movi @tmp, 0x10FFFF
                if acc:32 >u tmp:32 then
                    goto .zero
                end
                res:32 = acc:32
                goto .ret
            end

            // 0x0100XXXX (X11 Unicode keysym) -> strip 0x01000000
            tmp:32 = acc:32
            tmp:32 &= 0xFF000000
            movi @t1, 0x01000000
            if tmp:32 == t1:32 then
                acc:32 &= 0x00FFFFFF
                movi @tmp, 0x10FFFF
                if acc:32 >u tmp:32 then
                    goto .zero
                end
                res:32 = acc:32
                goto .ret
            end

            // 0x0020..0x00FF -> Latin-1 codepoint directly
            if acc:32 <u 0x0020 then
                goto .zero
            end
            if acc:32 <=u 0x00FF then
                res:32 = acc:32
                goto .ret
            end

            // Standard X11 special keysyms (0xFF00..0xFFFF)
            tmp = 0xFF0D                    // Return
            if acc:32 == tmp:32 then
                movi @res, XKB_SP_FLAG | 28
                goto .ret
            end
            tmp = 0xFF8D                    // KP_Enter
            if acc:32 == tmp:32 then
                movi @res, XKB_SP_FLAG | 28
                goto .ret
            end
            tmp = 0xFF1B                    // Escape
            if acc:32 == tmp:32 then
                movi @res, XKB_SP_FLAG | 1
                goto .ret
            end
            tmp = 0xFF09                    // Tab
            if acc:32 == tmp:32 then
                movi @res, XKB_SP_FLAG | 15
                goto .ret
            end
            tmp = 0xFE20                    // ISO_Left_Tab
            if acc:32 == tmp:32 then
                movi @res, XKB_SP_FLAG | 15
                goto .ret
            end
            tmp = 0xFF08                    // BackSpace
            if acc:32 == tmp:32 then
                movi @res, XKB_SP_FLAG | 14
                goto .ret
            end
            tmp = 0xFFFF                    // Delete
            if acc:32 == tmp:32 then
                movi @res, XKB_SP_FLAG | 111
                goto .ret
            end
            tmp = 0xFF63                    // Insert
            if acc:32 == tmp:32 then
                movi @res, XKB_SP_FLAG | 110
                goto .ret
            end
            tmp = 0xFF50                    // Home
            if acc:32 == tmp:32 then
                movi @res, XKB_SP_FLAG | 102
                goto .ret
            end
            tmp = 0xFF51                    // Left
            if acc:32 == tmp:32 then
                movi @res, XKB_SP_FLAG | 105
                goto .ret
            end
            tmp = 0xFF52                    // Up
            if acc:32 == tmp:32 then
                movi @res, XKB_SP_FLAG | 103
                goto .ret
            end
            tmp = 0xFF53                    // Right
            if acc:32 == tmp:32 then
                movi @res, XKB_SP_FLAG | 106
                goto .ret
            end
            tmp = 0xFF54                    // Down
            if acc:32 == tmp:32 then
                movi @res, XKB_SP_FLAG | 108
                goto .ret
            end
            tmp = 0xFF55                    // Prior / Page_Up
            if acc:32 == tmp:32 then
                movi @res, XKB_SP_FLAG | 104
                goto .ret
            end
            tmp = 0xFF56                    // Next / Page_Down
            if acc:32 == tmp:32 then
                movi @res, XKB_SP_FLAG | 109
                goto .ret
            end
            tmp = 0xFF57                    // End
            if acc:32 == tmp:32 then
                movi @res, XKB_SP_FLAG | 107
                goto .ret
            end

            // F1..F10: 0xFFBE..0xFFC7 -> 59..68
            tmp = 0xFFBE
            if acc:32 >=u tmp:32 then
                t1 = 0xFFC7
                if acc:32 <=u t1:32 then
                    acc:32 -= tmp:32
                    acc:32 += 59
                    acc:32 |= XKB_SP_FLAG
                    res:32 = acc:32
                    goto .ret
                end
                tmp = 0xFFC8                // F11
                if acc:32 == tmp:32 then
                    movi @res, XKB_SP_FLAG | 87
                    goto .ret
                end
                tmp = 0xFFC9                // F12
                if acc:32 == tmp:32 then
                    movi @res, XKB_SP_FLAG | 88
                    goto .ret
                end
            end

            // Modifiers: 0xFFE1..0xFFEE
            tmp = 0xFFE1
            if acc:32 <u tmp:32 then
                goto .zero
            end
            tmp = 0xFFEE
            if acc:32 >u tmp:32 then
                goto .zero
            end
            movi @res, XKB_MOD_ONLY_FLAG
            goto .ret

        .tbl_lookup:
            invoke xkb_fnv1a                // ret0 = FNV-1a 32-bit hash
            c0:32 = res:32
            addr.near @idx, xkb_sym_table
        .tb_lp:
            tmp = mem32[idx]
            if tmp:32 == 0 then
                goto .zero
            end
            if tmp:32 == c0:32 then
                tmp = mem32[idx + 4]
                res:32 = tmp:32
                goto .ret
            end
            idx += 8
            goto .tb_lp

        .zero:
            res = 0
        .ret:
        end
        ret
    end

// ============================================================================
// xkb_compile(arg0=XkbKeymap*, arg1=text_ptr, arg2=text_len) -> ret0 (1=ok, 0=fail)
// Compiles an XKB keymap string in 3 passes:
//   Pass 1: xkb_keycodes -> <NAME> = code; (evdev = code - 8)
//   Pass 2: xkb_types    -> type "NAME" { modifiers=...; map[...]=LevelN; }
//   Pass 3: xkb_symbols  -> key <NAME> { type=...; [ ... ] / symbols[GroupN]=[ ... ] }
//                           plus modifier_map <Mod> { <NAME>, ... }
// ============================================================================
align 16
xkb_compile:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2
        let a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
        let t0 @ abi.t0, t1 @ abi.t1
        let res @ abi.ret0
        let km @ abi.s0, txt @ abi.s1, tlen @ abi.s2, pos @ abi.s3, tmp_s @ abi.s4

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, locals(cur_type_ptr: u64, cur_combo: u32, cur_ev: u32, cur_grp: u32, cur_lvl: u32, cur_mod: u32, type_has_grp: u32, pad0: u32), align 16
            km = a0
            txt = a1
            tlen = a2

            // Zero XkbKeymap (11272 bytes = 1409 qwords)
            t0 = 0
            a3 = XkbKeymap.SIZE >> 3
            a4 = km
            while a3:32 ~= 0 do
                mem64[a4] = t0
                a4 += 8
                a3:32 -= 1
            end

            // Initialize key_type[0..511] = 0xFF (auto)
            a4 = km
            a4 += XkbKeymap.key_type
            a3 = 512
            t0 = 0xFF
            while a3:32 ~= 0 do
                a3:32 -= 1
                mem8[a4 + a3] = t0
            end

            if txt == 0 then
                goto .fail
            end
            if tlen == 0 then
                goto .fail
            end

            // ============================================================
            // PASS 1: Scan xkb_keycodes for `<NAME> = <num>;`
            // ============================================================
            pos = 0
        .p1_find:
            a4 = pos
            a4 += 12
            if a4 >=u tlen then
                goto .p2_start
            end
            a4 = txt
            a4 += pos
            t0 = mem32[a4]
            movi @t1, 0x5F626B78            // "xkb_"
            if t0:32 == t1:32 then
                t0 = mem32[a4 + 4]
                movi @t1, 0x6379656B        // "keyc"
                if t0:32 == t1:32 then
                    goto .p1_in_sec
                end
            end
            pos += 1
            goto .p1_find

        .p1_in_sec:
        .p1_ob:
            if pos >=u tlen then
                goto .p2_start
            end
            t0 = mem8[txt + pos]
            if t0:32 == '{' then
                goto .p1_scan
            end
            pos += 1
            goto .p1_ob

        .p1_scan:
            pos += 1
        .p1_lp:
            if pos >=u tlen then
                goto .p2_start
            end
            t0 = mem8[txt + pos]
            if t0:32 == '}' then
                goto .p2_start
            end
            if t0:32 ~= '<' then
                pos += 1
                goto .p1_lp
            end
            // Hash chars between '<' and '>' into tmp_s
            pos += 1
            a0 = txt
            a0 += pos
            a1 = 0
        .p1_t_lp:
            if pos >=u tlen then
                goto .p2_start
            end
            t0 = mem8[txt + pos]
            if t0:32 == '>' then
                goto .p1_t_end
            end
            a1 += 1
            pos += 1
            goto .p1_t_lp
        .p1_t_end:
            pos += 1
            if a1 == 0 then
                goto .p1_lp
            end
            invoke xkb_fnv1a
            tmp_s:32 = res:32
            // Skip whitespace, expect '='
        .p1_sp1:
            if pos >=u tlen then
                goto .p2_start
            end
            t0 = mem8[txt + pos]
            if t0:32 == ' ' then
                pos += 1
                goto .p1_sp1
            end
            if t0:32 == 9 then
                pos += 1
                goto .p1_sp1
            end
            if t0:32 ~= '=' then
                goto .p1_lp
            end
            pos += 1
        .p1_sp2:
            if pos >=u tlen then
                goto .p2_start
            end
            t0 = mem8[txt + pos]
            if t0:32 == ' ' then
                pos += 1
                goto .p1_sp2
            end
            if t0:32 == 9 then
                pos += 1
                goto .p1_sp2
            end
            // Parse decimal keycode (if '<', this was an alias — 0 digits parsed -> skipped)
            a2 = 0                          // val
            a3 = 0                          // digit count
            t1 = 10
        .p1_n_lp:
            if pos >=u tlen then
                goto .p1_n_done
            end
            t0 = mem8[txt + pos]
            if t0:32 <u '0' then
                goto .p1_n_done
            end
            if t0:32 >u '9' then
                goto .p1_n_done
            end
            t0:32 -= '0'
            a2:32 *= t1:32
            a2:32 += t0:32
            a3:32 += 1
            pos += 1
            goto .p1_n_lp
        .p1_n_done:
            if a3:32 == 0 then
                goto .p1_lp
            end
            // evdev = xkb_code - 8
            if a2:32 <u 8 then
                goto .p1_lp
            end
            a2:32 -= 8
            if a2:32 >=u XKB_MAX_KEYS then
                goto .p1_lp
            end
            a4 = km
            a4 += XkbKeymap.kc_hash
            mem32[a4 + a2 * 4] = tmp_s
            goto .p1_lp

            // ============================================================
            // PASS 2: Scan xkb_types for `type "NAME" { modifiers=...; map[...]=LevelN; }`
            // ============================================================
        .p2_start:
            pos = 0
        .p2_find:
            a4 = pos
            a4 += 9
            if a4 >=u tlen then
                goto .p3_start
            end
            a4 = txt
            a4 += pos
            t0 = mem32[a4]
            movi @t1, 0x5F626B78            // "xkb_"
            if t0:32 == t1:32 then
                t0 = mem32[a4 + 4]
                movi @t1, 0x65707974        // "type"
                if t0:32 == t1:32 then
                    goto .p2_in_sec
                end
            end
            pos += 1
            goto .p2_find

        .p2_in_sec:
        .p2_ob:
            if pos >=u tlen then
                goto .p3_start
            end
            t0 = mem8[txt + pos]
            if t0:32 == '{' then
                goto .p2_body
            end
            pos += 1
            goto .p2_ob

        .p2_body:
            pos += 1
            tmp_s = 1                       // brace depth = 1
        .p2_lp:
            if pos >=u tlen then
                goto .p3_start
            end
            t0 = mem8[txt + pos]
            if t0:32 == '{' then
                tmp_s:32 += 1
                pos += 1
                goto .p2_lp
            end
            if t0:32 == '}' then
                tmp_s:32 -= 1
                pos += 1
                if tmp_s:32 == 0 then
                    goto .p3_start
                end
                goto .p2_lp
            end

            // Match `type` followed by whitespace and `"` at depth 1
            if tmp_s:32 ~= 1 then
                pos += 1
                goto .p2_lp
            end
            a4 = pos
            a4 += 6
            if a4 >=u tlen then
                goto .p3_start
            end
            a4 = txt
            a4 += pos
            t0 = mem32[a4]
            movi @t1, 0x65707974            // "type"
            if t0:32 ~= t1:32 then
                pos += 1
                goto .p2_lp
            end
            t0 = mem8[a4 + 4]
            if t0:32 ~= ' ' then
                if t0:32 ~= 9 then
                    pos += 1
                    goto .p2_lp
                end
            end
            pos += 5
        .p2_t_findq:
            if pos >=u tlen then
                goto .p3_start
            end
            t0 = mem8[txt + pos]
            if t0:32 == ' ' then
                pos += 1
                goto .p2_t_findq
            end
            if t0:32 == 9 then
                pos += 1
                goto .p2_t_findq
            end
            if t0:32 ~= '"' then
                goto .p2_lp
            end

            pos += 1
            a0 = txt
            a0 += pos
            a1 = 0
        .p2_tn_lp:
            if pos >=u tlen then
                goto .p3_start
            end
            t0 = mem8[txt + pos]
            if t0:32 == '"' then
                goto .p2_tn_end
            end
            a1 += 1
            pos += 1
            goto .p2_tn_lp
        .p2_tn_end:
            pos += 1
            invoke xkb_fnv1a                // res = type name hash
            a5:32 = res:32
            a3 = mem32[km + XkbKeymap.type_cnt]
            if a3:32 >=u XKB_MAX_TYPES then
                goto .p2_lp
            end
            t0 = XkbType.SIZE
            a2:32 = a3:32
            a2:32 *= t0:32
            a4 = XkbKeymap.types
            a4 += km
            a4 += a2
            mem32[a4 + XkbType.name_hash] = a5
            t0 = 0
            mem8[a4 + XkbType.mod_mask] = t0
            mem8[a4 + XkbType.map_cnt] = t0
            mem64[stack + frame.cur_type_ptr] = a4
            a3:32 += 1
            mem32[km + XkbKeymap.type_cnt] = a3

            // Find '{' of this type block
        .p2_tob:
            if pos >=u tlen then
                goto .p3_start
            end
            t0 = mem8[txt + pos]
            if t0:32 == '{' then
                goto .p2_tbody
            end
            pos += 1
            goto .p2_tob

        .p2_tbody:
            pos += 1
        .p2_tlp:
            if pos >=u tlen then
                goto .p3_start
            end
            t0 = mem8[txt + pos]
            if t0:32 == '}' then
                pos += 1
                goto .p2_lp
            end
            // Check "modifiers" (9 chars)
            a4 = pos
            a4 += 9
            if a4 >=u tlen then
                goto .p2_chk_map
            end
            a4 = txt
            a4 += pos
            t0 = mem32[a4]
            movi @t1, 0x69646F6D            // "modi"
            if t0:32 ~= t1:32 then
                goto .p2_chk_map
            end
            t0 = mem32[a4 + 4]
            movi @t1, 0x72656966            // "fier"
            if t0:32 ~= t1:32 then
                goto .p2_chk_map
            end
            pos += 9
        .p2_meq:
            if pos >=u tlen then
                goto .p3_start
            end
            t0 = mem8[txt + pos]
            if t0:32 == '=' then
                goto .p2_mlist
            end
            pos += 1
            goto .p2_meq
        .p2_mlist:
            pos += 1
        .p2_m_tok:
            if pos >=u tlen then
                goto .p3_start
            end
            t0 = mem8[txt + pos]
            if t0:32 == ';' then
                pos += 1
                goto .p2_tlp
            end
            if t0:32 == ' ' then
                pos += 1
                goto .p2_m_tok
            end
            if t0:32 == '+' then
                pos += 1
                goto .p2_m_tok
            end
            if t0:32 == 9 then
                pos += 1
                goto .p2_m_tok
            end
            a0 = txt
            a0 += pos
            a1 = 0
        .p2_m_id:
            if pos >=u tlen then
                goto .p2_m_eval
            end
            t0 = mem8[txt + pos]
            if t0:32 <u '0' then
                goto .p2_m_eval
            end
            if t0:32 >u 'z' then
                goto .p2_m_eval
            end
            a1 += 1
            pos += 1
            goto .p2_m_id
        .p2_m_eval:
            if a1 == 0 then
                pos += 1
                goto .p2_m_tok
            end
            invoke xkb_mod_name_bit
            t1:32 = res:32
            a4 = mem64[stack + frame.cur_type_ptr]
            t0 = mem8[a4 + XkbType.mod_mask]
            t0:32 |= t1:32
            mem8[a4 + XkbType.mod_mask] = t0
            goto .p2_m_tok

        .p2_chk_map:
            // Check "map[" (4 chars)
            a4 = pos
            a4 += 4
            if a4 >=u tlen then
                pos += 1
                goto .p2_tlp
            end
            a4 = txt
            a4 += pos
            t0 = mem32[a4]
            movi @t1, 0x5B70616D            // "map["
            if t0:32 ~= t1:32 then
                pos += 1
                goto .p2_tlp
            end
            pos += 4
            t0 = 0
            mem32[stack + frame.cur_combo] = t0
        .p2_map_tok:
            if pos >=u tlen then
                goto .p3_start
            end
            t0 = mem8[txt + pos]
            if t0:32 == ']' then
                goto .p2_map_lvl
            end
            if t0:32 == ' ' then
                pos += 1
                goto .p2_map_tok
            end
            if t0:32 == '+' then
                pos += 1
                goto .p2_map_tok
            end
            if t0:32 == 9 then
                pos += 1
                goto .p2_map_tok
            end
            a0 = txt
            a0 += pos
            a1 = 0
        .p2_map_id:
            if pos >=u tlen then
                goto .p2_map_ev
            end
            t0 = mem8[txt + pos]
            if t0:32 <u '0' then
                goto .p2_map_ev
            end
            if t0:32 >u 'z' then
                goto .p2_map_ev
            end
            a1 += 1
            pos += 1
            goto .p2_map_id
        .p2_map_ev:
            if a1 == 0 then
                pos += 1
                goto .p2_map_tok
            end
            invoke xkb_mod_name_bit
            t1:32 = res:32
            t0 = mem32[stack + frame.cur_combo]
            t0:32 |= t1:32
            mem32[stack + frame.cur_combo] = t0
            goto .p2_map_tok

        .p2_map_lvl:
            // Scan forward to "Level<1..4>" OR bare "<1..4>" after '=' before ';'
        .p2_lvl_sc:
            if pos >=u tlen then
                goto .p3_start
            end
            t0 = mem8[txt + pos]
            if t0:32 == ';' then
                pos += 1
                goto .p2_tlp
            end
            if t0:32 >=u '1' then
                if t0:32 <=u '4' then
                    goto .p2_got_lvl
                end
            end
            if t0:32 == 'L' then
                a4 = pos
                a4 += 5
                if a4 >=u tlen then
                    pos += 1
                    goto .p2_tlp
                end
                a4 = txt
                a4 += pos
                t0 = mem32[a4 + 1]
                movi @t1, 0x6C657665        // "evel"
                if t0:32 == t1:32 then
                    t0 = mem8[a4 + 5]
                    if t0:32 >=u '1' then
                        if t0:32 <=u '4' then
                            pos += 5
                            goto .p2_got_lvl
                        end
                    end
                end
            end
            pos += 1
            goto .p2_lvl_sc
        .p2_got_lvl:
            t0:32 -= '1'                    // 0-based level 0..3
            a4 = mem64[stack + frame.cur_type_ptr]
            a3 = mem8[a4 + XkbType.map_cnt]
            if a3:32 >=u XKB_MAX_MAP_ENTS then
                pos += 1
                goto .p2_lvl_sc
            end
            a5 = mem8[stack + frame.cur_combo]
            a2 = a4
            a2 += XkbType.map_mods
            mem8[a2 + a3] = a5
            a2 = a4
            a2 += XkbType.map_lvl
            mem8[a2 + a3] = t0
            a3:32 += 1
            mem8[a4 + XkbType.map_cnt] = a3
            pos += 1
            goto .p2_tlp

            // ============================================================
            // PASS 3: Scan xkb_symbols for `key <NAME> { ... }` and `modifier_map`
            // ============================================================
        .p3_start:
            pos = 0
        .p3_find:
            a4 = pos
            a4 += 11
            if a4 >=u tlen then
                goto .done
            end
            a4 = txt
            a4 += pos
            t0 = mem32[a4]
            movi @t1, 0x5F626B78            // "xkb_"
            if t0:32 == t1:32 then
                t0 = mem32[a4 + 4]
                movi @t1, 0x626D7973        // "symb"
                if t0:32 == t1:32 then
                    goto .p3_in_sec
                end
            end
            pos += 1
            goto .p3_find

        .p3_in_sec:
        .p3_ob:
            if pos >=u tlen then
                goto .done
            end
            t0 = mem8[txt + pos]
            if t0:32 == '{' then
                goto .p3_body
            end
            pos += 1
            goto .p3_ob

        .p3_body:
            pos += 1
        .p3_lp:
            if pos >=u tlen then
                goto .done
            end
            t0 = mem8[txt + pos]
            if t0:32 == '}' then
                goto .done
            end

            // Check `key` followed by space/tab (and not mid-identifier)
            a4 = pos
            a4 += 5
            if a4 >=u tlen then
                goto .done
            end
            a4 = txt
            a4 += pos
            t0 = mem8[a4]
            if t0:32 ~= 'k' then
                goto .p3_chk_mm
            end
            t0 = mem8[a4 + 1]
            if t0:32 ~= 'e' then
                goto .p3_chk_mm
            end
            t0 = mem8[a4 + 2]
            if t0:32 ~= 'y' then
                goto .p3_chk_mm
            end
            t0 = mem8[a4 + 3]
            if t0:32 ~= ' ' then
                if t0:32 ~= 9 then
                    goto .p3_chk_mm
                end
            end
            if pos ~= 0 then
                a4 -= 1
                t0 = mem8[a4]
                if t0:32 == '_' then
                    pos += 1
                    goto .p3_lp
                end
                if t0:32 >=u 'a' then
                    if t0:32 <=u 'z' then
                        pos += 1
                        goto .p3_lp
                    end
                end
            end
            pos += 4
            // Skip whitespace to '<'
        .p3_k_sp:
            if pos >=u tlen then
                goto .done
            end
            t0 = mem8[txt + pos]
            if t0:32 == ' ' then
                pos += 1
                goto .p3_k_sp
            end
            if t0:32 == 9 then
                pos += 1
                goto .p3_k_sp
            end
            if t0:32 ~= '<' then
                goto .p3_lp
            end

            // Hash chars inside <NAME> into tmp_s
            pos += 1
            a0 = txt
            a0 += pos
            a1 = 0
        .p3_kt_lp:
            if pos >=u tlen then
                goto .done
            end
            t0 = mem8[txt + pos]
            if t0:32 == '>' then
                goto .p3_kt_end
            end
            a1 += 1
            pos += 1
            goto .p3_kt_lp
        .p3_kt_end:
            pos += 1
            if a1 == 0 then
                goto .p3_skip_kblock
            end
            invoke xkb_fnv1a
            tmp_s:32 = res:32

            // Resolve tmp_s hash -> evdev via kc_hash[0..255]
            a4 = km
            a4 += XkbKeymap.kc_hash
            a3 = 0
        .p3_res_lp:
            if a3:32 >=u XKB_MAX_KEYS then
                goto .p3_skip_kblock
            end
            t0 = mem32[a4 + a3 * 4]
            if t0:32 == tmp_s:32 then
                goto .p3_res_hit
            end
            a3:32 += 1
            goto .p3_res_lp
        .p3_res_hit:
            mem32[stack + frame.cur_ev] = a3
            t0 = 0
            mem32[stack + frame.cur_grp] = t0

            // Find '{' of key block
        .p3_kob:
            if pos >=u tlen then
                goto .done
            end
            t0 = mem8[txt + pos]
            if t0:32 == '{' then
                goto .p3_kbody
            end
            pos += 1
            goto .p3_kob

        .p3_kbody:
            pos += 1
        .p3_klp:
            if pos >=u tlen then
                goto .done
            end
            t0 = mem8[txt + pos]
            if t0:32 == '}' then
                goto .p3_kdone
            end

            // Check `type` (for type="NAME" or type[GroupN]="NAME")
            a4 = pos
            a4 += 5
            if a4 >=u tlen then
                goto .p3_chk_lb
            end
            a4 = txt
            a4 += pos
            t0 = mem32[a4]
            movi @t1, 0x65707974            // "type"
            if t0:32 ~= t1:32 then
                goto .p3_chk_grp
            end
            pos += 4
            t0 = 0
            mem32[stack + frame.cur_grp] = t0
            mem32[stack + frame.type_has_grp] = t0
            t0 = mem8[txt + pos]
            if t0:32 == '[' then
                t0 = 1
                mem32[stack + frame.type_has_grp] = t0
            .p3_tg_lp:
                if pos >=u tlen then
                    goto .done
                end
                t0 = mem8[txt + pos]
                if t0:32 == ']' then
                    goto .p3_t_q
                end
                if t0:32 >=u '1' then
                    if t0:32 <=u '2' then
                        t0:32 -= '1'
                        mem32[stack + frame.cur_grp] = t0
                    end
                end
                pos += 1
                goto .p3_tg_lp
            end
        .p3_t_q:
            if pos >=u tlen then
                goto .done
            end
            t0 = mem8[txt + pos]
            if t0:32 == '"' then
                goto .p3_t_name
            end
            if t0:32 == '}' then
                goto .p3_kdone
            end
            pos += 1
            goto .p3_t_q
        .p3_t_name:
            pos += 1
            a0 = txt
            a0 += pos
            a1 = 0
        .p3_tn_lp:
            if pos >=u tlen then
                goto .done
            end
            t0 = mem8[txt + pos]
            if t0:32 == '"' then
                goto .p3_tn_done
            end
            a1 += 1
            pos += 1
            goto .p3_tn_lp
        .p3_tn_done:
            pos += 1
            invoke xkb_fnv1a                // res = type name hash
            a5:32 = res:32
            a3 = 0
            a2 = mem32[km + XkbKeymap.type_cnt]
            t1 = XkbType.SIZE
        .p3_tf_lp:
            if a3:32 >=u a2:32 then
                goto .p3_klp
            end
            a4:32 = a3:32
            a4:32 *= t1:32
            t0 = XkbKeymap.types
            a4 += t0
            a4 += km
            t0 = mem32[a4 + XkbType.name_hash]
            if t0:32 == a5:32 then
                goto .p3_tf_hit
            end
            a3:32 += 1
            goto .p3_tf_lp
        .p3_tf_hit:
            a2 = mem32[stack + frame.cur_ev]
            a2:32 <<= 1
            a4 = km
            a4 += XkbKeymap.key_type
            t0 = mem32[stack + frame.type_has_grp]
            if t0:32 == 0 then
                // Unqualified `type = "NAME"` applies to both groups
                mem8[a4 + a2] = a3
                a2:32 += 1
                mem8[a4 + a2] = a3
                goto .p3_klp
            end
            t0 = mem32[stack + frame.cur_grp]
            a2:32 += t0:32
            mem8[a4 + a2] = a3
            goto .p3_klp

        .p3_chk_grp:
            // Check `symbols[GroupN]` -> set cur_grp
            a4 = pos
            a4 += 14
            if a4 >=u tlen then
                goto .p3_chk_lb
            end
            a4 = txt
            a4 += pos
            t0 = mem32[a4]
            movi @t1, 0x626D7973            // "symb"
            if t0:32 ~= t1:32 then
                goto .p3_chk_lb
            end
            pos += 7
            t0 = 0
            mem32[stack + frame.cur_grp] = t0
        .p3_sg_lp:
            if pos >=u tlen then
                goto .done
            end
            t0 = mem8[txt + pos]
            if t0:32 == ']' then
                pos += 1
                goto .p3_klp
            end
            if t0:32 >=u '1' then
                if t0:32 <=u '4' then
                    t0:32 -= '1'
                    mem32[stack + frame.cur_grp] = t0
                end
            end
            pos += 1
            goto .p3_sg_lp

        .p3_chk_lb:
            // `[ sym0, sym1, sym2, sym3 ]` -> parse keysym list for cur_grp
            t0 = mem8[txt + pos]
            if t0:32 ~= '[' then
                pos += 1
                goto .p3_klp
            end
            pos += 1
            t0 = 0
            mem32[stack + frame.cur_lvl] = t0
        .p3_sym_lp:
            if pos >=u tlen then
                goto .done
            end
            t0 = mem8[txt + pos]
            if t0:32 == ']' then
                pos += 1
                t0 = mem32[stack + frame.cur_grp]
                t0:32 += 1
                mem32[stack + frame.cur_grp] = t0
                goto .p3_klp
            end
            if t0:32 == '}' then
                goto .p3_kdone
            end
            if t0:32 == ',' then
                t0 = mem32[stack + frame.cur_lvl]
                t0:32 += 1
                mem32[stack + frame.cur_lvl] = t0
                pos += 1
                goto .p3_sym_lp
            end
            if t0:32 == ' ' then
                pos += 1
                goto .p3_sym_lp
            end
            if t0:32 == 9 then
                pos += 1
                goto .p3_sym_lp
            end
            if t0:32 == 10 then
                pos += 1
                goto .p3_sym_lp
            end
            if t0:32 == 13 then
                pos += 1
                goto .p3_sym_lp
            end
            // Read keysym identifier token
            a0 = txt
            a0 += pos
            a1 = 0
        .p3_sym_id:
            if pos >=u tlen then
                goto .p3_sym_eval
            end
            t0 = mem8[txt + pos]
            if t0:32 == ',' then
                goto .p3_sym_eval
            end
            if t0:32 == ']' then
                goto .p3_sym_eval
            end
            if t0:32 == ' ' then
                goto .p3_sym_eval
            end
            if t0:32 == 9 then
                goto .p3_sym_eval
            end
            if t0:32 == 10 then
                goto .p3_sym_eval
            end
            if t0:32 == 13 then
                goto .p3_sym_eval
            end
            a1 += 1
            pos += 1
            goto .p3_sym_id
        .p3_sym_eval:
            a3 = mem32[stack + frame.cur_grp]
            if a3:32 >=u XKB_MAX_GROUPS then
                goto .p3_sym_lp
            end
            a2 = mem32[stack + frame.cur_lvl]
            if a2:32 >=u XKB_MAX_LEVELS then
                goto .p3_sym_lp
            end
            invoke xkb_keysym_to_sym
            t1:32 = res:32
            if t1:32 == 0 then
                goto .p3_sym_lp
            end
            // Store at syms[(cur_ev * 8) + (cur_grp * 4) + cur_lvl]
            a3 = mem32[stack + frame.cur_ev]
            a3:32 <<= 3
            a2 = mem32[stack + frame.cur_grp]
            a2:32 <<= 2
            a3:32 += a2:32
            a2 = mem32[stack + frame.cur_lvl]
            a3:32 += a2:32
            a4 = km
            a4 += XkbKeymap.syms
            mem32[a4 + a3 * 4] = t1
            t0 = 1
            mem32[km + XkbKeymap.valid] = t0
            goto .p3_sym_lp

        .p3_kdone:
            pos += 1
            goto .p3_lp

        .p3_skip_kblock:
            if pos >=u tlen then
                goto .done
            end
            t0 = mem8[txt + pos]
            if t0:32 == '}' then
                goto .p3_kdone
            end
            pos += 1
            goto .p3_skip_kblock

        .p3_chk_mm:
            // Check `modifier_map ` (13 chars)
            a4 = pos
            a4 += 13
            if a4 >=u tlen then
                pos += 1
                goto .p3_lp
            end
            a4 = txt
            a4 += pos
            t0 = mem32[a4]
            movi @t1, 0x69646F6D            // "modi"
            if t0:32 ~= t1:32 then
                pos += 1
                goto .p3_lp
            end
            t0 = mem32[a4 + 8]
            movi @t1, 0x70616D5F            // "_map"
            if t0:32 ~= t1:32 then
                pos += 1
                goto .p3_lp
            end
            pos += 12
        .p3_mm_sp:
            if pos >=u tlen then
                goto .done
            end
            t0 = mem8[txt + pos]
            if t0:32 == ' ' then
                pos += 1
                goto .p3_mm_sp
            end
            if t0:32 == 9 then
                pos += 1
                goto .p3_mm_sp
            end
            a0 = txt
            a0 += pos
            a1 = 0
        .p3_mm_id:
            if pos >=u tlen then
                goto .done
            end
            t0 = mem8[txt + pos]
            if t0:32 == ' ' then
                goto .p3_mm_ev
            end
            if t0:32 == 9 then
                goto .p3_mm_ev
            end
            if t0:32 == '{' then
                goto .p3_mm_ev
            end
            a1 += 1
            pos += 1
            goto .p3_mm_id
        .p3_mm_ev:
            if a1 == 0 then
                pos += 1
                goto .p3_mm_lp
            end
            invoke xkb_mod_name_bit
            t0:32 = res:32
            mem32[stack + frame.cur_mod] = t0
        .p3_mm_lp:
            if pos >=u tlen then
                goto .done
            end
            t0 = mem8[txt + pos]
            if t0:32 == '}' then
                goto .p3_kdone
            end
            if t0:32 ~= '<' then
                pos += 1
                goto .p3_mm_lp
            end
            pos += 1
            a0 = txt
            a0 += pos
            a1 = 0
        .p3_mm_t:
            if pos >=u tlen then
                goto .done
            end
            t0 = mem8[txt + pos]
            if t0:32 == '>' then
                goto .p3_mm_te
            end
            a1 += 1
            pos += 1
            goto .p3_mm_t
        .p3_mm_te:
            pos += 1
            if a1 == 0 then
                goto .p3_mm_lp
            end
            invoke xkb_fnv1a
            tmp_s:32 = res:32
            a4 = km
            a4 += XkbKeymap.kc_hash
            a3 = 0
        .p3_mm_res:
            if a3:32 >=u XKB_MAX_KEYS then
                goto .p3_mm_lp
            end
            t0 = mem32[a4 + a3 * 4]
            if t0:32 == tmp_s:32 then
                a4 = km
                a4 += XkbKeymap.mod_map
                t0 = mem8[a4 + a3]
                t1 = mem32[stack + frame.cur_mod]
                t0:32 |= t1:32
                mem8[a4 + a3] = t0
                goto .p3_mm_lp
            end
            a3:32 += 1
            goto .p3_mm_res

        .done:
            t0 = mem32[km + XkbKeymap.valid]
            res:32 = t0:32
            goto .ret
        .fail:
            res = 0
        .ret:
        end
        ret
    end

// ============================================================================
// xkb_lookup(arg0=XkbKeymap*, arg1=evdev_u32, arg2=raw_xkb_mods_u32, arg3=group_u32) -> ret0=sym_u32
// Returns:
//   0                       if unmapped
//   XKB_SP_FLAG | evdev     for special keys
//   XKB_MOD_ONLY_FLAG       for modifier keys
//   1..0x10FFFF             Unicode scalar value
// ============================================================================
align 16
xkb_lookup:
    do
        let km @ abi.arg0, ev @ abi.arg1, mods @ abi.arg2, grp @ abi.arg3
        let tmp @ abi.arg4, lvl @ abi.arg5, ptr @ abi.t0, base @ abi.t1
        let res @ abi.ret0

        tmp = mem32[km + XkbKeymap.valid]
        if tmp:32 == 0 then
            goto .zero
        end
        if ev:32 >=u XKB_MAX_KEYS then
            goto .zero
        end
        grp:32 &= 1                         // group 0 or 1 (zero-extends grp)
        ev:32 = ev:32                       // zero-extend ev

        // Compute base = evdev * 8 + grp * 4
        base:32 = ev:32
        base:32 <<= 3
        tmp:32 = grp:32
        tmp:32 <<= 2
        base:32 += tmp:32

        // Determine shift level from key_type[evdev*2 + grp]
        tmp:32 = ev:32
        tmp:32 <<= 1
        tmp:32 += grp:32
        ptr = km
        ptr += XkbKeymap.key_type
        tmp = mem8[ptr + tmp]
        lvl = 0                             // default level = 0
        ptr = mem32[km + XkbKeymap.type_cnt]
        if tmp:32 >=u ptr:32 then
            goto .auto_lvl
        end

        // Use compiled XkbType
        ptr = XkbType.SIZE
        tmp:32 *= ptr:32
        ptr = XkbKeymap.types
        ptr += km
        ptr += tmp
        ev = mem8[ptr + XkbType.mod_mask]
        ev:32 &= mods:32                    // masked_mods = raw_mods & mod_mask
        tmp = mem8[ptr + XkbType.map_cnt]
        grp = ptr
        grp += XkbType.map_mods
        lvl = 0
        while lvl:32 <u tmp:32 do
            mods = mem8[grp + lvl]
            if mods:32 == ev:32 then
                grp = ptr
                grp += XkbType.map_lvl
                lvl = mem8[grp + lvl]
                goto .fetch_sym
            end
            lvl:32 += 1
        end
        lvl = 0
        goto .fetch_sym

    .auto_lvl:
        // Smart auto-level fallback when no explicit xkb_type is attached:
        //   - Shift selects level 1
        //   - CapsLock (Lock) XORs level 1 ONLY for alphabetic base keys ('a'..'z', Latin-1 lowercase)
        //   - AltGr (Mod5 / LevelThree) adds 2
        tmp:32 = mods:32
        tmp:32 &= XKB_MOD_SHIFT
        if tmp:32 ~= 0 then
            lvl = 1
        end
        tmp:32 = mods:32
        tmp:32 &= XKB_MOD_LOCK
        if tmp:32 ~= 0 then
            ptr = km
            ptr += XkbKeymap.syms
            ev = mem32[ptr + base * 4]
            if ev:32 >=u 'a' then
                if ev:32 <=u 'z' then
                    lvl:32 ~= 1
                elseif ev:32 >=u 0x00E0 then
                    if ev:32 <=u 0x00FE then
                        if ev:32 ~= 0x00F7 then // division sign is not a letter
                            lvl:32 ~= 1
                        end
                    end
                end
            end
        end
        tmp:32 = mods:32
        tmp:32 &= XKB_MOD_MOD5
        if tmp:32 ~= 0 then
            lvl:32 += 2
        end

    .fetch_sym:
        ptr = km
        ptr += XkbKeymap.syms
        if lvl:32 <u XKB_MAX_LEVELS then
            tmp:32 = base:32
            tmp:32 += lvl:32
            ev = mem32[ptr + tmp * 4]
            if ev:32 ~= 0 then
                res:32 = ev:32
                ret
            end
        end
        ev = mem32[ptr + base * 4]
        res:32 = ev:32
        ret

    .zero:
        res = 0
        ret
    end

// ============================================================================
// xkb_sym_to_canon_evdev(arg0=base_sym_u32) -> ret0=canon_evdev_u32
// Maps base keysym to canonical Linux QWERTY evdev code for layout-independent
// shortcuts (wtype, QWERTY, AZERTY, Dvorak, Colemak). Returns 0 if unmapped.
// ============================================================================
align 16
xkb_sym_to_canon_evdev:
    do
        let sym @ abi.arg0, tbl @ abi.arg1, tmp @ abi.arg2
        let res @ abi.ret0

        // Special key: XKB_SP_FLAG | ev -> ev
        tmp:32 = sym:32
        tmp:32 &= XKB_SP_FLAG
        if tmp:32 ~= 0 then
            tmp:32 = sym:32
            tmp:32 &= 0xFF
            res:32 = tmp:32
            ret
        end

        // Ignore modifier-only or non-ASCII
        if sym:32 >u 0x7F then
            res = 0
            ret
        end

        tmp:32 = sym:32
        // Fold 'A'..'Z' -> 'a'..'z'
        if tmp:32 >=u 'A' then
            if tmp:32 <=u 'Z' then
                tmp:32 += 32
            end
        end

        if tmp:32 >=u 'a' then
            if tmp:32 <=u 'z' then
                tmp:32 -= 'a'
                addr.near @tbl, xkb_alpha_evdev_tbl
                tmp = mem8[tbl + tmp]
                res:32 = tmp:32
                ret
            end
            res = 0
            ret
        end

        if tmp:32 >=u '1' then
            if tmp:32 <=u '9' then
                tmp:32 -= 47                // '1' - 2: '1'..'9' -> 2..10
                res:32 = tmp:32
                ret
            end
        end

        if tmp:32 == '0' then
            res = 11
            ret
        end
        if tmp:32 == '-' then
            res = 12
            ret
        end
        if tmp:32 == '=' then
            res = 13
            ret
        end
        if tmp:32 == '[' then
            res = 26
            ret
        end
        if tmp:32 == ']' then
            res = 27
            ret
        end

        res = 0
        ret
    end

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
