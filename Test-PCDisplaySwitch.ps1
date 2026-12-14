[CmdletBinding()]
param(
    [string]$ResultsPath,
    [ValidateSet('Auto', 'Source', 'Package')][string]$Mode = 'Auto'
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$Root = Split-Path -Parent $MyInvocation.MyCommand.Path
$MainScript = Join-Path $Root 'PCDisplaySwitch.ps1'
$Failures = New-Object System.Collections.Generic.List[string]
$Passes = New-Object System.Collections.Generic.List[string]
$Skips = New-Object System.Collections.Generic.List[string]
$Results = New-Object System.Collections.Generic.List[object]
$IsWindowsHost = ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT)
$IsWindowsPowerShell51 = ($IsWindowsHost -and $PSVersionTable.PSEdition -eq 'Desktop' -and $PSVersionTable.PSVersion.Major -eq 5 -and $PSVersionTable.PSVersion.Minor -eq 1)
$script:Area = 'static'
$script:ReportedVersion = ''
if ($Mode -eq 'Auto') {
    $Mode = if (Test-Path -LiteralPath (Join-Path (Join-Path $Root 'build') 'build_release.py')) { 'Source' } else { 'Package' }
}
# Files regenerated on every build; they are excluded from the digest that binds Windows evidence to a build.
$GeneratedFiles = @('BUILD_MANIFEST.json', 'QA_STATIC_RESULTS.json', 'TEST_REPORT.md')

function Add-TestResult([string]$Status, [string]$Name, [string]$Reason, [string]$Kind) {
    $Results.Add([pscustomobject]@{ name = $Name; status = $Status; area = $script:Area; kind = $Kind; reason = $Reason })
}

function Assert-Test([bool]$Condition, [string]$Name, [string]$Details = '') {
    if ($Condition) {
        $Passes.Add($Name)
        Add-TestResult 'PASS' $Name '' ''
    } else {
        $Failures.Add(($Name + $(if ($Details) { ': ' + $Details } else { '' })))
        Add-TestResult 'FAIL' $Name $Details ''
    }
}

# A skip is only legitimate for a stated precondition (kind: platform, host, mode, artifact).
# It is never a substitute for a failure and is never counted as a pass.
function Skip-Test([string]$Name, [string]$Reason, [string]$Kind) {
    $Skips.Add(($Name + ': ' + $Reason))
    Add-TestResult 'SKIP' $Name $Reason $Kind
}

function Get-PackageDigest($Manifest) {
    $lines = New-Object System.Collections.Generic.List[string]
    foreach ($entry in @($Manifest.files)) {
        if ($GeneratedFiles -contains [string]$entry.path) { continue }
        $lines.Add(([string]$entry.path + "`t" + ([string]$entry.sha256).ToLowerInvariant()))
    }
    $sorted = $lines.ToArray()
    [Array]::Sort($sorted, [StringComparer]::Ordinal)
    $text = (($sorted | ForEach-Object { $_ + "`n" }) -join '')
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($sha.ComputeHash([Text.UTF8Encoding]::new($false).GetBytes($text))).Replace('-', '').ToLowerInvariant()) }
    finally { $sha.Dispose() }
}

