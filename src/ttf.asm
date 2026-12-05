// src/ttf.asm — Layer 2: Pure-Assembly TrueType (.ttf/.ttc) Parser & 8x8 SSAA Rasterizer
// Dependencies: Layer 0 (abi.asm), Layer 1 (linux.asm, font.asm)
// Parses SFNT/TTC tables (head, hhea, hmtx, maxp, cmap fmt 4 & 12, loca fmt 0 & 1, glyf
// simple & composite) and rasterizes ASCII 0x20..0x7E into 9x18 8-bit AA coverage atlases.
// Zero libc, zero FreeType, zero writable globals. Dual-arch portable (aapcs64 + sysv_x64).

if_arch x86
    bits 64
end

import "abi.asm" as abi
import "linux.asm" as linux
import "font.asm" as font

// ============================================================================
// Constants & Workspace Structs
// ============================================================================

SFNT_TRUETYPE    = 0x00010000
SFNT_TRUE        = 0x74727565   // 'true'
TAG_TTCF         = 0x74746366   // 'ttcf'
TAG_HEAD         = 0x68656164   // 'head'
TAG_HHEA         = 0x68686561   // 'hhea'
TAG_HMTX         = 0x686D7478   // 'hmtx'
TAG_MAXP         = 0x6D617870   // 'maxp'
TAG_CMAP         = 0x636D6170   // 'cmap'
TAG_LOCA         = 0x6C6F6361   // 'loca'
TAG_GLYF         = 0x676C7966   // 'glyf'

TTF_SS           = 8
TTF_SUB_W        = 72           // 9 * 8
TTF_SUB_H        = 144          // 18 * 8
TTF_WIND_STRIDE  = 76           // 73 active cols (0..72) + 3 pad
TTF_WIND_BYTES   = 10944        // 144 * 76
TTF_MAX_PTS      = 1024
TTF_MAX_CONTOURS = 64
TTF_MAX_FILE_SZ  = 67108864     // 64 MiB safety cap

// Simple glyph point flag bits
GLYF_ON_CURVE    = 0x01
GLYF_X_SHORT     = 0x02
GLYF_Y_SHORT     = 0x04
GLYF_REPEAT      = 0x08
GLYF_X_SAME_POS  = 0x10
GLYF_Y_SAME_POS  = 0x20

// Composite glyph flag bits
COMP_ARG_WORDS   = 0x0001
COMP_ARGS_XY     = 0x0002
COMP_SCALE       = 0x0008
COMP_MORE        = 0x0020
COMP_XY_SCALE    = 0x0040
COMP_2X2         = 0x0080

struct TtfFace
    data:         u64           // +0   file bytes
    size:         u64           // +8   file size
    glyf_off:     u32           // +16
    glyf_len:     u32           // +20
    loca_off:     u32           // +24
    loca_len:     u32           // +28
    hmtx_off:     u32           // +32
    hmtx_len:     u32           // +36
    cmap_sub:     u32           // +40
    cmap_fmt:     u32           // +44
    upem:         u32           // +48
    loca_fmt:     u32           // +52
    num_glyphs:   u32           // +56
    num_hmetrics: u32           // +60
    ascent:       i32           // +64
    descent:      i32           // +68
    adv_w:        u32           // +72
    scale_q16:    i32           // +76  subpixels * 65536 / font_unit
    x_off_fp:     i32           // +80  24.8 fixed-point subpixel X offset
    y_base_fp:    i32           // +84  24.8 fixed-point subpixel baseline Y
end
assert TtfFace.SIZE == 88

struct TtfWork
    face:     TtfFace                       // +0..87
    _pad0:    u64                           // +88..95
    end_pts:  u16[TTF_MAX_CONTOURS]         // +96..223
    pt_flags: u8[TTF_MAX_PTS]               // +224..1247
    pt_x:     i32[TTF_MAX_PTS]              // +1248..5343
    pt_y:     i32[TTF_MAX_PTS]              // +5344..9439
    wind:     i8[TTF_WIND_BYTES]            // +9440..20383
    px_cnt:   u16[abi.FONT_GLYPH_BYTES]     // +20384..20707
    _pad1:    u32                           // +20708..20711
end
assert TtfWork.face == 0
assert TtfWork.wind == 9440
assert TtfWork.px_cnt == 20384

// ============================================================================
// Machine-Checkable Portable Contracts (12 routines)
// ============================================================================

contract _ttf_be16
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.t0, flags
    stack_max 0
    stack_net 0
end

contract _ttf_be32
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.t0, flags
    stack_max 0
    stack_net 0
end

contract _ttf_parse_face
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 256
    stack_net 0
end

contract _ttf_cmap_lookup
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 128
    stack_net 0
end

contract _ttf_glyph_range
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0, abi.ret1
    clobbers  abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 0
    stack_net 0
end

contract _ttf_add_edge
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4
    outputs   none
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.ret0, abi.t0, abi.t1, flags
    stack_max 96
    stack_net 0
end

contract _ttf_add_quad
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5
    outputs   none
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.ret0, abi.t0, abi.t1, flags
    stack_max 256
    stack_net 0
end

contract _ttf_raster_simple
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4
    outputs   none
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.ret0, abi.t0, abi.t1, flags
    stack_max 512
    stack_net 0
end

contract _ttf_raster_glyph
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   none
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.ret0, abi.ret1, abi.t0, abi.t1, flags
    stack_max 768
    stack_net 0
end

contract ttf_rasterize_mem_work
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.ret1, abi.t0, abi.t1, flags
    stack_max 960
    stack_net 0
end

contract ttf_rasterize_mem
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.ret1, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 1088
    stack_net 0
end

contract ttf_load_file
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.ret1, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 1152
    stack_net 0
end

contract ttf_load_font_pair
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.ret1, abi.t0, abi.t1, abi.syscall_clobbers, flags
    stack_max 1280
    stack_net 0
end

// ============================================================================
// Implementation (pure RX region text, align=16)
// ============================================================================

region text, align=16

// ----------------------------------------------------------------------------
// Bounds-checked big-endian readers:
// _ttf_be16(arg0=base, arg1=size, arg2=offset) -> ret0=u16 (0 if OOB)
// _ttf_be32(arg0=base, arg1=size, arg2=offset) -> ret0=u32 (0 if OOB)
// ----------------------------------------------------------------------------
_ttf_be16:
    do
        let base @ abi.arg0, size @ abi.arg1, off @ abi.arg2
        let res @ abi.ret0, end_off @ abi.t0
        if off >=u size then
            res:32 = 0
            ret
        end
        end_off = off
        end_off += 2
        if end_off >u size then
            res:32 = 0
            ret
        end
        res:32 = mem16[base + off]
        if_arch aarch64
            rev16 @res:32, @res:32
        elseif_arch x86
            bswap @res:32
            shr @res:32, 16
        end
        ret
    end

_ttf_be32:
    do
        let base @ abi.arg0, size @ abi.arg1, off @ abi.arg2
        let res @ abi.ret0, end_off @ abi.t0
        if off >=u size then
            res:32 = 0
            ret
        end
        end_off = off
        end_off += 4
        if end_off >u size then
            res:32 = 0
            ret
        end
        res:32 = mem32[base + off]
        if_arch aarch64
            rev @res:32, @res:32
        elseif_arch x86
            bswap @res:32
        end
        ret
    end

