// tests/test_settings.asm — Unit Tests for src/settings.asm (Tab Isolation + Click/Key Mutations)
// Verifies that clicking/pressing keys in Terminal tab modifies ONLY Terminal settings
// (Text Scale & Cursor Style) without mutating Appearance settings (Theme/Accent/Style/etc.),
// and vice versa on both sysv_x64 and aapcs64.

if_arch x86
    bits 64
end
org 0x400000

import "std/gfx/blit.asm" as blit
import "std/gfx/ttf.asm" as sttf
import "std/gfx/boxdraw.asm" as boxdraw
import "abi.asm" as abi
import "linux.asm" as linux
import "font.asm" as font
import "icons.asm" as icons
import "keys.asm" as keys
import "screen.asm" as scr
import "layout.asm" as lay
import "svg.asm" as svg
import "themes.asm" as themes
import "ui.asm" as ui
import "paint.asm" as paint
import "profiles.asm" as prof
import "settings.asm" as settings

ehdr:
    emit abi.elf64_wx_header(entry=_start, base=ehdr, rx_size=text_end - ehdr, rw_off=text_end - ehdr, rw_vaddr=text_end, rw_filesz=0, rw_memsz=bss_end - text_end)

contract _start
    inputs    none
    outputs   none
    clobbers  abi.ret0, abi.ret1, abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, abi.lr, abi.syscall_clobbers, flags
    stack_max 12288
    noreturn
end

