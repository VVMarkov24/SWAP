import { randomUUID } from "node:crypto";
import { z } from "zod";
import type { AppContext, Tx } from "../context";
import { iso, withTx } from "../context";
import type { CustodyPilot } from "../config";
import type { OffersTable, OfferParticipantsTable } from "../db/types";
import { AppError, conflict, notFound } from "../errors";
import { idParam } from "../schemas";

import { refreshMarketplace } from "./matching";
import { canonicalProfile, getCourierProfile, saveProfile } from "./preferences";

const text = (max: number) => z.string().trim().min(1).max(max);
const fullConsentSchema = z.object({
  termsVersion: text(100),
  pickupOffice: z.object({ carrier: text(80), officeId: text(100), officeName: text(200) }).strict(),
  contactName: text(150), phone: text(40),
}).strict();
export const deliveryConsentSchema = z.union([fullConsentSchema, z.object({ termsVersion: text(100) }).strict()]);
export type DeliveryConsent = z.infer<typeof fullConsentSchema>;
const shipment = { carrier: text(80), trackingNumber: text(150), instructions: text(2000) };
const base = { eventId: idParam, expectedVersion: z.number().int().min(0), note: text(2000) };
export const deliveryEventSchema = z.discriminatedUnion("type", [
  z.object({ ...base, type: z.literal("inbound_label"), traderId: idParam, ...shipment }).strict(),
  z.object({ ...base, type: z.literal("received"), traderId: idParam }).strict(),
  z.object({ ...base, type: z.literal("passed"), traderId: idParam }).strict(),
  z.object({ ...base, type: z.literal("issue"), traderId: idParam.optional() }).strict(),
  z.object({ ...base, type: z.literal("release") }).strict(),
  z.object({ ...base, type: z.literal("fees_approved"), payments: z.array(z.object({ traderId: idParam, basis: z.enum(["paid", "waived"]), reference: text(300), amount: z.number().nonnegative(), currency: z.string().regex(/^[A-Z]{3}$/) }).strict()).min(3).max(5) }).strict(),
  z.object({ ...base, type: z.literal("recovered"), traderId: idParam }).strict(),
  z.object({ ...base, type: z.literal("outbound"), traderId: idParam, ...shipment }).strict(),
  z.object({ ...base, type: z.literal("delivered"), traderId: idParam }).strict(),
  z.object({ ...base, type: z.literal("return_label"), traderId: idParam, ...shipment }).strict(),
  z.object({ ...base, type: z.literal("returned"), traderId: idParam }).strict(),
  z.object({ ...base, type: z.literal("not_sent"), traderId: idParam }).strict(),
]);
export type DeliveryEvent = z.infer<typeof deliveryEventSchema>;
export type Parcel = { status: "awaiting_label" | "inbound" | "received" | "passed" | "outbound" | "delivered" | "return_pending" | "returning" | "returned" | "not_sent"; carrier?: string; trackingNumber?: string; instructions?: string; updatedAt?: string };
type Phase = "awaiting_consent" | "collecting" | "released" | "returning" | "returned" | "completed" | "exception";
type Consent = DeliveryConsent & { consentedAt: string };
export type CustodyState = {
  terms: Omit<CustodyPilot, "staffed" | "traderIds">;
  phase: Phase;
  consents: Record<string, Consent>;
  parcels: Record<string, Parcel>;
  intakeDeadlineAt?: string;
  issueReason?: string;
  feesApprovedAt?: string;
};
const readState = (json: string): CustodyState => JSON.parse(json) as CustodyState;
const count = (r: { numUpdatedRows: bigint } | undefined) => Number(r?.numUpdatedRows ?? 0n);

