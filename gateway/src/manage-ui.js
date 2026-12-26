/**
 * Foliocask Links Management Webpage (/manage & /manage.js)
 *
 * Served directly by Cloudflare Workers with strict CSP (script-src 'self', zero inline scripts),
 * accessible monochrome Black/White UI, and zero-account Owner Token authentication.
 */

export const MANAGE_HTML = `<!doctype html>
<html lang="en" data-theme="auto">
<head>
  <meta charset="utf-8" />
  <meta name="robots" content="noindex, nofollow, noarchive" />
  <meta name="referrer" content="no-referrer" />
  <meta name="viewport" content="width=device-width, initial-scale=1" />
  <title>Foliocask — Links Management</title>
  <style>
    :root, [data-theme="light"] {
      --bg: #ffffff; --fg: #000000; --border: #000000;
      --btn-bg: #000000; --btn-fg: #ffffff;
      --btn-sel-bg: #ffffff; --btn-sel-fg: #000000;
    }
    [data-theme="dark"] {
      --bg: #000000; --fg: #ffffff; --border: #ffffff;
      --btn-bg: #ffffff; --btn-fg: #000000;
      --btn-sel-bg: #000000; --btn-sel-fg: #ffffff;
    }
    @media (prefers-color-scheme: dark) {
      [data-theme="auto"] {
        --bg: #000000; --fg: #ffffff; --border: #ffffff;
        --btn-bg: #ffffff; --btn-fg: #000000;
        --btn-sel-bg: #000000; --btn-sel-fg: #ffffff;
      }
    }
    body {
      margin: 0; padding: 24px;
      background: var(--bg); color: var(--fg);
      font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
    }
    main { max-width: 960px; margin: 0 auto; display: flex; flex-direction: column; gap: 18px; }
    header { display: flex; flex-wrap: wrap; justify-content: space-between; align-items: center; gap: 12px; border-bottom: 2px solid var(--border); padding-bottom: 12px; }
    h1 { margin: 0; font-size: 20px; font-weight: 800; }
    .card { border: 2px solid var(--border); border-radius: 10px; padding: 16px; }
    .row { display: flex; flex-wrap: wrap; gap: 8px; align-items: center; }
    .input {
      background: var(--bg); color: var(--fg); border: 2px solid var(--border);
      border-radius: 8px; padding: 8px 10px; font-size: 14px; flex: 1 1 260px;
    }
    .btn {
      appearance: none; display: inline-flex; align-items: center; justify-content: center;
      min-height: 34px; padding: 6px 14px; border-radius: 8px;
      border: 2px solid var(--btn-bg); background: var(--btn-bg); color: var(--btn-fg);
      font-size: 13px; font-weight: 700; cursor: pointer;
    }
    .btn[aria-pressed="true"] {
      background: var(--btn-sel-bg); color: var(--btn-sel-fg); border-color: var(--border);
    }
    .btn[aria-pressed="true"]::before { content: "✓ "; }
    table { width: 100%; border-collapse: collapse; font-size: 13px; }
    th, td { border-bottom: 1px solid var(--border); padding: 10px 8px; text-align: left; vertical-align: top; }
    th { font-weight: 800; }
    .msg { padding: 10px 12px; border: 2px solid var(--border); border-radius: 8px; font-size: 13px; font-weight: 600; }
  </style>
</head>
<body>
  <main>
    <header>
      <h1>Foliocask — Links Management</h1>
      <div class="row" role="group" aria-label="Switch Light/Dark modes">
        <button type="button" class="btn theme-btn" data-theme-choice="light" aria-pressed="false">Light mode</button>
        <button type="button" class="btn theme-btn" data-theme-choice="dark" aria-pressed="false">Dark mode</button>
        <button type="button" class="btn theme-btn" data-theme-choice="auto" aria-pressed="true">Auto mode</button>
      </div>
    </header>

    <section class="card" aria-label="Owner Key Sign-In">
      <div style="font-weight:800;margin-bottom:8px;">Zero-Account Owner Recovery Key</div>
      <div class="row">
        <input id="owner-token" type="password" class="input" placeholder="Paste your Foliocask Owner Token from Extension Settings" autocomplete="off" />
        <button type="button" id="load-btn" class="btn" aria-pressed="false">Load My Links</button>
        <button type="button" id="clear-btn" class="btn" aria-pressed="false">Clear Session</button>
      </div>
    </section>

    <div id="status-msg" class="msg" hidden></div>

    <section class="card" aria-label="Active and Past Bundle Links">
      <div class="row" style="justify-content:space-between;margin-bottom:12px;">
        <strong>Your Matryoshka Bundle Links</strong>
        <input id="filter-input" type="search" class="input" style="max-width:320px;" placeholder="Filter links by title or status..." />
      </div>
      <table>
        <thead>
          <tr>
            <th>Title</th>
            <th>Visibility</th>
            <th>Status</th>
            <th>Reads</th>
            <th>Expires</th>
            <th>Actions</th>
          </tr>
        </thead>
        <tbody id="links-tbody">
          <tr><td colspan="6">Enter your Owner Token above and click Load My Links.</td></tr>
        </tbody>
      </table>
    </section>
  </main>
  <script src="/manage.js" defer></script>
</body>
</html>`;

