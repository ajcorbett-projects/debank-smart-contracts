# DeBank — Aave V3 Yield-Bearing USDC Vault

A non-custodial, ERC-4626-style decentralized savings vault built with **Solidity** and **Foundry**. User USDC deposits are automatically routed into **Aave V3** on Base Sepolia to generate continuous on-chain yield, tracked proportionally via internal vault shares.

## Live Deployment (Base Sepolia)
* **Contract Address:** [`0xaA74b64E7cF72D9989824C1994EC6be5B0e9DE14`](https://basescan.org)
* **Verification Status:** Verified on BaseScan (`Pass - Verified`)
* **Underlying Asset:** Base Sepolia Test USDC (`0xba50Cd2A20f6DA35D788639E581bca8d0B5d4D5f`)
* **Yield Protocol:** Aave V3 Pool (`0x8bAB6d1b75f19e9eD9fCe8b9BD338844fF79aE27`)

## Core Features
* **Automated Yield Routing:** `deposit(uint256)` supplies USDC directly to Aave V3 and mints proportional vault shares.
* **Proportional Share Accounting:** `totalBalanceOf(address)` and `calculateYield(address)` dynamically compute each depositor's principal plus accrued Aave interest.
* **Dust-Free Full Exit:** `withdrawAll()` burns 100% of a user's shares and withdraws their exact proportional underlying balance with zero leftover dust.
* **Instant Internal Transfers:** `transfer(address, uint256)` transfers yield-bearing vault shares between accounts without withdrawing from Aave.
* **Security Controls:** Protected with OpenZeppelin `ReentrancyGuard`, `SafeERC20`, `Ownable`, and `Pausable` emergency circuit breakers.

## Local Development & Testing

```bash
# Install dependencies
forge install

# Run unit tests
forge test

# Run Ethereum Mainnet fork integration tests against live Aave V3
forge test --fork-url "\$MAINNET_RPC_URL" -vvv
```

## Related Repositories
* **Frontend Dashboard:** `debank-ui` (React + Vite + ethers.js)
* **Event Indexer:** `debank-indexer` (Node.js real-time blockchain log listener)
