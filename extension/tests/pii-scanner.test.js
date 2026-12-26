import test from 'node:test';
import assert from 'node:assert/strict';
import { scanBundleForPii, redactBundlePii } from '../src/core/pii-scanner.js';

test('scanBundleForPii detects secrets, emails, phones, and local paths', () => {
  const fakeGoogleKey = ['AIza', 'SyD', '0123456789', '0123456789', '0123456789', '12'].join('');
  const fakeLocalPath = ['', 'Users', 'alice', 'projects', 'app'].join('/');
  const notebooks = [
    {
      id: 'nb_1',
      title: 'Project Setup',
      summary: 'Contact alice@example.com or call +61 412 345 678.',
      notes: [
        {
          title: 'Env',
          body: `Key ${fakeGoogleKey} at ${fakeLocalPath}`
        }
      ],
      sources: [{ title: 'Repo', url: 'https://example.com/docs' }]
    }
  ];

  const report = scanBundleForPii(notebooks);
  assert.equal(report.hasSecrets, true);
  assert.ok(report.totalFindings >= 4);

  const types = new Set(report.findings.map((f) => f.type));
  assert.ok(types.has('email'));
  assert.ok(types.has('phone'));
  assert.ok(types.has('api_key'));
  assert.ok(types.has('local_path'));
});

test('redactBundlePii redacts all detected findings without mutating original input', () => {
  const fakeGhToken = ['ghp_', '1234567890', 'abcdefghijklmnopqrstuvwxyz'].join('');
  const fakeBobPath = ['', 'Users', 'bob', 'Documents', 'secret.txt'].join('/');
  const original = {
    notebooks: [
      {
        id: 'nb_2',
        title: 'Credentials',
        summary: `Email bob@test.org with token ${fakeGhToken}`,
        notes: [{ title: 'Path', body: `Saved in ${fakeBobPath}` }],
        sources: []
      }
    ]
  };

  const redacted = redactBundlePii(original);

  // Original remains untouched
  assert.match(original.notebooks[0].summary, /bob@test\.org/);

  // Redacted copy has zero remaining findings
  assert.match(redacted.notebooks[0].summary, /\[REDACTED_EMAIL\]/);
  assert.match(redacted.notebooks[0].summary, /\[REDACTED_SECRET\]/);
  assert.match(redacted.notebooks[0].notes[0].body, /\[REDACTED_PATH\]/);

  const rescan = scanBundleForPii(redacted);
  assert.equal(rescan.totalFindings, 0);
  assert.equal(rescan.hasSecrets, false);
});

test('clean notebooks produce zero PII findings', () => {
  const clean = [
    {
      id: 'nb_clean',
      title: 'Quantum Computing Overview',
      summary: 'Notes on error correction and surface codes.',
      notes: [{ title: 'Qubits', body: 'Logical qubits require fault tolerance.' }],
      sources: [{ title: 'Paper', url: 'https://arxiv.org/abs/2401.00001' }]
    }
  ];

  const report = scanBundleForPii(clean);
  assert.equal(report.totalFindings, 0);
  assert.equal(report.hasSecrets, false);
});
