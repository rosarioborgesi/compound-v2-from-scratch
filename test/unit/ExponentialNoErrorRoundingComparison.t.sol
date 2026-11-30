// SPDX-License-Identifier: BSD-3-Clause
pragma solidity 0.8.35;

import {Test} from "forge-std/Test.sol";
import {ExponentialNoError} from "../../src/ExponentialNoError.sol";

contract ExponentialNoErrorRoundingComparisonTest is Test, ExponentialNoError {
    // This compare the mul_(Exp memory a, Exp memory b) implementation of Zealynx vs original Compound V2
    // Tests mul_(Exp memory a, Exp memory b) against Compound V2's formula.
    function test_MulExpByExp_CompoundTruncatesAndRebuildRounds() public {
        Exp memory smallestExp = Exp({mantissa: 1});
        Exp memory oneAndAHalf = Exp({mantissa: 1.5e18});

        // The exact product is 1.5 mantissa units.
        uint256 compoundMantissa = (smallestExp.mantissa * oneAndAHalf.mantissa) / 1e18; // Original Compound V2
        uint256 rebuildMantissa = mul_(smallestExp, oneAndAHalf).mantissa; // Zealynx

        assertEq(compoundMantissa, 1); // original
        assertEq(rebuildMantissa, 2); // rebuild
    }
}
