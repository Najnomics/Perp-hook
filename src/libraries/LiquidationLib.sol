// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;

import {PositionLib} from "./PositionLib.sol";

/// @title LiquidationLib
/// @notice Library for liquidation-related calculations and logic
library LiquidationLib {
    using PositionLib for PositionLib.Position;

    /// @notice Liquidation result structure
    struct LiquidationResult {
        uint256 liquidationPrice;    // Price at which liquidation occurred
        uint256 liquidationFee;      // Fee paid to liquidator
        uint256 remainingCollateral; // Remaining collateral after liquidation
        uint256 insuranceFund;       // Amount sent to insurance fund
        int256 realizedPnL;          // Realized PnL from liquidation
    }

    /// @notice Liquidation constants
    uint256 public constant LIQUIDATION_FEE_RATE = 100;    // 1% in basis points
    uint256 public constant MAX_LIQUIDATION_FEE = 500;     // 5% maximum
    uint256 public constant LIQUIDATOR_REWARD = 100;       // 1% base reward
    uint256 public constant EARLY_LIQUIDATION_BONUS = 50;  // 0.5% bonus
    uint256 public constant BASIS_POINTS = 10000;

    /// @notice Calculate liquidation reward for liquidator
    /// @param positionSize Size of position being liquidated
    /// @param marginRatio Current margin ratio in basis points
    /// @return liquidatorReward Reward amount for liquidator
    function calculateLiquidationReward(
        uint256 positionSize,
        uint256 marginRatio
    ) internal pure returns (uint256 liquidatorReward) {
        uint256 baseReward = (positionSize * LIQUIDATOR_REWARD) / BASIS_POINTS;
        
        // Early liquidation bonus for positions with very low margin
        if (marginRatio < 100) { // Less than 1% margin
            uint256 bonus = (positionSize * EARLY_LIQUIDATION_BONUS) / BASIS_POINTS;
            liquidatorReward = baseReward + bonus;
        } else {
            liquidatorReward = baseReward;
        }

        // Cap the maximum reward
        uint256 maxReward = (positionSize * MAX_LIQUIDATION_FEE) / BASIS_POINTS;
        if (liquidatorReward > maxReward) {
            liquidatorReward = maxReward;
        }
    }

    /// @notice Execute liquidation calculations
    /// @param position Position being liquidated
    /// @param currentPrice Current mark price
    /// @return result Liquidation calculation results
    function executeLiquidation(
        PositionLib.Position memory position,
        uint256 currentPrice
    ) internal pure returns (LiquidationResult memory result) {
        // Calculate PnL at liquidation
        result.realizedPnL = PositionLib.calculatePnL(position, currentPrice);
        result.liquidationPrice = currentPrice;
        
        // Calculate margin ratio for reward calculation
        uint256 marginRatio = PositionLib.calculateMarginRatio(position, currentPrice);
        
        // Calculate liquidation fee (reward for liquidator)
        result.liquidationFee = calculateLiquidationReward(position.size, marginRatio);
        
        // Calculate remaining collateral after PnL and fees
        int256 remainingValue = int256(position.collateral) + result.realizedPnL - int256(result.liquidationFee);
        
        if (remainingValue > 0) {
            result.remainingCollateral = uint256(remainingValue);
            result.insuranceFund = 0;
        } else {
            // Underwater liquidation - insurance fund covers the loss
            result.remainingCollateral = 0;
            result.insuranceFund = uint256(-remainingValue);
        }
    }

    /// @notice Check if liquidation is profitable for liquidator
    /// @param position Position to check
    /// @param currentPrice Current price
    /// @param gasUsed Estimated gas used for liquidation
    /// @param gasPrice Current gas price
    /// @return profitable True if liquidation is profitable
    function isLiquidationProfitable(
        PositionLib.Position memory position,
        uint256 currentPrice,
        uint256 gasUsed,
        uint256 gasPrice
    ) internal pure returns (bool profitable) {
        uint256 marginRatio = PositionLib.calculateMarginRatio(position, currentPrice);
        uint256 reward = calculateLiquidationReward(position.size, marginRatio);
        uint256 gasCost = gasUsed * gasPrice;
        
        return reward > gasCost;
    }

    /// @notice Calculate maximum liquidatable size to prevent market impact
    /// @param position Position being liquidated
    /// @param poolLiquidity Available liquidity in pool
    /// @param maxImpact Maximum allowed price impact in basis points
    /// @return maxSize Maximum size that can be liquidated
    function calculateMaxLiquidatableSize(
        PositionLib.Position memory position,
        uint256 poolLiquidity,
        uint256 maxImpact
    ) internal pure returns (uint256 maxSize) {
        // Prevent liquidations that would cause excessive price impact
        uint256 maxImpactSize = (poolLiquidity * maxImpact) / BASIS_POINTS;
        maxSize = position.size > maxImpactSize ? maxImpactSize : position.size;
    }

    /// @notice Calculate partial liquidation amount
    /// @param position Position being partially liquidated
    /// @param targetMarginRatio Target margin ratio after partial liquidation
    /// @param currentPrice Current mark price
    /// @return liquidationAmount Amount to liquidate
    function calculatePartialLiquidation(
        PositionLib.Position memory position,
        uint256 targetMarginRatio,
        uint256 currentPrice
    ) internal pure returns (uint256 liquidationAmount) {
        uint256 currentMarginRatio = PositionLib.calculateMarginRatio(position, currentPrice);
        
        if (currentMarginRatio >= targetMarginRatio) {
            return 0; // No liquidation needed
        }

        // Calculate how much size needs to be reduced
        int256 pnl = PositionLib.calculatePnL(position, currentPrice);
        int256 equity = int256(position.collateral) + pnl;
        
        if (equity <= 0) {
            return position.size; // Full liquidation
        }

        // Calculate required size reduction
        uint256 targetSize = (uint256(equity) * BASIS_POINTS) / targetMarginRatio;
        
        if (targetSize >= position.size) {
            return 0; // No liquidation needed
        }

        liquidationAmount = position.size - targetSize;
    }

    /// @notice Validate liquidation conditions
    /// @param position Position to validate
    /// @param currentPrice Current price
    /// @param liquidator Address attempting liquidation
    /// @return valid True if liquidation is valid
    /// @return reason Reason for validation failure (if any)
    function validateLiquidation(
        PositionLib.Position memory position,
        uint256 currentPrice,
        address liquidator
    ) internal pure returns (bool valid, string memory reason) {
        // Check if position exists
        if (position.size == 0) {
            return (false, "Position does not exist");
        }

        // Check if position is actually liquidatable
        if (!PositionLib.isLiquidatable(position, currentPrice, PositionLib.MAINTENANCE_MARGIN)) {
            return (false, "Position is not liquidatable");
        }

        // Check liquidator is not the position owner (prevent self-liquidation)
        if (liquidator == position.trader) {
            return (false, "Self-liquidation not allowed");
        }

        return (true, "");
    }

    /// @notice Calculate liquidation priority score (higher score = higher priority)
    /// @param position Position to score
    /// @param currentPrice Current price
    /// @return score Priority score
    function calculateLiquidationPriority(
        PositionLib.Position memory position,
        uint256 currentPrice
    ) internal pure returns (uint256 score) {
        uint256 marginRatio = PositionLib.calculateMarginRatio(position, currentPrice);
        
        // Lower margin ratio = higher priority
        score = BASIS_POINTS - marginRatio;
        
        // Bonus for larger positions (more reward for liquidator)
        if (position.size > 1000 ether) {
            score += 100; // Small bonus for large positions
        }

        // Time-based priority (older positions get slight priority)
        uint256 age = block.timestamp - position.timestamp;
        if (age > 1 hours) {
            score += age / 1 hours; // 1 point per hour
        }
    }
}