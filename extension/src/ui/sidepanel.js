import { filterNotebooks } from '../core/boolean-search.js';
import { computeSelectionState, toggleSelectAllVisible } from '../content/dom-adapter.js';

const searchInput = document.getElementById('sp-search-input');
const selectAllEl = document.getElementById('sp-select-all');
const countEl = document.getElementById('sp-count');
const listEl = document.getElementById('sp-list');
const emptyEl = document.getElementById('sp-empty');
const statusEl = document.getElementById('sp-status');
const shareBtn = document.getElementById('sp-share-btn');
const optionsBtn = document.getElementById('sp-options-btn');

optionsBtn?.addEventListener('click', () => {
  chrome.runtime.openOptionsPage();
});

const state = {
  tabId: null,
  query: '',
  notebooks: [],
  visibleIds: [],
  selectedIds: new Set()
};

function render() {
  const { results } = filterNotebooks(state.notebooks, state.query);
  state.visibleIds = results.map((n) => n.id);
  const sel = computeSelectionState(state.visibleIds, state.selectedIds);

  selectAllEl.checked = sel.allVisibleSelected;
  selectAllEl.indeterminate = sel.indeterminate;
  countEl.textContent = `${sel.visibleCount} of ${state.notebooks.length} notebooks`;
  shareBtn.textContent = `Share (${sel.totalSelectedCount})`;
  shareBtn.setAttribute('aria-pressed', sel.totalSelectedCount > 0 ? 'true' : 'false');

  listEl.innerHTML = '';
  if (state.notebooks.length === 0) {
    emptyEl.hidden = false;
    return;
  }
  emptyEl.hidden = true;

  for (const nb of results) {
    const li = document.createElement('li');
    li.className = 'fc-list-item';

    const cb = document.createElement('input');
    cb.type = 'checkbox';
    cb.className = 'fc-checkbox';
    cb.checked = state.selectedIds.has(nb.id);
    cb.setAttribute('aria-label', `Select notebook: ${nb.title}`);
    cb.addEventListener('change', () => {
      if (cb.checked) state.selectedIds.add(nb.id);
      else state.selectedIds.delete(nb.id);
      render();
      pushStateToActiveTab();
    });

    const span = document.createElement('span');
    span.className = 'fc-text';
    span.style.fontWeight = '600';
    span.style.fontSize = '13px';
    span.textContent = nb.title;

    li.append(cb, span);
    listEl.appendChild(li);
  }
}

async function pushStateToActiveTab() {
  if (!state.tabId) return;
  try {
    await chrome.tabs.sendMessage(state.tabId, {
      type: 'APPLY_SIDEPANEL_STATE',
      payload: {
        query: state.query,
        selectedIds: Array.from(state.selectedIds)
      }
    });
  } catch {
    // Active tab may not be a NotebookLM page
  }
}

async function loadActiveTabState() {
  try {
    const res = await chrome.runtime.sendMessage({ type: 'GET_ACTIVE_TAB_STATE' });
    state.tabId = res?.tabId || null;
    if (res?.state) {
      state.query = res.state.query || '';
      state.notebooks = Array.isArray(res.state.notebooks) ? res.state.notebooks : [];
      state.selectedIds = new Set(res.state.selectedIds || []);
      searchInput.value = state.query;
    }
  } catch {
    // Fallback to empty state
  }
  render();
}

searchInput.addEventListener('input', () => {
  state.query = searchInput.value;
  render();
  pushStateToActiveTab();
});

selectAllEl.addEventListener('change', () => {
  state.selectedIds = toggleSelectAllVisible(state.visibleIds, state.selectedIds, selectAllEl.checked);
  render();
  pushStateToActiveTab();
});

shareBtn.addEventListener('click', () => {
  const chosen = state.notebooks.filter((n) => state.selectedIds.has(n.id)).map((n) => n.title);
  statusEl.hidden = false;
  if (chosen.length === 0) {
    statusEl.textContent = 'Select at least one notebook before clicking Share.';
  } else {
    statusEl.textContent = `Ready to bundle ${chosen.length} notebook(s): ${chosen.join(' | ')}`;
  }
});

loadActiveTabState();
