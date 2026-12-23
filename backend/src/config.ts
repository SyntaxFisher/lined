import { readFileSync } from "node:fs";
import { join } from "node:path";
import { prices } from "./pricing.ts";

export interface Config {
  host: string;
  port: number;
  /** Where the accounts and their usage are kept. */
  databasePath: string;
  /** The address the app reaches this server at, which goes into access links. */
  publicURL: string;
  model: string;
  /** What all accounts together may spend in a month, in dollars. */
  monthlyBudget: number;
}

type Environment = Record<string, string | undefined>;

export function readConfig(environment: Environment = process.env): Config {
  const port = numberFrom(environment, "LINED_PORT", 8787);
  const model = environment.LINED_MODEL ?? "claude-haiku-5-5";
  if (!prices.has(model)) {
    throw new Error(`LINED_MODEL is ${model}, whose price is not listed in src/pricing.ts.`);
  }
  return {
    host: environment.LINED_HOST ?? "127.0.0.1",
    port,
    databasePath: join(environment.STATE_DIRECTORY ?? "state", "lined.sqlite"),
    publicURL: (environment.LINED_PUBLIC_URL ?? `http://127.0.0.1:${port}`).replace(/\/+$/, ""),
    model,
    monthlyBudget: numberFrom(environment, "LINED_MONTHLY_BUDGET", 20),
  };
}

/** The key as a systemd credential, which only this service can read, or else from the environment. */
export function readAPIKey(environment: Environment = process.env): string {
  const directory = environment.CREDENTIALS_DIRECTORY;
  const key = directory ? readFileSync(join(directory, "anthropic-api-key"), "utf8") : environment.ANTHROPIC_API_KEY;
  if (!key?.trim()) throw new Error("There is no API key. Set ANTHROPIC_API_KEY.");
  return key.trim();
}

function numberFrom(environment: Environment, name: string, fallback: number): number {
  const value = Number(environment[name] ?? fallback);
  if (!Number.isFinite(value) || value < 0) throw new Error(`${name} is not a number.`);
  return value;
}
