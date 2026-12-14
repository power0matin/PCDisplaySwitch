$script:SupportedLocales = @('en-US','fa-IR','es-ES','de-DE','fr-FR','pt-BR','ru-RU','ja-JP','zh-CN','tr-TR','it-IT','pl-PL','ko-KR','nl-NL')
$script:FallbackLocale = 'fa-IR'
$script:Strings = @{}
$script:RuntimePairs = $null   # $null for fa-IR (source literals are Persian); ordered phrase pairs otherwise

function Read-LocaleFile([string]$Root, [string]$Locale) {
    $path = Join-Path $Root "locales\$Locale.json"
    $map = @{}
    if (Test-Path -LiteralPath $path) {
        $json = Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($p in $json.PSObject.Properties) { $map[$p.Name] = [string]$p.Value }
    }
    return $map
}

function Read-RuntimeCatalog([string]$Root, [string]$Locale) {
    # Runtime messages (workflow steps, dialogs, log lines) are authored as Persian literals in the scripts.
    # For every other UI language they are translated at the UI/log sinks through this phrase catalog.
    $dir = Join-Path $Root 'locales'
    $path = Join-Path $dir ($Locale + '.runtime.json')
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { $path = Join-Path $dir 'en-US.runtime.json' }
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return $null }
    try {
        $catalog = Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
        # One list, longest key first: a short phrase must never rewrite part of a longer term or sentence.
        $all = New-Object System.Collections.Generic.List[object]
        foreach ($section in @('phrases', 'glossary')) {
            if ($null -eq $catalog.PSObject.Properties[$section]) { continue }
            foreach ($entry in $catalog.$section.PSObject.Properties) { $all.Add([pscustomobject]@{ Key = [string]$entry.Name; Value = [string]$entry.Value }) }
        }
        $pairs = @($all | Sort-Object { $_.Key.Length } -Descending)
        return $pairs
    } catch { return $null }
}

function ConvertTo-LocalizedRuntimeText([string]$Text) {
    if ([string]::IsNullOrEmpty($Text) -or $null -eq $script:RuntimePairs) { return $Text }
    if ($Text -notmatch '[\u0621-\u064A\u067E\u0686\u0698\u06A9\u06AF\u06CC]') { return $Text }
    foreach ($pair in $script:RuntimePairs) {
        if ($Text.Contains($pair.Key)) { $Text = $Text.Replace($pair.Key, $pair.Value) }
    }
    return $Text
}

function Initialize-Localization([string]$Root, [string]$Locale) {
    if ($script:SupportedLocales -notcontains $Locale) { $Locale = $script:FallbackLocale }
    $script:Strings = Read-LocaleFile $Root $Locale
    if ($script:Strings.Count -eq 0) { Write-Warning "Locale $Locale unavailable"; $Locale = $script:FallbackLocale; $script:Strings = Read-LocaleFile $Root $Locale }
    $script:RuntimePairs = if ($Locale -eq 'fa-IR') { $null } else { Read-RuntimeCatalog $Root $Locale }
}

function Get-LocalizedText([string]$Key, [hashtable]$Values = @{}) {
    if (-not $script:Strings.ContainsKey($Key)) { Write-Warning "Missing key: $Key"; return $Key }
    $text = $script:Strings[$Key]
    foreach ($name in $Values.Keys) { $text = $text.Replace("{$name}", [string]$Values[$name]) }
    return $text
}

function Get-PreferredLocale {
    $name = [Globalization.CultureInfo]::CurrentUICulture.Name
    if ($script:SupportedLocales -contains $name) { return $name }
    $prefix = $name.Split('-')[0] + '-'
    if ($prefix -eq 'zh-' -and $name -notmatch 'Hans|SG') { return 'en-US' }
    $match = @($script:SupportedLocales | Where-Object { $_.StartsWith($prefix) })
    if ($match.Count) { return $match[0] }
    return 'en-US'
}

function Get-LanguageState([string]$ConfigPath, [string]$LegacyConfigPath) {
    $found = @($ConfigPath, "$ConfigPath.bak", $LegacyConfigPath | Where-Object { $_ -and (Test-Path -LiteralPath $_) })
    if ($found.Count -eq 0) { return @{ ShowSelector = $true; Language = $null } }
    foreach ($path in $found) {
        try { $settings = Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop } catch { Write-Warning "Unreadable settings: $path"; continue }
        if (-not $settings) { continue }
        $property = $settings.PSObject.Properties['UiLanguage']
        $language = if ($property) { [string]$property.Value } else { '' }
        if ($script:SupportedLocales -ccontains $language) { return @{ ShowSelector = $false; Language = $language } }
        if ($language) { Write-Warning "Unsupported UiLanguage: $language" }
        break
    }
    return @{ ShowSelector = $false; Language = $script:FallbackLocale }
}

