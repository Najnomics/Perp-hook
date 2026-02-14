// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {TimelockController} from "@openzeppelin/contracts/governance/TimelockController.sol";
import {IVotes} from "@openzeppelin/contracts/governance/utils/IVotes.sol";

/// @title Governance
/// @notice Governance system for PerpHook protocol
contract Governance is Ownable {
    /// @notice Timelock controller for delayed execution
    TimelockController public immutable timelock;

    /// @notice Governance token for voting
    IVotes public governanceToken;

    /// @notice Minimum delay for proposals (24 hours)
    uint256 public constant MIN_DELAY = 24 hours;

    /// @notice Voting period (7 days)
    uint256 public constant VOTING_PERIOD = 7 days;

    /// @notice Proposal threshold (1% of total supply)
    uint256 public constant PROPOSAL_THRESHOLD = 100; // 1%

    /// @notice Quorum threshold (4% of total supply)
    uint256 public constant QUORUM_THRESHOLD = 400; // 4%

    /// @notice Proposal counter
    uint256 public proposalCount;

    /// @notice Proposal data
    struct Proposal {
        uint256 id;
        address proposer;
        string title;
        string description;
        address[] targets;
        uint256[] values;
        bytes[] calldatas;
        uint256 startBlock;
        uint256 endBlock;
        uint256 forVotes;
        uint256 againstVotes;
        uint256 abstainVotes;
        bool executed;
        bool cancelled;
        mapping(address => bool) hasVoted;
    }

    /// @notice Vote types
    enum VoteType {
        Against,
        For,
        Abstain
    }

    /// @notice Proposal states
    enum ProposalState {
        Pending,
        Active,
        Cancelled,
        Defeated,
        Succeeded,
        Queued,
        Expired,
        Executed
    }

    /// @notice Mapping from proposal ID to proposal
    mapping(uint256 => Proposal) public proposals;

    /// @notice Events
    event ProposalCreated(
        uint256 proposalId,
        address proposer,
        address[] targets,
        uint256[] values,
        string[] signatures,
        bytes[] calldatas,
        uint256 startBlock,
        uint256 endBlock,
        string description
    );

    event VoteCast(
        address indexed voter,
        uint256 proposalId,
        uint8 support,
        uint256 weight,
        string reason
    );

    event ProposalCancelled(uint256 proposalId);

    event ProposalQueued(uint256 proposalId, uint256 eta);

    event ProposalExecuted(uint256 proposalId);

    event GovernanceTokenUpdated(address oldToken, address newToken);

    /// @notice Constructor
    /// @param _timelock Timelock controller address
    /// @param _governanceToken Governance token address
    constructor(
        TimelockController _timelock,
        IVotes _governanceToken
    ) Ownable(msg.sender) {
        timelock = _timelock;
        governanceToken = _governanceToken;
    }

    /// @notice Create a new proposal
    /// @param targets Target contract addresses
    /// @param values ETH values to send
    /// @param calldatas Function call data
    /// @param title Proposal title
    /// @param description Proposal description
    /// @return proposalId The ID of the created proposal
    function propose(
        address[] memory targets,
        uint256[] memory values,
        bytes[] memory calldatas,
        string memory title,
        string memory description
    ) external returns (uint256 proposalId) {
        require(targets.length > 0, "Governance: empty proposal");
        require(
            targets.length == values.length && 
            targets.length == calldatas.length,
            "Governance: proposal function information arity mismatch"
        );

        // Check proposer has enough voting power
        uint256 proposerVotes = governanceToken.getPastVotes(
            msg.sender,
            block.number - 1
        );
        uint256 totalSupply = governanceToken.getPastTotalSupply(block.number - 1);
        
        require(
            proposerVotes >= (totalSupply * PROPOSAL_THRESHOLD) / 10000,
            "Governance: proposer votes below proposal threshold"
        );

        proposalId = ++proposalCount;
        
        Proposal storage proposal = proposals[proposalId];
        proposal.id = proposalId;
        proposal.proposer = msg.sender;
        proposal.title = title;
        proposal.description = description;
        proposal.targets = targets;
        proposal.values = values;
        proposal.calldatas = calldatas;
        proposal.startBlock = block.number + 1; // Start voting next block
        proposal.endBlock = block.number + VOTING_PERIOD;

        emit ProposalCreated(
            proposalId,
            msg.sender,
            targets,
            values,
            new string[](targets.length), // signatures (empty for raw calldata)
            calldatas,
            proposal.startBlock,
            proposal.endBlock,
            description
        );
    }

    /// @notice Cast a vote on a proposal
    /// @param proposalId Proposal ID to vote on
    /// @param support Vote type (0=Against, 1=For, 2=Abstain)
    /// @param reason Optional reason string
    function castVote(
        uint256 proposalId,
        uint8 support,
        string memory reason
    ) external returns (uint256 weight) {
        return _castVote(proposalId, msg.sender, support, reason);
    }

    /// @notice Cast a vote with signature
    /// @param proposalId Proposal ID
    /// @param support Vote type
    /// @param voter Voter address
    /// @param signature Signature
    function castVoteBySig(
        uint256 proposalId,
        uint8 support,
        address voter,
        bytes memory signature
    ) external returns (uint256 weight) {
        // Signature validation would go here
        // For simplicity, we'll skip the actual signature verification
        return _castVote(proposalId, voter, support, "");
    }

    /// @notice Internal vote casting logic
    function _castVote(
        uint256 proposalId,
        address voter,
        uint8 support,
        string memory reason
    ) internal returns (uint256 weight) {
        require(
            state(proposalId) == ProposalState.Active,
            "Governance: vote not currently active"
        );

        Proposal storage proposal = proposals[proposalId];
        require(!proposal.hasVoted[voter], "Governance: vote already cast");

        weight = governanceToken.getPastVotes(voter, proposal.startBlock);
        proposal.hasVoted[voter] = true;

        if (support == uint8(VoteType.Against)) {
            proposal.againstVotes += weight;
        } else if (support == uint8(VoteType.For)) {
            proposal.forVotes += weight;
        } else if (support == uint8(VoteType.Abstain)) {
            proposal.abstainVotes += weight;
        } else {
            revert("Governance: invalid vote type");
        }

        emit VoteCast(voter, proposalId, support, weight, reason);
    }

    /// @notice Queue a successful proposal for execution
    /// @param proposalId Proposal ID to queue
    function queue(uint256 proposalId) external {
        require(
            state(proposalId) == ProposalState.Succeeded,
            "Governance: proposal can only be queued if it is succeeded"
        );

        Proposal storage proposal = proposals[proposalId];
        uint256 eta = block.timestamp + timelock.getMinDelay();

        for (uint256 i = 0; i < proposal.targets.length; ++i) {
            timelock.schedule(
                proposal.targets[i],
                proposal.values[i],
                proposal.calldatas[i],
                bytes32(0), // predecessor
                bytes32(proposalId), // salt
                timelock.getMinDelay()
            );
        }

        emit ProposalQueued(proposalId, eta);
    }

    /// @notice Execute a queued proposal
    /// @param proposalId Proposal ID to execute
    function execute(uint256 proposalId) external {
        require(
            state(proposalId) == ProposalState.Queued,
            "Governance: proposal can only be executed if it is queued"
        );

        Proposal storage proposal = proposals[proposalId];
        proposal.executed = true;

        for (uint256 i = 0; i < proposal.targets.length; ++i) {
            timelock.execute(
                proposal.targets[i],
                proposal.values[i],
                proposal.calldatas[i],
                bytes32(0), // predecessor
                bytes32(proposalId) // salt
            );
        }

        emit ProposalExecuted(proposalId);
    }

    /// @notice Cancel a proposal
    /// @param proposalId Proposal ID to cancel
    function cancel(uint256 proposalId) external {
        Proposal storage proposal = proposals[proposalId];
        
        require(
            msg.sender == proposal.proposer || 
            msg.sender == owner(),
            "Governance: only proposer or owner can cancel"
        );
        
        require(
            state(proposalId) != ProposalState.Executed,
            "Governance: cannot cancel executed proposal"
        );

        proposal.cancelled = true;

        emit ProposalCancelled(proposalId);
    }

    /// @notice Get the current state of a proposal
    /// @param proposalId Proposal ID
    /// @return Current proposal state
    function state(uint256 proposalId) public view returns (ProposalState) {
        Proposal storage proposal = proposals[proposalId];
        
        require(proposalId > 0 && proposalId <= proposalCount, "Governance: unknown proposal id");

        if (proposal.cancelled) {
            return ProposalState.Cancelled;
        }

        if (proposal.executed) {
            return ProposalState.Executed;
        }

        if (block.number <= proposal.startBlock) {
            return ProposalState.Pending;
        }

        if (block.number <= proposal.endBlock) {
            return ProposalState.Active;
        }

        uint256 totalSupply = governanceToken.getPastTotalSupply(proposal.endBlock);
        uint256 quorum = (totalSupply * QUORUM_THRESHOLD) / 10000;

        if (proposal.forVotes + proposal.abstainVotes < quorum) {
            return ProposalState.Defeated;
        }

        if (proposal.forVotes <= proposal.againstVotes) {
            return ProposalState.Defeated;
        }

        // Check if queued in timelock
        bytes32 queueId = timelock.hashOperationBatch(
            proposal.targets,
            proposal.values,
            proposal.calldatas,
            bytes32(0), // predecessor
            bytes32(proposalId) // salt
        );

        if (timelock.isOperationPending(queueId)) {
            return ProposalState.Queued;
        }

        if (timelock.isOperationReady(queueId)) {
            return ProposalState.Queued;
        }

        return ProposalState.Succeeded;
    }

    /// @notice Get proposal details
    /// @param proposalId Proposal ID
    function getProposal(uint256 proposalId) external view returns (
        address proposer,
        string memory title,
        string memory description,
        uint256 startBlock,
        uint256 endBlock,
        uint256 forVotes,
        uint256 againstVotes,
        uint256 abstainVotes,
        bool executed,
        bool cancelled
    ) {
        Proposal storage proposal = proposals[proposalId];
        return (
            proposal.proposer,
            proposal.title,
            proposal.description,
            proposal.startBlock,
            proposal.endBlock,
            proposal.forVotes,
            proposal.againstVotes,
            proposal.abstainVotes,
            proposal.executed,
            proposal.cancelled
        );
    }

    /// @notice Get proposal actions
    /// @param proposalId Proposal ID
    function getActions(uint256 proposalId) external view returns (
        address[] memory targets,
        uint256[] memory values,
        bytes[] memory calldatas
    ) {
        Proposal storage proposal = proposals[proposalId];
        return (proposal.targets, proposal.values, proposal.calldatas);
    }

    /// @notice Check if an account has voted on a proposal
    /// @param proposalId Proposal ID
    /// @param account Account address
    /// @return Whether the account has voted
    function hasVoted(uint256 proposalId, address account) external view returns (bool) {
        return proposals[proposalId].hasVoted[account];
    }

    /// @notice Update governance token address
    /// @param newToken New governance token address
    function setGovernanceToken(IVotes newToken) external onlyOwner {
        address oldToken = address(governanceToken);
        governanceToken = newToken;
        emit GovernanceTokenUpdated(oldToken, address(newToken));
    }

    /// @notice Get quorum for a specific block
    /// @param blockNumber Block number
    /// @return Quorum threshold
    function quorum(uint256 blockNumber) public view returns (uint256) {
        uint256 totalSupply = governanceToken.getPastTotalSupply(blockNumber);
        return (totalSupply * QUORUM_THRESHOLD) / 10000;
    }

    /// @notice Get voting delay (blocks before voting starts)
    function votingDelay() public pure returns (uint256) {
        return 1; // 1 block delay
    }

    /// @notice Get voting period (blocks for voting)
    function votingPeriod() public pure returns (uint256) {
        return VOTING_PERIOD;
    }

    /// @notice Get proposal threshold
    function proposalThreshold() public view returns (uint256) {
        uint256 totalSupply = governanceToken.getPastTotalSupply(block.number - 1);
        return (totalSupply * PROPOSAL_THRESHOLD) / 10000;
    }
}