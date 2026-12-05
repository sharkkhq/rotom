// src/settings.asm — Layer 2: macOS System Settings Style Interactive Modal
// Two-column split layout with left sidebar navigation (Appearance / Terminal / Shortcuts)
// and right inset-grouped preference cards built on `src/ui.asm` + `std/gfx/{blit,ttf}.asm`.
// Zero syscalls, zero globals, dual-arch portable (sysv_x64 + aapcs64) with proven contracts.

if_arch x86
    bits 64
end

import "std/gfx/blit.asm" as blit
import "abi.asm" as abi
import "keys.asm" as keys
import "paint.asm" as paint
import "profiles.asm" as profiles
import "svg.asm" as svg
import "themes.asm" as themes
import "ui.asm" as ui

// ============================================================================
// Constants & Caller-Owned Structs (logical 96-DPI metrics, scaled by ui.ui_dp)
// ============================================================================

SETTINGS_TAB_APPEARANCE = 0
SETTINGS_TAB_THEMES     = 1
SETTINGS_TAB_TYPOGRAPHY = 2
SETTINGS_TAB_LAYOUT     = 3
SETTINGS_TAB_PROFILES   = 4
SETTINGS_TAB_TERMINAL   = 5
SETTINGS_TAB_SHORTCUTS  = 6
SETTINGS_TAB_COUNT      = 7

SETTINGS_APP_ROWS  = 7          // Appearance: 3 (Theme & Color) + 4 (Window Chrome & Sculpted)
SETTINGS_THM_ROWS  = 2          // Themes behavior card: Tint Chrome, Improve Contrast
SETTINGS_TYP_ROWS  = 3          // Typography metrics card: Font Size, Line Height, Text Scale
SETTINGS_LAY_ROWS  = 8          // Tabs & Panes: 3 (Tab Bar) + 5 (Split Panes & Panelling)
SETTINGS_TERM_ROWS = 6          // Terminal: 3 (Cursor) + 3 (Interaction & Scrolling)

// Themes tab 4x3 palette card grid (194..666, 64..242) + Custom Colors row (264..290)
SETTINGS_THM_GRID_Y  = 64
SETTINGS_THM_CARD_W  = 152      // 3 * 152 + 2 * 8 = 472 (exact SETTINGS_GRP_W)
SETTINGS_THM_CARD_H  = 40
SETTINGS_THM_STEP_X  = 160
SETTINGS_THM_STEP_Y  = 45
SETTINGS_THM_HEX_Y   = 264      // 3 side-by-side live hex color inputs (BG, FG, Cur)
SETTINGS_THM_G1_Y    = 316      // 2 rows (316..388): Tint Chrome, Improve Contrast

// Typography tab Font Family list + Custom TTF input + Size & Spacing card
SETTINGS_TYP_LIST_Y  = 66       // 5 visible rows x 26dp = 130dp (66..196)
SETTINGS_TYP_LIST_RH = 26
SETTINGS_TYP_VIS_CNT = 5
SETTINGS_TYP_CUST_Y  = 204      // Custom .ttf path input + Load button (204..232)
SETTINGS_TYP_G1_Y    = 266      // 3 rows (266..374): Font Size, Line Height, Text Scale

// Inline editable field IDs (SettingsState.edit_field)
EDIT_NONE          = 0
EDIT_PROF_NAME     = 1
EDIT_PROF_CMD      = 2
EDIT_PROF_CWD      = 3
EDIT_OPACITY       = 10
EDIT_ACCENT_HEX    = 11
EDIT_THEME_BG      = 12
EDIT_THEME_FG      = 13
EDIT_THEME_CUR     = 14
EDIT_FONT_PT       = 15
EDIT_LINE_HEIGHT   = 16
EDIT_FONT_PATH     = 17
EDIT_PAD_X         = 18
EDIT_PAD_Y         = 19
EDIT_INACTIVE_DIM  = 20
EDIT_BLINK_MS      = 21
EDIT_SCROLL_LINES  = 22

// Profiles tab logical layout
SETTINGS_PROF_LIST_Y  = 68      // 4 visible rows x 28dp = 112dp (68..180)
SETTINGS_PROF_LIST_RH = 28
SETTINGS_PROF_VIS_CNT = 4
SETTINGS_PROF_EDIT_Y  = 196     // 4 rows x 36dp = 144dp (196..340): Name, Command, Start Dir, Badge
SETTINGS_PROF_ACT_Y   = 350     // Action buttons row (350..376): Launch Tab, Set Default, Delete

SETTINGS_PANEL_W   = 684
SETTINGS_PANEL_H   = 440
SETTINGS_SIDEBAR_W = 176
SETTINGS_HDR_H     = 44
SETTINGS_SB_Y0     = 50
SETTINGS_SB_H      = 30
SETTINGS_SB_STEP   = 34

SETTINGS_GRP_X     = 194        // 176 sidebar + 18dp margin
SETTINGS_GRP_W     = 472        // 194 + 472 = 666 (18dp right margin)
SETTINGS_ROW_H     = 36
SETTINGS_SEG_H     = 24
SETTINGS_CTRL_X    = 364        // 194 + 170dp label column
SETTINGS_CTRL_W    = 288        // 364 + 288 = 652 (14dp inner right padding)

// Appearance tab inset-grouped card Y positions
SETTINGS_APP_G0_Y  = 66         // rows 0..2 (66..174): Color Theme, Accent Color, Opacity
SETTINGS_APP_G1_Y  = 208        // rows 3..6 (208..352): Window Style, Window Controls, Corners, Sculpted Edges

// Tabs & Panes tab inset-grouped card Y positions
SETTINGS_LAY_G0_Y  = 66         // rows 0..2 (66..174): Tab Shape, Tab Bar, Multi-Pane Name
SETTINGS_LAY_G1_Y  = 208        // rows 3..7 (208..388): Pane Header, Pane Style, Padding, Active Border, Inactive Dim

// Terminal tab inset-grouped card Y positions
SETTINGS_TRM_G0_Y  = 66         // rows 0..2 (66..174): Cursor Style, Cursor Blink, Force Cursor
SETTINGS_TRM_G1_Y  = 208        // rows 3..5 (208..316): Focus Mouse, Auto-Balance, Scroll Speed

// Shortcuts tab inset-grouped card Y positions
SETTINGS_KEY_G0_Y  = 66         // 5 rows (66..246): Tabs & Panes
SETTINGS_KEY_G1_Y  = 280        // 3 rows (280..388): Appearance & View

// Return bitmask from settings_handle_* routines
SETTINGS_CHG_PAINT  = 1 << 0
SETTINGS_CHG_SYNC   = 1 << 1
SETTINGS_CHG_CLOSE  = 1 << 2
SETTINGS_CHG_LAUNCH = 1 << 3    // launch new tab from SettingsMut.launch_idx profile!
SETTINGS_CHG_FONT   = 1 << 4    // live-switch active monospace font from FontCatalog!

struct SettingsState
    open:           u32     // +0  1 when modal is open
    sel_row:        u32     // +4  keyboard selected row in active tab
    hover_row:      i32     // +8  -1 or row index in active tab
    hover_col:      i32     // +12 -1 or 0..4 (-2 = close button)
    dragging_alpha: u32     // +16 1 while dragging opacity slider
    active_tab:     u32     // +20 0..6 (Appearance, Themes, Typography, Tabs&Panes, Profiles, Terminal, Shortcuts)
    hover_tab:      u32     // +24 0=none, 1..7
    edit_field:     u32     // +28 0=none, 1..3=Profile fields, 10..22=typed setting fields
    edit_len:       u32     // +32 active byte count in edit_buf
    edit_buf:       u8[28]  // +36..63 NUL-terminated inline edit buffer
end
assert SettingsState.SIZE == 64

struct SettingsMut
    ui_style:   u32         // +0
    ui_flags:   u32         // +4
    bg_alpha:   u32         // +8
    scale:      u32         // +12
    profiles:   u64         // +16  profiles.ProfileStore* (0 if unavailable)
    launch_idx: i32         // +24  profile index to launch when SETTINGS_CHG_LAUNCH returned
    _pad0:      u32         // +28
    prefs:      u64         // +32  abi.RotomPrefs* (0 if unavailable)
    fonts:      u64         // +40  abi.FontCatalog* (0 if unavailable)
end
assert SettingsMut.SIZE == 48

// ============================================================================
// Machine-Checkable Contracts
// ============================================================================

contract _settings_udiv32
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.arg2, flags
    stack_max 0
    stack_net 0
end

contract _settings_cstr_len
    inputs    abi.arg0
    outputs   abi.ret0
    clobbers  abi.t0, abi.t1, flags
    stack_max 0
    stack_net 0
end

contract _settings_fmt_u32_suf
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.t0, abi.t1, flags
    stack_max 64
    stack_net 0
end

contract _settings_fmt_hex6
    inputs    abi.arg0, abi.arg1
    outputs   none
    clobbers  abi.arg2, abi.arg3, abi.t0, abi.t1, flags
    stack_max 0
    stack_net 0
end

contract _settings_parse_u32
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.arg2, abi.t0, abi.t1, flags
    stack_max 0
    stack_net 0
end

contract _settings_parse_hex6
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.arg2, abi.arg3, abi.t0, abi.t1, flags
    stack_max 0
    stack_net 0
end

contract _settings_begin_edit
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   none
    clobbers  abi.arg3, abi.t0, abi.t1, flags
    stack_max 0
    stack_net 0
end

contract _settings_commit_edit
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.t0, abi.t1, flags
    stack_max 64
    stack_net 0
end

contract _settings_row_logical_y
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.t0, flags
    stack_max 0
    stack_net 0
end

contract _settings_hit_row_logical
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.t0, flags
    stack_max 32
    stack_net 0
end

contract settings_panel_rect
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3
    outputs   none
    clobbers  abi.ret0, abi.arg0, abi.arg1, abi.arg2, abi.t0, abi.t1, flags
    stack_max 96
    stack_net 0
end

contract _settings_apply_tab_row_col
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.t0, abi.t1, flags
    stack_max 0
    stack_net 0
end

contract _settings_draw_group_card
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5
    outputs   none
    clobbers  abi.ret0, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 576
    stack_net 0
end

contract _settings_draw_info_row
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5
    outputs   none
    clobbers  abi.ret0, abi.ret1, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 1152
    stack_net 0
end

contract _settings_draw_sidebar_badge
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5
    outputs   none
    clobbers  abi.ret0, abi.ret1, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 512
    stack_net 0
end

contract settings_paint
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   none
    clobbers  abi.ret0, abi.ret1, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 9216
    stack_net 0
end

contract settings_handle_click
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 512
    stack_net 0
end

contract settings_handle_motion
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 256
    stack_net 0
end

contract settings_handle_key
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 256
    stack_net 0
end

// ============================================================================
// Implementation
// ============================================================================

region text, align=16

// _settings_udiv32(arg0=num_u32, arg1=den_u32) -> ret0=num/den
_settings_udiv32:
    do
        let num @ abi.arg0, den @ abi.arg1, res @ abi.ret0
        if den:32 == 0 then
            res:32 = 0
            ret
        end
        res:32 = num:32
        if_arch x86
            xor edx, edx
            div @den:32
        elseif_arch aarch64
            udiv @res:32, @res:32, @den:32
        end
        ret
    end

// _settings_cstr_len(arg0=cstr) -> ret0=len (clamped to 64)
_settings_cstr_len:
    do
        let a0 @ abi.arg0, t0 @ abi.t0, ptr @ abi.t1, res @ abi.ret0
        ptr = a0
        res:32 = 0
        if ptr == 0 then
            ret
        end
        while res:32 <u 64 do
            t0:32 = mem8[ptr + res]
            if t0:32 == 0 then
                ret
            end
            res:32 += 1
        end
        ret
    end

// _settings_fmt_u32_suf(arg0=val_u32, arg1=suf_cstr_or_0, arg2=out_buf_24B) -> ret0=len
_settings_fmt_u32_suf:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4
        let t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0
        let val @ abi.s0, suf @ abi.s1, dst @ abi.s2, n @ abi.s3

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, locals(digs: u8[12]), align 16
            val:32 = a0:32
            suf = a1
            dst = a2
            n:32 = 0

            if val:32 == 0 then
                t0:32 = '0'
                mem8[dst] = t0:32
                n:32 = 1
            else
                a3:32 = 0                   // digit count
                while val:32 ~= 0 do
                    a0:32 = val:32
                    a1:32 = 10
                    invoke _settings_udiv32
                    // rem = val - q * 10
                    t0:32 = res:32
                    t1:32 = 10
                    t0:32 *= t1:32
                    t1:32 = val:32
                    t1:32 -= t0:32
                    t1:32 += '0'
                    addr_stack @a4, frame.digs
                    mem8[a4 + a3] = t1:32
                    a3:32 += 1
                    val:32 = res:32
                end
                addr_stack @a4, frame.digs
                while a3:32 ~= 0 do
                    a3:32 -= 1
                    t0:32 = mem8[a4 + a3]
                    mem8[dst + n] = t0:32
                    n:32 += 1
                end
            end

            if suf ~= 0 then
                a3:32 = 0
                while a3:32 <u 10 do
                    t0:32 = mem8[suf + a3]
                    if t0:32 == 0 then
                        goto .suf_done
                    end
                    mem8[dst + n] = t0:32
                    n:32 += 1
                    a3:32 += 1
                end
            .suf_done:
            end
            t0:32 = 0
            mem8[dst + n] = t0:32
            res:32 = n:32
        end
        ret
    end

// _settings_fmt_hex6(arg0=rgb24, arg1=out_buf_8B) -> writes "#RRGGBB\0"
_settings_fmt_hex6:
    do
        let rgb @ abi.arg0, dst @ abi.arg1, i @ abi.arg2, acc @ abi.arg3
        let t0 @ abi.t0, t1 @ abi.t1
        t0:32 = '#'
        mem8[dst] = t0:32
        acc:32 = rgb:32
        acc:32 <<= 8
        i:32 = 0
        while i:32 <u 6 do
            t0:32 = acc:32
            t0:32 >>= 28
            if t0:32 <u 10 then
                t0:32 += '0'
            else
                t0:32 += 55
            end
            t1:32 = i:32
            t1:32 += 1
            mem8[dst + t1] = t0:32
            acc:32 <<= 4
            i:32 += 1
        end
        t0:32 = 0
        mem8[dst + 7] = t0:32
        ret
    end

// _settings_parse_u32(arg0=buf, arg1=len) -> ret0=val or -1
_settings_parse_u32:
    do
        let buf @ abi.arg0, len @ abi.arg1, i @ abi.arg2
        let t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0
        if len:32 == 0 then
            res:32 = -1
            ret
        end
        i:32 = 0
        t1:32 = 0
        while i:32 <u len:32 do
            t0:32 = mem8[buf + i]
            if t0:32 <u '0' then
                res:32 = -1
                ret
            end
            if t0:32 >u '9' then
                res:32 = -1
                ret
            end
            t0:32 = 10
            t1:32 *= t0:32
            t0:32 = mem8[buf + i]
            t0:32 -= '0'
            t1:32 += t0:32
            i:32 += 1
        end
        res:32 = t1:32
        ret
    end

// _settings_parse_hex6(arg0=buf, arg1=len) -> ret0=rgb24 or -1
_settings_parse_hex6:
    do
        let buf @ abi.arg0, len @ abi.arg1, i @ abi.arg2, cnt @ abi.arg3
        let t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0
        i:32 = 0
        if len:32 ~= 0 then
            t0:32 = mem8[buf]
            if t0:32 == '#' then
                i:32 = 1
            end
        end
        cnt:32 = len:32
        cnt:32 -= i:32
        if cnt:32 ~= 6 then
            res:32 = -1
            ret
        end
        t1:32 = 0
        while i:32 <u len:32 do
            t0:32 = mem8[buf + i]
            if t0:32 >=u '0' then
                if t0:32 <=u '9' then
                    t0:32 -= '0'
                    goto .hx_ok
                end
            end
            if t0:32 >=u 'A' then
                if t0:32 <=u 'F' then
                    t0:32 -= 55
                    goto .hx_ok
                end
            end
            if t0:32 >=u 'a' then
                if t0:32 <=u 'f' then
                    t0:32 -= 87
                    goto .hx_ok
                end
            end
            res:32 = -1
            ret
        .hx_ok:
            t1:32 <<= 4
            t1:32 |= t0:32
            i:32 += 1
        end
        res:32 = t1:32
        ret
    end

// _settings_begin_edit(arg0=SettingsState*, arg1=edit_id, arg2=init_cstr_or_0)
_settings_begin_edit:
    do
        let st @ abi.arg0, eid @ abi.arg1, src @ abi.arg2, i @ abi.arg3
        let t0 @ abi.t0, t1 @ abi.t1
        mem32[st + SettingsState.edit_field] = eid:32
        i:32 = 0
        if src ~= 0 then
            while i:32 <u 26 do
                t0:32 = mem8[src + i]
                if t0:32 == 0 then
                    goto .be_done
                end
                t1 = st
                t1 += SettingsState.edit_buf
                mem8[t1 + i] = t0:32
                i:32 += 1
            end
        end
    .be_done:
        t0:32 = 0
        t1 = st
        t1 += SettingsState.edit_buf
        mem8[t1 + i] = t0:32
        mem32[st + SettingsState.edit_len] = i:32
        ret
    end

// _settings_commit_edit(arg0=SettingsState*, arg1=SettingsMut*) -> ret0=chg_flags
_settings_commit_edit:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0
        let st @ abi.s0, mut @ abi.s1, eid @ abi.s2, prefs @ abi.s3

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, align 16
            st = a0
            mut = a1
            eid:32 = mem32[st + SettingsState.edit_field]
            t0:32 = 0
            mem32[st + SettingsState.edit_field] = t0:32
            if eid:32 <u 10 then
                res:32 = 0
                goto .done
            end
            if eid:32 == EDIT_FONT_PATH then
                // Activate custom_path in FontCatalog!
                a0 = mem64[mut + SettingsMut.fonts]
                if a0 ~= 0 then
                    movi @t1, abi.FontCatalog.custom_path
                    t0:32 = mem8[a0 + t1]
                    if t0:32 ~= 0 then
                        t0:32 = -1
                        mem32[a0 + abi.FontCatalog.selected] = t0:32
                        res:32 = SETTINGS_CHG_PAINT | SETTINGS_CHG_SYNC | SETTINGS_CHG_FONT
                        goto .done
                    end
                end
                res:32 = SETTINGS_CHG_PAINT
                goto .done
            end

            prefs = mem64[mut + SettingsMut.prefs]
            a0 = st
            a0 += SettingsState.edit_buf
            a1:32 = mem32[st + SettingsState.edit_len]

            // Hex color fields (EDIT_ACCENT_HEX, EDIT_THEME_BG, EDIT_THEME_FG, EDIT_THEME_CUR)
            if eid:32 >=u EDIT_ACCENT_HEX then
                if eid:32 <=u EDIT_THEME_CUR then
                    invoke _settings_parse_hex6
                    if res:32 <s 0 then
                        res:32 = SETTINGS_CHG_PAINT
                        goto .done
                    end
                    if prefs == 0 then
                        res:32 = SETTINGS_CHG_PAINT
                        goto .done
                    end
                    t1:32 = mem32[prefs + abi.RotomPrefs.flags]
                    if eid:32 == EDIT_ACCENT_HEX then
                        mem32[prefs + abi.RotomPrefs.custom_acc] = res:32
                        t1:32 |= abi.PREF_CUSTOM_ACC
                    elseif eid:32 == EDIT_THEME_BG then
                        mem32[prefs + abi.RotomPrefs.custom_bg] = res:32
                        t1:32 |= abi.PREF_CUSTOM_BG
                    elseif eid:32 == EDIT_THEME_FG then
                        mem32[prefs + abi.RotomPrefs.custom_fg] = res:32
                        t1:32 |= abi.PREF_CUSTOM_FG
                    else
                        mem32[prefs + abi.RotomPrefs.custom_cur] = res:32
                        t1:32 |= abi.PREF_CUSTOM_CUR
                    end
                    mem32[prefs + abi.RotomPrefs.flags] = t1:32
                    res:32 = SETTINGS_CHG_PAINT
                    goto .done
                end
            end

            // Numeric decimal fields
            invoke _settings_parse_u32
            if res:32 <s 0 then
                res:32 = SETTINGS_CHG_PAINT
                goto .done
            end
            if eid:32 == EDIT_OPACITY then
                if res:32 <u 25 then
                    res:32 = 25
                end
                if res:32 >u 100 then
                    res:32 = 100
                end
                // alpha = (pct * 255 + 50) / 100
                t0:32 = 255
                a0:32 = res:32
                a0:32 *= t0:32
                a0:32 += 50
                a1:32 = 100
                invoke _settings_udiv32
                if res:32 <u abi.MIN_BG_ALPHA then
                    res:32 = abi.MIN_BG_ALPHA
                end
                if res:32 >u abi.MAX_BG_ALPHA then
                    res:32 = abi.MAX_BG_ALPHA
                end
                mem32[mut + SettingsMut.bg_alpha] = res:32
                res:32 = SETTINGS_CHG_PAINT
                goto .done
            end
            if prefs == 0 then
                res:32 = SETTINGS_CHG_PAINT
                goto .done
            end
            if eid:32 == EDIT_FONT_PT then
                if res:32 <u 8 then
                    res:32 = 8
                end
                if res:32 >u 32 then
                    res:32 = 32
                end
                mem32[prefs + abi.RotomPrefs.font_pt] = res:32
                res:32 = SETTINGS_CHG_PAINT | SETTINGS_CHG_SYNC
            elseif eid:32 == EDIT_LINE_HEIGHT then
                if res:32 <u 95 then
                    res:32 = 95
                end
                if res:32 >u 180 then
                    res:32 = 180
                end
                mem32[prefs + abi.RotomPrefs.line_height] = res:32
                res:32 = SETTINGS_CHG_PAINT | SETTINGS_CHG_SYNC
            elseif eid:32 == EDIT_PAD_X then
                if res:32 >u 32 then
                    res:32 = 32
                end
                mem32[prefs + abi.RotomPrefs.pad_x] = res:32
                res:32 = SETTINGS_CHG_PAINT | SETTINGS_CHG_SYNC
            elseif eid:32 == EDIT_PAD_Y then
                if res:32 >u 32 then
                    res:32 = 32
                end
                mem32[prefs + abi.RotomPrefs.pad_y] = res:32
                res:32 = SETTINGS_CHG_PAINT | SETTINGS_CHG_SYNC
            elseif eid:32 == EDIT_INACTIVE_DIM then
                if res:32 >u 60 then
                    res:32 = 60
                end
                mem32[prefs + abi.RotomPrefs.inactive_dim] = res:32
                res:32 = SETTINGS_CHG_PAINT
            elseif eid:32 == EDIT_BLINK_MS then
                if res:32 ~= 0 then
                    if res:32 <u 150 then
                        res:32 = 150
                    end
                    if res:32 >u 1500 then
                        res:32 = 1500
                    end
                end
                mem32[prefs + abi.RotomPrefs.blink_ms] = res:32
                res:32 = SETTINGS_CHG_PAINT
            elseif eid:32 == EDIT_SCROLL_LINES then
                if res:32 <u 1 then
                    res:32 = 1
                end
                if res:32 >u 20 then
                    res:32 = 20
                end
                mem32[prefs + abi.RotomPrefs.scroll_lines] = res:32
                res:32 = SETTINGS_CHG_PAINT
            else
                res:32 = SETTINGS_CHG_PAINT
            end
        .done:
        end
        ret
    end

// _settings_row_logical_y(arg0=tab_0_6, arg1=row_idx) -> ret0=logical_y inside panel
_settings_row_logical_y:
    do
        let tab @ abi.arg0, row @ abi.arg1, t0 @ abi.t0, res @ abi.ret0
        if tab:32 == SETTINGS_TAB_APPEARANCE then
            if row:32 <u 3 then
                res:32 = row:32
                t0:32 = SETTINGS_ROW_H
                res:32 *= t0:32
                res:32 += SETTINGS_APP_G0_Y
            else
                res:32 = row:32
                res:32 -= 3
                t0:32 = SETTINGS_ROW_H
                res:32 *= t0:32
                res:32 += SETTINGS_APP_G1_Y
            end
        elseif tab:32 == SETTINGS_TAB_THEMES then
            res:32 = row:32
            t0:32 = SETTINGS_ROW_H
            res:32 *= t0:32
            res:32 += SETTINGS_THM_G1_Y
        elseif tab:32 == SETTINGS_TAB_TYPOGRAPHY then
            res:32 = row:32
            t0:32 = SETTINGS_ROW_H
            res:32 *= t0:32
            res:32 += SETTINGS_TYP_G1_Y
        elseif tab:32 == SETTINGS_TAB_LAYOUT then
            if row:32 <u 3 then
                res:32 = row:32
                t0:32 = SETTINGS_ROW_H
                res:32 *= t0:32
                res:32 += SETTINGS_LAY_G0_Y
            else
                res:32 = row:32
                res:32 -= 3
                t0:32 = SETTINGS_ROW_H
                res:32 *= t0:32
                res:32 += SETTINGS_LAY_G1_Y
            end
        else
            // Terminal tab: rows 0..2 in G0, rows 3..5 in G1
            if row:32 <u 3 then
                res:32 = row:32
                t0:32 = SETTINGS_ROW_H
                res:32 *= t0:32
                res:32 += SETTINGS_TRM_G0_Y
            else
                res:32 = row:32
                res:32 -= 3
                t0:32 = SETTINGS_ROW_H
                res:32 *= t0:32
                res:32 += SETTINGS_TRM_G1_Y
            end
        end
        ret
    end

// _settings_hit_row_logical(arg0=tab_0_6, arg1=logical_y) -> ret0=row_idx or -1
_settings_hit_row_logical:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, t0 @ abi.t0, res @ abi.ret0
        frame save abi.lr, align 16
            t0:32 = a1:32
            if a0:32 == SETTINGS_TAB_APPEARANCE then
                if t0:32 >=s SETTINGS_APP_G0_Y then
                    if t0:32 <s SETTINGS_APP_G0_Y + 3 * SETTINGS_ROW_H then
                        a0:32 = t0:32
                        a0:32 -= SETTINGS_APP_G0_Y
                        a1:32 = SETTINGS_ROW_H
                        invoke _settings_udiv32
                        goto .done
                    end
                end
                if t0:32 >=s SETTINGS_APP_G1_Y then
                    if t0:32 <s SETTINGS_APP_G1_Y + 4 * SETTINGS_ROW_H then
                        a0:32 = t0:32
                        a0:32 -= SETTINGS_APP_G1_Y
                        a1:32 = SETTINGS_ROW_H
                        invoke _settings_udiv32
                        res:32 += 3
                        goto .done
                    end
                end
            elseif a0:32 == SETTINGS_TAB_THEMES then
                if t0:32 >=s SETTINGS_THM_G1_Y then
                    if t0:32 <s SETTINGS_THM_G1_Y + SETTINGS_THM_ROWS * SETTINGS_ROW_H then
                        a0:32 = t0:32
                        a0:32 -= SETTINGS_THM_G1_Y
                        a1:32 = SETTINGS_ROW_H
                        invoke _settings_udiv32
                        goto .done
                    end
                end
            elseif a0:32 == SETTINGS_TAB_TYPOGRAPHY then
                if t0:32 >=s SETTINGS_TYP_G1_Y then
                    if t0:32 <s SETTINGS_TYP_G1_Y + SETTINGS_TYP_ROWS * SETTINGS_ROW_H then
                        a0:32 = t0:32
                        a0:32 -= SETTINGS_TYP_G1_Y
                        a1:32 = SETTINGS_ROW_H
                        invoke _settings_udiv32
                        goto .done
                    end
                end
            elseif a0:32 == SETTINGS_TAB_LAYOUT then
                if t0:32 >=s SETTINGS_LAY_G0_Y then
                    if t0:32 <s SETTINGS_LAY_G0_Y + 3 * SETTINGS_ROW_H then
                        a0:32 = t0:32
                        a0:32 -= SETTINGS_LAY_G0_Y
                        a1:32 = SETTINGS_ROW_H
                        invoke _settings_udiv32
                        goto .done
                    end
                end
                if t0:32 >=s SETTINGS_LAY_G1_Y then
                    if t0:32 <s SETTINGS_LAY_G1_Y + 5 * SETTINGS_ROW_H then
                        a0:32 = t0:32
                        a0:32 -= SETTINGS_LAY_G1_Y
                        a1:32 = SETTINGS_ROW_H
                        invoke _settings_udiv32
                        res:32 += 3
                        goto .done
                    end
                end
            elseif a0:32 == SETTINGS_TAB_TERMINAL then
                if t0:32 >=s SETTINGS_TRM_G0_Y then
                    if t0:32 <s SETTINGS_TRM_G0_Y + 3 * SETTINGS_ROW_H then
                        a0:32 = t0:32
                        a0:32 -= SETTINGS_TRM_G0_Y
                        a1:32 = SETTINGS_ROW_H
                        invoke _settings_udiv32
                        goto .done
                    end
                end
                if t0:32 >=s SETTINGS_TRM_G1_Y then
                    if t0:32 <s SETTINGS_TRM_G1_Y + 3 * SETTINGS_ROW_H then
                        a0:32 = t0:32
                        a0:32 -= SETTINGS_TRM_G1_Y
                        a1:32 = SETTINGS_ROW_H
                        invoke _settings_udiv32
                        res:32 += 3
                        goto .done
                    end
                end
            end
            res:32 = -1
        .done:
        end
        ret
    end

// 1. settings_panel_rect(arg0=win_w, arg1=win_h, arg2=dpi, arg3=abi.Rect* out)
settings_panel_rect:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0
        let win_w @ abi.s0, win_h @ abi.s1, dpi @ abi.s2, out @ abi.s3, pw @ abi.s4

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, align 16
            win_w:32 = a0:32
            win_h:32 = a1:32
            dpi:32 = a2:32
            out = a3

            a0:32 = SETTINGS_PANEL_W
            a1:32 = dpi:32
            invoke ui.ui_dp
            pw:32 = res:32
            t0:32 = win_w:32
            t0:32 -= 24
            if pw:32 >s t0:32 then
                pw:32 = t0:32
            end

            a0:32 = SETTINGS_PANEL_H
            a1:32 = dpi:32
            invoke ui.ui_dp
            t0:32 = res:32
            t1:32 = win_h:32
            t1:32 -= 24
            if t0:32 >s t1:32 then
                t0:32 = t1:32
            end

            t1:32 = win_w:32
            t1:32 -= pw:32
            t1:32 >>= 1
            if t1:32 <s 12 then
                t1:32 = 12
            end
            mem32[out + abi.Rect.x] = t1:32

            t1:32 = win_h:32
            t1:32 -= t0:32
            t1:32 >>= 1
            if t1:32 <s 12 then
                t1:32 = 12
            end
            mem32[out + abi.Rect.y] = t1:32
            mem32[out + abi.Rect.w] = pw:32
            mem32[out + abi.Rect.h] = t0:32
        end
        ret
    end

