@echo off
setlocal
chcp 65001 >nul
powershell.exe -NoLogo -NoProfile -STA -ExecutionPolicy Bypass -File "%~dp0Start-PCDisplaySwitch.ps1"
set "EXIT_CODE=%ERRORLEVEL%"
if not "%EXIT_CODE%"=="0" (
  echo.
  echo PCDisplaySwitch startup failed. See %LOCALAPPDATA%\PCDisplaySwitch\startup-failure.log
  pause
)
endlocal & exit /b %EXIT_CODE%
