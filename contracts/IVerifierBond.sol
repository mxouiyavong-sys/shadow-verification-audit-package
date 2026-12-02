// SPDX-License-Identifier: UNLICENSED
// Copyright (c) 2026 M.X. All rights reserved.
pragma solidity ^0.8.24;

/// @notice Surface of VerifierBond used by JobEscrow.
interface IVerifierBond {
    function isEligible(address node) external view returns (bool);
    /// @return Total slashable stake (active bond + pending unbond).
    function bondOf(address node) external view returns (uint256);
    function lockJob(address node) external;
    function unlockJob(address node) external;
    function slash(address node, uint256 amount, address[] calldata recipients) external returns (uint256 slashed);
}
