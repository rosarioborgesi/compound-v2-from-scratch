// SPDX-License-Identifier: BSD-3-Clause
pragma solidity 0.8.35;

import {Test} from "forge-std/Test.sol";
import {CErc20} from "../../src/CErc20.sol";
import {ComptrollerHooks} from "../../src/ComptrollerHooks.sol";
import {JumpRateModel} from "../../src/JumpRateModel.sol";
import {SimplePriceOracle} from "../../src/SimplePriceOracle.sol";
import {MockERC20} from "../mocks/MockERC20.sol";

contract CErc20IntegrationTest is Test {
    address alice;
    MockERC20 weth;
    CErc20 market;
    ComptrollerHooks comptroller;

    function setUp() public {
        alice = makeAddr("alice");
        // Deploy the WETH (underlying) token
        weth = new MockERC20("Wrapped Ether", "WETH", 18);
        // Mint Alice 150 WETH
        weth.mint(alice, 150e18);
        comptroller = new ComptrollerHooks();
        SimplePriceOracle oracle = new SimplePriceOracle();
        // Sets borrow interest, starting with a 2% annual base rate and a steeper rate curve above 80% utilization.
        JumpRateModel rateModel = new JumpRateModel(0.02e18, 0.1e18, 1e18, 0.8e18);

        market = new CErc20();
        // Initialize cWETH.
        // WETH is the underlying token for cWETH.
        // Sets the initial exchange rate to 0.02 WETH per cWETH
        market.initialize(
            address(weth), address(comptroller), address(rateModel), 0.02e18, "Compound WETH", "cWETH", 18
        );

        comptroller._setOracle(oracle);
        comptroller._supportMarket(address(market));
        // Set WETH's price at $2,000
        oracle.setUnderlyingPrice(address(market), 2_000e18);
        // Set a 75% collateral factor for WETH
        comptroller._setCollateralFactor(address(market), 0.75e18);
    }

    /////////////////////////
    //         mint        //
    /////////////////////////
    // The test follows Alice as she supplies tokens and then enables that position as collateral.
    function test_MintSuppliesUnderlyingAndCreatesCollateralAfterEnteringMarket() public {
        // Alice starts with 150 WETH and zero cWETH
        uint256 deposit = 100e18;
        uint256 expectedCTokens = 5_000e18; // cWETH        

        vm.startPrank(alice);
        // Alice approves the market to spend 100 WETH and deposits 100 WETH into the market.
        assertTrue(weth.approve(address(market), deposit));
        assertEq(market.mint(deposit), 0);
        vm.stopPrank();

        assertEq(weth.balanceOf(alice), 50e18); // 150 (starting balance) - 100 (deposited) = 50 WETH
        assertEq(weth.balanceOf(address(market)), deposit);

        // At the initial exchange rate of 0.02 WETH per cWETH,
        // the deposit mints 100 / 0.02 = 5,000 cWETH
        assertEq(market.balanceOf(alice), expectedCTokens);
        assertEq(market.totalSupply(), expectedCTokens); // Alice is the only supplier
        
        (, uint256 liquidityBefore,) = comptroller.getAccountLiquidity(alice);
        assertEq(liquidityBefore, 0); // No liquidity after calling mint

        address[] memory markets = new address[](1);
        markets[0] = address(market);
        vm.prank(alice);
        uint256[] memory results = comptroller.enterMarkets(markets);
        assertEq(results[0], 0);

        // Available liquidity = max(0, collateral value − debt value)
        // Collateral value = Σ (cToken balance × exchange rate × oracle price × collateral factor)
        // Debt value       = Σ (borrow balance × oracle price)
        // 5,000 cWETH × 0.02 WETH/cWETH × $2,000/WETH × 0.75 − $0 = $150,000

        // After calling enterMarkets alice has $150,000 in available liquidity (borrowing power)
        // 100 WETH × $2,000 × 75% = $150,000
        (uint256 errorCode, uint256 liquidity, uint256 shortfall) = comptroller.getAccountLiquidity(alice);
        assertEq(errorCode, 0);
        assertEq(liquidity, 150_000e18); // $150,000
        assertEq(shortfall, 0);
    }
}
