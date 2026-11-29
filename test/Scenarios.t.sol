// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {console2} from "forge-std/console2.sol";
import {AlphaLedgerFixture} from "./utils/AlphaLedgerFixture.sol";

contract ScenariosTest is AlphaLedgerFixture {
    // In a falling market almost every LP loses to HODL, so a HODL benchmark calls a good curator bad.
    // AlphaLedger compares the decision against not making it, and gets the verdict right.
    function test_bearMarket_hodlBenchmarkMisjudgesSkill() public {
        hook.deposit(10e18, 10e18);

        // curator anticipates the drop and shifts the range down
        vm.prank(curator);
        hook.rebalance(-2400, 600);

        // price falls ~18% with trading along the way
        int24[5] memory steps = [int24(-400), -800, -1200, -1600, -2000];
        for (uint256 i; i < steps.length; i++) {
            _swapToTick(steps[i]);
            _oscillate(3, 0.1e18);
        }

        uint256 vault = _vaultValue();
        uint256 hodl = _valueAtPool(10e18, 10e18);
        int256 hodlScore = int256(vault) - int256(hodl);

        _nextBlock();
        vm.prank(curator);
        hook.rebalance(-2400, -1200);
        int256 alpha = hook.cumulativeAlpha();

        console2.log("vault value      ", vault);
        console2.log("hodl value       ", hodl);
        console2.log("HODL benchmark   ", hodlScore);
        console2.log("AlphaLedger alpha", alpha);

        assertLt(hodlScore, 0, "HODL benchmark says the curator failed");
        assertGt(alpha, 0, "AlphaLedger shows the decision added value");
        assertGt(hook.sharesOf(curator), 0, "and pays the curator for it");
    }

    // A curator who does nothing gets no credit, however the market moves.
    function test_passiveCuratorEarnsNothing() public {
        hook.deposit(10e18, 10e18);
        _swapToTick(-300);
        _oscillate(5, 0.2e18);
        _nextBlock();
        hook.deposit(1e18, 1e18);

        assertLt(hook.lastAlpha() < 0 ? -hook.lastAlpha() : hook.lastAlpha(), 1e12, "measured as ~0");
        assertEq(hook.cumulativeAlpha(), 0, "no decision, no credit");
        assertEq(hook.sharesOf(curator), 0, "no decision, no fee");
    }
}