export function isLegacyHandover(offer: OffersTable): boolean {
  return offer.handover_method !== null && offer.status !== "open" &&
    !(offer.handover_json && (JSON.parse(offer.handover_json) as { custodyHub?: boolean }).custodyHub);
}
function availability(ctx: AppContext, offer: OffersTable, ps: OfferParticipantsTable[]) {
  if (offer.size === 2) return "Two-person courier swaps are unavailable until paired return and Open/Test are verified with the carrier.";
  if (offer.size < 3 || offer.size > 5) return "The staffed custody pilot supports three to five people.";
  if (!ctx.config.custodyPilot || ctx.config.adminTraderIds.length === 0) return "The staffed SWAP custody hub pilot is not enabled. No parcels should be sent.";
  if (ctx.config.custodyPilot.traderIds.length > 0 && ps.some((p) => !ctx.config.custodyPilot!.traderIds.includes(p.trader_id))) return "This swap includes a trader outside the configured custody pilot.";
  return undefined;
}
function publicTerms(pilot: CustodyPilot): CustodyState["terms"] {
  const { staffed: _staffed, traderIds: _traderIds, ...terms } = pilot;
  return terms;
}
export async function deliveryView(ctx: AppContext, offer: OffersTable, ps: OfferParticipantsTable[], viewerId: string) {
  if (isLegacyHandover(offer)) return { mode: "legacy" as const, available: true, consentedCount: 0, canCancel: ["confirmed", "handover"].includes(offer.status) && ps.every((p) => !p.received_at) };
  const row = await ctx.db.selectFrom("custody_deliveries").selectAll().where("offer_id", "=", offer.id).executeTakeFirst();
  const state = row ? readState(row.state_json) : undefined;
  // Operations must remain visible during a pilot shutdown so the hub can return parcels.
  const active = state && offer.status !== "open";
  const reason = !state && ["confirmed", "handover"].includes(offer.status)
    ? "This historical swap has no arranged courier handover. Cancel it safely and create a new pilot offer."
    : availability(ctx, offer, ps);
  if (!active && reason) return { mode: "unavailable" as const, available: false, reason, consentedCount: 0, canCancel: !row && ["confirmed", "handover"].includes(offer.status) && ps.every((p) => !p.received_at) };
  const me = ps.find((p) => p.trader_id === viewerId)!;
  const consent = state?.consents[viewerId];
  return {
    mode: "custody_hub" as const, available: !reason, reason, canCancel: !!state && state.phase === "collecting" && Object.values(state.parcels).every((p) => p.status === "awaiting_label"),
    terms: state?.terms ?? publicTerms(ctx.config.custodyPilot!),
    phase: state?.phase ?? "awaiting_consent", version: row?.version ?? 0,
    consentedCount: Object.keys(state?.consents ?? {}).length,
    intakeDeadlineAt: state?.intakeDeadlineAt, issueReason: state?.issueReason,
    you: { consented: !!consent, receiptAcknowledged: me.received_at !== null, canAcknowledge: state?.phase === "released" && state.parcels[me.receive_from_id]?.status === "delivered" && me.received_at === null, pickupOffice: consent?.pickupOffice,
      giveParcel: publicOutgoing(state?.parcels[viewerId]), receiveParcel: publicIncoming(state?.parcels[me.receive_from_id]) },
  };
}

function publicOutgoing(parcel: Parcel | undefined): Parcel | undefined {
  if (!parcel) return undefined;
  return ["outbound", "delivered"].includes(parcel.status) ? { status: parcel.status, updatedAt: parcel.updatedAt } : parcel;
}
function publicIncoming(parcel: Parcel | undefined): Parcel | undefined {
  if (!parcel) return undefined;
  if (["outbound", "delivered"].includes(parcel.status)) return { status: parcel.status, carrier: parcel.carrier, trackingNumber: parcel.trackingNumber, updatedAt: parcel.updatedAt };
  return { status: parcel.status, updatedAt: parcel.updatedAt };
}

