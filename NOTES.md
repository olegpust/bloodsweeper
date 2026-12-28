# Bloodsweeper — Performance & Engineering Notes

Bloodsweeper is a Windows XP–faithful Minesweeper built in [Blood `v0.0.25`](https://blood-lang.org) on top of Blood's native GPU UI (`pkg/ui`). The goal was simple: keep every beloved rule and reflex of classic `winmine.exe`, pair it with a dark-first Blood crimson aesthetic, and eliminate every microsecond of engine, rendering, and UX friction that gets in the way of fast runs.

---

## Bloodsweeper vs. Classic Windows XP Minesweeper (`winmine.exe`)

Classic `winmine.exe` earned its legendary status: it was a tiny, snappy ~120 KB 32-bit Win32 executable with zero bloat. Bloodsweeper respects that bar—trading ~1.5 MiB of static binary size for a self-contained GPU renderer, HiDPI vector graphics, and cross-platform native builds—while pushing speed, precision, and speedrun ergonomics far beyond the 2001 original:

| Dimension | Classic Windows XP (`winmine.exe`) | Bloodsweeper (Blood `v0.0.25`) |
|---|---|---|
| **Binary & Assets** | ~120 KB 32-bit Win32 PE using OS GDI/User32 bitmap resources (Windows-only) | **~1.62 MiB** standalone native binary (incl. embedded `.ico` & GUI subsystem); **0 external image/font/asset files** |
| **Rendering Pipeline** | CPU GDI `BitBlt` fixed-pixel 16×16 bitmaps (blurry under modern HiDPI scaling) | Native **Direct3D 12** (Windows) / **Vulkan via `wgpu`** (Linux), crisp HiDPI procedural vectors, `.Instant` motion (zero animations), **`0.26 ms` median GPU submit** |
| **Idle CPU/GPU Usage** | Event-driven Win32 paint + `1s` `WM_TIMER` | Event-driven `pkg/ui` scene (`0` idle repaints; timer sleeps until exact next second boundary) |
| **Board Generation & Flood Fill** | 2D fixed array + recursive flood fill (fixed max `30×24`) | Flat L1-resident byte arrays + **zero-allocation iterative BFS** (`1.47 µs` Beginner, `10.1 µs` Expert, `37.4 µs` full 1,499-cell flood fill on `50×30`) |
| **Timer Precision** | Coarse `1s` `WM_TIMER` tick (whole seconds only, `1s` minimum) | Monotonic nanosecond clock (`std.perf.now_ns()`), exact **millisecond PBs** (e.g. `8.166s`) |
| **Flagging Latency** | Right mouse-down | Right mouse-down (instant toggle on press, zero release delay) |
| **Chording** | Left + Right simultaneous only | **3-way chording**: Left + Right (either order), Middle-click, **and single Left-click on satisfied numbers** (all with 3×3 neighbor press preview) |
| **Instant Restart & Presets** | `F2` only; menu bar required to change difficulty | `R` / `Space` / `F2` instant reset; `1` / `2` / `3` instant difficulty switching |
| **Personal Bests Flow** | Blocking *"Fastest Mine Sweepers — Enter your name"* modal interrupting runs | Silent auto-saved JSON PBs + inline `#DC1F3A` `NEW BEST` badge (zero modals) |
| **Max Board Size** | `30×24` (`720` cells, max `668` mines) | **`50×30` (`1,500` cells**, 2.08× larger, max `1,499` mines) |
| **Platform Support** | 32-bit Windows only | Native **Windows** (D3D12 + DirectWrite) & **Linux** (Wayland/X11 + Vulkan) |

---

## Verified Benchmarks

Measured on **Windows 11 Pro (`10.0.26300`)**, **Intel Core Ultra 9 275HX** (24 cores), **Blood `0.0.25`** (`#02fef4fd`, `-O3`).

### 1. Engine Throughput (`blood bench engine`)

Command:

```powershell
blood bench engine
```

Raw output:

```text
name                                             median ns/iter  p95 ns/iter  peak RSS
--------------------------------------------------------------------------------------
engine.bench.bench_beginner_reset_first_click            1470.1       1486.4   3.8 MiB
engine.bench.bench_full_flood_50x30                       37383        37541   3.8 MiB
engine.bench.bench_max_custom_reset_first_click           30494        31505   3.8 MiB
engine.bench.bench_reset_first_click                      10077        10320   3.8 MiB
bench: 4 benchmarks (-O3)
```

Translated into human terms:

| Workload | Board Size | Median | p95 | Throughput | Peak RSS |
|---|---|---:|---:|---:|---:|
| Beginner reset + first click | `9×9`, 10 mines (`81` cells) | **1.47 µs** | 1.49 µs | **~680,000 / sec** | 3.8 MiB |
| Expert reset + first click | `30×16`, 99 mines (`480` cells) | **10.08 µs** *(8.22 µs solo)* | 10.32 µs | **~99,200 / sec** | 3.8 MiB |
| Max Custom reset + first click | `50×30`, 300 mines (`1,500` cells) | **30.49 µs** | 31.51 µs | **~32,800 / sec** | 3.8 MiB |
| Full-board flood fill + reset | `50×30`, 1 mine (`~1,499`-cell BFS) | **37.38 µs** | 37.54 µs | **~26,700 / sec** | 3.8 MiB |

Two takeaways stand out:
- **Zero-allocation stability**: Peak RSS stays flat at **3.8 MiB** across every benchmark, regardless of board size or flood-fill depth.
- **~4.6 ns per flooded cell**: Comparing `bench_max_custom_reset_first_click` (`30.5 µs`) against `bench_full_flood_50x30` (`37.4 µs`), expanding nearly all 1,500 cells of a `50×30` board via iterative BFS adds only **~6.9 µs**—less than **0.05%** of a single 60 Hz frame budget (`16,667 µs`).

*(Note: when `bench_reset_first_click` ran solo prior to adding the other benchmarks, it measured `8,222.7 ns` median / `9,358.4 ns` p95 — ~121,600 Expert resets/sec — depending on CPU boost state.)*

### 2. Native GPU Rendering & Cold Startup (`--headless-render`)

Command (run 5 times against the release `bloodsweeper.exe` binary, `1,680,384` bytes):

```powershell
.\bloodsweeper.exe --headless-render out.png --frames 2
```

Raw output (representative run):

```text
ui headless run (Blood + owned D3D12 + DirectWrite R8 atlas):
  last frame: 9 quads, 7 text runs, 555 strokes, 0 images, viewport 304x418@2x
  frames: 2 paint, 0 relayout, 2 rebuild
  GPU submit: n=4 min=63 us p50=258 us p99=411 us max=411 us
```

- **Cold launch to rendered PNG (5 runs)**: `115 ms`, `116 ms`, `117 ms`, `118 ms`, `119 ms` (**117 ms median**—and that includes process launch, D3D12 device init, DirectWrite R8 glyph atlas setup, 2 full GPU frames, GPU readback, and PNG encoding to disk).
- **D3D12 GPU submit latency**: **`258 µs` (`0.26 ms`) median**, **`411 µs` (`0.41 ms`) p99**, **`63 µs` min**—comfortably under 1/10th of a 240 Hz frame (`4.17 ms`).
- **Zero idle repaints**: Re-running with `--frames 100` still produces `frames: 2 paint, 0 relayout, 2 rebuild` because `pkg/ui` only repaints when input or the timer tick invalidates the scene.

### 3. Build & Verification Health

```powershell
blood check                 # ok: check
blood lint                  # ok: 0 lint findings
blood test --engine native  # ok: 67 executed, 67 passed, 0 failed
```

---

## How Fast Was Original Windows XP Minesweeper (`winmine.exe`)?

Short answer: **genuinely, shockingly fast**—its 1990 C core (by Robert Donner & Curt Johnson, compiled to a `119,808`-byte 32-bit Win32 PE in Windows XP) was an L1-cache-resident gem. Giving it fair credit makes the comparison much more interesting.

### Architecture of Classic `winmine.exe`
- **`rgBlk[26][32]` (`832` bytes total)**: a fixed static byte array with a power-of-two stride (`32`) and a `0x10` border sentinel ring around the playable field, eliminating bounds checks inside the 8-neighbor loop.
- **Lazy neighbor counting**: `StartGame` does *not* precompute adjacent counts for the whole board—it clears `rgBlk`, places mines via MSVCRT `rand()` rejection sampling (`while (rgBlk[y][x] & 0x80)`), and computes `CountBombs` on demand only for cells revealed during play.
- **Recursive `StepBox` + per-cell GDI `BitBlt`**: clicking a zero recursively expands neighbors and repaints tiles via synchronous Win32 GDI `BitBlt` calls from a 16×16 sprite strip.

### Faithful C Replica Benchmark on This Exact Machine
To compare apples-to-apples, we compiled a faithful C replica of `winmine.exe`'s exact core (`rgBlk[26][32]` + `0x10` sentinels + rejection sampling + XP top-left first-click relocation + lazy `CountBombs` + recursive `StepBox`) with `clang 23.1.7 -O3` on the same **Intel Core Ultra 9 275HX** (testing both real CRT `rand()` calls like `winmine.exe`'s `msvcrt!rand` import, and an inlined MSVCRT LCG ceiling):

