import { mkdtemp, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import path from "node:path";
import type Anthropic from "@anthropic-ai/sdk";
import sharp from "sharp";
import type { ListingSubmission } from "@swap/contracts";
import type { CallPurpose, LlmCall, LlmClient } from "../src/llm.ts";
import type { VisionOutput } from "../src/schemas.ts";

/**
 * Offline replay. Responses are hand-authored in the Messages API response shape (not captured from live
 * runs: no key was available). The replay client fails the test if the pipeline makes a call nobody recorded.
 */
export class ReplayLlm implements LlmClient {
  readonly calls: LlmCall[] = [];
  constructor(private readonly queues: Partial<Record<CallPurpose, Anthropic.Message[]>>) {}
  async create(call: LlmCall): Promise<Anthropic.Message> {
    this.calls.push(call);
    const next = this.queues[call.purpose]?.shift();
    if (!next) throw new Error(`unexpected model call: ${call.purpose}`);
    return next;
  }
  count(p?: CallPurpose): number {
    return this.calls.filter((c) => !p || c.purpose === p).length;
  }
}

export function msg(content: unknown[], stop = "end_turn", usage: Partial<Anthropic.Usage> = {}): Anthropic.Message {
  return {
    id: "msg_replay",
    type: "message",
    role: "assistant",
    model: "replay",
    content,
    stop_reason: stop,
    stop_sequence: null,
    usage: { input_tokens: 12000, output_tokens: 2500, cache_creation_input_tokens: 0, cache_read_input_tokens: 0, server_tool_use: null, ...usage },
  } as unknown as Anthropic.Message;
}

export const visionMsg = (v: VisionOutput) => msg([{ type: "text", text: JSON.stringify(v) }]);

export function vision(over: Partial<VisionOutput> = {}): VisionOutput {
  return {
    identification: { brand: "Sony", model: "WH-1000XM5", productName: "Sony WH-1000XM5 wireless headphones", category: "audio", confidence: "high", evidence: "logo and model on the band" },
    mediaMatchesDescription: "yes",
    itemMismatchReason: null,
    visibleDefects: [{ description: "small scuff on the headband", severity: "cosmetic", mediaId: "p1" }],
    contradictions: [],
    conditionGrade: "good",
    safety: { verdict: "ok", kind: "none" },
    mediaQuality: { usable: true, issues: [] },
    sellerTextContainsInstructions: false,
    questionsForSeller: [],
    ...over,
  };
}

export type Page = { url: string; title: string; text: string };
export type Offer = { url: string; price: number; currency?: string; quote: string; productTitle?: string; condition?: string };

/** A search turn: web_search results, fetched pages (with text), then a summary + JSON block. */
export function priceMsg(pages: Page[], offers: Offer[], launchPrice: unknown = null): Anthropic.Message {
  const json = {
    offers: offers.map((o) => ({
      url: o.url,
      sellerName: new URL(o.url).hostname,
      productTitle: o.productTitle ?? "Sony WH-1000XM5",
      price: o.price,
      currency: o.currency ?? "EUR",
      condition: o.condition ?? "new",
      quote: o.quote,
    })),
    launchPrice,
  };
  return msg(
    [
      { type: "server_tool_use", id: "srv_1", name: "web_search", input: { query: "Sony WH-1000XM5 цена" } },
      {
        type: "web_search_tool_result",
        tool_use_id: "srv_1",
        content: pages.map((p) => ({ type: "web_search_result", url: p.url, title: p.title, encrypted_content: "enc", page_age: null })),
      },
      ...pages.flatMap((p, i) => [
        { type: "server_tool_use", id: `srv_f${i}`, name: "web_fetch", input: { url: p.url } },
        {
          type: "web_fetch_tool_result",
          tool_use_id: `srv_f${i}`,
          content: {
            type: "web_fetch_result",
            url: p.url,
            retrieved_at: "2026-11-28T09:00:00Z",
            content: { type: "document", title: p.title, citations: { enabled: true }, source: { type: "text", media_type: "text/plain", data: p.text } },
          },
        },
      ]),
      { type: "text", text: `Found prices.\n\`\`\`json\n${JSON.stringify(json)}\n\`\`\`` },
    ],
    "end_turn",
    { input_tokens: 40000, output_tokens: 1500, server_tool_use: { web_search_requests: 2, web_fetch_requests: pages.length } },
  );
}

export const polishMsg = (description: string) => msg([{ type: "text", text: JSON.stringify({ description }) }], "end_turn", { input_tokens: 800, output_tokens: 200 });

export const SHOPS: Page[] = [
  { url: "https://www.technopolis.bg/bg/slushalki/sony-wh-1000xm5", title: "Слушалки Sony WH-1000XM5 | Technopolis", text: "Слушалки SONY WH-1000XM5 Black. Цена: 349,00 € с ДДС. Наличен." },
  { url: "https://www.emag.bg/sony-wh-1000xm5/pd/X1", title: "Sony WH-1000XM5 - eMAG.bg", text: "Безжични слушалки Sony WH-1000XM5. 359,99 € Добави в количката" },
  { url: "https://www.ozone.bg/product/sony-wh-1000xm5", title: "Sony WH-1000XM5 | Ozone.bg", text: "Sony WH-1000XM5 - 339 EUR, доставка до 2 дни" },
];
export const SHOP_OFFERS: Offer[] = [
  { url: SHOPS[0]!.url, price: 349, quote: "Цена: 349,00 € с ДДС" },
  { url: SHOPS[1]!.url, price: 359.99, quote: "359,99 €" },
  { url: SHOPS[2]!.url, price: 339, quote: "Sony WH-1000XM5 - 339 EUR" },
];

/** Renders simple placeholder PNGs locally (no downloaded images). */
export async function makeImages(): Promise<string> {
  const dir = await mkdtemp(path.join(tmpdir(), "verifier-fixtures-"));
  const svg = (label: string, scratch: boolean) =>
    Buffer.from(
      `<svg xmlns="http://www.w3.org/2000/svg" width="1600" height="1200"><rect width="100%" height="100%" fill="#eee"/>` +
        `<rect x="500" y="300" width="600" height="600" rx="80" fill="#222"/><text x="800" y="1050" font-size="64" text-anchor="middle">${label}</text>` +
        (scratch ? `<line x1="600" y1="400" x2="900" y2="500" stroke="#c00" stroke-width="8"/>` : "") +
        `</svg>`,
    );
  await writeFile(path.join(dir, "p1.png"), await sharp(svg("SONY WH-1000XM5", false)).png().toBuffer());
  await writeFile(path.join(dir, "p2.png"), await sharp(svg("SONY WH-1000XM5 back", true)).png().toBuffer());
  await writeFile(path.join(dir, "f1.png"), await sharp(svg("frame 2s", false)).png().toBuffer());
  await writeFile(path.join(dir, "broken.png"), "not an image");
  return dir;
}

export function submission(over: Partial<ListingSubmission> = {}): ListingSubmission {
  return {
    listingId: "L1",
    ownerId: "owner-a",
    title: "Sony WH-1000XM5 headphones",
    category: "Electronics / audio",
    description: "Sony WH-1000XM5 headphones, bought September 2025. Small scuff on headband. Comes with case and cable.",
    brand: "Sony",
    model: "WH-1000XM5",
    purchaseDate: "2025-09",
    declaredDefects: [{ description: "Small scuff on headband" }],
    media: [
      { id: "p1", kind: "photo", mimeType: "image/png", uri: "p1.png" },
      { id: "p2", kind: "photo", mimeType: "image/png", uri: "p2.png" },
      { id: "v1", kind: "video", mimeType: "video/quicktime", uri: "v1.mov" },
      { id: "f1", kind: "video_frame", mimeType: "image/png", uri: "f1.png", sourceVideoId: "v1", atSeconds: 2 },
    ],
    marketCountry: "BG",
    ...over,
  };
}
