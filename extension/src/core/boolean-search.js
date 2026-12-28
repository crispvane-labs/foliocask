/**
 * Foliocask MIT Libraries Boolean & Standard Search Operators Engine
 *
 * Supported syntax:
 *   - Core Boolean Operators: AND (explicit or implicit), OR, NOT / AND NOT / shorthand -term
 *   - Nesting / Grouping: (...)
 *   - Exact Phrase Searching: "exact multi word phrase"
 *   - Truncation & Wildcards: * (0+ word chars), ? (exactly 1 word char), # (0 or 1 word char)
 *   - Proximity Operators: NEAR/n (within n intervening words, any order), W/n (within n intervening words, forward order)
 *   - Structured Field Qualifiers: title:, source:, note:, tag:, nested:true|false, date:>=YYYY-MM-DD (also <=, >, <, =)
 */

/** Longer queries are cut here, which also bounds parser and evaluator recursion. */
const MAX_TOKENS = 500;

const WORD_FIELDS = new Set(['title', 'source', 'note', 'tag']);
const KNOWN_FIELDS = new Set(['title', 'source', 'note', 'tag', 'nested', 'date']);

/**
 * Tokenize a raw search query string into structured tokens.
 * Never throws on malformed input; returns { tokens, warnings }.
 */
export function tokenizeQuery(rawQuery) {
  // Web pages and macOS often turn straight quotes into curly ones.
  const query = typeof rawQuery === 'string' ? rawQuery.replace(/[\u201c\u201d\u201e]/g, '"').trim() : '';
  const tokens = [];
  const warnings = [];
  let i = 0;

  while (i < query.length) {
    if (tokens.length >= MAX_TOKENS) {
      warnings.push(`Query is too long; only the first ${MAX_TOKENS} terms were used.`);
      break;
    }
    const ch = query[i];

    // Skip whitespace
    if (/\s/.test(ch)) {
      i += 1;
      continue;
    }

    // Parentheses
    if (ch === '(') {
      tokens.push({ type: 'LPAREN', value: '(' });
      i += 1;
      continue;
    }
    if (ch === ')') {
      tokens.push({ type: 'RPAREN', value: ')' });
      i += 1;
      continue;
    }

    // Shorthand NOT prefix: -term, -"phrase", -(group), -field:value
    if (ch === '-' && i + 1 < query.length && !/\s/.test(query[i + 1])) {
      tokens.push({ type: 'NOT', value: '-' });
      i += 1;
      continue;
    }

    // Quoted exact phrase
    if (ch === '"') {
      const start = i + 1;
      let end = start;
      let closed = false;
      while (end < query.length) {
        if (query[end] === '"') {
          closed = true;
          break;
        }
        end += 1;
      }
      const phrase = query.slice(start, end).trim();
      if (!closed) {
        warnings.push('Unclosed quotation mark; treated remainder of query as phrase.');
      }
      if (phraseWords(phrase).length > 0) {
        tokens.push({ type: 'PHRASE', value: phrase });
      }
      i = closed ? end + 1 : query.length;
      continue;
    }

    // Read bare word or field:value
    const start = i;
    while (i < query.length && !/[\s()]/.test(query[i])) {
      // Stop before quote if it follows field:
      if (query[i] === '"') {
        break;
      }
      i += 1;
    }
    const word = query.slice(start, i);
    if (!word) {
      i += 1;
      continue;
    }

    // Check for field:"quoted phrase"
    const colonIdx = word.indexOf(':');
    if (colonIdx > 0) {
      const maybeField = word.slice(0, colonIdx).toLowerCase();
      if (KNOWN_FIELDS.has(maybeField)) {
        let fieldVal = word.slice(colonIdx + 1);
        let isPhrase = false;
        const isWordField = WORD_FIELDS.has(maybeField);
        if (isWordField && !fieldVal && query[i] === '(') {
          tokens.push({ type: 'SCOPE', field: maybeField, value: `${maybeField}:` });
          continue;
        }
        if (!fieldVal && i < query.length && query[i] === '"') {
          const pStart = i + 1;
          let pEnd = pStart;
          let closed = false;
          while (pEnd < query.length) {
            if (query[pEnd] === '"') {
              closed = true;
              break;
            }
            pEnd += 1;
          }
          fieldVal = query.slice(pStart, pEnd).trim();
          isPhrase = true;
          if (!closed) {
            warnings.push(`Unclosed quotation mark in ${maybeField}: qualifier.`);
          }
          i = closed ? pEnd + 1 : query.length;
        }
        if (isWordField && !isPhrase) isPhrase = !isPlainTerm(fieldVal);
        if (fieldVal && (!isWordField || !isPhrase || phraseWords(fieldVal).length > 0)) {
          tokens.push({ type: 'FIELD', field: maybeField, value: fieldVal, isPhrase });
        } else {
          warnings.push(`Ignored ${maybeField}: because it has no value.`);
        }
        continue;
      }
    }

    // Case-sensitive uppercase Boolean & proximity operators (standard MIT Libraries convention)
    if (word === 'AND') {
      tokens.push({ type: 'AND', value: 'AND' });
      continue;
    }
    if (word === 'OR') {
      tokens.push({ type: 'OR', value: 'OR' });
      continue;
    }
    if (word === 'NOT') {
      tokens.push({ type: 'NOT', value: 'NOT' });
      continue;
    }

    const proxMatch = /^(NEAR|W)\/(\d+)$/.exec(word);
    if (proxMatch) {
      const distance = Number.parseInt(proxMatch[2], 10);
      tokens.push({
        type: 'PROXIMITY',
        ordered: proxMatch[1] === 'W',
        distance: Number.isFinite(distance) ? distance : 0,
        value: word
      });
      continue;
    }

    if (isPlainTerm(word)) {
      tokens.push({ type: 'TERM', value: word });
    } else if (phraseWords(word).length > 0) {
      // Punctuation splits a term; its parts must then appear together, like a phrase.
      tokens.push({ type: 'PHRASE', value: word });
    } else {
      warnings.push(`Ignored "${word}" because it contains no letters or digits.`);
    }
  }

  return { tokens, warnings };
}

