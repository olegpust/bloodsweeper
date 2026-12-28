# Bloodsweeper — Shared Architecture & Interface Contract

## Project Goal
**Bloodsweeper** is a classic Windows XP–style Minesweeper written in **Blood (`v0.0.25`)** using Blood's native GPU UI (`pkg/ui`), styled in Blood's dark-first crimson aesthetic, and engineered to be **extremely quick** (instant cold launch, zero animations, zero-allocation flood-fill, right mouse-down flagging, 3-way chording, single-key instant restart).

## Workspace Layout (`D:\bloodsweeper`)
- `engine/` (`bloodsweeper_engine`) — Pure game engine, XP ruleset, flat cache-friendly board, score persistence, unit/property tests & performance benchmark. **Owned by DeepSeek V4.1.**
- `app/` (`bloodsweeper`) — Native GPU UI (`pkg/ui` + `ui.app`), Blood-styled procedural assets, input/chording, HUD, dialogs, headless UI tests. **Owned by Claude Opus 5.6.**

**Strict ownership rule:**
- DeepSeek V4.1 edits ONLY files inside `D:\bloodsweeper\engine\`.
- Claude Opus 5.6 edits ONLY files inside `D:\bloodsweeper\app\`.
- Neither agent modifies `workspace.blood` or the other agent's package unless explicitly instructed. Both agents code against the exact public API contract below.

---

## Blood v0.0.25 Toolchain Notes
- `blood.exe` is at `%LOCALAPPDATA%\Programs\Blood\bin\blood.exe` (also on user `PATH`).
- Full Blood skill & syntax guide: `%LOCALAPPDATA%\Programs\Blood\share\blood\skill\SKILL.md`
- Built-in guides: `blood guide`, `blood guide std`, `blood guide ui`, `blood guide testing`.
- Inner loop: `blood check` and `blood test` (use `--engine vm` if native linker is still installing).

---

## Public API Contract (`bloodsweeper_engine`)

### `namespace engine` (`engine/engine.blood`)
- `@derive(Copy, Eq, Show) pub enum Preset { Beginner, Intermediate, Expert, Custom }`
- `@derive(Copy, Eq, Show) pub struct Config`:
  - `pub width: u32` (`9..=50`)
  - `pub height: u32` (`9..=30`)
  - `pub mines: u32` (`1..=(width * height - 1)`)
  - `pub preset: Preset`
  - `pub marks_enabled: bool = false`
  - Constructors:
    - `pub fn Config.beginner() -> Config` (`9x9`, `10` mines)
    - `pub fn Config.intermediate() -> Config` (`16x16`, `40` mines)
    - `pub fn Config.expert() -> Config` (`30x16`, `99` mines)
    - `pub fn Config.custom(width: u32, height: u32, mines: u32) -> Config` (clamped safely to `w in 9..=50`, `h in 9..=30`, `mines in 1..=(w*h - 1)`)
- `@derive(Copy, Eq, Show) pub enum GameStatus { Ready, Playing, Won, Lost }`
- `@derive(Copy, Eq, Show) pub enum CellView`:
  - `Hidden`
  - `Flagged`
  - `Question`
  - `Revealed { adjacent: u8 }` (`0..=8`)
  - `Mine` (unflagged mine revealed on loss)
  - `ExplodedMine` (the clicked mine that caused loss)
  - `WrongFlag` (wrongly placed flag revealed on loss)
- `pub struct Game`:
  - `pub fn Game.new(cfg: Config, seed: u64) -> Game`
  - `pub fn Game.reset(mut g: Game, seed: u64)` (reuses internal buffers; instant zero-alloc reset)
  - `pub fn Game.reconfigure(mut g: Game, cfg: Config, seed: u64)`
  - `pub fn Game.set_marks_enabled(mut g: Game, enabled: bool)` (if `false`, clears any existing `?` marks back to `Hidden`)
  - `pub fn Game.config(g: Game) -> Config`
  - `pub fn Game.width(g: Game) -> u32`
  - `pub fn Game.height(g: Game) -> u32`
  - `pub fn Game.status(g: Game) -> GameStatus`
  - `pub fn Game.mines_remaining(g: Game) -> i32` (`mines - flags`, can go negative; snaps to `0` on `Won`)
  - `pub fn Game.elapsed_ms(g: Game, now_ns: u64) -> u64` (`0` when `Ready`, live elapsed ms when `Playing`, frozen final ms when `Won`/`Lost`)
  - `pub fn Game.elapsed_secs_display(g: Game, now_ns: u64) -> u32` (`0..=999` clamped whole seconds)
  - `pub fn Game.cell_view(g: Game, x: u32, y: u32) -> CellView`
  - `pub fn Game.cell_view_idx(g: Game, idx: u64) -> CellView`
  - `pub fn Game.reveal(mut g: Game, x: u32, y: u32, now_ns: u64) -> bool`
    - Classic Windows XP safe first-click relocation: mines are placed deterministically from `seed`; if click 1 lands on a mine, relocate that mine to the first empty cell scanning row-by-row from `(0, 0)` and update neighbor counts.
    - Starts timer at `now_ns` on first click (`Ready -> Playing`).
    - Iterative zero-allocation flood-fill when `adjacent == 0` (uses pre-allocated queue buffer inside `Game`).
    - Ignores clicks on `Flagged` or already `Revealed` cells (and ignores clicks when `Won`/`Lost`).
    - Note: clicking a `?` (`Question`) cell DOES reveal it (just like Windows XP).
    - On win (all non-mine cells revealed): auto-flags all remaining unflagged mines, freezes `final_elapsed_ms`, transitions to `Won`.
    - On loss (mine revealed): records detonated cell index, freezes `final_elapsed_ms`, transitions to `Lost`.
  - `pub fn Game.toggle_flag(mut g: Game, x: u32, y: u32) -> bool`
    - Cycles `Hidden -> Flagged -> Hidden` (or `Hidden -> Flagged -> Question -> Hidden` when `marks_enabled`).
    - No-op on revealed cells or when `Won`/`Lost`.
  - `pub fn Game.can_chord(g: Game, x: u32, y: u32) -> bool`
    - True iff `Playing`, cell `(x, y)` is revealed with `adjacent > 0`, and adjacent `Flagged` count == `adjacent`.
  - `pub fn Game.chord(mut g: Game, x: u32, y: u32, now_ns: u64) -> bool`
    - If `can_chord`, reveals all adjacent unrevealed non-flagged neighbors (including `?` marks). Can trigger flood-fill, `Won`, or `Lost` (if a neighbor is an unflagged mine).
  - `pub fn Game.is_chord_preview_neighbor(g: Game, cx: u32, cy: u32, x: u32, y: u32) -> bool`
    - True iff `(x, y)` is in the 3x3 neighborhood of `(cx, cy)` and is unrevealed & unflagged (`Hidden` or `Question`).

### `namespace engine.scores` (`engine/scores.blood`)
- `@derive(Copy, Eq, Show, std.Json) pub struct BestTimes`:
  - `pub beginner_ms: Option<u64> = .None`
  - `pub intermediate_ms: Option<u64> = .None`
  - `pub expert_ms: Option<u64> = .None`
- `pub fn BestTimes.get(s: BestTimes, preset: engine.Preset) -> Option<u64>`
- `pub fn BestTimes.record(mut s: BestTimes, preset: engine.Preset, elapsed_ms: u64) -> bool` (returns `true` on new PB for Beginner/Intermediate/Expert; `false` for Custom or slower/equal)
- `pub fn BestTimes.reset(mut s: BestTimes)`
- `pub fn default_scores_path() -> str needs { std.sys.Env }` (`%LOCALAPPDATA%\bloodsweeper\scores.json`)
- `pub fn load_scores(path: str) -> BestTimes needs { std.sys.Fs }`
- `pub fn save_scores(path: str, scores: BestTimes) needs { std.sys.Fs } fails { std.sys.IoError }`
- `pub fn format_time_ms(ms: u64) -> str`

---

## Visual & UX Spec (`app/`)
- **Blood Dark-First Palette**:
  - Canvas background: `#0A0A0A`
  - Panel / header surface: `#141414`
  - Raised unrevealed tile: `#1C1C1C` (subtle top/left highlight `#2A2A2A`, bottom/right shadow `#0E0E0E`)
  - Sunken revealed tile: `#0F0F0F`
  - Grid / outline borders: `#262626`
  - Primary Blood Crimson: `#DC1F3A` (LED digits, flags, detonated mine fill, `3`, active pills, `NEW BEST` badge, status accents)
  - Secondary Deep Burgundy: `#5A2236` (subtle hover/active containers, badges)
  - Muted text: `#8A8A8A` / `#686868`
