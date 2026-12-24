import type Anthropic from "@anthropic-ai/sdk";
import { InvalidRequest, jpeg, list, pageNumber, pagePicture, type PagePicture, record, RequestTooLong, text } from "./input.ts";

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
  notebook: {
    title: string;
    pageCount: number;
    /** What the pages are about, as far as they were read before. */
    summaries: { page: number; text: string }[];
  };
  /** The sandbox the model has calculated in, so that it finds its files again. */
  container: string | undefined;
  entries: Entry[];
}

const limits = { entries: 200, pictures: 40, title: 300, question: 8_000, result: 20_000, summaries: 1_000, summary: 600 };

export function parseConversation(body: unknown): Conversation {
  const { notebook, container, entries } = record(body);
  const { title, pageCount, summaries } = record(notebook);
  const parsed = list(entries).map(parseEntry);
  if (parsed[0]?.kind !== "passage" || parsed.at(-1)!.kind === "answer") throw new InvalidRequest();
  if (parsed.length > limits.entries || pictureCount(parsed) > limits.pictures) throw new RequestTooLong();
  if (container !== undefined && !(typeof container === "string" && /^[\w-]{1,100}$/.test(container))) throw new InvalidRequest();
  return {
    notebook: {
      title: text(title).slice(0, limits.title),
      pageCount: pageNumber(pageCount),
      summaries: list(summaries).slice(0, limits.summaries).map((value) => {
        const summary = record(value);
        return { page: pageNumber(summary.page), text: text(summary.text).slice(0, limits.summary) };
      }),
    },
    container,
    entries: parsed,
  };
}

function parseEntry(value: unknown): Entry {
  const entry = record(value);
  switch (entry.kind) {
    case "passage":
      return { kind: "passage", region: jpeg(entry.region), ...pagePicture(entry) };
    case "question": {
      const question = text(entry.text);
      if (!question.trim() || question.length > limits.question) throw new InvalidRequest();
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
      throw new InvalidRequest();
  }
}

const answerBlock = /^(text|thinking|redacted_thinking|tool_use|server_tool_use|\w*code_execution_tool_result)$/;

function answerContent(value: unknown): Anthropic.ContentBlockParam[] {
  let content: unknown;
  try {
    content = JSON.parse(text(value));
  } catch {
    throw new InvalidRequest();
  }
  const blocks = list(content);
  if (blocks.length === 0 || !blocks.every((block) => answerBlock.test(String(record(block).type)))) throw new InvalidRequest();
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
            ...overview(notebook),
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

function overview({ summaries }: Conversation["notebook"]): Anthropic.TextBlockParam[] {
  if (summaries.length === 0) return [];
  const lines = summaries.map(({ page, text }) => `Page ${page}: ${text.replaceAll(/\s+/g, " ")}`);
  return [{ type: "text", text: `Overview of the notebook, from summaries made earlier:\n${lines.join("\n")}` }];
}

/** More than a picture of a page takes. */
export const tokensPerPicture = 5_000;

/** More tokens than the conversation takes. */
export function highestTokenCount({ notebook, entries }: Conversation): number {
  const characters = entries.reduce((total, entry) => {
    switch (entry.kind) {
      case "passage": return total;
      case "question": return total + entry.text.length;
      case "answer": return total + JSON.stringify(entry.content).length;
      case "results": return total + entry.results.reduce((sum, result) => sum + result.text.length, 0);
    }
  }, notebook.summaries.reduce((sum, { text }) => sum + text.length + 20, 0));
  return characters + pictureCount(entries) * tokensPerPicture;
}

function pictureCount(entries: Entry[]): number {
  return entries.reduce((total, entry) => {
    if (entry.kind === "passage") return total + 2;
    return entry.kind === "results" ? total + entry.results.reduce((sum, result) => sum + result.pages.length, 0) : total;
  }, 0);
}

export function page({ page, picture }: PagePicture): [Anthropic.TextBlockParam, Anthropic.ImageBlockParam] {
  return [{ type: "text", text: `Page ${page}:` }, image(picture)];
}

function image(data: string): Anthropic.ImageBlockParam {
  return { type: "image", source: { type: "base64", media_type: "image/jpeg", data } };
}
