// SPDX-License-Identifier: MIT
pragma solidity =0.8.25;

/// @notice Supplies the ETH price of an asset, scaled to 18 decimals.
/// @dev Implementations should derive this value from a manipulation-resistant
///      source, such as a sufficiently long TWAP or an independent oracle.
interface ITokenPriceOracle {
    function getPrice(address asset) external view returns (uint256 price, uint256 updatedAt);
}
