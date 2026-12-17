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
    address bob;
    address liquidator;

    MockERC20 weth; // WETH
    CErc20 wethMarket; // cWETH
    MockERC20 usdc; // USDC
    CErc20 usdcMarket; // cUSDC

    ComptrollerHooks comptroller;
    JumpRateModel rateModel;
    SimplePriceOracle oracle;

    function setUp() public {
        alice = makeAddr("alice");
        bob = makeAddr("bob");
        liquidator = makeAddr("liquidator");

        comptroller = new ComptrollerHooks();
        comptroller._setCloseFactor(0.5e18);
        comptroller._setLiquidationIncentive(1.08e18);

        // Sets borrow interest, starting with a 2% annual base rate and 
        // a steeper rate curve above 80% utilization.
        rateModel = new JumpRateModel(0.02e18, 0.1e18, 1e18, 0.8e18);
        oracle = new SimplePriceOracle();

        // ----------- WETH -------------
        // Deploy the WETH (underlying) token
        weth = new MockERC20("Wrapped Ether", "WETH", 18);        

        wethMarket = new CErc20();
        // Initialize cWETH.
        // WETH is the underlying token for cWETH.
        // Sets the initial exchange rate to 0.02 WETH per cWETH
        wethMarket.initialize(
            address(weth), address(comptroller), address(rateModel), 0.02e18, "Compound WETH", "cWETH", 18
        );

        comptroller._setOracle(oracle);
        comptroller._supportMarket(address(wethMarket));
        // Set WETH's price at $2,000
        oracle.setUnderlyingPrice(address(wethMarket), 2_000e18);
        // Set a 75% collateral factor for WETH
        comptroller._setCollateralFactor(address(wethMarket), 0.75e18);

        // ----------- USDC -------------
        usdc = new MockERC20("USD Coin", "USDC", 6);
        usdcMarket = new CErc20();
        // Inizialize cUSDC
        // The initial rate is 0.02 USDC per cUSDC with 6 underlying decimals and 8 cToken decimals.
        usdcMarket.initialize(
            address(usdc), address(comptroller), address(rateModel), 2e14, "Compound USDC", "cUSDC", 8
        );
        comptroller._supportMarket(address(usdcMarket));

        // Set the price of 1 USDC at $1.
        // The 1e30 accounts for USDC’s 6 decimals and the Comptroller’s 18-decimal dollar values. 
        // The Comptroller multiplies the raw token amount by the stored price and divides by 1e18.
        // 1 USDC = 1e6 raw units
        // Dollar value = 1e6 × 1e30 / 1e18 = 1e18, which represents $1
        oracle.setUnderlyingPrice(address(usdcMarket), 1e30);
    }

    /////////////////////////
    //         mint        //
    /////////////////////////
    // The test follows Alice as she supplies tokens and then enables that position as collateral.
    function test_MintSuppliesUnderlyingAndCreatesCollateralAfterEnteringMarket() public {
        // Alice starts with 150 WETH and zero cWETH
        weth.mint(alice, 150e18);

        uint256 deposit = 100e18;
        uint256 expectedCTokens = 5_000e18; // cWETH        

        vm.startPrank(alice);
        // Alice approves the market to spend 100 WETH and deposits 100 WETH into the market.
        assertTrue(weth.approve(address(wethMarket), deposit));
        assertEq(wethMarket.mint(deposit), 0);
        vm.stopPrank();

        assertEq(weth.balanceOf(alice), 50e18); // 150 (starting balance) - 100 (deposited) = 50 WETH
        assertEq(weth.balanceOf(address(wethMarket)), deposit);

        // At the initial exchange rate of 0.02 WETH per cWETH,
        // the deposit mints 100 / 0.02 = 5,000 cWETH
        assertEq(wethMarket.balanceOf(alice), expectedCTokens);
        assertEq(wethMarket.totalSupply(), expectedCTokens); // Alice is the only supplier
        
        (, uint256 liquidityBefore,) = comptroller.getAccountLiquidity(alice);
        assertEq(liquidityBefore, 0); // No liquidity after calling mint

        address[] memory markets = new address[](1);
        markets[0] = address(wethMarket);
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

    ///////////////////////////
    //         redeem        //
    ///////////////////////////
    // Alice deposits 100 WETH as collateral and redeems 2,000 cWETH.
    function test_RedeemBurnsCTokensReturnsUnderlyingAndReducesCollateral() public {
        // Alice starts with 150 WETH
        weth.mint(alice, 150e18);

        uint256 deposit = 100e18;
        uint256 redeemTokens = 2_000e18; // cWETH
        address[] memory markets = new address[](1);
        markets[0] = address(wethMarket);

        vm.startPrank(alice);
        // Alice deposits 100 WETH and receives 5,000 cWETH at an exchange rate of 0.02 WETH per cWETH
        assertTrue(weth.approve(address(wethMarket), deposit));
        assertEq(wethMarket.mint(deposit), 0); // Checks that mint returns zero

        // Alice enters the market so the Comptroller counts her deposit as collateral.
        uint256[] memory results = comptroller.enterMarkets(markets);
        assertEq(results[0], 0);

        // Alice wants to redeem 2,000 cWETH which buys back 2,000 × 0.02 = 40 WETH
        assertEq(wethMarket.redeem(redeemTokens), 0); // Checks that redeem returns 0
        vm.stopPrank();

        // Alice had 50 WETH in her wallet after depositing. The redemption adds 40 WETH, bringing her balance to 90 WETH.
        assertEq(weth.balanceOf(alice), 90e18);
        // The market held Alice’s 100 WETH deposit. It pays her 40 WETH, leaving 60 WETH in the market.
        assertEq(weth.balanceOf(address(wethMarket)), 60e18);
        // Alice started with 5,000 cWETH. Redeeming burns 2,000 cWETH, leaving her with 3,000 cWETH.
        assertEq(wethMarket.balanceOf(alice), 3_000e18);
        // Alice is the only supplier in this test, so the total supply equals her remaining balance.
        assertEq(wethMarket.totalSupply(), 3_000e18);

        // The remaining 60 WETH supports $90,000 of borrowing at a 75% collateral factor.
        (uint256 errorCode, uint256 liquidity, uint256 shortfall) = comptroller.getAccountLiquidity(alice);
        assertEq(errorCode, 0);

        // means Alice has $90,000 in available borrowing power. 
        // Her 3,000 cWETH represent 60 WETH.
        //  At $2,000 per WETH, that collateral is worth $120,000. 
        // The 75% collateral factor gives her $90,000 in borrowing power, and she has zero debt.
        assertEq(liquidity, 90_000e18);
        assertEq(shortfall, 0);
    }

    ///////////////////////////////////
    //         redeemUnderlying      //
    ///////////////////////////////////
    // Alice deposits 100 WETH as collateral and redeems 40 WETH.
    function test_RedeemUnderlyingPaysExactWETHBurnsCTokensAndReducesCollateral() public {
        weth.mint(alice, 150e18);

        uint256 deposit = 100e18;
        uint256 redeemAmount = 40e18; // WETH
        address[] memory markets = new address[](1);
        markets[0] = address(wethMarket);

        vm.startPrank(alice);
        assertTrue(weth.approve(address(wethMarket), deposit));
        assertEq(wethMarket.mint(deposit), 0);
        uint256[] memory results = comptroller.enterMarkets(markets);
        assertEq(results[0], 0);

        // Alice requests 40 WETH. At 0.02 WETH per cWETH, the market burns 2,000 cWETH.
        assertEq(wethMarket.redeemUnderlying(redeemAmount), 0);
        vm.stopPrank();

        assertEq(weth.balanceOf(alice), 90e18);
        assertEq(weth.balanceOf(address(wethMarket)), 60e18);
        assertEq(wethMarket.balanceOf(alice), 3_000e18);
        assertEq(wethMarket.totalSupply(), 3_000e18);

        // The remaining 60 WETH supports $90,000 of borrowing at a 75% collateral factor.
        (uint256 errorCode, uint256 liquidity, uint256 shortfall) = comptroller.getAccountLiquidity(alice);
        assertEq(errorCode, 0);
        assertEq(liquidity, 90_000e18);
        assertEq(shortfall, 0);
    }

    ///////////////////////////
    //         borrow        //
    ///////////////////////////
    // verifies that Alice can deposit WETH as collateral and borrow USDC.
    function test_BorrowTransfersUnderlyingAndRecordsDebt() public {
        
        
        uint256 usdcSupply = 100_000e6;
        // Bob receives 100,000 USDC 
        usdc.mint(bob, usdcSupply);

        // Bob deposits 100,000 USDC into the protocol
        vm.startPrank(bob);
        assertTrue(usdc.approve(address(usdcMarket), usdcSupply));
        assertEq(usdcMarket.mint(usdcSupply), 0);
        vm.stopPrank();

        // 100,000 USDC ÷ 0.02 USDC per cUSDC = 5,000,000 cUSDC
        assertEq(usdcMarket.balanceOf(bob), 5_000_000e8); // cUSDC (cUSDC has 8 decimals)

        // Alice receives 150 WETH
        weth.mint(alice, 150e18);

        uint256 wethDeposit = 100e18; // WETH
        uint256 borrowAmount = 80_000e6; // USDC
        address[] memory markets = new address[](1);
        markets[0] = address(wethMarket);

        // Alice deposits 100 WETH
        vm.startPrank(alice);
        assertTrue(weth.approve(address(wethMarket), wethDeposit));
        assertEq(wethMarket.mint(wethDeposit), 0);

        // Alice pledges her 100 WETH deposit as collateral.
        uint256[] memory results = comptroller.enterMarkets(markets);
        assertEq(results[0], 0);
        // Alice borrows 80,000 USDC
        assertEq(usdcMarket.borrow(borrowAmount), 0);
        vm.stopPrank();

        // Alice started with 150 WETH and deposited 100 WETH, leaving 50 WETH in her wallet.
        assertEq(weth.balanceOf(alice), 50e18);
        // The WETH market holds Alice’s 100 WETH deposit.
        assertEq(weth.balanceOf(address(wethMarket)), wethDeposit);
        // Alice holds 5,000 cWETH from her deposit. 
        // At 0.02 WETH per cWETH, 100 ÷ 0.02 = 5,000.
        assertEq(wethMarket.balanceOf(alice), 5_000e18);
        // Alice owes zero WETH. Her loan is in USDC.
        assertEq(wethMarket.borrowBalanceStored(alice), 0);
        // Alice’s wallet received the full 80,000 USDC she borrowed.
        assertEq(usdc.balanceOf(alice), borrowAmount);
        // Bob supplied 100,000 USDC. 
        // The market paid out 80,000 USDC, leaving 20,000 USDC in cash.
        assertEq(usdc.balanceOf(address(usdcMarket)), 20_000e6);
        // The USDC market records 80,000 USDC of debt for Alice.
        assertEq(usdcMarket.borrowBalanceStored(alice), borrowAmount);
        // The USDC market has 80,000 USDC of total outstanding debt because Alice is its only borrower in this test.
        assertEq(usdcMarket.totalBorrows(), borrowAmount);

        (uint256 errorCode, uint256 liquidity, uint256 shortfall) = comptroller.getAccountLiquidity(alice);
        assertEq(errorCode, 0);
        // Alice has $70,000 in remaining borrowing power. 
        // Her collateral supports 100 WETH × $2,000 × 75% = $150,000 in borrowing. 
        // Her USDC debt uses $80,000 of that limit.
        assertEq(liquidity, 70_000e18); // $150,000 - $80,000 = $70,000
        assertEq(shortfall, 0);
    }

    ////////////////////////////////
    //         repayBorrow        //
    ////////////////////////////////
    function test_RepayBorrowReturnsUSDCAndReducesDebt() public {
        uint256 usdcSupply = 100_000e6; // USDC
        // Mints 100,000 USDC to Bob
        usdc.mint(bob, usdcSupply);
        // Bob funds the USDC market by supplying 100,000 USDC.
        vm.startPrank(bob);
        assertTrue(usdc.approve(address(usdcMarket), usdcSupply));
        assertEq(usdcMarket.mint(usdcSupply), 0);
        vm.stopPrank();

        // Mints 150 WETH to Alice
        weth.mint(alice, 150e18);
        uint256 wethDeposit = 100e18;
        uint256 borrowAmount = 80_000e6;
        uint256 repayAmount = 30_000e6;
        address[] memory markets = new address[](1);
        markets[0] = address(wethMarket);

        vm.startPrank(alice);
        // Alice deposits 100 WETH and receives 5,000 cWETH
        assertTrue(weth.approve(address(wethMarket), wethDeposit));
        assertEq(wethMarket.mint(wethDeposit), 0);
        // Alice pledges her 100 WETH deposit as collateral
        uint256[] memory results = comptroller.enterMarkets(markets);
        assertEq(results[0], 0);
        // Alice borrows 80,000 USDC
        assertEq(usdcMarket.borrow(borrowAmount), 0);

        // Alice repays 30,000 USDC in the same block, so her debt has accrued zero interest.
        assertTrue(usdc.approve(address(usdcMarket), repayAmount));
        assertEq(usdcMarket.repayBorrow(repayAmount), 0);
        vm.stopPrank();

        // Alice received 80,000 USDC when she borrowed and paid back 30,000 USDC. 
        // She has 50,000 USDC left in her wallet.
        assertEq(usdc.balanceOf(alice), 50_000e6);
        // Bob supplied 100,000 USDC. 
        // The market lent Alice 80,000 USDC, leaving 20,000 USDC in cash. 
        // Her repayment brings that cash balance to 50,000 USDC.
        assertEq(usdc.balanceOf(address(usdcMarket)), 50_000e6);
        // Alice still owes 50,000 USDC 
        // because the repayment reduced her 80,000 USDC debt by 30,000 USDC.
        assertEq(usdcMarket.borrowBalanceStored(alice), 50_000e6);
        // The market has 50,000 USDC in total outstanding loans. 
        // Alice is the only borrower in this test, so the total equals her remaining debt.
        assertEq(usdcMarket.totalBorrows(), 50_000e6);
        // Alice still holds the 5,000 cWETH she received for depositing 100 WETH. 
        // Her collateral stays in place during the repayment.
        assertEq(wethMarket.balanceOf(alice), 5_000e18);

        // Alice's $150,000 collateral limit minus $50,000 of remaining debt leaves $100,000 available.
        (uint256 errorCode, uint256 liquidity, uint256 shortfall) = comptroller.getAccountLiquidity(alice);
        assertEq(errorCode, 0);
        // Alice has $100,000 in remaining borrowing power. 
        // Her collateral supports 100 WETH × $2,000 × 75% = $150,000, 
        // and her remaining USDC debt uses $50,000 of that limit.
        assertEq(liquidity, 100_000e18);
        assertEq(shortfall, 0);
    }

    ////////////////////////////////////
    //         liquidateBorrow        //
    ////////////////////////////////////
    // checks that a liquidator can repay part of Alice’s USDC debt and receive some of her WETH collateral as cWETH
    function test_LiquidateBorrowRepaysUSDCDebtAndSeizesCWETH() public {
        uint256 usdcSupply = 100_000e6;
        // 100,000 USDC are minted to Bob
        usdc.mint(bob, usdcSupply);

        // Bob supplies 100,000 USDC to the market
        vm.startPrank(bob);
        assertTrue(usdc.approve(address(usdcMarket), usdcSupply));
        assertEq(usdcMarket.mint(usdcSupply), 0);
        vm.stopPrank();

        uint256 wethDeposit = 100e18; // WETH
        uint256 borrowAmount = 80_000e6; // USDC

        // 100 WETH are minted to Alice
        weth.mint(alice, wethDeposit);
        address[] memory markets = new address[](1);
        markets[0] = address(wethMarket);

        vm.startPrank(alice);
        // Alice deposits 100 WETH, receives 5,000 cWETH
        assertTrue(weth.approve(address(wethMarket), wethDeposit));
        assertEq(wethMarket.mint(wethDeposit), 0);
        // Alice puts up her 100 WETH deposit as collateral
        uint256[] memory results = comptroller.enterMarkets(markets);
        assertEq(results[0], 0);
        // Alice borrows 80,000 USDC.
        assertEq(usdcMarket.borrow(borrowAmount), 0);
        vm.stopPrank();

        // WETH price falls to $1,000
        // At $1,000 per WETH, Alice's collateral supports $75,000 against $80,000 of debt.
        oracle.setUnderlyingPrice(address(wethMarket), 1_000e18);        
        
        (uint256 errorCode, uint256 liquidity, uint256 shortfall) = comptroller.getAccountLiquidity(alice);
        assertEq(errorCode, 0);
        assertEq(liquidity, 0);
        // At the new price of $1,000 per WETH, her 100 WETH is worth $100,000. 
        // The Comptroller applies the 75% collateral factor, so her borrowing limit is $75,000. 
        // She still owes $80,000 in USDC, giving her a shortfall of $80,000 − $75,000 = $5,000.
        assertEq(shortfall, 5_000e18);

        // The 50% close factor allows the liquidator to repay up to 40,000 USDC.
        
        uint256 repayAmount = 40_000e6; // USDC
        // 40,000 USDC are minted to the liquidator
        usdc.mint(liquidator, repayAmount);

        vm.startPrank(liquidator);
        // The liquidator repays 40,000 USDC. He cannot repay more, because
        // the 50% close factor allows repayment of up to half of Alice’s debt.
        assertTrue(usdc.approve(address(usdcMarket), repayAmount));
        assertEq(usdcMarket.liquidateBorrow(alice, repayAmount, address(wethMarket)), 0);
        vm.stopPrank();

        // The liquidator started with 40,000 USDC and spent all of it on the repayment.
        assertEq(usdc.balanceOf(liquidator), 0);

        // Alice still has the 80,000 USDC she borrowed. 
        // The repayment came from the liquidator’s wallet.
        assertEq(usdc.balanceOf(alice), borrowAmount);
        // The market had 20,000 USDC after lending to Alice. 
        // The repayment brings its cash balance to 60,000 USDC.
        assertEq(usdc.balanceOf(address(usdcMarket)), 60_000e6);
        // Alice’s debt falls from 80,000 USDC to 40,000 USDC.
        assertEq(usdcMarket.borrowBalanceStored(alice), 40_000e6);
        // Alice is the only borrower in this test, 
        // so the market’s total outstanding debt equals her remaining debt.
        assertEq(usdcMarket.totalBorrows(), 40_000e6);

        // -- Seized cWETH and protocol reserves --
        // Each cWETH represents 0.02 WETH. 
        // At the new WETH price of $1,000, each cWETH is worth $20. 
        // The 8% liquidation incentive makes the collateral seizure worth 40,000 × 1.08 = $43,200, or 2,160 cWETH. 
        // The protocol burns 2.8% of that amount, which is 60.48 cWETH.

        // Alice started with 5,000 cWETH and lost 2,160 cWETH, leaving her with 2,840.
        assertEq(wethMarket.balanceOf(alice), 2_840e18);
        // The liquidator receives 2,160 − 60.48 = 2,099.52 cWETH
        assertEq(wethMarket.balanceOf(liquidator), 2_099.52e18);
        // Burning the protocol’s 60.48 cWETH reduces the total supply from 5,000 to 4,939.52 cWETH.
        assertEq(wethMarket.totalSupply(), 4_939.52e18);
        // The market adds the burned cWETH’s underlying value to reserves. 
        // 60.48 cWETH × 0.02 WETH per cWETH = 1.2096 WETH.
        assertEq(wethMarket.totalReserves(), 1.2096e18);

        // Alice's remaining collateral supports $42,600 against $40,000 of debt.
        (errorCode, liquidity, shortfall) = comptroller.getAccountLiquidity(alice);
        assertEq(errorCode, 0);
        // Alice has $2,600 in available borrowing power. 
        // Her 2,840 cWETH represent 56.8 WETH. 
        // At $1,000 per WETH and a 75% collateral factor, that supports $42,600 in borrowing. 
        // Subtracting her $40,000 debt leaves $2,600.
        assertEq(liquidity, 2_600e18);
        assertEq(shortfall, 0);
    }

    ///////////////////////////////
    //         transfer          //
    ///////////////////////////////
    // checks that Alice can’t transfer cWETH she’s using as collateral once her debt exceeds her borrowing limit.
    function test_TransferRevertsWhenBorrowerIsUnderwater() public {
        uint256 usdcSupply = 100_000e6;
        // 100,000 USDC minted to Bob
        usdc.mint(bob, usdcSupply);

        // Bob supplies 100,000 USDC to the market
        vm.startPrank(bob);
        assertTrue(usdc.approve(address(usdcMarket), usdcSupply));
        assertEq(usdcMarket.mint(usdcSupply), 0);
        vm.stopPrank();

        uint256 wethDeposit = 100e18; // WETH
        uint256 borrowAmount = 80_000e6; // USDC

        // 100 WETH are minted to Alice
        weth.mint(alice, wethDeposit);
        address[] memory markets = new address[](1);
        markets[0] = address(wethMarket);

        vm.startPrank(alice);
        // Alice deposits 100 WETH, receives 5,000 cWETH
        assertTrue(weth.approve(address(wethMarket), wethDeposit));
        assertEq(wethMarket.mint(wethDeposit), 0);
        // Alices puts up her 100 WETH deposits as collateral
        uint256[] memory results = comptroller.enterMarkets(markets);
        assertEq(results[0], 0);
        // Alice borrows 80,000 USDC.
        assertEq(usdcMarket.borrow(borrowAmount), 0);
        vm.stopPrank();

        // WETH drops from $2,000 to $1,000. 
        oracle.setUnderlyingPrice(address(wethMarket), 1_000e18);
        (uint256 errorCode, uint256 liquidity, uint256 shortfall) = comptroller.getAccountLiquidity(alice);
        assertEq(errorCode, 0);
        assertEq(liquidity, 0);
        // At the new price WETH, 
        // Alice’s borrowing limit is 100 WETH × $1,000 × 75% = $75,000. She still owes $80,000,
        // so Alice has $5,000 shortfall before the transfer
        assertEq(shortfall, 5_000e18);

        // Alice tries to send Bob 100 cWETH, 
        // that would remove collateral from a position that’s already underwater,
        // so it reverts
        vm.expectRevert("Comptroller: insufficient liquidity after transfer");
        vm.prank(alice);
        wethMarket.transfer(bob, 100e18);

        // Alice still holds 5,000 cWETH
        assertEq(wethMarket.balanceOf(alice), 5_000e18);
        // Bob receives zero cWETH
        assertEq(wethMarket.balanceOf(bob), 0);
        // Alice still owes 80,000 USDC.
        assertEq(usdcMarket.borrowBalanceStored(alice), borrowAmount);
    }

    // checks that Alice can transfer some of her cWETH 
    // while keeping enough collateral to cover her USDC loan.
    function test_TransferSucceedsWhenRemainingCollateralCoversDebt() public {
        uint256 usdcSupply = 100_000e6;
        // 100,000 USDC are minted to Bob
        usdc.mint(bob, usdcSupply);

        // Bob supplies 100,000 USDC to the market
        vm.startPrank(bob);
        assertTrue(usdc.approve(address(usdcMarket), usdcSupply));
        assertEq(usdcMarket.mint(usdcSupply), 0);
        vm.stopPrank();

        uint256 wethDeposit = 100e18; // WETH
        uint256 borrowAmount = 80_000e6; // USDC
        uint256 transferAmount = 100e18; // cWETH

        // 100 WETH are minted to Alice
        weth.mint(alice, wethDeposit);
        address[] memory markets = new address[](1);
        markets[0] = address(wethMarket);

        vm.startPrank(alice);
        // Alice deposits 100 WETH, receives 5,000 cWETH
        assertTrue(weth.approve(address(wethMarket), wethDeposit));
        assertEq(wethMarket.mint(wethDeposit), 0);

        // Alice pledges her 100 WETH as collateral
        uint256[] memory results = comptroller.enterMarkets(markets);
        assertEq(results[0], 0);
        // Alice borrows 80,000 USDC.
        assertEq(usdcMarket.borrow(borrowAmount), 0);

        // Alice's $150,000 borrowing limit minus $80,000 of debt leaves $70,000 available.
        (uint256 errorCode, uint256 liquidity, uint256 shortfall) = comptroller.getAccountLiquidity(alice);
        assertEq(errorCode, 0);
        assertEq(liquidity, 70_000e18);
        assertEq(shortfall, 0);

        // At $2,000 per WETH, Alice can transfer 100 cWETH and still cover her USDC debt.
        assertTrue(wethMarket.transfer(bob, transferAmount));
        vm.stopPrank();

        // Allice balance falls from 5,000 cWETH to 4,900 cWETH
        assertEq(wethMarket.balanceOf(alice), 4_900e18);
        // Bob receives 100 cWETH
        assertEq(wethMarket.balanceOf(bob), transferAmount);
        // Alice still owes 80,000 USDC.
        assertEq(usdcMarket.borrowBalanceStored(alice), borrowAmount);

        // The transfer succeeds because Alice’s remaining 4,900 cWETH represent 98 WETH. 
        // At $2,000 per WETH and a 75% collateral factor, that supports 98 × $2,000 × 75% = $147,000 in borrowing. 
        // After subtracting her $80,000 debt, the Comptroller reports $67,000 in available borrowing power
        (errorCode, liquidity, shortfall) = comptroller.getAccountLiquidity(alice);
        assertEq(errorCode, 0);
        assertEq(liquidity, 67_000e18);
        assertEq(shortfall, 0);
    }


}
