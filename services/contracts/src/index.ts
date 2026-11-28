/**
 * Shared contract between the SWAP API (`services/api`) and the AI verifier (`services/verifier`).
 * Change it only in a dedicated commit, and update both sides together.
 */

export type Money = { amount: number; currency: string }; // ISO 4217, e.g. "EUR", "BGN"
export type MoneyRange = { low: number; high: number; currency: string };

export type MediaKind = "photo" | "video" | "video_frame";
export type MediaAsset = {
  id: string;
  kind: MediaKind;
  mimeType: string;
  /** Local path or URL the verifier can read. Video frames are extracted on the client or by the API. */
  uri: string;
  /** For video_frame: source video id and timestamp (s). */
  sourceVideoId?: string;
  atSeconds?: number;
};

export type DeclaredDefect = { description: string };

/** What the seller submits. Everything after `title` is optional so a minimal listing is still possible. */
export type ListingSubmission = {
  listingId: string;
  ownerId: string;
  title: string;
  category: string;
  description: string;
  brand?: string;
  model?: string;
  purchasePrice?: Money;
  /** ISO date (YYYY-MM or YYYY-MM-DD) or months of use, whichever the seller knows. */
  purchaseDate?: string;
  usageMonths?: number;
  declaredDefects: DeclaredDefect[];
  media: MediaAsset[];
  locale?: string; // "bg-BG", "en-GB"
  marketCountry?: string; // ISO 3166-1, used for price search, default "BG"
};

export type PriceSource = { title: string; url: string; price?: Money; retrievedAt: string };

export type DetectedDefect = {
  description: string;
  source: "photo" | "video" | "text";
  severity: "cosmetic" | "minor" | "major";
  /** Media id where it is visible, if any. */
  mediaId?: string;
};

export type ValuationStatus =
  | "ok" // estimate ready for the owner to review
  | "needs_more_info" // e.g. model not identifiable, video missing, contradictions
  | "rejected"; // prohibited / unsafe / not a physical item

export type ValuationResult = {
  status: ValuationStatus;
  identifiedProduct?: { brand?: string; model?: string; confidence: "low" | "medium" | "high" };
  /** Current new/retail price found on the web, with sources. Absent if nothing reliable was found. */
  currentNewPrice?: MoneyRange & { sources: PriceSource[] };
  /** Best guess at what the owner paid, if not provided. */
  estimatedPurchasePrice?: MoneyRange;
  /** Estimated value of the item in its current condition. Used as a matching band, never shown as a guarantee. */
  estimatedValue?: MoneyRange;
  confidence: "low" | "medium" | "high";
  /** Short, human-readable explanation of how the range was reached. */
  reasoning: string;
  detectedDefects: DetectedDefect[];
  /** Differences between what the seller wrote and what the media shows. */
  mismatches: string[];
  /** Optional AI-polished description. Never adds facts that are not in the submission or media. */
  suggestedDescription?: string;
  /** Questions to ask the seller when status is needs_more_info. */
  questionsForSeller?: string[];
  rejectionReason?: string;
  model: string; // model id used, or "mock"
  createdAt: string;
};

export interface ValuationProvider {
  valuate(submission: ListingSubmission, opts?: { signal?: AbortSignal; bypassCache?: boolean }): Promise<ValuationResult>;
}

/** Listing lifecycle owned by the API. */
export type ListingStatus =
  | "draft"
  | "submitted"
  | "valuating"
  | "needs_more_info"
  | "awaiting_owner_approval"
  | "published"
  | "rejected"
  | "reserved"
  | "swapped"
  | "withdrawn";
