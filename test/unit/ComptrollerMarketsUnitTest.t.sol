// SPDX-License-Identifier: BSD-3-Clause
pragma solidity 0.8.35;

import {Test} from "forge-std/Test.sol";
import {ComptrollerMarkets} from "../../src/ComptrollerMarkets.sol";
import {PriceOracle} from "../../src/PriceOracle.sol";
import {SimplePriceOracle} from "../../src/SimplePriceOracle.sol";
import {CTokenInterface} from "../../src/interfaces/CTokenInterface.sol";

contract ComptrollerMarketsHarness is ComptrollerMarkets {
    function addToMarketInternalForTest(address cToken, address borrower) external returns (uint256) {
        return _addToMarketInternal(cToken, borrower);
    }

    function isMember(address cToken, address account) external view returns (bool) {
        return markets[cToken].accountMembership[account];
    }

    function assetCount(address account) external view returns (uint256) {
        return accountAssets[account].length;
    }

    // Let exitMarket proceed with a successful liquidity check and zero shortfall.
    function _getHypotheticalAccountLiquidityInternal(address, address, uint256, uint256)
        internal
        pure
        override
        returns (uint256, uint256, uint256)
    {
        return (0, 0, 0);
    }
}

contract MarketSnapshotStub is CTokenInterface {
    function getAccountSnapshot(address) external pure override returns (uint256, uint256, uint256, uint256) {
        // Successful snapshot with 10 cTokens, zero debt, and a 1:1 exchange rate.
        return (0, 10e18, 0, 1e18);
    }

    function accrueInterest() external pure override returns (uint256) {
        revert("MarketSnapshotStub: unexpected accrueInterest");
    }

    function seize(address, address, uint256) external pure override returns (uint256) {
        revert("MarketSnapshotStub: unexpected seize");
    }
}

contract ComptrollerMarketsUnitTest is Test {
    ComptrollerMarketsHarness private comptroller;
    address private borrower;
    address private firstMarket;
    address private secondMarket;

    function setUp() public {
        comptroller = new ComptrollerMarketsHarness();
        borrower = makeAddr("borrower");
        firstMarket = makeAddr("firstMarket");
        secondMarket = makeAddr("secondMarket");
    }

    ///////////////////////////////
    //         _setOracle        //
    ///////////////////////////////
    function test_SetOracle() public {
        PriceOracle newOracle = new SimplePriceOracle();
        comptroller._setOracle(newOracle);

        assertEq(address(comptroller.oracle()), address(newOracle));
    }

    ////////////////////////////////////
    //         _setCloseFactor        //
    ////////////////////////////////////
    function test_SetCloseFactorUpdatesMaximumRepaymentFraction() public {
        comptroller._setCloseFactor(0.6e18);
        assertEq(comptroller.closeFactorMantissa(), 0.6e18);
    }

    ////////////////////////////////////////////
    //         _setLiquidationIncentive       //
    ////////////////////////////////////////////
    function test_SetLiquidationIncentiveUpdatesMultiplier() public {
        comptroller._setLiquidationIncentive(1.1e18);
        assertEq(comptroller.liquidationIncentiveMantissa(), 1.1e18);
    }

    //////////////////////////////////
    //         _supportMarket       //
    //////////////////////////////////
    function test_SupportMarketListsMarketWithZeroCollateralFactor() public {
        comptroller._supportMarket(firstMarket);

        (bool isListed, uint256 collateralFactor) = comptroller.markets(firstMarket);
        assertTrue(isListed);
        assertEq(collateralFactor, 0);
    }
    
    ////////////////////////////////////////
    //         _setCollateralFactor       //
    ////////////////////////////////////////
    function test_SetCollateralFactorUpdatesListedMarketWithPrice() public {
        SimplePriceOracle oracle = new SimplePriceOracle();
        oracle.setUnderlyingPrice(firstMarket, 2e18);
        comptroller._setOracle(oracle);
        comptroller._supportMarket(firstMarket);
        
        comptroller._setCollateralFactor(firstMarket, 0.75e18);

        (, uint256 collateralFactor) = comptroller.markets(firstMarket);
        assertEq(collateralFactor, 0.75e18);
    }

    ///////////////////////////////////////
    //         addToMarketInternal       //
    ///////////////////////////////////////
    //  Checks that addToMarketInternal adds the markets into accountAssets 
    // and accountMembership for the borrower
    function test_AddToMarketInternalRecordsMembershipOnce() public {
        // Sets isListed = true on the market
        comptroller._supportMarket(firstMarket);

        assertEq(comptroller.addToMarketInternalForTest(firstMarket, borrower), 0);

        assertTrue(comptroller.isMember(firstMarket, borrower));
        assertEq(comptroller.assetCount(borrower), 1);
        assertEq(comptroller.accountAssets(borrower, 0), firstMarket);
    }

    ////////////////////////////////
    //         enterMarkets       //
    ////////////////////////////////
    // Checks that enterMarkets adds the 2 markets into accountAssets and accountMembership for the borrower
    function test_EnterMarketsAddsBothMarketsToCaller() public {
        // Sets isListed = true on the markets
        comptroller._supportMarket(firstMarket);
        comptroller._supportMarket(secondMarket);

        address[] memory marketsToEnter = new address[](2);
        marketsToEnter[0] = firstMarket;
        marketsToEnter[1] = secondMarket;
        
        vm.prank(borrower);
        uint256[] memory results = comptroller.enterMarkets(marketsToEnter);

        assertEq(results.length, 2);
        assertEq(results[0], 0);
        assertEq(results[1], 0);
        assertTrue(comptroller.isMember(firstMarket, borrower));
        assertTrue(comptroller.isMember(secondMarket, borrower));
        assertEq(comptroller.assetCount(borrower), 2);
        assertEq(comptroller.accountAssets(borrower, 0), firstMarket);
        assertEq(comptroller.accountAssets(borrower, 1), secondMarket);
    }

    ////////////////////////////////
    //         exitMarket       //
    ////////////////////////////////

    // Checks that exitMarket removes the market from accountMembership  and
    // from accountAssets of the borrower
    function test_ExitMarketRemovesMembershipAndKeepsRemainingAsset() public {
        address marketToExit = address(new MarketSnapshotStub());

        // Sets isListed = true on the markets
        comptroller._supportMarket(marketToExit);
        comptroller._supportMarket(secondMarket);

        address[] memory marketsToEnter = new address[](2);
        marketsToEnter[0] = marketToExit;
        marketsToEnter[1] = secondMarket;

        vm.prank(borrower);
        comptroller.enterMarkets(marketsToEnter);
        
        vm.prank(borrower);
        uint256 result = comptroller.exitMarket(marketToExit);

        assertEq(result, 0);
        assertFalse(comptroller.isMember(marketToExit, borrower));
        assertTrue(comptroller.isMember(secondMarket, borrower));
        assertEq(comptroller.assetCount(borrower), 1);
        // Swap-and-pop moves the remaining market into the first slot.
        assertEq(comptroller.accountAssets(borrower, 0), secondMarket);
    }
}
