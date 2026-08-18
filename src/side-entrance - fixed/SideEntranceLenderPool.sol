// SPDX-License-Identifier: MIT
// Damn Vulnerable DeFi v4 (https://damnvulnerabledefi.xyz)
pragma solidity =0.8.25;

import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {SafeTransferLib} from "solady/utils/SafeTransferLib.sol";

interface IFlashLoanEtherReceiver {
    function execute() external payable;
}

contract SideEntranceLenderPool is ReentrancyGuard {
    mapping(address => uint256) public balances;

    address private activeBorrower;
    uint256 private amountOwed;
    bool private loanActive;

    error DepositDuringFlashLoan();
    error InvalidRepaymentAmount();
    error NoActiveFlashLoan();
    error RepayFailed();
    error UnauthorizedBorrower();

    event Deposit(address indexed who, uint256 amount);
    event Repayment(address indexed borrower, uint256 amount);
    event Withdraw(address indexed who, uint256 amount);

    function deposit() external payable {
        if (loanActive) revert DepositDuringFlashLoan();

        balances[msg.sender] += msg.value;
        emit Deposit(msg.sender, msg.value);
    }

    function withdraw() external {
        uint256 amount = balances[msg.sender];

        delete balances[msg.sender];
        emit Withdraw(msg.sender, amount);

        SafeTransferLib.safeTransferETH(msg.sender, amount);
    }

    function repay() external payable {
        if (!loanActive) revert NoActiveFlashLoan();
        if (msg.sender != activeBorrower) revert UnauthorizedBorrower();
        if (msg.value != amountOwed) revert InvalidRepaymentAmount();

        amountOwed = 0;
        emit Repayment(msg.sender, msg.value);
    }

    function flashLoan(uint256 amount) external nonReentrant {
        uint256 balanceBefore = address(this).balance;

        activeBorrower = msg.sender;
        amountOwed = amount;
        loanActive = true;

        IFlashLoanEtherReceiver(msg.sender).execute{value: amount}();

        if (amountOwed != 0 || address(this).balance < balanceBefore) revert RepayFailed();

        delete activeBorrower;
        loanActive = false;
    }
}
