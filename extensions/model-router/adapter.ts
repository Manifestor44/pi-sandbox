import type { BeforeAgentStartEvent, ExtensionAPI, ExtensionContext } from '@earendil-works/pi-coding-agent';
import { classify } from './classify.ts';
import type { Classification, Task } from './classify.ts';
import { isEffort, isModelKey } from './policy.ts';
import type { Effort, ModelKey, Policy } from './policy.ts';
import { decide } from './router.ts';
import type { Boundary, Decision, Model } from './router.ts';

type Pi = Pick<ExtensionAPI, 'on' | 'registerCommand' | 'getSettings' | 'getAllTools'>;
type NativeModel = NonNullable<ExtensionContext['model']>;
type Host = {
  version: string;
  launch: ReturnType<typeof launchSignals>;
  policy: Policy;
  today: () => string;
  efforts: (model: NativeModel) => readonly string[];
  defaultReserve: number;
};
type Reason = Decision['reason'] | 'observer_error' | 'extension_input' | 'steering' | 'queued_follow_up';
type Outcome = 'evaluated' | 'unclassified' | 'skipped';
type Observation = {
  boundary: Boundary;
  outcome: Outcome;
  reason: Reason;
  baseline?: { model: ModelKey; effort: Effort };
  classification?: Pick<Classification, 'status' | 'category' | 'risk' | 'rule'>;
  decision?: Decision;
};

const statusKey = 'model-router';
const bytes = (text: string) => new TextEncoder().encode(text).length;
const modelKey = ({ provider, id }: NativeModel) => `${provider}/${id}`;
const idle = (ctx: ExtensionContext) => ctx.isIdle() && !ctx.hasPendingMessages();
const regularText = (text: string) => !!text.trim() && !/^\s*[/!@]/u.test(text);

function estimate(pi: Pi, host: Host, ctx: ExtensionContext, event: Extract<BeforeAgentStartEvent, { messageType: 'user' }>, settings: ReturnType<Pi['getSettings']>) {
  const usage = ctx.getContextUsage();
  if (usage?.tokens == null || !Number.isSafeInteger(usage.tokens) || usage.tokens < 0
    || usage.contextWindow !== ctx.model?.contextWindow) return undefined;
  const selected = event.systemPromptOptions.selectedTools;
  const declarations = pi.getAllTools().filter(({ name }) => selected.includes(name));
  if (declarations.length !== selected.length) return undefined;
  const toolBytes = declarations.reduce((total, { name, description, parameters }) =>
    total + bytes(JSON.stringify({ name, description, parameters })), 0);
  const reserves = [host.defaultReserve, settings.compaction?.reserveTokens ?? host.defaultReserve,
    ...Object.values(settings.compaction?.modelOverrides ?? {}).map(({ reserveTokens }) => reserveTokens ?? host.defaultReserve)];
  if (reserves.some((n) => !Number.isSafeInteger(n) || n < 0)) return undefined;
  return {
    // Pi may already count part of this head. Count it again rather than risk assuming it fits.
    prefix: usage.tokens + bytes(event.systemPrompt) + toolBytes + 1_024,
    incoming: bytes(event.prompt) + 32,
    reserve: Math.max(...reserves),
  };
}

export function launchSignals(args: readonly string[], start = 0) {
  const result = { resume: false, scoped: false };
  const valueOptions = new Set(['--model', '--provider', '--thinking', '--api-key', '--agent-dir', '--system-prompt', '--append-system-prompt', '--name', '-n',
    '--session-dir', '--tools', '-t', '--exclude-tools', '-xt', '--export', '--extension', '-e', '--skill', '--prompt-template',
    '--theme', '--use-theme', '--tui-mode', '--mode']);
  // Read only relevant flag names; never read or retain their values, including --api-key.
  for (let i = start; i < args.length; i++) {
    const arg = args[i];
    if (arg === '--') break;
    if (['--session', '--session-id', '--fork'].includes(arg)) { result.resume = true; i++; }
    else if (['--resume', '-r', '--continue', '-c'].includes(arg)) result.resume = true;
    else if (arg === '--models') { result.scoped = true; i++; }
    else if (valueOptions.has(arg)) i++;
  }
  return result;
}

