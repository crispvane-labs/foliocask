/**
 * Foliocask MV3 Content Script
 *
 * Injects:
 *   1. Shadow-DOM-isolated accessible monochrome top toolbar with:
 *      - MIT Libraries Boolean search bar (synced with ?q= URL parameter)
 *      - Master "Select All" toggle (Select All -> uncheck unwanted rows)
 *      - Top-right "Share" button with live selected count
 *      - One-click "Side Panel" resilient fallback button
 *   2. Left-side 24x24px high-contrast checkboxes on every visible notebook row/card
 */

(async function initFoliocaskContentScript() {
  if (window.__FOLIOCASK_INITIALIZED__) return;
  window.__FOLIOCASK_INITIALIZED__ = true;

  const [{ filterNotebooks }, adapter, { extractSelectedNotebooks }, { openShareModal }] =
    await Promise.all([
      import(chrome.runtime.getURL('src/core/boolean-search.js')),
      import(chrome.runtime.getURL('src/content/dom-adapter.js')),
      import(chrome.runtime.getURL('src/content/extractor.js')),
      import(chrome.runtime.getURL('src/ui/share-modal.js'))
    ]);

  const {
    readQueryFromUrl,
    buildUrlWithQuery,
    computeSelectionState,
    toggleSelectAllVisible,
    discoverNotebookRows
  } = adapter;

  const state = {
    query: readQueryFromUrl(window.location.href),
    rows: [], // [{ element, notebook, checkboxEl }]
    visibleIds: [],
    selectedIds: new Set(),
    theme: 'auto',
    warnings: []
  };

  // Load persisted theme preference (Light / Dark / Auto)
  try {
    const stored = await chrome.storage.local.get(['fcTheme']);
    if (stored.fcTheme === 'light' || stored.fcTheme === 'dark' || stored.fcTheme === 'auto') {
      state.theme = stored.fcTheme;
    }
  } catch {
    // Fallback cleanly to auto
  }

  // Create Shadow DOM host for the top toolbar
  const host = document.createElement('div');
  host.id = 'foliocask-root';
  host.style.cssText = 'position:sticky;top:0;z-index:2147483640;width:100%;display:block;';
  const shadow = host.attachShadow({ mode: 'open' });

  const themeLink = document.createElement('link');
  themeLink.rel = 'stylesheet';
  themeLink.href = chrome.runtime.getURL('src/ui/theme.css');

  const localStyle = document.createElement('style');
  localStyle.textContent = `
    .fc-bar {
      display: flex;
      flex-wrap: wrap;
      align-items: center;
      justify-content: space-between;
      gap: 10px;
      padding: 10px 16px;
      border-bottom: 2px solid var(--fc-border);
      box-sizing: border-box;
    }
    .fc-left {
      display: flex;
      align-items: center;
      gap: 10px;
      flex: 1 1 320px;
      min-width: 240px;
    }
    .fc-brand {
      font-weight: 800;
      font-size: 14px;
      letter-spacing: 0.02em;
      white-space: nowrap;
    }
    .fc-search {
      flex: 1 1 220px;
      min-width: 180px;
    }
    .fc-meta {
      font-size: 12px;
      font-weight: 600;
      white-space: nowrap;
    }
    .fc-actions {
      display: flex;
      align-items: center;
      gap: 8px;
      flex-wrap: wrap;
    }
    .fc-select-all-label {
      display: inline-flex;
      align-items: center;
      gap: 6px;
      font-size: 13px;
      font-weight: 600;
      cursor: pointer;
      user-select: none;
    }
    .fc-warning {
      width: 100%;
      font-size: 12px;
      font-weight: 600;
      padding-top: 4px;
    }
    .fc-preview-banner {
      width: 100%;
      padding: 10px 12px;
      margin-top: 6px;
      border: 2px solid var(--fc-border);
      border-radius: 8px;
      font-size: 13px;
    }
  `;

  const bar = document.createElement('div');
  bar.className = 'fc-surface fc-bar';
  bar.setAttribute('data-theme', state.theme);
  bar.setAttribute('role', 'region');
  bar.setAttribute('aria-label', 'Foliocask Notebook Search and Selection Bar');

  bar.innerHTML = `
    <div class="fc-left">
      <span class="fc-brand fc-text">Foliocask</span>
      <label class="fc-select-all-label fc-text">
        <input type="checkbox" class="fc-checkbox" id="fc-select-all" aria-label="Select all matching notebooks" />
        <span>Select All</span>
      </label>
      <input
        type="search"
        id="fc-search-input"
        class="fc-input fc-search"
        placeholder='Search notebooks (AND, OR, NOT, -term, "phrase", *, ?, NEAR/3)...'
        aria-label="Boolean notebook search"
      />
      <span id="fc-match-count" class="fc-meta fc-text" aria-live="polite">0 notebooks</span>
    </div>
    <div class="fc-actions">
      <button type="button" id="fc-sidepanel-btn" class="fc-btn" aria-pressed="false">Side Panel</button>
      <button type="button" id="fc-share-btn" class="fc-btn" aria-pressed="false">Share (0)</button>
    </div>
    <div id="fc-warning" class="fc-warning fc-text" hidden></div>
    <div id="fc-preview-banner" class="fc-preview-banner fc-surface" hidden></div>
  `;

  shadow.append(themeLink, localStyle, bar);

  const searchInput = shadow.getElementById('fc-search-input');
  const selectAllCheckbox = shadow.getElementById('fc-select-all');
  const matchCountEl = shadow.getElementById('fc-match-count');
  const sidePanelBtn = shadow.getElementById('fc-sidepanel-btn');
  const shareBtn = shadow.getElementById('fc-share-btn');
  const warningEl = shadow.getElementById('fc-warning');
  const previewBannerEl = shadow.getElementById('fc-preview-banner');

  searchInput.value = state.query;

  // Inject minimal page-level style for left-side row checkboxes
  const pageCheckboxStyle = document.createElement('style');
  pageCheckboxStyle.id = 'foliocask-row-checkbox-style';
  pageCheckboxStyle.textContent = `
    .fc-row-checkbox-wrap {
      display: inline-flex !important;
      align-items: center !important;
      justify-content: center !important;
      margin-right: 10px !important;
      vertical-align: middle !important;
      z-index: 10 !important;
    }
    .fc-row-checkbox {
      width: 24px !important;
      height: 24px !important;
      min-width: 24px !important;
      min-height: 24px !important;
      cursor: pointer !important;
      accent-color: #000000 !important;
    }
    .fc-row-hidden {
      display: none !important;
    }
  `;
  (document.head || document.documentElement).appendChild(pageCheckboxStyle);

  function mountToolbar() {
    if (!document.body) return;
    if (!document.getElementById('foliocask-root')) {
      document.body.prepend(host);
    }
  }

  function ensureRowCheckbox(element, notebook) {
    let wrap = element.querySelector(':scope > .fc-row-checkbox-wrap');
    if (wrap) {
      const existingInput = wrap.querySelector('input.fc-row-checkbox');
      if (existingInput) {
        existingInput.dataset.notebookId = notebook.id;
        existingInput.setAttribute('aria-label', `Select notebook: ${notebook.title}`);
        return existingInput;
      }
    }

    wrap = document.createElement('span');
    wrap.className = 'fc-row-checkbox-wrap';

    const cb = document.createElement('input');
    cb.type = 'checkbox';
    cb.className = 'fc-row-checkbox';
    cb.dataset.notebookId = notebook.id;
    cb.setAttribute('aria-label', `Select notebook: ${notebook.title}`);

    // Prevent clicking the checkbox from navigating into the notebook
    const stopNav = (evt) => {
      evt.stopPropagation();
    };
    wrap.addEventListener('click', stopNav);
    wrap.addEventListener('mousedown', stopNav);

    cb.addEventListener('change', (evt) => {
      evt.stopPropagation();
      if (cb.checked) {
        // Read the ID now: the page reuses row elements for other notebooks.
        state.selectedIds.add(cb.dataset.notebookId);
      } else {
        state.selectedIds.delete(cb.dataset.notebookId);
      }
      renderUiState();
      syncSessionState();
    });

    wrap.appendChild(cb);
    element.prepend(wrap);
    return cb;
  }

  function scanAndFilter() {
    mountToolbar();
    const discovered = discoverNotebookRows(document);
    state.rows = discovered.map(({ element, notebook }) => {
      const checkboxEl = ensureRowCheckbox(element, notebook);
      return { element, notebook, checkboxEl };
    });

    const notebooks = state.rows.map((r) => r.notebook);
    const { results, warnings } = filterNotebooks(notebooks, state.query);
    const visibleSet = new Set(results.map((n) => n.id));
    state.visibleIds = results.map((n) => n.id);
    state.warnings = warnings;

    for (const row of state.rows) {
      const isVisible = visibleSet.has(row.notebook.id);
      row.element.classList.toggle('fc-row-hidden', !isVisible);
      row.checkboxEl.checked = state.selectedIds.has(row.notebook.id);
    }

    renderUiState();
    syncSessionState();
  }

  function renderUiState() {
    const sel = computeSelectionState(state.visibleIds, state.selectedIds);
    selectAllCheckbox.checked = sel.allVisibleSelected;
    selectAllCheckbox.indeterminate = sel.indeterminate;

    matchCountEl.textContent = `${sel.visibleCount} of ${state.rows.length} notebooks`;
    shareBtn.textContent = `Share (${sel.totalSelectedCount})`;
    shareBtn.setAttribute('aria-pressed', sel.totalSelectedCount > 0 ? 'true' : 'false');

    if (state.warnings.length > 0) {
      warningEl.hidden = false;
      warningEl.textContent = `Search note: ${state.warnings[0]}`;
    } else {
      warningEl.hidden = true;
      warningEl.textContent = '';
    }
  }

  function syncSessionState() {
    try {
      chrome.runtime.sendMessage({
        type: 'SYNC_TAB_NOTEBOOKS',
        payload: {
          query: state.query,
          notebooks: state.rows.map((r) => r.notebook),
          visibleIds: state.visibleIds,
          selectedIds: Array.from(state.selectedIds)
        }
      });
    } catch {
      // Service worker may be waking up
    }
  }

  // Event handlers
  searchInput.addEventListener('input', () => {
    state.query = searchInput.value;
    const nextUrl = buildUrlWithQuery(window.location.href, state.query);
    if (nextUrl !== window.location.href) {
      window.history.replaceState(null, '', nextUrl);
    }
    scanAndFilter();
  });

  selectAllCheckbox.addEventListener('change', () => {
    state.selectedIds = toggleSelectAllVisible(
      state.visibleIds,
      state.selectedIds,
      selectAllCheckbox.checked
    );
    for (const row of state.rows) {
      row.checkboxEl.checked = state.selectedIds.has(row.notebook.id);
    }
    renderUiState();
    syncSessionState();
  });

  sidePanelBtn.addEventListener('click', () => {
    sidePanelBtn.setAttribute('aria-pressed', 'true');
    chrome.runtime.sendMessage({ type: 'OPEN_SIDE_PANEL' });
  });

  shareBtn.addEventListener('click', async () => {
    const selected = extractSelectedNotebooks(state.rows, state.selectedIds);

    if (selected.length === 0) {
      previewBannerEl.hidden = false;
      previewBannerEl.textContent = 'Select at least one notebook checkbox on the left (or click Select All) before clicking Share.';
      return;
    }

    previewBannerEl.hidden = true;
    await openShareModal({
      shadowRoot: shadow,
      theme: state.theme,
      notebooks: selected
    });
  });

  // Listen for selection/query updates coming from the Side Panel fallback
  chrome.runtime.onMessage.addListener((msg, _sender, sendResponse) => {
    if (!msg || !msg.type) return;
    if (msg.type === 'APPLY_SIDEPANEL_STATE' && msg.payload) {
      if (typeof msg.payload.query === 'string') {
        state.query = msg.payload.query;
        searchInput.value = state.query;
      }
      if (Array.isArray(msg.payload.selectedIds)) {
        state.selectedIds = new Set(msg.payload.selectedIds);
      }
      scanAndFilter();
      sendResponse({ ok: true });
    } else if (msg.type === 'OPEN_SHARE_MODAL') {
      shareBtn.click();
      sendResponse({ ok: true });
    } else if (msg.type === 'GET_PAGE_STATE') {
      scanAndFilter();
      sendResponse({
        query: state.query,
        notebooks: state.rows.map((r) => r.notebook),
        visibleIds: state.visibleIds,
        selectedIds: Array.from(state.selectedIds)
      });
    }
  });

  // Debounced MutationObserver to handle dynamic SPA rendering on NotebookLM
  let debounceTimer = null;
  const observer = new MutationObserver(() => {
    clearTimeout(debounceTimer);
    debounceTimer = setTimeout(scanAndFilter, 250);
  });

  if (document.body) {
    scanAndFilter();
    observer.observe(document.body, { childList: true, subtree: true });
  } else {
    window.addEventListener('DOMContentLoaded', () => {
      scanAndFilter();
      observer.observe(document.body, { childList: true, subtree: true });
    });
  }
})();
