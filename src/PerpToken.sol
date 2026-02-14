// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {ERC20Permit} from "@openzeppelin/contracts/token/ERC20/extensions/ERC20Permit.sol";
import {ERC20Votes} from "@openzeppelin/contracts/token/ERC20/extensions/ERC20Votes.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";

/// @title PerpToken
/// @notice Governance token for PerpHook protocol
/// @dev ERC20 token with voting capabilities and permit functionality
contract PerpToken is ERC20, ERC20Permit, ERC20Votes, Ownable {
    /// @notice Total supply of tokens (100 million)
    uint256 public constant TOTAL_SUPPLY = 100_000_000e18;

    /// @notice Maximum tokens per address (2% of total supply)
    uint256 public constant MAX_HOLDER_PERCENTAGE = 200; // 2%

    /// @notice Minimum lock period for voting (24 hours)
    uint256 public constant MIN_LOCK_PERIOD = 24 hours;

    /// @notice Token distribution allocations
    struct TokenAllocation {
        uint256 amount;
        uint256 lockPeriod;
        uint256 vestingPeriod;
        bool claimed;
    }

    /// @notice Mapping of allocations for different parties
    mapping(address => TokenAllocation) public allocations;

    /// @notice Track delegation locks
    mapping(address => uint256) public delegationLocks;

    /// @notice Track vesting schedules
    mapping(address => uint256) public vestingStart;
    mapping(address => uint256) public vestingClaimed;

    /// @notice Events
    event TokensAllocated(
        address indexed beneficiary,
        uint256 amount,
        uint256 lockPeriod,
        uint256 vestingPeriod
    );

    event TokensClaimed(address indexed beneficiary, uint256 amount);

    event DelegationLocked(address indexed delegator, uint256 unlockTime);

    /// @notice Constructor
    constructor() 
        ERC20("PerpHook Token", "PERP") 
        ERC20Permit("PerpHook Token")
        Ownable(msg.sender) 
    {
        // Allocate initial distribution
        _setupInitialDistribution();
    }

    /// @notice Set up initial token distribution
    function _setupInitialDistribution() internal {
        // Team allocation (15% - 2 year vesting)
        allocations[owner()] = TokenAllocation({
            amount: (TOTAL_SUPPLY * 15) / 100,
            lockPeriod: 365 days,
            vestingPeriod: 2 * 365 days,
            claimed: false
        });

        // DAO treasury (20% - immediate)
        _mint(address(this), (TOTAL_SUPPLY * 20) / 100);

        // Liquidity mining (25% - 6 month vesting)
        address liquidityMining = makeAddr("LiquidityMining");
        allocations[liquidityMining] = TokenAllocation({
            amount: (TOTAL_SUPPLY * 25) / 100,
            lockPeriod: 0,
            vestingPeriod: 180 days,
            claimed: false
        });

        // Community rewards (15% - immediate)
        address communityRewards = makeAddr("CommunityRewards");
        _mint(communityRewards, (TOTAL_SUPPLY * 15) / 100);

        // Insurance fund (10% - immediate)
        address insuranceFund = makeAddr("InsuranceFund");
        _mint(insuranceFund, (TOTAL_SUPPLY * 10) / 100);

        // Airdrop (10% - immediate)
        address airdrop = makeAddr("Airdrop");
        _mint(airdrop, (TOTAL_SUPPLY * 10) / 100);

        // Strategic partners (5% - 1 year vesting)
        address strategicPartners = makeAddr("StrategicPartners");
        allocations[strategicPartners] = TokenAllocation({
            amount: (TOTAL_SUPPLY * 5) / 100,
            lockPeriod: 180 days,
            vestingPeriod: 365 days,
            claimed: false
        });
    }

    /// @notice Helper to create deterministic addresses
    function makeAddr(string memory name) internal pure returns (address) {
        return address(uint160(uint256(keccak256(abi.encodePacked(name)))));
    }

    /// @notice Claim allocated tokens
    function claimTokens() external {
        TokenAllocation storage allocation = allocations[msg.sender];
        require(allocation.amount > 0, "PerpToken: no allocation");
        require(!allocation.claimed, "PerpToken: already claimed");
        require(
            block.timestamp >= vestingStart[msg.sender] + allocation.lockPeriod,
            "PerpToken: still locked"
        );

        uint256 claimableAmount = getClaimableAmount(msg.sender);
        require(claimableAmount > 0, "PerpToken: nothing to claim");

        vestingClaimed[msg.sender] += claimableAmount;
        _mint(msg.sender, claimableAmount);

        emit TokensClaimed(msg.sender, claimableAmount);

        // Mark as claimed if fully vested
        if (vestingClaimed[msg.sender] >= allocation.amount) {
            allocation.claimed = true;
        }
    }

    /// @notice Get claimable amount for an address
    /// @param beneficiary Address to check
    /// @return claimable Claimable token amount
    function getClaimableAmount(address beneficiary) public view returns (uint256 claimable) {
        TokenAllocation storage allocation = allocations[beneficiary];
        if (allocation.amount == 0 || allocation.claimed) {
            return 0;
        }

        uint256 start = vestingStart[beneficiary];
        if (start == 0) {
            start = block.timestamp;
        }

        if (block.timestamp < start + allocation.lockPeriod) {
            return 0;
        }

        if (allocation.vestingPeriod == 0) {
            // No vesting, all at once after lock period
            return allocation.amount - vestingClaimed[beneficiary];
        }

        uint256 vestingElapsed = block.timestamp - start - allocation.lockPeriod;
        uint256 totalVestingPeriod = allocation.vestingPeriod;

        if (vestingElapsed >= totalVestingPeriod) {
            // Fully vested
            return allocation.amount - vestingClaimed[beneficiary];
        }

        // Linear vesting
        uint256 vestedAmount = (allocation.amount * vestingElapsed) / totalVestingPeriod;
        return vestedAmount - vestingClaimed[beneficiary];
    }

    /// @notice Start vesting for an address
    /// @param beneficiary Address to start vesting for
    function startVesting(address beneficiary) external onlyOwner {
        require(vestingStart[beneficiary] == 0, "PerpToken: vesting already started");
        vestingStart[beneficiary] = block.timestamp;
    }

    /// @notice Delegate votes with optional lock period for increased voting power
    /// @param delegatee Address to delegate to
    /// @param lockPeriod Additional lock period for bonus voting power
    function delegateWithLock(address delegatee, uint256 lockPeriod) external {
        require(lockPeriod >= MIN_LOCK_PERIOD, "PerpToken: lock period too short");
        
        // Standard delegation
        _delegate(msg.sender, delegatee);
        
        // Apply lock
        delegationLocks[msg.sender] = block.timestamp + lockPeriod;
        
        emit DelegationLocked(msg.sender, delegationLocks[msg.sender]);
    }

    /// @notice Get voting power with lock bonus
    /// @param account Address to check
    /// @param blockNumber Block number for historical lookup
    /// @return Voting power including any lock bonus
    function getPastVotes(address account, uint256 blockNumber) 
        public 
        view 
        override 
        returns (uint256) 
    {
        uint256 baseVotes = super.getPastVotes(account, blockNumber);
        
        // Apply lock bonus if still locked
        if (delegationLocks[account] > block.timestamp) {
            uint256 remainingLock = delegationLocks[account] - block.timestamp;
            uint256 maxBonus = baseVotes / 4; // 25% max bonus
            uint256 bonus = (maxBonus * remainingLock) / (365 days); // Scale with lock time
            return baseVotes + bonus;
        }
        
        return baseVotes;
    }

    /// @notice Override transfer to enforce holder limits
    function _update(address from, address to, uint256 value) 
        internal 
        override(ERC20, ERC20Votes) 
    {
        if (to != address(0) && from != address(0)) {
            // Check holder limits for regular transfers
            uint256 maxHolding = (TOTAL_SUPPLY * MAX_HOLDER_PERCENTAGE) / 10000;
            require(
                balanceOf(to) + value <= maxHolding,
                "PerpToken: exceeds max holder percentage"
            );
        }

        super._update(from, to, value);
    }

    /// @notice Override clock for voting
    function clock() public view override returns (uint48) {
        return uint48(block.timestamp);
    }

    /// @notice Override clock mode for voting
    function CLOCK_MODE() public pure override returns (string memory) {
        return "mode=timestamp";
    }

    /// @notice Mint tokens (only owner)
    /// @param to Recipient address
    /// @param amount Amount to mint
    function mint(address to, uint256 amount) external onlyOwner {
        require(
            totalSupply() + amount <= TOTAL_SUPPLY,
            "PerpToken: exceeds total supply"
        );
        _mint(to, amount);
    }

    /// @notice Burn tokens
    /// @param amount Amount to burn
    function burn(uint256 amount) external {
        _burn(msg.sender, amount);
    }

    /// @notice Burn tokens from address (requires allowance)
    /// @param from Address to burn from
    /// @param amount Amount to burn
    function burnFrom(address from, uint256 amount) external {
        _spendAllowance(from, msg.sender, amount);
        _burn(from, amount);
    }

    /// @notice Emergency pause transfers (only owner)
    bool public transfersPaused;

    function pauseTransfers() external onlyOwner {
        transfersPaused = true;
    }

    function unpauseTransfers() external onlyOwner {
        transfersPaused = false;
    }

    /// @notice Override transfer to respect pause
    function _beforeTokenTransfer(
        address from,
        address to,
        uint256 amount
    ) internal virtual {
        require(!transfersPaused, "PerpToken: transfers paused");
        super._beforeTokenTransfer(from, to, amount);
    }

    /// @notice Get allocation info for an address
    /// @param beneficiary Address to check
    function getAllocation(address beneficiary) external view returns (
        uint256 amount,
        uint256 lockPeriod,
        uint256 vestingPeriod,
        bool claimed,
        uint256 claimable,
        uint256 vestingStartTime
    ) {
        TokenAllocation storage allocation = allocations[beneficiary];
        return (
            allocation.amount,
            allocation.lockPeriod,
            allocation.vestingPeriod,
            allocation.claimed,
            getClaimableAmount(beneficiary),
            vestingStart[beneficiary]
        );
    }

    /// @notice Get lock info for an address
    /// @param account Address to check
    function getLockInfo(address account) external view returns (
        uint256 unlockTime,
        uint256 remainingLock,
        uint256 votingBonus
    ) {
        unlockTime = delegationLocks[account];
        remainingLock = unlockTime > block.timestamp ? unlockTime - block.timestamp : 0;
        
        if (remainingLock > 0) {
            uint256 baseVotes = balanceOf(account);
            uint256 maxBonus = baseVotes / 4;
            votingBonus = (maxBonus * remainingLock) / (365 days);
        }
        
        return (unlockTime, remainingLock, votingBonus);
    }

    /// @notice Withdraw any ETH mistakenly sent to contract
    function withdraw() external onlyOwner {
        payable(owner()).transfer(address(this).balance);
    }

    /// @notice Withdraw any ERC20 tokens mistakenly sent to contract
    /// @param token Token to withdraw
    function withdrawToken(address token) external onlyOwner {
        require(token != address(this), "PerpToken: cannot withdraw PERP");
        IERC20(token).transfer(owner(), IERC20(token).balanceOf(address(this)));
    }
}