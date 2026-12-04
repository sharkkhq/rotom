// src/ttf.asm — Layer 2: Pure-Assembly TrueType (.ttf/.ttc) Parser & 8x8 SSAA Rasterizer
// Dependencies: Layer 0 (abi.asm), Layer 1 (linux.asm, font.asm)
// Parses SFNT/TTC tables (head, hhea, hmtx, maxp, cmap fmt 4 & 12, loca fmt 0 & 1, glyf
// simple & composite) and rasterizes ASCII 0x20..0x7E into 9x18 8-bit AA coverage atlases.
// Zero libc, zero FreeType, zero writable globals. Strict bounds checking & Kyogre contracts.

bits 64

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
// Machine-Checkable Contracts
// ============================================================================

contract _ttf_be16
    inputs    rdi, rsi, rdx
    outputs   rax
    clobbers  flags
    stack_max 0
    stack_net 0
end

contract _ttf_be32
    inputs    rdi, rsi, rdx
    outputs   rax
    clobbers  flags
    stack_max 0
    stack_net 0
end

contract _ttf_parse_face
    inputs    rdi, rsi, rdx
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 256
    stack_net 0
end

contract _ttf_cmap_lookup
    inputs    rdi, rsi
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 128
    stack_net 0
end

contract _ttf_glyph_range
    inputs    rdi, rsi
    outputs   rax, rdx
    clobbers  rcx, r8, flags
    stack_max 0
    stack_net 0
end

contract _ttf_add_edge
    inputs    rdi, rsi, rdx, rcx, r8
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 96
    stack_net 0
end

contract _ttf_add_quad
    inputs    rdi, rsi, rdx, rcx, r8, r9
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 256
    stack_net 0
end

contract _ttf_raster_simple
    inputs    rdi, rsi, rdx, rcx, r8
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 448
    stack_net 0
end

contract _ttf_raster_glyph
    inputs    rdi, rsi, rdx
    outputs   none
    clobbers  rax, rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 640
    stack_net 0
end

contract ttf_rasterize_mem
    inputs    rdi, rsi, rdx
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 832
    stack_net 0
end

contract ttf_load_file
    inputs    rdi, rsi
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 960
    stack_net 0
end

contract ttf_load_font_pair
    inputs    rdi, rsi, rdx
    outputs   rax
    clobbers  rcx, rdx, rsi, rdi, r8..r11, flags
    stack_max 1088
    stack_net 0
end

// ============================================================================
// Implementation (pure RX region text, align=16)
// ============================================================================

region text, align=16

// ----------------------------------------------------------------------------
// Bounds-checked big-endian readers:
// _ttf_be16(rdi=base, rsi=size, rdx=offset) -> eax=u16 (0 if OOB)
// _ttf_be32(rdi=base, rsi=size, rdx=offset) -> eax=u32 (0 if OOB)
// ----------------------------------------------------------------------------
_ttf_be16:
    cmp rdx, rsi
    jae .oob
    lea rax, [rdx + 2]
    cmp rax, rsi
    ja .oob
    movzx eax, word [rdi + rdx]
    xchg al, ah
    ret
.oob:
    xor eax, eax
    ret

_ttf_be32:
    cmp rdx, rsi
    jae .oob
    lea rax, [rdx + 4]
    cmp rax, rsi
    ja .oob
    mov eax, dword [rdi + rdx]
    bswap eax
    ret
.oob:
    xor eax, eax
    ret

