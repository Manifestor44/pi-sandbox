import type { Classification, Modality } from './classify.ts';
import { EFFORTS, isDate, isEffort, isModelKey, MODEL_KEYS, validPolicy } from './policy.ts';
import type { Effort, ModelKey, Policy, Rate } from './policy.ts';

export type Boundary = 'new_task' | 'continuation' | 'retry' | 'direct' | 'unknown_boundary';
export type Model = {
  key: string;
  available: boolean;
  physical: boolean;
  modalities: readonly Modality[];
  efforts: readonly string[];
  pinnedEffort?: string;
  contextWindow: number;
  maxOutput: number;
};

type TokenBudget = { prefix: number; incoming: number; reserve: number };
type Input = {
  mode: 'off' | 'shadow';
  boundary: Boundary;
  override?: boolean;
  classification?: Classification;
  policy?: Policy;
  date: string;
  current?: { model: Model; effort?: string };
  candidates?: readonly Model[];
  tools?: readonly string[];
  context?: TokenBudget;
};

type Range = { min: number; max: number };
type Cost = Policy['price'] & { outputTokens: number; current: Range; candidate: Range; candidateWithExtraAttemptMax: number };
export type KeepReason = Exclude<Boundary, 'new_task'> | 'off' | 'explicit_override' | 'unknown_task' | 'high_risk'
  | 'invalid_policy' | 'missing_tools' | 'unknown_registry' | 'unknown_current' | 'unknown_context'
  | 'no_eligible_candidate' | 'price_not_current' | 'cost_not_clear';
export type Decision =
  | { kind: 'keep_current'; reason: KeepReason; evidence: 'veto' | 'insufficient_evidence' }
  | { kind: 'recommend'; reason: 'lower_modeled_cost'; evidence: 'modeled_standard_credits'; model: ModelKey; effort: Effort; cost: Cost };

function keep(reason: KeepReason, evidence: 'veto' | 'insufficient_evidence' = 'insufficient_evidence'): Decision {
  return { kind: 'keep_current', reason, evidence };
}

function cost(rate: Rate, { prefix, incoming }: TokenBudget, output: number): Range {
  const variable = incoming * rate.input + output * rate.output;
  return { min: (variable + prefix * rate.cache) / 1e6, max: (variable + prefix * rate.input) / 1e6 };
}

export function decide(input: Input): Decision {
  if (input.mode !== 'shadow') return keep('off', 'veto');
  if (input.boundary !== 'new_task') return keep(input.boundary, 'veto');
  const task = input.classification;
  // M1 does not suggest changes for risk-sensitive work, regardless of listed prices or user task hints.
  if (task?.risk === 'high' || task?.category === 'complex') return keep('high_risk', 'veto');
  if (input.override || task?.override) return keep('explicit_override', 'veto');
  if (task?.status !== 'known' || task.category === 'unknown' || task.risk === 'unknown') return keep('unknown_task');
  if (!task.tools.every((tool) => input.tools?.includes(tool))) return keep('missing_tools', 'veto');
  const policy = input.policy;
  if (!validPolicy(policy)) return keep('invalid_policy');
  if (!input.candidates) return keep('unknown_registry');
  const current = input.current;
  if (!current?.model.physical || !current.model.available || !isModelKey(current.model.key)
    || !isEffort(current.effort) || !current.model.efforts.includes(current.effort)) return keep('unknown_current');
  const budget = input.context;
  if (!budget || ![budget.prefix, budget.incoming, budget.reserve].every((n) => Number.isSafeInteger(n) && n >= 0)
    || budget.incoming === 0 || budget.reserve === 0) return keep('unknown_context');

  const rule = policy.tasks[task.category];
  const contextNeeded = budget.prefix + budget.incoming + Math.max(budget.reserve, rule.expectedOutput);
  const fits = (model: Model) => Number.isSafeInteger(model.contextWindow) && model.contextWindow >= contextNeeded
    && Number.isSafeInteger(model.maxOutput) && model.maxOutput >= rule.expectedOutput
    && task.modalities.every((modality) => model.modalities.includes(modality));
  if (!fits(current.model)) return keep('unknown_context');
  const candidates = input.candidates.flatMap((model) => {
    if (!model.physical || !model.available || !isModelKey(model.key) || model.key === current.model.key
      || MODEL_KEYS.indexOf(model.key) < MODEL_KEYS.indexOf(rule.minimumModel) || !fits(model)) return [];
    const effort = EFFORTS.slice(EFFORTS.indexOf(rule.minimumEffort)).find((level) =>
      model.efforts.includes(level) && (model.pinnedEffort === undefined || model.pinnedEffort === level));
    return effort ? [{ key: model.key, effort }] : [];
  });
  if (!candidates.length) return keep('no_eligible_candidate');
  if (!isDate(input.date) || input.date < policy.price.asOf || input.date > policy.price.validThrough) return keep('price_not_current');

  // Compare worst case for a different model with best case for keeping the current one.
  // An extra uncached attempt is a separate sensitivity scenario, not expected billing.
  const baseline = cost(policy.rates[current.model.key], budget, rule.expectedOutput);
  const best = candidates.map(({ key, effort }) => ({ key, effort, range: cost(policy.rates[key], budget, rule.expectedOutput) }))
    .sort((a, b) => a.range.max - b.range.max || MODEL_KEYS.indexOf(a.key) - MODEL_KEYS.indexOf(b.key)
      || EFFORTS.indexOf(a.effort) - EFFORTS.indexOf(b.effort))[0]!;
  const candidateWithExtraAttemptMax = 2 * best.range.max;
  if (!Number.isFinite(baseline.min) || !Number.isFinite(baseline.max) || !(candidateWithExtraAttemptMax < baseline.min)) {
    return keep('cost_not_clear');
  }
  return {
    kind: 'recommend', reason: 'lower_modeled_cost', evidence: 'modeled_standard_credits', model: best.key, effort: best.effort,
    cost: { ...policy.price, outputTokens: rule.expectedOutput, current: baseline, candidate: best.range, candidateWithExtraAttemptMax },
  };
}
