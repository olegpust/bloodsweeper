# Bloodsweeper {{VERSION}}

Fast, dark-first Windows XP-style Minesweeper written in Blood `{{BLOOD_VERSION}}`.

## Highlights

- Classic Windows XP rules: Beginner, Intermediate, Expert and Custom boards, first-click mine relocation, optional `?` marks, and classic win/loss states.
- Fast engine: zero-allocation flood fill and reset, with the whole board kept in flat byte arrays.
- Native GPU rendering (Direct3D 12) with procedural Blood-styled assets and no external image files.
- Personal bests saved silently per preset, with an inline `NEW BEST` badge and no blocking dialogs.

## Download

| File | Purpose |
|---|---|
| `{{ZIP_NAME}}` | `bloodsweeper.exe` and `README.md` for Windows x64 |
| `SHA256SUMS` | SHA-256 checksums for the archive |
| `{{ZIP_NAME}}.sigstore.json` | Build provenance attestation (Sigstore) |

## Requirements

- Windows 10 or 11, 64-bit.
- CPU with the `x86-64-v3` feature level (AVX2, BMI2, FMA and related extensions; roughly Intel Haswell (2013) and later, or AMD Excavator / Zen and later). Blood's Windows x64 builds target this level, and it is experimental in Blood `0.x`.
- Direct3D 12 capable GPU and driver. Use `--headless-render` to smoke-test without a display.

## Notice

This binary is **unsigned**: it carries no Authenticode signature, so Windows SmartScreen may warn on first launch. Verify the download with `SHA256SUMS` and the Sigstore attestation before running it.

## Verify the download (PowerShell)

```powershell
$zip = '{{ZIP_NAME}}'
$expected = ((Get-Content .\SHA256SUMS | Where-Object { $_ -like "*$zip" }) -split '\s+')[0]
$actual = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant()
if ($actual -eq $expected) { "OK  $zip" } else { "MISMATCH  $zip" }
```

Expected SHA-256 for `{{ZIP_NAME}}`: `{{ZIP_SHA256}}`

Optional provenance check with the GitHub CLI (replace `OWNER/REPO`):

```powershell
gh attestation verify .\{{ZIP_NAME}} --repo OWNER/REPO
```