// ----------------------------------------------------------------------------
// _ttf_parse_face(rdi=TtfFace*, rsi=data, rdx=size) -> eax=0 ok, -1 err
// ----------------------------------------------------------------------------
_ttf_parse_face:
    frame save rbx, rbp, r12, r13, r14, r15, locals(head_off: u32, hhea_off: u32, maxp_off: u32, cmap_off: u32, cmap_len: u32, sfnt_off: u32, num_tbls: u32, best_pri: u32), align 16
        mov rbx, rdi
        mov r12, rsi
        mov r13, rdx

        test rbx, rbx
        jz .fail
        test r12, r12
        jz .fail
        cmp r13, 64
        jb .fail

        mov rdi, rbx
        mov esi, TtfFace.SIZE
        call linux.mem_zero

        mov [rbx + TtfFace.data], r12
        mov [rbx + TtfFace.size], r13
        mov dword [rsp + frame.head_off], 0
        mov dword [rsp + frame.hhea_off], 0
        mov dword [rsp + frame.maxp_off], 0
        mov dword [rsp + frame.cmap_off], 0
        mov dword [rsp + frame.cmap_len], 0
        mov dword [rsp + frame.sfnt_off], 0

        // Check SFNT or TTC magic at offset 0
        mov rdi, r12
        mov rsi, r13
        xor edx, edx
        call _ttf_be32
        cmp eax, TAG_TTCF
        jne .check_sfnt

        // TrueType Collection: verify numFonts >= 1 and pick face 0 offset at +12
        mov rdi, r12
        mov rsi, r13
        mov edx, 8
        call _ttf_be32
        test eax, eax
        jz .fail
        mov rdi, r12
        mov rsi, r13
        mov edx, 12
        call _ttf_be32
        mov [rsp + frame.sfnt_off], eax
        mov rdi, r12
        mov rsi, r13
        mov edx, eax
        call _ttf_be32

    .check_sfnt:
        cmp eax, SFNT_TRUETYPE
        je .sfnt_ok
        cmp eax, SFNT_TRUE
        jne .fail
    .sfnt_ok:
        mov edx, [rsp + frame.sfnt_off]
        add edx, 4
        mov rdi, r12
        mov rsi, r13
        call _ttf_be16
        test eax, eax
        jz .fail
        cmp eax, 256
        ja .fail
        mov [rsp + frame.num_tbls], eax

        // Scan table records starting at sfnt_off + 12 (16 bytes each)
        mov r14d, [rsp + frame.sfnt_off]
        add r14d, 12
        xor r15d, r15d
    .tbl_lp:
        cmp r15d, [rsp + frame.num_tbls]
        jae .tbls_done
        lea eax, [r14d + 16]
        cmp rax, r13
        ja .fail

        mov rdi, r12
        mov rsi, r13
        mov edx, r14d
        call _ttf_be32
        mov ebp, eax                    // tag

        mov rdi, r12
        mov rsi, r13
        lea edx, [r14d + 8]
        call _ttf_be32
        mov r8d, eax                    // table offset

        mov rdi, r12
        mov rsi, r13
        lea edx, [r14d + 12]
        call _ttf_be32
        mov r9d, eax                    // table length

        mov eax, r8d
        mov ecx, r9d
        add rax, rcx
        cmp rax, r13
        ja .tbl_next

        cmp ebp, TAG_HEAD
        jne .chk_hhea
        mov [rsp + frame.head_off], r8d
        jmp .tbl_next
    .chk_hhea:
        cmp ebp, TAG_HHEA
        jne .chk_hmtx
        mov [rsp + frame.hhea_off], r8d
        jmp .tbl_next
    .chk_hmtx:
        cmp ebp, TAG_HMTX
        jne .chk_maxp
        mov [rbx + TtfFace.hmtx_off], r8d
        mov [rbx + TtfFace.hmtx_len], r9d
        jmp .tbl_next
    .chk_maxp:
        cmp ebp, TAG_MAXP
        jne .chk_cmap
        mov [rsp + frame.maxp_off], r8d
        jmp .tbl_next
    .chk_cmap:
        cmp ebp, TAG_CMAP
        jne .chk_loca
        mov [rsp + frame.cmap_off], r8d
        mov [rsp + frame.cmap_len], r9d
        jmp .tbl_next
    .chk_loca:
        cmp ebp, TAG_LOCA
        jne .chk_glyf
        mov [rbx + TtfFace.loca_off], r8d
        mov [rbx + TtfFace.loca_len], r9d
        jmp .tbl_next
    .chk_glyf:
        cmp ebp, TAG_GLYF
        jne .tbl_next
        mov [rbx + TtfFace.glyf_off], r8d
        mov [rbx + TtfFace.glyf_len], r9d

    .tbl_next:
        add r14d, 16
        add r15d, 1
        jmp .tbl_lp

    .tbls_done:
        cmp dword [rsp + frame.head_off], 0
        je .fail
        cmp dword [rsp + frame.hhea_off], 0
        je .fail
        cmp dword [rsp + frame.maxp_off], 0
        je .fail
        cmp dword [rsp + frame.cmap_off], 0
        je .fail
        cmp dword [rbx + TtfFace.hmtx_off], 0
        je .fail
        cmp dword [rbx + TtfFace.loca_off], 0
        je .fail
        cmp dword [rbx + TtfFace.glyf_off], 0
        je .fail

        // head: upem (+18), indexToLocFormat (+50)
        mov r14d, [rsp + frame.head_off]
        mov rdi, r12
        mov rsi, r13
        lea edx, [r14d + 18]
        call _ttf_be16
        cmp eax, 16
        jb .fail
        mov [rbx + TtfFace.upem], eax

        mov rdi, r12
        mov rsi, r13
        lea edx, [r14d + 50]
        call _ttf_be16
        cmp eax, 1
        ja .fail
        mov [rbx + TtfFace.loca_fmt], eax

        // maxp: numGlyphs (+4)
        mov r14d, [rsp + frame.maxp_off]
        mov rdi, r12
        mov rsi, r13
        lea edx, [r14d + 4]
        call _ttf_be16
        test eax, eax
        jz .fail
        mov [rbx + TtfFace.num_glyphs], eax

        // hhea: ascent (+4, i16), descent (+6, i16), numberOfHMetrics (+34, u16)
        mov r14d, [rsp + frame.hhea_off]
        mov rdi, r12
        mov rsi, r13
        lea edx, [r14d + 4]
        call _ttf_be16
        movsx eax, ax
        mov [rbx + TtfFace.ascent], eax

        mov rdi, r12
        mov rsi, r13
        lea edx, [r14d + 6]
        call _ttf_be16
        movsx eax, ax
        mov [rbx + TtfFace.descent], eax

        mov rdi, r12
        mov rsi, r13
        lea edx, [r14d + 34]
        call _ttf_be16
        test eax, eax
        jz .fail
        mov [rbx + TtfFace.num_hmetrics], eax

        // cmap: pick best Unicode subtable (format 4 or 12)
        mov r14d, [rsp + frame.cmap_off]
        mov rdi, r12
        mov rsi, r13
        lea edx, [r14d + 2]
        call _ttf_be16
        test eax, eax
        jz .fail
        cmp eax, 128
        jbe .cmap_cnt_ok
        mov eax, 128
    .cmap_cnt_ok:
        mov [rsp + frame.num_tbls], eax
        mov dword [rsp + frame.best_pri], 0

        lea ebp, [r14d + 4]
        xor r15d, r15d
    .cmap_lp:
        cmp r15d, [rsp + frame.num_tbls]
        jae .cmap_done

        mov rdi, r12
        mov rsi, r13
        mov edx, ebp
        call _ttf_be16
        mov r8d, eax                    // platformID

        mov rdi, r12
        mov rsi, r13
        lea edx, [ebp + 2]
        call _ttf_be16
        mov r9d, eax                    // encodingID

        mov rdi, r12
        mov rsi, r13
        lea edx, [ebp + 4]
        call _ttf_be32
        add eax, r14d
        mov r10d, eax                   // subtable offset

        mov rdi, r12
        mov rsi, r13
        mov edx, r10d
        call _ttf_be16
        mov r11d, eax                   // format

        cmp r11d, 4
        je .cmap_valid_fmt
        cmp r11d, 12
        jne .cmap_next
    .cmap_valid_fmt:
        mov ecx, 1
        cmp r8d, 3
        jne .chk_p0
        cmp r9d, 10
        jne .chk_p31
        mov ecx, 4
        jmp .chk_pri
    .chk_p31:
        cmp r9d, 1
        jne .chk_pri
        mov ecx, 3
        jmp .chk_pri
    .chk_p0:
        test r8d, r8d
        jnz .chk_pri
        mov ecx, 2
    .chk_pri:
        cmp ecx, [rsp + frame.best_pri]
        jbe .cmap_next
        mov [rsp + frame.best_pri], ecx
        mov [rbx + TtfFace.cmap_sub], r10d
        mov [rbx + TtfFace.cmap_fmt], r11d

    .cmap_next:
        add ebp, 8
        add r15d, 1
        jmp .cmap_lp

    .cmap_done:
        cmp dword [rsp + frame.best_pri], 0
        je .fail

        // Reference advance width from 'M' (fallback '0', fallback upem * 6 / 10)
        mov rdi, rbx
        mov esi, 'M'
        call _ttf_cmap_lookup
        test eax, eax
        jnz .got_ref_gid
        mov rdi, rbx
        mov esi, '0'
        call _ttf_cmap_lookup
    .got_ref_gid:
        mov ecx, [rbx + TtfFace.num_hmetrics]
        cmp eax, ecx
        jb .hm_idx_ok
        lea eax, [ecx - 1]
    .hm_idx_ok:
        shl eax, 2
        add eax, [rbx + TtfFace.hmtx_off]
        mov rdi, r12
        mov rsi, r13
        mov edx, eax
        call _ttf_be16
        test eax, eax
        jnz .adv_ok
        mov eax, [rbx + TtfFace.upem]
        imul eax, eax, 6
        xor edx, edx
        mov ecx, 10
        div ecx
    .adv_ok:
        mov [rbx + TtfFace.adv_w], eax

        // scale_q16 = min(4561305 / adv_w, 9437184 / line_h)
        // 4561305 = 8.7 * 8 * 65536; 9437184 = 18.0 * 8 * 65536
        mov ecx, eax
        mov eax, 4561305
        xor edx, edx
        div ecx
        mov r14d, eax                   // s1

        mov ecx, [rbx + TtfFace.ascent]
        sub ecx, [rbx + TtfFace.descent]
        cmp ecx, 16
        jge .lh_ok
        mov ecx, [rbx + TtfFace.upem]
        imul ecx, ecx, 13
        mov eax, ecx
        xor edx, edx
        mov ecx, 10
        div ecx
        mov ecx, eax
        mov eax, [rbx + TtfFace.upem]
        mov [rbx + TtfFace.ascent], eax
        sub eax, ecx
        mov [rbx + TtfFace.descent], eax
    .lh_ok:
        mov eax, 9437184
        xor edx, edx
        div ecx                         // s2
        cmp eax, r14d
        jbe .sc_picked
        mov eax, r14d
    .sc_picked:
        test eax, eax
        jz .fail
        mov [rbx + TtfFace.scale_q16], eax
        mov r15d, eax

        // x_off_fp = (TTF_SUB_W * 256 - ((adv_w * scale_q16) >> 8)) >> 1
        mov eax, [rbx + TtfFace.adv_w]
        imul rax, r15
        sar rax, 8
        mov edx, TTF_SUB_W * 256
        sub edx, eax
        sar edx, 1
        mov [rbx + TtfFace.x_off_fp], edx

        // y_base_fp = ((ascent * scale_q16) >> 8) + ((TTF_SUB_H * 256 - ((line_h * scale_q16) >> 8)) >> 1)
        movsxd rax, ecx
        imul rax, r15
        sar rax, 8
        mov edx, TTF_SUB_H * 256
        sub edx, eax
        jns .extra_ok
        xor edx, edx
    .extra_ok:
        sar edx, 1
        movsxd rax, dword [rbx + TtfFace.ascent]
        imul rax, r15
        sar rax, 8
        add eax, edx
        mov [rbx + TtfFace.y_base_fp], eax

        xor eax, eax
        jmp .done

    .fail:
        mov eax, -1
    .done:
    end
    ret

