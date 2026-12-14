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

    function accrueInterest() external returns (uint256);

    function seize(address liquidator, address borrower, uint256 seizeTokens) external returns (uint256);
    
    /* function transfer(address dst, uint amount) virtual external returns (bool);
    function transferFrom(address src, address dst, uint amount) virtual external returns (bool);
    function approve(address spender, uint amount) virtual external returns (bool);
    function allowance(address owner, address spender) virtual external view returns (uint);
    function balanceOf(address owner) virtual external view returns (uint);
    function balanceOfUnderlying(address owner) virtual external returns (uint);
    function getAccountSnapshot(address account) virtual external view returns (uint, uint, uint, uint);
    function borrowRatePerBlock() virtual external view returns (uint);
    function supplyRatePerBlock() virtual external view returns (uint);
    function totalBorrowsCurrent() virtual external returns (uint);
    function borrowBalanceCurrent(address account) virtual external returns (uint);
    function borrowBalanceStored(address account) virtual external view returns (uint);
    function exchangeRateCurrent() virtual external returns (uint);
    function exchangeRateStored() virtual external view returns (uint);
    function getCash() virtual external view returns (uint);
    function accrueInterest() virtual external returns (uint);
    function seize(address liquidator, address borrower, uint seizeTokens) virtual external returns (uint);


    // Admin Functions

    function _setPendingAdmin(address payable newPendingAdmin) virtual external returns (uint);
    function _acceptAdmin() virtual external returns (uint);
    function _setComptroller(ComptrollerInterface newComptroller) virtual external returns (uint);
    function _setReserveFactor(uint newReserveFactorMantissa) virtual external returns (uint);
    function _reduceReserves(uint reduceAmount) virtual external returns (uint);
    function _setInterestRateModel(InterestRateModel newInterestRateModel) virtual external returns (uint); */
}
