// src/vt.asm — Layer 3: Streaming Paul Williams VT500 / xterm-256color / Truecolor Parser
// Dependencies: Layer 0 (abi.asm), Layer 1 (unicode.asm), Layer 2 (screen.asm)
// Dual-arch portable Kyogre assembly (sysv_x64 + aapcs64) with machine-checkable contracts.

if_arch x86
    bits 64
end

import "abi.asm" as abi
import "unicode.asm" as unicode
import "screen.asm" as screen

// ============================================================================
// Constants & Struct Contracts
// ============================================================================

VT_MAX_PARAMS = 16
VT_OSC_CAP    = 256

VT_STATE_GROUND  = 0
VT_STATE_ESC     = 1
VT_STATE_ESC_INT = 2
VT_STATE_CSI     = 3
VT_STATE_OSC     = 4
VT_STATE_OSC_ESC = 5
VT_STATE_DCS     = 6    // discard DCS/APC/PM/SOS until ST (ESC \ or BEL)
VT_STATE_DCS_ESC = 7

struct VtParser
    state:      u8                  // +0   VT_STATE_*
    private_ch: u8                  // +1   CSI private prefix ('?', '>', '<', '=', or 0)
    interm_ch:  u8                  // +2   intermediate byte (' ', '(', ')', etc.)
    nparams:    u8                  // +3   number of parsed parameters (0..16)
    has_digit:  u8                  // +4   1 if current param saw a digit
    _pad0:      u8[3]               // +5..7
    utf8:       abi.Utf8State       // +8..15
    sub_mask:   u16                 // +16  bit i set if param i was separated by ':' (ITU subparam)
    osc_len:    u16                 // +18
    _pad1:      u32                 // +20
    params:     u16[VT_MAX_PARAMS]  // +24..55
    osc_buf:    u8[VT_OSC_CAP]      // +56..311
end
assert VtParser.SIZE == 312
assert VtParser.state == 0
assert VtParser.private_ch == 1
assert VtParser.interm_ch == 2
assert VtParser.nparams == 3
assert VtParser.has_digit == 4
assert VtParser.utf8 == 8
assert VtParser.sub_mask == 16
assert VtParser.osc_len == 18
assert VtParser.params == 24
assert VtParser.osc_buf == 56

// ============================================================================
// Machine-Checkable Contracts
// ============================================================================

contract vt_init
    inputs    abi.arg0
    outputs   none
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.t0, flags
    stack_max 0
    stack_net 0
end

contract _vt_format_u32
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 0
    stack_net 0
end

contract _vt_dispatch_osc
    inputs    abi.arg0, abi.arg1
    outputs   none
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 0
    stack_net 0
end

contract _vt_dispatch_sgr
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   none
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 64
    stack_net 0
end

contract _vt_dispatch_csi
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3
    outputs   none
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.ret0, abi.t0, abi.t1, flags
    stack_max 832
    stack_net 0
end

contract vt_feed
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3
    outputs   none
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.ret0, abi.t0, abi.t1, flags
    stack_max 960
    stack_net 0
end

// ============================================================================
// Implementation
// ============================================================================

region text, align=16

// DEC Special Graphics charset table for 0x5F..0x7E (32 entries, u16 codepoints)
align 16
_dec_gfx_table:
    word 0x0020, 0x25C6, 0x2592, 0x2409, 0x240C, 0x240D, 0x240A, 0x00B0
    word 0x00B1, 0x2424, 0x240B, 0x2518, 0x2510, 0x250C, 0x2514, 0x253C
    word 0x23BA, 0x23BB, 0x2500, 0x23BC, 0x23BD, 0x251C, 0x2524, 0x2534
    word 0x252C, 0x2502, 0x2264, 0x2265, 0x03C0, 0x2260, 0x00A3, 0x00B7

// 16-entry power-of-two bitmask table for sub_mask bit tests/sets (0..15)
align 16
_bit16_table:
    word 0x0001, 0x0002, 0x0004, 0x0008, 0x0010, 0x0020, 0x0040, 0x0080
    word 0x0100, 0x0200, 0x0400, 0x0800, 0x1000, 0x2000, 0x4000, 0x8000

_reply_dsr_ok:
    byte 0x1B, "[0n"

_reply_da1:
    byte 0x1B, "[?62;22c"

// ============================================================================
// 1. vt_init(arg0=VtParser*)
//    Zeroes VtParser (sets state = VT_STATE_GROUND) and initializes utf8 state.
// ============================================================================
align 16
vt_init:
    do
        let p @ abi.arg0, cnt @ abi.arg1, cur @ abi.arg2, z @ abi.t0
        cur = p
        cnt:32 = VtParser.SIZE >> 3
        z = 0
        repeat
            mem64[cur] = z
            cur += 8
            cnt:32 -= 1
        until cnt:32 == 0
        p += VtParser.utf8
        tail_invoke unicode.utf8_init
    end

// ============================================================================
// Internal: _vt_format_u32(arg0=dst_buf, arg1=val_u32) -> ret0=bytes_written
// Formats unsigned 32-bit integer in decimal ASCII (at least 1 digit).
// Uses exact multiply-shift reciprocal (val * 0xCCCCCCCD) >> 35 for / 10.
// ============================================================================
align 16
_vt_format_u32:
    do
        let dst @ abi.arg0, val @ abi.arg1, cnt @ abi.arg2
        let magic @ abi.arg3, ten @ abi.arg4, q @ abi.arg5
        let rem @ abi.t0, tmp @ abi.t1, res @ abi.ret0

        val:32 = val:32                 // zero-extend u32 to u64
        movi @magic, 0xCCCCCCCD
        ten = 10
        cnt:32 = 0

        repeat
            q = val
            q *= magic
            q >>= 35                    // q = val / 10 (exact for all u32)
            rem = q
            rem *= ten
            tmp = val
            tmp -= rem                  // tmp = val % 10
            tmp:32 += '0'
            mem8[dst + cnt] = tmp
            cnt:32 += 1
            val = q
        until val:32 == 0

        // Reverse digits in place: [0 .. cnt-1]
        val:32 = 0                      // left index
        q:32 = cnt:32
        q:32 -= 1                       // right index
        while val:32 <u q:32 do
            tmp = mem8[dst + val]
            rem = mem8[dst + q]
            mem8[dst + val] = rem
            mem8[dst + q] = tmp
            val:32 += 1
            q:32 -= 1
        end

        res:32 = cnt:32
        ret
    end

