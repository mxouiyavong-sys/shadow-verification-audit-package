// SPDX-License-Identifier: UNLICENSED
// Copyright (c) 2026 M.X. All rights reserved.
pragma solidity ^0.8.24;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {Ownable, Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";
import {IVerifierBond} from "./IVerifierBond.sol";

/// @title VerifierBond
/// @notice Collateral vault for PoUV verifier nodes (GHOST77 on Base mainnet; a mock token on Base Sepolia).
///         Bond is COLLATERAL that can be lost, not a yield instrument: this contract pays no rewards.
///         Slashed tokens are credited to pull-claimable balances (no push transfers, so a hostile
///         recipient cannot block a slash).
/// @dev    Only the JobEscrow (set once by the owner) can slash or lock. Withdrawals are never pausable.
///
///         TOKEN-AGNOSTIC (H-3 / M-4): works with any plain ERC-20 (USDC, or a GRADUATED agent token). `stake()` verifies
///         the exact balance delta and reverts on fee-on-transfer tokens. DO NOT bond a Virtuals pre-token before
///         graduation (a public `unwrapToken` migration would burn this contract's balance). Emergency / migration
///         runbook: (1) `JobEscrow.pauseNewJobs()` and `VerifierBond.pause()` (blocks new stakes only); (2) wait
///         <= 24 h + FINALIZE_DELAY for open jobs to settle; (3) verifiers `requestUnstake` -> `withdraw` after
///         `UNBOND_COOLDOWN` and claim slash proceeds; (4) deploy a new bond/escrow pair for the new token.
contract VerifierBond is IVerifierBond, ReentrancyGuard, Ownable2Step, Pausable {
    using SafeERC20 for IERC20;

    struct Unbonding {
        uint128 amount;
        uint64 availableAt;
    }

    /// @notice Bond token.
    IERC20 public immutable TOKEN;
    /// @notice Minimum active bond for committee eligibility.
    uint256 public immutable MIN_BOND;
    /// @notice Delay between requestUnstake and withdraw.
    uint64 public immutable UNBOND_COOLDOWN;
    /// @notice The only contract allowed to slash / lock (set once).
    address public escrow;
    /// @notice Receives slashed dust and slashes with no honest recipient.
    address public treasury;
    /// @notice GOV-1: pause-only guardian (e.g. the governance Safe). May call `pause()` instantly; can do nothing else.
    ///         `unpause()`, `setPauser()` and every other admin function stay `onlyOwner` (48 h timelock).
    address public pauser;

    mapping(address node => uint256) public bonded; // active, eligible stake
    mapping(address node => Unbonding) private _unbonding;
    mapping(address node => uint256) public openJobs; // jobs the node is seated on; blocks withdraw
    mapping(address account => uint256) public slashClaimable;

    error ZeroAddress();
    error ZeroAmount();
    error NotEscrow();
    error EscrowAlreadySet();
    error InsufficientBond();
    error NothingToWithdraw();
    error StillCoolingDown(uint64 availableAt);
    error HasOpenJobs();
    error NothingToClaim();
    error UnsupportedToken();
    error CooldownOutOfRange();
    error NotPauserOrOwner();

    event Staked(address indexed node, uint256 amount, uint256 newBonded);
    event UnstakeRequested(address indexed node, uint256 amount, uint64 availableAt);
    event Withdrawn(address indexed node, uint256 amount);
    event Slashed(address indexed node, uint256 amount, uint256 recipientCount);
    event SlashCredited(address indexed account, uint256 amount);
    event SlashClaimed(address indexed account, uint256 amount);
    event SlashClaimedTo(address indexed account, address indexed recipient, uint256 amount);
    event EscrowSet(address indexed escrow);
    event TreasurySet(address indexed treasury);
    event PauserSet(address indexed previousPauser, address indexed newPauser);

    modifier onlyEscrow() {
        if (msg.sender != escrow) revert NotEscrow();
        _;
    }

    constructor(IERC20 token_, uint256 minBond_, uint64 unbondCooldown_, address treasury_, address owner_)
        Ownable(owner_)
    {
        if (address(token_) == address(0) || treasury_ == address(0)) revert ZeroAddress();
        if (unbondCooldown_ < 1 days || unbondCooldown_ > 90 days) revert CooldownOutOfRange();
        TOKEN = token_;
        MIN_BOND = minBond_;
        UNBOND_COOLDOWN = unbondCooldown_;
        treasury = treasury_;
    }

    // ------------------------------------------------------------------ admin

    /// @notice One-time wiring of the JobEscrow. Cannot be changed afterwards.
    function setEscrow(address escrow_) external onlyOwner {
        if (escrow != address(0)) revert EscrowAlreadySet();
        if (escrow_ == address(0)) revert ZeroAddress();
        escrow = escrow_;
        emit EscrowSet(escrow_);
    }

    function setTreasury(address treasury_) external onlyOwner {
        if (treasury_ == address(0)) revert ZeroAddress();
        treasury = treasury_;
        emit TreasurySet(treasury_);
    }

    /// @notice Rotates or revokes (address(0)) the pause-only guardian. Owner (timelock) only.
    function setPauser(address pauser_) external onlyOwner {
        emit PauserSet(pauser, pauser_);
        pauser = pauser_;
    }

    /// @notice Pauses new stakes only, with NO delay: callable by the `pauser` guardian or the owner.
    ///         Unstake, withdraw and slash-claims always work. Only the owner can `unpause()`.
    function pause() external {
        if (msg.sender != pauser && msg.sender != owner()) revert NotPauserOrOwner();
        _pause();
    }

    function unpause() external onlyOwner {
        _unpause();
    }

    // ------------------------------------------------------------------ node actions

    function stake(uint256 amount) external nonReentrant whenNotPaused {
        if (amount == 0) revert ZeroAmount();
        bonded[msg.sender] += amount; // effects first (CEI)
        uint256 before_ = TOKEN.balanceOf(address(this));
        TOKEN.safeTransferFrom(msg.sender, address(this), amount);
        if (TOKEN.balanceOf(address(this)) - before_ != amount) revert UnsupportedToken(); // fee-on-transfer
        emit Staked(msg.sender, amount, bonded[msg.sender]);
    }

    /// @notice Moves `amount` out of the active bond into the unbonding queue (restarts the cooldown for the
    ///         whole pending amount). Unbonding stake stays slashable until withdrawn.
    function requestUnstake(uint256 amount) external nonReentrant {
        if (amount == 0) revert ZeroAmount();
        if (amount > bonded[msg.sender]) revert InsufficientBond();
        bonded[msg.sender] -= amount;
        Unbonding storage u = _unbonding[msg.sender];
        u.amount += uint128(amount);
        u.availableAt = uint64(block.timestamp) + UNBOND_COOLDOWN;
        emit UnstakeRequested(msg.sender, amount, u.availableAt);
    }

    /// @notice Withdraws the whole unbonded amount once the cooldown elapsed and no job is open.
    function withdraw() external nonReentrant {
        Unbonding memory u = _unbonding[msg.sender];
        if (u.amount == 0) revert NothingToWithdraw();
        if (block.timestamp < u.availableAt) revert StillCoolingDown(u.availableAt);
        if (openJobs[msg.sender] != 0) revert HasOpenJobs();
        delete _unbonding[msg.sender]; // effects before interaction
        TOKEN.safeTransfer(msg.sender, u.amount);
        emit Withdrawn(msg.sender, u.amount);
    }

    /// @notice Pulls slashed tokens credited to the caller.
    function claimSlashProceeds() external nonReentrant {
        _claimSlashed(msg.sender, msg.sender);
    }

    /// @notice M-5 escape hatch: pay the caller's slash proceeds to another address (e.g. when the caller's wallet is
    ///         blacklisted by the bond token). Callers are responsible for sanctions compliance of `recipient`.
    function claimSlashedTo(address recipient) external nonReentrant {
        if (recipient == address(0)) revert ZeroAddress();
        _claimSlashed(msg.sender, recipient);
    }

    function _claimSlashed(address account, address recipient) internal {
        uint256 amt = slashClaimable[account];
        if (amt == 0) revert NothingToClaim();
        slashClaimable[account] = 0;
        TOKEN.safeTransfer(recipient, amt);
        emit SlashClaimed(account, amt);
        if (recipient != account) emit SlashClaimedTo(account, recipient, amt);
    }

    // ------------------------------------------------------------------ escrow-only

    function lockJob(address node) external onlyEscrow {
        openJobs[node] += 1;
    }

    function unlockJob(address node) external onlyEscrow {
        if (openJobs[node] != 0) openJobs[node] -= 1;
    }

    /// @notice Burns `amount` (capped at the node's total stake) from the node and credits it, split equally,
    ///         to `recipients`. Remainder dust, or the whole amount when `recipients` is empty, goes to `treasury`.
    ///         Takes from the active bond first, then the unbonding queue.
    function slash(address node, uint256 amount, address[] calldata recipients)
        external
        onlyEscrow
        nonReentrant
        returns (uint256 slashed)
    {
        uint256 active = bonded[node];
        slashed = amount > active + _unbonding[node].amount ? active + _unbonding[node].amount : amount;
        if (slashed == 0) return 0;

        if (slashed <= active) {
            bonded[node] = active - slashed;
        } else {
            bonded[node] = 0;
            _unbonding[node].amount -= uint128(slashed - active);
        }

        uint256 n = recipients.length;
        uint256 distributed;
        if (n != 0) {
            uint256 share = slashed / n;
            if (share != 0) {
                for (uint256 i; i < n; ++i) {
                    slashClaimable[recipients[i]] += share;
                    emit SlashCredited(recipients[i], share);
                }
                distributed = share * n;
            }
        }
        if (slashed > distributed) {
            slashClaimable[treasury] += slashed - distributed;
            emit SlashCredited(treasury, slashed - distributed);
        }
        emit Slashed(node, slashed, n);
    }

    // ------------------------------------------------------------------ views

    function isEligible(address node) external view returns (bool) {
        return bonded[node] >= MIN_BOND && bonded[node] != 0;
    }

    function unbonding(address node) external view returns (uint256 amount, uint64 availableAt) {
        Unbonding memory u = _unbonding[node];
        return (u.amount, u.availableAt);
    }

    function bondOf(address node) external view returns (uint256) {
        return bonded[node] + _unbonding[node].amount;
    }
}
