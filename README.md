> 🚀 **free trading signals — daily picks** — [start here](https://194-242-56-10.sslip.io/m/gh)

# TickHarberger

TickHarberger is a Uniswap v4 hook that leases the right to set the swap fee for each tick range of a pool under a Harberger tax. A holder sets their own price for a range and pays rent on it while the pool's price stays inside that range. Anyone can take the range by paying that price, and the rent is donated to the pool's liquidity providers. It is **unaudited**.

- **Site:** https://tick-harberger.pages.dev
- **Contract:** [`src/hooks/TickHarbergerHook.sol`](src/hooks/TickHarbergerHook.sol)
- **Catalogue:** the [HookForge](https://hookforge.pages.dev) collection this hook was spun out of
- **Licence:** Apache-2.0

## What it does

| | |
| --- | --- |
| Ranges | The tick space is divided into ranges of `rangeWidth` ticks (a multiple of the pool's tick spacing). A tick belongs to range `floor(tick / rangeWidth)`, so range 0 covers ticks 0 through `rangeWidth - 1`, and range -1 covers the ticks immediately below. |
| Callbacks | `afterInitialize`, `beforeSwap`, `afterSwap`, `afterSwapReturnsDelta`. Flag mask `0x10c4`. |
| Fee | The leaseholder's `feePips` (hundredths of a bip, so `3000` is 0.30%), taken after the swap from the unspecified currency (the output of an exact-input swap) as ERC-6909 claims, on top of the pool's own LP fee. It is the fee of the range the swap **started** in. An unleased range charges nothing. |
| Rent | `valuation * rentRateBps * seconds / (10000 * 1 day)`, in currency1, accruing only while the range holds the price and capped at the deposit. |
| Where funds sit | Lease deposits and collected rent sit in the hook as currency1 (an ERC-20). Fee proceeds sit as ERC-6909 claims on the `PoolManager`, booked per leaseholder, until they call `withdraw`. A range's valuation is never escrowed: it is only the price the next taker pays the holder. |
| Pools served | Any number. Each pool key is configured separately, before the pool exists. |
| Admin | None. No owner, pause, or upgrade path. The hook takes nothing for itself. |

## What it does not do

- **It does not escrow the valuation.** The incumbent is paid their valuation out of the taker's pocket, not out of the hook. The hook only holds deposits.
- **It does not stop a holder from changing their fee.** Claiming a range you already hold re-sets its `feePips` at once, so a fee can change between a trader's quote and their swap. The pool's `maxFeePips` (at most 10%) is the only bound a trader has.
- **It does not charge for ranges the price is not in.** Rent runs only while the range holds the price. A lease on a range the price never reaches costs nothing and earns nothing.
- **It does not lapse a lease on a timer.** A lease whose deposit is spent stays on the books until something charges it (a swap in the pool, a `claim`, or `settleRent`). The swap that finds the deposit empty still pays the holder's fee, and the lease lapses right after it.
- **It does not give rent to whoever was in range while it accrued.** `settleRent` donates it to whoever has liquidity in range at that moment, and reverts if there is none in range, leaving the rent pending.
- **It does not use a native currency1.** The rent token is the pool's currency1 and must be an ERC-20. The hook records the amounts it asks for, not the amounts it receives, so fee-on-transfer and rebasing tokens are not supported.
- **It does not guard its terms.** Anyone can call `configure` for a pool key that has no pool yet, and the last call before `initialize` wins.

## How it works
An automated market maker charges the same fee everywhere, which is the same as saying it believes every price level is equally valuable to trade at. No venue with a human on it believes that. The flow near the current price is worth something quite different from the flow forty percent away, and it changes hour by hour, and a governance vote on a single pool-wide number is not a mechanism for discovering it.

Auction-managed AMMs answered this by selling the right to set the fee for the whole pool, which is a real improvement and still one number. This sells it per tick range. Somebody who believes the band the price is sitting in is worth more than the market thinks can buy exactly that band, and nothing else.

The lease is Harberger. A holder names their own price for the range and pays continuous rent on that number, and anybody may take the range from them at any moment by paying it. Naming a low price is cheap and loses the range; naming a high one keeps it and costs.

There is no auction to run, no round to wait for, and nobody who decides who wins: the holder's own valuation is both the tax base and the strike, which is what makes the two honest at once. Rent accrues only while a range holds the current price, which is the only time the right is worth anything. That is not a concession, it is what makes squatting self-defeating: holding a distant range costs nothing, and the valuation that makes it free to hold is also the price at which it is taken away the moment it becomes valuable.

Rent goes to the pool's liquidity providers by donation, so the people whose capital is being priced are the people paid for it. What the leaseholder earns is the fee they set, taken on top of the pool's own, which is the position they paid rent to occupy.

## Prior art

The am-AMM line of work (Adams, Milionis, Moallemi, Roughgarden) auctions the right to manage a whole pool, and v4 hooks implementing it exist. Harberger taxes on-chain go back to Radical Markets and appear in Wildcards, This Artwork Is Always On Sale and the partial-common-ownership NFT designs. Dynamic-fee hooks set one fee per pool from volatility or flow. Leasing the fee-setting right per tick range under a continuous self-assessed tax, so that price levels are priced separately and by whoever thinks they know better, is the contribution here.

## Where it does not help

Rent only accrues where the price actually is, so a pool that never moves pays rent on one range and leaves the rest free to hold. That is the intended incentive and it does mean the mechanism says nothing about ranges the price never visits. The lease is denominated in the pool's second currency, which must be an ERC-20, so a pool of native currency against nothing else cannot use it. Rent reaches providers through `donate`, which credits whoever is in range when it settles rather than whoever was in range while it accrued; settling often keeps that close, and `settleRent` is callable by anyone for exactly that reason. Finally, a leaseholder charging the maximum is still charging it, so `maxFeePips` is the real protection for traders and a pool that sets it carelessly has sold them.

## Using it

The hook's constructor takes only the `PoolManager`, so one deployment serves any number of pools. Per-pool terms are set with `configure` for a pool key whose pool does not exist yet, and then the pool is initialized. Nobody can change them afterwards, including you.

```solidity
hook.configure(
    key,
    TickHarbergerHook.Config({
        rangeWidth: 600,        // ticks; a multiple of key.tickSpacing
        rentRateBps: 500,       // 5% of the valuation per day
        maxFeePips: 50_000,     // a leaseholder may charge at most 5%
        minDeposit: 1e15        // raw currency1 units (1e15 is 0.001 of an 18-decimal token)
    })
);
poolManager.initialize(key, startingSqrtPriceX96);

// A leaseholder approves currency1 to the hook, then takes a range.
int256 range = hook.currentRange(key);               // or any range index
hook.claim(key, range, 10e18, 3000, 1e18);           // valuation, feePips, deposit

hook.settleRent(key);   // anyone: donate collected rent to in-range providers
hook.withdraw(key);     // a leaseholder: pull earned fees out as real tokens
```

`claim` pulls the incumbent's valuation plus your deposit from `msg.sender`, pays the incumbent their valuation plus whatever is left of their deposit, and makes you the holder. On an unleased range it pulls only the deposit. Leases are keyed to `msg.sender`, so a router that calls `claim` becomes the holder and is the one that can `withdraw`.

### Parameters

| Parameter | Type | Units and limits |
| --- | --- | --- |
| `rangeWidth` | `int24` | Ticks. Positive and a multiple of the pool's tick spacing, otherwise `InvalidRangeWidth()`. |
| `rentRateBps` | `uint32` | Rent per day in basis points of the valuation (`10000` = the whole valuation per day). `1` to `10000`, otherwise `InvalidRentRate()`. |
| `maxFeePips` | `uint24` | Ceiling on a leaseholder's fee, in hundredths of a bip (`3000` = 0.30%). `1` to `100000` (10%), otherwise `InvalidMaxFee()`. |
| `minDeposit` | `uint128` | Raw currency1 units. A claim with a smaller deposit reverts with `DepositTooSmall(minimum)`. |

`claim(key, range, valuation, feePips, deposit)` takes `valuation` and `deposit` in raw currency1 units, `feePips` at most `maxFeePips`, and a non-zero `valuation`.

## What it reverts with

v4 wraps a hook's reverts, so the `PoolManager` surfaces these inside its own wrapper error.

| Error | Meaning |
| --- | --- |
| `CallbackNotPoolManager()` | Only the `PoolManager` may drive the unlock callback. Named distinctly because `BaseHook` declares its own. |
| `DepositTooSmall(uint128)` | The deposit is below the pool's minimum, which would leave the lease with no runway. |
| `FeeTooHigh(uint24)` | The fee asked for is above what this pool allows a leaseholder to charge. |
| `HookFeeTooLarge()` | Fee is higher than the maximum allowed fee. |
| `InvalidMaxFee()` | The ceiling on a leaseholder's fee must itself be below the protocol maximum. |
| `InvalidRangeWidth()` | A range narrower than the tick spacing, or not a whole number of them, cannot be a range. |
| `InvalidRentRate()` | A rent of zero is not a Harberger tax, and one above the whole valuation per day is confiscation. |
| `InvalidValuation()` | A valuation of zero would make the lease free to take and free to hold, which is not a lease. |
| `NothingToDo()` | There is nothing to settle or withdraw. |
| `PoolAlreadyInitialized()` | The pool already exists, so its configuration is final. |
| `PoolNotConfigured()` | The pool was initialized without a configuration for this hook. |
| `SafeERC20FailedOperation(address)` | An operation with an ERC-20 token failed. |

## The callbacks it claims

Uniswap v4 reads a hook's permissions from the low fourteen bits of its own address, which is why deploying one means mining a CREATE2 salt. This hook claims 4 of the fourteen:

- `afterInitialize`
- `beforeSwap`
- `afterSwap`
- `afterSwapReturnsDelta`

Mask: `0x10c4`, so every deployment of this hook has an address ending in those bits.

## It says what it is, on-chain

Every hook in this family implements `IHookMetadata`: four view functions that let an indexer, a wallet, a router or an agent identify a hook from its address alone, with no registry in the loop.

```bash
cast call $HOOK "hookName()(string)"    # TickHarberger
cast call $HOOK "hookVersion()(string)" # 1.0.0
cast call $HOOK "specURI()(string)"     # the machine-readable manifest
cast call $HOOK "hookTags()(string[])"  # fees, harberger, auction, mev, no-admin
```

The manifest this repository ships as [`hook.json`](hook.json) is what `specURI()` points at.

## Build and test

```bash
git clone --recurse-submodules https://github.com/nirholas/tick-harberger
cd tick-harberger
forge build
forge test
```

Foundry (the tests here run on 1.10.1), Solidity 0.8.26, EVM version `cancun` (Uniswap v4 requires transient storage).

## Deploy

```bash
# Dry run: mines the salt and prints the address without sending anything.
forge script script/Deploy.s.sol --rpc-url $RPC_URL

# For real.
forge script script/Deploy.s.sol --rpc-url $RPC_URL --broadcast --verify
```

Needs `PRIVATE_KEY` in the environment and a funded deployer on the target chain. See [`docs/deploying.md`](docs/deploying.md).

## Status

**Unaudited.** Tested against a real `PoolManager` (34 tests, including the rent clock that stops when the price leaves a range), but no third party has reviewed it. No deployment is recorded in this repository: `hook.json` lists none. Read "what it does not do" and "where it does not help" before putting money behind it.

Not affiliated with Uniswap Labs.

## FAQ

### What is TickHarberger?

It is a Uniswap v4 hook that lets anyone lease the right to set the swap fee for one tick range of a pool. The lease is Harberger: the holder names their own price, pays rent on it, and anyone may take the range by paying that price.

### How does the Harberger tax work here?

The holder's own `valuation` is both the rent base and the price anyone can take the range at. Rent is `valuation * rentRateBps * seconds / (10000 * 1 day)` in currency1, paid out of a deposit made when the range is claimed. A low valuation is cheap to hold and easy to lose, a high one is hard to lose and costs more.

### When does rent run, and who gets it?

Only while the pool's price is inside the range. When the price leaves, the lease's clock stops, and it restarts when the price returns. Collected rent is pooled and `settleRent(key)`, which anyone may call, donates it to the pool's liquidity providers through `donate`, so it goes to whoever has liquidity in range at that moment.

### How does a leaseholder earn, and how do they take it out?

On each swap that starts in their range they are credited their `feePips` of the swap's unspecified-currency amount, on top of the pool's own LP fee. The proceeds are booked per account as ERC-6909 claims and `withdraw(key)` turns them into real tokens for the caller.

### What protects traders from a high fee?

Only the pool's `maxFeePips`, fixed when the pool was configured and never above 10%. A leaseholder can raise their fee up to that ceiling at any time by re-claiming their own range, and the fee that applies to a swap is the one in force in the range the swap started in.

### What happens when a deposit runs out?

The next time anything charges the lease (a swap in the pool, a `claim`, or `settleRent`) the lease lapses and the range is unleased, which charges no fee. The swap that finds the deposit already spent still pays the holder's fee. Rent charged is capped at the deposit, so the hook never takes more than was put in.

### Who can configure a pool, and can the terms change?

Anyone can call `configure` for a pool key that does not exist yet, and the last call before the pool is initialized wins. After `initialize` the terms are final. If someone configures a key you meant to use, pick a different `tickSpacing` or fee: it is a different pool id.

### Can one deployment serve several pools, and which tokens work?

Yes to several pools, each with its own terms. The pool's currency1 is the rent token and must be an ERC-20 without transfer fees or rebasing. Currency0 is only handled through the `PoolManager` (the tests use ERC-20s for both).

### How do I deploy it, and is it audited?

Run `forge script script/Deploy.s.sol --rpc-url $RPC_URL --broadcast` with `PRIVATE_KEY` set: the only constructor argument is the `PoolManager`, so the script needs no other settings, and it mines a CREATE2 salt for the `0x10c4` address bits. It is unaudited, and there is no owner, pause switch or upgrade path in the contract.

<!-- three.ws:growth -->
## More from the same author

- [All repositories by nirholas](https://github.com/nirholas/nirholas#readme): the full catalog, grouped by topic
- [three.ws](https://three.ws): the platform for 3D AI agents with Solana wallets, a skill marketplace and x402 payments
- Questions or ideas: [open an issue](https://github.com/nirholas/tick-harberger/issues) or [start a discussion](https://github.com/nirholas/tick-harberger/discussions)

<!-- /three.ws:growth -->

<!-- nirholas:watermark -->

---

<p align="center">
  Built by <a href="https://github.com/nirholas"><b>nirholas</b></a> · <a href="https://x.com/nichxbt">@nichxbt</a> · <a href="https://github.com/nirholas">github.com/nirholas</a>
</p>

<!-- /nirholas:watermark -->


---

**📡 free trading signals — daily picks** → https://194-242-56-10.sslip.io/m/gh
