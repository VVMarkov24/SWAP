import { execFile } from "node:child_process";
import { mkdtemp, readdir, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import path from "node:path";
import { promisify } from "node:util";
import type { MediaAsset } from "@swap/contracts";
import type { VerifierConfig } from "./config.ts";
import { localMediaPath, MediaError, prepareImage, type PreparedImage } from "./media.ts";

const exec = promisify(execFile);
export type VideoFrameExtractor = (asset: MediaAsset, cfg: VerifierConfig["media"], signal: AbortSignal) => Promise<PreparedImage[]>;
export class VideoDecoderUnavailableError extends Error {
  constructor() {
    super("FFmpeg executable is unavailable");
    this.name = "VideoDecoderUnavailableError";
  }
}

/** Extract evenly spaced frames from bounded local uploads. Each invocation gets an isolated temporary directory. */
export const extractVideoFrames: VideoFrameExtractor = async (asset, cfg, signal) => {
  const input = await localMediaPath(asset, cfg, 200 * 1024 * 1024);
  const boundedSignal = AbortSignal.any([signal, AbortSignal.timeout(cfg.videoTimeoutMs)]);
  const dir = await mkdtemp(path.join(tmpdir(), "swap-video-"));
  const inputArgs = [
    "-nostdin", "-hide_banner", "-threads", "1", "-max_alloc", "268435456",
    "-protocol_whitelist", "file,pipe", "-format_whitelist", "mov,matroska,webm", "-i", input,
  ];
  const options = { signal: boundedSignal, maxBuffer: 1024 * 1024, windowsHide: true };
  try {
    // Decode zero frames to read container metadata before spending time on the video.
    const probe = await exec(cfg.ffmpegPath, [...inputArgs, "-map", "0:v:0", "-frames:v", "0", "-f", "null", "-"], options);
    const durationText = /Duration:\s*(\d+):(\d+):(\d+(?:\.\d+)?)/.exec(probe.stderr);
    const duration = durationText ? Number(durationText[1]) * 3600 + Number(durationText[2]) * 60 + Number(durationText[3]) : NaN;
    if (!Number.isFinite(duration) || duration <= 0 || duration > cfg.maxVideoSeconds) throw new MediaError(asset.id, "unreadable");
    const count = Math.min(cfg.maxFramesPerVideo, cfg.maxFrames);
    if (count < 1) return [];
    const fps = count / duration;
    await exec(cfg.ffmpegPath, [
      ...inputArgs, "-an", "-sn", "-dn", "-t", String(cfg.maxVideoSeconds),
      "-vf", `fps=${fps},scale=w='min(${cfg.maxLongEdgePx},iw)':h='min(${cfg.maxLongEdgePx},ih)':force_original_aspect_ratio=decrease`,
      "-frames:v", String(count), "-threads", "1", "-q:v", "3", path.join(dir, "frame-%02d.jpg"),
    ], options);
    const files = (await readdir(dir)).filter((file) => /^frame-\d+\.jpg$/.test(file)).sort();
    if (!files.length) throw new MediaError(asset.id, "unreadable");
    return await Promise.all(files.map((file, index) => prepareImage({
      id: `${asset.id}:frame:${index + 1}`,
      kind: "video_frame",
      mimeType: "image/jpeg",
      uri: path.join(dir, file),
      sourceVideoId: asset.id,
      atSeconds: Math.min(duration, (index + 0.5) / fps),
    }, { ...cfg, root: dir }, boundedSignal)));
  } catch (error) {
    if (signal.aborted) throw signal.reason ?? error;
    if ((error as NodeJS.ErrnoException).code === "ENOENT") throw new VideoDecoderUnavailableError();
    // Unsupported media and bounded decoding failures require replacement media.
    throw new MediaError(asset.id, "unreadable");
  } finally {
    await rm(dir, { recursive: true, force: true });
  }
};