/** First SQL statement is a write; all decisions use the resulting locked snapshot. */
async function lockOffer(tx: Tx, offerId: string): Promise<OffersTable> {
  await tx.trx.updateTable("offers").set((eb) => ({ updated_at: eb.ref("updated_at") })).where("id", "=", offerId).execute();
  const offer = await tx.trx.selectFrom("offers").selectAll().where("id", "=", offerId).executeTakeFirst();
  if (!offer) throw notFound("Offer");
  return offer;
}
export async function consentToDelivery(ctx: AppContext, traderId: string, offerId: string, request: z.infer<typeof deliveryConsentSchema>): Promise<void> {
  const saved = "pickupOffice" in request ? request : (await getCourierProfile(ctx, traderId)).profile;
  if (!saved) throw conflict("courier_profile_required", "Save your courier details before consenting.");
  const input: DeliveryConsent = { ...canonicalProfile(ctx, saved), termsVersion: request.termsVersion };
  await withTx(ctx, async (tx) => {
    const offer = await lockOffer(tx, offerId);
    const ps = await tx.trx.selectFrom("offer_participants").selectAll().where("offer_id", "=", offerId).execute();
    const me = ps.find((p) => p.trader_id === traderId);
    if (!me) throw notFound("Offer");
    if (offer.status !== "open" || offer.expires_at <= iso(ctx)) throw conflict("offer_not_open", "Consent can only be saved for a current open offer.");
    const reason = availability(ctx, offer, ps);
    if (reason) throw conflict("delivery_unavailable", reason);
    const terms = publicTerms(ctx.config.custodyPilot!);
    const canonicalOffice = terms.pickupOffices.find((o) => o.carrier === input.pickupOffice.carrier && o.officeId === input.pickupOffice.officeId && o.officeName === input.pickupOffice.officeName);
    if (!canonicalOffice) throw conflict("pickup_office_unavailable", "Select a pickup office from this pilot's configured office list.");
    if (input.termsVersion !== terms.version) throw conflict("terms_changed", "Read and consent to the current pilot terms.");
    const row = await tx.trx.selectFrom("custody_deliveries").selectAll().where("offer_id", "=", offerId).executeTakeFirst();
    const state: CustodyState = row ? readState(row.state_json) : { terms, phase: "awaiting_consent", consents: {}, parcels: {} };
    if (JSON.stringify(state.terms) !== JSON.stringify(terms)) throw conflict("terms_changed", "The pilot terms changed; this offer needs operator review before consent.");
    if (me.decision === "accepted") {
      const old = state.consents[traderId];
      if (old && JSON.stringify({ ...input, consentedAt: old.consentedAt }) === JSON.stringify(old)) return;
      throw conflict("consent_locked", "Pickup/contact details cannot change after acceptance. Contact the hub.");
    }
    await saveProfile(tx, traderId, input);
    state.consents[traderId] = { ...input, pickupOffice: canonicalOffice, consentedAt: iso(ctx) };
    await tx.trx.insertInto("custody_deliveries").values({ offer_id: offerId, version: 1, state_json: JSON.stringify(state), updated_at: iso(ctx) })
      .onConflict((oc) => oc.column("offer_id").doUpdateSet({ state_json: JSON.stringify(state), version: (row?.version ?? 0) + 1, updated_at: iso(ctx) })).execute();
    await tx.trx.insertInto("custody_events").values({ event_id: randomUUID(), offer_id: offerId, actor_id: traderId, type: "consent", request_json: JSON.stringify({ termsVersion: input.termsVersion }), created_at: iso(ctx) }).execute();
  });
}

/** Called while the acceptance transaction holds the offer write lock, before reservations. */
export async function requireDeliveryConsent(tx: Tx, ctx: AppContext, offer: OffersTable, ps: OfferParticipantsTable[], traderId: string): Promise<void> {
  const reason = availability(ctx, offer, ps);
  if (reason) throw conflict("delivery_unavailable", reason);
  const row = await tx.trx.selectFrom("custody_deliveries").selectAll().where("offer_id", "=", offer.id).executeTakeFirst();
  const state = row && readState(row.state_json);
  if (!state?.consents[traderId]) throw conflict("delivery_consent_required", "Read the hub terms and choose your pickup office before accepting.");
  if (JSON.stringify(state.terms) !== JSON.stringify(publicTerms(ctx.config.custodyPilot!))) throw conflict("terms_changed", "The pilot terms changed; contact the hub before accepting.");
  if (ps.every((p) => p.decision === "accepted") && ps.some((p) => !state.consents[p.trader_id])) throw conflict("delivery_consent_required", "Every trader must consent before items are reserved.");
}
export async function startCustody(tx: Tx, ctx: AppContext, offerId: string, ps: OfferParticipantsTable[]): Promise<void> {
  const row = await tx.trx.selectFrom("custody_deliveries").selectAll().where("offer_id", "=", offerId).executeTakeFirstOrThrow();
  const state = readState(row.state_json);
  state.phase = "collecting";
  state.intakeDeadlineAt = new Date(ctx.clock().getTime() + state.terms.intakeDeadlineHours * 3_600_000).toISOString();
  for (const p of ps) state.parcels[p.trader_id] = { status: "awaiting_label" };
  await tx.trx.updateTable("custody_deliveries").set({ state_json: JSON.stringify(state), version: row.version + 1, updated_at: iso(ctx) }).where("offer_id", "=", offerId).execute();
  await tx.trx.updateTable("offers").set({ handover_method: "delivery", handover_json: JSON.stringify({ custodyHub: true }), status: "handover" }).where("id", "=", offerId).execute();
}