// ----------------------------------------------------------------------------
// _ttf_parse_face(arg0=TtfFace*, arg1=data, arg2=size) -> ret0=0 ok, -1 err
// ----------------------------------------------------------------------------
_ttf_parse_face:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let a4 @ abi.arg4, a5 @ abi.arg5, r0 @ abi.ret0
        let t0 @ abi.t0, t1 @ abi.t1
        let s_face @ abi.s0, s_tag @ abi.s1, s_data @ abi.s2
        let s_size @ abi.s3, s_cur @ abi.s4, s_idx @ abi.s5

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, locals(head_off: u32, hhea_off: u32, maxp_off: u32, cmap_off: u32, cmap_len: u32, sfnt_off: u32, num_tbls: u32, best_pri: u32), align 16
            s_face = a0
            s_data = a1
            s_size = a2

            if s_face == 0 then
                goto .fail
            end
            if s_data == 0 then
                goto .fail
            end
            if s_size <u 64 then
                goto .fail
            end

            a0 = s_face
            a1:32 = TtfFace.SIZE
            invoke linux.mem_zero

            mem64[s_face + TtfFace.data] = s_data
            mem64[s_face + TtfFace.size] = s_size
            t0:32 = 0
            mem32[stack + frame.head_off] = t0:32
            mem32[stack + frame.hhea_off] = t0:32
            mem32[stack + frame.maxp_off] = t0:32
            mem32[stack + frame.cmap_off] = t0:32
            mem32[stack + frame.cmap_len] = t0:32
            mem32[stack + frame.sfnt_off] = t0:32

            // Check SFNT or TTC magic at offset 0
            a0 = s_data
            a1 = s_size
            a2 = 0
            invoke _ttf_be32
            movi @t0, TAG_TTCF
            if r0:32 == t0:32 then
                // TrueType Collection: verify numFonts >= 1 and pick face 0 offset at +12
                a0 = s_data
                a1 = s_size
                a2 = 8
                invoke _ttf_be32
                if r0:32 == 0 then
                    goto .fail
                end
                a0 = s_data
                a1 = s_size
                a2 = 12
                invoke _ttf_be32
                mem32[stack + frame.sfnt_off] = r0:32
                a2 = r0
                a0 = s_data
                a1 = s_size
                invoke _ttf_be32
            end

            movi @t0, SFNT_TRUETYPE
            if r0:32 ~= t0:32 then
                movi @t0, SFNT_TRUE
                if r0:32 ~= t0:32 then
                    goto .fail
                end
            end

            a2:32 = mem32[stack + frame.sfnt_off]
            a2:32 += 4
            a0 = s_data
            a1 = s_size
            invoke _ttf_be16
            if r0:32 == 0 then
                goto .fail
            end
            if r0:32 >u 256 then
                goto .fail
            end
            mem32[stack + frame.num_tbls] = r0:32

            // Scan table records starting at sfnt_off + 12 (16 bytes each)
            s_cur:32 = mem32[stack + frame.sfnt_off]
            s_cur:32 += 12
            s_idx:32 = 0
            t0:32 = mem32[stack + frame.num_tbls]
            while s_idx:32 <u t0:32 do
                r0 = s_cur
                r0 += 16
                if r0 >u s_size then
                    goto .fail
                end

                a0 = s_data
                a1 = s_size
                a2 = s_cur
                invoke _ttf_be32
                s_tag:32 = r0:32                    // tag

                a0 = s_data
                a1 = s_size
                a2 = s_cur
                a2 += 8
                invoke _ttf_be32
                a4:32 = r0:32                       // table offset

                a0 = s_data
                a1 = s_size
                a2 = s_cur
                a2 += 12
                invoke _ttf_be32
                a5:32 = r0:32                       // table length

                r0 = a4
                r0 += a5
                if r0 <=u s_size then
                    movi @t0, TAG_HEAD
                    if s_tag:32 == t0:32 then
                        mem32[stack + frame.head_off] = a4:32
                    else
                        movi @t0, TAG_HHEA
                        if s_tag:32 == t0:32 then
                            mem32[stack + frame.hhea_off] = a4:32
                        else
                            movi @t0, TAG_HMTX
                            if s_tag:32 == t0:32 then
                                mem32[s_face + TtfFace.hmtx_off] = a4:32
                                mem32[s_face + TtfFace.hmtx_len] = a5:32
                            else
                                movi @t0, TAG_MAXP
                                if s_tag:32 == t0:32 then
                                    mem32[stack + frame.maxp_off] = a4:32
                                else
                                    movi @t0, TAG_CMAP
                                    if s_tag:32 == t0:32 then
                                        mem32[stack + frame.cmap_off] = a4:32
                                        mem32[stack + frame.cmap_len] = a5:32
                                    else
                                        movi @t0, TAG_LOCA
                                        if s_tag:32 == t0:32 then
                                            mem32[s_face + TtfFace.loca_off] = a4:32
                                            mem32[s_face + TtfFace.loca_len] = a5:32
                                        else
                                            movi @t0, TAG_GLYF
                                            if s_tag:32 == t0:32 then
                                                mem32[s_face + TtfFace.glyf_off] = a4:32
                                                mem32[s_face + TtfFace.glyf_len] = a5:32
                                            end
                                        end
                                    end
                                end
                            end
                        end
                    end
                end

                s_cur:32 += 16
                s_idx:32 += 1
                t0:32 = mem32[stack + frame.num_tbls]
            end

            t0:32 = mem32[stack + frame.head_off]
            if t0:32 == 0 then
                goto .fail
            end
            t0:32 = mem32[stack + frame.hhea_off]
            if t0:32 == 0 then
                goto .fail
            end
            t0:32 = mem32[stack + frame.maxp_off]
            if t0:32 == 0 then
                goto .fail
            end
            t0:32 = mem32[stack + frame.cmap_off]
            if t0:32 == 0 then
                goto .fail
            end
            t0:32 = mem32[s_face + TtfFace.hmtx_off]
            if t0:32 == 0 then
                goto .fail
            end
            t0:32 = mem32[s_face + TtfFace.loca_off]
            if t0:32 == 0 then
                goto .fail
            end
            t0:32 = mem32[s_face + TtfFace.glyf_off]
            if t0:32 == 0 then
                goto .fail
            end

            // head: upem (+18), indexToLocFormat (+50)
            s_cur:32 = mem32[stack + frame.head_off]
            a0 = s_data
            a1 = s_size
            a2 = s_cur
            a2 += 18
            invoke _ttf_be16
            if r0:32 <u 16 then
                goto .fail
            end
            mem32[s_face + TtfFace.upem] = r0:32

            a0 = s_data
            a1 = s_size
            a2 = s_cur
            a2 += 50
            invoke _ttf_be16
            if r0:32 >u 1 then
                goto .fail
            end
            mem32[s_face + TtfFace.loca_fmt] = r0:32

            // maxp: numGlyphs (+4)
            s_cur:32 = mem32[stack + frame.maxp_off]
            a0 = s_data
            a1 = s_size
            a2 = s_cur
            a2 += 4
            invoke _ttf_be16
            if r0:32 == 0 then
                goto .fail
            end
            mem32[s_face + TtfFace.num_glyphs] = r0:32

            // hhea: ascent (+4, i16), descent (+6, i16), numberOfHMetrics (+34, u16)
            s_cur:32 = mem32[stack + frame.hhea_off]
            a0 = s_data
            a1 = s_size
            a2 = s_cur
            a2 += 4
            invoke _ttf_be16
            r0:32 = sext16(r0)
            mem32[s_face + TtfFace.ascent] = r0:32

            a0 = s_data
            a1 = s_size
            a2 = s_cur
            a2 += 6
            invoke _ttf_be16
            r0:32 = sext16(r0)
            mem32[s_face + TtfFace.descent] = r0:32

            a0 = s_data
            a1 = s_size
            a2 = s_cur
            a2 += 34
            invoke _ttf_be16
            if r0:32 == 0 then
                goto .fail
            end
            mem32[s_face + TtfFace.num_hmetrics] = r0:32

            // cmap: pick best Unicode subtable (format 4 or 12)
            s_cur:32 = mem32[stack + frame.cmap_off]
            a0 = s_data
            a1 = s_size
            a2 = s_cur
            a2 += 2
            invoke _ttf_be16
            if r0:32 == 0 then
                goto .fail
            end
            if r0:32 >u 128 then
                r0:32 = 128
            end
            mem32[stack + frame.num_tbls] = r0:32
            t0:32 = 0
            mem32[stack + frame.best_pri] = t0:32

            s_tag:32 = s_cur:32
            s_tag:32 += 4
            s_idx:32 = 0
            t0:32 = mem32[stack + frame.num_tbls]
            while s_idx:32 <u t0:32 do
                a0 = s_data
                a1 = s_size
                a2 = s_tag
                invoke _ttf_be16
                a4:32 = r0:32                       // platformID

                a0 = s_data
                a1 = s_size
                a2 = s_tag
                a2 += 2
                invoke _ttf_be16
                a5:32 = r0:32                       // encodingID

                a0 = s_data
                a1 = s_size
                a2 = s_tag
                a2 += 4
                invoke _ttf_be32
                r0:32 += s_cur:32
                t1:32 = r0:32                       // subtable offset

                a0 = s_data
                a1 = s_size
                a2 = t1
                invoke _ttf_be16
                a3:32 = r0:32                       // format

                if a3:32 == 4 then
                    t0:32 = 1
                elseif a3:32 == 12 then
                    t0:32 = 1
                else
                    t0:32 = 0
                end

                if t0:32 ~= 0 then
                    r0:32 = 1
                    if a4:32 == 3 then
                        if a5:32 == 10 then
                            r0:32 = 4
                        elseif a5:32 == 1 then
                            r0:32 = 3
                        end
                    elseif a4:32 == 0 then
                        r0:32 = 2
                    end
                    t0:32 = mem32[stack + frame.best_pri]
                    if r0:32 >u t0:32 then
                        mem32[stack + frame.best_pri] = r0:32
                        mem32[s_face + TtfFace.cmap_sub] = t1:32
                        mem32[s_face + TtfFace.cmap_fmt] = a3:32
                    end
                end

                s_tag:32 += 8
                s_idx:32 += 1
                t0:32 = mem32[stack + frame.num_tbls]
            end

            t0:32 = mem32[stack + frame.best_pri]
            if t0:32 == 0 then
                goto .fail
            end

            // Reference advance width from 'M' (fallback '0', fallback upem * 6 / 10)
            a0 = s_face
            a1:32 = 'M'
            invoke _ttf_cmap_lookup
            if r0:32 == 0 then
                a0 = s_face
                a1:32 = '0'
                invoke _ttf_cmap_lookup
            end
            a3:32 = mem32[s_face + TtfFace.num_hmetrics]
            if r0:32 >=u a3:32 then
                r0:32 = a3:32
                r0:32 -= 1
            end
            r0:32 <<= 2
            t0:32 = mem32[s_face + TtfFace.hmtx_off]
            r0:32 += t0:32
            a2 = r0
            a0 = s_data
            a1 = s_size
            invoke _ttf_be16
            if r0:32 == 0 then
                r0:32 = mem32[s_face + TtfFace.upem]
                a3:32 = 6
                r0:32 *= a3:32
                a3:32 = 10
                if_arch aarch64
                    udiv @r0:32, @r0:32, @a3:32
                elseif_arch x86
                    xor edx, edx
                    div @a3:32
                end
            end
            mem32[s_face + TtfFace.adv_w] = r0:32

            // scale_q16 = min(4561305 / adv_w, 9437184 / line_h)
            // 4561305 = 8.7 * 8 * 65536; 9437184 = 18.0 * 8 * 65536
            a3:32 = r0:32
            movi @r0, 4561305
            if_arch aarch64
                udiv @r0:32, @r0:32, @a3:32
            elseif_arch x86
                xor edx, edx
                div @a3:32
            end
            s_cur:32 = r0:32                        // s1

            a3:32 = mem32[s_face + TtfFace.ascent]
            t0:32 = mem32[s_face + TtfFace.descent]
            a3:32 -= t0:32
            if a3:32 <s 16 then
                r0:32 = mem32[s_face + TtfFace.upem]
                a3:32 = 13
                r0:32 *= a3:32
                a3:32 = 10
                if_arch aarch64
                    udiv @r0:32, @r0:32, @a3:32
                elseif_arch x86
                    xor edx, edx
                    div @a3:32
                end
                a3:32 = r0:32                       // line_h
                t0:32 = mem32[s_face + TtfFace.upem]
                mem32[s_face + TtfFace.ascent] = t0:32
                t0:32 -= a3:32
                mem32[s_face + TtfFace.descent] = t0:32
            end
            movi @r0, 9437184
            if_arch aarch64
                udiv @r0:32, @r0:32, @a3:32
            elseif_arch x86
                xor edx, edx
                div @a3:32
            end
            if r0:32 >u s_cur:32 then
                r0:32 = s_cur:32
            end
            if r0:32 == 0 then
                goto .fail
            end
            mem32[s_face + TtfFace.scale_q16] = r0:32
            s_idx:32 = r0:32                        // scale_q16 (zero-extended)

            // x_off_fp = (TTF_SUB_W * 256 - ((adv_w * scale_q16) >> 8)) >> 1
            r0:32 = mem32[s_face + TtfFace.adv_w]
            r0 *= s_idx
            r0 >>>= 8
            a2:32 = TTF_SUB_W * 256
            a2:32 -= r0:32
            a2:32 >>>= 1
            mem32[s_face + TtfFace.x_off_fp] = a2:32

            // y_base_fp = ((ascent * scale_q16) >> 8) + ((TTF_SUB_H * 256 - ((line_h * scale_q16) >> 8)) >> 1)
            r0 = sext32(a3)
            r0 *= s_idx
            r0 >>>= 8
            a2:32 = TTF_SUB_H * 256
            a2:32 -= r0:32
            if a2:32 <s 0 then
                a2:32 = 0
            end
            a2:32 >>>= 1
            r0 = smem32[s_face + TtfFace.ascent]
            r0 *= s_idx
            r0 >>>= 8
            r0:32 += a2:32
            mem32[s_face + TtfFace.y_base_fp] = r0:32

            r0:32 = 0
            goto .done

        .fail:
            r0 = -1
        .done:
        end
        ret
    end

