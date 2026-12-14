# Regression tests for PCDisplaySwitch.Automation.ps1. Runs on Windows PowerShell 5.1 or PowerShell 7.
# Hardware-independent: no WPF, no monitors and no registry access are required.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$automation = Join-Path $root 'PCDisplaySwitch.Automation.ps1'
$failures = New-Object System.Collections.Generic.List[string]
function Assert-That([bool]$Condition, [string]$Name) {
    if ($Condition) { Write-Host "PASS: $Name" } else { Write-Host "FAIL: $Name"; $failures.Add($Name) }
}

# 1. Every $script: variable the module reads is initialised at file level (StrictMode-safe).
$tokens = $null; $errors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($automation, [ref]$tokens, [ref]$errors)
Assert-That (-not $errors) 'Automation module parses without errors'
function Test-InsideFunction($node) {
    for ($p = $node.Parent; $p; $p = $p.Parent) { if ($p -is [System.Management.Automation.Language.FunctionDefinitionAst]) { return $true } }
    return $false
}
$topLevel = New-Object 'System.Collections.Generic.HashSet[string]'
foreach ($a in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] }, $true)) {
    $l = $a.Left
    if ($l -is [System.Management.Automation.Language.VariableExpressionAst] -and $l.VariablePath.IsScript -and -not (Test-InsideFunction $a)) {
        [void]$topLevel.Add(($l.VariablePath.UserPath -replace '^(?i)script:', ''))
    }
}
# Variables owned/initialised by the main script before the module's functions are called.
$ownedByMainScript = @('Settings', 'RegisteredHotKeys', 'HotKeyHandle', 'HotKeySource', 'HotKeyHook', 'SwitchInProgress', 'WorkflowActive', 'LogList', 'Window')
$uninitialised = @()
foreach ($v in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.VariableExpressionAst] -and $n.VariablePath.IsScript }, $true)) {
    $name = $v.VariablePath.UserPath -replace '^(?i)script:', ''
    if (-not $topLevel.Contains($name) -and $ownedByMainScript -notcontains $name -and $uninitialised -notcontains $name) { $uninitialised += $name }
}
Assert-That ($uninitialised.Count -eq 0) ("All script-scope variables read by the module are initialised at file level" + $(if ($uninitialised) { ': missing ' + ($uninitialised -join ', ') } else { '' }))

# 2. Behavioural: the previously throwing code paths now get past the variable reads.
function Write-AppLog([string]$Message) { }
. $automation
$script:Settings = [ordered]@{ LocalApiEnabled = $true; LocalApiPort = 80; LocalApiToken = ('x' * 44) }
$message = ''
try { Start-PCDSLocalApi } catch { $message = $_.Exception.Message }
Assert-That ($message -eq 'Invalid Local API port or token.') 'Start-PCDSLocalApi reads ApiListener safely under StrictMode (reaches port validation)'
$stopFailed = $false
try { Stop-PCDSLifecycleHooks } catch { $stopFailed = $true }
Assert-That (-not $stopFailed) 'Stop-PCDSLifecycleHooks is safe before initialisation'

# 3. The UiBridge marshals events raised on a foreign thread onto the owning (runspace) thread.
$source = [System.IO.File]::ReadAllText($automation)
$m = [regex]::Match($source, "(?s)using System;\s*using System\.Threading;\s*namespace PCDisplaySwitchPower \{\s*public sealed class UiBridge.*?\r?\n\}\r?\n(?='@)")
Assert-That $m.Success 'UiBridge source found in the module'
if ($m.Success) {
    Add-Type -TypeDefinition $m.Value -ErrorAction Stop
    Add-Type -TypeDefinition @'
using System; using System.Collections.Generic; using System.Threading;
public sealed class PumpContext : SynchronizationContext {
    private readonly Queue<Action> _q = new Queue<Action>();
    public override void Post(SendOrPostCallback d, object state) { lock (_q) { _q.Enqueue(delegate { d(state); }); Monitor.PulseAll(_q); } }
    // Called by the "UI thread": waits up to ms for one queued item.
    public Action Take(int ms) { lock (_q) { if (_q.Count == 0) Monitor.Wait(_q, ms); return _q.Count > 0 ? _q.Dequeue() : null; } }
}
public static class ForeignRaiser {
    public static bool Result; public static int ThreadId;
    public static Thread Start(object bridge) {
        var t = new Thread(delegate() { ThreadId = Thread.CurrentThread.ManagedThreadId; Result = (bool)bridge.GetType().GetMethod("Raise").Invoke(bridge, new object[] { "Power", EventArgs.Empty }); });
        t.Start(); return t;
    }
}
'@ -ErrorAction Stop
    $pump = New-Object PumpContext
    $script:seen = @()
    $uiThread = [System.Threading.Thread]::CurrentThread.ManagedThreadId
    $callback = [Action[string, object]] { param($kind, $e) $script:seen += ('{0}@{1}' -f $kind, [System.Threading.Thread]::CurrentThread.ManagedThreadId) }
    $bridge = New-Object PCDisplaySwitchPower.UiBridge -ArgumentList $pump, $callback, 5000
    $thread = [ForeignRaiser]::Start($bridge)
    $action = $pump.Take(5000)
    if ($action) { $action.Invoke() }   # the "UI thread" drains its queue
    $thread.Join()
    Assert-That ([ForeignRaiser]::Result) 'Bridge reports completion within the timeout'
    Assert-That ($script:seen.Count -eq 1 -and $script:seen[0] -eq ('Power@' + $uiThread)) 'Callback executed on the UI/runspace thread, not the foreign thread'
    Assert-That ([ForeignRaiser]::ThreadId -ne $uiThread) 'Event was raised from a different thread than the UI thread'
    $script:lateSeen = 0
    $lateCallback = [Action[string, object]] { param($kind, $e) $script:lateSeen++ }
    $shortBridge = New-Object PCDisplaySwitchPower.UiBridge -ArgumentList $pump, $lateCallback, 100
    $timedOut = $shortBridge.Raise('Power', $null)
    Assert-That (-not $timedOut) 'Bridge times out instead of hanging when the UI thread is unavailable'
    $lateAction = $pump.Take(0)
    if ($lateAction) { $lateAction.Invoke() }
    Assert-That ($script:lateSeen -eq 0) 'A callback still queued after timeout is discarded and cannot run late'
}

if ($failures.Count -gt 0) { Write-Host "FAILED: $($failures.Count)"; exit 1 }
Write-Host 'ALL PASS'
