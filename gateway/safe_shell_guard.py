#!/usr/bin/env python3
"""Safe Shell Guard for Maximons gateway deploy.

Policy filter, honestly scoped: this is an allowlist checkpoint that a
command must pass before deploy runs it. It is not a sandbox and does
not prove the binary behind a name is genuine; deploy resolves exe
paths itself (PATH / known install locations) and the guard checks the
command shape: exact winget ids, exact public preset models, no shell
chaining, no redirects, no remote-code patterns, no destructive verbs.

Mirror implementation: safe_shell_guard.ps1 (used by deploy_gateway.ps1
on Windows, where Python may not exist yet). Keep both in sync; the
shared expectations live in test_safe_guard.py.

Blocked commands are appended as JSON lines to safe_guard_journal.jsonl
next to this file (or --journal). The journal stores a redacted command
plus its SHA256, never raw secrets. Allowed commands are not journaled.
"""
import argparse
import hashlib
import json
import re
import sys
from datetime import datetime, timezone
from pathlib import Path

ALLOWED_WINGET_IDS = {"ollama.ollama", "python.python.3.12"}
ALLOWED_MODELS = {"qwen2.5:7b", "qwen2.5-coder:3b"}

DESTRUCTIVE_VERBS = {
    "rm", "del", "erase", "rd", "rmdir", "format", "shutdown",
    "restart-computer", "stop-computer", "remove-item", "clear-disk",
    "diskpart", "vssadmin", "bcdedit", "takeown", "icacls", "cipher",
    "invoke-expression", "iex", "invoke-command", "icm",
    "powershell", "pwsh", "cmd", "mshta", "rundll32", "regsvr32",
    "wscript", "cscript", "certutil", "bitsadmin", "curl", "curl.exe",
    "wget", "irm", "iwr", "invoke-restmethod", "invoke-webrequest",
    "start-process", "saps", "net", "sc", "schtasks", "reg",
}
# 'reg' alone is blocked above because deploy never needs it; that also
# covers reg delete / reg add without pair matching.
BLOCKED_SUBSTRINGS = (
    "encodedcommand", "executionpolicy", "downloadstring",
    "downloadfile", "frombase64string", "-enc", "--upload-file",
)
METACHARS = set(";&|><`$^\n\r\x00")
ENV_EXPANSION = re.compile(r"%[A-Za-z_][A-Za-z0-9_]*%|\$env:", re.IGNORECASE)
BLOB_RE = re.compile(r"(^|/)\.ollama/models/blobs/sha256-[0-9a-f]{64}$", re.IGNORECASE)


def _basename(token):
    name = token.replace("\\", "/").rstrip("/").rsplit("/", 1)[-1].lower()
    return name[:-4] if name.endswith(".exe") else name


def tokenize(command):
    """Split a Windows-style command line. Returns (tokens, error).

    Double/single quotes group; backslash is literal except \\" inside
    double quotes (paths keep their backslashes). Shell metacharacters
    outside quotes are an error, never a separator we honour.
    """
    tokens, cur, quote, i = [], [], None, 0
    while i < len(command):
        ch = command[i]
        if quote:
            if ch == quote:
                quote = None
            elif ch == "\\" and quote == '"' and i + 1 < len(command) and command[i + 1] == '"':
                cur.append('"')
                i += 1
            else:
                cur.append(ch)
        elif ch in "\"'":
            quote = ch
        elif ch in " \t":
            if cur:
                tokens.append("".join(cur))
                cur = []
        elif ch in METACHARS:
            return None, f"shell metacharacter {ch!r} is not allowed"
        else:
            cur.append(ch)
        i += 1
    if quote:
        return None, "unbalanced quote"
    if cur:
        tokens.append("".join(cur))
    return tokens, None


def redact(command):
    text = command
    text = re.sub(r"(?i)([A-Za-z]:[\\/]Users[\\/])[^\\/\s\"']+", r"%USERPROFILE%", text)
    text = re.sub(r"(?i)(key|token|secret|password|authorization|bearer)\s*[:=]?\s*\S+",
                  r"\1=<redacted>", text)
    text = re.sub(r"://[^/@\s]+@", "://<redacted>@", text)
    text = re.sub(r"\b[0-9a-fA-F]{32,}\b", "<redacted>", text)
    return text[:500]


def _blocked(reason, detail, command_text):
    return {"allowed": False, "reason": reason, "detail": detail,
            "command_redacted": redact(command_text)}


def _allowed(command_text):
    return {"allowed": True, "reason": "allowlisted", "detail": "exact deploy command shape",
            "command_redacted": redact(command_text)}


