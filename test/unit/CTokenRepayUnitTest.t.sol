// SPDX-License-Identifier: BSD-3-Clause
pragma solidity 0.8.35;

import {Test} from "forge-std/Test.sol";
import {CTokenRepay} from "../../src/CTokenRepay.sol";
import {IComptroller} from "../../src/interfaces/IComptroller.sol";
import {IInterestRateModel} from "../../src/interfaces/IInterestRateModel.sol";

contract CTokenRepayHarness is CTokenRepay {
    uint256 public cashBalance;
    mapping(address => uint256) public underlyingBalanceOf;

    constructor(IComptroller comptroller_, IInterestRateModel model, address borrower, address payer) {
        comptroller = comptroller_;
        interestRateModel = model;
        accrualBlockNumber = block.number;
        borrowIndex = 1e18;
        cashBalance = 100e18;
        totalBorrows = 100e18;
        accountBorrows[borrower] = BorrowSnapshot({principal: 50e18, interestIndex: 1e18});
        underlyingBalanceOf[borrower] = 60e18;
        underlyingBalanceOf[payer] = 60e18;
        _notEntered = true;
    }

    function repayBorrowInternalForTest(uint256 repayAmount) external {
        repayBorrowInternal(repayAmount);
    }

    function repayBorrowBehalfInternalForTest(address borrower, uint256 repayAmount) external {
        repayBorrowBehalfInternal(borrower, repayAmount);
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

contract CTokenRepayUnitTest is Test {
    CTokenRepayHarness private market;
    address private borrower;
    address private payer;
    address private comptroller;
    uint256 private repayBlock;

    function setUp() public {
        borrower = makeAddr("borrower");
        payer = makeAddr("payer");
        comptroller = makeAddr("comptroller");
        IInterestRateModel model = IInterestRateModel(makeAddr("interestRateModel"));
        market = new CTokenRepayHarness(IComptroller(comptroller), model, borrower, payer);

        // Four percent interest increases the borrower's debt to 52 and total borrows to 104.
        repayBlock = market.accrualBlockNumber() + 10_000;
        vm.roll(repayBlock);
        vm.mockCall(
            address(model),
            // The mocked rate of 0.000004 per block gives 4% simple interest over 10,000 blocks.
            abi.encodeCall(IInterestRateModel.getBorrowRate, (100e18, 100e18, 0)),
            abi.encode(uint256(4e12))
        );
    }

    ////////////////////////////////////////
    //         repayBorrowInternal        //
    ////////////////////////////////////////
    // Verifies that a borrower can repay part of his own debt
    function test_RepayBorrowInternalPartiallyRepaysAccruedDebt() public {
        // Test Set Up
        // The test starts with 100 underlying tokens in cash
        // and 100 outstanding in loans
        // The borrower owes 50 of those 100 recorded at a borrow index of 1.00
        // The borrower starts with an underlying token balance of 60
        uint256 repayAmount = 10e18;
        expectRepayAllowed(borrower, repayAmount);

        vm.prank(borrower);
        // The borrower is both the payer and the account whose debt is reduced

        // The market borrow index rises from 1e18 to 1.04e18, 
        // so the borrower’s debt becomes 50 × 1.04 = 52 
        // and total market debt becomes 100 × 1.04 = 104

        // The borrower is transferring 10 underlying tokens to the market
        market.repayBorrowInternalForTest(repayAmount);

        (uint256 principal, uint256 interestIndex) = market.borrowSnapshot(borrower);
        // Accruing 4% interest increases the borrower's debt from 50 to 52 tokens.
        // Repaying 10 tokens brings the recorded principal to 42.
        assertEq(principal, 42e18);
        // Accruing 4% interest raises the borrow index from 1.0 to 1.04.
        assertEq(interestIndex, 1.04e18);
        assertEq(market.accrualBlockNumber(), repayBlock);

        // Accruing 4% interest increases the market's total borrows from 100 to 104 tokens.
        // The 10-token repayment brings the total to 94 tokens.
        assertEq(market.totalBorrows(), 94e18);
        // The cash balance increase from 100 to 110
        assertEq(market.cashBalance(), 110e18);
        // Borrower's underlying token balance = 60 - 10 = 50
        assertEq(market.underlyingBalanceOf(borrower), 50e18);
    }
 
    //////////////////////////////////////////////
    //         repayBorrowBehalfInternal        //
    //////////////////////////////////////////////

    // Verifies that a third party can pay off a borrower’s entire debt, including interest.
    function test_RepayBorrowBehalfInternalFullyRepaysAccruedDebt() public {
        // Test Set Up
        // The test starts with 100 underlying tokens in cash
        // and 100 outstanding in loans
        // The borrower owes 50 of those 100 recorded at a borrow index of 1.00
        // The borrower starts with an underlying token balance of 60
        // The payer starts with an underlying token balance of 60

        uint256 repayAll = type(uint256).max;
        expectRepayAllowed(payer, repayAll);

        // The market borrow index rises from 1e18 to 1.04e18, 
        // so the borrower’s debt becomes 50 × 1.04 = 52 
        // and total market debt becomes 100 × 1.04 = 104

        // payer wants to repay all of borrower's debt, including accrued interest that
        // amounts to 52 tokens.
        vm.prank(payer);
        market.repayBorrowBehalfInternalForTest(borrower, repayAll);

        (uint256 principal, uint256 interestIndex) = market.borrowSnapshot(borrower);
        // Borrower's remaining debt = 52 - 52 = 0
        assertEq(principal, 0);
        // Interest rate has grown from 1 to 1.04 at 4%
        assertEq(interestIndex, 1.04e18);
        assertEq(market.accrualBlockNumber(), repayBlock);
        assertEq(market.totalBorrows(), 52e18); // 104 - 52 = 52
        assertEq(market.cashBalance(), 152e18); // 100 + 52
        assertEq(market.underlyingBalanceOf(payer), 8e18); // 60 - 52 = 8
        assertEq(market.underlyingBalanceOf(borrower), 60e18); // unchanged
    }

    function expectRepayAllowed(address caller, uint256 repayAmount) private {
        bytes memory repayAllowedCall =
            abi.encodeCall(IComptroller.repayBorrowAllowed, (address(market), caller, borrower, repayAmount));
        vm.mockCall(comptroller, repayAllowedCall, abi.encode(uint256(0)));
    }
}
