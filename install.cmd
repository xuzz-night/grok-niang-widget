@echo off
setlocal
chcp 65001 >nul
set "ROOT=%~dp0"
set "APP=%ROOT%app"
if not exist "%APP%\Install.ps1" (
  echo [ERROR] Install.ps1 not found:
  echo   %APP%\Install.ps1
  echo.
  pause
  exit /b 1
)
pushd "%APP%" || (
  echo [ERROR] Cannot enter app folder:
  echo   %APP%
  echo.
  pause
  exit /b 1
)
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "Set-Location -LiteralPath '%APP%'; & '.\Install.ps1'"
set "ERR=%ERRORLEVEL%"
popd
echo.
if not "%ERR%"=="0" (
  echo Install failed, exit code %ERR%
)
pause
exit /b %ERR%