// 2. _settings_apply_tab_row_col(arg0=tab, arg1=row, arg2=col, arg3=SettingsMut*) -> ret0=chg_flags
_settings_apply_tab_row_col:
    do
        let tab @ abi.arg0, row @ abi.arg1, col @ abi.arg2, mut @ abi.arg3
        let t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0

        // NOTE: Do NOT write `res` before checking `tab` — on AArch64 abi.arg0 == abi.ret0 == x0!
        if tab:32 == SETTINGS_TAB_APPEARANCE then
            if row:32 == 0 then
                // Color Theme (0=Auto, 1=Graphite, 2=Light, 3=Obsidian)
                if col:32 >=u 4 then
                    goto .ret_zero
                end
                t0:32 = col:32
                t0:32 <<= abi.UI_THEME_SHIFT
                t1:32 = mem32[mut + SettingsMut.ui_flags]
                t1:32 &= ~abi.UI_THEME_MASK
                t1:32 |= t0:32
                mem32[mut + SettingsMut.ui_flags] = t1:32
                res:32 = SETTINGS_CHG_PAINT
                ret
            elseif row:32 == 1 then
                // Accent Color preset swatch (0..4) — clears PREF_CUSTOM_ACC
                if col:32 >=u abi.ACCENT_COUNT then
                    goto .ret_zero
                end
                t0:32 = col:32
                t0:32 <<= abi.UI_ACCENT_SHIFT
                t1:32 = mem32[mut + SettingsMut.ui_flags]
                t1:32 &= ~abi.UI_ACCENT_MASK
                t1:32 |= t0:32
                mem32[mut + SettingsMut.ui_flags] = t1:32
                t0 = mem64[mut + SettingsMut.prefs]
                if t0 ~= 0 then
                    t1:32 = mem32[t0 + abi.RotomPrefs.flags]
                    t1:32 &= ~abi.PREF_CUSTOM_ACC
                    mem32[t0 + abi.RotomPrefs.flags] = t1:32
                end
                res:32 = SETTINGS_CHG_PAINT
                ret
            elseif row:32 == 2 then
                // Opacity step (0=dec, 1=inc)
                t0:32 = mem32[mut + SettingsMut.bg_alpha]
                if col:32 == 0 then
                    if t0:32 >u abi.MIN_BG_ALPHA + 12 then
                        t0:32 -= 12
                    else
                        t0:32 = abi.MIN_BG_ALPHA
                    end
                else
                    if t0:32 <u abi.MAX_BG_ALPHA - 12 then
                        t0:32 += 12
                    else
                        t0:32 = abi.MAX_BG_ALPHA
                    end
                end
                mem32[mut + SettingsMut.bg_alpha] = t0:32
                res:32 = SETTINGS_CHG_PAINT
                ret
            elseif row:32 == 3 then
                // Platform Chrome (0=Windows, 1=macOS, 2=GNOME, 3=KDE)
                if col:32 >=u 4 then
                    goto .ret_zero
                end
                mem32[mut + SettingsMut.ui_style] = col:32
                t1:32 = mem32[mut + SettingsMut.ui_flags]
                t1:32 &= ~abi.UI_TAB_SHAPE_MASK
                t1:32 &= ~abi.UI_PANE_STYLE_MASK
                mem32[mut + SettingsMut.ui_flags] = t1:32
                res:32 = SETTINGS_CHG_PAINT | SETTINGS_CHG_SYNC
                ret
            elseif row:32 == 4 then
                // Window Controls (0=Show, 1=Hide for tiling WMs / SSD)
                if col:32 >=u 2 then
                    goto .ret_zero
                end
                t1:32 = mem32[mut + SettingsMut.ui_flags]
                if col:32 == 0 then
                    t1:32 &= ~abi.UI_FLAG_WIN_METRO
                else
                    t1:32 |= abi.UI_FLAG_WIN_METRO
                end
                mem32[mut + SettingsMut.ui_flags] = t1:32
                res:32 = SETTINGS_CHG_PAINT | SETTINGS_CHG_SYNC
                ret
            elseif row:32 == 5 then
                // Corners (0=None, 1=Small, 2=Large)
                if col:32 >=u 3 then
                    goto .ret_zero
                end
                t0:32 = col:32
                t0:32 += 1
                t0:32 <<= abi.UI_CORNER_SHIFT
                t1:32 = mem32[mut + SettingsMut.ui_flags]
                t1:32 &= ~abi.UI_CORNER_MASK
                t1:32 |= t0:32
                mem32[mut + SettingsMut.ui_flags] = t1:32
                res:32 = SETTINGS_CHG_PAINT
                ret
            elseif row:32 == 6 then
                // Sculpted Edges toggle (PREF_SPECULAR)
                t0 = mem64[mut + SettingsMut.prefs]
                if t0 == 0 then
                    goto .ret_zero
                end
                t1:32 = mem32[t0 + abi.RotomPrefs.flags]
                col:32 = t1:32
                col:32 &= abi.PREF_SPECULAR
                if col:32 ~= 0 then
                    t1:32 &= ~abi.PREF_SPECULAR
                else
                    t1:32 |= abi.PREF_SPECULAR
                end
                mem32[t0 + abi.RotomPrefs.flags] = t1:32
                res:32 = SETTINGS_CHG_PAINT
                ret
            end
        elseif tab:32 == SETTINGS_TAB_THEMES then
            t0 = mem64[mut + SettingsMut.prefs]
            if t0 == 0 then
                goto .ret_zero
            end
            if row:32 == 0 then
                // Tint Chrome toggle (PREF_TINT_CHROME)
                t1:32 = mem32[t0 + abi.RotomPrefs.flags]
                col:32 = t1:32
                col:32 &= abi.PREF_TINT_CHROME
                if col:32 ~= 0 then
                    t1:32 &= ~abi.PREF_TINT_CHROME
                else
                    t1:32 |= abi.PREF_TINT_CHROME
                end
                mem32[t0 + abi.RotomPrefs.flags] = t1:32
                res:32 = SETTINGS_CHG_PAINT
                ret
            elseif row:32 == 1 then
                // Improve Contrast toggle (PREF_CONTRAST)
                t1:32 = mem32[t0 + abi.RotomPrefs.flags]
                col:32 = t1:32
                col:32 &= abi.PREF_CONTRAST
                if col:32 ~= 0 then
                    t1:32 &= ~abi.PREF_CONTRAST
                else
                    t1:32 |= abi.PREF_CONTRAST
                end
                mem32[t0 + abi.RotomPrefs.flags] = t1:32
                res:32 = SETTINGS_CHG_PAINT
                ret
            end
        elseif tab:32 == SETTINGS_TAB_TYPOGRAPHY then
            if row:32 == 0 then
                // Font Size spinbox step (0=dec, 1=inc, range 8..32)
                t0 = mem64[mut + SettingsMut.prefs]
                if t0 == 0 then
                    goto .ret_zero
                end
                t1:32 = mem32[t0 + abi.RotomPrefs.font_pt]
                if col:32 == 0 then
                    if t1:32 >u 8 then
                        t1:32 -= 1
                    end
                else
                    if t1:32 <u 32 then
                        t1:32 += 1
                    end
                end
                mem32[t0 + abi.RotomPrefs.font_pt] = t1:32
                res:32 = SETTINGS_CHG_PAINT | SETTINGS_CHG_SYNC
                ret
            elseif row:32 == 1 then
                // Line Height spinbox step (0=dec -5%, 1=inc +5%, range 95..180)
                t0 = mem64[mut + SettingsMut.prefs]
                if t0 == 0 then
                    goto .ret_zero
                end
                t1:32 = mem32[t0 + abi.RotomPrefs.line_height]
                if col:32 == 0 then
                    if t1:32 >=u 100 then
                        t1:32 -= 5
                    else
                        t1:32 = 95
                    end
                else
                    if t1:32 <=u 175 then
                        t1:32 += 5
                    else
                        t1:32 = 180
                    end
                end
                mem32[t0 + abi.RotomPrefs.line_height] = t1:32
                res:32 = SETTINGS_CHG_PAINT | SETTINGS_CHG_SYNC
                ret
            elseif row:32 == 2 then
                // Text Scale (0=Normal/1x, 1=Large/2x)
                if col:32 >=u 2 then
                    goto .ret_zero
                end
                t0:32 = col:32
                t0:32 += 1
                mem32[mut + SettingsMut.scale] = t0:32
                res:32 = SETTINGS_CHG_PAINT | SETTINGS_CHG_SYNC
                ret
            end
        elseif tab:32 == SETTINGS_TAB_LAYOUT then
            if row:32 == 0 then
                // Tab Shape (0=Pill, 1=Chrome, 2=Rounded, 3=Flat)
                if col:32 == 0 then
                    t0:32 = abi.TAB_SHAPE_PILL
                elseif col:32 == 1 then
                    t0:32 = abi.TAB_SHAPE_CHROME
                elseif col:32 == 2 then
                    t0:32 = abi.TAB_SHAPE_ROUNDED
                elseif col:32 == 3 then
                    t0:32 = abi.TAB_SHAPE_FLAT
                else
                    goto .ret_zero
                end
                t0:32 <<= abi.UI_TAB_SHAPE_SHIFT
                t1:32 = mem32[mut + SettingsMut.ui_flags]
                t1:32 &= ~abi.UI_TAB_SHAPE_MASK
                t1:32 |= t0:32
                mem32[mut + SettingsMut.ui_flags] = t1:32
                res:32 = SETTINGS_CHG_PAINT | SETTINGS_CHG_SYNC
                ret
            elseif row:32 == 1 then
                // Tab Bar Visibility (0=Auto/PD, 1=Always, 2=Compact)
                if col:32 >=u 3 then
                    goto .ret_zero
                end
                t0:32 = col:32
                t0:32 += 1
                t0:32 <<= abi.UI_TAB_VIS_SHIFT
                t1:32 = mem32[mut + SettingsMut.ui_flags]
                t1:32 &= ~abi.UI_TAB_VIS_MASK
                t1:32 |= t0:32
                mem32[mut + SettingsMut.ui_flags] = t1:32
                res:32 = SETTINGS_CHG_PAINT | SETTINGS_CHG_SYNC
                ret
            elseif row:32 == 2 then
                // Multi-Pane Name (0=Smart, 1=Count, 2=List, 3=Active)
                if col:32 >=u 4 then
                    goto .ret_zero
                end
                t0:32 = col:32
                t0:32 <<= abi.UI_TAB_TITLE_SHIFT
                t1:32 = mem32[mut + SettingsMut.ui_flags]
                t1:32 &= ~abi.UI_TAB_TITLE_MASK
                t1:32 |= t0:32
                mem32[mut + SettingsMut.ui_flags] = t1:32
                res:32 = SETTINGS_CHG_PAINT | SETTINGS_CHG_SYNC
                ret
            elseif row:32 == 3 then
                // Pane Header (0=Always, 1=Splits, 2=Hidden)
                if col:32 >=u 3 then
                    goto .ret_zero
                end
                t0:32 = col:32
                t0:32 += 1
                t0:32 <<= abi.UI_PANE_HDR_SHIFT
                t1:32 = mem32[mut + SettingsMut.ui_flags]
                t1:32 &= ~abi.UI_PANE_HDR_MASK
                t1:32 |= t0:32
                mem32[mut + SettingsMut.ui_flags] = t1:32
                res:32 = SETTINGS_CHG_PAINT | SETTINGS_CHG_SYNC
                ret
            elseif row:32 == 4 then
                // Pane Style (0=Flush, 1=Cards, 2=Gapped)
                if col:32 >=u 3 then
                    goto .ret_zero
                end
                t0:32 = col:32
                t0:32 += 1
                t0:32 <<= abi.UI_PANE_STYLE_SHIFT
                t1:32 = mem32[mut + SettingsMut.ui_flags]
                t1:32 &= ~abi.UI_PANE_STYLE_MASK
                t1:32 |= t0:32
                mem32[mut + SettingsMut.ui_flags] = t1:32
                res:32 = SETTINGS_CHG_PAINT | SETTINGS_CHG_SYNC
                ret
            elseif row:32 == 5 then
                // Padding X / Y steppers (col: 0=X-, 1=X+, 2=Y-, 3=Y+)
                t0 = mem64[mut + SettingsMut.prefs]
                if t0 == 0 then
                    goto .ret_zero
                end
                if col:32 == 0 then
                    t1:32 = mem32[t0 + abi.RotomPrefs.pad_x]
                    if t1:32 >=u 2 then
                        t1:32 -= 2
                    else
                        t1:32 = 0
                    end
                    mem32[t0 + abi.RotomPrefs.pad_x] = t1:32
                elseif col:32 == 1 then
                    t1:32 = mem32[t0 + abi.RotomPrefs.pad_x]
                    if t1:32 <=u 30 then
                        t1:32 += 2
                    else
                        t1:32 = 32
                    end
                    mem32[t0 + abi.RotomPrefs.pad_x] = t1:32
                elseif col:32 == 2 then
                    t1:32 = mem32[t0 + abi.RotomPrefs.pad_y]
                    if t1:32 >=u 2 then
                        t1:32 -= 2
                    else
                        t1:32 = 0
                    end
                    mem32[t0 + abi.RotomPrefs.pad_y] = t1:32
                else
                    t1:32 = mem32[t0 + abi.RotomPrefs.pad_y]
                    if t1:32 <=u 30 then
                        t1:32 += 2
                    else
                        t1:32 = 32
                    end
                    mem32[t0 + abi.RotomPrefs.pad_y] = t1:32
                end
                res:32 = SETTINGS_CHG_PAINT | SETTINGS_CHG_SYNC
                ret
            elseif row:32 == 6 then
                // Active Pane Border (0=Top, 1=Ring, 2=Left, 3=Off)
                if col:32 >=u 4 then
                    goto .ret_zero
                end
                t0 = mem64[mut + SettingsMut.prefs]
                if t0 == 0 then
                    goto .ret_zero
                end
                mem32[t0 + abi.RotomPrefs.active_border] = col:32
                res:32 = SETTINGS_CHG_PAINT
                ret
            elseif row:32 == 7 then
                // Inactive Pane Dim spinbox step (0=dec -5%, 1=inc +5%, range 0..60)
                t0 = mem64[mut + SettingsMut.prefs]
                if t0 == 0 then
                    goto .ret_zero
                end
                t1:32 = mem32[t0 + abi.RotomPrefs.inactive_dim]
                if col:32 == 0 then
                    if t1:32 >=u 5 then
                        t1:32 -= 5
                    else
                        t1:32 = 0
                    end
                else
                    if t1:32 <=u 55 then
                        t1:32 += 5
                    else
                        t1:32 = 60
                    end
                end
                mem32[t0 + abi.RotomPrefs.inactive_dim] = t1:32
                res:32 = SETTINGS_CHG_PAINT
                ret
            end
        elseif tab:32 == SETTINGS_TAB_TERMINAL then
            if row:32 == 0 then
                // Cursor Style (0=Block, 1=Underline, 2=Beam)
                if col:32 >=u 3 then
                    goto .ret_zero
                end
                t0:32 = col:32
                t0:32 += 1
                t0:32 <<= abi.UI_CURSOR_SHIFT
                t1:32 = mem32[mut + SettingsMut.ui_flags]
                t1:32 &= ~abi.UI_CURSOR_MASK
                t1:32 |= t0:32
                mem32[mut + SettingsMut.ui_flags] = t1:32
                res:32 = SETTINGS_CHG_PAINT
                ret
            elseif row:32 == 1 then
                // Cursor Blink ms spinbox step (0=dec -50ms -> 0 Off, 1=inc +50ms -> 150..1500)
                t0 = mem64[mut + SettingsMut.prefs]
                if t0 == 0 then
                    goto .ret_zero
                end
                t1:32 = mem32[t0 + abi.RotomPrefs.blink_ms]
                if col:32 == 0 then
                    if t1:32 <=u 150 then
                        t1:32 = 0
                    else
                        t1:32 -= 50
                    end
                else
                    if t1:32 == 0 then
                        t1:32 = 150
                    elseif t1:32 <=u 1450 then
                        t1:32 += 50
                    else
                        t1:32 = 1500
                    end
                end
                mem32[t0 + abi.RotomPrefs.blink_ms] = t1:32
                res:32 = SETTINGS_CHG_PAINT
                ret
            elseif row:32 == 2 then
                // Force Cursor Style toggle (PREF_FORCE_CUR)
                t0 = mem64[mut + SettingsMut.prefs]
                if t0 == 0 then
                    goto .ret_zero
                end
                t1:32 = mem32[t0 + abi.RotomPrefs.flags]
                col:32 = t1:32
                col:32 &= abi.PREF_FORCE_CUR
                if col:32 ~= 0 then
                    t1:32 &= ~abi.PREF_FORCE_CUR
                else
                    t1:32 |= abi.PREF_FORCE_CUR
                end
                mem32[t0 + abi.RotomPrefs.flags] = t1:32
                res:32 = SETTINGS_CHG_PAINT
                ret
            elseif row:32 == 3 then
                // Focus Follows Mouse toggle (PREF_FOCUS_MOUSE)
                t0 = mem64[mut + SettingsMut.prefs]
                if t0 == 0 then
                    goto .ret_zero
                end
                t1:32 = mem32[t0 + abi.RotomPrefs.flags]
                col:32 = t1:32
                col:32 &= abi.PREF_FOCUS_MOUSE
                if col:32 ~= 0 then
                    t1:32 &= ~abi.PREF_FOCUS_MOUSE
                else
                    t1:32 |= abi.PREF_FOCUS_MOUSE
                end
                mem32[t0 + abi.RotomPrefs.flags] = t1:32
                res:32 = SETTINGS_CHG_PAINT
                ret
            elseif row:32 == 4 then
                // Auto-Balance Splits toggle (PREF_AUTOBALANCE)
                t0 = mem64[mut + SettingsMut.prefs]
                if t0 == 0 then
                    goto .ret_zero
                end
                t1:32 = mem32[t0 + abi.RotomPrefs.flags]
                col:32 = t1:32
                col:32 &= abi.PREF_AUTOBALANCE
                if col:32 ~= 0 then
                    t1:32 &= ~abi.PREF_AUTOBALANCE
                else
                    t1:32 |= abi.PREF_AUTOBALANCE
                end
                mem32[t0 + abi.RotomPrefs.flags] = t1:32
                res:32 = SETTINGS_CHG_PAINT
                ret
            elseif row:32 == 5 then
                // Scroll Speed spinbox step (0=dec, 1=inc, range 1..20)
                t0 = mem64[mut + SettingsMut.prefs]
                if t0 == 0 then
                    goto .ret_zero
                end
                t1:32 = mem32[t0 + abi.RotomPrefs.scroll_lines]
                if col:32 == 0 then
                    if t1:32 >u 1 then
                        t1:32 -= 1
                    end
                else
                    if t1:32 <u 20 then
                        t1:32 += 1
                    end
                end
                mem32[t0 + abi.RotomPrefs.scroll_lines] = t1:32
                res:32 = SETTINGS_CHG_PAINT
                ret
            end
        end
    .ret_zero:
        res:32 = 0
        ret
    end

// Helper: _settings_draw_group_card(arg0=UiContext*, arg1=x_px, arg2=y_px, arg3=w_px, arg4=row_count, arg5=dpi)
// Draws a macOS System Settings inset-grouped rounded card with subtle 1px outline and row dividers.
_settings_draw_group_card:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
        let t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0
        let ctx @ abi.s0, rx @ abi.s1, ry @ abi.s2, rw @ abi.s3, nrows @ abi.s4, dpi @ abi.s5

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, locals(card_r: abi.Rect, row_h: u32, ins: u32, di: u32, fill_p: u32), align 16
            ctx = a0
            rx:32 = a1:32
            ry:32 = a2:32
            rw:32 = a3:32
            nrows:32 = a4:32
            dpi:32 = a5:32

            a0:32 = SETTINGS_ROW_H
            a1:32 = dpi:32
            invoke ui.ui_dp
            mem32[stack + frame.row_h] = res:32

            t0:32 = res:32
            t0:32 *= nrows:32
            mem32[stack + frame.card_r + abi.Rect.x] = rx:32
            mem32[stack + frame.card_r + abi.Rect.y] = ry:32
            mem32[stack + frame.card_r + abi.Rect.w] = rw:32
            mem32[stack + frame.card_r + abi.Rect.h] = t0:32

            // Elevated macOS inset-grouped card surface (#FFFFFF in Light, subtle elevated #282B35 in Dark)
            t1:32 = mem32[ctx + ui.UiContext.is_light]
            if t1:32 ~= 0 then
                movi @a0, 0x00FFFFFF
                a1:32 = 255
                invoke blit.premul_rgb
                mem32[stack + frame.fill_p] = res:32
                movi @a0, 0x00000000
                a1:32 = 18
                invoke blit.premul_rgb
                a4:32 = res:32
            else
                movi @a0, 0x00282B35
                a1:32 = 255
                invoke blit.premul_rgb
                mem32[stack + frame.fill_p] = res:32
                movi @a0, 0x00FFFFFF
                a1:32 = 16
                invoke blit.premul_rgb
                a4:32 = res:32
            end

            a0:32 = 9
            a1:32 = dpi:32
            invoke ui.ui_dp
            a2:32 = res:32
            a0 = ctx
            addr_stack @a1, frame.card_r
            a3:32 = mem32[stack + frame.fill_p]
            a5:32 = 0
            invoke ui.ui_round_card

            // Hairline row dividers between rows 1..nrows-1
            a0:32 = 14
            a1:32 = dpi:32
            invoke ui.ui_dp
            mem32[stack + frame.ins] = res:32

            t0:32 = 1
            mem32[stack + frame.di] = t0:32
            while t0:32 <u nrows:32 do
                a2:32 = mem32[stack + frame.row_h]
                a2:32 *= t0:32
                a2:32 += ry:32
                a1:32 = rx:32
                t1:32 = mem32[stack + frame.ins]
                a1:32 += t1:32
                a3:32 = rw:32
                a3:32 -= t1:32
                a3:32 -= t1:32
                a0 = ctx
                invoke ui.ui_divider
                t0:32 = mem32[stack + frame.di]
                t0:32 += 1
                mem32[stack + frame.di] = t0:32
            end
        end
        ret
    end

// Helper: _settings_draw_info_row(arg0=UiContext*, arg1=card_x, arg2=row_y, arg3=card_w, arg4=lbl_cstr, arg5=val_cstr)
// Draws a clean macOS key-value row with left label (fg_pri) and right-aligned value (fg_sec).
_settings_draw_info_row:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
        let t0 @ abi.t0, res @ abi.ret0
        let ctx @ abi.s0, rx @ abi.s1, ry @ abi.s2, rw @ abi.s3, lbl @ abi.s4, val @ abi.s5

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, locals(dpi: u32, ins: u32, text_y: i32, vlen: u32), align 16
            ctx = a0
            rx:32 = a1:32
            ry:32 = a2:32
            rw:32 = a3:32
            lbl = a4
            val = a5

            t0:32 = mem32[ctx + ui.UiContext.dpi]
            mem32[stack + frame.dpi] = t0:32

            a0:32 = 14
            a1:32 = t0:32
            invoke ui.ui_dp
            mem32[stack + frame.ins] = res:32

            a0:32 = SETTINGS_ROW_H - 15
            a0:32 >>= 1
            a1:32 = mem32[stack + frame.dpi]
            invoke ui.ui_dp
            res:32 += ry:32
            mem32[stack + frame.text_y] = res:32

            // Left label
            a0 = lbl
            invoke _settings_cstr_len
            a4:32 = res:32
            a0 = ctx
            a1:32 = rx:32
            t0:32 = mem32[stack + frame.ins]
            a1:32 += t0:32
            a2:32 = mem32[stack + frame.text_y]
            a3 = lbl
            a5:32 = mem32[ctx + ui.UiContext.fg_pri]
            invoke ui.ui_text

            // Right-aligned value
            a0 = val
            invoke _settings_cstr_len
            mem32[stack + frame.vlen] = res:32
            a2:32 = res:32
            a0 = ctx
            a1 = val
            a3:32 = 0
            invoke ui.ui_measure_text
            a1:32 = rx:32
            a1:32 += rw:32
            t0:32 = mem32[stack + frame.ins]
            a1:32 -= t0:32
            a1:32 -= res:32
            a0 = ctx
            a2:32 = mem32[stack + frame.text_y]
            a3 = val
            a4:32 = mem32[stack + frame.vlen]
            a5:32 = mem32[ctx + ui.UiContext.fg_sec]
            invoke ui.ui_text
        end
        ret
    end

// Helper: _settings_draw_sidebar_badge(arg0=UiContext*, arg1=x, arg2=y, arg3=sz, arg4=tab_idx_0_4, arg5=rgb24)
// Draws a crisp pixel-snapped monochrome/accent category icon (zero blurry colored squares!).
_settings_draw_sidebar_badge:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
        let t0 @ abi.t0

        frame save abi.lr, align 16
            t0:32 = a3:32
            t0:32 >>= 1
            a1:32 += t0:32                  // cx = x + sz/2
            a2:32 += t0:32                  // cy = y + sz/2
            a3:32 -= 4                      // crisp 12-14dp optical size inside 18dp slot
            if a3:32 <s 10 then
                a3:32 = 10
            end
            if a4:32 == SETTINGS_TAB_APPEARANCE then
                a4:32 = ui.UI_ICO_SLIDERS
            elseif a4:32 == SETTINGS_TAB_THEMES then
                a4:32 = ui.UI_ICO_PALETTE
            elseif a4:32 == SETTINGS_TAB_TYPOGRAPHY then
                a4:32 = ui.UI_ICO_TYPE
            elseif a4:32 == SETTINGS_TAB_LAYOUT then
                a4:32 = ui.UI_ICO_SPLIT_V
            elseif a4:32 == SETTINGS_TAB_PROFILES then
                a4:32 = ui.UI_ICO_LAYERS
            elseif a4:32 == SETTINGS_TAB_TERMINAL then
                a4:32 = ui.UI_ICO_TERMINAL
            else
                a4:32 = ui.UI_ICO_KEYS
            end
            invoke ui.ui_px_icon
        end
        ret
    end

