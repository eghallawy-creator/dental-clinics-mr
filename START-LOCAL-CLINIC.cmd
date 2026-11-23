@echo off
setlocal
cd /d "%~dp0"
echo Dental Clinics MR - local PostgreSQL + API + native Windows client.
echo Synthetic demo only. API and database ports are loopback-only.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\start-local-stack.ps1"
if errorlevel 1 goto failed
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\windows-local-demo.ps1" -Mode run
set "CODE=%ERRORLEVEL%"
goto done
:failed
set "CODE=%ERRORLEVEL%"
:done
echo.
pause
exit /b %CODE%
