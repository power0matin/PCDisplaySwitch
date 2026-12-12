# Optional automation features for PCDisplaySwitch. Dot-sourced by the main WPF script.

function ConvertTo-PCDSHotkeySpec([string]$Shortcut) {
    $parts=@($Shortcut.Split('+') | ForEach-Object {$_.Trim()} | Where-Object {$_})
    if($parts.Count -lt 2){throw 'Hotkey requires a modifier and one key.'}
    [uint32]$mods=0; $keyName=$null
    foreach($part in $parts){
        switch -Regex ($part.ToLowerInvariant()){
            '^(ctrl|control)$' {$mods=$mods -bor 0x2;continue}
            '^alt$' {$mods=$mods -bor 0x1;continue}
            '^shift$' {$mods=$mods -bor 0x4;continue}
            '^(win|windows)$' {$mods=$mods -bor 0x8;continue}
            default {if($keyName){throw 'Only one non-modifier key is allowed.'};$keyName=$part}
        }
    }
    if(($mods -band 0xB)-eq 0){throw 'Ctrl, Alt or Win is required.'}
    if(-not $keyName){throw 'Missing main key.'}
    if($keyName -match '^[A-Za-z]$'){$key=[System.Windows.Forms.Keys][char]$keyName.ToUpperInvariant()}
    elseif($keyName -match '^[0-9]$'){$key=[System.Windows.Forms.Keys]([int][System.Windows.Forms.Keys]::D0+[int]::Parse($keyName))}
    elseif($keyName -match '^(?i)F([1-9]|1[0-9]|2[0-4])$'){$key=[System.Windows.Forms.Keys]([int][System.Windows.Forms.Keys]::F1+([int]$Matches[1]-1))}
    else{try{$key=[System.Windows.Forms.Keys][Enum]::Parse([System.Windows.Forms.Keys],$keyName,$true)}catch{throw ('Unsupported key: '+$keyName)}}
    if([int]$key -eq 0 -or $key -in @([System.Windows.Forms.Keys]::ControlKey,[System.Windows.Forms.Keys]::Menu,[System.Windows.Forms.Keys]::ShiftKey,[System.Windows.Forms.Keys]::LWin,[System.Windows.Forms.Keys]::RWin)){throw 'Invalid main key.'}
    $canonical=($parts|ForEach-Object{switch -Regex ($_.ToLowerInvariant()){'^(ctrl|control)$'{'Ctrl'}'^alt$'{'Alt'}'^shift$'{'Shift'}'^(win|windows)$'{'Win'}default{(Get-Culture).TextInfo.ToTitleCase($_.ToLowerInvariant())}}}) -join '+'
    return [pscustomobject]@{Modifiers=$mods;VirtualKey=[uint32]([int]$key);Canonical=$canonical}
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
    Unregister-ConfiguredGlobalHotkeys
    $pc=ConvertTo-PCDSHotkeySpec ([string]$script:Settings.PcHotkey)
    $console=ConvertTo-PCDSHotkeySpec ([string]$script:Settings.ConsoleHotkey)
    if($pc.Canonical -eq $console.Canonical){throw 'PC and Console hotkeys must be different.'}
    $a=[PCDisplaySwitchNative.Native]::RegisterApplicationHotKey($script:HotKeyHandle,0x5101,$pc.Modifiers,$pc.VirtualKey)
    $b=[PCDisplaySwitchNative.Native]::RegisterApplicationHotKey($script:HotKeyHandle,0x5102,$console.Modifiers,$console.VirtualKey)
    if($a){$script:RegisteredHotKeys.Add(0x5101)}
    if($b){$script:RegisteredHotKeys.Add(0x5102)}
    if(-not $a -or -not $b){Unregister-ConfiguredGlobalHotkeys;throw 'Hotkey registration failed or conflicts with another application.'}
    Write-AppLog ('Configured hotkeys active: PC='+$pc.Canonical+'; Console='+$console.Canonical+'.')
}

