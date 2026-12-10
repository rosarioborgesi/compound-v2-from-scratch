// SPDX-License-Identifier: BSD-3-Clause
pragma solidity 0.8.35;

/// @title IInterestRateModel
/// @notice Provides per-block borrow and supply rates for a cToken market.
/// @dev Cash, borrows, and reserves are expressed in the underlying token's smallest unit.
interface IInterestRateModel {
    /// @notice Calculates the interest rate borrowers pay for one block.
    /// @param cash The amount of underlying held by the market.
    /// @param borrows The total outstanding borrow balance.
    /// @param reserves The amount of underlying accounted for as protocol reserves.
    /// @return The borrow rate per block, scaled by 1e18.
    function getBorrowRate(uint256 cash, uint256 borrows, uint256 reserves) external view returns (uint256);

    /// @notice Calculates the interest rate suppliers earn for one block.
    /// @param cash The amount of underlying held by the market.
    /// @param borrows The total outstanding borrow balance.
    /// @param reserves The amount of underlying accounted for as protocol reserves.
    /// @param reserveFactorMantissa The fraction of borrower interest allocated to reserves, scaled by 1e18.
    /// @return The supply rate per block, scaled by 1e18.
    function getSupplyRate(uint256 cash, uint256 borrows, uint256 reserves, uint256 reserveFactorMantissa)
        external
        view
        returns (uint256);
}
