# Bloodsweeper

[![BloodPkg](https://bloodpkg.org/badge/olegpust/bloodsweeper.svg)](https://bloodpkg.org/pkg/olegpust/bloodsweeper/)

A fast, dark-first Windows XP–style Minesweeper written in the [Blood](https://blood-lang.org) programming language (`v0.0.25`, pre-alpha; Windows support is experimental upstream) using Blood's native GPU UI (`pkg/ui`).

<p align="center">
  <img src="assets/demo.gif" alt="Bloodsweeper Beginner 10-mine demo" width="380" />
</p>
<p align="center">
  <em>Beginner (9×9, 10 mines) cleared in 8.166s · <a href="assets/bloodsweeper-demo.mp4">Full 30fps MP4</a> · <a href="https://github.com/olegpust/bloodsweeper/releases/latest">Download (Windows, Linux &amp; macOS)</a></em>
</p>

## Download & Run (Zero Build Dependencies)

Prebuilt releases are on [GitHub Releases](https://github.com/olegpust/bloodsweeper/releases/latest). Downloading and running a release needs **none** of the build dependencies: no Blood, no Clang, no `-dev` headers, and no manual `wgpu-native` install.

| Platform | Download | You need |
|---|---|---|
| **Windows x64** | `bloodsweeper-<version>-windows-x64.zip` | Windows 10/11 x64, an `x86-64-v3` CPU, and a Direct3D 12 driver. Extract it and double-click `bloodsweeper.exe` (no installer, no external DLLs, no console window). The binary is **unsigned**, so Windows SmartScreen may warn on first launch; verify it with `SHA256SUMS` and Sigstore provenance. |
| **Linux x86_64** | `bloodsweeper-<version>-linux-x86_64.tar.gz` | A Wayland or X11 desktop and a Vulkan driver. |
| **Linux arm64** | `bloodsweeper-<version>-linux-arm64.tar.gz` | A Wayland or X11 desktop and a Vulkan driver. |
| **macOS (Apple silicon)** | `bloodsweeper-<version>-macos-arm64.dmg` or `bloodsweeper-<version>-macos-arm64-app.tar.gz` | macOS 15 or newer on an M1 or later. Intel Macs are not supported. The app is **ad-hoc signed and not notarized**, so macOS blocks the first launch until you allow it (see below). |

On Linux, extract and run:

```bash
tar -xzf bloodsweeper-<version>-linux-x86_64.tar.gz
./bloodsweeper-<version>-linux-x86_64/bin/bloodsweeper
```

Each Linux tarball bundles `lib/libwgpu_native.so` (wgpu-native v29), so the only system requirements are a display server (Wayland, or X11 via `DISPLAY`) and a Vulkan driver. On Ubuntu that is `libvulkan1` plus your GPU driver, or `mesa-vulkan-drivers`. The tarball also ships a desktop entry and SVG icon under `share/`. To add Bloodsweeper to your application menu, copy `share/` into `~/.local/share/`. The entry runs `bloodsweeper`, so put `bin/` on your `PATH` or edit `Exec=`.

On macOS, open the `.dmg` and drag `Bloodsweeper.app` onto the `Applications` shortcut. Or extract the tarball and move the app yourself:

```bash
tar -xzf bloodsweeper-<version>-macos-arm64-app.tar.gz
mv bloodsweeper-<version>-macos-arm64-app/Bloodsweeper.app /Applications/
```

Bloodsweeper has no Apple Developer ID, so Gatekeeper says it cannot verify the app. Verify the download first, then open the app once, go to **System Settings > Privacy & Security**, and click **Open Anyway**. Or clear the download flag in Terminal: `xattr -d com.apple.quarantine /Applications/Bloodsweeper.app`. The app uses only frameworks that ship with macOS.

Verify a download against its checksum file and its Sigstore provenance:

| Platform | Checksums |
|---|---|
| Windows | `SHA256SUMS` (compare with `Get-FileHash`) |
| Linux | `sha256sum -c --ignore-missing SHA256SUMS-linux` |
| macOS | `shasum -a 256 --ignore-missing -c SHA256SUMS-macos` |

```bash
gh attestation verify <file> --repo olegpust/bloodsweeper
```

## Highlights
- **Classic Windows XP Minesweeper rules**: Beginner (`9×9`, 10 mines), Intermediate (`16×16`, 40 mines), Expert (`30×16`, 99 mines), Custom (`9×9` to `50×30`), XP first-click mine relocation, optional `?` marks, negative mine counter, and classic win/loss board states.
- **Built for speed**: flat L1-resident byte arrays with zero-allocation iterative BFS (`1.47 µs` Beginner / `10.1 µs` Expert / `37.4 µs` full-board `50×30` flood fill), zero animations (`.Instant` motion), `0.26 ms` median Direct3D 12 GPU submit, and zero external asset I/O.
- **Blood aesthetic**: dark `#0A0A0A` / `#141414` surfaces with Blood crimson `#DC1F3A` and burgundy `#5A2236` accents, dark-mode-tuned 1–8 digit hues, and procedural Blood-styled assets (7-segment LEDs, geometric mines, crimson flags, and 4-state status emblem).
- **Silent personal bests**: auto-saved per preset to `%LOCALAPPDATA%\bloodsweeper\scores.json` on Windows and `$XDG_DATA_HOME/bloodsweeper/scores.json` (defaulting to `$HOME/.local/share/bloodsweeper/scores.json`) on Linux, and `~/Library/Application Support/bloodsweeper/scores.json` on macOS, with an inline `NEW BEST` badge (no blocking modal).

## Speed vs. Classic Minesweeper

Classic Windows XP `winmine.exe` was remarkably lean (~120 KB 32-bit Win32 GDI). Bloodsweeper keeps that zero-bloat spirit in a self-contained **~1.62 MiB** native binary while bringing modern systems speed, HiDPI GPU rendering, and speedrun ergonomics:

| | Windows XP (`winmine.exe`) | Bloodsweeper (`blood v0.0.25`) |
|---|---|---|
| **Engine (reset + first click)** | Fixed 2D array + recursive flood fill | Zero-alloc iterative BFS: **`1.47 µs`** Beg · **`10.1 µs`** Exp · **`37.4 µs`** full `50×30` flood (`3.8 MiB` flat RSS) |
| **Rendering** | CPU GDI `BitBlt` fixed-pixel bitmaps | Native **D3D12** / **Vulkan** / **Metal**, `u64` chunk memoization, **`.Instant`** motion, **`0.26 ms`** median GPU submit, `0` external assets |
| **Timer Precision** | `1s` `WM_TIMER` tick (whole seconds, `1s` min) | Nanosecond clock (`std.perf.now_ns()`), exact **millisecond PBs** (`8.166s`) |
| **Speedrun Flow** | L+R chord only · `F2` restart · blocking PB name modal | **3-way chord** (L+R, Middle, single Left on satisfied numbers) · `R`/`Space`/`F2` restart · `1`/`2`/`3` presets · silent PBs + `NEW BEST` badge |
| **Max Board & Platforms** | `30×24` (`720` cells) · 32-bit Windows only | **`50×30` (`1,500` cells)** · native Windows, Linux & macOS |

*Credit where it's due:* classic `winmine.exe`'s `117 KiB` C core (`832`-byte static grid + lazy neighbor counting) was also sub-microsecond on modern CPUs (`~0.72 µs` Expert reset+click in a faithful C replica, ~10–20 µs in 2001), though its `rand()` rejection sampling spikes 21× on dense boards (`15.2 µs` / ~1,887 draws at `30×24` 668 mines) and per-cell CPU GDI `BitBlt` + `1s` `WM_TIMER` + modal PB dialogs held back real-world speedrunning. See [NOTES.md](NOTES.md) for the full benchmark commands, C replica comparison, and engineering breakdown.

## Controls
- **Left click (release)**: reveal cell (drag off to cancel; shows tense status while held)
- **Right click (press)**: instant flag / `?` toggle
- **Chord**: Left+Right click, Middle click, or Left click on an already-satisfied revealed number (with depressed-neighbor preview while held)
- **`R` / `Space` / `F2`**: instant restart
- **`1` / `2` / `3`**: Beginner / Intermediate / Expert
- **`Escape`**: close Custom or Best Times panel

On macOS, a two-finger click or **Control-click** flags a cell, **`Cmd+R`** restarts, and **`Cmd+W`** or **`Cmd+Q`** quits. A click on a satisfied number chords, so a trackpad needs no second button.

## Architecture
- `engine/` (`bloodsweeper_engine`) — pure game engine, XP ruleset, score persistence, unit/MemFs tests, and benchmarks.
- `app/` (`bloodsweeper`) — native GPU UI (`pkg/ui` + `ui.app`), Blood-styled procedural assets, input/chording, and headless UI tests.
- `CONTRACT.md` — shared interface specification between `engine` and `app`.

## Build & Test from Source

Building needs the Blood toolchain, a C compiler (the Xcode Command Line Tools on macOS) and, on Linux, the wgpu-native headers and library. These are build-time dependencies only. The downloads above need none of them.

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

### Linux (x86_64 or arm64)
The pinned toolchain is Blood `v0.0.25` (`tools/linux-toolchain.env` holds the URLs and SHA-256 digests), Clang 20 (`clang-20`, 19 or newer for C23 `#embed`), `lld`, and [`wgpu-native` v29.0.1.1](https://github.com/gfx-rs/wgpu-native/releases). The Vulkan driver, Wayland/XCB/xkbcommon/FreeType/HarfBuzz/Fontconfig development headers and a system font are needed to build and run the GPU UI.

Ubuntu 24.04 prerequisites:

```bash
sudo apt-get update
sudo apt-get install -y clang-20 lld-20 binutils python3 curl unzip git ca-certificates \
    libwayland-dev libxkbcommon-dev libxcb1-dev libxcb-randr0-dev \
    libfreetype-dev libharfbuzz-dev libfontconfig-dev \
    libvulkan1 mesa-vulkan-drivers fonts-dejavu-core
```

Fetch and SHA-256 verify the pinned Blood and wgpu-native, then install wgpu-native where Blood searches (`/usr/local`):

```bash
TC="$HOME/.cache/bloodsweeper-toolchain"
bash tools/fetch-linux-toolchain.sh --arch x86_64 --dest "$TC"   # or --arch arm64
export PATH="$TC/blood:$PATH"

sudo mkdir -p /usr/local/include /usr/local/lib
sudo cp -a "$TC/wgpu/include/." /usr/local/include/
sudo cp -a "$TC/wgpu/lib/." /usr/local/lib/
sudo ldconfig
```

Build, test, and run:

```bash
bash tools/build-linux.sh --test      # blood pkg fetch, check, lint, test --engine native, release build
./bloodsweeper
```

`tools/build-linux.sh` options: `--blood PATH`, `--clang PATH`, `--wgpu-prefix PATH` (default `/usr/local`), `-o PATH`, `--rpath RPATH`, `--db DIR`, `--test`, `--offline`. It routes Blood's C compile and link through a generated `BLOOD_CC` wrapper that adds the wgpu include and library paths and an rpath.

To build the same self-contained tarball that the releases ship, run `bash tools/package-linux-tarball.sh --arch x86_64` (or `arm64` on an arm64 host). It writes `dist/bloodsweeper-<version>-linux-<arch>.tar.gz` and verifies it. To rerun the whole Linux pipeline in a clean `ubuntu:24.04` container, run `bash tools/verify-linux-docker.sh` (needs Docker).

Notes for Linux:
- `pkg/ui` opens a native Wayland window when `WAYLAND_DISPLAY` is set and falls back to X11 (`DISPLAY`) automatically; both require a working Vulkan driver.
- Blood's `pkg/ui` refuses C headers outside its package root unless they live under a system prefix. Install wgpu-native under `/usr/local` (or another system prefix). A prefix such as `/opt/wgpu` fails `blood test` with "outside package root".
- To smoke-test rendering without a display server (e.g. in CI with `mesa-vulkan-drivers` lavapipe): `VK_DRIVER_FILES=/usr/share/vulkan/icd.d/lvp_icd.json ./bloodsweeper --headless-render out.png --frames 2`.

### macOS (Apple silicon)
Requires macOS 15 or newer on Apple silicon and the Xcode Command Line Tools 16.3 or newer (`xcode-select --install`). Nothing from Homebrew is needed. Fetch and SHA-256 verify the pinned Blood (`tools/macos-toolchain.env` holds the URL and digest), then build, test, and run:

```bash
. tools/macos-toolchain.env
TC="$HOME/.cache/bloodsweeper-toolchain"
mkdir -p "$TC/blood"
curl -fsSL -o "$TC/blood.tar.gz" "$BLOOD_URL_MACOS_ARM64"
echo "$BLOOD_SHA256_MACOS_ARM64  $TC/blood.tar.gz" | shasum -a 256 -c - \
    && tar -xzf "$TC/blood.tar.gz" -C "$TC/blood"
export PATH="$TC/blood:$PATH"

bash tools/build-macos.sh --test      # blood pkg fetch, check, lint, test --engine native, release build
./bloodsweeper
```

`tools/build-macos.sh` options: `--blood PATH`, `-o PATH`, `--db DIR`, `--test`, `--offline`. To build the same `Bloodsweeper.app`, tarball and disk image that the releases ship, run `bash tools/package-macos.sh`. It writes them to `dist/` and verifies them.

## License

Bloodsweeper is licensed under the [MIT License](LICENSE). Release archives include `LICENSE` and `THIRD-PARTY-NOTICES.md` covering Blood (`v0.0.25`) and, on Linux, bundled `wgpu-native`.
