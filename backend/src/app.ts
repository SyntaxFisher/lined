import { createServer, type IncomingMessage, type Server, type ServerResponse } from "node:http";
import type { Account, Accounts } from "./accounts.ts";
import type { Answer, Assistant, Piece } from "./assistant.ts";
import type { Budget, Purpose, Refusal, Reservation } from "./budget.ts";
import { type Conversation, parseConversation } from "./conversation.ts";
import { InvalidRequest, RequestTooLong } from "./input.ts";
import { type Excerpt, parseExcerpt, type Reader } from "./reader.ts";

export interface Services {
  accounts: Accounts;
  budget: Budget;
  assistant: Assistant;
  reader: Reader;
  log: (entry: Record<string, unknown>) => void;
}

const maxBodyBytes = 24 * 1024 * 1024;

const refusalStatus: Record<Refusal, number> = { busy: 429, quota_exceeded: 402, server_budget_exceeded: 503 };

/** A failure the app is told about by its code. */
class RequestError extends Error {
  readonly status: number;
  readonly code: string;

  constructor(status: number, code: string) {
    super(code);
    this.status = status;
    this.code = code;
  }
}

/**
 * The HTTP interface of the app.
 *
 * - `GET /healthz` tells whether the server runs.
 * - `GET /v1/account` returns the account's quota.
 * - `POST /v1/answers` takes a conversation about a circled passage and streams what the AI says next
 *   as server-sent events.
 * - `POST /v1/summaries` takes a few pages of a notebook and returns what each is about. The app asks for
 *   it in the background, so it gives way to answers.
 *
 * The server holds the instructions and the tools of the model, so that a token is good for Lined's
 * features and not for free use of the key behind them. What the app sends passes through memory only
 * and is never logged.
 */
export function createApp(services: Services): Server {
  return createServer({ requestTimeout: 60_000 }, (request, response) => {
    handle(request, response, services).catch(async (error: unknown) => {
      await discardBody(request);
      if (error instanceof RequestError) return sendJSON(response, error.status, { error: error.code });
      services.log({ event: "failure", error: describe(error) });
      if (response.headersSent) response.end();
      else sendJSON(response, 500, { error: "internal" });
    });
  });
}

async function handle(request: IncomingMessage, response: ServerResponse, services: Services): Promise<void> {
  const path = (request.url ?? "").split("?")[0];
  switch (`${request.method} ${path}`) {
    case "GET /healthz":
      return sendJSON(response, 200, { ok: true });
    case "GET /v1/account":
      return sendJSON(response, 200, { quota: services.accounts.quota(authenticate(request, services)) });
    case "POST /v1/answers": {
      const account = authenticate(request, services);
      return answer(account, await readBody(request, parseConversation), response, services);
    }
    case "POST /v1/summaries": {
      const account = authenticate(request, services);
      return summarize(account, await readBody(request, parseExcerpt), response, services);
    }
    default:
      throw new RequestError(404, "not_found");
  }
}

function authenticate(request: IncomingMessage, { accounts }: Services): Account {
  const token = /^Bearer (\S+)$/.exec(request.headers.authorization ?? "")?.[1];
  const account = token && accounts.find(token);
  if (!account) throw new RequestError(401, "unauthorized");
  return account;
}

async function answer(account: Account, conversation: Conversation, response: ServerResponse, services: Services): Promise<void> {
  const { accounts, assistant, log } = services;
  const reservation = reserve(account, assistant.highestCost(conversation), "answer", services);

  const start = performance.now();
  let cost = 0;
  let result: Answer | "declined" | "failed";
  response.writeHead(200, { "content-type": "text/event-stream", "cache-control": "no-store", "x-accel-buffering": "no" });
  response.flushHeaders();
  // Keeps connections open that proxies would close while the model thinks.
  const heartbeat = setInterval(() => response.write(": waiting\n\n"), 10_000);
  try {
    // The answer is read to its end even if the app has left, because only then is its cost known.
    result = await assistant.answer(
      conversation,
      ({ kind, ...piece }: Piece) => sendEvent(response, kind, piece),
      (reported) => (cost += reported),
    );
  } catch (error) {
    result = "failed";
    log({ event: "model_failure", error: describe(error) });
  } finally {
    clearInterval(heartbeat);
    reservation.settle(cost);
  }
  if (typeof result === "object") {
    sendEvent(response, "done", { quota: accounts.quota(account), ...result });
  } else {
    sendEvent(response, "error", { error: result === "declined" ? "declined" : "model_unavailable" });
  }
  response.end();
  log({
    event: "answer",
    account: account.id,
    result: typeof result === "string" ? result : result.truncated ? "truncated" : result.calls.length ? "calls" : "finished",
    entries: conversation.entries.length,
    cost,
    milliseconds: Math.round(performance.now() - start),
  });
}

