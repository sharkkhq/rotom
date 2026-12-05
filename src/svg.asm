// src/svg.asm — Layer 2: Freestanding Native Runtime SVG Path Parser & 8x8 SSAA Vector Rasterizer
// Parses real <svg viewBox="..."><path d="..."/></svg> XML at runtime in pure integer Q16.16 math.
// Supports M/m, L/l, H/h, V/v, C/c, S/s, Q/q, T/t, A/a (W3C F.6.5 elliptical arcs), Z/z.
// Zero syscalls, zero heap, zero FPU/SIMD, dual-arch portable (sysv_x64 + aapcs64) with proven contracts.

if_arch x86
    bits 64
end

import "std/gfx/blit.asm" as blit
import "abi.asm" as abi

// ============================================================================
// Constants & Structs
// ============================================================================

SVG_MAX_EDGES = 384
SVG_MAX_DIM   = 48
SVG_MAX_CROSS = 64

// Built-in Phosphor SVG icon IDs (rendered natively from embedded SVG XML at any DPI!)
SVG_ICON_CLOSE       = 0    // x.svg
SVG_ICON_PLUS        = 1    // plus.svg
SVG_ICON_SLIDERS     = 2    // sliders-horizontal.svg
SVG_ICON_TERMINAL    = 3    // terminal.svg
SVG_ICON_SPLIT_V     = 4    // columns.svg
SVG_ICON_SPLIT_H     = 5    // rows.svg
SVG_ICON_ZOOM        = 6    // corners-out.svg
SVG_ICON_UNZOOM      = 7    // corners-in.svg
SVG_ICON_WIN_MIN     = 8    // minus.svg
SVG_ICON_WIN_MAX     = 9    // square.svg
SVG_ICON_WIN_RESTORE = 10   // copy-simple.svg
SVG_ICON_TL_CLOSE    = 11   // x-bold.svg
SVG_ICON_TL_MIN      = 12   // minus-bold.svg
SVG_ICON_TL_MAX      = 13   // plus-bold.svg
SVG_ICON_PALETTE     = 14   // palette.svg
SVG_ICON_COMMAND     = 15   // command.svg
SVG_ICON_COUNT       = 16

// Directed vector edge in Q12.4 subpixel units (1 pixel = 8 subpixels = 128 units)
struct SvgEdge
    x0: i16
    y0: i16
    x1: i16
    y1: i16
end
assert SvgEdge.SIZE == 8

// Caller/stack work area for edge collection & viewBox mapping (~3.1 KiB, fits AArch64 single-imm frame!)
struct SvgWork
    edges:      SvgEdge[SVG_MAX_EDGES]  // +0..3071
    edge_cnt:   u32                     // +3072
    w:          u32                     // +3076
    h:          u32                     // +3080
    _pad0:      u32                     // +3084
    vb_x_q16:   i64                     // +3088
    vb_y_q16:   i64                     // +3096
    vb_w_q16:   i64                     // +3104
    vb_h_q16:   i64                     // +3112
end
assert SvgWork.SIZE == 3120

// Arc parameters packed for _svg_add_arc (avoids >6 register args)
struct SvgArcArgs
    x1:    i64                          // +0  Q16.16
    y1:    i64                          // +8
    rx:    i64                          // +16
    ry:    i64                          // +24
    rot:   i64                          // +32 degrees Q16.16
    x2:    i64                          // +40
    y2:    i64                          // +48
    large: u32                          // +56 0 or 1
    sweep: u32                          // +60 0 or 1
end
assert SvgArcArgs.SIZE == 64

// ============================================================================
// Machine-Checkable Contracts
// ============================================================================

contract _svg_sdiv64
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.arg2, flags
    stack_max 0
    stack_net 0
end

contract _svg_isqrt64
    inputs    abi.arg0
    outputs   abi.ret0
    clobbers  abi.arg1, abi.arg2, abi.t0, abi.t1, flags
    stack_max 0
    stack_net 0
end

contract _svg_sin_q16
    inputs    abi.arg0
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.t0, abi.t1, flags
    stack_max 0
    stack_net 0
end

contract _svg_atan2_brad
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 64
    stack_net 0
end

contract _svg_parse_num
    inputs    abi.arg0
    outputs   abi.ret0, abi.ret1
    clobbers  abi.arg0, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 64
    stack_net 0
end

contract _svg_parse_flag
    inputs    abi.arg0
    outputs   abi.ret0, abi.ret1
    clobbers  abi.arg0, abi.t0, flags
    stack_max 0
    stack_net 0
end

contract _svg_add_edge
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4
    outputs   none
    clobbers  abi.ret0, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.t0, abi.t1, flags
    stack_max 96
    stack_net 0
end

contract _svg_add_quad
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5
    outputs   none
    clobbers  abi.ret0, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 256
    stack_net 0
end

contract _svg_add_cubic
    inputs    abi.arg0, abi.arg1
    outputs   none
    clobbers  abi.ret0, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 256
    stack_net 0
end

contract _svg_add_arc
    inputs    abi.arg0, abi.arg1
    outputs   none
    clobbers  abi.ret0, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 384
    stack_net 0
end

contract _svg_parse_path_d
    inputs    abi.arg0, abi.arg1
    outputs   none
    clobbers  abi.ret0, abi.ret1, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 640
    stack_net 0
end

contract _svg_rasterize
    inputs    abi.arg0, abi.arg1
    outputs   none
    clobbers  abi.ret0, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 640
    stack_net 0
end

contract svg_icon_xml
    inputs    abi.arg0
    outputs   abi.ret0, abi.ret1
    clobbers  abi.arg3, flags
    stack_max 0
    stack_net 0
end

contract svg_render_mask
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3
    outputs   abi.ret0
    clobbers  abi.ret1, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 5120
    stack_net 0
end

contract svg_blit_raw
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5
    outputs   none
    clobbers  abi.ret0, abi.ret1, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 7680
    stack_net 0
end

contract svg_blit_icon
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5
    outputs   none
    clobbers  abi.ret0, abi.ret1, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 7936
    stack_net 0
end

// ============================================================================
// Implementation
// ============================================================================

region text, align=16

// _svg_sdiv64(arg0=num_i64, arg1=den_i64) -> ret0=num/den (0 if den==0)
_svg_sdiv64:
    do
        let num @ abi.arg0, den @ abi.arg1, res @ abi.ret0
        if den == 0 then
            res = 0
            ret
        end
        res := num
        if_arch x86
            cqo
            idiv @den
        elseif_arch aarch64
            sdiv @res, @res, @den
        end
        ret
    end

// _svg_isqrt64(arg0=val_u64) -> ret0=floor(sqrt(val))
_svg_isqrt64:
    do
        let val @ abi.arg0, bit @ abi.arg1, rem @ abi.arg2
        let t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0

        rem = val
        res = 0
        bit = 1
        bit <<= 62
        while bit >u rem do
            bit >>= 2
        end
        while bit ~= 0 do
            t0 = res
            t0 += bit
            if rem >=u t0 then
                rem -= t0
                res >>= 1
                res += bit
            else
                res >>= 1
            end
            bit >>= 2
        end
        ret
    end

// _svg_sin_q16(arg0=angle_brad_i64) -> ret0=sin(angle)*65536 (4096 brad = 2*pi)
_svg_sin_q16:
    do
        let ang @ abi.arg0, quad @ abi.arg1, idx @ abi.arg2, tbl @ abi.arg3
        let t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0

        t0 = ang
        t0 &= 4095
        quad = t0
        quad >>= 10                         // 0, 1, 2, 3
        t0 &= 1023                          // 0..1023 within quadrant
        t1 = quad
        t1 &= 1
        if t1 ~= 0 then
            t1 = 1024
            t1 -= t0
            t0 = t1                         // mirror odd quadrants: 1..1024
        end

        // Table index = t0 >> 4 (0..64), fractional weight = t0 & 15 (0..15)
        idx = t0
        idx >>= 4
        t0 &= 15

        addr.near @tbl, svg_sin_tbl
        res:32 = mem32[tbl + idx * 4]
        if t0 ~= 0 then
            idx += 1
            t1:32 = mem32[tbl + idx * 4]
            t1 -= res
            t1 *= t0
            t1 >>>= 4
            res += t1
        end

        if quad >=u 2 then
            res = -res
        end
        ret
    end

// _svg_atan2_brad(arg0=dy_q16, arg1=dx_q16) -> ret0=angle in [0..4095] (4096 = 2*pi)
_svg_atan2_brad:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0
        let abs_y @ abi.s0, abs_x @ abi.s1, neg_y @ abi.s2, neg_x @ abi.s3, swapped @ abi.s4

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, align 16
            abs_y = a0
            abs_x = a1
            neg_y = 0
            neg_x = 0
            swapped = 0
            if abs_y <s 0 then
                neg_y = 1
                abs_y = -abs_y
            end
            if abs_x <s 0 then
                neg_x = 1
                abs_x = -abs_x
            end
            if abs_x == 0 then
                if abs_y == 0 then
                    res = 0
                    goto .done
                end
                res = 1024
                if neg_y ~= 0 then
                    res = 3072
                end
                goto .done
            end
            if abs_y >s abs_x then
                t0 = abs_x
                abs_x = abs_y
                abs_y = t0
                swapped = 1
            end

            // ratio = (abs_y << 10) / abs_x in [0..1024] (64 table steps * 16 substeps)
            a0 = abs_y
            a0 <<= 10
            a1 = abs_x
            invoke _svg_sdiv64
            if res >s 1024 then
                res = 1024
            end
            t0 = res
            t0 >>= 4                        // idx 0..64
            t1 = res
            t1 &= 15                        // frac 0..15
            addr.near @a2, svg_atan_tbl
            res:32 = mem16[a2 + t0 * 2]
            if t1 ~= 0 then
                t0 += 1
                a3:32 = mem16[a2 + t0 * 2]
                a3 -= res
                a3 *= t1
                a3 >>>= 4
                res += a3
            end

            if swapped ~= 0 then
                t0 = 1024
                t0 -= res
                res = t0
            end
            if neg_x ~= 0 then
                t0 = 2048
                t0 -= res
                res = t0
            end
            if neg_y ~= 0 then
                movi @t0, 4096
                t0 -= res
                res = t0
            end
            res &= 4095
        .done:
        end
        ret
    end