try {
    Assert-Test (Test-Path -LiteralPath $MainScript -PathType Leaf) 'Main script exists'
    if (-not (Test-Path -LiteralPath $MainScript -PathType Leaf)) { throw 'PCDisplaySwitch.ps1 is missing.' }

    $bytes = [System.IO.File]::ReadAllBytes($MainScript)
    $hasBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
    Assert-Test $hasBom 'PowerShell source is UTF-8 with BOM'

    $tokens = $null
    $parseErrors = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($MainScript, [ref]$tokens, [ref]$parseErrors)
    $parseDetails = @($parseErrors | ForEach-Object { 'line {0}, column {1}: {2}' -f $_.Extent.StartLineNumber, $_.Extent.StartColumnNumber, $_.Message }) -join '; '
    Assert-Test ($parseErrors.Count -eq 0) 'PowerShell parser' $parseDetails
    $automationPath = Join-Path $Root 'PCDisplaySwitch.Automation.ps1'
    Assert-Test (Test-Path -LiteralPath $automationPath -PathType Leaf) 'Automation module is packaged'
    if (Test-Path -LiteralPath $automationPath -PathType Leaf) {
        $automationSource = Get-Content -LiteralPath $automationPath -Raw -Encoding UTF8
        $automationTokens = $null; $automationErrors = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile($automationPath, [ref]$automationTokens, [ref]$automationErrors)
        Assert-Test ($automationErrors.Count -eq 0) 'Automation module PowerShell parser' (($automationErrors | ForEach-Object Message) -join '; ')
        Assert-Test ($automationSource -match 'ConvertTo-PCDSHotkeySpec' -and $automationSource -match 'Register-ConfiguredGlobalHotkeys') 'Configurable global hotkeys are implemented'
        Assert-Test ($automationSource -match 'add_PowerModeChanged' -and $automationSource -match 'add_SessionEnding' -and $automationSource -match 'LifecycleSwitchEnabled') 'Power-transition switching is opt-in'
        Assert-Test ($automationSource -match 'Get-WinEvent' -and $automationSource -match 'EventID=1074' -and $automationSource -match 'SessionEndReasons.*Logoff' -and $automationSource -match 'ShutdownBlockReasonCreate') 'Shutdown switching skips logoff/restart and waits for a confirmed power-off event'
        Assert-Test ($automationSource -match 'TcpListener' -and $automationSource -match '127.0.0.1' -and $automationSource -match 'Authorization' -and $automationSource -match 'ConcurrentQueue') 'Local API is loopback-only, authenticated and queue-based'
        Assert-Test ($automationSource -match '/api/status' -and $automationSource -match '/api/switch/pc' -and $automationSource -match '/api/switch/console') 'Local API exposes status and switch endpoints'
    }

    $source = [System.IO.File]::ReadAllText($MainScript, [System.Text.Encoding]::UTF8)
    $localizationSource = [System.IO.File]::ReadAllText((Join-Path $Root 'PCDisplaySwitch.Localization.ps1'), [System.Text.Encoding]::UTF8)
    $chromeIconSource = [regex]::Match($source, '(?s)<Button x:Name="LanguageButton".*?<Button x:Name="MinButton"').Value
    # Every script the main file dot-sources must be listed as required by the installer, or a packaged
    # install would start and crash on the missing file.
    $installerSource = Get-Content -LiteralPath (Join-Path $Root 'Install-PCDisplaySwitch.ps1') -Raw -Encoding UTF8
    foreach ($m in [regex]::Matches($source, "(?m)^\s*\.\s+\(Join-Path\s+\`$PSScriptRoot\s+'([^']+)'\)")) {
        $dep = $m.Groups[1].Value
        Assert-Test (Test-Path -LiteralPath (Join-Path $Root $dep) -PathType Leaf) ("Dot-sourced dependency exists: $dep")
        Assert-Test ($installerSource.Contains("'" + $dep + "'")) ("Installer requires dot-sourced dependency: $dep")
    }
    $faLocale = Get-Content -LiteralPath (Join-Path $Root 'locales\fa-IR.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    $enLocale = Get-Content -LiteralPath (Join-Path $Root 'locales\en-US.json') -Raw -Encoding UTF8 | ConvertFrom-Json

    # Behavioural regression suites (run in a child host of the same PowerShell edition).
    $hostExe = (Get-Process -Id $PID).Path
    foreach ($suite in @(
        @{ File = 'Automation.Tests.ps1'; Name = 'Automation module: StrictMode-safe initialisation and UI-thread event bridge' },
        @{ File = 'RuntimeCatalog.Tests.ps1'; Name = 'Localization: every Persian runtime string has an English translation; fa-IR is unchanged' },
        @{ File = 'AutoConfigure.Tests.ps1'; Name = 'Auto Configure: section 2 input codes and read-back confirmation; HDMI test always returns to DP' },
        @{ File = 'PrimaryMonitor.Tests.ps1'; Name = 'Primary monitor: identification, planning, reconcile and no-rebind regression suite' })) {
        $suitePath = Join-Path $Root ('tests\' + $suite.File)
        if (Test-Path -LiteralPath $suitePath -PathType Leaf) {
            $suiteOutput = & $hostExe -NoProfile -ExecutionPolicy Bypass -File $suitePath 2>&1 | Out-String
            Assert-Test ($LASTEXITCODE -eq 0 -and $suiteOutput -match 'ALL PASS') $suite.Name (($suiteOutput -split "`n" | Where-Object { $_ -match '^FAIL' }) -join '; ')
        } else {
            Skip-Test $suite.Name 'The tests directory is not part of the packaged payload.' 'artifact'
        }
    }
    Assert-Test ($source -match 'window layout contains more than 250' -and $source -match 'Saved monitor unavailable') 'Workspace restore validates snapshots and falls back when a saved monitor is disconnected'
    Assert-Test ($source -match 'PCDisplaySwitch.Automation.ps1' -and $source -match 'BtnAutomationSettings') 'Advanced automation module is loaded and reachable from Setup UI'
    Assert-Test ($source -match 'device-bound visual calibration' -and $source -match 'Test-InputVisualConfirmation \$Mode \$DeviceId') 'Saved input confirmation is bound to the exact ASUS identity and selected VCP code'
    $confirmStart = $source.IndexOf('function Confirm-InputSwitch(')
    $confirmEnd = $source.IndexOf('function Get-Displays {', $confirmStart)
    $confirmSource = if ($confirmStart -ge 0 -and $confirmEnd -gt $confirmStart) { $source.Substring($confirmStart, $confirmEnd - $confirmStart) } else { '' }
    Assert-Test ($confirmSource -match 'Readback\.Verified' -and $confirmSource -match 'hasSavedVisualConfirmation' -and $confirmSource -match 'device-bound visual calibration') 'Non-standard DDC read-back may reuse only a device-bound, code-bound physical confirmation'
    Assert-Test ($source -match 'ControlMyMonitorUseOnlyOneByte' -and $source -match 'InputByteModeCombo' -and $source -match 'UseOnlyOneByte=0' -and $source -match 'UseOnlyOneByte=1') 'ControlMyMonitor byte mode is user configurable'
    Assert-Test ($source -match 'StrictModeNeedsMigration' -and $source -match 'StrictSecondScreenOnlyExplicit') 'Legacy strict-default settings are migrated to Safe Mode'
    Assert-Test ($source -match 'InputMappingNeedsMigration' -and $source -match 'InputMappingReviewed') 'Legacy input mappings are invalidated until reviewed on this hardware'
    $snapshotStart = $source.IndexOf('function Get-SwitchSnapshot {')
    $snapshotEnd = $source.IndexOf('function Restore-SwitchSnapshot(', $snapshotStart)
    $snapshotSource = if ($snapshotStart -ge 0 -and $snapshotEnd -gt $snapshotStart) { $source.Substring($snapshotStart, $snapshotEnd - $snapshotStart) } else { '' }
    Assert-Test ($snapshotSource -match 'Never infer the physical source from LastMode' -and $snapshotSource -match 'InputMappingReviewed' -and $snapshotSource -match 'Test-InputVisualConfirmation') 'Rollback never guesses physical input from a stale profile label'
    $versionMatch = [regex]::Match($source, '(?m)^\$AppVersion\s*=\s*''(\d+\.\d+\.\d+)''')
    $displayMatch = [regex]::Match($source, '(?m)^\$AppDisplayVersion\s*=\s*''(\d+\.\d+\.\d+)''')
    if ($versionMatch.Success) { $script:ReportedVersion = $versionMatch.Groups[1].Value }
    Assert-Test ($versionMatch.Success -and $displayMatch.Success -and $versionMatch.Groups[1].Value -eq $displayMatch.Groups[1].Value) 'Application version metadata is consistent'
    Assert-Test ($source -notmatch '0\.2\.1 PREVIEW|0\.2\.5 PREVIEW|0\.2\.6 PREVIEW|0\.2\.7 PREVIEW|0\.2\.8 PREVIEW|0\.2\.9 PREVIEW|0\.2\.10 PREVIEW|0\.2\.11 PREVIEW|0\.2\.12 PREVIEW|0\.2\.13 PREVIEW|0\.2\.14 PREVIEW|نسخه آزمایشی · 0\.2\.5|نسخه آزمایشی · 0\.2\.6|نسخه آزمایشی · 0\.2\.7|نسخه آزمایشی · 0\.2\.8|نسخه آزمایشی · 0\.2\.9|نسخه آزمایشی · 0\.2\.10|# PCDisplaySwitch 0\.2\.4|# PCDisplaySwitch 0\.2\.6|# PCDisplaySwitch 0\.2\.7|# PCDisplaySwitch 0\.2\.8') 'No stale UI/header version labels remain'
    Assert-Test ($source -match '\[switch\]\$StartMinimized' -and $source -match 'ShowInTaskbar = \$false') 'Start-minimized startup mode is implemented'
    Assert-Test ($source -match 'function ConvertTo-BidiSafeText' -and $source -match '\[char\]0x2066' -and $source -match '\[char\]0x2069') 'Mixed-script text uses Unicode LRI/PDI isolates'
    $mainBidiPatternMatch = [regex]::Match($source, "(?s)function ConvertTo-BidiSafeText.*?\`$pattern\s*=\s*'([^']+)'")
    $mainBidiPattern = if ($mainBidiPatternMatch.Success) { $mainBidiPatternMatch.Groups[1].Value } else { '' }
    Assert-Test ($mainBidiPatternMatch.Success -and $mainBidiPattern.Contains('https?://') -and $mainBidiPattern.Contains('\(') -and $mainBidiPattern.Contains('\[') -and $mainBidiPattern.Contains('[/-]{1,2}')) 'Bidi tokenizer covers URLs, command switches, parenthesized codes and bracketed identifiers'
    if ($mainBidiPatternMatch.Success) {
        $sampleMixed = 'فرمان DisplayPort (0x0F) برای ASUS VG248QG در C:\Users\ExampleUser\AppData\Local\PCDisplaySwitch ثبت شد؛ نسخه 1.0.2 و کلید Ctrl + Alt + P.'
        $lri = [string][char]0x2066; $pdi = [string][char]0x2069
        $sampleFormatted = [System.Text.RegularExpressions.Regex]::Replace($sampleMixed, $mainBidiPattern, [System.Text.RegularExpressions.MatchEvaluator]{ param($m) return ($lri + $m.Value + $pdi) }.GetNewClosure())
        Assert-Test ($sampleFormatted.Contains($lri + 'DisplayPort' + $pdi) -and $sampleFormatted.Contains($lri + '(0x0F)' + $pdi) -and $sampleFormatted.Contains($lri + 'ASUS VG248QG' + $pdi) -and $sampleFormatted.Contains($lri + 'C:\Users\ExampleUser\AppData\Local\PCDisplaySwitch' + $pdi) -and $sampleFormatted.Contains($lri + 'Ctrl + Alt + P' + $pdi)) 'Mixed-script regression samples preserve phrases, parentheses, paths, versions and shortcuts'
        $sampleTechnical = 'خطا: MultiMonitorTool.exe با کد 1؛ دستگاه MONITOR\AUS24AC و آدرس 192.168.1.10؛ فایل [TEST_REPORT.md].'
        $technicalFormatted = [System.Text.RegularExpressions.Regex]::Replace($sampleTechnical, $mainBidiPattern, [System.Text.RegularExpressions.MatchEvaluator]{ param($m) return ($lri + $m.Value + $pdi) }.GetNewClosure())
        Assert-Test ($technicalFormatted.Contains($lri + 'MultiMonitorTool.exe' + $pdi) -and $technicalFormatted.Contains($lri + 'MONITOR\AUS24AC' + $pdi) -and $technicalFormatted.Contains($lri + '192.168.1.10' + $pdi) -and $technicalFormatted.Contains($lri + '[TEST_REPORT.md]' + $pdi)) 'Bidi regression covers executable names, hardware IDs, IP addresses and bracketed filenames'
        $sampleQuotedPath = 'مسیر "C:\Program Files\NirSoft\ControlMyMonitor.exe" پیدا نشد.'
        $quotedPathFormatted = [System.Text.RegularExpressions.Regex]::Replace($sampleQuotedPath, $mainBidiPattern, [System.Text.RegularExpressions.MatchEvaluator]{ param($m) return ($lri + $m.Value + $pdi) }.GetNewClosure())
        Assert-Test ($quotedPathFormatted.Contains($lri + '"C:\Program Files\NirSoft\ControlMyMonitor.exe"' + $pdi)) 'Bidi regression keeps quoted Windows paths with spaces as one LTR run'
        $sampleSwitch = 'فرمان /disable و -ExecutionPolicy برای PCDisplaySwitch اجرا شد.'
        $switchFormatted = [System.Text.RegularExpressions.Regex]::Replace($sampleSwitch, $mainBidiPattern, [System.Text.RegularExpressions.MatchEvaluator]{ param($m) return ($lri + $m.Value + $pdi) }.GetNewClosure())
        Assert-Test ($switchFormatted.Contains($lri + '/disable' + $pdi) -and $switchFormatted.Contains($lri + '-ExecutionPolicy' + $pdi)) 'Bidi regression isolates Unix and PowerShell command-line switches'
    }
    Assert-Test ($source -match 'function Set-UiTextBlockText' -and $source -match 'FlowDirection\]::RightToLeft' -and $source -match 'FlowDirection\]::LeftToRight' -and $source -match "GetLanguage\('fa-IR'\)" -and $source -match "GetLanguage\('en-US'\)") 'UI text sets explicit RTL/LTR direction and language metadata'
    Assert-Test ($source -match 'TextAlignment -ne \[System.Windows.TextAlignment\]::Center' -and $source -match 'TextAlignment = \[System.Windows.TextAlignment\]::Left' -and $source -notmatch 'TextAlignment = \[System.Windows.TextAlignment\]::Right' -and $source -notmatch 'TextWrapping\" Value=\"NoWrap') 'Script-aware alignment preserves centered controls and avoids forced no-wrap clipping'
    Assert-Test ($source -match 'DownloadFileAsync' -and $source -match 'DispatcherPriority]::Background' -and $source -match 'Add_ContentRendered') 'Font download and hardware discovery are deferred until after first render'
    Assert-Test ($source -match '(?s)try \{\s*Initialize-DastkhatFont\s*\} catch') 'Cache-first font initialization remains active before asynchronous fallback download'
    $fontAsyncStart = $source.IndexOf('function Complete-DastkhatFontDownload {')
    $fontAsyncEnd = $source.IndexOf('function Test-ContainsRtlScript', $fontAsyncStart)
    $fontAsyncSource = if ($fontAsyncStart -ge 0 -and $fontAsyncEnd -gt $fontAsyncStart) { $source.Substring($fontAsyncStart, $fontAsyncEnd - $fontAsyncStart) } else { '' }
    Assert-Test ($fontAsyncSource -match '\$script:FontDownloadContext' -and $fontAsyncSource -match 'Test-DastkhatFontFile' -and $fontAsyncSource -match 'Apply-LoadedDastkhatFont' -and $fontAsyncSource -match '\$script:FontDownloadDispatcherAction = \[Action\]\{ Complete-DastkhatFontDownload \}' -and $fontAsyncSource -notmatch '\.GetNewClosure\(') 'Async font callbacks use script-scope state and retain access to application functions'
    $startupAsyncStart = $source.IndexOf('function Invoke-DeferredStartup {')
    $startupAsyncEnd = $source.IndexOf('# Do not block first paint', $startupAsyncStart)
    $startupAsyncSource = if ($startupAsyncStart -ge 0 -and $startupAsyncEnd -gt $startupAsyncStart) { $source.Substring($startupAsyncStart, $startupAsyncEnd - $startupAsyncStart) } else { '' }
    Assert-Test ($startupAsyncSource -match 'Update-ToolState' -and $startupAsyncSource -match 'Write-AppLog' -and $startupAsyncSource -match '\$script:StartupNeedsSetup' -and $startupAsyncSource -match '\$script:StartupStartMinimized' -and $source -match '\$script:DeferredStartupAction = \[Action\]\{ Invoke-DeferredStartup \}' -and $source -match 'BeginInvoke\([^\r\n]+\$script:DeferredStartupAction' -and $startupAsyncSource -notmatch 'GetNewClosure') 'Deferred startup runs in the main script scope without closure-scoped function lookup'
    Assert-Test ($fontAsyncSource -match 'finally' -and $fontAsyncSource -match 'FontDownloadTimeoutTimer' -and $fontAsyncSource -match 'FontDownloadClient' -and $fontAsyncSource -match 'FontDownloadContext = \$null') 'Async font completion always releases timer, client and callback context'
    Assert-Test ($source -match 'StartupMetrics' -and $source -match 'NativeReadyMs' -and $source -match 'FirstRenderMs' -and $source -match 'InitialReadyMs' -and $source -match 'Startup timing ms:') 'Startup phase timings are recorded for performance diagnosis'
    Assert-Test ($source -match 'DispatcherFrame' -and $source -match 'Dispatcher]::PushFrame' -and $source -notmatch 'Application]::DoEvents') 'Workflow yields through the WPF dispatcher without nested WinForms DoEvents'
    Assert-Test ($source -match 'CacheMode = New-Object System.Windows.Media.BitmapCache' -and $source -match 'RenderingBias]::Performance') 'Busy overlay blur is cached and configured for rendering performance'
    Assert-Test ($source -match 'Cursor.*Hand' -and $source -match 'IsHitTestVisibleInChrome' -and $source -match 'CloseWindowChromeButton') 'Titlebar controls have hand cursors and explicit WindowChrome hit testing'
    Assert-Test ($source -match 'x:Name="MaxButton"' -and $source -match 'x:Name="MaximizeIcon"' -and $source -match 'x:Name="RestoreIcon"' -and $source -match 'MaxButton.Add_Click' -and $source -match 'WindowState.*Maximized') 'Titlebar provides a functional maximize/restore control with state-aware vector icons'
    Assert-Test ($chromeIconSource -match 'x:Name="LanguageIcon"' -and $chromeIconSource -match 'ThemeSunIcon' -and $chromeIconSource -match 'ThemeMoonIcon' -and $chromeIconSource -notmatch 'Segoe MDL2 Assets|&#xE774;|&#xE708;') 'Theme and language controls use font-independent vector artwork'
    Assert-Test ($source -match 'Show-LanguageSelector \$PSScriptRoot \$Window' -and $localizationSource -match 'AllowsTransparency = \$true' -and $localizationSource -match 'BlurEffect' -and $localizationSource -match 'WindowStyle = \[Windows.WindowStyle\]::None') 'Language selection uses a borderless overlay with a blurred app backdrop'
    Assert-Test ($localizationSource -match '<Style x:Key="Card" TargetType="RadioButton"><Setter Property="Cursor" Value="Hand"' -and $localizationSource -match '<Style x:Key="Primary" TargetType="Button"><Setter Property="Cursor" Value="Hand"' -and $localizationSource -match '<Style x:Key="Icon" TargetType="Button"><Setter Property="Cursor" Value="Hand"') 'Language choices and continue/close actions use the click cursor'
    Assert-Test ($source -match 'ToolTip="\{\{ui\.79\}\}"' -and $source -match 'MaxButton\.ToolTip = Get-LocalizedText' -and $source -match "'ui\.79'" -and $source -match "'ui\.80'" -and $faLocale.'ui.79' -eq 'بزرگ‌نمایی پنجره' -and $faLocale.'ui.80' -eq 'بازگردانی اندازهٔ پنجره' -and $enLocale.'ui.79' -eq 'Maximize window' -and $enLocale.'ui.80' -eq 'Restore window') 'Maximize and restore tooltips are localized'
    Assert-Test ($source -match 'HeroOverlayBrush' -and $source -match 'CornerRadius=\"19\"' -and $source -match 'HeroLogoBackgroundBrush') 'Hero banner uses rounded overlay and theme-aware surfaces'
    Assert-Test ($source -match 'BusyPanelBackgroundBrush' -and $source -match 'BusyPanelBorderBrush' -and $source -match 'BusyPrimaryTextBrush') 'Busy overlay follows the active light/dark palette'
    Assert-Test ($source -match 'LogSelectedBrush' -and $source -match 'NavActiveBrush' -and $source -match 'SecondaryButtonBackgroundBrush') 'Interactive surfaces use semantic theme resources'
    Assert-Test ($source -match 'FlowDirection="\{\{flow\}\}" xml:lang="\{\{lang\}\}"' -and $source -match 'function Test-ContainsRtlScript') 'Main WPF root takes direction and language from the selected UI language while each text control selects its own script direction'
    Assert-Test ($source -match 'x:Name="NavAbout"' -and $source -match 'x:Name="AboutPage"' -and $source -match "Set-Page 'about'") 'About page is reachable through the application navigation'
    Assert-Test ($source -match 'https://matinshahabadi.ir/' -and $source -match 'https://github.com/power0matin') 'About page contains the developer website and GitHub profile links'
    Assert-Test ($source -match 'Text="\{\{ui\.66\}\}"' -and $faLocale.'ui.66' -eq 'چرا ساخته شد؟' -and $enLocale.'ui.66' -eq 'Why was it built?' -and (($enLocale.PSObject.Properties.Value -join ' ') -match 'DDC/CI') -and (($enLocale.PSObject.Properties.Value -join ' ') -match 'VCP 0x60')) 'About page explains purpose and hardware compatibility (localized)'
    Assert-Test ($source -match 'TextAlignment = \[System\.Windows\.TextAlignment\]::Left' -and $source -match 'HorizontalAlignment = \[System\.Windows\.HorizontalAlignment\]::Stretch') 'Persian RTL text uses the flow start edge and renders right-aligned across the available width'
    Assert-Test ($source -match 'ButtonBase' -and $source -match 'Controls\.ComboBox' -and $source -match 'Controls\.ComboBoxItem' -and $source -match 'Controls\.ListBoxItem' -and $source -match 'Controls\.TreeViewItem' -and $source -match 'Controls\.TabItem' -and $source -match 'Controls\.MenuItem' -and $source -match 'Cursors\]::Hand') 'All standard clickable controls receive a hand cursor'
    Assert-Test ($source -match '\$trayMenu\.Cursor = \[System\.Windows\.Forms\.Cursors\]::Hand' -and $source -notmatch '\$trayItem\.Cursor') 'WinForms tray menu uses the supported parent ToolStrip cursor'
    Assert-Test ($source -match 'x:Key="FieldComboItem" TargetType="ComboBoxItem"' -and $source -match 'Cursor" Value="Hand"') 'ComboBox popup items use the hand cursor'
    Assert-Test ($source -match 'DockPanel.Dock="Top" FlowDirection="\{\{flow\}\}"' -and $source -match 'Text="\{\{ui\.56\}\}"[^>]*TextAlignment="Left"' -and $faLocale.'ui.56' -eq 'رویدادهای اخیر') 'Activity page heading is full-width and follows the UI language direction'
    Assert-Test ($source -match 'FriendlyName -like ''\*ASUS\*' -or $source -match 'AttachedToDesktop.*Select-Object -First 1') 'Display discovery supports generic Windows displays'
    Assert-Test ($source -match 'if \(-not \$asus\) \{ throw ''نمایشگر دارای ورودی قابل‌تغییر انتخاب نشده است') 'Auto Configure no longer requires a specific monitor manufacturer'
    Assert-Test ($source -match 'Text="\{\{ui\.22\}\}"' -and $source -match 'Text="\{\{ui\.24\}\}"' -and $faLocale.'ui.22' -eq 'نمایشگر ورودی' -and $faLocale.'ui.24' -eq 'نمایشگر دوم Windows' -and $enLocale.'ui.22' -eq 'Input display' -and $source -notmatch 'Text="ASUS VG248QG"') 'Default dashboard labels are hardware-neutral'
    Assert-Test ($source -notmatch 'TextAlignment\]::Right' -and $source -notmatch 'TextAlignment="Right"' -and $source -notmatch 'Property="TextAlignment" Value="Right"' -and $source -notmatch 'HorizontalContentAlignment\]::Right' -and $source -notmatch 'Property="HorizontalContentAlignment" Value="Right"' -and $source -notmatch 'HorizontalAlignment="Right"') 'RTL alignment is flow-relative: no explicit Right alignment remains that would push Persian text to the visual left'
    Assert-Test ($source -match 'Apply-UiBidiToLogicalTree \$Window' -and $source -match 'node.FontFamily = \$Root.FontFamily') 'Every framework control inherits the selected application font'
    Assert-Test ($source -match '<Style TargetType="ToolTip">' -and $source -match 'DynamicResource AppFontFamily' -and $source -match 'PlacementTarget.FlowDirection') 'Tooltips inherit the app font and direction of their owning controls'
    Assert-Test ($source -match '<Style x:Key="FieldComboItem" TargetType="ComboBoxItem">' -and $source -match '(?s)FieldComboItem.*?DynamicResource AppFontFamily') 'ComboBox popup items use the same verified app font'
    Assert-Test ($source.Contains('$Window.Resources[''AppFontFamily''] = $Window.FontFamily') -and $source -match 'DynamicResource AppFontFamily') 'The verified selected typeface is published as the application-wide popup font resource'
    Assert-Test ($source -match 'InputByteModeCombo" FlowDirection="\{\{flow\}\}"' -and $source -match 'ConvertTo-BidiSafeText \(ConvertTo-LocalizedRuntimeText ''حالت کامل \(UseOnlyOneByte=0\)''\)') 'ComboBox items with embedded English follow the UI direction and isolate the English tokens'
    Assert-Test ($source -match 'Set-UiTextBoxDirection' -and $source -match 'System.Windows.Controls.TextBox') 'TextBox inputs and diagnostics receive the same app font and script-aware direction'
    Assert-Test ($source -match '\$Text = \$Text.Replace\(\[string\]\[char\]0x2066' -and $source -match '\[string\]\[char\]0x2069') 'Bidi formatting is idempotent and avoids nesting duplicate isolates'
    Assert-Test ($source -match '\$Control.FontFamily = \$Window.FontFamily' -and $source -match 'function Set-UiDiagnosticText') 'Technical diagnostic text also uses the primary application font'
    Assert-Test ($source -match '<Style x:Key="NavButton"' -and $source -match '<Style x:Key="PrimaryButton"' -and $source -match '<Style x:Key="LogListItem"' -and $source -match 'DynamicResource AppFontFamily') 'Navigation, action buttons and activity list use the same application font'
    Assert-Test ($source -match '\$trayMenu.Font = \$script:TrayFont' -and $source -match 'PrivateFontCollection' -and $source -match 'Dastkhat-Regular.ttf') 'System tray menu uses the same Dastkhat font file as the WPF application'
    Assert-Test ($source -match '\$script:DastkhatFontReady -and \(Test-DastkhatFontFile' -and $source -match '\$script:UiFontFamilyReference = ''Segoe UI''' -and $source -match 'entire application switched to the same fallback font') 'Tray font failure switches every app surface to one consistent fallback family'
    Assert-Test ($source -match '\$Window.Resources\[''AppFontFamily''\] = \$Window.FontFamily' -and $source -match 'DynamicResource AppFontFamily') 'The verified application font is shared with popup presentation sources'
    Assert-Test ($source -match 'Initialize-DastkhatFont' -and $source -match 'Get-GitBlobSha1' -and $source -match 'Dastkhat v1.220' -and $source -match 'DownloadFileAsync' -and $source -match 'Add_ContentRendered') 'Application font is cache-first and downloaded asynchronously after first render'
    Assert-Test ($source -notmatch 'Consolas|Tahoma|FontFamily="Segoe UI"') 'No monospaced or alternate explicit font overrides remain in the application UI'
    Assert-Test ($source -match '\$Window.FontFamily = \[System.Windows.Media.FontFamily\]::new\(\$script:UiFontFamilyReference\)' -and $source -match '(?s)node -is \[System.Windows.Controls.Control\].*node.FontFamily = \$Root.FontFamily') 'Main window applies the selected Dastkhat family to every WPF control'
    Assert-Test ($source -match 'ConvertTo-BidiSafeText \(Get-LocalizedText ''tray\.open''\)' -and $source -notmatch 'ShowBalloonTip') 'Tray labels use bidi isolation and no OS-font balloon notification is shown'
    Assert-Test ($source -match 'earlyDialog.FontFamily = \[System.Windows.Media.FontFamily\]::new\(\$script:UiFontFamilyReference\)' -and $source -match '\$dialog.FontFamily = \$Window.FontFamily') 'Early and regular application dialogs use the primary application font'

    Assert-Test ($source -match 'Set-UiTextBlockText \$messageText \$Message' -and $source -match 'Set-UiTextBlockText \$titleBlock \$Title') 'Custom dialogs format mixed Persian/English content correctly'
    Assert-Test ($source -match 'function Apply-UiBidiToLogicalTree' -and $source -match 'LogicalTreeHelper\]::GetChildren' -and $source -match 'VisualTreeHelper\]::GetChildrenCount' -and $source -match 'Apply-UiBidiToLogicalTree \$Window') 'Bidi direction and mixed-script isolation cover WPF logical and generated visual trees'
    Assert-Test ($source -match 'PrivateFontCollection' -and $source -match 'TrayFontCollection' -and $source -match 'ConvertTo-BidiSafeText \(Get-LocalizedText ''tray\.open''\)') 'System tray menu uses Dastkhat and isolates mixed Persian/Latin labels'
    Assert-Test ($source -match 'function Set-UiDiagnosticText' -and $source -match 'Set-UiTextBoxDirection' -and $source -match '\$Control.FontFamily = \$Window.FontFamily') 'Diagnostic text keeps Dastkhat and switches only RTL/LTR direction'
    Assert-Test ($source -match 'Add_MouseLeftButtonDown\(\{ if \(\$_.ChangedButton -eq \[System.Windows.Input.MouseButton\]::Left\) \{ try \{ \$earlyDialog.DragMove\(\) \} catch \{ \} \} \}\.GetNewClosure\(\)\)') 'Early error dialog drag handler has balanced scriptblock syntax'
    $launcherScript = Join-Path $Root 'Start-PCDisplaySwitch.ps1'
    Assert-Test (Test-Path -LiteralPath $launcherScript -PathType Leaf) 'Diagnostic startup launcher is packaged'
    if (Test-Path -LiteralPath $launcherScript -PathType Leaf) {
        $launcherTokens = $null; $launcherErrors = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile($launcherScript, [ref]$launcherTokens, [ref]$launcherErrors)
        Assert-Test ($launcherErrors.Count -eq 0) 'Diagnostic startup launcher parser' (($launcherErrors | ForEach-Object Message) -join '; ')
        $testScriptPath = Join-Path $Root 'Test-PCDisplaySwitch.ps1'
        $testTokens = $null; $testErrors = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile($testScriptPath, [ref]$testTokens, [ref]$testErrors)
        Assert-Test ($testErrors.Count -eq 0) 'QA test harness PowerShell parser' (($testErrors | ForEach-Object Message) -join '; ')
    }

    $xamlMatch = [regex]::Match($source, "(?s)\`$XamlText\s*=\s*@'\r?\n(.*?)\r?\n'@")
    Assert-Test $xamlMatch.Success 'Embedded XAML template block found'
    if ($xamlMatch.Success) {
        try {
            # Expand the template exactly like Get-MainXaml does, once per shipped locale, and validate each result.
            function Expand-TestXaml([string]$Template, [string]$Locale) {
                $strings = Get-Content -LiteralPath (Join-Path $root "locales\$Locale.json") -Raw -Encoding UTF8 | ConvertFrom-Json
                $text = $Template.Replace('{{lang}}', $Locale).Replace('{{flow}}', $(if ($Locale -eq 'fa-IR') { 'RightToLeft' } else { 'LeftToRight' }))
                $text = [regex]::Replace($text, '\{\{(ui\.\d+)\}\}', { param($m) [Security.SecurityElement]::Escape([string]$strings.($m.Groups[1].Value)) })
                Assert-Test ($text -notmatch '\{\{[^}]+\}\}') "XAML has no unresolved placeholders ($Locale)"
                return [xml]$text
            }
            [xml]$xmlFa = Expand-TestXaml $xamlMatch.Groups[1].Value 'fa-IR'
            Assert-Test ($xmlFa.DocumentElement.GetAttribute('FlowDirection') -eq 'RightToLeft' -and $xmlFa.DocumentElement.GetAttribute('lang', 'http://www.w3.org/XML/1998/namespace') -eq 'fa-IR') 'XAML root is RTL/fa-IR for the Persian locale'
            [xml]$xml = Expand-TestXaml $xamlMatch.Groups[1].Value 'en-US'
            Assert-Test ($xml.DocumentElement.GetAttribute('FlowDirection') -eq 'LeftToRight' -and $xml.DocumentElement.GetAttribute('lang', 'http://www.w3.org/XML/1998/namespace') -eq 'en-US') 'XAML root is LTR/en-US for the English locale'
            $ns = [System.Xml.XmlNamespaceManager]::new($xml.NameTable)
            $ns.AddNamespace('x', 'http://schemas.microsoft.com/winfx/2006/xaml')
            $nodes = @($xml.SelectNodes('//*[@x:Name]', $ns))
            $controlNames = @($nodes | ForEach-Object { $_.GetAttribute('Name', 'http://schemas.microsoft.com/winfx/2006/xaml') })
            $required = @('ThemeButton','ThemeSunIcon','ThemeMoonIcon','MaxButton','MaximizeIcon','RestoreIcon','LanguageIcon','ChkStrictSecondScreenOnly','BtnPcMode','BtnPs5Mode','AsusCombo','SecondaryCombo','BtnReadDdc','DpCombo','HdmiCombo','DpCustomCodeText','HdmiCustomCodeText','InputByteModeCombo','BtnSaveLayout','LogList','WorkspaceHeroImage','PcModeImage','Ps5ModeImage','BtnAutoStart','AutoStartState','VersionTextHeader','VersionTextFooter')
            $missing = @($required | Where-Object { $controlNames -notcontains $_ })
            Assert-Test ($missing.Count -eq 0) 'Required WPF controls exist' ($missing -join ', ')
            Assert-Test ($controlNames.Count -ge 45) 'WPF control count is plausible' ('Found ' + $controlNames.Count)
            $duplicates = @($controlNames | Group-Object | Where-Object Count -gt 1)
            Assert-Test ($duplicates.Count -eq 0) 'WPF x:Name values are unique' (($duplicates | ForEach-Object Name) -join ', ')

            $script:Area = 'windows_runtime'
            if (-not $IsWindowsHost) {
                Skip-Test 'WPF XAML runtime load' 'Requires Windows (WPF is unavailable on this platform).' 'platform'
            } else {
                try {
                    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml -ErrorAction Stop
                    $reader = [System.Xml.XmlNodeReader]::new($xml)
                    $wpfWindow = [Windows.Markup.XamlReader]::Load($reader)
                    Assert-Test ($null -ne $wpfWindow -and $wpfWindow -is [System.Windows.Window]) 'WPF XAML runtime load'
                    if ($wpfWindow) { $wpfWindow.Close() }
                    $reader.Close()
                } catch {
                    Assert-Test $false 'WPF XAML runtime load' $_.Exception.Message
                }
            }
            $script:Area = 'static'
        } catch {
            Assert-Test $false 'XAML XML validation' $_.Exception.Message
        }
    }

    $nativeMatch = [regex]::Match($source, "(?s)\`$NativeSource\s*=\s*@'\r?\n(.*?)\r?\n'@")
    Assert-Test $nativeMatch.Success 'Embedded native C# block found'
    if ($nativeMatch.Success) {
        try {
            Add-Type -TypeDefinition $nativeMatch.Groups[1].Value -Language CSharp -ErrorAction Stop
            Assert-Test $true 'Embedded C# compiles'
        } catch {
            Assert-Test $false 'Embedded C# compiles' $_.Exception.Message
        }
    }


    Assert-Test ($source -match 'function ConvertTo-BidiSafeText' -and $source -match '\[char\]0x2066' -and $source -match '\[char\]0x2069') 'Mixed-script text uses Unicode LRI/PDI isolates'
    Assert-Test ($source -match 'function Set-UiTextBlockText' -and $source -match 'FlowDirection\]::RightToLeft' -and $source -match 'FlowDirection\]::LeftToRight') 'UI text direction is selected from the text script'
    Assert-Test ($source -match 'TextAlignment -ne \[System\.Windows\.TextAlignment\]::Center' -and $source -match 'GetLanguage\(''fa-IR''\)' -and $source -match 'GetLanguage\(''en-US''\)') 'Script-aware alignment preserves centered controls and applies explicit language metadata'
    Assert-Test ($source -match 'VisualTreeHelper\]::GetChildrenCount' -and $source -match 'Post-render bidi normalization warning') 'Generated WPF template visuals receive a post-render RTL/LTR pass'
    Assert-Test ($source -match '<Grid Margin="0,0,0,18" FlowDirection="\{\{flow\}\}">' -and $source -match 'INPUT DISPLAY' -and $source -match 'CONSOLE') 'Dashboard mode cards use generic PC/console labels and follow the UI language order'
    Assert-Test ($source -match 'x:Key="SuccessButton"' -and $source -match 'x:Name="BtnPs5Mode" Style="\{StaticResource SuccessButton\}"' -and $source -notmatch 'BtnPs5Mode[^\r\n]*SuccessBrush') 'Console action uses a dedicated accessible success-button palette'
    Assert-Test ($source -match 'x:Key="BusySecondaryTextBrush"' -and $source -match 'BusySubtitle[^\r\n]*DynamicResource BusySecondaryTextBrush') 'Busy overlay subtitle follows the active theme palette'
    Assert-Test ($source -match '\$script:FontStatus.Foreground = \$Window.Resources\[\x27SuccessBrush\x27\]') 'Font success status uses the active theme semantic color'
    Assert-Test ($source -match 'Apply-UiBidiToLogicalTree \$Window' -and $source -notmatch 'FontFamily="Segoe UI"') 'Static XAML text inherits the app font and receives bidi normalization'
    Assert-Test ($source -match 'earlyDialog.FontFamily = \[System.Windows.Media.FontFamily\]::new\(\$script:UiFontFamilyReference\)' -and $source -match '\$dialog.FontFamily = \$Window.FontFamily') 'Early and regular dialogs use the same primary application font'
    Assert-Test ($source -match 'Set-UiTextBlockText \$messageText \$Message' -and $source -match 'Set-UiTextBlockText \$titleBlock \$Title') 'Custom dialogs format mixed Persian/English content correctly'
    Assert-Test ($source -match '\$script:LogList.Items.Insert\(0, \(ConvertTo-BidiSafeText \$line\)\)' -and $source -match 'FlowDirection="\{\{flow\}\}" ItemContainerStyle="\{StaticResource LogListItem\}"') 'Activity logs follow the UI language direction and isolate technical tokens'
    Assert-Test ($source -match 'Add_MouseLeftButtonDown\(\{ if \(\$_.ChangedButton -eq \[System.Windows.Input.MouseButton\]::Left\) \{ try \{ \$earlyDialog.DragMove\(\) \} catch \{ \} \} \}\.GetNewClosure\(\)\)') 'Early error dialog drag handler has balanced scriptblock syntax'

    $functionNames = @([regex]::Matches($source, '(?im)^function\s+([\w-]+)') | ForEach-Object { $_.Groups[1].Value.ToLowerInvariant() })
    $duplicateFunctions = @($functionNames | Group-Object | Where-Object Count -gt 1)
    Assert-Test ($duplicateFunctions.Count -eq 0) 'No duplicate function declarations' (($duplicateFunctions | ForEach-Object Name) -join ', ')
    Assert-Test ($source -match 'ReadToEndAsync\(\)' -and ([regex]::Matches($source, 'ReadToEndAsync\(\)')).Count -ge 2) 'External process pipes are drained concurrently'
    Assert-Test ($source -match 'RegisterApplicationHotKey' -and $source -match 'UnregisterApplicationHotKey') 'Global hotkeys include cleanup'
    Assert-Test ($source -match 'SwitchInProgress' -and $source -match 'Ignored profile request while another workflow is active') 'Profile switching is guarded against overlap'
    Assert-Test ($source -match 'adapterAttached = \(adapter.StateFlags & DISPLAY_DEVICE_ATTACHED_TO_DESKTOP\)' -and $source -match 'FindMonitorHandle\(adapter.DeviceName.Trim\(\)\)' -and $source -match 'AttachedToDesktop = attachedToDesktop' -and $source -notmatch 'AttachedToDesktop = \(monitor.StateFlags') 'Monitor desktop attachment uses the top-level GDI adapter flag plus a live HMONITOR surface; physical child record is used for identity'
    Assert-Test ($source -match 'Wait-DisplayAttached' -and $source -match 'physical Monitor ID' -and $source -match 'Wait-PrimaryDisplay') 'Physical monitor identity and primary-state verification are used'
    Assert-Test ($source -match 'A missing monitor record is UNKNOWN' -and $source -match 'if \(\$display -and \(\[bool\]\$display.AttachedToDesktop -eq \$ExpectedAttached\)\)') 'Detached-display verification rejects missing/unknown monitor records'
    Assert-Test ($nativeMatch.Groups[1].Value -match 'EnumWindows' -and $nativeMatch.Groups[1].Value -match 'GetWindowPlacement' -and $nativeMatch.Groups[1].Value -match 'SetWindowPlacement') 'Native top-level window enumeration and placement APIs are embedded'
    Assert-Test ($nativeMatch.Groups[1].Value -match 'PlacementRectToScreen' -and $nativeMatch.Groups[1].Value -match 'ScreenRectToPlacement' -and $nativeMatch.Groups[1].Value -match 'rcWork' -and $nativeMatch.Groups[1].Value -match 'rcMonitor') 'Window placement correctly converts between screen and workspace coordinates'
    Assert-Test ($nativeMatch.Groups[1].Value -match 'MonitorFromWindow' -and $nativeMatch.Groups[1].Value -match 'GetWindowScreenRect' -and $nativeMatch.Groups[1].Value -notmatch 'MonitorFromRect') 'Window monitor is resolved using MonitorFromWindow, including minimized windows'
    Assert-Test ($nativeMatch.Groups[1].Value -match 'ApplyPlacementPreservingShowState' -and $nativeMatch.Groups[1].Value -match 'SW_SHOWMAXIMIZED' -and $nativeMatch.Groups[1].Value -match 'SW_SHOWMINNOACTIVE') 'Maximized and minimized windows preserve their show state when moved'
    Assert-Test ($nativeMatch.Groups[1].Value -match 'WS_EX_TOOLWINDOW' -and $nativeMatch.Groups[1].Value -match 'GetWindowLongPtr64' -and $nativeMatch.Groups[1].Value -match 'IsToolWindow') 'Tool-window screen coordinates are handled without workspace offsets'
    Assert-Test ($nativeMatch.Groups[1].Value -match 'ApplicationFrameHost' -and $nativeMatch.Groups[1].Value -match 'SystemSettings') 'Settings and UWP frames are detected even when the window title is temporarily empty'
    Assert-Test ($nativeMatch.Groups[1].Value -match 'ApplySettingsWindowPosition' -and $nativeMatch.Groups[1].Value -match 'SetWindowPos' -and $nativeMatch.Groups[1].Value -match 'SWP_NOACTIVATE' -and $nativeMatch.Groups[1].Value -match 'SWP_NOZORDER') 'Normal Windows Settings frames use direct screen-coordinate positioning without activation or z-order changes'
    Assert-Test ($nativeMatch.Groups[1].Value -match 'movedMonitor' -and $nativeMatch.Groups[1].Value -match 'targetDeviceName' -and $nativeMatch.Groups[1].Value -match 'Thread.Sleep\(60\)') 'Settings SetWindowPos is read back against the physical target monitor before reporting success'
    Assert-Test ($nativeMatch.Groups[1].Value -match 'expectedProcessName' -and $nativeMatch.Groups[1].Value -match 'expectedTitle' -and $nativeMatch.Groups[1].Value -match 'WindowMatchesIdentity') 'Window restore rejects stale HWND/PID identity mismatches'
    Assert-Test ($nativeMatch.Groups[1].Value -match 'ApplicationFrameWindow' -and $nativeMatch.Groups[1].Value -match 'SystemSettings' -and $nativeMatch.Groups[1].Value -match 'SettingsWindowsOnTarget') 'Windows Settings/UWP frames receive explicit target-display handling'
    Assert-Test ($source -match 'pc-window-layout\.json' -and $source -match 'Save-PCWindowLayout' -and $source -match 'Restore-PCWindowLayout' -and $source -match 'ScreenPixels') 'Per-window PC layout snapshot stores screen-space coordinates and is restored using the original monitor'
    Assert-Test ($source -match 'MoveVisibleWindowsToDisplay' -and $source -match 'Start-PS5WindowPlacementWatcher' -and $source -match 'FromMilliseconds\(1500\)') 'PS5 mode moves existing and newly opened windows to Essential S3'
    Assert-Test ($source -match 'LastSettingsMoveFallbackAt' -and $source -match 'MultiMonitorTool exit=' -and $source -match 'TotalSeconds -ge 8') 'Settings relocation has a rate-limited MultiMonitorTool fallback and native read-back'
    $moveBlock = [regex]::Match($source, '(?s)function Move-AllWindowsToPrimary\(.*?\n}').Value
    Assert-Test ($moveBlock.IndexOf('MoveVisibleWindowsToDisplay') -ge 0 -and $moveBlock.IndexOf('MoveVisibleWindowsToDisplay') -lt $moveBlock.IndexOf("'/MoveWindow'")) 'Native workspace-aware window movement is primary and MultiMonitorTool is fallback only'
    Assert-Test ($source -match "SchemaVersion = 2" -and $source -match "CoordinateSpace = 'ScreenPixels'" -and $source -match 'ScreenRectToPlacement') 'Window snapshot uses explicit screen-pixel coordinates and current work-area conversion'
    Assert-Test ($source -match 'RestoreUserWindowPlacement' -and $source -match 'WindowTitle' -and $source -match 'ProcessId') 'Window restoration validates HWND identity before reusing saved placement'
    Assert-Test ($source -match 'Stop-PS5WindowPlacementWatcher' -and $source -match 'WindowPlacementTimer') 'PS5 window watcher has deterministic lifecycle cleanup'
    Assert-Test ($source -match 'function Invoke-PhysicalDisplayEnableRecovery' -and $source -match '/EnableAtPosition') 'Display reattachment has enable and EnableAtPosition recovery paths'
    Assert-Test ($source -match 'Windows may reuse.*DISPLAY1' -and $source -match 'Keep نمایشگر ورودی''s last PC GDI name') 'Device mapping survives Windows GDI renumbering'
    Assert-Test ($source -match 'File\]::Replace\(\$temporaryPath, \$ConfigPath, \$backupPath\)' -and $source -match '\.bak' -and $source -notmatch 'File\]::Replace\([^\r\n]*,\s*\$null') 'Settings save uses a legal backup path'
    Assert-Test ($source -match 'NirSoftMmtZipSha256' -and $source -match 'NirSoftMmtExeSha256') 'MultiMonitorTool hashes are pinned'
    Assert-Test ($source -match 'Export-MonitorDiagnostics' -and $source -match '/scomma') 'Monitor state diagnostics are exported on persistent restore failures'
    Assert-Test ($source -match '/SetPrimary' -and $source -match 'Set-PrimaryDisplay') 'Primary monitor switching uses MultiMonitorTool /SetPrimary'
    Assert-Test ($source -match 'StrictSecondScreenOnly = \$false' -and $source -match 'StrictSecondScreenOnlyExplicit = \$false' -and $source -match 'StrictSecondScreenOnlyExplicit = \$true' -and $source -match 'ChkStrictSecondScreenOnly') 'Strict mode is Safe by default and requires explicit user opt-in'
    $recoveryScript = Join-Path $Root 'Recover-PC-Display.ps1'
    Assert-Test (Test-Path -LiteralPath $recoveryScript -PathType Leaf) 'PC display recovery script is packaged'
    if (Test-Path -LiteralPath $recoveryScript -PathType Leaf) {
        $recoverySource = [System.IO.File]::ReadAllText($recoveryScript, [System.Text.Encoding]::UTF8)
        $recTokens = $null; $recErrors = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile($recoveryScript, [ref]$recTokens, [ref]$recErrors)
        Assert-Test ($recErrors.Count -eq 0) 'PC display recovery script parser' (($recErrors | ForEach-Object Message) -join '; ')
        Assert-Test ($recoverySource -notmatch '(?i)/SetValue|/ChangeValue|/SwitchValue|VCP 0x60|SetVCPFeature') 'PC recovery does not write monitor input or DDC/CI'
        Assert-Test ($recoverySource -match '/enable' -and $recoverySource -match '/EnableAtPosition' -and $recoverySource -match '/SetPrimary') 'PC recovery has targeted output reattachment and primary restoration'
    }
    $ddcDiagnostic = Join-Path $Root 'Diagnose-PCDisplaySwitch-DDC.ps1'
    Assert-Test (Test-Path -LiteralPath $ddcDiagnostic -PathType Leaf) 'Read-only DDC diagnostic script is packaged'
    if (Test-Path -LiteralPath $ddcDiagnostic -PathType Leaf) {
        $ddcSource = [System.IO.File]::ReadAllText($ddcDiagnostic, [System.Text.Encoding]::UTF8)
        $ddcTokens = $null; $ddcErrors = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile($ddcDiagnostic, [ref]$ddcTokens, [ref]$ddcErrors)
        Assert-Test ($ddcErrors.Count -eq 0) 'DDC diagnostic script parser' (($ddcErrors | ForEach-Object Message) -join '; ')
        Assert-Test ($ddcSource -match 'UseOnlyOneByte' -and $ddcSource -match '/GetValue' -and $ddcSource -match '/scomma') 'DDC diagnostic captures both ControlMyMonitor byte modes and full exports'
        Assert-Test ($ddcSource -match 'VCP60_ROW_CANDIDATE' -and $ddcSource -match 'no-input-source-inference') 'DDC diagnostic preserves raw VCP identifiers and never infers HDMI/DP from a code label'
        Assert-Test ($ddcSource -notmatch '(?i)/SetValue|/ChangeValue|/SwitchValue|/disable|/enable|/LoadConfig') 'DDC diagnostic does not write monitor input or Windows topology'
        Assert-Test ($ddcSource -match 'WriteAllBytes\(\$cfgPath, \$cfgOriginalBytes\)' -and $ddcSource -match 'finally') 'DDC diagnostic restores the original ControlMyMonitor config bytes'
    }
    Assert-Test ($source -match 'function Disable-AsusForPs5' -and $source -match 'identifiers.Add\(\[string\]\$asus.DeviceId\)' -and $source -match '@\(''/disable'', \$target\)' ) 'Strict PS5 mode disables ASUS by stable physical Monitor ID before GDI fallback'
    Assert-Test ($source -match 'Wait-DisplayAttached .*\$false' -and $source -match 'Windows confirmed نمایشگر ورودی detached') 'Strict PS5 mode verifies ASUS is detached from the Windows desktop'
    Assert-Test ($source -match 'Ensure-ControlMyMonitorInputByteMode' -and $source -match 'UseOnlyOneByte=1' -and $source -match 'UseOnlyOneByte=0') 'ControlMyMonitor Input Select byte mode is configurable'
    Assert-Test ($source -match 'Get-NativeMonitorInputValue' -and $source -match 'GetVCPFeatureAndVCPFeatureReply' -and $source -match 'DXVA2-full-DWORD') 'VCP 0x60 verification prefers full-width native DXVA2 read-back'
    Assert-Test ($source -match 'Get-ControlMyMonitorInputValue' -and $source -match 'one-byte diagnostic only') 'ControlMyMonitor one-byte value is retained as diagnostic, not authoritative when it disagrees'
    Assert-Test ($source -match 'function Confirm-InputSwitch' -and $source -match 'DisplayPortVisualConfirmedCode' -and $source -match 'HdmiVisualConfirmedCode') 'Per-input visual confirmation is persisted by ASUS identity and selected VCP code'
    Assert-Test ($source -match 'Only if the expected image' -or $source -match 'فقط اگر تصویر مورد انتظار واقعاً روی نمایشگر انتخاب‌شده دیده می‌شود') 'Input mismatch requires explicit physical signal confirmation'
    Assert-Test ($source -match 'function Clear-InputVisualConfirmations' -and $source -match 'configured HDMI/DisplayPort VCP codes changed') 'Input visual calibration is invalidated when monitor mapping changes'
    $clearModeStart = $source.IndexOf('function Clear-InputVisualConfirmationForMode(')
    $clearModeEnd = $source.IndexOf('function Confirm-InputSwitch(', $clearModeStart)
    $clearModeSource = if ($clearModeStart -ge 0 -and $clearModeEnd -gt $clearModeStart) { $source.Substring($clearModeStart, $clearModeEnd - $clearModeStart) } else { '' }
    Assert-Test ($clearModeSource -match 'Clear-InputVisualConfirmations' -and $clearModeSource -match 'Save-Settings') 'A rejected physical input invalidates both input confirmations and saves the unknown state'
    $clearAllStart = $source.IndexOf('function Clear-InputVisualConfirmations(')
    $clearAllEnd = $source.IndexOf('function Test-InputVisualConfirmation(', $clearAllStart)
    $clearAllSource = if ($clearAllStart -ge 0 -and $clearAllEnd -gt $clearAllStart) { $source.Substring($clearAllStart, $clearAllEnd - $clearAllStart) } else { '' }
    Assert-Test ($clearAllSource -match 'InputValuesConfirmed = \$false' -and $clearAllSource -match 'InputMappingReviewed = \$false' -and $clearAllSource -match "LastMode = 'UNKNOWN'") 'Invalidating input calibration blocks further profile switches'
    Assert-Test ($source -match 'both physical inputs reviewed=' -and $source -match 'InputMappingReviewed = \[bool\]\(\$dpConfirmed -and \$hdmiConfirmed\)') 'Saving input codes alone does not mark the DP/HDMI mapping as physically reviewed'
    Assert-Test ($source -match 'function Get-InputSourceSelection' -and $source -match 'DpCustomCodeText' -and $source -match 'HdmiCustomCodeText' -and $source -match '0xNN') 'Manual hexadecimal input codes are available when DDC capabilities omit input choices'
    Assert-Test ($source -match 'InputMappingReviewed = \[bool\]\(\$dpConfirmed -and \$hdmiConfirmed\)' -and $source -match 'both physical inputs') 'Only two separate visible confirmations enable automatic profile switching'
    Assert-Test ($source -match "PSObject.Properties\['InputMappingReviewed'\]\)") 'A persisted unreviewed mapping remains unreviewed without being re-migrated on every launch'
    Assert-Test ($source -match 'until both physical inputs are individually confirmed' -or $source -match 'the other input still needs a separate physical signal test') 'Both DP and HDMI signals must be physically confirmed before switching'
    Assert-Test ($source -match 'InputSourceMode' -and $source -match 'ControlMyMonitor /GetValue exposes only one byte through a process exit code') 'Rollback snapshots do not trust truncated ControlMyMonitor values'
    Assert-Test ($source -match 'visually calibrated' -and $source -match 'non-standard DDC/CI read-back') 'Rollback accepts a saved visual calibration without misreporting read-back verification'
    Assert-Test ($source -match 'AsusWasAttached' -and $source -match 'SecondaryWasAttached') 'Switch snapshot stores original monitor attachment state'
    Assert-Test ($source -match 'rollback نمایشگر ورودی reattach' -and $source -match 'rollback strict Console topology') 'Rollback restores the snapshot monitor attachment state'
    Assert-Test ($source -match 'Applying the saved PC layout to restore its original display position and mode' -and $source -match 'trying targeted enable recovery') 'PC mode restores the saved PC layout and has a targeted enable fallback'

    $switchStart = $source.IndexOf('function Invoke-ScreenSwitchCore')
    $switchEnd = $source.IndexOf('function Invoke-ScreenSwitch(', $switchStart)
    $switchSource = if ($switchStart -ge 0 -and $switchEnd -gt $switchStart) { $source.Substring($switchStart, $switchEnd - $switchStart) } else { '' }
    Assert-Test ($switchSource -match 'StrictSecondScreenOnly' -and $switchSource -match 'Console MODE strict second-screen-only') 'PS5 profile supports strict and safe topology modes'
    Assert-Test ($switchSource -match 'Console MODE applied\. نمایشگر ورودی is detached from the Windows desktop' -and $switchSource -match 'نمایشگر ورودی is still attached because Windows did not confirm detach') 'Console success messages distinguish strict and safe modes'
    Assert-Test ($switchSource -match 'Disable-AsusForPs5' -and $switchSource -match 'Set-PrimaryDisplay') 'Strict PS5 mode sets Essential primary before detaching ASUS'
    Assert-Test ($switchSource -match 'Get-SwitchSnapshot' -and $switchSource -match 'Restore-SwitchSnapshot') 'Profile switching captures and restores the actual pre-switch state'
    Assert-Test ($switchSource -match 'Restore-SwitchSnapshot \$tool \$preSwitchSnapshot \$inputAttempted \$primaryAttempted ''PC MODE''') 'PC-mode failure path uses state-aware rollback'
    Assert-Test ($switchSource -match 'Restore-SwitchSnapshot \$tool \$preSwitchSnapshot \$inputAttempted \$primaryAttempted ''Console MODE''') 'PS5-mode failure path uses state-aware rollback'
    Assert-Test ($source -match 'ابتدا مقادیر HDMI و DisplayPort' -and $source -match 'Confirm-InputSwitch ''DP''' -and $source -match 'چیدمان PC ذخیره نشد') 'PC layout save requires configured input values and DP signal confirmation'
    $manualTestStart = $source.IndexOf('function Invoke-InputTest(')
    $manualTestEnd = $source.IndexOf('function Wait-PCDisplayPair(', $manualTestStart)
    $manualTestSource = if ($manualTestStart -ge 0 -and $manualTestEnd -gt $manualTestStart) { $source.Substring($manualTestStart, $manualTestEnd - $manualTestStart) } else { '' }
    Assert-Test ($manualTestSource -match '\$script:Settings.LastMode\s*=\s*''UNKNOWN''' -and $manualTestSource -match 'Save-Settings' -and $manualTestSource -match 'active profile set to UNKNOWN') 'Manual input testing invalidates the active profile state'
    Assert-Test ($source -match 'Wait-MonitorInputValue' -and $source -match 'DXVA2-full-DWORD' -and $source -match 'Confirm-InputSwitch') 'Input selection uses native full-width read-back and physical confirmation fallback'
    Assert-Test ($source -match 'identifiers.Add\(\$DeviceId\)' -and $source -match 'physical Monitor ID') 'ControlMyMonitor input selection prefers physical Monitor ID before transient GDI alias'
    Assert-Test ($source -match 'InputMappingReviewed' -and $source -match 'profile switching remains blocked') 'Profile switching is blocked until the ASUS input map is reviewed'
    Assert-Test ($source -match '-not \[bool\]\$script:Settings.InputMappingReviewed' -and $source -match '-not \$script:Settings.InputMappingReviewed -or -not \$script:Settings.PclayoutSaved') 'Unreviewed input mappings reopen Setup and show recovery guidance'

    Assert-Test ($source -match 'Test-SafeZipArchive' -and $source -match 'MaximumExpandedBytes' -and $source -match 'entry escapes the extraction directory') 'Downloaded ZIP archives have traversal and expansion checks'
    Assert-Test ($source -match 'MaximumSize' -and $source -match 'downloaded file exceeds the permitted size') 'Downloaded archives have explicit upper size limits'
    Assert-Test ($source -match 'DastkhatVersion' -and $source -match 'Get-GitBlobSha1') 'Dastkhat font integrity is checked'
    Assert-Test ($source -match 'AutoStartWithWindows = \$false' -and $source -match 'Get-StartupShortcutPath' -and $source -match 'Set-AutoStartWithWindows') 'Optional per-user Windows startup is implemented'
    Assert-Test ($source -match 'StartMinimized' -and $source -match 'System Tray' -and $source -match 'Run-PCDisplaySwitch.vbs') 'Automatic startup launches minimized to the tray'
    Assert-Test ($source -match 'Update-AutoStartUi' -and $source -match 'BtnAutoStart') 'Automatic startup setting has an interactive UI control'
    Assert-Test ($source -match 'ActiveMark' -and $source -match 'NavOverview.Tag' -and $source -match 'NavSetup.Tag' -and $source -match 'NavActivity.Tag') 'Navigation highlights the active page'
    Assert-Test ($source -match 'FieldComboItem' -and $source -match 'PART_Popup' -and $source -match 'DynamicResource InputBackgroundBrush') 'ComboBox dropdown uses themed popup and items'
    Assert-Test ($source -match 'AppScrollBar' -and $source -match 'ScrollThumbHoverBrush' -and $source -match 'LogListItem') 'Custom themed scrollbars and list items are defined'
    Assert-Test ($source -match 'WindowChrome CaptionHeight="48"' -and $source -match 'UseAeroCaptionButtons="False"') 'Custom window chrome provides a full-height draggable title strip'
    Assert-Test ($source -match "Set-LocalImage 'PcModeImage' 'pc-mode.png'" -and $source -match "Set-LocalImage 'Ps5ModeImage' 'console-mode.png'") 'Mode cards use transparent PNG illustrations'

    # PS5 HDMI switching may itself remove the DP/EDID output. Accept only a known detached record;
    # an absent record is UNKNOWN and must never trigger a guessed input rollback.
    $switchStartForTopology = $source.IndexOf('function Invoke-ScreenSwitchCore')
    $switchEndForTopology = $source.IndexOf('function Invoke-ScreenSwitch(', $switchStartForTopology)
    $switchBodyForTopology = if ($switchStartForTopology -ge 0 -and $switchEndForTopology -gt $switchStartForTopology) { $source.Substring($switchStartForTopology, $switchEndForTopology - $switchStartForTopology) } else { '' }
    Assert-Test ($switchBodyForTopology -match 'asusDetachedByInputSwitch' -and $switchBodyForTopology -match 'NATURAL_DETACH' -and $switchBodyForTopology -match 'TOPOLOGY_UNKNOWN') 'PS5 mode accepts natural HDMI/EDID detach without rolling HDMI back'
    Assert-Test ($switchBodyForTopology -match 'نمایشگر ورودی physical monitor record disappeared' -and $switchBodyForTopology -match 'no rollback input is sent') 'Missing ASUS enumeration is treated as unknown, not as verified detach'
    Assert-Test ($switchBodyForTopology -match 'Strict detach was rejected after HDMI had been visually confirmed' -and $switchBodyForTopology -match 'SAFE_FALLBACK') 'Strict detach failure preserves confirmed HDMI and falls back without input rollback'
    Assert-Test ($source -match 'Ignored profile request while another workflow is active' -and $source -match '\$script:SwitchInProgress -or \$script:WorkflowActive') 'Profile switching is blocked during every other active workflow'

    # Once a source has been visually confirmed, later Windows topology failures must not
    # replay the previous physical input. This regression guard catches the PS5 flash-then-PC bug.
    $switchCoreStart = $source.IndexOf('function Invoke-ScreenSwitchCore')
    $ps5CommitStart = $source.IndexOf("if (`$Mode -eq 'PS5') {", $switchCoreStart)
    $pcCommitStart = $source.IndexOf("elseif (`$Mode -eq 'PC') {", $ps5CommitStart)
    $ps5CommitEnd = $pcCommitStart
    $ps5CommitBody = if ($ps5CommitStart -ge 0 -and $ps5CommitEnd -gt $ps5CommitStart) { $source.Substring($ps5CommitStart, $ps5CommitEnd - $ps5CommitStart) } else { '' }
    Assert-Test ($ps5CommitBody -match '\$inputConfirmed\s*=\s*\$true' -and $ps5CommitBody -match '\$inputAttempted\s*=\s*\$false') 'PS5 input commit point disables later DP rollback after physical confirmation'
    Assert-Test ($ps5CommitBody -match 'if \(\$inputConfirmed\)' -and $ps5CommitBody -match 'post-input recovery' -and $ps5CommitBody -match 'must not switch نمایشگر ورودی back to the previous input') 'PS5 post-input failures recover Windows state without reverting HDMI'
    $pcCommitEnd = $source.IndexOf('        throw "Unknown display profile: $Mode"', $pcCommitStart)
    $pcCommitBody = if ($pcCommitStart -ge 0 -and $pcCommitEnd -gt $pcCommitStart) { $source.Substring($pcCommitStart, $pcCommitEnd - $pcCommitStart) } else { '' }
    Assert-Test ($pcCommitBody -match '\$inputConfirmed\s*=\s*\$true' -and $pcCommitBody -match '\$inputAttempted\s*=\s*\$false') 'PC input commit point disables later HDMI rollback after physical confirmation'
    Assert-Test ($pcCommitBody -match 'if \(\$inputConfirmed\)' -and $pcCommitBody -match 'post-input recovery' -and $pcCommitBody -match 'must not switch نمایشگر ورودی back to the previous input') 'PC post-input failures recover Windows state without reverting DisplayPort'
    Assert-Test ($source -match '\$PcWindowLayoutPath' -and $source -notmatch '\$WindowLayoutPath') 'PC window-layout recovery uses the declared PcWindowLayoutPath variable'
    Assert-Test ($source -match 'Save-PCLayout -Force' -and $source -match 'ForceVisualConfirmation' -and $source -match 'layoutSaved') 'Auto Configure attempts PC layout save only after fresh physical DP confirmation'
    Assert-Test ($source -match 'Early-startup errors also use a PCDisplaySwitch-owned WPF dialog' -and $source -notmatch '\[System\.Windows\.MessageBox\]::Show') 'All application error dialogs use PCDisplaySwitch-owned WPF windows'

    # The modal progress overlay is intentionally limited to operations; navigation and window controls stay immediate.
    Assert-Test ($source -match 'BusyOverlay' -and $source -match 'BusySpinnerRotate' -and $source -match 'BlurEffect' -and $source -match 'BusyStepDescription') 'Centered progress overlay blurs the app and shows an animated stage description'
    Assert-Test ($source -match 'Set-UiTextBlockText \$script:BusyStepCounter \(\$\(if \(\$script:Settings.UiLanguage -eq ''fa-IR''\) \{ ''مرحله \{0\} از \{1\}'' \} else \{ ''Step \{0\} of \{1\}'' \}\) -f \$safeStep, \$total\)') 'Progress overlay formats the localized step counter (Persian and English) without expanding test variables'
    Assert-Test ($source -match 'function Invoke-UiTask' -and $source -match 'Start-WorkflowProgress' -and $source -match 'Complete-WorkflowProgress' -and $source -match '& \$Action') 'Long-running UI actions use a single guarded workflow overlay'
    $showMessageStart = $source.IndexOf('function Show-Message(')
    $showMessageEnd = $source.IndexOf('function Write-AppLog(', $showMessageStart)
    $showMessageBody = if ($showMessageStart -ge 0 -and $showMessageEnd -gt $showMessageStart) { $source.Substring($showMessageStart, $showMessageEnd - $showMessageStart) } else { '' }
    Assert-Test ($showMessageBody -match 'System.Windows.Window' -and $showMessageBody -match 'WindowStyle::None|WindowStyle\]::None' -and $showMessageBody -match 'ShowDialog') 'Runtime errors use an application-owned WPF dialog instead of native MessageBox'
    Assert-Test ($source -match 'TitleBarSurface.Add_PreviewMouseLeftButtonDown' -and $source -match '\$Window.DragMove\(' -and $source -match 'insideButton') 'Entire titlebar surface supports dragging while excluding window-control buttons'
    Assert-Test ($source -match 'WindowChrome CaptionHeight="48"' -and $source -match 'WindowChrome.IsHitTestVisibleInChrome="True"') 'WindowChrome defines the full 48px caption area and interactive titlebar controls'
    Assert-Test ($source -match 'function Invoke-AutoConfigure' -and $source -match 'ReadInputInfo' -and $source -match 'values -contains \[uint32\]0x0F' -and $source -match 'values -contains \[uint32\]0x11' -and $source -match 'نمایشگر دارای ورودی قابل‌تغییر انتخاب نشده است') 'Auto Configure uses selected hardware and only monitor-reported or calibrated input candidates'
    Assert-Test ($source -match 'Save-PCLayout -Force' -and $source -match 'ForceVisualConfirmation' -and $source -match 'layoutSaved') 'Auto Configure saves PC layout only after fresh physical DP confirmation'
    Assert-Test ($source -match 'Invoke-WorkflowYield' -and $source -match 'WaitForExit\(100\)' -and $source -match 'Update-UiNow') 'Workflow polling and external process waits keep the WPF progress animation responsive'
    Assert-Test ($source -match 'Early-startup errors also use a PCDisplaySwitch-owned WPF dialog' -and $source -notmatch '\[System\.Windows\.MessageBox\]::Show') 'No plain native MessageBox is used for application errors'

    Assert-Test (Test-Path -LiteralPath (Join-Path $Root 'Start-PCDisplaySwitch.ps1') -PathType Leaf) 'Startup bootstrap provides parser preflight and visible diagnostics'
    $cmd = if (Test-Path -LiteralPath (Join-Path $Root 'Run-PCDisplaySwitch.cmd')) { Get-Content -LiteralPath (Join-Path $Root 'Run-PCDisplaySwitch.cmd') -Raw } else { '' }
    Assert-Test ($cmd -match 'Start-PCDisplaySwitch.ps1') 'CMD launcher uses the diagnostic startup bootstrap'
    $startupSource = Get-Content -LiteralPath (Join-Path $Root 'Start-PCDisplaySwitch.ps1') -Raw -Encoding UTF8
    Assert-Test ($startupSource -match 'Dastkhat-Regular.ttf' -and $startupSource -match 'c4644b22392aaec8954f2a2be8879fd1da64521f' -and $startupSource -match '\$dialog.FontFamily = \[System.Windows.Media.FontFamily\]::new\(\$startupFontReference\)') 'Startup error dialog validates and reuses the app-local Dastkhat font'
    Assert-Test ($startupSource -match 'https://raw.githubusercontent.com/dastyar-io/dastkhat-font/v1.220' -and $startupSource -match 'TimeoutSec 15' -and $startupSource -match '216952') 'Startup error dialog can acquire and verify Dastkhat before presenting a parser error'
    Assert-Test ($startupSource -match 'Set-StartupBidiText' -and $startupSource -match 'GetLanguage\(''fa-IR''\)' -and $startupSource -match 'GetLanguage\(''en-US''\)') 'Startup error dialog uses the same mixed-script RTL/LTR rules'
    $startupBidiPatternMatch = [regex]::Match($startupSource, "(?s)function Convert-StartupBidiSafeText.*?\`$pattern\s*=\s*'([^']+)'")
    Assert-Test ($startupBidiPatternMatch.Success -and $startupBidiPatternMatch.Groups[1].Value -eq $mainBidiPattern) 'Startup dialog and main app share the exact same bidi tokenization rules'
    Assert-Test ($startupSource -match '\$script:StartupDialogFont = \$dialog.FontFamily' -and $startupSource -match '\$control.FontFamily = \$dialog.FontFamily') 'Startup dialog title, body, buttons and diagnostics share the primary app font'
    Assert-Test ($startupSource -match 'PresentationFramework' -and $startupSource -match 'WindowStyle]::None' -and $startupSource -match 'PCDisplaySwitch اجرا نشد') 'Startup failures use the branded WPF error dialog when WPF is available'

    $vbsPath = Join-Path $Root 'Run-PCDisplaySwitch.vbs'
    $vbs = if (Test-Path -LiteralPath $vbsPath) { Get-Content -LiteralPath $vbsPath -Raw -Encoding Default } else { '' }
    Assert-Test ($vbs -match 'Start-PCDisplaySwitch.ps1' -and $vbs -match '--start-minimized' -and $vbs -match '-StartMinimized') 'VBS launcher forwards start-minimized through the diagnostic bootstrap'

    $assets = @('workspace-hero.jpg','pc-mode.png','console-mode.png','logo.png','logo.svg','pcdisplayswitch.ico')
    foreach ($asset in $assets) {
        $assetPath = Join-Path (Join-Path $Root 'assets') $asset
        $valid = (Test-Path -LiteralPath $assetPath -PathType Leaf)
        if ($valid) { $minimumBytes = if ($asset -like '*.svg') { 1000 } else { 5000 }; $valid = (Get-Item -LiteralPath $assetPath).Length -gt $minimumBytes }
        Assert-Test $valid ('Asset: ' + $asset)
    }

    $installerText = [System.IO.File]::ReadAllText((Join-Path $Root 'Install-PCDisplaySwitch.ps1'), [System.Text.Encoding]::UTF8)
    $uninstallerText = [System.IO.File]::ReadAllText((Join-Path $Root 'Uninstall-PCDisplaySwitch.ps1'), [System.Text.Encoding]::UTF8)
    Assert-Test ($source -match 'function Get-LauncherExePath' -and $source -match 'PCDISPLAYSWITCH_EXE' -and $source -match 'LegacyAppRoot') 'Launcher executable autostart and legacy settings migration are implemented'
    Assert-Test ($installerText -match '\[string\]\$ExePath' -and $installerText -match 'PCDisplaySwitch\.exe' -and $uninstallerText -match 'PCDisplaySwitch\.exe') 'Installer and uninstaller handle PCDisplaySwitch.exe'
    Assert-Test ($source -match 'TitleLogoImage' -and $source -match 'HeroLogoImage' -and $source -match "Set-LocalImage 'HeroLogoImage' 'logo(-symbol)?\.png'") 'Application logo is shown in the title bar and hero banner'
    Assert-Test (([regex]::Matches($source, 'ScreenShift')).Count -eq 1 -and $installerText -notmatch 'ScreenShift') 'Product name is PCDisplaySwitch throughout the application scripts'
    Assert-Test ((Get-Item -LiteralPath (Join-Path $Root 'assets\fonts\Dastkhat-Regular.ttf')).Length -eq 216952 -and (Get-Item -LiteralPath (Join-Path $Root 'assets\fonts\Dastkhat-Bold.ttf')).Length -eq 219380 -and $source -match 'fonts\\''') 'Dastkhat Regular and Bold are bundled and copied to the per-user cache before the font family is resolved'
    Assert-Test ($source -match 'TextFormattingMode="Ideal"' -and $source -match 'RenderOptions\.BitmapScalingMode="HighQuality"' -and $source -notmatch 'TextFormattingMode="Display"' -and $source -notmatch 'FontSize="(9|10)"') 'Text uses Ideal (unhinted) rendering, images use HighQuality scaling and no caption is smaller than 11 px'
    Assert-Test ($source -match 'TrySetAppUserModelId\(''HyperSentryLabs\.PCDisplaySwitch''\)') 'Process uses its own taskbar identity so the application icon is shown'
    Assert-Test ($source -match 'x:Key="LogListBox"' -and ([regex]::Matches($source, '<ScrollViewer VerticalScrollBarVisibility="Auto" FlowDirection="LeftToRight"')).Count -eq 3) 'Scrollbars sit on the visual right edge next to the sidebar'
    Assert-Test ($source -match 'function TryReadEdid|static bool TryReadEdid' -and $source -match 'ShortAdapterName' -and $source -match 'function Get-DisplayCardDetail' -and $source -match 'BestName') 'Monitor cards show EDID-based names, adapter number and active resolution'
    Assert-Test ($source -match 'CornerRadius\]::new\(17,17,0,0\)' -and $source -match 'Margin = \[System.Windows.Thickness\]::new\(28\)' -and $source -match 'CloseBorder') 'Information dialogs have rounded header corners, room for the shadow and rounded buttons'
    Assert-Test ($source -match 'x:Name="BtnAboutWebsite"[^>]*>\s*<Grid' -and $source -match 'github\.com/power0matin"' -and $source -match 'Tag="IconGlyph"') 'About buttons have icons, titles and addresses'
    Assert-Test ($source -match 'Text="  HDMI  →  INPUT DISPLAY  ←  DisplayPort  "' -and $source -notmatch 'Text="  DisplayPort  →  INPUT DISPLAY') 'Connection diagram pairs Console with HDMI and PC with DisplayPort'
    Assert-Test ($source -match 'function Get-FriendlyStatusText' -and $source -match 'Get-FriendlyStatusText \$Message' -and $source -match 'Grid Grid\.Row="2" FlowDirection="LeftToRight"') 'Hero status text is Persian for common events and the footer separates tagline and version'

    $script:Area = 'windows_runtime'
    if (-not $IsWindowsHost) {
        Skip-Test 'Transparent PNG validation' 'Requires Windows System.Drawing (GDI+).' 'platform'
    } else {
        try {
            Add-Type -AssemblyName System.Drawing -ErrorAction Stop
            foreach ($pngName in @('pc-mode.png','console-mode.png','logo.png')) {
                $pngPath = Join-Path (Join-Path $Root 'assets') $pngName
                $bitmap = [System.Drawing.Bitmap]::new($pngPath)
                try {
                    $hasTransparentPixel = $false
                    for ($y = 0; $y -lt $bitmap.Height -and -not $hasTransparentPixel; $y++) {
                        for ($x = 0; $x -lt $bitmap.Width; $x++) {
                            if ($bitmap.GetPixel($x, $y).A -eq 0) { $hasTransparentPixel = $true; break }
                        }
                    }
                    Assert-Test $hasTransparentPixel ($pngName + ' has transparent canvas pixels')
                } finally { $bitmap.Dispose() }
            }
        } catch { Assert-Test $false 'Transparent PNG validation' $_.Exception.Message }
    }
    $script:Area = 'static'

    foreach ($helperName in @('Start-PCDisplaySwitch.ps1','Recover-PC-Display.ps1','Diagnose-PCDisplaySwitch-DDC.ps1')) {
        $helperPath = Join-Path $Root $helperName
        if (Test-Path -LiteralPath $helperPath -PathType Leaf) {
            $helperTokens = $null; $helperErrors = $null
            [void][System.Management.Automation.Language.Parser]::ParseFile($helperPath, [ref]$helperTokens, [ref]$helperErrors)
            Assert-Test ($helperErrors.Count -eq 0) ($helperName + ' PowerShell parser') (($helperErrors | ForEach-Object { 'line {0}: {1}' -f $_.Extent.StartLineNumber, $_.Message }) -join '; ')
        }
    }
    $ddcDiagnostic = Join-Path $Root 'Diagnose-PCDisplaySwitch-DDC.ps1'
    if (Test-Path -LiteralPath $ddcDiagnostic -PathType Leaf) {
        $ddcSource = Get-Content -LiteralPath $ddcDiagnostic -Raw -Encoding UTF8
        Assert-Test ($ddcSource -match 'UseOnlyOneByte=') 'DDC diagnostic tests both ControlMyMonitor input byte modes'
        Assert-Test ($ddcSource -match '/GetValue' -and $ddcSource -match '/scomma') 'DDC diagnostic records VCP 0x60 value and complete monitor table'
        Assert-Test ($ddcSource -notmatch '(?i)/SetValue|/ChangeValue|/SwitchValue|/disable|/enable|/LoadConfig') 'DDC diagnostic does not write monitor inputs or display topology'
        Assert-Test ($ddcSource -match 'finally' -and $ddcSource -match 'WriteAllBytes\(\$cfgPath, \$cfgOriginalBytes\)') 'DDC diagnostic restores the original ControlMyMonitor config bytes'
    }
    $recoveryScript = Join-Path $Root 'Recover-PC-Display.ps1'
    if (Test-Path -LiteralPath $recoveryScript -PathType Leaf) {
        $recoverySource = Get-Content -LiteralPath $recoveryScript -Raw -Encoding UTF8
        Assert-Test ($recoverySource -match '/enable' -and $recoverySource -match '/EnableAtPosition' -and $recoverySource -match '/SetPrimary') 'PC recovery has targeted monitor reattach and Primary restoration'
        Assert-Test ($recoverySource -notmatch '(?i)ControlMyMonitor|/SetValue|VCP 0x60') 'PC recovery never changes physical monitor input'
    }

    foreach ($supportScript in @('Start-PCDisplaySwitch.ps1','Install-PCDisplaySwitch.ps1','Uninstall-PCDisplaySwitch.ps1')) {
        $supportPath = Join-Path $Root $supportScript
        if (Test-Path -LiteralPath $supportPath -PathType Leaf) {
            $supportTokens = $null; $supportErrors = $null
            [void][System.Management.Automation.Language.Parser]::ParseFile($supportPath, [ref]$supportTokens, [ref]$supportErrors)
            $supportDetails = @($supportErrors | ForEach-Object { 'line {0}: {1}' -f $_.Extent.StartLineNumber, $_.Message }) -join '; '
            Assert-Test ($supportErrors.Count -eq 0) ($supportScript + ' parser') $supportDetails
        } else {
            Assert-Test $false ($supportScript + ' exists')
        }
    }
    foreach ($requiredFile in @('README.md','README_FA.md','CHANGELOG.md','PCDisplaySwitch.Automation.ps1','TEST_REPORT.md','THIRD_PARTY_NOTICES.md','OFL.txt','LICENSE','ARTWORK-RIGHTS.md','Run-PCDisplaySwitch.vbs','Run-PCDisplaySwitch.cmd','Recover-PC-Display.ps1','Diagnose-PCDisplaySwitch-DDC.ps1','Install-PCDisplaySwitch.ps1','Install.cmd','Uninstall-PCDisplaySwitch.ps1','Uninstall.cmd','PRIVACY.md','SECURITY.md','LICENSE-STATUS.md','RELEASE_NOTES_FA.md','UPGRADE_NOTES_FA.md','BUILD_MANIFEST.json','QA_STATIC_RESULTS.json')) {
        Assert-Test (Test-Path -LiteralPath (Join-Path $Root $requiredFile) -PathType Leaf) ('Package file: ' + $requiredFile)
    }

    $installerSource = Get-Content -LiteralPath (Join-Path $Root 'Install-PCDisplaySwitch.ps1') -Raw -Encoding UTF8
    $uninstallerSource = Get-Content -LiteralPath (Join-Path $Root 'Uninstall-PCDisplaySwitch.ps1') -Raw -Encoding UTF8
    $installerUsesLocalAppDataPrograms = $installerSource -match '(?m)^\$programsRoot\s*=\s*Join-Path\s+\$env:LOCALAPPDATA\s+''Programs''\s*$'
    $installerUsesStableAppRoot = $installerSource -match '(?m)^\$installRoot\s*=\s*Join-Path\s+\$programsRoot\s+''PCDisplaySwitch''\s*$'
    $installerWritesCurrentUserManifest = $installerSource -match '(?s)install_root\s*=\s*\$installRoot.*?install_scope\s*=\s*''current-user''.*?\$installedManifest\s*\|\s*ConvertTo-Json.*?installed\.json'
    Assert-Test ($installerUsesLocalAppDataPrograms -and $installerUsesStableAppRoot -and ($installerSource -match 'No administrator permission is required')) 'Per-user installer derives a stable PCDisplaySwitch root from LOCALAPPDATA' ('LOCALAPPDATA Programs root=' + $installerUsesLocalAppDataPrograms + '; PCDisplaySwitch child root=' + $installerUsesStableAppRoot)
    Assert-Test $installerWritesCurrentUserManifest 'Installed manifest records the final install root and current-user scope'
    Assert-Test ($installerSource -match 'CreateDesktopShortcut' -and $installerSource -match 'StartMinimized' -and $installerSource -match 'Run-PCDisplaySwitch.vbs') 'Installer supports optional desktop shortcut and startup mode'
    Assert-Test ($installerSource -match 'BUILD_MANIFEST.json' -and $installerSource -match 'QA_STATIC_RESULTS.json' -and $installerSource -match 'Copy-PCDisplaySwitchPayload') 'Installer copies the manifest-listed QA and release files with the installed application'
    Assert-Test ($uninstallerSource -match 'RemoveUserData' -and $uninstallerSource -match 'User settings, calibration, logs and downloaded tools were preserved') 'Uninstaller preserves user data unless explicitly requested'
    $readme = Get-Content -LiteralPath (Join-Path $Root 'README_FA.md') -Raw -Encoding UTF8
    Assert-Test ($readme -match 'Ctrl \+ Alt \+ P' -and $readme -match 'Ctrl \+ Alt \+ 5') 'Readme documents implemented shortcuts'
    Assert-Test ($readme -match 'PCDisplaySwitch\.exe' -and $readme -match 'Authenticode' -and $readme -match 'DDC/CI' -and $readme -match 'نمایشگر اصلی' -and $readme -match 'Windows PowerShell 5.1') 'Readme documents packaging, DDC/CI, and primary-display behavior'
    Assert-Test ($readme -match 'شروع خودکار همراه Windows' -and $readme -match 'System Tray') 'Readme documents optional Windows startup'
    Assert-Test ($readme -match 'موقعیت پنجره‌ها' -and $readme -match 'Recover-PC-Display.ps1' -and $readme -match 'Windows') 'Readme documents window placement and recovery'
    Assert-Test ($readme -match 'حالت امن' -and $readme -match 'جداکردن خروجی' -and $readme -match 'Console') 'Readme documents safe and strict console display modes'
    Assert-Test ($readme -match 'تأییدهای DP و HDMI جداگانه' -and $readme -match 'Diagnose-PCDisplaySwitch-DDC.ps1' -and $readme -match 'VCP') 'Readme documents per-input visual confirmation and DDC diagnostics'
    Assert-Test ($readme -match 'https://matinshahabadi.ir/' -and $readme -match 'https://github.com/power0matin' -and $readme -match 'کد منبع PCDisplaySwitch و هفت فایل تصویر' -and (Test-Path -LiteralPath (Join-Path $Root 'LICENSE'))) 'Readme publishes maintainer links and documents the MIT project license'
    $licenseText = Get-Content -LiteralPath (Join-Path $Root 'LICENSE') -Raw -Encoding UTF8
    $licenseStatusText = Get-Content -LiteralPath (Join-Path $Root 'LICENSE-STATUS.md') -Raw -Encoding UTF8
    $artworkRightsText = Get-Content -LiteralPath (Join-Path $Root 'ARTWORK-RIGHTS.md') -Raw -Encoding UTF8
    $licenseValid = ($licenseText -match '(?m)^MIT License\s*$' -and $licenseText -match 'Copyright \(c\) 2026 Matin Shahabadi' -and $licenseStatusText -match '(?im)Project license:\s*MIT')
    Assert-Test $licenseValid 'MIT project license and 2026 copyright are documented'
    $artworkFiles = @('assets/workspace-hero.jpg','assets/pc-mode.png','assets/console-mode.png','assets/logo.png','assets/logo-symbol.png','assets/logo.svg','assets/pcdisplayswitch.ico')
    $allArtworkListed = $true
    foreach ($artworkFile in $artworkFiles) {
        if ($artworkRightsText -notmatch [regex]::Escape($artworkFile) -or -not (Test-Path -LiteralPath (Join-Path $Root $artworkFile) -PathType Leaf)) { $allArtworkListed = $false }
    }
    Assert-Test ($artworkRightsText -match '(?m)^Status:\s*CONFIRMED\s*$' -and $artworkRightsText -match '(?m)^Evidence:\s*\S' -and $artworkRightsText -match 'created by the project owner' -and $allArtworkListed) 'Owner confirmation covers all seven project artwork files'
    $ddcDiagnostic = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'Diagnose-PCDisplaySwitch-DDC.ps1') -Raw -Encoding UTF8
    Assert-Test ($ddcDiagnostic -match 'VCP60_ROW_CANDIDATE' -and $ddcDiagnostic -match 'CodeInterpretation=raw-value-retained-no-input-source-inference') 'DDC diagnostic preserves raw VCP values without inferring HDMI/DP semantics'

    # ------------------------------------------------------------------
    # Release-quality checks added in 1.0.3
    # ------------------------------------------------------------------
    function Get-FunctionText([string]$Path, [string]$Name) {
        $fnTokens = $null; $fnErrors = $null
        $fnAst = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$fnTokens, [ref]$fnErrors)
        $fn = $fnAst.Find({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $Name }, $true)
        if (-not $fn) { throw ("Function '$Name' was not found in $Path") }
        return $fn.Extent.Text
    }

    $launcherPath = Join-Path (Join-Path $Root 'launcher') 'PCDisplaySwitch.Launcher.cs'
    $integrityPath = Join-Path (Join-Path $Root 'launcher') 'PayloadIntegrity.cs'
    $hasLauncherSources = (Test-Path -LiteralPath $launcherPath -PathType Leaf) -and (Test-Path -LiteralPath $integrityPath -PathType Leaf)
    if ($Mode -eq 'Source') {
        Assert-Test $hasLauncherSources 'Launcher sources are present in the source tree'
        if ($hasLauncherSources) {
            $launcherSource = [System.IO.File]::ReadAllText($launcherPath, [System.Text.Encoding]::UTF8)
            $integritySource = [System.IO.File]::ReadAllText($integrityPath, [System.Text.Encoding]::UTF8)
            Assert-Test ($launcherSource -match 'AssemblyCompany\("Matin Shahabadi"\)' -and $launcherSource -match 'AssemblyCopyright\("Copyright \(c\) Matin Shahabadi"\)' -and $launcherSource -notmatch 'HyperSentry') 'Launcher metadata names Matin Shahabadi as maintainer'
            Assert-Test ($launcherSource -notmatch 'AssemblyVersion\("' -and $launcherSource -notmatch 'AssemblyFileVersion\("' -and $launcherSource -notmatch 'const string AppVersion') 'Launcher declares no version literal; the build generates it from the application version'
            Assert-Test ($launcherSource -match 'PayloadIntegrity\.EnsureRuntime' -and $launcherSource -match 'PayloadIntegrity\.Sha256Hex' -and $launcherSource -notmatch 'i\s*<\s*4') 'Launcher runtime identity uses the complete SHA-256 payload digest'
            Assert-Test ($integritySource -match 'ValidateEntryName' -and $integritySource -match 'VerifyDirectory' -and $integritySource -match 'FileMode\.CreateNew' -and $integritySource -match 'MarkerName\), tag' -and $integritySource -match 'ReparsePoint') 'Launcher validates entry names, hashes, sizes, extra files and reparse points before accepting a runtime'
            Assert-Test ($launcherSource -match 'CleanupTemporaryUninstaller' -and $launcherSource -match 'IsTemporaryUninstallerName') 'Launcher removes only its own temporary uninstaller copy'
        }
    } else {
        Skip-Test 'Launcher source checks' 'Launcher sources are not part of the installed package.' 'mode'
    }

    $installerFull = [System.IO.File]::ReadAllText((Join-Path $Root 'Install-PCDisplaySwitch.ps1'), [System.Text.Encoding]::UTF8)
    $uninstallerFull = [System.IO.File]::ReadAllText((Join-Path $Root 'Uninstall-PCDisplaySwitch.ps1'), [System.Text.Encoding]::UTF8)
    Assert-Test ($installerFull -notmatch "(?m)^\s*version\s*=\s*'\d" -and $installerFull -notmatch "(?m)^\s*channel\s*=\s*'" -and $installerFull -match 'Read-PCDisplaySwitchBuildManifest' -and $installerFull -match 'buildVersion' -and $installerFull -match 'buildChannel') 'Installer takes version and channel from BUILD_MANIFEST.json instead of hardcoding them'
    Assert-Test ($installerFull -match 'Copy-PCDisplaySwitchPayload' -and $installerFull -match 'Get-AuthenticodeSignature' -and $installerFull -notmatch '\$copyItems') 'Installer copies and verifies exactly the manifest files and reports the real signature state'
    Assert-Test ($installerFull -match '(?s)\$previousRoot.*?Move-Item -LiteralPath \$previousRoot -Destination \$installRoot' -and $installerFull -match 'Move-Item -LiteralPath \$installRoot -Destination \$previousRoot') 'Installer keeps the previous installation and restores it when replacement fails'
    Assert-Test ($uninstallerFull -notmatch 'Remove-Item -LiteralPath \$startMenuFolder -Recurse' -and $uninstallerFull -match 'Get-PCDisplaySwitchStartMenuPlan' -and $uninstallerFull -match 'RemoveFolder') 'Uninstaller removes only owned Start Menu shortcuts and the folder only when empty'

    # Behavioural: Start Menu ownership and empty-folder logic (runs on any platform with an injected ownership check)
    $smTemp = Join-Path ([System.IO.Path]::GetTempPath()) ('pcds-sm-' + [guid]::NewGuid().ToString('N'))
    try {
        . ([scriptblock]::Create((Get-FunctionText (Join-Path $Root 'Uninstall-PCDisplaySwitch.ps1') 'Get-PCDisplaySwitchStartMenuPlan')))
        $ownedAlways = { param($Path, $InstallRoot) $true }
        $ownedNever = { param($Path, $InstallRoot) $false }
        $folderA = Join-Path $smTemp 'a'; New-Item -ItemType Directory -Force -Path $folderA | Out-Null
        Set-Content -LiteralPath (Join-Path $folderA 'PCDisplaySwitch.lnk') -Value 'x'; Set-Content -LiteralPath (Join-Path $folderA 'Uninstall PCDisplaySwitch.lnk') -Value 'x'; Set-Content -LiteralPath (Join-Path $folderA 'MyNotes.txt') -Value 'user file'
        $planA = Get-PCDisplaySwitchStartMenuPlan $folderA 'C:\x' $ownedAlways
        Assert-Test ($planA.Shortcuts.Count -eq 2 -and -not $planA.RemoveFolder -and $planA.LeftBehind -contains 'MyNotes.txt' -and (@($planA.Shortcuts | Where-Object { $_ -like '*MyNotes*' }).Count -eq 0)) 'Start Menu plan keeps a folder that holds user-created files and never lists them for deletion'
        $folderB = Join-Path $smTemp 'b'; New-Item -ItemType Directory -Force -Path $folderB | Out-Null
        Set-Content -LiteralPath (Join-Path $folderB 'PCDisplaySwitch.lnk') -Value 'x'; Set-Content -LiteralPath (Join-Path $folderB 'Uninstall PCDisplaySwitch.lnk') -Value 'x'
        $planB = Get-PCDisplaySwitchStartMenuPlan $folderB 'C:\x' $ownedAlways
        Assert-Test ($planB.Shortcuts.Count -eq 2 -and $planB.RemoveFolder) 'Start Menu plan removes the folder only when only PCDisplaySwitch shortcuts remain'
        $planC = Get-PCDisplaySwitchStartMenuPlan $folderB 'C:\x' $ownedNever
        Assert-Test ($planC.Shortcuts.Count -eq 0 -and -not $planC.RemoveFolder) 'A same-named shortcut that does not point at this installation is not deleted'
        $planD = Get-PCDisplaySwitchStartMenuPlan (Join-Path $smTemp 'missing') 'C:\x' $ownedAlways
        Assert-Test ($planD.Shortcuts.Count -eq 0 -and -not $planD.RemoveFolder) 'Start Menu plan tolerates a missing folder'
    } catch { Assert-Test $false 'Start Menu uninstall plan behaviour' $_.Exception.Message }
    finally { Remove-Item -LiteralPath $smTemp -Recurse -Force -ErrorAction SilentlyContinue }

    # Behavioural: manifest-driven verified copy used by the installer
    $cpTemp = Join-Path ([System.IO.Path]::GetTempPath()) ('pcds-cp-' + [guid]::NewGuid().ToString('N'))
    try {
        foreach ($fnName in @('Read-PCDisplaySwitchBuildManifest', 'Get-PCDisplaySwitchFileSha256', 'Copy-PCDisplaySwitchPayload')) {
            . ([scriptblock]::Create((Get-FunctionText (Join-Path $Root 'Install-PCDisplaySwitch.ps1') $fnName)))
        }
        $srcDir = Join-Path $cpTemp 'src'; New-Item -ItemType Directory -Force -Path (Join-Path $srcDir 'assets') | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $srcDir 'a.txt'), 'alpha'); [System.IO.File]::WriteAllText((Join-Path $srcDir 'assets\b.txt'), 'beta')
        function New-FixtureManifest([string]$Dir, $Files) {
            $m = [ordered]@{ version = '9.9.9'; release_channel = 'Preview'; files = $Files }
            [System.IO.File]::WriteAllText((Join-Path $Dir 'BUILD_MANIFEST.json'), ($m | ConvertTo-Json -Depth 5), [Text.UTF8Encoding]::new($true))
        }
        $okFiles = @(@{ path = 'a.txt'; size_bytes = 5; sha256 = (Get-FileHash -LiteralPath (Join-Path $srcDir 'a.txt') -Algorithm SHA256).Hash.ToLowerInvariant() }, @{ path = 'assets/b.txt'; size_bytes = 4; sha256 = (Get-FileHash -LiteralPath (Join-Path $srcDir 'assets\b.txt') -Algorithm SHA256).Hash.ToLowerInvariant() })
        New-FixtureManifest $srcDir $okFiles
        $fixture = Read-PCDisplaySwitchBuildManifest $srcDir
        $dstOk = Join-Path $cpTemp 'dst-ok'; New-Item -ItemType Directory -Force -Path $dstOk | Out-Null
        Copy-PCDisplaySwitchPayload $fixture $srcDir $dstOk
        Assert-Test ((Test-Path -LiteralPath (Join-Path $dstOk 'a.txt')) -and (Test-Path -LiteralPath (Join-Path $dstOk 'assets\b.txt')) -and (Test-Path -LiteralPath (Join-Path $dstOk 'BUILD_MANIFEST.json')) -and $fixture.version -eq '9.9.9') 'Installer payload copy places every manifest file and reads version/channel from the manifest'
        function Test-CopyThrows($Manifest) { $d = Join-Path $cpTemp ('dst-' + [guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Force -Path $d | Out-Null; try { Copy-PCDisplaySwitchPayload $Manifest $srcDir $d; return $false } catch { return $true } }
        $badHash = Read-PCDisplaySwitchBuildManifest $srcDir; $badHash.files[0].sha256 = ('0' * 64)
        Assert-Test (Test-CopyThrows $badHash) 'Installer payload copy rejects a file whose SHA-256 does not match the manifest'
        $badSize = Read-PCDisplaySwitchBuildManifest $srcDir; $badSize.files[0].size_bytes = 6
        Assert-Test (Test-CopyThrows $badSize) 'Installer payload copy rejects a file whose size does not match the manifest'
        $missing = Read-PCDisplaySwitchBuildManifest $srcDir; $missing.files[0].path = 'gone.txt'
        Assert-Test (Test-CopyThrows $missing) 'Installer payload copy rejects a manifest file that is absent'
        $traversal = Read-PCDisplaySwitchBuildManifest $srcDir; $traversal.files[0].path = '..\outside.txt'
        Assert-Test (Test-CopyThrows $traversal) 'Installer payload copy rejects traversal paths'
        $rooted = Read-PCDisplaySwitchBuildManifest $srcDir; $rooted.files[0].path = 'C:/Windows/win.ini'
        Assert-Test (Test-CopyThrows $rooted) 'Installer payload copy rejects rooted paths'
        [System.IO.File]::WriteAllText((Join-Path $srcDir 'BUILD_MANIFEST.json'), '{"version":"1.2","release_channel":"Stable","files":[{"path":"a.txt"}]}')
        $badVersionThrows = $false; try { [void](Read-PCDisplaySwitchBuildManifest $srcDir) } catch { $badVersionThrows = $true }
        Assert-Test $badVersionThrows 'Installer rejects a build manifest with an invalid version'
    } catch { Assert-Test $false 'Installer payload copy behaviour' $_.Exception.Message }
    finally { Remove-Item -LiteralPath $cpTemp -Recurse -Force -ErrorAction SilentlyContinue }

    # ControlMyMonitor / download policy
    $cmmPinZip = [regex]::Match($source, '(?m)^\$CmmPinnedZipSha256\s*=\s*''([^'']*)''')
    $cmmPinExe = [regex]::Match($source, '(?m)^\$CmmPinnedExeSha256\s*=\s*''([^'']*)''')
    $cmmPinVersion = [regex]::Match($source, '(?m)^\$CmmPinnedVersion\s*=\s*''([^'']*)''')
    Assert-Test ($cmmPinZip.Success -and $cmmPinExe.Success -and $cmmPinVersion.Success -and $cmmPinZip.Groups[1].Value -match '^([0-9a-f]{64})?$' -and $cmmPinExe.Groups[1].Value -match '^([0-9a-f]{64})?$') 'ControlMyMonitor pins are empty or well-formed lowercase SHA-256 values'
    $cmmPinned = ($cmmPinZip.Success -and $cmmPinZip.Groups[1].Value -ne '' -and $cmmPinExe.Groups[1].Value -ne '' -and $cmmPinVersion.Groups[1].Value -ne '')
    $thirdParty = [System.IO.File]::ReadAllText((Join-Path $Root 'THIRD_PARTY_NOTICES.md'), [System.Text.Encoding]::UTF8)
    if (-not $cmmPinned) {
        Assert-Test ($thirdParty -match 'UNPINNED' -and $source -match "Write-AppLog \('WARNING: ControlMyMonitor is UNPINNED") 'Unpinned ControlMyMonitor is declared in the notices and warned about at runtime'
    } else {
        Assert-Test ($thirdParty -notmatch 'UNPINNED') 'Pinned ControlMyMonitor is documented as pinned'
    }
    Assert-Test ($source -match '\$CmmUrl = ''https://www\.nirsoft\.net/' -and $source -match '\$NirSoftUrl = ''https://www\.nirsoft\.net/' -and $source -match 'function Test-OfficialDownloadUri' -and $source -match 'ResponseUri') 'External tool downloads use HTTPS, an official-host allow-list and a redirect check'
    try {
        . ([scriptblock]::Create((Get-FunctionText $MainScript 'Test-OfficialDownloadUri')))
        . ([scriptblock]::Create((Get-FunctionText $MainScript 'Test-Sha256Pin')))
        $OfficialDownloadHosts = @('www.nirsoft.net')
        Assert-Test ((Test-OfficialDownloadUri 'https://www.nirsoft.net/utils/controlmymonitor.zip') -and -not (Test-OfficialDownloadUri 'http://www.nirsoft.net/utils/controlmymonitor.zip') -and -not (Test-OfficialDownloadUri 'https://www.nirsoft.net.evil.example/x.zip') -and -not (Test-OfficialDownloadUri 'https://www.nirsoft.net@evil.example/x.zip') -and -not (Test-OfficialDownloadUri 'https://evil.example/www.nirsoft.net/x.zip') -and -not (Test-OfficialDownloadUri 'not a uri')) 'Download allow-list accepts only the official HTTPS host'
        Assert-Test ((Test-Sha256Pin ('a' * 64)) -and -not (Test-Sha256Pin '') -and -not (Test-Sha256Pin ('A' * 64)) -and -not (Test-Sha256Pin ('a' * 63)) -and -not (Test-Sha256Pin ('g' * 64))) 'SHA-256 pin validator accepts only lowercase 64-hex values'
    } catch { Assert-Test $false 'Download allow-list behaviour' $_.Exception.Message }

    $cmmTemp = Join-Path ([System.IO.Path]::GetTempPath()) ('pcds-cmm-' + [guid]::NewGuid().ToString('N'))
    try {
        New-Item -ItemType Directory -Force -Path $cmmTemp | Out-Null
        foreach ($fnName in @('Get-FileSha256', 'Get-ControlMyMonitorObservedRecord', 'Save-ControlMyMonitorObservedRecord', 'Test-ControlMyMonitorTrusted')) {
            . ([scriptblock]::Create((Get-FunctionText $MainScript $fnName)))
        }
        function Write-AppLog([string]$Message) { $script:CmmTestLog.Add($Message) }
        $script:CmmTestLog = New-Object System.Collections.Generic.List[string]
        $CmmObservedRecordPath = Join-Path $cmmTemp 'ControlMyMonitor.observed.json'
        $CmmPinnedExeSha256 = ''
        $fakeExe = Join-Path $cmmTemp 'ControlMyMonitor.exe'
        [System.IO.File]::WriteAllBytes($fakeExe, [byte[]](1..200))
        $firstSighting = Test-ControlMyMonitorTrusted $fakeExe
        $recorded = Get-ControlMyMonitorObservedRecord
        Assert-Test ($firstSighting -and $recorded -and ($script:CmmTestLog -join ' ') -match 'UNPINNED') 'Unpinned ControlMyMonitor is accepted only with a loud warning and a recorded hash'
        Assert-Test (Test-ControlMyMonitorTrusted $fakeExe) 'Unpinned ControlMyMonitor unchanged since first acceptance is trusted'
        [System.IO.File]::WriteAllBytes($fakeExe, [byte[]](2..201))
        Assert-Test (-not (Test-ControlMyMonitorTrusted $fakeExe) -and ($script:CmmTestLog -join ' ') -match 'differs from the hash recorded') 'A changed unpinned ControlMyMonitor executable is rejected, never silently accepted'
        $CmmPinnedExeSha256 = ('b' * 64)
        Assert-Test (-not (Test-ControlMyMonitorTrusted $fakeExe)) 'A pinned ControlMyMonitor hash rejects a non-matching executable'
        $CmmPinnedExeSha256 = (Get-FileSha256 $fakeExe)
        Assert-Test (Test-ControlMyMonitorTrusted $fakeExe) 'A pinned ControlMyMonitor hash accepts the matching executable'
    } catch { Assert-Test $false 'ControlMyMonitor trust behaviour' $_.Exception.Message }
    finally { Remove-Item -LiteralPath $cmmTemp -Recurse -Force -ErrorAction SilentlyContinue }

    # Release documents
    foreach ($releaseDoc in @('RELEASE_CHECKLIST.md', 'WINDOWS_VALIDATION.md', 'ARTWORK-RIGHTS.md', 'LICENSE-STATUS.md')) {
        Assert-Test (Test-Path -LiteralPath (Join-Path $Root $releaseDoc) -PathType Leaf) ('Release document: ' + $releaseDoc)
    }
    $licenseStatus = [System.IO.File]::ReadAllText((Join-Path $Root 'LICENSE-STATUS.md'), [System.Text.Encoding]::UTF8)
    $licenseText = [System.IO.File]::ReadAllText((Join-Path $Root 'LICENSE'), [System.Text.Encoding]::UTF8)
    Assert-Test ($licenseText -match '(?m)^MIT License\s*$' -and $licenseText -match 'Copyright \(c\) 2026 Matin Shahabadi' -and $licenseStatus -match '(?im)Project license:\s*MIT') 'Project source and owner-created artwork use the documented MIT license'
    $artworkStatus = [System.IO.File]::ReadAllText((Join-Path $Root 'ARTWORK-RIGHTS.md'), [System.Text.Encoding]::UTF8)
    $artworkFilesConfirmed = @('assets/workspace-hero.jpg','assets/pc-mode.png','assets/console-mode.png','assets/logo.png','assets/logo-symbol.png','assets/logo.svg','assets/pcdisplayswitch.ico')
    $allArtworkRightsConfirmed = $true
    foreach ($artworkFile in $artworkFilesConfirmed) {
        if ($artworkStatus -notmatch [regex]::Escape($artworkFile) -or -not (Test-Path -LiteralPath (Join-Path $Root $artworkFile) -PathType Leaf)) { $allArtworkRightsConfirmed = $false }
    }
    Assert-Test ($artworkStatus -match '(?m)^Status:\s*CONFIRMED\s*$' -and $artworkStatus -match '(?m)^Evidence:\s*\S' -and $artworkStatus -match 'created by the project owner' -and $allArtworkRightsConfirmed) 'Artwork ownership and redistribution permission are confirmed for all seven files'
    $securityText = [System.IO.File]::ReadAllText((Join-Path $Root 'SECURITY.md'), [System.Text.Encoding]::UTF8)
    Assert-Test ($securityText -match 'Authenticode' -and $securityText -match 'AssemblyCompany' -and $securityText -notmatch '(?i)verified publisher:\s*yes') 'Security notes distinguish file metadata from a verified Authenticode publisher'

    # Package integrity (installed or extracted package only)
    if ($Mode -eq 'Package') {
        try {
            $pkgManifest = Get-Content -LiteralPath (Join-Path $Root 'BUILD_MANIFEST.json') -Raw -Encoding UTF8 | ConvertFrom-Json
            $mismatch = New-Object System.Collections.Generic.List[string]
            foreach ($entry in @($pkgManifest.files)) {
                $entryPath = Join-Path $Root ([string]$entry.path)
                if (-not (Test-Path -LiteralPath $entryPath -PathType Leaf)) { $mismatch.Add('missing: ' + $entry.path); continue }
                if ((Get-Item -LiteralPath $entryPath).Length -ne [int64]$entry.size_bytes -or (Get-FileHash -LiteralPath $entryPath -Algorithm SHA256).Hash.ToLowerInvariant() -ne ([string]$entry.sha256).ToLowerInvariant()) { $mismatch.Add('changed: ' + $entry.path) }
            }
            Assert-Test ($mismatch.Count -eq 0) 'Package files match BUILD_MANIFEST.json' ($mismatch -join '; ')
            Assert-Test ($script:ReportedVersion -and [string]$pkgManifest.version -eq $script:ReportedVersion) 'BUILD_MANIFEST.json version matches the application version'
        } catch { Assert-Test $false 'Package files match BUILD_MANIFEST.json' $_.Exception.Message }
    } else {
        Skip-Test 'Package files match BUILD_MANIFEST.json' 'Source tree: the manifest is generated at build time.' 'mode'
    }

    # Windows runtime checks. These are never simulated on other platforms.
    $script:Area = 'windows_runtime'
    if (-not $IsWindowsHost) {
        Skip-Test 'Windows PowerShell 5.1 parses all shipped scripts' 'Requires Windows.' 'platform'
        Skip-Test 'Launcher verifies its embedded payload (--verify-runtime)' 'Requires Windows.' 'platform'
    } else {
        if (-not $IsWindowsPowerShell51) {
            Skip-Test 'Windows PowerShell 5.1 parses all shipped scripts' ('Host is PowerShell ' + $PSVersionTable.PSVersion + ', not Windows PowerShell 5.1.') 'host'
        } else {
            $parseProblems = New-Object System.Collections.Generic.List[string]
            foreach ($scriptFile in @(Get-ChildItem -LiteralPath $Root -Filter '*.ps1' -File)) {
                $pt = $null; $pe = $null
                [void][System.Management.Automation.Language.Parser]::ParseFile($scriptFile.FullName, [ref]$pt, [ref]$pe)
                if ($pe.Count -gt 0) { $parseProblems.Add($scriptFile.Name + ': ' + $pe[0].Message) }
            }
            Assert-Test ($parseProblems.Count -eq 0) 'Windows PowerShell 5.1 parses all shipped scripts' ($parseProblems -join '; ')
        }
        $launcherExe = if ($env:PCDISPLAYSWITCH_EXE -and (Test-Path -LiteralPath $env:PCDISPLAYSWITCH_EXE -PathType Leaf)) { $env:PCDISPLAYSWITCH_EXE } else { Join-Path $Root 'PCDisplaySwitch.exe' }
        if (-not (Test-Path -LiteralPath $launcherExe -PathType Leaf)) {
            Skip-Test 'Launcher verifies its embedded payload (--verify-runtime)' 'PCDisplaySwitch.exe was not found next to this script.' 'artifact'
        } else {
            try {
                $proc = Start-Process -FilePath $launcherExe -ArgumentList '--verify-runtime' -PassThru -WindowStyle Hidden
                if (-not $proc.WaitForExit(120000)) { try { $proc.Kill() } catch { } }
                Assert-Test ($proc.HasExited -and $proc.ExitCode -eq 0) 'Launcher verifies its embedded payload (--verify-runtime)' ('Exit code: ' + $(if ($proc.HasExited) { $proc.ExitCode } else { 'timed out' }))
            } catch { Assert-Test $false 'Launcher verifies its embedded payload (--verify-runtime)' $_.Exception.Message }
        }
    }
    $script:Area = 'static'
} catch {
    $Failures.Add(('Test harness error: ' + $_.Exception.Message))
}