align 16
_start:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
        let t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0
        let st @ abi.s0, mut @ abi.s1, orig_flags @ abi.s2

        addr.near @st, s_state
        addr.near @mut, s_mut

        // Baseline: Tahoe style, Theme=Light(2), Accent=Amber(3), Metro=1, DPI=144, alpha=255, scale=1
        // Panel at 144 DPI in 1620x1020: pw=1026, ph=660 -> px=297, py=180
        addr.near @a0, s_prefs
        invoke themes.prefs_init_default
        addr.near @a0, s_prefs
        mem64[mut + settings.SettingsMut.prefs] = a0
        t0 = 0
        mem64[mut + settings.SettingsMut.fonts] = t0

        t0:32 = abi.STYLE_TAHOE
        mem32[mut + settings.SettingsMut.ui_style] = t0:32
        movi @orig_flags, (144 << 16) | abi.UI_FLAG_SETTINGS_BTN | abi.UI_FLAG_WIN_METRO | (2 << abi.UI_THEME_SHIFT) | (3 << abi.UI_ACCENT_SHIFT)
        mem32[mut + settings.SettingsMut.ui_flags] = orig_flags:32
        t0:32 = 255
        mem32[mut + settings.SettingsMut.bg_alpha] = t0:32
        t0:32 = 1
        mem32[mut + settings.SettingsMut.scale] = t0:32

        t0:32 = 1
        mem32[st + settings.SettingsState.open] = t0:32
        t0:32 = settings.SETTINGS_TAB_APPEARANCE
        mem32[st + settings.SettingsState.active_tab] = t0:32

        // 1. Click "Themes" (sidebar tab 1: logical my=50+34+15=99 -> phys 180+148=328)
        //    and click Catppuccin Mocha card (row 0, col 2: logical mx=194+320+40=554 -> phys 297+831=1128, my=66+24=90 -> phys 180+135=315)
        a0 = st
        movi @a1, 417
        movi @a2, 328
        movi @a3, (1020 << 32) | 1620
        a4 = mut
        invoke settings.settings_handle_click
        t0:32 = mem32[st + settings.SettingsState.active_tab]
        if t0:32 ~= settings.SETTINGS_TAB_THEMES then
            goto .fail1
        end
        a0 = st
        movi @a1, 1128
        movi @a2, 315
        movi @a3, (1020 << 32) | 1620
        a4 = mut
        invoke settings.settings_handle_click
        addr.near @a0, s_prefs
        t0:32 = mem32[a0 + abi.RotomPrefs.theme_id]
        if t0:32 ~= themes.THEME_ID_CATPPUCCIN then
            goto .fail1
        end
        // Restore orig_flags for tab isolation checks below
        mem32[mut + settings.SettingsMut.ui_flags] = orig_flags:32

        // 2. Click "Typography" (sidebar tab 2: logical my=50+68+15=133 -> phys 180+199=379)
        //    Click inside Font Size spinbox (ctrl_x+180 -> phys 1113, 606) -> enters EDIT_FONT_PT!
        //    Backspace x2, type '1','8', Enter -> font_pt == 18! Then click [+] (ctrl_x+274 -> phys 1254, 606) -> font_pt == 19!
        a0 = st
        movi @a1, 417
        movi @a2, 379
        movi @a3, (1020 << 32) | 1620
        a4 = mut
        invoke settings.settings_handle_click
        t0:32 = mem32[st + settings.SettingsState.active_tab]
        if t0:32 ~= settings.SETTINGS_TAB_TYPOGRAPHY then
            goto .fail2
        end
        a0 = st
        movi @a1, 1113
        movi @a2, 606
        movi @a3, (1020 << 32) | 1620
        a4 = mut
        invoke settings.settings_handle_click
        t0:32 = mem32[st + settings.SettingsState.edit_field]
        if t0:32 ~= settings.EDIT_FONT_PT then
            goto .fail2
        end
        // Backspace x2 to clear "12", type '1' (KEY_1=2), '8' (KEY_8=9), KEY_ENTER
        a0 = st
        a1:32 = keys.KEY_BACKSPACE
        a2:32 = 0
        a3 = mut
        invoke settings.settings_handle_key
        a0 = st
        a1:32 = keys.KEY_BACKSPACE
        a2:32 = 0
        a3 = mut
        invoke settings.settings_handle_key
        a0 = st
        a1:32 = keys.KEY_1
        a2:32 = 0
        a3 = mut
        invoke settings.settings_handle_key
        a0 = st
        a1:32 = keys.KEY_1 + 7          // evdev KEY_8 = 9
        a2:32 = 0
        a3 = mut
        invoke settings.settings_handle_key
        a0 = st
        a1:32 = keys.KEY_ENTER
        a2:32 = 0
        a3 = mut
        invoke settings.settings_handle_key
        addr.near @a0, s_prefs
        t0:32 = mem32[a0 + abi.RotomPrefs.font_pt]
        if t0:32 ~= 18 then
            goto .fail2
        end
        // Click [+] stepper on Font Size spinbox (ctrl_x+274=638 -> phys 297+957=1254) -> font_pt == 19!
        a0 = st
        movi @a1, 1254
        movi @a2, 606
        movi @a3, (1020 << 32) | 1620
        a4 = mut
        invoke settings.settings_handle_click
        addr.near @a0, s_prefs
        t0:32 = mem32[a0 + abi.RotomPrefs.font_pt]
        if t0:32 ~= 19 then
            goto .fail2
        end
        a0 = st
        movi @a1, 1167
        movi @a2, 714
        movi @a3, (1020 << 32) | 1620
        a4 = mut
        invoke settings.settings_handle_click
        t0:32 = mem32[mut + settings.SettingsMut.scale]
        if t0:32 ~= 2 then
            goto .fail2
        end
        // Appearance fields MUST be completely untouched!
        t0:32 = mem32[mut + settings.SettingsMut.ui_flags]
        if t0:32 ~= orig_flags:32 then
            goto .fail2
        end

        // 3. Click "Terminal" (sidebar tab 5: logical my=50+170+15=235 -> phys 180+352=532)
        //    and click Row 0 (Cursor Style) col 2 ("Beam": logical my=66+18=84 -> phys 180+126=306, mx=364+240=604 -> phys 297+906=1203)
        a0 = st
        movi @a1, 417
        movi @a2, 532
        movi @a3, (1020 << 32) | 1620
        a4 = mut
        invoke settings.settings_handle_click
        t0:32 = mem32[st + settings.SettingsState.active_tab]
        if t0:32 ~= settings.SETTINGS_TAB_TERMINAL then
            goto .fail3
        end
        a0 = st
        movi @a1, 1203
        movi @a2, 306
        movi @a3, (1020 << 32) | 1620
        a4 = mut
        invoke settings.settings_handle_click
        t0:32 = mem32[mut + settings.SettingsMut.ui_flags]
        t1:32 = orig_flags:32
        t1:32 |= (3 << abi.UI_CURSOR_SHIFT)
        if t0:32 ~= t1:32 then
            goto .fail3
        end

        // 4. Press KEY_LEFT on Terminal Row 0 -> Cursor should cycle Beam(3) -> Underline(2) without touching Theme/Accent!
        a0 = st
        a1:32 = keys.KEY_LEFT
        a2:32 = 0
        a3 = mut
        invoke settings.settings_handle_key
        t0:32 = mem32[mut + settings.SettingsMut.ui_flags]
        t1:32 = orig_flags:32
        t1:32 |= (2 << abi.UI_CURSOR_SHIFT)
        if t0:32 ~= t1:32 then
            goto .fail4
        end

        // 5. Switch back to Appearance tab (sidebar logical my=50+15=65 -> phys 180+97=277)
        //    and click Row 0 (Color Theme) col 3 (Obsidian) -> must preserve cursor=Underline(2) & scale=2!
        a0 = st
        movi @a1, 417
        movi @a2, 277
        movi @a3, (1020 << 32) | 1620
        a4 = mut
        invoke settings.settings_handle_click
        t0:32 = mem32[st + settings.SettingsState.active_tab]
        if t0:32 ~= settings.SETTINGS_TAB_APPEARANCE then
            goto .fail5
        end

        a0 = st
        movi @a1, 1203                      // logical mx=604 -> ctrl_x+240 -> 240/72 = col 3 (Obsidian)
        movi @a2, 306                       // logical my=84 -> Row 0
        movi @a3, (1020 << 32) | 1620
        a4 = mut
        invoke settings.settings_handle_click
        t0:32 = mem32[mut + settings.SettingsMut.ui_flags]
        movi @t1, (144 << 16) | abi.UI_FLAG_SETTINGS_BTN | abi.UI_FLAG_WIN_METRO | (3 << abi.UI_THEME_SHIFT) | (3 << abi.UI_ACCENT_SHIFT) | (2 << abi.UI_CURSOR_SHIFT)
        if t0:32 ~= t1:32 then
            goto .fail5
        end
        t0:32 = mem32[mut + settings.SettingsMut.scale]
        if t0:32 ~= 2 then
            goto .fail5
        end

        // 5b. Test themes_contrast_boost: dim fg 0x20222A on dark bg 0x101216 MUST be lifted!
        movi @a0, 0x0020222A
        movi @a1, 0x00101216
        invoke themes.themes_contrast_boost
        movi @t0, 0x0020222A
        if res:32 == t0:32 then
            goto .fail5
        end

        // 6. Test layout_short_title: "C:\Windows\SYSTEM32\cmd.exe" -> "cmd"
        addr.near @a0, str_raw_cmd
        a1:32 = 27
        addr.near @a2, out_buf
        a3:32 = 64
        invoke lay.layout_short_title
        if res:32 ~= 3 then
            goto .fail6
        end
        addr.near @a0, out_buf
        addr.near @a1, str_exp_cmd
        invoke linux.cstr_eq
        if res:32 == 0 then
            goto .fail6
        end

        // 7. Test layout_format_tab_title:
        //    a) Smart 3 identical ("cmd", "cmd", "cmd") -> "cmd x3"
        addr.near @t0, ptr_arr
        addr.near @a0, str_exp_cmd
        mem64[t0 + 0] = a0
        mem64[t0 + 8] = a0
        mem64[t0 + 16] = a0
        a0:32 = abi.TAB_TITLE_SMART
        addr.near @a1, str_exp_cmd
        a2 = t0
        a3:32 = 3
        addr.near @a4, out_buf
        a5:32 = 64
        invoke lay.layout_format_tab_title
        addr.near @a0, out_buf
        addr.near @a1, str_exp_cmd3
        invoke linux.cstr_eq
        if res:32 == 0 then
            goto .fail6
        end

        //    b) Smart 2 distinct ("nvim", "vite") -> "nvim | vite"
        addr.near @t0, ptr_arr
        addr.near @a0, str_nvim
        mem64[t0 + 0] = a0
        addr.near @a0, str_vite
        mem64[t0 + 8] = a0
        a0:32 = abi.TAB_TITLE_SMART
        addr.near @a1, str_nvim
        a2 = t0
        a3:32 = 2
        addr.near @a4, out_buf
        a5:32 = 64
        invoke lay.layout_format_tab_title
        addr.near @a0, out_buf
        addr.near @a1, str_exp_nv2
        invoke linux.cstr_eq
        if res:32 == 0 then
            goto .fail6
        end

        //    c) Smart 3 distinct ("nvim", "vite", "git") -> "nvim +2"
        addr.near @t0, ptr_arr
        addr.near @a0, str_git
        mem64[t0 + 16] = a0
        a0:32 = abi.TAB_TITLE_SMART
        addr.near @a1, str_nvim
        a2 = t0
        a3:32 = 3
        addr.near @a4, out_buf
        a5:32 = 64
        invoke lay.layout_format_tab_title
        addr.near @a0, out_buf
        addr.near @a1, str_exp_nvp2
        invoke linux.cstr_eq
        if res:32 == 0 then
            goto .fail6
        end

        //    d) List 3 distinct -> "nvim | vite | git"
        a0:32 = abi.TAB_TITLE_LIST
        addr.near @a1, str_nvim
        addr.near @a2, ptr_arr
        a3:32 = 3
        addr.near @a4, out_buf
        a5:32 = 64
        invoke lay.layout_format_tab_title
        addr.near @a0, out_buf
        addr.near @a1, str_exp_list
        invoke linux.cstr_eq
        if res:32 == 0 then
            goto .fail6
        end

        // 8. Test ProfileStore CRUD + WSL UTF-16LE parser + Settings Profiles UI!
        addr.near @a0, s_prof
        invoke prof.profiles_init
        addr.near @a0, s_prof
        mem64[mut + settings.SettingsMut.profiles] = a0

        // Parse UTF-16LE `wsl.exe --list --quiet` ("Ubuntu\r\nDebian\r\n")
        addr.near @a0, s_prof
        addr.near @a1, wsl_utf16_sample
        a2:32 = 34
        invoke prof.profiles_parse_wsl_utf16
        if res:32 ~= 2 then
            goto .fail6
        end
        addr.near @a0, s_prof
        a1:32 = 0
        invoke prof.profiles_get
        if res == 0 then
            goto .fail6
        end
        a0 := res
        a0 += prof.Profile.name
        addr.near @a1, str_ubuntu
        invoke linux.cstr_eq
        if res:32 == 0 then
            goto .fail6
        end

        // Inline append & backspace on profile 0 name ("Ubuntu" -> "Ubuntu!" -> "Ubuntu")
        addr.near @a0, s_prof
        a1:32 = 0
        a2:32 = prof.PROF_FIELD_NAME
        a3:32 = '!'
        invoke prof.profiles_field_append
        if res:32 ~= 1 then
            goto .fail6
        end
        addr.near @a0, s_prof
        a1:32 = 0
        a2:32 = prof.PROF_FIELD_NAME
        invoke prof.profiles_field_backspace
        if res:32 ~= 1 then
            goto .fail6
        end

        // Delete profile 1 ("Debian") -> count drops 2 -> 1; deleting last profile is refused (returns 0)!
        addr.near @a0, s_prof
        a1:32 = 1
        invoke prof.profiles_delete
        if res:32 ~= 1 then
            goto .fail6
        end
        addr.near @a0, s_prof
        a1:32 = 0
        invoke prof.profiles_delete
        if res:32 ~= 0 then
            goto .fail6
        end

        // Success
        a0 = abi.STDOUT
        addr.near @a1, msg_pass
        a2 = 75
        invoke linux.sys_write_all
        a0 = 0
        invoke linux.sys_exit_group

    .fail1:
        a0 = 1
        invoke linux.sys_exit_group
    .fail2:
        a0 = 2
        invoke linux.sys_exit_group
    .fail3:
        a0 = 3
        invoke linux.sys_exit_group
    .fail4:
        a0 = 4
        invoke linux.sys_exit_group
    .fail5:
        a0 = 5
        invoke linux.sys_exit_group
    .fail6:
        a0 = 6
        invoke linux.sys_exit_group
    end

