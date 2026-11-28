import type Anthropic from "@anthropic-ai/sdk";
import { describe, expect, it } from "vitest";
import { BudgetExceededError, DailyLedger, ValuationBudget } from "../src/budget.ts";
import { budgetedCall, type LlmCall, type LlmClient } from "../src/llm.ts";
import { worstCaseCost } from "../src/pricing.ts";

const params = {
  model: "claude-haiku-5-5",
  max_tokens: 100,
  messages: [{ role: "user", content: "hello" }],
} as Anthropic.MessageCreateParamsNonStreaming;

const cost = worstCaseCost(params.model, 100, params.max_tokens);
const call = { purpose: "vision", params, timeoutMs: 1_000 } as const;

function response(): Anthropic.Message {
  return {
    id: "msg_replay",
    type: "message",
    role: "assistant",
    model: params.model,
    content: [{ type: "text", text: "ok" }],
    stop_reason: "end_turn",
    stop_sequence: null,
    usage: {
      input_tokens: 100,
      output_tokens: 10,
      cache_creation_input_tokens: 0,
      cache_read_input_tokens: 0,
      server_tool_use: null,
    },
  } as Anthropic.Message;
}

function gate<T>() {
  let resolve!: (value: T) => void;
  let reject!: (reason: unknown) => void;
  const promise = new Promise<T>((res, rej) => {
    resolve = res;
    reject = rej;
  });
  return { promise, resolve, reject };
}

class DeferredClient implements LlmClient {
  calls = 0;
  readonly pending = gate<Anthropic.Message>();

  create(_call: LlmCall): Promise<Anthropic.Message> {
    this.calls += 1;
    return this.pending.promise;
  }
}

describe("verifier spend reservations", () => {
  it("holds owner capacity while a provider call is in flight and releases unused estimate on success", async () => {
    const ledger = new DailyLedger();
    const owner = new ValuationBudget(1, "owner-a", ledger, cost, 1);
    const client = new DeferredClient();
    const first = budgetedCall(client, owner, call, 100, new AbortController().signal);

    await expect(budgetedCall(new DeferredClient(), new ValuationBudget(1, "owner-a", ledger, cost, 1), call, 100,
      new AbortController().signal)).rejects.toMatchObject<Partial<BudgetExceededError>>({ scope: "owner" });
    expect(client.calls).toBe(1);

    client.pending.resolve(response());
    await first;
    expect(owner.spentUsd).toBeLessThan(cost);
    expect(ledger.spentBy("owner-a")).toBe(owner.spentUsd);

    const next = new DeferredClient();
    const smallerCall = { ...call, params: { ...params, max_tokens: 10 } };
    const nextCall = budgetedCall(next, new ValuationBudget(1, "owner-a", ledger, cost, 1), smallerCall, 10,
      new AbortController().signal);
    expect(next.calls).toBe(1);
    next.pending.resolve(response());
    await nextCall;
  });

  it("holds global capacity across different owners while a call is in flight", async () => {
    const ledger = new DailyLedger();
    const firstClient = new DeferredClient();
    const first = budgetedCall(firstClient, new ValuationBudget(1, "owner-a", ledger, 1, cost), call, 100,
      new AbortController().signal);

    await expect(budgetedCall(new DeferredClient(), new ValuationBudget(1, "owner-b", ledger, 1, cost), call, 100,
      new AbortController().signal)).rejects.toMatchObject<Partial<BudgetExceededError>>({ scope: "global" });
    firstClient.pending.resolve(response());
    await first;
    expect(ledger.spentTotal()).toBeLessThan(cost);
  });

  it("holds the per-valuation cap across concurrent calls", async () => {
    const ledger = new DailyLedger();
    const budget = new ValuationBudget(cost, "owner-a", ledger, cost * 2, cost * 2);
    const client = new DeferredClient();
    const first = budgetedCall(client, budget, call, 100, new AbortController().signal);

    await expect(budgetedCall(new DeferredClient(), budget, call, 100, new AbortController().signal))
      .rejects.toMatchObject<Partial<BudgetExceededError>>({ scope: "valuation" });
    client.pending.resolve(response());
    await first;
  });

  it("charges the reservation as exposure when a provider call fails", async () => {
    const ledger = new DailyLedger();
    const budget = new ValuationBudget(1, "owner-a", ledger, 1, 1);
    const failing: LlmClient = { create: async () => { throw new Error("network failed"); } };

    await expect(budgetedCall(failing, budget, call, 100, new AbortController().signal)).rejects.toMatchObject({
      name: "VerifierUnavailableError",
    });
    expect(budget.spentUsd).toBe(cost);
    expect(ledger.spentBy("owner-a")).toBe(cost);
    expect(budget.calls).toMatchObject([{ exposure: true, usd: cost }]);
  });

  it("does not reserve or call the provider when already cancelled", async () => {
    const ledger = new DailyLedger();
    const budget = new ValuationBudget(1, "owner-a", ledger, cost, cost);
    const client = new DeferredClient();
    const controller = new AbortController();
    controller.abort(new Error("cancelled before start"));

    await expect(budgetedCall(client, budget, call, 100, controller.signal)).rejects.toThrow("cancelled before start");
    expect(client.calls).toBe(0);
    expect(ledger.spentBy("owner-a")).toBe(0);

    const next = new DeferredClient();
    const started = budgetedCall(next, budget, call, 100, new AbortController().signal);
    next.pending.resolve(response());
    await started;
  });

  it("settles an overnight request against its start day, leaving the new day's cap clear", () => {
    let now = new Date("2026-11-28T23:59:59Z");
    const ledger = new DailyLedger(() => now);
    const budget = new ValuationBudget(1, "owner-a", ledger, cost, cost);
    const reservation = budget.reserve(cost);
    now = new Date("2026-11-29T00:00:01Z");
    budget.settle(reservation, { purpose: "vision", model: params.model, usd: cost / 2, exposure: false,
      inputTokens: 100, outputTokens: 10, searches: 0 });

    expect(ledger.spentBy("owner-a")).toBe(0);
    expect(ledger.spentTotal()).toBe(0);
    expect(() => new ValuationBudget(1, "owner-a", ledger, cost, cost).reserve(cost)).not.toThrow();
  });
});
