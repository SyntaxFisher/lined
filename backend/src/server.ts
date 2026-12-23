import Anthropic from "@anthropic-ai/sdk";
import { Accounts, microdollars } from "./accounts.ts";
import { createApp } from "./app.ts";
import { ClaudeAssistant } from "./assistant.ts";
import { Budget } from "./budget.ts";
import { readAPIKey, readConfig } from "./config.ts";

const config = readConfig();
const accounts = new Accounts(config.databasePath);
const log = (entry: Record<string, unknown>) => console.log(JSON.stringify(entry));
const server = createApp({
  accounts,
  budget: new Budget(accounts, config.monthlyBudget * microdollars),
  assistant: new ClaudeAssistant(new Anthropic({ apiKey: readAPIKey(), timeout: 300_000 }), config.model),
  log,
});

server.listen(config.port, config.host, () => {
  log({ event: "listening", host: config.host, port: config.port, model: config.model });
});

for (const signal of ["SIGINT", "SIGTERM"]) {
  // Answers that are being written are finished first.
  process.once(signal, () => {
    server.close(() => accounts.close());
    server.closeIdleConnections();
  });
}
