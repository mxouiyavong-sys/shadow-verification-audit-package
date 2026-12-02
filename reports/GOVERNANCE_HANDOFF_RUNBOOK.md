# Agent GhOsT77 Shadow Verification™ — Safe + Timelock Governance Handoff Runbook

© 2026 M.X. — Built by M.X. & the Agent GhOsT77 Team.
Status date: 2026-12-02 (US Eastern). Phase 4C. Scope: `VerifierBond`, `JobEscrow` on **Base Sepolia (84532)**.
Rehearsed in Foundry against a **fork of the live deployment** (pinned block 66,466,000), on a fresh local
deployment, and on a fresh **redeploy of the updated pair on the fork**. Nothing was broadcast; $0 spent. This is an
internal rehearsal, not an external audit.

**Revision 2 (GOV-1 resolved):** `VerifierBond` and `JobEscrow` now have a pause-only `pauser` (guardian) role, held
directly by the governance Safe. **Revision 3 (2026-12-02, US Eastern):** the pauser-enabled pair is live on Base
Sepolia as **v2**. Instant pauser pause + owner-only unpause, and a full job cycle (create → commit → reveal →
finalize), were verified on-chain (`openJobs = 0`, `0` tUSDC stuck in escrow). `$0` mainnet spend.

Live v2 addresses (reuse existing mock tokens):
- VerifierBond: `0xDB7f0A02F3EC8C1E8dc5f0701c0808996BFa0F06` (deploy tx `0x856dc681…029e03`)
- JobEscrow: `0x4dbaAEF24E015ec06a437912d1d90145837E9fFC` (deploy tx `0xc18be5bf…c1e287`)
- `setEscrow` tx: `0xc2e0ada5…50c345`
- Testnet `pauser` EOA (not the governance Safe yet): `0xE47da56e63C5c5B3030Ada5F22DaDE1740F02175`
- v2 Job #1 `finalizeJob`: `0x6e972d8d4c9fc767c49f9ef862346c9a2a21577e2bcdb97e7a40c9d23d65d2e3`
- Superseded v1 (pre-pauser, history only): VerifierBond `0x03Ea22FD26851Cb35e617ef301172C84773E6603`, JobEscrow `0xfaA019d593e7bff2F4caeFCa48aDdE726Af4c711`.

Everything below marked **[pauser]** applies to this live v2 pair. The Safe + 48 h timelock handoff was executed
live on 2026-12-02; `pauser` is now the governance Safe. See §7 for addresses, verification links, and the pending
`acceptOwnership` ETA.

---

## 1. Role map (verified on the Base Sepolia fork)

| Contract | Privileged surface | Gate | Live holder today | Target holder |
|---|---|---|---|---|
| VerifierBond | `setEscrow` (one-time, already set), `setTreasury`, `pause`, `unpause`, `transferOwnership`, `renounceOwnership` | `onlyOwner` (Ownable2Step) | deployer EOA `0x3DC5…8AD2` | **TimelockController** (48 h) |
| VerifierBond | `lockJob`, `unlockJob`, `slash` | `onlyEscrow` | JobEscrow (immutable after `setEscrow`) | unchanged |
| VerifierBond | slash-dust recipient `treasury` | value | deployer EOA | **Treasury Safe** |
| JobEscrow | `setTreasury`, `setAuditPool`, `setCanaryOperator`, `setJobCoordinator`, `pauseNewJobs`, `unpauseNewJobs`, `transferOwnership`, `renounceOwnership` | `onlyOwner` (Ownable2Step) | deployer EOA | **TimelockController** (48 h) |
| JobEscrow | `createJob` | `jobCoordinator` | deployer EOA | low-balance **coordinator service wallet** (or coordinator Safe) |
| JobEscrow | `finalizeCanary` | `canaryOperator` | **deployer EOA** (the readiness audit listed it as unset; the fork shows it is set to the deployer) | separate **canary-operator key**, never the coordinator |
| JobEscrow | fee recipients `treasury` / `auditPool` | value | deployer EOA | **Treasury Safe** / **Audit-pool Safe** |
| JobEscrow | `finalizeJob`, `claimRewards*` | permissionless | anyone / Phase 4B keeper | unchanged |
| TimelockController | `schedule*`, `execute*`, `cancel` | PROPOSER / EXECUTOR / CANCELLER | — | **Governance Safe** only |
| TimelockController | `updateDelay`, role admin | self only (`DEFAULT_ADMIN_ROLE` = timelock itself) | — | admin **renounced** (`admin = address(0)` at deploy) |

