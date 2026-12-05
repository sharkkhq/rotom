// src/win32_font.asm — Windows System Monospace Font Loader (Cascadia Mono / Consolas / Lucida Console)
// Target: aapcs64 (Windows 11 ARM64).
// Reads .ttf/.ttc files via Win32 CreateFileA/ReadFile and rasterizes via ttf.ttf_rasterize_mem_work.

import "std/gfx/ttf.asm" as sttf
import "../abi.asm" as abi
import "../linux.asm" as linux
import "../font.asm" as font
import "../ttf.asm" as ttf
import "api.asm" as w32

region text, align=16

// _win_load_ttf_file(x0=path_cstr, x1=out_atlas_15390, x2=abi.FontAtlas*_for_sttf_or_0) -> w0=0 ok, -1 err
align 4
_win_load_ttf_file:
    stp  x29, x30, [sp, -96]!
    mov  x29, sp
    stp  x19, x20, [sp, 16]
    stp  x21, x22, [sp, 32]
    stp  x23, x24, [sp, 48]
    str  x25, [sp, 64]

    mov  x19, x1                        // out_atlas
    mov  x25, x2                        // FontAtlas* (if non-zero, also init std/gfx/ttf.asm TtfFont!)
    cbz  x0, .ret_err
    cbz  x19, .ret_err

    // CreateFileA(path, GENERIC_READ, FILE_SHARE_READ, NULL, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, NULL)
    mov  x1, w32.WIN_GENERIC_READ
    mov  x2, w32.WIN_FILE_SHARE_READ
    mov  x3, 0
    mov  x4, w32.WIN_OPEN_EXISTING
    mov  x5, w32.WIN_FILE_ATTR_NORMAL
    mov  x6, 0
    bl   w32.k32_CreateFileA
    cmp  x0, w32.WIN_INVALID_HANDLE
    b.eq .ret_err
    mov  x20, x0                        // hFile

    // GetFileSizeEx(hFile, &size)
    add  x1, sp, 80
    bl   w32.k32_GetFileSizeEx
    cbz  w0, .fail_close
    ldr  x21, [sp, 80]                  // file_size
    cmp  x21, 64
    b.lt .fail_close
    movi x9, ttf.TTF_MAX_FILE_SZ
    cmp  x21, x9
    b.gt .fail_close

    // Allocate file buffer + TtfWork via VirtualAlloc
    mov  x0, x21
    bl   w32.win_mmap_anon
    cmp  x0, 0
    b.lt .fail_close
    mov  x22, x0                        // file_buf

    // ReadFile loop until full file read
    mov  x23, 0                         // total_read
.rd_lp:
    cmp  x23, x21
    b.hs .rd_done
    mov  x0, x20
    add  x1, x22, x23
    sub  x2, x21, x23
    movi x9, 0x1000000
    cmp  x2, x9
    b.ls .rd_c_ok
    mov  x2, x9
.rd_c_ok:
    add  x3, sp, 80
    str  wzr, [sp, 80]
    mov  x4, 0
    bl   w32.k32_ReadFile
    cbz  w0, .fail_free_buf
    ldr  w9, [sp, 80]
    cbz  w9, .rd_done
    add  x23, x23, x9
    b    .rd_lp

.rd_done:
    mov  x0, x20
    bl   w32.k32_CloseHandle
    mov  x20, w32.WIN_INVALID_HANDLE

    cmp  x23, x21
    b.lo .fail_free_buf

    // Allocate TtfWork
    movi x0, ttf.TtfWork.SIZE
    bl   w32.win_mmap_anon
    cmp  x0, 0
    b.lt .fail_free_buf
    mov  x24, x0                        // TtfWork*

    // Rasterize 9x18 fallback atlas
    mov  x0, x22
    mov  x1, x21
    mov  x2, x19
    mov  x3, x24
    bl   ttf.ttf_rasterize_mem_work
    mov  w19, w0                        // save rc

    mov  x0, x24
    mov  x1, 0
    bl   w32.win_munmap

    // If regular face (x25 != 0) and rasterize succeeded, also initialize native-DPI std/gfx/ttf.asm!
    cbnz w19, .free_file_buf
    cbz  x25, .free_file_buf

    movi x0, 96 + sttf.TTF_WORKSPACE_SZ // +0..87 TtfFont, +96.. workspace
    bl   w32.win_mmap_anon
    cmp  x0, 0
    b.lt .free_file_buf
    mov  x24, x0                        // TtfFont*

    mov  x0, x24
    mov  x1, x22                        // persistent TTF file bytes
    mov  x2, x21                        // file_size
    add  x3, x24, 96                    // workspace
    movi x4, sttf.TTF_WORKSPACE_SZ
    bl   sttf.ttf_init_checked
    cbz  w0, .free_sttf_and_file

    // Success! Keep file_buf + TtfFont alive in FontAtlas.ttf_font
    movi x9, abi.FontAtlas.ttf_font
    str  x24, [x25, x9]
    mov  x0, 0
    b    .done