- **Numbers 1–8** (dark-mode-tuned classic hues for instant speed-reading):
  - `1`: Crisp Blue `#4DA3FF`
  - `2`: Emerald `#3DD68C`
  - `3`: Blood Crimson `#DC1F3A`
  - `4`: Indigo/Violet `#8E7BFF`
  - `5`: Warm Amber/Rust `#E86F51`
  - `6`: Cyan/Teal `#2ED1C8`
  - `7`: Bright Silver `#E6E6E6`
  - `8`: Muted Gray `#8A8A8A`
- **Custom Blood-Styled Procedural Assets** (rendered directly via `pkg/ui` canvas/primitives — NO external images, NO emoji):
  - Razor-sharp 7-segment `#DC1F3A` LED digits (3-digit mine counter supporting `-99..999`, 3-digit `000..999` timer)
  - Sleek Blood-styled geometric mine, Blood-crimson flag, crossed wrong-flag marker, `?` mark
  - Sleek Blood-styled geometric status/reset emblem with 4 states: Idle, Tense (`:o` while mouse pressed), Victory (crimson visor/sunglasses), Dead (`X_X` crimson)
- **Layout**:
  - Auto-sized tight window around the board (no scrollbars)
  - Compact single-row top bar: `Beg` | `Int` | `Exp` | `Custom` · `?` toggle · `Best`
  - Classic 3-part LED header: mine counter (left) | status/reset button (center) | seconds timer (right)
  - Subtle inline status strip on win showing exact millisecond time + `NEW BEST` badge in `#DC1F3A` (no blocking modal!)
  - Lightweight inline/overlay panels for `Custom` (width 9–50, height 9–30, mines) and `Best` (personal bests + Reset Scores)
- **Controls**:
  - Right mouse-down: instant flag toggle
  - Left mouse-up: reveal (with depressed-cell + `:o` status preview while held; drag-off cancels)
  - Chording: Left+Right simultaneous, Middle-click, AND single Left-click on an already-satisfied revealed number (with depressed-neighbor preview while held)
  - Hotkeys: `R` / `Space` / `F2` instant reset; `1` / `2` / `3` preset switch
