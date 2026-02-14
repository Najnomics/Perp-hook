// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;

import {Test} from "forge-std/Test.sol";
import {console2} from "forge-std/console2.sol";

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Currency, CurrencyLibrary} from "@uniswap/v4-core/src/types/Currency.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {Constants} from "@uniswap/v4-core/test/utils/Constants.sol";

import {PerpHook} from "../../src/PerpHook.sol";
import {OracleAggregator} from "../../src/OracleAggregator.sol";
import {InsuranceFund} from "../../src/InsuranceFund.sol";
import {MockERC20} from "../mocks/MockERC20.sol";
import {MockOracle} from "../mocks/MockOracle.sol";
import {PositionLib} from "../../src/libraries/PositionLib.sol";

/// @title TestHelper
/// @notice Helper contract for PerpHook testing
contract TestHelper is Test {
    using PoolIdLibrary for PoolKey;
    using CurrencyLibrary for Currency;

    // Standard test accounts
    address public constant ALICE = address(0xABCD);
    address public constant BOB = address(0xBEEF);
    address public constant CHARLIE = address(0xCAFE);
    address public constant LIQUIDATOR = address(0xDEAD);

    // Common test values
    uint256 public constant DEFAULT_COLLATERAL = 1000e6; // 1000 USDC
    uint256 public constant DEFAULT_LEVERAGE = 10;
    uint256 public constant DEFAULT_PRICE = 2000e18; // $2000
    uint256 public constant INITIAL_TOKEN_SUPPLY = 1_000_000e6; // 1M tokens

    // Test tolerances
    uint256 public constant PRICE_TOLERANCE = 1e16; // 1%
    uint256 public constant PNL_TOLERANCE = 1e15; // 0.1%

    /// @notice Setup test environment with common contracts
    function deployTestContracts() public returns (
        PerpHook hook,
        OracleAggregator oracle,
        InsuranceFund insurance,
        MockERC20 usdc,
        MockOracle chainlinkOracle,
        IPoolManager poolManager,
        PoolKey poolKey,
        PoolId poolId
    ) {
        // Deploy mock tokens
        usdc = new MockERC20("USD Coin", "USDC", 6, INITIAL_TOKEN_SUPPLY);
        
        // Deploy mock oracle
        chainlinkOracle = new MockOracle(8);
        
        // For testing, we'll use a mock pool manager
        poolManager = IPoolManager(address(0x1234)); // Mock address
        
        // Deploy oracle aggregator
        oracle = new OracleAggregator(poolManager);
        
        // Deploy insurance fund
        insurance = new InsuranceFund();
        
        // Deploy PerpHook (this would need CREATE2 for deterministic address)
        hook = new PerpHook(poolManager, oracle, insurance);
        
        // Create test pool key
        poolKey = PoolKey({
            currency0: Currency.wrap(address(0)), // ETH
            currency1: Currency.wrap(address(usdc)),
            fee: 3000, // 0.3%
            tickSpacing: 60,
            hooks: IHooks(address(hook))
        });
        
        poolId = poolKey.toId();
        
        // Setup test accounts with tokens
        _setupTestAccounts(usdc);
        
        return (hook, oracle, insurance, usdc, chainlinkOracle, poolManager, poolKey, poolId);
    }

    /// @notice Setup test accounts with tokens and approvals
    function _setupTestAccounts(MockERC20 token) internal {
        address[4] memory accounts = [ALICE, BOB, CHARLIE, LIQUIDATOR];
        
        for (uint256 i = 0; i < accounts.length; i++) {
            address account = accounts[i];
            
            // Mint tokens to account
            token.mint(account, INITIAL_TOKEN_SUPPLY);
            
            // Give test contract ability to spend
            vm.prank(account);
            token.approve(address(this), type(uint256).max);
        }
    }

    /// @notice Helper to open a test position
    function openTestPosition(
        PerpHook hook,
        PoolKey memory poolKey,
        address trader,
        bool isLong,
        uint256 collateral,
        uint256 leverage,
        address collateralToken
    ) public returns (uint256 positionId) {
        vm.prank(trader);
        positionId = hook.openPosition(
            poolKey,
            isLong,
            collateral,
            leverage,
            collateralToken
        );
    }

    /// @notice Helper to create default test position
    function openDefaultPosition(
        PerpHook hook,
        PoolKey memory poolKey,
        address trader,
        address collateralToken
    ) public returns (uint256 positionId) {
        return openTestPosition(
            hook,
            poolKey,
            trader,
            true, // long
            DEFAULT_COLLATERAL,
            DEFAULT_LEVERAGE,
            collateralToken
        );
    }

    /// @notice Configure a test pool with standard parameters
    function configureTestPool(
        PerpHook hook,
        OracleAggregator oracle,
        PoolId poolId,
        MockOracle chainlinkOracle
    ) public {
        // Configure oracle
        OracleAggregator.OracleConfig memory oracleConfig = OracleAggregator.OracleConfig({
            enabled: true,
            weight: 10000, // 100%
            maxAge: 300, // 5 minutes
            oracleAddress: address(chainlinkOracle),
            oracleType: OracleAggregator.OracleType.CHAINLINK
        });
        
        oracle.configureOracle(poolId, 0, oracleConfig);

        // Configure PerpHook pool
        PerpHook.PoolConfig memory poolConfig = PerpHook.PoolConfig({
            enabled: true,
            maxOpenInterest: 10000 ether,
            maxPositionSize: 1000 ether,
            utilizationLimit: 8000, // 80%
            oracle: address(oracle)
        });

        hook.configurePool(poolId, poolConfig);
    }

    /// @notice Assert that two values are approximately equal
    function assertApproxEq(uint256 a, uint256 b, uint256 tolerance) public {
        uint256 diff = a > b ? a - b : b - a;
        uint256 maxDiff = (a * tolerance) / 1e18;
        
        if (diff > maxDiff) {
            console2.log("AssertApproxEq failed:");
            console2.log("  Expected:", a);
            console2.log("  Actual:", b);
            console2.log("  Tolerance:", tolerance);
            console2.log("  Max allowed diff:", maxDiff);
            console2.log("  Actual diff:", diff);
            revert("Values not approximately equal");
        }
    }

    /// @notice Assert that a signed value is approximately equal
    function assertApproxEq(int256 a, int256 b, uint256 tolerance) public {
        uint256 diff = a > b ? uint256(a - b) : uint256(b - a);
        uint256 absA = a >= 0 ? uint256(a) : uint256(-a);
        uint256 maxDiff = (absA * tolerance) / 1e18;
        
        if (diff > maxDiff) {
            console2.log("AssertApproxEq failed (signed):");
            console2.logInt(a);
            console2.logInt(b);
            revert("Signed values not approximately equal");
        }
    }

    /// @notice Fast forward time for testing
    function skipTime(uint256 seconds_) public {
        vm.warp(block.timestamp + seconds_);
    }

    /// @notice Fast forward blocks for testing
    function skipBlocks(uint256 blocks) public {
        vm.roll(block.number + blocks);
    }

    /// @notice Set oracle price for testing
    function setOraclePrice(MockOracle oracle, int256 price) public {
        oracle.setPrice(price);
    }

    /// @notice Calculate expected PnL for a position
    function calculateExpectedPnL(
        bool isLong,
        uint256 size,
        uint256 entryPrice,
        uint256 currentPrice
    ) public pure returns (int256 pnl) {
        if (isLong) {
            pnl = int256(size * currentPrice) - int256(size * entryPrice);
        } else {
            pnl = int256(size * entryPrice) - int256(size * currentPrice);
        }
        
        // Normalize to collateral precision
        pnl = pnl / int256(1e18);
    }

    /// @notice Calculate expected liquidation price
    function calculateExpectedLiquidationPrice(
        bool isLong,
        uint256 entryPrice,
        uint256 leverage,
        uint256 maintenanceMargin // in basis points
    ) public pure returns (uint256 liquidationPrice) {
        uint256 marginRatio = maintenanceMargin; // basis points
        
        if (isLong) {
            // Long liquidation: price falls below entry - (collateral * margin ratio)
            uint256 priceChange = (entryPrice * marginRatio) / (leverage * 10000);
            liquidationPrice = entryPrice - priceChange;
        } else {
            // Short liquidation: price rises above entry + (collateral * margin ratio)  
            uint256 priceChange = (entryPrice * marginRatio) / (leverage * 10000);
            liquidationPrice = entryPrice + priceChange;
        }
    }

    /// @notice Check if a position should be liquidatable
    function shouldBeLiquidatable(
        bool isLong,
        uint256 entryPrice,
        uint256 currentPrice,
        uint256 leverage,
        uint256 maintenanceMargin
    ) public pure returns (bool) {
        uint256 liquidationPrice = calculateExpectedLiquidationPrice(
            isLong,
            entryPrice,
            leverage,
            maintenanceMargin
        );
        
        if (isLong) {
            return currentPrice <= liquidationPrice;
        } else {
            return currentPrice >= liquidationPrice;
        }
    }

    /// @notice Generate test scenarios for fuzzing
    struct TestScenario {
        bool isLong;
        uint256 collateral;
        uint256 leverage;
        uint256 priceChange; // percentage change from entry
        bool shouldLiquidate;
    }

    /// @notice Get common test scenarios
    function getTestScenarios() public pure returns (TestScenario[] memory scenarios) {
        scenarios = new TestScenario[](6);
        
        // Profitable long position
        scenarios[0] = TestScenario({
            isLong: true,
            collateral: 1000e6,
            leverage: 10,
            priceChange: 110, // 10% price increase
            shouldLiquidate: false
        });
        
        // Liquidatable long position
        scenarios[1] = TestScenario({
            isLong: true,
            collateral: 1000e6,
            leverage: 20,
            priceChange: 94, // 6% price decrease (beyond 5% maintenance margin)
            shouldLiquidate: true
        });
        
        // Profitable short position
        scenarios[2] = TestScenario({
            isLong: false,
            collateral: 1000e6,
            leverage: 5,
            priceChange: 95, // 5% price decrease
            shouldLiquidate: false
        });
        
        // Liquidatable short position
        scenarios[3] = TestScenario({
            isLong: false,
            collateral: 500e6,
            leverage: 15,
            priceChange: 104, // 4% price increase (beyond 3.33% maintenance for 15x)
            shouldLiquidate: true
        });
        
        // Edge case: exactly at liquidation price
        scenarios[4] = TestScenario({
            isLong: true,
            collateral: 2000e6,
            leverage: 8,
            priceChange: 97, // Approximately at liquidation threshold
            shouldLiquidate: false
        });
        
        // Maximum leverage scenario
        scenarios[5] = TestScenario({
            isLong: true,
            collateral: 100e6,
            leverage: 50,
            priceChange: 99, // 1% price decrease (should liquidate at 50x)
            shouldLiquidate: true
        });
    }

    /// @notice Log position details for debugging
    function logPosition(uint256 positionId, PositionLib.Position memory position) public {
        console2.log("Position ID:", positionId);
        console2.log("Trader:", position.trader);
        console2.log("Is Long:", position.isLong);
        console2.log("Size:", position.size);
        console2.log("Collateral:", position.collateral);
        console2.log("Leverage:", position.leverage);
        console2.log("Entry Price:", position.entryPrice);
        console2.log("Liquidation Price:", position.liquidationPrice);
        console2.log("Timestamp:", position.timestamp);
    }

    /// @notice Expect revert with specific message
    function expectRevertWithMessage(string memory message) public {
        vm.expectRevert(bytes(message));
    }
}