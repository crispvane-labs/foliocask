import test from 'node:test';
import assert from 'node:assert/strict';
import { parseQuery, filterNotebooks, matchesNotebook } from '../src/core/boolean-search.js';

const SAMPLE_NOTEBOOKS = [
  {
    id: 'nb-1',
    title: 'Artificial Intelligence Research',
    summary: 'Deep learning, neural networks, and alignment.',
    notes: [{ title: 'Safety', body: 'Evaluating intelligence benchmarks and color perception.' }],
    sources: [{ title: 'Attention Is All You Need', url: 'https://arxiv.org/abs/1706.03762' }],
    tags: ['ai', 'research'],
    nested: false,
    updatedAt: '2026-11-15'
  },
  {
    id: 'nb-2',
    title: 'Business Intelligence & Analytics',
    summary: 'Quarterly colour dashboards for women and woman founders.',
    notes: [{ title: 'KPIs', body: 'Revenue growth and executive summaries.' }],
    sources: [{ title: 'Q4 Report', url: 'https://example.com/q4' }],
    tags: ['business', 'analytics'],
    nested: true,
    updatedAt: '2026-12-20'
  },
  {
    id: 'nb-3',
    title: 'Education Policy & Curriculum',
    summary: 'Modern educational reforms and educator training.',
    notes: [{ title: 'Draft', body: 'Evaluating schools across Australia.' }],
    sources: [{ title: 'Education Review', url: 'https://example.com/edu' }],
    tags: ['policy'],
    nested: false,
    updatedAt: '2025-08-10'
  },
  {
    id: 'nb-4',
    title: 'Quantum Computing Notes',
    summary: 'Qubits, error correction, and cryptographic impact.',
    notes: [{ title: 'Hardware', body: 'Superconducting circuits.' }],
    sources: [{ title: 'Quantum Survey', url: 'https://example.com/quantum' }],
    tags: ['physics', 'research'],
    nested: true,
    updatedAt: '2026-12-26'
  }
];

test('empty or whitespace query returns all notebooks', () => {
  assert.equal(filterNotebooks(SAMPLE_NOTEBOOKS, '').results.length, 4);
  assert.equal(filterNotebooks(SAMPLE_NOTEBOOKS, '   ').results.length, 4);
});

test('basic keyword and implicit/explicit AND', () => {
  const single = filterNotebooks(SAMPLE_NOTEBOOKS, 'intelligence');
  assert.deepEqual(single.results.map((n) => n.id), ['nb-1', 'nb-2']);

  const explicitAnd = filterNotebooks(SAMPLE_NOTEBOOKS, 'intelligence AND research');
  assert.deepEqual(explicitAnd.results.map((n) => n.id), ['nb-1']);

  const implicitAnd = filterNotebooks(SAMPLE_NOTEBOOKS, 'intelligence analytics');
  assert.deepEqual(implicitAnd.results.map((n) => n.id), ['nb-2']);
});

test('OR operator and parentheses grouping precedence', () => {
  const orRes = filterNotebooks(SAMPLE_NOTEBOOKS, 'quantum OR policy');
  assert.deepEqual(orRes.results.map((n) => n.id), ['nb-3', 'nb-4']);

  const grouped = filterNotebooks(SAMPLE_NOTEBOOKS, '(artificial OR quantum) AND research');
  assert.deepEqual(grouped.results.map((n) => n.id), ['nb-1', 'nb-4']);
});

test('NOT, AND NOT, and shorthand - exclusion', () => {
  const notRes = filterNotebooks(SAMPLE_NOTEBOOKS, 'intelligence NOT business');
  assert.deepEqual(notRes.results.map((n) => n.id), ['nb-1']);

  const andNotRes = filterNotebooks(SAMPLE_NOTEBOOKS, 'intelligence AND NOT analytics');
  assert.deepEqual(andNotRes.results.map((n) => n.id), ['nb-1']);

  const dashRes = filterNotebooks(SAMPLE_NOTEBOOKS, 'intelligence -business');
  assert.deepEqual(dashRes.results.map((n) => n.id), ['nb-1']);

  const negatedGroup = filterNotebooks(SAMPLE_NOTEBOOKS, '-(intelligence OR quantum)');
  assert.deepEqual(negatedGroup.results.map((n) => n.id), ['nb-3']);
});

