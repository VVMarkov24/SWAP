import { readFile } from "node:fs/promises";
import path from "node:path";
import { z } from "zod";
import type { ListingSubmission } from "@swap/contracts";
import { createValuationProvider } from "./index.ts";

/**
 * pnpm -C services --filter @swap/verifier valuate <submission.json>
 * Relative media paths resolve against the submission file's folder (unless VERIFIER_MEDIA_ROOT is set).
 * Without ANTHROPIC_API_KEY this runs the deterministic mock and spends nothing.
 */
const Money = z.object({ amount: z.number(), currency: z.string() });
const SubmissionSchema = z.object({
  listingId: z.string(),
  ownerId: z.string(),
  title: z.string(),
  category: z.string(),
  description: z.string(),
  brand: z.string().optional(),
  model: z.string().optional(),
  purchasePrice: Money.optional(),
  purchaseDate: z.string().optional(),
  usageMonths: z.number().optional(),
  declaredDefects: z.array(z.object({ description: z.string() })),
  media: z.array(
    z.object({
      id: z.string(),
      kind: z.enum(["photo", "video", "video_frame"]),
      mimeType: z.string(),
      uri: z.string(),
      sourceVideoId: z.string().optional(),
      atSeconds: z.number().optional(),
    }),
  ),
  locale: z.string().optional(),
  marketCountry: z.string().optional(),
});

async function main(): Promise<void> {
  const file = process.argv[2];
  if (!file) {
    process.stderr.write("usage: valuate <submission.json>\n");
    process.exit(2);
  }
  // pnpm --filter runs scripts inside the package folder; INIT_CWD is where the user typed the command.
  const abs = path.resolve(process.env.INIT_CWD ?? process.cwd(), file);
  const submission: ListingSubmission = SubmissionSchema.parse(JSON.parse(await readFile(abs, "utf8")));
  const env = { ...process.env, VERIFIER_MEDIA_ROOT: process.env.VERIFIER_MEDIA_ROOT ?? path.dirname(abs) };
  const provider = createValuationProvider(env, {
    onRunComplete: (m) => process.stderr.write(`cost $${m.costUsd.toFixed(4)} (+$${m.exposureUsd.toFixed(4)} exposure), ${m.calls.length} call(s), ${m.durationMs} ms\n`),
  });
  process.stderr.write(`provider: ${provider.kind}\n`);
  const ac = new AbortController();
  process.once("SIGINT", () => ac.abort(new Error("interrupted")));
  const result = await provider.valuate(submission, { signal: ac.signal });
  process.stdout.write(`${JSON.stringify(result, null, 2)}\n`);
}

main().catch((err: unknown) => {
  process.stderr.write(`${err instanceof Error ? `${err.name}: ${err.message}` : String(err)}\n`);
  process.exit(1);
});
