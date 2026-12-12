# PCDisplaySwitch 0.2.13 - Safe PC display recovery
# Reattaches the ASUS Windows display output and restores the saved PC primary display.
# This script intentionally does NOT change monitor input (DDC/CI), color, refresh rate, or NVIDIA settings.
[CmdletBinding()]
param(
    [switch]$ApplySavedLayout
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

function Write-State([string]$Message, [ConsoleColor]$Color = [ConsoleColor]::Gray) {
    Write-Host $Message -ForegroundColor $Color
}
function Quote-Arg([string]$Value) {
    if ($Value -notmatch '[\s"]') { return $Value }
    return '"' + ($Value -replace '(\\*)"', '$1$1\"' -replace '(\\+)$', '$1$1') + '"'
}
function Invoke-Mmt([string]$Path, [string[]]$Arguments) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $Path
    $psi.Arguments = (($Arguments | ForEach-Object { Quote-Arg ([string]$_) }) -join ' ')
    $psi.WorkingDirectory = Split-Path -Parent $Path
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $process = New-Object System.Diagnostics.Process
    $process.StartInfo = $psi
    try {
        if (-not $process.Start()) { throw 'MultiMonitorTool could not be started.' }
        $outTask = $process.StandardOutput.ReadToEndAsync()
        $errTask = $process.StandardError.ReadToEndAsync()
        if (-not $process.WaitForExit(20000)) {
            try { $process.Kill() } catch { }
            throw 'MultiMonitorTool timed out.'
        }
        $process.WaitForExit()
        return [pscustomobject]@{ ExitCode = $process.ExitCode; StdOut = $outTask.GetAwaiter().GetResult(); StdErr = $errTask.GetAwaiter().GetResult() }
    } finally { $process.Dispose() }
}

