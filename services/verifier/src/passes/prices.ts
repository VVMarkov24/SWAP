import type Anthropic from "@anthropic-ai/sdk";
import { zodOutputFormat } from "@anthropic-ai/sdk/helpers/zod";
import type { ValuationBudget } from "../budget.ts";
import type { VerifierConfig } from "../config.ts";
import { collectEvidence, verifyOffers, type GroundedOffer, type RejectedOffer } from "../grounding.ts";
import { budgetedCall, estimateTextTokens, textOf, type LlmClient } from "../llm.ts";
import { PRICE_REPAIR_SYSTEM, PRICE_SYSTEM, escapeForTag, priceUserText } from "../prompts.ts";
import { PriceReportSchema, type PriceReport } from "../schemas.ts";

export type PriceResult = {
  offers: GroundedOffer[];
  rejected: RejectedOffer[];
  launchPrice?: number;
  /** Why no price was produced, for the reasoning text. */
  failure?: "refusal" | "unparseable" | "no_offers" | "incomplete" | "tool_error";
};

const TIMEZONE: Record<string, string> = { BG: "Europe/Sofia", GR: "Europe/Athens", RO: "Europe/Bucharest", DE: "Europe/Berlin", GB: "Europe/London" };

/**
 * Pass (b): one search turn with the server-side web_search and web_fetch tools (basic versions, so the
 * raw result blocks come back and the grounding filter can check every number), bounded by max_uses,
 * pause_turn continuations and the budget. Then deterministic verification of every offer.
 */
export async function runPricePass(
  llm: LlmClient,
  budget: ValuationBudget,
  cfg: VerifierConfig,
  target: { productName: string; brand?: string; model?: string; market: string; currency: string },
  signal: AbortSignal,
  now: () => Date,
): Promise<PriceResult> {
  const domains = cfg.search.allowedDomains.length
    ? { allowed_domains: cfg.search.allowedDomains }
    : cfg.search.blockedDomains.length
      ? { blocked_domains: cfg.search.blockedDomains }
      : {};
  const tools: Anthropic.ToolUnion[] = [
    {
      type: "web_search_20250305",
      name: "web_search",
      max_uses: cfg.search.maxSearches,
      user_location: { type: "approximate", country: target.market, timezone: TIMEZONE[target.market] ?? null },
      ...domains,
    },
    {
      type: "web_fetch_20250910",
      name: "web_fetch",
      max_uses: cfg.search.maxFetches,
      citations: { enabled: true },
      max_content_tokens: cfg.search.maxContentTokens,
      ...domains,
    },
  ];
  const userText = priceUserText(target);
  const messages: Anthropic.MessageParam[] = [{ role: "user", content: userText }];
  // Search results and fetched pages are re-read on each server-side iteration; assume twice their size.
  const estInput =
    2 * (estimateTextTokens(PRICE_SYSTEM, userText) + cfg.search.maxSearches * 8000 + cfg.search.maxFetches * cfg.search.maxContentTokens);

  const responses: Anthropic.Message[] = [];
  for (let turn = 0; turn <= cfg.maxPauseContinuations; turn++) {
    const params: Anthropic.MessageCreateParamsNonStreaming = {
      model: cfg.models.search,
      max_tokens: cfg.maxTokens.search,
      system: [{ type: "text", text: PRICE_SYSTEM, cache_control: { type: "ephemeral" } }],
      tools,
      messages,
      output_config: { effort: cfg.effort.search },
    };
    const msg = await budgetedCall(
      llm,
      budget,
      { purpose: turn === 0 ? "prices" : "prices_continue", params, timeoutMs: cfg.timeouts.searchMs },
      estInput,
      signal,
      cfg.search.maxSearches,
    );
    responses.push(msg);
    if (msg.stop_reason !== "pause_turn") break;
    // Resume the paused server-side loop: send the assistant turn back unchanged, no extra user text.
    messages.push({ role: "assistant", content: msg.content as unknown as Anthropic.ContentBlockParam[] });
  }

  const last = responses[responses.length - 1]!;
  if (last.stop_reason === "refusal") return { offers: [], rejected: [], failure: "refusal" };

  // A paused server-side turn is incomplete until it ends naturally. Never publish or repair
  // partial JSON from an exhausted continuation budget, token limit, or other stop reason.
  if (last.stop_reason !== "end_turn") return { offers: [], rejected: [], failure: "incomplete" };

  const finalText = textOf(last);
  let report = parsePriceReport(finalText);
  if (!report) report = await repairPriceReport(llm, budget, cfg, finalText, signal);
  if (!report) return { offers: [], rejected: [], failure: hasToolErrors(responses) ? "tool_error" : "unparseable" };

  const evidence = collectEvidence(responses);
  const v = verifyOffers(report, evidence, { model: target.model, targetCurrency: target.currency, fallbackRetrievedAt: now().toISOString() });
  return {
    offers: v.accepted,
    rejected: v.rejected,
    launchPrice: v.launchPrice,
    failure: v.accepted.length ? undefined : hasToolErrors(responses) ? "tool_error" : "no_offers",
  };
}

function hasToolErrors(messages: Anthropic.Message[]): boolean {
  return messages.some((message) => message.content.some((block) =>
    block.type === "web_search_tool_result" && !Array.isArray(block.content)
    || block.type === "web_fetch_tool_result" && block.content.type === "web_fetch_tool_result_error",
  ));
}

export function parsePriceReport(text: string): PriceReport | undefined {
  const fenced = [...text.matchAll(/```json\s*([\s\S]*?)```/g)].pop()?.[1];
  const candidate = fenced ?? text.slice(text.indexOf('{"offers"'));
  if (!candidate || candidate.indexOf("{") < 0) return undefined;
  try {
    const r = PriceReportSchema.safeParse(JSON.parse(candidate.trim()));
    return r.success ? r.data : undefined;
  } catch {
    return undefined;
  }
}

/** Repair = cheap extraction of the final note into the schema. Grounding still checks every offer afterwards. */
async function repairPriceReport(
  llm: LlmClient,
  budget: ValuationBudget,
  cfg: VerifierConfig,
  finalText: string,
  signal: AbortSignal,
): Promise<PriceReport | undefined> {
  if (!finalText.trim()) return undefined;
  const note = `<note>${escapeForTag(JSON.stringify(finalText.slice(0, 8000)))}</note>`;
  const params: Anthropic.MessageCreateParamsNonStreaming = {
    model: cfg.models.light,
    max_tokens: cfg.maxTokens.light,
    system: PRICE_REPAIR_SYSTEM,
    messages: [{ role: "user", content: note }],
    output_config: { effort: "low", format: zodOutputFormat(PriceReportSchema) },
  };
  const msg = await budgetedCall(llm, budget, { purpose: "prices_repair", params, timeoutMs: cfg.timeouts.lightMs }, estimateTextTokens(PRICE_REPAIR_SYSTEM, note), signal);
  if (msg.stop_reason !== "end_turn") return undefined;
  try {
    const r = PriceReportSchema.safeParse(JSON.parse(textOf(msg)));
    return r.success ? r.data : undefined;
  } catch {
    return undefined;
  }
}
