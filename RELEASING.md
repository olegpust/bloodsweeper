# Releasing Bloodsweeper (Windows x64)

Bloodsweeper is built with Blood `0.0.25` and released from this repository. Windows x64 is the only target today. The release model follows [`cyriltovena/leech`](https://github.com/cyriltovena/leech/releases), which ships Blood `0.0.25` Windows builds (`v0.1.9`–`v0.1.11`).

Authoritative pieces:

| Concern | File |
|---|---|
| Release gates (fail-closed) | [`tools/package-windows.ps1`](tools/package-windows.ps1) |
| CI and release workflow | [`.github/workflows/windows-release.yml`](.github/workflows/windows-release.yml) |
| Release notes template | [`tools/release-notes.template.md`](tools/release-notes.template.md) |
| Icon and PE metadata | [`app/packaging/bloodsweeper.ico`](app/packaging/bloodsweeper.ico), `windows:` block in [`app/package.blood`](app/package.blood) |

---

## 1. Release gates

A release ships only when every gate passes. Gates marked **script** are enforced by `tools/package-windows.ps1` and fail closed (non-zero exit). Gates marked **manual** are checked by a person.

| # | Gate | How | Pass criteria | Type |
|---|---|---|---|---|
| G0 | Clean main | `git status` | Clean tree on `main`, up to date with `origin/main` | manual |
| G1 | Toolchain pin | `blood --version` | `blood 0.0.25`; `workspace.blood` pins `toolchain: "0.0.25"`; CI archive SHA-256 is `5a1b0c39…f81b914` | script |
| G2 | Version sync | compare manifests | `engine/package.blood` and `app/package.blood` have the same `version`; `-Version` (or tag `vX.Y.Z`) matches | script |
| G3 | Clean lock | `blood pkg fetch`, then `git diff --exit-code -- package.lock` | No lock change | script |
| G4 | Check / lint / test | `blood check`, `blood lint`, `blood test --engine native` | `ok`, `0 lint findings`, all tests pass (67 at 0.1.0) | script |
| G5 | Benchmark sanity | `blood bench engine` | Medians near the baseline in [NOTES.md](NOTES.md) (Beginner ≈ 1.5 µs, Expert ≈ 10 µs, full 50×30 flood ≈ 37 µs). A median more than about 1.5× the baseline is a stop: find the cause, or record it in the release notes if intended | manual |
| G6 | PE metadata | `FileVersionInfo` on the built exe | `ProductName` and `FileDescription` equal the `windows:` values; `FileVersion` and `ProductVersion` equal the release version | script |
| G7 | PE subsystem | Parse PE OptionalHeader (`e_lfanew` -> `PE\0\0` -> OptionalHeader) | PE32+ (`Magic == 0x020B`) and `Subsystem == 2` (`IMAGE_SUBSYSTEM_WINDOWS_GUI`, no console window on double-click; configured via `-Wl,/SUBSYSTEM:WINDOWS` in `app/package.blood`) | script |
| G8 | Embedded icon | `ExtractAssociatedIcon` vs `app/packaging/bloodsweeper.ico` | The exe's 32px frame matches the icon's 32px frame pixel-for-pixel | script |
| G9 | Headless GPU render | `bloodsweeper.exe --headless-render <tmp>.png --frames 2` | Exit 0; PNG magic `89 50 4E 47 0D 0A 1A 0A`; non-blank | script |
| G10 | ZIP contents | read the archive back | Entries are exactly `bloodsweeper.exe`, `README.md` (+ `LICENSE` if present); each byte-identical to the staged file | script |
| G11 | Checksums | `SHA256SUMS`, `<zip>.sha256` | Written as `<sha256>  <file>`; self-verified against the archive | script |
| G12 | Provenance | `gh attestation verify` (after publish) | Attestation verifies for the zip and points at this repo and tag | manual |
| G13 | Release notes | read `dist/RELEASE_NOTES.md` | Highlights reviewed for this release; Blood version, `x86-64-v3` and unsigned notices present; no `{{…}}` placeholders | script (placeholders) + manual (highlights) |
| G14 | Post-publish check | download the release on a clean machine | `SHA256SUMS` matches; the extracted exe runs and reports the right version | manual |

Use `-SkipTests` only for local iteration. Tagged releases must run the full gate set.

---

## 2. Artifact naming and layout

For version `X.Y.Z`:

| File | Contents |
|---|---|
| `bloodsweeper-X.Y.Z-windows-x64.zip` | `bloodsweeper.exe` and `README.md` at the archive root (plus `LICENSE` when the repo has one) |
| `bloodsweeper-X.Y.Z-windows-x64.zip.sha256` | `<sha256>  bloodsweeper-X.Y.Z-windows-x64.zip` (CI only, for local use) |
| `bloodsweeper-X.Y.Z-windows-x64.zip.sigstore.json` | Sigstore build-provenance bundle (`actions/attest-build-provenance`) |
| `SHA256SUMS` | Standard `sha256sum` format; lists the zip |
| `RELEASE_NOTES.md` | Rendered notes (used as the release body; not a release asset) |

Release assets are the zip, the `.sigstore.json` bundle, and `SHA256SUMS`. Hashes are lowercase hex.

The release tag is `vX.Y.Z` and must equal the version in both manifests.

---

## 3. Release notes

[`tools/release-notes.template.md`](tools/release-notes.template.md) is the source. `tools/package-windows.ps1` fills in:

- `{{VERSION}}`, `{{ZIP_NAME}}`, `{{ZIP_SHA256}}`: from the built artifact
- `{{BLOOD_VERSION}}`: the pinned toolchain (`0.0.25`)

The template contains these sections, in this order:

1. One-line summary naming the Blood compiler version.
2. **Highlights** (edit per release; keep to user-visible changes).
3. **Download** table (zip, `SHA256SUMS`, provenance bundle).
4. **Requirements**: Windows 10/11 x64; `x86-64-v3` CPU (AVX2, BMI2, FMA; Intel Haswell 2013 and later, AMD Excavator and Zen and later); D3D12 GPU and driver.
5. **Notice**: the binary is unsigned (SmartScreen may warn). Verify with `SHA256SUMS` and the attestation.
6. **Verify the download** (PowerShell `Get-FileHash` snippet) and an optional `gh attestation verify` line.

Edit the Highlights section before tagging. Keep the Blood, `x86-64-v3` and unsigned notices unless the build changes.

---

## 4. How to cut a Windows release

Prerequisites: Blood `0.0.25` (`blood --version`), Clang 16+ / `lld-link`, MSVC C++ Build Tools, Windows SDK, git, and PowerShell 5.1 or 7 (`pwsh`). The script runs on both.

1. **Bump the version** in both manifests (they must match):
   - `engine/package.blood`: `version: "X.Y.Z"`
   - `app/package.blood`: `version: "X.Y.Z"`
2. **Update the release notes** Highlights in `tools/release-notes.template.md`.
3. **Commit** on `main` (the lock must be unchanged: `git diff --exit-code -- package.lock`).
4. **Dry run locally** from the repo root:
   ```powershell
   .\tools\package-windows.ps1
   pwsh -NoProfile -File .\tools\package-windows.ps1   # PowerShell 7 check
   ```
   Every gate must print `[PASS]`, and the script must exit 0. Inspect `dist\RELEASE_NOTES.md`. `dist/` is gitignored.
5. **Push `main`.** The `windows-release` workflow runs as a PR-style build (no publish). Wait for it to go green.
6. **Tag and push:**
   ```powershell
   git tag -a vX.Y.Z -m "Bloodsweeper X.Y.Z"
   git push origin vX.Y.Z
   ```
   The workflow then runs the full pipeline and attests the zip. The `release` job creates GitHub Release `vX.Y.Z` with the zip, `.sigstore.json`, and `SHA256SUMS`, using the notes file as the body.
7. **Verify the published release** (G12 and G14):
   ```powershell
   gh release view vX.Y.Z --repo OWNER/REPO
   gh attestation verify .\bloodsweeper-X.Y.Z-windows-x64.zip --repo OWNER/REPO
   ```
   Then download the zip into an empty folder, check it against `SHA256SUMS`, and run `.\bloodsweeper.exe`.

Alternative: run **Actions → windows-release → Run workflow** on the target ref with `publish = true`. This publishes `vX.Y.Z` from the manifest version, and `gh release create --target` points the tag at that commit. Use it only when the tag does not already exist elsewhere.

### Fixing a bad release

- Do not move a tag that has a published release. Delete the release and the tag, fix, bump the version, and cut again.
- `gh release upload --clobber` is used by the workflow when the release already exists. It replaces assets, so only use it for the same version after a verified rebuild.

---

## 5. Future platforms

Windows x64 is the only target in this repo today. The script and workflow are structured so Linux and macOS can be added without changing the Windows path:

- **Script:** `tools/package-windows.ps1` defines `$Target = 'windows-x64'` and names every output from it. A new platform gets its own script (for example `tools/package-linux.sh`) that reuses the same gate order, the same `SHA256SUMS` format, and the same `<name>-<ver>-<target>.zip` or `.tar.gz` naming.
- **Linux x86_64** (next): pin `blood-0.0.25-linux-x86_64.tar.gz` by SHA-256 as in the Windows job. Requirements per [README.md](README.md#linux-x86_64): Clang 19+ (for `#embed`), `lld`, Vulkan (`mesa-vulkan-drivers` for headless CI via lavapipe), and `wgpu-native` v29. Headless smoke: `./bloodsweeper --headless-render out.png --frames 2`. Add a `linux-x64` job to the workflow with `runs-on: ubuntu-24.04`.
- **Linux arm64 / macOS:** Blood's macOS 15+ arm64 and Linux arm64 toolchains exist (see `blood guide` and the Blood install docs). macOS needs codesigning and notarization before release; that gate does not exist yet.
- **Release notes:** add a per-platform section to the template, or one template per target, so each platform's requirements and notices stay separate.

---

## 6. Known gaps (as of the first Windows release pipeline)

- The GitHub Actions workflow has been checked for YAML validity only. It has not run on GitHub yet. Before the first tag, run it once with `workflow_dispatch` (publish = false) and confirm the `blood` archive layout (`bin\blood.exe` and `share\blood\`) and LLVM availability on `windows-2025`.
- The attestation step relies on the `bundle-path` output of `actions/attest-build-provenance@v2`. Confirm that output name on the first run.
- Authenticode signing is not done. Releases are unsigned and say so.
