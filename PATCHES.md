# Patches in this fork

`main` is upstream's newest nightly. `t4` is `main` plus the commits below, in this order. Each entry
says why we carry the patch and what lets us drop it. States of upstream issues and pull requests are
from **2026-12-30**, on nightly `v0.1.19-nightly.20261230.7032`.

## When you sync

1. Run `scripts/t4.sh sync`, or `scripts/t4.sh update <host|local>…`, which also builds and deploys.
2. For each entry, open its links and check **Drop when**.
3. If a pull request merged, prove it: run **the drop test** below.
4. If upstream does the same thing now, drop the commit (`git rebase -i main`, `drop`) and delete its entry
   here, in the `fork-tooling` commit.
5. If upstream does only a part, reduce the patch to the rest and change its entry.
6. Update the states and the date above. `scripts/t4.sh patches` fails if an entry or a commit is missing.

### The drop test

Take the patch's code out, keep its tests, and run them. If they pass, upstream does it now.

```sh
git revert --no-commit <commit>       # if it conflicts with a later patch, revert that one first
git checkout HEAD -- '*.test.ts'
scripts/t4.sh exec vp test run <the patch's test files>
git reset --hard                      # only on a clean tree: it discards what is not committed
```

On the date above, every patch with tests failed this test, so all of them are still needed.

## The patches

### `thread-idle-compaction`

- **What:** each thread can turn idle compaction on or off in its details panel, over the server's setting.
  It also works for other agents than Claude that have `/compact`.
- **Why:** upstream has one setting for the server and one for each provider. Some long threads are worth
  compacting before their cache expires, others are not.
