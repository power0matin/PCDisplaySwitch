# Optional automation features for PCDisplaySwitch. Dot-sourced by the main WPF script.

# The main script runs under Set-StrictMode -Version Latest, where reading a never-assigned variable
# throws. Every script-scope variable this module reads must therefore exist before any function runs.
$script:ActivePcHotkeySpec = $null
$script:ActiveConsoleHotkeySpec = $null
$script:LifecycleHooksInitialized = $false
$script:LifecycleStartedAt = $null
$script:PowerModeHandler = $null
$script:SessionEndingHandler = $null
$script:SystemEventBridge = $null
$script:SystemEventCallback = $null
$script:ApiListener = $null
$script:ApiQueue = $null
$script:ApiStatus = $null
$script:ApiTimer = $null
$script:ApiPowerShell = $null
$script:ApiRunspace = $null
$script:ApiAsync = $null

function ConvertTo-PCDSHotkeySpec([string]$Shortcut) {
    if ([string]::IsNullOrWhiteSpace($Shortcut)) { throw 'Hotkey cannot be empty.' }
    $parts = @($Shortcut.Split('+') | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    if ($parts.Count -lt 2) { throw 'Hotkey requires a modifier and one key.' }
    [uint32]$mods = 0
    $keyName = $null
    foreach ($part in $parts) {
        $normalized = $part.ToLowerInvariant()
        if ($normalized -in @('ctrl','control')) {
            if (($mods -band 0x2) -ne 0) { throw 'Duplicate Ctrl modifier.' }; $mods = $mods -bor 0x2
        } elseif ($normalized -eq 'alt') {
            if (($mods -band 0x1) -ne 0) { throw 'Duplicate Alt modifier.' }; $mods = $mods -bor 0x1
        } elseif ($normalized -eq 'shift') {
            if (($mods -band 0x4) -ne 0) { throw 'Duplicate Shift modifier.' }; $mods = $mods -bor 0x4
        } elseif ($normalized -in @('win','windows')) {
            if (($mods -band 0x8) -ne 0) { throw 'Duplicate Win modifier.' }; $mods = $mods -bor 0x8
        } else {
            if ($keyName) { throw 'Only one main key is allowed.' }; $keyName = $part
        }
    }
    if (($mods -band 0xB) -eq 0) { throw 'Ctrl, Alt or Win is required.' }
    if (-not $keyName) { throw 'Main key is missing.' }
    if ($keyName -match '^[A-Za-z]$') { $key = [System.Windows.Forms.Keys][char]$keyName.ToUpperInvariant() }
    elseif ($keyName -match '^[0-9]$') { $key = [System.Windows.Forms.Keys]([int][System.Windows.Forms.Keys]::D0 + [int]::Parse($keyName)) }
    elseif ($keyName -match '^(?i)F([1-9]|1[0-9]|2[0-4])$') { $key = [System.Windows.Forms.Keys]([int][System.Windows.Forms.Keys]::F1 + ([int]$Matches[1] - 1)) }
    else { try { $key = [System.Windows.Forms.Keys][Enum]::Parse([System.Windows.Forms.Keys], $keyName, $true) } catch { throw ('Unsupported main key: ' + $keyName) } }
    if ([int]$key -eq 0 -or $key -in @([System.Windows.Forms.Keys]::ControlKey,[System.Windows.Forms.Keys]::Menu,[System.Windows.Forms.Keys]::ShiftKey,[System.Windows.Forms.Keys]::LWin,[System.Windows.Forms.Keys]::RWin)) { throw 'Invalid main key.' }
    $canonicalParts = foreach ($part in $parts) {
        $normalized = $part.ToLowerInvariant()
        if ($normalized -in @('ctrl','control')) { 'Ctrl' }
        elseif ($normalized -eq 'alt') { 'Alt' }
        elseif ($normalized -eq 'shift') { 'Shift' }
        elseif ($normalized -in @('win','windows')) { 'Win' }
        else { (Get-Culture).TextInfo.ToTitleCase($normalized) }
    }
    return [pscustomobject]@{ Modifiers = $mods; VirtualKey = [uint32]([int]$key); Canonical = ($canonicalParts -join '+') }
}
function Unregister-ConfiguredGlobalHotkeys {
    if($script:HotKeyHandle -ne [IntPtr]::Zero){
        foreach($id in @($script:RegisteredHotKeys.ToArray())){
            try{[void][PCDisplaySwitchNative.Native]::UnregisterApplicationHotKey($script:HotKeyHandle,[int]$id)}catch{}
            [void]$script:RegisteredHotKeys.Remove([int]$id)
        }
    }
}
function Register-ConfiguredGlobalHotkeys {
    if(-not $script:HotKeySource){
        $interop=New-Object System.Windows.Interop.WindowInteropHelper -ArgumentList $Window
        $script:HotKeyHandle=$interop.EnsureHandle()
        $script:HotKeySource=[System.Windows.Interop.HwndSource]::FromHwnd($script:HotKeyHandle)
        if(-not $script:HotKeySource){throw 'WPF message source unavailable.'}
        $script:HotKeyHook=[System.Windows.Interop.HwndSourceHook]{
            param($hwnd,$message,$wParam,$lParam,[ref]$handled)
            if($message -eq 0x0312){
                $handled.Value=$true
                if($wParam.ToInt32() -eq 0x5101){try{Invoke-ScreenSwitch 'PC'}catch{Write-AppLog ('PC hotkey failed: '+$_.Exception.Message)}}
                elseif($wParam.ToInt32() -eq 0x5102){try{Invoke-ScreenSwitch 'PS5'}catch{Write-AppLog ('Console hotkey failed: '+$_.Exception.Message)}}
            }
            return [IntPtr]::Zero
        }
        $script:HotKeySource.AddHook($script:HotKeyHook)
    }
    $pc=ConvertTo-PCDSHotkeySpec ([string]$script:Settings.PcHotkey)
    $console=ConvertTo-PCDSHotkeySpec ([string]$script:Settings.ConsoleHotkey)
    if($pc.Canonical -eq $console.Canonical){throw 'PC and Console hotkeys must be different.'}
    $oldPc = $script:ActivePcHotkeySpec
    $oldConsole = $script:ActiveConsoleHotkeySpec
    Unregister-ConfiguredGlobalHotkeys
    $a=[PCDisplaySwitchNative.Native]::RegisterApplicationHotKey($script:HotKeyHandle,0x5101,$pc.Modifiers,$pc.VirtualKey)
    $b=[PCDisplaySwitchNative.Native]::RegisterApplicationHotKey($script:HotKeyHandle,0x5102,$console.Modifiers,$console.VirtualKey)
    if($a){$script:RegisteredHotKeys.Add(0x5101)}
    if($b){$script:RegisteredHotKeys.Add(0x5102)}
    if(-not $a -or -not $b){
        Unregister-ConfiguredGlobalHotkeys
        if ($oldPc -and $oldConsole) {
            $restorePc = [PCDisplaySwitchNative.Native]::RegisterApplicationHotKey($script:HotKeyHandle,0x5101,$oldPc.Modifiers,$oldPc.VirtualKey)
            $restoreConsole = [PCDisplaySwitchNative.Native]::RegisterApplicationHotKey($script:HotKeyHandle,0x5102,$oldConsole.Modifiers,$oldConsole.VirtualKey)
            if ($restorePc) { $script:RegisteredHotKeys.Add(0x5101) }
            if ($restoreConsole) { $script:RegisteredHotKeys.Add(0x5102) }
        }
        throw 'Hotkey registration failed or conflicts with another application; previous registrations were restored when possible.'
    }
    $script:ActivePcHotkeySpec = $pc
    $script:ActiveConsoleHotkeySpec = $console
    Write-AppLog ('Configured hotkeys active: PC='+$pc.Canonical+'; Console='+$console.Canonical+'.')
}

function Get-PCDSShutdownEventKind {
    $uptimeMs = 0
    if ($script:LifecycleStartedAt) { $uptimeMs = [Math]::Max(0, ((Get-Date) - $script:LifecycleStartedAt).TotalMilliseconds) }
    $windowMs = [Math]::Max(5000, [Math]::Min(600000, $uptimeMs))
    $filter = '*[System[(EventID=1074) and TimeCreated[timediff(@SystemTime) <= ' + [int64]$windowMs + ']]]'
    $started = [System.Diagnostics.Stopwatch]::StartNew()
    do {
        try {
            $event = Get-WinEvent -LogName System -FilterXPath $filter -MaxEvents 1 -ErrorAction Stop
            if ($event) {
                $xml = [xml]$event.ToXml()
                $node = $xml.SelectSingleNode("//*[local-name()='Data' and @Name='param5']")
                $kind = if ($node) { [System.Net.WebUtility]::HtmlDecode([string]$node.InnerText) } else { '' }
                if ($kind -match '(?i)restart|reboot') { return 'Restart' }
                if ($kind -match '(?i)power off|shutdown|power down|turn off') { return 'PowerOff' }
            }
        } catch { }
        if ($started.Elapsed.TotalSeconds -ge 3) { break }
        Start-Sleep -Milliseconds 200
    } while ($true)
    return 'Unknown'
}

function Invoke-PCDSLifecycleInputSwitch([string]$Reason, $SessionEventArgs = $null) {
    if (-not [bool]$script:Settings.LifecycleSwitchEnabled -or $script:SwitchInProgress -or $script:WorkflowActive) { return }
    if ($Reason -eq 'ShutdownOrLogoff') {
        if ($SessionEventArgs -and $SessionEventArgs.Reason -eq [Microsoft.Win32.SessionEndReasons]::Logoff) {
            Write-AppLog 'Power-transition input switch skipped: this is a user logoff, not a system shutdown.'
            return
        }
        $shutdownKind = Get-PCDSShutdownEventKind
        Write-AppLog ('Windows shutdown classification: ' + $shutdownKind + '.')
        if ($shutdownKind -ne 'PowerOff') {
            Write-AppLog 'Power-transition input switch skipped because shutdown was identified as a restart or could not be safely classified.'
            return
        }
    }
    $target = [string]$script:Settings.LifecycleTarget
    if ($target -notin @('PC','PS5')) { return }
    $action = [Action]{
        $shutdownBlockCreated = $false
        try {
            if ($script:SwitchInProgress -or $script:WorkflowActive) { return }
            if ($Reason -eq 'ShutdownOrLogoff' -and $script:HotKeyHandle -ne [IntPtr]::Zero) {
                $shutdownBlockCreated = [PCDisplaySwitchPower.Native]::ShutdownBlockReasonCreate($script:HotKeyHandle,'PCDisplaySwitch is switching the monitor input before Windows shutdown.')
            }
            $display = Find-SelectedDisplay $script:Settings.AsusFriendlyName $script:Settings.AsusDeviceId $script:Settings.AsusGdiName
            if (-not $display -or -not $display.AttachedToDesktop) {
                Write-AppLog 'Power-transition input change skipped: input display is not attached.'
                return
            }
            $value = if ($target -eq 'PC') { Convert-InputCodeToValue ([string]$script:Settings.DisplayPortInputValue) } else { Convert-InputCodeToValue ([string]$script:Settings.HdmiInputValue) }
            $null = Set-MonitorInputSource ([string]$display.DeviceId) ([string]$display.GdiName) $value
            Write-AppLog ('Power-transition VCP 0x60 command sent; target=' + $target + '; event=' + $Reason + '. No topology change or visual confirmation was performed.')
        } catch {
            Write-AppLog ('Power-transition input command failed: ' + $_.Exception.Message)
        } finally {
            if ($shutdownBlockCreated) { try { [void][PCDisplaySwitchPower.Native]::ShutdownBlockReasonDestroy($script:HotKeyHandle) } catch { } }
        }
    }
    try {
        if ($Window.Dispatcher -and -not $Window.Dispatcher.HasShutdownStarted) {
            $Window.Dispatcher.Invoke($action,[System.Windows.Threading.DispatcherPriority]::Send,[TimeSpan]::FromSeconds(5)) | Out-Null
        }
    } catch { Write-AppLog ('Power-transition handler timed out: ' + $_.Exception.Message) }
}
function Initialize-PCDSLifecycleHooks {
    if($script:LifecycleHooksInitialized){return}
    if (-not ('PCDisplaySwitchPower.Native' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
namespace PCDisplaySwitchPower {
    public static class Native {
        [DllImport("kernel32.dll", SetLastError=true)]
        public static extern bool SetProcessShutdownParameters(uint level, uint flags);
        [DllImport("user32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
        public static extern bool ShutdownBlockReasonCreate(IntPtr hwnd, string reason);
        [DllImport("user32.dll", SetLastError=true)]
        public static extern bool ShutdownBlockReasonDestroy(IntPtr hwnd);
    }
}
'@ -ErrorAction Stop
    }
    if (-not ('PCDisplaySwitchPower.UiBridge' -as [type])) {
        # Microsoft.Win32.SystemEvents raises events on its own background thread, which has no
        # PowerShell runspace, so a scriptblock delegate attached directly never runs. This native
        # handler posts each event to the captured UI SynchronizationContext, where the PowerShell
        # callback runs on the runspace thread.
        Add-Type -TypeDefinition @'
using System;
using System.Threading;
namespace PCDisplaySwitchPower {
    public sealed class UiBridge {
        private readonly SynchronizationContext _context;
        private readonly Action<string, object> _callback;
        private readonly int _timeoutMs;
        public UiBridge(SynchronizationContext context, Action<string, object> callback, int timeoutMs) {
            if (context == null) throw new ArgumentNullException("context");
            if (callback == null) throw new ArgumentNullException("callback");
            _context = context; _callback = callback; _timeoutMs = timeoutMs;
        }
        // True when the UI thread finished the callback within the timeout.
        public bool Raise(string kind, object args) {
            // The dispatcher may not run a queued callback before the timeout. Do not dispose
            // a signal that the queued delegate could still touch, and discard work that timed out
            // before it started.
            int state = 0; // 0=queued, 1=running, 2=completed, 3=cancelled before start
            var done = new System.Threading.Tasks.TaskCompletionSource<bool>();
            try {
                _context.Post(delegate(object ignored) {
                    if (Interlocked.CompareExchange(ref state, 1, 0) != 0) return;
                    try { _callback(kind, args); }
                    catch { }
                    finally {
                        Interlocked.Exchange(ref state, 2);
                        done.TrySetResult(true);
                    }
                }, null);
            } catch {
                Interlocked.CompareExchange(ref state, 3, 0);
                return false;
            }
            if (done.Task.Wait(_timeoutMs)) return true;
            Interlocked.CompareExchange(ref state, 3, 0);
            return false;
        }
        public void OnPower(object sender, EventArgs e) { Raise("Power", e); }
        public void OnSessionEnding(object sender, EventArgs e) { Raise("SessionEnding", e); }
    }
}
'@ -ErrorAction Stop
    }
    $script:LifecycleStartedAt = Get-Date
    try { [void][PCDisplaySwitchPower.Native]::SetProcessShutdownParameters(0x100,0) }
    catch { Write-AppLog ('Could not set shutdown notification priority: ' + $_.Exception.Message) }
    $context = [System.Threading.SynchronizationContext]::Current
    if (-not $context) { $context = New-Object System.Windows.Threading.DispatcherSynchronizationContext -ArgumentList $Window.Dispatcher }
    $script:SystemEventCallback = [Action[string,object]]{
        param($kind, $e)
        if ($kind -eq 'Power') { if ($e.Mode -eq [Microsoft.Win32.PowerModes]::Suspend) { Invoke-PCDSLifecycleInputSwitch 'Sleep' } }
        elseif ($kind -eq 'SessionEnding') { Invoke-PCDSLifecycleInputSwitch 'ShutdownOrLogoff' $e }
    }
    $script:SystemEventBridge = New-Object PCDisplaySwitchPower.UiBridge -ArgumentList $context, $script:SystemEventCallback, 9000
    $script:PowerModeHandler = [Delegate]::CreateDelegate([Microsoft.Win32.PowerModeChangedEventHandler], $script:SystemEventBridge, 'OnPower')
    $script:SessionEndingHandler = [Delegate]::CreateDelegate([Microsoft.Win32.SessionEndingEventHandler], $script:SystemEventBridge, 'OnSessionEnding')
    [Microsoft.Win32.SystemEvents]::add_PowerModeChanged($script:PowerModeHandler)
    [Microsoft.Win32.SystemEvents]::add_SessionEnding($script:SessionEndingHandler)
    $script:LifecycleHooksInitialized=$true
}
function Stop-PCDSLifecycleHooks {
    if(-not $script:LifecycleHooksInitialized){return}
    try{[Microsoft.Win32.SystemEvents]::remove_PowerModeChanged($script:PowerModeHandler)}catch{}
    try{[Microsoft.Win32.SystemEvents]::remove_SessionEnding($script:SessionEndingHandler)}catch{}
    $script:PowerModeHandler=$null;$script:SessionEndingHandler=$null;$script:SystemEventBridge=$null;$script:SystemEventCallback=$null;$script:LifecycleHooksInitialized=$false
}

function Start-PCDSLocalApi {
    if(-not [bool]$script:Settings.LocalApiEnabled -or $script:ApiListener){return}
    $port=[int]$script:Settings.LocalApiPort;$token=[string]$script:Settings.LocalApiToken
    if($port -lt 1024 -or $port -gt 65535 -or $token.Length -lt 40){throw 'Invalid Local API port or token.'}
    $listener=[System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback,$port);$listener.Start()
    $queue=New-Object 'System.Collections.Concurrent.ConcurrentQueue[string]'
    $status=[hashtable]::Synchronized(@{mode=[string]$script:Settings.LastMode;switching=$false;version=$AppVersion})
    $runspace=[System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace();$runspace.Open()
    $runspace.SessionStateProxy.SetVariable('Listener',$listener);$runspace.SessionStateProxy.SetVariable('Queue',$queue);$runspace.SessionStateProxy.SetVariable('Token',$token);$runspace.SessionStateProxy.SetVariable('Status',$status)
    $server=@'
while ($Listener.Server.IsBound) {
  $client=$null; $reader=$null
  try { $client=$Listener.AcceptTcpClient() } catch { break }
  try {
    $stream=$client.GetStream();$stream.ReadTimeout=2000
    $reader=[System.IO.StreamReader]::new($stream,[Text.Encoding]::ASCII,$false,1024,$true)
    $requestLine=$reader.ReadLine();if($requestLine -and $requestLine.Length -gt 4096){throw 'HTTP request line too long.'};$headers=@{};$headerCount=0
    while($true){$line=$reader.ReadLine();if($null -eq $line -or $line.Length -eq 0){break};$headerCount++;if($headerCount -gt 64){throw 'Too many HTTP headers.'};if($line.Length -gt 8192){throw 'HTTP header too long.'};$colon=$line.IndexOf(':');if($colon -gt 0){$headers[$line.Substring(0,$colon).Trim().ToLowerInvariant()]=$line.Substring($colon+1).Trim()}}
    $parts=@();if($requestLine){$parts=@($requestLine.Split(' '))}
    $method=if($parts.Count -ge 1){$parts[0]}else{''};$path=if($parts.Count -ge 2){$parts[1]}else{''}
    $remote=$client.Client.RemoteEndPoint;$auth=[string]$headers['authorization'];$expected='Bearer '+$Token;$diff=0
    if($auth.Length -eq $expected.Length){for($i=0;$i -lt $expected.Length;$i++){$diff=$diff -bor ([int][char]$auth[$i] -bxor [int][char]$expected[$i])}}
    $authorized=($remote -and [System.Net.IPAddress]::IsLoopback($remote.Address) -and $auth.Length -eq $expected.Length -and $diff -eq 0)
    $code=200;$reason='OK';$data=@{error='not_found'}
    if(-not $authorized){$code=401;$reason='Unauthorized';$data=@{error='unauthorized'}}
    elseif($method -eq 'GET' -and $path -eq '/api/status'){$data=@{ok=$true;mode=[string]$Status['mode'];switching=[bool]$Status['switching'];version=[string]$Status['version']}}
    elseif($method -eq 'POST' -and $path -in @('/api/switch/pc','/api/switch/console')){
      if([int64]$headers['content-length'] -gt 0 -or $headers['transfer-encoding']){$code=400;$reason='Bad Request';$data=@{error='empty_body_required'}}
      elseif($Queue.Count -ge 8){$code=429;$reason='Too Many Requests';$data=@{error='queue_full'}}
      else{$cmd=if($path -eq '/api/switch/pc'){'PC'}else{'PS5'};[void]$Queue.Enqueue($cmd);$code=202;$reason='Accepted';$data=@{ok=$true;queued=$cmd}}
    }else{$code=404;$reason='Not Found'}
    $body=[Text.Encoding]::UTF8.GetBytes((ConvertTo-Json -InputObject $data -Compress))
    $cr=[char]13;$lf=[char]10
    $headerText=("HTTP/1.1 {0} {1}{2}{3}Content-Type: application/json; charset=utf-8{2}{3}Content-Length: {4}{2}{3}Cache-Control: no-store{2}{3}Connection: close{2}{3}{2}{3}" -f $code,$reason,$cr,$lf,$body.Length)
    $header=[Text.Encoding]::ASCII.GetBytes($headerText)
    $stream.Write($header,0,$header.Length);$stream.Write($body,0,$body.Length);$stream.Flush()
  } catch {} finally {try{if($reader){$reader.Dispose()}}catch{};try{if($client){$client.Close()}}catch{}}
}
'@
    $ps=[powershell]::Create();$ps.Runspace=$runspace;[void]$ps.AddScript($server);$async=$ps.BeginInvoke()
    $script:ApiListener=$listener;$script:ApiQueue=$queue;$script:ApiStatus=$status;$script:ApiRunspace=$runspace;$script:ApiPowerShell=$ps;$script:ApiAsync=$async
    $timer=New-Object System.Windows.Threading.DispatcherTimer;$timer.Interval=[TimeSpan]::FromMilliseconds(200)
    $timer.Add_Tick({
      if($script:ApiStatus){$script:ApiStatus['mode']=[string]$script:Settings.LastMode;$script:ApiStatus['switching']=[bool]$script:SwitchInProgress}
      $cmd=$null
      if($script:ApiQueue -and $script:ApiQueue.TryDequeue([ref]$cmd)){try{Invoke-ScreenSwitch ([string]$cmd)}catch{Write-AppLog ('API switch failed: '+$_.Exception.Message)}}
    })
    $script:ApiTimer=$timer;$timer.Start()
    Write-AppLog ('Local API listening on loopback only: http://127.0.0.1:'+ $port + '/')
}
function Stop-PCDSLocalApi {
    try{if($script:ApiTimer){$script:ApiTimer.Stop()}}catch{}
    try{if($script:ApiListener){$script:ApiListener.Stop()}}catch{}
    try{if($script:ApiPowerShell -and $script:ApiAsync -and -not $script:ApiAsync.IsCompleted){$script:ApiPowerShell.Stop()}}catch{}
    try{if($script:ApiPowerShell){$script:ApiPowerShell.Dispose()}}catch{}
    try{if($script:ApiRunspace){$script:ApiRunspace.Close();$script:ApiRunspace.Dispose()}}catch{}
    $script:ApiListener=$null;$script:ApiQueue=$null;$script:ApiStatus=$null;$script:ApiTimer=$null;$script:ApiPowerShell=$null;$script:ApiRunspace=$null;$script:ApiAsync=$null
}

function Show-PCDisplaySwitchAutomationSettings {
    $d=New-Object System.Windows.Window;$d.Title=(ConvertTo-LocalizedRuntimeText 'تنظیمات پیشرفته و اتوماسیون');$d.Owner=$Window;$d.Width=620;$d.SizeToContent='Height';$d.WindowStartupLocation='CenterOwner';$d.ResizeMode='NoResize';$d.FlowDirection='RightToLeft';$d.FontFamily=$Window.FontFamily;$d.Background=$Window.Resources['PanelBackgroundBrush']
    $p=New-Object System.Windows.Controls.StackPanel;$p.Margin=[System.Windows.Thickness]::new(20)
    $pc=New-Object System.Windows.Controls.TextBox;$pc.Text=[string]$script:Settings.PcHotkey;$pc.FlowDirection='LeftToRight';$console=New-Object System.Windows.Controls.TextBox;$console.Text=[string]$script:Settings.ConsoleHotkey;$console.FlowDirection='LeftToRight'
    $life=New-Object System.Windows.Controls.CheckBox;Set-UiContentText $life (ConvertTo-LocalizedRuntimeText 'تغییر ورودی هنگام Sleep و Shutdown');$life.IsChecked=[bool]$script:Settings.LifecycleSwitchEnabled
    $target=New-Object System.Windows.Controls.ComboBox;[void]$target.Items.Add('PC / DisplayPort');[void]$target.Items.Add('Console / HDMI');$target.SelectedIndex=if($script:Settings.LifecycleTarget -eq 'PC'){0}else{1}
    $api=New-Object System.Windows.Controls.CheckBox;Set-UiContentText $api (ConvertTo-LocalizedRuntimeText 'فعال‌سازی HTTP API محلی');$api.IsChecked=[bool]$script:Settings.LocalApiEnabled
    $port=New-Object System.Windows.Controls.TextBox;$port.Text=[string]$script:Settings.LocalApiPort;$port.FlowDirection='LeftToRight'
    $token=New-Object System.Windows.Controls.TextBox;$token.Text=[string]$script:Settings.LocalApiToken;$token.IsReadOnly=$true;$token.FlowDirection='LeftToRight'
    $newToken=New-Object System.Windows.Controls.Button;Set-UiContentText $newToken (ConvertTo-LocalizedRuntimeText 'تولید توکن جدید');$newToken.Add_Click({$b=[byte[]]::new(32);$r=[Security.Cryptography.RandomNumberGenerator]::Create();try{$r.GetBytes($b)}finally{$r.Dispose()};$token.Text=[Convert]::ToBase64String($b).TrimEnd('=').Replace('+','-').Replace('/','_')}.GetNewClosure())
    $fields=@(
      [pscustomobject]@{Label=(ConvertTo-LocalizedRuntimeText 'میانبر PC');Control=$pc},
      [pscustomobject]@{Label=(ConvertTo-LocalizedRuntimeText 'میانبر Console');Control=$console},
      [pscustomobject]@{Label=(ConvertTo-LocalizedRuntimeText 'هنگام رویداد Power');Control=$life},
      [pscustomobject]@{Label=(ConvertTo-LocalizedRuntimeText 'ورودی مقصد');Control=$target},
      [pscustomobject]@{Label='Local API';Control=$api},
      [pscustomobject]@{Label=(ConvertTo-LocalizedRuntimeText 'پورت API');Control=$port},
      [pscustomobject]@{Label=(ConvertTo-LocalizedRuntimeText 'توکن Bearer');Control=$token}
    )
    foreach($field in $fields){$l=New-Object System.Windows.Controls.TextBlock;Set-UiTextBlockText $l $field.Label;$l.Margin=[System.Windows.Thickness]::new(0,7,0,4);[void]$p.Children.Add($l);[void]$p.Children.Add($field.Control)}
    [void]$p.Children.Add($newToken)
    $hint=New-Object System.Windows.Controls.TextBlock;Set-UiTextBlockText $hint (ConvertTo-LocalizedRuntimeText 'API فقط روی 127.0.0.1 گوش می‌دهد. فرمان Sleep/Shutdown فقط VCP 0x60 را می‌فرستد؛ تغییر توپولوژی و تأیید تصویری انجام نمی‌شود. توکن را محرمانه نگه دار.');$hint.TextWrapping='Wrap';$hint.Margin=[System.Windows.Thickness]::new(0,10,0,10);[void]$p.Children.Add($hint)
    $save=New-Object System.Windows.Controls.Button;Set-UiContentText $save (ConvertTo-LocalizedRuntimeText 'ذخیره');$save.Padding=[System.Windows.Thickness]::new(14,8,14,8)
    $cancel=New-Object System.Windows.Controls.Button;Set-UiContentText $cancel (ConvertTo-LocalizedRuntimeText 'انصراف');$cancel.Padding=[System.Windows.Thickness]::new(14,8,14,8)
    $row=New-Object System.Windows.Controls.StackPanel;$row.Orientation='Horizontal';[void]$row.Children.Add($save);[void]$row.Children.Add($cancel);[void]$p.Children.Add($row);$d.Content=$p
    $save.Add_Click({
      $oldPc=[string]$script:Settings.PcHotkey;$oldConsole=[string]$script:Settings.ConsoleHotkey
      $oldLife=[bool]$script:Settings.LifecycleSwitchEnabled;$oldTarget=[string]$script:Settings.LifecycleTarget
      $oldApi=[bool]$script:Settings.LocalApiEnabled;$oldPort=[int]$script:Settings.LocalApiPort;$oldToken=[string]$script:Settings.LocalApiToken
      try{
        $a=ConvertTo-PCDSHotkeySpec $pc.Text;$b=ConvertTo-PCDSHotkeySpec $console.Text
        if($a.Canonical -eq $b.Canonical){throw 'Hotkeys must be different.'}
        $n=0;if(-not [int]::TryParse($port.Text,[ref]$n) -or $n -lt 1024 -or $n -gt 65535){throw 'API port must be 1024..65535.'}
        if($api.IsChecked -and $token.Text.Length -lt 40){throw 'Generate an API token before enabling the API.'}
        $script:Settings.PcHotkey=$a.Canonical;$script:Settings.ConsoleHotkey=$b.Canonical
        $script:Settings.LifecycleSwitchEnabled=[bool]$life.IsChecked
        $script:Settings.LifecycleTarget=if($target.SelectedIndex -eq 0){'PC'}else{'PS5'}
        $script:Settings.LocalApiEnabled=[bool]$api.IsChecked;$script:Settings.LocalApiPort=$n;$script:Settings.LocalApiToken=$token.Text
        Register-ConfiguredGlobalHotkeys
        Stop-PCDSLocalApi
        if($script:Settings.LocalApiEnabled){Start-PCDSLocalApi}
        Save-Settings
        Write-AppLog 'Automation settings saved.'
        $d.DialogResult=$true;$d.Close()
      }catch{
        $script:Settings.PcHotkey=$oldPc;$script:Settings.ConsoleHotkey=$oldConsole
        $script:Settings.LifecycleSwitchEnabled=$oldLife;$script:Settings.LifecycleTarget=$oldTarget
        $script:Settings.LocalApiEnabled=$oldApi;$script:Settings.LocalApiPort=$oldPort;$script:Settings.LocalApiToken=$oldToken
        try{Register-ConfiguredGlobalHotkeys}catch{Write-AppLog ('Hotkey rollback failed: '+$_.Exception.Message)}
        try{Stop-PCDSLocalApi;if($oldApi){Start-PCDSLocalApi}}catch{Write-AppLog ('API rollback failed: '+$_.Exception.Message)}
        try{Save-Settings}catch{Write-AppLog ('Settings rollback persistence failed: '+$_.Exception.Message)}
        Show-Message $_.Exception.Message 'Automation settings' 'OK' 'Error'|Out-Null
      }
    }.GetNewClosure())
    $cancel.Add_Click({$d.DialogResult=$false;$d.Close()}.GetNewClosure())
    [void]$d.ShowDialog()
}
function Initialize-PCDisplaySwitchAutomation {Initialize-PCDSLifecycleHooks;if($script:Settings.LocalApiEnabled){try{Start-PCDSLocalApi}catch{Write-AppLog ('Local API startup failed: '+$_.Exception.Message)}}}
function Stop-PCDisplaySwitchAutomation {Stop-PCDSLifecycleHooks;Stop-PCDSLocalApi;Unregister-ConfiguredGlobalHotkeys}