// ============================================================================
// Internal: _vt_dispatch_osc(arg0=VtParser*, arg1=screen.Screen*)
// Dispatches OSC 0;title and OSC 2;title to screen_set_title.
// ============================================================================
align 16
_vt_dispatch_osc:
    do
        let vt @ abi.arg0, scr @ abi.arg1, len @ abi.arg2
        let cur_ch @ abi.t0, buf @ abi.t1

        len:32 = mem16[vt + VtParser.osc_len]
        if len:32 <u 2 then
            ret
        end

        // Check Rex Program Status Protocol: OSC 7501;... (working/waiting/blocked/done/error/idle)
        if len:32 >=u 6 then
            cur_ch:32 = mem8[vt + VtParser.osc_buf + 0]
            if cur_ch:32 == '7' then
                cur_ch:32 = mem8[vt + VtParser.osc_buf + 1]
                if cur_ch:32 == '5' then
                    cur_ch:32 = mem8[vt + VtParser.osc_buf + 2]
                    if cur_ch:32 == '0' then
                        cur_ch:32 = mem8[vt + VtParser.osc_buf + 3]
                        if cur_ch:32 == '1' then
                            cur_ch:32 = mem8[vt + VtParser.osc_buf + 4]
                            if cur_ch:32 == ';' then
                                buf = vt
                                buf += VtParser.osc_buf + 5
                                len:32 -= 5
                                // Optional "state=" prefix
                                if len:32 >=u 7 then
                                    cur_ch:32 = mem8[buf + 0]
                                    if cur_ch:32 == 's' then
                                        cur_ch:32 = mem8[buf + 5]
                                        if cur_ch:32 == '=' then
                                            buf += 6
                                            len:32 -= 6
                                        end
                                    end
                                end
                                cur_ch:32 = mem8[buf + 0]
                                if cur_ch:32 == 'w' then
                                    // "working" vs "waiting"
                                    if len:32 >=u 2 then
                                        cur_ch:32 = mem8[buf + 1]
                                        if cur_ch:32 == 'a' then
                                            cur_ch:32 = abi.PROG_STATUS_WAITING
                                        else
                                            cur_ch:32 = abi.PROG_STATUS_WORKING
                                        end
                                    else
                                        cur_ch:32 = abi.PROG_STATUS_WORKING
                                    end
                                elseif cur_ch:32 == 'b' then
                                    cur_ch:32 = abi.PROG_STATUS_WAITING
                                elseif cur_ch:32 == 'd' then
                                    cur_ch:32 = abi.PROG_STATUS_DONE
                                elseif cur_ch:32 == 'e' then
                                    cur_ch:32 = abi.PROG_STATUS_ERROR
                                elseif cur_ch:32 == 'f' then
                                    cur_ch:32 = abi.PROG_STATUS_ERROR
                                else
                                    cur_ch:32 = abi.PROG_STATUS_IDLE
                                end
                                mem32[scr + screen.Screen.prog_status] = cur_ch:32
                                cur_ch:32 = 1
                                mem32[scr + screen.Screen.title_dirty] = cur_ch:32
                                ret
                            end
                        end
                    end
                end
            end
        end

        cur_ch:32 = mem8[vt + VtParser.osc_buf + 1]
        if cur_ch:32 ~= ';' then
            ret
        end
        cur_ch:32 = mem8[vt + VtParser.osc_buf]
        if cur_ch:32 ~= '0' then
            if cur_ch:32 ~= '2' then
                ret
            end
        end

        len:32 -= 2
        buf = vt
        buf += VtParser.osc_buf + 2
        vt = scr                        // arg0 = Screen*
        scr = buf                       // arg1 = &osc_buf[2]
        tail_invoke screen.screen_set_title
    end