// _svg_parse_num(arg0=cstr_ptr) -> ret0=val_q16 (i64), ret1=next_ptr
// Skips leading whitespace/commas and parses signed decimal number (e.g. -11.32, .5, 256).
_svg_parse_num:
    do
        let a0 @ abi.arg0, a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
        let t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0, res1 @ abi.ret1
        let p @ abi.s0, neg @ abi.s1, ipart @ abi.s2, fpart @ abi.s3, fdiv @ abi.s4

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, align 16
            p = a0
            // Skip whitespace & commas
        .skip:
            t0:32 = mem8[p]
            if t0:32 == ' ' then
                p += 1
                goto .skip
            elseif t0:32 == ',' then
                p += 1
                goto .skip
            elseif t0:32 == 9 then
                p += 1
                goto .skip
            elseif t0:32 == 10 then
                p += 1
                goto .skip
            elseif t0:32 == 13 then
                p += 1
                goto .skip
            end

            neg = 0
            if t0:32 == '-' then
                neg = 1
                p += 1
            elseif t0:32 == '+' then
                p += 1
            end

            ipart = 0
        .int_lp:
            t0:32 = mem8[p]
            if t0:32 >=u '0' then
                if t0:32 <=u '9' then
                    t1 = 10
                    ipart *= t1
                    t0:32 -= '0'
                    ipart += t0
                    p += 1
                    goto .int_lp
                end
            end

            fpart = 0
            fdiv = 1
            t0:32 = mem8[p]
            if t0:32 == '.' then
                p += 1
            .frac_lp:
                t0:32 = mem8[p]
                if t0:32 >=u '0' then
                    if t0:32 <=u '9' then
                        movi @t1, 10000
                        if fdiv <u t1 then
                            a3 = 10
                            fpart *= a3
                            fdiv *= a3
                            t0:32 -= '0'
                            fpart += t0
                        end
                        p += 1
                        goto .frac_lp
                    end
                end
            end

            // val_q16 = (ipart << 16) + (fpart << 16) / fdiv
            ipart <<= 16
            if fdiv >u 1 then
                a0 = fpart
                a0 <<= 16
                a3 = fdiv
                a4 = a3
                a4 >>= 1
                a0 += a4
                a5 = p                      // preserve p across div
                res := a0
                if_arch x86
                    xor edx, edx
                    div @a3
                elseif_arch aarch64
                    udiv @res, @res, @a3
                end
                ipart += res
                p = a5
            end
            if neg ~= 0 then
                ipart = -ipart
            end
            res = ipart
            res1 = p
        end
        ret
    end

// _svg_parse_flag(arg0=cstr_ptr) -> ret0=0_or_1, ret1=next_ptr
// Parses compact SVG arc flag ('0' or '1', skipping whitespace/commas).
_svg_parse_flag:
    do
        let p @ abi.arg0, t0 @ abi.t0, res @ abi.ret0, res1 @ abi.ret1
        .skip:
            t0:32 = mem8[p]
            if t0:32 == ' ' then
                p += 1
                goto .skip
            elseif t0:32 == ',' then
                p += 1
                goto .skip
            elseif t0:32 == 9 then
                p += 1
                goto .skip
            end
            t0:32 = mem8[p]
            if t0:32 == '1' then
                p += 1
                res1 = p
                res = 1
                ret
            elseif t0:32 == '0' then
                p += 1
                res1 = p
                res = 0
                ret
            end
            res1 = p
            res = 0
            ret
    end

// _svg_add_edge(arg0=SvgWork*, arg1=x0_q16, arg2=y0_q16, arg3=x1_q16, arg4=y1_q16)
// Maps viewBox Q16.16 coordinates -> Q12.4 subpixel units and appends non-horizontal edge.
_svg_add_edge:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4
        let t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0
        let wk @ abi.s0, ix0 @ abi.s1, iy0 @ abi.s2, ix1 @ abi.s3, iy1 @ abi.s4

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, align 16
            wk = a0
            t0:32 = mem32[wk + SvgWork.edge_cnt]
            if t0:32 >=u SVG_MAX_EDGES then
                goto .done
            end
            ix0 = a1
            iy0 = a2
            ix1 = a3
            iy1 = a4

            // sx0 = ((x0 - vb_x) * (w * 128)) / vb_w
            a0 = ix0
            t0 = mem64[wk + SvgWork.vb_x_q16]
            a0 -= t0
            t1:32 = mem32[wk + SvgWork.w]
            t1 <<= 7
            a0 *= t1
            a1 = mem64[wk + SvgWork.vb_w_q16]
            invoke _svg_sdiv64
            ix0 = res

            // sy0 = ((y0 - vb_y) * (h * 128)) / vb_h
            a0 = iy0
            t0 = mem64[wk + SvgWork.vb_y_q16]
            a0 -= t0
            t1:32 = mem32[wk + SvgWork.h]
            t1 <<= 7
            a0 *= t1
            a1 = mem64[wk + SvgWork.vb_h_q16]
            invoke _svg_sdiv64
            iy0 = res

            // sx1
            a0 = ix1
            t0 = mem64[wk + SvgWork.vb_x_q16]
            a0 -= t0
            t1:32 = mem32[wk + SvgWork.w]
            t1 <<= 7
            a0 *= t1
            a1 = mem64[wk + SvgWork.vb_w_q16]
            invoke _svg_sdiv64
            ix1 = res

            // sy1
            a0 = iy1
            t0 = mem64[wk + SvgWork.vb_y_q16]
            a0 -= t0
            t1:32 = mem32[wk + SvgWork.h]
            t1 <<= 7
            a0 *= t1
            a1 = mem64[wk + SvgWork.vb_h_q16]
            invoke _svg_sdiv64
            iy1 = res

            if iy0 == iy1 then
                goto .done
            end

            // Clamp to safe i16 range [-16384..16384]
            movi @t0, 16384
            movi @t1, -16384
            if ix0 >s t0 then
                ix0 = t0
            elseif ix0 <s t1 then
                ix0 = t1
            end
            if iy0 >s t0 then
                iy0 = t0
            elseif iy0 <s t1 then
                iy0 = t1
            end
            if ix1 >s t0 then
                ix1 = t0
            elseif ix1 <s t1 then
                ix1 = t1
            end
            if iy1 >s t0 then
                iy1 = t0
            elseif iy1 <s t1 then
                iy1 = t1
            end

            t0:32 = mem32[wk + SvgWork.edge_cnt]
            t1 = t0
            t1 <<= 3
            t1 += wk
            mem16[t1 + SvgEdge.x0] = ix0:32
            mem16[t1 + SvgEdge.y0] = iy0:32
            mem16[t1 + SvgEdge.x1] = ix1:32
            mem16[t1 + SvgEdge.y1] = iy1:32
            t0:32 += 1
            mem32[wk + SvgWork.edge_cnt] = t0:32
        .done:
        end
        ret
    end

// _svg_add_quad(arg0=SvgWork*, arg1=x0, arg2=y0, arg3=cx, arg4=cy, arg5=x2_y2_ptr)
// Subdivides quadratic Bezier into 8 exact integer Bernstein segments.
_svg_add_quad:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
        let t0 @ abi.t0, t1 @ abi.t1
        let wk @ abi.s0, px @ abi.s1, py @ abi.s2, step @ abi.s3

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, locals(x0: i64, y0: i64, cx: i64, cy: i64, x2: i64, y2: i64, nx: i64, ny: i64), align 16
            wk = a0
            mem64[stack + frame.x0] = a1
            mem64[stack + frame.y0] = a2
            mem64[stack + frame.cx] = a3
            mem64[stack + frame.cy] = a4
            t0 = mem64[a5 + 0]
            t1 = mem64[a5 + 8]
            mem64[stack + frame.x2] = t0
            mem64[stack + frame.y2] = t1
            px = a1
            py = a2

            step = 1
            while step <=u 8 do
                if step == 8 then
                    t0 = mem64[stack + frame.x2]
                    t1 = mem64[stack + frame.y2]
                    mem64[stack + frame.nx] = t0
                    mem64[stack + frame.ny] = t1
                else
                    // mt = 8 - step; w0 = mt*mt, w1 = 2*mt*step, w2 = step*step (sum = 64)
                    a1 = 8
                    a1 -= step
                    a2 = a1
                    a2 *= a1                    // w0
                    a3 = a1
                    a3 *= step
                    a3 <<= 1                    // w1
                    a4 = step
                    a4 *= step                  // w2

                    t0 = mem64[stack + frame.x0]
                    t0 *= a2
                    t1 = mem64[stack + frame.cx]
                    t1 *= a3
                    t0 += t1
                    t1 = mem64[stack + frame.x2]
                    t1 *= a4
                    t0 += t1
                    t0 >>>= 6
                    mem64[stack + frame.nx] = t0

                    t0 = mem64[stack + frame.y0]
                    t0 *= a2
                    t1 = mem64[stack + frame.cy]
                    t1 *= a3
                    t0 += t1
                    t1 = mem64[stack + frame.y2]
                    t1 *= a4
                    t0 += t1
                    t0 >>>= 6
                    mem64[stack + frame.ny] = t0
                end

                a0 = wk
                a1 = px
                a2 = py
                a3 = mem64[stack + frame.nx]
                a4 = mem64[stack + frame.ny]
                invoke _svg_add_edge
                px = mem64[stack + frame.nx]
                py = mem64[stack + frame.ny]
                step += 1
            end
        end
        ret
    end

