/** Dollars per million tokens. */
interface Price {
  input: number;
  output: number;
}

export const prices = new Map<string, Price>([
  ["claude-opus-5-6", { input: 4, output: 20 }],
  ["claude-opus-5-5", { input: 4, output: 20 }],
  ["claude-sonnet-5-6", { input: 2, output: 10 }],
  ["claude-haiku-5-5", { input: 0.1, output: 0.5 }],
  // Not chosen here, but the API may answer with it when the chosen model declines.
  ["claude-opus-4-8", { input: 5, output: 25 }],
]);

/** What a model without a listed price is charged at, so that nothing is ever counted too low. */
const highestPrice: Price = {
  input: Math.max(...[...prices.values()].map((price) => price.input)),
  output: Math.max(...[...prices.values()].map((price) => price.output)),
};

/** The cost in millionths of a dollar. */
export function cost(model: string | null, inputTokens: number, outputTokens: number): number {
  const price = prices.get(model ?? "") ?? highestPrice;
  return Math.ceil(inputTokens * price.input + outputTokens * price.output);
}
