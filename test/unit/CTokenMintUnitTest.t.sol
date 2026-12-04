// SPDX-License-Identifier: BSD-3-Clause
pragma solidity 0.8.35;

import {Test} from "forge-std/Test.sol";
import {CTokenMint} from "../../src/CTokenMint.sol";
import {IComptroller} from "../../src/interfaces/IComptroller.sol";
import {IInterestRateModel} from "../../src/interfaces/IInterestRateModel.sol";

contract CTokenMintHarness is CTokenMint {
    uint256 public cashBalance;

    constructor(IComptroller comptroller_, address minter, uint256 initialCash, uint256 initialSupply) {
        comptroller = comptroller_;
        accrualBlockNumber = block.number;
        cashBalance = initialCash;
        totalSupply = initialSupply;
        accountTokens[minter] = initialSupply;
        _notEntered = true;
    }

    function setInterestState(IInterestRateModel model, uint256 borrows, uint256 reserveFactor) external {
        interestRateModel = model;
        totalBorrows = borrows;
        reserveFactorMantissa = reserveFactor;
        borrowIndex = 1e18;
    }

    function mintInternalForTest(uint256 mintAmount) external {
        mintInternal(mintAmount);
    }

    function mintFreshForTest(address minter, uint256 mintAmount) external {
        mintFresh(minter, mintAmount);
    }

    function balanceOf(address account) external view returns (uint256) {
        return accountTokens[account];
    }

    function getCashPrior() internal view override returns (uint256) {
        return cashBalance;
    }

    function doTransferIn(address, uint256 amount) internal override returns (uint256) {
        cashBalance += amount;
        return amount;
    }
}

contract CTokenMintUnitTest is Test {
    address minter;
    address comptroller;
    CTokenMintHarness market;

    function setUp() public {
        minter = makeAddr("minter");
        comptroller = makeAddr("comptroller");
    }
    
    ///////////////////////////////////
    //            mintFresh          //
    ///////////////////////////////////
    // Checks that the market prices a deposit using the cash it held before receiving that deposit.
    function test_MintFreshMintsAtThePreDepositExchangeRate() public {
        uint256 initialCash = 100e18;
        uint256 initialSupply = 50e18;
        uint256 mintAmount = 20e18;
        uint256 expectedMintTokens = 10e18;

        // The harness starts with 100 underlying tokens (cash) and 50 cTokens, all held by the minter.
        market = new CTokenMintHarness(IComptroller(comptroller), minter, initialCash, initialSupply);

        // The Comptroller mock returns 0 to approve the deposit.
        bytes memory mintAllowedCall = abi.encodeCall(IComptroller.mintAllowed, (address(market), minter, mintAmount));
        vm.mockCall(comptroller, mintAllowedCall, abi.encode(uint256(0)));

        // exchange rate = underlying (cash) / CTokens
        // Deposit 20 underlying.
        // The starting rate is 100 / 50 = 2 underlying per cToken.
        // The harness simulates receiving all 20 underlying, so the mint credits 20 / 2 = 10 cTokens.
        market.mintFreshForTest(minter, mintAmount);

        assertEq(market.cashBalance(), initialCash + mintAmount); // 100 inital + 20 deposit = 120
        assertEq(market.totalSupply(), initialSupply + expectedMintTokens); // 50 + 10 = 60 cTokens in total supply
        assertEq(market.balanceOf(minter), initialSupply + expectedMintTokens); // 50 + 10 = 60 cTokens in the minter's balance

        // If mintFresh read the exchange rate after the simulated transfer, it would use 120 / 50 = 2.4.
        // That would mint fewer than 10 cTokens
    }

    //////////////////////////////////////
    //            mintInternal          //
    //////////////////////////////////////
    // checks that mintInternal brings interest up to date 
    // before calculating how many cTokens the depositor receives.
    function test_MintInternalAccruesInterestBeforePricingDeposit() public {
        // The market starts with
        // 100 underlying in cash
        // 100 underlying owned by borrowers
        // 0 reserves
        // 100 cTokens outstanding

        // The starting exchange rate is (100 + 100 − 0) / 100 = 2.00 underlying per cToken.
        uint256 initialCash = 100e18;
        uint256 initialBorrows = 100e18;
        uint256 initialSupply = 100e18;
        uint256 mintAmount = 20.3e18;
        IInterestRateModel model = IInterestRateModel(makeAddr("interestRateModel"));

        market = new CTokenMintHarness(IComptroller(comptroller), minter, initialCash, initialSupply);
        market.setInterestState(model, initialBorrows, 0.25e18);

        // Accrual Number is ste in the constructor of CTokenMintHarness and is 1
        assertEq(market.accrualBlockNumber(), 1);

        // Advance 10,000 blocks
        uint256 mintBlock = market.accrualBlockNumber() + 10_000;
        vm.roll(mintBlock);

        // Borrow rate is 0.000004 per block
        // Over 10,000  blocks that gives 4% simple interest
        vm.mockCall(
            address(model),
            abi.encodeCall(IInterestRateModel.getBorrowRate, (initialCash, initialBorrows, 0)),
            abi.encode(uint256(4e12))
        );

        // Mocks a mintAllowed call that returns 0
        vm.mockCall(
            comptroller,
            abi.encodeCall(IComptroller.mintAllowed, (address(market), minter, mintAmount)),
            abi.encode(uint256(0))
        );

        vm.prank(minter);
        market.mintInternalForTest(mintAmount);

        // Interest adds 4 underlying to borrows and 1 to reserves.
        assertEq(market.accrualBlockNumber(), mintBlock);

        // interest = amount borrowed × rate per block × number of blocks
        //          = 100 x 0.000004 × 10,000
        //          = 4 tokens

        // New Total Borrows = old total borrows + interest added
        //                   = 100 + 4
        //                   = 104 tokens
        assertEq(market.totalBorrows(), 104e18);

        // Interest added to reserves = interest earned × reserve factor
        //                            = 4 × 0.25 (25%)
        //                            = 1 token

        // New total reserves = old total reserves + interest added to reserves
        //                    = 0 + 1
        //                    = 1 tokens
        assertEq(market.totalReserves(), 1e18);

        // Increase in borrow index = old borrow index × rate per block × number of blocks
        //                          = 1.0 × 0.000004 × 10,000
        //                          = 0.04

        // New borrow index = old borrow index + increase
        //                  = 1.0 + 0.04
        //                  = 1.04
        assertEq(market.borrowIndex(), 1.04e18);

        // Exchange rate = underlying / cTokens

        // The accrued exchange rate is (100 + 104 - 1) / 100 = 2.03, 
        
        // cTokens = underlying / Exchange rate
        //         = 20.3 underlying / 2.03 
        //         = 10 cTokens.
        uint256 expectedMintTokens = 10e18;

        // The harness receives the 20.3 underlying deposit, so cash goes from 100 to 120.3.
        assertEq(market.cashBalance(), initialCash + mintAmount); // 100 (initial) + 20.3 (deposited) = 120.3
        
        // The market issues 10 new cTokens, so the total outstanding goes from 100 to 110
        assertEq(market.totalSupply(), initialSupply + expectedMintTokens);// 100 + 10 = 110

        // Minter started with 100 cTokens and then 10 new cTokens where credited to the same account so:
        assertEq(market.balanceOf(minter), initialSupply + expectedMintTokens); // 100 + 10 = 110
    }
}
