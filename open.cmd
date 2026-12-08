@echo off
setlocal
chcp 65001 >nul
set "ROOT=%~dp0"
set "APP=%ROOT%app"
if not exist "%APP%\Install.ps1" (
  echo [ERROR] App folder missing:
  echo   %APP%
  pause
  exit /b 1
)
if not exist "%APP%\installation.json" (
  echo Not installed yet, installing...
  call "%ROOT%install.cmd"
  exit /b %ERRORLEVEL%
)
wscript.exe //nologo "%APP%\launch.vbs"
if errorlevel 1 (
  echo [ERROR] Failed to start launch.vbs
  echo   %APP%\launch.vbs
  pause
  exit /b 1
)