// ----------------------------------------------------------------------------
// _ttf_cmap_lookup(arg0=TtfFace*, arg1=cp_u32) -> ret0=glyph_id_u32
// ----------------------------------------------------------------------------
_ttf_cmap_lookup:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let a4 @ abi.arg4, a5 @ abi.arg5, r0 @ abi.ret0
        let t0 @ abi.t0, t1 @ abi.t1
        let s_face @ abi.s0, s_sub @ abi.s1, s_cp @ abi.s2
        let s_data @ abi.s3, s_size @ abi.s4, s_cnt @ abi.s5

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, align 16
            s_face = a0
            s_cp:32 = a1:32
            s_data = mem64[s_face + TtfFace.data]
            s_size = mem64[s_face + TtfFace.size]
            s_sub:32 = mem32[s_face + TtfFace.cmap_sub]

            t0:32 = mem32[s_face + TtfFace.cmap_fmt]
            if t0:32 == 12 then
                // Format 12
                a0 = s_data
                a1 = s_size
                a2 = s_sub
                a2 += 12
                invoke _ttf_be32
                s_cnt:32 = r0:32
                if s_cnt:32 == 0 then
                    goto .ret_zero
                end

                a3 = s_sub
                a3 += 16                            // cur group offset
                a4:32 = 0                           // group idx
                while a4:32 <u s_cnt:32 do
                    a0 = s_data
                    a1 = s_size
                    a2 = a3
                    invoke _ttf_be32
                    a5:32 = r0:32                   // startCharCode
                    if s_cp:32 <u a5:32 then
                        goto .ret_zero
                    end

                    a0 = s_data
                    a1 = s_size
                    a2 = a3
                    a2 += 4
                    invoke _ttf_be32                // endCharCode
                    if s_cp:32 <=u r0:32 then
                        a0 = s_data
                        a1 = s_size
                        a2 = a3
                        a2 += 8
                        invoke _ttf_be32            // startGlyphID
                        s_cp:32 -= a5:32
                        r0:32 += s_cp:32
                        goto .clamp_gid
                    end

                    a3 += 12
                    a4:32 += 1
                end
                goto .ret_zero
            end

            // Format 4
            t0:32 = 0xFFFF
            if s_cp:32 >u t0:32 then
                goto .ret_zero
            end
            a0 = s_data
            a1 = s_size
            a2 = s_sub
            a2 += 6
            invoke _ttf_be16
            s_cnt:32 = r0:32                        // segCountX2
            r0:32 >>= 1
            if r0:32 == 0 then
                goto .ret_zero
            end

            a3:32 = 0
            while a3:32 <u s_cnt:32 do
                a2 = s_sub
                a2 += 14
                a2 += a3
                a0 = s_data
                a1 = s_size
                invoke _ttf_be16
                if s_cp:32 <=u r0:32 then
                    break
                end
                a3:32 += 2
            end
            if a3:32 >=u s_cnt:32 then
                goto .ret_zero
            end

            // Found segment at byte offset a3
            a2 = s_sub
            a2 += 16
            a2 += s_cnt
            a2 += a3
            a0 = s_data
            a1 = s_size
            invoke _ttf_be16
            if s_cp:32 <u r0:32 then
                goto .ret_zero
            end
            a4:32 = r0:32                           // startCode

            a2 = s_sub
            a2 += 16
            a2 += s_cnt
            a2 += s_cnt
            a2 += a3
            a0 = s_data
            a1 = s_size
            invoke _ttf_be16
            a5:32 = r0:32                           // idDelta

            a2 = s_sub
            a2 += 16
            a2 += s_cnt
            a2 += s_cnt
            a2 += s_cnt
            a2 += a3
            t1 = a2                                 // idRangeOffset_addr
            a0 = s_data
            a1 = s_size
            invoke _ttf_be16
            if r0:32 == 0 then
                r0:32 = s_cp:32
                r0:32 += a5:32
                r0:32 &= 0xFFFF
                goto .clamp_gid
            end

            a2:32 = s_cp:32
            a2:32 -= a4:32
            a2:32 <<= 1
            a2:32 += r0:32
            a2:32 += t1:32
            a0 = s_data
            a1 = s_size
            invoke _ttf_be16
            if r0:32 == 0 then
                goto .ret_zero
            end
            r0:32 += a5:32
            r0:32 &= 0xFFFF

        .clamp_gid:
            t0:32 = mem32[s_face + TtfFace.num_glyphs]
            if r0:32 <u t0:32 then
                goto .done
            end
        .ret_zero:
            r0:32 = 0
        .done:
        end
        ret
    end

