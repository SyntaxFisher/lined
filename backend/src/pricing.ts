import type Anthropic from "@anthropic-ai/sdk";

/** Dollars per million tokens. */
interface Rates {
  input: number;
  cacheRead: number;
  output: number;
}

interface Price extends Rates {
  /** The rates of a request with more input than `longPrompt`, where they differ. */
  long?: Rates;
}

export const prices = new Map<string, Price>([
  ["claude-opus-5-6", { input: 4, cacheRead: 0.2, output: 20 }],
  ["claude-opus-5-5", { input: 4, cacheRead: 0.2, output: 20 }],
  ["claude-sonnet-5-6", { input: 2, cacheRead: 0.1, output: 10 }],
  ["claude-haiku-5-5", { input: 0.1, cacheRead: 0.01, output: 0.5, long: { input: 0.5, cacheRead: 0.05, output: 2.5 } }],
]);

const longPrompt = 100_000;
/** Writing input to the cache for five minutes costs this much more than input alone. */
const cacheWriteFactor = 1.25;

/** What a model without a listed price is charged at, so that nothing is ever counted too low. */
const highestPrice: Price = {
  input: Math.max(...[...prices.values()].map((price) => price.input)),
  cacheRead: Math.max(...[...prices.values()].map((price) => price.cacheRead)),
  output: Math.max(...[...prices.values()].map((price) => price.output)),
};

/** The cost in millionths of a dollar. All input that is not read from the cache counts as written to it. */
export function cost(model: string | null, tokens: { input: number; cacheRead?: number; output: number }): number {
  const { input, cacheRead = 0, output } = tokens;
  const price = prices.get(model ?? "") ?? highestPrice;
  const rates = input + cacheRead > longPrompt ? (price.long ?? price) : price;
  return Math.ceil(input * rates.input * cacheWriteFactor + cacheRead * rates.cacheRead + output * rates.output);
}

export function costOf({ model, usage }: Anthropic.Message): number {
  return cost(model, {
    input: usage.input_tokens + (usage.cache_creation_input_tokens ?? 0),
    cacheRead: usage.cache_read_input_tokens ?? 0,
    output: usage.output_tokens,
  });
}
