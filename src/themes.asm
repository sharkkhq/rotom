// src/themes.asm — Layer 2: 12 Built-In Rex-Style Terminal Themes & Contrast Engine
// Freestanding, zero syscalls, zero heap, dual-arch portable (sysv_x64 + aapcs64) with proven contracts.
// Every theme defines bg, fg, cursor, accent, sculpted chrome top/bot, light flag, and all 16 ANSI colors.

if_arch x86
    bits 64
end

import "abi.asm" as abi

// ============================================================================
// Constants & Theme Struct (128 bytes per ThemeDesc -> index * 128 via << 7!)
// ============================================================================

THEME_ID_ROTOM_DARK  = 0
THEME_ID_TOKYO_NIGHT = 1
THEME_ID_CATPPUCCIN  = 2
THEME_ID_DRACULA     = 3
THEME_ID_NORD        = 4
THEME_ID_GRUVBOX     = 5
THEME_ID_ONE_DARK    = 6
THEME_ID_SOLARIZED   = 7
THEME_ID_KANAGAWA    = 8
THEME_ID_ROSE_PINE   = 9
THEME_ID_ROTOM_LIGHT = 10
THEME_ID_CAT_LATTE   = 11
THEME_COUNT          = 12

struct ThemeDesc
    bg:         u32         // +0   0x00RRGGBB terminal background
    fg:         u32         // +4   0x00RRGGBB terminal foreground
    cursor:     u32         // +8   0x00RRGGBB cursor color
    accent:     u32         // +12  0x00RRGGBB primary UI accent
    chrome_top: u32         // +16  0x00RRGGBB sculpted headerbar top
    chrome_bot: u32         // +20  0x00RRGGBB sculpted headerbar bottom
    is_light:   u32         // +24  1 for light themes, 0 for dark
    name_len:   u32         // +28  byte length of display name
    ansi:       u32[16]     // +32..95  16-color ANSI palette (0..7 normal, 8..15 bright)
    name:       u8[32]      // +96..127 NUL-terminated theme display name
end
assert ThemeDesc.SIZE == 128
assert ThemeDesc.bg == 0
assert ThemeDesc.fg == 4
assert ThemeDesc.cursor == 8
assert ThemeDesc.accent == 12
assert ThemeDesc.chrome_top == 16
assert ThemeDesc.chrome_bot == 20
assert ThemeDesc.is_light == 24
assert ThemeDesc.name_len == 28
assert ThemeDesc.ansi == 32
assert ThemeDesc.name == 96

// ============================================================================
// Machine-Checkable Contracts
// ============================================================================

contract prefs_init_default
    inputs    abi.arg0
    outputs   none
    clobbers  abi.t0, flags
    stack_max 0
    stack_net 0
end

contract themes_get
    inputs    abi.arg0
    outputs   abi.ret0
    clobbers  abi.t0, flags
    stack_max 0
    stack_net 0
end

contract themes_contrast_boost
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.t0, abi.t1, flags
    stack_max 0
    stack_net 0
end

// ============================================================================
// Implementation
// ============================================================================

region text, align=16

// 1. prefs_init_default(arg0=abi.RotomPrefs*)
// Initializes RotomPrefs to balanced, comfortable defaults.
prefs_init_default:
    do
        let p @ abi.arg0, t0 @ abi.t0
        if p == 0 then
            ret
        end
        t0:32 = THEME_ID_ROTOM_DARK
        mem32[p + abi.RotomPrefs.theme_id] = t0:32
        t0:32 = 0
        mem32[p + abi.RotomPrefs.font_id] = t0:32
        t0:32 = 12
        mem32[p + abi.RotomPrefs.font_pt] = t0:32
        t0:32 = 120
        mem32[p + abi.RotomPrefs.line_height] = t0:32
        t0:32 = 12
        mem32[p + abi.RotomPrefs.pad_x] = t0:32
        t0:32 = 8
        mem32[p + abi.RotomPrefs.pad_y] = t0:32
        t0:32 = 15
        mem32[p + abi.RotomPrefs.inactive_dim] = t0:32
        t0:32 = abi.PREF_ACTIVE_TOP
        mem32[p + abi.RotomPrefs.active_border] = t0:32
        t0:32 = 530
        mem32[p + abi.RotomPrefs.blink_ms] = t0:32
        t0:32 = abi.PREF_TINT_CHROME | abi.PREF_SPECULAR | abi.PREF_CONTRAST
        mem32[p + abi.RotomPrefs.flags] = t0:32
        t0:32 = 3
        mem32[p + abi.RotomPrefs.scroll_lines] = t0:32
        t0:32 = abi.PROG_STATUS_IDLE
        mem32[p + abi.RotomPrefs.prog_status] = t0:32
        t0:32 = 0
        mem32[p + abi.RotomPrefs.custom_bg] = t0:32
        mem32[p + abi.RotomPrefs.custom_fg] = t0:32
        mem32[p + abi.RotomPrefs.custom_cur] = t0:32
        mem32[p + abi.RotomPrefs.custom_acc] = t0:32
        ret
    end

