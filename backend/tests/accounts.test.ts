import assert from "node:assert/strict";
import { test } from "node:test";
import { Accounts } from "../src/accounts.ts";

test("a budget starts anew with the month", () => {
  let now = new Date("2026-12-31T23:59:00Z");
  const accounts = new Accounts(":memory:", () => now);
  const account = accounts.find(accounts.add("reader", 1000))!;
  accounts.record(account, 400);
  assert.deepEqual(accounts.quota(account), { remaining: 0.6, resetsAt: "2027-01-01T00:00:00Z" });
  now = new Date("2027-01-01T00:00:00Z");
  assert.deepEqual(accounts.quota(account), { remaining: 1, resetsAt: "2027-02-01T00:00:00Z" });
  assert.equal(accounts.totalSpent(), 0);
});

test("a removed account loses access, and what it spent still counts for the server", () => {
  const accounts = new Accounts(":memory:");
  const token = accounts.add("reader", 1000);
  const account = accounts.find(token)!;
  accounts.record(account, 400);
  assert.equal(accounts.remove("reader"), true);
  assert.equal(accounts.find(token), undefined);
  accounts.record(account, 100);
  assert.equal(accounts.totalSpent(), 500);
  assert.deepEqual(accounts.list(), []);
});

test("a changed budget applies at once", () => {
  const accounts = new Accounts(":memory:");
  const token = accounts.add("reader", 1000);
  accounts.record(accounts.find(token)!, 900);
  accounts.setBudget("reader", 9000);
  assert.equal(accounts.quota(accounts.find(token)!).remaining, 0.9);
  assert.equal(accounts.setBudget("nobody", 1), false);
});
