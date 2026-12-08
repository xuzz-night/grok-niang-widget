@echo off
setlocal
chcp 65001 >nul
set "APP=%~dp0app"
if not exist "%APP%\Uninstall.ps1" (
  echo [ERROR] Uninstall.ps1 not found:
  echo   %APP%\Uninstall.ps1
  pause
  exit /b 1
)
pushd "%APP%"
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "Set-Location -LiteralPath '%APP%'; & '.\Uninstall.ps1'"
set "ERR=%ERRORLEVEL%"
popd
echo.
pause
exit /b %ERR%
