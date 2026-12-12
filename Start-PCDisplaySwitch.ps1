param(
    [switch]$StartMinimized
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$Root = Split-Path -Parent $MyInvocation.MyCommand.Path
$MainScript = Join-Path $Root 'PCDisplaySwitch.ps1'
$AppRoot = Join-Path $env:LOCALAPPDATA 'PCDisplaySwitch'
$StartupLog = Join-Path $AppRoot 'startup-failure.log'
$DastkhatRoot = Join-Path $AppRoot 'Fonts\Dastkhat'
$DastkhatRegular = Join-Path $DastkhatRoot 'Dastkhat-Regular.ttf'

try {
    if (-not (Test-Path -LiteralPath $MainScript -PathType Leaf)) {
        throw 'PCDisplaySwitch.ps1 was not found next to the startup launcher.'
    }

    $tokens = $null
    $parseErrors = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($MainScript, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) {
        $details = @($parseErrors | ForEach-Object {
            'Line {0}, column {1}: {2}' -f $_.Extent.StartLineNumber, $_.Extent.StartColumnNumber, $_.Message
        }) -join [Environment]::NewLine
        throw ('PCDisplaySwitch could not start because the main script contains PowerShell syntax errors.' + [Environment]::NewLine + $details)
    }

    if ($StartMinimized) {
        & $MainScript -StartMinimized
    } else {
        & $MainScript
    }
} catch {
    $message = $_.Exception.Message
    $report = @(
        ('Time: ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')),
        ('Launcher: ' + $PSCommandPath),
        ('Main script: ' + $MainScript),
        ('Error: ' + $message),
        ('Stack: ' + $_.ScriptStackTrace),
        ('-' * 72)
    ) -join [Environment]::NewLine
    try {
        if (-not (Test-Path -LiteralPath $AppRoot -PathType Container)) {
            New-Item -ItemType Directory -Path $AppRoot -Force | Out-Null
        }
        [System.IO.File]::AppendAllText($StartupLog, $report + [Environment]::NewLine, [System.Text.Encoding]::UTF8)
    } catch { }


function Set-StartupBidiText($Control, [string]$Text) {
    if (-not $Control) { return }
    $isRtl = (-not [string]::IsNullOrEmpty($Text) -and $Text -match '[\u0590-\u08FF\uFB1D-\uFDFF\uFE70-\uFEFF]')
    $languageTag = if ($isRtl) { 'fa-IR' } else { 'en-US' }
    $Control.FlowDirection = if ($isRtl) { [System.Windows.FlowDirection]::RightToLeft } else { [System.Windows.FlowDirection]::LeftToRight }
    $Control.Language = [System.Windows.Markup.XmlLanguage]::GetLanguage($languageTag)
    if ($Control -is [System.Windows.Controls.TextBlock]) {
        if ($Control.TextAlignment -eq [System.Windows.TextAlignment]::Right) { $Control.TextAlignment = [System.Windows.TextAlignment]::Left }
        $Control.Text = if ($isRtl) { Convert-StartupBidiSafeText $Text } else { $Text }
    } elseif ($Control -is [System.Windows.Controls.ContentControl]) {
        if ($Control.HorizontalContentAlignment -eq [System.Windows.HorizontalAlignment]::Right) { $Control.HorizontalContentAlignment = [System.Windows.HorizontalAlignment]::Left }
        $Control.Content = if ($isRtl) { Convert-StartupBidiSafeText $Text } else { $Text }
    }
    if ($Control -is [System.Windows.FrameworkElement] -and $script:StartupDialogFont) { $Control.FontFamily = $script:StartupDialogFont }
}

function Convert-StartupBidiSafeText([string]$Text) {
    if ([string]::IsNullOrEmpty($Text)) { return $Text }
    $Text = $Text.Replace([string][char]0x2066, '').Replace([string][char]0x2069, '')
    $lri = [string][char]0x2066
    $pdi = [string][char]0x2069
    $pattern = '(?<![A-Za-z0-9_])(?:https?://[^\s،؛,]+|"(?:[A-Za-z]:\\|\\\\)[^"]+"|(?:[A-Za-z]:\\|\\\\)[^\s،؛,]+|%[A-Za-z_][A-Za-z0-9_]*%|\{[0-9A-Fa-f-]{36}\}|\([A-Za-z0-9][A-Za-z0-9 \t._:/\\#%+@=&-]*\)|\[[A-Za-z0-9][A-Za-z0-9 \t._:/\\#%+@=&-]*\]|[/-]{1,2}[A-Za-z][A-Za-z0-9-]*|[+-]?[A-Za-z0-9][A-Za-z0-9_]*(?:(?:[ \t]+[A-Za-z0-9_]+)|(?:[ \t]*[._:/\\#%+@=&-][ \t]*[A-Za-z0-9_]+))*(?:[ \t]*%)?)(?![A-Za-z0-9_])'
    $evaluator = [System.Text.RegularExpressions.MatchEvaluator]{ param($match) return ($lri + $match.Value + $pdi) }.GetNewClosure()
    return [System.Text.RegularExpressions.Regex]::Replace($Text, $pattern, $evaluator)
}


    try {
        Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase -ErrorAction Stop
        $dialog = New-Object System.Windows.Window
        $dialog.Title = 'PCDisplaySwitch · خطای راه‌اندازی'
        $dialog.Width = 590; $dialog.MinWidth = 480; $dialog.MaxWidth = 680
        $dialog.SizeToContent = [System.Windows.SizeToContent]::Height
        $dialog.WindowStartupLocation = [System.Windows.WindowStartupLocation]::CenterScreen
        $dialog.WindowStyle = [System.Windows.WindowStyle]::None
        $dialog.ResizeMode = [System.Windows.ResizeMode]::NoResize
        $dialog.Background = [System.Windows.Media.Brushes]::Transparent
        $dialog.AllowsTransparency = $true
        $dialog.FlowDirection = [System.Windows.FlowDirection]::RightToLeft
        $startupFontReference = 'Segoe UI'
        try {
            if (-not (Test-Path -LiteralPath $DastkhatRoot -PathType Container)) {
                New-Item -ItemType Directory -Path $DastkhatRoot -Force | Out-Null
            }
            $fontValid = $false
            if (Test-Path -LiteralPath $DastkhatRegular -PathType Leaf) {
                $fontBytes = [System.IO.File]::ReadAllBytes($DastkhatRegular)
                $fontPrefix = [System.Text.Encoding]::ASCII.GetBytes(('blob {0}' -f $fontBytes.Length) + [char]0)
                $fontPayload = New-Object byte[] ($fontPrefix.Length + $fontBytes.Length)
                [Array]::Copy($fontPrefix, 0, $fontPayload, 0, $fontPrefix.Length)
                [Array]::Copy($fontBytes, 0, $fontPayload, $fontPrefix.Length, $fontBytes.Length)
                $fontSha = [System.Security.Cryptography.SHA1]::Create()
                try { $fontBlobSha = ([BitConverter]::ToString($fontSha.ComputeHash($fontPayload))).Replace('-', '').ToLowerInvariant() } finally { $fontSha.Dispose() }
                $fontValid = ($fontBytes.Length -eq 216952 -and $fontBlobSha -eq 'c4644b22392aaec8954f2a2be8879fd1da64521f')
            }
            if (-not $fontValid) {
                [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
                $fontTemp = $DastkhatRegular + '.startup-download'
                try {
                    Invoke-WebRequest -Uri 'https://raw.githubusercontent.com/dastyar-io/dastkhat-font/v1.220/fonts/Main/Dastkhat/TTF/Dastkhat-Regular.ttf' -OutFile $fontTemp -UseBasicParsing -TimeoutSec 15
                    $fontBytes = [System.IO.File]::ReadAllBytes($fontTemp)
                    $fontPrefix = [System.Text.Encoding]::ASCII.GetBytes(('blob {0}' -f $fontBytes.Length) + [char]0)
                    $fontPayload = New-Object byte[] ($fontPrefix.Length + $fontBytes.Length)
                    [Array]::Copy($fontPrefix, 0, $fontPayload, 0, $fontPrefix.Length)
                    [Array]::Copy($fontBytes, 0, $fontPayload, $fontPrefix.Length, $fontBytes.Length)
                    $fontSha = [System.Security.Cryptography.SHA1]::Create()
                    try { $fontBlobSha = ([BitConverter]::ToString($fontSha.ComputeHash($fontPayload))).Replace('-', '').ToLowerInvariant() } finally { $fontSha.Dispose() }
                    if ($fontBytes.Length -ne 216952 -or $fontBlobSha -ne 'c4644b22392aaec8954f2a2be8879fd1da64521f') {
                        throw 'Downloaded Dastkhat v1.220 font failed its pinned integrity check.'
                    }
                    Move-Item -LiteralPath $fontTemp -Destination $DastkhatRegular -Force
                    $fontValid = $true
                } finally {
                    if (Test-Path -LiteralPath $fontTemp) { Remove-Item -LiteralPath $fontTemp -Force -ErrorAction SilentlyContinue }
                }
            }
            if ($fontValid) {
                $fontFolderUri = ([System.Uri]::new(([System.IO.Path]::GetFullPath($DastkhatRoot).TrimEnd('\') + '\'))).AbsoluteUri
                $candidateFont = [System.Windows.Media.FontFamily]::new($fontFolderUri + '#Dastkhat')
                $candidateGlyph = $null
                $candidateTypeface = [System.Windows.Media.Typeface]::new($candidateFont)
                if ($candidateTypeface.TryGetGlyphTypeface([ref]$candidateGlyph)) { $startupFontReference = $fontFolderUri + '#Dastkhat' }
            }
        } catch { }
        $dialog.FontFamily = [System.Windows.Media.FontFamily]::new($startupFontReference)
        $script:StartupDialogFont = $dialog.FontFamily
        $dialog.Language = [System.Windows.Markup.XmlLanguage]::GetLanguage('fa-IR')

        $panel = New-Object System.Windows.Controls.Border
        $panel.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#152238')
        $panel.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#8C4050')
        $panel.BorderThickness = [System.Windows.Thickness]::new(1)
        $panel.CornerRadius = [System.Windows.CornerRadius]::new(18)
        $panel.Padding = [System.Windows.Thickness]::new(25)
        $stack = New-Object System.Windows.Controls.StackPanel

        $heading = New-Object System.Windows.Controls.TextBlock
        Set-StartupBidiText $heading 'PCDisplaySwitch اجرا نشد'
        $heading.FontSize = 19; $heading.FontWeight = 'SemiBold'
        $heading.Foreground = [System.Windows.Media.Brushes]::White

        $body = New-Object System.Windows.Controls.TextBlock
        Set-StartupBidiText $body $message
        $body.TextWrapping = 'Wrap'; $body.Margin = [System.Windows.Thickness]::new(0,12,0,12)
        $body.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#C4D0E0')

        $logLabel = New-Object System.Windows.Controls.TextBlock
        Set-StartupBidiText $logLabel 'گزارش تشخیصی:'
        $logLabel.FontWeight = 'SemiBold'; $logLabel.Foreground = [System.Windows.Media.Brushes]::White
        $logPath = New-Object System.Windows.Controls.TextBox
        $logPath.Text = $StartupLog; $logPath.IsReadOnly = $true
        $logPath.FlowDirection = [System.Windows.FlowDirection]::LeftToRight; $logPath.Language = [System.Windows.Markup.XmlLanguage]::GetLanguage('en-US'); $logPath.TextAlignment = [System.Windows.TextAlignment]::Left; $logPath.FontFamily = $dialog.FontFamily
        $logPath.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#0B1423')
        $logPath.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#A9C0FF')
        $logPath.BorderThickness = [System.Windows.Thickness]::new(0)
        $logPath.Margin = [System.Windows.Thickness]::new(0,7,0,18)
        $logPath.Padding = [System.Windows.Thickness]::new(9)

        $button = New-Object System.Windows.Controls.Button
        $button.Content = 'بستن'; $button.FlowDirection = [System.Windows.FlowDirection]::RightToLeft; $button.Width = 110; $button.Height = 38
        $button.HorizontalAlignment = 'Left'
        $button.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#6D8DFF')
        $button.Foreground = [System.Windows.Media.Brushes]::White
        $button.BorderThickness = [System.Windows.Thickness]::new(0)
        $button.Add_Click({ $dialog.Close() }.GetNewClosure())

        foreach ($control in @($heading,$body,$logLabel,$logPath,$button)) { $control.FontFamily = $dialog.FontFamily; $stack.Children.Add($control) | Out-Null }
        $panel.Child = $stack; $dialog.Content = $panel
        $null = $dialog.ShowDialog()
    } catch {
        Write-Error $message
        Write-Error ('Startup diagnostic: ' + $StartupLog)
    }
    exit 1
}
