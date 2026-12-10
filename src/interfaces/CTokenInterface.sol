// SPDX-License-Identifier: BSD-3-Clause
pragma solidity 0.8.35;

// The original is found at compound-contract/contracts/CTokenInterfaces.sol
/// @title CTokenInterface — Minimal interface so Comptroller can call CToken
interface CTokenInterface {
    /// @notice Get an account's balances and the market's exchange rate.
    /// @dev The Comptroller uses this snapshot to calculate account liquidity from the market's existing accrual state.
    /// @param account The address whose balances are queried.
    /// @return The snapshot error code, where 0 indicates success.
    /// @return The account's balance in cToken base units.
    /// @return The account's borrow balance in underlying base units, including accrued interest.
    /// @return The stored exchange rate as the ratio of underlying base units to cToken base units, scaled by 1e18.
    function getAccountSnapshot(address account) external view returns (uint256, uint256, uint256, uint256);
}