function Show-LanguageSelector([string]$Root, $Backdrop, [string]$Current) {
    $names = @('English','فارسی','Español','Deutsch','Français','Português (Brasil)','Русский','日本語','简体中文','Türkçe','Italiano','Polski','한국어','Nederlands')
    [xml]$xaml = '<Border xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" Background="#FF171B26" BorderBrush="#FF3A445C" BorderThickness="1" CornerRadius="18" Padding="24" Width="540" Margin="16" VerticalAlignment="Center" TextElement.FontFamily="Segoe UI, Yu Gothic UI, Microsoft YaHei UI, Malgun Gothic"><Border.Resources><Style x:Key="Card" TargetType="RadioButton"><Setter Property="Cursor" Value="Hand"/><Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RadioButton"><Border x:Name="C" Height="54" Margin="5" Padding="14,0" CornerRadius="10" BorderThickness="2" BorderBrush="#FF5A6785" Background="#FF222A3B"><DockPanel><TextBlock x:Name="K" DockPanel.Dock="Right" Text="&#x2713;" FontSize="18" Foreground="#FF7FB0FF" VerticalAlignment="Center" Visibility="Hidden"/><ContentPresenter VerticalAlignment="Center"/></DockPanel></Border><ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="C" Property="Background" Value="#FF2E3850"/></Trigger><Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="C" Property="BorderBrush" Value="#FFFFFFFF"/></Trigger><Trigger Property="IsChecked" Value="True"><Setter TargetName="C" Property="Background" Value="#FF24406E"/><Setter TargetName="C" Property="BorderBrush" Value="#FF4F8CFF"/><Setter TargetName="K" Property="Visibility" Value="Visible"/></Trigger><Trigger Property="IsEnabled" Value="False"><Setter TargetName="C" Property="Background" Value="#FF171B26"/><Setter TargetName="C" Property="BorderBrush" Value="#FF30384A"/><Setter TargetName="C" Property="Opacity" Value="0.55"/></Trigger></ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style><Style x:Key="Primary" TargetType="Button"><Setter Property="Cursor" Value="Hand"/><Setter Property="Foreground" Value="#FFFFFFFF"/><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button"><Border x:Name="B" Background="#FF2F6FE4" BorderBrush="#FF4A556E" BorderThickness="1" CornerRadius="9" Padding="{TemplateBinding Padding}"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border><ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="#FF4F8CFF"/></Trigger><Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="#FFFFFFFF"/></Trigger><Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.45"/></Trigger></ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style><Style x:Key="Icon" TargetType="Button"><Setter Property="Cursor" Value="Hand"/><Setter Property="Foreground" Value="#FFFFFFFF"/><Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button"><Border x:Name="B" Background="#FF222A3B" BorderBrush="#FF4A556E" BorderThickness="1" CornerRadius="9" Padding="{TemplateBinding Padding}"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border><ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="#FF8B2E3C"/></Trigger><Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="#FFFFFFFF"/></Trigger><Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.45"/></Trigger></ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style></Border.Resources><DockPanel><DockPanel DockPanel.Dock="Top"><Button x:Name="No" DockPanel.Dock="Right" Style="{StaticResource Icon}" Content="&#x2715;" Width="34" Height="34" VerticalAlignment="Top" IsCancel="True"/><TextBlock x:Name="Title" FontSize="24" FontWeight="SemiBold" Foreground="#FFFFFFFF" TextWrapping="Wrap" Text="Choose your language"/></DockPanel><TextBlock x:Name="Hint" DockPanel.Dock="Top" Margin="0,8,0,16" Foreground="#FFC3CBDD" TextWrapping="Wrap" Text="Select the language you want to use in PCDisplaySwitch."/><Button x:Name="Go" DockPanel.Dock="Bottom" Style="{StaticResource Primary}" Margin="5,18,5,0" Padding="0,12" Content="Continue" IsDefault="True" IsEnabled="False"/><ScrollViewer VerticalScrollBarVisibility="Auto"><UniformGrid x:Name="Cards" Columns="2" FlowDirection="LeftToRight"/></ScrollViewer></DockPanel></Border>'
    $panel = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
    $title = $panel.FindName('Title'); $hint = $panel.FindName('Hint'); $go = $panel.FindName('Go'); $cards = $panel.FindName('Cards')
    $choice = @{ Code = $null }
    # Order: native name by Unicode script (Latin A-Z, Cyrillic, Arabic, Japanese, Chinese, Korean)
    $order = 'de-DE','en-US','es-ES','fr-FR','it-IT','nl-NL','pl-PL','pt-BR','tr-TR','ru-RU','fa-IR','ja-JP','zh-CN','ko-KR'
    foreach ($code in $order) {
        $i = [array]::IndexOf($script:SupportedLocales, $code)
        $map = Read-LocaleFile $Root $code
        $row = New-Object Windows.Controls.StackPanel -Property @{ Orientation = 'Horizontal' }
        $flag = Join-Path $Root ('assets\flags\' + $code.Split('-')[1].ToLower() + '.png')
        if (Test-Path -LiteralPath $flag) { $null = $row.Children.Add((New-Object Windows.Controls.Image -Property @{ Width = 28; Margin = '0,0,10,0'; Source = [Windows.Media.Imaging.BitmapImage]::new([uri]$flag) })) }
        $null = $row.Children.Add((New-Object Windows.Controls.TextBlock -Property @{ Text = $names[$i]; VerticalAlignment = 'Center'; FontSize = 15; Foreground = [Windows.Media.Brushes]::White }))
        $radio = New-Object Windows.Controls.RadioButton -Property @{ Style = $panel.FindResource('Card'); Content = $row; Tag = @{ Code = $code; Map = $map }; IsEnabled = ($map.Count -gt 0) }
        $radio.Add_Checked({
            param($sender)
            $choice.Code = $sender.Tag.Code
            $text = $sender.Tag.Map
            $title.Text = $text['language.title']; $hint.Text = $text['language.description']; $go.Content = $text['language.continue']
            $panel.FlowDirection = if ($choice.Code -eq 'fa-IR') { 'RightToLeft' } else { 'LeftToRight' }
            $go.IsEnabled = $true
        }.GetNewClosure())
        $null = $cards.Children.Add($radio)
        if ($code -eq $Current) { $radio.IsChecked = $true }
    }
    $window = $null
    $blurTarget = $null
    $originalEffect = $null
    $originalContent = $null
    $reusedBackdropWindow = $false
    $panel.HorizontalAlignment = [Windows.HorizontalAlignment]::Center
    $panel.VerticalAlignment = [Windows.VerticalAlignment]::Center

    if ($Backdrop) {
        $blurTarget = $Backdrop.Content
        if ($blurTarget) {
            $originalEffect = $blurTarget.Effect
            $blurTarget.Effect = New-Object Windows.Media.Effects.BlurEffect -Property @{ Radius = 14; RenderingBias = 'Performance' }
        }

        if ($Backdrop.IsVisible) {
            # A live main window cannot be shown modally a second time. Use a transparent,
            # frameless owned overlay aligned to the owner and blur the existing app surface.
            $window = New-Object Windows.Window
            $window.Owner = $Backdrop
            $window.WindowStyle = [Windows.WindowStyle]::None
            $window.ResizeMode = [Windows.ResizeMode]::NoResize
            $window.AllowsTransparency = $true
            $window.Background = [Windows.Media.Brushes]::Transparent
            $window.ShowInTaskbar = $false
            $window.ShowActivated = $true
            $window.WindowStartupLocation = [Windows.WindowStartupLocation]::Manual
            $window.Left = $Backdrop.Left
            $window.Top = $Backdrop.Top
            $window.Width = [Math]::Max(1.0, [double]$Backdrop.ActualWidth)
            $window.Height = [Math]::Max(1.0, [double]$Backdrop.ActualHeight)

            $overlay = New-Object Windows.Controls.Grid
            $overlay.Background = [Windows.Media.Brushes]::Transparent
            $dim = New-Object Windows.Controls.Border -Property @{ Background = [Windows.Media.BrushConverter]::new().ConvertFromString('#990A1020'); Child = $panel }
            $null = $overlay.Children.Add($dim)
            $window.Content = $overlay
        } else {
            # The first-run preview is not yet visible, so it can host the modal overlay itself.
            $window = $Backdrop
            $originalContent = $window.Content
            $reusedBackdropWindow = $true
            $layers = New-Object Windows.Controls.Grid
            $null = $layers.Children.Add($blurTarget)
            $null = $layers.Children.Add((New-Object Windows.Controls.Border -Property @{ Background = [Windows.Media.BrushConverter]::new().ConvertFromString('#990A1020'); Child = $panel }))
            $window.Content = $layers
        }
    } else {
        # Defensive fallback: even without an owner, never show the selector in a framed OS window.
        $window = New-Object Windows.Window -Property @{
            SizeToContent = 'WidthAndHeight'
            MaxHeight = [Windows.SystemParameters]::WorkArea.Height
            WindowStartupLocation = 'CenterScreen'
            WindowStyle = [Windows.WindowStyle]::None
            ResizeMode = [Windows.ResizeMode]::NoResize
            AllowsTransparency = $true
            Background = [Windows.Media.Brushes]::Transparent
            ShowInTaskbar = $false
        }
        $root = New-Object Windows.Controls.Grid
        $root.Background = [Windows.Media.Brushes]::Transparent
        $null = $root.Children.Add((New-Object Windows.Controls.Border -Property @{ Background = [Windows.Media.BrushConverter]::new().ConvertFromString('#990A1020'); Child = $panel }))
        $window.Content = $root
    }

    $go.Add_Click({ $window.DialogResult = $true }.GetNewClosure())
    try {
        if ($window.ShowDialog()) { return $choice.Code }
        return $null
    } finally {
        if ($blurTarget) { $blurTarget.Effect = $originalEffect }
        if ($reusedBackdropWindow -and $originalContent) { $Backdrop.Content = $originalContent }
    }
}
