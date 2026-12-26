import assert from 'node:assert/strict';
import { spawn, execFileSync } from 'node:child_process';
import { mkdir, mkdtemp, readdir, rm, writeFile } from 'node:fs/promises';
import { join } from 'node:path';
import { createInterface } from 'node:readline';
import { fileURLToPath } from 'node:url';
import { test } from 'node:test';
import { M1_POLICY } from '../policy.ts';

const fixture = fileURLToPath(new URL('./fixture-provider.ts', import.meta.url));
const extension = fileURLToPath(new URL('../index.ts', import.meta.url));
const input = 'Summarize the following text in 3 sentences:\n```text\nPRIVATE_TEST_INPUT.\n```';

async function start(t, cwd, agent, router, flags = []) {
  const launch = ['--agent-dir', agent, '--offline', '--no-extensions', '--no-session', '--mode', 'rpc', '-e', fixture];
  if (router) launch.push('-e', extension);
  launch.push(...flags);
  const child = spawn('pi', launch, { cwd, env: { PATH: process.env.PATH, HOME: cwd }, stdio: ['pipe', 'pipe', 'pipe'] });
  const events = [];
  let errors = '', seq = 0;
  child.stderr.setEncoding('utf8').on('data', (data) => { errors += data; });
  const lines = createInterface({ input: child.stdout });
  lines.on('line', (line) => events.push(JSON.parse(line)));
  const closed = new Promise((resolve) => child.once('close', resolve));
  const stop = async () => { child.stdin.end(); await closed; };
  t.after(async () => { if (child.exitCode === null) child.kill(); await closed; });

  async function waitFor(match) {
    for (let i = 0; i < 500; i++) {
      const event = events.find(match);
      if (event) return event;
      if (child.exitCode !== null) break;
      await new Promise((resolve) => setTimeout(resolve, 10));
    }
    assert.fail(`Missing RPC event; stderr: ${errors}; events: ${JSON.stringify(events)}`);
  }
  async function send(type, props = {}) {
    const id = String(++seq);
    child.stdin.write(`${JSON.stringify({ id, type, ...props })}\n`);
    const event = await waitFor((event) => event.type === 'response' && event.id === id);
    assert.equal(event.success, true, JSON.stringify(event));
    return event.data;
  }
  const command = (args) => send('prompt', { message: `/router ${args}` });
  async function runPrompt(message) {
    const start = events.length;
    await send('prompt', { message });
    await waitFor((event) => event.type === 'agent_settled' && events.indexOf(event) >= start);
  }
  const status = () => events.filter((event) => event.type === 'extension_ui_request' && event.method === 'setStatus').at(-1)?.statusText;
  async function report() {
    await command('report');
    const event = events.filter((event) => event.type === 'extension_ui_request' && event.method === 'notify').at(-1);
    return JSON.parse(event.message);
  }
  async function fixtureCount() {
    await send('prompt', { message: '/fixture-count' });
    const event = events.filter((event) => event.type === 'extension_ui_request' && event.method === 'notify').at(-1);
    assert.match(event?.message ?? '', /^fixture-requests:\d+$/u);
    return Number(event.message.split(':')[1]);
  }
  return { send, status, command, report, stop, runPrompt, fixtureCount, events, waitFor };
}

