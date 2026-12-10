// SPDX-License-Identifier: BSD-3-Clause
pragma solidity 0.8.35;

import {Test} from "forge-std/Test.sol";
import {CTokenBorrow} from "../../src/CTokenBorrow.sol";
import {IComptroller} from "../../src/interfaces/IComptroller.sol";
import {IInterestRateModel} from "../../src/interfaces/IInterestRateModel.sol";

contract CTokenBorrowHarness is CTokenBorrow {
    uint256 public cashBalance;
    mapping(address => uint256) public underlyingBalanceOf;

    constructor(IComptroller comptroller_, IInterestRateModel model, address borrower) {
        comptroller = comptroller_;
        interestRateModel = model;
        accrualBlockNumber = block.number;
        borrowIndex = 1e18;
        cashBalance = 100e18;
        totalBorrows = 100e18;
        accountBorrows[borrower] = BorrowSnapshot({principal: 50e18, interestIndex: 1e18});
        _notEntered = true;
    }

    function borrowInternalForTest(uint256 borrowAmount) external {
        borrowInternal(borrowAmount);
    }

    function borrowSnapshot(address borrower) external view returns (uint256 principal, uint256 interestIndex) {
        BorrowSnapshot storage snapshot = accountBorrows[borrower];
        return (snapshot.principal, snapshot.interestIndex);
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

contract CTokenBorrowUnitTest is Test {
    address borrower;
    address comptroller;
    address model;
    CTokenBorrowHarness market;

    function setUp() public {
        borrower = makeAddr("borrower");
        comptroller = makeAddr("comptroller");
        model = makeAddr("interestRateModel");
        market =
            new CTokenBorrowHarness(IComptroller(comptroller), IInterestRateModel(model), borrower);
    }

    ///////////////////////////////////
    //         borrowInternal        //
    ///////////////////////////////////

    // checks that borrowInternal updates the borrower’s existing debt for interest 
    // before adding the new loan, then pays out the requested amount.
    function test_BorrowInternalAccruesInterestAndPaysBorrower() public {
        // Test Set Up
        // The test starts with 100 underlying tokens in cash
        // and 100 outstanding in loans
        // The borrower owes 50 of those 100 recorded at a borrow index of 1.00

        uint256 borrowAmount = 10e18;

        // The mocked rate of 0.000004 per block gives 4% simple interest over 10,000 blocks.
        // The borrower’s debt grows from 50 to 52, 
        // market-wide debt grows from 100 to 104, 
        // and the borrow index rises to 1.04.
        uint256 borrowBlock = market.accrualBlockNumber() + 10_000;
        vm.roll(borrowBlock);
        vm.mockCall(
            model, abi.encodeCall(IInterestRateModel.getBorrowRate, (100e18, 100e18, 0)), abi.encode(uint256(4e12))
        );

        // Mocks the borrowAllowed call to returns 0
        bytes memory borrowAllowedCall =
            abi.encodeCall(IComptroller.borrowAllowed, (address(market), borrower, borrowAmount));
        vm.mockCall(comptroller, borrowAllowedCall, abi.encode(uint256(0)));
        vm.expectCall(comptroller, borrowAllowedCall);

        // Borrows 10 more tokens
        vm.prank(borrower);
        market.borrowInternalForTest(borrowAmount);

        (uint256 principal, uint256 interestIndex) = market.borrowSnapshot(borrower);

        // Accruing 4% interest increases the borrower's debt from 50 to 52 tokens.
        // Borrowing 10 more tokens brings the recorded principal to 62.
        assertEq(principal, 62e18);
        assertEq(interestIndex, 1.04e18); // Accruing 4% interest raises the borrow index from 1.0 to 1.04.
        assertEq(market.accrualBlockNumber(), borrowBlock);

        // Accruing 4% interest increases the market's total borrows from 100 to 104 tokens.
        // The new 10-token borrow brings the total to 114 tokens.
        assertEq(market.totalBorrows(), 114e18);

        // 10 underlying tokens were transferred to the borrower
        assertEq(market.underlyingBalanceOf(borrower), borrowAmount);

        // Cash balance is 90 because 10 tokens were transferred to the borrower
        assertEq(market.cashBalance(), 90e18);
    }
}
