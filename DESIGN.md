# Rotom Design System (`DESIGN.md`)

Design rules for humans and AI agents building and polishing Rotom's UI.
Synthesized from Apple macOS 27 Golden Gate HIG (`github/awesome-copilot`), `ceorkm/macos-design-skill`, `Armitanemati/liquid-glass-claude-skill`, and Ghostty's `TitlebarTabsTahoeTerminalWindow`.

## 1. Core Principles

1. **One Cohesive Window Composition**: The window *is* the outer container. Never stack rounded cards or decorative boxes inside the terminal. Panes meet at a single `1px` shared boundary.
2. **Restrained Glass Hierarchy**: Use translucency and specular edges to separate chrome from content and the window from the desktop — never stack glass on glass, and never sacrifice text legibility (target >= 4.5:1 foreground contrast; glyph cores always render at `alpha = 255` via Porter-Duff premultiplied `src-over`).
3. **Concentricity**: Nested shapes share centers (`inner_radius = outer_radius - inset`). With a `12px` outer window corner and `6px` header inset, inner tab capsules use `6px` corners.
4. **Progressive Disclosure**: Show UI only when it earns its space. In `tahoe` mode, a single-tab window shows a calm centered title with zero tab chrome; opening a second tab reveals the full integrated segmented tab strip. Traffic-light glyphs (`×`, `−`, `+`) appear only on hover.
5. **Darker Outer Edge + Brighter Inner Specular Rim**: Every floating translucent window combines a subtle dark outer contrast stroke (`rgba(0,0,0,0.42)`) with a directional top-weighted inner specular highlight (`rgba(255,255,255,0.18)` top -> `0.07` sides/bottom) so edges stay crisp over both dark and bright wallpapers.
6. **Calm Content Plane**: Avoid loud full-width accent bars competing with terminal output. Distinguish active vs. inactive split panes through subtle foreground luminance (`~20%` dim on inactive panes), a quiet `1px` shared divider, and a crisp cursor.
7. **Smart Typography & Titles**: Strip noisy `user@host:` prefixes from tab/window titles when truncating, center labels cleanly with generous padding, and always truncate with `…` (`U+2026`) rather than clipping mid-word.
8. **State Honesty**: Unfocused windows coherently quiet their chrome (muted traffic lights, hollow cursor outline). Tiled/maximized/fullscreen windows flatten corner radii to `0px` so they sit flush against screen edges and neighboring tiles.

## 2. Built-In Styles (`--style` / `Ctrl+Shift+S`)

| Style | Aesthetic | Window BG | Tabs | Traffic Lights |
|---|---|---|---|---|
| `tahoe` *(default)* | macOS 27 Golden Gate / Liquid Glass | `#14151B` smoked glass, `12px` corners | Progressive disclosure (centered title at 1 tab; equal-width floating `6px` concentric glass capsules at 2+ tabs) | Classic macOS AA discs (`#FF5F57`, `#FEBC2E`, `#28C840`), hover glyphs |
| `classic` | macOS Terminal / Sonoma Graphite | `#1C1C1E` Apple dark gray, `10px` corners | Attached folder tabs flowing seamlessly out of the terminal canvas (`0` bottom seam), Apple dark-mode palette (`#F5F5F7`, `#0A84FF`) | Classic macOS AA discs |
| `minimal` | Zen / Ghostty / Linear Obsidian | `#0F1117` obsidian glass, `12px` corners | Borderless compact underline tabs (`2px` `#7AA2F7` active underline), generous `14px` pane padding | Quiet monochrome dots at rest, full color + glyphs on hover |

## 3. Token & Measurement Reference

- **Adaptive opacity (`ALPHA_AUTO`)**:
  - Compositor blur confirmed (`has_blur = 1` — Hyprland `HYPRLAND_INSTANCE_SIGNATURE`, KDE Wayland `org_kde_kwin_blur_manager`, future Win32 Acrylic/Mica & macOS `NSVisualEffectView`): **`FROST_BG_ALPHA = 186`** (~73%) + etched vertical header sheen + brighter Liquid Glass active tab capsule + `2px` frosted top inner bevel rim.
  - No confirmed backdrop blur (`has_blur = 0` — Sway, Weston, generic X11, while still setting `_KDE_NET_WM_BLUR_BEHIND_REGION` on X11): **`OPAQUE_BG_ALPHA = 244`** (~96% high-legibility dark glass) + calm matte chrome.
  - Explicit `--alpha <0..255>` and live `Ctrl+Shift+[` / `]` always override.
- **Header height**: `40px` (`TABBAR_H = 40`), `TRAFFIC_LIGHT_W = 78` (`12px` discs at `x = 22, 42, 62`, `y = 20`)
- **Outer window radius**: `12px` (`tahoe`/`minimal`), `10px` (`classic`), `0px` (tiled/maximized/fullscreen/24-bit)
- **Inner control radius**: `6px` (concentric with `12px - 6px` inset)
- **Resize edge band**: `6px` (floating CSD only)
- **Iconography**: Vendored [Phosphor Icons](https://phosphoricons.com) (MIT, `assets/icons/phosphor/`) rasterized at 16×16 SSAA into `src/icons.asm` via `tools/gen_icons.py`:
  - `7×7` bold (`x-bold`, `minus-bold`, `plus-bold`) for macOS traffic-light hover controls
  - `11×11` regular (`x`, `corners-out`) for tab close and zoomed-pane badge
  - `13×13` regular (`plus`, `terminal`, `columns`, `rows`) for new-tab button and chrome emblems
- **Typography**: Uses the system's configured monospace font by default (pure-assembly TrueType `.ttf`/`.ttc` 8×8 SSAA rasterizer in `src/ttf.asm` + zero-dependency Linux discovery in `src/sysfont.asm` via `fc-match`, Fontconfig XML, KDE `kdeglobals`, and standard font directories), falling back seamlessly to embedded JetBrains Mono (`--font <path|builtin>` to override).
- **Premultiplied ARGB8888 invariant**: Every pixel written to `Surface` must satisfy `R <= A && G <= A && B <= A` (enforced by `test_paint`'s 480,000-pixel sweep).
