# Releasing Bloodsweeper (Windows x64 and Linux)

Bloodsweeper is built with Blood `0.0.25` and released from this repository for two platforms: Windows x64, and Linux x86_64 and arm64. The release model follows [`cyriltovena/leech`](https://github.com/cyriltovena/leech/releases), which ships Blood `0.0.25` Windows builds (`v0.1.9`–`v0.1.11`) and Linux builds.

Authoritative pieces:

| Concern | File |
|---|---|
| Windows release gates (fail-closed) | [`tools/package-windows.ps1`](tools/package-windows.ps1) |
| Windows CI and release workflow | [`.github/workflows/windows-release.yml`](.github/workflows/windows-release.yml) |
| Linux build gates | [`tools/build-linux.sh`](tools/build-linux.sh) |
| Linux tarball packager and self-verification | [`tools/package-linux-tarball.sh`](tools/package-linux-tarball.sh) |
| Linux toolchain fetch (SHA-256 verified) | [`tools/fetch-linux-toolchain.sh`](tools/fetch-linux-toolchain.sh) |
| Pinned Linux toolchain (Blood, wgpu-native, digests) | [`tools/linux-toolchain.env`](tools/linux-toolchain.env) |
| Linux CI and release workflow | [`.github/workflows/linux-release.yml`](.github/workflows/linux-release.yml) |
| Local Linux verification (Docker) | [`tools/verify-linux-docker.sh`](tools/verify-linux-docker.sh), [`tools/verify-linux-container.sh`](tools/verify-linux-container.sh) |
| Release notes template (Windows) | [`tools/release-notes.template.md`](tools/release-notes.template.md) |
| Icons and desktop entry | [`app/packaging/bloodsweeper.ico`](app/packaging/bloodsweeper.ico) and the `windows:` block in [`app/package.blood`](app/package.blood); [`packaging/bloodsweeper.svg`](packaging/bloodsweeper.svg) and [`packaging/bloodsweeper.desktop`](packaging/bloodsweeper.desktop) for Linux |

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

### Linux gates (x86_64 and arm64)

Per architecture. `tools/fetch-linux-toolchain.sh` checks the archive digests in L1. `tools/build-linux.sh` runs the version part of L1, L2, the wgpu-presence part of L3, L4, L5 and the build in L6. `tools/package-linux-tarball.sh` runs the version and license-digest part of L3, the rest of L6, and L7–L10. All of them fail closed.

| # | Gate | Pass criteria |
|---|---|---|
| L1 | Toolchain pin | `blood --version` is `blood 0.0.25`. Blood and wgpu-native archives match the SHA-256 in `tools/linux-toolchain.env` (checked by `tools/fetch-linux-toolchain.sh`) |
| L2 | Clang | `clang-20` (or `clang`) reports major version 19 or newer, needed for C23 `#embed` |
| L3 | Versions and inputs | `app/package.blood` and `engine/package.blood` versions match each other and the requested version. wgpu-native `LICENSE.MIT` and `LICENSE.APACHE` match their pinned digests |
| L4 | Clean lock | `blood pkg fetch`, then `git diff --exit-code -- package.lock` |
| L5 | Check, lint, test | `blood check`, `blood lint` (0 findings), `blood test --engine native` (67/67 at 0.1.1) |
| L6 | Release build and RUNPATH | `bloodsweeper.main --release` built with `$BLOOD_CC` pointing at a wrapper that adds the wgpu include and library paths; executable is ELF of the right machine type; RUNPATH starts with `$ORIGIN/../lib`. `/usr/local/lib` may follow it as a fallback |
| L7 | Layout | the archive contains exactly the six files in the layout below |
| L8 | Reproducible archive | a second archive from the same staging tree is byte-identical (`tar --sort=name --mtime=@<commit time> --owner=0 --group=0 --numeric-owner`, `gzip -n`) |
| L9 | Extracted self-check | the archive is extracted into a fresh temp directory; the `.sha256` file verifies; `ldd` (with `LD_LIBRARY_PATH` unset) resolves `libwgpu_native.so` to the bundled `lib/libwgpu_native.so`; no library is `not found` |
| L10 | Headless GPU render | `bin/bloodsweeper --headless-render <tmp>.png --frames 2` under Mesa lavapipe (`VK_DRIVER_FILES=/usr/share/vulkan/icd.d/lvp_icd.json`) exits 0, writes a PNG with signature `89 50 4E 47 0D 0A 1A 0A`, and samples at least two colours |

The Linux release job adds two more gates: L11 (per-arch `.sha256` files verify; `SHA256SUMS-linux` is written sorted and re-verified) and L12 (Sigstore provenance for both tarballs and `SHA256SUMS-linux`, on public repositories).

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

Linux adds, for each architecture `ARCH` in `x86_64` and `arm64`:

| File | Contents |
|---|---|
| `bloodsweeper-X.Y.Z-linux-ARCH.tar.gz` | one top-level directory `bloodsweeper-X.Y.Z-linux-ARCH/` holding `bin/bloodsweeper`, `lib/libwgpu_native.so`, `share/applications/bloodsweeper.desktop`, `share/icons/hicolor/scalable/apps/bloodsweeper.svg`, `README.md`, `THIRD-PARTY-NOTICES.md` |
| `bloodsweeper-X.Y.Z-linux-ARCH.tar.gz.sha256` | `<sha256>  bloodsweeper-X.Y.Z-linux-ARCH.tar.gz` (CI artifact, re-verified before publishing) |
| `bloodsweeper-X.Y.Z-linux-ARCH.tar.gz.sigstore.json` | Sigstore build-provenance bundle for the tarball |
| `SHA256SUMS-linux` | sorted `sha256sum` lines for both tarballs; `sha256sum -c` verifies them; `SHA256SUMS-linux.sigstore.json` is its bundle |

The Linux tarballs are not signed. The Windows release file `SHA256SUMS` lists only the zip, and `SHA256SUMS-linux` lists only the two tarballs.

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

Linux has no template. When `linux-release` creates the release first, it writes a short Linux-only body with a verification hint. The `windows-release` job then replaces the body with the Windows notes (`gh release edit --notes-file`), so the Windows notes win. When the release already exists, the Linux job only uploads assets and leaves the body alone.

---

## 4. How to cut a release (Windows and Linux)

A tag `vX.Y.Z` triggers both `windows-release` and `linux-release`. Both check that the tag matches the manifests. The steps below apply to both. The Linux-specific steps follow.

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

### Linux specifics

- **Pins.** Blood and wgpu-native versions and SHA-256 digests live only in [`tools/linux-toolchain.env`](tools/linux-toolchain.env). Change them there, then rerun the verification below.
- **Dry run on a Linux host** (run it on an arm64 host for `arm64`; the packager refuses a mismatched host):
  ```bash
  bash tools/fetch-linux-toolchain.sh --arch x86_64 --dest "$HOME/.cache/bloodsweeper-toolchain"
  export PATH="$HOME/.cache/bloodsweeper-toolchain/blood:$PATH"
  # install wgpu-native into /usr/local first, as README.md (Linux) shows
  bash tools/build-linux.sh --test
  bash tools/package-linux-tarball.sh --arch x86_64 --wgpu-license-dir "$HOME/.cache/bloodsweeper-toolchain/wgpu" --db "$HOME/.cache/blood-db-linux"
  ```
  Every gate must print `[PASS]`. The archive lands in `dist/`.
- **Local Docker verification** (Docker Desktop, Linux containers). This runs the x86_64 pipeline in a clean `ubuntu:24.04` container, which is the same image family as the Linux CI runner:
  ```bash
  bash tools/verify-linux-docker.sh --out /tmp/bloodsweeper-linux-verify
  ```
  The script streams the tracked and untracked tree into the container, so the host checkout is not written. It runs `build-linux.sh --test`, packages twice and compares the archives byte for byte, extracts the tarball into a fresh directory, and checks `ldd`, RUNPATH and the lavapipe headless PNG. Artifacts and `verify.log` go to `--out`. It ends with `ALL CHECKS PASSED` on success.
- **Publishing.** The `linux-release` workflow attests `bloodsweeper-X.Y.Z-linux-x86_64.tar.gz`, `bloodsweeper-X.Y.Z-linux-arm64.tar.gz` and `SHA256SUMS-linux` with `actions/attest-build-provenance@v2`. It stages the `.sigstore.json` bundles and uploads them with the tarballs and `SHA256SUMS-linux`. On a repo that is not private, verify with:
  ```bash
  sha256sum -c SHA256SUMS-linux
  gh attestation verify ./bloodsweeper-X.Y.Z-linux-x86_64.tar.gz --repo OWNER/REPO
  ```

### Fixing a bad release

- Do not move a tag that has a published release. Delete the release and the tag, fix, bump the version, and cut again.
- `gh release upload --clobber` is used by the workflow when the release already exists. It replaces assets, so only use it for the same version after a verified rebuild.

---

## 5. Platforms

Two pipelines are active: Windows x64 (`windows-release`) and Linux x86_64 and arm64 (`linux-release`). Both use the same release model: fail-closed gates, a pinned Blood `0.0.25`, a `<name>-<ver>-<target>` artifact name, checksum files, Sigstore provenance, and a GitHub Release tagged `vX.Y.Z`.

- **Linux x86_64 and arm64.** The ubuntu-24.04 (x86_64) and ubuntu-24.04-arm runners use `clang-20` and `lld-20`. The packager builds with `$ORIGIN/../lib` as RUNPATH and bundles `libwgpu_native.so`, so end users need only a display server and a Vulkan driver. Users need no build dependencies. `README.md` (Download & Run) describes the runtime requirements.
- **Local Linux verification.** Use `tools/verify-linux-docker.sh` (section 4, Linux specifics), which runs the x86_64 pipeline in a clean `ubuntu:24.04` container. arm64 has no local verification path here; it is verified by the `linux-release` workflow on the `ubuntu-24.04-arm` runner.
- **macOS:** not started. Blood's macOS arm64 toolchain exists (see `blood guide`). macOS needs codesigning and notarization before release, and that gate does not exist yet.
- **Release notes:** Windows has a template. Linux writes its own short body only when it creates the release first (section 3). Give Linux a template too if its notes need more than that.

---

## 6. Known gaps

- **Not run on GitHub yet.** Both workflows were checked for YAML and expression validity (`actionlint`), and the Linux pipeline was run end to end in a local `ubuntu:24.04` container. They have not run on GitHub. Before the first Linux tag, run `linux-release` once with `workflow_dispatch` (publish = false) and check that `ubuntu-24.04-arm` runners are available for the account, and that `clang-20` and `lld-20` install from the runner's apt sources.
- **arm64 is unverified locally.** The arm64 path is specified and its scripts are shell-checked, but only `ubuntu-24.04-arm` CI exercises the arm64 build, the `ldd` check and the lavapipe render.
- **Release race.** Both release jobs run on the same tag push. `linux-release` falls back to `gh release upload --clobber` if its create loses a race. `windows-release` has no such fallback. If the Linux job creates the release first, the Windows job takes its update path and is safe. If both create at the same moment, the Windows create can fail. Re-run that job if it does.
- **Blood headers must come from a system prefix.** Blood's `pkg/ui` refuses C headers outside its package root. Install wgpu-native under `/usr/local`. A prefix such as `/opt/wgpu` fails `blood test` (see README, Linux notes).
- **Bundled RUNPATH fallback.** The executable's RUNPATH is `$ORIGIN/../lib:/usr/local/lib`. The second entry comes from Blood's `pkg/ui` link flags. The bundled copy always wins because it is first, and the `ldd` gate (L9) checks that. It is a fallback, not a dependency.
- The attestation step relies on the `bundle-path` output of `actions/attest-build-provenance@v2` for each subject. Confirm that output name on the first run of each workflow.
- Authenticode signing is not done. Windows releases are unsigned and say so. Linux tarballs carry no signature beyond checksums and Sigstore provenance.
