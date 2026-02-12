// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;

import {BaseHook} from "@openzeppelin/uniswap-hooks/src/base/BaseHook.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {BalanceDelta} from "v4-core/src/types/BalanceDelta.sol";
import {BeforeSwapDelta, BeforeSwapDeltaLibrary} from "v4-core/src/types/BeforeSwapDelta.sol";
import {Currency} from "v4-core/src/types/Currency.sol";
import {SwapParams, ModifyLiquidityParams} from "v4-core/src/types/PoolOperation.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";

import {PositionLib} from "./libraries/PositionLib.sol";
import {LiquidationLib} from "./libraries/LiquidationLib.sol";
import {FundingLib} from "./libraries/FundingLib.sol";

/// @title PerpHook
/// @notice Uniswap v4 Hook for perpetual futures trading
contract PerpHook is BaseHook, ReentrancyGuard, Ownable {
    using PoolIdLibrary for PoolKey;
    using PositionLib for PositionLib.Position;
    using LiquidationLib for PositionLib.Position;

    /// @notice Position counter for generating unique IDs
    uint256 public nextPositionId = 1;

    /// @notice Protocol parameters
    struct ProtocolParams {
        uint256 maxLeverage;           // Maximum allowed leverage (default: 50)
        uint256 maintenanceMargin;     // Maintenance margin in basis points (default: 250)
        uint256 initialMargin;         // Initial margin in basis points (default: 200) 
        uint256 liquidationFee;        // Liquidation fee in basis points (default: 100)
        uint256 tradingFee;            // Trading fee in basis points (default: 30)
        uint256 fundingInterval;       // Funding rate update interval (default: 8 hours)
        bool isPaused;                 // Emergency pause flag
    }

    /// @notice Pool configuration
    struct PoolConfig {
        bool enabled;                  // Whether perpetuals are enabled for this pool
        uint256 maxOpenInterest;       // Maximum total open interest
        uint256 maxPositionSize;       // Maximum individual position size
        uint256 utilizationLimit;      // Maximum pool utilization (80%)
        address oracle;                // Price oracle for this pool
    }

    /// @notice Global protocol parameters
    ProtocolParams public protocolParams;

    /// @notice Pool-specific configurations
    mapping(PoolId => PoolConfig) public poolConfigs;

    /// @notice Position storage: position ID => position data
    mapping(uint256 => PositionLib.Position) public positions;

    /// @notice User positions: user => position IDs
    mapping(address => uint256[]) public userPositions;

    /// @notice Pool funding states
    mapping(PoolId => FundingLib.FundingState) public fundingStates;

    /// @notice Position funding info
    mapping(uint256 => FundingLib.PositionFunding) public positionFunding;

    /// @notice Open interest tracking
    mapping(PoolId => uint256) public longOpenInterest;
    mapping(PoolId => uint256) public shortOpenInterest;

    /// @notice Liquidatable positions queue (for gas optimization)
    mapping(PoolId => uint256[]) public liquidatablePositions;

    /// @notice Events
    event PositionOpened(
        uint256 indexed positionId,
        address indexed trader,
        PoolId indexed poolId,
        bool isLong,
        uint256 size,
        uint256 collateral,
        uint256 leverage,
        uint256 entryPrice
    );

    event PositionClosed(
        uint256 indexed positionId,
        address indexed trader,
        PoolId indexed poolId,
        int256 pnl,
        uint256 fee
    );

    event PositionLiquidated(
        uint256 indexed positionId,
        address indexed trader,
        address indexed liquidator,
        PoolId poolId,
        uint256 liquidationPrice,
        uint256 liquidationFee
    );

    event FundingRateUpdated(
        PoolId indexed poolId,
        int256 fundingRate,
        uint256 timestamp
    );

    /// @notice Errors
    error PerpHook__PoolNotEnabled();
    error PerpHook__ProtocolPaused();
    error PerpHook__InvalidLeverage();
    error PerpHook__InsufficientCollateral();
    error PerpHook__PositionNotFound();
    error PerpHook__UnauthorizedLiquidation();
    error PerpHook__ExceedsMaxPosition();
    error PerpHook__ExceedsOpenInterest();

    /// @notice Constructor
    /// @param _poolManager The Uniswap v4 Pool Manager
    constructor(
        IPoolManager _poolManager
    ) BaseHook(_poolManager) Ownable(msg.sender) {
        // Initialize default parameters
        protocolParams = ProtocolParams({
            maxLeverage: 50,
            maintenanceMargin: 250,    // 2.5%
            initialMargin: 200,        // 2%
            liquidationFee: 100,       // 1%
            tradingFee: 30,            // 0.3%
            fundingInterval: 8 hours,
            isPaused: false
        });
    }

    /// @notice Get hook permissions
    /// @return Hooks.Permissions struct with enabled hooks
    function getHookPermissions() public pure override returns (Hooks.Permissions memory) {
        return Hooks.Permissions({
            beforeInitialize: true,
            afterInitialize: true,
            beforeAddLiquidity: true,
            afterAddLiquidity: true,
            beforeRemoveLiquidity: true,
            afterRemoveLiquidity: true,
            beforeSwap: true,
            afterSwap: true,
            beforeDonate: false,
            afterDonate: true
        });
    }

    /// @notice Hook called before pool initialization
    /// @param key Pool key
    /// @param sqrtPriceX96 Initial price
    /// @param hookData Additional hook data
    /// @return bytes4 Hook selector
    function beforeInitialize(
        address,
        PoolKey calldata key,
        uint160 sqrtPriceX96,
        bytes calldata hookData
    ) external override onlyPoolManager returns (bytes4) {
        PoolId poolId = key.toId();
        
        // Initialize default pool configuration
        poolConfigs[poolId] = PoolConfig({
            enabled: false,  // Must be explicitly enabled
            maxOpenInterest: 1000000 ether,
            maxPositionSize: 10000 ether,
            utilizationLimit: 8000, // 80%
            oracle: address(0)
        });

        return this.beforeInitialize.selector;
    }

    /// @notice Hook called after pool initialization
    /// @param key Pool key
    /// @param sqrtPriceX96 Initial price
    /// @param tick Initial tick
    /// @param hookData Additional hook data
    /// @return bytes4 Hook selector
    function afterInitialize(
        address,
        PoolKey calldata key,
        uint160 sqrtPriceX96,
        int24 tick,
        bytes calldata hookData
    ) external override onlyPoolManager returns (bytes4) {
        PoolId poolId = key.toId();
        
        // Initialize funding state
        fundingStates[poolId] = FundingLib.FundingState({
            cumulativeFundingRate: 0,
            lastFundingTime: block.timestamp,
            currentFundingRate: 0,
            longOpenInterest: 0,
            shortOpenInterest: 0,
            lastMarkPrice: 0,
            lastIndexPrice: 0
        });

        return this.afterInitialize.selector;
    }

    /// @notice Hook called before swap
    /// @param key Pool key
    /// @param params Swap parameters
    /// @param hookData Additional hook data
    /// @return bytes4 Hook selector
    /// @return BeforeSwapDelta Delta to apply
    function beforeSwap(
        address,
        PoolKey calldata key,
        SwapParams calldata params,
        bytes calldata hookData
    ) external override onlyPoolManager returns (bytes4, BeforeSwapDelta, uint24) {
        _checkNotPaused();
        
        PoolId poolId = key.toId();
        PoolConfig memory config = poolConfigs[poolId];
        
        // Update funding rate if needed
        _updateFundingRate(poolId);
        
        // Process any liquidations that may be triggered by price movement
        _processLiquidations(poolId);

        return (this.beforeSwap.selector, BeforeSwapDeltaLibrary.ZERO_DELTA, 0);
    }

    /// @notice Hook called after swap
    /// @param key Pool key
    /// @param params Swap parameters
    /// @param delta Balance delta from swap
    /// @param hookData Additional hook data
    /// @return bytes4 Hook selector
    /// @return int128 Delta amount
    function afterSwap(
        address,
        PoolKey calldata key,
        SwapParams calldata params,
        BalanceDelta delta,
        bytes calldata hookData
    ) external override onlyPoolManager returns (bytes4, int128) {
        // Hook can be used for additional position updates or mark price recording
        return (this.afterSwap.selector, 0);
    }

    /// @notice Hook called before adding liquidity
    function beforeAddLiquidity(
        address,
        PoolKey calldata key,
        ModifyLiquidityParams calldata params,
        bytes calldata hookData
    ) external override onlyPoolManager returns (bytes4) {
        _checkNotPaused();
        return this.beforeAddLiquidity.selector;
    }

    /// @notice Hook called after adding liquidity
    function afterAddLiquidity(
        address,
        PoolKey calldata key,
        ModifyLiquidityParams calldata params,
        BalanceDelta delta,
        bytes calldata hookData
    ) external override onlyPoolManager returns (bytes4, BalanceDelta) {
        return (this.afterAddLiquidity.selector, delta);
    }

    /// @notice Hook called before removing liquidity
    function beforeRemoveLiquidity(
        address,
        PoolKey calldata key,
        ModifyLiquidityParams calldata params,
        bytes calldata hookData
    ) external override onlyPoolManager returns (bytes4) {
        _checkNotPaused();
        return this.beforeRemoveLiquidity.selector;
    }

    /// @notice Hook called after removing liquidity
    function afterRemoveLiquidity(
        address,
        PoolKey calldata key,
        ModifyLiquidityParams calldata params,
        BalanceDelta delta,
        bytes calldata hookData
    ) external override onlyPoolManager returns (bytes4, BalanceDelta) {
        return (this.afterRemoveLiquidity.selector, delta);
    }

    /// @notice Hook called after donation
    function afterDonate(
        address,
        PoolKey calldata key,
        uint256 amount0,
        uint256 amount1,
        bytes calldata hookData
    ) external override onlyPoolManager returns (bytes4) {
        // Donations could go to insurance fund
        return this.afterDonate.selector;
    }

    /// @notice Internal function to check if protocol is not paused
    function _checkNotPaused() internal view {
        if (protocolParams.isPaused) {
            revert PerpHook__ProtocolPaused();
        }
    }

    /// @notice Internal function to update funding rate for a pool
    /// @param poolId Pool identifier
    function _updateFundingRate(PoolId poolId) internal {
        FundingLib.FundingState memory currentState = fundingStates[poolId];
        
        if (FundingLib.needsFundingUpdate(currentState.lastFundingTime)) {
            // Get current prices (placeholder - would integrate with actual oracle)
            uint256 markPrice = _getMarkPrice(poolId);
            uint256 indexPrice = _getIndexPrice(poolId);
            
            // Update the funding state
            FundingLib.FundingState memory newState = FundingLib.updateFundingState(
                currentState,
                markPrice,
                indexPrice
            );
            
            fundingStates[poolId] = newState;
            
            emit FundingRateUpdated(poolId, newState.currentFundingRate, block.timestamp);
        }
    }

    /// @notice Internal function to process liquidations
    /// @param poolId Pool identifier  
    function _processLiquidations(PoolId poolId) internal {
        // This would check for liquidatable positions and process them
        // Implementation would iterate through positions and liquidate eligible ones
        // For now, this is a placeholder for the liquidation logic
    }

    /// @notice Get mark price from pool (placeholder)
    /// @param poolId Pool identifier
    /// @return markPrice Current mark price
    function _getMarkPrice(PoolId poolId) internal view returns (uint256 markPrice) {
        // Placeholder - would get price from pool's current state
        return 2000e18; // $2000 placeholder
    }

    /// @notice Get index price from oracle (placeholder)
    /// @param poolId Pool identifier
    /// @return indexPrice Current index price
    function _getIndexPrice(PoolId poolId) internal view returns (uint256 indexPrice) {
        // Placeholder - would get price from external oracle
        return 2000e18; // $2000 placeholder
    }

    /// @notice Emergency pause function
    /// @param paused Whether to pause the protocol
    function setPaused(bool paused) external onlyOwner {
        protocolParams.isPaused = paused;
    }

    /// @notice Enable perpetuals for a pool
    /// @param poolId Pool identifier
    /// @param config Pool configuration
    function enablePool(
        PoolId poolId, 
        PoolConfig calldata config
    ) external onlyOwner {
        poolConfigs[poolId] = config;
        poolConfigs[poolId].enabled = true;
    }

    /// @notice Update protocol parameters
    /// @param newParams New protocol parameters
    function updateParams(ProtocolParams calldata newParams) external onlyOwner {
        protocolParams = newParams;
    }
}