// 2. themes_get(arg0=theme_id_u32) -> ret0=ThemeDesc* (clamps out-of-range to 0)
themes_get:
    do
        let idx @ abi.arg0, t0 @ abi.t0, res @ abi.ret0
        t0:32 = idx:32
        if t0:32 >=u THEME_COUNT then
            t0:32 = 0
        end
        t0 <<= 7                        // * 128 (ThemeDesc.SIZE)
        addr.near @res, _theme_table
        res += t0
        ret
    end

// 3. themes_contrast_boost(arg0=fg_rgb24, arg1=bg_rgb24) -> ret0=adjusted_fg_rgb24
// Pure-integer perceptual luminance contrast floor (~3.5:1): nudges unreadable dim
// foreground colors away from bg while leaving high-contrast syntax colors untouched.
themes_contrast_boost:
    do
        let fg @ abi.arg0, bg @ abi.arg1, l_fg @ abi.arg2, l_bg @ abi.arg3
        let diff @ abi.arg4, mix @ abi.arg5, t0 @ abi.t0, t1 @ abi.t1, res @ abi.ret0

        // Perceptual luma ≈ (R*77 + G*150 + B*29) >> 8  (0..255)
        t0:32 = fg:32
        t0:32 >>= 16
        t0:32 &= 0xFF
        t1:32 = 77
        t0:32 *= t1:32
        l_fg:32 = t0:32
        t0:32 = fg:32
        t0:32 >>= 8
        t0:32 &= 0xFF
        t1:32 = 150
        t0:32 *= t1:32
        l_fg:32 += t0:32
        t0:32 = fg:32
        t0:32 &= 0xFF
        t1:32 = 29
        t0:32 *= t1:32
        l_fg:32 += t0:32
        l_fg:32 >>= 8

        t0:32 = bg:32
        t0:32 >>= 16
        t0:32 &= 0xFF
        t1:32 = 77
        t0:32 *= t1:32
        l_bg:32 = t0:32
        t0:32 = bg:32
        t0:32 >>= 8
        t0:32 &= 0xFF
        t1:32 = 150
        t0:32 *= t1:32
        l_bg:32 += t0:32
        t0:32 = bg:32
        t0:32 &= 0xFF
        t1:32 = 29
        t0:32 *= t1:32
        l_bg:32 += t0:32
        l_bg:32 >>= 8

        if l_fg:32 >=u l_bg:32 then
            diff:32 = l_fg:32
            diff:32 -= l_bg:32
        else
            diff:32 = l_bg:32
            diff:32 -= l_fg:32
        end

        // If already legible (|l_fg - l_bg| >= 72), return fg unchanged
        if diff:32 >=u 72 then
            res:32 = fg:32
            ret
        end

        // Blend fg toward white (on dark bg) or dark charcoal (on light bg) by 42% (mix=108/256)
        if l_bg:32 <u 128 then
            // Dark bg -> lift fg toward 0xE8E8E8 (108 * 232 = 25056)
            movi @mix, 25056
            t1:32 = 148
            t0:32 = fg:32
            t0:32 >>= 16
            t0:32 &= 0xFF
            t0:32 *= t1:32
            t0:32 += mix:32
            t0:32 >>= 8
            res:32 = t0:32
            res:32 <<= 16

            t0:32 = fg:32
            t0:32 >>= 8
            t0:32 &= 0xFF
            t0:32 *= t1:32
            t0:32 += mix:32
            t0:32 >>= 8
            t0:32 <<= 8
            res:32 |= t0:32

            t0:32 = fg:32
            t0:32 &= 0xFF
            t0:32 *= t1:32
            t0:32 += mix:32
            t0:32 >>= 8
            res:32 |= t0:32
        else
            // Light bg -> deepen fg toward 0x181818 (108 * 24 = 2592)
            movi @mix, 2592
            t1:32 = 148
            t0:32 = fg:32
            t0:32 >>= 16
            t0:32 &= 0xFF
            t0:32 *= t1:32
            t0:32 += mix:32
            t0:32 >>= 8
            res:32 = t0:32
            res:32 <<= 16

            t0:32 = fg:32
            t0:32 >>= 8
            t0:32 &= 0xFF
            t0:32 *= t1:32
            t0:32 += mix:32
            t0:32 >>= 8
            t0:32 <<= 8
            res:32 |= t0:32

            t0:32 = fg:32
            t0:32 &= 0xFF
            t0:32 *= t1:32
            t0:32 += mix:32
            t0:32 >>= 8
            res:32 |= t0:32
        end
        ret
    end

