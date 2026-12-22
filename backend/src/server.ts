import Anthropic from "@anthropic-ai/sdk";
import { Accounts, microdollars } from "./accounts.ts";
import { createApp } from "./app.ts";
import { Budget } from "./budget.ts";
import { readAPIKey, readConfig } from "./config.ts";
import { ClaudeExplainer } from "./explanation.ts";

const config = readConfig();
const accounts = new Accounts(config.databasePath);
const log = (entry: Record<string, unknown>) => console.log(JSON.stringify(entry));
const server = createApp({
  accounts,
  budget: new Budget(accounts, config.monthlyBudget * microdollars),
  explainer: new ClaudeExplainer(new Anthropic({ apiKey: readAPIKey(), timeout: 120_000 }), config.model),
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
