# Rotom

**A super-fast, super-clean Linux terminal emulator written 100% in Kyogre assembly.**

Zero libc. Zero libwayland. Zero libX11. Zero FreeType. One standalone, strict W^X ELF64 binary speaking raw Linux syscalls and native Wayland + X11 wire protocols.

## Features

- **Native Wayland & X11** — Auto-detects Wayland (`WL_SHM_FORMAT_ARGB8888`) and falls back cleanly to X11 (32-bit `TrueColor` ARGB visual + `CreateColormap`, with graceful 24-bit opaque fallback). Override with `--wayland` or `--x11`. Display dispatch is structured with a platform-neutral contract ready for future Windows (Win32/DWM) and macOS (Cocoa) backends.
- **Unified Cross-Platform CSD & Glass Chrome** — macOS-inspired smoked-glass header bar with anti-aliased traffic-light controls, vendored [Phosphor Icons](https://phosphoricons.com) (`assets/icons/phosphor/` -> `src/icons.asm`, 16×16 SSAA) across traffic lights, tabs, new-tab `+`, and zoomed-pane badges, native drag-to-move, double-click-to-maximize, edge/corner drag-to-resize with dynamic cursor shapes, and tiling-aware rounded corners + frosted specular rim (automatically flattened when tiled, maximized, or fullscreen). Opt out with `--ssd` to request server-side decorations.
- **System Monospace Typography (Zero FreeType)** — Automatically discovers and rasterizes your system's default monospace TrueType font at startup (`fc-match`, Fontconfig XML, KDE `kdeglobals`, and standard Linux font directories) using a pure-assembly SFNT/TrueType parser and 8×8 SSAA quadratic Bezier rasterizer (`src/ttf.asm` + `src/sysfont.asm`), with automatic bold synthesis and a built-in JetBrains Mono fallback (`--font <path|builtin>`).
- **Translucent Glass Background** — Premultiplied ARGB8888 compositing inspired by macOS Terminal (`rgba(18, 20, 27, 0.85)` default), live opacity adjustment, and Porter-Duff `src-over` anti-aliased text so glyphs remain 100% crisp and opaque with zero halo fringing.
- **24-Bit Truecolor & Full VT100/xterm Emulation** — SGR 16/256/24-bit RGB (both `;` and ITU `:` colon syntax), bold/dim/italic/underline/inverse/strikethrough, `DECSTBM` scroll regions, alternate screen (`?1049h/l`), `xenl` pending wrap, `DECSCUSR` cursor styles (block/underline/beam + hollow unfocused outline), `OSC 0/2` titles, 2048-line ring scrollback, streaming UTF-8, and pixel-perfect procedural box-drawing / block / Braille glyphs.
- **Built-In Multiplexer & Tabs** — Binary split-pane tree per tab (left/right & top/bottom), directional focus navigation, pane zoom, active pane accent border + inactive pane dimming, sleek translucent top tab bar with click-to-switch / `+` / `×`, and automatic `/proc/<pid>/cwd` inheritance on new splits and tabs.
- **Blazing Speed & Simplicity** — Single `poll()` event loop over display fd, `signalfd(SIGCHLD)`, `timerfd`, and all pane PTY fds (0% idle CPU), byte-budgeted round-robin PTY draining (flooding a hidden tab never stalls typing), 16-byte cache-aligned cells, and O(1) row-ring scrolling.

## Keybindings

| Shortcut | Action |
|---|---|
| `Ctrl+Shift+T` | New tab (inherits active pane CWD) |
| `Ctrl+Shift+W` | Close active pane (or tab / window if last) |
| `Ctrl+Shift+D` | Split pane right (vertical divider) |
| `Ctrl+Shift+E` | Split pane down (horizontal divider) |
| `Ctrl+Shift+Arrows` | Move focus left / right / up / down |
| `Ctrl+Shift+Z` | Toggle pane zoom |
| `Ctrl+Tab` / `Ctrl+Shift+Tab` | Next / previous tab |
| `Alt+1` .. `Alt+9` | Switch directly to tab 1..9 |
| `Ctrl+Shift+]` / `Ctrl+Shift+[` | Increase / decrease background opacity |
| `Ctrl+Shift+=` / `Ctrl+Shift+-` / `Ctrl+Shift+0` | Font scale up / down / reset |
| `Shift+PageUp` / `Shift+PageDown` / Wheel | Scroll through history |

## Building & Testing

Requires the [Kyogre](https://github.com/sharkkhq/kyogre) assembler:

```bash
make                # Build standalone ./rotom binary + verify W^X ELF64 & contracts
make test           # Run all pure-assembly unit tests
make check          # Run kyogre static contract verification across all modules
./rotom             # Launch (auto Wayland -> X11)
./rotom --x11       # Force X11 backend
./rotom --alpha 200 # Launch with custom background opacity (0..255)
./rotom --font /path/to/Mono.ttf # Override default system monospace font (or --font builtin)
```

## Architecture

Strictly acyclic layered module layout in `src/`:

- **Layer 0:** `abi.asm` (shared structs, constants, ELF64 W^X header)
- **Layer 1:** `linux.asm`, `unicode.asm`, `font.asm`, `icons.asm`, `keys.asm`
- **Layer 2:** `ttf.asm`, `screen.asm`, `vt.asm`, `pty.asm`, `layout.asm`
- **Layer 3:** `sysfont.asm`, `wayland.asm`, `x11.asm`, `display.asm`, `paint.asm`
- **Layer 4:** `app.asm`
- **Layer 5:** `main.asm`
