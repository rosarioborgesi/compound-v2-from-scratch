// SPDX-License-Identifier: BSD-3-Clause
pragma solidity 0.8.35;

import {IInterestRateModel} from "./interfaces/IInterestRateModel.sol";

/// @title JumpRateModel — Piecewise linear interest rate model with a kink
/// @notice Below the kink, rates increase gently. Above the kink, rates spike to incentivize
///         deposits and repayments. This is the production model used by most Compound markets.
///
/// @dev The kink creates a capital-efficiency incentive:
///      - Below kink: borrowing is cheap, utilization is healthy
///      - Above kink: borrowing is expensive, pushing utilization back down
///      - At 100%: rates are extremely high, nobody can withdraw (emergency)
contract JumpRateModel is IInterestRateModel {
    uint256 private constant BASE = 1e18;

    /// @notice The approximate number of blocks per year (assuming ~12s block time)
    uint256 public constant blocksPerYear = 2_628_000;

    /// @notice The base interest rate (y-intercept) per block
    uint256 public baseRatePerBlock;

    /// @notice The slope of the rate below the kink, per block
    uint256 public multiplierPerBlock;

    /// @notice The slope of the rate above the kink, per block
    uint256 public jumpMultiplierPerBlock;

    /// @notice The utilization point at which the jump multiplier kicks in (e.g., 0.8e18 = 80%)
    uint256 public kink;

    /// @param baseRatePerYear The base interest rate per year (mantissa)
    /// @param multiplierPerYear The rate slope below the kink, per year (mantissa)
    /// @param jumpMultiplierPerYear The rate slope above the kink, per year (mantissa)
    /// @param kink_ The utilization kink point (mantissa)
    constructor(uint256 baseRatePerYear, uint256 multiplierPerYear, uint256 jumpMultiplierPerYear, uint256 kink_) {
        baseRatePerBlock = baseRatePerYear / blocksPerYear;
        multiplierPerBlock = multiplierPerYear / blocksPerYear;
        jumpMultiplierPerBlock = jumpMultiplierPerYear / blocksPerYear;
        kink = kink_;
    }

    /// @notice Calculate the utilization rate of the market.
    /// @dev utilization = borrows / (cash + borrows - reserves)
    ///      Returns 0 if there are no borrows.
    function utilizationRate(uint256 cash, uint256 borrows, uint256 reserves) public pure returns (uint256) {
        if (borrows == 0) {
            return 0;
        }
        return (borrows * BASE) / (cash + borrows - reserves);
    }

    /// @notice Calculate the borrow rate per block using the jump rate model.
    /// @dev Below kink: baseRate + multiplier * utilization
    ///      Above kink: baseRate + multiplier * kink + jumpMultiplier * (utilization - kink)
    function getBorrowRate(uint256 cash, uint256 borrows, uint256 reserves) public view override returns (uint256) {
        uint256 util = utilizationRate(cash, borrows, reserves);
        if (util <= kink) {
            // Below kink
            return baseRatePerBlock + (util * multiplierPerBlock / BASE);
        } else {
            // Above kink:
            uint256 normalRate = baseRatePerBlock + (kink * multiplierPerBlock / BASE);
            uint256 excessUtil = util - kink;
            return normalRate + (excessUtil * jumpMultiplierPerBlock / BASE);
        }
    }

    /// @notice Calculate the supply rate per block.
    /// @dev supplyRate = borrowRate * (1 - reserveFactor) * utilizationRate
    ///      Suppliers earn less than borrowers pay because:
    ///      1. Only borrowed capital generates interest (utilization < 100%)
    ///      2. The protocol takes a cut (reserveFactor)
    function getSupplyRate(uint256 cash, uint256 borrows, uint256 reserves, uint256 reserveFactorMantissa)
        external
        view
        override
        returns (uint256)
    {
        uint256 oneMinusReserveFactor = BASE - reserveFactorMantissa;
        uint256 borrowRate = getBorrowRate(cash, borrows, reserves);
        uint256 rateToPool = (borrowRate * oneMinusReserveFactor) / BASE;
        uint256 util = utilizationRate(cash, borrows, reserves);
        return (util * rateToPool) / BASE;
    }
}
