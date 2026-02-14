// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;

import {BaseHook} from "@openzeppelin/uniswap-hooks/src/base/BaseHook.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {IHooks} from "v4-core/src/interfaces/IHooks.sol";
import {Hooks} from "v4-core/src/libraries/Hooks.sol";
import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {BalanceDelta} from "v4-core/src/types/BalanceDelta.sol";
import {BeforeSwapDelta, BeforeSwapDeltaLibrary} from "v4-core/src/types/BeforeSwapDelta.sol";
import {Currency} from "v4-core/src/types/Currency.sol";
import {SwapParams, ModifyLiquidityParams} from "v4-core/src/types/PoolOperation.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

import {PositionLib} from "./libraries/PositionLib.sol";
import {LiquidationLib} from "./libraries/LiquidationLib.sol";
import {FundingLib} from "./libraries/FundingLib.sol";
import {OracleAggregator} from "./OracleAggregator.sol";
import {InsuranceFund} from "./InsuranceFund.sol";
import {LiquidationEngine} from "./LiquidationEngine.sol";
import {FundingRateCalculator} from "./FundingRateCalculator.sol";

/// @title PerpHook
/// @notice Uniswap v4 Hook for perpetual futures trading
contract PerpHook is BaseHook, ReentrancyGuard, Ownable {
    using PoolIdLibrary for PoolKey;
    using PositionLib for PositionLib.Position;
    using LiquidationLib for PositionLib.Position;
    using SafeERC20 for IERC20;

    /// @notice Position counter for generating unique IDs
    uint256 public nextPositionId = 1;

    /// @notice Mapping from position ID to collateral token address
    mapping(uint256 => address) public positionCollateralTokens;

    /// @notice Oracle aggregator for price feeds
    OracleAggregator public immutable oracleAggregator;

    /// @notice Insurance fund for liquidation coverage
    InsuranceFund public immutable insuranceFund;

    /// @notice Liquidation engine for automated liquidations
    LiquidationEngine public liquidationEngine;

    /// @notice Funding rate calculator for periodic funding
    FundingRateCalculator public fundingCalculator;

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

    event InsuranceCoverageProvided(
        uint256 indexed positionId,
        uint256 shortfall,
        uint256 covered
    );

    event InsuranceCoverageFailure(
        uint256 indexed positionId,
        uint256 shortfall
    );

    event LiquidityAdded(
        address indexed provider,
        PoolId indexed poolId,
        int256 liquidityDelta
    );

    event LiquidityRemoved(
        address indexed provider,
        PoolId indexed poolId,
        int256 liquidityDelta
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
    /// @param _oracleAggregator Oracle aggregator for price feeds
    constructor(
        IPoolManager _poolManager,
        OracleAggregator _oracleAggregator,
        InsuranceFund _insuranceFund
    ) BaseHook(_poolManager) Ownable(msg.sender) {
        oracleAggregator = _oracleAggregator;
        insuranceFund = _insuranceFund;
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

    /// @notice Open a new perpetual position
    /// @param key Pool key
    /// @param isLong True for long, false for short
    /// @param collateral Amount of collateral to post
    /// @param leverage Desired leverage (1-50)
    /// @param collateralToken Address of collateral token
    /// @return positionId Unique position identifier
    function openPosition(
        PoolKey calldata key,
        bool isLong,
        uint256 collateral,
        uint256 leverage,
        address collateralToken
    ) external nonReentrant returns (uint256 positionId) {
        _checkNotPaused();
        
        // Input validation
        require(collateral > 0, "PerpHook: Zero collateral");
        require(leverage >= 1 && leverage <= protocolParams.maxLeverage, "PerpHook: Invalid leverage");
        require(collateralToken != address(0), "PerpHook: Invalid token");
        
        PoolId poolId = key.toId();
        PoolConfig memory config = poolConfigs[poolId];
        
        if (!config.enabled) {
            revert PerpHook__PoolNotEnabled();
        }

        // Validate position parameters
        uint256 positionSize = PositionLib.calculatePositionSize(collateral, leverage);
        require(
            PositionLib.validatePositionParams(positionSize, collateral, leverage),
            "PerpHook: Invalid position parameters"
        );
        
        // Validate minimum position size
        require(positionSize >= 0.01 ether, "PerpHook: Position too small");
        
        // Check position size limits
        if (positionSize > config.maxPositionSize) {
            revert PerpHook__ExceedsMaxPosition();
        }

        // Get current price for entry
        uint256 entryPrice = _getMarkPrice(poolId);
        require(entryPrice > 0, "PerpHook: Invalid price");
        
        // Calculate trading fee
        uint256 tradingFee = PositionLib.calculateTradingFee(positionSize, protocolParams.tradingFee);
        uint256 totalRequired = collateral + tradingFee;

        // Transfer collateral and fees from user
        IERC20(collateralToken).safeTransferFrom(msg.sender, address(this), totalRequired);

        // Create position
        positionId = nextPositionId++;
        PositionLib.Position storage position = positions[positionId];
        
        position.trader = msg.sender;
        position.poolId = poolId;
        position.isLong = isLong;
        position.size = positionSize;
        position.collateral = collateral;
        position.leverage = leverage;
        position.entryPrice = entryPrice;
        position.liquidationPrice = PositionLib.calculateLiquidationPrice(position, protocolParams.maintenanceMargin);
        position.marginMode = PositionLib.MarginMode.ISOLATED;
        position.timestamp = block.timestamp;

        // Store collateral token address for this position
        positionCollateralTokens[positionId] = collateralToken;

        // Initialize funding for position
        FundingLib.FundingState memory fundingState = fundingStates[poolId];
        positionFunding[positionId] = FundingLib.PositionFunding({
            lastFundingIndex: fundingState.cumulativeFundingRate,
            accruedFunding: 0
        });

        // Update open interest
        if (isLong) {
            longOpenInterest[poolId] += positionSize;
        } else {
            shortOpenInterest[poolId] += positionSize;
        }

        // Check total open interest limits
        uint256 totalOpenInterest = longOpenInterest[poolId] + shortOpenInterest[poolId];
        if (totalOpenInterest > config.maxOpenInterest) {
            revert PerpHook__ExceedsOpenInterest();
        }

        // Add to user positions
        userPositions[msg.sender].push(positionId);

        // Update funding state with new open interest
        fundingStates[poolId] = FundingLib.updateOpenInterest(
            fundingState,
            int256(positionSize),
            isLong
        );

        emit PositionOpened(
            positionId,
            msg.sender,
            poolId,
            isLong,
            positionSize,
            collateral,
            leverage,
            entryPrice
        );
    }

    /// @notice Close an existing position
    /// @param positionId Position to close
    function closePosition(uint256 positionId) external nonReentrant {
        _checkNotPaused();
        
        require(positionId > 0 && positionId < nextPositionId, "PerpHook: Invalid position ID");
        
        PositionLib.Position storage position = positions[positionId];
        
        if (position.trader != msg.sender) {
            revert PerpHook__UnauthorizedLiquidation();
        }
        
        if (position.size == 0) {
            revert PerpHook__PositionNotFound();
        }

        uint256 currentPrice = _getMarkPrice(position.poolId);
        require(currentPrice > 0, "PerpHook: Invalid price");

        _closePositionInternal(positionId, position, currentPrice, false);
    }

    /// @notice Liquidate an undercollateralized position
    /// @param positionId Position to liquidate
    function liquidatePosition(uint256 positionId) external nonReentrant {
        _checkNotPaused();
        
        require(positionId > 0 && positionId < nextPositionId, "PerpHook: Invalid position ID");
        
        PositionLib.Position storage position = positions[positionId];
        
        if (position.size == 0) {
            revert PerpHook__PositionNotFound();
        }

        uint256 currentPrice = _getMarkPrice(position.poolId);
        require(currentPrice > 0, "PerpHook: Invalid price");
        
        // Validate liquidation
        (bool isValid, string memory reason) = LiquidationLib.validateLiquidation(
            position,
            currentPrice,
            msg.sender
        );
        
        require(isValid, reason);

        _closePositionInternal(positionId, position, currentPrice, true);
    }

    /// @notice Internal function to close a position
    /// @param positionId Position ID
    /// @param position Position struct reference
    /// @param closePrice Price at closing
    /// @param isLiquidation Whether this is a liquidation
    function _closePositionInternal(
        uint256 positionId,
        PositionLib.Position storage position,
        uint256 closePrice,
        bool isLiquidation
    ) internal {
        PoolId poolId = position.poolId;
        
        // Apply any pending funding
        _applyFunding(positionId, position);
        
        // Calculate PnL
        int256 pnl = PositionLib.calculatePnL(position, closePrice);
        
        // Calculate fees
        uint256 closingFee = 0;
        uint256 liquidationFee = 0;
        
        if (isLiquidation) {
            uint256 marginRatio = PositionLib.calculateMarginRatio(position, closePrice);
            liquidationFee = LiquidationLib.calculateLiquidationReward(position.size, marginRatio);
        } else {
            closingFee = PositionLib.calculateTradingFee(position.size, protocolParams.tradingFee);
        }

        // Calculate net amount to return to trader
        int256 netAmount = int256(position.collateral) + pnl - int256(closingFee);
        
        // Update open interest
        if (position.isLong) {
            longOpenInterest[poolId] = longOpenInterest[poolId] > position.size 
                ? longOpenInterest[poolId] - position.size 
                : 0;
        } else {
            shortOpenInterest[poolId] = shortOpenInterest[poolId] > position.size 
                ? shortOpenInterest[poolId] - position.size 
                : 0;
        }

        // Remove from user positions array
        _removeUserPosition(position.trader, positionId);

        if (isLiquidation) {
            // Pay liquidator
            if (liquidationFee > 0) {
                address collateralToken = positionCollateralTokens[positionId];
                IERC20(collateralToken).safeTransfer(msg.sender, liquidationFee);
            }

            emit PositionLiquidated(
                positionId,
                position.trader,
                msg.sender,
                poolId,
                closePrice,
                liquidationFee
            );
        } else {
            // Return remaining collateral to trader
            if (netAmount > 0) {
                address collateralToken = positionCollateralTokens[positionId];
                IERC20(collateralToken).safeTransfer(position.trader, uint256(netAmount));
            }

            emit PositionClosed(
                positionId,
                position.trader,
                poolId,
                pnl,
                closingFee
            );
        }

        // Clear position data
        delete positions[positionId];
        delete positionFunding[positionId];
        delete positionCollateralTokens[positionId];
    }

    /// @notice Apply funding payments to a position
    /// @param positionId Position ID
    /// @param position Position reference
    function _applyFunding(uint256 positionId, PositionLib.Position storage position) internal {
        FundingLib.FundingState memory fundingState = fundingStates[position.poolId];
        FundingLib.PositionFunding memory positionFundingInfo = positionFunding[positionId];
        
        (int256 fundingPayment, FundingLib.PositionFunding memory updatedFunding) = FundingLib.applyFunding(
            positionFundingInfo,
            position.size,
            position.isLong,
            fundingState.cumulativeFundingRate
        );
        
        // Update position funding info
        positionFunding[positionId] = updatedFunding;
        
        // Adjust collateral based on funding payment
        if (fundingPayment > 0) {
            // Position pays funding - reduce collateral
            if (position.collateral >= uint256(fundingPayment)) {
                position.collateral -= uint256(fundingPayment);
            } else {
                position.collateral = 0;
            }
        } else if (fundingPayment < 0) {
            // Position receives funding - increase collateral
            position.collateral += uint256(-fundingPayment);
        }
    }

    /// @notice Remove position from user's position array
    /// @param trader Trader address
    /// @param positionId Position ID to remove
    function _removeUserPosition(address trader, uint256 positionId) internal {
        uint256[] storage userPositionIds = userPositions[trader];
        for (uint256 i = 0; i < userPositionIds.length; i++) {
            if (userPositionIds[i] == positionId) {
                // Move last element to current position and pop
                userPositionIds[i] = userPositionIds[userPositionIds.length - 1];
                userPositionIds.pop();
                break;
            }
        }
    }

    /// @notice Get user's positions
    /// @param user User address
    /// @return positionIds Array of position IDs
    function getUserPositions(address user) external view returns (uint256[] memory positionIds) {
        return userPositions[user];
    }

    /// @notice Get position details
    /// @param positionId Position ID
    /// @return position Position struct
    function getPosition(uint256 positionId) external view returns (PositionLib.Position memory position) {
        return positions[positionId];
    }

    /// @notice Calculate current PnL for a position
    /// @param positionId Position ID
    /// @return pnl Current profit/loss
    function getPositionPnL(uint256 positionId) external view returns (int256 pnl) {
        PositionLib.Position memory position = positions[positionId];
        if (position.size == 0) return 0;
        
        uint256 currentPrice = _getMarkPrice(position.poolId);
        return PositionLib.calculatePnL(position, currentPrice);
    }

    /// @notice Check if position is liquidatable
    /// @param positionId Position ID
    /// @return liquidatable True if position can be liquidated
    function isPositionLiquidatable(uint256 positionId) external view returns (bool liquidatable) {
        PositionLib.Position memory position = positions[positionId];
        if (position.size == 0) return false;
        
        uint256 currentPrice = _getMarkPrice(position.poolId);
        return PositionLib.isLiquidatable(position, currentPrice, protocolParams.maintenanceMargin);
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
            afterDonate: true,
            beforeSwapReturnDelta: false,
            afterSwapReturnDelta: false,
            afterAddLiquidityReturnDelta: false,
            afterRemoveLiquidityReturnDelta: false
        });
    }

    /// @notice Hook called before pool initialization
    /// @param sender Initial msg.sender for the initialize call
    /// @param key Pool key
    /// @param sqrtPriceX96 Initial price
    /// @return bytes4 Hook selector
    function beforeInitialize(
        address sender,
        PoolKey calldata key,
        uint160 sqrtPriceX96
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

        return IHooks.beforeInitialize.selector;
    }

    /// @notice Hook called after pool initialization
    /// @param sender Initial msg.sender for the initialize call
    /// @param key Pool key
    /// @param sqrtPriceX96 Initial price
    /// @param tick Initial tick
    /// @return bytes4 Hook selector
    function afterInitialize(
        address sender,
        PoolKey calldata key,
        uint160 sqrtPriceX96,
        int24 tick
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

        return IHooks.afterInitialize.selector;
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

        return (IHooks.beforeSwap.selector, BeforeSwapDeltaLibrary.ZERO_DELTA, 0);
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
        return (IHooks.afterSwap.selector, 0);
    }

    /// @notice Hook called before adding liquidity
    function beforeAddLiquidity(
        address sender,
        PoolKey calldata key,
        ModifyLiquidityParams calldata params,
        bytes calldata hookData
    ) external override onlyPoolManager returns (bytes4) {
        _checkNotPaused();
        
        PoolId poolId = key.toId();
        PoolConfig memory config = poolConfigs[poolId];
        
        if (config.enabled) {
            // Update funding rates when liquidity changes
            _updateFundingRate(poolId);
            
            // Check pool utilization limits
            uint256 currentUtilization = _calculatePoolUtilization(poolId);
            require(
                currentUtilization <= config.utilizationLimit,
                "PerpHook: Pool utilization too high"
            );
            
            // Emit liquidity event for tracking
            emit LiquidityAdded(sender, poolId, params.liquidityDelta);
        }
        
        return IHooks.beforeAddLiquidity.selector;
    }

    /// @notice Hook called after adding liquidity
    function afterAddLiquidity(
        address sender,
        PoolKey calldata key,
        ModifyLiquidityParams calldata params,
        BalanceDelta delta,
        BalanceDelta feesAccrued,
        bytes calldata hookData
    ) external override onlyPoolManager returns (bytes4, BalanceDelta) {
        return (IHooks.afterAddLiquidity.selector, delta);
    }

    /// @notice Hook called before removing liquidity
    function beforeRemoveLiquidity(
        address,
        PoolKey calldata key,
        ModifyLiquidityParams calldata params,
        bytes calldata hookData
    ) external override onlyPoolManager returns (bytes4) {
        _checkNotPaused();
        return IHooks.beforeRemoveLiquidity.selector;
    }

    /// @notice Hook called after removing liquidity
    function afterRemoveLiquidity(
        address sender,
        PoolKey calldata key,
        ModifyLiquidityParams calldata params,
        BalanceDelta delta,
        BalanceDelta feesAccrued,
        bytes calldata hookData
    ) external override onlyPoolManager returns (bytes4, BalanceDelta) {
        return (IHooks.afterRemoveLiquidity.selector, delta);
    }

    /// @notice Hook called after donation
    function afterDonate(
        address sender,
        PoolKey calldata key,
        uint256 amount0,
        uint256 amount1,
        bytes calldata hookData
    ) external override onlyPoolManager returns (bytes4) {
        // Donations could go to insurance fund
        return IHooks.afterDonate.selector;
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
            // Get current prices from oracle aggregator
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
        uint256[] memory queuedPositions = liquidatablePositions[poolId];
        if (queuedPositions.length == 0) return;

        uint256 currentPrice = _getMarkPrice(poolId);
        uint256 processed = 0;
        uint256 maxProcessed = 5; // Limit to 5 liquidations per swap to control gas

        for (uint256 i = 0; i < queuedPositions.length && processed < maxProcessed; i++) {
            uint256 positionId = queuedPositions[i];
            
            // Skip if position no longer exists
            if (positions[positionId].size == 0) {
                continue;
            }

            // Check if position is still liquidatable
            if (PositionLib.isLiquidatable(positions[positionId], currentPrice, protocolParams.maintenanceMargin)) {
                // Auto-liquidate position (protocol acts as liquidator)
                try this.liquidatePosition(positionId) {
                    processed++;
                    // Remove from liquidation queue
                    _removeFromLiquidationQueue(poolId, i);
                } catch {
                    // If liquidation fails, continue to next position
                    continue;
                }
            } else {
                // Position is no longer liquidatable, remove from queue
                _removeFromLiquidationQueue(poolId, i);
            }
        }
    }

    /// @notice Add position to liquidation queue
    /// @param poolId Pool identifier
    /// @param positionId Position ID to add
    function _addToLiquidationQueue(PoolId poolId, uint256 positionId) internal {
        uint256[] storage queue = liquidatablePositions[poolId];
        
        // Check if already in queue
        for (uint256 i = 0; i < queue.length; i++) {
            if (queue[i] == positionId) return;
        }
        
        queue.push(positionId);
    }

    /// @notice Remove position from liquidation queue
    /// @param poolId Pool identifier
    /// @param index Index of position to remove
    function _removeFromLiquidationQueue(PoolId poolId, uint256 index) internal {
        uint256[] storage queue = liquidatablePositions[poolId];
        if (index >= queue.length) return;
        
        // Move last element to current position and pop
        queue[index] = queue[queue.length - 1];
        queue.pop();
    }

    /// @notice Get mark price from oracle aggregator
    /// @param poolId Pool identifier
    /// @return markPrice Current mark price
    function _getMarkPrice(PoolId poolId) internal view returns (uint256 markPrice) {
        (markPrice, ) = oracleAggregator.getSafePrice(poolId);
    }

    /// @notice Get index price from oracle aggregator
    /// @param poolId Pool identifier
    /// @return indexPrice Current index price
    function _getIndexPrice(PoolId poolId) internal view returns (uint256 indexPrice) {
        (indexPrice, , ) = oracleAggregator.getPrice(poolId);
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

    /// @notice Set liquidation engine address
    /// @param _liquidationEngine Address of the liquidation engine
    function setLiquidationEngine(address _liquidationEngine) external onlyOwner {
        liquidationEngine = LiquidationEngine(_liquidationEngine);
    }

    /// @notice Set funding rate calculator address
    /// @param _fundingCalculator Address of the funding rate calculator
    function setFundingCalculator(address _fundingCalculator) external onlyOwner {
        fundingCalculator = FundingRateCalculator(_fundingCalculator);
    }

    /// @notice Integrate with insurance fund for position coverage
    /// @param positionId Position ID that was liquidated
    /// @param shortfall Amount not covered by position collateral
    function requestInsuranceCoverage(uint256 positionId, uint256 shortfall) internal {
        if (address(insuranceFund) != address(0) && shortfall > 0) {
            PositionLib.Position memory position = positions[positionId];
            address collateralToken = positionCollateralTokens[positionId];
            
            try insuranceFund.cover(
                collateralToken,
                position.poolId,
                shortfall,
                address(this)
            ) returns (uint256 covered) {
                // Insurance fund provided coverage
                emit InsuranceCoverageProvided(positionId, shortfall, covered);
            } catch {
                // Insurance fund couldn't cover - protocol loss
                emit InsuranceCoverageFailure(positionId, shortfall);
            }
        }
    }

    /// @notice Check all positions in a pool for liquidations (external callable)
    /// @param poolId Pool identifier
    /// @param maxCheck Maximum number of positions to check per call
    function checkPositionsForLiquidation(PoolId poolId, uint256 maxCheck) external {
        uint256 currentPrice = _getMarkPrice(poolId);
        uint256 checked = 0;
        
        // Get total number of positions by checking userPositions for active users
        for (uint256 positionId = 1; positionId < nextPositionId && checked < maxCheck; positionId++) {
            PositionLib.Position memory position = positions[positionId];
            
            // Skip if position doesn't exist or is for different pool
            if (position.size == 0 || position.poolId != poolId) {
                continue;
            }
            
            // Check if liquidatable and add to queue
            if (PositionLib.isLiquidatable(position, currentPrice, protocolParams.maintenanceMargin)) {
                _addToLiquidationQueue(poolId, positionId);
            }
            
            checked++;
        }
    }

    /// @notice Get liquidatable positions count for a pool
    /// @param poolId Pool identifier
    /// @return count Number of positions in liquidation queue
    function getLiquidatablePositionsCount(PoolId poolId) external view returns (uint256 count) {
        return liquidatablePositions[poolId].length;
    }

    /// @notice Calculate pool utilization for risk management
    /// @param poolId Pool identifier
    /// @return utilization Pool utilization as percentage (basis points)
    function _calculatePoolUtilization(PoolId poolId) internal view returns (uint256 utilization) {
        // Get total liquidity from pool manager
        // This is a simplified calculation - in reality would use pool state
        
        // Get total open interest for this pool
        uint256 totalOpenInterest = 0;
        for (uint256 i = 1; i < nextPositionId; i++) {
            PositionLib.Position memory position = positions[i];
            if (position.poolId == poolId && position.size > 0) {
                totalOpenInterest += position.size;
            }
        }
        
        PoolConfig memory config = poolConfigs[poolId];
        if (config.maxOpenInterest == 0) return 0;
        
        // Return utilization as basis points (10000 = 100%)
        utilization = (totalOpenInterest * 10000) / config.maxOpenInterest;
        return utilization > 10000 ? 10000 : utilization;
    }

    /// @notice Calculate position health ratio
    /// @param positionId Position ID
    /// @return healthRatio Health ratio (10000 = 100%, below maintenance threshold triggers liquidation)
    function getPositionHealthRatio(uint256 positionId) external view returns (uint256 healthRatio) {
        PositionLib.Position memory position = positions[positionId];
        if (position.size == 0) return 0;
        
        uint256 currentPrice = _getMarkPrice(position.poolId);
        int256 pnl = PositionLib.calculatePnL(position, currentPrice);
        
        // Effective collateral after PnL
        int256 effectiveCollateral = int256(position.collateral) + pnl;
        
        if (effectiveCollateral <= 0) return 0;
        
        // Health ratio = effective collateral / maintenance requirement
        uint256 maintenanceReq = (position.size * protocolParams.maintenanceMargin) / 10000;
        healthRatio = (uint256(effectiveCollateral) * 10000) / maintenanceReq;
        
        return healthRatio;
    }

    /// @notice Get position margin ratio  
    /// @param positionId Position ID
    /// @return marginRatio Current margin ratio (basis points)
    function getPositionMarginRatio(uint256 positionId) external view returns (uint256 marginRatio) {
        PositionLib.Position memory position = positions[positionId];
        if (position.size == 0) return 0;
        
        uint256 currentPrice = _getMarkPrice(position.poolId);
        int256 pnl = PositionLib.calculatePnL(position, currentPrice);
        int256 effectiveCollateral = int256(position.collateral) + pnl;
        
        if (effectiveCollateral <= 0) return 0;
        
        marginRatio = (uint256(effectiveCollateral) * 10000) / position.size;
        return marginRatio;
    }

    /// @notice Calculate maximum position size for given collateral and leverage
    /// @param collateral Collateral amount
    /// @param leverage Desired leverage  
    /// @param currentPrice Current asset price
    /// @return maxSize Maximum position size
    function calculateMaxPositionSize(
        uint256 collateral,
        uint256 leverage,
        uint256 currentPrice
    ) external view returns (uint256 maxSize) {
        require(leverage > 0 && leverage <= protocolParams.maxLeverage, "Invalid leverage");
        require(currentPrice > 0, "Invalid price");
        
        maxSize = (collateral * leverage * 1e18) / currentPrice;
        return maxSize;
    }

    /// @notice Get all positions for a pool (paginated)
    /// @param poolId Pool identifier
    /// @param offset Starting index
    /// @param limit Maximum number of positions to return
    /// @return positionIds Array of position IDs
    /// @return hasMore Whether there are more positions to fetch
    function getPoolPositions(
        PoolId poolId,
        uint256 offset,
        uint256 limit
    ) external view returns (uint256[] memory positionIds, bool hasMore) {
        uint256[] memory allPositions = new uint256[](limit);
        uint256 count = 0;
        uint256 currentIndex = 0;
        
        for (uint256 i = 1; i < nextPositionId && count < limit; i++) {
            PositionLib.Position memory position = positions[i];
            
            if (position.poolId == poolId && position.size > 0) {
                if (currentIndex >= offset) {
                    allPositions[count] = i;
                    count++;
                }
                currentIndex++;
            }
        }
        
        // Resize array to actual count
        positionIds = new uint256[](count);
        for (uint256 i = 0; i < count; i++) {
            positionIds[i] = allPositions[i];
        }
        
        // Check if there are more positions
        hasMore = false;
        for (uint256 i = offset + limit; i < nextPositionId; i++) {
            if (positions[i].poolId == poolId && positions[i].size > 0) {
                hasMore = true;
                break;
            }
        }
        
        return (positionIds, hasMore);
    }

    /// @notice Get user positions count
    /// @param user User address
    /// @return count Number of active positions
    function getUserPositionsCount(address user) external view returns (uint256 count) {
        return userPositions[user].length;
    }

    /// @notice Get pool statistics
    /// @param poolId Pool identifier
    /// @return stats Pool statistics struct
    function getPoolStats(PoolId poolId) external view returns (PoolStats memory stats) {
        uint256 totalLongOI = 0;
        uint256 totalShortOI = 0;
        uint256 totalPositions = 0;
        uint256 averageLeverage = 0;
        uint256 totalCollateral = 0;
        
        for (uint256 i = 1; i < nextPositionId; i++) {
            PositionLib.Position memory position = positions[i];
            
            if (position.poolId == poolId && position.size > 0) {
                totalPositions++;
                totalCollateral += position.collateral;
                averageLeverage += position.leverage;
                
                if (position.isLong) {
                    totalLongOI += position.size;
                } else {
                    totalShortOI += position.size;
                }
            }
        }
        
        if (totalPositions > 0) {
            averageLeverage = averageLeverage / totalPositions;
        }
        
        PoolConfig memory config = poolConfigs[poolId];
        uint256 utilization = config.maxOpenInterest > 0 ? 
            ((totalLongOI + totalShortOI) * 10000) / config.maxOpenInterest : 0;
            
        stats = PoolStats({
            totalLongOpenInterest: totalLongOI,
            totalShortOpenInterest: totalShortOI,
            totalPositions: totalPositions,
            utilization: utilization,
            averageLeverage: averageLeverage,
            totalCollateral: totalCollateral,
            lastUpdateTime: block.timestamp
        });
        
        return stats;
    }

    /// @notice Struct for pool statistics
    struct PoolStats {
        uint256 totalLongOpenInterest;
        uint256 totalShortOpenInterest;
        uint256 totalPositions;
        uint256 utilization;
        uint256 averageLeverage;
        uint256 totalCollateral;
        uint256 lastUpdateTime;
    }

    /// @notice Configure pool with enhanced settings
    /// @param poolId Pool identifier
    /// @param config Pool configuration
    function configurePool(PoolId poolId, PoolConfig memory config) external onlyOwner {
        require(config.maxOpenInterest > 0, "Invalid max open interest");
        require(config.maxPositionSize > 0, "Invalid max position size");
        require(config.utilizationLimit <= 10000, "Invalid utilization limit");
        require(config.oracle != address(0), "Invalid oracle address");
        
        poolConfigs[poolId] = config;
        
        emit PoolConfigured(poolId, config.enabled, config.maxOpenInterest);
    }

    /// @notice Emergency close position (admin only)
    /// @param positionId Position ID to close
    function emergencyClosePosition(uint256 positionId) external onlyOwner {
        PositionLib.Position storage position = positions[positionId];
        require(position.size > 0, "Position does not exist");
        
        uint256 currentPrice = _getMarkPrice(position.poolId);
        _closePositionInternal(positionId, position, currentPrice, false);
        
        emit EmergencyPositionClosed(positionId, position.trader);
    }

    /// @notice Additional events for enhanced tracking
    event PoolConfigured(PoolId indexed poolId, bool enabled, uint256 maxOpenInterest);
    event EmergencyPositionClosed(uint256 indexed positionId, address indexed trader);
    event LiquidityAdded(address indexed provider, PoolId indexed poolId, int256 liquidityDelta);
}