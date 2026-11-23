@echo off
setlocal
cd /d "%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\init-local-env.ps1"
exit /b %ERRORLEVEL%
