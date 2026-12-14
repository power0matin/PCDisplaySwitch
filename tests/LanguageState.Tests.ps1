Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'PCDisplaySwitch.Localization.ps1')
$dir = Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid())
$null = New-Item -ItemType Directory $dir
$config = Join-Path $dir 'settings.json'
function Assert-State($Show, $Language) {
    $state = Get-LanguageState $config $null 3>$null
    if ($state.ShowSelector -ne $Show -or $state.Language -ne $Language) { throw "Expected $Show/$Language, got $($state.ShowSelector)/$($state.Language)" }
}
Assert-State $true $null
foreach ($json in '{}', 'null', '{"UiLanguage":null}', '{"UiLanguage":"xx"}', '{broken') {
    Set-Content -LiteralPath $config -Value $json
    Assert-State $false 'fa-IR'
}
Set-Content -LiteralPath "$config.bak" -Value '{"UiLanguage":"en-US"}'
Assert-State $false 'en-US'
Remove-Item -LiteralPath $dir -Recurse -Force
foreach ($file in Get-ChildItem $root -Filter *.ps1) {
    $tokens = $null; $errors = $null
    $null = [Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$tokens, [ref]$errors)
    if ($errors) { throw "$($file.Name): $($errors[0].Message)" }
}
'PASS'