Write-Host ''
Write-Host ('PCDISPLAYSWITCH ' + $(if ($script:ReportedVersion) { $script:ReportedVersion } else { '' }) + ' · WINDOWS RUNTIME & PACKAGE VALIDATION') -ForegroundColor Cyan
Write-Host ('PASS: ' + $Passes.Count) -ForegroundColor Green
foreach ($item in $Passes) { Write-Host ('  [PASS] ' + $item) -ForegroundColor Green }
Write-Host ('FAIL: ' + $Failures.Count) -ForegroundColor $(if ($Failures.Count) { 'Red' } else { 'Green' })
foreach ($item in $Failures) { Write-Host ('  [FAIL] ' + $item) -ForegroundColor Red }
Write-Host ('SKIP: ' + $Skips.Count) -ForegroundColor $(if ($Skips.Count) { 'Yellow' } else { 'Green' })
foreach ($item in $Skips) { Write-Host ('  [SKIP] ' + $item) -ForegroundColor Yellow }
Write-Host 'NOTE: This test parses PowerShell scripts, loads WPF XAML on Windows, and checks package invariants. It does not prove live monitor detachment/reattachment, physical HDMI/DP switching, GPU colour retention, installer UI behaviour, or code signing. Skipped checks were NOT executed and are NOT passes.'

