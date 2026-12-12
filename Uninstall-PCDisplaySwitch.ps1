[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [switch]$RemoveUserData
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$installRoot = Join-Path $env:LOCALAPPDATA 'Programs\PCDisplaySwitch'
$startMenuFolder = Join-Path ([Environment]::GetFolderPath([Environment+SpecialFolder]::Programs)) 'PCDisplaySwitch'
$startupShortcut = Join-Path ([Environment]::GetFolderPath([Environment+SpecialFolder]::Startup)) 'PCDisplaySwitch.lnk'
$desktopShortcut = Join-Path ([Environment]::GetFolderPath([Environment+SpecialFolder]::DesktopDirectory)) 'PCDisplaySwitch.lnk'
$userDataRoot = Join-Path $env:LOCALAPPDATA 'PCDisplaySwitch'

# Do not remove files from beneath a running script host. Close PCDisplaySwitch first.
try {
    $running = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe' OR Name='pwsh.exe'" -ErrorAction Stop | Where-Object {
        $_.CommandLine -and $_.CommandLine.IndexOf((Join-Path $installRoot 'PCDisplaySwitch.ps1'), [StringComparison]::OrdinalIgnoreCase) -ge 0
    })
    $runningExe = @(Get-Process -Name 'PCDisplaySwitch' -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path.StartsWith($installRoot, [StringComparison]::OrdinalIgnoreCase) })
    if ($running.Count -gt 0 -or $runningExe.Count -gt 0) {
        throw 'PCDisplaySwitch is running from the installed folder. Close the application from its System Tray before uninstalling.'
    }
} catch {
    if ($_.Exception.Message -like 'PCDisplaySwitch is running*') { throw }
    throw ('Could not safely verify whether PCDisplaySwitch is running. Nothing was removed. Close PCDisplaySwitch and retry. ' + $_.Exception.Message)
}

function Test-PCDisplaySwitchShortcut([string]$ShortcutPath, [string]$ExpectedInstallRoot) {
    if (-not (Test-Path -LiteralPath $ShortcutPath -PathType Leaf)) { return $false }
    $wsh = New-Object -ComObject WScript.Shell
    $shortcut = $null
    try {
        $shortcut = $wsh.CreateShortcut($ShortcutPath)
        $target = [string]$shortcut.Arguments
        $targetPath = [string]$shortcut.TargetPath
        $vbsPath = Join-Path $ExpectedInstallRoot 'Run-PCDisplaySwitch.vbs'
        $exePath = Join-Path $ExpectedInstallRoot 'PCDisplaySwitch.exe'
        $uninstallScript = Join-Path $ExpectedInstallRoot 'Uninstall-PCDisplaySwitch.ps1'
        if ($targetPath -ieq $exePath) { return $true }
        if ($targetPath -match '(?i)wscript\.exe$' -and $target.IndexOf($vbsPath, [StringComparison]::OrdinalIgnoreCase) -ge 0) { return $true }
        return ($targetPath -match '(?i)powershell\.exe$' -and $target.IndexOf($uninstallScript, [StringComparison]::OrdinalIgnoreCase) -ge 0)
    } finally {
        if ($shortcut) { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($shortcut) }
        [void][Runtime.InteropServices.Marshal]::ReleaseComObject($wsh)
    }
}

# Decides what may be removed from the Start Menu folder. Only the two shortcuts PCDisplaySwitch creates, and only when
# they still point at this installation, are removable. The folder itself is removable only when nothing else remains.
function Get-PCDisplaySwitchStartMenuPlan([string]$Folder, [string]$ExpectedInstallRoot, [scriptblock]$IsOwned) {
    $plan = [pscustomobject]@{ Shortcuts = @(); RemoveFolder = $false; LeftBehind = @() }
    if (-not (Test-Path -LiteralPath $Folder -PathType Container)) { return $plan }
    $owned = New-Object System.Collections.Generic.List[string]
    foreach ($name in @('PCDisplaySwitch.lnk', 'Uninstall PCDisplaySwitch.lnk')) {
        $path = Join-Path $Folder $name
        if ((Test-Path -LiteralPath $path -PathType Leaf) -and (& $IsOwned $path $ExpectedInstallRoot)) { $owned.Add($path) }
    }
    $remaining = @(Get-ChildItem -LiteralPath $Folder -Force -ErrorAction SilentlyContinue | Where-Object { $owned -notcontains $_.FullName })
    $plan.Shortcuts = $owned.ToArray()
    $plan.LeftBehind = @($remaining | ForEach-Object { $_.Name })
    $plan.RemoveFolder = ($remaining.Count -eq 0)
    return $plan
}

if (Test-PCDisplaySwitchShortcut $startupShortcut $installRoot) {
    if ($PSCmdlet.ShouldProcess($startupShortcut, 'Remove PCDisplaySwitch auto-start shortcut')) {
        Remove-Item -LiteralPath $startupShortcut -Force
    }
}
if (Test-PCDisplaySwitchShortcut $desktopShortcut $installRoot) {
    if ($PSCmdlet.ShouldProcess($desktopShortcut, 'Remove PCDisplaySwitch desktop shortcut')) {
        Remove-Item -LiteralPath $desktopShortcut -Force
    }
}

$startMenuPlan = Get-PCDisplaySwitchStartMenuPlan $startMenuFolder $installRoot { param($Path, $Root) Test-PCDisplaySwitchShortcut $Path $Root }
foreach ($shortcutPath in $startMenuPlan.Shortcuts) {
    if ($PSCmdlet.ShouldProcess($shortcutPath, 'Remove PCDisplaySwitch Start Menu shortcut')) {
        Remove-Item -LiteralPath $shortcutPath -Force
    }
}
if ($startMenuPlan.RemoveFolder) {
    if ($PSCmdlet.ShouldProcess($startMenuFolder, 'Remove the now-empty PCDisplaySwitch Start Menu folder')) {
        Remove-Item -LiteralPath $startMenuFolder -Force
    }
} elseif ($startMenuPlan.LeftBehind.Count -gt 0) {
    Write-Host ('The Start Menu folder was kept because it contains files that PCDisplaySwitch did not create: ' + ($startMenuPlan.LeftBehind -join ', ')) -ForegroundColor Yellow
}
if (Test-Path -LiteralPath $installRoot -PathType Container) {
    if ($PSCmdlet.ShouldProcess($installRoot, 'Remove PCDisplaySwitch application files')) {
        Remove-Item -LiteralPath $installRoot -Recurse -Force
    }
}

if ($RemoveUserData -and (Test-Path -LiteralPath $userDataRoot -PathType Container)) {
    if ($PSCmdlet.ShouldProcess($userDataRoot, 'Permanently remove PCDisplaySwitch settings, tools, font cache and logs')) {
        Remove-Item -LiteralPath $userDataRoot -Recurse -Force
    }
}

Write-Host 'PCDisplaySwitch application files have been removed.' -ForegroundColor Green
if ($RemoveUserData) {
    Write-Host 'User settings, tools, font cache and logs were also selected for removal.' -ForegroundColor Yellow
} else {
    Write-Host 'User settings, calibration, logs and downloaded tools were preserved.'
    Write-Host 'To remove them explicitly, run Uninstall-PCDisplaySwitch.ps1 -RemoveUserData.'
}
