import assert from 'node:assert/strict';
import { test } from 'node:test';
import { launchSignals, registerRouter } from '../adapter.ts';
import { M1_POLICY } from '../policy.ts';

const prompt = 'Summarize the following text in 3 sentences:\n```text\nPRIVATE_PROMPT_MARKER\n```';
const fail = () => { throw new Error('PRIVATE_ERROR_MARKER'); };
const create = ({ reason = 'startup', argv = [], hasUI = true, version = '1.12.0', policy = M1_POLICY } = {}) => {
  const handlers = new Map(), statuses = [], reports = [];
  let command;
  const tool = { name: 'read', description: 'private tool marker', parameters: { type: 'object' } };
  const options = Object.freeze({ selectedTools: Object.freeze(['read']) });
  const settings = Object.freeze({ compaction: Object.freeze({ enabled: true, reserveTokens: 16_384 }) });
  const pi = {
    on: (name, handler) => handlers.set(name, handler),
    registerCommand: (name, registration) => { assert.equal(name, 'router'); command = registration.handler; },
    getSettings: () => settings,
    getAllTools: () => [tool],
  };
  const model = (id) => Object.freeze({ provider: 'openai', id, api: 'openai-responses', contextWindow: 272_000,
    maxTokens: 128_000, input: Object.freeze(['text', 'image']) });
  const luna = model('gpt-6-luna'), sol = model('gpt-6.2-sol');
  let idle = true, count = 0, pending = false, leaf = 'initial', entries = [{ type: 'model_change' }, { type: 'thinking_level_change' }];
  const ctx = {
    hasUI, cwd: '/private/workspace', model: sol, thinkingLevel: 'high', scopedModels: [],
    isIdle: () => idle, hasPendingMessages: () => pending,
    sessionManager: { getHeader: () => ({}), getEntries: () => entries, getLeafId: () => leaf },
    modelRegistry: { getAvailable: () => [sol, luna], hasConfiguredAuth: () => true, getError: () => undefined },
    getContextUsage: () => ({ tokens: 100, contextWindow: 272_000, percent: 0 }),
    ui: { setStatus: (_, value) => statuses.push(value), notify: (value) => reports.push(value) },
  };
  registerRouter(pi, { launch: launchSignals(argv), version, policy, today: () => '2026-12-25', efforts: () => ['low', 'medium', 'high'], defaultReserve: 16_384 });
  const emit = (type, event = {}) => assert.equal(handlers.get(type)?.(Object.freeze({ type, ...event }), ctx), undefined);
  const send = (props = {}, start = {}) => {
    emit('input', { source: 'rpc', text: prompt, ...props });
    idle = false;
    emit('before_agent_start', { messageType: 'user', prompt, systemPrompt: 'PRIVATE_SYSTEM_MARKER', systemPromptOptions: options, ...start });
    count++;
    entries = [...entries, { type: 'message' }];
    idle = true;
  };
  emit('session_start', { reason });
  return { ctx, pi, statuses, reports, emit, send, luna, sol, cmd: (args) => command?.(args, ctx),
    busy: (value) => { idle = !value; }, pending: (value) => { pending = value; }, branch: () => { leaf = 'changed'; },
    settings, count: () => count, last: () => statuses.at(-1), report() { command?.('report', ctx); return JSON.parse(reports.at(-1)); },
  };
};

test('Off does not even read routing inputs; unsupported Pi versions do not register', () => {
  const off = create();
  off.ctx.isIdle = off.ctx.modelRegistry.getAvailable = off.ctx.getContextUsage = off.pi.getSettings = fail;
  off.send();
  assert.match(off.last(), /Off/);
  assert.equal(off.count(), 1);
  assert.equal(off.report().observed, 0);
  assert.deepEqual(off.report().counts, { evaluated: 0, unclassified: 0, skipped: 0 });
  const unsupported = create({ version: '1.11.0' });
  unsupported.cmd('shadow');
  unsupported.send();
  assert.deepEqual(unsupported.statuses, []);
});

test('Shadow only evaluates a fresh task or one explicitly marked task; metadata is local and redacted', () => {
  const a = create();
  a.cmd('shadow');
  a.send();
  assert.match(a.last(), /Shadow.*gpt-6-luna/);
  a.send();
  assert.match(a.last(), /continuation/);
  a.cmd('next');
  a.send();
  assert.match(a.last(), /gpt-6-luna/);
  a.cmd('next');
  a.send({}, { prompt: 'Do something else.' });
  assert.match(a.last(), /unknown_task/);
  const report = a.report();
  assert.equal(report.observed, 4);
  assert.equal(report.reasons.lower_modeled_cost, 2);
  assert.equal(report.last.baseline.model, 'openai/gpt-6.2-sol');
  assert.equal(report.last.boundary, 'new_task');
  assert.equal(a.ctx.model, a.sol);
  assert.equal(a.ctx.thinkingLevel, 'high');
  assert.equal(a.settings.compaction.enabled, true);
  assert.doesNotMatch(JSON.stringify({ report, statuses: a.statuses }), /PRIVATE|\/private|private tool/);
  a.cmd('off');
  a.send();
  assert.equal(a.report().observed, 0);
});