// ============================================================================
// Internal: _vt_dispatch_sgr(arg0=VtParser*, arg1=screen.Screen*, arg2=count_u32)
// Handles SGR CSI ... m including 256-color and 24-bit Truecolor (; and :).
// ============================================================================
align 16
_vt_dispatch_sgr:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2
        let a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
        let t0 @ abi.t0, t1 @ abi.t1
        let vt @ abi.s0, scr @ abi.s1, cnt @ abi.s2, i @ abi.s3

        frame save abi.s0, abi.s1, abi.s2, abi.s3, align 16
            vt = a0
            scr = a1
            cnt:32 = a2:32

            if cnt:32 == 0 then
                // Empty SGR -> reset pen
                movi @t0, abi.COLOR_DEFAULT
                mem32[scr + screen.Screen.pen_fg] = t0
                mem32[scr + screen.Screen.pen_bg] = t0
                t0:32 = 0
                mem16[scr + screen.Screen.pen_attrs] = t0
            else
                a4 = vt
                a4 += VtParser.params           // a4 = &vt.params[0]
                addr.near @a5, _bit16_table     // a5 = &_bit16_table[0]
                i:32 = 0

                while i:32 <u cnt:32 do
                    a0:32 = mem16[a4 + i * 2]

                    if a0:32 == 0 then
                        movi @t0, abi.COLOR_DEFAULT
                        mem32[scr + screen.Screen.pen_fg] = t0
                        mem32[scr + screen.Screen.pen_bg] = t0
                        t0:32 = 0
                        mem16[scr + screen.Screen.pen_attrs] = t0
                    elseif a0:32 == 1 then
                        t0:32 = mem16[scr + screen.Screen.pen_attrs]
                        t0:32 |= abi.ATTR_BOLD
                        mem16[scr + screen.Screen.pen_attrs] = t0
                    elseif a0:32 == 2 then
                        t0:32 = mem16[scr + screen.Screen.pen_attrs]
                        t0:32 |= abi.ATTR_DIM
                        mem16[scr + screen.Screen.pen_attrs] = t0
                    elseif a0:32 == 3 then
                        t0:32 = mem16[scr + screen.Screen.pen_attrs]
                        t0:32 |= abi.ATTR_ITALIC
                        mem16[scr + screen.Screen.pen_attrs] = t0
                    elseif a0:32 == 4 then
                        // Check ITU colon subparam: 4:0 clears underline, 4:1..5 sets underline
                        t0:32 = mem16[vt + VtParser.sub_mask]
                        t1:32 = mem16[a5 + i * 2]
                        t0:32 &= t1:32
                        a1:32 = 1               // 1 = set underline, 0 = clear underline
                        if t0:32 ~= 0 then
                            a2:32 = i:32
                            a2:32 += 1
                            if a2:32 <u cnt:32 then
                                i:32 = a2:32
                                a3:32 = mem16[a4 + i * 2]
                                if a3:32 == 0 then
                                    a1:32 = 0
                                end
                            end
                        end
                        t0:32 = mem16[scr + screen.Screen.pen_attrs]
                        if a1:32 ~= 0 then
                            t0:32 |= abi.ATTR_UNDERLINE
                        else
                            t0:32 &= ~abi.ATTR_UNDERLINE
                        end
                        mem16[scr + screen.Screen.pen_attrs] = t0
                    elseif a0:32 == 5 then
                        t0:32 = mem16[scr + screen.Screen.pen_attrs]
                        t0:32 |= abi.ATTR_BLINK
                        mem16[scr + screen.Screen.pen_attrs] = t0
                    elseif a0:32 == 7 then
                        t0:32 = mem16[scr + screen.Screen.pen_attrs]
                        t0:32 |= abi.ATTR_INVERSE
                        mem16[scr + screen.Screen.pen_attrs] = t0
                    elseif a0:32 == 8 then
                        t0:32 = mem16[scr + screen.Screen.pen_attrs]
                        t0:32 |= abi.ATTR_HIDDEN
                        mem16[scr + screen.Screen.pen_attrs] = t0
                    elseif a0:32 == 9 then
                        t0:32 = mem16[scr + screen.Screen.pen_attrs]
                        t0:32 |= abi.ATTR_STRIKE
                        mem16[scr + screen.Screen.pen_attrs] = t0
                    elseif a0:32 == 22 then
                        t0:32 = mem16[scr + screen.Screen.pen_attrs]
                        t0:32 &= ~(abi.ATTR_BOLD | abi.ATTR_DIM)
                        mem16[scr + screen.Screen.pen_attrs] = t0
                    elseif a0:32 == 23 then
                        t0:32 = mem16[scr + screen.Screen.pen_attrs]
                        t0:32 &= ~abi.ATTR_ITALIC
                        mem16[scr + screen.Screen.pen_attrs] = t0
                    elseif a0:32 == 24 then
                        t0:32 = mem16[scr + screen.Screen.pen_attrs]
                        t0:32 &= ~abi.ATTR_UNDERLINE
                        mem16[scr + screen.Screen.pen_attrs] = t0
                    elseif a0:32 == 25 then
                        t0:32 = mem16[scr + screen.Screen.pen_attrs]
                        t0:32 &= ~abi.ATTR_BLINK
                        mem16[scr + screen.Screen.pen_attrs] = t0
                    elseif a0:32 == 27 then
                        t0:32 = mem16[scr + screen.Screen.pen_attrs]
                        t0:32 &= ~abi.ATTR_INVERSE
                        mem16[scr + screen.Screen.pen_attrs] = t0
                    elseif a0:32 == 28 then
                        t0:32 = mem16[scr + screen.Screen.pen_attrs]
                        t0:32 &= ~abi.ATTR_HIDDEN
                        mem16[scr + screen.Screen.pen_attrs] = t0
                    elseif a0:32 == 29 then
                        t0:32 = mem16[scr + screen.Screen.pen_attrs]
                        t0:32 &= ~abi.ATTR_STRIKE
                        mem16[scr + screen.Screen.pen_attrs] = t0
                    elseif a0:32 == 39 then
                        movi @t0, abi.COLOR_DEFAULT
                        mem32[scr + screen.Screen.pen_fg] = t0
                    elseif a0:32 == 49 then
                        movi @t0, abi.COLOR_DEFAULT
                        mem32[scr + screen.Screen.pen_bg] = t0
                    elseif a0:32 == 38 then
                        // Extended foreground color (256-color or 24-bit RGB)
                        a1:32 = 0               // is_bg = 0
                        a2:32 = i:32
                        a2:32 += 1
                        if a2:32 <u cnt:32 then
                            a3:32 = mem16[a4 + a2 * 2]
                            if a3:32 == 5 then
                                a2:32 = i:32
                                a2:32 += 2
                                if a2:32 <u cnt:32 then
                                    t0:32 = mem16[a4 + a2 * 2]
                                    t0:32 &= 0xFF
                                    t0:32 |= abi.COLOR_TAG_INDEXED
                                    mem32[scr + screen.Screen.pen_fg] = t0
                                    i:32 = a2:32
                                end
                            elseif a3:32 == 2 then
                                // Check colon syntax: bit i or bit (i+1) in sub_mask
                                a3:32 = mem16[vt + VtParser.sub_mask]
                                t0:32 = mem16[a5 + i * 2]
                                t0:32 &= a3:32
                                a1:32 = 0
                                if t0:32 ~= 0 then
                                    a1:32 = 1
                                else
                                    t0:32 = mem16[a5 + a2 * 2]
                                    t0:32 &= a3:32
                                    if t0:32 ~= 0 then
                                        a1:32 = 1
                                    end
                                end
                                // Decide 6-field ITU colon vs 5-field
                                t1:32 = 0       // use_6 = 0
                                a2:32 = i:32
                                a2:32 += 5
                                if a1:32 ~= 0 then
                                    if a2:32 <u cnt:32 then
                                        t0:32 = i:32
                                        t0:32 += 4
                                        t0:32 = mem16[a5 + t0 * 2]
                                        t0:32 &= a3:32
                                        if t0:32 ~= 0 then
                                            t1:32 = 1
                                        else
                                            t0:32 = i:32
                                            t0:32 += 2
                                            t0:32 = mem16[a5 + t0 * 2]
                                            t0:32 &= a3:32
                                            if t0:32 ~= 0 then
                                                t0:32 = i:32
                                                t0:32 += 3
                                                t0:32 = mem16[a5 + t0 * 2]
                                                t0:32 &= a3:32
                                                if t0:32 == 0 then
                                                    t1:32 = 1
                                                end
                                            end
                                        end
                                    end
                                end
                                if t1:32 ~= 0 then
                                    // 6-field: R,G,B at i+3, i+4, i+5
                                    a1:32 = i:32
                                    a1:32 += 3
                                    i:32 = a2:32
                                    t0:32 = mem16[a4 + a1 * 2]
                                    t0:32 &= 0xFF
                                    t0:32 <<= 16
                                    a1:32 += 1
                                    t1:32 = mem16[a4 + a1 * 2]
                                    t1:32 &= 0xFF
                                    t1:32 <<= 8
                                    t0:32 |= t1:32
                                    a1:32 += 1
                                    t1:32 = mem16[a4 + a1 * 2]
                                    t1:32 &= 0xFF
                                    t0:32 |= t1:32
                                    mem32[scr + screen.Screen.pen_fg] = t0
                                else
                                    // 5-field: R,G,B at i+2, i+3, i+4
                                    a2:32 = i:32
                                    a2:32 += 4
                                    if a2:32 <u cnt:32 then
                                        a1:32 = i:32
                                        a1:32 += 2
                                        i:32 = a2:32
                                        t0:32 = mem16[a4 + a1 * 2]
                                        t0:32 &= 0xFF
                                        t0:32 <<= 16
                                        a1:32 += 1
                                        t1:32 = mem16[a4 + a1 * 2]
                                        t1:32 &= 0xFF
                                        t1:32 <<= 8
                                        t0:32 |= t1:32
                                        a1:32 += 1
                                        t1:32 = mem16[a4 + a1 * 2]
                                        t1:32 &= 0xFF
                                        t0:32 |= t1:32
                                        mem32[scr + screen.Screen.pen_fg] = t0
                                    end
                                end
                            end
                        end
                    elseif a0:32 == 48 then
                        // Extended background color (256-color or 24-bit RGB)
                        a2:32 = i:32
                        a2:32 += 1
                        if a2:32 <u cnt:32 then
                            a3:32 = mem16[a4 + a2 * 2]
                            if a3:32 == 5 then
                                a2:32 = i:32
                                a2:32 += 2
                                if a2:32 <u cnt:32 then
                                    t0:32 = mem16[a4 + a2 * 2]
                                    t0:32 &= 0xFF
                                    t0:32 |= abi.COLOR_TAG_INDEXED
                                    mem32[scr + screen.Screen.pen_bg] = t0
                                    i:32 = a2:32
                                end
                            elseif a3:32 == 2 then
                                a3:32 = mem16[vt + VtParser.sub_mask]
                                t0:32 = mem16[a5 + i * 2]
                                t0:32 &= a3:32
                                a1:32 = 0
                                if t0:32 ~= 0 then
                                    a1:32 = 1
                                else
                                    t0:32 = mem16[a5 + a2 * 2]
                                    t0:32 &= a3:32
                                    if t0:32 ~= 0 then
                                        a1:32 = 1
                                    end
                                end
                                t1:32 = 0       // use_6 = 0
                                a2:32 = i:32
                                a2:32 += 5
                                if a1:32 ~= 0 then
                                    if a2:32 <u cnt:32 then
                                        t0:32 = i:32
                                        t0:32 += 4
                                        t0:32 = mem16[a5 + t0 * 2]
                                        t0:32 &= a3:32
                                        if t0:32 ~= 0 then
                                            t1:32 = 1
                                        else
                                            t0:32 = i:32
                                            t0:32 += 2
                                            t0:32 = mem16[a5 + t0 * 2]
                                            t0:32 &= a3:32
                                            if t0:32 ~= 0 then
                                                t0:32 = i:32
                                                t0:32 += 3
                                                t0:32 = mem16[a5 + t0 * 2]
                                                t0:32 &= a3:32
                                                if t0:32 == 0 then
                                                    t1:32 = 1
                                                end
                                            end
                                        end
                                    end
                                end
                                if t1:32 ~= 0 then
                                    a1:32 = i:32
                                    a1:32 += 3
                                    i:32 = a2:32
                                    t0:32 = mem16[a4 + a1 * 2]
                                    t0:32 &= 0xFF
                                    t0:32 <<= 16
                                    a1:32 += 1
                                    t1:32 = mem16[a4 + a1 * 2]
                                    t1:32 &= 0xFF
                                    t1:32 <<= 8
                                    t0:32 |= t1:32
                                    a1:32 += 1
                                    t1:32 = mem16[a4 + a1 * 2]
                                    t1:32 &= 0xFF
                                    t0:32 |= t1:32
                                    mem32[scr + screen.Screen.pen_bg] = t0
                                else
                                    a2:32 = i:32
                                    a2:32 += 4
                                    if a2:32 <u cnt:32 then
                                        a1:32 = i:32
                                        a1:32 += 2
                                        i:32 = a2:32
                                        t0:32 = mem16[a4 + a1 * 2]
                                        t0:32 &= 0xFF
                                        t0:32 <<= 16
                                        a1:32 += 1
                                        t1:32 = mem16[a4 + a1 * 2]
                                        t1:32 &= 0xFF
                                        t1:32 <<= 8
                                        t0:32 |= t1:32
                                        a1:32 += 1
                                        t1:32 = mem16[a4 + a1 * 2]
                                        t1:32 &= 0xFF
                                        t0:32 |= t1:32
                                        mem32[scr + screen.Screen.pen_bg] = t0
                                    end
                                end
                            end
                        end
                    else
                        // 30..37: standard fg
                        t0:32 = a0:32
                        t0:32 -= 30
                        if t0:32 <=u 7 then
                            t0:32 |= abi.COLOR_TAG_INDEXED
                            mem32[scr + screen.Screen.pen_fg] = t0
                        else
                            // 40..47: standard bg
                            t0:32 = a0:32
                            t0:32 -= 40
                            if t0:32 <=u 7 then
                                t0:32 |= abi.COLOR_TAG_INDEXED
                                mem32[scr + screen.Screen.pen_bg] = t0
                            else
                                // 90..97: bright fg (8..15)
                                t0:32 = a0:32
                                t0:32 -= 90
                                if t0:32 <=u 7 then
                                    t0:32 += 8
                                    t0:32 |= abi.COLOR_TAG_INDEXED
                                    mem32[scr + screen.Screen.pen_fg] = t0
                                else
                                    // 100..107: bright bg (8..15)
                                    t0:32 = a0:32
                                    t0:32 -= 100
                                    if t0:32 <=u 7 then
                                        t0:32 += 8
                                        t0:32 |= abi.COLOR_TAG_INDEXED
                                        mem32[scr + screen.Screen.pen_bg] = t0
                                    end
                                end
                            end
                        end
                    end

                    i:32 += 1
                end
            end
        end
        ret
    end

