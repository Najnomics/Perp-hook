// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;

import {Script, console2} from "forge-std/Script.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";

import {PerpHook} from "../src/PerpHook.sol";
import {OracleAggregator} from "../src/OracleAggregator.sol";
import {FundingRateCalculator} from "../src/FundingRateCalculator.sol";
import {InsuranceFund} from "../src/InsuranceFund.sol";
import {LiquidationEngine} from "../src/LiquidationEngine.sol";

/// @title Deploy
/// @notice Deployment script for PerpHook and all dependencies
contract Deploy is Script {
    // Deployment addresses (will be set during deployment)
    IPoolManager poolManager;
    OracleAggregator oracleAggregator;
    FundingRateCalculator fundingCalculator;
    InsuranceFund insuranceFund;
    LiquidationEngine liquidationEngine;
    PerpHook perpHook;

    // Hook flags for PerpHook
    uint160 constant HOOK_FLAGS = 
        uint160(
            Hooks.BEFORE_SWAP_FLAG | 
            Hooks.AFTER_SWAP_FLAG | 
            Hooks.BEFORE_ADD_LIQUIDITY_FLAG |
            Hooks.BEFORE_REMOVE_LIQUIDITY_FLAG |
            Hooks.BEFORE_INITIALIZE_FLAG |
            Hooks.AFTER_INITIALIZE_FLAG
        );

    function setUp() public {}

    function run() public {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(deployerPrivateKey);
        
        console2.log("Deploying contracts with deployer:", deployer);
        console2.log("Deployer balance:", deployer.balance);

        vm.startBroadcast(deployerPrivateKey);

        // Step 1: Get or deploy PoolManager (usually already deployed on testnet)
        poolManager = IPoolManager(vm.envAddress("POOL_MANAGER_ADDRESS"));
        console2.log("Using PoolManager at:", address(poolManager));

        // Step 2: Deploy OracleAggregator
        oracleAggregator = new OracleAggregator(poolManager);
        console2.log("OracleAggregator deployed at:", address(oracleAggregator));

        // Step 3: Deploy FundingRateCalculator
        fundingCalculator = new FundingRateCalculator(oracleAggregator);
        console2.log("FundingRateCalculator deployed at:", address(fundingCalculator));

        // Step 4: Deploy InsuranceFund
        insuranceFund = new InsuranceFund();
        console2.log("InsuranceFund deployed at:", address(insuranceFund));

        // Step 5: Deploy LiquidationEngine
        liquidationEngine = new LiquidationEngine(oracleAggregator, insuranceFund);
        console2.log("LiquidationEngine deployed at:", address(liquidationEngine));

        // Step 6: Calculate PerpHook address with deterministic flags
        address hookAddress = address(HOOK_FLAGS ^ (0x4444 << 144)); // Namespace collision avoidance
        console2.log("Target PerpHook address:", hookAddress);

        // Step 7: Deploy PerpHook to the calculated address
        bytes memory perpHookBytecode = abi.encodePacked(
            type(PerpHook).creationCode,
            abi.encode(poolManager, oracleAggregator)
        );
        
        assembly {
            perpHook := create2(0, add(perpHookBytecode, 0x20), mload(perpHookBytecode), 0x4444)
        }
        
        require(address(perpHook) == hookAddress, "Hook deployed to wrong address");
        console2.log("PerpHook deployed at:", address(perpHook));

        // Step 8: Set up integrations
        _setupIntegrations();

        // Step 9: Configure initial parameters
        _configureContracts();

        vm.stopBroadcast();

        // Step 10: Print deployment summary
        _printDeploymentSummary();
    }

    function _setupIntegrations() internal {
        console2.log("Setting up contract integrations...");

        // Set PerpHook in LiquidationEngine
        liquidationEngine.setPerpHook(address(perpHook));

        // Authorize LiquidationEngine to call InsuranceFund
        insuranceFund.setAuthorizedCaller(address(liquidationEngine), true);

        // Authorize PerpHook to call InsuranceFund (for position closures)
        insuranceFund.setAuthorizedCaller(address(perpHook), true);
    }

    function _configureContracts() internal {
        console2.log("Configuring initial contract parameters...");

        // Configure default protocol parameters for PerpHook
        PerpHook.ProtocolParams memory params = PerpHook.ProtocolParams({
            tradingFee: 10, // 0.1%
            protocolFee: 5, // 0.05%
            maxLeverage: 50, // 50x max leverage
            maintenanceMargin: 500, // 5%
            liquidationReward: 50, // 0.5%
            minPositionSize: 0.01 ether,
            maxPositionSize: 1000 ether,
            isPaused: false
        });

        perpHook.updateParams(params);

        // Note: Pool-specific configuration would be done after pools are created
        // This would typically be done in a separate configuration script
    }

    function _printDeploymentSummary() internal view {
        console2.log("\n=== DEPLOYMENT SUMMARY ===");
        console2.log("PoolManager:", address(poolManager));
        console2.log("OracleAggregator:", address(oracleAggregator));
        console2.log("FundingRateCalculator:", address(fundingCalculator));
        console2.log("InsuranceFund:", address(insuranceFund));
        console2.log("LiquidationEngine:", address(liquidationEngine));
        console2.log("PerpHook:", address(perpHook));
        console2.log("\n=== NEXT STEPS ===");
        console2.log("1. Configure oracles for your pools");
        console2.log("2. Set up pool configurations in PerpHook");
        console2.log("3. Initialize pools with the PerpHook");
        console2.log("4. Fund the InsuranceFund for liquidation coverage");
        console2.log("5. Register keepers in LiquidationEngine");
        console2.log("\nDeployment complete! ✅");
    }
}

/// @title DeployTestnet
/// @notice Simplified deployment for testnet with mock contracts
contract DeployTestnet is Script {
    function run() public {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        
        vm.startBroadcast(deployerPrivateKey);

        // Deploy with mock pool manager for testing
        // This would use a local/testnet deployment
        console2.log("Deploying testnet version...");
        
        // Implementation would be similar but with testnet-specific addresses
        // and additional mock contracts for testing
        
        vm.stopBroadcast();
    }
}