test('report counts evaluated, unclassified and skipped observations exactly once', () => {
  const h = create(); h.cmd('shadow'); h.send(); h.send();
  assert.equal(h.report().last.outcome, 'skipped'); // continuation
  const cases = [
    ['Do something else.', 'unclassified', 'unknown_task'],
    ['OAuth', 'unclassified', 'high_risk'],
    ['Diagnose why authentication fails.', 'evaluated', 'high_risk'],
    ['Use the current model.', 'skipped', 'explicit_override'],
  ];
  for (const [text, outcome, reason] of cases) {
    h.cmd('next'); h.send({ text }, { prompt: text });
    assert.equal(h.report().last.outcome, outcome);
    assert.equal(h.report().last.reason, reason);
  }
  assert.equal(h.report().observed, 6);
  assert.deepEqual(h.report().counts, { evaluated: 2, unclassified: 2, skipped: 2 });
  assert.deepEqual(h.report().reasons, { lower_modeled_cost: 1, continuation: 1, unknown_task: 1, high_risk: 2, explicit_override: 1 });
  h.cmd('off');
  assert.deepEqual(h.report().counts, { evaluated: 0, unclassified: 0, skipped: 0 });
});

test('marks do not cross steering, follow-up, busy input, direct, tree, resume, fork or extension input', () => {
  for (const props of [{ streamingBehavior: 'steer' }, { streamingBehavior: 'followUp' }, { source: 'extension' }, { text: '/skill:review' }]) {
    const h = create();
    h.cmd('shadow'); h.cmd('next'); h.send(props);
    assert.doesNotMatch(h.last(), /gpt-6-luna/);
    h.send();
    assert.match(h.last(), /continuation/);
  }
  for (const type of ['session_before_compact', 'session_tree']) {
    const h = create();
    h.cmd('shadow'); h.cmd('next'); h.emit(type); h.send();
    assert.doesNotMatch(h.last(), /gpt-6-luna/);
  }
  for (const reason of ['resume', 'fork', 'reload']) {
    const h = create({ reason });
    h.cmd('shadow'); h.send();
    assert.match(h.last(), /unknown_boundary/);
    h.cmd('next'); h.send();
    assert.match(h.last(), /gpt-6-luna/);
  }
  const h = create();
  h.cmd('shadow'); h.send(); h.busy(true); h.cmd('next');
  h.emit('input', { source: 'rpc', text: prompt });
  h.busy(false); h.send();
  assert.match(h.last(), /continuation/);
  h.cmd('next'); h.branch(); h.send();
  assert.match(h.last(), /unknown_boundary/);
});

test('concurrent preflights, retry without new input and queued work cannot borrow a fresh boundary', () => {
  const h = create(); h.cmd('shadow');
  h.emit('input', { source: 'rpc', text: prompt });
  h.emit('input', { source: 'rpc', text: prompt });
  h.emit('before_agent_start', { messageType: 'user', prompt, systemPrompt: '', systemPromptOptions: { selectedTools: [] } });
  assert.doesNotMatch(h.last(), /gpt-6-luna/);
  const observed = h.report().observed;
  h.emit('agent_start'); h.emit('agent_start'); // native retries do not enter input/before_agent_start
  assert.equal(h.report().observed, observed);
  h.pending(true); h.cmd('next'); h.send();
  assert.doesNotMatch(h.last(), /gpt-6-luna/);
});

test('CLI and native model/effort choices are baselines, not task overrides', () => {
  for (const argv of [['--provider', 'openai', '--model', 'gpt-6.2-sol'], ['--thinking', 'high']]) {
    const h = create({ argv }); h.cmd('shadow'); h.send();
    const { baseline, decision } = h.report().last;
    assert.deepEqual(baseline, { model: 'openai/gpt-6.2-sol', effort: 'high' });
    assert.equal(decision.model, 'openai/gpt-6-luna');
  }
  const h = create(); h.cmd('shadow'); h.send();
  const astra = Object.freeze({ ...h.sol, id: 'gpt-6.3-astra' });
  h.ctx.model = astra;
  h.ctx.thinkingLevel = 'medium';
  h.ctx.modelRegistry.getAvailable = () => [astra, h.luna, h.sol];
  h.emit('model_select', { model: astra });
  h.emit('thinking_level_select', { level: 'medium' });
  h.cmd('next'); h.send();
  const { baseline, decision } = h.report().last;
  assert.deepEqual(baseline, { model: 'openai/gpt-6.3-astra', effort: 'medium' });
  assert.equal(decision.model, 'openai/gpt-6-luna');
  assert.equal(h.ctx.model, astra);
  assert.equal(h.ctx.thinkingLevel, 'medium');
});