export const MANAGE_JS = `(() => {
  const tokenInput = document.getElementById('owner-token');
  const loadBtn = document.getElementById('load-btn');
  const clearBtn = document.getElementById('clear-btn');
  const filterInput = document.getElementById('filter-input');
  const tbody = document.getElementById('links-tbody');
  const statusMsg = document.getElementById('status-msg');
  const themeBtns = document.querySelectorAll('.theme-btn');

  let allItems = [];

  function setStatus(text) {
    statusMsg.hidden = !text;
    statusMsg.textContent = text || '';
  }

  function applyTheme(choice) {
    document.documentElement.setAttribute('data-theme', choice);
    themeBtns.forEach((b) => {
      b.setAttribute('aria-pressed', b.dataset.themeChoice === choice ? 'true' : 'false');
    });
  }

  themeBtns.forEach((b) => {
    b.addEventListener('click', () => applyTheme(b.dataset.themeChoice));
  });

  function getToken() {
    return (tokenInput.value || sessionStorage.getItem('fcOwnerToken') || '').trim();
  }

  async function apiFetch(path, options = {}) {
    const token = getToken();
    if (!token) throw new Error('Enter your Owner Token first.');
    const res = await fetch(path, {
      ...options,
      headers: {
        Authorization: 'Bearer ' + token,
        'Content-Type': 'application/json',
        ...(options.headers || {})
      }
    });
    const data = await res.json().catch(() => ({}));
    if (!res.ok) throw new Error(data.error || 'HTTP ' + res.status);
    return data;
  }

  function renderTable() {
    const q = (filterInput.value || '').trim().toLowerCase();
    const filtered = allItems.filter((item) => {
      if (!q) return true;
      return (
        String(item.title || '').toLowerCase().includes(q) ||
        String(item.status || '').toLowerCase().includes(q) ||
        String(item.visibility || '').toLowerCase().includes(q)
      );
    });

    tbody.innerHTML = '';
    if (filtered.length === 0) {
      const tr = document.createElement('tr');
      const td = document.createElement('td');
      td.colSpan = 6;
      td.textContent = 'No bundle links found.';
      tr.appendChild(td);
      tbody.appendChild(tr);
      return;
    }

    for (const item of filtered) {
      const tr = document.createElement('tr');

      const tdTitle = document.createElement('td');
      tdTitle.textContent = item.title + ' (' + item.notebookCount + ' notebooks)';

      const tdVis = document.createElement('td');
      tdVis.textContent = item.visibility.toUpperCase() + (item.e2ee ? ' + E2EE' : '');

      const tdStatus = document.createElement('td');
      tdStatus.textContent = item.status;

      const tdReads = document.createElement('td');
      tdReads.textContent = item.maxReads ? item.readCount + ' / ' + item.maxReads : String(item.readCount);

      const tdExp = document.createElement('td');
      tdExp.textContent = item.expiresAt ? item.expiresAt : 'Never';

      const tdAct = document.createElement('td');
      tdAct.className = 'row';

      if (item.status === 'active') {
        const neverBtn = document.createElement('button');
        neverBtn.type = 'button';
        neverBtn.className = 'btn';
        neverBtn.textContent = 'Never Expire';
        neverBtn.addEventListener('click', async () => {
          try {
            await apiFetch('/api/v1/bundles/' + encodeURIComponent(item.id), {
              method: 'PATCH',
              body: JSON.stringify({ expiresAt: null })
            });
            setStatus('Updated expiry to Never Expire for ' + item.title);
            await loadLinks();
          } catch (err) {
            setStatus('Update failed: ' + err.message);
          }
        });
        tdAct.appendChild(neverBtn);

        if (item.visibility === 'private') {
          const rotBtn = document.createElement('button');
          rotBtn.type = 'button';
          rotBtn.className = 'btn';
          rotBtn.textContent = 'Rotate Link';
          rotBtn.addEventListener('click', async () => {
            try {
              const res = await apiFetch('/api/v1/bundles/' + encodeURIComponent(item.id), {
                method: 'PATCH',
                body: JSON.stringify({ rotateToken: true })
              });
              setStatus('Rotated Private link (old URL invalidated). New URL: ' + res.shareUrl);
              await loadLinks();
            } catch (err) {
              setStatus('Rotate failed: ' + err.message);
            }
          });
          tdAct.appendChild(rotBtn);
        }

        const delBtn = document.createElement('button');
        delBtn.type = 'button';
        delBtn.className = 'btn';
        delBtn.textContent = 'Delete / Revoke';
        delBtn.addEventListener('click', async () => {
          try {
            await apiFetch('/api/v1/bundles/' + encodeURIComponent(item.id), { method: 'DELETE' });
            setStatus('Permanently deleted and revoked: ' + item.title + ' (now returns HTTP 410 Gone).');
            await loadLinks();
          } catch (err) {
            setStatus('Delete failed: ' + err.message);
          }
        });
        tdAct.appendChild(delBtn);
      } else {
        tdAct.textContent = '—';
      }

      tr.append(tdTitle, tdVis, tdStatus, tdReads, tdExp, tdAct);
      tbody.appendChild(tr);
    }
  }

  async function loadLinks() {
    const token = getToken();
    if (!token) {
      setStatus('Please paste your Owner Token from Foliocask Settings.');
      return;
    }
    sessionStorage.setItem('fcOwnerToken', token);
    try {
      const data = await apiFetch('/api/v1/bundles', { method: 'GET' });
      allItems = Array.isArray(data.items) ? data.items : [];
      loadBtn.setAttribute('aria-pressed', 'true');
      setStatus('Loaded ' + allItems.length + ' link(s).');
      renderTable();
    } catch (err) {
      setStatus('Could not load links: ' + err.message);
    }
  }

  loadBtn.addEventListener('click', loadLinks);
  clearBtn.addEventListener('click', () => {
    sessionStorage.removeItem('fcOwnerToken');
    tokenInput.value = '';
    allItems = [];
    loadBtn.setAttribute('aria-pressed', 'false');
    renderTable();
    setStatus('Cleared Owner Token from this browser session.');
  });
  filterInput.addEventListener('input', renderTable);

  const saved = sessionStorage.getItem('fcOwnerToken');
  if (saved) {
    tokenInput.value = saved;
    loadLinks();
  }
})();
`;
