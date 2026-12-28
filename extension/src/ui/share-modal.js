/**
 * Foliocask Accessible Monochrome Share Modal (Shadow DOM)
 *
 * Features:
 *   - Prominent first-time Chrome Web Store opt-in consent disclosure
 *   - Client-side PII/Secret scanner warning + one-click redaction toggle
 *   - Public vs. Private (Google Photos-style 256-bit) visibility selector
 *   - API-key-style expiry presets (1h, 24h, 7d, 30d, Custom, Never expire)
 *   - Optional Private Max-Read Cap & Optional AES-256-GCM E2EE Passphrase Mode
 *   - Matryoshka depth selector (1..5) + offline Copy Markdown Digest fallback
 */

import { buildMatryoshkaBundle, renderBundleMarkdown, DEFAULT_GATEWAY_ORIGIN } from '../core/matryoshka.js';
import { scanBundleForPii, redactBundlePii, redactText } from '../core/pii-scanner.js';
import { encryptPayloadWithPassphrase, computeExpiryIso } from '../core/crypto.js';

export async function openShareModal({ shadowRoot, theme = 'auto', notebooks = [] }) {
  // Remove any previously open modal
  const existing = shadowRoot.getElementById('fc-share-backdrop');
  if (existing) existing.remove();

  let consentAccepted = false;
  let gatewayOrigin = DEFAULT_GATEWAY_ORIGIN;
  try {
    const stored = await chrome.storage.local.get(['fcUploadConsentV1', 'fcGatewayOrigin']);
    consentAccepted = Boolean(stored.fcUploadConsentV1);
    if (typeof stored.fcGatewayOrigin === 'string' && stored.fcGatewayOrigin.startsWith('http')) {
      gatewayOrigin = stored.fcGatewayOrigin.replace(/\/+$/, '');
    }
  } catch {
    // Use defaults
  }

  const piiReport = scanBundleForPii(notebooks);

  const modalState = {
    visibility: 'private',
    expiryPreset: '24h',
    customExpiry: '',
    maxReads: '',
    e2ee: false,
    passphrase: '',
    maxDepth: 3,
    redactPii: piiReport.hasSecrets,
    consentChecked: consentAccepted
  };

  const backdrop = document.createElement('div');
  backdrop.id = 'fc-share-backdrop';
  backdrop.setAttribute('data-theme', theme);
  backdrop.style.cssText =
    'position:fixed;inset:0;z-index:2147483645;background:rgba(0,0,0,0.65);display:flex;align-items:center;justify-content:center;padding:16px;';

  const dialog = document.createElement('div');
  dialog.className = 'fc-surface';
  dialog.setAttribute('role', 'dialog');
  dialog.setAttribute('aria-modal', 'true');
  dialog.setAttribute('aria-label', 'Create Foliocask Matryoshka Share Link');
  dialog.style.cssText =
    'width:100%;max-width:560px;max-height:90vh;overflow-y:auto;border-radius:10px;padding:18px;box-sizing:border-box;display:flex;flex-direction:column;gap:14px;';

  const defaultTitle =
    notebooks.length === 1
      ? notebooks[0].title
      : `${notebooks.length} Bundled Notebooks (${notebooks[0]?.title || 'Foliocask'})`;

  dialog.innerHTML = `
    <div style="display:flex;justify-content:space-between;align-items:center;gap:8px;">
      <h2 style="margin:0;font-size:17px;font-weight:800;">Share Matryoshka Bundle (${notebooks.length})</h2>
      <button type="button" id="fc-modal-close" class="fc-btn">Close</button>
    </div>

    <div>
      <label for="fc-bundle-title" style="display:block;font-weight:700;font-size:13px;margin-bottom:4px;">Bundle Title</label>
      <input id="fc-bundle-title" class="fc-input" style="width:100%;box-sizing:border-box;" />
    </div>

    <div id="fc-pii-box" style="padding:10px;border:2px solid var(--fc-border);border-radius:8px;font-size:13px;" ${piiReport.totalFindings === 0 ? 'hidden' : ''}>
      <div style="font-weight:800;margin-bottom:6px;">
        Local Pre-Share Scan: ${piiReport.totalFindings} potential PII/secret item(s) detected
      </div>
      <div style="margin-bottom:8px;">
        Found: ${Array.from(new Set(piiReport.findings.map((f) => f.type))).join(', ')}.
      </div>
      <button type="button" id="fc-redact-btn" class="fc-btn" aria-pressed="${modalState.redactPii ? 'true' : 'false'}">
        Redact Detected PII &amp; Secrets
      </button>
    </div>

    <div>
      <div style="font-weight:700;font-size:13px;margin-bottom:6px;">Link Visibility</div>
      <div style="display:flex;gap:8px;flex-wrap:wrap;">
        <button type="button" id="fc-vis-private" class="fc-btn" aria-pressed="true">Private (256-bit Link)</button>
        <button type="button" id="fc-vis-public" class="fc-btn" aria-pressed="false">Public (Short Link)</button>
      </div>
    </div>

    <div style="display:grid;grid-template-columns:1fr 1fr;gap:10px;">
      <div>
        <label for="fc-expiry-select" style="display:block;font-weight:700;font-size:13px;margin-bottom:4px;">Expiry (API-Key Style)</label>
        <select id="fc-expiry-select" class="fc-input" style="width:100%;box-sizing:border-box;">
          <option value="1h">1 hour</option>
          <option value="24h" selected>24 hours</option>
          <option value="7d">7 days</option>
          <option value="30d">30 days</option>
          <option value="custom">Custom date/time</option>
          <option value="never">Never expire</option>
        </select>
      </div>
      <div>
        <label for="fc-depth-select" style="display:block;font-weight:700;font-size:13px;margin-bottom:4px;">Matryoshka Max Depth</label>
        <select id="fc-depth-select" class="fc-input" style="width:100%;box-sizing:border-box;">
          <option value="1">1 level</option>
          <option value="2">2 levels</option>
          <option value="3" selected>3 levels (Recommended)</option>
          <option value="4">4 levels</option>
          <option value="5">5 levels</option>
        </select>
      </div>
    </div>

    <div id="fc-custom-expiry-wrap" hidden>
      <label for="fc-custom-expiry" style="display:block;font-weight:700;font-size:13px;margin-bottom:4px;">Custom Expiry Date/Time</label>
      <input id="fc-custom-expiry" type="datetime-local" class="fc-input" style="width:100%;box-sizing:border-box;" />
    </div>

    <div id="fc-private-opts" style="display:flex;flex-direction:column;gap:10px;padding:10px;border:2px solid var(--fc-border);border-radius:8px;">
      <div>
        <label for="fc-max-reads" style="display:block;font-weight:700;font-size:13px;margin-bottom:4px;">Optional Max-Read Cap (blank = Unlimited)</label>
        <input id="fc-max-reads" type="number" min="1" max="100000" placeholder="e.g. 5" class="fc-input" style="width:100%;box-sizing:border-box;" />
      </div>
      <div>
        <button type="button" id="fc-e2ee-toggle" class="fc-btn" aria-pressed="false">Optional E2EE Passphrase Mode (Human-Only)</button>
        <div id="fc-e2ee-wrap" style="margin-top:8px;" hidden>
          <input id="fc-e2ee-pass" type="password" minlength="8" placeholder="Enter passphrase (min 8 chars)" class="fc-input" style="width:100%;box-sizing:border-box;" />
          <div style="font-size:12px;margin-top:4px;">Note: AES-256-GCM E2EE encrypts content locally for human sharing; external AI URL fetchers cannot crawl encrypted ciphertext.</div>
        </div>
      </div>
    </div>

    <label id="fc-consent-wrap" style="display:flex;align-items:flex-start;gap:8px;font-size:12px;line-height:1.4;cursor:pointer;">
      <input id="fc-consent-cb" type="checkbox" class="fc-checkbox" ${consentAccepted ? 'checked' : ''} />
      <span>
        <strong>Explicit Publishing Consent:</strong> I consent to uploading only the ${notebooks.length} explicitly selected notebook(s) to <code id="fc-consent-origin"></code> to create an expirable, revocable link. No account or personal data is collected, and I can delete the link anytime.
      </span>
    </label>

    <div style="display:flex;gap:8px;flex-wrap:wrap;justify-content:flex-end;">
      <button type="button" id="fc-copy-md-btn" class="fc-btn" aria-pressed="false">Copy Markdown Offline</button>
      <button type="button" id="fc-create-link-btn" class="fc-btn" aria-pressed="false">Create Bundle Link</button>
    </div>

    <div id="fc-result-box" style="padding:10px;border:2px solid var(--fc-border);border-radius:8px;font-size:13px;" hidden></div>
  `;

  backdrop.appendChild(dialog);
  shadowRoot.appendChild(backdrop);

  const closeBtn = dialog.querySelector('#fc-modal-close');
  const titleInput = dialog.querySelector('#fc-bundle-title');
  const redactBtn = dialog.querySelector('#fc-redact-btn');
  const visPrivateBtn = dialog.querySelector('#fc-vis-private');
  const visPublicBtn = dialog.querySelector('#fc-vis-public');
  const expirySelect = dialog.querySelector('#fc-expiry-select');
  const customExpiryWrap = dialog.querySelector('#fc-custom-expiry-wrap');
  const customExpiryInput = dialog.querySelector('#fc-custom-expiry');
  const depthSelect = dialog.querySelector('#fc-depth-select');
  const privateOpts = dialog.querySelector('#fc-private-opts');
  const maxReadsInput = dialog.querySelector('#fc-max-reads');
  const e2eeToggle = dialog.querySelector('#fc-e2ee-toggle');
  const e2eeWrap = dialog.querySelector('#fc-e2ee-wrap');
  const e2eePass = dialog.querySelector('#fc-e2ee-pass');
  const consentCb = dialog.querySelector('#fc-consent-cb');
  const copyMdBtn = dialog.querySelector('#fc-copy-md-btn');
  const createBtn = dialog.querySelector('#fc-create-link-btn');
  const resultBox = dialog.querySelector('#fc-result-box');

  // Values from the page, storage or gateway are set as text or properties, never parsed as HTML.
  titleInput.value = defaultTitle;
  dialog.querySelector('#fc-consent-origin').textContent = gatewayOrigin;

  const close = () => backdrop.remove();
  closeBtn.addEventListener('click', close);
  backdrop.addEventListener('click', (e) => {
    if (e.target === backdrop) close();
  });

  if (redactBtn) {
    redactBtn.addEventListener('click', () => {
      modalState.redactPii = !modalState.redactPii;
      redactBtn.setAttribute('aria-pressed', modalState.redactPii ? 'true' : 'false');
    });
  }

  function updateVisibility(vis) {
    modalState.visibility = vis;
    visPrivateBtn.setAttribute('aria-pressed', vis === 'private' ? 'true' : 'false');
    visPublicBtn.setAttribute('aria-pressed', vis === 'public' ? 'true' : 'false');
    privateOpts.hidden = vis !== 'private';
    if (vis !== 'private') {
      modalState.e2ee = false;
      e2eeToggle.setAttribute('aria-pressed', 'false');
      e2eeWrap.hidden = true;
    }
  }

  visPrivateBtn.addEventListener('click', () => updateVisibility('private'));
  visPublicBtn.addEventListener('click', () => updateVisibility('public'));

  expirySelect.addEventListener('change', () => {
    modalState.expiryPreset = expirySelect.value;
    customExpiryWrap.hidden = expirySelect.value !== 'custom';
  });

  e2eeToggle.addEventListener('click', () => {
    modalState.e2ee = !modalState.e2ee;
    e2eeToggle.setAttribute('aria-pressed', modalState.e2ee ? 'true' : 'false');
    e2eeWrap.hidden = !modalState.e2ee;
  });

  function prepareBundleArtifacts() {
    const workingNotebooks = modalState.redactPii ? redactBundlePii(notebooks) : notebooks;
    const expiresAt = computeExpiryIso(expirySelect.value, customExpiryInput.value);
    const { bundle, meta } = buildMatryoshkaBundle({
      notebooks: workingNotebooks,
      visibility: modalState.visibility,
      expiresAt,
      maxDepth: Number.parseInt(depthSelect.value, 10) || 3,
      gatewayOrigin
    });
    const markdown = renderBundleMarkdown(bundle);
    return { bundle, meta, markdown, expiresAt };
  }

  copyMdBtn.addEventListener('click', async () => {
    try {
      const { markdown } = prepareBundleArtifacts();
      await navigator.clipboard.writeText(markdown);
      copyMdBtn.setAttribute('aria-pressed', 'true');
      copyMdBtn.textContent = 'Copied Markdown';
    } catch (err) {
      resultBox.hidden = false;
      resultBox.textContent = `Could not copy Markdown: ${err.message}`;
    }
  });

  createBtn.addEventListener('click', async () => {
    resultBox.hidden = false;
    if (!consentCb.checked) {
      resultBox.textContent = 'Please check the Explicit Publishing Consent box before creating a hosted link (or use Copy Markdown Offline).';
      return;
    }

    try {
      await chrome.storage.local.set({ fcUploadConsentV1: true });
    } catch {
      // Continue
    }

    let prepared;
    try {
      prepared = prepareBundleArtifacts();
    } catch (err) {
      resultBox.textContent = err.message;
      return;
    }

    if (prepared.meta.exceedsSizeCap) {
      resultBox.textContent = 'Selected notebooks exceed the 2 MB bundle limit. Uncheck a few notebooks and try again.';
      return;
    }

    let ciphertext = null;
    if (modalState.e2ee) {
      try {
        ciphertext = await encryptPayloadWithPassphrase(prepared.markdown, e2eePass.value);
      } catch (err) {
        resultBox.textContent = err.message;
        return;
      }
    }

    createBtn.disabled = true;
    resultBox.textContent = 'Creating secure Matryoshka bundle link...';

    const title = titleInput.value.trim() || defaultTitle;
    const payload = {
      visibility: modalState.visibility,
      e2ee: modalState.e2ee,
      // Prefilled from a notebook title, so it needs the same redaction as the content.
      title: modalState.redactPii ? redactText(title) : title,
      notebookCount: prepared.bundle.notebooks.length,
      expiresAt: prepared.expiresAt,
      maxReads: modalState.visibility === 'private' && maxReadsInput.value ? Number.parseInt(maxReadsInput.value, 10) : null,
      bundle: modalState.e2ee ? null : prepared.bundle,
      markdown: modalState.e2ee ? '' : prepared.markdown,
      ciphertext
    };

    try {
      const res = await chrome.runtime.sendMessage({ type: 'CREATE_BUNDLE_LINK', payload });
      if (!res?.ok) {
        throw new Error(res?.error || 'Gateway unavailable. You can still use "Copy Markdown Offline".');
      }

      const shareUrl = res.data.shareUrl;
      createBtn.setAttribute('aria-pressed', 'true');
      resultBox.innerHTML = `
        <div style="font-weight:800;margin-bottom:6px;">Bundle Link Ready (${modalState.visibility.toUpperCase()})</div>
        <input id="fc-generated-url" class="fc-input" readonly aria-label="Bundle link" style="width:100%;box-sizing:border-box;margin-bottom:8px;" />
        <div style="display:flex;gap:8px;flex-wrap:wrap;">
          <button type="button" id="fc-copy-url-btn" class="fc-btn" aria-pressed="false">Copy Link</button>
          <a id="fc-manage-link" target="_blank" rel="noopener noreferrer" class="fc-btn" style="text-decoration:none;">Manage Links</a>
        </div>
      `;

      resultBox.querySelector('#fc-generated-url').value = shareUrl;
      resultBox.querySelector('#fc-manage-link').href = `${gatewayOrigin}/manage`;

      const copyUrlBtn = resultBox.querySelector('#fc-copy-url-btn');
      copyUrlBtn.addEventListener('click', async () => {
        await navigator.clipboard.writeText(shareUrl);
        copyUrlBtn.setAttribute('aria-pressed', 'true');
        copyUrlBtn.textContent = 'Copied Link';
      });
    } catch (err) {
      resultBox.textContent = `Publish failed: ${err.message}`;
    } finally {
      createBtn.disabled = false;
    }
  });
}