// 3. settings_paint(arg0=abi.Surface*, arg1=SettingsState*, arg2=SettingsMut*)
settings_paint:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
        let t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0, res1 @ abi.ret1
        let surf @ abi.s0, st @ abi.s1, mut @ abi.s2, px @ abi.s3, py @ abi.s4, dpi @ abi.s5

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, locals(uictx: ui.UiContext, prect: abi.Rect, wrect: abi.Rect, brect: abi.Rect, pct_buf: u8[24], tmp_ptr: u64, pw: u32, ph: u32, sb_w: u32, hdr_h: u32, rad: u32, tab_i: u32, active_tab: u32, row_i: u32, col_i: u32, cur_val: u32, row_y: i32, row_h: u32, seg_y: i32, seg_h: u32, grp_x: i32, grp_w: u32, lbl_x: i32, lbl_dy: i32, ctrl_x: i32, ctrl_w: u32, accent: u32, fill_p: u32, cl_cx: i32, cl_cy: i32), align 16
            if a0 == 0 then
                goto .done
            end
            if a1 == 0 then
                goto .done
            end
            if a2 == 0 then
                goto .done
            end
            t0:32 = mem32[a1 + SettingsState.open]
            if t0:32 == 0 then
                goto .done
            end

            surf = a0
            st = a1
            mut = a2

            t0:32 = mem32[st + SettingsState.active_tab]
            if t0:32 >=u SETTINGS_TAB_COUNT then
                t0:32 = 0
                mem32[st + SettingsState.active_tab] = t0:32
            end
            mem32[stack + frame.active_tab] = t0:32

            // Resolve active accent RGB (honoring custom hex override when PREF_CUSTOM_ACC is set)
            a0:32 = mem32[mut + SettingsMut.ui_style]
            a1:32 = mem32[mut + SettingsMut.ui_flags]
            invoke paint._paint_resolve_accent_rgb
            t0 = mem64[mut + SettingsMut.prefs]
            if t0 ~= 0 then
                t1:32 = mem32[t0 + abi.RotomPrefs.flags]
                t1:32 &= abi.PREF_CUSTOM_ACC
                if t1:32 ~= 0 then
                    res:32 = mem32[t0 + abi.RotomPrefs.custom_acc]
                end
            end
            mem32[stack + frame.accent] = res:32

            // Initialize reusable UiContext
            addr_stack @a0, frame.uictx
            a1 = surf
            a2:32 = mem32[mut + SettingsMut.ui_flags]
            a3:32 = mem32[stack + frame.accent]
            a4:32 = mem32[mut + SettingsMut.bg_alpha]
            invoke ui.ui_ctx_init
            dpi:32 = mem32[stack + frame.uictx + ui.UiContext.dpi]

            // 1. Soft backdrop scrim dimming terminal behind Settings window
            a0:32 = 0
            a1:32 = 108
            t0:32 = mem32[stack + frame.uictx + ui.UiContext.is_light]
            if t0:32 ~= 0 then
                a1:32 = 82
            end
            invoke blit.premul_rgb
            a5:32 = res:32
            addr_stack @a0, frame.uictx
            a1:32 = 0
            a2:32 = 0
            a3:32 = mem32[surf + abi.Surface.width]
            a4:32 = mem32[surf + abi.Surface.height]
            invoke blit.blend_color_rect

            // 2. Compute centered macOS System Settings window rect
            a0:32 = mem32[surf + abi.Surface.width]
            a1:32 = mem32[surf + abi.Surface.height]
            a2:32 = dpi:32
            addr_stack @a3, frame.prect
            invoke settings_panel_rect
            px:32 = mem32[stack + frame.prect + abi.Rect.x]
            py:32 = mem32[stack + frame.prect + abi.Rect.y]
            t0:32 = mem32[stack + frame.prect + abi.Rect.w]
            mem32[stack + frame.pw] = t0:32
            t0:32 = mem32[stack + frame.prect + abi.Rect.h]
            mem32[stack + frame.ph] = t0:32

            a0:32 = SETTINGS_SIDEBAR_W
            a1:32 = dpi:32
            invoke ui.ui_dp
            mem32[stack + frame.sb_w] = res:32

            a0:32 = SETTINGS_HDR_H
            a1:32 = dpi:32
            invoke ui.ui_dp
            mem32[stack + frame.hdr_h] = res:32

            a0:32 = 12
            a1:32 = dpi:32
            invoke ui.ui_dp
            mem32[stack + frame.rad] = res:32

            // 3. Draw solid 12dp AA rounded macOS Settings window shell with feathered drop shadow
            a0:32 = mem32[stack + frame.uictx + ui.UiContext.panel_bg]
            a1:32 = 255
            invoke blit.premul_rgb
            mem32[stack + frame.fill_p] = res:32

            t0:32 = mem32[stack + frame.uictx + ui.UiContext.is_light]
            if t0:32 ~= 0 then
                movi @a0, 0x00000000
                a1:32 = 38
            else
                movi @a0, 0x00FFFFFF
                a1:32 = 28
            end
            invoke blit.premul_rgb
            a4:32 = res:32

            addr_stack @a0, frame.uictx
            addr_stack @a1, frame.prect
            a2:32 = mem32[stack + frame.rad]
            a3:32 = mem32[stack + frame.fill_p]
            a5:32 = 84
            invoke ui.ui_round_card

            // 4. Draw left macOS System Settings sidebar pane clipped strictly to left rounded corners!
            addr_stack @a0, frame.uictx
            a1:32 = px:32
            a1:32 += 1
            a2:32 = py:32
            a2:32 += 1
            a3:32 = px:32
            t0:32 = mem32[stack + frame.sb_w]
            a3:32 += t0:32
            a4:32 = py:32
            t0:32 = mem32[stack + frame.ph]
            a4:32 += t0:32
            a4:32 -= 1
            invoke blit.blit_set_clip

            t0:32 = mem32[stack + frame.uictx + ui.UiContext.is_light]
            if t0:32 ~= 0 then
                movi @a5, 0xFFEAEAEF            // macOS Light System Settings sidebar surface
            else
                movi @a5, 0xFF1A1C23            // macOS Dark System Settings sidebar surface
            end
            addr_stack @a0, frame.uictx
            a1:32 = px:32
            a1:32 += 1
            a2:32 = py:32
            a2:32 += 1
            a3:32 = mem32[stack + frame.ph]
            a3:32 -= 2
            a3:32 <<= 16
            t0:32 = mem32[stack + frame.pw]
            t0:32 -= 2
            a3:32 |= t0:32
            a4:32 = mem32[stack + frame.rad]
            if a4:32 >u 0 then
                a4:32 -= 1
            end
            invoke blit.fill_round_rect_aa

            // Restore full-surface clip
            addr_stack @a0, frame.uictx
            a1:32 = 0
            a2:32 = 0
            a3:32 = mem32[surf + abi.Surface.width]
            a4:32 = mem32[surf + abi.Surface.height]
            invoke blit.blit_set_clip

            // Subtle elementary OS sculpted header sheen along detail top bar + 1px inner top highlight
            t0:32 = mem32[stack + frame.uictx + ui.UiContext.is_light]
            if t0:32 ~= 0 then
                movi @a4, (255 << 24) | ui.UI_LITE_HDR_TOP
                movi @a5, ui.UI_LITE_HDR_BOT
            else
                movi @a4, (255 << 24) | ui.UI_DARK_HDR_TOP
                movi @a5, ui.UI_DARK_PANEL_BG
            end
            a1:32 = px:32
            t1:32 = mem32[stack + frame.sb_w]
            a1:32 += t1:32
            a1:32 += 1
            a2:32 = py:32
            a2:32 += 1
            t0:32 = mem32[stack + frame.pw]
            t0:32 -= t1:32
            t1:32 = mem32[stack + frame.rad]
            t0:32 -= t1:32
            if t0:32 >s 16 then
                a3:32 = mem32[stack + frame.hdr_h]
                a3:32 -= 2
                a3:32 <<= 16
                a3:32 |= t0:32
                addr_stack @a0, frame.uictx
                invoke ui.ui_vgrad_rect
            end

            // Crisp 1px inner top specular rim along modal top edge
            t0:32 = mem32[stack + frame.rad]
            t1:32 = mem32[stack + frame.pw]
            t1:32 -= t0:32
            t1:32 -= t0:32
            if t1:32 >s 8 then
                a1:32 = px:32
                a1:32 += t0:32
                a2:32 = py:32
                a2:32 += 1
                a3:32 = t1:32
                a4:32 = 1
                t0:32 = mem32[stack + frame.uictx + ui.UiContext.is_light]
                if t0:32 ~= 0 then
                    movi @a5, 0xC8C8C8C8            // premul white @ 200
                else
                    movi @a5, 0x18181818            // premul white @ 24
                end
                addr_stack @a0, frame.uictx
                invoke blit.blend_color_rect
            end

            // Crisp 1px vertical sidebar divider
            t0:32 = mem32[stack + frame.uictx + ui.UiContext.is_light]
            if t0:32 ~= 0 then
                movi @a0, 0x00000000
                a1:32 = 24
            else
                movi @a0, 0x00FFFFFF
                a1:32 = 20
            end
            invoke blit.premul_rgb
            a5:32 = res:32
            addr_stack @a0, frame.uictx
            a1:32 = px:32
            t0:32 = mem32[stack + frame.sb_w]
            a1:32 += t0:32
            a2:32 = py:32
            a2:32 += 1
            a3:32 = 1
            a4:32 = mem32[stack + frame.ph]
            a4:32 -= 2
            invoke blit.blend_color_rect

            // Sidebar top caption ("Settings")
            a0:32 = 18
            a1:32 = dpi:32
            invoke ui.ui_dp
            mem32[stack + frame.cur_val] = res:32
            a0:32 = 15
            a1:32 = dpi:32
            invoke ui.ui_dp
            a2:32 = py:32
            a2:32 += res:32
            a1:32 = px:32
            t0:32 = mem32[stack + frame.cur_val]
            a1:32 += t0:32
            addr_stack @a0, frame.uictx
            addr.near @a3, s_sb_title
            a4:32 = 8
            a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_sec]
            invoke ui.ui_text

            // 5. Render 3 macOS Sidebar Navigation Tabs (Appearance, Terminal, Shortcuts)
            t0:32 = 0
            mem32[stack + frame.tab_i] = t0:32
        .sb_loop:
            t0:32 = mem32[stack + frame.tab_i]
            if t0:32 >=u SETTINGS_TAB_COUNT then
                goto .draw_detail_hdr
            end

            // Pill rect: x = px + dp(10), y = py + dp(SB_Y0 + tab_i * SB_STEP), w = sb_w - dp(20), h = dp(SB_H)
            a0:32 = SETTINGS_SB_STEP
            a0:32 *= t0:32
            a0:32 += SETTINGS_SB_Y0
            a1:32 = dpi:32
            invoke ui.ui_dp
            res:32 += py:32
            mem32[stack + frame.brect + abi.Rect.y] = res:32

            a0:32 = 10
            a1:32 = dpi:32
            invoke ui.ui_dp
            t1:32 = px:32
            t1:32 += res:32
            mem32[stack + frame.brect + abi.Rect.x] = t1:32
            t1:32 = mem32[stack + frame.sb_w]
            t1:32 -= res:32
            t1:32 -= res:32
            mem32[stack + frame.brect + abi.Rect.w] = t1:32

            a0:32 = SETTINGS_SB_H
            a1:32 = dpi:32
            invoke ui.ui_dp
            mem32[stack + frame.brect + abi.Rect.h] = res:32

            // Selected pill (calm accent@16% tint) or hover pill (subtle tint)
            t0:32 = mem32[stack + frame.tab_i]
            t1:32 = mem32[stack + frame.active_tab]
            if t0:32 == t1:32 then
                a0:32 = mem32[stack + frame.accent]
                a1:32 = 42
                invoke blit.premul_rgb
                mem32[stack + frame.fill_p] = res:32
                a0:32 = 6
                a1:32 = dpi:32
                invoke ui.ui_dp
                a4:32 = res:32
                addr_stack @a0, frame.uictx
                a1:32 = mem32[stack + frame.brect + abi.Rect.x]
                a2:32 = mem32[stack + frame.brect + abi.Rect.y]
                a3:32 = mem32[stack + frame.brect + abi.Rect.h]
                a3:32 <<= 16
                t1:32 = mem32[stack + frame.brect + abi.Rect.w]
                a3:32 |= t1:32
                a5:32 = mem32[stack + frame.fill_p]
                invoke blit.fill_round_rect_aa
            else
                t1:32 = mem32[st + SettingsState.hover_tab]
                t0:32 += 1
                if t0:32 == t1:32 then
                    t1:32 = mem32[stack + frame.uictx + ui.UiContext.is_light]
                    if t1:32 ~= 0 then
                        movi @a0, 0x00000000
                        a1:32 = 14
                    else
                        movi @a0, 0x00FFFFFF
                        a1:32 = 14
                    end
                    invoke blit.premul_rgb
                    a5:32 = res:32
                    a0:32 = 6
                    a1:32 = dpi:32
                    invoke ui.ui_dp
                    a4:32 = res:32
                    addr_stack @a0, frame.uictx
                    a1:32 = mem32[stack + frame.brect + abi.Rect.x]
                    a2:32 = mem32[stack + frame.brect + abi.Rect.y]
                    a3:32 = mem32[stack + frame.brect + abi.Rect.h]
                    a3:32 <<= 16
                    t1:32 = mem32[stack + frame.brect + abi.Rect.w]
                    a3:32 |= t1:32
                    invoke blit.fill_round_rect_aa
                end
            end

            // Crisp pixel-snapped category icon inside sidebar pill
            a0:32 = 18
            a1:32 = dpi:32
            invoke ui.ui_dp
            mem32[stack + frame.cur_val] = res:32

            a0:32 = 8
            a1:32 = dpi:32
            invoke ui.ui_dp
            a1:32 = mem32[stack + frame.brect + abi.Rect.x]
            a1:32 += res:32
            a2:32 = mem32[stack + frame.brect + abi.Rect.h]
            t1:32 = mem32[stack + frame.cur_val]
            a2:32 -= t1:32
            a2:32 >>= 1
            t0:32 = mem32[stack + frame.brect + abi.Rect.y]
            a2:32 += t0:32
            a3:32 = t1:32
            a4:32 = mem32[stack + frame.tab_i]
            t0:32 = mem32[stack + frame.active_tab]
            if a4:32 == t0:32 then
                a5:32 = mem32[stack + frame.accent]
            else
                a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_sec]
            end
            addr_stack @a0, frame.uictx
            invoke _settings_draw_sidebar_badge

            // Category label
            a0:32 = 34
            a1:32 = dpi:32
            invoke ui.ui_dp
            mem32[stack + frame.cur_val] = res:32

            a0:32 = 15
            a1:32 = dpi:32
            invoke ui.ui_dp
            a2:32 = mem32[stack + frame.brect + abi.Rect.h]
            a2:32 -= res:32
            a2:32 >>= 1
            t0:32 = mem32[stack + frame.brect + abi.Rect.y]
            a2:32 += t0:32

            a1:32 = mem32[stack + frame.brect + abi.Rect.x]
            t0:32 = mem32[stack + frame.cur_val]
            a1:32 += t0:32

            t0:32 = mem32[stack + frame.tab_i]
            if t0:32 == SETTINGS_TAB_APPEARANCE then
                addr.near @a3, s_tab_app
                a4:32 = 10
            elseif t0:32 == SETTINGS_TAB_THEMES then
                addr.near @a3, s_tab_thm
                a4:32 = 6
            elseif t0:32 == SETTINGS_TAB_TYPOGRAPHY then
                addr.near @a3, s_tab_typ
                a4:32 = 10
            elseif t0:32 == SETTINGS_TAB_LAYOUT then
                addr.near @a3, s_tab_lay
                a4:32 = 12
            elseif t0:32 == SETTINGS_TAB_PROFILES then
                addr.near @a3, s_tab_prf
                a4:32 = 8
            elseif t0:32 == SETTINGS_TAB_TERMINAL then
                addr.near @a3, s_tab_trm
                a4:32 = 8
            else
                addr.near @a3, s_tab_key
                a4:32 = 9
            end
            a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_sec]
            t1:32 = mem32[stack + frame.active_tab]
            if t0:32 == t1:32 then
                a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_pri]
            end
            addr_stack @a0, frame.uictx
            invoke ui.ui_text

            t0:32 = mem32[stack + frame.tab_i]
            t0:32 += 1
            mem32[stack + frame.tab_i] = t0:32
            goto .sb_loop

        // 6. Right Detail Pane Header (Active Tab Title + Top-Right Close Button)
        .draw_detail_hdr:
            a0:32 = SETTINGS_GRP_X + 2
            a1:32 = dpi:32
            invoke ui.ui_dp
            mem32[stack + frame.cur_val] = res:32

            a0:32 = 17
            a1:32 = dpi:32
            invoke ui.ui_dp
            a2:32 = mem32[stack + frame.hdr_h]
            a2:32 -= res:32
            a2:32 >>= 1
            a2:32 += py:32

            a1:32 = px:32
            t0:32 = mem32[stack + frame.cur_val]
            a1:32 += t0:32
            t0:32 = mem32[stack + frame.active_tab]
            if t0:32 == SETTINGS_TAB_APPEARANCE then
                addr.near @a3, s_tab_app
                a4:32 = 10
            elseif t0:32 == SETTINGS_TAB_THEMES then
                addr.near @a3, s_tab_thm
                a4:32 = 6
            elseif t0:32 == SETTINGS_TAB_TYPOGRAPHY then
                addr.near @a3, s_tab_typ
                a4:32 = 10
            elseif t0:32 == SETTINGS_TAB_LAYOUT then
                addr.near @a3, s_tab_lay
                a4:32 = 12
            elseif t0:32 == SETTINGS_TAB_PROFILES then
                addr.near @a3, s_tab_prf
                a4:32 = 8
            elseif t0:32 == SETTINGS_TAB_TERMINAL then
                addr.near @a3, s_tab_trm
                a4:32 = 8
            else
                addr.near @a3, s_tab_key
                a4:32 = 9
            end
            a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_pri]
            a5:32 |= 0x01000000             // 13pt title tier
            addr_stack @a0, frame.uictx
            invoke ui.ui_text

            // Top-right close 'x' button with circular AA hover pill
            a0:32 = 22
            a1:32 = dpi:32
            invoke ui.ui_dp
            t0:32 = px:32
            t1:32 = mem32[stack + frame.pw]
            t0:32 += t1:32
            t0:32 -= res:32
            mem32[stack + frame.cl_cx] = t0:32
            t1:32 = mem32[stack + frame.hdr_h]
            t1:32 >>= 1
            t1:32 += py:32
            mem32[stack + frame.cl_cy] = t1:32

            t0:32 = mem32[st + SettingsState.hover_col]
            t1:32 = -2
            if t0:32 == t1:32 then
                t0:32 = mem32[stack + frame.uictx + ui.UiContext.is_light]
                if t0:32 ~= 0 then
                    movi @a0, 0x00000000
                    a1:32 = 20
                else
                    movi @a0, 0x00FFFFFF
                    a1:32 = 24
                end
                invoke blit.premul_rgb
                a4:32 = res:32
                a0:32 = 11
                a1:32 = dpi:32
                invoke ui.ui_dp
                a3:32 = res:32
                addr_stack @a0, frame.uictx
                a1:32 = mem32[stack + frame.cl_cx]
                a2:32 = mem32[stack + frame.cl_cy]
                invoke blit.fill_disc_aa
            end

            a0:32 = 10
            a1:32 = dpi:32
            invoke ui.ui_dp
            a3:32 = res:32
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.cl_cx]
            a2:32 = mem32[stack + frame.cl_cy]
            a4:32 = mem32[stack + frame.uictx + ui.UiContext.fg_sec]
            t0:32 = mem32[st + SettingsState.hover_col]
            t1:32 = -2
            if t0:32 == t1:32 then
                a4:32 = mem32[stack + frame.uictx + ui.UiContext.fg_pri]
            end
            invoke ui.ui_icon_close

            // Precompute scaled detail-pane column metrics
            a0:32 = SETTINGS_GRP_X
            a1:32 = dpi:32
            invoke ui.ui_dp
            res:32 += px:32
            mem32[stack + frame.grp_x] = res:32

            a0:32 = SETTINGS_GRP_W
            a1:32 = dpi:32
            invoke ui.ui_dp
            mem32[stack + frame.grp_w] = res:32

            a0:32 = SETTINGS_ROW_H
            a1:32 = dpi:32
            invoke ui.ui_dp
            mem32[stack + frame.row_h] = res:32

            a0:32 = SETTINGS_SEG_H
            a1:32 = dpi:32
            invoke ui.ui_dp
            mem32[stack + frame.seg_h] = res:32

            a0:32 = SETTINGS_GRP_X + 14
            a1:32 = dpi:32
            invoke ui.ui_dp
            res:32 += px:32
            mem32[stack + frame.lbl_x] = res:32

            a0:32 = 15
            a1:32 = dpi:32
            invoke ui.ui_dp
            t0:32 = mem32[stack + frame.row_h]
            t0:32 -= res:32
            t0:32 >>= 1
            mem32[stack + frame.lbl_dy] = t0:32

            a0:32 = SETTINGS_CTRL_X
            a1:32 = dpi:32
            invoke ui.ui_dp
            res:32 += px:32
            mem32[stack + frame.ctrl_x] = res:32

            a0:32 = SETTINGS_CTRL_W
            a1:32 = dpi:32
            invoke ui.ui_dp
            mem32[stack + frame.ctrl_w] = res:32

            // Dispatch detail pane rendering by active tab!
            t0:32 = mem32[stack + frame.active_tab]
            if t0:32 == SETTINGS_TAB_APPEARANCE then
                goto .paint_tab_appearance
            elseif t0:32 == SETTINGS_TAB_THEMES then
                goto .paint_tab_themes
            elseif t0:32 == SETTINGS_TAB_TYPOGRAPHY then
                goto .paint_tab_typography
            elseif t0:32 == SETTINGS_TAB_LAYOUT then
                goto .paint_tab_layout
            elseif t0:32 == SETTINGS_TAB_PROFILES then
                goto .paint_tab_profiles
            elseif t0:32 == SETTINGS_TAB_TERMINAL then
                goto .paint_tab_terminal
            else
                goto .paint_tab_shortcuts
            end

        // ====================================================================
        // TAB 0: APPEARANCE (Theme & Color + Window Chrome)
        // ====================================================================
        .paint_tab_appearance:
            // Section 0 caption: "Theme & Color"
            a0:32 = 48
            a1:32 = dpi:32
            invoke ui.ui_dp
            a2:32 = py:32
            a2:32 += res:32
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.lbl_x]
            addr.near @a3, s_sec_theme
            a4:32 = 13
            a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_sec]
            a5:32 |= 0x02000000
            invoke ui.ui_text

            // Group 0 card (3 rows)
            a0:32 = SETTINGS_APP_G0_Y
            a1:32 = dpi:32
            invoke ui.ui_dp
            a2:32 = py:32
            a2:32 += res:32
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.grp_x]
            a3:32 = mem32[stack + frame.grp_w]
            a4:32 = 3
            a5:32 = dpi:32
            invoke _settings_draw_group_card

            // Section 1 caption: "Window Chrome"
            a0:32 = 190
            a1:32 = dpi:32
            invoke ui.ui_dp
            a2:32 = py:32
            a2:32 += res:32
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.lbl_x]
            addr.near @a3, s_sec_chrome
            a4:32 = 13
            a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_sec]
            a5:32 |= 0x02000000
            invoke ui.ui_text

            // Group 1 card (4 rows: Window Style, Window Controls, Corners, Sculpted Edges)
            a0:32 = SETTINGS_APP_G1_Y
            a1:32 = dpi:32
            invoke ui.ui_dp
            a2:32 = py:32
            a2:32 += res:32
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.grp_x]
            a3:32 = mem32[stack + frame.grp_w]
            a4:32 = 4
            a5:32 = dpi:32
            invoke _settings_draw_group_card

            // Render all 6 Appearance rows
            t0:32 = 0
            mem32[stack + frame.row_i] = t0:32
        .app_row_loop:
            t0:32 = mem32[stack + frame.row_i]
            if t0:32 >=u SETTINGS_APP_ROWS then
                goto .draw_footer
            end

            a0:32 = SETTINGS_TAB_APPEARANCE
            a1:32 = t0:32
            invoke _settings_row_logical_y
            a0:32 = res:32
            a1:32 = dpi:32
            invoke ui.ui_dp
            res:32 += py:32
            mem32[stack + frame.row_y] = res:32

            t1:32 = mem32[stack + frame.row_h]
            t0:32 = mem32[stack + frame.seg_h]
            t1:32 -= t0:32
            t1:32 >>= 1
            t0:32 = mem32[stack + frame.row_y]
            t1:32 += t0:32
            mem32[stack + frame.seg_y] = t1:32

            // Keyboard focus indicator pill
            t0:32 = mem32[stack + frame.row_i]
            t1:32 = mem32[st + SettingsState.sel_row]
            if t0:32 == t1:32 then
                a0:32 = SETTINGS_GRP_X + 6
                a1:32 = dpi:32
                invoke ui.ui_dp
                a1:32 = px:32
                a1:32 += res:32
                a2:32 = mem32[stack + frame.seg_y]
                a2:32 += 5
                a3:32 = mem32[stack + frame.seg_h]
                a3:32 -= 10
                a3:32 <<= 16
                a3:32 |= 3
                a4:32 = 1
                a5:32 = mem32[stack + frame.accent]
                a5:32 |= 0xFF000000
                addr_stack @a0, frame.uictx
                invoke blit.fill_round_rect_aa
            end

            t0:32 = mem32[stack + frame.row_i]
            if t0:32 == 0 then
                goto .a0_theme
            elseif t0:32 == 1 then
                goto .a1_accent
            elseif t0:32 == 2 then
                goto .a2_opacity
            elseif t0:32 == 3 then
                goto .a3_style
            elseif t0:32 == 4 then
                goto .a4_ctrls
            elseif t0:32 == 5 then
                goto .a5_corners
            else
                goto .a6_sculpt
            end

        // ---- Appearance Row 0: Color Theme ----
        .a0_theme:
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.lbl_x]
            a2:32 = mem32[stack + frame.row_y]
            t0:32 = mem32[stack + frame.lbl_dy]
            a2:32 += t0:32
            addr.near @a3, s_lbl_thm
            a4:32 = 11
            a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_pri]
            invoke ui.ui_text

            t0:32 = mem32[stack + frame.ctrl_x]
            mem32[stack + frame.wrect + abi.Rect.x] = t0:32
            t0:32 = mem32[stack + frame.seg_y]
            mem32[stack + frame.wrect + abi.Rect.y] = t0:32
            t0:32 = mem32[stack + frame.ctrl_w]
            mem32[stack + frame.wrect + abi.Rect.w] = t0:32
            t0:32 = mem32[stack + frame.seg_h]
            mem32[stack + frame.wrect + abi.Rect.h] = t0:32
            a0:32 = 7
            a1:32 = dpi:32
            invoke ui.ui_dp
            a2:32 = res:32
            addr_stack @a0, frame.uictx
            addr_stack @a1, frame.wrect
            invoke ui.ui_well

            t0:32 = mem32[mut + SettingsMut.ui_flags]
            t0:32 &= abi.UI_THEME_MASK
            t0:32 >>= abi.UI_THEME_SHIFT
            mem32[stack + frame.cur_val] = t0:32

            t0:32 = 0
            mem32[stack + frame.col_i] = t0:32
            while t0:32 <u 4 do
                a0:32 = 72
                a0:32 *= t0:32
                a0:32 += 2
                a1:32 = dpi:32
                invoke ui.ui_dp
                t1:32 = mem32[stack + frame.ctrl_x]
                res:32 += t1:32
                mem32[stack + frame.brect + abi.Rect.x] = res:32
                a0:32 = 68
                a1:32 = dpi:32
                invoke ui.ui_dp
                mem32[stack + frame.brect + abi.Rect.w] = res:32
                t1:32 = mem32[stack + frame.seg_y]
                t1:32 += 2
                mem32[stack + frame.brect + abi.Rect.y] = t1:32
                t1:32 = mem32[stack + frame.seg_h]
                t1:32 -= 4
                mem32[stack + frame.brect + abi.Rect.h] = t1:32

                t0:32 = mem32[stack + frame.col_i]
                if t0:32 == 0 then
                    addr.near @a2, s_th_aut
                elseif t0:32 == 1 then
                    addr.near @a2, s_th_grp
                elseif t0:32 == 2 then
                    addr.near @a2, s_th_lit
                else
                    addr.near @a2, s_th_obs
                end
                a3:32 = ui.UI_BTN_SUBTLE
                t1:32 = mem32[stack + frame.cur_val]
                if t0:32 == t1:32 then
                    a3:32 = ui.UI_BTN_THUMB
                else
                    t1:32 = mem32[st + SettingsState.hover_row]
                    if t1:32 == 0 then
                        t1:32 = mem32[st + SettingsState.hover_col]
                        if t1:32 == t0:32 then
                            a3:32 = ui.UI_BTN_HOVER
                        end
                    end
                end
                addr_stack @a0, frame.uictx
                addr_stack @a1, frame.brect
                invoke ui.ui_button

                t0:32 = mem32[stack + frame.col_i]
                t0:32 += 1
                mem32[stack + frame.col_i] = t0:32
            end
            goto .app_next_row

        // ---- Appearance Row 1: Accent Color ----
        .a1_accent:
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.lbl_x]
            a2:32 = mem32[stack + frame.row_y]
            t0:32 = mem32[stack + frame.lbl_dy]
            a2:32 += t0:32
            addr.near @a3, s_lbl_acc
            a4:32 = 12
            a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_pri]
            invoke ui.ui_text

            t0:32 = mem32[mut + SettingsMut.ui_flags]
            t0:32 &= abi.UI_ACCENT_MASK
            t0:32 >>= abi.UI_ACCENT_SHIFT
            mem32[stack + frame.cur_val] = t0:32

            t0:32 = 0
            mem32[stack + frame.col_i] = t0:32
            while t0:32 <u abi.ACCENT_COUNT do
                a0:32 = 32
                a0:32 *= t0:32
                a0:32 += 132
                a1:32 = dpi:32
                invoke ui.ui_dp
                t1:32 = mem32[stack + frame.ctrl_x]
                res:32 += t1:32
                mem32[stack + frame.brect + abi.Rect.x] = res:32
                a0:32 = 28
                a1:32 = dpi:32
                invoke ui.ui_dp
                mem32[stack + frame.brect + abi.Rect.w] = res:32
                t1:32 = mem32[stack + frame.row_y]
                mem32[stack + frame.brect + abi.Rect.y] = t1:32
                t1:32 = mem32[stack + frame.row_h]
                mem32[stack + frame.brect + abi.Rect.h] = t1:32

                t0:32 = mem32[stack + frame.col_i]
                a0:32 = abi.STYLE_MAVERICKS
                a1:32 = t0:32
                a1:32 <<= abi.UI_ACCENT_SHIFT
                a1:32 |= abi.UI_FLAG_SETTINGS_BTN
                invoke paint._paint_resolve_accent_rgb
                a2:32 = res:32

                t0:32 = mem32[stack + frame.col_i]
                a3:32 = 0
                t1:32 = mem32[stack + frame.cur_val]
                if t0:32 == t1:32 then
                    a3:32 = ui.UI_BTN_ACTIVE
                else
                    t1:32 = mem32[st + SettingsState.hover_row]
                    if t1:32 == 1 then
                        t1:32 = mem32[st + SettingsState.hover_col]
                        if t1:32 == t0:32 then
                            a3:32 = ui.UI_BTN_HOVER
                        end
                    end
                end
                addr_stack @a0, frame.uictx
                addr_stack @a1, frame.brect
                invoke ui.ui_swatch

                t0:32 = mem32[stack + frame.col_i]
                t0:32 += 1
                mem32[stack + frame.col_i] = t0:32
            end

            // Custom #RRGGBB Accent hex input to the left of the 5 preset swatches (ctrl_x + 0..112)
            t0:32 = mem32[stack + frame.ctrl_x]
            mem32[stack + frame.brect + abi.Rect.x] = t0:32
            t0:32 = mem32[stack + frame.seg_y]
            mem32[stack + frame.brect + abi.Rect.y] = t0:32
            a0:32 = 112
            a1:32 = dpi:32
            invoke ui.ui_dp
            mem32[stack + frame.brect + abi.Rect.w] = res:32
            t0:32 = mem32[stack + frame.seg_h]
            mem32[stack + frame.brect + abi.Rect.h] = t0:32

            t0:32 = mem32[st + SettingsState.edit_field]
            if t0:32 == EDIT_ACCENT_HEX then
                a3 = st
                a3 += SettingsState.edit_buf
                a4:32 = 1
            else
                a0:32 = mem32[stack + frame.accent]
                addr_stack @a1, frame.pct_buf
                invoke _settings_fmt_hex6
                addr_stack @a3, frame.pct_buf
                a4:32 = 0
            end
            addr_stack @a0, frame.uictx
            addr_stack @a1, frame.brect
            a2:32 = mem32[stack + frame.accent]
            invoke ui.ui_hex_input
            goto .app_next_row

        // ---- Appearance Row 2: Opacity (Slider + Direct-Typable % Box) ----
        .a2_opacity:
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.lbl_x]
            a2:32 = mem32[stack + frame.row_y]
            t0:32 = mem32[stack + frame.lbl_dy]
            a2:32 += t0:32
            addr.near @a3, s_lbl_alp
            a4:32 = 7
            a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_pri]
            invoke ui.ui_text

            a0:32 = 8
            a1:32 = dpi:32
            invoke ui.ui_dp
            t1:32 = mem32[stack + frame.ctrl_x]
            res:32 += t1:32
            mem32[stack + frame.wrect + abi.Rect.x] = res:32
            t1:32 = mem32[stack + frame.row_y]
            mem32[stack + frame.wrect + abi.Rect.y] = t1:32
            a0:32 = 216
            a1:32 = dpi:32
            invoke ui.ui_dp
            mem32[stack + frame.wrect + abi.Rect.w] = res:32
            t1:32 = mem32[stack + frame.row_h]
            mem32[stack + frame.wrect + abi.Rect.h] = t1:32

            addr_stack @a0, frame.uictx
            addr_stack @a1, frame.wrect
            a2:32 = mem32[mut + SettingsMut.bg_alpha]
            a3:32 = abi.MIN_BG_ALPHA
            a4:32 = abi.MAX_BG_ALPHA
            invoke ui.ui_slider

            // Clickable / direct-typable % box on right (ctrl_x + 234..288)
            a0:32 = 234
            a1:32 = dpi:32
            invoke ui.ui_dp
            t1:32 = mem32[stack + frame.ctrl_x]
            res:32 += t1:32
            mem32[stack + frame.brect + abi.Rect.x] = res:32
            t1:32 = mem32[stack + frame.seg_y]
            mem32[stack + frame.brect + abi.Rect.y] = t1:32
            a0:32 = 54
            a1:32 = dpi:32
            invoke ui.ui_dp
            mem32[stack + frame.brect + abi.Rect.w] = res:32
            t1:32 = mem32[stack + frame.seg_h]
            mem32[stack + frame.brect + abi.Rect.h] = t1:32

            t0:32 = mem32[st + SettingsState.edit_field]
            if t0:32 == EDIT_OPACITY then
                a2 = st
                a2 += SettingsState.edit_buf
                a4:32 = 1
            else
                a0:32 = mem32[mut + SettingsMut.bg_alpha]
                t1:32 = 100
                a0:32 *= t1:32
                a0:32 += 127
                a1:32 = 255
                invoke _settings_udiv32
                a0:32 = res:32
                addr.near @a1, s_suf_pct
                addr_stack @a2, frame.pct_buf
                invoke _settings_fmt_u32_suf
                addr_stack @a2, frame.pct_buf
                a4:32 = 0
            end
            addr_stack @a0, frame.uictx
            addr_stack @a1, frame.brect
            a3 = 0
            invoke ui.ui_text_input
            goto .app_next_row

        // ---- Appearance Row 3: Window Style ----
        .a3_style:
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.lbl_x]
            a2:32 = mem32[stack + frame.row_y]
            t0:32 = mem32[stack + frame.lbl_dy]
            a2:32 += t0:32
            addr.near @a3, s_lbl_style
            a4:32 = 12
            a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_pri]
            invoke ui.ui_text

            t0:32 = mem32[stack + frame.ctrl_x]
            mem32[stack + frame.wrect + abi.Rect.x] = t0:32
            t0:32 = mem32[stack + frame.seg_y]
            mem32[stack + frame.wrect + abi.Rect.y] = t0:32
            t0:32 = mem32[stack + frame.ctrl_w]
            mem32[stack + frame.wrect + abi.Rect.w] = t0:32
            t0:32 = mem32[stack + frame.seg_h]
            mem32[stack + frame.wrect + abi.Rect.h] = t0:32
            a0:32 = 7
            a1:32 = dpi:32
            invoke ui.ui_dp
            a2:32 = res:32
            addr_stack @a0, frame.uictx
            addr_stack @a1, frame.wrect
            invoke ui.ui_well

            t0:32 = mem32[mut + SettingsMut.ui_style]
            if t0:32 >=u abi.STYLE_COUNT then
                t0:32 = 0
            end
            mem32[stack + frame.cur_val] = t0:32

            t0:32 = 0
            mem32[stack + frame.col_i] = t0:32
            while t0:32 <u 4 do
                a0:32 = 72
                a0:32 *= t0:32
                a0:32 += 2
                a1:32 = dpi:32
                invoke ui.ui_dp
                t1:32 = mem32[stack + frame.ctrl_x]
                res:32 += t1:32
                mem32[stack + frame.brect + abi.Rect.x] = res:32
                a0:32 = 68
                a1:32 = dpi:32
                invoke ui.ui_dp
                mem32[stack + frame.brect + abi.Rect.w] = res:32
                t1:32 = mem32[stack + frame.seg_y]
                t1:32 += 2
                mem32[stack + frame.brect + abi.Rect.y] = t1:32
                t1:32 = mem32[stack + frame.seg_h]
                t1:32 -= 4
                mem32[stack + frame.brect + abi.Rect.h] = t1:32

                t0:32 = mem32[stack + frame.col_i]
                if t0:32 == 0 then
                    addr.near @a2, s_st_tah
                elseif t0:32 == 1 then
                    addr.near @a2, s_st_cls
                elseif t0:32 == 2 then
                    addr.near @a2, s_st_min
                else
                    addr.near @a2, s_st_mav
                end
                a3:32 = ui.UI_BTN_SUBTLE
                t1:32 = mem32[stack + frame.cur_val]
                if t0:32 == t1:32 then
                    a3:32 = ui.UI_BTN_THUMB
                else
                    t1:32 = mem32[st + SettingsState.hover_row]
                    if t1:32 == 3 then
                        t1:32 = mem32[st + SettingsState.hover_col]
                        if t1:32 == t0:32 then
                            a3:32 = ui.UI_BTN_HOVER
                        end
                    end
                end
                addr_stack @a0, frame.uictx
                addr_stack @a1, frame.brect
                invoke ui.ui_button

                t0:32 = mem32[stack + frame.col_i]
                t0:32 += 1
                mem32[stack + frame.col_i] = t0:32
            end
            goto .app_next_row

        // ---- Appearance Row 4: Window Controls ----
        .a4_ctrls:
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.lbl_x]
            a2:32 = mem32[stack + frame.row_y]
            t0:32 = mem32[stack + frame.lbl_dy]
            a2:32 += t0:32
            addr.near @a3, s_lbl_ctrl
            a4:32 = 15
            a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_pri]
            invoke ui.ui_text

            t0:32 = mem32[stack + frame.ctrl_x]
            mem32[stack + frame.wrect + abi.Rect.x] = t0:32
            t0:32 = mem32[stack + frame.seg_y]
            mem32[stack + frame.wrect + abi.Rect.y] = t0:32
            t0:32 = mem32[stack + frame.ctrl_w]
            mem32[stack + frame.wrect + abi.Rect.w] = t0:32
            t0:32 = mem32[stack + frame.seg_h]
            mem32[stack + frame.wrect + abi.Rect.h] = t0:32
            a0:32 = 7
            a1:32 = dpi:32
            invoke ui.ui_dp
            a2:32 = res:32
            addr_stack @a0, frame.uictx
            addr_stack @a1, frame.wrect
            invoke ui.ui_well

            t0:32 = mem32[mut + SettingsMut.ui_flags]
            t0:32 &= abi.UI_FLAG_WIN_METRO
            t1:32 = 0
            if t0:32 ~= 0 then
                t1:32 = 1
            end
            mem32[stack + frame.cur_val] = t1:32

            t0:32 = 0
            mem32[stack + frame.col_i] = t0:32
            while t0:32 <u 2 do
                a0:32 = 144
                a0:32 *= t0:32
                a0:32 += 2
                a1:32 = dpi:32
                invoke ui.ui_dp
                t1:32 = mem32[stack + frame.ctrl_x]
                res:32 += t1:32
                mem32[stack + frame.brect + abi.Rect.x] = res:32
                a0:32 = 140
                a1:32 = dpi:32
                invoke ui.ui_dp
                mem32[stack + frame.brect + abi.Rect.w] = res:32
                t1:32 = mem32[stack + frame.seg_y]
                t1:32 += 2
                mem32[stack + frame.brect + abi.Rect.y] = t1:32
                t1:32 = mem32[stack + frame.seg_h]
                t1:32 -= 4
                mem32[stack + frame.brect + abi.Rect.h] = t1:32

                t0:32 = mem32[stack + frame.col_i]
                if t0:32 == 0 then
                    addr.near @a2, s_ct_met
                else
                    addr.near @a2, s_ct_mac
                end
                a3:32 = ui.UI_BTN_SUBTLE
                t1:32 = mem32[stack + frame.cur_val]
                if t0:32 == t1:32 then
                    a3:32 = ui.UI_BTN_THUMB
                else
                    t1:32 = mem32[st + SettingsState.hover_row]
                    if t1:32 == 4 then
                        t1:32 = mem32[st + SettingsState.hover_col]
                        if t1:32 == t0:32 then
                            a3:32 = ui.UI_BTN_HOVER
                        end
                    end
                end
                addr_stack @a0, frame.uictx
                addr_stack @a1, frame.brect
                invoke ui.ui_button

                t0:32 = mem32[stack + frame.col_i]
                t0:32 += 1
                mem32[stack + frame.col_i] = t0:32
            end
            goto .app_next_row

        // ---- Appearance Row 5: Corners ----
        .a5_corners:
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.lbl_x]
            a2:32 = mem32[stack + frame.row_y]
            t0:32 = mem32[stack + frame.lbl_dy]
            a2:32 += t0:32
            addr.near @a3, s_lbl_crn
            a4:32 = 7
            a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_pri]
            invoke ui.ui_text

            t0:32 = mem32[stack + frame.ctrl_x]
            mem32[stack + frame.wrect + abi.Rect.x] = t0:32
            t0:32 = mem32[stack + frame.seg_y]
            mem32[stack + frame.wrect + abi.Rect.y] = t0:32
            t0:32 = mem32[stack + frame.ctrl_w]
            mem32[stack + frame.wrect + abi.Rect.w] = t0:32
            t0:32 = mem32[stack + frame.seg_h]
            mem32[stack + frame.wrect + abi.Rect.h] = t0:32
            a0:32 = 7
            a1:32 = dpi:32
            invoke ui.ui_dp
            a2:32 = res:32
            addr_stack @a0, frame.uictx
            addr_stack @a1, frame.wrect
            invoke ui.ui_well

            t0:32 = mem32[mut + SettingsMut.ui_flags]
            t0:32 &= abi.UI_CORNER_MASK
            t0:32 >>= abi.UI_CORNER_SHIFT
            if t0:32 == 0 then
                t1:32 = mem32[mut + SettingsMut.ui_style]
                if t1:32 == abi.STYLE_MAVERICKS then
                    t0:32 = abi.CORNER_MAVERICKS
                else
                    t0:32 = abi.CORNER_ROUND
                end
            end
            t0:32 -= 1
            mem32[stack + frame.cur_val] = t0:32

            t0:32 = 0
            mem32[stack + frame.col_i] = t0:32
            while t0:32 <u 3 do
                a0:32 = 96
                a0:32 *= t0:32
                a0:32 += 2
                a1:32 = dpi:32
                invoke ui.ui_dp
                t1:32 = mem32[stack + frame.ctrl_x]
                res:32 += t1:32
                mem32[stack + frame.brect + abi.Rect.x] = res:32
                a0:32 = 92
                a1:32 = dpi:32
                invoke ui.ui_dp
                mem32[stack + frame.brect + abi.Rect.w] = res:32
                t1:32 = mem32[stack + frame.seg_y]
                t1:32 += 2
                mem32[stack + frame.brect + abi.Rect.y] = t1:32
                t1:32 = mem32[stack + frame.seg_h]
                t1:32 -= 4
                mem32[stack + frame.brect + abi.Rect.h] = t1:32

                t0:32 = mem32[stack + frame.col_i]
                if t0:32 == 0 then
                    addr.near @a2, s_cn_shp
                elseif t0:32 == 1 then
                    addr.near @a2, s_cn_mav
                else
                    addr.near @a2, s_cn_rnd
                end
                a3:32 = ui.UI_BTN_SUBTLE
                t1:32 = mem32[stack + frame.cur_val]
                if t0:32 == t1:32 then
                    a3:32 = ui.UI_BTN_THUMB
                else
                    t1:32 = mem32[st + SettingsState.hover_row]
                    if t1:32 == 5 then
                        t1:32 = mem32[st + SettingsState.hover_col]
                        if t1:32 == t0:32 then
                            a3:32 = ui.UI_BTN_HOVER
                        end
                    end
                end
                addr_stack @a0, frame.uictx
                addr_stack @a1, frame.brect
                invoke ui.ui_button

                t0:32 = mem32[stack + frame.col_i]
                t0:32 += 1
                mem32[stack + frame.col_i] = t0:32
            end
            goto .app_next_row

        // ---- Appearance Row 6: Sculpted Edges (Toggle Switch -> PREF_SPECULAR) ----
        .a6_sculpt:
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.lbl_x]
            a2:32 = mem32[stack + frame.row_y]
            t0:32 = mem32[stack + frame.lbl_dy]
            a2:32 += t0:32
            addr.near @a3, s_lbl_sculpt
            a4:32 = 14
            a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_pri]
            invoke ui.ui_text

            t0:32 = 1
            a0 = mem64[mut + SettingsMut.prefs]
            if a0 ~= 0 then
                t1:32 = mem32[a0 + abi.RotomPrefs.flags]
                t1:32 &= abi.PREF_SPECULAR
                if t1:32 == 0 then
                    t0:32 = 0
                end
            end
            mem32[stack + frame.cur_val] = t0:32

            a0:32 = 250
            a1:32 = dpi:32
            invoke ui.ui_dp
            a1:32 = mem32[stack + frame.ctrl_x]
            a1:32 += res:32
            mem32[stack + frame.cl_cx] = a1:32
            a0:32 = 8
            a1:32 = dpi:32
            invoke ui.ui_dp
            a2:32 = mem32[stack + frame.row_y]
            a2:32 += res:32
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.cl_cx]
            a3:32 = mem32[stack + frame.cur_val]
            a4:32 = 0
            invoke ui.ui_toggle_switch

        .app_next_row:
            t0:32 = mem32[stack + frame.row_i]
            t0:32 += 1
            mem32[stack + frame.row_i] = t0:32
            goto .app_row_loop

        // ====================================================================
        // TAB 1: THEMES (12 Live Rex-Style Color Palettes + Color Behavior)
        // ====================================================================
        .paint_tab_themes:
            // Section 0 caption: "Color Schemes"
            a0:32 = 48
            a1:32 = dpi:32
            invoke ui.ui_dp
            a2:32 = py:32
            a2:32 += res:32
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.lbl_x]
            addr.near @a3, s_sec_schemes
            a4:32 = 13
            a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_sec]
            a5:32 |= 0x02000000
            invoke ui.ui_text

            // Render 12 theme preview cards in a crisp 3-column x 4-row grid
            t0:32 = 0
            mem32[stack + frame.row_i] = t0:32          // theme index 0..11
        .thm_card_loop:
            t0:32 = mem32[stack + frame.row_i]
            if t0:32 >=u themes.THEME_COUNT then
                goto .thm_behavior
            end

            // Compute col = idx % 3, row = idx / 3
            a0:32 = t0:32
            a1:32 = 3
            invoke _settings_udiv32
            t1:32 = res:32                              // grid_row (0..3)
            a2:32 = t1:32
            a2:32 += t1:32
            a2:32 += t1:32
            a0:32 = mem32[stack + frame.row_i]
            a0:32 -= a2:32                              // grid_col (0..2)

            // brect.x = px + ui_dp(SETTINGS_GRP_X + col * SETTINGS_THM_STEP_X)
            a2:32 = SETTINGS_THM_STEP_X
            a0:32 *= a2:32
            a0:32 += SETTINGS_GRP_X
            a1:32 = dpi:32
            invoke ui.ui_dp
            res:32 += px:32
            mem32[stack + frame.brect + abi.Rect.x] = res:32

            // brect.y = py + ui_dp(SETTINGS_THM_GRID_Y + row * SETTINGS_THM_STEP_Y)
            a0:32 = mem32[stack + frame.row_i]
            a1:32 = 3
            invoke _settings_udiv32
            a2:32 = SETTINGS_THM_STEP_Y
            res:32 *= a2:32
            res:32 += SETTINGS_THM_GRID_Y
            a0:32 = res:32
            a1:32 = dpi:32
            invoke ui.ui_dp
            res:32 += py:32
            mem32[stack + frame.brect + abi.Rect.y] = res:32

            a0:32 = SETTINGS_THM_CARD_W
            a1:32 = dpi:32
            invoke ui.ui_dp
            mem32[stack + frame.brect + abi.Rect.w] = res:32

            a0:32 = SETTINGS_THM_CARD_H
            a1:32 = dpi:32
            invoke ui.ui_dp
            mem32[stack + frame.brect + abi.Rect.h] = res:32

            // Fetch ThemeDesc*
            a0:32 = mem32[stack + frame.row_i]
            invoke themes.themes_get
            mem64[stack + frame.tmp_ptr] = res

            // Check if selected theme
            t1:32 = 0
            a0 = mem64[mut + SettingsMut.prefs]
            if a0 ~= 0 then
                t1:32 = mem32[a0 + abi.RotomPrefs.theme_id]
            end
            t0:32 = mem32[stack + frame.row_i]
            if t0:32 == t1:32 then
                a4:32 = mem32[stack + frame.accent]
                a4:32 |= 0xFF000000
                // Draw 2px outer accent focus halo
                a0 = mem64[stack + frame.tmp_ptr]
                a3:32 = mem32[a0 + themes.ThemeDesc.bg]
                a3:32 |= 0xFF000000
                mem32[stack + frame.fill_p] = a3:32
                a0:32 = 8
                a1:32 = dpi:32
                invoke ui.ui_dp
                a2:32 = res:32
                addr_stack @a0, frame.uictx
                addr_stack @a1, frame.brect
                a3:32 = mem32[stack + frame.fill_p]
                a4:32 = mem32[stack + frame.accent]
                a4:32 |= 0xFF000000
                a5:32 = 0
                invoke ui.ui_round_card
            else
                a0 = mem64[stack + frame.tmp_ptr]
                a3:32 = mem32[a0 + themes.ThemeDesc.bg]
                a3:32 |= 0xFF000000
                mem32[stack + frame.fill_p] = a3:32
                t0:32 = mem32[a0 + themes.ThemeDesc.is_light]
                if t0:32 ~= 0 then
                    movi @a0, 0x00000000
                    a1:32 = 36
                else
                    movi @a0, 0x00FFFFFF
                    a1:32 = 28
                end
                invoke blit.premul_rgb
                mem32[stack + frame.cur_val] = res:32
                a0:32 = 8
                a1:32 = dpi:32
                invoke ui.ui_dp
                a2:32 = res:32
                addr_stack @a0, frame.uictx
                addr_stack @a1, frame.brect
                a3:32 = mem32[stack + frame.fill_p]
                a4:32 = mem32[stack + frame.cur_val]
                a5:32 = 0
                invoke ui.ui_round_card
            end

            // Theme display name in its own authentic FG color
            a0:32 = 9
            a1:32 = dpi:32
            invoke ui.ui_dp
            a1:32 = mem32[stack + frame.brect + abi.Rect.x]
            a1:32 += res:32
            mem32[stack + frame.cur_val] = a1:32
            a0:32 = 7
            a1:32 = dpi:32
            invoke ui.ui_dp
            a2:32 = mem32[stack + frame.brect + abi.Rect.y]
            a2:32 += res:32
            a3 = mem64[stack + frame.tmp_ptr]
            a4:32 = mem32[a3 + themes.ThemeDesc.name_len]
            a5:32 = mem32[a3 + themes.ThemeDesc.fg]
            a5:32 |= 0x02000000                         // compact 10.5pt tier
            a3 += themes.ThemeDesc.name
            a1:32 = mem32[stack + frame.cur_val]
            addr_stack @a0, frame.uictx
            invoke ui.ui_text

            // 6 live ANSI color preview swatches along bottom of card (ansi[1..6])
            t0:32 = 0
            mem32[stack + frame.col_i] = t0:32
        .thm_sw_lp:
            t0:32 = mem32[stack + frame.col_i]
            if t0:32 >=u 6 then
                goto .thm_next_card
            end
            a0:32 = 16
            a0:32 *= t0:32
            a0:32 += 10
            a1:32 = dpi:32
            invoke ui.ui_dp
            a1:32 = mem32[stack + frame.brect + abi.Rect.x]
            a1:32 += res:32
            mem32[stack + frame.cl_cx] = a1:32

            a0:32 = 24
            a1:32 = dpi:32
            invoke ui.ui_dp
            a2:32 = mem32[stack + frame.brect + abi.Rect.y]
            a2:32 += res:32
            mem32[stack + frame.cl_cy] = a2:32

            a0:32 = 10
            a1:32 = dpi:32
            invoke ui.ui_dp
            a3:32 = res:32
            a3:32 <<= 16
            a3:32 |= res:32
            a4:32 = 3

            a0 = mem64[stack + frame.tmp_ptr]
            t0:32 = mem32[stack + frame.col_i]
            t0:32 += 1                                  // ansi[1..6]
            t0 <<= 2
            a0 += themes.ThemeDesc.ansi
            a5:32 = mem32[a0 + t0]
            a5:32 |= 0xFF000000
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.cl_cx]
            a2:32 = mem32[stack + frame.cl_cy]
            invoke blit.fill_round_rect_aa

            t0:32 = mem32[stack + frame.col_i]
            t0:32 += 1
            mem32[stack + frame.col_i] = t0:32
            goto .thm_sw_lp

        .thm_next_card:
            t0:32 = mem32[stack + frame.row_i]
            t0:32 += 1
            mem32[stack + frame.row_i] = t0:32
            goto .thm_card_loop

        .thm_behavior:
            // Custom Colors caption + 3 live editable #RRGGBB hex inputs (BG / FG / Cursor)
            a0:32 = 248
            a1:32 = dpi:32
            invoke ui.ui_dp
            a2:32 = py:32
            a2:32 += res:32
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.lbl_x]
            addr.near @a3, s_sec_custcol
            a4:32 = 28
            a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_sec]
            a5:32 |= 0x02000000
            invoke ui.ui_text

            // Resolve active theme desc into tmp_ptr
            t0:32 = 0
            a0 = mem64[mut + SettingsMut.prefs]
            if a0 ~= 0 then
                t0:32 = mem32[a0 + abi.RotomPrefs.theme_id]
            end
            a0:32 = t0:32
            invoke themes.themes_get
            mem64[stack + frame.tmp_ptr] = res

            // Draw 3 side-by-side hex color inputs at y=SETTINGS_THM_HEX_Y (col 0=BG, 1=FG, 2=Cur)
            t0:32 = 0
            mem32[stack + frame.col_i] = t0:32
        .thm_hex_lp:
            t0:32 = mem32[stack + frame.col_i]
            if t0:32 >=u 3 then
                goto .thm_beh_card
            end
            // Label ("BG", "FG", "Cur") + hex input (each slot 152dp wide, step 160dp)
            a0:32 = SETTINGS_THM_STEP_X
            a0:32 *= t0:32
            a0:32 += SETTINGS_GRP_X
            a1:32 = dpi:32
            invoke ui.ui_dp
            res:32 += px:32
            mem32[stack + frame.cl_cx] = res:32

            a0:32 = SETTINGS_THM_HEX_Y + 4
            a1:32 = dpi:32
            invoke ui.ui_dp
            a2:32 = py:32
            a2:32 += res:32
            t0:32 = mem32[stack + frame.col_i]
            if t0:32 == 0 then
                addr.near @a3, s_hx_bg
                a4:32 = 2
            elseif t0:32 == 1 then
                addr.near @a3, s_hx_fg
                a4:32 = 2
            else
                addr.near @a3, s_hx_cur
                a4:32 = 3
            end
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.cl_cx]
            a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_sec]
            invoke ui.ui_text

            // Hex input rect: x = slot_x + dp(28), y = py + dp(SETTINGS_THM_HEX_Y), w = dp(124), h = dp(24)
            a0:32 = 28
            a1:32 = dpi:32
            invoke ui.ui_dp
            t1:32 = mem32[stack + frame.cl_cx]
            res:32 += t1:32
            mem32[stack + frame.brect + abi.Rect.x] = res:32
            a0:32 = SETTINGS_THM_HEX_Y
            a1:32 = dpi:32
            invoke ui.ui_dp
            res:32 += py:32
            mem32[stack + frame.brect + abi.Rect.y] = res:32
            a0:32 = 124
            a1:32 = dpi:32
            invoke ui.ui_dp
            mem32[stack + frame.brect + abi.Rect.w] = res:32
            t0:32 = mem32[stack + frame.seg_h]
            mem32[stack + frame.brect + abi.Rect.h] = t0:32

            // Resolve active RGB (custom override if set, else ThemeDesc default)
            a0 = mem64[stack + frame.tmp_ptr]
            t0:32 = mem32[stack + frame.col_i]
            if t0:32 == 0 then
                a2:32 = mem32[a0 + themes.ThemeDesc.bg]
                a1 = mem64[mut + SettingsMut.prefs]
                if a1 ~= 0 then
                    t1:32 = mem32[a1 + abi.RotomPrefs.flags]
                    t1:32 &= abi.PREF_CUSTOM_BG
                    if t1:32 ~= 0 then
                        a2:32 = mem32[a1 + abi.RotomPrefs.custom_bg]
                    end
                end
                t1:32 = EDIT_THEME_BG
            elseif t0:32 == 1 then
                a2:32 = mem32[a0 + themes.ThemeDesc.fg]
                a1 = mem64[mut + SettingsMut.prefs]
                if a1 ~= 0 then
                    t1:32 = mem32[a1 + abi.RotomPrefs.flags]
                    t1:32 &= abi.PREF_CUSTOM_FG
                    if t1:32 ~= 0 then
                        a2:32 = mem32[a1 + abi.RotomPrefs.custom_fg]
                    end
                end
                t1:32 = EDIT_THEME_FG
            else
                a2:32 = mem32[a0 + themes.ThemeDesc.cursor]
                a1 = mem64[mut + SettingsMut.prefs]
                if a1 ~= 0 then
                    t1:32 = mem32[a1 + abi.RotomPrefs.flags]
                    t1:32 &= abi.PREF_CUSTOM_CUR
                    if t1:32 ~= 0 then
                        a2:32 = mem32[a1 + abi.RotomPrefs.custom_cur]
                    end
                end
                t1:32 = EDIT_THEME_CUR
            end
            mem32[stack + frame.cur_val] = a2:32

            t0:32 = mem32[st + SettingsState.edit_field]
            if t0:32 == t1:32 then
                a3 = st
                a3 += SettingsState.edit_buf
                a4:32 = 1
            else
                a0:32 = a2:32
                addr_stack @a1, frame.pct_buf
                invoke _settings_fmt_hex6
                addr_stack @a3, frame.pct_buf
                a4:32 = 0
            end
            addr_stack @a0, frame.uictx
            addr_stack @a1, frame.brect
            a2:32 = mem32[stack + frame.cur_val]
            invoke ui.ui_hex_input

            t0:32 = mem32[stack + frame.col_i]
            t0:32 += 1
            mem32[stack + frame.col_i] = t0:32
            goto .thm_hex_lp

        .thm_beh_card:
            // Section 1 caption: "Color Behavior"
            a0:32 = 298
            a1:32 = dpi:32
            invoke ui.ui_dp
            a2:32 = py:32
            a2:32 += res:32
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.lbl_x]
            addr.near @a3, s_sec_colbeh
            a4:32 = 14
            a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_sec]
            a5:32 |= 0x02000000
            invoke ui.ui_text

            // Group card (2 rows: Tint Chrome, Improve Contrast — tactile Toggle Switches!)
            a0:32 = SETTINGS_THM_G1_Y
            a1:32 = dpi:32
            invoke ui.ui_dp
            a2:32 = py:32
            a2:32 += res:32
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.grp_x]
            a3:32 = mem32[stack + frame.grp_w]
            a4:32 = 2
            a5:32 = dpi:32
            invoke _settings_draw_group_card

            t0:32 = 0
            mem32[stack + frame.row_i] = t0:32
        .thm_row_loop:
            t0:32 = mem32[stack + frame.row_i]
            if t0:32 >=u SETTINGS_THM_ROWS then
                goto .draw_footer
            end
            a0:32 = SETTINGS_TAB_THEMES
            a1:32 = t0:32
            invoke _settings_row_logical_y
            a0:32 = res:32
            a1:32 = dpi:32
            invoke ui.ui_dp
            res:32 += py:32
            mem32[stack + frame.row_y] = res:32

            t0:32 = mem32[stack + frame.row_i]
            if t0:32 == 0 then
                addr.near @a3, s_lbl_tint
                a4:32 = 11
            else
                addr.near @a3, s_lbl_contrast
                a4:32 = 16
            end
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.lbl_x]
            a2:32 = mem32[stack + frame.row_y]
            t1:32 = mem32[stack + frame.lbl_dy]
            a2:32 += t1:32
            a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_pri]
            invoke ui.ui_text

            t0:32 = 1
            a0 = mem64[mut + SettingsMut.prefs]
            if a0 ~= 0 then
                t1:32 = mem32[a0 + abi.RotomPrefs.flags]
                a1:32 = mem32[stack + frame.row_i]
                if a1:32 == 0 then
                    t1:32 &= abi.PREF_TINT_CHROME
                else
                    t1:32 &= abi.PREF_CONTRAST
                end
                if t1:32 == 0 then
                    t0:32 = 0
                end
            end
            mem32[stack + frame.cur_val] = t0:32

            a0:32 = 250
            a1:32 = dpi:32
            invoke ui.ui_dp
            a1:32 = mem32[stack + frame.ctrl_x]
            a1:32 += res:32
            mem32[stack + frame.cl_cx] = a1:32
            a0:32 = 8
            a1:32 = dpi:32
            invoke ui.ui_dp
            a2:32 = mem32[stack + frame.row_y]
            a2:32 += res:32
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.cl_cx]
            a3:32 = mem32[stack + frame.cur_val]
            a4:32 = 0
            invoke ui.ui_toggle_switch

            t0:32 = mem32[stack + frame.row_i]
            t0:32 += 1
            mem32[stack + frame.row_i] = t0:32
            goto .thm_row_loop

        // ====================================================================
        // TAB 2: TYPOGRAPHY (Live Installed Font Picker + Size & Line Height)
        // ====================================================================
        .paint_tab_typography:
            // Section 0 caption: "Font Family"
            a0:32 = 48
            a1:32 = dpi:32
            invoke ui.ui_dp
            a2:32 = py:32
            a2:32 += res:32
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.lbl_x]
            addr.near @a3, s_sec_fontfam
            a4:32 = 11
            a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_sec]
            a5:32 |= 0x02000000
            invoke ui.ui_text

            // Font Family list card (6 visible rows x 28dp = 168dp)
            a0:32 = SETTINGS_TYP_LIST_Y
            a1:32 = dpi:32
            invoke ui.ui_dp
            res:32 += py:32
            mem32[stack + frame.wrect + abi.Rect.y] = res:32
            t0:32 = mem32[stack + frame.grp_x]
            mem32[stack + frame.wrect + abi.Rect.x] = t0:32
            t0:32 = mem32[stack + frame.grp_w]
            mem32[stack + frame.wrect + abi.Rect.w] = t0:32
            a0:32 = SETTINGS_TYP_VIS_CNT * SETTINGS_TYP_LIST_RH
            a1:32 = dpi:32
            invoke ui.ui_dp
            mem32[stack + frame.wrect + abi.Rect.h] = res:32

            t1:32 = mem32[stack + frame.uictx + ui.UiContext.is_light]
            if t1:32 ~= 0 then
                movi @a0, 0x00FFFFFF
                a1:32 = 255
                invoke blit.premul_rgb
                mem32[stack + frame.fill_p] = res:32
                movi @a0, 0x00000000
                a1:32 = 18
                invoke blit.premul_rgb
                a4:32 = res:32
            else
                movi @a0, 0x00282B35
                a1:32 = 255
                invoke blit.premul_rgb
                mem32[stack + frame.fill_p] = res:32
                movi @a0, 0x00FFFFFF
                a1:32 = 16
                invoke blit.premul_rgb
                a4:32 = res:32
            end
            a0:32 = 9
            a1:32 = dpi:32
            invoke ui.ui_dp
            a2:32 = res:32
            addr_stack @a0, frame.uictx
            addr_stack @a1, frame.wrect
            a3:32 = mem32[stack + frame.fill_p]
            a5:32 = 0
            invoke ui.ui_round_card

            // Render discovered monospace fonts from FontCatalog
            a0 = mem64[mut + SettingsMut.fonts]
            if a0 == 0 then
                goto .typ_metrics
            end
            t0:32 = 0
            mem32[stack + frame.row_i] = t0:32
        .typ_fn_lp:
            t0:32 = mem32[stack + frame.row_i]
            if t0:32 >=u SETTINGS_TYP_VIS_CNT then
                goto .typ_metrics
            end
            a0 = mem64[mut + SettingsMut.fonts]
            t1:32 = mem32[a0 + abi.FontCatalog.count]
            if t0:32 >=u t1:32 then
                goto .typ_metrics
            end

            // Compute row_y
            a0:32 = SETTINGS_TYP_LIST_RH
            a0:32 *= t0:32
            a0:32 += SETTINGS_TYP_LIST_Y
            a1:32 = dpi:32
            invoke ui.ui_dp
            res:32 += py:32
            mem32[stack + frame.row_y] = res:32

            // Highlight selected font row with translucent accent fill
            a0 = mem64[mut + SettingsMut.fonts]
            t0:32 = mem32[stack + frame.row_i]
            t1:32 = mem32[a0 + abi.FontCatalog.selected]
            if t0:32 == t1:32 then
                a0:32 = mem32[stack + frame.accent]
                a1:32 = 44
                invoke blit.premul_rgb
                mem32[stack + frame.fill_p] = res:32
                a0:32 = 24
                a1:32 = dpi:32
                invoke ui.ui_dp
                a3:32 = res:32
                a3:32 <<= 16
                t1:32 = mem32[stack + frame.grp_w]
                t1:32 -= 8
                a3:32 |= t1:32
                a4:32 = 6
                addr_stack @a0, frame.uictx
                a1:32 = mem32[stack + frame.grp_x]
                a1:32 += 4
                a2:32 = mem32[stack + frame.row_y]
                a2:32 += 2
                a5:32 = mem32[stack + frame.fill_p]
                invoke blit.fill_round_rect_aa

                // Crisp active dot
                a0:32 = 14
                a1:32 = dpi:32
                invoke ui.ui_dp
                a1:32 = mem32[stack + frame.grp_x]
                a1:32 += res:32
                a2:32 = mem32[stack + frame.row_y]
                a2:32 += res:32
                a3:32 = 3
                a4:32 = mem32[stack + frame.accent]
                a4:32 |= 0xFF000000
                addr_stack @a0, frame.uictx
                invoke blit.fill_disc_aa
            end

            // Font name string
            a0 = mem64[mut + SettingsMut.fonts]
            t0:32 = mem32[stack + frame.row_i]
            t1:32 = abi.FontEntry.SIZE
            t0:32 *= t1:32
            a0 += abi.FontCatalog.items
            a0 += t0
            mem64[stack + frame.tmp_ptr] = a0
            invoke _settings_cstr_len
            mem32[stack + frame.cur_val] = res:32

            a0:32 = 26
            a1:32 = dpi:32
            invoke ui.ui_dp
            a1:32 = mem32[stack + frame.grp_x]
            a1:32 += res:32
            mem32[stack + frame.cl_cx] = a1:32

            a0:32 = 6
            a1:32 = dpi:32
            invoke ui.ui_dp
            a2:32 = mem32[stack + frame.row_y]
            a2:32 += res:32

            a3 = mem64[stack + frame.tmp_ptr]
            a4:32 = mem32[stack + frame.cur_val]
            a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_pri]
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.cl_cx]
            invoke ui.ui_text

            t0:32 = mem32[stack + frame.row_i]
            t0:32 += 1
            mem32[stack + frame.row_i] = t0:32
            goto .typ_fn_lp

        .typ_metrics:
            // Custom TTF Path input + [ Load ] button (y = SETTINGS_TYP_CUST_Y = 204..232)
            a0:32 = SETTINGS_TYP_CUST_Y
            a1:32 = dpi:32
            invoke ui.ui_dp
            res:32 += py:32
            mem32[stack + frame.brect + abi.Rect.y] = res:32
            t0:32 = mem32[stack + frame.grp_x]
            mem32[stack + frame.brect + abi.Rect.x] = t0:32
            a0:32 = 396
            a1:32 = dpi:32
            invoke ui.ui_dp
            mem32[stack + frame.brect + abi.Rect.w] = res:32
            a0:32 = 26
            a1:32 = dpi:32
            invoke ui.ui_dp
            mem32[stack + frame.brect + abi.Rect.h] = res:32

            a2 = 0
            a0 = mem64[mut + SettingsMut.fonts]
            if a0 ~= 0 then
                movi @t1, abi.FontCatalog.custom_path
                a2 = a0
                a2 += t1
            end
            a4:32 = 0
            t0:32 = mem32[st + SettingsState.edit_field]
            if t0:32 == EDIT_FONT_PATH then
                a4:32 = 1
            end
            addr_stack @a0, frame.uictx
            addr_stack @a1, frame.brect
            addr.near @a3, s_ph_font
            invoke ui.ui_text_input

            // [ Load ] button on right (x = grp_x + dp(404), w = dp(68))
            a0:32 = 404
            a1:32 = dpi:32
            invoke ui.ui_dp
            t0:32 = mem32[stack + frame.grp_x]
            res:32 += t0:32
            mem32[stack + frame.brect + abi.Rect.x] = res:32
            a0:32 = 68
            a1:32 = dpi:32
            invoke ui.ui_dp
            mem32[stack + frame.brect + abi.Rect.w] = res:32
            addr_stack @a0, frame.uictx
            addr_stack @a1, frame.brect
            addr.near @a2, s_btn_load
            a3:32 = ui.UI_BTN_THUMB
            invoke ui.ui_button

            // Section 1 caption: "Size & Spacing"
            a0:32 = 248
            a1:32 = dpi:32
            invoke ui.ui_dp
            a2:32 = py:32
            a2:32 += res:32
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.lbl_x]
            addr.near @a3, s_sec_typesz
            a4:32 = 14
            a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_sec]
            a5:32 |= 0x02000000
            invoke ui.ui_text

            // Group card (3 rows: Font Size spinbox, Line Height spinbox, Text Scale)
            a0:32 = SETTINGS_TYP_G1_Y
            a1:32 = dpi:32
            invoke ui.ui_dp
            a2:32 = py:32
            a2:32 += res:32
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.grp_x]
            a3:32 = mem32[stack + frame.grp_w]
            a4:32 = 3
            a5:32 = dpi:32
            invoke _settings_draw_group_card

            t0:32 = 0
            mem32[stack + frame.row_i] = t0:32
        .typ_row_loop:
            t0:32 = mem32[stack + frame.row_i]
            if t0:32 >=u SETTINGS_TYP_ROWS then
                goto .draw_footer
            end
            a0:32 = SETTINGS_TAB_TYPOGRAPHY
            a1:32 = t0:32
            invoke _settings_row_logical_y
            a0:32 = res:32
            a1:32 = dpi:32
            invoke ui.ui_dp
            res:32 += py:32
            mem32[stack + frame.row_y] = res:32

            t1:32 = mem32[stack + frame.row_h]
            t0:32 = mem32[stack + frame.seg_h]
            t1:32 -= t0:32
            t1:32 >>= 1
            t0:32 = mem32[stack + frame.row_y]
            t1:32 += t0:32
            mem32[stack + frame.seg_y] = t1:32

            t0:32 = mem32[stack + frame.row_i]
            if t0:32 == 0 then
                // Row 0: Font Size Numeric Spinbox (8..32 pt, direct typing + [-]/[+])
                addr_stack @a0, frame.uictx
                a1:32 = mem32[stack + frame.lbl_x]
                a2:32 = mem32[stack + frame.row_y]
                t1:32 = mem32[stack + frame.lbl_dy]
                a2:32 += t1:32
                addr.near @a3, s_lbl_fsize
                a4:32 = 9
                a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_pri]
                invoke ui.ui_text

                // Spinbox right-aligned (x = ctrl_x + dp(138), w = dp(150))
                a0:32 = 138
                a1:32 = dpi:32
                invoke ui.ui_dp
                t1:32 = mem32[stack + frame.ctrl_x]
                res:32 += t1:32
                mem32[stack + frame.brect + abi.Rect.x] = res:32
                t1:32 = mem32[stack + frame.seg_y]
                mem32[stack + frame.brect + abi.Rect.y] = t1:32
                a0:32 = 150
                a1:32 = dpi:32
                invoke ui.ui_dp
                mem32[stack + frame.brect + abi.Rect.w] = res:32
                t1:32 = mem32[stack + frame.seg_h]
                mem32[stack + frame.brect + abi.Rect.h] = t1:32

                t0:32 = mem32[st + SettingsState.edit_field]
                if t0:32 == EDIT_FONT_PT then
                    a2 = st
                    a2 += SettingsState.edit_buf
                    a3:32 = 1
                else
                    a0:32 = 12
                    a1 = mem64[mut + SettingsMut.prefs]
                    if a1 ~= 0 then
                        a0:32 = mem32[a1 + abi.RotomPrefs.font_pt]
                    end
                    addr.near @a1, s_suf_pt
                    addr_stack @a2, frame.pct_buf
                    invoke _settings_fmt_u32_suf
                    addr_stack @a2, frame.pct_buf
                    a3:32 = 0
                end
                addr_stack @a0, frame.uictx
                addr_stack @a1, frame.brect
                a4:32 = 0
                invoke ui.ui_spinbox
            elseif t0:32 == 1 then
                // Row 1: Line Height Numeric Spinbox (95..180 %, direct typing + [-]/[+])
                addr_stack @a0, frame.uictx
                a1:32 = mem32[stack + frame.lbl_x]
                a2:32 = mem32[stack + frame.row_y]
                t1:32 = mem32[stack + frame.lbl_dy]
                a2:32 += t1:32
                addr.near @a3, s_lbl_lh
                a4:32 = 11
                a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_pri]
                invoke ui.ui_text

                a0:32 = 138
                a1:32 = dpi:32
                invoke ui.ui_dp
                t1:32 = mem32[stack + frame.ctrl_x]
                res:32 += t1:32
                mem32[stack + frame.brect + abi.Rect.x] = res:32
                t1:32 = mem32[stack + frame.seg_y]
                mem32[stack + frame.brect + abi.Rect.y] = t1:32
                a0:32 = 150
                a1:32 = dpi:32
                invoke ui.ui_dp
                mem32[stack + frame.brect + abi.Rect.w] = res:32
                t1:32 = mem32[stack + frame.seg_h]
                mem32[stack + frame.brect + abi.Rect.h] = t1:32

                t0:32 = mem32[st + SettingsState.edit_field]
                if t0:32 == EDIT_LINE_HEIGHT then
                    a2 = st
                    a2 += SettingsState.edit_buf
                    a3:32 = 1
                else
                    a0:32 = 120
                    a1 = mem64[mut + SettingsMut.prefs]
                    if a1 ~= 0 then
                        a0:32 = mem32[a1 + abi.RotomPrefs.line_height]
                    end
                    addr.near @a1, s_suf_pct
                    addr_stack @a2, frame.pct_buf
                    invoke _settings_fmt_u32_suf
                    addr_stack @a2, frame.pct_buf
                    a3:32 = 0
                end
                addr_stack @a0, frame.uictx
                addr_stack @a1, frame.brect
                a4:32 = 0
                invoke ui.ui_spinbox
            else
                // Row 2: Text Scale (Normal / Large)
                t0:32 = mem32[stack + frame.ctrl_x]
                mem32[stack + frame.wrect + abi.Rect.x] = t0:32
                t0:32 = mem32[stack + frame.seg_y]
                mem32[stack + frame.wrect + abi.Rect.y] = t0:32
                t0:32 = mem32[stack + frame.ctrl_w]
                mem32[stack + frame.wrect + abi.Rect.w] = t0:32
                t0:32 = mem32[stack + frame.seg_h]
                mem32[stack + frame.wrect + abi.Rect.h] = t0:32
                a0:32 = 7
                a1:32 = dpi:32
                invoke ui.ui_dp
                a2:32 = res:32
                addr_stack @a0, frame.uictx
                addr_stack @a1, frame.wrect
                invoke ui.ui_well

                addr_stack @a0, frame.uictx
                a1:32 = mem32[stack + frame.lbl_x]
                a2:32 = mem32[stack + frame.row_y]
                t1:32 = mem32[stack + frame.lbl_dy]
                a2:32 += t1:32
                addr.near @a3, s_lbl_scl
                a4:32 = 10
                a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_pri]
                invoke ui.ui_text

                t0:32 = mem32[mut + SettingsMut.scale]
                if t0:32 >=u 2 then
                    t0:32 = 1
                else
                    t0:32 = 0
                end
                mem32[stack + frame.cur_val] = t0:32

                t0:32 = 0
                mem32[stack + frame.col_i] = t0:32
                while t0:32 <u 2 do
                    a0:32 = 144
                    a0:32 *= t0:32
                    a0:32 += 2
                    a1:32 = dpi:32
                    invoke ui.ui_dp
                    t1:32 = mem32[stack + frame.ctrl_x]
                    res:32 += t1:32
                    mem32[stack + frame.brect + abi.Rect.x] = res:32
                    a0:32 = 140
                    a1:32 = dpi:32
                    invoke ui.ui_dp
                    mem32[stack + frame.brect + abi.Rect.w] = res:32
                    t1:32 = mem32[stack + frame.seg_y]
                    t1:32 += 2
                    mem32[stack + frame.brect + abi.Rect.y] = t1:32
                    t1:32 = mem32[stack + frame.seg_h]
                    t1:32 -= 4
                    mem32[stack + frame.brect + abi.Rect.h] = t1:32

                    t0:32 = mem32[stack + frame.col_i]
                    if t0:32 == 0 then
                        addr.near @a2, s_sc_1x
                    else
                        addr.near @a2, s_sc_2x
                    end
                    a3:32 = ui.UI_BTN_SUBTLE
                    t1:32 = mem32[stack + frame.cur_val]
                    if t0:32 == t1:32 then
                        a3:32 = ui.UI_BTN_THUMB
                    end
                    addr_stack @a0, frame.uictx
                    addr_stack @a1, frame.brect
                    invoke ui.ui_button

                    t0:32 = mem32[stack + frame.col_i]
                    t0:32 += 1
                    mem32[stack + frame.col_i] = t0:32
                end
            end

            t0:32 = mem32[stack + frame.row_i]
            t0:32 += 1
            mem32[stack + frame.row_i] = t0:32
            goto .typ_row_loop

        // ====================================================================
        // TAB 1: TABS & PANES (Granular Tab Bar + Split Pane Chrome Controls)
        // ====================================================================
        .paint_tab_layout:
            // Section 0 caption: "Tab Bar"
            a0:32 = 48
            a1:32 = dpi:32
            invoke ui.ui_dp
            a2:32 = py:32
            a2:32 += res:32
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.lbl_x]
            addr.near @a3, s_sec_tbar
            a4:32 = 7
            a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_sec]
            a5:32 |= 0x02000000
            invoke ui.ui_text

            // Group 0 card (3 rows: Tab Shape, Tab Bar, Multi-Pane Name)
            a0:32 = SETTINGS_LAY_G0_Y
            a1:32 = dpi:32
            invoke ui.ui_dp
            a2:32 = py:32
            a2:32 += res:32
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.grp_x]
            a3:32 = mem32[stack + frame.grp_w]
            a4:32 = 3
            a5:32 = dpi:32
            invoke _settings_draw_group_card

            // Section 1 caption: "Split Panes"
            a0:32 = 190
            a1:32 = dpi:32
            invoke ui.ui_dp
            a2:32 = py:32
            a2:32 += res:32
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.lbl_x]
            addr.near @a3, s_sec_panes
            a4:32 = 11
            a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_sec]
            a5:32 |= 0x02000000
            invoke ui.ui_text

            // Group 1 card (5 rows: Pane Header, Pane Style, Padding, Active Border, Inactive Dim)
            a0:32 = SETTINGS_LAY_G1_Y
            a1:32 = dpi:32
            invoke ui.ui_dp
            a2:32 = py:32
            a2:32 += res:32
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.grp_x]
            a3:32 = mem32[stack + frame.grp_w]
            a4:32 = 5
            a5:32 = dpi:32
            invoke _settings_draw_group_card

            t0:32 = 0
            mem32[stack + frame.row_i] = t0:32
        .lay_row_loop:
            t0:32 = mem32[stack + frame.row_i]
            if t0:32 >=u SETTINGS_LAY_ROWS then
                goto .draw_footer
            end

            a0:32 = SETTINGS_TAB_LAYOUT
            a1:32 = t0:32
            invoke _settings_row_logical_y
            a0:32 = res:32
            a1:32 = dpi:32
            invoke ui.ui_dp
            res:32 += py:32
            mem32[stack + frame.row_y] = res:32

            t1:32 = mem32[stack + frame.row_h]
            t0:32 = mem32[stack + frame.seg_h]
            t1:32 -= t0:32
            t1:32 >>= 1
            t0:32 = mem32[stack + frame.row_y]
            t1:32 += t0:32
            mem32[stack + frame.seg_y] = t1:32

            // Keyboard focus indicator pill
            t0:32 = mem32[stack + frame.row_i]
            t1:32 = mem32[st + SettingsState.sel_row]
            if t0:32 == t1:32 then
                a0:32 = SETTINGS_GRP_X + 6
                a1:32 = dpi:32
                invoke ui.ui_dp
                a1:32 = px:32
                a1:32 += res:32
                a2:32 = mem32[stack + frame.seg_y]
                a2:32 += 5
                a3:32 = mem32[stack + frame.seg_h]
                a3:32 -= 10
                a3:32 <<= 16
                a3:32 |= 3
                a4:32 = 1
                a5:32 = mem32[stack + frame.accent]
                a5:32 |= 0xFF000000
                addr_stack @a0, frame.uictx
                invoke blit.fill_round_rect_aa
            end

            // Common segmented well background ONLY for segmented enum rows (0..4, 6)
            t0:32 = mem32[stack + frame.row_i]
            if t0:32 ~= 5 then
                if t0:32 ~= 7 then
                    t0:32 = mem32[stack + frame.ctrl_x]
                    mem32[stack + frame.wrect + abi.Rect.x] = t0:32
                    t0:32 = mem32[stack + frame.seg_y]
                    mem32[stack + frame.wrect + abi.Rect.y] = t0:32
                    t0:32 = mem32[stack + frame.ctrl_w]
                    mem32[stack + frame.wrect + abi.Rect.w] = t0:32
                    t0:32 = mem32[stack + frame.seg_h]
                    mem32[stack + frame.wrect + abi.Rect.h] = t0:32
                    a0:32 = 7
                    a1:32 = dpi:32
                    invoke ui.ui_dp
                    a2:32 = res:32
                    addr_stack @a0, frame.uictx
                    addr_stack @a1, frame.wrect
                    invoke ui.ui_well
                end
            end

            t0:32 = mem32[stack + frame.row_i]
            if t0:32 == 0 then
                goto .l0_tshape
            elseif t0:32 == 1 then
                goto .l1_tvis
            elseif t0:32 == 2 then
                goto .l2_ttitle
            elseif t0:32 == 3 then
                goto .l3_phdr
            elseif t0:32 == 4 then
                goto .l4_pstyle
            elseif t0:32 == 5 then
                goto .l5_pad
            elseif t0:32 == 6 then
                goto .l6_border
            else
                goto .l7_dim
            end

        // ---- Layout Row 0: Tab Shape (Pill, Chrome, Rounded, Flat) ----
        .l0_tshape:
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.lbl_x]
            a2:32 = mem32[stack + frame.row_y]
            t0:32 = mem32[stack + frame.lbl_dy]
            a2:32 += t0:32
            addr.near @a3, s_lbl_tabs
            a4:32 = 9
            a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_pri]
            invoke ui.ui_text

            t0:32 = mem32[mut + SettingsMut.ui_flags]
            t0:32 &= abi.UI_TAB_SHAPE_MASK
            t0:32 >>= abi.UI_TAB_SHAPE_SHIFT
            if t0:32 == 0 then
                t1:32 = mem32[mut + SettingsMut.ui_style]
                if t1:32 == abi.STYLE_MAVERICKS then
                    t0:32 = abi.TAB_SHAPE_CHROME
                elseif t1:32 == abi.STYLE_CLASSIC then
                    t0:32 = abi.TAB_SHAPE_ROUNDED
                elseif t1:32 == abi.STYLE_MINIMAL then
                    t0:32 = abi.TAB_SHAPE_FLAT
                else
                    t0:32 = abi.TAB_SHAPE_PILL
                end
            end
            // Map TAB_SHAPE_* -> col (0=Pill, 1=Chrome, 2=Rounded, 3=Flat)
            t1:32 = 0
            if t0:32 == abi.TAB_SHAPE_CHROME then
                t1:32 = 1
            elseif t0:32 == abi.TAB_SHAPE_ROUNDED then
                t1:32 = 2
            elseif t0:32 == abi.TAB_SHAPE_FLAT then
                t1:32 = 3
            end
            mem32[stack + frame.cur_val] = t1:32

            t0:32 = 0
            mem32[stack + frame.col_i] = t0:32
            while t0:32 <u 4 do
                a0:32 = 72
                a0:32 *= t0:32
                a0:32 += 2
                a1:32 = dpi:32
                invoke ui.ui_dp
                t1:32 = mem32[stack + frame.ctrl_x]
                res:32 += t1:32
                mem32[stack + frame.brect + abi.Rect.x] = res:32
                a0:32 = 68
                a1:32 = dpi:32
                invoke ui.ui_dp
                mem32[stack + frame.brect + abi.Rect.w] = res:32
                t1:32 = mem32[stack + frame.seg_y]
                t1:32 += 2
                mem32[stack + frame.brect + abi.Rect.y] = t1:32
                t1:32 = mem32[stack + frame.seg_h]
                t1:32 -= 4
                mem32[stack + frame.brect + abi.Rect.h] = t1:32

                t0:32 = mem32[stack + frame.col_i]
                if t0:32 == 0 then
                    addr.near @a2, s_tb_pil
                elseif t0:32 == 1 then
                    addr.near @a2, s_tb_chr
                elseif t0:32 == 2 then
                    addr.near @a2, s_tb_rnd
                else
                    addr.near @a2, s_tb_flt
                end
                a3:32 = ui.UI_BTN_SUBTLE
                t1:32 = mem32[stack + frame.cur_val]
                if t0:32 == t1:32 then
                    a3:32 = ui.UI_BTN_THUMB
                else
                    t1:32 = mem32[st + SettingsState.hover_row]
                    if t1:32 == 0 then
                        t1:32 = mem32[st + SettingsState.hover_col]
                        if t1:32 == t0:32 then
                            a3:32 = ui.UI_BTN_HOVER
                        end
                    end
                end
                addr_stack @a0, frame.uictx
                addr_stack @a1, frame.brect
                invoke ui.ui_button

                t0:32 = mem32[stack + frame.col_i]
                t0:32 += 1
                mem32[stack + frame.col_i] = t0:32
            end
            goto .lay_next_row

        // ---- Layout Row 1: Tab Bar (Auto, Always, Compact) ----
        .l1_tvis:
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.lbl_x]
            a2:32 = mem32[stack + frame.row_y]
            t0:32 = mem32[stack + frame.lbl_dy]
            a2:32 += t0:32
            addr.near @a3, s_lbl_tvis
            a4:32 = 7
            a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_pri]
            invoke ui.ui_text

            t0:32 = mem32[mut + SettingsMut.ui_flags]
            t0:32 &= abi.UI_TAB_VIS_MASK
            t0:32 >>= abi.UI_TAB_VIS_SHIFT
            if t0:32 == 0 then
                t1:32 = mem32[mut + SettingsMut.ui_style]
                if t1:32 == abi.STYLE_TAHOE then
                    t0:32 = abi.TAB_VIS_PD
                else
                    t0:32 = abi.TAB_VIS_ALWAYS
                end
            end
            t0:32 -= 1
            mem32[stack + frame.cur_val] = t0:32

            t0:32 = 0
            mem32[stack + frame.col_i] = t0:32
            while t0:32 <u 3 do
                a0:32 = 96
                a0:32 *= t0:32
                a0:32 += 2
                a1:32 = dpi:32
                invoke ui.ui_dp
                t1:32 = mem32[stack + frame.ctrl_x]
                res:32 += t1:32
                mem32[stack + frame.brect + abi.Rect.x] = res:32
                a0:32 = 92
                a1:32 = dpi:32
                invoke ui.ui_dp
                mem32[stack + frame.brect + abi.Rect.w] = res:32
                t1:32 = mem32[stack + frame.seg_y]
                t1:32 += 2
                mem32[stack + frame.brect + abi.Rect.y] = t1:32
                t1:32 = mem32[stack + frame.seg_h]
                t1:32 -= 4
                mem32[stack + frame.brect + abi.Rect.h] = t1:32

                t0:32 = mem32[stack + frame.col_i]
                if t0:32 == 0 then
                    addr.near @a2, s_tv_aut
                elseif t0:32 == 1 then
                    addr.near @a2, s_tv_alw
                else
                    addr.near @a2, s_tv_cmp
                end
                a3:32 = ui.UI_BTN_SUBTLE
                t1:32 = mem32[stack + frame.cur_val]
                if t0:32 == t1:32 then
                    a3:32 = ui.UI_BTN_THUMB
                else
                    t1:32 = mem32[st + SettingsState.hover_row]
                    if t1:32 == 1 then
                        t1:32 = mem32[st + SettingsState.hover_col]
                        if t1:32 == t0:32 then
                            a3:32 = ui.UI_BTN_HOVER
                        end
                    end
                end
                addr_stack @a0, frame.uictx
                addr_stack @a1, frame.brect
                invoke ui.ui_button

                t0:32 = mem32[stack + frame.col_i]
                t0:32 += 1
                mem32[stack + frame.col_i] = t0:32
            end
            goto .lay_next_row

        // ---- Layout Row 2: Multi-Pane Name (Smart, Count, List, Active) ----
        .l2_ttitle:
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.lbl_x]
            a2:32 = mem32[stack + frame.row_y]
            t0:32 = mem32[stack + frame.lbl_dy]
            a2:32 += t0:32
            addr.near @a3, s_lbl_ttit
            a4:32 = 15
            a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_pri]
            invoke ui.ui_text

            t0:32 = mem32[mut + SettingsMut.ui_flags]
            t0:32 &= abi.UI_TAB_TITLE_MASK
            t0:32 >>= abi.UI_TAB_TITLE_SHIFT
            mem32[stack + frame.cur_val] = t0:32

            t0:32 = 0
            mem32[stack + frame.col_i] = t0:32
            while t0:32 <u 4 do
                a0:32 = 72
                a0:32 *= t0:32
                a0:32 += 2
                a1:32 = dpi:32
                invoke ui.ui_dp
                t1:32 = mem32[stack + frame.ctrl_x]
                res:32 += t1:32
                mem32[stack + frame.brect + abi.Rect.x] = res:32
                a0:32 = 68
                a1:32 = dpi:32
                invoke ui.ui_dp
                mem32[stack + frame.brect + abi.Rect.w] = res:32
                t1:32 = mem32[stack + frame.seg_y]
                t1:32 += 2
                mem32[stack + frame.brect + abi.Rect.y] = t1:32
                t1:32 = mem32[stack + frame.seg_h]
                t1:32 -= 4
                mem32[stack + frame.brect + abi.Rect.h] = t1:32

                t0:32 = mem32[stack + frame.col_i]
                if t0:32 == 0 then
                    addr.near @a2, s_tt_smt
                elseif t0:32 == 1 then
                    addr.near @a2, s_tt_cnt
                elseif t0:32 == 2 then
                    addr.near @a2, s_tt_lst
                else
                    addr.near @a2, s_tt_act
                end
                a3:32 = ui.UI_BTN_SUBTLE
                t1:32 = mem32[stack + frame.cur_val]
                if t0:32 == t1:32 then
                    a3:32 = ui.UI_BTN_THUMB
                else
                    t1:32 = mem32[st + SettingsState.hover_row]
                    if t1:32 == 2 then
                        t1:32 = mem32[st + SettingsState.hover_col]
                        if t1:32 == t0:32 then
                            a3:32 = ui.UI_BTN_HOVER
                        end
                    end
                end
                addr_stack @a0, frame.uictx
                addr_stack @a1, frame.brect
                invoke ui.ui_button

                t0:32 = mem32[stack + frame.col_i]
                t0:32 += 1
                mem32[stack + frame.col_i] = t0:32
            end
            goto .lay_next_row

        // ---- Layout Row 3: Pane Header (Always, Splits, Hidden) ----
        .l3_phdr:
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.lbl_x]
            a2:32 = mem32[stack + frame.row_y]
            t0:32 = mem32[stack + frame.lbl_dy]
            a2:32 += t0:32
            addr.near @a3, s_lbl_phdr
            a4:32 = 11
            a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_pri]
            invoke ui.ui_text

            t0:32 = mem32[mut + SettingsMut.ui_flags]
            t0:32 &= abi.UI_PANE_HDR_MASK
            t0:32 >>= abi.UI_PANE_HDR_SHIFT
            if t0:32 == 0 then
                t1:32 = mem32[mut + SettingsMut.ui_style]
                if t1:32 == abi.STYLE_MAVERICKS then
                    t0:32 = abi.PANE_HDR_ALWAYS
                else
                    t0:32 = abi.PANE_HDR_OFF
                end
            end
            t0:32 -= 1
            mem32[stack + frame.cur_val] = t0:32

            t0:32 = 0
            mem32[stack + frame.col_i] = t0:32
            while t0:32 <u 3 do
                a0:32 = 96
                a0:32 *= t0:32
                a0:32 += 2
                a1:32 = dpi:32
                invoke ui.ui_dp
                t1:32 = mem32[stack + frame.ctrl_x]
                res:32 += t1:32
                mem32[stack + frame.brect + abi.Rect.x] = res:32
                a0:32 = 92
                a1:32 = dpi:32
                invoke ui.ui_dp
                mem32[stack + frame.brect + abi.Rect.w] = res:32
                t1:32 = mem32[stack + frame.seg_y]
                t1:32 += 2
                mem32[stack + frame.brect + abi.Rect.y] = t1:32
                t1:32 = mem32[stack + frame.seg_h]
                t1:32 -= 4
                mem32[stack + frame.brect + abi.Rect.h] = t1:32

                t0:32 = mem32[stack + frame.col_i]
                if t0:32 == 0 then
                    addr.near @a2, s_tv_alw
                elseif t0:32 == 1 then
                    addr.near @a2, s_ph_spl
                else
                    addr.near @a2, s_ph_hid
                end
                a3:32 = ui.UI_BTN_SUBTLE
                t1:32 = mem32[stack + frame.cur_val]
                if t0:32 == t1:32 then
                    a3:32 = ui.UI_BTN_THUMB
                else
                    t1:32 = mem32[st + SettingsState.hover_row]
                    if t1:32 == 3 then
                        t1:32 = mem32[st + SettingsState.hover_col]
                        if t1:32 == t0:32 then
                            a3:32 = ui.UI_BTN_HOVER
                        end
                    end
                end
                addr_stack @a0, frame.uictx
                addr_stack @a1, frame.brect
                invoke ui.ui_button

                t0:32 = mem32[stack + frame.col_i]
                t0:32 += 1
                mem32[stack + frame.col_i] = t0:32
            end
            goto .lay_next_row

        // ---- Layout Row 4: Pane Style (Flush, Cards, Gapped) ----
        .l4_pstyle:
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.lbl_x]
            a2:32 = mem32[stack + frame.row_y]
            t0:32 = mem32[stack + frame.lbl_dy]
            a2:32 += t0:32
            addr.near @a3, s_lbl_psty
            a4:32 = 10
            a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_pri]
            invoke ui.ui_text

            t0:32 = mem32[mut + SettingsMut.ui_flags]
            t0:32 &= abi.UI_PANE_STYLE_MASK
            t0:32 >>= abi.UI_PANE_STYLE_SHIFT
            if t0:32 == 0 then
                t1:32 = mem32[mut + SettingsMut.ui_style]
                if t1:32 == abi.STYLE_MAVERICKS then
                    t0:32 = abi.PANE_STYLE_CARDS
                else
                    t0:32 = abi.PANE_STYLE_FLUSH
                end
            end
            t0:32 -= 1
            mem32[stack + frame.cur_val] = t0:32

            t0:32 = 0
            mem32[stack + frame.col_i] = t0:32
            while t0:32 <u 3 do
                a0:32 = 96
                a0:32 *= t0:32
                a0:32 += 2
                a1:32 = dpi:32
                invoke ui.ui_dp
                t1:32 = mem32[stack + frame.ctrl_x]
                res:32 += t1:32
                mem32[stack + frame.brect + abi.Rect.x] = res:32
                a0:32 = 92
                a1:32 = dpi:32
                invoke ui.ui_dp
                mem32[stack + frame.brect + abi.Rect.w] = res:32
                t1:32 = mem32[stack + frame.seg_y]
                t1:32 += 2
                mem32[stack + frame.brect + abi.Rect.y] = t1:32
                t1:32 = mem32[stack + frame.seg_h]
                t1:32 -= 4
                mem32[stack + frame.brect + abi.Rect.h] = t1:32

                t0:32 = mem32[stack + frame.col_i]
                if t0:32 == 0 then
                    addr.near @a2, s_ps_flu
                elseif t0:32 == 1 then
                    addr.near @a2, s_ps_crd
                else
                    addr.near @a2, s_ps_gap
                end
                a3:32 = ui.UI_BTN_SUBTLE
                t1:32 = mem32[stack + frame.cur_val]
                if t0:32 == t1:32 then
                    a3:32 = ui.UI_BTN_THUMB
                else
                    t1:32 = mem32[st + SettingsState.hover_row]
                    if t1:32 == 4 then
                        t1:32 = mem32[st + SettingsState.hover_col]
                        if t1:32 == t0:32 then
                            a3:32 = ui.UI_BTN_HOVER
                        end
                    end
                end
                addr_stack @a0, frame.uictx
                addr_stack @a1, frame.brect
                invoke ui.ui_button

                t0:32 = mem32[stack + frame.col_i]
                t0:32 += 1
                mem32[stack + frame.col_i] = t0:32
            end
            goto .lay_next_row

        // ---- Layout Row 5: Padding X / Y Dual Numeric Spinboxes (0..32 dp each!) ----
        .l5_pad:
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.lbl_x]
            a2:32 = mem32[stack + frame.row_y]
            t0:32 = mem32[stack + frame.lbl_dy]
            a2:32 += t0:32
            addr.near @a3, s_lbl_padxy
            a4:32 = 13
            a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_pri]
            invoke ui.ui_text

            // Left label "X" + X spinbox (ctrl_x + 18..140, w=122)
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.ctrl_x]
            a2:32 = mem32[stack + frame.row_y]
            t0:32 = mem32[stack + frame.lbl_dy]
            a2:32 += t0:32
            addr.near @a3, s_lbl_x
            a4:32 = 1
            a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_sec]
            invoke ui.ui_text

            a0:32 = 16
            a1:32 = dpi:32
            invoke ui.ui_dp
            t1:32 = mem32[stack + frame.ctrl_x]
            res:32 += t1:32
            mem32[stack + frame.brect + abi.Rect.x] = res:32
            t1:32 = mem32[stack + frame.seg_y]
            mem32[stack + frame.brect + abi.Rect.y] = t1:32
            a0:32 = 122
            a1:32 = dpi:32
            invoke ui.ui_dp
            mem32[stack + frame.brect + abi.Rect.w] = res:32
            t1:32 = mem32[stack + frame.seg_h]
            mem32[stack + frame.brect + abi.Rect.h] = t1:32

            t0:32 = mem32[st + SettingsState.edit_field]
            if t0:32 == EDIT_PAD_X then
                a2 = st
                a2 += SettingsState.edit_buf
                a3:32 = 1
            else
                a0:32 = 12
                a1 = mem64[mut + SettingsMut.prefs]
                if a1 ~= 0 then
                    a0:32 = mem32[a1 + abi.RotomPrefs.pad_x]
                end
                addr.near @a1, s_suf_dp
                addr_stack @a2, frame.pct_buf
                invoke _settings_fmt_u32_suf
                addr_stack @a2, frame.pct_buf
                a3:32 = 0
            end
            addr_stack @a0, frame.uictx
            addr_stack @a1, frame.brect
            a4:32 = 0
            invoke ui.ui_spinbox

            // Right label "Y" (ctrl_x + 150) + Y spinbox (ctrl_x + 166..288, w=122)
            a0:32 = 150
            a1:32 = dpi:32
            invoke ui.ui_dp
            a1:32 = mem32[stack + frame.ctrl_x]
            a1:32 += res:32
            addr_stack @a0, frame.uictx
            a2:32 = mem32[stack + frame.row_y]
            t0:32 = mem32[stack + frame.lbl_dy]
            a2:32 += t0:32
            addr.near @a3, s_lbl_y
            a4:32 = 1
            a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_sec]
            invoke ui.ui_text

            a0:32 = 166
            a1:32 = dpi:32
            invoke ui.ui_dp
            t1:32 = mem32[stack + frame.ctrl_x]
            res:32 += t1:32
            mem32[stack + frame.brect + abi.Rect.x] = res:32
            t1:32 = mem32[stack + frame.seg_y]
            mem32[stack + frame.brect + abi.Rect.y] = t1:32
            a0:32 = 122
            a1:32 = dpi:32
            invoke ui.ui_dp
            mem32[stack + frame.brect + abi.Rect.w] = res:32
            t1:32 = mem32[stack + frame.seg_h]
            mem32[stack + frame.brect + abi.Rect.h] = t1:32

            t0:32 = mem32[st + SettingsState.edit_field]
            if t0:32 == EDIT_PAD_Y then
                a2 = st
                a2 += SettingsState.edit_buf
                a3:32 = 1
            else
                a0:32 = 8
                a1 = mem64[mut + SettingsMut.prefs]
                if a1 ~= 0 then
                    a0:32 = mem32[a1 + abi.RotomPrefs.pad_y]
                end
                addr.near @a1, s_suf_dp
                addr_stack @a2, frame.pct_buf
                invoke _settings_fmt_u32_suf
                addr_stack @a2, frame.pct_buf
                a3:32 = 0
            end
            addr_stack @a0, frame.uictx
            addr_stack @a1, frame.brect
            a4:32 = 0
            invoke ui.ui_spinbox
            goto .lay_next_row

        // ---- Layout Row 6: Active Pane Border (Top / Ring / Left / Off) ----
        .l6_border:
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.lbl_x]
            a2:32 = mem32[stack + frame.row_y]
            t0:32 = mem32[stack + frame.lbl_dy]
            a2:32 += t0:32
            addr.near @a3, s_lbl_actb
            a4:32 = 13
            a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_pri]
            invoke ui.ui_text

            t0:32 = 0
            a0 = mem64[mut + SettingsMut.prefs]
            if a0 ~= 0 then
                t0:32 = mem32[a0 + abi.RotomPrefs.active_border]
            end
            mem32[stack + frame.cur_val] = t0:32

            t0:32 = 0
            mem32[stack + frame.col_i] = t0:32
            while t0:32 <u 4 do
                a0:32 = 72
                a0:32 *= t0:32
                a0:32 += 2
                a1:32 = dpi:32
                invoke ui.ui_dp
                t1:32 = mem32[stack + frame.ctrl_x]
                res:32 += t1:32
                mem32[stack + frame.brect + abi.Rect.x] = res:32
                a0:32 = 68
                a1:32 = dpi:32
                invoke ui.ui_dp
                mem32[stack + frame.brect + abi.Rect.w] = res:32
                t1:32 = mem32[stack + frame.seg_y]
                t1:32 += 2
                mem32[stack + frame.brect + abi.Rect.y] = t1:32
                t1:32 = mem32[stack + frame.seg_h]
                t1:32 -= 4
                mem32[stack + frame.brect + abi.Rect.h] = t1:32

                t0:32 = mem32[stack + frame.col_i]
                if t0:32 == 0 then
                    addr.near @a2, s_ab_top
                elseif t0:32 == 1 then
                    addr.near @a2, s_ab_rng
                elseif t0:32 == 2 then
                    addr.near @a2, s_ab_lft
                else
                    addr.near @a2, s_off
                end
                a3:32 = ui.UI_BTN_SUBTLE
                t1:32 = mem32[stack + frame.cur_val]
                if t0:32 == t1:32 then
                    a3:32 = ui.UI_BTN_THUMB
                end
                addr_stack @a0, frame.uictx
                addr_stack @a1, frame.brect
                invoke ui.ui_button

                t0:32 = mem32[stack + frame.col_i]
                t0:32 += 1
                mem32[stack + frame.col_i] = t0:32
            end
            goto .lay_next_row

        // ---- Layout Row 7: Inactive Pane Dim Numeric Spinbox (0..60 %) ----
        .l7_dim:
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.lbl_x]
            a2:32 = mem32[stack + frame.row_y]
            t0:32 = mem32[stack + frame.lbl_dy]
            a2:32 += t0:32
            addr.near @a3, s_lbl_dim
            a4:32 = 12
            a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_pri]
            invoke ui.ui_text

            a0:32 = 138
            a1:32 = dpi:32
            invoke ui.ui_dp
            t1:32 = mem32[stack + frame.ctrl_x]
            res:32 += t1:32
            mem32[stack + frame.brect + abi.Rect.x] = res:32
            t1:32 = mem32[stack + frame.seg_y]
            mem32[stack + frame.brect + abi.Rect.y] = t1:32
            a0:32 = 150
            a1:32 = dpi:32
            invoke ui.ui_dp
            mem32[stack + frame.brect + abi.Rect.w] = res:32
            t1:32 = mem32[stack + frame.seg_h]
            mem32[stack + frame.brect + abi.Rect.h] = t1:32

            t0:32 = mem32[st + SettingsState.edit_field]
            if t0:32 == EDIT_INACTIVE_DIM then
                a2 = st
                a2 += SettingsState.edit_buf
                a3:32 = 1
            else
                a0:32 = 15
                a1 = mem64[mut + SettingsMut.prefs]
                if a1 ~= 0 then
                    a0:32 = mem32[a1 + abi.RotomPrefs.inactive_dim]
                end
                addr.near @a1, s_suf_pct
                addr_stack @a2, frame.pct_buf
                invoke _settings_fmt_u32_suf
                addr_stack @a2, frame.pct_buf
                a3:32 = 0
            end
            addr_stack @a0, frame.uictx
            addr_stack @a1, frame.brect
            a4:32 = 0
            invoke ui.ui_spinbox

        .lay_next_row:
            t0:32 = mem32[stack + frame.row_i]
            t0:32 += 1
            mem32[stack + frame.row_i] = t0:32
            goto .lay_row_loop

        // ====================================================================
        // TAB 2: PROFILES (Windows Terminal-Style View / Add / Edit / Delete / Launch)
        // ====================================================================
        .paint_tab_profiles:
            // Section 0 caption: "Shell Profiles" + "+ Add" button (and "<" / ">" when > 4 profiles)
            a0:32 = 48
            a1:32 = dpi:32
            invoke ui.ui_dp
            a2:32 = py:32
            a2:32 += res:32
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.lbl_x]
            addr.near @a3, s_sec_prof
            a4:32 = 14
            a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_sec]
            a5:32 |= 0x02000000
            invoke ui.ui_text

            // "+ Add" pill button top-right (x=592..666, y=44..64)
            a0:32 = 592
            a1:32 = dpi:32
            invoke ui.ui_dp
            res:32 += px:32
            mem32[stack + frame.brect + abi.Rect.x] = res:32
            a0:32 = 44
            a1:32 = dpi:32
            invoke ui.ui_dp
            res:32 += py:32
            mem32[stack + frame.brect + abi.Rect.y] = res:32
            a0:32 = 74
            a1:32 = dpi:32
            invoke ui.ui_dp
            mem32[stack + frame.brect + abi.Rect.w] = res:32
            a0:32 = 20
            a1:32 = dpi:32
            invoke ui.ui_dp
            mem32[stack + frame.brect + abi.Rect.h] = res:32
            addr_stack @a0, frame.uictx
            addr_stack @a1, frame.brect
            addr.near @a2, s_pr_add
            a3:32 = ui.UI_BTN_ACTIVE
            invoke ui.ui_button

            // Profile list card (x=194, y=68, w=472, h=112 -> 4 rows x 28dp)
            a0:32 = SETTINGS_PROF_LIST_Y
            a1:32 = dpi:32
            invoke ui.ui_dp
            res:32 += py:32
            mem32[stack + frame.wrect + abi.Rect.y] = res:32
            t0:32 = mem32[stack + frame.grp_x]
            mem32[stack + frame.wrect + abi.Rect.x] = t0:32
            t0:32 = mem32[stack + frame.grp_w]
            mem32[stack + frame.wrect + abi.Rect.w] = t0:32
            a0:32 = SETTINGS_PROF_VIS_CNT * SETTINGS_PROF_LIST_RH
            a1:32 = dpi:32
            invoke ui.ui_dp
            mem32[stack + frame.wrect + abi.Rect.h] = res:32
            a0:32 = 8
            a1:32 = dpi:32
            invoke ui.ui_dp
            a2:32 = res:32
            addr_stack @a0, frame.uictx
            addr_stack @a1, frame.wrect
            invoke ui.ui_well

            a0 = mem64[mut + SettingsMut.profiles]
            if a0 == 0 then
                goto .draw_footer
            end

            // Optional "<" / ">" paging buttons when profile count > 4 (x=544..586, y=44..64)
            t0:32 = mem32[a0 + profiles.ProfileStore.count]
            if t0:32 >u SETTINGS_PROF_VIS_CNT then
                a0:32 = 544
                a1:32 = dpi:32
                invoke ui.ui_dp
                res:32 += px:32
                mem32[stack + frame.brect + abi.Rect.x] = res:32
                a0:32 = 44
                a1:32 = dpi:32
                invoke ui.ui_dp
                res:32 += py:32
                mem32[stack + frame.brect + abi.Rect.y] = res:32
                a0:32 = 20
                a1:32 = dpi:32
                invoke ui.ui_dp
                mem32[stack + frame.brect + abi.Rect.w] = res:32
                mem32[stack + frame.brect + abi.Rect.h] = res:32
                addr_stack @a0, frame.uictx
                addr_stack @a1, frame.brect
                addr.near @a2, s_pr_prev
                a3:32 = ui.UI_BTN_SUBTLE
                invoke ui.ui_button

                a0:32 = 566
                a1:32 = dpi:32
                invoke ui.ui_dp
                res:32 += px:32
                mem32[stack + frame.brect + abi.Rect.x] = res:32
                addr_stack @a0, frame.uictx
                addr_stack @a1, frame.brect
                addr.near @a2, s_pr_next
                a3:32 = ui.UI_BTN_SUBTLE
                invoke ui.ui_button
            end

            // Render visible profile rows (0..3)
            t0:32 = 0
            mem32[stack + frame.row_i] = t0:32
        .prof_list_lp:
            t0:32 = mem32[stack + frame.row_i]
            if t0:32 >=u SETTINGS_PROF_VIS_CNT then
                goto .prof_editor
            end
            a0 = mem64[mut + SettingsMut.profiles]
            t1:32 = mem32[a0 + profiles.ProfileStore.scroll_off]
            t1:32 += t0:32                  // p_idx = scroll_off + row_i
            a1:32 = mem32[a0 + profiles.ProfileStore.count]
            if t1:32 >=u a1:32 then
                goto .prof_editor
            end
            mem32[stack + frame.cur_val] = t1:32

            // Row top y = py + dp(SETTINGS_PROF_LIST_Y + row_i * 28)
            a0:32 = SETTINGS_PROF_LIST_RH
            a0:32 *= t0:32
            a0:32 += SETTINGS_PROF_LIST_Y
            a1:32 = dpi:32
            invoke ui.ui_dp
            res:32 += py:32
            mem32[stack + frame.row_y] = res:32

            // Highlight selected profile row with subtle accent pill
            a0 = mem64[mut + SettingsMut.profiles]
            t0:32 = mem32[a0 + profiles.ProfileStore.selected]
            t1:32 = mem32[stack + frame.cur_val]
            if t0:32 == t1:32 then
                a0:32 = mem32[stack + frame.accent]
                a1:32 = 52
                invoke blit.premul_rgb
                mem32[stack + frame.fill_p] = res:32
                a0:32 = SETTINGS_PROF_LIST_RH - 4
                a1:32 = dpi:32
                invoke ui.ui_dp
                a3:32 = res:32
                a3:32 <<= 16
                t0:32 = mem32[stack + frame.grp_w]
                t0:32 -= 8
                a3:32 |= t0:32
                a4:32 = 6
                a5:32 = mem32[stack + frame.fill_p]
                a1:32 = mem32[stack + frame.grp_x]
                a1:32 += 4
                a2:32 = mem32[stack + frame.row_y]
                a2:32 += 2
                addr_stack @a0, frame.uictx
                invoke blit.fill_round_rect_aa
            end

            // Fetch Profile*
            a0 = mem64[mut + SettingsMut.profiles]
            a1:32 = mem32[stack + frame.cur_val]
            invoke profiles.profiles_get
            if res == 0 then
                goto .prof_list_nx
            end
            // Draw 16dp badge on left of row
            t0:32 = mem32[res + profiles.Profile.badge_rgb]
            mem32[stack + frame.col_i] = t0:32
            a0:32 = 10
            a1:32 = dpi:32
            invoke ui.ui_dp
            t0:32 = mem32[stack + frame.grp_x]
            t0:32 += res:32
            mem32[stack + frame.seg_y] = t0:32  // badge_x
            a0:32 = 6
            a1:32 = dpi:32
            invoke ui.ui_dp
            t0:32 = mem32[stack + frame.row_y]
            t0:32 += res:32
            mem32[stack + frame.fill_p] = t0:32 // badge_y
            a0:32 = 16
            a1:32 = dpi:32
            invoke ui.ui_dp
            a3:32 = res:32                      // badge_sz
            a1:32 = mem32[stack + frame.seg_y]
            a2:32 = mem32[stack + frame.fill_p]
            a4:32 = mem32[stack + frame.col_i]
            addr_stack @a0, frame.uictx
            invoke ui.ui_app_badge

            // Profile name (x = grp_x + dp(34), y = row_y + dp(8))
            a0:32 = 34
            a1:32 = dpi:32
            invoke ui.ui_dp
            t0:32 = mem32[stack + frame.grp_x]
            t0:32 += res:32
            mem32[stack + frame.seg_y] = t0:32  // name_x
            a0:32 = 140
            a1:32 = dpi:32
            invoke ui.ui_dp
            mem32[stack + frame.col_i] = res:32 // name_max_w
            a0:32 = 8
            a1:32 = dpi:32
            invoke ui.ui_dp
            t0:32 = mem32[stack + frame.row_y]
            t0:32 += res:32
            mem32[stack + frame.fill_p] = t0:32 // text_y

            a0 = mem64[mut + SettingsMut.profiles]
            a1:32 = mem32[stack + frame.cur_val]
            invoke profiles.profiles_get
            a3 = res
            a3 += profiles.Profile.name
            a4:32 = mem32[stack + frame.col_i]
            a4:32 <<= 16
            t0:32 = mem32[res + profiles.Profile.name_len]
            a4:32 |= t0:32
            a1:32 = mem32[stack + frame.seg_y]
            a2:32 = mem32[stack + frame.fill_p]
            a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_pri]
            addr_stack @a0, frame.uictx
            invoke ui.ui_text_clipped

            // Command preview in muted ink (x = grp_x + dp(180), max_w = dp(210))
            a0:32 = 180
            a1:32 = dpi:32
            invoke ui.ui_dp
            t0:32 = mem32[stack + frame.grp_x]
            t0:32 += res:32
            mem32[stack + frame.seg_y] = t0:32
            a0:32 = 210
            a1:32 = dpi:32
            invoke ui.ui_dp
            mem32[stack + frame.col_i] = res:32

            a0 = mem64[mut + SettingsMut.profiles]
            a1:32 = mem32[stack + frame.cur_val]
            invoke profiles.profiles_get
            a3 = res
            a3 += profiles.Profile.cmd
            a4:32 = mem32[stack + frame.col_i]
            a4:32 <<= 16
            t0:32 = mem32[res + profiles.Profile.cmd_len]
            a4:32 |= t0:32
            a1:32 = mem32[stack + frame.seg_y]
            a2:32 = mem32[stack + frame.fill_p]
            a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_sec]
            a5:32 |= 0x02000000
            addr_stack @a0, frame.uictx
            invoke ui.ui_text_clipped

            // Right-aligned "Default" tag on default_idx
            a0 = mem64[mut + SettingsMut.profiles]
            t0:32 = mem32[a0 + profiles.ProfileStore.default_idx]
            t1:32 = mem32[stack + frame.cur_val]
            if t0:32 == t1:32 then
                a0:32 = 408
                a1:32 = dpi:32
                invoke ui.ui_dp
                a1:32 = mem32[stack + frame.grp_x]
                a1:32 += res:32
                a2:32 = mem32[stack + frame.fill_p]
                addr.near @a3, s_pr_def
                a4:32 = 7
                a5:32 = mem32[stack + frame.accent]
                a5:32 |= 0x02000000
                addr_stack @a0, frame.uictx
                invoke ui.ui_text
            end

        .prof_list_nx:
            t0:32 = mem32[stack + frame.row_i]
            t0:32 += 1
            mem32[stack + frame.row_i] = t0:32
            goto .prof_list_lp

        // ---- Selected Profile Editor Card (4 rows x 36dp at y=196..340) ----
        .prof_editor:
            a0:32 = SETTINGS_PROF_EDIT_Y
            a1:32 = dpi:32
            invoke ui.ui_dp
            a2:32 = py:32
            a2:32 += res:32
            mem32[stack + frame.row_y] = a2:32
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.grp_x]
            a3:32 = mem32[stack + frame.grp_w]
            a4:32 = 4
            a5:32 = dpi:32
            invoke _settings_draw_group_card

            // Render 3 editable text rows: Name (0), Command (1), Start Dir (2)
            t0:32 = 0
            mem32[stack + frame.row_i] = t0:32
        .prof_fld_lp:
            t0:32 = mem32[stack + frame.row_i]
            if t0:32 >=u 3 then
                goto .prof_badge_row
            end

            // Row Y = py + dp(SETTINGS_PROF_EDIT_Y + row_i * 36)
            a0:32 = SETTINGS_ROW_H
            a0:32 *= t0:32
            a0:32 += SETTINGS_PROF_EDIT_Y
            a1:32 = dpi:32
            invoke ui.ui_dp
            res:32 += py:32
            mem32[stack + frame.row_y] = res:32

            // Label on left
            t0:32 = mem32[stack + frame.row_i]
            if t0:32 == 0 then
                addr.near @a3, s_pr_fnm
                a4:32 = 4
            elseif t0:32 == 1 then
                addr.near @a3, s_pr_fcm
                a4:32 = 7
            else
                addr.near @a3, s_pr_fcw
                a4:32 = 9
            end
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.lbl_x]
            a2:32 = mem32[stack + frame.row_y]
            t1:32 = mem32[stack + frame.lbl_dy]
            a2:32 += t1:32
            a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_pri]
            invoke ui.ui_text

            // Input box rect: x = px + dp(310), w = dp(344), y = row_y + (row_h-seg_h)/2, h = seg_h
            a0:32 = 310
            a1:32 = dpi:32
            invoke ui.ui_dp
            res:32 += px:32
            mem32[stack + frame.wrect + abi.Rect.x] = res:32
            a0:32 = 344
            a1:32 = dpi:32
            invoke ui.ui_dp
            mem32[stack + frame.wrect + abi.Rect.w] = res:32
            t1:32 = mem32[stack + frame.row_h]
            t0:32 = mem32[stack + frame.seg_h]
            t1:32 -= t0:32
            t1:32 >>= 1
            t0:32 = mem32[stack + frame.row_y]
            t1:32 += t0:32
            mem32[stack + frame.wrect + abi.Rect.y] = t1:32
            t0:32 = mem32[stack + frame.seg_h]
            mem32[stack + frame.wrect + abi.Rect.h] = t0:32

            // Draw subtle input well; if actively editing this field, draw accent focus outline!
            t0:32 = mem32[stack + frame.row_i]
            t0:32 += 1                      // PROF_FIELD_NAME=1, CMD=2, CWD=3
            t1:32 = mem32[st + SettingsState.edit_field]
            if t0:32 == t1:32 then
                a0:32 = mem32[stack + frame.accent]
                a0:32 |= 0xFF000000
                mem32[stack + frame.fill_p] = a0:32
                a0:32 = 6
                a1:32 = dpi:32
                invoke ui.ui_dp
                a2:32 = res:32
                addr_stack @a0, frame.uictx
                addr_stack @a1, frame.wrect
                a3:32 = mem32[stack + frame.uictx + ui.UiContext.well_bg]
                a3:32 |= 0xFF000000
                a4:32 = mem32[stack + frame.fill_p]
                a5:32 = 0
                invoke ui.ui_round_card
            else
                a0:32 = 6
                a1:32 = dpi:32
                invoke ui.ui_dp
                a2:32 = res:32
                addr_stack @a0, frame.uictx
                addr_stack @a1, frame.wrect
                invoke ui.ui_well
            end

            // Draw field value text (or placeholder "Inherit" for empty Start Dir)
            a0 = mem64[mut + SettingsMut.profiles]
            a1:32 = mem32[a0 + profiles.ProfileStore.selected]
            invoke profiles.profiles_get
            if res ~= 0 then
                a0:32 = 8
                a1:32 = dpi:32
                invoke ui.ui_dp
                mem32[stack + frame.seg_y] = res:32 // pad_x
                a0:32 = 5
                a1:32 = dpi:32
                invoke ui.ui_dp
                mem32[stack + frame.fill_p] = res:32 // pad_y

                a0 = mem64[mut + SettingsMut.profiles]
                a1:32 = mem32[a0 + profiles.ProfileStore.selected]
                invoke profiles.profiles_get
                t0:32 = mem32[stack + frame.row_i]
                if t0:32 == 0 then
                    a3 = res
                    a3 += profiles.Profile.name
                    t1:32 = mem32[res + profiles.Profile.name_len]
                    a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_pri]
                elseif t0:32 == 1 then
                    a3 = res
                    a3 += profiles.Profile.cmd
                    t1:32 = mem32[res + profiles.Profile.cmd_len]
                    a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_pri]
                else
                    t1:32 = mem32[res + profiles.Profile.cwd_len]
                    if t1:32 == 0 then
                        addr.near @a3, s_pr_inh
                        t1:32 = 7
                        a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_sec]
                    else
                        a3 = res
                        a3 += profiles.Profile.cwd
                        a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_pri]
                    end
                end
                t0:32 = mem32[stack + frame.seg_y]
                a4:32 = mem32[stack + frame.wrect + abi.Rect.w]
                a4:32 -= t0:32
                a4:32 -= t0:32
                if a4:32 <s 16 then
                    a4:32 = 16
                end
                a4:32 <<= 16
                a4:32 |= t1:32
                a1:32 = mem32[stack + frame.wrect + abi.Rect.x]
                a1:32 += t0:32
                a2:32 = mem32[stack + frame.wrect + abi.Rect.y]
                t0:32 = mem32[stack + frame.fill_p]
                a2:32 += t0:32
                addr_stack @a0, frame.uictx
                invoke ui.ui_text_clipped
            end

            t0:32 = mem32[stack + frame.row_i]
            t0:32 += 1
            mem32[stack + frame.row_i] = t0:32
            goto .prof_fld_lp

        // ---- Row 3 of Editor Card: Badge Color Swatches ----
        .prof_badge_row:
            a0:32 = SETTINGS_PROF_EDIT_Y + 3 * SETTINGS_ROW_H
            a1:32 = dpi:32
            invoke ui.ui_dp
            res:32 += py:32
            mem32[stack + frame.row_y] = res:32

            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.lbl_x]
            a2:32 = mem32[stack + frame.row_y]
            t0:32 = mem32[stack + frame.lbl_dy]
            a2:32 += t0:32
            addr.near @a3, s_pr_fbg
            a4:32 = 11
            a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_pri]
            invoke ui.ui_text

            a0 = mem64[mut + SettingsMut.profiles]
            a1:32 = mem32[a0 + profiles.ProfileStore.selected]
            invoke profiles.profiles_get
            t0:32 = 0
            if res ~= 0 then
                t0:32 = mem32[res + profiles.Profile.badge_rgb]
            end
            mem32[stack + frame.cur_val] = t0:32

            a0:32 = 24
            a1:32 = dpi:32
            invoke ui.ui_dp
            mem32[stack + frame.brect + abi.Rect.w] = res:32
            mem32[stack + frame.brect + abi.Rect.h] = res:32
            t1:32 = mem32[stack + frame.row_h]
            t1:32 -= res:32
            t1:32 >>= 1
            t0:32 = mem32[stack + frame.row_y]
            t1:32 += t0:32
            mem32[stack + frame.brect + abi.Rect.y] = t1:32

            t0:32 = 0
            mem32[stack + frame.col_i] = t0:32
            while t0:32 <u 6 do
                a0:32 = 30
                a0:32 *= t0:32
                a0:32 += 310
                a1:32 = dpi:32
                invoke ui.ui_dp
                res:32 += px:32
                mem32[stack + frame.brect + abi.Rect.x] = res:32

                t0:32 = mem32[stack + frame.col_i]
                if t0:32 == 0 then
                    movi @a2, profiles.PROF_COL_BLUE
                elseif t0:32 == 1 then
                    movi @a2, profiles.PROF_COL_INDIGO
                elseif t0:32 == 2 then
                    movi @a2, profiles.PROF_COL_EMERALD
                elseif t0:32 == 3 then
                    movi @a2, profiles.PROF_COL_AMBER
                elseif t0:32 == 4 then
                    movi @a2, profiles.PROF_COL_CORAL
                else
                    movi @a2, profiles.PROF_COL_GRAPHITE
                end
                a3:32 = 0
                t1:32 = mem32[stack + frame.cur_val]
                if a2:32 == t1:32 then
                    a3:32 = ui.UI_BTN_ACTIVE
                end
                addr_stack @a0, frame.uictx
                addr_stack @a1, frame.brect
                invoke ui.ui_swatch

                t0:32 = mem32[stack + frame.col_i]
                t0:32 += 1
                mem32[stack + frame.col_i] = t0:32
            end

            // ---- Bottom Action Bar (y=350..376): Launch Tab | Set Default | Delete ----
            a0:32 = SETTINGS_PROF_ACT_Y
            a1:32 = dpi:32
            invoke ui.ui_dp
            res:32 += py:32
            mem32[stack + frame.brect + abi.Rect.y] = res:32
            a0:32 = 26
            a1:32 = dpi:32
            invoke ui.ui_dp
            mem32[stack + frame.brect + abi.Rect.h] = res:32

            // 1. Launch Tab (x=194, w=116)
            t0:32 = mem32[stack + frame.grp_x]
            mem32[stack + frame.brect + abi.Rect.x] = t0:32
            a0:32 = 116
            a1:32 = dpi:32
            invoke ui.ui_dp
            mem32[stack + frame.brect + abi.Rect.w] = res:32
            addr_stack @a0, frame.uictx
            addr_stack @a1, frame.brect
            addr.near @a2, s_pr_lch
            a3:32 = ui.UI_BTN_ACTIVE
            invoke ui.ui_button

            // 2. Set Default (x=320, w=112)
            a0:32 = 320
            a1:32 = dpi:32
            invoke ui.ui_dp
            res:32 += px:32
            mem32[stack + frame.brect + abi.Rect.x] = res:32
            a0:32 = 112
            a1:32 = dpi:32
            invoke ui.ui_dp
            mem32[stack + frame.brect + abi.Rect.w] = res:32
            addr_stack @a0, frame.uictx
            addr_stack @a1, frame.brect
            addr.near @a2, s_pr_sdef
            a3:32 = ui.UI_BTN_THUMB
            invoke ui.ui_button

            // 3. Delete (x=578, w=88) when count > 1
            a0 = mem64[mut + SettingsMut.profiles]
            t0:32 = mem32[a0 + profiles.ProfileStore.count]
            if t0:32 >u 1 then
                a0:32 = 578
                a1:32 = dpi:32
                invoke ui.ui_dp
                res:32 += px:32
                mem32[stack + frame.brect + abi.Rect.x] = res:32
                a0:32 = 88
                a1:32 = dpi:32
                invoke ui.ui_dp
                mem32[stack + frame.brect + abi.Rect.w] = res:32
                addr_stack @a0, frame.uictx
                addr_stack @a1, frame.brect
                addr.near @a2, s_pr_del
                a3:32 = ui.UI_BTN_HOVER
                invoke ui.ui_button
            end
            goto .draw_footer

        // ====================================================================
        // TAB 5: TERMINAL (Rex Cursor & Interaction Behavior)
        // ====================================================================
        .paint_tab_terminal:
            // Section 0 caption: "Cursor"
            a0:32 = 48
            a1:32 = dpi:32
            invoke ui.ui_dp
            a2:32 = py:32
            a2:32 += res:32
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.lbl_x]
            addr.near @a3, s_sec_cursor
            a4:32 = 6
            a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_sec]
            a5:32 |= 0x02000000
            invoke ui.ui_text

            // Group 0 card (3 rows: Cursor Style, Cursor Blink, Force Cursor)
            a0:32 = SETTINGS_TRM_G0_Y
            a1:32 = dpi:32
            invoke ui.ui_dp
            a2:32 = py:32
            a2:32 += res:32
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.grp_x]
            a3:32 = mem32[stack + frame.grp_w]
            a4:32 = 3
            a5:32 = dpi:32
            invoke _settings_draw_group_card

            // Section 1 caption: "Interaction & Behavior"
            a0:32 = 190
            a1:32 = dpi:32
            invoke ui.ui_dp
            a2:32 = py:32
            a2:32 += res:32
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.lbl_x]
            addr.near @a3, s_sec_behav
            a4:32 = 22
            a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_sec]
            a5:32 |= 0x02000000
            invoke ui.ui_text

            // Group 1 card (3 rows: Focus Mouse, Auto-Balance, Scroll Speed)
            a0:32 = SETTINGS_TRM_G1_Y
            a1:32 = dpi:32
            invoke ui.ui_dp
            a2:32 = py:32
            a2:32 += res:32
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.grp_x]
            a3:32 = mem32[stack + frame.grp_w]
            a4:32 = 3
            a5:32 = dpi:32
            invoke _settings_draw_group_card

            // Interactive Terminal rows 0..5
            t0:32 = 0
            mem32[stack + frame.row_i] = t0:32
        .trm_row_loop:
            t0:32 = mem32[stack + frame.row_i]
            if t0:32 >=u SETTINGS_TERM_ROWS then
                // Subtle status caption for OSC 7501 Program Status Protocol
                a0:32 = 336
                a1:32 = dpi:32
                invoke ui.ui_dp
                a2:32 = py:32
                a2:32 += res:32
                addr_stack @a0, frame.uictx
                a1:32 = mem32[stack + frame.lbl_x]
                addr.near @a3, s_osc7501_note
                a4:32 = 43
                a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_sec]
                a5:32 |= 0x02000000
                invoke ui.ui_text
                goto .draw_footer
            end

            a0:32 = SETTINGS_TAB_TERMINAL
            a1:32 = t0:32
            invoke _settings_row_logical_y
            a0:32 = res:32
            a1:32 = dpi:32
            invoke ui.ui_dp
            res:32 += py:32
            mem32[stack + frame.row_y] = res:32

            t1:32 = mem32[stack + frame.row_h]
            t0:32 = mem32[stack + frame.seg_h]
            t1:32 -= t0:32
            t1:32 >>= 1
            t0:32 = mem32[stack + frame.row_y]
            t1:32 += t0:32
            mem32[stack + frame.seg_y] = t1:32

            t0:32 = mem32[stack + frame.row_i]
            t1:32 = mem32[st + SettingsState.sel_row]
            if t0:32 == t1:32 then
                a0:32 = SETTINGS_GRP_X + 6
                a1:32 = dpi:32
                invoke ui.ui_dp
                a1:32 = px:32
                a1:32 += res:32
                a2:32 = mem32[stack + frame.seg_y]
                a2:32 += 5
                a3:32 = mem32[stack + frame.seg_h]
                a3:32 -= 10
                a3:32 <<= 16
                a3:32 |= 3
                a4:32 = 1
                a5:32 = mem32[stack + frame.accent]
                a5:32 |= 0xFF000000
                addr_stack @a0, frame.uictx
                invoke blit.fill_round_rect_aa
            end

            t0:32 = mem32[stack + frame.row_i]
            if t0:32 == 0 then
                // Row 0: Cursor Style (Block, Underline, Beam) — segmented well
                t0:32 = mem32[stack + frame.ctrl_x]
                mem32[stack + frame.wrect + abi.Rect.x] = t0:32
                t0:32 = mem32[stack + frame.seg_y]
                mem32[stack + frame.wrect + abi.Rect.y] = t0:32
                t0:32 = mem32[stack + frame.ctrl_w]
                mem32[stack + frame.wrect + abi.Rect.w] = t0:32
                t0:32 = mem32[stack + frame.seg_h]
                mem32[stack + frame.wrect + abi.Rect.h] = t0:32
                a0:32 = 7
                a1:32 = dpi:32
                invoke ui.ui_dp
                a2:32 = res:32
                addr_stack @a0, frame.uictx
                addr_stack @a1, frame.wrect
                invoke ui.ui_well

                addr_stack @a0, frame.uictx
                a1:32 = mem32[stack + frame.lbl_x]
                a2:32 = mem32[stack + frame.row_y]
                t0:32 = mem32[stack + frame.lbl_dy]
                a2:32 += t0:32
                addr.near @a3, s_lbl_cur
                a4:32 = 12
                a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_pri]
                invoke ui.ui_text

                t0:32 = mem32[mut + SettingsMut.ui_flags]
                t0:32 &= abi.UI_CURSOR_MASK
                t0:32 >>= abi.UI_CURSOR_SHIFT
                if t0:32 ~= 0 then
                    t0:32 -= 1
                end
                mem32[stack + frame.cur_val] = t0:32

                t0:32 = 0
                mem32[stack + frame.col_i] = t0:32
                while t0:32 <u 3 do
                    a0:32 = 96
                    a0:32 *= t0:32
                    a0:32 += 2
                    a1:32 = dpi:32
                    invoke ui.ui_dp
                    t1:32 = mem32[stack + frame.ctrl_x]
                    res:32 += t1:32
                    mem32[stack + frame.brect + abi.Rect.x] = res:32
                    a0:32 = 92
                    a1:32 = dpi:32
                    invoke ui.ui_dp
                    mem32[stack + frame.brect + abi.Rect.w] = res:32
                    t1:32 = mem32[stack + frame.seg_y]
                    t1:32 += 2
                    mem32[stack + frame.brect + abi.Rect.y] = t1:32
                    t1:32 = mem32[stack + frame.seg_h]
                    t1:32 -= 4
                    mem32[stack + frame.brect + abi.Rect.h] = t1:32

                    t0:32 = mem32[stack + frame.col_i]
                    if t0:32 == 0 then
                        addr.near @a2, s_cu_blk
                    elseif t0:32 == 1 then
                        addr.near @a2, s_cu_und
                    else
                        addr.near @a2, s_cu_bem
                    end
                    a3:32 = ui.UI_BTN_SUBTLE
                    t1:32 = mem32[stack + frame.cur_val]
                    if t0:32 == t1:32 then
                        a3:32 = ui.UI_BTN_THUMB
                    end
                    addr_stack @a0, frame.uictx
                    addr_stack @a1, frame.brect
                    invoke ui.ui_button

                    t0:32 = mem32[stack + frame.col_i]
                    t0:32 += 1
                    mem32[stack + frame.col_i] = t0:32
                end
            elseif t0:32 == 1 then
                // Row 1: Cursor Blink Rate Numeric Spinbox (0=Off, 150..1500 ms)
                addr_stack @a0, frame.uictx
                a1:32 = mem32[stack + frame.lbl_x]
                a2:32 = mem32[stack + frame.row_y]
                t0:32 = mem32[stack + frame.lbl_dy]
                a2:32 += t0:32
                addr.near @a3, s_lbl_blink
                a4:32 = 12
                a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_pri]
                invoke ui.ui_text

                a0:32 = 138
                a1:32 = dpi:32
                invoke ui.ui_dp
                t1:32 = mem32[stack + frame.ctrl_x]
                res:32 += t1:32
                mem32[stack + frame.brect + abi.Rect.x] = res:32
                t1:32 = mem32[stack + frame.seg_y]
                mem32[stack + frame.brect + abi.Rect.y] = t1:32
                a0:32 = 150
                a1:32 = dpi:32
                invoke ui.ui_dp
                mem32[stack + frame.brect + abi.Rect.w] = res:32
                t1:32 = mem32[stack + frame.seg_h]
                mem32[stack + frame.brect + abi.Rect.h] = t1:32

                t0:32 = mem32[st + SettingsState.edit_field]
                if t0:32 == EDIT_BLINK_MS then
                    a2 = st
                    a2 += SettingsState.edit_buf
                    a3:32 = 1
                else
                    a0:32 = 530
                    a1 = mem64[mut + SettingsMut.prefs]
                    if a1 ~= 0 then
                        a0:32 = mem32[a1 + abi.RotomPrefs.blink_ms]
                    end
                    if a0:32 == 0 then
                        addr.near @a2, s_off
                    else
                        addr.near @a1, s_suf_ms
                        addr_stack @a2, frame.pct_buf
                        invoke _settings_fmt_u32_suf
                        addr_stack @a2, frame.pct_buf
                    end
                    a3:32 = 0
                end
                addr_stack @a0, frame.uictx
                addr_stack @a1, frame.brect
                a4:32 = 0
                invoke ui.ui_spinbox
            elseif t0:32 == 5 then
                // Row 5: Scroll Speed Numeric Spinbox (1..20 lines)
                addr_stack @a0, frame.uictx
                a1:32 = mem32[stack + frame.lbl_x]
                a2:32 = mem32[stack + frame.row_y]
                t0:32 = mem32[stack + frame.lbl_dy]
                a2:32 += t0:32
                addr.near @a3, s_lbl_scroll
                a4:32 = 12
                a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_pri]
                invoke ui.ui_text

                a0:32 = 138
                a1:32 = dpi:32
                invoke ui.ui_dp
                t1:32 = mem32[stack + frame.ctrl_x]
                res:32 += t1:32
                mem32[stack + frame.brect + abi.Rect.x] = res:32
                t1:32 = mem32[stack + frame.seg_y]
                mem32[stack + frame.brect + abi.Rect.y] = t1:32
                a0:32 = 150
                a1:32 = dpi:32
                invoke ui.ui_dp
                mem32[stack + frame.brect + abi.Rect.w] = res:32
                t1:32 = mem32[stack + frame.seg_h]
                mem32[stack + frame.brect + abi.Rect.h] = t1:32

                t0:32 = mem32[st + SettingsState.edit_field]
                if t0:32 == EDIT_SCROLL_LINES then
                    a2 = st
                    a2 += SettingsState.edit_buf
                    a3:32 = 1
                else
                    a0:32 = 3
                    a1 = mem64[mut + SettingsMut.prefs]
                    if a1 ~= 0 then
                        a0:32 = mem32[a1 + abi.RotomPrefs.scroll_lines]
                    end
                    addr.near @a1, s_suf_ln
                    addr_stack @a2, frame.pct_buf
                    invoke _settings_fmt_u32_suf
                    addr_stack @a2, frame.pct_buf
                    a3:32 = 0
                end
                addr_stack @a0, frame.uictx
                addr_stack @a1, frame.brect
                a4:32 = 0
                invoke ui.ui_spinbox
            else
                // Rows 2, 3, 4: Tactile Toggle Switches (Force Cursor, Focus Mouse, Auto-Balance)
                if t0:32 == 2 then
                    addr.near @a3, s_lbl_fcur
                    a4:32 = 12
                elseif t0:32 == 3 then
                    addr.near @a3, s_lbl_fmouse
                    a4:32 = 11
                else
                    addr.near @a3, s_lbl_abal
                    a4:32 = 12
                end
                addr_stack @a0, frame.uictx
                a1:32 = mem32[stack + frame.lbl_x]
                a2:32 = mem32[stack + frame.row_y]
                t1:32 = mem32[stack + frame.lbl_dy]
                a2:32 += t1:32
                a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_pri]
                invoke ui.ui_text

                t0:32 = 0
                a0 = mem64[mut + SettingsMut.prefs]
                if a0 ~= 0 then
                    t1:32 = mem32[a0 + abi.RotomPrefs.flags]
                    a1:32 = mem32[stack + frame.row_i]
                    if a1:32 == 2 then
                        t1:32 &= abi.PREF_FORCE_CUR
                    elseif a1:32 == 3 then
                        t1:32 &= abi.PREF_FOCUS_MOUSE
                    else
                        t1:32 &= abi.PREF_AUTOBALANCE
                    end
                    if t1:32 ~= 0 then
                        t0:32 = 1
                    end
                end
                mem32[stack + frame.cur_val] = t0:32

                a0:32 = 250
                a1:32 = dpi:32
                invoke ui.ui_dp
                a1:32 = mem32[stack + frame.ctrl_x]
                a1:32 += res:32
                mem32[stack + frame.cl_cx] = a1:32
                a0:32 = 8
                a1:32 = dpi:32
                invoke ui.ui_dp
                a2:32 = mem32[stack + frame.row_y]
                a2:32 += res:32
                addr_stack @a0, frame.uictx
                a1:32 = mem32[stack + frame.cl_cx]
                a3:32 = mem32[stack + frame.cur_val]
                a4:32 = 0
                invoke ui.ui_toggle_switch
            end

            t0:32 = mem32[stack + frame.row_i]
            t0:32 += 1
            mem32[stack + frame.row_i] = t0:32
            goto .trm_row_loop

        // ====================================================================
        // TAB 2: SHORTCUTS (Inset-grouped keybinding reference)
        // ====================================================================
        .paint_tab_shortcuts:
            a0:32 = 48
            a1:32 = dpi:32
            invoke ui.ui_dp
            a2:32 = py:32
            a2:32 += res:32
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.lbl_x]
            addr.near @a3, s_sec_tabs
            a4:32 = 12
            a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_sec]
            a5:32 |= 0x02000000
            invoke ui.ui_text

            a0:32 = SETTINGS_KEY_G0_Y
            a1:32 = dpi:32
            invoke ui.ui_dp
            a2:32 = py:32
            a2:32 += res:32
            mem32[stack + frame.row_y] = a2:32
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.grp_x]
            a3:32 = mem32[stack + frame.grp_w]
            a4:32 = 5
            a5:32 = dpi:32
            invoke _settings_draw_group_card

            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.grp_x]
            a2:32 = mem32[stack + frame.row_y]
            a3:32 = mem32[stack + frame.grp_w]
            addr.near @a4, s_k_l0
            addr.near @a5, s_k_v0
            invoke _settings_draw_info_row

            t0:32 = mem32[stack + frame.row_y]
            t1:32 = mem32[stack + frame.row_h]
            t0:32 += t1:32
            mem32[stack + frame.row_y] = t0:32
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.grp_x]
            a2:32 = t0:32
            a3:32 = mem32[stack + frame.grp_w]
            addr.near @a4, s_k_l1
            addr.near @a5, s_k_v1
            invoke _settings_draw_info_row

            t0:32 = mem32[stack + frame.row_y]
            t1:32 = mem32[stack + frame.row_h]
            t0:32 += t1:32
            mem32[stack + frame.row_y] = t0:32
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.grp_x]
            a2:32 = t0:32
            a3:32 = mem32[stack + frame.grp_w]
            addr.near @a4, s_k_l2
            addr.near @a5, s_k_v2
            invoke _settings_draw_info_row

            t0:32 = mem32[stack + frame.row_y]
            t1:32 = mem32[stack + frame.row_h]
            t0:32 += t1:32
            mem32[stack + frame.row_y] = t0:32
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.grp_x]
            a2:32 = t0:32
            a3:32 = mem32[stack + frame.grp_w]
            addr.near @a4, s_k_l3
            addr.near @a5, s_k_v3
            invoke _settings_draw_info_row

            t0:32 = mem32[stack + frame.row_y]
            t1:32 = mem32[stack + frame.row_h]
            t0:32 += t1:32
            mem32[stack + frame.row_y] = t0:32
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.grp_x]
            a2:32 = t0:32
            a3:32 = mem32[stack + frame.grp_w]
            addr.near @a4, s_k_l4
            addr.near @a5, s_k_v4
            invoke _settings_draw_info_row

            // Second group: "Appearance & View"
            a0:32 = 262
            a1:32 = dpi:32
            invoke ui.ui_dp
            a2:32 = py:32
            a2:32 += res:32
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.lbl_x]
            addr.near @a3, s_sec_view
            a4:32 = 17
            a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_sec]
            a5:32 |= 0x02000000
            invoke ui.ui_text

            a0:32 = SETTINGS_KEY_G1_Y
            a1:32 = dpi:32
            invoke ui.ui_dp
            a2:32 = py:32
            a2:32 += res:32
            mem32[stack + frame.row_y] = a2:32
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.grp_x]
            a3:32 = mem32[stack + frame.grp_w]
            a4:32 = 3
            a5:32 = dpi:32
            invoke _settings_draw_group_card

            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.grp_x]
            a2:32 = mem32[stack + frame.row_y]
            a3:32 = mem32[stack + frame.grp_w]
            addr.near @a4, s_k_l5
            addr.near @a5, s_k_v5
            invoke _settings_draw_info_row

            t0:32 = mem32[stack + frame.row_y]
            t1:32 = mem32[stack + frame.row_h]
            t0:32 += t1:32
            mem32[stack + frame.row_y] = t0:32
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.grp_x]
            a2:32 = t0:32
            a3:32 = mem32[stack + frame.grp_w]
            addr.near @a4, s_k_l6
            addr.near @a5, s_k_v6
            invoke _settings_draw_info_row

            t0:32 = mem32[stack + frame.row_y]
            t1:32 = mem32[stack + frame.row_h]
            t0:32 += t1:32
            mem32[stack + frame.row_y] = t0:32
            addr_stack @a0, frame.uictx
            a1:32 = mem32[stack + frame.grp_x]
            a2:32 = t0:32
            a3:32 = mem32[stack + frame.grp_w]
            addr.near @a4, s_k_l7
            addr.near @a5, s_k_v7
            invoke _settings_draw_info_row
            goto .done

        // Footer hint centered in detail pane (for Appearance & Terminal tabs)
        .draw_footer:
            addr_stack @a0, frame.uictx
            addr.near @a1, s_set_hint
            a2:32 = 52
            a3:32 = 2
            invoke ui.ui_measure_text
            t0:32 = mem32[stack + frame.pw]
            t1:32 = mem32[stack + frame.sb_w]
            t0:32 -= t1:32
            t0:32 -= res:32
            t0:32 >>= 1
            t0:32 += px:32
            t0:32 += t1:32
            mem32[stack + frame.cur_val] = t0:32

            a0:32 = 412
            a1:32 = dpi:32
            invoke ui.ui_dp
            a2:32 = py:32
            a2:32 += res:32
            a1:32 = mem32[stack + frame.cur_val]
            addr_stack @a0, frame.uictx
            addr.near @a3, s_set_hint
            a4:32 = 52
            a5:32 = mem32[stack + frame.uictx + ui.UiContext.fg_sec]
            a5:32 |= 0x02000000
            invoke ui.ui_text

        .done:
        end
        ret
    end

