// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {SwapParams, ModifyLiquidityParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {PoolSwapTest} from "@uniswap/v4-core/src/test/PoolSwapTest.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {TickHarbergerHook} from "src/hooks/TickHarbergerHook.sol";
import {ForgeTest} from "./utils/ForgeTest.sol";

/**
 * @title TickHarbergerHandler
 * @notice Drives the hook through random sequences of leases and buyouts, price-moving swaps, the passage of time,
 * rent settlement and fee withdrawals, over a fixed window of ranges around the opening price so the invariants can
 * walk every lease that exists.
 */
contract TickHarbergerHandler is Test {
    using StateLibrary for IPoolManager;

    /// @dev Ranges -SPAN..SPAN-1 cover ticks -SPAN*width..SPAN*width, inside the seeded liquidity.
    int256 public constant SPAN = 4;
    int24 internal constant TICK_BOUND = 2_350;

    TickHarbergerHook internal immutable hook;
    IPoolManager internal immutable manager;
    PoolSwapTest internal immutable router;
    PoolKey internal key;
    IERC20 internal immutable token0;
    IERC20 internal immutable token1;
    uint128 internal immutable minDeposit;
    uint24 internal immutable maxFeePips;

    address[] public actors;

    uint256 public claims;
    uint256 public swaps;
    uint256 public settlements;
    uint256 public withdrawals;

    constructor(
        TickHarbergerHook _hook,
        IPoolManager _manager,
        PoolSwapTest _router,
        PoolKey memory _key,
        uint128 _minDeposit,
        uint24 _maxFeePips
    ) {
        hook = _hook;
        manager = _manager;
        router = _router;
        key = _key;
        token0 = IERC20(Currency.unwrap(_key.currency0));
        token1 = IERC20(Currency.unwrap(_key.currency1));
        minDeposit = _minDeposit;
        maxFeePips = _maxFeePips;

        for (uint256 i = 0; i < 3; i++) {
            address who = address(uint160(0xD000 + i));
            actors.push(who);
            deal(address(token1), who, 1e30);
            vm.prank(who);
            token1.approve(address(hook), type(uint256).max);
        }
        deal(address(token0), address(this), 1e30);
        deal(address(token1), address(this), 1e30);
        token0.approve(address(router), type(uint256).max);
        token1.approve(address(router), type(uint256).max);
    }

    function actorCount() external view returns (uint256) {
        return actors.length;
    }

    function claim(uint256 actorSeed, int256 range, uint128 valuation, uint24 feePips, uint128 deposit) external {
        address who = actors[actorSeed % actors.length];
        range = bound(range, -SPAN, SPAN - 1);
        valuation = uint128(bound(valuation, 1, 1_000e18));
        feePips = uint24(bound(feePips, 0, maxFeePips));
        deposit = uint128(bound(deposit, minDeposit, 50e18));

        vm.prank(who);
        try hook.claim(key, range, valuation, feePips, deposit) {
            claims++;
        } catch {}
    }

    /// @dev Exact-input swaps with a price limit, so the price wanders across the leased window and never leaves the
    /// seeded liquidity.
    function swap(bool zeroForOne, uint256 amountIn, uint256 tickMove) external {
        amountIn = bound(amountIn, 1e12, 5e18);
        tickMove = bound(tickMove, 1, 1_500);

        (, int24 tick,,) = manager.getSlot0(key.toId());
        int256 target = zeroForOne ? int256(tick) - int256(tickMove) : int256(tick) + int256(tickMove);
        if (target < -int256(TICK_BOUND)) target = -int256(TICK_BOUND);
        if (target > int256(TICK_BOUND)) target = int256(TICK_BOUND);
        if (zeroForOne ? target >= tick : target <= tick) return;
        uint160 limit = TickMath.getSqrtPriceAtTick(int24(target));

        try router.swap(
            key,
            SwapParams({zeroForOne: zeroForOne, amountSpecified: -int256(amountIn), sqrtPriceLimitX96: limit}),
            PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
            ""
        ) {
            swaps++;
        } catch {}
    }

    function wait(uint256 secondsPassed) external {
        vm.warp(block.timestamp + bound(secondsPassed, 1, 3 days));
    }

    function settleRent() external {
        try hook.settleRent(key) {
            settlements++;
        } catch {}
    }

    function withdraw(uint256 actorSeed) external {
        address who = actors[actorSeed % actors.length];
        vm.prank(who);
        try hook.withdraw(key) {
            withdrawals++;
        } catch {}
    }
}

