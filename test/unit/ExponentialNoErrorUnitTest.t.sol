// SPDX-License-Identifier: BSD-3-Clause
pragma solidity 0.8.35;

import {Test} from "forge-std/Test.sol";
import {ExponentialNoError} from "../../src/ExponentialNoError.sol";

contract ExponentialNoErrorUnitTest is Test, ExponentialNoError {
    // Tests truncate(Exp memory exp).
    function test_TruncateDiscardsFractionalPart() public pure {
        Exp memory value = Exp({mantissa: 1.75e18});

        assertEq(truncate(value), 1);
    }

    // Tests mul_ScalarTruncate(Exp memory a, uint256 scalar).
    function test_MulScalarTruncateDiscardsFractionalProduct() public pure {
        Exp memory half = Exp({mantissa: 0.5e18});

        // 0.5 × 3 gives 1.5, which truncates to 1.
        assertEq(mul_ScalarTruncate(half, 3), 1);
    }

    // Tests mul_ScalarTruncateAddUInt(Exp memory a, uint256 scalar, uint256 addend).
    function test_MulScalarTruncateAddUIntAddsToTruncatedProduct() public pure {
        Exp memory half = Exp({mantissa: 0.5e18});

        // The product 1.5 truncates to 1 before adding 10.
        assertEq(mul_ScalarTruncateAddUInt(half, 3, 10), 11);
    }

    // Tests mul_(Exp memory a, Exp memory b).
    function test_MulExpByExpRoundsAtMantissaPrecision() public pure {
        Exp memory smallestExp = Exp({mantissa: 1});
        Exp memory oneAndAHalf = Exp({mantissa: 1.5e18});

        // The exact product is 1.5 mantissa units, which rounds to 2.
        assertEq(mul_(smallestExp, oneAndAHalf).mantissa, 2);
    }

    // Tests mul_(Exp memory a, uint256 b).
    function test_MulExpByUintReturnsScaledProduct() public pure {
        Exp memory half = Exp({mantissa: 0.5e18});

        // 0.5 x 3 = 1.5
        assertEq(mul_(half, 3).mantissa, 1.5e18);
    }

    // Tests mul_(uint256 a, Exp memory b).
    function test_MulUintByExpRoundsToNearestInteger() public pure {
        Exp memory half = Exp({mantissa: 0.5e18});

        // 3 × 0.5 gives 1.5, which rounds to 2.
        assertEq(mul_(3, half), 2);
    }

    // Tests mul_(uint256 a, uint256 b).
    function test_MulUintByUintReturnsIntegerProduct() public pure {
        assertEq(mul_(3, 4), 12);
    }

    // Tests div_(Exp memory a, Exp memory b).
    function test_DivExpByExpRoundsAtMantissaPrecision() public pure {
        Exp memory threeMantissaUnits = Exp({mantissa: 3});
        Exp memory two = Exp({mantissa: 2e18});

        // Dividing by 2 gives 1.5 mantissa units, which rounds to 2.
        assertEq(div_(threeMantissaUnits, two).mantissa, 2);
    }

    // Tests div_(Exp memory a, uint256 b).
    function test_DivExpByUintTruncatesAtMantissaPrecision() public pure {
        Exp memory threeMantissaUnits = Exp({mantissa: 3});

        // Dividing by the integer 2 truncates 1.5 mantissa units to 1.
        assertEq(div_(threeMantissaUnits, 2).mantissa, 1);
    }

    // Tests div_(uint256 a, Exp memory b).
    function test_DivUintByExpRoundsToNearestInteger() public pure {
        Exp memory two = Exp({mantissa: 2e18});

        // 3 / 2 gives 1.5, which rounds to 2.
        assertEq(div_(3, two), 2);
    }

    // Tests add_(Exp memory a, Exp memory b).
    function test_AddExpAddsMantissas() public pure {
        Exp memory oneAndAQuarter = Exp({mantissa: 1.25e18});
        Exp memory half = Exp({mantissa: 0.5e18});

        // 1.25 + 0.5 = 1.75
        assertEq(add_(oneAndAQuarter, half).mantissa, 1.75e18);
    }

    // Tests sub_(Exp memory a, Exp memory b).
    function test_SubExpSubtractsMantissas() public pure {
        Exp memory oneAndAQuarter = Exp({mantissa: 1.25e18});
        Exp memory half = Exp({mantissa: 0.5e18});

        // 1.25 - 0.5 = 0.75
        assertEq(sub_(oneAndAQuarter, half).mantissa, 0.75e18);
    }

    // Tests lessThanExp(Exp memory left, Exp memory right).
    function test_LessThanExpRequiresStrictlySmallerValue() public pure {
        Exp memory half = Exp({mantissa: 0.5e18});
        Exp memory one = Exp({mantissa: 1e18});

        assertTrue(lessThanExp(half, one));
        assertFalse(lessThanExp(half, half));
    }

    // Tests lessThanOrEqualExp(Exp memory left, Exp memory right).
    function test_LessThanOrEqualExpAcceptsEqualValues() public pure {
        Exp memory half = Exp({mantissa: 0.5e18});

        assertTrue(lessThanOrEqualExp(half, half));
    }

    // Tests greaterThanExp(Exp memory left, Exp memory right).
    function test_GreaterThanExpRequiresStrictlyLargerValue() public pure {
        Exp memory half = Exp({mantissa: 0.5e18});
        Exp memory one = Exp({mantissa: 1e18});

        assertTrue(greaterThanExp(one, half));
        assertFalse(greaterThanExp(one, one));
    }

    // Tests isZeroExp(Exp memory value).
    function test_IsZeroExpChecksExactMantissa() public pure {
        assertTrue(isZeroExp(Exp({mantissa: 0})));
        assertFalse(isZeroExp(Exp({mantissa: 1})));
    }
}