// 4. settings_handle_click(arg0=SettingsState*, arg1=mx, arg2=my,
//                          arg3=win_w_h_packed, arg4=SettingsMut*) -> ret0=chg_flags
settings_handle_click:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
        let t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0
        let st @ abi.s0, mx @ abi.s1, my @ abi.s2, mut @ abi.s3, dpi @ abi.s4

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, locals(rect: abi.Rect, tmp_buf: u8[24], tab: u32, pre_chg: u32, edit_id: u32), align 16
            st = a0
            mx:32 = a1:32
            my:32 = a2:32
            mut = a4

            a0:32 = mem32[mut + SettingsMut.ui_flags]
            invoke ui.ui_dpi_from_flags
            dpi:32 = res:32

            a0:32 = a3:32
            a3 >>= 32
            a1:32 = a3:32
            a2:32 = dpi:32
            addr_stack @a3, frame.rect
            invoke settings_panel_rect

            // Click outside panel -> close
            t0:32 = mem32[stack + frame.rect + abi.Rect.x]
            if mx:32 <s t0:32 then
                goto .close_panel
            end
            t1:32 = mem32[stack + frame.rect + abi.Rect.w]
            t0:32 += t1:32
            if mx:32 >=s t0:32 then
                goto .close_panel
            end
            t0:32 = mem32[stack + frame.rect + abi.Rect.y]
            if my:32 <s t0:32 then
                goto .close_panel
            end
            t1:32 = mem32[stack + frame.rect + abi.Rect.h]
            t0:32 += t1:32
            if my:32 >=s t0:32 then
                goto .close_panel
            end

            t0:32 = mem32[stack + frame.rect + abi.Rect.x]
            mx:32 -= t0:32
            t0:32 = mem32[stack + frame.rect + abi.Rect.y]
            my:32 -= t0:32
            if dpi:32 >u 96 then
                a0:32 = mx:32
                t1:32 = 96
                a0:32 *= t1:32
                a1:32 = dpi:32
                invoke _settings_udiv32
                mx:32 = res:32

                a0:32 = my:32
                t1:32 = 96
                a0:32 *= t1:32
                a1:32 = dpi:32
                invoke _settings_udiv32
                my:32 = res:32
            end

            // Left sidebar click -> switch active tab (0=Appearance, 1=Terminal, 2=Shortcuts)
            if mx:32 <s SETTINGS_SIDEBAR_W then
                if my:32 >=s SETTINGS_SB_Y0 then
                    if my:32 <s SETTINGS_SB_Y0 + SETTINGS_TAB_COUNT * SETTINGS_SB_STEP then
                        a0:32 = my:32
                        a0:32 -= SETTINGS_SB_Y0
                        a1:32 = SETTINGS_SB_STEP
                        invoke _settings_udiv32
                        if res:32 <u SETTINGS_TAB_COUNT then
                            mem32[st + SettingsState.active_tab] = res:32
                            t0:32 = 0
                            mem32[st + SettingsState.sel_row] = t0:32
                            mem32[st + SettingsState.dragging_alpha] = t0:32
                            mem32[st + SettingsState.edit_field] = t0:32
                            t0:32 = -1
                            mem32[st + SettingsState.hover_row] = t0:32
                            mem32[st + SettingsState.hover_col] = t0:32
                            res:32 = SETTINGS_CHG_PAINT
                            goto .done
                        end
                    end
                end
                res:32 = 0
                goto .done
            end

            // Top-right close button
            if my:32 <s SETTINGS_HDR_H then
                if mx:32 >=s SETTINGS_PANEL_W - 44 then
                    goto .close_panel
                end
                res:32 = 0
                goto .done
            end

            // Auto-commit any active typed field (>= 10) before processing the new click!
            t0:32 = 0
            mem32[stack + frame.pre_chg] = t0:32
            t0:32 = mem32[st + SettingsState.edit_field]
            if t0:32 >=u 10 then
                a0 = st
                a1 = mut
                invoke _settings_commit_edit
                mem32[stack + frame.pre_chg] = res:32
            end

            t0:32 = mem32[st + SettingsState.active_tab]
            mem32[stack + frame.tab] = t0:32

            // Special click handling for Tab 1: THEMES (4x3 palette grid + Custom Hex Color inputs)
            if t0:32 == SETTINGS_TAB_THEMES then
                if my:32 >=s SETTINGS_THM_GRID_Y then
                    if my:32 <s SETTINGS_THM_GRID_Y + 4 * SETTINGS_THM_STEP_Y then
                        if mx:32 >=s SETTINGS_GRP_X then
                            if mx:32 <s SETTINGS_GRP_X + SETTINGS_GRP_W then
                                a0:32 = my:32
                                a0:32 -= SETTINGS_THM_GRID_Y
                                a1:32 = SETTINGS_THM_STEP_Y
                                invoke _settings_udiv32
                                a3:32 = res:32                  // grid_row 0..3
                                a0:32 = mx:32
                                a0:32 -= SETTINGS_GRP_X
                                a1:32 = SETTINGS_THM_STEP_X
                                invoke _settings_udiv32         // grid_col 0..2
                                if res:32 <u 3 then
                                    t0:32 = a3:32
                                    a3:32 += t0:32
                                    a3:32 += t0:32
                                    a3:32 += res:32             // theme_id 0..11
                                    if a3:32 <u themes.THEME_COUNT then
                                        a4 = mem64[mut + SettingsMut.prefs]
                                        if a4 ~= 0 then
                                            mem32[a4 + abi.RotomPrefs.theme_id] = a3:32
                                            // Selecting a preset clears custom BG/FG/Cursor overrides!
                                            t1:32 = mem32[a4 + abi.RotomPrefs.flags]
                                            t1:32 &= ~(abi.PREF_CUSTOM_BG | abi.PREF_CUSTOM_FG | abi.PREF_CUSTOM_CUR)
                                            mem32[a4 + abi.RotomPrefs.flags] = t1:32
                                        end
                                        // Sync light/dark UI mode automatically for light themes (10, 11)
                                        t1:32 = mem32[mut + SettingsMut.ui_flags]
                                        t1:32 &= ~abi.UI_THEME_MASK
                                        if a3:32 >=u themes.THEME_ID_ROTOM_LIGHT then
                                            t1:32 |= (abi.THEME_LIGHT << abi.UI_THEME_SHIFT)
                                        end
                                        mem32[mut + SettingsMut.ui_flags] = t1:32
                                        res:32 = SETTINGS_CHG_PAINT | SETTINGS_CHG_SYNC
                                        goto .done
                                    end
                                end
                            end
                        end
                    end
                end
                // Custom Hex Color row (y = SETTINGS_THM_HEX_Y..+28): BG / FG / Cursor
                if my:32 >=s SETTINGS_THM_HEX_Y then
                    if my:32 <s SETTINGS_THM_HEX_Y + 28 then
                        if mx:32 >=s SETTINGS_GRP_X then
                            if mx:32 <s SETTINGS_GRP_X + SETTINGS_GRP_W then
                                a0:32 = mx:32
                                a0:32 -= SETTINGS_GRP_X
                                a1:32 = SETTINGS_THM_STEP_X
                                invoke _settings_udiv32
                                a3:32 = res:32                  // 0=BG, 1=FG, 2=Cur
                                if a3:32 <u 3 then
                                    a0:32 = 0
                                    a4 = mem64[mut + SettingsMut.prefs]
                                    if a4 ~= 0 then
                                        a0:32 = mem32[a4 + abi.RotomPrefs.theme_id]
                                    end
                                    invoke themes.themes_get
                                    if a3:32 == 0 then
                                        a0:32 = mem32[res + themes.ThemeDesc.bg]
                                        a4 = mem64[mut + SettingsMut.prefs]
                                        if a4 ~= 0 then
                                            t1:32 = mem32[a4 + abi.RotomPrefs.flags]
                                            t1:32 &= abi.PREF_CUSTOM_BG
                                            if t1:32 ~= 0 then
                                                a0:32 = mem32[a4 + abi.RotomPrefs.custom_bg]
                                            end
                                        end
                                        t0:32 = EDIT_THEME_BG
                                        mem32[stack + frame.edit_id] = t0:32
                                    elseif a3:32 == 1 then
                                        a0:32 = mem32[res + themes.ThemeDesc.fg]
                                        a4 = mem64[mut + SettingsMut.prefs]
                                        if a4 ~= 0 then
                                            t1:32 = mem32[a4 + abi.RotomPrefs.flags]
                                            t1:32 &= abi.PREF_CUSTOM_FG
                                            if t1:32 ~= 0 then
                                                a0:32 = mem32[a4 + abi.RotomPrefs.custom_fg]
                                            end
                                        end
                                        t0:32 = EDIT_THEME_FG
                                        mem32[stack + frame.edit_id] = t0:32
                                    else
                                        a0:32 = mem32[res + themes.ThemeDesc.cursor]
                                        a4 = mem64[mut + SettingsMut.prefs]
                                        if a4 ~= 0 then
                                            t1:32 = mem32[a4 + abi.RotomPrefs.flags]
                                            t1:32 &= abi.PREF_CUSTOM_CUR
                                            if t1:32 ~= 0 then
                                                a0:32 = mem32[a4 + abi.RotomPrefs.custom_cur]
                                            end
                                        end
                                        t0:32 = EDIT_THEME_CUR
                                        mem32[stack + frame.edit_id] = t0:32
                                    end
                                    addr_stack @a1, frame.tmp_buf
                                    invoke _settings_fmt_hex6
                                    a0 = st
                                    a1:32 = mem32[stack + frame.edit_id]
                                    addr_stack @a2, frame.tmp_buf
                                    invoke _settings_begin_edit
                                    res:32 = SETTINGS_CHG_PAINT
                                    t0:32 = mem32[stack + frame.pre_chg]
                                    res:32 |= t0:32
                                    goto .done
                                end
                            end
                        end
                    end
                end
            end

            // Special click handling for Tab 2: TYPOGRAPHY (Font Family list + Custom TTF input)
            if t0:32 == SETTINGS_TAB_TYPOGRAPHY then
                if my:32 >=s SETTINGS_TYP_LIST_Y then
                    if my:32 <s SETTINGS_TYP_LIST_Y + SETTINGS_TYP_VIS_CNT * SETTINGS_TYP_LIST_RH then
                        if mx:32 >=s SETTINGS_GRP_X then
                            if mx:32 <s SETTINGS_GRP_X + SETTINGS_GRP_W then
                                a0:32 = my:32
                                a0:32 -= SETTINGS_TYP_LIST_Y
                                a1:32 = SETTINGS_TYP_LIST_RH
                                invoke _settings_udiv32
                                a4 = mem64[mut + SettingsMut.fonts]
                                if a4 ~= 0 then
                                    t1:32 = mem32[a4 + abi.FontCatalog.count]
                                    if res:32 <u t1:32 then
                                        mem32[a4 + abi.FontCatalog.selected] = res:32
                                        a4 = mem64[mut + SettingsMut.prefs]
                                        if a4 ~= 0 then
                                            mem32[a4 + abi.RotomPrefs.font_id] = res:32
                                        end
                                        res:32 = SETTINGS_CHG_PAINT | SETTINGS_CHG_SYNC | SETTINGS_CHG_FONT
                                        goto .done
                                    end
                                end
                                res:32 = mem32[stack + frame.pre_chg]
                                goto .done
                            end
                        end
                    end
                end
                // Custom TTF input + [ Load ] button (y = SETTINGS_TYP_CUST_Y..+28)
                if my:32 >=s SETTINGS_TYP_CUST_Y then
                    if my:32 <s SETTINGS_TYP_CUST_Y + 28 then
                        if mx:32 >=s SETTINGS_GRP_X then
                            if mx:32 <s SETTINGS_GRP_X + 398 then
                                a0 = st
                                a1:32 = EDIT_FONT_PATH
                                a2 = 0
                                invoke _settings_begin_edit
                                res:32 = SETTINGS_CHG_PAINT
                                t0:32 = mem32[stack + frame.pre_chg]
                                res:32 |= t0:32
                                goto .done
                            elseif mx:32 <s SETTINGS_GRP_X + SETTINGS_GRP_W then
                                // [ Load ] button
                                a4 = mem64[mut + SettingsMut.fonts]
                                if a4 ~= 0 then
                                    movi @t1, abi.FontCatalog.custom_path
                                    t0:32 = mem8[a4 + t1]
                                    if t0:32 ~= 0 then
                                        t0:32 = -1
                                        mem32[a4 + abi.FontCatalog.selected] = t0:32
                                        res:32 = SETTINGS_CHG_PAINT | SETTINGS_CHG_SYNC | SETTINGS_CHG_FONT
                                        goto .done
                                    end
                                end
                                res:32 = SETTINGS_CHG_PAINT
                                goto .done
                            end
                        end
                    end
                end
            end

            // Special rich interactive click handling for Tab 4: PROFILES
            if t0:32 == SETTINGS_TAB_PROFILES then
                a4 = mem64[mut + SettingsMut.profiles]
                if a4 == 0 then
                    res:32 = 0
                    goto .done
                end
                // 1. Header buttons (y=44..66): "<" (544..564), ">" (566..586), "+ Add" (592..666)
                if my:32 >=s 44 then
                    if my:32 <s 66 then
                        if mx:32 >=s 592 then
                            if mx:32 <=s 666 then
                                a0 = a4
                                addr.near @a1, s_pr_new_nm
                                addr.near @a2, s_pr_new_cm
                                a3 = 0
                                movi @a4, profiles.PROF_COL_CORAL
                                a5:32 = profiles.PROF_KIND_CUSTOM
                                invoke profiles.profiles_add
                                if res:32 >=s 0 then
                                    a4 = mem64[mut + SettingsMut.profiles]
                                    mem32[a4 + profiles.ProfileStore.selected] = res:32
                                    if res:32 >=u SETTINGS_PROF_VIS_CNT then
                                        t0:32 = res:32
                                        t0:32 -= SETTINGS_PROF_VIS_CNT - 1
                                        mem32[a4 + profiles.ProfileStore.scroll_off] = t0:32
                                    end
                                    t0:32 = profiles.PROF_FIELD_NAME
                                    mem32[st + SettingsState.edit_field] = t0:32
                                    res:32 = SETTINGS_CHG_PAINT
                                    goto .done
                                end
                                res:32 = 0
                                goto .done
                            end
                        end
                        if mx:32 >=s 544 then
                            if mx:32 <s 565 then
                                t0:32 = mem32[a4 + profiles.ProfileStore.scroll_off]
                                if t0:32 ~= 0 then
                                    t0:32 -= 1
                                    mem32[a4 + profiles.ProfileStore.scroll_off] = t0:32
                                    res:32 = SETTINGS_CHG_PAINT
                                    goto .done
                                end
                            elseif mx:32 <s 588 then
                                t0:32 = mem32[a4 + profiles.ProfileStore.scroll_off]
                                t1:32 = mem32[a4 + profiles.ProfileStore.count]
                                a5:32 = t0:32
                                a5:32 += SETTINGS_PROF_VIS_CNT
                                if a5:32 <u t1:32 then
                                    t0:32 += 1
                                    mem32[a4 + profiles.ProfileStore.scroll_off] = t0:32
                                    res:32 = SETTINGS_CHG_PAINT
                                    goto .done
                                end
                            end
                        end
                        res:32 = 0
                        goto .done
                    end
                end

                // 2. Profile List rows (y=68..180, 28dp each)
                if my:32 >=s SETTINGS_PROF_LIST_Y then
                    if my:32 <s SETTINGS_PROF_LIST_Y + SETTINGS_PROF_VIS_CNT * SETTINGS_PROF_LIST_RH then
                        a0:32 = my:32
                        a0:32 -= SETTINGS_PROF_LIST_Y
                        a1:32 = SETTINGS_PROF_LIST_RH
                        invoke _settings_udiv32
                        a4 = mem64[mut + SettingsMut.profiles]
                        t0:32 = mem32[a4 + profiles.ProfileStore.scroll_off]
                        res:32 += t0:32
                        t1:32 = mem32[a4 + profiles.ProfileStore.count]
                        if res:32 <u t1:32 then
                            mem32[a4 + profiles.ProfileStore.selected] = res:32
                            t0:32 = 0
                            mem32[st + SettingsState.edit_field] = t0:32
                            res:32 = SETTINGS_CHG_PAINT
                            goto .done
                        end
                        res:32 = 0
                        goto .done
                    end
                end

                // 3. Profile Editor fields (y=196..340, 36dp each)
                if my:32 >=s SETTINGS_PROF_EDIT_Y then
                    if my:32 <s SETTINGS_PROF_EDIT_Y + 4 * SETTINGS_ROW_H then
                        a0:32 = my:32
                        a0:32 -= SETTINGS_PROF_EDIT_Y
                        a1:32 = SETTINGS_ROW_H
                        invoke _settings_udiv32
                        if res:32 <u 3 then
                            res:32 += 1
                            mem32[st + SettingsState.edit_field] = res:32
                            res:32 = SETTINGS_CHG_PAINT
                            goto .done
                        else
                            t0:32 = 0
                            mem32[st + SettingsState.edit_field] = t0:32
                            if mx:32 >=s 308 then
                                a0:32 = mx:32
                                a0:32 -= 308
                                a1:32 = 30
                                invoke _settings_udiv32
                                if res:32 <u 6 then
                                    if res:32 == 0 then
                                        movi @a2, profiles.PROF_COL_BLUE
                                    elseif res:32 == 1 then
                                        movi @a2, profiles.PROF_COL_INDIGO
                                    elseif res:32 == 2 then
                                        movi @a2, profiles.PROF_COL_EMERALD
                                    elseif res:32 == 3 then
                                        movi @a2, profiles.PROF_COL_AMBER
                                    elseif res:32 == 4 then
                                        movi @a2, profiles.PROF_COL_CORAL
                                    else
                                        movi @a2, profiles.PROF_COL_GRAPHITE
                                    end
                                    a0 = mem64[mut + SettingsMut.profiles]
                                    a1:32 = mem32[a0 + profiles.ProfileStore.selected]
                                    invoke profiles.profiles_set_badge
                                    res:32 = SETTINGS_CHG_PAINT
                                    goto .done
                                end
                            end
                            res:32 = SETTINGS_CHG_PAINT
                            goto .done
                        end
                    end
                end

                // 4. Bottom Action Bar (y=350..378): Launch Tab | Set Default | Delete
                if my:32 >=s SETTINGS_PROF_ACT_Y then
                    if my:32 <=s SETTINGS_PROF_ACT_Y + 28 then
                        t0:32 = 0
                        mem32[st + SettingsState.edit_field] = t0:32
                        if mx:32 >=s 194 then
                            if mx:32 <=s 312 then
                                t0:32 = mem32[a4 + profiles.ProfileStore.selected]
                                mem32[mut + SettingsMut.launch_idx] = t0:32
                                t0:32 = 0
                                mem32[st + SettingsState.open] = t0:32
                                mem32[st + SettingsState.dragging_alpha] = t0:32
                                mem32[st + SettingsState.hover_tab] = t0:32
                                res:32 = SETTINGS_CHG_PAINT | SETTINGS_CHG_CLOSE | SETTINGS_CHG_LAUNCH
                                goto .done
                            end
                        end
                        if mx:32 >=s 320 then
                            if mx:32 <=s 434 then
                                a0 = a4
                                a1:32 = mem32[a4 + profiles.ProfileStore.selected]
                                invoke profiles.profiles_set_default
                                res:32 = SETTINGS_CHG_PAINT
                                goto .done
                            end
                        end
                        if mx:32 >=s 578 then
                            if mx:32 <=s 666 then
                                a0 = a4
                                a1:32 = mem32[a4 + profiles.ProfileStore.selected]
                                invoke profiles.profiles_delete
                                if res:32 ~= 0 then
                                    res:32 = SETTINGS_CHG_PAINT
                                    goto .done
                                end
                            end
                        end
                    end
                end

                t0:32 = 0
                mem32[st + SettingsState.edit_field] = t0:32
                res:32 = SETTINGS_CHG_PAINT
                goto .done
            end

            a0:32 = t0:32
            a1:32 = my:32
            invoke _settings_hit_row_logical
            t0:32 = res:32
            if t0:32 <s 0 then
                res:32 = 0
                goto .done
            end

            mem32[st + SettingsState.sel_row] = t0:32
            if mx:32 <s SETTINGS_CTRL_X then
                res:32 = SETTINGS_CHG_PAINT
                goto .done
            end
            mx:32 -= SETTINGS_CTRL_X

            t1:32 = mem32[stack + frame.tab]
            if t1:32 == SETTINGS_TAB_APPEARANCE then
                // Row 2 (Opacity): slider track [0..233] OR clickable % input box [234..288]
                if t0:32 == 2 then
                    if mx:32 >=s 234 then
                        a0:32 = mem32[mut + SettingsMut.bg_alpha]
                        t1:32 = 100
                        a0:32 *= t1:32
                        a0:32 += 127
                        a1:32 = 255
                        invoke _settings_udiv32
                        a0:32 = res:32
                        a1 = 0
                        addr_stack @a2, frame.tmp_buf
                        invoke _settings_fmt_u32_suf
                        a0 = st
                        a1:32 = EDIT_OPACITY
                        addr_stack @a2, frame.tmp_buf
                        invoke _settings_begin_edit
                        res:32 = SETTINGS_CHG_PAINT
                        goto .done
                    end
                    t1:32 = 1
                    mem32[st + SettingsState.dragging_alpha] = t1:32
                    t0:32 = mx:32
                    t0:32 -= 8
                    if t0:32 <s 0 then
                        t0:32 = 0
                    end
                    if t0:32 >s 216 then
                        t0:32 = 216
                    end
                    t1:32 = 191
                    t0:32 *= t1:32
                    a0:32 = t0:32
                    a1:32 = 216
                    invoke _settings_udiv32
                    t0:32 = res:32
                    t0:32 += abi.MIN_BG_ALPHA
                    mem32[mut + SettingsMut.bg_alpha] = t0:32
                    res:32 = SETTINGS_CHG_PAINT
                    goto .done
                end

                // Row 1 (Accent): custom #RRGGBB hex input [0..112] OR 5 preset swatches [128..288)
                if t0:32 == 1 then
                    if mx:32 <s 116 then
                        a0:32 = mem32[mut + SettingsMut.ui_style]
                        a1:32 = mem32[mut + SettingsMut.ui_flags]
                        invoke paint._paint_resolve_accent_rgb
                        a4 = mem64[mut + SettingsMut.prefs]
                        if a4 ~= 0 then
                            t1:32 = mem32[a4 + abi.RotomPrefs.flags]
                            t1:32 &= abi.PREF_CUSTOM_ACC
                            if t1:32 ~= 0 then
                                res:32 = mem32[a4 + abi.RotomPrefs.custom_acc]
                            end
                        end
                        a0:32 = res:32
                        addr_stack @a1, frame.tmp_buf
                        invoke _settings_fmt_hex6
                        a0 = st
                        a1:32 = EDIT_ACCENT_HEX
                        addr_stack @a2, frame.tmp_buf
                        invoke _settings_begin_edit
                        res:32 = SETTINGS_CHG_PAINT
                        goto .done
                    end
                    if mx:32 <s 128 then
                        res:32 = mem32[stack + frame.pre_chg]
                        goto .done
                    end
                    a0:32 = mx:32
                    a0:32 -= 128
                    a1:32 = 32
                    invoke _settings_udiv32
                    a2:32 = res:32
                    a0:32 = SETTINGS_TAB_APPEARANCE
                    a1:32 = 1
                    a3 = mut
                    invoke _settings_apply_tab_row_col
                    goto .done
                end

                if t0:32 == 6 then
                    // Sculpted Edges toggle switch
                    a0:32 = SETTINGS_TAB_APPEARANCE
                    a1:32 = 6
                    a2:32 = 0
                    a3 = mut
                    invoke _settings_apply_tab_row_col
                    goto .done
                end

                a3:32 = t0:32
                if t0:32 == 4 then
                    a1:32 = 144
                elseif t0:32 == 5 then
                    a1:32 = 96
                else
                    a1:32 = 72
                end
                a0:32 = mx:32
                invoke _settings_udiv32
                a2:32 = res:32
                a0:32 = SETTINGS_TAB_APPEARANCE
                a1:32 = a3:32
                a3 = mut
                invoke _settings_apply_tab_row_col
                goto .done
            elseif t1:32 == SETTINGS_TAB_THEMES then
                // Rows 0..1: Toggle switches (Tint Chrome, Improve Contrast)
                a0:32 = SETTINGS_TAB_THEMES
                a1:32 = t0:32
                a2:32 = 0
                a3 = mut
                invoke _settings_apply_tab_row_col
                goto .done
            elseif t1:32 == SETTINGS_TAB_TYPOGRAPHY then
                if t0:32 == 2 then
                    // Text Scale (Normal / Large)
                    a0:32 = mx:32
                    a1:32 = 144
                    invoke _settings_udiv32
                    a2:32 = res:32
                    a0:32 = SETTINGS_TAB_TYPOGRAPHY
                    a1:32 = 2
                    a3 = mut
                    invoke _settings_apply_tab_row_col
                    goto .done
                end
                // Rows 0 (Font Size) & 1 (Line Height): Spinbox [138..288] -> [-]:138..164, edit:164..262, [+]:262..288
                if mx:32 <s 138 then
                    res:32 = mem32[stack + frame.pre_chg]
                    goto .done
                end
                if mx:32 <s 164 then
                    a0:32 = SETTINGS_TAB_TYPOGRAPHY
                    a1:32 = t0:32
                    a2:32 = 0                   // dec
                    a3 = mut
                    invoke _settings_apply_tab_row_col
                    goto .done
                elseif mx:32 >=s 262 then
                    a0:32 = SETTINGS_TAB_TYPOGRAPHY
                    a1:32 = t0:32
                    a2:32 = 1                   // inc
                    a3 = mut
                    invoke _settings_apply_tab_row_col
                    goto .done
                else
                    // Click inside numeric field -> begin direct typing!
                    a0:32 = 12
                    a4 = mem64[mut + SettingsMut.prefs]
                    if t0:32 == 0 then
                        t1:32 = EDIT_FONT_PT
                        mem32[stack + frame.edit_id] = t1:32
                        if a4 ~= 0 then
                            a0:32 = mem32[a4 + abi.RotomPrefs.font_pt]
                        end
                    else
                        t1:32 = EDIT_LINE_HEIGHT
                        mem32[stack + frame.edit_id] = t1:32
                        a0:32 = 120
                        if a4 ~= 0 then
                            a0:32 = mem32[a4 + abi.RotomPrefs.line_height]
                        end
                    end
                    a1 = 0
                    addr_stack @a2, frame.tmp_buf
                    invoke _settings_fmt_u32_suf
                    a0 = st
                    a1:32 = mem32[stack + frame.edit_id]
                    addr_stack @a2, frame.tmp_buf
                    invoke _settings_begin_edit
                    res:32 = SETTINGS_CHG_PAINT
                    goto .done
                end
            elseif t1:32 == SETTINGS_TAB_LAYOUT then
                if t0:32 == 5 then
                    // Row 5: Dual Padding X / Y spinboxes (X: [16..138], Y: [166..288])
                    if mx:32 >=s 16 then
                        if mx:32 <s 138 then
                            if mx:32 <s 42 then
                                a2:32 = 0       // X-
                            elseif mx:32 >=s 112 then
                                a2:32 = 1       // X+
                            else
                                a0:32 = 12
                                a4 = mem64[mut + SettingsMut.prefs]
                                if a4 ~= 0 then
                                    a0:32 = mem32[a4 + abi.RotomPrefs.pad_x]
                                end
                                a1 = 0
                                addr_stack @a2, frame.tmp_buf
                                invoke _settings_fmt_u32_suf
                                a0 = st
                                a1:32 = EDIT_PAD_X
                                addr_stack @a2, frame.tmp_buf
                                invoke _settings_begin_edit
                                res:32 = SETTINGS_CHG_PAINT
                                goto .done
                            end
                            a0:32 = SETTINGS_TAB_LAYOUT
                            a1:32 = 5
                            a3 = mut
                            invoke _settings_apply_tab_row_col
                            goto .done
                        end
                    end
                    if mx:32 >=s 166 then
                        if mx:32 <s 192 then
                            a2:32 = 2           // Y-
                        elseif mx:32 >=s 262 then
                            a2:32 = 3           // Y+
                        else
                            a0:32 = 8
                            a4 = mem64[mut + SettingsMut.prefs]
                            if a4 ~= 0 then
                                a0:32 = mem32[a4 + abi.RotomPrefs.pad_y]
                            end
                            a1 = 0
                            addr_stack @a2, frame.tmp_buf
                            invoke _settings_fmt_u32_suf
                            a0 = st
                            a1:32 = EDIT_PAD_Y
                            addr_stack @a2, frame.tmp_buf
                            invoke _settings_begin_edit
                            res:32 = SETTINGS_CHG_PAINT
                            goto .done
                        end
                        a0:32 = SETTINGS_TAB_LAYOUT
                        a1:32 = 5
                        a3 = mut
                        invoke _settings_apply_tab_row_col
                        goto .done
                    end
                    res:32 = mem32[stack + frame.pre_chg]
                    goto .done
                end
                if t0:32 == 7 then
                    // Row 7: Inactive Dim spinbox [138..288]
                    if mx:32 <s 138 then
                        res:32 = mem32[stack + frame.pre_chg]
                        goto .done
                    end
                    if mx:32 <s 164 then
                        a2:32 = 0               // dec
                    elseif mx:32 >=s 262 then
                        a2:32 = 1               // inc
                    else
                        a0:32 = 15
                        a4 = mem64[mut + SettingsMut.prefs]
                        if a4 ~= 0 then
                            a0:32 = mem32[a4 + abi.RotomPrefs.inactive_dim]
                        end
                        a1 = 0
                        addr_stack @a2, frame.tmp_buf
                        invoke _settings_fmt_u32_suf
                        a0 = st
                        a1:32 = EDIT_INACTIVE_DIM
                        addr_stack @a2, frame.tmp_buf
                        invoke _settings_begin_edit
                        res:32 = SETTINGS_CHG_PAINT
                        goto .done
                    end
                    a0:32 = SETTINGS_TAB_LAYOUT
                    a1:32 = 7
                    a3 = mut
                    invoke _settings_apply_tab_row_col
                    goto .done
                end
                a3:32 = t0:32
                if t0:32 == 0 then
                    a1:32 = 72
                elseif t0:32 == 2 then
                    a1:32 = 72
                elseif t0:32 == 6 then
                    a1:32 = 72
                else
                    a1:32 = 96
                end
                a0:32 = mx:32
                invoke _settings_udiv32
                a2:32 = res:32
                a0:32 = SETTINGS_TAB_LAYOUT
                a1:32 = a3:32
                a3 = mut
                invoke _settings_apply_tab_row_col
                goto .done
            elseif t1:32 == SETTINGS_TAB_TERMINAL then
                if t0:32 == 0 then
                    // Row 0: Cursor Style (Block / Underline / Beam)
                    a0:32 = mx:32
                    a1:32 = 96
                    invoke _settings_udiv32
                    a2:32 = res:32
                    a0:32 = SETTINGS_TAB_TERMINAL
                    a1:32 = 0
                    a3 = mut
                    invoke _settings_apply_tab_row_col
                    goto .done
                elseif t0:32 == 1 then
                    // Row 1: Cursor Blink ms spinbox [138..288]
                    if mx:32 <s 138 then
                        res:32 = mem32[stack + frame.pre_chg]
                        goto .done
                    end
                    if mx:32 <s 164 then
                        a2:32 = 0
                    elseif mx:32 >=s 262 then
                        a2:32 = 1
                    else
                        a0:32 = 530
                        a4 = mem64[mut + SettingsMut.prefs]
                        if a4 ~= 0 then
                            a0:32 = mem32[a4 + abi.RotomPrefs.blink_ms]
                        end
                        a1 = 0
                        addr_stack @a2, frame.tmp_buf
                        invoke _settings_fmt_u32_suf
                        a0 = st
                        a1:32 = EDIT_BLINK_MS
                        addr_stack @a2, frame.tmp_buf
                        invoke _settings_begin_edit
                        res:32 = SETTINGS_CHG_PAINT
                        goto .done
                    end
                    a0:32 = SETTINGS_TAB_TERMINAL
                    a1:32 = 1
                    a3 = mut
                    invoke _settings_apply_tab_row_col
                    goto .done
                elseif t0:32 == 5 then
                    // Row 5: Scroll Speed spinbox [138..288]
                    if mx:32 <s 138 then
                        res:32 = mem32[stack + frame.pre_chg]
                        goto .done
                    end
                    if mx:32 <s 164 then
                        a2:32 = 0
                    elseif mx:32 >=s 262 then
                        a2:32 = 1
                    else
                        a0:32 = 3
                        a4 = mem64[mut + SettingsMut.prefs]
                        if a4 ~= 0 then
                            a0:32 = mem32[a4 + abi.RotomPrefs.scroll_lines]
                        end
                        a1 = 0
                        addr_stack @a2, frame.tmp_buf
                        invoke _settings_fmt_u32_suf
                        a0 = st
                        a1:32 = EDIT_SCROLL_LINES
                        addr_stack @a2, frame.tmp_buf
                        invoke _settings_begin_edit
                        res:32 = SETTINGS_CHG_PAINT
                        goto .done
                    end
                    a0:32 = SETTINGS_TAB_TERMINAL
                    a1:32 = 5
                    a3 = mut
                    invoke _settings_apply_tab_row_col
                    goto .done
                else
                    // Rows 2, 3, 4: Toggle switches
                    a0:32 = SETTINGS_TAB_TERMINAL
                    a1:32 = t0:32
                    a2:32 = 0
                    a3 = mut
                    invoke _settings_apply_tab_row_col
                    goto .done
                end
            end
            res:32 = 0
            goto .done

        .close_panel:
            t0:32 = 0
            mem32[st + SettingsState.open] = t0:32
            mem32[st + SettingsState.dragging_alpha] = t0:32
            mem32[st + SettingsState.hover_tab] = t0:32
            mem32[st + SettingsState.edit_field] = t0:32
            res:32 = SETTINGS_CHG_PAINT | SETTINGS_CHG_CLOSE

        .done:
        end
        ret
    end

