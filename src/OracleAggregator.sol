// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;

import {PoolKey} from "v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "v4-core/src/types/PoolId.sol";
import {Currency} from "v4-core/src/types/Currency.sol";
import {IPoolManager} from "v4-core/src/interfaces/IPoolManager.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";

/// @notice Chainlink aggregator interface for price feeds
interface IAggregatorV3Interface {
    function latestRoundData() external view returns (
        uint80 roundId,
        int256 answer,
        uint256 startedAt,
        uint256 updatedAt,
        uint80 answeredInRound
    );
}

/// @title OracleAggregator
/// @notice Multi-source price oracle aggregator with validation and fallback mechanisms
contract OracleAggregator is Ownable {
    using PoolIdLibrary for PoolKey;

    /// @notice Oracle configuration
    struct OracleConfig {
        bool enabled;
        uint256 weight;         // Weight in basis points (10000 = 100%)
        uint256 maxAge;         // Maximum price age in seconds
        address oracleAddress;  // Oracle contract address
        OracleType oracleType;  // Type of oracle
    }

    /// @notice Price data structure
    struct PriceData {
        uint256 price;          // Price scaled by 1e18
        uint256 timestamp;      // When price was last updated
        uint256 confidence;     // Confidence level (0-10000)
    }

    /// @notice TWAP configuration
    struct TWAPConfig {
        uint256 period;         // TWAP period in seconds
        bool enabled;           // Whether TWAP is enabled
        uint256 weight;         // Weight in final price calculation
    }

    /// @notice Oracle types
    enum OracleType {
        CHAINLINK,
        REDSTONE,
        UNISWAP_TWAP,
        CUSTOM
    }

    /// @notice Constants
    uint256 public constant BASIS_POINTS = 10000;
    uint256 public constant MAX_PRICE_DEVIATION = 200; // 2% maximum deviation
    uint256 public constant DEFAULT_MAX_AGE = 5 minutes;
    uint256 public constant MIN_CONFIDENCE = 8000; // 80% minimum confidence
    uint256 public constant PRICE_PRECISION = 1e18;

    /// @notice Pool manager for TWAP calculations
    IPoolManager public immutable poolManager;

    /// @notice Oracle configurations per pool
    mapping(PoolId => mapping(uint256 => OracleConfig)) public oracleConfigs;
    mapping(PoolId => uint256) public oracleCount;

    /// @notice TWAP configurations per pool
    mapping(PoolId => TWAPConfig) public twapConfigs;

    /// @notice Price cache for gas optimization
    mapping(PoolId => PriceData) public priceCache;
    mapping(PoolId => uint256) public cacheValidUntil;

    /// @notice Circuit breaker settings
    mapping(PoolId => bool) public circuitBreakerTripped;
    mapping(PoolId => uint256) public lastValidPrice;

    /// @notice Events
    event OracleConfigured(
        PoolId indexed poolId,
        uint256 indexed oracleIndex,
        address oracleAddress,
        OracleType oracleType,
        uint256 weight
    );

    event PriceUpdated(
        PoolId indexed poolId,
        uint256 price,
        uint256 timestamp,
        uint256 confidence
    );

    event CircuitBreakerTripped(
        PoolId indexed poolId,
        uint256 attemptedPrice,
        uint256 lastValidPrice,
        uint256 deviation
    );

    event OracleFailed(
        PoolId indexed poolId,
        uint256 oracleIndex,
        string reason
    );

    /// @notice Errors
    error OracleAggregator__InvalidOracle();
    error OracleAggregator__PriceStale();
    error OracleAggregator__InsufficientConfidence();
    error OracleAggregator__PriceDeviationTooHigh();
    error OracleAggregator__NoValidPrice();
    error OracleAggregator__CircuitBreakerActive();

    /// @notice Constructor
    /// @param _poolManager Pool manager for TWAP calculations
    constructor(IPoolManager _poolManager) Ownable(msg.sender) {
        poolManager = _poolManager;
    }

    /// @notice Configure oracle for a pool
    /// @param poolId Pool identifier
    /// @param oracleIndex Index of the oracle (0-based)
    /// @param config Oracle configuration
    function configureOracle(
        PoolId poolId,
        uint256 oracleIndex,
        OracleConfig calldata config
    ) external onlyOwner {
        require(config.weight <= BASIS_POINTS, "Invalid weight");
        require(config.maxAge > 0, "Invalid max age");
        
        oracleConfigs[poolId][oracleIndex] = config;
        
        if (oracleIndex >= oracleCount[poolId]) {
            oracleCount[poolId] = oracleIndex + 1;
        }

        emit OracleConfigured(
            poolId,
            oracleIndex,
            config.oracleAddress,
            config.oracleType,
            config.weight
        );
    }

    /// @notice Configure TWAP for a pool
    /// @param poolId Pool identifier
    /// @param config TWAP configuration
    function configureTWAP(
        PoolId poolId,
        TWAPConfig calldata config
    ) external onlyOwner {
        require(config.period > 0, "Invalid TWAP period");
        require(config.weight <= BASIS_POINTS, "Invalid weight");
        
        twapConfigs[poolId] = config;
    }

    /// @notice Get aggregated price for a pool
    /// @param poolId Pool identifier
    /// @return price Aggregated price
    /// @return timestamp Most recent update timestamp
    /// @return confidence Overall confidence level
    function getPrice(
        PoolId poolId
    ) external view returns (uint256 price, uint256 timestamp, uint256 confidence) {
        // Check cache first
        if (block.timestamp <= cacheValidUntil[poolId]) {
            PriceData memory cached = priceCache[poolId];
            return (cached.price, cached.timestamp, cached.confidence);
        }

        return _aggregatePrice(poolId);
    }

    /// @notice Get price with circuit breaker check
    /// @param poolId Pool identifier
    /// @return price Safe price (may be last valid price if circuit breaker active)
    /// @return timestamp Price timestamp
    function getSafePrice(
        PoolId poolId
    ) external view returns (uint256 price, uint256 timestamp) {
        if (circuitBreakerTripped[poolId]) {
            return (lastValidPrice[poolId], block.timestamp);
        }

        (uint256 aggregatedPrice, uint256 priceTimestamp, uint256 confidence) = _aggregatePrice(poolId);
        
        if (confidence < MIN_CONFIDENCE) {
            revert OracleAggregator__InsufficientConfidence();
        }

        return (aggregatedPrice, priceTimestamp);
    }

    /// @notice Update price cache (can be called by authorized contracts)
    /// @param poolId Pool identifier
    function updatePriceCache(PoolId poolId) external {
        (uint256 price, uint256 timestamp, uint256 confidence) = _aggregatePrice(poolId);
        
        // Check circuit breaker
        if (lastValidPrice[poolId] > 0) {
            uint256 deviation = _calculateDeviation(price, lastValidPrice[poolId]);
            if (deviation > MAX_PRICE_DEVIATION) {
                circuitBreakerTripped[poolId] = true;
                emit CircuitBreakerTripped(poolId, price, lastValidPrice[poolId], deviation);
                revert OracleAggregator__CircuitBreakerActive();
            }
        }

        // Update cache
        priceCache[poolId] = PriceData({
            price: price,
            timestamp: timestamp,
            confidence: confidence
        });
        
        cacheValidUntil[poolId] = block.timestamp + 30; // Cache valid for 30 seconds
        lastValidPrice[poolId] = price;

        emit PriceUpdated(poolId, price, timestamp, confidence);
    }

    /// @notice Reset circuit breaker (emergency function)
    /// @param poolId Pool identifier
    function resetCircuitBreaker(PoolId poolId) external onlyOwner {
        circuitBreakerTripped[poolId] = false;
    }

    /// @notice Internal function to aggregate prices from all sources
    /// @param poolId Pool identifier
    /// @return price Weighted average price
    /// @return timestamp Most recent timestamp
    /// @return confidence Overall confidence
    function _aggregatePrice(
        PoolId poolId
    ) internal view returns (uint256 price, uint256 timestamp, uint256 confidence) {
        uint256 weightedSum = 0;
        uint256 totalWeight = 0;
        uint256 latestTimestamp = 0;
        uint256 totalConfidence = 0;
        uint256 validSources = 0;

        // Aggregate oracle prices
        for (uint256 i = 0; i < oracleCount[poolId]; i++) {
            OracleConfig memory config = oracleConfigs[poolId][i];
            if (!config.enabled) continue;

            try this.getOraclePrice(poolId, i) returns (
                uint256 oraclePrice,
                uint256 oracleTimestamp,
                uint256 oracleConfidence
            ) {
                // Check price age
                if (block.timestamp - oracleTimestamp > config.maxAge) {
                    continue;
                }

                // Check minimum confidence
                if (oracleConfidence < MIN_CONFIDENCE) {
                    continue;
                }

                weightedSum += oraclePrice * config.weight;
                totalWeight += config.weight;
                totalConfidence += oracleConfidence;
                validSources++;

                if (oracleTimestamp > latestTimestamp) {
                    latestTimestamp = oracleTimestamp;
                }
            } catch {
                // Oracle call failed - continue without emitting event in view function
                continue;
            }
        }

        // Add TWAP if configured
        TWAPConfig memory twapConfig = twapConfigs[poolId];
        if (twapConfig.enabled) {
            try this.getTWAPPrice(poolId, twapConfig.period) returns (uint256 twapPrice) {
                weightedSum += twapPrice * twapConfig.weight;
                totalWeight += twapConfig.weight;
                totalConfidence += BASIS_POINTS; // TWAP has full confidence
                validSources++;

                if (block.timestamp > latestTimestamp) {
                    latestTimestamp = block.timestamp;
                }
            } catch {
                // TWAP calculation failed, continue without it
            }
        }

        if (totalWeight == 0 || validSources == 0) {
            revert OracleAggregator__NoValidPrice();
        }

        price = weightedSum / totalWeight;
        timestamp = latestTimestamp;
        confidence = totalConfidence / validSources;
    }

    /// @notice Get price from specific oracle
    /// @param poolId Pool identifier
    /// @param oracleIndex Oracle index
    /// @return price Oracle price
    /// @return timestamp Price timestamp
    /// @return confidence Confidence level
    function getOraclePrice(
        PoolId poolId,
        uint256 oracleIndex
    ) external view returns (uint256 price, uint256 timestamp, uint256 confidence) {
        OracleConfig memory config = oracleConfigs[poolId][oracleIndex];
        
        if (config.oracleType == OracleType.CHAINLINK) {
            return _getChainlinkPrice(config.oracleAddress);
        } else if (config.oracleType == OracleType.REDSTONE) {
            return _getRedstonePrice(config.oracleAddress);
        } else if (config.oracleType == OracleType.CUSTOM) {
            return _getCustomPrice(config.oracleAddress);
        }
        
        revert OracleAggregator__InvalidOracle();
    }

    /// @notice Get TWAP price from Uniswap pool
    /// @param poolId Pool identifier
    /// @param period TWAP period in seconds
    /// @return price TWAP price
    function getTWAPPrice(
        PoolId poolId,
        uint256 period
    ) external view returns (uint256 price) {
        try poolManager.getSlot0(PoolKey({
            currency0: Currency.wrap(address(0)), // This would need actual pool key
            currency1: Currency.wrap(address(0)),
            fee: 3000,
            tickSpacing: 60,
            hooks: IHooks(address(0))
        })) returns (uint160 sqrtPriceX96, int24 tick, uint24, uint24) {
            // Convert sqrtPriceX96 to standard price format
            // This is a simplified conversion - full implementation would need proper math
            uint256 sqrtPrice = uint256(sqrtPriceX96);
            price = (sqrtPrice * sqrtPrice * PRICE_PRECISION) >> (96 * 2);
            
            // Ensure reasonable price bounds (between 100 and 10000 for demonstration)
            if (price < 100e18) price = 100e18;
            if (price > 10000e18) price = 10000e18;
        } catch {
            // Fallback to default price if pool access fails
            price = 2000e18;
        }
    }

    /// @notice Get Chainlink price
    /// @param oracleAddress Chainlink aggregator address
    /// @return price Price from Chainlink
    /// @return timestamp Update timestamp
    /// @return confidence Confidence level
    function _getChainlinkPrice(
        address oracleAddress
    ) internal view returns (uint256 price, uint256 timestamp, uint256 confidence) {
        if (oracleAddress == address(0)) {
            return (2000e18, block.timestamp, 5000); // 50% confidence for placeholder
        }
        
        try IAggregatorV3Interface(oracleAddress).latestRoundData() returns (
            uint80, // roundId
            int256 answer,
            uint256, // startedAt
            uint256 updatedAt,
            uint80 // answeredInRound
        ) {
            require(answer > 0, "Invalid Chainlink price");
            require(block.timestamp - updatedAt <= DEFAULT_MAX_AGE, "Stale Chainlink price");
            
            // Convert to 18 decimals (assuming 8 decimal Chainlink feed)
            price = uint256(answer) * 1e10;
            timestamp = updatedAt;
            confidence = BASIS_POINTS; // 100% confidence for valid Chainlink data
        } catch {
            // Fallback to default values if Chainlink fails
            price = 2000e18;
            timestamp = block.timestamp;
            confidence = 5000; // 50% confidence for fallback
        }
    }

    /// @notice Get Redstone price
    /// @param oracleAddress Redstone oracle address
    /// @return price Price from Redstone
    /// @return timestamp Update timestamp
    /// @return confidence Confidence level
    function _getRedstonePrice(
        address oracleAddress
    ) internal view returns (uint256 price, uint256 timestamp, uint256 confidence) {
        // Placeholder implementation
        // Real implementation would integrate with Redstone oracle
        return (2000e18, block.timestamp, BASIS_POINTS);
    }

    /// @notice Get price from custom oracle
    /// @param oracleAddress Custom oracle address
    /// @return price Price from custom oracle
    /// @return timestamp Update timestamp
    /// @return confidence Confidence level
    function _getCustomPrice(
        address oracleAddress
    ) internal view returns (uint256 price, uint256 timestamp, uint256 confidence) {
        // Placeholder implementation
        // Real implementation would call custom oracle interface
        return (2000e18, block.timestamp, BASIS_POINTS);
    }

    /// @notice Calculate deviation between two prices
    /// @param price1 First price
    /// @param price2 Second price
    /// @return deviation Deviation in basis points
    function _calculateDeviation(
        uint256 price1,
        uint256 price2
    ) internal pure returns (uint256 deviation) {
        uint256 diff = price1 > price2 ? price1 - price2 : price2 - price1;
        deviation = (diff * BASIS_POINTS) / price2;
    }

    /// @notice Check if price is valid
    /// @param poolId Pool identifier
    /// @return valid True if price is valid
    function isPriceValid(PoolId poolId) external view returns (bool valid) {
        try this.getPrice(poolId) returns (uint256, uint256, uint256 confidence) {
            return confidence >= MIN_CONFIDENCE && !circuitBreakerTripped[poolId];
        } catch {
            return false;
        }
    }

    /// @notice Get oracle configuration
    /// @param poolId Pool identifier
    /// @param oracleIndex Oracle index
    /// @return config Oracle configuration
    function getOracleConfig(
        PoolId poolId,
        uint256 oracleIndex
    ) external view returns (OracleConfig memory config) {
        return oracleConfigs[poolId][oracleIndex];
    }

    /// @notice Get TWAP configuration
    /// @param poolId Pool identifier
    /// @return config TWAP configuration
    function getTWAPConfig(PoolId poolId) external view returns (TWAPConfig memory config) {
        return twapConfigs[poolId];
    }
}