// ----------------------------------------------------------------------------
// _ttf_glyph_range(arg0=TtfFace*, arg1=gid_u32) -> ret0=abs_off, ret1=byte_len
// ----------------------------------------------------------------------------
_ttf_glyph_range:
    do
        let face @ abi.arg0, gid @ abi.arg1
        let res_off @ abi.ret0, res_len @ abi.ret1
        let size @ abi.arg3, data @ abi.arg4, tmp @ abi.arg5
        let off0 @ abi.t0, off1 @ abi.t1

        tmp:32 = mem32[face + TtfFace.num_glyphs]
        if gid:32 >=u tmp:32 then
            res_off:32 = 0
            res_len:32 = 0
            ret
        end
        data = mem64[face + TtfFace.data]
        size = mem64[face + TtfFace.size]
        tmp:32 = mem32[face + TtfFace.loca_fmt]
        if tmp:32 == 0 then
            off0:32 = gid:32
            off0:32 <<= 1
            off1:32 = off0:32
            off1:32 += 4
            tmp:32 = mem32[face + TtfFace.loca_len]
            if off1:32 >u tmp:32 then
                res_off:32 = 0
                res_len:32 = 0
                ret
            end
            tmp:32 = mem32[face + TtfFace.loca_off]
            off0:32 += tmp:32
            tmp = data
            tmp += off0
            off0:32 = mem16[tmp]
            if_arch aarch64
                rev16 @off0:32, @off0:32
            elseif_arch x86
                bswap @off0:32
                shr @off0:32, 16
            end
            off0:32 <<= 1
            off1:32 = mem16[tmp + 2]
            if_arch aarch64
                rev16 @off1:32, @off1:32
            elseif_arch x86
                bswap @off1:32
                shr @off1:32, 16
            end
            off1:32 <<= 1
        else
            off0:32 = gid:32
            off0:32 <<= 2
            off1:32 = off0:32
            off1:32 += 8
            tmp:32 = mem32[face + TtfFace.loca_len]
            if off1:32 >u tmp:32 then
                res_off:32 = 0
                res_len:32 = 0
                ret
            end
            tmp:32 = mem32[face + TtfFace.loca_off]
            off0:32 += tmp:32
            tmp = data
            tmp += off0
            off0:32 = mem32[tmp]
            if_arch aarch64
                rev @off0:32, @off0:32
            elseif_arch x86
                bswap @off0:32
            end
            off1:32 = mem32[tmp + 4]
            if_arch aarch64
                rev @off1:32, @off1:32
            elseif_arch x86
                bswap @off1:32
            end
        end

        if off1:32 <=u off0:32 then
            res_off:32 = 0
            res_len:32 = 0
            ret
        end
        tmp:32 = mem32[face + TtfFace.glyf_len]
        if off1:32 >u tmp:32 then
            res_off:32 = 0
            res_len:32 = 0
            ret
        end
        off1:32 -= off0:32
        tmp:32 = mem32[face + TtfFace.glyf_off]
        off0:32 += tmp:32
        tmp = off0
        tmp += off1
        if tmp >u size then
            res_off:32 = 0
            res_len:32 = 0
            ret
        end
        res_off = off0
        res_len = off1
        ret
    end

// ----------------------------------------------------------------------------
// _ttf_add_edge(arg0=TtfWork*, arg1=ax_fp, arg2=ay_fp, arg3=bx_fp, arg4=by_fp)
// ----------------------------------------------------------------------------
_ttf_add_edge:
    do
        let work @ abi.arg0, p0x @ abi.arg1, p0y @ abi.arg2
        let p1x @ abi.arg3, p1y @ abi.arg4, dir @ abi.arg5
        let r0 @ abi.ret0, r_cur @ abi.t0, r_end @ abi.t1
        let s_wind @ abi.s0, s_dx @ abi.s1, s_dy @ abi.s2
        let s_ax @ abi.s3, s_ay @ abi.s4

        frame save abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, align 16
            if p0y:32 == p1y:32 then
                goto .done
            end
            s_wind = work

            dir:32 = 1
            if p0y:32 >s p1y:32 then
                dir:32 = -1
                r_cur:32 = p0x:32
                p0x:32 = p1x:32
                p1x:32 = r_cur:32
                r_cur:32 = p0y:32
                p0y:32 = p1y:32
                p1y:32 = r_cur:32
            end

            r0:32 = p0y:32
            r0:32 += 127
            r0:32 >>>= 8
            if r0:32 <s 0 then
                r0:32 = 0
            end
            if r0:32 >=s TTF_SUB_H then
                goto .done
            end
            r_cur:32 = r0:32                        // r = r0

            r0:32 = p1y:32
            r0:32 += 127
            r0:32 >>>= 8
            if r0:32 >s TTF_SUB_H then
                r0:32 = TTF_SUB_H
            end
            if r_cur:32 >=s r0:32 then
                goto .done
            end
            r_end:32 = r0:32                        // r1

            p1x:32 -= p0x:32
            s_dx = sext32(p1x)                      // dx
            p1y:32 -= p0y:32
            s_dy = sext32(p1y)                      // dy (> 0)
            s_ax:32 = p0x:32
            s_ay:32 = p0y:32
            movi @r0, TtfWork.wind
            s_wind += r0

            while r_cur:32 <s r_end:32 do
                r0:32 = r_cur:32
                r0:32 <<= 8
                r0:32 += 128
                r0:32 -= s_ay:32
                r0 = sext32(r0)
                r0 *= s_dx
                if_arch aarch64
                    sdiv @r0, @r0, @s_dy
                elseif_arch x86
                    cqo
                    idiv @s_dy
                end
                r0:32 += s_ax:32
                r0:32 += 128
                r0:32 >>>= 8
                if r0:32 <s 0 then
                    r0:32 = 0
                end
                if r0:32 >s TTF_SUB_W then
                    r0:32 = TTF_SUB_W
                end
                p1x:32 = r_cur:32
                p1y:32 = TTF_WIND_STRIDE
                p1x:32 *= p1y:32
                p1x:32 += r0:32
                p1y:32 = mem8[s_wind + p1x]
                p1y:32 += dir:32
                mem8[s_wind + p1x] = p1y:32

                r_cur:32 += 1
            end

        .done:
        end
        ret
    end

// ----------------------------------------------------------------------------
// _ttf_add_quad(arg0=TtfWork*, arg1=x0_fp, arg2=y0_fp, arg3=cx_fp, arg4=cy_fp,
//               arg5=(y1_fp<<32)|(x1_fp&0xFFFFFFFF))
// ----------------------------------------------------------------------------
_ttf_add_quad:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let a4 @ abi.arg4, a5 @ abi.arg5, r0 @ abi.ret0
        let s_work @ abi.s0, s_w2 @ abi.s1, s_k @ abi.s2
        let s_u @ abi.s3, s_w0 @ abi.s4, s_w1 @ abi.s5

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, locals(x0: i32, y0: i32, cx: i32, cy: i32, x1: i32, y1: i32, px: i32, py: i32, k: i32), align 16
            s_work = a0
            mem32[stack + frame.x0] = a1:32
            mem32[stack + frame.y0] = a2:32
            mem32[stack + frame.cx] = a3:32
            mem32[stack + frame.cy] = a4:32
            mem32[stack + frame.x1] = a5:32
            a5 >>>= 32
            mem32[stack + frame.y1] = a5:32
            mem32[stack + frame.px] = a1:32
            mem32[stack + frame.py] = a2:32
            r0:32 = 1
            mem32[stack + frame.k] = r0:32

            s_k:32 = mem32[stack + frame.k]
            while s_k:32 <=s 8 do
                s_u:32 = 8
                s_u:32 -= s_k:32                    // u = 8 - k

                s_w0:32 = s_u:32
                s_w0:32 *= s_u:32                   // w0 = u^2
                s_w1:32 = s_u:32
                s_w1:32 *= s_k:32
                s_w1:32 <<= 1                       // w1 = 2*u*k
                s_w2:32 = s_k:32
                s_w2:32 *= s_k:32                   // w2 = k^2

                r0 = smem32[stack + frame.x0]
                r0 *= s_w0
                a3 = smem32[stack + frame.cx]
                a3 *= s_w1
                r0 += a3
                a3 = smem32[stack + frame.x1]
                a3 *= s_w2
                r0 += a3
                r0 += 32
                r0 >>>= 6
                s_k:32 = r0:32                      // qx

                r0 = smem32[stack + frame.y0]
                r0 *= s_w0
                a3 = smem32[stack + frame.cy]
                a3 *= s_w1
                r0 += a3
                a3 = smem32[stack + frame.y1]
                a3 *= s_w2
                r0 += a3
                r0 += 32
                r0 >>>= 6
                s_u:32 = r0:32                      // qy

                a0 = s_work
                a1:32 = mem32[stack + frame.px]
                a2:32 = mem32[stack + frame.py]
                a3:32 = s_k:32
                a4:32 = s_u:32
                invoke _ttf_add_edge

                mem32[stack + frame.px] = s_k:32
                mem32[stack + frame.py] = s_u:32
                r0:32 = mem32[stack + frame.k]
                r0:32 += 1
                mem32[stack + frame.k] = r0:32
                s_k:32 = r0:32
            end
        end
        ret
    end