// 5. settings_handle_motion(arg0=SettingsState*, arg1=mx, arg2=my,
//                           arg3=win_w_h_packed, arg4=SettingsMut*) -> ret0=need_repaint
settings_handle_motion:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4
        let t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0
        let st @ abi.s0, mx @ abi.s1, my @ abi.s2, mut @ abi.s3, dpi @ abi.s4

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, locals(rect: abi.Rect, new_r: i32, new_c: i32, new_htab: u32, tab: u32), align 16
            st = a0
            mx:32 = a1:32
            my:32 = a2:32
            mut = a4

            a0:32 = mem32[mut + SettingsMut.ui_flags]
            invoke ui.ui_dpi_from_flags
            dpi:32 = res:32

            a0:32 = a3:32
            a3 >>= 32
            a1:32 = a3:32
            a2:32 = dpi:32
            addr_stack @a3, frame.rect
            invoke settings_panel_rect

            t0:32 = mem32[st + SettingsState.dragging_alpha]
            if t0:32 ~= 0 then
                t0:32 = mx:32
                t1:32 = mem32[stack + frame.rect + abi.Rect.x]
                t0:32 -= t1:32
                if t0:32 <s 0 then
                    t0:32 = 0
                end
                if dpi:32 >u 96 then
                    a0:32 = t0:32
                    t1:32 = 96
                    a0:32 *= t1:32
                    a1:32 = dpi:32
                    invoke _settings_udiv32
                    t0:32 = res:32
                end
                t0:32 -= SETTINGS_CTRL_X + 8
                if t0:32 <s 0 then
                    t0:32 = 0
                end
                if t0:32 >s 220 then
                    t0:32 = 220
                end
                t1:32 = 191
                t0:32 *= t1:32
                a0:32 = t0:32
                a1:32 = 220
                invoke _settings_udiv32
                t0:32 = res:32
                t0:32 += abi.MIN_BG_ALPHA
                t1:32 = mem32[mut + SettingsMut.bg_alpha]
                if t0:32 ~= t1:32 then
                    mem32[mut + SettingsMut.bg_alpha] = t0:32
                    res:32 = 1
                    goto .done
                end
                res:32 = 0
                goto .done
            end

            t0:32 = -1
            mem32[stack + frame.new_r] = t0:32
            mem32[stack + frame.new_c] = t0:32
            t0:32 = 0
            mem32[stack + frame.new_htab] = t0:32

            t0:32 = mem32[stack + frame.rect + abi.Rect.x]
            if mx:32 <s t0:32 then
                goto .cmp_hov
            end
            t1:32 = mem32[stack + frame.rect + abi.Rect.w]
            t0:32 += t1:32
            if mx:32 >=s t0:32 then
                goto .cmp_hov
            end
            t0:32 = mem32[stack + frame.rect + abi.Rect.y]
            if my:32 <s t0:32 then
                goto .cmp_hov
            end
            t1:32 = mem32[stack + frame.rect + abi.Rect.h]
            t0:32 += t1:32
            if my:32 >=s t0:32 then
                goto .cmp_hov
            end

            t0:32 = mem32[stack + frame.rect + abi.Rect.x]
            mx:32 -= t0:32
            t0:32 = mem32[stack + frame.rect + abi.Rect.y]
            my:32 -= t0:32
            if dpi:32 >u 96 then
                a0:32 = mx:32
                t1:32 = 96
                a0:32 *= t1:32
                a1:32 = dpi:32
                invoke _settings_udiv32
                mx:32 = res:32

                a0:32 = my:32
                t1:32 = 96
                a0:32 *= t1:32
                a1:32 = dpi:32
                invoke _settings_udiv32
                my:32 = res:32
            end

            // Sidebar tab hover
            if mx:32 <s SETTINGS_SIDEBAR_W then
                if my:32 >=s SETTINGS_SB_Y0 then
                    if my:32 <s SETTINGS_SB_Y0 + SETTINGS_TAB_COUNT * SETTINGS_SB_STEP then
                        a0:32 = my:32
                        a0:32 -= SETTINGS_SB_Y0
                        a1:32 = SETTINGS_SB_STEP
                        invoke _settings_udiv32
                        if res:32 <u SETTINGS_TAB_COUNT then
                            res:32 += 1
                            mem32[stack + frame.new_htab] = res:32
                        end
                    end
                end
                goto .cmp_hov
            end

            // Close button hover
            if my:32 <s SETTINGS_HDR_H then
                if mx:32 >=s SETTINGS_PANEL_W - 44 then
                    t0:32 = -2
                    mem32[stack + frame.new_c] = t0:32
                end
                goto .cmp_hov
            end

            t0:32 = mem32[st + SettingsState.active_tab]
            mem32[stack + frame.tab] = t0:32
            a0:32 = t0:32
            a1:32 = my:32
            invoke _settings_hit_row_logical
            t0:32 = res:32
            if t0:32 <s 0 then
                goto .cmp_hov
            end
            if mx:32 <s SETTINGS_CTRL_X then
                goto .cmp_hov
            end
            mem32[stack + frame.new_r] = t0:32
            mx:32 -= SETTINGS_CTRL_X

            t1:32 = mem32[stack + frame.tab]
            if t1:32 == SETTINGS_TAB_APPEARANCE then
                if t0:32 == 2 then
                    goto .cmp_hov
                end
                if t0:32 == 1 then
                    if mx:32 >=s 128 then
                        a0:32 = mx:32
                        a0:32 -= 128
                        a1:32 = 32
                        invoke _settings_udiv32
                        mem32[stack + frame.new_c] = res:32
                    end
                    goto .cmp_hov
                end
                if t0:32 == 4 then
                    a1:32 = 144
                elseif t0:32 == 5 then
                    a1:32 = 96
                else
                    a1:32 = 72
                end
                a0:32 = mx:32
                invoke _settings_udiv32
                mem32[stack + frame.new_c] = res:32
            elseif t1:32 == SETTINGS_TAB_LAYOUT then
                if t0:32 == 0 then
                    a1:32 = 72
                elseif t0:32 == 2 then
                    a1:32 = 72
                else
                    a1:32 = 96
                end
                a0:32 = mx:32
                invoke _settings_udiv32
                mem32[stack + frame.new_c] = res:32
            elseif t1:32 == SETTINGS_TAB_TERMINAL then
                if t0:32 == 0 then
                    a1:32 = 144
                else
                    a1:32 = 96
                end
                a0:32 = mx:32
                invoke _settings_udiv32
                mem32[stack + frame.new_c] = res:32
            end

        .cmp_hov:
            res:32 = 0
            t0:32 = mem32[stack + frame.new_r]
            t1:32 = mem32[st + SettingsState.hover_row]
            if t0:32 ~= t1:32 then
                mem32[st + SettingsState.hover_row] = t0:32
                res:32 = 1
            end
            t0:32 = mem32[stack + frame.new_c]
            t1:32 = mem32[st + SettingsState.hover_col]
            if t0:32 ~= t1:32 then
                mem32[st + SettingsState.hover_col] = t0:32
                res:32 = 1
            end
            t0:32 = mem32[stack + frame.new_htab]
            t1:32 = mem32[st + SettingsState.hover_tab]
            if t0:32 ~= t1:32 then
                mem32[st + SettingsState.hover_tab] = t0:32
                res:32 = 1
            end

        .done:
        end
        ret
    end

