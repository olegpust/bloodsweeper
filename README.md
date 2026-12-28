# Bloodsweeper

A fast, dark-first Windows XP–style Minesweeper written in the [Blood](https://blood-lang.org) programming language (`v0.0.25`) using Blood's native GPU UI (`pkg/ui`).

## Highlights
- **Classic Windows XP Minesweeper rules**: Beginner (`9×9`, 10 mines), Intermediate (`16×16`, 40 mines), Expert (`30×16`, 99 mines), Custom (`9×9` to `50×30`), XP first-click mine relocation, optional `?` marks, negative mine counter, and classic win/loss board states.
- **Built for speed**: zero-allocation iterative flood-fill (~8.3 µs median Expert reset + first click), zero animations (`.Instant` motion), ~0.95 ms redraws on a 50×30 board, and zero external asset I/O.
- **Blood aesthetic**: dark `#0A0A0A` / `#141414` surfaces with Blood crimson `#DC1F3A` and burgundy `#5A2236` accents, dark-mode-tuned 1–8 digit hues, and procedural Blood-styled assets (7-segment LEDs, geometric mines, crimson flags, and 4-state status emblem).
- **Silent personal bests**: auto-saved per preset to `%LOCALAPPDATA%\bloodsweeper\scores.json` with an inline `NEW BEST` badge (no blocking modal).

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
Requires Blood `v0.0.25` (with LLVM `clang`/`lld-link` and MSVC C++ Build Tools + Windows SDK on Windows):

```powershell
blood check
blood lint
blood test --engine native
blood bench engine
blood build bloodsweeper.main -o bloodsweeper.exe
.\bloodsweeper.exe
```
