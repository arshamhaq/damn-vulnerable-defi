// SPDX-License-Identifier: MIT
// Damn Vulnerable DeFi v4 (https://damnvulnerabledefi.xyz)
pragma solidity =0.8.25;

import {Test} from "forge-std/Test.sol";
import {SideEntranceLenderPool} from "../../src/side-entrance - fixed/SideEntranceLenderPool.sol";

contract RepayingEtherBorrower {
    SideEntranceLenderPool private immutable pool;

    uint256 public callbackValue;

    error UnauthorizedPool();

    constructor(SideEntranceLenderPool _pool) {
        pool = _pool;
    }

    function requestLoan(uint256 amount) external {
        pool.flashLoan(amount);
    }

    function execute() external payable {
        if (msg.sender != address(pool)) revert UnauthorizedPool();

        callbackValue = msg.value;
        pool.repay{value: msg.value}();
    }
}

contract DepositAttemptBorrower {
    SideEntranceLenderPool private immutable pool;

    constructor(SideEntranceLenderPool _pool) {
        pool = _pool;
    }

    function requestLoan(uint256 amount) external {
        pool.flashLoan(amount);
    }

    function execute() external payable {
        pool.deposit{value: msg.value}();
    }
}

contract UnderpayingBorrower {
    SideEntranceLenderPool private immutable pool;

    constructor(SideEntranceLenderPool _pool) {
        pool = _pool;
    }

    function requestLoan(uint256 amount) external {
        pool.flashLoan(amount);
    }

    function execute() external payable {
        pool.repay{value: msg.value - 1}();
    }
}

contract SideEntranceFixedTest is Test {
    address deployer = makeAddr("deployer");
    address depositor = makeAddr("depositor");

    uint256 constant ETHER_IN_POOL = 1_000e18;

    SideEntranceLenderPool pool;
    RepayingEtherBorrower repayingBorrower;
    DepositAttemptBorrower depositAttemptBorrower;
    UnderpayingBorrower underpayingBorrower;

    function setUp() public {
        startHoax(deployer);
        pool = new SideEntranceLenderPool();
        pool.deposit{value: ETHER_IN_POOL}();
        vm.stopPrank();

        repayingBorrower = new RepayingEtherBorrower(pool);
        depositAttemptBorrower = new DepositAttemptBorrower(pool);
        underpayingBorrower = new UnderpayingBorrower(pool);
    }

    function test_flashLoanIsRepaidWithoutCreatingDepositCredit() public {
        uint256 loanAmount = 100e18;

        repayingBorrower.requestLoan(loanAmount);

        assertEq(address(pool).balance, ETHER_IN_POOL);
        assertEq(repayingBorrower.callbackValue(), loanAmount);
        assertEq(pool.balances(address(repayingBorrower)), 0);
    }

    function test_originalDepositDuringFlashLoanExploitReverts() public {
        vm.expectRevert(SideEntranceLenderPool.DepositDuringFlashLoan.selector);
        depositAttemptBorrower.requestLoan(ETHER_IN_POOL);

        assertEq(address(pool).balance, ETHER_IN_POOL);
        assertEq(pool.balances(address(depositAttemptBorrower)), 0);
    }

    function test_underpaymentRevertsAndRestoresPoolBalance() public {
        vm.expectRevert(SideEntranceLenderPool.InvalidRepaymentAmount.selector);
        underpayingBorrower.requestLoan(1 ether);

        assertEq(address(pool).balance, ETHER_IN_POOL);
    }

    function test_regularDepositsRemainWithdrawableOutsideFlashLoans() public {
        vm.deal(depositor, 1 ether);

        vm.prank(depositor);
        pool.deposit{value: 1 ether}();
        assertEq(pool.balances(depositor), 1 ether);

        vm.prank(depositor);
        pool.withdraw();

        assertEq(pool.balances(depositor), 0);
        assertEq(depositor.balance, 1 ether);
        assertEq(address(pool).balance, ETHER_IN_POOL);
    }
}