| Workload | Classic `winmine` C Replica (`-O3`, CRT `rand()`) | Classic `winmine` C Replica (`-O3`, inlined LCG) | Bloodsweeper (`blood bench`, `-O3`) | Est. 2001 XP Era (~1 GHz PIII / early P4)* |
|---|---:|---:|---:|---:|
| **Beginner** (`9×9`, 10 mines) reset + 1st click | **0.21 µs** (`212.6 ns`, ~10.6 draws) | 0.19 µs (`185.3 ns`) | **1.47 µs** | ~2–5 µs (engine only) |
| **Expert** (`30×16`, 99 mines) reset + 1st click | **0.72 µs** (`715.4 ns`, ~110.7 draws) | 0.56 µs (`556.0 ns`) | **10.08 µs** *(8.22 µs solo)* | ~7–18 µs (engine only) |
| **XP Max Dense** (`30×24`, 668 mines, 92.8% full) | **15.23 µs** (`15,226 ns`, **~1,887 draws**) | 10.75 µs (`10,747 ns`) | — *(Bloodsweeper `50×30`, 300 mines: **30.49 µs**)* | ~150–380 µs (engine only) |
| **Full-Board Flood Fill** (`1` mine) | **6.82 µs** (`30×24`, ~719 cells = ~9.5 ns/cell) | 6.94 µs | **~6.9 µs** flood delta on `50×30` (~1,499 cells = **~4.6 ns/cell**; `37.38 µs` incl. reset) | ~70–170 µs (engine) + **ms-scale GDI `BitBlt`** |

