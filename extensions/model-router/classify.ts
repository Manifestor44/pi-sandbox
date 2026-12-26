export type Task = 'text' | 'routine' | 'complex';
export type Risk = 'low' | 'moderate' | 'high';
export type Modality = 'text' | 'image';
export type Classification = {
  status: 'known' | 'unknown';
  category: Task | 'unknown';
  risk: Risk | 'unknown';
  rule: 'bounded_text' | 'read_only_review' | 'single_edit' | 'high_risk' | 'unmatched'
    | 'unknown_requirements' | 'conflicting_task';
  tools: readonly ('read' | 'edit')[];
  modalities: readonly Modality[];
  override: boolean;
};

type Signals = { images?: boolean; task?: Task; phase?: 'diagnosis' | 'architecture' };

// A fenced payload is data, not part of the task instruction. No nested fences or trailing instructions.
const payload = /^([^\n]+):\n```[\w+-]*\n((?:(?!```)[\s\S])+?)\n```$/u;
const boundedText = /^(?:(?:summarize|explain) the following text in [1-9] sentences?|extract [1-9] items? from the following text|fasse den folgenden text in [1-9] sätzen zusammen|erkläre den folgenden text in [1-9] sätzen|extrahiere [1-9] punkte aus dem folgenden text)$/iu;
const boundedTextHint = /^in [1-9] (?:sentences?|sätzen)$/iu;
const routineReview = /^(?:review only the naming in the following snippet \(read-only\)|prüfe nur die benennung im folgenden ausschnitt \(nur lesend\))$/iu;
const singleEdit = /^(?:replace only the heading "[\p{L}\p{N} _-]+" with "[\p{L}\p{N} _-]+" in `docs\/(?:[\w-]+\/)*[\w-]+\.md`\. acceptance: only this heading changes\.|rename only the test label "[\p{L}\p{N} _-]+" to "[\p{L}\p{N} _-]+" in `tests\/(?:[\w-]+\/)*[\w-]+\.test\.(?:[cm]?js|ts)`\. acceptance: only this test label changes\.)$/iu;
const risky = /architektur|authentifi|sicherheit|infrastruktur|mehrdatei|ursache unklar|mehrere dateien|\b(?:architectur\w*|auth\w*|oauth\w*|security|secrets?|credentials?|infrastructure|permissions?|diagnos\w*|debug\w*|root cause|multiple files|multi[- ]file|migrations?|deployment|production)\b/iu;
const modelChoice = /\b(?:(?:use|switch to|model:?|nutze|verwende|modell:?)\s+(?:the\s+|das\s+)?(?:openai\/)?(?:gpt-[\w.-]+|luna|terra|sol|astra)|(?:use|verwende|nutze)\s+(?:the\s+|das\s+)?(?:current model|aktuelle modell))\b/iu;

export function classify(text: string, signals: Signals = {}): Classification {
  const normalized = text.trim().replaceAll('\r\n', '\n');
  const fenced = payload.exec(normalized);
  const instruction = fenced?.[1] ?? normalized;
  const override = modelChoice.test(instruction);
  const modalities: Modality[] = signals.images ? ['text', 'image'] : ['text'];
  const base = { override, modalities, tools: [] } as const;
  const unknown = (rule: Classification['rule']): Classification => ({
    ...base, status: 'unknown', category: 'unknown', risk: 'unknown', rule,
  });

  if (signals.phase || signals.task === 'complex' || risky.test(instruction)) {
    const known = signals.phase || signals.task === 'complex'
      || (!(signals.task || signals.images) && /^(?:diagnos\w*|debug\w*|architekturreview|review|implement\w*)\s+\S/iu.test(instruction)
        && !/[\n;]|\b(?:and then|und danach)\b/iu.test(instruction));
    return { ...base, status: known ? 'known' : 'unknown', category: known ? 'complex' : 'unknown', risk: 'high', rule: 'high_risk' };
  }
  if (signals.images) return unknown('unknown_requirements');
  const textRule = boundedText.test(instruction) || (signals.task === 'text' && boundedTextHint.test(instruction));
  const rule = fenced?.[2]?.trim() && textRule ? 'bounded_text'
    : fenced?.[2]?.trim() && routineReview.test(instruction) ? 'read_only_review'
    : singleEdit.test(instruction) ? 'single_edit' : undefined;
  if (!rule) return unknown('unmatched');
  const category = rule === 'bounded_text' ? 'text' : 'routine';
  if (signals.task && signals.task !== category) return unknown('conflicting_task');
  return {
    ...base, status: 'known', category, risk: category === 'text' ? 'low' : 'moderate', rule,
    tools: rule === 'single_edit' ? ['read', 'edit'] : [],
  };
}
