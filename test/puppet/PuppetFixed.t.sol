// SPDX-License-Identifier: MIT
pragma solidity =0.8.25;

import {Test} from "forge-std/Test.sol";
import {DamnValuableToken} from "../../src/DamnValuableToken.sol";
import {IUniswapV1Exchange} from "../../src/puppet/IUniswapV1Exchange.sol";
import {IUniswapV1Factory} from "../../src/puppet/IUniswapV1Factory.sol";
import {ITokenPriceOracle} from "../../src/puppet - fixed/ITokenPriceOracle.sol";
import {PuppetPool} from "../../src/puppet - fixed/PuppetPool.sol";

contract FixedPriceOracle is ITokenPriceOracle {
    uint256 private immutable price;
    uint256 private immutable updatedAt;

    constructor(uint256 price_) {
        price = price_;
        updatedAt = block.timestamp;
    }

    function getPrice(address) external view returns (uint256, uint256) {
        return (price, updatedAt);
    }
}

contract PuppetFixedTest is Test {
    uint256 private constant POOL_INITIAL_TOKEN_BALANCE = 100_000e18;
    uint256 private constant UNISWAP_INITIAL_TOKEN_RESERVE = 10e18;
    uint256 private constant UNISWAP_INITIAL_ETH_RESERVE = 10e18;
    uint256 private constant MANIPULATOR_INITIAL_TOKEN_BALANCE = 1_000e18;
    uint256 private constant PRICE_WAD = 1e18;
    uint256 private constant MAX_PRICE_AGE = 1 hours;

    address private borrower = makeAddr("borrower");
    address private recovery = makeAddr("recovery");

    DamnValuableToken private token;
    FixedPriceOracle private oracle;
    PuppetPool private pool;
    IUniswapV1Exchange private uniswapV1Exchange;

    function setUp() public {
        token = new DamnValuableToken();
        oracle = new FixedPriceOracle(PRICE_WAD);
        pool = new PuppetPool(address(token), address(oracle), MAX_PRICE_AGE);

        IUniswapV1Exchange exchangeTemplate =
            IUniswapV1Exchange(deployCode(string.concat(vm.projectRoot(), "/builds/uniswap/UniswapV1Exchange.json")));
        IUniswapV1Factory factory = IUniswapV1Factory(deployCode("builds/uniswap/UniswapV1Factory.json"));
        factory.initializeFactory(address(exchangeTemplate));
        uniswapV1Exchange = IUniswapV1Exchange(factory.createExchange(address(token)));

        vm.deal(address(this), UNISWAP_INITIAL_ETH_RESERVE);
        token.approve(address(uniswapV1Exchange), UNISWAP_INITIAL_TOKEN_RESERVE);
        uniswapV1Exchange.addLiquidity{value: UNISWAP_INITIAL_ETH_RESERVE}(
            0, UNISWAP_INITIAL_TOKEN_RESERVE, block.timestamp + 1
        );

        token.transfer(address(pool), POOL_INITIAL_TOKEN_BALANCE);
        token.transfer(borrower, MANIPULATOR_INITIAL_TOKEN_BALANCE);
    }

    function test_borrowUsesTrustedOraclePrice() public {
        uint256 amount = 10e18;
        uint256 depositRequired = pool.calculateDepositRequired(amount);
        vm.deal(borrower, depositRequired);

        vm.prank(borrower);
        pool.borrow{value: depositRequired}(amount, recovery);

        assertEq(token.balanceOf(recovery), amount);
        assertEq(pool.deposits(borrower), depositRequired);
        assertEq(address(pool).balance, depositRequired);
    }

    function test_realUniswapSpotManipulationCannotReduceCollateral() public {
        uint256 requiredBeforeManipulation = pool.calculateDepositRequired(POOL_INITIAL_TOKEN_BALANCE);
        uint256 spotPriceBeforeManipulation = _originalSpotPrice();

        vm.deal(borrower, 25e18);
        vm.startPrank(borrower);
        token.approve(address(uniswapV1Exchange), MANIPULATOR_INITIAL_TOKEN_BALANCE);
        uniswapV1Exchange.tokenToEthSwapInput(MANIPULATOR_INITIAL_TOKEN_BALANCE, 1, block.timestamp + 1);
        vm.stopPrank();

        uint256 manipulatedSpotPrice = _originalSpotPrice();
        assertEq(spotPriceBeforeManipulation, PRICE_WAD);
        assertLt(manipulatedSpotPrice, spotPriceBeforeManipulation);
        assertLt(
            POOL_INITIAL_TOKEN_BALANCE * manipulatedSpotPrice * pool.DEPOSIT_FACTOR() / 1e18,
            25e18,
            "The vulnerable pool would now accept the attacker's collateral"
        );
        assertEq(pool.calculateDepositRequired(POOL_INITIAL_TOKEN_BALANCE), requiredBeforeManipulation);

        vm.prank(borrower);
        vm.expectRevert(PuppetPool.NotEnoughCollateral.selector);
        pool.borrow{value: 25e18}(POOL_INITIAL_TOKEN_BALANCE, recovery);

        assertEq(token.balanceOf(address(pool)), POOL_INITIAL_TOKEN_BALANCE);
        assertEq(token.balanceOf(recovery), 0);
    }

    function test_staleOraclePriceBlocksBorrowing() public {
        vm.warp(block.timestamp + MAX_PRICE_AGE + 1);

        vm.expectRevert(PuppetPool.StaleOraclePrice.selector);
        pool.calculateDepositRequired(1e18);
    }

    function test_zeroOraclePriceBlocksBorrowing() public {
        FixedPriceOracle zeroPriceOracle = new FixedPriceOracle(0);
        PuppetPool zeroPricePool = new PuppetPool(address(token), address(zeroPriceOracle), MAX_PRICE_AGE);
        token.transfer(address(zeroPricePool), 1e18);

        vm.expectRevert(PuppetPool.InvalidOraclePrice.selector);
        zeroPricePool.calculateDepositRequired(1e18);
    }

    /// @dev Exact formula used by the original vulnerable Puppet pool.
    function _originalSpotPrice() private view returns (uint256) {
        return address(uniswapV1Exchange).balance * 1e18 / token.balanceOf(address(uniswapV1Exchange));
    }
}
