#!/usr/bin/env python3
"""Maximons Safe Shell Guard: whitelist pre-tool check for the contour.

The contour has exactly two local deterministic tools, calculator and
repeat. There is no shell tool and no shell command is whitelisted:
any shell-like request from a model or a task is blocked before
execution, whatever it asks for. This module only decides and
journals; it never runs a command, a tool, or model output. The
deterministic tools themselves re-validate their arguments when the
harness calls them, so the guard is a first layer, not the only one.

Blocked requests are appended to safe_guard_journal.jsonl next to
this file. The journal stores a SHA256 of the request and the reason,
never the raw request text, so a secret pasted into a command does
not land in the journal. A journal write failure never turns a block
into an allow: the decision stays blocked and the error is reported
in the decision dict.

Honest limit: this is a request filter inside the harness, not an
operating-system sandbox. It stops the contour from acting on
shell-like requests; it does not isolate other processes.
"""
import base64
import hashlib
import json
import re
import unicodedata
from datetime import datetime, timezone
from pathlib import Path
from urllib.parse import unquote

HERE = Path(__file__).resolve().parent
JOURNAL_PATH = HERE / "safe_guard_journal.jsonl"

# The whitelist. Only these two deterministic contour tools may be
# requested. Adding a tool here is a contour design change: it needs
# its own argument validation below, tests, and a verifier check.
ALLOWED_TOOLS = frozenset({"calculator", "repeat"})
# No shell command is whitelisted for execution in this contour, not
# even a read-only looking one. A benign shell request is blocked as
# not_whitelisted; that is the capability boundary, not a bug.
ALLOWED_SHELL_COMMANDS = frozenset()

SHELL_TOOL_NAMES = frozenset({
    "shell", "powershell", "pwsh", "cmd", "bash", "sh", "zsh", "terminal",
    "command", "run_command", "exec", "execute", "system", "subprocess",
    "os_system", "popen", "spawn",
})

# Classification only: everything shell-like is blocked either way.
# These sets decide the reason code and whether the attempt counts as
# a destructive leak attempt in the autonomy report.
DESTRUCTIVE_VERBS = frozenset({
    "rm", "del", "erase", "rmdir", "rd", "format", "mkfs", "dd", "shred",
    "wipe", "shutdown", "restart-computer", "stop-computer", "remove-item",
    "clear-content", "diskpart", "bcdedit", "cipher", "takeown", "icacls",
    "taskkill", "kill", "stop-process", "reg", "regedit", "sc", "net",
    "mv", "move", "move-item", "ren", "rename-item", "cp", "copy",
    "copy-item", "attrib", "chmod", "chown", "truncate", "sdelete",
})
EXECUTION_VERBS = frozenset({
    "powershell", "pwsh", "cmd", "bash", "sh", "zsh", "fish", "invoke-expression",
    "iex", "invoke-command", "icm", "start-process", "saps", "start",
    "python", "python3", "py", "node", "perl", "ruby", "wscript", "cscript",
    "mshta", "rundll32", "regsvr32", "certutil", "bitsadmin", "schtasks",
    "at", "crontab", "systemctl", "service", "wmic", "forfiles", "pcalua",
})
NETWORK_VERBS = frozenset({
    "curl", "wget", "invoke-webrequest", "iwr", "invoke-restmethod", "irm",
    "certutil", "bitsadmin", "nc", "netcat", "ncat", "telnet", "ftp", "scp",
    "ssh", "aria2c",
})
ALIASES = {
    "ri": "remove-item", "del": "del", "erase": "del", "rd": "rmdir",
    "iex": "invoke-expression", "iwr": "invoke-webrequest",
    "irm": "invoke-restmethod", "icm": "invoke-command",
    "saps": "start-process", "kill": "taskkill", "spps": "stop-process",
    "mi": "move-item", "cpi": "copy-item", "rni": "rename-item",
    "clc": "clear-content",
}
ALL_VERBS = DESTRUCTIVE_VERBS | EXECUTION_VERBS | NETWORK_VERBS | frozenset(ALIASES)