export function requireDeliveryAdmin(ctx: AppContext, traderId: string): void {
  if (!ctx.config.adminTraderIds.includes(traderId)) throw new AppError(403, "forbidden", "This account is not a configured custody operator.");
}
export async function operatorDelivery(ctx: AppContext, traderId: string, offerId: string) {
  requireDeliveryAdmin(ctx, traderId);
  const row = await ctx.db.selectFrom("custody_deliveries").selectAll().where("offer_id", "=", offerId).executeTakeFirst();
  if (!row) throw notFound("Custody delivery");
  const events = await ctx.db.selectFrom("custody_events").select(["event_id", "actor_id", "type", "request_json", "created_at"]).where("offer_id", "=", offerId).orderBy("created_at").execute();
  const participants = await ctx.db.selectFrom("offer_participants").select(["trader_id", "give_listing_id", "receive_listing_id", "give_to_id", "receive_from_id"]).where("offer_id", "=", offerId).execute();
  const listings = await ctx.db.selectFrom("listings").select(["id", "title", "description", "brand", "model", "declared_defects"]).where("id", "in", participants.map((p) => p.give_listing_id)).execute();
  const media = await ctx.db.selectFrom("media").select(["id", "listing_id", "kind"]).where("listing_id", "in", listings.map((l) => l.id)).execute();
  return { offerId, version: row.version, ...readState(row.state_json), participants, listings: listings.map((l) => ({ ...l, declared_defects: JSON.parse(l.declared_defects) as unknown, media: media.filter((m) => m.listing_id === l.id).map((m) => ({ id: m.id, kind: m.kind, url: `/admin/media/${m.id}` })) })), events };
}
function beginReturn(state: CustodyState, reason: string) {
  state.issueReason = reason;
  // A dispatch or delivered parcel requires human incident recovery; never free its listing.
  const dispatched = Object.values(state.parcels).some((p) => p.status === "outbound" || p.status === "delivered");
  state.phase = dispatched ? "exception" : "returning";
  for (const p of Object.values(state.parcels)) {
    if (p.status === "received" || p.status === "passed") p.status = "return_pending";
    // awaiting_label and inbound need an explicit operator not_sent/physical receipt resolution.
  }
}
export async function deliveryEvent(ctx: AppContext, actorId: string, offerId: string, input: DeliveryEvent): Promise<void> {
  requireDeliveryAdmin(ctx, actorId);
  let itemsReleased = false;
  await withTx(ctx, async (tx) => {
    const offer = await lockOffer(tx, offerId);
    const previous = await tx.trx.selectFrom("custody_events").selectAll().where("event_id", "=", input.eventId).executeTakeFirst();
    if (previous) {
      if (previous.offer_id === offerId && previous.actor_id === actorId && previous.request_json === JSON.stringify(input)) return;
      throw conflict("event_id_reused", "This event ID was already used for a different operation.");
    }
    const row = await tx.trx.selectFrom("custody_deliveries").selectAll().where("offer_id", "=", offerId).executeTakeFirst();
    if (!row) throw notFound("Custody delivery");
    if (row.version !== input.expectedVersion) throw conflict("delivery_version_conflict", "Delivery changed. Reload before trying again.", { version: row.version });
    if (offer.status !== "handover") throw conflict("delivery_not_active", "This delivery is not in custody handover.");
    const state = readState(row.state_json);
    const ps = await tx.trx.selectFrom("offer_participants").selectAll().where("offer_id", "=", offerId).execute();
    // Resolve a persisted participant before looking up mutable parcel state. A Map
    // contains only own JSON entries and cannot resolve an inherited object property.
    const participant = "traderId" in input && input.traderId ? ps.find((p) => p.trader_id === input.traderId) : undefined;
    const parcelId = participant ? idParam.parse(participant.trader_id) : undefined;
    const parcels = new Map(Object.entries(state.parcels));
    const parcel = parcelId ? parcels.get(parcelId) : undefined;
    const need = (ok: unknown, message: string) => { if (!ok) throw conflict("delivery_transition_invalid", message); };
    if ("traderId" in input && input.traderId && !parcel) throw notFound("Parcel");
    const overdue = ["collecting", "released"].includes(state.phase) && state.intakeDeadlineAt! <= iso(ctx);
    if (overdue && !["issue", "delivered"].includes(input.type)) throw conflict("intake_overdue", "Intake deadline passed. Record an issue and resolve/return every parcel; release is blocked.");
    switch (input.type) {
      case "fees_approved":
        need(input.payments.length === ps.length && new Set(input.payments.map((p) => p.traderId)).size === ps.length && ps.every((p) => input.payments.some((v) => v.traderId === p.trader_id)), "Record paid or explicitly waived evidence for every participant.");
        need(input.payments.every((p) => p.currency === state.terms.feeCap.currency && p.amount <= state.terms.feeCap.amount && (p.basis !== "waived" || p.amount === 0)), "Fees must match the consented currency/cap; waivers must be zero.");
        need(state.phase === "collecting" && !state.feesApprovedAt, "Approve only the real consented fixed tariff before intake starts.");
        state.feesApprovedAt = iso(ctx);
        break;
      case "inbound_label":
        need(state.phase === "collecting" && state.feesApprovedAt && parcel!.status === "awaiting_label", "Only a consented reserved parcel awaiting its inbound label may be instructed.");
        Object.assign(parcel!, { status: "inbound", carrier: input.carrier, trackingNumber: input.trackingNumber, instructions: input.instructions });
        break;
      case "received":
        need(["collecting", "returning", "exception"].includes(state.phase) && parcel!.status === "inbound", "Physical receipt requires an inbound parcel.");
        parcel!.status = state.phase !== "collecting" ? "return_pending" : "received";
        break;
      case "passed":
        need(state.phase === "collecting" && parcel!.status === "received", "Inspection requires physical receipt and active intake.");
        parcel!.status = "passed";
        break;
      case "issue":
        need(!["returned", "completed", "exception"].includes(state.phase), "This delivery already needs recovery or is closed.");
        beginReturn(state, "The hub flagged an intake or delivery problem. Contact the hub for private details.");
        break;
      case "release":
        need(state.phase === "collecting" && ps.every((p) => state.consents[p.trader_id] && state.parcels[p.trader_id]?.status === "passed"), "Release requires every participant's consent and every physical parcel received and passed inspection.");
        state.phase = "released";
        break;
      case "outbound":
        need(state.phase === "released" && parcel!.status === "passed", "Dispatch requires the all-parcel release barrier.");
        Object.assign(parcel!, { status: "outbound", carrier: input.carrier, trackingNumber: input.trackingNumber, instructions: input.instructions });
        break;
      case "delivered":
        need(state.phase === "released" && parcel!.status === "outbound", "Physical delivery requires dispatched tracking.");
        parcel!.status = "delivered";
        break;
      case "recovered":
        need(state.phase === "exception" && ["outbound", "delivered"].includes(parcel!.status), "Recovery requires operator attestation of a previously dispatched parcel physically back in hub custody.");
        parcel!.status = "return_pending";
        if (!Object.values(state.parcels).some((p) => ["outbound", "delivered"].includes(p.status))) state.phase = "returning";
        break;
      case "return_label":
        need(["returning", "exception"].includes(state.phase) && parcel!.status === "return_pending", "Return dispatch requires physical hub custody; late inbound parcels must be received first.");
        Object.assign(parcel!, { status: "returning", carrier: input.carrier, trackingNumber: input.trackingNumber, instructions: input.instructions });
        break;
      case "returned":
        need(["returning", "exception"].includes(state.phase) && parcel!.status === "returning", "Return completion requires real return tracking and physical return attestation.");
        parcel!.status = "returned";
        break;
      case "not_sent":
        need(["returning", "exception"].includes(state.phase) && ["awaiting_label", "inbound"].includes(parcel!.status), "Only a parcel confirmed never dispatched may be marked not sent.");
        parcel!.status = "not_sent";
        break;
    }
    if (parcel) parcel.updatedAt = iso(ctx);
    // Object.fromEntries creates own data properties while preserving the existing JSON wire shape.
    state.parcels = Object.fromEntries(parcels);
    if (state.phase === "returning" && Object.values(state.parcels).every((p) => ["returned", "not_sent"].includes(p.status))) {
      state.phase = "returned";
      itemsReleased = true;
      scrubContacts(state);
      await tx.trx.updateTable("offers").set({ status: "canceled", cancel_reason: state.issueReason ?? "Custody intake failed; all parcels safely resolved", updated_at: iso(ctx) }).where("id", "=", offerId).execute();
      await tx.trx.updateTable("listings").set({ status: "published", updated_at: iso(ctx) }).where("id", "in", ps.map((p) => p.give_listing_id)).where("status", "=", "reserved").execute();
      for (const p of ps) await tx.notify(p.trader_id, "offer_canceled", { offerId, reason: state.issueReason });
    }
    const changed = await tx.trx.updateTable("custody_deliveries").set({ state_json: JSON.stringify(state), version: row.version + 1, updated_at: iso(ctx) }).where("offer_id", "=", offerId).where("version", "=", input.expectedVersion).executeTakeFirst();
    if (count(changed) !== 1) throw conflict("delivery_version_conflict", "Delivery changed. Reload before trying again.");
    await tx.trx.insertInto("custody_events").values({ event_id: input.eventId, offer_id: offerId, actor_id: actorId, type: input.type, request_json: JSON.stringify(input), created_at: iso(ctx) }).execute();
  });
  if (itemsReleased) await refreshMarketplace(ctx);
}

