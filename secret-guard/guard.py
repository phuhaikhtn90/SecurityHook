"""Local detection rules and the Codex UserPromptSubmit command."""
import json
from pathlib import Path
import re
import shlex
import sys

MASK = "[REDACTED]"
MAX_HOOK_BYTES = 4 * 1024 * 1024

RULES = [
    ("Khóa riêng", re.compile(
        r"-----BEGIN (?:[A-Z0-9]+ )*PRIVATE KEY-----"
        r"(?:(?!-----END ).)*(?:-----END (?:[A-Z0-9]+ )*PRIVATE KEY-----|\Z)",
        re.DOTALL,
    )),
    ("Cookie", re.compile(
        r"""\b(?:set-cookie|cookie)\s*:\s*(?P<value>[^\r\n]+)|"""
        r"""(?:^|[\s])(?:--cookie|-b)(?:=|[ \t]+)(?P<curl>"[^"\r\n]+"|'[^'\r\n]+')""",
        re.IGNORECASE,
    )),
    ("Token Bearer", re.compile(
        r"\bBearer[ \t]+(?P<value>[A-Za-z0-9_~+./=-]{8,})", re.IGNORECASE,
    )),
    ("Mật khẩu / token có nhãn", re.compile(
        r"""(?<![\w-])(?:[\w-]+[_-])?(?:password|passwd|pwd|passphrase|api[_-]?key|"""
        r"""client[_-]?secret|access[_-]?token|refresh[_-]?token|session[_-]?(?:id|token|cookie))"""
        r"""["']?[ \t]*(?:=|:)[ \t]*(?P<value>"(?:\\[^\r\n]|[^"\\\r\n])*"|'(?:\\[^\r\n]|[^'\\\r\n])*'|[^\s,;'"<>{}\[\x60]+)""",
        re.IGNORECASE,
    )),
    ("Token theo định dạng", re.compile(
        r"(?<![\w-])(?:xox[baprs]-[A-Za-z0-9-]{12,}|"
        r"gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|"
        r"sk-(?:proj-|svcacct-)?[A-Za-z0-9_-]{20,}|"
        r"eyJ[A-Za-z0-9_-]+\.eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+)(?![\w-])",
    )),
    ("Mật khẩu trong URL", re.compile(
        r"(?<![a-z0-9+.-])[a-z][a-z0-9+.-]{0,31}://[^/\s:@]+:(?P<value>[^/\s@]+)@", re.IGNORECASE,
    )),
]


def scan(text):
    findings = []
    spans = []
    for label, pattern in RULES:
        found = False
        for match in pattern.finditer(text):
            field = next((key for key, val in match.groupdict().items() if val is not None), 0)
            value = match.group(field)
            if value.strip().strip("'\"").strip() in {MASK, ""}:
                continue
            found = True
            spans.append(match.span(field))
        if found:
            findings.append(label)

    result = []
    end = 0
    for start, stop in sorted(spans):
        if start >= end:
            result.extend((text[end:start], MASK))
        end = max(end, stop)
    result.append(text[end:])
    return findings, "".join(result)


def run_hook():
    try:
        raw = sys.stdin.buffer.read(MAX_HOOK_BYTES + 1)
        if len(raw) > MAX_HOOK_BYTES:
            raise ValueError()
        payload = json.loads(raw)
        if payload.get("hook_event_name") != "UserPromptSubmit":
            raise ValueError()
        prompt = payload["prompt"]
        if not isinstance(prompt, str):
            raise ValueError()
        findings, _ = scan(prompt)
    except (ValueError, TypeError, KeyError, AttributeError, RecursionError):
        reason = "Không thể kiểm tra prompt. Hãy thử lại với văn bản ngắn hơn."
    else:
        if not findings:
            return
        reason = f"Phát hiện {', '.join(findings)}. Hãy che giá trị nhạy cảm rồi gửi lại."
    print(json.dumps({"decision": "block", "reason": reason}))


def hook_config():
    command = shlex.join([sys.executable, str(Path(__file__).resolve()), "hook"])
    print(json.dumps({"hooks": {"UserPromptSubmit": [{"hooks": [{
        "type": "command", "command": command, "timeout": 10,
        "statusMessage": "Đang kiểm tra thông tin nhạy cảm",
    }]}]}}, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    if sys.argv[1:] == ["hook"]:
        run_hook()
    elif sys.argv[1:] == ["hook-config"]:
        hook_config()
    else:
        raise SystemExit("Cách dùng: python3 guard.py hook-config")