// ----------------------------------------------------------------------------
// _ttf_cmap_lookup(rdi=TtfFace*, esi=cp_u32) -> eax=glyph_id_u32
// ----------------------------------------------------------------------------
_ttf_cmap_lookup:
    frame save rbx, rbp, r12, r13, r14, r15, align 16
        mov rbx, rdi
        mov r12d, esi
        mov r13, [rbx + TtfFace.data]
        mov r14, [rbx + TtfFace.size]
        mov ebp, [rbx + TtfFace.cmap_sub]

        cmp dword [rbx + TtfFace.cmap_fmt], 12
        je .fmt12

        // Format 4
        cmp r12d, 0xFFFF
        ja .ret_zero
        mov rdi, r13
        mov rsi, r14
        lea edx, [ebp + 6]
        call _ttf_be16
        mov r15d, eax                   // segCountX2
        shr eax, 1
        test eax, eax
        jz .ret_zero

        xor ecx, ecx
    .f4_lp:
        cmp ecx, r15d
        jae .ret_zero
        lea edx, [ebp + 14]
        add edx, ecx
        mov rdi, r13
        mov rsi, r14
        call _ttf_be16
        cmp r12d, eax
        jbe .f4_found
        add ecx, 2
        jmp .f4_lp

    .f4_found:
        mov r8d, ecx
        lea edx, [ebp + 16]
        add edx, r15d
        add edx, r8d
        mov rdi, r13
        mov rsi, r14
        call _ttf_be16
        cmp r12d, eax
        jb .ret_zero
        mov r9d, eax                    // startCode

        lea edx, [ebp + 16]
        add edx, r15d
        add edx, r15d
        add edx, r8d
        mov rdi, r13
        mov rsi, r14
        call _ttf_be16
        mov r10d, eax                   // idDelta

        lea edx, [ebp + 16]
        lea eax, [r15d + r15d * 2]
        add edx, eax
        add edx, r8d
        mov r11d, edx
        mov rdi, r13
        mov rsi, r14
        call _ttf_be16
        test eax, eax
        jnz .f4_indirect

        lea eax, [r12d + r10d]
        and eax, 0xFFFF
        jmp .clamp_gid

    .f4_indirect:
        mov edx, r12d
        sub edx, r9d
        shl edx, 1
        add edx, eax
        add edx, r11d
        mov rdi, r13
        mov rsi, r14
        call _ttf_be16
        test eax, eax
        jz .ret_zero
        add eax, r10d
        and eax, 0xFFFF
        jmp .clamp_gid

        // Format 12
    .fmt12:
        mov rdi, r13
        mov rsi, r14
        lea edx, [ebp + 12]
        call _ttf_be32
        mov r15d, eax
        test r15d, r15d
        jz .ret_zero

        lea r8d, [ebp + 16]
        xor r9d, r9d
    .f12_lp:
        cmp r9d, r15d
        jae .ret_zero
        mov rdi, r13
        mov rsi, r14
        mov edx, r8d
        call _ttf_be32
        mov r10d, eax                   // startCharCode
        cmp r12d, r10d
        jb .ret_zero

        mov rdi, r13
        mov rsi, r14
        lea edx, [r8d + 4]
        call _ttf_be32                  // endCharCode
        cmp r12d, eax
        ja .f12_next

        mov rdi, r13
        mov rsi, r14
        lea edx, [r8d + 8]
        call _ttf_be32                  // startGlyphID
        sub r12d, r10d
        add eax, r12d
        jmp .clamp_gid

    .f12_next:
        add r8d, 12
        add r9d, 1
        jmp .f12_lp

    .clamp_gid:
        cmp eax, [rbx + TtfFace.num_glyphs]
        jb .done
    .ret_zero:
        xor eax, eax
    .done:
    end
    ret

