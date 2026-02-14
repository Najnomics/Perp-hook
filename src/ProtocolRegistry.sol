// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Address} from "@openzeppelin/contracts/utils/Address.sol";

/// @title ProtocolRegistry
/// @notice Central registry for all PerpHook protocol contracts and integrations
/// @dev Provides contract discovery, version management, and upgrade coordination
contract ProtocolRegistry is Ownable {
    using Address for address;

    /// @notice Registry version
    string public constant VERSION = "1.0.0";

    /// @notice Contract entry structure
    struct ContractEntry {
        address implementation;
        bytes32 version;
        bool active;
        uint256 deployedAt;
        bytes metadata;
    }

    /// @notice Integration status
    struct Integration {
        bool enabled;
        uint256 lastSync;
        bytes32 configHash;
    }

    /// @notice Contract registry mapping
    mapping(bytes32 => ContractEntry) public contracts;
    
    /// @notice Version history for contracts
    mapping(bytes32 => mapping(bytes32 => address)) public versionHistory;
    
    /// @notice Integration status between contracts
    mapping(bytes32 => mapping(bytes32 => Integration)) public integrations;
    
    /// @notice Authorized upgrade managers
    mapping(address => bool) public upgradeManagers;
    
    /// @notice Emergency pause for specific contracts
    mapping(bytes32 => bool) public contractPaused;
    
    /// @notice Global pause state
    bool public globalPause = false;

    /// @notice Events
    event ContractRegistered(
        bytes32 indexed contractId,
        address indexed implementation,
        bytes32 version
    );
    
    event ContractUpgraded(
        bytes32 indexed contractId,
        address indexed oldImplementation,
        address indexed newImplementation,
        bytes32 version
    );
    
    event IntegrationConfigured(
        bytes32 indexed contractA,
        bytes32 indexed contractB,
        bool enabled
    );
    
    event UpgradeManagerSet(address indexed manager, bool authorized);
    event ContractPaused(bytes32 indexed contractId, bool paused);
    event GlobalPauseSet(bool paused);

    /// @notice Contract identifiers
    bytes32 public constant PERP_HOOK = keccak256("PERP_HOOK");
    bytes32 public constant ORACLE_AGGREGATOR = keccak256("ORACLE_AGGREGATOR");
    bytes32 public constant INSURANCE_FUND = keccak256("INSURANCE_FUND");
    bytes32 public constant LIQUIDATION_ENGINE = keccak256("LIQUIDATION_ENGINE");
    bytes32 public constant FUNDING_CALCULATOR = keccak256("FUNDING_CALCULATOR");
    bytes32 public constant GOVERNANCE = keccak256("GOVERNANCE");
    bytes32 public constant PERP_TOKEN = keccak256("PERP_TOKEN");
    bytes32 public constant PROTOCOL_CONFIG = keccak256("PROTOCOL_CONFIG");

    constructor() Ownable(msg.sender) {
        upgradeManagers[msg.sender] = true;
    }

    modifier onlyUpgradeManager() {
        require(
            upgradeManagers[msg.sender] || msg.sender == owner(),
            "ProtocolRegistry: Unauthorized upgrade manager"
        );
        _;
    }

    modifier notPaused(bytes32 contractId) {
        require(!globalPause, "ProtocolRegistry: Global pause active");
        require(!contractPaused[contractId], "ProtocolRegistry: Contract paused");
        _;
    }

    /// @notice Register a new contract
    /// @param contractId Unique contract identifier
    /// @param implementation Contract implementation address
    /// @param version Contract version
    /// @param metadata Additional metadata
    function registerContract(
        bytes32 contractId,
        address implementation,
        bytes32 version,
        bytes calldata metadata
    ) external onlyUpgradeManager {
        require(implementation.isContract(), "ProtocolRegistry: Not a contract");
        require(contracts[contractId].implementation == address(0), "ProtocolRegistry: Already registered");
        
        contracts[contractId] = ContractEntry({
            implementation: implementation,
            version: version,
            active: true,
            deployedAt: block.timestamp,
            metadata: metadata
        });
        
        versionHistory[contractId][version] = implementation;
        
        emit ContractRegistered(contractId, implementation, version);
    }

    /// @notice Upgrade a contract to new version
    /// @param contractId Contract identifier
    /// @param newImplementation New implementation address
    /// @param newVersion New version identifier
    /// @param metadata Updated metadata
    function upgradeContract(
        bytes32 contractId,
        address newImplementation,
        bytes32 newVersion,
        bytes calldata metadata
    ) external onlyUpgradeManager {
        require(newImplementation.isContract(), "ProtocolRegistry: Not a contract");
        require(contracts[contractId].implementation != address(0), "ProtocolRegistry: Not registered");
        require(
            versionHistory[contractId][newVersion] == address(0),
            "ProtocolRegistry: Version already exists"
        );
        
        ContractEntry storage entry = contracts[contractId];
        address oldImplementation = entry.implementation;
        
        entry.implementation = newImplementation;
        entry.version = newVersion;
        entry.metadata = metadata;
        
        versionHistory[contractId][newVersion] = newImplementation;
        
        emit ContractUpgraded(contractId, oldImplementation, newImplementation, newVersion);
    }

    /// @notice Configure integration between two contracts
    /// @param contractA First contract
    /// @param contractB Second contract  
    /// @param enabled Integration status
    /// @param configHash Configuration hash
    function configureIntegration(
        bytes32 contractA,
        bytes32 contractB,
        bool enabled,
        bytes32 configHash
    ) external onlyUpgradeManager {
        require(contracts[contractA].implementation != address(0), "Contract A not registered");
        require(contracts[contractB].implementation != address(0), "Contract B not registered");
        
        integrations[contractA][contractB] = Integration({
            enabled: enabled,
            lastSync: block.timestamp,
            configHash: configHash
        });
        
        // Set bidirectional integration
        integrations[contractB][contractA] = Integration({
            enabled: enabled,
            lastSync: block.timestamp,
            configHash: configHash
        });
        
        emit IntegrationConfigured(contractA, contractB, enabled);
    }

    /// @notice Set upgrade manager authorization
    /// @param manager Manager address
    /// @param authorized Authorization status
    function setUpgradeManager(address manager, bool authorized) external onlyOwner {
        require(manager != address(0), "Invalid manager address");
        
        upgradeManagers[manager] = authorized;
        
        emit UpgradeManagerSet(manager, authorized);
    }

    /// @notice Pause/unpause specific contract
    /// @param contractId Contract identifier
    /// @param paused Pause status
    function setContractPause(bytes32 contractId, bool paused) external onlyUpgradeManager {
        require(contracts[contractId].implementation != address(0), "Contract not registered");
        
        contractPaused[contractId] = paused;
        
        emit ContractPaused(contractId, paused);
    }

    /// @notice Set global pause
    /// @param paused Global pause status
    function setGlobalPause(bool paused) external onlyOwner {
        globalPause = paused;
        
        emit GlobalPauseSet(paused);
    }

    /// @notice Get contract implementation address
    /// @param contractId Contract identifier
    /// @return implementation Implementation address
    function getContract(bytes32 contractId) 
        external 
        view 
        notPaused(contractId) 
        returns (address implementation) 
    {
        ContractEntry memory entry = contracts[contractId];
        require(entry.implementation != address(0), "Contract not registered");
        require(entry.active, "Contract not active");
        
        return entry.implementation;
    }

    /// @notice Get contract by specific version
    /// @param contractId Contract identifier
    /// @param version Specific version
    /// @return implementation Implementation address
    function getContractVersion(
        bytes32 contractId,
        bytes32 version
    ) external view returns (address implementation) {
        implementation = versionHistory[contractId][version];
        require(implementation != address(0), "Version not found");
        
        return implementation;
    }

    /// @notice Check if integration is enabled
    /// @param contractA First contract
    /// @param contractB Second contract
    /// @return enabled True if integration is enabled
    function isIntegrationEnabled(
        bytes32 contractA,
        bytes32 contractB
    ) external view returns (bool enabled) {
        return integrations[contractA][contractB].enabled;
    }

    /// @notice Get all registered contracts
    /// @return contractIds Array of contract identifiers
    function getAllContracts() external view returns (bytes32[] memory contractIds) {
        bytes32[] memory allIds = new bytes32[](8);
        allIds[0] = PERP_HOOK;
        allIds[1] = ORACLE_AGGREGATOR;
        allIds[2] = INSURANCE_FUND;
        allIds[3] = LIQUIDATION_ENGINE;
        allIds[4] = FUNDING_CALCULATOR;
        allIds[5] = GOVERNANCE;
        allIds[6] = PERP_TOKEN;
        allIds[7] = PROTOCOL_CONFIG;
        
        uint256 count = 0;
        for (uint256 i = 0; i < allIds.length; i++) {
            if (contracts[allIds[i]].implementation != address(0)) {
                count++;
            }
        }
        
        contractIds = new bytes32[](count);
        uint256 index = 0;
        for (uint256 i = 0; i < allIds.length; i++) {
            if (contracts[allIds[i]].implementation != address(0)) {
                contractIds[index] = allIds[i];
                index++;
            }
        }
        
        return contractIds;
    }

    /// @notice Get contract info
    /// @param contractId Contract identifier
    /// @return entry Contract entry struct
    function getContractInfo(bytes32 contractId) 
        external 
        view 
        returns (ContractEntry memory entry) 
    {
        return contracts[contractId];
    }

    /// @notice Check system health
    /// @return healthy True if all critical contracts are active
    /// @return missingContracts Array of missing critical contract IDs
    function checkSystemHealth() 
        external 
        view 
        returns (bool healthy, bytes32[] memory missingContracts) 
    {
        bytes32[] memory criticalContracts = new bytes32[](4);
        criticalContracts[0] = PERP_HOOK;
        criticalContracts[1] = ORACLE_AGGREGATOR;
        criticalContracts[2] = INSURANCE_FUND;
        criticalContracts[3] = LIQUIDATION_ENGINE;
        
        uint256 missingCount = 0;
        for (uint256 i = 0; i < criticalContracts.length; i++) {
            ContractEntry memory entry = contracts[criticalContracts[i]];
            if (entry.implementation == address(0) || !entry.active || contractPaused[criticalContracts[i]]) {
                missingCount++;
            }
        }
        
        healthy = missingCount == 0 && !globalPause;
        
        if (missingCount > 0) {
            missingContracts = new bytes32[](missingCount);
            uint256 index = 0;
            for (uint256 i = 0; i < criticalContracts.length; i++) {
                ContractEntry memory entry = contracts[criticalContracts[i]];
                if (entry.implementation == address(0) || !entry.active || contractPaused[criticalContracts[i]]) {
                    missingContracts[index] = criticalContracts[i];
                    index++;
                }
            }
        }
        
        return (healthy, missingContracts);
    }

    /// @notice Get integration status
    /// @param contractA First contract
    /// @param contractB Second contract
    /// @return integration Integration struct
    function getIntegrationStatus(
        bytes32 contractA,
        bytes32 contractB
    ) external view returns (Integration memory integration) {
        return integrations[contractA][contractB];
    }

    /// @notice Deactivate a contract (emergency only)
    /// @param contractId Contract identifier
    function deactivateContract(bytes32 contractId) external onlyOwner {
        require(contracts[contractId].implementation != address(0), "Contract not registered");
        
        contracts[contractId].active = false;
    }

    /// @notice Reactivate a contract
    /// @param contractId Contract identifier
    function reactivateContract(bytes32 contractId) external onlyOwner {
        require(contracts[contractId].implementation != address(0), "Contract not registered");
        
        contracts[contractId].active = true;
    }

    /// @notice Batch register multiple contracts
    /// @param contractIds Array of contract identifiers
    /// @param implementations Array of implementation addresses
    /// @param versions Array of versions
    /// @param metadataArray Array of metadata
    function batchRegisterContracts(
        bytes32[] calldata contractIds,
        address[] calldata implementations,
        bytes32[] calldata versions,
        bytes[] calldata metadataArray
    ) external onlyUpgradeManager {
        require(
            contractIds.length == implementations.length &&
            implementations.length == versions.length &&
            versions.length == metadataArray.length,
            "Array length mismatch"
        );
        
        for (uint256 i = 0; i < contractIds.length; i++) {
            if (contracts[contractIds[i]].implementation == address(0)) {
                registerContract(contractIds[i], implementations[i], versions[i], metadataArray[i]);
            }
        }
    }
}