/**
 * Parse a query string into an AST.
 * Precedence (highest to lowest):
 *   1. Parentheses / Atomic terms, phrases, fields
 *   2. Proximity (NEAR/n, W/n)
 *   3. NOT / -
 *   4. AND (explicit or implicit)
 *   5. OR
 */
export function parseQuery(rawQuery) {
  const { tokens, warnings } = tokenizeQuery(rawQuery);
  if (tokens.length === 0) {
    return { ast: null, warnings, empty: true };
  }

  let pos = 0;

  function peek() {
    return tokens[pos] || null;
  }

  function consume() {
    const tok = tokens[pos] || null;
    pos += 1;
    return tok;
  }

  function canStartPrimary(tok) {
    if (!tok) return false;
    return (
      tok.type === 'TERM' ||
      tok.type === 'PHRASE' ||
      tok.type === 'FIELD' ||
      tok.type === 'SCOPE' ||
      tok.type === 'LPAREN' ||
      tok.type === 'NOT'
    );
  }

  function parseOr() {
    let left = parseAnd();
    while (peek() && peek().type === 'OR') {
      consume();
      const right = parseAnd();
      if (!left) {
        left = right;
      } else if (right) {
        left = { type: 'OR', left, right };
      } else {
        warnings.push('Trailing OR operator ignored.');
      }
    }
    return left;
  }

  function parseAnd() {
    let left = parseNot();
    while (peek()) {
      const next = peek();
      if (next.type === 'AND') {
        consume();
        const right = parseNot();
        if (!left) {
          left = right;
        } else if (right) {
          left = { type: 'AND', left, right };
        } else {
          warnings.push('Trailing AND operator ignored.');
        }
      } else if (canStartPrimary(next)) {
        // Implicit AND between adjacent terms/groups/NOT expressions
        const right = parseNot();
        if (!left) {
          left = right;
        } else if (right) {
          left = { type: 'AND', left, right };
        }
      } else {
        break;
      }
    }
    return left;
  }

  function parseNot() {
    if (peek() && peek().type === 'NOT') {
      consume();
      const operand = parseNot();
      if (!operand) {
        warnings.push('Trailing NOT operator ignored.');
        return null;
      }
      return { type: 'NOT', operand };
    }
    return parseProximity();
  }

  function parseProximity() {
    let left = parsePrimary();
    while (peek() && peek().type === 'PROXIMITY') {
      const op = consume();
      const right = parsePrimary();
      if (left && right && isProximityLeaf(left) && isProximityLeaf(right)) {
        left = {
          type: 'PROXIMITY',
          ordered: op.ordered,
          distance: op.distance,
          left,
          right
        };
      } else {
        warnings.push(`Proximity operator ${op.value} requires two terms or phrases; treated as AND.`);
        if (left && right) {
          left = { type: 'AND', left, right };
        } else {
          left = left || right;
        }
      }
    }
    return left;
  }

  function parsePrimary() {
    const tok = peek();
    if (!tok) return null;

    if (tok.type === 'LPAREN') {
      consume();
      const expr = parseOr();
      if (peek() && peek().type === 'RPAREN') {
        consume();
      } else {
        warnings.push('Unclosed opening parenthesis; auto-closed at end of query.');
      }
      return expr;
    }

    if (tok.type === 'RPAREN') {
      consume();
      warnings.push('Unexpected closing parenthesis ignored.');
      return parsePrimary();
    }

    if (tok.type === 'TERM') {
      consume();
      return { type: 'TERM', value: tok.value };
    }

    if (tok.type === 'PHRASE') {
      consume();
      return { type: 'PHRASE', value: tok.value };
    }

    if (tok.type === 'FIELD') {
      consume();
      return { type: 'FIELD', field: tok.field, value: tok.value, isPhrase: tok.isPhrase };
    }

    if (tok.type === 'SCOPE') {
      consume();
      const inner = parsePrimary();
      return inner && { type: 'SCOPED', field: tok.field, inner };
    }

    // Stray binary operator at primary position
    consume();
    warnings.push(`Unexpected operator "${tok.value}" ignored.`);
    return parsePrimary();
  }

  const ast = parseOr();
  while (pos < tokens.length) {
    const stray = consume();
    warnings.push(`Ignored unexpected token "${stray.value}".`);
  }

  return { ast, warnings, empty: !ast };
}

