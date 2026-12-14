[CmdletBinding()]
param(
    [switch]$CreateDesktopShortcut,
    [switch]$Launch,
    [switch]$StartMinimized,
    [string]$ExePath
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$sourceRoot = [System.IO.Path]::GetFullPath($PSScriptRoot)
$programsRoot = Join-Path $env:LOCALAPPDATA 'Programs'
$installRoot = Join-Path $programsRoot 'PCDisplaySwitch'
$stagingRoot = Join-Path $programsRoot 'PCDisplaySwitch.staging'
$previousRoot = Join-Path $programsRoot 'PCDisplaySwitch.previous'
$startMenuFolder = Join-Path ([Environment]::GetFolderPath([Environment+SpecialFolder]::Programs)) 'PCDisplaySwitch'
$desktopPath = [Environment]::GetFolderPath([Environment+SpecialFolder]::DesktopDirectory)

function Read-PCDisplaySwitchBuildManifest([string]$SourceRoot) {
    $manifestPath = Join-Path $SourceRoot 'BUILD_MANIFEST.json'
    if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) { throw 'Installer source is incomplete. Missing required file: BUILD_MANIFEST.json' }
    try { $manifest = Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json }
    catch { throw ('BUILD_MANIFEST.json could not be read: ' + $_.Exception.Message) }
    foreach ($field in @('version', 'release_channel', 'files')) {
        if (-not $manifest.PSObject.Properties[$field]) { throw ("BUILD_MANIFEST.json is missing the '$field' field.") }
    }
    if ([string]$manifest.version -notmatch '^\d+\.\d+\.\d+$') { throw 'BUILD_MANIFEST.json contains an invalid version.' }
    if ([string]$manifest.release_channel -notmatch '^[A-Za-z][A-Za-z ]{0,30}$') { throw 'BUILD_MANIFEST.json contains an invalid release channel.' }
    if (@($manifest.files).Count -eq 0) { throw 'BUILD_MANIFEST.json lists no files.' }
    return $manifest
}

function Get-PCDisplaySwitchFileSha256([string]$Path) {
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}

# Copies every file listed in BUILD_MANIFEST.json (plus the manifest itself) and verifies size and SHA-256 at the
# source and again after copying. Throws on the first unsafe path, missing file or mismatch.
function Copy-PCDisplaySwitchPayload($Manifest, [string]$SourceRoot, [string]$Destination) {
    $sourceFull = [System.IO.Path]::GetFullPath($SourceRoot).TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar
    $destinationFull = [System.IO.Path]::GetFullPath($Destination).TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar
    foreach ($entry in @($Manifest.files)) {
        $relative = [string]$entry.path
        if ([string]::IsNullOrWhiteSpace($relative) -or [System.IO.Path]::IsPathRooted($relative) -or $relative.Contains(':') -or $relative.StartsWith('/') -or $relative.StartsWith('\') -or $relative -match '(^|[\\/])\.\.?([\\/]|$)') {
            throw ('Unsafe path in BUILD_MANIFEST.json: ' + $relative)
        }
        $source = [System.IO.Path]::GetFullPath((Join-Path $SourceRoot $relative))
        $target = [System.IO.Path]::GetFullPath((Join-Path $Destination $relative))
        if (-not $source.StartsWith($sourceFull, [StringComparison]::OrdinalIgnoreCase) -or -not $target.StartsWith($destinationFull, [StringComparison]::OrdinalIgnoreCase)) {
            throw ('Path escapes the installation folder: ' + $relative)
        }
        if (-not (Test-Path -LiteralPath $source -PathType Leaf)) { throw "Installer source is incomplete. Missing required file: $relative" }
        $expected = ([string]$entry.sha256).ToLowerInvariant()
        if ((Get-Item -LiteralPath $source).Length -ne [int64]$entry.size_bytes -or (Get-PCDisplaySwitchFileSha256 $source) -ne $expected) {
            throw "Installer source file does not match BUILD_MANIFEST.json: $relative"
        }
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $target) | Out-Null
        Copy-Item -LiteralPath $source -Destination $target -Force
        if ((Get-PCDisplaySwitchFileSha256 $target) -ne $expected) { throw "Copied file failed verification: $relative" }
    }
    Copy-Item -LiteralPath (Join-Path $SourceRoot 'BUILD_MANIFEST.json') -Destination (Join-Path $Destination 'BUILD_MANIFEST.json') -Force
}

