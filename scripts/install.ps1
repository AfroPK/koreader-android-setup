<#
.SYNOPSIS
    Replicate the AfroPK KOReader Android setup onto any ADB-connected Android phone or tablet.
.DESCRIPTION
    Downloads official upstream KOReader APK (auto-matched to device CPU ABI), Simple UI,
    Bookends, Reading Ruler, and official OFL static fonts (Atkinson Hyperlegible Next,
    Source Serif 4, Source Sans 3), then stages and pushes the clean config + custom icons
    to /sdcard/koreader over ADB. No personal history or credentials are included.
.EXAMPLE
    .\scripts\install.ps1
.EXAMPLE
    .\scripts\install.ps1 -Fresh -OpdsTitle "My Calibre" -OpdsUrl "https://books.example.com/opds" -OpdsUser "alex" -KosyncUrl "https://kosync.example.com" -KosyncUser "alex"
.EXAMPLE
    .\scripts\install.ps1 -DryRun -Abi arm64-v8a
#>

[CmdletBinding()]
param(
    [string]$Serial = "",
    [string]$Abi = "",
    [switch]$SkipApk,
    [switch]$SkipFonts,
    [switch]$Fresh,
    [switch]$NoBackup,
    [switch]$DryRun,
    [string]$OpdsTitle = "My Calibre Library",
    [string]$OpdsUrl = "",
    [string]$OpdsUser = "",
    [string]$KosyncUrl = "",
    [string]$KosyncUser = "",
    [string]$KosyncDevice = ""
)

$ErrorActionPreference = "Stop"
$RepoRoot = Split-Path -Parent $PSScriptRoot
$CacheDir = Join-Path $RepoRoot "_cache"
$StageDir = Join-Path $RepoRoot "_stage\koreader"
$UserAgent = "AfroPK-koreader-android-setup/1.0"

function Write-Step($msg) { Write-Host "`n==> $msg" -ForegroundColor Magenta }
function Write-Ok($msg)   { Write-Host "    [ok] $msg" -ForegroundColor Green }
function Write-Warn($msg) { Write-Host "    [!]  $msg" -ForegroundColor Yellow }

function Invoke-GitHubRelease($Repo) {
    $headers = @{ "User-Agent" = $UserAgent }
    if ($env:GITHUB_TOKEN) { $headers["Authorization"] = "Bearer $($env:GITHUB_TOKEN)" }
    return Invoke-RestMethod -Uri "https://api.github.com/repos/$Repo/releases/latest" -Headers $headers -TimeoutSec 20
}

function Download-Cached($Url, $OutFile) {
    if ((Test-Path $OutFile) -and (Get-Item $OutFile).Length -gt 0) {
        Write-Ok "Using cached $(Split-Path -Leaf $OutFile)"
        return
    }
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $OutFile) | Out-Null
    Write-Host "    Downloading $(Split-Path -Leaf $OutFile)..."
    & curl.exe -fsSL -A $UserAgent -o $OutFile $Url
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path $OutFile)) {
        throw "Download failed: $Url"
    }
}

function Extract-Koplugin($ZipPath, $PluginFolderName, $DestPluginsDir) {
    $tmp = Join-Path $CacheDir ("_extract_" + $PluginFolderName)
    if (Test-Path $tmp) { Remove-Item -Recurse -Force $tmp }
    Expand-Archive -Path $ZipPath -DestinationPath $tmp -Force

    $meta = Get-ChildItem -Path $tmp -Recurse -Filter "_meta.lua" | Select-Object -First 1
    if (-not $meta) {
        throw "Could not find _meta.lua inside $ZipPath"
    }
    $sourcePluginDir = $meta.Directory.FullName
    $targetDir = Join-Path $DestPluginsDir $PluginFolderName
    if (Test-Path $targetDir) { Remove-Item -Recurse -Force $targetDir }
    Copy-Item -Recurse -Force $sourcePluginDir $targetDir
    Get-ChildItem -Path $targetDir -Recurse -Force -Filter ".DS_Store" -ErrorAction SilentlyContinue | Remove-Item -Force
    Remove-Item -Recurse -Force $tmp
    Write-Ok "Staged plugin $PluginFolderName"
}

function Ensure-AdbOnline($TargetSerial) {
    for ($i = 0; $i -lt 5; $i++) {
        $st = (& adb -s $TargetSerial get-state 2>&1) -join ""
        if ($st.Trim() -eq "device") { return }
        & adb reconnect offline 2>$null | Out-Null
        Start-Sleep -Seconds 2
    }
    throw "ADB device '$TargetSerial' is not online (check USB cable / unlock screen)."
}

