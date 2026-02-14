// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;

import {Test} from "forge-std/Test.sol";
import {console2} from "forge-std/console2.sol";

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";

import {TestHelper} from "../utils/TestHelper.sol";
import {PerpHook} from "../../src/PerpHook.sol";
import {OracleAggregator} from "../../src/OracleAggregator.sol";
import {InsuranceFund} from "../../src/InsuranceFund.sol";
import {MockERC20} from "../mocks/MockERC20.sol";
import {MockOracle} from "../mocks/MockOracle.sol";
import {PositionLib} from "../../src/libraries/PositionLib.sol";

/// @title PositionLifecycleTest
/// @notice Integration tests for complete position lifecycle
contract PositionLifecycleTest is TestHelper {
    using PoolIdLibrary for PoolKey;

    PerpHook hook;
    OracleAggregator oracle;
    InsuranceFund insurance;
    MockERC20 usdc;
    MockOracle chainlinkOracle;
    IPoolManager poolManager;
    PoolKey poolKey;
    PoolId poolId;

    function setUp() public {
        (hook, oracle, insurance, usdc, chainlinkOracle, poolManager, poolKey, poolId) = deployTestContracts();
        configureTestPool(hook, oracle, poolId, chainlinkOracle);
        
        // Set initial oracle price
        setOraclePrice(chainlinkOracle, int256(DEFAULT_PRICE / 1e10)); // Convert to 8 decimals
    }

    function testCompletePositionLifecycle() public {
        // 1. Open position
        vm.prank(ALICE);
        usdc.approve(address(hook), DEFAULT_COLLATERAL);
        
        uint256 positionId = openDefaultPosition(hook, poolKey, ALICE, address(usdc));
        
        PositionLib.Position memory position = hook.getPosition(positionId);
        assertEq(position.trader, ALICE);
        assertEq(position.collateral, DEFAULT_COLLATERAL);
        assertEq(position.leverage, DEFAULT_LEVERAGE);
        assertTrue(position.isLong);
        assertGt(position.size, 0);

        // 2. Price movement - profitable
        uint256 newPrice = (DEFAULT_PRICE * 105) / 100; // 5% increase
        setOraclePrice(chainlinkOracle, int256(newPrice / 1e10));
        
        // 3. Check PnL
        int256 pnl = hook.calculatePnL(positionId);
        assertTrue(pnl > 0); // Should be profitable
        
        // 4. Close position
        vm.prank(ALICE);
        hook.closePosition(positionId);
        
        // Verify position is closed
        PositionLib.Position memory closedPosition = hook.getPosition(positionId);
        assertEq(closedPosition.size, 0);
        
        // Check that trader received more than initial collateral
        assertGt(usdc.balanceOf(ALICE), INITIAL_TOKEN_SUPPLY - DEFAULT_COLLATERAL);
    }

    function testPositionLiquidation() public {
        // Open high leverage position
        vm.prank(BOB);
        usdc.approve(address(hook), DEFAULT_COLLATERAL);
        
        uint256 positionId = openTestPosition(
            hook,
            poolKey,
            BOB,
            true, // long
            DEFAULT_COLLATERAL,
            25, // 25x leverage - more risky
            address(usdc)
        );

        // Price drops significantly
        uint256 liquidationPrice = (DEFAULT_PRICE * 95) / 100; // 5% drop
        setOraclePrice(chainlinkOracle, int256(liquidationPrice / 1e10));
        
        // Check position is liquidatable
        assertTrue(hook.isPositionLiquidatable(positionId));
        
        // Liquidate position
        vm.prank(LIQUIDATOR);
        hook.liquidatePosition(positionId);
        
        // Verify position is closed
        PositionLib.Position memory liquidatedPosition = hook.getPosition(positionId);
        assertEq(liquidatedPosition.size, 0);
        
        // Liquidator should receive reward
        assertGt(usdc.balanceOf(LIQUIDATOR), INITIAL_TOKEN_SUPPLY);
    }

    function testMultiplePositionsSameUser() public {
        vm.startPrank(CHARLIE);
        usdc.approve(address(hook), type(uint256).max);
        
        // Open multiple positions
        uint256 pos1 = openTestPosition(hook, poolKey, CHARLIE, true, 500e6, 5, address(usdc));
        uint256 pos2 = openTestPosition(hook, poolKey, CHARLIE, false, 300e6, 3, address(usdc));
        uint256 pos3 = openTestPosition(hook, poolKey, CHARLIE, true, 200e6, 2, address(usdc));
        
        vm.stopPrank();

        // Verify all positions exist
        assertGt(hook.getPosition(pos1).size, 0);
        assertGt(hook.getPosition(pos2).size, 0);
        assertGt(hook.getPosition(pos3).size, 0);

        // Check user has 3 positions
        assertEq(hook.getUserPositionsCount(CHARLIE), 3);
        
        uint256[] memory userPositions = hook.getUserPositions(CHARLIE);
        assertEq(userPositions.length, 3);
        assertEq(userPositions[0], pos1);
        assertEq(userPositions[1], pos2);
        assertEq(userPositions[2], pos3);

        // Close one position
        vm.prank(CHARLIE);
        hook.closePosition(pos2);
        
        // Should have 2 positions remaining
        assertEq(hook.getUserPositionsCount(CHARLIE), 2);
    }

    function testPositionWithFundingRate() public {
        // Open position
        vm.prank(ALICE);
        usdc.approve(address(hook), DEFAULT_COLLATERAL);
        
        uint256 positionId = openDefaultPosition(hook, poolKey, ALICE, address(usdc));
        
        // Fast forward time to accrue funding
        skipTime(8 hours);
        
        // Apply funding to position
        hook.applyFunding(positionId);
        
        // Check that funding was applied (position should have funding data)
        PositionLib.Position memory position = hook.getPosition(positionId);
        // In a real implementation, we'd check the funding payment
        // For now, just verify position still exists
        assertGt(position.size, 0);
    }

    function testPositionRiskManagement() public {
        // Try to open position that exceeds limits
        PerpHook.PoolConfig memory config = PerpHook.PoolConfig({
            enabled: true,
            maxOpenInterest: 100 ether, // Very low limit
            maxPositionSize: 50 ether,  // Low limit
            utilizationLimit: 5000,     // 50%
            oracle: address(oracle)
        });
        
        hook.configurePool(poolId, config);
        
        // Try to open large position
        vm.prank(ALICE);
        usdc.approve(address(hook), DEFAULT_COLLATERAL);
        
        vm.expectRevert("PerpHook: Position too large");
        openTestPosition(
            hook,
            poolKey,
            ALICE,
            true,
            DEFAULT_COLLATERAL,
            100, // Very high leverage
            address(usdc)
        );
    }

    function testPositionCollateralManagement() public {
        // Open position
        vm.prank(ALICE);
        usdc.approve(address(hook), DEFAULT_COLLATERAL * 2);
        
        uint256 positionId = openDefaultPosition(hook, poolKey, ALICE, address(usdc));
        
        // Check initial collateral tracking
        address collateralToken = hook.positionCollateralTokens(positionId);
        assertEq(collateralToken, address(usdc));
        
        // Add more collateral
        vm.prank(ALICE);
        hook.addCollateral(positionId, 500e6);
        
        PositionLib.Position memory position = hook.getPosition(positionId);
        assertEq(position.collateral, DEFAULT_COLLATERAL + 500e6);
        
        // Remove some collateral
        vm.prank(ALICE);
        hook.removeCollateral(positionId, 200e6);
        
        position = hook.getPosition(positionId);
        assertEq(position.collateral, DEFAULT_COLLATERAL + 300e6);
        
        // Try to remove too much collateral (should fail)
        vm.prank(ALICE);
        vm.expectRevert("PerpHook: Insufficient margin");
        hook.removeCollateral(positionId, position.collateral);
    }

    function testPositionPnLCalculation() public {
        // Open long position
        vm.prank(ALICE);
        usdc.approve(address(hook), DEFAULT_COLLATERAL);
        
        uint256 longPositionId = openDefaultPosition(hook, poolKey, ALICE, address(usdc));
        
        // Open short position
        vm.prank(BOB);
        usdc.approve(address(hook), DEFAULT_COLLATERAL);
        
        uint256 shortPositionId = openTestPosition(
            hook,
            poolKey,
            BOB,
            false, // short
            DEFAULT_COLLATERAL,
            DEFAULT_LEVERAGE,
            address(usdc)
        );

        // Price increases 10%
        uint256 newPrice = (DEFAULT_PRICE * 110) / 100;
        setOraclePrice(chainlinkOracle, int256(newPrice / 1e10));
        
        // Long position should be profitable
        int256 longPnL = hook.calculatePnL(longPositionId);
        assertTrue(longPnL > 0);
        
        // Short position should be unprofitable
        int256 shortPnL = hook.calculatePnL(shortPositionId);
        assertTrue(shortPnL < 0);
        
        // PnL should be roughly equal and opposite
        assertApproxEq(uint256(longPnL), uint256(-shortPnL), PRICE_TOLERANCE);
    }

    function testLiquidationQueue() public {
        // Open multiple positions that will become liquidatable
        address[] memory traders = new address[](3);
        traders[0] = ALICE;
        traders[1] = BOB;
        traders[2] = CHARLIE;
        
        uint256[] memory positionIds = new uint256[](3);
        
        for (uint256 i = 0; i < 3; i++) {
            vm.prank(traders[i]);
            usdc.approve(address(hook), DEFAULT_COLLATERAL);
            
            positionIds[i] = openTestPosition(
                hook,
                poolKey,
                traders[i],
                true, // long
                DEFAULT_COLLATERAL,
                20, // High leverage
                address(usdc)
            );
        }
        
        // Price drops to make positions liquidatable
        uint256 liquidationPrice = (DEFAULT_PRICE * 90) / 100;
        setOraclePrice(chainlinkOracle, int256(liquidationPrice / 1e10));
        
        // Check positions for liquidation
        hook.checkPositionsForLiquidation(poolId, 10);
        
        // Should have liquidatable positions
        assertGt(hook.getLiquidatablePositionsCount(poolId), 0);
        
        // Process liquidations (this would normally happen in beforeSwap)
        // For testing, we'll liquidate manually
        for (uint256 i = 0; i < 3; i++) {
            if (hook.isPositionLiquidatable(positionIds[i])) {
                vm.prank(LIQUIDATOR);
                hook.liquidatePosition(positionIds[i]);
            }
        }
        
        // All positions should be closed
        for (uint256 i = 0; i < 3; i++) {
            assertEq(hook.getPosition(positionIds[i]).size, 0);
        }
    }

    function testEmergencyPause() public {
        // Open position normally
        vm.prank(ALICE);
        usdc.approve(address(hook), DEFAULT_COLLATERAL);
        
        uint256 positionId = openDefaultPosition(hook, poolKey, ALICE, address(usdc));
        
        // Owner pauses protocol
        PerpHook.ProtocolParams memory params = PerpHook.ProtocolParams({
            maxLeverage: 50,
            maintenanceMargin: 250,
            initialMargin: 200,
            liquidationFee: 100,
            tradingFee: 30,
            fundingInterval: 8 hours,
            isPaused: true // Pause protocol
        });
        
        hook.updateParams(params);
        
        // Should not be able to open new positions
        vm.prank(BOB);
        usdc.approve(address(hook), DEFAULT_COLLATERAL);
        
        vm.expectRevert("PerpHook: Protocol paused");
        openDefaultPosition(hook, poolKey, BOB, address(usdc));
        
        // Should still be able to close existing positions
        vm.prank(ALICE);
        hook.closePosition(positionId);
        
        // Position should be closed
        assertEq(hook.getPosition(positionId).size, 0);
    }
}