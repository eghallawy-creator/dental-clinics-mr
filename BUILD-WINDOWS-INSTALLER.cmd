@echo off
setlocal
cd /d "%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\windows-local-demo.ps1" -Mode package
exit /b %ERRORLEVEL%
