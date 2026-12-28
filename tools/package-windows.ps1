<#
.SYNOPSIS
    Verifies, builds, smoke-tests and packages Bloodsweeper for Windows x64.

.DESCRIPTION
    Fail-closed release pipeline. Runs unchanged in Windows PowerShell 5.1 and PowerShell 7+.

    Gates, in order:
      1. Blood toolchain is the pinned version (0.0.25).
      2. engine/package.blood and app/package.blood versions match (and -Version, if given).
      3. package.lock is unchanged after `blood pkg fetch`.
      4. blood check, blood lint, blood test --engine native (unless -SkipTests).
      5. Release build: blood build bloodsweeper.main --release.
      6. PE VERSIONINFO (ProductName, FileDescription, FileVersion, ProductVersion) matches manifests.
      7. PE OptionalHeader is PE32+ (Magic 0x020B) with Subsystem = 2 (IMAGE_SUBSYSTEM_WINDOWS_GUI).
      8. Embedded icon matches app/packaging/bloodsweeper.ico (32px frame pixel-for-pixel).
      9. Headless GPU smoke render produces a valid, non-blank PNG.
     10. ZIP is created and its entries are read back and compared byte-for-byte (SHA-256).
     11. SHA256SUMS and the .sha256 file are written and self-verified.

    Outputs in -OutDir (default: dist/, relative to the repo root):
      bloodsweeper-<ver>-windows-x64.zip          bloodsweeper.exe + README.md + LICENSE + THIRD-PARTY-NOTICES.md
      bloodsweeper-<ver>-windows-x64.zip.sha256   "<sha256>  <file>"
      SHA256SUMS                                  "<sha256>  <file>" lines (standard sha256sum format)
      RELEASE_NOTES.md                            rendered from tools/release-notes.template.md

    Platform scope: Windows x64 only. See RELEASING.md ("Future platforms") for the Linux hook.

.PARAMETER Version
    Release version in X.Y.Z form. Defaults to the version in app/package.blood.
    Must equal the version in both package.blood manifests (fail-closed on mismatch).

.PARAMETER OutDir
    Output directory. Relative paths resolve against the repo root. Default: dist

.PARAMETER SkipTests
    Skip `blood test --engine native`. Do not use for tagged releases.

.EXAMPLE
    .\tools\package-windows.ps1

.EXAMPLE
    pwsh -File .\tools\package-windows.ps1 -Version 0.1.0 -OutDir dist
