// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;

/// @title MockOracle
/// @notice Mock oracle for testing price feeds
contract MockOracle {
    struct RoundData {
        uint80 roundId;
        int256 answer;
        uint256 startedAt;
        uint256 updatedAt;
        uint80 answeredInRound;
    }

    RoundData private _latestRoundData;
    uint8 private _decimals;

    constructor(uint8 decimals_) {
        _decimals = decimals_;
        _latestRoundData = RoundData({
            roundId: 1,
            answer: 2000e8, // $2000 with 8 decimals
            startedAt: block.timestamp,
            updatedAt: block.timestamp,
            answeredInRound: 1
        });
    }

    /// @notice Set the price for testing
    /// @param price New price (in oracle's decimal format)
    function setPrice(int256 price) external {
        _latestRoundData.roundId++;
        _latestRoundData.answer = price;
        _latestRoundData.startedAt = block.timestamp;
        _latestRoundData.updatedAt = block.timestamp;
        _latestRoundData.answeredInRound = _latestRoundData.roundId;
    }

    /// @notice Get the latest round data (Chainlink compatible)
    function latestRoundData() external view returns (
        uint80 roundId,
        int256 answer,
        uint256 startedAt,
        uint256 updatedAt,
        uint80 answeredInRound
    ) {
        return (
            _latestRoundData.roundId,
            _latestRoundData.answer,
            _latestRoundData.startedAt,
            _latestRoundData.updatedAt,
            _latestRoundData.answeredInRound
        );
    }

    /// @notice Get oracle decimals
    function decimals() external view returns (uint8) {
        return _decimals;
    }

    /// @notice Set stale data for testing
    /// @param stalePeriod How many seconds ago the update was
    function setStaleData(uint256 stalePeriod) external {
        _latestRoundData.updatedAt = block.timestamp - stalePeriod;
    }

    /// @notice Set invalid data for testing
    function setInvalidPrice() external {
        _latestRoundData.answer = -1;
    }

    /// @notice Reset to valid data
    function resetToValidData() external {
        _latestRoundData.answer = 2000e8;
        _latestRoundData.updatedAt = block.timestamp;
    }
}