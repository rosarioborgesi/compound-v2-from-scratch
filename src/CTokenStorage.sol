// SPDX-License-Identifier: BSD-3-Clause
pragma solidity 0.8.35;

import {ExponentialNoError} from "./ExponentialNoError.sol";
import {IInterestRateModel} from "./interfaces/IInterestRateModel.sol";
import {IComptroller} from "./interfaces/IComptroller.sol";

// The original is found in compound-protcol/contracts/CTokenInterfaces.sol
// This contract is an ERC-20 token
/// @title CTokenStorage — All state variables for the CToken
/// @notice This is the storage layout. Separating it makes the architecture clear:
///         state here, logic in CToken, token-specific handling in CErc20.
///
/// @dev Key accounting:
///      - totalSupply: total cTokens in existence (share tokens)
///      - totalBorrows: total underlying tokens lent out (grows with interest)
///      - totalReserves: protocol revenue (cut of interest)
///      - borrowIndex: cumulative interest multiplier (enables lazy per-user calculation)
///
///      The BorrowSnapshot enables lazy interest: instead of updating every borrower
///      every block, each borrower's balance is computed on-demand as:
///        currentBorrow = snapshot.principal * currentBorrowIndex / snapshot.interestIndex
contract CTokenStorage is ExponentialNoError {
    /// @dev Guard variable for re-entrancy checks
    bool internal _notEntered;

    // ============ ERC-20 Metadata ============
    /// @notice EIP-20 token name for this token
    string public name;

    /// @notice EIP-20 token symbol for this token
    string public symbol;

    /// @notice EIP-20 token decimals for this token
    uint8 public decimals;

    // ============ Admin & References ============
    /// @notice Administrator for this contract
    address public admin;

    // @notice Contract which oversees inter-cToken operations
    IComptroller public comptroller;

    /// @notice Model which tells what the current interest rate should be
    IInterestRateModel public interestRateModel;

    // ============ Exchange Rate ============
    // Initial exchange rate used when minting the first CTokens (used when totalSupply = 0)
    uint256 internal initialExchangeRateMantissa;

    // ============ Reserve Factor ============
    /// @notice Fraction of interest currently set aside for reserves
    uint256 public reserveFactorMantissa;

    // ============ Market Accounting ============
    /// @notice The last block when interest was accrued.
    uint256 public accrualBlockNumber;

    /// @notice A cumulative interest multiplier. Starts at 1e18 and grows every time interest accrues.
    uint256 public borrowIndex;

    /// @notice Total underlying tokens currently lent out. Grows as interest accrues.
    uint256 public totalBorrows;

    /// @notice Protocol's accumulated revenue from interest. This is the protocol's cut.
    uint256 public totalReserves;

    /// @notice Total cTokens in existence. Changes when users mint (deposit) or redeem (withdraw).
    uint256 public totalSupply;

    // ============ Per-User State ============
    // Official record of token balances for each account
    mapping(address => uint256) internal accountTokens;

    // Approved token transfer amounts on behalf of others
    mapping(address => mapping(address => uint256)) internal transferAllowances;

    // ============ Borrow Snapshot ============
    /// @notice Container for borrow balance information
    ///  principal (uint256): borrow balance at time of last interaction
    ///  interestIndex (uint256): borrowIndex at time of last interaction
    struct BorrowSnapshot {
        uint256 principal;
        uint256 interestIndex;
    }

    // Mapping of account addresses to outstanding borrow balances
    mapping(address => BorrowSnapshot) internal accountBorrows;

    // ============ Constants ============
    /// @dev Maximum borrow rate of 0.0005% per block.
    uint256 internal constant borrowRateMaxMantissa = 0.0005e16;

    // @notice Share of seized collateral that is added to reserves
    uint256 public constant protocolSeizeShareMantissa = 2.8e16; //(2.8%)

    // ============ Events ============
    event AccrueInterest(uint256 cashPrior, uint256 interestAccumulated, uint256 borrowIndex, uint256 totalBorrows);
    event Mint(address minter, uint256 mintAmount, uint256 mintTokens);
    event Redeem(address redeemer, uint256 redeemAmount, uint256 redeemTokens);
    event Borrow(address borrower, uint256 borrowAmount, uint256 accountBorrows, uint256 totalBorrows);
    event RepayBorrow(
        address payer, address borrower, uint256 repayAmount, uint256 accountBorrows, uint256 totalBorrows
    );
    event LiquidateBorrow(
        address liquidator, address borrower, uint256 repayAmount, address cTokenCollateral, uint256 seizeTokens
    );
    event Transfer(address indexed from, address indexed to, uint256 amount);
    event Approval(address indexed owner, address indexed spender, uint256 amount);
    event NewReserveFactor(uint256 oldReserveFactorMantissa, uint256 newReserveFactorMantissa);
    event NewComptroller(IComptroller oldComptroller, IComptroller newComptroller);
    event NewInterestRateModel(IInterestRateModel oldInterestRateModel, IInterestRateModel newInterestRateModel);
}