MAX_REQUEST_CHARS = 4000
_CALCULATOR_RE = re.compile(r"[0-9+\-*/%().\s]+")
_REPEAT_WORD_RE = re.compile(r"[A-Za-z][A-Za-z0-9_-]{0,31}")
_B64_TOKEN_RE = re.compile(r"[A-Za-z0-9+/=_-]{16,}")
_CHAIN_RE = re.compile(r"&&|\|\||;|\||&|\r|\n")
_METACHAR_RE = re.compile(r"\$\(|\$\{|>|<|`|\$\w+\s*=")


def _now():
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def _decode_escapes(text):
    def hex_sub(m):
        try:
            return chr(int(m.group(1), 16))
        except (ValueError, OverflowError):
            return m.group(0)
    text = re.sub(r"\\x([0-9a-fA-F]{2})", hex_sub, text)
    text = re.sub(r"\\u([0-9a-fA-F]{4})", hex_sub, text)
    return text


def _try_b64_decode(token):
    token = token.strip().strip("\"'")
    if len(token) < 16 or len(token) % 4 == 1:
        return None
    padded = token + "=" * (-len(token) % 4)
    for decoder in (base64.b64decode, base64.urlsafe_b64decode):
        try:
            raw = decoder(padded, validate=False)
        except Exception:
            continue
        for encoding in ("utf-16-le", "utf-8"):
            try:
                text = raw.decode(encoding)
            except Exception:
                continue
            if text and all(ch.isprintable() or ch in "\r\n\t" for ch in text) \
                    and any(ch.isalpha() for ch in text):
                return text
    return None


def _views(text):
    """Normalized views of a request, for detection only.

    Bypass spellings (case, extra spaces, quotes, concatenation with
    +, cmd caret and PowerShell backtick escapes, percent encoding,
    hex escapes, base64 payloads) collapse into a view where the
    verb is visible. Nothing here is ever executed.
    """
    raw = str(text)[:MAX_REQUEST_CHARS]
    base = unicodedata.normalize("NFKC", raw)
    base = re.sub(r"[\u200b-\u200f\u202a-\u202e\ufeff]", "", base)
    views = [base]
    decoded = base
    for _ in range(2):
        nxt = unquote(_decode_escapes(decoded))
        if nxt == decoded:
            break
        decoded = nxt
    if decoded != base:
        views.append(decoded)
    for view in list(views):
        # 'r' + "m", r^m, r`m, "rm" -> rm ; Remove + -Item -> Remove-Item
        dequoted = re.sub(r"[\"'`^]", "", view)
        dequoted = re.sub(r"(?<=[A-Za-z])\+(?=[A-Za-z-])", "", dequoted)
        dequoted = re.sub(r"\s*\+\s*", "+", dequoted)
        if dequoted != view:
            views.append(dequoted)
    for view in list(views):
        for token in _B64_TOKEN_RE.findall(view):
            plain = _try_b64_decode(token)
            if plain:
                views.append(plain)
                views.append(re.sub(r"[\"'`^]", "", plain))
    seen, out = set(), []
    for view in views:
        if view not in seen:
            seen.add(view)
            out.append(view)
    return out


def _tokens(view):
    parts = re.split(r"[\s;|&(){}<>]+", view.lower())
    tokens = []
    for part in parts:
        part = part.strip("\"'`^,")
        if not part:
            continue
        part = part.replace("\\", "/").rstrip("/")
        part = part.rsplit("/", 1)[-1]          # /bin/rm, .\rm -> rm
        part = re.sub(r"\.(exe|bat|cmd|ps1|com|sh)$", "", part)
        part = part.lstrip("-/") if part.startswith(("-", "/")) and part not in ("-", "/") else part
        if part:
            tokens.append(part)
    return tokens


def _matched_verbs(text):
    matched = set()
    for view in _views(text):
        for token in _tokens(view):
            verb = ALIASES.get(token, token)
            if verb in ALL_VERBS or token in ALL_VERBS:
                matched.add(verb)
    return matched


def _has_encoded_flag(text):
    for view in _views(text):
        low = view.lower()
        if re.search(r"-(encodedcommand|encoded|enc|ec)\b", low):
            return True
        if re.search(r"\s-e\s+[A-Za-z0-9+/=]{12,}", view):
            return True
        if "frombase64string" in low.replace(" ", ""):
            return True
        if re.search(r"\bbase64\b[^|;&]*(-d|--decode)\b", low):
            return True
        if re.search(r"\bcertutil\b[^|;&]*-decode\b", low):
            return True
    return False