// _svg_add_cubic(arg0=SvgWork*, arg1=pts_8_i64_ptr [x0,y0,x1,y1,x2,y2,x3,y3])
// Subdivides cubic Bezier into 8 exact integer Bernstein segments (sum of weights = 512).
_svg_add_cubic:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
        let t0 @ abi.t0, t1 @ abi.t1
        let wk @ abi.s0, pts @ abi.s1, px @ abi.s2, py @ abi.s3, step @ abi.s4

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, locals(nx: i64, ny: i64), align 16
            wk = a0
            pts = a1
            px = mem64[pts + 0]
            py = mem64[pts + 8]

            step = 1
            while step <=u 8 do
                if step == 8 then
                    t0 = mem64[pts + 48]
                    t1 = mem64[pts + 56]
                    mem64[stack + frame.nx] = t0
                    mem64[stack + frame.ny] = t1
                else
                    // mt = 8 - step
                    a1 = 8
                    a1 -= step
                    // w0 = mt^3, w1 = 3*mt^2*t, w2 = 3*mt*t^2, w3 = t^3
                    a2 = a1
                    a2 *= a1
                    a2 *= a1                    // w0
                    a3 = a1
                    a3 *= a1
                    a3 *= step
                    t0 = 3
                    a3 *= t0                    // w1
                    a4 = a1
                    a4 *= step
                    a4 *= step
                    a4 *= t0                    // w2
                    a5 = step
                    a5 *= step
                    a5 *= step                  // w3

                    t0 = mem64[pts + 0]
                    t0 *= a2
                    t1 = mem64[pts + 16]
                    t1 *= a3
                    t0 += t1
                    t1 = mem64[pts + 32]
                    t1 *= a4
                    t0 += t1
                    t1 = mem64[pts + 48]
                    t1 *= a5
                    t0 += t1
                    t0 >>>= 9
                    mem64[stack + frame.nx] = t0

                    t0 = mem64[pts + 8]
                    t0 *= a2
                    t1 = mem64[pts + 24]
                    t1 *= a3
                    t0 += t1
                    t1 = mem64[pts + 40]
                    t1 *= a4
                    t0 += t1
                    t1 = mem64[pts + 56]
                    t1 *= a5
                    t0 += t1
                    t0 >>>= 9
                    mem64[stack + frame.ny] = t0
                end

                a0 = wk
                a1 = px
                a2 = py
                a3 = mem64[stack + frame.nx]
                a4 = mem64[stack + frame.ny]
                invoke _svg_add_edge
                px = mem64[stack + frame.nx]
                py = mem64[stack + frame.ny]
                step += 1
            end
        end
        ret
    end

// _svg_add_arc(arg0=SvgWork*, arg1=SvgArcArgs*)
// W3C SVG F.6.5 endpoint-to-center elliptical arc conversion in pure Q16.16 integer math!
_svg_add_arc:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4
        let t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0
        let wk @ abi.s0, arc @ abi.s1, rx @ abi.s2, ry @ abi.s3, step @ abi.s4, steps @ abi.s5

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, locals(sin_p: i64, cos_p: i64, x1p: i64, y1p: i64, ux: i64, uy: i64, cxp: i64, cyp: i64, cx: i64, cy: i64, th1: i64, dth: i64, px: i64, py: i64, nx: i64, ny: i64), align 16
            wk = a0
            arc = a1

            // Degenerate zero-length arc -> skip
            t0 = mem64[arc + SvgArcArgs.x1]
            t1 = mem64[arc + SvgArcArgs.x2]
            if t0 == t1 then
                t0 = mem64[arc + SvgArcArgs.y1]
                t1 = mem64[arc + SvgArcArgs.y2]
                if t0 == t1 then
                    goto .done
                end
            end

            rx = mem64[arc + SvgArcArgs.rx]
            ry = mem64[arc + SvgArcArgs.ry]
            if rx <s 0 then
                rx = -rx
            end
            if ry <s 0 then
                ry = -ry
            end
            if rx <s 64 then
                goto .straight
            end
            if ry <s 64 then
                goto .straight
            end

            // phi_brad = (rot_q16 * 4096) / (360 << 16)
            t0 = mem64[arc + SvgArcArgs.rot]
            if t0 == 0 then
                t0 = 0
                mem64[stack + frame.sin_p] = t0
                movi @t0, 65536
                mem64[stack + frame.cos_p] = t0
            else
                a0 = t0
                a0 <<= 12
                movi @a1, 360 << 16
                invoke _svg_sdiv64
                step = res                  // phi_brad
                a0 = step
                invoke _svg_sin_q16
                mem64[stack + frame.sin_p] = res
                a0 = step
                a0 += 1024
                invoke _svg_sin_q16
                mem64[stack + frame.cos_p] = res
            end

            // dx2 = (x1 - x2) / 2, dy2 = (y1 - y2) / 2
            a3 = mem64[arc + SvgArcArgs.x1]
            t0 = mem64[arc + SvgArcArgs.x2]
            a3 -= t0
            a3 >>>= 1
            a4 = mem64[arc + SvgArcArgs.y1]
            t0 = mem64[arc + SvgArcArgs.y2]
            a4 -= t0
            a4 >>>= 1

            // x1p = (cos_p*dx2 + sin_p*dy2) >> 16, y1p = (-sin_p*dx2 + cos_p*dy2) >> 16
            t0 = mem64[stack + frame.cos_p]
            t0 *= a3
            t1 = mem64[stack + frame.sin_p]
            t1 *= a4
            t0 += t1
            t0 >>>= 16
            mem64[stack + frame.x1p] = t0

            t0 = mem64[stack + frame.cos_p]
            t0 *= a4
            t1 = mem64[stack + frame.sin_p]
            t1 *= a3
            t0 -= t1
            t0 >>>= 16
            mem64[stack + frame.y1p] = t0

            // ux = (x1p << 16) / rx, uy = (y1p << 16) / ry
            a0 = mem64[stack + frame.x1p]
            a0 <<= 16
            a1 = rx
            invoke _svg_sdiv64
            mem64[stack + frame.ux] = res

            a0 = mem64[stack + frame.y1p]
            a0 <<= 16
            a1 = ry
            invoke _svg_sdiv64
            mem64[stack + frame.uy] = res

            // lam = (ux*ux + uy*uy) >> 16
            t0 = mem64[stack + frame.ux]
            t0 *= t0
            t1 = mem64[stack + frame.uy]
            t1 *= t1
            t0 += t1
            t0 >>= 16                       // lam_q16
            if t0 == 0 then
                goto .straight
            end

            // Scale radii up if lam > 1.0 (65536)
            movi @t1, 65536
            if t0 >s t1 then
                a0 = t0
                a0 <<= 16
                invoke _svg_isqrt64         // s_q16
                rx *= res
                rx >>= 16
                ry *= res
                ry >>= 16
                if rx <s 64 then
                    rx = 64
                end
                if ry <s 64 then
                    ry = 64
                end
                a0 = mem64[stack + frame.x1p]
                a0 <<= 16
                a1 = rx
                invoke _svg_sdiv64
                mem64[stack + frame.ux] = res

                a0 = mem64[stack + frame.y1p]
                a0 <<= 16
                a1 = ry
                invoke _svg_sdiv64
                mem64[stack + frame.uy] = res

                t0 = 0                      // coef_q16 = 0
                goto .got_coef
            end

            // coef_q16 = sqrt(((65536 - lam) << 16) / lam << 16)
            a0 = t1
            a0 -= t0
            a0 <<= 16
            a1 = t0
            invoke _svg_sdiv64
            a0 := res
            a0 <<= 16
            invoke _svg_isqrt64
            t0 = res
            a3:32 = mem32[arc + SvgArcArgs.large]
            a4:32 = mem32[arc + SvgArcArgs.sweep]
            if a3:32 == a4:32 then
                t0 = -t0
            end

        .got_coef:
            // cxp = ((coef * rx) >> 16) * uy >> 16, cyp = -(((coef * ry) >> 16) * ux >> 16)
            t1 = t0
            t1 *= rx
            t1 >>>= 16
            a3 = mem64[stack + frame.uy]
            t1 *= a3
            t1 >>>= 16
            mem64[stack + frame.cxp] = t1

            t1 = t0
            t1 *= ry
            t1 >>>= 16
            a3 = mem64[stack + frame.ux]
            t1 *= a3
            t1 >>>= 16
            t1 = -t1
            mem64[stack + frame.cyp] = t1

            // cx = ((cos_p*cxp - sin_p*cyp) >> 16) + (x1 + x2) / 2
            a3 = mem64[stack + frame.cxp]
            a4 = mem64[stack + frame.cyp]
            t0 = mem64[stack + frame.cos_p]
            t0 *= a3
            t1 = mem64[stack + frame.sin_p]
            t1 *= a4
            t0 -= t1
            t0 >>>= 16
            t1 = mem64[arc + SvgArcArgs.x1]
            a2 = mem64[arc + SvgArcArgs.x2]
            t1 += a2
            t1 >>>= 1
            t0 += t1
            mem64[stack + frame.cx] = t0

            t0 = mem64[stack + frame.sin_p]
            t0 *= a3
            t1 = mem64[stack + frame.cos_p]
            t1 *= a4
            t0 += t1
            t0 >>>= 16
            t1 = mem64[arc + SvgArcArgs.y1]
            a2 = mem64[arc + SvgArcArgs.y2]
            t1 += a2
            t1 >>>= 1
            t0 += t1
            mem64[stack + frame.cy] = t0

            // theta1 = atan2((y1p - cyp)/ry, (x1p - cxp)/rx)
            a0 = mem64[stack + frame.x1p]
            t0 = mem64[stack + frame.cxp]
            a0 -= t0
            a0 <<= 16
            a1 = rx
            invoke _svg_sdiv64
            step = res                      // v1x
            a0 = mem64[stack + frame.y1p]
            t0 = mem64[stack + frame.cyp]
            a0 -= t0
            a0 <<= 16
            a1 = ry
            invoke _svg_sdiv64
            a0 := res                        // v1y
            a1 = step                       // v1x
            invoke _svg_atan2_brad
            mem64[stack + frame.th1] = res

            // theta2 = atan2((-y1p - cyp)/ry, (-x1p - cxp)/rx)
            a0 = mem64[stack + frame.x1p]
            a0 = -a0
            t0 = mem64[stack + frame.cxp]
            a0 -= t0
            a0 <<= 16
            a1 = rx
            invoke _svg_sdiv64
            step = res                      // v2x
            a0 = mem64[stack + frame.y1p]
            a0 = -a0
            t0 = mem64[stack + frame.cyp]
            a0 -= t0
            a0 <<= 16
            a1 = ry
            invoke _svg_sdiv64
            a0 := res                        // v2y
            a1 = step                       // v2x
            invoke _svg_atan2_brad

            t0 = res
            t1 = mem64[stack + frame.th1]
            t0 -= t1                        // dth = th2 - th1
            movi @t1, 4096
            a3:32 = mem32[arc + SvgArcArgs.sweep]
            if a3:32 ~= 0 then
                if t0 <=s 0 then
                    t0 += t1
                end
            else
                if t0 >=s 0 then
                    t0 -= t1
                end
            end
            mem64[stack + frame.dth] = t0

            // steps = clamp((|dth| + 127) >> 7, 4, 32)
            t1 = t0
            if t1 <s 0 then
                t1 = -t1
            end
            t1 += 127
            t1 >>= 7
            if t1 <s 4 then
                t1 = 4
            end
            if t1 >s 32 then
                t1 = 32
            end
            steps = t1

            t0 = mem64[arc + SvgArcArgs.x1]
            t1 = mem64[arc + SvgArcArgs.y1]
            mem64[stack + frame.px] = t0
            mem64[stack + frame.py] = t1

            step = 1
            while step <=u steps do
                if step == steps then
                    t0 = mem64[arc + SvgArcArgs.x2]
                    t1 = mem64[arc + SvgArcArgs.y2]
                    mem64[stack + frame.nx] = t0
                    mem64[stack + frame.ny] = t1
                else
                    a0 = mem64[stack + frame.dth]
                    a0 *= step
                    a1 = steps
                    invoke _svg_sdiv64
                    t0 = mem64[stack + frame.th1]
                    res += t0
                    mem64[stack + frame.nx] = res   // temp angle
                    a0 := res
                    invoke _svg_sin_q16
                    mem64[stack + frame.ny] = res   // sin(t)
                    a0 = mem64[stack + frame.nx]
                    a0 += 1024
                    invoke _svg_sin_q16             // cos(t)

                    a3 = res
                    a3 *= rx
                    a3 >>>= 16                       // ex
                    a4 = mem64[stack + frame.ny]
                    a4 *= ry
                    a4 >>>= 16                       // ey

                    t0 = mem64[stack + frame.cos_p]
                    t0 *= a3
                    t1 = mem64[stack + frame.sin_p]
                    t1 *= a4
                    t0 -= t1
                    t0 >>>= 16
                    t1 = mem64[stack + frame.cx]
                    t0 += t1
                    mem64[stack + frame.nx] = t0

                    t0 = mem64[stack + frame.sin_p]
                    t0 *= a3
                    t1 = mem64[stack + frame.cos_p]
                    t1 *= a4
                    t0 += t1
                    t0 >>>= 16
                    t1 = mem64[stack + frame.cy]
                    t0 += t1
                    mem64[stack + frame.ny] = t0
                end

                a0 = wk
                a1 = mem64[stack + frame.px]
                a2 = mem64[stack + frame.py]
                a3 = mem64[stack + frame.nx]
                a4 = mem64[stack + frame.ny]
                invoke _svg_add_edge
                t0 = mem64[stack + frame.nx]
                t1 = mem64[stack + frame.ny]
                mem64[stack + frame.px] = t0
                mem64[stack + frame.py] = t1
                step += 1
            end
            goto .done

        .straight:
            a0 = wk
            a1 = mem64[arc + SvgArcArgs.x1]
            a2 = mem64[arc + SvgArcArgs.y1]
            a3 = mem64[arc + SvgArcArgs.x2]
            a4 = mem64[arc + SvgArcArgs.y2]
            invoke _svg_add_edge
        .done:
        end
        ret
    end

