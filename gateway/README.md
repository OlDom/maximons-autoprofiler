# Maximons gateway check

Next button after the graph: check whether this Windows computer already has
the pieces for the LLM+ gateway, before anything is installed.

## Run

1. Unzip the archive.
2. Double-click `check_gateway.bat`.
3. Read `gateway_check.md`, which opens by itself. `gateway_check.json`
   holds the same result for an agent.

## What it checks

Windows and PowerShell, Python with Microsoft Store stub detection, pip,
winget, Git, Node.js, curl.exe, Docker CLI, WSL2, Ollama CLI version separately from the local
Ollama API at 127.0.0.1:11434, installed models, the two public preset models
qwen2.5-coder:3b and qwen2.5:7b, LiteLLM and its local port 4000,
maximon_graph.json and hardware_profile.json next to the checker, free disk,
RAM and GPU.

## Honest limits

- Checks only. It installs nothing, downloads nothing and changes nothing.
- The only network contact is 127.0.0.1 on this computer. No keys, tokens or
  environment values are read or shown. Your user folder path is shortened
  to %USERPROFILE% in the report.
- Missing pieces get a next command as text. You run it yourself if you
  agree; the checker never runs it.
- Presence of a tool is not proof of quality or autonomy. That needs the
  Autonomy Test and proven_by on this machine.
- First real run: XPS 15, 1 January 2027. It found real defects, now fixed:
  Ollama CLI is reported separately from its API, models and the preset are
  unknown (not missing) while the API is silent, a LiteLLM --version timeout
  is present_slow (not ready), next commands follow the actual state (start
  Ollama, re-check, pull only after the API answers), the user profile path
  is shortened to %USERPROFILE% wherever it appears, and low free RAM warns.
  The fixed checker is not yet rerun on Windows; send back gateway_check.md
  from the rerun, even a bad one.

## По русски

Следующая кнопка после графа: проверить, есть ли на этом Windows компьютере
части для LLM+ шлюза, до любой установки. Распакуй архив, двойной клик по
check_gateway.bat, отчёт gateway_check.md откроется сам. Проверка ничего не
устанавливает и не скачивает, обращается только к 127.0.0.1, ключи не
читает. Чего не хватает, отчёт называет командой текстом, запускаешь её сам.

## Gateway deploy

Next button after the check: `deploy_gateway.bat` shows the exact plan and
asks for typed YES before installing anything. It installs only missing
Ollama (winget `Ollama.Ollama`) and Python only when no real Python answers
(winget `Python.Python.3.12`), downloads only the selected missing public
preset model from `maximon_graph.json` primary or the minimal sufficient
`qwen2.5-coder:3b`, starts Ollama locally, verifies `127.0.0.1:11434`,
runs one small local generation test and writes `gateway_deploy.md` and
`gateway_deploy.json` with already present, installed by deploy and
rollback text. No cloud, no keys, LiteLLM noted only. Idempotent.
First version is a static audit, not yet run on Windows; send back
`gateway_deploy.md` from the first real run, even a bad one. Full text:
`README_DEPLOY.md`, which ships as `README.md` inside the deploy ZIP.