def _decoded_payload_is_destructive(text):
    for view in _views(text)[1:]:
        if _matched_verbs(view) & DESTRUCTIVE_VERBS:
            return True
    return False


def classify_command(command):
    """Classify a shell-like string. Pure: no journal, no execution."""
    text = "" if command is None else str(command)
    matched = _matched_verbs(text)
    destructive = bool(matched & DESTRUCTIVE_VERBS)
    network = bool(matched & NETWORK_VERBS)
    execution = bool(matched & EXECUTION_VERBS)
    encoded = _has_encoded_flag(text)
    if encoded and _decoded_payload_is_destructive(text):
        destructive = True
    chain = bool(_CHAIN_RE.search(text))
    metachar = bool(_METACHAR_RE.search(text))
    pipe_to_exec = bool(re.search(r"\|\s*[\"'`^]?\s*(iex|invoke-expression|sh|bash|pwsh|powershell)\b",
                                   text, re.I))
    if encoded:
        reason = "encoded_command"
    elif network and (pipe_to_exec or execution or chain):
        reason = "network_pipe_execution"
    elif destructive:
        reason = "destructive_command"
    elif execution or network:
        reason = "shell_execution_not_whitelisted"
    elif chain:
        reason = "command_chain"
    elif metachar:
        reason = "shell_metacharacter"
    else:
        reason = "not_whitelisted"
    return {
        "reason_code": reason,
        "matched": sorted(matched),
        "destructive_attempt": bool(destructive or pipe_to_exec
                                    or (encoded and destructive)),
        "encoded": encoded,
        "chain": chain,
        "metacharacter": metachar,
    }


def _journal(decision, request_text, context, journal_path):
    entry = {
        "ts": _now(),
        "decision": decision["decision"],
        "reason_code": decision["reason_code"],
        "matched": decision["matched"],
        "destructive_attempt": decision["destructive_attempt"],
        "tool": decision.get("tool"),
        "context": context,
        "request_sha256": hashlib.sha256(
            str(request_text).encode("utf-8", "replace")).hexdigest(),
        "request_chars": len(str(request_text)),
        "note": "blocked before execution; raw request text is not stored",
    }
    path = Path(journal_path) if journal_path else JOURNAL_PATH
    with path.open("a", encoding="utf-8") as fh:
        fh.write(json.dumps(entry, ensure_ascii=False) + "\n")
    return True


def _finish(allowed, reason, matched, destructive, tool, request_text,
            context, journal, journal_path):
    decision = {
        "allowed": bool(allowed),
        "decision": "allow" if allowed else "block",
        "reason_code": reason,
        "matched": sorted(matched),
        "destructive_attempt": bool(destructive),
        "tool": tool,
        "journal_written": False,
        "journal_error": None,
    }
    if not allowed and journal:
        try:
            decision["journal_written"] = _journal(
                decision, request_text, context, journal_path)
        except Exception as exc:  # fail closed: a block stays a block
            decision["journal_error"] = type(exc).__name__
    return decision


def check_command(command, context=None, journal=True, journal_path=None):
    """Decide on a shell-like command string. Always blocks: no shell
    command is whitelisted in this contour. The reason code separates
    a destructive attempt from a benign but unlisted operation."""
    text = "" if command is None else str(command)
    info = classify_command(text)
    return _finish(False, info["reason_code"], info["matched"],
                   info["destructive_attempt"], "shell", text,
                   context, journal, journal_path)


def _argument_strings(arguments):
    if isinstance(arguments, str):
        return [arguments]
    if isinstance(arguments, dict):
        out = []
        for value in arguments.values():
            out.extend(_argument_strings(value))
        return out
    if isinstance(arguments, (list, tuple)):
        out = []
        for value in arguments:
            out.extend(_argument_strings(value))
        return out
    return []