.free_sttf_and_file:
    mov  x0, x24
    mov  x1, 0
    bl   w32.win_munmap
.free_file_buf:
    mov  x0, x22
    mov  x1, 0
    bl   w32.win_munmap

    sxtw x0, w19
    b    .done

.fail_free_buf:
    mov  x0, x22
    mov  x1, 0
    bl   w32.win_munmap
.fail_close:
    cmp  x20, w32.WIN_INVALID_HANDLE
    b.eq .ret_err
    mov  x0, x20
    bl   w32.k32_CloseHandle
.ret_err:
    mov  x0, -1
.done:
    ldr  x25, [sp, 64]
    ldp  x23, x24, [sp, 48]
    ldp  x21, x22, [sp, 32]
    ldp  x19, x20, [sp, 16]
    ldp  x29, x30, [sp], 96
    ret

// _win_load_pair(x0=reg_path, x1=bold_path_or_0, x2=abi.FontAtlas*) -> x0=0 ok, -1 err
align 4
_win_load_pair:
    stp  x29, x30, [sp, -48]!
    mov  x29, sp
    stp  x19, x20, [sp, 16]
    str  x21, [sp, 32]

    mov  x19, x2                        // FontAtlas*
    mov  x20, x1                        // bold_path
    movi x9, abi.FontAtlas.loaded
    str  wzr, [x19, x9]

    add  x1, x19, abi.FontAtlas.regular
    mov  x2, x19
    bl   _win_load_ttf_file
    cmp  w0, 0
    b.lt .ret_err

    cbz  x20, .synth
    mov  x0, x20
    movi x9, abi.FontAtlas.bold
    add  x1, x19, x9
    mov  x2, 0
    bl   _win_load_ttf_file
    cmp  w0, 0
    b.eq .ok

.synth:
    mov  x0, x19
    bl   font.font_synthesize_bold

.ok:
    mov  w9, 1
    movi x10, abi.FontAtlas.loaded
    str  w9, [x19, x10]
    mov  x0, 0
    b    .done

.ret_err:
    mov  x0, -1
.done:
    ldr  x21, [sp, 32]
    ldp  x19, x20, [sp, 16]
    ldp  x29, x30, [sp], 48
    ret

// _win_load_ui_ttf(x0=path_cstr, x1=abi.FontAtlas*) -> w0=0 ok, -1 err
// Loads proportional system UI font (Segoe UI) into FontAtlas.ui_ttf via std/gfx/ttf.asm.
align 4
_win_load_ui_ttf:
    stp  x29, x30, [sp, -96]!
    mov  x29, sp
    stp  x19, x20, [sp, 16]
    stp  x21, x22, [sp, 32]
    stp  x23, x24, [sp, 48]

    mov  x19, x1                        // FontAtlas*
    cbz  x0, .ui_err
    cbz  x19, .ui_err

    mov  x1, w32.WIN_GENERIC_READ
    mov  x2, w32.WIN_FILE_SHARE_READ
    mov  x3, 0
    mov  x4, w32.WIN_OPEN_EXISTING
    mov  x5, w32.WIN_FILE_ATTR_NORMAL
    mov  x6, 0
    bl   w32.k32_CreateFileA
    cmp  x0, w32.WIN_INVALID_HANDLE
    b.eq .ui_err
    mov  x20, x0                        // hFile

    add  x1, sp, 80
    bl   w32.k32_GetFileSizeEx
    cbz  w0, .ui_close
    ldr  x21, [sp, 80]                  // file_size
    cmp  x21, 64
    b.lt .ui_close
    movi x9, ttf.TTF_MAX_FILE_SZ
    cmp  x21, x9
    b.gt .ui_close

    mov  x0, x21
    bl   w32.win_mmap_anon
    cmp  x0, 0
    b.lt .ui_close
    mov  x22, x0                        // file_buf

    mov  x23, 0