- **Upstream:** [#37519](https://github.com/pingdotgg/t3code/pull/37519), the same idea: closed as a stale
  draft, not merged. [#52684](https://github.com/pingdotgg/t3code/issues/52684), Antigravity: closed as not
  planned. [Discussion #40947](https://github.com/pingdotgg/t3code/discussions/40947): open.
- **Drop when:** a thread has its own idle compaction setting upstream.
- **Test:** in an official client, one thread's own details or model menu offers idle compaction. Then the
  drop test, with `IdleCompaction.test.ts`.
- **Note:** the choice is stored with the thread. Without the patch it is ignored, not lost.

### `fork-tooling`

- **What:** `scripts/t4.sh`, `scripts/t4-app.sh` (installs the desktop app on a Mac), the dev shell in `nix/`,
  `.envrc` and this file.
- **Why:** it keeps the fork on the newest nightly, builds it and installs it.
- **Upstream:** nothing. We carry it on purpose.
- **Drop when:** no other patch is left. Go back to the official release then.
- **Test:** `scripts/t4.sh patches` lists only this one and `build-in-machine-name`.

### `antigravity-mcp-wait-csrf`

- **What:** T3 gives each `agy` process a token and sends it when it asks if the MCP servers are ready. A 401
  no longer counts as "ready".
- **Why:** `agy` 1.6 refuses the question without the token. T3 then sent the first message too early, and
  Antigravity's own MCP tools were missing from the first turn.
- **Upstream:** [#61727](https://github.com/pingdotgg/t3code/pull/61727), the token: open. Our code for it is
  the same. [#61730](https://github.com/pingdotgg/t3code/pull/61730), which also handled the 401: closed as a
  duplicate, not merged. [#61717](https://github.com/pingdotgg/t3code/issues/61717): closed in favour of #61727.
- **Drop when:** #61727 is merged. It does not keep waiting after a 401, but with the token `agy` gives none.
- **Test:** `git grep ANTIGRAVITY_SERVER_CSRF_TOKEN main -- apps/server` finds it. Then start an Antigravity
  thread whose first message needs a tool from `~/.gemini/config/mcp_config.json`. In the drop test, only the
  "refused" case of `AntigravityAdapter.test.ts` may fail.

### `mcp-oauth-query-discovery`

- **What:** the search for a server's sign-in keeps the query of its URL, and goes on after a document that
  describes another server.
- **Why:** a server that selects a connection by query (`/mcp?connection=…`) showed "No sign-in".
- **Upstream:** [#50608](https://github.com/pingdotgg/t3code/pull/50608): open. It keeps the query, but does
  not go on after a wrong document and does not accept the parameters in another order.
  [#50594](https://github.com/pingdotgg/t3code/issues/50594): closed in favour of #50608.
  [#50108](https://github.com/pingdotgg/t3code/pull/50108), servers that name only their origin: open, a
  different case.
- **Drop when:** #50608 is merged **and** sign-in works for a server that lists its parameters in another order.
- **Test:** the drop test, with `McpClientOAuth.test.ts`. Or remove and add such a server in Settings → Tools:
  it must offer **Sign in**, and an agent must be able to call it.

### `mcp-gateway-native-elicitation`

- **What:** when an agent cannot show the form of an MCP server, T3 shows it as its own card and sends the
  answer back. A form without fields becomes an approval card.
- **Why:** Antigravity tells servers that it shows forms, then cancels each one. Every call that needed an
  approval was refused.
- **Upstream:** [#55695](https://github.com/pingdotgg/t3code/issues/55695): closed as not planned, because the
  fault is in Antigravity. [#66675](https://github.com/pingdotgg/t3code/pull/66675), only the forms without
  fields: open. [#48389](https://github.com/pingdotgg/t3code/issues/48389), its issue: open.
- **Drop when:** `agy acp` passes `elicitation/create` on to T3 **and** #66675 is merged. If only #66675 is
  merged, drop that part (`packages/provider-acp/src/server/elicitationForm.ts` and its use).
- **Test:** without the patch, let an Antigravity agent call a tool that asks for approval. A card must appear,
  and **Allow** must let the call run. Or the drop test, with `McpGateway.test.ts` and `AcpAdapter.test.ts`.

### `codex-mcp-elicitation-full-access`

- **What:** in Full access, T3 asks before it says "yes" to an MCP server that wants a person's confirmation.
- **Why:** T3 answered "yes" for the person and showed nothing.
- **Upstream:** [#64992](https://github.com/pingdotgg/t3code/pull/64992), larger than ours: open.
  [Discussion #38706](https://github.com/pingdotgg/t3code/discussions/38706): open.
- **Drop when:** #64992 is merged **and** it also asks for a form that has only optional fields.
- **Test:** the drop test, with `CodexMcpElicitation.test.ts` and `CodexAdapter.test.ts`. One test calls our
  function by name; judge by the test "shows approval from executor". Or let a Codex agent in Full access call
  a tool that asks for approval: a card must appear before the call runs.

### `build-in-machine-name`

- **What:** a server built from this fork adds `· t4 <nightly>` to the name of its machine.
- **Why:** in lists and on threads, no client shows which build a machine runs, unless it is behind.
- **Upstream:** only a part: the web client shows the version in the details of an environment. No issue or pull
  request found for the rest. We carry it on purpose.
- **Drop when:** the version in the details is enough for us, or the fork ends.
- **Test:** in an official client, web and mobile, look for the version of a machine that is up to date.

### `mcp-allowed-tools`

- **What:** the header `X-T3-Tools` on an MCP server names the only tools that agents get from it.
- **Why:** a server can offer a second tool that runs the same actions without the approval that the first one
  asks for. T3 has no setting to hide it.
- **Upstream:** the cause is in the MCP server:
  [UsefulSoftwareCo/executor#2589](https://github.com/UsefulSoftwareCo/executor/issues/2589): open. T3 Code: no
  issue or pull request found.
- **Drop when:** that server asks for approval on **every** tool in `elicitation_mode=native`, **or** T3 can
  limit a server's tools itself. Move the header's list to that setting before you drop the patch.
- **Test:** connect with `elicitation_mode=native` and no `X-T3-Tools`, refuse the approval of a gated action
  through each tool, and check that it did not run.
- **Careful:** without the patch, T3 sends the header to the server and shows all tools again.

### `codex-mcp-server-enabled`

- **What:** an MCP server that is on in T3 is on for Codex too, when Codex's own config has the same name off.
- **Why:** Codex merges both entries. Its `enabled = false` also switched off T3's server, without a message.
- **Upstream:** not searched for yet.
- **Drop when:** `codexUserMcpServers` in `CodexAdapter.ts` sends `enabled` upstream.
- **Test:** the drop test, with `CodexAdapter.test.ts`. It compares the entries by value, so it fails if upstream
  solves this in another way; then try a Codex thread with such a config.

## Settings on the machine, not commits

### T3CODE_RELEASE_BASE_URL in `~/.t3/service.env`

- **What:** `scripts/t4.sh switch` and `deploy` set it to `http://127.0.0.1:9`, an address where nothing answers.
- **Why:** T3 can update itself to an official release, which would remove our patches. With this it cannot
  download one. We carry it on purpose.
- **Drop when:** the machine goes back to official releases. `scripts/t4.sh back` does it: it restores the
  `service.env` from before the switch. Any other way back: delete the line and restart the service.
  The desktop app needs no such setting: our build has no `app-update.yml`, and without it the app's updater
  is off. `scripts/t4-app.sh prepare` refuses an app that has one.
- **Test:** `grep T3CODE_RELEASE_BASE_URL ~/.t3/service.env`. An update from a client must fail to download.
