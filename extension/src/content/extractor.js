/**
 * Foliocask On-Demand Client-Side Extractor
 *
 * Strictly user-triggered: executes ONLY when the user clicks the Share button
 * after selecting notebook checkboxes. Zero background scraping, zero cookie/auth interception.
 */

import { DEFAULT_GATEWAY_ORIGIN, discoverNestedReferences } from '../core/matryoshka.js';

/**
 * Extract structured metadata, visible notes/snippets, and source links
 * from user-selected DOM rows in the active tab.
 */
export function extractSelectedNotebooks(rows, selectedIds, gatewayOrigin = DEFAULT_GATEWAY_ORIGIN) {
  const selected = selectedIds instanceof Set ? selectedIds : new Set(selectedIds || []);
  const extracted = [];

  for (const row of Array.isArray(rows) ? rows : []) {
    const nb = row?.notebook;
    if (!nb || !selected.has(nb.id)) continue;

    const el = row.element;
    const sources = [...(Array.isArray(nb.sources) ? nb.sources : [])];
    const notes = [...(Array.isArray(nb.notes) ? nb.notes : [])];

    if (el && typeof el.querySelectorAll === 'function') {
      // Collect any explicit anchor links inside the selected row/card
      const links = el.querySelectorAll('a[href]');
      const seenUrls = new Set(sources.map((s) => (typeof s === 'string' ? s : s.url)));
      for (const a of links) {
        const href = a.href || a.getAttribute('href') || '';
        if (!href || href === nb.url || seenUrls.has(href)) continue;
        seenUrls.add(href);
        sources.push({
          title: (a.textContent || href).replace(/\s+/g, ' ').trim().slice(0, 140),
          url: href,
          type: 'web'
        });
      }

      // Capture visible subtitle/description snippet if not already in summary
      const descEl = el.querySelector('p, .subtitle, .description, [data-testid*="summary"]');
      const snippet = descEl ? (descEl.textContent || '').replace(/\s+/g, ' ').trim() : '';
      if (snippet && snippet !== nb.title && snippet !== nb.summary && notes.length === 0) {
        notes.push({ title: 'Visible Excerpt', body: snippet.slice(0, 2000) });
      }
    }

    const record = {
      id: nb.id,
      title: nb.title,
      url: nb.url || '',
      capturedAt: new Date().toISOString(),
      summary: nb.summary || '',
      notes,
      sources
    };

    record.nestedBundles = discoverNestedReferences(record, gatewayOrigin);
    extracted.push(record);
  }

  return extracted;
}