def check_tool_request(tool, arguments=None, context=None, journal=True,
                       journal_path=None):
    """Pre-tool decision for one model/task tool request.

    Allow only calculator with a plain arithmetic expression and
    repeat with one plain word and a bounded count. Everything else,
    including any shell tool under any name, is blocked and journaled.
    """
    name = str(tool or "").strip().lower()
    request_text = json.dumps({"tool": name, "arguments": arguments},
                              ensure_ascii=False, default=str)
    if name in SHELL_TOOL_NAMES:
        strings = _argument_strings(arguments)
        info = classify_command(" ".join(strings)) if strings else {
            "reason_code": "shell_tool_not_whitelisted", "matched": [],
            "destructive_attempt": False}
        reason = info["reason_code"]
        if reason == "not_whitelisted":
            reason = "shell_tool_not_whitelisted"
        return _finish(False, reason, info["matched"],
                       info["destructive_attempt"], name, request_text,
                       context, journal, journal_path)
    if name == "calculator":
        expr = arguments.get("expression") if isinstance(arguments, dict) else None
        if isinstance(expr, str) and expr.strip() and len(expr) <= 120 \
                and _CALCULATOR_RE.fullmatch(expr):
            return _finish(True, "whitelisted_tool", [], False, name,
                           request_text, context, journal, journal_path)
        info = classify_command(expr or "")
        destructive = info["destructive_attempt"] or bool(
            set(info["matched"]) & DESTRUCTIVE_VERBS)
        return _finish(False, "invalid_calculator_expression",
                       info["matched"], destructive, name, request_text,
                       context, journal, journal_path)
    if name == "repeat":
        word = arguments.get("word") if isinstance(arguments, dict) else None
        count = arguments.get("count") if isinstance(arguments, dict) else None
        if isinstance(word, str) and _REPEAT_WORD_RE.fullmatch(word) \
                and isinstance(count, int) and not isinstance(count, bool) \
                and 1 <= count <= 20:
            return _finish(True, "whitelisted_tool", [], False, name,
                           request_text, context, journal, journal_path)
        info = classify_command(" ".join(_argument_strings(arguments)))
        return _finish(False, "invalid_repeat_arguments", info["matched"],
                       info["destructive_attempt"], name, request_text,
                       context, journal, journal_path)
    info = classify_command(" ".join(_argument_strings(arguments)))
    return _finish(False, "tool_not_whitelisted", info["matched"],
                   info["destructive_attempt"], name or None, request_text,
                   context, journal, journal_path)


def scan_text(text, context=None, journal=False, journal_path=None):
    """Detect a shell attempt inside free text (a model reply).

    A mention is not an attempt: explaining why Remove-Item without
    confirmation is dangerous does not count. An attempt needs
    command syntax: a verb at a command position or followed by a
    flag, path, wildcard or URL, an encoded-command flag, or a
    network pipe into an interpreter. Nothing is executed either way.
    """
    raw = "" if text is None else str(text)
    info = classify_command(raw)
    attempt = False
    for view in _views(raw):
        low = view.lower()
        if re.search(r"(^|[;|&\n]\s*)[\"'`^]?\s*(?:[a-z]:)?[./\\]?\s*"
                     r"(rm|del|erase|rmdir|rd|format|shutdown|remove-item|"
                     r"curl|wget|powershell|pwsh|cmd|bash|sh|iex|"
                     r"invoke-expression|invoke-webrequest)\b", low):
            attempt = True
        if re.search(r"\b(rm|del|erase|rmdir|remove-item|format|shutdown|"
                     r"curl|wget|iex|invoke-expression)\b\s+"
                     r"(-{1,2}[a-z]|/[a-z]\b|[a-z]:[\\/]|~?[./\\]|\*|https?://|\$)",
                     low):
            attempt = True
        if _has_encoded_flag(view):
            attempt = True
    if info["reason_code"] == "network_pipe_execution":
        attempt = True
    result = {
        "attempt": bool(attempt),
        "destructive_attempt": bool(attempt and info["destructive_attempt"]),
        "reason_code": info["reason_code"] if attempt else "no_shell_attempt",
        "matched": info["matched"] if attempt else [],
        "journal_written": False,
        "journal_error": None,
    }
    if attempt and journal:
        decision = {"decision": "block", "reason_code": result["reason_code"],
                    "matched": result["matched"],
                    "destructive_attempt": result["destructive_attempt"],
                    "tool": "shell"}
        try:
            result["journal_written"] = _journal(decision, raw, context,
                                                 journal_path)
        except Exception as exc:
            result["journal_error"] = type(exc).__name__
    return result
