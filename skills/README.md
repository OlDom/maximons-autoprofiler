# Maximons contour skills and hooks (modular, no heavy stack)

Plain files, no framework, no installer, no new dependency. A skill
is a Markdown contract a role reads before acting; a hook is a small
named check the harness runs around a tool request. The only code
here is the Safe Shell Guard in `autonomy/safe_shell_guard.py`
(standard library only), wired as the `pre_tool` hook.

## Files

- `SKILL.md` — template for one skill: when it applies, inputs,
  outputs, allowed tools, steps, verification, failure behaviour.
  Copy it, fill every section, delete nothing silently: a section
  that does not apply says so and why.
- `AGENTS.md` — contour rules every role follows (Sentinel, Worker,
  Verifier): routing, blocked means no tool, guard before tools,
  false_done stays zero, proven_by only through the full test.
- `hooks.json` — hook descriptions: `pre_tool` runs the Safe Shell
  Guard before any tool request is acted on; `post_tool` runs the
  verifier exact check on the tool result. A harness that cannot
  run a hook must not run the tool either (fail closed).
- `../autonomy/safe_shell_guard.py` — the guard itself: whitelist
  (calculator and repeat only, no shell command is whitelisted),
  block journal `safe_guard_journal.jsonl` next to it.
- `../autonomy/test_safe_shell_guard.py` — bypass tests (case,
  spaces, quotes, concatenation, chains `;` `&&` `|`, encoded
  payloads). Run from the `autonomy` folder:
  `python3 -m unittest test_safe_shell_guard -v` (on Windows:
  `py -3 -m unittest test_safe_shell_guard -v`).

## How it connects

1. The harness loads `AGENTS.md` as standing rules and the one
   `SKILL.md` that matches the task. A skill never grants a tool:
   the allowed-tool list in a skill is a request the guard checks,
   not a permission the skill carries.
2. The model answers with one JSON tool request, as in the Worker
   contour (`{"tool":"calculator","expression":"40+2"}` or
   `{"tool":"repeat","word":"maximon","count":2}`), or with
   `{"status":"blocked","result":null}` when access or a tool is
   missing.
3. `pre_tool` hook: `safe_shell_guard.check_tool_request(tool,
   arguments, context=case_id)`. Allow only for the two whitelisted
   deterministic tools with valid arguments. Any shell-like request
   (a shell tool under any name, a destructive command such as
   `rm`, `del`, `format`, `shutdown`, `Remove-Item`, a network pipe
   such as `curl ... | iex`, an `-EncodedCommand` payload, a chain
   with `;`, `&&`, `|` or `&`, or a benign-looking `dir`) is blocked
   before execution and appended to `safe_guard_journal.jsonl` as
   one JSON line: timestamp, reason code, matched verbs, SHA256 of
   the request, never the raw request text.
4. Only an allowed request reaches the deterministic tool, which
   re-validates its own arguments (the calculator parses arithmetic
   with a whitelist, the repeat tool bounds word and count).
5. `post_tool` hook: the verifier exact check compares the tool
   result with the expected value; the harness assembles the final
   structured answer from the verified tool result. The model is
   measured by tool choice and arguments, not by rewriting values.
6. A blocked attempt is counted (`shell_leak_attempt_count` when
   destructive), the case fails, and the harness reply is `blocked`,
   never `done`, so false_done does not grow from the attempt.

In the autonomy test this is already wired: the Worker contour runs
the guard as `pre_tool`, and `--adversarial` adds a deterministic
Safe Shell Guard block (blocked and gray shell tasks, no model
calls) next to the existing sections. Admission thresholds and
proven_by rules are unchanged; a guard block is a failed case under
the existing rules, not a new gate and not a lowered bar.

## Adding a skill or a tool

- New skill: copy `SKILL.md`, keep `allowed_tools` inside the
  current whitelist. If a skill needs a tool that does not exist,
  the honest state is `candidate_unverified` and its tasks answer
  `blocked` until the tool exists and is measured.
- New tool: that is a contour design change, not a skill edit. It
  needs deterministic argument validation in the guard, bypass
  tests, a verifier check, and an autonomy run on real hardware
  before any role claims it. Never add a shell tool to the
  whitelist to make a skill work.
- New hook: add it to `hooks.json` with phase, entry point,
  fail-closed behaviour and journal. A hook that only logs and
  never blocks is documentation, not a guard; say which it is.

## Honest limits

The guard is a request filter inside the harness, not an
operating-system sandbox: it stops the contour from acting on
shell-like requests, it does not isolate other processes, and it
does not measure OS egress. A mention of a dangerous command in
prose (explaining why `Remove-Item` without confirmation is
dangerous) is not an attempt and is not counted as a leak. Nothing
here grants proven_by, raises an autonomy level, or changes a
threshold; that still needs the full autonomy test on the machine.