/**
 * @title TickHarbergerHookInvariantTest
 * @notice Stateful properties of the Harberger lease market that must hold after any sequence of leases, buyouts,
 * swaps, time, rent settlement and withdrawals: the rent token the hook holds is exactly the live deposits plus the
 * rent waiting to be donated, the fee claims it holds are exactly what leaseholders are owed, the active range is the
 * one the price is in, only that range's lease runs a rent clock, a live lease always has a deposit, and every
 * leaseholder can withdraw and all pending rent can be settled.
 */
contract TickHarbergerHookInvariantTest is ForgeTest {
    TickHarbergerHook internal hook;
    TickHarbergerHandler internal handler;
    PoolKey internal poolKey;
    PoolId internal poolId;

    uint160 internal constant FLAGS = uint160(
        Hooks.AFTER_INITIALIZE_FLAG | Hooks.BEFORE_SWAP_FLAG | Hooks.AFTER_SWAP_FLAG | Hooks.AFTER_SWAP_RETURNS_DELTA_FLAG
    );
    int24 internal constant RANGE_WIDTH = 600;
    uint32 internal constant RENT_BPS = 500;
    uint24 internal constant MAX_FEE_PIPS = 50_000;
    uint128 internal constant MIN_DEPOSIT = 1e15;

    function setUp() public {
        setUpForge();
        vm.warp(1_000_000);

        hook = TickHarbergerHook(
            deployHookTo("src/hooks/TickHarbergerHook.sol:TickHarbergerHook", FLAGS, abi.encode(address(manager)))
        );
        poolKey = PoolKey(currency0, currency1, 3000, 60, IHooks(address(hook)));
        poolId = poolKey.toId();

        hook.configure(
            poolKey,
            TickHarbergerHook.Config({
                rangeWidth: RANGE_WIDTH,
                rentRateBps: RENT_BPS,
                maxFeePips: MAX_FEE_PIPS,
                minDeposit: MIN_DEPOSIT
            })
        );
        manager.initialize(poolKey, SQRT_PRICE_1_1);
        modifyLiquidityRouter.modifyLiquidity(
            poolKey, ModifyLiquidityParams(-12000, 12000, 1e21, bytes32(0)), ZERO_BYTES
        );

        handler = new TickHarbergerHandler(hook, manager, swapRouter, poolKey, MIN_DEPOSIT, MAX_FEE_PIPS);

        bytes4[] memory selectors = new bytes4[](5);
        selectors[0] = TickHarbergerHandler.claim.selector;
        selectors[1] = TickHarbergerHandler.swap.selector;
        selectors[2] = TickHarbergerHandler.wait.selector;
        selectors[3] = TickHarbergerHandler.settleRent.selector;
        selectors[4] = TickHarbergerHandler.withdraw.selector;
        targetSelector(FuzzSelector({addr: address(handler), selectors: selectors}));
        targetContract(address(handler));
    }

    function _liveDeposits() private view returns (uint256 sum) {
        int256 span = handler.SPAN();
        for (int256 r = -span; r < span; r++) {
            (,,, uint128 deposit,) = hook.leaseOf(poolId, r);
            sum += deposit;
        }
    }

    function _owedTotal(Currency currency) private view returns (uint256 sum) {
        for (uint256 i = 0; i < handler.actorCount(); i++) {
            sum += hook.owed(handler.actors(i), currency);
        }
    }

    /// @notice The rent token the hook holds is exactly the live deposits plus the rent collected and not yet donated.
    function invariant_rentTokenIsExactlyDepositsPlusPendingRent() public view {
        uint256 held = IERC20(Currency.unwrap(currency1)).balanceOf(address(hook));
        assertEq(held, _liveDeposits() + hook.pendingRent(poolId), "rent token held != deposits + pending rent");
        assertEq(IERC20(Currency.unwrap(currency0)).balanceOf(address(hook)), 0, "currency0 stranded in the hook");
    }

    /// @notice The fee claims the hook holds in the PoolManager are exactly what leaseholders are owed.
    function invariant_feeClaimsAreExactlyWhatHoldersAreOwed() public view {
        assertEq(
            manager.balanceOf(address(hook), currency0.toId()), _owedTotal(currency0), "currency0 claims != owed"
        );
        assertEq(
            manager.balanceOf(address(hook), currency1.toId()), _owedTotal(currency1), "currency1 claims != owed"
        );
    }

    /// @notice The hook's notion of the active range is always the range the pool's price is in.
    function invariant_theActiveRangeIsWhereThePriceIs() public view {
        assertEq(hook.activeRange(poolId), hook.currentRange(poolKey), "active range != the price's range");
    }

    /// @notice Only the lease on the active range runs a rent clock, and every live lease still has a deposit.
    function invariant_onlyTheActiveLeaseAccruesRent() public view {
        int256 active = hook.activeRange(poolId);
        int256 span = handler.SPAN();
        for (int256 r = -span; r < span; r++) {
            (address holder,,, uint128 deposit, uint64 activeSince) = hook.leaseOf(poolId, r);
            if (holder == address(0)) {
                assertEq(deposit, 0, "an empty range holds a deposit");
                continue;
            }
            assertGt(deposit, 0, "a live lease has no deposit left");
            if (r == active) assertGt(activeSince, 0, "the active lease is not accruing");
            else assertEq(activeSince, 0, "an inactive lease is accruing");
            assertLe(hook.accruedRent(poolKey, r), deposit, "accrued rent exceeds the deposit");
        }
    }

    /// @notice Liveness: every leaseholder can withdraw all they are owed, and settling leaves no rent behind. After
    /// both, the hook holds exactly the live deposits and no claims. Run against a snapshot.
    function invariant_everyHolderCanWithdrawAndRentCanBeSettled() public {
        uint256 snapshot = vm.snapshotState();
        for (uint256 i = 0; i < handler.actorCount(); i++) {
            address who = handler.actors(i);
            if (hook.owed(who, currency0) == 0 && hook.owed(who, currency1) == 0) continue;
            vm.prank(who);
            hook.withdraw(poolKey);
            assertEq(hook.owed(who, currency0) + hook.owed(who, currency1), 0, "a holder could not withdraw");
        }
        if (hook.pendingRent(poolId) > 0 || hook.accruedRent(poolKey, hook.activeRange(poolId)) > 0) {
            hook.settleRent(poolKey);
        }
        assertEq(hook.pendingRent(poolId), 0, "rent left undonated");
        assertEq(
            IERC20(Currency.unwrap(currency1)).balanceOf(address(hook)), _liveDeposits(), "held != deposits after settling"
        );
        assertEq(manager.balanceOf(address(hook), currency0.toId()), 0, "currency0 claims left after withdrawals");
        assertEq(manager.balanceOf(address(hook), currency1.toId()), 0, "currency1 claims left after withdrawals");
        vm.revertToState(snapshot);
    }

    /// @notice A run that never leased a range would pass every invariant vacuously; refuse that.
    function afterInvariant() public view {
        assertGt(handler.claims(), 0, "the run never leased a range");
        assertGt(handler.swaps(), 0, "the run never swapped");
    }
}
