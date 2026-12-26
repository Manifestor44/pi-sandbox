import { DEFAULT_COMPACTION_SETTINGS, VERSION } from '@earendil-works/pi-coding-agent';
import type { ExtensionAPI } from '@earendil-works/pi-coding-agent';
import { launchSignals, registerRouter } from './adapter.ts';
import { M1_POLICY } from './policy.ts';

export default async function (pi: ExtensionAPI): Promise<void> {
  if (VERSION !== '1.12.0') return;
  const { getSupportedThinkingLevels } = await import('@earendil-works/pi-ai/models');
  registerRouter(pi, {
    version: VERSION,
    launch: launchSignals(process.argv, 2),
    policy: M1_POLICY,
    today: () => new Date().toISOString().slice(0, 10),
    efforts: getSupportedThinkingLevels,
    defaultReserve: DEFAULT_COMPACTION_SETTINGS.reserveTokens,
  });
}
