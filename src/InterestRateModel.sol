// SPDX-License-Identifier: BSD-3-Clause
pragma solidity 0.8.35;

/// @title InterestRateModel — Interface for interest rate calculations
/// @notice Each CToken market references an InterestRateModel to determine borrow and supply rates.
abstract contract InterestRateModel {
    /// @notice Indicator that this is an InterestRateModel contract (for validation)
    bool public constant isInterestRateModel = true;

    /// @notice Calculate the current borrow rate per block.
    /// @param cash The total amount of underlying tokens the market has
    /// @param borrows The total amount of underlying tokens borrowed
    /// @param reserves The total amount of underlying tokens held as reserves
    /// @return The borrow rate per block (as a mantissa, scaled by 1e18)
    function getBorrowRate(uint256 cash, uint256 borrows, uint256 reserves) external view virtual returns (uint256);

    /// @notice Calculate the current supply rate per block.
    /// @param cash The total amount of underlying tokens the market has
    /// @param borrows The total amount of underlying tokens borrowed
    /// @param reserves The total amount of underlying tokens held as reserves
    /// @param reserveFactorMantissa The current reserve factor (as a mantissa)
    /// @return The supply rate per block (as a mantissa, scaled by 1e18)
    function getSupplyRate(uint256 cash, uint256 borrows, uint256 reserves, uint256 reserveFactorMantissa)
        external
        view
        virtual
        returns (uint256);
}
