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
  /** The model that answers. */
  model: string;
  /** The model for work in the background, which should be a cheap one. */
  backgroundModel: string;
  /** What all accounts together may spend in a month, in dollars. */
  monthlyBudget: number;
}

type Environment = Record<string, string | undefined>;

export function readConfig(environment: Environment = process.env): Config {
  const port = numberFrom(environment, "LINED_PORT", 8787);
  return {
    host: environment.LINED_HOST ?? "127.0.0.1",
    port,
    databasePath: join(environment.STATE_DIRECTORY ?? "state", "lined.sqlite"),
    publicURL: (environment.LINED_PUBLIC_URL ?? `http://127.0.0.1:${port}`).replace(/\/+$/, ""),
    model: modelFrom(environment, "LINED_MODEL"),
    backgroundModel: modelFrom(environment, "LINED_BACKGROUND_MODEL"),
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

function modelFrom(environment: Environment, name: string): string {
  const model = environment[name] ?? "claude-haiku-5-5";
  if (!prices.has(model)) throw new Error(`${name} is ${model}, whose price is not listed in src/pricing.ts.`);
  return model;
}

function numberFrom(environment: Environment, name: string, fallback: number): number {
  const value = Number(environment[name] ?? fallback);
  if (!Number.isFinite(value) || value < 0) throw new Error(`${name} is not a number.`);
  return value;
}
