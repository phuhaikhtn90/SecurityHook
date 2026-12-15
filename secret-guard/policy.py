"""Per-channel policy shared by local consumers and the settings page."""
import json
from pathlib import Path

POLICY_PATH = Path(__file__).with_name("policy.json")
CHANNELS = ("slack", "codex")
MAX_POLICY_BYTES = 65536


def validate_policy(policy, rule_ids=None):
    if not isinstance(policy, dict) or set(policy) != {"version", "channels", "rules"} or type(policy["version"]) is not int or policy["version"] != 1:
        raise ValueError("Invalid JSON structure or version.")
    channels, rules = policy["channels"], policy["rules"]
    if not isinstance(channels, dict) or set(channels) != set(CHANNELS) or any(type(value) is not bool for value in channels.values()):
        raise ValueError("Slack and Codex each require an on or off setting.")
    if not isinstance(rules, dict):
        raise ValueError("Invalid rule settings.")
    for rule_id, rule in rules.items():
        if rule_ids is not None and rule_id not in rule_ids:
            raise ValueError(f"Rule {rule_id} was not found.")
        if not isinstance(rule, dict) or set(rule) - {"label", *CHANNELS}:
            raise ValueError(f"Invalid settings for {rule_id}.")
        if "label" in rule and (not isinstance(rule["label"], str) or not rule["label"].strip() or len(rule["label"]) > 120 or any(ord(ch) < 32 for ch in rule["label"])):
            raise ValueError(f"Invalid display name for {rule_id}.")
        if any(channel in rule and type(rule[channel]) is not bool for channel in CHANNELS):
            raise ValueError(f"Invalid on or off setting for {rule_id}.")
    return policy


def load_policy():
    try:
        with POLICY_PATH.open("rb") as handle:
            raw = handle.read(MAX_POLICY_BYTES + 1)
        if len(raw) > MAX_POLICY_BYTES:
            raise ValueError("Policy too large")
        return validate_policy(json.loads(raw))
    except (OSError, ValueError, RecursionError):
        return {"version": 1, "channels": dict.fromkeys(CHANNELS, True), "rules": {}}