// 6. settings_handle_key(arg0=SettingsState*, arg1=evdev_key, arg2=mods,
//                        arg3=SettingsMut*) -> ret0=chg_flags
settings_handle_key:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
        let t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0
        let st @ abi.s0, key @ abi.s1, mut @ abi.s2, mods @ abi.s3

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, locals(kbuf: u8[16]), align 16
            st = a0
            key:32 = a1:32
            mods:32 = a2:32
            mut = a3

            // Inline keyboard typing for numeric, hex color, and custom font path fields (edit_field >= 10)
            t1:32 = mem32[st + SettingsState.edit_field]
            if t1:32 >=u 10 then
                if key:32 == keys.KEY_ESC then
                    t0:32 = 0
                    mem32[st + SettingsState.edit_field] = t0:32
                    res:32 = SETTINGS_CHG_PAINT
                    goto .done
                end
                if key:32 == keys.KEY_ENTER then
                    a0 = st
                    a1 = mut
                    invoke _settings_commit_edit
                    goto .done
                end
                if key:32 == keys.KEY_BACKSPACE then
                    if t1:32 == EDIT_FONT_PATH then
                        a4 = mem64[mut + SettingsMut.fonts]
                        if a4 ~= 0 then
                            movi @t0, abi.FontCatalog.custom_path
                            a4 += t0
                            t0:32 = 0
                            while t0:32 <u 127 do
                                a0:32 = mem8[a4 + t0]
                                if a0:32 == 0 then
                                    goto .fp_bs_go
                                end
                                t0:32 += 1
                            end
                        .fp_bs_go:
                            if t0:32 ~= 0 then
                                t0:32 -= 1
                                a0:32 = 0
                                mem8[a4 + t0] = a0:32
                                res:32 = SETTINGS_CHG_PAINT
                                goto .done
                            end
                        end
                        res:32 = 0
                        goto .done
                    end
                    t0:32 = mem32[st + SettingsState.edit_len]
                    if t0:32 ~= 0 then
                        t0:32 -= 1
                        mem32[st + SettingsState.edit_len] = t0:32
                        a4 = st
                        a4 += SettingsState.edit_buf
                        a0:32 = 0
                        mem8[a4 + t0] = a0:32
                        res:32 = SETTINGS_CHG_PAINT
                        goto .done
                    end
                    res:32 = 0
                    goto .done
                end
                // Decode printable ASCII via keys.keys_encode_pty
                a0:32 = key:32
                a1:32 = mods:32
                a2:32 = 0
                addr_stack @a3, frame.kbuf
                invoke keys.keys_encode_pty
                if res:32 == 1 then
                    addr_stack @t0, frame.kbuf
                    a3:32 = mem8[t0]
                    t1:32 = mem32[st + SettingsState.edit_field]
                    if t1:32 == EDIT_FONT_PATH then
                        // Append any printable ASCII (0x20..0x7E) into FontCatalog.custom_path
                        if a3:32 >=u 32 then
                            if a3:32 <=u 126 then
                                a4 = mem64[mut + SettingsMut.fonts]
                                if a4 ~= 0 then
                                    movi @t0, abi.FontCatalog.custom_path
                                    a4 += t0
                                    t0:32 = 0
                                    while t0:32 <u 126 do
                                        a0:32 = mem8[a4 + t0]
                                        if a0:32 == 0 then
                                            mem8[a4 + t0] = a3:32
                                            t0:32 += 1
                                            a0:32 = 0
                                            mem8[a4 + t0] = a0:32
                                            res:32 = SETTINGS_CHG_PAINT
                                            goto .done
                                        end
                                        t0:32 += 1
                                    end
                                end
                            end
                        end
                        res:32 = 0
                        goto .done
                    elseif t1:32 >=u EDIT_ACCENT_HEX then
                        if t1:32 <=u EDIT_THEME_CUR then
                            // Hex color input: accept '#' and hex digits 0-9, a-f (uppercased), A-F (max 7 chars)
                            if a3:32 >=u 'a' then
                                if a3:32 <=u 'f' then
                                    a3:32 -= 32
                                end
                            end
                            t0:32 = 0
                            if a3:32 == '#' then
                                t0:32 = 1
                            elseif a3:32 >=u '0' then
                                if a3:32 <=u '9' then
                                    t0:32 = 1
                                elseif a3:32 >=u 'A' then
                                    if a3:32 <=u 'F' then
                                        t0:32 = 1
                                    end
                                end
                            end
                            if t0:32 ~= 0 then
                                t0:32 = mem32[st + SettingsState.edit_len]
                                if t0:32 <u 7 then
                                    a4 = st
                                    a4 += SettingsState.edit_buf
                                    mem8[a4 + t0] = a3:32
                                    t0:32 += 1
                                    mem32[st + SettingsState.edit_len] = t0:32
                                    a0:32 = 0
                                    mem8[a4 + t0] = a0:32
                                    res:32 = SETTINGS_CHG_PAINT
                                    goto .done
                                end
                            end
                            res:32 = 0
                            goto .done
                        end
                    end
                    // Numeric decimal input: accept '0'..'9' (max 4 digits)
                    if a3:32 >=u '0' then
                        if a3:32 <=u '9' then
                            t0:32 = mem32[st + SettingsState.edit_len]
                            if t0:32 <u 4 then
                                a4 = st
                                a4 += SettingsState.edit_buf
                                mem8[a4 + t0] = a3:32
                                t0:32 += 1
                                mem32[st + SettingsState.edit_len] = t0:32
                                a0:32 = 0
                                mem8[a4 + t0] = a0:32
                                res:32 = SETTINGS_CHG_PAINT
                                goto .done
                            end
                        end
                    end
                end
                res:32 = 0
                goto .done
            end

            // Inline text editing in Profiles tab (Name / Command / Start Dir)
            t0:32 = mem32[st + SettingsState.active_tab]
            if t0:32 == SETTINGS_TAB_PROFILES then
                t1:32 = mem32[st + SettingsState.edit_field]
                if t1:32 ~= 0 then
                    if key:32 == keys.KEY_ESC then
                        t0:32 = 0
                        mem32[st + SettingsState.edit_field] = t0:32
                        res:32 = SETTINGS_CHG_PAINT
                        goto .done
                    end
                    if key:32 == keys.KEY_ENTER then
                        t1:32 += 1
                        if t1:32 >u 3 then
                            t1:32 = 0
                        end
                        mem32[st + SettingsState.edit_field] = t1:32
                        res:32 = SETTINGS_CHG_PAINT
                        goto .done
                    end
                    if key:32 == keys.KEY_TAB then
                        t1:32 += 1
                        if t1:32 >u 3 then
                            t1:32 = 1
                        end
                        mem32[st + SettingsState.edit_field] = t1:32
                        res:32 = SETTINGS_CHG_PAINT
                        goto .done
                    end
                    if key:32 == keys.KEY_BACKSPACE then
                        a0 = mem64[mut + SettingsMut.profiles]
                        if a0 ~= 0 then
                            a1:32 = mem32[a0 + profiles.ProfileStore.selected]
                            a2:32 = t1:32
                            invoke profiles.profiles_field_backspace
                            if res:32 ~= 0 then
                                res:32 = SETTINGS_CHG_PAINT
                                goto .done
                            end
                        end
                        res:32 = 0
                        goto .done
                    end
                    // Decode printable ASCII via keys_encode_pty
                    a0:32 = key:32
                    a1:32 = mods:32
                    a2:32 = 0
                    addr_stack @a3, frame.kbuf
                    invoke keys.keys_encode_pty
                    if res:32 == 1 then
                        addr_stack @t0, frame.kbuf
                        a3:32 = mem8[t0]
                        a0 = mem64[mut + SettingsMut.profiles]
                        if a0 ~= 0 then
                            a1:32 = mem32[a0 + profiles.ProfileStore.selected]
                            a2:32 = mem32[st + SettingsState.edit_field]
                            invoke profiles.profiles_field_append
                            if res:32 ~= 0 then
                                res:32 = SETTINGS_CHG_PAINT
                                goto .done
                            end
                        end
                    end
                    res:32 = 0
                    goto .done
                end
            end

            if key:32 == keys.KEY_ESC then
                goto .close
            end
            if key:32 == keys.KEY_COMMA then
                t0:32 = mods:32
                t0:32 &= abi.MOD_CTRL
                if t0:32 ~= 0 then
                    goto .close
                end
            end

            // Direct sidebar tab jump via 1..5
            if key:32 >=u keys.KEY_1 then
                if key:32 <u keys.KEY_1 + SETTINGS_TAB_COUNT then
                    t0:32 = key:32
                    t0:32 -= keys.KEY_1
                    mem32[st + SettingsState.active_tab] = t0:32
                    t0:32 = 0
                    mem32[st + SettingsState.sel_row] = t0:32
                    mem32[st + SettingsState.dragging_alpha] = t0:32
                    mem32[st + SettingsState.edit_field] = t0:32
                    res:32 = SETTINGS_CHG_PAINT
                    goto .done
                end
            end

            // Tab cycles sidebar categories (Shift+Tab goes backwards)
            if key:32 == keys.KEY_TAB then
                t0:32 = mem32[st + SettingsState.active_tab]
                t1:32 = mods:32
                t1:32 &= abi.MOD_SHIFT
                if t1:32 ~= 0 then
                    if t0:32 == 0 then
                        t0:32 = SETTINGS_TAB_COUNT - 1
                    else
                        t0:32 -= 1
                    end
                else
                    t0:32 += 1
                    if t0:32 >=u SETTINGS_TAB_COUNT then
                        t0:32 = 0
                    end
                end
                mem32[st + SettingsState.active_tab] = t0:32
                t0:32 = 0
                mem32[st + SettingsState.sel_row] = t0:32
                mem32[st + SettingsState.dragging_alpha] = t0:32
                mem32[st + SettingsState.edit_field] = t0:32
                res:32 = SETTINGS_CHG_PAINT
                goto .done
            end

            // Up/Down/Enter navigation in Profiles tab (when not editing a text field)
            a0:32 = mem32[st + SettingsState.active_tab]
            if a0:32 == SETTINGS_TAB_PROFILES then
                a4 = mem64[mut + SettingsMut.profiles]
                if a4 == 0 then
                    res:32 = 0
                    goto .done
                end
                t1:32 = mem32[a4 + profiles.ProfileStore.count]
                if t1:32 == 0 then
                    res:32 = 0
                    goto .done
                end
                if key:32 == keys.KEY_UP then
                    t0:32 = mem32[a4 + profiles.ProfileStore.selected]
                    if t0:32 == 0 then
                        t0:32 = t1:32
                        t0:32 -= 1
                    else
                        t0:32 -= 1
                    end
                    mem32[a4 + profiles.ProfileStore.selected] = t0:32
                    res:32 = SETTINGS_CHG_PAINT
                    goto .done
                elseif key:32 == keys.KEY_DOWN then
                    t0:32 = mem32[a4 + profiles.ProfileStore.selected]
                    t0:32 += 1
                    if t0:32 >=u t1:32 then
                        t0:32 = 0
                    end
                    mem32[a4 + profiles.ProfileStore.selected] = t0:32
                    res:32 = SETTINGS_CHG_PAINT
                    goto .done
                elseif key:32 == keys.KEY_ENTER then
                    t0:32 = mem32[a4 + profiles.ProfileStore.selected]
                    mem32[mut + SettingsMut.launch_idx] = t0:32
                    t0:32 = 0
                    mem32[st + SettingsState.open] = t0:32
                    mem32[st + SettingsState.edit_field] = t0:32
                    res:32 = SETTINGS_CHG_PAINT | SETTINGS_CHG_CLOSE | SETTINGS_CHG_LAUNCH
                    goto .done
                end
                res:32 = 0
                goto .done
            end

            // Active tab keyboard navigation for Themes (cycle 12 themes with Left/Right/Up/Down)
            a0:32 = mem32[st + SettingsState.active_tab]
            if a0:32 == SETTINGS_TAB_THEMES then
                a4 = mem64[mut + SettingsMut.prefs]
                if a4 == 0 then
                    res:32 = 0
                    goto .done
                end
                t0:32 = mem32[a4 + abi.RotomPrefs.theme_id]
                if key:32 == keys.KEY_LEFT then
                    if t0:32 == 0 then
                        t0:32 = themes.THEME_COUNT - 1
                    else
                        t0:32 -= 1
                    end
                elseif key:32 == keys.KEY_RIGHT then
                    t0:32 += 1
                    if t0:32 >=u themes.THEME_COUNT then
                        t0:32 = 0
                    end
                elseif key:32 == keys.KEY_UP then
                    if t0:32 >=u 3 then
                        t0:32 -= 3
                    else
                        t0:32 += 9
                    end
                elseif key:32 == keys.KEY_DOWN then
                    t0:32 += 3
                    if t0:32 >=u themes.THEME_COUNT then
                        t0:32 -= themes.THEME_COUNT
                    end
                else
                    res:32 = 0
                    goto .done
                end
                mem32[a4 + abi.RotomPrefs.theme_id] = t0:32
                t1:32 = mem32[mut + SettingsMut.ui_flags]
                t1:32 &= ~abi.UI_THEME_MASK
                if t0:32 >=u themes.THEME_ID_ROTOM_LIGHT then
                    t1:32 |= (abi.THEME_LIGHT << abi.UI_THEME_SHIFT)
                end
                mem32[mut + SettingsMut.ui_flags] = t1:32
                res:32 = SETTINGS_CHG_PAINT | SETTINGS_CHG_SYNC
                goto .done
            end

            // Active tab row count
            a0:32 = mem32[st + SettingsState.active_tab]
            if a0:32 == SETTINGS_TAB_APPEARANCE then
                t1:32 = SETTINGS_APP_ROWS
            elseif a0:32 == SETTINGS_TAB_TYPOGRAPHY then
                t1:32 = SETTINGS_TYP_ROWS
            elseif a0:32 == SETTINGS_TAB_LAYOUT then
                t1:32 = SETTINGS_LAY_ROWS
            elseif a0:32 == SETTINGS_TAB_TERMINAL then
                t1:32 = SETTINGS_TERM_ROWS
            else
                res:32 = 0
                goto .done
            end

            if key:32 == keys.KEY_UP then
                t0:32 = mem32[st + SettingsState.sel_row]
                if t0:32 == 0 then
                    t0:32 = t1:32
                    t0:32 -= 1
                else
                    t0:32 -= 1
                end
                mem32[st + SettingsState.sel_row] = t0:32
                res:32 = SETTINGS_CHG_PAINT
                goto .done
            end
            if key:32 == keys.KEY_DOWN then
                t0:32 = mem32[st + SettingsState.sel_row]
                t0:32 += 1
                if t0:32 >=u t1:32 then
                    t0:32 = 0
                end
                mem32[st + SettingsState.sel_row] = t0:32
                res:32 = SETTINGS_CHG_PAINT
                goto .done
            end

            t1:32 = 0
            if key:32 == keys.KEY_LEFT then
                t1:32 = -1
            elseif key:32 == keys.KEY_RIGHT then
                t1:32 = 1
            elseif key:32 == keys.KEY_ENTER then
                t1:32 = 1
            elseif key:32 == 57 then
                t1:32 = 1
            end
            if t1:32 == 0 then
                res:32 = 0
                goto .done
            end

            a1:32 = mem32[st + SettingsState.sel_row]
            if a0:32 == SETTINGS_TAB_APPEARANCE then
                if a1:32 == 2 then
                    // Opacity slider step
                    a2:32 = 1
                    if t1:32 <s 0 then
                        a2:32 = 0
                    end
                    a3 = mut
                    invoke _settings_apply_tab_row_col
                    goto .done
                end
                if a1:32 == 0 then
                    a2:32 = mem32[mut + SettingsMut.ui_flags]
                    a2:32 &= abi.UI_THEME_MASK
                    a2:32 >>= abi.UI_THEME_SHIFT
                    t0:32 = 4
                elseif a1:32 == 1 then
                    a2:32 = mem32[mut + SettingsMut.ui_flags]
                    a2:32 &= abi.UI_ACCENT_MASK
                    a2:32 >>= abi.UI_ACCENT_SHIFT
                    t0:32 = abi.ACCENT_COUNT
                elseif a1:32 == 3 then
                    t0:32 = mem32[mut + SettingsMut.ui_style]
                    a2:32 = 0
                    if t0:32 == abi.STYLE_MAVERICKS then
                        a2:32 = 1
                    elseif t0:32 == abi.STYLE_CLASSIC then
                        a2:32 = 2
                    elseif t0:32 == abi.STYLE_MINIMAL then
                        a2:32 = 3
                    end
                    t0:32 = 4
                elseif a1:32 == 4 then
                    a2:32 = mem32[mut + SettingsMut.ui_flags]
                    a2:32 &= abi.UI_FLAG_WIN_METRO
                    if a2:32 ~= 0 then
                        a2:32 = 0
                    else
                        a2:32 = 1
                    end
                    t0:32 = 2
                elseif a1:32 == 5 then
                    a2:32 = mem32[mut + SettingsMut.ui_flags]
                    a2:32 &= abi.UI_CORNER_MASK
                    a2:32 >>= abi.UI_CORNER_SHIFT
                    if a2:32 == 0 then
                        a2:32 = 2
                    end
                    a2:32 -= 1
                    t0:32 = 3
                else
                    // Row 6: Sculpted Edges toggle switch
                    a2:32 = 0
                    a3 = mut
                    invoke _settings_apply_tab_row_col
                    goto .done
                end
            elseif a0:32 == SETTINGS_TAB_TYPOGRAPHY then
                if a1:32 <u 2 then
                    // Rows 0 (Font Size) & 1 (Line Height): spinbox step 0=dec, 1=inc
                    a2:32 = 1
                    if t1:32 <s 0 then
                        a2:32 = 0
                    end
                    a3 = mut
                    invoke _settings_apply_tab_row_col
                    goto .done
                else
                    a2:32 = mem32[mut + SettingsMut.scale]
                    if a2:32 >=u 2 then
                        a2:32 = 1
                    else
                        a2:32 = 0
                    end
                    t0:32 = 2
                end
            elseif a0:32 == SETTINGS_TAB_LAYOUT then
                if a1:32 == 5 then
                    // Row 5: Padding X stepper via Left/Right
                    a2:32 = 1
                    if t1:32 <s 0 then
                        a2:32 = 0
                    end
                    a3 = mut
                    invoke _settings_apply_tab_row_col
                    goto .done
                elseif a1:32 == 7 then
                    // Row 7: Inactive Dim stepper via Left/Right
                    a2:32 = 1
                    if t1:32 <s 0 then
                        a2:32 = 0
                    end
                    a3 = mut
                    invoke _settings_apply_tab_row_col
                    goto .done
                elseif a1:32 == 0 then
                    t0:32 = mem32[mut + SettingsMut.ui_flags]
                    t0:32 &= abi.UI_TAB_SHAPE_MASK
                    t0:32 >>= abi.UI_TAB_SHAPE_SHIFT
                    a2:32 = 0
                    if t0:32 == abi.TAB_SHAPE_CHROME then
                        a2:32 = 1
                    elseif t0:32 == abi.TAB_SHAPE_ROUNDED then
                        a2:32 = 2
                    elseif t0:32 == abi.TAB_SHAPE_FLAT then
                        a2:32 = 3
                    end
                    t0:32 = 4
                elseif a1:32 == 1 then
                    a2:32 = mem32[mut + SettingsMut.ui_flags]
                    a2:32 &= abi.UI_TAB_VIS_MASK
                    a2:32 >>= abi.UI_TAB_VIS_SHIFT
                    if a2:32 ~= 0 then
                        a2:32 -= 1
                    end
                    t0:32 = 3
                elseif a1:32 == 2 then
                    a2:32 = mem32[mut + SettingsMut.ui_flags]
                    a2:32 &= abi.UI_TAB_TITLE_MASK
                    a2:32 >>= abi.UI_TAB_TITLE_SHIFT
                    t0:32 = 4
                elseif a1:32 == 3 then
                    a2:32 = mem32[mut + SettingsMut.ui_flags]
                    a2:32 &= abi.UI_PANE_HDR_MASK
                    a2:32 >>= abi.UI_PANE_HDR_SHIFT
                    if a2:32 ~= 0 then
                        a2:32 -= 1
                    end
                    t0:32 = 3
                elseif a1:32 == 4 then
                    a2:32 = mem32[mut + SettingsMut.ui_flags]
                    a2:32 &= abi.UI_PANE_STYLE_MASK
                    a2:32 >>= abi.UI_PANE_STYLE_SHIFT
                    if a2:32 ~= 0 then
                        a2:32 -= 1
                    end
                    t0:32 = 3
                else
                    // Row 6: Active Border
                    a2:32 = 0
                    a4 = mem64[mut + SettingsMut.prefs]
                    if a4 ~= 0 then
                        a2:32 = mem32[a4 + abi.RotomPrefs.active_border]
                    end
                    t0:32 = 4
                end
            else
                // Terminal tab: row 0 = cursor style, row 1 & 5 = spinboxes, rows 2..4 = toggles
                if a1:32 == 0 then
                    a2:32 = mem32[mut + SettingsMut.ui_flags]
                    a2:32 &= abi.UI_CURSOR_MASK
                    a2:32 >>= abi.UI_CURSOR_SHIFT
                    if a2:32 ~= 0 then
                        a2:32 -= 1
                    end
                    t0:32 = 3
                elseif a1:32 == 1 then
                    a2:32 = 1
                    if t1:32 <s 0 then
                        a2:32 = 0
                    end
                    a3 = mut
                    invoke _settings_apply_tab_row_col
                    goto .done
                elseif a1:32 == 5 then
                    a2:32 = 1
                    if t1:32 <s 0 then
                        a2:32 = 0
                    end
                    a3 = mut
                    invoke _settings_apply_tab_row_col
                    goto .done
                else
                    // Rows 2, 3, 4: Toggle switches
                    a2:32 = 0
                    a3 = mut
                    invoke _settings_apply_tab_row_col
                    goto .done
                end
            end

            a2:32 += t1:32
            if a2:32 <s 0 then
                a2:32 = t0:32
                a2:32 -= 1
            elseif a2:32 >=s t0:32 then
                a2:32 = 0
            end
            a3 = mut
            invoke _settings_apply_tab_row_col
            goto .done

        .close:
            t0:32 = 0
            mem32[st + SettingsState.open] = t0:32
            mem32[st + SettingsState.dragging_alpha] = t0:32
            mem32[st + SettingsState.hover_tab] = t0:32
            res:32 = SETTINGS_CHG_PAINT | SETTINGS_CHG_CLOSE

        .done:
        end
        ret
    end

