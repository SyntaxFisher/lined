import Anthropic from "@anthropic-ai/sdk";
import assert from "node:assert/strict";
import type { AddressInfo } from "node:net";
import { test, type TestContext } from "node:test";
import { Accounts, microdollars } from "../src/accounts.ts";
import { createApp } from "../src/app.ts";
import { Budget } from "../src/budget.ts";
import { ClaudeExplainer } from "../src/explanation.ts";
import { startFakeClaude, type Script } from "./fake-claude.ts";

const picture = Buffer.from([0xff, 0xd8, 0xff, 0xe0, 1, 2, 3]).toString("base64");
const passage = { region: picture, page: picture };
/** 3000 tokens in at $4 and 200 out at $20 per million. */
const costOfAnswer = 16_000;

async function start(t: TestContext, script: Script, { budget = 5, total = 20 } = {}) {
  const claude = await startFakeClaude(script);
  const accounts = new Accounts(":memory:");
  const token = accounts.add("reader", budget * microdollars);
  const logs: string[] = [];
  const server = createApp({
    accounts,
    budget: new Budget(accounts, total * microdollars),
    explainer: new ClaudeExplainer(new Anthropic({ apiKey: "test", baseURL: claude.url, maxRetries: 0 }), "claude-opus-5-6"),
    log: (entry) => logs.push(JSON.stringify(entry)),
  });
  await new Promise<void>((resolve) => server.listen(0, "127.0.0.1", resolve));
  t.after(() => {
    server.closeAllConnections();
    server.close();
    claude.close();
  });
  const url = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
  const send = (path: string, init: RequestInit = {}, bearer = token) =>
    fetch(url + path, { ...init, headers: { authorization: `Bearer ${bearer}` } });
  const explain = (body: unknown = passage, init: RequestInit = {}) =>
    send("/v1/explanations", { method: "POST", body: typeof body === "string" ? body : JSON.stringify(body), ...init });
  const account = accounts.find(token)!;
  return { accounts, account, claude, logs, send, explain, url };
}

function events(stream: string): { name: string; data: any }[] {
  return stream
    .split("\n\n")
    .filter((block) => block.startsWith("event: "))
    .map((block) => {
      const [name, data] = block.split("\n");
      return { name: name!.slice(7), data: JSON.parse(data!.slice(6)) };
    });
}

test("streams an explanation and charges the account for it", async (t) => {
  const { accounts, account, claude, explain } = await start(t, { text: ["The power ", "rule."] });
  const response = await explain();
  assert.equal(response.status, 200);
  const received = events(await response.text());
  assert.deepEqual(received.map((event) => event.name), ["text", "text", "done"]);
  assert.equal(received[0]!.data.text + received[1]!.data.text, "The power rule.");
  assert.equal(received[2]!.data.truncated, false);
  assert.equal(received[2]!.data.quota.remaining, 1 - costOfAnswer / (5 * microdollars));
  assert.equal(accounts.spent(account), costOfAnswer);

  const [request] = claude.requests;
  assert.equal(request.model, "claude-opus-5-6");
  assert.equal(request.fallbacks, "default");
  assert.equal(request.messages[0].content.filter((block: any) => block.type === "image").length, 2);
});

test("hands the text out while the model is still writing", async (t) => {
  const { explain } = await start(t, { text: ["first ", "second"], pace: 150 });
  const reader = (await explain()).body!.getReader();
  const chunk = new TextDecoder().decode((await reader.read()).value);
  assert.match(chunk, /first/);
  assert.doesNotMatch(chunk, /second/);
  await reader.cancel();
});

test("refuses unknown tokens without asking the model", async (t) => {
  const { claude, send, url } = await start(t, { text: ["x"] });
  assert.equal((await send("/v1/account", {}, "wrong")).status, 401);
  assert.equal((await send("/v1/explanations", { method: "POST", body: JSON.stringify(passage) }, "wrong")).status, 401);
  assert.equal((await fetch(`${url}/v1/account`)).status, 401);
  assert.equal(claude.requests.length, 0);
});