align 16
emit linux.text
emit font.text
emit icons.text
emit keys.text
emit scr.text
emit lay.text
emit blit.text
emit sttf.text
emit boxdraw.text
emit svg.text
emit themes.text
emit ui.text
emit paint.text
emit prof.text
emit settings.text

align 8
msg_pass:
    byte "PASS test_settings (7-tab Rex settings + 12 themes + contrast + profiles)\n"
str_raw_cmd:  cstr "C:\\Windows\\SYSTEM32\\cmd.exe"
str_exp_cmd:  cstr "cmd"
str_exp_cmd3: cstr "cmd x3"
str_nvim:     cstr "nvim"
str_vite:     cstr "vite"
str_git:      cstr "git"
str_exp_nv2:  cstr "nvim | vite"
str_exp_nvp2: cstr "nvim +2"
str_exp_list: cstr "nvim | vite | git"
str_ubuntu:   cstr "Ubuntu"
wsl_utf16_sample:
    byte 0xFF, 0xFE, 'U', 0, 'b', 0, 'u', 0, 'n', 0, 't', 0, 'u', 0, 13, 0, 10, 0
    byte 'D', 0, 'e', 0, 'b', 0, 'i', 0, 'a', 0, 'n', 0, 13, 0, 10, 0

align 0x1000
text_end:

region bss, address=text_end
s_state: reserve settings.SettingsState, align=16
s_mut:   reserve settings.SettingsMut, align=16
s_prof:  reserve prof.ProfileStore, align=16
s_prefs: reserve abi.RotomPrefs, align=16
ptr_arr: reserve u64[4], align=16
out_buf: reserve u8[64], align=16
bss_end: reserve u8[0], align=16
end
