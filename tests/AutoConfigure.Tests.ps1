# Hardware-independent tests for the automatic input (section 2) logic of "Configure automatically".
# Real functions are extracted from the main script by AST; monitor I/O is simulated.
param([string]$MainScript = (Join-Path (Split-Path -Parent $PSScriptRoot) 'PCDisplaySwitch.ps1'))
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$failures = New-Object System.Collections.Generic.List[string]
function Assert-That([bool]$Condition, [string]$Name) { if ($Condition) { Write-Host "PASS: $Name" } else { Write-Host "FAIL: $Name"; $failures.Add($Name) } }
if (-not ('System.Windows.MessageBoxResult' -as [type])) { Add-Type 'namespace System.Windows { public enum MessageBoxResult { None = 0, OK = 1, Cancel = 2, Yes = 6, No = 7 } }' }

$tokens = $null; $errors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($MainScript, [ref]$tokens, [ref]$errors)
foreach ($n in 'Invoke-InputSwitchWithRetry', 'Get-GdiDisplayNumber', 'Get-OrderedAttachedDisplays', 'Get-AutoRoleAssignment', 'Convert-InputCodeToValue', 'Clear-InputVisualConfirmations', 'Test-InputVisualConfirmation', 'Set-InputConfirmationFromReadback', 'Get-AutoInputCandidates', 'Invoke-AutoHdmiVerification', 'Confirm-InputSwitch') {
    $fn = $ast.Find({ param($x) $x -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $x.Name -eq $n }, $true)
    if (-not $fn) { Assert-That $false "Function exists: $n"; continue }
    . ([scriptblock]::Create($fn.Extent.Text))
}

$D1 = 'MONITOR\AAA0001\{g}\0001'
function Reset-State {
    $script:Settings = [ordered]@{ DisplayPortInputValue = '0x0F'; HdmiInputValue = '0x11'; InputVisualConfirmationDeviceId = ''
        DisplayPortVisualConfirmedCode = ''; HdmiVisualConfirmedCode = ''; DisplayPortVisualConfirmedAt = ''; HdmiVisualConfirmedAt = ''
        InputValuesConfirmed = $true; InputMappingReviewed = $false; LastMode = 'UNKNOWN'; DisplayPortConfirmMethod = ''; HdmiConfirmMethod = ''
        AsusFriendlyName = 'Monitor One'; AsusDeviceId = $D1; AsusGdiName = '\\.\DISPLAY1' }
    $script:Sent = New-Object System.Collections.Generic.List[string]
    $script:MessageShown = 0
}
function Write-AppLog([string]$m) { }
function Save-Settings { }
function Show-Message { $script:MessageShown++; return [System.Windows.MessageBoxResult]::No }
function Clear-InputVisualConfirmationForMode([string]$m, [string]$r) { Clear-InputVisualConfirmations $r }
function Exact([uint32]$v) { [pscustomobject]@{ Verified = $true; Readable = $true; CurrentValue = $v; CurrentValueHex = ('0x{0:X8}' -f $v); Backend = 'DXVA2-full-DWORD'; CmmValue = $null } }
function Mismatch([uint32]$v) { [pscustomobject]@{ Verified = $false; Readable = $true; CurrentValue = $v; CurrentValueHex = ('0x{0:X8}' -f $v); Backend = 'DXVA2-full-DWORD-mismatch'; CmmValue = $null } }
$None = [pscustomobject]@{ Verified = $false; Readable = $false; CurrentValue = $null; CurrentValueHex = ''; Backend = 'unavailable'; CmmValue = $null }
function Live([uint32]$v) { [pscustomobject]@{ Readable = $true; Value = $v } }
$NoLive = [pscustomobject]@{ Readable = $false; Value = $null }

