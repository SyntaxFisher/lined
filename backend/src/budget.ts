import type { Account, Accounts } from "./accounts.ts";

export type Refusal = "busy" | "quota_exceeded" | "server_budget_exceeded";

export interface Reservation {
  /** Books what the request really cost and frees what was set aside for it. */
  settle(cost: number): void;
}

/** What a request is for: an answer somebody waits for, or work the app does by itself. */
export type Purpose = "answer" | "background";

const requestsAtOnce: Record<Purpose, number> = { answer: 2, background: 1 };
/** The share of an account's month that work in the background leaves for answers. */
const shareForAnswers = 0.25;

/**
 * Lets a request through only if its account and the server can pay for it at its most expensive.
 *
 * That amount is set aside while the request runs, so requests at the same time cannot spend the
 * same money. It is held in memory: this is one process, and a restart ends its requests anyway.
 *
 * Work in the background never keeps an answer waiting: it is counted apart and stops early enough to
 * leave part of the month for answers.
 */
export class Budget {
  readonly #accounts: Accounts;
  readonly #monthlyTotal: number;
  readonly #running = new Map<number, { purpose: Purpose; cost: number }[]>();

  constructor(accounts: Accounts, monthlyTotal: number) {
    this.#accounts = accounts;
    this.#monthlyTotal = monthlyTotal;
  }

  reserve(account: Account, highestCost: number, purpose: Purpose): Reservation | Refusal {
    const own = this.#running.get(account.id) ?? [];
    if (own.filter((request) => request.purpose === purpose).length >= requestsAtOnce[purpose]) return "busy";
    const budget = account.monthlyBudget * (purpose === "background" ? 1 - shareForAnswers : 1);
    if (this.#accounts.spent(account) + sum(own) + highestCost > budget) return "quota_exceeded";
    const all = [...this.#running.values()].flat();
    if (this.#accounts.totalSpent() + sum(all) + highestCost > this.#monthlyTotal) return "server_budget_exceeded";

    const request = { purpose, cost: highestCost };
    this.#running.set(account.id, [...own, request]);
    return {
      settle: (cost) => {
        const running = (this.#running.get(account.id) ?? []).filter((other) => other !== request);
        if (running.length === 0) this.#running.delete(account.id);
        else this.#running.set(account.id, running);
        if (cost > 0) this.#accounts.record(account, cost);
      },
    };
  }
}

function sum(requests: { cost: number }[]): number {
  return requests.reduce((total, { cost }) => total + cost, 0);
}
