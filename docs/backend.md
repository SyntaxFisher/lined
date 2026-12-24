# Backend

The app never talks to an AI provider itself. It asks the server in `backend/`, which holds the API
key, decides what is asked and limits what each account may spend. The server is a small Node
program that runs its TypeScript directly, without a build. Its only dependency is the Claude SDK.

## Interface

| Request | Answer |
| --- | --- |
| `GET /healthz` | Whether the server runs |
| `GET /v1/account` | The quota of the account: the share of the month's budget that is left and when it starts anew |
| `POST /v1/answers` | Takes a conversation and streams what the AI says next as server-sent events: `text` with the next piece, `calculating` when it begins to run code, `picture` with a diagram, then `done`, or `error` |
| `POST /v1/summaries` | Takes up to eight pages of a notebook as pictures and returns what each is about, for the app's work in the background |

A conversation is the title and page count of the notebook, the summaries of its pages as far as there are any, and a list of entries: the `passage` that
was circled, each `answer` as it was handed out, the `results` of its calls, and each `question`.
The server remembers nothing between requests. `done` holds the quota, the answer in the model's own
form for sending it back, the sandbox it calculated in, and its calls: `view_pages` and
`search_notebook`, which only the app can answer. The types are in `src/conversation.ts`.

Requests carry the token of an account as `Authorization: Bearer`. An error has a code that the app
turns into a sentence: `unauthorized`, `quota_exceeded`, `busy`, `declined`, `server_budget_exceeded`,
`model_unavailable`, `too_long`.

The instructions and tools of the model live on the server. A token is therefore good for the features
of Lined and not for free use of the API key.

## Accounts and budgets

An account is a name, a monthly budget in dollars and the hash of its token. The app gets both the
address and the token as one access link, `https://<server>/#<token>`, which is printed once when
the account is added, and keeps it in the keychain.

A request is let through only if the account and the whole server can still pay for it at its most
expensive. That amount is set aside until the real cost is known, so requests at the same time
cannot overspend. A model that calculates for long can cost a little more than was set aside. Costs come from the token counts of the API and the prices in
`src/pricing.ts`, which have to be kept up to date by hand. An answer the app no longer waits for is
read to its end, because only then is its cost known.

Summaries give way to answers: they run one request at a time, beside those for answers, and stop once
three quarters of the account's month are spent. Budgets start anew with each calendar month in UTC.

As a second limit, set a spend limit on the API key's workspace at the provider.

## Privacy

Conversations and pages pass through memory and are neither stored nor logged. The database holds
sums per account and month. The log has a line per request with the account's number, the cost and
the duration. Diagrams are deleted at the provider as soon as they are fetched. The provider keeps requests under its own terms, normally for up to 30 days, and the files of the sandbox as well.

## Development

```sh
cd backend
npm ci
npm test
npm run check                                  # types
node tests/fake-claude.ts                      # stands in for the Claude API, at port 8788
ANTHROPIC_API_KEY=test ANTHROPIC_BASE_URL=http://127.0.0.1:8788 npm start
npm run account -- add simulator               # prints the access link for the simulator
```

With a real key, leave out `ANTHROPIC_BASE_URL`. The app accepts unencrypted access links only for
the machine it runs on, which is enough for the simulator.

| Setting | Default | Meaning |
| --- | --- | --- |
| `LINED_HOST`, `LINED_PORT` | `127.0.0.1`, `8787` | Where the server listens |
| `LINED_PUBLIC_URL` | the local address | The address in access links |
| `LINED_MODEL` | `claude-haiku-5-5` | The model that answers; its price has to be listed |
| `LINED_BACKGROUND_MODEL` | `claude-haiku-5-5` | The model that summarizes pages, which should be a cheap one; its price has to be listed |
| `LINED_MONTHLY_BUDGET` | `20` | What all accounts together may spend per month, in dollars |
| `STATE_DIRECTORY` | `state` | The folder of the database |

## Deployment

The server needs Linux with systemd and Node 22.18 or later, and something in front of it that ends
TLS, such as a reverse proxy or a tunnel, because it only listens locally.

```sh
scripts/deploy-backend.sh <ssh destination>
```

This tests the committed backend, installs it under `/opt/lined-backend` and restarts the service
`lined-backend`. The first time it creates a system user and `/etc/lined-backend/backend.env` with
the settings above, and leaves the service off until the key is there. Put the key in from a file or
another command, so that it stays out of the shell's history, and deploy again:

```sh
… | ssh <ssh destination> "sudo install -m 600 /dev/stdin /etc/lined-backend/anthropic-api-key"
```

On the server, `lined-account` adds, lists and removes accounts and changes their budgets. The
release before the current one stays in `/opt/lined-backend/releases`; to go back, point
`/opt/lined-backend/current` to it and restart the service.
