// SPDX-License-Identifier: MIT
pragma solidity =0.8.25;

import {Test} from "forge-std/Test.sol";
import {Safe} from "@safe-global/safe-smart-account/contracts/Safe.sol";
import {SafeProxyFactory} from "@safe-global/safe-smart-account/contracts/proxies/SafeProxyFactory.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {DamnValuableToken} from "../../src/DamnValuableToken.sol";
import {WalletRegistry} from "../../src/backdoor - fixed/WalletRegistry.sol";

contract SetupDelegatecallModule {
    function approveSpender(IERC20 token, address spender) external {
        token.approve(spender, type(uint256).max);
    }
}

contract BackdoorFixedTest is Test {
    uint256 private constant PAYMENT_AMOUNT = 10e18;
    uint256 private constant REGISTRY_FUNDS = 40e18;

    address private deployer = makeAddr("deployer");
    address private beneficiary = makeAddr("beneficiary");
    address private attacker = makeAddr("attacker");

    DamnValuableToken private token;
    Safe private singletonCopy;
    SafeProxyFactory private walletFactory;
    WalletRegistry private registry;

    function setUp() public {
        vm.startPrank(deployer);
        singletonCopy = new Safe();
        walletFactory = new SafeProxyFactory();
        token = new DamnValuableToken();

        address[] memory beneficiaries = new address[](1);
        beneficiaries[0] = beneficiary;
        registry = new WalletRegistry(address(singletonCopy), address(walletFactory), address(token), beneficiaries);
        token.transfer(address(registry), REGISTRY_FUNDS);
        vm.stopPrank();
    }

    function test_standardSafeSetupRegistersAndReceivesReward() public {
        address wallet =
            address(walletFactory.createProxyWithCallback(address(singletonCopy), _standardInitializer(), 0, registry));

        assertEq(registry.wallets(beneficiary), wallet);
        assertFalse(registry.beneficiaries(beneficiary));
        assertEq(token.balanceOf(wallet), PAYMENT_AMOUNT);
    }

    function test_setupDelegatecallCannotCreateApprovalBackdoor() public {
        SetupDelegatecallModule module = new SetupDelegatecallModule();
        bytes memory data = abi.encodeWithSelector(SetupDelegatecallModule.approveSpender.selector, token, attacker);
        bytes memory initializer = _initializer(address(module), data);

        vm.expectRevert(abi.encodeWithSelector(WalletRegistry.InvalidSetupDelegateCall.selector, address(module)));
        walletFactory.createProxyWithCallback(address(singletonCopy), initializer, 0, registry);

        assertTrue(registry.beneficiaries(beneficiary));
        assertEq(registry.wallets(beneficiary), address(0));
        assertEq(token.balanceOf(address(registry)), REGISTRY_FUNDS);
    }

    function test_setupDataWithoutTargetIsRejected() public {
        vm.expectRevert(abi.encodeWithSelector(WalletRegistry.InvalidSetupDelegateCall.selector, address(0)));
        walletFactory.createProxyWithCallback(address(singletonCopy), _initializer(address(0), hex"1234"), 0, registry);

        assertTrue(registry.beneficiaries(beneficiary));
        assertEq(token.balanceOf(address(registry)), REGISTRY_FUNDS);
    }

    function _standardInitializer() private view returns (bytes memory) {
        return _initializer(address(0), bytes(""));
    }

    function _initializer(address target, bytes memory data) private view returns (bytes memory) {
        address[] memory owners = new address[](1);
        owners[0] = beneficiary;

        return abi.encodeWithSelector(
            Safe.setup.selector, owners, 1, target, data, address(0), address(0), 0, payable(address(0))
        );
    }
}
