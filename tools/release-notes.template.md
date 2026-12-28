# Bloodsweeper {{VERSION}}

Fast, dark-first Windows XP-style Minesweeper written in Blood `{{BLOOD_VERSION}}`.

Prebuilt binaries are ready to run — no installer, no Blood toolchain, and no manual dependency setup required:
- **Windows x64**: Download `{{ZIP_NAME}}`, extract it, and double-click **`bloodsweeper.exe`**.
- **Linux (`x86_64` / `arm64`)**: Download `bloodsweeper-{{VERSION}}-linux-<arch>.tar.gz`, extract it, and run **`./bin/bloodsweeper`** (`lib/libwgpu_native.so` is bundled inside the tarball).

## Highlights

- **MIT licensed + full third-party notices**: Added repository `LICENSE` and bundled `LICENSE` + `THIRD-PARTY-NOTICES.md` across both Windows and Linux release archives.
- **No-console Windows GUI binary**: Native Direct3D 12 `bloodsweeper.exe` (`IMAGE_SUBSYSTEM_WINDOWS_GUI`) with embedded Blood sea-mine icon and PE `VERSIONINFO` — double-click and play with zero console window.
- **Self-contained Linux tarballs (`x86_64` & `arm64`)**: Bundled `lib/libwgpu_native.so` via `$ORIGIN/../lib` RUNPATH plus Freedesktop `.desktop` entry and SVG icon.
- **Classic Windows XP Minesweeper rules & speed**: Beginner, Intermediate, Expert, and Custom (`9×9`–`50×30`), zero-allocation iterative BFS (`1.47 µs` Beginner / `10.1 µs` Expert), 3-way chording, `R`/`Space`/`F2` instant restart, and silent millisecond personal bests.

## Download & Run

| File | Purpose |
|---|---|
| `{{ZIP_NAME}}` | Standalone Windows x64 `bloodsweeper.exe`, `README.md`, `LICENSE`, and `THIRD-PARTY-NOTICES.md` |
| `SHA256SUMS` | SHA-256 checksum for the Windows archive |
| `{{ZIP_NAME}}.sigstore.json` | Build provenance attestation for Windows (Sigstore) |
| `bloodsweeper-{{VERSION}}-linux-x86_64.tar.gz` | Self-contained Linux x86_64 archive (`bin/bloodsweeper`, bundled `lib/libwgpu_native.so`, `.desktop`, `.svg`, `README.md`, `LICENSE`, `THIRD-PARTY-NOTICES.md`) |
| `bloodsweeper-{{VERSION}}-linux-arm64.tar.gz` | Self-contained Linux arm64 archive (`bin/bloodsweeper`, bundled `lib/libwgpu_native.so`, `.desktop`, `.svg`, `README.md`, `LICENSE`, `THIRD-PARTY-NOTICES.md`) |
| `SHA256SUMS-linux` | SHA-256 checksums for the Linux archives |
| `bloodsweeper-{{VERSION}}-linux-*.tar.gz.sigstore.json` | Build provenance attestations for Linux (Sigstore) |

## Requirements

- **Windows x64**: Windows 10 or 11 (64-bit), CPU with `x86-64-v3` (AVX2/BMI2/FMA; ~2013+ Intel Haswell / AMD Excavator+), and a Direct3D 12 GPU/driver. The `.exe` is **unsigned**, so Windows SmartScreen may warn on first launch.
- **Linux (`x86_64` / `arm64`)**: glibc Linux with a Wayland or X11 session and a Vulkan driver (`libwgpu_native.so` is bundled inside the tarball).

## Verify the download

### Windows (PowerShell)

```powershell
$zip = '{{ZIP_NAME}}'
$expected = ((Get-Content .\SHA256SUMS | Where-Object { $_ -like "*$zip" }) -split '\s+')[0]
$actual = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant()
if ($actual -eq $expected) { "OK  $zip" } else { "MISMATCH  $zip" }
```

Expected SHA-256 for `{{ZIP_NAME}}`: `{{ZIP_SHA256}}`

### Linux

```bash
sha256sum -c --ignore-missing SHA256SUMS-linux
```

### Sigstore provenance (optional, via GitHub CLI)

```bash
gh attestation verify <downloaded-archive> --repo olegpust/bloodsweeper
```
