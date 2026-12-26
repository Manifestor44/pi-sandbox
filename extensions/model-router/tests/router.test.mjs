import assert from 'node:assert/strict';
import { test } from 'node:test';
import { classify } from '../classify.ts';
import { M1_POLICY } from '../policy.ts';
import { decide } from '../router.ts';

const model = (slug, props = {}) => ({
  key: `openai/${slug}`, available: true, physical: true, modalities: ['text', 'image'],
  efforts: ['low', 'medium', 'high'], contextWindow: 272_000, maxOutput: 128_000, ...props,
});
const luna = model('gpt-6-luna');
const terra = model('gpt-6.1-terra');
const sol = model('gpt-6.2-sol');
const astra = model('gpt-6.3-astra');
const input = {
  mode: 'shadow', boundary: 'new_task', policy: M1_POLICY, date: '2026-12-25',
  classification: classify('Summarize the following text in 3 sentences:\n```text\nSample data\n```'),
  current: { model: sol, effort: 'high' }, candidates: [luna, terra, sol, astra], tools: ['read', 'edit'],
  context: { prefix: 10_000, incoming: 100, reserve: 16_384 },
};
const route = (changes = {}) => decide({ ...input, ...changes });
const keep = (changes, reason) => {
  const result = route(changes);
  assert.equal(result.kind, 'keep_current');
  assert.equal(result.reason, reason);
};

test('only a suitable, demonstrably cheaper Shadow candidate is returned', () => {
  const result = route();
  assert.deepEqual(result, route({ candidates: [...input.candidates].reverse() }));
  assert.equal(result.kind, 'recommend');
  assert.equal(result.model, luna.key);
  assert.equal(result.effort, 'low');
  assert.equal(result.evidence, 'modeled_standard_credits');
  assert.equal(result.cost.candidate.max, 0.03165); // 10,100 * 2.5 + 512 * 12.5 per million
  assert.equal(result.cost.current.min, 0.158); // cached prefix, uncached new input and output
  assert.equal(result.cost.candidateWithExtraAttemptMax, 0.0633);
  assert.equal(result.cost.asOf, '2026-12-25');
  assert.equal(result.cost.unit, 'chatgpt_credits');
});

test('mode, boundary, explicit override, critical risk and ambiguity veto a downgrade', () => {
  keep({ mode: 'off', policy: undefined }, 'off');
  for (const boundary of ['continuation', 'retry', 'direct', 'unknown_boundary']) {
    keep({ boundary }, boundary);
  }
  keep({ override: true }, 'explicit_override');
  keep({ classification: classify('Use gpt-6.2-sol; summarize it') }, 'explicit_override');
  keep({ classification: classify('summarize and change it') }, 'unknown_task');
  keep({ classification: classify('Diagnose authentication failing across multiple files') }, 'high_risk');
});

test('policy and its dated single-unit rates fail closed, without pricing unrelated providers', () => {
  keep({ policy: undefined }, 'invalid_policy');
  keep({ policy: { ...M1_POLICY, version: 123 } }, 'invalid_policy');
  keep({ policy: { ...M1_POLICY, rates: { ...M1_POLICY.rates, [luna.key]: { input: -1, cache: 0.25, output: 12.5 } } } }, 'invalid_policy');
  keep({ date: '2026-12-24' }, 'price_not_current');
  keep({ date: '2027-01-25' }, 'price_not_current');
  keep({ current: { model: { ...sol, key: 'other/gpt-6.2-sol' }, effort: 'high' } }, 'unknown_current');
  keep({ current: { model: { ...sol, physical: false }, effort: 'high' } }, 'unknown_current');
  keep({ current: { model: sol, effort: 'unsupported' } }, 'unknown_current');
});

test('scope, availability, effort, modalities and tools are all required', () => {
  keep({ candidates: undefined }, 'unknown_registry');
  for (const patch of [{ available: false }, { physical: false }, { efforts: [] }, { efforts: ['off'] },
    { pinnedEffort: 'off', efforts: ['off', 'low'] }, { modalities: [] }, { maxOutput: 511 }, { key: 'other/gpt-6-luna' }]) {
    keep({ candidates: [{ ...luna, ...patch }] }, 'no_eligible_candidate');
  }
  assert.equal(route({ candidates: [{ ...luna, pinnedEffort: 'medium' }] }).effort, 'medium');
  keep({ candidates: [luna], classification: { ...input.classification, modalities: ['text', 'image'] },
    current: { model: sol, effort: 'high' }, context: undefined }, 'unknown_context');
  keep({ candidates: [{ ...luna, modalities: ['text'] }],
    classification: { ...input.classification, modalities: ['text', 'image'] } }, 'no_eligible_candidate');
  const routine = classify('Replace only the heading "Old" with "New" in `docs/example.md`. Acceptance: only this heading changes.');
  keep({ classification: routine, tools: ['read'] }, 'missing_tools');
  keep({ classification: routine, candidates: [luna] }, 'no_eligible_candidate');
  assert.equal(route({ classification: routine, current: { model: astra, effort: 'high' } }).model, terra.key);
});

test('context reserves, cache losses and an extra-attempt scenario can veto a nominally cheaper tariff', () => {
  keep({ context: undefined }, 'unknown_context');
  keep({ context: { ...input.context, prefix: NaN } }, 'unknown_context');
  keep({ candidates: [{ ...luna, contextWindow: 25_000 }] }, 'no_eligible_candidate');
  keep({ context: { prefix: 100_000, incoming: 100, reserve: 16_384 }, current: { model: sol, effort: 'high' },
    candidates: [terra] }, 'cost_not_clear');
  keep({ context: { prefix: 70_000, incoming: 100, reserve: 16_384 }, candidates: [luna] }, 'cost_not_clear');
});
