param(
    [switch]$StartMinimized
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
Set-StrictMode -Version Latest

# PCDisplaySwitch 1.0.5 - Windows PowerShell 5.1 + WPF
# App-wide typography: Dastkhat is the single font for all WPF and tray UI text, including technical fields and diagnostics.
# Mixed Persian/Latin strings use Unicode bidi isolates.
# Safe Mode is the migrated default; strict topology detach requires explicit user opt-in.
# VCP 0x60 input selection uses configurable ControlMyMonitor byte mode; DXVA2 and CMM read-backs remain diagnostic when firmware reports inconsistent values.
# Windows display layout is managed by the official NirSoft MultiMonitorTool CLI.

$AppName = 'PCDisplaySwitch'
$AppVersion = '1.0.5'
$AppDisplayVersion = '1.0.5'
# The release channel is declared once, by the build, in BUILD_MANIFEST.json (never hardcoded here).
$AppReleaseChannel = 'Unverified build'
try {
    $buildManifestPath = Join-Path $PSScriptRoot 'BUILD_MANIFEST.json'
    if (Test-Path -LiteralPath $buildManifestPath -PathType Leaf) {
        $buildManifest = Get-Content -LiteralPath $buildManifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($buildManifest.release_channel -and [string]$buildManifest.release_channel -match '^[A-Za-z][A-Za-z ]{0,30}$') { $AppReleaseChannel = [string]$buildManifest.release_channel }
    }
} catch { }
$AppRoot = Join-Path $env:LOCALAPPDATA 'PCDisplaySwitch'
$AssetRoot = Join-Path $PSScriptRoot 'assets'
$ToolRoot = Join-Path $AppRoot 'Tools'
$ToolZip = Join-Path $ToolRoot 'MultiMonitorTool-x64.zip'
$ToolExe = Join-Path $ToolRoot 'MultiMonitorTool\MultiMonitorTool.exe'
$CmmRoot = Join-Path $ToolRoot 'ControlMyMonitor'
$CmmZip = Join-Path $ToolRoot 'ControlMyMonitor.zip'
$CmmUrl = 'https://www.nirsoft.net/utils/controlmymonitor.zip'
# ControlMyMonitor is intentionally UNPINNED: no independently verified SHA-256 of an official release was available
# when this build was prepared, and a value must never be guessed. When a hash has been verified against the official
# NirSoft download, set both values to lowercase 64-hex SHA-256 strings and the matching version. An empty pin is a
# declared, unresolved release gate (see RELEASE_CHECKLIST.md); it is never treated as a verified state.
$CmmPinnedVersion = ''
$CmmPinnedZipSha256 = ''
$CmmPinnedExeSha256 = ''
$CmmObservedRecordPath = Join-Path $ToolRoot 'ControlMyMonitor.observed.json'
$OfficialDownloadHosts = @('www.nirsoft.net')
$ConfigPath = Join-Path $AppRoot 'settings.json'
$PcLayoutPath = Join-Path $AppRoot 'pc-layout.cfg'
$PcWindowLayoutPath = Join-Path $AppRoot 'pc-window-layout.json'
$script:WindowPlacementTimer = $null
$script:LastWindowMoveLogAt = [datetime]::MinValue
$script:LastSettingsMoveFallbackAt = [datetime]::MinValue
$LogPath = Join-Path $AppRoot 'pcdisplayswitch.log'
$NirSoftUrl = 'https://www.nirsoft.net/utils/multimonitortool-x64.zip'
$NirSoftPage = 'https://www.nirsoft.net/utils/multi_monitor_tool.html'
$NirSoftMmtZipSize = 224302
$NirSoftMmtZipSha256 = '9227764723f4b011f066a88b36b5a64bf81c9e3fa044356e877820319efe1c58'
$NirSoftMmtExeSize = 162816
$NirSoftMmtExeSha256 = '99b472f85fd905d7ffea461f80362ca1ddfbb13b958f21b14d8c94b542d938da'
$NirSoftMmtVersion = '2.25'
$ControlMyMonitorMinimumVersion = [version]'1.43'

New-Item -ItemType Directory -Force -Path $AppRoot, $ToolRoot | Out-Null
$LegacyAppRoot = Join-Path $env:LOCALAPPDATA 'ScreenShift'
. (Join-Path $PSScriptRoot 'PCDisplaySwitch.Localization.ps1')
$languageState = Get-LanguageState $ConfigPath (Join-Path $LegacyAppRoot 'settings.json')
if ((Test-Path -LiteralPath $LegacyAppRoot -PathType Container) -and -not (Test-Path -LiteralPath $ConfigPath -PathType Leaf)) {
    foreach ($legacyName in @('settings.json', 'pc-layout.cfg', 'pc-window-layout.json')) {
        $legacyFile = Join-Path $LegacyAppRoot $legacyName
        if (Test-Path -LiteralPath $legacyFile -PathType Leaf) { Copy-Item -LiteralPath $legacyFile -Destination $AppRoot -Force -ErrorAction SilentlyContinue }
    }
}

# Ensure WPF assemblies are loaded in Windows PowerShell 5.1.
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml, System.Windows.Forms, System.Drawing

# Dastkhat Persian UI font (pinned release; stored locally, never installed system-wide).
$DastkhatVersion = 'v1.220'
$DastkhatFontRoot = Join-Path $AppRoot 'Fonts\Dastkhat'
$DastkhatFontFamilyName = 'Dastkhat'
$script:UiFontFamilyReference = 'Segoe UI'
$script:DastkhatFontReady = $false
$script:DastkhatFontWarning = $null
$script:DastkhatFontPending = $false
$script:FontDownloadClient = $null
$script:FontDownloadTimeoutTimer = $null
$script:FontDownloadContext = $null
$script:TrayMenu = $null
$script:TrayFontCollection = $null
$script:TrayFont = $null
$script:InitialDiscoveryQueued = $false
$script:StartupReady = $false
$script:PrimaryReconcileFailures = 0
$script:PrimaryReconcileRetry = 0
$script:LastPrimaryPlanReason = ''
$script:LastIdentityWarning = ''
$script:DisplayChangeTimer = $null
$script:DisplayChangeHook = $null
$script:DisplayChangeSource = $null
$script:UiYieldActive = $false
$script:StartupStopwatch = [System.Diagnostics.Stopwatch]::StartNew()
$script:StartupMetrics = [ordered]@{ NativeReadyMs = 0; XamlReadyMs = 0; FirstRenderMs = 0; InitialReadyMs = 0 }
$Window = $null

$DastkhatFontAssets = @(
    @{ Name = 'Dastkhat-Regular.ttf'; Size = 216952; BlobSha = 'c4644b22392aaec8954f2a2be8879fd1da64521f'; Required = $true  },
    @{ Name = 'Dastkhat-Bold.ttf';    Size = 219380; BlobSha = '8bf2f8a4a7eb4bf021db9cf7000ddfbed148fc4a'; Required = $false }
)

function Get-GitBlobSha1([byte[]]$Bytes) {
    $prefix = [System.Text.Encoding]::ASCII.GetBytes(('blob {0}' -f $Bytes.Length) + [char]0)
    $payload = New-Object byte[] ($prefix.Length + $Bytes.Length)
    [Array]::Copy($prefix, 0, $payload, 0, $prefix.Length)
    [Array]::Copy($Bytes, 0, $payload, $prefix.Length, $Bytes.Length)
    $sha = [System.Security.Cryptography.SHA1]::Create()
    try {
        return ([BitConverter]::ToString($sha.ComputeHash($payload))).Replace('-', '').ToLowerInvariant()
    } finally {
        $sha.Dispose()
    }
}

function Test-DastkhatFontFile($Asset, [string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $false }
    $item = Get-Item -LiteralPath $Path
    if ($item.Length -ne [int64]$Asset.Size) { return $false }
    $bytes = [System.IO.File]::ReadAllBytes($Path)
    return ((Get-GitBlobSha1 $bytes) -eq $Asset.BlobSha)
}

function Get-DastkhatFontFamilyReference {
    $regular = Join-Path $DastkhatFontRoot 'Dastkhat-Regular.ttf'
    if (-not (Test-DastkhatFontFile $DastkhatFontAssets[0] $regular)) {
        throw 'Dastkhat Regular font is missing or failed integrity validation.'
    }
    $fontFolderUri = ([System.Uri]::new(([System.IO.Path]::GetFullPath($DastkhatFontRoot).TrimEnd('\') + '\'))).AbsoluteUri
    $fontFamilyReference = $fontFolderUri + '#Dastkhat'
    $fontFamily = [System.Windows.Media.FontFamily]::new($fontFamilyReference)
    $glyphTypeface = $null
    $typeface = [System.Windows.Media.Typeface]::new($fontFamily)
    if (-not $typeface.TryGetGlyphTypeface([ref]$glyphTypeface)) {
        throw 'WPF could not resolve the local Dastkhat font family.'
    }
    return $fontFamilyReference
}

function Initialize-DastkhatFont {
    # Never perform network I/O before the first window render. A validated local cache
    # is loaded synchronously; otherwise a system fallback is used until async download.
    New-Item -ItemType Directory -Force -Path $DastkhatFontRoot | Out-Null
    foreach ($fontAsset in $DastkhatFontAssets) {
        $cachedFont = Join-Path $DastkhatFontRoot $fontAsset.Name
        $bundledFont = Join-Path $AssetRoot ('fonts\' + $fontAsset.Name)
        if (-not (Test-DastkhatFontFile $fontAsset $cachedFont) -and (Test-DastkhatFontFile $fontAsset $bundledFont)) {
            try { Copy-Item -LiteralPath $bundledFont -Destination $cachedFont -Force -ErrorAction Stop } catch { }
        }
    }
    $regular = Join-Path $DastkhatFontRoot 'Dastkhat-Regular.ttf'
    if (Test-DastkhatFontFile $DastkhatFontAssets[0] $regular) {
        $script:UiFontFamilyReference = Get-DastkhatFontFamilyReference
        $script:DastkhatFontReady = $true
        $script:DastkhatFontPending = $false
        return
    }
    $script:UiFontFamilyReference = 'Segoe UI'
    $script:DastkhatFontReady = $false
    $script:DastkhatFontPending = $true
    $script:DastkhatFontWarning = 'Dastkhat is not cached yet; the app will download and validate it after the first window render.'
}

function Set-TrayFontFromFile([string]$FontPath) {
    if (-not $script:TrayMenu) { return }
    $newCollection = New-Object System.Drawing.Text.PrivateFontCollection
    $newFont = $null
    try {
        $newCollection.AddFontFile($FontPath)
        if ($newCollection.Families.Count -lt 1) { throw 'WinForms did not expose a font family from the validated Dastkhat file.' }
        $newFont = [System.Drawing.Font]::new($newCollection.Families[0], 9.0, [System.Drawing.FontStyle]::Regular)
        $oldFont = $script:TrayFont
        $oldCollection = $script:TrayFontCollection
        $script:TrayFontCollection = $newCollection
        $script:TrayFont = $newFont
        $script:TrayMenu.Font = $newFont
        if ($oldFont) { try { $oldFont.Dispose() } catch { } }
        if ($oldCollection) { try { $oldCollection.Dispose() } catch { } }
    } catch {
        if ($newFont) { try { $newFont.Dispose() } catch { } }
        try { $newCollection.Dispose() } catch { }
        throw
    }
}

function Set-AppFontFallback([string]$Reason) {
    $script:UiFontFamilyReference = 'Segoe UI'
    $script:DastkhatFontReady = $false
    $script:DastkhatFontPending = $false
    $script:DastkhatFontWarning = $Reason
    if ($Window) {
        $Window.FontFamily = [System.Windows.Media.FontFamily]::new('Segoe UI')
        $Window.Resources['AppFontFamily'] = $Window.FontFamily
        Apply-UiBidiToLogicalTree $Window
    }
    if ($script:TrayMenu) {
        $oldFont = $script:TrayFont
        $oldCollection = $script:TrayFontCollection
        $script:TrayFontCollection = $null
        $script:TrayFont = [System.Drawing.Font]::new('Segoe UI', 9.0, [System.Drawing.FontStyle]::Regular)
        $script:TrayMenu.Font = $script:TrayFont
        if ($oldFont) { try { $oldFont.Dispose() } catch { } }
        if ($oldCollection) { try { $oldCollection.Dispose() } catch { } }
    }
    if ($script:FontStatus) {
        Set-UiTextBlockText $script:FontStatus 'فونت جایگزین سیستم فعال است؛ دریافت Dastkhat انجام نشد.'
        $script:FontStatus.Foreground = $Window.Resources['WarningBrush']
    }
    if (Get-Command Write-AppLog -ErrorAction SilentlyContinue) {
        Write-AppLog ('Dastkhat font fallback selected consistently across WPF and tray. ' + $Reason)
    }
}

function Apply-LoadedDastkhatFont {
    $fontPath = Join-Path $DastkhatFontRoot 'Dastkhat-Regular.ttf'
    $fontReference = Get-DastkhatFontFamilyReference
    $newFamily = [System.Windows.Media.FontFamily]::new($fontReference)
    # Validate the WinForms face before changing the WPF tree, so every surface changes together.
    Set-TrayFontFromFile $fontPath
    $Window.FontFamily = $newFamily
    $Window.Resources['AppFontFamily'] = $newFamily
    $script:UiFontFamilyReference = $fontReference
    $script:DastkhatFontReady = $true
    $script:DastkhatFontPending = $false
    Apply-UiBidiToLogicalTree $Window
    if ($script:FontStatus) {
        Set-UiTextBlockText $script:FontStatus 'Dastkhat v1.220 · فونت محلی اعتبارسنجی شد'
        $script:FontStatus.Foreground = $Window.Resources['SuccessBrush']
    }
    Write-AppLog 'Dastkhat v1.220 was downloaded, integrity-checked and applied consistently to WPF and tray UI.'
}

function Complete-DastkhatFontDownload {
    $context = $script:FontDownloadContext
    if (-not $context) { return }
    try {
        # The timeout callback already selected the fallback and cancelled the request.
        if ($context.TimedOut) { return }
        if ($context.WasCancelled) { throw 'Dastkhat download was cancelled or timed out.' }
        if ($context.DownloadError) { throw $context.DownloadError.Exception }
        if (-not (Test-DastkhatFontFile $context.Asset $context.Temporary)) {
            throw 'Downloaded Dastkhat font failed the pinned size/Git blob SHA-1 integrity check.'
        }
        Move-Item -LiteralPath $context.Temporary -Destination $context.Destination -Force
        Apply-LoadedDastkhatFont
    } catch {
        if (Test-Path -LiteralPath $context.Temporary) { Remove-Item -LiteralPath $context.Temporary -Force -ErrorAction SilentlyContinue }
        Set-AppFontFallback $_.Exception.Message
    } finally {
        if ($script:FontDownloadTimeoutTimer) {
            $script:FontDownloadTimeoutTimer.Stop()
            $script:FontDownloadTimeoutTimer = $null
        }
        if ($script:FontDownloadClient) {
            try { $script:FontDownloadClient.Dispose() } catch { }
            $script:FontDownloadClient = $null
        }
        $script:FontDownloadContext = $null
    }
}

# Create the delegate in the main script scope, not from a later .NET event callback.
$script:FontDownloadDispatcherAction = [Action]{ Complete-DastkhatFontDownload }

function Start-DastkhatFontDownloadAsync {
    if (-not $script:DastkhatFontPending -or $script:FontDownloadClient) { return }
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $asset = $DastkhatFontAssets[0]
    $destination = Join-Path $DastkhatFontRoot $asset.Name
    $temporary = $destination + '.download'
    $url = 'https://raw.githubusercontent.com/dastyar-io/dastkhat-font/{0}/fonts/Main/Dastkhat/TTF/{1}' -f $DastkhatVersion, $asset.Name
    try {
        if (Test-Path -LiteralPath $temporary) { Remove-Item -LiteralPath $temporary -Force -ErrorAction SilentlyContinue }
        $client = New-Object System.Net.WebClient
        $script:FontDownloadClient = $client
        # Async .NET callbacks must resolve application functions in the main script scope.
        # GetNewClosure() creates a dynamic module and can hide those script-scope functions.
        $script:FontDownloadContext = [pscustomobject]@{
            Asset = $asset
            Destination = $destination
            Temporary = $temporary
            DownloadError = $null
            WasCancelled = $false
            TimedOut = $false
        }
        $timer = New-Object System.Windows.Threading.DispatcherTimer
        $timer.Interval = [TimeSpan]::FromSeconds(25)
        $timer.Add_Tick({
            $activeTimer = $script:FontDownloadTimeoutTimer
            if ($activeTimer) {
                $activeTimer.Stop()
                $script:FontDownloadTimeoutTimer = $null
            }
            $context = $script:FontDownloadContext
            if ($script:FontDownloadClient -and $script:FontDownloadClient.IsBusy) {
                if ($context) { $context.TimedOut = $true }
                try { $script:FontDownloadClient.CancelAsync() } catch { }
                Set-AppFontFallback 'Dastkhat download timed out after 25 seconds; network is not required for normal app use.'
            }
        })
        $script:FontDownloadTimeoutTimer = $timer
        $timer.Start()
        $client.add_DownloadFileCompleted({
            param($sender, $eventArgs)
            $context = $script:FontDownloadContext
            if (-not $context) { return }
            $context.DownloadError = $eventArgs.Error
            $context.WasCancelled = [bool]$eventArgs.Cancelled
            try {
                [void]$Window.Dispatcher.BeginInvoke([System.Windows.Threading.DispatcherPriority]::Background, $script:FontDownloadDispatcherAction)
            } catch {
                if (Test-Path -LiteralPath $context.Temporary) { Remove-Item -LiteralPath $context.Temporary -Force -ErrorAction SilentlyContinue }
                if ($script:FontDownloadTimeoutTimer) {
                    try { $script:FontDownloadTimeoutTimer.Stop() } catch { }
                    $script:FontDownloadTimeoutTimer = $null
                }
                if ($script:FontDownloadClient) {
                    try { $script:FontDownloadClient.Dispose() } catch { }
                    $script:FontDownloadClient = $null
                }
                $script:FontDownloadContext = $null
            }
        })
        $client.DownloadFileAsync([Uri]$url, $temporary)
        if ($script:FontStatus) {
            Set-UiTextBlockText $script:FontStatus 'Dastkhat v1.220 · دریافت در پس‌زمینه'
            $script:FontStatus.Foreground = $Window.Resources['AccentBrush']
        }
        Write-AppLog 'Dastkhat font download started asynchronously after first render; the UI remains available.'
    } catch {
        if ($script:FontDownloadTimeoutTimer) { $script:FontDownloadTimeoutTimer.Stop(); $script:FontDownloadTimeoutTimer = $null }
        if ($script:FontDownloadClient) { try { $script:FontDownloadClient.Dispose() } catch { }; $script:FontDownloadClient = $null }
        $script:FontDownloadContext = $null
        Set-AppFontFallback $_.Exception.Message
    }
}

try {
    Initialize-DastkhatFont
} catch {
    $script:UiFontFamilyReference = 'Segoe UI'
    $script:DastkhatFontReady = $false
    $script:DastkhatFontPending = $false
    $script:DastkhatFontWarning = $_.Exception.Message
}

# Persian/English mixed text handling.
# WPF alignment is flow-relative: under RightToLeft, Left is the start edge and renders on the visual right.
# Dastkhat is applied to every text-bearing control. RTL paragraphs isolate Latin runs,
# paths, identifiers, codes and numeric sequences with LRI/PDI to keep punctuation stable.
function Test-ContainsRtlScript([string]$Text) {
    return (-not [string]::IsNullOrEmpty($Text) -and $Text -match '[\u0590-\u08FF\uFB1D-\uFDFF\uFE70-\uFEFF]')
}

function ConvertTo-BidiSafeText([string]$Text) {
    if ([string]::IsNullOrEmpty($Text)) { return $Text }

    # Remove existing isolates first so repeated UI refreshes stay idempotent.
    $Text = $Text.Replace([string][char]0x2066, '').Replace([string][char]0x2069, '')
    $lri = [string][char]0x2066
    $pdi = [string][char]0x2069
    # Isolate complete LTR spans, including paired punctuation and multi-word phrases.
    $pattern = '(?<![A-Za-z0-9_])(?:https?://[^\s،؛,]+|"(?:[A-Za-z]:\\|\\\\)[^"]+"|(?:[A-Za-z]:\\|\\\\)[^\s،؛,]+|%[A-Za-z_][A-Za-z0-9_]*%|\{[0-9A-Fa-f-]{36}\}|\([A-Za-z0-9][A-Za-z0-9 \t._:/\\#%+@=&-]*\)|\[[A-Za-z0-9][A-Za-z0-9 \t._:/\\#%+@=&-]*\]|[/-]{1,2}[A-Za-z][A-Za-z0-9-]*|[+-]?[A-Za-z0-9][A-Za-z0-9_]*(?:(?:[ \t]+[A-Za-z0-9_]+)|(?:[ \t]*[._:/\\#%+@=&-][ \t]*[A-Za-z0-9_]+))*(?:[ \t]*%)?)(?![A-Za-z0-9_])'
    $evaluator = [System.Text.RegularExpressions.MatchEvaluator]{ param($match) return ($lri + $match.Value + $pdi) }.GetNewClosure()
    return [System.Text.RegularExpressions.Regex]::Replace($Text, $pattern, $evaluator)
}

function Set-UiTextBlockText([System.Windows.Controls.TextBlock]$Control, [string]$Text) {
    if (-not $Control) { return }
    $Text = ConvertTo-LocalizedRuntimeText $Text
    if (Test-ContainsRtlScript $Text) {
        $Control.FlowDirection = [System.Windows.FlowDirection]::RightToLeft
        $Control.Language = [System.Windows.Markup.XmlLanguage]::GetLanguage('fa-IR')
        if ($Control.TextAlignment -ne [System.Windows.TextAlignment]::Center) { $Control.TextAlignment = [System.Windows.TextAlignment]::Left }
        if ($Control.HorizontalAlignment -ne [System.Windows.HorizontalAlignment]::Center) { $Control.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Stretch }
        $Control.Text = ConvertTo-BidiSafeText $Text
    } else {
        $Control.FlowDirection = [System.Windows.FlowDirection]::LeftToRight
        $Control.Language = [System.Windows.Markup.XmlLanguage]::GetLanguage('en-US')
        if ($Control.TextAlignment -ne [System.Windows.TextAlignment]::Center) { $Control.TextAlignment = [System.Windows.TextAlignment]::Left }
        if ($Control.HorizontalAlignment -ne [System.Windows.HorizontalAlignment]::Center) { $Control.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Stretch }
        $Control.Text = $Text
    }
    if ($Window) { $Control.FontFamily = $Window.FontFamily }
}

function Set-UiContentText([System.Windows.Controls.ContentControl]$Control, [string]$Text) {
    if (-not $Control) { return }
    $Text = ConvertTo-LocalizedRuntimeText $Text
    if (Test-ContainsRtlScript $Text) {
        $Control.FlowDirection = [System.Windows.FlowDirection]::RightToLeft
        $Control.Language = [System.Windows.Markup.XmlLanguage]::GetLanguage('fa-IR')
        if ($Control.HorizontalContentAlignment -ne [System.Windows.HorizontalAlignment]::Center) { $Control.HorizontalContentAlignment = [System.Windows.HorizontalAlignment]::Left }
        $Control.Content = ConvertTo-BidiSafeText $Text
    } else {
        $Control.FlowDirection = [System.Windows.FlowDirection]::LeftToRight
        $Control.Language = [System.Windows.Markup.XmlLanguage]::GetLanguage('en-US')
        if ($Control.HorizontalContentAlignment -ne [System.Windows.HorizontalAlignment]::Center) { $Control.HorizontalContentAlignment = [System.Windows.HorizontalAlignment]::Left }
        $Control.Content = $Text
    }
    if ($Window) { $Control.FontFamily = $Window.FontFamily }
}

function Set-UiTextBoxDirection([System.Windows.Controls.TextBox]$Control, [string]$Text) {
    if (-not $Control) { return }
    if (Test-ContainsRtlScript $Text) {
        $Control.FlowDirection = [System.Windows.FlowDirection]::RightToLeft
        $Control.Language = [System.Windows.Markup.XmlLanguage]::GetLanguage('fa-IR')
        if ($Control.TextAlignment -ne [System.Windows.TextAlignment]::Center) { $Control.TextAlignment = [System.Windows.TextAlignment]::Left }
    } else {
        $Control.FlowDirection = [System.Windows.FlowDirection]::LeftToRight
        $Control.Language = [System.Windows.Markup.XmlLanguage]::GetLanguage('en-US')
        if ($Control.TextAlignment -ne [System.Windows.TextAlignment]::Center) { $Control.TextAlignment = [System.Windows.TextAlignment]::Left }
    }
    if ($Window) { $Control.FontFamily = $Window.FontFamily }
}

function Set-UiDiagnosticText([System.Windows.Controls.TextBox]$Control, [string]$Text) {
    if (-not $Control) { return }
    $Text = ConvertTo-LocalizedRuntimeText $Text
    # Diagnostic and hexadecimal content still uses the same Dastkhat family;
    # direction changes only, never the typeface.
    Set-UiTextBoxDirection $Control $Text
    if (Test-ContainsRtlScript $Text) {
        $Control.Text = ConvertTo-BidiSafeText $Text
    } else {
        $Control.Text = $Text
    }
}

function Apply-UiBidiToLogicalTree([object]$Root) {
    if ($null -eq $Root) { return }
    $pending = New-Object 'System.Collections.Generic.Stack[object]'
    $visited = New-Object 'System.Collections.Generic.HashSet[object]'
    $pending.Push($Root)
    while ($pending.Count -gt 0) {
        $node = $pending.Pop()
        if ($null -eq $node -or -not $visited.Add($node)) { continue }
        if ($node -is [System.Windows.FrameworkElement] -and [string]$node.Tag -eq 'IconGlyph') { continue }
        if (($node -is [System.Windows.Controls.Control] -or $node -is [System.Windows.Controls.TextBlock]) -and $Root -is [System.Windows.Controls.Control]) {
            $node.FontFamily = $Root.FontFamily
        }
        if ($node -is [System.Windows.Controls.TextBlock]) {
            Set-UiTextBlockText $node ([string]$node.Text)
        } elseif ($node -is [System.Windows.Controls.TextBox]) {
            Set-UiTextBoxDirection $node ([string]$node.Text)
        } elseif ($node -is [System.Windows.Controls.ContentControl] -and $node.Content -is [string]) {
            Set-UiContentText $node ([string]$node.Content)
        }

        # Every actionable control uses the standard hand cursor, including generated template visuals.
        if ($node -is [System.Windows.Controls.Primitives.ButtonBase] -or
            $node -is [System.Windows.Controls.ComboBox] -or
            $node -is [System.Windows.Controls.ComboBoxItem] -or
            $node -is [System.Windows.Controls.ListBoxItem] -or
            $node -is [System.Windows.Controls.TreeViewItem] -or
            $node -is [System.Windows.Controls.TabItem] -or
            $node -is [System.Windows.Controls.MenuItem]) {
            $node.Cursor = [System.Windows.Input.Cursors]::Hand
        }

        # WPF templates generate visual children that are not always exposed by the logical tree.
        try {
            foreach ($child in [System.Windows.LogicalTreeHelper]::GetChildren($node)) {
                if ($child -is [System.Windows.DependencyObject]) { $pending.Push($child) }
            }
        } catch { }
        try {
            if ($node -is [System.Windows.Media.Visual] -or $node -is [System.Windows.Media.Media3D.Visual3D]) {
                $visualCount = [System.Windows.Media.VisualTreeHelper]::GetChildrenCount($node)
                for ($visualIndex = 0; $visualIndex -lt $visualCount; $visualIndex++) {
                    $visualChild = [System.Windows.Media.VisualTreeHelper]::GetChild($node, $visualIndex)
                    if ($visualChild -is [System.Windows.DependencyObject]) { $pending.Push($visualChild) }
                }
            }
        } catch { }
    }
}

$NativeSource = @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Diagnostics;
using Microsoft.Win32;

namespace PCDisplaySwitchNative
{
    public sealed class DisplayItem
    {
        public string FriendlyName { get; set; }
        public string GdiName { get; set; }
        public string DeviceId { get; set; }
        public bool AttachedToDesktop { get; set; }
        public bool IsPrimary { get; set; }
        public bool DesktopSurfacePresent { get; set; }
        public uint AdapterStateFlags { get; set; }
        public uint MonitorStateFlags { get; set; }
        public string DisplayName { get; set; }
        public string Manufacturer { get; set; }
        public string ModelCode { get; set; }
        public int Width { get; set; }
        public int Height { get; set; }
        public int RefreshRate { get; set; }
        public string ModeText { get { return Width > 0 && Height > 0 ? Width + "x" + Height + (RefreshRate > 1 ? " @ " + RefreshRate + "Hz" : String.Empty) : String.Empty; } }
        public string ShortAdapterName
        {
            get
            {
                Match match = Regex.Match(GdiName ?? String.Empty, @"DISPLAY(\d+)", RegexOptions.IgnoreCase);
                return match.Success ? "Display " + match.Groups[1].Value : (GdiName ?? String.Empty);
            }
        }
        public string BestName { get { return String.IsNullOrWhiteSpace(DisplayName) ? FriendlyName : DisplayName; } }
        public override string ToString() { return BestName + "  |  " + ShortAdapterName + (AttachedToDesktop ? "  |  Active" : "  |  Inactive") + (IsPrimary ? "  |  Primary" : ""); }
    }

    public sealed class InputInfo
    {
        public bool Available { get; set; }
        public string DeviceName { get; set; }
        public string PhysicalDescription { get; set; }
        public string Capabilities { get; set; }
        public string Error { get; set; }
        public uint CurrentValue { get; set; }
        public bool CurrentValueAvailable { get; set; }
        public List<uint> SupportedValues { get; set; }
        public InputInfo() { SupportedValues = new List<uint>(); }
    }

    public sealed class WindowPlacementInfo
    {
        public long Handle { get; set; }
        public int ProcessId { get; set; }
        public string ProcessName { get; set; }
        public string WindowTitle { get; set; }
        public string ClassName { get; set; }
        public string MonitorDeviceName { get; set; }
        public int X { get; set; }
        public int Y { get; set; }
        public int Width { get; set; }
        public int Height { get; set; }
        public int ShowCommand { get; set; }
        public int Flags { get; set; }
    }

    public sealed class WindowMoveSummary
    {
        public int Examined { get; set; }
        public int Moved { get; set; }
        public int Failed { get; set; }
        public int SettingsWindowsFound { get; set; }
        public int SettingsWindowsOnTarget { get; set; }
        public List<string> Errors { get; set; }
        public WindowMoveSummary() { Errors = new List<string>(); }
    }

    public static class Native
    {
        private const uint DISPLAY_DEVICE_ATTACHED_TO_DESKTOP = 0x00000001;
        private const byte VCP_INPUT_SOURCE = 0x60;

        [DllImport("shell32.dll", PreserveSig = false)]
        private static extern void SetCurrentProcessExplicitAppUserModelID([MarshalAs(UnmanagedType.LPWStr)] string appId);

        public static bool TrySetAppUserModelId(string appId)
        {
            try { SetCurrentProcessExplicitAppUserModelID(appId); return true; } catch { return false; }
        }

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct DEVMODE
        {
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmDeviceName;
            public ushort dmSpecVersion; public ushort dmDriverVersion; public ushort dmSize; public ushort dmDriverExtra;
            public uint dmFields; public int dmPositionX; public int dmPositionY; public uint dmDisplayOrientation; public uint dmDisplayFixedOutput;
            public short dmColor; public short dmDuplex; public short dmYResolution; public short dmTTOption; public short dmCollate;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmFormName;
            public ushort dmLogPixels; public uint dmBitsPerPel; public uint dmPelsWidth; public uint dmPelsHeight; public uint dmDisplayFlags; public uint dmDisplayFrequency;
            public uint dmICMMethod; public uint dmICMIntent; public uint dmMediaType; public uint dmDitherType; public uint dmReserved1; public uint dmReserved2; public uint dmPanningWidth; public uint dmPanningHeight;
        }

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        private static extern bool EnumDisplaySettings(string deviceName, int modeNum, ref DEVMODE devMode);

        private static readonly Dictionary<string, string> MakerNames = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase)
        {
            { "ACI", "ASUS" }, { "AUS", "ASUS" }, { "ACR", "Acer" }, { "AOC", "AOC" }, { "AUO", "AU Optronics" }, { "BNQ", "BenQ" },
            { "BOE", "BOE" }, { "CMN", "Innolux" }, { "CMO", "Chi Mei" }, { "DEL", "Dell" }, { "EIZ", "EIZO" }, { "GBT", "Gigabyte" },
            { "GSM", "LG" }, { "HKC", "HKC" }, { "HIS", "Hisense" }, { "HPN", "HP" }, { "HWP", "HP" }, { "IVM", "Iiyama" },
            { "LEN", "Lenovo" }, { "LGD", "LG Display" }, { "MEI", "Panasonic" }, { "MSI", "MSI" }, { "NEC", "NEC" }, { "PHL", "Philips" },
            { "SAM", "Samsung" }, { "SDC", "Samsung Display" }, { "SHP", "Sharp" }, { "SNY", "Sony" }, { "TCL", "TCL" }, { "TSB", "Toshiba" },
            { "VSC", "ViewSonic" }, { "XMI", "Xiaomi" }
        };

        private static bool IsGenericMonitorName(string name)
        {
            if (String.IsNullOrWhiteSpace(name)) return true;
            return name.IndexOf("Generic", StringComparison.OrdinalIgnoreCase) >= 0 || name.IndexOf("PnP", StringComparison.OrdinalIgnoreCase) >= 0;
        }

        private static void ParseEdid(byte[] edid, out string name, out string manufacturer, out string productCode)
        {
            name = null; manufacturer = null; productCode = null;
            char c1 = (char)('A' - 1 + ((edid[8] >> 2) & 0x1F));
            char c2 = (char)('A' - 1 + (((edid[8] & 0x03) << 3) | (edid[9] >> 5)));
            char c3 = (char)('A' - 1 + (edid[9] & 0x1F));
            if (c1 >= 'A' && c1 <= 'Z' && c2 >= 'A' && c2 <= 'Z' && c3 >= 'A' && c3 <= 'Z') manufacturer = new String(new[] { c1, c2, c3 });
            productCode = (edid[10] | (edid[11] << 8)).ToString("X4");
            for (int offset = 54; offset <= 108; offset += 18)
            {
                if (edid[offset] == 0 && edid[offset + 1] == 0 && edid[offset + 2] == 0 && edid[offset + 3] == 0xFC)
                {
                    string raw = Encoding.ASCII.GetString(edid, offset + 5, 13);
                    int end = raw.IndexOf('\n');
                    if (end >= 0) raw = raw.Substring(0, end);
                    raw = raw.Trim();
                    if (raw.Length > 0) name = raw;
                }
            }
        }

        private static bool TryReadEdid(string deviceId, out string name, out string manufacturer, out string productCode)
        {
            name = null; manufacturer = null; productCode = null;
            try
            {
                string[] parts = (deviceId ?? String.Empty).Split('\\');
                if (parts.Length < 3 || !String.Equals(parts[0], "MONITOR", StringComparison.OrdinalIgnoreCase)) return false;
                string driver = parts[2] + (parts.Length > 3 ? "\\" + parts[3] : String.Empty);
                using (RegistryKey root = Registry.LocalMachine.OpenSubKey(@"SYSTEM\CurrentControlSet\Enum\DISPLAY\" + parts[1]))
                {
                    if (root == null) return false;
                    foreach (string instance in root.GetSubKeyNames())
                    {
                        using (RegistryKey key = root.OpenSubKey(instance))
                        {
                            if (key == null) continue;
                            string registeredDriver = key.GetValue("Driver") as string;
                            if (!String.Equals(registeredDriver, driver, StringComparison.OrdinalIgnoreCase)) continue;
                            using (RegistryKey parameters = key.OpenSubKey("Device Parameters"))
                            {
                                byte[] edid = parameters == null ? null : parameters.GetValue("EDID") as byte[];
                                if (edid == null || edid.Length < 128) return false;
                                ParseEdid(edid, out name, out manufacturer, out productCode);
                                return true;
                            }
                        }
                    }
                }
            }
            catch { }
            return false;
        }

        private static string BuildDisplayName(string deviceString, string edidName, string manufacturer, string productCode)
        {
            string maker = null;
            if (!String.IsNullOrEmpty(manufacturer) && !MakerNames.TryGetValue(manufacturer, out maker)) maker = manufacturer;
            if (!IsGenericMonitorName(edidName))
            {
                if (!String.IsNullOrEmpty(maker) && edidName.IndexOf(maker, StringComparison.OrdinalIgnoreCase) != 0 &&
                    (String.IsNullOrEmpty(manufacturer) || edidName.IndexOf(manufacturer, StringComparison.OrdinalIgnoreCase) != 0))
                    return maker + " " + edidName;
                return edidName;
            }
            if (!IsGenericMonitorName(deviceString)) return deviceString;
            if (!String.IsNullOrEmpty(maker)) return maker + " Monitor " + productCode;
            return "Generic monitor";
        }

        private static void ReadCurrentMode(string adapterName, out int width, out int height, out int refresh)
        {
            width = 0; height = 0; refresh = 0;
            try
            {
                DEVMODE mode = new DEVMODE();
                mode.dmSize = (ushort)Marshal.SizeOf(typeof(DEVMODE));
                if (EnumDisplaySettings(adapterName, -1, ref mode))
                {
                    width = (int)mode.dmPelsWidth; height = (int)mode.dmPelsHeight; refresh = (int)mode.dmDisplayFrequency;
                }
            }
            catch { }
        }

        [DllImport("user32.dll", SetLastError = true, EntryPoint = "RegisterHotKey")]
        private static extern bool RegisterHotKeyNative(IntPtr hWnd, int id, uint fsModifiers, uint vk);

        [DllImport("user32.dll", SetLastError = true, EntryPoint = "UnregisterHotKey")]
        private static extern bool UnregisterHotKeyNative(IntPtr hWnd, int id);

        public static bool RegisterApplicationHotKey(IntPtr hWnd, int id, uint modifiers, uint virtualKey)
        {
            const uint MOD_NOREPEAT = 0x4000;
            return RegisterHotKeyNative(hWnd, id, modifiers | MOD_NOREPEAT, virtualKey);
        }

        public static bool UnregisterApplicationHotKey(IntPtr hWnd, int id)
        {
            return UnregisterHotKeyNative(hWnd, id);
        }

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct DISPLAY_DEVICE
        {
            public int cb;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string DeviceName;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceString;
            public uint StateFlags;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceID;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceKey;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct RECT { public int Left, Top, Right, Bottom; }

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct MONITORINFOEX
        {
            public uint cbSize;
            public RECT rcMonitor;
            public RECT rcWork;
            public uint dwFlags;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string szDevice;
        }

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct PHYSICAL_MONITOR
        {
            public IntPtr hPhysicalMonitor;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string szPhysicalMonitorDescription;
        }

        private delegate bool MonitorEnumProc(IntPtr hMonitor, IntPtr hdcMonitor, ref RECT lprcMonitor, IntPtr dwData);

        [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern bool EnumDisplayDevices(string lpDevice, uint iDevNum, ref DISPLAY_DEVICE lpDisplayDevice, uint dwFlags);

        [DllImport("user32.dll", SetLastError = true)]
        private static extern bool EnumDisplayMonitors(IntPtr hdc, IntPtr lprcClip, MonitorEnumProc lpfnEnum, IntPtr dwData);

        [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern bool GetMonitorInfo(IntPtr hMonitor, ref MONITORINFOEX lpmi);

        [DllImport("user32.dll", SetLastError = true)]
        private static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);

        [DllImport("user32.dll", EntryPoint = "GetWindowLongPtrW", SetLastError = true)]
        private static extern IntPtr GetWindowLongPtr64(IntPtr hWnd, int nIndex);

        [DllImport("user32.dll", EntryPoint = "GetWindowLongW", SetLastError = true)]
        private static extern int GetWindowLong32(IntPtr hWnd, int nIndex);

        [DllImport("user32.dll", SetLastError = true)]
        private static extern bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int X, int Y, int cx, int cy, uint uFlags);

        [StructLayout(LayoutKind.Sequential)]
        private struct POINT { public int X, Y; }

        [StructLayout(LayoutKind.Sequential)]
        private struct WINDOWPLACEMENT
        {
            public int length;
            public int flags;
            public int showCmd;
            public POINT ptMinPosition;
            public POINT ptMaxPosition;
            public RECT rcNormalPosition;
        }

        private delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);

        [DllImport("user32.dll", SetLastError = true)]
        private static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);

        [DllImport("user32.dll", SetLastError = true)]
        private static extern bool IsWindow(IntPtr hWnd);

        [DllImport("user32.dll", SetLastError = true)]
        private static extern bool IsWindowVisible(IntPtr hWnd);

        [DllImport("user32.dll", SetLastError = true)]
        private static extern bool IsIconic(IntPtr hWnd);

        [DllImport("user32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
        private static extern int GetWindowText(IntPtr hWnd, StringBuilder lpString, int nMaxCount);

        [DllImport("user32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
        private static extern int GetWindowTextLength(IntPtr hWnd);

        [DllImport("user32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
        private static extern int GetClassName(IntPtr hWnd, StringBuilder lpClassName, int nMaxCount);

        [DllImport("user32.dll", SetLastError = true)]
        private static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);

        [DllImport("user32.dll", SetLastError = true)]
        private static extern bool GetWindowPlacement(IntPtr hWnd, ref WINDOWPLACEMENT lpwndpl);

        [DllImport("user32.dll", SetLastError = true)]
        private static extern bool SetWindowPlacement(IntPtr hWnd, [In] ref WINDOWPLACEMENT lpwndpl);

        [DllImport("user32.dll", SetLastError = true)]
        private static extern IntPtr MonitorFromWindow(IntPtr hwnd, uint dwFlags);

        [DllImport("dxva2.dll", SetLastError = true)]
        private static extern bool GetNumberOfPhysicalMonitorsFromHMONITOR(IntPtr hMonitor, out uint pdwNumberOfPhysicalMonitors);

        [DllImport("dxva2.dll", SetLastError = true)]
        private static extern bool GetPhysicalMonitorsFromHMONITOR(IntPtr hMonitor, uint dwPhysicalMonitorArraySize, [Out] PHYSICAL_MONITOR[] pPhysicalMonitorArray);

        [DllImport("dxva2.dll", SetLastError = true)]
        private static extern bool DestroyPhysicalMonitors(uint dwPhysicalMonitorArraySize, [In] PHYSICAL_MONITOR[] pPhysicalMonitorArray);

        [DllImport("dxva2.dll", SetLastError = true, CharSet = CharSet.Ansi)]
        private static extern bool GetCapabilitiesStringLength(IntPtr hMonitor, out uint pdwCapabilitiesStringLengthInCharacters);

        [DllImport("dxva2.dll", SetLastError = true, CharSet = CharSet.Ansi)]
        private static extern bool CapabilitiesRequestAndCapabilitiesReply(IntPtr hMonitor, StringBuilder pszCapabilitiesString, uint dwCapabilitiesStringLength);

        [DllImport("dxva2.dll", SetLastError = true)]
        private static extern bool GetVCPFeatureAndVCPFeatureReply(IntPtr hMonitor, byte bVCPCode, out uint pvct, out uint pdwCurrentValue, out uint pdwMaximumValue);


        public static List<DisplayItem> EnumerateDisplays()
        {
            var result = new List<DisplayItem>();
            for (uint i = 0; i < 32; i++)
            {
                var adapter = new DISPLAY_DEVICE();
                adapter.cb = Marshal.SizeOf(typeof(DISPLAY_DEVICE));
                if (!EnumDisplayDevices(null, i, ref adapter, 0)) break;
                if (String.IsNullOrWhiteSpace(adapter.DeviceName)) continue;

                // EnumDisplayDevices(NULL, index) returns the desktop display adapter/view.
                // Microsoft documents DISPLAY_DEVICE_ATTACHED_TO_DESKTOP on this record as
                // the authoritative membership flag. The nested monitor record is for physical
                // monitor identity and must not be used for desktop attachment state.
                bool adapterAttached = (adapter.StateFlags & DISPLAY_DEVICE_ATTACHED_TO_DESKTOP) != 0;
                bool isPrimary = false;
                IntPtr primaryHandle = FindMonitorHandle(adapter.DeviceName.Trim());
                bool desktopSurfacePresent = primaryHandle != IntPtr.Zero;
                if (primaryHandle != IntPtr.Zero)
                {
                    var primaryInfo = new MONITORINFOEX();
                    primaryInfo.cbSize = (uint)Marshal.SizeOf(typeof(MONITORINFOEX));
                    isPrimary = GetMonitorInfo(primaryHandle, ref primaryInfo) && (primaryInfo.dwFlags & 0x00000001) != 0;
                }
                // Require both the adapter's attached flag and a real HMONITOR on the current
                // desktop. This avoids treating a stale/renumbered monitor child record as active.
                bool attachedToDesktop = adapterAttached && desktopSurfacePresent;

                for (uint j = 0; j < 16; j++)
                {
                    var monitor = new DISPLAY_DEVICE();
                    monitor.cb = Marshal.SizeOf(typeof(DISPLAY_DEVICE));
                    if (!EnumDisplayDevices(adapter.DeviceName, j, ref monitor, 0)) break;
                    if (String.IsNullOrWhiteSpace(monitor.DeviceString)) continue;
                    if ((monitor.StateFlags & 0x00000008) != 0) continue; // Mirroring driver.
                    string edidName, edidMaker, edidCode;
                    TryReadEdid((monitor.DeviceID ?? String.Empty).Trim(), out edidName, out edidMaker, out edidCode);
                    int modeWidth = 0, modeHeight = 0, modeRefresh = 0;
                    if (attachedToDesktop) ReadCurrentMode(adapter.DeviceName.Trim(), out modeWidth, out modeHeight, out modeRefresh);
                    result.Add(new DisplayItem {
                        DisplayName = BuildDisplayName(monitor.DeviceString.Trim(), edidName, edidMaker, edidCode),
                        Manufacturer = edidMaker,
                        ModelCode = edidCode,
                        Width = modeWidth, Height = modeHeight, RefreshRate = modeRefresh,
                        FriendlyName = monitor.DeviceString.Trim(),
                        GdiName = adapter.DeviceName.Trim(),
                        DeviceId = (monitor.DeviceID ?? String.Empty).Trim(),
                        // Attachment comes from the parent GDI display adapter record plus a
                        // current HMONITOR. The nested record supplies the physical monitor ID.
                        AttachedToDesktop = attachedToDesktop,
                        IsPrimary = isPrimary,
                        DesktopSurfacePresent = desktopSurfacePresent,
                        AdapterStateFlags = adapter.StateFlags,
                        MonitorStateFlags = monitor.StateFlags
                    });
                }

            }
            return result;
        }

        private static IntPtr FindMonitorHandle(string deviceName)
        {
            IntPtr found = IntPtr.Zero;
            MonitorEnumProc callback = delegate(IntPtr hMonitor, IntPtr hdc, ref RECT rect, IntPtr data)
            {
                var info = new MONITORINFOEX();
                info.cbSize = (uint)Marshal.SizeOf(typeof(MONITORINFOEX));
                if (GetMonitorInfo(hMonitor, ref info) && String.Equals(info.szDevice, deviceName, StringComparison.OrdinalIgnoreCase))
                {
                    found = hMonitor;
                    return false;
                }
                return true;
            };
            EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero, callback, IntPtr.Zero);
            GC.KeepAlive(callback);
            return found;
        }

        public static bool CenterWindowOnDisplay(IntPtr hWnd, string deviceName)
        {
            IntPtr hMonitor = FindMonitorHandle(deviceName);
            if (hMonitor == IntPtr.Zero || hWnd == IntPtr.Zero) return false;

            var monitorInfo = new MONITORINFOEX();
            monitorInfo.cbSize = (uint)Marshal.SizeOf(typeof(MONITORINFOEX));
            if (!GetMonitorInfo(hMonitor, ref monitorInfo)) return false;

            RECT windowRect;
            if (!GetWindowRect(hWnd, out windowRect)) return false;

            int width = windowRect.Right - windowRect.Left;
            int height = windowRect.Bottom - windowRect.Top;
            int monitorWidth = monitorInfo.rcWork.Right - monitorInfo.rcWork.Left;
            int monitorHeight = monitorInfo.rcWork.Bottom - monitorInfo.rcWork.Top;
            int x = monitorInfo.rcWork.Left + Math.Max(0, (monitorWidth - width) / 2);
            int y = monitorInfo.rcWork.Top + Math.Max(0, (monitorHeight - height) / 2);

            const uint SWP_NOSIZE = 0x0001;
            const uint SWP_NOZORDER = 0x0004;
            return SetWindowPos(hWnd, IntPtr.Zero, x, y, 0, 0, SWP_NOSIZE | SWP_NOZORDER);
        }

        private const uint MONITOR_DEFAULTTONEAREST = 0x00000002;
        private static readonly int CurrentProcessId = Process.GetCurrentProcess().Id;

        private static string GetWindowClassName(IntPtr hWnd)
        {
            var buffer = new StringBuilder(256);
            int length = GetClassName(hWnd, buffer, buffer.Capacity);
            return length > 0 ? buffer.ToString() : String.Empty;
        }

        private static string GetWindowTitle(IntPtr hWnd)
        {
            int length = GetWindowTextLength(hWnd);
            if (length <= 0) return String.Empty;
            var buffer = new StringBuilder(Math.Min(length + 1, 2048));
            GetWindowText(hWnd, buffer, buffer.Capacity);
            return buffer.ToString();
        }

        private static string GetProcessNameForWindow(IntPtr hWnd, out int processId)
        {
            uint pid;
            GetWindowThreadProcessId(hWnd, out pid);
            processId = unchecked((int)pid);
            if (pid == 0) return String.Empty;
            try
            {
                using (Process process = Process.GetProcessById((int)pid)) return process.ProcessName;
            }
            catch { return String.Empty; }
        }

        private static bool IsSettingsWindow(string processName, string className, string title)
        {
            if (String.Equals(processName, "SystemSettings", StringComparison.OrdinalIgnoreCase)) return true;
            // On current Windows builds, Settings can be hosted by ApplicationFrameHost.
            // Do not rely only on the localized top-level title: it can be empty during activation.
            if (String.Equals(className, "ApplicationFrameWindow", StringComparison.OrdinalIgnoreCase) &&
                String.Equals(processName, "ApplicationFrameHost", StringComparison.OrdinalIgnoreCase)) return true;
            if (!String.Equals(className, "ApplicationFrameWindow", StringComparison.OrdinalIgnoreCase)) return false;
            return title.IndexOf("Settings", StringComparison.OrdinalIgnoreCase) >= 0 ||
                title.IndexOf("Display", StringComparison.OrdinalIgnoreCase) >= 0 ||
                title.IndexOf("تنظیمات", StringComparison.OrdinalIgnoreCase) >= 0 ||
                title.IndexOf("نمایشگر", StringComparison.OrdinalIgnoreCase) >= 0;
        }

        private static bool IsExcludedWindowClass(string className)
        {
            string[] excluded = new string[] {
                "Progman", "WorkerW", "Shell_TrayWnd", "Shell_SecondaryTrayWnd",
                "NotifyIconOverflowWindow", "tooltips_class32", "#32768",
                "IME", "MSCTFIME UI", "SysShadow", "DV2ControlHost"
            };
            foreach (string value in excluded)
                if (String.Equals(className, value, StringComparison.OrdinalIgnoreCase)) return true;
            return false;
        }

        private static bool TryGetWindowIdentity(IntPtr hWnd, out int processId, out string processName, out string className, out string title, out bool isSettings)
        {
            processName = GetProcessNameForWindow(hWnd, out processId);
            className = GetWindowClassName(hWnd);
            title = GetWindowTitle(hWnd);
            isSettings = IsSettingsWindow(processName, className, title);
            if (hWnd == IntPtr.Zero || !IsWindow(hWnd) || !IsWindowVisible(hWnd)) return false;
            if (IsExcludedWindowClass(className)) return false;
            if (processId == CurrentProcessId) return false; // Keep PCDisplaySwitch itself on نمایشگر دوم Windows.
            if (String.IsNullOrWhiteSpace(title) && !isSettings) return false;
            return true;
        }

        private static bool TryGetWindowPlacement(IntPtr hWnd, out WINDOWPLACEMENT placement)
        {
            placement = new WINDOWPLACEMENT();
            placement.length = Marshal.SizeOf(typeof(WINDOWPLACEMENT));
            return GetWindowPlacement(hWnd, ref placement);
        }

        private static bool TryGetMonitorInfoForHandle(IntPtr hMonitor, out MONITORINFOEX info)
        {
            info = new MONITORINFOEX();
            info.cbSize = (uint)Marshal.SizeOf(typeof(MONITORINFOEX));
            return hMonitor != IntPtr.Zero && GetMonitorInfo(hMonitor, ref info);
        }

        private const int SW_SHOWNORMAL = 1;
        private const int SW_SHOWMINIMIZED = 2;
        private const int SW_SHOWMAXIMIZED = 3;
        private const int SW_SHOWMINNOACTIVE = 7;
        private const int SW_RESTORE = 9;
        private const uint SWP_NOZORDER = 0x0004;
        private const uint SWP_NOACTIVATE = 0x0010;
        private const uint SWP_NOOWNERZORDER = 0x0200;
        private const int GWL_EXSTYLE = -20;
        private const long WS_EX_TOOLWINDOW = 0x00000080L;

        private static int Clamp(int value, int minimum, int maximum)
        {
            if (maximum < minimum) return minimum;
            return Math.Max(minimum, Math.Min(maximum, value));
        }

        private static bool IsToolWindow(IntPtr hWnd)
        {
            long extendedStyle = IntPtr.Size == 8
                ? GetWindowLongPtr64(hWnd, GWL_EXSTYLE).ToInt64()
                : (long)GetWindowLong32(hWnd, GWL_EXSTYLE);
            return (extendedStyle & WS_EX_TOOLWINDOW) != 0;
        }

        // For regular top-level windows, WINDOWPLACEMENT uses workspace coordinates.
        // WS_EX_TOOLWINDOW windows use screen coordinates, so they must not receive the taskbar offset.
        private static RECT PlacementRectToScreen(RECT placementRect, MONITORINFOEX monitorInfo, bool isToolWindow)
        {
            if (isToolWindow) return placementRect;
            int xOffset = monitorInfo.rcWork.Left - monitorInfo.rcMonitor.Left;
            int yOffset = monitorInfo.rcWork.Top - monitorInfo.rcMonitor.Top;
            placementRect.Left += xOffset;
            placementRect.Right += xOffset;
            placementRect.Top += yOffset;
            placementRect.Bottom += yOffset;
            return placementRect;
        }

        private static RECT ScreenRectToPlacement(RECT screenRect, MONITORINFOEX monitorInfo, bool isToolWindow)
        {
            if (isToolWindow) return screenRect;
            int xOffset = monitorInfo.rcWork.Left - monitorInfo.rcMonitor.Left;
            int yOffset = monitorInfo.rcWork.Top - monitorInfo.rcMonitor.Top;
            screenRect.Left -= xOffset;
            screenRect.Right -= xOffset;
            screenRect.Top -= yOffset;
            screenRect.Bottom -= yOffset;
            return screenRect;
        }

        private static RECT GetWindowScreenRect(IntPtr hWnd, WINDOWPLACEMENT placement, MONITORINFOEX monitorInfo, bool isToolWindow)
        {
            RECT screenRect;
            if (placement.showCmd == SW_SHOWNORMAL && !IsIconic(hWnd) && GetWindowRect(hWnd, out screenRect))
                return screenRect;
            return PlacementRectToScreen(placement.rcNormalPosition, monitorInfo, isToolWindow);
        }

        private static bool SetWindowNormalRect(ref WINDOWPLACEMENT placement, RECT placementRect)
        {
            placement.rcNormalPosition = placementRect;
            placement.length = Marshal.SizeOf(typeof(WINDOWPLACEMENT));
            return true;
        }

        private static bool ApplyPlacementPreservingShowState(IntPtr hWnd, ref WINDOWPLACEMENT placement, int originalShowCommand)
        {
            placement.length = Marshal.SizeOf(typeof(WINDOWPLACEMENT));
            if (originalShowCommand == SW_SHOWMAXIMIZED)
            {
                // Move the restored rectangle first, then maximize on the destination monitor.
                placement.showCmd = SW_RESTORE;
                if (!SetWindowPlacement(hWnd, ref placement)) return false;
                placement.showCmd = SW_SHOWMAXIMIZED;
                return SetWindowPlacement(hWnd, ref placement);
            }
            if (originalShowCommand == SW_SHOWMINIMIZED)
            {
                // Update the restore rectangle without activating a minimized window.
                placement.showCmd = SW_SHOWMINNOACTIVE;
                return SetWindowPlacement(hWnd, ref placement);
            }
            placement.showCmd = SW_SHOWNORMAL;
            return SetWindowPlacement(hWnd, ref placement);
        }

        private static bool ApplySettingsWindowPosition(IntPtr hWnd, ref WINDOWPLACEMENT placement,
            RECT targetScreenRect, RECT targetPlacementRect, string targetDeviceName)
        {
            // Settings is a packaged/UWP-hosted window on some Windows builds. SetWindowPlacement
            // can be accepted while the frame retains its old visible bounds. For a normal visible
            // Settings frame, use SetWindowPos with screen coordinates and no activation/z-order change.
            if (placement.showCmd == SW_SHOWNORMAL && !IsIconic(hWnd))
            {
                int width = targetScreenRect.Right - targetScreenRect.Left;
                int height = targetScreenRect.Bottom - targetScreenRect.Top;
                bool moved = SetWindowPos(hWnd, IntPtr.Zero, targetScreenRect.Left, targetScreenRect.Top,
                    width, height, SWP_NOZORDER | SWP_NOACTIVATE | SWP_NOOWNERZORDER);
                if (moved)
                {
                    System.Threading.Thread.Sleep(60);
                    IntPtr movedMonitor = MonitorFromWindow(hWnd, MONITOR_DEFAULTTONEAREST);
                    MONITORINFOEX movedInfo;
                    if (TryGetMonitorInfoForHandle(movedMonitor, out movedInfo) &&
                        String.Equals(movedInfo.szDevice, targetDeviceName, StringComparison.OrdinalIgnoreCase))
                        return true;
                }
            }

            // If SetWindowPos was rejected or the immediate read-back did not land on the target,
            // retry through WINDOWPLACEMENT. Maximized/minimized frames also use this path so their
            // restore rectangle is updated without changing their show state.
            SetWindowNormalRect(ref placement, targetPlacementRect);
            return ApplyPlacementPreservingShowState(hWnd, ref placement, placement.showCmd);
        }

        public static List<WindowPlacementInfo> CaptureUserWindowPlacements()
        {
            var result = new List<WindowPlacementInfo>();
            EnumWindowsProc callback = delegate(IntPtr hWnd, IntPtr data)
            {
                try
                {
                    int processId; string processName, className, title; bool isSettings;
                    if (!TryGetWindowIdentity(hWnd, out processId, out processName, out className, out title, out isSettings)) return true;
                    WINDOWPLACEMENT placement;
                    if (!TryGetWindowPlacement(hWnd, out placement)) return true;
                    IntPtr monitor = MonitorFromWindow(hWnd, MONITOR_DEFAULTTONEAREST);
                    MONITORINFOEX monitorInfo;
                    if (!TryGetMonitorInfoForHandle(monitor, out monitorInfo)) return true;
                    bool isToolWindow = IsToolWindow(hWnd);
                    RECT screenRect = GetWindowScreenRect(hWnd, placement, monitorInfo, isToolWindow);
                    int width = screenRect.Right - screenRect.Left;
                    int height = screenRect.Bottom - screenRect.Top;
                    if (width < 80 || height < 60) return true;
                    result.Add(new WindowPlacementInfo {
                        Handle = hWnd.ToInt64(), ProcessId = processId, ProcessName = processName,
                        WindowTitle = title, ClassName = className, MonitorDeviceName = monitorInfo.szDevice,
                        X = screenRect.Left, Y = screenRect.Top, Width = width, Height = height,
                        ShowCommand = placement.showCmd, Flags = placement.flags
                    });
                }
                catch { }
                return true;
            };
            EnumWindows(callback, IntPtr.Zero);
            GC.KeepAlive(callback);
            return result;
        }

        public static WindowMoveSummary MoveVisibleWindowsToDisplay(string targetDeviceName)
        {
            var summary = new WindowMoveSummary();
            IntPtr targetMonitor = FindMonitorHandle(targetDeviceName);
            MONITORINFOEX targetInfo;
            if (!TryGetMonitorInfoForHandle(targetMonitor, out targetInfo))
                throw new InvalidOperationException("Target monitor is not available for window placement: " + targetDeviceName);

            EnumWindowsProc callback = delegate(IntPtr hWnd, IntPtr data)
            {
                try
                {
                    int processId; string processName, className, title; bool isSettings;
                    if (!TryGetWindowIdentity(hWnd, out processId, out processName, out className, out title, out isSettings)) return true;
                    summary.Examined++;
                    if (isSettings) summary.SettingsWindowsFound++;

                    WINDOWPLACEMENT placement;
                    if (!TryGetWindowPlacement(hWnd, out placement))
                    {
                        summary.Failed++;
                        summary.Errors.Add("GetWindowPlacement failed: " + processName + " | " + className + " | " + title);
                        return true;
                    }

                    IntPtr sourceMonitor = MonitorFromWindow(hWnd, MONITOR_DEFAULTTONEAREST);
                    MONITORINFOEX sourceInfo;
                    bool sourceKnown = TryGetMonitorInfoForHandle(sourceMonitor, out sourceInfo);
                    bool alreadyTarget = sourceKnown && String.Equals(sourceInfo.szDevice, targetInfo.szDevice, StringComparison.OrdinalIgnoreCase);
                    if (alreadyTarget)
                    {
                        if (isSettings) summary.SettingsWindowsOnTarget++;
                        return true;
                    }

                    bool isToolWindow = IsToolWindow(hWnd);
                    RECT oldScreenRect = sourceKnown
                        ? GetWindowScreenRect(hWnd, placement, sourceInfo, isToolWindow)
                        : placement.rcNormalPosition;
                    int width = oldScreenRect.Right - oldScreenRect.Left;
                    int height = oldScreenRect.Bottom - oldScreenRect.Top;
                    if (width < 80 || height < 60) return true;

                    int targetWidth = targetInfo.rcWork.Right - targetInfo.rcWork.Left;
                    int targetHeight = targetInfo.rcWork.Bottom - targetInfo.rcWork.Top;
                    width = Math.Min(width, Math.Max(320, targetWidth));
                    height = Math.Min(height, Math.Max(240, targetHeight));
                    int screenX, screenY;

                    // Windows Settings and ApplicationFrameHost-backed UWP frames are centered on نمایشگر دوم Windows.
                    if (isSettings || !sourceKnown)
                    {
                        screenX = targetInfo.rcWork.Left + Math.Max(0, (targetWidth - width) / 2);
                        screenY = targetInfo.rcWork.Top + Math.Max(0, (targetHeight - height) / 2);
                    }
                    else
                    {
                        int sourceWidth = Math.Max(1, sourceInfo.rcWork.Right - sourceInfo.rcWork.Left);
                        int sourceHeight = Math.Max(1, sourceInfo.rcWork.Bottom - sourceInfo.rcWork.Top);
                        double relativeX = (oldScreenRect.Left - sourceInfo.rcWork.Left) / (double)sourceWidth;
                        double relativeY = (oldScreenRect.Top - sourceInfo.rcWork.Top) / (double)sourceHeight;
                        screenX = targetInfo.rcWork.Left + (int)Math.Round(relativeX * targetWidth);
                        screenY = targetInfo.rcWork.Top + (int)Math.Round(relativeY * targetHeight);
                    }
                    screenX = Clamp(screenX, targetInfo.rcWork.Left, targetInfo.rcWork.Right - width);
                    screenY = Clamp(screenY, targetInfo.rcWork.Top, targetInfo.rcWork.Bottom - height);
                    RECT targetScreenRect = new RECT { Left = screenX, Top = screenY, Right = screenX + width, Bottom = screenY + height };
                    RECT targetPlacementRect = ScreenRectToPlacement(targetScreenRect, targetInfo, isToolWindow);
                    int originalShowCommand = placement.showCmd;
                    bool placementApplied;
                    if (isSettings)
                    {
                        placementApplied = ApplySettingsWindowPosition(hWnd, ref placement, targetScreenRect, targetPlacementRect, targetInfo.szDevice);
                    }
                    else
                    {
                        SetWindowNormalRect(ref placement, targetPlacementRect);
                        placementApplied = ApplyPlacementPreservingShowState(hWnd, ref placement, originalShowCommand);
                    }

                    if (placementApplied)
                    {
                        WINDOWPLACEMENT verify;
                        bool onTarget = TryGetWindowPlacement(hWnd, out verify);
                        if (onTarget)
                        {
                            IntPtr verifiedMonitor = MonitorFromWindow(hWnd, MONITOR_DEFAULTTONEAREST);
                            MONITORINFOEX verifiedInfo;
                            onTarget = TryGetMonitorInfoForHandle(verifiedMonitor, out verifiedInfo) &&
                                String.Equals(verifiedInfo.szDevice, targetInfo.szDevice, StringComparison.OrdinalIgnoreCase);
                        }
                        if (onTarget)
                        {
                            summary.Moved++;
                            if (isSettings) summary.SettingsWindowsOnTarget++;
                        }
                        else
                        {
                            summary.Failed++;
                            summary.Errors.Add("Window placement was not on target after read-back: " + processName + " | " + className + " | " + title);
                        }
                    }
                    else
                    {
                        summary.Failed++;
                        summary.Errors.Add("SetWindowPlacement failed (Win32 " + Marshal.GetLastWin32Error() + "): " + processName + " | " + className + " | " + title);
                    }
                }
                catch (Exception ex)
                {
                    summary.Failed++;
                    if (summary.Errors.Count < 20) summary.Errors.Add("Window move exception: " + ex.Message);
                }
                return true;
            };
            EnumWindows(callback, IntPtr.Zero);
            GC.KeepAlive(callback);
            return summary;
        }

        private static bool WindowMatchesIdentity(IntPtr hWnd, int expectedProcessId, string expectedProcessName, string expectedClassName, string expectedTitle)
        {
            if (!IsWindow(hWnd)) return false;
            int processId; string processName, className, title; bool isSettings;
            if (!TryGetWindowIdentity(hWnd, out processId, out processName, out className, out title, out isSettings)) return false;
            if (!String.IsNullOrWhiteSpace(expectedClassName) && !String.Equals(className, expectedClassName, StringComparison.OrdinalIgnoreCase)) return false;
            if (expectedProcessId > 0 && processId == expectedProcessId)
            {
                if (!String.IsNullOrWhiteSpace(expectedProcessName) && !String.Equals(processName, expectedProcessName, StringComparison.OrdinalIgnoreCase)) return false;
                if (!String.IsNullOrWhiteSpace(expectedTitle) && !String.Equals(title, expectedTitle, StringComparison.OrdinalIgnoreCase)) return false;
                return true;
            }
            if (!String.IsNullOrWhiteSpace(expectedProcessName) && !String.Equals(processName, expectedProcessName, StringComparison.OrdinalIgnoreCase)) return false;
            if (!String.IsNullOrWhiteSpace(expectedTitle) && !String.Equals(title, expectedTitle, StringComparison.OrdinalIgnoreCase)) return false;
            return true;
        }

        public static bool RestoreUserWindowPlacement(long handle, int processId, string processName, string className, string title,
            string monitorDeviceName, int x, int y, int width, int height, int showCommand, int flags)
        {
            IntPtr hWnd = new IntPtr(handle);
            if (!WindowMatchesIdentity(hWnd, processId, processName, className, title))
            {
                hWnd = IntPtr.Zero;
                EnumWindowsProc callback = delegate(IntPtr candidate, IntPtr data)
                {
                    if (WindowMatchesIdentity(candidate, processId, processName, className, title))
                    {
                        hWnd = candidate;
                        return false;
                    }
                    return true;
                };
                EnumWindows(callback, IntPtr.Zero);
                GC.KeepAlive(callback);
            }
            if (hWnd == IntPtr.Zero || width < 80 || height < 60) return false;

            IntPtr restoreMonitor = FindMonitorHandle(monitorDeviceName);
            MONITORINFOEX restoreInfo;
            if (!TryGetMonitorInfoForHandle(restoreMonitor, out restoreInfo)) return false;

            WINDOWPLACEMENT placement;
            if (!TryGetWindowPlacement(hWnd, out placement)) return false;
            RECT savedScreenRect = new RECT { Left = x, Top = y, Right = x + width, Bottom = y + height };
            RECT restoreWorkspaceRect = ScreenRectToPlacement(savedScreenRect, restoreInfo, IsToolWindow(hWnd));
            int currentShowCommand = placement.showCmd;
            placement.flags = flags;
            SetWindowNormalRect(ref placement, restoreWorkspaceRect);
            return ApplyPlacementPreservingShowState(hWnd, ref placement, showCommand > 0 ? showCommand : currentShowCommand);
        }

        private static List<uint> ParseInputValues(string capabilities)
        {
            var values = new List<uint>();
            if (String.IsNullOrEmpty(capabilities)) return values;
            var match = Regex.Match(capabilities, @"(?i)(?:^|[\s(])60\s*\(([^)]*)\)");
            if (!match.Success) return values;
            foreach (Match valueMatch in Regex.Matches(match.Groups[1].Value, @"(?i)\b[0-9a-f]{2}\b"))
            {
                uint parsed;
                if (UInt32.TryParse(valueMatch.Value, System.Globalization.NumberStyles.HexNumber, null, out parsed) && !values.Contains(parsed))
                    values.Add(parsed);
            }
            return values;
        }

        public static InputInfo ReadInputInfo(string deviceName)
        {
            var info = new InputInfo { DeviceName = deviceName, Error = "Monitor not found or not active." };
            IntPtr hMonitor = FindMonitorHandle(deviceName);
            if (hMonitor == IntPtr.Zero) return info;

            uint count;
            if (!GetNumberOfPhysicalMonitorsFromHMONITOR(hMonitor, out count) || count == 0)
            {
                info.Error = "Windows did not expose a physical monitor handle. Check DDC/CI and the video cable.";
                return info;
            }

            var physical = new PHYSICAL_MONITOR[count];
            if (!GetPhysicalMonitorsFromHMONITOR(hMonitor, count, physical))
            {
                info.Error = "Could not open the physical monitor handle. Win32 error: " + Marshal.GetLastWin32Error();
                return info;
            }

            try
            {
                foreach (var item in physical)
                {
                    info.PhysicalDescription = item.szPhysicalMonitorDescription;
                    uint length;
                    if (GetCapabilitiesStringLength(item.hPhysicalMonitor, out length) && length > 0 && length < 65536)
                    {
                        var buffer = new StringBuilder((int)length + 2);
                        if (CapabilitiesRequestAndCapabilitiesReply(item.hPhysicalMonitor, buffer, length))
                            info.Capabilities = buffer.ToString();
                    }

                    info.SupportedValues = ParseInputValues(info.Capabilities);
                    uint type, current, maximum;
                    if (GetVCPFeatureAndVCPFeatureReply(item.hPhysicalMonitor, VCP_INPUT_SOURCE, out type, out current, out maximum))
                    {
                        info.CurrentValue = current;
                        info.CurrentValueAvailable = true;
                    }
                    if (info.SupportedValues.Count > 0 || info.CurrentValueAvailable)
                    {
                        info.Available = true;
                        info.Error = String.Empty;
                        return info;
                    }
                }
                info.Error = "VCP 0x60 capabilities and current value could not be read on this connection.";
                return info;
            }
            finally
            {
                DestroyPhysicalMonitors(count, physical);
            }
        }
    }
}
'@

try {
    if (-not ('PCDisplaySwitchNative.Native' -as [type])) {
        Add-Type -TypeDefinition $NativeSource -Language CSharp -ErrorAction Stop
    }
    $script:StartupMetrics.NativeReadyMs = $script:StartupStopwatch.ElapsedMilliseconds
    [void][PCDisplaySwitchNative.Native]::TrySetAppUserModelId('HyperSentryLabs.PCDisplaySwitch')
} catch {
    try {
        $earlyDialog = New-Object System.Windows.Window
        $earlyDialog.Title = (ConvertTo-LocalizedRuntimeText 'PCDisplaySwitch · خطای راه‌اندازی')
        $earlyDialog.FontFamily = [System.Windows.Media.FontFamily]::new($script:UiFontFamilyReference)
        $earlyDialog.FlowDirection = [System.Windows.FlowDirection]::RightToLeft
        $earlyDialog.Width = 560; $earlyDialog.SizeToContent = [System.Windows.SizeToContent]::Height
        $earlyDialog.WindowStartupLocation = [System.Windows.WindowStartupLocation]::CenterScreen
        $earlyDialog.WindowStyle = [System.Windows.WindowStyle]::None; $earlyDialog.ResizeMode = [System.Windows.ResizeMode]::NoResize
        $earlyDialog.Background = [System.Windows.Media.Brushes]::Transparent; $earlyDialog.AllowsTransparency = $true
        $earlyRoot = New-Object System.Windows.Controls.Border
        $earlyRoot.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#152238')
        $earlyRoot.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#D65D70')
        $earlyRoot.BorderThickness = [System.Windows.Thickness]::new(1); $earlyRoot.CornerRadius = [System.Windows.CornerRadius]::new(16); $earlyRoot.Padding = [System.Windows.Thickness]::new(24)
        $earlyStack = New-Object System.Windows.Controls.StackPanel
        $earlyTitle = New-Object System.Windows.Controls.TextBlock
        Set-UiTextBlockText $earlyTitle 'PCDisplaySwitch راه‌اندازی نشد'; $earlyTitle.FontSize = 18; $earlyTitle.FontWeight = 'SemiBold'; $earlyTitle.Foreground = [System.Windows.Media.Brushes]::White
        $earlyBody = New-Object System.Windows.Controls.TextBlock
        Set-UiTextBlockText $earlyBody ('موتور ارتباط با نمایشگرهای Windows مقداردهی نشد.' + [Environment]::NewLine + [Environment]::NewLine + $_.Exception.Message)
        $earlyBody.TextWrapping = 'Wrap'; $earlyBody.Margin = [System.Windows.Thickness]::new(0,12,0,20); $earlyBody.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#B7C7DC')
        $earlyButton = New-Object System.Windows.Controls.Button
        Set-UiContentText $earlyButton 'بستن'; $earlyButton.Width = 104; $earlyButton.Height = 36; $earlyButton.HorizontalAlignment = 'Left'
        $earlyButton.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#6D8DFF'); $earlyButton.Foreground = [System.Windows.Media.Brushes]::White; $earlyButton.BorderThickness = [System.Windows.Thickness]::new(0)
        $earlyButton.Add_Click({ $earlyDialog.Close() }.GetNewClosure())
        $earlyStack.Children.Add($earlyTitle) | Out-Null; $earlyStack.Children.Add($earlyBody) | Out-Null; $earlyStack.Children.Add($earlyButton) | Out-Null
        $earlyRoot.Child = $earlyStack; $earlyDialog.Content = $earlyRoot; $null = $earlyDialog.ShowDialog()
    } catch { Write-Error ('Windows display API initialization failed: ' + $_.Exception.Message) }
    exit 1
}

$DefaultSettings = [ordered]@{
    UiLanguage = 'fa-IR'
    AsusFriendlyName = ''
    AsusDeviceId = ''
    AsusGdiName = ''
    SecondaryFriendlyName = ''
    SecondaryDeviceId = ''
    SecondaryGdiName = ''
    PcPrimaryDeviceId = ''
    HdmiInputValue = '0x11'
    DisplayPortInputValue = '0x0F'
    LastMode = 'PC'
    UiTheme = 'Dark'
    PclayoutSaved = $false
    InputValuesConfirmed = $false
    InputMappingReviewed = $false
    EnforceFirstMonitorPrimary = $true
    DisplayPortConfirmMethod = ''
    HdmiConfirmMethod = ''
    ControlMyMonitorUseOnlyOneByte = $true
    InputVisualConfirmationDeviceId = ''
    DisplayPortVisualConfirmedCode = ''
    HdmiVisualConfirmedCode = ''
    DisplayPortVisualConfirmedAt = ''
    HdmiVisualConfirmedAt = ''
    AutoStartWithWindows = $false
    PcHotkey = 'Ctrl+Alt+P'
    ConsoleHotkey = 'Ctrl+Alt+5'
    LifecycleSwitchEnabled = $false
    LifecycleTarget = 'PS5'
    LocalApiEnabled = $false
    LocalApiPort = 17842
    LocalApiToken = ''
    StrictSecondScreenOnly = $false
    StrictSecondScreenOnlyExplicit = $false
    LastPs5Topology = 'UNKNOWN'
}

$script:Settings = [ordered]@{}
$script:LastPs5Topology = 'UNKNOWN'
$script:ConfigLoadWarning = $null
$script:StrictModeNeedsMigration = $false
$script:InputMappingNeedsMigration = $false
$strictModeOptInPresent = $false
$inputMappingReviewPresent = $false
foreach ($key in $DefaultSettings.Keys) { $script:Settings[$key] = $DefaultSettings[$key] }
$configCandidates = @($ConfigPath, ($ConfigPath + '.bak'))
foreach ($candidate in $configCandidates) {
    if (-not (Test-Path -LiteralPath $candidate -PathType Leaf)) { continue }
    try {
        $loaded = Get-Content -LiteralPath $candidate -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop
        foreach ($key in $DefaultSettings.Keys) {
            if ($null -ne $loaded.PSObject.Properties[$key]) { $script:Settings[$key] = $loaded.$key }
        }
        $strictModeOptInPresent = ($null -ne $loaded.PSObject.Properties['StrictSecondScreenOnlyExplicit'] -and [bool]$loaded.StrictSecondScreenOnlyExplicit)
        $inputMappingReviewPresent = ($null -ne $loaded.PSObject.Properties['InputMappingReviewed'])
        if ($candidate -ne $ConfigPath) { $script:ConfigLoadWarning = 'تنظیمات اصلی خراب بود؛ نسخه پشتیبان بارگذاری شد.' }
        break
    } catch {
        $script:ConfigLoadWarning = 'فایل تنظیمات قابل خواندن نبود: ' + $_.Exception.Message
    }
}
if (-not $strictModeOptInPresent) {
    # Strict detach caused loss-of-signal risk on this user's hardware. Older versions
    # enabled it by default, so migrate old settings to Safe Mode until the user explicitly opts in.
    $script:Settings.StrictSecondScreenOnly = $false
    $script:Settings.StrictSecondScreenOnlyExplicit = $false
    $script:StrictModeNeedsMigration = $true
}
if (-not $inputMappingReviewPresent) {
    # Earlier releases stored the conventional 0x0F/0x11 values before this نمایشگر ورودی link
    # was diagnosed as reporting inconsistent VCP 0x60 values. Do not reuse those values
    # for automatic switching until the user has reviewed the mapping again.
    $script:Settings.InputValuesConfirmed = $false
    $script:Settings.InputMappingReviewed = $false
    $script:Settings.InputVisualConfirmationDeviceId = ''
    $script:Settings.DisplayPortVisualConfirmedCode = ''
    $script:Settings.HdmiVisualConfirmedCode = ''
    $script:Settings.DisplayPortVisualConfirmedAt = ''
    $script:Settings.HdmiVisualConfirmedAt = ''
    $script:Settings.LastMode = 'UNKNOWN'
    $script:InputMappingNeedsMigration = $true
}

function Save-Settings {
    $temporaryPath = $ConfigPath + '.tmp'
    $backupPath = $ConfigPath + '.bak'
    $json = $script:Settings | ConvertTo-Json -Depth 5
    $encoding = [System.Text.UTF8Encoding]::new($true)
    [System.IO.File]::WriteAllText($temporaryPath, $json, $encoding)
    if ([System.IO.File]::Exists($ConfigPath)) {
        # File.Replace rejects a null backup path on .NET Framework / Windows PowerShell 5.1.
        # Use a real same-volume backup path, then fall back to a safe copy+move if Replace is unavailable.
        if ([System.IO.File]::Exists($backupPath)) { [System.IO.File]::Delete($backupPath) }
        try {
            [System.IO.File]::Replace($temporaryPath, $ConfigPath, $backupPath)
        } catch {
            if ([System.IO.File]::Exists($temporaryPath)) {
                if (-not [System.IO.File]::Exists($backupPath) -and [System.IO.File]::Exists($ConfigPath)) {
                    Copy-Item -LiteralPath $ConfigPath -Destination $backupPath -Force
                }
                Move-Item -LiteralPath $temporaryPath -Destination $ConfigPath -Force
            } else {
                throw
            }
        }
    } else {
        Move-Item -LiteralPath $temporaryPath -Destination $ConfigPath -Force
    }
}
if (@('fa-IR','en-US') -notcontains $script:Settings.UiLanguage) { $script:Settings.UiLanguage = 'fa-IR' }
Initialize-Localization $PSScriptRoot $script:Settings.UiLanguage
. (Join-Path $PSScriptRoot 'PCDisplaySwitch.Automation.ps1')
if ($script:StrictModeNeedsMigration -or $script:InputMappingNeedsMigration) {
    try { Save-Settings } catch { $script:ConfigLoadWarning = 'تنظیمات به حالت امن و نیازمند بازبینی ورودی‌ها مهاجرت داده شد اما ذخیره خودکار آن ناموفق بود: ' + $_.Exception.Message }
}

function Show-Message([string]$Message, [string]$Title = 'PCDisplaySwitch', [string]$Buttons = 'OK', [string]$Icon = 'Information') {
    $Message = ConvertTo-LocalizedRuntimeText $Message
    $Title = ConvertTo-LocalizedRuntimeText $Title
    if (-not $Window -or -not $Window.IsLoaded) {
        # Early-startup errors also use a PCDisplaySwitch-owned WPF dialog. Do not fall back
        # to the plain Windows MessageBox, which breaks the application's visual language.
        $earlyDialog = New-Object System.Windows.Window
        $earlyDialog.Title = $Title
        $earlyDialog.Width = 520
        $earlyDialog.SizeToContent = [System.Windows.SizeToContent]::Height
        $earlyDialog.WindowStyle = [System.Windows.WindowStyle]::None
        $earlyDialog.ResizeMode = [System.Windows.ResizeMode]::NoResize
        $earlyDialog.WindowStartupLocation = [System.Windows.WindowStartupLocation]::CenterScreen
        $earlyDialog.Background = [System.Windows.Media.Brushes]::Transparent
        $earlyDialog.AllowsTransparency = $true
        $earlyDialog.FlowDirection = [System.Windows.FlowDirection]::RightToLeft
        $earlyDialog.FontFamily = [System.Windows.Media.FontFamily]::new($script:UiFontFamilyReference)
        $earlyBorder = New-Object System.Windows.Controls.Border
        $earlyBorder.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#152238')
        $earlyBorder.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#344A69')
        $earlyBorder.BorderThickness = [System.Windows.Thickness]::new(1)
        $earlyBorder.CornerRadius = [System.Windows.CornerRadius]::new(18)
        $earlyBorder.Padding = [System.Windows.Thickness]::new(24)
        $earlyStack = New-Object System.Windows.Controls.StackPanel
        $earlyHeading = New-Object System.Windows.Controls.TextBlock
        Set-UiTextBlockText $earlyHeading $Title
        $earlyHeading.FontSize = 17; $earlyHeading.FontWeight = 'SemiBold'
        $earlyHeading.Foreground = [System.Windows.Media.Brushes]::White
        $earlyBody = New-Object System.Windows.Controls.TextBlock
        Set-UiTextBlockText $earlyBody $Message; $earlyBody.TextWrapping = 'Wrap'
        $earlyBody.Margin = [System.Windows.Thickness]::new(0,12,0,20)
        $earlyBody.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#C4D0E0')
        $earlyButton = New-Object System.Windows.Controls.Button
        Set-UiContentText $earlyButton 'متوجه شدم'; $earlyButton.Width = 110; $earlyButton.Height = 38
        $earlyButton.HorizontalAlignment = 'Left'; $earlyButton.IsDefault = $true
        $earlyButton.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#6D8DFF')
        $earlyButton.Foreground = [System.Windows.Media.Brushes]::White
        $earlyButton.BorderThickness = [System.Windows.Thickness]::new(0)
        $earlyButton.Add_Click({ $earlyDialog.Tag = [System.Windows.MessageBoxResult]::OK; $earlyDialog.Close() }.GetNewClosure())
        foreach ($control in @($earlyHeading,$earlyBody,$earlyButton)) { [void]$earlyStack.Children.Add($control) }
        $earlyBorder.Child = $earlyStack; $earlyDialog.Content = $earlyBorder
        $earlyDialog.Add_MouseLeftButtonDown({ if ($_.ChangedButton -eq [System.Windows.Input.MouseButton]::Left) { try { $earlyDialog.DragMove() } catch { } } }.GetNewClosure())
        $null = $earlyDialog.ShowDialog()
        if ($Buttons -in @('YesNo','YesNoCancel','OKCancel')) { return [System.Windows.MessageBoxResult]::Cancel }
        return [System.Windows.MessageBoxResult]::OK
    }

    $dialog = New-Object System.Windows.Window
    $dialog.Title = $Title
    $dialog.Width = 576
    $dialog.MinWidth = 476
    $dialog.MaxWidth = 676
    $dialog.SizeToContent = [System.Windows.SizeToContent]::Height
    $dialog.ResizeMode = [System.Windows.ResizeMode]::NoResize
    $dialog.WindowStyle = [System.Windows.WindowStyle]::None
    $dialog.AllowsTransparency = $true
    $dialog.Background = [System.Windows.Media.Brushes]::Transparent
    $dialog.ShowInTaskbar = $false
    $dialog.Owner = $Window
    $dialog.WindowStartupLocation = [System.Windows.WindowStartupLocation]::CenterOwner
    $dialog.FlowDirection = [System.Windows.FlowDirection]::RightToLeft
    $dialog.FontFamily = $Window.FontFamily
    $dialog.FontSize = 13
    $dialog.Tag = [System.Windows.MessageBoxResult]::None
    foreach ($resourceKey in @('AppFontFamily','PrimaryButtonBackgroundBrush','PrimaryButtonForegroundBrush','PrimaryButtonHoverBrush','PrimaryButtonPressedBrush','SecondaryButtonBackgroundBrush','SecondaryButtonForegroundBrush')) {
        if ($Window.Resources.Contains($resourceKey)) { $dialog.Resources[$resourceKey] = $Window.Resources[$resourceKey] }
    }

    $panelBrush = $Window.Resources['PanelBackgroundBrush']
    if (-not $panelBrush) { $panelBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#152238') }
    $headerBrush = $Window.Resources['HeaderBackgroundBrush']
    if (-not $headerBrush) { $headerBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#101B2D') }
    $textBrush = $Window.Resources['MainTextBrush']
    if (-not $textBrush) { $textBrush = [System.Windows.Media.Brushes]::White }
    $mutedBrush = $Window.Resources['MutedTextBrush']
    if (-not $mutedBrush) { $mutedBrush = [System.Windows.Media.Brushes]::LightGray }
    $accentBrush = $Window.Resources['AccentBrush']
    $dangerBrush = $Window.Resources['ErrorBrush']
    if (-not $accentBrush) { $accentBrush = [System.Windows.Media.Brushes]::DodgerBlue }
    if (-not $dangerBrush) { $dangerBrush = [System.Windows.Media.Brushes]::IndianRed }

    $outer = New-Object System.Windows.Controls.Border
    $outer.Background = $panelBrush
    $outer.BorderBrush = $Window.Resources['BorderBrush']
    $outer.BorderThickness = [System.Windows.Thickness]::new(1)
    $outer.CornerRadius = [System.Windows.CornerRadius]::new(18)
    $outer.Margin = [System.Windows.Thickness]::new(28)
    $outer.SnapsToDevicePixels = $true
    $shadow = New-Object System.Windows.Media.Effects.DropShadowEffect
    $shadow.BlurRadius = 22; $shadow.ShadowDepth = 5; $shadow.Direction = 270; $shadow.Opacity = 0.38
    $outer.Effect = $shadow

    $root = New-Object System.Windows.Controls.Grid
    $root.RowDefinitions.Add((New-Object System.Windows.Controls.RowDefinition -Property @{ Height = [System.Windows.GridLength]::Auto }))
    $root.RowDefinitions.Add((New-Object System.Windows.Controls.RowDefinition -Property @{ Height = [System.Windows.GridLength]::Auto }))
    $root.RowDefinitions.Add((New-Object System.Windows.Controls.RowDefinition -Property @{ Height = [System.Windows.GridLength]::Auto }))

    $header = New-Object System.Windows.Controls.Border
    $header.Background = $headerBrush
    $header.CornerRadius = [System.Windows.CornerRadius]::new(17,17,0,0)
    $header.Padding = [System.Windows.Thickness]::new(22,16,18,16)
    $headerGrid = New-Object System.Windows.Controls.Grid
    $headerGrid.ColumnDefinitions.Add((New-Object System.Windows.Controls.ColumnDefinition -Property @{ Width = [System.Windows.GridLength]::new(38) }))
    $headerGrid.ColumnDefinitions.Add((New-Object System.Windows.Controls.ColumnDefinition -Property @{ Width = [System.Windows.GridLength]::new(1,[System.Windows.GridUnitType]::Star) }))
    $headerGrid.ColumnDefinitions.Add((New-Object System.Windows.Controls.ColumnDefinition -Property @{ Width = [System.Windows.GridLength]::Auto }))
    $glyph = switch ($Icon) { 'Error' { '!' } 'Warning' { '!' } 'Question' { '?' } default { 'i' } }
    $glyphBorder = New-Object System.Windows.Controls.Border
    $glyphBorder.Width = 30; $glyphBorder.Height = 30; $glyphBorder.CornerRadius = [System.Windows.CornerRadius]::new(15)
    $glyphBorder.Background = if ($Icon -eq 'Error') { $Window.Resources['ErrorBackgroundBrush'] } elseif ($Icon -eq 'Warning') { $Window.Resources['WarningBackgroundBrush'] } else { $Window.Resources['InfoBackgroundBrush'] }
    $glyphText = New-Object System.Windows.Controls.TextBlock
    $glyphText.Text = $glyph; $glyphText.FontSize = 17; $glyphText.FontWeight = 'Bold'; $glyphText.Foreground = if ($Icon -eq 'Error') { $dangerBrush } elseif ($Icon -eq 'Warning') { $Window.Resources['WarningBrush'] } else { $Window.Resources['InfoForegroundBrush'] }
    $glyphText.HorizontalAlignment = 'Center'; $glyphText.VerticalAlignment = 'Center'
    $glyphBorder.Child = $glyphText
    [System.Windows.Controls.Grid]::SetColumn($glyphBorder,0); [void]$headerGrid.Children.Add($glyphBorder)

    $titleBlock = New-Object System.Windows.Controls.TextBlock
    Set-UiTextBlockText $titleBlock $Title; $titleBlock.FontSize = 16; $titleBlock.FontWeight = 'SemiBold'; $titleBlock.Foreground = $textBrush
    $titleBlock.VerticalAlignment = 'Center'; $titleBlock.Margin = [System.Windows.Thickness]::new(10,0,0,0)
    [System.Windows.Controls.Grid]::SetColumn($titleBlock,1); [void]$headerGrid.Children.Add($titleBlock)

    $close = New-Object System.Windows.Controls.Button
    $close.Content = '×'; $close.Width = 30; $close.Height = 30; $close.FontSize = 20
    $close.Foreground = $mutedBrush; $close.Background = [System.Windows.Media.Brushes]::Transparent; $close.BorderThickness = [System.Windows.Thickness]::new(0)
    $close.Cursor = [System.Windows.Input.Cursors]::Hand
    $close.Template = [System.Windows.Markup.XamlReader]::Parse('<ControlTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" TargetType="Button"><Border x:Name="CloseBorder" Background="Transparent" CornerRadius="10"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border><ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="CloseBorder" Property="Background" Value="#33FFFFFF"/></Trigger></ControlTemplate.Triggers></ControlTemplate>')
    [System.Windows.Controls.Grid]::SetColumn($close,2); [void]$headerGrid.Children.Add($close)
    $close.Add_Click({ $dialog.Tag = [System.Windows.MessageBoxResult]::Cancel; $dialog.Close() })
    $header.Child = $headerGrid
    $header.Add_MouseLeftButtonDown({ if ($_.ChangedButton -eq [System.Windows.Input.MouseButton]::Left) { try { $dialog.DragMove() } catch { } } })
    [void]$root.Children.Add($header)

    $messageScroll = New-Object System.Windows.Controls.ScrollViewer
    $messageScroll.FlowDirection = [System.Windows.FlowDirection]::LeftToRight; $messageScroll.MaxHeight = 340; $messageScroll.VerticalScrollBarVisibility = 'Auto'; $messageScroll.Margin = [System.Windows.Thickness]::new(24,20,24,16)
    $messageText = New-Object System.Windows.Controls.TextBlock
    Set-UiTextBlockText $messageText $Message; $messageText.TextWrapping = 'Wrap'; $messageText.Foreground = $textBrush
    $messageText.FontSize = 13; $messageText.LineHeight = 23
    $messageScroll.Content = $messageText
    [System.Windows.Controls.Grid]::SetRow($messageScroll,1); [void]$root.Children.Add($messageScroll)

    $buttonPanel = New-Object System.Windows.Controls.StackPanel
    $buttonPanel.Orientation = 'Horizontal'; $buttonPanel.HorizontalAlignment = 'Left'; $buttonPanel.Margin = [System.Windows.Thickness]::new(24,0,24,22)
    [System.Windows.Controls.Grid]::SetRow($buttonPanel,2)
    $buttonDefs = switch ($Buttons) {
        'YesNo' { @(@{ Text=(ConvertTo-LocalizedRuntimeText 'بله'); Result=[System.Windows.MessageBoxResult]::Yes; Primary=$true }, @{ Text=(ConvertTo-LocalizedRuntimeText 'خیر'); Result=[System.Windows.MessageBoxResult]::No; Primary=$false }) }
        'YesNoCancel' { @(@{ Text=(ConvertTo-LocalizedRuntimeText 'بله'); Result=[System.Windows.MessageBoxResult]::Yes; Primary=$true }, @{ Text=(ConvertTo-LocalizedRuntimeText 'خیر'); Result=[System.Windows.MessageBoxResult]::No; Primary=$false }, @{ Text=(ConvertTo-LocalizedRuntimeText 'انصراف'); Result=[System.Windows.MessageBoxResult]::Cancel; Primary=$false }) }
        'OKCancel' { @(@{ Text=(ConvertTo-LocalizedRuntimeText 'تأیید'); Result=[System.Windows.MessageBoxResult]::OK; Primary=$true }, @{ Text=(ConvertTo-LocalizedRuntimeText 'انصراف'); Result=[System.Windows.MessageBoxResult]::Cancel; Primary=$false }) }
        default { @(@{ Text=(ConvertTo-LocalizedRuntimeText 'متوجه شدم'); Result=[System.Windows.MessageBoxResult]::OK; Primary=$true }) }
    }
    foreach ($definition in $buttonDefs) {
        $button = New-Object System.Windows.Controls.Button
        Set-UiContentText $button $definition.Text; $button.MinWidth = 96; $button.Height = 38
        $button.Padding = [System.Windows.Thickness]::new(18,6,18,6); $button.Margin = [System.Windows.Thickness]::new(0,0,9,0)
        $button.Cursor = [System.Windows.Input.Cursors]::Hand
        $button.Style = $Window.FindResource($(if ($definition.Primary) { 'PrimaryButton' } else { 'SecondaryButton' })); $button.FontSize = 13; $button.FontFamily = $Window.FontFamily
        $button.Background = if ($definition.Primary) { $Window.Resources['PrimaryButtonBackgroundBrush'] } else { $Window.Resources['DialogSecondaryBackgroundBrush'] }
        $button.Foreground = if ($definition.Primary) { $Window.Resources['PrimaryButtonForegroundBrush'] } else { $Window.Resources['SecondaryButtonForegroundBrush'] }; $button.BorderThickness = [System.Windows.Thickness]::new(0)
        $button.Add_Click({ $dialog.Tag = $definition.Result; $dialog.Close() }.GetNewClosure())
        [void]$buttonPanel.Children.Add($button)
    }
    [void]$root.Children.Add($buttonPanel)
    $outer.Child = $root
    $dialog.Content = $outer
    $dialog.Add_KeyDown({ if ($_.Key -eq [System.Windows.Input.Key]::Escape) { $dialog.Tag = [System.Windows.MessageBoxResult]::Cancel; $dialog.Close() } })
    $null = $dialog.ShowDialog()
    return [System.Windows.MessageBoxResult]$dialog.Tag
}

function Get-FriendlyStatusText([string]$Message) {
    if ($Message -match '[\u0600-\u06FF]') { return $Message }
    if ($Message -match '^Display scan complete: (\d+)') { return ('اسکن نمایشگرها کامل شد · {0} نمایشگر پیدا شد' -f $Matches[1]) }
    if ($Message -match '^Application started minimized') { return 'برنامه در System Tray اجرا شد' }
    if ($Message -match '^DDC/CI responded') { return 'ارتباط DDC/CI برقرار شد؛ مقدارهای ورودی را بررسی کنید' }
    if ($Message -match '^Display selections saved') { return 'انتخاب نمایشگرها ذخیره شد' }
    if ($Message -match '^Input values saved') { return 'مقدارهای ورودی ذخیره شد' }
    if ($Message -match '^Global shortcuts ready') { return 'میانبرهای سراسری آماده‌اند' }
    if ($Message -match '^DDC/CI helper installation completed') { return 'ابزار DDC/CI آماده شد' }
    if ($Message -match '^Windows display-layout helper installation completed') { return 'ابزار چیدمان نمایشگر آماده شد' }
    if ($Message -match '^Activity log cleared') { return 'گزارش عملیات پاک شد' }
    if ($Message -match '^Preparing MultiMonitorTool') { return 'در حال آماده‌سازی ابزار چیدمان نمایشگر…' }
    if ($Message -match '^Preparing ControlMyMonitor') { return 'در حال آماده‌سازی ابزار DDC/CI…' }
    if ($Message -match '^Current dual-monitor PC layout saved') { return 'چیدمان فعلی PC ذخیره شد' }
    if ($Message -match '^DisplayPort input was (confirmed|visually confirmed)') { return 'ورودی DisplayPort تأیید شد' }
    if ($Message -match '(?i)\b(failed|could not|warning|unavailable|error)\b') { return 'هشدار یا خطا ثبت شد؛ جزئیات را در «گزارش عملیات» ببینید' }
    return 'رویداد جدید در «گزارش عملیات» ثبت شد'
}

function Write-AppLog([string]$Message) {
    $Message = ConvertTo-LocalizedRuntimeText $Message
    $line = '[{0}] {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Message
    try {
        if ((Test-Path -LiteralPath $LogPath -PathType Leaf) -and (Get-Item -LiteralPath $LogPath).Length -ge 2MB) {
            $previousLog = $LogPath + '.1'
            if (Test-Path -LiteralPath $previousLog) { Remove-Item -LiteralPath $previousLog -Force }
            Move-Item -LiteralPath $LogPath -Destination $previousLog -Force
        }
        Add-Content -LiteralPath $LogPath -Value $line -Encoding UTF8
    } catch { }
    if ($script:LogList) {
        $script:LogList.Items.Insert(0, (ConvertTo-BidiSafeText $line))
        while ($script:LogList.Items.Count -gt 120) { $script:LogList.Items.RemoveAt($script:LogList.Items.Count - 1) }
    }
    if ($script:StatusText) { Set-UiTextBlockText $script:StatusText (Get-FriendlyStatusText $Message) }
}

function Update-UiNow {
    try {
        if ($Window -and $Window.Dispatcher.CheckAccess()) {
            $Window.Dispatcher.Invoke([Action]{}, [System.Windows.Threading.DispatcherPriority]::Render)
        }
    } catch { }
}

function Invoke-WorkflowYield([int]$Milliseconds = 60) {
    if (-not $Window -or -not $Window.Dispatcher.CheckAccess()) {
        if ($Milliseconds -gt 0) { Start-Sleep -Milliseconds $Milliseconds }
        return
    }
    if ($script:UiYieldActive) { return }
    $script:UiYieldActive = $true
    $frame = New-Object System.Windows.Threading.DispatcherFrame
    $timer = New-Object System.Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds([Math]::Max(15, $Milliseconds))
    $timer.Add_Tick({
        $timer.Stop()
        $frame.Continue = $false
    }.GetNewClosure())
    try {
        $timer.Start()
        [System.Windows.Threading.Dispatcher]::PushFrame($frame)
    } finally {
        $timer.Stop()
        $script:UiYieldActive = $false
    }
}

function Quote-ProcessArgument([string]$Value) {
    if ($Value -notmatch '[\s"]') { return $Value }
    return '"' + ($Value -replace '(\\*)"', '$1$1\"' -replace '(\\+)$', '$1$1') + '"'
}

function Invoke-ExternalTool([string]$FilePath, [string[]]$Arguments, [int]$TimeoutMs = 25000) {
    if (-not (Test-Path -LiteralPath $FilePath -PathType Leaf)) { throw "Required tool was not found: $FilePath" }
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $FilePath
    $psi.Arguments = (($Arguments | ForEach-Object { Quote-ProcessArgument ([string]$_) }) -join ' ')
    $psi.WorkingDirectory = Split-Path -Parent $FilePath
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $process = New-Object System.Diagnostics.Process
    $process.StartInfo = $psi
    try {
        if (-not $process.Start()) { throw "Could not start external tool: $FilePath" }
        # Begin draining both redirected pipes before waiting; otherwise a full pipe can deadlock the process.
        $stdoutTask = $process.StandardOutput.ReadToEndAsync()
        $stderrTask = $process.StandardError.ReadToEndAsync()
        $processWatch = [Diagnostics.Stopwatch]::StartNew()
        $processExited = $false
        while (-not $processExited) {
            $processExited = $process.WaitForExit(100)
            if (-not $processExited -and $script:WorkflowActive -and $Window) { Invoke-WorkflowYield 25 }
            if (-not $processExited -and $processWatch.ElapsedMilliseconds -ge $TimeoutMs) {
                try { $process.Kill() } catch { }
                try { $process.WaitForExit(3000) | Out-Null } catch { }
                throw "External command timed out after $TimeoutMs ms: $([IO.Path]::GetFileName($FilePath))"
            }
        }
        $process.WaitForExit()
        $stdout = $stdoutTask.GetAwaiter().GetResult()
        $stderr = $stderrTask.GetAwaiter().GetResult()
        return [pscustomobject]@{ ExitCode = $process.ExitCode; StdOut = $stdout; StdErr = $stderr }
    } finally {
        $process.Dispose()
    }
}

function Get-FileSha256([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
    $algorithm = [System.Security.Cryptography.SHA256]::Create()
    try {
        $stream = [System.IO.File]::OpenRead($Path)
        try { return ([BitConverter]::ToString($algorithm.ComputeHash($stream))).Replace('-', '').ToLowerInvariant() }
        finally { $stream.Dispose() }
    } finally { $algorithm.Dispose() }
}

function Test-SafeZipArchive([string]$Path, [string]$DestinationRoot, [int]$MaximumEntries = 128, [int64]$MaximumExpandedBytes = 52428800) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw 'Archive file is missing.' }
    Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction Stop
    $rootPath = [System.IO.Path]::GetFullPath($DestinationRoot).TrimEnd([System.IO.Path]::DirectorySeparatorChar, [System.IO.Path]::AltDirectorySeparatorChar)
    $rootPrefix = $rootPath + [System.IO.Path]::DirectorySeparatorChar
    $archive = $null
    try {
        $archive = [System.IO.Compression.ZipFile]::OpenRead($Path)
        if ($archive.Entries.Count -lt 1 -or $archive.Entries.Count -gt $MaximumEntries) {
            throw ('Archive entry count is outside the permitted range: ' + $archive.Entries.Count)
        }
        [int64]$expandedBytes = 0
        foreach ($entry in $archive.Entries) {
            $entryName = [string]$entry.FullName
            if ([string]::IsNullOrWhiteSpace($entryName) -or $entryName.IndexOf([char]0) -ge 0) { throw 'Archive contains an empty or invalid path.' }
            $normalized = $entryName.Replace('\', '/')
            if ($normalized.StartsWith('/') -or $normalized -match '^[A-Za-z]:' -or $normalized -match '(^|/)\.\.?(/|$)' -or
                $normalized.Contains(':') -or $normalized -match '[<>"|?*]' -or
                $normalized -match '(^|/)(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(\.|/|$)' -or
                $normalized -match '(^|/)[^/]*[. ]+(/|$)') {
                throw ('Archive contains a rooted or traversal path: ' + $entryName)
            }
            $unixType = ($entry.ExternalAttributes -shr 16) -band 0xF000
            if ($unixType -eq 0xA000) { throw ('Archive contains a symbolic link: ' + $entryName) }
            $expandedBytes += [int64]$entry.Length
            if ($entry.Length -gt 20971520 -or $expandedBytes -gt $MaximumExpandedBytes) {
                throw 'Archive expands beyond the configured size limits.'
            }
            $relativePath = $normalized.Replace('/', [System.IO.Path]::DirectorySeparatorChar)
            $resolvedPath = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($rootPath, $relativePath))
            if (-not $resolvedPath.StartsWith($rootPrefix, [StringComparison]::OrdinalIgnoreCase) -and
                -not $resolvedPath.Equals($rootPath, [StringComparison]::OrdinalIgnoreCase)) {
                throw ('Archive entry escapes the extraction directory: ' + $entryName)
            }
        }
        return $true
    } finally {
        if ($archive) { $archive.Dispose() }
    }
}

function Test-OfficialDownloadUri([string]$Uri) {
    try { $parsed = [System.Uri]$Uri } catch { return $false }
    return ($parsed.Scheme -eq 'https' -and $OfficialDownloadHosts -contains $parsed.Host.ToLowerInvariant())
}

function Receive-OfficialArchive([string]$Uri, [string]$Destination, [int64]$MinimumSize, [int64]$MaximumSize = 20971520) {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $partialPath = $Destination + '.download'
    if (Test-Path -LiteralPath $partialPath) { Remove-Item -LiteralPath $partialPath -Force -ErrorAction SilentlyContinue }
    if (-not (Test-OfficialDownloadUri $Uri)) { throw ('دانلود فقط از نشانی HTTPS منبع رسمی مجاز است: ' + $Uri) }
    try {
        $response = Invoke-WebRequest -Uri $Uri -OutFile $partialPath -UseBasicParsing -TimeoutSec 90 -ErrorAction Stop -PassThru
        $finalUri = $null
        try { $finalUri = [string]$response.BaseResponse.ResponseUri.AbsoluteUri } catch { $finalUri = $null }
        if ($finalUri -and -not (Test-OfficialDownloadUri $finalUri)) { throw ('The download was redirected away from the official HTTPS source: ' + $finalUri) }
        if (-not (Test-Path -LiteralPath $partialPath -PathType Leaf)) { throw 'The download did not create an archive file.' }
        $length = (Get-Item -LiteralPath $partialPath).Length
        if ($length -lt $MinimumSize) { throw ('The downloaded file is unexpectedly small ({0} bytes).' -f $length) }
        if ($length -gt $MaximumSize) { throw ('The downloaded file exceeds the permitted size ({0} bytes).' -f $length) }
        Move-Item -LiteralPath $partialPath -Destination $Destination -Force
    } catch {
        if (Test-Path -LiteralPath $partialPath) { Remove-Item -LiteralPath $partialPath -Force -ErrorAction SilentlyContinue }
        throw ('دانلود از منبع رسمی ناموفق بود: ' + $_.Exception.Message)
    }
}

function Test-MultiMonitorToolExecutable([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $false }
    $item = Get-Item -LiteralPath $Path
    if ($item.Length -ne $NirSoftMmtExeSize) { return $false }
    return ((Get-FileSha256 $Path) -eq $NirSoftMmtExeSha256)
}

function Get-MultiMonitorToolPath {
    if (Test-MultiMonitorToolExecutable $ToolExe) { return $ToolExe }
    $found = Get-ChildItem -LiteralPath $ToolRoot -Filter 'MultiMonitorTool.exe' -File -Recurse -ErrorAction SilentlyContinue |
        Where-Object { Test-MultiMonitorToolExecutable $_.FullName } | Select-Object -First 1
    if ($found) { return $found.FullName }
    return $null
}

function Install-MultiMonitorTool {
    $existing = Get-MultiMonitorToolPath
    if ($existing) { return $existing }

    Write-AppLog 'Preparing MultiMonitorTool from the official NirSoft website...'
    if ($script:StatusText) { Set-UiTextBlockText $script:StatusText 'در حال دریافت ابزار مدیریت نمایشگرها...' }
    if ($script:ToolState) { Set-UiTextBlockText $script:ToolState 'در حال دریافت MultiMonitorTool از منبع رسمی...' }

    $zipPath = Join-Path $ToolRoot 'MultiMonitorTool-x64.zip'
    $extractPath = Join-Path $ToolRoot 'MultiMonitorTool'
    $stagePath = Join-Path $ToolRoot 'MultiMonitorTool.staging'
    Receive-OfficialArchive $NirSoftUrl $zipPath 10000 2097152

    $archiveSize = (Get-Item -LiteralPath $zipPath).Length
    $archiveHash = Get-FileSha256 $zipPath
    if ($archiveSize -ne $NirSoftMmtZipSize -or $archiveHash -ne $NirSoftMmtZipSha256) {
        Remove-Item -LiteralPath $zipPath -Force -ErrorAction SilentlyContinue
        throw 'فایل MultiMonitorTool با نسخه رسمی تأییدشده مطابقت ندارد. برای جلوگیری از اجرای فایل نامعتبر، نصب متوقف شد. در صورت انتشار نسخه جدید، باید PCDisplaySwitch به‌روزرسانی شود.'
    }
    $null = Test-SafeZipArchive $zipPath $stagePath 32 5242880

    if (Test-Path -LiteralPath $stagePath) { Remove-Item -LiteralPath $stagePath -Recurse -Force }
    New-Item -ItemType Directory -Path $stagePath -Force | Out-Null
    try {
        Expand-Archive -LiteralPath $zipPath -DestinationPath $stagePath -Force
        $exe = Get-ChildItem -LiteralPath $stagePath -Filter 'MultiMonitorTool.exe' -File -Recurse | Select-Object -First 1
        if (-not $exe -or -not (Test-MultiMonitorToolExecutable $exe.FullName)) {
            throw 'فایل اجرایی MultiMonitorTool در آرشیو پیدا نشد یا اعتبارسنجی SHA-256 آن ناموفق بود.'
        }
        if (Test-Path -LiteralPath $extractPath) { Remove-Item -LiteralPath $extractPath -Recurse -Force }
        Move-Item -LiteralPath $stagePath -Destination $extractPath -Force
    } catch {
        if (Test-Path -LiteralPath $stagePath) { Remove-Item -LiteralPath $stagePath -Recurse -Force -ErrorAction SilentlyContinue }
        throw
    }

    $relativeExe = $exe.FullName.Substring($stagePath.Length).TrimStart('\')
    $installed = Join-Path $extractPath $relativeExe
    if (-not (Test-MultiMonitorToolExecutable $installed)) { throw 'اعتبارسنجی MultiMonitorTool پس از نصب ناموفق بود.' }
    Write-AppLog ('MultiMonitorTool verified and ready: ' + $installed)
    Update-ToolState
    return $installed
}

function Test-ControlMyMonitorExecutable([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $false }
    $item = Get-Item -LiteralPath $Path
    if ($item.Length -lt 50000 -or $item.Length -gt 5MB) { return $false }
    $stream = $null
    $reader = $null
    try {
        $stream = [System.IO.File]::OpenRead($Path)
        $reader = New-Object System.IO.BinaryReader -ArgumentList $stream
        if ($reader.ReadUInt16() -ne 0x5A4D) { return $false }
        $stream.Position = 0x3C
        $peOffset = $reader.ReadInt32()
        if ($peOffset -lt 64 -or $peOffset -gt ($stream.Length - 64)) { return $false }
        $stream.Position = $peOffset
        $signature = $reader.ReadBytes(4)
        if ([BitConverter]::ToString($signature) -ne '50-45-00-00') { return $false }
        $machine = $reader.ReadUInt16()
        if ($machine -notin @(0x014C, 0x8664, 0xAA64)) { return $false }
        $versionText = [string]$item.VersionInfo.FileVersion
        if ($versionText -notmatch '^\s*(\d+\.\d+(?:\.\d+){0,2})') { return $false }
        $version = [version]$Matches[1]
        if ($version -lt $ControlMyMonitorMinimumVersion) { return $false }
        $description = [string]$item.VersionInfo.FileDescription
        $productName = [string]$item.VersionInfo.ProductName
        $metadata = ($description + ' ' + $productName).Trim()
        if ($metadata -and $metadata -notmatch '(?i)ControlMyMonitor') { return $false }
        return $true
    } catch {
        return $false
    } finally {
        if ($reader) { $reader.Dispose() } elseif ($stream) { $stream.Dispose() }
    }
}

function Test-Sha256Pin([string]$Value) {
    return ($Value -cmatch '^[0-9a-f]{64}$')
}

function Get-ControlMyMonitorObservedRecord {
    if (-not (Test-Path -LiteralPath $CmmObservedRecordPath -PathType Leaf)) { return $null }
    try {
        $record = Get-Content -LiteralPath $CmmObservedRecordPath -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($record -and (Test-Sha256Pin ([string]$record.exe_sha256))) { return $record }
    } catch { }
    return $null
}

function Save-ControlMyMonitorObservedRecord([string]$ExePath, [string]$ZipSha256, [string]$Reason) {
    $exeHash = Get-FileSha256 $ExePath
    $previous = Get-ControlMyMonitorObservedRecord
    if ($previous -and [string]$previous.exe_sha256 -ne $exeHash) {
        Write-AppLog ('SECURITY: ControlMyMonitor executable changed. Previously recorded SHA-256 ' + [string]$previous.exe_sha256 + '; now ' + $exeHash + '.')
    }
    $record = [ordered]@{
        status = 'unpinned-observed'
        note = 'Observed on this computer only. This is change detection, not proof that the file is the genuine NirSoft release.'
        exe_sha256 = $exeHash
        zip_sha256 = $ZipSha256
        file_version = [string](Get-Item -LiteralPath $ExePath).VersionInfo.FileVersion
        recorded_at = (Get-Date).ToUniversalTime().ToString('o')
        reason = $Reason
    }
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $CmmObservedRecordPath) | Out-Null
    $record | ConvertTo-Json | Set-Content -LiteralPath $CmmObservedRecordPath -Encoding UTF8
}

# True only when the executable matches the pinned hash, or - while unpinned - the hash recorded when it was first accepted.
function Test-ControlMyMonitorTrusted([string]$Path) {
    $actual = Get-FileSha256 $Path
    if (-not $actual) { return $false }
    if ($CmmPinnedExeSha256) {
        if (-not (Test-Sha256Pin $CmmPinnedExeSha256)) { return $false }
        if ($actual -ne $CmmPinnedExeSha256) { Write-AppLog ('SECURITY: ControlMyMonitor executable does not match the pinned SHA-256: ' + $actual); return $false }
        return $true
    }
    $record = Get-ControlMyMonitorObservedRecord
    if ($record) {
        if ([string]$record.exe_sha256 -ne $actual) {
            Write-AppLog ('SECURITY: ControlMyMonitor executable differs from the hash recorded when it was first accepted (recorded ' + [string]$record.exe_sha256 + ', found ' + $actual + '). It will be replaced from the official source.')
            return $false
        }
        return $true
    }
    # First sighting of an existing, unrecorded executable (for example from an earlier PCDisplaySwitch version).
    Write-AppLog ('WARNING: ControlMyMonitor is UNPINNED. Recording the current executable SHA-256 ' + $actual + ' for change detection; it was not verified against a trusted reference.')
    try { Save-ControlMyMonitorObservedRecord $Path '' 'first-sighting' } catch { Write-AppLog ('Could not record ControlMyMonitor hash: ' + $_.Exception.Message) }
    return $true
}

function Get-ControlMyMonitorPath {
    $expected = Join-Path $CmmRoot 'ControlMyMonitor.exe'
    if ((Test-ControlMyMonitorExecutable $expected) -and (Test-ControlMyMonitorTrusted $expected)) { return $expected }
    $found = Get-ChildItem -LiteralPath $ToolRoot -Filter 'ControlMyMonitor.exe' -File -Recurse -ErrorAction SilentlyContinue |
        Where-Object { (Test-ControlMyMonitorExecutable $_.FullName) -and (Test-ControlMyMonitorTrusted $_.FullName) } | Select-Object -First 1
    if ($found) { return $found.FullName }
    return $null
}

function Install-ControlMyMonitor {
    $existing = Get-ControlMyMonitorPath
    if ($existing) { return $existing }

    Write-AppLog ('Preparing ControlMyMonitor v1.43+ from the official NirSoft website: ' + $CmmUrl)
    if ($script:StatusText) { Set-UiTextBlockText $script:StatusText 'در حال دریافت موتور کنترل ورودی مانیتور...' }
    $stagePath = Join-Path $ToolRoot 'ControlMyMonitor.staging'
    if (($CmmPinnedZipSha256 -and -not (Test-Sha256Pin $CmmPinnedZipSha256)) -or ($CmmPinnedExeSha256 -and -not (Test-Sha256Pin $CmmPinnedExeSha256))) {
        throw 'The ControlMyMonitor pin in this build is malformed; installation was stopped.'
    }
    Receive-OfficialArchive $CmmUrl $CmmZip 30000 10485760
    $cmmZipHash = Get-FileSha256 $CmmZip
    if ($CmmPinnedZipSha256) {
        if ($cmmZipHash -ne $CmmPinnedZipSha256) {
            Remove-Item -LiteralPath $CmmZip -Force -ErrorAction SilentlyContinue
            throw 'فایل ControlMyMonitor با هش تأییدشده مطابقت ندارد؛ نصب متوقف شد.'
        }
    } else {
        Write-AppLog ('WARNING: ControlMyMonitor is UNPINNED in this build. Downloaded archive SHA-256 (not verified against a trusted reference): ' + $cmmZipHash)
    }
    $null = Test-SafeZipArchive $CmmZip $stagePath 64 20971520
    if (Test-Path -LiteralPath $stagePath) { Remove-Item -LiteralPath $stagePath -Recurse -Force }
    New-Item -ItemType Directory -Path $stagePath -Force | Out-Null
    try {
        Expand-Archive -LiteralPath $CmmZip -DestinationPath $stagePath -Force
        $exe = Get-ChildItem -LiteralPath $stagePath -Filter 'ControlMyMonitor.exe' -File -Recurse | Select-Object -First 1
        if (-not $exe -or -not (Test-ControlMyMonitorExecutable $exe.FullName)) {
            throw 'فایل اجرایی ControlMyMonitor در آرشیو رسمی پیدا نشد یا ساختار PE / نسخه 1.43+ معتبر نیست.'
        }
        if ($CmmPinnedExeSha256 -and (Get-FileSha256 $exe.FullName) -ne $CmmPinnedExeSha256) {
            throw 'The ControlMyMonitor executable inside the archive does not match the pinned SHA-256; installation was stopped.'
        }
        $cmmStagedExeHash = Get-FileSha256 $exe.FullName
        if (Test-Path -LiteralPath $CmmRoot) { Remove-Item -LiteralPath $CmmRoot -Recurse -Force }
        Move-Item -LiteralPath $stagePath -Destination $CmmRoot -Force
    } catch {
        if (Test-Path -LiteralPath $stagePath) { Remove-Item -LiteralPath $stagePath -Recurse -Force -ErrorAction SilentlyContinue }
        throw
    }

    $relativeExe = $exe.FullName.Substring($stagePath.Length).TrimStart('\')
    $installed = Join-Path $CmmRoot $relativeExe
    if (-not (Test-ControlMyMonitorExecutable $installed)) { throw 'اعتبارسنجی ControlMyMonitor پس از نصب ناموفق بود.' }
    if ((Get-FileSha256 $installed) -ne $cmmStagedExeHash) { throw 'ControlMyMonitor changed on disk after verification; installation was stopped.' }
    if (-not $CmmPinnedExeSha256) { Save-ControlMyMonitorObservedRecord $installed $cmmZipHash 'downloaded-unpinned' }
    Write-AppLog ('ControlMyMonitor ready (' + $(if ($CmmPinnedExeSha256) { 'pinned' } else { 'UNPINNED' }) + '): ' + $installed)
    Update-ToolState
    return $installed
}

function Ensure-SwitchTools {
    $mmt = Get-MultiMonitorToolPath
    if (-not $mmt) { $mmt = Install-MultiMonitorTool }
    $cmm = Get-ControlMyMonitorPath
    if (-not $cmm) { $cmm = Install-ControlMyMonitor }
    if (-not $mmt -or -not $cmm) { throw 'ابزارهای موردنیاز PCDisplaySwitch آماده نشدند. جزئیات را در گزارش عملیات بررسی کن.' }
    Update-ToolState
    return [pscustomobject]@{ MultiMonitorTool = $mmt; ControlMyMonitor = $cmm }
}

function Update-ToolState {
    if (-not $script:ToolState) { return }
    $mmtState = if (Get-MultiMonitorToolPath) { 'MultiMonitorTool 2.25: آماده' } else { 'MultiMonitorTool 2.25: دریافت خودکار' }
    $cmmState = if (Get-ControlMyMonitorPath) { 'ControlMyMonitor 1.43+: آماده' } else { 'ControlMyMonitor 1.43+: دریافت خودکار' }
    Set-UiTextBlockText $script:ToolState ($mmtState + '  |  ' + $cmmState)
}

function Set-MonitorInputSource([string]$DeviceId, [string]$GdiName, [uint32]$Value) {
    $cmm = Get-ControlMyMonitorPath
    if (-not $cmm) { $cmm = Install-ControlMyMonitor }
    $null = Ensure-ControlMyMonitorInputByteMode $cmm
    $identifiers = New-Object System.Collections.Generic.List[string]
    # ControlMyMonitor officially accepts the physical Monitor ID. Prefer it over transient DISPLAYn aliases.
    if (-not [string]::IsNullOrWhiteSpace($DeviceId)) { $identifiers.Add($DeviceId) }
    if (-not [string]::IsNullOrWhiteSpace($GdiName)) {
        $gdiIdentifier = $GdiName + '\Monitor0'
        if (-not $identifiers.Contains($gdiIdentifier)) { $identifiers.Add($gdiIdentifier) }
    }
    if ($identifiers.Count -eq 0) { throw 'No usable monitor identifier is available for ControlMyMonitor.' }
    $decimalValue = $Value.ToString([Globalization.CultureInfo]::InvariantCulture)
    $result = $null
    $monitorIdentifier = ''
    foreach ($candidate in $identifiers) {
        $candidateResult = Invoke-ExternalTool $cmm @('/SetValue', $candidate, '60', $decimalValue)
        if ($candidateResult.ExitCode -eq 0) {
            $result = $candidateResult
            $monitorIdentifier = $candidate
            break
        }
        Write-AppLog ('ControlMyMonitor failed with identifier ' + $candidate + '; exit=' + $candidateResult.ExitCode + '; ' + $candidateResult.StdErr)
    }
    if (-not $result) {
        throw "ControlMyMonitor could not set VCP 0x60 using the physical Monitor ID or current GDI alias. Last error: $($candidateResult.StdErr)"
    }
    $detail = "ControlMyMonitor accepted VCP 0x60: input 0x{0:X2} (decimal {1}); identifier={2}; exit code 0. A read-back check follows when the monitor exposes it." -f $Value, $decimalValue, $monitorIdentifier
    Write-AppLog $detail
    return $detail
}

function Ensure-ControlMyMonitorInputByteMode([string]$CmmPath) {
    if ([string]::IsNullOrWhiteSpace($CmmPath) -or -not (Test-Path -LiteralPath $CmmPath -PathType Leaf)) {
        throw 'ControlMyMonitor executable is unavailable; cannot configure VCP 0x60 compatibility mode.'
    }

    $useOnlyOneByte = [bool]$script:Settings.ControlMyMonitorUseOnlyOneByte
    $expectedValue = if ($useOnlyOneByte) { '1' } else { '0' }
    $configPath = Join-Path (Split-Path -Parent $CmmPath) 'ControlMyMonitor.cfg'
    $content = if (Test-Path -LiteralPath $configPath -PathType Leaf) {
        [System.IO.File]::ReadAllText($configPath)
    } else { '' }

    $pattern = '(?im)^\s*UseOnlyOneByte\s*=.*$'
    if ($content -match $pattern) {
        $content = [regex]::Replace($content, $pattern, ('UseOnlyOneByte=' + $expectedValue))
    } else {
        if ($content.Length -gt 0 -and -not $content.EndsWith("`r`n") -and -not $content.EndsWith("`n")) { $content += [Environment]::NewLine }
        $content += ('UseOnlyOneByte=' + $expectedValue + [Environment]::NewLine)
    }

    [System.IO.File]::WriteAllText($configPath, $content, [System.Text.Encoding]::Default)
    $verifiedContent = [System.IO.File]::ReadAllText($configPath)
    if ($verifiedContent -notmatch ('(?im)^\s*UseOnlyOneByte\s*=\s*' + $expectedValue + '\s*$')) {
        throw ('ControlMyMonitor input byte mode could not be persisted: UseOnlyOneByte=' + $expectedValue)
    }
    Write-AppLog ('ControlMyMonitor VCP 0x60 byte mode verified: UseOnlyOneByte=' + $expectedValue + '.')
    return $configPath
}

function Get-ControlMyMonitorInputValue([string]$DeviceId, [string]$GdiName) {
    $cmm = Get-ControlMyMonitorPath
    if (-not $cmm) { $cmm = Install-ControlMyMonitor }
    $null = Ensure-ControlMyMonitorInputByteMode $cmm

    $identifiers = New-Object System.Collections.Generic.List[string]
    if (-not [string]::IsNullOrWhiteSpace($DeviceId)) { $identifiers.Add($DeviceId) }
    if (-not [string]::IsNullOrWhiteSpace($GdiName)) {
        $gdiIdentifier = $GdiName + '\Monitor0'
        if (-not $identifiers.Contains($gdiIdentifier)) { $identifiers.Add($gdiIdentifier) }
    }

    foreach ($candidate in $identifiers) {
        try {
            # NirSoft documents /GetValue's process exit code as the requested VCP value.
            # The value is therefore expected in the 0..255 range, not as a conventional 0=success code.
            $result = Invoke-ExternalTool $cmm @('/GetValue', $candidate, '60') 9000
            if ($result.ExitCode -ge 0 -and $result.ExitCode -le 255) {
                $value = [uint32]$result.ExitCode
                Write-AppLog ('ControlMyMonitor VCP 0x60 read: value=0x{0:X2}; identifier={1}; UseOnlyOneByte={2}.' -f $value, $candidate, [int][bool]$script:Settings.ControlMyMonitorUseOnlyOneByte)
                return [pscustomobject]@{ Readable = $true; Value = $value; Identifier = $candidate; Error = '' }
            }
            Write-AppLog ('ControlMyMonitor /GetValue returned an out-of-range process result for ' + $candidate + ': ' + $result.ExitCode + '; ' + $result.StdErr)
        } catch {
            Write-AppLog ('ControlMyMonitor /GetValue failed for ' + $candidate + ': ' + $_.Exception.Message)
        }
    }
    return [pscustomobject]@{ Readable = $false; Value = $null; Identifier = ''; Error = 'ControlMyMonitor could not read VCP 0x60 using the physical Monitor ID or current GDI alias.' }
}

function Get-NativeMonitorInputValue([string]$FriendlyName, [string]$DeviceId, [string]$GdiName) {
    $display = Find-SelectedDisplay $FriendlyName $DeviceId $GdiName
    if (-not $display -or -not $display.AttachedToDesktop -or [string]::IsNullOrWhiteSpace([string]$display.GdiName)) {
        return [pscustomobject]@{ Readable = $false; Value = $null; ValueHex = ''; GdiName = ''; Error = 'Selected monitor is not attached to the Windows desktop.' }
    }
    try {
        $info = [PCDisplaySwitchNative.Native]::ReadInputInfo([string]$display.GdiName)
        if ($info.CurrentValueAvailable) {
            $value = [uint32]$info.CurrentValue
            return [pscustomobject]@{ Readable = $true; Value = $value; ValueHex = ('0x{0:X8}' -f $value); GdiName = [string]$display.GdiName; Error = '' }
        }
        return [pscustomobject]@{ Readable = $false; Value = $null; ValueHex = ''; GdiName = [string]$display.GdiName; Error = [string]$info.Error }
    } catch {
        return [pscustomobject]@{ Readable = $false; Value = $null; ValueHex = ''; GdiName = [string]$display.GdiName; Error = $_.Exception.Message }
    }
}

function Wait-MonitorInputValue([string]$FriendlyName, [string]$DeviceId, [string]$GdiName, [uint32]$ExpectedValue, [int]$TimeoutMs = 4500) {
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $lastNativeValue = $null
    $lastNativeHex = ''
    $lastNativeGdi = ''
    do {
        $display = Find-SelectedDisplay $FriendlyName $DeviceId $GdiName
        if ($display -and $display.AttachedToDesktop) {
            # DXVA2 returns the complete DWORD VCP value. Prefer it over ControlMyMonitor's
            # process-exit-code transport, which can represent only one byte reliably.
            $nativeRead = Get-NativeMonitorInputValue $display.FriendlyName $display.DeviceId $display.GdiName
            if ($nativeRead.Readable) {
                $lastNativeValue = [uint32]$nativeRead.Value
                $lastNativeHex = [string]$nativeRead.ValueHex
                $lastNativeGdi = [string]$nativeRead.GdiName
                if ($lastNativeValue -eq $ExpectedValue) {
                    return [pscustomobject]@{ Verified = $true; Readable = $true; CurrentValue = $lastNativeValue; CurrentValueHex = $lastNativeHex; Identifier = $lastNativeGdi; Backend = 'DXVA2-full-DWORD'; NativeReadable = $true; CmmValue = $null }
                }
            }
        }
        Invoke-WorkflowYield 650
    } while ($watch.ElapsedMilliseconds -lt $TimeoutMs)

    # Query ControlMyMonitor once after native polling; its result is one-byte diagnostic only.
    $cmmValue = $null
    $cmmIdentifier = ''
    try {
        $latestDisplay = Find-SelectedDisplay $FriendlyName $DeviceId $GdiName
        if ($latestDisplay -and $latestDisplay.AttachedToDesktop) {
            $cmmRead = Get-ControlMyMonitorInputValue $latestDisplay.DeviceId $latestDisplay.GdiName
            if ($cmmRead.Readable) {
                $cmmValue = [uint32]$cmmRead.Value
                $cmmIdentifier = [string]$cmmRead.Identifier
                if ($cmmValue -eq $ExpectedValue -and $null -eq $lastNativeValue) {
                    return [pscustomobject]@{ Verified = $true; Readable = $true; CurrentValue = $cmmValue; CurrentValueHex = ('0x{0:X2}' -f $cmmValue); Identifier = $cmmIdentifier; Backend = 'ControlMyMonitor-one-byte-exact'; NativeReadable = $false; CmmValue = $cmmValue }
                }
            }
        }
    } catch { Write-AppLog ('ControlMyMonitor diagnostic read failed after native VCP polling: ' + $_.Exception.Message) }

    $hasNative = ($null -ne $lastNativeValue)
    $hasCmm = ($null -ne $cmmValue)
    $reportedValue = if ($hasNative) { $lastNativeValue } elseif ($hasCmm) { $cmmValue } else { $null }
    $reportedHex = if ($hasNative) { $lastNativeHex } elseif ($hasCmm) { '0x{0:X2}' -f $cmmValue } else { '' }
    return [pscustomobject]@{
        Verified = $false
        Readable = ($hasNative -or $hasCmm)
        CurrentValue = $reportedValue
        CurrentValueHex = $reportedHex
        Identifier = $(if ($hasNative) { $lastNativeGdi } else { $cmmIdentifier })
        Backend = $(if ($hasNative) { 'DXVA2-full-DWORD-mismatch' } elseif ($hasCmm) { 'ControlMyMonitor-one-byte-mismatch' } else { 'unavailable' })
        NativeReadable = $hasNative
        CmmValue = $cmmValue
    }
}
function Clear-InputVisualConfirmations([string]$Reason) {
    $script:Settings.InputVisualConfirmationDeviceId = ''
    $script:Settings.DisplayPortVisualConfirmedCode = ''
    $script:Settings.HdmiVisualConfirmedCode = ''
    $script:Settings.DisplayPortVisualConfirmedAt = ''
    $script:Settings.HdmiVisualConfirmedAt = ''
    $script:Settings.DisplayPortConfirmMethod = ''
    $script:Settings.HdmiConfirmMethod = ''
    $script:Settings.InputValuesConfirmed = $false
    $script:Settings.InputMappingReviewed = $false
    $script:Settings.LastMode = 'UNKNOWN'
    Write-AppLog ('Cleared both physical input confirmations and invalidated the نمایشگر ورودی input map: ' + $Reason)
}

function Test-InputVisualConfirmation([string]$Mode, [string]$DeviceId) {
    if ([string]::IsNullOrWhiteSpace($DeviceId) -or
        -not ([string]$script:Settings.InputVisualConfirmationDeviceId).Equals($DeviceId, [StringComparison]::OrdinalIgnoreCase)) { return $false }
    if ($Mode -eq 'DP') {
        return ([string]$script:Settings.DisplayPortVisualConfirmedCode -eq [string]$script:Settings.DisplayPortInputValue -and -not [string]::IsNullOrWhiteSpace([string]$script:Settings.DisplayPortVisualConfirmedAt))
    }
    if ($Mode -eq 'HDMI') {
        return ([string]$script:Settings.HdmiVisualConfirmedCode -eq [string]$script:Settings.HdmiInputValue -and -not [string]::IsNullOrWhiteSpace([string]$script:Settings.HdmiVisualConfirmedAt))
    }
    return $false
}

function Clear-InputVisualConfirmationForMode([string]$Mode, [string]$Reason) {
    # A rejected input means the configured mapping is not trustworthy. Clear BOTH
    # confirmations and block all profile switching until both physical inputs are retested.
    Clear-InputVisualConfirmations ($Mode + ' input was not physically confirmed: ' + $Reason)
    Save-Settings
}

function Confirm-InputSwitch([string]$Mode, [string]$FriendlyName, [string]$DeviceId, $Readback, [switch]$ForceVisualConfirmation, [switch]$AcceptExactReadback) {
    # Automatic setup may satisfy the forced confirmation with an exact full-width DXVA2 read-back; anything
    # less exact still falls through to the physical Yes/No question below.
    if ($ForceVisualConfirmation -and $AcceptExactReadback -and (Set-InputConfirmationFromReadback $Mode $DeviceId $Readback)) { return $true }
    if ($Readback -and $Readback.Verified -and -not $ForceVisualConfirmation) { return $true }
    $hasLiveMismatch = [bool]($Readback -and $Readback.Readable -and -not $Readback.Verified)
    $hasSavedVisualConfirmation = Test-InputVisualConfirmation $Mode $DeviceId
    # A confirmation that was derived from an exact read-back proves the monitor DOES report this input
    # correctly, so a later mismatch or unreadable value is a real failure, not a known-bad monitor quirk.
    $savedMethod = if ($Mode -eq 'DP') { [string]$script:Settings.DisplayPortConfirmMethod } else { [string]$script:Settings.HdmiConfirmMethod }
    if ($hasSavedVisualConfirmation -and -not $ForceVisualConfirmation -and $savedMethod -ne 'readback') {
        # The device + exact VCP candidate were physically calibrated by the user for this source.
        # نمایشگر ورودی reports a non-standard live VCP value on this link; do not roll back a working input
        # solely because DXVA2/CMM returns the same known-bad value on every switch.
        Write-AppLog ($Mode + ' input accepted from persistent, device-bound visual calibration; live DDC mismatch remains diagnostic only.')
        return $true
    }

    $expectedCode = if ($Mode -eq 'DP') { [string]$script:Settings.DisplayPortInputValue } else { [string]$script:Settings.HdmiInputValue }
    $inputLabel = if ($Mode -eq 'DP') { 'DisplayPort' } else { 'HDMI / CONSOLE' }
    $visibleSignal = if ($Mode -eq 'DP') { 'باید تصویر دسکتاپ رایانه روی نمایشگر ورودی دیده شود.' } else { 'باید تصویر کنسول روی نمایشگر ورودی دیده شود.' }
    $readbackText = if ($Readback -and $Readback.Readable) {
        'خواندن DDC/CI با فرمان انتخاب‌شده مطابقت ندارد. مقدار خام DXVA2: ' + $Readback.CurrentValueHex + '؛ مقدار یک‌بایتی ControlMyMonitor: ' + $(if ($null -ne $Readback.CmmValue) { '0x{0:X2}' -f [uint32]$Readback.CmmValue } else { 'در دسترس نیست' }) + '.'
    } else { 'مانیتور مقدار جاری ورودی را از طریق DDC/CI به‌طور قابل اتکا گزارش نکرد.' }
    $question = "فرمان $inputLabel ($expectedCode) به مانیتور ارسال شد، اما مقدار DDC/CI قابل تأیید قطعی نیست.`r`n`r`n$visibleSignal`r`n$readbackText`r`n`r`nفقط اگر تصویر مورد انتظار واقعاً روی نمایشگر انتخاب‌شده دیده می‌شود، Yes را انتخاب کن. اگر No بزنی، هر دو کالیبراسیون DP و HDMI و نقشه ورودی باطل می‌شوند؛ برای فعال‌شدن دوباره تعویض باید کدها را ذخیره و هر دو سیگنال را از نو آزمایش کنی."
    $answer = Show-Message $question 'PCDisplaySwitch · تأیید ورودی مانیتور' 'YesNo' 'Warning'
    if ($answer -ne [System.Windows.MessageBoxResult]::Yes) {
        Clear-InputVisualConfirmationForMode $Mode 'user reported that the expected physical input signal is not visible.'
        $script:Settings.LastMode = 'UNKNOWN'
        Save-Settings
        Write-AppLog ($Mode + ' input was not visually confirmed; its cached calibration was invalidated and the profile is UNKNOWN.')
        return $false
    }

    if (-not ([string]$script:Settings.InputVisualConfirmationDeviceId).Equals($DeviceId, [StringComparison]::OrdinalIgnoreCase)) {
        Clear-InputVisualConfirmations 'نمایشگر ورودی physical monitor identity changed before visual confirmation.'
        $script:Settings.InputVisualConfirmationDeviceId = $DeviceId
    }
    if ($Mode -eq 'DP') {
        $script:Settings.DisplayPortVisualConfirmedCode = [string]$script:Settings.DisplayPortInputValue
        $script:Settings.DisplayPortVisualConfirmedAt = (Get-Date).ToString('o')
        $script:Settings.DisplayPortConfirmMethod = 'visual'
    } else {
        $script:Settings.HdmiVisualConfirmedCode = [string]$script:Settings.HdmiInputValue
        $script:Settings.HdmiVisualConfirmedAt = (Get-Date).ToString('o')
        $script:Settings.HdmiConfirmMethod = 'visual'
    }
    $script:Settings.InputVisualConfirmationDeviceId = $DeviceId
    $dpConfirmed = Test-InputVisualConfirmation 'DP' $DeviceId
    $hdmiConfirmed = Test-InputVisualConfirmation 'HDMI' $DeviceId
    $script:Settings.InputValuesConfirmed = $true
    $script:Settings.InputMappingReviewed = [bool]($dpConfirmed -and $hdmiConfirmed)
    if ($script:Settings.InputMappingReviewed) {
        Write-AppLog 'Both نمایشگر ورودی physical inputs have been individually confirmed by visible PC and Console signals; the input map is now reviewed.'
    } else {
        Write-AppLog ($Mode + ' input was visually confirmed, but the other input still needs a separate physical signal test before profile switching is enabled.')
    }
    Save-Settings
    Write-AppLog ($Mode + ' input was visually confirmed for نمایشگر ورودی device ID ' + $DeviceId + ' and input code ' + $expectedCode + '. This is a user-confirmed visible signal, not a DDC/CI read-back verification.')
    return $true
}

function Get-Displays {
    # DeviceId is the physical monitor identity; GDI names are transient and may be reassigned.
    return @([PCDisplaySwitchNative.Native]::EnumerateDisplays() | Sort-Object @{ Expression = { if ($_.AttachedToDesktop) { 0 } else { 1 } } })
}

function Get-PrimaryDisplay {
    $primaryDisplays = @(Get-Displays | Where-Object { $_.AttachedToDesktop -and $_.IsPrimary } | Select-Object -First 1)
    if ($primaryDisplays.Count -gt 0) { return $primaryDisplays[0] }
    return $null
}

function Wait-PrimaryDisplay([string]$DeviceId, [int]$TimeoutMs = 6000) {
    if ([string]::IsNullOrWhiteSpace($DeviceId)) { return $false }
    $watch = [Diagnostics.Stopwatch]::StartNew()
    do {
        $display = Get-Displays | Where-Object { $_.DeviceId -and $_.DeviceId.Equals($DeviceId, [StringComparison]::OrdinalIgnoreCase) } | Select-Object -First 1
        if ($display -and $display.AttachedToDesktop -and $display.IsPrimary) { return $true }
        Invoke-WorkflowYield 250
    } while ($watch.ElapsedMilliseconds -lt $TimeoutMs)
    return $false
}

function Set-PrimaryDisplay([string]$ToolPath, [string]$DeviceId, [string]$Label) {
    if ([string]::IsNullOrWhiteSpace($DeviceId)) { throw ($Label + ': شناسه فیزیکی نمایشگر اصلی مشخص نیست.') }
    $target = Get-Displays | Where-Object { $_.DeviceId -and $_.DeviceId.Equals($DeviceId, [StringComparison]::OrdinalIgnoreCase) } | Select-Object -First 1
    if (-not $target -or -not $target.AttachedToDesktop) { throw ($Label + ': نمایشگر هدف در دسکتاپ فعال ویندوز نیست.') }
    if ($target.IsPrimary) {
        Write-AppLog ($Label + ': target is already the Windows primary display.')
        return $true
    }
    Write-AppLog ($Label + ': setting primary display by physical Monitor ID: ' + $DeviceId)
    $result = Invoke-ExternalTool $ToolPath @('/SetPrimary', $DeviceId)
    if ($result.ExitCode -ne 0) { throw ($Label + ': MultiMonitorTool /SetPrimary failed. Exit=' + $result.ExitCode + '; ' + $result.StdErr) }
    if (-not (Wait-PrimaryDisplay $DeviceId 7000)) { throw ($Label + ': command returned zero, but Windows did not confirm the requested primary display.') }
    Write-AppLog ($Label + ': Windows confirmed the requested primary display.')
    return $true
}

function Get-PCDSPrimaryPlan($First, $Second, [string]$Mode) {
    # Pure decision function (no Windows calls): decides whether the first monitor must be made primary.
    # Never guesses: any unidentified or detached monitor results in 'None' with a reason.
    $none = { param($reason) [pscustomobject]@{ Action = 'None'; Reason = $reason; TargetDeviceId = '' } }
    if ($Mode -eq 'PS5') { return (& $none 'console-mode') }
    if (-not $First) { return (& $none 'first-unidentified') }
    if (-not $Second) { return (& $none 'second-unidentified') }
    if ([string]::IsNullOrWhiteSpace([string]$First.DeviceId)) { return (& $none 'first-no-device-id') }
    if ([string]$First.DeviceId -eq [string]$Second.DeviceId) { return (& $none 'roles-collapsed') }
    if (-not $First.AttachedToDesktop) { return (& $none 'first-detached') }
    if (-not $Second.AttachedToDesktop) { return (& $none 'second-detached') }
    if ($First.IsPrimary) { return (& $none 'already-primary') }
    return [pscustomobject]@{ Action = 'SetPrimary'; Reason = 'first-not-primary'; TargetDeviceId = [string]$First.DeviceId }
}

function Invoke-PrimaryReconcile([string]$Label) {
    $first = Find-SelectedDisplay $script:Settings.AsusFriendlyName $script:Settings.AsusDeviceId $script:Settings.AsusGdiName
    $second = Find-SelectedDisplay $script:Settings.SecondaryFriendlyName $script:Settings.SecondaryDeviceId $script:Settings.SecondaryGdiName
    $plan = Get-PCDSPrimaryPlan $first $second ([string]$script:Settings.LastMode)
    if ($plan.Action -ne 'SetPrimary') {
        if ($plan.Reason -eq 'already-primary') { $script:PrimaryReconcileFailures = 0 }
        if ($plan.Reason -ne $script:LastPrimaryPlanReason) {
            Write-AppLog ($Label + ': primary-display check: ' + $plan.Reason + '; no change made.')
            $script:LastPrimaryPlanReason = $plan.Reason
        }
        return $plan
    }
    $script:LastPrimaryPlanReason = ''
    $tool = Get-MultiMonitorToolPath
    if (-not $tool) {
        Write-AppLog ($Label + ': both monitors are active but MultiMonitorTool is not installed yet; primary was not changed.')
        return [pscustomobject]@{ Action = 'None'; Reason = 'tool-missing'; TargetDeviceId = '' }
    }
    $null = Set-PrimaryDisplay $tool $plan.TargetDeviceId ($Label + ' first-monitor primary')
    $script:PrimaryReconcileFailures = 0
    return $plan
}

function Enable-FirstMonitorPrimary([string]$Label) {
    # If both selected monitors are active (and Console mode is not intentionally active),
    # make the first monitor the Windows primary/main display.
    if (-not [bool]$script:Settings.EnforceFirstMonitorPrimary) { return $false }   # opt-out in settings.json
    $plan = Invoke-PrimaryReconcile $Label
    if ($plan.Action -ne 'SetPrimary') { return $false }
    try { Refresh-MonitorUi } catch { }
    return $true
}

function Restore-FirstMonitorPrimaryAfterLayoutLoad($Snapshot, [System.Collections.Generic.List[string]]$Errors, [string]$Label) {
    # /LoadConfig replays a saved layout and can change which display is primary. After an emergency
    # layout load, re-assert the first monitor as primary unless the state being restored is Console mode.
    try {
        if ($Snapshot -and [string]$Snapshot.Mode -eq 'PS5') { return }
        $first = Find-SelectedDisplay $script:Settings.AsusFriendlyName $script:Settings.AsusDeviceId $script:Settings.AsusGdiName
        $second = Find-SelectedDisplay $script:Settings.SecondaryFriendlyName $script:Settings.SecondaryDeviceId $script:Settings.SecondaryGdiName
        $plan = Get-PCDSPrimaryPlan $first $second 'PC'
        if ($plan.Action -ne 'SetPrimary') { return }
        $tool = Get-MultiMonitorToolPath
        if ($tool) { $null = Set-PrimaryDisplay $tool $plan.TargetDeviceId ($Label + ' primary re-assert') }
    } catch { $Errors.Add($Label + ': could not re-assert the first monitor as primary after the layout load: ' + $_.Exception.Message) }
}

function Request-PrimaryReconcile {
    # Debounce: a display change usually produces several WM_DISPLAYCHANGE messages in a burst.
    if (-not $script:DisplayChangeTimer) { return }
    $script:PrimaryReconcileRetry = 0
    $script:DisplayChangeTimer.Stop()
    $script:DisplayChangeTimer.Interval = [TimeSpan]::FromMilliseconds(2000)
    $script:DisplayChangeTimer.Start()
}

function Invoke-DisplayChangeReconcile {
    if ($script:DisplayChangeTimer) { $script:DisplayChangeTimer.Stop() }
    if (-not [bool]$script:Settings.EnforceFirstMonitorPrimary) { return }
    $rearm = {
        param([int]$Ms)
        if ($script:DisplayChangeTimer) { $script:DisplayChangeTimer.Interval = [TimeSpan]::FromMilliseconds($Ms); $script:DisplayChangeTimer.Start() }
    }
    # Never touch the display while a profile switch is running, or before startup finished.
    if ($script:SwitchInProgress -or $script:WorkflowActive -or -not $script:StartupReady) {
        if ($script:PrimaryReconcileRetry -lt 20) { $script:PrimaryReconcileRetry++; & $rearm 3000 }
        return
    }
    if ($script:PrimaryReconcileFailures -ge 3) { return }
    try {
        $plan = Invoke-PrimaryReconcile 'Display change'
        if ($plan.Action -eq 'SetPrimary') { try { Refresh-MonitorUi } catch { } }
        elseif ($plan.Reason -in @('first-detached', 'second-detached', 'first-unidentified', 'second-unidentified') -and $script:PrimaryReconcileRetry -lt 3) {
            # Windows may report a monitor late after a hot-plug; re-check a few times, then stop polling.
            $script:PrimaryReconcileRetry++
            & $rearm 3000
        }
    } catch {
        $script:PrimaryReconcileFailures++
        Write-AppLog ('Automatic primary-display correction failed (' + $script:PrimaryReconcileFailures + '/3): ' + $_.Exception.Message)
        if ($script:PrimaryReconcileFailures -lt 3) { & $rearm 4000 }
        else { Write-AppLog 'Automatic primary-display correction is paused until the next profile switch or restart.' }
    }
}

function Start-DisplayChangeWatcher {
    if ($script:DisplayChangeHook) { return }
    $interop = New-Object System.Windows.Interop.WindowInteropHelper -ArgumentList $Window
    $handle = $interop.EnsureHandle()
    $script:DisplayChangeSource = [System.Windows.Interop.HwndSource]::FromHwnd($handle)
    if (-not $script:DisplayChangeSource) { throw 'The main window handle is not available for display-change monitoring.' }
    $script:DisplayChangeTimer = New-Object System.Windows.Threading.DispatcherTimer
    $script:DisplayChangeTimer.Add_Tick({ Invoke-DisplayChangeReconcile })
    $script:DisplayChangeHook = [System.Windows.Interop.HwndSourceHook]{
        param($hwnd, $msg, $wParam, $lParam, [ref]$handled)
        if ($msg -eq 0x007E) { Request-PrimaryReconcile }   # WM_DISPLAYCHANGE
        return [IntPtr]::Zero
    }
    $script:DisplayChangeSource.AddHook($script:DisplayChangeHook)
}

function Stop-DisplayChangeWatcher {
    try { if ($script:DisplayChangeTimer) { $script:DisplayChangeTimer.Stop() } } catch { }
    try { if ($script:DisplayChangeSource -and $script:DisplayChangeHook) { $script:DisplayChangeSource.RemoveHook($script:DisplayChangeHook) } } catch { }
    $script:DisplayChangeHook = $null
    $script:DisplayChangeSource = $null
    $script:DisplayChangeTimer = $null
}

function Move-AllWindowsToPrimary([string]$ToolPath, [string]$Label) {
    $primary = Get-PrimaryDisplay
    if (-not $primary -or -not $primary.AttachedToDesktop -or [string]::IsNullOrWhiteSpace([string]$primary.GdiName)) {
        throw ($Label + ': Windows primary display could not be resolved to an active monitor.')
    }

    # Prefer the native workspace-aware mover. MultiMonitorTool is a fallback only for
    # windows that could not be moved natively; a second native pass verifies the result.
    $native = [PCDisplaySwitchNative.Native]::MoveVisibleWindowsToDisplay([string]$primary.GdiName)
    if ($native.Failed -gt 0 -or ($native.SettingsWindowsFound -gt 0 -and $native.SettingsWindowsOnTarget -lt $native.SettingsWindowsFound)) {
        Write-AppLog ($Label + ': native window placement had unresolved windows; trying MultiMonitorTool fallback. failed=' + $native.Failed + '; Settings=' + $native.SettingsWindowsOnTarget + '/' + $native.SettingsWindowsFound + '.')
        $mmt = Invoke-ExternalTool $ToolPath @('/MoveWindow', 'Primary', 'All')
        if ($mmt.ExitCode -ne 0) { Write-AppLog ($Label + ': MultiMonitorTool fallback returned exit ' + $mmt.ExitCode + ': ' + $mmt.StdErr) }
        Invoke-WorkflowYield 250
        $native = [PCDisplaySwitchNative.Native]::MoveVisibleWindowsToDisplay([string]$primary.GdiName)
    }

    Write-AppLog ($Label + ': native window placement examined=' + $native.Examined + '; moved=' + $native.Moved + '; failed=' + $native.Failed + '; Settings/UWP found=' + $native.SettingsWindowsFound + '; Settings/UWP on target=' + $native.SettingsWindowsOnTarget + '.')
    foreach ($errorText in $native.Errors) { Write-AppLog ($Label + ': window placement warning: ' + $errorText) }

    if ($native.SettingsWindowsFound -gt 0 -and $native.SettingsWindowsOnTarget -lt $native.SettingsWindowsFound) {
        throw ($Label + ': Windows Settings/UWP frame was detected but could not be confirmed on the target display (' + $native.SettingsWindowsOnTarget + '/' + $native.SettingsWindowsFound + ').')
    }
    return ($native.Failed -eq 0)
}

function Save-PCWindowLayout {
    $pcPrimaryId = Ensure-PcPrimaryDeviceId
    $primary = Get-PrimaryDisplay
    if (-not $primary -or -not $primary.DeviceId.Equals($pcPrimaryId, [StringComparison]::OrdinalIgnoreCase)) {
        throw 'پنجره‌ها فقط وقتی ذخیره می‌شوند که نمایشگر اصلی واقعاً روی پروفایل PC باشد.'
    }

    $asus = Find-SelectedDisplay $script:Settings.AsusFriendlyName $script:Settings.AsusDeviceId $script:Settings.AsusGdiName
    if (-not $asus -or -not $asus.AttachedToDesktop) { throw 'نمایشگر ورودی برای ثبت موقعیت پنجره‌ها در پروفایل PC فعال نیست.' }
    $dpValue = Convert-InputCodeToValue ([string]$script:Settings.DisplayPortInputValue)
    $inputInfo = Wait-MonitorInputValue $asus.FriendlyName $asus.DeviceId $asus.GdiName $dpValue 2500
    if (-not (Confirm-InputSwitch 'DP' $asus.FriendlyName $asus.DeviceId $inputInfo)) {
        throw 'ورودی DisplayPort از نظر تصویری تأیید نشد؛ موقعیت پنجره‌ها ذخیره نشد.'
    }

    $items = @([PCDisplaySwitchNative.Native]::CaptureUserWindowPlacements())
    $payload = [ordered]@{
        SchemaVersion = 2
        CoordinateSpace = 'ScreenPixels'
        CapturedAt = (Get-Date).ToString('o')
        PcPrimaryDeviceId = $pcPrimaryId
        Windows = $items
    }
    $temporaryPath = $PcWindowLayoutPath + '.tmp'
    $backupPath = $PcWindowLayoutPath + '.bak'
    $json = ConvertTo-Json -InputObject $payload -Depth 7
    [System.IO.File]::WriteAllText($temporaryPath, $json, [System.Text.UTF8Encoding]::new($true))
    if ([System.IO.File]::Exists($PcWindowLayoutPath)) {
        try { Copy-Item -LiteralPath $PcWindowLayoutPath -Destination $backupPath -Force } catch { Write-AppLog ('Window layout backup warning: ' + $_.Exception.Message) }
    }
    Move-Item -LiteralPath $temporaryPath -Destination $PcWindowLayoutPath -Force
    Write-AppLog ('Captured PC window layout: ' + $items.Count + ' visible top-level windows. Screen coordinates and original monitor IDs are stored; SystemSettings/ApplicationFrameHost windows are included when open.')
    return $items.Count
}

function Restore-PCWindowLayout {
    if (-not (Test-Path -LiteralPath $PcWindowLayoutPath -PathType Leaf)) {
        Write-AppLog 'No per-window PC snapshot exists; current primary placement was retained.'
        return [pscustomobject]@{ Found = $false; Captured = 0; Restored = 0; Failed = 0 }
    }
    $item = Get-Item -LiteralPath $PcWindowLayoutPath
    if ($item.Length -gt 5MB) { throw 'PC window layout snapshot exceeds the permitted size.' }
    $document = Get-Content -LiteralPath $PcWindowLayoutPath -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop
    if ([int]$document.SchemaVersion -ne 2 -or [string]$document.CoordinateSpace -ne 'ScreenPixels' -or $null -eq $document.Windows) {
        Write-AppLog 'Saved per-window snapshot uses an older/unknown coordinate schema. Skipping optional window restore; display profile will still be applied.'
        return [pscustomobject]@{ Found = $false; Captured = 0; Restored = 0; Failed = 0 }
    }
    $expectedPrimary = [string]$script:Settings.PcPrimaryDeviceId
    if ($expectedPrimary -and -not ([string]$document.PcPrimaryDeviceId).Equals($expectedPrimary, [StringComparison]::OrdinalIgnoreCase)) {
        Write-AppLog 'Saved PC window snapshot belongs to a different physical primary monitor; it was not applied.'
        return [pscustomobject]@{ Found = $false; Captured = 0; Restored = 0; Failed = 0 }
    }

    $captured = @($document.Windows)
    if ($captured.Count -gt 250) { throw 'PC window layout contains more than 250 entries; refusing an unbounded restore.' }
    $restored = 0
    $failed = 0
    $availableDisplays = @(Get-Displays | Where-Object { $_.AttachedToDesktop })
    $primaryDisplay = $availableDisplays | Where-Object { $_.IsPrimary } | Select-Object -First 1
    foreach ($windowPlacement in $captured) {
        try {
            if ([int]$windowPlacement.Width -lt 80 -or [int]$windowPlacement.Height -lt 60 -or [int]$windowPlacement.Width -gt 16384 -or [int]$windowPlacement.Height -gt 16384 -or [Math]::Abs([int]$windowPlacement.X) -gt 100000 -or [Math]::Abs([int]$windowPlacement.Y) -gt 100000) { $failed++; Write-AppLog 'Skipped invalid saved window geometry.'; continue }
            $restoreMonitorName = [string]$windowPlacement.MonitorDeviceName
            $monitorExists = $availableDisplays | Where-Object { [string]$_.GdiName -ieq $restoreMonitorName } | Select-Object -First 1
            $restoreX = [int]$windowPlacement.X; $restoreY = [int]$windowPlacement.Y
            $restoreWidth = [int]$windowPlacement.Width; $restoreHeight = [int]$windowPlacement.Height
            if (-not $monitorExists -and $primaryDisplay) {
                $restoreMonitorName = [string]$primaryDisplay.GdiName
                $screen = [System.Windows.Forms.Screen]::AllScreens | Where-Object { $_.DeviceName -ieq $restoreMonitorName } | Select-Object -First 1
                if ($screen) { $bounds = $screen.WorkingArea; $restoreWidth = [Math]::Min($restoreWidth,$bounds.Width); $restoreHeight = [Math]::Min($restoreHeight,$bounds.Height); $restoreX = [Math]::Max($bounds.Left,[Math]::Min($restoreX,$bounds.Right-$restoreWidth)); $restoreY = [Math]::Max($bounds.Top,[Math]::Min($restoreY,$bounds.Bottom-$restoreHeight)) }
                Write-AppLog ('Saved monitor unavailable; restoring window on current primary display: ' + $restoreMonitorName)
            }
            $success = [PCDisplaySwitchNative.Native]::RestoreUserWindowPlacement(
                [int64]$windowPlacement.Handle,
                [int]$windowPlacement.ProcessId,
                [string]$windowPlacement.ProcessName,
                [string]$windowPlacement.ClassName,
                [string]$windowPlacement.WindowTitle,
                $restoreMonitorName,
                $restoreX,
                $restoreY,
                $restoreWidth,
                $restoreHeight,
                [int]$windowPlacement.ShowCommand,
                [int]$windowPlacement.Flags
            )
            if ($success) { $restored++ } else { $failed++ }
        } catch { $failed++; Write-AppLog ('Window restore warning: ' + $_.Exception.Message) }
    }
    Write-AppLog ('PC window layout restoration: captured=' + $captured.Count + '; restored=' + $restored + '; unavailable/failed=' + $failed + '.')
    return [pscustomobject]@{ Found = $true; Captured = $captured.Count; Restored = $restored; Failed = $failed }
}

function Start-PS5WindowPlacementWatcher {
    if ($script:WindowPlacementTimer) { return }
    $timer = New-Object System.Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds(1500)
    $timer.Add_Tick({
        try {
            if ([string]$script:Settings.LastMode -ne 'PS5') { return }
            $secondary = Find-SelectedDisplay $script:Settings.SecondaryFriendlyName $script:Settings.SecondaryDeviceId $script:Settings.SecondaryGdiName
            if (-not $secondary -or -not $secondary.AttachedToDesktop -or -not $secondary.IsPrimary) { return }
            $summary = [PCDisplaySwitchNative.Native]::MoveVisibleWindowsToDisplay([string]$secondary.GdiName)

            # Keep polling bounded; the native mover only touches windows whose monitor differs.
            # This avoids moving already-correct windows on every timer tick.

            # Windows Settings may create/recreate its ApplicationFrameHost window after activation.
            # If native positioning cannot verify it, ask MultiMonitorTool once as a bounded fallback,
            # then re-run native placement/read-back. Never change display topology or NVIDIA settings.
            $settingsPending = ($summary.SettingsWindowsFound -gt 0 -and
                $summary.SettingsWindowsOnTarget -lt $summary.SettingsWindowsFound)
            $fallbackDue = ((Get-Date) - $script:LastSettingsMoveFallbackAt).TotalSeconds -ge 8
            if ($settingsPending -and $fallbackDue) {
                $toolPath = Get-MultiMonitorToolPath
                if ($toolPath -and (Test-Path -LiteralPath $toolPath -PathType Leaf)) {
                    $script:LastSettingsMoveFallbackAt = Get-Date
                    $fallback = Invoke-ExternalTool $toolPath @('/MoveWindow', 'Primary', 'All')
                    Write-AppLog ('Console Settings relocation fallback: MultiMonitorTool exit=' + $fallback.ExitCode + '.')
                    Invoke-WorkflowYield 20
                    $summary = [PCDisplaySwitchNative.Native]::MoveVisibleWindowsToDisplay([string]$secondary.GdiName)
                }
            }

            if (($summary.Moved -gt 0 -or $summary.SettingsWindowsFound -gt 0) -and ((Get-Date) - $script:LastWindowMoveLogAt).TotalSeconds -ge 5) {
                Write-AppLog ('Console window watcher: moved=' + $summary.Moved + '; failed=' + $summary.Failed + '; Settings/UWP on نمایشگر دوم=' + $summary.SettingsWindowsOnTarget + '/' + $summary.SettingsWindowsFound + '.')
                foreach ($errorText in $summary.Errors) { Write-AppLog ('Console window watcher detail: ' + $errorText) }
                $script:LastWindowMoveLogAt = Get-Date
            }
        } catch { Write-AppLog ('Console window watcher warning: ' + $_.Exception.Message) }
    })
    $script:WindowPlacementTimer = $timer
    $timer.Start()
    Write-AppLog 'Console window placement watcher started (1500 ms); Settings/UWP frames use SetWindowPos first, other windows use native placement, and MultiMonitorTool is a rate-limited fallback.'
}

function Stop-PS5WindowPlacementWatcher {
    if ($script:WindowPlacementTimer) {
        try { $script:WindowPlacementTimer.Stop() } catch { }
        $script:WindowPlacementTimer = $null
        Write-AppLog 'Console window placement watcher stopped.'
    }
}

function Ensure-PcPrimaryDeviceId {
    # Rule: whenever both monitors are active, the FIRST monitor (the selected
    # input-capable display, "نمایشگر ورودی") is the Windows primary/main display.
    $asusId = [string]$script:Settings.AsusDeviceId
    if ([string]::IsNullOrWhiteSpace($asusId)) { throw 'شناسه فیزیکی نمایشگر اول مشخص نیست؛ ابتدا نمایشگرها را انتخاب و ذخیره کن.' }
    $saved = [string]$script:Settings.PcPrimaryDeviceId
    if (-not $saved.Equals($asusId, [StringComparison]::OrdinalIgnoreCase)) {
        Write-AppLog 'PC primary monitor is now always the first monitor (نمایشگر ورودی); stored PC primary ID updated.'
        $script:Settings.PcPrimaryDeviceId = $asusId
        Save-Settings
    }
    return $asusId
}

function Get-GdiDisplayNumber([string]$GdiName) {
    if ($GdiName -match 'DISPLAY(\d+)\s*$') { return [int]$Matches[1] }
    return [int]::MaxValue
}

function Get-OrderedAttachedDisplays($Items) {
    # Deterministic, stable order by Windows display number (\\.\DISPLAY1 before \\.\DISPLAY2, 2 before 10).
    # Sort-Object is not stable in Windows PowerShell 5.1, so the original index is the tie-breaker.
    $index = 0
    $rows = foreach ($d in @($Items)) {
        if ($d -and $d.AttachedToDesktop -and -not [string]::IsNullOrWhiteSpace([string]$d.DeviceId)) {
            [pscustomobject]@{ Number = (Get-GdiDisplayNumber ([string]$d.GdiName)); Index = $index; Display = $d }
        }
        $index++
    }
    return @($rows | Sort-Object Number, Index | ForEach-Object { $_.Display })
}

function Get-AutoRoleAssignment($Items, [string[]]$InputCapableIds = @()) {
    # Pure logic. Monitor 1 (First) is the display that is switched to HDMI for the console and is the
    # Windows primary in PC mode; Monitor 2 (Second) is the one that stays on ("show only on 2").
    #  1) the single display whose DDC/CI reports both DisplayPort and HDMI inputs is Monitor 1;
    #  2) otherwise the lowest Windows display number is Monitor 1.
    $ordered = @(Get-OrderedAttachedDisplays $Items)
    if ($ordered.Count -lt 2) { return [pscustomobject]@{ First = $null; Second = $null; Method = 'need-two-active-displays' } }
    $capable = @($ordered | Where-Object { $InputCapableIds -contains [string]$_.DeviceId })
    if ($capable.Count -eq 1) { $first = $capable[0]; $method = 'ddc-input-capability' }
    else { $first = $ordered[0]; $method = 'display-number' }
    $second = @($ordered | Where-Object { [string]$_.DeviceId -ne [string]$first.DeviceId })[0]
    return [pscustomobject]@{ First = $first; Second = $second; Method = $method }
}

function Resolve-PCDSDisplay($Items, [string]$FriendlyName, [string]$DeviceId, [string]$ExcludeDeviceId = '') {
    # Pure resolver (no Windows calls). Returns Display plus how it was matched:
    #   DeviceId  - exact physical Monitor ID (preferred; attached entry wins)
    #   Name      - the saved model name matches exactly one display by case-insensitive exact name (device ID changed after reconnect)
    #   Ambiguous - several displays match the saved model name; never guess between them
    #   None      - nothing matches
    $pool = @($Items | Where-Object { $_ -and (-not $ExcludeDeviceId -or -not $_.DeviceId -or -not ([string]$_.DeviceId).Equals($ExcludeDeviceId, [StringComparison]::OrdinalIgnoreCase)) })
    if (-not [string]::IsNullOrWhiteSpace($DeviceId)) {
        $byId = @($pool | Where-Object { $_.DeviceId -and ([string]$_.DeviceId).Equals($DeviceId, [StringComparison]::OrdinalIgnoreCase) })
        if ($byId.Count -gt 0) {
            $best = $byId | Sort-Object @{ Expression = { if ($_.AttachedToDesktop) { 0 } else { 1 } } } | Select-Object -First 1
            return [pscustomobject]@{ Display = $best; Match = 'DeviceId' }
        }
    }
    if (-not [string]::IsNullOrWhiteSpace($FriendlyName)) {
        $byName = @($pool | Where-Object { $_.FriendlyName -and ([string]$_.FriendlyName).Equals($FriendlyName, [StringComparison]::OrdinalIgnoreCase) })
        if ($byName.Count -eq 1) { return [pscustomobject]@{ Display = $byName[0]; Match = 'Name' } }
        if ($byName.Count -gt 1) { return [pscustomobject]@{ Display = $null; Match = 'Ambiguous' } }
    }
    return [pscustomobject]@{ Display = $null; Match = 'None' }
}

function Find-SelectedDisplay([string]$FriendlyName, [string]$DeviceId, [string]$GdiName) {
    # GdiName is kept for call-site compatibility only: DISPLAYn aliases are reassigned by Windows and
    # cannot tell two identical monitor models apart, so they are never used to pick a monitor.
    $resolved = Resolve-PCDSDisplay @(Get-Displays) $FriendlyName $DeviceId
    if ($resolved.Match -eq 'Ambiguous') {
        $warning = 'Ambiguous monitor identity for saved model "' + $FriendlyName + '": several displays match; none was selected.'
        if ($warning -ne $script:LastIdentityWarning) { Write-AppLog $warning; $script:LastIdentityWarning = $warning }
    }
    return $resolved.Display
}

function Test-DisplayAttached([string]$FriendlyName, [string]$DeviceId, [string]$GdiName) {
    $display = Find-SelectedDisplay $FriendlyName $DeviceId $GdiName
    return [bool]($display -and $display.AttachedToDesktop)
}

function Wait-DisplayAttached([string]$FriendlyName, [string]$DeviceId, [string]$GdiName, [bool]$ExpectedAttached, [int]$TimeoutMs = 9000) {
    $watch = [Diagnostics.Stopwatch]::StartNew()
    do {
        # A missing monitor record is UNKNOWN, not proof that Windows detached the display.
        $display = Find-SelectedDisplay $FriendlyName $DeviceId $GdiName
        if ($display -and ([bool]$display.AttachedToDesktop -eq $ExpectedAttached)) { return $true }
        Invoke-WorkflowYield 350
    } while ($watch.ElapsedMilliseconds -lt $TimeoutMs)
    return $false
}

function Save-PCLayout([switch]$Force, [switch]$AutoConfirm) {
    Set-WorkflowStep 1 'بررسی وضعیت دو نمایشگر' 'تأیید فعال بودن هر دو نمایشگر در Windows.'
    $asus = Find-SelectedDisplay $script:Settings.AsusFriendlyName $script:Settings.AsusDeviceId $script:Settings.AsusGdiName
    $secondary = Find-SelectedDisplay $script:Settings.SecondaryFriendlyName $script:Settings.SecondaryDeviceId $script:Settings.SecondaryGdiName
    if (-not $asus -or -not $secondary) { throw 'هر دو نمایشگر باید پیش از ذخیره چیدمان PC شناسایی شوند.' }
    if (-not $asus.AttachedToDesktop -or -not $secondary.AttachedToDesktop) {
        throw 'Both monitors must currently be active in Windows. Switch to the normal two-monitor PC layout first.'
    }
    if ($script:Settings.LastMode -eq 'PS5') {
        throw 'حالت Console فعال است. قبل از ذخیره چیدمان PC، ابتدا PC MODE را اجرا کن.'
    }
    if (-not $script:Settings.InputValuesConfirmed) {
        throw 'ابتدا مقادیر HDMI و DisplayPort را از DDC/CI بخوان، انتخاب و ذخیره کن؛ سپس چیدمان PC را ذخیره کن.'
    }
    if ($script:Settings.InputValuesConfirmed) {
        Set-WorkflowStep 2 'تأیید ورودی DisplayPort' 'بررسی VCP و در صورت نیاز تأیید تصویری ورودی PC.'
        $expectedDpValue = Convert-InputCodeToValue ([string]$script:Settings.DisplayPortInputValue)
        $currentInputInfo = Wait-MonitorInputValue $asus.FriendlyName $asus.DeviceId $asus.GdiName $expectedDpValue 2500
        if (-not (Confirm-InputSwitch 'DP' $asus.FriendlyName $asus.DeviceId $currentInputInfo -ForceVisualConfirmation -AcceptExactReadback:$AutoConfirm)) {
            throw 'ورودی فعلی نمایشگر به‌عنوان DisplayPort تأیید نشد؛ چیدمان PC ذخیره نشد.'
        }
    }
    if (Test-Path -LiteralPath $PcLayoutPath) {
        if (-not $Force -and $script:Settings.PclayoutSaved) { return }
        $backupPath = $PcLayoutPath + '.' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.bak'
        Copy-Item -LiteralPath $PcLayoutPath -Destination $backupPath -Force
    }
    Set-WorkflowStep 3 'ذخیره چیدمان Windows' 'ثبت توپولوژی فعلی و نمایشگر اصلی PC در فایل بازیابی.'
    $tool = Get-MultiMonitorToolPath
    if (-not $tool) { $tool = Install-MultiMonitorTool }
    # Both monitors are active here: make the first monitor primary before the layout is captured.
    $null = Set-PrimaryDisplay $tool (Ensure-PcPrimaryDeviceId) 'Save PC layout'
    $result = Invoke-ExternalTool $tool @('/SaveConfig', $PcLayoutPath)
    if ($result.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $PcLayoutPath) -or (Get-Item -LiteralPath $PcLayoutPath).Length -lt 20) {
        throw "Could not save Windows monitor layout. Tool exit code: $($result.ExitCode). $($result.StdErr)"
    }
    $script:Settings.PcPrimaryDeviceId = [string]$asus.DeviceId
    Write-AppLog ('Saved PC primary monitor ID (first monitor): ' + $script:Settings.PcPrimaryDeviceId)
    $script:Settings.PclayoutSaved = $true
    Save-Settings
    Set-WorkflowStep 4 'ثبت نهایی چیدمان' 'فایل چیدمان و شناسه نمایشگر اصلی ذخیره شدند.'
    Write-AppLog 'Current dual-monitor PC layout saved. This file is used for recovery.'
}

function Refresh-MonitorUi {
    Set-WorkflowStep 1 'اسکن خروجی‌های Windows' 'دریافت فهرست نمایشگرهای قابل‌شناسایی.'
    $items = @(Get-Displays)
    Set-WorkflowStep 2 'تطبیق شناسه فیزیکی' 'تطبیق شناسه‌های فیزیکی بدون اتکا به DISPLAY1/DISPLAY2 متغیر.'
    $script:DisplayItems = $items
    $script:AsusCombo.ItemsSource = $null
    $script:SecondaryCombo.ItemsSource = $null
    $script:AsusCombo.ItemsSource = $items
    $script:SecondaryCombo.ItemsSource = $items

    # Resolve the SAVED identities. A saved monitor that is missing or ambiguous is left alone: it is
    # never replaced by another display, because that would silently re-bind the role and wipe the
    # layout/input calibration whenever a monitor is temporarily unplugged.
    $asusSaved = [bool]($script:Settings.AsusDeviceId -or $script:Settings.AsusFriendlyName)
    $asusResolved = Resolve-PCDSDisplay $items ([string]$script:Settings.AsusFriendlyName) ([string]$script:Settings.AsusDeviceId)
    $asusSelection = $asusResolved.Display
    if (-not $asusSelection -and -not $asusSaved) { $asusSelection = @(Get-OrderedAttachedDisplays $items)[0] }   # first run only: lowest Windows display number
    if ($asusSelection) { $script:AsusCombo.SelectedItem = $asusSelection }

    $secondarySaved = [bool]($script:Settings.SecondaryDeviceId -or $script:Settings.SecondaryFriendlyName)
    $excludeId = if ($asusSelection) { [string]$asusSelection.DeviceId } else { [string]$script:Settings.AsusDeviceId }
    $secondaryResolved = Resolve-PCDSDisplay $items ([string]$script:Settings.SecondaryFriendlyName) ([string]$script:Settings.SecondaryDeviceId) $excludeId
    $secondarySelection = $secondaryResolved.Display
    if (-not $secondarySelection -and -not $secondarySaved -and $asusSelection) {
        $secondarySelection = @(Get-OrderedAttachedDisplays $items | Where-Object { [string]$_.DeviceId -ne [string]$asusSelection.DeviceId })[0]   # first run only
    }
    if ($secondarySelection) { $script:SecondaryCombo.SelectedItem = $secondarySelection }
    foreach ($pair in @(@('first', $asusSaved, $asusSelection, $asusResolved), @('second', $secondarySaved, $secondarySelection, $secondaryResolved))) {
        if ($pair[1] -and -not $pair[2]) {
            $warning = 'The saved ' + $pair[0] + ' monitor is not currently identifiable (' + $pair[3].Match + '); saved settings were kept unchanged.'
            if ($warning -ne $script:LastIdentityWarning) { Write-AppLog $warning; $script:LastIdentityWarning = $warning }
        }
    }

    $identityChanged = $false
    if ($asusSelection) {
        if ($script:Settings.AsusDeviceId -and $asusSelection.DeviceId) {
            $identityChanged = $identityChanged -or ($script:Settings.AsusDeviceId -ne $asusSelection.DeviceId)
        } elseif ($script:Settings.AsusGdiName) {
            $identityChanged = $identityChanged -or ($script:Settings.AsusGdiName -ne $asusSelection.GdiName)
        }
    }
    if ($secondarySelection) {
        if ($script:Settings.SecondaryDeviceId -and $secondarySelection.DeviceId) {
            $identityChanged = $identityChanged -or ($script:Settings.SecondaryDeviceId -ne $secondarySelection.DeviceId)
        } elseif ($script:Settings.SecondaryGdiName) {
            $identityChanged = $identityChanged -or ($script:Settings.SecondaryGdiName -ne $secondarySelection.GdiName)
        }
    }
    if ($identityChanged) {
        $script:Settings.PclayoutSaved = $false
        $script:Settings.PcPrimaryDeviceId = ''
        $script:Settings.InputValuesConfirmed = $false
        Clear-InputVisualConfirmations 'connected display identity changed.'
        $script:Settings.LastMode = 'UNKNOWN'
        if ($script:DpCombo) { $script:DpCombo.ItemsSource = $null }
        if ($script:HdmiCombo) { $script:HdmiCombo.ItemsSource = $null }
        Write-AppLog 'A connected display identity changed. Saved layout and input mapping require revalidation.'
    }

    if ($asusSelection) {
        $script:Settings.AsusFriendlyName = $asusSelection.FriendlyName
        $script:Settings.AsusDeviceId = $asusSelection.DeviceId
        if ($asusSelection.AttachedToDesktop -or [string]::IsNullOrWhiteSpace([string]$script:Settings.AsusGdiName)) {
            $script:Settings.AsusGdiName = $asusSelection.GdiName
        }
    }
    if ($secondarySelection) {
        $script:Settings.SecondaryFriendlyName = $secondarySelection.FriendlyName
        $script:Settings.SecondaryDeviceId = $secondarySelection.DeviceId
        $script:Settings.SecondaryGdiName = $secondarySelection.GdiName
    }
    Set-WorkflowStep 3 'به‌روزرسانی وضعیت رابط' 'ذخیره وضعیت تشخیص‌داده‌شده و بروزرسانی کارت‌های نمایشگر.'
    Save-Settings
    Update-MonitorCards $items
    Write-AppLog ("Display scan complete: {0} monitor(s) found." -f $items.Count)
}

function Get-DisplayCardDetail($Display) {
    $parts = New-Object System.Collections.Generic.List[string]
    [void]$parts.Add([string]$Display.ShortAdapterName)
    if ($Display.ModeText) { [void]$parts.Add([string]$Display.ModeText) }
    [void]$parts.Add($(if ($Display.AttachedToDesktop) { 'در دسکتاپ فعال' } else { 'در ویندوز غیرفعال' }))
    if ($Display.IsPrimary) { [void]$parts.Add('نمایشگر اصلی') }
    return ($parts -join '  ·  ')
}

function Update-MonitorCards($items) {
    $asus = $null
    $secondary = $null
    if ($script:Settings.AsusDeviceId) { $asus = $items | Where-Object { $_.DeviceId -eq $script:Settings.AsusDeviceId } | Select-Object -First 1 }
    if (-not $asus -and $script:Settings.AsusGdiName) { $asus = $items | Where-Object { $_.GdiName -eq $script:Settings.AsusGdiName } | Select-Object -First 1 }
    if ($script:Settings.SecondaryDeviceId) { $secondary = $items | Where-Object { $_.DeviceId -eq $script:Settings.SecondaryDeviceId } | Select-Object -First 1 }
    if (-not $secondary -and $script:Settings.SecondaryGdiName) { $secondary = $items | Where-Object { $_.GdiName -eq $script:Settings.SecondaryGdiName } | Select-Object -First 1 }

    if ($asus) {
        Set-UiTextBlockText $script:AsusCardName $asus.BestName
        Set-UiTextBlockText $script:AsusCardConnection (Get-DisplayCardDetail $asus)
        $script:AsusCardState.Text = if ($asus.AttachedToDesktop) { 'ACTIVE' } else { 'DISABLED' }
        $script:AsusCardState.Foreground = if ($asus.AttachedToDesktop) { [Windows.Media.Brushes]::LightGreen } else { [Windows.Media.Brushes]::Orange }
    } else {
        Set-UiTextBlockText $script:AsusCardName 'نمایشگر ورودی پیدا نشد'
        Set-UiTextBlockText $script:AsusCardConnection 'اتصال یا انتخاب مانیتور را بررسی کن'
        $script:AsusCardState.Text = 'NOT FOUND'
        $script:AsusCardState.Foreground = [Windows.Media.Brushes]::Orange
    }
    if ($secondary) {
        Set-UiTextBlockText $script:SecondaryCardName $secondary.BestName
        Set-UiTextBlockText $script:SecondaryCardConnection (Get-DisplayCardDetail $secondary)
        $script:SecondaryCardState.Text = if ($secondary.AttachedToDesktop) { 'ACTIVE' } else { 'DISABLED' }
        $script:SecondaryCardState.Foreground = if ($secondary.AttachedToDesktop) { [Windows.Media.Brushes]::LightGreen } else { [Windows.Media.Brushes]::Orange }
    } else {
        Set-UiTextBlockText $script:SecondaryCardName 'نمایشگر دوم Windows پیدا نشد'
        Set-UiTextBlockText $script:SecondaryCardConnection 'اتصال یا انتخاب مانیتور را بررسی کن'
        $script:SecondaryCardState.Text = 'NOT FOUND'
        $script:SecondaryCardState.Foreground = [Windows.Media.Brushes]::Orange
    }
    $script:ModeBadge.Text = if ($script:Settings.LastMode -eq 'PS5' -and [string]$script:Settings.LastPs5Topology -in @('STRICT','NATURAL_DETACH')) { 'CONSOLE · SCREEN 2 ONLY' } elseif ($script:Settings.LastMode -eq 'PS5' -and [string]$script:Settings.LastPs5Topology -eq 'TOPOLOGY_UNKNOWN') { 'CONSOLE · TOPOLOGY UNKNOWN' } elseif ($script:Settings.LastMode -eq 'PS5' -and [string]$script:Settings.LastPs5Topology -eq 'SAFE_FALLBACK') { 'CONSOLE · SAFE FALLBACK' } elseif ($script:Settings.LastMode -eq 'PS5') { 'LAST: CONSOLE' } elseif ($script:Settings.LastMode -eq 'PC') { 'LAST: PC' } else { 'STATUS UNKNOWN' }
}

function Move-WindowToSecondary {
    $safeDisplay = Find-SelectedDisplay $script:Settings.SecondaryFriendlyName $script:Settings.SecondaryDeviceId $script:Settings.SecondaryGdiName
    if ($safeDisplay -and $safeDisplay.AttachedToDesktop -and $Window) {
        $interop = New-Object -TypeName System.Windows.Interop.WindowInteropHelper -ArgumentList $Window
        [void][PCDisplaySwitchNative.Native]::CenterWindowOnDisplay($interop.Handle, $safeDisplay.GdiName)
    }
}

function Save-DeviceSelections {
    Set-WorkflowStep 1 'اعتبارسنجی انتخاب نمایشگرها' 'بررسی انتخاب دو نمایشگر و تمایز شناسه‌های فیزیکی.'
    $asus = $script:AsusCombo.SelectedItem
    $secondary = $script:SecondaryCombo.SelectedItem
    if (-not $asus) { throw 'نمایشگر دارای ورودی قابل‌تغییر انتخاب نشده است.' }
    if (-not $secondary) { throw 'Secondary display is not selected.' }

    # Windows may reuse \.\DISPLAY1 after an output is disabled. Compare physical IDs first.
    if ($asus.DeviceId -and $secondary.DeviceId) {
        if ($asus.DeviceId.Equals($secondary.DeviceId, [StringComparison]::OrdinalIgnoreCase)) {
            throw 'یک نمایشگر به‌عنوان هر دو نقش انتخاب شده است. دو نمایشگر فیزیکی متفاوت را انتخاب کن.'
        }
    } elseif ($asus.GdiName -eq $secondary.GdiName -and $asus.FriendlyName -eq $secondary.FriendlyName) {
        throw 'دو نقش باید به دو نمایشگر فیزیکی متفاوت اختصاص داده شوند.'
    }

    $asusChanged = if ($script:Settings.AsusDeviceId -and $asus.DeviceId) {
        -not $script:Settings.AsusDeviceId.Equals($asus.DeviceId, [StringComparison]::OrdinalIgnoreCase)
    } elseif ($script:Settings.AsusFriendlyName) {
        -not $script:Settings.AsusFriendlyName.Equals($asus.FriendlyName, [StringComparison]::OrdinalIgnoreCase)
    } else { $false }
    $secondaryChanged = if ($script:Settings.SecondaryDeviceId -and $secondary.DeviceId) {
        -not $script:Settings.SecondaryDeviceId.Equals($secondary.DeviceId, [StringComparison]::OrdinalIgnoreCase)
    } elseif ($script:Settings.SecondaryFriendlyName) {
        -not $script:Settings.SecondaryFriendlyName.Equals($secondary.FriendlyName, [StringComparison]::OrdinalIgnoreCase)
    } else { $false }
    $mappingChanged = [bool]($asusChanged -or $secondaryChanged)
    if ($mappingChanged) {
        $script:Settings.PclayoutSaved = $false
        $script:Settings.PcPrimaryDeviceId = ''
        $script:Settings.InputValuesConfirmed = $false
        $script:Settings.InputMappingReviewed = $false
        Clear-InputVisualConfirmations 'selected monitor mapping changed.'
        $script:Settings.LastMode = 'UNKNOWN'
        if ($script:DpCombo) { $script:DpCombo.ItemsSource = $null }
        if ($script:HdmiCombo) { $script:HdmiCombo.ItemsSource = $null }
    }

    Set-WorkflowStep 2 'ذخیره شناسه‌های فیزیکی' 'ذخیره Mapping مانیتورها و حفظ نام GDI قبلی برای بازیابی.'
    $script:Settings.AsusFriendlyName = $asus.FriendlyName
    $script:Settings.AsusDeviceId = $asus.DeviceId
    # Keep نمایشگر ورودی's last PC GDI name while it is detached; Windows may reuse that alias for نمایشگر دوم.
    if ($asus.AttachedToDesktop -or [string]::IsNullOrWhiteSpace([string]$script:Settings.AsusGdiName)) {
        $script:Settings.AsusGdiName = $asus.GdiName
    }
    $script:Settings.SecondaryFriendlyName = $secondary.FriendlyName
    $script:Settings.SecondaryDeviceId = $secondary.DeviceId
    if ($secondary.AttachedToDesktop -or [string]::IsNullOrWhiteSpace([string]$script:Settings.SecondaryGdiName)) {
        $script:Settings.SecondaryGdiName = $secondary.GdiName
    }
    Save-Settings
    if ($mappingChanged) {
        throw 'شناسه فیزیکی نمایشگرها تغییر کرده است. هر دو نمایشگر را در حالت PC فعال کن، ورودی‌ها و چیدمان را دوباره ذخیره کن.'
    }
}

function Convert-InputCodeToValue([string]$Code) {
    if ([string]::IsNullOrWhiteSpace($Code)) { throw 'Input source code is empty.' }
    $normalized = $Code.Trim() -replace '^0x', ''
    $parsed = [uint32]0
    if (-not [uint32]::TryParse($normalized, [System.Globalization.NumberStyles]::HexNumber, [Globalization.CultureInfo]::InvariantCulture, [ref]$parsed)) {
        throw "Invalid VCP input source code: $Code"
    }
    return $parsed
}
function Get-InputSourceSelection([string]$Mode) {
    $combo = if ($Mode -eq 'HDMI') { $script:HdmiCombo } else { $script:DpCombo }
    $manual = if ($Mode -eq 'HDMI') { [string]$script:HdmiCustomCodeText.Text } else { [string]$script:DpCustomCodeText.Text }
    if (-not [string]::IsNullOrWhiteSpace($manual)) {
        $raw = $manual.Trim()
        if ($raw -notmatch '^(?i:0x)[0-9a-f]{1,2}$') {
            throw ("کد دستی {0} باید به شکل هگزادسیمال 0xNN باشد؛ نمونه: 0x0F" -f $Mode)
        }
        $value = Convert-InputCodeToValue $raw
        if ($value -lt 1 -or $value -gt 255) { throw ('VCP input code is out of the valid one-byte range: ' + $raw) }
        return [pscustomobject]@{ Code = ('0x{0:X2}' -f $value); Value = [uint32]$value; Label = 'Manual candidate' }
    }
    $item = $combo.SelectedItem
    if (-not $item) { throw ("برای {0} یک گزینه انتخاب کن یا کد دستی 0xNN را وارد کن." -f $Mode) }
    $value = if ($null -ne $item.PSObject.Properties['Value']) { [uint32]$item.Value } else { Convert-InputCodeToValue ([string]$item.Code) }
    if ($value -lt 1 -or $value -gt 255) { throw ('VCP input code is out of the valid one-byte range: ' + [string]$item.Code) }
    return [pscustomobject]@{ Code = ('0x{0:X2}' -f $value); Value = [uint32]$value; Label = [string]$item.Label }
}

function Read-SelectedDdc {
    Set-WorkflowStep 1 'شناسایی نمایشگر ورودی' 'تطبیق نمایشگر فیزیکی و بررسی دسترسی به DDC/CI.'
    Save-DeviceSelections
    $asus = $script:AsusCombo.SelectedItem
    Write-AppLog 'Reading نمایشگر ورودی DDC/CI capabilities and VCP 0x60...'
    Set-WorkflowStep 2 'خواندن اطلاعات VCP 0x60' 'خواندن قابلیت‌ها و مقدار فعلی؛ هیچ ورودی تغییر نمی‌کند.'
    $info = [PCDisplaySwitchNative.Native]::ReadInputInfo($asus.GdiName)
    $currentReadback = Get-ControlMyMonitorInputValue $asus.DeviceId $asus.GdiName
    Set-UiDiagnosticText $script:DdcText ''
    if ($info.Available) {
        $nativeInputText = if ($info.CurrentValueAvailable) { '0x{0:X8} (DXVA2 full DWORD)' -f [uint32]$info.CurrentValue } else { 'not readable via DXVA2' }
        $cmmInputText = if ($currentReadback.Readable) { '0x{0:X2} (ControlMyMonitor one-byte diagnostic only)' -f $currentReadback.Value } else { 'not readable via ControlMyMonitor' }
        Set-UiDiagnosticText $script:DdcText ("Monitor: $($info.PhysicalDescription)`r`nGDI device: $($info.DeviceName)`r`nCurrent input (native): $nativeInputText`r`nCurrent input (CMM diagnostic): $cmmInputText`r`nSupported input values: " + (($info.SupportedValues | ForEach-Object { '0x{0:X2}' -f $_ }) -join ', ') + "`r`n`r`nRaw MCCS capabilities:`r`n$($info.Capabilities)")
        Set-WorkflowStep 3 'به‌روزرسانی کدهای ورودی' 'تطبیق مقادیر گزارش‌شده با گزینه‌های Setup.'
        $options = @($info.SupportedValues | ForEach-Object {
            $code = [uint32]$_
            $label = switch ($code) {
                0x0F { 'DisplayPort 1' }
                0x10 { 'DisplayPort 2' }
                0x11 { 'HDMI 1' }
                0x12 { 'HDMI 2' }
                0x01 { 'VGA / Analog' }
                0x03 { 'DVI 1' }
                default { 'Input source' }
            }
            [pscustomobject]@{ Code = ('0x{0:X2}' -f $code); Value = $code; Label = ('{0}  ({1})' -f $label, ('0x{0:X2}' -f $code)) }
        })
        $script:DpCombo.ItemsSource = $options
        $script:HdmiCombo.ItemsSource = $options
        $dp = $options | Where-Object { $_.Value -eq 0x0F } | Select-Object -First 1
        $hdmi = $options | Where-Object { $_.Value -eq 0x11 } | Select-Object -First 1
        if (-not $dp) { $dp = $options | Where-Object { $_.Label -like '*DisplayPort*' } | Select-Object -First 1 }
        if (-not $hdmi) { $hdmi = $options | Where-Object { $_.Label -like '*HDMI*' } | Select-Object -First 1 }
        if ($dp) { $script:DpCombo.SelectedItem = $dp }
        if ($hdmi) { $script:HdmiCombo.SelectedItem = $hdmi }
        $script:DpCustomCodeText.Text = ''
        $script:HdmiCustomCodeText.Text = ''
        if ($script:Settings.DisplayPortInputValue) {
            $savedDp = $options | Where-Object { $_.Code -eq $script:Settings.DisplayPortInputValue } | Select-Object -First 1
            if ($savedDp) { $script:DpCombo.SelectedItem = $savedDp }
            else { $script:DpCustomCodeText.Text = [string]$script:Settings.DisplayPortInputValue }
        }
        if ($script:Settings.HdmiInputValue) {
            $savedHdmi = $options | Where-Object { $_.Code -eq $script:Settings.HdmiInputValue } | Select-Object -First 1
            if ($savedHdmi) { $script:HdmiCombo.SelectedItem = $savedHdmi }
            else { $script:HdmiCustomCodeText.Text = [string]$script:Settings.HdmiInputValue }
        }
        if ($options.Count -gt 0) {
            $script:DdcState.Text = 'DDC/CI READY'
            $script:DdcState.Foreground = [Windows.Media.Brushes]::LightGreen
            Write-AppLog 'DDC/CI responded. Check the detected HDMI/DP values before saving the setup.'
        } else {
            $script:DdcState.Text = 'INPUT LIST UNAVAILABLE'
            $script:DdcState.Foreground = [Windows.Media.Brushes]::Orange
            Write-AppLog 'DDC/CI responded, but VCP 0x60 choices were not reported. Candidate values may be entered manually from the read-only diagnostic; profile switching remains blocked until both physical signals are confirmed.'
        }
    } else {
        Set-UiDiagnosticText $script:DdcText "DDC/CI could not read VCP 0x60.`r`n`r`n$($info.Error)`r`n`r`nCheck the monitor OSD setting: System Setup > OSD Setup > DDC/CI = ON."
        $script:DdcState.Text = 'DDC/CI UNAVAILABLE'
        $script:DdcState.Foreground = [Windows.Media.Brushes]::Orange
        Write-AppLog ('DDC/CI read failed: ' + $info.Error)
    }
}

function Invoke-InputSwitchWithRetry($Display, [uint32]$Value, [string]$FriendlyName, [string]$DeviceId, [int]$Attempts = 3) {
    # Some monitors ignore the first DDC/CI command right after their output was re-enabled. Re-send up to
    # $Attempts times and return as soon as the monitor itself reports the requested input.
    $check = $null
    $lastError = $null
    for ($attempt = 1; $attempt -le $Attempts; $attempt++) {
        try {
            $lastError = $null
            $null = Set-MonitorInputSource $Display.DeviceId $Display.GdiName $Value
            $check = Wait-MonitorInputValue $FriendlyName $DeviceId $Display.GdiName $Value $(if ($attempt -eq 1) { 4200 } else { 3000 })
            if ($check -and $check.Verified) { break }
        } catch {
            $lastError = $_
            Write-AppLog ('Input command attempt ' + $attempt + ' failed: ' + $_.Exception.Message)
        }
        if ($attempt -lt $Attempts) {
            Write-AppLog ('The monitor has not reported input 0x{0:X2} yet; re-sending (attempt {1} of {2}).' -f $Value, ($attempt + 1), $Attempts)
            Invoke-WorkflowYield 1500
        }
    }
    if (-not $check -and $lastError) { throw $lastError }
    return $check
}

function Invoke-InputTest([string]$Mode) {
    Set-WorkflowStep 1 'بررسی دستگاه و کد انتخابی' 'تأیید اتصال نمایشگر ورودی و اعتبار کد انتخاب‌شده.'
    Save-DeviceSelections
    if (-not $script:Settings.InputValuesConfirmed) {
        throw 'Save the selected HDMI and DisplayPort input codes first. This enables PC MODE recovery after an HDMI test.'
    }
    $asus = Find-SelectedDisplay $script:Settings.AsusFriendlyName $script:Settings.AsusDeviceId $script:Settings.AsusGdiName
    if (-not $asus -or -not $asus.AttachedToDesktop) { throw 'نمایشگر ورودی باید برای آزمایش در Windows فعال باشد.' }
    $choice = Get-InputSourceSelection $Mode
    $confirmText = if ($Mode -eq 'HDMI') { 'The monitor may switch to the Console input and show a black screen if the selected HDMI port has no signal.' } else { 'The monitor will switch to the PC DisplayPort input.' }
    $confirm = Show-Message "Test $Mode input?`n`n$confirmText`n`nContinue?" 'PCDisplaySwitch input test' 'YesNo' 'Warning'
    if ($confirm -ne [System.Windows.MessageBoxResult]::Yes) { return }
    Set-WorkflowStep 2 'ارسال فرمان ورودی' ('ارسال VCP 0x60 با کد ' + [string]$choice.Code + ' به نمایشگر ورودی.')
    $detail = Set-MonitorInputSource $asus.DeviceId $asus.GdiName ([uint32]$choice.Value)
    Set-WorkflowStep 3 'بررسی پاسخ مانیتور' 'خواندن پاسخ native و ControlMyMonitor بدون فرض‌کردن کد ورودی.'
    $inputCheck = Wait-MonitorInputValue $asus.FriendlyName $asus.DeviceId $asus.GdiName ([uint32]$choice.Value) 2500
    Set-WorkflowStep 4 'تأیید فیزیکی تصویر' 'فقط تصویری را تأیید کن که واقعاً روی نمایشگر انتخاب‌شده دیده می‌شود.'
    $confirmed = Confirm-InputSwitch $Mode $asus.FriendlyName $asus.DeviceId $inputCheck -ForceVisualConfirmation
    $script:Settings.LastMode = 'UNKNOWN'
    Save-Settings
    Write-AppLog ('Manual input test changed نمایشگر ورودی input to ' + $Mode + '; active profile set to UNKNOWN until a full profile switch is completed; visual confirmation=' + $confirmed + '.')
    if (-not $confirmed) { throw "فرمان $Mode ارسال شد، اما تصویر مورد انتظار روی نمایشگر انتخاب‌شده تأیید نشد. هر دو ورودی نامعتبر شدند؛ کدها را دوباره ذخیره و DP/HDMI را از نو آزمایش کن. پروفایل فعال UNKNOWN باقی ماند." }
    if ($script:Settings.InputMappingReviewed) {
        Show-Message "هر دو ورودی DP و HDMI برای همین مانیتور از نظر تصویری تأیید شدند. اکنون تعویض پروفایل مجاز است. مقدار ناسازگار DDC/CI همچنان به‌عنوان داده تشخیصی نگهداری می‌شود." | Out-Null
    } else {
        Show-Message "ورودی $Mode ($($choice.Code)) از نظر تصویری تأیید شد. حالا ورودی دیگر را جداگانه تست کن؛ تا زمانی که هر دو تصویر واقعی تأیید نشوند، تعویض پروفایل فعال نمی‌شود." | Out-Null
    }
}

function Wait-PCDisplayPair([int]$TimeoutMs = 9000) {
    $watch = [Diagnostics.Stopwatch]::StartNew()
    do {
        $asusActive = Test-DisplayAttached $script:Settings.AsusFriendlyName $script:Settings.AsusDeviceId $script:Settings.AsusGdiName
        $secondaryActive = Test-DisplayAttached $script:Settings.SecondaryFriendlyName $script:Settings.SecondaryDeviceId $script:Settings.SecondaryGdiName
        if ($asusActive -and $secondaryActive) { return $true }
        Invoke-WorkflowYield 350
    } while ($watch.ElapsedMilliseconds -lt $TimeoutMs)
    return $false
}

function Disable-AsusForPs5([string]$ToolPath, [string]$Label) {
    $asus = Find-SelectedDisplay $script:Settings.AsusFriendlyName $script:Settings.AsusDeviceId $script:Settings.AsusGdiName
    if (-not $asus) {
        $secondary = Find-SelectedDisplay $script:Settings.SecondaryFriendlyName $script:Settings.SecondaryDeviceId $script:Settings.SecondaryGdiName
        if ($script:Settings.LastMode -eq 'PS5' -and [bool]$script:Settings.StrictSecondScreenOnly -and $secondary -and $secondary.AttachedToDesktop -and $secondary.IsPrimary) {
            Write-AppLog ($Label + ': نمایشگر ورودی is not enumerated while strict Console mode is already active; نمایشگر دوم remains primary.')
            return $true
        }
        throw ($Label + ': رکورد فیزیکی نمایشگر ورودی برای غیرفعال‌سازی قابل شناسایی نیست.')
    }
    if (-not $asus.AttachedToDesktop) {
        if (Wait-DisplayAttached $script:Settings.AsusFriendlyName $script:Settings.AsusDeviceId $script:Settings.AsusGdiName $false 500) {
            Write-AppLog ($Label + ': نمایشگر ورودی is already detached from the Windows desktop.')
            return $true
        }
        throw ($Label + ': وضعیت خروجی نمایشگر ورودی نامشخص است؛ غیرفعال‌سازی تکرار نشد.')
    }

    # Use the stable physical Monitor ID first. GDI names such as \\.\DISPLAY1 can be
    # reassigned by Windows when the topology changes, so they are fallback identifiers only.
    $identifiers = New-Object System.Collections.Generic.List[string]
    if (-not [string]::IsNullOrWhiteSpace([string]$asus.DeviceId)) { $identifiers.Add([string]$asus.DeviceId) }
    if (-not [string]::IsNullOrWhiteSpace([string]$asus.GdiName) -and -not $identifiers.Contains([string]$asus.GdiName)) {
        $identifiers.Add([string]$asus.GdiName)
    }

    foreach ($identifier in $identifiers) {
        $current = Find-SelectedDisplay $script:Settings.AsusFriendlyName $script:Settings.AsusDeviceId $script:Settings.AsusGdiName
        if (-not $current -or -not $current.AttachedToDesktop) {
            if (Wait-DisplayAttached $script:Settings.AsusFriendlyName $script:Settings.AsusDeviceId $script:Settings.AsusGdiName $false 1200) { return $true }
        }
        $target = if ($identifier -match '^\\\\\.\\DISPLAY\d+$') { [string]$current.GdiName } else { $identifier }
        if ([string]::IsNullOrWhiteSpace($target)) { continue }
        Write-AppLog ($Label + ': requesting MultiMonitorTool /disable for نمایشگر ورودی using ' + $target)
        $result = Invoke-ExternalTool $ToolPath @('/disable', $target)
        Write-AppLog ($Label + ': /disable target=' + $target + '; exit=' + $result.ExitCode + '; ' + $result.StdErr)
        if ($result.ExitCode -ne 0) { continue }
        if (Wait-DisplayAttached $script:Settings.AsusFriendlyName $script:Settings.AsusDeviceId $script:Settings.AsusGdiName $false 8000) {
            $essential = Find-SelectedDisplay $script:Settings.SecondaryFriendlyName $script:Settings.SecondaryDeviceId $script:Settings.SecondaryGdiName
            if (-not $essential -or -not $essential.AttachedToDesktop -or -not $essential.IsPrimary) {
                throw ($Label + ': نمایشگر ورودی جدا شد، اما نمایشگر دوم به‌عنوان نمایشگر اصلی Windows تأیید نشد.')
            }
            Write-AppLog ($Label + ': Windows confirmed نمایشگر ورودی detached; نمایشگر دوم Windows remains active and primary.')
            return $true
        }
        Write-AppLog ($Label + ': command returned exit 0 but Windows still reports نمایشگر ورودی attached; trying the next documented identifier.')
    }

    $diagnosticPath = Export-MonitorDiagnostics $ToolPath
    $asusState = Find-SelectedDisplay $script:Settings.AsusFriendlyName $script:Settings.AsusDeviceId $script:Settings.AsusGdiName
    $stateText = if ($asusState) {
        'attached=' + $asusState.AttachedToDesktop + '; GDI=' + $asusState.GdiName +
        '; adapterFlags=0x' + ('{0:X8}' -f [uint32]$asusState.AdapterStateFlags) +
        '; monitorFlags=0x' + ('{0:X8}' -f [uint32]$asusState.MonitorStateFlags) +
        '; desktopSurface=' + $asusState.DesktopSurfacePresent
    } else { 'monitor record unavailable' }
    throw ($Label + ': Windows غیرفعال‌شدن نمایشگر ورودی را تأیید نکرد (' + $stateText + '). گزارش: ' + $diagnosticPath)
}

function Invoke-PhysicalDisplayEnableRecovery([string]$ToolPath, [string]$Label, [string]$FriendlyName, [string]$DeviceId, [string]$GdiName) {
    if ([string]::IsNullOrWhiteSpace($DeviceId)) {
        Write-AppLog ($Label + ': no physical Monitor ID is available for recovery.')
        return [pscustomobject]@{ Success = $false; EnableExit = 'not-run'; PositionExit = 'not-run' }
    }

    if (Wait-DisplayAttached $FriendlyName $DeviceId $GdiName $true 500) {
        return [pscustomobject]@{ Success = $true; EnableExit = 'not-needed'; PositionExit = 'not-needed' }
    }

    Write-AppLog ($Label + ': trying MultiMonitorTool /enable with the saved physical Monitor ID.')
    $enable = Invoke-ExternalTool $ToolPath @('/enable', $DeviceId)
    Write-AppLog ($Label + ': /enable exit=' + $enable.ExitCode + '; ' + $enable.StdErr)
    if (Wait-DisplayAttached $FriendlyName $DeviceId $GdiName $true 7000) {
        return [pscustomobject]@{ Success = $true; EnableExit = $enable.ExitCode; PositionExit = 'not-needed' }
    }

    # NirSoft documents this fallback for monitors that /enable cannot restore.
    # The origin is a temporary staging location; the saved PC layout is replayed immediately afterwards.
    Write-AppLog ($Label + ': /enable did not reattach the display; trying /EnableAtPosition at temporary origin (0,0).')
    $atPosition = Invoke-ExternalTool $ToolPath @('/EnableAtPosition', $DeviceId, '0', '0')
    Write-AppLog ($Label + ': /EnableAtPosition exit=' + $atPosition.ExitCode + '; ' + $atPosition.StdErr)
    $attached = Wait-DisplayAttached $FriendlyName $DeviceId $GdiName $true 8000
    return [pscustomobject]@{ Success = $attached; EnableExit = $enable.ExitCode; PositionExit = $atPosition.ExitCode }
}

function Export-MonitorDiagnostics([string]$ToolPath) {
    $snapshotPath = Join-Path $AppRoot ('monitor-state-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.csv')
    try {
        $result = Invoke-ExternalTool $ToolPath @('/scomma', $snapshotPath)
        if ((Test-Path -LiteralPath $snapshotPath -PathType Leaf) -and (Get-Item -LiteralPath $snapshotPath).Length -gt 16) {
            Write-AppLog ('MultiMonitorTool monitor snapshot exported: ' + $snapshotPath + ' (exit ' + $result.ExitCode + ').')
            return $snapshotPath
        }
        Write-AppLog ('MultiMonitorTool /scomma diagnostic export returned exit ' + $result.ExitCode + ' without a usable file. ' + $result.StdErr)
    } catch {
        Write-AppLog ('MultiMonitorTool diagnostic export failed: ' + $_.Exception.Message)
    }
    return $null
}

function Get-SwitchSnapshot {
    $priorMode = [string]$script:Settings.LastMode
    if ($priorMode -notin @('PC', 'PS5')) { $priorMode = 'UNKNOWN' }
    $primary = Get-PrimaryDisplay
    $primaryId = if ($primary) { [string]$primary.DeviceId } else { '' }
    $asus = Find-SelectedDisplay $script:Settings.AsusFriendlyName $script:Settings.AsusDeviceId $script:Settings.AsusGdiName
    $inputValue = $null
    $inputReadBackAvailable = $false
    $inputSourceMode = ''
    # ControlMyMonitor /GetValue exposes only one byte through a process exit code
    # and may truncate non-standard VCP 0x60 responses. Capture a rollback input only
    # when the live full-width read-back exactly matches a configured, reviewed value.
    # Never infer the physical source from LastMode: the user may have changed the OSD
    # input manually while Windows retained an older profile state.
    try {
        if ($asus -and $asus.AttachedToDesktop) {
            $nativeInput = Get-NativeMonitorInputValue $asus.FriendlyName $asus.DeviceId $asus.GdiName
            if ($nativeInput.Readable -and $script:Settings.InputValuesConfirmed) {
                $candidate = [uint32]$nativeInput.Value
                $dpExpected = Convert-InputCodeToValue ([string]$script:Settings.DisplayPortInputValue)
                $hdmiExpected = Convert-InputCodeToValue ([string]$script:Settings.HdmiInputValue)
                if ($candidate -eq $dpExpected) { $inputValue = $candidate; $inputSourceMode = 'DP'; $inputReadBackAvailable = $true }
                elseif ($candidate -eq $hdmiExpected) { $inputValue = $candidate; $inputSourceMode = 'HDMI'; $inputReadBackAvailable = $true }
            }
        }
        $priorInputMode = if ($priorMode -eq 'PC') { 'DP' } elseif ($priorMode -eq 'PS5') { 'HDMI' } else { '' }
        if ($null -eq $inputValue -and $priorInputMode -and $script:Settings.InputMappingReviewed -and (Test-InputVisualConfirmation $priorInputMode $script:Settings.AsusDeviceId)) {
            $inputSourceMode = $priorInputMode
            $inputValue = if ($inputSourceMode -eq 'DP') { Convert-InputCodeToValue ([string]$script:Settings.DisplayPortInputValue) } else { Convert-InputCodeToValue ([string]$script:Settings.HdmiInputValue) }
            $inputReadBackAvailable = $false
            Write-AppLog ('Pre-switch VCP read-back is non-standard; using the last successfully committed PCDisplaySwitch profile (' + $inputSourceMode + ') as the rollback source because its device-bound visual calibration is valid.')
        }
        if ($null -eq $inputValue) {
            Write-AppLog 'Pre-switch نمایشگر ورودی input is unknown: no exact VCP read-back or valid device-bound last-profile calibration exists. Rollback will not guess an input source.'
        }
    } catch { Write-AppLog ('Could not capture a trustworthy pre-switch VCP input: ' + $_.Exception.Message); $inputValue = $null; $inputSourceMode = '' }
    return [pscustomobject]@{
        Mode = $priorMode
        Ps5Topology = [string]$script:Settings.LastPs5Topology
        PrimaryDeviceId = $primaryId
        InputValue = $inputValue
        InputSourceMode = $inputSourceMode
        InputReadBackAvailable = $inputReadBackAvailable
        AsusWasAttached = [bool]($asus -and $asus.AttachedToDesktop)
        SecondaryWasAttached = [bool]($script:Settings.SecondaryDeviceId -and (Test-DisplayAttached $script:Settings.SecondaryFriendlyName $script:Settings.SecondaryDeviceId $script:Settings.SecondaryGdiName))
    }
}

function Restore-SwitchSnapshot([string]$ToolPath, $Snapshot, [bool]$RestoreInput, [bool]$RestorePrimary, [string]$Label) {
    $errors = New-Object System.Collections.Generic.List[string]
    $inputVerified = $false
    $primaryVerified = $false
    $asus = Find-SelectedDisplay $script:Settings.AsusFriendlyName $script:Settings.AsusDeviceId $script:Settings.AsusGdiName

    # If the snapshot had نمایشگر ورودی attached, reattach it before trying to restore DDC/CI.
    if (($Snapshot.AsusWasAttached -or $RestoreInput) -and (-not $asus -or -not $asus.AttachedToDesktop)) {
        try {
            $recovery = Invoke-PhysicalDisplayEnableRecovery $ToolPath ($Label + ' rollback نمایشگر ورودی reattach') $script:Settings.AsusFriendlyName $script:Settings.AsusDeviceId $script:Settings.AsusGdiName
            if (-not $recovery.Success) { throw 'Windows did not confirm نمایشگر ورودی reattachment.' }
            $asus = Find-SelectedDisplay $script:Settings.AsusFriendlyName $script:Settings.AsusDeviceId $script:Settings.AsusGdiName
        } catch { $errors.Add('اتصال مجدد نمایشگر ورودی برای بازیابی: ' + $_.Exception.Message) }
    }

    if ($RestoreInput) {
        if ($null -eq $Snapshot.InputValue) {
            $errors.Add('ورودی قبلی نمایشگر ورودی مشخص نبود؛ برای جلوگیری از انتخاب حدسی، فرمان بازگردانی ورودی ارسال نشد.')
        } else {
            try {
                $currentAsus = Find-SelectedDisplay $script:Settings.AsusFriendlyName $script:Settings.AsusDeviceId $script:Settings.AsusGdiName
                if (-not $currentAsus -or -not $currentAsus.AttachedToDesktop) {
                    throw 'نمایشگر ورودی در Windows متصل نیست؛ DDC/CI در دسترس نیست.'
                }
                $null = Set-MonitorInputSource $currentAsus.DeviceId $currentAsus.GdiName ([uint32]$Snapshot.InputValue)
                $check = Wait-MonitorInputValue $script:Settings.AsusFriendlyName $script:Settings.AsusDeviceId $currentAsus.GdiName ([uint32]$Snapshot.InputValue) 2500
                if ($check.Verified) {
                    $inputVerified = $true
                    Write-AppLog ($Label + ': previous VCP 0x60 input was verified by full-width/exact read-back.')
                } elseif ($Snapshot.InputSourceMode -in @('DP','HDMI') -and (Confirm-InputSwitch ([string]$Snapshot.InputSourceMode) $script:Settings.AsusFriendlyName $script:Settings.AsusDeviceId $check)) {
                    $inputVerified = $true
                    Write-AppLog ($Label + ': previous input command accepted and visually calibrated; the monitor read-back value is non-standard and was not treated as authoritative.')
                } else {
                    throw ('Previous input could not be verified or visually confirmed. Native read-back=' + [string]$check.CurrentValueHex + '; ControlMyMonitor diagnostic=' + [string]$check.CmmValue)
                }
            } catch { $errors.Add('بازگردانی ورودی قبلی نمایشگر ورودی: ' + $_.Exception.Message) }
        }
    }

    $mustRestorePrimary = $RestorePrimary -or (-not [bool]$Snapshot.AsusWasAttached)
    if ($mustRestorePrimary) {
        if ([string]::IsNullOrWhiteSpace([string]$Snapshot.PrimaryDeviceId)) {
            $errors.Add('نمایشگر اصلی پیش از عملیات ثبت نشده بود؛ وضعیت Primary به‌صورت حدسی تغییر داده نشد.')
        } else {
            try {
                $null = Set-PrimaryDisplay $ToolPath ([string]$Snapshot.PrimaryDeviceId) ($Label + ' rollback')
                $primaryVerified = Wait-PrimaryDisplay ([string]$Snapshot.PrimaryDeviceId) 5000
                if (-not $primaryVerified) { throw 'Windows did not confirm the previous primary monitor.' }
                $null = Move-AllWindowsToPrimary $ToolPath ($Label + ' rollback')
                if ($Snapshot.Mode -eq 'PC') {
                    Stop-PS5WindowPlacementWatcher
                    $null = Restore-PCWindowLayout
                } elseif ($Snapshot.Mode -eq 'PS5') {
                    Start-PS5WindowPlacementWatcher
                }
            } catch { $errors.Add('بازگردانی نمایشگر اصلی قبلی: ' + $_.Exception.Message) }
        }
    }

    # Restore the original Windows attachment state. In a strict PS5 snapshot نمایشگر ورودی must stay detached.
    if (-not [bool]$Snapshot.AsusWasAttached) {
        try {
            $currentAsus = Find-SelectedDisplay $script:Settings.AsusFriendlyName $script:Settings.AsusDeviceId $script:Settings.AsusGdiName
            if ($currentAsus -and $currentAsus.AttachedToDesktop) {
                $secondary = Find-SelectedDisplay $script:Settings.SecondaryFriendlyName $script:Settings.SecondaryDeviceId $script:Settings.SecondaryGdiName
                if (-not $secondary -or -not $secondary.AttachedToDesktop) { throw 'نمایشگر دوم Windows فعال نیست؛ برای بازیابی، نمایشگر ورودی جدا نمی‌شود.' }
                if (-not $secondary.IsPrimary) { $null = Set-PrimaryDisplay $ToolPath $script:Settings.SecondaryDeviceId ($Label + ' rollback Console primary') }
                $null = Disable-AsusForPs5 $ToolPath ($Label + ' rollback strict Console topology')
            }
            $detached = Wait-DisplayAttached $script:Settings.AsusFriendlyName $script:Settings.AsusDeviceId $script:Settings.AsusGdiName $false 7000
            if (-not $detached) { throw 'Windows did not confirm the original detached نمایشگر ورودی state.' }
        } catch { $errors.Add('بازگردانی وضعیت غیرفعال‌بودن نمایشگر ورودی: ' + $_.Exception.Message) }
    }

    return [pscustomobject]@{
        Success = ($errors.Count -eq 0)
        Errors = $errors.ToArray()
        InputVerified = $inputVerified
        PrimaryVerified = $primaryVerified
    }
}

function Invoke-ScreenSwitchCore([string]$Mode) {
    Set-WorkflowStep 1 'بررسی تنظیمات و پروفایل' 'اعتبارسنجی انتخاب نمایشگرها، ورودی‌ها و مجوزهای ذخیره‌شده.'
    if ([string]::IsNullOrWhiteSpace([string]$script:Settings.AsusDeviceId) -or [string]::IsNullOrWhiteSpace([string]$script:Settings.AsusFriendlyName)) {
        throw 'نمایشگر ورودی انتخاب نشده است. ابتدا آن را در تنظیمات انتخاب و ذخیره کن.'
    }
    if (-not $script:Settings.InputValuesConfirmed -or -not $script:Settings.InputMappingReviewed) {
        throw 'نقشه ورودی نمایشگر هنوز از نظر فیزیکی تأیید نشده است. ابتدا کدهای DP و HDMI را ذخیره کن؛ سپس هر ورودی را جداگانه آزمایش کن و فقط هنگام مشاهده تصویر واقعی رایانه یا کنسول روی همان نمایشگر، Yes را بزن. تا تأیید تصویری هر دو ورودی، تعویض پروفایل فعال نمی‌شود. اگر تصویر ندارى، از Recover-PC-Display.ps1 و منوی فیزیکی نمایشگر استفاده کن؛ کد ورودی را حدس نزن.'
    }

    Set-WorkflowStep 2 'آماده‌سازی ابزارها' 'بررسی و آماده‌کردن MultiMonitorTool و ControlMyMonitor از منابع معتبر.'
    Set-UiTextBlockText $script:StatusText 'در حال آماده‌سازی ابزارهای موردنیاز...'
    Update-UiNow
    $tools = Ensure-SwitchTools
    $tool = $tools.MultiMonitorTool
    Set-WorkflowStep 3 'شناسایی نمایشگرها' 'تطبیق شناسه فیزیکی دو نمایشگر با وضعیت فعلی Windows.'
    $preSwitchSnapshot = Get-SwitchSnapshot

    if ($Mode -eq 'PS5') {
        $script:LastPs5Topology = 'SAFE'
        $asus = Find-SelectedDisplay $script:Settings.AsusFriendlyName $script:Settings.AsusDeviceId $script:Settings.AsusGdiName
        $secondary = Find-SelectedDisplay $script:Settings.SecondaryFriendlyName $script:Settings.SecondaryDeviceId $script:Settings.SecondaryGdiName
        if (-not $secondary) { throw 'نمایشگر دوم Windows شناسایی نشد.' }
        if (-not $secondary.AttachedToDesktop) { throw 'نمایشگر دوم باید پیش از فعال‌سازی حالت کنسول در Windows فعال باشد.' }
        if (-not $asus -or -not $asus.AttachedToDesktop) {
            if ($script:Settings.LastMode -eq 'PS5' -and $secondary.IsPrimary -and [string]$script:Settings.LastPs5Topology -in @('STRICT','NATURAL_DETACH','TOPOLOGY_UNKNOWN')) {
                Show-Message 'حالت Console از قبل فعال است؛ ورودی HDMI حفظ شده و نمایشگر دوم Windows نمایشگر اصلی ویندوز است. برای جلوگیری از ارسال دوباره فرمان ورودی، عملیات تکرار نشد.' | Out-Null
                return
            }
            throw 'نمایشگر ورودی در Windows فعال نیست یا شناسایی نشده است. ابتدا حالت PC را بازیابی کن.'
        }
        if ($asus.DeviceId -eq $secondary.DeviceId) { throw 'شناسه فیزیکی دو نقش یکسان است؛ انتخاب نمایشگرها را دوباره بررسی کن.' }
        if (-not $script:Settings.PclayoutSaved -or -not (Test-Path -LiteralPath $PcLayoutPath)) { Save-PCLayout -Force }
        $pcPrimaryId = Ensure-PcPrimaryDeviceId
        Set-WorkflowStep 4 'ذخیره وضعیت فعلی PC' 'ثبت ورودی قبلی، نمایشگر اصلی و موقعیت پنجره‌ها برای بازیابی.'
        if ($script:Settings.LastMode -ne 'PS5') {
            # Both displays are active in the PC session: the first monitor must be primary.
            $null = Set-PrimaryDisplay $tool $pcPrimaryId 'Console MODE pre-switch'
            $preSwitchSnapshot.PrimaryDeviceId = $pcPrimaryId
        }
        if ($script:Settings.LastMode -ne 'PS5') { $null = Save-PCWindowLayout }

        $info = [PCDisplaySwitchNative.Native]::ReadInputInfo($asus.GdiName)
        if (-not $info.Available) { throw ('DDC/CI نمایشگر ورودی در دسترس نیست: ' + $info.Error) }
        $hdmiValue = Convert-InputCodeToValue ([string]$script:Settings.HdmiInputValue)
        if ($info.SupportedValues.Count -gt 0 -and -not ($info.SupportedValues -contains $hdmiValue)) {
            Write-AppLog ('Warning: saved HDMI input 0x{0:X2} is absent from the current MCCS capability list. The previously user-confirmed mapping will be tried and read back.' -f $hdmiValue)
        }

        $inputAttempted = $false
        $inputConfirmed = $false
        $primaryAttempted = $false
        try {
            Set-WorkflowStep 5 'تعویض ورودی نمایشگر ورودی' 'ارسال فرمان HDMI به نمایشگر ورودی از طریق DDC/CI؛ هیچ تنظیم رنگ درایور گرافیک مستقیماً تغییر نمی‌کند.'
            Write-AppLog ('Console MODE: requesting نمایشگر ورودی HDMI input 0x{0:X2}.' -f $hdmiValue)
            $inputAttempted = $true
            $null = Set-MonitorInputSource $asus.DeviceId $asus.GdiName $hdmiValue
            Set-WorkflowStep 6 'تأیید ورودی HDMI' 'بررسی پاسخ نمایشگر و استفاده از کالیبراسیون تصویری فقط برای همین دستگاه و همین کد.'
            $inputCheck = Wait-MonitorInputValue $script:Settings.AsusFriendlyName $script:Settings.AsusDeviceId $script:Settings.AsusGdiName $hdmiValue 4200
            if (-not (Confirm-InputSwitch 'HDMI' $script:Settings.AsusFriendlyName $script:Settings.AsusDeviceId $inputCheck)) {
                throw ('ورودی HDMI از نظر تصویری تأیید نشد. مقدار خام گزارش‌شده: ' + [string]$inputCheck.CurrentValueHex + '؛ فرمان برای جلوگیری از انتخاب ورودی اشتباه rollback می‌شود.')
            }
            if ($inputCheck.Verified) { Write-AppLog 'نمایشگر ورودی HDMI input was confirmed by exact DXVA2/CMM read-back.' }
            else { Write-AppLog 'نمایشگر ورودی HDMI input was visually confirmed by the user; non-standard DDC/CI read-back is diagnostic only.' }
            # Once the user has physically confirmed the expected PS5 signal, HDMI is
            # committed. Later Windows topology/primary/window failures must never send
            # the previous DP input as a rollback command (that caused PS5 to flash then
            # switch back to PC on some systems).
            $inputConfirmed = $true
            $inputAttempted = $false
            Write-AppLog 'Console input commit point reached: post-input Windows failures may recover topology, but must not switch نمایشگر ورودی back to the previous input.'

            # Give Windows time to publish the post-input topology. Some monitors drop the
            # DisplayPort EDID path as soon as HDMI is selected, even without /disable.
            Set-WorkflowStep 7 'تشخیص وضعیت واقعی خروجی نمایشگر ورودی' 'بررسی می‌کنیم آیا تغییر ورودی HDMI خروجی نمایشگر را از دسکتاپ Windows جدا کرده است.'
            $topologyWatch = [Diagnostics.Stopwatch]::StartNew()
            $asusNow = $null
            $secondaryNow = $null
            do {
                $asusNow = Find-SelectedDisplay $script:Settings.AsusFriendlyName $script:Settings.AsusDeviceId $script:Settings.AsusGdiName
                $secondaryNow = Find-SelectedDisplay $script:Settings.SecondaryFriendlyName $script:Settings.SecondaryDeviceId $script:Settings.SecondaryGdiName
                if ($secondaryNow -and $secondaryNow.AttachedToDesktop -and $asusNow) { break }
                Invoke-WorkflowYield 300
            } while ($topologyWatch.ElapsedMilliseconds -lt 2400)

            if (-not $secondaryNow -or -not $secondaryNow.AttachedToDesktop) {
                throw 'نمایشگر دوم پس از تغییر ورودی HDMI خروجی فعال Windows نیست؛ ادامه حالت کنسول امن نیست.'
            }
            $asusRecordMissing = ($null -eq $asusNow)
            $asusDetachedByInputSwitch = ($asusNow -and -not [bool]$asusNow.AttachedToDesktop)
            if ($asusRecordMissing) {
                $diagnosticPath = Export-MonitorDiagnostics $tool
                Write-AppLog ('نمایشگر ورودی physical monitor record disappeared from the current Windows enumeration after HDMI selection. This is not treated as verified detach; HDMI is retained, no rollback input is sent, and topology is marked unknown. Diagnostic=' + $diagnosticPath)
            } elseif ($asusDetachedByInputSwitch) {
                Write-AppLog 'نمایشگر ورودی became detached from the Windows desktop after HDMI selection. This natural EDID/topology transition is accepted; HDMI will not be rolled back.'
            }

            Set-WorkflowStep 8 'تنظیم نمایشگر اصلی' 'قرار دادن نمایشگر دوم Windows به‌عنوان نمایشگر اصلی دسکتاپ ویندوز.'
            $primaryAttempted = $true
            $null = Set-PrimaryDisplay $tool $script:Settings.SecondaryDeviceId 'Console MODE'
            try { $null = Move-AllWindowsToPrimary $tool 'Console MODE' }
            catch { Write-AppLog ('Window relocation was non-fatal after نمایشگر دوم became primary: ' + $_.Exception.Message) }

            if ($asusRecordMissing) {
                # Do not infer detached=true from a missing enumeration record. Keep the
                # visually confirmed HDMI source and report unknown topology instead of
                # rolling the monitor back to DP merely because Windows dropped the record.
                $script:LastPs5Topology = 'TOPOLOGY_UNKNOWN'
                $script:Settings.LastPs5Topology = 'TOPOLOGY_UNKNOWN'
                Write-AppLog 'نمایشگر ورودی is not currently enumerated by Windows after HDMI selection. نمایشگر دوم is primary; HDMI is retained, but PCDisplaySwitch does not claim Second Screen Only was verified.'
            } elseif ($asusDetachedByInputSwitch) {
                # Natural EDID detach is already a genuine single-display Windows topology.
                # Do not issue an additional /disable command or restore DP just because the
                # user selected Safe Mode; the PC path will reattach the saved output later.
                if ([bool]$script:Settings.StrictSecondScreenOnly) {
                    $script:LastPs5Topology = 'STRICT'
                    $script:Settings.LastPs5Topology = 'STRICT'
                    Write-AppLog 'Strict second-screen-only verified through natural HDMI/EDID detach; نمایشگر ورودی is absent from the active desktop and نمایشگر دوم is primary.'
                } else {
                    $script:LastPs5Topology = 'NATURAL_DETACH'
                    $script:Settings.LastPs5Topology = 'NATURAL_DETACH'
                    Write-AppLog 'Safe mode observed a natural HDMI/EDID detach. Windows already has only نمایشگر دوم active; no explicit /disable was sent.'
                }
            } elseif ([bool]$script:Settings.StrictSecondScreenOnly) {
                Set-WorkflowStep 9 'تلاش برای فقط نمایشگر ۲' 'نمایشگر ورودی هنوز به دسکتاپ متصل است؛ تلاش کنترل‌شده برای جداکردن آن از Windows.'
                $asusDetached = $false
                try {
                    $null = Disable-AsusForPs5 $tool 'Console MODE strict second-screen-only'
                    $asusDetached = Wait-DisplayAttached $script:Settings.AsusFriendlyName $script:Settings.AsusDeviceId $script:Settings.AsusGdiName $false 9000
                } catch {
                    Write-AppLog ('Strict detach was rejected after HDMI had been visually confirmed. Keeping HDMI and نمایشگر دوم primary; no input rollback will be issued. ' + $_.Exception.Message)
                }
                if ($asusDetached) {
                    $script:LastPs5Topology = 'STRICT'
                    $script:Settings.LastPs5Topology = 'STRICT'
                    Write-AppLog 'Strict second-screen-only topology verified: نمایشگر ورودی detached and نمایشگر دوم primary.'
                } else {
                    # Keep HDMI active and report a safe fallback. A failed optional detach
                    # must never cause the outer rollback to switch the monitor back to DP.
                    $script:LastPs5Topology = 'SAFE_FALLBACK'
                    $script:Settings.LastPs5Topology = 'SAFE_FALLBACK'
                    Write-AppLog 'Strict detach could not be verified. Console HDMI remains active and نمایشگر دوم remains primary; نمایشگر ورودی stays attached (Safe fallback).'
                }
            } else {
                $script:LastPs5Topology = 'SAFE'
                $script:Settings.LastPs5Topology = 'SAFE'
            }

            $essentialNow = Find-SelectedDisplay $script:Settings.SecondaryFriendlyName $script:Settings.SecondaryDeviceId $script:Settings.SecondaryGdiName
            if (-not $essentialNow -or -not $essentialNow.AttachedToDesktop -or -not $essentialNow.IsPrimary) {
                throw 'نمایشگر دوم به‌عنوان نمایشگر اصلی Windows تأیید نشد؛ ادامه حالت کنسول امن نیست.'
            }

            Set-WorkflowStep 9 'انتقال پنجره‌ها' 'انتقال PCDisplaySwitch و پنجره‌های قابل‌شناسایی به نمایشگر دوم Windows.'
            $script:Settings.LastMode = 'PS5'
            Start-PS5WindowPlacementWatcher
            Set-WorkflowStep 10 'تأیید و ذخیره نهایی' 'بررسی وضعیت نهایی نمایشگرها و ذخیره پروفایل Console.'
            Save-Settings
            Refresh-MonitorUi
            try { Move-WindowToSecondary } catch { Write-AppLog ('Could not move PCDisplaySwitch window to نمایشگر دوم after Console commit: ' + $_.Exception.Message) }
            if ($script:LastPs5Topology -eq 'STRICT') {
                Write-AppLog ('Console MODE applied. نمایشگر ورودی is detached from the Windows desktop; نمایشگر دوم Windows is the only selected active display. Saved PC primary ID=' + $pcPrimaryId)
                Write-AppLog 'Console mode committed: strict second-screen-only was verified; only نمایشگر دوم Windows remains in the Windows desktop topology.'
            } elseif ($script:LastPs5Topology -eq 'NATURAL_DETACH') {
                Write-AppLog ('Console MODE applied. The HDMI/EDID switch naturally detached نمایشگر ورودی; نمایشگر دوم Windows is the only active Windows display. Saved PC primary ID=' + $pcPrimaryId)
            } elseif ($script:LastPs5Topology -eq 'TOPOLOGY_UNKNOWN') {
                Write-AppLog ('Console HDMI remains active and نمایشگر دوم is primary, but نمایشگر ورودی disappeared from Windows enumeration. The actual attachment state is UNKNOWN; no automatic HDMI rollback was sent. Saved PC primary ID=' + $pcPrimaryId)
            } elseif ($script:LastPs5Topology -eq 'SAFE_FALLBACK') {
                Write-AppLog ('Console MODE applied with Safe fallback. HDMI remains selected; نمایشگر ورودی is still attached because Windows did not confirm detach. نمایشگر دوم Windows is primary. Saved PC primary ID=' + $pcPrimaryId)
            } else {
                Write-AppLog ('Console MODE safe path applied. نمایشگر ورودی remains attached; نمایشگر دوم Windows is primary. Saved PC primary ID=' + $pcPrimaryId)
                Write-AppLog 'Console mode committed: Safe Mode keeps نمایشگر ورودی attached and sets نمایشگر دوم Windows as Windows primary.'
            }
        } catch {
            $failure = $_.Exception.Message
            if ($inputConfirmed) {
                # HDMI has already been physically confirmed. Do not call the general
                # snapshot rollback here: it may replay DP and undo the requested PS5
                # switch. Recover only the Windows-side نمایشگر دوم primary state.
                $recoveryErrors = New-Object System.Collections.Generic.List[string]
                try {
                    $essentialRecovery = Find-SelectedDisplay $script:Settings.SecondaryFriendlyName $script:Settings.SecondaryDeviceId $script:Settings.SecondaryGdiName
                    if (-not $essentialRecovery -or -not $essentialRecovery.AttachedToDesktop) { throw 'نمایشگر دوم به دسکتاپ Windows متصل نیست.' }
                    if (-not $essentialRecovery.IsPrimary) {
                        $null = Set-PrimaryDisplay $tool $script:Settings.SecondaryDeviceId 'Console MODE post-input recovery'
                    }
                    if (-not (Wait-PrimaryDisplay $script:Settings.SecondaryDeviceId 5000)) { throw 'نمایشگر دوم به‌عنوان نمایشگر اصلی Windows تأیید نشد.' }
                    try { $null = Move-AllWindowsToPrimary $tool 'Console MODE post-input recovery' } catch { Write-AppLog ('Post-input window relocation was non-fatal: ' + $_.Exception.Message) }
                } catch { $recoveryErrors.Add('بازیابی نمایشگر اصلی نمایشگر دوم: ' + $_.Exception.Message) }

                $asusPostCommit = Find-SelectedDisplay $script:Settings.AsusFriendlyName $script:Settings.AsusDeviceId $script:Settings.AsusGdiName
                $essentialPostCommit = Find-SelectedDisplay $script:Settings.SecondaryFriendlyName $script:Settings.SecondaryDeviceId $script:Settings.SecondaryGdiName
                if ($essentialPostCommit -and $essentialPostCommit.AttachedToDesktop -and $essentialPostCommit.IsPrimary) {
                    if (-not $asusPostCommit) { $script:LastPs5Topology = 'TOPOLOGY_UNKNOWN' }
                    elseif (-not $asusPostCommit.AttachedToDesktop) { $script:LastPs5Topology = if ([bool]$script:Settings.StrictSecondScreenOnly) { 'STRICT' } else { 'NATURAL_DETACH' } }
                    elseif ([bool]$script:Settings.StrictSecondScreenOnly) { $script:LastPs5Topology = 'SAFE_FALLBACK' }
                    else { $script:LastPs5Topology = 'SAFE' }
                    $script:Settings.LastMode = 'PS5'
                } else {
                    $script:LastPs5Topology = 'TOPOLOGY_UNKNOWN'
                    $script:Settings.LastMode = 'UNKNOWN'
                    $recoveryErrors.Add('Windows هنوز نمایشگر دوم Windows را به‌عنوان نمایشگر اصلی تأیید نکرده است.')
                }
                $script:Settings.LastPs5Topology = $script:LastPs5Topology
                try { Save-Settings } catch { $recoveryErrors.Add('ذخیره وضعیت HDMI تأییدشده: ' + $_.Exception.Message); $script:Settings.LastMode = 'UNKNOWN' }
                try { Refresh-MonitorUi } catch { }
                $recoverySummary = if ($recoveryErrors.Count -eq 0) {
                    'ورودی HDMI از نظر تصویری تأیید شده و عمداً روی Console باقی ماند؛ Rollback دیگر DP را انتخاب نکرد. وضعیت نمایشگر اصلی بررسی شد.'
                } else {
                    'ورودی HDMI از نظر تصویری تأیید شده و عمداً تغییر داده نشد. بازیابی بخش ویندوز کامل نشد:' + [Environment]::NewLine + ($recoveryErrors -join [Environment]::NewLine) + [Environment]::NewLine + 'برای جلوگیری از قطع دوباره سیگنال Console، فرمان تغییر ورودی ارسال نشد.'
                }
                Write-AppLog ('Console post-input recovery completed without input rollback. Topology=' + $script:LastPs5Topology + '; errors=' + $recoveryErrors.Count)
                throw ($failure + [Environment]::NewLine + [Environment]::NewLine + $recoverySummary)
            }

            $rollback = New-Object System.Collections.Generic.List[string]
            $snapshotRestore = Restore-SwitchSnapshot $tool $preSwitchSnapshot $inputAttempted $primaryAttempted 'Console MODE'
            foreach ($restoreError in $snapshotRestore.Errors) { $rollback.Add($restoreError) }
            $asusAfterRollback = Test-DisplayAttached $script:Settings.AsusFriendlyName $script:Settings.AsusDeviceId $script:Settings.AsusGdiName
            $secondaryAfterRollback = Test-DisplayAttached $script:Settings.SecondaryFriendlyName $script:Settings.SecondaryDeviceId $script:Settings.SecondaryGdiName
            $pairStillAttached = ([bool]$asusAfterRollback -eq [bool]$preSwitchSnapshot.AsusWasAttached) -and $secondaryAfterRollback
            if (-not $pairStillAttached) {
                $rollback.Add('ویندوز پس از فرمان تغییر ورودی، یکی از خروجی‌ها را جداشده گزارش کرد؛ بازیابی چیدمان قدیمی لازم است و ممکن است تنظیمات نمایشگر دوباره مذاکره شوند.')
                try {
                    if (Test-Path -LiteralPath $PcLayoutPath) { $null = Invoke-ExternalTool $tool @('/LoadConfig', $PcLayoutPath) }
                    if (-not (Wait-PCDisplayPair 9000)) {
                        $recover = Invoke-PhysicalDisplayEnableRecovery $tool 'Legacy نمایشگر ورودی recovery' $script:Settings.AsusFriendlyName $script:Settings.AsusDeviceId $script:Settings.AsusGdiName
                        if (-not $recover.Success) { throw 'نمایشگر ورودی هنوز به دسکتاپ Windows متصل نشده است.' }
                        if (Test-Path -LiteralPath $PcLayoutPath) { $null = Invoke-ExternalTool $tool @('/LoadConfig', $PcLayoutPath) }
                    }
                } catch { $rollback.Add('بازیابی اضطراری چیدمان: ' + $_.Exception.Message) }
                Restore-FirstMonitorPrimaryAfterLayoutLoad $preSwitchSnapshot $rollback 'Console MODE rollback'
            }
            $rollbackVerified = (Test-DisplayAttached $script:Settings.AsusFriendlyName $script:Settings.AsusDeviceId $script:Settings.AsusGdiName) -and
                                (Test-DisplayAttached $script:Settings.SecondaryFriendlyName $script:Settings.SecondaryDeviceId $script:Settings.SecondaryGdiName)
            $script:Settings.LastMode = if ($rollback.Count -eq 0 -and $rollbackVerified -and $snapshotRestore.Success) { $preSwitchSnapshot.Mode } else { 'UNKNOWN' }
            $script:LastPs5Topology = if ($script:Settings.LastMode -eq 'UNKNOWN') { 'UNKNOWN' } else { [string]$preSwitchSnapshot.Ps5Topology }
            $script:Settings.LastPs5Topology = $script:LastPs5Topology
            try { Save-Settings } catch { $rollback.Add('ذخیره وضعیت: ' + $_.Exception.Message); $script:Settings.LastMode = 'UNKNOWN' }
            try { Refresh-MonitorUi } catch { }
            $recoveryText = if ($rollback.Count -eq 0) { 'مسیر بازیابی اجرا شد؛ وضعیت تصویر را بررسی کن.' } else { 'بازیابی کامل نشد:' + [Environment]::NewLine + ($rollback -join [Environment]::NewLine) + [Environment]::NewLine + 'در صورت نیاز، ورودی نمایشگر ورودی را با دکمه فیزیکی روی DisplayPort قرار بده.' }
            throw ($failure + [Environment]::NewLine + [Environment]::NewLine + $recoveryText)
        }
    }
    elseif ($Mode -eq 'PC') {
        $inputAttempted = $false
        $inputConfirmed = $false
        $primaryAttempted = $false
        try {
            Set-WorkflowStep 4 'بررسی وضعیت PC' 'بررسی وضعیت هر دو خروجی و بازیابی نمایشگر ورودی در صورت جدا بودن.'
            $pcPrimaryId = Ensure-PcPrimaryDeviceId
            $bothActive = Wait-PCDisplayPair 1200
            $usedLegacyRecovery = $false

            # Strict PS5 mode intentionally detached نمایشگر ورودی. The saved PC layout contains its
            # original position, resolution, refresh rate and color depth, so restore it first.
            # /enable and /EnableAtPosition remain the bounded fallback if LoadConfig cannot reattach it.
            if (-not $bothActive -and -not (Test-Path -LiteralPath $PcLayoutPath)) {
                throw 'هر دو نمایشگر در ویندوز فعال نیستند و فایل چیدمان PC برای بازیابی وجود ندارد. ابتدا در حالت PC چیدمان را ذخیره کن.'
            }

            if (-not $bothActive) {
                $usedLegacyRecovery = $true
                Write-AppLog 'PC MODE: نمایشگر ورودی is detached. Applying the saved PC layout to restore its original display position and mode.'
                $restore = Invoke-ExternalTool $tool @('/LoadConfig', $PcLayoutPath)
                if ($restore.ExitCode -ne 0) { Write-AppLog ('Saved PC layout returned ' + $restore.ExitCode + ': ' + $restore.StdErr) }
                $bothActive = Wait-PCDisplayPair 10000
                if (-not $bothActive) {
                    Write-AppLog 'Saved PC layout did not restore both displays; trying targeted enable recovery.'
                    if (-not (Test-DisplayAttached $script:Settings.AsusFriendlyName $script:Settings.AsusDeviceId $script:Settings.AsusGdiName)) {
                        $asusRecovery = Invoke-PhysicalDisplayEnableRecovery $tool 'نمایشگر ورودی PC restore' $script:Settings.AsusFriendlyName $script:Settings.AsusDeviceId $script:Settings.AsusGdiName
                    } else { $asusRecovery = [pscustomobject]@{ Success = $true; EnableExit = 'not-needed'; PositionExit = 'not-needed' } }
                    if (-not (Test-DisplayAttached $script:Settings.SecondaryFriendlyName $script:Settings.SecondaryDeviceId $script:Settings.SecondaryGdiName)) {
                        $secondaryRecovery = Invoke-PhysicalDisplayEnableRecovery $tool 'نمایشگر دوم PC restore' $script:Settings.SecondaryFriendlyName $script:Settings.SecondaryDeviceId $script:Settings.SecondaryGdiName
                    } else { $secondaryRecovery = [pscustomobject]@{ Success = $true; EnableExit = 'not-needed'; PositionExit = 'not-needed' } }
                    if ($asusRecovery.Success -and $secondaryRecovery.Success) {
                        $null = Invoke-ExternalTool $tool @('/LoadConfig', $PcLayoutPath)
                    }
                    $bothActive = Wait-PCDisplayPair 12000
                    if (-not $bothActive) {
                        $diagnosticPath = Export-MonitorDiagnostics $tool
                        throw ('بازیابی نمایشگرهای PC ناموفق بود. نمایشگر ورودی enable=' + $asusRecovery.EnableExit + '; نمایشگر ورودی position=' + $asusRecovery.PositionExit + '; نمایشگر دوم enable=' + $secondaryRecovery.EnableExit + '; نمایشگر دوم position=' + $secondaryRecovery.PositionExit + '; snapshot=' + $diagnosticPath)
                    }
                }
            } else {
                Write-AppLog 'PC MODE: both displays are already attached. Skipping /LoadConfig to preserve درایور گرافیک output/color state.'
            }

            Set-WorkflowStep 5 'آماده‌سازی نمایشگر ورودی' 'تأیید اتصال دوباره هر دو نمایشگر در توپولوژی Windows.'
            $current = Find-SelectedDisplay $script:Settings.AsusFriendlyName $script:Settings.AsusDeviceId $script:Settings.AsusGdiName
            $currentSecondary = Find-SelectedDisplay $script:Settings.SecondaryFriendlyName $script:Settings.SecondaryDeviceId $script:Settings.SecondaryGdiName
            if (-not $current -or -not $current.AttachedToDesktop -or -not $currentSecondary -or -not $currentSecondary.AttachedToDesktop) {
                throw 'هر دو نمایشگر پس از بازیابی باید در ویندوز فعال باشند؛ فرمان تغییر ورودی ارسال نشد.'
            }

            $dpValue = Convert-InputCodeToValue ([string]$script:Settings.DisplayPortInputValue)
            $inputInfo = [PCDisplaySwitchNative.Native]::ReadInputInfo($current.GdiName)
            if ($inputInfo.Available -and $inputInfo.SupportedValues.Count -gt 0 -and -not ($inputInfo.SupportedValues -contains $dpValue)) {
                Write-AppLog ('Warning: saved DisplayPort value 0x{0:X2} is absent from the current VCP 0x60 capability list. Continuing with the previously user-confirmed value and checking read-back.' -f $dpValue)
            }

            Set-UiTextBlockText $script:StatusText 'در حال تغییر ورودی نمایشگر به DisplayPort...'
            Update-UiNow
            Set-WorkflowStep 6 'تعویض ورودی به DisplayPort' 'ارسال فرمان ورودی PC و بررسی پاسخ مانیتور.'
            $inputAttempted = $true
            if ($usedLegacyRecovery) { Invoke-WorkflowYield 1500 }   # let DDC/CI come up after the output was re-enabled
            $dpCheck = Invoke-InputSwitchWithRetry $current $dpValue $script:Settings.AsusFriendlyName $script:Settings.AsusDeviceId
            if (-not ($dpCheck -and $dpCheck.Verified) -and -not $usedLegacyRecovery -and (Test-Path -LiteralPath $PcLayoutPath)) {
                # Both outputs looked active but the monitor never reported DisplayPort: its DDC/CI link is stale.
                # Replay the saved PC layout once to force a clean re-enumeration, then try again.
                Write-AppLog 'PC MODE: the monitor did not report DisplayPort after several attempts; replaying the saved PC layout once to re-establish DDC/CI.'
                $null = Invoke-ExternalTool $tool @('/LoadConfig', $PcLayoutPath)
                $null = Wait-PCDisplayPair 10000
                Invoke-WorkflowYield 1500
                $refound = Find-SelectedDisplay $script:Settings.AsusFriendlyName $script:Settings.AsusDeviceId $script:Settings.AsusGdiName
                if ($refound -and $refound.AttachedToDesktop) {
                    $current = $refound
                    $dpCheck = Invoke-InputSwitchWithRetry $current $dpValue $script:Settings.AsusFriendlyName $script:Settings.AsusDeviceId 2
                }
            }
            if (-not (Confirm-InputSwitch 'DP' $script:Settings.AsusFriendlyName $script:Settings.AsusDeviceId $dpCheck)) {
                throw ('ورودی DisplayPort از نظر تصویری تأیید نشد. مقدار خام گزارش‌شده: ' + [string]$dpCheck.CurrentValueHex + '؛ تنظیمات ویندوز و درایور گرافیک در مسیر عادی تغییر داده نمی‌شوند.')
            }
            if ($dpCheck.Verified) { Write-AppLog 'DisplayPort input was confirmed by exact DXVA2/CMM read-back.' }
            else { Write-AppLog 'DisplayPort input was visually confirmed by the user; non-standard DDC/CI read-back is diagnostic only.' }
            # The physical DP signal is now committed. Any later Windows-side error must
            # not restore the previous HDMI input and undo the successfully switched PC signal.
            $inputConfirmed = $true
            $inputAttempted = $false
            Write-AppLog 'PC input commit point reached: post-input Windows failures may recover display state, but must not switch نمایشگر ورودی back to the previous input.'

            Set-WorkflowStep 7 'بازیابی نمایشگر اصلی' 'بازگرداندن نمایشگر اصلی ذخیره‌شده PC بدون بازپخش غیرضروری توپولوژی.'
            # Restore the primary monitor only; do not replay the full topology during normal switching.
            $targetPrimary = Get-Displays | Where-Object { $_.DeviceId -and $_.DeviceId.Equals($pcPrimaryId, [StringComparison]::OrdinalIgnoreCase) } | Select-Object -First 1
            if (-not $targetPrimary -or -not $targetPrimary.AttachedToDesktop) {
                throw 'نمایشگر اصلی ذخیره‌شده PC در ویندوز فعال نیست. چیدمان ذخیره‌شده حفظ شده و بازیابی بیشتر انجام نشد.'
            }
            $primaryAttempted = $true
            $null = Set-PrimaryDisplay $tool $pcPrimaryId 'PC MODE'
            Stop-PS5WindowPlacementWatcher
            Set-WorkflowStep 8 'بازیابی پنجره‌ها' 'بازگرداندن موقعیت قبلی پنجره‌ها روی نمایشگرهای PC.'
            $null = Move-AllWindowsToPrimary $tool 'PC MODE'
            $windowRestore = Restore-PCWindowLayout
            if ($windowRestore.Failed -gt 0) {
                Write-AppLog ('PC MODE: ' + $windowRestore.Failed + ' saved window placement(s) could not be restored; unavailable windows may have been closed or recreated.')
            }
            Set-WorkflowStep 9 'راستی‌آزمایی خروجی‌ها' 'تأیید فعال بودن دوباره هر دو نمایشگر در Windows.'
            $finalPair = Wait-PCDisplayPair 6000
            if (-not $finalPair) { throw 'پس از تغییر ورودی، هر دو خروجی در ویندوز فعال باقی نماندند. بررسی ارتباط DP/EDID لازم است.' }

            Set-WorkflowStep 10 'ذخیره وضعیت نهایی PC' 'ثبت پروفایل PC پس از تأیید ورودی و نمایشگرها.'
            $script:Settings.LastMode = 'PC'
            $script:LastPs5Topology = 'PC'
            $script:Settings.LastPs5Topology = 'PC'
            Save-Settings
            Refresh-MonitorUi
            Move-WindowToSecondary
            if ($usedLegacyRecovery) { Write-AppLog 'PC MODE restored the detached نمایشگر ورودی output using the saved PC layout; DisplayPort/primary/window layout verified.' } else { Write-AppLog 'PC MODE completed without display topology replay; DisplayPort input and saved primary display restored.' }
            Write-AppLog 'PC mode committed: نمایشگر ورودی and نمایشگر دوم attached, DisplayPort input calibrated, primary display and window positions restored.'
        } catch {
            $failure = $_.Exception.Message
            if ($inputConfirmed) {
                # DP has been physically confirmed; never switch back to HDMI as a side
                # effect of a later primary/window/verification error.
                $recoveryErrors = New-Object System.Collections.Generic.List[string]
                try {
                    Stop-PS5WindowPlacementWatcher
                    $pcPrimaryNow = Get-Displays | Where-Object { $_.DeviceId -and $_.DeviceId.Equals($pcPrimaryId, [StringComparison]::OrdinalIgnoreCase) } | Select-Object -First 1
                    if (-not $pcPrimaryNow -or -not $pcPrimaryNow.AttachedToDesktop) { throw 'ذخیره‌نمایشگر اصلی PC در ویندوز فعال نیست.' }
                    if (-not $pcPrimaryNow.IsPrimary) { $null = Set-PrimaryDisplay $tool $pcPrimaryId 'PC MODE post-input recovery' }
                    if (-not (Wait-PrimaryDisplay $pcPrimaryId 5000)) { throw 'نمایشگر اصلی PC تأیید نشد.' }
                    if (Test-Path -LiteralPath $PcWindowLayoutPath) { $null = Restore-PCWindowLayout }
                } catch { $recoveryErrors.Add('بازیابی وضعیت دسکتاپ PC: ' + $_.Exception.Message) }
                $pcPairAfterCommit = (Test-DisplayAttached $script:Settings.AsusFriendlyName $script:Settings.AsusDeviceId $script:Settings.AsusGdiName) -and (Test-DisplayAttached $script:Settings.SecondaryFriendlyName $script:Settings.SecondaryDeviceId $script:Settings.SecondaryGdiName)
                if ($pcPairAfterCommit -and $recoveryErrors.Count -eq 0) {
                    $script:Settings.LastMode = 'PC'
                    $script:LastPs5Topology = 'PC'
                    $script:Settings.LastPs5Topology = 'PC'
                } else {
                    $script:Settings.LastMode = 'UNKNOWN'
                    $script:LastPs5Topology = 'UNKNOWN'
                    $script:Settings.LastPs5Topology = 'UNKNOWN'
                    if (-not $pcPairAfterCommit) { $recoveryErrors.Add('هر دو خروجی PC هنوز هم‌زمان در ویندوز فعال نیستند.') }
                }
                try { Save-Settings } catch { $recoveryErrors.Add('ذخیره وضعیت DP تأییدشده: ' + $_.Exception.Message); $script:Settings.LastMode = 'UNKNOWN' }
                try { Refresh-MonitorUi } catch { }
                $recoverySummary = if ($recoveryErrors.Count -eq 0) {
                    'ورودی DisplayPort از نظر تصویری تأیید شده و عمداً روی PC باقی ماند؛ Rollback دیگر HDMI را انتخاب نکرد.'
                } else {
                    'ورودی DisplayPort از نظر تصویری تأیید شده و عمداً تغییر داده نشد. بازیابی بخش ویندوز کامل نشد:' + [Environment]::NewLine + ($recoveryErrors -join [Environment]::NewLine) + [Environment]::NewLine + 'برای جلوگیری از قطع سیگنال PC، فرمان تغییر ورودی به HDMI ارسال نشد.'
                }
                Write-AppLog ('PC post-input recovery completed without input rollback. Pair=' + $pcPairAfterCommit + '; errors=' + $recoveryErrors.Count)
                throw ($failure + [Environment]::NewLine + [Environment]::NewLine + $recoverySummary)
            }

            $rollback = New-Object System.Collections.Generic.List[string]
            $snapshotRestore = Restore-SwitchSnapshot $tool $preSwitchSnapshot $inputAttempted $primaryAttempted 'PC MODE'
            foreach ($restoreError in $snapshotRestore.Errors) { $rollback.Add($restoreError) }

            $asusRestoredState = Test-DisplayAttached $script:Settings.AsusFriendlyName $script:Settings.AsusDeviceId $script:Settings.AsusGdiName
            $secondaryRestoredState = Test-DisplayAttached $script:Settings.SecondaryFriendlyName $script:Settings.SecondaryDeviceId $script:Settings.SecondaryGdiName
            $pairRestored = ([bool]$asusRestoredState -eq [bool]$preSwitchSnapshot.AsusWasAttached) -and $secondaryRestoredState
            if (-not $pairRestored -and [bool]$preSwitchSnapshot.AsusWasAttached -and (Test-Path -LiteralPath $PcLayoutPath)) {
                try {
                    Write-AppLog 'PC MODE rollback detected a detached output; invoking legacy layout recovery as an emergency-only path.'
                    $null = Invoke-ExternalTool $tool @('/LoadConfig', $PcLayoutPath)
                    if (-not (Wait-PCDisplayPair 9000)) {
                        $asusRecovery = Invoke-PhysicalDisplayEnableRecovery $tool 'PC rollback نمایشگر ورودی recovery' $script:Settings.AsusFriendlyName $script:Settings.AsusDeviceId $script:Settings.AsusGdiName
                        if (-not $asusRecovery.Success) { throw 'نمایشگر ورودی could not be reattached.' }
                        $secondaryNow = Test-DisplayAttached $script:Settings.SecondaryFriendlyName $script:Settings.SecondaryDeviceId $script:Settings.SecondaryGdiName
                        if (-not $secondaryNow) {
                            $secondaryRecovery = Invoke-PhysicalDisplayEnableRecovery $tool 'PC rollback نمایشگر دوم recovery' $script:Settings.SecondaryFriendlyName $script:Settings.SecondaryDeviceId $script:Settings.SecondaryGdiName
                            if (-not $secondaryRecovery.Success) { throw 'نمایشگر دوم Windows could not be reattached.' }
                        }
                        $null = Invoke-ExternalTool $tool @('/LoadConfig', $PcLayoutPath)
                    }
                } catch { $rollback.Add('بازیابی اضطراری چیدمان: ' + $_.Exception.Message) }
                Restore-FirstMonitorPrimaryAfterLayoutLoad $preSwitchSnapshot $rollback 'PC MODE rollback'
            }

            $asusRestoredState = Test-DisplayAttached $script:Settings.AsusFriendlyName $script:Settings.AsusDeviceId $script:Settings.AsusGdiName
            $secondaryRestoredState = Test-DisplayAttached $script:Settings.SecondaryFriendlyName $script:Settings.SecondaryDeviceId $script:Settings.SecondaryGdiName
            $pairRestored = ([bool]$asusRestoredState -eq [bool]$preSwitchSnapshot.AsusWasAttached) -and $secondaryRestoredState
            $script:Settings.LastMode = if ($rollback.Count -eq 0 -and $snapshotRestore.Success -and $pairRestored) { $preSwitchSnapshot.Mode } else { 'UNKNOWN' }
            $script:LastPs5Topology = if ($script:Settings.LastMode -eq 'UNKNOWN') { 'UNKNOWN' } else { [string]$preSwitchSnapshot.Ps5Topology }
            $script:Settings.LastPs5Topology = $script:LastPs5Topology
            try { Save-Settings } catch { $rollback.Add('ذخیره وضعیت: ' + $_.Exception.Message); $script:Settings.LastMode = 'UNKNOWN' }
            try { Refresh-MonitorUi } catch { }
            $recoveryText = if ($rollback.Count -eq 0 -and $pairRestored) { 'وضعیت قبلی بازیابی شد؛ وضعیت تصویر را بررسی کن.' } else { 'بازیابی کامل تأیید نشد:' + [Environment]::NewLine + ($rollback -join [Environment]::NewLine) + [Environment]::NewLine + 'برای جلوگیری از تغییر بیشتر، وضعیت پروفایل UNKNOWN ثبت شد.' }
            throw ($failure + [Environment]::NewLine + [Environment]::NewLine + $recoveryText)
        }
    }
    else {
        throw "Unknown display profile: $Mode"
    }
}

function Invoke-ScreenSwitch([string]$Mode) {
    if ($script:SwitchInProgress -or $script:WorkflowActive) {
        Write-AppLog ('Ignored profile request while another workflow is active: ' + $Mode)
        return
    }

    $script:SwitchInProgress = $true
    if ($script:BtnPcMode) { $script:BtnPcMode.IsEnabled = $false }
    if ($script:BtnPs5Mode) { $script:BtnPs5Mode.IsEnabled = $false }
    $title = if ($Mode -eq 'PS5') { (ConvertTo-LocalizedRuntimeText 'در حال فعال‌سازی Console MODE') } else { (ConvertTo-LocalizedRuntimeText 'در حال بازیابی PC MODE') }
    Start-WorkflowProgress $title 10
    try {
        Invoke-ScreenSwitchCore $Mode
        Complete-WorkflowProgress $true
        $message = if ($Mode -eq 'PS5') {
            if ($script:LastPs5Topology -in @('STRICT','NATURAL_DETACH')) { 'حالت Console فعال شد. ورودی نمایشگر ورودی روی HDMI است و Windows تأیید کرد که فقط نمایشگر دوم Windows در دسکتاپ فعال مانده است.' }
            elseif ($script:LastPs5Topology -eq 'SAFE_FALLBACK') { 'Console روی نمایشگر ورودی فعال شد و نمایشگر دوم Windows نمایشگر اصلی ویندوز است؛ اما Windows غیرفعال‌کردن خروجی نمایشگر ورودی را نپذیرفت. برای جلوگیری از برگشت HDMI به DP، ورودی Console حفظ شد و حالت امن ادامه پیدا کرد.' }
            elseif ($script:LastPs5Topology -eq 'TOPOLOGY_UNKNOWN') { 'تصویر Console روی نمایشگر ورودی تأیید شد و نمایشگر دوم Windows نمایشگر اصلی ویندوز است؛ اما وضعیت اتصال نمایشگر ورودی در Windows قطعی نیست. ورودی HDMI حفظ شد و وضعیت Only Screen تأییدنشده باقی ماند.' }
            else { 'حالت Console فعال شد. ورودی نمایشگر ورودی روی HDMI است و نمایشگر دوم Windows نمایشگر اصلی ویندوز است؛ نمایشگر ورودی برای حفظ پایداری درایور گرافیک متصل مانده است.' }
        } else { 'حالت PC فعال شد. هر دو نمایشگر در ویندوز فعال هستند، ورودی نمایشگر ورودی روی DisplayPort و نمایشگر اصلی و موقعیت پنجره‌ها بازیابی شدند.' }
        Show-Message $message 'PCDisplaySwitch · عملیات کامل شد' 'OK' 'Information' | Out-Null
    } catch {
        Complete-WorkflowProgress $false
        throw
    } finally {
        $script:SwitchInProgress = $false
        $script:WorkflowActive = $false
        $script:WorkflowTotal = 10
        if ($script:BtnPcMode) { $script:BtnPcMode.IsEnabled = $true }
        if ($script:BtnPs5Mode) { $script:BtnPs5Mode.IsEnabled = $true }
        if ($script:StatusText) { Set-UiTextBlockText $script:StatusText 'آماده برای تعویض پروفایل' }
    }
}

function Set-WorkflowStep([int]$Step, [string]$Title, [string]$Description) {
    if (-not $script:WorkflowActive -or -not $script:BusyStepCounter) { return }
    $total = [Math]::Max(1, [int]$script:WorkflowTotal)
    $safeStep = [Math]::Max(1, [Math]::Min($total, $Step))
    if ([int]$script:WorkflowCurrentStep -gt 0 -and $safeStep -lt [int]$script:WorkflowCurrentStep) { return }
    $script:WorkflowCurrentStep = $safeStep
    Set-UiTextBlockText $script:BusyStepCounter ($(if ($script:Settings.UiLanguage -eq 'fa-IR') { 'مرحله {0} از {1}' } else { 'Step {0} of {1}' }) -f $safeStep, $total)
    Set-UiTextBlockText $script:BusyStepTitle $Title
    Set-UiTextBlockText $script:BusyStepDescription $Description
    $percent = [Math]::Round(($safeStep / $total) * 100)
    $script:BusyProgressBar.Value = $percent
    $script:BusyPercent.Text = ($percent.ToString() + '%')
    $progressHint = if ($safeStep -eq $total) { 'در حال نهایی‌سازی' } else { 'در حال انجام · لطفاً صبر کن' }
    Set-UiTextBlockText $script:BusyProgressHint $progressHint
    if ($script:StatusText) { Set-UiTextBlockText $script:StatusText $Title }
    Invoke-WorkflowYield 20
}

function Start-WorkflowProgress([string]$Title, [int]$Total = 10) {
    if (-not $script:BusyOverlay -or $script:WorkflowActive) { return }
    $script:WorkflowActive = $true
    $script:WorkflowTotal = [Math]::Max(1,$Total)
    $script:WorkflowCurrentStep = 0
    Set-UiTextBlockText $script:BusyTitle $Title
    $script:BusySubtitle.Text = 'PCDISPLAYSWITCH · LIVE OPERATION'
    $script:BusyOverlay.Visibility = [System.Windows.Visibility]::Visible
    $blur = New-Object System.Windows.Media.Effects.BlurEffect
    $blur.Radius = 3.5
    $blur.KernelType = [System.Windows.Media.Effects.KernelType]::Gaussian
    $blur.RenderingBias = [System.Windows.Media.Effects.RenderingBias]::Performance
    $script:AppSurface.CacheMode = New-Object System.Windows.Media.BitmapCache
    $script:AppSurface.Effect = $blur
    if ($script:BusySpinnerRotate) {
        $animation = New-Object System.Windows.Media.Animation.DoubleAnimation
        $animation.From = 0; $animation.To = 360
        $animation.Duration = [TimeSpan]::FromSeconds(1.15)
        $animation.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever
        $script:BusySpinnerRotate.BeginAnimation([System.Windows.Media.RotateTransform]::AngleProperty, $animation)
    }
    Set-WorkflowStep 1 'شروع عملیات' 'در حال آماده‌سازی و بررسی پیش‌نیازها.'
    Update-UiNow
}

function Complete-WorkflowProgress([bool]$Success) {
    if (-not $script:WorkflowActive) { return }
    if ($script:BusySpinnerRotate) { $script:BusySpinnerRotate.BeginAnimation([System.Windows.Media.RotateTransform]::AngleProperty, $null) }
    if ($Success -and $script:BusyProgressBar) {
        $script:BusyProgressBar.Value = 100
        $script:BusyPercent.Text = '100%'
        Set-UiTextBlockText $script:BusyProgressHint 'انجام شد'
    }
    if ($script:AppSurface) { $script:AppSurface.Effect = $null; $script:AppSurface.CacheMode = $null }
    if ($script:BusyOverlay) { $script:BusyOverlay.Visibility = [System.Windows.Visibility]::Collapsed }
    $script:WorkflowActive = $false
    Update-UiNow
}

function Invoke-UiTask([string]$Title, [string[]]$StepTitles, [scriptblock]$Action) {
    if ($script:SwitchInProgress -or $script:WorkflowActive) { return }
    $total = [Math]::Max(1,$StepTitles.Count)
    Start-WorkflowProgress $Title $total
    try {
        $firstTitle = if ($StepTitles.Count -gt 0) { [string]$StepTitles[0] } else { $Title }
        $description = if ($StepTitles.Count -gt 1) { 'در حال اجرای مراحل: ' + ($StepTitles -join ' ← ') } else { 'در حال اجرای عملیات و بررسی نتیجه.' }
        Set-WorkflowStep 1 $firstTitle $description
        & $Action
        if ($script:WorkflowActive -and $script:WorkflowCurrentStep -lt $total) {
            $lastStepTitle = if ($StepTitles.Count -gt 0) { [string]$StepTitles[-1] } else { $Title }
            Set-WorkflowStep $total $lastStepTitle 'عملیات انجام شد؛ نتیجه نهایی ثبت می‌شود.'
        }
        Complete-WorkflowProgress $true
    } catch {
        Complete-WorkflowProgress $false
        Write-AppLog ('UI task failed [' + $Title + ']: ' + $_.Exception.Message)
        Show-Message $_.Exception.Message 'PCDisplaySwitch · عملیات ناموفق بود' 'OK' 'Error' | Out-Null
    }
}
function Set-InputConfirmationFromReadback([string]$Mode, [string]$DeviceId, $Readback) {
    # Records a confirmation ONLY when the monitor itself reported the exact expected value through the
    # full-width DXVA2 read-back. ControlMyMonitor's one-byte exit code and any mismatch never qualify.
    if (-not ($Readback -and $Readback.Verified -and [string]$Readback.Backend -eq 'DXVA2-full-DWORD')) { return $false }
    if ([string]::IsNullOrWhiteSpace($DeviceId)) { return $false }
    if (-not ([string]$script:Settings.InputVisualConfirmationDeviceId).Equals($DeviceId, [StringComparison]::OrdinalIgnoreCase)) {
        Clear-InputVisualConfirmations 'physical monitor identity changed before automatic confirmation.'
        $script:Settings.InputVisualConfirmationDeviceId = $DeviceId
    }
    $stamp = (Get-Date).ToString('o')
    if ($Mode -eq 'DP') {
        $script:Settings.DisplayPortVisualConfirmedCode = [string]$script:Settings.DisplayPortInputValue
        $script:Settings.DisplayPortVisualConfirmedAt = $stamp
        $script:Settings.DisplayPortConfirmMethod = 'readback'
    } else {
        $script:Settings.HdmiVisualConfirmedCode = [string]$script:Settings.HdmiInputValue
        $script:Settings.HdmiVisualConfirmedAt = $stamp
        $script:Settings.HdmiConfirmMethod = 'readback'
    }
    $script:Settings.InputValuesConfirmed = $true
    $script:Settings.InputMappingReviewed = [bool]((Test-InputVisualConfirmation 'DP' $DeviceId) -and (Test-InputVisualConfirmation 'HDMI' $DeviceId))
    Save-Settings
    Write-AppLog ($Mode + ' input was confirmed automatically by exact DXVA2 read-back (' + [string]$Readback.CurrentValueHex + ') for device ID ' + $DeviceId + '.')
    return $true
}

function Get-AutoInputCandidates([uint32[]]$SupportedValues, $LiveRead, [string]$OldDp, [bool]$OldDpConfirmed, [string]$OldHdmi, [bool]$OldHdmiConfirmed) {
    # Pure selection logic. Evidence order: monitor-reported capabilities, then the live value the monitor
    # reports for the PC input that is on screen right now, then a previously confirmed code; the MCCS
    # standard HDMI-1 code (0x11) is used only when the monitor reports no capability list at all.
    $values = @($SupportedValues)
    $dp = $null; $hdmi = $null; $dpWhy = ''; $hdmiWhy = ''
    $liveValue = if ($LiveRead -and $LiveRead.Readable) { [uint32]$LiveRead.Value } else { $null }
    if ($values -contains [uint32]0x0F) { $dp = [uint32]0x0F; $dpWhy = 'reported DisplayPort-1 capability' }
    elseif ($null -ne $liveValue -and $liveValue -in @([uint32]0x0F, [uint32]0x10) -and ($values.Count -eq 0 -or $values -contains $liveValue)) { $dp = $liveValue; $dpWhy = 'live read-back of the active PC input' }
    elseif ($OldDp -match '^(?i:0x)[0-9a-f]{1,2}$' -and $OldDpConfirmed) { $dp = [uint32][Convert]::ToUInt32($OldDp.Substring(2), 16); $dpWhy = 'previously confirmed code' }
    if ($values -contains [uint32]0x11) { $hdmi = [uint32]0x11; $hdmiWhy = 'reported HDMI-1 capability' }
    elseif ($values -contains [uint32]0x12) { $hdmi = [uint32]0x12; $hdmiWhy = 'reported HDMI-2 capability' }
    elseif ($OldHdmi -match '^(?i:0x)[0-9a-f]{1,2}$' -and $OldHdmiConfirmed) { $hdmi = [uint32][Convert]::ToUInt32($OldHdmi.Substring(2), 16); $hdmiWhy = 'previously confirmed code' }
    elseif ($values.Count -eq 0) { $hdmi = [uint32]0x11; $hdmiWhy = 'MCCS standard HDMI-1 code (monitor reports no capability list)' }
    if ($null -ne $dp -and $null -ne $hdmi -and $dp -eq $hdmi) { $hdmi = $null; $hdmiWhy = '' }
    return [pscustomobject]@{ Dp = $dp; Hdmi = $hdmi; DpWhy = $dpWhy; HdmiWhy = $hdmiWhy }
}

function Invoke-AutoHdmiVerification {
    # Switches the monitor to HDMI and ALWAYS back to DisplayPort, confirming HDMI only from an exact
    # DXVA2 read-back. If the display detaches or the monitor cannot report the value, HDMI stays unconfirmed.
    $result = [pscustomobject]@{ Attempted = $false; Confirmed = $false; Restored = $false; Detail = '' }
    $asus = Find-SelectedDisplay $script:Settings.AsusFriendlyName $script:Settings.AsusDeviceId $script:Settings.AsusGdiName
    if (-not $asus -or -not $asus.AttachedToDesktop) { $result.Detail = 'input display not active'; return $result }
    if (-not (Test-InputVisualConfirmation 'DP' $asus.DeviceId)) { $result.Detail = 'DP input is not confirmed'; return $result }
    $dpValue = Convert-InputCodeToValue ([string]$script:Settings.DisplayPortInputValue)
    $hdmiValue = Convert-InputCodeToValue ([string]$script:Settings.HdmiInputValue)
    $hdmiReadback = $null
    $result.Attempted = $true
    try {
        $null = Set-MonitorInputSource $asus.DeviceId $asus.GdiName ([uint32]$hdmiValue)
        $hdmiReadback = Wait-MonitorInputValue $asus.FriendlyName $asus.DeviceId $asus.GdiName ([uint32]$hdmiValue) 3500
    } catch {
        $result.Detail = $_.Exception.Message
        Write-AppLog ('Automatic HDMI test could not switch the input: ' + $_.Exception.Message)
    } finally {
        for ($attempt = 1; $attempt -le 2 -and -not $result.Restored; $attempt++) {
            try {
                $null = Set-MonitorInputSource $asus.DeviceId $asus.GdiName ([uint32]$dpValue)
                $back = Wait-MonitorInputValue $asus.FriendlyName $asus.DeviceId $asus.GdiName ([uint32]$dpValue) 7000
                $result.Restored = [bool]$back.Verified
            } catch { Write-AppLog ('Automatic HDMI test: return to DisplayPort attempt ' + $attempt + ' failed: ' + $_.Exception.Message) }
        }
    }
    if (-not $result.Restored) {
        $restoreMessage = 'the monitor did not return to DisplayPort; HDMI confirmation was withheld'
        if ($result.Detail) { $result.Detail += ' ' + $restoreMessage } else { $result.Detail = $restoreMessage }
        Write-AppLog ('Automatic HDMI test: ' + $restoreMessage)
        return $result
    }
    if ($hdmiReadback -and (Set-InputConfirmationFromReadback 'HDMI' $asus.DeviceId $hdmiReadback)) { $result.Confirmed = $true }
    elseif (-not $result.Detail) { $result.Detail = 'the monitor did not report the HDMI value through DDC/CI' }
    return $result
}

function Invoke-AutoConfigure {
    if ($script:WorkflowActive -or $script:SwitchInProgress) { return }
    $steps = @(
        'شناسایی دو نمایشگر انتخاب‌شده',
        'تطبیق شناسه‌های فیزیکی نمایشگرها',
        'بررسی اتصال هر دو خروجی در ویندوز',
        'آماده‌سازی ابزار مدیریت نمایشگر و DDC/CI',
        'خواندن قابلیت‌های ورودی نمایشگر',
        'انتخاب کدهای کاندید DP و HDMI',
        'تأیید تصویر فعلی PC و ذخیره چیدمان بازیابی',
        'تأیید خودکار ورودی HDMI با بازخوانی DDC/CI',
        'ثبت نتیجه و نمایش تأیید فیزیکی باقی‌مانده'
    )
    Start-WorkflowProgress 'پیکربندی خودکار PCDisplaySwitch' $steps.Count
    try {
        Set-WorkflowStep 1 $steps[0] 'در حال اسکن دستگاه‌های متصل به Windows.'
        Refresh-MonitorUi
        # Decide which physical display is Monitor 1 (console/HDMI, PC primary) and which is Monitor 2.
        $activeItems = @(Get-Displays | Where-Object { $_.AttachedToDesktop })
        $capableIds = New-Object System.Collections.Generic.List[string]
        foreach ($candidate in $activeItems) {
            try {
                $probe = [PCDisplaySwitchNative.Native]::ReadInputInfo([string]$candidate.GdiName)
                if ($probe.Available) {
                    $probeValues = @($probe.SupportedValues | ForEach-Object { [uint32]$_ })
                    if (($probeValues -contains [uint32]0x0F) -and (($probeValues -contains [uint32]0x11) -or ($probeValues -contains [uint32]0x12))) { $capableIds.Add([string]$candidate.DeviceId) }
                }
            } catch { Write-AppLog ('Auto Configure could not probe DDC/CI capabilities of ' + [string]$candidate.GdiName + ': ' + $_.Exception.Message) }
        }
        $assignment = Get-AutoRoleAssignment $activeItems $capableIds.ToArray()
        $rolesAssigned = $false
        if ($assignment.First -and $assignment.Second) {
            $firstItem = @($script:AsusCombo.ItemsSource | Where-Object { [string]$_.DeviceId -eq [string]$assignment.First.DeviceId } | Select-Object -First 1)
            $secondItem = @($script:SecondaryCombo.ItemsSource | Where-Object { [string]$_.DeviceId -eq [string]$assignment.Second.DeviceId } | Select-Object -First 1)
            if ($firstItem.Count -gt 0 -and $secondItem.Count -gt 0) {
                $script:AsusCombo.SelectedItem = $firstItem[0]
                $script:SecondaryCombo.SelectedItem = $secondItem[0]
                $rolesAssigned = $true
                Write-AppLog ('Auto Configure roles (' + $assignment.Method + '): Monitor 1 = ' + [string]$assignment.First.FriendlyName + ' (' + [string]$assignment.First.GdiName + '); Monitor 2 = ' + [string]$assignment.Second.FriendlyName + ' (' + [string]$assignment.Second.GdiName + ').')
            }
        }
        $asus = $script:AsusCombo.SelectedItem
        $secondary = $script:SecondaryCombo.SelectedItem
        if (-not $asus) { throw 'نمایشگر دارای ورودی قابل‌تغییر انتخاب نشده است. آن را در فهرست نمایشگرها انتخاب کن.' }
        if (-not $secondary) { throw 'نمایشگر دوم Windows انتخاب نشده است. آن را در فهرست نمایشگرها انتخاب کن.' }
        Set-WorkflowStep 2 $steps[1] 'در حال بررسی شناسه‌های فیزیکی و جلوگیری از انتخاب یک نمایشگر برای هر دو نقش.'
        if (-not $asus.DeviceId -or -not $secondary.DeviceId -or $asus.DeviceId.Equals($secondary.DeviceId,[StringComparison]::OrdinalIgnoreCase)) { throw 'شناسه فیزیکی دو مانیتور معتبر یا متمایز نیست.' }
        Set-WorkflowStep 3 $steps[2] 'هر دو نمایشگر باید در حالت عادی PC به دسکتاپ ویندوز متصل باشند.'
        if (-not $asus.AttachedToDesktop -or -not $secondary.AttachedToDesktop) { throw 'برای پیکربندی خودکار، ابتدا هر دو نمایشگر را در Windows فعال کن و PC MODE را بازیابی کن.' }
        Save-DeviceSelections
        # Console MODE leaves only Monitor 2 active ("show only on 2"); Monitor 1 is detached after HDMI is selected.
        $script:Settings.StrictSecondScreenOnly = $true
        $script:Settings.StrictSecondScreenOnlyExplicit = $true
        $script:ChkStrictSecondScreenOnly.IsChecked = $true
        Save-Settings
        Set-WorkflowStep 4 $steps[3] 'در حال دریافت و اعتبارسنجی وابستگی‌های رسمی در صورت نیاز.'
        $helpers = Ensure-SwitchTools
        Set-WorkflowStep 5 $steps[4] 'در حال خواندن VCP 0x60. این مرحله ورودی نمایشگر را تغییر نمی‌دهد.'
        # Populate supported-value ComboBoxes before selecting a candidate.
        Read-SelectedDdc
        $info = [PCDisplaySwitchNative.Native]::ReadInputInfo([string]$asus.GdiName)
        if (-not $info.Available) { throw ('DDC/CI از نمایشگر ورودی قابل خواندن نیست: ' + [string]$info.Error + '. گزینه DDC/CI را در OSD روشن کن.') }
        $values = @($info.SupportedValues | ForEach-Object { [uint32]$_ })
        Set-WorkflowStep 6 $steps[5] 'کدهای قابل‌دفاع از قابلیت‌های گزارش‌شده استخراج می‌شوند؛ هیچ مقدار ناشناخته‌ای خودکار انتخاب نمی‌شود.'

        $oldDp = [string]$script:Settings.DisplayPortInputValue
        $oldHdmi = [string]$script:Settings.HdmiInputValue
        $oldDpConfirmed = Test-InputVisualConfirmation 'DP' $script:Settings.AsusDeviceId
        $oldHdmiConfirmed = Test-InputVisualConfirmation 'HDMI' $script:Settings.AsusDeviceId
        $live = Get-NativeMonitorInputValue $asus.FriendlyName $asus.DeviceId $asus.GdiName
        $candidates = Get-AutoInputCandidates $values $live $oldDp $oldDpConfirmed $oldHdmi $oldHdmiConfirmed
        $dpValue = $candidates.Dp
        $hdmiValue = $candidates.Hdmi
        if ($null -ne $dpValue) { Write-AppLog ('Auto Configure DP code 0x{0:X2}: {1}.' -f $dpValue, $candidates.DpWhy) }
        if ($null -ne $hdmiValue) { Write-AppLog ('Auto Configure HDMI code 0x{0:X2}: {1}.' -f $hdmiValue, $candidates.HdmiWhy) }

        if ($null -ne $dpValue) {
            $dpItem = @($script:DpCombo.ItemsSource | Where-Object { [uint32]$_.Value -eq $dpValue } | Select-Object -First 1)
            if ($dpItem.Count -gt 0) { $script:DpCombo.SelectedItem = $dpItem[0]; $script:DpCustomCodeText.Text = '' }
            else { $script:DpCustomCodeText.Text = ('0x{0:X2}' -f $dpValue) }
            $script:Settings.DisplayPortInputValue = ('0x{0:X2}' -f $dpValue)
        } else {
            $script:DpCombo.SelectedItem = $null
            $script:DpCustomCodeText.Text = ''
            $script:Settings.DisplayPortInputValue = ''
        }
        if ($null -ne $hdmiValue) {
            $hdmiItem = @($script:HdmiCombo.ItemsSource | Where-Object { [uint32]$_.Value -eq $hdmiValue } | Select-Object -First 1)
            if ($hdmiItem.Count -gt 0) { $script:HdmiCombo.SelectedItem = $hdmiItem[0]; $script:HdmiCustomCodeText.Text = '' }
            else { $script:HdmiCustomCodeText.Text = ('0x{0:X2}' -f $hdmiValue) }
            $script:Settings.HdmiInputValue = ('0x{0:X2}' -f $hdmiValue)
        } else {
            $script:HdmiCombo.SelectedItem = $null
            $script:HdmiCustomCodeText.Text = ''
            $script:Settings.HdmiInputValue = ''
        }

        $codesChanged = ($oldDp -ne [string]$script:Settings.DisplayPortInputValue) -or ($oldHdmi -ne [string]$script:Settings.HdmiInputValue)
        if ($codesChanged) { Clear-InputVisualConfirmations 'automatic setup changed one or more candidate input codes.' }
        $script:Settings.InputValuesConfirmed = [bool]($null -ne $dpValue -and $null -ne $hdmiValue)
        $script:Settings.InputMappingReviewed = [bool]((Test-InputVisualConfirmation 'DP' $script:Settings.AsusDeviceId) -and (Test-InputVisualConfirmation 'HDMI' $script:Settings.AsusDeviceId))
        $script:Settings.PclayoutSaved = $false
        $script:Settings.LastMode = 'UNKNOWN'
        Save-Settings

        $layoutSaved = $false
        if ($null -ne $dpValue -and $script:Settings.InputValuesConfirmed) {
            Set-WorkflowStep 7 $steps[6] 'ورودی کاندید DP خوانده می‌شود و فقط پس از تأیید اینکه دسکتاپ PC واقعاً روی نمایشگر ورودی دیده می‌شود، فایل بازیابی ذخیره خواهد شد.'
            try {
                Save-PCLayout -Force -AutoConfirm
                $null = Save-PCWindowLayout
                $layoutSaved = [bool]$script:Settings.PclayoutSaved
                if (-not $layoutSaved) { throw 'Windows PC layout was not marked as saved after the save operation.' }
                Write-AppLog 'Auto Configure saved the PC display topology and window layout after the DisplayPort input was confirmed.'
            } catch {
                $script:Settings.PclayoutSaved = $false
                Save-Settings
                Write-AppLog ('Auto Configure could not save the PC layout automatically; the user can retry after manually selecting the PC DP source. ' + $_.Exception.Message)
            }
        } else {
            Set-WorkflowStep 7 $steps[6] 'کد DP هنوز قابل اتکا نیست؛ ذخیره خودکار چیدمان به زمان تأیید ورودی PC موکول شد.'
        }

        # Section 2, HDMI: only after the DP input is confirmed AND the recovery layout exists on disk.
        $hdmiResult = [pscustomobject]@{ Attempted = $false; Confirmed = $false; Restored = $true; Detail = '' }
        $dpConfirmedNow = [bool](Test-InputVisualConfirmation 'DP' $script:Settings.AsusDeviceId)
        if ($null -ne $hdmiValue -and $dpConfirmedNow -and $layoutSaved -and -not (Test-InputVisualConfirmation 'HDMI' $script:Settings.AsusDeviceId)) {
            Set-WorkflowStep 8 $steps[7] 'ورودی مانیتور برای چند ثانیه به HDMI می‌رود و فوراً به DisplayPort برمی‌گردد؛ تأیید فقط با بازخوانی دقیق DDC/CI انجام می‌شود.'
            $consent = Show-Message 'برای تکمیل خودکار بخش ۲، برنامه ورودی مانیتور را چند ثانیه به HDMI می‌برد و دوباره به DisplayPort برمی‌گرداند. ممکن است تصویر چند ثانیه سیاه شود یا پنجره‌ها جابه‌جا شوند. ادامه بدهم؟' 'PCDisplaySwitch · آزمون خودکار HDMI' 'YesNo' 'Warning'
            if ($consent -eq [System.Windows.MessageBoxResult]::Yes) {
                $hdmiResult = Invoke-AutoHdmiVerification
                if ($hdmiResult.Attempted) {
                    if (-not (Wait-PCDisplayPair 12000) -and (Test-Path -LiteralPath $PcLayoutPath)) {
                        $toolPath = Get-MultiMonitorToolPath
                        if ($toolPath) { $null = Invoke-ExternalTool $toolPath @('/LoadConfig', $PcLayoutPath); $null = Wait-PCDisplayPair 9000 }
                    }
                    try { Enable-FirstMonitorPrimary 'Auto Configure' | Out-Null } catch { Write-AppLog ('Auto Configure could not re-assert the first monitor as primary: ' + $_.Exception.Message) }
                }
            } else {
                $hdmiResult.Detail = 'declined'
            }
        } else {
            Set-WorkflowStep 8 $steps[7] 'آزمون HDMI نیازی به اجرا نداشت یا شرط‌های ایمنی آن برقرار نبود.'
        }
        $script:Settings.InputMappingReviewed = [bool]((Test-InputVisualConfirmation 'DP' $script:Settings.AsusDeviceId) -and (Test-InputVisualConfirmation 'HDMI' $script:Settings.AsusDeviceId))
        Save-Settings
        Set-WorkflowStep 9 $steps[8] 'تنظیمات ذخیره شد؛ فقط تأیید فیزیکی ورودی HDMI و تصویر کنسول باقی مانده است.'
        Refresh-MonitorUi
        Complete-WorkflowProgress $true
        $missingCodes = @()
        if ($null -eq $dpValue) { $missingCodes += 'DisplayPort' }
        if ($null -eq $hdmiValue) { $missingCodes += 'HDMI' }
        $message = "پیکربندی خودکار دستگاه‌ها انجام شد.`r`n`r`nشناسه‌های فیزیکی دو نمایشگر و ابزارهای لازم بررسی شدند. کدهای ورودی فقط در صورت گزارش مانیتور یا وجود کالیبراسیون معتبر قبلی انتخاب شدند."
        $message += "`r`n`r`nنقش‌ها: مانیتور ۱ (کنسول/HDMI؛ در PC نمایشگر اصلی): " + [string]$asus.FriendlyName + ' (' + [string]$asus.GdiName + ')' + '؛ مانیتور ۲ (فقط روی ۲ در حالت کنسول): ' + [string]$secondary.FriendlyName + ' (' + [string]$secondary.GdiName + ').'
        if ($missingCodes.Count -gt 0) { $message += "`r`n`r`nکد این ورودی‌ها خودکار مشخص نشد: " + ($missingCodes -join '، ') + '. در صورت نیاز کد صحیح را دستی وارد کن؛ مقدار حدسی ذخیره نشده است.' }
        if ($layoutSaved) {
            $message += "`r`n`r`nچیدمان PC و موقعیت پنجره‌ها پس از تأیید تصویر واقعی DisplayPort به‌صورت خودکار ذخیره شدند."
        } else {
            $message += "`r`n`r`nچیدمان PC هنوز ذخیره نشده است؛ پس از انتخاب فیزیکی DisplayPort و مشاهده تصویر PC، دکمه ذخیره چیدمان را اجرا کن."
        }
        if ($script:Settings.InputMappingReviewed) {
            $message += "`r`n`r`nهر دو ورودی DP و HDMI با بازخوانی دقیق DDC/CI تأیید شدند؛ بخش ۲ کامل است و تعویض پروفایل مجاز است."
        } elseif ($hdmiResult.Attempted -and -not $hdmiResult.Restored) {
            $message += "`r`n`r`nبازگشت خودکار ورودی به DisplayPort تأیید نشد. اگر تصویر PC نمی‌بینی، ورودی را از منوی فیزیکی مانیتور روی DisplayPort بگذار یا Recover-PC-Display.ps1 را اجرا کن."
        } else {
            $message += "`r`n`r`nمانیتور بازخوانی دقیق ورودی HDMI را گزارش نکرد، بنابراین فقط همین یک تأیید فیزیکی باقی مانده است: تست HDMI را اجرا کن و فقط وقتی تصویر کنسول را واقعاً روی نمایشگر ورودی می‌بینی گزینه Yes را بزن."
        }
        Show-Message $message 'PCDisplaySwitch · پیکربندی اولیه' 'OK' 'Information' | Out-Null
    } catch {
        Complete-WorkflowProgress $false
        throw
    }
}

function Set-UiTheme([string]$Theme, [switch]$NoSave) {
    $isLight = ($Theme -eq 'Light')
    $palette = if ($isLight) {
        @{
            AppBackgroundBrush = '#F3F6FB'; HeaderBackgroundBrush = '#FFFFFF'; SidebarBackgroundBrush = '#EAF0F8'
            PanelBackgroundBrush = '#FFFFFF'; PanelAltBackgroundBrush = '#F5F8FC'; InputBackgroundBrush = '#F8FAFD'
            ScrollTrackBrush = '#E8EDF5'; ScrollThumbBrush = '#B8C5D8'; ScrollThumbHoverBrush = '#8498B4'
            MainTextBrush = '#17243A'; MutedTextBrush = '#53657D'; SubtleTextBrush = '#5B6B80'; BorderBrush = '#D8E1ED'; ChromeTextBrush = '#52637A'
            ChromeHoverBrush = '#E9EFF7'; ChromePressedBrush = '#DCE6F2'; CloseHoverBrush = '#FCE8E9'; ClosePressedBrush = '#F4D1D4'
            NavHoverBrush = '#E5EDF8'; NavActiveBrush = '#DCE8FC'; NavActiveMarkBrush = '#4779DE'
            PrimaryButtonBackgroundBrush = '#426FE0'; PrimaryButtonHoverBrush = '#345FCB'; PrimaryButtonPressedBrush = '#2B51B5'; PrimaryButtonForegroundBrush = '#FFFFFF'
            SuccessButtonBackgroundBrush = '#166B55'; SuccessButtonHoverBrush = '#125C49'; SuccessButtonPressedBrush = '#0F4C3D'; SuccessButtonForegroundBrush = '#FFFFFF'
            SecondaryButtonBackgroundBrush = '#E8EEF7'; SecondaryButtonHoverBrush = '#DCE6F2'; SecondaryButtonForegroundBrush = '#273A56'
            LogHoverBrush = '#EEF3FA'; LogSelectedBrush = '#DCE8F8'
            HeroBorderBrush = '#D4DFEF'; HeroFallbackBrush = '#243A5C'; HeroOverlayBrush = '#A9152946'
            HeroTitleBrush = '#FFFFFF'; HeroBodyBrush = '#E4ECF8'; HeroStatusBrush = '#A6F0D8'
            HeroLogoBackgroundBrush = '#2B3F5F'; HeroLogoBorderBrush = '#5876B4'; HeroLogoTextBrush = '#C5D4FF'
            SidebarDividerBrush = '#D8E1ED'
            BusyOverlayBackdropBrush = '#660B1424'; BusyPanelBackgroundBrush = '#F7FFFFFF'; BusyPanelBorderBrush = '#C7D5E8'
            BusySpinnerTrackBrush = '#D8E2F0'; BusySpinnerAccentBrush = '#426FE0'; BusyPrimaryTextBrush = '#17243A'
            BusySecondaryTextBrush = '#53657D'; BusyCounterBrush = '#315DB4'; BusyDescriptionBrush = '#53657D'
            BusyTrackBrush = '#E8EDF5'; BusyProgressHintBrush = '#5B6B80'; BusyPercentBrush = '#315DB4'
            ModePcBorderBrush = '#9CB6EA'; ModePs5BorderBrush = '#9BCFC4'
            ModeBadgeBackgroundBrush = '#E8F4F0'; ModeBadgeBorderBrush = '#B6DFD2'; ModeBadgeForegroundBrush = '#176D59'
            PcBadgeBackgroundBrush = '#EAF0FF'; PcBadgeForegroundBrush = '#315DB4'; Ps5BadgeBackgroundBrush = '#E7F5F0'; Ps5BadgeForegroundBrush = '#176D59'
            AccentBrush = '#315FCB'; SuccessBrush = '#176B55'; WarningBrush = '#86500F'; ErrorBrush = '#B42338'
            ErrorBackgroundBrush = '#FDE8EA'; WarningBackgroundBrush = '#FFF2D4'; InfoBackgroundBrush = '#E7EEFF'; InfoForegroundBrush = '#315DB4'; DialogSecondaryBackgroundBrush = '#E8EEF7'
        }
    } else {
        @{
            AppBackgroundBrush = '#0B1220'; HeaderBackgroundBrush = '#101B2D'; SidebarBackgroundBrush = '#0F1A2B'
            PanelBackgroundBrush = '#142238'; PanelAltBackgroundBrush = '#1A2B43'; InputBackgroundBrush = '#0D192A'
            ScrollTrackBrush = '#101D30'; ScrollThumbBrush = '#405875'; ScrollThumbHoverBrush = '#6C87A8'
            MainTextBrush = '#ECF2FC'; MutedTextBrush = '#A3B4CA'; SubtleTextBrush = '#90A2BC'; BorderBrush = '#2B405D'; ChromeTextBrush = '#B7C5D8'
            ChromeHoverBrush = '#253954'; ChromePressedBrush = '#304966'; CloseHoverBrush = '#642D3A'; ClosePressedBrush = '#833646'
            NavHoverBrush = '#1B2C45'; NavActiveBrush = '#203C68'; NavActiveMarkBrush = '#7AA9FF'
            PrimaryButtonBackgroundBrush = '#4664D2'; PrimaryButtonHoverBrush = '#526EDB'; PrimaryButtonPressedBrush = '#3A55B8'; PrimaryButtonForegroundBrush = '#FFFFFF'
            SuccessButtonBackgroundBrush = '#176E59'; SuccessButtonHoverBrush = '#145E4B'; SuccessButtonPressedBrush = '#104B3C'; SuccessButtonForegroundBrush = '#FFFFFF'
            SecondaryButtonBackgroundBrush = '#263A55'; SecondaryButtonHoverBrush = '#314966'; SecondaryButtonForegroundBrush = '#E7EFFB'
            LogHoverBrush = '#1B2C43'; LogSelectedBrush = '#284365'
            HeroBorderBrush = '#355071'; HeroFallbackBrush = '#172B49'; HeroOverlayBrush = '#C20A1424'
            HeroTitleBrush = '#F5F8FF'; HeroBodyBrush = '#D0DBEC'; HeroStatusBrush = '#A1EBD3'
            HeroLogoBackgroundBrush = '#2B3F5F'; HeroLogoBorderBrush = '#5876B4'; HeroLogoTextBrush = '#C5D4FF'
            SidebarDividerBrush = '#24344E'
            BusyOverlayBackdropBrush = '#B90A1020'; BusyPanelBackgroundBrush = '#F0162439'; BusyPanelBorderBrush = '#42618A'
            BusySpinnerTrackBrush = '#344B6C'; BusySpinnerAccentBrush = '#78A0FF'; BusyPrimaryTextBrush = '#F3F7FF'
            BusySecondaryTextBrush = '#A0B1C8'; BusyCounterBrush = '#8DAEFF'; BusyDescriptionBrush = '#A7B7CD'
            BusyTrackBrush = '#283B58'; BusyProgressHintBrush = '#90A2BC'; BusyPercentBrush = '#A9C0FF'
            ModePcBorderBrush = '#3A588E'; ModePs5BorderBrush = '#2C6A62'
            ModeBadgeBackgroundBrush = '#183A38'; ModeBadgeBorderBrush = '#2C5E57'; ModeBadgeForegroundBrush = '#9CE8D5'
            PcBadgeBackgroundBrush = '#1C2F54'; PcBadgeForegroundBrush = '#B9CCFF'; Ps5BadgeBackgroundBrush = '#183A35'; Ps5BadgeForegroundBrush = '#9CE8D5'
            AccentBrush = '#7897FF'; SuccessBrush = '#78D4B5'; WarningBrush = '#F0BE75'; ErrorBrush = '#FF8491'
            ErrorBackgroundBrush = '#4A2536'; WarningBackgroundBrush = '#4B3A25'; InfoBackgroundBrush = '#243A5D'; InfoForegroundBrush = '#9DB7FF'; DialogSecondaryBackgroundBrush = '#26364F'
        }
    }
    foreach ($key in $palette.Keys) {
        $color = [System.Windows.Media.ColorConverter]::ConvertFromString($palette[$key])
        $Window.Resources[$key] = [System.Windows.Media.SolidColorBrush]::new($color)
    }
    if ($script:ThemeSunIcon) { $script:ThemeSunIcon.Visibility = if ($isLight) { [Windows.Visibility]::Collapsed } else { [Windows.Visibility]::Visible } }
    if ($script:ThemeMoonIcon) { $script:ThemeMoonIcon.Visibility = if ($isLight) { [Windows.Visibility]::Visible } else { [Windows.Visibility]::Collapsed } }
    $script:Settings.UiTheme = if ($isLight) { 'Light' } else { 'Dark' }
    if (-not $NoSave) { Save-Settings }
}

function Set-LocalImage([string]$ControlName, [string]$FileName) {
    try {
        $control = $Window.FindName($ControlName)
        $path = Join-Path $AssetRoot $FileName
        if (-not $control -or -not (Test-Path -LiteralPath $path -PathType Leaf)) { return $false }
        $bitmap = New-Object System.Windows.Media.Imaging.BitmapImage
        $bitmap.BeginInit()
        $bitmap.CacheOption = [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad
        $bitmap.UriSource = [System.Uri]::new([System.IO.Path]::GetFullPath($path))
        $bitmap.EndInit()
        $bitmap.Freeze()
        if ($control -is [System.Windows.Controls.Image]) {
            [System.Windows.Media.RenderOptions]::SetBitmapScalingMode($control, [System.Windows.Media.BitmapScalingMode]::HighQuality)
            $control.Source = $bitmap
        } elseif ($control -is [System.Windows.Controls.Border]) {
            $brush = New-Object System.Windows.Media.ImageBrush
            $brush.ImageSource = $bitmap
            [System.Windows.Media.RenderOptions]::SetBitmapScalingMode($brush, [System.Windows.Media.BitmapScalingMode]::HighQuality)
            $brush.Stretch = [System.Windows.Media.Stretch]::UniformToFill
            $brush.AlignmentX = [System.Windows.Media.AlignmentX]::Center
            $brush.AlignmentY = [System.Windows.Media.AlignmentY]::Center
            $brush.Freeze()
            $control.Background = $brush
        } else {
            throw ('Unsupported image host control: ' + $control.GetType().FullName)
        }
        return $true
    } catch {
        Write-AppLog ('Image asset could not be loaded (' + $FileName + '): ' + $_.Exception.Message)
        return $false
    }
}

function Show-AppWindow {
    if (-not $Window) { return }
    $Window.ShowInTaskbar = $true
    $Window.Show()
    $Window.WindowState = [System.Windows.WindowState]::Normal
    $Window.Activate()
    Move-WindowToSecondary
}

function Set-Page([string]$Page) {
    if ($Page -notin @('overview','setup','activity','about')) { $Page = 'overview' }
    $script:OverviewPage.Visibility = if ($Page -eq 'overview') { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    $script:SetupPage.Visibility = if ($Page -eq 'setup') { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    $script:ActivityPage.Visibility = if ($Page -eq 'activity') { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    $script:AboutPage.Visibility = if ($Page -eq 'about') { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    $script:NavOverview.Tag = if ($Page -eq 'overview') { 'Active' } else { $null }
    $script:NavSetup.Tag = if ($Page -eq 'setup') { 'Active' } else { $null }
    $script:NavActivity.Tag = if ($Page -eq 'activity') { 'Active' } else { $null }
    $script:NavAbout.Tag = if ($Page -eq 'about') { 'Active' } else { $null }
    $script:NavOverview.Background = if ($Page -eq 'overview') { $Window.Resources['NavActiveBrush'] } else { [System.Windows.Media.Brushes]::Transparent }
    $script:NavSetup.Background = if ($Page -eq 'setup') { $Window.Resources['NavActiveBrush'] } else { [System.Windows.Media.Brushes]::Transparent }
    $script:NavActivity.Background = if ($Page -eq 'activity') { $Window.Resources['NavActiveBrush'] } else { [System.Windows.Media.Brushes]::Transparent }
    $script:NavAbout.Background = if ($Page -eq 'about') { $Window.Resources['NavActiveBrush'] } else { [System.Windows.Media.Brushes]::Transparent }
    $pageTitle = switch ($Page) { 'setup' { 'تنظیم نمایشگرها' } 'activity' { 'گزارش عملیات' } 'about' { 'درباره PCDisplaySwitch' } default { 'مدیریت نمایشگرها' } }
    Set-UiTextBlockText $script:PageTitle $pageTitle
    if ($Window -and $Window.IsLoaded) {
        try { Apply-UiBidiToLogicalTree $Window }
        catch { Write-AppLog ('Page Bidi normalization warning: ' + $_.Exception.Message) }
    }
}

function Get-StartupShortcutPath {
    $startupDirectory = [Environment]::GetFolderPath([Environment+SpecialFolder]::Startup)
    if ([string]::IsNullOrWhiteSpace($startupDirectory)) { throw 'Windows Startup folder could not be resolved.' }
    return (Join-Path $startupDirectory 'PCDisplaySwitch.lnk')
}

function Get-LauncherExePath {
    $candidate = $env:PCDISPLAYSWITCH_EXE
    if ([string]::IsNullOrWhiteSpace($candidate)) { return $null }
    try { $full = [System.IO.Path]::GetFullPath($candidate) } catch { return $null }
    if ((Test-Path -LiteralPath $full -PathType Leaf) -and [System.IO.Path]::GetFileName($full) -ieq 'PCDisplaySwitch.exe') { return $full }
    return $null
}

function Test-AutoStartEnabled {
    $shortcutPath = Get-StartupShortcutPath
    if (-not (Test-Path -LiteralPath $shortcutPath -PathType Leaf)) { return $false }
    $shell = $null
    $shortcut = $null
    try {
        $shell = New-Object -ComObject WScript.Shell
        $shortcut = $shell.CreateShortcut($shortcutPath)
        $expectedTarget = [System.IO.Path]::GetFullPath((Join-Path $env:SystemRoot 'System32\wscript.exe'))
        $actualTarget = if ($shortcut.TargetPath) { [System.IO.Path]::GetFullPath([string]$shortcut.TargetPath) } else { '' }
        $expectedScript = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot 'Run-PCDisplaySwitch.vbs'))
        $arguments = [string]$shortcut.Arguments
        $launcherExe = Get-LauncherExePath
        if ($launcherExe -and $actualTarget -ieq $launcherExe -and $arguments -match '(?i)(^|\s)--start-minimized(\s|$)') { return $true }
        $expectedScriptArgument = '"' + $expectedScript + '"'
        $scriptArgumentMatches = ($arguments.IndexOf($expectedScriptArgument, [StringComparison]::OrdinalIgnoreCase) -ge 0)
        return ($actualTarget -ieq $expectedTarget -and $scriptArgumentMatches -and $arguments -match '(?i)(^|\s)--start-minimized(\s|$)')
    } catch {
        throw ('Could not inspect Windows Startup shortcut: ' + $_.Exception.Message)
    } finally {
        if ($shortcut -and [Runtime.InteropServices.Marshal]::IsComObject($shortcut)) { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($shortcut) }
        if ($shell -and [Runtime.InteropServices.Marshal]::IsComObject($shell)) { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($shell) }
    }
}

function Set-AutoStartWithWindows([bool]$Enabled) {
    $shortcutPath = Get-StartupShortcutPath
    $scriptPath = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot 'Run-PCDisplaySwitch.vbs'))
    $launcherExe = Get-LauncherExePath
    if (-not $launcherExe -and -not (Test-Path -LiteralPath $scriptPath -PathType Leaf)) { throw 'Run-PCDisplaySwitch.vbs is missing; automatic startup cannot be configured.' }

    if ($Enabled) {
        if ((Test-Path -LiteralPath $shortcutPath -PathType Leaf) -and -not (Test-AutoStartEnabled)) {
            throw 'A different PCDisplaySwitch.lnk already exists in the Windows Startup folder. It was not overwritten.'
        }
        $shell = $null
        $shortcut = $null
        $createdByThisCall = $false
        try {
            $shell = New-Object -ComObject WScript.Shell
            $shortcut = $shell.CreateShortcut($shortcutPath)
            if ($launcherExe) {
                $shortcut.TargetPath = $launcherExe
                $shortcut.Arguments = '--start-minimized'
            } else {
                $shortcut.TargetPath = Join-Path $env:SystemRoot 'System32\wscript.exe'
                $shortcut.Arguments = '"' + $scriptPath + '" --start-minimized'
            }
            $shortcut.WorkingDirectory = $PSScriptRoot
            $shortcut.Description = 'Start PCDisplaySwitch minimized to the system tray.'
            $iconPath = Join-Path $AssetRoot 'pcdisplayswitch.ico'
            if (Test-Path -LiteralPath $iconPath -PathType Leaf) { $shortcut.IconLocation = $iconPath + ',0' }
            $shortcut.Save()
            $createdByThisCall = $true
        } finally {
            if ($shortcut -and [Runtime.InteropServices.Marshal]::IsComObject($shortcut)) { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($shortcut) }
            if ($shell -and [Runtime.InteropServices.Marshal]::IsComObject($shell)) { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($shell) }
        }
        if (-not (Test-AutoStartEnabled)) {
            if ($createdByThisCall -and (Test-Path -LiteralPath $shortcutPath -PathType Leaf)) { Remove-Item -LiteralPath $shortcutPath -Force -ErrorAction SilentlyContinue }
            throw 'The Windows Startup shortcut was created but could not be verified.'
        }
    } else {
        if (Test-Path -LiteralPath $shortcutPath -PathType Leaf) {
            if (-not (Test-AutoStartEnabled)) { throw 'The existing Startup shortcut does not belong to PCDisplaySwitch and was not removed.' }
            Remove-Item -LiteralPath $shortcutPath -Force
        }
    }

    $script:Settings.AutoStartWithWindows = [bool]$Enabled
    Save-Settings
    Update-AutoStartUi
}

function Update-AutoStartUi {
    if (-not $script:AutoStartState -or -not $script:BtnAutoStart) { return }
    try {
        $enabled = Test-AutoStartEnabled
        if ([bool]$script:Settings.AutoStartWithWindows -ne [bool]$enabled) {
            $script:Settings.AutoStartWithWindows = [bool]$enabled
            try { Save-Settings } catch { Write-AppLog ('Could not persist automatic startup state: ' + $_.Exception.Message) }
        }
        $autoStartMessage = if ($enabled) { 'با ورود کاربر به Windows، برنامه در System Tray اجرا می‌شود.' } else { 'غیرفعال · اجرای خودکار تنظیم نشده است.' }
        Set-UiTextBlockText $script:AutoStartState $autoStartMessage
        $autoStartButtonText = if ($enabled) { 'غیرفعال‌سازی' } else { 'فعال‌سازی' }
        Set-UiContentText $script:BtnAutoStart $autoStartButtonText
        $script:BtnAutoStart.IsEnabled = $true
    } catch {
        Set-UiTextBlockText $script:AutoStartState 'وضعیت اجرای خودکار قابل بررسی نیست.'
        Set-UiContentText $script:BtnAutoStart 'نامشخص'
        $script:BtnAutoStart.IsEnabled = $false
        Write-AppLog ('Automatic startup status could not be inspected: ' + $_.Exception.Message)
    }
}

function Initialize-GlobalHotkeys {
    if ($script:HotkeysInitialized) { return }
    try { Register-ConfiguredGlobalHotkeys }
    catch { Write-AppLog ('Global hotkey initialization failed: ' + $_.Exception.Message) }
    finally { $script:HotkeysInitialized = $true }
}

$XamlText = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" xmlns:shell="clr-namespace:System.Windows.Shell;assembly=PresentationFramework"
        Title="PCDisplaySwitch" Width="1260" Height="850" MinWidth="1040" MinHeight="720"
        WindowStartupLocation="CenterScreen" WindowStyle="None" ResizeMode="CanResize"
        Background="{DynamicResource AppBackgroundBrush}" Foreground="{DynamicResource MainTextBrush}" FlowDirection="{{flow}}" xml:lang="{{lang}}" TextOptions.TextFormattingMode="Ideal" TextOptions.TextRenderingMode="Auto" RenderOptions.BitmapScalingMode="HighQuality" UseLayoutRounding="True" SnapsToDevicePixels="True" FontSize="13">
    <shell:WindowChrome.WindowChrome><shell:WindowChrome CaptionHeight="48" ResizeBorderThickness="6" GlassFrameThickness="0" CornerRadius="18" UseAeroCaptionButtons="False"/></shell:WindowChrome.WindowChrome>
    <Window.Resources>
        <SolidColorBrush x:Key="AppBackgroundBrush" Color="#0A1020"/>
        <SolidColorBrush x:Key="HeaderBackgroundBrush" Color="#0D1729"/>
        <SolidColorBrush x:Key="SidebarBackgroundBrush" Color="#0E182A"/>
        <SolidColorBrush x:Key="PanelBackgroundBrush" Color="#121E31"/>
        <SolidColorBrush x:Key="PanelAltBackgroundBrush" Color="#172238"/>
        <SolidColorBrush x:Key="InputBackgroundBrush" Color="#0B1423"/>
        <SolidColorBrush x:Key="MainTextBrush" Color="#E8EEF9"/>
        <SolidColorBrush x:Key="MutedTextBrush" Color="#8FA2BC"/>
        <SolidColorBrush x:Key="SubtleTextBrush" Color="#5F7392"/>
        <SolidColorBrush x:Key="BorderBrush" Color="#263853"/>
        <SolidColorBrush x:Key="ChromeTextBrush" Color="#AEBBD0"/>
        <SolidColorBrush x:Key="PanelBrush" Color="#121B2D"/>
        <SolidColorBrush x:Key="PanelAltBrush" Color="#172238"/>
        <SolidColorBrush x:Key="LineBrush" Color="#263652"/>
        <SolidColorBrush x:Key="MutedBrush" Color="#91A2BC"/>
        <SolidColorBrush x:Key="AccentBrush" Color="#6B86FF"/>
        <SolidColorBrush x:Key="BusyOverlayBackdropBrush" Color="#B90A1020"/>
        <SolidColorBrush x:Key="BusyPanelBackgroundBrush" Color="#F0162439"/>
        <SolidColorBrush x:Key="BusyPanelBorderBrush" Color="#42618A"/>
        <SolidColorBrush x:Key="BusySpinnerTrackBrush" Color="#344B6C"/>
        <SolidColorBrush x:Key="BusySpinnerAccentBrush" Color="#78A0FF"/>
        <SolidColorBrush x:Key="BusyPrimaryTextBrush" Color="#F3F7FF"/>
        <SolidColorBrush x:Key="BusySecondaryTextBrush" Color="#91A6C4"/>
        <SolidColorBrush x:Key="BusyCounterBrush" Color="#8DAEFF"/>
        <SolidColorBrush x:Key="BusyDescriptionBrush" Color="#A7B7CD"/>
        <SolidColorBrush x:Key="BusyTrackBrush" Color="#283B58"/>
        <SolidColorBrush x:Key="BusyProgressHintBrush" Color="#7188A7"/>
        <SolidColorBrush x:Key="BusyPercentBrush" Color="#A9C0FF"/>
        <SolidColorBrush x:Key="HeroLogoBackgroundBrush" Color="#2B3F5F"/>
        <SolidColorBrush x:Key="HeroLogoBorderBrush" Color="#5876B4"/>
        <SolidColorBrush x:Key="HeroLogoTextBrush" Color="#C5D4FF"/>
        <SolidColorBrush x:Key="SidebarDividerBrush" Color="#24344E"/>
        <SolidColorBrush x:Key="ErrorBrush" Color="#FF8491"/>
        <SolidColorBrush x:Key="ErrorBackgroundBrush" Color="#4A2536"/>
        <SolidColorBrush x:Key="WarningBackgroundBrush" Color="#4B3A25"/>
        <SolidColorBrush x:Key="InfoBackgroundBrush" Color="#243A5D"/>
        <SolidColorBrush x:Key="InfoForegroundBrush" Color="#9DB7FF"/>
        <SolidColorBrush x:Key="DialogSecondaryBackgroundBrush" Color="#26364F"/>
        <SolidColorBrush x:Key="SuccessButtonBackgroundBrush" Color="#176E59"/>
        <SolidColorBrush x:Key="SuccessButtonHoverBrush" Color="#145E4B"/>
        <SolidColorBrush x:Key="SuccessButtonPressedBrush" Color="#104B3C"/>
        <SolidColorBrush x:Key="SuccessButtonForegroundBrush" Color="#FFFFFF"/>
        <Style TargetType="TextBlock">
            <Setter Property="FontFamily" Value="{DynamicResource AppFontFamily}"/>
            <Setter Property="TextAlignment" Value="Left"/>
        </Style>
        <Style x:Key="WindowChromeButton" TargetType="Button">
            <Setter Property="Width" Value="42"/><Setter Property="Height" Value="32"/>
            <Setter Property="Margin" Value="3,0"/><Setter Property="Padding" Value="0"/>
            <Setter Property="Cursor" Value="Hand"/><Setter Property="Focusable" Value="False"/><Setter Property="FocusVisualStyle" Value="{x:Null}"/>
            <Setter Property="Background" Value="Transparent"/><Setter Property="Foreground" Value="{DynamicResource ChromeTextBrush}"/>
            <Setter Property="BorderThickness" Value="0"/><Setter Property="FontFamily" Value="{DynamicResource AppFontFamily}"/>
            <Setter Property="shell:WindowChrome.IsHitTestVisibleInChrome" Value="True"/>
            <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
                <Border x:Name="ChromeButtonSurface" Background="{TemplateBinding Background}" CornerRadius="8" SnapsToDevicePixels="True">
                    <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center" RecognizesAccessKey="True"/>
                </Border>
                <ControlTemplate.Triggers>
                    <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="ChromeButtonSurface" Property="Background" Value="{DynamicResource ChromeHoverBrush}"/><Setter Property="Foreground" Value="{DynamicResource MainTextBrush}"/></Trigger>
                    <Trigger Property="IsPressed" Value="True"><Setter TargetName="ChromeButtonSurface" Property="Background" Value="{DynamicResource ChromePressedBrush}"/></Trigger>
                    <Trigger Property="IsEnabled" Value="False"><Setter TargetName="ChromeButtonSurface" Property="Opacity" Value="0.45"/></Trigger>
                </ControlTemplate.Triggers>
            </ControlTemplate></Setter.Value></Setter>
        </Style>
        <Style x:Key="CloseWindowChromeButton" TargetType="Button" BasedOn="{StaticResource WindowChromeButton}">
            <Setter Property="Foreground" Value="{DynamicResource ChromeTextBrush}"/>
            <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
                <Border x:Name="CloseButtonSurface" Background="Transparent" CornerRadius="8" SnapsToDevicePixels="True">
                    <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                </Border>
                <ControlTemplate.Triggers>
                    <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="CloseButtonSurface" Property="Background" Value="{DynamicResource CloseHoverBrush}"/><Setter Property="Foreground" Value="#FFFFFF"/></Trigger>
                    <Trigger Property="IsPressed" Value="True"><Setter TargetName="CloseButtonSurface" Property="Background" Value="{DynamicResource ClosePressedBrush}"/></Trigger>
                    <Trigger Property="IsEnabled" Value="False"><Setter TargetName="CloseButtonSurface" Property="Opacity" Value="0.45"/></Trigger>
                </ControlTemplate.Triggers>
            </ControlTemplate></Setter.Value></Setter>
        </Style>
        <Style TargetType="ToolTip">
            <Setter Property="FontFamily" Value="{DynamicResource AppFontFamily}"/>
            <Setter Property="FlowDirection" Value="{Binding PlacementTarget.FlowDirection, RelativeSource={RelativeSource Self}}"/>
            <Setter Property="Language" Value="{Binding PlacementTarget.Language, RelativeSource={RelativeSource Self}}"/>
        </Style>
        <Style x:Key="NavButton" TargetType="Button">
            <Setter Property="FontFamily" Value="{DynamicResource AppFontFamily}"/>
            <Setter Property="Foreground" Value="{DynamicResource ChromeTextBrush}"/><Setter Property="Background" Value="Transparent"/>
            <Setter Property="BorderThickness" Value="0"/><Setter Property="Padding" Value="16,12"/><Setter Property="HorizontalContentAlignment" Value="Left"/>
            <Setter Property="FontSize" Value="15"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Margin" Value="0,3"/>
            <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button"><Border x:Name="NavButtonBorder" Background="{TemplateBinding Background}" CornerRadius="10" Padding="{TemplateBinding Padding}"><Grid><Grid.ColumnDefinitions><ColumnDefinition Width="4"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions><Border x:Name="ActiveMark" Grid.Column="0" Background="Transparent" CornerRadius="2" Margin="0,3,10,3"/><ContentPresenter Grid.Column="1" VerticalAlignment="Center"/></Grid></Border><ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="NavButtonBorder" Property="Background" Value="{DynamicResource NavHoverBrush}"/><Setter Property="Foreground" Value="{DynamicResource MainTextBrush}"/></Trigger><DataTrigger Binding="{Binding Tag, RelativeSource={RelativeSource TemplatedParent}}" Value="Active"><Setter TargetName="NavButtonBorder" Property="Background" Value="{DynamicResource NavActiveBrush}"/><Setter TargetName="ActiveMark" Property="Background" Value="{DynamicResource NavActiveMarkBrush}"/><Setter Property="Foreground" Value="{DynamicResource MainTextBrush}"/><Setter Property="FontWeight" Value="SemiBold"/></DataTrigger><Trigger Property="IsEnabled" Value="False"><Setter TargetName="NavButtonBorder" Property="Opacity" Value="0.45"/></Trigger></ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
        </Style>
        <Style x:Key="PrimaryButton" TargetType="Button">
            <Setter Property="FontFamily" Value="{DynamicResource AppFontFamily}"/>
            <Setter Property="Foreground" Value="{DynamicResource PrimaryButtonForegroundBrush}"/><Setter Property="Background" Value="{DynamicResource PrimaryButtonBackgroundBrush}"/><Setter Property="BorderThickness" Value="0"/>
            <Setter Property="Padding" Value="20,13"/><Setter Property="FontSize" Value="15"/><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="Cursor" Value="Hand"/><Setter Property="FocusVisualStyle" Value="{x:Null}"/>
            <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button"><Border x:Name="ActionButtonBorder" Background="{TemplateBinding Background}" CornerRadius="11" Padding="{TemplateBinding Padding}"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border><ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="ActionButtonBorder" Property="Background" Value="{DynamicResource PrimaryButtonHoverBrush}"/></Trigger><Trigger Property="IsPressed" Value="True"><Setter TargetName="ActionButtonBorder" Property="Background" Value="{DynamicResource PrimaryButtonPressedBrush}"/></Trigger><Trigger Property="IsEnabled" Value="False"><Setter TargetName="ActionButtonBorder" Property="Opacity" Value="0.35"/></Trigger></ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
        </Style>
        <Style x:Key="SuccessButton" TargetType="Button" BasedOn="{StaticResource PrimaryButton}">
            <Setter Property="Background" Value="{DynamicResource SuccessButtonBackgroundBrush}"/>
            <Setter Property="Foreground" Value="{DynamicResource SuccessButtonForegroundBrush}"/>
            <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button"><Border x:Name="SuccessActionButtonBorder" Background="{TemplateBinding Background}" CornerRadius="11" Padding="{TemplateBinding Padding}"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border><ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="SuccessActionButtonBorder" Property="Background" Value="{DynamicResource SuccessButtonHoverBrush}"/></Trigger><Trigger Property="IsPressed" Value="True"><Setter TargetName="SuccessActionButtonBorder" Property="Background" Value="{DynamicResource SuccessButtonPressedBrush}"/></Trigger><Trigger Property="IsEnabled" Value="False"><Setter TargetName="SuccessActionButtonBorder" Property="Opacity" Value="0.35"/></Trigger></ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
        </Style>
        <Style x:Key="SecondaryButton" TargetType="Button" BasedOn="{StaticResource PrimaryButton}">
            <Setter Property="Background" Value="{DynamicResource SecondaryButtonBackgroundBrush}"/><Setter Property="Foreground" Value="{DynamicResource SecondaryButtonForegroundBrush}"/>
        </Style>
        <Style x:Key="LogListBox" TargetType="ListBox"><Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBox"><ScrollViewer Focusable="False" Padding="{TemplateBinding Padding}" FlowDirection="LeftToRight" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled"><ItemsPresenter FlowDirection="{{flow}}" Margin="0,0,12,0" SnapsToDevicePixels="{TemplateBinding SnapsToDevicePixels}"/></ScrollViewer></ControlTemplate></Setter.Value></Setter></Style>
        <Style x:Key="AppScrollBar" TargetType="ScrollBar">
            <Setter Property="Width" Value="10"/><Setter Property="Background" Value="{DynamicResource ScrollTrackBrush}"/><Setter Property="Foreground" Value="{DynamicResource ScrollThumbBrush}"/><Setter Property="MinWidth" Value="10"/>
            <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar"><Grid Background="Transparent" SnapsToDevicePixels="True"><Border Background="{DynamicResource ScrollTrackBrush}" CornerRadius="5" Margin="3,2"/><Track x:Name="PART_Track" Orientation="{TemplateBinding Orientation}" IsDirectionReversed="True" Focusable="False" Margin="0"><Track.DecreaseRepeatButton><RepeatButton Command="{x:Static ScrollBar.PageUpCommand}" Opacity="0" IsTabStop="False" Focusable="False"/></Track.DecreaseRepeatButton><Track.Thumb><Thumb><Thumb.Template><ControlTemplate TargetType="Thumb"><Border x:Name="ThumbBorder" Background="{DynamicResource ScrollThumbBrush}" CornerRadius="5" Margin="2"/><ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="ThumbBorder" Property="Background" Value="{DynamicResource ScrollThumbHoverBrush}"/></Trigger><Trigger Property="IsDragging" Value="True"><Setter TargetName="ThumbBorder" Property="Background" Value="{DynamicResource AccentBrush}"/></Trigger></ControlTemplate.Triggers></ControlTemplate></Thumb.Template></Thumb></Track.Thumb><Track.IncreaseRepeatButton><RepeatButton Command="{x:Static ScrollBar.PageDownCommand}" Opacity="0" IsTabStop="False" Focusable="False"/></Track.IncreaseRepeatButton></Track></Grid><ControlTemplate.Triggers><Trigger Property="Orientation" Value="Horizontal"><Setter Property="Height" Value="10"/><Setter Property="Width" Value="Auto"/><Setter TargetName="PART_Track" Property="IsDirectionReversed" Value="False"/></Trigger><Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.35"/></Trigger></ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
        </Style>
        <Style x:Key="FieldComboItem" TargetType="ComboBoxItem">
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="FontFamily" Value="{DynamicResource AppFontFamily}"/>
            <Setter Property="Foreground" Value="{DynamicResource MainTextBrush}"/>
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="Padding" Value="12,9"/>
            <Setter Property="HorizontalContentAlignment" Value="Stretch"/>
            <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBoxItem"><Border x:Name="ItemBorder" Background="{TemplateBinding Background}" CornerRadius="7" Padding="{TemplateBinding Padding}" Margin="3"><ContentPresenter VerticalAlignment="Center"/></Border><ControlTemplate.Triggers><Trigger Property="IsHighlighted" Value="True"><Setter TargetName="ItemBorder" Property="Background" Value="{DynamicResource NavHoverBrush}"/><Setter Property="Foreground" Value="{DynamicResource MainTextBrush}"/></Trigger><Trigger Property="IsSelected" Value="True"><Setter TargetName="ItemBorder" Property="Background" Value="{DynamicResource NavActiveBrush}"/><Setter Property="Foreground" Value="{DynamicResource MainTextBrush}"/></Trigger><Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.45"/></Trigger></ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
        </Style>
        <Style x:Key="FieldCombo" TargetType="ComboBox">
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="FontFamily" Value="{DynamicResource AppFontFamily}"/>
            <Setter Property="Height" Value="42"/><Setter Property="Padding" Value="10,7"/><Setter Property="Background" Value="{DynamicResource InputBackgroundBrush}"/><Setter Property="Foreground" Value="{DynamicResource MainTextBrush}"/>
            <Setter Property="BorderBrush" Value="{DynamicResource BorderBrush}"/><Setter Property="BorderThickness" Value="1"/><Setter Property="FontSize" Value="14"/><Setter Property="ItemContainerStyle" Value="{StaticResource FieldComboItem}"/><Setter Property="SnapsToDevicePixels" Value="True"/><Setter Property="ScrollViewer.CanContentScroll" Value="True"/>
            <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBox"><Grid>
                <ToggleButton x:Name="DropDownToggle" Cursor="Hand" Focusable="False" ClickMode="Press" IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}">
                    <ToggleButton.Template><ControlTemplate TargetType="ToggleButton"><Border x:Name="ComboChrome" Background="{DynamicResource InputBackgroundBrush}" BorderBrush="{DynamicResource BorderBrush}" BorderThickness="1" CornerRadius="9"><Grid Margin="11,0,10,0"><Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="18"/></Grid.ColumnDefinitions><Path Grid.Column="1" Data="M 2 4 L 7 9 L 12 4" Stroke="{DynamicResource MutedTextBrush}" StrokeThickness="1.7" StrokeStartLineCap="Round" StrokeEndLineCap="Round" VerticalAlignment="Center" HorizontalAlignment="Center"/></Grid></Border><ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="ComboChrome" Property="BorderBrush" Value="{DynamicResource AccentBrush}"/></Trigger><Trigger Property="IsChecked" Value="True"><Setter TargetName="ComboChrome" Property="BorderBrush" Value="{DynamicResource AccentBrush}"/><Setter TargetName="ComboChrome" Property="Background" Value="{DynamicResource PanelAltBackgroundBrush}"/></Trigger><Trigger Property="IsEnabled" Value="False"><Setter TargetName="ComboChrome" Property="Opacity" Value="0.45"/></Trigger></ControlTemplate.Triggers></ControlTemplate></ToggleButton.Template>
                </ToggleButton>
                <ContentPresenter x:Name="SelectionPresenter" IsHitTestVisible="False" Content="{TemplateBinding SelectionBoxItem}" ContentTemplate="{TemplateBinding SelectionBoxItemTemplate}" ContentStringFormat="{TemplateBinding SelectionBoxItemStringFormat}" Margin="12,0,38,0" VerticalAlignment="Center" HorizontalAlignment="Left"/>
                <Popup x:Name="PART_Popup" Placement="Bottom" IsOpen="{TemplateBinding IsDropDownOpen}" AllowsTransparency="True" Focusable="False" PopupAnimation="Fade">
                    <Border x:Name="DropDownBorder" Background="{DynamicResource InputBackgroundBrush}" BorderBrush="{DynamicResource BorderBrush}" BorderThickness="1" CornerRadius="10" Margin="0,5,0,0" MinWidth="{Binding ActualWidth, RelativeSource={RelativeSource TemplatedParent}}">
                        <Border.Resources><Style TargetType="ScrollBar" BasedOn="{StaticResource AppScrollBar}"/></Border.Resources>
                        <ScrollViewer MaxHeight="{TemplateBinding MaxDropDownHeight}" CanContentScroll="True" SnapsToDevicePixels="True" VerticalScrollBarVisibility="Auto" Background="Transparent" FlowDirection="LeftToRight"><ItemsPresenter FlowDirection="{Binding FlowDirection, RelativeSource={RelativeSource TemplatedParent}}" KeyboardNavigation.DirectionalNavigation="Contained"/></ScrollViewer>
                    </Border>
                </Popup>
            </Grid><ControlTemplate.Triggers><Trigger Property="HasItems" Value="False"><Setter TargetName="DropDownBorder" Property="MinHeight" Value="38"/></Trigger><Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/></Trigger></ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
        </Style>
        <Style x:Key="FieldLabel" TargetType="TextBlock"><Setter Property="Foreground" Value="{DynamicResource MutedTextBrush}"/><Setter Property="FontSize" Value="13"/><Setter Property="Margin" Value="0,0,0,8"/></Style>
        <Style x:Key="LogListItem" TargetType="ListBoxItem">
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="FontFamily" Value="{DynamicResource AppFontFamily}"/>
            <Setter Property="Foreground" Value="{DynamicResource MutedTextBrush}"/><Setter Property="Background" Value="Transparent"/><Setter Property="Padding" Value="9,7"/><Setter Property="HorizontalContentAlignment" Value="Stretch"/>
            <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem"><Border x:Name="LogItemBorder" Background="{TemplateBinding Background}" CornerRadius="6" Padding="{TemplateBinding Padding}" Margin="1"><ContentPresenter/></Border><ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="LogItemBorder" Property="Background" Value="{DynamicResource PanelAltBackgroundBrush}"/></Trigger><Trigger Property="IsSelected" Value="True"><Setter TargetName="LogItemBorder" Property="Background" Value="{DynamicResource LogSelectedBrush}"/><Setter Property="Foreground" Value="{DynamicResource MainTextBrush}"/></Trigger></ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
        </Style>
        <Style TargetType="ScrollBar" BasedOn="{StaticResource AppScrollBar}"/>
    </Window.Resources>
    <Grid x:Name="RootHost" ClipToBounds="True">
      <Border x:Name="AppSurface" BorderBrush="{DynamicResource BorderBrush}" BorderThickness="1" CornerRadius="18" Background="{DynamicResource AppBackgroundBrush}">
        <Grid>
            <Grid.RowDefinitions><RowDefinition Height="48"/><RowDefinition Height="*"/></Grid.RowDefinitions>
            <Border x:Name="TitleBarSurface" Grid.Row="0" Background="{DynamicResource HeaderBackgroundBrush}" CornerRadius="17,17,0,0" shell:WindowChrome.IsHitTestVisibleInChrome="True">
                <Grid x:Name="TitleBarGrid" Margin="18,0" FlowDirection="LeftToRight" Background="Transparent" shell:WindowChrome.IsHitTestVisibleInChrome="True">
                    <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                    <StackPanel x:Name="TitleDragRegion" Grid.Column="0" Orientation="Horizontal" VerticalAlignment="Center" FlowDirection="LeftToRight" Background="Transparent">
                        <Image x:Name="TitleLogoImage" Width="26" Height="26" Stretch="Uniform" RenderOptions.BitmapScalingMode="HighQuality"/>
                        <TextBlock Text="PCDisplaySwitch" Margin="10,0,0,0" FontSize="14" FontWeight="SemiBold" Foreground="{DynamicResource MainTextBrush}" VerticalAlignment="Center" FlowDirection="LeftToRight" TextAlignment="Left"/>
                        <Border Margin="12,0,0,0" Padding="8,4" CornerRadius="7" Background="{DynamicResource PanelAltBackgroundBrush}" VerticalAlignment="Center"><TextBlock x:Name="VersionTextHeader" Text="1.0.2" FontSize="11" Foreground="{DynamicResource SubtleTextBrush}" VerticalAlignment="Center" FlowDirection="LeftToRight" TextAlignment="Left"/></Border>
                    </StackPanel>
                    <StackPanel Grid.Column="1" Orientation="Horizontal" FlowDirection="LeftToRight" VerticalAlignment="Center" Margin="8,0,0,0" shell:WindowChrome.IsHitTestVisibleInChrome="True">
<Button x:Name="LanguageButton" Style="{StaticResource WindowChromeButton}" ToolTip="{{ui.78}}" AutomationProperties.Name="{{ui.78}}" Cursor="Hand" Focusable="False" shell:WindowChrome.IsHitTestVisibleInChrome="True">
                            <Viewbox Width="18" Height="18" Stretch="Uniform">
                                <Canvas Width="24" Height="24">
                                    <Ellipse Canvas.Left="3" Canvas.Top="3" Width="18" Height="18" Fill="Transparent" Stroke="{Binding Foreground, RelativeSource={RelativeSource AncestorType=Button}}" StrokeThickness="1.7"/>
                                    <Path x:Name="LanguageIcon" Data="M12,3 C7.2,7.5 7.2,16.5 12,21 M12,3 C16.8,7.5 16.8,16.5 12,21 M3,12 H21" Fill="Transparent" Stroke="{Binding Foreground, RelativeSource={RelativeSource AncestorType=Button}}" StrokeThickness="1.55" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
                                </Canvas>
                            </Viewbox>
                        </Button>
<Button x:Name="ThemeButton" Style="{StaticResource WindowChromeButton}" ToolTip="{{ui.00}}" AutomationProperties.Name="{{ui.00}}" Cursor="Hand" Focusable="False" shell:WindowChrome.IsHitTestVisibleInChrome="True">
                            <Viewbox Width="18" Height="18" Stretch="Uniform">
                                <Canvas Width="24" Height="24">
                                    <Grid x:Name="ThemeSunIcon" Width="24" Height="24">
                                        <Ellipse Width="8" Height="8" HorizontalAlignment="Center" VerticalAlignment="Center" Fill="Transparent" Stroke="{Binding Foreground, RelativeSource={RelativeSource AncestorType=Button}}" StrokeThickness="1.7"/>
                                        <Path Data="M12,1.5 V4.5 M12,19.5 V22.5 M1.5,12 H4.5 M19.5,12 H22.5 M4.6,4.6 L6.7,6.7 M17.3,17.3 L19.4,19.4 M4.6,19.4 L6.7,17.3 M17.3,6.7 L19.4,4.6" Fill="Transparent" Stroke="{Binding Foreground, RelativeSource={RelativeSource AncestorType=Button}}" StrokeThickness="1.7" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
                                    </Grid>
                                    <Path x:Name="ThemeMoonIcon" Data="M20.5,15.5 C18.9,16.1 17.2,16.2 15.5,15.6 C12.1,14.4 10.3,10.8 11.5,7.4 C12.1,5.7 13.4,4.4 15.1,3.8 C10.3,2.3 5.2,5 3.8,9.8 C2.3,14.6 5,19.7 9.8,21.2 C14.1,22.5 18.6,20.1 20.5,15.5 Z" Fill="{Binding Foreground, RelativeSource={RelativeSource AncestorType=Button}}" Visibility="Collapsed"/>
                                </Canvas>
                            </Viewbox>
                        </Button>
                        <Button x:Name="MinButton" Style="{StaticResource WindowChromeButton}" Content="—" FontSize="17" ToolTip="{{ui.01}}" AutomationProperties.Name="{{ui.01}}" Cursor="Hand" Focusable="False" shell:WindowChrome.IsHitTestVisibleInChrome="True"/>
                        <Button x:Name="MaxButton" Style="{StaticResource WindowChromeButton}" ToolTip="{{ui.79}}" AutomationProperties.Name="{{ui.79}}" Cursor="Hand" Focusable="False" shell:WindowChrome.IsHitTestVisibleInChrome="True">
                            <Viewbox Width="14" Height="14" Stretch="Uniform">
                                <Grid Width="24" Height="24">
                                    <Path x:Name="MaximizeIcon" Data="M5,5 H19 V19 H5 Z" Fill="Transparent" Stroke="{Binding Foreground, RelativeSource={RelativeSource AncestorType=Button}}" StrokeThickness="1.7"/>
                                    <Path x:Name="RestoreIcon" Data="M8,3 H21 V16 M16,8 H3 V21 H16 Z" Fill="Transparent" Stroke="{Binding Foreground, RelativeSource={RelativeSource AncestorType=Button}}" StrokeThickness="1.7" Visibility="Collapsed"/>
                                </Grid>
                            </Viewbox>
                        </Button>
                        <Button x:Name="CloseButton" Style="{StaticResource CloseWindowChromeButton}" Content="×" FontSize="21" ToolTip="{{ui.02}}" AutomationProperties.Name="{{ui.02}}" Cursor="Hand" Focusable="False" shell:WindowChrome.IsHitTestVisibleInChrome="True"/>
                    </StackPanel>
                </Grid>
            </Border>
            <Grid Grid.Row="1">
                <Grid.ColumnDefinitions><ColumnDefinition Width="232"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                <Border Grid.Column="0" Background="{DynamicResource SidebarBackgroundBrush}" BorderBrush="{DynamicResource BorderBrush}" BorderThickness="0,0,1,0" CornerRadius="0,0,0,17">
                    <DockPanel Margin="17,22,17,18">
                        <StackPanel DockPanel.Dock="Top">

                            <Button x:Name="NavOverview" Style="{StaticResource NavButton}" Content="{{ui.03}}"/>
                            <Button x:Name="NavSetup" Style="{StaticResource NavButton}" Content="{{ui.04}}"/>
                            <Button x:Name="NavActivity" Style="{StaticResource NavButton}" Content="{{ui.05}}"/>
                            <Button x:Name="NavAbout" Style="{StaticResource NavButton}" Content="{{ui.06}}"/>
                        </StackPanel>
                        <StackPanel DockPanel.Dock="Bottom" Margin="4,0,4,0">
                            <Border Height="1" Background="{DynamicResource SidebarDividerBrush}" Margin="0,0,0,14"/>

                            <TextBlock Text="Windows 10 / 11" Foreground="{DynamicResource MutedTextBrush}" FontSize="13" Margin="0,6,0,0" FlowDirection="LeftToRight"/>
                            <TextBlock x:Name="FontStatus" Visibility="Collapsed" Text="Dastkhat font · checking" Foreground="{DynamicResource SubtleTextBrush}" FontSize="11" Margin="0,8,0,0" FlowDirection="{{flow}}" TextWrapping="Wrap"/>
                        </StackPanel>
                    </DockPanel>
                </Border>
                <Grid Grid.Column="1" Margin="30,22,30,22">
                    <Grid.RowDefinitions><RowDefinition Height="72"/><RowDefinition Height="*"/><RowDefinition Height="34"/></Grid.RowDefinitions>
                    <Grid Grid.Row="0" FlowDirection="{{flow}}"><Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                        <StackPanel Grid.Column="0" VerticalAlignment="Center" FlowDirection="{{flow}}" HorizontalAlignment="Stretch" Margin="0,0,4,0"><TextBlock x:Name="PageTitle" Text="{{ui.07}}" FontSize="25" FontWeight="SemiBold" TextAlignment="Left" HorizontalAlignment="Stretch" TextWrapping="Wrap"/><TextBlock Text="{{ui.08}}" Foreground="{DynamicResource MutedTextBrush}" FontSize="12" Margin="0,4,0,0" TextAlignment="Left" HorizontalAlignment="Stretch" TextWrapping="Wrap"/></StackPanel>
                        <Border Grid.Column="1" Background="{DynamicResource ModeBadgeBackgroundBrush}" BorderBrush="{DynamicResource ModeBadgeBorderBrush}" BorderThickness="1" CornerRadius="20" Padding="13,7" VerticalAlignment="Center" Margin="18,0,0,0"><TextBlock x:Name="ModeBadge" Text="PC MODE" Foreground="{DynamicResource ModeBadgeForegroundBrush}" FontSize="11" FontWeight="Bold" FlowDirection="LeftToRight" TextAlignment="Center"/></Border>
                    </Grid>
                    <Grid Grid.Row="1">
                        <Grid x:Name="OverviewPage" Visibility="Visible">
                            <ScrollViewer VerticalScrollBarVisibility="Auto" FlowDirection="LeftToRight"><StackPanel Margin="0,6,14,0" FlowDirection="{{flow}}">
                                <Border x:Name="WorkspaceHeroImage" Background="{DynamicResource HeroFallbackBrush}" BorderBrush="{DynamicResource HeroBorderBrush}" BorderThickness="1" CornerRadius="20" Padding="0" Margin="0,0,0,20" Height="210" ClipToBounds="True" SnapsToDevicePixels="True" UseLayoutRounding="True">
                                    <Grid ClipToBounds="True">
                                        <Border Background="{DynamicResource HeroOverlayBrush}" CornerRadius="19">
                                            <Grid Margin="34,22" FlowDirection="{{flow}}">
                                                <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                                                <StackPanel Grid.Column="0" VerticalAlignment="Center" HorizontalAlignment="Stretch" FlowDirection="{{flow}}" Margin="0,0,8,0">
                                                    <TextBlock Text="{{ui.09}}" FontSize="24" FontWeight="SemiBold" Foreground="{DynamicResource HeroTitleBrush}" TextAlignment="Left" HorizontalAlignment="Stretch" TextWrapping="Wrap"/>
                                                    <TextBlock Text="{{ui.10}}" Foreground="{DynamicResource HeroBodyBrush}" FontSize="13" Margin="0,7,0,0" TextAlignment="Left" HorizontalAlignment="Stretch" TextWrapping="Wrap"/>
                                                    <TextBlock x:Name="StatusText" Text="{{ui.11}}" Foreground="{DynamicResource HeroStatusBrush}" FontSize="12" Margin="0,13,0,0" TextAlignment="Left" HorizontalAlignment="Stretch" TextWrapping="Wrap"/>
                                                </StackPanel>
                                                <Border Grid.Column="1" Width="82" Height="82" CornerRadius="20" Background="{DynamicResource HeroLogoBackgroundBrush}" BorderBrush="{DynamicResource HeroLogoBorderBrush}" BorderThickness="1" VerticalAlignment="Center" Margin="26,0,0,0">
                                                    <Image x:Name="HeroLogoImage" Margin="9" Stretch="Uniform" RenderOptions.BitmapScalingMode="HighQuality"/>
                                                </Border>
                                            </Grid>
                                        </Border>
                                    </Grid>
                                </Border>
                                <Grid Margin="0,0,0,14" FlowDirection="{{flow}}"><Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions><TextBlock Text="{{ui.12}}" FontSize="17" FontWeight="SemiBold"/><TextBlock Grid.Column="1" Text="{{ui.13}}" Foreground="{DynamicResource SubtleTextBrush}" FontSize="11" VerticalAlignment="Center"/></Grid>
                                <Grid Margin="0,0,0,18" FlowDirection="{{flow}}"><Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width="14"/><ColumnDefinition/></Grid.ColumnDefinitions>
                                    <Border Grid.Column="0" Background="{DynamicResource PanelBackgroundBrush}" BorderBrush="{DynamicResource ModePcBorderBrush}" BorderThickness="1" CornerRadius="15" Padding="13">
                                        <Grid FlowDirection="LeftToRight"><Grid.ColumnDefinitions><ColumnDefinition Width="128"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                                            <Border Background="Transparent" CornerRadius="11" ClipToBounds="True" Margin="0,0,12,0"><Image x:Name="PcModeImage" Stretch="Uniform" Margin="2" RenderOptions.BitmapScalingMode="HighQuality"/></Border>
                                            <StackPanel Grid.Column="1" VerticalAlignment="Center" FlowDirection="{{flow}}" HorizontalAlignment="Stretch">
                                                <TextBlock Text="PC MODE" Foreground="{DynamicResource PcBadgeForegroundBrush}" FontSize="16" FontWeight="Bold" FlowDirection="LeftToRight"/>
                                                <TextBlock Text="{{ui.14}}" Foreground="{DynamicResource MainTextBrush}" FontSize="13" Margin="0,7,0,0" TextAlignment="Left" HorizontalAlignment="Stretch"/>
                                                <TextBlock Text="{{ui.15}}" Foreground="{DynamicResource MutedTextBrush}" FontSize="11" TextWrapping="Wrap" TextAlignment="Left" HorizontalAlignment="Stretch" Margin="0,4,0,12"/>
                                                <Button x:Name="BtnPcMode" Style="{StaticResource PrimaryButton}" Content="{{ui.16}}" HorizontalAlignment="Stretch" Padding="10,9"/>
                                            </StackPanel>
                                        </Grid>
                                    </Border>
                                    <Border Grid.Column="2" Background="{DynamicResource PanelBackgroundBrush}" BorderBrush="{DynamicResource ModePs5BorderBrush}" BorderThickness="1" CornerRadius="15" Padding="13">
                                        <Grid FlowDirection="LeftToRight"><Grid.ColumnDefinitions><ColumnDefinition Width="128"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                                            <Border Background="Transparent" CornerRadius="11" ClipToBounds="True" Margin="0,0,12,0"><Image x:Name="Ps5ModeImage" Stretch="Uniform" Margin="2" RenderOptions.BitmapScalingMode="HighQuality"/></Border>
                                            <StackPanel Grid.Column="1" VerticalAlignment="Center" FlowDirection="{{flow}}" HorizontalAlignment="Stretch">
                                                <TextBlock Text="CONSOLE MODE" Foreground="{DynamicResource Ps5BadgeForegroundBrush}" FontSize="16" FontWeight="Bold" FlowDirection="LeftToRight"/>
                                                <TextBlock Text="{{ui.17}}" Foreground="{DynamicResource MainTextBrush}" FontSize="13" Margin="0,7,0,0" TextAlignment="Left" HorizontalAlignment="Stretch"/>
                                                <TextBlock Text="{{ui.18}}" Foreground="{DynamicResource MutedTextBrush}" FontSize="11" TextWrapping="Wrap" TextAlignment="Left" HorizontalAlignment="Stretch" Margin="0,4,0,12"/>
                                                <Button x:Name="BtnPs5Mode" Style="{StaticResource SuccessButton}" Content="{{ui.19}}" HorizontalAlignment="Stretch" Padding="10,9"/>
                                            </StackPanel>
                                        </Grid>
                                    </Border>
                                </Grid>
                                <Border Background="{DynamicResource PanelBackgroundBrush}" BorderBrush="{DynamicResource BorderBrush}" BorderThickness="1" CornerRadius="12" Padding="10" Margin="0,0,0,16">
                                    <StackPanel Orientation="Horizontal" HorizontalAlignment="Center" FlowDirection="{{flow}}">
                                        <Border Background="{DynamicResource PcBadgeBackgroundBrush}" CornerRadius="7" Padding="10,5"><TextBlock Text="PC" Foreground="{DynamicResource PcBadgeForegroundBrush}" FontWeight="Bold" FontSize="11"/></Border>
                                        <TextBlock Text="  HDMI  →  INPUT DISPLAY  ←  DisplayPort  " Foreground="{DynamicResource MutedTextBrush}" FontSize="11" VerticalAlignment="Center" FlowDirection="LeftToRight"/>
                                        <Border Background="{DynamicResource Ps5BadgeBackgroundBrush}" CornerRadius="7" Padding="10,5"><TextBlock Text="CONSOLE" Foreground="{DynamicResource Ps5BadgeForegroundBrush}" FontWeight="Bold" FontSize="11"/></Border>
                                    </StackPanel>
                                </Border>
                                <Grid Margin="0,0,0,14" FlowDirection="{{flow}}"><Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions><TextBlock Text="{{ui.20}}" FontSize="17" FontWeight="SemiBold"/><Button x:Name="BtnRefresh" Grid.Column="1" Style="{StaticResource SecondaryButton}" Padding="13,7" Content="{{ui.21}}" FontSize="13"/></Grid>
                                <Grid><Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width="14"/><ColumnDefinition/></Grid.ColumnDefinitions>
                                    <Border Grid.Column="0" Background="{DynamicResource PanelBackgroundBrush}" BorderBrush="{DynamicResource BorderBrush}" BorderThickness="1" CornerRadius="13" Padding="16"><StackPanel><TextBlock Text="INPUT DISPLAY" Foreground="{DynamicResource SubtleTextBrush}" FontSize="11" FontWeight="Bold" FlowDirection="LeftToRight"/><TextBlock x:Name="AsusCardName" Text="{{ui.22}}" FlowDirection="{{flow}}" FontWeight="SemiBold" FontSize="14" Margin="0,8,0,0"/><TextBlock x:Name="AsusCardConnection" Text="{{ui.23}}" Foreground="{DynamicResource MutedTextBrush}" FontSize="13" Margin="0,6,0,0"/><TextBlock x:Name="AsusCardState" Text="UNKNOWN" Foreground="{DynamicResource WarningBrush}" FontSize="11" FontWeight="Bold" Margin="0,12,0,0" FlowDirection="LeftToRight"/></StackPanel></Border>
                                    <Border Grid.Column="2" Background="{DynamicResource PanelBackgroundBrush}" BorderBrush="{DynamicResource BorderBrush}" BorderThickness="1" CornerRadius="13" Padding="16"><StackPanel><TextBlock Text="WINDOWS DESKTOP" Foreground="{DynamicResource SubtleTextBrush}" FontSize="11" FontWeight="Bold" FlowDirection="LeftToRight"/><TextBlock x:Name="SecondaryCardName" Text="{{ui.24}}" FlowDirection="{{flow}}" FontWeight="SemiBold" FontSize="14" Margin="0,8,0,0"/><TextBlock x:Name="SecondaryCardConnection" Text="{{ui.23}}" Foreground="{DynamicResource MutedTextBrush}" FontSize="13" Margin="0,6,0,0"/><TextBlock x:Name="SecondaryCardState" Text="UNKNOWN" Foreground="{DynamicResource WarningBrush}" FontSize="11" FontWeight="Bold" Margin="0,12,0,0" FlowDirection="LeftToRight"/></StackPanel></Border>
                                </Grid>
                            </StackPanel></ScrollViewer>
                        </Grid>
                        <Grid x:Name="SetupPage" Visibility="Collapsed">
                            <ScrollViewer VerticalScrollBarVisibility="Auto" FlowDirection="LeftToRight"><StackPanel Margin="0,6,14,0" FlowDirection="{{flow}}">
                                <Border Background="{DynamicResource PanelBackgroundBrush}" BorderBrush="{DynamicResource BorderBrush}" BorderThickness="1" CornerRadius="14" Padding="19" Margin="0,0,0,14">
                                    <StackPanel><TextBlock Text="{{ui.25}}" FontSize="17" FontWeight="SemiBold"/><TextBlock Text="{{ui.26}}" Foreground="{DynamicResource MutedTextBrush}" FontSize="13" TextWrapping="Wrap" Margin="0,7,0,15"/>
                                        <TextBlock Style="{StaticResource FieldLabel}" Text="{{ui.27}}"/><ComboBox x:Name="AsusCombo" FlowDirection="LeftToRight" Style="{StaticResource FieldCombo}" Margin="0,0,0,13"/>
                                        <TextBlock Style="{StaticResource FieldLabel}" Text="{{ui.28}}"/><ComboBox x:Name="SecondaryCombo" FlowDirection="LeftToRight" Style="{StaticResource FieldCombo}"/>
                                        <StackPanel Orientation="Horizontal" Margin="0,15,0,0"><Button x:Name="BtnAutoConfigure" Style="{StaticResource PrimaryButton}" Content="{{ui.29}}" Padding="15,9"/><Button x:Name="BtnScan" Style="{StaticResource SecondaryButton}" Content="{{ui.30}}" Padding="15,9" Margin="9,0,0,0"/><Button x:Name="BtnSaveDevices" Style="{StaticResource SecondaryButton}" Content="{{ui.31}}" Padding="15,9" Margin="9,0,0,0"/></StackPanel>
                                        <Border Background="{DynamicResource PanelAltBackgroundBrush}" BorderBrush="{DynamicResource BorderBrush}" BorderThickness="1" CornerRadius="10" Padding="12" Margin="0,16,0,0">
                                            <StackPanel>
                                                <CheckBox x:Name="ChkStrictSecondScreenOnly" IsChecked="False" FlowDirection="{{flow}}" HorizontalAlignment="Left" Foreground="{DynamicResource MainTextBrush}" FontWeight="SemiBold" Content="{{ui.32}}"/>
                                                <TextBlock Text="{{ui.33}}" Foreground="{DynamicResource MutedTextBrush}" FontSize="11" TextWrapping="Wrap" Margin="0,8,0,0"/>
                                            </StackPanel>
                                        </Border>
                                    </StackPanel>
                                </Border>
                                <Border Background="{DynamicResource PanelBackgroundBrush}" BorderBrush="{DynamicResource BorderBrush}" BorderThickness="1" CornerRadius="14" Padding="19" Margin="0,0,0,14">
                                    <StackPanel><Grid><Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions><TextBlock Text="{{ui.34}}" FontSize="17" FontWeight="SemiBold"/><TextBlock x:Name="DdcState" Grid.Column="1" Text="NOT CHECKED" Foreground="{DynamicResource WarningBrush}" FontSize="11" FontWeight="Bold" VerticalAlignment="Center" FlowDirection="LeftToRight"/></Grid>
                                        <TextBlock Text="{{ui.35}}" Foreground="{DynamicResource MutedTextBrush}" FontSize="13" TextWrapping="Wrap" Margin="0,7,0,14"/>
                                        <StackPanel Orientation="Horizontal"><Button x:Name="BtnReadDdc" Style="{StaticResource SecondaryButton}" Content="{{ui.36}}" HorizontalAlignment="Left" Padding="15,9"/><Button x:Name="BtnInstallCmm" Style="{StaticResource SecondaryButton}" Content="{{ui.37}}" Padding="15,9" Margin="9,0,0,0"/></StackPanel>
                                        <Grid Margin="0,16,0,0"><Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width="14"/><ColumnDefinition/></Grid.ColumnDefinitions><StackPanel Grid.Column="0"><TextBlock Style="{StaticResource FieldLabel}" Text="{{ui.38}}"/><ComboBox x:Name="DpCombo" FlowDirection="LeftToRight" DisplayMemberPath="Label" Style="{StaticResource FieldCombo}"/></StackPanel><StackPanel Grid.Column="2"><TextBlock Style="{StaticResource FieldLabel}" Text="{{ui.39}}"/><ComboBox x:Name="HdmiCombo" FlowDirection="LeftToRight" DisplayMemberPath="Label" Style="{StaticResource FieldCombo}"/></StackPanel></Grid>
                                        <Grid Margin="0,12,0,0"><Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width="14"/><ColumnDefinition/></Grid.ColumnDefinitions><StackPanel Grid.Column="0"><TextBlock Style="{StaticResource FieldLabel}" Text="{{ui.40}}"/><TextBox x:Name="DpCustomCodeText" Height="38" Padding="10,7" FlowDirection="LeftToRight" FontSize="13" Background="{DynamicResource InputBackgroundBrush}" Foreground="{DynamicResource MainTextBrush}" BorderBrush="{DynamicResource BorderBrush}" BorderThickness="1"/></StackPanel><StackPanel Grid.Column="2"><TextBlock Style="{StaticResource FieldLabel}" Text="{{ui.41}}"/><TextBox x:Name="HdmiCustomCodeText" Height="38" Padding="10,7" FlowDirection="LeftToRight" FontSize="13" Background="{DynamicResource InputBackgroundBrush}" Foreground="{DynamicResource MainTextBrush}" BorderBrush="{DynamicResource BorderBrush}" BorderThickness="1"/></StackPanel></Grid>
                                        <TextBlock Text="{{ui.42}}" Foreground="{DynamicResource MutedTextBrush}" FontSize="11" TextWrapping="Wrap" Margin="0,7,0,0"/>
                                        <StackPanel Margin="0,13,0,0"><TextBlock Style="{StaticResource FieldLabel}" Text="{{ui.43}}"/><ComboBox x:Name="InputByteModeCombo" FlowDirection="{{flow}}" DisplayMemberPath="Label" SelectedValuePath="Value" Style="{StaticResource FieldCombo}"/><TextBlock Text="{{ui.44}}" Foreground="{DynamicResource MutedTextBrush}" FontSize="11" TextWrapping="Wrap" Margin="0,6,0,0"/></StackPanel>
                                        <StackPanel Orientation="Horizontal" Margin="0,14,0,0"><Button x:Name="BtnTestDp" Style="{StaticResource SecondaryButton}" Content="{{ui.45}}" Padding="14,9"/><Button x:Name="BtnTestHdmi" Style="{StaticResource SecondaryButton}" Content="{{ui.46}}" Padding="14,9" Margin="9,0,0,0"/><Button x:Name="BtnSaveInputs" Style="{StaticResource PrimaryButton}" Content="{{ui.47}}" Padding="14,9" Margin="9,0,0,0"/></StackPanel>
                                        <TextBox x:Name="DdcText" Margin="0,14,0,0" Height="115" Background="{DynamicResource InputBackgroundBrush}" Foreground="{DynamicResource MutedTextBrush}" BorderBrush="{DynamicResource BorderBrush}" BorderThickness="1" FontSize="11" FlowDirection="LeftToRight" IsReadOnly="True" TextWrapping="Wrap" VerticalScrollBarVisibility="Auto" Padding="10"/>
                                    </StackPanel>
                                </Border>
                                <Border Background="{DynamicResource PanelBackgroundBrush}" BorderBrush="{DynamicResource BorderBrush}" BorderThickness="1" CornerRadius="14" Padding="19">
                                    <StackPanel><TextBlock Text="{{ui.48}}" FontSize="17" FontWeight="SemiBold"/><TextBlock Text="{{ui.49}}" Foreground="{DynamicResource MutedTextBrush}" FontSize="13" TextWrapping="Wrap" Margin="0,7,0,14"/><StackPanel Orientation="Horizontal"><Button x:Name="BtnSaveLayout" Style="{StaticResource PrimaryButton}" Content="{{ui.50}}" Padding="15,9"/><Button x:Name="BtnInstallTool" Style="{StaticResource SecondaryButton}" Content="{{ui.51}}" Padding="15,9" Margin="9,0,0,0"/></StackPanel><TextBlock x:Name="ToolState" Text="Display helper status: checking..." Foreground="{DynamicResource MutedTextBrush}" FontSize="13" FlowDirection="{{flow}}" TextWrapping="Wrap" Margin="0,13,0,0"/>
                                        <Border Background="{DynamicResource PanelAltBackgroundBrush}" CornerRadius="10" Padding="12" Margin="0,14,0,0">
                                            <Grid><Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                                                <StackPanel><TextBlock Text="{{ui.52}}" FontWeight="SemiBold"/><TextBlock x:Name="AutoStartState" Text="{{ui.53}}" Foreground="{DynamicResource MutedTextBrush}" FontSize="11" Margin="0,4,0,0"/></StackPanel>
                                                <Button x:Name="BtnAutoStart" Grid.Column="1" Style="{StaticResource SecondaryButton}" Content="{{ui.54}}" Padding="13,8" VerticalAlignment="Center"/>
                                            </Grid>
                                        </Border>
                                    </StackPanel>
                                </Border>
                            <Button x:Name="BtnAutomationSettings" Style="{StaticResource SecondaryButton}" Content="{{ui.55}}" Padding="15,9" HorizontalAlignment="Left" Margin="0,14,0,0"/>
                            </StackPanel></ScrollViewer>
                        </Grid>
                        <Grid x:Name="ActivityPage" Visibility="Collapsed">
                            <Border Background="{DynamicResource PanelBackgroundBrush}" BorderBrush="{DynamicResource BorderBrush}" BorderThickness="1" CornerRadius="14" Padding="17"><DockPanel><Grid DockPanel.Dock="Top" FlowDirection="{{flow}}" Margin="0,0,0,13"><Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions><TextBlock Grid.Column="0" Text="{{ui.56}}" FontSize="17" FontWeight="SemiBold" TextAlignment="Left" HorizontalAlignment="Stretch" VerticalAlignment="Center"/><Button x:Name="BtnClearLog" Grid.Column="1" Style="{StaticResource SecondaryButton}" Content="{{ui.57}}" Padding="11,6" FontSize="11" Margin="12,0,0,0"/></Grid><ListBox x:Name="LogList" Style="{StaticResource LogListBox}" Background="Transparent" BorderThickness="0" Foreground="{DynamicResource MutedTextBrush}" FontSize="11" FlowDirection="{{flow}}" ItemContainerStyle="{StaticResource LogListItem}"/></DockPanel></Border>
                        </Grid>
                        <Grid x:Name="AboutPage" Visibility="Collapsed">
                            <ScrollViewer VerticalScrollBarVisibility="Auto" FlowDirection="LeftToRight">
                                <StackPanel Margin="0,6,14,0" FlowDirection="{{flow}}">
                                    <Border Background="{DynamicResource PanelBackgroundBrush}" BorderBrush="{DynamicResource BorderBrush}" BorderThickness="1" CornerRadius="16" Padding="24" Margin="0,0,0,14">
                                        <StackPanel FlowDirection="{{flow}}" HorizontalAlignment="Stretch">
                                            <TextBlock Text="{{ui.58}}" FontSize="23" FontWeight="SemiBold" TextAlignment="Left" HorizontalAlignment="Stretch"/>
                                            <TextBlock Text="{{ui.59}}" Foreground="{DynamicResource MutedTextBrush}" FontSize="13" Margin="0,7,0,0" TextAlignment="Left" HorizontalAlignment="Stretch"/>
                                            <TextBlock Text="{{ui.60}}" Foreground="{DynamicResource MainTextBrush}" FontSize="13" TextWrapping="Wrap" Margin="0,16,0,0" TextAlignment="Left" HorizontalAlignment="Stretch"/>
                                            <TextBlock x:Name="AboutVersionText" Text="" Foreground="{DynamicResource SubtleTextBrush}" FontSize="11" FlowDirection="LeftToRight" TextAlignment="Left" HorizontalAlignment="Stretch" Margin="0,12,0,0"/>
                                            <StackPanel Orientation="Horizontal" HorizontalAlignment="Left" FlowDirection="{{flow}}" Margin="0,18,0,0">
                                                <Button x:Name="BtnAboutWebsite" Style="{StaticResource PrimaryButton}" Cursor="Hand" Padding="18,11" MinWidth="250" ToolTip="{{ui.61}}" AutomationProperties.Name="{{ui.62}}">
                                                    <Grid FlowDirection="{{flow}}"><Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                                                        <TextBlock Grid.Column="0" Tag="IconGlyph" Text="&#xE774;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="20" VerticalAlignment="Center"/>
                                                        <StackPanel Grid.Column="1" Margin="12,0,0,0"><TextBlock Text="{{ui.62}}" FontSize="14" FontWeight="SemiBold" HorizontalAlignment="Left"/><TextBlock Text="matinshahabadi.ir" FontSize="12" Opacity="0.85" FlowDirection="LeftToRight" HorizontalAlignment="Left" Margin="0,2,0,0"/></StackPanel>
                                                    </Grid>
                                                </Button>
                                                <Button x:Name="BtnAboutGithub" Style="{StaticResource SecondaryButton}" Cursor="Hand" Padding="18,11" MinWidth="250" Margin="12,0,0,0" ToolTip="{{ui.63}}" AutomationProperties.Name="{{ui.64}}">
                                                    <Grid FlowDirection="{{flow}}"><Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                                                        <TextBlock Grid.Column="0" Tag="IconGlyph" Text="&#xE943;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="20" VerticalAlignment="Center"/>
                                                        <StackPanel Grid.Column="1" Margin="12,0,0,0"><TextBlock Text="{{ui.65}}" FontSize="14" FontWeight="SemiBold" HorizontalAlignment="Left"/><TextBlock Text="github.com/power0matin" FontSize="12" Opacity="0.85" FlowDirection="LeftToRight" HorizontalAlignment="Left" Margin="0,2,0,0"/></StackPanel>
                                                    </Grid>
                                                </Button>
                                            </StackPanel>
                                        </StackPanel>
                                    </Border>
                                    <Grid Margin="0,0,0,14" FlowDirection="{{flow}}">
                                        <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="14"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                                        <Border Grid.Column="0" Background="{DynamicResource PanelBackgroundBrush}" BorderBrush="{DynamicResource BorderBrush}" BorderThickness="1" CornerRadius="14" Padding="19">
                                            <StackPanel FlowDirection="{{flow}}">
                                                <TextBlock Text="{{ui.66}}" FontSize="16" FontWeight="SemiBold" TextAlignment="Left" HorizontalAlignment="Stretch"/>
                                                <TextBlock Text="{{ui.67}}" Foreground="{DynamicResource MutedTextBrush}" FontSize="12" TextWrapping="Wrap" Margin="0,9,0,0" TextAlignment="Left" HorizontalAlignment="Stretch"/>
                                            </StackPanel>
                                        </Border>
                                        <Border Grid.Column="2" Background="{DynamicResource PanelBackgroundBrush}" BorderBrush="{DynamicResource BorderBrush}" BorderThickness="1" CornerRadius="14" Padding="19">
                                            <StackPanel FlowDirection="{{flow}}">
                                                <TextBlock Text="{{ui.68}}" FontSize="16" FontWeight="SemiBold" TextAlignment="Left" HorizontalAlignment="Stretch"/>
                                                <TextBlock Text="{{ui.69}}" Foreground="{DynamicResource MutedTextBrush}" FontSize="12" TextWrapping="Wrap" Margin="0,9,0,0" TextAlignment="Left" HorizontalAlignment="Stretch"/>
                                            </StackPanel>
                                        </Border>
                                    </Grid>
                                    <Border Background="{DynamicResource PanelAltBackgroundBrush}" BorderBrush="{DynamicResource BorderBrush}" BorderThickness="1" CornerRadius="14" Padding="19">
                                        <StackPanel FlowDirection="{{flow}}">
                                            <TextBlock Text="{{ui.70}}" FontSize="16" FontWeight="SemiBold" TextAlignment="Left" HorizontalAlignment="Stretch"/>
                                            <TextBlock Text="{{ui.71}}" Foreground="{DynamicResource MutedTextBrush}" FontSize="12" TextWrapping="Wrap" Margin="0,9,0,0" TextAlignment="Left" HorizontalAlignment="Stretch"/>
                                            <TextBlock Text="{{ui.72}}" Foreground="{DynamicResource SubtleTextBrush}" FontSize="11" Margin="0,12,0,0" TextAlignment="Left" HorizontalAlignment="Stretch"/>
                                        </StackPanel>
                                    </Border>
                                </StackPanel>
                            </ScrollViewer>
                        </Grid>
                    </Grid>
                    <Grid Grid.Row="2" FlowDirection="LeftToRight"><Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions><TextBlock Text="PCDISPLAYSWITCH · WINDOWS MONITOR INPUT SWITCHER" Foreground="{DynamicResource SubtleTextBrush}" FontSize="11" VerticalAlignment="Center" FlowDirection="LeftToRight"/><TextBlock x:Name="VersionTextFooter" Text="" Grid.Column="1" Margin="16,0,0,0" Foreground="{DynamicResource SubtleTextBrush}" FontSize="11" VerticalAlignment="Center" FlowDirection="{{flow}}"/></Grid>
                </Grid>
            </Grid>
        </Grid>
      </Border>
      <Grid x:Name="BusyOverlay" Visibility="Collapsed" Panel.ZIndex="100" Background="{DynamicResource BusyOverlayBackdropBrush}" IsHitTestVisible="True">
        <Border Width="470" MaxWidth="520" Padding="30,28,30,26" CornerRadius="22" Background="{DynamicResource BusyPanelBackgroundBrush}" BorderBrush="{DynamicResource BusyPanelBorderBrush}" BorderThickness="1" HorizontalAlignment="Center" VerticalAlignment="Center">
          <Border.Effect><DropShadowEffect BlurRadius="30" ShadowDepth="8" Opacity="0.34" Color="#000000"/></Border.Effect>
          <StackPanel>
            <Grid Margin="0,0,0,18">
              <Grid.ColumnDefinitions><ColumnDefinition Width="52"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
              <Grid Width="42" Height="42" VerticalAlignment="Center">
                <Ellipse Stroke="{DynamicResource BusySpinnerTrackBrush}" StrokeThickness="4"/>
                <Ellipse x:Name="BusySpinnerArc" Stroke="{DynamicResource BusySpinnerAccentBrush}" StrokeThickness="4" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeDashArray="2.1,3.8" RenderTransformOrigin="0.5,0.5"><Ellipse.RenderTransform><RotateTransform x:Name="BusySpinnerRotate" Angle="0"/></Ellipse.RenderTransform></Ellipse>
              </Grid>
              <StackPanel Grid.Column="1" VerticalAlignment="Center" Margin="10,0,0,0">
                <TextBlock x:Name="BusyTitle" Text="{{ui.73}}" Foreground="{DynamicResource BusyPrimaryTextBrush}" FontSize="18" FontWeight="SemiBold"/>
                <TextBlock x:Name="BusySubtitle" Text="PCDisplaySwitch · Workflow" Foreground="{DynamicResource BusySecondaryTextBrush}" FontSize="11" FlowDirection="LeftToRight"/>
              </StackPanel>
            </Grid>
            <TextBlock x:Name="BusyStepCounter" Text="{{ui.74}}" Foreground="{DynamicResource BusyCounterBrush}" FontSize="12" FontWeight="Bold" Margin="0,0,0,7"/>
            <TextBlock x:Name="BusyStepTitle" Text="{{ui.75}}" Foreground="{DynamicResource BusyPrimaryTextBrush}" FontSize="16" FontWeight="SemiBold" TextWrapping="Wrap"/>
            <TextBlock x:Name="BusyStepDescription" Text="{{ui.76}}" Foreground="{DynamicResource BusyDescriptionBrush}" FontSize="12" TextWrapping="Wrap" Margin="0,8,0,20"/>
            <ProgressBar x:Name="BusyProgressBar" Height="5" Minimum="0" Maximum="100" Value="0" IsIndeterminate="False" Background="{DynamicResource BusyTrackBrush}" Foreground="{DynamicResource BusySpinnerAccentBrush}" BorderThickness="0"/>
            <Grid Margin="0,11,0,0"><Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions><TextBlock x:Name="BusyProgressHint" Text="{{ui.77}}" Foreground="{DynamicResource BusyProgressHintBrush}" FontSize="11"/><TextBlock x:Name="BusyPercent" Grid.Column="1" Text="0%" Foreground="{DynamicResource BusyPercentBrush}" FontSize="11" FontWeight="SemiBold" FlowDirection="LeftToRight"/></Grid>
          </StackPanel>
        </Border>
      </Grid>
    </Grid>
</Window>
'@
$XamlTemplate = $XamlText
function Get-MainXaml {
    $XamlText = $XamlTemplate
    $XamlText = $XamlText.Replace('{{lang}}', $(if ($script:Settings.UiLanguage -eq 'fa-IR') { 'fa-IR' } else { 'en-US' }))
    $XamlText = $XamlText.Replace('{{flow}}', $(if ($script:Settings.UiLanguage -eq 'fa-IR') { 'RightToLeft' } else { 'LeftToRight' }))
    $XamlText = [regex]::Replace($XamlText, '\{\{(ui\.\d+)\}\}', { param($m) [Security.SecurityElement]::Escape((Get-LocalizedText $m.Groups[1].Value)) })
    return [xml]$XamlText
}
if ($languageState.ShowSelector) {
    $preferred = Get-PreferredLocale
    if (@('fa-IR','en-US') -notcontains $preferred) { $preferred = 'en-US' }
    $script:Settings.UiLanguage = $preferred
    Initialize-Localization $PSScriptRoot $preferred
    $preview = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader (Get-MainXaml)))
    $selected = Show-LanguageSelector $PSScriptRoot $preview $preferred
    if (-not $selected) { exit 0 }
    $script:Settings.UiLanguage = $selected
    Initialize-Localization $PSScriptRoot $selected
    Save-Settings
}
$Xaml = Get-MainXaml

$reader = New-Object System.Xml.XmlNodeReader $Xaml
$Window = [Windows.Markup.XamlReader]::Load($reader)
$script:StartupMetrics.XamlReadyMs = $script:StartupStopwatch.ElapsedMilliseconds

try {
    $Window.FontFamily = [System.Windows.Media.FontFamily]::new($script:UiFontFamilyReference)
} catch {
    $Window.FontFamily = [System.Windows.Media.FontFamily]::new('Segoe UI')
    $script:DastkhatFontReady = $false
    $script:DastkhatFontWarning = 'WPF font application failed: ' + $_.Exception.Message
}
$Window.Resources['AppFontFamily'] = $Window.FontFamily

# Normalize static XAML text: Persian/mixed paragraphs are RTL; English-only labels are LTR.
Apply-UiBidiToLogicalTree $Window

# Bind named controls to script scope.
$names = @('RootHost','TitleLogoImage','HeroLogoImage','AppSurface','BusyOverlay','BusyTitle','BusySubtitle','BusyStepCounter','BusyStepTitle','BusyStepDescription','BusyProgressBar','BusyProgressHint','BusyPercent','BusySpinnerRotate','TitleBarSurface','TitleBarGrid','BtnAutoConfigure','TitleDragRegion','ThemeButton','ThemeSunIcon','ThemeMoonIcon','LanguageButton','LanguageIcon','MinButton','MaxButton','MaximizeIcon','RestoreIcon','CloseButton','NavOverview','NavSetup','NavActivity','NavAbout','PageTitle','ModeBadge','StatusText','BtnPcMode','BtnPs5Mode','BtnRefresh','AsusCardName','AsusCardConnection','AsusCardState','SecondaryCardName','SecondaryCardConnection','SecondaryCardState','OverviewPage','SetupPage','ActivityPage','AboutPage','AboutVersionText','BtnAboutWebsite','BtnAboutGithub','AsusCombo','SecondaryCombo','BtnScan','BtnSaveDevices','ChkStrictSecondScreenOnly','DdcState','BtnReadDdc','BtnInstallCmm','DpCombo','HdmiCombo','DpCustomCodeText','HdmiCustomCodeText','InputByteModeCombo','BtnTestDp','BtnTestHdmi','BtnSaveInputs','DdcText','BtnSaveLayout','BtnInstallTool','ToolState','BtnAutoStart','AutoStartState','BtnAutomationSettings','VersionTextHeader','VersionTextFooter','LogList','BtnClearLog','FontStatus','WorkspaceHeroImage','PcModeImage','Ps5ModeImage')
foreach ($name in $names) { Set-Variable -Name $name -Value $Window.FindName($name) -Scope Script }
$script:VersionTextHeader.Text = $AppDisplayVersion + ' ' + $AppReleaseChannel.ToUpperInvariant()
Set-UiTextBlockText $script:VersionTextFooter ('نسخه ' + $AppDisplayVersion)
Set-UiTextBlockText $script:AboutVersionText ('Version ' + $AppDisplayVersion + ' (' + $AppReleaseChannel + ')')

$script:BtnPcMode.IsEnabled = $false
$script:BtnPs5Mode.IsEnabled = $false
$script:InputByteModeInitialized = $false
$script:InputByteModeCombo.ItemsSource = @(
    [pscustomobject]@{ Label = (ConvertTo-BidiSafeText (ConvertTo-LocalizedRuntimeText 'حالت کامل (UseOnlyOneByte=0)')); Value = $false },
    [pscustomobject]@{ Label = (ConvertTo-BidiSafeText (ConvertTo-LocalizedRuntimeText 'حالت تک‌بایتی (UseOnlyOneByte=1)')); Value = $true }
)
$script:InputByteModeCombo.SelectedValue = [bool]$script:Settings.ControlMyMonitorUseOnlyOneByte
$script:InputByteModeInitialized = $true

$script:LogList = $script:LogList
$script:StatusText = $script:StatusText
$script:SwitchInProgress = $false
$script:WorkflowCurrentStep = 0
$script:WorkflowTotal = 1
$script:WorkflowActive = $false
$script:RegisteredHotKeys = New-Object 'System.Collections.Generic.List[int]'
$script:HotKeyHandle = [IntPtr]::Zero
$script:HotKeyHook = $null
$script:HotKeySource = $null
$script:HotkeysInitialized = $false

if ($script:DastkhatFontReady) {
    Set-UiTextBlockText $script:FontStatus 'Dastkhat v1.220 · فونت محلی'
    $script:FontStatus.Foreground = $Window.Resources['SuccessBrush']
} elseif ($script:DastkhatFontPending) {
    Set-UiTextBlockText $script:FontStatus 'Dastkhat v1.220 · دریافت پس از نمایش برنامه'
    $script:FontStatus.Foreground = $Window.Resources['AccentBrush']
} else {
    Set-UiTextBlockText $script:FontStatus 'فونت جایگزین سیستم فعال است · دریافت Dastkhat در دسترس نیست'
    $script:FontStatus.Foreground = $Window.Resources['WarningBrush']
}

# Load the latest log entries into the Activity page.
if (Test-Path -LiteralPath $LogPath -PathType Leaf) {
    try {
        foreach ($line in (Get-Content -LiteralPath $LogPath -Encoding UTF8 -Tail 120)) { $script:LogList.Items.Add((ConvertTo-BidiSafeText $line)) }
    } catch { }
}
if ($script:ConfigLoadWarning) { Write-AppLog $script:ConfigLoadWarning }

# Keep the app single-instance per interactive user session.
$script:AppMutex = [System.Threading.Mutex]::new($false, 'Local\PCDisplaySwitch.SingleInstance')
$mutexOwned = $false
try { $mutexOwned = $script:AppMutex.WaitOne(0, $false) } catch [System.Threading.AbandonedMutexException] { $mutexOwned = $true }
if (-not $mutexOwned) {
    Show-Message (Get-LocalizedText 'msg.00') 'PCDisplaySwitch · برنامه در حال اجراست' 'OK' 'Information' | Out-Null
    exit 0
}

# System tray: minimize to tray, with clear actions and no background auto-switching.
$script:TrayIcon = New-Object System.Windows.Forms.NotifyIcon
$iconPath = Join-Path $AssetRoot 'pcdisplayswitch.ico'
try {
    if (Test-Path -LiteralPath $iconPath -PathType Leaf) {
        $script:TrayIcon.Icon = [System.Drawing.Icon]::new($iconPath)
        $Window.Icon = [System.Windows.Media.Imaging.BitmapFrame]::Create([System.Uri]::new([System.IO.Path]::GetFullPath($iconPath)))
    } else { $script:TrayIcon.Icon = [System.Drawing.SystemIcons]::Application }
} catch { $script:TrayIcon.Icon = [System.Drawing.SystemIcons]::Application; Write-AppLog ('Custom icon could not be loaded: ' + $_.Exception.Message) }
$script:TrayIcon.Text = 'PCDisplaySwitch'
$trayMenu = New-Object System.Windows.Forms.ContextMenuStrip
$script:TrayMenu = $trayMenu
$trayMenu.RightToLeft = [System.Windows.Forms.RightToLeft]::Yes
$script:TrayFontCollection = $null
$script:TrayFont = $null
try {
    $trayFontPath = Join-Path $DastkhatFontRoot 'Dastkhat-Regular.ttf'
    # The WinForms tray must use Dastkhat only when WPF accepted that same font.
    # Otherwise every surface consistently uses the selected system fallback.
    if ($script:DastkhatFontReady -and (Test-DastkhatFontFile $DastkhatFontAssets[0] $trayFontPath)) {
        $script:TrayFontCollection = New-Object System.Drawing.Text.PrivateFontCollection
        $script:TrayFontCollection.AddFontFile($trayFontPath)
        if ($script:TrayFontCollection.Families.Count -gt 0) {
            $script:TrayFont = [System.Drawing.Font]::new($script:TrayFontCollection.Families[0], 9.0, [System.Drawing.FontStyle]::Regular)
        }
        if (-not $script:TrayFont) { throw 'WinForms could not load the validated Dastkhat font.' }
    } else {
        $script:TrayFont = [System.Drawing.Font]::new('Segoe UI', 9.0, [System.Drawing.FontStyle]::Regular)
    }
    $trayMenu.Font = $script:TrayFont
} catch {
    # If WinForms cannot load Dastkhat, switch the complete app to the same fallback.
    $script:DastkhatFontReady = $false
    $script:UiFontFamilyReference = 'Segoe UI'
    $Window.FontFamily = [System.Windows.Media.FontFamily]::new('Segoe UI')
    $Window.Resources['AppFontFamily'] = $Window.FontFamily
    Apply-UiBidiToLogicalTree $Window
    if ($script:FontStatus) {
        Set-UiTextBlockText $script:FontStatus 'فونت Dastkhat در دسترس نیست · فونت جایگزین سیستم فعال است'
        $script:FontStatus.Foreground = $Window.Resources['WarningBrush']
    }
    $script:TrayFont = [System.Drawing.Font]::new('Segoe UI', 9.0, [System.Drawing.FontStyle]::Regular)
    $trayMenu.Font = $script:TrayFont
    Write-AppLog ('Tray font initialization failed; the entire application switched to the same fallback font. ' + $_.Exception.Message)
}
$trayOpen = New-Object System.Windows.Forms.ToolStripMenuItem; $trayOpen.Text = ConvertTo-BidiSafeText (Get-LocalizedText 'tray.open')
$trayPc = New-Object System.Windows.Forms.ToolStripMenuItem; $trayPc.Text = ConvertTo-BidiSafeText (Get-LocalizedText 'tray.pc')
$trayPs5 = New-Object System.Windows.Forms.ToolStripMenuItem; $trayPs5.Text = ConvertTo-BidiSafeText (Get-LocalizedText 'tray.console')
$trayExit = New-Object System.Windows.Forms.ToolStripMenuItem; $trayExit.Text = ConvertTo-BidiSafeText (Get-LocalizedText 'tray.exit')
[void]$trayMenu.Items.Add($trayOpen)
[void]$trayMenu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
[void]$trayMenu.Items.Add($trayPc)
[void]$trayMenu.Items.Add($trayPs5)
[void]$trayMenu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
[void]$trayMenu.Items.Add($trayExit)
$trayMenu.RightToLeft = if ($script:Settings.UiLanguage -eq 'fa-IR') { 'Yes' } else { 'No' }
$trayMenu.Cursor = [System.Windows.Forms.Cursors]::Hand
$script:TrayIcon.ContextMenuStrip = $trayMenu
$script:TrayIcon.add_DoubleClick({ Show-AppWindow })
$trayOpen.add_Click({ Show-AppWindow })
$trayPc.add_Click({
    try { Invoke-ScreenSwitch 'PC' }
    catch { Write-AppLog ('PC mode from tray failed: ' + $_.Exception.Message); Show-Message $_.Exception.Message 'PCDisplaySwitch' 'OK' 'Error' | Out-Null }
})
$trayPs5.add_Click({
    try { Invoke-ScreenSwitch 'PS5' }
    catch { Write-AppLog ('Console mode from tray failed: ' + $_.Exception.Message); Show-Message $_.Exception.Message 'PCDisplaySwitch' 'OK' 'Error' | Out-Null }
})
$trayExit.add_Click({ $Window.Close() })
$script:TrayIcon.Visible = $true

# WindowChrome CaptionHeight covers the complete 48px title bar. This routed handler
# is a fallback for WPF hit-test gaps and deliberately excludes the window-control buttons.
$script:TitleBarSurface.Add_PreviewMouseLeftButtonDown({
    if ($_.ChangedButton -ne [System.Windows.Input.MouseButton]::Left) { return }
    $node = $_.OriginalSource
    $insideButton = $false
    while ($null -ne $node -and $node -ne $script:TitleBarSurface) {
        if ($node -is [System.Windows.Controls.Primitives.ButtonBase]) { $insideButton = $true; break }
        try {
            if ($node -is [System.Windows.Media.Visual] -or $node -is [System.Windows.Media.Media3D.Visual3D]) {
                $node = [System.Windows.Media.VisualTreeHelper]::GetParent($node)
            } else {
                $node = [System.Windows.LogicalTreeHelper]::GetParent($node)
            }
        } catch { break }
    }
    if (-not $insideButton) {
        if ($_.ClickCount -eq 2) {
            $Window.WindowState = if ($Window.WindowState -eq [System.Windows.WindowState]::Maximized) { [System.Windows.WindowState]::Normal } else { [System.Windows.WindowState]::Maximized }
        } else {
            try { $Window.DragMove() } catch { }
        }
        $_.Handled = $true
    }
})
foreach ($chromeButton in @($script:LanguageButton, $script:ThemeButton, $script:MinButton, $script:MaxButton, $script:CloseButton)) {
    if ($chromeButton) {
        $chromeButton.Cursor = [System.Windows.Input.Cursors]::Hand
        $chromeButton.HorizontalContentAlignment = [System.Windows.HorizontalAlignment]::Center
        $chromeButton.VerticalContentAlignment = [System.Windows.VerticalAlignment]::Center
    }
}
$script:MinButton.Add_Click({
    $Window.Hide()
    # Windows owns NotifyIcon balloon typography; keep the in-app tray menu as the only branded text surface.
})
$script:CloseButton.Add_Click({ $Window.Close() })
$script:MaxButton.Add_Click({
    $Window.WindowState = if ($Window.WindowState -eq [System.Windows.WindowState]::Maximized) { [System.Windows.WindowState]::Normal } else { [System.Windows.WindowState]::Maximized }
})
$Window.FindName('LanguageButton').Add_Click({
    $selected = Show-LanguageSelector $PSScriptRoot $Window $script:Settings.UiLanguage
    if ($selected -and $selected -ne $script:Settings.UiLanguage) {
        $script:Settings.UiLanguage = $selected
        Save-Settings
        Show-Message (Get-LocalizedText 'language.restart') | Out-Null
    }
})
$script:ThemeButton.Add_Click({ $nextTheme = if ($script:Settings.UiTheme -eq 'Dark') { 'Light' } else { 'Dark' }; Set-UiTheme $nextTheme; Write-AppLog ('UI theme changed to ' + $nextTheme) })
$script:NavOverview.Add_Click({ Set-Page 'overview' })
$script:NavSetup.Add_Click({ Set-Page 'setup' })
$script:NavActivity.Add_Click({ Set-Page 'activity' })
$script:NavAbout.Add_Click({ Set-Page 'about' })
$script:BtnAboutWebsite.Add_Click({ try { Start-Process -FilePath 'https://matinshahabadi.ir/' } catch { Show-Message ('بازکردن وب‌سایت ناموفق بود: ' + $_.Exception.Message) 'PCDisplaySwitch' 'OK' 'Error' | Out-Null } })
$script:BtnAboutGithub.Add_Click({ try { Start-Process -FilePath 'https://github.com/power0matin' } catch { Show-Message ('بازکردن نمایه GitHub ناموفق بود: ' + $_.Exception.Message) 'PCDisplaySwitch' 'OK' 'Error' | Out-Null } })
$script:BtnRefresh.Add_Click({ Invoke-UiTask (Get-LocalizedText 'msg.01') @('خواندن آداپتورهای Windows','تطبیق شناسه فیزیکی','به‌روزرسانی وضعیت رابط') { Refresh-MonitorUi } })
$script:BtnScan.Add_Click({ Invoke-UiTask (Get-LocalizedText 'msg.02') @('اسکن خروجی‌های متصل','شناسایی دو نمایشگر','ثبت نتیجه اسکن') { Refresh-MonitorUi } })
$script:BtnAutoConfigure.Add_Click({ try { Invoke-AutoConfigure } catch { Write-AppLog ('Automatic configuration failed: ' + $_.Exception.Message); Show-Message $_.Exception.Message 'PCDisplaySwitch · پیکربندی ناموفق بود' 'OK' 'Error' | Out-Null } })
$script:BtnSaveDevices.Add_Click({ Invoke-UiTask (Get-LocalizedText 'msg.03') @('اعتبارسنجی شناسه‌ها','ذخیره تنظیمات','به‌روزرسانی وضعیت') { Set-WorkflowStep 1 'اعتبارسنجی شناسه‌ها' 'شناسه فیزیکی هر دو نمایشگر بررسی می‌شود.'; Save-DeviceSelections; Set-WorkflowStep 2 'ذخیره تنظیمات' 'انتخاب نمایشگرها در تنظیمات محلی ذخیره می‌شود.'; Save-Settings; Set-WorkflowStep 3 'به‌روزرسانی وضعیت' 'کارت‌های نمایشگر و وضعیت Setup بازخوانی می‌شوند.'; Refresh-MonitorUi; Write-AppLog 'Display selections saved.' } })
$script:BtnReadDdc.Add_Click({ Invoke-UiTask (Get-LocalizedText 'msg.04') @('شناسایی نمایشگر ورودی','خواندن قابلیت VCP 0x60','نمایش مقادیر تشخیصی') { Read-SelectedDdc } })
$script:BtnInstallCmm.Add_Click({ Invoke-UiTask (Get-LocalizedText 'msg.05') @('بررسی فایل اجرایی','دریافت از منبع رسمی در صورت نیاز','اعتبارسنجی و ثبت وابستگی') { Set-WorkflowStep 1 'بررسی فایل اجرایی' 'نسخه محلی ControlMyMonitor بررسی می‌شود.'; $null = Install-ControlMyMonitor; Set-WorkflowStep 2 'دریافت و اعتبارسنجی' 'در صورت نیاز فایل رسمی دریافت و اعتبارسنجی می‌شود.'; Set-WorkflowStep 3 'ثبت وابستگی' 'وضعیت موتور DDC/CI و مسیر فایل به‌روزرسانی می‌شود.'; Update-ToolState; Write-AppLog 'DDC/CI helper installation completed.' } })
$script:InputByteModeCombo.Add_SelectionChanged({
    if (-not $script:InputByteModeInitialized) { return }
    $selected = $script:InputByteModeCombo.SelectedItem
    if (-not $selected) { return }
    $newMode = [bool]$selected.Value
    if ($newMode -eq [bool]$script:Settings.ControlMyMonitorUseOnlyOneByte) { return }
    if ([string]$script:Settings.LastMode -eq 'PS5') {
        $script:InputByteModeInitialized = $false
        $script:InputByteModeCombo.SelectedValue = [bool]$script:Settings.ControlMyMonitorUseOnlyOneByte
        $script:InputByteModeInitialized = $true
        Show-Message (Get-LocalizedText 'msg.06') 'PCDisplaySwitch' 'OK' 'Warning' | Out-Null
        return
    }
    Invoke-UiTask (Get-LocalizedText 'msg.07') @('اعتبارسنجی روش جدید','ذخیره تنظیم ControlMyMonitor','باطل‌کردن تأییدهای قدیمی') {
        $script:Settings.ControlMyMonitorUseOnlyOneByte = $newMode
        try {
            Set-WorkflowStep 1 'اعتبارسنجی روش جدید' 'تنظیم UseOnlyOneByte برای VCP 0x60.'
            $cmmPath = Get-ControlMyMonitorPath
            if ($cmmPath) { $null = Ensure-ControlMyMonitorInputByteMode $cmmPath }
            Set-WorkflowStep 2 'ذخیره تنظیم ControlMyMonitor' 'ذخیره حالت بایتی جدید در فایل تنظیم ابزار.'
            Clear-InputVisualConfirmations 'ControlMyMonitor Input Select byte mode changed.'
            Save-Settings
            Set-WorkflowStep 3 'باطل‌کردن تأییدهای قدیمی' 'چون روش خواندن تغییر کرده، هر دو ورودی باید دوباره بررسی شوند.'
            Write-AppLog ('ControlMyMonitor Input Select byte mode changed to UseOnlyOneByte=' + [int]$newMode + '; per-input visual confirmations were invalidated.')
            Show-Message (Get-LocalizedText 'msg.08') 'PCDisplaySwitch · روش DDC/CI' 'OK' 'Information' | Out-Null
        } catch {
            $script:Settings.ControlMyMonitorUseOnlyOneByte = -not $newMode
            $script:InputByteModeInitialized = $false
            $script:InputByteModeCombo.SelectedValue = [bool]$script:Settings.ControlMyMonitorUseOnlyOneByte
            $script:InputByteModeInitialized = $true
            Save-Settings
            throw
        }
    }
})
$script:BtnTestDp.Add_Click({ Invoke-UiTask (Get-LocalizedText 'msg.09') @('بررسی نمایشگر ورودی و کد انتخابی','ارسال فرمان DP','بررسی پاسخ DDC/CI','تأیید فیزیکی تصویر PC') { Invoke-InputTest 'DP' } })
$script:BtnTestHdmi.Add_Click({ Invoke-UiTask (Get-LocalizedText 'msg.10') @('بررسی نمایشگر ورودی و کد انتخابی','ارسال فرمان HDMI','بررسی پاسخ DDC/CI','تأیید فیزیکی تصویر Console') { Invoke-InputTest 'HDMI' } })
$script:BtnSaveInputs.Add_Click({
    Invoke-UiTask (Get-LocalizedText 'msg.11') @('اعتبارسنجی کدهای DP و HDMI','بررسی کالیبراسیون‌های تصویری','ذخیره تنظیمات ورودی') {
        Set-WorkflowStep 1 'اعتبارسنجی کدهای DP و HDMI' 'هر دو کد باید معتبر، متفاوت و در بازه یک‌بایتی باشند.'
        Save-DeviceSelections
        $dpSelection = Get-InputSourceSelection 'DP'
        $hdmiSelection = Get-InputSourceSelection 'HDMI'
        $newDpCode = [string]$dpSelection.Code
        $newHdmiCode = [string]$hdmiSelection.Code
        if ($newDpCode -eq $newHdmiCode) { throw 'مقدار HDMI و DisplayPort باید متفاوت باشد.' }
        $mappingChanged = ($newDpCode -ne [string]$script:Settings.DisplayPortInputValue) -or ($newHdmiCode -ne [string]$script:Settings.HdmiInputValue)
        $script:Settings.DisplayPortInputValue = $newDpCode
        $script:Settings.HdmiInputValue = $newHdmiCode
        if ($mappingChanged) { Clear-InputVisualConfirmations 'configured HDMI/DisplayPort VCP codes changed.' }
        $script:Settings.InputValuesConfirmed = $true
        Set-WorkflowStep 2 'بررسی کالیبراسیون‌های تصویری' 'تأییدهای قبلی فقط برای همان نمایشگر و همان کد ورودی معتبر هستند.'
        $dpConfirmed = Test-InputVisualConfirmation 'DP' $script:Settings.AsusDeviceId
        $hdmiConfirmed = Test-InputVisualConfirmation 'HDMI' $script:Settings.AsusDeviceId
        $script:Settings.InputMappingReviewed = [bool]($dpConfirmed -and $hdmiConfirmed)
        if (-not $script:Settings.InputMappingReviewed) { $script:Settings.LastMode = 'UNKNOWN' }
        Set-WorkflowStep 3 'ذخیره تنظیمات ورودی' 'ثبت کدها و وضعیت تأیید تصویری.'
        Save-Settings
        Write-AppLog ('Input values saved: DP ' + $script:Settings.DisplayPortInputValue + ', HDMI ' + $script:Settings.HdmiInputValue + '; both physical inputs reviewed=' + $script:Settings.InputMappingReviewed)
        if ($script:Settings.InputMappingReviewed) {
            Show-Message (Get-LocalizedText 'msg.12') 'PCDisplaySwitch · ورودی‌ها آماده‌اند' 'OK' 'Information' | Out-Null
        } else {
            Show-Message (Get-LocalizedText 'msg.13') 'PCDisplaySwitch · تأیید ورودی لازم است' 'OK' 'Warning' | Out-Null
        }
    }
})
$script:BtnSaveLayout.Add_Click({ Invoke-UiTask (Get-LocalizedText 'msg.14') @('اعتبارسنجی دستگاه‌ها','تأیید ورودی DP','ذخیره فایل چیدمان','ثبت وضعیت نهایی') { Set-WorkflowStep 1 'اعتبارسنجی دستگاه‌ها' 'هر دو مانیتور و شناسه فیزیکی آن‌ها بررسی می‌شوند.'; Save-DeviceSelections; Set-WorkflowStep 2 'تأیید ورودی DP' 'تصویر واقعی دسکتاپ PC باید روی نمایشگر ورودی تأیید شود.'; Save-PCLayout -Force; Set-WorkflowStep 4 'ثبت وضعیت نهایی' 'چیدمان مانیتورها و موقعیت پنجره‌ها ذخیره می‌شوند.'; $null = Save-PCWindowLayout; Update-ToolState } })
$script:BtnInstallTool.Add_Click({ Invoke-UiTask (Get-LocalizedText 'msg.15') @('بررسی نسخه ابزار','دریافت از NirSoft در صورت نیاز','اعتبارسنجی SHA-256 و نصب') { Set-WorkflowStep 1 'بررسی نسخه ابزار' 'نسخه فعلی MultiMonitorTool بررسی می‌شود.'; $null = Install-MultiMonitorTool; Set-WorkflowStep 2 'اعتبارسنجی SHA-256' 'فایل دریافت‌شده با هش پین‌شده مقایسه می‌شود.'; Set-WorkflowStep 3 'ثبت و آماده‌سازی' 'مسیر ابزار و وضعیت وابستگی به‌روزرسانی می‌شود.'; Update-ToolState; Write-AppLog 'Windows display-layout helper installation completed.' } })
$script:BtnAutoStart.Add_Click({ Invoke-UiTask (Get-LocalizedText 'msg.16') @('بررسی وضعیت فعلی','اعمال تنظیم کاربر','اعتبارسنجی Shortcut') { Set-WorkflowStep 1 'بررسی وضعیت فعلی' 'Shortcut اجرای خودکار کاربر جاری بررسی می‌شود.'; $enabled = -not (Test-AutoStartEnabled); Set-WorkflowStep 2 'اعمال تنظیم کاربر' 'اجرای خودکار همراه Windows تغییر می‌کند.'; Set-AutoStartWithWindows $enabled; Set-WorkflowStep 3 'اعتبارسنجی Shortcut' 'مسیر لانچر و حالت شروع در System Tray بررسی می‌شود.'; Write-AppLog ('Automatic startup ' + $(if ($enabled) { 'enabled' } else { 'disabled' }) + ' by user.') } })
$script:BtnAutomationSettings.Add_Click({ Show-PCDisplaySwitchAutomationSettings })
$script:ChkStrictSecondScreenOnly.IsChecked = [bool]$script:Settings.StrictSecondScreenOnly
$script:ChkStrictSecondScreenOnly.Add_Click({
    if ($script:WorkflowActive -or $script:SwitchInProgress) {
        $script:ChkStrictSecondScreenOnly.IsChecked = [bool]$script:Settings.StrictSecondScreenOnly
        return
    }
    Invoke-UiTask (Get-LocalizedText 'msg.17') @('اعتبارسنجی وضعیت فعلی','ذخیره روش انتخاب‌شده') {
        if ([string]$script:Settings.LastMode -eq 'PS5') {
            $script:ChkStrictSecondScreenOnly.IsChecked = [bool]$script:Settings.StrictSecondScreenOnly
            throw 'برای تغییر رفتار Console MODE ابتدا به PC MODE برگرد.'
        }
        Set-WorkflowStep 1 'اعتبارسنجی وضعیت فعلی' 'روش نمایشگر فقط در حالت PC قابل تغییر است.'
        $script:Settings.StrictSecondScreenOnly = [bool]$script:ChkStrictSecondScreenOnly.IsChecked
        $script:Settings.StrictSecondScreenOnlyExplicit = $true
        Set-WorkflowStep 2 'ذخیره روش انتخاب‌شده' 'تنظیم جدید برای تعویض بعدی پروفایل ذخیره می‌شود.'
        Save-Settings
        Write-AppLog ('Strict Second Screen Only setting changed to ' + $script:Settings.StrictSecondScreenOnly)
        if ($script:Settings.StrictSecondScreenOnly) {
            Show-Message (Get-LocalizedText 'msg.18') 'PCDisplaySwitch · حالت نمایشگر' 'OK' 'Warning' | Out-Null
        } else {
            Show-Message (Get-LocalizedText 'msg.19') 'PCDisplaySwitch · حالت نمایشگر' 'OK' 'Information' | Out-Null
        }
    }
})
$script:BtnPcMode.Add_Click({
    try { Invoke-ScreenSwitch 'PC' }
    catch { Write-AppLog ('PC mode failed: ' + $_.Exception.Message); Show-Message $_.Exception.Message 'PCDisplaySwitch' 'OK' 'Error' | Out-Null }
})
$script:BtnPs5Mode.Add_Click({
    try { Invoke-ScreenSwitch 'PS5' }
    catch { Write-AppLog ('Console mode failed: ' + $_.Exception.Message); Show-Message $_.Exception.Message 'PCDisplaySwitch' 'OK' 'Error' | Out-Null }
})
$script:BtnClearLog.Add_Click({
    Invoke-UiTask (Get-LocalizedText 'msg.20') @('پاک‌کردن فهرست رویدادها','ذخیره وضعیت گزارش') {
        Set-WorkflowStep 1 'پاک‌کردن فهرست رویدادها' 'رویدادهای فعلی از پنل Activity حذف می‌شوند.'
        $script:LogList.Items.Clear()
        if (Test-Path -LiteralPath $LogPath) { Set-Content -LiteralPath $LogPath -Value '' -Encoding UTF8 }
        Set-WorkflowStep 2 'ذخیره وضعیت گزارش' 'فایل گزارش محلی پاک شد.'
        Write-AppLog 'Activity log cleared by user.'
    }
})

# Apply the persisted theme before loading local artwork.
if ($script:Settings.UiTheme -notin @('Dark','Light')) { $script:Settings.UiTheme = 'Dark' }
Set-UiTheme ([string]$script:Settings.UiTheme) -NoSave

# Local artwork; the program remains fully functional when an image asset is unavailable.
$null = Set-LocalImage 'WorkspaceHeroImage' 'workspace-hero.jpg'
$null = Set-LocalImage 'PcModeImage' 'pc-mode.png'
$null = Set-LocalImage 'Ps5ModeImage' 'console-mode.png'
$null = Set-LocalImage 'TitleLogoImage' 'logo.png'
$null = Set-LocalImage 'HeroLogoImage' 'logo-symbol.png'

# Window lifecycle and tray cleanup.
function Update-WindowChromeState {
    $maximized = ($Window.WindowState -eq [System.Windows.WindowState]::Maximized)
    if ($script:MaximizeIcon) { $script:MaximizeIcon.Visibility = if ($maximized) { [Windows.Visibility]::Collapsed } else { [Windows.Visibility]::Visible } }
    if ($script:RestoreIcon) { $script:RestoreIcon.Visibility = if ($maximized) { [Windows.Visibility]::Visible } else { [Windows.Visibility]::Collapsed } }
    if ($script:MaxButton) { $script:MaxButton.ToolTip = Get-LocalizedText $(if ($maximized) { 'ui.80' } else { 'ui.79' }) }
}
Update-WindowChromeState
$Window.Add_StateChanged({
    Update-WindowChromeState
    if ($Window.WindowState -eq [System.Windows.WindowState]::Minimized) { $Window.Hide() }
})
$Window.Add_Closed({
    # The main window is modeless; stop the dispatcher only after an explicit close.
    try { $Window.Dispatcher.BeginInvokeShutdown([System.Windows.Threading.DispatcherPriority]::Normal) } catch { }
})
$Window.Add_Closing({
    try { Stop-PS5WindowPlacementWatcher } catch { }
    try { Stop-DisplayChangeWatcher } catch { }
    try { Stop-PCDisplaySwitchAutomation } catch { Write-AppLog ('Automation cleanup warning: ' + $_.Exception.Message) }
    try {
        foreach ($hotKeyId in $script:RegisteredHotKeys) { [void][PCDisplaySwitchNative.Native]::UnregisterApplicationHotKey($script:HotKeyHandle, $hotKeyId) }
        if ($script:HotKeySource -and $script:HotKeyHook) { $script:HotKeySource.RemoveHook($script:HotKeyHook) }
    } catch { }
    try { if ($script:FontDownloadTimeoutTimer) { $script:FontDownloadTimeoutTimer.Stop() } } catch { }
    try { if ($script:FontDownloadClient -and $script:FontDownloadClient.IsBusy) { $script:FontDownloadClient.CancelAsync() } } catch { }
    try { if ($script:FontDownloadClient) { $script:FontDownloadClient.Dispose() } } catch { }
    $script:FontDownloadContext = $null
    try { if ($script:TrayFont) { $script:TrayFont.Dispose() } } catch { }
    try { if ($script:TrayFontCollection) { $script:TrayFontCollection.Dispose() } } catch { }
    try { if ($script:TrayIcon) { $script:TrayIcon.Visible = $false; $script:TrayIcon.Dispose() } } catch { }
    try { if ($script:AppMutex) { $script:AppMutex.ReleaseMutex(); $script:AppMutex.Dispose() } } catch { }
})

# First run opens setup automatically; existing users land on the dashboard.
$needsSetup = [string]::IsNullOrWhiteSpace([string]$script:Settings.AsusDeviceId) -or -not $script:Settings.InputValuesConfirmed -or -not $script:Settings.InputMappingReviewed -or -not $script:Settings.PclayoutSaved
if ($needsSetup) {
    Set-Page 'setup'
} else {
    Set-Page 'overview'
}
if ($StartMinimized -and -not $needsSetup) { $Window.ShowInTaskbar = $false }

# Startup callback state is stored in the main script scope. Do not wrap the deferred
# action in GetNewClosure(): the generated dynamic module may not resolve app functions.
$script:StartupNeedsSetup = [bool]$needsSetup
$script:StartupStartMinimized = [bool]$StartMinimized

function Invoke-DeferredStartup {
    try {
        Update-ToolState
        Update-AutoStartUi
        try { Refresh-MonitorUi } catch { Write-AppLog ('Initial display scan failed: ' + $_.Exception.Message) }
        if (-not (Get-MultiMonitorToolPath)) { Write-AppLog 'MultiMonitorTool is not installed yet; it will be downloaded automatically before profile switching or layout save.' }
        if (-not (Get-ControlMyMonitorPath)) { Write-AppLog 'ControlMyMonitor is not installed yet; it will be downloaded automatically before the first input-source command.' }
        Write-AppLog ('PCDisplaySwitch ' + $AppVersion + ' started. Review display mapping and DDC/CI before the first profile switch.')
        if (-not [bool]$script:Settings.InputMappingReviewed) {
            Set-UiDiagnosticText $script:DdcText 'نقشه DP/HDMI این نمایشگر ورودی هنوز از نظر فیزیکی کامل تأیید نشده است. ابتدا کدهای کاندید را ذخیره کن، سپس تست DP و HDMI را جداگانه انجام بده و فقط وقتی تصویر واقعی هر منبع دیده شد Yes بزن. اگر نمایشگر ورودی تصویر ندارد، از Recover-PC-Display.ps1 و OSD فیزیکی استفاده کن. تا تأیید هر دو ورودی، تعویض خودکار مسدود است.'
            Write-AppLog 'نمایشگر ورودی physical input map is not fully reviewed; PC/Console profile switching remains blocked until both DP and HDMI signals are confirmed.'
        }
        if ($script:DastkhatFontReady) { Write-AppLog 'Dastkhat v1.220 loaded from the app-local font cache.' }
        elseif ($script:DastkhatFontPending) { Write-AppLog 'Dastkhat font will finish downloading in the background.' }
        else { Write-AppLog ('Using the consistent system font fallback. ' + $script:DastkhatFontWarning) }
        try { Enable-FirstMonitorPrimary 'Startup' } catch { Write-AppLog ('Could not set the first monitor as primary at startup: ' + $_.Exception.Message) }
        try { Start-DisplayChangeWatcher; Request-PrimaryReconcile } catch { Write-AppLog ('Display-change monitoring could not start: ' + $_.Exception.Message) }
        try { Move-WindowToSecondary } catch { Write-AppLog ('Could not position the window on the secondary display: ' + $_.Exception.Message) }
        if ([string]$script:Settings.LastMode -eq 'PS5') {
            try { Start-PS5WindowPlacementWatcher } catch { Write-AppLog ('Could not start Console window placement watcher: ' + $_.Exception.Message) }
        }
        $script:StartupReady = $true
        $script:StartupMetrics.InitialReadyMs = $script:StartupStopwatch.ElapsedMilliseconds
        Write-AppLog ('Startup timing ms: native=' + $script:StartupMetrics.NativeReadyMs + '; xaml=' + $script:StartupMetrics.XamlReadyMs + '; first-render=' + $script:StartupMetrics.FirstRenderMs + '; initial-ready=' + $script:StartupMetrics.InitialReadyMs)
        if ($script:BtnPcMode) { $script:BtnPcMode.IsEnabled = $true }
        if ($script:BtnPs5Mode) { $script:BtnPs5Mode.IsEnabled = $true }
        if ($script:StartupStartMinimized -and -not $script:StartupNeedsSetup) {
            $Window.Hide()
            $Window.ShowInTaskbar = $true
            Write-AppLog 'Application started minimized to the system tray.'
        }
    } catch {
        Write-AppLog ('Post-render initialization failed: ' + $_.Exception.Message)
        if ($script:BtnPcMode) { $script:BtnPcMode.IsEnabled = $true }
        if ($script:BtnPs5Mode) { $script:BtnPs5Mode.IsEnabled = $true }
        Set-UiTextBlockText $script:StatusText 'اسکن اولیه کامل نشد؛ از تب تنظیم نمایشگرها گزینه بازخوانی را اجرا کن.'
    } finally {
        $script:StartupNeedsSetup = $null
        $script:StartupStartMinimized = $null
    }
}

# Create the delegate in the main script scope so it can resolve all app functions.
$script:DeferredStartupAction = [Action]{ Invoke-DeferredStartup }

# Do not block first paint with monitor enumeration, COM inspection or font/network work.
# The window is rendered first; hardware discovery then runs at Background priority.
$Window.Add_ContentRendered({
    try { Apply-UiBidiToLogicalTree $Window } catch { Write-AppLog ('Post-render UI normalization warning: ' + $_.Exception.Message) }
    if ($script:InitialDiscoveryQueued) { return }
    $script:InitialDiscoveryQueued = $true
    $script:StartupMetrics.FirstRenderMs = $script:StartupStopwatch.ElapsedMilliseconds
    # The first visual tree is now materialized; apply RTL/LTR and alignment to generated template controls too.
    try { Apply-UiBidiToLogicalTree $Window }
    catch { Write-AppLog ('Post-render bidi normalization warning: ' + $_.Exception.Message) }
    try { Initialize-GlobalHotkeys }
    catch { Write-AppLog ('Global hotkey initialization failed: ' + $_.Exception.Message) }
    try { Initialize-PCDisplaySwitchAutomation }
    catch { Write-AppLog ('Automation initialization warning: ' + $_.Exception.Message) }

    # Font acquisition starts immediately after the first visible frame and never blocks the UI.
    try { Start-DastkhatFontDownloadAsync }
    catch { Set-AppFontFallback $_.Exception.Message }

    [void]$Window.Dispatcher.BeginInvoke([System.Windows.Threading.DispatcherPriority]::Background, $script:DeferredStartupAction)
})

# Keep the WPF dispatcher alive while the main window is hidden in the system tray.
# ShowDialog() can end its modal loop when the window is hidden, terminating the tray process.
$Window.Show()
[System.Windows.Threading.Dispatcher]::Run()