// _svg_parse_path_d(arg0=SvgWork*, arg1=d_cstr_ptr)
// Parses an SVG path 'd' attribute up to closing quote ('"' or '\'' or NUL).
_svg_parse_path_d:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
        let t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0, res1 @ abi.ret1
        let wk @ abi.s0, p @ abi.s1, cmd @ abi.s2, cur_x @ abi.s3, cur_y @ abi.s4

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, locals(sx: i64, sy: i64, prev_cx: i64, prev_cy: i64, prev_type: u32, pts: i64[8], arc: SvgArcArgs), align 16
            wk = a0
            p = a1
            cmd = 0
            cur_x = 0
            cur_y = 0
            mem64[stack + frame.sx] = cur_x
            mem64[stack + frame.sy] = cur_y
            mem64[stack + frame.prev_cx] = cur_x
            mem64[stack + frame.prev_cy] = cur_y
            mem32[stack + frame.prev_type] = cur_x:32

        .tok_lp:
            // Skip whitespace & commas
            t0:32 = mem8[p]
            if t0:32 == 0 then
                goto .done
            end
            if t0:32 == '"' then
                goto .done
            end
            if t0:32 == 39 then             // '\''
                goto .done
            end
            if t0:32 == ' ' then
                p += 1
                goto .tok_lp
            elseif t0:32 == ',' then
                p += 1
                goto .tok_lp
            elseif t0:32 == 9 then
                p += 1
                goto .tok_lp
            elseif t0:32 == 10 then
                p += 1
                goto .tok_lp
            elseif t0:32 == 13 then
                p += 1
                goto .tok_lp
            end

            // Check if alphabetic command byte
            if t0:32 >=u 'A' then
                if t0:32 <=u 'Z' then
                    cmd:32 = t0:32
                    p += 1
                    goto .dispatch
                end
            end
            if t0:32 >=u 'a' then
                if t0:32 <=u 'z' then
                    cmd:32 = t0:32
                    p += 1
                    goto .dispatch
                end
            end

            if cmd:32 == 0 then
                goto .done
            end

        .dispatch:
            if cmd:32 == 'Z' then
                goto .do_close
            elseif cmd:32 == 'z' then
                goto .do_close
            elseif cmd:32 == 'M' then
                goto .do_move
            elseif cmd:32 == 'm' then
                goto .do_move
            elseif cmd:32 == 'L' then
                goto .do_line
            elseif cmd:32 == 'l' then
                goto .do_line
            elseif cmd:32 == 'H' then
                goto .do_horiz
            elseif cmd:32 == 'h' then
                goto .do_horiz
            elseif cmd:32 == 'V' then
                goto .do_vert
            elseif cmd:32 == 'v' then
                goto .do_vert
            elseif cmd:32 == 'C' then
                goto .do_cubic
            elseif cmd:32 == 'c' then
                goto .do_cubic
            elseif cmd:32 == 'S' then
                goto .do_scubic
            elseif cmd:32 == 's' then
                goto .do_scubic
            elseif cmd:32 == 'Q' then
                goto .do_quad
            elseif cmd:32 == 'q' then
                goto .do_quad
            elseif cmd:32 == 'T' then
                goto .do_squad
            elseif cmd:32 == 't' then
                goto .do_squad
            elseif cmd:32 == 'A' then
                goto .do_arc
            elseif cmd:32 == 'a' then
                goto .do_arc
            end
            goto .done

        .do_close:
            a0 = wk
            a1 = cur_x
            a2 = cur_y
            a3 = mem64[stack + frame.sx]
            a4 = mem64[stack + frame.sy]
            invoke _svg_add_edge
            cur_x = mem64[stack + frame.sx]
            cur_y = mem64[stack + frame.sy]
            t0:32 = 0
            mem32[stack + frame.prev_type] = t0:32
            cmd = 0
            goto .tok_lp

        .do_move:
            a0 = p
            invoke _svg_parse_num
            mem64[stack + frame.pts + 0] = res
            a0 = res1
            invoke _svg_parse_num
            mem64[stack + frame.pts + 8] = res
            p = res1
            t0 = mem64[stack + frame.pts + 0]
            t1 = mem64[stack + frame.pts + 8]
            if cmd:32 == 'm' then
                t0 += cur_x
                t1 += cur_y
                cmd = 'l'
            else
                cmd = 'L'
            end
            cur_x = t0
            cur_y = t1
            mem64[stack + frame.sx] = cur_x
            mem64[stack + frame.sy] = cur_y
            t0:32 = 0
            mem32[stack + frame.prev_type] = t0:32
            goto .tok_lp

        .do_line:
            a0 = p
            invoke _svg_parse_num
            mem64[stack + frame.pts + 0] = res
            a0 = res1
            invoke _svg_parse_num
            mem64[stack + frame.pts + 8] = res
            p = res1
            t0 = mem64[stack + frame.pts + 0]
            t1 = mem64[stack + frame.pts + 8]
            if cmd:32 == 'l' then
                t0 += cur_x
                t1 += cur_y
            end
            mem64[stack + frame.pts + 0] = t0
            mem64[stack + frame.pts + 8] = t1
            a0 = wk
            a1 = cur_x
            a2 = cur_y
            a3 = t0
            a4 = t1
            invoke _svg_add_edge
            cur_x = mem64[stack + frame.pts + 0]
            cur_y = mem64[stack + frame.pts + 8]
            t0:32 = 0
            mem32[stack + frame.prev_type] = t0:32
            goto .tok_lp

        .do_horiz:
            a0 = p
            invoke _svg_parse_num
            p = res1
            t0 = res
            if cmd:32 == 'h' then
                t0 += cur_x
            end
            mem64[stack + frame.pts + 0] = t0
            a0 = wk
            a1 = cur_x
            a2 = cur_y
            a3 = t0
            a4 = cur_y
            invoke _svg_add_edge
            cur_x = mem64[stack + frame.pts + 0]
            t0:32 = 0
            mem32[stack + frame.prev_type] = t0:32
            goto .tok_lp

        .do_vert:
            a0 = p
            invoke _svg_parse_num
            p = res1
            t1 = res
            if cmd:32 == 'v' then
                t1 += cur_y
            end
            mem64[stack + frame.pts + 8] = t1
            a0 = wk
            a1 = cur_x
            a2 = cur_y
            a3 = cur_x
            a4 = t1
            invoke _svg_add_edge
            cur_y = mem64[stack + frame.pts + 8]
            t0:32 = 0
            mem32[stack + frame.prev_type] = t0:32
            goto .tok_lp

        .do_cubic:
            mem64[stack + frame.pts + 0] = cur_x
            mem64[stack + frame.pts + 8] = cur_y
            a0 = p
            invoke _svg_parse_num
            mem64[stack + frame.pts + 16] = res
            a0 = res1
            invoke _svg_parse_num
            mem64[stack + frame.pts + 24] = res
            a0 = res1
            invoke _svg_parse_num
            mem64[stack + frame.pts + 32] = res
            a0 = res1
            invoke _svg_parse_num
            mem64[stack + frame.pts + 40] = res
            a0 = res1
            invoke _svg_parse_num
            mem64[stack + frame.pts + 48] = res
            a0 = res1
            invoke _svg_parse_num
            mem64[stack + frame.pts + 56] = res
            p = res1
            if cmd:32 == 'c' then
                t0 = mem64[stack + frame.pts + 16]
                t0 += cur_x
                mem64[stack + frame.pts + 16] = t0
                t0 = mem64[stack + frame.pts + 24]
                t0 += cur_y
                mem64[stack + frame.pts + 24] = t0
                t0 = mem64[stack + frame.pts + 32]
                t0 += cur_x
                mem64[stack + frame.pts + 32] = t0
                t0 = mem64[stack + frame.pts + 40]
                t0 += cur_y
                mem64[stack + frame.pts + 40] = t0
                t0 = mem64[stack + frame.pts + 48]
                t0 += cur_x
                mem64[stack + frame.pts + 48] = t0
                t0 = mem64[stack + frame.pts + 56]
                t0 += cur_y
                mem64[stack + frame.pts + 56] = t0
            end
            a0 = wk
            addr_stack @a1, frame.pts
            invoke _svg_add_cubic
            t0 = mem64[stack + frame.pts + 32]
            t1 = mem64[stack + frame.pts + 40]
            mem64[stack + frame.prev_cx] = t0
            mem64[stack + frame.prev_cy] = t1
            t0:32 = 1
            mem32[stack + frame.prev_type] = t0:32
            cur_x = mem64[stack + frame.pts + 48]
            cur_y = mem64[stack + frame.pts + 56]
            goto .tok_lp

        .do_scubic:
            mem64[stack + frame.pts + 0] = cur_x
            mem64[stack + frame.pts + 8] = cur_y
            t0:32 = mem32[stack + frame.prev_type]
            if t0:32 == 1 then
                t0 = cur_x
                t0 += cur_x
                t1 = mem64[stack + frame.prev_cx]
                t0 -= t1
                t1 = cur_y
                t1 += cur_y
                a2 = mem64[stack + frame.prev_cy]
                t1 -= a2
            else
                t0 = cur_x
                t1 = cur_y
            end
            mem64[stack + frame.pts + 16] = t0
            mem64[stack + frame.pts + 24] = t1
            a0 = p
            invoke _svg_parse_num
            mem64[stack + frame.pts + 32] = res
            a0 = res1
            invoke _svg_parse_num
            mem64[stack + frame.pts + 40] = res
            a0 = res1
            invoke _svg_parse_num
            mem64[stack + frame.pts + 48] = res
            a0 = res1
            invoke _svg_parse_num
            mem64[stack + frame.pts + 56] = res
            p = res1
            if cmd:32 == 's' then
                t0 = mem64[stack + frame.pts + 32]
                t0 += cur_x
                mem64[stack + frame.pts + 32] = t0
                t0 = mem64[stack + frame.pts + 40]
                t0 += cur_y
                mem64[stack + frame.pts + 40] = t0
                t0 = mem64[stack + frame.pts + 48]
                t0 += cur_x
                mem64[stack + frame.pts + 48] = t0
                t0 = mem64[stack + frame.pts + 56]
                t0 += cur_y
                mem64[stack + frame.pts + 56] = t0
            end
            a0 = wk
            addr_stack @a1, frame.pts
            invoke _svg_add_cubic
            t0 = mem64[stack + frame.pts + 32]
            t1 = mem64[stack + frame.pts + 40]
            mem64[stack + frame.prev_cx] = t0
            mem64[stack + frame.prev_cy] = t1
            t0:32 = 1
            mem32[stack + frame.prev_type] = t0:32
            cur_x = mem64[stack + frame.pts + 48]
            cur_y = mem64[stack + frame.pts + 56]
            goto .tok_lp

        .do_quad:
            a0 = p
            invoke _svg_parse_num
            mem64[stack + frame.pts + 16] = res
            a0 = res1
            invoke _svg_parse_num
            mem64[stack + frame.pts + 24] = res
            a0 = res1
            invoke _svg_parse_num
            mem64[stack + frame.pts + 0] = res
            a0 = res1
            invoke _svg_parse_num
            mem64[stack + frame.pts + 8] = res
            p = res1
            if cmd:32 == 'q' then
                t0 = mem64[stack + frame.pts + 16]
                t0 += cur_x
                mem64[stack + frame.pts + 16] = t0
                t0 = mem64[stack + frame.pts + 24]
                t0 += cur_y
                mem64[stack + frame.pts + 24] = t0
                t0 = mem64[stack + frame.pts + 0]
                t0 += cur_x
                mem64[stack + frame.pts + 0] = t0
                t0 = mem64[stack + frame.pts + 8]
                t0 += cur_y
                mem64[stack + frame.pts + 8] = t0
            end
            a0 = wk
            a1 = cur_x
            a2 = cur_y
            a3 = mem64[stack + frame.pts + 16]
            a4 = mem64[stack + frame.pts + 24]
            addr_stack @a5, frame.pts
            invoke _svg_add_quad
            t0 = mem64[stack + frame.pts + 16]
            t1 = mem64[stack + frame.pts + 24]
            mem64[stack + frame.prev_cx] = t0
            mem64[stack + frame.prev_cy] = t1
            t0:32 = 2
            mem32[stack + frame.prev_type] = t0:32
            cur_x = mem64[stack + frame.pts + 0]
            cur_y = mem64[stack + frame.pts + 8]
            goto .tok_lp

        .do_squad:
            t0:32 = mem32[stack + frame.prev_type]
            if t0:32 == 2 then
                t0 = cur_x
                t0 += cur_x
                t1 = mem64[stack + frame.prev_cx]
                t0 -= t1
                t1 = cur_y
                t1 += cur_y
                a2 = mem64[stack + frame.prev_cy]
                t1 -= a2
            else
                t0 = cur_x
                t1 = cur_y
            end
            mem64[stack + frame.pts + 16] = t0
            mem64[stack + frame.pts + 24] = t1
            a0 = p
            invoke _svg_parse_num
            mem64[stack + frame.pts + 0] = res
            a0 = res1
            invoke _svg_parse_num
            mem64[stack + frame.pts + 8] = res
            p = res1
            if cmd:32 == 't' then
                t0 = mem64[stack + frame.pts + 0]
                t0 += cur_x
                mem64[stack + frame.pts + 0] = t0
                t0 = mem64[stack + frame.pts + 8]
                t0 += cur_y
                mem64[stack + frame.pts + 8] = t0
            end
            a0 = wk
            a1 = cur_x
            a2 = cur_y
            a3 = mem64[stack + frame.pts + 16]
            a4 = mem64[stack + frame.pts + 24]
            addr_stack @a5, frame.pts
            invoke _svg_add_quad
            t0 = mem64[stack + frame.pts + 16]
            t1 = mem64[stack + frame.pts + 24]
            mem64[stack + frame.prev_cx] = t0
            mem64[stack + frame.prev_cy] = t1
            t0:32 = 2
            mem32[stack + frame.prev_type] = t0:32
            cur_x = mem64[stack + frame.pts + 0]
            cur_y = mem64[stack + frame.pts + 8]
            goto .tok_lp

        .do_arc:
            mem64[stack + frame.arc + SvgArcArgs.x1] = cur_x
            mem64[stack + frame.arc + SvgArcArgs.y1] = cur_y
            a0 = p
            invoke _svg_parse_num
            mem64[stack + frame.arc + SvgArcArgs.rx] = res
            a0 = res1
            invoke _svg_parse_num
            mem64[stack + frame.arc + SvgArcArgs.ry] = res
            a0 = res1
            invoke _svg_parse_num
            mem64[stack + frame.arc + SvgArcArgs.rot] = res
            a0 = res1
            invoke _svg_parse_flag
            mem32[stack + frame.arc + SvgArcArgs.large] = res:32
            a0 = res1
            invoke _svg_parse_flag
            mem32[stack + frame.arc + SvgArcArgs.sweep] = res:32
            a0 = res1
            invoke _svg_parse_num
            mem64[stack + frame.arc + SvgArcArgs.x2] = res
            a0 = res1
            invoke _svg_parse_num
            mem64[stack + frame.arc + SvgArcArgs.y2] = res
            p = res1
            if cmd:32 == 'a' then
                t0 = mem64[stack + frame.arc + SvgArcArgs.x2]
                t0 += cur_x
                mem64[stack + frame.arc + SvgArcArgs.x2] = t0
                t0 = mem64[stack + frame.arc + SvgArcArgs.y2]
                t0 += cur_y
                mem64[stack + frame.arc + SvgArcArgs.y2] = t0
            end
            a0 = wk
            addr_stack @a1, frame.arc
            invoke _svg_add_arc
            cur_x = mem64[stack + frame.arc + SvgArcArgs.x2]
            cur_y = mem64[stack + frame.arc + SvgArcArgs.y2]
            t0:32 = 0
            mem32[stack + frame.prev_type] = t0:32
            goto .tok_lp

        .done:
        end
        ret
    end

