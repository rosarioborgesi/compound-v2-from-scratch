// SPDX-License-Identifier: BSD-3-Clause
pragma solidity 0.8.35;

import {Test} from "forge-std/Test.sol";
import {CTokenInterest} from "../../src/CTokenInterest.sol";
import {IInterestRateModel} from "../../src/interfaces/IInterestRateModel.sol";

contract CTokenInterestHarness is CTokenInterest {
    uint256 private cashBalance;

    function setMarketBalances(uint256 cash, uint256 borrows, uint256 reserves) external {
        cashBalance = cash;
        totalBorrows = borrows;
        totalReserves = reserves;
    }

    function setTotalSupply(uint256 supply) external {
        totalSupply = supply;
    }

    function setAccrualState(IInterestRateModel model, uint256 reserveFactor, uint256 lastAccrualBlock) external {
        interestRateModel = model;
        reserveFactorMantissa = reserveFactor;
        accrualBlockNumber = lastAccrualBlock;
    }

    function setBorrowIndex(uint256 index) external {
        borrowIndex = index;
    }

    function setBorrowSnapshot(address borrower, uint256 principal, uint256 interestIndex) external {
        accountBorrows[borrower] = BorrowSnapshot({principal: principal, interestIndex: interestIndex});
    }

    function exchangeRateStored() external view returns (uint256) {
        return exchangeRateStoredInternal();
    }

    function borrowBalanceStored(address borrower) external view returns (uint256) {
        return borrowBalanceStoredInternal(borrower);
    }

    function getCashPrior() internal view override returns (uint256) {
        return cashBalance;
    }
}

contract CTokenInterestUnitTest is Test {
    CTokenInterestHarness private market;

    function setUp() public {
        market = new CTokenInterestHarness();
    }

    ///////////////////////////////////////////////
    //         exchangeRateStoredInternal        //
    ///////////////////////////////////////////////
    function test_ExchangeRateStoredInternalUsesNetAssetsPerCToken() public {
        market.setMarketBalances(80e18, 50e18, 5e18);
        market.setTotalSupply(100e18);

        // exchangeRate = (totalCash + totalBorrows - totalReserves) / totalSupply
        // (80 + 50 - 5) / 100 = 1.25 underlying per cToken.
        assertEq(market.exchangeRateStored(), 1.25e18);
    }

    ///////////////////////////////////
    //         accrueInterest        //
    ///////////////////////////////////
    // checks that one call to accrueInterest() correctly records 100 blocks of interest across the lending market.
    function test_AccrueInterestUpdatesMarketAccounting() public {
        // The test starts with:
        // 1,000 tokens in cash
        // 500 tokens borrowed
        // 5 tokens in reserve
        uint256 cash = 1_000e18;
        uint256 borrows = 500e18;
        uint256 reserves = 5e18;
        IInterestRateModel model = IInterestRateModel(makeAddr("interestRateModel"));

        // Sets cash, borrows and reserves
        market.setMarketBalances(cash, borrows, reserves);
        // Sets the borrow index to 1.2
        market.setBorrowIndex(1.2e18);
        // Sets the interest model, reserveFactor to 0.2 and last accrual block to 900
        market.setAccrualState(model, 0.2e18, 900);

        // Moves to block 1,000
        vm.roll(1_000);

        // the calculation uses a known rate of 0.0002% per block.
        vm.mockCall(
            address(model),
            abi.encodeCall(IInterestRateModel.getBorrowRate, (cash, borrows, reserves)),
            abi.encode(uint256(2e12))
        );

        assertEq(market.accrueInterest(), 0); // No error

        // Borrow rate per block = 0.0002% = 0.000002

        // Blocks elapsed = current block − last accrual block
        //                = 1,000 − 900
        //                = 100

        // Simple interest factor = borrow rate per block × blocks elapsed
        //                        = 0.000002 × 100
        //                        = 0.0002 (0.02%)

        // Interest accumulated = prior total borrows × simple interest factor
        //                      = 500 × 0.0002
        //                      = 0.1 tokens

        // New total borrows = prior total borrows + interest accumulated
        //                   = 500 + 0.1
        //                   = 500.1 tokens
        assertEq(market.totalBorrows(), 500.1e18); // 500.1 -> The full 0.1 is added to what borrowers owe.

        // Interest added to reserves = interest accumulated × reserve factor
        //                            = 0.1 × 0.2 (20%)
        //                            = 0.02 token

        // New total reserves = old total reserves + interest added to reserves
        //                    = 5 + 0.02
        //                    = 5.02 tokens
        assertEq(market.totalReserves(), 5.02e18); // 5.02 -> The reserve factor allocates 20% of the 0.1 to reserves.

        // Increase in borrow index = prior borrow index × simple interest factor
        //                          = 1.2 × 0.0002
        //                          = 0.00024

        // New borrow index = old borrow index + increase
        //                  = 1.2 + 0.00024
        //                  = 1.20024
        assertEq(market.borrowIndex(), 1.20024e18); // 1.20024 -> The existing index of 1.2 grows by the same 0.02%
        assertEq(market.accrualBlockNumber(), 1_000); // 1,000 -> 	The market records the block it has accrued through.
    }

    ////////////////////////////////////////////////
    //         borrowBalanceStoredInternal        //
    ////////////////////////////////////////////////
    function test_BorrowBalanceStoredInternalScalesPrincipalByIndexRatio() public {
        address borrower = makeAddr("borrower");

        // Setting snapshot.principal = 100e18 and snapshot.interestIndex = 1.2e18
        market.setBorrowSnapshot(borrower, 100e18, 1.2e18);
        market.setBorrowIndex(1.5e18); // currentBorrowIndex

        // currentBorrow = snapshot.principal * currentBorrowIndex / snapshot.interestIndex

        // 100 underlying * (1.5 / 1.2) = 125 underlying owed.
        assertEq(market.borrowBalanceStored(borrower), 125e18);
    }
}
