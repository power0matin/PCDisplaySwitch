@echo off
setlocal
chcp 65001 >nul
if exist "%~dp0PCDisplaySwitch.exe" (
  "%~dp0PCDisplaySwitch.exe" --uninstall %*
  exit /b %ERRORLEVEL%
)
set "UNINSTALL_SCRIPT=%~dp0Uninstall-PCDisplaySwitch.ps1"
cd /d "%TEMP%"
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%UNINSTALL_SCRIPT%" %*
set "EXIT_CODE=%ERRORLEVEL%"
if not "%EXIT_CODE%"=="0" (
  echo.
  echo PCDisplaySwitch uninstallation failed.
  pause
)
endlocal & exit /b %EXIT_CODE%
