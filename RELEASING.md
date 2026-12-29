# Releasing Bloodsweeper (Windows x64, Linux and macOS)

Bloodsweeper is built with Blood `0.0.25` and released from this repository for three platforms: Windows x64, Linux x86_64 and arm64, and macOS arm64 (Apple silicon). The release model follows [`cyriltovena/leech`](https://github.com/cyriltovena/leech/releases), which ships Blood `0.0.25` Windows builds (`v0.1.9`–`v0.1.11`) and Linux builds.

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
| macOS build gates | [`tools/build-macos.sh`](tools/build-macos.sh) |
| macOS app bundle, tarball and disk image packager | [`tools/package-macos.sh`](tools/package-macos.sh) |
| Pinned macOS toolchain (Blood URL, digest, deployment target) | [`tools/macos-toolchain.env`](tools/macos-toolchain.env) |
| macOS CI and release workflow | [`.github/workflows/macos-release.yml`](.github/workflows/macos-release.yml) |
| Release notes template (all platforms) | [`tools/release-notes.template.md`](tools/release-notes.template.md) |
| Icons and desktop entry | [`app/packaging/bloodsweeper.ico`](app/packaging/bloodsweeper.ico) and the `windows:` block in [`app/package.blood`](app/package.blood); [`packaging/bloodsweeper.svg`](packaging/bloodsweeper.svg) and [`packaging/bloodsweeper.desktop`](packaging/bloodsweeper.desktop) for Linux. The macOS icon is built from the PNG frames of the `.ico` |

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
| G10 | ZIP contents | read the archive back | Entries are exactly `bloodsweeper.exe`, `README.md`, `LICENSE`, and `THIRD-PARTY-NOTICES.md`; each byte-identical to the staged file | script |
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
| L7 | Layout | the archive contains exactly the seven files in the layout below |
| L8 | Reproducible archive | a second archive from the same staging tree is byte-identical (`tar --sort=name --mtime=@<commit time> --owner=0 --group=0 --numeric-owner`, `gzip -n`) |
| L9 | Extracted self-check | the archive is extracted into a fresh temp directory; the `.sha256` file verifies; `ldd` (with `LD_LIBRARY_PATH` unset) resolves `libwgpu_native.so` to the bundled `lib/libwgpu_native.so`; no library is `not found` |
| L10 | Headless GPU render | `bin/bloodsweeper --headless-render <tmp>.png --frames 2` under Mesa lavapipe (`VK_DRIVER_FILES=/usr/share/vulkan/icd.d/lvp_icd.json`) exits 0, writes a PNG with signature `89 50 4E 47 0D 0A 1A 0A`, and samples at least two colours |

The Linux release job adds two more gates: L11 (per-arch `.sha256` files verify; `SHA256SUMS-linux` is written sorted and re-verified) and L12 (Sigstore provenance for both tarballs and `SHA256SUMS-linux`, on public repositories).

### macOS gates (arm64)

The workflow checks the archive digest in M3. `tools/build-macos.sh` runs M3–M5. `tools/package-macos.sh` runs M1, M2 and M6–M11, and calls the build script. All of them fail closed, except for the documented skip in M11.

| # | Gate | Pass criteria |
|---|---|---|
| M1 | Host | macOS on `arm64`, with the Xcode Command Line Tools and system packaging tools present |
| M2 | Versions and inputs | `app/package.blood` and `engine/package.blood` versions match each other and the requested version. Blood's three license texts are next to the `blood` binary |
| M3 | Toolchain pin | The Blood archive matches the SHA-256 in `tools/macos-toolchain.env`; `blood --version` is `blood 0.0.25`; clang is 17 or newer (Command Line Tools 16.3) |
| M4 | Clean lock | `blood pkg fetch`, then `git diff --exit-code -- package.lock` |
| M5 | Check, lint, test, build | `blood check`, `blood lint` (0 findings), `blood test --engine native` (with `--test`, which the workflow passes), then `bloodsweeper.main --release` |
| M6 | Mach-O | `lipo -archs` is `arm64`; `vtool` platform is `MACOS` and `minos` is exactly `15.0`, the version `LSMinimumSystemVersion` promises; every linked library is under `/usr/lib` or `/System/Library` |
| M7 | Bundle | `.icns` built with `iconutil`; `plutil -lint` passes and the key values are right; the staged file list is exactly the layout in section 2 |
| M8 | Signature | `codesign --verify --deep --strict` passes, the signature is ad-hoc, and its identifier is `com.github.olegpust.bloodsweeper` |
| M9 | Tarball | A second archive of the same stage is byte-identical; the `.sha256` file verifies; the extracted files match the stage byte for byte and the app's signature verifies |
| M10 | Disk image | `hdiutil verify` and the `.sha256` file pass; the mounted image holds the app, the documents and an `/Applications` symlink; the mounted files match the stage and the app's signature verifies |
| M11 | Headless GPU render | The extracted app's `--headless-render <tmp>.png --frames 2` exits 0 and writes a PNG with at least two sampled colours |

M11 prints `[SKIP]` and a workflow warning instead of failing in two cases: the host has no Metal device, or its device is Apple's paravirtual GPU and the app reports that it could not open a window (exit 2). A crash, a hang, a blank picture, or any failure on a real GPU is fatal. A log with `[SKIP] M11` means that build's rendering is unverified: run `tools/package-macos.sh --require-render` on a real Mac before tagging.

The macOS release job also re-verifies both `.sha256` files, writes `SHA256SUMS-macos` sorted and re-verifies it, and attests both files and `SHA256SUMS-macos` on public repositories.

---

## 2. Artifact naming and layout

For version `X.Y.Z`:

| File | Contents |
|---|---|
| `bloodsweeper-X.Y.Z-windows-x64.zip` | `bloodsweeper.exe`, `README.md`, `LICENSE`, and `THIRD-PARTY-NOTICES.md` at the archive root |
| `bloodsweeper-X.Y.Z-windows-x64.zip.sha256` | `<sha256>  bloodsweeper-X.Y.Z-windows-x64.zip` (CI only, for local use) |
| `bloodsweeper-X.Y.Z-windows-x64.zip.sigstore.json` | Sigstore build-provenance bundle (`actions/attest-build-provenance`) |
| `SHA256SUMS` | Standard `sha256sum` format; lists the zip |
| `RELEASE_NOTES.md` | Rendered notes (used as the release body; not a release asset) |

Release assets are the zip, the `.sigstore.json` bundle, and `SHA256SUMS`. Hashes are lowercase hex.

Linux adds, for each architecture `ARCH` in `x86_64` and `arm64`:

| File | Contents |
|---|---|
| `bloodsweeper-X.Y.Z-linux-ARCH.tar.gz` | one top-level directory `bloodsweeper-X.Y.Z-linux-ARCH/` holding `bin/bloodsweeper`, `lib/libwgpu_native.so`, `share/applications/bloodsweeper.desktop`, `share/icons/hicolor/scalable/apps/bloodsweeper.svg`, `README.md`, `LICENSE`, `THIRD-PARTY-NOTICES.md` |
| `bloodsweeper-X.Y.Z-linux-ARCH.tar.gz.sha256` | `<sha256>  bloodsweeper-X.Y.Z-linux-ARCH.tar.gz` (CI artifact, re-verified before publishing) |
| `bloodsweeper-X.Y.Z-linux-ARCH.tar.gz.sigstore.json` | Sigstore build-provenance bundle for the tarball |
| `SHA256SUMS-linux` | sorted `sha256sum` lines for both tarballs; `sha256sum -c` verifies them; `SHA256SUMS-linux.sigstore.json` is its bundle |

The Linux tarballs are not signed. The Windows release file `SHA256SUMS` lists only the zip, and `SHA256SUMS-linux` lists only the two tarballs.

macOS adds:

| File | Contents |
|---|---|
| `bloodsweeper-X.Y.Z-macos-arm64.dmg` | `Bloodsweeper.app`, an `Applications` symlink, `README.md`, `LICENSE`, `THIRD-PARTY-NOTICES.md` |
| `bloodsweeper-X.Y.Z-macos-arm64-app.tar.gz` | one top-level directory `bloodsweeper-X.Y.Z-macos-arm64-app/` holding the same app and documents |
| `<file>.sha256` | checksum of each file (CI artifact, re-verified before publishing) |
| `<file>.sigstore.json` | Sigstore build-provenance bundle for each file |
| `SHA256SUMS-macos` | sorted checksum lines for both files; `SHA256SUMS-macos.sigstore.json` is its bundle |

`Bloodsweeper.app` holds `Contents/Info.plist`, `Contents/MacOS/Bloodsweeper`, `Contents/Resources/Bloodsweeper.icns` and `Contents/_CodeSignature/CodeResources`. The tarball is reproducible from the same signed app. The disk image is not, because `hdiutil` writes timestamps and volume IDs.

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

The template covers all three platforms, and only `windows-release` renders it. When `linux-release` or `macos-release` creates the release first, it writes a short body for its own platform. The `windows-release` job then replaces that body (`gh release edit --notes-file`). When the release already exists, the Linux and macOS jobs only upload assets and leave the body alone.

---

## 4. How to cut a release

A tag `vX.Y.Z` triggers `windows-release`, `linux-release` and `macos-release`. Each checks that the tag matches the manifests. The steps below apply to all three. The Linux and macOS specifics follow.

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
5. **Push `main`.** The three release workflows run as PR-style builds (no publish). Wait for all of them to go green.
6. **Tag and push:**
   ```powershell
   git tag -a vX.Y.Z -m "Bloodsweeper X.Y.Z"
   git push origin vX.Y.Z
   ```
   The workflow then runs the full pipeline and attests the zip. The `release` job creates GitHub Release `vX.Y.Z` with the zip, `.sigstore.json`, and `SHA256SUMS`, using the notes file as the body.
7. **Verify the published release** (G12 and G14):
   ```powershell
   gh release view vX.Y.Z --repo olegpust/bloodsweeper
   gh attestation verify .\bloodsweeper-X.Y.Z-windows-x64.zip --repo olegpust/bloodsweeper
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
  gh attestation verify ./bloodsweeper-X.Y.Z-linux-x86_64.tar.gz --repo olegpust/bloodsweeper
  ```

### macOS specifics

- **Pins.** The Blood URL, its SHA-256 and the deployment target live only in [`tools/macos-toolchain.env`](tools/macos-toolchain.env).
- **Dry run on an Apple silicon Mac.** Fetch Blood as README.md (macOS) shows, then:
  ```bash
  bash tools/build-macos.sh --test
  bash tools/package-macos.sh --require-render
  ```
  Every gate must print `[PASS]`. Open `dist/*.dmg` and play a game: no automated gate covers the live window, its traffic lights, or the mouse and keyboard.
- **Signing.** The app is signed ad-hoc (`codesign --sign -`), which arm64 macOS needs to run it at all. It has no Developer ID signature and is not notarized, so Gatekeeper blocks a downloaded copy until the user picks **Open Anyway**. README.md and the release notes say so. To change that, get an Apple Developer ID, sign with `--options runtime --timestamp`, submit the disk image with `xcrun notarytool`, and staple the ticket before the checksums are written.
- **Publishing.** On a repo that is not private, verify with:
  ```bash
  shasum -a 256 -c SHA256SUMS-macos
  gh attestation verify ./bloodsweeper-X.Y.Z-macos-arm64.dmg --repo olegpust/bloodsweeper
  ```

### Fixing a bad release

- Do not move a tag that has a published release. Delete the release and the tag, fix, bump the version, and cut again.
- `gh release upload --clobber` is used by the workflow when the release already exists. It replaces assets, so only use it for the same version after a verified rebuild.

---

## 5. Platforms

Three pipelines are active: Windows x64 (`windows-release`), Linux x86_64 and arm64 (`linux-release`), and macOS arm64 (`macos-release`). All use the same release model: fail-closed gates, a pinned Blood `0.0.25`, a `<name>-<ver>-<target>` artifact name, checksum files, Sigstore provenance, and a GitHub Release tagged `vX.Y.Z`.

- **Linux x86_64 and arm64.** The ubuntu-24.04 (x86_64) and ubuntu-24.04-arm runners use `clang-20` and `lld-20`. The packager builds with `$ORIGIN/../lib` as RUNPATH and bundles `libwgpu_native.so`, so end users need only a display server and a Vulkan driver. Users need no build dependencies. `README.md` (Download & Run) describes the runtime requirements.
- **Local Linux verification.** Use `tools/verify-linux-docker.sh` (section 4, Linux specifics), which runs the x86_64 pipeline in a clean `ubuntu:24.04` container. arm64 has no local verification path here; it is verified by the `linux-release` workflow on the `ubuntu-24.04-arm` runner.
- **macOS arm64.** The `macos-15` runner builds with the Xcode Command Line Tools and the pinned Blood. Blood's macOS host uses AppKit, Metal, CoreText and QuartzCore, so nothing is bundled and users install nothing. macOS 15.0 is the floor. Intel Macs are not built.
- **Release notes:** One template covers all three platforms (section 3).

---

## 6. Known gaps

- **arm64 is verified in CI only.** The arm64 build, `ldd` check, lavapipe headless render, and Sigstore attestation run on GitHub's `ubuntu-24.04-arm` runner; local Docker verification (`tools/verify-linux-docker.sh`) exercises `x86_64`.
- **Blood headers must come from a system prefix on Linux.** Blood's `pkg/ui` refuses C headers outside its package root. Install wgpu-native under `/usr/local`. A prefix such as `/opt/wgpu` fails `blood test` (see README, Linux notes).
- **Bundled RUNPATH fallback.** The Linux executable's RUNPATH is `$ORIGIN/../lib:/usr/local/lib`. The second entry comes from Blood's `pkg/ui` link flags. The bundled copy always wins because it is first, and the `ldd` gate (L9) checks that. It is a fallback, not a dependency.
- **macOS is verified in CI only.** There is no local macOS verification path from Windows or Linux. No gate opens the live window (section 4, macOS specifics).
- **Tall custom boards on small Mac displays.** A 30-row custom board needs a window 878 points tall, which can be taller than the free space on a 13-inch MacBook with the Dock showing. Hide the Dock or pick fewer rows.
- **No Authenticode, notarization or GPG signing.** Windows releases are unsigned (Windows SmartScreen may warn on first launch), and macOS releases are ad-hoc signed and not notarized. Both say so. All downloads carry SHA-256 checksums and Sigstore SLSA build-provenance attestations on public repositories.
