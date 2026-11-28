import { createWriteStream } from "node:fs";
import { mkdir, unlink } from "node:fs/promises";
import { dirname, resolve } from "node:path";
import { Transform } from "node:stream";
import { pipeline } from "node:stream/promises";
import type { MultipartFile } from "@fastify/multipart";
import type { Config } from "../config";
import { AppError } from "../errors";

export type MediaKind = "photo" | "video" | "video_frame";

const IMAGE_TYPES: Record<string, string> = {
  "image/jpeg": "jpg",
  "image/png": "png",
  "image/webp": "webp",
  "image/heic": "heic",
  "image/heif": "heif",
};
const VIDEO_TYPES: Record<string, string> = {
  "video/mp4": "mp4",
  "video/quicktime": "mov",
  "video/webm": "webm",
};

export const allowedTypes = (kind: MediaKind): Record<string, string> => (kind === "video" ? VIDEO_TYPES : IMAGE_TYPES);
export const inferKind = (mime: string): MediaKind | undefined =>
  mime in IMAGE_TYPES ? "photo" : mime in VIDEO_TYPES ? "video" : undefined;
export const maxBytes = (kind: MediaKind, cfg: Config["upload"]): number =>
  kind === "video" ? cfg.maxVideoBytes : kind === "video_frame" ? cfg.maxFrameBytes : cfg.maxPhotoBytes;

/** Cheap magic-number check so a renamed binary is not stored as a "photo". */
function sniffOk(mime: string, head: Buffer): boolean {
  const at = (i: number, s: string) => head.subarray(i, i + s.length).toString("latin1") === s;
  switch (mime) {
    case "image/jpeg":
      return head[0] === 0xff && head[1] === 0xd8 && head[2] === 0xff;
    case "image/png":
      return head[0] === 0x89 && at(1, "PNG");
    case "image/webp":
      return at(0, "RIFF") && at(8, "WEBP");
    case "image/heic":
    case "image/heif":
    case "video/mp4":
    case "video/quicktime":
      return at(4, "ftyp");
    case "video/webm":
      return head[0] === 0x1a && head[1] === 0x45 && head[2] === 0xdf && head[3] === 0xa3;
    default:
      return false;
  }
}

function guard(mime: string, limit: number): { stream: Transform; size: () => number } {
  let total = 0;
  let head = Buffer.alloc(0);
  let checked = false;
  const bad = () => new AppError(415, "unsupported_media_type", "The file content does not match its declared type.");
  const stream = new Transform({
    transform(chunk: Buffer, _enc, cb) {
      total += chunk.length;
      if (total > limit) return cb(new AppError(413, "payload_too_large", `File is larger than the ${limit} byte limit for this kind of media.`));
      if (!checked) {
        head = Buffer.concat([head, chunk]).subarray(0, 16);
        if (head.length >= 12) {
          checked = true;
          if (!sniffOk(mime, head)) return cb(bad());
        }
      }
      cb(null, chunk);
    },
    flush(cb) {
      cb(checked ? null : bad());
    },
  });
  return { stream, size: () => total };
}

/** Streams one multipart file to `<uploadDir>/<listingId>/<mediaId>.<ext>`. Cleans up on any failure. */
export async function storeFile(
  file: MultipartFile,
  opts: { uploadDir: string; listingId: string; mediaId: string; kind: MediaKind; ext: string; limit: number },
): Promise<{ relPath: string; size: number }> {
  const relPath = `${opts.listingId}/${opts.mediaId}.${opts.ext}`;
  const abs = resolve(opts.uploadDir, relPath);
  await mkdir(dirname(abs), { recursive: true });
  try {
    const g = guard(file.mimetype, opts.limit);
    await pipeline(file.file, g.stream, createWriteStream(abs, { flags: "wx" }));
    if (file.file.truncated) throw new AppError(413, "payload_too_large", "File is larger than the upload limit.");
    return { relPath, size: g.size() };
  } catch (e) {
    await unlink(abs).catch(() => undefined);
    throw e;
  }
}

export async function removeStored(uploadDir: string, relPath: string): Promise<void> {
  await unlink(resolve(uploadDir, relPath)).catch(() => undefined);
}
