import type Anthropic from "@anthropic-ai/sdk";
import { zodOutputFormat } from "@anthropic-ai/sdk/helpers/zod";
import type { ListingSubmission } from "@swap/contracts";
import type { ValuationBudget } from "../budget.ts";
import type { VerifierConfig } from "../config.ts";
import { checkNoNewFacts, type FactCheckResult } from "../factcheck.ts";
import { budgetedCall, estimateTextTokens, textOf, type LlmClient } from "../llm.ts";
import { POLISH_SYSTEM, polishUserText } from "../prompts.ts";
import { PolishSchema } from "../schemas.ts";

export type PolishResult = { text?: string; check?: FactCheckResult };

/** Pass (d): optional rewrite on the cheap model, kept only if it passes the no-new-facts check. */
export async function runPolishPass(
  llm: LlmClient,
  budget: ValuationBudget,
  cfg: VerifierConfig,
  submission: ListingSubmission,
  visibleDefects: string[],
  identity: string[],
  signal: AbortSignal,
): Promise<PolishResult> {
  const userText = polishUserText(submission, visibleDefects);
  const params: Anthropic.MessageCreateParamsNonStreaming = {
    model: cfg.models.light,
    max_tokens: cfg.maxTokens.light,
    system: POLISH_SYSTEM,
    messages: [{ role: "user", content: userText }],
    output_config: { effort: "low", format: zodOutputFormat(PolishSchema) },
  };
  const msg = await budgetedCall(llm, budget, { purpose: "polish", params, timeoutMs: cfg.timeouts.lightMs }, estimateTextTokens(POLISH_SYSTEM, userText), signal);
  if (msg.stop_reason !== "end_turn") return {};
  let text: string;
  try {
    const r = PolishSchema.safeParse(JSON.parse(textOf(msg)));
    if (!r.success) return {};
    text = r.data.description.trim();
  } catch {
    return {};
  }
  const sources = [
    submission.title,
    submission.description,
    submission.brand ?? "",
    submission.model ?? "",
    ...submission.declaredDefects.map((d) => d.description),
    ...visibleDefects,
    ...identity,
  ];
  const check = checkNoNewFacts(text, sources, submission.declaredDefects.map((d) => d.description));
  return check.ok ? { text, check } : { check };
}
