// SPDX-License-Identifier: MIT
// Damn Vulnerable DeFi v4 (https://damnvulnerabledefi.xyz)
pragma solidity =0.8.25;

import {Test} from "forge-std/Test.sol";
import {NaiveReceiverPool, Multicall, WETH} from "../../src/naive-receiver - fixed/NaiveReceiverPool.sol";
import {FlashLoanReceiver} from "../../src/naive-receiver - fixed/FlashLoanReceiver.sol";
import {BasicForwarder} from "../../src/naive-receiver - fixed/BasicForwarder.sol";

contract NaiveReceiverFixedTest is Test {
    address deployer = makeAddr("deployer");
    address recovery = makeAddr("recovery");
    address player;
    uint256 playerPk;

    uint256 constant WETH_IN_POOL = 1000e18;
    uint256 constant WETH_IN_RECEIVER = 10e18;

    NaiveReceiverPool pool;
    WETH weth;
    FlashLoanReceiver receiver;
    BasicForwarder forwarder;

    /**
     * SETS UP CHALLENGE - DO NOT TOUCH
     */
    function setUp() public {
        (player, playerPk) = makeAddrAndKey("player");
        startHoax(deployer);

        // Deploy WETH
        weth = new WETH();

        // Deploy forwarder
        forwarder = new BasicForwarder();

        // Deploy pool and fund with ETH
        pool = new NaiveReceiverPool{value: WETH_IN_POOL}(address(forwarder), payable(weth), deployer);

        // Deploy flashloan receiver contract and fund it with some initial WETH
        receiver = new FlashLoanReceiver(address(pool));
        weth.deposit{value: WETH_IN_RECEIVER}(); //deployer dposits some ETH and recieves WETH in his address
        weth.transfer(address(receiver), WETH_IN_RECEIVER); //deployer transfers WETH to the receiver contract

        vm.stopPrank();
    }

    function test_assertInitialState() public {
        // Check initial balances
        assertEq(weth.balanceOf(address(pool)), WETH_IN_POOL);
        assertEq(weth.balanceOf(address(receiver)), WETH_IN_RECEIVER);

        // Check pool config
        assertEq(pool.maxFlashLoan(address(weth)), WETH_IN_POOL);
        assertEq(pool.flashFee(address(weth), 0), 1 ether);
        assertEq(pool.feeReceiver(), deployer);

        // Cannot call receiver
        vm.expectRevert(bytes4(hex"48f5c3ed"));
        receiver.onFlashLoan(
            deployer,
            address(weth), // token
            WETH_IN_RECEIVER, // amount
            1 ether, // fee
            bytes("") // data
        );
    }

    function test_forcedFlashLoanReverts() public {
        vm.prank(player);
        vm.expectRevert(FlashLoanReceiver.UnauthorizedInitiator.selector);
        pool.flashLoan(receiver, address(weth), 0, bytes(""));

        assertEq(weth.balanceOf(address(receiver)), WETH_IN_RECEIVER);
        assertEq(weth.balanceOf(address(pool)), WETH_IN_POOL);
    }

    function test_onlyOwnerCanInitiateReceiverLoan() public {
        vm.prank(player);
        vm.expectRevert(FlashLoanReceiver.Unauthorized.selector);
        receiver.executeFlashLoan(0, bytes(""));

        vm.prank(deployer);
        assertTrue(receiver.executeFlashLoan(0, bytes("")));

        assertEq(weth.balanceOf(address(receiver)), WETH_IN_RECEIVER - 1 ether);
        assertEq(weth.balanceOf(address(pool)), WETH_IN_POOL + 1 ether);
    }

    function test_forwardedMulticallCannotSpoofSender() public {
        bytes[] memory callDatas = new bytes[](1);
        callDatas[0] = abi.encodePacked(abi.encodeCall(NaiveReceiverPool.withdraw, (WETH_IN_POOL)), deployer);

        bool success = _executeForwarded(abi.encodeCall(Multicall.multicall, (callDatas)));

        assertFalse(success);
        assertEq(pool.deposits(deployer), WETH_IN_POOL);
        assertEq(weth.balanceOf(address(pool)), WETH_IN_POOL);
        assertEq(weth.balanceOf(deployer), 0);
    }

    function test_forwardedMulticallPreservesAuthenticatedSender() public {
        vm.deal(player, 1 ether);
        vm.prank(player);
        pool.deposit{value: 1 ether}();

        bytes[] memory callDatas = new bytes[](1);
        callDatas[0] = abi.encodeCall(NaiveReceiverPool.withdraw, (1 ether));

        assertTrue(_executeForwarded(abi.encodeCall(Multicall.multicall, (callDatas))));
        assertEq(pool.deposits(player), 0);
        assertEq(weth.balanceOf(player), 1 ether);
    }

    function test_originalExploitFails() public {
        bytes[] memory callDatas = new bytes[](11);

        // 1) Drain the receiver's 10 WETH: each flashLoan costs it the FIXED_FEE (1 WETH),
        //    credited to deposits[feeReceiver]. amount = 0 so no principal needs to move,
        //    only the fee — the receiver just needs to cover 10 x 1 WETH in fees.
        for (uint256 i = 0; i < 10; i++) {
            callDatas[i] = abi.encodeCall(NaiveReceiverPool.flashLoan, (receiver, address(weth), 0, bytes("")));
        }

        // 2) Spoof _msgSender() as the deployer (who is also feeReceiver here) to withdraw
        //    everything in one shot. This sub-call's msg.data is data[10] itself, so we
        //    control the trailing 20 bytes freely — no forwarder signature covers this.
        callDatas[10] =
            abi.encodePacked(abi.encodeCall(NaiveReceiverPool.withdraw, (WETH_IN_POOL + WETH_IN_RECEIVER)), deployer);

        bool success = _executeForwarded(abi.encodeCall(Multicall.multicall, (callDatas)));

        assertFalse(success);
        assertEq(weth.balanceOf(address(receiver)), WETH_IN_RECEIVER);
        assertEq(weth.balanceOf(address(pool)), WETH_IN_POOL);
        assertEq(weth.balanceOf(recovery), 0);
    }

    function _executeForwarded(bytes memory data) private returns (bool) {
        BasicForwarder.Request memory request = BasicForwarder.Request({
            from: player,
            target: address(pool),
            value: 0,
            gas: 30_000_000,
            nonce: forwarder.nonces(player),
            data: data,
            deadline: block.timestamp + 1 days
        });

        bytes32 requestHash =
            keccak256(abi.encodePacked("\x19\x01", forwarder.domainSeparator(), forwarder.getDataHash(request)));

        (uint8 v, bytes32 r, bytes32 s) = vm.sign(playerPk, requestHash);
        bytes memory signature = abi.encodePacked(r, s, v);

        return forwarder.execute(request, signature);
    }
}