export function registerRouter(pi: Pi, host: Host): void {
  if (host.version !== '1.12.0') return;
  let mode: 'off' | 'shadow' = 'off';
  let fresh = false;
  let boundaryUnclear = true;
  let mark: { leaf: string | null; task?: Task } | undefined;
  let pending: { task?: Task } | undefined;
  const counts: Record<Outcome, number> = { evaluated: 0, unclassified: 0, skipped: 0 };
  let reasons: Partial<Record<Reason, number>> = {};
  let last: Observation | undefined;

  function clearReport() {
    counts.evaluated = counts.unclassified = counts.skipped = 0;
    reasons = {};
    last = undefined;
  }

  function status(ctx: ExtensionContext, label: string) {
    if (ctx.hasUI) ctx.ui.setStatus(statusKey, `Router ${label}`);
  }
  function bestEffortStatus(ctx: ExtensionContext, label: string) {
    try { status(ctx, label); } catch { /* No notification or raw error. */ }
  }
  function tally(result: Observation) {
    counts[result.outcome]++;
    reasons[result.reason] = (reasons[result.reason] ?? 0) + 1;
    last = result;
  }
  function error(ctx: ExtensionContext, boundary: Boundary) {
    tally({ boundary, outcome: 'skipped', reason: 'observer_error' });
    bestEffortStatus(ctx, 'Shadow: keep_current (observer_error)');
  }
  function publish(ctx: ExtensionContext, result: Observation) {
    const decision = result.decision;
    status(ctx, decision?.kind === 'recommend'
      ? `Shadow: ${decision.model}/${decision.effort} (${decision.reason})`
      : `Shadow: keep_current (${result.reason})`);
    tally(result);
  }
  function disarm() {
    fresh = false;
    mark = pending = undefined;
  }
  function reset() {
    mode = 'off';
    disarm();
    boundaryUnclear = true;
    clearReport();
  }
  function invalidateBoundary() {
    boundaryUnclear = true;
    disarm();
  }

  pi.on('session_start', ({ reason }, ctx) => {
    reset();
    fresh = reason === 'new' || (reason === 'startup' && !host.launch.resume);
    boundaryUnclear = !fresh;
    bestEffortStatus(ctx, 'Off');
  });
  pi.on('session_shutdown', reset);
  pi.on('session_tree', invalidateBoundary);
  pi.on('session_before_compact', invalidateBoundary);

  pi.registerCommand('router', {
    description: 'M1 (observe only): /router off | shadow | next [text|routine|complex] | report',
    handler: async (args, ctx) => {
      try {
        const arg = args.trim();
        if (arg === 'off') {
          mode = 'off';
          mark = pending = undefined;
          clearReport();
          status(ctx, 'Off');
        } else if (arg === 'shadow') {
          status(ctx, 'Shadow (observe only)');
          mode = 'shadow';
        } else if (arg === 'report') {
          const observed = counts.evaluated + counts.unclassified + counts.skipped;
          if (ctx.hasUI) ctx.ui.notify(JSON.stringify({ mode, observed, counts, reasons, last }), 'info');
        } else {
          const next = /^next(?: (text|routine|complex))?$/u.exec(arg);
          if (next && mode === 'shadow' && idle(ctx) && !pending) {
            const task = next[1];
            const leaf = ctx.sessionManager.getLeafId();
            status(ctx, 'Shadow (next idle input marked)');
            mark = { leaf, task: task === 'text' || task === 'routine' || task === 'complex' ? task : undefined };
          }
        }
      } catch { /* An explicit UI command must also fail open. */ }
    },
  });

  pi.on('input', (event, ctx) => {
    const first = fresh, next = mark, competing = pending !== undefined;
    disarm();
    if (mode === 'off') return;
    try {
      if (event.source === 'extension' || event.streamingBehavior || !idle(ctx)) {
        const reason = event.source === 'extension' ? 'extension_input'
          : event.streamingBehavior === 'steer' ? 'steering' : event.streamingBehavior === 'followUp' ? 'queued_follow_up' : 'continuation';
        publish(ctx, { boundary: 'continuation', outcome: 'skipped', reason });
      } else if (competing || (event.source !== 'interactive' && event.source !== 'rpc') || !regularText(event.text)) {
        publish(ctx, { boundary: 'unknown_boundary', outcome: 'skipped', reason: 'unknown_boundary' });
      } else if (next ? next.leaf === ctx.sessionManager.getLeafId() : first && !ctx.sessionManager.getHeader()?.parentSession
        && ctx.sessionManager.getEntries().every(({ type }) => type === 'model_change' || type === 'thinking_level_change')) {
        // A queue/failed preflight may reach input without ever starting a native user run.
        // Retain no text; publish only from its subsequent before_agent_start.
        pending = { task: next?.task };
      } else {
        const boundary = boundaryUnclear || first || next ? 'unknown_boundary' : 'continuation';
        publish(ctx, { boundary, outcome: 'skipped', reason: boundary });
      }
    } catch { error(ctx, 'unknown_boundary'); }
  });

  pi.on('before_agent_start', (event, ctx) => {
    const task = pending?.task;
    const eligible = pending !== undefined;
    pending = undefined;
    if (mode === 'off' || !eligible || event.messageType !== 'user') return;
    try {
      if (ctx.hasPendingMessages()) {
        publish(ctx, { boundary: 'unknown_boundary', outcome: 'skipped', reason: 'unknown_boundary' });
        return;
      }
      const classification = classify(event.prompt, { images: !!event.images?.length, task });
      const { status, category, risk, rule } = classification;
      const current = ctx.model, effort = ctx.thinkingLevel;
      const key = current && modelKey(current);
      const baseline = key && isModelKey(key) && isEffort(effort) ? { model: key, effort } : undefined;
      const tools = event.systemPromptOptions.selectedTools.filter((name) => !event.systemPromptOptions.hiddenTools?.includes(name));
      // Native model/effort are only the baseline. Only the current task's classification can veto it explicitly.
      const base = { mode, boundary: 'new_task', classification, tools, policy: host.policy, date: host.today() } as const;
      let decision = decide(base);
      if (decision.reason === 'unknown_registry' && current) {
        const registry = ctx.modelRegistry;
        const settings = pi.getSettings();
        const scoped = ctx.scopedModels;
        if (!registry.getError() && (scoped.length || (!host.launch.scoped && !settings.enabledModels?.length))) {
          const available = registry.getAvailable().filter((model) => isModelKey(modelKey(model)));
          const view = (model: NativeModel, pinnedEffort?: string): Model => ({
            key: modelKey(model), physical: model.api !== 'pi-virtual', modalities: model.input,
            available: available.some((entry) => modelKey(entry) === modelKey(model)) && registry.hasConfiguredAuth(model),
            efforts: host.efforts(model), pinnedEffort, contextWindow: model.contextWindow, maxOutput: model.maxTokens,
          });
          decision = decide({ ...base, current: { model: view(current), effort },
            candidates: scoped.length ? scoped.filter(({ model }) => isModelKey(modelKey(model)))
              .map(({ model, thinkingLevel }) => view(model, thinkingLevel)) : available.map((model) => view(model)),
            context: estimate(pi, host, ctx, event, settings),
          });
        }
      }
      const outcome = decision.reason === 'explicit_override' ? 'skipped' : status === 'unknown' ? 'unclassified' : 'evaluated';
      publish(ctx, { boundary: 'new_task', outcome, reason: decision.reason, baseline, classification: { status, category, risk, rule }, decision });
    } catch { error(ctx, 'new_task'); }
  });
}
