# Hardware-independent logic tests for monitor identification and Windows primary-display management.
# The REAL functions are extracted from the main script by AST and driven with a simulated display list;
# no WPF, MultiMonitorTool or Windows display API is touched. Works on Windows PowerShell 5.1 and 7.
param([string]$MainScript = (Join-Path (Split-Path -Parent $PSScriptRoot) 'PCDisplaySwitch.ps1'))
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$failures = New-Object System.Collections.Generic.List[string]
function Assert-That([bool]$Condition, [string]$Name) { if ($Condition) { Write-Host "PASS: $Name" } else { Write-Host "FAIL: $Name"; $failures.Add($Name) } }

$tokens = $null; $errors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($MainScript, [ref]$tokens, [ref]$errors)
function Get-FunctionText([string]$Name) {
    $fn = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $Name }, $true)
    if ($fn) { return $fn.Extent.Text }
    return $null
}
$present = @{}
foreach ($n in 'Get-GdiDisplayNumber', 'Get-OrderedAttachedDisplays', 'Resolve-PCDSDisplay', 'Get-PCDSPrimaryPlan', 'Find-SelectedDisplay', 'Invoke-PrimaryReconcile', 'Enable-FirstMonitorPrimary', 'Restore-FirstMonitorPrimaryAfterLayoutLoad') {
    $text = Get-FunctionText $n
    $present[$n] = [bool]$text
    if ($text) { . ([scriptblock]::Create($text)) }   # script scope, so the real function is callable below
}
$present['Refresh-MonitorUi'] = [bool](Get-FunctionText 'Refresh-MonitorUi')
Assert-That ($present['Resolve-PCDSDisplay'] -and $present['Get-PCDSPrimaryPlan']) 'Resolver and planner functions exist in the main script'

# ---- simulated Windows state ----
function New-Disp([string]$Id, [string]$Name, [string]$Gdi, [bool]$Attached, [bool]$Primary) {
    [pscustomobject]@{ DeviceId = $Id; FriendlyName = $Name; GdiName = $Gdi; AttachedToDesktop = $Attached; IsPrimary = $Primary; BestName = $Name }
}
$script:Fake = @()
function Get-Displays { return @($script:Fake) }
$script:Logs = New-Object System.Collections.Generic.List[string]
function Write-AppLog([string]$Message) { $script:Logs.Add($Message) }
$script:SetCalls = New-Object System.Collections.Generic.List[string]
function Get-MultiMonitorToolPath { return 'C:\fake\MultiMonitorTool.exe' }
function Set-PrimaryDisplay([string]$ToolPath, [string]$DeviceId, [string]$Label) {
    $script:SetCalls.Add($DeviceId)
    foreach ($d in $script:Fake) { $d.IsPrimary = ($d.DeviceId -eq $DeviceId) }
    return $true
}
function Refresh-MonitorUi { }   # stub while testing the reconciler; the real one is imported later
$M1 = 'MONITOR\AAA0001\{4d36e96e}\0001'; $M2 = 'MONITOR\BBB0002\{4d36e96e}\0002'
function Reset-State2 { Reset-Settings; foreach ($k in 'AsusFriendlyName', 'AsusDeviceId', 'AsusGdiName', 'SecondaryFriendlyName', 'SecondaryDeviceId', 'SecondaryGdiName', 'PcPrimaryDeviceId') { $script:Settings[$k] = '' } }
function Reset-Settings {
    $script:Settings = [ordered]@{
        LastMode = 'PC'; AsusFriendlyName = 'Monitor One'; AsusDeviceId = $M1; AsusGdiName = '\\.\DISPLAY1'
        SecondaryFriendlyName = 'Monitor Two'; SecondaryDeviceId = $M2; SecondaryGdiName = '\\.\DISPLAY2'
        PclayoutSaved = $true; PcPrimaryDeviceId = $M1; InputValuesConfirmed = $true; EnforceFirstMonitorPrimary = $true }
    $script:SetCalls.Clear(); $script:Logs.Clear(); $script:LastPrimaryPlanReason = ''; $script:LastIdentityWarning = ''; $script:PrimaryReconcileFailures = 0
}
$script:LastPrimaryPlanReason = ''; $script:LastIdentityWarning = ''; $script:PrimaryReconcileFailures = 0

