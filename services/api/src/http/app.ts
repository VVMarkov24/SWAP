import { timingSafeEqual } from "node:crypto";
import { createReadStream } from "node:fs";
import { resolve } from "node:path";
import multipart from "@fastify/multipart";
import Fastify, { type FastifyInstance, type FastifyRequest } from "fastify";
import { z } from "zod";
import type { AppContext } from "../context";
import { newId, sha256 } from "../context";
import { blockTrader, moderate, reportSafety, reportSchema, requestAccountDeletion } from "../services/trust";
import { hiddenFrom } from "../services/trust-policy";
import { AppError, badRequest, notFound, unauthorized, unprocessable } from "../errors";
import {
  approveSchema, createListingSchema, deviceAuthSchema, handoverSchema, idParam, listQuerySchema,
  markReadSchema, notificationsQuerySchema, offersQuerySchema, patchListingSchema, receiveSchema,
  valuationReportSchema, valuationReportsQuerySchema, wantsSchema,
} from "../schemas";
import { browseListings, createListing, deleteMedia, getOwned, getWants, myListings, registerMedia, rejectEstimate, setWants, submitListing, updateListing, viewListing, withdrawListing, approveListing, publishListing } from "../services/listings";
import { ownerView, mediaView } from "../services/listing-views";
import { listNotifications, markRead } from "../services/notifications";
import { createValuationReport, listValuationReports } from "../services/valuation-reports";
import { acceptOffer, cancelConfirmedOffer, confirmReceived, declineOffer, getOfferForTrader, listOffersForTrader, setHandover } from "../services/offers";
import { acknowledgeDelivery, consentToDelivery, deliveryConsentSchema, deliveryEvent, deliveryEventSchema, operatorDelivery, reportDeliveryProblem } from "../services/delivery";
import { accountInterests, courierProfileSchema, getAccountWants, getCourierProfile, setAccountWants, setCourierProfile } from "../services/preferences";
import { refreshMarketplace, runForTrader } from "../services/matching";
import { authenticate, createTrader, renameTrader, toPublicTrader, type TraderRow } from "../services/traders";
import { installErrorHandler, parse } from "./errors";
import { configuredRateLimits, limitPerMinute } from "./rate-limit";
import { allowedTypes, inferKind, maxBytes, removeStored, storeFile, type MediaKind } from "./upload";

declare module "fastify" {
  interface FastifyRequest {
    trader: TraderRow;
  }
}

const uploadMetaSchema = z.object({
  kind: z.enum(["photo", "video", "video_frame"]).optional(),
  sourceVideoId: idParam.optional(),
  atSeconds: z.coerce.number().min(0).max(86_400).optional(),
});

