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
rem No Python needed: PowerShell gzips the profile and encodes it as
rem base64url after the gz. marker. A real XPS 15 profile is about
rem 10.6 KB of pretty JSON: plain base64 is over 14000 characters and
rem does not fit, gzip brings the link to about 2600 characters.
rem The 7000 limit stays as a sane ceiling; above it we fall back to
rem opening the output folder for drag and drop. The ?v=2 query
rem bypasses a stale cached copy of the site that may not know
rem the gz. format yet; the profile itself stays in the fragment.
powershell -NoProfile -Command "$p=Join-Path '%~dp0' 'output\hardware_profile.json'; if(-not (Test-Path $p)){exit 2}; $raw=[IO.File]::ReadAllBytes($p); $ms=New-Object IO.MemoryStream; $gz=New-Object IO.Compression.GzipStream($ms,[IO.Compression.CompressionLevel]::Optimal); $gz.Write($raw,0,$raw.Length); $gz.Close(); $b=[Convert]::ToBase64String($ms.ToArray()).TrimEnd('=').Replace('+','-').Replace('/','_'); if($b.Length -gt 7000){exit 3}; Start-Process ('https://oldom.github.io/maximons-autoprofiler/?v=2#profile=gz.' + $b)"
set "OPENRC=%ERRORLEVEL%"
if "%OPENRC%"=="0" (
  echo Browser opened with your graph. Save maximon_graph.json there.
) else (
  echo Profile is too large for a link, or the browser did not open.
  echo Opening the output folder: drag hardware_profile.json onto the site instead.
  start "" "https://oldom.github.io/maximons-autoprofiler/?v=2#graph"
  start "" "%~dp0output"
)
echo.
pause
endlocal
