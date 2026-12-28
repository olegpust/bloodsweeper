# Bloodsweeper

A fast, dark-first Windows XP–style Minesweeper written in the [Blood](https://blood-lang.org) programming language (`v0.0.25`) using Blood's native GPU UI (`pkg/ui`).

<p align="center">
  <img src="assets/demo.gif" alt="Bloodsweeper Beginner 10-mine demo" width="380" />
</p>
<p align="center">
  <em>Beginner (9×9, 10 mines) cleared in 8.166s · <a href="assets/bloodsweeper-demo.mp4">Full 30fps MP4</a> · <a href="https://github.com/olegpust/bloodsweeper/releases/latest">Download Windows <code>bloodsweeper.exe</code></a></em>
</p>

## Download (Windows x64)

Grab the latest standalone **`bloodsweeper.exe`** from [GitHub Releases](https://github.com/olegpust/bloodsweeper/releases/latest) — download `bloodsweeper-<version>-windows-x64.zip`, extract it, and double-click `bloodsweeper.exe` (no installer, no external DLLs, and no Blood toolchain required; Windows 10/11 x64 with `x86-64-v3` + Direct3D 12; unsigned binary verified via `SHA256SUMS` and Sigstore provenance).

## Highlights
- **Classic Windows XP Minesweeper rules**: Beginner (`9×9`, 10 mines), Intermediate (`16×16`, 40 mines), Expert (`30×16`, 99 mines), Custom (`9×9` to `50×30`), XP first-click mine relocation, optional `?` marks, negative mine counter, and classic win/loss board states.
- **Built for speed**: flat L1-resident byte arrays with zero-allocation iterative BFS (`1.47 µs` Beginner / `10.1 µs` Expert / `37.4 µs` full-board `50×30` flood fill), zero animations (`.Instant` motion), `0.26 ms` median Direct3D 12 GPU submit, and zero external asset I/O.
- **Blood aesthetic**: dark `#0A0A0A` / `#141414` surfaces with Blood crimson `#DC1F3A` and burgundy `#5A2236` accents, dark-mode-tuned 1–8 digit hues, and procedural Blood-styled assets (7-segment LEDs, geometric mines, crimson flags, and 4-state status emblem).
- **Silent personal bests**: auto-saved per preset to `%LOCALAPPDATA%\bloodsweeper\scores.json` on Windows and `$XDG_DATA_HOME/bloodsweeper/scores.json` (defaulting to `$HOME/.local/share/bloodsweeper/scores.json`) on Linux, with an inline `NEW BEST` badge (no blocking modal).

## Speed vs. Classic Minesweeper

Classic Windows XP `winmine.exe` was remarkably lean (~120 KB 32-bit Win32 GDI). Bloodsweeper keeps that zero-bloat spirit in a self-contained **1.60 MiB** native binary while bringing modern systems speed, HiDPI GPU rendering, and speedrun ergonomics:

| | Windows XP (`winmine.exe`) | Bloodsweeper (`blood v0.0.25`) |
|---|---|---|
| **Engine (reset + first click)** | Fixed 2D array + recursive flood fill | Zero-alloc iterative BFS: **`1.47 µs`** Beg · **`10.1 µs`** Exp · **`37.4 µs`** full `50×30` flood (`3.8 MiB` flat RSS) |
| **Rendering** | CPU GDI `BitBlt` fixed-pixel bitmaps | Native **D3D12** / **Vulkan**, `u64` chunk memoization, **`.Instant`** motion, **`0.26 ms`** median GPU submit, `0` external assets |
| **Timer Precision** | `1s` `WM_TIMER` tick (whole seconds, `1s` min) | Nanosecond clock (`std.perf.now_ns()`), exact **millisecond PBs** (`8.166s`) |
| **Speedrun Flow** | L+R chord only · `F2` restart · blocking PB name modal | **3-way chord** (L+R, Middle, single Left on satisfied numbers) · `R`/`Space`/`F2` restart · `1`/`2`/`3` presets · silent PBs + `NEW BEST` badge |
| **Max Board & Platforms** | `30×24` (`720` cells) · 32-bit Windows only | **`50×30` (`1,500` cells)** · native Windows & Linux |

*Credit where it's due:* classic `winmine.exe`'s `117 KiB` C core (`832`-byte static grid + lazy neighbor counting) was also sub-microsecond on modern CPUs (`~0.72 µs` Expert reset+click in a faithful C replica, ~10–20 µs in 2001), though its `rand()` rejection sampling spikes 21× on dense boards (`15.2 µs` / ~1,887 draws at `30×24` 668 mines) and per-cell CPU GDI `BitBlt` + `1s` `WM_TIMER` + modal PB dialogs held back real-world speedrunning. See [NOTES.md](NOTES.md) for the full benchmark commands, C replica comparison, and engineering breakdown.

## Controls
- **Left click (release)**: reveal cell (drag off to cancel; shows tense status while held)
- **Right click (press)**: instant flag / `?` toggle
- **Chord**: Left+Right click, Middle click, or Left click on an already-satisfied revealed number (with depressed-neighbor preview while held)
- **`R` / `Space` / `F2`**: instant restart
- **`1` / `2` / `3`**: Beginner / Intermediate / Expert
- **`Escape`**: close Custom or Best Times panel

## Architecture
- `engine/` (`bloodsweeper_engine`) — pure game engine, XP ruleset, score persistence, unit/MemFs tests, and benchmarks.
- `app/` (`bloodsweeper`) — native GPU UI (`pkg/ui` + `ui.app`), Blood-styled procedural assets, input/chording, and headless UI tests.
- `CONTRACT.md` — shared interface specification between `engine` and `app`.

## Build & Test

### Windows
Requires Blood `v0.0.25` with LLVM (`clang`/`lld-link`) and MSVC C++ Build Tools + Windows SDK:

```powershell
blood pkg fetch
blood check
blood lint
blood test --engine native
blood bench engine
blood build bloodsweeper.main -o bloodsweeper.exe
.\bloodsweeper.exe
```

### Linux (x86_64)
Requires Blood `v0.0.25` (`blood-0.0.25-linux-x86_64.tar.gz`), Clang 19+ (for C23 `#embed`), `lld`, a Vulkan driver (`libvulkan1` + your GPU driver or `mesa-vulkan-drivers`), Wayland/XCB/xkbcommon/FreeType/HarfBuzz/Fontconfig development headers, a system font (e.g. `fonts-dejavu-core` on minimal installs), and [`wgpu-native` v29](https://github.com/gfx-rs/wgpu-native/releases) (`webgpu/webgpu.h`, `webgpu/wgpu.h`, and `libwgpu_native.so`).

Ubuntu 24.04 prerequisites:

```bash
sudo apt-get update
sudo apt-get install -y \
    clang-20 lld pkg-config git curl unzip \
    libwayland-dev libxkbcommon-dev libxcb1-dev libxcb-randr0-dev \
    libfreetype-dev libharfbuzz-dev libfontconfig-dev \
    libvulkan1 mesa-vulkan-drivers fonts-dejavu-core
sudo ln -sf /usr/bin/clang-20 /usr/local/bin/clang

# Install wgpu-native v29 into /usr/local (Blood's pkg/ui searches /usr/local by default)
curl -fsSL https://github.com/gfx-rs/wgpu-native/releases/download/v29.0.1.1/wgpu-linux-x86_64-release.zip -o /tmp/wgpu.zip
unzip -q /tmp/wgpu.zip -d /tmp/wgpu
sudo mkdir -p /usr/local/include/webgpu /usr/local/lib
sudo cp -r /tmp/wgpu/include/webgpu/* /usr/local/include/webgpu/
sudo cp /tmp/wgpu/lib/libwgpu_native.so /usr/local/lib/
sudo ldconfig
```

Build, test, and run:

```bash
blood pkg fetch
blood check
blood lint
blood test --engine native
blood bench engine
blood build bloodsweeper.main -o bloodsweeper
./bloodsweeper
```

Notes for Linux:
- `pkg/ui` opens a native Wayland window when `WAYLAND_DISPLAY` is set and falls back to X11 (`DISPLAY`) automatically; both require a working Vulkan driver.
- If `wgpu-native` is installed outside `/usr/local`, pass a Clang wrapper via `BLOOD_CC` with `-DUI_LINUX_HAS_WGPU=1 -I<prefix>/include -L<prefix>/lib -Wl,-rpath,<prefix>/lib`.
- To smoke-test rendering without a display server (e.g. in CI with `mesa-vulkan-drivers` lavapipe): `./bloodsweeper --headless-render out.png --frames 2`.
