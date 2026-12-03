// SPDX-License-Identifier: BSD-3-Clause
pragma solidity 0.8.35;

/// @title InterestRateModel interface (minimal, for CToken reference)
interface IInterestRateModel {
    function getBorrowRate(uint256 cash, uint256 borrows, uint256 reserves) external view returns (uint256);
    function getSupplyRate(uint256 cash, uint256 borrows, uint256 reserves, uint256 reserveFactorMantissa)
        external
        view
        returns (uint256);
}
