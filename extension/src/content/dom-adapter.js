/**
 * Foliocask Resilient DOM Adapter & Selection State Logic
 *
 * Pure helpers (100% unit-testable in Node) + resilient DOM discovery for
 * Google NotebookLM (notebooklm.google.com) and Google Notebook (notebook.google.com).
 */

/**
 * Read the ?q= search query parameter from a URL string.
 */
export function readQueryFromUrl(urlString) {
  try {
    const parsed = new URL(urlString);
    return (parsed.searchParams.get('q') || '').trim();
  } catch {
    return '';
  }
}

/**
 * Return an updated URL string with ?q= synchronized (removed when empty).
 */
export function buildUrlWithQuery(urlString, query) {
  try {
    const parsed = new URL(urlString);
    const trimmed = typeof query === 'string' ? query.trim() : '';
    if (trimmed) {
      parsed.searchParams.set('q', trimmed);
    } else {
      parsed.searchParams.delete('q');
    }
    return parsed.toString();
  } catch {
    return urlString;
  }
}

/**
 * Compute master Select-All state for currently visible notebooks.
 * Supports "Select All, then uncheck unwanted" and direct individual selection.
 */
export function computeSelectionState(visibleIds, selectedSet) {
  const visible = Array.isArray(visibleIds) ? visibleIds : [];
  const selected = selectedSet instanceof Set ? selectedSet : new Set(selectedSet || []);

  if (visible.length === 0) {
    return {
      visibleCount: 0,
      selectedVisibleCount: 0,
      totalSelectedCount: selected.size,
      allVisibleSelected: false,
      indeterminate: false
    };
  }

  let selectedVisibleCount = 0;
  for (const id of visible) {
    if (selected.has(id)) {
      selectedVisibleCount += 1;
    }
  }

  return {
    visibleCount: visible.length,
    selectedVisibleCount,
    totalSelectedCount: selected.size,
    allVisibleSelected: selectedVisibleCount === visible.length,
    indeterminate: selectedVisibleCount > 0 && selectedVisibleCount < visible.length
  };
}

/**
 * Toggle "Select All" across currently visible notebook IDs.
 * Returns a new Set without mutating the input Set.
 */
export function toggleSelectAllVisible(visibleIds, selectedSet, forceChecked) {
  const next = new Set(selectedSet instanceof Set ? selectedSet : selectedSet || []);
  const visible = Array.isArray(visibleIds) ? visibleIds : [];
  const current = computeSelectionState(visible, next);
  const shouldSelect = typeof forceChecked === 'boolean' ? forceChecked : !current.allVisibleSelected;

  for (const id of visible) {
    if (shouldSelect) {
      next.add(id);
    } else {
      next.delete(id);
    }
  }
  return next;
}

/**
 * Generate a deterministic stable ID from a URL or title when a DOM node lacks data-notebook-id.
 */
export function deriveNotebookId(href, title, fallbackIndex = 0) {
  if (typeof href === 'string' && href.trim()) {
    const match = /\/notebook\/([A-Za-z0-9_-]+)/.exec(href);
    if (match) return `nb_${match[1]}`;
  }
  const slug = String(title || '')
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, '-')
    .replace(/^-+|-+$/g, '')
    .slice(0, 40);
  return `nb_${slug || 'item'}_${fallbackIndex}`;
}

/**
 * Normalize a raw discovered DOM record into the canonical notebook shape
 * consumed by boolean-search.js and selection state.
 */
export function normalizeDiscoveredNotebook(raw, index = 0) {
  const title = String(raw?.title || '').replace(/\s+/g, ' ').trim() || `Untitled Notebook ${index + 1}`;
  const url = typeof raw?.url === 'string' ? raw.url.trim() : '';
  const id = raw?.id ? String(raw.id).trim() : deriveNotebookId(url, title, index);
  const summary = String(raw?.summary || '').replace(/\s+/g, ' ').trim();
  const updatedAt = typeof raw?.updatedAt === 'string' ? raw.updatedAt.trim() : '';
  const sources = Array.isArray(raw?.sources) ? raw.sources : [];
  const notes = Array.isArray(raw?.notes) ? raw.notes : [];
  const tags = Array.isArray(raw?.tags) ? raw.tags : [];
  const nested = Boolean(raw?.nested);

  return { id, title, url, summary, updatedAt, sources, notes, tags, nested };
}