**[pauser] New role, both contracts:**

| Contract | Function | Gate |
|---|---|---|
| VerifierBond | `pause()` | `pauser` **or** `owner` (instant for the pauser; the timelock keeps the 48 h owner path) |
| VerifierBond | `unpause()`, `setPauser(address)` | `onlyOwner` (48 h timelock) |
| JobEscrow | `pauseNewJobs()` | `pauser` **or** `owner` |
| JobEscrow | `unpauseNewJobs()`, `setPauser(address)` | `onlyOwner` (48 h timelock) |

- `pauser` starts as `address(0)` (constructors are unchanged) and is set with `setPauser`. `setPauser(address(0))` revokes it.
- The pauser can do nothing else: no unpause, no `setPauser`, no role or parameter changes, no ownership calls.
- The pauser cannot grief for longer than 48 h: only the timelock can unpause. Withdrawals, claims, and unstaking are never pausable.
- Events: `PauserSet(previousPauser, newPauser)`. Errors: `NotPauserOrOwner()` (VerifierBond and JobEscrow).
- The pre-GOV-1 live pair has no pauser; there `pause()` is owner-only (48 h under the timelock).

## 2. What the rehearsal proved (`GovernanceHandoff.t.sol`, 70 tests: 14 live-fork + 28 local + 28 redeploy-on-fork)

The 14 live-fork tests cover the existing (pre-GOV-1) deployment. The 13 shared handoff tests plus the 15 **[pauser]**
tests run on both fresh-pair suites (local and redeployed on the Base Sepolia fork).

1. **Configuration.** The timelock has `minDelay = 172800` (48 h). The Safe holds PROPOSER, EXECUTOR, and CANCELLER. Nobody holds `DEFAULT_ADMIN_ROLE` except the timelock itself: not the deployer, not the Safe, not `address(0)`. Execution is not open, and signer EOAs hold no role.
2. **Handoff.** The deployer calls `transferOwnership(timelock)` on both contracts, but stays owner until the timelock accepts (two-step). The Safe 2-of-3 then calls `scheduleBatch([bond, escrow].acceptOwnership())`. Executing at 48 h − 1 s reverts with `TimelockUnexpectedOperationState`; at 48 h + 1 s it succeeds. After that, `owner() == timelock` and `pendingOwner() == 0`.
3. **The old deployer is rejected everywhere.** After the handoff, the deployer reverts with `OwnableUnauthorizedAccount` on all 16 owner paths (the 14 setters/pausers/ownership calls plus `acceptOwnership` ×2). It also gets `NotJobCoordinator` on `createJob`, `NotCanaryOperator` on `finalizeCanary`, `AccessControlUnauthorizedAccount` on timelock `schedule`/`execute`/`cancel`/`grantRole`, and `TimelockUnauthorizedCaller` on `updateDelay`. It also stops receiving protocol revenue.
4. **No bypasses:**
   - A single signer (1-of-3), a duplicate signer, an outsider's signature, or a replayed signature set are all rejected.
   - A signer EOA cannot call the timelock directly.
   - The Safe cannot call `setTreasury` directly (`OwnableUnauthorizedAccount(safe)`).
   - The Safe cannot schedule with less than 48 h (`TimelockInsufficientDelay`).
