import { createServer, type Server } from "node:http";
import type { AddressInfo } from "node:net";

/** What the model says to one request. */
export interface Reply {
  text?: string[];
  /** Calls of the app's tools, after the text. */
  calls?: { name: string; input: object }[];
  /** The summaries it writes, or else one for each page it is sent. */
  summaries?: { page: number; text: string }[];
  /** Runs code before the text, which creates this file. */
  draws?: { type: string; data: Buffer };
  stopReason?: string;
  /** Milliseconds between two pieces of text. */
  pace?: number;
  /** Answers with this HTTP status instead. */
  status?: number;
  /** Breaks the connection after the text. */
  breaksOff?: boolean;
}

export interface FakeClaude {
  url: string;
  /** The bodies of the requests that arrived. */
  requests: any[];
  /** The files the model has made and nobody has deleted. */
  files: Map<string, { type: string; data: Buffer }>;
  close(): void;
}

/**
 * Stands in for the Claude API: takes requests and streams the replies in the API's format, one per
 * request and the last one for all that follow.
 */
export async function startFakeClaude(replies: Reply[], port = 0): Promise<FakeClaude> {
  const requests: any[] = [];
  const files: FakeClaude["files"] = new Map();
  let count = 0;
  const server: Server = createServer(async (request, response) => {
    const chunks: Buffer[] = [];
    for await (const chunk of request) chunks.push(chunk);

    const [, id, part] = /^\/v1\/files\/([^/?]+)(\/content)?/.exec(request.url ?? "") ?? [];
    if (id) {
      const file = files.get(id);
      if (part) return void response.writeHead(200, { "content-type": file!.type }).end(file!.data);
      if (request.method === "DELETE") files.delete(id);
      response.writeHead(200, { "content-type": "application/json" });
      response.end(JSON.stringify({ id, type: "file", filename: "plot", mime_type: file?.type, size_bytes: file?.data.length }));
      return;
    }

    const body = JSON.parse(Buffer.concat(chunks).toString());
    const reply = replies[Math.min(requests.length, replies.length - 1)]!;
    requests.push(body);
    if (reply.status) {
      response.writeHead(reply.status, { "content-type": "application/json", "x-should-retry": "false" });
      response.end(JSON.stringify({ type: "error", error: { type: "api_error", message: "secret detail" } }));
      return;
    }
    if (!body.stream) {
      await new Promise((resolve) => setTimeout(resolve, reply.pace ?? 0));
      response.writeHead(200, { "content-type": "application/json" });
      response.end(JSON.stringify({
        id: "msg_1", type: "message", role: "assistant", model: body.model, stop_sequence: null, stop_reason: reply.stopReason ?? "end_turn",
        content: [{ type: "text", text: JSON.stringify({ summaries: reply.summaries ?? summariesFor(body) }) }],
        usage: { input_tokens: 3000, output_tokens: 200, cache_creation_input_tokens: 0, cache_read_input_tokens: 0 },
      }));
      return;
    }
    response.writeHead(200, { "content-type": "text/event-stream" });
    const send = (type: string, data: object) => response.write(`event: ${type}\ndata: ${JSON.stringify({ type, ...data })}\n\n`);
    let index = 0;
    const block = async (content_block: object, deltas: object[] = [], pace = 0) => {
      send("content_block_start", { index, content_block });
      for (const delta of deltas) {
        await new Promise((resolve) => setTimeout(resolve, pace));
        send("content_block_delta", { index, delta });
      }
      send("content_block_stop", { index: index++ });
    };

    const usage = { input_tokens: 3000, output_tokens: 1, cache_creation_input_tokens: 0, cache_read_input_tokens: 0 };
    send("message_start", {
      message: { id: "msg_1", type: "message", role: "assistant", model: body.model, content: [], stop_reason: null, stop_sequence: null, usage },
    });
    if (reply.draws) {
      const file = `file_${++count}`;
      files.set(file, reply.draws);
      const call = `srvtoolu_${count}`;
      await block({ type: "server_tool_use", id: call, name: "bash_code_execution", input: {} }, [{ type: "input_json_delta", partial_json: "{}" }], reply.pace);
      await new Promise((resolve) => setTimeout(resolve, 20 * (reply.pace ?? 0)));
      const content = [{ type: "bash_code_execution_output", file_id: file }];
      await block({
        type: "bash_code_execution_tool_result", tool_use_id: call,
        content: { type: "bash_code_execution_result", stdout: "", stderr: "", return_code: 0, content },
      });
    }
    if (reply.text?.length) {
      const deltas = reply.text.map((text) => ({ type: "text_delta", text }));
      if (reply.breaksOff) {
        send("content_block_start", { index, content_block: { type: "text", text: "" } });
        for (const delta of deltas) send("content_block_delta", { index, delta });
        setTimeout(() => response.destroy(), 20);
        return;
      }
      await block({ type: "text", text: "" }, deltas, reply.pace);
    }
    for (const { name, input } of reply.calls ?? []) {
      await block({ type: "tool_use", id: `toolu_${++count}`, name, input: {} }, [{ type: "input_json_delta", partial_json: JSON.stringify(input) }]);
    }
    const container = reply.draws ? { container: { id: "container_1", expires_at: "2027-01-01T00:00:00Z" } } : {};
    const stop_reason = reply.stopReason ?? (reply.calls ? "tool_use" : "end_turn");
    send("message_delta", { delta: { stop_reason, stop_sequence: null, ...container }, usage: { output_tokens: 200 } });
    send("message_stop", {});
    response.end();
  });
  await new Promise<void>((resolve) => server.listen(port, "127.0.0.1", resolve));
  return {
    url: `http://127.0.0.1:${(server.address() as AddressInfo).port}`,
    requests,
    files,
    close: () => {
      server.closeAllConnections();
      server.close();
    },
  };
}

function summariesFor(body: any): { page: number; text: string }[] {
  const labels = body.messages[0].content.map((block: any) => /^Page (\d+):$/.exec(block.text ?? "")?.[1]).filter(Boolean);
  return labels.map((page: string) => ({ page: Number(page), text: `What page ${page} is about` }));
}

if (import.meta.main ?? process.argv[1] === import.meta.filename) {
  const words = (text: string) => text.split(/(?<= )/);
  const pixel = Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==", "base64");
  const fake = await startFakeClaude(
    [
      { calls: [{ name: "view_pages", input: { pages: [1] } }, { name: "search_notebook", input: { query: "power rule" } }] },
      {
        text: words("This is the **power rule** from page 1: the exponent moves in front and drops by one. So the derivative of x³ is 3x².\n\nIn your second line the 3 is missing in front. It should read *f′(x) = 3x²*, not x²."),
        pace: 60,
      },
      { draws: { type: "image/png", data: pixel }, text: words("The slope is zero at x = 0 and grows on both sides."), pace: 60 },
    ],
    Number(process.env.PORT ?? 8788),
  );
  console.log(`Fake Claude at ${fake.url}`);
}