// ============================================================================
// String Literals
// ============================================================================

align 8
s_sb_title:   byte "Settings"
s_tab_app:    byte "Appearance"
s_tab_thm:    byte "Themes"
s_tab_typ:    byte "Typography"
s_tab_lay:    byte "Tabs & Panes"
s_tab_prf:    byte "Profiles"
s_tab_trm:    byte "Terminal"
s_tab_key:    byte "Shortcuts"

s_sec_theme:  byte "Theme & Color"
s_sec_chrome: byte "Window Chrome"
s_sec_schemes: byte "Color Schemes"
s_sec_custcol: byte "Custom Colors (click to hex)"
s_sec_colbeh: byte "Color Behavior"
s_hx_bg:      byte "BG"
s_hx_fg:      byte "FG"
s_hx_cur:     byte "Cur"
s_lbl_padxy:  byte "Padding X / Y"
s_lbl_x:      byte "X"
s_lbl_y:      byte "Y"
s_suf_pt:     cstr " pt"
s_suf_pct:    cstr "%"
s_suf_dp:     cstr " dp"
s_suf_ms:     cstr " ms"
s_suf_ln:     cstr " lines"
s_ph_font:    cstr "Custom .ttf path..."
s_btn_load:   cstr "Load"
s_sec_fontfam: byte "Font Family"
s_sec_typesz: byte "Size & Spacing"
s_sec_cursor: byte "Cursor"
s_sec_behav:  byte "Interaction & Behavior"
s_sec_tbar:   byte "Tab Bar"
s_sec_panes:  byte "Split Panes"
s_sec_prof:   byte "Shell Profiles"
s_sec_typo:   byte "Typography & Cursor"
s_sec_mux:    byte "Panes & Multiplexer"
s_sec_tabs:   byte "Tabs & Panes"
s_sec_view:   byte "Appearance & View"

