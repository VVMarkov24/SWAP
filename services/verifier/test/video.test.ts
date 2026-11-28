import { execFile } from "node:child_process";
import { mkdtemp, readFile, rm, symlink, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import path from "node:path";
import { promisify } from "node:util";
import { describe, expect, it } from "vitest";
import { loadConfig } from "../src/config.ts";
import { extractVideoFrames, VideoDecoderUnavailableError } from "../src/video.ts";

const exec = promisify(execFile);
const ffmpeg = process.env.VERIFIER_TEST_FFMPEG_PATH;
const asset = (uri: string) => ({ id: "video-1", kind: "video" as const, mimeType: "video/mp4", uri });

describe("local video decoding", () => {
  it("rejects remote paths and symlinks escaping the upload root before invoking a decoder", async () => {
    const dir = await mkdtemp(path.join(tmpdir(), "swap-video-test-"));
    try {
      const cfg = loadConfig({ VERIFIER_MEDIA_ROOT: dir }).media;
      await expect(extractVideoFrames(asset("https://example.com/movie.mp4"), cfg, new AbortController().signal)).rejects.toMatchObject({ reason: "not_allowed" });
      await symlink(process.execPath, path.join(dir, "escape.mp4"));
      await expect(extractVideoFrames(asset(path.join(dir, "escape.mp4")), cfg, new AbortController().signal)).rejects.toMatchObject({ reason: "not_allowed" });
      await writeFile(path.join(dir, "video.mp4"), "not a video");
      await expect(extractVideoFrames(asset(path.join(dir, "video.mp4")), { ...cfg, ffmpegPath: path.join(dir, "missing-decoder") }, new AbortController().signal)).rejects.toBeInstanceOf(VideoDecoderUnavailableError);
    } finally { await rm(dir, { recursive: true, force: true }); }
  });

  it.skipIf(!ffmpeg)("extracts actual MP4 frames and rejects excessive duration and corrupt data", async () => {
    const dir = await mkdtemp(path.join(tmpdir(), "swap-video-test-"));
    const video = path.join(dir, "item.mp4");
    try {
      await exec(ffmpeg!, ["-nostdin", "-hide_banner", "-loglevel", "error", "-f", "lavfi", "-i", "testsrc=size=64x64:rate=4", "-t", "2", "-pix_fmt", "yuv420p", "-c:v", "libx264", video]);
      const cfg = loadConfig({ VERIFIER_MEDIA_ROOT: dir, VERIFIER_FFMPEG_PATH: ffmpeg }).media;
      const frames = await extractVideoFrames(asset(video), cfg, new AbortController().signal);
      expect(frames).toHaveLength(4);
      expect(frames.map((frame) => frame.atSeconds)).toEqual([0.25, 0.75, 1.25, 1.75]);
      expect(frames.every((frame) => frame.sourceVideoId === "video-1" && frame.width === 64 && frame.height === 64)).toBe(true);
      expect(Buffer.from(frames[0]!.base64, "base64").subarray(0, 2)).toEqual(Buffer.from([0xff, 0xd8]));
      expect(await readFile(video)).toBeTruthy();
      await expect(extractVideoFrames(asset(video), { ...cfg, maxVideoSeconds: 1 }, new AbortController().signal)).rejects.toMatchObject({ reason: "unreadable" });
      await writeFile(video, "invalid container");
      await expect(extractVideoFrames(asset(video), cfg, new AbortController().signal)).rejects.toMatchObject({ reason: "unreadable" });
    } finally { await rm(dir, { recursive: true, force: true }); }
  });
});