// _svg_rasterize(arg0=SvgWork*, arg1=out_alpha_u8)
// 8x8 SSAA non-zero winding scanline rasterizer (exact half-open vertex handling).
_svg_rasterize:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
        let t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0
        let wk @ abi.s0, out @ abi.s1, sub_r @ abi.s2, sub_h @ abi.s3, nc @ abi.s4, sub_w @ abi.s5

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, locals(cross: i32[SVG_MAX_CROSS], counts: u16[SVG_MAX_DIM], w: u32, ecnt: u32, y_mid: i32), align 16
            wk = a0
            out = a1
            t0:32 = mem32[wk + SvgWork.w]
            mem32[stack + frame.w] = t0:32
            sub_w:32 = t0:32
            sub_w:32 <<= 3
            sub_h:32 = mem32[wk + SvgWork.h]
            sub_h:32 <<= 3
            t0:32 = mem32[wk + SvgWork.edge_cnt]
            mem32[stack + frame.ecnt] = t0:32

            // Zero row_counts
            t0:32 = 0
            a2:32 = 0
            addr_stack @a3, frame.counts
            while t0:32 <u SVG_MAX_DIM do
                mem16[a3 + t0 * 2] = a2:32
                t0:32 += 1
            end

            sub_r:32 = 0
        .row_lp:
            if sub_r:32 >=u sub_h:32 then
                goto .done
            end

            // y_mid = sub_r * 16 + 8 (Q12.4)
            t0:32 = sub_r:32
            t0:32 <<= 4
            t0:32 += 8
            mem32[stack + frame.y_mid] = t0:32

            // Collect crossings for this sub-row
            nc:32 = 0
            a2:32 = 0                       // edge index
            a3:32 = mem32[stack + frame.ecnt]
        .edge_lp:
            if a2:32 >=u a3:32 then
                goto .sort_cross
            end
            a4 = a2
            a4 <<= 3
            a4 += wk
            a0 = smem16[a4 + SvgEdge.y0]
            a1 = smem16[a4 + SvgEdge.y1]
            t0:32 = mem32[stack + frame.y_mid]
            t0 = sext32(t0)
            if a0 <s a1 then
                if t0 <s a0 then
                    goto .edge_nx
                end
                if t0 >=s a1 then
                    goto .edge_nx
                end
                a5 = 1                      // dir = +1
            else
                if t0 <s a1 then
                    goto .edge_nx
                end
                if t0 >=s a0 then
                    goto .edge_nx
                end
                a5 = 0                      // dir = -1 (encoded as bit 0 = 0)
            end

            if nc:32 >=u SVG_MAX_CROSS then
                goto .sort_cross
            end

            // x_cross = x0 + (y_mid - y0) * (x1 - x0) / (y1 - y0) (in Q12.4)
            t0 -= a0                        // y_mid - y0
            a1 -= a0                        // dy (non-zero!)
            a0 = smem16[a4 + SvgEdge.x0]    // x0
            t1 = smem16[a4 + SvgEdge.x1]
            t1 -= a0                        // dx
            t0 *= t1                        // num = (y_mid - y0) * dx
            a0 = t0
            if_arch x86
                mov @t1, @a2
                mov @res, @a0
                cqo
                idiv @a1
                mov @a2, @t1
            elseif_arch aarch64
                sdiv @res, @a0, @a1
            end
            t0 = smem16[a4 + SvgEdge.x0]
            res += t0                       // x_cross_q4

            // Pack (x_cross_q4 << 1) | dir_bit (1 for +1, 0 for -1) as signed i32 for sorting!
            res:32 <<= 1
            res:32 |= a5:32
            addr_stack @t0, frame.cross
            mem32[t0 + nc * 4] = res:32
            nc:32 += 1

        .edge_nx:
            a2:32 += 1
            goto .edge_lp

        .sort_cross:
            // Insertion sort cross[0..nc-1]
            addr_stack @a4, frame.cross
            a2:32 = 1
            while a2:32 <u nc:32 do
                a5:32 = mem32[a4 + a2 * 4]
                a3:32 = a2:32
            .ins_lp:
                if a3:32 == 0 then
                    goto .ins_put
                end
                t0:32 = a3:32
                t0:32 -= 1
                t1:32 = mem32[a4 + t0 * 4]
                if t1:32 <=s a5:32 then
                    goto .ins_put
                end
                mem32[a4 + a3 * 4] = t1:32
                a3:32 = t0:32
                goto .ins_lp
            .ins_put:
                mem32[a4 + a3 * 4] = a5:32
                a2:32 += 1
            end

            // Walk crossings maintaining non-zero winding
            a0:32 = 0                       // winding
            a2:32 = 0                       // i
            addr_stack @a5, frame.counts
            while a2:32 <u nc:32 do
                t0:32 = mem32[a4 + a2 * 4]
                t1:32 = t0:32
                t1:32 &= 1
                if t1:32 ~= 0 then
                    a0:32 += 1
                else
                    a0:32 -= 1
                end
                a3:32 = a2:32
                a3:32 += 1
                if a3:32 <u nc:32 then
                    if a0:32 ~= 0 then
                        // x_start = ceil((x0_q4 - 8) / 16) = (x0_q4 + 7) >> 4
                        t0:32 = mem32[a4 + a2 * 4]
                        t0 = sext32(t0)
                        t0 >>>= 1            // x0_q4
                        t0 += 7
                        t0 >>>= 4
                        if t0 <s 0 then
                            t0 = 0
                        end
                        t1:32 = mem32[a4 + a3 * 4]
                        t1 = sext32(t1)
                        t1 >>>= 1            // x1_q4
                        t1 += 7
                        t1 >>>= 4
                        if t1 >s sub_w then
                            t1 = sub_w
                        end
                        while t0 <s t1 do
                            a3 = t0
                            a3 >>= 3        // pixel x (NOTE: do not touch res/a0 — a0 holds winding!)
                            a1:32 = mem16[a5 + a3 * 2]
                            a1:32 += 1
                            mem16[a5 + a3 * 2] = a1:32
                            t0 += 1
                        end
                    end
                end
                a2:32 += 1
            end

            // Flush pixel row every 8 sub-rows
            t0:32 = sub_r:32
            t0:32 &= 7
            if t0:32 == 7 then
                a2:32 = 0
                a3:32 = mem32[stack + frame.w]
                addr_stack @a5, frame.counts
                while a2:32 <u a3:32 do
                    t0:32 = mem16[a5 + a2 * 2]
                    t1:32 = 0
                    mem16[a5 + a2 * 2] = t1:32
                    // alpha = min(255, (c * 255 + 32) >> 6)
                    t1:32 = 255
                    t0:32 *= t1:32
                    t0:32 += 32
                    t0:32 >>= 6
                    if t0:32 >u 255 then
                        t0:32 = 255
                    end
                    mem8[out + a2] = t0:32
                    a2:32 += 1
                end
                out += a3
            end

            sub_r:32 += 1
            goto .row_lp

        .done:
        end
        ret
    end

