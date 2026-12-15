const sensitiveRules = securityHookRuleCatalog.rules.map((rule) => ({
  ...rule,
  pattern: new RegExp(rule.expression, "gu" + rule.flags),
}));

function passesCardChecksum(value) {
  const digits = value.replace(/[ -]/g, "");
  if (!/^[0-9]{13,19}$/.test(digits) || new Set(digits).size === 1) return false;

  let total = 0;
  for (let offset = 0; offset < digits.length; offset++) {
    const digit = Number(digits[digits.length - 1 - offset]);
    const weighted = digit * (offset % 2 === 0 ? 1 : 2);
    total += weighted > 9 ? weighted - 9 : weighted;
  }
  return total % 10 === 0;
}

function matchingSensitiveRules(parts) {
  return sensitiveRules.filter((rule) => parts.some((part) => {
    for (const match of part.matchAll(rule.pattern)) {
      const group = rule.groups.find((name) => match.groups[name] !== undefined);
      const value = (group === undefined ? match[0] : match.groups[group])
        .trim().replace(/^["']+|["']+$/g, "").trim();
      if (!value || value === securityHookRuleCatalog.mask) continue;
      if (rule.validator === "luhn" && !passesCardChecksum(value)) continue;
      return true;
    }
    return false;
  }));
}

function findSensitiveKinds(parts) {
  if (!securityHookSlackPolicy.enabled) return [];
  return matchingSensitiveRules(parts)
    .filter(({ id }) => securityHookSlackPolicy.rules[id]?.slack !== false)
    .map(({ id, label }) => securityHookSlackPolicy.rules[id]?.label ?? label);
}