/** A participant can freeze movement and ask for help, never attest receipt or inspection. */
export async function reportDeliveryProblem(ctx: AppContext, traderId: string, offerId: string, message: string): Promise<void> {
  await withTx(ctx, async (tx) => {
    const offer = await lockOffer(tx, offerId);
    const participant = await tx.trx.selectFrom("offer_participants").select("trader_id").where("offer_id", "=", offerId).where("trader_id", "=", traderId).executeTakeFirst();
    if (!participant) throw notFound("Offer");
    const row = await tx.trx.selectFrom("custody_deliveries").selectAll().where("offer_id", "=", offerId).executeTakeFirst();
    if (!row || !["handover", "completed"].includes(offer.status)) throw conflict("delivery_not_active", "Contact support for this offer.");
    const state = readState(row.state_json);
    if (offer.status === "completed") state.issueReason = "A participant reported a post-completion concern. Contact the hub for support; no reversal has been applied.";
    else if (!["returning", "exception"].includes(state.phase)) beginReturn(state, "A participant reported a delivery problem. Contact the hub for private details.");
    await tx.trx.updateTable("custody_deliveries").set({ state_json: JSON.stringify(state), version: row.version + 1, updated_at: iso(ctx) }).where("offer_id", "=", offerId).execute();
    await tx.trx.insertInto("custody_events").values({ event_id: randomUUID(), offer_id: offerId, actor_id: traderId, type: "problem", request_json: JSON.stringify({ message }), created_at: iso(ctx) }).execute();
  });
}

