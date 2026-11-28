import type Anthropic from "@anthropic-ai/sdk";
import { zodOutputFormat } from "@anthropic-ai/sdk/helpers/zod";
import type { ListingSubmission } from "@swap/contracts";
import type { ValuationBudget } from "../budget.ts";
import type { VerifierConfig } from "../config.ts";
import { budgetedCall, estimateTextTokens, textOf, type LlmClient } from "../llm.ts";
import type { PreparedImage } from "../media.ts";
import { VISION_SYSTEM, visionUserText } from "../prompts.ts";
import { cleanModelText } from "../safety.ts";
import { VisionSchema, type VisionOutput } from "../schemas.ts";

export type VisionResult = { kind: "ok"; output: VisionOutput } | { kind: "refusal" } | { kind: "invalid"; error: string };

/** Pass (a): one vision call with a structured-output schema, plus at most one repair retry. */
export async function runVisionPass(
  llm: LlmClient,
  budget: ValuationBudget,
  cfg: VerifierConfig,
  submission: ListingSubmission,
  images: PreparedImage[],
  signal: AbortSignal,
): Promise<VisionResult> {
  const content: Anthropic.ContentBlockParam[] = [];
  for (const img of images) {
    const at = img.kind === "video_frame" && img.atSeconds !== undefined ? ` at ${img.atSeconds}s` : "";
    content.push({ type: "text", text: `Image id: ${img.id} (${img.kind === "photo" ? "photo" : "video frame"}${at})` });
    content.push({ type: "image", source: { type: "base64", media_type: img.mediaType, data: img.base64 } });
  }
  const userText = visionUserText(submission, images.map((i) => i.id));
  content.push({ type: "text", text: userText });

  const estInput = images.reduce((n, i) => n + i.estTokens + 20, 0) + estimateTextTokens(VISION_SYSTEM, userText);
  const base: Anthropic.MessageCreateParamsNonStreaming = {
    model: cfg.models.vision,
    max_tokens: cfg.maxTokens.vision,
    system: [{ type: "text", text: VISION_SYSTEM, cache_control: { type: "ephemeral" } }],
    messages: [{ role: "user", content }],
    output_config: { effort: cfg.effort.vision, format: zodOutputFormat(VisionSchema) },
  };

  let msg = await budgetedCall(llm, budget, { purpose: "vision", params: base, timeoutMs: cfg.timeouts.visionMs }, estInput, signal);
  if (msg.stop_reason === "refusal") return { kind: "refusal" };
  let parsed = parseVision(msg);
  if (parsed.ok) return { kind: "ok", output: sanitizeVision(parsed.value, images) };

  // One repair retry. The failed answer is not replayed (it may be truncated); the error is described instead.
  const repair: Anthropic.MessageCreateParamsNonStreaming = {
    ...base,
    max_tokens: msg.stop_reason === "max_tokens" ? Math.round(cfg.maxTokens.vision * 1.5) : cfg.maxTokens.vision,
    messages: [
      {
        role: "user",
        content: [
          ...content,
          { type: "text", text: `A previous attempt could not be used (${parsed.error}). Reply with only the JSON report, keeping text fields short.` },
        ],
      },
    ],
  };
  msg = await budgetedCall(llm, budget, { purpose: "vision_repair", params: repair, timeoutMs: cfg.timeouts.visionMs }, estInput, signal);
  if (msg.stop_reason === "refusal") return { kind: "refusal" };
  parsed = parseVision(msg);
  return parsed.ok ? { kind: "ok", output: sanitizeVision(parsed.value, images) } : { kind: "invalid", error: parsed.error };
}

function parseVision(msg: Anthropic.Message): { ok: true; value: VisionOutput } | { ok: false; error: string } {
  if (msg.stop_reason === "max_tokens") return { ok: false, error: "output was cut off" };
  let json: unknown;
  try {
    json = JSON.parse(textOf(msg));
  } catch {
    return { ok: false, error: "output was not valid JSON" };
  }
  const r = VisionSchema.safeParse(json);
  return r.success ? { ok: true, value: r.data } : { ok: false, error: "output did not match the schema" };
}

/** Bound lengths and counts, and drop media ids the model made up. */
function sanitizeVision(v: VisionOutput, images: PreparedImage[]): VisionOutput {
  const ids = new Set(images.map((i) => i.id));
  const mid = (m: string | null) => (m && ids.has(m) ? m : null);
  return {
    ...v,
    identification: {
      ...v.identification,
      brand: v.identification.brand ? cleanModelText(v.identification.brand, 60) : null,
      model: v.identification.model ? cleanModelText(v.identification.model, 80) : null,
      productName: v.identification.productName ? cleanModelText(v.identification.productName, 120) : null,
      evidence: cleanModelText(v.identification.evidence, 200),
    },
    itemMismatchReason: v.itemMismatchReason ? cleanModelText(v.itemMismatchReason) : null,
    visibleDefects: v.visibleDefects
      .slice(0, 12)
      .map((d) => ({ ...d, description: cleanModelText(d.description, 160), mediaId: mid(d.mediaId) }))
      .filter((d) => d.description),
    contradictions: v.contradictions
      .slice(0, 6)
      .map((c) => ({ ...c, sellerClaim: cleanModelText(c.sellerClaim, 120), observed: cleanModelText(c.observed, 160), mediaId: mid(c.mediaId) })),
    mediaQuality: { usable: v.mediaQuality.usable, issues: v.mediaQuality.issues.slice(0, 4).map((i) => cleanModelText(i, 120)) },
    questionsForSeller: v.questionsForSeller.slice(0, 3).map((q) => cleanModelText(q, 200)).filter(Boolean),
  };
}
