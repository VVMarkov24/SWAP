import { describe, expect, it } from "vitest";
import { loadConfig } from "../src/config.ts";
import { priceFor } from "../src/pricing.ts";

describe("model configuration", () => {
  it("defaults to Sonnet for vision/search and Haiku for light work", () => {
    expect(loadConfig({}).models).toEqual({
      vision: "claude-sonnet-5-5",
      search: "claude-sonnet-5-5",
      light: "claude-haiku-5-5",
    });
  });

  it("routes legacy Opus model values away from Opus by stage", () => {
    expect(loadConfig({
      VERIFIER_VISION_MODEL: "claude-opus-5-5",
      VERIFIER_SEARCH_MODEL: "claude-opus-4-1",
      VERIFIER_LIGHT_MODEL: "claude-opus-5-5-20251101",
    }).models).toEqual({
      vision: "claude-sonnet-5-5",
      search: "claude-sonnet-5-5",
      light: "claude-haiku-5-5",
    });
  });

  it("preserves supported Haiku overrides and no longer registers an Opus price", () => {
    expect(loadConfig({
      VERIFIER_VISION_MODEL: "claude-haiku-5-5",
      VERIFIER_SEARCH_MODEL: "claude-haiku-5-5",
      VERIFIER_LIGHT_MODEL: "claude-haiku-5-5",
    }).models).toEqual({
      vision: "claude-haiku-5-5",
      search: "claude-haiku-5-5",
      light: "claude-haiku-5-5",
    });
    expect(() => priceFor("claude-opus-5-5")).toThrow(/No price configured/);
  });

  it.each(["__proto__", "constructor", "toString"])("rejects inherited price key %s", (model) => {
    expect(() => priceFor(model)).toThrow(/No price configured/);
  });
});
