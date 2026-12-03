// SPDX-License-Identifier: BSD-3-Clause
pragma solidity 0.8.35;

/// @title IComptroller — Minimal interface for CToken to call the Comptroller
/// @dev The full Comptroller is built in sections 9-11. This interface lets CToken compile.
interface IComptroller {
    function mintAllowed(address cToken, address minter, uint256 mintAmount) external returns (uint256);
    function redeemAllowed(address cToken, address redeemer, uint256 redeemTokens) external returns (uint256);
    function borrowAllowed(address cToken, address borrower, uint256 borrowAmount) external returns (uint256);
    function repayBorrowAllowed(address cToken, address payer, address borrower, uint256 repayAmount)
        external
        returns (uint256);
    function liquidateBorrowAllowed(
        address cTokenBorrowed,
        address cTokenCollateral,
        address liquidator,
        address borrower,
        uint256 repayAmount
    ) external returns (uint256);
    function seizeAllowed(
        address cTokenCollateral,
        address cTokenBorrowed,
        address liquidator,
        address borrower,
        uint256 seizeTokens
    ) external returns (uint256);
    function transferAllowed(address cToken, address src, address dst, uint256 transferTokens)
        external
        returns (uint256);
    function liquidateCalculateSeizeTokens(address cTokenBorrowed, address cTokenCollateral, uint256 actualRepayAmount)
        external
        view
        returns (uint256, uint256);
}