#>
[CmdletBinding()]
param(
    [string]$Version,
    [string]$OutDir = 'dist',
    [switch]$SkipTests
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# ----------------------------------------------------------------------------
# Constants
# ----------------------------------------------------------------------------
$BloodVersion = '0.0.25'          # pinned toolchain (also pinned in workspace.blood)
$Target       = 'windows-x64'     # extension point: add platforms as new scripts/targets
$AppName      = 'bloodsweeper'
$BuildEntry   = 'bloodsweeper.main'
$PngSignature = [byte[]](0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A)

$RepoRoot = [IO.Path]::GetFullPath((Split-Path -Parent $PSScriptRoot))
$AppDir   = Join-Path $RepoRoot 'app'
$EngDir   = Join-Path $RepoRoot 'engine'
$AppManifest = Join-Path $AppDir 'package.blood'
$EngManifest = Join-Path $EngDir 'package.blood'
$NoticeTemplate = Join-Path $RepoRoot 'tools\release-notes.template.md'

if ([IO.Path]::IsPathRooted($OutDir)) { $OutAbs = [IO.Path]::GetFullPath($OutDir) }
else { $OutAbs = [IO.Path]::GetFullPath((Join-Path $RepoRoot $OutDir)) }
if ($OutAbs -eq $RepoRoot) { throw "Refusing to use the repo root as -OutDir: $OutAbs" }

$Results = New-Object System.Collections.ArrayList

# ----------------------------------------------------------------------------
# Helpers (no 7-only syntax: runs on Windows PowerShell 5.1 and pwsh 7)
# ----------------------------------------------------------------------------
function Write-Gate {
    param([string]$Name, [string]$Detail = '')
    if ($Detail) { Write-Host ("[PASS] {0} - {1}" -f $Name, $Detail) -ForegroundColor Green }
    else { Write-Host ("[PASS] {0}" -f $Name) -ForegroundColor Green }
    [void]$Results.Add($Name)
}

function Write-Utf8NoBom {
    param([string]$Path, [string]$Text)
    $enc = New-Object -TypeName System.Text.UTF8Encoding -ArgumentList $false
    [IO.File]::WriteAllText($Path, $Text, $enc)
}

function Read-ManifestField {
    param([string]$Path, [string]$Field)
    $text = [IO.File]::ReadAllText($Path)
    $m = [regex]::Match($text, '(?m)^\s*' + [regex]::Escape($Field) + ':\s*"([^"]*)"')
    if (-not $m.Success) { throw "Field '$Field' not found in $Path" }
    return $m.Groups[1].Value
}

function Normalize-FileVersion {
    param([string]$Text)
    $parts = @($Text.Trim() -split '\.')
    while ($parts.Count -lt 4) { $parts += '0' }
    return ($parts[0..3] -join '.')
}

function Get-Sha256Lower {
    param([string]$Path)
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}

function Get-PixelHash {
    param([System.Drawing.Bitmap]$Bitmap)
    $rect = New-Object -TypeName System.Drawing.Rectangle -ArgumentList 0, 0, $Bitmap.Width, $Bitmap.Height
    $data = $Bitmap.LockBits($rect, [System.Drawing.Imaging.ImageLockMode]::ReadOnly,
                             [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    try {
        $stride = [Math]::Abs($data.Stride)
        $len = $stride * $Bitmap.Height
        $buf = [byte[]]::new($len)
        [Runtime.InteropServices.Marshal]::Copy($data.Scan0, $buf, 0, $len)
    }
    finally { $Bitmap.UnlockBits($data) }
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($sha.ComputeHash($buf)) -replace '-', '').ToLowerInvariant() }
    finally { $sha.Dispose() }
}

function Read-IcoFrameBitmap {
    # Returns a 32bpp bitmap of the PNG-compressed ICO frame with the given width.
    param([string]$IcoPath, [int]$Width)
    $bytes = [IO.File]::ReadAllBytes($IcoPath)
    if ($bytes.Length -lt 6 -or $bytes[0] -ne 0 -or $bytes[1] -ne 0 -or $bytes[2] -ne 1 -or $bytes[3] -ne 0) {
        throw "Not a valid ICO file: $IcoPath"
    }
    $count = [BitConverter]::ToUInt16($bytes, 4)
    for ($i = 0; $i -lt $count; $i++) {
        $entry = 6 + 16 * $i
        $w = [int]$bytes[$entry]
        if ($w -eq 0) { $w = 256 }
        if ($w -ne $Width) { continue }
        $len = [int][BitConverter]::ToUInt32($bytes, $entry + 8)
        $off = [int][BitConverter]::ToUInt32($bytes, $entry + 12)
        $frame = [byte[]]::new($len)
        [Array]::Copy($bytes, $off, $frame, 0, $len)
        for ($s = 0; $s -lt $PngSignature.Length; $s++) {
            if ($frame[$s] -ne $PngSignature[$s]) { throw "ICO frame ${Width}px is not PNG-compressed; cannot build reference." }
        }
        $ms = New-Object -TypeName System.IO.MemoryStream -ArgumentList (, $frame)
        try {
            $decoded = [System.Drawing.Bitmap]::FromStream($ms)
            try {
                # Clone copies pixels exactly (no compositing), unlike drawing onto a new bitmap.
                $rect = New-Object -TypeName System.Drawing.Rectangle -ArgumentList 0, 0, $decoded.Width, $decoded.Height
                return $decoded.Clone($rect, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
            }
            finally { $decoded.Dispose() }
        }
        finally { $ms.Dispose() }
    }
    throw "ICO has no ${Width}px frame: $IcoPath"
}

function Read-PeSubsystemInfo {
    param([string]$Path)
    $bytes = [IO.File]::ReadAllBytes($Path)
    if ($bytes.Length -lt 64 -or $bytes[0] -ne 0x4D -or $bytes[1] -ne 0x5A) {
        throw "Not a valid PE file (missing MZ header): $Path"
    }
    $peOffset = [BitConverter]::ToInt32($bytes, 0x3C)
    if ($peOffset -lt 64 -or ($peOffset + 24) -gt $bytes.Length) {
        throw ("Invalid PE header offset (0x{0:X}): {1}" -f $peOffset, $Path)
    }
    if ($bytes[$peOffset] -ne 0x50 -or $bytes[$peOffset + 1] -ne 0x45 -or $bytes[$peOffset + 2] -ne 0x00 -or $bytes[$peOffset + 3] -ne 0x00) {
        throw ("Missing PE signature at 0x{0:X}: {1}" -f $peOffset, $Path)
    }
    $sizeOfOptionalHeader = [BitConverter]::ToUInt16($bytes, $peOffset + 20)
    $optOffset = $peOffset + 24
    if ($sizeOfOptionalHeader -lt 70 -or ($optOffset + 70) -gt $bytes.Length) {
        throw "PE OptionalHeader too small ($sizeOfOptionalHeader bytes): $Path"
    }
    return [PSCustomObject]@{
        PeOffset            = $peOffset
        Magic               = [BitConverter]::ToUInt16($bytes, $optOffset)
        AddressOfEntryPoint = [BitConverter]::ToUInt32($bytes, $optOffset + 16)
        Subsystem           = [BitConverter]::ToUInt16($bytes, $optOffset + 68)
    }
}

function Invoke-Native {
    param([string]$Gate, [string]$Exe, [string[]]$Arguments)
    Write-Host ("==> {0}: {1} {2}" -f $Gate, (Split-Path -Leaf $Exe), ($Arguments -join ' '))
    # Pipe stdout to Out-Host so PowerShell (5.1 and 7+) waits synchronously and
    # populates $LASTEXITCODE even for IMAGE_SUBSYSTEM_WINDOWS_GUI executables.
    & $Exe @Arguments | Out-Host
    $code = $LASTEXITCODE
    if ($null -eq $code -or $code -ne 0) { throw "$Gate failed (exit code $code)" }
    Write-Gate $Gate
}

function Resolve-Blood {
    if ($env:BLOOD_EXE -and (Test-Path -LiteralPath $env:BLOOD_EXE)) { return $env:BLOOD_EXE }
    $cmd = Get-Command blood -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    $default = Join-Path $env:LOCALAPPDATA 'Programs\Blood\bin\blood.exe'
    if (Test-Path -LiteralPath $default) { return $default }
    throw "blood not found. Put blood $BloodVersion on PATH or set BLOOD_EXE."
}

function Test-ChecksumFile {
    param([string]$SumsPath, [string]$BaseDir)
    $count = 0
    foreach ($line in [IO.File]::ReadAllLines($SumsPath)) {
        if ($line.Trim() -eq '') { continue }
        $m = [regex]::Match($line, '^([0-9a-f]{64})  (.+)$')
        if (-not $m.Success) { throw "Malformed checksum line in ${SumsPath}: $line" }
        $file = Join-Path $BaseDir $m.Groups[2].Value
        if (-not (Test-Path -LiteralPath $file)) { throw "Checksum target missing: $($m.Groups[2].Value)" }
        $actual = Get-Sha256Lower $file
        if ($actual -ne $m.Groups[1].Value) { throw "SHA-256 mismatch for $($m.Groups[2].Value)" }
        $count++
    }
    if ($count -eq 0) { throw "No checksum entries in $SumsPath" }
    return $count
}

# ----------------------------------------------------------------------------
# Release pipeline
# ----------------------------------------------------------------------------
try {
    Add-Type -AssemblyName System.Drawing
    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem

    Write-Host ("PowerShell {0} on {1}" -f $PSVersionTable.PSVersion, [Environment]::OSVersion.VersionString)
    if ([Environment]::OSVersion.Platform -ne 'Win32NT') { throw 'This script packages Windows x64 releases only.' }

    # --- Gate 1: toolchain pin ----------------------------------------------
    $blood = Resolve-Blood
    $bloodBanner = (& $blood --version | Out-String).Trim()
    if ($bloodBanner -notmatch ('^blood ' + [regex]::Escape($BloodVersion) + '\b')) {
        throw "Wrong Blood toolchain: expected $BloodVersion, got '$bloodBanner' ($blood)"
    }
    Write-Gate 'toolchain pin' $bloodBanner

    # --- Gate 2: version sync -----------------------------------------------
    $appVersion = Read-ManifestField $AppManifest 'version'
    $engVersion = Read-ManifestField $EngManifest 'version'
    if ($appVersion -ne $engVersion) {
        throw "Version mismatch: app/package.blood=$appVersion, engine/package.blood=$engVersion"
    }
    if (-not $Version) { $Version = $appVersion }
    $Version = $Version -replace '^v', ''
    if ($Version -notmatch '^\d+\.\d+\.\d+$') { throw "Version must be numeric X.Y.Z (PE VERSIONINFO): '$Version'" }
    if ($Version -ne $appVersion) {
        throw "Requested version $Version does not match manifests ($appVersion)"
    }
    Write-Gate 'version sync' "$Version (app + engine manifests)"

    $productName = Read-ManifestField $AppManifest 'product'
    $description = Read-ManifestField $AppManifest 'description'
    $iconRel     = Read-ManifestField $AppManifest 'icon'
    $iconPath    = Join-Path $AppDir $iconRel
    if (-not (Test-Path -LiteralPath $iconPath)) { throw "Icon missing: $iconPath" }

    $zipName    = "$AppName-$Version-$Target.zip"
    $zipPath    = Join-Path $OutAbs $zipName
    $workDir    = Join-Path $OutAbs 'work'
    $stageRoot  = Join-Path $OutAbs 'stage'
    $stageDir   = Join-Path $stageRoot "$AppName-$Version-$Target"
    $exePath    = Join-Path $workDir "$AppName.exe"

    # Clear stale intermediates and the previous release outputs for this version.
    foreach ($p in @($workDir, $stageRoot, $zipPath, "$zipPath.sha256", (Join-Path $OutAbs 'SHA256SUMS'), (Join-Path $OutAbs 'RELEASE_NOTES.md'))) {
        if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Recurse -Force }
    }
    New-Item -ItemType Directory -Force -Path $workDir, $stageDir | Out-Null

    Push-Location $RepoRoot
    try {
        # --- Gate 3: lock hygiene -------------------------------------------
        if (-not (Get-Command git -ErrorAction SilentlyContinue)) { throw 'git is required for the package.lock gate.' }
        Invoke-Native 'pkg fetch' $blood @('pkg', 'fetch')
        & git diff --exit-code -- package.lock | Out-Null
        if ($LASTEXITCODE -ne 0) { throw 'package.lock changed after blood pkg fetch; commit the lock update first.' }
        Write-Gate 'package.lock clean'

        # --- Gate 4: check / lint / test -----------------------------------
        Invoke-Native 'blood check' $blood @('--frozen', 'check')
        Invoke-Native 'blood lint' $blood @('--frozen', 'lint')
        if ($SkipTests) {
            Write-Host '[WARN] -SkipTests: blood test skipped (do not use for tagged releases)' -ForegroundColor Yellow
        }
        else {
            Invoke-Native 'blood test --engine native' $blood @('--frozen', 'test', '--engine', 'native')
        }

        # --- Gate 5: release build -----------------------------------------
        Invoke-Native 'release build' $blood @('--frozen', 'build', $BuildEntry, '--release', '-o', $exePath)
    }
    finally { Pop-Location }

    if (-not (Test-Path -LiteralPath $exePath)) { throw "Build did not produce $exePath" }

    # --- Gate 6: PE VERSIONINFO ------------------------------------------
    $vi = [Diagnostics.FileVersionInfo]::GetVersionInfo($exePath)
    if ($vi.ProductName -ne $productName) { throw "ProductName '$($vi.ProductName)' != '$productName'" }
    if ($vi.FileDescription -ne $description) { throw "FileDescription '$($vi.FileDescription)' != '$description'" }
    $wantVer = Normalize-FileVersion $Version
    if ((Normalize-FileVersion $vi.FileVersion) -ne $wantVer) { throw "FileVersion '$($vi.FileVersion)' != '$Version'" }
    if ((Normalize-FileVersion $vi.ProductVersion) -ne $wantVer) { throw "ProductVersion '$($vi.ProductVersion)' != '$Version'" }
    Write-Gate 'PE VERSIONINFO' ("ProductName='{0}' FileDescription='{1}' FileVersion={2}" -f $vi.ProductName, $vi.FileDescription, $vi.FileVersion)

    # --- Gate 7: PE subsystem (Windows GUI, no console window) ------------
    $pe = Read-PeSubsystemInfo $exePath
    if ($pe.Magic -ne 0x020B) {
        throw ("Expected PE32+ OptionalHeader Magic 0x020B, got 0x{0:X4}" -f $pe.Magic)
    }
    if ($pe.Subsystem -ne 2) {
        throw ("Expected PE Subsystem 2 (IMAGE_SUBSYSTEM_WINDOWS_GUI), got {0}" -f $pe.Subsystem)
    }
    Write-Gate 'PE subsystem' ("PE32+ Magic=0x{0:X4} Subsystem={1} (IMAGE_SUBSYSTEM_WINDOWS_GUI) Entry=0x{2:X8}" -f $pe.Magic, $pe.Subsystem, $pe.AddressOfEntryPoint)

    # --- Gate 8: embedded icon -------------------------------------------
    # ExtractAssociatedIcon returns the exe's icon (a generic one if none is embedded).
    # Compare its 32px frame pixel-for-pixel with the 32px frame of the source .ico.
    # The reference frame is decoded from the ICO container directly: GDI's Icon(path, size)
    # loader does not decode PNG-compressed ICO frames reliably.
    $exeIcon = [System.Drawing.Icon]::ExtractAssociatedIcon($exePath)
    if ($null -eq $exeIcon) { throw 'No icon could be extracted from the exe.' }
    $exeBmp = $exeIcon.ToBitmap()
    $srcBmp = Read-IcoFrameBitmap $iconPath 32
    try {
        if ($exeBmp.Width -ne 32 -or $exeBmp.Height -ne 32) { throw "Extracted icon is $($exeBmp.Width)x$($exeBmp.Height), expected 32x32" }
        $exeHash = Get-PixelHash $exeBmp
        $srcHash = Get-PixelHash $srcBmp
        if ($exeHash -ne $srcHash) { throw 'Embedded icon does not match app/packaging icon (32px pixel hash differs)' }
        Write-Gate 'embedded icon' ("32px pixel hash {0}" -f $exeHash.Substring(0, 16))
    }
    finally {
        $exeBmp.Dispose(); $srcBmp.Dispose(); $exeIcon.Dispose()
    }

    # --- Gate 9: headless GPU smoke render -----------------------------------
    $smokePng = Join-Path ([IO.Path]::GetTempPath()) ("$AppName-smoke-" + [guid]::NewGuid().ToString('N') + '.png')
    try {
        Invoke-Native 'headless render' $exePath @('--headless-render', $smokePng, '--frames', '2')
        if (-not (Test-Path -LiteralPath $smokePng)) { throw 'Headless render wrote no PNG.' }
        $pngBytes = [IO.File]::ReadAllBytes($smokePng)
        if ($pngBytes.Length -lt 1024) { throw "Headless PNG suspiciously small: $($pngBytes.Length) bytes" }
        for ($i = 0; $i -lt $PngSignature.Length; $i++) {
            if ($pngBytes[$i] -ne $PngSignature[$i]) { throw 'Headless output lacks the PNG signature (89 50 4E 47 0D 0A 1A 0A).' }
        }
        $img = [System.Drawing.Image]::FromFile($smokePng)
        try {
            if ($img.Width -le 0 -or $img.Height -le 0) { throw 'Headless PNG has zero dimensions.' }
            $distinct = @{}
            for ($gy = 1; $gy -le 8; $gy++) {
                for ($gx = 1; $gx -le 8; $gx++) {
                    $c = $img.GetPixel([int]($img.Width * $gx / 9), [int]($img.Height * $gy / 9)).ToArgb()
                    $distinct[$c] = $true
                }
            }
            if ($distinct.Count -lt 2) { throw 'Headless PNG appears blank (single colour sampled).' }
            Write-Gate 'headless PNG' ("{0}x{1}, {2} bytes, {3} colours sampled" -f $img.Width, $img.Height, $pngBytes.Length, $distinct.Count)
        }
        finally { $img.Dispose() }
    }
    finally {
        if (Test-Path -LiteralPath $smokePng) { Remove-Item -LiteralPath $smokePng -Force }
    }

    # --- Gate 10: stage + zip ------------------------------------------------
    $bloodBinDir = Split-Path -Parent $blood
    $bloodParent = Split-Path -Parent $bloodBinDir
    $bloodRoot = $null
    foreach ($cand in @($bloodParent, $bloodBinDir)) {
        if ($cand -and (Test-Path -LiteralPath (Join-Path $cand 'LICENSE')) -and
            (Test-Path -LiteralPath (Join-Path $cand 'THIRD-PARTY-NOTICES.md')) -and
            (Test-Path -LiteralPath (Join-Path $cand 'UNICODE-LICENSE.txt'))) {
            $bloodRoot = $cand
            break
        }
    }
    if (-not $bloodRoot) {
        throw "Blood license texts (LICENSE, THIRD-PARTY-NOTICES.md, UNICODE-LICENSE.txt) not found near $blood"
    }

    $license = Join-Path $RepoRoot 'LICENSE'
    if (-not (Test-Path -LiteralPath $license)) {
        throw "Root LICENSE file missing: $license"
    }

    $noticesBuilder = New-Object System.Text.StringBuilder
    [void]$noticesBuilder.AppendLine("# Third-party notices")
    [void]$noticesBuilder.AppendLine()
    [void]$noticesBuilder.AppendLine("Bloodsweeper $Version (Windows x64) is compiled with the Blood $BloodVersion toolchain.")
    [void]$noticesBuilder.AppendLine("The notices below are the license texts shipped by the Blood project.")
    [void]$noticesBuilder.AppendLine()
    [void]$noticesBuilder.AppendLine("## Blood $BloodVersion")
    [void]$noticesBuilder.AppendLine()
    [void]$noticesBuilder.AppendLine("Source: https://github.com/anomalyco/blood (release v$BloodVersion). Texts from the release archive.")
    [void]$noticesBuilder.AppendLine()
    foreach ($entry in @(
        @{ Heading = 'LICENSE'; File = 'LICENSE' },
        @{ Heading = 'UNICODE-LICENSE.txt'; File = 'UNICODE-LICENSE.txt' },
        @{ Heading = 'THIRD-PARTY-NOTICES.md (Blood)'; File = 'THIRD-PARTY-NOTICES.md' }
    )) {
        $srcPath = Join-Path $bloodRoot $entry.File
        $text = [IO.File]::ReadAllText($srcPath, [Text.Encoding]::UTF8)
        if ([string]::IsNullOrWhiteSpace($text)) { throw "Empty Blood license file: $srcPath" }
        if ($text -match '(?m)^~~~~~') { throw "Blood license text contains tilde fence: $srcPath" }
        [void]$noticesBuilder.AppendLine("### $($entry.Heading)")
        [void]$noticesBuilder.AppendLine()
        [void]$noticesBuilder.AppendLine("~~~~~text")
        [void]$noticesBuilder.Append($text.TrimEnd("`r", "`n"))
        [void]$noticesBuilder.AppendLine()
        [void]$noticesBuilder.AppendLine("~~~~~")
        [void]$noticesBuilder.AppendLine()
    }
    $noticesPath = Join-Path $stageDir 'THIRD-PARTY-NOTICES.md'
    Write-Utf8NoBom $noticesPath $noticesBuilder.ToString()

    $stagedFiles = New-Object System.Collections.ArrayList
    Copy-Item -LiteralPath $exePath -Destination (Join-Path $stageDir "$AppName.exe")
    [void]$stagedFiles.Add((Join-Path $stageDir "$AppName.exe"))
    Copy-Item -LiteralPath (Join-Path $RepoRoot 'README.md') -Destination (Join-Path $stageDir 'README.md')
    [void]$stagedFiles.Add((Join-Path $stageDir 'README.md'))
    Copy-Item -LiteralPath $license -Destination (Join-Path $stageDir 'LICENSE')
    [void]$stagedFiles.Add((Join-Path $stageDir 'LICENSE'))
    [void]$stagedFiles.Add($noticesPath)

    $zip = [System.IO.Compression.ZipFile]::Open($zipPath, [System.IO.Compression.ZipArchiveMode]::Create)
    try {
        foreach ($f in $stagedFiles) {
            [void][System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $f, (Split-Path -Leaf $f),
                [System.IO.Compression.CompressionLevel]::Optimal)
        }
    }
    finally { $zip.Dispose() }

    # Read the archive back and compare each entry's SHA-256 with the staged file.
    $zipRead = [System.IO.Compression.ZipFile]::OpenRead($zipPath)
    try {
        $entryNames = @($zipRead.Entries | ForEach-Object { $_.FullName } | Sort-Object)
        $expectedNames = @($stagedFiles | ForEach-Object { Split-Path -Leaf $_ } | Sort-Object)
        if (($entryNames -join '|') -ne ($expectedNames -join '|')) {
            throw "ZIP entries [$($entryNames -join ', ')] != expected [$($expectedNames -join ', ')]"
        }
        $tmpExtract = Join-Path ([IO.Path]::GetTempPath()) ("$AppName-zipcheck-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $tmpExtract | Out-Null
        try {
            foreach ($entry in $zipRead.Entries) {
                $dest = Join-Path $tmpExtract $entry.FullName
                [System.IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $dest, $true)
                $src = Join-Path $stageDir $entry.FullName
                if ((Get-Sha256Lower $dest) -ne (Get-Sha256Lower $src)) { throw "ZIP entry $($entry.FullName) differs from staged file" }
            }
        }
        finally { Remove-Item -LiteralPath $tmpExtract -Recurse -Force }
    }
    finally { $zipRead.Dispose() }
    Write-Gate 'zip contents' ("{0} ({1} entries, byte-identical)" -f $zipName, $expectedNames.Count)

    # --- Gate 11: checksums -------------------------------------------------
    $zipSha = Get-Sha256Lower $zipPath
    $sumLine = "$zipSha  $zipName`n"
    Write-Utf8NoBom "$zipPath.sha256" $sumLine
    $sumsPath = Join-Path $OutAbs 'SHA256SUMS'
    Write-Utf8NoBom $sumsPath $sumLine
    $n1 = Test-ChecksumFile "$zipPath.sha256" $OutAbs
    $n2 = Test-ChecksumFile $sumsPath $OutAbs
    if ((Get-Sha256Lower $zipPath) -ne $zipSha) { throw 'Archive changed after hashing.' }
    Write-Gate 'SHA256SUMS' ("{0} = {1}" -f $zipName, $zipSha)
    Write-Gate 'checksum self-verify' ("{0} + {1} entries verified" -f $n1, $n2)

    # --- Release notes -----------------------------------------------------
    if (-not (Test-Path -LiteralPath $NoticeTemplate)) { throw "Release notes template missing: $NoticeTemplate" }
    $notes = [IO.File]::ReadAllText($NoticeTemplate, [Text.Encoding]::UTF8)
    $notes = $notes.Replace('{{VERSION}}', $Version).Replace('{{BLOOD_VERSION}}', $BloodVersion)
    $notes = $notes.Replace('{{ZIP_NAME}}', $zipName).Replace('{{ZIP_SHA256}}', $zipSha)
    if ($notes -match '\{\{[A-Z_]+\}\}') { throw "Unrendered placeholder in release notes: $($Matches[0])" }
    $notesPath = Join-Path $OutAbs 'RELEASE_NOTES.md'
    Write-Utf8NoBom $notesPath ($notes -replace "`r`n", "`n")
    Write-Gate 'release notes' $notesPath

    # Keep only release artifacts in the output directory.
    Remove-Item -LiteralPath $workDir, $stageRoot -Recurse -Force

    Write-Host ''
    Write-Host ("Release {0} packaged: {1}" -f $Version, $OutAbs) -ForegroundColor Cyan
    Get-ChildItem -LiteralPath $OutAbs -File | ForEach-Object { Write-Host ("  {0,-48} {1,10:N0} bytes" -f $_.Name, $_.Length) }
    Write-Host ("All {0} gates passed." -f $Results.Count) -ForegroundColor Cyan
    exit 0
}
catch {
    Write-Host ''
    Write-Host ("RELEASE GATE FAILED after {0} passing gate(s): {1}" -f $Results.Count, $_.Exception.Message) -ForegroundColor Red
    exit 1
}
