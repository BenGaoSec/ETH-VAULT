// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/// @notice minimal ERC20 interface
interface IERC20 {
    function totalSupply() external view returns (uint256);
    function balanceOf(address account) external view returns (uint256);

    function transfer(address to, uint256 amount) external returns (bool);
    function transferFrom(address from, address to, uint256 amount) external returns (bool);

    function decimals() external view returns (uint8);
}

/// @title MiniAMM - a very small x*y=k AMM for two ERC20 tokens
/// @notice DO NOT use this in production. For learning only.
contract MiniAMM {
    IERC20 public immutable token0;
    IERC20 public immutable token1;

    // reserves follow Uniswap V2 style: stored as uint112 (enough for most cases)
    uint112 private reserve0;
    uint112 private reserve1;

    // simple LP accounting (not a real ERC20)
    mapping(address => uint256) public lpBalance;
    uint256 public totalSupply; // total LP shares

    event LiquidityAdded(address indexed provider, uint256 amount0, uint256 amount1, uint256 liquidityMinted);
    event LiquidityRemoved(address indexed provider, uint256 amount0, uint256 amount1, uint256 liquidityBurned);
    event Swap(address indexed trader, bool zeroForOne, uint256 amountIn, uint256 amountOut);

    error IdenticalTokens();
    error ZeroAddress();
    error InsufficientAmount();
    error InsufficientLiquidity();
    error Slippage();

    constructor(address _token0, address _token1) {
        if (_token0 == _token1) revert IdenticalTokens();
        if (_token0 == address(0) || _token1 == address(0)) revert ZeroAddress();

        token0 = IERC20(_token0);
        token1 = IERC20(_token1);
    }

    // -----------------------------------------------------------------------
    // Views
    // -----------------------------------------------------------------------

    function getReserves() external view returns (uint112 _reserve0, uint112 _reserve1) {
        _reserve0 = reserve0;
        _reserve1 = reserve1;
    }

    /// @notice Helper to preview output for a swap (same formula as Uniswap V2)
    function getAmountOut(
        uint256 amountIn,
        uint112 _reserveIn,
        uint112 _reserveOut
    ) public pure returns (uint256 amountOut) {
        require(amountIn > 0, "amountIn=0");
        require(_reserveIn > 0 && _reserveOut > 0, "no reserves");
        // 0.3% fee: 997 / 1000
        uint256 amountInWithFee = amountIn * 997;
        uint256 numerator = amountInWithFee * _reserveOut;
        uint256 denominator = uint256(_reserveIn) * 1000 + amountInWithFee;
        amountOut = numerator / denominator;
    }

    // -----------------------------------------------------------------------
    // Liquidity
    // -----------------------------------------------------------------------

    /// @notice Add liquidity for token0 & token1
    /// @dev For simplicity, we assume you provide amounts roughly in correct ratio.
    ///      Extra imbalances may benefit existing LPs – don't use with real money.
    function addLiquidity(
        uint256 amount0,
        uint256 amount1
    ) external returns (uint256 liquidity) {
        if (amount0 == 0 || amount1 == 0) revert InsufficientAmount();

        (uint112 _reserve0, uint112 _reserve1) = (reserve0, reserve1);

        // Pull tokens in
        require(token0.transferFrom(msg.sender, address(this), amount0), "T0_TRANSFER_FAIL");
        require(token1.transferFrom(msg.sender, address(this), amount1), "T1_TRANSFER_FAIL");

        if (totalSupply == 0) {
            // first LP sets the price; mint sqrt(amount0 * amount1) shares
            liquidity = _sqrt(amount0 * amount1);
        } else {
            // keep proportional to existing pool
            // liquidity based on how much you add relative to current reserves
            uint256 liq0 = amount0 * totalSupply / _reserve0;
            uint256 liq1 = amount1 * totalSupply / _reserve1;
            liquidity = liq0 < liq1 ? liq0 : liq1;
        }

        if (liquidity == 0) revert InsufficientLiquidity();

        lpBalance[msg.sender] += liquidity;
        totalSupply += liquidity;

        // update reserves to match new balances
        reserve0 = uint112(token0.balanceOf(address(this)));
        reserve1 = uint112(token1.balanceOf(address(this)));

        emit LiquidityAdded(msg.sender, amount0, amount1, liquidity);
    }

    /// @notice Remove liquidity and get back token0 & token1
    function removeLiquidity(
        uint256 liquidity
    ) external returns (uint256 amount0, uint256 amount1) {
        if (liquidity == 0) revert InsufficientAmount();
        if (lpBalance[msg.sender] < liquidity) revert InsufficientLiquidity();

        (uint112 _reserve0, uint112 _reserve1) = (reserve0, reserve1);

        // compute amounts owed
        amount0 = liquidity * _reserve0 / totalSupply;
        amount1 = liquidity * _reserve1 / totalSupply;

        if (amount0 == 0 || amount1 == 0) revert InsufficientLiquidity();

        // burn LP shares
        lpBalance[msg.sender] -= liquidity;
        totalSupply -= liquidity;

        // update reserves *before* external calls
        reserve0 = uint112(_reserve0 - uint112(amount0));
        reserve1 = uint112(_reserve1 - uint112(amount1));

        // send tokens out
        require(token0.transfer(msg.sender, amount0), "T0_TRANSFER_FAIL");
        require(token1.transfer(msg.sender, amount1), "T1_TRANSFER_FAIL");

        emit LiquidityRemoved(msg.sender, amount0, amount1, liquidity);
    }

    // -----------------------------------------------------------------------
    // Swaps
    // -----------------------------------------------------------------------

    /// @notice Swap exact amount of token0 for token1
    /// @param amountIn amount of token0 to send in
    /// @param minAmountOut minimum token1 you want (slippage protection)
    function swapExact0For1(
        uint256 amountIn,
        uint256 minAmountOut
    ) external returns (uint256 amountOut) {
        if (amountIn == 0) revert InsufficientAmount();

        (uint112 _reserve0, uint112 _reserve1) = (reserve0, reserve1);

        // pull token0 in
        require(token0.transferFrom(msg.sender, address(this), amountIn), "T0_TRANSFER_FAIL");

        // compute output using reserves *before* the swap
        amountOut = getAmountOut(amountIn, _reserve0, _reserve1);
        if (amountOut < minAmountOut) revert Slippage();
        if (amountOut == 0 || amountOut >= _reserve1) revert InsufficientLiquidity();

        // update reserves
        uint112 newReserve0 = uint112(uint256(_reserve0) + amountIn);
        uint112 newReserve1 = uint112(uint256(_reserve1) - amountOut);

        reserve0 = newReserve0;
        reserve1 = newReserve1;

        // send token1 out
        require(token1.transfer(msg.sender, amountOut), "T1_TRANSFER_FAIL");

        emit Swap(msg.sender, true, amountIn, amountOut);
    }

    /// @notice Swap exact amount of token1 for token0
    function swapExact1For0(
        uint256 amountIn,
        uint256 minAmountOut
    ) external returns (uint256 amountOut) {
        if (amountIn == 0) revert InsufficientAmount();

        (uint112 _reserve0, uint112 _reserve1) = (reserve0, reserve1);

        // pull token1 in
        require(token1.transferFrom(msg.sender, address(this), amountIn), "T1_TRANSFER_FAIL");

        amountOut = getAmountOut(amountIn, _reserve1, _reserve0);
        if (amountOut < minAmountOut) revert Slippage();
        if (amountOut == 0 || amountOut >= _reserve0) revert InsufficientLiquidity();

        uint112 newReserve1 = uint112(uint256(_reserve1) + amountIn);
        uint112 newReserve0 = uint112(uint256(_reserve0) - amountOut);

        reserve0 = newReserve0;
        reserve1 = newReserve1;

        require(token0.transfer(msg.sender, amountOut), "T0_TRANSFER_FAIL");

        emit Swap(msg.sender, false, amountIn, amountOut);
    }

    // -----------------------------------------------------------------------
    // Internal helpers
    // -----------------------------------------------------------------------

    /// @dev Integer square root, used to compute initial LP shares
    function _sqrt(uint256 y) internal pure returns (uint256 z) {
        if (y > 3) {
            z = y;
            uint256 x = y / 2 + 1;
            while (x < z) {
                z = x;
                x = (y / x + x) / 2;
            }
        } else if (y != 0) {
            z = 1;
        }
        // else z = 0
    }
}