// ============================================================================
// Internal: _vt_dispatch_csi(arg0=VtParser*, arg1=screen.Screen*, arg2=final_u8, arg3=count_u32)
// ============================================================================
align 16
_vt_dispatch_csi:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0
        let vt @ abi.s0, scr @ abi.s1, fin @ abi.s2, cnt @ abi.s3, aux @ abi.s4

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, locals(reply_tmp: u8[32]), align 16
            vt = a0
            scr = a1
            fin:32 = a2:32
            cnt:32 = a3:32

            t0:32 = mem8[vt + VtParser.interm_ch]
            if t0:32 == ' ' then
                // DECSCUSR: CSI Ps SP q
                if fin:32 == 'q' then
                    t1:32 = mem8[vt + VtParser.private_ch]
                    if t1:32 == 0 then
                        t0:32 = 0
                        if cnt:32 ~= 0 then
                            t0:32 = mem16[vt + VtParser.params]
                        end
                        if t0:32 <=u 2 then
                            t1:32 = abi.CURSOR_BLOCK
                            mem8[scr + screen.Screen.cursor_style] = t1
                        elseif t0:32 <=u 4 then
                            t1:32 = abi.CURSOR_UNDERLINE
                            mem8[scr + screen.Screen.cursor_style] = t1
                        elseif t0:32 <=u 6 then
                            t1:32 = abi.CURSOR_BEAM
                            mem8[scr + screen.Screen.cursor_style] = t1
                        end
                    end
                end
            elseif t0:32 == 0 then
                t0:32 = mem8[vt + VtParser.private_ch]
                if t0:32 ~= 0 then
                    // Private prefix '?' -> DECSET ('h') / DECRST ('l')
                    if t0:32 == '?' then
                        aux:32 = 2      // 1 = set ('h'), 0 = reset ('l'), 2 = ignore
                        if fin:32 == 'h' then
                            aux:32 = 1
                        elseif fin:32 == 'l' then
                            aux:32 = 0
                        end
                        if aux:32 <=u 1 then
                            fin:32 = 0  // reuse fin as loop index i
                            while fin:32 <u cnt:32 do
                                t1 = vt
                                t1 += VtParser.params
                                t0:32 = mem16[t1 + fin * 2]
                                if t0:32 == 1 then
                                    t1:32 = mem32[scr + screen.Screen.modes]
                                    if aux:32 ~= 0 then
                                        t1:32 |= screen.SCREEN_MODE_DECCKM
                                    else
                                        t1:32 &= ~screen.SCREEN_MODE_DECCKM
                                    end
                                    mem32[scr + screen.Screen.modes] = t1
                                elseif t0:32 == 6 then
                                    t1:32 = mem32[scr + screen.Screen.modes]
                                    if aux:32 ~= 0 then
                                        t1:32 |= screen.SCREEN_MODE_DECOM
                                    else
                                        t1:32 &= ~screen.SCREEN_MODE_DECOM
                                    end
                                    mem32[scr + screen.Screen.modes] = t1
                                    a0 = scr
                                    a1:32 = 0
                                    a2:32 = 0
                                    invoke screen.screen_set_cursor
                                elseif t0:32 == 7 then
                                    t1:32 = mem32[scr + screen.Screen.modes]
                                    if aux:32 ~= 0 then
                                        t1:32 |= screen.SCREEN_MODE_DECAWM
                                    else
                                        t1:32 &= ~screen.SCREEN_MODE_DECAWM
                                    end
                                    mem32[scr + screen.Screen.modes] = t1
                                elseif t0:32 == 25 then
                                    t1:32 = mem32[scr + screen.Screen.modes]
                                    if aux:32 ~= 0 then
                                        t1:32 |= screen.SCREEN_MODE_CURSOR_VISIBLE
                                    else
                                        t1:32 &= ~screen.SCREEN_MODE_CURSOR_VISIBLE
                                    end
                                    mem32[scr + screen.Screen.modes] = t1
                                elseif t0:32 == 47 then
                                    a0 = scr
                                    if aux:32 ~= 0 then
                                        invoke screen.screen_enter_alt
                                    else
                                        invoke screen.screen_leave_alt
                                    end
                                elseif t0:32 == 1047 then
                                    a0 = scr
                                    if aux:32 ~= 0 then
                                        invoke screen.screen_enter_alt
                                    else
                                        invoke screen.screen_leave_alt
                                    end
                                elseif t0:32 == 1049 then
                                    a0 = scr
                                    if aux:32 ~= 0 then
                                        invoke screen.screen_enter_alt
                                    else
                                        invoke screen.screen_leave_alt
                                    end
                                elseif t0:32 == 2004 then
                                    t1:32 = mem32[scr + screen.Screen.modes]
                                    if aux:32 ~= 0 then
                                        t1:32 |= screen.SCREEN_MODE_BRACKETED_PASTE
                                    else
                                        t1:32 &= ~screen.SCREEN_MODE_BRACKETED_PASTE
                                    end
                                    mem32[scr + screen.Screen.modes] = t1
                                end
                                fin:32 += 1
                            end
                        end
                    end
                else
                    // Standard CSI commands (private_ch == 0, interm_ch == 0)
                    // Precompute aux = p0(0) and a3 = p1(0)
                    aux:32 = 0
                    if cnt:32 ~= 0 then
                        aux:32 = mem16[vt + VtParser.params]
                    end
                    a3:32 = aux:32
                    if a3:32 == 0 then
                        a3:32 = 1
                    end

                    if fin:32 == 'm' then
                        a0 = vt
                        a1 = scr
                        a2:32 = cnt:32
                        invoke _vt_dispatch_sgr
                    elseif fin:32 == 'A' then
                        // CUU
                        t0:32 = 0
                        mem8[scr + screen.Screen.wrap_pending] = t0
                        t1:32 = mem32[scr + screen.Screen.cur_row]
                        a1:32 = 0       // min_row = 0
                        a2:32 = mem32[scr + screen.Screen.scroll_top]
                        if t1:32 >=u a2:32 then
                            a0:32 = mem32[scr + screen.Screen.scroll_bot]
                            if t1:32 <=u a0:32 then
                                a1:32 = a2:32
                            end
                        end
                        a0:32 = t1:32
                        a0:32 -= a1:32  // max_up = cur_row - min_row
                        if a3:32 >=u a0:32 then
                            mem32[scr + screen.Screen.cur_row] = a1
                        else
                            t1:32 -= a3:32
                            mem32[scr + screen.Screen.cur_row] = t1
                        end
                    elseif fin:32 == 'F' then
                        // CPL: cur_col = 0, then CUU
                        t0:32 = 0
                        mem32[scr + screen.Screen.cur_col] = t0
                        mem8[scr + screen.Screen.wrap_pending] = t0
                        t1:32 = mem32[scr + screen.Screen.cur_row]
                        a1:32 = 0
                        a2:32 = mem32[scr + screen.Screen.scroll_top]
                        if t1:32 >=u a2:32 then
                            a0:32 = mem32[scr + screen.Screen.scroll_bot]
                            if t1:32 <=u a0:32 then
                                a1:32 = a2:32
                            end
                        end
                        a0:32 = t1:32
                        a0:32 -= a1:32
                        if a3:32 >=u a0:32 then
                            mem32[scr + screen.Screen.cur_row] = a1
                        else
                            t1:32 -= a3:32
                            mem32[scr + screen.Screen.cur_row] = t1
                        end
                    elseif fin:32 == 'B' then
                        // CUD
                        t0:32 = 0
                        mem8[scr + screen.Screen.wrap_pending] = t0
                        t1:32 = mem32[scr + screen.Screen.cur_row]
                        a1:32 = mem32[scr + screen.Screen.rows]
                        a1:32 -= 1      // max_row = rows - 1
                        a2:32 = mem32[scr + screen.Screen.scroll_top]
                        if t1:32 >=u a2:32 then
                            a0:32 = mem32[scr + screen.Screen.scroll_bot]
                            if t1:32 <=u a0:32 then
                                a1:32 = a0:32
                            end
                        end
                        t1:32 += a3:32
                        if t1:32 >u a1:32 then
                            t1:32 = a1:32
                        end
                        mem32[scr + screen.Screen.cur_row] = t1
                    elseif fin:32 == 'E' then
                        // CNL: cur_col = 0, then CUD
                        t0:32 = 0
                        mem32[scr + screen.Screen.cur_col] = t0
                        mem8[scr + screen.Screen.wrap_pending] = t0
                        t1:32 = mem32[scr + screen.Screen.cur_row]
                        a1:32 = mem32[scr + screen.Screen.rows]
                        a1:32 -= 1
                        a2:32 = mem32[scr + screen.Screen.scroll_top]
                        if t1:32 >=u a2:32 then
                            a0:32 = mem32[scr + screen.Screen.scroll_bot]
                            if t1:32 <=u a0:32 then
                                a1:32 = a0:32
                            end
                        end
                        t1:32 += a3:32
                        if t1:32 >u a1:32 then
                            t1:32 = a1:32
                        end
                        mem32[scr + screen.Screen.cur_row] = t1
                    elseif fin:32 == 'C' then
                        // CUF
                        t0:32 = 0
                        mem8[scr + screen.Screen.wrap_pending] = t0
                        t1:32 = mem32[scr + screen.Screen.cur_col]
                        t1:32 += a3:32
                        a1:32 = mem32[scr + screen.Screen.cols]
                        a1:32 -= 1
                        if t1:32 >u a1:32 then
                            t1:32 = a1:32
                        end
                        mem32[scr + screen.Screen.cur_col] = t1
                    elseif fin:32 == 'D' then
                        // CUB
                        t0:32 = 0
                        mem8[scr + screen.Screen.wrap_pending] = t0
                        t1:32 = mem32[scr + screen.Screen.cur_col]
                        if t1:32 <=u a3:32 then
                            mem32[scr + screen.Screen.cur_col] = t0
                        else
                            t1:32 -= a3:32
                            mem32[scr + screen.Screen.cur_col] = t1
                        end
                    elseif fin:32 == 'G' then
                        // CHA
                        t0:32 = 0
                        mem8[scr + screen.Screen.wrap_pending] = t0
                        a3:32 -= 1
                        a1:32 = mem32[scr + screen.Screen.cols]
                        a1:32 -= 1
                        if a3:32 >u a1:32 then
                            a3:32 = a1:32
                        end
                        mem32[scr + screen.Screen.cur_col] = a3
                    elseif fin:32 == '`' then
                        // HPA (same as CHA)
                        t0:32 = 0
                        mem8[scr + screen.Screen.wrap_pending] = t0
                        a3:32 -= 1
                        a1:32 = mem32[scr + screen.Screen.cols]
                        a1:32 -= 1
                        if a3:32 >u a1:32 then
                            a3:32 = a1:32
                        end
                        mem32[scr + screen.Screen.cur_col] = a3
                    elseif fin:32 == 'd' then
                        // VPA
                        a1:32 = a3:32
                        a1:32 -= 1
                        a2:32 = mem32[scr + screen.Screen.cur_col]
                        a0 = scr
                        invoke screen.screen_set_cursor
                    elseif fin:32 == 'H' then
                        // CUP
                        a1:32 = a3:32
                        a1:32 -= 1
                        a2:32 = 1
                        if cnt:32 >=u 2 then
                            t0:32 = mem16[vt + VtParser.params + 2]
                            if t0:32 ~= 0 then
                                a2:32 = t0:32
                            end
                        end
                        a2:32 -= 1
                        a0 = scr
                        invoke screen.screen_set_cursor
                    elseif fin:32 == 'f' then
                        // HVP (same as CUP)
                        a1:32 = a3:32
                        a1:32 -= 1
                        a2:32 = 1
                        if cnt:32 >=u 2 then
                            t0:32 = mem16[vt + VtParser.params + 2]
                            if t0:32 ~= 0 then
                                a2:32 = t0:32
                            end
                        end
                        a2:32 -= 1
                        a0 = scr
                        invoke screen.screen_set_cursor
                    elseif fin:32 == 'J' then
                        a0 = scr
                        a1:32 = aux:32          // p0(0)
                        invoke screen.screen_erase_display
                    elseif fin:32 == 'K' then
                        a0 = scr
                        a1:32 = aux:32          // p0(0)
                        invoke screen.screen_erase_line
                    elseif fin:32 == 'X' then
                        a0 = scr
                        a1:32 = a3:32           // p1(0)
                        invoke screen.screen_erase_chars
                    elseif fin:32 == '@' then
                        a0 = scr
                        a1:32 = a3:32
                        invoke screen.screen_insert_chars
                    elseif fin:32 == 'P' then
                        a0 = scr
                        a1:32 = a3:32
                        invoke screen.screen_delete_chars
                    elseif fin:32 == 'L' then
                        a0 = scr
                        a1:32 = a3:32
                        invoke screen.screen_insert_lines
                    elseif fin:32 == 'M' then
                        a0 = scr
                        a1:32 = a3:32
                        invoke screen.screen_delete_lines
                    elseif fin:32 == 'S' then
                        a0 = scr
                        a1:32 = a3:32
                        invoke screen.screen_scroll_up
                    elseif fin:32 == 'T' then
                        a0 = scr
                        a1:32 = a3:32
                        invoke screen.screen_scroll_down
                    elseif fin:32 == 'r' then
                        // DECSTBM
                        a1:32 = a3:32
                        a1:32 -= 1              // top = p1(0) - 1
                        a2:32 = mem32[scr + screen.Screen.rows]
                        a2:32 -= 1              // default bot = rows - 1
                        if cnt:32 >=u 2 then
                            t0:32 = mem16[vt + VtParser.params + 2]
                            if t0:32 ~= 0 then
                                a2:32 = t0:32
                                a2:32 -= 1
                            end
                        end
                        a0 = scr
                        invoke screen.screen_set_margins
                    elseif fin:32 == 's' then
                        a0 = scr
                        invoke screen.screen_save_cursor
                    elseif fin:32 == 'u' then
                        a0 = scr
                        invoke screen.screen_restore_cursor
                    elseif fin:32 == 'n' then
                        if aux:32 == 6 then
                            // DSR CPR: format "\x1b[<row+1>;<col+1>R" into reply_tmp
                            addr_stack @aux, frame.reply_tmp
                            t0:32 = 0x1B
                            mem8[aux] = t0
                            t0:32 = '['
                            mem8[aux + 1] = t0
                            a0 = aux
                            a0 += 2
                            a1:32 = mem32[scr + screen.Screen.cur_row]
                            a1:32 += 1
                            invoke _vt_format_u32
                            fin:32 = res:32
                            fin:32 += 2         // len so far
                            t0:32 = ';'
                            mem8[aux + fin] = t0
                            fin:32 += 1
                            a0 = aux
                            a0 += fin
                            a1:32 = mem32[scr + screen.Screen.cur_col]
                            a1:32 += 1
                            invoke _vt_format_u32
                            fin:32 += res:32
                            t0:32 = 'R'
                            mem8[aux + fin] = t0
                            fin:32 += 1
                            a0 = scr
                            a1 = aux
                            a2:32 = fin:32
                            invoke screen.screen_push_reply
                        elseif aux:32 == 5 then
                            a0 = scr
                            addr.near @a1, _reply_dsr_ok
                            a2:32 = 4
                            invoke screen.screen_push_reply
                        end
                    elseif fin:32 == 'c' then
                        if aux:32 == 0 then
                            a0 = scr
                            addr.near @a1, _reply_da1
                            a2:32 = 9
                            invoke screen.screen_push_reply
                        end
                    end
                end
            end
        end
        ret
    end

