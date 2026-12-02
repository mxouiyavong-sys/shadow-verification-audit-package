# Agent GhOsT77 Shadow Verification™ v2 — External Audit Brief

[![DEUSPROOF certificate of birth](https://deusproof.com/api/verify/c6a2a712-061b-41a9-945e-8c9ea9bade50/badge.svg)](https://deusproof.com/verify/c6a2a712-061b-41a9-945e-8c9ea9bade50)

© 2026 M.X. — Built by M.X. & the Agent GhOsT77 Team. Prepared 2026-12-02 (US Eastern).
Status: **testnet only (Base Sepolia, chain 84532). Not deployed to mainnet. Not yet independently audited.**

## 1. Scope (frozen v2)

| File | SHA-256 |
|---|---|
| `IVerifierBond.sol` | `8a588c72dc51cce62dcdede337cfa8899b0f34ddcb07acf500a6a0710dc5c8e6` |
| `JobEscrow.sol` | `774c3811a11c76d5130dca4ef5c3ac843cba13a1fadeeafc32a6153baa586581` |
| `MockERC20.sol` | `485535ba1dc09f1e278c5a9b970cdcae02a88f6d4477f2f975ec5ed004233bfe` |
| `VerifierBond.sol` | `a14363e4f4e3935f5571d8b3b5dc2f8bf200e3fb8692d4e3cb8897518de7a0bf` |
| `script/DeploySepolia.s.sol` | `f0e7ea19ad85723a5dfc43f1ea47da15de56efcd40c0b4e1cd7f01c02ffda8c1` |

In scope: `VerifierBond.sol` (bond vault, unbonding cooldown, slashing, Safe-held `pauser`), `JobEscrow.sol` (coordinator-created jobs,
commit-reveal, majority settlement, canaries, payouts), `IVerifierBond.sol`, `script/DeploySepolia.s.sol`.
Out of scope: `MockERC20.sol` (test token), OpenZeppelin v5.1.0 library code, Safe v1.4.1 (canonical, previously audited), off-chain verifier kit.
Toolchain: solc 0.8.24, optimizer 200 runs, EVM cancun, `bytecode_hash = none`, Foundry 1.10.1. Verify the copies here with `sha256sum -c contracts/SHA256SUMS.txt`.

## 2. Live Base Sepolia deployment (v2 + governance)

| Contract | Address | Explorers |
|---|---|---|
| VerifierBond v2 | `0xDB7f0A02F3EC8C1E8dc5f0701c0808996BFa0F06` | [BaseScan](https://sepolia.basescan.org/address/0xDB7f0A02F3EC8C1E8dc5f0701c0808996BFa0F06#code) · [Blockscout](https://base-sepolia.blockscout.com/address/0xDB7f0A02F3EC8C1E8dc5f0701c0808996BFa0F06) · [Sourcify](https://repo.sourcify.dev/84532/0xDB7f0A02F3EC8C1E8dc5f0701c0808996BFa0F06) |
| JobEscrow v2 | `0x4dbaAEF24E015ec06a437912d1d90145837E9fFC` | [BaseScan](https://sepolia.basescan.org/address/0x4dbaAEF24E015ec06a437912d1d90145837E9fFC#code) · [Blockscout](https://base-sepolia.blockscout.com/address/0x4dbaAEF24E015ec06a437912d1d90145837E9fFC) · [Sourcify](https://repo.sourcify.dev/84532/0x4dbaAEF24E015ec06a437912d1d90145837E9fFC) |
| TimelockController (minDelay 172800 s = 48 h) | `0x7De9EbdF6D3dC2c0D5D1945FB1DEd3aE37FD628D` | [BaseScan](https://sepolia.basescan.org/address/0x7De9EbdF6D3dC2c0D5D1945FB1DEd3aE37FD628D#code) · [Blockscout](https://base-sepolia.blockscout.com/address/0x7De9EbdF6D3dC2c0D5D1945FB1DEd3aE37FD628D) · [Sourcify](https://repo.sourcify.dev/84532/0x7De9EbdF6D3dC2c0D5D1945FB1DEd3aE37FD628D) |
| Safe 2-of-3 (canonical v1.4.1 SafeProxy) | `0xDa9fc0adF57B913dCBAEcc18BBf97850A8DB7Fd6` | [BaseScan](https://sepolia.basescan.org/address/0xDa9fc0adF57B913dCBAEcc18BBf97850A8DB7Fd6) · [Blockscout](https://base-sepolia.blockscout.com/address/0xDa9fc0adF57B913dCBAEcc18BBf97850A8DB7Fd6) |

### Source verification (Base Sepolia, chain 84532)

| Contract | Sourcify | Blockscout | BaseScan Sepolia |
|---|---|---|---|
| VerifierBond v2 | **Verified** | **Verified** | **[Verified](https://sepolia.basescan.org/address/0xDB7f0A02F3EC8C1E8dc5f0701c0808996BFa0F06#code)** |
| JobEscrow v2 | **Verified** | **Verified** | **[Verified](https://sepolia.basescan.org/address/0x4dbaAEF24E015ec06a437912d1d90145837E9fFC#code)** |
| TimelockController | **Verified** | **Verified** | **[Verified](https://sepolia.basescan.org/address/0x7De9EbdF6D3dC2c0D5D1945FB1DEd3aE37FD628D#code)** |

Sources for VerifierBond, JobEscrow and TimelockController are **exact-match verified** on Sourcify, Blockscout, and BaseScan Sepolia.

Governance state (read on-chain 2026-12-02): `pauser() = Safe` on both; `paused() = false`; `pendingOwner() = Timelock` on both (Ownable2Step);
Timelock roles: Safe = PROPOSER / EXECUTOR / CANCELLER, no external admin, deployer holds no role. `acceptOwnership()` ×2 is scheduled through the
timelock by the Safe and becomes executable **Fri Dec 4 2026, 9:14:57 AM EST**; until then the deployer remains `owner()`.
Details and tx hashes: `reports/GOVERNANCE_HANDOFF_RUNBOOK.md` §7.

## 3. Test summary

**171 / 171 Foundry tests pass, 0 failed, 0 skipped** (9 suites: AuditRegression 23, DeploySepolia 4, GovernanceHandoff fork-redeploy 28,
fork 14, local 28, JobEscrow 38, ShadowFuzz 9, ShadowInvariant 1 suite / 4 invariants, VerifierBond 26). Full table: `reports/foundry_test_summary.txt`.
Plus 48/48 live read-only governance checks and 39/39 post-acceptance checks on a Base Sepolia fork.

## 4. Static analysis summary

Slither (102 detectors) + `forge lint`; solc emitted 0 compiler warnings. After triage: **High 0 · Medium 0** (6 raw, all false-positive/intended) ·
**Low 2 actionable** (SA-L1 unchecked `uint128`/`uint64` narrowing → add `SafeCast`; SA-L2 zero-address role disabling by design) + 19 acknowledged ·
**Info 12**. See `reports/static_analysis_report.md`, raw output `reports/slither_raw.json`, `reports/forge_lint_src.txt`; storage layouts `reports/storage_layout.json`.

## 5. Threat model

| Actor / asset | Threats | Controls | Ask the auditor to focus on |
|---|---|---|---|
| Verifier nodes (bonded stake) | Lazy/copy answers, collusion, griefing via non-reveal | Commit binds `chainid, escrow, jobId, msg.sender`; mismatch 10 % / no-reveal 15 % / canary 25 % slashes; no-reveal ≥ mismatch | Majority/tie logic (even committees), slash math, unbonding-while-seated |
| Job coordinator (only job creator) | Seat colluding nodes, bogus canaries, fee games | Coordinator-only `createJob`, window bounds, protocol keeps ≥ 30 % on slashed jobs | Residual H-1 (compromised coordinator), canary indistinguishability (H-2) |
| Canary operator | Inventing answers after reveals | Canary must open a pre-committed `keccak(chainid, escrow, expectedHash, salt)` | Settlement-window race with permissionless `finalizeJob` |
| Owner (→ 48 h Timelock via Safe) | Malicious parameter/role changes, rug of treasury/auditPool | 48 h delay, Safe 2-of-3 (mainnet ≥ 3-of-5), Ownable2Step | `renounceOwnership` not overridden (I-2); role rotation stranding credits (L-4/L-5) |
| Pauser (Safe, instant) | Griefing by pausing | Pause only blocks new stakes / new jobs; unstake, withdraw, claims always work; only owner can unpause | Confirm no path where pause traps funds |
| Tokens (bond / payment) | Fee-on-transfer, rebasing, blacklist, pre-token migration (H-3) | Exact balance-delta checks, claim-to escape hatches | Behaviour with blacklisting USDC; GHOST77 graduation gate |
| Accounting | Stranded/phantom funds, double finalize | Invariants: escrow USDC fully accounted, bond tokens fully accounted, openJobs == open seats | Rounding dust paths, reentrancy via tokens |
| Liveness | Nobody finalizes (L-6), coordinator crash mid-job (OPS-1) | Permissionless `finalizeJob`, independent `shadow-keeper` | Keeper incentive design |

## 6. Mainnet readiness gates (all required, none met yet except where ticked)

- [x] Safe + 48 h timelock + Safe-held fast `pauser` rehearsed live on Base Sepolia (ownership acceptance executes after the 48 h ETA).
- [x] Sources verified on Sourcify, Blockscout, and BaseScan Sepolia (see §2).
- [ ] **H-3:** `$GHOST77` graduated on Base, liquidity migrated and final token re-reviewed (or bond USDC only).
- [ ] **Independent external audit** of this package with all High/Medium fixed and re-reviewed; report published.
- [ ] SA-L1 / L-3 `SafeCast`, I-2 `renounceOwnership` override, I-3, L-2 odd committees, L-6 keeper incentive.
- [ ] Mainnet Safe ≥ 3-of-5 on independent hardware wallets; treasury / auditPool / coordinator / canary roles moved off any EOA.
- [ ] Bug bounty, monitoring/alerts, first-30-day caps, legal/terms review (see `reports/MAINNET_READINESS_AUDIT.md` §5).

## 7. Package contents

This repository: <https://github.com/mxouiyavong-sys/shadow-verification-audit-package>

External verifier kit (read-only CLI, out of scope here): <https://github.com/mxouiyavong-sys/shadow-verification-verifier-kit>

```
LICENSE      copyright and review-only terms (© 2026 M.X.)
contracts/   frozen v2 sources + script/DeploySepolia.s.sol + SHA256SUMS.txt
reports/     foundry_test_summary.txt, static_analysis_report.md, slither_raw.json, forge_lint_src.txt,
             storage_layout.json, MAINNET_READINESS_AUDIT.md, GOVERNANCE_HANDOFF_RUNBOOK.md
```

Agent GhOsT77™ and Agent GhOsT77 Shadow Verification™ are trademarks of M.X. · © 2026 M.X.
