// SPDX-License-Identifier: BSD-3-Clause
pragma solidity 0.8.35;

import {Test} from "forge-std/Test.sol";
import {CTokenRedeem} from "../../src/CTokenRedeem.sol";
import {IComptroller} from "../../src/interfaces/IComptroller.sol";
import {IInterestRateModel} from "../../src/interfaces/IInterestRateModel.sol";

contract CTokenRedeemHarness is CTokenRedeem {
    uint256 public cashBalance;
    mapping(address => uint256) public underlyingBalanceOf;

    constructor(IComptroller comptroller_, IInterestRateModel model, address redeemer) {
        comptroller = comptroller_;
        interestRateModel = model;
        accrualBlockNumber = block.number;
        borrowIndex = 1e18;
        reserveFactorMantissa = 0.25e18;
        cashBalance = 100e18;
        totalBorrows = 100e18;
        totalSupply = 100e18;
        accountTokens[redeemer] = 100e18;
        _notEntered = true;
    }

    function redeemInternalForTest(uint256 redeemTokens) external {
        redeemInternal(redeemTokens);
    }

    function redeemUnderlyingInternalForTest(uint256 redeemAmount) external {
        redeemUnderlyingInternal(redeemAmount);
    }

    function balanceOf(address account) external view returns (uint256) {
        return accountTokens[account];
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

contract CTokenRedeemUnitTest is Test {
    CTokenRedeemHarness private market;
    address private redeemer;
    address private comptroller;
    uint256 private redeemBlock;

    function setUp() public {
        redeemer = makeAddr("redeemer");
        comptroller = makeAddr("comptroller");
        IInterestRateModel model = IInterestRateModel(makeAddr("interestRateModel"));
        market = new CTokenRedeemHarness(IComptroller(comptroller), model, redeemer);

        // Over 10,000 blocks, 0.000004 interest per block adds 4 underlying to borrows and 1 to reserves.
        // The exchange rate rises from (100 + 100) / 100 = 2 to (100 + 104 - 1) / 100 = 2.03.
        redeemBlock = market.accrualBlockNumber() + 10_000;
        vm.roll(redeemBlock);
        vm.mockCall(
            address(model),
            abi.encodeCall(IInterestRateModel.getBorrowRate, (100e18, 100e18, 0)),
            abi.encode(uint256(4e12))
        );
    }


    ///////////////////////////////////
    //         redeemInternal        //
    ///////////////////////////////////
    // Checks that redeeming 10 cTokens burns exactly 10 cTokens 
    // and pays out 20.3 underlying tokens at the exchange rate after interest accrues
    // The input is the cTokens
    function test_RedeemInternalBurnsSpecifiedCTokens() public {

        // The harness starts with 100 underlying in cash, 
        // - 100 underlying in outstanding borrows, 
        // - zero reserves, 
        // - 100 cTokens, all held by the redeemer. 
        
        // vm.roll advances the block number by 10,000. 
        // At the mocked borrow rate of 0.000004 per block, 
        // accrual adds 4 underlying to borrows and allocates 1 underlying to reserves. 
        //The exchange rate rises from 2.00 to (100 + 104 − 1) / 100 = 2.03 underlying per cToken.

        uint256 redeemTokens = 10e18;
        // 10 cTokens x 2.03 underlying per cToken = 20.3 underlying paid out.
        uint256 expectedRedeemAmount = 20.3e18;

        // Mock the comptroller approve redemption and let its verification hook return successfully
        vm.mockCall(
            comptroller,
            abi.encodeCall(IComptroller.redeemAllowed, (address(market), redeemer, redeemTokens)),
            abi.encode(uint256(0))
        );
        vm.mockCall(
            comptroller,
            abi.encodeCall(IComptroller.redeemVerify, (address(market), redeemer, expectedRedeemAmount, redeemTokens)),
            bytes("")
        );

        vm.prank(redeemer);
        // We want to redeem 10 cTokens for underlying
        
        // underlying = cTokens x exchange rate
        //            = 10 x 2.03 
        //            = 20.3
        market.redeemInternalForTest(redeemTokens);

        assertEq(market.accrualBlockNumber(), redeemBlock);

        // The redeemer starts with 100 cTokens and spends exactly 10
        assertEq(market.balanceOf(redeemer), 90e18); // 100 - 10 = 90 cTokens
        assertEq(market.totalSupply(), 90e18); // 100 - 10 = 90 cTokens
        assertEq(market.underlyingBalanceOf(redeemer), expectedRedeemAmount); // The redeemer receives 20.3 underlying tokens
        assertEq(market.cashBalance(), 79.7e18); // 100 - 20.3 = 79.9 underlying tokens left
    }

    /////////////////////////////////////////////
    //         redeemUnderlyingInternal        //
    ////////////////////////////////////////////

    // checks that the redeemer receives exactly 20.3 underlying tokens and burns the 10 cTokens needed to pay for them.
    // The input is the underlying tokens
    function test_RedeemUnderlyingInternalPaysSpecifiedUnderlying() public {
        // The setup advances 10,000 blocks. 
        // When redemption accrues interest, outstanding borrows rise from 100 to 104 and 
        // reserves rise from 0 to 1. 
        // With 100 underlying in cash and 100 cTokens outstanding, 
        // the exchange rate becomes (100 + 104 − 1) / 100 = 2.03.

        // The contract divides the requested payout by that rate to compute the burn: 20.3 / 2.03 = 10 cTokens.

        // exchange rate = underlying / cToken
        // 20.3 underlying / 2.03 underlying per cToken = 10 cTokens burned.

        uint256 redeemAmount = 20.3e18;
        
        uint256 expectedRedeemTokens = 10e18;
        // The test mocks the Comptroller to approve the 10-cToken redemption 
        // and let its verification hook return successfully
        vm.mockCall(
            comptroller,
            abi.encodeCall(IComptroller.redeemAllowed, (address(market), redeemer, expectedRedeemTokens)),
            abi.encode(uint256(0))
        );
        vm.mockCall(
            comptroller,
            abi.encodeCall(IComptroller.redeemVerify, (address(market), redeemer, redeemAmount, expectedRedeemTokens)),
            bytes("")
        );

        vm.prank(redeemer);
        // We want to redeem 20.3 underlying tokens and burn 10 cToken

        // cTokens = underlying / exchange rate
        //            = 20.3 / 2.03 
        //            = 10
        market.redeemUnderlyingInternalForTest(redeemAmount);

        assertEq(market.accrualBlockNumber(), redeemBlock);
        assertEq(market.balanceOf(redeemer), 90e18); // 100 (initial) - 10 (burned) = 90 cTokens
        assertEq(market.totalSupply(), 90e18); // 100 (initial) - 10 (burned) = 90 cTokens
        assertEq(market.underlyingBalanceOf(redeemer), redeemAmount); // The redeemer receives 20.3 underlying tokens
        assertEq(market.cashBalance(), 79.7e18); // 100 - 20.3 = 79.9 underlying tokens left
    }
}