5. **Real governance change.** A role rotation goes through schedule → wait 48 h → execute: `treasury` and `auditPool` move to separate Safes, `jobCoordinator` to a service wallet, `canaryOperator` to its own key, and `VerifierBond.treasury` to the treasury Safe. Events are emitted.
6. **Cancel.** A scheduled malicious change (coordinator → attacker) is cancelled by the Safe and can never execute.
7. **Emergency pause and unpause through the timelock:**
   - While paused, `createJob` and `stake` revert with `EnforcedPause`.
   - `requestUnstake` and other exits still work, because they are never pausable.
   - After unpausing, jobs work again.
8. **Self-governance.** `updateDelay(72 h)` only works when executed through the timelock.
9. **The protocol still settles after the handoff.** On the live fork:
   - The new coordinator creates job #3 with the 3 real Sepolia verifiers.
   - They commit and reveal, and an arbitrary keeper calls `finalizeJob`.
   - Result: `Finalized`, `openJobs = 0`, and fees credited to the treasury Safe (the deployer gets 0).

**[pauser] Fast-pause proofs (15 tests per fresh-pair suite):**
- The Safe pauses both contracts with zero delay (`block.timestamp` unchanged), by direct call and by 2-of-3 Safe execution. A 1-of-3 attempt is rejected.
- While paused, `createJob` and `stake` revert with `EnforcedPause`. Exits and in-flight jobs still work: `requestUnstake`, commit, reveal, and `finalizeJob` leave `openJobs = 0`.
- The pauser, called directly and through Safe execution, is rejected on `unpause`, `unpauseNewJobs`, `setPauser`, `setTreasury`, `setAuditPool`, `setCanaryOperator`, `setJobCoordinator`, `setEscrow`, `transferOwnership`, and `renounceOwnership`, all with `OwnableUnauthorizedAccount(safe)`.
- The old deployer EOA, Safe signer EOAs, the coordinator, a verifier, the canary operator, and a random address all get `NotPauserOrOwner` on `pause()`/`pauseNewJobs()`. The deployer also gets `Ownable` rejections on `setPauser` and `unpause`.
- `unpause` and `setPauser` execute only after the full 48 h through the timelock (48 h − 1 s reverts with `TimelockUnexpectedOperationState`).
- Rotation and revocation: after rotating, the old pauser is rejected and the new one works. After revoking with `address(0)`, nobody but the owner (timelock) can pause.
- The pauser set by the deployer before the handoff survives the ownership transfer.

## 3. Findings from the rehearsal