test('an explicit task override suppresses only that task’s recommendation', () => {
  const h = create({ argv: ['--model', 'gpt-6.2-sol', '--thinking', 'high'] });
  const withOverride = `Use the current model. ${prompt}`;
  h.cmd('shadow'); h.send({ text: withOverride }, { prompt: withOverride });
  assert.equal(h.report().last.decision.reason, 'explicit_override');
  h.cmd('next'); h.send();
  assert.equal(h.report().last.decision.model, 'openai/gpt-6-luna');
  assert.equal(h.ctx.model, h.sol);
  assert.equal(h.ctx.thinkingLevel, 'high');
});

test('resume and scope still apply independently of baseline selection', () => {
  assert.deepEqual(launchSignals(['--api-key', '--', '--model', 'gpt-6.2-sol', '--session', '/private/session']),
    { resume: true, scoped: false });
  assert.deepEqual(launchSignals(['--api-key', '--model', '--', '--session']), { resume: false, scoped: false });
  assert.deepEqual(launchSignals(['--model', '--session', '--models', 'openai/*']), { resume: false, scoped: true });
  const resumed = create({ argv: ['-c'] }); resumed.cmd('shadow'); resumed.send(); assert.match(resumed.last(), /unknown_boundary/);
  const scoped = create(); scoped.ctx.scopedModels = [{ model: scoped.sol }];
  scoped.cmd('shadow'); scoped.send(); assert.match(scoped.last(), /no_eligible_candidate/);
  const empty = create({ argv: ['--models', 'unknown'] });
  empty.cmd('shadow'); empty.send(); assert.match(empty.last(), /unknown_registry/);
  const unauth = create(); unauth.ctx.modelRegistry.hasConfiguredAuth = () => false;
  unauth.cmd('shadow'); unauth.send(); assert.match(unauth.last(), /unknown_current/);
  const virtual = create(); virtual.ctx.model = { ...virtual.sol, api: 'pi-virtual' };
  virtual.cmd('shadow'); virtual.send(); assert.match(virtual.last(), /unknown_current/);
});

test('errors fail open, retain no raw exception and never send unsolicited notifications', () => {
  for (const inject of [
    (h) => { h.ctx.modelRegistry.getAvailable = fail; },
    (h) => { h.ctx.getContextUsage = fail; },
    (h) => { h.pi.getSettings = fail; },
    (h) => { h.ctx.ui.setStatus = fail; },
  ]) {
    const h = create(); h.cmd('shadow'); inject(h);
    h.send(); h.cmd('next'); h.send();
    assert.equal(h.count(), 2);
    assert.equal(h.reports.length, 0);
    assert.equal(h.report().reasons.observer_error, 2);
    assert.deepEqual(h.report().counts, { evaluated: 0, unclassified: 0, skipped: 2 });
    assert.doesNotMatch(JSON.stringify(h.statuses), /PRIVATE|gpt-6-luna/);
  }
  const badPrice = create({ policy: { ...M1_POLICY, get rates() { return fail(); } } });
  badPrice.cmd('shadow'); badPrice.send(); assert.match(badPrice.last(), /observer_error/);
  const classifyError = create(); classifyError.cmd('shadow');
  classifyError.send({}, { prompt: { trim: fail } });
  assert.match(classifyError.last(), /observer_error/);
  classifyError.ctx.ui.notify = fail;
  assert.doesNotThrow(() => classifyError.cmd('report'));
  const noUI = create({ hasUI: false }); noUI.ctx.ui.setStatus = noUI.ctx.ui.notify = fail;
  noUI.cmd('shadow'); noUI.send(); assert.equal(noUI.count(), 1); assert.deepEqual(noUI.statuses, []);
});

test('new runtimes and session replacement start Off without marks or observations', () => {
  const a = create(), b = create();
  a.cmd('shadow'); a.send(); a.cmd('next');
  b.send(); assert.match(b.last(), /Off/);
  a.emit('session_start', { reason: 'new' }); a.send();
  assert.equal(a.report().observed, 0);
  assert.match(a.last(), /Off/);
});
