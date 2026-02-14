// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";

/// @title ProtocolConfig
/// @notice Centralized configuration management for PerpHook protocol
/// @dev Manages global parameters and contract addresses
contract ProtocolConfig is Ownable {
    /// @notice Protocol version
    string public constant VERSION = "1.0.0";
    
    /// @notice Maximum allowed leverage across all pools
    uint256 public maxLeverage = 50;
    
    /// @notice Global maintenance margin (basis points)
    uint256 public maintenanceMargin = 250; // 2.5%
    
    /// @notice Global initial margin (basis points)
    uint256 public initialMargin = 500; // 5%
    
    /// @notice Global trading fee (basis points)
    uint256 public tradingFee = 30; // 0.3%
    
    /// @notice Global liquidation fee (basis points)
    uint256 public liquidationFee = 100; // 1%
    
    /// @notice Default funding interval
    uint256 public fundingInterval = 8 hours;
    
    /// @notice Protocol emergency pause state
    bool public isPaused = false;
    
    /// @notice Minimum position size (in USD)
    uint256 public minPositionSize = 10e18; // $10
    
    /// @notice Maximum position size multiplier (relative to pool max)
    uint256 public maxPositionSizeMultiplier = 100; // 1% of max OI
    
    /// @notice Insurance fund minimum coverage ratio
    uint256 public insuranceCoverageRatio = 1000; // 10%
    
    /// @notice Oracle staleness threshold
    uint256 public oracleMaxAge = 300; // 5 minutes
    
    /// @notice Contract addresses
    mapping(bytes32 => address) public contracts;
    
    /// @notice Authorized operators
    mapping(address => bool) public authorizedOperators;
    
    /// @notice Pool-specific overrides
    mapping(bytes32 => mapping(bytes32 => uint256)) public poolOverrides;
    
    /// @notice Events
    event ParameterUpdated(bytes32 indexed parameter, uint256 oldValue, uint256 newValue);
    event ContractUpdated(bytes32 indexed contractName, address oldAddress, address newAddress);
    event OperatorStatusUpdated(address indexed operator, bool authorized);
    event PoolOverrideSet(bytes32 indexed poolId, bytes32 indexed parameter, uint256 value);
    event EmergencyPaused(bool paused);
    
    /// @notice Contract name constants
    bytes32 public constant PERP_HOOK = keccak256("PERP_HOOK");
    bytes32 public constant ORACLE_AGGREGATOR = keccak256("ORACLE_AGGREGATOR");
    bytes32 public constant INSURANCE_FUND = keccak256("INSURANCE_FUND");
    bytes32 public constant LIQUIDATION_ENGINE = keccak256("LIQUIDATION_ENGINE");
    bytes32 public constant FUNDING_CALCULATOR = keccak256("FUNDING_CALCULATOR");
    bytes32 public constant GOVERNANCE = keccak256("GOVERNANCE");
    bytes32 public constant PERP_TOKEN = keccak256("PERP_TOKEN");
    
    /// @notice Parameter name constants
    bytes32 public constant MAX_LEVERAGE = keccak256("MAX_LEVERAGE");
    bytes32 public constant MAINTENANCE_MARGIN = keccak256("MAINTENANCE_MARGIN");
    bytes32 public constant INITIAL_MARGIN = keccak256("INITIAL_MARGIN");
    bytes32 public constant TRADING_FEE = keccak256("TRADING_FEE");
    bytes32 public constant LIQUIDATION_FEE = keccak256("LIQUIDATION_FEE");
    bytes32 public constant FUNDING_INTERVAL = keccak256("FUNDING_INTERVAL");
    
    constructor() Ownable(msg.sender) {
        // Initialize with deployer as first authorized operator
        authorizedOperators[msg.sender] = true;
    }
    
    modifier onlyOperator() {
        require(
            authorizedOperators[msg.sender] || msg.sender == owner(),
            "ProtocolConfig: Unauthorized operator"
        );
        _;
    }
    
    modifier notPaused() {
        require(!isPaused, "ProtocolConfig: Protocol is paused");
        _;
    }
    
    /// @notice Update a global parameter
    /// @param parameter Parameter identifier
    /// @param value New value
    function updateParameter(bytes32 parameter, uint256 value) external onlyOwner {
        uint256 oldValue;
        
        if (parameter == MAX_LEVERAGE) {
            require(value > 0 && value <= 100, "Invalid max leverage");
            oldValue = maxLeverage;
            maxLeverage = value;
        } else if (parameter == MAINTENANCE_MARGIN) {
            require(value > 0 && value <= 1000, "Invalid maintenance margin"); // Max 10%
            oldValue = maintenanceMargin;
            maintenanceMargin = value;
        } else if (parameter == INITIAL_MARGIN) {
            require(value > maintenanceMargin && value <= 2000, "Invalid initial margin"); // Max 20%
            oldValue = initialMargin;
            initialMargin = value;
        } else if (parameter == TRADING_FEE) {
            require(value <= 1000, "Invalid trading fee"); // Max 10%
            oldValue = tradingFee;
            tradingFee = value;
        } else if (parameter == LIQUIDATION_FEE) {
            require(value <= 500, "Invalid liquidation fee"); // Max 5%
            oldValue = liquidationFee;
            liquidationFee = value;
        } else if (parameter == FUNDING_INTERVAL) {
            require(value >= 1 hours && value <= 24 hours, "Invalid funding interval");
            oldValue = fundingInterval;
            fundingInterval = value;
        } else {
            revert("Unknown parameter");
        }
        
        emit ParameterUpdated(parameter, oldValue, value);
    }
    
    /// @notice Set contract address
    /// @param contractName Contract identifier
    /// @param contractAddress New contract address
    function setContract(bytes32 contractName, address contractAddress) external onlyOwner {
        require(contractAddress != address(0), "Invalid contract address");
        
        address oldAddress = contracts[contractName];
        contracts[contractName] = contractAddress;
        
        emit ContractUpdated(contractName, oldAddress, contractAddress);
    }
    
    /// @notice Authorize or deauthorize an operator
    /// @param operator Operator address
    /// @param authorized Authorization status
    function setOperatorStatus(address operator, bool authorized) external onlyOwner {
        require(operator != address(0), "Invalid operator address");
        
        authorizedOperators[operator] = authorized;
        
        emit OperatorStatusUpdated(operator, authorized);
    }
    
    /// @notice Set pool-specific parameter override
    /// @param poolId Pool identifier
    /// @param parameter Parameter identifier
    /// @param value Override value
    function setPoolOverride(
        bytes32 poolId,
        bytes32 parameter,
        uint256 value
    ) external onlyOwner {
        poolOverrides[poolId][parameter] = value;
        
        emit PoolOverrideSet(poolId, parameter, value);
    }
    
    /// @notice Get parameter value with pool override support
    /// @param poolId Pool identifier (use bytes32(0) for global)
    /// @param parameter Parameter identifier
    /// @return value Parameter value
    function getParameter(bytes32 poolId, bytes32 parameter) external view returns (uint256 value) {
        // Check for pool-specific override first
        if (poolId != bytes32(0)) {
            uint256 override = poolOverrides[poolId][parameter];
            if (override > 0) {
                return override;
            }
        }
        
        // Return global parameter
        if (parameter == MAX_LEVERAGE) {
            return maxLeverage;
        } else if (parameter == MAINTENANCE_MARGIN) {
            return maintenanceMargin;
        } else if (parameter == INITIAL_MARGIN) {
            return initialMargin;
        } else if (parameter == TRADING_FEE) {
            return tradingFee;
        } else if (parameter == LIQUIDATION_FEE) {
            return liquidationFee;
        } else if (parameter == FUNDING_INTERVAL) {
            return fundingInterval;
        } else {
            revert("Unknown parameter");
        }
    }
    
    /// @notice Emergency pause toggle
    /// @param paused Pause state
    function setEmergencyPause(bool paused) external {
        require(
            msg.sender == owner() || authorizedOperators[msg.sender],
            "ProtocolConfig: Unauthorized"
        );
        
        isPaused = paused;
        emit EmergencyPaused(paused);
    }
    
    /// @notice Get contract address
    /// @param contractName Contract identifier
    /// @return contractAddress Contract address
    function getContract(bytes32 contractName) external view returns (address contractAddress) {
        contractAddress = contracts[contractName];
        require(contractAddress != address(0), "Contract not configured");
        return contractAddress;
    }
    
    /// @notice Check if address is authorized operator
    /// @param operator Address to check
    /// @return authorized True if authorized
    function isAuthorizedOperator(address operator) external view returns (bool authorized) {
        return authorizedOperators[operator] || operator == owner();
    }
    
    /// @notice Get all global parameters at once
    /// @return params Struct containing all parameters
    function getAllParameters() external view returns (GlobalParams memory params) {
        params = GlobalParams({
            maxLeverage: maxLeverage,
            maintenanceMargin: maintenanceMargin,
            initialMargin: initialMargin,
            tradingFee: tradingFee,
            liquidationFee: liquidationFee,
            fundingInterval: fundingInterval,
            isPaused: isPaused,
            minPositionSize: minPositionSize,
            maxPositionSizeMultiplier: maxPositionSizeMultiplier,
            insuranceCoverageRatio: insuranceCoverageRatio,
            oracleMaxAge: oracleMaxAge
        });
    }
    
    /// @notice Global parameters struct
    struct GlobalParams {
        uint256 maxLeverage;
        uint256 maintenanceMargin;
        uint256 initialMargin;
        uint256 tradingFee;
        uint256 liquidationFee;
        uint256 fundingInterval;
        bool isPaused;
        uint256 minPositionSize;
        uint256 maxPositionSizeMultiplier;
        uint256 insuranceCoverageRatio;
        uint256 oracleMaxAge;
    }
    
    /// @notice Validate parameter bounds
    /// @param parameter Parameter to validate
    /// @param value Value to validate
    /// @return valid True if value is valid for parameter
    function validateParameter(bytes32 parameter, uint256 value) external view returns (bool valid) {
        if (parameter == MAX_LEVERAGE) {
            return value > 0 && value <= 100;
        } else if (parameter == MAINTENANCE_MARGIN) {
            return value > 0 && value <= 1000;
        } else if (parameter == INITIAL_MARGIN) {
            return value > maintenanceMargin && value <= 2000;
        } else if (parameter == TRADING_FEE) {
            return value <= 1000;
        } else if (parameter == LIQUIDATION_FEE) {
            return value <= 500;
        } else if (parameter == FUNDING_INTERVAL) {
            return value >= 1 hours && value <= 24 hours;
        }
        
        return false;
    }
    
    /// @notice Get protocol version info
    /// @return version Version string
    /// @return deploymentTime Deployment timestamp
    function getVersionInfo() external view returns (string memory version, uint256 deploymentTime) {
        return (VERSION, block.timestamp);
    }
}