| ID | Severity | Finding | Action before mainnet |
|---|---|---|---|
| **GOV-1** | ~~Medium~~ **RESOLVED in code (2026-12-02)** | Under an `Ownable`-only timelock the emergency pause was also delayed 48 h. | Fixed: a pause-only `pauser` role (see §1). `unpause`, `setPauser`, and all role or parameter changes stay behind the 48 h timelock. Verified by 15 dedicated tests per suite plus unit tests in `JobEscrow.t.sol` and `VerifierBond.t.sol`. **Done on Base Sepolia v2 (2026-12-02):** pair redeployed and pause drill passed on-chain. **Still to do before mainnet:** include the `pauser` role in the external audit, and set `pauser` to `GOV_SAFE` as part of the handoff. |
| GOV-2 | Low (doc) | Live `canaryOperator` is the deployer EOA, not "unset" as the readiness audit says. | Fix the audit text. Rotate it to a dedicated key (or `address(0)` to disable canaries) as part of the handoff. |
| GOV-3 | Low | `renounceOwnership()` stays callable by the owner (I-2). Through the timelock it would brick governance permanently. | Override it to `revert` before redeploying. Until then, never schedule it. |
| GOV-4 | Info | `VerifierBond.setEscrow` is one-time and already set. The timelock can never re-wire the escrow. | A new escrow means a full pair redeploy and migration (see the readiness audit's emergency runbook). |
| GOV-5 | Info | Role changes can strand credits or open canaries (L-4/L-5). | Drain `claimable[old treasury/auditPool]` and `slashClaimable[old treasury]` first, and make sure no canary job is open, before rotating. |

## 4. Step-by-step handoff (Base Sepolia rehearsal; mainnet uses the same steps with 3-of-5)

Prerequisites:
- Foundry is installed.
- `BASE_SEPOLIA_RPC_URL` is exported.
- Signers use an encrypted Foundry keystore (`--account <name>`) or a hardware wallet (`--ledger`).
- **Never** pass `--private-key` on the command line, and never use a box- or server-held key for mainnet roles.

```bash
export RPC=$BASE_SEPOLIA_RPC_URL
export BOND=0xDB7f0A02F3EC8C1E8dc5f0701c0808996BFa0F06    # v2 (pauser-enabled), deployed 2026-12-02
export ESCROW=0x4dbaAEF24E015ec06a437912d1d90145837E9fFC  # v2 (pauser-enabled)
# superseded v1 (pre-pauser): BOND=0x03Ea22FD26851Cb35e617ef301172C84773E6603 ESCROW=0xfaA019d593e7bff2F4caeFCa48aDdE726Af4c711
```

**Step 0 — Safes.** In Safe{Wallet} (app.safe.global) on Base Sepolia, create:
- `GOV_SAFE`: 2-of-3 for the rehearsal; ≥ 3-of-5 on mainnet, with independent hardware signers.
- `TREASURY_SAFE` and `AUDIT_SAFE`.

Then check that each one is a contract:

```bash
cast code $GOV_SAFE --rpc-url $RPC | head -c 10   # must not be 0x
```

**Step 1 — Deploy the TimelockController (48 h, Safe = proposer + executor + canceller, zero admin).**
```bash
# run from the Foundry project root that vendors OpenZeppelin
forge create lib/openzeppelin-contracts/contracts/governance/TimelockController.sol:TimelockController \
  --rpc-url $RPC --account deployer --broadcast \
  --constructor-args 172800 "[$GOV_SAFE]" "[$GOV_SAFE]" 0x0000000000000000000000000000000000000000
export TIMELOCK=0x...   # from the output
cast call $TIMELOCK "getMinDelay()(uint256)" --rpc-url $RPC                                   # 172800
cast call $TIMELOCK "hasRole(bytes32,address)(bool)" $(cast keccak PROPOSER_ROLE) $GOV_SAFE --rpc-url $RPC  # true
cast call $TIMELOCK "hasRole(bytes32,address)(bool)" 0x$(printf '0%.0s' {1..64}) $GOV_SAFE --rpc-url $RPC   # false (admin)
```

**Step 2 — Rotate operational roles while the deployer is still owner (no 48 h wait).** Drain balances first (GOV-5).
(The `setPauser` calls need the updated pair, which has the **[pauser]** role.)
```bash
cast send $ESCROW "setTreasury(address)"       $TREASURY_SAFE --rpc-url $RPC --account deployer
cast send $ESCROW "setAuditPool(address)"      $AUDIT_SAFE    --rpc-url $RPC --account deployer
cast send $ESCROW "setJobCoordinator(address)" $COORDINATOR   --rpc-url $RPC --account deployer
cast send $ESCROW "setCanaryOperator(address)" $CANARY_OP     --rpc-url $RPC --account deployer   # or 0x0 to disable
cast send $BOND   "setTreasury(address)"       $TREASURY_SAFE --rpc-url $RPC --account deployer
# [pauser] fast-pause guardian = the governance Safe (updated pair only)
cast send $ESCROW "setPauser(address)"         $GOV_SAFE      --rpc-url $RPC --account deployer
cast send $BOND   "setPauser(address)"         $GOV_SAFE      --rpc-url $RPC --account deployer
```

**Step 3 — Start the two-step ownership transfer.**
```bash
cast send $BOND   "transferOwnership(address)" $TIMELOCK --rpc-url $RPC --account deployer
cast send $ESCROW "transferOwnership(address)" $TIMELOCK --rpc-url $RPC --account deployer
cast call $BOND "pendingOwner()(address)" --rpc-url $RPC      # == TIMELOCK (owner is still the deployer)
```

**Step 4 — The Safe schedules the `acceptOwnership` batch.** In Safe{Wallet}, open Transaction Builder and use "custom data" with To = `$TIMELOCK`, value 0, and this calldata:
```bash
SALT=$(cast keccak "ghost77-accept-ownership-v1")
cast calldata "scheduleBatch(address[],uint256[],bytes[],bytes32,bytes32,uint256)" \
  "[$BOND,$ESCROW]" "[0,0]" "[0x79ba5097,0x79ba5097]" 0x0000000000000000000000000000000000000000000000000000000000000000 $SALT 172800
# 0x79ba5097 = acceptOwnership()
OPID=$(cast call $TIMELOCK "hashOperationBatch(address[],uint256[],bytes[],bytes32,bytes32)(bytes32)" \
  "[$BOND,$ESCROW]" "[0,0]" "[0x79ba5097,0x79ba5097]" 0x0000000000000000000000000000000000000000000000000000000000000000 $SALT --rpc-url $RPC)
cast call $TIMELOCK "isOperationPending(bytes32)(bool)" $OPID --rpc-url $RPC   # true after the Safe tx
```
Collect 2-of-3 signatures and execute the Safe tx. Announce the operation id publicly, then monitor `CallScheduled`.

**Step 5 — After 48 h, the Safe executes.**
```bash
cast call $TIMELOCK "isOperationReady(bytes32)(bool)" $OPID --rpc-url $RPC     # true
cast calldata "executeBatch(address[],uint256[],bytes[],bytes32,bytes32)" \
  "[$BOND,$ESCROW]" "[0,0]" "[0x79ba5097,0x79ba5097]" 0x0000000000000000000000000000000000000000000000000000000000000000 $SALT
```
Submit that calldata from the Safe (2-of-3), with To = `$TIMELOCK`.

**Step 6 — Verify on-chain (read-only).**
```bash
cast call $BOND   "owner()(address)" --rpc-url $RPC   # == TIMELOCK
cast call $ESCROW "owner()(address)" --rpc-url $RPC   # == TIMELOCK
cast call $ESCROW "setTreasury(address)" $DEPLOYER --from $DEPLOYER --rpc-url $RPC   # must revert OwnableUnauthorizedAccount
cast call $BOND   "pause()" --from $DEPLOYER --rpc-url $RPC                          # must revert
shadow-keeper status          # Phase 4B: escrow_owner / bond_owner == TIMELOCK, openJobs == 0
```

**[pauser] Emergency pause (instant, no timelock):** the Safe submits two transactions, each with 2-of-3 (3-of-5 on mainnet) signatures.
```bash
cast calldata "pauseNewJobs()"   # To = $ESCROW, from the Safe
cast calldata "pause()"          # To = $BOND,   from the Safe
cast call $ESCROW "paused()(bool)" --rpc-url $RPC   # true
```
**[pauser] Recovery** is deliberately slow: Safe → `schedule(Batch)([ESCROW.unpauseNewJobs, BOND.unpause])` → wait 48 h → `execute(Batch)`. To rotate or revoke the guardian, use the same flow with `setPauser(newOrZero)`.

**Every later change** (roles, pause/unpause, delay) follows the same pattern: Safe → `schedule(Batch)` → wait 48 h → Safe → `execute(Batch)`. Abort anything with `cancel(opId)` from the Safe.

## 5. Reproduce the rehearsal

```bash
# run from the Foundry project root that vendors OpenZeppelin
forge test --match-path test/GovernanceHandoff.t.sol -vv          # 70 tests (14 live-fork + 28 local + 28 redeploy-on-fork)
forge test                                                        # full suite: 171 tests, 0 failed
```
The fork defaults to the public `https://sepolia.base.org`. Set `BASE_SEPOLIA_RPC_URL` to use a private endpoint. Fork state is cached by Foundry after the first run.

## 6. Pre-mainnet verification checklist

- [x] **GOV-1 code fix:** pause-only `pauser` role implemented and tested.
- [x] **GOV-1 Sepolia v2 deploy + pause drill (2026-12-02):** pauser-enabled pair redeployed; instant `pauser` pause and owner-only unpause verified on-chain; live job settled (`openJobs = 0`, escrow `0` tUSDC).
- [x] **GOV-1 Safe + timelock handoff (2026-12-02):** `pauser()` = governance Safe on both contracts; `pendingOwner()` = Timelock; `acceptOwnership()` ×2 is scheduled and becomes executable Fri Dec 4 2026, 9:14:57 AM EST (see §7). Remaining: independent external audit.
- [ ] GOV-3 / I-2: `renounceOwnership` reverts. L-3 `SafeCast` and I-3 deploy-script wiring asserts are fixed.
- [ ] Governance Safe is ≥ 3-of-5 with independent hardware signers (no shared seed, no box/server-held keys). Treasury and audit-pool Safes are separate.
- [ ] Timelock deployed with `minDelay ≥ 172800`, admin `address(0)`, proposer/executor/canceller = governance Safe only. Verified with `hasRole` for the Safe, the deployer, `address(0)`, and each signer.
- [ ] `eth_getCode ≠ 0x` for every Safe and the timelock. **No EOA holds any owner/treasury/auditPool role.** The coordinator is a rate-limited low-balance wallet, and the canary operator is a different key.
- [ ] `owner() == timelock` and `pendingOwner() == 0` on both contracts. The old deployer's privileged calls revert when simulated with `cast call --from`.
- [ ] This rehearsal (`GovernanceHandoff.t.sol`) re-run against a fork of the **final mainnet deployment** before announcing.
- [ ] Monitoring on `OwnershipTransferStarted`, `OwnershipTransferred`, `CallScheduled`, `CallExecuted`, `Cancelled`, `MinDelayChange`, `*Set`, and `Paused`/`Unpaused`. Every scheduled op id is posted publicly within 1 h.
- [ ] Phase 4B keeper running (`shadow-keeper run --role keeper`) with alerting on exit code 2. Verifiers reveal from their own processes (OPS-1).
- [ ] H-3 graduation gate, independent external audit, and bug bounty from the Mainnet Readiness Audit §5 are all ✅. Mainnet stays gated until then.

---
Agent GhOsT77™ and Agent GhOsT77 Shadow Verification™ are trademarks of M.X. · © 2026 M.X.

## 7. Phase 5 — LIVE Base Sepolia v2 handoff (2026-12-02, US Eastern)

| Role | Address |
|---|---|
| VerifierBond v2 (BaseScan **Verified**) | [`0xDB7f0A02F3EC8C1E8dc5f0701c0808996BFa0F06`](https://sepolia.basescan.org/address/0xDB7f0A02F3EC8C1E8dc5f0701c0808996BFa0F06#code) |
| JobEscrow v2 (BaseScan **Verified**) | [`0x4dbaAEF24E015ec06a437912d1d90145837E9fFC`](https://sepolia.basescan.org/address/0x4dbaAEF24E015ec06a437912d1d90145837E9fFC#code) |
| Safe 2-of-3 (canonical v1.4.1 SafeProxy) | [`0xDa9fc0adF57B913dCBAEcc18BBf97850A8DB7Fd6`](https://sepolia.basescan.org/address/0xDa9fc0adF57B913dCBAEcc18BBf97850A8DB7Fd6) |
| TimelockController (48 h, BaseScan **Verified**) | [`0x7De9EbdF6D3dC2c0D5D1945FB1DEd3aE37FD628D`](https://sepolia.basescan.org/address/0x7De9EbdF6D3dC2c0D5D1945FB1DEd3aE37FD628D#code) |
| Safe signers (testnet only) | `0xBc082bb8a6Ac5487A5D2b15cC9d7d6F2CFB8624C`, `0xbD7670b4b93ceB8bd39ceAaf58Afd20CC72061B0`, `0x4013ed0D0b408203422FE3a430e3726A755238C6` |

Steps executed on-chain:
1. `SafeProxyFactory.createProxyWithNonce(singleton v1.4.1, setup(3 owners, threshold 2, fallback handler))`.
2. `forge create TimelockController(172800, [safe], [safe], address(0))`.
3. Deployer: `setPauser(safe)` and `transferOwnership(timelock)` on both contracts (Ownable2Step → `pendingOwner = timelock`).
4. Safe (2 of 3 signatures) → `timelock.scheduleBatch([bond, escrow], [0,0], [acceptOwnership(), acceptOwnership()], 0x0, salt, 172800)`.
   Operation id `0x9ddd6cd83d3332161fad957ac89df3a6cc2b520435f026d5d18817fd64c3a47c`, ready **Fri Dec 4 2026, 9:14:57 AM EST**.
5. **Pending:** after the ETA, the Safe (2-of-3) submits `timelock.executeBatch` for the two `acceptOwnership()` calls. Confirm on-chain that `owner() == timelock` and `pendingOwner() == 0` on both contracts.

No live `pause()` was broadcast (it would leave testnet paused for 48 h); fast-pause and lockout were proven with `eth_call`
(the post-acceptance lockout uses the live bytecode with a storage override `owner = timelock`, `pendingOwner = 0`).
Ownable2Step note for mainnet: ownership is not final until `acceptOwnership` executes through the timelock — monitor
`OwnershipTransferStarted` and keep the deployer key cold until the ETA has passed and `owner() == timelock` is confirmed.

| Tx | Link |
|---|---|
| deploy Safe 2-of-3 (canonical v1.4.1 SafeProxy) | [`0x69b55adf…`](https://sepolia.basescan.org/tx/0x69b55adf5e821446ea80a05afb1a6c0d08297c02852db4288b03e3788d849ca7) |
| deploy TimelockController (minDelay 172800) | [`0x3f60bb9d…`](https://sepolia.basescan.org/tx/0x3f60bb9dcc74b0326cdee41df165f85f99c75a643c96b3845e9ea20361ab41d9) |
| VerifierBond.setPauser(safe) | [`0x22b776e7…`](https://sepolia.basescan.org/tx/0x22b776e7ab3c0e44d54cb15c1af4750ded7858799dd6af03c5e7d3cda5f23c8e) |
| VerifierBond.transferOwnership(timelock) | [`0x508ecb28…`](https://sepolia.basescan.org/tx/0x508ecb28f9c526060790b157f819a4674fba20da23f4ca4aa36e350cc8861bf9) |
| JobEscrow.setPauser(safe) | [`0xee2fba18…`](https://sepolia.basescan.org/tx/0xee2fba18420ea20e3787315a5dfb69c639af51118858f2cb9635325a390ffd49) |
| JobEscrow.transferOwnership(timelock) | [`0x0926cfc5…`](https://sepolia.basescan.org/tx/0x0926cfc5c0feed78219d28662fe7e600ac28c1495892ec8d734a0b21916e194c) |
| Safe(2/3) -> Timelock.scheduleBatch(acceptOwnership x2, 48h) | [`0x6873014e…`](https://sepolia.basescan.org/tx/0x6873014e06fd62acd172dbd9174fb473e44239e9ca936e57b9b9eca69dd2c685) |
