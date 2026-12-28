/**
 * Foliocask Local Client-Side PII & Secret Scanner + One-Click Redactor
 *
 * Runs 100% locally in the browser prior to publishing any Matryoshka bundle.
 * Warns the user about detected secrets/PII and offers one-click redaction
 * without hard-blocking intentional sharing.
 */

const PATTERNS = [
  {
    type: 'private_key',
    severity: 'secret',
    replacement: '[REDACTED_PRIVATE_KEY]',
    regex: /-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----[\s\S]*?-----END [A-Z0-9 ]*PRIVATE KEY-----/g
  },
  {
    type: 'api_key',
    severity: 'secret',
    replacement: '[REDACTED_SECRET]',
    regex: /\b(?:AIza[0-9A-Za-z_-]{32,45}|sk-[0-9A-Za-z_-]{20,}|ghp_[0-9A-Za-z]{36}|gho_[0-9A-Za-z]{36}|xox[baprs]-[0-9A-Za-z-]{10,}|AKIA[0-9A-Z]{16})\b/g
  },
  {
    type: 'bearer_token',
    severity: 'secret',
    replacement: 'Bearer [REDACTED_TOKEN]',
    regex: /\bBearer\s+[A-Za-z0-9._-]{20,}\b/g
  },
  {
    type: 'jwt',
    severity: 'secret',
    replacement: '[REDACTED_JWT]',
    regex: /\beyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\b/g
  },
  {
    type: 'local_path',
    severity: 'pii',
    replacement: '[REDACTED_PATH]',
    regex: /(?:\/(?:Users|home)\/[A-Za-z0-9._-]+(?:\/[^\s"'<>|)]*)*|[A-Za-z]:\\Users\\[A-Za-z0-9._-]+(?:\\[^\s"'<>|)]*)*)/g
  },
  {
    type: 'email',
    severity: 'pii',
    replacement: '[REDACTED_EMAIL]',
    regex: /\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}\b/g
  },
  {
    type: 'phone',
    severity: 'pii',
    replacement: '[REDACTED_PHONE]',
    regex: /(?<!\w)(?:\+?\d{1,3}[\s.-]?)?(?:\(\d{2,4}\)|\d{2,4})[\s.-]\d{3,4}[\s.-]\d{3,4}(?!\w)/g
  }
];

function maskPreview(matchStr) {
  const s = String(matchStr || '');
  if (s.length <= 8) return '****';
  return `${s.slice(0, 3)}…${s.slice(-3)}`;
}

function scanTextField(text, context, findings) {
  if (typeof text !== 'string' || !text) return;
  for (const rule of PATTERNS) {
    rule.regex.lastIndex = 0;
    let match;
    let count = 0;
    let firstPreview = '';
    while ((match = rule.regex.exec(text)) !== null) {
      count += 1;
      if (count === 1) {
        firstPreview = maskPreview(match[0]);
      }
      if (match.index === rule.regex.lastIndex) {
        rule.regex.lastIndex += 1;
      }
    }
    if (count > 0) {
      findings.push({
        type: rule.type,
        severity: rule.severity,
        notebookId: context.notebookId,
        notebookTitle: context.notebookTitle,
        field: context.field,
        count,
        preview: firstPreview
      });
    }
  }
}

/**
 * Scan a bundle object or array of notebooks for secrets and PII.
 */
export function scanBundleForPii(bundleOrNotebooks) {
  const notebooks = Array.isArray(bundleOrNotebooks)
    ? bundleOrNotebooks
    : Array.isArray(bundleOrNotebooks?.notebooks)
      ? bundleOrNotebooks.notebooks
      : [];

  const findings = [];

  for (const nb of notebooks) {
    const baseCtx = {
      notebookId: nb?.id || 'unknown',
      notebookTitle: nb?.title || 'Untitled'
    };

    scanTextField(nb?.title, { ...baseCtx, field: 'title' }, findings);
    scanTextField(nb?.summary, { ...baseCtx, field: 'summary' }, findings);
    scanTextField(nb?.url, { ...baseCtx, field: 'url' }, findings);
    scanTextField(nb?.sourceUrl, { ...baseCtx, field: 'sourceUrl' }, findings);
    if (Array.isArray(nb?.tags)) {
      nb.tags.forEach((tag, idx) => scanTextField(tag, { ...baseCtx, field: `tags[${idx}]` }, findings));
    }

    if (Array.isArray(nb?.notes)) {
      nb.notes.forEach((n, idx) => {
        if (typeof n === 'string') {
          scanTextField(n, { ...baseCtx, field: `notes[${idx}]` }, findings);
        } else {
          scanTextField(n?.title, { ...baseCtx, field: `notes[${idx}].title` }, findings);
          scanTextField(n?.body, { ...baseCtx, field: `notes[${idx}].body` }, findings);
        }
      });
    }

    if (Array.isArray(nb?.sources)) {
      nb.sources.forEach((s, idx) => {
        if (typeof s === 'string') {
          scanTextField(s, { ...baseCtx, field: `sources[${idx}]` }, findings);
        } else {
          scanTextField(s?.title, { ...baseCtx, field: `sources[${idx}].title` }, findings);
          scanTextField(s?.url, { ...baseCtx, field: `sources[${idx}].url` }, findings);
        }
      });
    }
  }

  const totalFindings = findings.reduce((sum, f) => sum + f.count, 0);
  const hasSecrets = findings.some((f) => f.severity === 'secret');

  return {
    findings,
    totalFindings,
    hasSecrets
  };
}

export function redactText(text, allowedTypes = null) {
  if (typeof text !== 'string' || !text) return text;
  let result = text;
  for (const rule of PATTERNS) {
    if (allowedTypes && !allowedTypes.has(rule.type)) continue;
    rule.regex.lastIndex = 0;
    result = result.replace(rule.regex, rule.replacement);
  }
  return result;
}

/**
 * Return a deep-cloned redacted copy of a bundle or notebook array.
 * options.types (optional Array<string>): restrict redaction to specific finding types.
 */
export function redactBundlePii(bundleOrNotebooks, options = {}) {
  const allowedTypes = Array.isArray(options.types) ? new Set(options.types) : null;
  const clone = structuredClone(bundleOrNotebooks);
  const notebooks = Array.isArray(clone)
    ? clone
    : Array.isArray(clone?.notebooks)
      ? clone.notebooks
      : [];

  for (const nb of notebooks) {
    for (const field of ['title', 'summary', 'url', 'sourceUrl']) {
      if (typeof nb[field] === 'string') nb[field] = redactText(nb[field], allowedTypes);
    }
    if (Array.isArray(nb.tags)) nb.tags = nb.tags.map((tag) => redactText(tag, allowedTypes));
    if (Array.isArray(nb.notes)) {
      nb.notes = nb.notes.map((n) => {
        if (typeof n === 'string') return redactText(n, allowedTypes);
        return {
          ...n,
          title: redactText(n?.title, allowedTypes),
          body: redactText(n?.body, allowedTypes)
        };
      });
    }
    if (Array.isArray(nb.sources)) {
      nb.sources = nb.sources.map((s) => {
        if (typeof s === 'string') return redactText(s, allowedTypes);
        return {
          ...s,
          title: redactText(s?.title, allowedTypes),
          url: redactText(s?.url, allowedTypes)
        };
      });
    }
  }

  return clone;
}
