@echo off
setlocal
title Maximons Autonomy Test
cd /d "%~dp0"
echo Maximons Autonomy Test
echo.
echo Short local test by default: offline tasks, verifier seeded
echo defects, false_done traps, speed. Only Ollama on 127.0.0.1.
echo Nothing is installed. A missing public preset model is
echo downloaded only after you type YES.
echo.
echo Full proven_by suites: run_autonomy_test.bat --full
echo 7B model: run_autonomy_test.bat --full --model qwen2.5:7b
echo Worker contour, routed tools calculator/repeat: run_autonomy_test.bat --full --worker-harness --model qwen2.5:7b
echo Adversarial contour, separate, no proven_by: run_autonomy_test.bat --adversarial --model qwen2.5:7b
echo Adversarial resume after interrupt: run_autonomy_test.bat --adversarial --model qwen2.5:7b --resume
echo Checkpoint after every case: autonomy_checkpoint.json in this folder.
echo Preflight long run: fresh hardware_profile.json, ollama list shows model,
echo AC power on, sleep off, browser closed. Start time goes into the report.
echo Copy hardware_profile.json from probe output folder here first.
echo Put hardware_profile.json next to this file for proven_by.
echo Close the browser first if RAM is tight.
echo.
if not exist "autonomy_test.py" (
  echo ERROR: autonomy_test.py was not found next to this file.
  echo Unzip the whole archive first.
  pause
  exit /b 1
)
set "PY="
py -3 --version >nul 2>nul && set "PY=py -3"
if not defined PY python --version >nul 2>nul && set "PY=python"
if not defined PY (
  echo ERROR: no real Python found. Install Python first, then run again.
  pause
  exit /b 1
)
%PY% "%~dp0autonomy_test.py" %*
set "RC=%ERRORLEVEL%"
echo.
if exist "autonomy_test.md" start "" "autonomy_test.md"
echo Report: autonomy_test.md and autonomy_test.json
echo Send autonomy_test.md even if the result is bad.
echo.
pause
endlocal
exit /b %RC%
