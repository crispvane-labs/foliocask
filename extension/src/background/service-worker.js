/**
 * Foliocask MV3 Background Service Worker
 *
 * Zero-PII Runtime Architecture:
 *   - Stores only volatile, tab-scoped notebook selection state in chrome.storage.session.
 *   - Immediately wipes tab state on tab closure.
 *   - Handles Side Panel opening and relay between content script and Side Panel fallback.
 */

const TAB_STATE_PREFIX = 'fc_tab_';

function tabKey(tabId) {
  return `${TAB_STATE_PREFIX}${tabId}`;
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
});
