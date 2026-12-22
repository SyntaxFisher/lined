import type { Account, Accounts } from "./accounts.ts";

export type Refusal = "busy" | "quota_exceeded" | "server_budget_exceeded";

export interface Reservation {
  /** Books what the request really cost and frees what was set aside for it. */
  settle(cost: number): void;
}

const requestsAtOnce = 2;

/**
 * Lets a request through only if its account and the server can pay for it at its most expensive.
 *
 * That amount is set aside while the request runs, so requests at the same time cannot spend the
 * same money. It is held in memory: this is one process, and a restart ends its requests anyway.
 */
export class Budget {
  readonly #accounts: Accounts;
  readonly #monthlyTotal: number;
  readonly #running = new Map<number, number[]>();

  constructor(accounts: Accounts, monthlyTotal: number) {
    this.#accounts = accounts;
    this.#monthlyTotal = monthlyTotal;
  }

  reserve(account: Account, highestCost: number): Reservation | Refusal {
    const own = this.#running.get(account.id) ?? [];
    if (own.length >= requestsAtOnce) return "busy";
    if (this.#accounts.spent(account) + sum(own) + highestCost > account.monthlyBudget) return "quota_exceeded";
    const all = [...this.#running.values()].flat();
    if (this.#accounts.totalSpent() + sum(all) + highestCost > this.#monthlyTotal) return "server_budget_exceeded";

    this.#running.set(account.id, [...own, highestCost]);
    return {
      settle: (cost) => {
        const running = this.#running.get(account.id) ?? [];
        running.splice(running.indexOf(highestCost), 1);
        if (running.length === 0) this.#running.delete(account.id);
        if (cost > 0) this.#accounts.record(account, cost);
      },
    };
  }
}

function sum(values: number[]): number {
  return values.reduce((total, value) => total + value, 0);
}
