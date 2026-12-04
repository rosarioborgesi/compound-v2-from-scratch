// SPDX-License-Identifier: BSD-3-Clause
pragma solidity 0.8.35;

import {CTokenMint} from "./CTokenMint.sol";

// Contains functions implemented in compound-protocol/contracts/CToken.sol
/// @title CTokenRedeem — Withdrawing assets from the protocol
/// @notice Users burn cTokens to receive underlying tokens. Two variants:
///         redeem (by cToken amount) and redeemUnderlying (by underlying amount).
abstract contract CTokenRedeem is CTokenMint {
    /// @notice Redeem cTokens for underlying. Specify the cToken amount to burn.
    /// @param redeemTokens The number of cTokens to burn
    function redeemInternal(uint256 redeemTokens) internal nonReentrant {
        accrueInterest();
        redeemFresh(msg.sender, redeemTokens, 0);
    }

    /// @notice Redeem cTokens for underlying. Specify the underlying amount to receive.
    /// @param redeemAmount The amount of underlying to receive
    function redeemUnderlyingInternal(uint256 redeemAmount) internal nonReentrant {
        accrueInterest();
        redeemFresh(msg.sender, 0, redeemAmount);
    }

    /// @notice The core redeem logic. One of redeemTokensIn or redeemAmountIn must be zero.
    /// @param redeemer The account redeeming
    /// @param redeemTokensIn The number of cTokens to burn (0 if specifying underlying)
    /// @param redeemAmountIn The amount of underlying to receive (0 if specifying cTokens)
    function redeemFresh(address redeemer, uint256 redeemTokensIn, uint256 redeemAmountIn) internal {
        // Require exactly one input is zero
        require(redeemTokensIn == 0 || redeemAmountIn == 0, "One of redeemTokensIn or redeemAmountIn must be zero");

        // Get the exchange rate
        Exp memory exchangeRate = Exp({mantissa: exchangeRateStoredInternal()});

        uint256 redeemTokens;
        uint256 redeemAmount;

        if (redeemTokensIn > 0) {
            // Underlying to redeem = CTokens amount x exchange rate
            redeemTokens = redeemTokensIn;
            redeemAmount = mul_ScalarTruncate(exchangeRate, redeemTokensIn);
        } else {
            // CTokens to redeem = underlying amount / exchange rate
            redeemTokens = div_(redeemAmountIn, exchangeRate);
            redeemAmount = redeemAmountIn;
        }

        // Fail if redeem not allowed
        uint256 allowed = comptroller.redeemAllowed(address(this), redeemer, redeemTokens);
        require(allowed == 0, "Comptroller Rejects Redeem");

        // Verify interest is current (accrualBlockNumber == block.number)
        require(accrualBlockNumber == block.number, "Interest Accrual Not Executed");

        // Fail gracefully if protocol has insufficient cash
        require(getCashPrior() >= redeemAmount, "Insufficient Cash");

        // Update state
        totalSupply -= redeemTokens;
        accountTokens[redeemer] -= redeemTokens;

        // Transfer underlying out
        doTransferOut(redeemer, redeemAmount);

        emit Transfer(redeemer, address(this), redeemTokens);
        emit Redeem(redeemer, redeemAmount, redeemTokens);

        /* We call the defense hook */
        comptroller.redeemVerify(address(this), redeemer, redeemAmount, redeemTokens);
    }

    /// @notice Transfer underlying tokens out. Must be overridden by CErc20.
    function doTransferOut(address to, uint256 amount) internal virtual;
}