# ---- pure planner ----
$a1 = New-Disp $M1 'Monitor One' 'D1' $true $false; $a2 = New-Disp $M2 'Monitor Two' 'D2' $true $true
Assert-That ((Get-PCDSPrimaryPlan $a1 $a2 'PC').Action -eq 'SetPrimary') 'Planner: second monitor primary while both attached -> set first primary'
Assert-That ((Get-PCDSPrimaryPlan $a1 $a2 'PC').TargetDeviceId -eq $M1) 'Planner: target is the first monitor''s physical device ID'
$p1 = New-Disp $M1 'Monitor One' 'D1' $true $true; $s2 = New-Disp $M2 'Monitor Two' 'D2' $true $false
Assert-That ((Get-PCDSPrimaryPlan $p1 $s2 'PC').Reason -eq 'already-primary') 'Planner: no action when the first monitor is already primary (no repeated changes)'
Assert-That ((Get-PCDSPrimaryPlan $a1 $a2 'PS5').Reason -eq 'console-mode') 'Planner: Console mode is never touched'
Assert-That ((Get-PCDSPrimaryPlan $null $a2 'PC').Action -eq 'None') 'Planner: unidentified first monitor -> no arbitrary choice'
Assert-That ((Get-PCDSPrimaryPlan $a1 (New-Disp $M2 'Monitor Two' 'D2' $false $false) 'PC').Reason -eq 'second-detached') 'Planner: temporary single-monitor operation -> no action'
Assert-That ((Get-PCDSPrimaryPlan (New-Disp $M1 'Monitor One' 'D1' $false $false) $a2 'PC').Reason -eq 'first-detached') 'Planner: first monitor detached -> never promote the second'
Assert-That ((Get-PCDSPrimaryPlan $a1 $a1 'PC').Reason -eq 'roles-collapsed') 'Planner: both roles on the same device -> refuse'

# ---- resolver ----
$items = @((New-Disp $M1 'Monitor One' 'D1' $true $true), (New-Disp $M2 'Monitor Two' 'D2' $true $false))
Assert-That ((Resolve-PCDSDisplay $items 'Monitor One' $M1).Match -eq 'DeviceId') 'Resolver: exact device ID match'
Assert-That ((Resolve-PCDSDisplay $items 'Monitor One' 'MONITOR\AAA0001\{4d36e96e}\0009').Match -eq 'Name') 'Resolver: unique model name after the instance ID changed'
$twins = @((New-Disp 'MONITOR\SAME\{g}\0003' 'Twin Model' 'D1' $true $true), (New-Disp 'MONITOR\SAME\{g}\0004' 'Twin Model' 'D2' $true $false))
$r = Resolve-PCDSDisplay $twins 'Twin Model' 'MONITOR\SAME\{g}\0001'
Assert-That ($r.Match -eq 'Ambiguous' -and -not $r.Display) 'Resolver: two identical models with a changed ID are ambiguous, not guessed'
Assert-That ((Resolve-PCDSDisplay $items 'Mon[itor' $M2 $M2).Match -ne 'DeviceId') 'Resolver: excluded device is never returned'
Assert-That ((Resolve-PCDSDisplay $items 'Mon*' '').Match -eq 'None') 'Resolver: wildcard characters in a saved name are not treated as patterns'
$similar = @((New-Disp 'MONITOR\OTHER\{g}\0001' 'Monitor One Plus' 'D3' $true $true))
$r = Resolve-PCDSDisplay $similar 'Monitor One' ''
Assert-That ($r.Match -eq 'None' -and -not $r.Display) 'Resolver: a longer similar model name is not accepted as an exact identity match'