# ---- candidate selection ----
$c = Get-AutoInputCandidates ([uint32[]]@(0x0F, 0x11, 0x12)) $NoLive '' $false '' $false
Assert-That ($c.Dp -eq 0x0F -and $c.Hdmi -eq 0x11) 'Capabilities list: DP=0x0F, HDMI=0x11'
$c = Get-AutoInputCandidates ([uint32[]]@()) (Live 0x0F) '' $false '' $false
Assert-That ($c.Dp -eq 0x0F -and $c.Hdmi -eq 0x11 -and $c.HdmiWhy -match 'MCCS') 'No capability list: DP from live read-back, HDMI from the MCCS standard code'
$c = Get-AutoInputCandidates ([uint32[]]@()) (Live 0x05) '' $false '' $false
Assert-That ($null -eq $c.Dp) 'Non-standard live value (0x05) is never used as the DP code'
$c = Get-AutoInputCandidates ([uint32[]]@(0x0F)) $NoLive '' $false '' $false
Assert-That ($c.Dp -eq 0x0F -and $null -eq $c.Hdmi) 'Capability list without any HDMI code: HDMI is not guessed'
$c = Get-AutoInputCandidates ([uint32[]]@(0x10, 0x12)) (Live 0x10) '' $false '' $false
Assert-That ($c.Dp -eq 0x10 -and $c.Hdmi -eq 0x12) 'DisplayPort-2 / HDMI-2 monitors are handled from reported values'
$c = Get-AutoInputCandidates ([uint32[]]@(0x0F)) $NoLive '0x0F' $true '0x0F' $true
Assert-That ($null -eq $c.Hdmi) 'HDMI code identical to DP is rejected'

# ---- confirmation only from exact DXVA2 read-back ----
Reset-State
Assert-That (-not (Set-InputConfirmationFromReadback 'DP' $D1 (Mismatch 0x05))) 'Read-back mismatch does not confirm'
Assert-That (-not (Set-InputConfirmationFromReadback 'DP' $D1 $None)) 'Unreadable monitor does not confirm'
Assert-That (-not (Set-InputConfirmationFromReadback 'DP' $D1 ([pscustomobject]@{ Verified = $true; Readable = $true; CurrentValue = 15; CurrentValueHex = '0x0F'; Backend = 'ControlMyMonitor-one-byte-exact'; CmmValue = 15 }))) 'One-byte ControlMyMonitor read-back does not confirm'
Assert-That ((Set-InputConfirmationFromReadback 'DP' $D1 (Exact 0x0F)) -and (Test-InputVisualConfirmation 'DP' $D1) -and -not $script:Settings.InputMappingReviewed) 'Exact DXVA2 read-back confirms DP; map not yet reviewed'
Assert-That ((Set-InputConfirmationFromReadback 'HDMI' $D1 (Exact 0x11)) -and $script:Settings.InputMappingReviewed -and (Test-InputVisualConfirmation 'DP' $D1)) 'Confirming HDMI as well completes the reviewed input map and keeps DP'

# ---- forced confirmation: exact read-back replaces the Yes/No popup only when asked ----
Reset-State
Assert-That ((Confirm-InputSwitch 'DP' 'Monitor One' $D1 (Exact 0x0F) -ForceVisualConfirmation -AcceptExactReadback) -and $script:MessageShown -eq 0) 'Auto mode: exact read-back accepted without any popup'
Reset-State
$r = Confirm-InputSwitch 'DP' 'Monitor One' $D1 (Exact 0x0F) -ForceVisualConfirmation
Assert-That ($script:MessageShown -eq 1 -and -not $r) 'Manual mode (no switch): the physical Yes/No question is still asked'
Reset-State
$r = Confirm-InputSwitch 'DP' 'Monitor One' $D1 (Mismatch 0x05) -ForceVisualConfirmation -AcceptExactReadback
Assert-That ($script:MessageShown -eq 1 -and -not $r) 'Auto mode with a mismatching read-back falls back to the physical question'

# ---- automatic HDMI verification ----
function Find-SelectedDisplay([string]$f, [string]$id, [string]$g) { [pscustomobject]@{ FriendlyName = 'Monitor One'; DeviceId = $D1; GdiName = '\\.\DISPLAY1'; AttachedToDesktop = $true } }
function Set-MonitorInputSource([string]$DeviceId, [string]$GdiName, [uint32]$Value) {
    $script:Sent.Add(('0x{0:X2}' -f $Value)); if ($script:ThrowOn -and ('0x{0:X2}' -f $Value) -eq $script:ThrowOn) { throw 'CMM failed' }; return 'ok'
}
$script:Plan = @{}
function Wait-MonitorInputValue([string]$f, [string]$id, [string]$g, [uint32]$Expected, [int]$t) { return $script:Plan[('0x{0:X2}' -f $Expected)].Invoke() }
$script:ThrowOn = $null

