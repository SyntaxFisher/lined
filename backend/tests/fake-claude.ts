import { createServer, type Server } from "node:http";
import type { AddressInfo } from "node:net";

export interface Script {
  text: string[];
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
  close(): void;
}

/** Stands in for the Claude API: takes a request and streams what the script says, in the API's format. */
export async function startFakeClaude(script: Script, port = 0): Promise<FakeClaude> {
  const requests: any[] = [];
  const server: Server = createServer(async (request, response) => {
    const chunks: Buffer[] = [];
    for await (const chunk of request) chunks.push(chunk);
    const body = JSON.parse(Buffer.concat(chunks).toString());
    requests.push(body);
    if (script.status) {
      response.writeHead(script.status, { "content-type": "application/json", "x-should-retry": "false" });
      response.end(JSON.stringify({ type: "error", error: { type: "api_error", message: "secret detail" } }));
      return;
    }
    response.writeHead(200, { "content-type": "text/event-stream" });
    const send = (type: string, data: object) => response.write(`event: ${type}\ndata: ${JSON.stringify({ type, ...data })}\n\n`);
    const usage = { input_tokens: 3000, output_tokens: 1, cache_creation_input_tokens: 0, cache_read_input_tokens: 0 };
    send("message_start", {
      message: { id: "msg_1", type: "message", role: "assistant", model: body.model, content: [], stop_reason: null, stop_sequence: null, usage },
    });
    send("content_block_start", { index: 0, content_block: { type: "text", text: "" } });
    for (const text of script.text) {
      await new Promise((resolve) => setTimeout(resolve, script.pace ?? 0));
      send("content_block_delta", { index: 0, delta: { type: "text_delta", text } });
    }
    if (script.breaksOff) {
      setTimeout(() => response.destroy(), 20);
      return;
    }
    send("content_block_stop", { index: 0 });
    send("message_delta", { delta: { stop_reason: script.stopReason ?? "end_turn", stop_sequence: null }, usage: { output_tokens: 200 } });
    send("message_stop", {});
    response.end();
  });
  await new Promise<void>((resolve) => server.listen(port, "127.0.0.1", resolve));
  return {
    url: `http://127.0.0.1:${(server.address() as AddressInfo).port}`,
    requests,
    close: () => {
      server.closeAllConnections();
      server.close();
    },
  };
}

if (import.meta.main ?? process.argv[1] === import.meta.filename) {
  const words = "This is the **power rule**: the exponent moves in front and drops by one. So the derivative of x³ is 3x².\n\nIn your second line the 3 is missing in front. It should read *f′(x) = 3x²*, not x²."
    .split(/(?<= )/);
  const fake = await startFakeClaude({ text: words, pace: 60 }, Number(process.env.PORT ?? 8788));
  console.log(`Fake Claude at ${fake.url}`);
}
