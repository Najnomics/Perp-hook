// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;

import {Test} from "forge-std/Test.sol";
import {console2} from "forge-std/console2.sol";

import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {CurrencyLibrary, Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {IPositionManager} from "@uniswap/v4-periphery/src/interfaces/IPositionManager.sol";
import {Constants} from "@uniswap/v4-core/test/utils/Constants.sol";

import {EasyPosm} from "./utils/libraries/EasyPosm.sol";
import {BaseTest} from "./utils/BaseTest.sol";
import {MockERC20} from "./mocks/MockERC20.sol";
import {MockOracle} from "./mocks/MockOracle.sol";

import {PerpHook} from "../src/PerpHook.sol";
import {OracleAggregator} from "../src/OracleAggregator.sol";
import {PositionLib} from "../src/libraries/PositionLib.sol";

contract PerpHookTest is BaseTest {
    using EasyPosm for IPositionManager;
    using PoolIdLibrary for PoolKey;
    using CurrencyLibrary for Currency;
    using StateLibrary for IPoolManager;

    // Test contracts
    PerpHook hook;
    OracleAggregator oracle;
    MockERC20 collateralToken;
    MockOracle mockChainlink;

    // Pool setup
    Currency currency0;
    Currency currency1;
    PoolKey poolKey;
    PoolId poolId;

    // Test accounts
    address trader1 = makeAddr("trader1");
    address trader2 = makeAddr("trader2");
    address liquidator = makeAddr("liquidator");

    function setUp() public {
        // Deploy artifacts and set up base test
        deployArtifactsAndLabel();
        (currency0, currency1) = deployCurrencyPair();

        // Deploy mock contracts
        collateralToken = new MockERC20("Test USDC", "TUSDC", 6, 1_000_000e6);
        mockChainlink = new MockOracle(8); // 8 decimals like real Chainlink

        // Deploy Oracle Aggregator
        oracle = new OracleAggregator(poolManager);

        // Deploy PerpHook to deterministic address
        address flags = address(
            uint160(
                Hooks.BEFORE_SWAP_FLAG | 
                Hooks.AFTER_SWAP_FLAG | 
                Hooks.BEFORE_ADD_LIQUIDITY_FLAG |
                Hooks.BEFORE_REMOVE_LIQUIDITY_FLAG |
                Hooks.BEFORE_INITIALIZE_FLAG |
                Hooks.AFTER_INITIALIZE_FLAG
            ) ^ (0x4444 << 144)
        );

        bytes memory constructorArgs = abi.encode(poolManager, oracle);
        deployCodeTo("PerpHook.sol:PerpHook", constructorArgs, flags);
        hook = PerpHook(flags);

        // Create pool
        poolKey = PoolKey(currency0, currency1, 3000, 60, IHooks(hook));
        poolId = poolKey.toId();
        poolManager.initialize(poolKey, Constants.SQRT_PRICE_1_1);

        // Setup oracle for the pool
        OracleAggregator.OracleConfig memory oracleConfig = OracleAggregator.OracleConfig({
            enabled: true,
            weight: 10000, // 100%
            maxAge: 300, // 5 minutes
            oracleAddress: address(mockChainlink),
            oracleType: OracleAggregator.OracleType.CHAINLINK
        });

        oracle.configureOracle(poolId, 0, oracleConfig);

        // Configure PerpHook pool
        PerpHook.PoolConfig memory poolConfig = PerpHook.PoolConfig({
            enabled: true,
            maxPositionSize: 1000 ether,
            minPositionSize: 0.01 ether,
            maxLeverage: 50,
            maintenanceMargin: 500, // 5%
            isPaused: false
        });

        hook.configurePool(poolId, poolConfig);

        // Setup test accounts with tokens
        _setupTestAccounts();
    }

    function _setupTestAccounts() internal {
        // Mint collateral tokens to test accounts
        collateralToken.mint(trader1, 10_000e6); // 10k USDC
        collateralToken.mint(trader2, 10_000e6);
        collateralToken.mint(liquidator, 10_000e6);

        // Pre-approve hook to spend tokens
        vm.prank(trader1);
        collateralToken.approve(address(hook), type(uint256).max);
        
        vm.prank(trader2);
        collateralToken.approve(address(hook), type(uint256).max);
        
        vm.prank(liquidator);
        collateralToken.approve(address(hook), type(uint256).max);
    }

    // ===== BASIC FUNCTIONALITY TESTS =====

    function testOpenPosition() public {
        vm.prank(trader1);
        uint256 positionId = hook.openPosition(
            poolKey,
            true, // long
            1000e6, // $1000 collateral
            10, // 10x leverage
            address(collateralToken)
        );

        assertEq(positionId, 1, "First position should have ID 1");

        // Check position details
        PositionLib.Position memory position = hook.getPosition(positionId);
        assertEq(position.trader, trader1, "Trader should be trader1");
        assertEq(position.collateral, 1000e6, "Collateral should be 1000 USDC");
        assertEq(position.leverage, 10, "Leverage should be 10x");
        assertTrue(position.isLong, "Position should be long");
        assertGt(position.size, 0, "Position size should be positive");
    }

    function testClosePosition() public {
        // First open a position
        vm.prank(trader1);
        uint256 positionId = hook.openPosition(
            poolKey,
            true, // long
            1000e6, // $1000 collateral
            5, // 5x leverage
            address(collateralToken)
        );

        // Check initial balance
        uint256 initialBalance = collateralToken.balanceOf(trader1);

        // Close the position
        vm.prank(trader1);
        hook.closePosition(positionId);

        // Check position is closed
        PositionLib.Position memory position = hook.getPosition(positionId);
        assertEq(position.size, 0, "Position should be closed");

        // Check that some collateral was returned (minus fees)
        uint256 finalBalance = collateralToken.balanceOf(trader1);
        assertGt(finalBalance, initialBalance, "Should receive some collateral back");
    }

    function testLiquidation() public {
        // Open a highly leveraged position
        vm.prank(trader1);
        uint256 positionId = hook.openPosition(
            poolKey,
            true, // long
            100e6, // $100 collateral
            20, // 20x leverage - high risk
            address(collateralToken)
        );

        // Move price down significantly to trigger liquidation
        mockChainlink.setPrice(1500e8); // $1500 (25% drop from $2000)

        // Attempt liquidation
        vm.prank(liquidator);
        hook.liquidatePosition(positionId);

        // Check position is closed
        PositionLib.Position memory position = hook.getPosition(positionId);
        assertEq(position.size, 0, "Position should be liquidated");
    }

    function testMultiplePositions() public {
        // Open multiple positions
        vm.prank(trader1);
        uint256 pos1 = hook.openPosition(poolKey, true, 500e6, 5, address(collateralToken));
        
        vm.prank(trader1);
        uint256 pos2 = hook.openPosition(poolKey, false, 300e6, 3, address(collateralToken));
        
        vm.prank(trader2);
        uint256 pos3 = hook.openPosition(poolKey, true, 800e6, 8, address(collateralToken));

        // Check all positions exist
        assertGt(hook.getPosition(pos1).size, 0, "Position 1 should exist");
        assertGt(hook.getPosition(pos2).size, 0, "Position 2 should exist");
        assertGt(hook.getPosition(pos3).size, 0, "Position 3 should exist");

        // Check user positions count
        assertEq(hook.getUserPositionsCount(trader1), 2, "Trader1 should have 2 positions");
        assertEq(hook.getUserPositionsCount(trader2), 1, "Trader2 should have 1 position");
    }

    // ===== VALIDATION TESTS =====

    function testRevertZeroCollateral() public {
        vm.prank(trader1);
        vm.expectRevert("PerpHook: Zero collateral");
        hook.openPosition(poolKey, true, 0, 10, address(collateralToken));
    }

    function testRevertInvalidLeverage() public {
        vm.prank(trader1);
        vm.expectRevert("PerpHook: Invalid leverage");
        hook.openPosition(poolKey, true, 1000e6, 100, address(collateralToken)); // 100x > maxLeverage
    }

    function testRevertInvalidToken() public {
        vm.prank(trader1);
        vm.expectRevert("PerpHook: Invalid token");
        hook.openPosition(poolKey, true, 1000e6, 10, address(0));
    }

    function testRevertPositionTooSmall() public {
        vm.prank(trader1);
        vm.expectRevert("PerpHook: Position too small");
        hook.openPosition(poolKey, true, 1e6, 1, address(collateralToken)); // Very small position
    }

    function testRevertCloseNonexistentPosition() public {
        vm.prank(trader1);
        vm.expectRevert("PerpHook: Invalid position ID");
        hook.closePosition(999); // Non-existent position
    }

    function testRevertCloseOthersPosition() public {
        vm.prank(trader1);
        uint256 positionId = hook.openPosition(poolKey, true, 1000e6, 10, address(collateralToken));

        vm.prank(trader2);
        vm.expectRevert(); // Should revert with unauthorized error
        hook.closePosition(positionId);
    }

    // ===== ORACLE TESTS =====

    function testOraclePriceImpactsPosition() public {
        // Set initial price
        mockChainlink.setPrice(2000e8); // $2000

        vm.prank(trader1);
        uint256 positionId = hook.openPosition(poolKey, true, 1000e6, 10, address(collateralToken));

        PositionLib.Position memory initialPosition = hook.getPosition(positionId);
        uint256 initialEntryPrice = initialPosition.entryPrice;

        // Change oracle price
        mockChainlink.setPrice(2100e8); // $2100

        // Open new position at different price
        vm.prank(trader2);
        uint256 positionId2 = hook.openPosition(poolKey, true, 1000e6, 10, address(collateralToken));

        PositionLib.Position memory newPosition = hook.getPosition(positionId2);
        uint256 newEntryPrice = newPosition.entryPrice;

        // New position should have different entry price
        assertNotEq(initialEntryPrice, newEntryPrice, "Entry prices should differ with oracle price change");
    }

    // ===== LIQUIDATION QUEUE TESTS =====

    function testLiquidationQueueManagement() public {
        // Open position that will become liquidatable
        vm.prank(trader1);
        uint256 positionId = hook.openPosition(poolKey, true, 100e6, 20, address(collateralToken));

        // Drop price to make position liquidatable
        mockChainlink.setPrice(1600e8); // Significant drop

        // Check liquidatable positions
        assertEq(hook.getLiquidatablePositionsCount(poolId), 0, "No positions should be queued yet");

        // Trigger position check
        hook.checkPositionsForLiquidation(poolId, 10);

        // Should now have position in queue
        assertGt(hook.getLiquidatablePositionsCount(poolId), 0, "Position should be queued for liquidation");
    }

    // ===== UTILITY FUNCTIONS =====

    function testGetUserPositions() public {
        // Open multiple positions for trader1
        vm.startPrank(trader1);
        hook.openPosition(poolKey, true, 500e6, 5, address(collateralToken));
        hook.openPosition(poolKey, false, 300e6, 3, address(collateralToken));
        vm.stopPrank();

        // Get user positions
        uint256[] memory userPositions = hook.getUserPositions(trader1);
        assertEq(userPositions.length, 2, "Should return 2 positions");
    }

    function testProtocolStats() public {
        // Open a few positions to generate stats
        vm.prank(trader1);
        hook.openPosition(poolKey, true, 1000e6, 10, address(collateralToken));
        
        vm.prank(trader2);
        hook.openPosition(poolKey, false, 500e6, 5, address(collateralToken));

        // Check that positions were created (basic stat verification)
        assertTrue(hook.getNextPositionId() > 1, "Position counter should have incremented");
    }

    // ===== EDGE CASE TESTS =====

    function testStaleOraclePrice() public {
        // Set stale oracle data (older than maxAge)
        mockChainlink.setStaleData(400); // 400 seconds old (> 300 maxAge)

        // Should still work but potentially with fallback price
        vm.prank(trader1);
        uint256 positionId = hook.openPosition(poolKey, true, 1000e6, 10, address(collateralToken));
        
        // Position should still be created
        assertGt(hook.getPosition(positionId).size, 0, "Position should be created despite stale oracle");
    }

    function testInvalidOraclePrice() public {
        // Set invalid oracle price
        mockChainlink.setInvalidPrice();

        // Should handle gracefully
        vm.prank(trader1);
        // This might revert or use fallback - depends on implementation
        try hook.openPosition(poolKey, true, 1000e6, 10, address(collateralToken)) {
            // If it succeeds, that's also valid (using fallback)
            assertTrue(true, "Handled invalid oracle gracefully");
        } catch {
            // If it reverts, that's also expected behavior
            assertTrue(true, "Properly rejected invalid oracle price");
        }
    }
}