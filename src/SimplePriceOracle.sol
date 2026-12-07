// SPDX-License-Identifier: BSD-3-Clause
pragma solidity >=0.8.0;

import {PriceOracle} from "./PriceOracle.sol";

// TODO maybe to make like the original
/// @title SimplePriceOracle — Admin-set oracle for testing
/// @notice Prices are set manually by the admin. NOT for production use.
contract SimplePriceOracle is PriceOracle {
    // This maps cToken addresses to their underlying price (mantissa)
    mapping(address => uint256) public prices;

    address public admin;

    event PricePosted(address cToken, uint256 previousPrice, uint256 newPrice);

    constructor() {
        admin = msg.sender;
    }

    /// @notice Set the price for a cToken's underlying asset.
    /// @param cToken The cToken address
    /// @param underlyingPriceMantissa The price (scaled by 1e18)
    function setUnderlyingPrice(address cToken, uint256 underlyingPriceMantissa) external {
        require(msg.sender == admin, "SimplePriceOracle: only admin");
        uint256 previousPrice = prices[cToken];
        prices[cToken] = underlyingPriceMantissa;
        emit PricePosted(cToken, previousPrice, underlyingPriceMantissa);
    }

    /// @notice Get the underlying price of a cToken asset.
    function getUnderlyingPrice(address cToken) external view override returns (uint256) {
        return prices[cToken];
    }
}