.ui_rd:
    cmp  x23, x21
    b.hs .ui_rd_done
    mov  x0, x20
    add  x1, x22, x23
    sub  x2, x21, x23
    movi x9, 0x1000000
    cmp  x2, x9
    b.ls .ui_c_ok
    mov  x2, x9
.ui_c_ok:
    add  x3, sp, 80
    str  wzr, [sp, 80]
    mov  x4, 0
    bl   w32.k32_ReadFile
    cbz  w0, .ui_free_buf
    ldr  w9, [sp, 80]
    cbz  w9, .ui_rd_done
    add  x23, x23, x9
    b    .ui_rd

.ui_rd_done:
    mov  x0, x20
    bl   w32.k32_CloseHandle
    mov  x20, w32.WIN_INVALID_HANDLE
    cmp  x23, x21
    b.lo .ui_free_buf

    movi x0, 96 + sttf.TTF_WORKSPACE_SZ
    bl   w32.win_mmap_anon
    cmp  x0, 0
    b.lt .ui_free_buf
    mov  x24, x0                        // TtfFont*

    mov  x0, x24
    mov  x1, x22
    mov  x2, x21
    add  x3, x24, 96
    movi x4, sttf.TTF_WORKSPACE_SZ
    bl   sttf.ttf_init_checked
    cbz  w0, .ui_free_all

    movi x9, abi.FontAtlas.ui_ttf
    str  x24, [x19, x9]
    mov  x0, 0
    b    .ui_done

.ui_free_all:
    mov  x0, x24
    mov  x1, 0
    bl   w32.win_munmap
.ui_free_buf:
    mov  x0, x22
    mov  x1, 0
    bl   w32.win_munmap
.ui_close:
    cmp  x20, w32.WIN_INVALID_HANDLE
    b.eq .ui_err
    mov  x0, x20
    bl   w32.k32_CloseHandle
.ui_err:
    mov  x0, -1
.ui_done:
    ldp  x23, x24, [sp, 48]
    ldp  x21, x22, [sp, 32]
    ldp  x19, x20, [sp, 16]
    ldp  x29, x30, [sp], 96
    ret

// win_font_discover_and_load(x0=abi.FontAtlas*, x1=opt_font_cstr_or_0) -> x0=0 loaded, -1 builtin fallback
align 4
win_font_discover_and_load:
    stp  x29, x30, [sp, -32]!
    mov  x29, sp
    stp  x19, x20, [sp, 16]

    mov  x19, x0                        // FontAtlas*
    mov  x20, x1                        // opt_font
    movi x9, abi.FontAtlas.loaded
    str  wzr, [x19, x9]

    // 0. Load Windows proportional system UI font (Segoe UI, fallback Arial) into FontAtlas.ui_ttf
    addr x0, s_segoeui
    mov  x1, x19
    bl   _win_load_ui_ttf
    cbz  w0, .load_mono
    addr x0, s_arial
    mov  x1, x19
    bl   _win_load_ui_ttf

.load_mono:

    // 1. Explicit --font override
    cbz  x20, .auto
    ldrb w9, [x20]
    cbz  w9, .auto

    mov  x0, x20
    addr x1, s_builtin
    bl   linux.cstr_eq
    cbnz w0, .ret_err                   // --font builtin

    mov  x0, x20
    mov  x1, 0
    mov  x2, x19
    bl   _win_load_pair
    b    .done

