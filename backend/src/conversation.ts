import type Anthropic from "@anthropic-ai/sdk";

/** A page of the notebook as the app draws it, as a JPEG in base64. Pages count from 1. */
export interface PagePicture {
  page: number;
  picture: string;
}

export type Entry =
  /** What the reader circled, large, and the page it is on. */
  | ({ kind: "passage"; region: string } & PagePicture)
  | { kind: "question"; text: string }
  /** An answer of the model, exactly as it was handed out. */
  | { kind: "answer"; content: Anthropic.ContentBlockParam[] }
  /** What the app found for the calls of the answer before. */
  | { kind: "results"; results: { call: string; text: string; pages: PagePicture[] }[] };

/** Everything said so far. The app keeps it and sends it along each time; the server remembers nothing. */
export interface Conversation {
  notebook: { title: string; pageCount: number };
  /** The sandbox the model has calculated in, so that it finds its files again. */
  container: string | undefined;
  entries: Entry[];
}

const limits = { entries: 200, pictures: 40, title: 300, question: 8_000, result: 20_000 };

/** What the app sent is no conversation. */
export class InvalidConversation extends Error {}
/** The conversation has grown beyond what is worth sending. */
export class ConversationTooLong extends Error {}

export function parseConversation(body: unknown): Conversation {
  const { notebook, container, entries } = record(body);
  const { title, pageCount } = record(notebook);
  const parsed = list(entries).map(parseEntry);
  if (parsed[0]?.kind !== "passage" || parsed.at(-1)!.kind === "answer") throw new InvalidConversation();
  if (parsed.length > limits.entries || pictureCount(parsed) > limits.pictures) throw new ConversationTooLong();
  if (container !== undefined && !(typeof container === "string" && /^[\w-]{1,100}$/.test(container))) throw new InvalidConversation();
  return { notebook: { title: text(title).slice(0, limits.title), pageCount: pageNumber(pageCount) }, container, entries: parsed };
}

function parseEntry(value: unknown): Entry {
  const entry = record(value);
  switch (entry.kind) {
    case "passage":
      return { kind: "passage", region: jpeg(entry.region), ...pagePicture(entry) };
    case "question": {
      const question = text(entry.text);
      if (!question.trim() || question.length > limits.question) throw new InvalidConversation();
      return { kind: "question", text: question };
    }
    case "answer":
      return { kind: "answer", content: answerContent(entry.content) };
    case "results":
      return {
        kind: "results",
        results: list(entry.results).map((value) => {
          const result = record(value);
          return { call: text(result.call), text: text(result.text).slice(0, limits.result), pages: list(result.pages).map(pagePicture) };
        }),
      };
    default:
      throw new InvalidConversation();
  }
}

const answerBlock = /^(text|thinking|redacted_thinking|tool_use|server_tool_use|\w*code_execution_tool_result)$/;

function answerContent(value: unknown): Anthropic.ContentBlockParam[] {
  let content: unknown;
  try {
    content = JSON.parse(text(value));
  } catch {
    throw new InvalidConversation();
  }
  const blocks = list(content);
  if (blocks.length === 0 || !blocks.every((block) => answerBlock.test(String(record(block).type)))) throw new InvalidConversation();
  return blocks as Anthropic.ContentBlockParam[];
}

/** The conversation as the model reads it. Everything already said stays as it was, so it is cached. */
export function messages({ notebook, entries }: Conversation): Anthropic.MessageParam[] {
  return entries.map((entry): Anthropic.MessageParam => {
    switch (entry.kind) {
      case "passage":
        return {
          role: "user",
          content: [
            {
              type: "text",
              text: `Notebook: ${JSON.stringify(notebook.title)}, ${notebook.pageCount} pages. The student is on page ${entry.page}. What they circled:`,
            },
            image(entry.region),
            ...page(entry),
            { type: "text", text: "Explain what I circled." },
          ],
        };
      case "question":
        return { role: "user", content: entry.text };
      case "answer":
        return { role: "assistant", content: entry.content };
      case "results":
        return {
          role: "user",
          content: entry.results.map((result) => ({
            type: "tool_result",
            tool_use_id: result.call,
            content: [...(result.text ? [{ type: "text" as const, text: result.text }] : []), ...result.pages.flatMap(page)],
          })),
        };
    }
  });
}

/** More tokens than the conversation takes. */
export function highestTokenCount({ entries }: Conversation): number {
  const characters = entries.reduce((total, entry) => {
    switch (entry.kind) {
      case "passage": return total;
      case "question": return total + entry.text.length;
      case "answer": return total + JSON.stringify(entry.content).length;
      case "results": return total + entry.results.reduce((sum, result) => sum + result.text.length, 0);
    }
  }, 0);
  return characters + pictureCount(entries) * 5_000;
}

function pictureCount(entries: Entry[]): number {
  return entries.reduce((total, entry) => {
    if (entry.kind === "passage") return total + 2;
    return entry.kind === "results" ? total + entry.results.reduce((sum, result) => sum + result.pages.length, 0) : total;
  }, 0);
}

function page({ page, picture }: PagePicture): [Anthropic.TextBlockParam, Anthropic.ImageBlockParam] {
  return [{ type: "text", text: `Page ${page}:` }, image(picture)];
}

function image(data: string): Anthropic.ImageBlockParam {
  return { type: "image", source: { type: "base64", media_type: "image/jpeg", data } };
}

function pagePicture(value: unknown): PagePicture {
  const { page, picture } = record(value);
  return { page: pageNumber(page), picture: jpeg(picture) };
}

function record(value: unknown): Record<string, unknown> {
  if (typeof value !== "object" || value === null || Array.isArray(value)) throw new InvalidConversation();
  return value as Record<string, unknown>;
}

function list(value: unknown): unknown[] {
  if (!Array.isArray(value)) throw new InvalidConversation();
  return value;
}

function text(value: unknown): string {
  if (typeof value !== "string") throw new InvalidConversation();
  return value;
}

function pageNumber(value: unknown): number {
  if (!Number.isInteger(value) || (value as number) < 1) throw new InvalidConversation();
  return value as number;
}

function jpeg(value: unknown): string {
  if (typeof value !== "string" || !value.startsWith("/9j/") || !/^[A-Za-z0-9+/]+={0,2}$/.test(value)) throw new InvalidConversation();
  return value;
}