Reset-State; $null = Set-InputConfirmationFromReadback 'DP' $D1 (Exact 0x0F)
$script:Plan = @{ '0x11' = { Exact 0x11 }; '0x0F' = { Exact 0x0F } }
$r = Invoke-AutoHdmiVerification
Assert-That ($r.Confirmed -and $r.Restored -and ($script:Sent -join ',') -eq '0x11,0x0F' -and $script:Settings.InputMappingReviewed) 'HDMI test: exact read-back confirms HDMI, input returns to DP, map reviewed'

Reset-State; $null = Set-InputConfirmationFromReadback 'DP' $D1 (Exact 0x0F)
$script:Plan = @{ '0x11' = { $None }; '0x0F' = { Exact 0x0F } }
$r = Invoke-AutoHdmiVerification
Assert-That (-not $r.Confirmed -and $r.Restored -and $script:Sent[-1] -eq '0x0F' -and -not $script:Settings.InputMappingReviewed) 'HDMI test without read-back (display detached): not confirmed, but input is restored to DP'

Reset-State; $null = Set-InputConfirmationFromReadback 'DP' $D1 (Exact 0x0F)
$script:Plan = @{ '0x11' = { Exact 0x11 }; '0x0F' = { Exact 0x0F } }; $script:ThrowOn = '0x11'
$r = Invoke-AutoHdmiVerification
Assert-That (-not $r.Confirmed -and $script:Sent[-1] -eq '0x0F' -and $r.Restored) 'HDMI command failure still triggers the return to DP (finally)'
$script:ThrowOn = $null

Reset-State; $null = Set-InputConfirmationFromReadback 'DP' $D1 (Exact 0x0F)
$script:Plan = @{ '0x11' = { Exact 0x11 }; '0x0F' = { Mismatch 0x05 } }
$r = Invoke-AutoHdmiVerification
Assert-That (-not $r.Restored -and -not $r.Confirmed -and -not $script:Settings.InputMappingReviewed -and (($script:Sent | Where-Object { $_ -eq '0x0F' }).Count -eq 2)) 'Unverified return to DP is retried once, reported as not restored, and must not confirm HDMI or the input map'

Reset-State
$script:Plan = @{ '0x11' = { Exact 0x11 }; '0x0F' = { Exact 0x0F } }
$r = Invoke-AutoHdmiVerification
Assert-That (-not $r.Attempted -and $script:Sent.Count -eq 0) 'HDMI test is skipped (no input command sent) when DP is not confirmed'


# ---- role assignment: Monitor 1 (console/HDMI, PC primary) vs Monitor 2 (show only on 2) ----
function Disp([string]$Id, [string]$Name, [string]$Gdi, [bool]$Attached = $true) { [pscustomobject]@{ DeviceId = $Id; FriendlyName = $Name; GdiName = $Gdi; AttachedToDesktop = $Attached } }
$A = Disp 'ID-A' 'Display A' '\\.\DISPLAY1'; $B = Disp 'ID-B' 'Display B' '\\.\DISPLAY2'
$r = Get-AutoRoleAssignment @($B, $A) @()
Assert-That ($r.First.DeviceId -eq 'ID-A' -and $r.Second.DeviceId -eq 'ID-B' -and $r.Method -eq 'display-number') 'Roles: lowest Windows display number is Monitor 1, regardless of enumeration order'
$r = Get-AutoRoleAssignment @($A, $B) @('ID-B')
Assert-That ($r.First.DeviceId -eq 'ID-B' -and $r.Second.DeviceId -eq 'ID-A' -and $r.Method -eq 'ddc-input-capability') 'Roles: the only display with DP+HDMI DDC/CI inputs is Monitor 1 even if it is DISPLAY2'
$r = Get-AutoRoleAssignment @($B, $A) @('ID-A', 'ID-B')
Assert-That ($r.First.DeviceId -eq 'ID-A' -and $r.Method -eq 'display-number') 'Roles: both capable -> display number decides'
$r = Get-AutoRoleAssignment @((Disp 'ID-X' 'X' '\\.\DISPLAY10'), (Disp 'ID-Y' 'Y' '\\.\DISPLAY2')) @()
Assert-That ($r.First.DeviceId -eq 'ID-Y') 'Roles: DISPLAY2 sorts before DISPLAY10 (numeric, not text)'
$r = Get-AutoRoleAssignment @($A, (Disp 'ID-B' 'Display B' '\\.\DISPLAY2' $false)) @()
Assert-That (-not $r.First -and -not $r.Second -and $r.Method -eq 'need-two-active-displays') 'Roles: a detached display never gets a role (single-monitor operation)'
$r = Get-AutoRoleAssignment @((Disp 'ID-P' 'P' 'weird'), (Disp 'ID-Q' 'Q' 'weird')) @()
Assert-That ($r.First.DeviceId -eq 'ID-P' -and $r.Second.DeviceId -eq 'ID-Q') 'Roles: unparsable GDI names keep the original order (stable tie-break)'