// ----------------------------------------------------------------------------
// _ttf_raster_simple(arg0=TtfWork*, arg1=glyph_off_u32, arg2=glyph_len_u32,
//                    arg3=dx_fu_i32, arg4=dy_fu_i32)
// ----------------------------------------------------------------------------
_ttf_raster_simple:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let a4 @ abi.arg4, a5 @ abi.arg5, r0 @ abi.ret0
        let t0 @ abi.t0, t1 @ abi.t1
        let s_work @ abi.s0, s_end @ abi.s1, s_data @ abi.s2
        let s_size @ abi.s3, s_cur @ abi.s4, s_p @ abi.s5

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, locals(dx_fu: i32, dy_fu: i32, num_c: u32, num_pts: u32, end_off: u32, c_idx: u32, p_idx: u32, p_end: u32, sx: i32, sy: i32, cx: i32, cy: i32, has_off: u32, off_x: i32, off_y: i32), align 16
            s_work = a0
            s_cur:32 = a1:32                        // cur_off = glyph_off
            s_p:32 = a2:32                          // glyph_len
            mem32[stack + frame.dx_fu] = a3:32
            mem32[stack + frame.dy_fu] = a4:32

            if s_p:32 <u 12 then
                goto .done
            end
            r0:32 = s_cur:32
            r0:32 += s_p:32
            mem32[stack + frame.end_off] = r0:32

            s_data = mem64[s_work + TtfWork.face + TtfFace.data]
            s_size = mem64[s_work + TtfWork.face + TtfFace.size]

            // numberOfContours (i16 at glyph_off)
            a0 = s_data
            a1 = s_size
            a2 = s_cur
            invoke _ttf_be16
            r0:32 = sext16(r0)
            if r0:32 <s 1 then
                goto .done
            end
            if r0:32 >s TTF_MAX_CONTOURS then
                goto .done
            end
            mem32[stack + frame.num_c] = r0:32

            // Skip 10-byte glyph header -> endPtsOfContours[num_c]
            s_cur:32 += 10
            a3:32 = r0:32
            a3:32 <<= 1
            a2:32 = s_cur:32
            a2:32 += a3:32
            a2:32 += 2
            t0:32 = mem32[stack + frame.end_off]
            if a2:32 >u t0:32 then
                goto .done
            end

            s_p:32 = 0
            t0:32 = mem32[stack + frame.num_c]
            while s_p:32 <u t0:32 do
                a0 = s_data
                a1 = s_size
                a2 = s_cur
                invoke _ttf_be16
                a3 = s_work
                a3 += TtfWork.end_pts
                mem16[a3 + s_p * 2] = r0:32
                s_cur:32 += 2
                s_p:32 += 1
                t0:32 = mem32[stack + frame.num_c]
            end

            a3:32 = mem32[stack + frame.num_c]
            a3:32 -= 1
            a4 = s_work
            a4 += TtfWork.end_pts
            r0:32 = mem16[a4 + a3 * 2]
            r0:32 += 1                              // num_pts = last_end_pt + 1
            if r0:32 <u 1 then
                goto .done
            end
            if r0:32 >u TTF_MAX_PTS then
                goto .done
            end
            mem32[stack + frame.num_pts] = r0:32

            // Skip instructions
            a0 = s_data
            a1 = s_size
            a2 = s_cur
            invoke _ttf_be16
            s_cur:32 += r0:32
            s_cur:32 += 2
            t0:32 = mem32[stack + frame.end_off]
            if s_cur:32 >u t0:32 then
                goto .done
            end

            // Unpack num_pts flags into work.pt_flags
            s_p:32 = 0
            s_end:32 = mem32[stack + frame.end_off]
            a4 = s_work
            a4 += TtfWork.pt_flags
            t0:32 = mem32[stack + frame.num_pts]
            while s_p:32 <u t0:32 do
                if s_cur:32 >=u s_end:32 then
                    goto .done
                end
                r0:32 = mem8[s_data + s_cur]
                s_cur:32 += 1
                mem8[a4 + s_p] = r0:32
                s_p:32 += 1
                a3:32 = r0:32
                a3:32 &= GLYF_REPEAT
                if a3:32 ~= 0 then
                    if s_cur:32 >=u s_end:32 then
                        goto .done
                    end
                    a3:32 = mem8[s_data + s_cur]
                    s_cur:32 += 1
                    while a3:32 ~= 0 do
                        if s_p:32 >=u t0:32 then
                            break
                        end
                        mem8[a4 + s_p] = r0:32
                        s_p:32 += 1
                        a3:32 -= 1
                    end
                end
            end

            // Unpack X coordinates -> work.pt_x
            s_p:32 = 0
            a4:32 = 0                               // x_acc = 0
            a5:32 = mem32[s_work + TtfWork.face + TtfFace.scale_q16]
            t0:32 = mem32[s_work + TtfWork.face + TtfFace.x_off_fp]
            t1:32 = mem32[stack + frame.dx_fu]
            a2:32 = mem32[stack + frame.num_pts]
            while s_p:32 <u a2:32 do
                a1 = s_work
                a1 += TtfWork.pt_flags
                a3:32 = mem8[a1 + s_p]
                a2:32 = a3:32
                a2:32 &= GLYF_X_SHORT
                if a2:32 ~= 0 then
                    if s_cur:32 >=u s_end:32 then
                        goto .done
                    end
                    r0:32 = mem8[s_data + s_cur]
                    s_cur:32 += 1
                    a2:32 = a3:32
                    a2:32 &= GLYF_X_SAME_POS
                    if a2:32 == 0 then
                        r0:32 = -r0:32
                    end
                    a4:32 += r0:32
                else
                    a2:32 = a3:32
                    a2:32 &= GLYF_X_SAME_POS
                    if a2:32 == 0 then
                        r0:32 = s_cur:32
                        r0:32 += 2
                        if r0:32 >u s_end:32 then
                            goto .done
                        end
                        r0:32 = mem16[s_data + s_cur]
                        if_arch aarch64
                            rev16 @r0:32, @r0:32
                        elseif_arch x86
                            bswap @r0:32
                            shr @r0:32, 16
                        end
                        r0:32 = sext16(r0)
                        s_cur:32 += 2
                        a4:32 += r0:32
                    end
                end
                // sx_fp = x_off_fp + (((x_acc + dx_fu) * scale_q16) >> 8)
                r0:32 = a4:32
                r0:32 += t1:32
                r0 = sext32(r0)
                r0 *= a5
                r0 >>>= 8
                r0:32 += t0:32
                a1 = s_work
                a1 += TtfWork.pt_x
                mem32[a1 + s_p * 4] = r0:32
                s_p:32 += 1
                a2:32 = mem32[stack + frame.num_pts]
            end

            // Unpack Y coordinates -> work.pt_y
            s_p:32 = 0
            a4:32 = 0                               // y_acc = 0
            a5:32 = mem32[s_work + TtfWork.face + TtfFace.scale_q16]
            t0:32 = mem32[s_work + TtfWork.face + TtfFace.y_base_fp]
            t1:32 = mem32[stack + frame.dy_fu]
            a2:32 = mem32[stack + frame.num_pts]
            while s_p:32 <u a2:32 do
                a1 = s_work
                a1 += TtfWork.pt_flags
                a3:32 = mem8[a1 + s_p]
                a2:32 = a3:32
                a2:32 &= GLYF_Y_SHORT
                if a2:32 ~= 0 then
                    if s_cur:32 >=u s_end:32 then
                        goto .done
                    end
                    r0:32 = mem8[s_data + s_cur]
                    s_cur:32 += 1
                    a2:32 = a3:32
                    a2:32 &= GLYF_Y_SAME_POS
                    if a2:32 == 0 then
                        r0:32 = -r0:32
                    end
                    a4:32 += r0:32
                else
                    a2:32 = a3:32
                    a2:32 &= GLYF_Y_SAME_POS
                    if a2:32 == 0 then
                        r0:32 = s_cur:32
                        r0:32 += 2
                        if r0:32 >u s_end:32 then
                            goto .done
                        end
                        r0:32 = mem16[s_data + s_cur]
                        if_arch aarch64
                            rev16 @r0:32, @r0:32
                        elseif_arch x86
                            bswap @r0:32
                            shr @r0:32, 16
                        end
                        r0:32 = sext16(r0)
                        s_cur:32 += 2
                        a4:32 += r0:32
                    end
                end
                // sy_fp = y_base_fp - (((y_acc + dy_fu) * scale_q16) >> 8)
                r0:32 = a4:32
                r0:32 += t1:32
                r0 = sext32(r0)
                r0 *= a5
                r0 >>>= 8
                a2:32 = t0:32
                a2:32 -= r0:32
                movi @a1, TtfWork.pt_y
                a1 += s_work
                mem32[a1 + s_p * 4] = a2:32
                s_p:32 += 1
                a2:32 = mem32[stack + frame.num_pts]
            end

            // Emit contours
            r0:32 = 0
            mem32[stack + frame.c_idx] = r0:32
            t0:32 = mem32[stack + frame.num_c]
            while r0:32 <u t0:32 do
                // p_start = (c == 0) ? 0 : end_pts[c-1] + 1
                a4 = s_work
                a4 += TtfWork.end_pts
                if r0:32 == 0 then
                    s_cur:32 = 0
                else
                    a3:32 = r0:32
                    a3:32 -= 1
                    s_cur:32 = mem16[a4 + a3 * 2]
                    s_cur:32 += 1
                end
                s_p:32 = mem16[a4 + r0 * 2]
                if s_cur:32 <u s_p:32 then
                    t0:32 = mem32[stack + frame.num_pts]
                    if s_p:32 >=u t0:32 then
                        goto .done
                    end

                    t0:32 = 0
                    mem32[stack + frame.has_off] = t0:32

                    // Determine ON-curve start point (sx, sy) and iteration range [p_idx..p_end]
                    a4 = s_work
                    a4 += TtfWork.pt_flags
                    a3 = s_work
                    a3 += TtfWork.pt_x
                    movi @a5, TtfWork.pt_y
                    a5 += s_work

                    r0:32 = mem8[a4 + s_cur]
                    r0:32 &= GLYF_ON_CURVE
                    if r0:32 ~= 0 then
                        // First point is ON-curve
                        r0:32 = mem32[a3 + s_cur * 4]
                        mem32[stack + frame.sx] = r0:32
                        mem32[stack + frame.cx] = r0:32
                        r0:32 = mem32[a5 + s_cur * 4]
                        mem32[stack + frame.sy] = r0:32
                        mem32[stack + frame.cy] = r0:32
                        r0:32 = s_cur:32
                        r0:32 += 1
                        mem32[stack + frame.p_idx] = r0:32
                        mem32[stack + frame.p_end] = s_p:32
                    else
                        r0:32 = mem8[a4 + s_p]
                        r0:32 &= GLYF_ON_CURVE
                        if r0:32 ~= 0 then
                            // Last point is ON-curve: start at p_end, walk p_start..p_end-1
                            r0:32 = mem32[a3 + s_p * 4]
                            mem32[stack + frame.sx] = r0:32
                            mem32[stack + frame.cx] = r0:32
                            r0:32 = mem32[a5 + s_p * 4]
                            mem32[stack + frame.sy] = r0:32
                            mem32[stack + frame.cy] = r0:32
                            mem32[stack + frame.p_idx] = s_cur:32
                            r0:32 = s_p:32
                            r0:32 -= 1
                            mem32[stack + frame.p_end] = r0:32
                        else
                            // Both first and last are OFF-curve: start at midpoint(p_end, p_start)
                            r0:32 = mem32[a3 + s_cur * 4]
                            t0:32 = mem32[a3 + s_p * 4]
                            r0:32 += t0:32
                            r0:32 >>>= 1
                            mem32[stack + frame.sx] = r0:32
                            mem32[stack + frame.cx] = r0:32
                            r0:32 = mem32[a5 + s_cur * 4]
                            t0:32 = mem32[a5 + s_p * 4]
                            r0:32 += t0:32
                            r0:32 >>>= 1
                            mem32[stack + frame.sy] = r0:32
                            mem32[stack + frame.cy] = r0:32
                            mem32[stack + frame.p_idx] = s_cur:32
                            mem32[stack + frame.p_end] = s_p:32
                        end
                    end

                    s_cur:32 = mem32[stack + frame.p_idx]
                    t0:32 = mem32[stack + frame.p_end]
                    while s_cur:32 <=s t0:32 do
                        a3 = s_work
                        a3 += TtfWork.pt_x
                        s_data:32 = mem32[a3 + s_cur * 4]       // px
                        movi @a5, TtfWork.pt_y
                        a5 += s_work
                        s_size:32 = mem32[a5 + s_cur * 4]       // py
                        a4 = s_work
                        a4 += TtfWork.pt_flags
                        r0:32 = mem8[a4 + s_cur]
                        r0:32 &= GLYF_ON_CURVE
                        if r0:32 ~= 0 then
                            // Point is ON-curve
                            t0:32 = mem32[stack + frame.has_off]
                            if t0:32 ~= 0 then
                                t0:32 = 0
                                mem32[stack + frame.has_off] = t0:32
                                a5:32 = s_size:32
                                a5 <<= 32
                                r0:32 = s_data:32
                                a5 |= r0
                                a0 = s_work
                                a1:32 = mem32[stack + frame.cx]
                                a2:32 = mem32[stack + frame.cy]
                                a3:32 = mem32[stack + frame.off_x]
                                a4:32 = mem32[stack + frame.off_y]
                                invoke _ttf_add_quad
                            else
                                a0 = s_work
                                a1:32 = mem32[stack + frame.cx]
                                a2:32 = mem32[stack + frame.cy]
                                a3:32 = s_data:32
                                a4:32 = s_size:32
                                invoke _ttf_add_edge
                            end
                            mem32[stack + frame.cx] = s_data:32
                            mem32[stack + frame.cy] = s_size:32
                        else
                            // Point is OFF-curve
                            t0:32 = mem32[stack + frame.has_off]
                            if t0:32 ~= 0 then
                                // Consecutive OFF-curve -> implied midpoint
                                s_end:32 = mem32[stack + frame.off_x]
                                s_end:32 += s_data:32
                                s_end:32 >>>= 1                 // mx
                                s_p:32 = mem32[stack + frame.off_y]
                                s_p:32 += s_size:32
                                s_p:32 >>>= 1                   // my

                                a5:32 = s_p:32
                                a5 <<= 32
                                r0:32 = s_end:32
                                a5 |= r0
                                a0 = s_work
                                a1:32 = mem32[stack + frame.cx]
                                a2:32 = mem32[stack + frame.cy]
                                a3:32 = mem32[stack + frame.off_x]
                                a4:32 = mem32[stack + frame.off_y]
                                invoke _ttf_add_quad

                                mem32[stack + frame.cx] = s_end:32
                                mem32[stack + frame.cy] = s_p:32
                            end
                            t0:32 = 1
                            mem32[stack + frame.has_off] = t0:32
                            mem32[stack + frame.off_x] = s_data:32
                            mem32[stack + frame.off_y] = s_size:32
                        end

                        r0:32 = mem32[stack + frame.p_idx]
                        r0:32 += 1
                        mem32[stack + frame.p_idx] = r0:32
                        s_cur:32 = r0:32
                        t0:32 = mem32[stack + frame.p_end]
                    end

                    // Close contour
                    t0:32 = mem32[stack + frame.has_off]
                    if t0:32 ~= 0 then
                        a5:32 = mem32[stack + frame.sy]
                        a5 <<= 32
                        r0:32 = mem32[stack + frame.sx]
                        a5 |= r0
                        a0 = s_work
                        a1:32 = mem32[stack + frame.cx]
                        a2:32 = mem32[stack + frame.cy]
                        a3:32 = mem32[stack + frame.off_x]
                        a4:32 = mem32[stack + frame.off_y]
                        invoke _ttf_add_quad
                    else
                        a0 = s_work
                        a1:32 = mem32[stack + frame.cx]
                        a2:32 = mem32[stack + frame.cy]
                        a3:32 = mem32[stack + frame.sx]
                        a4:32 = mem32[stack + frame.sy]
                        invoke _ttf_add_edge
                    end
                end

                r0:32 = mem32[stack + frame.c_idx]
                r0:32 += 1
                mem32[stack + frame.c_idx] = r0:32
                t0:32 = mem32[stack + frame.num_c]
            end

        .done:
        end
        ret
    end

