@echo off
setlocal
title LLM+ AutoProfiler probe 0.1.1
cd /d "%~dp0"
echo LLM+ AutoProfiler probe 0.1.1
echo.
echo This checks your hardware only. It installs nothing and sends nothing to a server.
echo After the check, your browser opens with the graph already built.
echo The profile travels in the link fragment after the hash sign.
echo Browsers do not send the fragment to the server, and the site erases it
echo from the address bar as soon as it reads it.
echo.
if not exist "probe.ps1" (
  echo ERROR: probe.ps1 was not found next to this file.
  echo Unzip the whole archive first, then run run_probe.bat from the unzipped folder.
  echo.
  pause
  exit /b 1
)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0probe.ps1"
set "RC=%ERRORLEVEL%"
echo.
if not "%RC%"=="0" (
  echo The probe stopped with error code %RC%.
  echo Please copy the red error text above and send it to Oleg or Muse.
  echo.
  pause
  endlocal
  exit /b %RC%
)
echo Done. Results are in the output folder next to this file:
echo   output\hardware_profile.json
echo   output\hardware_report.md
echo.
rem Open the site with the profile in the URL fragment, if it fits.
rem No Python needed: PowerShell encodes the file. Limit keeps the URL sane.
powershell -NoProfile -Command "$p=Join-Path '%~dp0' 'output\hardware_profile.json'; if(-not (Test-Path $p)){exit 2}; $b=[Convert]::ToBase64String([IO.File]::ReadAllBytes($p)); $u=[Uri]::EscapeDataString($b); if($u.Length -gt 7000){exit 3}; Start-Process ('https://oldom.github.io/maximons-autoprofiler/#profile=' + $u)"
set "OPENRC=%ERRORLEVEL%"
if "%OPENRC%"=="0" (
  echo Browser opened with your graph. Save maximon_graph.json there.
) else (
  echo Profile is too large for a link, or the browser did not open.
  echo Opening the output folder: drag hardware_profile.json onto the site instead.
  start "" "https://oldom.github.io/maximons-autoprofiler/#graph"
  start "" "%~dp0output"
)
echo.
pause
endlocal
