// SPDX-License-Identifier: BSD-3-Clause
pragma solidity 0.8.35;

import {ComptrollerStorage} from "./ComptrollerStorage.sol";
import {PriceOracle} from "./PriceOracle.sol";
import {CTokenInterface} from "./interfaces/CTokenInterface.sol";

// Part of the original contract compound-protcol/contracts/Comptroller.sol
/// @title ComptrollerMarkets — Market management functions
/// @notice This section handles market listing and user market membership (enter/exit).
///
/// @dev The enter/exit pattern is unique to Compound. In Uniswap V2, every LP position
///      is always "active." In Compound, you must explicitly opt in to use a market as
///      collateral. This gives users control over their risk exposure:
///      - Enter a market: its value counts toward your borrowing power
///      - Exit a market: its value no longer backs your borrows (but you must have enough
///        remaining collateral)
contract ComptrollerMarkets is ComptrollerStorage {
    constructor() {
        admin = msg.sender;
    }

    // ============ Admin Functions ============

    /// @notice Set the price oracle
    /// @param newOracle The new oracle contract
    function _setOracle(PriceOracle newOracle) external {
        require(msg.sender == admin, "Comptroller: only admin");
        require(newOracle.isPriceOracle(), "Comptroller: invalid oracle");
        PriceOracle oldOracle = oracle;
        oracle = newOracle;
        emit NewOracle(oldOracle, newOracle);
    }

    /// @notice Set the close factor (max liquidation repay fraction)
    /// @dev Admin function to set closeFactor
    /// @param newCloseFactorMantissa New close factor, scaled by 1e18
    function _setCloseFactor(uint256 newCloseFactorMantissa) external {
        require(msg.sender == admin, "Comptroller: only admin");
        require(newCloseFactorMantissa >= 0.05e18, "Comptroller: close factor too low");
        require(newCloseFactorMantissa <= 0.9e18, "Comptroller: close factor too high");
        
        uint256 old = closeFactorMantissa;
        closeFactorMantissa = newCloseFactorMantissa;
        
        emit NewCloseFactor(old, newCloseFactorMantissa);
    }

    /// @notice Set the liquidation incentive
    /// @dev Admin function to set liquidationIncentive
    /// @param newLiquidationIncentiveMantissa New liquidationIncentive scaled by 1e18
    function _setLiquidationIncentive(uint256 newLiquidationIncentiveMantissa) external {
        require(msg.sender == admin, "Comptroller: only admin");
        require(newLiquidationIncentiveMantissa >= 1e18, "Comptroller: incentive below 1.0");
        require(newLiquidationIncentiveMantissa <= 1.5e18, "Comptroller: incentive too high");
        
        uint256 old = liquidationIncentiveMantissa;
        liquidationIncentiveMantissa = newLiquidationIncentiveMantissa;
        
        emit NewLiquidationIncentive(old, newLiquidationIncentiveMantissa);
    }

    /// @notice Add the market to the markets mapping and set it as listed
    /// @dev Admin function to set isListed and add support for the market
    /// @param cToken The address of the market (token) to list
    function _supportMarket(address cToken) external {
        require(msg.sender == admin, "Comptroller: only admin");

        Market storage market = markets[cToken];
        require(!market.isListed, "Comptroller: market already listed");

        market.isListed = true;
        market.collateralFactorMantissa = 0; // Must be set separately

        emit MarketListed(cToken);
    }

    /// @notice Set the collateral factor for a market
    /// @dev Admin function to set per-market collateralFactor
    /// @param cToken The market to set the factor on
    /// @param newCollateralFactorMantissa The new collateral factor, scaled by 1e18
    function _setCollateralFactor(address cToken, uint256 newCollateralFactorMantissa) external {
        require(msg.sender == admin, "Comptroller: only admin");

        // Verify market is listed
        Market storage market = markets[cToken];

        require(market.isListed, "Comptroller: market not listed");
        // Check collateral factor <= 0.9
        require(newCollateralFactorMantissa <= 0.9e18, "Comptroller: factor too high");

        // Verify the oracle has a price for this market (safety check)
        require(oracle.getUnderlyingPrice(cToken) != 0, "Comptroller: oracle price is zero");

        uint256 old = market.collateralFactorMantissa;
        market.collateralFactorMantissa = newCollateralFactorMantissa;
        emit NewCollateralFactor(cToken, old, newCollateralFactorMantissa);
    }

    // ============ User Market Membership ============

    /// @notice Enter a list of markets (opt in to use them as collateral)
    /// @param cTokens The list of addresses of the cToken markets to be enabled
    /// @return Success indicator for whether each corresponding market was entered
    function enterMarkets(address[] calldata cTokens) external returns (uint256[] memory) {
        uint256 len = cTokens.length;
        uint256[] memory results = new uint256[](len);

        for (uint256 i = 0; i < len; i++) {
            results[i] = _addToMarketInternal(cTokens[i], msg.sender);
        }

        return results;
    }

    /// @notice Internal function to add a user to a market
    /// @param cToken The market to enter
    /// @param borrower The address of the account to modify
    /// @return Success indicator for whether the market was entered
    function _addToMarketInternal(address cToken, address borrower) internal returns (uint256) {
        Market storage marketToJoin = markets[cToken];

        // Market must be listed
        require(marketToJoin.isListed, "Comptroller: market not listed");

        // Already a member? No-op (not an error)
        if (marketToJoin.accountMembership[borrower]) {
            return 0;
        }

        // Add to membership and track in the user's asset list
        marketToJoin.accountMembership[borrower] = true;
        accountAssets[borrower].push(cToken);

        emit MarketEntered(cToken, borrower);
        return 0;
    }

    /// @notice Exit a market (stop using it as collateral)
    /// @dev Safety checks:
    ///      1. The user must not have an outstanding borrow in this market
    ///      2. Removing this collateral must not make the user's position underwater
    ///
    ///      This is critical: without these checks, a user could exit a market and
    ///      become instantly undercollateralized, creating bad debt for the protocol.
    ///
    /// @param cToken The market to exit
    /// @return 0 on success
    function exitMarket(address cToken) external returns (uint256) {
        // Get the user's snapshot in this market
        (uint256 err, uint256 cTokenBalance, uint256 borrowBalance, ) =
            CTokenInterface(cToken).getAccountSnapshot(msg.sender);
        require(err == 0, "Comptroller: snapshot error");

        // Cannot exit if you have an outstanding borrow in this market
        require(borrowBalance == 0, "Comptroller: cannot exit market with active borrow");

        // Check if removing this collateral would cause a shortfall
        // We use the hypothetical liquidity check: "what if this user redeemed ALL their tokens?"
        (uint256 errLiq, , uint256 shortfall) =
            _getHypotheticalAccountLiquidityInternal(msg.sender, cToken, cTokenBalance, 0);
        require(errLiq == 0, "Comptroller: liquidity calculation error");
        require(shortfall == 0, "Comptroller: insufficient liquidity to exit market");

        // Remove from membership
        Market storage marketToLeave = markets[cToken];
        require(marketToLeave.accountMembership[msg.sender], "Comptroller: not in market");
        marketToLeave.accountMembership[msg.sender] = false;

        // Remove from accountAssets array (swap and pop for gas efficiency)
        address[] storage userAssets = accountAssets[msg.sender];
        uint256 len = userAssets.length;
        for (uint256 i = 0; i < len; i++) {
            if (userAssets[i] == cToken) {
                userAssets[i] = userAssets[len - 1];
                userAssets.pop();
                break;
            }
        }

        emit MarketExited(cToken, msg.sender);
        return 0;
    }

    /// @notice Calculate an account's liquidity or shortfall after an optional redemption, borrow, or both.
    /// @dev The base implementation always reverts. ComptrollerLiquidity overrides this hook.
    /// @param account The account whose liquidity is being calculated.
    /// @param cTokenModify The cToken market to modify if the account has entered it.
    ///                     Pass address(0) to calculate current liquidity.
    /// @param redeemTokens The hypothetical redemption amount, in units of the market's cToken.
    /// @param borrowAmount The hypothetical additional borrow amount, in units of the market's underlying asset.
    /// @return The error code, which is zero on success.
    /// @return The liquidity, or excess of adjusted collateral value over debt, if positive. Otherwise zero.
    /// @return The shortfall, or excess of debt over adjusted collateral value, if positive. Otherwise zero.
    function _getHypotheticalAccountLiquidityInternal(
        address account,
        address cTokenModify,
        uint256 redeemTokens,
        uint256 borrowAmount
    ) internal view virtual returns (uint256, uint256, uint256) {
        revert("Comptroller: liquidity not implemented");
    }
}
