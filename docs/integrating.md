# Integrating TickHarberger

## From Solidity

```solidity
import {TickHarbergerHook} from "tick-harberger/src/hooks/TickHarbergerHook.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";

// The constructor takes only the PoolManager. Deploy with script/Deploy.s.sol, which mines the CREATE2 salt for
// the 0x10c4 address bits.
PoolKey memory key = PoolKey({
    currency0: currencyA,          // must sort below currency1
    currency1: currencyB,          // the rent token: must be an ERC-20
    fee: 3000,
    tickSpacing: 60,
    hooks: IHooks(address(hook))
});

hook.configure(key, TickHarbergerHook.Config({
    rangeWidth: 600,               // ticks; a multiple of tickSpacing
    rentRateBps: 500,              // 5% of the valuation per day
    maxFeePips: 50_000,            // leaseholders may charge at most 5%
    minDeposit: 1e15               // raw currency1 units
}));
poolManager.initialize(key, startingSqrtPriceX96);

// A leaseholder approves currency1 to the hook, then takes a range.
hook.claim(key, hook.currentRange(key), 10e18, 3000, 1e18);   // valuation, feePips, deposit
hook.settleRent(key);   // anyone: donate collected rent to in-range providers
hook.withdraw(key);     // the leaseholder: pull earned fees out as tokens
```

## From TypeScript

`@hookforge/sdk` is not published to npm. Build it from a clone of [HookForge](https://github.com/nirholas/hookforge) (`npm run build -w @hookforge/registry -w @hookforge/sdk`).

```ts
import {getHook, hookAddress, poolKeyFor, poolId} from "@hookforge/sdk";

const hook = getHook("tick-harberger");
const address = hookAddress("tick-harberger", 8453);              // Base
const key = poolKeyFor({
  hook: address,
  currencyA: USDC,
  currencyB: WETH,
  tickSpacing: 60,
});
console.log(poolId(key));
```

## Identifying the hook from an address

Any caller holding only a hook address can find out what it is, without a registry:

```solidity
IHookMetadata(hookAddress).hookName();   // "TickHarberger"
IHookMetadata(hookAddress).specURI();    // points at hook.json
```

The permission bits are in the address itself, so a caller can also decode what the hook participates in with no call at all:

```ts
import {permissionsOf} from "@hookforge/sdk";
permissionsOf(address);
```

## Things that will bite you

- **Configure before you initialize.** The parameters are fixed for the pool's lifetime, and a pool the hook was never configured for cannot be created at all.
- **Anyone can configure a key that has no pool yet.** If someone front-runs your configuration with terms you did not want, pick a different `tickSpacing` and configure that instead. It is a different pool id and it costs them their gas.
- **Deterministic addresses are not deployments.** An address published before a deploy is where the hook *will* be. There is no code at it until the deploy runs.

More at https://tick-harberger.pages.dev.
