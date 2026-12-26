/**
 * Foliocask Standardized Help Topics (Alphabetically Sorted Below Search Help)
 *
 * Strictly adheres to Master Blueprint Help Menu Standards:
 *   - Search Help fixed at top
 *   - Alphabetically sorted: About, Features and Usage guide, Legal & Licenses,
 *     Privacy & Security, Report a Concern, Third Party Notices & Consent
 */

export const HELP_TOPICS = [
  {
    id: 'about',
    title: 'About',
    body: 'Foliocask is a Chrome Manifest V3 extension and secure edge gateway for Matryoshka notebook nesting. Select multiple Google NotebookLM / Google Notebook search results and share them as a single expirable, revocable Public or Private link for reuse in new notebooks or AI prompts.'
  },
  {
    id: 'features-and-usage',
    title: 'Features and Usage guide',
    body: '1. Open NotebookLM or Google Notebook. 2. Filter notebooks using the top search bar (supports AND, OR, NOT/-, parentheses, "exact phrases", *, ?, #, NEAR/n, W/n, and title:/source:/tag:/date:). 3. Use Select All then uncheck unwanted rows, or check notebooks individually. 4. Click Share at the top right to create a Public (expirable or Never Expire) or Private (256-bit capability or E2EE) link. 5. Manage or delete links anytime via the Links Management Webpage (/manage).'
  },
  {
    id: 'legal-and-licenses',
    title: 'Legal & Licenses',
    body: 'Foliocask source code is licensed under the MIT License. Foliocask is an independent tool and is not affiliated with, endorsed by, or sponsored by Alphabet Inc. or Google LLC. Nothing in these terms excludes non-excludable consumer guarantees under the Australian Consumer Law.'
  },
  {
    id: 'privacy-and-security',
    title: 'Privacy & Security',
    body: 'Foliocask is zero-account and zero-PII by design. No background scraping occurs; notebook content is read strictly on-demand when you click Share. A local pre-share scanner warns of potential secrets or PII before publishing. Your Owner Token is generated locally and stored only as a SHA-256 hash on the gateway.'
  },
  {
    id: 'report-a-concern',
    title: 'Report a Concern',
    body: 'To report a security vulnerability, privacy concern, or bug, visit our support and security disclosure pages on crispvanelabs.com or open a private vulnerability report in the project repository.'
  },
  {
    id: 'third-party-notices',
    title: 'Third Party Notices & Consent',
    body: 'Foliocask uses standard browser WebCrypto and Chrome Extension Manifest V3 APIs with zero third-party tracking scripts or ad networks. Publishing a bundle link requires your explicit opt-in consent before any selected notebook data is sent to your configured gateway.'
  }
];

/**
 * Filter Help topics by a search query string (case-insensitive substring match).
 */
export function filterHelpTopics(query) {
  const q = typeof query === 'string' ? query.trim().toLowerCase() : '';
  if (!q) return [...HELP_TOPICS];
  return HELP_TOPICS.filter(
    (t) => t.title.toLowerCase().includes(q) || t.body.toLowerCase().includes(q)
  );
}
