import Anthropic from "@anthropic-ai/sdk";
import type { ValuationBudget } from "./budget.ts";
import { costOfUsage, worstCaseCost } from "./pricing.ts";

export type CallPurpose = "vision" | "vision_repair" | "prices" | "prices_continue" | "prices_repair" | "polish";

export type LlmCall = {
  purpose: CallPurpose;
  params: Anthropic.MessageCreateParamsNonStreaming;
  timeoutMs: number;
  signal: AbortSignal;
};

/** The only seam to the model. Tests swap in a replay client; nothing else in the pipeline talks to the network. */
export interface LlmClient {
  create(call: LlmCall): Promise<Anthropic.Message>;
}

export class AnthropicLlmClient implements LlmClient {
  private readonly client: Anthropic;
  constructor(apiKey: string) {
    this.client = new Anthropic({ apiKey, maxRetries: 1 });
  }
  create(call: LlmCall): Promise<Anthropic.Message> {
    return this.client.messages.create(call.params, { signal: call.signal, timeout: call.timeoutMs });
  }
}

/** Transient infrastructure failure (network, 429, 5xx, timeout). The API should retry later; it is not the seller's fault. */
export class VerifierUnavailableError extends Error {
  constructor(message: string, readonly cause?: unknown) {
    super(message);
    this.name = "VerifierUnavailableError";
  }
}

/**
 * One budgeted model call. Reserves the worst case first (throws BudgetExceededError if it doesn't fit),
 * records the real cost from usage, and if the call fails after it may have been billed, records the
 * worst case as exposure instead of silently writing it off.
 */
export async function budgetedCall(
  llm: LlmClient,
  budget: ValuationBudget,
  call: Omit<LlmCall, "signal">,
  estInputTokens: number,
  parentSignal: AbortSignal,
  maxSearches = 0,
): Promise<Anthropic.Message> {
  const model = call.params.model;
  const worst = worstCaseCost(model, estInputTokens, call.params.max_tokens, maxSearches);
  budget.assertCanSpend(worst);
  const signal = AbortSignal.any([parentSignal, AbortSignal.timeout(call.timeoutMs)]);
  let msg: Anthropic.Message;
  try {
    msg = await llm.create({ ...call, signal });
  } catch (err) {
    budget.record({ purpose: call.purpose, model, usd: worst, exposure: true, inputTokens: 0, outputTokens: 0, searches: 0 });
    if (parentSignal.aborted) throw parentSignal.reason ?? err;
    if (err instanceof Anthropic.BadRequestError || err instanceof Anthropic.AuthenticationError || err instanceof Anthropic.PermissionDeniedError) {
      throw err; // configuration bugs: surface loudly
    }
    throw new VerifierUnavailableError(`model call ${call.purpose} failed`, err);
  }
  budget.record({
    purpose: call.purpose,
    model,
    usd: costOfUsage(model, msg.usage),
    exposure: false,
    inputTokens: msg.usage.input_tokens + (msg.usage.cache_read_input_tokens ?? 0) + (msg.usage.cache_creation_input_tokens ?? 0),
    outputTokens: msg.usage.output_tokens,
    searches: msg.usage.server_tool_use?.web_search_requests ?? 0,
  });
  return msg;
}

export function textOf(msg: Anthropic.Message): string {
  return msg.content
    .filter((b): b is Anthropic.TextBlock => b.type === "text")
    .map((b) => b.text)
    .join("");
}

/** Rough token estimate for text (no network call): ~3.5 chars per token, rounded up generously. */
export function estimateTextTokens(...parts: string[]): number {
  return Math.ceil(parts.reduce((n, p) => n + p.length, 0) / 3) + 50;
}