// ----------------------------------------------------------------------------
// _ttf_glyph_range(rdi=TtfFace*, esi=gid_u32) -> rax=abs_off, edx=byte_len
// ----------------------------------------------------------------------------
_ttf_glyph_range:
    cmp esi, [rdi + TtfFace.num_glyphs]
    jae .empty
    mov r8, [rdi + TtfFace.data]
    mov rcx, [rdi + TtfFace.size]
    cmp dword [rdi + TtfFace.loca_fmt], 0
    jne .fmt1

    mov eax, esi
    shl eax, 1
    lea edx, [eax + 4]
    cmp edx, [rdi + TtfFace.loca_len]
    ja .empty
    add eax, [rdi + TtfFace.loca_off]
    movzx edx, word [r8 + rax]
    xchg dl, dh
    shl edx, 1
    movzx eax, word [r8 + rax + 2]
    xchg al, ah
    shl eax, 1
    jmp .have_offs

.fmt1:
    mov eax, esi
    shl eax, 2
    lea edx, [eax + 8]
    cmp edx, [rdi + TtfFace.loca_len]
    ja .empty
    add eax, [rdi + TtfFace.loca_off]
    mov edx, dword [r8 + rax]
    bswap edx
    mov eax, dword [r8 + rax + 4]
    bswap eax

.have_offs:
    cmp eax, edx
    jbe .empty
    cmp eax, [rdi + TtfFace.glyf_len]
    ja .empty
    sub eax, edx
    mov r8d, [rdi + TtfFace.glyf_off]
    add r8d, edx
    mov edx, eax
    mov eax, r8d
    lea r8, [rax + rdx]
    cmp r8, rcx
    ja .empty
    ret

.empty:
    xor eax, eax
    xor edx, edx
    ret

// ----------------------------------------------------------------------------
// _ttf_add_edge(rdi=TtfWork*, esi=ax_fp, edx=ay_fp, ecx=bx_fp, r8d=by_fp)
// ----------------------------------------------------------------------------
_ttf_add_edge:
    frame save rbx, r12, r13, r14, r15, align 16
        cmp edx, r8d
        je .done

        mov r9d, 1
        cmp edx, r8d
        jl .ordered
        mov r9d, -1
        xchg esi, ecx
        xchg edx, r8d
    .ordered:
        lea eax, [edx + 127]
        sar eax, 8
        test eax, eax
        jns .r0_lo
        xor eax, eax
    .r0_lo:
        cmp eax, TTF_SUB_H
        jge .done
        mov r10d, eax                   // r = r0

        lea eax, [r8d + 127]
        sar eax, 8
        cmp eax, TTF_SUB_H
        jle .r1_hi
        mov eax, TTF_SUB_H
    .r1_hi:
        cmp r10d, eax
        jge .done
        mov r11d, eax                   // r1

        mov r12d, ecx
        sub r12d, esi
        movsxd r12, r12d                // dx
        mov r13d, r8d
        sub r13d, edx
        movsxd r13, r13d                // dy (> 0)
        mov r14d, esi                   // ax
        mov r15d, edx                   // ay
        lea rbx, [rdi + TtfWork.wind]

    .row_lp:
        cmp r10d, r11d
        jge .done

        mov eax, r10d
        shl eax, 8
        add eax, 128
        sub eax, r15d
        movsxd rax, eax
        imul rax, r12
        cqo
        idiv r13
        add eax, r14d
        add eax, 128
        sar eax, 8
        test eax, eax
        jns .ix_lo
        xor eax, eax
    .ix_lo:
        cmp eax, TTF_SUB_W
        jle .ix_ok
        mov eax, TTF_SUB_W
    .ix_ok:
        mov ecx, r10d
        imul ecx, ecx, TTF_WIND_STRIDE
        add ecx, eax
        add byte [rbx + rcx], r9b

        add r10d, 1
        jmp .row_lp

    .done:
    end
    ret

// ----------------------------------------------------------------------------
// _ttf_add_quad(rdi=TtfWork*, esi=x0_fp, edx=y0_fp, ecx=cx_fp, r8d=cy_fp,
//               r9=(y1_fp<<32)|(x1_fp&0xFFFFFFFF))
// ----------------------------------------------------------------------------
_ttf_add_quad:
    frame save rbx, rbp, r12, r13, r14, r15, locals(x0: i32, y0: i32, cx: i32, cy: i32, x1: i32, y1: i32, px: i32, py: i32, k: i32), align 16
        mov rbx, rdi
        mov [rsp + frame.x0], esi
        mov [rsp + frame.y0], edx
        mov [rsp + frame.cx], ecx
        mov [rsp + frame.cy], r8d
        mov [rsp + frame.x1], r9d
        sar r9, 32
        mov [rsp + frame.y1], r9d
        mov [rsp + frame.px], esi
        mov [rsp + frame.py], edx
        mov dword [rsp + frame.k], 1

    .lp:
        mov r12d, [rsp + frame.k]
        cmp r12d, 8
        jg .done
        mov r13d, 8
        sub r13d, r12d                  // u = 8 - k

        mov r14d, r13d
        imul r14d, r13d                 // w0 = u^2
        mov r15d, r13d
        imul r15d, r12d
        shl r15d, 1                     // w1 = 2*u*k
        mov ebp, r12d
        imul ebp, r12d                  // w2 = k^2

        movsxd rax, dword [rsp + frame.x0]
        imul rax, r14
        movsxd rcx, dword [rsp + frame.cx]
        imul rcx, r15
        add rax, rcx
        movsxd rcx, dword [rsp + frame.x1]
        imul rcx, rbp
        add rax, rcx
        add rax, 32
        sar rax, 6
        mov r12d, eax                   // qx

        movsxd rax, dword [rsp + frame.y0]
        imul rax, r14
        movsxd rcx, dword [rsp + frame.cy]
        imul rcx, r15
        add rax, rcx
        movsxd rcx, dword [rsp + frame.y1]
        imul rcx, rbp
        add rax, rcx
        add rax, 32
        sar rax, 6
        mov r13d, eax                   // qy

        mov rdi, rbx
        mov esi, [rsp + frame.px]
        mov edx, [rsp + frame.py]
        mov ecx, r12d
        mov r8d, r13d
        call _ttf_add_edge

        mov [rsp + frame.px], r12d
        mov [rsp + frame.py], r13d
        add dword [rsp + frame.k], 1
        jmp .lp

    .done:
    end
    ret