if ($ResultsPath) {
    $packageDigest = $null
    $manifestFile = Join-Path $Root 'BUILD_MANIFEST.json'
    $manifestVersion = $null
    if ($Mode -eq 'Package' -and (Test-Path -LiteralPath $manifestFile -PathType Leaf)) {
        $m = Get-Content -LiteralPath $manifestFile -Raw -Encoding UTF8 | ConvertFrom-Json
        $packageDigest = Get-PackageDigest $m
        $manifestVersion = [string]$m.version
    }
    $report = [ordered]@{
        schema = 'pcds-test-results/1'
        generated_at = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
        mode = $Mode
        app_version = $script:ReportedVersion
        manifest_version = $manifestVersion
        package_digest = $packageDigest
        environment = [ordered]@{
            is_windows = $IsWindowsHost
            os_version = [Environment]::OSVersion.VersionString
            os_64bit = [Environment]::Is64BitOperatingSystem
            powershell_edition = [string]$PSVersionTable.PSEdition
            powershell_version = $PSVersionTable.PSVersion.ToString()
            windows_powershell_51 = $IsWindowsPowerShell51
        }
        summary = [ordered]@{ pass = $Passes.Count; fail = $Failures.Count; skip = $Skips.Count; total = $Results.Count }
        tests = @($Results | ForEach-Object { [ordered]@{ name = $_.name; status = $_.status; area = $_.area; kind = $_.kind; reason = $_.reason } })
    }
    $json = $report | ConvertTo-Json -Depth 6
    [System.IO.File]::WriteAllText($ResultsPath, $json, [Text.UTF8Encoding]::new($false))
}
if ($Failures.Count -gt 0) { exit 1 }
exit 0
