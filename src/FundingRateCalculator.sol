// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;

import {PoolId} from "v4-core/src/types/PoolId.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {OracleAggregator} from "./OracleAggregator.sol";
import {FundingLib} from "./libraries/FundingLib.sol";

/// @title FundingRateCalculator
/// @notice Calculates and manages funding rates for perpetual contracts
contract FundingRateCalculator is Ownable {
    
    /// @notice Funding rate parameters per pool
    struct FundingParams {
        bool enabled;                    // Whether funding is enabled for this pool
        int256 dampingFactor;            // Damping factor for rate calculation
        int256 maxFundingRate;           // Maximum funding rate per interval
        uint256 fundingInterval;         // Funding payment interval
        uint256 priceImpactThreshold;    // Price impact threshold for rate adjustment
        uint256 utilizationThreshold;    // Utilization threshold for rate scaling
    }

    /// @notice Enhanced funding state with additional metrics
    struct EnhancedFundingState {
        FundingLib.FundingState baseState;      // Base funding state from library
        uint256 volumeWeightedPrice;            // Volume-weighted average price
        uint256 totalVolume24h;                 // 24-hour trading volume
        uint256 avgPositionSize;                // Average position size
        uint256 liquidationRate;                // Recent liquidation rate
        uint256 utilizationRate;                // Pool utilization rate
        int256 sentimentIndex;                  // Market sentiment index (-100 to +100)
    }

    /// @notice Oracle integration
    OracleAggregator public immutable oracleAggregator;

    /// @notice Funding parameters per pool
    mapping(PoolId => FundingParams) public fundingParams;
    
    /// @notice Enhanced funding states per pool
    mapping(PoolId => EnhancedFundingState) public enhancedFundingStates;
    
    /// @notice Historical funding rates (last 24 entries = 24 hours of 8-hour intervals)
    mapping(PoolId => int256[]) public historicalRates;
    
    /// @notice Volume tracking for VWAP calculation
    mapping(PoolId => mapping(uint256 => uint256)) public hourlyVolume; // hour -> volume
    mapping(PoolId => mapping(uint256 => uint256)) public hourlyVWAP;   // hour -> VWAP
    
    /// @notice Position size tracking
    mapping(PoolId => uint256[]) public recentPositionSizes;
    
    /// @notice Events
    event FundingRateUpdated(
        PoolId indexed poolId,
        int256 oldRate,
        int256 newRate,
        uint256 timestamp,
        string reason
    );
    
    event FundingParamsUpdated(
        PoolId indexed poolId,
        FundingParams params
    );
    
    event AnomalousActivityDetected(
        PoolId indexed poolId,
        string activityType,
        uint256 value,
        uint256 threshold
    );

    /// @notice Constants
    int256 public constant DEFAULT_DAMPING_FACTOR = 1e14; // 0.01%
    int256 public constant DEFAULT_MAX_FUNDING_RATE = 5e15; // 0.5%
    uint256 public constant DEFAULT_FUNDING_INTERVAL = 8 hours;
    uint256 public constant BASIS_POINTS = 10000;
    uint256 public constant SENTIMENT_THRESHOLD = 70; // 70% threshold for extreme sentiment

    /// @notice Constructor
    /// @param _oracleAggregator Oracle aggregator for price feeds
    constructor(OracleAggregator _oracleAggregator) Ownable(msg.sender) {
        oracleAggregator = _oracleAggregator;
    }

    /// @notice Configure funding parameters for a pool
    /// @param poolId Pool identifier
    /// @param params Funding parameters
    function configureFunding(PoolId poolId, FundingParams calldata params) external onlyOwner {
        require(params.dampingFactor > 0, "Invalid damping factor");
        require(params.maxFundingRate > 0, "Invalid max funding rate");
        require(params.fundingInterval > 0, "Invalid funding interval");
        
        fundingParams[poolId] = params;
        
        emit FundingParamsUpdated(poolId, params);
    }

    /// @notice Update funding rate for a pool with enhanced calculations
    /// @param poolId Pool identifier
    /// @param longOI Current long open interest
    /// @param shortOI Current short open interest
    /// @param recentVolume Recent trading volume
    /// @param avgPositionSize Average position size
    /// @return newFundingRate Updated funding rate
    function updateFundingRate(
        PoolId poolId,
        uint256 longOI,
        uint256 shortOI,
        uint256 recentVolume,
        uint256 avgPositionSize
    ) external returns (int256 newFundingRate) {
        FundingParams memory params = fundingParams[poolId];
        require(params.enabled, "Funding not enabled for pool");
        
        // Get current and index prices
        (uint256 markPrice, , uint256 confidence) = oracleAggregator.getPrice(poolId);
        require(confidence >= 8000, "Insufficient price confidence"); // 80% minimum
        
        // Calculate base funding rate using library
        int256 baseFundingRate = FundingLib.calculateFundingRate(
            markPrice,
            markPrice, // Using mark price as index price for now - would be separate oracle in production
            longOI,
            shortOI
        );

        // Apply enhanced calculations
        newFundingRate = _calculateEnhancedFundingRate(
            poolId,
            baseFundingRate,
            markPrice,
            longOI,
            shortOI,
            recentVolume,
            avgPositionSize
        );

        // Update enhanced funding state
        _updateEnhancedState(poolId, newFundingRate, markPrice, recentVolume, avgPositionSize);

        emit FundingRateUpdated(
            poolId,
            enhancedFundingStates[poolId].baseState.currentFundingRate,
            newFundingRate,
            block.timestamp,
            "Regular update"
        );
    }

    /// @notice Calculate enhanced funding rate with multiple factors
    /// @param poolId Pool identifier
    /// @param baseFundingRate Base funding rate from library
    /// @param markPrice Current mark price
    /// @param longOI Long open interest
    /// @param shortOI Short open interest
    /// @param volume Recent volume
    /// @param avgPositionSize Average position size
    /// @return enhancedRate Enhanced funding rate
    function _calculateEnhancedFundingRate(
        PoolId poolId,
        int256 baseFundingRate,
        uint256 markPrice,
        uint256 longOI,
        uint256 shortOI,
        uint256 volume,
        uint256 avgPositionSize
    ) internal view returns (int256 enhancedRate) {
        FundingParams memory params = fundingParams[poolId];
        EnhancedFundingState memory state = enhancedFundingStates[poolId];
        
        enhancedRate = baseFundingRate;

        // Factor 1: Volume-weighted price adjustment
        if (volume > 0 && state.totalVolume24h > 0) {
            uint256 currentVWAP = _calculateVWAP(poolId);
            if (currentVWAP > 0) {
                int256 vwapDivergence = (int256(markPrice) - int256(currentVWAP)) * 1e18 / int256(currentVWAP);
                int256 vwapAdjustment = vwapDivergence * params.dampingFactor / 1e18 / 4; // Smaller weight
                enhancedRate += vwapAdjustment;
            }
        }

        // Factor 2: Position size imbalance
        if (avgPositionSize > 0 && state.avgPositionSize > 0) {
            uint256 sizeRatio = (avgPositionSize * 1e18) / state.avgPositionSize;
            if (sizeRatio > 12e17) { // >20% increase in avg position size
                // Large positions forming - increase funding to discourage crowding
                int256 sizeAdjustment = int256(sizeRatio - 1e18) * params.dampingFactor / 1e18 / 2;
                enhancedRate += sizeAdjustment;
            }
        }

        // Factor 3: Liquidation rate adjustment
        if (state.liquidationRate > 100) { // >1% liquidation rate
            // High liquidation rate - reduce funding to stabilize
            int256 liquidationAdjustment = -int256(state.liquidationRate * uint256(params.dampingFactor)) / 10000;
            enhancedRate += liquidationAdjustment;
        }

        // Factor 4: Sentiment index adjustment
        if (state.sentimentIndex > int256(SENTIMENT_THRESHOLD)) {
            // Extreme bullish sentiment - increase funding for longs
            enhancedRate += params.dampingFactor / 2;
        } else if (state.sentimentIndex < -int256(SENTIMENT_THRESHOLD)) {
            // Extreme bearish sentiment - increase funding for shorts
            enhancedRate -= params.dampingFactor / 2;
        }

        // Factor 5: Utilization-based scaling
        if (state.utilizationRate > params.utilizationThreshold) {
            // High utilization - scale up funding
            uint256 utilizationMultiplier = (state.utilizationRate * 1e18) / params.utilizationThreshold;
            enhancedRate = enhancedRate * int256(utilizationMultiplier) / 1e18;
        }

        // Apply maximum funding rate limits
        if (enhancedRate > params.maxFundingRate) {
            enhancedRate = params.maxFundingRate;
        } else if (enhancedRate < -params.maxFundingRate) {
            enhancedRate = -params.maxFundingRate;
        }
    }

    /// @notice Update enhanced funding state
    /// @param poolId Pool identifier
    /// @param newFundingRate New funding rate
    /// @param markPrice Current mark price
    /// @param volume Recent volume
    /// @param avgPositionSize Average position size
    function _updateEnhancedState(
        PoolId poolId,
        int256 newFundingRate,
        uint256 markPrice,
        uint256 volume,
        uint256 avgPositionSize
    ) internal {
        EnhancedFundingState storage state = enhancedFundingStates[poolId];
        
        // Update base state
        state.baseState.currentFundingRate = newFundingRate;
        state.baseState.lastFundingTime = block.timestamp;
        state.baseState.lastMarkPrice = markPrice;
        
        // Update cumulative funding rate
        uint256 timeDelta = block.timestamp - state.baseState.lastFundingTime;
        if (timeDelta > 0) {
            state.baseState.cumulativeFundingRate += newFundingRate * int256(timeDelta);
        }
        
        // Update volume metrics
        state.totalVolume24h += volume;
        state.avgPositionSize = avgPositionSize;
        
        // Update VWAP
        uint256 currentHour = block.timestamp / 1 hours;
        hourlyVolume[poolId][currentHour] += volume;
        
        if (volume > 0) {
            uint256 currentVWAP = hourlyVWAP[poolId][currentHour];
            hourlyVWAP[poolId][currentHour] = (currentVWAP * hourlyVolume[poolId][currentHour - 1] + markPrice * volume) / 
                                             (hourlyVolume[poolId][currentHour - 1] + volume);
        }
        
        // Update historical rates
        historicalRates[poolId].push(newFundingRate);
        if (historicalRates[poolId].length > 72) { // Keep 72 entries (72 * 8 hours = 24 days)
            // Shift array left
            for (uint256 i = 0; i < historicalRates[poolId].length - 1; i++) {
                historicalRates[poolId][i] = historicalRates[poolId][i + 1];
            }
            historicalRates[poolId].pop();
        }
        
        // Calculate sentiment index
        state.sentimentIndex = _calculateSentimentIndex(poolId);
    }

    /// @notice Calculate volume-weighted average price
    /// @param poolId Pool identifier
    /// @return vwap Volume-weighted average price
    function _calculateVWAP(PoolId poolId) internal view returns (uint256 vwap) {
        uint256 currentHour = block.timestamp / 1 hours;
        uint256 totalVolume = 0;
        uint256 totalValue = 0;
        
        // Calculate VWAP over last 24 hours
        for (uint256 i = 0; i < 24; i++) {
            uint256 hour = currentHour - i;
            uint256 volume = hourlyVolume[poolId][hour];
            uint256 price = hourlyVWAP[poolId][hour];
            
            totalVolume += volume;
            totalValue += volume * price;
        }
        
        if (totalVolume > 0) {
            vwap = totalValue / totalVolume;
        }
    }

    /// @notice Calculate market sentiment index based on funding rate history
    /// @param poolId Pool identifier
    /// @return sentiment Sentiment index (-100 to +100)
    function _calculateSentimentIndex(PoolId poolId) internal view returns (int256 sentiment) {
        int256[] memory rates = historicalRates[poolId];
        if (rates.length < 8) return 0; // Need at least 8 data points
        
        int256 avgRate = 0;
        uint256 positiveCount = 0;
        
        // Look at last 8 funding periods (2.5 days)
        uint256 startIndex = rates.length > 8 ? rates.length - 8 : 0;
        
        for (uint256 i = startIndex; i < rates.length; i++) {
            avgRate += rates[i];
            if (rates[i] > 0) positiveCount++;
        }
        
        avgRate = avgRate / int256(rates.length - startIndex);
        
        // Calculate sentiment based on:
        // 1. Average funding rate direction and magnitude
        // 2. Consistency of direction (what % are positive)
        int256 magnitudeSentiment = avgRate * 1000 / int256(FundingLib.MAX_FUNDING_RATE); // -1000 to +1000
        int256 consistencySentiment = int256(positiveCount * 200 / (rates.length - startIndex)) - 100; // -100 to +100
        
        sentiment = (magnitudeSentiment + consistencySentiment) / 2;
        
        // Cap at -100 to +100
        if (sentiment > 100) sentiment = 100;
        if (sentiment < -100) sentiment = -100;
    }

    /// @notice Get funding rate prediction for next period
    /// @param poolId Pool identifier
    /// @param longOI Projected long OI
    /// @param shortOI Projected short OI
    /// @return predictedRate Predicted funding rate
    /// @return confidence Confidence level (0-100)
    function getFundingRatePrediction(
        PoolId poolId,
        uint256 longOI,
        uint256 shortOI
    ) external view returns (int256 predictedRate, uint256 confidence) {
        FundingParams memory params = fundingParams[poolId];
        if (!params.enabled) return (0, 0);
        
        // Use historical data to predict next rate
        int256[] memory rates = historicalRates[poolId];
        if (rates.length < 3) return (0, 10); // Low confidence with limited data
        
        // Simple moving average of last 3 rates
        int256 recentAvg = (rates[rates.length - 1] + rates[rates.length - 2] + rates[rates.length - 3]) / 3;
        
        // Adjust based on current OI imbalance
        uint256 totalOI = longOI + shortOI;
        if (totalOI > 0) {
            int256 imbalance = (int256(longOI) - int256(shortOI)) * 1e18 / int256(totalOI);
            int256 imbalanceAdjustment = imbalance * params.dampingFactor / 1e18;
            predictedRate = recentAvg + imbalanceAdjustment;
        } else {
            predictedRate = recentAvg;
        }
        
        // Calculate confidence based on rate stability
        int256 volatility = 0;
        for (uint256 i = rates.length >= 5 ? rates.length - 5 : 0; i < rates.length - 1; i++) {
            int256 diff = rates[i + 1] - rates[i];
            volatility += diff > 0 ? diff : -diff;
        }
        
        // Lower volatility = higher confidence
        confidence = volatility < params.maxFundingRate ? 90 - uint256(volatility * 90 / params.maxFundingRate) : 10;
    }

    /// @notice Get funding rate statistics
    /// @param poolId Pool identifier
    /// @return currentRate Current funding rate
    /// @return avgRate24h Average funding rate over 24 hours
    /// @return minRate24h Minimum funding rate over 24 hours
    /// @return maxRate24h Maximum funding rate over 24 hours
    /// @return volatility Funding rate volatility
    /// @return sentimentIndex Market sentiment index
    function getFundingStats(PoolId poolId) external view returns (
        int256 currentRate,
        int256 avgRate24h,
        int256 minRate24h,
        int256 maxRate24h,
        uint256 volatility,
        int256 sentimentIndex
    ) {
        EnhancedFundingState memory state = enhancedFundingStates[poolId];
        currentRate = state.baseState.currentFundingRate;
        sentimentIndex = state.sentimentIndex;
        
        int256[] memory rates = historicalRates[poolId];
        if (rates.length == 0) return (currentRate, 0, 0, 0, 0, sentimentIndex);
        
        // Calculate stats for last 24 hours (3 periods of 8 hours each)
        uint256 periodsToAnalyze = rates.length > 3 ? 3 : rates.length;
        uint256 startIndex = rates.length - periodsToAnalyze;
        
        int256 sum = 0;
        minRate24h = rates[startIndex];
        maxRate24h = rates[startIndex];
        
        for (uint256 i = startIndex; i < rates.length; i++) {
            sum += rates[i];
            if (rates[i] < minRate24h) minRate24h = rates[i];
            if (rates[i] > maxRate24h) maxRate24h = rates[i];
        }
        
        avgRate24h = sum / int256(periodsToAnalyze);
        
        // Calculate volatility as standard deviation
        int256 varianceSum = 0;
        for (uint256 i = startIndex; i < rates.length; i++) {
            int256 diff = rates[i] - avgRate24h;
            varianceSum += diff * diff;
        }
        
        volatility = uint256(varianceSum / int256(periodsToAnalyze));
    }

    /// @notice Emergency funding rate override (governance only)
    /// @param poolId Pool identifier
    /// @param newRate New funding rate
    /// @param reason Reason for override
    function emergencySetFundingRate(
        PoolId poolId,
        int256 newRate,
        string calldata reason
    ) external onlyOwner {
        FundingParams memory params = fundingParams[poolId];
        require(params.enabled, "Funding not enabled");
        require(newRate <= params.maxFundingRate && newRate >= -params.maxFundingRate, "Rate exceeds limits");
        
        EnhancedFundingState storage state = enhancedFundingStates[poolId];
        int256 oldRate = state.baseState.currentFundingRate;
        
        state.baseState.currentFundingRate = newRate;
        state.baseState.lastFundingTime = block.timestamp;
        
        emit FundingRateUpdated(poolId, oldRate, newRate, block.timestamp, reason);
    }
}