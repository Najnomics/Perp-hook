// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;

import {Script, console2} from "forge-std/Script.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {Constants} from "@uniswap/v4-core/test/utils/Constants.sol";

import {PerpHook} from "../src/PerpHook.sol";
import {OracleAggregator} from "../src/OracleAggregator.sol";

/// @title ConfigurePools
/// @notice Script to configure pools after deployment
contract ConfigurePools is Script {
    using PoolIdLibrary for PoolKey;

    function run() public {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        
        // Load deployed contract addresses
        PerpHook perpHook = PerpHook(vm.envAddress("PERP_HOOK_ADDRESS"));
        OracleAggregator oracle = OracleAggregator(vm.envAddress("ORACLE_AGGREGATOR_ADDRESS"));
        IPoolManager poolManager = IPoolManager(vm.envAddress("POOL_MANAGER_ADDRESS"));

        vm.startBroadcast(deployerPrivateKey);

        // Configure ETH/USDC pool (example)
        _configureETHUSDCPool(perpHook, oracle, poolManager);

        // Configure BTC/USDC pool (example)
        _configureBTCUSDCPool(perpHook, oracle, poolManager);

        vm.stopBroadcast();

        console2.log("Pool configuration complete! ✅");
    }

    function _configureETHUSDCPool(
        PerpHook perpHook,
        OracleAggregator oracle,
        IPoolManager poolManager
    ) internal {
        console2.log("Configuring ETH/USDC pool...");

        // Create pool key (these would be actual token addresses)
        PoolKey memory poolKey = PoolKey({
            currency0: Currency.wrap(vm.envAddress("ETH_TOKEN_ADDRESS")),
            currency1: Currency.wrap(vm.envAddress("USDC_TOKEN_ADDRESS")),
            fee: 3000, // 0.3%
            tickSpacing: 60,
            hooks: IHooks(address(perpHook))
        });

        PoolId poolId = poolKey.toId();

        // Initialize pool
        poolManager.initialize(poolKey, Constants.SQRT_PRICE_1_1);

        // Configure oracle for this pool
        OracleAggregator.OracleConfig memory ethOracleConfig = OracleAggregator.OracleConfig({
            enabled: true,
            weight: 7000, // 70% weight
            maxAge: 300, // 5 minutes
            oracleAddress: vm.envAddress("ETH_CHAINLINK_ORACLE"),
            oracleType: OracleAggregator.OracleType.CHAINLINK
        });

        oracle.configureOracle(poolId, 0, ethOracleConfig);

        // Configure TWAP oracle
        OracleAggregator.TWAPConfig memory twapConfig = OracleAggregator.TWAPConfig({
            period: 3600, // 1 hour TWAP
            enabled: true,
            weight: 3000 // 30% weight
        });

        oracle.configureTWAP(poolId, twapConfig);

        // Configure PerpHook pool parameters
        PerpHook.PoolConfig memory poolConfig = PerpHook.PoolConfig({
            enabled: true,
            maxPositionSize: 100 ether, // 100 ETH max position
            minPositionSize: 0.01 ether, // 0.01 ETH min position
            maxLeverage: 20, // 20x max leverage for ETH
            maintenanceMargin: 500, // 5%
            isPaused: false
        });

        perpHook.configurePool(poolId, poolConfig);

        console2.log("ETH/USDC pool configured with ID:", uint256(PoolId.unwrap(poolId)));
    }

    function _configureBTCUSDCPool(
        PerpHook perpHook,
        OracleAggregator oracle,
        IPoolManager poolManager
    ) internal {
        console2.log("Configuring BTC/USDC pool...");

        // Create pool key (these would be actual token addresses)
        PoolKey memory poolKey = PoolKey({
            currency0: Currency.wrap(vm.envAddress("BTC_TOKEN_ADDRESS")),
            currency1: Currency.wrap(vm.envAddress("USDC_TOKEN_ADDRESS")),
            fee: 3000, // 0.3%
            tickSpacing: 60,
            hooks: IHooks(address(perpHook))
        });

        PoolId poolId = poolKey.toId();

        // Initialize pool
        poolManager.initialize(poolKey, Constants.SQRT_PRICE_1_1);

        // Configure Chainlink oracle for BTC
        OracleAggregator.OracleConfig memory btcOracleConfig = OracleAggregator.OracleConfig({
            enabled: true,
            weight: 8000, // 80% weight (BTC oracles typically more reliable)
            maxAge: 300, // 5 minutes
            oracleAddress: vm.envAddress("BTC_CHAINLINK_ORACLE"),
            oracleType: OracleAggregator.OracleType.CHAINLINK
        });

        oracle.configureOracle(poolId, 0, btcOracleConfig);

        // Configure TWAP oracle
        OracleAggregator.TWAPConfig memory twapConfig = OracleAggregator.TWAPConfig({
            period: 3600, // 1 hour TWAP
            enabled: true,
            weight: 2000 // 20% weight
        });

        oracle.configureTWAP(poolId, twapConfig);

        // Configure PerpHook pool parameters (more conservative for BTC)
        PerpHook.PoolConfig memory poolConfig = PerpHook.PoolConfig({
            enabled: true,
            maxPositionSize: 10 ether, // 10 BTC max position
            minPositionSize: 0.001 ether, // 0.001 BTC min position
            maxLeverage: 25, // 25x max leverage for BTC
            maintenanceMargin: 400, // 4% (slightly lower for BTC)
            isPaused: false
        });

        perpHook.configurePool(poolId, poolConfig);

        console2.log("BTC/USDC pool configured with ID:", uint256(PoolId.unwrap(poolId)));
    }
}

/// @title ConfigureFunding
/// @notice Script to configure funding rates
contract ConfigureFunding is Script {
    function run() public {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        
        // Load contract addresses
        address fundingCalculatorAddress = vm.envAddress("FUNDING_CALCULATOR_ADDRESS");
        
        vm.startBroadcast(deployerPrivateKey);

        // Configure funding parameters would go here
        // This is a placeholder for funding rate configuration
        
        vm.stopBroadcast();
    }
}

/// @title SetupInsurance
/// @notice Script to configure insurance fund
contract SetupInsurance is Script {
    function run() public {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        
        // Load contract addresses
        address insuranceFundAddress = vm.envAddress("INSURANCE_FUND_ADDRESS");
        
        vm.startBroadcast(deployerPrivateKey);

        // Configure insurance fund parameters would go here
        // This is a placeholder for insurance fund setup
        
        vm.stopBroadcast();
    }
}