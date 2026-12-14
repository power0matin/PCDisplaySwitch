# Runs the app as a new installation with a temporary LOCALAPPDATA; real settings are not read.
# Exit the running app from the tray first. Buttons in the app still control real hardware.
param([string]$ProfilePath = (Join-Path $env:TEMP 'PCDisplaySwitch-test'))
$real = $env:LOCALAPPDATA
try {
    $env:LOCALAPPDATA = $ProfilePath
    $null = New-Item -ItemType Directory -Force $ProfilePath
    & powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot '..\PCDisplaySwitch.ps1')
} finally { $env:LOCALAPPDATA = $real }
