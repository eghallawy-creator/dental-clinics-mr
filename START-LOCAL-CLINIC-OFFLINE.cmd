@echo off
setlocal
cd /d "%~dp0"

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "scripts\start-local-stack.ps1" -WithPowerSync
if errorlevel 1 (
  echo Local API or PowerSync service failed to start.
  pause
  exit /b 1
)

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "scripts\windows-local-demo.ps1" -Mode run -ApiBaseUrl "http://127.0.0.1:5000" -PowerSyncEndpoint "http://127.0.0.1:8088"
if errorlevel 1 (
  echo Flutter desktop app failed to start.
  pause
  exit /b 1
)
endlocal