try {
    if ($PSVersionTable.PSVersion.Major -ne 5) { throw 'Run this recovery script with Windows PowerShell 5.1 (powershell.exe), not PowerShell 7.' }
    $appRoot = Join-Path $env:LOCALAPPDATA 'PCDisplaySwitch'
    $settingsPath = Join-Path $appRoot 'settings.json'
    $mainScript = Join-Path $PSScriptRoot 'PCDisplaySwitch.ps1'
    $toolPath = Join-Path $appRoot 'Tools\MultiMonitorTool\MultiMonitorTool.exe'
    $layoutPath = Join-Path $appRoot 'pc-layout.cfg'
    if (-not (Test-Path -LiteralPath $settingsPath -PathType Leaf)) { throw "PCDisplaySwitch settings not found: $settingsPath. Run PCDisplaySwitch once and configure the monitors first." }
    if (-not (Test-Path -LiteralPath $toolPath -PathType Leaf)) {
        $toolPath = Get-ChildItem -LiteralPath (Join-Path $appRoot 'Tools') -Filter 'MultiMonitorTool.exe' -File -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty FullName
    }
    if (-not $toolPath -or -not (Test-Path -LiteralPath $toolPath -PathType Leaf)) { throw 'MultiMonitorTool is not installed. Open PCDisplaySwitch Setup and install the official NirSoft tool first.' }
    $toolItem = Get-Item -LiteralPath $toolPath
    $toolHash = (Get-FileHash -LiteralPath $toolPath -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($toolItem.Length -ne 162816 -or $toolHash -ne '99b472f85fd905d7ffea461f80362ca1ddfbb13b958f21b14d8c94b542d938da') { throw 'MultiMonitorTool failed the PCDisplaySwitch pinned size/SHA-256 check; no display commands were sent.' }
    $settings = Get-Content -LiteralPath $settingsPath -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop
    $asusId = [string]$settings.AsusDeviceId
    $asusName = [string]$settings.AsusFriendlyName
    $primaryId = [string]$settings.PcPrimaryDeviceId
    if ([string]::IsNullOrWhiteSpace($asusId)) { throw 'ASUS physical Monitor ID is missing in PCDisplaySwitch settings.' }
    if ([string]::IsNullOrWhiteSpace($primaryId)) { throw 'Saved PC primary Monitor ID is missing. Do not guess the primary display.' }
    if (-not (Test-Path -LiteralPath $mainScript -PathType Leaf)) { throw 'PCDisplaySwitch.ps1 was not found next to this recovery script.' }

    $mainText = Get-Content -LiteralPath $mainScript -Raw -Encoding UTF8
    $nativeMatch = [regex]::Match($mainText, "(?s)\`$NativeSource\s*=\s*@'\r?\n(.*?)\r?\n'@")
    if (-not $nativeMatch.Success) { throw 'Could not extract the validated Windows monitor enumerator from PCDisplaySwitch.ps1.' }
    if (-not ('PCDisplaySwitchNative.Native' -as [type])) {
        Add-Type -TypeDefinition $nativeMatch.Groups[1].Value -Language CSharp -ErrorAction Stop
    }

    function Get-TargetDisplay([string]$DeviceId, [string]$FriendlyName) {
        $all = @([PCDisplaySwitchNative.Native]::EnumerateDisplays())
        $match = $all | Where-Object { $_.DeviceId -and $_.DeviceId.Equals($DeviceId, [StringComparison]::OrdinalIgnoreCase) } | Select-Object -First 1
        if (-not $match -and $FriendlyName) { $match = $all | Where-Object { $_.FriendlyName -and $_.FriendlyName.Equals($FriendlyName, [StringComparison]::OrdinalIgnoreCase) } | Select-Object -First 1 }
        return $match
    }
    function Wait-Target([bool]$ExpectedAttached, [int]$TimeoutMs = 8000) {
        $timer = [Diagnostics.Stopwatch]::StartNew()
        do {
            $display = Get-TargetDisplay $asusId $asusName
            if ($display -and [bool]$display.AttachedToDesktop -eq $ExpectedAttached) { return $display }
            Start-Sleep -Milliseconds 300
        } while ($timer.ElapsedMilliseconds -lt $TimeoutMs)
        return (Get-TargetDisplay $asusId $asusName)
    }

    $reportDir = Join-Path $appRoot 'diagnostics'
    New-Item -ItemType Directory -Force -Path $reportDir | Out-Null
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $reportPath = Join-Path $reportDir ('pc-display-recovery-' + $stamp + '.txt')
    $before = Get-TargetDisplay $asusId $asusName
    $beforeState = if ($before) { 'Found=' + $true + '; Attached=' + $before.AttachedToDesktop + '; GDI=' + $before.GdiName + '; Primary=' + $before.IsPrimary } else { 'Found=False' }
    @(
        'PCDisplaySwitch PC display recovery (no DDC/CI writes)',
        ('Timestamp=' + (Get-Date -Format o)),
        ('ASUS=' + $asusName),
        ('ASUS_ID=' + $asusId),
        ('PC_PRIMARY_ID=' + $primaryId),
        ('Before=' + $beforeState),
        ('MultiMonitorTool=' + $toolPath)
    ) | Set-Content -LiteralPath $reportPath -Encoding UTF8

    if (-not $before -or -not $before.AttachedToDesktop) {
        Write-State 'ASUS is not attached to the Windows desktop. Trying targeted /enable...' Yellow
        $enable = Invoke-Mmt $toolPath @('/enable', $asusId)
        Add-Content -LiteralPath $reportPath -Value ('EnableExit=' + $enable.ExitCode + '; StdErr=' + $enable.StdErr)
        $afterEnable = Wait-Target $true 8000
        if (-not $afterEnable -or -not $afterEnable.AttachedToDesktop) {
            Write-State 'Targeted /enable did not reattach ASUS. Trying /EnableAtPosition as a recovery fallback...' Yellow
            $position = Invoke-Mmt $toolPath @('/EnableAtPosition', $asusId, '0', '0')
            Add-Content -LiteralPath $reportPath -Value ('EnableAtPositionExit=' + $position.ExitCode + '; StdErr=' + $position.StdErr)
            $afterPosition = Wait-Target $true 9000
            if (-not $afterPosition -or -not $afterPosition.AttachedToDesktop) {
                $diag = Join-Path $reportDir ('monitor-state-recovery-' + $stamp + '.csv')
                try { $null = Invoke-Mmt $toolPath @('/scomma', $diag) } catch { }
                Add-Content -LiteralPath $reportPath -Value ('Recovery=FAILED; MonitorSnapshot=' + $diag)
                throw "Windows still does not report ASUS as attached. Recovery report: $reportPath"
            }
        }
    }

    if ($ApplySavedLayout) {
        if (-not (Test-Path -LiteralPath $layoutPath -PathType Leaf)) { throw "Saved PC layout is missing: $layoutPath" }
        Write-State 'ApplySavedLayout was requested. This may re-enumerate the NVIDIA output and renegotiate display modes.' Yellow
        $load = Invoke-Mmt $toolPath @('/LoadConfig', $layoutPath)
        Add-Content -LiteralPath $reportPath -Value ('LoadConfigExit=' + $load.ExitCode + '; StdErr=' + $load.StdErr)
        Start-Sleep -Seconds 3
    }

    $primary = Get-TargetDisplay $primaryId ''
    if (-not $primary -or -not $primary.AttachedToDesktop) {
        throw 'Saved PC primary monitor is not attached. It was not changed to an assumed display.'
    }
    $setPrimary = Invoke-Mmt $toolPath @('/SetPrimary', $primaryId)
    Add-Content -LiteralPath $reportPath -Value ('SetPrimaryExit=' + $setPrimary.ExitCode + '; StdErr=' + $setPrimary.StdErr)
    Start-Sleep -Seconds 2
    $finalAsus = Get-TargetDisplay $asusId $asusName
    $finalPrimary = Get-TargetDisplay $primaryId ''
    Add-Content -LiteralPath $reportPath -Value ('FinalASUSAttached=' + [bool]($finalAsus -and $finalAsus.AttachedToDesktop))
    Add-Content -LiteralPath $reportPath -Value ('FinalPrimary=' + [string]($finalPrimary -and $finalPrimary.IsPrimary))
    if (-not $finalAsus -or -not $finalAsus.AttachedToDesktop -or -not $finalPrimary -or -not $finalPrimary.IsPrimary) {
        throw "Windows did not confirm the expected PC display state. Recovery report: $reportPath"
    }

    Write-State 'Windows display outputs are reattached and the saved PC primary display is active.' Green
    Write-State 'No monitor input, NVIDIA, refresh-rate, or color setting was changed.' Green
    Write-State 'Now use the ASUS physical OSD Input Select and choose DisplayPort. This script deliberately does not switch HDMI/DP.' Cyan
    Write-State ('REPORT=' + $reportPath) Cyan
    Write-State 'STATE=DONE' Green
    exit 0
} catch {
    Write-State ('RECOVERY FAILED: ' + $_.Exception.Message) Red
    Write-State 'No DDC/CI input command was sent by this script.' Yellow
    Write-State 'STATE=FAILED' Red
    exit 1
}
