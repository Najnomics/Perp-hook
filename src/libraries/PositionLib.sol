// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;

import {PoolId} from "v4-core/src/types/PoolId.sol";

/// @title PositionLib
/// @notice Library for position-related calculations and utilities
library PositionLib {
    /// @notice Position data structure
    struct Position {
        address trader;           // Position owner
        PoolId poolId;           // Pool identifier
        bool isLong;             // True for long, false for short
        uint256 size;            // Position size in base asset
        uint256 collateral;     // Margin posted
        uint256 leverage;       // Leverage multiplier (1-50)
        uint256 entryPrice;     // Average entry price (scaled by 1e18)
        uint256 lastFundingIndex; // Last funding index applied
        uint256 liquidationPrice; // Liquidation price (scaled by 1e18)
        MarginMode marginMode;  // Cross or isolated margin
        uint256 timestamp;      // Position creation timestamp
    }

    /// @notice Margin mode enumeration
    enum MarginMode {
        ISOLATED,
        CROSS
    }

    /// @notice Position limits and constants
    uint256 public constant MAX_LEVERAGE = 50;
    uint256 public constant MIN_LEVERAGE = 1;
    uint256 public constant MAINTENANCE_MARGIN = 250; // 2.5% in basis points
    uint256 public constant INITIAL_MARGIN = 200;     // 2% in basis points  
    uint256 public constant BASIS_POINTS = 10000;
    uint256 public constant PRICE_PRECISION = 1e18;

    /// @notice Calculate liquidation price for a position
    /// @param position The position data
    /// @param maintenanceMargin Maintenance margin requirement in basis points
    /// @return liquidationPrice The price at which liquidation occurs
    function calculateLiquidationPrice(
        Position memory position,
        uint256 maintenanceMargin
    ) internal pure returns (uint256 liquidationPrice) {
        if (position.size == 0) return 0;

        uint256 maintenanceAmount = (position.size * maintenanceMargin) / BASIS_POINTS;
        
        if (position.isLong) {
            // Long liquidation: entryPrice - (collateral - maintenanceAmount) / size
            if (position.collateral <= maintenanceAmount) {
                return 0; // Already liquidatable
            }
            uint256 buffer = position.collateral - maintenanceAmount;
            liquidationPrice = position.entryPrice - (buffer * PRICE_PRECISION) / position.size;
        } else {
            // Short liquidation: entryPrice + (collateral - maintenanceAmount) / size
            if (position.collateral <= maintenanceAmount) {
                return type(uint256).max; // Already liquidatable
            }
            uint256 buffer = position.collateral - maintenanceAmount;
            liquidationPrice = position.entryPrice + (buffer * PRICE_PRECISION) / position.size;
        }
    }

    /// @notice Calculate PnL for a position at current price
    /// @param position The position data
    /// @param currentPrice Current mark price (scaled by 1e18)
    /// @return pnl Profit/loss (positive for profit, negative for loss)
    function calculatePnL(
        Position memory position,
        uint256 currentPrice
    ) internal pure returns (int256 pnl) {
        if (position.size == 0) return 0;

        if (position.isLong) {
            // Long PnL: (currentPrice - entryPrice) * size / PRICE_PRECISION
            if (currentPrice >= position.entryPrice) {
                pnl = int256((currentPrice - position.entryPrice) * position.size / PRICE_PRECISION);
            } else {
                pnl = -int256((position.entryPrice - currentPrice) * position.size / PRICE_PRECISION);
            }
        } else {
            // Short PnL: (entryPrice - currentPrice) * size / PRICE_PRECISION
            if (position.entryPrice >= currentPrice) {
                pnl = int256((position.entryPrice - currentPrice) * position.size / PRICE_PRECISION);
            } else {
                pnl = -int256((currentPrice - position.entryPrice) * position.size / PRICE_PRECISION);
            }
        }
    }

    /// @notice Calculate margin ratio for a position
    /// @param position The position data
    /// @param currentPrice Current mark price
    /// @return marginRatio Current margin ratio in basis points
    function calculateMarginRatio(
        Position memory position,
        uint256 currentPrice
    ) internal pure returns (uint256 marginRatio) {
        if (position.size == 0) return BASIS_POINTS;

        int256 pnl = calculatePnL(position, currentPrice);
        int256 equity = int256(position.collateral) + pnl;
        
        if (equity <= 0) return 0;
        
        marginRatio = (uint256(equity) * BASIS_POINTS) / position.size;
    }

    /// @notice Check if position is liquidatable
    /// @param position The position data
    /// @param currentPrice Current mark price
    /// @param maintenanceMargin Maintenance margin in basis points
    /// @return liquidatable True if position should be liquidated
    function isLiquidatable(
        Position memory position,
        uint256 currentPrice,
        uint256 maintenanceMargin
    ) internal pure returns (bool liquidatable) {
        uint256 marginRatio = calculateMarginRatio(position, currentPrice);
        return marginRatio < maintenanceMargin;
    }

    /// @notice Calculate required collateral for a position
    /// @param size Position size
    /// @param leverage Leverage multiplier
    /// @param initialMargin Initial margin requirement in basis points
    /// @return requiredCollateral Minimum collateral needed
    function calculateRequiredCollateral(
        uint256 size,
        uint256 leverage,
        uint256 initialMargin
    ) internal pure returns (uint256 requiredCollateral) {
        require(leverage >= MIN_LEVERAGE && leverage <= MAX_LEVERAGE, "PositionLib: Invalid leverage");
        
        // Required collateral = size * initialMargin / BASIS_POINTS / leverage
        requiredCollateral = (size * initialMargin) / (BASIS_POINTS * leverage);
    }

    /// @notice Calculate position size from collateral and leverage
    /// @param collateral Collateral amount
    /// @param leverage Leverage multiplier
    /// @return size Position size
    function calculatePositionSize(
        uint256 collateral,
        uint256 leverage
    ) internal pure returns (uint256 size) {
        require(leverage >= MIN_LEVERAGE && leverage <= MAX_LEVERAGE, "PositionLib: Invalid leverage");
        
        size = collateral * leverage;
    }

    /// @notice Validate position parameters
    /// @param size Position size
    /// @param collateral Collateral amount
    /// @param leverage Leverage multiplier
    /// @return valid True if parameters are valid
    function validatePositionParams(
        uint256 size,
        uint256 collateral,
        uint256 leverage
    ) internal pure returns (bool valid) {
        if (size == 0 || collateral == 0) return false;
        if (leverage < MIN_LEVERAGE || leverage > MAX_LEVERAGE) return false;
        
        uint256 expectedSize = calculatePositionSize(collateral, leverage);
        return size == expectedSize;
    }

    /// @notice Calculate trading fees
    /// @param size Position size
    /// @param feeRate Fee rate in basis points
    /// @return fee Trading fee amount
    function calculateTradingFee(
        uint256 size,
        uint256 feeRate
    ) internal pure returns (uint256 fee) {
        fee = (size * feeRate) / BASIS_POINTS;
    }

    /// @notice Update position with new collateral
    /// @param position Position to update
    /// @param collateralDelta Change in collateral (positive for increase)
    /// @return updatedPosition Updated position
    function updateCollateral(
        Position memory position,
        int256 collateralDelta
    ) internal pure returns (Position memory updatedPosition) {
        updatedPosition = position;
        
        if (collateralDelta >= 0) {
            updatedPosition.collateral += uint256(collateralDelta);
        } else {
            uint256 decrease = uint256(-collateralDelta);
            require(position.collateral >= decrease, "PositionLib: Insufficient collateral");
            updatedPosition.collateral -= decrease;
        }
        
        // Recalculate liquidation price
        updatedPosition.liquidationPrice = calculateLiquidationPrice(
            updatedPosition,
            MAINTENANCE_MARGIN
        );
    }
}