// svg_icon_xml(arg0=icon_id_u32) -> ret0=svg_cstr (or 0), ret1=default_inset_vb
svg_icon_xml:
    do
        let id @ abi.arg0, ptr @ abi.ret0, ins @ abi.ret1, tbl @ abi.arg3
        if id:32 >=u SVG_ICON_COUNT then
            ptr = 0
            ins = 0
            ret
        end
        ins:32 = id:32
        addr.near @tbl, svg_icon_off_tbl
        ptr:32 = mem32[tbl + ins * 4]
        ptr += tbl
        addr.near @tbl, svg_icon_ins_tbl
        ins:32 = mem32[tbl + ins * 4]
        ret
    end

// svg_render_mask(arg0=svg_cstr, arg1=out_u8, arg2=(h<<16)|w, arg3=inset_vb_u32) -> ret0=0 ok / -1 err
// Parses <svg viewBox="..."> and every <path d="...">, rasterizing with 8x8 SSAA into out_u8!
svg_render_mask:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0, res1 @ abi.ret1
        let p @ abi.s0, out @ abi.s1, w @ abi.s2, h @ abi.s3, ins @ abi.s4

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, locals(wk: SvgWork), align 16
            if a0 == 0 then
                res = -1
                goto .done
            end
            if a1 == 0 then
                res = -1
                goto .done
            end
            p = a0
            out = a1
            w:32 = a2:32
            w:32 &= 0xFFFF
            h:32 = a2:32
            h:32 >>= 16
            h:32 &= 0xFFFF
            ins:32 = a3:32

            if w:32 == 0 then
                res = -1
                goto .done
            end
            if h:32 == 0 then
                res = -1
                goto .done
            end
            if w:32 >u SVG_MAX_DIM then
                res = -1
                goto .done
            end
            if h:32 >u SVG_MAX_DIM then
                res = -1
                goto .done
            end

            // Initialize SvgWork with default viewBox (0, 0, 256, 256)
            t0 = 0
            mem32[stack + frame.wk + SvgWork.edge_cnt] = t0:32
            mem32[stack + frame.wk + SvgWork.w] = w:32
            mem32[stack + frame.wk + SvgWork.h] = h:32
            mem64[stack + frame.wk + SvgWork.vb_x_q16] = t0
            mem64[stack + frame.wk + SvgWork.vb_y_q16] = t0
            movi @t0, 256 << 16
            mem64[stack + frame.wk + SvgWork.vb_w_q16] = t0
            mem64[stack + frame.wk + SvgWork.vb_h_q16] = t0

            // Scan SVG XML for viewBox="..." and d="..." attributes
        .scan_xml:
            t0:32 = mem8[p]
            if t0:32 == 0 then
                goto .apply_inset
            end

            // Check for viewBox="
            if t0:32 == 'v' then
                t1:32 = mem8[p + 1]
                if t1:32 == 'i' then
                    t1:32 = mem8[p + 2]
                    if t1:32 == 'e' then
                        t1:32 = mem8[p + 3]
                        if t1:32 == 'w' then
                            t1:32 = mem8[p + 4]
                            if t1:32 == 'B' then
                                t1:32 = mem8[p + 5]
                                if t1:32 == 'o' then
                                    t1:32 = mem8[p + 6]
                                    if t1:32 == 'x' then
                                        t1:32 = mem8[p + 7]
                                        if t1:32 == '=' then
                                            p += 9
                                            a0 = p
                                            invoke _svg_parse_num
                                            mem64[stack + frame.wk + SvgWork.vb_x_q16] = res
                                            a0 = res1
                                            invoke _svg_parse_num
                                            mem64[stack + frame.wk + SvgWork.vb_y_q16] = res
                                            a0 = res1
                                            invoke _svg_parse_num
                                            mem64[stack + frame.wk + SvgWork.vb_w_q16] = res
                                            a0 = res1
                                            invoke _svg_parse_num
                                            mem64[stack + frame.wk + SvgWork.vb_h_q16] = res
                                            p = res1
                                            goto .scan_xml
                                        end
                                    end
                                end
                            end
                        end
                    end
                end
            end

            // Stop scanning for viewBox once we enter <path ...>
            if t0:32 == '<' then
                t1:32 = mem8[p + 1]
                if t1:32 == 'p' then
                    goto .apply_inset
                end
            end
            p += 1
            goto .scan_xml

        .apply_inset:
            // Apply symmetric inset in viewBox units
            if ins:32 ~= 0 then
                t0 = ins
                t0 <<= 16
                t1 = t0
                t1 <<= 1
                a0 = mem64[stack + frame.wk + SvgWork.vb_w_q16]
                a1 = mem64[stack + frame.wk + SvgWork.vb_h_q16]
                if a0 >s t1 then
                    if a1 >s t1 then
                        a0 -= t1
                        a1 -= t1
                        mem64[stack + frame.wk + SvgWork.vb_w_q16] = a0
                        mem64[stack + frame.wk + SvgWork.vb_h_q16] = a1
                        a0 = mem64[stack + frame.wk + SvgWork.vb_x_q16]
                        a0 += t0
                        mem64[stack + frame.wk + SvgWork.vb_x_q16] = a0
                        a0 = mem64[stack + frame.wk + SvgWork.vb_y_q16]
                        a0 += t0
                        mem64[stack + frame.wk + SvgWork.vb_y_q16] = a0
                    end
                end
            end

            // Now scan every d="..." attribute in the SVG document!
        .scan_d:
            t0:32 = mem8[p]
            if t0:32 == 0 then
                goto .raster
            end
            if t0:32 == ' ' then
                t1:32 = mem8[p + 1]
                if t1:32 == 'd' then
                    t1:32 = mem8[p + 2]
                    if t1:32 == '=' then
                        t1:32 = mem8[p + 3]
                        if t1:32 == '"' then
                            p += 4
                            addr_stack @a0, frame.wk
                            a1 = p
                            invoke _svg_parse_path_d
                            // Advance p past closing quote
                        .skip_q:
                            t0:32 = mem8[p]
                            if t0:32 == 0 then
                                goto .raster
                            end
                            p += 1
                            if t0:32 == '"' then
                                goto .scan_d
                            end
                            goto .skip_q
                        end
                    end
                end
            end
            p += 1
            goto .scan_d

        .raster:
            addr_stack @a0, frame.wk
            a1 = out
            invoke _svg_rasterize
            res = 0
        .done:
        end
        ret
    end

