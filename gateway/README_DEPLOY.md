# Maximons gateway deploy

Next button after the gateway check: deploy the local LLM+ gateway on this
Windows computer, with the plan shown first and your typed YES before
anything is installed or downloaded.

## Run

1. Unzip the archive.
2. Optional: save `maximon_graph.json` from the site into the same folder,
   so the primary model from your graph is used. Without it the minimal
   sufficient public preset `qwen2.5-coder:3b` is selected; `qwen2.5:7b`
   is not downloaded without a graph reason.
3. Double-click `deploy_gateway.bat`.
4. Read the plan. Type `YES` only if you agree. Anything else stops with
   nothing installed.
5. Read `gateway_deploy.md`, which opens by itself.
   `gateway_deploy.json` holds the same result for an agent.

## What it does, only after YES

- Installs only what is missing: Ollama via the official winget package
  `Ollama.Ollama`, and Python via `Python.Python.3.12` only when no real
  Python answers (the Microsoft Store stub does not count).
- Downloads only the selected missing public preset model,
  `qwen2.5-coder:3b` or `qwen2.5:7b`. No other model name from a graph is
  ever pulled.
- Starts Ollama locally when its API is silent, verifies
  `127.0.0.1:11434`, and runs one small local generation test with a
  token limit of 8.
- Notes LiteLLM if present. It never installs LiteLLM, never reads or asks
  for keys, and connects no cloud.
- Reports what was already present, what this deploy installed, and the
  rollback commands as text. Your user folder path is shortened to
  %USERPROFILE% in the report.
- Idempotent: a second run skips everything already present.

## Weights audit and overlay

After the generation test, deploy audits the exact local weights
file from the Ollama blob store: size, SHA256, GGUF tensor count
and per-tensor byte statistics (weights_manifest.py). The manifest
is written to maximon_overlay.json next to this file and into the
deploy report. The overlay is local only and never published:
local measurements and paths live there, not in the public
catalog. Copy maximon_overlay.json into the autonomy test folder:
its preflight recomputes the hash, and a mismatch blocks
proven_by until redeploy or re-audit.

## Safe Shell Guard

Every external command deploy runs (winget installs, `ollama serve`,
`ollama pull`, `python --version`, `python weights_manifest.py`) passes
Safe Shell Guard (`safe_shell_guard.ps1`, mirrored by
`safe_shell_guard.py`) before it runs. The allowlist is exact: winget
install only `Ollama.Ollama` / `Python.Python.3.12` with `-e --source
winget`, `ollama pull` only the public presets `qwen2.5:7b` /
`qwen2.5-coder:3b`, `ollama serve` / `list` / `--version`, and the weights
audit script next to deploy with an Ollama blob path. Shell chaining
(`;`, `&`, `|`), redirects, command substitution, environment expansion,
encoded commands, remote-code patterns and destructive verbs (`rm`,
`del`, `format`, `shutdown`, `reg`, `Remove-Item`, ...) are blocked.
A blocked command is appended to `safe_guard_journal.jsonl` next to
deploy (redacted command plus SHA256, never raw secrets) and stops the
deploy; allowed commands are not journaled. If `safe_shell_guard.ps1`
is missing, deploy refuses to run external commands at all. Honestly
scoped: the guard is a policy checkpoint on command shape, not a
sandbox, and does not prove the binary behind a name is genuine.
Rollback lines in the report are text only and are never executed.
Bypass tests: `python3 gateway/test_safe_guard.py`.

## Honest limits

- A passed generation test proves the local gateway answers. It is not
  proof of quality or autonomy; that needs the Autonomy Test and
  proven_by on this machine.
- First version: static audit and tests only, not yet run on Windows.
  Send back `gateway_deploy.md` from the first real run, even a bad one.

## По русски

Следующая кнопка после проверки шлюза: развернуть локальный шлюз LLM+ на
этом Windows компьютере. Распакуй архив, при желании положи рядом
maximon_graph.json с сайта, двойной клик по deploy_gateway.bat. Сначала
показывается точный план, установка начинается только после твоего YES.
Ставится только отсутствующее: Ollama официальным winget, Python только
если настоящего Python нет, скачивается только выбранная отсутствующая
публичная preset модель. Облако не подключается, ключи не читаются,
LiteLLM только отмечается. Отчёт gateway_deploy.md откроется сам, пришли
его после первого запуска, даже плохой.