function Resolve-AdbDevice {
    if (-not (Get-Command adb -ErrorAction SilentlyContinue)) {
        throw "adb not found on PATH. Install Android Platform Tools first."
    }
    & adb start-server | Out-Null
    $raw = & adb devices
    $lines = $raw | Where-Object { $_ -match '^\S+\s+(device|offline|unauthorized)$' }
    if ($lines | Where-Object { $_ -match '\soffline$' }) {
        & adb reconnect offline 2>$null | Out-Null
        Start-Sleep -Seconds 2
        $raw = & adb devices
        $lines = $raw | Where-Object { $_ -match '^\S+\s+(device|offline|unauthorized)$' }
    }
    if ($Serial) {
        Ensure-AdbOnline $Serial
        return $Serial
    }
    $online = @($lines | Where-Object { $_ -match '\sdevice$' } | ForEach-Object { ($_ -split '\s+')[0] })
    if ($online.Count -eq 0) {
        throw "No online ADB device detected. Enable USB Debugging, connect the device, and accept the RSA prompt."
    }
    if ($online.Count -gt 1) {
        throw "Multiple ADB devices detected ($($online -join ', ')). Re-run with -Serial <id>."
    }
    return $online[0]
}

function Escape-LuaString([string]$s) {
    return $s.Replace('\', '\\').Replace('"', '\"')
}

# --- 1. Detect device & ABI ---
$deviceModel = "Android"
if (-not $DryRun) {
    Write-Step "Detecting ADB device"
    $Serial = Resolve-AdbDevice
    $deviceModel = ((& adb -s $Serial shell getprop ro.product.model) -join "").Trim()
    $androidVer  = ((& adb -s $Serial shell getprop ro.build.version.release) -join "").Trim()
    if (-not $Abi) {
        $Abi = ((& adb -s $Serial shell getprop ro.product.cpu.abi) -join "").Trim()
    }
    Write-Ok "Target: $deviceModel (serial=$Serial, Android $androidVer, ABI=$Abi)"
} else {
    Write-Step "Dry-run mode (local staging only, no ADB changes)"
    if (-not $Abi) { $Abi = "arm64-v8a" }
    Write-Ok "Simulated ABI=$Abi"
}

$apkPattern = switch -Wildcard ($Abi) {
    "arm64*"   { "^koreader-android-arm64-.*\.apk$" }
    "armeabi*" { "^koreader-android-arm-.*\.apk$" }
    "x86*"     { "^koreader-android-x86-.*\.apk$" }
    default    { "^koreader-android-arm64-.*\.apk$" }
}

# --- 2. Download upstream releases into _cache/ ---
New-Item -ItemType Directory -Force -Path $CacheDir | Out-Null
if (Test-Path $StageDir) { Remove-Item -Recurse -Force $StageDir }
New-Item -ItemType Directory -Force -Path `
    "$StageDir\plugins", "$StageDir\icons", "$StageDir\fonts", `
    "$StageDir\settings", "$StageDir\patches" | Out-Null

$apkLocalPath = ""
if (-not $SkipApk) {
    Write-Step "Fetching latest KOReader Android APK ($Abi)"
    $koRel = Invoke-GitHubRelease "koreader/koreader"
    $apkAsset = $koRel.assets | Where-Object { $_.name -match $apkPattern } | Select-Object -First 1
    if (-not $apkAsset) { throw "No KOReader APK matched pattern '$apkPattern' in release $($koRel.tag_name)" }
    $apkLocalPath = Join-Path $CacheDir $apkAsset.name
    Download-Cached $apkAsset.browser_download_url $apkLocalPath
}

Write-Step "Fetching latest plugins (Simple UI, Bookends, Reading Ruler)"
$pluginSpecs = @(
    @{ Repo = "doctorhetfield-cmd/simpleui.koplugin"; Pattern = 'simpleui\.koplugin\.zip$'; Dir = "simpleui.koplugin" },
    @{ Repo = "AndyHazz/bookends.koplugin";           Pattern = 'bookends\.koplugin.*\.zip$'; Dir = "bookends.koplugin" },
    @{ Repo = "Syakhisk/readingruler.koplugin";       Pattern = 'readingruler\.koplugin\.zip$'; Dir = "readingruler.koplugin" }
)
foreach ($p in $pluginSpecs) {
    $rel = Invoke-GitHubRelease $p.Repo
    $asset = $rel.assets | Where-Object { $_.name -match $p.Pattern } | Select-Object -First 1
    if (-not $asset) { throw "No matching zip asset in $($p.Repo) ($($rel.tag_name))" }
    $zipPath = Join-Path $CacheDir ("$($p.Dir)-$($rel.tag_name)-$($asset.name)")
    Download-Cached $asset.browser_download_url $zipPath
    Extract-Koplugin $zipPath $p.Dir "$StageDir\plugins"
}

if (-not $SkipFonts) {
    Write-Step "Fetching official OFL static fonts (Atkinson Hyperlegible Next, Source Sans 3, Source Serif 4)"
    $headers = @{ "User-Agent" = $UserAgent }
    if ($env:GITHUB_TOKEN) { $headers["Authorization"] = "Bearer $($env:GITHUB_TOKEN)" }

    $atkList = Invoke-RestMethod "https://api.github.com/repos/googlefonts/atkinson-hyperlegible-next/contents/fonts/ttf" -Headers $headers -TimeoutSec 20
    $wantAtk = @(
        "AtkinsonHyperlegibleNext-Regular.ttf", "AtkinsonHyperlegibleNext-Italic.ttf",
        "AtkinsonHyperlegibleNext-Medium.ttf", "AtkinsonHyperlegibleNext-MediumItalic.ttf",
        "AtkinsonHyperlegibleNext-SemiBold.ttf", "AtkinsonHyperlegibleNext-SemiBoldItalic.ttf",
        "AtkinsonHyperlegibleNext-Bold.ttf", "AtkinsonHyperlegibleNext-BoldItalic.ttf"
    )
    foreach ($f in $atkList) {
        if ($wantAtk -contains $f.name) {
            $cached = Join-Path "$CacheDir\fonts" $f.name
            Download-Cached $f.download_url $cached
            Copy-Item -Force $cached (Join-Path "$StageDir\fonts" $f.name)
        }
    }

    # Source Sans 3
    $ss3Rel = Invoke-GitHubRelease "adobe-fonts/source-sans"
    $ss3Asset = $ss3Rel.assets | Where-Object { $_.name -match '^TTF-source-sans-.*\.zip$' } | Select-Object -First 1
    if ($ss3Asset) {
        $ss3Zip = Join-Path $CacheDir $ss3Asset.name
        Download-Cached $ss3Asset.browser_download_url $ss3Zip
        $ss3Tmp = Join-Path $CacheDir "_ss3"
        if (Test-Path $ss3Tmp) { Remove-Item -Recurse -Force $ss3Tmp }
        Expand-Archive -Path $ss3Zip -DestinationPath $ss3Tmp -Force
        Get-ChildItem $ss3Tmp -Recurse -Filter "*.ttf" | Where-Object { $_.Name -match '^SourceSans3-(Regular|It|Semibold|SemiboldIt|Bold|BoldIt)\.ttf$' } | ForEach-Object {
            Copy-Item -Force $_.FullName (Join-Path "$StageDir\fonts" $_.Name)
        }
        Remove-Item -Recurse -Force $ss3Tmp
    }

    # Source Serif 4
    $sf4Rel = Invoke-GitHubRelease "adobe-fonts/source-serif"
    $sf4Asset = $sf4Rel.assets | Where-Object { $_.name -match '^source-serif-.*_Desktop\.zip$' } | Select-Object -First 1
    if ($sf4Asset) {
        $sf4Zip = Join-Path $CacheDir $sf4Asset.name
        Download-Cached $sf4Asset.browser_download_url $sf4Zip
        $sf4Tmp = Join-Path $CacheDir "_sf4"
        if (Test-Path $sf4Tmp) { Remove-Item -Recurse -Force $sf4Tmp }
        Expand-Archive -Path $sf4Zip -DestinationPath $sf4Tmp -Force
        Get-ChildItem $sf4Tmp -Recurse -Filter "*.ttf" | Where-Object { $_.Name -match '^SourceSerif4-(Regular|It|Semibold|SemiboldIt|Bold|BoldIt)\.ttf$' } | ForEach-Object {
            Copy-Item -Force $_.FullName (Join-Path "$StageDir\fonts" $_.Name)
        }
        Remove-Item -Recurse -Force $sf4Tmp
    }
    Write-Ok "Staged $((Get-ChildItem "$StageDir\fonts" -File).Count) static TTF fonts"
}

# --- 3. Stage sanitized config, icons, optional OPDS/KOSync, and empty statistics DB ---
Write-Step "Staging template configs and custom icons"
Copy-Item -Force "$RepoRoot\config\settings.reader.lua" "$StageDir\settings.reader.lua"
Copy-Item -Recurse -Force "$RepoRoot\config\settings\*" "$StageDir\settings\"
Remove-Item -Force "$StageDir\settings\kosync.lua.example" -ErrorAction SilentlyContinue
Copy-Item -Force "$RepoRoot\icons\*" "$StageDir\icons\"

if ($OpdsUrl) {
    $opdsFile = "$StageDir\settings\opds.lua"
    $opdsTxt = (Get-Content -Raw -Encoding UTF8 $opdsFile) -replace "`r`n", "`n"
    for ($idx = 20; $idx -ge 1; $idx--) {
        $opdsTxt = $opdsTxt.Replace("        [$idx] = {", "        [$($idx + 1)] = {")
    }
    $entry = "        [1] = {`n            [`"title`"] = `"$(Escape-LuaString $OpdsTitle)`",`n            [`"url`"] = `"$(Escape-LuaString $OpdsUrl)`",`n"
    if ($OpdsUser) {
        $entry += "            [`"username`"] = `"$(Escape-LuaString $OpdsUser)`",`n"
    }
    $entry += "        },`n"
    $marker = "    [`"servers`"] = {`n"
    $opdsTxt = $opdsTxt.Replace($marker, $marker + $entry)
    [IO.File]::WriteAllText($opdsFile, $opdsTxt, (New-Object Text.UTF8Encoding($false)))
    Write-Ok "Prepended custom OPDS server '$OpdsTitle' ($OpdsUrl) -- enter password on-device"
}

if ($KosyncUrl) {
    $hostLabel = if ($KosyncDevice) { $KosyncDevice } else { $deviceModel }
    $userLine = if ($KosyncUser) { "        [`"username`"] = `"$(Escape-LuaString $KosyncUser)`",`n" } else { "" }
    $koLua = "-- /storage/emulated/0/koreader/settings/kosync.lua`nreturn {`n    [`"settings`"] = {`n        [`"auto_sync`"] = true,`n        [`"checksum_method`"] = 0,`n        [`"custom_server`"] = `"$(Escape-LuaString $KosyncUrl)`",`n        [`"kosync_hostname`"] = `"$(Escape-LuaString $hostLabel)`",`n        [`"send_metadata`"] = false,`n        [`"sync_backward`"] = 1,`n        [`"sync_forward`"] = 1,`n$userLine    },`n}`n"
    [IO.File]::WriteAllText("$StageDir\settings\kosync.lua", $koLua, (New-Object Text.UTF8Encoding($false)))
    Write-Ok "Configured KOSync server ($KosyncUrl) -- log in on-device to enter password"
}

$py = Get-Command python, python3 -ErrorAction SilentlyContinue | Select-Object -First 1
$stagedStatsDb = "$StageDir\settings\statistics.sqlite3"
if ($py) {
    & $py.Source "$PSScriptRoot\init_empty_stats_db.py" $stagedStatsDb
    if ($LASTEXITCODE -ne 0) { throw "Failed creating empty statistics.sqlite3" }
} else {
    Write-Warn "Python not found; skipping empty statistics.sqlite3 pre-initialization."
}

Write-Ok "Staged bundle ready at $StageDir"
if ($DryRun) {
    Write-Host "`nDry-run complete. Inspect '$StageDir' to verify staged files." -ForegroundColor Cyan
    exit 0
}