// ============================================================================
// Built-In 12-Theme Table (12 * 128 = 1536 bytes, PIC-safe)
// ============================================================================

align 16
_theme_table:
    // 0: Rotom Dark
    dword 0x00101216, 0x00ECEFF4, 0x00ECEFF4, 0x000A84FF, 0x00252933, 0x00171A21, 0, 10
    dword 0x001A1D28, 0x00F7768E, 0x009ECE6A, 0x00E0AF68, 0x007AA2F7, 0x00BB9AF7, 0x007DCFFF, 0x00C0CAF5
    dword 0x00414868, 0x00FF7A93, 0x00B9F27C, 0x00FF9E64, 0x007DA6FF, 0x00C099FF, 0x00B4F9F8, 0x00FFFFFF
    byte "Rotom Dark", 0
    fill 21, 0

    // 1: Tokyo Night
    dword 0x001A1B26, 0x00C0CAF5, 0x00C0CAF5, 0x007AA2F7, 0x0024283B, 0x0016161E, 0, 11
    dword 0x0015161E, 0x00F7768E, 0x009ECE6A, 0x00E0AF68, 0x007AA2F7, 0x00BB9AF7, 0x007DCFFF, 0x00A9B1D6
    dword 0x00414868, 0x00F7768E, 0x009ECE6A, 0x00E0AF68, 0x007AA2F7, 0x00BB9AF7, 0x007DCFFF, 0x00C0CAF5
    byte "Tokyo Night", 0
    fill 20, 0

    // 2: Catppuccin Mocha
    dword 0x001E1E2E, 0x00CDD6F4, 0x00F5E0DC, 0x00CBA6F7, 0x00313244, 0x00181825, 0, 16
    dword 0x0045475A, 0x00F38BA8, 0x00A6E3A1, 0x00F9E2AF, 0x0089B4FA, 0x00F5C2E7, 0x0094E2D5, 0x00BAC2DE
    dword 0x00585B70, 0x00F38BA8, 0x00A6E3A1, 0x00F9E2AF, 0x0089B4FA, 0x00F5C2E7, 0x0094E2D5, 0x00A6ADC8
    byte "Catppuccin Mocha", 0
    fill 15, 0

    // 3: Dracula
    dword 0x00282A36, 0x00F8F8F2, 0x00F8F8F2, 0x00BD93F9, 0x00343746, 0x0021222C, 0, 7
    dword 0x0021222C, 0x00FF5555, 0x0050FA7B, 0x00F1FA8C, 0x00BD93F9, 0x00FF79C6, 0x008BE9FD, 0x00F8F8F2
    dword 0x006272A4, 0x00FF6E6E, 0x0069FF94, 0x00FFFFA5, 0x00D6ACFF, 0x00FF92DF, 0x00A4FFFF, 0x00FFFFFF
    byte "Dracula", 0
    fill 24, 0

    // 4: Nord
    dword 0x002E3440, 0x00D8DEE9, 0x00D8DEE9, 0x0088C0D0, 0x003B4252, 0x00272C36, 0, 4
    dword 0x003B4252, 0x00BF616A, 0x00A3BE8C, 0x00EBCB8B, 0x0081A1C1, 0x00B48EAD, 0x0088C0D0, 0x00E5E9F0
    dword 0x004C566A, 0x00BF616A, 0x00A3BE8C, 0x00EBCB8B, 0x0081A1C1, 0x00B48EAD, 0x008FBCBB, 0x00ECEFF4
    byte "Nord", 0
    fill 27, 0

    // 5: Gruvbox Dark
    dword 0x00282828, 0x00EBDBB2, 0x00EBDBB2, 0x00FABD2F, 0x003C3836, 0x001D2021, 0, 12
    dword 0x00282828, 0x00CC241D, 0x0098971A, 0x00D79921, 0x00458588, 0x00B16286, 0x00689D6A, 0x00A89984
    dword 0x00928374, 0x00FB4934, 0x00B8BB26, 0x00FABD2F, 0x0083A598, 0x00D3869B, 0x008EC07C, 0x00EBDBB2
    byte "Gruvbox Dark", 0
    fill 19, 0

    // 6: One Dark
    dword 0x0021252B, 0x00ABB2BF, 0x00528BFF, 0x0061AFEF, 0x002C313A, 0x001B1E23, 0, 8
    dword 0x00282C34, 0x00E06C75, 0x0098C379, 0x00E5C07B, 0x0061AFEF, 0x00C678DD, 0x0056B6C2, 0x00ABB2BF
    dword 0x005C6370, 0x00E06C75, 0x0098C379, 0x00E5C07B, 0x0061AFEF, 0x00C678DD, 0x0056B6C2, 0x00FFFFFF
    byte "One Dark", 0
    fill 23, 0

    // 7: Solarized Dark
    dword 0x00002B36, 0x00839496, 0x0093A1A1, 0x00268BD2, 0x00073642, 0x0000212B, 0, 14
    dword 0x00073642, 0x00DC322F, 0x00859900, 0x00B58900, 0x00268BD2, 0x00D33682, 0x002AA198, 0x00EEE8D5
    dword 0x00586E75, 0x00CB4B16, 0x00586E75, 0x00657B83, 0x00839496, 0x006C71C4, 0x0093A1A1, 0x00FDF6E3
    byte "Solarized Dark", 0
    fill 17, 0

    // 8: Kanagawa
    dword 0x001F1F28, 0x00DCD7BA, 0x00C8C093, 0x007E9CD8, 0x002A2A37, 0x0016161D, 0, 8
    dword 0x0016161D, 0x00C34043, 0x0076946A, 0x00C0A36E, 0x007E9CD8, 0x00957FB8, 0x006A9589, 0x00C8C093
    dword 0x00727169, 0x00E82424, 0x0098BB6C, 0x00E6C384, 0x007FB4CA, 0x00938AA9, 0x007AA89F, 0x00DCD7BA
    byte "Kanagawa", 0
    fill 23, 0

    // 9: Rose Pine
    dword 0x00191724, 0x00E0DEF4, 0x00EBBCBA, 0x00EBBCBA, 0x0026233A, 0x0014121E, 0, 9
    dword 0x0026233A, 0x00EB6F92, 0x0031748F, 0x00F6C177, 0x009CCFD8, 0x00C4A7E7, 0x00EBBCBA, 0x00E0DEF4
    dword 0x006E6A86, 0x00EB6F92, 0x0031748F, 0x00F6C177, 0x009CCFD8, 0x00C4A7E7, 0x00EBBCBA, 0x00E0DEF4
    byte "Rose Pine", 0
    fill 22, 0

    // 10: Rotom Light
    dword 0x00FAFAFC, 0x00171A21, 0x000A84FF, 0x000A84FF, 0x00F7F8FB, 0x00E3E5EC, 1, 11
    dword 0x001B1E26, 0x00D1242F, 0x001A7F37, 0x009A6700, 0x000969DA, 0x008250DF, 0x001B7C83, 0x0057606A
    dword 0x006E7781, 0x00CF222E, 0x002DA44E, 0x00BF8700, 0x00218BFF, 0x00A475F9, 0x003192AA, 0x0024292F
    byte "Rotom Light", 0
    fill 20, 0

    // 11: Catppuccin Latte
    dword 0x00EFF1F5, 0x004C4F69, 0x00DC8A78, 0x008839EF, 0x00E6E9EF, 0x00DCE0E8, 1, 16
    dword 0x005C5F77, 0x00D20F39, 0x0040A02B, 0x00DF8E1D, 0x001E66F5, 0x00EA76CB, 0x00179299, 0x00ACB0BE
    dword 0x006C6F85, 0x00D20F39, 0x0040A02B, 0x00DF8E1D, 0x001E66F5, 0x00EA76CB, 0x00179299, 0x00BCC0CC
    byte "Catppuccin Latte", 0
    fill 15, 0

end
