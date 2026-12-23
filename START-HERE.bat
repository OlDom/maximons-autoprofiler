@echo off
setlocal
cd /d "%~dp0"
echo LLM+ AutoProfiler - Maximons
echo.
echo This starts the local Windows hardware probe.
echo It installs nothing during measurement and sends no telemetry.
echo.
if exist "probe\run_probe.bat" (
  call "probe\run_probe.bat"
) else if exist "probe\probe.ps1" (
  powershell -ExecutionPolicy Bypass -File "probe\probe.ps1"
) else (
  echo Probe files were not found in the probe folder.
  echo Download the repository again as a whole ZIP and unpack it fully.
)
echo.
pause
endlocal
