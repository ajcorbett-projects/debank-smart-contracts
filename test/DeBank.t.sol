// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Test, console2} from "forge-std/Test.sol";
import {DeBank, IAavePool} from "../src/DeBank.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/**
 * @dev Standard 6-decimal Mock USDC token.
 */
contract MockUSDC is ERC20 {
    constructor() ERC20("Mock USDC", "USDC") {}
    function decimals() public pure override returns (uint8) { return 6; }
    function mint(address to, uint256 amount) external { _mint(to, amount); }
}

/**
 * @dev Simulates Aave's rebasing aUSDC token.
 * Balances dynamically grow over time as the pool's liquidity index increases.
 */
contract MockAUsdc {
    string public name = "Aave Ethereum USDC";
    string public symbol = "aEthUSDC";
    uint8 public decimals = 6;

    MockAavePool public pool;
    mapping(address => uint256) public scaledBalances;

    constructor(address _pool) {
        pool = MockAavePool(_pool);
    }

    function mint(address to, uint256 amount) external {
        require(msg.sender == address(pool), "Only pool can mint");
        // Convert actual USDC amount into scaled balance using current index
        uint256 scaledAmount = (amount * 1e18) / pool.getLiquidityIndex();
        scaledBalances[to] += scaledAmount;
    }

    function burn(address from, uint256 amount) external {
        require(msg.sender == address(pool), "Only pool can burn");
        uint256 scaledAmount = (amount * 1e18) / pool.getLiquidityIndex();
        require(scaledBalances[from] >= scaledAmount, "Insufficient aUSDC balance");
        scaledBalances[from] -= scaledAmount;
    }

    /**
     * @notice Returns Principal + Real-Time Accrued Interest automatically.
     */
    function balanceOf(address user) external view returns (uint256) {
        return (scaledBalances[user] * pool.getLiquidityIndex()) / 1e18;
    }
}

/**
 * @dev Simulates Aave V3's IPool supply and withdraw mechanics with a 5% annual yield rate.
 */
contract MockAavePool is IAavePool {
    MockUSDC public usdc;
    MockAUsdc public aUsdc;

    uint256 public lastUpdateTimestamp;
    uint256 public storedIndex = 1e18; // Starts at 1.0 (scaled by 1e18)
    uint256 public constant ANNUAL_RATE = 0.05e18; // 5% APY

    constructor(address _usdc) {
        usdc = MockUSDC(_usdc);
        aUsdc = new MockAUsdc(address(this));
        lastUpdateTimestamp = block.timestamp;
    }

    /**
     * @notice Dynamically calculates the current interest multiplier based on elapsed time.
     */
    function getLiquidityIndex() public view returns (uint256) {
        uint256 timeElapsed = block.timestamp - lastUpdateTimestamp;
        if (timeElapsed == 0) return storedIndex;

        uint256 interestFactor = (ANNUAL_RATE * timeElapsed) / 365 days;
        return storedIndex + ((storedIndex * interestFactor) / 1e18);
    }

    function _updateIndex() internal {
        storedIndex = getLiquidityIndex();
        lastUpdateTimestamp = block.timestamp;
    }

    function supply(address asset, uint256 amount, address onBehalfOf, uint16 /* referralCode */) external override {
        require(asset == address(usdc), "Unsupported asset");
        _updateIndex();

        // Pull underlying USDC into Aave Pool and mint rebasing aUSDC to DeBank
        usdc.transferFrom(msg.sender, address(this), amount);
        aUsdc.mint(onBehalfOf, amount);
    }

    function withdraw(address asset, uint256 amount, address to) external override returns (uint256) {
        require(asset == address(usdc), "Unsupported asset");
        _updateIndex();

        // Burn DeBank's aUSDC and send underlying USDC + yield directly to the user
        aUsdc.burn(msg.sender, amount);
        usdc.transfer(to, amount);
        return amount;
    }
}

contract DeBankAaveUnitTest is Test {
    DeBank public bank;
    MockUSDC public usdc;
    MockAavePool public aavePool;
    MockAUsdc public aUsdc;

    address public alice = makeAddr("alice");
    address public bob = makeAddr("bob");

    function setUp() public {
        vm.warp(1793651312); // Year 2026

        // 1. Deploy Mock USDC and Mock Aave Pool
        usdc = new MockUSDC();
        aavePool = new MockAavePool(address(usdc));
        aUsdc = aavePool.aUsdc();

        // 2. Fund the Aave Pool with extra USDC to simulate borrower interest liquidity
        usdc.mint(address(aavePool), 100_000 * 10**6);

        // 3. Deploy DeBank connected to our Mock Aave infrastructure
        bank = new DeBank(address(usdc), address(aUsdc), address(aavePool));

        // 4. Give Alice and Bob initial USDC
        usdc.mint(alice, 10_000 * 10**6);
        usdc.mint(bob, 10_000 * 10**6);
    }

    function test_AutonomousAaveYieldAccrualAndWithdrawal() public {
        uint256 depositAmount = 1000 * 10**6; // 1,000 USDC

        // 1. Alice deposits 1,000 USDC into DeBank
        vm.startPrank(alice);
        usdc.approve(address(bank), depositAmount);
        bank.deposit(depositAmount);
        vm.stopPrank();

        // Confirm USDC moved out of DeBank into Aave, and DeBank received 1,000 aUSDC
        assertEq(usdc.balanceOf(address(bank)), 0);
        assertEq(aUsdc.balanceOf(address(bank)), depositAmount);

        // 2. Warp forward 1 full year (5% APY on 1,000 USDC = 50 USDC)
        vm.warp(block.timestamp + 365 days);

        uint256 expectedTotal = 1050 * 10**6;
        uint256 expectedYield = 50 * 10**6;

        assertEq(bank.totalBalanceOf(alice), expectedTotal, "Total balance should reflect 5% Aave yield");
        assertEq(bank.calculateYield(alice), expectedYield, "Net yield should equal 50 USDC");

        // 3. Alice withdraws her entire 1,050 USDC balance
        vm.prank(alice);
        bank.withdraw(expectedTotal);

        // 4. Verify Alice received principal + yield directly from Aave
        assertEq(bank.totalBalanceOf(alice), 0);
        assertEq(usdc.balanceOf(alice), 10_050 * 10**6);
    }

    function test_MultiUserShareFairness() public {
        // 1. Alice deposits 1,000 USDC on Day 0
        vm.startPrank(alice);
        usdc.approve(address(bank), 1000 * 10**6);
        bank.deposit(1000 * 10**6);
        vm.stopPrank();

        // 2. Fast forward 1 year: Alice's 1,000 shares are now worth 1,050 USDC
        vm.warp(block.timestamp + 365 days);
        assertEq(bank.totalBalanceOf(alice), 1050 * 10**6);

        // 3. Bob deposits 1,050 USDC on Day 365
        // Because each share is now worth 1.05 USDC, Bob should receive 1,000 shares (matching Alice's ownership)
        vm.startPrank(bob);
        usdc.approve(address(bank), 1050 * 10**6);
        bank.deposit(1050 * 10**6);
        vm.stopPrank();

        assertEq(bank.userShares(bob), bank.userShares(alice), "Bob should receive proportional shares");
        assertEq(bank.totalBalanceOf(bob), 1050 * 10**6, "Bob's starting balance must equal his deposit");
    }
}
