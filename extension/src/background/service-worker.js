/**
 * Foliocask MV3 Background Service Worker
 *
 * Zero-PII Runtime Architecture:
 *   - Stores only volatile, tab-scoped notebook selection state in chrome.storage.session.
 *   - Immediately wipes tab state on tab closure.
 *   - Manages the locally generated cryptographic Owner Token and gateway API calls.
 */

import { generateOwnerToken } from '../core/crypto.js';
import { DEFAULT_GATEWAY_ORIGIN } from '../core/matryoshka.js';

const TAB_STATE_PREFIX = 'fc_tab_';

function tabKey(tabId) {
  return `${TAB_STATE_PREFIX}${tabId}`;
}

async function getOrCreateOwnerToken() {
  const stored = await chrome.storage.local.get(['fcOwnerToken']);
  if (typeof stored.fcOwnerToken === 'string' && stored.fcOwnerToken.length >= 32) {
    return stored.fcOwnerToken;
  }
  const fresh = generateOwnerToken();
  await chrome.storage.local.set({ fcOwnerToken: fresh });
  return fresh;
}

async function getGatewayOrigin() {
  const stored = await chrome.storage.local.get(['fcGatewayOrigin']);
  if (typeof stored.fcGatewayOrigin === 'string' && stored.fcGatewayOrigin.startsWith('http')) {
    return stored.fcGatewayOrigin.replace(/\/+$/, '');
  }
  return DEFAULT_GATEWAY_ORIGIN;
}

chrome.action?.onClicked?.addListener(async (tab) => {
  if (tab?.id && chrome.sidePanel?.open) {
    try {
      await chrome.sidePanel.open({ tabId: tab.id });
    } catch {
      // Ignore if sidePanel is unavailable on restricted chrome:// URLs
    }
  }
});

chrome.tabs?.onRemoved?.addListener(async (tabId) => {
  try {
    await chrome.storage.session.remove(tabKey(tabId));
  } catch {
    // Session storage already cleared
  }
});

chrome.runtime.onMessage.addListener((message, sender, sendResponse) => {
  if (!message || typeof message.type !== 'string') return;

  if (message.type === 'OPEN_SIDE_PANEL') {
    const tabId = sender?.tab?.id;
    if (tabId && chrome.sidePanel?.open) {
      chrome.sidePanel
        .open({ tabId })
        .then(() => sendResponse({ ok: true }))
        .catch(() => sendResponse({ ok: false }));
      return true;
    }
    sendResponse({ ok: false });
    return;
  }

  if (message.type === 'SYNC_TAB_NOTEBOOKS') {
    const tabId = sender?.tab?.id;
    if (tabId) {
      chrome.storage.session
        .set({ [tabKey(tabId)]: message.payload })
        .then(() => sendResponse({ ok: true }))
        .catch(() => sendResponse({ ok: false }));
      return true;
    }
    sendResponse({ ok: false });
    return;
  }

  if (message.type === 'GET_ACTIVE_TAB_STATE') {
    chrome.tabs
      .query({ active: true, currentWindow: true })
      .then(async ([activeTab]) => {
        if (!activeTab?.id) {
          sendResponse({ tabId: null, state: null });
          return;
        }
        const key = tabKey(activeTab.id);
        const data = await chrome.storage.session.get([key]);
        sendResponse({ tabId: activeTab.id, state: data[key] || null });
      })
      .catch(() => sendResponse({ tabId: null, state: null }));
    return true;
  }

  if (message.type === 'GET_OR_CREATE_OWNER_TOKEN') {
    // Content scripts share a process with the web page, so only extension pages may see the key.
    if (!sender?.url?.startsWith(chrome.runtime.getURL(''))) {
      sendResponse({ ok: false, error: 'Not allowed.' });
      return;
    }
    getOrCreateOwnerToken()
      .then((token) => sendResponse({ ok: true, token }))
      .catch((err) => sendResponse({ ok: false, error: err.message }));
    return true;
  }

  if (message.type === 'CREATE_BUNDLE_LINK') {
    (async () => {
      try {
        const [ownerToken, origin] = await Promise.all([
          getOrCreateOwnerToken(),
          getGatewayOrigin()
        ]);
        const res = await fetch(`${origin}/api/v1/bundles`, {
          method: 'POST',
          headers: {
            Authorization: `Bearer ${ownerToken}`,
            'Content-Type': 'application/json'
          },
          body: JSON.stringify(message.payload)
        });
        const data = await res.json().catch(() => ({}));
        if (!res.ok) {
          sendResponse({ ok: false, error: data.error || `Gateway HTTP ${res.status}` });
          return;
        }
        sendResponse({ ok: true, data });
      } catch (err) {
        sendResponse({ ok: false, error: err.message || 'Network request failed.' });
      }
    })();
    return true;
  }
});