# ---- reconciler scenarios (real Invoke-PrimaryReconcile / Enable-FirstMonitorPrimary) ----
Reset-Settings
$script:Fake = @((New-Disp $M1 'Monitor One' '\\.\DISPLAY1' $true $false), (New-Disp $M2 'Monitor Two' '\\.\DISPLAY2' $true $true))
$null = Enable-FirstMonitorPrimary 'Test'
Assert-That ($script:SetCalls.Count -eq 1 -and $script:SetCalls[0] -eq $M1) 'Two monitors, second primary: first monitor becomes primary exactly once'
Assert-That (($script:Fake | Where-Object IsPrimary).DeviceId -eq $M1) 'Simulated Windows state: first monitor is primary afterwards'
$null = Enable-FirstMonitorPrimary 'Test'
Assert-That ($script:SetCalls.Count -eq 1) 'Second reconcile on a correct configuration makes no change'

Reset-Settings
$script:Fake = @((New-Disp $M1 'Monitor One' '\\.\DISPLAY1' $false $false), (New-Disp $M2 'Monitor Two' '\\.\DISPLAY2' $true $true))
$null = Enable-FirstMonitorPrimary 'Test'
Assert-That ($script:SetCalls.Count -eq 0 -and $script:Settings.AsusDeviceId -eq $M1) 'First monitor unplugged: no primary change, saved identity untouched'
$script:Fake = @((New-Disp $M2 'Monitor Two' '\\.\DISPLAY1' $true $true))
$null = Enable-FirstMonitorPrimary 'Test'
Assert-That ($script:SetCalls.Count -eq 0) 'First monitor record absent: the second monitor is not treated as the first'

Reset-Settings; $script:Settings.LastMode = 'PS5'
$script:Fake = @((New-Disp $M1 'Monitor One' 'D1' $true $false), (New-Disp $M2 'Monitor Two' 'D2' $true $true))
$null = Enable-FirstMonitorPrimary 'Test'
Assert-That ($script:SetCalls.Count -eq 0) 'Console mode: primary is left alone'

Reset-Settings
$script:Settings.AsusDeviceId = 'MONITOR\OLD\{g}\0001'; $script:Settings.AsusFriendlyName = 'Twin Model'; $script:Settings.SecondaryDeviceId = 'MONITOR\OLD\{g}\0002'; $script:Settings.SecondaryFriendlyName = 'Twin Model'
$script:Fake = @((New-Disp 'MONITOR\SAME\{g}\0003' 'Twin Model' 'D1' $true $false), (New-Disp 'MONITOR\SAME\{g}\0004' 'Twin Model' 'D2' $true $true))
$null = Enable-FirstMonitorPrimary 'Test'
Assert-That ($script:SetCalls.Count -eq 0) 'Identical monitors with changed IDs: no primary change is guessed'

Reset-Settings; $script:Settings.EnforceFirstMonitorPrimary = $false
$script:Fake = @((New-Disp $M1 'Monitor One' 'D1' $true $false), (New-Disp $M2 'Monitor Two' 'D2' $true $true))
$null = Enable-FirstMonitorPrimary 'Test'
Assert-That ($script:SetCalls.Count -eq 0) 'EnforceFirstMonitorPrimary=false disables automatic primary enforcement'

