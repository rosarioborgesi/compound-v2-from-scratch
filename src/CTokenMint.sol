// SPDX-License-Identifier: BSD-3-Clause
pragma solidity 0.8.35;

import {CTokenInterest} from "./CTokenInterest.sol";

// Contains functions implemented in compound-protocol/contracts/CToken.sol
/// @title CToken Mint — Supplying assets to the protocol
/// @notice When a user supplies underlying tokens, they receive cTokens in return.
///         The number of cTokens received = mintAmount / exchangeRate.
///         Over time, as interest accrues, each cToken is worth more underlying.
///
/// @dev This is analogous to Uniswap V2's mint():
///      - Uniswap: deposit token0 + token1, receive LP tokens proportional to reserves
///      - Compound: deposit underlying, receive cTokens proportional to exchange rate
///
///      Key difference: Compound only requires ONE token (the underlying), and the
///      exchange rate replaces Uniswap's two-token reserve ratio.
abstract contract CTokenMint is CTokenInterest {
    /// @dev Prevents a contract from calling itself, directly or indirectly.
    modifier nonReentrant() {
        require(_notEntered, "re-entered");
        _notEntered = false;
        _;
        _notEntered = true; // get a gas-refund post-Istanbul
    }

    /// @notice Sender supplies underlying tokens and receives cTokens.
    /// @dev Called by CErc20.mint() after transferring tokens in.
    ///      The actual mint logic is in mintFresh().
    /// @param mintAmount The amount of underlying to supply
    function mintInternal(uint256 mintAmount) internal nonReentrant {
        // Call accrueInterest() to bring state up to current block
        accrueInterest();
        mintFresh(msg.sender, mintAmount);
    }

    /// @notice The core mint logic.
    /// @dev Flow:
    ///      1. Comptroller.mintAllowed() — check this market is listed and not paused
    ///      2. Verify interest is accrued to current block
    ///      3. Calculate cTokens to mint: mintAmount / exchangeRate
    ///      4. Transfer underlying from minter to this contract (done by CErc20)
    ///      5. Update totalSupply and minter's balance
    ///      6. Emit Mint and Transfer events
    function mintFresh(address minter, uint256 mintAmount) internal {
        uint256 allowed = comptroller.mintAllowed(address(this), minter, mintAmount);
        require(allowed == 0, "CToken: mint rejected by comptroller");

        require(accrualBlockNumber == block.number, "CToken: interest not accrued");

        Exp memory exchangeRate = Exp({mantissa: exchangeRateStoredInternal()});

        // Set actualMintAmount = mintAmount
        // (CErc20 handles fee-on-transfer tokens; here we assume 1:1)
        uint256 actualMintAmount = doTransferIn(minter, mintAmount);

        // We get the current exchange rate and calculate the number of cTokens to be minted:
        //  mintTokens = actualMintAmount / exchangeRate

        uint256 mintTokens = div_(actualMintAmount, exchangeRate);

        // We calculate the new total supply of cTokens and minter token balance
        totalSupply += mintTokens;
        accountTokens[minter] += mintTokens;

        emit Mint(minter, actualMintAmount, mintTokens);
        emit Transfer(address(0), minter, mintTokens);
    }

    /// @dev Performs a transfer in, reverting upon failure. Returns the amount actually transferred to the protocol, in case of a fee.
    ///   This may revert due to insufficient balance or insufficient allowance.
    function doTransferIn(address from, uint256 amount) internal virtual returns (uint256);
}