# --- 4. Install APK (non-streamed for Samsung reliability) ---
if (-not $SkipApk) {
    Write-Step "Installing KOReader APK via non-streamed pm install"
    Ensure-AdbOnline $Serial
    & adb -s $Serial push $apkLocalPath /data/local/tmp/koreader.apk
    if ($LASTEXITCODE -ne 0) { throw "Failed pushing APK to /data/local/tmp" }
    Write-Host "    If Google Play Protect prompts on the phone screen, tap 'More details -> Install anyway'." -ForegroundColor Cyan
    & adb -s $Serial shell pm install -r /data/local/tmp/koreader.apk
    $installRc = $LASTEXITCODE
    & adb -s $Serial shell rm -f /data/local/tmp/koreader.apk 2>$null
    if ($installRc -ne 0) {
        throw "pm install failed (exit $installRc). Unlock the device, approve Play Protect if prompted, and re-run."
    }
    Write-Ok "Installed KOReader APK"
}

# --- 5. Grant storage permissions ---
Write-Step "Granting Android storage access (MANAGE_EXTERNAL_STORAGE)"
Ensure-AdbOnline $Serial
& adb -s $Serial shell appops set org.koreader.launcher MANAGE_EXTERNAL_STORAGE allow
& adb -s $Serial shell pm grant org.koreader.launcher android.permission.READ_EXTERNAL_STORAGE 2>$null
& adb -s $Serial shell pm grant org.koreader.launcher android.permission.WRITE_EXTERNAL_STORAGE 2>$null
$opState = ((& adb -s $Serial shell appops get org.koreader.launcher MANAGE_EXTERNAL_STORAGE) -join " ").Trim()
Write-Ok $opState