function isProximityLeaf(node) {
  return node && (node.type === 'TERM' || node.type === 'PHRASE');
}

/**
 * Convert a wildcard pattern (*, ?, #) into a word-level RegExp.
 *   * -> 0 or more word characters
 *   ? -> exactly 1 word character
 *   # -> 0 or 1 word character (MIT Libraries variant spelling wildcard, e.g. colo#r)
 */
function wildcardToRegex(pattern) {
  const escaped = normalizeText(pattern).replace(/[.+^${}()|[\]\\]/g, '\\$&');
  const regexStr = escaped
    .replace(/\*/g, '[\\p{L}\\p{M}\\p{N}_-]*')
    .replace(/\?/g, '[\\p{L}\\p{M}\\p{N}_-]')
    .replace(/#/g, '[\\p{L}\\p{M}\\p{N}_-]?');
  return new RegExp(`^${regexStr}$`, 'u');
}

/** Lowercase and compose, so "é" matches however it was typed. */
function normalizeText(text) {
  return text.toLowerCase().normalize('NFC');
}

function extractWords(text) {
  if (typeof text !== 'string' || !text) return [];
  return normalizeText(text).match(/[\p{L}\p{M}\p{N}_-]+/gu) || [];
}

/** Words of a phrase, keeping wildcards. A "?" that ends a word is punctuation here, not a wildcard. */
function phraseWords(phrase) {
  return (normalizeText(phrase).match(/[\p{L}\p{M}\p{N}_*?#-]+/gu) || [])
    .map((w) => w.replace(/\?+$/, ''))
    .filter((w) => /[^-]/.test(w));
}

function isPlainTerm(word) {
  return /^[\p{L}\p{M}\p{N}_*?#-]+$/u.test(normalizeText(word)) && /[^-]/.test(word);
}

function matchTermInWords(pattern, words) {
  const hasWildcard = /[*?#]/.test(pattern);
  if (hasWildcard) {
    const re = wildcardToRegex(pattern);
    return words.some((w) => re.test(w));
  }
  const needle = normalizeText(pattern);
  // Match exact word or substring for convenience with hyphenated/compound terms
  return words.some((w) => w === needle || w.includes(needle));
}

function matchPhraseInWords(phrase, words) {
  return findLeafSpans({ type: 'PHRASE', value: phrase }, words).length > 0;
}

function findLeafSpans(node, words) {
  const spans = [];
  if (node.type === 'TERM') {
    const hasWildcard = /[*?#]/.test(node.value);
    const re = hasWildcard ? wildcardToRegex(node.value) : null;
    const needle = normalizeText(node.value);
    for (let i = 0; i < words.length; i += 1) {
      if (re ? re.test(words[i]) : words[i] === needle || words[i].includes(needle)) {
        spans.push({ start: i, end: i });
      }
    }
  } else if (node.type === 'PHRASE') {
    const parts = phraseWords(node.value);
    if (parts.length === 0) return spans;
    const regexes = parts.map((pw) => (/[*?#]/.test(pw) ? wildcardToRegex(pw) : null));
    for (let i = 0; i <= words.length - parts.length; i += 1) {
      let matched = true;
      for (let j = 0; j < parts.length; j += 1) {
        const re = regexes[j];
        if (re ? !re.test(words[i + j]) : words[i + j] !== parts[j]) {
          matched = false;
          break;
        }
      }
      if (matched) {
        spans.push({ start: i, end: i + parts.length - 1 });
      }
    }
  }
  return spans;
}

function matchProximity(node, words) {
  const leftSpans = findLeafSpans(node.left, words);
  const rightSpans = findLeafSpans(node.right, words);
  if (leftSpans.length === 0 || rightSpans.length === 0) return false;

  for (const l of leftSpans) {
    for (const r of rightSpans) {
      // Forward: left ends before right starts
      if (r.start > l.end) {
        const intervening = r.start - l.end - 1;
        if (intervening <= node.distance) return true;
      }
      // Reverse (only when unordered NEAR/n)
      if (!node.ordered && l.start > r.end) {
        const intervening = l.start - r.end - 1;
        if (intervening <= node.distance) return true;
      }
    }
  }
  return false;
}

function matchDateField(filterValue, recordDate) {
  if (!recordDate) return false;
  const parsedRecord = Date.parse(recordDate);
  if (Number.isNaN(parsedRecord)) return false;

  const opMatch = /^(>=|<=|>|<|=)?(.+)$/.exec(filterValue.trim());
  if (!opMatch) return false;
  const op = opMatch[1] || '=';
  const targetStr = opMatch[2].trim();

  // Exact prefix match for YYYY or YYYY-MM or YYYY-MM-DD when using '='
  if (op === '=' && typeof recordDate === 'string' && recordDate.startsWith(targetStr)) {
    return true;
  }

  // Compare at the precision that was typed: 2026 covers that whole year, 2026-12 that whole month.
  const target = targetStr.slice(0, 10);
  if (!/^\d{4}(-\d{2}(-\d{2})?)?$/.test(target)) return false;
  const isIso = typeof recordDate === 'string' && /^\d{4}-\d{2}/.test(recordDate);
  const record = (isIso ? recordDate : new Date(parsedRecord).toISOString()).slice(0, target.length);

  if (op === '>=') return record >= target;
  if (op === '<=') return record <= target;
  if (op === '>') return record > target;
  if (op === '<') return record < target;
  return record === target;
}

function normalizeNotebook(notebook) {
  const title = typeof notebook?.title === 'string' ? notebook.title : '';
  const sources = Array.isArray(notebook?.sources)
    ? notebook.sources.map((s) => (typeof s === 'string' ? s : `${s?.title || ''} ${s?.url || ''}`)).join(' ')
    : '';
  const notes = Array.isArray(notebook?.notes)
    ? notebook.notes.map((n) => (typeof n === 'string' ? n : `${n?.title || ''} ${n?.body || ''}`)).join(' ')
    : '';
  const summary = typeof notebook?.summary === 'string' ? notebook.summary : '';
  const tags = Array.isArray(notebook?.tags) ? notebook.tags.join(' ') : '';
  const combined = `${title} ${summary} ${notes} ${sources} ${tags}`;

  return {
    titleWords: extractWords(title),
    sourceWords: extractWords(sources),
    noteWords: extractWords(`${summary} ${notes}`),
    tagWords: extractWords(tags),
    allWords: extractWords(combined),
    nested: Boolean(notebook?.nested || (Array.isArray(notebook?.nestedBundles) && notebook.nestedBundles.length > 0)),
    date: notebook?.updatedAt || notebook?.createdAt || notebook?.date || ''
  };
}

function evalAst(node, norm) {
  if (!node) return true;

  switch (node.type) {
    case 'AND':
      return evalAst(node.left, norm) && evalAst(node.right, norm);
    case 'OR':
      return evalAst(node.left, norm) || evalAst(node.right, norm);
    case 'NOT':
      return !evalAst(node.operand, norm);
    case 'TERM':
      return matchTermInWords(node.value, norm.allWords);
    case 'PHRASE':
      return matchPhraseInWords(node.value, norm.allWords);
    case 'PROXIMITY':
      return matchProximity(node, norm.allWords);
    case 'SCOPED':
      return evalAst(node.inner, { ...norm, allWords: norm[`${node.field}Words`] });
    case 'FIELD': {
      if (node.field === 'nested') {
        const want = node.value.toLowerCase();
        if (want === 'true' || want === 'yes' || want === '1') return norm.nested;
        if (want === 'false' || want === 'no' || want === '0') return !norm.nested;
        return false;
      }
      if (node.field === 'date') {
        return matchDateField(node.value, norm.date);
      }
      const fieldWordsMap = {
        title: norm.titleWords,
        source: norm.sourceWords,
        note: norm.noteWords,
        tag: norm.tagWords
      };
      const targetWords = fieldWordsMap[node.field] || norm.allWords;
      return node.isPhrase
        ? matchPhraseInWords(node.value, targetWords)
        : matchTermInWords(node.value, targetWords);
    }
    default:
      return false;
  }
}

/**
 * Evaluate a single notebook object against a parsed AST or raw query string.
 */
export function matchesNotebook(notebook, queryOrParsed) {
  const parsed = typeof queryOrParsed === 'string' ? parseQuery(queryOrParsed) : queryOrParsed;
  if (!parsed || parsed.empty || !parsed.ast) return true;
  const norm = normalizeNotebook(notebook);
  return evalAst(parsed.ast, norm);
}

/**
 * Filter an array of notebooks using a MIT Libraries Boolean search query.
 * Returns { results, warnings, parsed }.
 */
export function filterNotebooks(notebooks, rawQuery) {
  const list = Array.isArray(notebooks) ? notebooks : [];
  const parsed = parseQuery(rawQuery);
  if (parsed.empty || !parsed.ast) {
    return { results: [...list], warnings: parsed.warnings, parsed };
  }
  const results = list.filter((nb) => matchesNotebook(nb, parsed));
  return { results, warnings: parsed.warnings, parsed };
}
