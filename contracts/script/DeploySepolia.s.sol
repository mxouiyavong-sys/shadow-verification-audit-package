// SPDX-License-Identifier: UNLICENSED
// Copyright (c) 2026 M.X. All rights reserved.
pragma solidity ^0.8.24;

import {Script, console2} from "forge-std/Script.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {MockERC20} from "../src/MockERC20.sol";
import {VerifierBond} from "../src/VerifierBond.sol";
import {JobEscrow} from "../src/JobEscrow.sol";

/// @notice Base SEPOLIA (chainId 84532) deploy of PoUV Phase 2. Hard-reverts on any other chain, so it can never
///         broadcast to Base mainnet by accident. Uses mock GHOST77 / USDC unless you pass existing test tokens.
///
/// Signer: pass `--account <foundry-keystore-name>` (preferred) or `--private-key`; vm.startBroadcast() takes whatever
/// signer forge was given (read back via vm.readCallers), so this script never reads or stores a key itself.
///
/// Optional env (all have safe testnet defaults = the deployer):
///   OWNER, TREASURY, AUDIT_POOL, CANARY_OPERATOR, JOB_COORDINATOR   addresses
///   GHOST77_TEST_TOKEN, USDC_TEST_TOKEN            existing ERC-20s (else a MockERC20 is deployed and seeded)
///   MIN_BOND (wei, default 1000e18)  UNBOND_COOLDOWN (secs, default 1 days)  MIN_FEE (default 100000 = $0.10)
///   FINALIZE_DELAY (secs, default 1 hours; bounded 30 min..12 h)
/// Windows are fixed in JobEscrow: commit/reveal >= 5 min and <= 12 h each. Slash rates: 15% no-reveal,
/// 10% mismatch, 25% canary (no-reveal is never cheaper than a mismatch).
contract DeploySepolia is Script {
    uint256 internal constant BASE_SEPOLIA = 84532;

    struct Roles {
        address owner;
        address treasury;
        address auditPool;
        address canaryOperator;
        address jobCoordinator;
    }

    function run() external returns (VerifierBond bond, JobEscrow escrow, address ghost, address usdc) {
        require(block.chainid == BASE_SEPOLIA, "DeploySepolia: refusing to run off Base Sepolia (84532)");

        // The real signer (works for --account, --private-key, --ledger, and in tests).
        vm.startBroadcast();
        (, address deployer,) = vm.readCallers();
        Roles memory r = _roles(deployer);
        ghost = vm.envOr("GHOST77_TEST_TOKEN", address(0));
        usdc = vm.envOr("USDC_TEST_TOKEN", address(0));

        if (ghost != address(0)) require(ghost.code.length > 0, "GHOST77_TEST_TOKEN is not a contract");
        if (usdc != address(0)) require(usdc.code.length > 0, "USDC_TEST_TOKEN is not a contract");

        if (ghost == address(0)) {
            MockERC20 g = new MockERC20("GHOST77 (Base Sepolia test)", "tGHOST77", 18);
            g.mint(deployer, 1_000_000 ether);
            ghost = address(g);
        }
        if (usdc == address(0)) {
            MockERC20 u = new MockERC20("USDC (Base Sepolia test)", "tUSDC", 6);
            u.mint(deployer, 10_000 * 1e6);
            usdc = address(u);
        }

        // deployer owns both during wiring; ownership is handed over (2-step) at the end if OWNER differs
        bond = new VerifierBond(
            IERC20(ghost),
            vm.envOr("MIN_BOND", uint256(1_000 ether)),
            _u64(vm.envOr("UNBOND_COOLDOWN", uint256(1 days))),
            r.treasury,
            deployer
        );
        escrow = new JobEscrow(
            IERC20(usdc), bond, r.treasury, r.auditPool, r.canaryOperator, r.jobCoordinator, deployer,
            JobEscrow.Params({
                minFee: vm.envOr("MIN_FEE", uint256(100_000)),
                finalizeDelay: _u64(vm.envOr("FINALIZE_DELAY", uint256(1 hours))),
                slashMismatchBps: 1_000,
                slashNoRevealBps: 1_500,
                slashCanaryBps: 2_500
            })
        );
        bond.setEscrow(address(escrow));

        if (r.owner != deployer) {
            bond.transferOwnership(r.owner);
            escrow.transferOwnership(r.owner);
        }

        vm.stopBroadcast();

        console2.log("== PoUV Phase 2 on Base Sepolia (84532) ==");
        console2.log("GHOST77 (bond token) :", ghost);
        console2.log("USDC (fee token)     :", usdc);
        console2.log("VerifierBond         :", address(bond));
        console2.log("JobEscrow            :", address(escrow));
        console2.log("owner                :", r.owner);
        console2.log("jobCoordinator       :", r.jobCoordinator);
        if (r.owner != deployer) console2.log("NOTE: owner must call acceptOwnership() on both contracts");
    }

    function _roles(address deployer) internal view returns (Roles memory r) {
        r.owner = vm.envOr("OWNER", deployer);
        r.treasury = vm.envOr("TREASURY", deployer);
        r.auditPool = vm.envOr("AUDIT_POOL", deployer);
        r.canaryOperator = vm.envOr("CANARY_OPERATOR", deployer);
        r.jobCoordinator = vm.envOr("JOB_COORDINATOR", deployer);
    }

    function _u64(uint256 v) internal pure returns (uint64) {
        require(v <= type(uint64).max, "DeploySepolia: param overflow");
        return uint64(v);
    }
}
