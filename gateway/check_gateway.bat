@echo off
setlocal
title Maximons gateway check
cd /d "%~dp0"
echo Maximons gateway check
echo.
echo This only checks what is already on this computer:
echo Windows, PowerShell, Python, pip, Git, Node, Docker, WSL2,
echo curl.exe, winget, Ollama and its local models, LiteLLM,
echo free disk, RAM and GPU. It also probes local engine candidates
echo on 127.0.0.1 only: Ollama 11434, LM Studio 1234, vLLM 8000,
echo llama.cpp 8080.
echo.
echo It installs nothing, downloads nothing and changes nothing.
echo By default it contacts only 127.0.0.1 and reads or sends no keys.
echo.
if not exist "check_gateway.ps1" (
  echo ERROR: check_gateway.ps1 was not found next to this file.
  echo Unzip the whole archive first, then run check_gateway.bat
  echo from the unzipped folder.
  echo.
  pause
  exit /b 1
)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0check_gateway.ps1"
set "RC=%ERRORLEVEL%"
echo.
if not "%RC%"=="0" (
  echo The check stopped with error code %RC%.
  echo Please copy the error text above and send it to Oleg or Muse.
  echo.
  pause
  endlocal
  exit /b %RC%
)
echo Done. The report opens now:
echo   gateway_check.md
echo   gateway_check.json
if exist "gateway_check.md" start "" "gateway_check.md"
echo.
pause
endlocal