// ----------------------------------------------------------------------------
// _ttf_raster_simple(rdi=TtfWork*, esi=glyph_off_u32, edx=glyph_len_u32,
//                    ecx=dx_fu_i32, r8d=dy_fu_i32)
// ----------------------------------------------------------------------------
_ttf_raster_simple:
    frame save rbx, rbp, r12, r13, r14, r15, locals(dx_fu: i32, dy_fu: i32, num_c: u32, num_pts: u32, end_off: u32, c_idx: u32, p_idx: u32, p_end: u32, sx: i32, sy: i32, cx: i32, cy: i32, has_off: u32, off_x: i32, off_y: i32), align 16
        mov rbx, rdi                    // TtfWork*
        mov r14d, esi                   // cur_off = glyph_off
        mov r15d, edx                   // glyph_len
        mov [rsp + frame.dx_fu], ecx
        mov [rsp + frame.dy_fu], r8d

        cmp r15d, 12
        jb .done
        lea eax, [r14d + r15d]
        mov [rsp + frame.end_off], eax

        mov r12, [rbx + TtfWork.face + TtfFace.data]
        mov r13, [rbx + TtfWork.face + TtfFace.size]

        // numberOfContours (i16 at glyph_off)
        mov rdi, r12
        mov rsi, r13
        mov edx, r14d
        call _ttf_be16
        movsx eax, ax
        cmp eax, 1
        jl .done
        cmp eax, TTF_MAX_CONTOURS
        jg .done
        mov [rsp + frame.num_c], eax

        // Skip 10-byte glyph header -> endPtsOfContours[num_c]
        add r14d, 10
        mov ecx, eax
        shl ecx, 1
        lea edx, [r14d + ecx + 2]
        cmp edx, [rsp + frame.end_off]
        ja .done

        xor r15d, r15d
    .ep_lp:
        cmp r15d, [rsp + frame.num_c]
        jae .ep_done
        mov rdi, r12
        mov rsi, r13
        mov edx, r14d
        call _ttf_be16
        mov word [rbx + TtfWork.end_pts + r15 * 2], ax
        add r14d, 2
        add r15d, 1
        jmp .ep_lp

    .ep_done:
        mov ecx, [rsp + frame.num_c]
        sub ecx, 1
        movzx eax, word [rbx + TtfWork.end_pts + rcx * 2]
        add eax, 1                      // num_pts = last_end_pt + 1
        cmp eax, 1
        jb .done
        cmp eax, TTF_MAX_PTS
        ja .done
        mov [rsp + frame.num_pts], eax

        // Skip instructions
        mov rdi, r12
        mov rsi, r13
        mov edx, r14d
        call _ttf_be16
        lea r14d, [r14d + eax + 2]
        cmp r14d, [rsp + frame.end_off]
        ja .done

        // Unpack num_pts flags into work.pt_flags
        xor r15d, r15d                  // p = 0
        mov ebp, [rsp + frame.end_off]
    .fl_lp:
        cmp r15d, [rsp + frame.num_pts]
        jae .unpack_x
        cmp r14d, ebp
        jae .done
        movzx eax, byte [r12 + r14]
        add r14d, 1
        mov byte [rbx + TtfWork.pt_flags + r15], al
        add r15d, 1
        test eax, GLYF_REPEAT
        jz .fl_lp
        cmp r14d, ebp
        jae .done
        movzx ecx, byte [r12 + r14]
        add r14d, 1
    .fl_rep:
        test ecx, ecx
        jz .fl_lp
        cmp r15d, [rsp + frame.num_pts]
        jae .unpack_x
        mov byte [rbx + TtfWork.pt_flags + r15], al
        add r15d, 1
        sub ecx, 1
        jmp .fl_rep

    .unpack_x:
        xor r15d, r15d                  // p = 0
        xor r8d, r8d                    // x_acc = 0
        mov r9d, [rbx + TtfWork.face + TtfFace.scale_q16]
        mov r10d, [rbx + TtfWork.face + TtfFace.x_off_fp]
        mov r11d, [rsp + frame.dx_fu]
    .x_lp:
        cmp r15d, [rsp + frame.num_pts]
        jae .unpack_y
        movzx ecx, byte [rbx + TtfWork.pt_flags + r15]
        test ecx, GLYF_X_SHORT
        jz .x_not_short
        cmp r14d, ebp
        jae .done
        movzx eax, byte [r12 + r14]
        add r14d, 1
        test ecx, GLYF_X_SAME_POS
        jnz .x_add
        neg eax
    .x_add:
        add r8d, eax
        jmp .x_store
    .x_not_short:
        test ecx, GLYF_X_SAME_POS
        jnz .x_store
        lea eax, [r14d + 2]
        cmp eax, ebp
        ja .done
        movzx eax, word [r12 + r14]
        xchg al, ah
        movsx eax, ax
        add r14d, 2
        add r8d, eax
    .x_store:
        // sx_fp = x_off_fp + (((x_acc + dx_fu) * scale_q16) >> 8)
        lea eax, [r8d + r11d]
        movsxd rax, eax
        imul rax, r9
        sar rax, 8
        add eax, r10d
        mov dword [rbx + TtfWork.pt_x + r15 * 4], eax
        add r15d, 1
        jmp .x_lp

    .unpack_y:
        xor r15d, r15d                  // p = 0
        xor r8d, r8d                    // y_acc = 0
        mov r9d, [rbx + TtfWork.face + TtfFace.scale_q16]
        mov r10d, [rbx + TtfWork.face + TtfFace.y_base_fp]
        mov r11d, [rsp + frame.dy_fu]
    .y_lp:
        cmp r15d, [rsp + frame.num_pts]
        jae .emit_contours
        movzx ecx, byte [rbx + TtfWork.pt_flags + r15]
        test ecx, GLYF_Y_SHORT
        jz .y_not_short
        cmp r14d, ebp
        jae .done
        movzx eax, byte [r12 + r14]
        add r14d, 1
        test ecx, GLYF_Y_SAME_POS
        jnz .y_add
        neg eax
    .y_add:
        add r8d, eax
        jmp .y_store
    .y_not_short:
        test ecx, GLYF_Y_SAME_POS
        jnz .y_store
        lea eax, [r14d + 2]
        cmp eax, ebp
        ja .done
        movzx eax, word [r12 + r14]
        xchg al, ah
        movsx eax, ax
        add r14d, 2
        add r8d, eax
    .y_store:
        // sy_fp = y_base_fp - (((y_acc + dy_fu) * scale_q16) >> 8)
        lea eax, [r8d + r11d]
        movsxd rax, eax
        imul rax, r9
        sar rax, 8
        mov edx, r10d
        sub edx, eax
        mov dword [rbx + TtfWork.pt_y + r15 * 4], edx
        add r15d, 1
        jmp .y_lp

    .emit_contours:
        mov dword [rsp + frame.c_idx], 0
    .c_lp:
        mov eax, [rsp + frame.c_idx]
        cmp eax, [rsp + frame.num_c]
        jae .done

        // p_start = (c == 0) ? 0 : end_pts[c-1] + 1
        xor r14d, r14d
        test eax, eax
        jz .ps_ok
        lea ecx, [eax - 1]
        movzx r14d, word [rbx + TtfWork.end_pts + rcx * 2]
        add r14d, 1
    .ps_ok:
        movzx r15d, word [rbx + TtfWork.end_pts + rax * 2]
        cmp r14d, r15d
        jae .c_next                     // need >= 2 points
        cmp r15d, [rsp + frame.num_pts]
        jae .done

        mov dword [rsp + frame.has_off], 0

        // Determine ON-curve start point (sx, sy) and iteration range [p_idx..p_end]
        test byte [rbx + TtfWork.pt_flags + r14], GLYF_ON_CURVE
        jz .start_off

        // First point is ON-curve
        mov eax, [rbx + TtfWork.pt_x + r14 * 4]
        mov [rsp + frame.sx], eax
        mov [rsp + frame.cx], eax
        mov eax, [rbx + TtfWork.pt_y + r14 * 4]
        mov [rsp + frame.sy], eax
        mov [rsp + frame.cy], eax
        lea eax, [r14d + 1]
        mov [rsp + frame.p_idx], eax
        mov [rsp + frame.p_end], r15d
        jmp .pt_lp

    .start_off:
        test byte [rbx + TtfWork.pt_flags + r15], GLYF_ON_CURVE
        jz .both_off

        // Last point is ON-curve: start at p_end, walk p_start..p_end-1
        mov eax, [rbx + TtfWork.pt_x + r15 * 4]
        mov [rsp + frame.sx], eax
        mov [rsp + frame.cx], eax
        mov eax, [rbx + TtfWork.pt_y + r15 * 4]
        mov [rsp + frame.sy], eax
        mov [rsp + frame.cy], eax
        mov [rsp + frame.p_idx], r14d
        lea eax, [r15d - 1]
        mov [rsp + frame.p_end], eax
        jmp .pt_lp

    .both_off:
        // Both first and last are OFF-curve: start at midpoint(p_end, p_start)
        mov eax, [rbx + TtfWork.pt_x + r14 * 4]
        add eax, [rbx + TtfWork.pt_x + r15 * 4]
        sar eax, 1
        mov [rsp + frame.sx], eax
        mov [rsp + frame.cx], eax
        mov eax, [rbx + TtfWork.pt_y + r14 * 4]
        add eax, [rbx + TtfWork.pt_y + r15 * 4]
        sar eax, 1
        mov [rsp + frame.sy], eax
        mov [rsp + frame.cy], eax
        mov [rsp + frame.p_idx], r14d
        mov [rsp + frame.p_end], r15d

    .pt_lp:
        mov r14d, [rsp + frame.p_idx]
        cmp r14d, [rsp + frame.p_end]
        jg .close_contour

        mov r12d, [rbx + TtfWork.pt_x + r14 * 4]    // px
        mov r13d, [rbx + TtfWork.pt_y + r14 * 4]    // py
        test byte [rbx + TtfWork.pt_flags + r14], GLYF_ON_CURVE
        jz .pt_is_off

        // Point is ON-curve
        cmp dword [rsp + frame.has_off], 0
        je .on_line
        mov dword [rsp + frame.has_off], 0
        mov rdi, rbx
        mov esi, [rsp + frame.cx]
        mov edx, [rsp + frame.cy]
        mov ecx, [rsp + frame.off_x]
        mov r8d, [rsp + frame.off_y]
        mov r9d, r13d
        shl r9, 32
        mov eax, r12d
        or r9, rax
        call _ttf_add_quad
        jmp .set_cur
    .on_line:
        mov rdi, rbx
        mov esi, [rsp + frame.cx]
        mov edx, [rsp + frame.cy]
        mov ecx, r12d
        mov r8d, r13d
        call _ttf_add_edge
    .set_cur:
        mov [rsp + frame.cx], r12d
        mov [rsp + frame.cy], r13d
        jmp .pt_next

    .pt_is_off:
        cmp dword [rsp + frame.has_off], 0
        je .store_off
        // Consecutive OFF-curve -> implied midpoint
        mov ebp, [rsp + frame.off_x]
        add ebp, r12d
        sar ebp, 1                      // mx
        mov r15d, [rsp + frame.off_y]
        add r15d, r13d
        sar r15d, 1                     // my

        mov rdi, rbx
        mov esi, [rsp + frame.cx]
        mov edx, [rsp + frame.cy]
        mov ecx, [rsp + frame.off_x]
        mov r8d, [rsp + frame.off_y]
        mov r9d, r15d
        shl r9, 32
        mov eax, ebp
        or r9, rax
        call _ttf_add_quad

        mov [rsp + frame.cx], ebp
        mov [rsp + frame.cy], r15d

    .store_off:
        mov dword [rsp + frame.has_off], 1
        mov [rsp + frame.off_x], r12d
        mov [rsp + frame.off_y], r13d

    .pt_next:
        add dword [rsp + frame.p_idx], 1
        jmp .pt_lp

    .close_contour:
        cmp dword [rsp + frame.has_off], 0
        je .close_line
        mov rdi, rbx
        mov esi, [rsp + frame.cx]
        mov edx, [rsp + frame.cy]
        mov ecx, [rsp + frame.off_x]
        mov r8d, [rsp + frame.off_y]
        mov r9d, [rsp + frame.sy]
        shl r9, 32
        mov eax, [rsp + frame.sx]
        or r9, rax
        call _ttf_add_quad
        jmp .c_next

    .close_line:
        mov rdi, rbx
        mov esi, [rsp + frame.cx]
        mov edx, [rsp + frame.cy]
        mov ecx, [rsp + frame.sx]
        mov r8d, [rsp + frame.sy]
        call _ttf_add_edge

    .c_next:
        add dword [rsp + frame.c_idx], 1
        jmp .c_lp

    .done:
    end
    ret

