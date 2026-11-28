import type { FastifyError, FastifyInstance } from "fastify";
import { ZodError, type ZodType, type z } from "zod";
import { AppError, badRequest } from "../errors";

const issues = (e: ZodError) => e.issues.map((i) => ({ path: i.path.join("."), message: i.message }));

/** Validate untrusted input at the boundary. Throws a structured 400. */
export function parse<S extends ZodType>(schema: S, data: unknown): z.output<S> {
  const r = schema.safeParse(data);
  if (!r.success) throw badRequest("validation_error", "The request is not valid.", issues(r.error));
  return r.data;
}

/** Every error leaves the API as `{ error: { code, message, details? }, requestId }`. */
export function installErrorHandler(app: FastifyInstance): void {
  app.setErrorHandler((err: FastifyError | AppError | ZodError, req, reply) => {
    const requestId = req.id;
    if (err instanceof AppError) {
      const headers = err.code === "rate_limited" && err.details && typeof err.details === "object" && "retryAfterSeconds" in err.details
        ? { "retry-after": String((err.details as { retryAfterSeconds: number }).retryAfterSeconds) }
        : undefined;
      if (headers) reply.headers(headers);
      return reply.status(err.status).send({ error: { code: err.code, message: err.message, details: err.details }, requestId });
    }
    if (err instanceof ZodError) {
      return reply.status(400).send({ error: { code: "validation_error", message: "The request is not valid.", details: issues(err) }, requestId });
    }
    const status = "statusCode" in err && typeof err.statusCode === "number" ? err.statusCode : 500;
    if (status >= 400 && status < 500) {
      const code = status === 413 ? "payload_too_large" : status === 415 ? "unsupported_media_type" : status === 429 ? "rate_limited" : "bad_request";
      return reply.status(status).send({ error: { code, message: err.message }, requestId });
    }
    req.log.error({ err }, "unhandled error");
    return reply.status(500).send({ error: { code: "internal", message: "Something went wrong on our side." }, requestId });
  });

  app.setNotFoundHandler((req, reply) =>
    reply.status(404).send({ error: { code: "not_found", message: `No route ${req.method} ${req.url.split("?")[0]}.` }, requestId: req.id }),
  );
}
