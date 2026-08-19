# Backdoor — Security Audit and Complete Solution

## Executive summary

The Wallet Registry rewards each listed beneficiary after they create a Safe through its trusted factory. Although it validates the resulting Safe's singleton, owner count, threshold, and fallback handler, it accepts the Safe `setup` initializer without restricting its optional `to` and `data` fields. Safe executes those fields as a `delegatecall` during setup, before the registry transfers the 10 DVT reward.

My exploit creates a Safe for every beneficiary and points setup-time delegation at a helper contract. The helper executes in the newly created Safe's storage context and approves the attacker to spend DVT. The registry sees a seemingly valid one-owner Safe and transfers its reward; the attacker immediately pulls that reward to recovery. The loop runs inside the attack contract constructor, so the player needs only one transaction to drain all 40 DVT.

## Assessment details

| Field | Value |
| --- | --- |
| Challenge | Backdoor |
| Solidity | `0.8.25` |
| Framework | Foundry |
| Assets at risk | 40 DVT |
| Exploit transactions | 1 |
| Overall severity | Critical |

## Scope

### Vulnerable implementation

- [`WalletRegistry.sol`](../../src/backdoor/WalletRegistry.sol)
- [`Backdoor.t.sol`](../../test/backdoor/Backdoor.t.sol) — complete exploit

### Remediation

- [`WalletRegistry.sol`](<../../src/backdoor - fixed/WalletRegistry.sol>) — standard-Safe-only registration
- [`BackdoorFixed.t.sol`](../../test/backdoor/BackdoorFixed.t.sol) — remediation regression suite

## Finding

### BD-01 — Unrestricted Safe setup delegatecall creates a token-approval backdoor

**Severity:** Critical  
**Impact:** Complete loss of all registry rewards

Safe's setup API intentionally offers an extensibility hook:

```solidity
function setup(address[] calldata owners, uint256 threshold, address to, bytes calldata data, ...) external;
```

When `to` is nonzero, Safe invokes `data` through `delegatecall`. The call runs with the proxy wallet as `address(this)`, so helper code can approve DVT from that wallet, alter Safe state, or perform other privileged setup-time actions. The registry only checked that the initializer began with the `Safe.setup` selector; it never inspected `to` or `data`.

The later validation is insufficient. A Safe can retain exactly one beneficiary owner, threshold one, and no fallback handler while having already given the attacker an ERC-20 allowance during setup.

## Complete exploit

The attacker-controlled setup helper is deliberately small:

```solidity
function approveAttacker(address token, address spender) external {
    IERC20(token).approve(spender, type(uint256).max);
}
```

The exploit supplies that contract as the `to` value in `Safe.setup`. Because the function runs by delegatecall, the approval is made by the newly created Safe wallet. After the registry callback awards the wallet 10 DVT, the attack contract uses the new allowance:

```solidity
address wallet = address(factory.createProxyWithCallback(address(singleton), initializer, nonce, registry));
token.transferFrom(wallet, recovery, 10e18);
```

Repeating this for Alice, Bob, Charlie, and David inside the constructor drains the entire registry in the player's single deployment transaction. The full proof of concept is in [`Backdoor.t.sol`](../../test/backdoor/Backdoor.t.sol).

## Attack state transition

| Stage | Safe owner/threshold | Safe DVT allowance to attacker | Registry DVT |
| --- | --- | ---: | ---: |
| Before setup | Not deployed | N/A | 40 DVT |
| After malicious setup | Beneficiary / 1 | Unlimited | 40 DVT |
| After registry callback | Beneficiary / 1 | Unlimited | 30 DVT per wallet reward |
| After `transferFrom` | Beneficiary / 1 | Consumed against reward | 0 DVT after four wallets |

## Remediation design

The registry is intended to reward a narrowly defined standard Safe, not to provide a general Safe bootstrap service. The hardened callback decodes the setup arguments and rejects any setup target or setup data:

```solidity
(address setupTarget, bytes memory setupData) = _getSetupModuleCall(initializer);
if (setupTarget != address(0) || setupData.length != 0) {
    revert InvalidSetupDelegateCall(setupTarget);
}
```

Checking `to == address(0)` is the essential control: it removes Safe's setup-time delegatecall capability. Requiring empty data as well makes the expected configuration explicit and prevents future code changes from accidentally assigning meaning to opaque payloads. The existing checks for Safe implementation, single beneficiary owner, threshold, and fallback handler remain in place.

If a production registry must support customized Safe setup, an allowlist of reviewed setup modules plus narrowly validated calldata would be required. It should never reward a wallet merely because its final owner and threshold happen to look valid after arbitrary initialization code has executed.

## Verification

Run the original exploit:

```bash
forge test --match-path 'test/backdoor/Backdoor.t.sol' -vv
```

Run the hardened regression suite:

```bash
forge test --match-path 'test/backdoor/BackdoorFixed.t.sol' -vv
```

The fixed suite verifies a standard Safe remains eligible for registration, the original delegatecall approval payload reverts, and nonempty setup data is rejected even with a zero target.

## Conclusion

Post-initialization state checks cannot undo authority granted during initialization. For this registry, disallowing `Safe.setup` delegation is the simplest and strongest fix: wallets can still be created and rewarded as intended, but no untrusted code executes with the wallet's authority before the reward transfer.

[← Back to the challenge index](../../README.md)
