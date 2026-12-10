// Mirrors the credential categories in secret-guard/guard.py.
const findSensitiveKinds = (() => {
  const rules = [
    ["Khóa riêng", /-----BEGIN (?:[A-Z0-9]+ )*PRIVATE KEY-----/g],
    ["Cookie", /\b(?:set-cookie|cookie)\s*:\s*(?<value>[^\r\n]+)|(?:^|\s)(?:--cookie|-b)(?:=|[ \t]+)(?<curl>"[^"\r\n]+"|'[^'\r\n]+')/gi],
    ["Token Bearer", /\bBearer[ \t]+(?<value>[A-Za-z0-9_~+./=-]{8,})/gi],
    ["Mật khẩu / token có nhãn", /(?<![\p{L}\p{N}_-])(?:[\p{L}\p{N}_-]+[_-])?(?:password|passwd|pwd|passphrase|api[_-]?key|client[_-]?secret|access[_-]?token|refresh[_-]?token|session[_-]?(?:id|token|cookie))["']?[ \t]*(?:=|:)[ \t]*(?<value>"(?:\\[^\r\n]|[^"\\\r\n])*"|'(?:\\[^\r\n]|[^'\\\r\n])*'|[^\s,;'"<>{}\[\x60]+)/giu],
    ["Token theo định dạng", /(?<![\p{L}\p{N}_-])(?:xox[baprs]-[A-Za-z0-9-]{12,}|gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|sk-(?:proj-|svcacct-)?[A-Za-z0-9_-]{20,}|eyJ[A-Za-z0-9_-]+\.eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+)(?![\p{L}\p{N}_-])/gu],
    ["Mật khẩu trong URL", /(?<![a-z0-9+.-])[a-z][a-z0-9+.-]{0,31}:\/\/[^/\s:@]+:(?<value>[^/\s@]+)@/gi],
  ];

  return (parts) => rules.filter(([, pattern]) => parts.some((part) => {
    for (const match of part.matchAll(pattern)) {
      const value = (match.groups?.value ?? match.groups?.curl ?? match[0])
        .trim().replace(/^["']+|["']+$/g, "").trim();
      if (value && value !== "[REDACTED]") return true;
    }
    return false;
  })).map(([label]) => label);
})();
