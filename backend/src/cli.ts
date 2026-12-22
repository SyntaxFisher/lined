import { parseArgs } from "node:util";
import { Accounts, microdollars } from "./accounts.ts";
import { readConfig } from "./config.ts";

const usage = `Manages who may use the backend.

Usage:
  account add <name> [--budget <dollars>]   Adds an account and prints its access link, once
  account budget <name> <dollars>           Changes what the account may spend per month
  account list                              Lists the accounts with what they spent this month
  account remove <name>                     Removes the account; its access link stops working

The budget is 5 dollars a month unless given.`;

const { values, positionals } = parseArgs({
  allowPositionals: true,
  options: { budget: { type: "string", default: "5" }, help: { type: "boolean", short: "h" } },
});
const [command, name, amount] = positionals;

function budgetFrom(text: string | undefined): number {
  const dollars = Number(text);
  if (!text || !Number.isFinite(dollars) || dollars < 0) fail(`"${text ?? ""}" is not an amount in dollars.`);
  return Math.round(dollars * microdollars);
}

function fail(message: string): never {
  console.error(message);
  process.exit(1);
}

if (values.help || !command) {
  console.log(usage);
  process.exit(values.help ? 0 : 2);
}

const config = readConfig();
const accounts = new Accounts(config.databasePath);
const dollars = (value: number) => `$${(value / microdollars).toFixed(2)}`;

switch (command) {
  case "list":
    for (const account of accounts.list()) {
      console.log(`${account.name}: ${dollars(account.spent)} of ${dollars(account.monthlyBudget)}, ${account.requests} requests`);
    }
    console.log(`All: ${dollars(accounts.totalSpent())} of ${dollars(config.monthlyBudget * microdollars)}`);
    break;
  case "add": {
    if (!name) fail("Give the account a name.");
    if (accounts.list().some((account) => account.name === name)) fail(`There is already an account named ${name}.`);
    // After the # the token stays out of the logs of any server, should the link be opened in a browser.
    console.log(`${config.publicURL}/#${accounts.add(name, budgetFrom(values.budget))}`);
    break;
  }
  case "budget":
    if (!name || !accounts.setBudget(name, budgetFrom(amount))) fail(`There is no account named ${name ?? ""}.`);
    break;
  case "remove":
    if (!name || !accounts.remove(name)) fail(`There is no account named ${name ?? ""}.`);
    break;
  default:
    fail(`Unknown command: ${command}\n\n${usage}`);
}
accounts.close();
