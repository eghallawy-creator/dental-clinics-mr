@echo off
setlocal
cd /d "%~dp0"
echo Dental Clinics MR - native Windows prototype - FAKE records only.
echo No patient data. This runs the existing Flutter app, not a website.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\windows-local-demo.ps1" -Mode run
set "CODE=%ERRORLEVEL%"
if not "%CODE%"=="0" echo Demo could not start. Review the diagnostic above and docs\WINDOWS_DEMO_20261124_AR.md.
echo.
pause
exit /b %CODE%