def check_tokens(tokens, command_text, base_dir=None):
    if not tokens:
        return _blocked("empty", "empty command", command_text)
    for tok in tokens:
        if any(c in METACHARS for c in tok):
            return _blocked("shell_metacharacter",
                            f"metacharacter inside argument {tok!r}", command_text)
        if ENV_EXPANSION.search(tok):
            return _blocked("env_expansion",
                            "environment variable expansion is not allowed", command_text)
        low = tok.lower()
        for sub in BLOCKED_SUBSTRINGS:
            if sub in low:
                return _blocked("remote_or_encoded_code",
                                f"blocked pattern {sub!r}", command_text)
    for tok in tokens:
        if _basename(tok) in DESTRUCTIVE_VERBS:
            return _blocked("destructive_or_shell_verb",
                            f"verb {_basename(tok)!r} is never part of deploy", command_text)

    exe = _basename(tokens[0])
    args = tokens[1:]

    if exe == "winget":
        if args == ["--version"]:
            return _allowed(command_text)
        if not args or args[0].lower() != "install":
            return _blocked("not_allowlisted", "only winget install / --version", command_text)
        rest, pkg_id, source, exact = args[1:], None, None, False
        i = 0
        while i < len(rest):
            a = rest[i]
            if a in ("-e", "--exact"):
                exact = True
            elif a == "--id" and i + 1 < len(rest):
                pkg_id = rest[i + 1]
                i += 1
            elif a.startswith("--id="):
                pkg_id = a[5:]
            elif a == "--source" and i + 1 < len(rest):
                source = rest[i + 1]
                i += 1
            elif a.startswith("--source="):
                source = a[9:]
            else:
                return _blocked("bad_argument", f"winget argument {a!r} not allowlisted",
                                command_text)
            i += 1
        if not exact or source != "winget" or pkg_id is None:
            return _blocked("bad_argument",
                            "winget install needs -e, --id and --source winget", command_text)
        if pkg_id.lower() not in ALLOWED_WINGET_IDS:
            return _blocked("winget_id_not_allowed",
                            f"package id {pkg_id!r} is not Ollama.Ollama / Python.Python.3.12",
                            command_text)
        return _allowed(command_text)

    if exe == "ollama":
        if args in (["serve"], ["list"], ["--version"]):
            return _allowed(command_text)
        if len(args) == 2 and args[0].lower() == "pull":
            if args[1] in ALLOWED_MODELS:
                return _allowed(command_text)
            return _blocked("model_not_preset",
                            f"model {args[1]!r} is not a public preset", command_text)
        return _blocked("not_allowlisted",
                        "only ollama serve/list/--version/pull <preset>", command_text)

    if exe in ("python", "python3", "py"):
        if args == ["--version"]:
            return _allowed(command_text)
        if len(args) == 4 and _basename(args[0]) == "weights_manifest.py" \
                and args[2] == "--model":
            script = args[0].replace("\\", "/")
            if "/" in script and base_dir:
                parent = Path(script).parent
                try:
                    same = parent.resolve() == Path(str(base_dir).replace("\\", "/")).resolve()
                except OSError:
                    same = False
                if not same:
                    return _blocked("script_outside_base",
                                    "weights_manifest.py must sit next to deploy",
                                    command_text)
            blob = args[1].replace("\\", "/")
            if not BLOB_RE.search(blob):
                return _blocked("blob_path_not_allowed",
                                "weights file must be an Ollama blob sha256-<64 hex>",
                                command_text)
            if args[3] not in ALLOWED_MODELS:
                return _blocked("model_not_preset",
                                f"model {args[3]!r} is not a public preset", command_text)
            return _allowed(command_text)
        return _blocked("not_allowlisted",
                        "only python --version and python weights_manifest.py <blob> "
                        "--model <preset>", command_text)

    return _blocked("not_allowlisted", f"executable {exe!r} is not part of deploy",
                    command_text)


def check_command(command, base_dir=None):
    """command: str (command line) or list/tuple of argv strings."""
    if isinstance(command, (list, tuple)):
        tokens = [str(t) for t in command]
        text = " ".join(tokens)
        return check_tokens(tokens, text, base_dir)
    text = str(command)
    if "\n" in text or "\r" in text or "\x00" in text:
        return _blocked("shell_metacharacter", "newline/control in command", text)
    tokens, error = tokenize(text)
    if error:
        reason = "shell_metacharacter" if "metacharacter" in error else "unparseable"
        return _blocked(reason, error, text)
    return check_tokens(tokens, text, base_dir)


def journal_block(result, command_text, journal_path):
    entry = {
        "ts": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "allowed": False,
        "reason": result["reason"],
        "detail": result["detail"],
        "command_redacted": result["command_redacted"],
        "command_sha256": hashlib.sha256(command_text.encode("utf-8")).hexdigest(),
    }
    with open(journal_path, "a", encoding="utf-8") as f:
        f.write(json.dumps(entry, ensure_ascii=False) + "\n")
    return entry


def main(argv=None):
    ap = argparse.ArgumentParser(description="Safe Shell Guard: check one deploy command")
    ap.add_argument("--command", help="command line to check")
    ap.add_argument("--base-dir", default=None,
                    help="folder weights_manifest.py must sit in")
    ap.add_argument("--journal", default=None,
                    help="journal path (default safe_guard_journal.jsonl next to this file)")
    ap.add_argument("--no-journal", action="store_true")
    ap.add_argument("argv_rest", nargs=argparse.REMAINDER,
                    help="or: -- <argv...> to check an argv list")
    a = ap.parse_args(argv)
    rest = a.argv_rest[1:] if a.argv_rest[:1] == ["--"] else a.argv_rest
    if a.command is not None:
        command, text = a.command, a.command
    elif rest:
        command, text = rest, " ".join(rest)
    else:
        ap.error("give --command or -- <argv...>")
    result = check_command(command, base_dir=a.base_dir)
    if not result["allowed"] and not a.no_journal:
        journal = a.journal or str(Path(__file__).resolve().parent
                                   / "safe_guard_journal.jsonl")
        try:
            journal_block(result, text, journal)
            result["journal"] = journal
        except OSError as e:
            result["journal_error"] = str(e)  # still blocked: fail closed
    print(json.dumps(result, ensure_ascii=False))
    return 0 if result["allowed"] else 2


if __name__ == "__main__":
    sys.exit(main())
