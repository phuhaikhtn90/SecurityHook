"""Local detector and the Codex UserPromptSubmit command."""
from functools import lru_cache
import json
from pathlib import Path
import re
import shlex
import sys

from policy import load_policy

CATALOG_PATH = Path(__file__).with_name("rules.json")
MAX_HOOK_BYTES = 4 * 1024 * 1024


@lru_cache(maxsize=1)
def load_catalog():
    catalog = json.loads(CATALOG_PATH.read_text(encoding="utf-8"))
    if type(catalog["version"]) is not int or catalog["version"] != 1:
        raise ValueError("Unsupported rule catalog version")
    if not isinstance(catalog["mask"], str) or not catalog["mask"]:
        raise ValueError("Invalid rule catalog mask")
    rules = []
    ids, labels = set(), set()
    for rule in catalog["rules"]:
        rule_id, label = rule["id"], rule["label"]
        if not re.fullmatch("[a-z0-9]+(?:-[a-z0-9]+)*", rule_id) or rule_id in ids:
            raise ValueError("Invalid or duplicate rule ID")
        if not isinstance(label, str) or not label.strip() or label in labels:
            raise ValueError(f"Invalid or duplicate label for {rule_id}")
        if rule["category"] not in {"secret", "personal", "financial"}:
            raise ValueError(f"Unknown category for {rule_id}")
        flags = rule["flags"]
        if flags not in {"", "i", "s", "is"} or rule.get("validator") not in {None, "luhn"}:
            raise ValueError(f"Invalid flags or validator for {rule_id}")
        # Convert the catalog's JS/ICU notation to Python re syntax.
        expression = rule["expression"].replace(r"\p{L}\p{N}_", r"\w")
        expression = re.sub(r"\(\?<([a-zA-Z][a-zA-Z0-9]*)>", r"(?P<\1>", expression)
        pattern = re.compile(expression, (re.I if "i" in flags else 0) | (re.S if "s" in flags else 0))
        if list(pattern.groupindex) != rule["groups"]:
            raise ValueError(f"Capture group mismatch for {rule_id}")
        examples = rule["examples"]
        for expectation in ("match", "ignore"):
            if not isinstance(examples[expectation], list) or not examples[expectation]:
                raise ValueError(f"Missing {expectation} examples for {rule_id}")
            if any(not isinstance(example, str) or not example for example in examples[expectation]):
                raise ValueError(f"Invalid {expectation} example for {rule_id}")
        ids.add(rule_id)
        labels.add(label)
        rules.append((rule, pattern))
    if not rules:
        raise ValueError("Empty rule catalog")
    return catalog, rules


def passes_luhn(value):
    digits = value.replace(" ", "").replace("-", "")
    if not re.fullmatch(r"[0-9]{13,19}", digits) or len(set(digits)) == 1:
        return False
    total = 0
    for index, digit in enumerate(reversed(digits)):
        number = int(digit) * (2 if index % 2 else 1)
        total += number - 9 if number > 9 else number
    return total % 10 == 0


def matching_rules(text, channel=None):
    catalog, rules = load_catalog()
    policy = load_policy() if channel else None
    if policy and not policy["channels"][channel]:
        return
    for rule, pattern in rules:
        overrides = policy["rules"].get(rule["id"], {}) if policy else {}
        if channel and not overrides.get(channel, True):
            continue
        spans = []
        for match in pattern.finditer(text):
            group = next((name for name in rule["groups"] if match.group(name) is not None), 0)
            value = match.group(group).strip().strip("'\"").strip()
            if not value or value == catalog["mask"]:
                continue
            if rule.get("validator") == "luhn" and not passes_luhn(value):
                continue
            spans.append(match.span(group))
        if spans:
            yield dict(rule, label=overrides.get("label", rule["label"])), spans


def scan(text, channel=None):
    findings, spans = [], []
    for rule, matches in matching_rules(text, channel):
        findings.append(rule["label"])
        spans.extend(matches)

    mask = load_catalog()[0]["mask"]
    result = []
    end = 0
    for start, stop in sorted(spans):
        if start >= end:
            result.extend((text[end:start], mask))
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
        findings, _ = scan(prompt, "codex")
    except (ValueError, TypeError, KeyError, AttributeError, RecursionError, OSError, re.error):
        reason = "SecurityHook could not scan the prompt. Check the configuration or try a shorter prompt."
    else:
        if not findings:
            return
        reason = f"Detected {', '.join(findings)}. Redact sensitive values before sending again."
    print(json.dumps({"decision": "block", "reason": reason}))


def hook_config():
    command = shlex.join([sys.executable, str(Path(__file__).resolve()), "hook"])
    print(json.dumps({"hooks": {"UserPromptSubmit": [{"hooks": [{
        "type": "command", "command": command, "timeout": 10,
        "statusMessage": "Checking for sensitive information",
    }]}]}}, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    if sys.argv[1:] == ["hook"]:
        run_hook()
    elif sys.argv[1:] == ["hook-config"]:
        hook_config()
    else:
        raise SystemExit("Usage: python3 guard.py hook-config")
