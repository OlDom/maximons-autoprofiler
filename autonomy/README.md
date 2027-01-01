# Maximons Autonomy Test

Next button after Deploy gateway. Download the ZIP, unzip, double-click
`run_autonomy_test.bat`.

Short mode by default, a visitor check of a few minutes: 12 offline
tasks with impossible-task and seeded-defect false_done traps, plus 10
verifier cases with seeded defects. Only Ollama at 127.0.0.1:11434 is
contacted, cloud_calls must be 0, and there is no cloud fallback: a
failed case stays failed. Public preset models only,
qwen2.5-coder:3b or qwen2.5:7b if already installed; local model names
are never required. Nothing is installed, and a missing preset model
is downloaded only after you type YES.

The report `autonomy_test.md` and `autonomy_test.json` is written next
to the test even when the result is bad. Send the report even if the
verdict is not_proven.

Short mode never grants proven_by; the level stays talk_only.

Full mode runs the existing target suites and thresholds:

```text
run_autonomy_test.bat --full
```

Sentinel 30, Worker 20, Verifier 20, strict JSON format, false_done 0,
all seeded defects caught, p95 and speed-drop limits, cloud_calls 0,
oom 0. Put `hardware_profile.json` from the probe next to the test;
without it proof is not tied to a machine and admission fails closed.
`proven_by_<role>.json` is written only for a role that really passes
every threshold on this machine. Otherwise the level stays talk_only
honestly. act_verified needs Worker and Verifier both admitted.

Honest limits: cloud_calls counts this program only; operating-system
egress of other processes is not measured here. Synthetic small suites
do not prove general autonomy. Speed is reported, never converted into
quality. This package was statically audited and mock-tested on Linux;
the first real Windows run is still owed, so send autonomy_test.md
even a bad one.
