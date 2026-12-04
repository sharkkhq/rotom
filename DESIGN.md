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

- **Header height**: `40px` (`TABBAR_H = 40`), `TRAFFIC_LIGHT_W = 78` (`12px` discs at `x = 22, 42, 62`, `y = 20`)
- **Outer window radius**: `12px` (`tahoe`/`minimal`), `10px` (`classic`), `0px` (tiled/maximized/fullscreen/24-bit)
- **Inner control radius**: `6px` (concentric with `12px - 6px` inset)
- **Resize edge band**: `6px` (floating CSD only)
- **Premultiplied ARGB8888 invariant**: Every pixel written to `Surface` must satisfy `R <= A && G <= A && B <= A` (enforced by `test_paint`'s 480,000-pixel sweep).