// ----------------------------------------------------------------------------
// _ttf_raster_glyph(arg0=TtfWork*, arg1=gid_u32, arg2=out_glyph_u8_162)
// Rasterizes a simple or composite glyph into 9x18 8-bit AA coverage bytes.
// ----------------------------------------------------------------------------
_ttf_raster_glyph:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let a4 @ abi.arg4, a5 @ abi.arg5, r0 @ abi.ret0, r1 @ abi.ret1
        let t0 @ abi.t0, t1 @ abi.t1
        let s_work @ abi.s0, s_cgid @ abi.s1, s_data @ abi.s2
        let s_size @ abi.s3, s_off @ abi.s4, s_len @ abi.s5

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, locals(out_ptr: u64, cur_off: u32, end_off: u32, cflags: u32, comp_cnt: u32), align 16
            s_work = a0
            s_data:32 = a1:32                       // gid
            mem64[stack + frame.out_ptr] = a2

            // Zero output glyph (162 bytes)
            a0 = a2
            a1:32 = abi.FONT_GLYPH_BYTES
            invoke linux.mem_zero

            // Look up glyph range
            a0 = s_work
            a1:32 = s_data:32
            invoke _ttf_glyph_range
            if r1:32 <u 10 then
                goto .done
            end
            s_off:32 = r0:32                        // glyph_off
            s_len:32 = r1:32                        // glyph_len

            // Zero winding buffer & pixel counters
            movi @a0, TtfWork.wind
            a0 += s_work
            a1:32 = TTF_WIND_BYTES
            invoke linux.mem_zero
            movi @a0, TtfWork.px_cnt
            a0 += s_work
            a1:32 = abi.FONT_GLYPH_BYTES * 2
            invoke linux.mem_zero

            // Read numberOfContours
            a0 = mem64[s_work + TtfWork.face + TtfFace.data]
            a1 = mem64[s_work + TtfWork.face + TtfFace.size]
            a2 = s_off
            invoke _ttf_be16
            r0:32 = sext16(r0)
            if r0:32 == 0 then
                goto .done
            end

            if r0:32 >s 0 then
                // Simple glyph
                a0 = s_work
                a1:32 = s_off:32
                a2:32 = s_len:32
                a3:32 = 0
                a4:32 = 0
                invoke _ttf_raster_simple
            else
                // Composite glyph
                r0:32 = s_off:32
                r0:32 += 10
                mem32[stack + frame.cur_off] = r0:32
                r0:32 = s_off:32
                r0:32 += s_len:32
                mem32[stack + frame.end_off] = r0:32
                r0:32 = 0
                mem32[stack + frame.comp_cnt] = r0:32
                s_data = mem64[s_work + TtfWork.face + TtfFace.data]
                s_size = mem64[s_work + TtfWork.face + TtfFace.size]

                t0:32 = mem32[stack + frame.comp_cnt]
                while t0:32 <u 16 do
                    s_off:32 = mem32[stack + frame.cur_off]
                    r0:32 = s_off:32
                    r0:32 += 4
                    t0:32 = mem32[stack + frame.end_off]
                    if r0:32 >u t0:32 then
                        break
                    end

                    a0 = s_data
                    a1 = s_size
                    a2 = s_off
                    invoke _ttf_be16
                    mem32[stack + frame.cflags] = r0:32

                    a0 = s_data
                    a1 = s_size
                    a2 = s_off
                    a2 += 2
                    invoke _ttf_be16
                    s_cgid:32 = r0:32               // comp_gid
                    s_off:32 += 4

                    // Read arg1 (a4=dx), arg2 (a5=dy)
                    a4:32 = 0
                    a5:32 = 0
                    t0:32 = mem32[stack + frame.cflags]
                    t0:32 &= COMP_ARG_WORDS
                    if t0:32 ~= 0 then
                        r0:32 = s_off:32
                        r0:32 += 4
                        t0:32 = mem32[stack + frame.end_off]
                        if r0:32 >u t0:32 then
                            break
                        end
                        a0 = s_data
                        a1 = s_size
                        a2 = s_off
                        invoke _ttf_be16
                        a4:32 = sext16(r0)
                        a0 = s_data
                        a1 = s_size
                        a2 = s_off
                        a2 += 2
                        invoke _ttf_be16
                        a5:32 = sext16(r0)
                        s_off:32 += 4
                    else
                        r0:32 = s_off:32
                        r0:32 += 2
                        t0:32 = mem32[stack + frame.end_off]
                        if r0:32 >u t0:32 then
                            break
                        end
                        a0 = s_data
                        a0 += s_off
                        a4 = smem8[a0]
                        a5 = smem8[a0 + 1]
                        s_off:32 += 2
                    end

                    t0:32 = mem32[stack + frame.cflags]
                    t0:32 &= COMP_ARGS_XY
                    if t0:32 == 0 then
                        a4:32 = 0
                        a5:32 = 0
                    end

                    r0:32 = mem32[stack + frame.cflags]
                    t0:32 = r0:32
                    t0:32 &= COMP_SCALE
                    if t0:32 ~= 0 then
                        s_off:32 += 2
                    else
                        t0:32 = r0:32
                        t0:32 &= COMP_XY_SCALE
                        if t0:32 ~= 0 then
                            s_off:32 += 4
                        else
                            t0:32 = r0:32
                            t0:32 &= COMP_2X2
                            if t0:32 ~= 0 then
                                s_off:32 += 8
                            end
                        end
                    end

                    mem32[stack + frame.cur_off] = s_off:32

                    // Rasterize simple component with (s_off=dx, s_len=dy)
                    s_off:32 = a4:32
                    s_len:32 = a5:32
                    a0 = s_work
                    a1:32 = s_cgid:32
                    invoke _ttf_glyph_range
                    if r1:32 >=u 10 then
                        t0:32 = r0:32
                        t1:32 = r1:32
                        a0 = s_work
                        a1:32 = t0:32
                        a2:32 = t1:32
                        a3:32 = s_off:32
                        a4:32 = s_len:32
                        invoke _ttf_raster_simple
                    end

                    r0:32 = mem32[stack + frame.comp_cnt]
                    r0:32 += 1
                    mem32[stack + frame.comp_cnt] = r0:32
                    t0:32 = mem32[stack + frame.cflags]
                    t0:32 &= COMP_MORE
                    if t0:32 == 0 then
                        break
                    end
                    t0:32 = r0:32
                end
            end

            // Prefix-sum each of 144 sub-rows (72 subpixels) into px_cnt[9*18]
            movi @a4, TtfWork.wind
            a4 += s_work
            movi @a5, TtfWork.px_cnt
            a5 += s_work
            t0:32 = 0                               // r = 0..143
            while t0:32 <u TTF_SUB_H do
                r0:32 = t0:32
                r0:32 >>= 3                         // py = r >> 3
                a1:32 = abi.GLYPH_W
                r0:32 *= a1:32                      // row_base = py * 9
                a2:32 = 0                           // winding = 0
                a3 = 0                              // sx = 0..71
                while a3:32 <u TTF_SUB_W do
                    t1 = smem8[a4 + a3]
                    a2:32 += t1:32
                    if a2:32 ~= 0 then
                        t1:32 = a3:32
                        t1:32 >>= 3                 // px = sx >> 3
                        t1:32 += r0:32
                        a1:32 = mem16[a5 + t1 * 2]
                        a1:32 += 1
                        mem16[a5 + t1 * 2] = a1:32
                    end
                    a3 += 1
                end
                a4 += TTF_WIND_STRIDE
                t0:32 += 1
            end

            // Pack coverage bytes (0..64 -> 0..255)
            a4 = mem64[stack + frame.out_ptr]
            a3 = 0
            while a3:32 <u abi.FONT_GLYPH_BYTES do
                r0:32 = mem16[a5 + a3 * 2]
                a1:32 = 255
                r0:32 *= a1:32
                r0:32 += 32
                r0:32 >>= 6                         // divide by 64 (8*8)
                if r0:32 >u 255 then
                    r0:32 = 255
                end
                mem8[a4 + a3] = r0:32
                a3 += 1
            end

        .done:
        end
        ret
    end

