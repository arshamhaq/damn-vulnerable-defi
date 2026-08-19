<p align="center">
  <img src="assets/dvd-solutions-banner.svg" alt="Damn Vulnerable DeFi — five completed security solutions: Naive Receiver, Truster, Side Entrance, Puppet, and Backdoor" width="100%">
</p>

# Damn Vulnerable DeFi — Security Research & Solutions

[![Foundry CI](https://github.com/arshamhaq/damn-vulnerable-defi/actions/workflows/ci.yml/badge.svg)](https://github.com/arshamhaq/damn-vulnerable-defi/actions/workflows/ci.yml)

A focused collection of my solutions to [Damn Vulnerable DeFi](https://damnvulnerabledefi.xyz/), implemented and tested with Foundry. Each solved challenge includes the exploit, a security analysis (full audit), a hardened implementation, and regression tests that demonstrate both the vulnerable behavior and the remediation.

This repository currently publishes the **Naive Receiver**, **Truster**, **Side Entrance**, **Puppet**, and **Backdoor** challenges. Additional challenges will be added as they are completed and documented to the same standard.

> [!IMPORTANT]
> This repository is for security education. Run the code only in local or otherwise authorized environments.

## Challenge index

<pre>
solutions/
├── naive-receiver/
│   └── <a href="solutions/naive-receiver/README.md">README.md — Full audit and solution</a>
├── truster/
│   └── <a href="solutions/truster/README.md">README.md — Full audit and solution</a>
├── side-entrance/
│   └── <a href="solutions/side-entrance/README.md">README.md — Full audit and solution</a>
├── puppet/
│   └── <a href="solutions/puppet/README.md">README.md — Full audit and solution</a>
└── backdoor/
    └── <a href="solutions/backdoor/README.md">README.md — Full audit and solution</a>
</pre>

| Challenge | Vulnerability class | Full write-up |
| --- | --- | --- |
| Naive Receiver | Flash-loan griefing; ERC-2771 context spoofing | [Open full audit →](solutions/naive-receiver/README.md) |
| Truster | Arbitrary external call with lender authority | [Open full audit →](solutions/truster/README.md) |
| Side Entrance | Flash-loan repayment credited as a deposit | [Open full audit →](solutions/side-entrance/README.md) |
| Puppet | AMM spot-price oracle manipulation | [Open full audit →](solutions/puppet/README.md) |
| Backdoor | Unsafe Safe setup delegatecall | [Open full audit →](solutions/backdoor/README.md) |

### Naive Receiver

The receiver accepts any flash loan callback made by its configured pool but does not validate who initiated the loan. Because the pool charges a fixed 1 WETH fee—even for a zero-amount loan—an attacker can initiate ten loans on behalf of the receiver and consume its entire 10 WETH balance. Each fee is credited to the pool's fee receiver, increasing that account's withdrawable deposit from 1,000 WETH to 1,010 WETH.

The second issue appears where ERC-2771-style forwarding meets a self-`delegatecall` multicall. Inner calls retain the trusted forwarder as `msg.sender`, while their final 20 calldata bytes remain attacker-controlled. My solution batches ten zero-value loans, appends the fee receiver's address to a forged `withdraw` subcall, and submits the batch through one correctly signed forwarder request. The pool consequently treats the forged address as the authenticated sender and transfers all 1,010 WETH to recovery. The remediation validates loan initiation inside the receiver and propagates the authenticated outer context through every inner multicall. See the [complete exploit and audit](solutions/naive-receiver/README.md).

### Truster

The pool's flash-loan API accepts both an arbitrary call target and arbitrary calldata, then executes that call with the pool as `msg.sender`. This makes the pool an unprotected arbitrary-call executor. The attacker requests a zero-value loan and directs the pool to call the DVT token's `approve` function, granting the attacker contract permission to spend all 1,000,000 DVT held by the pool.

My solution deploys a helper contract whose constructor triggers the forged approval and immediately calls `transferFrom` to move the full balance to recovery in one transaction. The fixed implementation replaces caller-selected targets with the typed ERC-3156 `onFlashLoan` callback: user data remains available to the borrower, but the pool never executes it. See the [complete exploit and audit](solutions/truster/README.md).

### Side Entrance

The pool accepts repayment by observing only that its ETH balance was restored after a flash loan. Because its public `deposit()` function also restores ETH while crediting the caller's withdrawable balance, a borrower can deposit the borrowed ETH during its callback. The loan passes its balance check, but the borrower now holds an internal claim over the full pool balance.

My solution uses the flash-loan callback to deposit the loan back to the pool, then withdraws the newly created credit and forwards the ETH to recovery. The hardened pool separates repayments from deposits: an active borrower repays through a dedicated `repay()` path that never updates withdrawable balances, while normal deposits are rejected during an active loan. See the [complete exploit and audit](solutions/side-entrance/README.md).

### Puppet

The Puppet lender prices DVT collateral from the immediate reserve ratio of a thin Uniswap V1 market. The attacker sells 1,000 DVT into the pool first, pushing down its DVT/ETH spot price and making the 100,000 DVT lending-pool balance appear cheap enough to borrow with the attacker's ETH. This is an oracle failure: an AMM's current, directly tradable price is not safe collateral input.

The one-transaction requirement makes the approval detail important. The attack contract needs authority to move the player's DVT before the price manipulation, but an ordinary `approve` would be a separate transaction. My solution uses an off-chain EIP-2612 permit signature, then consumes it in the attacker constructor before the swap and borrow. The hardened pool instead relies on a trusted, freshness-checked price-oracle interface, so manipulating a spot market cannot change its collateral requirement. See the [complete exploit and audit](solutions/puppet/README.md).

### Backdoor

The Safe registry validates beneficiary ownership, threshold, and fallback handler before awarding each new wallet 10 DVT, but it permits arbitrary `Safe.setup` delegation. A setup helper can therefore run as the new Safe itself and approve the attacker to transfer DVT. The resulting wallet still passes all of the registry's post-setup checks, then its reward is pulled immediately to recovery.

My solution creates and drains all four beneficiary wallets from one attack-contract deployment. The hardened registry decodes the initializer and accepts only the standard configuration: its setup `to` address must be zero and its setup data must be empty. This intentionally disables initialization-time delegation, which the reward flow does not need. See the [complete exploit and audit](solutions/backdoor/README.md).

## Repository layout

```text
.
├── src/
│   ├── naive-receiver/           # Original vulnerable contracts
│   ├── naive-receiver - fixed/   # Hardened implementation
│   ├── truster/                  # Original vulnerable contract
│   ├── truster - fixed/          # Hardened implementation
│   ├── side-entrance/            # Original vulnerable contract
│   ├── side-entrance - fixed/    # Hardened implementation
│   ├── puppet/                   # Original vulnerable contracts and interfaces
│   ├── puppet - fixed/           # Hardened implementation and oracle interface
│   ├── backdoor/                 # Original vulnerable registry
│   └── backdoor - fixed/         # Hardened registry
├── test/
│   ├── naive-receiver/
│   │   ├── NaiveReceiver.t.sol          # Exploit solution
│   │   └── NaiveRecieverFixed.t.sol     # Remediation regression suite
│   ├── truster/
│   │   ├── Truster.t.sol                # Exploit solution
│   │   └── TrusterFixed.t.sol           # Remediation regression suite
│   ├── side-entrance/
│   │   ├── SideEntrance.t.sol           # Exploit solution
│   │   └── SideEntranceFixed.t.sol      # Remediation regression suite
│   ├── puppet/
│   │   ├── Puppet.t.sol                  # One-transaction exploit solution
│   │   └── PuppetFixed.t.sol             # Remediation regression suite
│   └── backdoor/
│       ├── Backdoor.t.sol                # Exploit solution
│       └── BackdoorFixed.t.sol           # Remediation regression suite
├── solutions/
│   ├── naive-receiver/
│   │   └── README.md             # Full security audit and solution
│   ├── truster/
│   │   └── README.md             # Full security audit and solution
│   ├── side-entrance/
│   │   └── README.md             # Full security audit and solution
│   ├── puppet/
│   │   └── README.md             # Full security audit and solution
│   └── backdoor/
│       └── README.md             # Full security audit and solution
├── builds/uniswap/               # Pinned Uniswap V1 fixtures required by Puppet tests
├── .github/workflows/ci.yml       # Formatting, build, and test automation
├── foundry.toml
└── remappings.txt
```

## Installation

### Prerequisites

- [Git](https://git-scm.com/)
- [Foundry](https://getfoundry.sh/getting-started/installation) (`forge`, `cast`, `anvil`, and `chisel`)

Install Foundry using its official installer if it is not already available:

```bash
curl -L https://foundry.paradigm.xyz | bash
foundryup
```

Clone the repository:

```bash
git clone https://github.com/arshamhaq/damn-vulnerable-defi.git
cd damn-vulnerable-defi
```

Install the pinned dependencies without modifying Git metadata:

```bash
forge install --no-git \
  foundry-rs/forge-std@3b20d60d14b343ee4f908cb8079495c07f5e8981 \
  OpenZeppelin/openzeppelin-contracts@acd4ff74de833399287ed6b31b4debf6b2b35527 \
  Vectorized/solady@77b41d04aa0aa80d6c455d8c9a379ae067ab4c98 \
  transmissions11/solmate@97bdb2003b70382996a79a406813f76417b1cf90 \
  safe-global/safe-smart-account@bf943f80fec5ac647159d26161446ac5d716a294
```

Build the project:

```bash
forge build
```

## Running the tests

Run the original Naive Receiver exploit:

```bash
forge test --match-path 'test/naive-receiver/NaiveReceiver.t.sol' -vv
```

Run the hardened implementation's regression suite:

```bash
forge test --match-path 'test/naive-receiver/NaiveRecieverFixed.t.sol' -vv
```

Run both suites together:

```bash
forge test --match-path 'test/naive-receiver/*.t.sol'
```

Run the original Truster exploit:

```bash
forge test --match-path 'test/truster/Truster.t.sol' -vv
```

Run the hardened Truster regression suite:

```bash
forge test --match-path 'test/truster/TrusterFixed.t.sol' -vv
```

Run the original Side Entrance exploit:

```bash
forge test --match-path 'test/side-entrance/SideEntrance.t.sol' -vv
```

Run the hardened Side Entrance regression suite:

```bash
forge test --match-path 'test/side-entrance/SideEntranceFixed.t.sol' -vv
```

Run the original Puppet exploit:

```bash
forge test --match-path 'test/puppet/Puppet.t.sol' -vv
```

Run the hardened Puppet regression suite:

```bash
forge test --match-path 'test/puppet/PuppetFixed.t.sol' -vv
```

Run the original Backdoor exploit:

```bash
forge test --match-path 'test/backdoor/Backdoor.t.sol' -vv
```

Run the hardened Backdoor regression suite:

```bash
forge test --match-path 'test/backdoor/BackdoorFixed.t.sol' -vv
```

For a full execution trace, increase verbosity to `-vvvv`.

## Documentation standard

Every published challenge includes:

- A concise vulnerability and solution summary in this README.
- A dedicated audit with scope, severity, root cause, exploit path, impact, and remediation.
- A complete Foundry proof of concept.
- A fixed implementation with focused regression tests where remediation is in scope.

## Acknowledgements

The challenge design and original vulnerable contracts are from [Damn Vulnerable DeFi](https://damnvulnerabledefi.xyz/). This repository contains my independent exploit analysis, solution code, remediation work, and documentation.

## License

This project retains the upstream [MIT License](LICENSE).
