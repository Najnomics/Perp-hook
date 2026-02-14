// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// @title MockERC20
/// @notice Mock ERC20 token for testing purposes
contract MockERC20 is ERC20 {
    uint8 private _decimals;

    constructor(
        string memory name,
        string memory symbol,
        uint8 decimals_,
        uint256 initialSupply
    ) ERC20(name, symbol) {
        _decimals = decimals_;
        _mint(msg.sender, initialSupply);
    }

    /// @notice Override decimals function
    function decimals() public view virtual override returns (uint8) {
        return _decimals;
    }

    /// @notice Mint tokens for testing
    /// @param to Address to mint tokens to
    /// @param amount Amount to mint
    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }

    /// @notice Burn tokens for testing
    /// @param from Address to burn tokens from
    /// @param amount Amount to burn
    function burn(address from, uint256 amount) external {
        _burn(from, amount);
    }

    /// @notice Force approve for testing (bypasses normal approval)
    /// @param owner Token owner
    /// @param spender Spender address
    /// @param amount Approval amount
    function forceApprove(address owner, address spender, uint256 amount) external {
        _approve(owner, spender, amount);
    }

    /// @notice Get balance of an address
    /// @param account Address to check
    /// @return balance Token balance
    function getBalance(address account) external view returns (uint256 balance) {
        return balanceOf(account);
    }
}