// ----------------------------------------------------------------------------
// ttf_rasterize_mem(arg0=ttf_bytes, arg1=ttf_size, arg2=out_atlas_15390) -> ret0=0 ok, -1 err
// ----------------------------------------------------------------------------
// ttf_rasterize_mem_work(arg0=ttf_bytes, arg1=ttf_size, arg2=out_atlas_15390, arg3=TtfWork*) -> ret0=0 ok, -1 err
// OS-independent (0 syscalls) TTF/TTC parser & 8x8 SSAA ASCII rasterizer using caller workspace.
// ----------------------------------------------------------------------------
ttf_rasterize_mem_work:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, r0 @ abi.ret0
        let t0 @ abi.t0
        let s_work @ abi.s0, s_data @ abi.s1, s_size @ abi.s2
        let s_out @ abi.s3, s_idx @ abi.s4

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, align 16
            s_data = a0
            s_size = a1
            s_out = a2
            s_work = a3

            if s_data == 0 then
                goto .ret_err
            end
            if s_out == 0 then
                goto .ret_err
            end
            if s_work == 0 then
                goto .ret_err
            end
            if s_size <u 64 then
                goto .ret_err
            end

            a0 = s_work
            a1 = s_data
            a2 = s_size
            invoke _ttf_parse_face
            if r0:32 <s 0 then
                goto .ret_err
            end

            // Sanity-check that ASCII letters exist ('A' maps to gid != 0)
            a0 = s_work
            a1:32 = 'A'
            invoke _ttf_cmap_lookup
            if r0:32 == 0 then
                goto .ret_err
            end

            // Rasterize all 95 printable ASCII glyphs 0x20..0x7E
            s_idx:32 = 0
            while s_idx:32 <u abi.FONT_ATLAS_GLYPHS do
                a0 = s_work
                a1:32 = s_idx:32
                a1:32 += 0x20
                invoke _ttf_cmap_lookup             // r0 = gid

                a2:32 = s_idx:32
                t0:32 = abi.FONT_GLYPH_BYTES
                a2:32 *= t0:32
                a2 += s_out
                a1:32 = r0:32
                a0 = s_work
                invoke _ttf_raster_glyph

                s_idx:32 += 1
            end

            r0:32 = 0
            goto .done

        .ret_err:
            r0 = -1
        .done:
        end
        ret
    end