// svg_blit_raw(arg0=BlitSurface*, arg1=cx, arg2=cy, arg3=sz_px, arg4=svg_cstr, arg5=(inset<<24)|rgb24)
// Rasterizes any SVG XML string at exact (sz_px x sz_px) with 8x8 SSAA and gamma-blits centered at (cx, cy).
svg_blit_raw:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
        let t0 @ abi.t0, res @ abi.ret0
        let ctx @ abi.s0, pcx @ abi.s1, pcy @ abi.s2, sz @ abi.s3, col @ abi.s4

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, locals(mask: u8[SVG_MAX_DIM * SVG_MAX_DIM]), align 16
            if a0 == 0 then
                goto .done
            end
            if a4 == 0 then
                goto .done
            end
            ctx = a0
            pcx:32 = a1:32
            pcy:32 = a2:32
            sz:32 = a3:32
            if sz:32 <u 4 then
                sz:32 = 4
            end
            if sz:32 >u SVG_MAX_DIM then
                sz:32 = SVG_MAX_DIM
            end
            col:32 = a5:32
            col:32 &= 0x00FFFFFF
            col:32 |= 0xFF000000

            t0:32 = a5:32
            t0:32 >>= 24
            t0:32 &= 0xFF                   // inset_vb

            a0 = a4
            addr_stack @a1, frame.mask
            a2:32 = sz:32
            a2:32 <<= 16
            a2:32 |= sz:32
            a3:32 = t0:32
            invoke svg_render_mask
            if res <s 0 then
                goto .done
            end

            t0:32 = sz:32
            t0:32 >>= 1
            a0 = ctx
            a1:32 = pcx:32
            a1:32 -= t0:32
            a2:32 = pcy:32
            a2:32 -= t0:32
            addr_stack @a3, frame.mask
            a4:32 = sz:32
            a4:32 <<= 16
            a4:32 |= sz:32
            a5:32 = col:32
            invoke blit.blit_alpha_mask_gamma
        .done:
        end
        ret
    end

// svg_blit_icon(arg0=BlitSurface*, arg1=cx, arg2=cy, arg3=sz_px, arg4=SVG_ICON_*, arg5=rgb24)
// Renders a built-in Phosphor SVG icon natively from its XML source at exact physical size!
svg_blit_icon:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
        let res @ abi.ret0, res1 @ abi.ret1
        let ctx @ abi.s0, pcx @ abi.s1, pcy @ abi.s2, sz @ abi.s3, rgb @ abi.s4

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, align 16
            ctx = a0
            pcx:32 = a1:32
            pcy:32 = a2:32
            sz:32 = a3:32
            rgb:32 = a5:32

            a0:32 = a4:32
            invoke svg_icon_xml
            if res == 0 then
                goto .done
            end
            a4 = res                        // svg_cstr
            a5:32 = res1:32
            a5:32 <<= 24
            rgb:32 &= 0x00FFFFFF
            a5:32 |= rgb:32
            a0 = ctx
            a1:32 = pcx:32
            a2:32 = pcy:32
            a3:32 = sz:32
            invoke svg_blit_raw
        .done:
        end
        ret
    end

// ============================================================================
// Lookup Tables & Embedded Official MIT-Licensed Phosphor SVG XML Sources
// ============================================================================

align 16
svg_sin_tbl:
    dword 0, 1608, 3216, 4821, 6424, 8022, 9616, 11204
    dword 12785, 14359, 15924, 17479, 19024, 20557, 22078, 23586
    dword 25080, 26558, 28020, 29466, 30893, 32303, 33692, 35062
    dword 36410, 37736, 39040, 40320, 41576, 42806, 44011, 45190
    dword 46341, 47464, 48559, 49624, 50660, 51665, 52639, 53581
    dword 54491, 55368, 56212, 57022, 57798, 58538, 59244, 59914
    dword 60547, 61145, 61705, 62228, 62714, 63162, 63572, 63944
    dword 64277, 64571, 64827, 65043, 65220, 65358, 65457, 65516
    dword 65536

align 16
svg_atan_tbl:
    word 0, 10, 20, 31, 41, 51, 61, 71
    word 81, 91, 101, 111, 121, 131, 140, 150
    word 160, 169, 179, 188, 197, 207, 216, 225
    word 234, 243, 252, 260, 269, 277, 286, 294
    word 302, 310, 318, 326, 334, 342, 349, 357
    word 364, 371, 379, 386, 393, 399, 406, 413
    word 419, 426, 432, 439, 445, 451, 457, 463
    word 469, 474, 480, 486, 491, 496, 502, 507
    word 512

