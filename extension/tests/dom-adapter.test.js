import test from 'node:test';
import assert from 'node:assert/strict';
import {
  readQueryFromUrl,
  buildUrlWithQuery,
  computeSelectionState,
  toggleSelectAllVisible,
  deriveNotebookId,
  normalizeDiscoveredNotebook,
  deduplicateNotebooks
} from '../src/content/dom-adapter.js';

test('readQueryFromUrl and buildUrlWithQuery sync ?q= cleanly', () => {
  assert.equal(
    readQueryFromUrl('https://notebook.google.com/search?q=intelligence'),
    'intelligence'
  );
  assert.equal(readQueryFromUrl('https://notebooklm.google.com/'), '');

  const updated = buildUrlWithQuery('https://notebooklm.google.com/', 'intelligence AND -draft');
  assert.equal(readQueryFromUrl(updated), 'intelligence AND -draft');

  const cleared = buildUrlWithQuery(updated, '   ');
  assert.equal(cleared, 'https://notebooklm.google.com/');
});

test('Select All then uncheck unwanted workflow computes accurate states', () => {
  const visible = ['nb_1', 'nb_2', 'nb_3'];

  // Initially nothing selected
  let selected = new Set();
  assert.deepEqual(computeSelectionState(visible, selected), {
    visibleCount: 3,
    selectedVisibleCount: 0,
    totalSelectedCount: 0,
    allVisibleSelected: false,
    indeterminate: false
  });

  // User clicks Select All
  selected = toggleSelectAllVisible(visible, selected, true);
  assert.deepEqual(computeSelectionState(visible, selected), {
    visibleCount: 3,
    selectedVisibleCount: 3,
    totalSelectedCount: 3,
    allVisibleSelected: true,
    indeterminate: false
  });

  // User unchecks one unwanted notebook (nb_2)
  selected.delete('nb_2');
  assert.deepEqual(computeSelectionState(visible, selected), {
    visibleCount: 3,
    selectedVisibleCount: 2,
    totalSelectedCount: 2,
    allVisibleSelected: false,
    indeterminate: true
  });

  // Clicking Select All again deselects remaining visible when forced false
  selected = toggleSelectAllVisible(visible, selected, false);
  assert.equal(selected.size, 0);
});

test('Select All preserves off-filter selections when narrowing search', () => {
  const initialSelected = new Set(['nb_hidden']);
  const afterSelectVisible = toggleSelectAllVisible(['nb_1', 'nb_2'], initialSelected, true);
  assert.deepEqual(Array.from(afterSelectVisible).sort(), ['nb_1', 'nb_2', 'nb_hidden']);

  const state = computeSelectionState(['nb_1', 'nb_2'], afterSelectVisible);
  assert.equal(state.allVisibleSelected, true);
  assert.equal(state.selectedVisibleCount, 2);
  assert.equal(state.totalSelectedCount, 3);
});

test('deriveNotebookId, normalizeDiscoveredNotebook, and deduplicateNotebooks', () => {
  assert.equal(
    deriveNotebookId('https://notebooklm.google.com/notebook/abc-123_XYZ', 'AI Notes'),
    'nb_abc-123_XYZ'
  );
  assert.equal(deriveNotebookId('', 'My Intelligence Notebook!', 2), 'nb_my-intelligence-notebook_2');

  const n1 = normalizeDiscoveredNotebook({
    title: '  Intelligence   Brief ',
    url: 'https://notebooklm.google.com/notebook/n1'
  });
  const dup = normalizeDiscoveredNotebook({
    title: 'Duplicate',
    url: 'https://notebooklm.google.com/notebook/n1'
  });
  const n2 = normalizeDiscoveredNotebook({
    title: 'Quantum Notes',
    url: 'https://notebooklm.google.com/notebook/n2'
  });

  const deduped = deduplicateNotebooks([n1, dup, n2]);
  assert.equal(deduped.length, 2);
  assert.equal(deduped[0].title, 'Intelligence Brief');
  assert.equal(deduped[1].id, 'nb_n2');
});
