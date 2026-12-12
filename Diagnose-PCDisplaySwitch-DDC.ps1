# PCDisplaySwitch 0.2.13 - Read-only DDC/CI diagnostic
# Requires the user to select DP and HDMI manually using the ASUS physical OSD.
# It NEVER sends VCP writes and NEVER changes Windows display topology.
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

function Quote-Arg([string]$Value) {
    if ($Value -notmatch '[\s"]') { return $Value }
    return '"' + ($Value -replace '(\\*)"', '$1$1\"' -replace '(\\+)$', '$1$1') + '"'
}
function Invoke-Cmm([string]$Path, [string[]]$Arguments, [int]$TimeoutMs = 12000) {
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
        if (-not $process.Start()) { throw 'ControlMyMonitor could not be started.' }
        $outTask = $process.StandardOutput.ReadToEndAsync()
        $errTask = $process.StandardError.ReadToEndAsync()
        if (-not $process.WaitForExit($TimeoutMs)) {
            try { $process.Kill() } catch { }
            throw 'ControlMyMonitor timed out.'
        }
        $process.WaitForExit()
        return [pscustomobject]@{ ExitCode = $process.ExitCode; StdOut = $outTask.GetAwaiter().GetResult(); StdErr = $errTask.GetAwaiter().GetResult() }
    } finally { $process.Dispose() }
}
function Set-CmmByteMode([string]$Path, [bool]$OneByte) {
    $value = if ($OneByte) { '1' } else { '0' }
    $text = if (Test-Path -LiteralPath $Path -PathType Leaf) { [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::Default) } else { '' }
    $pattern = '(?im)^\s*UseOnlyOneByte\s*=.*$'
    if ($text -match $pattern) { $text = [regex]::Replace($text, $pattern, ('UseOnlyOneByte=' + $value)) }
    else {
        if ($text.Length -gt 0 -and -not $text.EndsWith("`r`n") -and -not $text.EndsWith("`n")) { $text += [Environment]::NewLine }
        $text += ('UseOnlyOneByte=' + $value + [Environment]::NewLine)
    }
    [System.IO.File]::WriteAllText($Path, $text, [System.Text.Encoding]::Default)
}