.auto:
    // 2. Windows 11 default monospace: Cascadia Mono
    addr x0, s_cascadia
    mov  x1, 0
    mov  x2, x19
    bl   _win_load_pair
    cbz  w0, .done

    // 3. Consolas Regular + Bold
    addr x0, s_consola
    addr x1, s_consolab
    mov  x2, x19
    bl   _win_load_pair
    cbz  w0, .done

    // 4. Lucida Console
    addr x0, s_lucon
    mov  x1, 0
    mov  x2, x19
    bl   _win_load_pair
    cbz  w0, .done

    // 5. Courier New Regular + Bold
    addr x0, s_cour
    addr x1, s_courbd
    mov  x2, x19
    bl   _win_load_pair
    b    .done

.ret_err:
    mov  x0, -1
.done:
    ldp  x19, x20, [sp, 16]
    ldp  x29, x30, [sp], 32
    ret

// _win_font_add_if_exists(x0=FontCatalog*, x1=name_cstr, x2=path_cstr) -> w0=1 added, 0 skipped
// Adds entry if catalog->count < FONT_CATALOG_MAX and (path[0]==0 or GetFileAttributesA(path) != -1).
align 4
_win_font_add_if_exists:
    stp  x29, x30, [sp, -64]!
    mov  x29, sp
    stp  x19, x20, [sp, 16]
    stp  x21, x22, [sp, 32]

    mov  x19, x0                        // FontCatalog*
    mov  x20, x1                        // name
    mov  x21, x2                        // path

    ldr  w9, [x19, abi.FontCatalog.count]
    cmp  w9, abi.FONT_CATALOG_MAX
    b.hs .skip

    ldrb w10, [x21]
    cbz  w10, .do_add                   // empty path = Built-in fallback, always add!

    mov  x0, x21
    bl   w32.k32_GetFileAttributesA
    cmn  w0, 1                          // INVALID_FILE_ATTRIBUTES = 0xFFFFFFFF
    b.eq .skip
    tst  w0, 0x10                       // FILE_ATTRIBUTE_DIRECTORY
    b.ne .skip

.do_add:
    ldr  w9, [x19, abi.FontCatalog.count]
    mov  w10, abi.FontEntry.SIZE
    umull x11, w9, w10
    add  x22, x19, abi.FontCatalog.items
    add  x22, x22, x11                  // FontEntry*

    // Copy name (max 31 bytes + NUL)
    mov  w12, 0
.cp_n:
    cmp  w12, 31
    b.hs .cp_n_end
    ldrb w13, [x20, x12]
    strb w13, [x22, x12]
    cbz  w13, .cp_n_done
    add  w12, w12, 1
    b    .cp_n
.cp_n_end:
    strb wzr, [x22, 31]
.cp_n_done:

    // Copy path (max 127 bytes + NUL)
    add  x14, x22, abi.FontEntry.path
    mov  w12, 0
.cp_p:
    cmp  w12, 127
    b.hs .cp_p_end
    ldrb w13, [x21, x12]
    strb w13, [x14, x12]
    cbz  w13, .cp_p_done
    add  w12, w12, 1
    b    .cp_p
.cp_p_end:
    strb wzr, [x14, 127]
.cp_p_done:

    ldr  w9, [x19, abi.FontCatalog.count]
    add  w9, w9, 1
    str  w9, [x19, abi.FontCatalog.count]
    mov  w0, 1
    b    .done

.skip:
    mov  w0, 0
.done:
    ldp  x21, x22, [sp, 32]
    ldp  x19, x20, [sp, 16]
    ldp  x29, x30, [sp], 64
    ret

// _win_font_try_local(x0=FontCatalog*, x1=name_cstr, x2=filename_cstr, x3=localappdata_base)
align 4
_win_font_try_local:
    stp  x29, x30, [sp, -320]!
    mov  x29, sp
    stp  x19, x20, [sp, 16]
    stp  x21, x22, [sp, 32]

    mov  x19, x0
    mov  x20, x1
    mov  x21, x2
    mov  x22, x3
    cbz  x22, .tl_done
    ldrb w9, [x22]
    cbz  w9, .tl_done

    // Build path = localappdata + "\\Microsoft\\Windows\\Fonts\\" + filename into sp+48 (256B)
    add  x10, sp, 48
    mov  w11, 0
