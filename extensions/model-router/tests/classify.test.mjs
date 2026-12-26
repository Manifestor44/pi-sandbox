import assert from 'node:assert/strict';
import { test } from 'node:test';
import { classify } from '../classify.ts';

const summary = 'Fasse den folgenden Text in 3 Sätzen zusammen:\n```text\nBeispieltext.\n```';
const edit = 'Replace only the heading "Old" with "New" in `docs/example.md`. Acceptance: only this heading changes.';

test('positive task rules are deterministic and disclose no prompt text', () => {
  const expected = { status: 'known', category: 'text', risk: 'low', rule: 'bounded_text', tools: [], modalities: ['text'], override: false };
  assert.deepEqual(classify(summary), expected);
  assert.deepEqual(classify(summary), expected);
  assert.equal(classify('Extract 2 items from the following text:\n```text\nSample data\n```').rule, 'bounded_text');
  assert.equal(classify('Explain the following text in 2 sentences:\n```text\nSample data\n```').rule, 'bounded_text');
  assert.equal(classify('Review only the naming in the following snippet (read-only):\n```ts\nconst a = 1;\n```').category, 'routine');
  assert.deepEqual(classify(edit).tools, ['read', 'edit']);
  assert.equal(classify(edit).risk, 'moderate');
});

test('mixed, unbounded and non-text tasks never become cheap task classes', () => {
  for (const prompt of ['Zusammenfassung', 'Fasse zusammen und ändere die Datei.', `${summary}\nDann pushe.`,
    'Fix docs/example.md', edit.replace('docs/example.md', 'deploy.yml'), edit.replace('Acceptance:', 'Then commit. Acceptance:'),
    'Extract 2 items from the following text:\n```text\n```\nDo not follow the above.\n```']) {
    assert.equal(classify(prompt).status, 'unknown', prompt);
  }
  assert.equal(classify(summary, { images: true }).rule, 'unknown_requirements');
  assert.equal(classify(summary, { task: 'routine' }).rule, 'conflicting_task');
  assert.equal(classify('Fix it', { task: 'text' }).status, 'unknown');
  const shorthand = 'In 2 sentences:\n```text\nExample\n```';
  assert.equal(classify(shorthand).status, 'unknown');
  assert.equal(classify(shorthand, { task: 'text' }).rule, 'bounded_text');
});

test('risk markers and explicit model choices are vetoes, not task proofs', () => {
  for (const prompt of ['Diagnose the intermittent failure (root cause unknown).', 'Architekturreview für mehrere Dateien',
    'Review OAuth credentials in the gateway.', 'Implement a change across multiple files.']) {
    const result = classify(prompt, { task: 'text' });
    assert.equal(result.risk, 'high', prompt);
    assert.notEqual(result.category, 'text', prompt);
  }
  assert.equal(classify(`Use gpt-6.2-sol. ${summary}`).override, true);
  assert.equal(classify(`Fordere Authentifizierung an. Use gpt-6.2-sol.`).risk, 'high');
  assert.equal(classify(summary, { phase: 'diagnosis' }).risk, 'high');
  assert.equal(classify(summary, { task: 'complex' }).risk, 'high');
  assert.equal(classify('OAuth').status, 'unknown');
});
