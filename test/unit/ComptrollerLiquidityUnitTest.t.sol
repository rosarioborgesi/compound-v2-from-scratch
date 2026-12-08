// SPDX-License-Identifier: BSD-3-Clause
pragma solidity 0.8.35;

import {Test} from "forge-std/Test.sol";
import {ComptrollerLiquidity} from "../../src/ComptrollerLiquidity.sol";
import {SimplePriceOracle} from "../../src/SimplePriceOracle.sol";
import {CTokenInterface} from "../../src/interfaces/CTokenInterface.sol";

contract ComptrollerLiquidityHarness is ComptrollerLiquidity {
    function getHypotheticalAccountLiquidityForTest(
        address account,
        address cTokenModify,
        uint256 redeemTokens,
        uint256 borrowAmount
    ) external view returns (uint256, uint256, uint256) {
        return _getHypotheticalAccountLiquidityInternal(account, cTokenModify, redeemTokens, borrowAmount);
    }
}

contract ComptrollerLiquidityUnitTest is Test {
    ComptrollerLiquidityHarness comptroller;
    address borrower;
    address firstMarket;
    address secondMarket;

    function setUp() public {
        comptroller = new ComptrollerLiquidityHarness();
        borrower = makeAddr("borrower");
        firstMarket = makeAddr("firstMarket");
        secondMarket = makeAddr("secondMarket");

        SimplePriceOracle oracle = new SimplePriceOracle();
        comptroller._setOracle(oracle);

        // Configuring the 2 markets and mocking borrower's position

        // 100 cTokens at an exchange rate of 2, worth $3 per underlying at a 50% collateral factor.
        oracle.setUnderlyingPrice(firstMarket, 3e18);
        comptroller._supportMarket(firstMarket);
        comptroller._setCollateralFactor(firstMarket, 0.5e18);
        
        // getAccountSnapshot returns errorCode, cTokenBalance, borrowBalance, exchangeRate

        vm.mockCall(
            firstMarket,
            abi.encodeCall(CTokenInterface.getAccountSnapshot, (borrower)),
            //errorCode = 0, cTokenBalance = 100e18, borrowBalance = 10e18, exchangeRate = 2e18
            abi.encode(0, 100e18, 10e18, 2e18)
        );

        // 50 cTokens at an exchange rate of 1, worth $2 per underlying at an 80% collateral factor.
        oracle.setUnderlyingPrice(secondMarket, 2e18);
        comptroller._supportMarket(secondMarket);
        comptroller._setCollateralFactor(secondMarket, 0.8e18);
        vm.mockCall(
            secondMarket,
            abi.encodeCall(CTokenInterface.getAccountSnapshot, (borrower)),
            //errorCode = 0, cTokenBalance = 50e18, borrowBalance = 100e18, exchangeRate = 1e18
            abi.encode(0, 50e18, 100e18, 1e18)
        );

        address[] memory markets = new address[](2);
        markets[0] = firstMarket;
        markets[1] = secondMarket;

        vm.prank(borrower);
        comptroller.enterMarkets(markets);
    }

    // Total Collateral = sum over all entered markets of:
    //    cTokenBalance * exchangeRate * oraclePrice * collateralFactor

    // Total Borrows = sum over all entered markets of:
    //    borrowBalance * oraclePrice

    // Market	Adjusted collateral	                    Existing debt
    // First	100 cTokens × 2 × $3 × 50% = $300	    10 underlying × $3 = $30
    // Second	50 cTokens × 1 × $2 × 80% = $80	        100 underlying × $2 = $200
    // Total	$380	                                $230

    /////////////////////////////////////////////////////////////
    //         _getHypotheticalAccountLiquidityInternal        //
    /////////////////////////////////////////////////////////////
    function test_GetAccountLiquiditySumsCollateralAndDebtAcrossEnteredMarkets() public view {
        (uint256 errorCode, uint256 liquidity, uint256 shortfall) = comptroller.getAccountLiquidity(borrower);

        // available liquidity = sum adjusted collateral - sum existing debt 
        // $300 + $80 - $30 - $200 = $150 -> the user starts with excess collateral
        assertEq(errorCode, 0);
        assertEq(liquidity, 150e18);
        assertEq(shortfall, 0);
    }

    function test_HypotheticalRedemptionReducesLiquidityByAdjustedCollateralValue() public view {
        (uint256 errorCode, uint256 liquidity, uint256 shortfall) =
            comptroller.getHypotheticalAccountLiquidityForTest(borrower, firstMarket, 20e18, 0);

        // collateral adjusted = cTokenBalance * exchangeRate * oraclePrice * collateralFactor
        // Redeeming 20 cTokens removes 20 * 2 * $3 * 50% = $60 of adjusted collateral.

        // starting liquidity - redeemed liquidity = $150 - $60 = $90 -> the user still has excess collateral
        assertEq(errorCode, 0);
        assertEq(liquidity, 90e18);
        assertEq(shortfall, 0);
    }

    function test_HypotheticalBorrowReportsShortfallWhenDebtExceedsCollateral() public view {
        (uint256 errorCode, uint256 liquidity, uint256 shortfall) =
            comptroller.getHypotheticalAccountLiquidityForTest(borrower, firstMarket, 0, 60e18);

        // debt = borrowBalance * oraclePrice
        // Borrowing 60 underlying at $3 adds $180 of debt against $150 of starting liquidity.

        // starting liquidity - new debt = $150 - $180 = $30 shortfall (debt exceeds collateral)
        assertEq(errorCode, 0);
        assertEq(liquidity, 0);
        assertEq(shortfall, 30e18);
    }
}