.tl_base:
    ldrb w12, [x22, x11]
    cbz  w12, .tl_mid
    cmp  w11, 140
    b.hs .tl_done
    strb w12, [x10, x11]
    add  w11, w11, 1
    b    .tl_base
.tl_mid:
    addr x13, s_local_fonts_sub
    mov  w14, 0
.tl_m_lp:
    ldrb w12, [x13, x14]
    cbz  w12, .tl_fn
    strb w12, [x10, x11]
    add  w11, w11, 1
    add  w14, w14, 1
    b    .tl_m_lp
.tl_fn:
    mov  w14, 0
.tl_f_lp:
    cmp  w11, 250
    b.hs .tl_done
    ldrb w12, [x21, x14]
    strb w12, [x10, x11]
    cbz  w12, .tl_try
    add  w11, w11, 1
    add  w14, w14, 1
    b    .tl_f_lp
.tl_try:
    mov  x0, x19
    mov  x1, x20
    add  x2, sp, 48
    bl   _win_font_add_if_exists
.tl_done:
    ldp  x21, x22, [sp, 32]
    ldp  x19, x20, [sp, 16]
    ldp  x29, x30, [sp], 320
    ret

// win_font_enumerate(x0=abi.FontCatalog*)
// Scans Windows system & user font directories for crisp monospace fonts.
align 4
win_font_enumerate:
    stp  x29, x30, [sp, -320]!
    mov  x29, sp
    stp  x19, x20, [sp, 16]

    mov  x19, x0
    str  wzr, [x19, abi.FontCatalog.count]
    str  wzr, [x19, abi.FontCatalog.selected]
    str  wzr, [x19, abi.FontCatalog.scroll_off]
    movi x9, abi.FontCatalog.custom_path
    strb wzr, [x19, x9]

    // Query %LOCALAPPDATA% into sp+48 (256 bytes)
    strb wzr, [sp, 48]
    addr x0, s_env_localapp
    add  x1, sp, 48
    mov  x2, 240
    bl   w32.k32_GetEnvironmentVariableA

    // 1. Cascadia Mono / Code
    mov  x0, x19
    addr x1, s_fn_cascadia_m
    addr x2, s_cascadia
    bl   _win_font_add_if_exists
    mov  x0, x19
    addr x1, s_fn_cascadia_c
    addr x2, s_cascadia_code
    bl   _win_font_add_if_exists

    // 2. Consolas
    mov  x0, x19
    addr x1, s_fn_consolas
    addr x2, s_consola
    bl   _win_font_add_if_exists

    // 3. Popular user/system developer fonts (JetBrains Mono, Fira Code, Hack, Iosevka)
    mov  x0, x19
    addr x1, s_fn_jbm
    addr x2, s_sys_jbm
    bl   _win_font_add_if_exists
    cbnz w0, .try_fira
    mov  x0, x19
    addr x1, s_fn_jbm
    addr x2, s_file_jbm
    add  x3, sp, 48
    bl   _win_font_try_local
.try_fira:
    mov  x0, x19
    addr x1, s_fn_fira
    addr x2, s_sys_fira
    bl   _win_font_add_if_exists
    cbnz w0, .try_hack
    mov  x0, x19
    addr x1, s_fn_fira
    addr x2, s_file_fira
    add  x3, sp, 48
    bl   _win_font_try_local
.try_hack:
    mov  x0, x19
    addr x1, s_fn_hack
    addr x2, s_sys_hack
    bl   _win_font_add_if_exists
    cbnz w0, .try_lucon
    mov  x0, x19
    addr x1, s_fn_hack
    addr x2, s_file_hack
    add  x3, sp, 48
    bl   _win_font_try_local

.try_lucon:
    // 4. Lucida Console & Courier New
    mov  x0, x19
    addr x1, s_fn_lucon
    addr x2, s_lucon
    bl   _win_font_add_if_exists
    mov  x0, x19
    addr x1, s_fn_cour
    addr x2, s_cour
    bl   _win_font_add_if_exists

    // 5. Built-in JetBrains Mono fallback (always available!)
    mov  x0, x19
    addr x1, s_fn_builtin
    addr x2, s_empty
    bl   _win_font_add_if_exists

    ldp  x19, x20, [sp, 16]
    ldp  x29, x30, [sp], 320
    ret