# --- 6. Backup / prepare device storage & push bundle ---
Write-Step "Pushing KOReader bundle to /sdcard/koreader"
Ensure-AdbOnline $Serial
& adb -s $Serial shell am force-stop org.koreader.launcher

if (-not $NoBackup) {
    $ts = Get-Date -Format "yyyyMMdd_HHmmss"
    & adb -s $Serial shell "if [ -f /sdcard/koreader/settings.reader.lua ]; then mkdir -p /sdcard/koreader/backup_$ts && cp -a /sdcard/koreader/settings.reader.lua /sdcard/koreader/settings /sdcard/koreader/backup_$ts/ 2>/dev/null; echo BACKED_UP_$ts; fi"
}

if ($Fresh) {
    Write-Host "    Fresh mode: removing incompatible plugins, old Simple UI cache, and old history..."
    & adb -s $Serial shell "rm -rf /sdcard/koreader/plugins/projecttitle.koplugin /sdcard/koreader/plugins/readest.koplugin /sdcard/koreader/patches/2-* /sdcard/koreader/patches/20-* /sdcard/koreader/settings/simpleui /sdcard/koreader/settings/statistics.sqlite3* /sdcard/koreader/settings/cloudstorage.lua* /sdcard/koreader/settings/bookinfo_cache.sqlite3* /sdcard/koreader/history.lua* /sdcard/koreader/crash.log /sdcard/koreader/cache/*"
} else {
    # Preserve existing statistics.sqlite3 if device already has a valid one
    $hasStats = ((& adb -s $Serial shell "[ -s /sdcard/koreader/settings/statistics.sqlite3 ] && echo YES || echo NO") -join "").Trim()
    if ($hasStats -eq "YES" -and (Test-Path $stagedStatsDb)) {
        Remove-Item -Force $stagedStatsDb
        Write-Ok "Preserving existing device statistics.sqlite3 (pass -Fresh to reset)"
    }
    # Always clear incompatible Project: Title if present so Simple UI v3 works
    & adb -s $Serial shell "rm -rf /sdcard/koreader/plugins/projecttitle.koplugin /sdcard/koreader/settings/simpleui /sdcard/koreader/crash.log"
}

