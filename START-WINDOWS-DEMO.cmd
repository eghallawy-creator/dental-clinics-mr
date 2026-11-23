@echo off
setlocal
cd /d "%~dp0"
echo Dental Clinics MR - native Windows Flutter client - synthetic data only.
echo This starts the desktop client. Use START-LOCAL-CLINIC.cmd to start the local API/database too.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\windows-local-demo.ps1" -Mode run
set "CODE=%ERRORLEVEL%"
if not "%CODE%"=="0" echo App could not start. Review docs\WINDOWS_DEMO_20261124_AR.md.
echo.
pause
exit /b %CODE%
