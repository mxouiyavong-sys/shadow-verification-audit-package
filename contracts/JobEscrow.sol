// SPDX-License-Identifier: UNLICENSED
// Copyright (c) 2026 M.X. All rights reserved.
pragma solidity ^0.8.24;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {Ownable, Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";
import {IVerifierBond} from "./IVerifierBond.sol";

/// @title JobEscrow
/// @notice Client-fee escrow + commit/reveal settlement for Proof of Useful Verification (PoUV).
///         Fee split is fixed in code: 70% honest quorum, 20% treasury, 10% audit pool (treasury if nothing was
///         slashed). Rewards are PULL payments. Bond slashing is executed through VerifierBond.
///
/// @dev    HARDENED (audit remediation C-1, H-1, H-2, M-1, M-2, M-3, M-5, L-1; see AUDIT_REPORT.md):
///
///         * Committee selection is OFF-CHAIN, and ONLY the authorised `jobCoordinator` may call `createJob`
///           (C-1). The coordinator is the on-chain `client` of EVERY job and pays every fee; end-customers are
///           handled off-chain. Arbitrary callers can therefore never seat, lock or slash a victim.
///         * Commit/reveal windows are bounded: each >= MIN_*_WINDOW (5 min) and <= MAX_*_WINDOW (12 h), so a node
///           always has time to answer and no job can lock a bond for more than 24 h + FINALIZE_DELAY (C-1, M-3).
///         * A job that slashes anyone can never be fully refunded: the 30% protocol cut is kept (C-1).
///         * Every job carries a `canaryCommitment`. Normal jobs pass a random blinding hash; canaries pass
///           keccak256(chainid, this, expectedHash, canarySalt). The two are indistinguishable on-chain (H-2) and the
///           operator cannot choose the expected answer after seeing reveals (H-1): `finalizeCanary` must open it.
///           Canary settlement window = [revealDeadline, revealDeadline + FINALIZE_DELAY]; permissionless
///           `finalizeJob` opens only after that, uniformly for every job.
///         * Commit hashes are domain separated by chainid + contract address (L-1) and bind msg.sender, so there is
///           no global duplicate-commit check (M-1).
///         * Wash-mining invariant: even if the client owns every seat, the contract can return at most 70% of the
///           fee to it, because 30% always goes to treasury / audit pool / rounding dust.
contract JobEscrow is ReentrancyGuard, Ownable2Step, Pausable {
    using SafeERC20 for IERC20;

    // ---------------------------------------------------------------- constants / immutables
    uint256 public constant BPS = 10_000;
    uint256 public constant VERIFIER_BPS = 7_000;
    uint256 public constant TREASURY_BPS = 2_000;
    uint256 public constant AUDIT_BPS = 1_000;
    /// @notice Lower bound on protocol take: 30% of every fee never reaches the committee.
    uint256 public constant MIN_PROTOCOL_BPS = TREASURY_BPS + AUDIT_BPS;
    uint256 public constant MIN_COMMITTEE = 3;
    uint256 public constant MAX_COMMITTEE = 9;
    uint256 public constant MAX_SLASH_BPS = 5_000;
    /// @notice Minimum time a node gets to commit / to reveal (C-1).
    uint64 public constant MIN_COMMIT_WINDOW = 5 minutes;
    uint64 public constant MIN_REVEAL_WINDOW = 5 minutes;
    /// @notice Upper bounds so no job can lock a bond for weeks (M-3): total job <= 24 h (+ FINALIZE_DELAY).
    uint64 public constant MAX_COMMIT_WINDOW = 12 hours;
    uint64 public constant MAX_REVEAL_WINDOW = 12 hours;
    /// @notice Bounds on the canary-settlement / permissionless-finalize delay.
    uint64 public constant MIN_FINALIZE_DELAY = 30 minutes;
    uint64 public constant MAX_FINALIZE_DELAY = 12 hours;

    IERC20 public immutable PAYMENT_TOKEN;
    IVerifierBond public immutable BOND;
    /// @notice Minimum client fee in payment-token units (USDC: 100_000 = $0.10). Blocks dust farming.
    uint256 public immutable MIN_FEE;
    uint64 public immutable FINALIZE_DELAY;
    uint16 public immutable SLASH_MISMATCH_BPS; // valid reveal, off-quorum on a real job
    uint16 public immutable SLASH_NOREVEAL_BPS; // committed, never revealed
    uint16 public immutable SLASH_CANARY_BPS; //   wrong answer on a canary

    // ---------------------------------------------------------------- storage
    enum Status {
        None,
        Open,
        Finalized
    }

    struct Job {
        address client;
        uint64 commitDeadline;
        uint64 revealDeadline;
        Status status;
        uint256 fee;
        bytes32 specHash;
        bytes32 canaryCommitment;
        address[] committee;
    }

    struct Params {
        uint256 minFee;
        uint64 finalizeDelay;
        uint16 slashMismatchBps;
        uint16 slashNoRevealBps;
        uint16 slashCanaryBps;
    }

    uint256 public nextJobId = 1;
    address public treasury;
    address public auditPool;
    address public canaryOperator;
    /// @notice The only address allowed to create jobs (C-1). Multisig / service wallet in production.
    address public jobCoordinator;
    /// @notice GOV-1: pause-only guardian (e.g. the governance Safe). May call `pauseNewJobs()` instantly; can do
    ///         nothing else. `unpauseNewJobs()`, `setPauser()` and every other admin function stay `onlyOwner`.
    address public pauser;

    mapping(uint256 jobId => Job) private _jobs;
    mapping(uint256 jobId => mapping(address node => bool)) public isMember;
    mapping(uint256 jobId => mapping(address node => bytes32)) public commitOf;
    mapping(uint256 jobId => mapping(address node => bytes32)) public resultOf;
    mapping(uint256 jobId => mapping(address node => bool)) public hasRevealed;
    mapping(address account => uint256) public claimable;

    // ---------------------------------------------------------------- errors / events
    error ZeroAddress();
    error BadParams();
    error FeeTooLow(uint256 fee, uint256 minFee);
    error BadCommittee();
    error NotEligible(address node);
    error BadDeadlines();
    error UnknownJob();
    error JobNotOpen();
    error NotCommitteeMember();
    error CommitClosed();
    error RevealNotOpen();
    error RevealClosed();
    error AlreadyCommitted();
    error NotCommitted();
    error AlreadyRevealed();
    error BadReveal();
    error TooEarly(uint64 availableAt);
    error NotCanaryOperator();
    error NotJobCoordinator();
    error BadCanaryProof();
    error EmptyCanaryCommitment();
    error NothingToClaim();
    error UnsupportedToken();
    error EmptyCommit();
    error NotPauserOrOwner();

    event JobCreated(
        uint256 indexed jobId, address indexed client, bytes32 specHash, address[] committee, uint256 fee,
        uint64 commitDeadline, uint64 revealDeadline
    );
    event ResultCommitted(uint256 indexed jobId, address indexed node, bytes32 commitHash);
    event ResultRevealed(uint256 indexed jobId, address indexed node, bytes32 resultHash);
    event JobFinalized(
        uint256 indexed jobId, bool canary, bool quorum, bytes32 winner, uint256 honest, uint256 dissent,
        uint256 silent, uint256 paidToVerifiers, uint256 treasuryShare, uint256 auditShare, uint256 refunded
    );
    event NodeSlashed(uint256 indexed jobId, address indexed node, uint256 amount, bytes32 reason);
    event RewardCredited(address indexed account, uint256 amount);
    event RewardsClaimed(address indexed account, uint256 amount);
    event TreasurySet(address indexed treasury);
    event AuditPoolSet(address indexed auditPool);
    event CanaryOperatorSet(address indexed operator);
    event JobCoordinatorSet(address indexed coordinator);
    event PauserSet(address indexed previousPauser, address indexed newPauser);
    event RewardsClaimedTo(address indexed account, address indexed recipient, uint256 amount);

    bytes32 internal constant R_MISMATCH = "MISMATCH";
    bytes32 internal constant R_NOREVEAL = "NOREVEAL";
    bytes32 internal constant R_CANARY = "CANARY_FAIL";

    constructor(
        IERC20 paymentToken_,
        IVerifierBond bond_,
        address treasury_,
        address auditPool_,
        address canaryOperator_,
        address jobCoordinator_,
        address owner_,
        Params memory p
    ) Ownable(owner_) {
        if (address(paymentToken_) == address(0) || address(bond_) == address(0) || treasury_ == address(0)
            || auditPool_ == address(0)) revert ZeroAddress();
        if (
            p.minFee == 0 || p.finalizeDelay < MIN_FINALIZE_DELAY || p.finalizeDelay > MAX_FINALIZE_DELAY
                || p.slashMismatchBps > MAX_SLASH_BPS || p.slashNoRevealBps > MAX_SLASH_BPS
                || p.slashCanaryBps > MAX_SLASH_BPS
                // M-2: skipping the reveal must never be cheaper than revealing an honest dissent
                || p.slashNoRevealBps < p.slashMismatchBps
        ) revert BadParams();
        PAYMENT_TOKEN = paymentToken_;
        BOND = bond_;
        treasury = treasury_;
        auditPool = auditPool_;
        canaryOperator = canaryOperator_;
        jobCoordinator = jobCoordinator_;
        MIN_FEE = p.minFee;
        FINALIZE_DELAY = p.finalizeDelay;
        SLASH_MISMATCH_BPS = p.slashMismatchBps;
        SLASH_NOREVEAL_BPS = p.slashNoRevealBps;
        SLASH_CANARY_BPS = p.slashCanaryBps;
    }

    // ---------------------------------------------------------------- admin
    function setTreasury(address a) external onlyOwner {
        if (a == address(0)) revert ZeroAddress();
        treasury = a;
        emit TreasurySet(a);
    }

    /// @notice Beneficiary of the 10% challenger/audit share (e.g. a watcher multisig). Never msg.sender: a client
    ///         that could pay itself this share would escape the >=30% wash-mining cost.
    function setAuditPool(address a) external onlyOwner {
        if (a == address(0)) revert ZeroAddress();
        auditPool = a;
        emit AuditPoolSet(a);
    }

    /// @notice Address holding the canary secret/ground truth. address(0) disables canaries.
    function setCanaryOperator(address a) external onlyOwner {
        canaryOperator = a;
        emit CanaryOperatorSet(a);
    }

    /// @notice Address allowed to create jobs. address(0) disables job creation.
    function setJobCoordinator(address a) external onlyOwner {
        jobCoordinator = a;
        emit JobCoordinatorSet(a);
    }

    /// @notice Guardrail (H-3/M-4), callable instantly by the `pauser` guardian or the owner: stop NEW jobs only,
    ///         e.g. before a bond-token migration or if USDC misbehaves.
    ///         Open jobs still commit/reveal/finalize, claims still work, and verifiers can unstake and exit once their
    ///         open jobs settle (<= 24 h + FINALIZE_DELAY after the last job was created).
    function pauseNewJobs() external {
        if (msg.sender != pauser && msg.sender != owner()) revert NotPauserOrOwner();
        _pause();
    }

    /// @notice Rotates or revokes (address(0)) the pause-only guardian. Owner (timelock) only.
    function setPauser(address a) external onlyOwner {
        emit PauserSet(pauser, a);
        pauser = a;
    }

    function unpauseNewJobs() external onlyOwner {
        _unpause();
    }

    // ---------------------------------------------------------------- job lifecycle
    /// @notice Coordinator-only (C-1). `msg.sender` pays the fee, becomes the job `client` (refund recipient) and may
    ///         not seat itself. `canaryCommitment` must be non-zero: a random blinding hash for normal jobs, or
    ///         keccak256(abi.encodePacked(block.chainid, address(this), expectedHash, canarySalt)) for a canary (H-1/H-2).
    function createJob(
        bytes32 specHash,
        address[] calldata committee,
        uint256 feeAmount,
        uint64 commitDeadline,
        uint64 revealDeadline,
        bytes32 canaryCommitment
    ) external nonReentrant whenNotPaused returns (uint256 jobId) {
        if (msg.sender != jobCoordinator) revert NotJobCoordinator();
        if (canaryCommitment == bytes32(0)) revert EmptyCanaryCommitment();
        if (feeAmount < MIN_FEE) revert FeeTooLow(feeAmount, MIN_FEE);
        uint256 n = committee.length;
        if (n < MIN_COMMITTEE || n > MAX_COMMITTEE) revert BadCommittee();
        if (
            commitDeadline < block.timestamp + MIN_COMMIT_WINDOW
                || commitDeadline > block.timestamp + MAX_COMMIT_WINDOW
                || revealDeadline < commitDeadline + MIN_REVEAL_WINDOW
                || revealDeadline > commitDeadline + MAX_REVEAL_WINDOW
        ) revert BadDeadlines();

        jobId = nextJobId++;
        Job storage j = _jobs[jobId];
        j.client = msg.sender;
        j.commitDeadline = commitDeadline;
        j.revealDeadline = revealDeadline;
        j.status = Status.Open;
        j.fee = feeAmount;
        j.specHash = specHash;
        j.canaryCommitment = canaryCommitment;

        for (uint256 i; i < n; ++i) {
            address node = committee[i];
            if (node == address(0) || node == msg.sender || isMember[jobId][node]) revert BadCommittee();
            if (!BOND.isEligible(node)) revert NotEligible(node);
            isMember[jobId][node] = true;
            j.committee.push(node);
            BOND.lockJob(node);
        }

        uint256 before_ = PAYMENT_TOKEN.balanceOf(address(this));
        PAYMENT_TOKEN.safeTransferFrom(msg.sender, address(this), feeAmount);
        if (PAYMENT_TOKEN.balanceOf(address(this)) - before_ != feeAmount) revert UnsupportedToken();

        emit JobCreated(jobId, msg.sender, specHash, committee, feeAmount, commitDeadline, revealDeadline);
    }

    /// @notice Commit = keccak256(abi.encodePacked(block.chainid, address(this), jobId, node, resultHash, salt)) (L-1).
    ///         Binding the node address means a copied commitment can never be opened by anyone else, so there is
    ///         deliberately NO global duplicate-commit check (M-1): only the same node cannot commit twice.
    function commitResult(uint256 jobId, bytes32 commitHash) external {
        Job storage j = _jobs[jobId];
        if (j.status != Status.Open) revert JobNotOpen();
        if (!isMember[jobId][msg.sender]) revert NotCommitteeMember();
        if (block.timestamp > j.commitDeadline) revert CommitClosed();
        if (commitHash == bytes32(0)) revert EmptyCommit();
        if (commitOf[jobId][msg.sender] != bytes32(0)) revert AlreadyCommitted();
        commitOf[jobId][msg.sender] = commitHash;
        emit ResultCommitted(jobId, msg.sender, commitHash);
    }

    function revealResult(uint256 jobId, bytes32 resultHash, bytes32 salt) external {
        Job storage j = _jobs[jobId];
        if (j.status != Status.Open) revert JobNotOpen();
        if (!isMember[jobId][msg.sender]) revert NotCommitteeMember();
        if (block.timestamp <= j.commitDeadline) revert RevealNotOpen();
        if (block.timestamp > j.revealDeadline) revert RevealClosed();
        bytes32 c = commitOf[jobId][msg.sender];
        if (c == bytes32(0)) revert NotCommitted();
        if (hasRevealed[jobId][msg.sender]) revert AlreadyRevealed();
        if (_commitHash(jobId, msg.sender, resultHash, salt) != c) revert BadReveal();
        hasRevealed[jobId][msg.sender] = true;
        resultOf[jobId][msg.sender] = resultHash;
        emit ResultRevealed(jobId, msg.sender, resultHash);
    }

    /// @notice Permissionless once `revealDeadline + FINALIZE_DELAY` has passed (same for EVERY job, so a canary cannot
    ///         be told apart by its timing). Majority of the committee (>= n/2 + 1 identical valid reveals) wins.
    ///         No quorum => fee refunded to client, only non-reveal slashed.
    function finalizeJob(uint256 jobId) external nonReentrant {
        Job storage j = _jobs[jobId];
        if (j.status != Status.Open) revert JobNotOpen();
        uint64 openAt = j.revealDeadline + FINALIZE_DELAY;
        if (block.timestamp <= openAt) revert TooEarly(openAt);

        (bool quorum, bytes32 winner) = _majority(jobId, j.committee);
        _settle(jobId, j, winner, quorum, false, SLASH_MISMATCH_BPS);
    }

    /// @notice Operator-only canary settlement, valid from `revealDeadline` (exclusive). The operator must open the
    ///         commitment made at `createJob`; for a normal job no preimage exists, so a bogus `expectedHash` can
    ///         never slash anyone (H-1). Dissent is slashed EVEN IF it was the majority; silent nodes pay at least the
    ///         canary rate (M-2). The operator has [revealDeadline, revealDeadline + FINALIZE_DELAY] before anybody
    ///         else may finalize the job as a normal one.
    function finalizeCanary(uint256 jobId, bytes32 expectedHash, bytes32 canarySalt) external nonReentrant {
        if (msg.sender != canaryOperator || msg.sender == address(0)) revert NotCanaryOperator();
        Job storage j = _jobs[jobId];
        if (j.status != Status.Open) revert JobNotOpen();
        if (block.timestamp <= j.revealDeadline) revert TooEarly(j.revealDeadline);
        if (canaryCommitmentFor(expectedHash, canarySalt) != j.canaryCommitment) revert BadCanaryProof();
        _settle(jobId, j, expectedHash, true, true, SLASH_CANARY_BPS);
    }

    function claimRewards() external nonReentrant {
        _claim(msg.sender, msg.sender);
    }

    /// @notice M-5 escape hatch: pay the caller's earned balance to another address (e.g. when the caller's own wallet
    ///         is blacklisted by the payment token). Callers are responsible for sanctions compliance of `recipient`.
    function claimRewardsTo(address recipient) external nonReentrant {
        if (recipient == address(0)) revert ZeroAddress();
        _claim(msg.sender, recipient);
    }

    function _claim(address account, address recipient) internal {
        uint256 amt = claimable[account];
        if (amt == 0) revert NothingToClaim();
        claimable[account] = 0;
        PAYMENT_TOKEN.safeTransfer(recipient, amt);
        if (recipient == account) emit RewardsClaimed(account, amt);
        else emit RewardsClaimedTo(account, recipient, amt);
    }

    function _commitHash(uint256 jobId, address node, bytes32 resultHash, bytes32 salt)
        internal
        view
        returns (bytes32)
    {
        return keccak256(abi.encodePacked(block.chainid, address(this), jobId, node, resultHash, salt));
    }

    // ---------------------------------------------------------------- internals
    function _majority(uint256 jobId, address[] storage committee) internal view returns (bool, bytes32) {
        uint256 n = committee.length;
        uint256 need = n / 2 + 1;
        for (uint256 i; i < n; ++i) {
            address a = committee[i];
            if (!hasRevealed[jobId][a]) continue;
            bytes32 h = resultOf[jobId][a];
            uint256 c;
            for (uint256 k; k < n; ++k) {
                address b = committee[k];
                if (hasRevealed[jobId][b] && resultOf[jobId][b] == h) ++c;
            }
            if (c >= need) return (true, h);
        }
        return (false, bytes32(0));
    }

    function _settle(uint256 jobId, Job storage j, bytes32 winner, bool hasWinner, bool canary, uint256 wrongBps)
        internal
    {
        j.status = Status.Finalized; // effects first (CEI): blocks any re-entrant double-settlement
        address[] memory committee = j.committee;

        Outcome memory o = _classify(jobId, committee, winner, hasWinner);

        // ---- slashing: proceeds go to this job's honest verifiers (treasury if none)
        uint256 slashedTotal;
        // M-2: on a canary, skipping the reveal costs at least as much as a wrong answer
        uint256 silentBps = canary && wrongBps > SLASH_NOREVEAL_BPS ? wrongBps : SLASH_NOREVEAL_BPS;
        for (uint256 i; i < o.silent.length; ++i) {
            slashedTotal += _slashNode(jobId, o.silent[i], silentBps, o.honest, R_NOREVEAL);
        }
        for (uint256 i; i < o.wrong.length; ++i) {
            slashedTotal += _slashNode(jobId, o.wrong[i], wrongBps, o.honest, canary ? R_CANARY : R_MISMATCH);
        }

        // ---- unlock bonds (all committee members), then credit payouts
        for (uint256 i; i < committee.length; ++i) {
            BOND.unlockJob(committee[i]);
        }

        (uint256 paid, uint256 treasuryShare, uint256 auditShare, uint256 refunded) =
            _payout(j.client, j.fee, o.honest, slashedTotal > 0);

        emit JobFinalized(
            jobId, canary, hasWinner && o.honest.length > 0, winner, o.honest.length, o.wrong.length,
            o.silent.length, paid, treasuryShare, auditShare, refunded
        );
    }

    struct Outcome {
        address[] honest;
        address[] wrong;
        address[] silent;
    }

    function _classify(uint256 jobId, address[] memory committee, bytes32 winner, bool hasWinner)
        internal
        view
        returns (Outcome memory o)
    {
        uint256 n = committee.length;
        o.honest = new address[](n);
        o.wrong = new address[](n);
        o.silent = new address[](n);
        uint256 h = 0;
        uint256 w = 0;
        uint256 s = 0;
        for (uint256 i; i < n; ++i) {
            address a = committee[i];
            if (!hasRevealed[jobId][a]) {
                o.silent[s++] = a;
            } else if (hasWinner && resultOf[jobId][a] == winner) {
                o.honest[h++] = a;
            } else if (hasWinner) {
                o.wrong[w++] = a;
            }
            // revealed but no quorum: not provably faulty -> untouched
        }
        address[] memory hh = o.honest;
        address[] memory ww = o.wrong;
        address[] memory ss = o.silent;
        assembly {
            mstore(hh, h)
            mstore(ww, w)
            mstore(ss, s)
        }
    }

    function _payout(address client, uint256 fee, address[] memory honest, bool slashed)
        internal
        returns (uint256 paid, uint256 treasuryShare, uint256 auditShare, uint256 refunded)
    {
        uint256 h = honest.length;
        if (h == 0) {
            if (!slashed) {
                _credit(client, fee); // nobody was harmed and nobody earned: give the escrow back
                return (0, 0, 0, fee);
            }
            // C-1: slashing happened with no honest verifier to reward -> the creator may NEVER get 100% back.
            // Anti-spam cut = MIN_PROTOCOL_BPS (20% treasury + 10% audit pool); the rest is refunded.
            // Floor the client's share and give all rounding dust to the treasury so the protocol never gets < 30%.
            auditShare = fee * AUDIT_BPS / BPS;
            refunded = fee * VERIFIER_BPS / BPS;
            treasuryShare = fee - refunded - auditShare;
            _credit(auditPool, auditShare);
            _credit(treasury, treasuryShare);
            _credit(client, refunded);
            return (0, treasuryShare, auditShare, refunded);
        }
        uint256 per = (fee * VERIFIER_BPS / BPS) / h;
        // forge-lint: disable-next-line(divide-before-multiply)
        paid = per * h; // floor split on purpose: dust stays with the protocol, never with verifiers
        for (uint256 i; i < h; ++i) {
            _credit(honest[i], per);
        }
        if (slashed) {
            auditShare = fee * AUDIT_BPS / BPS;
            _credit(auditPool, auditShare);
        }
        treasuryShare = fee - paid - auditShare; // 20% + rounding dust (+ audit share when nothing was slashed)
        _credit(treasury, treasuryShare);
    }

    function _slashNode(uint256 jobId, address node, uint256 bps, address[] memory recipients, bytes32 reason)
        internal
        returns (uint256 slashed)
    {
        uint256 amt = BOND.bondOf(node) * bps / BPS;
        if (amt == 0) return 0;
        slashed = BOND.slash(node, amt, recipients);
        emit NodeSlashed(jobId, node, slashed, reason);
    }

    function _credit(address to, uint256 amount) internal {
        if (amount == 0) return;
        claimable[to] += amount;
        emit RewardCredited(to, amount);
    }

    // ---------------------------------------------------------------- views
    function getJob(uint256 jobId)
        external
        view
        returns (address client, Status status, uint256 fee, bytes32 specHash, uint64 commitDeadline,
            uint64 revealDeadline, address[] memory committee)
    {
        Job storage j = _jobs[jobId];
        if (j.status == Status.None) revert UnknownJob();
        return (j.client, j.status, j.fee, j.specHash, j.commitDeadline, j.revealDeadline, j.committee);
    }

    function commitHashFor(uint256 jobId, address node, bytes32 resultHash, bytes32 salt)
        external
        view
        returns (bytes32)
    {
        return _commitHash(jobId, node, resultHash, salt);
    }

    /// @notice Value to pass as `canaryCommitment` for a real canary job.
    function canaryCommitmentFor(bytes32 expectedHash, bytes32 canarySalt) public view returns (bytes32) {
        return keccak256(abi.encodePacked(block.chainid, address(this), expectedHash, canarySalt));
    }

    /// @notice Public by design: a blinding hash and a canary commitment are both uniformly random-looking.
    function canaryCommitmentOf(uint256 jobId) external view returns (bytes32) {
        return _jobs[jobId].canaryCommitment;
    }
}
