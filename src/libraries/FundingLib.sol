// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;

import {PoolId} from "v4-core/src/types/PoolId.sol";

/// @title FundingLib
/// @notice Library for funding rate calculations and management
library FundingLib {
    /// @notice Funding rate state for a pool
    struct FundingState {
        int256 cumulativeFundingRate;  // Cumulative funding rate (scaled by 1e18)
        uint256 lastFundingTime;       // Last time funding was updated
        int256 currentFundingRate;     // Current funding rate (per second)
        uint256 longOpenInterest;      // Total long open interest
        uint256 shortOpenInterest;     // Total short open interest
        uint256 lastMarkPrice;         // Last recorded mark price
        uint256 lastIndexPrice;        // Last recorded index price
    }

    /// @notice Position funding info
    struct PositionFunding {
        int256 lastFundingIndex;       // Last funding index when position was updated
        int256 accruedFunding;         // Total accrued funding for position
    }

    /// @notice Funding constants
    uint256 public constant FUNDING_INTERVAL = 8 hours;
    int256 public constant DAMPING_FACTOR = 1e14; // 0.01% (1e14 / 1e18)
    int256 public constant MAX_FUNDING_RATE = 5e15; // 0.5% max per interval
    int256 public constant FUNDING_PRECISION = 1e18;
    uint256 public constant BASIS_POINTS = 10000;

    /// @notice Calculate funding rate based on mark and index prices
    /// @param markPrice Current trading price in the pool
    /// @param indexPrice Oracle-provided spot price
    /// @param longOI Total long open interest
    /// @param shortOI Total short open interest
    /// @return fundingRate Funding rate per second (scaled by 1e18)
    function calculateFundingRate(
        uint256 markPrice,
        uint256 indexPrice,
        uint256 longOI,
        uint256 shortOI
    ) internal pure returns (int256 fundingRate) {
        // Base funding rate: k * (markPrice - indexPrice) / indexPrice
        int256 priceDivergence = (int256(markPrice) - int256(indexPrice)) * FUNDING_PRECISION / int256(indexPrice);
        int256 baseFunding = priceDivergence * DAMPING_FACTOR / FUNDING_PRECISION;
        
        // Open interest imbalance factor
        int256 oiImbalance = 0;
        uint256 totalOI = longOI + shortOI;
        
        if (totalOI > 0) {
            // Calculate imbalance: (longOI - shortOI) / totalOI
            oiImbalance = (int256(longOI) - int256(shortOI)) * FUNDING_PRECISION / int256(totalOI);
            // Apply smaller weight to OI imbalance
            oiImbalance = oiImbalance * DAMPING_FACTOR / FUNDING_PRECISION / 2;
        }
        
        fundingRate = baseFunding + oiImbalance;
        
        // Apply rate cap
        if (fundingRate > MAX_FUNDING_RATE) {
            fundingRate = MAX_FUNDING_RATE;
        } else if (fundingRate < -MAX_FUNDING_RATE) {
            fundingRate = -MAX_FUNDING_RATE;
        }
        
        // Convert to per-second rate
        fundingRate = fundingRate / int256(FUNDING_INTERVAL);
    }

    /// @notice Update funding state for a pool
    /// @param state Current funding state
    /// @param markPrice Current mark price
    /// @param indexPrice Current index price
    /// @return updatedState Updated funding state
    function updateFundingState(
        FundingState memory state,
        uint256 markPrice,
        uint256 indexPrice
    ) internal view returns (FundingState memory updatedState) {
        updatedState = state;
        updatedState.lastMarkPrice = markPrice;
        updatedState.lastIndexPrice = indexPrice;
        
        uint256 timeDelta = block.timestamp - state.lastFundingTime;
        if (timeDelta == 0) return updatedState;
        
        // Calculate new funding rate
        int256 newFundingRate = calculateFundingRate(
            markPrice,
            indexPrice,
            state.longOpenInterest,
            state.shortOpenInterest
        );
        
        // Update cumulative funding rate
        int256 fundingAccrual = state.currentFundingRate * int256(timeDelta);
        updatedState.cumulativeFundingRate += fundingAccrual;
        updatedState.currentFundingRate = newFundingRate;
        updatedState.lastFundingTime = block.timestamp;
    }

    /// @notice Calculate funding payment for a position
    /// @param positionSize Position size
    /// @param isLong True if long position
    /// @param entryFundingIndex Funding index when position opened
    /// @param currentFundingIndex Current cumulative funding index
    /// @return fundingPayment Payment amount (positive = pay, negative = receive)
    function calculateFundingPayment(
        uint256 positionSize,
        bool isLong,
        int256 entryFundingIndex,
        int256 currentFundingIndex
    ) internal pure returns (int256 fundingPayment) {
        if (positionSize == 0) return 0;
        
        int256 fundingDelta = currentFundingIndex - entryFundingIndex;
        
        // Longs pay positive funding, shorts pay negative funding
        if (isLong) {
            fundingPayment = int256(positionSize) * fundingDelta / FUNDING_PRECISION;
        } else {
            fundingPayment = -int256(positionSize) * fundingDelta / FUNDING_PRECISION;
        }
    }

    /// @notice Apply funding to position
    /// @param positionFunding Position funding info
    /// @param positionSize Position size
    /// @param isLong True if long position
    /// @param currentIndex Current funding index
    /// @return payment Funding payment (positive = pay, negative = receive)
    /// @return updatedFunding Updated position funding info
    function applyFunding(
        PositionFunding memory positionFunding,
        uint256 positionSize,
        bool isLong,
        int256 currentIndex
    ) internal pure returns (int256 payment, PositionFunding memory updatedFunding) {
        payment = calculateFundingPayment(
            positionSize,
            isLong,
            positionFunding.lastFundingIndex,
            currentIndex
        );
        
        updatedFunding = PositionFunding({
            lastFundingIndex: currentIndex,
            accruedFunding: positionFunding.accruedFunding + payment
        });
    }

    /// @notice Update open interest when position changes
    /// @param state Current funding state
    /// @param sizeDelta Change in position size (positive for increase)
    /// @param isLong True if long position
    /// @return updatedState Updated funding state
    function updateOpenInterest(
        FundingState memory state,
        int256 sizeDelta,
        bool isLong
    ) internal pure returns (FundingState memory updatedState) {
        updatedState = state;
        
        if (isLong) {
            if (sizeDelta >= 0) {
                updatedState.longOpenInterest += uint256(sizeDelta);
            } else {
                uint256 decrease = uint256(-sizeDelta);
                updatedState.longOpenInterest = state.longOpenInterest > decrease 
                    ? state.longOpenInterest - decrease 
                    : 0;
            }
        } else {
            if (sizeDelta >= 0) {
                updatedState.shortOpenInterest += uint256(sizeDelta);
            } else {
                uint256 decrease = uint256(-sizeDelta);
                updatedState.shortOpenInterest = state.shortOpenInterest > decrease 
                    ? state.shortOpenInterest - decrease 
                    : 0;
            }
        }
    }

    /// @notice Calculate funding rate for display (annualized percentage)
    /// @param fundingRatePerSecond Funding rate per second
    /// @return annualizedRate Annual funding rate in basis points
    function getAnnualizedFundingRate(
        int256 fundingRatePerSecond
    ) internal pure returns (int256 annualizedRate) {
        // Convert per-second rate to annual rate
        // Seconds per year = 365.25 * 24 * 3600 = 31,557,600
        annualizedRate = fundingRatePerSecond * 31557600 * int256(BASIS_POINTS) / FUNDING_PRECISION;
    }

    /// @notice Calculate 8-hour funding rate for display
    /// @param fundingRatePerSecond Funding rate per second
    /// @return intervalRate 8-hour funding rate in basis points
    function getIntervalFundingRate(
        int256 fundingRatePerSecond
    ) internal pure returns (int256 intervalRate) {
        intervalRate = fundingRatePerSecond * int256(FUNDING_INTERVAL) * int256(BASIS_POINTS) / FUNDING_PRECISION;
    }

    /// @notice Check if funding update is needed
    /// @param lastUpdateTime Last funding update timestamp
    /// @return needed True if update is needed
    function needsFundingUpdate(
        uint256 lastUpdateTime
    ) internal view returns (bool needed) {
        needed = block.timestamp >= lastUpdateTime + FUNDING_INTERVAL;
    }

    /// @notice Calculate optimal funding rate to minimize divergence
    /// @param targetUtilization Target utilization rate (50% = 5000 basis points)
    /// @param currentUtilization Current utilization rate
    /// @param markPrice Current mark price
    /// @param indexPrice Current index price
    /// @return optimalRate Optimal funding rate
    function calculateOptimalFundingRate(
        uint256 targetUtilization,
        uint256 currentUtilization,
        uint256 markPrice,
        uint256 indexPrice
    ) internal pure returns (int256 optimalRate) {
        // Base rate from price divergence
        int256 baseRate = calculateFundingRate(markPrice, indexPrice, 1, 1);
        
        // Adjust based on utilization divergence
        int256 utilizationDelta = int256(currentUtilization) - int256(targetUtilization);
        int256 utilizationAdjustment = utilizationDelta * DAMPING_FACTOR / int256(BASIS_POINTS);
        
        optimalRate = baseRate + utilizationAdjustment;
        
        // Apply rate caps
        if (optimalRate > MAX_FUNDING_RATE / int256(FUNDING_INTERVAL)) {
            optimalRate = MAX_FUNDING_RATE / int256(FUNDING_INTERVAL);
        } else if (optimalRate < -MAX_FUNDING_RATE / int256(FUNDING_INTERVAL)) {
            optimalRate = -MAX_FUNDING_RATE / int256(FUNDING_INTERVAL);
        }
    }
}