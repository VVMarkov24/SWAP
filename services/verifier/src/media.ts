import { createHash } from "node:crypto";
import { readFile, realpath, stat } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";
import sharp from "sharp";
import type { MediaAsset } from "@swap/contracts";
import type { VerifierConfig } from "./config.ts";

export type PreparedImage = {
  id: string;
  kind: "photo" | "video_frame";
  sourceVideoId?: string;
  atSeconds?: number;
  base64: string;
  mediaType: "image/jpeg";
  width: number;
  height: number;
  /** sha256 of the original bytes (cache key input). */
  sha256: string;
  /** Rough vision token cost: one token per 28x28 patch. */
  estTokens: number;
};

export type MediaSelection = {
  photos: MediaAsset[];
  frames: MediaAsset[];
  /** Raw videos for which the client sent no extracted frames. */
  videosWithoutFrames: MediaAsset[];
  droppedForCap: number;
};

export class MediaError extends Error {
  constructor(readonly assetId: string, readonly reason: "not_allowed" | "unreadable" | "too_large") {
    super(`media ${assetId}: ${reason}`);
    this.name = "MediaError";
  }
}

/** Pure: which assets to send. Photos first, then frames spread evenly across each video's timeline. */
export function selectMedia(
  media: MediaAsset[],
  cfg: Pick<VerifierConfig["media"], "maxPhotos" | "maxFrames" | "maxFramesPerVideo">,
): MediaSelection {
  const photos = media.filter((m) => m.kind === "photo");
  const allFrames = media.filter((m) => m.kind === "video_frame");
  const videos = media.filter((m) => m.kind === "video");
  const framesByVideo = new Map<string, MediaAsset[]>();
  for (const f of allFrames) {
    const key = f.sourceVideoId ?? "_unlinked";
    framesByVideo.set(key, [...(framesByVideo.get(key) ?? []), f]);
  }
  const videosWithoutFrames = videos.filter((v) => !framesByVideo.has(v.id));

  const frames: MediaAsset[] = [];
  for (const group of framesByVideo.values()) {
    const sorted = [...group].sort((a, b) => (a.atSeconds ?? 0) - (b.atSeconds ?? 0));
    frames.push(...evenlySpaced(sorted, cfg.maxFramesPerVideo));
  }
  const keptPhotos = photos.slice(0, cfg.maxPhotos);
  const keptFrames = evenlySpaced(frames, cfg.maxFrames);
  return {
    photos: keptPhotos,
    frames: keptFrames,
    videosWithoutFrames,
    droppedForCap: photos.length - keptPhotos.length + allFrames.length - keptFrames.length,
  };
}

function evenlySpaced<T>(items: T[], n: number): T[] {
  if (items.length <= n) return items;
  if (n <= 0) return [];
  if (n === 1) return [items[Math.floor(items.length / 2)]!];
  const out: T[] = [];
  for (let i = 0; i < n; i++) out.push(items[Math.round((i * (items.length - 1)) / (n - 1))]!);
  return out;
}

async function readBytes(asset: MediaAsset, cfg: VerifierConfig["media"], signal?: AbortSignal): Promise<Buffer> {
  const uri = asset.uri.trim();
  if (uri.startsWith("data:")) {
    const m = /^data:image\/[a-z0-9.+-]+;base64,([A-Za-z0-9+/=\s]+)$/i.exec(uri);
    if (!m) throw new MediaError(asset.id, "unreadable");
    const buf = Buffer.from(m[1]!, "base64");
    if (buf.length > cfg.maxInputBytes) throw new MediaError(asset.id, "too_large");
    return buf;
  }
  if (/^https?:\/\//i.test(uri)) {
    let url: URL;
    try {
      url = new URL(uri);
    } catch {
      throw new MediaError(asset.id, "not_allowed");
    }
    // No SSRF: https only, explicit host allow-list, no redirects, bounded size.
    if (url.protocol !== "https:" || !cfg.allowedHosts.includes(url.hostname)) throw new MediaError(asset.id, "not_allowed");
    const res = await fetch(url, { redirect: "error", signal: signal ?? AbortSignal.timeout(15_000) }).catch(() => {
      throw new MediaError(asset.id, "unreadable");
    });
    if (!res.ok) throw new MediaError(asset.id, "unreadable");
    const len = Number(res.headers.get("content-length") ?? 0);
    if (len > cfg.maxInputBytes) throw new MediaError(asset.id, "too_large");
    const buf = Buffer.from(await res.arrayBuffer());
    if (buf.length > cfg.maxInputBytes) throw new MediaError(asset.id, "too_large");
    return buf;
  }
  return readFile(await localMediaPath(asset, cfg, cfg.maxInputBytes));
}

/** Local decoders only receive files contained by the media root, including after symlink resolution. */
export async function localMediaPath(asset: MediaAsset, cfg: VerifierConfig["media"], maxBytes: number): Promise<string> {
  const uri = asset.uri.trim();
  if (/^[a-z][a-z0-9+.-]*:/i.test(uri) && !uri.startsWith("file://")) throw new MediaError(asset.id, "not_allowed");
  if (!cfg.root) throw new MediaError(asset.id, "not_allowed");
  const raw = uri.startsWith("file://") ? fileURLToPath(uri) : uri;
  const root = await realpath(cfg.root).catch(() => {
    throw new MediaError(asset.id, "not_allowed");
  });
  const resolved = await realpath(path.resolve(root, raw)).catch(() => {
    throw new MediaError(asset.id, "unreadable");
  });
  if (resolved !== root && !resolved.startsWith(root + path.sep)) throw new MediaError(asset.id, "not_allowed");
  const st = await stat(resolved);
  if (!st.isFile()) throw new MediaError(asset.id, "unreadable");
  if (st.size > maxBytes) throw new MediaError(asset.id, "too_large");
  return resolved;
}

/** Decode (format sniffed from bytes, not the declared mimeType), auto-rotate, downscale, re-encode as JPEG. */
export async function prepareImage(asset: MediaAsset, cfg: VerifierConfig["media"], signal?: AbortSignal): Promise<PreparedImage> {
  if (asset.kind === "video") throw new MediaError(asset.id, "unreadable");
  const bytes = await readBytes(asset, cfg, signal);
  let out;
  try {
    out = await sharp(bytes, { limitInputPixels: 50_000_000, failOn: "error" })
      .rotate()
      .resize({ width: cfg.maxLongEdgePx, height: cfg.maxLongEdgePx, fit: "inside", withoutEnlargement: true })
      .jpeg({ quality: 80 })
      .toBuffer({ resolveWithObject: true });
  } catch {
    throw new MediaError(asset.id, "unreadable");
  }
  return {
    id: asset.id,
    kind: asset.kind,
    sourceVideoId: asset.sourceVideoId,
    atSeconds: asset.atSeconds,
    base64: out.data.toString("base64"),
    mediaType: "image/jpeg",
    width: out.info.width,
    height: out.info.height,
    sha256: createHash("sha256").update(bytes).digest("hex"),
    estTokens: Math.ceil((out.info.width * out.info.height) / 784),
  };
}

/** Drops byte-identical duplicates (same photo uploaded twice costs tokens for nothing). */
export function dedupeImages(images: PreparedImage[]): PreparedImage[] {
  const seen = new Set<string>();
  return images.filter((i) => (seen.has(i.sha256) ? false : (seen.add(i.sha256), true)));
}
