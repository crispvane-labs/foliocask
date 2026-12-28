import { filterNotebooks } from '../core/boolean-search.js';
import {
  computeSelectionState,
  toggleSelectAllVisible,
  paginateItems
} from '../content/dom-adapter.js';

const PAGE_SIZE = 8;

const searchInput = document.getElementById('sp-search-input');
const selectAllEl = document.getElementById('sp-select-all');
const countEl = document.getElementById('sp-count');
const listEl = document.getElementById('sp-list');
const paginationEl = document.getElementById('sp-pagination');
const prevBtn = document.getElementById('sp-prev-btn');
const nextBtn = document.getElementById('sp-next-btn');
const pageInfoEl = document.getElementById('sp-page-info');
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
  selectedIds: new Set(),
  page: 1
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
    paginationEl.hidden = true;
    return;
  }
  emptyEl.hidden = true;

  const paged = paginateItems(results, state.page, PAGE_SIZE);
  state.page = paged.page;

  paginationEl.hidden = paged.totalItems === 0;
  prevBtn.disabled = !paged.hasPrev;
  nextBtn.disabled = !paged.hasNext;
  pageInfoEl.textContent = `Page ${paged.page} of ${paged.totalPages} (${paged.startIndex}–${paged.endIndex} of ${paged.totalItems})`;

  for (const nb of paged.pageItems) {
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

async function applySavedTheme() {
  const { fcTheme } = await chrome.storage.local.get(['fcTheme']);
  document.documentElement.setAttribute('data-theme', fcTheme || 'auto');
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
  state.page = 1;
  render();
  pushStateToActiveTab();
});

prevBtn.addEventListener('click', () => {
  if (state.page > 1) {
    state.page -= 1;
    render();
  }
});

nextBtn.addEventListener('click', () => {
  state.page += 1;
  render();
});

selectAllEl.addEventListener('change', () => {
  state.selectedIds = toggleSelectAllVisible(state.visibleIds, state.selectedIds, selectAllEl.checked);
  render();
  pushStateToActiveTab();
});

shareBtn.addEventListener('click', async () => {
  statusEl.hidden = false;
  if (state.selectedIds.size === 0) {
    statusEl.textContent = 'Select at least one notebook before clicking Share.';
    return;
  }
  try {
    await chrome.tabs.sendMessage(state.tabId, { type: 'OPEN_SHARE_MODAL' });
    statusEl.textContent = 'Continue in the share window on the notebook page.';
  } catch {
    statusEl.textContent = 'Could not reach the notebook page. Reload it and try again.';
  }
});

applySavedTheme();
loadActiveTabState();