function Invoke-PCDSLifecycleInputSwitch([string]$Reason){
    if(-not [bool]$script:Settings.LifecycleSwitchEnabled -or $script:SwitchInProgress -or $script:WorkflowActive){return}
    $target=[string]$script:Settings.LifecycleTarget
    if($target -notin @('PC','PS5')){return}
    $action=[Action]{
        try{
            if($script:SwitchInProgress -or $script:WorkflowActive){return}
            $display=Find-SelectedDisplay $script:Settings.AsusFriendlyName $script:Settings.AsusDeviceId $script:Settings.AsusGdiName
            if(-not $display -or -not $display.AttachedToDesktop){Write-AppLog 'Power-transition input change skipped: input display is not attached.';return}
            $value=if($target -eq 'PC'){Convert-InputCodeToValue ([string]$script:Settings.DisplayPortInputValue)}else{Convert-InputCodeToValue ([string]$script:Settings.HdmiInputValue)}
            $null=Set-MonitorInputSource ([string]$display.DeviceId) ([string]$display.GdiName) $value
            Write-AppLog ('Power-transition VCP 0x60 command sent; target='+$target+'; event='+$Reason+'. No topology change or visual confirmation was performed.')
        }catch{Write-AppLog ('Power-transition input command failed: '+$_.Exception.Message)}
    }
    try{if($Window.Dispatcher -and -not $Window.Dispatcher.HasShutdownStarted){$Window.Dispatcher.Invoke($action,[System.Windows.Threading.DispatcherPriority]::Send,[TimeSpan]::FromSeconds(3))|Out-Null}}catch{Write-AppLog ('Power-transition handler timed out: '+$_.Exception.Message)}
}
function Initialize-PCDSLifecycleHooks {
    if($script:LifecycleHooksInitialized){return}
    $script:PowerModeHandler=[Microsoft.Win32.PowerModeChangedEventHandler]{param($sender,$e) if($e.Mode -eq [Microsoft.Win32.PowerModes]::Suspend){Invoke-PCDSLifecycleInputSwitch 'Sleep'}}
    $script:SessionEndingHandler=[Microsoft.Win32.SessionEndingEventHandler]{param($sender,$e) Invoke-PCDSLifecycleInputSwitch 'ShutdownOrLogoff'}
    [Microsoft.Win32.SystemEvents]::add_PowerModeChanged($script:PowerModeHandler)
    [Microsoft.Win32.SystemEvents]::add_SessionEnding($script:SessionEndingHandler)
    $script:LifecycleHooksInitialized=$true
}
function Stop-PCDSLifecycleHooks {
    if(-not $script:LifecycleHooksInitialized){return}
    try{[Microsoft.Win32.SystemEvents]::remove_PowerModeChanged($script:PowerModeHandler)}catch{}
    try{[Microsoft.Win32.SystemEvents]::remove_SessionEnding($script:SessionEndingHandler)}catch{}
    $script:PowerModeHandler=$null;$script:SessionEndingHandler=$null;$script:LifecycleHooksInitialized=$false
}

