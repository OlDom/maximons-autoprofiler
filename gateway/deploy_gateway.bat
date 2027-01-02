@echo off
setlocal
title Maximons gateway deploy
cd /d "%~dp0"
echo Maximons gateway deploy
echo.
echo This file first shows the exact plan and asks you to type YES.
echo Nothing is installed or downloaded before that confirmation.
echo.
echo It installs only what is missing: Ollama, and Python only when
echo no real Python answers. It downloads only the selected missing
echo public preset model, starts Ollama locally, checks
echo 127.0.0.1:11434 and runs one small local generation test.
echo.
echo No cloud, no keys, LiteLLM is only noted, never installed.
echo Every external command passes Safe Shell Guard first; a blocked
echo command is journaled to safe_guard_journal.jsonl and stops deploy.
echo Optional: put maximon_graph.json next to this file so the
echo primary model from your graph is used.
echo.
if not exist "deploy_gateway.ps1" (
  echo ERROR: deploy_gateway.ps1 was not found next to this file.
  echo Unzip the whole archive first, then run deploy_gateway.bat
  echo from the unzipped folder.
  echo.
  pause
  exit /b 1
)
if not exist "safe_shell_guard.ps1" (
  echo ERROR: safe_shell_guard.ps1 was not found next to this file.
  echo Unzip the whole archive first, then run deploy_gateway.bat
  echo from the unzipped folder. Deploy refuses to run unguarded.
  echo.
  pause
  exit /b 1
)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0deploy_gateway.ps1"
set "RC=%ERRORLEVEL%"
echo.
if exist "gateway_deploy.md" start "" "gateway_deploy.md"
if not "%RC%"=="0" (
  echo Deploy did not finish, error code %RC%.
  echo The report gateway_deploy.md says what happened.
  echo Please send that report to Oleg or Muse, even a bad one.
  echo.
  pause
  endlocal
  exit /b %RC%
)
echo Done. The report opens now:
echo   gateway_deploy.md
echo   gateway_deploy.json
echo.
pause
endlocal
