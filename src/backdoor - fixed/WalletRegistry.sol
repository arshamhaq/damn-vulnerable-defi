// SPDX-License-Identifier: MIT
// Damn Vulnerable DeFi v4 (https://damnvulnerabledefi.xyz)
pragma solidity =0.8.25;

import {Ownable} from "solady/auth/Ownable.sol";
import {SafeTransferLib} from "solady/utils/SafeTransferLib.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Safe} from "safe-smart-account/contracts/Safe.sol";
import {SafeProxy} from "safe-smart-account/contracts/proxies/SafeProxy.sol";
import {IProxyCreationCallback} from "safe-smart-account/contracts/proxies/IProxyCreationCallback.sol";

/// @notice Registers standard, single-owner Safes and awards each eligible wallet DVT.
/// @dev The registry deliberately supports no setup-time modules or delegatecalls.
contract WalletRegistry is IProxyCreationCallback, Ownable {
    uint256 private constant EXPECTED_OWNERS_COUNT = 1;
    uint256 private constant EXPECTED_THRESHOLD = 1;
    uint256 private constant PAYMENT_AMOUNT = 10e18;

    address public immutable singletonCopy;
    address public immutable walletFactory;
    IERC20 public immutable token;

    mapping(address => bool) public beneficiaries;
    mapping(address => address) public wallets;

    error CallerNotFactory();
    error FakeSingletonCopy();
    error InvalidFallbackManager(address fallbackManager);
    error InvalidInitialization();
    error InvalidOwnersCount(uint256 count);
    error InvalidSetupDelegateCall(address target);
    error InvalidThreshold(uint256 threshold);
    error NotEnoughFunds();
    error OwnerIsNotABeneficiary();

    constructor(
        address singletonCopyAddress,
        address walletFactoryAddress,
        address tokenAddress,
        address[] memory initialBeneficiaries
    ) {
        _initializeOwner(msg.sender);

        singletonCopy = singletonCopyAddress;
        walletFactory = walletFactoryAddress;
        token = IERC20(tokenAddress);

        for (uint256 i = 0; i < initialBeneficiaries.length; ++i) {
            beneficiaries[initialBeneficiaries[i]] = true;
        }
    }

    function addBeneficiary(address beneficiary) external onlyOwner {
        beneficiaries[beneficiary] = true;
    }

    function proxyCreated(SafeProxy proxy, address singleton, bytes calldata initializer, uint256) external override {
        if (token.balanceOf(address(this)) < PAYMENT_AMOUNT) revert NotEnoughFunds();
        if (msg.sender != walletFactory) revert CallerNotFactory();
        if (singleton != singletonCopy) revert FakeSingletonCopy();
        if (initializer.length < 4 || bytes4(initializer[:4]) != Safe.setup.selector) revert InvalidInitialization();

        (address setupTarget, bytes memory setupData) = _getSetupModuleCall(initializer);
        if (setupTarget != address(0) || setupData.length != 0) revert InvalidSetupDelegateCall(setupTarget);

        address payable walletAddress = payable(proxy);
        uint256 threshold = Safe(walletAddress).getThreshold();
        if (threshold != EXPECTED_THRESHOLD) revert InvalidThreshold(threshold);

        address[] memory owners = Safe(walletAddress).getOwners();
        if (owners.length != EXPECTED_OWNERS_COUNT) revert InvalidOwnersCount(owners.length);

        address walletOwner = owners[0];
        if (!beneficiaries[walletOwner]) revert OwnerIsNotABeneficiary();

        address fallbackManager = _getFallbackManager(walletAddress);
        if (fallbackManager != address(0)) revert InvalidFallbackManager(fallbackManager);

        beneficiaries[walletOwner] = false;
        wallets[walletOwner] = walletAddress;

        SafeTransferLib.safeTransfer(address(token), walletAddress, PAYMENT_AMOUNT);
    }

    function _getSetupModuleCall(bytes calldata initializer) private pure returns (address target, bytes memory data) {
        (,, target, data,,,,) =
            abi.decode(initializer[4:], (address[], uint256, address, bytes, address, address, uint256, address));
    }

    function _getFallbackManager(address payable wallet) private view returns (address) {
        return
            abi.decode(
                Safe(wallet).getStorageAt(uint256(keccak256("fallback_manager.handler.address")), 0x20), (address)
            );
    }
}