// ----------------------------------------------------------------------------
// _ttf_raster_glyph(rdi=TtfWork*, esi=gid_u32, rdx=out_glyph_u8_162)
// Rasterizes a simple or composite glyph into 9x18 8-bit AA coverage bytes.
// ----------------------------------------------------------------------------
_ttf_raster_glyph:
    frame save rbx, rbp, r12, r13, r14, r15, locals(out_ptr: u64, cur_off: u32, end_off: u32, cflags: u32, comp_cnt: u32), align 16
        mov rbx, rdi                    // TtfWork*
        mov r12d, esi                   // gid
        mov [rsp + frame.out_ptr], rdx

        // Zero output glyph (162 bytes)
        mov rdi, rdx
        mov esi, abi.FONT_GLYPH_BYTES
        call linux.mem_zero

        // Look up glyph range
        lea rdi, [rbx + TtfWork.face]
        mov esi, r12d
        call _ttf_glyph_range
        cmp edx, 10
        jb .done
        mov r14d, eax                   // glyph_off
        mov r15d, edx                   // glyph_len

        // Zero winding buffer & pixel counters
        lea rdi, [rbx + TtfWork.wind]
        mov esi, TTF_WIND_BYTES
        call linux.mem_zero
        lea rdi, [rbx + TtfWork.px_cnt]
        mov esi, abi.FONT_GLYPH_BYTES * 2
        call linux.mem_zero

        // Read numberOfContours
        mov rdi, [rbx + TtfWork.face + TtfFace.data]
        mov rsi, [rbx + TtfWork.face + TtfFace.size]
        mov edx, r14d
        call _ttf_be16
        movsx eax, ax
        test eax, eax
        jz .done
        js .do_composite

        // Simple glyph
        mov rdi, rbx
        mov esi, r14d
        mov edx, r15d
        xor ecx, ecx
        xor r8d, r8d
        call _ttf_raster_simple
        jmp .resolve_wind

    .do_composite:
        lea eax, [r14d + 10]
        mov [rsp + frame.cur_off], eax
        lea eax, [r14d + r15d]
        mov [rsp + frame.end_off], eax
        mov dword [rsp + frame.comp_cnt], 0
        mov r12, [rbx + TtfWork.face + TtfFace.data]
        mov r13, [rbx + TtfWork.face + TtfFace.size]

    .comp_lp:
        cmp dword [rsp + frame.comp_cnt], 16
        jae .resolve_wind
        mov r14d, [rsp + frame.cur_off]
        lea eax, [r14d + 4]
        cmp eax, [rsp + frame.end_off]
        ja .resolve_wind

        mov rdi, r12
        mov rsi, r13
        mov edx, r14d
        call _ttf_be16
        mov [rsp + frame.cflags], eax

        mov rdi, r12
        mov rsi, r13
        lea edx, [r14d + 2]
        call _ttf_be16
        mov ebp, eax                    // comp_gid
        add r14d, 4

        // Read arg1, arg2
        xor r8d, r8d                    // dx
        xor r9d, r9d                    // dy
        test dword [rsp + frame.cflags], COMP_ARG_WORDS
        jz .comp_arg_bytes
        lea eax, [r14d + 4]
        cmp eax, [rsp + frame.end_off]
        ja .resolve_wind
        mov rdi, r12
        mov rsi, r13
        mov edx, r14d
        call _ttf_be16
        movsx r8d, ax
        mov rdi, r12
        mov rsi, r13
        lea edx, [r14d + 2]
        call _ttf_be16
        movsx r9d, ax
        add r14d, 4
        jmp .comp_args_done

    .comp_arg_bytes:
        lea eax, [r14d + 2]
        cmp eax, [rsp + frame.end_off]
        ja .resolve_wind
        movsx r8d, byte [r12 + r14]
        movsx r9d, byte [r12 + r14 + 1]
        add r14d, 2

    .comp_args_done:
        test dword [rsp + frame.cflags], COMP_ARGS_XY
        jnz .comp_skip_xform
        xor r8d, r8d
        xor r9d, r9d

    .comp_skip_xform:
        mov eax, [rsp + frame.cflags]
        test eax, COMP_SCALE
        jz .chk_xys
        add r14d, 2
        jmp .comp_adv
    .chk_xys:
        test eax, COMP_XY_SCALE
        jz .chk_2x2
        add r14d, 4
        jmp .comp_adv
    .chk_2x2:
        test eax, COMP_2X2
        jz .comp_adv
        add r14d, 8

    .comp_adv:
        mov [rsp + frame.cur_off], r14d

        // Rasterize simple component with (r8d=dx, r9d=dy)
        mov r14d, r8d
        mov r15d, r9d
        lea rdi, [rbx + TtfWork.face]
        mov esi, ebp
        call _ttf_glyph_range
        cmp edx, 10
        jb .comp_next
        mov rdi, rbx
        mov esi, eax
        // edx already = len
        mov ecx, r14d
        mov r8d, r15d
        call _ttf_raster_simple

    .comp_next:
        add dword [rsp + frame.comp_cnt], 1
        test dword [rsp + frame.cflags], COMP_MORE
        jnz .comp_lp

    .resolve_wind:
        // Prefix-sum each of 144 sub-rows (72 subpixels) into px_cnt[9*18]
        lea r8, [rbx + TtfWork.wind]
        lea r9, [rbx + TtfWork.px_cnt]
        xor r10d, r10d                  // r = 0..143
    .rw_y:
        cmp r10d, TTF_SUB_H
        jae .pack_cov

        mov eax, r10d
        shr eax, 3                      // py = r >> 3
        imul eax, eax, abi.GLYPH_W      // row_base = py * 9
        xor edx, edx                    // winding = 0
        xor ecx, ecx                    // sx = 0..71
    .rw_x:
        cmp ecx, TTF_SUB_W
        jae .rw_ynext
        movsx r11d, byte [r8 + rcx]
        add edx, r11d
        test edx, edx
        jz .rw_xnext
        mov r11d, ecx
        shr r11d, 3                     // px = sx >> 3
        add r11d, eax
        add word [r9 + r11 * 2], 1
    .rw_xnext:
        add ecx, 1
        jmp .rw_x
    .rw_ynext:
        add r8, TTF_WIND_STRIDE
        add r10d, 1
        jmp .rw_y

    .pack_cov:
        mov r8, [rsp + frame.out_ptr]
        xor ecx, ecx
    .pk_lp:
        cmp ecx, abi.FONT_GLYPH_BYTES
        jae .done
        movzx eax, word [r9 + rcx * 2]
        imul eax, eax, 255
        add eax, 32
        shr eax, 6                      // divide by 64 (8*8)
        cmp eax, 255
        jbe .pk_ok
        mov eax, 255
    .pk_ok:
        mov byte [r8 + rcx], al
        add ecx, 1
        jmp .pk_lp

    .done:
    end
    ret

