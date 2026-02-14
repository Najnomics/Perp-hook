// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;

import {PoolId} from "v4-core/src/types/PoolId.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

import {PositionLib} from "./libraries/PositionLib.sol";
import {LiquidationLib} from "./libraries/LiquidationLib.sol";
import {OracleAggregator} from "./OracleAggregator.sol";
import {InsuranceFund} from "./InsuranceFund.sol";

/// @notice PerpHook interface
interface IPerpHook {
    function positions(uint256) external view returns (PositionLib.Position memory);
    function liquidatePosition(uint256) external;
    function isPositionLiquidatable(uint256) external view returns (bool);
}

/// @title LiquidationEngine
/// @notice Automated liquidation system with keeper incentives and batching
contract LiquidationEngine is Ownable, ReentrancyGuard {
    using SafeERC20 for IERC20;

    /// @notice Liquidation queue entry
    struct LiquidationQueueEntry {
        uint256 positionId;         // Position ID to liquidate
        uint256 priority;           // Priority score (higher = more urgent)
        uint256 addedAt;            // When added to queue
        bool processed;             // Whether already processed
    }

    /// @notice Keeper configuration
    struct KeeperConfig {
        bool active;                // Whether keeper is active
        uint256 minReward;          // Minimum reward for liquidation
        uint256 maxGasUsed;         // Maximum gas allowed per liquidation
        uint256 successRate;        // Historical success rate (basis points)
        uint256 totalLiquidations;  // Total liquidations performed
        uint256 lastActiveTime;     // Last time keeper was active
    }

    /// @notice Liquidation batch
    struct LiquidationBatch {
        uint256[] positionIds;      // Positions to liquidate
        uint256 maxGasPerPosition;  // Max gas per position
        uint256 totalReward;        // Total reward for batch
        address keeper;             // Keeper executing batch
    }

    /// @notice Constants
    uint256 public constant BASIS_POINTS = 10000;
    uint256 public constant MAX_LIQUIDATIONS_PER_BATCH = 10;
    uint256 public constant MIN_KEEPER_REWARD = 0.001 ether;
    uint256 public constant QUEUE_EXPIRY = 1 hours;
    uint256 public constant KEEPER_TIMEOUT = 30 minutes;

    /// @notice Dependencies
    OracleAggregator public immutable oracleAggregator;
    InsuranceFund public immutable insuranceFund;
    IPerpHook public perpHook;

    /// @notice Liquidation queue
    mapping(uint256 => LiquidationQueueEntry) public liquidationQueue;
    uint256[] public queuedPositions;
    uint256 public queueHead;

    /// @notice Keeper management
    mapping(address => KeeperConfig) public keepers;
    address[] public activeKeepers;
    mapping(uint256 => address) public positionKeepers; // Position ID -> assigned keeper

    /// @notice Liquidation batches
    mapping(bytes32 => LiquidationBatch) public liquidationBatches;
    mapping(address => bytes32) public keeperCurrentBatch;

    /// @notice Statistics
    uint256 public totalLiquidations;
    uint256 public totalRewardsPaid;
    uint256 public averageLiquidationTime;

    /// @notice Parameters
    uint256 public baseRewardRate = 100;        // 1% base reward
    uint256 public gasReimbursementRate = 150;  // 150% of gas cost
    uint256 public keeperBondAmount = 1 ether;  // Bond required to become keeper
    uint256 public maxQueueSize = 1000;         // Maximum queue size

    /// @notice Events
    event PositionQueued(uint256 indexed positionId, uint256 priority, address indexed keeper);
    event PositionLiquidated(
        uint256 indexed positionId,
        address indexed keeper,
        uint256 reward,
        uint256 gasUsed
    );
    event BatchLiquidation(
        bytes32 indexed batchId,
        address indexed keeper,
        uint256[] positionIds,
        uint256 totalReward,
        uint256 successCount
    );
    event KeeperRegistered(address indexed keeper);
    event KeeperDeactivated(address indexed keeper, string reason);
    event LiquidationFailed(uint256 indexed positionId, address indexed keeper, string reason);

    /// @notice Errors
    error LiquidationEngine__NotAuthorized();
    error LiquidationEngine__InvalidKeeper();
    error LiquidationEngine__QueueFull();
    error LiquidationEngine__PositionNotLiquidatable();
    error LiquidationEngine__InsufficientReward();
    error LiquidationEngine__BatchTooLarge();
    error LiquidationEngine__KeeperTimeout();

    /// @notice Constructor
    /// @param _oracleAggregator Oracle aggregator for price feeds
    /// @param _insuranceFund Insurance fund for coverage
    constructor(
        OracleAggregator _oracleAggregator,
        InsuranceFund _insuranceFund
    ) Ownable(msg.sender) {
        oracleAggregator = _oracleAggregator;
        insuranceFund = _insuranceFund;
    }

    /// @notice Set PerpHook address
    /// @param _perpHook PerpHook contract address
    function setPerpHook(address _perpHook) external onlyOwner {
        perpHook = IPerpHook(_perpHook);
    }

    /// @notice Register as a keeper
    function registerKeeper() external payable {
        require(msg.value >= keeperBondAmount, "Insufficient bond");
        require(!keepers[msg.sender].active, "Already registered");

        keepers[msg.sender] = KeeperConfig({
            active: true,
            minReward: MIN_KEEPER_REWARD,
            maxGasUsed: 500000, // 500k gas limit
            successRate: BASIS_POINTS, // Start with 100% success rate
            totalLiquidations: 0,
            lastActiveTime: block.timestamp
        });

        activeKeepers.push(msg.sender);
        emit KeeperRegistered(msg.sender);
    }

    /// @notice Deactivate keeper
    /// @param keeper Keeper address
    /// @param reason Deactivation reason
    function deactivateKeeper(address keeper, string calldata reason) external onlyOwner {
        require(keepers[keeper].active, "Keeper not active");
        
        keepers[keeper].active = false;
        
        // Remove from active keepers array
        for (uint256 i = 0; i < activeKeepers.length; i++) {
            if (activeKeepers[i] == keeper) {
                activeKeepers[i] = activeKeepers[activeKeepers.length - 1];
                activeKeepers.pop();
                break;
            }
        }

        // Refund bond
        payable(keeper).transfer(keeperBondAmount);

        emit KeeperDeactivated(keeper, reason);
    }

    /// @notice Queue position for liquidation
    /// @param positionId Position ID to queue
    function queueLiquidation(uint256 positionId) external {
        require(address(perpHook) != address(0), "PerpHook not set");
        require(queuedPositions.length < maxQueueSize, "Queue full");

        // Verify position is liquidatable
        require(perpHook.isPositionLiquidatable(positionId), "Position not liquidatable");

        // Get position data for priority calculation
        PositionLib.Position memory position = perpHook.positions(positionId);
        
        // Get current price for priority calculation
        (uint256 currentPrice, ) = oracleAggregator.getSafePrice(position.poolId);
        
        // Calculate priority score
        uint256 priority = LiquidationLib.calculateLiquidationPriority(position, currentPrice);

        // Add to queue
        liquidationQueue[positionId] = LiquidationQueueEntry({
            positionId: positionId,
            priority: priority,
            addedAt: block.timestamp,
            processed: false
        });

        queuedPositions.push(positionId);

        // Assign to best available keeper
        address assignedKeeper = _assignKeeper(positionId);

        emit PositionQueued(positionId, priority, assignedKeeper);
    }

    /// @notice Execute single liquidation
    /// @param positionId Position to liquidate
    function executeLiquidation(uint256 positionId) external nonReentrant {
        require(keepers[msg.sender].active, "Keeper not active");
        
        LiquidationQueueEntry storage queueEntry = liquidationQueue[positionId];
        require(queueEntry.positionId != 0, "Position not queued");
        require(!queueEntry.processed, "Already processed");
        require(positionKeepers[positionId] == msg.sender, "Not assigned keeper");

        uint256 gasStart = gasleft();

        // Execute liquidation
        try perpHook.liquidatePosition(positionId) {
            // Mark as processed
            queueEntry.processed = true;
            
            // Calculate reward
            uint256 gasUsed = gasStart - gasleft();
            uint256 reward = _calculateKeeperReward(positionId, gasUsed);
            
            // Pay keeper
            if (reward > 0) {
                payable(msg.sender).transfer(reward);
                totalRewardsPaid += reward;
            }

            // Update keeper stats
            KeeperConfig storage keeper = keepers[msg.sender];
            keeper.totalLiquidations++;
            keeper.lastActiveTime = block.timestamp;

            // Update global stats
            totalLiquidations++;
            _updateAverageLiquidationTime(block.timestamp - queueEntry.addedAt);

            // Remove from queue
            _removeFromQueue(positionId);

            emit PositionLiquidated(positionId, msg.sender, reward, gasUsed);

        } catch Error(string memory reason) {
            emit LiquidationFailed(positionId, msg.sender, reason);
            
            // Update keeper failure rate
            _updateKeeperSuccessRate(msg.sender, false);
        }
    }

    /// @notice Execute batch liquidation
    /// @param positionIds Array of position IDs
    function executeBatchLiquidation(uint256[] calldata positionIds) external nonReentrant {
        require(keepers[msg.sender].active, "Keeper not active");
        require(positionIds.length <= MAX_LIQUIDATIONS_PER_BATCH, "Batch too large");

        bytes32 batchId = keccak256(abi.encodePacked(msg.sender, block.timestamp, positionIds));
        uint256 successCount = 0;
        uint256 totalReward = 0;

        for (uint256 i = 0; i < positionIds.length; i++) {
            uint256 positionId = positionIds[i];
            
            // Check if position is assigned to this keeper
            if (positionKeepers[positionId] != msg.sender) continue;
            
            LiquidationQueueEntry storage queueEntry = liquidationQueue[positionId];
            if (queueEntry.processed) continue;

            try perpHook.liquidatePosition(positionId) {
                queueEntry.processed = true;
                successCount++;
                
                uint256 reward = _calculateKeeperReward(positionId, 100000); // Estimated gas per liquidation
                totalReward += reward;
                
                _removeFromQueue(positionId);
                
            } catch Error(string memory reason) {
                emit LiquidationFailed(positionId, msg.sender, reason);
            }
        }

        // Pay batch reward
        if (totalReward > 0) {
            payable(msg.sender).transfer(totalReward);
            totalRewardsPaid += totalReward;
        }

        // Update stats
        KeeperConfig storage keeper = keepers[msg.sender];
        keeper.totalLiquidations += successCount;
        keeper.lastActiveTime = block.timestamp;
        
        totalLiquidations += successCount;

        emit BatchLiquidation(batchId, msg.sender, positionIds, totalReward, successCount);
    }

    /// @notice Clean expired queue entries
    function cleanQueue() external {
        uint256 currentTime = block.timestamp;
        
        for (uint256 i = queueHead; i < queuedPositions.length; i++) {
            uint256 positionId = queuedPositions[i];
            LiquidationQueueEntry storage entry = liquidationQueue[positionId];
            
            if (entry.processed || currentTime - entry.addedAt > QUEUE_EXPIRY) {
                _removeFromQueue(positionId);
            }
        }
    }

    /// @notice Assign position to best available keeper
    /// @param positionId Position ID
    /// @return keeper Assigned keeper address
    function _assignKeeper(uint256 positionId) internal returns (address keeper) {
        if (activeKeepers.length == 0) return address(0);

        // Find keeper with best success rate and lowest current load
        uint256 bestScore = 0;
        address bestKeeper = activeKeepers[0];

        for (uint256 i = 0; i < activeKeepers.length; i++) {
            address candidateKeeper = activeKeepers[i];
            KeeperConfig memory config = keepers[candidateKeeper];
            
            if (!config.active) continue;
            if (block.timestamp - config.lastActiveTime > KEEPER_TIMEOUT) continue;

            // Calculate keeper score (success rate weighted by recent activity)
            uint256 score = config.successRate * (block.timestamp - config.lastActiveTime + 1);
            
            if (score > bestScore) {
                bestScore = score;
                bestKeeper = candidateKeeper;
            }
        }

        positionKeepers[positionId] = bestKeeper;
        return bestKeeper;
    }

    /// @notice Calculate keeper reward
    /// @param positionId Position ID
    /// @param gasUsed Gas used for liquidation
    /// @return reward Reward amount
    function _calculateKeeperReward(uint256 positionId, uint256 gasUsed) internal view returns (uint256 reward) {
        PositionLib.Position memory position = perpHook.positions(positionId);
        
        // Base reward: percentage of position size
        uint256 baseReward = (position.size * baseRewardRate) / BASIS_POINTS;
        
        // Gas reimbursement
        uint256 gasReimbursement = (gasUsed * tx.gasprice * gasReimbursementRate) / 100;
        
        reward = baseReward + gasReimbursement;
        
        // Apply minimum reward
        if (reward < MIN_KEEPER_REWARD) {
            reward = MIN_KEEPER_REWARD;
        }
    }

    /// @notice Remove position from queue
    /// @param positionId Position to remove
    function _removeFromQueue(uint256 positionId) internal {
        delete liquidationQueue[positionId];
        delete positionKeepers[positionId];
        
        // Find and remove from queuedPositions array
        for (uint256 i = 0; i < queuedPositions.length; i++) {
            if (queuedPositions[i] == positionId) {
                queuedPositions[i] = queuedPositions[queuedPositions.length - 1];
                queuedPositions.pop();
                break;
            }
        }
    }

    /// @notice Update keeper success rate
    /// @param keeper Keeper address
    /// @param success Whether liquidation was successful
    function _updateKeeperSuccessRate(address keeper, bool success) internal {
        KeeperConfig storage config = keepers[keeper];
        uint256 totalAttempts = config.totalLiquidations + 1;
        
        if (success) {
            config.totalLiquidations++;
            config.successRate = (config.successRate * (totalAttempts - 1) + BASIS_POINTS) / totalAttempts;
        } else {
            config.successRate = (config.successRate * (totalAttempts - 1)) / totalAttempts;
        }
    }

    /// @notice Update average liquidation time
    /// @param liquidationTime Time taken for this liquidation
    function _updateAverageLiquidationTime(uint256 liquidationTime) internal {
        if (totalLiquidations == 0) {
            averageLiquidationTime = liquidationTime;
        } else {
            averageLiquidationTime = (averageLiquidationTime * (totalLiquidations - 1) + liquidationTime) / totalLiquidations;
        }
    }

    /// @notice Get liquidation queue length
    /// @return length Queue length
    function getQueueLength() external view returns (uint256 length) {
        return queuedPositions.length;
    }

    /// @notice Get keeper information
    /// @param keeper Keeper address
    /// @return config Keeper configuration
    function getKeeperInfo(address keeper) external view returns (KeeperConfig memory config) {
        return keepers[keeper];
    }

    /// @notice Get liquidatable positions (for keepers)
    /// @param limit Maximum positions to return
    /// @return positionIds Liquidatable position IDs
    /// @return priorities Priority scores
    function getLiquidatablePositions(
        uint256 limit
    ) external view returns (uint256[] memory positionIds, uint256[] memory priorities) {
        uint256 count = queuedPositions.length < limit ? queuedPositions.length : limit;
        positionIds = new uint256[](count);
        priorities = new uint256[](count);

        uint256 index = 0;
        for (uint256 i = 0; i < queuedPositions.length && index < count; i++) {
            uint256 positionId = queuedPositions[i];
            LiquidationQueueEntry memory entry = liquidationQueue[positionId];
            
            if (!entry.processed && block.timestamp - entry.addedAt < QUEUE_EXPIRY) {
                positionIds[index] = positionId;
                priorities[index] = entry.priority;
                index++;
            }
        }
    }

    /// @notice Emergency stop (governance only)
    function emergencyStop() external onlyOwner {
        // Refund keeper bonds
        for (uint256 i = 0; i < activeKeepers.length; i++) {
            address keeper = activeKeepers[i];
            if (keepers[keeper].active) {
                payable(keeper).transfer(keeperBondAmount);
                keepers[keeper].active = false;
            }
        }
        delete activeKeepers;
    }

    /// @notice Withdraw contract balance (governance only)
    function withdraw() external onlyOwner {
        payable(owner()).transfer(address(this).balance);
    }

    /// @notice Receive ETH for rewards
    receive() external payable {}
}