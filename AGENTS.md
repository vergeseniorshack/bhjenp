# AGENTS.md

Operating notes for AI coding agents (Claude Code, Codex, Cursor, Copilot and others) working in this repository. Everything here is derived from the files actually in the tree, so trust it over guesses, and update it when the facts change.

## What this repository is

A Uniswap v4 hook that leases the right to set the swap fee for each tick range of a pool under a Harberger tax, with rent donated to liquidity providers. Solidity, Foundry, Apache-2.0, unaudited.

- Homepage: https://tick-harberger.pages.dev
- Source: https://github.com/nirholas/tick-harberger
- Primary language: Solidity
- License: Apache License 2.0 (see the LICENSE file)

## Repository layout

- `src/hooks/TickHarbergerHook.sol`: the hook (`configure`, `claim`, `settleRent`, `withdraw`, the swap callbacks and the rent clock).
- `src/base/PoolConfigurable.sol`: per-pool terms set before the pool exists. `src/base/ForgeMetadata.sol`, `src/interfaces/IHookMetadata.sol`: on-chain `hookName()`, `specURI()` and friends.
- `src/libraries/Chains.sol`: `PoolManager` address per chain id.
- `src/demo/`: demo token and router used by the local demo only.
- `test/TickHarbergerHook.t.sol`: Foundry tests; `test/TickHarbergerHook.invariant.t.sol` is the stateful invariant suite (rent token held equals live deposits plus pending rent, fee claims equal what holders are owed, the active range follows the price, only the active lease accrues, every holder can withdraw and rent can be settled); `test/utils/ForgeTest.sol` is the shared harness.
- `script/Deploy.s.sol` (mines a CREATE2 salt; the constructor takes only the `PoolManager`, so no extra environment variables), `script/DeployLocal.s.sol` (anvil demo).
- `hook.json`: manifest the contract's `specURI()` points at. `docs/`: deploying and integrating notes.
- `web/`: static site source (`node web/build.mjs` writes `web/dist`, which is gitignored). `lib/`: git submodules.

## Setup

```bash
git clone --recurse-submodules https://github.com/nirholas/tick-harberger
```

There is no npm install step: `package.json` only wraps the site build and `forge`.

## Commands

| Task | Command |
|---|---|
| build contracts | `forge build` |
| test | `forge test` (Foundry, solc 0.8.26, EVM `cancun`) |
| build the site | `node web/build.mjs` |

## Rules specific to this repo

- Rent must only accrue while a range holds the pool's price. When the price leaves a range, `_rotate` zeroes that lease's `activeSince`. Keep `test_rentStopsWhenThePriceLeavesTheRange` passing.
- The fee of a swap is the fee of the range it started in (`_beforeSwap` records it). Do not read the range after the swap.
- The hook has no owner, pause or upgrade path. Do not add one.
- `configure` is permissionless until the pool exists and final afterwards. That is covered by a test and documented in the README.

Run `forge test` before you consider a change finished. If a command fails on code you did not touch, say so in your report instead of silently skipping it.

## Conventions

- `.env` files are gitignored; never commit credentials, and read configuration from environment variables.
- Read the surrounding code before adding to it, and match its naming, file organisation and error-handling style.
- Keep `README.md` accurate: if a change alters behaviour, commands or configuration, update the docs in the same commit.
- Do not leave TODO comments, stub functions, placeholder data or commented-out code behind. Finish what you start or leave it out.
- Small, focused commits with a subject line that describes the change, not the act of committing.

## Where to raise things

- Bugs and feature requests: https://github.com/nirholas/tick-harberger/issues
- Questions and ideas: https://github.com/nirholas/tick-harberger/discussions
- Security issues: report privately at https://github.com/nirholas/tick-harberger/security/advisories/new, never in a public issue.