// ----------------------------------------------------------------------------
// ttf_rasterize_mem(rdi=ttf_bytes, rsi=ttf_size, rdx=out_atlas_15390) -> rax=0 ok, -1 err
// Parses an in-memory TTF/TTC buffer and rasterizes ASCII 0x20..0x7E into 9x18 atlas.
// ----------------------------------------------------------------------------
ttf_rasterize_mem:
    frame save rbx, r12, r13, r14, r15, align 16
        mov r12, rdi                    // data
        mov r13, rsi                    // size
        mov r14, rdx                    // out_atlas

        test r12, r12
        jz .ret_err
        test r14, r14
        jz .ret_err
        cmp r13, 64
        jb .ret_err

        // Allocate temporary TtfWork via mmap_anon
        mov edi, TtfWork.SIZE
        call linux.sys_mmap_anon
        test rax, rax
        js .ret_err
        mov rbx, rax                    // TtfWork*

        lea rdi, [rbx + TtfWork.face]
        mov rsi, r12
        mov rdx, r13
        call _ttf_parse_face
        test eax, eax
        js .fail_free

        // Sanity-check that ASCII letters exist ('A' maps to gid != 0)
        lea rdi, [rbx + TtfWork.face]
        mov esi, 'A'
        call _ttf_cmap_lookup
        test eax, eax
        jz .fail_free

        // Rasterize all 95 printable ASCII glyphs 0x20..0x7E
        xor r15d, r15d                  // i = 0..94
    .g_lp:
        cmp r15d, abi.FONT_ATLAS_GLYPHS
        jae .ok_free
        lea rdi, [rbx + TtfWork.face]
        lea esi, [r15d + 0x20]
        call _ttf_cmap_lookup           // eax = gid

        mov edx, r15d
        imul edx, edx, abi.FONT_GLYPH_BYTES
        lea rdx, [r14 + rdx]
        mov rdi, rbx
        mov esi, eax
        call _ttf_raster_glyph

        add r15d, 1
        jmp .g_lp

    .ok_free:
        mov rdi, rbx
        mov esi, TtfWork.SIZE
        call linux.sys_munmap
        xor eax, eax
        jmp .done

    .fail_free:
        mov rdi, rbx
        mov esi, TtfWork.SIZE
        call linux.sys_munmap
    .ret_err:
        mov eax, -1
    .done:
    end
    ret

