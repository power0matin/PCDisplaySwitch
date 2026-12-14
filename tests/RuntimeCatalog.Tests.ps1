# Localization completeness for runtime (non-XAML) text. Works on Windows PowerShell 5.1 and 7.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$failures = New-Object System.Collections.Generic.List[string]
function Assert-That([bool]$Condition, [string]$Name) { if ($Condition) { Write-Host "PASS: $Name" } else { Write-Host "FAIL: $Name"; $failures.Add($Name) } }
. (Join-Path $root 'PCDisplaySwitch.Localization.ps1')
$letters = '[\u0621-\u064A\u067E\u0686\u0698\u06A9\u06AF\u06CC]'

# Collect every Persian string fragment from the scripts (AST: no comments, interpolations split out).
$fragments = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::Ordinal)
foreach ($f in 'PCDisplaySwitch.ps1', 'PCDisplaySwitch.Automation.ps1') {
    $tokens = $null; $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $root $f), [ref]$tokens, [ref]$errors)
    foreach ($n in $ast.FindAll({ param($x) $x -is [System.Management.Automation.Language.StringConstantExpressionAst] -or $x -is [System.Management.Automation.Language.ExpandableStringExpressionAst] }, $true)) {
        if ($n -is [System.Management.Automation.Language.StringConstantExpressionAst] -and $n.StringConstantType -eq 'BareWord') { continue }
        if ($n.Parent -is [System.Management.Automation.Language.ExpandableStringExpressionAst]) { continue }
        $v = [string]$n.Value
        if ($v -notmatch $letters -or $v.Contains('using System') -or $v.Length -ge 900 -or $v -match '\(\?<!|\[\\u') { continue }
        foreach ($frag in [regex]::Split($v, '\$\([^)]*\)|\$\{[^}]*\}|\$[A-Za-z_][A-Za-z0-9_:]*(?:\.[A-Za-z_][A-Za-z0-9_]*)*|\{\d+(?::[^}]*)?\}|`r`n')) {
            if ($frag -match $letters) { [void]$fragments.Add($frag) }
        }
    }
}
Assert-That ($fragments.Count -gt 300) ("Found $($fragments.Count) Persian runtime fragments in the scripts")

Initialize-Localization $root 'fa-IR'
$changed = @($fragments | Where-Object { (ConvertTo-LocalizedRuntimeText $_) -ne $_ })
Assert-That ($changed.Count -eq 0) 'fa-IR: runtime text is returned unchanged'

Initialize-Localization $root 'en-US'
Assert-That ($null -ne $script:RuntimePairs -and $script:RuntimePairs.Count -gt 300) 'en-US runtime catalog loads'
$leaks = @($fragments | Where-Object { (ConvertTo-LocalizedRuntimeText $_) -match $letters })
Assert-That ($leaks.Count -eq 0) ("en-US: no Persian remains after translating every fragment" + $(if ($leaks) { ' (' + $leaks.Count + ' leaks, e.g. ' + (($leaks | Select-Object -First 3) -join ' | ') + ')' } else { '' }))

# Placeholders and technical tokens survive translation.
$sample = ConvertTo-LocalizedRuntimeText 'PC MODE: نمایشگر ورودی is detached. Applying the saved PC layout to restore its original display position and mode.'
Assert-That ($sample -eq 'PC MODE: input display is detached. Applying the saved PC layout to restore its original display position and mode.') 'Mixed English/Persian log line translates cleanly'
Assert-That ((ConvertTo-LocalizedRuntimeText 'Plain English 0x0F {0}') -eq 'Plain English 0x0F {0}') 'Text without Persian is untouched'

# Catalog hygiene: no stale phrase keys and no empty English values.
$catalog = Get-Content -LiteralPath (Join-Path $root 'locales\en-US.runtime.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$stale = @($catalog.phrases.PSObject.Properties | Where-Object { -not $fragments.Contains($_.Name) })
Assert-That ($stale.Count -eq 0) ("Catalog has no stale phrase keys" + $(if ($stale) { ' (' + $stale.Count + ' stale)' } else { '' }))
$empty = @($catalog.phrases.PSObject.Properties | Where-Object { [string]::IsNullOrWhiteSpace([string]$_.Value) })
Assert-That ($empty.Count -eq 0) 'Catalog has no empty translations'
$stillPersian = @($catalog.phrases.PSObject.Properties | Where-Object { [string]$_.Value -match $letters })
Assert-That ($stillPersian.Count -eq 0) 'Catalog values contain no Persian'

if ($failures.Count -gt 0) { Write-Host "FAILED: $($failures.Count)"; exit 1 }
Write-Host 'ALL PASS'