// ============================================================================
// 2. vt_feed(arg0=VtParser*, arg1=screen.Screen*, arg2=bytes_ptr, arg3=len_u64)
//    Streams `len` bytes through the VT500 state machine into `Screen`.
// ============================================================================
align 16
vt_feed:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0
        let vt @ abi.s0, scr @ abi.s1, ptr @ abi.s2, rem @ abi.s3, cur_ch @ abi.s4

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, align 16
            vt = a0
            scr = a1
            ptr = a2
            rem = a3

            while rem ~= 0 do
                cur_ch:32 = mem8[ptr]
                ptr += 1
                rem -= 1

                // ---- Anywhere controls: CAN (0x18), SUB (0x1A), ESC (0x1B) ----
                if cur_ch:32 == 0x18 then
                    t0:32 = VT_STATE_GROUND
                    mem8[vt + VtParser.state] = t0
                    a0 = vt
                    a0 += VtParser.utf8
                    invoke unicode.utf8_init
                elseif cur_ch:32 == 0x1A then
                    t0:32 = VT_STATE_GROUND
                    mem8[vt + VtParser.state] = t0
                    a0 = vt
                    a0 += VtParser.utf8
                    invoke unicode.utf8_init
                elseif cur_ch:32 == 0x1B then
                    t0:32 = mem8[vt + VtParser.state]
                    if t0:32 == VT_STATE_OSC then
                        t1:32 = VT_STATE_OSC_ESC
                        mem8[vt + VtParser.state] = t1
                    elseif t0:32 == VT_STATE_DCS then
                        t1:32 = VT_STATE_DCS_ESC
                        mem8[vt + VtParser.state] = t1
                    else
                        t1:32 = VT_STATE_ESC
                        mem8[vt + VtParser.state] = t1
                        t0:32 = 0
                        mem8[vt + VtParser.private_ch] = t0
                        mem8[vt + VtParser.interm_ch] = t0
                        mem8[vt + VtParser.nparams] = t0
                        mem8[vt + VtParser.has_digit] = t0
                        mem16[vt + VtParser.sub_mask] = t0
                        mem16[vt + VtParser.params] = t0
                        a0 = vt
                        a0 += VtParser.utf8
                        invoke unicode.utf8_init
                    end
                else
                    t0:32 = mem8[vt + VtParser.state]

                    // Handle OSC_ESC / DCS_ESC first (non-ST falls through to VT_STATE_ESC)
                    a1:32 = 0           // handled flag
                    if t0:32 == VT_STATE_OSC_ESC then
                        if cur_ch:32 == 0x5C then
                            a0 = vt
                            a1 = scr
                            invoke _vt_dispatch_osc
                            t1:32 = VT_STATE_GROUND
                            mem8[vt + VtParser.state] = t1
                            a1:32 = 1
                        else
                            t0:32 = VT_STATE_ESC
                            mem8[vt + VtParser.state] = t0
                            t1:32 = 0
                            mem8[vt + VtParser.private_ch] = t1
                            mem8[vt + VtParser.interm_ch] = t1
                            mem8[vt + VtParser.nparams] = t1
                            mem8[vt + VtParser.has_digit] = t1
                            mem16[vt + VtParser.sub_mask] = t1
                            mem16[vt + VtParser.params] = t1
                        end
                    elseif t0:32 == VT_STATE_DCS_ESC then
                        if cur_ch:32 == 0x5C then
                            t1:32 = VT_STATE_GROUND
                            mem8[vt + VtParser.state] = t1
                            a1:32 = 1
                        else
                            t0:32 = VT_STATE_ESC
                            mem8[vt + VtParser.state] = t0
                            t1:32 = 0
                            mem8[vt + VtParser.private_ch] = t1
                            mem8[vt + VtParser.interm_ch] = t1
                            mem8[vt + VtParser.nparams] = t1
                            mem8[vt + VtParser.has_digit] = t1
                            mem16[vt + VtParser.sub_mask] = t1
                            mem16[vt + VtParser.params] = t1
                        end
                    end

                    if a1:32 == 0 then
                        // ---- C0 inline execution (shared by GROUND, ESC, ESC_INT, CSI) ----
                        if t0:32 <=u VT_STATE_CSI then
                            if cur_ch:32 <u 0x20 then
                                if cur_ch:32 == 0x08 then
                                    // BS
                                    t1:32 = 0
                                    mem8[scr + screen.Screen.wrap_pending] = t1
                                    t1:32 = mem32[scr + screen.Screen.cur_col]
                                    if t1:32 ~= 0 then
                                        t1:32 -= 1
                                        mem32[scr + screen.Screen.cur_col] = t1
                                    end
                                elseif cur_ch:32 == 0x09 then
                                    // HT
                                    t1:32 = 0
                                    mem8[scr + screen.Screen.wrap_pending] = t1
                                    t1:32 = mem32[scr + screen.Screen.cur_col]
                                    t1:32 += 8
                                    t1:32 &= ~7
                                    a2:32 = mem32[scr + screen.Screen.cols]
                                    a2:32 -= 1
                                    if t1:32 >u a2:32 then
                                        t1:32 = a2:32
                                    end
                                    mem32[scr + screen.Screen.cur_col] = t1
                                elseif cur_ch:32 == 0x0A then
                                    a0 = scr
                                    invoke screen.screen_newline
                                elseif cur_ch:32 == 0x0B then
                                    a0 = scr
                                    invoke screen.screen_newline
                                elseif cur_ch:32 == 0x0C then
                                    a0 = scr
                                    invoke screen.screen_newline
                                elseif cur_ch:32 == 0x0D then
                                    // CR
                                    t1:32 = 0
                                    mem8[scr + screen.Screen.wrap_pending] = t1
                                    mem32[scr + screen.Screen.cur_col] = t1
                                end
                                a1:32 = 1
                            end
                        end

                        if a1:32 == 0 then
                            if t0:32 == VT_STATE_GROUND then
                                // ---- VT_STATE_GROUND ----
                                a0 = vt
                                a0 += VtParser.utf8
                                a1:32 = cur_ch:32
                                invoke unicode.utf8_feed
                                if res >=s 0 then
                                    cur_ch:32 = res:32
                                    a0:32 = cur_ch:32
                                    invoke unicode.unicode_wcwidth
                                    if res:32 ~= 0 then
                                        a2:32 = res:32
                                        // DEC Special Graphics charset mapping (0x5F..0x7E)
                                        t1:32 = mem8[scr + screen.Screen.charset_g0]
                                        if t1:32 == 1 then
                                            t0:32 = cur_ch:32
                                            t0:32 -= 0x5F
                                            if t0:32 <=u 0x7E - 0x5F then
                                                addr.near @t1, _dec_gfx_table
                                                cur_ch:32 = mem16[t1 + t0 * 2]
                                                a2:32 = 1
                                            end
                                        end
                                        a0 = scr
                                        a1:32 = cur_ch:32
                                        invoke screen.screen_put_char
                                    end
                                end
                            elseif t0:32 == VT_STATE_ESC then
                                // ---- VT_STATE_ESC ----
                                if cur_ch:32 ~= 0x7F then
                                    if cur_ch:32 == '[' then
                                        t1:32 = VT_STATE_CSI
                                        mem8[vt + VtParser.state] = t1
                                        t1:32 = 0
                                        mem8[vt + VtParser.private_ch] = t1
                                        mem8[vt + VtParser.interm_ch] = t1
                                        mem8[vt + VtParser.nparams] = t1
                                        mem8[vt + VtParser.has_digit] = t1
                                        mem16[vt + VtParser.sub_mask] = t1
                                        mem16[vt + VtParser.params] = t1
                                    elseif cur_ch:32 == ']' then
                                        t1:32 = VT_STATE_OSC
                                        mem8[vt + VtParser.state] = t1
                                        t1:32 = 0
                                        mem16[vt + VtParser.osc_len] = t1
                                    elseif cur_ch:32 == 'P' then
                                        t1:32 = VT_STATE_DCS
                                        mem8[vt + VtParser.state] = t1
                                    elseif cur_ch:32 == '_' then
                                        t1:32 = VT_STATE_DCS
                                        mem8[vt + VtParser.state] = t1
                                    elseif cur_ch:32 == '^' then
                                        t1:32 = VT_STATE_DCS
                                        mem8[vt + VtParser.state] = t1
                                    elseif cur_ch:32 == 'X' then
                                        t1:32 = VT_STATE_DCS
                                        mem8[vt + VtParser.state] = t1
                                    elseif cur_ch:32 == '7' then
                                        a0 = scr
                                        invoke screen.screen_save_cursor
                                        t1:32 = VT_STATE_GROUND
                                        mem8[vt + VtParser.state] = t1
                                    elseif cur_ch:32 == '8' then
                                        a0 = scr
                                        invoke screen.screen_restore_cursor
                                        t1:32 = VT_STATE_GROUND
                                        mem8[vt + VtParser.state] = t1
                                    elseif cur_ch:32 == 'D' then
                                        a0 = scr
                                        invoke screen.screen_newline
                                        t1:32 = VT_STATE_GROUND
                                        mem8[vt + VtParser.state] = t1
                                    elseif cur_ch:32 == 'E' then
                                        t1:32 = 0
                                        mem32[scr + screen.Screen.cur_col] = t1
                                        a0 = scr
                                        invoke screen.screen_newline
                                        t1:32 = VT_STATE_GROUND
                                        mem8[vt + VtParser.state] = t1
                                    elseif cur_ch:32 == 'M' then
                                        a0 = scr
                                        invoke screen.screen_reverse_index
                                        t1:32 = VT_STATE_GROUND
                                        mem8[vt + VtParser.state] = t1
                                    elseif cur_ch:32 == 'c' then
                                        a0 = scr
                                        invoke screen.screen_reset
                                        t1:32 = VT_STATE_GROUND
                                        mem8[vt + VtParser.state] = t1
                                    elseif cur_ch:32 <=u 0x2F then
                                        // Intermediate bytes 0x20..0x2F
                                        mem8[vt + VtParser.interm_ch] = cur_ch
                                        t1:32 = VT_STATE_ESC_INT
                                        mem8[vt + VtParser.state] = t1
                                    else
                                        t1:32 = VT_STATE_GROUND
                                        mem8[vt + VtParser.state] = t1
                                    end
                                end
                            elseif t0:32 == VT_STATE_ESC_INT then
                                // ---- VT_STATE_ESC_INT ----
                                if cur_ch:32 ~= 0x7F then
                                    if cur_ch:32 <=u 0x2F then
                                        mem8[vt + VtParser.interm_ch] = cur_ch
                                    else
                                        t1:32 = mem8[vt + VtParser.interm_ch]
                                        if t1:32 == '(' then
                                            if cur_ch:32 == '0' then
                                                t1:32 = 1
                                                mem8[scr + screen.Screen.charset_g0] = t1
                                            elseif cur_ch:32 == 'B' then
                                                t1:32 = 0
                                                mem8[scr + screen.Screen.charset_g0] = t1
                                            end
                                        end
                                        t1:32 = VT_STATE_GROUND
                                        mem8[vt + VtParser.state] = t1
                                    end
                                end
                            elseif t0:32 == VT_STATE_CSI then
                                // ---- VT_STATE_CSI ----
                                if cur_ch:32 ~= 0x7F then
                                    if cur_ch:32 >=u 0x40 then
                                        if cur_ch:32 <=u 0x7E then
                                            // Final byte: finalize param count & dispatch
                                            a3:32 = mem8[vt + VtParser.nparams]
                                            if a3:32 ~= 0 then
                                                a3:32 += 1
                                            else
                                                t1:32 = mem8[vt + VtParser.has_digit]
                                                if t1:32 ~= 0 then
                                                    a3:32 += 1
                                                end
                                            end
                                            a0 = vt
                                            a1 = scr
                                            a2:32 = cur_ch:32
                                            invoke _vt_dispatch_csi
                                            t1:32 = VT_STATE_GROUND
                                            mem8[vt + VtParser.state] = t1
                                        end
                                    elseif cur_ch:32 <=u 0x2F then
                                        // Intermediate: 0x20..0x2F
                                        mem8[vt + VtParser.interm_ch] = cur_ch
                                    else
                                        // Digit '0'..'9' (0x30..0x39)
                                        t1:32 = cur_ch:32
                                        t1:32 -= '0'
                                        if t1:32 <=u 9 then
                                            a2:32 = mem8[vt + VtParser.nparams]
                                            a0 = vt
                                            a0 += VtParser.params
                                            a3:32 = mem16[a0 + a2 * 2]
                                            t0:32 = 10
                                            a3:32 *= t0:32
                                            a3:32 += t1:32
                                            t0:32 = 65535
                                            if a3:32 >u t0:32 then
                                                a3:32 = t0:32
                                            end
                                            mem16[a0 + a2 * 2] = a3
                                            t0:32 = 1
                                            mem8[vt + VtParser.has_digit] = t0
                                        elseif cur_ch:32 == ';' then
                                            a2:32 = mem8[vt + VtParser.nparams]
                                            if a2:32 <u VT_MAX_PARAMS - 1 then
                                                a2:32 += 1
                                                mem8[vt + VtParser.nparams] = a2
                                                a0 = vt
                                                a0 += VtParser.params
                                                t0:32 = 0
                                                mem16[a0 + a2 * 2] = t0
                                                mem8[vt + VtParser.has_digit] = t0
                                            end
                                        elseif cur_ch:32 == ':' then
                                            a2:32 = mem8[vt + VtParser.nparams]
                                            addr.near @a0, _bit16_table
                                            t0:32 = mem16[a0 + a2 * 2]
                                            t1:32 = mem16[vt + VtParser.sub_mask]
                                            t1:32 |= t0:32
                                            mem16[vt + VtParser.sub_mask] = t1
                                            if a2:32 <u VT_MAX_PARAMS - 1 then
                                                a2:32 += 1
                                                mem8[vt + VtParser.nparams] = a2
                                                a0 = vt
                                                a0 += VtParser.params
                                                t0:32 = 0
                                                mem16[a0 + a2 * 2] = t0
                                                mem8[vt + VtParser.has_digit] = t0
                                            end
                                        else
                                            // Private prefix: '?', '>', '<', '=' (0x3C..0x3F)
                                            t0:32 = mem8[vt + VtParser.nparams]
                                            if t0:32 == 0 then
                                                t1:32 = mem8[vt + VtParser.has_digit]
                                                if t1:32 == 0 then
                                                    mem8[vt + VtParser.private_ch] = cur_ch
                                                end
                                            end
                                        end
                                    end
                                end
                            elseif t0:32 == VT_STATE_OSC then
                                // ---- VT_STATE_OSC ----
                                if cur_ch:32 == 0x07 then
                                    a0 = vt
                                    a1 = scr
                                    invoke _vt_dispatch_osc
                                    t1:32 = VT_STATE_GROUND
                                    mem8[vt + VtParser.state] = t1
                                else
                                    t1:32 = mem16[vt + VtParser.osc_len]
                                    if t1:32 <u VT_OSC_CAP - 1 then
                                        a0 = vt
                                        a0 += VtParser.osc_buf
                                        mem8[a0 + t1] = cur_ch
                                        t1:32 += 1
                                        mem16[vt + VtParser.osc_len] = t1
                                    end
                                end
                            elseif t0:32 == VT_STATE_DCS then
                                // ---- VT_STATE_DCS ----
                                if cur_ch:32 == 0x07 then
                                    t1:32 = VT_STATE_GROUND
                                    mem8[vt + VtParser.state] = t1
                                end
                            end
                        end
                    end
                end
            end
        end
        ret
    end

end