// ----------------------------------------------------------------------------
// ttf_load_file(rdi=path_cstr, rsi=out_atlas_15390) -> rax=0 ok, -1 err
// Opens a .ttf/.ttc file, mmaps read-only, rasterizes ASCII atlas, cleans up.
// ----------------------------------------------------------------------------
ttf_load_file:
    frame save rbx, r12, r13, r14, align 16
        mov r12, rsi                    // out_atlas
        test rdi, rdi
        jz .ret_err
        test r12, r12
        jz .ret_err

        // openat(AT_FDCWD, path, O_RDONLY | O_CLOEXEC, 0)
        mov rsi, rdi
        mov edi, abi.AT_FDCWD
        mov edx, abi.O_RDONLY | abi.O_CLOEXEC
        xor ecx, ecx
        call linux.sys_openat
        test rax, rax
        js .ret_err
        mov ebx, eax                    // fd

        // lseek(fd, 0, SEEK_END) -> file size
        mov edi, ebx
        xor esi, esi
        mov edx, abi.SEEK_END
        call linux.sys_lseek
        cmp rax, 64
        jl .fail_close
        cmp rax, TTF_MAX_FILE_SZ
        jg .fail_close
        mov r13, rax                    // file_size

        // mmap(0, file_size, PROT_READ, MAP_PRIVATE, fd, 0)
        xor edi, edi
        mov rsi, r13
        mov edx, abi.PROT_READ
        mov ecx, abi.MAP_PRIVATE
        mov r8d, ebx
        xor r9d, r9d
        call linux.sys_mmap
        test rax, rax
        js .fail_close
        mov r14, rax                    // mapped ptr

        // Close fd immediately (mapping keeps file alive)
        mov edi, ebx
        call linux.sys_close
        mov ebx, -1

        // Parse & rasterize
        mov rdi, r14
        mov rsi, r13
        mov rdx, r12
        call ttf_rasterize_mem
        mov r12d, eax                   // save rc

        mov rdi, r14
        mov rsi, r13
        call linux.sys_munmap
        mov eax, r12d
        jmp .done

    .fail_close:
        mov edi, ebx
        call linux.sys_close
    .ret_err:
        mov eax, -1
    .done:
    end
    ret

// ----------------------------------------------------------------------------
// ttf_load_font_pair(rdi=reg_path_cstr, rsi=bold_path_or_null, rdx=abi.FontAtlas*) -> rax=0 ok, -1 err
// Loads Regular TTF into atlas.regular; loads Bold TTF into atlas.bold if
// bold_path is provided and distinct (and succeeds), otherwise synthesizes crisp Bold.
// Sets atlas.loaded = 1 on success.
// ----------------------------------------------------------------------------
ttf_load_font_pair:
    frame save rbx, r12, r13, align 16
        mov r12, rdi                    // reg_path
        mov r13, rsi                    // bold_path
        mov rbx, rdx                    // FontAtlas*

        test r12, r12
        jz .ret_err
        test rbx, rbx
        jz .ret_err

        mov dword [rbx + abi.FontAtlas.loaded], 0

        mov rdi, r12
        lea rsi, [rbx + abi.FontAtlas.regular]
        call ttf_load_file
        test eax, eax
        js .ret_err

        // Try loading dedicated Bold face if bold_path != 0 and != reg_path
        test r13, r13
        jz .synth_bold
        cmp byte [r13], 0
        je .synth_bold
        mov rdi, r12
        mov rsi, r13
        call linux.cstr_eq
        test eax, eax
        jnz .synth_bold

        mov rdi, r13
        lea rsi, [rbx + abi.FontAtlas.bold]
        call ttf_load_file
        test eax, eax
        jz .mark_loaded

    .synth_bold:
        mov rdi, rbx
        call font.font_synthesize_bold

    .mark_loaded:
        mov dword [rbx + abi.FontAtlas.loaded], 1
        xor eax, eax
        jmp .done

    .ret_err:
        mov eax, -1
    .done:
    end
    ret

end
