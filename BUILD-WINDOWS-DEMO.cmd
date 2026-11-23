@echo off
setlocal
cd /d "%~dp0"
echo Dental Clinics MR - native Windows QA build - FAKE records only.
echo Runs Flutter analysis, tests, Windows integration test and creates an UNSIGNED portable ZIP.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\windows-local-demo.ps1" -Mode package
set "CODE=%ERRORLEVEL%"
if not "%CODE%"=="0" echo Package not ready. Review the diagnostic above and docs\WINDOWS_DEMO_20261124_AR.md.
echo.
pause
exit /b %CODE%
