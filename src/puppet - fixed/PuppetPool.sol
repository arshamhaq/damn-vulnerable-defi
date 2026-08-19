// SPDX-License-Identifier: MIT
// Damn Vulnerable DeFi v4 (https://damnvulnerabledefi.xyz)
pragma solidity =0.8.25;

import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {DamnValuableToken} from "../DamnValuableToken.sol";
import {ITokenPriceOracle} from "./ITokenPriceOracle.sol";

/// @notice DVT lender collateralized by a trusted, freshness-checked ETH price.
contract PuppetPool is ReentrancyGuard {
    uint256 public constant DEPOSIT_FACTOR = 2;

    DamnValuableToken public immutable token;
    ITokenPriceOracle public immutable priceOracle;
    uint256 public immutable maxPriceAge;

    mapping(address => uint256) public deposits;

    error InvalidOraclePrice();
    error NotEnoughCollateral();
    error StaleOraclePrice();
    error TransferFailed();

    event Borrowed(address indexed account, address recipient, uint256 depositRequired, uint256 borrowAmount);

    constructor(address tokenAddress, address priceOracleAddress, uint256 maxPriceAge_) {
        token = DamnValuableToken(tokenAddress);
        priceOracle = ITokenPriceOracle(priceOracleAddress);
        maxPriceAge = maxPriceAge_;
    }

    /// @notice Borrows DVT against twice its independently reported ETH value.
    function borrow(uint256 amount, address recipient) external payable nonReentrant {
        uint256 depositRequired = calculateDepositRequired(amount);

        if (msg.value < depositRequired) revert NotEnoughCollateral();

        if (msg.value > depositRequired) {
            (bool success,) = msg.sender.call{value: msg.value - depositRequired}("");
            if (!success) revert TransferFailed();
        }

        deposits[msg.sender] += depositRequired;

        if (!token.transfer(recipient, amount)) revert TransferFailed();

        emit Borrowed(msg.sender, recipient, depositRequired, amount);
    }

    function calculateDepositRequired(uint256 amount) public view returns (uint256) {
        return amount * _computeOraclePrice() * DEPOSIT_FACTOR / 1e18;
    }

    function _computeOraclePrice() private view returns (uint256) {
        (uint256 price, uint256 updatedAt) = priceOracle.getPrice(address(token));

        if (price == 0) revert InvalidOraclePrice();
        if (updatedAt > block.timestamp || block.timestamp - updatedAt > maxPriceAge) revert StaleOraclePrice();

        return price;
    }
}