align 16
svg_icon_off_tbl:
    dword svg_xml_close - svg_icon_off_tbl
    dword svg_xml_plus - svg_icon_off_tbl
    dword svg_xml_sliders - svg_icon_off_tbl
    dword svg_xml_terminal - svg_icon_off_tbl
    dword svg_xml_split_v - svg_icon_off_tbl
    dword svg_xml_split_h - svg_icon_off_tbl
    dword svg_xml_zoom - svg_icon_off_tbl
    dword svg_xml_unzoom - svg_icon_off_tbl
    dword svg_xml_win_min - svg_icon_off_tbl
    dword svg_xml_win_max - svg_icon_off_tbl
    dword svg_xml_win_restore - svg_icon_off_tbl
    dword svg_xml_tl_close - svg_icon_off_tbl
    dword svg_xml_tl_min - svg_icon_off_tbl
    dword svg_xml_tl_max - svg_icon_off_tbl
    dword svg_xml_palette - svg_icon_off_tbl
    dword svg_xml_command - svg_icon_off_tbl

align 16
svg_icon_ins_tbl:
    dword 34    // close
    dword 24    // plus
    dword 22    // sliders-horizontal
    dword 20    // terminal
    dword 22    // columns (split-v)
    dword 22    // rows (split-h)
    dword 24    // corners-out (zoom)
    dword 24    // corners-in (unzoom)
    dword 28    // minus
    dword 24    // square
    dword 20    // copy-simple (restore)
    dword 36    // x-bold
    dword 24    // minus-bold
    dword 24    // plus-bold
    dword 14    // palette
    dword 22    // command

align 8
svg_xml_close:
    cstr "<svg viewBox=\"0 0 256 256\"><path d=\"M205.66,194.34a8,8,0,0,1-11.32,11.32L128,139.31,61.66,205.66a8,8,0,0,1-11.32-11.32L116.69,128,50.34,61.66A8,8,0,0,1,61.66,50.34L128,116.69l66.34-66.35a8,8,0,0,1,11.32,11.32L139.31,128Z\"/></svg>"

align 8
svg_xml_plus:
    cstr "<svg viewBox=\"0 0 256 256\"><path d=\"M224,128a8,8,0,0,1-8,8H136v80a8,8,0,0,1-16,0V136H40a8,8,0,0,1,0-16h80V40a8,8,0,0,1,16,0v80h80A8,8,0,0,1,224,128Z\"/></svg>"

align 8
svg_xml_sliders:
    cstr "<svg viewBox=\"0 0 256 256\"><path d=\"M40,88H73a32,32,0,0,0,62,0h81a8,8,0,0,0,0-16H135a32,32,0,0,0-62,0H40a8,8,0,0,0,0,16Zm64-24A16,16,0,1,1,88,80,16,16,0,0,1,104,64ZM216,168H199a32,32,0,0,0-62,0H40a8,8,0,0,0,0,16h97a32,32,0,0,0,62,0h17a8,8,0,0,0,0-16Zm-48,24a16,16,0,1,1,16-16A16,16,0,0,1,168,192Z\"/></svg>"

align 8
svg_xml_terminal:
    cstr "<svg viewBox=\"0 0 256 256\"><path d=\"M117.31,134l-72,64a8,8,0,1,1-10.63-12L100,128,34.69,70A8,8,0,1,1,45.32,58l72,64a8,8,0,0,1,0,12ZM216,184H120a8,8,0,0,0,0,16h96a8,8,0,0,0,0-16Z\"/></svg>"

align 8
svg_xml_split_v:
    cstr "<svg viewBox=\"0 0 256 256\"><path d=\"M104,32H64A16,16,0,0,0,48,48V208a16,16,0,0,0,16,16h40a16,16,0,0,0,16-16V48A16,16,0,0,0,104,32Zm0,176H64V48h40ZM192,32H152a16,16,0,0,0-16,16V208a16,16,0,0,0,16,16h40a16,16,0,0,0,16-16V48A16,16,0,0,0,192,32Zm0,176H152V48h40Z\"/></svg>"

align 8
svg_xml_split_h:
    cstr "<svg viewBox=\"0 0 256 256\"><path d=\"M208,136H48a16,16,0,0,0-16,16v40a16,16,0,0,0,16,16H208a16,16,0,0,0,16-16V152A16,16,0,0,0,208,136Zm0,56H48V152H208v40Zm0-144H48A16,16,0,0,0,32,64v40a16,16,0,0,0,16,16H208a16,16,0,0,0,16-16V64A16,16,0,0,0,208,48Zm0,56H48V64H208v40Z\"/></svg>"

align 8
svg_xml_zoom:
    cstr "<svg viewBox=\"0 0 256 256\"><path d=\"M216,48V88a8,8,0,0,1-16,0V56H168a8,8,0,0,1,0-16h40A8,8,0,0,1,216,48ZM88,200H56V168a8,8,0,0,0-16,0v40a8,8,0,0,0,8,8H88a8,8,0,0,0,0-16Zm120-40a8,8,0,0,0-8,8v32H168a8,8,0,0,0,0,16h40a8,8,0,0,0,8-8V168A8,8,0,0,0,208,160ZM88,40H48a8,8,0,0,0-8,8V88a8,8,0,0,0,16,0V56H88a8,8,0,0,0,0-16Z\"/></svg>"

align 8
svg_xml_unzoom:
    cstr "<svg viewBox=\"0 0 256 256\"><path d=\"M152,96V48a8,8,0,0,1,16,0V88h40a8,8,0,0,1,0,16H160A8,8,0,0,1,152,96ZM96,152H48a8,8,0,0,0,0,16H88v40a8,8,0,0,0,16,0V160A8,8,0,0,0,96,152Zm112,0H160a8,8,0,0,0-8,8v48a8,8,0,0,0,16,0V168h40a8,8,0,0,0,0-16ZM96,40a8,8,0,0,0-8,8V88H48a8,8,0,0,0,0,16H96a8,8,0,0,0,8-8V48A8,8,0,0,0,96,40Z\"/></svg>"

align 8
svg_xml_win_min:
    cstr "<svg viewBox=\"0 0 256 256\"><path d=\"M224,128a8,8,0,0,1-8,8H40a8,8,0,0,1,0-16H216A8,8,0,0,1,224,128Z\"/></svg>"

align 8
svg_xml_win_max:
    cstr "<svg viewBox=\"0 0 256 256\"><path d=\"M208,32H48A16,16,0,0,0,32,48V208a16,16,0,0,0,16,16H208a16,16,0,0,0,16-16V48A16,16,0,0,0,208,32Zm0,176H48V48H208V208Z\"/></svg>"

align 8
svg_xml_win_restore:
    cstr "<svg viewBox=\"0 0 256 256\"><path d=\"M184,64H40a8,8,0,0,0-8,8V216a8,8,0,0,0,8,8H184a8,8,0,0,0,8-8V72A8,8,0,0,0,184,64Zm-8,144H48V80H176ZM224,40V184a8,8,0,0,1-16,0V48H72a8,8,0,0,1,0-16H216A8,8,0,0,1,224,40Z\"/></svg>"

align 8
svg_xml_tl_close:
    cstr "<svg viewBox=\"0 0 256 256\"><path d=\"M208.49,191.51a12,12,0,0,1-17,17L128,145,64.49,208.49a12,12,0,0,1-17-17L111,128,47.51,64.49a12,12,0,0,1,17-17L128,111l63.51-63.52a12,12,0,0,1,17,17L145,128Z\"/></svg>"

align 8
svg_xml_tl_min:
    cstr "<svg viewBox=\"0 0 256 256\"><path d=\"M228,128a12,12,0,0,1-12,12H40a12,12,0,0,1,0-24H216A12,12,0,0,1,228,128Z\"/></svg>"

align 8
svg_xml_tl_max:
    cstr "<svg viewBox=\"0 0 256 256\"><path d=\"M228,128a12,12,0,0,1-12,12H140v76a12,12,0,0,1-24,0V140H40a12,12,0,0,1,0-24h76V40a12,12,0,0,1,24,0v76h76A12,12,0,0,1,228,128Z\"/></svg>"

align 8
svg_xml_palette:
    cstr "<svg viewBox=\"0 0 256 256\"><path d=\"M200.77,53.89A103.27,103.27,0,0,0,128,24h-1.07A104,104,0,0,0,24,128c0,43,26.58,79.06,69.36,94.17A32,32,0,0,0,136,192a16,16,0,0,1,16-16h46.21a31.81,31.81,0,0,0,31.2-24.88,104.43,104.43,0,0,0,2.59-24A103.28,103.28,0,0,0,200.77,53.89Zm13,93.71A15.89,15.89,0,0,1,198.21,160H152a32,32,0,0,0-32,32,16,16,0,0,1-21.31,15.07C62.49,194.3,40,164,40,128a88,88,0,0,1,87.09-88h.9a88.35,88.35,0,0,1,88,87.25A88.86,88.86,0,0,1,213.81,147.6ZM140,76a12,12,0,1,1-12-12A12,12,0,0,1,140,76ZM96,100A12,12,0,1,1,84,88,12,12,0,0,1,96,100Zm0,56a12,12,0,1,1-12-12A12,12,0,0,1,96,156Zm88-56a12,12,0,1,1-12-12A12,12,0,0,1,184,100Z\"/></svg>"

align 8
svg_xml_command:
    cstr "<svg viewBox=\"0 0 256 256\"><path d=\"M180,144H160V112h20a36,36,0,1,0-36-36V96H112V76a36,36,0,1,0-36,36H96v32H76a36,36,0,1,0,36,36V160h32v20a36,36,0,1,0,36-36ZM160,76a20,20,0,1,1,20,20H160ZM56,76a20,20,0,0,1,40,0V96H76A20,20,0,0,1,56,76ZM96,180a20,20,0,1,1-20-20H96Zm16-68h32v32H112Zm68,88a20,20,0,0,1-20-20V160h20a20,20,0,0,1,0,40Z\"/></svg>"

end
