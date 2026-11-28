import { z } from "zod";
import { UUID_RE } from "./context";

export const idParam = z.string().regex(UUID_RE, "must be a UUID");

const trimmed = (max: number, min = 0) => z.string().trim().min(min).max(max);

const money = z.object({
  amount: z.number().positive().max(10_000_000),
  currency: z
    .string()
    .length(3)
    .transform((s) => s.toUpperCase()),
});

const listingFields = {
  title: trimmed(120, 3),
  category: trimmed(40, 2).transform((s) => s.toLowerCase()),
  description: trimmed(4000),
  brand: trimmed(80, 1),
  model: trimmed(80, 1),
  purchasePrice: money,
  /** YYYY-MM or YYYY-MM-DD. */
  purchaseDate: z.string().regex(/^\d{4}-(0[1-9]|1[0-2])(-(0[1-9]|[12]\d|3[01]))?$/, "use YYYY-MM or YYYY-MM-DD"),
  usageMonths: z.number().int().min(0).max(1200),
  declaredDefects: z.array(z.object({ description: trimmed(500, 1) }).strict()).max(30),
  locale: z.string().regex(/^[a-z]{2}-[A-Z]{2}$/, "use e.g. bg-BG or en-GB"),
  marketCountry: z.string().regex(/^[A-Z]{2}$/, "use ISO 3166-1 alpha-2, e.g. BG"),
};

export const createListingSchema = z
  .object({
    title: listingFields.title,
    category: listingFields.category.default("other"),
    description: listingFields.description.default(""),
    brand: listingFields.brand.optional(),
    model: listingFields.model.optional(),
    purchasePrice: listingFields.purchasePrice.optional(),
    purchaseDate: listingFields.purchaseDate.optional(),
    usageMonths: listingFields.usageMonths.optional(),
    declaredDefects: listingFields.declaredDefects.default([]),
    locale: listingFields.locale.optional(),
    marketCountry: listingFields.marketCountry.optional(),
  })
  .strict();
export type CreateListingInput = z.infer<typeof createListingSchema>;

/** Any field may be changed; optional ones may be cleared with null. */
export const patchListingSchema = z
  .object({
    title: listingFields.title,
    category: listingFields.category,
    description: listingFields.description,
    brand: listingFields.brand.nullable(),
    model: listingFields.model.nullable(),
    purchasePrice: listingFields.purchasePrice.nullable(),
    purchaseDate: listingFields.purchaseDate.nullable(),
    usageMonths: listingFields.usageMonths.nullable(),
    declaredDefects: listingFields.declaredDefects,
    locale: listingFields.locale.nullable(),
    marketCountry: listingFields.marketCountry.nullable(),
  })
  .partial()
  .strict()
  .refine((o) => Object.keys(o).length > 0, "provide at least one field");
export type PatchListingInput = z.infer<typeof patchListingSchema>;

export const approveSchema = z
  .object({
    /** Publish the AI-polished description instead of the original text. */
    useSuggestedDescription: z.boolean().default(false),
    /** Or publish your own edit of the description. Wins over useSuggestedDescription. */
    description: trimmed(4000, 1).optional(),
  })
  .strict();

export const wantsSchema = z
  .object({
    /** Ranked, best first. Only published listings of other traders. */
    likes: z.array(idParam).max(50),
    request: trimmed(500).default(""),
  })
  .strict();

export const deviceAuthSchema = z.object({ displayName: trimmed(40, 1).optional() }).strict();

export const handoverSchema = z.discriminatedUnion("method", [
  z
    .object({
      method: z.literal("meetup"),
      place: trimmed(200, 2),
      at: z.iso.datetime({ offset: true }),
    })
    .strict(),
  // Delivery is a placeholder: no carrier integration yet. Fields are free text kept for later.
  z
    .object({
      method: z.literal("delivery"),
      carrier: trimmed(80).optional(),
      note: trimmed(500).optional(),
    })
    .strict(),
]);
export type HandoverInput = z.infer<typeof handoverSchema>;

export const receiveSchema = z.object({ code: z.string().regex(/^\d{4}$/, "code is 4 digits") }).strict();

export const listQuerySchema = z.object({
  limit: z.coerce.number().int().min(1).max(50).default(20),
  cursor: z.string().max(200).optional(),
  category: trimmed(40).optional(),
  q: trimmed(80).optional(),
});

export const notificationsQuerySchema = z.object({
  after: z.coerce.number().int().min(0).default(0),
  limit: z.coerce.number().int().min(1).max(200).default(50),
  unread: z.enum(["true", "false"]).optional(),
});

export const valuationReportSchema = z.object({
  reason: trimmed(1000, 8),
  suggestedAmount: z.number().finite().positive().max(10_000_000).optional(),
}).strict();

export const valuationReportsQuerySchema = z.object({
  status: z.enum(["queued", "assessed", "inconclusive"]).optional(),
  limit: z.coerce.number().int().min(1).max(100).default(50),
});

export const markReadSchema = z.object({ upToId: z.number().int().min(1) }).strict();

export const offersQuerySchema = z.object({
  status: z.enum(["open", "confirmed", "handover", "completed", "declined", "expired", "canceled"]).optional(),
});
