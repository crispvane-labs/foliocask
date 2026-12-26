import { DEFAULT_GATEWAY_ORIGIN } from '../core/matryoshka.js';
import { HELP_TOPICS, filterHelpTopics } from './help-content.js';

const navHelp = document.getElementById('nav-help');
const navSettings = document.getElementById('nav-settings');
const panelHelp = document.getElementById('panel-help');
const panelSettings = document.getElementById('panel-settings');
const themeBtns = document.querySelectorAll('.theme-opt');
const shortcutBtn = document.getElementById('btn-shortcut-map');
const ownerKeyInput = document.getElementById('owner-key-input');
const revealKeyBtn = document.getElementById('btn-reveal-key');
const copyKeyBtn = document.getElementById('btn-copy-key');
const saveKeyBtn = document.getElementById('btn-save-key');
const gatewayInput = document.getElementById('gateway-origin-input');
const saveGatewayBtn = document.getElementById('btn-save-gateway');
const openManageBtn = document.getElementById('btn-open-manage');
const settingsStatus = document.getElementById('settings-status');

const helpSearchInput = document.getElementById('help-search-input');
const helpListEl = document.getElementById('help-topic-list');
const helpDetailEl = document.getElementById('help-detail');

let activeTopicId = HELP_TOPICS[0].id;

function switchSection(section) {
  const isHelp = section === 'help';
  panelHelp.hidden = !isHelp;
  panelSettings.hidden = isHelp;
  navHelp.setAttribute('aria-pressed', isHelp ? 'true' : 'false');
  navSettings.setAttribute('aria-pressed', isHelp ? 'false' : 'true');
}

navHelp.addEventListener('click', () => switchSection('help'));
navSettings.addEventListener('click', () => switchSection('settings'));

function applyTheme(choice) {
  document.documentElement.setAttribute('data-theme', choice);
  themeBtns.forEach((b) => {
    b.setAttribute('aria-pressed', b.dataset.themeVal === choice ? 'true' : 'false');
  });
}

themeBtns.forEach((btn) => {
  btn.addEventListener('click', async () => {
    const val = btn.dataset.themeVal;
    applyTheme(val);
    await chrome.storage.local.set({ fcTheme: val });
    settingsStatus.textContent = `Theme set to ${val} mode.`;
  });
});

shortcutBtn.addEventListener('click', () => {
  shortcutBtn.setAttribute('aria-pressed', 'true');
  chrome.tabs.create({ url: 'chrome://extensions/shortcuts' });
});

revealKeyBtn.addEventListener('click', () => {
  const revealed = ownerKeyInput.type === 'text';
  ownerKeyInput.type = revealed ? 'password' : 'text';
  revealKeyBtn.setAttribute('aria-pressed', revealed ? 'false' : 'true');
  revealKeyBtn.textContent = revealed ? 'Reveal' : 'Hide';
});

copyKeyBtn.addEventListener('click', async () => {
  if (!ownerKeyInput.value) return;
  await navigator.clipboard.writeText(ownerKeyInput.value);
  copyKeyBtn.setAttribute('aria-pressed', 'true');
  copyKeyBtn.textContent = 'Copied Key';
  settingsStatus.textContent = 'Owner Recovery Key copied to clipboard.';
});

saveKeyBtn.addEventListener('click', async () => {
  const val = ownerKeyInput.value.trim();
  if (val.length < 24) {
    settingsStatus.textContent = 'Owner Recovery Key must be at least 24 characters.';
    return;
  }
  await chrome.storage.local.set({ fcOwnerToken: val });
  saveKeyBtn.setAttribute('aria-pressed', 'true');
  settingsStatus.textContent = 'Imported Owner Recovery Key saved locally.';
});

saveGatewayBtn.addEventListener('click', async () => {
  const raw = gatewayInput.value.trim().replace(/\/+$/, '');
  try {
    const u = new URL(raw);
    if (u.protocol !== 'https:' && u.hostname !== '127.0.0.1' && u.hostname !== 'localhost') {
      throw new Error('Gateway URL must use HTTPS (or localhost for local dev).');
    }
    await chrome.storage.local.set({ fcGatewayOrigin: u.origin });
    saveGatewayBtn.setAttribute('aria-pressed', 'true');
    settingsStatus.textContent = `Gateway origin saved: ${u.origin}`;
  } catch (err) {
    settingsStatus.textContent = err.message || 'Invalid Gateway URL.';
  }
});

openManageBtn.addEventListener('click', () => {
  const origin = (gatewayInput.value.trim() || DEFAULT_GATEWAY_ORIGIN).replace(/\/+$/, '');
  chrome.tabs.create({ url: `${origin}/manage` });
});

function renderHelpTopics() {
  const topics = filterHelpTopics(helpSearchInput.value);
  helpListEl.innerHTML = '';

  if (topics.length === 0) {
    helpDetailEl.textContent = 'No Help topics match your search.';
    return;
  }

  if (!topics.some((t) => t.id === activeTopicId)) {
    activeTopicId = topics[0].id;
  }

  for (const topic of topics) {
    const li = document.createElement('li');
    const btn = document.createElement('button');
    btn.type = 'button';
    btn.className = 'fc-btn';
    btn.style.width = '100%';
    btn.style.justifyContent = 'flex-start';
    btn.textContent = topic.title;
    btn.setAttribute('aria-pressed', topic.id === activeTopicId ? 'true' : 'false');
    btn.addEventListener('click', () => {
      activeTopicId = topic.id;
      renderHelpTopics();
    });
    li.appendChild(btn);
    helpListEl.appendChild(li);
  }

  const current = topics.find((t) => t.id === activeTopicId) || topics[0];
  helpDetailEl.innerHTML = `<h3 style="margin:0 0 8px 0;font-size:15px;">${current.title}</h3><p style="margin:0;">${current.body}</p>`;
}

helpSearchInput.addEventListener('input', renderHelpTopics);

async function init() {
  const stored = await chrome.storage.local.get(['fcTheme', 'fcGatewayOrigin']);
  applyTheme(stored.fcTheme || 'auto');
  gatewayInput.value = stored.fcGatewayOrigin || DEFAULT_GATEWAY_ORIGIN;

  try {
    const res = await chrome.runtime.sendMessage({ type: 'GET_OR_CREATE_OWNER_TOKEN' });
    if (res?.ok && res.token) {
      ownerKeyInput.value = res.token;
    }
  } catch {
    // Service worker waking up
  }

  renderHelpTopics();
}

init();
