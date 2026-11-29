// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";
import {AlphaLedgerFixture} from "./utils/AlphaLedgerFixture.sol";

contract FuzzTest is AlphaLedgerFixture {
    // whatever the trading, keeping the same range measures ~0 alpha
    function testFuzz_holdAlphaIsDust(uint256 rounds, uint256 amount, uint256 size) public {
        rounds = bound(rounds, 1, 8);
        amount = bound(amount, 1e15, 2e18);
        size = bound(size, 1e18, 100e18);
        hook.deposit(size, size);
        _oscillate(rounds, int256(amount));
        _nextBlock();
        hook.deposit(1e18, 1e18);

        int256 alpha = hook.lastAlpha();
        uint256 err = uint256(alpha < 0 ? -alpha : alpha);
        assertLe(err, size / 1e9, "error under one part per billion");
    }

    // depositing then withdrawing never creates value
    function testFuzz_roundTripNoFreeValue(uint256 a0, uint256 a1) public {
        a0 = bound(a0, 1e12, 1e23);
        a1 = bound(a1, 1e12, 1e23);
        hook.deposit(5e18, 5e18);

        vm.startPrank(alice);
        MockERC20(Currency.unwrap(currency0)).mint(alice, a0);
        MockERC20(Currency.unwrap(currency1)).mint(alice, a1);
        MockERC20(Currency.unwrap(currency0)).approve(address(hook), type(uint256).max);
        MockERC20(Currency.unwrap(currency1)).approve(address(hook), type(uint256).max);
        uint256 shares = hook.deposit(a0, a1);
        (uint256 out0, uint256 out1) = hook.withdraw(shares);
        vm.stopPrank();

        assertLe(_valueAtPool(out0, out1), _valueAtPool(a0, a1) + 1, "no free value");
        assertGe(_valueAtPool(out0, out1) * 1000, _valueAtPool(a0, a1) * 999, "keeps >= 99.9%");
    }

    // the curator's record is exactly the sum of its settled decisions
    function testFuzz_decisionsSumToCumulative(uint8 moves) public {
        moves = uint8(bound(moves, 1, 6));
        hook.deposit(10e18, 10e18);
        int256 sum;
        for (uint256 i; i < moves; i++) {
            int24 w = int24(int256(120 + 60 * i));
            vm.prank(curator);
            hook.rebalance(-w, w + int24(int256(i % 2)) * 60);
            if (i > 0) sum += hook.lastAlpha();
            _oscillate(2, 0.2e18);
            _nextBlock();
        }
        assertEq(hook.cumulativeAlpha(), sum);
        assertEq(hook.curatorDecisions(), moves - 1);
    }
}
