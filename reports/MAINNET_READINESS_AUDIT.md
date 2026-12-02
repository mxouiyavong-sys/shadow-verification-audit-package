# Agent GhOsT77 Shadow Verification™ — Mainnet Readiness Audit & Graduation Gate

© 2026 M.X. — Built by M.X. & the Agent GhOsT77 Team.
Status date: 2026-12-02 (US Eastern). Scope: `VerifierBond`, `JobEscrow` (Solidity 0.8.24, OZ 5, Foundry).
This is an internal readiness review, **not** an independent audit or a safety certification.

**Verdict: NOT READY for Base mainnet.** Testnet is green. Mainnet stays gated on the H-3 graduation gate, the
multisig/timelock migration, and an independent audit (see §5).

## Phase 5 update — 2026-12-02 (US Eastern)

**Verdict unchanged: NOT READY for Base mainnet.** Testnet governance handoff is live; mainnet stays gated on H-3, the independent audit, and the open Low/Info fixes.

- **Tests:** 171 / 171 Foundry tests pass (99 core + 72 governance/pauser), 0 failed.
- **Static analysis (Slither + forge lint):** 0 High, 0 true Medium (6 raw, all triaged), 2 actionable Low (SA-L1 = L-3 SafeCast, SA-L2 zero-address by design) — see `static_analysis_report.md`.
- **Source verification (5A):** v2 `VerifierBond`, `JobEscrow` and the `TimelockController` are exact-match verified on Sourcify, Blockscout, and BaseScan Sepolia. BaseScan source pages: [VerifierBond](https://sepolia.basescan.org/address/0xDB7f0A02F3EC8C1E8dc5f0701c0808996BFa0F06#code), [JobEscrow](https://sepolia.basescan.org/address/0x4dbaAEF24E015ec06a437912d1d90145837E9fFC#code), [TimelockController](https://sepolia.basescan.org/address/0x7De9EbdF6D3dC2c0D5D1945FB1DEd3aE37FD628D#code).
- **HDR-1:** ✅ closed — source headers read `Copyright (c) 2026 M.X.`.
- **Live Safe + Timelock (5B, Base Sepolia v2):**
  - Safe (canonical v1.4.1, 2-of-3 testnet signers): [`0xDa9fc0adF57B913dCBAEcc18BBf97850A8DB7Fd6`](https://sepolia.basescan.org/address/0xDa9fc0adF57B913dCBAEcc18BBf97850A8DB7Fd6)
  - TimelockController (minDelay 172800 s = 48 h, proposer/executor/canceller = Safe, admin = none): [`0x7De9EbdF6D3dC2c0D5D1945FB1DEd3aE37FD628D`](https://sepolia.basescan.org/address/0x7De9EbdF6D3dC2c0D5D1945FB1DEd3aE37FD628D)
  - `pauser()` = Safe on both contracts ✅ (instant `pause()` / `pauseNewJobs()` proven by `eth_call`).
  - `pendingOwner()` = Timelock on both (Ownable2Step). The Safe scheduled `acceptOwnership()` ×2 through the timelock; executable after **Fri Dec 4 2026, 9:14:57 AM EST**. Until then the deployer EOA is still `owner()` — **residual:** during this window the deployer could still re-point or renounce ownership. After execution, all owner calls require Safe → 48 h timelock.
  - 48/48 live read-only checks pass, plus 39/39 final-state checks on a Base Sepolia fork after a 48 h warp.

Checklist §4 progress (testnet rehearsal of the mainnet procedure):
- [x] Safe deployed and verified on-chain (`eth_getCode` ≠ 0x) — testnet uses 2-of-3; **mainnet must be ≥ 3-of-5 on independent hardware wallets**.
- [x] TimelockController ≥ 48 h, proposer = executor = Safe, no external admin.
- [~] `owner` → Timelock via `transferOwnership` → `acceptOwnership` (scheduled; executes after the 48 h delay).
- [x] Fast path: Safe holds `pauser` on both contracts; `unpause` / `setPauser` remain owner (timelock) only.
- [ ] `treasury`, `auditPool`, `jobCoordinator`, `canaryOperator` still the testnet deployer — rotate via timelock before mainnet.
- [ ] I-2 `renounceOwnership` override, L-3 `SafeCast`, independent audit.

| Handoff tx (Base Sepolia) | Link |
|---|---|
| deploy Safe 2-of-3 (canonical v1.4.1 SafeProxy) | [`0x69b55adf…`](https://sepolia.basescan.org/tx/0x69b55adf5e821446ea80a05afb1a6c0d08297c02852db4288b03e3788d849ca7) |
| deploy TimelockController (minDelay 172800) | [`0x3f60bb9d…`](https://sepolia.basescan.org/tx/0x3f60bb9dcc74b0326cdee41df165f85f99c75a643c96b3845e9ea20361ab41d9) |
| VerifierBond.setPauser(safe) | [`0x22b776e7…`](https://sepolia.basescan.org/tx/0x22b776e7ab3c0e44d54cb15c1af4750ded7858799dd6af03c5e7d3cda5f23c8e) |
| VerifierBond.transferOwnership(timelock) | [`0x508ecb28…`](https://sepolia.basescan.org/tx/0x508ecb28f9c526060790b157f819a4674fba20da23f4ca4aa36e350cc8861bf9) |
| JobEscrow.setPauser(safe) | [`0xee2fba18…`](https://sepolia.basescan.org/tx/0xee2fba18420ea20e3787315a5dfb69c639af51118858f2cb9635325a390ffd49) |
| JobEscrow.transferOwnership(timelock) | [`0x0926cfc5…`](https://sepolia.basescan.org/tx/0x0926cfc5c0feed78219d28662fe7e600ac28c1495892ec8d734a0b21916e194c) |
| Safe(2/3) -> Timelock.scheduleBatch(acceptOwnership x2, 48h) | [`0x6873014e…`](https://sepolia.basescan.org/tx/0x6873014e06fd62acd172dbd9174fb473e44239e9ca936e57b9b9eca69dd2c685) |

---

## 1. Test results (Foundry `forge test --fuzz-runs 128`)

| Suite | Tests | Result |
|---|---|---|
| `JobEscrow.t.sol` | 37 | pass |
| `VerifierBond.t.sol` | 25 | pass |
| `AuditRegression.t.sol` (C-1…M-5, L-1 PoCs) | 23 | pass |
| `DeploySepolia.t.sol` | 4 | pass |
| **NEW** `ShadowInvariants.t.sol` — `ShadowFuzzTest` (stateless fuzz, 128 runs each) | 9 | pass |
| **NEW** `ShadowInvariants.t.sol` — `ShadowInvariantTest` (4 invariants, 32 runs × depth 60 = 1,920 calls, 0 reverts) | 1 suite / 4 invariants | pass |
| **Total** | **99 tests, 0 failed** (89 existing + 10 new) | ✅ |

New fuzz properties:
- `testFuzz_commitHashIsDomainSeparatedPacked` — commit = `keccak256(abi.encodePacked(chainid, escrow, jobId, node, resultHash, salt))`, 168 bytes (matches the Python verifier kit and the live Job #2 `commitOf` vector).
- `testFuzz_wrongRevealAlwaysReverts` — any wrong result or salt → `BadReveal`; another member can't open someone else's commitment (`NotCommitted`); double reveal → `AlreadyRevealed`.
- `testFuzz_lateCommitAndLateRevealRevert`, `testFuzz_earlyRevealReverts`, `testFuzz_finalizeTooEarlyReverts` — window edges hold.
- `testFuzz_doubleCommitReverts` — `AlreadyCommitted`.
- `testFuzz_unauthorizedCreateAndCanaryFinalize` — arbitrary callers can't create jobs or settle canaries; even the operator can't slash a normal job with a bogus opening (H-1).
- `testFuzz_settlementConservesFeeAndBond` — every honest/wrong/silent/absent pattern on 3- and 4-seat committees: the fee is conserved exactly, the protocol keeps ≥ 30% whenever the client isn't fully refunded, bond tokens never leave the vault on settlement, every seat unlocks, and the job can't be finalized twice.
- `testFuzz_unbondBlockedWhileSeated` — `HasOpenJobs` while seated; full exit after settlement.

Invariants (random create / commit / reveal / warp / finalize / claim / stake / unstake / withdraw sequences):
1. `escrowUsdcFullyAccounted` — escrow tUSDC == unclaimed credits + open-job fees, and fees created == owed + open + claimed (no stranded or phantom funds).
2. `bondTokensFullyAccounted` — vault tokens == Σ(active + unbonding) + unclaimed slash proceeds.
3. `openJobsMatchesOpenSeats` — `openJobs[node]` always equals the node's open committee seats, so finalized jobs never strand a lock.
4. `nextJobIdMonotonic`.

Reentrancy and fee-on-transfer tokens: existing tests (`test_reentrancyDuringClaimIsBlockedAndPaidOnce`, `test_reentrancyIntoCreateAndFinalizeIsBlocked`, `test_rejectsFeeOnTransferPaymentToken`, the `stake()` exact-delta check) still pass. Both contracts use `nonReentrant` + CEI and exact balance-delta checks. Rebasing tokens and tokens with blacklists or owner hooks are still **out of scope**: don't use them as bond or payment tokens (M-4).

## 2. Base Sepolia live state (Job #1 cleanup)

- **Root cause of the two earlier FAIL checks:** the first live run was interrupted after all 3 verifiers *committed* on Job #1 but before anyone *revealed*. Job #1 stayed `Open`, kept 1.00 tUSDC in escrow, and held `openJobs = 1` on every verifier. Run #2 then used Job #2 and passed all its own on-chain checks.
- **Settled 2026-12-02 (US Eastern), testnet ETH only** (2.1e-6 testnet ETH total):
  - `finalizeJob(1)`, permissionless, after `revealDeadline + FINALIZE_DELAY`: [`0xeaab809e…feb86`](https://sepolia.basescan.org/tx/0xeaab809eea313650783837b295499d5a98fbcbf8ed7013967c1389bcf88feb86). This is the by-design no-reveal outcome: all 3 silent verifiers were slashed 15% (900 tGHOST77 total, to treasury), the client got a 70% refund, and treasury/audit kept 30%.
  - Testnet treasury `claimRewards`: [`0x3a7bb35f…c4008`](https://sepolia.basescan.org/tx/0x3a7bb35fd906722ccc12a221f81ef4f7d5b61ff0ce4255319a1b46e012cc4008).
  - `claimSlashProceeds`: [`0x979207f4…b0d6c`](https://sepolia.basescan.org/tx/0x979207f437e230e5b83f156c2b4d41be71899cd99225fb6259bcdaeaeddb0d6c).
- **Post-cleanup on-chain checks → PASS (7/7).** Jobs 1–2 are Finalized, `openJobs` is 0 for every verifier, escrow tUSDC is 0 and fully accounted, the bond vault is fully accounted (5,100 tGHOST77 == Σ bonds), contracts are healthy and wired, and the known proof tx succeeded.

## 3. Findings & mitigations

| ID | Severity | Status | Notes / mainnet requirement |
|---|---|---|---|
| C-1 | Critical | Fixed | Coordinator-only `createJob`; min/max windows. Coordinator must be a Safe (see §4). |
| H-1 | High | Fixed | Canary commitment must be opened. Residual: a compromised coordinator can create bogus canaries → separate role keys. |
| H-2 | High | Fixed | Canaries indistinguishable on-chain. |
| **H-3** | **High** | **Gated** | **`$GHOST77` on Base (`0xC434…Ec8A`) is still an ungraduated Virtuals pre-token.** A graduation/`unwrap` migration could burn or strand balances held by `VerifierBond`. **Mainnet bonding MUST remain disabled until graduation and liquidity migration are complete and the final token contract is re-reviewed** (owner powers, blacklist, tax, pausability). Until then mainnet can only bond USDC, or not launch at all. |
| M-1…M-3, M-5, L-1 | Med/Low | Fixed | Regression-tested. |
| M-4 | Medium | Mitigated | Token-owner powers (blacklist/tax/pause) can break the bond → only plain ERC-20s; re-review the final graduated token. |
| L-2 | Low | Open | Even committees can tie (no quorum → refund). Use odd committee sizes (3/5/7) in the coordinator. |
| L-3 | Low | Open | Unchecked `uint128`/`uint64` narrowing. Add `SafeCast` before mainnet. |
| L-4/L-5 | Low | Open | Role changes can strand credits or open canaries. Runbook: drain, then change, with no open canaries. |
| **L-6** | Low → **operational** | **Observed on testnet** | Nobody is paid to call `finalizeJob`. Job #1 sat open for ~2 h after the runner crashed. Add a keeper (cron) that finalizes every job after `openAt`, and/or a keeper tip. |
| **OPS-1 (new)** | Medium (operational) | Open | **A coordinator/runner crash between commit and reveal gets honest verifiers slashed 15% for non-reveal** (Job #1). Each verifier must reveal from its **own independent process** (verifier kit + local reveal secret) and not rely on the coordinator. Add reveal-deadline alerts. |
| I-1…I-6 | Info | Open | Notably I-2: override `renounceOwnership()` to revert. I-3: assert `setEscrow` wiring in the deploy script. |
| HDR-1 (new) | Info | Closed | Contract source headers read `Copyright (c) 2026 M.X.`. |

## 4. Multisig / timelock ownership checklist (before ANY mainnet deploy)

On testnet, the deployer EOA `0x3DC5…8AD2` holds **every** role: `owner` (both contracts), `jobCoordinator`, `treasury`, `auditPool`, and `canaryOperator` (unset). That's fine for Sepolia but never for mainnet.

- [ ] Create a Base **Safe** with ≥ 3-of-5 signers on independent hardware wallets (no shared seed, no box/VPS-held keys).
- [ ] Deploy an OpenZeppelin `TimelockController` with a ≥ 48 h delay. Proposer = Safe; executor = Safe (or open); admin renounced.
- [ ] `owner` (both contracts) → Timelock, using `transferOwnership` → `acceptOwnership` (Ownable2Step) through the Safe.
- [ ] `treasury` → a dedicated treasury Safe; `auditPool` → a separate audit/bounty Safe (`setTreasury`, `setAuditPool`, `VerifierBond.setTreasury`). Drain old balances first (L-4).
- [ ] `jobCoordinator` → a service wallet with a rate-limited, low-balance hot key, OR a coordinator Safe/module. It can be replaced instantly by the owner in an emergency (`setJobCoordinator(0)` disables job creation).
- [ ] `canaryOperator` → a separate key that is never the coordinator. Rotate only with no open canaries (L-5).
- [ ] Verify on-chain that each role address is the intended contract (`eth_getCode` ≠ 0x for Safes/Timelock) and that no EOA keeps any role.
- [ ] Keep emergency actions (`pauseNewJobs`, `pause`) available to the Safe directly (fast path), and route all parameter/role changes through the Timelock.
- [ ] Override `renounceOwnership` to revert (I-2), re-audit, then redeploy. Never reuse the testnet deployer key.

## 5. Pre-launch security gate (all must be ✅)

- [ ] **H-3 graduation gate:** `$GHOST77` graduated, liquidity migrated, final token re-reviewed (or launch bonds in USDC only).
- [ ] **Independent external audit** of `VerifierBond` + `JobEscrow` + deploy script, with all High/Medium fixed and re-reviewed. Publish the report.
- [ ] L-3 `SafeCast`, I-2, I-3 and L-6 keeper fixed. Odd committee sizes enforced in the coordinator (L-2).
- [ ] **Bug bounty** live before TVL (e.g. Immunefi or self-hosted). Scope: `VerifierBond`, `JobEscrow`, coordinator logic, L1 canonicalizer determinism, and the verifier kit's commit derivation. Out of scope: testnet mocks, third-party tokens, frontends, social engineering. Rewards scale with funds at risk, paid from the audit-pool Safe.
- [ ] **Emergency pause runbook** (rehearsed on Sepolia): (1) Safe calls `JobEscrow.pauseNewJobs()` + `VerifierBond.pause()`. (2) Announce the incident. (3) Wait ≤ 24 h + `FINALIZE_DELAY` for open jobs; keeper finalizes. (4) Verifiers `requestUnstake` → `withdraw` after cooldown and claim proceeds. (5) Root-cause, fix, redeploy a fresh pair, migrate. Withdrawals and claims are never pausable by design.
- [ ] **Monitoring/alerts:** `JobCreated`/`JobFinalized` lag (job past `openAt` but not finalized → page), unexpected `NodeSlashed` rate, role-change events (`OwnershipTransferStarted`, `*Set`), `Paused`, escrow/bond balance-vs-accounting drift (the same checks as `verify_sepolia_clean.py`), and RPC health. Read-only checks: `shadow-verify status`.
- [ ] Mainnet caps for the first 30 days: max fee per job, max total bonded, odd committee sizes only, and a canary rate cap.
- [ ] Legal/terms review of the bond and slashing disclosures. Testnet-only marketing until all of the above are done.

## 6. Artifacts

- Foundry test summary (171/171) and invariant coverage: `foundry_test_summary.txt` in this folder.
- Static analysis triage: `static_analysis_report.md`, `slither_raw.json`, `forge_lint_src.txt`, `storage_layout.json`.
- Governance handoff runbook (live Base Sepolia txs): `GOVERNANCE_HANDOFF_RUNBOOK.md`.
- External verifier kit (commit vector + read-only status): <https://github.com/mxouiyavong-sys/shadow-verification-verifier-kit>

Agent GhOsT77™ and Agent GhOsT77 Shadow Verification™ are trademarks of M.X. · © 2026 M.X.
