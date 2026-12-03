// SPDX-License-Identifier: BSD-3-Clause
pragma solidity 0.8.35;

import {CTokenStorage} from "./CTokenStorage.sol";

// Contains functions implemented in compound-protocol/contracts/CToken.sol
/// @title CToken Interest — Exchange rate and interest accrual logic
/// @notice This section adds the two most fundamental functions of the CToken:
///         1. exchangeRateStoredInternal() - how much underlying does 1 cToken represent?
///         2. accrueInterest() - accumulate interest since the last block
///
/// @dev These two functions are the heartbeat of the protocol. Every other function
///      (mint, redeem, borrow, repay, liquidate) depends on them being correct.
///
///      The exchange rate grows over time as borrowers pay interest:
///        exchangeRate = (totalCash + totalBorrows - totalReserves) / totalSupply
///
///      accrueInterest() is called at the START of every user-facing function.
///      It uses simple interest per block (not compound interest). The compounding
///      effect comes from frequent calls.
abstract contract CTokenInterest is CTokenStorage {

    /// @notice Get the current amount of underlying tokens held by this contract.
    /// @dev Must be overridden by CErc20 (uses balanceOf) or CEther (uses address.balance).
    function getCashPrior() internal virtual view returns (uint256);

    /// @notice Calculate the exchange rate from cToken to underlying.
    /// @dev When totalSupply is 0, returns the initial exchange rate.
    ///      Otherwise: (totalCash + totalBorrows - totalReserves) / totalSupply
    ///
    ///      This is analogous to how Uniswap LP tokens represent a share of the pool:
    ///      LP value = (reserve0 + reserve1) / totalSupply
    ///      cToken value = (cash + borrows - reserves) / totalSupply
    ///
    /// @return The exchange rate as a mantissa (scaled by 1e18)
    function exchangeRateStoredInternal() internal view returns (uint256) {
        uint256 _totalSupply = totalSupply;
        if(_totalSupply == 0) {
            // If there are no tokens minted:
            // exchangeRate = initialExchangeRate
            return initialExchangeRateMantissa;
        }
        else {
        // exchangeRate = (totalCash + totalBorrows - totalReserves) / totalSupply
        uint256 totalCash = getCashPrior();
        uint256 cashPlusBorrowsMinusReserves = totalCash + totalBorrows - totalReserves;
        uint256 exchangeRate = (cashPlusBorrowsMinusReserves * expScale) / _totalSupply;
        return exchangeRate;
        }
    }

    /// @notice Accrue interest to the current block.
    /// @dev Called at the START of every user-facing function (mint, redeem, borrow, repay, liquidate).
    ///      Steps:
    ///      1. Short-circuit if already accrued this block
    ///      2. Get borrow rate from interest rate model
    ///      3. Calculate simpleInterestFactor = borrowRate * blockDelta
    ///      4. Calculate interestAccumulated = simpleInterestFactor * totalBorrows / expScale
    ///      5. Update totalBorrows, totalReserves, borrowIndex, accrualBlockNumber
    function accrueInterest() public virtual returns (uint256) {
        uint256 currentBlockNumber = block.number;
        uint256 accrualBlockNumberPrior = accrualBlockNumber;
        // If already accrued this block return 0
        if(accrualBlockNumberPrior == currentBlockNumber) {
            return 0;
        }

        // Snapshot current state: cashPrior, borrowsPrior, reservesPrior, borrowIndexPrior
        uint256 cashPrior = getCashPrior();
        uint256 borrowsPrior = totalBorrows;
        uint256 reservesPrior = totalReserves;
        uint256 borrowIndexPrior = borrowIndex;

        // Calculate the current borrow interest rate
        uint256 borrowRateMantissa = interestRateModel.getBorrowRate(cashPrior, borrowsPrior, reservesPrior);
        require(borrowRateMantissa <= borrowRateMaxMantissa, "borrow rate is absurdly high");

        // Calculate the number of blocks elapsed since the last accrual
        uint256 blockDelta = currentBlockNumber - accrualBlockNumberPrior;

        /*
         * Calculate the interest accumulated into borrows and reserves and the new index:
         *  simpleInterestFactor = borrowRate * blockDelta
         *  interestAccumulated = simpleInterestFactor * totalBorrows
         *  totalBorrows = interestAccumulated + totalBorrows
         *  totalReserves = interestAccumulated * reserveFactor + totalReserves
         *  borrowIndex = simpleInterestFactor * borrowIndex + borrowIndex
         */
        
        Exp memory simpleInterestFactor = mul_(Exp({mantissa: borrowRateMantissa}), blockDelta);
        uint256 interestAccumulated = mul_ScalarTruncate(simpleInterestFactor, borrowsPrior);

        // Update state
        totalBorrows = borrowsPrior + interestAccumulated;
        totalReserves = mul_ScalarTruncateAddUInt(
            Exp({mantissa: reserveFactorMantissa}), interestAccumulated, reservesPrior
        );
        borrowIndex = mul_ScalarTruncateAddUInt(
            simpleInterestFactor, borrowIndexPrior, borrowIndexPrior
        );
        
        accrualBlockNumber = currentBlockNumber;
        
        emit AccrueInterest(cashPrior, interestAccumulated, borrowIndex, totalBorrows);

        return 0; // NO ERROR
    }

    /// @notice Get a borrower's current borrow balance (including accrued interest).
    /// @dev Uses the BorrowSnapshot for lazy calculation:
    ///      currentBorrow = snapshot.principal * currentBorrowIndex / snapshot.interestIndex
    ///      If the borrower has never borrowed, returns 0.
    function borrowBalanceStoredInternal(address account) internal view returns (uint256) {
        // Read the BorrowSnapshot for this account
        BorrowSnapshot memory borrowSnapshot = accountBorrows[account];
        // If principal is 0, return 0
        if(borrowSnapshot.principal == 0){
            return 0;
        }
        // Calculate new borrow balance using the interest index:
        // recentBorrowBalance = borrower.borrowBalance * market.borrowIndex / borrower.borrowIndex
        return borrowSnapshot.principal * borrowIndex / borrowSnapshot.interestIndex; 
    }

    /// @notice Get the account's cToken balance, borrow balance, and exchange rate.
    /// @dev Used by the Comptroller for liquidity calculations.
    function getAccountSnapshot(address account) external view returns (uint256, uint256, uint256, uint256) {
        return (0, accountTokens[account], borrowBalanceStoredInternal(account), exchangeRateStoredInternal());
    }
}
