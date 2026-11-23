@echo off
setlocal
cd /d "%~dp0"
echo Dental Clinics MR - native Windows QA build - synthetic data only.
echo Runs Flutter analysis, unit tests, Windows integration test, release build,
echo then creates an UNSIGNED portable ZIP and an installable unsigned Setup EXE.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\windows-local-demo.ps1" -Mode package
set "CODE=%ERRORLEVEL%"
if not "%CODE%"=="0" echo Build/package not ready. Review docs\WINDOWS_DEMO_20261124_AR.md.
echo.
pause
exit /b %CODE%