function Start-PCDSLocalApi {
    if(-not [bool]$script:Settings.LocalApiEnabled -or $script:ApiListener){return}
    $port=[int]$script:Settings.LocalApiPort;$token=[string]$script:Settings.LocalApiToken
    if($port -lt 1024 -or $port -gt 65535 -or $token.Length -lt 40){throw 'Invalid Local API port or token.'}
    $listener=New-Object System.Net.HttpListener;$listener.Prefixes.Add(('http://127.0.0.1:{0}/' -f $port));$listener.Start()
    $queue=New-Object 'System.Collections.Concurrent.ConcurrentQueue[string]'
    $status=[hashtable]::Synchronized(@{mode=[string]$script:Settings.LastMode;switching=$false;version=$AppVersion})
    $runspace=[System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace();$runspace.Open()
    $runspace.SessionStateProxy.SetVariable('Listener',$listener);$runspace.SessionStateProxy.SetVariable('Queue',$queue);$runspace.SessionStateProxy.SetVariable('Token',$token);$runspace.SessionStateProxy.SetVariable('Status',$status)
    $server=@'
while ($Listener.IsListening) {
  $ctx=$null
  try{$ctx=$Listener.GetContext()}catch{break}
  try{
    $req=$ctx.Request;$res=$ctx.Response
    $authorized=([System.Net.IPAddress]::IsLoopback($req.RemoteEndPoint.Address)) -and ([string]$req.Headers['Authorization'] -ceq ('Bearer '+$Token))
    $code=200;$data=@{error='not_found'}
    if(-not $authorized){$code=401;$data=@{error='unauthorized'}}
    elseif($req.HttpMethod -eq 'GET' -and $req.Url.AbsolutePath -eq '/api/status'){$data=@{ok=$true;mode=[string]$Status['mode'];switching=[bool]$Status['switching'];version=[string]$Status['version']}}
    elseif($req.HttpMethod -eq 'POST' -and $req.Url.AbsolutePath -in @('/api/switch/pc','/api/switch/console')){
      if($req.ContentLength64 -gt 0){$code=400;$data=@{error='empty_body_required'}}
      elseif($Queue.Count -ge 8){$code=429;$data=@{error='queue_full'}}
      else{$cmd=if($req.Url.AbsolutePath -eq '/api/switch/pc'){'PC'}else{'PS5'};[void]$Queue.Enqueue($cmd);$code=202;$data=@{ok=$true;queued=$cmd}}
    }
    $bytes=[Text.Encoding]::UTF8.GetBytes((ConvertTo-Json -InputObject $data -Compress))
    $res.StatusCode=$code;$res.ContentType='application/json; charset=utf-8';$res.Headers['Cache-Control']='no-store';$res.ContentLength64=$bytes.Length;$res.OutputStream.Write($bytes,0,$bytes.Length);$res.Close()
  }catch{try{$ctx.Response.StatusCode=500;$ctx.Response.Close()}catch{}}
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
    try{if($script:ApiListener){$script:ApiListener.Stop();$script:ApiListener.Close()}}catch{}
    try{if($script:ApiPowerShell -and $script:ApiAsync -and -not $script:ApiAsync.IsCompleted){$script:ApiPowerShell.Stop()}}catch{}
    try{if($script:ApiPowerShell){$script:ApiPowerShell.Dispose()}}catch{}
    try{if($script:ApiRunspace){$script:ApiRunspace.Close();$script:ApiRunspace.Dispose()}}catch{}
    $script:ApiListener=$null;$script:ApiQueue=$null;$script:ApiStatus=$null;$script:ApiTimer=$null;$script:ApiPowerShell=$null;$script:ApiRunspace=$null;$script:ApiAsync=$null
}

function Show-PCDisplaySwitchAutomationSettings {
    $d=New-Object System.Windows.Window;$d.Title='تنظیمات پیشرفته و اتوماسیون';$d.Owner=$Window;$d.Width=620;$d.SizeToContent='Height';$d.WindowStartupLocation='CenterOwner';$d.ResizeMode='NoResize';$d.FlowDirection='RightToLeft';$d.FontFamily=$Window.FontFamily;$d.Background=$Window.Resources['PanelBackgroundBrush']
    $p=New-Object System.Windows.Controls.StackPanel;$p.Margin=[System.Windows.Thickness]::new(20)
    $pc=New-Object System.Windows.Controls.TextBox;$pc.Text=[string]$script:Settings.PcHotkey;$pc.FlowDirection='LeftToRight';$console=New-Object System.Windows.Controls.TextBox;$console.Text=[string]$script:Settings.ConsoleHotkey;$console.FlowDirection='LeftToRight'
    $life=New-Object System.Windows.Controls.CheckBox;Set-UiContentText $life 'تغییر ورودی هنگام Sleep و Shutdown';$life.IsChecked=[bool]$script:Settings.LifecycleSwitchEnabled
    $target=New-Object System.Windows.Controls.ComboBox;[void]$target.Items.Add('PC / DisplayPort');[void]$target.Items.Add('Console / HDMI');$target.SelectedIndex=if($script:Settings.LifecycleTarget -eq 'PC'){0}else{1}
    $api=New-Object System.Windows.Controls.CheckBox;Set-UiContentText $api 'فعال‌سازی HTTP API محلی';$api.IsChecked=[bool]$script:Settings.LocalApiEnabled
    $port=New-Object System.Windows.Controls.TextBox;$port.Text=[string]$script:Settings.LocalApiPort;$port.FlowDirection='LeftToRight'
    $token=New-Object System.Windows.Controls.TextBox;$token.Text=[string]$script:Settings.LocalApiToken;$token.IsReadOnly=$true;$token.FlowDirection='LeftToRight'
    $newToken=New-Object System.Windows.Controls.Button;Set-UiContentText $newToken 'تولید توکن جدید';$newToken.Add_Click({$b=[byte[]]::new(32);$r=[Security.Cryptography.RandomNumberGenerator]::Create();try{$r.GetBytes($b)}finally{$r.Dispose()};$token.Text=[Convert]::ToBase64String($b).TrimEnd('=').Replace('+','-').Replace('/','_')}.GetNewClosure())
    foreach($pair in @(@('میانبر PC',$pc),@('میانبر Console',$console),@('هنگام رویداد Power',$life),@('ورودی مقصد',$target),@('Local API',$api),@('پورت API',$port),@('توکن Bearer',$token))){$l=New-Object System.Windows.Controls.TextBlock;Set-UiTextBlockText $l $pair[0];$l.Margin=[System.Windows.Thickness]::new(0,7,0,4);[void]$p.Children.Add($l);[void]$p.Children.Add($pair[1])}
    [void]$p.Children.Add($newToken)
    $hint=New-Object System.Windows.Controls.TextBlock;Set-UiTextBlockText $hint 'API فقط روی 127.0.0.1 گوش می‌دهد. فرمان Sleep/Shutdown فقط VCP 0x60 را می‌فرستد؛ تغییر توپولوژی و تأیید تصویری انجام نمی‌شود. توکن را محرمانه نگه دار.';$hint.TextWrapping='Wrap';$hint.Margin=[System.Windows.Thickness]::new(0,10,0,10);[void]$p.Children.Add($hint)
    $save=New-Object System.Windows.Controls.Button;Set-UiContentText $save 'ذخیره';$save.Padding=[System.Windows.Thickness]::new(14,8,14,8)
    $cancel=New-Object System.Windows.Controls.Button;Set-UiContentText $cancel 'انصراف';$cancel.Padding=[System.Windows.Thickness]::new(14,8,14,8)
    $row=New-Object System.Windows.Controls.StackPanel;$row.Orientation='Horizontal';[void]$row.Children.Add($save);[void]$row.Children.Add($cancel);[void]$p.Children.Add($row);$d.Content=$p
    $save.Add_Click({
      try{
        $a=ConvertTo-PCDSHotkeySpec $pc.Text;$b=ConvertTo-PCDSHotkeySpec $console.Text;if($a.Canonical -eq $b.Canonical){throw 'Hotkeys must be different.'}
        $n=0;if(-not [int]::TryParse($port.Text,[ref]$n) -or $n -lt 1024 -or $n -gt 65535){throw 'API port must be 1024..65535.'}
        if($api.IsChecked -and $token.Text.Length -lt 40){throw 'Generate an API token before enabling the API.'}
        $script:Settings.PcHotkey=$a.Canonical;$script:Settings.ConsoleHotkey=$b.Canonical;$script:Settings.LifecycleSwitchEnabled=[bool]$life.IsChecked;$script:Settings.LifecycleTarget=if($target.SelectedIndex -eq 0){'PC'}else{'PS5'};$script:Settings.LocalApiEnabled=[bool]$api.IsChecked;$script:Settings.LocalApiPort=$n;$script:Settings.LocalApiToken=$token.Text
        Save-Settings;Register-ConfiguredGlobalHotkeys;Stop-PCDSLocalApi;if($script:Settings.LocalApiEnabled){Start-PCDSLocalApi};Write-AppLog 'Automation settings saved.';$d.DialogResult=$true;$d.Close()
      }catch{Show-Message $_.Exception.Message 'Automation settings' 'OK' 'Error'|Out-Null}
    }.GetNewClosure())
    $cancel.Add_Click({$d.DialogResult=$false;$d.Close()}.GetNewClosure())
    [void]$d.ShowDialog()
}
function Initialize-PCDisplaySwitchAutomation {Initialize-PCDSLifecycleHooks;if($script:Settings.LocalApiEnabled){try{Start-PCDSLocalApi}catch{Write-AppLog ('Local API startup failed: '+$_.Exception.Message)}}}
function Stop-PCDisplaySwitchAutomation {Stop-PCDSLifecycleHooks;Stop-PCDSLocalApi;Unregister-ConfiguredGlobalHotkeys}
