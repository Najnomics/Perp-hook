// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {PoolId} from "v4-core/src/types/PoolId.sol";

/// @title InsuranceFund
/// @notice Insurance fund to backstop underwater liquidations and protocol shortfalls
contract InsuranceFund is Ownable, ReentrancyGuard {
    using SafeERC20 for IERC20;

    /// @notice Fund configuration per token
    struct FundConfig {
        bool enabled;               // Whether token is accepted
        uint256 targetRatio;        // Target ratio as % of TVL (basis points)
        uint256 minReserve;         // Minimum reserve amount
        uint256 maxUtilization;     // Maximum utilization rate (basis points)
    }

    /// @notice Fund state per token
    struct FundState {
        uint256 totalFunds;         // Total funds deposited
        uint256 utilisedFunds;      // Funds currently utilized for coverage
        uint256 pendingWithdrawals; // Pending withdrawal requests
        uint256 lastUpdate;         // Last state update timestamp
    }

    /// @notice Withdrawal request
    struct WithdrawalRequest {
        address requester;          // Who requested withdrawal
        uint256 amount;             // Amount requested
        uint256 requestTime;        // When request was made
        bool approved;              // Whether approved by governance
    }

    /// @notice Constants
    uint256 public constant BASIS_POINTS = 10000;
    uint256 public constant WITHDRAWAL_DELAY = 7 days;
    uint256 public constant EMERGENCY_THRESHOLD = 9000; // 90% utilization
    uint256 public constant MAX_COVERAGE_PER_EVENT = 100000 ether; // Max coverage per liquidation

    /// @notice Fund configurations
    mapping(address => FundConfig) public fundConfigs;
    mapping(address => FundState) public fundStates;

    /// @notice Pool-specific risk weights
    mapping(PoolId => uint256) public poolRiskWeights;

    /// @notice Authorized callers (PerpHook, LiquidationEngine, etc.)
    mapping(address => bool) public authorizedCallers;

    /// @notice Withdrawal requests
    mapping(uint256 => WithdrawalRequest) public withdrawalRequests;
    uint256 public nextWithdrawalId = 1;

    /// @notice Fee settings
    uint256 public depositFee = 0;          // Deposit fee in basis points
    uint256 public performanceFee = 1000;   // 10% performance fee
    uint256 public managementFee = 100;     // 1% annual management fee

    /// @notice Events
    event Deposit(address indexed token, address indexed depositor, uint256 amount);
    event WithdrawalRequested(uint256 indexed requestId, address indexed token, address indexed requester, uint256 amount);
    event WithdrawalExecuted(uint256 indexed requestId, address indexed token, uint256 amount);
    event Coverage(address indexed token, PoolId indexed poolId, uint256 amount, address indexed recipient);
    event FundConfigured(address indexed token, FundConfig config);
    event CallerAuthorized(address indexed caller, bool authorized);

    /// @notice Errors
    error InsuranceFund__NotAuthorized();
    error InsuranceFund__TokenNotEnabled();
    error InsuranceFund__InsufficientFunds();
    error InsuranceFund__ExceedsMaxCoverage();
    error InsuranceFund__WithdrawalTooEarly();
    error InsuranceFund__InvalidConfig();
    error InsuranceFund__EmergencyState();

    /// @notice Constructor
    constructor() Ownable(msg.sender) {}

    /// @notice Authorize/deauthorize caller
    /// @param caller Address to authorize
    /// @param authorized Whether to authorize
    function setAuthorizedCaller(address caller, bool authorized) external onlyOwner {
        authorizedCallers[caller] = authorized;
        emit CallerAuthorized(caller, authorized);
    }

    /// @notice Configure fund for a token
    /// @param token Token address
    /// @param config Fund configuration
    function configureFund(address token, FundConfig calldata config) external onlyOwner {
        require(config.targetRatio <= BASIS_POINTS, "Invalid target ratio");
        require(config.maxUtilization <= BASIS_POINTS, "Invalid max utilization");
        
        fundConfigs[token] = config;
        emit FundConfigured(token, config);
    }

    /// @notice Set pool risk weight
    /// @param poolId Pool identifier
    /// @param riskWeight Risk weight (basis points, higher = riskier)
    function setPoolRiskWeight(PoolId poolId, uint256 riskWeight) external onlyOwner {
        require(riskWeight <= 10000, "Invalid risk weight");
        poolRiskWeights[poolId] = riskWeight;
    }

    /// @notice Deposit funds to insurance fund
    /// @param token Token to deposit
    /// @param amount Amount to deposit
    function deposit(address token, uint256 amount) external nonReentrant {
        FundConfig memory config = fundConfigs[token];
        if (!config.enabled) revert InsuranceFund__TokenNotEnabled();
        
        // Calculate deposit fee
        uint256 fee = (amount * depositFee) / BASIS_POINTS;
        uint256 netDeposit = amount - fee;

        // Transfer tokens
        IERC20(token).safeTransferFrom(msg.sender, address(this), amount);
        if (fee > 0) {
            IERC20(token).safeTransfer(owner(), fee);
        }

        // Update fund state
        fundStates[token].totalFunds += netDeposit;
        fundStates[token].lastUpdate = block.timestamp;

        emit Deposit(token, msg.sender, netDeposit);
    }

    /// @notice Request withdrawal from insurance fund
    /// @param token Token to withdraw
    /// @param amount Amount to withdraw
    /// @return requestId Withdrawal request ID
    function requestWithdrawal(address token, uint256 amount) external nonReentrant returns (uint256 requestId) {
        FundState storage state = fundStates[token];
        require(amount <= state.totalFunds - state.utilisedFunds, "Insufficient available funds");

        requestId = nextWithdrawalId++;
        withdrawalRequests[requestId] = WithdrawalRequest({
            requester: msg.sender,
            amount: amount,
            requestTime: block.timestamp,
            approved: false
        });

        state.pendingWithdrawals += amount;

        emit WithdrawalRequested(requestId, token, msg.sender, amount);
    }

    /// @notice Approve withdrawal request (governance function)
    /// @param requestId Withdrawal request ID
    function approveWithdrawal(uint256 requestId) external onlyOwner {
        WithdrawalRequest storage request = withdrawalRequests[requestId];
        require(request.amount > 0, "Invalid request");
        
        request.approved = true;
    }

    /// @notice Execute approved withdrawal
    /// @param requestId Withdrawal request ID
    /// @param token Token address
    function executeWithdrawal(uint256 requestId, address token) external nonReentrant {
        WithdrawalRequest storage request = withdrawalRequests[requestId];
        require(request.requester == msg.sender, "Not requester");
        require(request.approved, "Not approved");
        require(
            block.timestamp >= request.requestTime + WITHDRAWAL_DELAY,
            "Withdrawal delay not met"
        );

        uint256 amount = request.amount;
        FundState storage state = fundStates[token];

        // Check if funds are still available
        require(amount <= state.totalFunds - state.utilisedFunds, "Insufficient funds");

        // Update state
        state.totalFunds -= amount;
        state.pendingWithdrawals -= amount;
        state.lastUpdate = block.timestamp;

        // Clear request
        delete withdrawalRequests[requestId];

        // Transfer tokens
        IERC20(token).safeTransfer(msg.sender, amount);

        emit WithdrawalExecuted(requestId, token, amount);
    }

    /// @notice Cover losses from liquidation (called by authorized contracts)
    /// @param token Token to use for coverage
    /// @param poolId Pool where loss occurred
    /// @param amount Amount to cover
    /// @param recipient Recipient of coverage
    /// @return covered Actual amount covered
    function cover(
        address token,
        PoolId poolId,
        uint256 amount,
        address recipient
    ) external nonReentrant returns (uint256 covered) {
        if (!authorizedCallers[msg.sender]) revert InsuranceFund__NotAuthorized();
        
        FundConfig memory config = fundConfigs[token];
        if (!config.enabled) revert InsuranceFund__TokenNotEnabled();

        FundState storage state = fundStates[token];
        
        // Check available funds
        uint256 availableFunds = state.totalFunds - state.utilisedFunds - state.pendingWithdrawals;
        if (availableFunds == 0) revert InsuranceFund__InsufficientFunds();

        // Apply coverage limits
        covered = amount;
        if (covered > MAX_COVERAGE_PER_EVENT) {
            covered = MAX_COVERAGE_PER_EVENT;
        }
        if (covered > availableFunds) {
            covered = availableFunds;
        }

        // Apply risk-based limits
        uint256 riskWeight = poolRiskWeights[poolId];
        if (riskWeight > 0) {
            uint256 riskAdjustedCoverage = (covered * BASIS_POINTS) / (BASIS_POINTS + riskWeight);
            if (riskAdjustedCoverage < covered) {
                covered = riskAdjustedCoverage;
            }
        }

        // Check utilization limits
        uint256 newUtilization = state.utilisedFunds + covered;
        uint256 maxUtilizable = (state.totalFunds * config.maxUtilization) / BASIS_POINTS;
        if (newUtilization > maxUtilizable) {
            covered = maxUtilizable > state.utilisedFunds ? maxUtilizable - state.utilisedFunds : 0;
        }

        if (covered == 0) revert InsuranceFund__InsufficientFunds();

        // Update state
        state.utilisedFunds += covered;
        state.lastUpdate = block.timestamp;

        // Check for emergency state
        if ((state.utilisedFunds * BASIS_POINTS) / state.totalFunds > EMERGENCY_THRESHOLD) {
            emit EmergencyState(token, state.utilisedFunds, state.totalFunds);
        }

        // Transfer coverage
        if (covered > 0) {
            IERC20(token).safeTransfer(recipient, covered);
            emit Coverage(token, poolId, covered, recipient);
        }
    }

    /// @notice Repay coverage (when positions are recovered)
    /// @param token Token to repay
    /// @param amount Amount to repay
    function repayCoverage(address token, uint256 amount) external {
        if (!authorizedCallers[msg.sender]) revert InsuranceFund__NotAuthorized();
        
        FundState storage state = fundStates[token];
        
        IERC20(token).safeTransferFrom(msg.sender, address(this), amount);
        
        // Reduce utilized funds and increase total funds
        if (amount <= state.utilisedFunds) {
            state.utilisedFunds -= amount;
        } else {
            state.utilisedFunds = 0;
        }
        state.totalFunds += amount;
        state.lastUpdate = block.timestamp;
    }

    /// @notice Emergency withdrawal (governance only)
    /// @param token Token to withdraw
    /// @param amount Amount to withdraw
    /// @param recipient Recipient address
    function emergencyWithdraw(
        address token,
        uint256 amount,
        address recipient
    ) external onlyOwner {
        IERC20(token).safeTransfer(recipient, amount);
    }

    /// @notice Get fund utilization ratio
    /// @param token Token address
    /// @return utilization Utilization ratio in basis points
    function getUtilization(address token) external view returns (uint256 utilization) {
        FundState memory state = fundStates[token];
        if (state.totalFunds == 0) return 0;
        utilization = (state.utilisedFunds * BASIS_POINTS) / state.totalFunds;
    }

    /// @notice Check if fund is adequate for pool
    /// @param token Token address
    /// @param poolId Pool identifier
    /// @param requiredAmount Required coverage amount
    /// @return adequate Whether fund can cover the amount
    function isAdequate(
        address token,
        PoolId poolId,
        uint256 requiredAmount
    ) external view returns (bool adequate) {
        FundConfig memory config = fundConfigs[token];
        if (!config.enabled) return false;

        FundState memory state = fundStates[token];
        uint256 availableFunds = state.totalFunds - state.utilisedFunds - state.pendingWithdrawals;
        
        if (availableFunds < requiredAmount) return false;

        // Check utilization after coverage
        uint256 newUtilization = state.utilisedFunds + requiredAmount;
        uint256 maxUtilizable = (state.totalFunds * config.maxUtilization) / BASIS_POINTS;
        
        return newUtilization <= maxUtilizable;
    }

    /// @notice Get available coverage amount
    /// @param token Token address
    /// @param poolId Pool identifier
    /// @return available Available coverage amount
    function getAvailableCoverage(
        address token,
        PoolId poolId
    ) external view returns (uint256 available) {
        FundConfig memory config = fundConfigs[token];
        if (!config.enabled) return 0;

        FundState memory state = fundStates[token];
        uint256 availableFunds = state.totalFunds - state.utilisedFunds - state.pendingWithdrawals;
        
        if (availableFunds == 0) return 0;

        // Apply max coverage limit
        if (availableFunds > MAX_COVERAGE_PER_EVENT) {
            availableFunds = MAX_COVERAGE_PER_EVENT;
        }

        // Apply risk adjustment
        uint256 riskWeight = poolRiskWeights[poolId];
        if (riskWeight > 0) {
            availableFunds = (availableFunds * BASIS_POINTS) / (BASIS_POINTS + riskWeight);
        }

        // Apply utilization limit
        uint256 maxUtilizable = (state.totalFunds * config.maxUtilization) / BASIS_POINTS;
        if (state.utilisedFunds < maxUtilizable) {
            uint256 utilizationCapacity = maxUtilizable - state.utilisedFunds;
            if (availableFunds > utilizationCapacity) {
                availableFunds = utilizationCapacity;
            }
        } else {
            availableFunds = 0;
        }

        return availableFunds;
    }

    /// @notice Get fund state
    /// @param token Token address
    /// @return config Fund configuration
    /// @return state Fund state
    function getFundInfo(
        address token
    ) external view returns (FundConfig memory config, FundState memory state) {
        config = fundConfigs[token];
        state = fundStates[token];
    }

    /// @notice Set fee parameters
    /// @param _depositFee Deposit fee in basis points
    /// @param _performanceFee Performance fee in basis points
    /// @param _managementFee Management fee in basis points
    function setFees(
        uint256 _depositFee,
        uint256 _performanceFee,
        uint256 _managementFee
    ) external onlyOwner {
        require(_depositFee <= 500, "Deposit fee too high"); // Max 5%
        require(_performanceFee <= 2000, "Performance fee too high"); // Max 20%
        require(_managementFee <= 500, "Management fee too high"); // Max 5%
        
        depositFee = _depositFee;
        performanceFee = _performanceFee;
        managementFee = _managementFee;
    }

    /// @notice Emergency state event
    event EmergencyState(address indexed token, uint256 utilized, uint256 total);
}