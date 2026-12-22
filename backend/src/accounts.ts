import { createHash, randomBytes } from "node:crypto";
import { mkdirSync } from "node:fs";
import { dirname } from "node:path";
import { DatabaseSync } from "node:sqlite";

export interface Account {
  id: number;
  name: string;
  /** Millionths of a dollar per calendar month. */
  monthlyBudget: number;
}

export interface AccountUsage extends Account {
  spent: number;
  requests: number;
}

/** What is left of an account's month, as the app shows it. */
export interface Quota {
  /** From 0 to 1. */
  remaining: number;
  /** When the next month begins, as an ISO 8601 date. */
  resetsAt: string;
}

export const microdollars = 1_000_000;

/**
 * Who may use the server and how much each account has spent per month.
 *
 * An account is a name, a budget and the hash of its token. Usage is a sum per month: nothing here
 * says when or what somebody asked.
 */
export class Accounts {
  readonly #database: DatabaseSync;
  readonly #now: () => Date;

  constructor(path: string, now: () => Date = () => new Date()) {
    if (path !== ":memory:") mkdirSync(dirname(path), { recursive: true });
    this.#now = now;
    this.#database = new DatabaseSync(path);
    this.#database.exec(`
      PRAGMA busy_timeout = 5000;
      PRAGMA foreign_keys = ON;
      CREATE TABLE IF NOT EXISTS accounts (
        id INTEGER PRIMARY KEY,
        name TEXT NOT NULL UNIQUE,
        token_hash TEXT NOT NULL UNIQUE,
        monthly_budget INTEGER NOT NULL
      ) STRICT;
      CREATE TABLE IF NOT EXISTS usage (
        account_id INTEGER NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
        month TEXT NOT NULL,
        spent INTEGER NOT NULL,
        requests INTEGER NOT NULL,
        PRIMARY KEY (account_id, month)
      ) STRICT;
      CREATE TABLE IF NOT EXISTS total_usage (
        month TEXT PRIMARY KEY,
        spent INTEGER NOT NULL
      ) STRICT;
    `);
  }

  close(): void {
    this.#database.close();
  }

  /** Adds an account and returns its token, which is not stored and cannot be shown again. */
  add(name: string, monthlyBudget: number): string {
    const token = randomBytes(32).toString("base64url");
    this.#database
      .prepare("INSERT INTO accounts (name, token_hash, monthly_budget) VALUES (?, ?, ?)")
      .run(name, hash(token), monthlyBudget);
    return token;
  }

  setBudget(name: string, monthlyBudget: number): boolean {
    return this.#database.prepare("UPDATE accounts SET monthly_budget = ? WHERE name = ?").run(monthlyBudget, name).changes > 0;
  }

  remove(name: string): boolean {
    return this.#database.prepare("DELETE FROM accounts WHERE name = ?").run(name).changes > 0;
  }

  find(token: string): Account | undefined {
    const row = this.#database
      .prepare("SELECT id, name, monthly_budget AS monthlyBudget FROM accounts WHERE token_hash = ?")
      .get(hash(token));
    return row as Account | undefined;
  }

  list(): AccountUsage[] {
    return this.#database
      .prepare(
        `SELECT id, name, monthly_budget AS monthlyBudget, coalesce(spent, 0) AS spent, coalesce(requests, 0) AS requests
         FROM accounts LEFT JOIN usage ON account_id = id AND month = ? ORDER BY name`,
      )
      .all(this.#month()) as unknown as AccountUsage[];
  }

  spent(account: Account): number {
    const row = this.#database.prepare("SELECT spent FROM usage WHERE account_id = ? AND month = ?").get(account.id, this.#month());
    return Number(row?.spent ?? 0);
  }

  /** What all accounts spent this month, including accounts that have been removed since. */
  totalSpent(): number {
    const row = this.#database.prepare("SELECT spent FROM total_usage WHERE month = ?").get(this.#month());
    return Number(row?.spent ?? 0);
  }

  record(account: Account, cost: number): void {
    const month = this.#month();
    this.#database
      .prepare("INSERT INTO total_usage VALUES (?, ?) ON CONFLICT DO UPDATE SET spent = spent + excluded.spent")
      .run(month, cost);
    // The account may have been removed while its request ran.
    this.#database
      .prepare(
        `INSERT INTO usage SELECT id, ?, ?, 1 FROM accounts WHERE id = ?
         ON CONFLICT DO UPDATE SET spent = spent + excluded.spent, requests = requests + 1`,
      )
      .run(month, cost, account.id);
  }

  quota(account: Account): Quota {
    const now = this.#now();
    const left = account.monthlyBudget > 0 ? 1 - this.spent(account) / account.monthlyBudget : 0;
    return {
      remaining: Math.min(Math.max(left, 0), 1),
      resetsAt: new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth() + 1, 1)).toISOString().replace(".000", ""),
    };
  }

  #month(): string {
    return this.#now().toISOString().slice(0, 7);
  }
}

/** Tokens are long and random, so a plain hash is enough to keep them out of the database. */
function hash(token: string): string {
  return createHash("sha256").update(token).digest("hex");
}
