// SPDX-License-Identifier: BSD-3-Clause
pragma solidity 0.8.35;

import {Test} from "forge-std/Test.sol";
import {CTokenLiquidate} from "../../src/CTokenLiquidate.sol";
import {CTokenInterface} from "../../src/interfaces/CTokenInterface.sol";
import {IComptroller} from "../../src/interfaces/IComptroller.sol";
import {IInterestRateModel} from "../../src/interfaces/IInterestRateModel.sol";

contract CTokenLiquidateHarness is CTokenLiquidate {
    uint256 public cashBalance;
    mapping(address => uint256) public underlyingBalanceOf;

    constructor(IComptroller comptroller_, IInterestRateModel model, address borrower, address liquidator) {
        comptroller = comptroller_;
        interestRateModel = model;
        accrualBlockNumber = block.number;
        borrowIndex = 1e18;
        cashBalance = 148e18;
        totalBorrows = 50e18;
        totalSupply = 100e18;
        accountBorrows[borrower] = BorrowSnapshot({principal: 50e18, interestIndex: 1e18});
        accountTokens[borrower] = 100e18;
        underlyingBalanceOf[liquidator] = 30e18;
    }

    function liquidateBorrowInternalForTest(address borrower, uint256 repayAmount, CTokenInterface collateral)
        external
    {
        liquidateBorrowInternal(borrower, repayAmount, collateral);
    }

    function getCashPrior() internal view override returns (uint256) {
        return cashBalance;
    }

    function doTransferIn(address from, uint256 amount) internal override returns (uint256) {
        underlyingBalanceOf[from] -= amount;
        cashBalance += amount;
        return amount;
    }

    function doTransferOut(address to, uint256 amount) internal override {
        cashBalance -= amount;
        underlyingBalanceOf[to] += amount;
    }
}

contract CTokenLiquidateUnitTest is Test {
    address borrower;
    address liquidator;
    address comptroller;
    CTokenLiquidateHarness market;
    address marketAddress;

    function setUp() public {
        borrower = makeAddr("borrower");
        liquidator = makeAddr("liquidator");
        comptroller = makeAddr("comptroller");

        address model = makeAddr("interestRateModel");
        market = new CTokenLiquidateHarness(IComptroller(comptroller), IInterestRateModel(model), borrower, liquidator);
        marketAddress = address(market);

        vm.mockCall(
            // The mock returns 4e12 as the per-block rate. So that represents 0.0004% per block.
            model,
            abi.encodeCall(IInterestRateModel.getBorrowRate, (148e18, 50e18, 0)),
            abi.encode(uint256(4e12))
        );
    }

    ////////////////////////////////////////////
    //         liquidateBorrowInternal        //
    ////////////////////////////////////////////
    // Checks that liquidateBorrowInternal accrues interest before repaying debt and seizing collateral.
    function test_LiquidateBorrowInternalAccruesInterestAndSeizesCollateral() public {
        // The setup creates one market that serves as both the borrowed market and the collateral market
        // The test starts with:
        // - Market cash: 148 underlying tokens
        // - Total outstanding debt: 50 underlying tokens, all owned by the borrower
        // - Collateral tokens: 100, all held by the borrower
        // - Liquidator's balance: 30 underlying tokens and 0 cTokens
        // - Protcol reserves: 0
        // - Borrow Index: 1.0
        // - Exchange rate: 1.98 underlying per cToken, from (148 + 50) / 100
        // - Borrow rate:  0.0004% per block

        // After 10,000 blocks at the mocked rate, 4% interest raises the debt from 50 to 52,
        // and the borrow index from 1.00 to 1.04
        uint256 liquidationBlock = market.accrualBlockNumber() + 10_000;
        vm.roll(liquidationBlock);

        uint256 repayAmount = 20e18;
        // With an 8% incentive, repaying 20 underlying yields collateral worth 21.6 underlying. (20 × 1.08 = 21.6)
        // At the accrued exchange rate of 2 underlying per cToken, 21.6 / 2 = 10.8 cTokens are seized.
        uint256 seizeTokens = 10.8e18;

        _mockLiquidationComptrollerCalls(repayAmount, seizeTokens);

        // The liquidator repays 20 underlying tokens.
        vm.prank(liquidator);
        market.liquidateBorrowInternalForTest(borrower, repayAmount, CTokenInterface(marketAddress));

        (, uint256 borrowerCollateral, uint256 borrowerDebt, uint256 exchangeRate) = market.getAccountSnapshot(borrower);
        (, uint256 liquidatorCollateral,,) = market.getAccountSnapshot(liquidator);
        assertEq(market.accrualBlockNumber(), liquidationBlock);

        // The borrow index rose from 1.00 to 1.04 after 4% interest.
        assertEq(market.borrowIndex(), 1.04e18);

        // The borrower owed 50 × 1.04 = 52 after interest. 
        // The repayment reduced that to 52 − 20 = 32
        assertEq(borrowerDebt, 32e18);

        // The borrower accounts for all outstanding debt in the test market, 
        // so total borrows also end at 32.
        assertEq(market.totalBorrows(), 32e18);
        // The market received all 20 underlying tokens, increasing cash from 148 to 168.
        assertEq(market.cashBalance(), 168e18);
        // The liquidator paid 20 underlying tokens from a starting balance of 30,
        // so he ended up with 10 tokens
        assertEq(market.underlyingBalanceOf(liquidator), 10e18);

        // The borrower started with 100 cTokens and lost the 10.8 cTokens
        assertEq(borrowerCollateral, 89.2e18);

        // The seized collateral is 10.8 cTokens
        // The protocol’s 2.8% share is 10.8 × 0.028 = 0.3024 cTokens.
        // The liquidator gets the remaining 10.8 − 0.3024 = 10.4976.
        assertEq(liquidatorCollateral, 10.4976e18);
        // Burning the protocol’s 0.3024 cTokens reduces supply from 100 to 99.6976.
        assertEq(market.totalSupply(), 99.6976e18);
        // The burned cTokens are worth 0.3024 × 2 = 0.6048 underlying at the exchange rate. The protocol records that value as reserves.
        assertEq(market.totalReserves(), 0.6048e18);
        // After the seizure, each cToken is still worth 2 underlying
        assertEq(exchangeRate, 2e18);
    }

    function _mockLiquidationComptrollerCalls(uint256 repayAmount, uint256 seizeTokens) private {
        vm.mockCall(
            comptroller,
            abi.encodeCall(
                IComptroller.liquidateBorrowAllowed, (marketAddress, marketAddress, liquidator, borrower, repayAmount)
            ),
            abi.encode(uint256(0))
        );
        vm.mockCall(
            comptroller,
            abi.encodeCall(IComptroller.repayBorrowAllowed, (marketAddress, liquidator, borrower, repayAmount)),
            abi.encode(uint256(0))
        );
        vm.mockCall(
            comptroller,
            abi.encodeCall(IComptroller.liquidateCalculateSeizeTokens, (marketAddress, marketAddress, repayAmount)),
            abi.encode(uint256(0), seizeTokens)
        );
        vm.mockCall(
            comptroller,
            abi.encodeCall(
                IComptroller.seizeAllowed, (marketAddress, marketAddress, liquidator, borrower, seizeTokens)
            ),
            abi.encode(uint256(0))
        );
    }
}