# Layout restoration must not leave the second monitor primary.
Reset-Settings
$script:Fake = @((New-Disp $M1 'Monitor One' 'D1' $true $false), (New-Disp $M2 'Monitor Two' 'D2' $true $true))
$errs = New-Object 'System.Collections.Generic.List[string]'
if ($present['Restore-FirstMonitorPrimaryAfterLayoutLoad']) {
    Restore-FirstMonitorPrimaryAfterLayoutLoad ([pscustomobject]@{ Mode = 'PC' }) $errs 'Rollback'
    Assert-That (($script:Fake | Where-Object IsPrimary).DeviceId -eq $M1 -and $errs.Count -eq 0) 'After an emergency /LoadConfig the first monitor is re-asserted as primary'
    $script:Fake = @((New-Disp $M1 'Monitor One' 'D1' $true $false), (New-Disp $M2 'Monitor Two' 'D2' $true $true)); $script:SetCalls.Clear()
    Restore-FirstMonitorPrimaryAfterLayoutLoad ([pscustomobject]@{ Mode = 'PS5' }) $errs 'Rollback'
    Assert-That ($script:SetCalls.Count -eq 0) 'Rolling back to Console mode does not force a primary change'
} else { Assert-That $false 'Restore-FirstMonitorPrimaryAfterLayoutLoad exists' }

# ---- Refresh-MonitorUi must not rewrite saved identities (temporary single-monitor operation) ----
function Set-WorkflowStep { param($a, $b, $c) }
function Save-Settings { $script:SaveCount++ }
function Update-MonitorCards($items) { }
function Clear-InputVisualConfirmations([string]$Reason) { }
$script:SaveCount = 0; $script:DpCombo = $null; $script:HdmiCombo = $null
$script:AsusCombo = [pscustomobject]@{ ItemsSource = $null; SelectedItem = $null }
$script:SecondaryCombo = [pscustomobject]@{ ItemsSource = $null; SelectedItem = $null }
if ($present['Refresh-MonitorUi']) {
    . ([scriptblock]::Create((Get-FunctionText 'Refresh-MonitorUi')))
    Reset-Settings
    $script:Fake = @((New-Disp $M2 'Monitor Two' '\\.\DISPLAY1' $true $true))   # first monitor temporarily absent
    Refresh-MonitorUi
    Assert-That ($script:Settings.AsusDeviceId -eq $M1 -and $script:Settings.AsusFriendlyName -eq 'Monitor One') 'First monitor absent: saved first-monitor identity is NOT overwritten'
    Assert-That ($script:Settings.PclayoutSaved -eq $true -and $script:Settings.InputValuesConfirmed -eq $true -and $script:Settings.PcPrimaryDeviceId -eq $M1) 'First monitor absent: saved layout/input calibration is preserved'
    Assert-That ($script:Settings.SecondaryDeviceId -eq $M2 -and $script:Settings.AsusDeviceId -ne $script:Settings.SecondaryDeviceId) 'Roles never collapse onto the same display'
    Reset-Settings
    foreach ($k in 'AsusFriendlyName', 'AsusDeviceId', 'AsusGdiName', 'SecondaryFriendlyName', 'SecondaryDeviceId', 'SecondaryGdiName', 'PcPrimaryDeviceId') { $script:Settings[$k] = '' }
    $script:Fake = @((New-Disp $M1 'Monitor One' '\\.\DISPLAY1' $true $true), (New-Disp $M2 'Monitor Two' '\\.\DISPLAY2' $true $false))
    Refresh-MonitorUi
    Assert-That ($script:Settings.AsusDeviceId -eq $M1 -and $script:Settings.SecondaryDeviceId -eq $M2) 'First run (nothing saved): attached displays are still auto-seeded'
    Reset-State2
    $script:Fake = @((New-Disp $M2 'Monitor Two' '\\.\DISPLAY2' $true $false), (New-Disp $M1 'Monitor One' '\\.\DISPLAY1' $true $true))   # enumerated in reverse
    Refresh-MonitorUi
    Assert-That ($script:Settings.AsusDeviceId -eq $M1 -and $script:Settings.SecondaryDeviceId -eq $M2) 'First run: Monitor 1 is the lowest Windows display number even when enumerated last'
}

if ($failures.Count -gt 0) { Write-Host "FAILED: $($failures.Count)"; exit 1 }
Write-Host 'ALL PASS'
