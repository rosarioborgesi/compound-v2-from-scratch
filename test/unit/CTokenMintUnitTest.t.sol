// SPDX-License-Identifier: BSD-3-Clause
pragma solidity 0.8.35;

import {Test} from "forge-std/Test.sol";
import {CTokenMint} from "../../src/CTokenMint.sol";
import {CTokenStorage} from "../../src/CTokenStorage.sol";
import {IComptroller} from "../../src/interfaces/IComptroller.sol";

contract CTokenMintHarness is CTokenMint {
    uint256 public cashBalance;

    constructor(IComptroller comptroller_, address minter, uint256 initialCash, uint256 initialSupply) {
        comptroller = comptroller_;
        accrualBlockNumber = block.number;
        cashBalance = initialCash;
        totalSupply = initialSupply;
        accountTokens[minter] = initialSupply;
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
}