test('installed Pi 1.12.0: explicit registration, zero additional requests, unchanged payload, and isolation', { timeout: 25_000 }, async (t) => {
  assert.equal(execFileSync('pi', ['--version'], { encoding: 'utf8' }).trim(), '1.12.0');
  const tmp = await mkdtemp(join('/tmp', 'pi-router-'));
  t.after(() => rm(tmp, { recursive: true, force: true }));
  const [a, b, agentA, agentB] = ['a', 'b', 'agent-a', 'agent-b'].map((name) => join(tmp, name));
  await Promise.all([a, b, agentA, agentB].map((dir) => mkdir(dir)));
  const settings = { defaultProvider: 'openai', defaultModel: 'gpt-6.2-sol', defaultThinkingLevel: 'high', compaction: { enabled: true } };
  await Promise.all([agentA, agentB].map((dir) => writeFile(join(dir, 'settings.json'), JSON.stringify(settings))));

  const outcomes = [];
  for (const mode of ['unloaded', 'off', 'shadow']) {
    const client = await start(t, a, agentA, mode !== 'unloaded',
      ['--provider', 'openai', '--model', 'gpt-6.2-sol', '--thinking', 'high']);
    const { commands } = await client.send('get_commands');
    const router = commands.find(({ name }) => name === 'router');
    if (mode === 'unloaded') assert.equal(router, undefined);
    else {
      assert.equal(router?.source, 'extension');
      assert.equal(router.sourceInfo.scope, 'temporary');
      assert.match(client.status(), /Router Off/);
    }
    if (mode === 'shadow') await client.command('shadow');
    const before = await client.send('get_state');
    await client.runPrompt(input);
    assert.equal(await client.fixtureCount(), 1);
    const after = await client.send('get_state');
    for (const key of ['model', 'thinkingLevel', 'autoCompactionEnabled']) assert.deepEqual(after[key], before[key]);
    assert.equal(after.autoCompactionEnabled, true);
    const { messages } = await client.send('get_messages');
    const assistants = messages.filter((msg) => msg.role === 'assistant');
    assert.equal(assistants.length, 1);
    const user = messages.filter((msg) => msg.role === 'user');
    assert.equal(user.length, 1);
    assert.deepEqual(user[0].content, [{ type: 'text', text: input }]);
    const payload = JSON.parse(assistants[0].content[0].text);
    assert.equal(payload.model, 'gpt-6.2-sol');
    assert.equal(payload.effort, 'high');
    outcomes.push(payload);
    if (mode === 'shadow') {
      const report = await client.report();
      assert.equal(report.last.boundary, 'new_task');
      assert.deepEqual(report.last.baseline, { model: 'openai/gpt-6.2-sol', effort: 'high' });
      const today = new Date().toISOString().slice(0, 10);
      const currentPrice = today >= M1_POLICY.price.asOf && today <= M1_POLICY.price.validThrough;
      if (currentPrice) {
        assert.equal(report.last.decision.kind, 'recommend');
        assert.equal(report.last.decision.model, 'openai/gpt-6-luna');
      } else {
        assert.equal(report.last.reason, 'price_not_current');
      }
      assert.doesNotMatch(JSON.stringify(report), /PRIVATE_TEST_INPUT|pi-router-/);
      await client.runPrompt(input);
      assert.equal((await client.report()).last.reason, 'continuation');
      await client.send('set_model', { provider: 'openai', modelId: 'gpt-6.3-astra' });
      await client.send('set_thinking_level', { level: 'medium' });
      await client.command('next');
      assert.match(client.status(), /marked/);
      await client.runPrompt(input);
      const selected = await client.report();
      assert.deepEqual(selected.counts, { evaluated: 2, unclassified: 0, skipped: 1 });
      assert.deepEqual(selected.last.baseline, { model: 'openai/gpt-6.3-astra', effort: 'medium' });
      assert.equal(selected.last.reason, currentPrice ? 'lower_modeled_cost' : 'price_not_current');
      const request = JSON.parse((await client.send('get_messages')).messages.filter(({ role }) => role === 'assistant').at(-1).content[0].text);
      assert.equal(request.model, 'gpt-6.3-astra');
      assert.equal(request.effort, 'medium');
      assert.equal(await client.fixtureCount(), 3);
    } else if (mode === 'off') {
      assert.equal((await client.report()).observed, 0);
    }
    await client.stop();
  }
  assert.deepEqual(outcomes[1], outcomes[0]);
  assert.deepEqual(outcomes[2], outcomes[0]);
  for (const [cwd, agent] of [[b, agentB], [a, agentA]]) {
    const client = await start(t, cwd, agent, true);
    await client.send('get_commands');
    assert.match(client.status(), /Router Off/);
    assert.equal((await client.report()).observed, 0);
    await client.stop();
    assert.deepEqual(await readdir(cwd), []);
  }
});

test('native steering, follow-up, retry and manual compaction do not become new tasks in Shadow', { timeout: 20_000 }, async (t) => {
  const tmp = await mkdtemp(join('/tmp', 'pi-router-'));
  t.after(() => rm(tmp, { recursive: true, force: true }));
  const cwd = join(tmp, 'workspace'), agent = join(tmp, 'agent');
  await Promise.all([mkdir(cwd), mkdir(agent)]);
  await writeFile(join(agent, 'settings.json'), JSON.stringify({
    defaultProvider: 'openai', defaultModel: 'gpt-6.2-sol', defaultThinkingLevel: 'high',
    retry: { enabled: true, maxRetries: 1, baseDelayMs: 1 }, compaction: { enabled: true, keepRecentTokens: 1 },
  }));
  const totals = [];
  for (const shadow of [false, true]) {
    const client = await start(t, cwd, agent, shadow);
    await client.send('get_commands');
    if (shadow) await client.command('shadow');
    await client.send('prompt', { message: input.replace('PRIVATE_TEST_INPUT', 'HOLD_TEST') });
    assert.equal((await client.send('steer', { message: input })).disposition, 'queued');
    assert.equal((await client.send('follow_up', { message: input })).disposition, 'queued');
    await client.send('prompt', { message: '/fixture-release' });
    await client.waitFor((event) => event.type === 'agent_settled');
    if (shadow) {
      const first = await client.report();
      assert.equal(first.reasons.steering, 1);
      assert.equal(first.reasons.queued_follow_up, 1);
      assert.equal(first.observed, 3);
      assert.deepEqual(first.counts, { evaluated: 1, unclassified: 0, skipped: 2 });
      await client.command('next');
    }
    const count = await client.fixtureCount();
    await client.runPrompt(input.replace('PRIVATE_TEST_INPUT', 'RETRY_TEST'));
    assert.equal(await client.fixtureCount(), count + 2); // one native attempt, one retry
    assert.equal(client.events.filter((event) => event.type === 'auto_retry_start').length, 1);
    if (shadow) {
      assert.equal((await client.report()).observed, 4);
      await client.command('next');
    }
    const compaction = await client.send('compact');
    assert.ok(compaction.summary);
    const compactedCount = await client.fixtureCount();
    assert.ok(compactedCount > count + 2);
    if (shadow) assert.equal((await client.report()).observed, 4);
    await client.runPrompt(input);
    if (shadow) assert.equal((await client.report()).last.reason, 'unknown_boundary');
    totals.push([count, compactedCount, await client.fixtureCount()]);
    await client.stop();
  }
  assert.deepEqual(totals[1], totals[0]);
});