// win_font_load_entry(x0=abi.FontAtlas*, x1=abi.FontEntry*) -> x0=0 ok, -1 err
// Live-switches the active terminal monospace font from FontCatalog without touching ui_ttf.
align 4
win_font_load_entry:
    stp  x29, x30, [sp, -32]!
    mov  x29, sp
    stp  x19, x20, [sp, 16]

    mov  x19, x0                        // FontAtlas*
    mov  x20, x1                        // FontEntry*
    cbz  x19, .le_err
    cbz  x20, .le_err

    add  x0, x20, abi.FontEntry.path
    ldrb w9, [x0]
    cbnz w9, .le_file

    // Empty path -> switch to Built-in embedded JetBrains Mono!
    movi x9, abi.FontAtlas.loaded
    str  wzr, [x19, x9]
    movi x9, abi.FontAtlas.ttf_font
    str  xzr, [x19, x9]
    mov  x0, 0
    b    .le_done

.le_file:
    mov  x1, 0
    mov  x2, x19
    bl   _win_load_pair
    b    .le_done

.le_err:
    mov  x0, -1
.le_done:
    ldp  x19, x20, [sp, 16]
    ldp  x29, x30, [sp], 32
    ret

// win_font_load_custom(x0=abi.FontAtlas*, x1=path_cstr) -> x0=0 ok, -1 err
align 4
win_font_load_custom:
    cbz  x0, .lc_err
    cbz  x1, .lc_err
    ldrb w9, [x1]
    cbz  w9, .lc_err
    mov  x2, x0                         // FontAtlas*
    mov  x0, x1                         // reg_path
    mov  x1, 0                          // synth bold
    b    _win_load_pair
.lc_err:
    mov  x0, -1
    ret

align 8
s_builtin:        cstr "builtin"
s_empty:          cstr ""
s_env_localapp:   cstr "LOCALAPPDATA"
s_local_fonts_sub: cstr "\\Microsoft\\Windows\\Fonts\\"
s_cascadia:       cstr "C:\\Windows\\Fonts\\CascadiaMono.ttf"
s_cascadia_code:  cstr "C:\\Windows\\Fonts\\CascadiaCode.ttf"
s_segoeui:        cstr "C:\\Windows\\Fonts\\segoeui.ttf"
s_arial:          cstr "C:\\Windows\\Fonts\\arial.ttf"
s_consola:        cstr "C:\\Windows\\Fonts\\consola.ttf"
s_consolab:       cstr "C:\\Windows\\Fonts\\consolab.ttf"
s_lucon:          cstr "C:\\Windows\\Fonts\\lucon.ttf"
s_cour:           cstr "C:\\Windows\\Fonts\\cour.ttf"
s_courbd:         cstr "C:\\Windows\\Fonts\\courbd.ttf"
s_sys_jbm:        cstr "C:\\Windows\\Fonts\\JetBrainsMono-Regular.ttf"
s_file_jbm:       cstr "JetBrainsMono-Regular.ttf"
s_sys_fira:       cstr "C:\\Windows\\Fonts\\FiraCode-Regular.ttf"
s_file_fira:      cstr "FiraCode-Regular.ttf"
s_sys_hack:       cstr "C:\\Windows\\Fonts\\Hack-Regular.ttf"
s_file_hack:      cstr "Hack-Regular.ttf"
s_fn_cascadia_m:  cstr "Cascadia Mono"
s_fn_cascadia_c:  cstr "Cascadia Code"
s_fn_consolas:    cstr "Consolas"
s_fn_jbm:         cstr "JetBrains Mono"
s_fn_fira:        cstr "Fira Code"
s_fn_hack:        cstr "Hack"
s_fn_lucon:       cstr "Lucida Console"
s_fn_cour:        cstr "Courier New"
s_fn_builtin:     cstr "Built-in JetBrains Mono"

end
