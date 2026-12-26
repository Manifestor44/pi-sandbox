// Test only: no HTTP calls, even with router code disabled.
import type { ExtensionAPI } from '@earendil-works/pi-coding-agent';
import type { AssistantMessage } from '@earendil-works/pi-ai';
import { createAssistantMessageEventStream } from '@earendil-works/pi-ai';

export default function (pi: ExtensionAPI) {
  let requests = 0;
  let release: (() => void) | undefined;
  let held = false;
  let retried = false;
  pi.registerCommand('fixture-release', {
    description: 'Release the one held fixture request',
    handler: async () => { release?.(); },
  });
  pi.registerCommand('fixture-count', {
    description: 'Report the number of in-process fixture requests',
    handler: async (_args, ctx) => { ctx.ui.notify(`fixture-requests:${requests}`); },
  });
  pi.registerProvider('openai', {
    baseUrl: 'http://127.0.0.1:1', apiKey: 'fixture-only', api: 'openai-responses',
    models: ['gpt-6.2-sol', 'gpt-6-luna', 'gpt-6.1-terra', 'gpt-6.3-astra'].map((id) => ({
      id, name: id, reasoning: true, input: ['text', 'image'], contextWindow: 272_000, maxTokens: 128_000,
      thinkingLevelMap: { off: null, minimal: null, low: 'low', medium: 'medium', high: 'high' },
    })),
    streamSimple(model, context, options) {
      requests++;
      const stream = createAssistantMessageEventStream();
      const result: AssistantMessage = {
        role: 'assistant', api: model.api, provider: model.provider, model: model.id, stopReason: 'stop',
        timestamp: Date.now(), usage: {
          input: 400, output: 100, cacheRead: 0, cacheWrite: 0, totalTokens: 500,
          cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0, total: 0 },
        },
        content: [{ type: 'text', text: JSON.stringify({
          model: model.id, effort: options?.reasoning, systemPrompt: context.systemPrompt, tools: context.tools,
          messages: context.messages.map(({ role, content }) => ({ role, content })),
        }) }],
      };
      const user = context.messages.findLast(({ role }) => role === 'user');
      const marker = JSON.stringify(user?.content ?? '');
      if (!retried && marker.includes('RETRY_TEST')) {
        retried = true;
        result.stopReason = 'error';
        result.errorMessage = '503 Service Unavailable (fixture)';
        result.content = [];
        stream.push({ type: 'error', reason: 'error', error: result });
        stream.end(result);
      } else {
        const finish = () => {
          stream.push({ type: 'done', reason: 'stop', message: result });
          stream.end(result);
        };
        if (!held && marker.includes('HOLD_TEST')) {
          held = true;
          release = finish;
        } else finish();
      }
      return stream;
    },
  });
}
