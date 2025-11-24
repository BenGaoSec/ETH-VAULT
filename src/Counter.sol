// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/// @notice minimal ERC20 interface we will use
interface IERC20 {
    function balanceOf(address account) external view returns (uint256);

    function transfer(address to, uint256 amount) external returns (bool);

    function transferFrom(address from, address to, uint256 amount) external returns (bool);
}

/// @title MiniAMM - simple x*y=k AMM for two ERC20 tokens
/// @notice Learning only, not for production
contract MiniAMM {
    IERC20 public immutable token0;
    IERC20 public immutable token1;

    // reserves: how many tokens the pool has (for pricing)
    uint112 private reserve0; // token0 reserve
    uint112 private reserve1; // token1 reserve

    // LP share accounting
    mapping(address => uint256) public lpBalance;
    uint256 public totalSupply;

    constructor(address _token0, address _token1) {
        // TODO: set state variables
    }

    // TODO: add functions
}