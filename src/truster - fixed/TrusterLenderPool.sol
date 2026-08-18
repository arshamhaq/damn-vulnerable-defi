// SPDX-License-Identifier: MIT
// Damn Vulnerable DeFi v4 (https://damnvulnerabledefi.xyz)
pragma solidity =0.8.25;

import {IERC3156FlashLender} from "@openzeppelin/contracts/interfaces/IERC3156FlashLender.sol";
import {IERC3156FlashBorrower} from "@openzeppelin/contracts/interfaces/IERC3156FlashBorrower.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {DamnValuableToken} from "../DamnValuableToken.sol";

contract TrusterLenderPool is IERC3156FlashLender, ReentrancyGuard {
    bytes32 private constant CALLBACK_SUCCESS = keccak256("ERC3156FlashBorrower.onFlashLoan");

    DamnValuableToken public immutable token;

    error CallbackFailed();
    error RepayFailed();
    error UnsupportedCurrency();

    constructor(DamnValuableToken _token) {
        token = _token;
    }

    function maxFlashLoan(address asset) external view returns (uint256) {
        return asset == address(token) ? token.balanceOf(address(this)) : 0;
    }

    function flashFee(address asset, uint256) external view returns (uint256) {
        if (asset != address(token)) revert UnsupportedCurrency();
        return 0;
    }

    function flashLoan(IERC3156FlashBorrower receiver, address asset, uint256 amount, bytes calldata data)
        external
        nonReentrant
        returns (bool)
    {
        if (asset != address(token)) revert UnsupportedCurrency();

        uint256 balanceBefore = token.balanceOf(address(this));
        if (!token.transfer(address(receiver), amount)) revert RepayFailed();

        if (receiver.onFlashLoan(msg.sender, asset, amount, 0, data) != CALLBACK_SUCCESS) {
            revert CallbackFailed();
        }

        if (!token.transferFrom(address(receiver), address(this), amount)) revert RepayFailed();
        if (token.balanceOf(address(this)) < balanceBefore) revert RepayFailed();

        return true;
    }
}