# Never replace files while an installed copy is running.
try {
    $running = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe' OR Name='pwsh.exe'" -ErrorAction Stop | Where-Object {
        $_.CommandLine -and $_.CommandLine.IndexOf((Join-Path $installRoot 'PCDisplaySwitch.ps1'), [StringComparison]::OrdinalIgnoreCase) -ge 0
    })
} catch {
    throw ('Could not verify whether PCDisplaySwitch is running. Close it from the System Tray and retry. ' + $_.Exception.Message)
}
$runningExe = @(Get-Process -Name 'PCDisplaySwitch' -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path.StartsWith($installRoot, [StringComparison]::OrdinalIgnoreCase) })
if ($ExePath -and -not (Test-Path -LiteralPath $ExePath -PathType Leaf)) { throw 'The launcher executable passed with -ExePath was not found.' }
if ($running.Count -gt 0 -or $runningExe.Count -gt 0) {
    throw 'PCDisplaySwitch is running from the installed folder. Close it from the System Tray before installing or updating.'
}

$buildManifest = Read-PCDisplaySwitchBuildManifest $sourceRoot
$buildVersion = [string]$buildManifest.version
$buildChannel = [string]$buildManifest.release_channel

$requiredFiles = @(
    'PCDisplaySwitch.ps1', 'Start-PCDisplaySwitch.ps1', 'Run-PCDisplaySwitch.cmd', 'Run-PCDisplaySwitch.vbs',
    'Test-PCDisplaySwitch.ps1', 'Diagnose-PCDisplaySwitch-DDC.ps1', 'Recover-PC-Display.ps1',
    'Install-PCDisplaySwitch.ps1', 'Install.cmd', 'Uninstall-PCDisplaySwitch.ps1', 'Uninstall.cmd', 'README_FA.md', 'BUILD_MANIFEST.json', 'QA_STATIC_RESULTS.json', 'assets\pcdisplayswitch.ico', 'PCDisplaySwitch.Localization.ps1', 'PCDisplaySwitch.Automation.ps1', 'locales\en-US.json', 'locales\fa-IR.json'
)
foreach ($relativePath in $requiredFiles) {
    $path = Join-Path $sourceRoot $relativePath
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        throw "Installer source is incomplete. Missing required file: $relativePath"
    }
}

function New-PCDisplaySwitchShortcut([string]$ShortcutPath, [string]$TargetPath, [string]$Arguments, [string]$WorkingDirectory, [string]$IconPath, [string]$Description) {
    $wsh = $null
    $shortcut = $null
    try {
        $wsh = New-Object -ComObject WScript.Shell
        $shortcut = $wsh.CreateShortcut($ShortcutPath)
        $shortcut.TargetPath = $TargetPath
        $shortcut.Arguments = $Arguments
        $shortcut.WorkingDirectory = $WorkingDirectory
        if ($IconPath -and (Test-Path -LiteralPath $IconPath -PathType Leaf)) { $shortcut.IconLocation = $IconPath + ',0' }
        $shortcut.Description = $Description
        $shortcut.Save()
    } finally {
        if ($shortcut) { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($shortcut) }
        if ($wsh) { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($wsh) }
    }
}

# An earlier interrupted upgrade may have left only the backup. Restore it before anything is removed.
if (-not (Test-Path -LiteralPath $installRoot) -and (Test-Path -LiteralPath $previousRoot)) {
    Move-Item -LiteralPath $previousRoot -Destination $installRoot -Force
}
if (Test-Path -LiteralPath $stagingRoot) { Remove-Item -LiteralPath $stagingRoot -Recurse -Force }
New-Item -ItemType Directory -Force -Path $stagingRoot, $startMenuFolder | Out-Null