# ---- false-success guard: a read-back based confirmation never hides a later failure ----
Reset-State; $null = Set-InputConfirmationFromReadback 'DP' $D1 (Exact 0x0F)
$r = Confirm-InputSwitch 'DP' 'Monitor One' $D1 (Mismatch 0x05)
Assert-That ($script:MessageShown -eq 1 -and -not $r) 'Read-back-based calibration + live mismatch is NOT accepted silently (the physical question is asked)'
Reset-State; $null = Set-InputConfirmationFromReadback 'DP' $D1 $null 2>$null
$script:Settings.InputVisualConfirmationDeviceId = $D1; $script:Settings.DisplayPortVisualConfirmedCode = '0x0F'; $script:Settings.DisplayPortVisualConfirmedAt = '2026-01-01T00:00:00'   # legacy user-visual calibration
$r = Confirm-InputSwitch 'DP' 'Monitor One' $D1 (Mismatch 0x05)
Assert-That ($r -and $script:MessageShown -eq 0) 'Legacy user-confirmed calibration keeps working for monitors with non-standard read-back'

# ---- retrying input switch ----
function Invoke-WorkflowYield([int]$Ms) { }
$script:Sent = New-Object System.Collections.Generic.List[string]; $script:CallCount = 0
$disp = [pscustomobject]@{ DeviceId = $D1; GdiName = '\\.\DISPLAY1' }
$script:Plan = @{ '0x0F' = { $script:CallCount++; if ($script:CallCount -lt 2) { Mismatch 0x11 } else { Exact 0x0F } } }
$chk = Invoke-InputSwitchWithRetry $disp ([uint32]0x0F) 'Monitor One' $D1
Assert-That ($chk.Verified -and $script:Sent.Count -eq 2) 'PC input: first command ignored by the monitor -> re-sent and verified on the second attempt'
$script:Sent.Clear(); $script:Plan = @{ '0x0F' = { Mismatch 0x11 } }
$chk = Invoke-InputSwitchWithRetry $disp ([uint32]0x0F) 'Monitor One' $D1
Assert-That (-not $chk.Verified -and $script:Sent.Count -eq 3) 'PC input: never verified -> 3 attempts, then reported as unverified (no false success)'
$script:Sent.Clear(); $script:CallCount = 0; $script:Plan = @{ '0x0F' = { Exact 0x0F } }; $script:ThrowOn = $null
$script:FailFirst = $true
function Set-MonitorInputSource([string]$DeviceId, [string]$GdiName, [uint32]$Value) { $script:Sent.Add(('0x{0:X2}' -f $Value)); if ($script:FailFirst) { $script:FailFirst = $false; throw 'CMM not ready' }; return 'ok' }
$chk = Invoke-InputSwitchWithRetry $disp ([uint32]0x0F) 'Monitor One' $D1
Assert-That ($chk.Verified -and $script:Sent.Count -eq 2) 'PC input: a command error on the first attempt is retried'

if ($failures.Count -gt 0) { Write-Host "FAILED: $($failures.Count)"; exit 1 }
Write-Host 'ALL PASS'
