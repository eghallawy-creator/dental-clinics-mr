@echo off
setlocal
cd /d "%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\check-local-stack.ps1"
pause
exit /b %ERRORLEVEL%
