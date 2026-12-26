import test from 'node:test';
import assert from 'node:assert/strict';
import { HELP_TOPICS, filterHelpTopics } from '../src/ui/help-content.js';

test('Help topics are sorted alphabetically and exclude disallowed search-operator items', () => {
  const titles = HELP_TOPICS.map((t) => t.title);
  const sorted = [...titles].sort((a, b) => a.localeCompare(b));
  assert.deepEqual(titles, sorted);

  assert.equal(titles.includes('Insert Search Operator'), false);
  assert.equal(titles.includes('Search Operator & Command Reference'), false);
  assert.ok(titles.includes('About'));
  assert.ok(titles.includes('Features and Usage guide'));
  assert.ok(titles.includes('Legal & Licenses'));
  assert.ok(titles.includes('Privacy & Security'));
  assert.ok(titles.includes('Report a Concern'));
  assert.ok(titles.includes('Third Party Notices & Consent'));
});

test('filterHelpTopics filters topics case-insensitively', () => {
  assert.equal(filterHelpTopics('').length, HELP_TOPICS.length);
  const priv = filterHelpTopics('zero-pii');
  assert.equal(priv.length, 1);
  assert.equal(priv[0].id, 'privacy-and-security');
});