s_lbl_style:  byte "Window Style"
s_lbl_tabs:   byte "Tab Shape"
s_lbl_tvis:   byte "Tab Bar"
s_lbl_ttit:   byte "Multi-Pane Name"
s_lbl_phdr:   byte "Pane Header"
s_lbl_psty:   byte "Pane Style"
s_lbl_pad:    byte "Pane Padding"
s_lbl_actb:   byte "Active Border"
s_lbl_dim:    byte "Inactive Dim"
s_lbl_sculpt: byte "Sculpted Edges"
s_lbl_tint:   byte "Tint Chrome"
s_lbl_contrast: byte "Improve Contrast"
s_lbl_fsize:  byte "Font Size"
s_lbl_lh:     byte "Line Height"
s_lbl_blink:  byte "Cursor Blink"
s_lbl_fcur:   byte "Force Cursor"
s_lbl_fmouse: byte "Focus Mouse"
s_lbl_abal:   byte "Auto-Balance"
s_lbl_scroll: byte "Scroll Speed"
s_lbl_ctrl:   byte "Window Controls"
s_lbl_thm:    byte "Color Theme"
s_lbl_acc:    byte "Accent Color"
s_lbl_alp:    byte "Opacity"
s_lbl_crn:    byte "Corners"
s_lbl_scl:    byte "Text Scale"
s_lbl_cur:    byte "Cursor Style"

s_on:         cstr "On"
s_off:        cstr "Off"
s_pt_10:      cstr "10pt"
s_pt_12:      cstr "12pt"
s_pt_14:      cstr "14pt"
s_pt_16:      cstr "16pt"
s_lh_105:     cstr "105%"
s_lh_120:     cstr "120%"
s_lh_135:     cstr "135%"
s_lh_150:     cstr "150%"
s_pad_bal:    cstr "Balanced"
s_pad_wid:    cstr "Wide"
s_ab_top:     cstr "Top"
s_ab_rng:     cstr "Ring"
s_ab_lft:     cstr "Left"
s_dm_sub:     cstr "Subtle"
s_dm_med:     cstr "Medium"
s_dm_str:     cstr "Strong"
s_bl_fast:    cstr "Fast"
s_bl_slow:    cstr "Slow"
s_sp_1:       cstr "1"
s_sp_3:       cstr "3"
s_sp_5:       cstr "5"
s_sp_8:       cstr "8"
s_osc7501_note: byte "OSC 7501 Program Status Protocol: Enabled  "

s_tv_aut:     cstr "Auto"
s_tv_alw:     cstr "Always"
s_tv_cmp:     cstr "Compact"
s_tt_smt:     cstr "Smart"
s_tt_cnt:     cstr "Count"
s_tt_lst:     cstr "List"
s_tt_act:     cstr "Active"
s_ph_spl:     cstr "Splits"
s_ph_hid:     cstr "Hidden"
s_ps_flu:     cstr "Flush"
s_ps_crd:     cstr "Cards"
s_ps_gap:     cstr "Gapped"

s_pr_add:     cstr "+ Add"
s_pr_prev:    cstr "<"
s_pr_next:    cstr ">"
s_pr_def:     byte "Default"
s_pr_fnm:     byte "Name"
s_pr_fcm:     byte "Command"
s_pr_fcw:     byte "Start Dir"
s_pr_fbg:     byte "Badge Color"
s_pr_inh:     byte "Inherit"
s_pr_lch:     cstr "Launch Tab"
s_pr_sdef:    cstr "Set Default"
s_pr_del:     cstr "Delete"
s_pr_new_nm:  cstr "Custom Shell"
s_pr_new_cm:  cstr "cmd.exe"

s_st_mav:     cstr "KDE"
s_st_tah:     cstr "Windows"
s_st_cls:     cstr "macOS"
s_st_min:     cstr "GNOME"

s_tb_chr:     cstr "Chrome"
s_tb_rnd:     cstr "Rounded"
s_tb_pil:     cstr "Pill"
s_tb_flt:     cstr "Flat"

s_ct_met:     cstr "Show"
s_ct_mac:     cstr "Hide"

s_th_aut:     cstr "Dark"
s_th_grp:     cstr "Midnight"
s_th_lit:     cstr "Light"
s_th_obs:     cstr "Obsidian"

s_cn_shp:     cstr "None"
s_cn_mav:     cstr "Small"
s_cn_rnd:     cstr "Large"

s_sc_1x:      cstr "Normal"
s_sc_2x:      cstr "Large"

s_cu_blk:     cstr "Block"
s_cu_und:     cstr "Underline"
s_cu_bem:     cstr "Beam"

s_mux_l0:     cstr "Split Right / Down"
s_mux_v0:     cstr "Header icons / Ctrl+Shift+D, E"
s_mux_l1:     cstr "Toggle Pane Zoom"
s_mux_v1:     cstr "Header square / Ctrl+Shift+Z"
s_mux_l2:     cstr "Focus & Resize Panes"
s_mux_v2:     cstr "Ctrl+Shift+Arrows"

s_k_l0:       cstr "New Tab"
s_k_v0:       cstr "Ctrl+Shift+T"
s_k_l1:       cstr "Close Pane / Tab"
s_k_v1:       cstr "Ctrl+Shift+W"
s_k_l2:       cstr "Split Right / Down"
s_k_v2:       cstr "Ctrl+Shift+D / E"
s_k_l3:       cstr "Next / Prev Tab"
s_k_v3:       cstr "Ctrl+Tab / Alt+1-9"
s_k_l4:       cstr "Toggle Pane Zoom"
s_k_v4:       cstr "Ctrl+Shift+Z"
s_k_l5:       cstr "Open Settings"
s_k_v5:       cstr "Ctrl+,"
s_k_l6:       cstr "Cycle Window Style"
s_k_v6:       cstr "Ctrl+Shift+S"
s_k_l7:       cstr "Scale & Opacity"
s_k_v7:       cstr "Ctrl+Shift+=,- / [,]"

s_set_hint:   byte "Arrows or click to change ", 0xB7, " Tab / 1-7 ", 0xB7, " Esc to close"

end
