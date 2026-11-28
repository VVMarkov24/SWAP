import { createHash } from "node:crypto";

/** Small in-memory TTL cache with insertion-order eviction. Values are deep-copied in and out. */
export class ResultCache<T> {
  private readonly map = new Map<string, { at: number; value: string }>();
  constructor(
    private readonly ttlMs: number,
    private readonly maxEntries = 500,
    private readonly now: () => number = Date.now,
  ) {}

  get(key: string): T | undefined {
    const e = this.map.get(key);
    if (!e) return undefined;
    if (this.now() - e.at > this.ttlMs) {
      this.map.delete(key);
      return undefined;
    }
    return JSON.parse(e.value) as T;
  }

  set(key: string, value: T): void {
    if (this.ttlMs <= 0) return;
    this.map.delete(key);
    this.map.set(key, { at: this.now(), value: JSON.stringify(value) });
    while (this.map.size > this.maxEntries) this.map.delete(this.map.keys().next().value!);
  }
}

/** Stable JSON (sorted keys) so the same submission always hashes the same. */
export function canonicalJson(v: unknown): string {
  if (Array.isArray(v)) return `[${v.map(canonicalJson).join(",")}]`;
  if (v && typeof v === "object") {
    return `{${Object.keys(v)
      .sort()
      .filter((k) => (v as Record<string, unknown>)[k] !== undefined)
      .map((k) => `${JSON.stringify(k)}:${canonicalJson((v as Record<string, unknown>)[k])}`)
      .join(",")}}`;
  }
  return JSON.stringify(v);
}

export function sha256(s: string): string {
  return createHash("sha256").update(s).digest("hex");
}
