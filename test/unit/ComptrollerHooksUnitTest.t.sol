// SPDX-License-Identifier: BSD-3-Clause
pragma solidity 0.8.35;

import {Test} from "forge-std/Test.sol";
import {ComptrollerHooks} from "../../src/ComptrollerHooks.sol";
import {SimplePriceOracle} from "../../src/SimplePriceOracle.sol";
import {CTokenInterface} from "../../src/interfaces/CTokenInterface.sol";

contract ComptrollerHooksUnitTest is Test {
    ComptrollerHooks comptroller;
    address cToken;
    address minter;
    address redeemer;
    address borrower;
    address liquidator;
    address recipient;
    SimplePriceOracle oracle;

    function setUp() public {
        comptroller = new ComptrollerHooks();
        cToken = makeAddr("cToken");
        minter = makeAddr("minter");
        redeemer = makeAddr("redeemer");
        borrower = makeAddr("borrower");
        liquidator = makeAddr("liquidator");
        recipient = makeAddr("recipient");

        oracle = new SimplePriceOracle();
        comptroller._setOracle(oracle);
    }

    ////////////////////////////////
    //         mintAllowed        //
    ////////////////////////////////
    function test_MintAllowedRevertsForUnlistedMarket() public {
        vm.expectRevert("Comptroller: market not listed");
        vm.prank(cToken);
        comptroller.mintAllowed(cToken, minter, 100e18);
    }

    function test_MintAllowedSucceedsForListedMarketWithoutMembership() public {
        comptroller._supportMarket(cToken);

        vm.prank(cToken);
        assertEq(comptroller.mintAllowed(cToken, minter, 100e18), 0);
    }

    //////////////////////////////////
    //         redeemAllowed        //
    //////////////////////////////////

    // redeemAllowed Returns 0 when the user hasn’t entered the listed market
    function test_RedeemAllowedReturnsZeroWhenRedeemerHasNotEnteredMarket() public {
        comptroller._supportMarket(cToken);

        vm.prank(cToken);
        assertEq(comptroller.redeemAllowed(cToken, redeemer, 10e18), 0);
    }

    // redeemAllowed rejects a withdrawal that would make a healthy position undercollateralized.
    function test_RedeemAllowedRevertsWhenRedemptionCreatesShortfall() public {
        // 1. Set up the position
        // The helper has the redeemer enter the market and mocks a balance of 100 cTokens and 40 units of debt. 
        // At a 1:1 exchange rate, an oracle price of 1, and a 50% collateral factor, 
        // those cTokens provide 50 units of adjusted collateral.
        _enterMarketWithPosition(cToken, redeemer, 40e18);

        // 2. Verify the starting liquidity.
        // The test asserts that the account has 50 − 40 = 10 units of available liquidity.
        (, uint256 liquidity,) = comptroller.getAccountLiquidity(redeemer);
        assertEq(liquidity, 10e18);

        // 3. Check the proposed redemption.
        // Redeeming 30 cTokens would remove 30 × 50% = 15 units of adjusted collateral. 
        // That leaves 35 against 40 of debt, creating a shortfall of 5.
        vm.expectRevert("Comptroller: insufficient liquidity after redeem");
        vm.prank(cToken);
        comptroller.redeemAllowed(cToken, redeemer, 30e18);
    }

    // redeemAllowed approves a redemption when the user’s remaining collateral still covers their debt.
    function test_RedeemAllowedReturnsZeroWhenRedemptionLeavesSufficientCollateral() public {
        // Creates a position with 50 adjusted collateral and 40 debt -> liquidity = 10
        _enterMarketWithPosition(cToken, redeemer, 40e18);

        // Redeeming 10 cTokens would remove 10 x 50% = 5 units of adjusted collateral
        // That leaves 45 units of collateral against 40 units of debt, so the account would still have 5 units of liquidity.
        vm.prank(cToken);
        assertEq(comptroller.redeemAllowed(cToken, redeemer, 10e18), 0);
    }

    //////////////////////////////////
    //         borrowAllowed        //
    //////////////////////////////////

    // Checks that borrowAllowed rejects a new borrow that would make a healthy account undercollateralized.
    function test_BorrowAllowedRevertsWhenBorrowCreatesShortfall() public {
        // Creates a position with 50 adjusted collateral and 40 debt -> liquidity = 10
        _enterMarketWithPosition(cToken, borrower, 40e18);

        (, uint256 liquidity, uint256 shortfall) = comptroller.getAccountLiquidity(borrower);
        assertEq(liquidity, 10e18);
        assertEq(shortfall, 0);

        // Borrowing 15 more units of debt raises the debt to 55 against 50 of adjusted collateral, 
        // creating a shortfall of 5
        vm.expectRevert("Comptroller: insufficient collateral for borrow");
        vm.prank(cToken);
        comptroller.borrowAllowed(cToken, borrower, 15e18);
    }

    function test_BorrowAllowedReturnsZeroWhenBorrowLeavesSufficientCollateral() public {
       // Creates a position with 50 adjusted collateral and 40 debt -> liquidity = 10
        _enterMarketWithPosition(cToken, borrower, 40e18);

        // Borrowing 5 raises the debt to 45 against 50 of adjusted collateral -> no shortfall
        vm.prank(cToken);
        assertEq(comptroller.borrowAllowed(cToken, borrower, 5e18), 0);
    }

    ///////////////////////////////////////
    //         repayBorrowAllowed        //
    ///////////////////////////////////////

    function test_RepayBorrowAllowedReturnsZeroForListedMarket() public {
        comptroller._supportMarket(cToken);

        vm.prank(cToken);
        assertEq(comptroller.repayBorrowAllowed(cToken, borrower, borrower, 5e18), 0);
    }

    ///////////////////////////////////////////
    //         liquidateBorrowAllowed        //
    ///////////////////////////////////////////

    // Verifies that liquidateBorrowAllowed reverts when there is no shortfall on the position
    function test_LiquidateBorrowAllowedRevertsWhenBorrowerHasNoShortfall() public {
        // Creates a position with 50 adjusted collateral and 40 debt -> liquidity = 10
        _enterMarketWithPosition(cToken, borrower, 40e18);
        comptroller._setCloseFactor(0.5e18);

        // cannot liquidate a position that doesn't have a shortfall (liquidity = 10)
        vm.expectRevert("Comptroller: borrower is not underwater");
        vm.prank(cToken);
        comptroller.liquidateBorrowAllowed(cToken, cToken, liquidator, borrower, 20e18);
    }

    // checks that the Comptroller approves a liquidation when the borrower has a shortfall 
    // and the proposed repayment is exactly the maximum allowed.
    function test_LiquidateBorrowAllowedReturnsZeroForShortfallAtCloseFactorLimit() public {
        // With 60 units of debt and 50 of adjusted collateral, the borrower has a shortfall of 10.
        _enterMarketWithPosition(cToken, borrower, 60e18);

        comptroller._setCloseFactor(0.5e18);

        // The test sets the close factor to 50%. 
        // Applied to 60 units of debt, that allows the liquidator to repay up to 30 units.
        vm.prank(cToken);
        assertEq(comptroller.liquidateBorrowAllowed(cToken, cToken, liquidator, borrower, 30e18), 0);
    }

    ////////////////////////////////////
    //         transferAllowed        //
    ////////////////////////////////////

    function test_TransferAllowedRevertsWhenTransferCreatesShortfall() public {
        // With 40 units of debt and 50 of adjusted collateral, the borrower has 10 units of liquidity
        _enterMarketWithPosition(cToken, borrower, 40e18);

        // Transferring 30 cTokens would leave 35 units of adjusted collateral against 40 units of debt. -> 5 units of shortfall
        vm.expectRevert("Comptroller: insufficient liquidity after transfer");
        vm.prank(cToken);
        comptroller.transferAllowed(cToken, borrower, recipient, 30e18);
    }

    function test_TransferAllowedReturnsZeroWhenTransferLeavesSufficientCollateral() public {
        // With 40 units of debt and 50 of adjusted collateral, the borrower has 10 units of liquidity
        _enterMarketWithPosition(cToken, borrower, 40e18);

        // Transferring 10 cTokens would leave 45 units of adjusted collateral against 40 units of debt. -> 5 units of liquidity
        vm.prank(cToken);
        assertEq(comptroller.transferAllowed(cToken, borrower, recipient, 10e18), 0);
    }

    /////////////////////////////////////////////////
    //         liquidateCalculateSeizeTokens        //
    /////////////////////////////////////////////////

    function test_LiquidateCalculateSeizeTokensReturnsExpectedCollateralAmount() public {
        address cTokenCollateral = makeAddr("cTokenCollateral");
        oracle.setUnderlyingPrice(cToken, 3e18); // cTokenBorrowed price
        oracle.setUnderlyingPrice(cTokenCollateral, 4e18); // cTokenCollateral price
        comptroller._setLiquidationIncentive(1.1e18);

        // Each collateral cToken represents 0.5 units of underlying, worth $2.
        vm.mockCall(
            cTokenCollateral,
            abi.encodeCall(CTokenInterface.getAccountSnapshot, (address(0))),
            // exchange rate is 0.5 -> 50%
            abi.encode(0, 0, 0, 0.5e18)
        );

        // A 10-unit repayment is worth $30, or $33 with the 10% incentive.
        vm.prank(cToken);
        (uint256 err, uint256 seizeTokens) = comptroller.liquidateCalculateSeizeTokens(cToken, cTokenCollateral, 10e18);
        assertEq(err, 0);
        // seizeTokens = (repayAmount × liquidationIncentive × priceBorrowed)
        //              ÷ (priceCollateral × exchangeRate)

        //             = (10 × 1.10 × $3) ÷ ($4 × 0.5)
        //             = $33 ÷ $2 per cToken
        //             = 16.5 cTokens
        assertEq(seizeTokens, 16.5e18);
    }

    // Creates a position with 100 cTokens, 50 units of adjusted collateral, and borrowBalance debt.
    function _enterMarketWithPosition(address market, address account, uint256 borrowBalance) private {
        oracle.setUnderlyingPrice(market, 1e18); // The market price is $1
        
        comptroller._supportMarket(market);
        comptroller._setCollateralFactor(market, 0.5e18); // 50 %

        // At a 1:1 exchange rate and a 50% collateral factor, 100 cTokens provide 50 of adjusted collateral.
        vm.mockCall(
            market,
            abi.encodeCall(CTokenInterface.getAccountSnapshot, (account)),
            // It returns: success = 0, cToken balance = 100, debt = borrowBalance, exchange rate= 1:1
            abi.encode(0, 100e18, borrowBalance, 1e18)
        );

        address[] memory markets = new address[](1);
        markets[0] = market;
        vm.prank(account);
        // This makes the position count toward the account's liquidity.
        comptroller.enterMarkets(markets);
    }
}