& adb -s $Serial shell "mkdir -p /sdcard/Books /sdcard/koreader/plugins /sdcard/koreader/icons /sdcard/koreader/fonts /sdcard/koreader/settings /sdcard/koreader/patches"
& adb -s $Serial push "$StageDir\." /sdcard/koreader/
if ($LASTEXITCODE -ne 0) { throw "adb push failed" }

# --- 7. ART compile & verify ---
Write-Step "ART-compiling KOReader and verifying installation"
Ensure-AdbOnline $Serial
& adb -s $Serial shell cmd package compile -m speed-profile -f org.koreader.launcher | Out-Null
& adb -s $Serial shell "echo 'Plugins:'; ls -1 /sdcard/koreader/plugins; echo -n 'Fonts: '; ls -1 /sdcard/koreader/fonts | wc -l; echo -n 'Icons: '; ls -1 /sdcard/koreader/icons | wc -l"

Write-Host "`nDone! Unlock your Android device and open KOReader." -ForegroundColor Green
Write-Host "Optional next steps on-device:" -ForegroundColor Cyan
Write-Host "  1. Drop EPUB/PDF books into /sdcard/Books (or download from OPDS)."
Write-Host "  2. Offline dictionary: Search -> Dictionary settings -> Download dictionaries."
if ($OpdsUrl)   { Write-Host "  3. OPDS: long-press '$OpdsTitle' -> Edit -> enter your password." }
if ($KosyncUrl) { Write-Host "  4. KOSync: Tools -> Progress sync -> Register / Login -> enter your password." }