*\*2001 XP estimates scale the measured CRT `rand()` C replica by ~10–25× to account for ~1–1.5 GHz single-core Pentium III / early Pentium 4 clock + IPC relative to a 5.4 GHz Core Ultra 9 275HX (logic only; GDI rendering was separate).*

### What This Comparison Actually Shows
1. **Why `winmine.exe`'s reset was so fast on Beginner/Expert**: Clearing 832 static bytes and drawing ~111 random coordinates without precomputing all 480 adjacency counts takes under a microsecond on modern silicon (and only ~10–20 µs even in 2001!). Bloodsweeper eagerly precomputes `adj` across the entire board on reset, trading ~8 µs upfront for O(1) adjacency reads during flood fill and chording.
2. **Where `winmine.exe`'s algorithm breaks down**: Rejection sampling degrades super-linearly as mine density approaches 100%. At XP's `30×24` / `668`-mine limit (92.8% occupancy), `winmine.exe` wastes **~1,887 coordinate draws (~3,774 `rand()` calls)** per reset—21× slower than Expert. Bloodsweeper's partial Fisher-Yates shuffle is strictly $O(N)$ regardless of mine density (even at `1,499` mines on `50×30`), and its iterative BFS never risks stack overflow.
3. **Where 2001 `winmine.exe` actually spent time**: Not in the C engine, but in **synchronous CPU Win32 GDI `BitBlt`**—issuing dozens or hundreds of individual 16×16 tile blits during a big flood fill (producing visible ripple on older PCI/AGP framebuffers, and blurry bitmap upscaling on modern HiDPI displays). Bloodsweeper batches memoized vector chunks into a single **0.26 ms** D3D12/Vulkan GPU submit.
4. **End-to-end human speed**: On modern hardware, *both* engines finish in `< 0.04 ms`—hundreds of times faster than a single 60 Hz frame (`16.67 ms`). The speed advantage you actually **feel** in Bloodsweeper comes from **speedrun UX**: single-left-click chording, `R`/`Space`/`F2` instant resets, `1`/`2`/`3` difficulty hotkeys, millisecond PB precision (vs `WM_TIMER`'s `1s` ticks), and silent JSON score saving with zero blocking modal dialogs.

---

## Why Bloodsweeper Is So Fast: Under the Hood

### 1. Flat L1-Resident Byte Arrays & Zero-Allocation Scratch Queue (`engine/engine.blood`)
Instead of allocating a grid of boxed tile structs or heap-backed 2D vectors, `Game` stores three flat row-major byte arrays (`mines: Vec<u8>`, `adj: Vec<u8>`, `state: Vec<u8>`) plus one pre-allocated `queue: Vec<u32>`:

- Total board memory is **3 bytes per cell**: `243 bytes` for Beginner (`9×9`), `1,440 bytes` for Expert (`30×16`), and `4,500 bytes` for Max Custom (`50×30`). The entire active board fits inside L1 data cache.
- `queue` is reused for **both** the SplitMix64 partial Fisher-Yates mine shuffle (`place_mines`) **and** the iterative zero-cell BFS flood fill (`flood_reveal`).
- `Game.reset` clears length without freeing capacity (`clear()` + push into existing allocation), so hitting `R` / `Space` / `F2` or opening a massive zero region performs **zero heap allocations** and cannot overflow the call stack.

### 2. Bit-Packed `u64` Chunk Memoization (`app/view.blood`, `app/assets.blood`)
Rather than rebuilding draw commands for all `1,500` tiles on every mouse hover or click, `draw_board` slices each row into chunks of `CHUNK = 10` tiles and packs the entire visual state of a 10-tile strip into a single **`u64` stamp**:

- `10 × 5` bits = 50 bits for the 10 `Tile` codes (`Raised`, `Pressed`, `Flag`, `Question`, `QuestionPressed`, `Number(0..8)`, `Mine`, `Exploded`, `WrongFlag`)
- 4 bits for the chunk's tile count (`1..=10`)
- Upper bits for `tile_px`

Each chunk is wrapped in `v.memo_prefixed(...)`. When you click or flag a cell, only the affected 10-tile strip(s) change their `u64` key; the rest of the board is skipped without re-issuing strokes.

### 3. Procedural Zero-I/O Vector Assets (`app/assets.blood`)
Every visual element—the tapered 7-segment `#DC1F3A` LED counters (`-99..=999`), bar-constructed 1–8 numerals, geometric mines, crimson pennant flags, wrong-flag crosses, and 4-state octagonal status emblem (`Idle`, `Tense`, `Victory`, `Dead`)—is drawn directly via `pkg/ui` vector primitives. That means:
- **`0 images`** loaded from disk at startup (confirmed by `--headless-render`: `0 images`).
- Pixel-crisp geometry at 1×, 2×, or any HiDPI scale factor.

### 4. `.Instant` Motion & Exact-Boundary Timer Scheduling (`app/main.blood`, `app/state.blood`)
- The window opens with `ui.app.WindowSpec { kind, motion: .Instant, capacity: 512 }`—no fade-ins, no tile-flip animations, no spring physics delaying feedback.
- While playing, `schedule_tick` computes `wait_ms = 1000 - s.game.elapsed_ms(s.now_ns) % 1000` and schedules a single wakeup at the exact next whole-second boundary, keeping the 3-digit LED timer locked to the nanosecond clock with zero polling loop.

### 5. Speedrun-Grade Input & Zero-Modal Persistence (`app/state.blood`, `engine/scores.blood`)
- **Instant flagging**: `press()` calls `toggle_flag` on right mouse-down rather than waiting for release.
- **3-way chording**: `press()` pairs simultaneous Left+Right presses in either order (via `Dropped` timestamp matching so neither click accidentally toggles a flag), supports Middle-click, and `release()` lets a single Left-click chord any satisfied revealed number.
- **No momentum-killing dialogs**: Winning a standard preset updates `BestTimes` in memory, writes JSON quietly (`%LOCALAPPDATA%\bloodsweeper\scores.json` on Windows, `$XDG_DATA_HOME/bloodsweeper/scores.json` or `~/.local/share/bloodsweeper/scores.json` on Linux), and displays the millisecond clear time plus an inline crimson `NEW BEST` badge—ready for `Space` to start the next run immediately.