test("tells an app that is still sending why it is refused", async (t) => {
  const { send } = await start(t, { text: ["x"] });
  for (let attempt = 0; attempt < 10; attempt++) {
    const response = await send("/v1/explanations", { method: "POST", body: "A".repeat(3 * 1024 * 1024) }, "wrong");
    assert.equal(response.status, 401);
  }
});

test("refuses what is not a passage", async (t) => {
  const { claude, explain, send } = await start(t, { text: ["x"] });
  for (const body of ["no json", "null", {}, { region: picture }, { region: "aGk=", page: picture }, { region: `${picture}"`, page: picture }]) {
    assert.equal((await explain(body)).status, 400);
  }
  assert.equal((await explain({ region: "/9j/" + "A".repeat(7 * 1024 * 1024), page: picture })).status, 413);
  assert.equal((await send("/v1/messages", { method: "POST" })).status, 404);
  assert.equal(claude.requests.length, 0);
});

test("stops before an account's budget is exceeded", async (t) => {
  // One answer can cost up to $0.168, so $0.18 pays for the first but not for a second.
  const { accounts, account, claude, explain, send } = await start(t, { text: ["x"] }, { budget: 0.18 });
  await (await explain()).text();
  const response = await explain();
  assert.equal(response.status, 402);
  assert.deepEqual(await response.json(), { error: "quota_exceeded" });
  assert.equal(claude.requests.length, 1);
  assert.equal(accounts.spent(account), costOfAnswer);
  assert.ok(((await (await send("/v1/account")).json()) as any).quota.remaining < 1);
});

test("stops before the budget of the server is exceeded", async (t) => {
  const { claude, explain } = await start(t, { text: ["x"] }, { total: 0.1 });
  assert.equal((await explain()).status, 503);
  assert.equal(claude.requests.length, 0);
});

test("answers two requests of an account at once and no more", async (t) => {
  const { explain } = await start(t, { text: ["x"], pace: 200 });
  const running = [await explain(), await explain()];
  assert.equal((await explain()).status, 429);
  await Promise.all(running.map((response) => response.text()));
  assert.equal((await explain()).status, 200);
});

test("charges for an answer the app no longer waits for", async (t) => {
  const { accounts, account, explain } = await start(t, { text: ["a", "b"], pace: 100 });
  const abort = new AbortController();
  await explain(passage, { signal: abort.signal });
  abort.abort();
  for (let attempt = 0; attempt < 40 && accounts.spent(account) === 0; attempt++) await new Promise((resolve) => setTimeout(resolve, 50));
  assert.equal(accounts.spent(account), costOfAnswer);
});

test("reports failures of the model without details", async (t) => {
  const { accounts, account, explain, logs } = await start(t, { text: [], status: 500 });
  const stream = await (await explain()).text();
  assert.deepEqual(events(stream), [{ name: "error", data: { error: "model_unavailable" } }]);
  assert.equal(accounts.spent(account), 0);
  assert.doesNotMatch(stream + logs.join(), /secret detail/);
});

test("charges for what an answer that broke off has used", async (t) => {
  const { accounts, account, explain } = await start(t, { text: ["half"], breaksOff: true });
  const received = events(await (await explain()).text());
  assert.equal(received.at(-1)!.data.error, "model_unavailable");
  assert.ok(accounts.spent(account) >= 12_000);
});

test("tells when the model declined or ran out of room", async (t) => {
  const declined = await start(t, { text: [], stopReason: "refusal" });
  assert.equal(events(await (await declined.explain()).text()).at(-1)!.data.error, "declined");
  const truncated = await start(t, { text: ["a"], stopReason: "max_tokens" });
  assert.equal(events(await (await truncated.explain()).text()).at(-1)!.data.truncated, true);
});

test("logs neither pictures nor answers nor names nor tokens", async (t) => {
  const { explain, logs } = await start(t, { text: ["private answer"] });
  await (await explain()).text();
  assert.equal(logs.length, 1);
  assert.doesNotMatch(logs[0]!, new RegExp(`private|reader|${picture.slice(0, 8)}`));
});