async function summarize(account: Account, excerpt: Excerpt, response: ServerResponse, services: Services): Promise<void> {
  const { accounts, reader, log } = services;
  const reservation = reserve(account, reader.highestCost(excerpt), "background", services);
  const start = performance.now();
  let cost = 0;
  let result: Awaited<ReturnType<Reader["summarize"]>> | "failed";
  try {
    result = await reader.summarize(excerpt, (reported) => (cost += reported));
  } catch (error) {
    result = "failed";
    log({ event: "model_failure", error: describe(error) });
  } finally {
    reservation.settle(cost);
  }
  if (typeof result === "object") sendJSON(response, 200, { quota: accounts.quota(account), summaries: result });
  else if (result === "declined") sendJSON(response, 422, { error: "declined" });
  else sendJSON(response, 502, { error: "model_unavailable" });
  log({
    event: "summaries",
    account: account.id,
    result: typeof result === "string" ? result : "finished",
    pages: excerpt.pages.length,
    cost,
    milliseconds: Math.round(performance.now() - start),
  });
}

function reserve(account: Account, highestCost: number, purpose: Purpose, { budget }: Services): Reservation {
  const reservation = budget.reserve(account, highestCost, purpose);
  if (typeof reservation === "string") throw new RequestError(refusalStatus[reservation], reservation);
  return reservation;
}

async function readBody<Body>(request: IncomingMessage, parse: (body: unknown) => Body): Promise<Body> {
  const chunks: Buffer[] = [];
  let size = 0;
  for await (const chunk of request as AsyncIterable<Buffer>) {
    size += chunk.length;
    if (size <= maxBodyBytes) chunks.push(chunk);
    else if (size > 2 * maxBodyBytes) break;
  }
  if (size > maxBodyBytes) throw new RequestError(413, "too_long");
  try {
    return parse(JSON.parse(Buffer.concat(chunks).toString("utf8")));
  } catch (error) {
    if (error instanceof RequestTooLong) throw new RequestError(413, "too_long");
    if (error instanceof InvalidRequest || error instanceof SyntaxError) throw new RequestError(400, "invalid_request");
    throw error;
  }
}

/**
 * Takes the rest of a request that is refused. An app that is still sending would otherwise find
 * the connection broken and never see why. What is far too large is cut off all the same.
 */
async function discardBody(request: IncomingMessage): Promise<void> {
  let size = 0;
  try {
    for await (const chunk of request as AsyncIterable<Buffer>) {
      size += chunk.length;
      if (size > 2 * maxBodyBytes) break;
    }
  } catch {
    // The app has left.
  }
}

function sendJSON(response: ServerResponse, status: number, body: unknown): void {
  response.writeHead(status, { "content-type": "application/json", "cache-control": "no-store" });
  response.end(JSON.stringify(body));
}

function sendEvent(response: ServerResponse, name: string, data: unknown): void {
  if (!response.destroyed) response.write(`event: ${name}\ndata: ${JSON.stringify(data)}\n\n`);
}

/** Names the failure without its message, which can quote the request. */
function describe(error: unknown): string {
  if (!(error instanceof Error)) return "unknown";
  const { status, type } = error as { status?: unknown; type?: unknown };
  return [error.constructor.name, status, type].filter(Boolean).join(" ");
}
