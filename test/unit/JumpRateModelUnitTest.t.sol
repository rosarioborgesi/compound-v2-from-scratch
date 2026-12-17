// SPDX-License-Identifier: BSD-3-Clause
pragma solidity 0.8.35;

import {Test} from "forge-std/Test.sol";
import {JumpRateModel} from "../../src/JumpRateModel.sol";

contract JumpRateModelUnitTest is Test {
    JumpRateModel internal model;

    function setUp() public {
        // The annual rates convert exactly to 10e9, 40e9, and 400e9 per block.
        model = new JumpRateModel({
            baseRatePerYear: 0.02628e18, multiplierPerYear: 0.10512e18, jumpMultiplierPerYear: 1.0512e18, kink_: 0.8e18
        });
    }

    /////////////////////////////////////////
    //            utilizationRate          //
    /////////////////////////////////////////
    function test_UtilizationRateAccountsForReserves() public view {
        uint256 cash = 18e18; // The market holds 18 tokens
        uint256 borrows = 83e18; // Borrowers owe 83 tokens
        uint256 reserves = 1e18; // Protcol reserves is 1 token

        // utilization = borrows / (cash + borrows - reserves)
        // utilization is 83 / (18 + 83 - 1) = 83%.
        assertEq(model.utilizationRate(cash, borrows, reserves), 0.83e18);
    }

    ///////////////////////////////////////
    //            getBorrowRate          //
    ///////////////////////////////////////
    function test_GetBorrowRateBelowKink() public view {
        uint256 cash = 26e18;
        uint256 borrows = 75e18;
        uint256 reserves = 1e18;

        // base rate = 10e9 per block -> 2.628 %
        // multiplier = 40e9 per block -> 10.512 %
        // utiliziation = 0.75 (75%)

        // borrow rate = base rate + multiplier × utilization
        //             = 10e9 + 40e9 * 0.75 = 40e9.
        assertEq(model.getBorrowRate(cash, borrows, reserves), 40e9); // 0.00000004 per block.
        // borrow rate x 2,628,000 × 100% = 0.00000004 x 2,628,000 × 100% = 10.512%
    }

    function test_GetBorrowRateAboveKink() public view {
        uint256 cash = 11e18;
        uint256 borrows = 90e18;
        uint256 reserves = 1e18;

        // baseRate = 10e9 per block -> 2.628 %
        // multiplier = 40e9 per block -> 10.512 %
        // kink = 0.80 (80%)
        // jumpMultiplier = 400e9 per block -> 105.12 %
        // utilization = 0.90 (90%)

        // borrow rate = baseRate + multiplier * kink + jumpMultiplier * (utilization - kink)
        //             = 10e9 + 40e9 * 0.80 + 400e9 * 0.10 = 82e9 per block
        assertEq(model.getBorrowRate(cash, borrows, reserves), 82e9); // 0.000000082 × 2,628,000 × 100% = 21.5496 %
    }

    ///////////////////////////////////////
    //            getSupplyRate          //
    ///////////////////////////////////////
    function test_GetSupplyRateAppliesReserveFactorAndUtilization() public view {
        uint256 cash = 11e18;
        uint256 borrows = 90e18;
        uint256 reserves = 1e18;
        uint256 reserveFactor = 0.2e18;

        // borrow rate = 82e9 per block -> 21.5496 %
        // reserveFactor = 0.2 (20%)
        // utilizationRate = 0.9 (90%)

        // supplyRate = borrowRate * (1 - reserveFactor) * utilizationRate
        //            = 82e9 * (1 - 0.20) * 0.90 = 59.04e9 per block. 
        assertEq(model.getSupplyRate(cash, borrows, reserves, reserveFactor), 59.04e9); // 0.00000005904 × 2,628,000 × 100% = 15.515712%
    }
}