// ----------------------------------------------------------------------------
// ttf_rasterize_mem(arg0=ttf_bytes, arg1=ttf_size, arg2=out_atlas_15390) -> ret0=0 ok, -1 err
// Parses an in-memory TTF/TTC buffer and rasterizes ASCII 0x20..0x7E into 9x18 atlas.
// ----------------------------------------------------------------------------
ttf_rasterize_mem:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, r0 @ abi.ret0
        let s_work @ abi.s0, s_data @ abi.s1, s_size @ abi.s2
        let s_out @ abi.s3, s_rc @ abi.s4

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, align 16
            s_data = a0
            s_size = a1
            s_out = a2

            if s_data == 0 then
                goto .ret_err
            end
            if s_out == 0 then
                goto .ret_err
            end
            if s_size <u 64 then
                goto .ret_err
            end

            // Allocate temporary TtfWork via mmap_anon
            movi @a0, TtfWork.SIZE
            invoke linux.sys_mmap_anon
            if r0 <s 0 then
                goto .ret_err
            end
            s_work = r0

            a0 = s_data
            a1 = s_size
            a2 = s_out
            a3 = s_work
            invoke ttf_rasterize_mem_work
            s_rc = r0

            a0 = s_work
            movi @a1, TtfWork.SIZE
            invoke linux.sys_munmap
            r0 = s_rc
            goto .done

        .ret_err:
            r0 = -1
        .done:
        end
        ret
    end

// ----------------------------------------------------------------------------
// ttf_load_file(arg0=path_cstr, arg1=out_atlas_15390) -> ret0=0 ok, -1 err
// Opens a .ttf/.ttc file, mmaps read-only, rasterizes ASCII atlas, cleans up.
// ----------------------------------------------------------------------------
ttf_load_file:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let a4 @ abi.arg4, a5 @ abi.arg5, r0 @ abi.ret0, t0 @ abi.t0
        let s_fd @ abi.s0, s_out @ abi.s1, s_sz @ abi.s2, s_map @ abi.s3

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, align 16
            s_out = a1
            if a0 == 0 then
                goto .ret_err
            end
            if s_out == 0 then
                goto .ret_err
            end

            // openat(AT_FDCWD, path, O_RDONLY | O_CLOEXEC, 0)
            a1 = a0
            a0:32 = abi.AT_FDCWD
            movi @a2, abi.O_RDONLY | abi.O_CLOEXEC
            a3:32 = 0
            invoke linux.sys_openat
            if r0 <s 0 then
                goto .ret_err
            end
            s_fd:32 = r0:32

            // lseek(fd, 0, SEEK_END) -> file size
            a0:32 = s_fd:32
            a1 = 0
            a2:32 = abi.SEEK_END
            invoke linux.sys_lseek
            if r0 <s 64 then
                goto .fail_close
            end
            movi @t0, TTF_MAX_FILE_SZ
            if r0 >s t0 then
                goto .fail_close
            end
            s_sz = r0

            // mmap(0, file_size, PROT_READ, MAP_PRIVATE, fd, 0)
            a0 = 0
            a1 = s_sz
            a2:32 = abi.PROT_READ
            a3:32 = abi.MAP_PRIVATE
            a4:32 = s_fd:32
            a5 = 0
            invoke linux.sys_mmap
            if r0 <s 0 then
                goto .fail_close
            end
            s_map = r0

            // Close fd immediately (mapping keeps file alive)
            a0:32 = s_fd:32
            invoke linux.sys_close

            // Parse & rasterize
            a0 = s_map
            a1 = s_sz
            a2 = s_out
            invoke ttf_rasterize_mem
            s_out:32 = r0:32                        // save rc

            a0 = s_map
            a1 = s_sz
            invoke linux.sys_munmap
            r0 = sext32(s_out)
            goto .done

        .fail_close:
            a0:32 = s_fd:32
            invoke linux.sys_close
        .ret_err:
            r0 = -1
        .done:
        end
        ret
    end

// ----------------------------------------------------------------------------
// ttf_load_font_pair(arg0=reg_path_cstr, arg1=bold_path_or_null, arg2=abi.FontAtlas*) -> ret0=0 ok, -1 err
// Loads Regular TTF into atlas.regular; loads Bold TTF into atlas.bold if
// bold_path is provided and distinct (and succeeds), otherwise synthesizes crisp Bold.
// Sets atlas.loaded = 1 on success.
// ----------------------------------------------------------------------------
ttf_load_font_pair:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2
        let r0 @ abi.ret0, t0 @ abi.t0
        let s_atlas @ abi.s0, s_reg @ abi.s1, s_bold @ abi.s2

        frame save abi.lr, abi.s0, abi.s1, abi.s2, align 16
            s_reg = a0
            s_bold = a1
            s_atlas = a2

            if s_reg == 0 then
                goto .ret_err
            end
            if s_atlas == 0 then
                goto .ret_err
            end

            movi @t0, abi.FontAtlas.loaded
            a0:32 = 0
            mem32[s_atlas + t0] = a0:32

            a0 = s_reg
            a1 = s_atlas
            invoke ttf_load_file
            if r0:32 <s 0 then
                goto .ret_err
            end

            // Try loading dedicated Bold face if bold_path != 0 and != reg_path
            if s_bold ~= 0 then
                t0:32 = mem8[s_bold]
                if t0:32 ~= 0 then
                    a0 = s_reg
                    a1 = s_bold
                    invoke linux.cstr_eq
                    if r0:32 == 0 then
                        a0 = s_bold
                        movi @a1, abi.FontAtlas.bold
                        a1 += s_atlas
                        invoke ttf_load_file
                        if r0:32 == 0 then
                            goto .mark_loaded
                        end
                    end
                end
            end

            a0 = s_atlas
            invoke font.font_synthesize_bold

        .mark_loaded:
            movi @t0, abi.FontAtlas.loaded
            a0:32 = 1
            mem32[s_atlas + t0] = a0:32
            r0:32 = 0
            goto .done

        .ret_err:
            r0 = -1
        .done:
        end
        ret
    end

end
