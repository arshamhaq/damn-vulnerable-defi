// SPDX-License-Identifier: MIT
// Damn Vulnerable DeFi v4 (https://damnvulnerabledefi.xyz)
pragma solidity =0.8.25;

import {Test} from "forge-std/Test.sol";
import {IERC3156FlashBorrower} from "@openzeppelin/contracts/interfaces/IERC3156FlashBorrower.sol";
import {DamnValuableToken} from "../../src/DamnValuableToken.sol";
import {TrusterLenderPool} from "../../src/truster - fixed/TrusterLenderPool.sol";

contract RepayingBorrower is IERC3156FlashBorrower {
    bytes32 private constant CALLBACK_SUCCESS = keccak256("ERC3156FlashBorrower.onFlashLoan");

    TrusterLenderPool private immutable pool;
    DamnValuableToken private immutable token;

    address public initiator;
    uint256 public amount;
    bytes32 public dataHash;

    error UnsupportedAsset();
    error UnauthorizedPool();

    constructor(TrusterLenderPool _pool, DamnValuableToken _token) {
        pool = _pool;
        token = _token;
    }

    function onFlashLoan(address _initiator, address asset, uint256 _amount, uint256 fee, bytes calldata data)
        external
        returns (bytes32)
    {
        if (msg.sender != address(pool)) revert UnauthorizedPool();

        initiator = _initiator;
        amount = _amount;
        dataHash = keccak256(data);

        if (asset != address(token)) revert UnsupportedAsset();
        token.approve(address(pool), _amount + fee);
        return CALLBACK_SUCCESS;
    }
}

contract NonRepayingBorrower is IERC3156FlashBorrower {
    bytes32 private constant CALLBACK_SUCCESS = keccak256("ERC3156FlashBorrower.onFlashLoan");

    function onFlashLoan(address, address, uint256, uint256, bytes calldata) external pure returns (bytes32) {
        return CALLBACK_SUCCESS;
    }
}

contract TrusterFixedTest is Test {
    address deployer = makeAddr("deployer");
    address player = makeAddr("player");

    uint256 constant TOKENS_IN_POOL = 1_000_000e18;

    DamnValuableToken token;
    TrusterLenderPool pool;
    RepayingBorrower borrower;
    NonRepayingBorrower nonRepayingBorrower;

    function setUp() public {
        vm.startPrank(deployer);
        token = new DamnValuableToken();
        pool = new TrusterLenderPool(token);
        token.transfer(address(pool), TOKENS_IN_POOL);
        vm.stopPrank();

        borrower = new RepayingBorrower(pool, token);
        nonRepayingBorrower = new NonRepayingBorrower();
    }

    function test_standardFlashLoanCallsBorrowerAndIsRepaid() public {
        uint256 loanAmount = 1_000e18;
        bytes memory data = abi.encode("strategy parameters");

        assertTrue(pool.flashLoan(borrower, address(token), loanAmount, data));

        assertEq(token.balanceOf(address(pool)), TOKENS_IN_POOL);
        assertEq(token.balanceOf(address(borrower)), 0);
        assertEq(borrower.initiator(), address(this));
        assertEq(borrower.amount(), loanAmount);
        assertEq(borrower.dataHash(), keccak256(data));
    }

    function test_originalApprovalPayloadCannotApprovePoolTokens() public {
        bytes memory forgedApproval = abi.encodeWithSignature("approve(address,uint256)", player, TOKENS_IN_POOL);

        assertTrue(pool.flashLoan(borrower, address(token), 0, forgedApproval));

        assertEq(token.allowance(address(pool), player), 0);
        assertEq(token.balanceOf(address(pool)), TOKENS_IN_POOL);
    }

    function test_flashLoanRevertsWhenBorrowerDoesNotRepay() public {
        vm.expectRevert();
        pool.flashLoan(nonRepayingBorrower, address(token), 1e18, bytes(""));

        assertEq(token.balanceOf(address(pool)), TOKENS_IN_POOL);
        assertEq(token.balanceOf(address(nonRepayingBorrower)), 0);
    }

    function test_unsupportedTokenIsRejected() public {
        DamnValuableToken unsupportedToken = new DamnValuableToken();

        vm.expectRevert(TrusterLenderPool.UnsupportedCurrency.selector);
        pool.flashLoan(borrower, address(unsupportedToken), 0, bytes(""));
    }
}
