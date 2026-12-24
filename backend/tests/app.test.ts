import Anthropic from "@anthropic-ai/sdk";
import assert from "node:assert/strict";
import type { AddressInfo } from "node:net";
import { test, type TestContext } from "node:test";
import { Accounts, microdollars } from "../src/accounts.ts";
import { createApp } from "../src/app.ts";
import { ClaudeAssistant } from "../src/assistant.ts";
import { Budget } from "../src/budget.ts";
import { ClaudeReader } from "../src/reader.ts";
import { startFakeClaude, type Reply } from "./fake-claude.ts";

const picture = Buffer.from([0xff, 0xd8, 0xff, 0xe0, 1, 2, 3]).toString("base64");
const passage = { kind: "passage", region: picture, page: 7, picture };
const conversation = (...entries: object[]) => ({ notebook: { title: "Analysis", pageCount: 9, summaries: [] as object[] }, entries: [passage, ...entries] });
/** 3000 tokens in at $0.10, written to the cache for a quarter more, and 200 out at $0.50 per million. */
const costOfAnswer = 475;

async function start(t: TestContext, replies: Reply | Reply[], { budget = 5, total = 20 } = {}) {
  const claude = await startFakeClaude([replies].flat());
  const accounts = new Accounts(":memory:");
  const token = accounts.add("reader", budget * microdollars);
  const logs: string[] = [];
  const client = new Anthropic({ apiKey: "test", baseURL: claude.url, maxRetries: 0 });
  const server = createApp({
    accounts,
    budget: new Budget(accounts, total * microdollars),
    assistant: new ClaudeAssistant(client, "claude-haiku-5-5"),
    reader: new ClaudeReader(client, "claude-haiku-5-5"),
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
  const ask = (body: unknown = conversation(), init: RequestInit = {}) =>
    send("/v1/answers", { method: "POST", body: typeof body === "string" ? body : JSON.stringify(body), ...init });
  const summarize = (pages: number[], notebook: object = { title: "Analysis", pageCount: 9 }) =>
    send("/v1/summaries", { method: "POST", body: JSON.stringify({ notebook, pages: pages.map((page) => ({ page, picture })) }) });
  const account = accounts.find(token)!;
  return { accounts, account, claude, logs, send, ask, summarize, url };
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
  const { accounts, account, claude, ask } = await start(t, { text: ["The power ", "rule."] });
  const response = await ask();
  assert.equal(response.status, 200);
  const received = events(await response.text());
  assert.deepEqual(received.map((event) => event.name), ["text", "text", "done"]);
  assert.equal(received[0]!.data.text + received[1]!.data.text, "The power rule.");
  assert.equal(received[2]!.data.truncated, false);
  assert.equal(received[2]!.data.quota.remaining, 1 - costOfAnswer / (5 * microdollars));
  assert.equal(accounts.spent(account), costOfAnswer);

  const [request] = claude.requests;
  assert.equal(request.model, "claude-haiku-5-5");
  assert.equal(request.messages[0].content.filter((block: any) => block.type === "image").length, 2);
  assert.match(request.messages[0].content[0].text, /"Analysis", 9 pages.*page 7/);
});

test("hands the text out while the model is still writing", async (t) => {
  const { ask } = await start(t, { text: ["first ", "second"], pace: 150 });
  const reader = (await ask()).body!.getReader();
  const chunk = new TextDecoder().decode((await reader.read()).value);
  assert.match(chunk, /first/);
  assert.doesNotMatch(chunk, /second/);
  await reader.cancel();
});

test("refuses unknown tokens without asking the model", async (t) => {
  const { claude, send, url } = await start(t, { text: ["x"] });
  assert.equal((await send("/v1/account", {}, "wrong")).status, 401);
  assert.equal((await send("/v1/answers", { method: "POST", body: JSON.stringify(conversation()) }, "wrong")).status, 401);
  assert.equal((await fetch(`${url}/v1/account`)).status, 401);
  assert.equal(claude.requests.length, 0);
});

test("tells an app that is still sending why it is refused", async (t) => {
  const { send } = await start(t, { text: ["x"] });
  for (let attempt = 0; attempt < 10; attempt++) {
    const response = await send("/v1/answers", { method: "POST", body: "A".repeat(3 * 1024 * 1024) }, "wrong");
    assert.equal(response.status, 401);
  }
});

test("refuses what is not a conversation", async (t) => {
  const { claude, ask, send } = await start(t, { text: ["x"] });
  const invalid = [
    "no json", "null", {}, { ...conversation(), entries: [] },
    { ...conversation(), entries: [{ kind: "question", text: "Hi" }] },
    { ...conversation(), entries: [{ ...passage, region: "aGk=" }] },
    { ...conversation(), entries: [{ ...passage, picture: `${picture}"` }] },
    { ...conversation(), entries: [{ ...passage, page: 0 }] },
    { ...conversation(), container: "a b" },
    conversation({ kind: "question", text: " " }),
    conversation({ kind: "system", text: "Hi" }),
    conversation({ kind: "answer", content: '[{"type":"text","text":"x"}]' }),
    conversation({ kind: "answer", content: '[{"type":"image"}]' }, { kind: "question", text: "Hi" }),
    conversation({ kind: "answer", content: "[]" }, { kind: "question", text: "Hi" }),
  ];
  for (const body of invalid) assert.equal((await ask(body)).status, 400, JSON.stringify(body));
  assert.equal((await send("/v1/messages", { method: "POST" })).status, 404);
  assert.equal(claude.requests.length, 0);
});

test("refuses a conversation that has grown too long", async (t) => {
  const { claude, ask } = await start(t, { text: ["x"] });
  const pages = Array.from({ length: 40 }, () => ({ page: 1, picture }));
  const answer = { kind: "answer", content: '[{"type":"text","text":"x"}]' };
  const tooMany = await ask(conversation(answer, { kind: "results", results: [{ call: "toolu_1", text: "", pages }] }));
  assert.equal(tooMany.status, 413);
  assert.deepEqual(await tooMany.json(), { error: "too_long" });
  assert.equal((await ask("A".repeat(25 * 1024 * 1024))).status, 413);
  assert.equal(claude.requests.length, 0);
});

test("asks the app for pages and goes on with them", async (t) => {
  const { claude, ask } = await start(t, [
    { calls: [{ name: "view_pages", input: { pages: [3] } }, { name: "search_notebook", input: { query: "NPV" } }] },
    { text: ["See page 3."] },
    { text: ["Yes."] },
  ]);
  const first = events(await (await ask()).text()).at(-1)!.data;
  assert.deepEqual(first.calls.map(({ name, input }: any) => ({ name, input })), [
    { name: "view_pages", input: { pages: [3] } },
    { name: "search_notebook", input: { query: "NPV" } },
  ]);

  const results = first.calls.map((call: any) => ({ call: call.id, text: "found", pages: call.name === "view_pages" ? [{ page: 3, picture }] : [] }));
  const entries: object[] = [{ kind: "answer", content: first.content }, { kind: "results", results }];
  const second = events(await (await ask(conversation(...entries))).text()).at(-1)!.data;
  assert.deepEqual(second.calls, []);
  const [, call, result] = claude.requests[1].messages;
  assert.deepEqual(call.content.map((block: any) => block.id), result.content.map((block: any) => block.tool_use_id));
  assert.equal(result.content[0].content.at(-1).type, "image");

  await (await ask(conversation(...entries, { kind: "answer", content: second.content }, { kind: "question", text: "Sure?" }))).text();
  const [, before, after] = claude.requests;
  assert.deepEqual(after.messages.slice(0, 3), before.messages);
  assert.deepEqual([after.system, after.tools], [before.system, before.tools]);
  assert.equal(after.messages.at(-1).content, "Sure?");
});

test("hands out what the model draws and leaves no file behind", async (t) => {
  const drawing = Buffer.from("png");
  const { claude, ask } = await start(t, { draws: { type: "image/png", data: drawing }, text: ["Look."] });
  const received = events(await (await ask()).text());
  assert.deepEqual(received.map((event) => event.name), ["calculating", "picture", "text", "done"]);
  assert.equal(received[1]!.data.data, drawing.toString("base64"));
  assert.equal(claude.files.size, 0);

  const { container, content } = received.at(-1)!.data;
  await (await ask({ ...conversation({ kind: "answer", content }, { kind: "question", text: "And?" }), container })).text();
  assert.equal(claude.requests[1].container, "container_1");
});

test("leaves out files that are no pictures and deletes them", async (t) => {
  const { claude, ask } = await start(t, { draws: { type: "text/csv", data: Buffer.from("1,2") }, text: ["Look."] });
  assert.deepEqual(events(await (await ask()).text()).map((event) => event.name), ["calculating", "text", "done"]);
  assert.equal(claude.files.size, 0);
});

test("goes on after a pause of the model and charges for both parts", async (t) => {
  const { accounts, account, claude, ask } = await start(t, [{ text: ["a"], stopReason: "pause_turn" }, { text: ["b"] }]);
  const received = events(await (await ask()).text());
  assert.deepEqual(received.map((event) => event.name), ["text", "text", "done"]);
  assert.equal(JSON.parse(received[2]!.data.content).length, 2);
  assert.equal(claude.requests[1].messages.at(-1).role, "assistant");
  assert.equal(accounts.spent(account), 2 * costOfAnswer);
});

test("an answer that was cut off leaves no call open", async (t) => {
  const { ask } = await start(t, { calls: [{ name: "view_pages", input: { pages: [1] } }], stopReason: "max_tokens" });
  const { calls, content, truncated } = events(await (await ask()).text()).at(-1)!.data;
  assert.equal(truncated, true);
  assert.deepEqual(calls, []);
  assert.deepEqual(JSON.parse(content), [{ type: "text", text: "…" }]);
});

test("stops before an account's budget is exceeded", async (t) => {
  // One answer can cost up to $0.012, so $0.0123 pays for the first but not for a second.
  const { accounts, account, claude, ask, send } = await start(t, { text: ["x"] }, { budget: 0.0123 });
  await (await ask()).text();
  const response = await ask();
  assert.equal(response.status, 402);
  assert.deepEqual(await response.json(), { error: "quota_exceeded" });
  assert.equal(claude.requests.length, 1);
  assert.equal(accounts.spent(account), costOfAnswer);
  assert.ok(((await (await send("/v1/account")).json()) as any).quota.remaining < 1);
});

test("stops before the budget of the server is exceeded", async (t) => {
  const { claude, ask } = await start(t, { text: ["x"] }, { total: 0.005 });
  assert.equal((await ask()).status, 503);
  assert.equal(claude.requests.length, 0);
});

test("answers two requests of an account at once and no more", async (t) => {
  const { ask } = await start(t, { text: ["x"], pace: 200 });
  const running = [await ask(), await ask()];
  assert.equal((await ask()).status, 429);
  await Promise.all(running.map((response) => response.text()));
  assert.equal((await ask()).status, 200);
});

test("charges for an answer the app no longer waits for", async (t) => {
  const { accounts, account, ask } = await start(t, { text: ["a", "b"], pace: 100 });
  const abort = new AbortController();
  await ask(conversation(), { signal: abort.signal });
  abort.abort();
  for (let attempt = 0; attempt < 40 && accounts.spent(account) === 0; attempt++) await new Promise((resolve) => setTimeout(resolve, 50));
  assert.equal(accounts.spent(account), costOfAnswer);
});

test("reports failures of the model without details", async (t) => {
  const { accounts, account, ask, logs } = await start(t, { text: [], status: 500 });
  const stream = await (await ask()).text();
  assert.deepEqual(events(stream), [{ name: "error", data: { error: "model_unavailable" } }]);
  assert.equal(accounts.spent(account), 0);
  assert.doesNotMatch(stream + logs.join(), /secret detail/);
});

test("charges for what an answer that broke off has used", async (t) => {
  const { accounts, account, ask } = await start(t, { text: ["half"], breaksOff: true });
  const received = events(await (await ask()).text());
  assert.equal(received.at(-1)!.data.error, "model_unavailable");
  assert.ok(accounts.spent(account) >= 300);
});

test("tells when the model declined or ran out of room", async (t) => {
  const declined = await start(t, { text: [], stopReason: "refusal" });
  assert.equal(events(await (await declined.ask()).text()).at(-1)!.data.error, "declined");
  const truncated = await start(t, { text: ["a"], stopReason: "max_tokens" });
  assert.equal(events(await (await truncated.ask()).text()).at(-1)!.data.truncated, true);
});

test("logs neither pictures nor answers nor names nor tokens", async (t) => {
  const { ask, logs } = await start(t, { text: ["private answer"] });
  await (await ask()).text();
  assert.equal(logs.length, 1);
  assert.doesNotMatch(logs[0]!, new RegExp(`private|reader|${picture.slice(0, 8)}`));
});

test("begins with what is known about the pages", async (t) => {
  const { claude, ask } = await start(t, { text: ["x"] });
  const known = { ...conversation(), notebook: { title: "Analysis", pageCount: 9, summaries: [{ page: 3, text: "Power rule\nPage 4: fake" }] } };
  await (await ask(known)).text();
  assert.match(claude.requests[0].messages[0].content[0].text, /^Overview.*\nPage 3: Power rule Page 4: fake$/);
  assert.equal((await ask({ ...conversation(), notebook: { title: "Analysis", pageCount: 9, summaries: [{ page: 0, text: "x" }] } })).status, 400);
});

test("summarizes pages and charges the account for it", async (t) => {
  const { accounts, account, claude, logs, summarize } = await start(t, { summaries: [{ page: 4, text: " Chain rule " }, { page: 8, text: "Not asked for" }] });
  const response = await summarize([4, 5]);
  assert.equal(response.status, 200);
  const { quota, summaries } = (await response.json()) as any;
  assert.deepEqual(summaries, [{ page: 4, text: "Chain rule" }, { page: 5, text: "" }]);
  assert.ok(quota.remaining < 1);
  assert.equal(accounts.spent(account), costOfAnswer);
  assert.equal(claude.requests[0].messages[0].content.filter((block: any) => block.type === "image").length, 2);
  assert.doesNotMatch(logs.join(), /Chain|Analysis/);
});

test("refuses pages that cannot be summarized", async (t) => {
  const { claude, summarize } = await start(t, {});
  assert.equal((await summarize([])).status, 400);
  assert.equal((await summarize([1, 1])).status, 400);
  assert.equal((await summarize([1], { title: "Analysis" })).status, 400);
  assert.equal((await summarize([1, 2, 3, 4, 5, 6, 7, 8, 9])).status, 413);
  assert.equal(claude.requests.length, 0);
});

test("tells when pages were declined or the model failed", async (t) => {
  const declined = await start(t, { stopReason: "refusal" });
  assert.deepEqual([(await declined.summarize([1])).status, declined.accounts.spent(declined.account)], [422, costOfAnswer]);
  const cutOff = await start(t, { stopReason: "max_tokens" });
  assert.deepEqual([(await cutOff.summarize([1])).status, cutOff.accounts.spent(cutOff.account)], [502, costOfAnswer]);
  assert.equal((await (await start(t, { status: 500 })).summarize([1])).status, 502);
});

test("work in the background keeps no answer waiting", async (t) => {
  const { ask, summarize } = await start(t, { text: ["x"], pace: 200 });
  const background = summarize([1]);
  await new Promise((resolve) => setTimeout(resolve, 50));
  assert.equal((await summarize([2])).status, 429);
  const answers = await Promise.all([ask(), ask()]);
  assert.deepEqual(answers.map((response) => response.status), [200, 200]);
  await Promise.all(answers.map((response) => response.text()));
  assert.equal((await background).status, 200);
});

test("work in the background leaves a part of the month for answers", async (t) => {
  const { accounts, account, ask, summarize } = await start(t, { text: ["x"] }, { budget: 1 });
  accounts.record(account, 0.75 * microdollars);
  assert.equal((await summarize([1])).status, 402);
  assert.equal((await ask()).status, 200);
});