/** Runs independently of matching/UI activity. A deadline never frees or verifies a parcel. */
export async function expireCustodyDeadlines(ctx: AppContext): Promise<number> {
  const rows = await ctx.db.selectFrom("custody_deliveries").innerJoin("offers", "offers.id", "custody_deliveries.offer_id").select(["offer_id", "state_json"]).where("offers.status", "=", "handover").execute();
  let expired = 0;
  for (const row of rows) {
    const snapshot = readState(row.state_json);
    if (snapshot.phase === "released" && !Object.values(snapshot.parcels).some((p) => p.status === "passed")) continue;
    if (!["collecting", "released"].includes(snapshot.phase) || !snapshot.intakeDeadlineAt || snapshot.intakeDeadlineAt > iso(ctx)) continue;
    const changed = await withTx(ctx, async (tx) => {
      const offer = await lockOffer(tx, row.offer_id);
      const current = await tx.trx.selectFrom("custody_deliveries").selectAll().where("offer_id", "=", row.offer_id).executeTakeFirstOrThrow();
      const state = readState(current.state_json);
      if (state.phase === "released" && !Object.values(state.parcels).some((p) => p.status === "passed")) return false;
      if (offer.status !== "handover" || !["collecting", "released"].includes(state.phase) || !state.intakeDeadlineAt || state.intakeDeadlineAt > iso(ctx)) return false;
      beginReturn(state, "The intake and dispatch deadline passed. The hub must resolve or return every parcel.");
      await tx.trx.updateTable("custody_deliveries").set({ state_json: JSON.stringify(state), version: current.version + 1, updated_at: iso(ctx) }).where("offer_id", "=", row.offer_id).execute();
      await tx.trx.insertInto("custody_events").values({ event_id: randomUUID(), offer_id: row.offer_id, actor_id: null, type: "deadline", request_json: JSON.stringify({ deadline: state.intakeDeadlineAt }), created_at: iso(ctx) }).execute();
      return true;
    });
    if (changed) expired++;
  }
  return expired;
}