test('exact phrase searching with double quotes', () => {
  const exact = filterNotebooks(SAMPLE_NOTEBOOKS, '"neural networks"');
  assert.deepEqual(exact.results.map((n) => n.id), ['nb-1']);

  const wrongOrder = filterNotebooks(SAMPLE_NOTEBOOKS, '"networks neural"');
  assert.deepEqual(wrongOrder.results.map((n) => n.id), []);
});

test('truncation (*) and wildcards (? and #)', () => {
  const trunc = filterNotebooks(SAMPLE_NOTEBOOKS, 'educat*');
  assert.deepEqual(trunc.results.map((n) => n.id), ['nb-3']);

  const singleChar = filterNotebooks(SAMPLE_NOTEBOOKS, 'wom?n');
  assert.deepEqual(singleChar.results.map((n) => n.id), ['nb-2']);

  // # matches 0 or 1 character: colo#r matches both "color" (nb-1) and "colour" (nb-2)
  const optionalChar = filterNotebooks(SAMPLE_NOTEBOOKS, 'colo#r');
  assert.deepEqual(optionalChar.results.map((n) => n.id), ['nb-1', 'nb-2']);
});

test('proximity operators NEAR/n (unordered) and W/n (ordered)', () => {
  // nb-1 has: "deep learning neural networks" -> "deep" and "networks" have 2 intervening words
  const nearMatch = filterNotebooks(SAMPLE_NOTEBOOKS, 'networks NEAR/2 deep');
  assert.deepEqual(nearMatch.results.map((n) => n.id), ['nb-1']);

  const nearTooTight = filterNotebooks(SAMPLE_NOTEBOOKS, 'networks NEAR/1 deep');
  assert.deepEqual(nearTooTight.results.map((n) => n.id), []);

  // W/n enforces forward order only
  const wForward = filterNotebooks(SAMPLE_NOTEBOOKS, 'deep W/2 networks');
  assert.deepEqual(wForward.results.map((n) => n.id), ['nb-1']);

  const wReverse = filterNotebooks(SAMPLE_NOTEBOOKS, 'networks W/2 deep');
  assert.deepEqual(wReverse.results.map((n) => n.id), []);
});

test('structured field qualifiers (title, source, note, tag, nested, date)', () => {
  assert.deepEqual(
    filterNotebooks(SAMPLE_NOTEBOOKS, 'title:quantum').results.map((n) => n.id),
    ['nb-4']
  );

  assert.deepEqual(
    filterNotebooks(SAMPLE_NOTEBOOKS, 'title:"artificial intelligence"').results.map((n) => n.id),
    ['nb-1']
  );

  assert.deepEqual(
    filterNotebooks(SAMPLE_NOTEBOOKS, 'source:arxiv').results.map((n) => n.id),
    ['nb-1']
  );

  assert.deepEqual(
    filterNotebooks(SAMPLE_NOTEBOOKS, 'tag:research AND nested:true').results.map((n) => n.id),
    ['nb-4']
  );

  assert.deepEqual(
    filterNotebooks(SAMPLE_NOTEBOOKS, 'date:>=2026-12-01').results.map((n) => n.id),
    ['nb-2', 'nb-4']
  );

  assert.deepEqual(
    filterNotebooks(SAMPLE_NOTEBOOKS, 'date:<2026-01-01').results.map((n) => n.id),
    ['nb-3']
  );
});

test('malformed queries degrade gracefully with warnings and never throw', () => {
  const unclosedQuote = parseQuery('"artificial intelligence');
  assert.ok(unclosedQuote.warnings.length > 0);
  assert.equal(matchesNotebook(SAMPLE_NOTEBOOKS[0], unclosedQuote), true);

  const unclosedParen = parseQuery('(intelligence OR quantum');
  assert.ok(unclosedParen.warnings.length > 0);
  assert.deepEqual(
    filterNotebooks(SAMPLE_NOTEBOOKS, '(intelligence OR quantum').results.map((n) => n.id),
    ['nb-1', 'nb-2', 'nb-4']
  );

  const trailingOp = parseQuery('quantum AND');
  assert.ok(trailingOp.warnings.length > 0);
  assert.deepEqual(
    filterNotebooks(SAMPLE_NOTEBOOKS, 'quantum AND').results.map((n) => n.id),
    ['nb-4']
  );
});
