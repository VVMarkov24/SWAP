export const NOTIFICATION_TYPES = [
  "valuation_ready",
  "needs_more_info",
  "listing_rejected",
  "valuation_failed",
  "valuation_report_reviewed",
  "offer_new",
  "offer_accepted_by_other", // another participant accepted an offer you are in
  "offer_confirmed",
  "offer_canceled",
  "offer_declined",
  "offer_expired",
  "handover_updated",
  "handover_code_ready",
  "handover_received",
  "offer_completed",
] as const;

export type NotificationType = (typeof NOTIFICATION_TYPES)[number];