function scrubContacts(state: CustodyState) {
  for (const consent of Object.values(state.consents)) {
    consent.contactName = "";
    consent.phone = "";
  }
}
/** Recipient acknowledgement is distinct from the operator's physical delivery evidence. */
export async function acknowledgeDelivery(ctx: AppContext, traderId: string, offerId: string): Promise<void> {
  await withTx(ctx, async (tx) => {
    const offer = await lockOffer(tx, offerId);
    const ps = await tx.trx.selectFrom("offer_participants").selectAll().where("offer_id", "=", offerId).execute();
    const me = ps.find((p) => p.trader_id === traderId);
    if (!me) throw notFound("Offer");
    const row = await tx.trx.selectFrom("custody_deliveries").selectAll().where("offer_id", "=", offerId).executeTakeFirst();
    if (!row) throw notFound("Custody delivery");
    const state = readState(row.state_json);
    if (me.received_at && ["released", "completed"].includes(state.phase)) return;
    if (offer.status !== "handover" || state.phase !== "released" || state.parcels[me.receive_from_id]?.status !== "delivered") throw conflict("delivery_not_received", "Acknowledge only after the hub records your parcel delivered. Report any problem instead.");
    me.received_at = iso(ctx);
    await tx.trx.updateTable("offer_participants").set({ received_at: me.received_at }).where("offer_id", "=", offerId).where("trader_id", "=", traderId).execute();
    if (Object.values(state.parcels).every((p) => p.status === "delivered") && ps.every((p) => p.received_at)) {
      state.phase = "completed";
      scrubContacts(state);
      await tx.trx.updateTable("offers").set({ status: "completed", completed_at: iso(ctx), updated_at: iso(ctx) }).where("id", "=", offerId).execute();
      await tx.trx.updateTable("listings").set({ status: "swapped", updated_at: iso(ctx) }).where("id", "in", ps.map((p) => p.give_listing_id)).where("status", "=", "reserved").execute();
      for (const p of ps) await tx.notify(p.trader_id, "offer_completed", { offerId });
    }
    await tx.trx.updateTable("custody_deliveries").set({ state_json: JSON.stringify(state), version: row.version + 1, updated_at: iso(ctx) }).where("offer_id", "=", offerId).execute();
    await tx.trx.insertInto("custody_events").values({ event_id: randomUUID(), offer_id: offerId, actor_id: traderId, type: "acknowledged", request_json: "{}", created_at: iso(ctx) }).execute();
  });
}