export async function buildApp(ctx: AppContext): Promise<FastifyInstance> {
  const app = Fastify({
    logger: ctx.config.logLevel === "silent" ? false : { level: ctx.config.logLevel, redact: ["req.headers.authorization"] },
    bodyLimit: 1024 * 1024,
    trustProxy: ctx.config.trustedProxies.length ? ctx.config.trustedProxies : false,
  });
  installErrorHandler(app);
  await app.register(multipart, { limits: { fileSize: ctx.config.upload.maxVideoBytes, files: 1, fields: 10, parts: 12 } });

  const enforceRouteLimits = configuredRateLimits(ctx.clock);
  const limitAuth = limitPerMinute(ctx.config.rateLimit.authPerMin, ctx.clock);
  const limitDeletionReceipts = limitPerMinute(ctx.config.rateLimit.deletionReceiptsPerMin, ctx.clock);
  const limitAccountDeletions = limitPerMinute(ctx.config.rateLimit.accountDeletionsPerMin, ctx.clock);
  const limitUploads = limitPerMinute(ctx.config.rateLimit.uploadsPerMin, ctx.clock);
  const limitSubmissions = limitPerMinute(ctx.config.rateLimit.submitPerMin, ctx.clock);
  const limitValuationReports = limitPerMinute(ctx.config.rateLimit.valuationReportsPerMin, ctx.clock);

  app.get("/health", async () => ({ status: "ok" }));

  app.post("/auth/device", { onRequest: async (req) => limitAuth(req.ip) }, async (req, reply) => {
    const body = parse(deviceAuthSchema, req.body ?? {});
    const { trader, token } = await createTrader(ctx, { displayName: body.displayName });
    return reply.code(201).send({ trader: toPublicTrader(trader), token });
  });

  app.get("/account-deletions/:receipt", { logLevel: "silent", onRequest: async (req) => limitDeletionReceipts(req.ip) }, async (req, reply) => {
    const receipt = parse(z.string().regex(/^[a-f0-9]{64}$/), (req.params as { receipt: string }).receipt);
    const row = await ctx.db.selectFrom("account_deletion_requests").select("status").where("receipt_hash", "=", sha256(receipt)).executeTakeFirst();
    if (!row) throw notFound("Deletion request");
    return reply.header("cache-control", "no-store").header("x-content-type-options", "nosniff").type("application/json; charset=utf-8").send({ status: row.status });
  });

  const serviceAuth = (key: string | undefined, req: FastifyRequest) => {
    const token = /^Bearer\s+(\S+)$/.exec(req.headers.authorization ?? "")?.[1];
    // Service keys are externally provisioned random credentials, not user passwords.
    // Compare their bytes directly in constant time; reject unsupported lengths before allocation.
    if (!key || !token || token.length > 256) throw unauthorized();
    const expected = Buffer.from(key, "utf8");
    const supplied = Buffer.from(token, "utf8");
    if (expected.length !== supplied.length || !timingSafeEqual(expected, supplied)) throw unauthorized();
  };
  const adminId = (req: FastifyRequest) => parse(idParam, (req.params as { id: string }).id);
  const adminOptions = {
    config: { rateLimit: [{ scope: "admin-auth", max: ctx.config.rateLimit.serviceAuthPerMin, key: "ip" as const }] },
    onRequest: async (req: FastifyRequest) => {
      enforceRouteLimits(req, "admin-auth");
      serviceAuth(ctx.config.adminApiKey, req);
    },
  };
  const operatorOptions = {
    config: { rateLimit: [{ scope: "operator-auth", max: ctx.config.rateLimit.serviceAuthPerMin, key: "ip" as const }] },
    onRequest: async (req: FastifyRequest) => {
      enforceRouteLimits(req, "operator-auth");
      serviceAuth(ctx.config.operatorApiKey, req);
      if (!ctx.config.operatorTraderId) throw unauthorized();
    },
  };
  const operatorMediaOptions = {
    config: { rateLimit: [
      ...operatorOptions.config.rateLimit,
      { scope: "operator-media", max: ctx.config.rateLimit.mediaPerMin, key: "ip" as const },
    ] },
    onRequest: operatorOptions.onRequest,
  };
  const traderMediaOptions = {
    config: { rateLimit: [{ scope: "trader-media", max: ctx.config.rateLimit.mediaPerMin, key: "trader" as const }] },
    onRequest: async (req: FastifyRequest) => enforceRouteLimits(req, "trader-media"),
  };
  await app.register(async (admin) => {
    admin.get("/admin/valuation-reports", adminOptions, async (req) => ({ items: await listValuationReports(ctx, parse(valuationReportsQuerySchema, req.query)) }));
    admin.get("/admin/reports", adminOptions, async (req) => {
      const { limit } = parse(z.object({ limit: z.coerce.number().int().min(1).max(100).default(50) }).strict(), req.query);
      return { items: await ctx.db.selectFrom("safety_reports").selectAll().orderBy("created_at", "desc").limit(limit).execute() };
    });
    admin.post("/admin/listings/:id/hide", adminOptions, async (req, reply) => {
      const body = parse(z.object({ hidden: z.boolean() }).strict(), req.body);
      await moderate(ctx, "listing", adminId(req), body.hidden);
      return reply.code(204).send();
    });
    admin.post("/admin/traders/:id/suspend", adminOptions, async (req, reply) => {
      const body = parse(z.object({ suspended: z.boolean() }).strict(), req.body);
      await moderate(ctx, "trader", adminId(req), body.suspended);
      return reply.code(204).send();
    });
  });
  await app.register(async (operator) => {
    operator.get("/admin/offers/:id/delivery", operatorOptions, async (req) => operatorDelivery(ctx, ctx.config.operatorTraderId!, adminId(req)));
    operator.post("/admin/offers/:id/delivery/events", operatorOptions, async (req) => {
      await deliveryEvent(ctx, ctx.config.operatorTraderId!, adminId(req), parse(deliveryEventSchema, req.body));
      return operatorDelivery(ctx, ctx.config.operatorTraderId!, adminId(req));
    });
    operator.get("/admin/media/:id", operatorMediaOptions, async (req, reply) => {
      const m = await ctx.db.selectFrom("media").selectAll().where("id", "=", adminId(req)).executeTakeFirst();
      const active = m && await ctx.db.selectFrom("offer_participants").innerJoin("offers", "offers.id", "offer_participants.offer_id").select("offer_id").where("give_listing_id", "=", m.listing_id).where("offers.status", "=", "handover").executeTakeFirst();
      if (!m || !active) throw notFound("Custody media");
      return reply.header("content-type", m.mime_type).header("x-content-type-options", "nosniff").header("cache-control", "no-store").send(createReadStream(resolve(ctx.config.uploadDir, m.path)));
    });
  });

  // Everything below needs a device token and is scoped to that trader.
  await app.register(async (api) => {
    api.addHook("onRequest", async (req: FastifyRequest) => {
      const m = /^Bearer\s+(\S+)$/.exec(req.headers.authorization ?? "");
      const trader = m ? await authenticate(ctx, m[1]!) : undefined;
      if (!trader) throw unauthorized();
      const state = await ctx.db.selectFrom("trader_safety").select("status").where("trader_id", "=", trader.id).executeTakeFirst();
      if (state?.status === "deleted") throw unauthorized();
      if (state && state.status !== "active") {
        const route = req.routeOptions.url;
        const safety = req.method === "DELETE" && route === "/me" || req.method === "GET" && ["/me", "/me/offers", "/offers/:id"].includes(route ?? "") || req.method === "POST" && ["/offers/:id/delivery/problem", "/offers/:id/delivery/acknowledge", "/offers/:id/cancel"].includes(route ?? "");
        if (!safety) throw new AppError(403, state.status === "deletion_pending" ? "account_deletion_pending" : "account_suspended", "This account can only manage account deletion and existing deliveries. Contact the hub through your delivery problem action.");
      }
      req.trader = trader;
    });
    const me = (req: FastifyRequest) => req.trader.id;
    const idOf = (req: FastifyRequest, key = "id") => parse(idParam, (req.params as Record<string, string>)[key]);

    api.get("/me", async (req) => {
      const state = await ctx.db.selectFrom("trader_safety").select("status").where("trader_id", "=", me(req)).executeTakeFirst();
      return { ...toPublicTrader(req.trader), ...(state?.status === "deletion_pending" ? { deletionStatus: "pending" } : {}) };
    });
    api.delete("/me", { onRequest: async (req) => limitAccountDeletions(me(req)) }, async (req, reply) => {
      parse(z.object({}).strict(), req.body ?? {});
      const pending = await requestAccountDeletion(ctx, me(req));
      return pending ? reply.code(202).send(pending) : reply.code(204).send();
    });
    api.post("/listings/:id/reports", { onRequest: async (req) => limitValuationReports(me(req)) }, async (req, reply) => {
      const { reason } = parse(reportSchema, req.body);
      return reply.code(202).send(await reportSafety(ctx, me(req), "listing", idOf(req), reason));
    });
    api.post("/traders/:id/reports", { onRequest: async (req) => limitValuationReports(me(req)) }, async (req, reply) => {
      const { reason } = parse(reportSchema, req.body);
      return reply.code(202).send(await reportSafety(ctx, me(req), "trader", idOf(req), reason));
    });
    api.put("/me/blocks/:id", async (req, reply) => {
      parse(z.object({}).strict(), req.body ?? {});
      await blockTrader(ctx, me(req), idOf(req));
      return reply.code(204).send();
    });
    api.delete("/me/blocks/:id", async (req, reply) => {
      await ctx.db.deleteFrom("trader_blocks").where("blocker_id", "=", me(req)).where("blocked_id", "=", idOf(req)).execute();
      return reply.code(204).send();
    });
    api.patch("/me", async (req) => {
      const { displayName } = parse(z.object({ displayName: z.string().trim().min(1).max(40) }).strict(), req.body);
      await renameTrader(ctx, me(req), displayName);
      return { ...toPublicTrader(req.trader), displayName };
    });
    api.get("/me/notifications", async (req) => {
      const q = parse(notificationsQuerySchema, req.query);
      return { items: await listNotifications(ctx, me(req), { after: q.after, limit: q.limit, unread: q.unread === "true" }) };
    });
    api.post("/me/notifications/read", async (req) => ({ updated: await markRead(ctx, me(req), parse(markReadSchema, req.body).upToId) }));

    api.get("/me/wants", async (req) => getAccountWants(ctx, me(req)));
    api.put("/me/wants", async (req, reply) => {
      const wants = await setAccountWants(ctx, me(req), parse(wantsSchema, req.body));
      return reply.type("application/json; charset=utf-8").header("x-content-type-options", "nosniff").send(wants);
    });
    api.get("/me/interests", async (req) => accountInterests(ctx, me(req)));
    api.get("/me/courier-profile", async (req) => getCourierProfile(ctx, me(req)));
    api.put("/me/courier-profile", async (req) => setCourierProfile(ctx, me(req), parse(courierProfileSchema, req.body)));

    // Listings
    api.post("/listings", async (req, reply) => {
      const row = await createListing(ctx, me(req), parse(createListingSchema, req.body));
      return reply.code(201).send(await ownerView(ctx, row));
    });
    api.get("/listings", async (req) => browseListings(ctx, me(req), parse(listQuerySchema, req.query)));
    api.get("/me/listings", async (req) => ({ items: await myListings(ctx, me(req)) }));
    api.get("/listings/:id", async (req) => viewListing(ctx, me(req), idOf(req)));
    api.patch("/listings/:id", async (req) => ownerView(ctx, await updateListing(ctx, me(req), idOf(req), parse(patchListingSchema, req.body))));
    api.post("/listings/:id/submit", { onRequest: async (req) => limitSubmissions(me(req)) }, async (req, reply) => reply.code(202).send(await ownerView(ctx, await submitListing(ctx, me(req), idOf(req)))));
    api.post("/listings/:id/publish", { onRequest: async (req) => limitSubmissions(me(req)) }, async (req, reply) => {
      parse(z.object({}).strict(), req.body ?? {});
      return reply.code(200).send(await ownerView(ctx, await publishListing(ctx, me(req), idOf(req))));
    });
    api.post("/listings/:id/valuation-reports", { onRequest: async (req) => limitValuationReports(me(req)) }, async (req, reply) => {
      const report = await createValuationReport(ctx, idOf(req), me(req), parse(valuationReportSchema, req.body));
      return reply.code(202).send(report);
    });
    api.post("/listings/:id/approve", async (req) =>
      ownerView(ctx, await approveListing(ctx, me(req), idOf(req), parse(approveSchema, req.body ?? {}))));
    api.post("/listings/:id/reject", async (req) => ownerView(ctx, await rejectEstimate(ctx, me(req), idOf(req))));
    api.post("/listings/:id/withdraw", async (req) => ownerView(ctx, await withdrawListing(ctx, me(req), idOf(req))));
    api.get("/listings/:id/wants", async (req) => getWants(ctx, me(req), idOf(req)));
    api.put("/listings/:id/wants", async (req) => setWants(ctx, me(req), idOf(req), parse(wantsSchema, req.body)));

    api.post("/listings/:id/media", { onRequest: async (req) => limitUploads(me(req)) }, async (req, reply) => {
      const listingId = idOf(req);
      await getOwned(ctx, me(req), listingId);
      if (!req.isMultipart()) throw badRequest("multipart_required", "Send multipart/form-data with fields (kind, sourceVideoId, atSeconds) before the file.");
      const fields: Record<string, string> = {};
      for await (const part of req.parts()) {
        if (part.type === "field") {
          if (typeof part.value === "string") fields[part.fieldname] = part.value;
          continue;
        }
        const meta = parse(uploadMetaSchema, fields);
        const kind: MediaKind | undefined = meta.kind ?? inferKind(part.mimetype);
        const ext = kind ? allowedTypes(kind)[part.mimetype] : undefined;
        if (!kind || !ext) {
          part.file.resume();
          throw new AppError(415, "unsupported_media_type", `${part.mimetype} is not allowed for ${kind ?? "this upload"}.`);
        }
        if (kind === "video_frame" && !meta.sourceVideoId) {
          part.file.resume();
          throw unprocessable("source_video_required", "video_frame uploads need sourceVideoId.");
        }
        const mediaId = newId();
        const stored = await storeFile(part, { uploadDir: ctx.config.uploadDir, listingId, mediaId, kind, ext, limit: maxBytes(kind, ctx.config.upload) });
        try {
          const row = await registerMedia(ctx, me(req), listingId, {
            id: mediaId, kind, mime_type: part.mimetype, path: stored.relPath, size_bytes: stored.size,
            source_video_id: meta.sourceVideoId ?? null, at_seconds: meta.atSeconds ?? null,
          });
          return reply.code(201).send(mediaView(row));
        } catch (e) {
          await removeStored(ctx.config.uploadDir, stored.relPath);
          throw e;
        }
      }
      throw badRequest("file_required", "No file in the request.");
    });
    api.delete("/listings/:id/media/:mediaId", async (req, reply) => {
      const paths = await deleteMedia(ctx, me(req), idOf(req), idOf(req, "mediaId"));
      await Promise.all(paths.map((path) => removeStored(ctx.config.uploadDir, path)));
      return reply.code(204).send();
    });
    api.get("/media/:id", traderMediaOptions, async (req, reply) => {
      const m = await ctx.db.selectFrom("media").selectAll().where("id", "=", idOf(req)).executeTakeFirst();
      const l = m && (await ctx.db.selectFrom("listings").select(["owner_id", "status"]).where("id", "=", m.listing_id).executeTakeFirst());
      if (!m || !l || (l.owner_id !== me(req) && l.status !== "published" && l.status !== "reserved")) throw notFound("Media");
      if (await hiddenFrom(ctx.db, me(req), l.owner_id, m.listing_id)) throw notFound("Media");
      return reply
        .header("content-type", m.mime_type)
        .header("x-content-type-options", "nosniff")
        .header("cache-control", "private, max-age=300")
        .send(createReadStream(resolve(ctx.config.uploadDir, m.path)));
    });

    // Offers
    api.get("/me/offers", async (req) => ({ items: await listOffersForTrader(ctx, me(req), parse(offersQuerySchema, req.query).status) }));
    api.post("/me/offers/refresh", async (req) => {
      const created = await runForTrader(ctx, me(req));
      return { created: created.length, items: await listOffersForTrader(ctx, me(req), "open") };
    });
    api.get("/offers/:id", async (req) => getOfferForTrader(ctx, me(req), idOf(req)));
    api.put("/offers/:id/delivery/consent", async (req) => {
      await consentToDelivery(ctx, me(req), idOf(req), parse(deliveryConsentSchema, req.body));
      return getOfferForTrader(ctx, me(req), idOf(req));
    });
    api.post("/offers/:id/delivery/acknowledge", async (req) => {
      parse(z.object({}).strict(), req.body ?? {});
      await acknowledgeDelivery(ctx, me(req), idOf(req));
      return getOfferForTrader(ctx, me(req), idOf(req));
    });
    api.post("/offers/:id/delivery/problem", async (req) => {
      const { message } = parse(z.object({ message: z.string().trim().min(1).max(2000) }).strict(), req.body);
      await reportDeliveryProblem(ctx, me(req), idOf(req), message);
      return getOfferForTrader(ctx, me(req), idOf(req));
    });
    api.post("/offers/:id/accept", async (req) => { await acceptOffer(ctx, me(req), idOf(req)); return getOfferForTrader(ctx, me(req), idOf(req)); });
    api.post("/offers/:id/decline", async (req) => {
      const id = idOf(req);
      await declineOffer(ctx, me(req), id);
      await refreshMarketplace(ctx);
      return getOfferForTrader(ctx, me(req), id);
    });
    api.post("/offers/:id/cancel", async (req) => { await cancelConfirmedOffer(ctx, me(req), idOf(req)); return getOfferForTrader(ctx, me(req), idOf(req)); });
    api.put("/offers/:id/handover", async (req) => { await setHandover(ctx, me(req), idOf(req), parse(handoverSchema, req.body)); return getOfferForTrader(ctx, me(req), idOf(req)); });
    api.post("/offers/:id/handover/receive", async (req) => { await confirmReceived(ctx, me(req), idOf(req), parse(receiveSchema, req.body).code); return getOfferForTrader(ctx, me(req), idOf(req)); });
  });

  return app;
}
