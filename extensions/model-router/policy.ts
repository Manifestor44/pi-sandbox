export const MODEL_KEYS = [
  'openai/gpt-6-luna', 'openai/gpt-6.1-terra', 'openai/gpt-6.2-sol', 'openai/gpt-6.3-astra',
] as const;
export type ModelKey = typeof MODEL_KEYS[number];
export const EFFORTS = ['off', 'minimal', 'low', 'medium', 'high', 'xhigh', 'max'] as const;
export type Effort = typeof EFFORTS[number];
export type Rate = { input: number; cache: number; output: number };

type TaskRule = { minimumModel: ModelKey; minimumEffort: Effort; expectedOutput: number };
export type Policy = {
  version: 1;
  rates: Readonly<Record<ModelKey, Readonly<Rate>>>;
  tasks: Readonly<Record<'text' | 'routine', Readonly<TaskRule>>>;
  price: { asOf: string; validThrough: string; unit: 'chatgpt_credits'; speed: 'standard'; source: string };
};

export const M1_POLICY = {
  version: 1,
  price: {
    asOf: '2026-12-25', validThrough: '2027-01-24', unit: 'chatgpt_credits', speed: 'standard',
    source: 'https://help.openai.com/en/articles/12642688-chatgpt-rate-card-for-plus-pro-and-business',
  },
  rates: {
    'openai/gpt-6-luna': { input: 2.5, cache: 0.25, output: 12.5 },
    'openai/gpt-6.1-terra': { input: 25, cache: 1.25, output: 125 },
    'openai/gpt-6.2-sol': { input: 50, cache: 2.5, output: 250 },
    'openai/gpt-6.3-astra': { input: 200, cache: 10, output: 1_000 },
  },
  // Experimental minima and output scenarios, not measurements of quality or model capabilities.
  tasks: {
    text: { minimumModel: 'openai/gpt-6-luna', minimumEffort: 'low', expectedOutput: 512 },
    routine: { minimumModel: 'openai/gpt-6.1-terra', minimumEffort: 'medium', expectedOutput: 2_048 },
  },
} as const satisfies Policy;

export function isModelKey(key: string): key is ModelKey {
  return MODEL_KEYS.some((allowed) => allowed === key);
}

export function isEffort(level: unknown): level is Effort {
  return EFFORTS.some((effort) => effort === level);
}

export function isDate(date: unknown): date is string {
  if (typeof date !== 'string' || !/^\d{4}-\d\d-\d\d$/u.test(date)) return false;
  const parsed = new Date(date);
  return Number.isFinite(parsed.valueOf()) && parsed.toISOString().slice(0, 10) === date;
}

export function validPolicy(policy: Policy | undefined): policy is Policy {
  const price = policy?.price;
  return policy?.version === 1 && price?.unit === 'chatgpt_credits' && price.speed === 'standard'
    && isDate(price.asOf) && isDate(price.validThrough) && price.asOf <= price.validThrough
    && typeof price.source === 'string' && price.source.length > 0
    && MODEL_KEYS.every((key) => {
      const rate = policy.rates?.[key];
      return rate && [rate.input, rate.cache, rate.output].every((n) => Number.isFinite(n) && n > 0)
        && rate.cache <= rate.input;
    })
    && (['text', 'routine'] as const).every((task) => {
      const rule = policy.tasks?.[task];
      return rule && isModelKey(rule.minimumModel) && isEffort(rule.minimumEffort)
        && Number.isSafeInteger(rule.expectedOutput) && rule.expectedOutput > 0;
    });
}