try {
    Copy-PCDisplaySwitchPayload $buildManifest $sourceRoot $stagingRoot

    if ($ExePath) { Copy-Item -LiteralPath $ExePath -Destination (Join-Path $stagingRoot 'PCDisplaySwitch.exe') -Force }

    foreach ($mustInstall in @('PCDisplaySwitch.ps1','Start-PCDisplaySwitch.ps1','Run-PCDisplaySwitch.vbs','Uninstall-PCDisplaySwitch.ps1','assets\pcdisplayswitch.ico')) {
        if (-not (Test-Path -LiteralPath (Join-Path $stagingRoot $mustInstall) -PathType Leaf)) {
            throw "Staged installation is incomplete: $mustInstall"
        }
    }

    $installedManifest = [ordered]@{
        name = 'PCDisplaySwitch'
        version = $buildVersion
        installed_at = (Get-Date).ToString('o')
        install_root = $installRoot
        user_data = (Join-Path $env:LOCALAPPDATA 'PCDisplaySwitch')
        channel = $buildChannel.ToLowerInvariant()
        launcher = $(if ($ExePath) { 'PCDisplaySwitch.exe' } else { 'Run-PCDisplaySwitch.vbs' })
        install_scope = 'current-user'
    }
    $installedManifest | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $stagingRoot 'installed.json') -Encoding UTF8

    # Create shortcuts before the directory swap. Their targets point at the final path.
    $wscript = Join-Path $env:WINDIR 'System32\wscript.exe'
    if ($ExePath) {
        $launchTarget = Join-Path $installRoot 'PCDisplaySwitch.exe'
        $appArguments = if ($StartMinimized) { '--start-minimized' } else { '' }
    } else {
        $launchTarget = $wscript
        $appArguments = '"' + (Join-Path $installRoot 'Run-PCDisplaySwitch.vbs') + '"'
        if ($StartMinimized) { $appArguments += ' --start-minimized' }
    }
    $iconPath = Join-Path $installRoot 'assets\pcdisplayswitch.ico'
    New-PCDisplaySwitchShortcut (Join-Path $startMenuFolder 'PCDisplaySwitch.lnk') $launchTarget $appArguments $installRoot $iconPath 'PCDisplaySwitch · PC / Console Display Switcher'

    $powershell = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $uninstallScript = Join-Path $installRoot 'Uninstall-PCDisplaySwitch.ps1'
    $uninstallArgs = '-NoLogo -NoProfile -ExecutionPolicy Bypass -File "' + $uninstallScript + '"'
    New-PCDisplaySwitchShortcut (Join-Path $startMenuFolder 'Uninstall PCDisplaySwitch.lnk') $powershell $uninstallArgs $env:TEMP $iconPath 'Uninstall PCDisplaySwitch'

    if ($CreateDesktopShortcut) {
        New-PCDisplaySwitchShortcut (Join-Path $desktopPath 'PCDisplaySwitch.lnk') $launchTarget $appArguments $installRoot $iconPath 'PCDisplaySwitch · PC / Console Display Switcher'
    }

    if (Test-Path -LiteralPath $previousRoot) { Remove-Item -LiteralPath $previousRoot -Recurse -Force }
    if (Test-Path -LiteralPath $installRoot) { Move-Item -LiteralPath $installRoot -Destination $previousRoot -Force }
    try {
        Move-Item -LiteralPath $stagingRoot -Destination $installRoot -Force
    } catch {
        if (-not (Test-Path -LiteralPath $installRoot) -and (Test-Path -LiteralPath $previousRoot)) {
            Move-Item -LiteralPath $previousRoot -Destination $installRoot -Force
        }
        throw
    }
    if (Test-Path -LiteralPath $previousRoot) {
        try { Remove-Item -LiteralPath $previousRoot -Recurse -Force -ErrorAction Stop }
        catch { Write-Warning ('The new installation is active, but the previous-version backup could not be removed: ' + $_.Exception.Message) }
    }
} catch {
    if (Test-Path -LiteralPath $stagingRoot) { Remove-Item -LiteralPath $stagingRoot -Recurse -Force -ErrorAction SilentlyContinue }
    throw
}

Write-Host ''
Write-Host ('PCDisplaySwitch {0} ({1}) installed for the current Windows user.' -f $buildVersion, $buildChannel) -ForegroundColor Green
Write-Host ("Install path: {0}" -f $installRoot)
Write-Host ("User settings and logs: {0}" -f (Join-Path $env:LOCALAPPDATA 'PCDisplaySwitch'))
Write-Host ("Start Menu: {0}" -f (Join-Path $startMenuFolder 'PCDisplaySwitch.lnk'))
Write-Host 'No administrator permission is required.'
Write-Host 'Dastkhat and verified NirSoft tools are downloaded from their official sources when needed.'
$signature = $null
if ($ExePath) { try { $signature = Get-AuthenticodeSignature -LiteralPath $ExePath -ErrorAction Stop } catch { $signature = $null } }
if ($signature -and [string]$signature.Status -eq 'Valid' -and $signature.SignerCertificate) {
    Write-Host ('PCDisplaySwitch.exe has a valid Authenticode signature. Signer: ' + $signature.SignerCertificate.Subject) -ForegroundColor Green
} else {
    Write-Host 'PCDisplaySwitch.exe does not carry a valid Authenticode signature; the publisher is not verified and Windows SmartScreen may show a warning on first launch.' -ForegroundColor Yellow
}

if ($Launch) {
    if ($ExePath) {
        $launchArgs = @(); if ($StartMinimized) { $launchArgs += '--start-minimized' }
        if ($launchArgs.Count -gt 0) { Start-Process -FilePath (Join-Path $installRoot 'PCDisplaySwitch.exe') -ArgumentList $launchArgs -WorkingDirectory $installRoot }
        else { Start-Process -FilePath (Join-Path $installRoot 'PCDisplaySwitch.exe') -WorkingDirectory $installRoot }
    } else {
        $arguments = '"' + (Join-Path $installRoot 'Run-PCDisplaySwitch.vbs') + '"'
        if ($StartMinimized) { $arguments += ' --start-minimized' }
        Start-Process -FilePath $wscript -ArgumentList $arguments -WorkingDirectory $installRoot
    }
}