/**
 * Paginate an array of items so at most pageSize (default 8) items are shown at once.
 */
export function paginateItems(items, requestedPage = 1, pageSize = 8) {
  const list = Array.isArray(items) ? items : [];
  const safeSize = Math.max(1, Number.parseInt(pageSize, 10) || 8);
  const totalItems = list.length;
  const totalPages = Math.max(1, Math.ceil(totalItems / safeSize));
  const rawPage = Number.parseInt(requestedPage, 10);
  const page = Math.min(totalPages, Math.max(1, Number.isFinite(rawPage) ? rawPage : 1));

  const startOffset = (page - 1) * safeSize;
  const pageItems = list.slice(startOffset, startOffset + safeSize);

  return {
    pageItems,
    page,
    pageSize: safeSize,
    totalPages,
    totalItems,
    startIndex: totalItems === 0 ? 0 : startOffset + 1,
    endIndex: startOffset + pageItems.length,
    hasPrev: page > 1,
    hasNext: page < totalPages
  };
}

/**
 * Deduplicate discovered notebook records by ID (preserving first occurrence order).
 */
export function deduplicateNotebooks(items) {
  const seen = new Set();
  const out = [];
  for (const item of items || []) {
    if (!item || !item.id || seen.has(item.id)) continue;
    seen.add(item.id);
    out.push(item);
  }
  return out;
}

/**
 * Resilient multi-strategy DOM discovery on live NotebookLM / Google Notebook pages.
 * Returns an array of { element, notebook } pairs.
 */
export function discoverNotebookRows(rootDoc) {
  if (!rootDoc || typeof rootDoc.querySelectorAll !== 'function') {
    return [];
  }

  const candidateSelectors = [
    '[data-notebook-id]',
    'project-button',
    'a[href*="/notebook/"]',
    'tr[role="row"]',
    '[role="listitem"]',
    'mat-card'
  ];

  const matchedElements = new Set();
  const discovered = [];

  for (const selector of candidateSelectors) {
    const nodes = rootDoc.querySelectorAll(selector);
    for (const el of nodes) {
      if (!el || el.closest('#foliocask-root')) continue;
      // Avoid selecting nested child inside an already-matched row
      let parentAlreadyMatched = false;
      for (const existing of matchedElements) {
        if (existing.contains(el) || el.contains(existing)) {
          parentAlreadyMatched = true;
          break;
        }
      }
      if (parentAlreadyMatched) continue;

      const linkEl = el.matches('a[href]') ? el : el.querySelector('a[href*="/notebook/"], a[href]');
      const href = linkEl ? linkEl.getAttribute('href') || '' : '';
      const headingEl = el.querySelector('h1, h2, h3, h4, [role="heading"], .project-button-title, .title');
      const rawTitle = (headingEl ? headingEl.textContent : el.textContent) || '';
      const cleanTitle = rawTitle.replace(/\s+/g, ' ').trim();

      // Skip navigation chrome or empty containers
      if (!cleanTitle || cleanTitle.length < 2) continue;
      if (!href && !el.hasAttribute('data-notebook-id') && el.tagName.toLowerCase() !== 'project-button') {
        continue;
      }

      const explicitId = el.getAttribute('data-notebook-id') || '';
      const absoluteUrl = href
        ? new URL(href, rootDoc.location?.href || 'https://notebooklm.google.com/').toString()
        : '';

      const notebook = normalizeDiscoveredNotebook(
        {
          id: explicitId,
          title: cleanTitle.slice(0, 180),
          url: absoluteUrl,
          summary: (el.getAttribute('aria-label') || '').trim(),
          updatedAt: (el.querySelector('time')?.getAttribute('datetime') || '').trim()
        },
        discovered.length
      );

      matchedElements.add(el);
      discovered.push({ element: el, notebook });
    }
  }

  return discovered;
}
