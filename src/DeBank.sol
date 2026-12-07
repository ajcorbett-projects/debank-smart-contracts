// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

/**
 * @dev Minimal interface for interacting with the Aave V3 Lending Pool.
 */
interface IAavePool {
    function supply(address asset, uint256 amount, address onBehalfOf, uint16 referralCode) external;
    function withdraw(address asset, uint256 amount, address to) external returns (uint256);
}

/**
 * @title DeBankAave - Automated Yield-Generating Decentralized Bank
 * @notice Routes all deposited USDC directly into Aave V3 to earn autonomous market yield.
 */
contract DeBank is Ownable, Pausable, ReentrancyGuard {
    using SafeERC20 for IERC20;

    // --- External Protocol References ---
    IERC20 public immutable usdc;
    IERC20 public immutable aUsdc;       // Aave's interest-bearing receipt token
    IAavePool public immutable aavePool;

    // --- Vault Share Accounting ---
    uint256 public totalShares;
    mapping(address => uint256) public userShares;
    mapping(address => uint256) public principalDeposited; // Tracked purely to display net profit

    // --- Events ---
    event Deposited(address indexed user, uint256 assets, uint256 shares);
    event Withdrawn(address indexed user, uint256 assets, uint256 shares);
    event Transferred(address indexed from, address indexed to, uint256 shares);

    constructor(
        address _usdc,
        address _aUsdc,
        address _aavePool
    ) Ownable(msg.sender) {
        require(_usdc != address(0) && _aUsdc != address(0) && _aavePool != address(0), "Invalid addresses");
        usdc = IERC20(_usdc);
        aUsdc = IERC20(_aUsdc);
        aavePool = IAavePool(_aavePool);
    }

    // --- Admin Controls ---

    function pause() external onlyOwner { _pause(); }
    function unpause() external onlyOwner { _unpause(); }

    // --- View Functions ---

    /**
     * @notice Total USDC value held by the bank inside Aave (Principal + Real-Time Yield).
     * @dev aUSDC balance increases automatically every second as Aave accrues borrower interest.
     */
    function totalManagedAssets() public view returns (uint256) {
        return aUsdc.balanceOf(address(this));
    }

    /**
     * @notice Returns a user's live total balance (Principal + Earned Aave Yield).
     */
    function totalBalanceOf(address user) public view returns (uint256) {
        if (totalShares == 0) return 0;
        return (userShares[user] * totalManagedAssets()) / totalShares;
    }

    /**
     * @notice Returns strictly the net yield earned by a user above their initial deposit.
     */
    function calculateYield(address user) external view returns (uint256) {
        uint256 currentVal = totalBalanceOf(user);
        uint256 principal = principalDeposited[user];
        return currentVal > principal ? currentVal - principal : 0;
    }

    // --- Core Banking Functions ---

    /**
     * @notice Deposits USDC from the user and immediately supplies it to Aave V3.
     */
    function deposit(uint256 amount) external nonReentrant whenNotPaused {
        require(amount > 0, "Cannot deposit 0");

        // 1. Calculate how many vault shares to mint based on current pool value
        uint256 totalAssetsBefore = totalManagedAssets();
        uint256 sharesToMint;
        if (totalShares == 0 || totalAssetsBefore == 0) {
            sharesToMint = amount;
        } else {
            sharesToMint = (amount * totalShares) / totalAssetsBefore;
        }

        // 2. Pull USDC from user into DeBank
        usdc.safeTransferFrom(msg.sender, address(this), amount);

        // 3. Approve Aave Pool and supply USDC immediately (mints aUSDC to DeBank)
        usdc.forceApprove(address(aavePool), amount);
        aavePool.supply(address(usdc), amount, address(this), 0);

        // 4. Update user share accounting
        userShares[msg.sender] += sharesToMint;
        totalShares += sharesToMint;
        principalDeposited[msg.sender] += amount;

        emit Deposited(msg.sender, amount, sharesToMint);
    }

    /**
     * @notice Withdraws a specific USDC amount by pulling it out of Aave V3 directly to the user.
     */
    function withdraw(uint256 amount) external nonReentrant {
        require(amount > 0, "Cannot withdraw 0");
        uint256 userTotalValue = totalBalanceOf(msg.sender);
        require(userTotalValue >= amount, "Insufficient balance");

        // 1. Calculate the exact number of shares to burn for this USDC amount
        // Round UP so withdrawing users always burn enough shares to cover the exact USDC withdrawn
        uint256 sharesToBurn = (amount * totalShares + totalManagedAssets() - 1) / totalManagedAssets();
        if (sharesToBurn > userShares[msg.sender]) {
            sharesToBurn = userShares[msg.sender];
        }

        // 2. Burn shares and adjust tracked principal
        userShares[msg.sender] -= sharesToBurn;
        totalShares -= sharesToBurn;
        
        if (amount >= principalDeposited[msg.sender]) {
            principalDeposited[msg.sender] = 0;
        } else {
            principalDeposited[msg.sender] -= amount;
        }

        // 3. Pull USDC from Aave V3 and send directly to the user in one step
        aavePool.withdraw(address(usdc), amount, msg.sender);

        emit Withdrawn(msg.sender, amount, sharesToBurn);
    }

        /**
     * @notice Withdraws 100% of the caller's vault shares (Principal + All Accrued Yield).
     * @dev Burns all user shares directly to avoid 1-wei rounding dust or block-time accrual drift.
     * @return amount The exact amount of USDC withdrawn and sent to the caller.
     */
    function withdrawAll() external nonReentrant returns (uint256 amount) {
        uint256 shares = userShares[msg.sender];
        require(shares > 0, "No balance to withdraw");

        // 1. Calculate exact USDC payout for 100% of the caller's shares
        amount = (shares * totalManagedAssets()) / totalShares;
        require(amount > 0, "Zero payout");

        // 2. Burn all user shares and reset tracked principal cleanly to zero
        userShares[msg.sender] = 0;
        totalShares -= shares;
        principalDeposited[msg.sender] = 0;

        // 3. Pull USDC from Aave V3 directly to the user
        aavePool.withdraw(address(usdc), amount, msg.sender);

        emit Withdrawn(msg.sender, amount, shares);
    }

    /**
     * @notice Transfers vault shares internally between two users without touching Aave liquidity.
     */
    /*function transfer(address to, uint256 amount) external nonReentrant whenNotPaused {
        require(to != address(0) && to != msg.sender, "Invalid recipient");
        require(totalBalanceOf(msg.sender) >= amount, "Insufficient balance");

        uint256 sharesToTransfer = (amount * totalShares) / totalManagedAssets();
        
        userShares[msg.sender] -= sharesToTransfer;
        userShares[to] += sharesToTransfer;

        emit Transferred(msg.sender, to, sharesToTransfer);
    }*/

        /**
     * @notice Transfers vault shares internally between two users without touching Aave liquidity.
     * @dev Proportionally transfers `principalDeposited` cost basis so `calculateYield()` remains accurate for both users.
     */
    function transfer(address to, uint256 amount) external nonReentrant whenNotPaused {
        require(to != address(0) && to != msg.sender, "Invalid recipient");
        require(amount > 0, "Cannot transfer 0");
        require(totalBalanceOf(msg.sender) >= amount, "Insufficient balance");

        uint256 senderSharesBefore = userShares[msg.sender];
        uint256 sharesToTransfer = (amount * totalShares) / totalManagedAssets();
        if (sharesToTransfer > senderSharesBefore) {
            sharesToTransfer = senderSharesBefore;
        }

        // Proportionally transfer the sender's principal cost basis
        uint256 principalToTransfer = (principalDeposited[msg.sender] * sharesToTransfer) / senderSharesBefore;
        principalDeposited[msg.sender] -= principalToTransfer;
        principalDeposited[to] += principalToTransfer;

        // Move vault shares
        userShares[msg.sender] -= sharesToTransfer;
        userShares[to] += sharesToTransfer;

        emit Transferred(msg.sender, to, sharesToTransfer);
    }

}

