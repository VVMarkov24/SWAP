import type { Generated } from "kysely";
import type { ListingStatus } from "@swap/contracts";

export type OfferStatus = "open" | "confirmed" | "handover" | "completed" | "declined" | "expired" | "canceled";
export type JobStatus = "queued" | "running" | "done" | "failed";

export interface TradersTable {
  id: string;
  display_name: string;
  is_test: number;
  token_hash: string;
  created_at: string;
}

export interface AccountsTable {
  id: string;
  trader_id: string;
  created_at: string;
}

export interface AccountIdentitiesTable {
  issuer: string;
  subject: string;
  account_id: string;
  created_at: string;
}

export interface ListingsTable {
  id: string;
  owner_id: string;
  status: ListingStatus;
  version: number;
  title: string;
  category: string;
  description: string;
  brand: string | null;
  model: string | null;
  purchase_price_amount: number | null;
  purchase_price_currency: string | null;
  purchase_date: string | null;
  usage_months: number | null;
  declared_defects: string; // JSON: DeclaredDefect[]
  locale: string | null;
  market_country: string | null;
  want_text: string;
  published_description: string | null;
  current_valuation_id: string | null;
  value_low: number | null;
  value_high: number | null;
  value_currency: string | null;
  value_confidence: string | null;
  created_at: string;
  updated_at: string;
  submitted_at: string | null;
  published_at: string | null;
}

export interface MediaTable {
  id: string;
  listing_id: string;
  kind: "photo" | "video" | "video_frame";
  mime_type: string;
  path: string; // relative to UPLOAD_DIR
  size_bytes: number;
  source_video_id: string | null;
  at_seconds: number | null;
  created_at: string;
}

export interface ValuationsTable {
  id: string;
  listing_id: string;
  listing_version: number;
  status: string;
  result_json: string;
  created_at: string;
}

export interface ValuationJobsTable {
  id: string;
  listing_id: string;
  listing_version: number;
  status: JobStatus;
  attempts: number;
  run_after: string;
  last_error: string | null;
  created_at: string;
  updated_at: string;
}

export interface ValuationReportsTable {
  id: string;
  listing_id: string;
  listing_version: number;
  valuation_id: string;
  reporter_id: string;
  reason: string;
  suggested_amount: number | null;
  suggested_currency: string | null;
  status: "queued" | "assessed" | "inconclusive";
  outcome: "plausible" | "not_supported" | "inconclusive" | null;
  rationale: string | null;
  created_at: string;
  assessed_at: string | null;
}

export interface EstimateReviewJobsTable {
  id: string;
  listing_id: string;
  listing_version: number;
  valuation_id: string;
  status: JobStatus;
  attempts: number;
  run_after: string;
  last_error: string | null;
  fresh_result_json: string | null;
  review_outcome: "plausible" | "not_supported" | "inconclusive" | null;
  review_rationale: string | null;
  created_at: string;
  updated_at: string;
}

export interface ListingWantsTable {
  listing_id: string;
  liked_listing_id: string;
  rank: number;
}

export interface OffersTable {
  id: string;
  signature: string;
  status: OfferStatus;
  size: number;
  declined_by: string | null;
  cancel_reason: string | null;
  max_value_gap: number | null;
  unestimated_legs: number;
  includes_test: number;
  handover_method: "meetup" | "delivery" | null;
  handover_json: string | null;
  created_at: string;
  expires_at: string;
  confirmed_at: string | null;
  completed_at: string | null;
  updated_at: string;
}

export interface OfferParticipantsTable {
  offer_id: string;
  trader_id: string;
  position: number;
  give_listing_id: string;
  receive_listing_id: string;
  give_to_id: string;
  receive_from_id: string;
  receive_rank: number;
  value_gap: number | null;
  decision: "pending" | "accepted";
  decided_at: string | null;
  handover_code: string | null;
  wrong_attempts: number;
  received_at: string | null;
}

export interface NotificationsTable {
  id: Generated<number>;
  trader_id: string;
  type: string;
  payload: string;
  created_at: string;
  read_at: string | null;
  pushed_at: string | null;
}

export interface Database {
  trader_safety: { trader_id: string; status: "active" | "suspended" | "deletion_pending" | "deleted"; updated_at: string };
  listing_moderation: { listing_id: string; hidden: number; updated_at: string };
  trader_blocks: { blocker_id: string; blocked_id: string; created_at: string };
  safety_reports: { id: string; reporter_id: string; target_type: "trader" | "listing"; target_id: string; reason: string; created_at: string };
  ai_spend: { id: Generated<number>; day: string; owner_id: string; reserved_usd: number; actual_usd: number | null };
  deleted_media: { path: string };
  account_deletion_requests: { trader_id: string; receipt_hash: string; status: "pending" | "completed"; requested_at: string; completed_at: string | null };
  trader_preferences: { trader_id: string; wants_json: string | null; courier_json: string | null; cooldown_until: string | null };
  custody_deliveries: { offer_id: string; version: number; state_json: string; updated_at: string };
  custody_events: { event_id: string; offer_id: string; actor_id: string | null; type: string; request_json: string; created_at: string };
  traders: TradersTable;
  accounts: AccountsTable;
  account_identities: AccountIdentitiesTable;
  listings: ListingsTable;
  media: MediaTable;
  valuations: ValuationsTable;
  valuation_jobs: ValuationJobsTable;
  valuation_reports: ValuationReportsTable;
  estimate_review_jobs: EstimateReviewJobsTable;
  listing_wants: ListingWantsTable;
  offers: OffersTable;
  offer_participants: OfferParticipantsTable;
  notifications: NotificationsTable;
}
