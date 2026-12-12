@echo off
setlocal
chcp 65001 >nul
if exist "%~dp0PCDisplaySwitch.exe" (
  "%~dp0PCDisplaySwitch.exe" --install %*
  exit /b %ERRORLEVEL%
)
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0Install-PCDisplaySwitch.ps1" %*
set "EXIT_CODE=%ERRORLEVEL%"
if not "%EXIT_CODE%"=="0" (
  echo.
  echo PCDisplaySwitch installation failed.
  pause
)
endlocal & exit /b %EXIT_CODE%