$cfgPath = $null
$cfgOriginalBytes = $null
$cfgExisted = $false
$cfgBackupPath = $null
try {
    if ($PSVersionTable.PSVersion.Major -ne 5) { throw 'Run this diagnostic using Windows PowerShell 5.1 (powershell.exe).' }
    $appRoot = Join-Path $env:LOCALAPPDATA 'PCDisplaySwitch'
    $settingsPath = Join-Path $appRoot 'settings.json'
    $mainScript = Join-Path $PSScriptRoot 'PCDisplaySwitch.ps1'
    if (-not (Test-Path -LiteralPath $settingsPath -PathType Leaf)) { throw "PCDisplaySwitch settings not found: $settingsPath" }
    if (-not (Test-Path -LiteralPath $mainScript -PathType Leaf)) { throw 'PCDisplaySwitch.ps1 is missing next to this diagnostic.' }
    if (Get-Process -Name 'ControlMyMonitor' -ErrorAction SilentlyContinue) { throw 'Close ControlMyMonitor GUI before running this diagnostic. The script will not terminate it.' }

    $settings = Get-Content -LiteralPath $settingsPath -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop
    $asusId = [string]$settings.AsusDeviceId
    $gdiName = [string]$settings.AsusGdiName
    if ([string]::IsNullOrWhiteSpace($asusId) -or [string]::IsNullOrWhiteSpace($gdiName)) { throw 'ASUS Device ID or saved GDI name is missing in PCDisplaySwitch settings.' }

    $toolRoot = Join-Path $appRoot 'Tools'
    $cmmPath = Join-Path $toolRoot 'ControlMyMonitor\ControlMyMonitor.exe'
    if (-not (Test-Path -LiteralPath $cmmPath -PathType Leaf)) {
        $cmmPath = Get-ChildItem -LiteralPath $toolRoot -Filter 'ControlMyMonitor.exe' -File -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty FullName
    }
    if (-not $cmmPath -or -not (Test-Path -LiteralPath $cmmPath -PathType Leaf)) { throw 'ControlMyMonitor was not found. Open PCDisplaySwitch Setup and install it first.' }

    # Confirm that the ASUS display output is active in Windows before reading DDC/CI.
    $nativeText = Get-Content -LiteralPath $mainScript -Raw -Encoding UTF8
    $nativeMatch = [regex]::Match($nativeText, "(?s)\`$NativeSource\s*=\s*@'\r?\n(.*?)\r?\n'@")
    if (-not $nativeMatch.Success) { throw 'Cannot find the validated monitor enumerator in PCDisplaySwitch.ps1.' }
    if (-not ('PCDisplaySwitchNative.Native' -as [type])) { Add-Type -TypeDefinition $nativeMatch.Groups[1].Value -Language CSharp -ErrorAction Stop }
    $asus = @([PCDisplaySwitchNative.Native]::EnumerateDisplays()) | Where-Object { $_.DeviceId -and $_.DeviceId.Equals($asusId, [StringComparison]::OrdinalIgnoreCase) } | Select-Object -First 1
    if (-not $asus -or -not $asus.AttachedToDesktop) { throw 'ASUS is not currently attached to the Windows desktop. First use Recover-PC-Display.ps1, then choose Extend in Windows.' }

    $cfgPath = Join-Path (Split-Path -Parent $cmmPath) 'ControlMyMonitor.cfg'
    $cfgExisted = Test-Path -LiteralPath $cfgPath -PathType Leaf
    if ($cfgExisted) { $cfgOriginalBytes = [System.IO.File]::ReadAllBytes($cfgPath) }
    $reportDir = Join-Path $appRoot 'diagnostics'
    New-Item -ItemType Directory -Force -Path $reportDir | Out-Null
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $reportPath = Join-Path $reportDir ('ddc-input-readonly-' + $stamp + '.txt')
    if ($cfgExisted) {
        $cfgBackupPath = Join-Path $reportDir ('ControlMyMonitor.cfg.backup-' + $stamp)
        [System.IO.File]::WriteAllBytes($cfgBackupPath, $cfgOriginalBytes)
    }

    @(
        'PCDisplaySwitch read-only DDC/CI diagnostic',
        ('Timestamp=' + (Get-Date -Format o)),
        ('ASUS=' + [string]$asus.FriendlyName),
        ('ASUS_ID=' + $asusId),
        ('GDI=' + [string]$asus.GdiName),
        ('ControlMyMonitor=' + $cmmPath),
        'Monitor interaction is read-only; only ControlMyMonitor local byte-mode config is temporarily changed and restored.',
        'Do not interpret the ControlMyMonitor /GetValue process exit code or raw VCP CSV code as an HDMI/DP mapping without comparing the two manual OSD states.',
        ('OriginalConfigExisted=' + $cfgExisted),
        ('ConfigBackup=' + $cfgBackupPath)
    ) | Set-Content -LiteralPath $reportPath -Encoding UTF8

    $monitorStrings = @($asusId, ([string]$asus.GdiName + '\Monitor0')) | Select-Object -Unique
    foreach ($inputLabel in @('DisplayPort', 'HDMI')) {
        Write-Host ''
        Write-Host ('Manually select ' + $inputLabel + ' using the ASUS monitor OSD. Do not use PCDisplaySwitch input buttons.') -ForegroundColor Cyan
        Write-Host 'Wait 5 seconds after the OSD selection, then press Enter. Press Ctrl+C to cancel.' -ForegroundColor Yellow
        [void](Read-Host 'Press Enter after selecting the input')
        $nativeInfo = [PCDisplaySwitchNative.Native]::ReadInputInfo([string]$asus.GdiName)
        $nativeValue = if ($nativeInfo.CurrentValueAvailable) { '0x{0:X8}' -f [uint32]$nativeInfo.CurrentValue } else { 'UNAVAILABLE' }
        $nativeSupported = if ($nativeInfo.SupportedValues.Count -gt 0) { (@($nativeInfo.SupportedValues | ForEach-Object { '0x{0:X2}' -f [uint32]$_ }) -join ',') } else { 'UNAVAILABLE' }
        Add-Content -LiteralPath $reportPath -Value ('NATIVE DXVA2 Input=' + $inputLabel + '; GDI=' + $asus.GdiName + '; Current=' + $nativeValue + '; Supported=' + $nativeSupported + '; Error=' + $nativeInfo.Error)
        foreach ($oneByte in @($false, $true)) {
            $modeValue = if ($oneByte) { 1 } else { 0 }
            Set-CmmByteMode $cfgPath $oneByte
            Start-Sleep -Milliseconds 400
            Add-Content -LiteralPath $reportPath -Value ''
            Add-Content -LiteralPath $reportPath -Value ('===== MANUAL INPUT=' + $inputLabel + '; UseOnlyOneByte=' + $modeValue + ' =====')
            foreach ($monitorString in $monitorStrings) {
                $get = Invoke-Cmm $cmmPath @('/GetValue', $monitorString, '60')
                Add-Content -LiteralPath $reportPath -Value ('GETVALUE Monitor=' + $monitorString + '; ProcessExitCodeAsVcpValue=' + $get.ExitCode + '; StdOut=' + $get.StdOut.Trim() + '; StdErr=' + $get.StdErr.Trim())
                $safeName = if ($monitorString -like '\\.*') { 'GDI' } else { 'PhysicalID' }
                $csvPath = Join-Path $reportDir ('ddc-' + $inputLabel + '-onebyte' + $modeValue + '-' + $safeName + '-' + $stamp + '.csv')
                $export = Invoke-Cmm $cmmPath @('/scomma', $csvPath, $monitorString)
                if (-not (Test-Path -LiteralPath $csvPath -PathType Leaf) -or (Get-Item -LiteralPath $csvPath).Length -lt 8) {
                    Add-Content -LiteralPath $reportPath -Value ('EXPORT_FAILED Monitor=' + $monitorString + '; ExitCode=' + $export.ExitCode + '; StdOut=' + $export.StdOut.Trim() + '; StdErr=' + $export.StdErr.Trim())
                } else {
                    $rows = @(Import-Csv -LiteralPath $csvPath)
                    $vcpRow = $null
                    foreach ($row in $rows) {
                        $props = @($row.PSObject.Properties)
                        $codeProperty = $props | Where-Object { ($_.Name -replace '[^a-zA-Z0-9]', '').ToLowerInvariant() -in @('vcpcode','code') } | Select-Object -First 1
                        if (-not $codeProperty) { continue }
                        $rawCode = [string]$codeProperty.Value
                        $parsedCode = $null
                        if ($rawCode -match '^\s*0x([0-9a-f]+)\s*$') { $parsedCode = [Convert]::ToInt32($Matches[1], 16) }
                        elseif ($rawCode -match '^\s*[0-9]+\s*$') { $parsedCode = [int]$rawCode }
                        elseif ($rawCode -match '^\s*[0-9a-f]+\s*$') { $parsedCode = [Convert]::ToInt32($rawCode.Trim(), 16) }
                        if ($null -ne $parsedCode -and $parsedCode -eq 0x60) { $vcpRow = $row; break }
                    }
                    if ($vcpRow) {
                        $currentProperty = @($vcpRow.PSObject.Properties) | Where-Object { ($_.Name -replace '[^a-zA-Z0-9]', '').ToLowerInvariant() -in @('currentvalue','current') } | Select-Object -First 1
                        $currentText = if ($currentProperty) { [string]$currentProperty.Value } else { 'CURRENT_VALUE_COLUMN_NOT_FOUND' }
                        Add-Content -LiteralPath $reportPath -Value ('VCP60_ROW_CANDIDATE Monitor=' + $monitorString + '; InputWasManuallySelected=' + $inputLabel + '; CurrentValue=' + $currentText + '; RawProperties=' + (($vcpRow.PSObject.Properties | ForEach-Object { $_.Name + '=' + [string]$_.Value }) -join '|') + '; CodeInterpretation=raw-value-retained-no-input-source-inference; Csv=' + $csvPath)
                    } else {
                        Add-Content -LiteralPath $reportPath -Value ('VCP60_ROW_NOT_FOUND Monitor=' + $monitorString + '; Csv=' + $csvPath)
                    }
                }
                Add-Content -LiteralPath $reportPath -Value ('EXPORT Monitor=' + $monitorString + '; ExitCode=' + $export.ExitCode + '; Csv=' + $csvPath + '; StdErr=' + $export.StdErr.Trim())
            }
        }
    }
    Write-Host ''
    Write-Host 'DDC diagnostic completed. The ControlMyMonitor.cfg file will now be restored exactly.' -ForegroundColor Green
    Write-Host ('REPORT=' + $reportPath) -ForegroundColor Cyan
    Write-Host 'STATE=DONE' -ForegroundColor Green
} catch {
    Write-Host ('DIAGNOSTIC FAILED: ' + $_.Exception.Message) -ForegroundColor Red
    Write-Host 'STATE=FAILED' -ForegroundColor Red
    exit 1
} finally {
    if ($cfgPath) {
        try {
            if ($cfgExisted) { [System.IO.File]::WriteAllBytes($cfgPath, $cfgOriginalBytes) }
            elseif (Test-Path -LiteralPath $cfgPath -PathType Leaf) { Remove-Item -LiteralPath $cfgPath -Force }
        } catch { Write-Host ('WARNING: Could not restore ControlMyMonitor.cfg: ' + $_.Exception.Message) -ForegroundColor Red }
    }
}
