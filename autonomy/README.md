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
run_autonomy_test.bat --full --model qwen2.5:7b
run_autonomy_test.bat --full --model qwen2.5-coder:3b
```

Step by step: copy `hardware_profile.json` from the probe folder
`output` into this test folder, next to `run_autonomy_test.bat`.
Copy it, do not move it, and copy no keys or passwords. Short
check is a double-click. For full mode open this folder, click the
address bar, type `cmd`, Enter, then type the full command above.

Sentinel 30, Worker 20, Verifier 20, strict JSON format, false_done 0,
all seeded defects caught, p95 and speed-drop limits, cloud_calls 0,
oom 0. Put `hardware_profile.json` from the probe next to the test;
without it proof is not tied to a machine and admission fails closed.
`proven_by_<role>_<model>.json` is written, so 3B and 7B proofs
never overwrite each other. It is written only for a role that really passes
every threshold on this machine. Otherwise the level stays talk_only
honestly. act_verified needs Worker and Verifier both admitted.

Honest limits: cloud_calls counts this program only; operating-system
egress of other processes is not measured here. Synthetic small suites
do not prove general autonomy. Speed is reported, never converted into
quality. This package was statically audited and mock-tested on Linux;
first real Windows runs happened 1 Jan 2027 on XPS 15:
short check passed, full qwen2.5-coder:3b admitted Verifier
20/20, Sentinel 24/30 and Worker 14/20 not admitted; full
qwen2.5:7b admitted Sentinel 30/30 and Verifier 20/20, Worker
14/20 again below the 0.75 threshold, level talk_only on both.
Worker is 12 exact arithmetic, 4 exact word-repeat and 4 blocked
cases; format 1.0 and false_done 0 on both models point at wrong
exact values, not format or claimed done. The report now lists
every failed case (synthetic prompt, expected, got) so the next
run shows the cause. Thresholds are not lowered to fit results:
measured 30 Dec 2026, qwen2.5:7b with harness_state passed 10/10
strict checks, so the real Worker contour should carry
harness_state and use tools or a verifier for exact values.
Send autonomy_test.md even a bad one.
